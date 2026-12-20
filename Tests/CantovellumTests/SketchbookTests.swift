import ScoreCore
import SwiftUI
import XCTest
@testable import Cantovellum
@testable import Orchestra

final class SketchbookTests: XCTestCase {
    private func document() -> Score {
        let bass = Note(id: "low", pitch: 60, duration: 960)
        let treble = Note(id: "high", pitch: 59, start: 240, duration: 480, velocity: 56)
        let sketch = Motif(id: "mara", name: "Mara", notes: [bass, treble],
                           text: "Wait for the breath.", length: 1920, bassNoteIDs: [bass.id])
        let spot = Spot(id: "door", name: "Recognition", tick: 1920, seconds: 2, motifID: sketch.id)
        let viola = Track(id: "vla", name: "Viola", program: 41, clef: .alto, solo: true,
                          notes: [Note(id: "other", pitch: 55, start: 3600)])
        return Score(tempo: 120, key: 2, bars: 4, tracks: [viola], motifs: [sketch], loopStart: 480,
                     loopEnd: 1440, loopEnabled: true, brief: "Mara comes home.", spots: [spot])
    }

    func testPianoUsesAvailableWidthAndRetainsExactMousePositions() throws {
        let source = document()
        let sketch = try XCTUnwrap(source.motifs.first)
        let piano = sketch.pianoScore(in: source)
        var layout = EngravingLayout(score: piano, zoom: 1, height: 240, width: 660, piano: true)
        XCTAssertEqual(layout.geometry.labelWidth, 0)
        XCTAssertEqual(layout.size.width, 660, accuracy: 1)
        let originalSpace = layout.geometry.space
        XCTAssertTrue(layout.fit(height: 470, width: 1130))
        XCTAssertEqual(layout.size.width, 1130, accuracy: 1)
        XCTAssertGreaterThan(layout.geometry.space, originalSpace)
        for note in sketch.notes {
            let grid = layout.geometry
            XCTAssertEqual(grid.tick(grid.x(note.start)), note.start)
        }
        XCTAssertFalse(layout.fit(height: 470, width: 1130))
        var normal = EngravingLayout(score: source, zoom: 1, height: 470)
        XCTAssertGreaterThan(normal.geometry.labelWidth, 0)
        XCTAssertFalse(normal.fit(height: 470, width: 1130))
    }

