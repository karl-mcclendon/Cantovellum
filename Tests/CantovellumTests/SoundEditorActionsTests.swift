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
        XCTAssertEqual(preview.closeTitle, "Cancel")
        XCTAssertEqual(preview.primary?.rawValue, "Apply to Part")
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
        XCTAssertEqual(setup.closeTitle, "Close")
        XCTAssertNil(setup.primary)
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
        XCTAssertEqual(review.closeTitle, "Cancel")
        XCTAssertEqual(review.primary?.rawValue, "Review Updates…")
        XCTAssertFalse(review.unsaved)
        XCTAssertFalse(review.disabled)
        var edited = update
        edited.patch = "Custom"
        XCTAssertEqual(actions(part, selecting: update, draft: edited).primary, .apply)
        XCTAssertNil(actions(part, selecting: update, global: true).primary)
    }
}
