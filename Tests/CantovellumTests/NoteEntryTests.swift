import AppKit
import ScoreCore
import XCTest
@testable import Cantovellum

final class NoteEntryTests: XCTestCase {
    @MainActor
    func testDragDurationsRespectNoteStartsGridAndScoreBounds() async {
        let w = Workspace(score: Score(bars: 2, tracks: [Track()]))
        defer { w.conductor.stop() }
        w.snap = 480
        for start in [0, 160, 480] {
            for length in [60, 90, 120, 180, 240, 360, 480, 720, 960, 1440, 1920, 2880] {
                XCTAssertEqual(w.dragDuration(from: start, to: start + length + 2, original: 240), length)
            }
        }
        XCTAssertEqual(w.dragDuration(from: 480, to: 481, original: 240), 60)
        XCTAssertEqual(w.dragDuration(from: 480, to: 805, original: 325), 325)
        XCTAssertEqual(w.dragDuration(from: 3600, to: 4000, original: 180), 240)
        w.snap = 160
        XCTAssertEqual(w.dragDuration(from: 160, to: 480, original: 180), 320)
        XCTAssertEqual(w.dragDuration(from: 160, to: 340, original: 320), 180)
        w.snap = 40
        XCTAssertEqual(w.dragDuration(from: 160, to: 100, original: 240), 40)
    }

    @MainActor
    func testTripletEntryAndLengthModifiersKeepGridIndependent() async throws {
        let w = Workspace(score: Score(bars: 2, tracks: [Track()]))
        defer { w.conductor.stop() }
        w.setLength(240)
        w.snap = 120
        w.toggleTriplet()
        XCTAssertTrue(w.isTriplet)
        XCTAssertEqual(w.duration, 160)
        XCTAssertEqual(w.snap, 120)
        for letter in ["c", "d", "e"] { w.stepLetter(letter, shift: false) }
        let notes = try XCTUnwrap(w.selectedTrack).notes
        XCTAssertEqual(notes.map(\.start), [0, 160, 320])
        XCTAssertEqual(notes.map(\.duration), [160, 160, 160])
        XCTAssertEqual(w.entryTick, 480)
        w.toggleDot()
        XCTAssertTrue(w.isDotted)
        XCTAssertFalse(w.isTriplet)
        XCTAssertEqual(w.duration, 360)
        w.toggleTriplet()
        XCTAssertEqual(w.duration, 160)
        w.toggleTriplet()
        XCTAssertEqual(w.duration, 240)
        w.setLength(1920)
        XCTAssertFalse(w.canToggleTriplet)
        w.toggleTriplet()
        XCTAssertEqual(w.duration, 1920)
        XCTAssertEqual(w.snap, 120)
        for base in Workspace.noteLengths.dropFirst() {
            w.setLength(base)
            w.toggleTriplet()
            let spacing = try XCTUnwrap(Workspace.gridLengths.first { $0.0 == w.duration })
            XCTAssertTrue(spacing.1.hasSuffix(" T"))
            w.snap = spacing.0
            XCTAssertEqual(w.snapped(2 * spacing.0 + 1), 2 * spacing.0)
        }
        try w.score.validate()
    }

    @MainActor
    func testTripletCorrectionsOnlyChangeSelectedNotesAndSupportUndo() async throws {
        let part = Track(notes: [Note(start: 0, duration: 480), Note(start: 480, duration: 480)])
        let w = Workspace(score: Score(tracks: [part]))
        defer { w.conductor.stop() }
        w.setLength(120)
        w.selectNote(part.notes[0].id, trackID: part.id)
        XCTAssertTrue(w.correcting)
        w.toggleTriplet()
        XCTAssertEqual(w.selectedTrack?.notes.map(\.duration), [320, 480])
        XCTAssertTrue(w.isTriplet)
        XCTAssertEqual(w.duration, 120)
        w.undo()
        XCTAssertEqual(w.selectedTrack, part)
        w.redo()
        w.selectedNoteIDs = Set(part.notes.map(\.id))
        XCTAssertFalse(w.canToggleTriplet)
        XCTAssertFalse(w.canToggleDot)
        w.toggleTriplet()
        XCTAssertEqual(w.selectedTrack?.notes.map(\.duration), [320, 480])
        try w.score.validate()
    }

