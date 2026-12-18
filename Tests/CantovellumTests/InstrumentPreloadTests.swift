import AppKit
import Combine
import ScoreCore
import XCTest
@testable import Cantovellum
@testable import Orchestra

@MainActor
private final class LoadingProbe {
    private(set) var loads: [String] = []
    private(set) var cancellations: [String] = []
    private(set) var starts = 0
    private var pending: [CheckedContinuation<Void, Error>] = []
    lazy var conductor = Conductor(beforePreparing: { [weak self] track in
        try await self?.pause(track)
    }, output: { [weak self] in
        await self?.start()
        try await Task.sleep(for: .seconds(30))
    })

    private func pause(_ track: Track) async throws {
        try Task.checkCancellation()
        defer { if Task.isCancelled { cancellations.append(track.name) } }
        try await withCheckedThrowingContinuation { continuation in
            loads.append(track.name)
            pending.append(continuation)
        }
    }

    private func start() { starts += 1 }

    func finish(_ failure: Error? = nil) throws {
        let next = try XCTUnwrap(pending.first)
        pending.removeFirst()
        if let failure { next.resume(throwing: failure) }
        else { next.resume() }
    }

    func close() {
        conductor.reset()
        for load in pending { load.resume(throwing: CancellationError()) }
        pending.removeAll()
    }

    func wait(file: StaticString = #filePath, line: UInt = #line, until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Timed out after loading \(loads) and starting \(starts) times", file: file, line: line)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func workspace() -> Workspace {
        Workspace(score: Score(), sounds: SoundStore { SoundLibrary() }, conductor: conductor)
    }
}

final class InstrumentPreloadTests: XCTestCase {
    private let flute = Track(name: "Flute", program: 73, notes: [Note(pitch: 72)])
    private let cello = Track(name: "Cello", program: 42, clef: .bass, notes: [Note(pitch: 48)])
    private let patch = Plugin(subtype: "Test", manufacturer: "Fake", name: "Library", state: Data([1, 2]))

