import AVFoundation
@testable import Orchestra
import ScoreCore
import XCTest

final class AUReadinessTests: XCTestCase {
    private final class ReleaseCheck {
        let released: XCTestExpectation

        init(_ released: XCTestExpectation) {
            self.released = released
        }

        deinit {
            XCTAssertTrue(Thread.isMainThread)
            released.fulfill()
        }
    }

    func testRenderGraphDisposesUnitsOnMainThread() async throws {
        let released = expectation(description: "The detached Audio Unit was released")
        try await Task.detached {
            let rack = UnitRack()
            let delay = Plugin(type: "aufx", subtype: "dely", manufacturer: "appl", name: "Delay")
            let track = Track(effects: [delay])
            let session = try await RenderSession(Score(bars: 1, tracks: [track]), start: 0,
                                                  cycling: false, rack: rack, offline: true)
            do {
                let unit = try await rack.unit(track, effect: 0)
                let check = ReleaseCheck(released)
                objc_setAssociatedObject(unit, Unmanaged.passUnretained(check).toOpaque(), check, .OBJC_ASSOCIATION_RETAIN)
            }
            await rack.invalidate(trackID: track.id, effect: 0)
            withExtendedLifetime(session) {}
        }.value
        await fulfillment(of: [released], timeout: 3)
    }

    private let empty: [String: Any] = ["jucePluginState": Data("VC2!\0\0\0\0<empty/>\0".utf8)]
    private let loaded = Data("VC2!\0\0\0\0<SPITFIREAUDIO_AUNTIE></SPITFIREAUDIO_AUNTIE>\0".utf8)

    func testWaitsForEmptyPatchToChange() async throws {
        var reads = 0
        let state = try await AUHost.waitForBBCPatch {
            reads += 1
            return reads == 1 ? self.empty : ["jucePluginState": self.loaded]
        }
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(state?["jucePluginState"] as? Data, loaded)
    }

    func testAlreadyLoadedOrUnknownStateRemainsUntouched() async throws {
        let states: [[String: Any]?] = [nil, ["jucePluginState": loaded], ["jucePluginState": Data("<empty/>\0".utf8)]]
        for state in states {
            let result = try await AUHost.waitForBBCPatch(timeout: .zero) { state }
            XCTAssertNil(result)
        }
    }

