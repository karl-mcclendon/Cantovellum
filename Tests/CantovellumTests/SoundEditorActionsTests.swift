import ScoreCore
import XCTest
@testable import Cantovellum

final class SoundEditorActionsTests: XCTestCase {
    private let flute = SoundPreset(name: "Solo flute", program: 73, revision: 1)

    private func actions(_ part: Track, selecting base: SoundPreset, draft: SoundPreset? = nil,
                         global: Bool = false, invalid: Bool = false, replacements: Bool = false) -> SoundEditorActions {
        SoundEditorActions(isGlobal: global, part: part, base: base, draft: draft ?? base,
                           isSaved: base.revision > 0, invalid: invalid, hasReplacements: replacements)
    }

    func testPreviewSkipsDiscardPromptAndApplyReturnsToClose() throws {
        var part = Track(name: "Bob", program: 73)
        let preview = actions(part, selecting: flute)
        XCTAssertTrue(preview.previewing)
        XCTAssertEqual(preview.closeTitle, "Cancel Preview")
        XCTAssertEqual(preview.primary?.title(for: part), "Assign to Bob")
        XCTAssertFalse(preview.disabled)
        XCTAssertFalse(preview.unsaved)
        XCTAssertEqual(part.currentSound, .builtIn(program: 73))

        try part.applySound(flute)
        let current = actions(part, selecting: flute)
        XCTAssertEqual(current.closeTitle, "Close")
        XCTAssertNil(current.primary)
        XCTAssertFalse(current.previewing)
        XCTAssertFalse(current.unsaved)
    }

    func testDraftAndStagedNoteChangesRequireDiscardButSetupNeverAppliesToAPart() throws {
        let part = try Track(name: "Bob", program: 73).applyingSound(flute)
        var edited = flute
        edited.setMapping(.init(written: .staccato, technique: "Short", gate: 0.4))
        for pending in [actions(part, selecting: flute, draft: edited), actions(part, selecting: flute, replacements: true)] {
            XCTAssertEqual(pending.closeTitle, "Cancel")
            XCTAssertEqual(pending.primary, .apply)
            XCTAssertTrue(pending.unsaved)
            XCTAssertFalse(pending.disabled)
        }
        let setup = actions(part, selecting: flute, draft: edited, global: true)
        XCTAssertTrue(setup.unsaved)
        XCTAssertEqual(setup.closeTitle, "Cancel")
        XCTAssertEqual(setup.primary, .add)
        XCTAssertFalse(setup.previewing)
    }

    func testInvalidFieldOnCurrentSoundAndUnavailablePatchesCannotApply() {
        let part = Track(program: 73)
        let invalid = actions(part, selecting: part.currentSound, invalid: true)
        XCTAssertTrue(invalid.unsaved)
        XCTAssertEqual(invalid.closeTitle, "Cancel")
        XCTAssertEqual(invalid.primary, .apply)
        XCTAssertTrue(invalid.disabled)

        let empty = actions(part, selecting: SoundPreset(name: "New sampler", program: 73, instrument: Plugin()))
        XCTAssertTrue(empty.needsPatch)
        XCTAssertTrue(empty.disabled)
        let missing = Plugin(subtype: "Gone", manufacturer: "Fake", state: Data([1]))
        let unavailable = actions(part, selecting: SoundPreset(name: "Missing", program: 73, instrument: missing))
        XCTAssertFalse(unavailable.needsPatch)
        XCTAssertTrue(unavailable.disabled)
    }

    func testSavedVersionRequiresReviewUntilEditedLocally() throws {
        let part = try Track(name: "Bob", program: 73).applyingSound(flute)
        var update = flute
        update.revision += 1
        let review = actions(part, selecting: update)
        XCTAssertEqual(review.closeTitle, "Cancel Preview")
        XCTAssertEqual(review.primary?.rawValue, "Review Updates…")
        XCTAssertFalse(review.unsaved)
        XCTAssertFalse(review.disabled)
        var edited = update
        edited.patch = "Custom"
        XCTAssertEqual(actions(part, selecting: update, draft: edited).primary, .apply)
        XCTAssertEqual(actions(part, selecting: update, global: true).primary, .add)
    }

    func testNewDraftAndSavedChangesUseDifferentExitActions() {
        let part = Track(name: "Flute II", program: 73)
        let new = SoundPreset(name: "Glass Tide", program: 0)
        let draft = SoundEditorActions(isGlobal: false, part: part, base: new, draft: new, isSaved: false,
                                       invalid: false, hasReplacements: false, creating: true)
        XCTAssertTrue(draft.unsaved)
        XCTAssertEqual(draft.closeTitle, "Cancel")
        XCTAssertEqual(draft.primary?.title(for: part), "Assign to Flute II")
        var saved = new
        saved.revision = 1
        let complete = SoundEditorActions(isGlobal: false, part: part, base: saved, draft: saved, isSaved: true,
                                          invalid: false, hasReplacements: false, justSaved: true)
        XCTAssertTrue(complete.previewing)
        XCTAssertFalse(complete.unsaved)
        XCTAssertEqual(complete.closeTitle, "Close")
        XCTAssertEqual(complete.primary, .apply)
        XCTAssertEqual(part.currentSound, .builtIn(program: 73))
    }

    func testMissingNameOrChangedTargetBlocksAssignment() {
        let part = Track(program: 73)
        let unnamed = SoundPreset(name: "   ", program: 0)
        XCTAssertTrue(actions(part, selecting: unnamed).disabled)
        XCTAssertTrue(actions(part, selecting: unnamed, global: true).disabled)
        let stale = SoundEditorActions(isGlobal: false, part: part, base: flute, draft: flute, isSaved: true,
                                       invalid: false, hasReplacements: false, stale: true)
        XCTAssertTrue(stale.disabled)
    }

