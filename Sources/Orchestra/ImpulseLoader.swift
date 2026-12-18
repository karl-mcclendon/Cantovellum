import Accelerate
import AVFoundation
import ScoreCore

public enum ImpulseLoader {
    public static func load(_ url: URL) throws -> CustomImpulse {
        guard url.isFileURL, ["wav", "wave", "aif", "aiff", "aifc"].contains(url.pathExtension.lowercased()),
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw AudioFailure("Choose a WAV or AIFF impulse response.")
        }
        var handle: ExtAudioFileRef?
        guard ExtAudioFileOpenURL(url as CFURL, &handle) == noErr, let file = handle else {
            throw AudioFailure("Cannot open this impulse response.")
        }
        defer { ExtAudioFileDispose(file) }
        var format = AudioStreamBasicDescription()
        var formatSize = UInt32(MemoryLayout.size(ofValue: format))
        var length: Int64 = 0
        var lengthSize = UInt32(MemoryLayout.size(ofValue: length))
        let rate = Double(CustomImpulse.sampleRate)
        guard ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &formatSize, &format) == noErr,
              ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileLengthFrames, &lengthSize, &length) == noErr,
              (8_000...384_000).contains(format.mSampleRate), [1, 2, 4].contains(format.mChannelsPerFrame),
              length > 0, Double(length) / format.mSampleRate <= Double(CustomImpulse.maxFrames) / rate else {
            throw AudioFailure("Use up to 12 seconds of mono, stereo or four-channel audio at 8–384 kHz.")
        }
        let channels = Int(format.mChannelsPerFrame)
        let stride = UInt32(channels * MemoryLayout<Float>.size)
        let frames = Int(ceil(Double(length) * rate / format.mSampleRate))
        var output = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: stride, mFramesPerPacket: 1,
            mBytesPerFrame: stride, mChannelsPerFrame: format.mChannelsPerFrame, mBitsPerChannel: 32, mReserved: 0)
        guard ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, formatSize, &output) == noErr else {
            throw AudioFailure("Cannot resample this impulse response to 48 kHz.")
        }
        var samples = [Float](repeating: 0, count: channels * frames)
        let count = try samples.withUnsafeMutableBufferPointer { buffer in
            var offset = 0
            while offset < frames {
                var n = UInt32(frames - offset)
                let audio = AudioBuffer(mNumberChannels: format.mChannelsPerFrame, mDataByteSize: n * stride,
                                        mData: buffer.baseAddress! + offset * channels)
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: audio)
                guard ExtAudioFileRead(file, &n, &list) == noErr else {
                    throw AudioFailure("Cannot decode this impulse response.")
                }
                if n == 0 { break }
                offset += Int(n)
            }
            guard offset > 0, offset >= frames - 1 else { throw AudioFailure("Incomplete impulse response.") }
            let size = vDSP_Length(offset * channels)
            var energy: Float = 0, peak: Float = 0
            vDSP_svesq(buffer.baseAddress!, 1, &energy, size)
            vDSP_maxmgv(buffer.baseAddress!, 1, &peak, size)
            guard energy.isNormal, energy > 0 else {
                throw AudioFailure("The impulse response is silent or contains invalid samples.")
            }
            var gain = min(sqrt(Float(min(2, channels)) / energy), 1 / peak)
            vDSP_vsmul(buffer.baseAddress!, 1, &gain, buffer.baseAddress!, 1, size)
            return offset * channels
        }
        let data = samples.withUnsafeBytes { Data($0.prefix(count * MemoryLayout<Float>.size)) }
        let impulse = CustomImpulse(name: url.lastPathComponent, samples: data, channels: channels)
        try impulse.validate()
        return impulse
    }

    private static func recording(_ space: ReverbSpace) throws -> AVAudioFile {
        guard let url = Bundle.impulseResources?.url(forResource: space.rawValue,
                                                      withExtension: "wav", subdirectory: "Impulses") else {
            throw AudioFailure("Missing \(space.title) impulse response. Reinstall Cantovellum with its resources.")
        }
        return try AVAudioFile(forReading: url)
    }

    static func frameCount(_ aux: AuxChannel) -> Int {
        guard let space = aux.space else { return 0 }
        if space == .custom {
            guard let impulse = aux.customImpulse, [1, 2, 4].contains(impulse.channels) else { return 0 }
            return impulse.samples.count / MemoryLayout<Float>.size / impulse.channels
        }
        return (try? Int(recording(space).length)) ?? 0
    }

    static func channels(_ aux: AuxChannel) throws -> [[Float]] {
        guard let space = aux.space else { throw AudioFailure("Select a reverb space.") }
        if space == .custom {
            guard let impulse = aux.customImpulse else { throw AudioFailure("Select an impulse response.") }
            try impulse.validate()
            var samples = [Float](repeating: 0, count: impulse.samples.count / MemoryLayout<Float>.size)
            _ = samples.withUnsafeMutableBytes { impulse.samples.copyBytes(to: $0) }
            let count = samples.count / impulse.channels
            return samples.withUnsafeBufferPointer { data in
                (0..<impulse.channels).map { channel in
                    var output = [Float](repeating: 0, count: count)
                    var gain: Float = 1
                    vDSP_vsmul(data.baseAddress! + channel, impulse.channels, &gain, &output, 1, vDSP_Length(count))
                    return output
                }
            }
        }
        let file = try recording(space)
        let format = file.processingFormat
        guard format.sampleRate == Double(CustomImpulse.sampleRate), [2, 4].contains(format.channelCount),
              file.length > 0, file.length <= CustomImpulse.maxFrames,
              let audio = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)),
              let data = audio.floatChannelData else { throw AudioFailure("Invalid \(space.title) impulse response.") }
        try file.read(into: audio)
        guard audio.frameLength == audio.frameCapacity else { throw AudioFailure("Incomplete impulse response.") }
        return (0..<Int(audio.format.channelCount)).map { c in
            Array(UnsafeBufferPointer(start: data[c], count: Int(audio.frameLength)))
        }
    }
}
