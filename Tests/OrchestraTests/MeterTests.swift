import AVFoundation
@testable import Orchestra
import ScoreCore
import XCTest

final class MeterTests: XCTestCase {
    func testStereoPeaksCountClipsAndRespectValidBufferLength() throws {
        let buffer = try RenderSession.buffer()
        buffer.frameLength = 3
        let samples = try XCTUnwrap(buffer.floatChannelData)
        samples[0][0] = -0.5
        samples[0][1] = 0.2
        samples[0][2] = 0
        samples[0][3] = 1.6
        samples[1][0] = -1.2
        samples[1][1] = 0.99
        samples[1][2] = 1.01

        let block = MasterBlock.process(buffer, remaining: nil, countClips: true)
        XCTAssertEqual(block.left.peak, 0.5)
        XCTAssertFalse(block.left.clipped)
        XCTAssertEqual(block.right.peak, 0.99)
        XCTAssertTrue(block.right.clipped)
        XCTAssertEqual(block.clippedSamples, 2)
        XCTAssertEqual(samples[1][0], -0.99)
        XCTAssertEqual(samples[1][2], 0.99)
    }

    func testPlaybackMeterUsesPostFadePeaksAndPreClipFlags() throws {
        let buffer = try RenderSession.buffer()
        buffer.frameLength = 1
        let samples = try XCTUnwrap(buffer.floatChannelData)
        samples[0][0] = 1.1
        samples[1][0] = -0.2
        let block = MasterBlock.process(buffer, remaining: 1, countClips: false)
        XCTAssertTrue(block.left.clipped)
        XCTAssertFalse(block.right.clipped)
        XCTAssertEqual(block.left.peak, 0)
        XCTAssertEqual(block.right.peak, 0)
    }

    func testMeterFollowsOutputFramesAndHoldsClipIndependently() throws {
        var timeline = MeterTimeline()
        timeline.enqueue(MasterBlock(left: .init(peak: 0.5)), at: 0)
        timeline.enqueue(MasterBlock(right: .init(peak: 0.99, clipped: true)), at: 1024)
        timeline.enqueue(MasterBlock(right: .init(peak: 0.1)), at: 1500)
        let first = timeline.read(at: 0)
        XCTAssertEqual(try XCTUnwrap(first.left.dbFS), -6.0206, accuracy: 0.0001)
        XCTAssertNil(first.right.dbFS)
        let second = timeline.read(at: 1920)
        XCTAssertEqual(try XCTUnwrap(second.right.dbFS), -0.0873, accuracy: 0.0001)
        XCTAssertFalse(second.left.clipped)
        XCTAssertTrue(second.right.clipped)
        let afterSecond = timeline.read(at: 1920 + 48_000)
        XCTAssertEqual(try XCTUnwrap(afterSecond.right.dbFS), -24.0873, accuracy: 0.0001)
        XCTAssertTrue(afterSecond.right.clipped)
        XCTAssertFalse(timeline.read(at: 1920 + 72_000).right.clipped)
        XCTAssertNil(timeline.read(at: 1920 + 144_000).right.dbFS)
    }

    func testRenderedPanAndWAVStatisticsReflectSameStereoOutput() async throws {
        let track = Track(pan: 1, reverb: 0, notes: [Note()])
        let score = Score(tempo: 120, numerator: 1, bars: 1, tracks: [track])
        let session = try await RenderSession(score, start: 0, cycling: false, rack: UnitRack(), offline: false)
        let buffer = try RenderSession.buffer()
        var left: Float = 0
        var right: Float = 0
        while try session.next(buffer) {
            left = max(left, session.block.left.peak)
            right = max(right, session.block.right.peak)
        }
        XCTAssertEqual(left, 0, accuracy: 0.00001)
        XCTAssertGreaterThan(right, 0.01)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let stats = try await Mixdown.render(score, to: url)
        XCTAssertEqual(stats.samplePeak, Double(right), accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(stats.peakDBFS), 20 * log10(Double(right)), accuracy: 0.001)
        XCTAssertEqual(stats.clippedSamples, 0)
    }
}
