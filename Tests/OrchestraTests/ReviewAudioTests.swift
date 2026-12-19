import AVFoundation
@testable import Orchestra
import ScoreCore
import XCTest

final class ReviewAudioTests: XCTestCase {
    private func directory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func take(duration: Double = 0.25, rate: Int = 48_000, start: Double = 0,
                      signal: (Double) -> (Float, Float)) throws -> ReviewAudio.Take {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2))
        let frames = AVAudioFrameCount((duration * Double(rate)).rounded())
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let channels = try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<Int(frames) {
            let (left, right) = signal(Double(i) / Double(rate))
            channels[0][i] = left
            channels[1][i] = right
        }
        return ReviewAudio.Take(samples: buffer, seconds: start..<(start + duration))
    }

    private func pcm(_ output: ReviewAudio.Output) -> [Int16] {
        XCTAssertEqual(output.wav.count, 44 + output.stats.channels * output.stats.frames * 2)
        return output.wav.withUnsafeBytes { Array($0.bindMemory(to: Int16.self).dropFirst(22)) }
    }

    private func rmsDBFS(_ samples: ArraySlice<Int16>) -> Double {
        let sum = samples.reduce(0.0) { result, value in
            let sample = Double(value) / 32768
            return result + sample * sample
        }
        return 10 * log10(sum / Double(samples.count))
    }

    func testComparisonMatchesMeasuredLevelsAndReversesExactlyTheSameTakes() throws {
        let a = try take(start: 5) { t in
            let x = Float(0.125 * sin(880 * .pi * t))
            return (x, 0)
        }
        let b = try take(start: 5) { t in
            let x: Float = sin(1320 * .pi * t) >= 0 ? 0.5 : -0.5
            return (0, x)
        }
        let ab = try ReviewAudio.encode(a, proposed: b, stereo: true)
        let ba = try ReviewAudio.encode(a, proposed: b, order: .ba, stereo: true)
        let first = ab.stats.segments[0], second = ab.stats.segments[1]
        XCTAssertEqual(ab.stats.order, "ab")
        XCTAssertEqual(ba.stats.order, "ba")
        XCTAssertTrue(ab.stats.matched)
        XCTAssertEqual(ab.stats.sampleRate, 48_000)
        XCTAssertEqual(ab.stats.channels, 2)
        XCTAssertEqual(ab.stats.frames, 43_200)
        XCTAssertEqual(ab.stats.segments.map(\.side), ["a", "b"])
        XCTAssertEqual(ba.stats.segments.map(\.side), ["b", "a"])
        XCTAssertEqual(first.sourceStartSeconds, 5)
        XCTAssertEqual(second.sourceEndSeconds, 5.25)
        XCTAssertEqual(first.startFrame, 0)
        XCTAssertEqual(first.endFrame, 12_000)
        XCTAssertEqual(second.startFrame, 31_200)
        XCTAssertEqual(second.endFrame, 43_200)
        XCTAssertEqual(first.gainDB, 0, accuracy: 0.001)
        XCTAssertEqual(second.gainDB, -15.0515, accuracy: 0.01)
        let forward = pcm(ab), reverse = pcm(ba)
        let before = forward.prefix(24_000), after = forward.suffix(24_000)
        XCTAssertEqual(before, reverse.suffix(24_000))
        XCTAssertEqual(after, reverse.prefix(24_000))
        XCTAssertTrue(forward[24_000..<62_400].allSatisfy { $0 == 0 })
        XCTAssertEqual(rmsDBFS(before), rmsDBFS(after), accuracy: 0.001)
        XCTAssertEqual(rmsDBFS(after), try XCTUnwrap(second.outputRMSDBFS), accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(second.rmsDBFS) - XCTUnwrap(first.rmsDBFS), 15.0515, accuracy: 0.01)
        XCTAssertNoThrow(try JSONEncoder().encode(ab.stats))
    }

    func testArrangementWindowsPreserveTimingWhenOneVersionEndsFirst() throws {
        let a = try take(duration: 1, start: 2) { _ in (0.25, 0.25) }
        let b = try take(duration: 0.5, start: 5) { _ in (0.125, 0.125) }
        XCTAssertThrowsError(try ReviewAudio.encode(a, proposed: b))
        let ab = try ReviewAudio.encode(a, proposed: b, independentWindows: true)
        let ba = try ReviewAudio.encode(a, proposed: b, order: .ba, independentWindows: true)
        XCTAssertEqual(ab.stats.segments.map(\.sourceStartSeconds), [2, 5])
        XCTAssertEqual(ba.stats.segments.map(\.sourceEndSeconds), [5.5, 3])
        XCTAssertEqual(ab.stats.segments.map(\.endFrame), [48_000, 91_200])
        XCTAssertEqual(ba.stats.segments.map(\.startFrame), [0, 43_200])
        let forward = pcm(ab), reverse = pcm(ba)
        XCTAssertEqual(forward.prefix(48_000), reverse.suffix(48_000))
        XCTAssertEqual(forward.suffix(24_000), reverse.prefix(24_000))
        XCTAssertTrue(reverse[24_000..<43_200].allSatisfy { $0 == 0 })
        let tooLong = try take(duration: 14.51) { _ in (0, 0) }
        XCTAssertThrowsError(try ReviewAudio.encode(a, proposed: tooLong, independentWindows: true))
    }

    func testSharedPeakGuardPreservesUnmatchedContrastAndCountsRawClips() throws {
        let hot = try take { _ in (2, -1) }
        let quiet = try take { _ in (0.5, -0.25) }
        let result = try ReviewAudio.encode(hot, proposed: quiet, stereo: true, match: false)
        let a = result.stats.segments[0], b = result.stats.segments[1]
        XCTAssertEqual(result.stats.clippedSamples, 24_000)
        XCTAssertEqual(a.clippedSamples, 24_000)
        XCTAssertEqual(b.clippedSamples, 0)
        XCTAssertEqual(a.sourcePeak, 2)
        XCTAssertFalse(result.stats.matched)
        XCTAssertEqual(result.stats.matchReason, "disabled")
        XCTAssertEqual(a.gainDB, b.gainDB)
        XCTAssertLessThanOrEqual(try XCTUnwrap(result.stats.peakDBFS), -1)
        XCTAssertEqual(try XCTUnwrap(a.outputRMSDBFS) - XCTUnwrap(b.outputRMSDBFS), 12.0412, accuracy: 0.001)
        let deliveredPeak = try XCTUnwrap(pcm(result).map { abs(Double($0)) }.max())
        XCTAssertEqual(deliveredPeak / 32768, result.stats.samplePeak)
    }

    func testSilentFoldDownAndNonfiniteSamplesAreHandledBeforeEncoding() throws {
        let cancel = try take { _ in (0.25, -0.25) }
        let audible = try take { _ in (0.25, 0.25) }
        let result = try ReviewAudio.encode(cancel, proposed: audible)
        XCTAssertEqual(result.stats.channels, 1)
        XCTAssertFalse(result.stats.matched)
        XCTAssertEqual(result.stats.matchReason, "silence")
        XCTAssertNil(result.stats.segments[0].rmsDBFS)
        XCTAssertNil(result.stats.segments[0].outputRMSDBFS)
        XCTAssertEqual(result.stats.segments[1].gainDB, 0)
        XCTAssertNoThrow(try JSONEncoder().encode(result.stats))
        let bad = try take { _ in (.nan, 0) }
        XCTAssertThrowsError(try ReviewAudio.encode(bad))
        let shifted = try take(start: 1) { _ in (0.25, 0.25) }
        XCTAssertThrowsError(try ReviewAudio.encode(audible, proposed: shifted))
    }

    func testCompactLimitsResampleToAnExactBoundedPCMFile() throws {
        for stereo in [false, true] {
            for compare in [false, true] {
                let limit = ReviewAudio.maxDuration(comparison: compare, stereo: stereo, compact: true)
                let source = try take(duration: limit, rate: 24_000) { _ in (0.5, 0.25) }
                let result = try ReviewAudio.encode(source, proposed: compare ? source : nil, stereo: stereo)
                XCTAssertLessThan(result.wav.base64EncodedString().count, 950_000)
                XCTAssertEqual(result.stats.sampleRate, 12_000)
                XCTAssertEqual(result.stats.channels, stereo ? 2 : 1)
                XCTAssertEqual(result.stats.segments.first?.duration, limit)
                XCTAssertGreaterThan(result.stats.samplePeak, 0.25)
                XCTAssertEqual(result.wav.count, result.stats.frames * result.stats.channels * 2 + 44)
            }
        }
        let large = try take(duration: 7.2, rate: 12_000) { _ in (0.1, -0.1) }
        XCTAssertThrowsError(try ReviewAudio.encode(large, proposed: large, stereo: true))
        let disk = try ReviewAudio.encode(large, proposed: large, compact: false)
        XCTAssertEqual(disk.stats.channels, 2)
        XCTAssertEqual(disk.stats.sampleRate, 48_000)
    }

    func testCompactStereoPagesKeepAbsoluteFrameBoundariesAtFractionalTempos() throws {
        let score = Score(tempo: 97.5, numerator: 7, denominator: 8, bars: 12)
        let boundaries = [1, 5, 9].map { score.seconds(at: $0 * score.ticksPerBar) }
        var total = 0
        for (start, end) in zip(boundaries, boundaries.dropFirst()) {
            let input = try take(duration: end - start, start: start) { _ in (0.5, 0.25) }
            let result = try ReviewAudio.encode(input, stereo: true)
            XCTAssertEqual(result.stats.sampleRate, 16_000)
            XCTAssertEqual(result.stats.frames, Int((end * 16_000).rounded()) - Int((start * 16_000).rounded()))
            total += result.stats.frames
        }
        XCTAssertEqual(total, Int((boundaries[2] * 16_000).rounded()) - Int((boundaries[0] * 16_000).rounded()))
    }

    func testWAVReadsOnlyTheRequestedWindowAndRejectsMalformedOrShortSources() throws {
        let folder = try directory()
        let url = folder.appendingPathComponent("source.wav")
        let input = try take(duration: 1, rate: 44_100) { t in
            t < 0.5 ? (0.25, 0.5) : (-0.5, -0.25)
        }
        try autoreleasepool {
            var settings = BounceFormat.wav.recordingSettings
            settings[AVSampleRateKey] = 44_100
            let writer = try AVAudioFile(forWriting: url, settings: settings)
            try writer.write(from: input.samples)
        }
        let original = try Data(contentsOf: url)
        let read = try ReviewAudio.read(url, seconds: 0.6..<0.9)
        let result = try ReviewAudio.encode(read, stereo: true)
        XCTAssertEqual(result.stats.frames, 14_400)
        XCTAssertEqual(result.stats.segments.first?.sourceStartSeconds, 0.6)
        let samples = pcm(result)
        XCTAssertEqual(Double(samples[12_000]), -16_384, accuracy: 2)
        XCTAssertEqual(Double(samples[12_001]), -8_192, accuracy: 2)
        for offset in [0.49, 0.51] {
            let start = (10_000 + offset) / 44_100
            let end = (23_001 - offset) / 44_100
            let partial = try ReviewAudio.read(url, seconds: start..<end)
            let clip = try ReviewAudio.encode(partial)
            XCTAssertEqual(clip.stats.frames, Int((end * 48_000).rounded()) - Int((start * 48_000).rounded()))
        }
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertThrowsError(try ReviewAudio.read(url, seconds: 0.5..<1.1))
        XCTAssertThrowsError(try ReviewAudio.read(url, seconds: 0..<Double.infinity))
        let link = folder.appendingPathComponent("link.wav")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        XCTAssertThrowsError(try ReviewAudio.read(link, seconds: 0.1..<0.3))
        try original.dropLast().write(to: url)
        XCTAssertThrowsError(try ReviewAudio.read(url, seconds: 0..<0.1))
        var misaligned = result.wav
        let length = UInt32(misaligned.count - 45)
        withUnsafeBytes(of: length.littleEndian) { misaligned.replaceSubrange(40..<44, with: $0) }
        try misaligned.write(to: url)
        XCTAssertThrowsError(try ReviewAudio.read(url, seconds: 0..<0.1))
        var compressed = result.wav
        compressed[20] = 7
        try compressed.write(to: url)
        XCTAssertThrowsError(try ReviewAudio.read(url, seconds: 0..<0.1))
        try Data("Unsupported".utf8).write(to: url)
        XCTAssertThrowsError(try ReviewAudio.read(url, seconds: 0..<0.1))
    }

    func testRenderKeepsHeldNotesButExcludesPrerollLoopsAndTails() async throws {
        let flute = Track(id: "f", program: 73, mute: true, reverb: 0,
                          notes: [Note(pitch: 74, start: 300, duration: 1_080)],
                          controls: [Control(tick: 120, number: 11, value: 100)])
        let score = Score(tempo: 98.75, numerator: 1, bars: 3, tracks: [flute], auxes: [],
                          loopStart: 0, loopEnd: 480, loopEnabled: true)
        let range = 480..<960
        let unmuted = try await ReviewAudio.render(score, range: range, trackID: "f")
        let clip = try ReviewAudio.encode(unmuted)
        XCTAssertEqual(unmuted.samples.frameLength, 29_164)
        XCTAssertEqual(clip.stats.frames, 29_164)
        XCTAssertEqual(clip.stats.segments.first?.sourceStartSeconds, score.seconds(at: 480))
        XCTAssertEqual(clip.stats.segments.first?.sourceEndSeconds, score.seconds(at: 960))
        XCTAssertGreaterThan(clip.stats.samplePeak, 0.001)
        XCTAssertTrue(score.tracks[0].mute)
        let muted = try await ReviewAudio.render(score, range: range)
        XCTAssertEqual(try ReviewAudio.encode(muted).stats.samplePeak, 0)
    }
}
