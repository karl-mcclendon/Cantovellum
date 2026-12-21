import AppKit
import ScoreCore
import SwiftUI
import XCTest
@testable import Cantovellum
@testable import Orchestra

final class NativePercussionWalkthroughTests: XCTestCase {
    @MainActor
    private func canvas(in view: NSView) -> StaffCanvas? {
        if let result = view as? StaffCanvas { return result }
        for child in view.subviews {
            if let result = canvas(in: child) { return result }
        }
        return nil
    }

    @MainActor
    private func draw(_ host: NSView, save name: String? = nil) async throws {
        for _ in 0..<3 {
            await Task.yield()
            host.layoutSubtreeIfNeeded()
        }
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        if let name, let path = ProcessInfo.processInfo.environment["CANTOVELLUM_PREVIEW_DIR"] {
            let dir = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let png = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            try png.write(to: dir.appendingPathComponent(name + ".png"), options: .atomic)
        }
    }

    @MainActor
    private func checkProperties(_ workspace: Workspace, name: String) async throws {
        let host = NSHostingView(rootView: PropertiesPopover(target: .notes)
            .environmentObject(workspace).background(Color.studioPanel))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        try await draw(host, save: name)
        func fields(_ view: NSView) -> [NSTextField] {
            if let field = view as? NSTextField { return [field] }
            return view.subviews.flatMap(fields)
        }
        let labels = fields(host).compactMap { $0.accessibilityLabel() }
        XCTAssertTrue(labels.contains("Velocity"))
        XCTAssertFalse(labels.contains("Pitch"))
        XCTAssertFalse(window.isVisible)
    }

