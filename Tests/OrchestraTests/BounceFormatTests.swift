import AVFoundation
@testable import Orchestra
import ScoreCore
import XCTest

final class BounceFormatTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func score() -> Score {
        let part = Track(reverb: 0, notes: [Note(start: 24, duration: 270)])
        return Score(tempo: 95, numerator: 1, bars: 1, tracks: [part], auxes: [])
    }

    @discardableResult
    private func decode(_ url: URL, as format: BounceFormat, frames: Int, stats: RenderStats,
                        rightOnly: Bool = false) throws -> [Data] {
        let file = try AVAudioFile(forReading: url)
        let stream = file.fileFormat.streamDescription.pointee
        switch format {
        case .wav:
            XCTAssertEqual(stream.mFormatID, kAudioFormatLinearPCM)
            XCTAssertEqual(stream.mBitsPerChannel, 24)
        case .aac:
            XCTAssertEqual(stream.mFormatID, kAudioFormatMPEG4AAC)
        case .alac:
            XCTAssertEqual(stream.mFormatID, kAudioFormatAppleLossless)
            XCTAssertEqual(stream.mFormatFlags, kAppleLosslessFormatFlag_24BitSourceData)
        case .mp3:
            XCTAssertEqual(stream.mFormatID, kAudioFormatMPEGLayer3)
        }
        XCTAssertEqual(stream.mSampleRate, 48_000)
        XCTAssertEqual(file.length, AVAudioFramePosition(frames), url.lastPathComponent)
        XCTAssertEqual(stats.duration, Double(frames) / 48_000, accuracy: 1e-10)
        XCTAssertGreaterThan(stats.samplePeak, 0.001)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                  frameCapacity: AVAudioFrameCount(frames + 4096)))
        try file.read(into: buffer)
        XCTAssertEqual(buffer.frameLength, AVAudioFrameCount(frames), url.lastPathComponent)
        let channels = try XCTUnwrap(buffer.floatChannelData)
        XCTAssertEqual(stream.mChannelsPerFrame, 2)
        let count = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        return (0..<channelCount).map { channel in
            let samples = UnsafeBufferPointer(start: channels[channel], count: count)
            let peak = samples.reduce(Float.zero) { max($0, abs($1)) }
            if rightOnly && channel == 0 {
                XCTAssertLessThan(peak, 0.0001, url.lastPathComponent)
            } else {
                XCTAssertGreaterThan(peak, 0.001, url.lastPathComponent)
            }
            return Data(bytes: channels[channel], count: count * MemoryLayout<Float>.size)
        }
    }

    func testFullMixDefaultsAndLosslessSampleEquality() async throws {
        let folder = try directory()
        let source = score()
        let wav = folder.appendingPathComponent("Mix.WaV")
        let aac = folder.appendingPathComponent("Default.M4A")
        let alac = folder.appendingPathComponent("Lossless.m4a")
        let reference = try await Mixdown.render(source, to: wav)
        let compressed = try await Mixdown.render(source, to: aac)
        let lossless = try await Mixdown.render(source, to: alac, format: .alac)
        XCTAssertEqual(reference, compressed)
        XCTAssertEqual(reference, lossless)
        let pcm = try decode(wav, as: .wav, frames: 126_316, stats: reference)
        try decode(aac, as: .aac, frames: 126_316, stats: compressed)
        XCTAssertEqual(try decode(alac, as: .alac, frames: 126_316, stats: lossless), pcm)
    }

    func testMP3IsGaplessOrReportsTheMissingEncoder() async throws {
        let folder = try directory()
        let url = folder.appendingPathComponent("Scene 3 & Coda.Mp3")
        if BounceFormat.mp3.isAvailable {
            let stats = try await Mixdown.render(score(), to: url)
            try decode(url, as: .mp3, frames: 126_316, stats: stats)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [url.lastPathComponent])
        } else {
            do {
                try await Mixdown.render(score(), to: url)
                XCTFail("MP3 needs an encoder")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("LAME"))
                XCTAssertTrue(error.localizedDescription.contains("FFmpeg"))
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        }
    }

    func testNonAlignedCycleOfAMutedStemThroughAnAuxiliaryBus() async throws {
        let folder = try directory()
        let bus = AuxChannel(id: "return", name: "Parallel")
        let left = Track(pan: -1, notes: [Note(pitch: 72, start: 24)], sends: [bus.id: 1])
        let right = Track(pan: 1, mute: true, notes: [Note(start: 24)], sends: [bus.id: 0.5])
        let source = Score(tempo: 95, bars: 1, tracks: [left, right], auxes: [bus],
                           loopStart: 24, loopEnd: 834, loopEnabled: true)
        for format in BounceFormat.allCases where format.isAvailable {
            let url = folder.appendingPathComponent("Cycle." + format.fileExtension)
            let stats = try await Mixdown.render(source, to: url, trackID: right.id, loop: true,
                                                 output: .aux(bus.id), format: format)
            try decode(url, as: format, frames: 51_158, stats: stats, rightOnly: true)
        }
    }

    func testFormatErrorsAndCancellationKeepExistingFilesAndRemoveTemporaryAudio() async throws {
        let folder = try directory()
        let original = Data("Earlier bounce".utf8)
        let invalid: [(String, BounceFormat?)] = [("mix.ogg", nil), ("mix.m4a", .wav), ("mix.wav", .alac),
                                                 ("mix.mp3", .aac), ("mix.wav", .mp3)]
        for (name, format) in invalid {
            let destination = folder.appendingPathComponent(name)
            try original.write(to: destination)
            do {
                try await Mixdown.render(score(), to: destination, format: format)
                XCTFail("Accepted incompatible format for \(name)")
            } catch ScoreError.invalid(let message) {
                XCTAssertTrue(message.contains("." + (format?.fileExtension ?? "wav")))
            }
            XCTAssertEqual(try Data(contentsOf: destination), original)
        }
        let destination = folder.appendingPathComponent("mix.m4a")
        let source = score()
        let render = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await Mixdown.render(source, to: destination)
        }
        do {
            _ = try await render.value
            XCTFail("A canceled render replaced its destination")
        } catch is CancellationError {}
        XCTAssertEqual(try Data(contentsOf: destination), original)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)), Set(invalid.map(\.0)))
    }
}
