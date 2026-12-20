import AVFoundation
import ScoreCore

struct AudioFailure: LocalizedError {
    let errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}

public enum AUHost {
    private static let types = [kAudioUnitType_MusicDevice, kAudioUnitType_Effect, kAudioUnitType_MusicEffect]

    public static func available() -> [Plugin] {
        let manager = AVAudioUnitComponentManager.shared()
        return types.flatMap { type -> [Plugin] in
            var query = AudioComponentDescription()
            query.componentType = type
            return manager.components(matching: query).compactMap { component in
                let desc = component.audioComponentDescription
                guard !ConvolutionUnit.matches(desc) else { return nil }
                guard let kind = code(desc.componentType), let subtype = code(desc.componentSubType),
                      let vendor = code(desc.componentManufacturer) else { return nil }
                return Plugin(type: kind, subtype: subtype, manufacturer: vendor, name: component.name)
            }
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    package static func isRegistered(_ plugin: Plugin) -> Bool {
        guard let type = value(plugin.type), types.contains(type),
              let subtype = value(plugin.subtype), let vendor = value(plugin.manufacturer) else { return false }
        var description = AudioComponentDescription(componentType: type, componentSubType: subtype,
                                                    componentManufacturer: vendor, componentFlags: 0, componentFlagsMask: 0)
        return !ConvolutionUnit.matches(description) && AudioComponentFindNext(nil, &description) != nil
    }

    public static func makeUnit(_ plugin: Plugin) async throws -> AVAudioUnit {
        try await makeUnit(plugin, forRendering: false)
    }

    static func makeUnit(_ plugin: Plugin, forRendering: Bool) async throws -> AVAudioUnit {
        guard let type = value(plugin.type), types.contains(type),
              let subtype = value(plugin.subtype), let vendor = value(plugin.manufacturer) else {
            throw AudioFailure("Invalid Audio Unit identifier for \(plugin.name).")
        }
        var description = AudioComponentDescription(
            componentType: type, componentSubType: subtype, componentManufacturer: vendor,
            componentFlags: 0, componentFlagsMask: 0
        )
        guard !ConvolutionUnit.matches(description), AudioComponentFindNext(nil, &description) != nil else {
            throw AudioFailure("\(plugin.name) is unavailable. Install or bypass this Audio Unit.")
        }
        let unit: AVAudioUnit
        if isBBCOrchestra(description) {
            unit = try await makeBBCUnit(description)
        } else {
            unit = try await AVAudioUnit.instantiate(with: description, options: [])
        }
        if let data = plugin.state {
            guard let state = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                throw AudioFailure("The saved state for \(plugin.name) is invalid.")
            }
            if forRendering { try await waitForPatch(in: unit) }
            unit.withAUAudioUnit { $0.fullStateForDocument = state }
        }
        return unit
    }

    public static func snapshot(_ unit: AVAudioUnit) throws -> Data {
        guard let state = unit.withAUAudioUnit({ $0.fullStateForDocument ?? $0.fullState }) else {
            throw AudioFailure("\(unit.name) does not provide a restorable state.")
        }
        if isBBCOrchestra(unit.audioComponentDescription), bbcPatch(state) == .loading { throw patchUnavailable }
        return try PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
    }

    private static let patchUnavailable = AudioFailure(
        "BBC Symphony Orchestra has no patch ready. Open the instrument, load a patch, then close its editor to save the settings."
    )

    static func isBBCOrchestra(_ desc: AudioComponentDescription) -> Bool {
        return desc.componentType == kAudioUnitType_MusicDevice
            && code(desc.componentSubType) == "Sant" && code(desc.componentManufacturer) == "SpFi"
    }

    @MainActor
    private static func makeBBCUnit(_ description: AudioComponentDescription) async throws -> AVAudioUnit {
        let message = "BBC Symphony Orchestra requires a separate Audio Unit process. Bypass it to use General MIDI, or choose another instrument."
        let unit: AVAudioUnit
        do {
            unit = try await AVAudioUnit.instantiate(with: description, options: .loadOutOfProcess)
        } catch {
            throw AudioFailure("\(message) \(error.localizedDescription)")
        }
        guard !unit.withAUAudioUnit({ $0.isLoadedInProcess }) else { throw AudioFailure(message) }
        return unit
    }

    private enum Patch { case loading, loaded, unknown }

    private static func bbcPatch(_ state: [String: Any]?) -> Patch {
        guard let data = state?["jucePluginState"] as? Data, data.starts(with: "VC2!".utf8) else { return .unknown }
        let empty = "<empty/>\0".utf8
        let loaded = "</SPITFIREAUDIO_AUNTIE>\0".utf8
        if data.suffix(empty.count).elementsEqual(empty) { return .loading }
        if data.suffix(loaded.count).elementsEqual(loaded) { return .loaded }
        return .unknown
    }

    static func waitForPatch(in unit: AVAudioUnit) async throws {
        guard isBBCOrchestra(unit.audioComponentDescription) else { return }
        let loaded = try await waitForBBCPatch {
            unit.withAUAudioUnit { $0.fullStateForDocument ?? $0.fullState }
        }
        if let loaded { unit.withAUAudioUnit { $0.fullStateForDocument = loaded } }
    }

    static func waitForBBCPatch(timeout: Duration = .seconds(5),
                                state: () -> [String: Any]?) async throws -> [String: Any]? {
        let deadline = ContinuousClock.now + timeout
        var loading = false
        while true {
            try Task.checkCancellation()
            let current = state()
            switch bbcPatch(current) {
            case .loaded: return loading ? current : nil
            case .unknown: return nil
            case .loading: loading = true
            }
            guard ContinuousClock.now < deadline else { throw patchUnavailable }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    static func preparationNotes(for track: Track, in range: Range<Int> = 0..<Int.max) -> [NotePlayback] {
        guard !track.mute, track.volume > 0 else { return [] }
        for number in [7, 11] {
            let controls = track.controls.filter { $0.tick <= range.lowerBound && $0.number == number }
            if let tick = controls.map(\.tick).max(), controls.last(where: { $0.tick == tick })?.value == 0 { return [] }
        }
        let performance = track.playbackPlan(in: range, minimumWrittenDuration: Score.ppq / 16)
        var notes: [NotePlayback] = []
        for attack in performance where (24...108).contains(attack.pitch) {
            guard let key = attack.trigger, key.kind == .keyswitch else { return [attack] }
            if !notes.contains(where: { $0.trigger?.selectsSameTechnique(as: key) == true }) {
                notes.append(attack)
            }
        }
        return notes
    }

    static func waitForSamples(_ notes: [NotePlayback], timeout: Duration = .seconds(5),
                               probe: (NotePlayback) throws -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        let roundRobinSize = 5
        var pending = notes.map { (note: $0, hits: 0) }
        while !pending.isEmpty {
            var retry: [(note: NotePlayback, hits: Int)] = []
            for (note, hits) in pending {
                try Task.checkCancellation()
                guard ContinuousClock.now < deadline else { return }
                let consecutive = try probe(note) ? hits + 1 : 0
                if consecutive < roundRobinSize { retry.append((note, consecutive)) }
            }
            pending = retry
            if !pending.isEmpty {
                let delay: Duration = pending.contains { $0.hits > 0 } ? .milliseconds(100) : .milliseconds(50)
                try await Task.sleep(until: min(deadline, .now + delay), clock: .continuous)
            }
        }
    }

    static func prepareSamples(in unit: AVAudioUnit, for track: Track, range: Range<Int>) async throws {
        guard isBBCOrchestra(unit.audioComponentDescription) else { return }
        let notes = preparationNotes(for: track, in: range)
        guard let first = notes.first else { return }
        try await waitForPatch(in: unit)
        guard unit.withAUAudioUnit({ bbcPatch($0.fullStateForDocument ?? $0.fullState) }) == .loaded,
              let midi = unit.withAUAudioUnit({ $0.scheduleMIDIEventBlock }) else { return }

        let engine = AVAudioEngine()
        let buffer = try RenderSession.buffer()
        try engine.enableManualRenderingMode(.offline, format: AudioGraph.format, maximumFrameCount: buffer.frameCapacity)
        engine.attach(unit)
        defer {
            engine.stop()
            unit.reset()
            engine.detach(unit)
        }
        try engine.route(unit, to: engine.mainMixerNode)
        unit.withAUAudioUnit { $0.isRenderingOffline = true }
        try engine.start()

        func send(_ status: UInt8, _ key: Int, _ value: Int) {
            [status, UInt8(key), UInt8(value)].withUnsafeBufferPointer {
                midi(AUEventSampleTimeImmediate, 0, 3, $0.baseAddress!)
            }
        }

        func renderPeak() throws -> Float {
            try Task.checkCancellation()
            guard try engine.renderOffline(buffer.frameCapacity, to: buffer) == .success else { return 0 }
            let levels = MasterBlock.process(buffer, remaining: nil, countClips: false)
            return max(levels.left.peak, levels.right.peak)
        }

        func select(_ trigger: SoundTrigger) throws -> Float {
            send(0x90, trigger.number, trigger.value)
            _ = try renderPeak()
            send(0x80, trigger.number, 0)
            return try renderPeak()
        }

        try await waitForSamples(notes) { note in
            let key = note.trigger?.kind == .keyswitch ? note.trigger : nil
            unit.reset()
            for _ in 0..<75 {
                if try renderPeak() <= 0.000001 { break }
            }
            let background = try key.map(select) ?? renderPeak()
            send(0x90, note.pitch, note.velocity)
            var peak: Float = 0
            for block in 0..<18 {
                if block == 16 { send(0x80, note.pitch, 0) }
                peak = max(peak, try renderPeak())
            }
            return peak > max(0.0005, 4 * background)
        }
        unit.reset()
        var quietBlocks = 0
        for _ in 0..<700 {
            quietBlocks = try renderPeak() < 0.00000005 ? quietBlocks + 1 : 0
            if quietBlocks == 3 { break }
        }
        if let trigger = first.trigger, trigger.kind == .keyswitch {
            unit.reset()
            _ = try select(trigger)
        }
    }

    private static func code(_ value: OSType) -> String? {
        var bytes = value.bigEndian
        return withUnsafeBytes(of: &bytes) { String(bytes: $0, encoding: .ascii) }
    }

    private static func value(_ code: String) -> OSType? {
        guard code.utf8.count == 4, code.utf8.allSatisfy({ (32...126).contains($0) }) else { return nil }
        return code.utf8.reduce(0) { $0 << 8 | OSType($1) }
    }
}
