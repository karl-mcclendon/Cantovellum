import AppKit
import ScoreCore
import SwiftUI
import XCTest
@testable import Cantovellum

final class InstrumentWorkflowTests: XCTestCase {
    @MainActor
    private func makeStore() -> SoundStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return SoundStore { try SoundLibrary.load(from: url) }
    }

    @MainActor
    private func panel(_ workspace: Workspace) async throws -> NSWindow {
        _ = NSApplication.shared
        let editor = try XCTUnwrap(workspace.soundEditor)
        let host = NSHostingView(rootView: SoundLibraryView(workspace: workspace, editor: editor,
                                                          availableSize: CGSize(width: 900, height: 580)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        await layout(window)
        return window
    }

    @MainActor
    private func layout(_ window: NSWindow) async {
        for _ in 0..<3 {
            await Task.yield()
            window.contentView?.layoutSubtreeIfNeeded()
        }
    }

    @MainActor
    private func field(_ prompt: String, value: String? = nil, in window: NSWindow) throws -> NSTextField {
        func fields(_ view: NSView) -> [NSTextField] {
            if let field = view as? NSTextField { return [field] }
            return view.subviews.flatMap(fields)
        }
        let all = fields(try XCTUnwrap(window.contentView))
        return try XCTUnwrap(all.first { $0.placeholderString == prompt && (value == nil || $0.stringValue == value) }, prompt)
    }

    @MainActor
    private func type(_ value: String, into field: NSTextField, in window: NSWindow) async throws {
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText(value, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        await layout(window)
    }

    @MainActor
    private func key(_ chars: String, code: UInt16, modifiers: NSEvent.ModifierFlags, in window: NSWindow) async throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
            isARepeat: false, keyCode: code))
        if modifiers.isEmpty && code != 53 {
            window.sendEvent(event)
        } else {
            XCTAssertTrue(window.performKeyEquivalent(with: event), "Unanswered shortcut \(code)")
        }
        await layout(window)
    }

    @MainActor
    private func preview(_ query: String, in window: NSWindow) async throws {
        try await key("f", code: 3, modifiers: .command, in: window)
        try await type(query, into: field("Search instruments", in: window), in: window)
        try await key("\r", code: 36, modifiers: [], in: window)
    }

    @MainActor
    func testKeyboardSearchPreviewsThenAssignsOnlyToTheLinkedPart() async throws {
        let store = makeStore()
        let core = try store.update { try $0.save(SoundPreset(name: "BBC Core Flute", program: 73)) }
        let discover = try store.update { try $0.save(SoundPreset(name: "BBC Discover Flute", program: 73)) }
        let parts = try [core.makeTrack(name: "Flute I"), core.makeTrack(name: "Flute II · Principal and Alto Doubling")]
        let workspace = Workspace(score: Score(tracks: parts), sounds: store)
        workspace.editSound(trackID: parts[1].id)
        let window = try await panel(workspace)
        defer { window.close() }
        try await preview("Discover", in: window)
        XCTAssertEqual(try field("Name your instrument", in: window).stringValue, discover.name)
        XCTAssertEqual(workspace.score.tracks, parts)
        XCTAssertNil(workspace.undoName)
        try await key("\r", code: 36, modifiers: .command, in: window)
        XCTAssertEqual(workspace.score.tracks[0], parts[0])
        XCTAssertEqual(workspace.score.tracks[1].name, parts[1].name)
        XCTAssertEqual(workspace.score.tracks[1].currentSound, discover)
        XCTAssertFalse(window.isVisible)
    }

    @MainActor
    func testKeyboardReplacementOfMissingSourceCanBeUndone() async throws {
        let store = makeStore()
        let substitute = try store.update { try $0.save(SoundPreset(name: "Practice Pipes", program: 109)) }
        let absent = Plugin(subtype: "Gone", manufacturer: "Fake", name: "EastWest: Opus", state: Data([1]))
        let pipes = SoundPreset(name: "Highland Pipes", instrument: absent)
        let part = try pipes.makeTrack(name: "Bagpipes")
        let workspace = Workspace(score: Score(tracks: [part]), sounds: store)
        workspace.editSound(trackID: part.id)
        let window = try await panel(workspace)
        defer { window.close() }
        XCTAssertEqual(workspace.playbackScore.tracks[0].playbackSound, .builtIn(program: 0))
        try await preview("Practice Pipes", in: window)
        XCTAssertEqual(try field("Name your instrument", in: window).stringValue, substitute.name)
        XCTAssertEqual(workspace.score.tracks, [part])
        try await key("\r", code: 36, modifiers: .command, in: window)
        XCTAssertEqual(workspace.score.tracks[0].name, part.name)
        XCTAssertEqual(workspace.score.tracks[0].currentSound, substitute)
        workspace.undo()
        XCTAssertEqual(workspace.score.tracks, [part])
        XCTAssertEqual(workspace.playbackScore.tracks[0].playbackSound, .builtIn(program: 0))
        XCTAssertFalse(window.isVisible)
    }

    @MainActor
    func testSavingAnInstrumentByKeyboardKeepsBothPartsOnTheirOriginalVersion() async throws {
        let store = makeStore()
        let core = try store.update { try $0.save(SoundPreset(name: "BBC Core Flute", program: 73)) }
        let parts = try [core.makeTrack(name: "Flute I"), core.makeTrack(name: "Flute II")]
        let workspace = Workspace(score: Score(tracks: parts), sounds: store)
        workspace.editSound(trackID: parts[1].id)
        let window = try await panel(workspace)
        defer { window.close() }
        let name = try field("Name your instrument", in: window)
        XCTAssertTrue(window.makeFirstResponder(name))
        try await type("BBC Core Solo Flute", into: name, in: window)
        XCTAssertTrue(workspace.hasUnsavedSoundDraft)
        try await key("s", code: 1, modifiers: .command, in: window)
        let saved = try XCTUnwrap(store.library.sounds.first { $0.id == core.id })
        XCTAssertEqual(saved.name, "BBC Core Solo Flute")
        XCTAssertEqual(saved.revision, core.revision + 1)
        XCTAssertFalse(workspace.hasUnsavedSoundDraft)
        try await key("\u{1B}", code: 53, modifiers: [], in: window)
        XCTAssertEqual(workspace.score.tracks, parts)
        XCTAssertNil(workspace.undoName)
        XCTAssertFalse(window.isVisible)
    }

    @MainActor
    func testKeyboardReorderingKeepsMovingTheSamePalettePartUntilSaved() async throws {
        let store = makeStore()
        let names = ["Flute I", "Flute II", "Solo Violin", "Glass Tide", "Bass Flute"]
        let rows = names.map { PalettePart(name: $0, instrumentID: SoundPreset.builtIn(program: 73).id) }
        let palette = try store.update { try $0.savePalette(InstrumentPalette(name: "Chamber Glass", parts: rows)) }
        let workspace = Workspace(score: Score(), sounds: store)
        workspace.configureInstruments(section: .palettes)
        let window = try await panel(workspace)
        defer { window.close() }
        let last = try field("Part name", value: "Bass Flute", in: window)
        XCTAssertTrue(window.makeFirstResponder(last))
        await layout(window)
        for _ in 0..<2 {
            try await key("\u{F700}", code: 126, modifiers: [.option, .function, .numericPad], in: window)
            XCTAssertTrue(workspace.hasUnsavedSoundDraft)
        }
        XCTAssertEqual(store.library.palettes, [palette])
        try await key("s", code: 1, modifiers: .command, in: window)
        let saved = try XCTUnwrap(store.library.palettes.first)
        XCTAssertEqual(saved.parts.map(\.name), ["Flute I", "Flute II", "Bass Flute", "Solo Violin", "Glass Tide"])
        XCTAssertTrue(workspace.score.tracks.isEmpty)
        XCTAssertFalse(window.isVisible)
    }
}
