import AVFoundation
import Combine
import os
import ScoreCore

@MainActor public final class KeyboardPreview: ObservableObject {
    @Published public private(set) var isLoading = false
    @Published public private(set) var isReady = false
    @Published public private(set) var errorMessage: String?
    public let meter = MasterMeter()

    private var rack = UnitRack()
    private var setup: KeyboardSetup?
    private var input: KeyboardInput?
    private var task: Task<Void, Never>?

    public init() {}

    deinit {
        task?.cancel()
        Task { [rack] in await rack.cancelPreparation() }
    }

    public func press(_ pitch: Int, velocity: Int = 90, sound: SoundPreset, on part: Track,
                      articulation: Articulation, playbackTechnique: String? = nil,
                      tempo: Double = 120, at tick: Int = 0, auxes: [AuxChannel] = AuxChannel.defaults) {
        guard (0...127).contains(pitch) else { return }
        let key = KeyboardInput.Key(pitch: pitch, velocity: min(127, max(1, velocity)))
        var context = part
        context.notes = []
        let next = KeyboardSetup(sound: sound, part: context, articulation: articulation,
                                 playbackTechnique: playbackTechnique, tempo: tempo, tick: tick, auxes: auxes)
        if next == setup, let input {
            input.press(key)
            return
        }
        if let setup {
            stop(keepingInstrument: setup.part == context && setup.tick == tick && setup.sound.instrument == sound.instrument &&
                 setup.sound.mapping(for: .normal).trigger == sound.mapping(for: .normal).trigger)
        }
        let input = KeyboardInput(key)
        self.input = input
        setup = next
        isLoading = true
        errorMessage = nil
        task = Task { [weak self, rack, previous = task] in
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                try await KeyboardPlayer().run(next, input: input, rack: rack) { [weak self] levels in
                    guard !Task.isCancelled, let self else { return }
                    if !self.isReady {
                        self.isLoading = false
                        self.isReady = true
                    }
                    self.meter.display(levels)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.stop()
                self?.errorMessage = error.localizedDescription
            }
        }
    }

    public func release(_ pitch: Int) {
        input?.release(pitch)
    }

    public func stop(keepingInstrument: Bool = false) {
        task?.cancel()
        input = nil
        if !keepingInstrument || isLoading {
            setup = nil
            Task { [rack] in await rack.cancelPreparation() }
            rack = UnitRack()
            task = nil
        }
        isReady = false
        isLoading = false
        errorMessage = nil
        meter.display(MeterLevels())
    }
}

final class KeyboardInput: Sendable {
    struct Key: Sendable {
        let id = UUID()
        let pitch: Int
        let velocity: Int
        var released = false
    }

    private let latest: OSAllocatedUnfairLock<Key>
    let presses = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))

    init(_ key: Key) {
        latest = OSAllocatedUnfairLock(initialState: key)
        presses.continuation.yield()
    }

    var key: Key { latest.withLock { $0 } }

    func press(_ key: Key) {
        latest.withLock { $0 = key }
        presses.continuation.yield()
    }

    func release(_ pitch: Int) {
        latest.withLock { key in
            if key.pitch == pitch { key.released = true }
        }
    }
}

struct KeyboardSetup: Equatable, Sendable {
    let sound: SoundPreset
    let part: Track
    let articulation: Articulation
    let playbackTechnique: String?
    let tempo: Double
    let tick: Int
    var auxes = AuxChannel.defaults

    func prepare(_ key: KeyboardInput.Key) throws -> (Score, AuditionRange) {
        guard sound.instrument?.bypass != true else { throw AudioFailure("The instrument is bypassed.") }
        let range: AuditionRange
        if let playbackTechnique {
            guard let technique = sound.playableTechnique(id: playbackTechnique) else {
                throw AudioFailure("Verify the articulation and its Normal switch before playing.")
            }
            range = sound.auditionRange(for: technique)
        } else {
            range = sound.auditionRange(for: articulation)
        }
        try range.check(key.pitch)
        var track = part
        track.notes = []
        try track.applySound(sound)
        track.mute = false
        track.notes = [Note(pitch: key.pitch, duration: Score.ppq, velocity: key.velocity,
                            articulation: articulation, playbackTechnique: playbackTechnique)]
        let holdPedals = [64, 66, 69]
        track.controls = Audition.controls(on: part, at: tick).filter { !holdPedals.contains($0.number) }
        let score = Score(tempo: tempo, bars: 1, tracks: [track], auxes: auxes)
        try score.validate()
        return (score, range)
    }
}

private extension AuditionRange {
    func check(_ pitch: Int) throws {
        guard canPlay(pitch) else {
            if keyswitches.contains(pitch) { throw AudioFailure("MIDI key \(pitch) is reserved for a keyswitch.") }
            throw AudioFailure("MIDI key \(pitch) is outside this articulation’s range.")
        }
    }
}

