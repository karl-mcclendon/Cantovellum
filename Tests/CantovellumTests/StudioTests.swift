import AppKit
import ScoreCore
import SwiftUI
import XCTest
@testable import Cantovellum

final class StudioTests: XCTestCase {
    @MainActor
    private func studio(_ workspace: Workspace) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
                              styleMask: .borderless, backing: .buffered, defer: false)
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
