import AppKit
import ScoreCore
import SwiftUI
import XCTest
@testable import Cantovellum

final class PercussionMapEditorTests: XCTestCase {
    private var source: SoundPreset {
        SoundPreset(name: "Kontakt Percussion", instrument: Plugin(name: "Kontakt", state: Data([1])))
    }

    private func kit() throws -> SoundPreset {
        var draft = PercussionMapDraft(source)
        draft.rows[0].name = "Steel Bell"
        draft.rows[0].key = "72"
        draft.rows[0].fallback = 56
        draft.rows[0].head = .diamond
        draft.rows[0].position = 5
        var drum = PercussionMapDraft.Row()
        drum.name = "Frame Drum"
        drum.key = "48"
        drum.fallback = 41
        drum.position = -3
        draft.rows.append(drum)
        return try draft.applying(to: source)
    }

    func testSourceKeysAndFallbackDrumsRemainIndependent() throws {
        let captured = try kit()
        XCTAssertEqual(captured.program, source.program)
        XCTAssertEqual(captured.instrument, source.instrument)
        XCTAssertEqual(captured.percussionHits.map(\.id), ["steel-bell", "frame-drum"])
        XCTAssertEqual(captured.percussionHits.map(\.pitch), [72, 48])
        XCTAssertEqual(captured.percussionHits.map(\.fallback), [56, 41])
        XCTAssertEqual(captured.percussionHits.map(\.position), [5, -3])
        XCTAssertEqual(captured.percussionHits.map(\.head), [.diamond, .normal])
        XCTAssertFalse(SoundPreset.drumKit.canDefinePercussion)
        XCTAssertFalse(SoundPreset(name: "Uncaptured", instrument: Plugin()).canDefinePercussion)
        XCTAssertFalse(SoundPreset.builtIn(program: 117).canDefinePercussion)
        var draft = PercussionMapDraft(captured)
        XCTAssertEqual(try draft.applying(to: captured), captured)
        draft.rows.removeAll()
        XCTAssertNil(try draft.applying(to: captured).percussionMap)
        XCTAssertEqual(captured.percussionHits.count, 2)
    }

    func testEditingFollowsTheOriginalHitWhileAReplacementGetsANewIdentity() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var library = SoundLibrary(url: url)
        let saved = try library.save(kit())
        var hits = saved.percussionHits
        hits[0].position = 8
        hits[0].head = .triangle
        let palette = try library.savePalette(InstrumentPalette(name: "Battery", parts: [
            PalettePart(name: "Current", instrumentID: saved.id, percussion: hits),
            PalettePart(name: "Pinned", instrumentID: saved.id, snapshot: saved, percussion: hits)
        ]))
        let tracks = try library.tracks(for: palette)
        var draft = PercussionMapDraft(saved)
        draft.rows[0].name = "Steel Bell II"
        draft.rows[0].key = "74"
        let edited = try library.save(draft.applying(to: saved))
        XCTAssertEqual(edited.percussionHits[0].id, "steel-bell")
        let current = try XCTUnwrap(library.palettes.first)
        let next = try library.tracks(for: current)
        XCTAssertEqual(next[0].percussion?.first?.pitch, 74)
        XCTAssertEqual(next[0].percussion?.first?.name, "Steel Bell II")
        XCTAssertEqual(next[0].percussion?.first?.position, 8)
        XCTAssertEqual(next[0].percussion?.first?.head, .triangle)
        XCTAssertEqual(next[1].percussion, hits)
        XCTAssertEqual(tracks[0].percussion, hits)
        var replacement = PercussionMapDraft(edited)
        replacement.rows[0] = PercussionMapDraft.Row()
        replacement.rows[0].name = "Steel Bell"
        replacement.rows[0].key = "62"
        replacement.rows[0].fallback = 39
        let newKit = try replacement.applying(to: edited)
        XCTAssertNotEqual(newKit.percussionHits[0].id, "steel-bell")
        XCTAssertThrowsError(try library.save(newKit))
        XCTAssertEqual(try SoundLibrary.load(from: url).palettes, [current])
    }

    func testInvalidDraftRowsDoNotBecomePlayableHits() throws {
        let sound = try kit()
        var draft = PercussionMapDraft(sound)
        for invalid in ["", "x", "-1", "128", "48", "4.5"] {
            draft.rows[0].key = invalid
            XCTAssertThrowsError(try draft.applying(to: sound), invalid)
        }
        draft.rows[0].key = "72"
        draft.rows[0].name = "frame-drum"
        XCTAssertThrowsError(try draft.applying(to: sound))
        draft.rows[0].name = "Chime"
        draft.rows[0].fallback = nil
        XCTAssertThrowsError(try draft.applying(to: sound))
        draft.rows[0].fallback = 40
        var switched = sound
        switched.setMapping(.init(written: .normal, technique: "Hits",
                                  trigger: .init(kind: .keyswitch, number: 72)))
        XCTAssertThrowsError(try draft.applying(to: switched))
        XCTAssertNoThrow(try draft.applying(to: sound))
    }

    @MainActor
    func testPreviewDisplaysOneCenteredStaffForTheSelectedSeparateHit() throws {
        let hits = try kit().percussionHits
        let split = PercussionStaffPreview(hits: hits, selectedID: "frame-drum", separate: true) { _ in }
        XCTAssertEqual(split.displayed, [hits[1]])
        XCTAssertTrue(split.singleLine)
        let shared = PercussionStaffPreview(hits: hits, selectedID: "frame-drum", separate: false) { _ in }
        XCTAssertFalse(shared.singleLine)
        XCTAssertEqual(shared.displayed, hits)
        XCTAssertTrue(PercussionStaffPreview(hits: [hits[0]], selectedID: nil, separate: false) { _ in }.singleLine)
    }

    @MainActor
    func testEditingTheSourceKeyByKeyboardAppliesOnlyToTheDraft() async throws {
        _ = NSApplication.shared
        let workspace = Workspace(score: Score(), sounds: SoundStore { SoundLibrary() })
        let sound = try kit()
        var applied: [PercussionHit]?
        let view = PercussionMapEditor(sound: sound) { applied = $0 }.environmentObject(workspace)
        let host = NSHostingView(rootView: view)
        XCTAssertLessThanOrEqual(host.fittingSize.width, 860)
        XCTAssertLessThanOrEqual(host.fittingSize.height, 500)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        func layout() async {
            for _ in 0..<3 {
                await Task.yield()
                host.layoutSubtreeIfNeeded()
            }
        }
        await layout()
        func keyField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.placeholderString == "0–127" { return field }
            return view.subviews.compactMap(keyField).first
        }
        let field = try XCTUnwrap(keyField(in: host))
        XCTAssertEqual(field.stringValue, "72")
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("73", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        await layout()
        XCTAssertNil(applied)
        if let path = ProcessInfo.processInfo.environment["CANTOVELLUM_PREVIEW_DIR"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: directory.appendingPathComponent("PercussionMap.png"))
        }
        let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertTrue(window.performKeyEquivalent(with: enter))
        await layout()
        XCTAssertEqual(applied?.first?.pitch, 73)
        XCTAssertEqual(applied?.first?.id, "steel-bell")
        XCTAssertEqual(sound.percussionHits.first?.pitch, 72)
        XCTAssertTrue(workspace.sounds.library.sounds.isEmpty)
        XCTAssertTrue(workspace.score.tracks.isEmpty)
    }
}
