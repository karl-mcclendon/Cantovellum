import AppKit
import Orchestra
import ScoreCore
import UniformTypeIdentifiers
import XCTest
@testable import Cantovellum

final class BounceOptionsTests: XCTestCase {
    @MainActor
    func testFormatChangesKeepNameRoutingAndCycle() async throws {
        _ = NSApplication.shared
        let score = Score.demo()
        let aux = try XCTUnwrap(score.auxes.first)
        let options = BounceOptions(score, format: .wav, aux: aux, loop: true)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Cue 3.2.wav"
        options.configure(panel)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(options.format, .wav)
        XCTAssertEqual(options.formats.numberOfItems, 4)
        XCTAssertEqual(options.formats.lastItem?.isEnabled, BounceFormat.mp3.isAvailable)
        XCTAssertEqual(panel.nameFieldStringValue, "Cue 3.2.wav")
        panel.nameFieldStringValue = "Reprise.2 — Mix.WAV"
        for format in [BounceFormat.aac, .alac, .mp3, .wav] where format.isAvailable {
            options.formats.selectItem(at: try XCTUnwrap(BounceFormat.allCases.firstIndex(of: format)))
            XCTAssertTrue(options.formats.sendAction(options.formats.action, to: options.formats.target))
            XCTAssertTrue(options.formats.titleOfSelectedItem?.hasPrefix(format.fileExtension.uppercased()) == true)
            XCTAssertEqual(panel.allowedContentTypes, [try XCTUnwrap(UTType(filenameExtension: format.fileExtension))])
            XCTAssertEqual(panel.nameFieldStringValue, "Reprise.2 — Mix." + format.fileExtension)
            XCTAssertEqual(options.selection.format, format)
            XCTAssertEqual(options.selection.output, .aux(aux.id))
            XCTAssertTrue(options.selection.loop)
        }
        options.buses.selectItem(at: 1)
        options.cycle.state = .off
        XCTAssertEqual(options.selection.output, .dry)
        XCTAssertFalse(options.selection.loop)
        XCTAssertFalse(panel.isVisible)
    }

    @MainActor
    func testMenuAndCompactAccessoryUseSameFourFormats() async throws {
        _ = NSApplication.shared
        let w = Workspace()
        let controller = ApplicationController(workspace: w)
        let file = try XCTUnwrap(controller.makeMenu().root.item(withTitle: "File")?.submenu)
        let bounce = try XCTUnwrap(file.item(withTitle: "Bounce Audio…") as? ActionItem)
        XCTAssertEqual(bounce.keyEquivalent, "b")
        XCTAssertTrue(bounce.validateMenuItem(bounce))
        XCTAssertNotNil(file.item(withTitle: "Bounce Cycle…"))
        XCTAssertNotNil(file.item(withTitle: "Bounce Selected Part…"))
        w.renderJob = "Busy.mp3"
        XCTAssertFalse(bounce.validateMenuItem(bounce))
        XCTAssertEqual(w.lastBounceFormat, .wav)
        var score = w.score
        score.auxes[0].name = String(repeating: "Long hall ", count: 25)
        let options = BounceOptions(score, format: .alac, aux: score.auxes[0], loop: false)
        XCTAssertEqual(options.format, .alac)
        let view = options.view
        let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .darkAqua)
        let background = NSBox(frame: view.bounds)
        background.boxType = .custom
        background.borderWidth = 0
        background.fillColor = .windowBackgroundColor
        background.contentViewMargins = .zero
        background.contentView = view
        window.contentView = background
        background.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(view.frame.width, 430)
        for control in [options.formats, options.buses, options.cycle] {
            let frame = control.convert(control.bounds, to: view)
            XCTAssertFalse(frame.isEmpty)
            XCTAssertTrue(view.bounds.contains(frame))
        }
        if let path = ProcessInfo.processInfo.environment["CANTOVELLUM_PREVIEW_DIR"] {
            let bitmap = try XCTUnwrap(background.bitmapImageRepForCachingDisplay(in: background.bounds))
            background.cacheDisplay(in: background.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent("BounceOptions.png"))
        }
    }
}
