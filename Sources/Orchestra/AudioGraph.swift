import AVFoundation
import ScoreCore

private let samplerLifecycleLock = NSLock()

private final class AudioUnitOwner {
    private final class Storage: @unchecked Sendable {
        var unit: AVAudioUnit?
    }

    private let storage = Storage()
    var unit: AVAudioUnit { storage.unit! }

    init(_ unit: AVAudioUnit) {
        storage.unit = unit
    }

    deinit {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [storage] in storage.unit = nil }
        }
    }
}

actor UnitRack {
    private struct Slot: Hashable {
        let track: String
        let effect: Int?
    }

    private struct Entry {
        let plugin: Plugin
        let task: Task<AudioUnitOwner, Error>
        var editing: Bool
    }

    private var entries: [Slot: Entry] = [:]
    private var samplers: [SamplerKey: (owner: AudioUnitOwner, preloaded: Bool)] = [:]
    var preparedParts: [String: PartResources] = [:]

    private struct SamplerKey: Hashable {
        let track: String
        let program: Int
        let drums: Bool
        let pluck: Bool

        init(_ track: Track, pluck: Bool) {
            self.track = track.id
            self.pluck = pluck
            program = pluck ? 45 : track.program
            drums = !pluck && track.playbackSound.isDrumKit
        }
    }

    func sampler(_ track: Track, pluck: Bool = false, preloading: Bool = false) throws -> AVAudioUnit {
        try Task.checkCancellation()
        let key = SamplerKey(track, pluck: pluck)
        let cached = samplers[key]
        if let cached, preloading || cached.preloaded {
            if !preloading { samplers[key]?.preloaded = false }
            return cached.owner.unit
        }
        let owner = cached?.owner ?? AudioUnitOwner(AVAudioUnitSampler())
        guard let sampler = owner.unit as? AVAudioUnitSampler, sampler.engine == nil else {
            throw AudioFailure("The built-in sampler for \(track.name) is busy.")
        }
        let bank = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
        let bankMSB = key.drums ? kAUSampler_DefaultPercussionBankMSB : kAUSampler_DefaultMelodicBankMSB
        try samplerLifecycleLock.withLock {
            try sampler.loadSoundBankInstrument(at: bank, program: UInt8(key.drums ? 0 : key.program),
                                                bankMSB: UInt8(bankMSB), bankLSB: 0)
        }
        samplers[key] = (owner, preloading)
        return sampler
    }

    func unit(_ track: Track, effect: Int? = nil, renderRange: Range<Int>? = nil,
              editing: Bool = false) async throws -> AVAudioUnit {
        try Task.checkCancellation()
        let plugin: Plugin
        if let index = effect {
            guard track.effects.indices.contains(index), ["aufx", "aumf"].contains(track.effects[index].type) else {
                throw AudioFailure("Select an Audio Unit effect on \(track.name).")
            }
            plugin = track.effects[index]
        } else {
            guard let instrument = track.instrument, instrument.type == "aumu" else {
                throw AudioFailure("Select an Audio Unit instrument on \(track.name).")
            }
            plugin = instrument
        }
        let slot = Slot(track: track.id, effect: effect)
        if let cached = entries[slot], cached.plugin == plugin {
            if editing { entries[slot]?.editing = true }
            return try await cached.task.value.unit
        }
        entries[slot]?.task.cancel()
        let task = Task {
            try Task.checkCancellation()
            let owner = AudioUnitOwner(try await AUHost.makeUnit(plugin, forRendering: renderRange != nil))
            if let renderRange { try await AUHost.prepareSamples(in: owner.unit, for: track, range: renderRange) }
            return owner
        }
        entries[slot] = Entry(plugin: plugin, task: task, editing: editing)
        do {
            return try await task.value.unit
        } catch {
            if entries[slot]?.task == task { entries.removeValue(forKey: slot) }
            throw error
        }
    }

    func invalidate(trackID: String, effect: Int?) {
        entries.removeValue(forKey: Slot(track: trackID, effect: effect))?.task.cancel()
        preparedParts[trackID] = nil
    }

    func editing(_ trackID: String) -> Bool {
        entries.contains { $0.key.track == trackID && $0.value.editing }
    }

    func releaseInactiveInstrument(trackID: String) {
        guard entries[Slot(track: trackID, effect: nil)] != nil, !editing(trackID) else { return }
        invalidate(trackID: trackID, effect: nil)
    }

    func cancelPreparation() {
        for entry in entries.values { entry.task.cancel() }
        entries.removeAll()
        samplers.removeAll()
        preparedParts.removeAll()
    }

    func discardUnused(_ score: Score) {
        let sources = score.tracks + score.auxes.map(\.effectTrack)
        let tracks = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0) })
        samplers = samplers.filter { key, _ in
            guard let track = tracks[key.track], track.builtIn else { return false }
            return key == SamplerKey(track, pluck: key.pluck)
        }
        for (slot, entry) in entries {
            let selected = tracks[slot.track].flatMap { track -> Plugin? in
                guard let i = slot.effect else { return track.instrument }
                return track.effects.indices.contains(i) ? track.effects[i] : nil
            }
            if selected != entry.plugin {
                invalidate(trackID: slot.track, effect: slot.effect)
            }
        }
        preparedParts = preparedParts.filter { tracks[$0.key] != nil }
    }
}