    @MainActor
    func testPaletteMarksApplyToKeyboardAndChordEntryUntilCleared() async throws {
        let w = Workspace(score: Score(bars: 2, tracks: [Track()]), sounds: SoundStore { SoundLibrary() })
        defer { w.conductor.stop() }
        w.setLength(240)
        w.togglePaletteMark(.accent)
        w.togglePaletteMark(.sulPonticelloTremolo)
        let marks: [Articulation] = [.sulPonticelloTremolo, .accent]
        XCTAssertFalse(w.isDirty)
        w.stepLetter("c", shift: false)
        XCTAssertEqual(w.selectedNotes.first?.marks, marks)
        w.write([64: 90, 67: 90], at: w.entryTick, length: 240, step: true)
        XCTAssertEqual(w.selectedNotes.map(\.marks), [marks, marks])
        w.togglePaletteMark(.normal)
        XCTAssertTrue(w.nextMarks.isEmpty)
        XCTAssertEqual(w.selectedNotes.commonMarks, marks)
        w.undo()
        XCTAssertEqual(w.selectedTrack?.notes.map(\.marks), [marks])
        w.redo()
        XCTAssertEqual(w.selectedTrack?.notes.map(\.marks), [marks, marks, marks])
        try w.score.validate()
    }

    @MainActor
    func testGridAndLengthRespectBarBoundaries() async {
        let w = Workspace(score: Score(numerator: 6, denominator: 8, bars: 4, tracks: [Track()]))
        XCTAssertEqual(w.tool, .pointer)
        w.snap = 960
        XCTAssertEqual(w.snapped(1440), 1440)
        XCTAssertEqual(w.snapped(1290), 1440)
        XCTAssertEqual(w.snapped(2060), 2400)
        XCTAssertEqual(w.snapped(2840), 2880)
        XCTAssertEqual(w.snapped(7000), w.score.lengthTicks)
        w.placeCaret(at: 1680)
        w.setLength(480)
        w.toggleDot()
        w.snap = 120
        XCTAssertEqual(w.duration, 720)
        XCTAssertEqual(w.entryTick, 1680)
        XCTAssertEqual(w.tool, .pointer)
        w.setLength(240)
        XCTAssertEqual(w.duration, 240)
        XCTAssertEqual(w.snap, 120)
        XCTAssertFalse(w.isDirty)
    }

    @MainActor
    func testDottedNaturalAndCrossBarSharp() async throws {
        let w = Workspace(score: Score(numerator: 6, denominator: 8, key: 2, bars: 4, tracks: [Track()]))
        defer { w.conductor.stop() }
        w.placeCaret(at: 1680)
        w.setLength(480)
        w.toggleDot()
        w.setAccidental(0)
        w.stepLetter("f", shift: false)
        XCTAssertNil(w.accidental)
        let first = try XCTUnwrap(w.selectedNotes.first)
        XCTAssertEqual(first.pitch, 65)
        XCTAssertEqual(first.spelling, "F4")
        XCTAssertEqual(first.start, 1680)
        XCTAssertEqual(first.duration, 720)
        XCTAssertEqual(w.entryTick, 2400)
        w.setLength(240)
        w.writeRest()
        XCTAssertEqual(w.entryTick, 2640)
        w.setLength(480)
        w.stepLetter("f", shift: false)
        let last = try XCTUnwrap(w.selectedNotes.first)
        XCTAssertEqual(last.pitch, 66)
        XCTAssertEqual(last.start, 2640)
        XCTAssertEqual(last.duration, 480)
        XCTAssertEqual(w.playhead, 0)
        XCTAssertEqual(w.selectedTrack?.performanceNotes.count, 2)
        w.undo()
        XCTAssertEqual(w.entryTick, 2640)
        w.redo()
        XCTAssertEqual(w.entryTick, 3120)
        try w.score.validate()
    }

