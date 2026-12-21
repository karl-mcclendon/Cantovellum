import AppKit
import ScoreCore
import XCTest
@testable import Cantovellum
@testable import Orchestra

final class PercussionEntryTests: XCTestCase {
    private func drums(_ keys: [Int] = [36, 38, 81, 49]) throws -> Track {
        let kit = SoundPreset.drumKit
        var part = try kit.makeTrack(name: "Percussion")
        part.percussion = try keys.map { key in try XCTUnwrap(kit.percussionHits.first { $0.pitch == key }) }
        return part
    }

    @MainActor
    private func editor(_ tracks: [Track]) -> Workspace {
        let w = Workspace(score: Score(tracks: tracks), conductor: Conductor(beforePreparing: { _ in }, output: {}))
        w.resolveConflict = { _, _, _, _ in
            XCTFail("Unexpected collision on independent percussion hits")
            return .cancel
        }
        return w
    }

    @MainActor
    func testNamedHitsStackAndKeepIndependentDurations() throws {
        let part = try drums()
        let hits = try XCTUnwrap(part.percussion)
        let w = editor([part])
        defer { w.conductor.reset() }
        w.duration = 960
        w.nextMarks = [.accent]
        XCTAssertTrue(w.writeHit(hits[0]))
        w.duration = 240
        XCTAssertTrue(w.writeHit(hits[3], adding: true))
        XCTAssertEqual(w.entryTick, 960)
        XCTAssertTrue(w.entryDescription.contains("Crash Cymbal 1"))
        XCTAssertFalse(w.writeHit(hits[3], adding: true))
        XCTAssertEqual(w.notice, "Crash Cymbal 1 already starts here.")
        w.placeCaret(at: 480)
        XCTAssertTrue(w.writeHit(hits[1]))
        let notes = try XCTUnwrap(w.selectedTrack?.notes)
        XCTAssertEqual(notes.map(\.pitch), [36, 49, 38])
        XCTAssertEqual(notes.map(\.start), [0, 0, 480])
        XCTAssertEqual(notes.map(\.duration), [960, 240, 240])
        XCTAssertTrue(notes.allSatisfy { $0.marks == [.accent] && $0.spelling == nil })
        try w.score.validate()
    }

    @MainActor
    func testStepKeysWriteTheVisibleHitsAndRejectUnassignedMIDI() async throws {
        let w = editor([try drums()])
        let studio = WritingToolboxTests.Studio(w)
        defer { w.conductor.reset(); studio.window.close() }
        w.setStepSource(.keyboard)
        try studio.key("a", 0)
        try studio.key("e", 14)
        try await studio.snapshot("PercussionStepCompact")
        XCTAssertTrue(w.showsWriteToolbox)
        try studio.key("a", 0, up: true)
        XCTAssertEqual(w.entryTick, 0)
        try studio.key("e", 14, up: true)
        XCTAssertEqual(w.selectedNotes.map(\.pitch), [36, 49])
        XCTAssertEqual(w.entryTick, w.duration)
        try studio.key("x", 7)
        XCTAssertEqual(w.stepOctave, 4)
        let initial = w.score
        w.tapStepKey(5)
        w.enterStep([38: 76, 60: 81])
        XCTAssertEqual(w.score, initial)
        XCTAssertEqual(w.entryTick, w.duration)
        w.enterStep([38: 76, 81: 81])
        XCTAssertEqual(w.selectedNotes.map(\.pitch), [38, 81])
        XCTAssertEqual(w.selectedNotes.map(\.velocity), [76, 81])
        w.undo()
        XCTAssertEqual(w.score, initial)
        w.redo()
        XCTAssertEqual(w.entryTick, 2 * w.duration)
        try w.score.validate()
    }

    @MainActor
    func testSingleHitEntryAndReassignmentPreserveIdentityAndRejectPitchEdits() throws {
        let triangle = try drums([81])
        var shared = try drums()
        let note = Note(pitch: 38, start: 240, duration: 120, velocity: 74, articulation: .accent)
        shared.notes = [note, Note(pitch: 49, start: 480, duration: 240)]
        let w = editor([triangle, shared])
        defer { w.conductor.reset() }
        w.addNoteAtCaret()
        XCTAssertEqual(w.selectedNotes.first?.pitch, 81)
        XCTAssertEqual(triangle.auditionPitch(fallback: 60), 81)
        w.chooseTool(.pointer)
        w.selectNote(note.id, trackID: shared.id)
        let original = w.score
        w.setAccidental(1)
        w.moveSelectedNotes(ticks: 0, semitones: 11)
        w.nudge(horizontal: 0, vertical: 1, large: true)
        w.addNote(pitch: 62, start: 720)
        XCTAssertFalse(w.write([62: 96], at: 960, length: 240))
        XCTAssertEqual(w.score, original)
        let crash = try XCTUnwrap(shared.percussionHit(49))
        w.moveSelectedHit(to: crash, ticks: 240)
        XCTAssertEqual(w.score, original)
        w.moveSelectedHit(to: crash, ticks: 120)
        var expected = note
        expected.pitch = 49
        expected.start = 360
        XCTAssertEqual(w.selectedNotes, [expected])
        XCTAssertEqual(w.noteSelectionTitle, crash.name)
        XCTAssertTrue(w.score.noteLocation(expected).contains(crash.name))
        w.undo()
        XCTAssertEqual(w.score, original)
    }

