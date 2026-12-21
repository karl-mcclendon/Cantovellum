import AppKit
import ScoreCore
import SwiftUI
import XCTest
@testable import Cantovellum

@MainActor
final class PalettePercussionTests: XCTestCase {
    private let kit = SoundPreset.drumKit
    private let flute = PalettePart(name: "Flute I", instrumentID: "builtin-73")

    private func hits() throws -> [PercussionHit] {
        try ["bass-drum", "snare", "triangle", "crash"].map { try PercussionHit.resolve($0, in: kit.percussionHits) }
    }

    private func row() throws -> PalettePart {
        PalettePart(name: "Percussion", instrumentID: kit.id, percussion: try hits())
    }

    func testMoveOutAndBackRetainsPositionsAndRemovesOnlyAnEmptySource() throws {
        let group = try row()
        let start = InstrumentPalette(name: "Concert Draft", parts: [flute, group])
        var edit = PalettePercussionDraft(palette: start, sound: kit, row: group)
        try edit.move("triangle", to: nil)
        let moved = try edit.result(for: start, library: SoundLibrary())
        let triangle = try XCTUnwrap(moved.palette.parts.last)
        XCTAssertEqual(moved.focus, triangle.id)
        XCTAssertEqual(moved.palette.parts.map(\.name), ["Flute I", "Percussion", "Open Triangle"])
        XCTAssertEqual(moved.palette.parts[1].percussion?.map(\.id), ["bass-drum", "snare", "crash"])
        XCTAssertEqual(triangle.percussion?.first?.position, 4)
        let solo = try XCTUnwrap(SoundLibrary().tracks(for: moved.palette).last)
        XCTAssertEqual(solo.percussionPosition(81), 0)
        XCTAssertEqual(start.parts, [flute, group])
        try edit.undoMove()
        XCTAssertEqual(try edit.result(for: start, library: SoundLibrary()).palette, start)

        var join = PalettePercussionDraft(palette: moved.palette, sound: kit, row: triangle)
        XCTAssertThrowsError(try join.toggle(XCTUnwrap(triangle.percussion?.first)))
        try join.move("triangle", to: group.id)
        XCTAssertTrue(join.movingLast)
        XCTAssertTrue(join.moveMessage?.contains("empty staff") == true)
        let combined = try join.result(for: moved.palette, library: SoundLibrary())
        XCTAssertEqual(combined.focus, group.id)
        XCTAssertEqual(combined.palette.parts.map(\.id), [flute.id, group.id])
        XCTAssertEqual(combined.palette.parts[1].percussion?.last?.position, 4)
        try join.undoMove()
        XCTAssertEqual(try join.result(for: moved.palette, library: SoundLibrary()).palette, moved.palette)
    }

    func testExplicitSwapAndIndependentSplitRetainHeadAndOrderedIDs() throws {
        let initial = try row()
        let start = InstrumentPalette(name: "Concert Draft", parts: [flute, initial])
        var edit = PalettePercussionDraft(palette: start, sound: kit, row: initial)
        XCTAssertThrowsError(try edit.setPosition(1, for: "bass-drum"))
        XCTAssertEqual(edit.hits, initial.percussion)
        try edit.setPosition(1, for: "bass-drum", swapping: "snare")
        edit.setHead(.diamond, for: "bass-drum")
        XCTAssertEqual(edit.hits.map(\.position), [1, -3, 4, 5])
        XCTAssertEqual(edit.hits.map(\.pitch), [36, 38, 81, 49])
        try edit.setSeparate(true)
        let split = try edit.result(for: start, library: SoundLibrary())
        XCTAssertEqual(split.palette.parts.first, flute)
        XCTAssertEqual(split.palette.parts[1].id, initial.id)
        XCTAssertEqual(split.focus, initial.id)
        XCTAssertEqual(split.palette.parts.dropFirst().compactMap { $0.percussion?.first }, edit.hits)
        XCTAssertEqual(split.palette.parts[1].percussion?.first?.head, .diamond)
        XCTAssertEqual(Set(split.palette.parts.map(\.id)).count, 5)
    }

