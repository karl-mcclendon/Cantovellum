import AVFoundation
@testable import Orchestra
import XCTest

final class ConvolutionUnitTests: XCTestCase {
    func testIndependentProcessorsPreserveStereoAndDelayedTailsOnSilentInput() async throws {
        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.offline, format: AudioGraph.format,
                                            maximumFrameCount: AVAudioFrameCount(AudioGraph.block))
        let source = AVAudioSourceNode(format: AudioGraph.format) { silence, time, frames, list in
            let attack = time.pointee.mSampleTime == 0
            silence.pointee = ObjCBool(!attack)
            for (i, buffer) in UnsafeMutableAudioBufferListPointer(list).enumerated() {
                let samples = buffer.mData!.assumingMemoryBound(to: Float.self)
                samples.update(repeating: 0, count: Int(frames))
                if attack { samples[0] = i == 0 ? 0.5 : -0.25 }
            }
            return noErr
        }
        engine.attach(source)
        var previous: AVAudioNode = source
        for delay in [1_100, 1_300] {
            let zeros = [Float](repeating: 0, count: delay)
            let processor = try Convolution(channels: [zeros + [1, 0], zeros + [0, 1]])
            let effect = try await ConvolutionUnit.make(processor)
            XCTAssertTrue(ConvolutionUnit.matches(effect.audioComponentDescription))
            engine.attach(effect)
            try engine.route(previous, to: effect)
            previous = effect
        }
        try engine.route(previous, to: engine.mainMixerNode)
        try engine.start()
        defer { engine.stop() }

        let buffer = try RenderSession.buffer()
        var offset = 0
        for size in [1, 127, 1024, 1012, 236, 2, 15, 1024] {
            let status = try engine.renderOffline(AVAudioFrameCount(size), to: buffer)
            XCTAssertEqual(status, .success)
            XCTAssertEqual(Int(buffer.frameLength), size)
            let channels = try XCTUnwrap(buffer.floatChannelData)
            for i in 0..<size {
                XCTAssertEqual(channels[0][i], offset + i == 2400 ? 0.5 : 0, accuracy: 0.00001)
                XCTAssertEqual(channels[1][i], offset + i == 2402 ? -0.25 : 0, accuracy: 0.00001)
            }
            offset += size
        }
    }
}