    @MainActor
    func testMappingEditsPreloadOnlyMatchingLibraryState() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        var library = SoundLibrary(url: url)
        let saved = try library.save(SoundPreset(name: "Flute", program: 73, instrument: patch))
        var local = flute
        try local.applySound(saved)
        local.instrument?.name = "Score label"
        var unknown = patch
        unknown.state = Data([2, 3])
        let insert = Plugin(type: "aufx", subtype: "Test", manufacturer: "Fake", name: "Filter")
        let probe = LoadingProbe()
        defer { probe.close() }
        let w = Workspace(score: Score(), sounds: SoundStore { try SoundLibrary.load(from: url) }, conductor: probe.conductor)
        w.reviewPlugins = { _ in XCTFail("Opening or remapping should be silent"); return false }
        let external = Track(name: "External", instrument: unknown, effects: [insert])
        XCTAssertTrue(w.replace(with: Score(tracks: [external, local])))
        let known = try XCTUnwrap(local.instrument)
        XCTAssertTrue(w.canPreload(known))
        XCTAssertFalse(w.canPreload(unknown))
        XCTAssertFalse(w.canPreload(insert))
        try await probe.wait { !probe.loads.isEmpty }
        XCTAssertEqual(probe.loads, ["Flute"])
        var edited = local.currentSound
        edited.setMapping(.init(written: .accent, technique: "Accented"))
        try local.applySound(edited)
        w.editTrack(local.id, "Edit Mapping") { $0 = local }
        XCTAssertEqual(w.score.tracks[1].currentSound, edited)
        XCTAssertEqual(w.score.tracks[1].instrument, known)
        XCTAssertTrue(w.canPreload(known))
        XCTAssertFalse(w.canPreload(unknown))
        XCTAssertFalse(w.canPreload(insert))
    }

    @MainActor
    func testPlayKeepsOnlyEnabledPresetsEligibleUntilReopen() async throws {
        let probe = LoadingProbe()
        defer { probe.close() }
        let w = probe.workspace()
        var disabled = patch
        disabled.state = Data([3, 4])
        disabled.bypass = true
        let score = Score(tracks: [Track(instrument: patch), Track(instrument: disabled)])
        XCTAssertTrue(w.replace(with: score))
        XCTAssertFalse(w.canPreload(patch))
        w.togglePlayback()
        w.cancelLoading()
        w.editTrack(score.tracks[1].id, "Enable") { $0.instrument?.bypass = false }
        XCTAssertTrue(w.canPreload(patch))
        XCTAssertFalse(w.canPreload(try XCTUnwrap(w.score.tracks[1].instrument)))
        XCTAssertTrue(w.replace(with: score))
        XCTAssertFalse(w.canPreload(patch))
    }

    @MainActor
    func testExplicitPatchEditPreloadsNewStateButUndoDefersImportedState() async throws {
        let probe = LoadingProbe()
        defer { probe.close() }
        let w = probe.workspace()
        let imported = Track(instrument: patch)
        XCTAssertTrue(w.replace(with: Score(tracks: [imported])))
        XCTAssertFalse(w.canPreload(patch))
        w.editTrack(imported.id, "Change Patch") { $0.instrument?.state = Data([3, 4]) }
        let edited = try XCTUnwrap(w.selectedTrack?.instrument)
        XCTAssertNotEqual(edited, patch)
        XCTAssertTrue(w.canPreload(edited))
        w.undo()
        XCTAssertEqual(w.selectedTrack?.instrument, patch)
        XCTAssertFalse(w.canPreload(patch))
        w.redo()
        XCTAssertEqual(w.selectedTrack?.instrument, edited)
        XCTAssertTrue(w.canPreload(edited))
    }

    @MainActor
    func testEnablingBypassedImportedPluginDoesNotAuthorizeBackgroundLoad() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        var library = SoundLibrary(url: url)
        var disabled = patch
        disabled.bypass = true
        try library.save(SoundPreset(name: "Disabled", program: 0, instrument: disabled))
        var unknown = disabled
        unknown.state = Data([2, 3])
        let probe = LoadingProbe()
        defer { probe.close() }
        let w = Workspace(score: Score(), sounds: SoundStore { try SoundLibrary.load(from: url) }, conductor: probe.conductor)
        let imported = Score(tracks: [Track(instrument: disabled), Track(instrument: unknown)])
        XCTAssertTrue(w.replace(with: imported))
        for track in imported.tracks {
            w.editTrack(track.id, "Enable") { $0.instrument?.bypass = false }
        }
        for track in w.score.tracks {
            let enabled = try XCTUnwrap(track.instrument)
            XCTAssertFalse(enabled.bypass)
            XCTAssertFalse(w.canPreload(enabled))
        }
    }

    @MainActor
    func testApprovingReloadOnlyPreparesReviewedStateAndUndoDefersOriginal() async throws {
        let probe = LoadingProbe()
        defer { probe.close() }
        let w = probe.workspace()
        var alternate = patch
        alternate.state = Data([2, 3])
        var score = Score(tracks: [Track(name: "Solo", instrument: patch), Track(instrument: alternate)])
        XCTAssertTrue(w.replace(with: score))
        XCTAssertFalse(w.canPreload(patch))
        XCTAssertFalse(w.canPreload(alternate))
        score.tracks.removeLast()
        score.tracks[0].instrument = alternate
        score.revision += 1
        var reviewed: [Plugin] = []
        w.reviewPlugins = { review in
            reviewed = review.assignments.map(\.plugin)
            return true
        }
        XCTAssertTrue(w.replace(with: score, action: .review))
        XCTAssertEqual(reviewed, [alternate])
        XCTAssertTrue(w.canPreload(alternate))
        try await probe.wait { !probe.loads.isEmpty }
        XCTAssertEqual(probe.loads, ["Solo"])
        w.undo()
        XCTAssertEqual(w.selectedTrack?.instrument, patch)
        XCTAssertFalse(w.canPreload(patch))
    }

    @MainActor
    func testOpeningScorePreparesSilentlyAndPlayWaitsForRemainingParts() async throws {
        let probe = LoadingProbe()
        defer { probe.close() }
        let w = probe.workspace()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".canto")
        defer { try? FileManager.default.removeItem(at: file) }
        let saved = try ScoreStore.save(Score(tracks: [flute, cello]), to: file, expectedRevision: nil)
        XCTAssertTrue(try w.readProject(file, for: .open))
        try await probe.wait { probe.loads == ["Flute"] }
        XCTAssertNil(w.loadingProgress)
        XCTAssertFalse(w.isLoading)
        XCTAssertFalse(w.isPlaying)
        XCTAssertFalse(w.isDirty)
        w.seek(to: 240)
        try probe.finish()
        try await probe.wait { probe.loads == ["Flute", "Cello"] }
        XCTAssertNil(w.loadingProgress)
        XCTAssertEqual(probe.starts, 0)
        w.togglePlayback()
        try await probe.wait { w.loadingProgress != nil }
        XCTAssertEqual(w.loadingProgress, InstrumentLoadingProgress(completed: 1, total: 2, name: "Cello"))
        XCTAssertFalse(w.isPlaying)
        try probe.finish()
        try await probe.wait { probe.starts == 1 && w.isPlaying }
        XCTAssertFalse(w.isLoading)
        XCTAssertNil(w.loadingProgress)
        XCTAssertEqual(w.playhead, 240)
        XCTAssertEqual(probe.loads, ["Flute", "Cello"])
        XCTAssertEqual(w.score, saved)
    }

    @MainActor
    func testEscapeCancelsPendingPlayAndWarmPlayNeverPresentsProgress() async throws {
        _ = NSApplication.shared
        let probe = LoadingProbe()
        let w = probe.workspace()
        let window = EditorWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.workspace = w
        defer { probe.close(); window.close() }
        XCTAssertTrue(w.replace(with: Score(tracks: [flute])))
        try await probe.wait { probe.loads == ["Flute"] }
        w.seek(to: 480)
        w.togglePlayback()
        try await probe.wait { w.loadingProgress != nil }
        XCTAssertEqual(w.loadingProgress, InstrumentLoadingProgress(completed: 0, total: 1, name: "Flute"))
        let root = ApplicationController(workspace: w).makeMenu().root
        let item = try XCTUnwrap(root.item(withTitle: "Transport")?.submenu?.item(withTitle: "Cycle") as? ActionItem)
        XCTAssertFalse(item.validateMenuItem(item))
        item.invoke(nil)
        XCTAssertFalse(w.score.loopEnabled)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        window.sendEvent(escape)
        XCTAssertTrue(item.validateMenuItem(item))
        XCTAssertEqual(w.playhead, 480)
        XCTAssertNil(w.loadingProgress)
        XCTAssertFalse(w.isLoading)
        try probe.finish()
        try await probe.wait { w.conductor.prepared }
        XCTAssertEqual(probe.starts, 0)
        XCTAssertFalse(w.isPlaying)
        let monitor = w.$loadingProgress.compactMap { $0 }.sink { _ in XCTFail("Warm playback showed progress") }
        defer { monitor.cancel() }
        w.togglePlayback()
        try await probe.wait { probe.starts == 1 && w.isPlaying }
        XCTAssertEqual(probe.loads, ["Flute"])
    }

    @MainActor
    func testCancellingBeforePlaybackKeepsCursorAndReissuingPlayUsesCycleStartOnce() async throws {
        let probe = LoadingProbe()
        defer { probe.close() }
        let w = probe.workspace()
        let score = Score(tracks: [flute], loopStart: 480, loopEnd: 1440, loopEnabled: true)
        XCTAssertTrue(w.replace(with: score))
        try await probe.wait { probe.loads == ["Flute"] }
        for cursor in [score.lengthTicks, 240, 1680] {
            w.seek(to: cursor)
            w.togglePlayback()
            try await probe.wait { w.loadingProgress != nil }
            w.cancelLoading()
            XCTAssertEqual(w.playhead, cursor)
            XCTAssertFalse(w.isLoading)
            XCTAssertEqual(probe.starts, 0)
        }
        w.togglePlayback()
        try await probe.wait { w.loadingProgress != nil }
        try probe.finish()
        try await probe.wait { probe.starts == 1 && w.isPlaying }
        XCTAssertEqual(w.playhead, score.loopStart)
        XCTAssertEqual(probe.loads, ["Flute"])
    }

    @MainActor
    func testSwitchingScoresIgnoresOldCompletionAndDoesNotStartPlayback() async throws {
        let probe = LoadingProbe()
        defer { probe.close() }
        let w = probe.workspace()
        XCTAssertTrue(w.replace(with: Score(tracks: [flute])))
        try await probe.wait { probe.loads == ["Flute"] }
        w.togglePlayback()
        try await probe.wait { w.loadingProgress != nil }
        let replacement = Score(tracks: [cello])
        XCTAssertTrue(w.replace(with: replacement))
        XCTAssertNil(w.loadingProgress)
        XCTAssertFalse(w.isLoading)
        try probe.finish()
        try await probe.wait { probe.loads == ["Flute", "Cello"] }
        try probe.finish()
        try await probe.wait { w.conductor.prepared }
        XCTAssertEqual(w.score, replacement)
        XCTAssertEqual(probe.cancellations, ["Flute"])
        XCTAssertEqual(probe.starts, 0)
        XCTAssertNil(w.loadingProgress)
        XCTAssertFalse(w.isPlaying)
    }

    @MainActor
    func testTerminationCancelsPreparationAndPendingPlay() async throws {
        _ = NSApplication.shared
        let probe = LoadingProbe()
        defer { probe.close() }
        let w = probe.workspace()
        let app = ApplicationController(workspace: w)
        XCTAssertTrue(w.replace(with: Score(tracks: [flute, cello])))
        try await probe.wait { probe.loads == ["Flute"] }
        w.togglePlayback()
        try await probe.wait { w.loadingProgress != nil }
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        XCTAssertFalse(w.isLoading)
        XCTAssertNil(w.loadingProgress)
        try probe.finish()
        try await probe.wait { probe.cancellations == ["Flute"] }
        XCTAssertEqual(probe.loads, ["Flute"])
        XCTAssertFalse(w.conductor.prepared)
        XCTAssertEqual(probe.starts, 0)
    }

    @MainActor
    func testEditingNotesAndVolumeReusesPartsAndChangingProgramPreparesOnlyThatPart() async throws {
        let probe = LoadingProbe()
        defer { probe.close() }
        let w = probe.workspace()
        XCTAssertTrue(w.replace(with: Score(tracks: [flute, cello])))
        try await probe.wait { probe.loads == ["Flute"] }
        try probe.finish()
        try await probe.wait { probe.loads == ["Flute", "Cello"] }
        try probe.finish()
        try await probe.wait { w.conductor.prepared }
        w.editTrack(flute.id, "Edit Flute") {
            $0.notes[0].pitch = 74
            $0.volume = 0.6
        }
        try await probe.wait { w.conductor.prepared }
        w.editTrack(cello.id, "Change Sound") { $0.program = 43 }
        try await probe.wait { probe.loads.count == 3 }
        XCTAssertEqual(probe.loads, ["Flute", "Cello", "Cello"])
        XCTAssertNil(w.loadingProgress)
        try probe.finish()
        try await probe.wait { w.conductor.prepared }
        XCTAssertEqual(probe.starts, 0)
    }

    @MainActor
    func testPlayDuringPartialPreparationDoesNotCountDeferredPartsAsReady() async throws {
        let probe = LoadingProbe()
        defer { probe.close() }
        let player = probe.conductor
        let score = Score(tracks: [Track(name: "Deferred", instrument: patch), flute])
        player.preload(score, allowing: { _ in false })
        try await probe.wait { probe.loads == ["Flute"] }
        player.play(score)
        XCTAssertEqual(player.loadingProgress, InstrumentLoadingProgress(completed: 0, total: 2, name: "Flute"))
        try probe.finish()
        try await probe.wait { probe.loads == ["Flute", "Deferred"] }
        XCTAssertEqual(player.loadingProgress, InstrumentLoadingProgress(completed: 1, total: 2, name: "Deferred"))
    }

    @MainActor
    func testEditingAnotherPartDuringPreparationKeepsCurrentLoadAndUsesLastEdit() async throws {
        let probe = LoadingProbe()
        defer { probe.close() }
        let w = probe.workspace()
        XCTAssertTrue(w.replace(with: Score(tracks: [flute, cello])))
        try await probe.wait { probe.loads == ["Flute"] }
        for program in [41, 43] {
            w.editTrack(cello.id, "Change Sound") { $0.program = program }
        }
        w.togglePlayback()
        try await probe.wait { w.loadingProgress != nil }
        try probe.finish()
        try await probe.wait { probe.loads.count == 2 }
        XCTAssertEqual(probe.loads, ["Flute", "Cello"])
        XCTAssertTrue(probe.cancellations.isEmpty)
        XCTAssertEqual(w.loadingProgress, InstrumentLoadingProgress(completed: 1, total: 2, name: "Cello"))
        try probe.finish()
        try await probe.wait { probe.starts == 1 && w.isPlaying }
        XCTAssertEqual(w.score.tracks.last?.program, 43)
    }

    @MainActor
    func testFailedPreparationDismissesPendingPlayAndCanRetry() async throws {
        let probe = LoadingProbe()
        defer { probe.close() }
        let player = probe.conductor
        let score = Score(tracks: [flute])
        player.preload(score)
        try await probe.wait { probe.loads == ["Flute"] }
        player.play(score)
        try await probe.wait { player.loadingProgress != nil }
        try probe.finish(ScoreError.invalid("Cannot prepare flute"))
        try await probe.wait { player.errorMessage != nil }
        XCTAssertTrue(player.errorMessage?.contains("Cannot prepare flute") == true)
        XCTAssertNil(player.loadingProgress)
        XCTAssertFalse(player.isLoading)
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(probe.starts, 0)
        player.play(score)
        try await probe.wait { probe.loads == ["Flute", "Flute"] }
        try probe.finish()
        try await probe.wait { probe.starts == 1 && player.isPlaying }
        XCTAssertNil(player.errorMessage)
        XCTAssertNil(player.loadingProgress)
    }
}