private final class HostTime {
    let time: MusicalTime
    var frame = 0
    var iteration = 0
    var changed = true

    init(_ time: MusicalTime) {
        self.time = time
    }

    func configure(_ unit: AUAudioUnit, offline: Bool) {
        unit.isRenderingOffline = offline
        unit.musicalContextBlock = { [self] tempo, top, bottom, position, offset, downbeat in
            let framesPerBeat = time.framesPerTick * Double(Score.ppq)
            let beat = Double(frame) / framesPerBeat
            let beatsPerBar = 4 * Double(time.numerator) / Double(time.denominator)
            tempo?.pointee = time.tempo
            top?.pointee = Double(time.numerator)
            bottom?.pointee = time.denominator
            position?.pointee = beat
            offset?.pointee = Int(((ceil(beat) - beat) * framesPerBeat).rounded())
            downbeat?.pointee = floor(beat / beatsPerBar) * beatsPerBar
            return true
        }
        unit.transportStateBlock = { [self] flags, position, start, end in
            var state: AUHostTransportStateFlags = [.moving]
            if changed { state.insert(.changed) }
            if let loop = time.loop {
                state.insert(.cycling)
                start?.pointee = Double(loop.lowerBound) / Double(Score.ppq)
                end?.pointee = Double(loop.upperBound) / Double(Score.ppq)
            }
            position?.pointee = Double(frame)
            flags?.pointee = state
            return true
        }
    }
}

extension AVAudioEngine {
    func route(_ source: AVAudioNode, to target: AVAudioNode) throws {
        try connectNode(source, to: target, format: AudioGraph.format)
    }

    func split(_ source: AVAudioNode, to targets: [AVAudioConnectionPoint]) throws {
        try connectNode(source, to: targets, fromBus: 0, format: AudioGraph.format)
    }
}

private final class Channel {
    let instrument: AUScheduleMIDIEventBlock?
    let pizzicato: AUScheduleMIDIEventBlock?
    let effects: [AUScheduleMIDIEventBlock]
    let fader: AVAudioMixerNode
    let sends: [AVAudioMixerNode]

    init(instrument: AVAudioNode, strings: AVAudioUnit?, inserts: [AVAudioUnit],
         engine: AVAudioEngine, dry: AVAudioMixerNode, returns: [AuxReturn], postPan: AVAudioMixerNode?) throws {
        let unit = instrument as? AVAudioUnit
        self.instrument = unit?.withAUAudioUnit { $0.scheduleMIDIEventBlock }
        if let unit, self.instrument == nil {
            throw AudioFailure("\(unit.name) could not receive MIDI.")
        }
        pizzicato = strings?.withAUAudioUnit { $0.scheduleMIDIEventBlock }
        effects = inserts.compactMap { $0.withAUAudioUnit { $0.scheduleMIDIEventBlock } }

        let fader = AVAudioMixerNode()
        self.fader = fader
        engine.attach(fader)
        sends = returns.map { _ in AVAudioMixerNode() }
        for send in sends { engine.attach(send) }
        var source: AVAudioNode = instrument
        if let strings {
            let blend = AVAudioMixerNode()
            engine.attach(blend)
            try engine.route(instrument, to: blend)
            try engine.route(strings, to: blend)
            source = blend
        }
        for insert in inserts {
            try engine.route(source, to: insert)
            source = insert
        }
        try engine.route(source, to: fader)
        if let postPan {
            engine.attach(postPan)
            try engine.route(fader, to: postPan)
        }
        let output = postPan ?? fader
        if sends.isEmpty {
            try engine.route(output, to: dry)
        } else {
            let direct = AVAudioConnectionPoint(node: dry, bus: dry.nextAvailableInputBus)
            try engine.split(output, to: [direct] + sends.map { AVAudioConnectionPoint(node: $0, bus: 0) })
            for (send, aux) in zip(sends, returns) { try engine.route(send, to: aux.input) }
        }
    }

    func mix(_ track: Track, solo: Bool, returns: [AuxReturn]) {
        fader.outputVolume = track.mute || (solo && !track.solo) ? 0 : Float(track.volume)
        fader.pan = Float(track.pan)
        for (send, aux) in zip(sends, returns) { send.outputVolume = Float(track.send(to: aux.id)) }
    }