    @MainActor
    func testReassigningAnotherFamilyKeepsPartIdentityAndOtherParts() throws {
        var first = Track(name: "Flute I", program: 73)
        var second = Track(name: "Flute II", program: 73, clef: .alto, volume: 0.48, pan: -0.1,
                           notes: [Note(pitch: 62, articulation: .staccato)], controls: [Control(number: 11)])
        try first.applySound(flute)
        try second.applySound(flute)
        let score = Score(tracks: [first, second])
        let workspace = Workspace(score: score, sounds: SoundStore { SoundLibrary() })
        let synth = SoundPreset(name: "Glass Tide", program: 0)
        XCTAssertEqual(actions(second, selecting: synth).primary, .apply)
        XCTAssertTrue(try workspace.applySound(synth, on: second))
        let changed = try XCTUnwrap(workspace.score.tracks.last)
        XCTAssertEqual(changed.currentSound, synth)
        XCTAssertEqual(changed.id, second.id)
        XCTAssertEqual(changed.name, second.name)
        XCTAssertEqual(changed.clef, second.clef)
        XCTAssertEqual(changed.notes, second.notes)
        XCTAssertEqual(changed.controls, second.controls)
        XCTAssertEqual(changed.volume, second.volume)
        XCTAssertEqual(changed.pan, second.pan)
        XCTAssertEqual(workspace.score.tracks.first, first)
        workspace.undo()
        XCTAssertEqual(workspace.score, score)
    }

    func testChangingFallbackStillOffersReviewForANewerRevision() throws {
        let part = try Track(name: "Flute II", program: 73).applyingSound(flute)
        var next = flute
        next.program = 0
        next.revision += 1
        XCTAssertEqual(actions(part, selecting: next).primary, .review)
        let lines = SoundChange(part: part, target: next).lines
        XCTAssertTrue(lines.contains { $0.contains("Flute") && $0.contains("Piano") })
    }

    private func mappedPart() throws -> Track {
        let patch = Plugin(subtype: "Gone", manufacturer: "Fake", state: Data([1]), bypass: true)
        var sound = SoundPreset(name: "Stage Percussion", revision: 1, instrument: patch)
        var bell = PercussionHit(id: "steel-bell", name: "Steel Bell", pitch: 72, fallback: 56)
        let drum = PercussionHit(id: "frame-drum", name: "Frame Drum", pitch: 48, fallback: 41, position: -3)
        sound.percussionMap = [bell, drum]
        var part = try sound.makeTrack(name: "Percussion I")
        bell.position = 5
        bell.head = .diamond
        part.percussion = [bell, drum]
        part.notes = [Note(pitch: 72, duration: 240, velocity: 77, articulation: .accent), Note(pitch: 48)]
        return part
    }

    func testPercussionReviewDescribesRekeyingAndRetainsWrittenLayout() throws {
        let part = try mappedPart()
        var next = part.currentSound
        next.revision += 1
        next.percussionMap?[0].pitch = 73
        next.percussionMap?[0].fallback = 81
        XCTAssertEqual(actions(part, selecting: next).primary, .review)
        let review = try XCTUnwrap(SoundChange.comparison([part], target: next).first)
        XCTAssertTrue(review.canUpdate)
        let text = review.lines.joined(separator: " ")
        for detail in ["Steel Bell", "key 72 → 73", "fallback", "56", "81", "Written positions and noteheads stay the same."] {
            XCTAssertTrue(text.contains(detail), text)
        }
        let updated = try part.applyingSound(next)
        var expected = part.notes
        expected[0].pitch = 73
        XCTAssertEqual(updated.notes, expected)
        let bell = try XCTUnwrap(updated.percussionHit(73))
        XCTAssertEqual(bell.fallback, 81)
        XCTAssertEqual(bell.position, 5)
        XCTAssertEqual(bell.head, .diamond)
        XCTAssertEqual(updated.percussionHit(48), part.percussionHit(48))
        XCTAssertEqual(part.notes.first?.pitch, 72)
    }

    func testPercussionReviewBlocksUpdatesThatRemoveAnAssignedHit() throws {
        let part = try mappedPart()
        var next = part.currentSound
        next.revision += 1
        next.percussionMap?.removeFirst()
        let review = SoundChange(part: part, target: next)
        XCTAssertFalse(review.canUpdate)
        XCTAssertTrue(review.lines.contains { $0.contains("Missing hit") && $0.contains("Steel Bell") })
        XCTAssertThrowsError(try part.applyingSound(next))
        XCTAssertEqual(part.percussionHit(72)?.name, "Steel Bell")
    }

    func testDuplicateKeepsCurrentMappingWithoutInheritingVersionHistory() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var library = SoundLibrary(url: url)
        try library.save(SoundPreset(name: "Solo flute Copy", program: 73))
        var pinned = flute
        pinned.setMapping(.init(written: .staccato, technique: "Staccatissimo", gate: 0.2))
        let copy = SoundEditorActions.duplicate(pinned, in: library)
        XCTAssertEqual(copy.name, "Solo flute Copy 2")
        XCTAssertNotEqual(copy.id, pinned.id)
        XCTAssertEqual(copy.revision, 0)
        XCTAssertEqual(copy.usesProgramAsFallback, true)
        XCTAssertNil(copy.localMarks)
        XCTAssertEqual(pinned.localMarks, [.staccato])
        XCTAssertEqual(try copy.makeTrack().currentSound.mappings, pinned.mappings)
        XCTAssertEqual(library.sounds.count, 1)
    }
}
