import AppKit
import Combine
import Interchange
import ScoreCore
import SwiftUI
import XCTest
@testable import Cantovellum
@testable import Orchestra

final class CompositionWorkflowTests: XCTestCase {
    private func project() -> Score {
        let part = Track(id: "viola", name: "Viola", program: 41, clef: .alto,
                         notes: [Note(id: "entrance", pitch: 69, start: 960, duration: 480)])
        let idea = Motif(id: "home", name: "Home", notes: [
            Note(id: "melody", pitch: 69, duration: 480), Note(id: "bass", pitch: 46, duration: 480)
        ], text: "Leave the A unresolved.", length: 1920, bassNoteIDs: ["bass"])
        let spot = Spot(id: "door", name: "Recognition", text: "Start the swell here.", tick: 960,
                        seconds: 1, motifID: idea.id)
        let passage = Passage(motifID: idea.id, spotID: spot.id, trackID: part.id, noteIDs: ["entrance"])
        return Score(tempo: 120, bars: 4, tracks: [part], markers: [Marker(tick: 960, name: "A")],
                     motifs: [idea], brief: "Mara arrives home.", spots: [spot], passages: [passage])
    }

    private func temporary(_ suffix: String) -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(suffix)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        return file
    }

    @MainActor
    private func studio(_ w: Workspace) -> EditorWindow {
        _ = NSApplication.shared
        let window = EditorWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 580),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.workspace = w
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: StudioView().environmentObject(w))
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    @MainActor
    private func view<T: NSView>(_ type: T.Type, in parent: NSView, label: String? = nil, id: String? = nil) -> T? {
        if let candidate = parent as? T, label == nil || candidate.accessibilityLabel() == label,
           id == nil || candidate.accessibilityIdentifier() == id {
            return candidate
        }
        for child in parent.subviews {
            if let match = view(type, in: child, label: label, id: id) { return match }
        }
        return nil
    }

    @MainActor
    private func key(_ value: String, _ code: UInt16, in window: EditorWindow) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: value,
            charactersIgnoringModifiers: value, isARepeat: false, keyCode: code))
        window.sendEvent(event)
    }

    @MainActor
    private func snapshot(_ host: NSView, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["CANTOVELLUM_PREVIEW_DIR"] else { return }
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(name + ".png"), options: .atomic)
    }

    @MainActor
    func testProseEditingInStudioPreservesMusicAndSavesAllThreeEditors() async throws {
        let file = temporary("canto")
        let original = project()
        let w = Workspace(score: original)
        w.selectNote("entrance", trackID: "viola")
        w.openSpot("door")
        let window = studio(w)
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        func replace(_ label: String, with value: String) async throws {
            await Task.yield()
            host.layoutSubtreeIfNeeded()
            let field = try XCTUnwrap(view(NSTextView.self, in: host, label: label), label)
            XCTAssertTrue(window.makeFirstResponder(field))
            XCTAssertTrue(window.isEditingText)
            field.insertText(value, replacementRange: NSRange(location: 0, length: field.string.utf16.count))
            XCTAssertTrue(window.activeProse === field)
            XCTAssertFalse(window.defersReload)
            let selection = field.selectedRange()
            window.commitScoreText(preservingProse: true)
            try w.persist(to: file)
            await Task.yield()
            host.layoutSubtreeIfNeeded()
            XCTAssertTrue(window.firstResponder === field)
            XCTAssertEqual(field.selectedRange(), selection)
            XCTAssertEqual(try ScoreStore.load(file), w.score)
            try key("c", 8, in: window)
            XCTAssertTrue(window.makeFirstResponder(nil))
            await Task.yield()
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(field.string, value + "c")
            XCTAssertFalse(w.score.loopEnabled)
        }
        try await replace("Spot text", with: "Wait for the breath.\nBring in the musi")
        XCTAssertEqual(w.selectedSpot?.text, "Wait for the breath.\nBring in the music")
        w.openSketch("home")
        try await replace("Sketch text", with: "A over B♭. Keep the climax harmoni")
        XCTAssertEqual(w.selectedSketch?.text, "A over B♭. Keep the climax harmonic")
        w.panel = .brief
        try await replace("Scoring brief", with: "Withhold the toni")
        XCTAssertEqual(w.score.brief, "Withhold the tonic")
        XCTAssertEqual(w.score.tracks, original.tracks)
        XCTAssertEqual(w.score.motifs.first?.notes, original.motifs.first?.notes)
        XCTAssertEqual(w.score.passages, original.passages)
        try w.persist(to: file)
        XCTAssertEqual(try ScoreStore.load(file), w.score)
    }

    @MainActor
    func testSavingSpotCommitsMarkedTextAndKeepsFocus() async throws {
        let file = temporary("canto")
        let w = Workspace(score: project())
        w.openSpot("door")
        let window = studio(w)
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        let editor = try XCTUnwrap(view(NSTextView.self, in: host, id: "spot-text-door"))
        XCTAssertTrue(window.makeFirstResponder(editor))
        let phrase = "少しずつ強く"
        editor.setMarkedText(phrase, selectedRange: NSRange(location: phrase.utf16.count, length: 0),
                             replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        XCTAssertTrue(window.defersReload)
        window.commitScoreText(preservingProse: true)
        try w.persist(to: file)
        XCTAssertFalse(window.defersReload)
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(try ScoreStore.load(file).spots.first?.text, phrase)
    }

    @MainActor
    func testSketchEntryAndDuplicationUseOnlyThePianoStaves() async throws {
        let original = project()
        let w = Workspace(score: original)
        w.selectNote("entrance", trackID: "viola")
        w.seek(to: 960)
        w.openSketch("home")
        let window = studio(w)
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        let originalPiano = try XCTUnwrap(view(StaffCanvas.self, in: host)?.workspace)
        XCTAssertTrue(originalPiano === w.pianoEditor)
        w.duplicateSketch()
        let piano = try XCTUnwrap(w.pianoEditor)
        defer { piano.conductor.stop() }
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        let canvas = try XCTUnwrap(view(StaffCanvas.self, in: host))
        XCTAssertFalse(canvas.workspace === originalPiano)
        XCTAssertTrue(canvas.workspace === piano)
        XCTAssertEqual(canvas.staff.rows.count, 2)
        XCTAssertTrue(window.makeFirstResponder(canvas))
        let bass = try XCTUnwrap(piano.score.tracks.first(where: { $0.clef == .bass }))
        piano.selectTrack(bass.id)
        piano.placeCaret(at: 480)
        try key("n", 45, in: window)
        try key("3", 20, in: window)
        try key("a", 0, in: window)
        await Task.yield()
        let copy = try XCTUnwrap(w.selectedSketch)
        XCTAssertNotEqual(copy.id, "home")
        let added = try XCTUnwrap(copy.notes.first(where: { $0.start == 480 }))
        XCTAssertTrue(copy.bassNoteIDs.contains(added.id))
        XCTAssertEqual(added.duration, 480)
        XCTAssertEqual(w.score.motifs.first(where: { $0.id == "home" }), original.motifs.first)
        XCTAssertEqual(w.score.tracks, original.tracks)
        XCTAssertEqual(w.score.passages, original.passages)
        XCTAssertEqual(w.playhead, 960)
        w.panel = .brief
        await Task.yield()
        let before = w.score
        try key("\u{7f}", 51, in: window)
        XCTAssertEqual(w.score, before)
    }

    @MainActor
    func testAgentReferenceTracksVisibleEditorAndOnlySavedChanges() async throws {
        let w = Workspace(score: project())
        let file = temporary("canto")
        func reference(selection: Bool = false) throws -> [String: Any] {
            let payload = try XCTUnwrap(w.referenceText(selection: selection)?.split(separator: "\n").last)
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])
            XCTAssertEqual(fields["file"] as? String, file.lastPathComponent)
            XCTAssertEqual(fields["projectId"] as? String, w.score.id)
            XCTAssertEqual(fields["revision"] as? Int, w.score.revision)
            return fields
        }
        w.selectNote("entrance", trackID: "viola")
        w.openSpot("door")
        XCTAssertNil(w.referenceText())
        try w.persist(to: file)
        let spot = try reference()
        XCTAssertEqual(spot["spot"] as? String, "door")
        XCTAssertNil(spot["noteIDs"])
        let passage = try reference(selection: true)
        XCTAssertEqual(passage["track"] as? String, "viola")
        XCTAssertEqual(passage["noteIDs"] as? [String], ["entrance"])
        w.panel = .score
        let score = try reference()
        XCTAssertNil(score["spot"])
        XCTAssertEqual(score["noteIDs"] as? [String], ["entrance"])
        w.openSketch("home")
        let piano = try XCTUnwrap(w.pianoEditor)
        let bass = try XCTUnwrap(piano.score.tracks.first { $0.clef == .bass })
        piano.selectNote("bass", trackID: bass.id)
        let sketch = try reference()
        XCTAssertEqual(sketch["motif"] as? String, "home")
        XCTAssertEqual(sketch["noteIDs"] as? [String], ["bass"])
        w.panel = .brief
        w.editText("Edit brief", key: "brief") { $0.brief = "Try a solo voice." }
        XCTAssertNil(w.referenceText())
        try w.persist(to: file)
        let brief = try reference()
        XCTAssertEqual(brief["field"] as? String, "brief")
        XCTAssertEqual(brief["revision"] as? Int, 2)
        XCTAssertNil(brief["spot"])
        XCTAssertNil(brief["motif"])
    }

    @MainActor
    func testAgentRevisionRefreshesOpenSketchAndProtectsUnsavedSpotText() async throws {
        let file = temporary("canto")
        let w = Workspace(score: project())
        try w.persist(to: file)
        w.openSketch("home")
        let window = studio(w)
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        var agent = w.score
        agent.brief = "Stay below the dialogue."
        agent.motifs[0].text = "Leave room for the dialogue."
        agent.motifs[0].notes[0].pitch = 72
        agent.spots[0].text = "Move to the second cut."
        agent.tracks[0].notes[0].start = 1440
        agent = try ScoreStore.save(agent, to: file, expectedRevision: 1)
        w.checkForChanges()
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        let sketch = try XCTUnwrap(view(NSTextView.self, in: host, label: "Sketch text"))
        XCTAssertEqual(sketch.string, agent.motifs[0].text)
        XCTAssertEqual(w.pianoEditor?.score.tracks.first?.notes.first?.pitch, 72)
        XCTAssertFalse(w.isDirty)
        let review = try XCTUnwrap(w.visibleReview)
        XCTAssertEqual(review.changedSpotIDs, ["door"])
        XCTAssertEqual(review.changedSketchIDs, ["home"])
        XCTAssertTrue(review.briefChanged)
        XCTAssertEqual(review.changedTicks, 960..<1920)
        try snapshot(host, name: "Sketchbook-Revision")
        w.undo()
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(w.isDirty)
        XCTAssertEqual(w.visibleReview, review)
        XCTAssertEqual(sketch.string, review.previous.motifs[0].text)
        XCTAssertEqual(w.pianoEditor?.score.tracks.first?.notes.first?.pitch, 69)
        XCTAssertEqual(try ScoreStore.load(file), agent)
        w.redo()
        XCTAssertFalse(w.isDirty)
        XCTAssertEqual(w.visibleReview, review)
        XCTAssertEqual(w.score, agent)
        w.showTimeline = true
        w.openSpot("door")
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(w.panel, .spotting)
        let spot = try XCTUnwrap(view(NSTextView.self, in: host, id: "spot-text-door"))
        XCTAssertEqual(spot.string, agent.spots[0].text)
        XCTAssertGreaterThan(spot.visibleRect.height, 28)
        try snapshot(host, name: "Spotting-Revision")
        XCTAssertTrue(window.makeFirstResponder(spot))
        spot.insertText("Hold.", replacementRange: NSRange(location: 0, length: spot.string.utf16.count))
        XCTAssertTrue(w.isDirty)
        XCTAssertNil(w.visibleReview)
        agent.spots[0].text = "Agent changed the cue."
        agent = try ScoreStore.save(agent, to: file, expectedRevision: 2)
        w.checkForChanges()
        XCTAssertEqual(w.diskWarning, .changed)
        XCTAssertEqual(w.selectedSpot?.text, "Hold.")
        XCTAssertEqual(spot.string, "Hold.")
        XCTAssertThrowsError(try w.persist(to: file))
        XCTAssertEqual(try ScoreStore.load(file), agent)
    }

    @MainActor
    func testTimedPreviewReturnsToCueAndPassageWithoutCommittingPianoNotes() async throws {
        var original = project()
        original.loopEnabled = true
        original.tracks[0].mute = true
        let conductor = Conductor(beforePreparing: { _ in }, output: {})
        defer { conductor.reset() }
        let w = Workspace(score: original, conductor: conductor)
        w.openSpot("door")
        w.openSketch("home")
        let spot = try XCTUnwrap(w.selectedSpot)
        let preview = try w.sketchPreview(at: spot)
        let render = try await RenderSession(preview, start: 0, cycling: false, rack: UnitRack(),
                                             offline: true, end: 2400)
        XCTAssertEqual(render.first.range, 0..<2400)
        let buffer = try RenderSession.buffer()
        var peak: Float = 0
        while try render.next(buffer) { peak = max(peak, render.blockPeak) }
        XCTAssertGreaterThan(peak, 0)
        w.trySketch(at: spot)
        XCTAssertTrue(w.isPreviewing)
        XCTAssertTrue(w.transport === w)
        w.transport.togglePlayback()
        XCTAssertFalse(w.isPreviewing)
        XCTAssertTrue(w.transport === w.pianoEditor)
        var positions: [Int] = []
        let observation = conductor.$tick.sink { positions.append($0) }
        defer { observation.cancel() }
        w.listen(to: preview, from: -240, to: 2400)
        let deadline = ContinuousClock.now + .seconds(5)
        while w.isPreviewing, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(w.isPreviewing)
        XCTAssertEqual(Array(positions.suffix(3)), [0, 2400, 960])
        XCTAssertNil(conductor.errorMessage)
        XCTAssertEqual(w.playhead, 960)
        w.openPassage(try XCTUnwrap(original.passages.first))
        XCTAssertEqual(w.panel, .score)
        XCTAssertEqual(w.selectedNoteIDs, ["entrance"])
        XCTAssertEqual(w.selectedSpot, spot)
        XCTAssertEqual(w.score, original)
        XCTAssertFalse(w.isDirty)
    }

    @MainActor
    func testPianoControlsFitWhenWindowCrossesPickerAndNotationBreakpoints() async throws {
        _ = NSApplication.shared
        let w = Workspace(score: project())
        w.openSketch("home")
        let piano = try XCTUnwrap(w.pianoEditor)
        piano.placeCaret(at: 480)
        for width: CGFloat in [900, 980, 1090, 1299, 1300, 1400, 1419, 1420, 1440, 1510, 1560, 1610, 1640] {
            let bar = NSHostingView(rootView: EditorBar(width: width).environmentObject(w))
            XCTAssertLessThanOrEqual(bar.fittingSize.width, width)
        }
    }

    @MainActor
    func testSpottingAndSketchbookAtMinimumWindowSizeWithArrangement() async throws {
        let w = Workspace()
        w.showTimeline = true
        let window = studio(w)
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        w.openSpot("wingbeats")
        for panel in [EditorPanel.score, .pianoRoll, .spotting, .sketchbook, .brief] {
            if panel == .sketchbook { w.openSketch("flight") } else { w.panel = panel }
            await Task.yield()
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.bounds.size, NSSize(width: 900, height: 580))
            XCTAssertEqual(w.showsSpotMarkers, panel == .score || panel == .pianoRoll)
            var visible = NSRect.zero
            if panel == .score || panel == .pianoRoll {
                XCTAssertNil(view(NSTextView.self, in: host, label: "Spot text"))
                XCTAssertNil(view(NSTextField.self, in: host, label: "Part name"))
            } else {
                let label = panel == .brief ? "Scoring brief" : panel == .sketchbook ? "Sketch text" : "Spot text"
                let id = panel == .spotting ? "spot-text-wingbeats" : nil
                let editor = try XCTUnwrap(view(NSTextView.self, in: host, label: label, id: id), panel.rawValue)
                visible = editor.convert(editor.visibleRect, to: host)
                XCTAssertGreaterThan(visible.width, panel == .spotting ? 200 : 120, panel.rawValue)
                XCTAssertGreaterThan(visible.height, 28, panel.rawValue)
                XCTAssertTrue(host.bounds.contains(visible), panel.rawValue)
            }
            if panel == .spotting {
                XCTAssertNil(view(StaffCanvas.self, in: host))
                XCTAssertNil(view(NSTextField.self, in: host, label: "Part name"))
            }
            if panel == .score || panel == .sketchbook {
                let canvas = try XCTUnwrap(view(StaffCanvas.self, in: host))
                let notation = canvas.convert(canvas.visibleRect, to: host)
                XCTAssertTrue(host.bounds.contains(notation))
                XCTAssertFalse(notation.intersects(visible))
                XCTAssertGreaterThan(notation.width, 300)
                XCTAssertGreaterThan(notation.height, 100)
            }
            try snapshot(host, name: panel.rawValue + "-Arrangement")
        }
        w.showTimeline = false
        w.openSpot("lift")
        window.setContentSize(NSSize(width: 1440, height: 900))
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        let spot = try XCTUnwrap(view(NSTextView.self, in: host, id: "spot-text-lift"))
        XCTAssertEqual(spot.string, w.selectedSpot?.text)
        try snapshot(host, name: "Spotting-Selected")
        w.seek(to: w.score.ticksPerBar * 7)
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(w.selectedSpot?.id, "lift")
        try snapshot(host, name: "Spotting-Between")
    }

    func testPrivateIntentAndUnplacedPianoNotesAreExcludedFromInterchange() throws {
        let full = project()
        var publicScore = full
        publicScore.brief = ""
        publicScore.spots = []
        publicScore.passages = []
        publicScore.motifs = []
        for format in ["mid", "musicxml"] {
            let file = temporary(format)
            try InterchangeIO.write(publicScore, to: file)
            let expected = try Data(contentsOf: file)
            try InterchangeIO.write(full, to: file)
            XCTAssertEqual(try Data(contentsOf: file), expected)
            XCTAssertEqual(try InterchangeIO.read(file).markers, full.markers)
        }
    }
}
