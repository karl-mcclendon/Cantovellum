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
    private func sidebar(in window: NSWindow) throws -> NSTableView {
        func tableView(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            return view.subviews.compactMap(tableView).first
        }
        return try XCTUnwrap(tableView(in: XCTUnwrap(window.contentView)))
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
        if !modifiers.contains(.command) && code != 53 {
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
    func testDirectPercussionInsertIsOneUndoAndLeavesPalettesAlone() throws {
        let store = makeStore()
        let track = Track(name: "Acoustic Snare")
        let flute = Track(name: "Flute", program: 73)
        let workspace = Workspace(score: Score(tracks: [track, flute]), sounds: store)
        workspace.selectTrack(track.id)
        let revision = store.library.revision
        var draft = PalettePercussionDraft(palette: InstrumentPalette(name: "Drums"), sound: .drumKit, forScore: true)
        XCTAssertThrowsError(try workspace.addPercussion(draft))
        try draft.toggle(PercussionHit.resolve("Snare", in: draft.catalog))
        try draft.toggle(PercussionHit.resolve("Triangle", in: draft.catalog))
        try workspace.addPercussion(draft)
        XCTAssertEqual(workspace.score.tracks.map(\.name), ["Acoustic Snare", "Acoustic Snare 2", "Open Triangle", "Flute"])
        XCTAssertEqual(workspace.score.tracks.compactMap { $0.percussion?.count }, [1, 1])
        workspace.undo()
        XCTAssertEqual(workspace.score.tracks, [track, flute])
        try draft.setSeparate(false)
        draft.rename("Percussion I")
        try workspace.addPercussion(draft)
        XCTAssertEqual(workspace.score.tracks.map(\.name), ["Acoustic Snare", "Percussion I", "Flute"])
        XCTAssertEqual(workspace.score.tracks[1].percussion?.map(\.pitch), [38, 81])
        XCTAssertEqual(store.library.revision, revision)
        XCTAssertTrue(store.library.palettes.isEmpty)
    }

    @MainActor
    func testSelectingVisibleInstrumentsKeepsTheListInPlace() async throws {
        let store = makeStore()
        let sounds = try store.update { library in
            try (10...34).map { try library.save(SoundPreset(name: "Brass \($0)", program: 57)) }
        }
        let part = try sounds[12].makeTrack()
        let workspace = Workspace(score: Score(tracks: [part]), sounds: store)
        workspace.editSound(trackID: part.id)
        let window = try await panel(workspace)
        defer { window.close() }
        let table = try sidebar(in: window)
        let selected = table.selectedRow
        guard selected > 1 else { return XCTFail("Expected the assigned instrument to be selected.") }
        table.scroll(NSPoint(x: 0, y: table.rect(ofRow: selected).midY - table.visibleRect.height / 2))
        await layout(window)
        let start = table.visibleRect
        for offset in [1, -1] {
            let row = selected + offset
            let frame = table.rect(ofRow: row)
            XCTAssertGreaterThanOrEqual(frame.minY, start.minY)
            XCTAssertLessThanOrEqual(frame.maxY, start.maxY)
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            await layout(window)
            XCTAssertEqual(try field("Name your instrument", in: window).stringValue, sounds[12 + offset].name)
            XCTAssertEqual(table.visibleRect.minY, start.minY, accuracy: 0.5)
        }
        XCTAssertTrue(window.makeFirstResponder(table))
        for _ in 0..<5 {
            try await key("\u{F701}", code: 125, modifiers: [], in: window)
        }
        XCTAssertEqual(table.selectedRow, selected + 4)
        XCTAssertLessThanOrEqual(table.rect(ofRow: table.selectedRow).maxY, table.visibleRect.maxY + 0.5)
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
    func testSwitchingToAShorterPaletteWhileTheLastNameHasFocus() async throws {
        let store = makeStore()
        let parts = ["Violins 1", "Violins 2", "Violas", "Celli"].map { PalettePart(name: $0, instrumentID: "builtin-40") }
        let strings = try store.update { try $0.savePalette(InstrumentPalette(name: "Quartet", parts: parts)) }
        let solo = try store.update { try $0.savePalette(InstrumentPalette(name: "Solo", parts: [parts[0]])) }
        let workspace = Workspace(score: Score(), sounds: store)
        workspace.configureInstruments(section: .palettes)
        let window = try await panel(workspace)
        defer { window.close() }
        let last = try field("Part name", value: "Celli", in: window)
        XCTAssertTrue(window.makeFirstResponder(last))
        await layout(window)
        XCTAssertNotNil(last.currentEditor())
        let list = try sidebar(in: window)
        list.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        await layout(window)
        XCTAssertEqual(try field("Palette name", in: window).stringValue, solo.name)
        XCTAssertEqual(try field("Part name", in: window).stringValue, parts[0].name)
        XCTAssertFalse(workspace.hasUnsavedSoundDraft)
        XCTAssertEqual(store.library.palettes, [strings, solo])
    }

    @MainActor
    func testPartEditsFollowMovesAndIgnoreRemovedOrReplacedRows() {
        let first = PalettePart(name: "Violin I", instrumentID: "builtin-40")
        let second = PalettePart(name: "Violin II", instrumentID: "builtin-40")
        var draft = InstrumentPalette(name: "Duo", parts: [first, second])
        let palette = Binding(get: { draft }, set: { draft = $0 })
        let name = palette.part(second).name
        draft.parts.swapAt(0, 1)
        name.wrappedValue = "Solo"
        XCTAssertEqual(draft.parts.map(\.name), ["Solo", "Violin I"])
        draft.parts.removeFirst()
        _ = name.wrappedValue
        name.wrappedValue = "Late edit"
        XCTAssertEqual(draft.parts, [first])

        let original = palette.part(first)
        draft.revision += 1
        original.name.wrappedValue = "Before save"
        XCTAssertEqual(draft.parts, [first])
        let saved = palette.part(first)
        draft = InstrumentPalette(name: "Copy", revision: draft.revision, parts: [first])
        saved.instrumentID.wrappedValue = "builtin-42"
        XCTAssertEqual(draft.parts, [first])
    }

    @MainActor
    func testPaletteDropMovesCompleteRowsAndKeepsTheSavedPaletteUntilSave() throws {
        let store = makeStore()
        let violin = SoundPreset.builtIn(program: 40)
        let first = PalettePart(name: "Violins 1", instrumentID: violin.id)
        let second = PalettePart(name: "Violins 2", instrumentID: violin.id)
        let viola = PalettePart(name: "Violas", instrumentID: SoundPreset.builtIn(program: 41).id, clef: .alto)
        let patch = SoundPreset(name: "Solo Cello", program: 42, instrument: Plugin(state: Data([1, 2])))
        let cello = PalettePart(name: "Celli", instrumentID: patch.id, clef: .bass, snapshot: patch)
        let saved = try store.update {
            try $0.savePalette(InstrumentPalette(name: "Strings", parts: [first, second, viola, cello]))
        }
        var draft = saved
        let area = CGSize(width: 400, height: 240)
        let scroll = ScrollGeometry(contentOffset: .zero, contentSize: area, contentInsets: .init(), containerSize: area)
        func move(_ part: PalettePart, from start: CGFloat, to end: CGFloat) -> PalettePartDrag.Move? {
            let drag = PalettePartDrag(id: part.id, startY: start, point: CGPoint(x: 10, y: end))
            return drag.move(in: draft.parts, scroll: scroll)
        }
        let lift = try XCTUnwrap(move(cello, from: 210, to: 15))
        XCTAssertEqual(lift.offset(at: 0), 60)
        XCTAssertEqual(lift.offset(at: 3), -195)
        lift.apply(to: &draft.parts)
        XCTAssertEqual(draft.parts, [cello, first, second, viola])
        let lower = try XCTUnwrap(move(first, from: 90, to: 150))
        XCTAssertEqual(lower.offset(at: 2), -60)
        lower.apply(to: &draft.parts)
        XCTAssertEqual(draft.parts, [cello, second, first, viola])
        let last = try XCTUnwrap(move(cello, from: 30, to: 220))
        last.apply(to: &draft.parts)
        XCTAssertEqual(draft.parts, [second, first, viola, cello])
        let same = try XCTUnwrap(move(first, from: 90, to: 100))
        same.apply(to: &draft.parts)
        XCTAssertNil(move(cello, from: 210, to: -10))
        XCTAssertNil(move(cello, from: 210, to: 245))
        XCTAssertEqual(draft.parts, [second, first, viola, cello])
        XCTAssertEqual(store.library.palettes, [saved])
        _ = try store.update { try $0.savePalette(draft) }
        store.reload()
        XCTAssertEqual(store.library.palettes.first?.parts, draft.parts)
    }

    func testPaletteDropAccountsForScrollingAndIgnoresMissingParts() throws {
        let parts = (1...12).map { PalettePart(name: "Violin \($0)", instrumentID: "builtin-40") }
        let scroll = ScrollGeometry(contentOffset: CGPoint(x: 0, y: 240), contentSize: CGSize(width: 400, height: 720),
                                    contentInsets: .init(), containerSize: CGSize(width: 400, height: 240))
        func drop(_ rows: [PalettePart], x: CGFloat = 12) -> PalettePartDrag.Move? {
            let drag = PalettePartDrag(id: parts[1].id, startY: 90, point: CGPoint(x: x, y: 210))
            return drag.move(in: rows, scroll: scroll)
        }
        let move = try XCTUnwrap(drop(parts))
        XCTAssertEqual(move.destination, 7)
        XCTAssertEqual(move.offset(at: 1), 360)
        XCTAssertNil(drop(parts, x: -1))
        XCTAssertNil(drop([parts[1]]))
        XCTAssertNil(drop([parts[0], parts[2]]))
    }

    func testCancellingAPaletteDragStopsEdgeScrollingAndDiscardsTheMove() throws {
        let parts = (1...12).map { PalettePart(name: "Flute \($0)", instrumentID: "builtin-73") }
        var scroll = ScrollGeometry(contentOffset: .zero, contentSize: CGSize(width: 400, height: 720),
                                    contentInsets: .init(), containerSize: CGSize(width: 400, height: 240))
        var drag = PalettePartDrag(id: parts[0].id, startY: 30, point: CGPoint(x: 12, y: 230))
        for _ in 0..<12 { scroll.contentOffset.y = try XCTUnwrap(drag.scrollTarget(in: scroll)) }
        XCTAssertEqual(drag.move(in: parts, scroll: scroll)?.destination, 4)
        drag.cancelled = true
        XCTAssertNil(drag.scrollTarget(in: scroll))
        XCTAssertNil(drag.move(in: parts, scroll: scroll))
        drag = PalettePartDrag(id: parts[2].id, startY: 150, point: CGPoint(x: 12, y: 10))
        XCTAssertLessThan(try XCTUnwrap(drag.scrollTarget(in: scroll)), scroll.contentOffset.y)
        XCTAssertEqual(drag.move(in: parts, scroll: scroll)?.destination, 1)
        scroll.contentOffset.y = 0
        XCTAssertNil(drag.scrollTarget(in: scroll))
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
