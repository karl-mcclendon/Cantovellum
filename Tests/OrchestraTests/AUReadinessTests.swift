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
        var track = Track(notes: [Note(pitch: 12), Note(duration: 8)])
        XCTAssertNil(AUHost.preparationNote(for: track))
        let first = Note(pitch: 65, start: 240)
        track.notes.append(contentsOf: [Note(start: 480), first])
        XCTAssertEqual(AUHost.preparationNote(for: track), first)
        track.mute = true
        XCTAssertNil(AUHost.preparationNote(for: track))
        track.mute = false
        track.controls = [Control(number: 11, value: 0)]
        XCTAssertNil(AUHost.preparationNote(for: track))
    }

    func testBBCPlaybackAndExportWithAndWithoutSavedState() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CANTOVELLUM_TEST_BBC"] == "1",
                          "Requires a configured BBC Symphony Orchestra Audio Unit.")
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
