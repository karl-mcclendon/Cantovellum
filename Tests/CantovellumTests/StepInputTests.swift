import AppKit
import CoreMIDI
import ScoreCore
import XCTest
@testable import Cantovellum

final class StepInputTests: XCTestCase {
    func testCoreMIDINoteEvents() throws {
        var list = MIDIEventList()
        let initial = MIDIEventListInit(&list, ._1_0)
        let messages: [UInt32] = [
            MIDI1UPControlChange(0, 0, 11, 80),
            MIDI1UPNoteOn(0, 0, 60, 99),
            MIDI1UPNoteOn(0, 1, 60, 70),
            MIDI1UPNoteOff(0, 0, 60, 30),
            MIDI1UPNoteOn(0, 1, 60, 0)
        ]
        XCTAssertNotNil(MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, initial, 0, messages.count, messages))
        let events = StepMessage.decode(&list)
        XCTAssertEqual(events.map(\.velocity), [99, 70, 0, 0])
        XCTAssertEqual(events.map(\.key), [60, 188, 60, 188])
        var chord = StepChord()
        for event in events.dropLast() { XCTAssertNil(chord.process(event)) }
        XCTAssertEqual(chord.process(try XCTUnwrap(events.last)), [60: 70])
        XCTAssertTrue(chord.isEmpty)
    }

    func testChordCommitsOnLastRelease() {
        var entry = StepChord()
        XCTAssertNil(entry.process(StepMessage(key: 0, pitch: 60, velocity: 87)))
        XCTAssertNil(entry.process(StepMessage(key: 4, pitch: 64, velocity: 95)))
        XCTAssertNil(entry.process(StepMessage(key: 0, pitch: 60, velocity: 0)))
        XCTAssertEqual(entry.process(StepMessage(key: 4, pitch: 64, velocity: 0)), [60: 87, 64: 95])
        XCTAssertNil(entry.process(StepMessage(key: 4, pitch: 64, velocity: 0)))
    }

    @MainActor
    func testStepCancelsHeldKeysOnTextFocusAndModifiedRelease() async throws {
        _ = NSApplication.shared
        let w = Workspace(score: .empty())
        let window = EditorWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 280),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.workspace = w
        defer { w.conductor.stop(); window.close() }
        let field = NSTextView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(field)
        func key(_ text: String, down: Bool, modifiers: NSEvent.ModifierFlags = []) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero,
                modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: text == "a" ? 0 : 1))
            window.sendEvent(event)
        }
        w.tool = .eraser
        w.setStepSource(.keyboard)
        XCTAssertEqual(w.tool, .pointer)
        try key("a", down: true)
        XCTAssertFalse(w.stepChord.isEmpty)
        XCTAssertTrue(window.makeFirstResponder(field))
        XCTAssertTrue(w.stepChord.isEmpty)
        try key("a", down: false)
        XCTAssertTrue(window.makeFirstResponder(nil))
        try key("a", down: true)
        try key("a", down: false, modifiers: .option)
        XCTAssertTrue(w.stepChord.isEmpty)
        try key("s", down: true)
        try key("s", down: false)
        XCTAssertEqual(w.selectedTrack?.notes.map(\.pitch), [62])
        try key("n", down: true)
        XCTAssertEqual(w.stepSource, .off)
        XCTAssertEqual(w.tool, .pencil)
    }

    @MainActor
    func testStepUndoRestoresInsertionPoint() async throws {
        let w = Workspace(score: .empty())
        XCTAssertEqual(w.stepSource, .off)
        w.setStepSource(.keyboard)
        XCTAssertTrue(w.handleStepKey("r", down: true, repeating: false))
        XCTAssertEqual(w.playhead, 240)
        w.enterStep([60: 89, 64: 93])
        XCTAssertEqual(w.selectedNotes.map(\.pitch), [60, 64])
        XCTAssertEqual(w.selectedNotes.map(\.start), [240, 240])
        XCTAssertEqual(w.selectedNotes.map(\.velocity), [89, 93])
        XCTAssertEqual(w.playhead, 480)
        w.undo()
        XCTAssertEqual(w.playhead, 240)
        XCTAssertFalse(w.isDirty)
        w.redo()
        XCTAssertEqual(w.selectedNotes.count, 2)
        XCTAssertEqual(w.playhead, 480)
        w.seek(to: w.score.lengthTicks - 50)
        w.enterStep([65: 90])
        XCTAssertEqual(w.selectedNotes.first?.duration, 50)
        XCTAssertEqual(w.playhead, w.score.lengthTicks)
        w.replace(with: .empty())
        XCTAssertEqual(w.tool, .pointer)
        XCTAssertEqual(w.stepSource, .off)
        XCTAssertEqual(w.playhead, 0)
    }

    func testKeyLabelsAndScoreLength() throws {
        let score = Score(key: -1, mode: .minor, bars: 4, tracks: [Track(notes: [Note(start: 3840)])])
        XCTAssertEqual(score.keyLabel, "Dm")
        XCTAssertEqual(Score(key: 7, mode: .minor).keyLabel, "A♯m")
        XCTAssertEqual(Score(key: -7).keyLabel, "C♭")
        XCTAssertThrowsError(try score.resized(title: "Score", bars: 2))
        XCTAssertThrowsError(try score.resized(title: " ", bars: 4))
        let longer = try score.resized(title: "Sketch", bars: 12)
        XCTAssertEqual(longer.loopEnd, longer.lengthTicks)
        XCTAssertEqual(longer.title, "Sketch")
        XCTAssertEqual(longer.tracks, score.tracks)
        XCTAssertEqual(longer.mode, .minor)
    }
}
