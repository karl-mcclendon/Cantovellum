import AVFoundation
import Combine
import ScoreCore

@MainActor public final class Conductor: ObservableObject {
    @Published public private(set) var isPlaying = false
    @Published public private(set) var isLoading = false
    @Published public private(set) var loadingProgress: InstrumentLoadingProgress?
    @Published public private(set) var tick = 0
    @Published public private(set) var errorMessage: String?
    public let meter = MasterMeter()
    public let channelMeters = ChannelMeters()

    private var rack = UnitRack()
    private var previewRack = UnitRack()
    private var stems = StemCache()
    private let player = Player()
    private var task: Task<Void, Never>?
    private var pendingInvalidation: Task<Void, Never>?
    private var score: Score?
    private var preparing: Task<Void, Never>?
    private var plan: InstrumentPlan?
    private var activePart: PartResources?
    private struct PlanChanged: Error {}
    private var progress: InstrumentLoadingProgress?
    private var frozen = FrozenParts()
    private var queuedStart: Int?
    private var playbackEnd: Int?
    private(set) var prepared = false
    private let beforePreparing: (@Sendable (Track) async throws -> Void)?
    private let output: (@Sendable () async throws -> Void)?

    public init() {
        beforePreparing = nil
        output = nil
    }

    init(beforePreparing: @escaping @Sendable (Track) async throws -> Void,
         output: @escaping @Sendable () async throws -> Void) {
        self.beforePreparing = beforePreparing
        self.output = output
    }

    deinit {
        task?.cancel()
        preparing?.cancel()
        Task { [rack, previewRack, stems] in
            await rack.cancelPreparation()
            await previewRack.cancelPreparation()
            await stems.clear()
        }
    }

    public func reset() {
        discardPlan()
        stop()
        preparing = nil
        Task { [rack, previewRack, stems] in
            await rack.cancelPreparation()
            await previewRack.cancelPreparation()
            await stems.clear()
        }
        rack = UnitRack()
        previewRack = UnitRack()
        stems = StemCache()
        pendingInvalidation = nil
        score = nil
        tick = 0
        errorMessage = nil
    }

    public func preload(_ score: Score, allowing: (Plugin) -> Bool = { _ in true }) {
        guard !isPlaying, !isLoading else { return }
        self.score = score
        prepare(score, plan: InstrumentPlan(score, allowing: allowing))
    }

    private func discardPlan() {
        preparing?.cancel()
        plan = nil
        activePart = nil
        prepared = false
        progress = nil
        frozen.removeAll()
    }

