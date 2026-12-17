import XCTest
import ScoreCore
@testable import Cantovellum

final class WorkspaceTests: XCTestCase {
    @MainActor
    func testSelectionTransactions() async throws {
        let bass = Track(name: "Bass", notes: [Note(pitch: 44, start: 60), Note(pitch: 48, start: 540)])
        let score = Score(tracks: [Track(), bass])
        let w = Workspace(score: score)
        w.selectNote(bass.notes[0].id, trackID: bass.id)
        w.selectNote(bass.notes[1].id, trackID: bass.id, extending: true)
        XCTAssertEqual(w.selectedTrack, bass)
        XCTAssertEqual(w.selectedNotes.count, 2)
        w.moveSelectedNotes(ticks: -240, semitones: 0)
        XCTAssertEqual(w.selectedNotes.map(\.start), [0, 480])
        w.deleteSelection()
        XCTAssertTrue(w.selectedNotes.isEmpty)
        XCTAssertEqual(w.selectedTrack?.notes, [])
        w.undo()
        XCTAssertEqual(w.selectedNotes.map(\.start), [0, 480])
        w.undo()
        XCTAssertEqual(w.score, score)
        XCTAssertFalse(w.isDirty)
        w.redo()
        XCTAssertEqual(w.selectedNotes.map(\.start), [0, 480])
        w.selectTrack(score.tracks[0].id)
        XCTAssertTrue(w.selectedNoteIDs.isEmpty)
    }

    @MainActor
    func testDuplicationAndBounds() async throws {
        let note = Note(start: 240, duration: 480)
        let track = Track(notes: [note])
        let w = Workspace(score: Score(bars: 1, tracks: [track]))
        w.selectNote(note.id, trackID: track.id)
        w.duplicateSelection()
        XCTAssertEqual(w.selectedNotes.first?.start, 720)
        XCTAssertNotEqual(w.selectedNotes.first?.id, note.id)
        w.loopSelection()
        XCTAssertEqual(w.score.loopStart, 720)
        XCTAssertEqual(w.score.loopEnd, 1200)
        XCTAssertEqual(w.playhead, 720)
        w.insert([note], at: 1800)
        XCTAssertEqual(w.selectedTrack?.notes.count, 2)
        w.moveSelectedNotes(ticks: 2000, semitones: 0)
        XCTAssertEqual(w.selectedNotes.first?.start, 1440)
        try w.score.validate()
    }

    @MainActor
    func testSaveUndoAndConflict() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("test.canto")
        let w = Workspace(score: .empty())
        w.edit("Change Title") { $0.title = "Original" }
        try w.persist(to: url)
        XCTAssertFalse(w.isDirty)
        w.undo()
        XCTAssertEqual(w.score.revision, 1)
        XCTAssertTrue(w.isDirty)
        w.redo()
        XCTAssertFalse(w.isDirty)
        var external = w.score
        external.title = "Agent"
        external = try ScoreStore.save(external, to: url, expectedRevision: 1)
        w.checkForChanges()
        XCTAssertEqual(w.score, external)
        XCTAssertFalse(w.isDirty)
        XCTAssertEqual(w.undoName, "External Revision 2")
        w.edit("Change Title") { $0.title = "Local" }
        external.tempo = 150
        external = try ScoreStore.save(external, to: url, expectedRevision: 2)
        w.checkForChanges()
        XCTAssertNotNil(w.diskWarning)
        XCTAssertEqual(w.score.title, "Local")
        XCTAssertThrowsError(try w.persist(to: url))
        XCTAssertEqual(try ScoreStore.load(url), external)
        let copy = dir.appendingPathComponent("copy.canto")
        try w.persist(to: copy)
        XCTAssertEqual(w.score.title, "Local")
        XCTAssertEqual(w.score.revision, 1)
        XCTAssertFalse(w.isDirty)
        XCTAssertEqual(try ScoreStore.load(url), external)
    }
}
