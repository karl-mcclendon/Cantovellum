import AppKit
import ScoreCore
import XCTest
@testable import Cantovellum

final class StepInputTests: XCTestCase {
    @MainActor
    func testStepKeysSpanOneChromaticOctave() async {
        let w = Workspace(score: .empty())
        w.setStepSource(.keyboard)
        XCTAssertEqual(Workspace.stepKeys, ["a", "w", "s", "e", "d", "f", "t", "g", "y", "h", "u", "j", "k"])
        XCTAssertEqual(Workspace.stepKeys.indices.map { w.stepPitch($0) }, Array(60...72))
        XCTAssertTrue(w.handleStepKey("x", down: true, repeating: true))
        XCTAssertEqual(w.stepOctave, 4)
        for _ in 0..<12 { XCTAssertTrue(w.handleStepKey("z", down: true, repeating: false)) }
        XCTAssertEqual(w.stepPitch(0), 0)
        for _ in 0..<12 { XCTAssertTrue(w.handleStepKey("x", down: true, repeating: false)) }
        XCTAssertEqual(w.stepPitch(12), 120)
        XCTAssertFalse(w.handleStepKey("n", down: true, repeating: false))
    }

    @MainActor
    func testChordKeepsOriginalPitchesAcrossOctaveChangeUntilLastRelease() async {
        let w = Workspace(score: .empty())
        defer { w.conductor.stop() }
        w.setStepSource(.keyboard)
        XCTAssertTrue(w.handleStepKey("a", down: true, repeating: false))
        XCTAssertTrue(w.stepChord.isHeld(0))
        XCTAssertTrue(w.handleStepKey("x", down: true, repeating: false))
        XCTAssertTrue(w.handleStepKey("a", down: true, repeating: true))
        XCTAssertTrue(w.handleStepKey("d", down: true, repeating: false))
        XCTAssertTrue(w.handleStepKey("a", down: false, repeating: false))
        XCTAssertFalse(w.stepChord.isHeld(0))
        XCTAssertTrue(w.stepChord.isHeld(4))
        XCTAssertEqual(w.entryTick, 0)
        XCTAssertTrue(w.handleStepKey("d", down: false, repeating: false))
        XCTAssertTrue(w.stepChord.isEmpty)
        XCTAssertEqual(w.selectedNotes.map(\.pitch), [60, 76])
        XCTAssertTrue(w.handleStepKey("d", down: false, repeating: false))
        XCTAssertEqual(w.entryTick, w.duration)
    }

    @MainActor
    func testVirtualStepKeysShareKeyboardChordAndCaret() async {
        let w = Workspace(score: .empty())
        defer { w.conductor.stop() }
        w.chooseTool(.pencil)
        w.tapStepKey(1)
        w.setStepSource(.keyboard)
        w.tapStepKey(-1)
        w.tapStepKey(13)
        XCTAssertEqual(w.entryTick, 0)
        w.tapStepKey(1)
        XCTAssertEqual(w.selectedNotes.map(\.pitch), [61])
        XCTAssertEqual(w.entryTick, w.duration)
        XCTAssertEqual(w.playhead, 0)
        XCTAssertTrue(w.handleStepKey("s", down: true, repeating: false))
        w.tapStepKey(2)
        w.tapStepKey(9)
        XCTAssertTrue(w.stepChord.isHeld(2))
        XCTAssertFalse(w.stepChord.isHeld(9))
        XCTAssertEqual(w.entryTick, w.duration)
        XCTAssertTrue(w.handleStepKey("s", down: false, repeating: false))
        XCTAssertEqual(w.selectedNotes.map(\.pitch), [62, 69])
        XCTAssertEqual(w.entryTick, w.duration * 2)
        XCTAssertEqual(w.playhead, 0)
    }

    @MainActor
    func testSeekAndLeavingStepCancelHeldNotes() async {
        let w = Workspace(score: .empty())
        defer { w.conductor.stop() }
        w.chooseTool(.pencil)
        w.setStepSource(.keyboard)
        XCTAssertTrue(w.handleStepKey("a", down: true, repeating: false))
        w.seek(to: 960)
        XCTAssertTrue(w.stepChord.isEmpty)
        XCTAssertTrue(w.handleStepKey("a", down: false, repeating: false))
        XCTAssertTrue(w.handleStepKey("s", down: true, repeating: false))
        w.chooseTool(.pencil)
        XCTAssertEqual(w.stepSource, .off)
        XCTAssertEqual(w.tool, .pencil)
        XCTAssertTrue(w.stepChord.isEmpty)
        w.toggleStep()
        XCTAssertTrue(w.handleStepKey("d", down: true, repeating: false))
        w.toggleStep()
        XCTAssertEqual(w.stepSource, .off)
        XCTAssertEqual(w.tool, .pointer)
        XCTAssertTrue(w.stepChord.isEmpty)
        XCTAssertFalse(w.handleStepKey("d", down: false, repeating: false))
        XCTAssertEqual(w.entryTick, 0)
        XCTAssertEqual(w.playhead, 960)
        XCTAssertFalse(w.isDirty)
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
        XCTAssertEqual(w.entryTick, 240)
        w.enterStep([60: 89, 64: 93])
        XCTAssertEqual(w.selectedNotes.map(\.pitch), [60, 64])
        XCTAssertEqual(w.selectedNotes.map(\.start), [240, 240])
        XCTAssertEqual(w.selectedNotes.map(\.velocity), [89, 93])
        XCTAssertEqual(w.entryTick, 480)
        w.undo()
        XCTAssertEqual(w.entryTick, 240)
        XCTAssertFalse(w.isDirty)
        w.redo()
        XCTAssertEqual(w.selectedNotes.count, 2)
        XCTAssertEqual(w.entryTick, 480)
        w.placeCaret(at: w.score.lengthTicks - 50)
        w.enterStep([65: 90])
        XCTAssertEqual(w.selectedNotes.first?.duration, 50)
        XCTAssertEqual(w.entryTick, w.score.lengthTicks)
        XCTAssertEqual(w.playhead, 0)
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
