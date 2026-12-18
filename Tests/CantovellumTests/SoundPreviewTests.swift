import Orchestra
import ScoreCore
import XCTest
@testable import Cantovellum

final class SoundPreviewTests: XCTestCase {
    private func flute() throws -> SoundPreset {
        var draft = SoundPreset(name: "Flute patch", program: 73, instrument: Plugin())
        for (number, name) in [(0, "Long"), (1, "Legato"), (6, "Multitongue"), (9, "Legato (Extended)")] {
            let item = PatchTechnique(id: name, name: name, trigger: .init(kind: .keyswitch, number: number))
            try draft.upsertTechnique(item)
            if number == 0 { draft.assignTechnique(item, to: .normal) }
            if number == 9 { draft.assignTechnique(item, to: .legato) }
        }
        return draft
    }

    func testDraftSelectionAndWrittenRuleUseTheirOwnSwitches() throws {
        let draft = try flute()
        let raw = SoundPreview(draft, written: nil, techniqueID: "Multitongue")
        XCTAssertEqual(raw.label, "Multitongue")
        XCTAssertFalse(raw.blocked)
        XCTAssertEqual(raw.mark, .normal)
        XCTAssertEqual(raw.range.selectedKeyswitch, 6)
        XCTAssertFalse(raw.range.canPlay(6))
        XCTAssertEqual(draft.mappings.map(\.written), [.normal, .legato])
        let legato = SoundPreview(draft, written: nil, techniqueID: "Legato")
        let written = SoundPreview(draft, written: .legato, techniqueID: "Legato")
        XCTAssertEqual(legato.range.selectedKeyswitch, 1)
        XCTAssertEqual(written.range.selectedKeyswitch, 9)
        XCTAssertEqual(written.mark, .legato)
        XCTAssertNil(written.technique)
        XCTAssertEqual(written.label, "Slur / Legato · Legato (Extended)")
    }

    func testUnverifiedArticulationIsBlockedWhileWrittenRuleUsesEffectivePlayback() throws {
        var draft = try flute()
        let item = PatchTechnique(id: "Legato (Extended)", name: "Legato (Extended)", trigger: .init(kind: .unverified))
        try draft.upsertTechnique(item)
        XCTAssertTrue(SoundPreview(draft, written: nil, techniqueID: item.id).blocked)
        let written = SoundPreview(draft, written: .legato, techniqueID: item.id)
        XCTAssertFalse(written.blocked)
        XCTAssertEqual(written.label, "Slur / Legato · Overlap notes")
        XCTAssertEqual(written.range.selectedKeyswitch, 0)
    }

    @MainActor
    func testCancellingPendingPreviewLeavesTheScoreAndLibraryUnchanged() async throws {
        let part = Track(name: "Solo", program: 73, notes: [Note(pitch: 68, articulation: .legato)])
        let score = Score(tempo: 94, tracks: [part])
        let workspace = Workspace(score: score, sounds: SoundStore { SoundLibrary() })
        let keyboard = KeyboardPreview()
        let selection = SoundPreview(try flute(), written: nil, techniqueID: "Multitongue")
        var allow = false
        workspace.reviewPlugins = { _ in allow }
        for global in [false, true] {
            if global { workspace.configureInstruments() } else { workspace.editSound() }
            let editor = try XCTUnwrap(workspace.soundEditor)
            func press(_ pitch: Int) -> SoundPreview.KeyResult {
                selection.press(pitch, on: editor.track, using: keyboard, in: workspace,
                                editorID: editor.id, approvedInstrument: nil)
            }
            XCTAssertEqual(press(6), .ignored)
            XCTAssertFalse(keyboard.isLoading)
            if !global {
                XCTAssertEqual(press(72), .ignored)
                XCTAssertFalse(keyboard.isLoading)
                allow = true
                XCTAssertEqual(press(72), .approved)
                XCTAssertFalse(keyboard.isLoading)
            }
            XCTAssertEqual(press(72), .playing)
            XCTAssertTrue(keyboard.isLoading)
            keyboard.release(72)
            keyboard.stop()
            workspace.soundEditor = nil
            XCTAssertEqual(press(72), .ignored)
            await Task.yield()
            XCTAssertFalse(keyboard.isLoading)
            XCTAssertFalse(keyboard.isReady)
            XCTAssertNil(keyboard.errorMessage)
            XCTAssertEqual(workspace.score, score)
            XCTAssertFalse(workspace.isDirty)
            XCTAssertNil(workspace.undoName)
            XCTAssertTrue(workspace.sounds.library.sounds.isEmpty)
        }
    }
}
