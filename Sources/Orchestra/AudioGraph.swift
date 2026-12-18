import AVFoundation
import ScoreCore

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
    }

    private var entries: [Slot: Entry] = [:]

    func unit(_ track: Track, effect: Int? = nil, forRendering: Bool = false) async throws -> AVAudioUnit {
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
        if let cached = entries[slot], cached.plugin == plugin { return try await cached.task.value.unit }
        let task = Task {
            let owner = AudioUnitOwner(try await AUHost.makeUnit(plugin, forRendering: forRendering))
            if forRendering { try await AUHost.prepareSamples(in: owner.unit, for: track) }
            return owner
        }
        entries[slot] = Entry(plugin: plugin, task: task)
        do {
            return try await task.value.unit
        } catch {
            if entries[slot]?.task == task { entries.removeValue(forKey: slot) }
            throw error
        }
    }

    func invalidate(trackID: String, effect: Int?) {
        entries.removeValue(forKey: Slot(track: trackID, effect: effect))
    }

    func discardUnused(_ score: Score) {
        let tracks = Dictionary(uniqueKeysWithValues: score.tracks.map { ($0.id, $0) })
        entries = entries.filter { slot, entry in
            guard let track = tracks[slot.track] else { return false }
            if let i = slot.effect { return track.effects.indices.contains(i) && track.effects[i] == entry.plugin }
            return track.instrument == entry.plugin
        }
    }
}

private final class HostTime {
    let time: MusicalTime
    var frame = 0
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
        #if compiler(>=6.4)
        if #available(macOS 27, *) { return try connectNode(source, to: target, format: AudioGraph.format) }
        #endif
        connect(source, to: target, format: AudioGraph.format)
    }

    func split(_ source: AVAudioNode, to targets: [AVAudioConnectionPoint]) throws {
        #if compiler(>=6.4)
        if #available(macOS 27, *) { return try connectNode(source, to: targets, fromBus: 0, format: AudioGraph.format) }
        #endif
        connect(source, to: targets, fromBus: 0, format: AudioGraph.format)
    }
}

private final class Channel {
    let instrument: AUScheduleMIDIEventBlock
    let pizzicato: AUScheduleMIDIEventBlock?
    let effects: [AUScheduleMIDIEventBlock]
    let fader: AVAudioMixerNode
    let send: AVAudioMixerNode

    init(instrument: AVAudioUnit, strings: AVAudioUnit?, inserts: [AVAudioUnit],
         engine: AVAudioEngine, room: AVAudioMixerNode) throws {
        guard let midi = instrument.accessUnit({ $0.scheduleMIDIEventBlock }) else {
            throw AudioFailure("\(instrument.name) could not receive MIDI.")
        }
        self.instrument = midi
        pizzicato = strings?.accessUnit { $0.scheduleMIDIEventBlock }
        effects = inserts.compactMap { $0.accessUnit { $0.scheduleMIDIEventBlock } }

        let fader = AVAudioMixerNode()
        let send = AVAudioMixerNode()
        let dry = AVAudioMixerNode()
        self.fader = fader
        self.send = send
        for node in [fader, send, dry] { engine.attach(node) }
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
        try engine.split(fader, to: [AVAudioConnectionPoint(node: dry, bus: 0),
                                    AVAudioConnectionPoint(node: send, bus: 0)])
        try engine.route(dry, to: engine.mainMixerNode)
        try engine.route(send, to: room)
    }

    func mix(_ track: Track, solo: Bool) {
        fader.outputVolume = track.mute || (solo && !track.solo) ? 0 : Float(track.volume)
        fader.pan = Float(track.pan)
        send.outputVolume = Float(track.reverb)
    }

