import AppKit
import Combine
import ScoreCore
import XCTest
@testable import Cantovellum
@testable import Orchestra

final class AuthoringTests: XCTestCase {
    typealias Studio = WritingToolboxTests.Studio

    @MainActor
    func testWatersideViolinRewriteAndAuditionInBothEditors() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let original = try ScoreStore.load(root.appendingPathComponent("Examples/Waterside.canto"))
        let violin = try XCTUnwrap(original.tracks.first { $0.id == "vn" })
        let phrase = violin.notes.filter { (3840..<4800).contains($0.start) }
        let following = try XCTUnwrap(violin.notes.first { $0.start == 4800 })
        for panel in [EditorPanel.score, .pianoRoll] {
            let player = Conductor(beforePreparing: { _ in }, output: {})
            let w = Workspace(score: original, conductor: player)
            w.panel = panel
            w.seek(to: 1920)
            for note in phrase { w.selectNote(note.id, trackID: violin.id, extending: true) }
            let studio = Studio(w, size: .init(width: 1440, height: 900))
            defer { player.reset(); studio.window.close() }
            XCTAssertEqual(w.auditionRange, 3840..<4800)
            try await studio.snapshot("Violin-\(panel.rawValue)-Selected")
            try studio.key(" ", 49, modifiers: .shift)
            XCTAssertTrue(w.isPreviewing)
            XCTAssertFalse(w.transportScore.loopEnabled)
            XCTAssertEqual(w.transportScore.tracks, original.tracks)
            XCTAssertEqual(w.returnPosition, 1920)
            try studio.key(" ", 49)
            XCTAssertFalse(w.isPreviewing)
            XCTAssertEqual(w.playhead, 1920)
            XCTAssertEqual(w.score, original)
            try studio.key("\u{7f}", 51)
            XCTAssertEqual(w.entryTick, 3840)
            try studio.key("n", 45)
            try studio.key("4", 21)
            for (text, code) in [("a", 0), ("c", 8), ("d", 2), ("c", 8)] {
                try studio.key(text, UInt16(code))
            }
            let replacement = try XCTUnwrap(w.selectedTrack).notes.filter { (3840..<4800).contains($0.start) }
            XCTAssertEqual(replacement.map(\.pitch), [69, 72, 74, 72])
            XCTAssertEqual(replacement.map(\.start), phrase.map(\.start))
            XCTAssertEqual(replacement.map(\.duration), [240, 240, 240, 240])
            XCTAssertEqual(w.entryTick, 4800)
            XCTAssertTrue(w.selectedTrack?.notes.contains(following) == true)
            XCTAssertEqual(w.auditionRange, 3840..<4800)
            XCTAssertEqual(w.playhead, 1920)
            try await studio.snapshot("Violin-\(panel.rawValue)-Written")
            try studio.key(" ", 49, modifiers: .shift)
            XCTAssertTrue(w.isPreviewing)
            try studio.key("\u{1b}", 53)
            XCTAssertTrue(w.entering)
            XCTAssertEqual(w.playhead, 1920)
            try studio.key("v", 9)
            XCTAssertEqual(w.selectedNotes, replacement)
            try studio.key("\u{f700}", 126)
            XCTAssertEqual(w.selectedNotes.map(\.pitch), [70, 73, 75, 73])
            try studio.key(" ", 49, modifiers: .shift)
            w.undo()
            XCTAssertFalse(w.isPreviewing)
            XCTAssertEqual(w.selectedNotes, replacement)
            XCTAssertEqual(w.playhead, 1920)
            try studio.key("n", 45)
            XCTAssertEqual(w.entryTick, 4800)
            try w.score.validate()
        }
    }

    @MainActor
    func testBarlineShortcutsWithAndWithoutShiftInSixEight() async throws {
        let w = Workspace(score: Score(numerator: 6, denominator: 8, bars: 3, tracks: [Track()]))
        let studio = Studio(w)
        defer { w.conductor.stop(); studio.window.close() }
        w.placeCaret(at: 240)
        let keys: [(String, String, NSEvent.ModifierFlags)] = [(",", ".", []), ("<", ">", .shift)]
        for (back, forward, modifiers) in keys {
            w.seek(to: 2161)
            for tick in [1440, 0, 0] {
                try studio.key(back, 43, modifiers: modifiers)
                XCTAssertEqual(w.playhead, tick, back)
            }
            w.seek(to: 2161)
            for tick in [2880, 4320, 4320] {
                try studio.key(forward, 47, modifiers: modifiers)
                XCTAssertEqual(w.playhead, tick, forward)
            }
        }
        XCTAssertEqual(w.entryTick, 240)
        XCTAssertFalse(w.isDirty)
    }

    @MainActor
    func testForwardToFinalBarlineDuringPlaybackStopsAtScoreEnd() async throws {
        let player = Conductor(beforePreparing: { _ in }, output: { try await Task.sleep(for: .seconds(30)) })
        let w = Workspace(score: Score(bars: 2, tracks: [Track()]), conductor: player)
        let studio = Studio(w)
        defer { player.reset(); studio.window.close() }
        w.seek(to: 2400)
        w.togglePlayback()
        let deadline = ContinuousClock.now + .seconds(5)
        while w.isLoading, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(w.isPlaying)
        try studio.key(".", 47)
        XCTAssertEqual(w.playhead, w.score.lengthTicks)
        XCTAssertFalse(w.isPlaying || w.isLoading)
    }

    @MainActor
    func testStepSurvivesTransportAndCancelsUnfinishedChordsInSixEight() async throws {
        let player = Conductor(beforePreparing: { _ in }, output: {})
        let w = Workspace(score: Score(numerator: 6, denominator: 8, bars: 5, tracks: [Track()]), conductor: player)
        let studio = Studio(w)
        defer { player.reset(); studio.window.close() }
        w.setCycle(1440..<4320)
        let cycled = w.score
        w.seek(to: 3600)
        w.placeCaret(at: 240)
        w.setStepSource(.keyboard)
        try studio.key("x", 7)
        try studio.key("a", 0)
        try studio.key("[", 33)
        XCTAssertEqual(w.playhead, 2160)
        XCTAssertEqual(w.position(w.playhead), "2.4")
        XCTAssertEqual(w.entryTick, 240)
        try studio.key("a", 0, up: true)
        try studio.key("]", 30)
        XCTAssertEqual(w.playhead, 3600)
        try studio.key("a", 0)
        try studio.key("\r", 36)
        XCTAssertEqual(w.playhead, 0)
        XCTAssertTrue(w.playbackScore.loopIntro)
        XCTAssertEqual(w.playbackScore.playbackStart(from: 0), 0)
        try studio.key(" ", 49)
        XCTAssertTrue(w.stepSuspended)
        try studio.key("a", 0, up: true)
        try studio.key("d", 2)
        try studio.key(" ", 49)
        try studio.key("d", 2, up: true)
        XCTAssertFalse(w.stepSuspended)
        XCTAssertEqual(w.stepSource, .keyboard)
        XCTAssertEqual(w.stepOctave, 5)
        XCTAssertEqual(w.entryTick, 240)
        XCTAssertEqual(w.score, cycled)
        try studio.key("a", 0)
        try studio.key("a", 0, up: true)
        XCTAssertEqual(w.selectedNotes.map(\.pitch), [72])
        XCTAssertEqual(w.entryTick, 480)
        w.seek(to: 1440)
        XCTAssertFalse(w.playbackScore.loopIntro)
    }

    @MainActor
    func testChordRestBackspaceModifiersAndAnchoredSelection() async throws {
        let w = Workspace(score: Score(bars: 2, tracks: [Track()]))
        let studio = Studio(w)
        defer { w.conductor.stop(); studio.window.close() }
        try studio.key("4", 21)
        try studio.key("7", 26)
        XCTAssertFalse(w.entering)
        XCTAssertEqual(w.duration, 360)
        try studio.key("8", 28)
        XCTAssertEqual(w.duration, 160)
        XCTAssertEqual(w.snap, 240)
        try studio.key("n", 45)
        try studio.key("c", 8)
        try studio.key("e", 14, modifiers: .shift)
        let chord = try XCTUnwrap(w.selectedTrack).notes
        XCTAssertEqual(chord.map(\.pitch), [60, 64])
        XCTAssertEqual(w.entryTick, 160)
        try studio.key("e", 14, modifiers: .shift)
        XCTAssertEqual(w.selectedTrack?.notes, chord)
        try studio.key("0", 29)
        XCTAssertEqual(w.entryTick, 320)
        try studio.key("\u{7f}", 51)
        XCTAssertEqual(w.entryTick, 160)
        try studio.key("\u{7f}", 51)
        XCTAssertEqual(w.entryTick, 0)
        XCTAssertEqual(w.selectedTrack?.notes, [])
        w.undo()
        XCTAssertEqual(w.selectedTrack?.notes, chord)
        XCTAssertEqual(w.entryTick, 160)
        try studio.key("f", 3)
        try studio.key("v", 9)
        XCTAssertEqual(w.selectedNotes.count, 3)
        try studio.key("\u{f702}", 123, modifiers: .option)
        try studio.key("\u{f703}", 124, modifiers: [.option, .shift])
        XCTAssertEqual(w.selectedNotes, chord)
        try studio.key("\u{f703}", 124, modifiers: [.option, .shift])
        XCTAssertEqual(w.selectedNotes.count, 3)
        try studio.key("\u{f702}", 123, modifiers: [.option, .shift])
        XCTAssertEqual(w.selectedNotes, chord)
        try studio.key("5", 23)
        XCTAssertEqual(w.selectedTrack?.notes.map(\.duration), [120, 120, 160])
        XCTAssertEqual(w.duration, 160)
        XCTAssertEqual(w.entryTick, 120)
    }

    @MainActor
    private func canvas(_ panel: EditorPanel, in studio: Studio) throws
        -> (view: NSView, position: (Int) -> NSPoint, handle: (Int) -> NSPoint) {
        if panel == .score {
            let staff = try XCTUnwrap(studio.find(StaffCanvas.self))
            return (staff, { tick in
                NSPoint(x: staff.grid.x(tick) - staff.offset.x,
                        y: staff.staff.rows[0].y(28, space: staff.grid.space) - staff.offset.y)
            }, { tick in
                NSPoint(x: staff.grid.x(tick) - staff.offset.x, y: staff.staff.rows[0].bottom - 9 - staff.offset.y)
            })
        }
        let roll = try XCTUnwrap(studio.find(RollCanvas.self))
        let y: CGFloat = 24 + (127 - 60) * 16 + 8
        return (roll, { NSPoint(x: 60 + CGFloat($0) * 0.2 + 1, y: y) },
                      { NSPoint(x: 60 + CGFloat($0) * 0.2 - 2, y: y) })
    }

    @MainActor
    func testDottedResizeAndDragEntryInBothEditors() async throws {
        for panel in [EditorPanel.score, .pianoRoll] {
            let note = Note(pitch: 60, start: 480, duration: 240)
            let track = Track(notes: [note])
            let w = Workspace(score: Score(bars: 2, tracks: [track]))
            w.panel = panel
            w.selectNote(note.id, trackID: track.id)
            let studio = Studio(w)
            defer { w.conductor.stop(); studio.window.close() }
            await Task.yield()
            studio.host.layoutSubtreeIfNeeded()
            let (view, position, handle) = try canvas(panel, in: studio)
            let original = w.score
            try studio.mouse(.leftMouseDown, in: view, at: handle(720))
            try studio.mouse(.leftMouseDragged, in: view, at: handle(840))
            XCTAssertEqual(w.score, original)
            if let staff = view as? StaffCanvas { XCTAssertEqual(staff.guide?.duration, 360) }
            try await studio.snapshot("DottedResize-\(panel)")
            try studio.mouse(.leftMouseUp, in: view, at: handle(840))
            XCTAssertEqual(w.selectedNotes.map(\.start), [480])
            XCTAssertEqual(w.selectedNotes.map(\.duration), [360])
            XCTAssertTrue(w.isDotted)
            XCTAssertEqual(w.entryTick, 840)
            w.undo()
            XCTAssertEqual(w.score, original)
            w.chooseTool(.pencil)
            await Task.yield()
            studio.host.layoutSubtreeIfNeeded()
            try studio.mouse(.leftMouseDown, in: view, at: position(1680))
            try studio.mouse(.leftMouseDragged, in: view, at: position(1860))
            try studio.mouse(.leftMouseUp, in: view, at: position(1860))
            XCTAssertEqual(w.selectedNotes.map(\.start), [1680])
            XCTAssertEqual(w.selectedNotes.map(\.duration), [180])
            XCTAssertEqual(w.entryTick, 1860)
            XCTAssertEqual(w.duration, 240)
            XCTAssertEqual(w.snap, 240)
            w.chooseTool(.pointer)
            await Task.yield()
            studio.host.layoutSubtreeIfNeeded()
            try studio.mouse(.leftMouseDown, in: view, at: handle(1860))
            try studio.mouse(.leftMouseDragged, in: view, at: handle(1920))
            try studio.mouse(.leftMouseUp, in: view, at: handle(1920))
            XCTAssertEqual(w.selectedNotes.map(\.duration), [240])
            w.undo()
            XCTAssertEqual(w.selectedTrack?.notes.last?.duration, 180)
            w.undo()
            XCTAssertEqual(w.score, original)
        }
    }

    @MainActor
    func testPianoRollGroupResizeUsesGrabbedNoteAndOptionBypassesSnap() async throws {
        let part = Track(notes: [Note(pitch: 60, start: 480, duration: 240), Note(pitch: 64, start: 960, duration: 480)])
        let w = Workspace(score: Score(bars: 1, tracks: [part]))
        w.panel = .pianoRoll
        w.selectedNoteIDs = Set(part.notes.map(\.id))
        let studio = Studio(w)
        defer { w.conductor.stop(); studio.window.close() }
        await Task.yield()
        studio.host.layoutSubtreeIfNeeded()
        let (roll, _, handle) = try canvas(.pianoRoll, in: studio)
        for flags: NSEvent.ModifierFlags in [[], .option] {
            try studio.mouse(.leftMouseDown, in: roll, at: handle(720), modifiers: flags)
            try studio.mouse(.leftMouseDragged, in: roll, at: handle(845), modifiers: flags)
            try studio.mouse(.leftMouseUp, in: roll, at: handle(845), modifiers: flags)
            XCTAssertEqual(w.selectedNotes.map(\.duration), flags.isEmpty ? [360, 600] : [365, 605])
            w.undo()
            XCTAssertEqual(w.selectedTrack, part)
        }
    }

    @MainActor
    func testOneShotEntryCancelledDragsAndRulerGesturesInBothEditors() async throws {
        for panel in [EditorPanel.score, .pianoRoll] {
            let w = Workspace(score: Score(bars: 3, tracks: [Track()]))
            w.panel = panel
            let studio = Studio(w)
            defer { w.conductor.stop(); studio.window.close() }
            await Task.yield()
            studio.host.layoutSubtreeIfNeeded()
            let (view, position, _) = try canvas(panel, in: studio)
            try studio.click(view, at: position(480))
            XCTAssertEqual(w.entryTick, 480)
            XCTAssertNil(w.undoName)
            try studio.click(view, at: position(480), modifiers: .command)
            XCTAssertFalse(w.entering)
            XCTAssertEqual(w.selectedNotes.map(\.start), [480])
            XCTAssertEqual(w.selectedNotes.map(\.duration), [240])
            let selection = w.selectedNoteIDs
            let written = w.score
            await Task.yield()
            studio.host.layoutSubtreeIfNeeded()
            try studio.mouse(.leftMouseDown, in: view, at: position(960))
            try studio.mouse(.leftMouseDragged, in: view, at: position(1440))
            try studio.key("\u{1b}", 53)
            try studio.mouse(.leftMouseUp, in: view, at: position(1440))
            XCTAssertEqual(w.selectedNoteIDs, selection)
            XCTAssertEqual(w.entryTick, 720)
            try studio.key("n", 45)
            try studio.mouse(.leftMouseDown, in: view, at: position(960))
            try studio.mouse(.leftMouseDragged, in: view, at: position(1440))
            try studio.key("\u{1b}", 53)
            try studio.mouse(.leftMouseUp, in: view, at: position(1440))
            XCTAssertEqual(w.score, written)
            XCTAssertTrue(w.entering)
            XCTAssertEqual(w.entryTick, 720)
            let a = NSPoint(x: position(480).x, y: view.visibleRect.minY + 10)
            let b = NSPoint(x: position(1440).x, y: a.y)
            try studio.click(view, at: a)
            XCTAssertEqual(w.playhead, 480)
            try studio.mouse(.leftMouseDown, in: view, at: a)
            try studio.mouse(.leftMouseDragged, in: view, at: b)
            try studio.mouse(.leftMouseUp, in: view, at: b)
            XCTAssertTrue(w.score.loopEnabled)
            XCTAssertEqual(w.score.loopStart, 480)
            XCTAssertEqual(w.score.loopEnd, 1440)
            XCTAssertEqual(w.entryTick, 720)
            w.undo()
            XCTAssertEqual(w.score, written)
            w.undo()
            XCTAssertNil(w.undoName)
            XCTAssertTrue(w.selectedTrack?.notes.isEmpty == true)
        }
    }

    @MainActor
    func testRestOverMusicAndConflictingEntryPreserveTheScore() async throws {
        let held = Note(pitch: 64, start: 0, duration: 480)
        let part = Track(notes: [held, Note(pitch: 69, start: 480, duration: 120)])
        let w = Workspace(score: Score(bars: 1, tracks: [part]))
        defer { w.conductor.stop() }
        w.chooseTool(.pencil)
        w.resolveConflict = { _, _, _, _ in XCTFail("Rest must not prompt"); return .cancel }
        w.writeRest()
        XCTAssertEqual(w.entryTick, 240)
        XCTAssertEqual(w.selectedTrack, part)
        XCTAssertNil(w.undoName)
        let entry = w.entryRun
        w.resolveConflict = { conflict, _, tick, _ in
            XCTAssertEqual(tick, 240)
            XCTAssertEqual(conflict.held, [held])
            XCTAssertEqual(conflict.nextStart, 480)
            return .cancel
        }
        w.write([65: 90], at: 240, length: 480)
        XCTAssertEqual(w.entryRun, entry)
        XCTAssertEqual(w.selectedTrack, part)
        XCTAssertNil(w.undoName)
        w.resolveConflict = { conflict, _, _, _ in
            XCTAssertTrue(conflict.canAdd)
            return .chord
        }
        w.placeCaret(at: 0)
        w.write([67: 90], at: 0, length: 480)
        XCTAssertEqual(w.selectedTrack?.notes.map(\.pitch), [64, 69, 67])
        w.deleteAtCursor()
        XCTAssertEqual(w.selectedTrack, part)
    }

    @MainActor
    func testAuditionReachesEndOnceAndRestoresPausedPlayhead() async throws {
        let player = Conductor(beforePreparing: { _ in }, output: {})
        let track = Track(notes: [Note(start: 480, duration: 240), Note(start: 960, duration: 480)])
        let w = Workspace(score: Score(bars: 3, tracks: [track], loopEnabled: true), conductor: player)
        defer { player.reset() }
        w.seek(to: 2160)
        w.selectAllNotes()
        var positions = [Int]()
        let changes = player.$tick.sink { positions.append($0) }
        defer { changes.cancel() }
        w.hearPhrase()
        let deadline = ContinuousClock.now + .seconds(5)
        while w.isPreviewing, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(positions, [2160, 480, 1440, 2160])
        XCTAssertFalse(w.isPlaying || w.isPreviewing || w.isLoading)
        XCTAssertEqual(w.entryTick, 1440)
        XCTAssertTrue(w.score.loopEnabled)
        XCTAssertFalse(w.isDirty)
        w.placeCaret(at: w.score.lengthTicks - 120)
        XCTAssertEqual(w.auditionRange, (w.score.lengthTicks - 120)..<w.score.lengthTicks)
    }

    @MainActor
    func testPasteUsesCaretAndRejectsDuplicateOnsetsWithoutChangingHistory() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let part = Track(notes: [Note(pitch: 62, start: 0, duration: 240), Note(pitch: 64, start: 240, duration: 240)])
        let w = Workspace(score: Score(bars: 4, tracks: [part]))
        defer { w.conductor.stop() }
        w.selectAllNotes()
        w.copySelection(to: board)
        w.seek(to: 1920)
        w.placeCaret(at: 720)
        w.chooseTool(.pencil)
        w.pasteNotes(from: board)
        XCTAssertEqual(w.auditionRange, 720..<1200)
        XCTAssertEqual(w.selectedNotes.map(\.start), [720, 960])
        XCTAssertEqual(w.entryTick, 1200)
        XCTAssertEqual(w.playhead, 1920)
        let pasted = w.score
        w.chooseTool(.pointer)
        w.moveSelectedNotes(ticks: -720, semitones: 0)
        XCTAssertEqual(w.score, pasted)
        w.placeCaret(at: 720)
        w.pasteNotes(from: board)
        XCTAssertEqual(w.score, pasted)
        XCTAssertEqual(w.entryTick, 720)
        w.undo()
        XCTAssertEqual(w.selectedTrack, part)
        XCTAssertEqual(w.playhead, 1920)
        XCTAssertNil(w.undoName)
    }
}