    func schedule(_ event: Performance.Event, offset: Int) {
        let timestamp = AUEventSampleTimeImmediate + AUEventSampleTime(offset)
        let message = [event.status, event.key, event.value]
        message.withUnsafeBufferPointer { bytes in
            let pointer = bytes.baseAddress!
            if let pizzicato, event.pizzicato {
                pizzicato(timestamp, 0, 3, pointer)
            } else {
                instrument?(timestamp, 0, 3, pointer)
                if event.status == 0xb0 { pizzicato?(timestamp, 0, 3, pointer) }
            }
            if !event.generated {
                for effect in effects { effect(timestamp, 0, 3, pointer) }
            }
        }
    }
}

extension Score {
    var activeSendIDs: Set<String> {
        let solo = tracks.contains { $0.solo }
        var ids = Set<String>()
        for track in tracks where !track.mute && (!solo || track.solo) && track.volume > 0 {
            for (id, level) in track.sends where level > 0 { ids.insert(id) }
        }
        return ids
    }
}

private final class AuxReturn {
    let id: String
    let input = AVAudioMixerNode()
    let fader = AVAudioMixerNode()
    var tailFrames = 0

    init(_ id: String) { self.id = id }

    static func insertTail(_ effect: AVAudioUnit) -> Int {
        let seconds = effect.withAUAudioUnit { $0.tailTime }
        guard seconds.isFinite && seconds > 0 else { return 0 }
        return Int((min(30, seconds) * Double(MusicalTime.sampleRate)).rounded(.up))
    }
}

final class AudioGraph {
    static let format = AVAudioFormat(standardFormatWithSampleRate: Double(MusicalTime.sampleRate), channels: 2)!
    static let block = 1024
    private let engine = AVAudioEngine()
    private let dry = AVAudioMixerNode()
    private let output: MixOutput
    private var returns: [AuxReturn] = []
    private var deferredReturns = Set<String>()
    private(set) var tailFrames = 0
    private let clock: HostTime
    private var channels: [Channel] = []
    private var plugins: [AudioUnitOwner] = []
    private var probes: [String: MixerProbe] = [:]
    private(set) var bbcTracks = Set<Int>()

    init(_ score: Score, performance: Performance, time: MusicalTime, rack: UnitRack, offline: Bool,
         frozen: FrozenParts = .init(), output: MixOutput = .mix, stemReturns: Set<String> = [],
         meterChannels: Bool = false) async throws {
        clock = HostTime(time)
        self.output = output
        try engine.enableManualRenderingMode(.offline, format: Self.format, maximumFrameCount: AVAudioFrameCount(Self.block))
        engine.attach(dry)
        try engine.route(dry, to: engine.mainMixerNode)
        let active = score.activeSendIDs
        for aux in score.auxes where !score.tracks.isEmpty {
            try Task.checkCancellation()
            let hasSend = active.contains(aux.id)
            let track = aux.effectTrack
            let slots = track.effects.indices.filter { !track.effects[$0].bypass }
            if (offline || !slots.isEmpty) && (!hasSend || !output.includes(aux, in: score)) {
                if offline && !aux.mute && (hasSend || stemReturns.contains(aux.id)) {
                    var frames = Convolution.tailFrames(aux)
                    for index in slots {
                        if let unit = try? await rack.unit(track, effect: index) {
                            frames += AuxReturn.insertTail(unit)
                        }
                    }
                    tailFrames = max(tailFrames, frames)
                }
                if !offline { deferredReturns.insert(aux.id) }
                continue
            }
            let bus = AuxReturn(aux.id)
            engine.attach(bus.input)
            engine.attach(bus.fader)
            var source: AVAudioNode = bus.input
            if aux.space != nil {
                let processor = try Convolution(aux)
                let effect = try await ConvolutionUnit.make(processor)
                try attach(effect, offline: offline)
                try engine.route(source, to: effect)
                source = effect
                bus.tailFrames = processor.tailFrames
            }
            for index in slots {
                let effect = try await rack.unit(track, effect: index)
                try attach(effect, offline: offline)
                try engine.route(source, to: effect)
                source = effect
                bus.tailFrames += AuxReturn.insertTail(effect)
            }
            try engine.route(source, to: bus.fader)
            try engine.route(bus.fader, to: engine.mainMixerNode)
            if meterChannels { probes[aux.effectTrackID] = MixerProbe(bus.fader) }
            returns.append(bus)
        }

        let pizzicato = Set(performance.events.lazy.filter(\.pizzicato).map(\.track))
        for (index, track) in score.tracks.enumerated() {
            try Task.checkCancellation()
            let instrument: AVAudioNode
            if let part = frozen[track.id] {
                guard part.key == StemKey(track, score) else { throw CancellationError() }
                let source = part.source { [clock] in (clock.frame, clock.iteration) }
                engine.attach(source)
                instrument = source
            } else if track.builtIn {
                let unit = try await rack.sampler(track)
                try attach(unit, offline: offline)
                instrument = unit
            } else {
                let unit = try await rack.unit(track, renderRange: performance.range)
                try await AUHost.waitForPatch(in: unit)
                try attach(unit, offline: offline)
                if AUHost.isBBCOrchestra(unit.audioComponentDescription) { bbcTracks.insert(channels.count) }
                instrument = unit
            }
            let pluck = frozen[track.id] == nil && track.builtIn &&
                [40, 41, 42, 43, 44, 48, 49, 50, 51].contains(track.program) && pizzicato.contains(index)
            let strings = pluck ? try await rack.sampler(track, pluck: true) : nil
            if let strings { try attach(strings, offline: offline) }
            var inserts: [AVAudioUnit] = []
            for index in track.effects.indices where !track.effects[index].bypass {
                try Task.checkCancellation()
                let effect = try await rack.unit(track, effect: index)
                try attach(effect, offline: offline)
                inserts.append(effect)
            }
            let postPan = meterChannels ? AVAudioMixerNode() : nil
            channels.append(try Channel(instrument: instrument, strings: strings, inserts: inserts,
                                        engine: engine, dry: dry, returns: returns, postPan: postPan))
            if let postPan { probes[track.id] = MixerProbe(postPan) }
        }
        mix(score)
        try samplerLifecycleLock.withLock { try engine.start() }
    }