    private func prepare(_ score: Score, plan request: InstrumentPlan) {
        guard request != plan else { return }
        if let activePart, request.parts.contains(activePart) {
            plan = request
            return
        }
        let prior = preparing
        discardPlan()
        plan = request
        progress = .init(completed: 0, total: request.parts.count, name: score.tracks.first?.name ?? "")
        preparing = Task { [weak self, rack, stems, beforePreparing, pendingInvalidation] in
            await prior?.value
            await pendingInvalidation?.value
            guard !Task.isCancelled else { return }
            do {
                let result = try await rack.prepare(score, plan: request, stems: stems, before: beforePreparing) {
                    [weak self] value, part in
                    guard !Task.isCancelled, let self else { throw CancellationError() }
                    guard self.plan == request else { throw PlanChanged() }
                    self.activePart = part
                    self.progress = value
                    if self.queuedStart != nil { self.loadingProgress = value }
                }
                guard !Task.isCancelled, let self else { return }
                self.frozen = result
                self.prepared = request.complete
                self.preparing = nil
                if let start = self.queuedStart, let score = self.score {
                    self.queuedStart = nil
                    self.launch(score, from: start, audition: false)
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.preparing = nil
                self.activePart = nil
                if error is PlanChanged, let next = self.plan, let score = self.score {
                    self.plan = nil
                    self.prepare(score, plan: next)
                    return
                }
                if self.plan?.exceedsBackgroundLimit != true { self.plan = nil }
                if self.queuedStart != nil {
                    self.stop()
                    self.errorMessage = (error as? PlaybackIssue)?.message(in: score) ?? error.localizedDescription
                }
            }
        }
    }

    public func play(_ score: Score, from tick: Int = 0, until end: Int? = nil) {
        task?.cancel()
        clearMeters()
        self.score = score
        let start = score.playbackStart(from: tick)
        playbackEnd = score.loopEnabled ? nil : end.map { min(score.lengthTicks, max(start + 1, $0)) }
        errorMessage = nil
        isLoading = true
        prepare(score, plan: InstrumentPlan(score, foreground: true, allowing: { _ in true }))
        if prepared {
            queuedStart = nil
            launch(score, from: start, audition: false)
        } else {
            isPlaying = false
            queuedStart = start
            loadingProgress = progress
        }
    }

    public func stop() {
        task?.cancel()
        queuedStart = nil
        finishPlayback()
    }

    private func finishPlayback() {
        loadingProgress = nil
        clearMeters()
        isPlaying = false
        isLoading = false
        if plan?.exceedsBackgroundLimit == true, let score { preload(score) }
    }

    private func clearMeters() {
        meter.display(MeterLevels())
        channelMeters.display([:])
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

    public func auditionPassage(_ track: Track, articulation: Articulation, in score: Score,
                                pitch: Int = 72, playbackTechnique: String? = nil) {
        guard !isPlaying, !isLoading, (0...127).contains(pitch) else { return }
        let passage = Audition.passage(track, articulation: articulation, pitch: pitch, in: score,
                                       at: tick, playbackTechnique: playbackTechnique)
        launch(passage, from: 0, audition: true)
    }

    public func update(_ score: Score) {
        let previous = self.score
        self.score = score
        guard isPlaying || isLoading else { return }
        if !isLoading, previous?.samePerformance(as: score) == true {
            Task {
                if await player.mix(score) == false, isPlaying, self.score == score {
                    play(score, from: tick)
                }
            }
        } else {
            play(score, from: queuedStart ?? tick)
        }
    }

    public func audioUnit(for track: Track, effectIndex: Int? = nil) async throws -> AVAudioUnit {
        await pendingInvalidation?.value
        try Task.checkCancellation()
        let current = rack
        let unit = try await current.unit(track, effect: effectIndex, editing: true)
        try Task.checkCancellation()
        guard current === rack else { throw CancellationError() }
        return unit
    }

    public func invalidateAudioUnit(trackID: String, effectIndex: Int? = nil) {
        let releasePreview = effectIndex != nil && needsPreviewRack(trackID)
        discardPlan()
        let previous = pendingInvalidation
        pendingInvalidation = Task { [rack, previewRack, stems] in
            await previous?.value
            await rack.invalidate(trackID: trackID, effect: effectIndex)
            await previewRack.invalidate(trackID: trackID, effect: effectIndex)
            if releasePreview { await rack.releaseInactiveInstrument(trackID: trackID) }
            if effectIndex == nil { await stems.invalidate(trackID: trackID) }
        }
        if let score, isPlaying || isLoading { play(score, from: queuedStart ?? tick) }
    }

    private func needsPreviewRack(_ id: String) -> Bool {
        guard let track = score?.tracks.first(where: { $0.id == id }), let score else { return false }
        return StemCache.canFreeze(track) && StemCache.shouldFreeze(score)
    }

    private func launch(_ score: Score, from start: Int, audition: Bool) {
        let end = audition ? Audition.end(of: score) : playbackEnd
        let previous = task
        previous?.cancel()
        clearMeters()
        errorMessage = nil
        let changedSound = audition && score.tracks.contains { track in
            guard let original = self.score?.tracks.first(where: { $0.id == track.id }) else { return true }
            return original.instrument != track.instrument || original.effects != track.effects ||
                original.program != track.program || original.playbackSound.isDrumKit != track.playbackSound.isDrumKit
        }
        let limited = audition ? score.tracks.first(where: { needsPreviewRack($0.id) })?.id : nil
        let parts = audition ? FrozenParts() : frozen
        task = Task { [weak self, player, rack, previewRack, pendingInvalidation, output] in
            await previous?.value
            await pendingInvalidation?.value
            guard !Task.isCancelled else { return }
            do {
                var preview = changedSound
                if !preview, let limited { preview = await !rack.editing(limited) }
                if preview { await previewRack.discardUnused(score) }
                else { await previewRack.cancelPreparation() }
                try await player.run(score, start: start, end: end, audition: audition, rack: preview ? previewRack : rack, frozen: parts,
                                     output: output) { [weak self] position, levels, channels in
                    guard !Task.isCancelled, let self else { return }
                    self.meter.display(levels)
                    self.channelMeters.display(channels)
                    guard !audition else { return }
                    if self.loadingProgress != nil { self.loadingProgress = nil }
                    if self.isLoading { self.isLoading = false }
                    if !self.isPlaying { self.isPlaying = true }
                    if position != self.tick { self.tick = position }
                }
                if !Task.isCancelled, !audition { self?.tick = end ?? score.lengthTicks }
            } catch {
                if !Task.isCancelled {
                    self?.errorMessage = (error as? PlaybackIssue)?.message(in: score) ?? error.localizedDescription
                }
            }
            guard !Task.isCancelled else { return }
            self?.finishPlayback()
        }
    }
}

extension Score {
    func playbackStart(from tick: Int) -> Int {
        guard loopEnabled else { return tick >= lengthTicks ? 0 : max(0, tick) }
        if tick >= loopEnd { return loopStart }
        return max(loopIntro ? 0 : loopStart, tick)
    }

    fileprivate func samePerformance(as other: Score) -> Bool {
        guard tempo == other.tempo, numerator == other.numerator, denominator == other.denominator,
              bars == other.bars, loopStart == other.loopStart, loopEnd == other.loopEnd,
              loopEnabled == other.loopEnabled, loopIntro == other.loopIntro,
              tracks.count == other.tracks.count, auxes.count == other.auxes.count else { return false }
        for (a, b) in zip(auxes, other.auxes) {
            guard a.id == b.id, a.effects == b.effects, a.space == b.space, a.customImpulse == b.customImpulse,
                  a.preDelay == b.preDelay, a.decay == b.decay, a.lowCut == b.lowCut, a.highCut == b.highCut
            else { return false }
        }
        return zip(tracks, other.tracks).allSatisfy { a, b in
            a.id == b.id && a.program == b.program && a.instrument == b.instrument && a.effects == b.effects
                && a.sound == b.sound
                && a.notes == b.notes && a.controls == b.controls
        }
    }
}

private actor Player {
    private var session: RenderSession?

    func mix(_ score: Score) -> Bool {
        guard let session else { return true }
        guard !session.graph.requiresRouting(score) else { return false }
        session.graph.mix(score)
        return true
    }

    func run(_ score: Score, start: Int, end: Int?, audition: Bool, rack: UnitRack, frozen: FrozenParts,
             output: (@Sendable () async throws -> Void)?,
             progress: @MainActor @Sendable (Int, MeterLevels, [String: MeterLevels]) -> Void) async throws {
        try score.validate()
        if !audition { await rack.discardUnused(score) }
        let session = try await RenderSession(score, start: start, cycling: score.loopEnabled, rack: rack,
                                              offline: false, release: audition ? 24_000 : MusicalTime.release,
                                              end: end, frozen: frozen, meterChannels: true)
        try Task.checkCancellation()
        self.session = session
        defer { self.session = nil }
        if let output {
            await progress(start, MeterLevels(), [:])
            try await output()
            return
        }
        try await PlaybackOutput.play(on: self, block: AudioGraph.block, render: { buffer in
            let frame = session.rendered
            guard try session.next(buffer) else { return nil }
            session.graph.enqueueMeters(at: frame)
            return session.block
        }, progress: { consumed, levels in
            await progress(session.tick(at: consumed), levels, session.graph.channelLevels(at: consumed))
        })
    }
}

enum PlaybackOutput {
    static func play(on playerActor: isolated any Actor, block: Int,
                     render: (AVAudioPCMBuffer) throws -> MasterBlock?,
                     progress: (Int, MeterLevels) async -> Void) async throws {
        try Task.checkCancellation()
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        defer {
            player.stop()
            engine.stop()
        }
        engine.attach(player)
        try engine.route(player, to: engine.mainMixerNode)
        try engine.start()

        var consumed = 0
        var rendered = 0
        var finished = false
        var started = false
        var lastChange = ContinuousClock.now
        var lastDisplay: Int?
        var meter = MeterTimeline()
        while !Task.isCancelled {
            while !finished && rendered - consumed < 3 * block {
                try Task.checkCancellation()
                let buffer = try RenderSession.buffer()
                guard let levels = try render(buffer) else {
                    finished = true
                    break
                }
                meter.enqueue(levels, at: rendered)
                rendered += Int(buffer.frameLength)
                player.enqueue(buffer)
            }
            if !started {
                try Task.checkCancellation()
                try player.begin()
                started = true
                lastChange = .now
            }
            if let output = player.lastRenderTime, output.isSampleTimeValid || output.isHostTimeValid,
               let position = player.playerTime(forNodeTime: output),
               position.sampleTime > consumed {
                consumed = Int(position.sampleTime)
                lastChange = .now
            }
            if finished && consumed >= rendered { break }
            if !engine.isRunning || lastChange.duration(to: .now) > .seconds(2) {
                throw AudioFailure("Audio output stopped. Check the selected output device, then resume playback.")
            }
            if lastDisplay == nil || consumed - (lastDisplay ?? 0) >= 960 {
                await progress(consumed, meter.read(at: consumed))
                lastDisplay = consumed
            }
            try await Task.sleep(for: block < AudioGraph.block ? .milliseconds(2) : .milliseconds(6))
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