    func testSeparateStavesAcceptWholeCatalogAndSharedStaffCannotOverflow() throws {
        let start = InstrumentPalette(name: "Studio")
        var edit = PalettePercussionDraft(palette: start, sound: kit)
        for hit in kit.percussionHits { try edit.toggle(hit) }
        XCTAssertFalse(edit.canShare)
        XCTAssertThrowsError(try edit.setSeparate(false))
        XCTAssertTrue(edit.splitting)
        let split = try edit.result(for: start, library: SoundLibrary()).palette.parts
        XCTAssertEqual(split.count, 47)
        XCTAssertEqual(split.compactMap { $0.percussion?.first }, kit.percussionHits)
        for hit in kit.percussionHits.dropFirst(17) { try edit.toggle(hit) }
        try edit.setSeparate(false)
        XCTAssertThrowsError(try edit.toggle(kit.percussionHits[17]))
        let full = try edit.result(for: start, library: SoundLibrary()).palette
        XCTAssertEqual(full.parts.count, 1)
        XCTAssertEqual(Set(try XCTUnwrap(full.parts.first?.percussion).map(\.position)).count, 17)
    }

    func testIncompatibleTargetsAndStalePaletteNeverConsumeSourceHit() throws {
        let first = try row()
        var duplicate = first
        duplicate.id = UUID().uuidString
        var pinned = PalettePart(name: "Drums", instrumentID: kit.id, snapshot: kit)
        pinned.percussion = [try PercussionHit.resolve("cowbell", in: kit.percussionHits)]
        var palette = InstrumentPalette(name: "Studio", parts: [first, duplicate, pinned, flute])
        var edit = PalettePercussionDraft(palette: palette, sound: kit, row: first)
        for target in [first, duplicate, pinned, flute] {
            XCTAssertThrowsError(try edit.move("snare", to: target.id))
            XCTAssertEqual(edit.hits, first.percussion)
            XCTAssertEqual(edit.parts, palette.parts)
        }
        palette.parts.removeFirst()
        XCTAssertThrowsError(try edit.result(for: palette, library: SoundLibrary()))
        XCTAssertEqual(palette.parts, [duplicate, pinned, flute])
    }

    func testScoreOnlyCustomPatchPinsItsMapAndReassignsByName() throws {
        let plugin = Plugin(subtype: "Gone", manufacturer: "Test", name: "Custom kit", state: Data([1]))
        var custom = SoundPreset(name: "Metal", instrument: plugin)
        let bell = PercussionHit(id: "cowbell", name: "Steel Bell", pitch: 72, fallback: 56, position: -2, head: .diamond)
        custom.percussionMap = [bell]
        let empty = InstrumentPalette(name: "Score")
        var edit = PalettePercussionDraft(palette: empty, sound: custom, forScore: true)
        try edit.toggle(bell)
        let temporary = try edit.result(for: empty, library: SoundLibrary()).palette
        let assigned = try XCTUnwrap(temporary.parts.first)
        XCTAssertEqual(assigned.name, bell.name)
        XCTAssertEqual(assigned.snapshot, custom)
        XCTAssertEqual(try SoundLibrary().tracks(for: temporary).first?.percussion, [bell])
        let remapped = try assigned.replacingInstrument(with: kit)
        XCTAssertNil(remapped.snapshot)
        XCTAssertEqual(remapped.percussion?.first?.pitch, 56)
        XCTAssertEqual(remapped.percussion?.first?.position, -2)
        XCTAssertEqual(remapped.percussion?.first?.head, .diamond)
        XCTAssertThrowsError(try assigned.replacingInstrument(with: .builtIn(program: 73)))
        let whole = PalettePercussionDraft(palette: temporary, sound: custom, row: assigned)
        let restored = try whole.result(for: temporary, library: SoundLibrary(), wholeKit: true).palette
        XCTAssertNil(restored.parts.first?.percussion)
        XCTAssertEqual(restored.parts.first?.snapshot, custom)
    }