struct KeyboardVoices {
    static let block = 256
    private let velocityOffset: Int
    private let gate: Int?
    private let interval: Int?
    private let plucked: Bool
    private let reset: SoundTrigger?
    private var releases: [UInt8: Int] = [:]
    private(set) var current: UUID?
    private var attack = 0
    private var repeatAt = 0
    private(set) var frame = 0
    private var lastEvent = 0
    private var opening: [Performance.Event]

    init(_ setup: KeyboardSetup, time: MusicalTime, first: Performance) {
        let note = Note(duration: Score.ppq, articulation: setup.articulation, playbackTechnique: setup.playbackTechnique)
        let map = PlaybackMap(setup.sound, notes: [note])
        let plan = NotePlayback(note, map: map)
        velocityOffset = setup.sound.effectiveMapping(for: setup.articulation).velocity
        let custom = setup.sound.mappings.contains { $0.written == setup.articulation && $0.trigger.kind != .unverified }
        gate = plan.duration < note.duration && (setup.articulation.isShort || custom) ? time.frames(plan.duration) : nil
        interval = plan.repeatTremolo ? time.frames(plan.attackInterval) : nil
        plucked = plan.plucked
        reset = map.reset.flatMap { plan.trigger?.selectsSameTechnique(as: $0) == true ? nil : $0 }
        opening = first.events.prefix { $0.frame < Self.block }.filter {
            $0.frame >= 0 && ($0.generated || $0.status == 0xb0)
        }
    }

    private func event(_ at: Int, _ status: UInt8, _ key: UInt8, _ value: UInt8 = 0,
                       generated: Bool = false) -> Performance.Event {
        .init(frame: at, track: 0, status: status, key: key, value: value,
              pizzicato: !generated && plucked, generated: generated)
    }

    mutating func next(_ key: KeyboardInput.Key, releaseFrames: Int = MusicalTime.release) -> [Performance.Event]? {
        let end = frame + Self.block
        let pitch = UInt8(key.pitch)
        let velocity = UInt8(clamping: min(127, max(1, key.velocity + velocityOffset)))
        var events = opening
        opening.removeAll()
        if current != key.id {
            current = key.id
            attack = frame
            for old in releases.keys {
                releases[old] = min(releases[old]!, frame + (old == pitch ? 0 : MusicalTime.sampleRate / 40))
            }
            if releases[pitch] != nil { events.append(event(frame, 0x80, pitch)) }
            releases[pitch] = gate.map { frame + $0 } ?? Int.max
            events.append(event(frame, 0x90, pitch, velocity))
            if let interval { repeatAt = frame + interval }
        }
        if let release = releases[pitch] {
            if key.released {
                let earliest = attack + MusicalTime.sampleRate * 3 / 20
                releases[pitch] = min(release, max(earliest, frame + Self.block))
            }
            if let interval, repeatAt < end, repeatAt < releases[pitch]! {
                events.append(event(repeatAt, 0x80, pitch))
                events.append(event(repeatAt, 0x90, pitch, velocity))
                repeatAt += interval
            }
        }
        for (pitch, release) in releases where release < end {
            events.append(event(release, 0x80, pitch))
            releases[pitch] = nil
        }
        if !events.isEmpty { lastEvent = end }
        if releases.isEmpty, frame - lastEvent >= releaseFrames { return nil }
        frame = end
        return events.sorted(by: Performance.inOrder)
    }

    func finish() -> [Performance.Event] {
        var events = releases.keys.map { event(frame, 0x80, $0) }
        if let reset {
            let number = UInt8(reset.number)
            let value = UInt8(reset.value)
            if reset.kind == .controller {
                events.append(event(frame, 0xb0, number, value, generated: true))
            } else {
                events.append(event(frame, 0x90, number, value, generated: true))
                events.append(event(frame + 1, 0x80, number, generated: true))
            }
        }
        return events
    }
}

private actor KeyboardPlayer {
    func run(_ setup: KeyboardSetup, input: KeyboardInput, rack: UnitRack,
             progress: @MainActor @Sendable (MeterLevels) -> Void) async throws {
        let (score, range) = try setup.prepare(input.key)
        let session = try await RenderSession(score, start: 0, cycling: false, rack: rack, offline: false)
        var voices = KeyboardVoices(setup, time: session.time, first: session.first)
        let scratch = try RenderSession.buffer()
        defer {
            var index = 0
            try? session.graph.render(voices.finish(), from: voices.frame, count: KeyboardVoices.block,
                                      eventIndex: &index, into: scratch)
        }
        for await _ in input.presses.stream {
            guard input.key.id != voices.current else { continue }
            try await PlaybackOutput.play(on: self, block: KeyboardVoices.block, render: { buffer in
                let key = input.key
                if voices.current != key.id { try range.check(key.pitch) }
                let frame = voices.frame
                guard let events = voices.next(key, releaseFrames: session.release) else { return nil }
                var index = 0
                try session.graph.render(events, from: frame, count: KeyboardVoices.block,
                                         eventIndex: &index, into: buffer)
                return MasterBlock.process(buffer, remaining: nil, countClips: false)
            }, progress: { _, levels in await progress(levels) })
            await progress(MeterLevels())
        }
    }
}
