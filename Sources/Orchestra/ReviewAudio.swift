import AVFoundation
import ScoreCore

package enum ReviewAudio {
    package enum Order: String, Sendable { case ab, ba }

    package struct Take {
        let samples: AVAudioPCMBuffer
        let seconds: Range<Double>
    }

    package struct Output {
        package let wav: Data
        package let stats: Stats
    }

    package struct Stats: Encodable {
        package let format = "wav"
        package let codec = "pcm_s16le"
        package let sampleRate: Int
        package let channels: Int
        package let frames: Int
        package let duration: Double
        package let order: String
        package let gapSeconds: Double
        package let matchRequested: Bool
        package let matched: Bool
        package let matchReason: String
        package let levelMeasure = "rmsDBFS"
        package let peakCeilingDBFS = -1.0
        package let samplePeak: Double
        package let peakDBFS: Double?
        package let clippedSamples: Int
        package let segments: [Segment]
    }

    package struct Segment: Encodable {
        package let side: String
        package let sourceStartSeconds: Double
        package let sourceEndSeconds: Double
        package let startFrame: Int
        package let endFrame: Int
        package let startSeconds: Double
        package let endSeconds: Double
        package let duration: Double
        package let sourcePeak: Double
        package let sourcePeakDBFS: Double?
        package let sourceRMSDBFS: Double?
        package let clippedSamples: Int
        package let rmsDBFS: Double?
        package let gainDB: Double
        package let outputRMSDBFS: Double?
        package let outputPeakDBFS: Double?
    }

    private static let gap = 0.4
    private static let compactBytes = 712_497
    private static let maxSeconds = 60.0
    private static let ceiling = floor(pow(10.0, -1.0 / 20.0) * 32768) / 32768

    package static func maxDuration(comparison: Bool, stereo: Bool, compact: Bool) -> Double {
        guard compact else { return maxSeconds }
        if comparison { return stereo ? 7.15 : 14.5 }
        return stereo ? 14.75 : 29.5
    }

    package static func render(_ score: Score, range: Range<Int>, trackID: String? = nil,
                               progress: ((Int) -> Void)? = nil) async throws -> Take {
        try Task.checkCancellation()
        try score.validate()
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= score.lengthTicks,
              score.seconds(at: range.count) <= maxSeconds else {
            throw ScoreError.invalid("Select up to 60 seconds of music within the score.")
        }
        var mix = score
        var returns = Set<String>()
        if let trackID {
            guard var track = score.tracks.first(where: { $0.id == trackID }) else {
                throw ScoreError.invalid("Unknown review track \(trackID).")
            }
            track.mute = false
            track.solo = true
            mix.tracks = [track]
            returns = score.activeSendIDs
        } else {
            let solo = score.tracks.contains { $0.solo }
            mix.tracks.removeAll { $0.mute || (solo && !$0.solo) }
        }
        let preroll = min(score.ticksPerBar, score.tick(at: 8), range.lowerBound)
        let session = try await RenderSession(mix, start: range.lowerBound - preroll, cycling: false,
                                              rack: UnitRack(), offline: true, release: 0,
                                              end: range.upperBound, stemReturns: returns)
        let end = session.first.frames
        let count = session.time.frames(range.upperBound) - session.time.frames(range.lowerBound)
        let first = end - count
        guard first >= 0, count > 0,
              let clip = AVAudioPCMBuffer(pcmFormat: AudioGraph.format, frameCapacity: AVAudioFrameCount(count)),
              let output = clip.floatChannelData else { throw AudioFailure("Could not allocate a review clip.") }
        let buffer = try RenderSession.buffer()
        var nextUpdate = ContinuousClock.now + .seconds(1)
        while session.rendered < end {
            let offset = session.rendered
            guard try session.next(buffer, dry: true), let input = buffer.floatChannelData else {
                throw AudioFailure("Incomplete review render.")
            }
            let start = max(offset, first)
            let stop = min(session.rendered, end)
            if start < stop {
                for channel in 0..<2 {
                    output[channel].advanced(by: start - first).update(
                        from: input[channel].advanced(by: start - offset), count: stop - start)
                }
            }
            if let progress, ContinuousClock.now >= nextUpdate {
                progress(min(100, session.rendered * 100 / end))
                nextUpdate = .now + .seconds(1)
            }
        }
        clip.frameLength = AVAudioFrameCount(count)
        return Take(samples: clip, seconds: score.seconds(at: range.lowerBound)..<score.seconds(at: range.upperBound))
    }

    package static func read(_ source: URL, seconds: Range<Double>) throws -> Take {
        try Task.checkCancellation()
        guard source.isFileURL, source.pathExtension.lowercased() == "wav",
              seconds.lowerBound >= 0, seconds.upperBound.isFinite, !seconds.isEmpty,
              seconds.upperBound - seconds.lowerBound <= maxSeconds + 1e-9 else {
            throw ScoreError.invalid("Select up to 60 seconds in a PCM WAV file.")
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: source.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw ScoreError.invalid("Choose a regular RIFF WAV file.")
        }
        let audioBytes = try wavePayloadSize(source)
        let file = try AVAudioFile(forReading: source, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.fileFormat.streamDescription.pointee
        let rate = format.mSampleRate
        guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat == 0,
              [16, 24, 32].contains(format.mBitsPerChannel), (1...2).contains(format.mChannelsPerFrame),
              (8_000...192_000).contains(rate), format.mBytesPerFrame > 0,
              file.length > 0, audioBytes % Int(format.mBytesPerFrame) == 0,
              file.length == Int64(audioBytes / Int(format.mBytesPerFrame)) else {
            throw ScoreError.invalid("Use mono or stereo 16-, 24- or 32-bit integer PCM WAV at 8–192 kHz.")
        }
        guard let first = Int64(exactly: (seconds.lowerBound * rate).rounded()),
              let end = Int64(exactly: (seconds.upperBound * rate).rounded()),
              end > first, end <= file.length else {
            throw ScoreError.invalid("The source WAV must cover the entire review window.")
        }
        let frames = AVAudioFrameCount(end - first)
        guard let samples = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else {
            throw AudioFailure("Could not allocate a review clip.")
        }
        file.framePosition = first
        try file.read(into: samples, frameCount: frames)
        guard samples.frameLength == frames else { throw AudioFailure("Incomplete source WAV.") }
        return Take(samples: samples, seconds: seconds)
    }

    private static func wavePayloadSize(_ url: URL) throws -> Int {
        let invalid = ScoreError.invalid("The source must be a complete, uncompressed RIFF PCM WAV file.")
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        guard (44...UInt64(UInt32.max) + 8).contains(size) else { throw invalid }
        func read(_ offset: Int, _ count: Int) throws -> Data {
            try file.seek(toOffset: UInt64(offset))
            guard let data = try file.read(upToCount: count), data.count == count else { throw invalid }
            return data
        }
        func length(_ header: Data) -> Int {
            header.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self))) }
        }
        let header = try read(0, 12)
        guard header.starts(with: "RIFF".utf8), header.suffix(4).elementsEqual("WAVE".utf8),
              length(header) == Int(size) - 8 else { throw invalid }
        var offset = 12
        var chunks = 0
        var pcm = false
        var payload: Int?
        while offset < size {
            chunks += 1
            guard chunks <= 4_096 else { throw invalid }
            let chunk = try read(offset, 8)
            let count = length(chunk)
            offset += 8
            guard count <= Int(size) - offset else { throw invalid }
            if chunk.starts(with: "fmt ".utf8) {
                guard !pcm, count >= 16 else { throw invalid }
                let format = try read(offset, min(count, 40))
                let pcmID: [UInt8] = [1, 0, 0, 0, 0, 0, 16, 0, 128, 0, 0, 170, 0, 56, 155, 113]
                pcm = format.starts(with: [1, 0]) ||
                    (format.starts(with: [254, 255]) && format.dropFirst(24).elementsEqual(pcmID))
                guard pcm else { throw invalid }
            } else if chunk.starts(with: "data".utf8) {
                guard payload == nil, count > 0 else { throw invalid }
                payload = count
            }
            offset += count + count % 2
        }
        guard offset == size, pcm, let payload else { throw invalid }
        return payload
    }

    private static func decibels(_ value: Double) -> Double? {
        value > 0 ? 20 * log10(value) : nil
    }

    private struct Levels {
        var peak = 0.0
        var sum = 0.0
        var count = 0
        var clips = 0
        var rms: Double { sqrt(sum / Double(max(1, count))) }

        mutating func add(_ sample: Double) {
            peak = max(peak, abs(sample))
            sum += sample * sample
            count += 1
            if abs(sample) >= 1 { clips += 1 }
        }
    }

    private static func resample(_ source: AVAudioPCMBuffer, rate: Int, frames: Int) throws -> AVAudioPCMBuffer {
        if source.format.sampleRate == Double(rate) { return source }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: source.format.channelCount),
              let converter = AVAudioConverter(from: source.format, to: format),
              let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))
        else { throw AudioFailure("The review sample rate is unavailable.") }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        var provided = false
        var error: NSError?
        #sourceLocation(file: "Orchestra/ReviewAudio.resample", line: 1)
        let status = converter.convert(to: converted, error: &error) { _, state in
            guard !provided else { state.pointee = .endOfStream; return nil }
            provided = true
            state.pointee = .haveData
            return source
        }
        #sourceLocation()
        if let error { throw error }
        guard status != .error else { throw AudioFailure("Could not resample the review window.") }
        return converted
    }

    private struct Prepared {
        let side: String
        let seconds: Range<Double>
        let samples: [Float]
        var source = Levels()
        var levels = Levels()

        init(_ take: Take, side: String, rate: Int, frames: Int, channels: Int) throws {
            self.side = side
            seconds = take.seconds
            guard let input = take.samples.floatChannelData else { throw AudioFailure("Invalid review audio.") }
            for channel in 0..<Int(take.samples.format.channelCount) {
                for index in 0..<Int(take.samples.frameLength) {
                    source.add(Double(input[channel][index]))
                }
            }
            guard source.sum.isFinite else { throw AudioFailure("Nonfinite samples in the review audio.") }
            try Task.checkCancellation()
            let buffer = try resample(take.samples, rate: rate, frames: frames)
            guard let data = buffer.floatChannelData else { throw AudioFailure("Invalid review audio.") }
            let available = Int(buffer.frameLength)
            let oneSourceFrame = Int(ceil(Double(rate) / take.samples.format.sampleRate))
            guard available > 0, abs(available - frames) <= oneSourceFrame + 1 else {
                throw AudioFailure("Could not resample the complete review window.")
            }
            let left = data[0], right = data[Int(buffer.format.channelCount) - 1]
            let fade = min(rate / 500, frames / 4)
            var output: [Float] = []
            output.reserveCapacity(frames * channels)
            for i in 0..<min(available, frames) {
                let distance = min(i, frames - 1 - i)
                let gain = distance < fade ? Float(distance) / Float(fade) : 1
                if channels == 1 {
                    output.append((left[i] + right[i]) * 0.5 * gain)
                } else {
                    output.append(left[i] * gain)
                    output.append(right[i] * gain)
                }
            }
            if available < frames {
                output.append(contentsOf: repeatElement(0, count: (frames - available) * channels))
            }
            for sample in output { levels.add(Double(sample)) }
            guard levels.sum.isFinite else { throw AudioFailure("Nonfinite samples after audio conversion.") }
            samples = output
        }
    }

    package static func encode(_ original: Take, proposed: Take? = nil, order: Order = .ab,
                               stereo: Bool = false, match: Bool = true, compact: Bool = true,
                               independentWindows: Bool = false) throws -> Output {
        try Task.checkCancellation()
        if let proposed, !independentWindows, original.seconds != proposed.seconds {
            throw ScoreError.invalid("Both takes must cover the same time window.")
        }
        let comparison = proposed != nil
        let channels = stereo || !compact ? 2 : 1
        let limit = maxDuration(comparison: comparison, stereo: stereo, compact: compact)
        for take in [original, proposed].compactMap({ $0 }) {
            let duration = take.seconds.upperBound - take.seconds.lowerBound
            guard duration > 0, duration <= limit + 1e-9 else {
                throw ScoreError.invalid("Choose up to \(limit) seconds per take for this review.")
            }
        }
        let gapSeconds = comparison ? gap : 0
        func lengths(_ rate: Int) -> (first: Int, second: Int, total: Int) {
            func frames(_ take: Take) -> Int {
                let start = (take.seconds.lowerBound * Double(rate)).rounded()
                let end = (take.seconds.upperBound * Double(rate)).rounded()
                return max(1, Int(end - start))
            }
            let first = frames(original)
            let second = proposed.map(frames) ?? 0
            return (first, second, first + second + Int((gapSeconds * Double(rate)).rounded()))
        }
        guard let rate = [48_000, 24_000, 16_000, 12_000].first(where: {
            !compact || 44 + lengths($0).total * channels * 2 <= compactBytes
        }) else { throw ScoreError.invalid("Choose a shorter review window.") }
        let (first, second, total) = lengths(rate)
        var takes = [try Prepared(original, side: "a", rate: rate, frames: first, channels: channels)]
        if let proposed {
            takes.append(try Prepared(proposed, side: "b", rate: rate, frames: second, channels: channels))
            if order == .ba { takes.reverse() }
        }
        let quietest = takes.map(\.levels.rms).min() ?? 0
        let matched = comparison && match && quietest > pow(10, -90.0 / 20)
        let reason = !comparison ? "single" : !match ? "disabled" : matched ? "matched" : "silence"
        let gains = takes.map { matched ? quietest / $0.levels.rms : 1 }
        let peak = zip(takes, gains).map { $0.levels.peak * $1 }.max() ?? 0
        let guardGain = peak > ceiling ? ceiling / peak : 1
        var samples = [Int16](repeating: 0, count: total * channels)
        var segments: [Segment] = []
        var samplePeak = 0.0
        for (take, gain) in zip(takes, gains) {
            try Task.checkCancellation()
            let scale = gain * guardGain
            let frames = take.samples.count / channels
            let start = segments.isEmpty ? 0 : total - frames
            var delivered = Levels()
            for (index, sample) in take.samples.enumerated() {
                let value = Int16((Double(sample) * scale * 32768).rounded())
                delivered.add(Double(value) / 32768)
                samples[start * channels + index] = value.littleEndian
            }
            samplePeak = max(samplePeak, delivered.peak)
            segments.append(Segment(side: take.side,
                                    sourceStartSeconds: take.seconds.lowerBound, sourceEndSeconds: take.seconds.upperBound,
                                    startFrame: start, endFrame: start + frames,
                                    startSeconds: Double(start) / Double(rate), endSeconds: Double(start + frames) / Double(rate),
                                    duration: Double(frames) / Double(rate),
                                    sourcePeak: take.source.peak, sourcePeakDBFS: decibels(take.source.peak),
                                    sourceRMSDBFS: decibels(take.source.rms), clippedSamples: take.source.clips,
                                    rmsDBFS: decibels(take.levels.rms), gainDB: 20 * log10(scale),
                                    outputRMSDBFS: decibels(delivered.rms), outputPeakDBFS: decibels(delivered.peak)))
        }
        let stats = Stats(sampleRate: rate, channels: channels, frames: total, duration: Double(total) / Double(rate),
                          order: comparison ? order.rawValue : "a", gapSeconds: gapSeconds,
                          matchRequested: comparison && match, matched: matched, matchReason: reason,
                          samplePeak: samplePeak, peakDBFS: decibels(samplePeak),
                          clippedSamples: segments.reduce(0) { $0 + $1.clippedSamples }, segments: segments)
        return Output(wav: wave(samples, sampleRate: rate, channels: channels), stats: stats)
    }

    private static func wave(_ samples: [Int16], sampleRate: Int, channels: Int) -> Data {
        let bytes = samples.count * 2
        var data = Data(capacity: 44 + bytes)
        func append<T: FixedWidthInteger>(_ field: T) {
            withUnsafeBytes(of: field.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        append(UInt32(36 + bytes))
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(channels))
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * channels * 2))
        append(UInt16(channels * 2))
        append(UInt16(16))
        data.append(contentsOf: "data".utf8)
        append(UInt32(bytes))
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}
