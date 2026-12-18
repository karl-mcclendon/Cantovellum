import AppKit
import ScoreCore
import SwiftUI
import XCTest
@testable import Cantovellum
@testable import Orchestra

final class SpottingTests: XCTestCase {
    @MainActor
    private func studio(_ workspace: Workspace) -> EditorWindow {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 900, height: 580)
        let window = EditorWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.workspace = workspace
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: StudioView().environmentObject(workspace))
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    @MainActor
    private func prose(_ id: String, in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView, text.accessibilityIdentifier() == "spot-text-\(id)" { return text }
        for child in view.subviews {
            if let text = prose(id, in: child) { return text }
        }
        return nil
    }

    @MainActor
    private func snapshot(_ view: NSView, _ name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["CANTOVELLUM_PREVIEW_DIR"] else { return }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(name + ".png"))
    }

    @MainActor
    func testRepeatedShortcutDuringPlaybackCapturesEachPointAndFocusesItsProse() async throws {
        let ready = expectation(description: "Playback started once")
        let conductor = Conductor(beforePreparing: { _ in }, output: {
            ready.fulfill()
            try await Task.sleep(for: .seconds(30))
        })
        let w = Workspace(score: .empty(), conductor: conductor)
        let window = studio(w)
        defer { conductor.reset(); window.close() }
        let controller = ApplicationController(workspace: w)
        let menu = controller.makeMenu().root.item(withTitle: "Compose")?.submenu
        let command = try XCTUnwrap(menu?.item(withTitle: "Add Spot at Playhead") as? ActionItem)
        XCTAssertEqual(command.keyEquivalent, "m")
        XCTAssertEqual(command.keyEquivalentModifierMask, [.command, .shift])
        w.seek(to: 1257)
        w.togglePlayback()
        await fulfillment(of: [ready], timeout: 5)
        for value in ["Start the swell here.", "Let the cello wait."] {
            let prior = window.firstResponder
            let reveal = w.spotRevealID
            XCTAssertTrue(command.validateMenuItem(command))
            command.invoke(nil)
            XCTAssertEqual(w.panel, .spotting)
            XCTAssertNotEqual(w.spotRevealID, reveal)
            let deadline = ContinuousClock.now + .seconds(2)
            repeat {
                window.contentView?.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(5))
                if let text = window.firstResponder as? NSTextView, text !== prior,
                   text.accessibilityLabel() == "Spot text" { break }
            } while ContinuousClock.now < deadline
            let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
            XCTAssertFalse(editor === prior)
            XCTAssertEqual(editor.accessibilityLabel(), "Spot text")
            let id = try XCTUnwrap(w.selectedSpot?.id)
            XCTAssertEqual(editor.accessibilityIdentifier(), "spot-text-\(id)")
            XCTAssertNil(w.pendingSpotFocus)
            editor.insertText(value, replacementRange: NSRange(location: 0, length: 0))
            XCTAssertEqual(w.selectedSpot?.text, value)
            XCTAssertEqual(w.selectedSpot?.tick, 1257)
            XCTAssertTrue(w.isPlaying)
            XCTAssertFalse(w.isLoading)
            XCTAssertEqual(w.playhead, 1257)
        }
        XCTAssertEqual(w.score.spots.map(\.text), ["Start the swell here.", "Let the cello wait."])
        XCTAssertNil(conductor.errorMessage)
    }

    @MainActor
    func testPreviewCaptureKeepsElapsedTimeForPreviousRevisionAndScorePositionForPiano() async throws {
        for sameDocument in [true, false] {
            let ready = expectation(description: "Preview started")
            let conductor = Conductor(beforePreparing: { _ in }, output: {
                ready.fulfill()
                try await Task.sleep(for: .seconds(30))
            })
            defer { conductor.reset() }
            let score = Score(tempo: 120, bars: 1, tracks: [Track()])
            let w = Workspace(score: score, conductor: conductor)
            let source = Score(id: sameDocument ? score.id : "piano", tempo: 60, bars: 4, tracks: [Track()])
            w.seek(to: 714)
            w.listen(to: source, from: 2400, to: 3600, revision: true)
            await fulfillment(of: [ready], timeout: 5)
            XCTAssertEqual(w.playhead, 2400)
            w.addSpotAtPlayhead()
            let spot = try XCTUnwrap(w.selectedSpot)
            XCTAssertEqual(spot.tick, sameDocument ? 4800 : 714)
            XCTAssertEqual(spot.seconds, sameDocument ? 5 : nil)
            XCTAssertEqual(spot.exceedsScore(score), sameDocument)
            XCTAssertFalse(w.isPreviewing)
            XCTAssertEqual(w.playhead, 714)
            try w.score.validate()
        }
    }

    @MainActor
    func testCaptureKeepsExactPlayheadAndMusicSelectionThenEditsUndoIndependently() async throws {
        let note = Note(start: 400)
        let track = Track(notes: [note])
        let initial = Score(tracks: [track], markers: [Marker(name: "A")])
        let w = Workspace(score: initial)
        w.panel = .pianoRoll
        w.selectNote(note.id, trackID: track.id)
        w.seek(to: 917)
        w.addSpotAtPlayhead()
        let spot = try XCTUnwrap(w.selectedSpot)
        XCTAssertEqual(spot.tick, 917)
        XCTAssertEqual(w.playhead, 917)
        XCTAssertFalse(w.showsSpotMarkers)
        XCTAssertEqual(w.panel, .spotting)
        XCTAssertEqual(w.selectedNotes, [note])
        w.editSpotText(spot.id, field: \.name, text: "Breath")
        w.editSpotText(spot.id, field: \.text, text: "Wait")
        w.editSpotText(spot.id, field: \.text, text: "Wait for the door.")
        XCTAssertEqual(w.selectedSpot?.text, "Wait for the door.")
        XCTAssertEqual(w.score.markers, initial.markers)
        XCTAssertEqual(w.score.tracks, initial.tracks)
        w.undo()
        XCTAssertEqual(w.selectedSpot?.text, "")
        XCTAssertEqual(w.selectedSpot?.name, "Breath")
        w.undo()
        w.undo()
        XCTAssertEqual(w.score, initial)
        XCTAssertNil(w.selectedSpot)
        w.redo()
        XCTAssertEqual(w.selectedSpot, spot)
    }

    @MainActor
    func testProseFocusSelectsWithoutSeekingAndArrowsNavigateOnlyOutsideText() async throws {
        let note = Note(pitch: 52)
        let track = Track(notes: [note])
        let a = Spot(name: "Look", text: "Wait.", tick: 240)
        let b = Spot(name: "Turn", text: "Lift.", tick: 1440)
        let w = Workspace(score: Score(tracks: [track], spots: [b, a]))
        w.selectNote(note.id, trackID: track.id)
        w.openSpot(a.id)
        let window = studio(w)
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        func key(_ value: String, _ code: UInt16) throws {
            window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: value,
                charactersIgnoringModifiers: value, isARepeat: false, keyCode: code)))
        }
        w.seek(to: 824)
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(prose(b.id, in: host))
        let reveal = w.spotRevealID
        XCTAssertTrue(window.makeFirstResponder(editor))
        XCTAssertEqual(w.selectedSpot, b)
        editor.insertText("Wait for a breath.\nThen move.", replacementRange: NSRange(location: 0, length: 5))
        try key("\u{F700}", 126)
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(w.selectedSpot?.id, b.id)
        XCTAssertEqual(editor.string, "Wait for a breath.\nThen move.")
        XCTAssertEqual(w.selectedSpot?.text, editor.string)
        XCTAssertEqual(w.playhead, 824)
        XCTAssertEqual(w.spotRevealID, reveal)
        try key("\u{1b}", 53)
        XCTAssertFalse(window.isEditingText)
        try key("\u{F700}", 126)
        XCTAssertEqual(w.selectedSpot, a)
        XCTAssertNotEqual(w.spotRevealID, reveal)
        try key("\u{F700}", 126)
        XCTAssertEqual(w.selectedSpot, a)
        try key("\u{F701}", 125)
        try key("\u{F701}", 125)
        XCTAssertEqual(w.selectedSpot?.id, b.id)
        try key("\r", 36)
        let deadline = ContinuousClock.now + .seconds(2)
        repeat {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(5))
        } while !window.isEditingText && ContinuousClock.now < deadline
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertNil(w.pendingSpotFocus)
        XCTAssertEqual(w.playhead, 824)
        XCTAssertEqual(w.entryTick, a.tick)
        XCTAssertEqual(w.score.tracks, [track])
        XCTAssertEqual(w.selectedNoteIDs, [note.id])
    }

    @MainActor
    func testFirstAndLastSpotToggleOnlyScoreAndRollMarkers() async throws {
        let w = Workspace(score: .empty())
        XCTAssertFalse(w.showsSpotMarkers)
        w.panel = .spotting
        let window = studio(w)
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        try snapshot(host, "Spotting-Empty")
        w.addSpotAtPlayhead()
        let id = try XCTUnwrap(w.selectedSpot?.id)
        for panel in EditorPanel.allCases {
            w.panel = panel
            XCTAssertEqual(w.showsSpotMarkers, panel == .score || panel == .pianoRoll)
        }
        w.panel = .score
        w.removeSpot(id)
        XCTAssertFalse(w.showsSpotMarkers)
        XCTAssertNil(w.selectedSpot)
        w.undo()
        XCTAssertTrue(w.showsSpotMarkers)
    }

    @MainActor
    func testNavigationUsesElapsedOrderAndDeletionPreservesLinkedSketchAndNotes() async throws {
        let sketch = Motif(name: "Lift", notes: [Note()])
        let note = Note(start: 480)
        let track = Track(notes: [note])
        let a = Spot(name: "Later", tick: 1440)
        let b = Spot(name: "First", tick: 480, seconds: 0.5, motifID: sketch.id)
        let c = Spot(name: "Same time", tick: 480)
        let w = Workspace(score: Score(tempo: 120, tracks: [track], motifs: [sketch], spots: [a,b,c]))
        XCTAssertEqual(w.orderedSpots.map(\.id), [b.id, c.id, a.id])
        XCTAssertEqual(w.selectedSpot?.id, b.id)
        w.panel = .brief
        w.openSpot(b.id)
        XCTAssertEqual(w.panel, .spotting)
        XCTAssertEqual(w.playhead, 480)
        XCTAssertEqual(w.entryTick, 480)
        w.selectNote(note.id, trackID: track.id)
        w.linkSelection(motifID: sketch.id, spotID: b.id)
        w.removeSpot(b.id)
        XCTAssertEqual(w.selectedSpot, c)
        let link = try XCTUnwrap(w.score.passages.first)
        XCTAssertNil(link.spotID)
        XCTAssertEqual(link.motifID, sketch.id)
        XCTAssertEqual(w.score.tracks, [track])
        XCTAssertEqual(w.score.motifs, [sketch])
        w.undo()
        XCTAssertEqual(w.selectedSpot, b)
        XCTAssertEqual(w.score.passages.first?.spotID, b.id)
        w.moveSpot(a.id, to: 120)
        XCTAssertEqual(w.orderedSpots.first?.id, a.id)
        w.undo()
        XCTAssertEqual(w.selectedSpot, b)
    }

    @MainActor
    func testTempoAndUndoReorderElapsedAndMusicalSpotsWithoutChangingSelection() {
        let fixed = Spot(name: "Cut", tick: 1440, seconds: 1.5)
        let beat = Spot(name: "Beat", tick: 960)
        let w = Workspace(score: Score(tempo: 120, spots: [fixed, beat]))
        w.openSpot(fixed.id)
        XCTAssertEqual(w.orderedSpots, [beat, fixed])
        w.edit("Change Tempo") { $0.tempo = 60 }
        XCTAssertEqual(w.orderedSpots.map(\.id), [fixed.id, beat.id])
        XCTAssertEqual(w.selectedSpot?.id, fixed.id)
        XCTAssertEqual(w.selectedSpot?.start(in: w.score), 720)
        w.undo()
        XCTAssertEqual(w.orderedSpots, [beat, fixed])
        XCTAssertEqual(w.selectedSpot, fixed)
    }

    func testPointRangeAndLockConversionPreserveMeterAndSubmillisecondValues() throws {
        var score = Score(tempo: 80, numerator: 6, denominator: 8, bars: 4)
        let original = Spot(name: "Start swell", tick: 479)
        var draft = SpotTiming(original, in: score)
        XCTAssertEqual(draft.start, "1:2:239")
        draft.ranged = true
        draft.end = "2:3:0"
        let phrase = try XCTUnwrap(draft.applying(to: original, in: score))
        XCTAssertEqual(phrase.endTick, 1920)
        draft.setFixed(true, in: score)
        let fixed = try XCTUnwrap(draft.applying(to: original, in: score))
        XCTAssertEqual(fixed.seconds, score.seconds(at: 479))
        XCTAssertEqual(fixed.endSeconds, 3)
        score.tempo = 160
        XCTAssertEqual(fixed.start(in: score), 958)
        XCTAssertEqual(fixed.end(in: score), 3840)
        draft.setFixed(false, in: score)
        draft.ranged = false
        let point = try XCTUnwrap(draft.applying(to: fixed, in: score))
        XCTAssertEqual(point.tick, 958)
        XCTAssertNil(point.seconds)
        XCTAssertNil(point.endTick)
        XCTAssertNil(point.endSeconds)
    }

    @MainActor
    func testTimingEditsKeepTheSameSpotSelectedAndPreserveLatestProse() async throws {
        let a = Spot(name: "Lift", tick: 120)
        let b = Spot(name: "Breath", tick: 480)
        let w = Workspace(score: Score(spots: [a, b]))
        w.panel = .spotting
        var timing = SpotTiming(a, in: w.score)
        timing.start = "2:2:0"
        let updated = try XCTUnwrap(timing.applying(to: a, in: w.score))
        w.editSpotText(a.id, field: \.text, text: "Delay the bass.")
        w.setSpotTiming(updated)
        XCTAssertEqual(w.selectedSpot?.id, a.id)
        XCTAssertEqual(w.selectedSpot?.text, "Delay the bass.")
        XCTAssertEqual(w.playhead, updated.tick)
        w.undo()
        XCTAssertEqual(w.playhead, 0)
        XCTAssertEqual(w.selectedSpot?.tick, a.tick)
        XCTAssertEqual(w.selectedSpot?.text, "Delay the bass.")
    }

    func testTimingValidationAndDurationWhenMovingNearEnd() throws {
        let score = Score(tempo: 120, bars: 2)
        let range = Spot(name: "Swell", tick: 480, endTick: 1440)
        XCTAssertEqual(SpotTiming.parsePosition("3:1:0", in: score), score.lengthTicks)
        for invalid in ["1:0:0", "2:5:0", "1:3:480", "1::1", "3:1:1", "0", "-2", "99999999999999999999"] {
            XCTAssertNil(SpotTiming.parsePosition(invalid, in: score), invalid)
        }
        XCTAssertEqual(SpotTiming.parseTime("1:00:10.125"), 3610.125)
        for invalid in ["1:60", "0:-2", "NaN", "inf", "0:03:", "-20", "1:61:00"] {
            XCTAssertNil(SpotTiming.parseTime(invalid), invalid)
        }
        var draft = SpotTiming(range, in: score)
        draft.end = "1:2"
        XCTAssertNil(draft.applying(to: range, in: score))
        let moved = range.moved(to: score.lengthTicks, in: score)
        XCTAssertEqual(moved.tick, score.lengthTicks - 960)
        XCTAssertEqual(moved.endTick, score.lengthTicks)
        let fixed = Spot(name: "", text: "First line\nMore", tick: 0, endTick: 960, seconds: 0, endSeconds: 1)
        XCTAssertEqual(fixed.displayTitle, "First line")
        let last = fixed.moved(to: score.lengthTicks, in: score)
        XCTAssertEqual(last.seconds, 4)
        XCTAssertEqual(last.endSeconds, 5)
        XCTAssertTrue(last.exceedsScore(score))
        XCTAssertEqual(last.previewRange(in: score), 1920..<3840)
        let past = Spot(name: "", tick: 4800, seconds: 5)
        XCTAssertNil(past.previewRange(in: score))
    }

    func testOverviewKeepsFixedPositionsAndBoundsSelectionToTheScore() throws {
        let range = Spot(name: "Release", tick: 2880, endTick: 4800, seconds: 3, endSeconds: 5)
        let together = Spot(name: "Close", tick: 2880)
        let outside = Spot(name: "After fade", tick: 3840, seconds: 4.0001)
        let score = Score(tempo: 120, bars: 2, spots: [range, together, outside])
        let scale = SpottingOverviewScale(score: score, width: 856)
        XCTAssertEqual(scale.tick(-10), 0)
        XCTAssertEqual(scale.tick(860), score.lengthTicks)
        let start = try XCTUnwrap(scale.x(3))
        let end = try XCTUnwrap(scale.x(4))
        XCTAssertEqual(scale.tick(start), 2880)
        XCTAssertEqual(scale.span(range, in: score), start..<end)
        XCTAssertNil(scale.x(4.0001))
        let pins = scale.pins(score.spots, in: score, selected: together.id)
        XCTAssertEqual(pins.map(\.id), [together.id])
        XCTAssertEqual(pins.first?.group, [range, together])
        XCTAssertEqual(pins.first?.x, start)
    }

    @MainActor
    func testOverviewScrubSeeksWithoutChangingSelectionOrSpotTiming() async throws {
        let spot = Spot(name: "Breath", tick: 1920)
        let score = Score(tempo: 120, bars: 4, spots: [spot])
        let w = Workspace(score: score)
        w.openSpot(spot.id)
        let window = studio(w)
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        func target(_ x: CGFloat, y: CGFloat) -> NSView? {
            host.hitTest(host.convert(NSPoint(x: x, y: y), to: host.superview))
        }
        let scrubber = try XCTUnwrap(target(450, y: 181) as? SpottingScrubber)
        XCTAssertEqual(scrubber.bounds.width, 856, accuracy: 1)
        func event(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat = 181) throws -> NSEvent {
            let location = host.convert(NSPoint(x: x, y: y), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
        }
        XCTAssertFalse(target(236, y: 150) is SpottingScrubber)
        XCTAssertTrue(target(450, y: 150) === scrubber)
        scrubber.mouseDown(with: try event(.leftMouseDown, x: 450, y: 150))
        scrubber.mouseUp(with: try event(.leftMouseUp, x: 450, y: 150))
        XCTAssertEqual(w.playhead, score.lengthTicks / 2)
        scrubber.mouseDown(with: try event(.leftMouseDown, x: 450))
        scrubber.mouseDragged(with: try event(.leftMouseDragged, x: 664))
        scrubber.mouseUp(with: try event(.leftMouseUp, x: 664))
        XCTAssertEqual(w.playhead, score.lengthTicks * 3 / 4)
        scrubber.mouseDown(with: try event(.leftMouseDown, x: 450))
        scrubber.mouseDragged(with: try event(.leftMouseDragged, x: -10))
        scrubber.mouseUp(with: try event(.leftMouseUp, x: -10))
        XCTAssertEqual(w.playhead, 0)
        XCTAssertEqual(w.selectedSpot, spot)
        XCTAssertEqual(w.score, score)
        w.removeSpot(spot.id)
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        let empty = try XCTUnwrap(target(236, y: 150) as? SpottingScrubber)
        empty.mouseDown(with: try event(.leftMouseDown, x: 236, y: 150))
        empty.mouseUp(with: try event(.leftMouseUp, x: 236, y: 150))
        XCTAssertEqual(w.playhead, spot.tick)
    }

    func testLaneProjectionTracksStaffAndScrolledRollAndGroupsCrowdedSpots() {
        let first = Spot(name: "A", tick: 480)
        let second = Spot(name: "B", tick: 485)
        let third = Spot(name: "C", tick: 1440)
        let score = Score(tracks: [Track()], spots: [first, second, third])
        let roll = SpottingGeometry()
        roll.update(keyWidth: 60, scale: 0.2, offset: 90)
        XCTAssertEqual(roll.x(480), 66)
        XCTAssertEqual(roll.tick(66), 480)
        let pins = roll.pins(score.spots, in: score, width: 440, selected: second.id)
        XCTAssertEqual(pins.map(\.id), [second.id, third.id])
        XCTAssertEqual(pins[0].group, [first, second])
        XCTAssertEqual(pins[0].x, roll.x(second.tick))
        let staff = SpottingGeometry()
        let grid = EngravingLayout(score: score, zoom: 1.5).geometry
        staff.update(staff: grid, offset: 32)
        for spot in score.spots {
            XCTAssertEqual(staff.x(spot.tick), grid.x(spot.tick) - 32)
            XCTAssertEqual(staff.tick(staff.x(spot.tick)), spot.tick)
        }
    }

    @MainActor
    func testOverlappingPointsAndRangesStaySelectableInACompactLane() async throws {
        let starts = [0, 210, 320, 435, 540, 880, 1200, 1890, 1890, 1891]
        var score = Score.demo()
        score.spots = starts.enumerated().map { index, start in
            Spot(name: "Entry \(index + 1)", tick: start)
        }
        score.spots[0].endTick = 400
        score.spots[1].endTick = 1800
        score.spots[3].name = "The door opens"
        score.spots[3].text = "Begin with the oboe. Wait for the door to open before the flute enters."
        score.spots[3].endTick = 1920
        score.spots[3].motifID = score.motifs.first?.id
        score.reconcileComposition()
        try score.validate()
        let roll = SpottingGeometry()
        roll.update(keyWidth: 60, scale: 0.2, offset: 40)
        let selected = score.spots[3]
        let pins = roll.pins(score.spots, in: score, width: 400, selected: selected.id)
        XCTAssertEqual(pins.flatMap(\.group), Array(score.spots.dropFirst()))
        XCTAssertEqual(pins.first?.id, selected.id)
        XCTAssertEqual(pins.first?.x, roll.x(selected.tick))
        XCTAssertEqual(roll.span(score.spots[0], in: score, width: 400), 60..<100)
        XCTAssertEqual(roll.span(selected, in: score, width: 400), 107..<400)
        for (earlier, later) in zip(pins, pins.dropFirst()) {
            XCTAssertLessThan(earlier.x + earlier.width, later.x)
        }
        let w = Workspace(score: score)
        w.showTimeline = true
        w.openSpot(selected.id)
        let window = studio(w)
        defer { window.close() }
        let view = try XCTUnwrap(window.contentView)
        for panel in [EditorPanel.score, .pianoRoll, .spotting] {
            w.panel = panel
            await Task.yield()
            view.layoutSubtreeIfNeeded()
            await Task.yield()
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(w.selectedSpot, selected)
            try snapshot(view, "DenseSpots-\(panel.rawValue)")
        }
    }

    @MainActor
    func testRevealingLastSpotInALongSheetKeepsDirectionVisibleAtMinimumWidth() async throws {
        var score = Score.demo()
        score.spots = (1...85).map { Spot(name: "Cue \($0)", tick: $0 * 180) }
        let title = String(repeating: "Long phrase ", count: 22)
        score.motifs[0].name = title
        score.spots[84].name = title
        score.spots[84].text = "Change harmony before the cut."
        score.spots[84].motifID = score.motifs[0].id
        score.reconcileComposition()
        try score.validate()
        let w = Workspace(score: score)
        w.panel = .spotting
        let window = studio(w)
        defer { window.close() }
        let view = try XCTUnwrap(window.contentView)
        await Task.yield()
        view.layoutSubtreeIfNeeded()
        let last = try XCTUnwrap(score.spots.last)
        w.openSpot(last.id)
        let deadline = ContinuousClock.now + .seconds(2)
        repeat {
            try await Task.sleep(for: .milliseconds(5))
            view.layoutSubtreeIfNeeded()
            if let editor = prose(last.id, in: view), editor.visibleRect.height > 28 { break }
        } while ContinuousClock.now < deadline
        let editor = try XCTUnwrap(prose(last.id, in: view))
        let visible = editor.convert(editor.visibleRect, to: view)
        XCTAssertGreaterThan(visible.width, 200)
        XCTAssertGreaterThan(visible.height, 28)
        XCTAssertTrue(view.bounds.contains(visible))
        XCTAssertEqual(editor.string, last.text)
        XCTAssertEqual(w.selectedSpot, last)
        XCTAssertEqual(w.playhead, last.tick)
        try snapshot(view, "Spotting-LastRow")
    }
}