    deinit {
        samplerLifecycleLock.withLock { engine.stop() }
        probes.removeAll()
        for owner in plugins {
            owner.unit.reset()
            engine.detach(owner.unit)
        }
    }

    func enqueueMeters(at frame: Int) {
        for probe in probes.values { probe.enqueue(at: frame) }
    }

    func channelLevels(at frame: Int) -> [String: MeterLevels] {
        probes.mapValues { $0.read(at: frame) }
    }

    private func attach(_ unit: AVAudioUnit, offline: Bool) throws {
        guard unit.engine == nil, unit.numberOfOutputs > 0,
              unit.audioComponentDescription.componentType == kAudioUnitType_MusicDevice || unit.numberOfInputs > 0 else {
            throw AudioFailure("\(unit.name) is busy or lacks a usable audio bus.")
        }
        unit.withAUAudioUnit { clock.configure($0, offline: offline) }
        engine.attach(unit)
        plugins.append(AudioUnitOwner(unit))
    }

    func requiresRouting(_ score: Score) -> Bool {
        guard !deferredReturns.isEmpty else { return false }
        let active = score.activeSendIDs
        return score.auxes.contains { aux in
            deferredReturns.contains(aux.id) && output.includes(aux, in: score) && active.contains(aux.id)
        }
    }

    func mix(_ score: Score) {
        let solo = score.tracks.contains { $0.solo }
        for (channel, track) in zip(channels, score.tracks) { channel.mix(track, solo: solo, returns: returns) }
        dry.outputVolume = output == .dry || (output == .mix && !score.auxes.contains(where: \.solo)) ? 1 : 0
        let active = score.activeSendIDs
        for bus in returns {
            guard let aux = score.auxes.first(where: { $0.id == bus.id }) else { continue }
            bus.fader.outputVolume = output.includes(aux, in: score) ? Float(aux.volume) : 0
            if (!aux.mute || output == .aux(aux.id)), active.contains(aux.id) {
                tailFrames = max(tailFrames, bus.tailFrames)
            }
        }
    }

    func render(_ performance: Performance, from frame: Int, count: Int, iteration: Int = 0,
                eventIndex: inout Int, into buffer: AVAudioPCMBuffer) throws {
        clock.iteration = iteration
        try render(performance.events, start: performance.range.lowerBound, from: frame,
                   count: count, eventIndex: &eventIndex, into: buffer)
    }

    func render(_ events: [Performance.Event], start: Int = 0, from frame: Int, count: Int,
                eventIndex: inout Int, into buffer: AVAudioPCMBuffer) throws {
        clock.frame = clock.time.frames(start) + frame
        clock.changed = frame == 0
        while eventIndex < events.count {
            let event = events[eventIndex]
            if event.frame >= frame + count { break }
            channels[event.track].schedule(event, offset: event.frame - frame)
            eventIndex += 1
        }
        for _ in 0..<8 {
            let status = try engine.renderOffline(AVAudioFrameCount(count), to: buffer)
            if status == .cannotDoInCurrentContext { continue }
            guard status == .success, buffer.frameLength == count else {
                throw AudioFailure("Audio rendering stopped at frame \(clock.frame) with status \(status.rawValue).")
            }
            return
        }
        throw AudioFailure("The audio engine could not render a complete buffer.")
    }
}