    func testUnresolvedPatchReportsHowToRecover() async throws {
        do {
            _ = try await AUHost.waitForBBCPatch(timeout: .zero) { self.empty }
            XCTFail("Rendering requires a patch.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("load a patch"))
        }
    }

    func testPreparationSkipsMutedPartsLowKeysAndGraceNotes() {
        var track = Track(notes: [Note(pitch: 12), Note(duration: 8), Note(pitch: 109)])
        XCTAssertTrue(AUHost.preparationNotes(for: track).isEmpty)
        let first = Note(pitch: 65, start: 240)
        track.notes.append(contentsOf: [Note(start: 480), first])
        XCTAssertEqual(AUHost.preparationNotes(for: track).map(\.noteID), [first.id])
        track.mute = true
        XCTAssertTrue(AUHost.preparationNotes(for: track).isEmpty)
        track.mute = false
        track.volume = 0
        XCTAssertTrue(AUHost.preparationNotes(for: track).isEmpty)
        track.volume = 1
        for number in [7, 11] {
            track.controls = [Control(number: number, value: 0)]
            XCTAssertTrue(AUHost.preparationNotes(for: track).isEmpty)
            track.controls.append(Control(number: number, value: 100))
            XCTAssertEqual(AUHost.preparationNotes(for: track).map(\.noteID), [first.id])
        }
    }

    private func switchedPart() throws -> Track {
        var track = Track(program: 40, notes: [
            Note(id: "again", start: 960, articulation: .staccato),
            Note(id: "grace", duration: 8, articulation: .legato),
            Note(id: "short", pitch: 72, start: 120, articulation: .staccato),
            Note(id: "plucked", start: 360, direction: .pizzicato),
            Note(id: "held", start: 600, articulation: .accent, direction: .arco)
        ])
        let marks: [Articulation] = [.normal, .legato, .staccato, .pizzicato]
        let rows: [ArticulationMapping] = marks.enumerated().map { key, mark in
            .init(written: mark, technique: mark.rawValue, trigger: .init(kind: .keyswitch, number: key, value: 96))
        }
        try track.applySound(SoundPreset(name: "Strings", program: 40, instrument: Plugin(), mappings: rows))
        return track
    }

    func testPreparationFollowsPerformedTechniquesInAttackOrder() throws {
        let track = try switchedPart()
        let notes = AUHost.preparationNotes(for: track)
        XCTAssertEqual(notes.map(\.noteID), ["short", "plucked", "held"])
        XCTAssertEqual(notes.compactMap { $0.trigger?.number }, [2, 3, 0])
        XCTAssertEqual(notes.first?.trigger?.value, 96)
        XCTAssertEqual(notes.last?.velocity, 106)
    }

    func testPreparationMeasuresTiedDurationBeforeApplyingGate() throws {
        var track = try switchedPart()
        var sound = track.currentSound
        sound.mappings[2].gate = 0.25
        try track.applySound(sound)
        track.notes = [
            Note(id: "head", duration: 8, articulation: .staccato, tieToNext: true),
            Note(id: "tail", start: 8, duration: 24)
        ]
        let notes = AUHost.preparationNotes(for: track)
        XCTAssertEqual(notes.map(\.noteID), ["head"])
        XCTAssertEqual(notes.first?.trigger?.number, 2)
        XCTAssertEqual(notes.first?.duration, 8)
    }

    func testEachSwitchNeedsAnUninterruptedRoundRobinCycle() async throws {
        let notes = AUHost.preparationNotes(for: try switchedPart())
        var calls: [String] = []
        try await AUHost.waitForSamples(notes) { note in
            calls.append(note.noteID)
            return calls.count != 4
        }
        let cycle = ["short", "plucked", "held"]
        XCTAssertEqual(calls, Array(repeating: cycle, count: 5).flatMap { $0 } + ["short", "short"])
    }

    func testPreparationStopsAtDeadlineAndChecksUnswitchedSamples() async throws {
        let notes = AUHost.preparationNotes(for: try switchedPart())
        try await AUHost.waitForSamples(notes, timeout: .zero) { _ in
            XCTFail("Expired preparation should not start a probe")
            return false
        }
        let plain = AUHost.preparationNotes(for: Track(notes: [Note()]))
        var calls = 0
        try await AUHost.waitForSamples(plain) { _ in
            calls += 1
            return true
        }
        XCTAssertEqual(calls, 5)
    }

    func testBBCPlaybackAndExportOrMissingInstrument() async throws {
        let bbc = Plugin(subtype: "Sant", manufacturer: "SpFi", name: "BBC Symphony Orchestra")
        let instruments = AUHost.available().filter { $0.type == bbc.type }
        XCTAssertFalse(instruments.isEmpty, "macOS reported no Audio Unit instruments.")
        guard instruments.contains(where: { $0.subtype == bbc.subtype && $0.manufacturer == bbc.manufacturer }) else {
            let score = Score(bars: 1, tracks: [Track(notes: [Note()], instrument: bbc)])
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: url) }
            do {
                try await Mixdown.render(score, to: url)
                XCTFail("Export must report the missing BBC instrument.")
            } catch let error as AudioFailure {
                XCTAssertTrue(error.localizedDescription.contains("\(bbc.name) is unavailable"), error.localizedDescription)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
            return
        }

        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let runner = Process()
        runner.executableURL = URL(fileURLWithPath: "/bin/zsh")
        runner.arguments = [root.appendingPathComponent("scripts/bbc-smoke.zsh").path]
        try runner.run()
        runner.waitUntilExit()
        XCTAssertEqual(runner.terminationStatus, 0)
    }
}