    @MainActor
    func testPaletteToSharedAndSingleStaffPointerEntryAndIndependentSave() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = folder.appendingPathComponent("library.json")
        let file = folder.appendingPathComponent("exercise.canto")
        let store = SoundStore { try SoundLibrary.load(from: library) }
        let kit = SoundPreset.drumKit
        func hit(_ key: Int, _ position: Int, _ head: PercussionHead) throws -> PercussionHit {
            var hit = try XCTUnwrap(kit.percussionHits.first { $0.pitch == key })
            hit.position = position
            hit.head = head
            return hit
        }
        let bass = try hit(35, -3, .normal)
        let snare = try hit(38, 1, .normal)
        let crash = try hit(49, 5, .cross)
        let triangle = try hit(81, 4, .triangle)
        let combined = [bass, snare, triangle, crash]
        let saved = try store.update { catalog in
            try catalog.savePalette(InstrumentPalette(name: "Battery", parts: [
                PalettePart(name: "Percussion I", instrumentID: kit.id, percussion: combined),
                PalettePart(name: "Triangle II", instrumentID: kit.id, percussion: [triangle]),
                PalettePart(name: "Flute", instrumentID: SoundPreset.builtIn(program: 73).id)
            ]))
        }
        let conductor = Conductor(beforePreparing: { _ in }, output: {})
        let workspace = Workspace(score: Score(), sounds: store, conductor: conductor)
        defer { conductor.reset() }
        workspace.resolveConflict = { _, _, _, _ in
            XCTFail("Simultaneous attacks on distinct hits must coexist.")
            return .cancel
        }
        guard try workspace.newFromPalette(saved) else { return XCTFail("Could not create a score") }
        XCTAssertEqual(workspace.score.tracks.map(\.name), ["Percussion I", "Triangle II", "Flute"])
        guard workspace.score.tracks.count == 3 else { return XCTFail("Expected three independent tracks") }
        let tracks = workspace.score.tracks
        XCTAssertEqual(tracks[0].percussion, combined)
        XCTAssertEqual(tracks[1].percussion, [triangle])
        XCTAssertNil(tracks[2].percussion)
        workspace.edit("Set key") { $0.key = 2 }
        workspace.zoom = 0.5
        workspace.setLength(Score.ppq)
        workspace.chooseTool(.pencil)
        let window = EditorWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 580),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.workspace = workspace
        window.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(rootView: StudioView().environmentObject(workspace))
        window.contentView = host
        try await draw(host, save: "PercussionEmptyCompact")
        let staff = try XCTUnwrap(canvas(in: host))
        func write(_ hit: PercussionHit, row: Int, beat: Int, add: Bool = false) async throws {
            let position = row == 1 ? 0 : hit.position
            let tick = (beat - 1) * Score.ppq
            let origin = try XCTUnwrap(staff.staff.rows.dropFirst(row).first)
            let p = NSPoint(x: staff.grid.x(tick) - staff.offset.x,
                            y: origin.center - CGFloat(position) * staff.grid.space / 2 - staff.offset.y)
            guard staff.bounds.contains(p) else { return XCTFail("Invisible target for \(hit.name) on beat \(beat)") }
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: staff.convert(p, to: nil),
                    modifierFlags: add ? .shift : [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            staff.mouseMoved(with: try event(.mouseMoved))
            XCTAssertEqual(staff.guide?.pitch, hit.pitch, "Hover disagrees with \(hit.name) on beat \(beat)")
            staff.mouseDown(with: try event(.leftMouseDown))
            staff.mouseUp(with: try event(.leftMouseUp))
            try await draw(host)
            let placed = try XCTUnwrap(workspace.score.tracks[row].notes.first { $0.start == tick && $0.pitch == hit.pitch })
            XCTAssertEqual(placed.duration, Score.ppq)
            XCTAssertNil(placed.spelling)
            let mark = try XCTUnwrap(staff.targets[row]?.first { $0.note.id == placed.id })
            let expected = staff.staff.rows[row].center - CGFloat(position) * staff.grid.space / 2
            XCTAssertEqual(mark.anchor.y, expected, accuracy: 0.5)
        }
        try await write(bass, row: 0, beat: 1)
        try await write(crash, row: 0, beat: 1, add: true)
        try await write(snare, row: 0, beat: 2)
        try await write(bass, row: 0, beat: 3)
        try await write(snare, row: 0, beat: 4)
        try await write(triangle, row: 0, beat: 4, add: true)
        try await write(triangle, row: 1, beat: 2)
        workspace.chooseTool(.pointer)
        try await draw(host, save: "PercussionWrittenCompact")
        let written = workspace.score.tracks
        XCTAssertEqual(written.map { $0.notes.count }, [6, 1, 0])
        XCTAssertEqual(written[2], tracks[2])
        try await checkProperties(workspace, name: "PercussionSingleProperties")
        let buttons = try XCTUnwrap(staff.accessibilityChildren() as? [NSAccessibilityElement])
        let crashButton = try XCTUnwrap(buttons.first { ($0.accessibilityLabel() ?? "").contains(crash.name) })
        XCTAssertTrue(crashButton.accessibilityPerformPress())
        XCTAssertEqual(workspace.selectedNotes.map(\.pitch), [49])
        XCTAssertTrue((staff.accessibilityValue() as? String)?.contains(crash.name) == true)
        try await checkProperties(workspace, name: "PercussionSharedProperties")
        workspace.deleteSelection()
        XCTAssertEqual(workspace.score.tracks[0].notes.filter { $0.start == 0 }.map(\.pitch), [35])
        workspace.undo()
        XCTAssertEqual(workspace.score.tracks, written)
        window.setContentSize(NSSize(width: 1440, height: 900))
        try await draw(host, save: "PercussionWritten")
        XCTAssertFalse(window.isVisible)
        try workspace.persist(to: file)
        let loaded = try ScoreStore.load(file)
        XCTAssertEqual(loaded.tracks, written)
        window.setContentSize(NSSize(width: 900, height: 580))
        workspace.setStepSource(.keyboard)
        try await draw(host, save: "PercussionWrittenStepCompact")
        workspace.setStepSource(.off)
        XCTAssertEqual(workspace.score.tracks, written)
        let captured = store.library.palette(name: "Copy", tracks: loaded.tracks)
        let fresh = try store.library.tracks(for: captured)
        XCTAssertEqual(fresh.map(\.percussion), written.map(\.percussion))
        XCTAssertTrue(fresh.allSatisfy { $0.notes.isEmpty })
        XCTAssertTrue(Set(fresh.map(\.id)).isDisjoint(with: written.map(\.id)))
        store.reload()
        XCTAssertEqual(store.library.palettes, [saved])
        var changed = saved
        changed.parts[0].percussion = [bass]
        _ = try store.update { try $0.savePalette(changed) }
        XCTAssertEqual(workspace.score.tracks, written)
        XCTAssertEqual(try ScoreStore.load(file).tracks, written)
    }
}
