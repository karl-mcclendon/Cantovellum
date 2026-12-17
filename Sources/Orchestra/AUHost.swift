import AVFoundation
import ScoreCore

struct AudioFailure: LocalizedError {
    let errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}

extension AVAudioUnit {
    public func accessUnit<T>(_ body: (AUAudioUnit) throws -> T) rethrows -> T {
        #if compiler(>=6.4)
        if #available(macOS 27, *) { return try withAUAudioUnit { try body($0) } }
        #endif
        return try body(auAudioUnit)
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
                guard let kind = code(desc.componentType), let subtype = code(desc.componentSubType),
                      let vendor = code(desc.componentManufacturer) else { return nil }
                return Plugin(type: kind, subtype: subtype, manufacturer: vendor, name: component.name)
            }
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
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
        guard AudioComponentFindNext(nil, &description) != nil else {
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
            unit.accessUnit { $0.fullStateForDocument = state }
        }
        return unit
    }

    public static func snapshot(_ unit: AVAudioUnit) throws -> Data {
        guard let state = unit.accessUnit({ $0.fullStateForDocument ?? $0.fullState }) else {
            throw AudioFailure("\(unit.name) does not provide a restorable state.")
        }
        if isBBCOrchestra(unit.audioComponentDescription), bbcPatch(state) == .loading { throw patchUnavailable }
        return try PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
    }

    private static let patchUnavailable = AudioFailure(
        "BBC Symphony Orchestra has no patch ready. Open the instrument, load a patch, then close its editor to save the settings."
    )

    private static func isBBCOrchestra(_ desc: AudioComponentDescription) -> Bool {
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
        guard !unit.accessUnit({ $0.isLoadedInProcess }) else { throw AudioFailure(message) }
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
            unit.accessUnit { $0.fullStateForDocument ?? $0.fullState }
        }
        if let loaded { unit.accessUnit { $0.fullStateForDocument = loaded } }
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

    static func preparationNote(for track: Track) -> Note? {
        guard !track.mute, track.volume > 0 else { return nil }
        for number in [7, 11] {
            if track.controls.last(where: { $0.tick == 0 && $0.number == number })?.value == 0 { return nil }
        }
        return track.notes.lazy.filter { (24...108).contains($0.pitch) && $0.duration >= Score.ppq / 16 }
            .min { $0.start < $1.start }
    }

    static func prepareSamples(in unit: AVAudioUnit, for track: Track) async throws {
        guard isBBCOrchestra(unit.audioComponentDescription), let note = preparationNote(for: track) else { return }
        try await waitForPatch(in: unit)
        guard unit.accessUnit({ bbcPatch($0.fullStateForDocument ?? $0.fullState) }) == .loaded,
              let midi = unit.accessUnit({ $0.scheduleMIDIEventBlock }) else { return }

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
        unit.accessUnit { $0.isRenderingOffline = true }
        try engine.start()

        func send(_ status: UInt8, _ key: Int, _ value: Int) {
            [status, UInt8(key), UInt8(value)].withUnsafeBufferPointer {
                midi(AUEventSampleTimeImmediate, 0, 3, $0.baseAddress!)
            }
        }
        let controls = track.controls.filter { $0.tick == 0 && [1, 7, 11].contains($0.number) }
        let deadline = ContinuousClock.now + .seconds(2)
        repeat {
            try Task.checkCancellation()
            for point in controls { send(0xb0, point.number, point.value) }
            send(0x90, note.pitch, note.velocity)
            var audible = false
            for block in 0..<18 {
                if block == 16 { send(0x80, note.pitch, 0) }
                guard try engine.renderOffline(buffer.frameCapacity, to: buffer) == .success else { continue }
                let levels = MasterBlock.process(buffer, remaining: nil, countClips: false)
                if max(levels.left.peak, levels.right.peak) > 0.000001 { audible = true }
            }
            if audible { return }
            try await Task.sleep(for: .milliseconds(50))
        } while ContinuousClock.now < deadline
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
