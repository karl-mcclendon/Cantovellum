import AVFoundation
import ScoreCore

typealias FrozenParts = [String: FrozenPart]

struct StemKey: Equatable, Sendable {
    let track: Track
    let tempo: Double
    let numerator, denominator: Int
    let start, end: Int
    let loop: Range<Int>?

    init(_ source: Track, _ score: Score) {
        var dry = source
        dry.name = ""
        dry.clef = .treble
        dry.effects = []
        dry.solo = false
        dry.mute = false
        dry.pan = 0
        dry.reverb = 0
        dry.sends = [:]
        dry.volume = 1
        track = dry
        tempo = score.tempo
        numerator = score.numerator
        denominator = score.denominator
        start = score.loopEnabled && !score.loopIntro ? score.loopStart : 0
        end = score.loopEnabled ? score.loopEnd : score.lengthTicks
        loop = score.loopEnabled ? score.loopStart..<score.loopEnd : nil
    }
}

actor StemCache {
    static let liveLimit = max(2, Int(ProcessInfo.processInfo.physicalMemory / (4 * 1_024 * 1_024 * 1_024)))
    static let byteBudget = min(1_536 * 1_024 * 1_024, Int(ProcessInfo.processInfo.physicalMemory / 8))
    private static let bytesPerFrame = 2 * MemoryLayout<Float>.stride
    private var saved = FrozenParts()
    private var active: (key: StemKey, task: Task<Void, Error>)?
    private var revision = 0
    private let frameBudget: Int

    init(byteBudget: Int = StemCache.byteBudget) {
        frameBudget = byteBudget / Self.bytesPerFrame
    }

    nonisolated static func canFreeze(_ track: Track) -> Bool {
        guard let plugin = track.instrument, !plugin.bypass else { return false }
        return plugin.type == "aumu" && plugin.subtype == "Sant" && plugin.manufacturer == "SpFi"
    }

    nonisolated static func shouldFreeze(_ score: Score) -> Bool {
        score.tracks.lazy.filter(canFreeze).prefix(liveLimit + 1).count > liveLimit
    }

    nonisolated static func candidates(_ score: Score, byteBudget: Int = StemCache.byteBudget) -> Set<String> {
        guard shouldFreeze(score), (20...400).contains(score.tempo), (1...10_000).contains(score.bars),
              score.loopStart >= 0, score.loopStart < score.loopEnd, score.loopEnd <= score.lengthTicks else { return [] }
        let tracks = score.tracks.filter(canFreeze)
        let time = MusicalTime(score, cycling: score.loopEnabled)
        let start = score.loopEnabled && !score.loopIntro ? score.loopStart : 0
        let end = score.loopEnabled ? score.loopEnd : score.lengthTicks
        let cycle = time.loop.map { time.frames($0.count) } ?? 0
        let maximum = time.frames(end - start) + max(cycle + StemSpan.joinFrames, 2 * MusicalTime.release)
        var available = byteBudget / bytesPerFrame
        if maximum <= available / tracks.count { return Set(tracks.map(\.id)) }
        let sizes = tracks.map { track -> (frames: Int, id: String) in
            guard !track.notes.isEmpty else { return (0, track.id) }
            var earliest = end
            var last = 0
            var tied = false
            for note in track.notes {
                guard note.start >= 0, note.start < score.lengthTicks,
                      note.duration > 0, note.duration <= score.lengthTicks - note.start else { return (maximum, track.id) }
                earliest = min(earliest, note.start)
                last = max(last, note.start + 2 * note.duration)
                tied = tied || note.tieToNext
            }
            if tied { last += last - earliest }
            guard earliest < end && last > start else { return (0, track.id) }
            let span = StemSpan(StemKey(track, score), time: time, earliest: earliest, last: last)
            return (min(maximum, span.frames + 1), track.id)
        }.sorted { $0 < $1 }
        var ids = Set<String>()
        for (frames, id) in sizes where frames <= available {
            available -= frames
            ids.insert(id)
        }
        return ids
    }

    func ready(_ track: Track, in score: Score) -> Bool {
        saved[track.id]?.key == StemKey(track, score)
    }

    func parts() -> FrozenParts { saved }

    func invalidate(trackID: String) {
        revision += 1
        if active?.key.track.id == trackID { active?.task.cancel() }
        saved.removeValue(forKey: trackID)
    }

    func clear() {
        revision += 1
        active?.task.cancel()
        saved.removeAll()
    }

    func discardUnused(_ score: Score, candidates: Set<String>? = nil) {
        let ids = candidates ?? Self.candidates(score, byteBudget: frameBudget * Self.bytesPerFrame)
        guard !ids.isEmpty else { return clear() }
        let tracks = Dictionary(uniqueKeysWithValues: score.tracks.filter { ids.contains($0.id) }.map { ($0.id, $0) })
        func matches(_ key: StemKey) -> Bool {
            guard let track = tracks[key.track.id] else { return false }
            return key == StemKey(track, score)
        }
        if let active, !matches(active.key) { invalidate(trackID: active.key.track.id) }
        saved = saved.filter { matches($0.value.key) }
    }

    func freeze(_ track: Track, in score: Score) async throws {
        try Task.checkCancellation()
        let key = StemKey(track, score)
        let request = revision
        while let running = active {
            let result = await running.task.result
            try Task.checkCancellation()
            guard request == revision else { throw CancellationError() }
            if running.key == key, !running.task.isCancelled {
                try result.get()
                guard saved[track.id]?.key == key else { throw CancellationError() }
                return
            }
        }
        guard saved[track.id]?.key != key else { return }
        saved.removeValue(forKey: track.id)
        let available = frameBudget - saved.values.reduce(0) { $0 + $1.frames }
        let task = Task {
            defer { active = nil }
            try Task.checkCancellation()
            let part = try await FrozenPart.render(key, score: score, available: available)
            try Task.checkCancellation()
            saved[track.id] = part
        }
        active = (key, task)
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
        try Task.checkCancellation()
        guard saved[track.id]?.key == key else { throw CancellationError() }
    }
}