    @MainActor
    func testLongSketchNamesAndPreviewTargetsFitTheMinimumWindow() async throws {
        _ = NSApplication.shared
        var source = document()
        source.spots[0].name = String(repeating: "Mara recognizes the kitchen by the sound of the clock. ", count: 8)
        source.motifs[0].name = String(repeating: "Unsettled variation with suspended bass ", count: 8)
        let w = Workspace(score: source)
        w.openSketch("mara")
        let host = NSHostingView(rootView: SketchbookView().environmentObject(w))
        XCTAssertLessThanOrEqual(host.fittingSize.width, 900)
        host.setFrameSize(NSSize(width: 900, height: 400))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.bounds.width, 900)
    }

    @MainActor
    func testAuditionEndsWithThePhraseAndStopsOnEditsUnlessCycling() async throws {
        let source = document()
        var sketch = try XCTUnwrap(source.motifs.first)
        sketch.length = nil
        let conductor = Conductor(beforePreparing: { _ in }, output: {})
        defer { conductor.reset() }
        let editor = Workspace(score: sketch.pianoScore(in: source), conductor: conductor, isPianoSketch: true)
        XCTAssertLessThan(sketch.durationTicks, editor.score.lengthTicks)
        var positions: [Int] = []
        let observation = conductor.$tick.sink { positions.append($0) }
        defer { observation.cancel() }
        editor.togglePianoAudition(sketch)
        let deadline = ContinuousClock.now + .seconds(5)
        while editor.isPreviewing, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNil(conductor.errorMessage)
        XCTAssertEqual(Array(positions.suffix(2)), [sketch.durationTicks, 0])
        editor.togglePianoAudition(sketch)
        XCTAssertTrue(editor.isPreviewing)
        editor.editTrack("treble", "Soften") { $0.notes[0].velocity = 40 }
        XCTAssertFalse(editor.isPreviewing)
        XCTAssertFalse(editor.isPlaying || editor.isLoading)
        editor.toggleLoop()
        editor.togglePianoAudition(sketch)
        editor.editTrack("treble", "Soften") { $0.notes[0].velocity = 32 }
        XCTAssertTrue(editor.score.loopEnabled)
        XCTAssertTrue(editor.isPlaying || editor.isLoading)
        editor.togglePianoAudition(sketch)
        XCTAssertFalse(editor.isPlaying || editor.isLoading)
    }

    @MainActor
    func testPianoKeepsStaffAssignmentsAndDocumentOrderingWhileEditing() async throws {
        let original = document()
        let w = Workspace(score: original)
        w.selectNote("other", trackID: "vla")
        w.seek(to: 720)
        w.panel = .sketchbook
        let piano = try XCTUnwrap(w.pianoEditor)
        XCTAssertEqual(piano.score.tracks.map(\.clef), [.treble, .bass])
        XCTAssertEqual(piano.score.tracks.map(\.program), [0, 0])
        XCTAssertEqual(piano.score.tracks.map { $0.notes.map(\.id) }, [["high"], ["low"]])
        XCTAssertEqual(piano.score.key, original.key)
        XCTAssertEqual(piano.score.tempo, original.tempo)
        XCTAssertEqual(piano.score.lengthTicks, 1920)
        XCTAssertFalse(piano.score.loopEnabled)
        piano.selectNote("high", trackID: piano.score.tracks[0].id)
        piano.loopSelection()
        XCTAssertEqual(piano.score.loopStart, 240)
        XCTAssertEqual(piano.score.loopEnd, 720)
        XCTAssertEqual(w.score, original)
        XCTAssertNil(w.undoName)
        piano.editSelectedNotes("Soften") { $0.velocity = 40 }
        XCTAssertEqual(w.selectedSketch?.notes.map(\.id), ["low", "high"])
        XCTAssertEqual(w.selectedSketch?.notes.last?.velocity, 40)
        XCTAssertEqual(piano.score.loopEnd, 720)
        piano.selectNote("low", trackID: piano.score.tracks[1].id)
        piano.deleteSelection()
        XCTAssertEqual(w.selectedSketch?.bassNoteIDs, [])
        XCTAssertEqual(w.score.tracks, original.tracks)
        XCTAssertEqual(w.playhead, 720)
        XCTAssertEqual(w.selectedNoteIDs, ["other"])
        w.undo()
        XCTAssertTrue(w.pianoEditor === piano)
        XCTAssertEqual(piano.score.tracks[1].notes.first?.id, "low")
        w.undo()
        XCTAssertEqual(w.score, original)
        XCTAssertFalse(w.isDirty)
        XCTAssertEqual(piano.score.tracks[0].notes.first?.velocity, 56)
        w.redo()
        XCTAssertEqual(piano.score.tracks[0].notes.first?.velocity, 40)
        try w.score.validate()
    }

    @MainActor
    func testTextOnlySketchAndIndependentVariantHaveDocumentUndo() async throws {
        let w = Workspace(score: Score())
        w.newSketch()
        let first = try XCTUnwrap(w.selectedSketch)
        XCTAssertEqual(w.panel, .sketchbook)
        XCTAssertTrue(first.notes.isEmpty)
        w.setSketchText("Mara", in: first.id, title: true)
        w.setSketchText("Leave", in: first.id)
        w.setSketchText("Leave the fifth open.", in: first.id)
        w.undo()
        XCTAssertEqual(w.selectedSketch?.name, "Mara")
        XCTAssertEqual(w.selectedSketch?.text, "")
        w.redo()
        let original = try XCTUnwrap(w.selectedSketch)
        let piano = try XCTUnwrap(w.pianoEditor)
        piano.setStepSource(.keyboard)
        piano.enterStep([60: 81, 67: 70])
        XCTAssertEqual(w.selectedSketch?.notes.map(\.pitch), [60, 67])
        let melody = try XCTUnwrap(w.selectedSketch)
        w.duplicateSketch()
        XCTAssertEqual(piano.stepSource, .off)
        XCTAssertNil(piano.onEdited)
        let copy = try XCTUnwrap(w.selectedSketch)
        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertTrue(Set(copy.notes.map(\.id)).isDisjoint(with: melody.notes.map(\.id)))
        XCTAssertEqual(copy.text, original.text)
        piano.editTrack(piano.selectedTrackID, "Stale session") { $0.notes.removeAll() }
        XCTAssertEqual(w.score.motifs, [melody, copy])
        w.undo()
        XCTAssertEqual(w.selectedSketch, melody)
        w.undo()
        XCTAssertEqual(w.selectedSketch, original)
        try w.score.validate()
    }

    @MainActor
    func testCaptureKeepsRelativeTimingAndDoesNotAlterOriginalNotes() async throws {
        let fragment = [Note(id: "a", pitch: 55, start: 960, duration: 240),
                        Note(id: "b", pitch: 64, start: 1200, duration: 240, tieToNext: true),
                        Note(id: "c", pitch: 64, start: 1440)]
        let track = Track(notes: fragment)
        let source = Score(tracks: [track])
        let w = Workspace(score: source)
        w.selectedNoteIDs = ["a", "b"]
        w.captureSketch()
        let sketch = try XCTUnwrap(w.selectedSketch)
        XCTAssertEqual(sketch.notes.map(\.start), [0, 240])
        XCTAssertEqual(sketch.notes.map(\.pitch), [55, 64])
        XCTAssertFalse(sketch.notes[1].tieToNext)
        XCTAssertEqual(sketch.bassNoteIDs, [sketch.notes[0].id])
        XCTAssertEqual(w.score.tracks, [track])
        XCTAssertEqual(w.selectedNoteIDs, ["a", "b"])
        XCTAssertEqual(w.score.passages.first?.motifID, sketch.id)
        XCTAssertEqual(w.score.passages.first?.noteIDs, ["a", "b"])
        try w.score.validate()
        w.undo()
        XCTAssertEqual(w.score, source)
        XCTAssertNil(w.pianoEditor)
    }

    @MainActor
    func testTryUsesTheCurrentTimestampAndDoesNotCreateAScorePassage() async throws {
        var source = document()
        source.tempo = 90
        let w = Workspace(score: source)
        let spot = source.spots[0]
        w.openSketch("mara")
        let preview = try w.sketchPreview(at: spot)
        let piano = try XCTUnwrap(preview.tracks.last)
        XCTAssertEqual(piano.notes.map(\.start), [1440, 1680])
        XCTAssertTrue(piano.solo)
        XCTAssertNil(piano.instrument)
        XCTAssertEqual(piano.program, 0)
        XCTAssertEqual(w.score, source)
        XCTAssertFalse(w.isDirty)
        XCTAssertNil(w.undoName)
        XCTAssertThrowsError(try w.sketchPreview(at: Spot(name: "End", tick: source.lengthTicks - 1)))
    }

    @MainActor
    func testTryAndInsertShareTheTargetAcrossSpotChanges() async throws {
        var score = document()
        score.spots.append(Spot(id: "breath", name: "Breath", tick: 240))
        let w = Workspace(score: score)
        w.seek(to: 480)
        w.openSketch("mara")
        XCTAssertNil(w.spotID)
        XCTAssertEqual(w.sketchTarget?.id, "door")
        XCTAssertEqual(w.sketchInsertionTick(spotID: nil), 480)
        w.spotID = "breath"
        let target = try XCTUnwrap(w.sketchTarget)
        XCTAssertEqual(target.id, "breath")
        XCTAssertEqual(w.sketchInsertionTick(spotID: target.id), 240)
        w.moveSpot(target.id, to: 720)
        let moved = try XCTUnwrap(w.sketchTarget)
        let preview = try w.sketchPreview(at: moved)
        XCTAssertEqual(preview.tracks.last?.notes.first?.start, w.sketchInsertionTick(spotID: target.id))
        w.removeSpot(target.id)
        XCTAssertNil(w.sketchInsertionTick(spotID: target.id))
        XCTAssertFalse(w.insertSketch(on: "vla", spotID: target.id))
        XCTAssertEqual(w.score.tracks, score.tracks)
        XCTAssertEqual(w.sketchTarget?.id, "door")
        XCTAssertTrue(w.insertSketch(on: "vla", spotID: nil))
        XCTAssertEqual(w.selectedNotes.first?.start, 480)
        XCTAssertNil(w.score.passages.first?.spotID)
    }

    @MainActor
    func testDeleteSketchCommandRequiresAnOpenSketch() async throws {
        let w = Workspace(score: document())
        w.openSketch("mara")
        let studio = WritingToolboxTests.Studio(w)
        defer { w.conductor.stop(); studio.window.close() }
        let controller = ApplicationController(workspace: w)
        let menu = controller.makeMenu().root.item(withTitle: "Compose")?.submenu
        let command = try XCTUnwrap(menu?.item(withTitle: "Delete Sketch…") as? ActionItem)
        XCTAssertTrue(command.validateMenuItem(command))
        try await studio.snapshot("SketchDelete")
        var prompted: [String] = []
        w.confirmSketchDeletion = { prompted.append($0.id); return false }
        command.invoke(nil)
        XCTAssertEqual(prompted, ["mara"])
        XCTAssertEqual(w.selectedSketch?.id, "mara")
        XCTAssertNil(w.undoName)
        w.confirmSketchDeletion = { [weak w] sketch in
            w?.setSketchText("Revised idea", in: sketch.id)
            return true
        }
        command.invoke(nil)
        XCTAssertEqual(w.selectedSketch?.text, "Revised idea")
        w.panel = .brief
        XCTAssertFalse(command.validateMenuItem(command))
        w.panel = .sketchbook
        w.confirmSketchDeletion = { _ in true }
        command.invoke(nil)
        XCTAssertTrue(w.score.motifs.isEmpty)
        XCTAssertFalse(command.validateMenuItem(command))
        w.undo()
        XCTAssertTrue(command.validateMenuItem(command))
    }

    @MainActor
    func testDeleteSketchByIDKeepsTheOpenSketchAndBriefInPlace() async throws {
        var source = document()
        source.motifs.append(Motif(id: "other", name: "Mara", text: "A second version."))
        let w = Workspace(score: source)
        defer { w.conductor.stop() }
        w.openSketch("mara")
        let editor = try XCTUnwrap(w.pianoEditor)
        w.confirmSketchDeletion = { $0.id == "other" }
        w.requestSketchDeletion("other")
        XCTAssertTrue(w.pianoEditor === editor)
        XCTAssertEqual(w.sketchID, "mara")
        XCTAssertEqual(w.score.spots, source.spots)
        XCTAssertEqual(w.score.motifs.map(\.id), ["mara"])
        w.undo()
        XCTAssertEqual(w.score, source)

        w.panel = .brief
        w.confirmSketchDeletion = { $0.id == "mara" }
        w.requestSketchDeletion("mara")
        XCTAssertEqual(w.panel, .brief)
        XCTAssertNil(w.pianoEditor)
        XCTAssertEqual(w.score.motifs.map(\.id), ["other"])
        XCTAssertEqual(w.score.brief, source.brief)
        XCTAssertNil(w.score.spots.first?.motifID)
        XCTAssertEqual(w.undoName, "Delete Sketch")
        w.undo()
        XCTAssertEqual(w.score, source)
        XCTAssertEqual(w.panel, .brief)
        w.redo()
        XCTAssertEqual(w.score.motifs.map(\.id), ["other"])
        XCTAssertEqual(w.panel, .brief)
    }

    @MainActor
    func testExternalSketchDeletionSelectsNeighborAndRestoresSelectionOnUndo() async throws {
        var source = document()
        source.motifs.insert(Motif(id: "before", name: "Before"), at: 0)
        source.motifs.append(Motif(id: "after", name: "After"))
        let w = Workspace(score: source)
        defer { w.conductor.stop() }
        w.openSketch("mara")
        let piano = try XCTUnwrap(w.pianoEditor)
        piano.selectNote("high", trackID: "treble")
        var next = source
        try next.removeMotif("mara")
        next.revision += 1
        XCTAssertTrue(w.replace(with: next, action: .poll))
        XCTAssertEqual(w.selectedSketch?.id, "after")
        XCTAssertTrue(w.pianoEditor?.score.tracks.allSatisfy { $0.notes.isEmpty } == true)
        w.undo()
        XCTAssertEqual(w.selectedSketch?.id, "mara")
        XCTAssertEqual(w.pianoEditor?.selectedNoteIDs, ["high"])
        XCTAssertEqual(w.score.spots, source.spots)
        w.redo()
        XCTAssertEqual(w.selectedSketch?.id, "after")
        w.removeSketch("after")
        XCTAssertEqual(w.selectedSketch?.id, "before")
        w.removeSketch("before")
        XCTAssertNil(w.selectedSketch)
        XCTAssertNil(w.sketchID)
        XCTAssertNil(w.pianoEditor)
    }

    @MainActor
    func testInsertLinksTheCopyAndRemovalPreservesTheMusicAndSpot() async throws {
        let source = document()
        let w = Workspace(score: source)
        w.openSketch("mara")
        w.seek(to: source.lengthTicks - 1)
        XCTAssertFalse(w.insertSketch(on: "vla", spotID: nil))
        XCTAssertEqual(w.score, source)
        XCTAssertTrue(w.insertSketch(on: "vla", spotID: w.sketchTarget?.id))
        XCTAssertEqual(w.panel, .score)
        XCTAssertEqual(w.playhead, 1920)
        let passage = try XCTUnwrap(w.score.passages.last)
        XCTAssertEqual(passage.spotID, "door")
        XCTAssertEqual(passage.motifID, "mara")
        XCTAssertEqual(w.selectedNoteIDs, Set(passage.noteIDs))
        XCTAssertEqual(w.selectedNotes.map(\.start), [1920, 2160])
        let inserted = w.score
        w.openSketch("mara")
        w.removeSketch("mara")
        XCTAssertEqual(w.score.tracks, inserted.tracks)
        XCTAssertNil(w.score.spots.first?.motifID)
        XCTAssertNil(w.score.passages.first?.motifID)
        XCTAssertEqual(w.score.passages.first?.spotID, "door")
        XCTAssertNil(w.pianoEditor)
        w.undo()
        XCTAssertEqual(w.score, inserted)
        XCTAssertEqual(w.selectedSketch?.id, "mara")
        w.undo()
        XCTAssertEqual(w.score, source)
    }

    @MainActor
    func testLengthIncludesRestsAndCannotTruncateThePiano() async throws {
        let w = Workspace(score: document())
        w.openSketch("mara")
        let piano = try XCTUnwrap(w.pianoEditor)
        w.setSketchBars(3)
        XCTAssertEqual(w.selectedSketch?.length, 5760)
        XCTAssertEqual(piano.score.lengthTicks, 5760)
        piano.editTrack(piano.selectedTrackID, "Long note") {
            $0.notes.append(Note(id: "tail", start: 3840))
        }
        w.setSketchBars(2)
        XCTAssertEqual(w.selectedSketch?.length, 5760)
        XCTAssertEqual(piano.score.tracks[0].notes.last?.id, "tail")
        w.undo()
        w.setSketchBars(2)
        XCTAssertEqual(piano.score.lengthTicks, 3840)
        XCTAssertEqual(piano.score.loopEnd, 3840)
        try w.score.validate()
    }
}
