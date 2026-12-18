import AppKit
import ScoreCore
import SwiftUI
import XCTest
@testable import Cantovellum

final class StudioTests: XCTestCase {
    @MainActor
    private func studio(_ workspace: Workspace) -> NSWindow {
        _ = NSApplication.shared
        let window = EditorWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        window.workspace = workspace
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        let view = NSHostingView(rootView: StudioView().environmentObject(workspace))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        return window
    }

    @MainActor
    private func view<T: NSView>(_ type: T.Type, in parent: NSView, label: String? = nil) -> T? {
        if let found = parent as? T, label == nil || found.accessibilityLabel() == label {
            return found
        }
        for child in parent.subviews {
            if let found = view(type, in: child, label: label) { return found }
        }
        return nil
    }

    @MainActor
    private func snapshot(_ host: NSView, _ name: String) throws {
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(data.count, 32_768)
        if let path = ProcessInfo.processInfo.environment["CANTOVELLUM_PREVIEW_DIR"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(name + ".png"), options: .atomic)
        }
    }

    @MainActor
    func testInstrumentSetupMenuBlocksScoreCommandsUntilDismissed() async throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let score = Score(tracks: [Track()])
        let workspace = Workspace(score: score, sounds: SoundStore { SoundLibrary(url: url) })
        let controller = ApplicationController(workspace: workspace)
        defer { withExtendedLifetime(controller) {} }
        let root = controller.makeMenu().root
        func command(_ menu: String, _ title: String) throws -> ActionItem {
            try XCTUnwrap(root.item(withTitle: menu)?.submenu?.item(withTitle: title) as? ActionItem, title)
        }
        let setup = try command("Cantovellum", "Instrument Setup…")
        let part = try command("Edit", "Configure Part Sound…")
        let add = try command("Edit", "Add Part")
        let undo = try command("Edit", "Undo")
        let cycle = try command("Transport", "Cycle")
        let commands = try [setup, part, add, undo, cycle, command("File", "New Score"), command("File", "Open…"),
                            command("File", "Save"), command("File", "Score Settings…"), command("View", "Inspector")]
        workspace.selectedTrackID = ""
        XCTAssertTrue(setup.validateMenuItem(setup))
        XCTAssertFalse(part.validateMenuItem(part))
        workspace.selectedTrackID = score.tracks[0].id
        workspace.edit("Rename") { $0.title = "Renamed" }
        let before = workspace.score
        for item in commands { XCTAssertTrue(item.validateMenuItem(item), item.title) }
        setup.invoke(nil)
        let editor = try XCTUnwrap(workspace.soundEditor)
        XCTAssertTrue(editor.isGlobal)
        for item in commands { XCTAssertFalse(item.validateMenuItem(item), item.title) }
        for item in [add, undo, cycle] { item.invoke(nil) }
        XCTAssertEqual(workspace.score, before)
        XCTAssertEqual(workspace.soundEditor?.id, editor.id)
        workspace.soundEditor = nil
        for item in commands { XCTAssertTrue(item.validateMenuItem(item), item.title) }
        part.invoke(nil)
        XCTAssertEqual(workspace.soundEditor?.isGlobal, false)
        XCTAssertFalse(setup.validateMenuItem(setup))
    }

    @MainActor
    func testUnsavedSoundDraftSurvivesCanceledQuitAndExternalOpen() async throws {
        let app = NSApplication.shared
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".canto")
        defer { try? FileManager.default.removeItem(at: path) }
        let replacement = try ScoreStore.save(.empty(), to: path, expectedRevision: nil)
        let score = Score(tracks: [Track(program: 73)])
        let workspace = Workspace(score: score, sounds: SoundStore { SoundLibrary(url: path.appendingPathExtension("json")) })
        let controller = ApplicationController(workspace: workspace)
        workspace.configureInstruments()
        let editor = try XCTUnwrap(workspace.soundEditor)
        workspace.hasUnsavedSoundDraft = true
        workspace.confirmDiscardSound = { false }
        XCTAssertEqual(controller.applicationShouldTerminate(app), .terminateCancel)
        XCTAssertFalse(workspace.open(path))
        XCTAssertEqual(workspace.soundEditor?.id, editor.id)
        XCTAssertTrue(workspace.hasUnsavedSoundDraft)
        XCTAssertEqual(workspace.score, score)

        workspace.confirmDiscardSound = { true }
        XCTAssertTrue(workspace.prepareToReplace())
        XCTAssertTrue(try workspace.readProject(path, for: .open))
        XCTAssertNil(workspace.soundEditor)
        XCTAssertFalse(workspace.hasUnsavedSoundDraft)
        XCTAssertEqual(workspace.score, replacement)
        workspace.configureInstruments()
        workspace.confirmDiscardSound = { XCTFail("A clean editor should not prompt."); return false }
        XCTAssertEqual(controller.applicationShouldTerminate(app), .terminateNow)
    }

    @MainActor
    func testStudioLayouts() async throws {
        for panel in EditorPanel.allCases {
            let workspace = Workspace()
            workspace.panel = panel
            let window = studio(workspace)
            defer { window.close() }
            let host = try XCTUnwrap(window.contentView)
            XCTAssertFalse(window.isVisible)
            try snapshot(host, panel.rawValue.replacingOccurrences(of: " ", with: ""))
            if panel == .score {
                let staff = try XCTUnwrap(view(StaffCanvas.self, in: host))
                XCTAssertFalse(staff.bounds.isEmpty)
                XCTAssertEqual(staff.staff.rows.count, workspace.score.tracks.count)
            }
        }
    }

    @MainActor
    func testMixerShowsCompleteStripsAndPinnedReturn() async throws {
        let effect = Plugin(type: "aufx", subtype: "Test", manufacturer: "Fake", name: "Echo", bypass: true)
        var tracks = (1...12).map { Track(name: "Part \($0)") }
        tracks[0].effects = Array(repeating: effect, count: 5)
        let workspace = Workspace(score: Score(tracks: tracks, auxes: AuxChannel.defaults + [.stage]))
        workspace.panel = .mixer
        let window = studio(workspace)
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        func bounds(_ label: String) throws -> NSRect {
            let field = try XCTUnwrap(view(NSTextField.self, in: host, label: label), label)
            let rect = field.convert(field.bounds, to: host)
            XCTAssertTrue(host.bounds.contains(rect), label)
            return rect
        }
        for (width, height, count, inspector) in [(1440, 900, 12, false), (900, 580, 7, false), (900, 580, 4, true)] {
            workspace.showInspector = inspector
            window.setContentSize(NSSize(width: width, height: height))
            host.layoutSubtreeIfNeeded()
            let first = try bounds("Volume of Part 1 in decibels")
            let last = try bounds("Volume of Part \(count) in decibels")
            let pinned = try bounds("Return Level of Symphonic Hall in decibels")
            XCTAssertEqual(first.midY, last.midY, accuracy: 1)
            XCTAssertEqual(last.midY, pinned.midY, accuracy: 1)
            XCTAssertEqual(first.midX + last.midX, pinned.midX - MixerLayout.returnWidth / 2, accuracy: 1)
            XCTAssertLessThan(last.maxX, pinned.minX)
            let send = try bounds("Send Part \(count) to Symphonic Hall")
            XCTAssertGreaterThan(abs(send.midY - last.midY), 150)
        }
        workspace.mixerAuxID = "stage"
        host.layoutSubtreeIfNeeded()
        _ = try bounds("Return Level of Stage in decibels")
        _ = try bounds("Send Part 4 to Stage")
        let leading = try bounds("Volume of Part 1 in decibels").midX
        func finishLayout() async {
            host.layoutSubtreeIfNeeded()
            await Task.yield()
            host.layoutSubtreeIfNeeded()
        }
        workspace.showInspector = false
        await finishLayout()
        workspace.selectTrack(tracks[11].id)
        await finishLayout()
        _ = try bounds("Volume of Part 12 in decibels")
        workspace.showInspector = true
        await finishLayout()
        XCTAssertEqual(try bounds("Volume of Part 9 in decibels").midX, leading, accuracy: 1)
        workspace.selectTrack(tracks[2].id)
        await finishLayout()
        XCTAssertEqual(try bounds("Volume of Part 3 in decibels").midX, leading, accuracy: 1)
        XCTAssertNil(workspace.undoName)
    }

    @MainActor
    func testMixerDoesNotEditHiddenNoteSelection() async throws {
        let note = Note()
        let part = Track(notes: [note])
        let score = Score(tracks: [part])
        let workspace = Workspace(score: score)
        workspace.selectNote(note.id, trackID: part.id)
        workspace.panel = .mixer
        let window = studio(workspace)
        defer { window.close() }
        for (code, key) in [(126, "\u{F700}"), (51, "\u{7F}")] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: UInt16(code)))
            window.sendEvent(event)
        }
        XCTAssertEqual(workspace.score, score)
        XCTAssertEqual(workspace.selectedNoteIDs, [note.id])
        workspace.selectPlaybackNotes([note.id], on: part.id)
        XCTAssertEqual(workspace.panel, .score)
        XCTAssertTrue(workspace.showInspector)
    }

    @MainActor
    func testCompactStudioAndExpression() async throws {
        let workspace = Workspace()
        let window = studio(workspace)
        defer { window.close() }
        window.setContentSize(NSSize(width: 1024, height: 700))
        let host = try XCTUnwrap(window.contentView)
        try snapshot(host, "ScoreCompact")
        XCTAssertEqual(host.bounds.size, NSSize(width: 1024, height: 700))
        let canvas = try XCTUnwrap(view(StaffCanvas.self, in: host))
        let part = try XCTUnwrap(view(NSTextField.self, in: host, label: "Part name"))
        let label = part.convert(part.bounds, to: host)
        XCTAssertTrue(host.bounds.contains(label))
        XCTAssertLessThan(canvas.convert(canvas.bounds, to: host).maxX, label.minX)
        XCTAssertGreaterThan(canvas.bounds.width, canvas.grid.barX(2))

        let composition = NSHostingView(rootView: CompositionView().environmentObject(workspace))
        window.contentView = composition
        window.setContentSize(composition.fittingSize)
        try snapshot(composition, "Expression")
        XCTAssertFalse(window.isVisible)
    }

    @MainActor
    func testReturnInPartNameCommitsWithoutRewinding() async throws {
        let workspace = Workspace()
        workspace.seek(to: 720)
        let window = studio(workspace)
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        let field = try XCTUnwrap(view(NSTextField.self, in: host, label: "Part name"))
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("Bob", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36))
        window.sendEvent(event)
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(workspace.playhead, 720)
        XCTAssertEqual(workspace.selectedTrack?.name, "Bob")
        XCTAssertEqual(field.stringValue, "Bob")
        XCTAssertNil(field.currentEditor())
        XCTAssertTrue(window.makeFirstResponder(try XCTUnwrap(view(StaffCanvas.self, in: host))))
        XCTAssertEqual(workspace.selectedTrack?.name, "Bob")
    }

    @MainActor
    func testPaletteWidths() async throws {
        _ = NSApplication.shared
        let states = [Workspace(), Workspace(), Workspace(), Workspace()]
        states[0].placeCaret(at: 720)
        states[1].selectNote("flute-1-0", trackID: "flute")
        states[2].setLength(480)
        states[2].toggleDot()
        states[2].setAccidental(0)
        states[3].setStepSource(.keyboard)
        states[3].snap = 80
        XCTAssertTrue(states[1].correcting)
        XCTAssertEqual(states[3].stepSource, .keyboard)
        let edges: [CGFloat] = [980, 1090, 1300, 1310, 1410, 1510]
        let widths = (edges.flatMap { [$0 - 1, $0, $0 + 1] } + [900, 1024, 1260, 1330, 1440, 1450]).sorted()
        for width in widths {
            for (index, workspace) in states.enumerated() {
                let bar = NSHostingView(rootView: EditorBar(width: width).environmentObject(workspace))
                XCTAssertLessThanOrEqual(bar.fittingSize.width, width, "Palette \(index) exceeds \(width) pt")
            }
        }
        if ProcessInfo.processInfo.environment["CANTOVELLUM_PREVIEW_DIR"] != nil {
            let stack = VStack(alignment: .leading, spacing: 2) {
                ForEach([CGFloat(900)] + edges, id: \.self) { width in
                    ForEach(states.indices, id: \.self) { index in
                        EditorBar(width: width).environmentObject(states[index]).frame(width: width)
                    }
                }
            }
            let host = NSHostingView(rootView: stack.preferredColorScheme(.dark))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = host
            try snapshot(host, "Palettes")
        }
    }

    @MainActor
    func testPointerEntryChordAndResize() async throws {
        let workspace = Workspace(score: Score(numerator: 6, denominator: 8, key: 2, bars: 6, tracks: [Track()]))
        workspace.zoom = 0.5
        workspace.resolveConflict = { _, _, _, _ in
            XCTFail("Unexpected collision while placing or selecting a chord tone")
            return .cancel
        }
        let window = studio(workspace)
        defer { workspace.conductor.stop(); window.close() }
        window.setContentSize(NSSize(width: 900, height: 580))
        let host = try XCTUnwrap(window.contentView)
        let staff = try XCTUnwrap(view(StaffCanvas.self, in: host))
        func event(_ kind: NSEvent.EventType, _ point: NSPoint, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            XCTAssertTrue(staff.bounds.contains(point))
            return try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: staff.convert(point, to: nil),
                modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
        }
        func click(_ point: NSPoint, flags: NSEvent.ModifierFlags = []) throws {
            staff.mouseDown(with: try event(.leftMouseDown, point, flags: flags))
            staff.mouseUp(with: try event(.leftMouseUp, point, flags: flags))
        }
        func position(_ tick: Int, _ step: Int) -> NSPoint {
            NSPoint(x: staff.grid.x(tick), y: staff.staff.rows[0].y(step, space: staff.grid.space))
        }
        try snapshot(host, "ScoreMinimum")
        let rest = try XCTUnwrap(staff.restTargets[0]?.first(where: { $0.tick == 1440 }))
        try click(NSPoint(x: rest.rect.midX, y: rest.rect.midY))
        XCTAssertEqual(workspace.entryTick, 1440)
        XCTAssertTrue(workspace.restSelected)
        XCTAssertTrue(workspace.selectedNotes.isEmpty)
        workspace.setLength(480)
        workspace.toggleDot()
        workspace.setAccidental(0)
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        let natural = position(1680, 31)
        staff.mouseMoved(with: try event(.mouseMoved, natural))
        XCTAssertEqual(staff.guide?.pitch, 65)
        XCTAssertEqual(staff.guide?.duration, 720)
        try snapshot(host, "ScoreHover")
        try click(natural)
        let written = try XCTUnwrap(workspace.selectedNotes.first)
        XCTAssertEqual(written.start, 1680)
        XCTAssertEqual(written.duration, 720)
        XCTAssertEqual(written.spelling, "F4")
        XCTAssertNil(workspace.accidental)
        XCTAssertEqual(workspace.entryTick, 2400)
        workspace.setLength(240)
        workspace.writeRest()
        workspace.setLength(480)
        try click(position(2640, 31))
        let sustained = try XCTUnwrap(workspace.selectedNotes.first)
        XCTAssertEqual(sustained.start, 2640)
        XCTAssertEqual(sustained.pitch, 66)
        XCTAssertEqual(sustained.duration, 480)
        await Task.yield()
        try snapshot(host, "ScoreWrite")
        let tied = staff.targets[0]?.filter { $0.note.id == sustained.id }
        XCTAssertEqual(tied?.map(\.tick), [2640, 2880])
        try click(position(0, 28))
        await Task.yield()
        try snapshot(host, "ScoreSingle")
        try click(position(0, 29), flags: .shift)
        await Task.yield()
        try snapshot(host, "ScoreChord")
        let chord = try XCTUnwrap(staff.targets[0]?.filter { $0.tick == 0 })
        XCTAssertEqual(Set(chord.map(\.note.pitch)), [61, 62])
        let second = try XCTUnwrap(chord.first(where: { $0.note.pitch == 62 }))
        try click(second.anchor)
        XCTAssertEqual(workspace.selectedNotes.map(\.pitch), [62])
        XCTAssertEqual(workspace.selectedTrack?.notes.count, 4)
        let handle = NSPoint(x: staff.grid.cursorX(480), y: staff.staff.rows[0].bottom - 9)
        let end = NSPoint(x: staff.grid.x(240), y: handle.y)
        staff.mouseDown(with: try event(.leftMouseDown, handle))
        staff.mouseDragged(with: try event(.leftMouseDragged, end))
        staff.mouseUp(with: try event(.leftMouseUp, end))
        XCTAssertEqual(workspace.selectedNotes.first?.duration, 240)
        XCTAssertEqual(workspace.selectedTrack?.notes.first(where: { $0.pitch == 61 })?.duration, 480)
        workspace.undo()
        XCTAssertEqual(workspace.selectedNotes.first?.duration, 480)
        workspace.redo()
        XCTAssertEqual(workspace.selectedNotes.first?.duration, 240)
        workspace.tool = .pointer
        await Task.yield()
        try snapshot(host, "ScoreSelected")
        try workspace.score.validate()
    }

    @MainActor
    func testSecondBarEntryInspectorAndReload() async throws {
        let workspace = Workspace(score: Score(key: 1, bars: 4, tracks: [Track()]))
        workspace.tool = .pencil
        workspace.snap = 240
        let window = studio(workspace)
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        let staff = try XCTUnwrap(view(StaffCanvas.self, in: host))
        let row = try XCTUnwrap(staff.staff.rows.first)
        let y = row.center + 1.5 * staff.grid.space
        func event(_ kind: NSEvent.EventType, tick: Int) throws -> NSEvent {
            let point = NSPoint(x: staff.grid.x(tick), y: y)
            XCTAssertTrue(staff.bounds.contains(point))
            return try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: staff.convert(point, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
        }
        staff.mouseDown(with: try event(.leftMouseDown, tick: 2440))
        staff.mouseDragged(with: try event(.leftMouseDragged, tick: 2910))
        staff.mouseUp(with: try event(.leftMouseUp, tick: 2910))
        workspace.conductor.stop()
        let note = try XCTUnwrap(workspace.selectedNotes.first)
        XCTAssertEqual(note.pitch, 66)
        XCTAssertEqual(note.start, 2400)
        XCTAssertEqual(note.duration, 480)
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        let velocity = try XCTUnwrap(view(NSTextField.self, in: host, label: "Velocity"))
        velocity.stringValue = "73"
        velocity.delegate?.controlTextDidEndEditing?(Notification(name: NSControl.textDidEndEditingNotification,
                                                                   object: velocity))
        XCTAssertEqual(workspace.selectedNotes.first?.velocity, 73)
        workspace.undo()
        XCTAssertEqual(workspace.selectedNotes, [note])
        workspace.redo()
        XCTAssertEqual(workspace.selectedNotes.first?.velocity, 73)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Entry.canto")
        try workspace.persist(to: url)
        let reopened = Workspace(score: .empty())
        reopened.replace(with: try ScoreStore.load(url), url: url)
        XCTAssertEqual(reopened.score, workspace.score)
        reopened.selectNote(note.id, trackID: reopened.selectedTrackID)
        var external = reopened.score
        external.tracks[0].notes[0].velocity = 88
        external = try ScoreStore.save(external, to: url, expectedRevision: 1)
        reopened.checkForChanges()
        XCTAssertEqual(reopened.score, external)
        XCTAssertEqual(reopened.selectedNotes.first?.velocity, 88)
        XCTAssertFalse(reopened.isDirty)
        XCTAssertNil(reopened.diskWarning)
    }
}