    @MainActor
    func testClipboardRemapsHitsByIDAndCannotAccidentallyPasteAnotherDrum() throws {
        var source = SoundPreset(name: "Recorded Kit", instrument: Plugin(state: Data([1])))
        source.percussionMap = [PercussionHit(id: "snare", name: "Snare", pitch: 52, fallback: 38, position: 1),
                                PercussionHit(id: "bell", name: "Bell", pitch: 72, fallback: 56, position: 3)]
        var from = try source.makeTrack()
        from.percussion = source.percussionHits
        from.notes = [Note(pitch: 52, start: 0, duration: 240, velocity: 85), Note(pitch: 72, start: 240, duration: 240)]
        let to = try drums([38, 52])
        let melody = Track(notes: [Note(pitch: 38, start: 0, duration: 240)])
        let w = editor([from, to, melody])
        defer { w.conductor.reset() }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        w.selectAllNotes()
        w.copySelection(to: board)
        w.selectTrack(to.id)
        w.pasteNotes(from: board)
        XCTAssertEqual(w.selectedTrack, to)
        XCTAssertNil(w.undoName)
        w.selectNote(from.notes[0].id, trackID: from.id)
        w.copySelection(to: board)
        w.selectTrack(melody.id)
        w.pasteNotes(from: board)
        XCTAssertEqual(w.selectedTrack, melody)
        w.selectTrack(to.id)
        w.placeCaret(at: 720)
        w.pasteNotes(from: board)
        XCTAssertEqual(w.selectedNotes.map(\.pitch), [38])
        XCTAssertEqual(w.selectedNotes.map(\.velocity), [85])
        XCTAssertEqual(w.selectedNotes.map(\.start), [720])
        let result = w.score
        w.selectTrack(melody.id)
        w.selectAllNotes()
        w.copySelection(to: board)
        w.selectTrack(to.id)
        w.pasteNotes(from: board)
        XCTAssertEqual(w.score, result)
        try w.score.validate()
    }

    @MainActor
    func testPianoRollOnlyWritesAndMovesBetweenAssignedHitRows() async throws {
        let w = editor([try drums()])
        w.panel = .pianoRoll
        let studio = WritingToolboxTests.Studio(w)
        defer { w.conductor.reset(); studio.window.close() }
        try await studio.snapshot("PercussionRollEmpty")
        let roll = try XCTUnwrap(studio.find(RollCanvas.self))
        let snare = NSPoint(x: 151, y: 94)
        let bass = NSPoint(x: 151, y: 122)
        let outside = NSPoint(x: 151, y: 150)
        try studio.click(roll, at: snare, modifiers: .command)
        try studio.click(roll, at: bass, modifiers: .command)
        let before = w.score
        XCTAssertEqual(Set(w.selectedTrack?.notes.map(\.pitch) ?? []), [36, 38])
        try studio.click(roll, at: outside, modifiers: .command)
        XCTAssertEqual(w.score, before)
        try studio.mouse(.leftMouseDown, in: roll, at: snare)
        try studio.mouse(.leftMouseDragged, in: roll, at: outside)
        try studio.mouse(.leftMouseUp, in: roll, at: outside)
        XCTAssertEqual(w.score, before)
        XCTAssertTrue(w.notice?.contains("named hit") == true)
        w.notice = nil
        let crash = NSPoint(x: 199, y: 38)
        try studio.mouse(.leftMouseDown, in: roll, at: snare)
        try studio.mouse(.leftMouseDragged, in: roll, at: crash)
        try studio.mouse(.leftMouseUp, in: roll, at: crash)
        XCTAssertEqual(w.selectedNotes.first?.pitch, 49)
        XCTAssertEqual(w.selectedNotes.first?.start, 240)
        try await studio.snapshot("PercussionRollCompact")
        w.undo()
        XCTAssertEqual(w.score, before)
    }
}