    func testKeyboardHitSearchAndApplyInCompactSheet() async throws {
        let palette = InstrumentPalette(name: "Studio", parts: [flute])
        var applied: InstrumentPalette?
        let sheet = PalettePercussionDraft(palette: palette, sound: kit)
        let window = try await panel(sheet, compact: true) { edit, whole in
            applied = try edit.result(for: palette, library: SoundLibrary(), wholeKit: whole).palette
        }
        defer { window.close() }
        let search = try field("Search hits", in: window)
        XCTAssertTrue(window.makeFirstResponder(search))
        let editor = try XCTUnwrap(search.currentEditor() as? NSTextView)
        editor.insertText("Acoustic Snare", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        await layout(window)
        try await enter(in: window)
        XCTAssertEqual(try field("Staff name", in: window).stringValue, "Acoustic Snare")
        XCTAssertNil(applied)
        try await enter(in: window)
        try await nextHead(in: window)
        try await enter(in: window, command: true)
        XCTAssertEqual(applied?.parts.last?.percussion?.first?.id, "snare")
        XCTAssertEqual(applied?.parts.last?.percussion?.first?.head, .cross)
        XCTAssertEqual(applied?.parts.first, flute)
        XCTAssertFalse(window.isVisible)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var library = SoundLibrary(url: url)
        try library.savePalette(XCTUnwrap(applied))
        let saved = try XCTUnwrap(SoundLibrary.load(from: url).palettes.first)
        let row = try XCTUnwrap(saved.parts.last)
        let reopened = PalettePercussionDraft(palette: saved, sound: kit, row: row)
        XCTAssertEqual(reopened.hits.first?.head, .cross)
        let second = try await panel(reopened, compact: true) { edit, whole in
            applied = try edit.result(for: saved, library: library, wholeKit: whole).palette
        }
        defer { second.close() }
        try await nextHead(in: second)
        try await enter(in: second, command: true)
        XCTAssertEqual(applied?.parts.last?.percussion?.first?.head, .diamond)
        XCTAssertEqual(saved.parts.last?.percussion?.first?.head, .cross)
        XCTAssertFalse(second.isVisible)
    }

    func testPaletteAndStaffLayouts() async throws {
        let group = try row()
        let palette = InstrumentPalette(name: "Concert Draft", parts: [flute, group])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SoundStore { try SoundLibrary.load(from: url) }
        let saved = try store.update { try $0.savePalette(palette) }
        let workspace = Workspace(score: Score(), sounds: store)
        workspace.configureInstruments(section: .palettes)
        let editor = try XCTUnwrap(workspace.soundEditor)
        for compact in [true, false] {
            let suffix = compact ? "Compact" : ""
            let size = compact ? CGSize(width: 900, height: 580) : nil
            let host = NSHostingView(rootView: SoundLibraryView(workspace: workspace, editor: editor, availableSize: size))
            let paletteWindow = makeWindow(host)
            defer { paletteWindow.close() }
            await layout(paletteWindow)
            try snapshot(paletteWindow, name: "PercussionPalette\(suffix)")
            var sheet = PalettePercussionDraft(palette: saved, sound: kit, row: group)
            for split in [false, true] {
                try sheet.setSeparate(split)
                let window = try await panel(sheet, compact: compact) { _, _ in XCTFail("Unexpected apply") }
                defer { window.close() }
                try snapshot(window, name: split ? "PercussionSplit\(suffix)" : "PercussionShared\(suffix)")
            }
        }
        XCTAssertEqual(store.library.palettes, [saved])
        XCTAssertTrue(workspace.score.tracks.isEmpty)
    }

    private func panel(_ draft: PalettePercussionDraft, compact: Bool,
                       apply: @escaping (PalettePercussionDraft, Bool) throws -> Void) async throws -> NSWindow {
        let size = compact ? CGSize(width: 900, height: 580) : nil
        let workspace = Workspace(score: Score(), sounds: SoundStore { SoundLibrary() })
        let view = PercussionStaffSheet(workspace: workspace, draft: draft, availableSize: size, apply: apply)
        let host = NSHostingView(rootView: view)
        if let size {
            XCTAssertLessThanOrEqual(host.fittingSize.width, size.width)
            XCTAssertLessThanOrEqual(host.fittingSize.height, size.height)
        }
        let window = makeWindow(host)
        await layout(window)
        return window
    }

    private func makeWindow(_ host: NSView) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        return window
    }

    private func layout(_ window: NSWindow) async {
        for _ in 0..<3 {
            await Task.yield()
            window.contentView?.layoutSubtreeIfNeeded()
        }
    }

    private func field(_ prompt: String, in window: NSWindow) throws -> NSTextField {
        func search(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.placeholderString == prompt { return field }
            return view.subviews.compactMap(search).first
        }
        return try XCTUnwrap(search(XCTUnwrap(window.contentView)))
    }

    private func enter(in window: NSWindow, command: Bool = false) async throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: command ? .command : [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        if command { XCTAssertTrue(window.performKeyEquivalent(with: event)) }
        else { window.sendEvent(event) }
        await layout(window)
    }

    private func nextHead(in window: NSWindow) async throws {
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [.command, .control], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "h", charactersIgnoringModifiers: "h", isARepeat: false, keyCode: 4))
        XCTAssertTrue(window.performKeyEquivalent(with: key))
        await layout(window)
    }

    private func snapshot(_ window: NSWindow, name: String) throws {
        let host = try XCTUnwrap(window.contentView)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(data.count, 8192)
        if let path = ProcessInfo.processInfo.environment["CANTOVELLUM_PREVIEW_DIR"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent("\(name).png"))
        }
    }
}
