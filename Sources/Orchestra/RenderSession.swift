import AVFoundation
import ScoreCore

final class RenderSession {
    let graph: AudioGraph
    let time: MusicalTime
    let first: Performance
    let cycle: Performance?
    let release: Int
    private(set) var rendered = 0
    private(set) var block = MasterBlock()
    var blockPeak: Float { max(block.left.peak, block.right.peak) }
    var blockClippedSamples: Int { block.clippedSamples }
    private var frame = 0
    private var eventIndex = 0
    private var repeating = false

    init(_ score: Score, start: Int, cycling: Bool, rack: UnitRack, offline: Bool,
         release: Int = MusicalTime.release, end: Int? = nil) async throws {
        let time = MusicalTime(score, cycling: cycling)
        self.time = time
        self.release = release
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
        graph = try await AudioGraph(score, time: time, rack: rack, offline: offline)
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

    func next(_ buffer: AVAudioPCMBuffer, measure: Bool = false) throws -> Bool {
        try Task.checkCancellation()
        let performance = repeating ? cycle! : first
        let remaining = performance.frames + (cycle == nil ? release : 0) - frame
        let count = min(AudioGraph.block, remaining)
        guard count > 0 else { return false }
        try graph.render(performance, from: frame, count: count, eventIndex: &eventIndex, into: buffer)
        block = MasterBlock.process(buffer, remaining: cycle == nil ? remaining : nil, countClips: measure)
        frame += count
        rendered += count
        if let cycle, frame == performance.frames {
            repeating = true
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
                              loop: Bool = false) async throws -> RenderStats {
        try score.validate()
        var mix = score
        if let trackID {
            guard var track = score.tracks.first(where: { $0.id == trackID }) else {
                throw AudioFailure("The selected stem does not exist.")
            }
            track.mute = false
            track.solo = true
            mix.tracks = [track]
        } else {
            let solo = score.tracks.contains { $0.solo }
            mix.tracks.removeAll { $0.mute || (solo && !$0.solo) }
        }
        let duration = loop ? score.loopEnd - score.loopStart : score.lengthTicks
        let time = MusicalTime(score, cycling: loop)
        guard time.frames(duration) <= MusicalTime.sampleRate * 3600 else {
            throw AudioFailure("WAV export supports up to one hour per render.")
        }

        let session = try await RenderSession(mix, start: loop ? score.loopStart : 0, cycling: loop,
                                              rack: UnitRack(), offline: true)
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let stats = try write(session, to: temporary)
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: url)
        }
        return stats
    }

    private static func write(_ session: RenderSession, to url: URL) throws -> RenderStats {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: MusicalTime.sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let buffer = try RenderSession.buffer()
        var frames = session.first.frames + session.release
        if let cycle = session.cycle {
            frames = cycle.frames
            let passes = min(32, max(1, (MusicalTime.release + frames - 1) / frames))
            while session.rendered < frames * passes {
                _ = try session.next(buffer)
            }
        }
        let end = session.rendered + frames
        var peak: Double = 0
        var clipped = 0
        while session.rendered < end {
            guard try session.next(buffer, measure: true) else { throw AudioFailure("Incomplete WAV render.") }
            try file.write(from: buffer)
            peak = max(peak, Double(session.blockPeak))
            clipped += session.blockClippedSamples
        }
        return RenderStats(duration: Double(frames) / Double(MusicalTime.sampleRate), samplePeak: peak,
                           peakDBFS: peak > 0 ? 20 * log10(peak) : nil, clippedSamples: clipped)
    }
}
