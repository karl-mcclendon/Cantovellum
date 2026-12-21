import Foundation

extension DrumKit {
    static let builtInHits = pitches.compactMap { pitch -> PercussionHit? in
        guard let name = hit(pitch) else { return nil }
        let defaults: [Int: (String, Int, PercussionHead)] = [
            35: ("acoustic-bass-drum", -3, .normal), 36: ("bass-drum", -3, .normal),
            38: ("snare", 1, .normal), 49: ("crash", 5, .cross), 51: ("cymbal", 3, .cross),
            54: ("tambourine", 2, .cross), 56: ("cowbell", 7, .cross), 71: ("whistle", 8, .normal),
            76: ("wood-block", -4, .normal), 80: ("muted-triangle", 4, .triangle), 81: ("triangle", 4, .triangle)
        ]
        let metal = [42, 44, 46, 52, 53, 55, 57, 59].contains(pitch)
        let details = defaults[pitch] ?? (PercussionHit.identifier(for: name), metal ? 4 : 0, metal ? .cross : .normal)
        return PercussionHit(id: details.0, name: name, pitch: pitch, fallback: pitch, position: details.1, head: details.2)
    }

    static let coreHits: [PercussionHit] = {
        let positions = [48: -3, 50: 0, 52: 1, 53: 3, 55: 5, 57: -6, 59: -5, 60: 2,
                         62: -1, 64: 4, 65: 6, 67: 7, 69: -2, 71: 8, 72: -7, 74: -4]
        return bbcHits.sorted { $0.key < $1.key }.map { key, item in
            let metal = [53, 55, 57, 59, 60, 67, 72].contains(key)
            return PercussionHit(id: PercussionHit.identifier(for: item.label), name: item.label,
                                 pitch: key, fallback: item.gm, position: positions[key] ?? 0,
                                 head: key == 64 ? .triangle : metal ? .cross : .normal)
        }
    }()
}

extension SoundPreset {
    private var hitsBank: PatchTechnique? {
        guard isBBCDrumKit, let patch = BBCArticulations.read(instrument),
              let bank = patch.techniques.first(where: { $0.name == "Hits" }),
              bank.trigger.kind == .keyswitch, bank.trigger.number == 0,
              patch.notes(for: bank.trigger) == Set(DrumKit.bbcHits.keys),
              patch.keyswitches.isDisjoint(with: DrumKit.bbcHits.keys) else { return nil }
        return bank
    }

    public var percussionHits: [PercussionHit] {
        if let percussionMap { return percussionMap }
        if isDrumKit { return DrumKit.builtInHits }
        return hitsBank == nil ? [] : DrumKit.coreHits
    }

    func validatePercussionMap() throws {
        guard let percussionMap else { return }
        guard instrument?.state != nil, !isBBCDrumKit, !isDrumKit else {
            throw ScoreError.invalid("Choose a captured Audio Unit without a built-in hit map to define percussion.")
        }
        try PercussionHit.validate(percussionMap, shared: false)
        let triggers = techniques.map(\.trigger) + mappings.map(\.trigger)
        let switches = Set(triggers.filter { $0.kind == .keyswitch }.map(\.number))
        if let hit = percussionMap.first(where: { switches.contains($0.pitch) }) {
            throw ScoreError.invalid("\(hit.name) uses keyswitch \(hit.pitch). Choose a playable key for the hit.")
        }
    }

    public func remapPercussion(_ hits: [PercussionHit]) throws -> [PercussionHit] {
        let catalog = percussionHits
        return try hits.map { original in
            guard var match = catalog.first(where: { $0.id == original.id }) else {
                throw ScoreError.invalid("\(name) has no hit for \(original.name). Choose a kit containing \(original.id).")
            }
            match.position = original.position
            match.head = original.head
            return match
        }
    }

    public func validatePercussion(_ hits: [PercussionHit]) throws {
        try PercussionHit.validate(hits, shared: true)
        let expected = try remapPercussion(hits)
        guard hits == expected else {
            throw ScoreError.invalid("The percussion keys or names have changed. Refresh the hits from \(name).")
        }
    }

    fileprivate var hitSound: Self {
        guard instrument != nil else { return self }
        var copy = self
        let bank = hitsBank
        var normal = mapping(for: .normal)
        if let bank {
            normal.technique = bank.name
            normal.trigger = bank.trigger
            normal.match = .exact
        }
        copy.mappings = [normal] + mappings.filter { $0.written != .normal && !$0.trigger.sendsMIDI }
        return copy
    }
}

extension Track {
    public func percussionHit(_ pitch: Int) -> PercussionHit? {
        percussion?.first { $0.pitch == pitch }
    }

    public func percussionPosition(_ pitch: Int) -> Int? {
        guard let hit = percussionHit(pitch) else { return nil }
        return percussion?.count == 1 ? 0 : hit.position
    }

    package var percussionPlaybackSound: SoundPreset {
        percussion == nil ? currentSound : currentSound.hitSound
    }

    package func validatePercussion() throws {
        guard let percussion else { return }
        try currentSound.validatePercussion(percussion)
        var attacks = Set<Int>()
        for note in notes {
            guard let hit = percussionHit(note.pitch) else {
                throw ScoreError.invalid("MIDI key \(note.pitch) is outside \(name). Choose \(percussion.map(\.name).joined(separator: ", ")).")
            }
            guard note.playbackTechnique == nil else {
                throw ScoreError.invalid("\(hit.name) uses the kit's hit map. Remove the playback override.")
            }
            guard attacks.insert(note.start * 128 + note.pitch).inserted else {
                throw ScoreError.invalid("\(name) already has \(hit.name) at tick \(note.start).")
            }
        }
    }

    mutating func reassignPercussion(to preset: SoundPreset) throws {
        guard let percussion else { return }
        let mapped = try preset.remapPercussion(percussion)
        try preset.validatePercussion(mapped)
        let keys = Dictionary(zip(percussion, mapped).map { ($0.pitch, $1.pitch) }, uniquingKeysWith: { first, _ in first })
        guard notes.allSatisfy({ keys[$0.pitch] != nil }) else {
            throw ScoreError.invalid("Resolve all unnamed percussion keys on \(name) before changing kits.")
        }
        for index in notes.indices {
            if let pitch = keys[notes[index].pitch], pitch != notes[index].pitch {
                notes[index].pitch = pitch
                notes[index].spelling = nil
            }
        }
        self.percussion = mapped
    }
}
