import AppKit
import ScoreCore
import SwiftUI
import XCTest
@testable import Cantovellum

final class WritingToolboxTests: XCTestCase {
    @MainActor
    struct Studio {
        let window: EditorWindow
        let host: NSView

        init(_ w: Workspace, size: NSSize = NSSize(width: 900, height: 580)) {
            _ = NSApplication.shared
            window = EditorWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.workspace = w
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            host = NSHostingView(rootView: StudioView().environmentObject(w))
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            w.resolveConflict = { _, _, _, _ in
                XCTFail("Unexpected collision during keyboard entry")
                return .cancel
            }
        }

        func find<T: NSView>(_ type: T.Type, label: String? = nil, in parent: NSView? = nil) -> T? {
            let view = parent ?? host
            if let match = view as? T, label == nil || match.accessibilityLabel() == label { return match }
            for child in view.subviews {
                if let match = find(type, label: label, in: child) { return match }
            }
            return nil
        }

        func key(_ text: String, _ code: UInt16, up: Bool = false, modifiers: NSEvent.ModifierFlags = []) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: up ? .keyUp : .keyDown, location: .zero,
                modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
            window.sendEvent(event)
        }

        func mouse(_ type: NSEvent.EventType, in view: NSView, at point: NSPoint,
                   modifiers: NSEvent.ModifierFlags = []) throws {
            XCTAssertTrue(view.visibleRect.contains(point))
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
                modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            case .leftMouseUp: view.mouseUp(with: event)
            default: XCTFail("Unexpected event")
            }
        }

        func click(_ view: NSView, at point: NSPoint, modifiers: NSEvent.ModifierFlags = []) throws {
            try mouse(.leftMouseDown, in: view, at: point, modifiers: modifiers)
            try mouse(.leftMouseUp, in: view, at: point, modifiers: modifiers)
        }

        func image(in rect: NSRect) throws -> Data {
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: rect))
            host.cacheDisplay(in: rect, to: image)
            return try XCTUnwrap(image.representation(using: .png, properties: [:]))
        }

        func toolboxImage() throws -> Data {
            let tools = try XCTUnwrap(window.writingTools)
            return try image(in: tools.convert(tools.bounds, to: host))
        }

        func snapshot(_ name: String) async throws {
            for _ in 0..<2 {
                await Task.yield()
                host.layoutSubtreeIfNeeded()
            }
            XCTAssertFalse(window.isVisible)
            guard let path = ProcessInfo.processInfo.environment["CANTOVELLUM_PREVIEW_DIR"] else { return }
            let data = try image(in: host.bounds)
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent(name + ".png"), options: .atomic)
            if let tools = window.writingTools, tools.window === window, !tools.visibleRect.isEmpty {
                try toolboxImage().write(to: folder.appendingPathComponent(name + "-Panel.png"), options: .atomic)
            }
        }

        func staffWidth(_ name: String) async throws -> CGFloat {
            try await snapshot(name)
            let canvas = try XCTUnwrap(find(StaffCanvas.self))
            XCTAssertGreaterThan(canvas.visibleRect.height, 100)
            return try XCTUnwrap(canvas.enclosingScrollView).frame.width
        }
    }

    @MainActor
    func testSwitchingSelectWriteAndStepKeepsTheStaffInPlace() async throws {
        for size in [NSSize(width: 900, height: 580), NSSize(width: 1440, height: 900)] {
            let w = Workspace()
            let original = w.score
            w.showTimeline = size.width == 900
            XCTAssertTrue(w.showsSpotMarkers)
            w.selectNote("flute-1-0", trackID: "flute")
            let studio = Studio(w, size: size)
            defer { w.conductor.stop(); studio.window.close() }
            let width = Int(size.width)
            let full = try await studio.staffWidth("Writing-Selected-\(width)")
            XCTAssertTrue(w.correcting)
            XCTAssertFalse(w.showsWriteToolbox)
            XCTAssertEqual(full, size.width, accuracy: 1)
            try studio.key("n", 45)
            try studio.key("4", 21)
            w.togglePaletteMark(.accent)
            w.placeCaret(at: 720)
            let write = try await studio.staffWidth("Writing-Staff-\(width)")
            XCTAssertFalse(w.showsWriteToolbox)
            XCTAssertEqual(write, full, accuracy: 1)
            w.setStepSource(.keyboard)
            try studio.key("a", 0)
            try studio.key("e", 14)
            try studio.key("g", 5)
            let step = try await studio.staffWidth("Writing-Step-\(width)")
            XCTAssertFalse(w.showsWriteToolbox)
            XCTAssertFalse(w.stepChord.isEmpty)
            XCTAssertEqual(step, write, accuracy: 1)
            try studio.key("\u{1b}", 53)
            XCTAssertTrue(w.stepChord.isEmpty)
            XCTAssertEqual(w.stepSource, .keyboard)
            try studio.key("\u{1b}", 53)
            let restored = try await studio.staffWidth("Writing-Closed-\(width)")
            XCTAssertEqual(restored, full, accuracy: 1)
            XCTAssertEqual(w.stepSource, .off)
            XCTAssertTrue(w.stepChord.isEmpty)
            XCTAssertEqual(w.tool, .pointer)
            XCTAssertFalse(w.showsWriteToolbox)
            XCTAssertEqual(w.score, original)
            XCTAssertFalse(w.isDirty)
        }
    }

    @MainActor
    func testMarkingSectionsStayIndependentAcrossWritingToolsAndSketches() async throws {
        let w = Workspace()
        let original = w.score
        w.chooseTool(.pencil)
        w.writingInspector = true
        let studio = Studio(w, size: NSSize(width: 1440, height: 900))
        defer { studio.window.close() }
        let width = try await studio.staffWidth("Writing-MarkingsDefault-1440")
        XCTAssertTrue(w.expandedMarkingSections.isEmpty)
        w.expandedMarkingSections.insert("Expression")
        w.togglePaletteMark(.sforzando)
        w.expandedMarkingSections.insert("Ornaments")
        w.togglePaletteMark(.trillMinorSecond)
        let marks = w.nextMarks
        XCTAssertEqual(Set(marks), [.sforzando, .trillMinorSecond])
        let expanded = try await studio.staffWidth("Writing-MarkingsExpanded-1440")
        XCTAssertEqual(expanded, width, accuracy: 1)
        XCTAssertEqual(w.expandedMarkingSections, ["Expression", "Ornaments"])
        studio.window.setContentSize(NSSize(width: 1440, height: 1250))
        try await studio.snapshot("Writing-MarkingsFull-1440")
        let both = try studio.toolboxImage()
        w.expandedMarkingSections.remove("Expression")
        try await studio.snapshot("Writing-MarkingsCollapsed-1440")
        XCTAssertNotEqual(try studio.toolboxImage(), both)
        XCTAssertEqual(w.expandedMarkingSections, ["Ornaments"])
        XCTAssertEqual(w.nextMarks, marks)
        w.setStepSource(.keyboard)
        studio.window.setContentSize(NSSize(width: 900, height: 580))
        try await studio.snapshot("Writing-MarkingsStep-900")
        XCTAssertEqual(w.expandedMarkingSections, ["Ornaments"])
        XCTAssertEqual(w.nextMarks, marks)
        try studio.key("\u{1b}", 53)
        XCTAssertTrue(w.showsWriteToolbox)
        let selected = try await studio.staffWidth("Writing-MarkingsSelected-900")
        XCTAssertEqual(selected, 670, accuracy: 1)
        await Task.yield()
        studio.host.layoutSubtreeIfNeeded()
        try studio.key("n", 45)
        try await studio.snapshot("Writing-MarkingsReopened-900")
        XCTAssertTrue(w.showsWriteToolbox)
        XCTAssertEqual(w.expandedMarkingSections, ["Ornaments"])
        XCTAssertEqual(w.nextMarks, marks)
        w.openSketch("flight")
        let piano = try XCTUnwrap(w.pianoEditor)
        piano.chooseTool(.pencil)
        piano.writingInspector = true
        piano.togglePaletteMark(.glissando)
        studio.window.setContentSize(NSSize(width: 1440, height: 1250))
        try await studio.snapshot("Writing-MarkingsSketch-1440")
        XCTAssertEqual(w.expandedMarkingSections, ["Ornaments"])
        let ornaments = try studio.toolboxImage()
        w.expandedMarkingSections.remove("Ornaments")
        try await studio.snapshot("Writing-MarkingsSketchClosed-1440")
        XCTAssertNotEqual(try studio.toolboxImage(), ornaments)
        XCTAssertEqual(piano.nextMarks, [.glissando])
        XCTAssertEqual(w.nextMarks, marks)
        XCTAssertEqual(w.score, original)
        XCTAssertFalse(w.isDirty)
    }

    @MainActor
    func testLastMarkingSectionRevealsItsFinalRow() async throws {
        let w = Workspace()
        w.selectTrack("harp")
        w.writingInspector = true
        w.chooseTool(.pencil)
        w.expandedMarkingSections = ["Expression", "Ornaments"]
        let studio = Studio(w, size: NSSize(width: 1440, height: 900))
        defer { studio.window.close() }
        await Task.yield()
        studio.host.layoutSubtreeIfNeeded()
        w.expandedMarkingSections.insert("Percussion & harp")
        let tools = try XCTUnwrap(studio.window.writingTools)
        let bottom = tools.bounds.divided(atDistance: 120, from: tools.isFlipped ? .maxYEdge : .minYEdge).slice
        let region = tools.convert(bottom, to: studio.host)
        try await studio.snapshot("Writing-MarkingsLast-1440")
        let before = try studio.image(in: region)
        w.togglePaletteMark(.dampedSoftMallets)
        w.togglePaletteMark(.softMalletRoll)
        try await studio.snapshot("Writing-MarkingsPercussion-1440")
        XCTAssertNotEqual(try studio.image(in: region), before)
        XCTAssertEqual(w.expandedMarkingSections, ["Expression", "Ornaments", "Percussion & harp"])
        XCTAssertFalse(w.isDirty)
    }

    @MainActor
    func testTripletGroupsKeepExactStartsAndDurations() async throws {
        let w = Workspace(score: Score(bars: 2, tracks: [Track()]))
        let studio = Studio(w)
        defer { w.conductor.stop(); studio.window.close() }
        w.chooseTool(.pencil)
        w.setLength(480)
        w.toggleTriplet()
        for key in ["c", "d", "e", "a", "g", "f"] { w.stepLetter(key, shift: false) }
        XCTAssertEqual(w.entryTick, w.score.ticksPerBar)
        w.setLength(240)
        w.toggleTriplet()
        for key in ["e", "d", "c"] { w.stepLetter(key, shift: false) }
        try await studio.snapshot("Writing-Triplets-900")
        let notes = try XCTUnwrap(w.selectedTrack).notes
        XCTAssertEqual(notes.map(\.start), [0, 320, 640, 960, 1280, 1600, 1920, 2080, 2240])
        XCTAssertEqual(notes.map(\.duration), [320, 320, 320, 320, 320, 320, 160, 160, 160])
        XCTAssertEqual(w.entryTick, 2400)
    }

    @MainActor
    func testTripletGridClickWritesOnStaffAndPositionsStepEntry() async throws {
        let w = Workspace(score: Score(bars: 2, tracks: [Track()]))
        w.snap = 160
        w.chooseTool(.pencil)
        w.setLength(240)
        w.toggleTriplet()
        let studio = Studio(w)
        defer { w.conductor.stop(); studio.window.close() }
        func click(near tick: Int) throws {
            let staff = try XCTUnwrap(studio.find(StaffCanvas.self))
            let point = NSPoint(x: staff.grid.x(tick) - staff.offset.x,
                                y: staff.staff.rows[0].y(28, space: staff.grid.space) - staff.offset.y)
            try studio.click(staff, at: point)
        }
        try click(near: 192)
        let written = try XCTUnwrap(w.selectedTrack).notes
        XCTAssertEqual(written.map(\.start), [160])
        XCTAssertEqual(written.map(\.duration), [160])
        w.setStepSource(.keyboard)
        await Task.yield()
        studio.host.layoutSubtreeIfNeeded()
        try click(near: 1250)
        XCTAssertEqual(w.entryTick, 1280)
        XCTAssertEqual(w.playhead, 0)
        XCTAssertEqual(w.selectedTrack?.notes, written)
        try studio.key("d", 2)
        try studio.key("d", 2, up: true)
        XCTAssertEqual(w.selectedTrack?.notes.map(\.start), [160, 1280])
        XCTAssertEqual(w.selectedNotes.map(\.duration), [160])
        XCTAssertEqual(w.selectedNotes.map(\.pitch), [64])
        XCTAssertEqual(w.entryTick, 1440)
        XCTAssertEqual(w.playhead, 0)
    }

    @MainActor
    func testOpeningWriteKeepsTheTrailingCaretVisible() async throws {
        let w = Workspace()
        let studio = Studio(w)
        defer { studio.window.close() }
        let staff = try XCTUnwrap(studio.find(StaffCanvas.self))
        let tick = staff.grid.tick(staff.frame.maxX - 90)
        w.placeCaret(at: tick)
        await Task.yield()
        studio.host.layoutSubtreeIfNeeded()
        let trailing = staff.frame.maxX - staff.grid.x(tick)
        XCTAssertTrue((0...180).contains(trailing))
        try studio.key("n", 45)
        try await studio.snapshot("Writing-Trailing-900")
        let visible = try XCTUnwrap(studio.find(StaffCanvas.self))
        let x = visible.grid.x(tick) - visible.offset.x
        XCTAssertEqual(w.entryTick, tick)
        XCTAssertFalse(w.showsWriteToolbox)
        XCTAssertGreaterThan(x, visible.grid.origin)
        XCTAssertLessThan(x, visible.visibleRect.maxX)
    }

    @MainActor
    func testStaffLettersAccidentalRestAndStepChordThroughWindow() async throws {
        let w = Workspace(score: Score(key: 2, bars: 4, tracks: [Track()]))
        let studio = Studio(w)
        defer { w.conductor.stop(); studio.window.close() }
        try studio.key("n", 45)
        try studio.key("4", 21)
        try studio.key("c", 8)
        try studio.key("d", 2)
        try studio.key("e", 14)
        try studio.key("f", 3)
        w.setAccidental(0)
        try studio.key("f", 3)
        XCTAssertNil(w.accidental)
        try studio.key("0", 29)
        try studio.key("f", 3)
        try studio.key("g", 5)
        try studio.key("a", 0)
        try studio.key("b", 11)
        let notes = try XCTUnwrap(w.selectedTrack).notes
        XCTAssertEqual(notes.map { $0.pitch % 12 }, [1, 2, 4, 6, 5, 6, 7, 9, 11])
        XCTAssertEqual(notes.map(\.start), [0, 240, 480, 720, 960, 1440, 1680, 1920, 2160])
        XCTAssertFalse(w.score.loopEnabled)
        w.setStepSource(.keyboard)
        try studio.key("a", 0)
        try studio.key("d", 2)
        try studio.key("a", 0, up: true)
        XCTAssertEqual(w.selectedTrack?.notes, notes)
        XCTAssertEqual(w.entryTick, 2400)
        try studio.key("d", 2, up: true)
        XCTAssertEqual(w.selectedNotes.map(\.pitch).sorted(), [60, 64])
        XCTAssertEqual(w.selectedNotes.map(\.start), [2400, 2400])
        XCTAssertEqual(w.entryTick, 2640)
        try studio.key("r", 15)
        XCTAssertEqual(w.entryTick, 2880)
        XCTAssertEqual(w.selectedTrack?.notes.count, notes.count + 2)
        try w.score.validate()
    }

    @MainActor
    func testClickingSketchToolboxRoutesTypingBackToThePiano() async throws {
        let w = Workspace()
        w.openSketch("flight")
        let sketch = try XCTUnwrap(w.selectedSketch)
        let piano = try XCTUnwrap(w.pianoEditor)
        let tick = piano.score.ticksPerBar
        piano.chooseTool(.pencil)
        piano.writingInspector = true
        piano.placeCaret(at: tick)
        let studio = Studio(w)
        defer { piano.conductor.stop(); studio.window.close() }
        let text = try XCTUnwrap(studio.find(NSTextView.self, label: "Sketch text"))
        XCTAssertTrue(studio.window.makeFirstResponder(text))
        XCTAssertTrue(studio.window.isEditingText)
        let tools = try XCTUnwrap(studio.window.writingTools)
        let point = NSPoint(x: tools.bounds.midX, y: tools.isFlipped ? 3 : tools.bounds.maxY - 3)
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: tools.convert(point, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: studio.window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
            studio.window.sendEvent(event)
        }
        XCTAssertFalse(studio.window.isEditingText)
        try studio.key("3", 20)
        try studio.key("a", 0)
        XCTAssertEqual(text.string, sketch.text)
        XCTAssertEqual(w.selectedSketch?.text, sketch.text)
        XCTAssertEqual(w.selectedSketch?.notes.count, sketch.notes.count + 1)
        let note = try XCTUnwrap(piano.selectedNotes.first)
        XCTAssertEqual(note.start, tick)
        XCTAssertEqual(note.duration, 480)
        XCTAssertEqual(note.pitch % 12, 9)
    }

    @MainActor
    func testSketchClefsSwitchHandsWithoutWritingNotes() async throws {
        let w = Workspace()
        w.openSketch("flight")
        let piano = try XCTUnwrap(w.pianoEditor)
        let original = piano.score
        piano.chooseTool(.pencil)
        piano.placeCaret(at: 480)
        let studio = Studio(w)
        defer { piano.conductor.stop(); studio.window.close() }
        XCTAssertEqual(piano.selectedTrack?.clef, .treble)
        for clef in [Clef.bass, .treble] {
            let staff = try XCTUnwrap(studio.find(StaffCanvas.self))
            let index = try XCTUnwrap(original.tracks.firstIndex { $0.clef == clef })
            let point = NSPoint(x: staff.grid.staffStart + 1.98 * staff.grid.space,
                                y: staff.staff.rows[index].center - staff.offset.y)
            XCTAssertLessThan(point.x, staff.grid.origin)
            try studio.click(staff, at: point)
            XCTAssertEqual(piano.selectedTrackID, original.tracks[index].id)
            XCTAssertEqual(piano.entryTick, 480)
            XCTAssertEqual(piano.tool, .pencil)
            XCTAssertEqual(piano.score, original)
            XCTAssertFalse(w.isDirty)
            if clef == .bass { try await studio.snapshot("Writing-SketchBass-900") }
        }
    }

    @MainActor
    func testSketchPianoWritesIndependentlyAndRollStepKeepsFullWidth() async throws {
        let w = Workspace()
        let original = w.score
        w.openSketch("flight")
        let piano = try XCTUnwrap(w.pianoEditor)
        let right = try XCTUnwrap(piano.selectedTrack)
        piano.selectNote(try XCTUnwrap(right.notes.first).id, trackID: right.id)
        let studio = Studio(w)
        defer { piano.conductor.stop(); studio.window.close() }
        let full = try await studio.staffWidth("Writing-SketchSelected-900")
        XCTAssertTrue(piano.correcting)
        XCTAssertTrue(studio.window.makeFirstResponder(try XCTUnwrap(studio.find(StaffCanvas.self))))
        try studio.key("n", 45)
        let writing = try await studio.staffWidth("Writing-Sketch-900")
        XCTAssertEqual(writing, full, accuracy: 1)
        XCTAssertFalse(piano.showsWriteToolbox)
        XCTAssertFalse(w.showsWriteToolbox)
        piano.setStepSource(.keyboard)
        let step = try await studio.staffWidth("Writing-SketchStep-900")
        XCTAssertEqual(step, writing, accuracy: 1)
        try studio.key("\u{1b}", 53)
        XCTAssertFalse(piano.showsWriteToolbox)
        w.panel = .pianoRoll
        w.setStepSource(.keyboard)
        try await studio.snapshot("Writing-RollStep-900")
        XCTAssertEqual(w.stepSource, .keyboard)
        XCTAssertFalse(w.showsWriteToolbox)
        let part = try XCTUnwrap(w.selectedTrack)
        let roll = try XCTUnwrap(studio.find(NSView.self, label: "\(part.name) piano roll, \(part.notes.count) notes"))
        XCTAssertEqual(try XCTUnwrap(roll.enclosingScrollView).frame.width, 900, accuracy: 1)
        XCTAssertEqual(w.score, original)
    }
}
