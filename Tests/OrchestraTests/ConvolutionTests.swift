import AVFoundation
@testable import Orchestra
import ScoreCore
import XCTest

final class ConvolutionTests: XCTestCase {
    func testTrueStereoMatchesDirectConvolutionAcrossUnevenBuffers() throws {
        let taps: [(Int, Float)] = [(0, 0.4), (1, -0.1), (1023, -0.6), (1024, 0.7), (2536, 0.25)]
        var response = [Float](repeating: 0, count: 2537)
        for (delay, gain) in taps { response[delay] = gain }
        let paths: [Float] = [1, -0.1, 0.3, 0.5]
        let reverb = try Convolution(channels: paths.map { gain in response.map { $0 * gain } })
        let count = 13_000
        var left = (0..<count).map { Float($0 % 7) / 7 }
        var right = (0..<count).map { Float($0 % 10) / -10 }
        var expectedLeft = [Float](repeating: 0, count: count)
        var expectedRight = expectedLeft
        for (delay, gain) in taps {
            for i in 0..<(count - delay) {
                expectedLeft[i + delay] += gain * (left[i] * paths[0] + right[i] * paths[2])
                expectedRight[i + delay] += gain * (left[i] * paths[1] + right[i] * paths[3])
            }
        }
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                var offset = 0
                while offset < count {
                    for length in [1, 2, 31, 100, 1024, 79, 1023] where offset < count {
                        let n = min(length, count - offset)
                        reverb.process(l.baseAddress! + offset, r.baseAddress! + offset, count: n)
                        offset += n
                    }
                }
            }
        }
        XCTAssertLessThan(zip(left, expectedLeft).map { abs($0 - $1) }.max()!, 0.00001)
        XCTAssertLessThan(zip(right, expectedRight).map { abs($0 - $1) }.max()!, 0.00001)
        reverb.reset()
        left = [Float](repeating: 0, count: count)
        right = left
        reverb.process(&left, &right, count: count)
        XCTAssertEqual(left.max(), 0)
        XCTAssertEqual(right.min(), 0)
    }

    func testMonoAndStereoKeepInstrumentsPanned() throws {
        for channels: [[Float]] in [[[0.25]], [[0.25], [-1]]] {
            let reverb = try Convolution(channels: channels)
            var left: [Float] = [1, 0, 0]
            var right: [Float] = [0, 1, 0]
            reverb.process(&left, &right, count: 3)
            XCTAssertEqual(left[0], 0.25, accuracy: 0.000001)
            XCTAssertEqual(left[1], 0, accuracy: 0.000001)
            XCTAssertEqual(right[0], 0, accuracy: 0.000001)
            XCTAssertEqual(right[1], channels.last![0], accuracy: 0.000001)
        }
    }

    func testSpacesAreBundledAndProduceWetAudioAfterPreDelay() throws {
        for space in ReverbSpace.allCases where space != .custom {
            var aux = AuxChannel(name: space.title, space: space)
            aux.preDelay = 50
            let processor = try Convolution(aux)
            XCTAssertEqual(Convolution.tailFrames(aux), processor.tailFrames)
            XCTAssertGreaterThan(processor.tailFrames, 48_000)
            let count = 12_000
            var left = [Float](repeating: 0, count: count)
            var right = left
            left[0] = 1
            processor.process(&left, &right, count: count)
            XCTAssertLessThan(left.prefix(2400).map(abs).max()!, 0.000001)
            XCTAssertGreaterThan(left.map(abs).max()!, 0.0001)
            if space == .hall || space == .stage {
                XCTAssertGreaterThan(right.map(abs).max()!, 0.0001)
            } else {
                XCTAssertEqual(right.map(abs).max(), 0)
            }
        }
    }

    func testCustomDecayMovesTailAndPreservesAttack() throws {
        var aux = AuxChannel(name: "Room", space: .custom)
        aux.preDelay = 0
        var samples = [Float](repeating: 0.01, count: 12_007)
        samples[0] = 1
        let data = samples.withUnsafeBytes { Data($0) }
        aux.customImpulse = CustomImpulse(name: "Room", samples: data, channels: 1)
        var previous = 0
        var attack: Float?
        for ratio in [0.25, 0.8, 1, 1.25, 2] {
            aux.decay = ratio
            let processor = try Convolution(aux)
            XCTAssertGreaterThan(processor.tailFrames, previous)
            XCTAssertEqual(Convolution.tailFrames(aux), processor.tailFrames)
            previous = processor.tailFrames
            var l: Float = 1, r: Float = 0
            processor.process(&l, &r, count: 1)
            XCTAssertTrue(l > 0)
            XCTAssertEqual(attack ?? l, l, accuracy: 0.000001)
            attack = l
        }
    }

    func testReturnFiltersAttenuateOutOfBandFrequencies() throws {
        var aux = AuxChannel(name: "Filtered", space: .custom)
        aux.preDelay = 0
        aux.lowCut = 800
        aux.highCut = 4_000
        let samples = [Float(1)].withUnsafeBytes { Data($0) }
        aux.customImpulse = CustomImpulse(name: "Delta", samples: samples, channels: 1)
        let processor = try Convolution(aux)
        var response = [Float](repeating: 0, count: processor.tailFrames)
        var right = response
        response[0] = 1
        processor.process(&response, &right, count: processor.tailFrames)
        func amplitude(_ frequency: Double) -> Double {
            var real = 0.0, imaginary = 0.0
            for (index, sample) in response.enumerated() {
                let phase = 2 * .pi * frequency * Double(index) / 48_000
                real += cos(phase) * Double(sample)
                imaginary += sin(phase) * Double(sample)
            }
            return hypot(real, imaginary)
        }
        XCTAssertLessThan(amplitude(100), 0.03)
        XCTAssertGreaterThan(amplitude(1_800), 0.9)
        XCTAssertLessThan(amplitude(12_000), 0.1)
    }

    private func recording(_ ext: String, rate: Double, channels: Int, frames: Int, silent: Bool = false) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(ext)")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
            AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: ext == "aiff"
        ])
        let audio = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames)))
        audio.frameLength = audio.frameCapacity
        let samples = try XCTUnwrap(audio.floatChannelData)
        for channel in 0..<channels {
            samples[channel].update(repeating: 0, count: frames)
            if !silent { samples[channel][100] = Float(channel + 1) * 0.125 }
        }
        try file.write(from: audio)
        return url
    }

    func testImportResamplesAndRetainsChannelOrder() throws {
        for (ext, rate, channels) in [("wav", 48_000, 4), ("wav", 44_100, 4), ("aiff", 44_100, 2), ("wav", 96_000, 1)] {
            let url = try recording(ext, rate: Double(rate), channels: channels, frames: rate / 10)
            var aux = AuxChannel(name: "Space", space: .custom)
            aux.customImpulse = try ImpulseLoader.load(url)
            let audio = try ImpulseLoader.channels(aux)
            XCTAssertEqual(audio.count, channels)
            XCTAssertEqual(audio[0].count, 4800, accuracy: 1)
            for channel in 0..<channels {
                XCTAssertEqual(audio[channel].max()! / audio[0].max()!, Float(channel + 1), accuracy: 0.001)
            }
        }
    }

    func testRejectsSilentLongOrUnsupportedImpulses() throws {
        let silent = try recording("wav", rate: 48_000, channels: 1, frames: 512, silent: true)
        let long = try recording("wav", rate: 8_000, channels: 1, frames: 96_001)
        let unsupported = try recording("wav", rate: 48_000, channels: 3, frames: 512)
        for url in [silent, long, unsupported] {
            XCTAssertThrowsError(try ImpulseLoader.load(url))
        }
    }
}
