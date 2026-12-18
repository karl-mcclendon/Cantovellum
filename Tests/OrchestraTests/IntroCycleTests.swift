import AVFoundation
@testable import Orchestra
import ScoreCore
import XCTest

final class IntroCycleTests: XCTestCase {
    func testTransportStartsAndRewindsWithoutChangingOrdinaryCycles() {
        var score = Score(tempo: 80, bars: 70, loopStart: 57_600, loopEnabled: true)
        XCTAssertEqual(score.playbackStart(from: 0), 57_600)
        score.loopIntro = true
        XCTAssertEqual(score.playbackStart(from: 0), 0)
        XCTAssertEqual(score.playbackStart(from: 240), 240)
        XCTAssertEqual(score.playbackStart(from: 60_000), 60_000)
        XCTAssertEqual(score.playbackStart(from: score.loopEnd), 57_600)
        let time = MusicalTime(score, cycling: true)
        XCTAssertEqual(time.frames(score.loopStart), 90 * MusicalTime.sampleRate)
        XCTAssertEqual(time.frames(score.loopEnd - score.loopStart), 120 * MusicalTime.sampleRate)
        score.loopEnabled = false
        XCTAssertEqual(score.playbackStart(from: 240), 240)
        XCTAssertEqual(score.playbackStart(from: score.lengthTicks), 0)
    }

    func testIntroPlaysOnceWithContinuousOutputAndSampleAccurateWraps() async throws {
        let track = Track(program: 40, notes: [
            Note(pitch: 57, duration: 240, articulation: .pizzicato),
            Note(pitch: 64, start: 480), Note(pitch: 69, start: 960), Note(pitch: 71, start: 1440)
        ])
        let score = Score(tempo: 120, bars: 1, tracks: [track], loopStart: 480, loopEnd: 1440,
                          loopEnabled: true, loopIntro: true)
        let session = try await RenderSession(score, start: score.playbackStart(from: 0), cycling: true,
                                              rack: UnitRack(), offline: true)
        let cycle = try XCTUnwrap(session.cycle)
        XCTAssertEqual(session.first.events.filter { $0.status == 0x90 }.map(\.key), [57, 64, 69])
        XCTAssertEqual(cycle.events.filter { $0.status == 0x90 }.map(\.key), [64, 69])
        XCTAssertEqual(session.tick(at: 0), 0)
        XCTAssertEqual(session.tick(at: 24_000), 480)
        XCTAssertEqual(session.tick(at: 71_999), 1439)
        let buffer = try RenderSession.buffer()
        for boundary in [72_000, 120_000, 168_000] {
            var peak: Float = 0
            while session.rendered < boundary {
                guard try session.next(buffer) else { return XCTFail("Cycle stopped") }
                peak = max(peak, session.blockPeak)
            }
            XCTAssertGreaterThan(peak, 0.001)
            XCTAssertEqual(session.rendered, boundary)
            XCTAssertEqual(session.tick(at: boundary), 480)
            XCTAssertEqual(session.tick(at: boundary + 12_000), 720)
        }
    }
}
