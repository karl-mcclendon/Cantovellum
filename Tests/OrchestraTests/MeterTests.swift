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

    @MainActor
    func testChannelPeakHoldUsesPlayoutTimeAndClearsOnStopAndReset() throws {
        var timeline = MeterTimeline()
        timeline.enqueue(MasterBlock(left: .init(peak: 1)), at: 1024)
        XCTAssertNil(timeline.read(at: 1023).left.peakDBFS)
        let attack = timeline.read(at: 1024)
        XCTAssertEqual(attack.left.peakDBFS, 0)
        XCTAssertNil(attack.right.peakDBFS)
        let held = timeline.read(at: 1024 + 24_000)
        XCTAssertEqual(held.left.dbFS, -12)
        XCTAssertEqual(held.left.peakDBFS, 0)
        XCTAssertEqual(timeline.read(at: 1024 + 60_000).left.peakDBFS, -6)
        XCTAssertNil(timeline.read(at: 1024 + 192_000).left.peakDBFS)

        let conductor = Conductor()
        conductor.channelMeters.display(["track": attack])
        XCTAssertEqual(conductor.channelMeters.levels(for: "track"), attack)
        XCTAssertEqual(conductor.channelMeters.levels(for: "absent"), MeterLevels())
        conductor.stop()
        XCTAssertEqual(conductor.channelMeters.levels(for: "track"), MeterLevels())
        conductor.channelMeters.display(["track": held])
        conductor.reset()
        XCTAssertEqual(conductor.channelMeters.levels(for: "track"), MeterLevels())
    }

    func testFrozenPartAndReturnMetersFollowPanGainAndMuteWithoutChangingSamples() async throws {
        let aux = AuxChannel(id: "parallel", name: "Parallel", volume: 0.5)
        let part = Track(volume: 0.4, pan: -1, notes: [Note()], sends: [aux.id: 0.5])
        let muted = Track(pan: 1, mute: true, notes: [Note()], sends: [aux.id: 1])
        let score = Score(bars: 1, tracks: [part, muted], auxes: [aux])
        let cache = StemCache()
        try await cache.freeze(part, in: score)
        let frozen = await cache.parts()
        XCTAssertNotNil(frozen[part.id])
        let live = try await RenderSession(score, start: 0, cycling: false, rack: UnitRack(), offline: false,
                                           frozen: frozen, meterChannels: true)
        let plain = try await RenderSession(score, start: 0, cycling: false, rack: UnitRack(), offline: false,
                                            frozen: frozen)
        let audio = try RenderSession.buffer(), reference = try RenderSession.buffer()
        var peak: Float = 0
        for _ in 0..<12 {
            let frame = live.rendered
            XCTAssertTrue(try live.next(audio))
            live.graph.enqueueMeters(at: frame)
            XCTAssertTrue(try plain.next(reference))
            peak = max(peak, live.blockPeak)
            for side in 0..<2 {
                XCTAssertEqual(memcmp(audio.floatChannelData![side], reference.floatChannelData![side],
                                      Int(audio.frameLength) * MemoryLayout<Float>.stride), 0)
            }
        }
        XCTAssertGreaterThan(peak, 0.005)
        XCTAssertTrue(plain.graph.channelLevels(at: plain.rendered).isEmpty)
        let levels = live.graph.channelLevels(at: live.rendered)
        let dry = try XCTUnwrap(levels[part.id])
        let wet = try XCTUnwrap(levels[aux.effectTrackID])
        XCTAssertEqual(try XCTUnwrap(dry.left.dbFS), 20 * log10(Double(peak) / 1.25), accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(wet.left.dbFS), 20 * log10(Double(peak) / 5), accuracy: 0.0001)
        XCTAssertNil(dry.right.dbFS)
        XCTAssertNil(wet.right.dbFS)
        XCTAssertEqual(levels[muted.id], MeterLevels())
    }

    func testSoloedTrueStereoReturnMeterMatchesWetAudio() async throws {
        var stage = AuxChannel.stage
        stage.solo = true
        let part = Track(pan: 1, notes: [Note(velocity: 112)], sends: [stage.id: 1])
        let score = Score(bars: 1, tracks: [part], auxes: [stage])
        let live = try await RenderSession(score, start: 0, cycling: false, rack: UnitRack(), offline: false,
                                           meterChannels: true)
        let audio = try RenderSession.buffer()
        var left: Float = 0, right: Float = 0
        for _ in 0..<20 {
            let frame = live.rendered
            XCTAssertTrue(try live.next(audio))
            live.graph.enqueueMeters(at: frame)
            left = max(left, live.block.left.peak)
            right = max(right, live.block.right.peak)
        }
        let levels = live.graph.channelLevels(at: live.rendered)
        XCTAssertNil(levels[part.id]?.left.dbFS)
        XCTAssertNotNil(levels[part.id]?.right.dbFS)
        let wet = try XCTUnwrap(levels[stage.effectTrackID])
        XCTAssertEqual(try XCTUnwrap(wet.left.dbFS), 20 * log10(Double(left)), accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(wet.right.dbFS), 20 * log10(Double(right)), accuracy: 0.0001)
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