    func schedule(_ event: Performance.Event, offset: Int) {
        let timestamp = AUEventSampleTimeImmediate + AUEventSampleTime(offset)
        let message = [event.status, event.key, event.value]
        message.withUnsafeBufferPointer { bytes in
            let pointer = bytes.baseAddress!
            if let pizzicato, event.pizzicato {
                pizzicato(timestamp, 0, 3, pointer)
            } else {
                instrument(timestamp, 0, 3, pointer)
                if event.status == 0xb0 { pizzicato?(timestamp, 0, 3, pointer) }
            }
            if !event.generated {
                for effect in effects { effect(timestamp, 0, 3, pointer) }
            }
        }
    }
}

final class AudioGraph {
    static let format = AVAudioFormat(standardFormatWithSampleRate: Double(MusicalTime.sampleRate), channels: 2)!
    static let block = 1024
    private let engine = AVAudioEngine()
    private let room = AVAudioMixerNode()
    private let clock: HostTime
    private var channels: [Channel] = []
    private var plugins: [AudioUnitOwner] = []
    private(set) var bbcTracks = Set<Int>()

    init(_ score: Score, time: MusicalTime, rack: UnitRack, offline: Bool) async throws {
        clock = HostTime(time)
        try engine.enableManualRenderingMode(.offline, format: Self.format, maximumFrameCount: AVAudioFrameCount(Self.block))
        let reverb = AVAudioUnitReverb()
        reverb.loadFactoryPreset(.mediumHall)
        reverb.wetDryMix = 100
        engine.attach(room)
        engine.attach(reverb)
        try engine.route(room, to: reverb)
        try engine.route(reverb, to: engine.mainMixerNode)

        for track in score.tracks {
            try Task.checkCancellation()
            let instrument: AVAudioUnit
            if track.builtIn {
                instrument = try sampler(program: track.program)
            } else {
                instrument = try await rack.unit(track, forRendering: true)
                try await AUHost.waitForPatch(in: instrument)
                try attach(instrument, offline: offline)
                if AUHost.isBBCOrchestra(instrument.audioComponentDescription) { bbcTracks.insert(channels.count) }
            }
            let strings = track.needsPizzicato ? try sampler(program: 45) : nil
            var inserts: [AVAudioUnit] = []
            for index in track.effects.indices where !track.effects[index].bypass {
                let effect = try await rack.unit(track, effect: index)
                try attach(effect, offline: offline)
                inserts.append(effect)
            }
            channels.append(try Channel(instrument: instrument, strings: strings, inserts: inserts, engine: engine, room: room))
        }
        mix(score)
        try engine.start()
    }

    deinit {
        engine.stop()
        for owner in plugins {
            owner.unit.reset()
            engine.detach(owner.unit)
        }
    }

    private func attach(_ unit: AVAudioUnit, offline: Bool) throws {
        guard unit.engine == nil, unit.numberOfOutputs > 0,
              unit.audioComponentDescription.componentType == kAudioUnitType_MusicDevice || unit.numberOfInputs > 0 else {
            throw AudioFailure("\(unit.name) is busy or lacks a usable audio bus.")
        }
        unit.accessUnit { clock.configure($0, offline: offline) }
        engine.attach(unit)
        plugins.append(AudioUnitOwner(unit))
    }

    private func sampler(program: Int) throws -> AVAudioUnitSampler {
        let sampler = AVAudioUnitSampler()
        engine.attach(sampler)
        let bank = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
        try sampler.loadSoundBankInstrument(at: bank, program: UInt8(program),
                                            bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: 0)
        return sampler
    }

    func mix(_ score: Score) {
        let solo = score.tracks.contains { $0.solo }
        for (channel, track) in zip(channels, score.tracks) { channel.mix(track, solo: solo) }
    }

    func render(_ performance: Performance, from frame: Int, count: Int,
                eventIndex: inout Int, into buffer: AVAudioPCMBuffer) throws {
        clock.frame = clock.time.frames(performance.range.lowerBound) + frame
        clock.changed = frame == 0
        while eventIndex < performance.events.count {
            let event = performance.events[eventIndex]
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