    @MainActor
    func testChordCorrectionCancellationAndRemoval() async throws {
        let part = Track(name: "Bob", program: 73, controls: [Control(tick: 1, number: 11, value: 88)])
        let w = Workspace(score: Score(tracks: [part]))
        defer { w.conductor.stop() }
        w.setLength(480)
        w.stepLetter("c", shift: false)
        w.stepLetter("d", shift: true)
        XCTAssertEqual(w.selectedTrack?.notes.map(\.pitch), [60, 62])
        XCTAssertEqual(w.selectedTrack?.notes.map(\.start), [0, 0])
        XCTAssertEqual(w.entryTick, 480)
        let selected = w.selectedNoteIDs
        w.resolveConflict = { conflict, _, _, _ in
            XCTAssertEqual(conflict.held.count, 2)
            XCTAssertFalse(conflict.canAdd)
            return .cancel
        }
        w.write([68: 92], at: 240, length: 480)
        XCTAssertEqual(w.selectedNoteIDs, selected)
        XCTAssertEqual(w.entryTick, 480)
        w.chooseTool(.pointer)
        XCTAssertEqual(w.selectedNotes.count, 2)
        w.selectNote(try XCTUnwrap(selected.first), trackID: part.id)
        w.setLength(240)
        XCTAssertEqual(w.selectedTrack?.notes.map(\.duration), [480, 240])
        w.undo()
        XCTAssertEqual(w.selectedNotes.first?.duration, 480)
        w.redo()
        XCTAssertEqual(w.selectedNotes.first?.duration, 240)
        let before = w.score
        w.removeTrack(part.id)
        XCTAssertNil(w.selectedTrack)
        w.undo()
        XCTAssertEqual(w.score, before)
        XCTAssertEqual(w.selectedNoteIDs, selected)
        XCTAssertEqual(w.entryTick, 240)
        XCTAssertEqual(w.selectedTrack?.controls, part.controls)
    }

    @MainActor
    func testAddNoteAtCaretHonorsCancel() async throws {
        let w = Workspace()
        defer { w.conductor.stop() }
        let original = w.score
        var prompts = 0
        w.resolveConflict = { _, _, tick, _ in
            prompts += 1
            XCTAssertEqual(tick, 0)
            return .cancel
        }
        w.addNoteAtCaret()
        XCTAssertEqual(prompts, 0)
        XCTAssertEqual(w.score, original)
        XCTAssertEqual(w.entryTick, 0)
        w.write([35: 96], at: 0, length: 240)
        XCTAssertEqual(prompts, 1)
        XCTAssertEqual(w.score, original)
        w.placeCaret(at: 4 * w.score.ticksPerBar)
        w.addNoteAtCaret()
        XCTAssertEqual(w.playhead, 0)
        XCTAssertEqual(w.selectedNotes.first?.start, 5760)
        XCTAssertEqual(w.entryTick, 6000)
        XCTAssertEqual(prompts, 1)
    }

    @MainActor
    func testReplacementProtectsLaterAttacks() async {
        let part = Track(notes: [Note(start: 0, duration: 480), Note(start: 480, duration: 240)])
        let w = Workspace(score: Score(tracks: [part]))
        defer { w.conductor.stop() }
        w.resolveConflict = { _, _, _, _ in .replace }
        w.write([72: 92], at: 240, length: 480)
        XCTAssertEqual(w.selectedTrack?.notes.map(\.duration), [240, 240, 240])
        XCTAssertEqual(w.selectedTrack?.notes[1], part.notes[1])
        w.undo()
        XCTAssertEqual(w.selectedTrack, part)
    }

    @MainActor
    func testStepUsesWritingPositionAndDuration() async {
        let w = Workspace(score: .empty())
        w.placeCaret(at: 960)
        w.setLength(480)
        w.snap = 120
        w.setStepSource(.keyboard)
        w.enterStep([60: 91, 64: 79])
        XCTAssertEqual(w.selectedNotes.map(\.duration), [480,480])
        XCTAssertEqual(w.selectedNotes.map(\.start), [960,960])
        XCTAssertEqual(w.entryTick, 1440)
        w.setStepSource(.off)
        w.undo()
        XCTAssertEqual(w.entryTick, 960)
        XCTAssertEqual(w.playhead, 0)
    }
}