private struct StemSpan {
    static let joinFrames = MusicalTime.sampleRate / 4
    let start, end, release, first, repeated, join: Int
    var cycles: Bool { repeated > 0 }
    var frames: Int { first + repeated + join }

    init(_ key: StemKey, time: MusicalTime, earliest: Int, last: Int) {
        start = max(key.start, min(earliest - Score.ppq, key.loop?.lowerBound ?? earliest))
        let pedal = key.track.controls.contains { $0.number == 64 && $0.value >= 64 }
        let tail = time.ticks(MusicalTime.release * 2)
        if let loop = key.loop, pedal || last + tail >= loop.lowerBound {
            end = key.end
            repeated = time.frames(loop.count)
            release = 0
        } else {
            end = pedal ? key.end : min(key.end, last)
            repeated = 0
            release = min(MusicalTime.release * 2, time.frames(key.end - end) + MusicalTime.release)
        }
        first = time.frames(end - start) + release
        join = min(repeated, Self.joinFrames)
    }
}

final class FrozenPart: @unchecked Sendable {
    let key: StemKey
    private let firstFrame: Int
    private let repeatedFrame: Int
    private let repeatOffset: Int
    private let joinOffset: Int
    private let pcm: AVAudioPCMBuffer?
    var frames: Int { Int(pcm?.frameLength ?? 0) }

    private init(_ key: StemKey, first: Int = 0, repeated: Int = 0, offset: Int = 0, join: Int = 0,
                 pcm: AVAudioPCMBuffer? = nil) {
        self.key = key
        firstFrame = first
        repeatedFrame = repeated
        repeatOffset = offset
        joinOffset = join
        self.pcm = pcm
    }

    fileprivate static func render(_ key: StemKey, score: Score, available: Int) async throws -> FrozenPart {
        let plan = key.track.playbackPlan(in: key.start..<key.end)
        guard let earliest = plan.first?.start, let last = plan.map({ $0.start + $0.duration }).max() else {
            return FrozenPart(key)
        }
        let time = MusicalTime(score, cycling: score.loopEnabled)
        let span = StemSpan(key, time: time, earliest: earliest, last: last)
        let frames = span.frames
        guard frames > 0, frames <= available, frames <= Int(UInt32.max),
              let pcm = AVAudioPCMBuffer(pcmFormat: AudioGraph.format, frameCapacity: AVAudioFrameCount(frames)) else {
            throw AudioFailure("Could not allocate the instrument playback buffer.")
        }

        var single = score
        single.auxes = []
        single.tracks = [key.track]
        let rack = UnitRack()
        let session = try await withTaskCancellationHandler {
            try await RenderSession(single, start: span.start, cycling: span.cycles, rack: rack,
                                    offline: true, release: span.release, end: span.end)
        } onCancel: {
            Task { await rack.cancelPreparation() }
        }
        let block = try RenderSession.buffer()
        pcm.frameLength = pcm.frameCapacity
        while session.rendered < frames {
            let pos = session.rendered
            guard try session.next(block, dry: true) else { throw AudioFailure("Incomplete instrument preparation.") }
            for ch in 0..<2 {
                pcm.floatChannelData![ch].advanced(by: pos).update(from: block.floatChannelData![ch],
                                                                  count: min(frames - pos, Int(block.frameLength)))
            }
        }
        let repeated = key.loop.map { time.frames($0.lowerBound) } ?? 0
        let join = span.first + span.repeated
        if span.join > 1 {
            for ch in 0..<2 {
                let channel = pcm.floatChannelData![ch]
                for n in 0..<span.join {
                    let t = Float(n) / Float(span.join - 1)
                    let mix = t * t * (3 - 2 * t)
                    channel[join + n] += (channel[span.first + n] - channel[join + n]) * mix
                }
            }
        }
        return FrozenPart(key, first: time.frames(span.start), repeated: repeated,
                          offset: span.first, join: join, pcm: pcm)
    }

    func source(position: @escaping () -> (Int, Int)) -> AVAudioSourceNode {
        AVAudioSourceNode(format: AudioGraph.format) { [self] _, _, frames, list in
            let (frame, iteration) = position()
            let channels = UnsafeMutableAudioBufferListPointer(list)
            for ch in channels.indices {
                guard let raw = channels[ch].mData else { continue }
                let out = raw.assumingMemoryBound(to: Float.self)
                let count = Int(frames)
                out.update(repeating: 0, count: count)
                guard let data = pcm?.floatChannelData, ch < 2 else { continue }
                func copy(offset: Int, limit: Int) {
                    let first = max(0, -offset)
                    let end = min(count, limit - offset)
                    if first < end {
                        out.advanced(by: first).update(from: data[ch].advanced(by: offset + first), count: end - first)
                    }
                }
                if iteration == 0 {
                    copy(offset: frame - firstFrame, limit: repeatOffset)
                } else {
                    let local = frame - repeatedFrame
                    copy(offset: repeatOffset + local, limit: joinOffset)
                    if iteration > 1 { copy(offset: joinOffset + local, limit: self.frames) }
                }
            }
            return noErr
        }
    }
}
