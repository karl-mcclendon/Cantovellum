import ScoreCore
import XCTest
@testable import Cantovellum

final class ArticulationEditorTests: XCTestCase {
    @MainActor
    func testExplicitBuiltInSearchPreviewsGeneralMIDIDespiteSavedDefaults() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var library = SoundLibrary(url: url)
        let horn = try library.save(SoundPreset(name: "BBCSO Horn", program: 60), makeDefault: true)
        try library.save(SoundPreset(name: "BBCSO Violin", program: 40), makeDefault: true)
        func submitted(_ query: String, savedOnly: Bool = false) -> SoundPreset? {
            let groups = InstrumentBrowser.groups(in: library, search: query, savedOnly: savedOnly)
            return InstrumentBrowser.searchSound(in: library, search: query, groups: groups, currentProgram: 60)
        }
        let builtIn = SoundPreset.builtIn(program: 60)
        for query in [" GM ", "General MIDI", "Built-in French Horn", "gm horn", "French Horn general midi"] {
            XCTAssertEqual(submitted(query), builtIn, query)
            XCTAssertEqual(SoundLibraryView.partSoundResults([horn, builtIn], search: query), [builtIn], query)
        }
        XCTAssertEqual(submitted("Built-in Violin"), .builtIn(program: 40))
        XCTAssertEqual(submitted("General MIDI violin", savedOnly: true), .builtIn(program: 40))
        XCTAssertNil(submitted("Built-in Flute", savedOnly: true))
        XCTAssertNil(submitted("French Horn"))
        XCTAssertEqual(submitted("BBCSO Horn"), horn)
        XCTAssertEqual(SoundLibraryView.partSoundResults([horn, builtIn], search: "BBCSO"), [horn])
        XCTAssertTrue(SoundLibraryView.partSoundResults([horn, builtIn], search: "Built-in Violin").isEmpty)
    }

    private func patch() throws -> SoundPreset {
        var sound = SoundPreset(name: "Horn section", program: 60, instrument: Plugin())
        let held = PatchTechnique(id: "held", name: "Long", trigger: .init(kind: .keyswitch, number: 1))
        let muted = PatchTechnique(id: "muted", name: "Long muted", trigger: .init(kind: .keyswitch, number: 9))
        try sound.upsertTechnique(muted)
        try sound.upsertTechnique(held)
        sound.assignTechnique(held, to: .normal)
        return sound
    }

    func testInitialSelectionUsesThePatchResetAndCanPreviewAnUnmappedArticulation() throws {
        let sound = try patch()
        XCTAssertEqual(sound.selectedTechnique(id: nil)?.id, "held")
        XCTAssertEqual(sound.selectedTechnique(id: "removed")?.id, "held")
        XCTAssertEqual(sound.selectedTechnique(id: "muted")?.trigger.number, 9)
        XCTAssertNil(sound.technique(for: .pizzicato))
        XCTAssertEqual(sound.mappings.map(\.written), [.normal])
        XCTAssertNil(SoundPreset.builtIn(program: 60).selectedTechnique(id: nil))
    }

    func testMarkingMenuPrioritizesPatchAndIncludesEachChoiceOnce() throws {
        var sound = try patch()
        try sound.upsertTechnique(.init(name: "Long Flutter", trigger: .init(kind: .keyswitch, number: 4)))
        try sound.upsertTechnique(.init(name: "Multitongue", trigger: .init(kind: .keyswitch, number: 6)))
        let muted = try XCTUnwrap(sound.selectedTechnique(id: "muted"))
        sound.assignTechnique(muted, to: .conSordino)
        let choices = MarkingChoices(sound: sound)
        XCTAssertEqual(choices.common, [.normal, .legato, .staccato, .tenuto, .accent, .marcato, .pizzicato, .tremolo])
        XCTAssertEqual(choices.patch, [.flutterTongue, .multipleTonguing, .conSordino])
        XCTAssertTrue(choices.groups.contains { $0.marks.contains(.bartokPizzicato) })
        let drafts: [SoundPreset?] = [nil, .builtIn(program: 60), sound]
        for draft in drafts {
            let catalog = MarkingChoices(sound: draft)
            let pages = catalog.staffPages
            XCTAssertEqual(pages.first, choices.common)
            XCTAssertTrue(pages.dropFirst().allSatisfy { (1...6).contains($0.count) })
            XCTAssertEqual(pages.flatMap { $0 }, catalog.common + catalog.patch + catalog.groups.flatMap(\.marks))
            for suggested in [nil] + Articulation.allCases.map(Optional.some) {
                let menu = MarkingChoices(sound: draft, suggested: suggested)
                let marks = [suggested].compactMap { $0 } + menu.common + menu.patch + menu.groups.flatMap(\.marks)
                XCTAssertEqual(marks.count, Articulation.allCases.count)
                XCTAssertEqual(Set(marks), Set(Articulation.allCases))
            }
        }
    }

    func testWritingSectionsKeepEveryMarkAvailableOnceAcrossInstrumentChanges() throws {
        var sound = try patch()
        try sound.upsertTechnique(.init(name: "Long Flutter", trigger: .init(kind: .keyswitch, number: 4)))
        let muted = try XCTUnwrap(sound.selectedTechnique(id: "muted"))
        sound.assignTechnique(muted, to: .conSordino)
        sound.assignTechnique(muted, to: .trill)
        var horn = Track(program: sound.program)
        try horn.applySound(sound)
        let patchMarks = WritingMarkings(track: horn)
        XCTAssertEqual(patchMarks.sections.first?.id, "On This Sound")
        XCTAssertEqual(patchMarks.sections.first?.marks, [.flutterTongue, .conSordino])
        XCTAssertTrue(patchMarks.quick.contains(.trill))
        let violin = Track(program: 40)
        XCTAssertTrue(WritingMarkings(track: violin).quick.contains(.pizzicato))
        for track in [Track(), violin, horn] {
            let choices = WritingMarkings(track: track)
            let titles = choices.sections.map(\.id)
            XCTAssertEqual(titles.count, Set(titles).count)
            XCTAssertFalse(choices.sections.contains { $0.marks.isEmpty })
            XCTAssertEqual(choices.quick.count, 6)
            let marks = choices.quick + choices.sections.flatMap(\.marks)
            XCTAssertEqual(marks.count, Set(marks).count)
            XCTAssertEqual(Set(marks), Set(Articulation.allCases).subtracting([.normal]))
        }
    }

    func testAssignmentShowsPreviousTechniqueAndWhichSwitchWillChange() throws {
        var sound = try patch()
        let plain = PatchTechnique(name: "Legato", trigger: .init(kind: .keyswitch, number: 2))
        let extended = PatchTechnique(name: "Legato (Extended)", trigger: .init(kind: .keyswitch, number: 3))
        try sound.upsertTechnique(plain)
        try sound.upsertTechnique(extended)
        sound.assignTechnique(plain, to: .legatoText)
        sound.assignTechnique(extended, to: .legato)
        let previous = sound.mapping(for: .legato)
        XCTAssertEqual(sound.assignmentLabel(for: .legato), "Slur / Legato  →  Legato (Extended)")
        XCTAssertEqual(sound.assignmentLabel(for: .accent), "Accent")
        XCTAssertEqual(SoundPreview(sound, written: .legatoText, techniqueID: nil).range.selectedKeyswitch, 2)
        sound.assignTechnique(plain, to: .legato)
        let changes = previous.changes(to: sound.mapping(for: .legato))
        XCTAssertTrue(changes.contains("Legato (Extended) → Legato"))
        XCTAssertTrue(changes.contains("Key 3") && changes.contains("Key 2"))
    }

    func testClearingAndRestoringNewMarkingChangesKeyboardPreview() throws {
        var sound = try patch()
        let muted = try XCTUnwrap(sound.selectedTechnique(id: "muted"))
        sound.assignTechnique(muted, to: .mutedMarcato)
        sound.revision = 1
        func preview() -> SoundPreview { SoundPreview(sound, written: .mutedMarcato, techniqueID: "held") }
        let before = preview()
        XCTAssertTrue(sound.hasRule(for: .mutedMarcato))
        XCTAssertEqual(before.range.selectedKeyswitch, 9)
        sound.removeMapping(for: .mutedMarcato)
        XCTAssertFalse(sound.hasRule(for: .mutedMarcato))
        XCTAssertEqual(sound.localMarks, [.mutedMarcato])
        XCTAssertEqual(preview().range.selectedKeyswitch, 1)
        try sound.restoreMapping(for: .mutedMarcato)
        XCTAssertNil(sound.localMarks)
        XCTAssertEqual(preview(), before)
    }

    func testVersionReviewShowsChangesIndependentOfWrittenMappings() throws {
        let sound = try patch()
        var part = Track(program: sound.program, notes: [Note(playbackTechnique: "muted")])
        try part.applySound(sound)
        var next = sound
        let renamed = PatchTechnique(id: "muted", name: "Soft muted", trigger: .init(kind: .keyswitch, number: 11))
        try next.upsertTechnique(renamed)
        let changes = SoundChange(part: part, target: next).lines
        XCTAssertTrue(changes.contains { $0.contains("Long muted → Soft muted") })
        XCTAssertTrue(changes.contains { $0.contains("Key 9") && $0.contains("Key 11") })
        try next.removeTechnique(id: renamed.id)
        let removal = SoundChange(part: part, target: next).lines
        XCTAssertTrue(removal.contains { $0.contains("Remove articulation") && $0.contains("Long muted") })
        XCTAssertTrue(removal.contains { $0.contains("written markings") })
        XCTAssertEqual(part.notes.first?.playbackTechnique, renamed.id)
        XCTAssertEqual(next.mappings, sound.mappings)
    }

    func testResetGuardExplainsWhichWrittenMarkingNeedsTheExistingSwitch() throws {
        var sound = try patch()
        let muted = try XCTUnwrap(sound.selectedTechnique(id: "muted"))
        sound.assignTechnique(muted, to: .accent)
        XCTAssertNil(sound.resetIssue)
        sound.removeMapping(for: .normal)
        let issue = try XCTUnwrap(sound.resetIssue)
        XCTAssertTrue(issue.contains("Accent"))
        XCTAssertTrue(issue.contains("keyswitch"))
        let control = SoundTrigger(kind: .controller, number: 20, value: 127)
        XCTAssertTrue(control.conflicts(withReset: .init(kind: .controller, number: 21)))
        XCTAssertFalse(control.conflicts(withReset: .init(kind: .controller, number: 20, value: 0)))
        XCTAssertFalse(SoundTrigger().conflicts(withReset: control))
    }

    func testRemovalReviewReportsEveryLocationAndStagesOneDecisionForTheGroup() throws {
        let sound = try patch()
        let notes = [
            Note(pitch: 62, start: 2400, articulation: .staccato, playbackTechnique: "muted"),
            Note(pitch: 64, start: 720, playbackTechnique: "held"),
            Note(pitch: 60, start: 120, playbackTechnique: "muted"),
            Note(pitch: 65, start: 1440, playbackTechnique: "already-missing")
        ]
        var part = Track(program: sound.program, notes: notes)
        try part.applySound(sound)
        var next = sound
        try next.removeTechnique(id: "muted")
        let groups = OverrideImpact.groups(part: part, target: next)
        XCTAssertEqual(groups.map(\.id), ["muted"])
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.summary, "Long muted · 2 notes")
        XCTAssertEqual(group.locations(in: Score()), ["C4 · bar 1, beat 1 + 120t", "D4 · bar 2, beat 2"])
        XCTAssertEqual(group.locations(in: Score(numerator: 6, denominator: 8)).last, "D4 · bar 2, beat 5")
        var replacements: [String: String?] = [:]
        group.resolve(.replace("held"), into: &replacements)
        XCTAssertEqual(replacements, ["muted": "held"])
        XCTAssertTrue(OverrideImpact.groups(part: part, target: next, pending: replacements).isEmpty)
        let restored = SoundPreset.builtIn(program: part.program)
        let second = OverrideImpact.groups(part: part, target: restored, pending: replacements, from: next)
        XCTAssertEqual(second.map(\.summary), ["Long · 3 notes"])
        second.first?.resolve(.clear, into: &replacements)
        XCTAssertEqual(replacements, ["muted": nil, "held": nil])
        XCTAssertTrue(OverrideImpact.groups(part: part, target: restored, pending: replacements).isEmpty)
        XCTAssertEqual(part.notes.map(\.playbackTechnique), notes.map(\.playbackTechnique))
        XCTAssertEqual(part.currentSound, sound)
    }

    func testReviewDetectsLossOfPlayableTriggerEvenWhenIdentifierIsRetained() throws {
        let sound = try patch()
        var part = Track(program: sound.program, notes: [Note(playbackTechnique: "muted")])
        try part.applySound(sound)
        var next = sound
        var muted = try XCTUnwrap(sound.techniques.first { $0.id == "muted" })
        muted.name = "Sordino"
        try next.upsertTechnique(muted)
        XCTAssertTrue(OverrideImpact.groups(part: part, target: next).isEmpty)
        muted.trigger.kind = .unverified
        try next.upsertTechnique(muted)
        let change = SoundChange(part: part, target: next)
        XCTAssertEqual(change.impacts.map(\.summary), ["Long muted · 1 note"])
        XCTAssertEqual(next.playableArticulations.map(\.id), ["held"])
        var pending: [String: String?] = [:]
        change.impacts.first?.resolve(.keep, into: &pending)
        XCTAssertTrue(pending.isEmpty)
    }

    func testReviewIdentifiesLegacyInactiveOverridesWithinAnAffectedGroup() throws {
        let sound = try patch()
        let head = Note(start: 0, tieToNext: true, playbackTechnique: "muted")
        let tail = Note(start: 480, playbackTechnique: "muted")
        var part = Track(program: sound.program, notes: [head, tail])
        try part.applySound(sound)
        var next = sound
        try next.removeTechnique(id: "muted")
        let group = try XCTUnwrap(OverrideImpact.groups(part: part, target: next).first)
        XCTAssertEqual(group.notes.map(\.id), [head.id, tail.id])
        XCTAssertEqual(group.continuations.map(\.id), [tail.id])
        var pending: [String: String?] = [:]
        group.resolve(.clear, into: &pending)
        XCTAssertTrue(OverrideImpact.groups(part: part, target: next, pending: pending).isEmpty)
    }

    func testNumericInputsKeepInvalidTextUntilThatFieldIsCorrected() {
        var invalid: [PlaybackField: String] = [:]
        XCTAssertNil(PlaybackField.key.parse("200", invalid: &invalid))
        XCTAssertNil(PlaybackField.velocity.parse("x", invalid: &invalid))
        XCTAssertNil(PlaybackField.controller.parse("120", invalid: &invalid))
        XCTAssertNil(PlaybackField.lead.parse("", invalid: &invalid))
        XCTAssertEqual(invalid, [.key: "200", .velocity: "x", .controller: "120", .lead: ""])
        XCTAssertEqual(PlaybackField.key.parse("127", invalid: &invalid), 127)
        XCTAssertNil(invalid[.key])
        XCTAssertEqual(invalid[.velocity], "x")
        XCTAssertNil(PlaybackField.velocity.parse("0", invalid: &invalid))
        XCTAssertEqual(PlaybackField.velocity.parse("1", invalid: &invalid), 1)
        XCTAssertEqual(PlaybackField.controller.parse("119", invalid: &invalid), 119)
        XCTAssertEqual(PlaybackField.lead.parse(String(Score.ppq), invalid: &invalid), Score.ppq)
        XCTAssertTrue(invalid.isEmpty)
    }
}
