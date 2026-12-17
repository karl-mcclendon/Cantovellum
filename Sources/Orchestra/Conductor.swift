import AVFoundation
import Combine
import ScoreCore

@MainActor public final class Conductor: ObservableObject {
    @Published public private(set) var isPlaying = false
    @Published public private(set) var isLoading = false
    @Published public private(set) var tick = 0
    @Published public private(set) var errorMessage: String?
    public let meter = MasterMeter()

    private let rack = UnitRack()
    private let player = Player()
    private var task: Task<Void, Never>?
    private var pendingInvalidation: Task<Void, Never>?
    private var score: Score?

    public init() {}

    deinit { task?.cancel() }

    public func play(_ score: Score, from tick: Int = 0) {
        self.score = score
        let start: Int
        if score.loopEnabled {
            start = tick >= score.loopStart && tick < score.loopEnd ? tick : score.loopStart
        } else {
            start = tick >= score.lengthTicks ? 0 : max(0, tick)
        }
        self.tick = start
        isLoading = true
        launch(score, from: start, audition: false)
    }

    public func stop() {
        task?.cancel()
        meter.display(MeterLevels())
        isPlaying = false
        isLoading = false
    }

    public func seek(to tick: Int) {
        if let score, isPlaying || isLoading {
            play(score, from: tick)
        } else {
            self.tick = max(0, tick)
        }
    }

    public func audition(_ track: Track, pitch: Int, velocity: Int = 90) {
        let context = score ?? Score(tracks: [track])
        let note = Note(pitch: pitch, start: min(tick, context.lengthTicks - 1), duration: 420,
                        velocity: max(1, min(velocity, 127)))
        audition(track, note: note, in: context)
    }

    public func audition(_ track: Track, note: Note, in score: Score) {
        guard !isPlaying, !isLoading, (0...127).contains(note.pitch),
              (0..<score.lengthTicks).contains(note.start) else { return }
        let excerpt = Audition.note(note, on: track, in: score)
        launch(excerpt, from: note.start, audition: true)
    }

    public func auditionPassage(_ track: Track, articulation: Articulation, in score: Score, pitch: Int = 72) {
        guard !isPlaying, !isLoading, (0...127).contains(pitch) else { return }
        let passage = Audition.passage(track, articulation: articulation, pitch: pitch, in: score, at: tick)
        launch(passage, from: 0, audition: true)
    }

    public func update(_ score: Score) {
        let previous = self.score
        self.score = score
        guard isPlaying || isLoading else { return }
        if !isLoading, previous?.samePerformance(as: score) == true {
            Task { await player.mix(score) }
        } else {
            play(score, from: tick)
        }
    }

    public func audioUnit(for track: Track, effectIndex: Int? = nil) async throws -> AVAudioUnit {
        await pendingInvalidation?.value
        try Task.checkCancellation()
        return try await rack.unit(track, effect: effectIndex)
    }

    public func invalidateAudioUnit(trackID: String, effectIndex: Int? = nil) {
        let previous = pendingInvalidation
        pendingInvalidation = Task { [rack] in
            await previous?.value
            await rack.invalidate(trackID: trackID, effect: effectIndex)
        }
        if let score, isPlaying || isLoading { play(score, from: tick) }
    }

    private func launch(_ score: Score, from start: Int, audition: Bool) {
        let previous = task
        previous?.cancel()
        meter.display(MeterLevels())
        errorMessage = nil
        task = Task { [weak self, player, rack, pendingInvalidation] in
            await previous?.value
            await pendingInvalidation?.value
            guard !Task.isCancelled else { return }
            do {
                try await player.run(score, start: start, audition: audition, rack: rack) { [weak self] position, levels in
                    guard !Task.isCancelled, let self else { return }
                    self.meter.display(levels)
                    guard !audition else { return }
                    if self.isLoading { self.isLoading = false }
                    if !self.isPlaying { self.isPlaying = true }
                    if position != self.tick { self.tick = position }
                }
                if !Task.isCancelled, !audition { self?.tick = score.lengthTicks }
            } catch {
                if !Task.isCancelled { self?.errorMessage = error.localizedDescription }
            }
            guard !Task.isCancelled else { return }
            self?.meter.display(MeterLevels())
            self?.isPlaying = false
            self?.isLoading = false
        }
    }
}

private extension Score {
    func samePerformance(as other: Score) -> Bool {
        guard tempo == other.tempo, numerator == other.numerator, denominator == other.denominator,
              bars == other.bars, loopStart == other.loopStart, loopEnd == other.loopEnd,
              loopEnabled == other.loopEnabled, tracks.count == other.tracks.count else { return false }
        return zip(tracks, other.tracks).allSatisfy { a, b in
            a.id == b.id && a.program == b.program && a.instrument == b.instrument && a.effects == b.effects
                && a.sound == b.sound
                && a.notes == b.notes && a.controls == b.controls
        }
    }
}

private actor Player {
    private var session: RenderSession?

    func mix(_ score: Score) {
        session?.graph.mix(score)
    }

    func run(_ score: Score, start: Int, audition: Bool, rack: UnitRack,
             progress: @MainActor @Sendable (Int, MeterLevels) -> Void) async throws {
        try score.validate()
        if !audition { await rack.discardUnused(score) }
        let session = try await RenderSession(score, start: start, cycling: score.loopEnabled, rack: rack,
                                              offline: false, release: audition ? 24_000 : MusicalTime.release,
                                              end: audition ? Audition.end(of: score) : nil)
        try Task.checkCancellation()
        self.session = session
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        defer {
            player.stop()
            engine.stop()
            self.session = nil
        }
        engine.attach(player)
        try engine.route(player, to: engine.mainMixerNode)
        try engine.start()

        var consumed = 0
        var finished = false
        var started = false
        var lastChange = ContinuousClock.now
        var lastDisplay: Int?
        var meter = MeterTimeline()
        while !Task.isCancelled {
            while !finished && session.rendered - consumed < 3 * AudioGraph.block {
                let buffer = try RenderSession.buffer()
                guard try session.next(buffer) else {
                    finished = true
                    break
                }
                meter.enqueue(session.block, at: session.rendered - Int(buffer.frameLength))
                player.enqueue(buffer)
            }
            if !started {
                try player.begin()
                started = true
                lastChange = .now
            }
            if let output = player.lastRenderTime, let position = player.playerTime(forNodeTime: output),
               position.sampleTime > consumed {
                consumed = Int(position.sampleTime)
                lastChange = .now
            }
            if finished && consumed >= session.rendered { break }
            if !engine.isRunning || lastChange.duration(to: .now) > .seconds(2) {
                throw AudioFailure("Audio output stopped. Check the selected output device, then resume playback.")
            }
            if lastDisplay == nil || consumed - (lastDisplay ?? 0) >= 960 {
                await progress(session.tick(at: consumed), meter.read(at: consumed))
                lastDisplay = consumed
            }
            try await Task.sleep(for: .milliseconds(6))
        }
    }
}

private extension AVAudioPlayerNode {
    func enqueue(_ buffer: AVAudioPCMBuffer) {
        scheduleBuffer(buffer, completionHandler: nil)
    }


    func begin() throws {
        #if compiler(>=6.4)
        if #available(macOS 27, *) { return try playAudio() }
        #endif
        play()
    }
}
