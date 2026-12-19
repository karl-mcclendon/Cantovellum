import AVFoundation
import ScoreCore

public enum MixOutput: Equatable, Sendable {
    case mix
    case dry
    case wet
    case aux(String)

    func includes(_ aux: AuxChannel, in score: Score) -> Bool {
        switch self {
        case .dry: return false
        case .aux(let id): return id == aux.id
        case .mix, .wet: return !aux.mute && (aux.solo || !score.auxes.contains(where: \.solo))
        }
    }
}

final class RenderSession {
    let graph: AudioGraph
    let time: MusicalTime
    let first: Performance
    let cycle: Performance?
    private let instrumentRelease: Int
    var release: Int { instrumentRelease + graph.tailFrames }
    private(set) var rendered = 0
    private(set) var block = MasterBlock()
    var blockPeak: Float { max(block.left.peak, block.right.peak) }
    var blockClippedSamples: Int { block.clippedSamples }
    private var frame = 0
    private var eventIndex = 0
    private var iteration = 0

    init(_ score: Score, start: Int, cycling: Bool, rack: UnitRack, offline: Bool,
         release: Int = MusicalTime.release, end: Int? = nil, frozen: FrozenParts = .init(),
         output: MixOutput = .mix, stemReturns: Set<String> = [], meterChannels: Bool = false) async throws {
        let time = MusicalTime(score, cycling: cycling)
        self.time = time
        let range = start..<(time.loop?.upperBound ?? end ?? score.lengthTicks)
        let first = try Performance(score.tracks, range: range, time: time)
        let opening: Performance
        if let loop = time.loop {
            let repeated = try range == loop ? first : Performance(score.tracks, range: loop, time: time)
            let prepared = repeated.preparing(repeated)
            opening = range == loop ? prepared : first.preparing(repeated)
            cycle = prepared
        } else {
            opening = first
            cycle = nil
        }
        let preparation = cycle.flatMap { $0.range.lowerBound < start ? $0 : nil } ?? opening
        graph = try await AudioGraph(score, performance: preparation, time: time, rack: rack, offline: offline,
                                     frozen: frozen, output: output, stemReturns: stemReturns, meterChannels: meterChannels)
        instrumentRelease = release
        self.first = opening.primingBBCDynamics(on: graph.bbcTracks)
        if let earliest = self.first.events.first?.frame, earliest < 0 {
            let scratch = try Self.buffer()
            var leading = earliest
            while leading < 0 {
                try Task.checkCancellation()
                let count = min(AudioGraph.block, -leading)
                try graph.render(self.first, from: leading, count: count, eventIndex: &eventIndex, into: scratch)
                leading += count
            }
        }
    }

    func tick(at sample: Int) -> Int {
        if let cycle, sample >= first.frames {
            return cycle.range.lowerBound + time.ticks((sample - first.frames) % cycle.frames)
        }
        if sample >= first.frames { return first.range.upperBound }
        return first.range.lowerBound + time.ticks(max(0, sample))
    }

    static func buffer() throws -> AVAudioPCMBuffer {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: AudioGraph.format, frameCapacity: AVAudioFrameCount(AudioGraph.block))
            else { throw AudioFailure("Could not allocate an audio buffer.") }
        return buffer
    }

    func next(_ buffer: AVAudioPCMBuffer, measure: Bool = false, dry: Bool = false) throws -> Bool {
        try Task.checkCancellation()
        let performance = iteration > 0 ? cycle! : first
        let remaining = performance.frames + (cycle == nil ? release : 0) - frame
        let count = min(AudioGraph.block, remaining)
        guard count > 0 else { return false }
        try graph.render(performance, from: frame, count: count, iteration: iteration, eventIndex: &eventIndex,
                         into: buffer)
        if !dry { block = MasterBlock.process(buffer, remaining: cycle == nil ? remaining : nil, countClips: measure) }
        frame += count
        rendered += count
        if let cycle, frame == performance.frames {
            iteration += 1
            frame = 0
            eventIndex = cycle.events.prefix { $0.frame < 0 }.count
        }
        return true
    }
}

public struct RenderStats: Codable, Equatable, Sendable {
    public let duration: Double
    public let samplePeak: Double
    public let peakDBFS: Double?
    public let clippedSamples: Int
}

public enum Mixdown {
    @discardableResult
    public static func render(_ score: Score, to url: URL, trackID: String? = nil,
                              loop: Bool = false, output: MixOutput = .mix,
                              format: BounceFormat? = nil, progress: ((Int) -> Void)? = nil) async throws -> RenderStats {
        let format = try BounceFormat.resolve(format, for: url)
        let encoder = format == .mp3 ? try MP3Encoder.required() : nil
        try score.validate()
        if case .aux(let id) = output, !score.auxes.contains(where: { $0.id == id }) {
            throw AudioFailure("The selected auxiliary channel does not exist.")
        }
        var mix = score
        var stemReturns = Set<String>()
        if let trackID {
            guard var track = score.tracks.first(where: { $0.id == trackID }) else {
                throw AudioFailure("The selected stem does not exist.")
            }
            track.mute = false
            track.solo = true
            mix.tracks = [track]
            stemReturns = score.activeSendIDs
        } else {
            let solo = score.tracks.contains { $0.solo }
            mix.tracks.removeAll { $0.mute || (solo && !$0.solo) }
        }
        let duration = loop ? score.loopEnd - score.loopStart : score.lengthTicks
        let time = MusicalTime(score, cycling: loop)
        guard time.frames(duration) <= MusicalTime.sampleRate * 3600 else {
            throw AudioFailure("Audio export supports up to one hour per render.")
        }

        let session = try await RenderSession(mix, start: loop ? score.loopStart : 0, cycling: loop,
                                              rack: UnitRack(), offline: true, output: output, stemReturns: stemReturns)
        let folder = url.deletingLastPathComponent().appendingPathComponent(".bounce-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let temporary = folder.appendingPathComponent("bounce." + format.fileExtension)
        let recording = encoder == nil ? temporary : folder.appendingPathComponent("mix.wav")
        let stats = try autoreleasepool { try write(session, to: recording, format: format, progress: progress) }
        if let encoder { try await encoder.encode(recording, to: temporary) }
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: url)
        }
        return stats
    }

    private static func write(_ session: RenderSession, to url: URL, format: BounceFormat,
                              progress: ((Int) -> Void)?) throws -> RenderStats {
        let file = try AVAudioFile(forWriting: url, settings: format.recordingSettings)
        let buffer = try RenderSession.buffer()
        var frames = session.first.frames + session.release
        if let cycle = session.cycle {
            frames = cycle.frames
            let passes = max(1, (session.release + frames - 1) / frames)
            while session.rendered < frames * passes {
                _ = try session.next(buffer)
            }
        }
        let end = session.rendered + frames
        var peak: Double = 0
        var clipped = 0
        var nextUpdate = ContinuousClock.now + .seconds(1)
        while session.rendered < end {
            guard try session.next(buffer, measure: true) else { throw AudioFailure("Incomplete audio render.") }
            try file.write(from: buffer)
            peak = max(peak, Double(session.blockPeak))
            clipped += session.blockClippedSamples
            if let progress, ContinuousClock.now >= nextUpdate {
                progress((frames - (end - session.rendered)) * 100 / frames)
                nextUpdate = .now + .seconds(1)
            }
        }
        return RenderStats(duration: Double(frames) / Double(MusicalTime.sampleRate), samplePeak: peak,
                           peakDBFS: peak > 0 ? 20 * log10(peak) : nil, clippedSamples: clipped)
    }
}
