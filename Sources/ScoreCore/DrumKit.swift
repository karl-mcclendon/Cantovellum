public enum DrumKit {
    public static let program = 117
    public static let pitches = 35...81

    private static let names = [
        "Acoustic Bass Drum", "Bass Drum", "Side Stick", "Acoustic Snare", "Hand Clap", "Electric Snare",
        "Low Floor Tom", "Closed Hi-Hat", "High Floor Tom", "Pedal Hi-Hat", "Low Tom", "Open Hi-Hat",
        "Low Mid Tom", "High Mid Tom", "Crash Cymbal 1", "High Tom", "Ride Cymbal 1", "Chinese Cymbal",
        "Ride Bell", "Tambourine", "Splash Cymbal", "Cowbell", "Crash Cymbal 2", "Vibraslap", "Ride Cymbal 2",
        "High Bongo", "Low Bongo", "Muted High Conga", "Open High Conga", "Low Conga", "High Timbale",
        "Low Timbale", "High Agogo", "Low Agogo", "Cabasa", "Maracas", "Short Whistle", "Long Whistle",
        "Short Güiro", "Long Güiro", "Claves", "High Wood Block", "Low Wood Block", "Muted Cuíca", "Open Cuíca",
        "Muted Triangle", "Open Triangle"
    ]

    public static func hit(_ pitch: Int) -> String? {
        pitches.contains(pitch) ? names[pitch - pitches.lowerBound] : nil
    }

    static let hitNames = Dictionary(uniqueKeysWithValues: zip(pitches, names))

    static let bbcHits: [Int: (label: String, gm: Int)] = [
        48: ("Bass Drum", 35), 50: ("Military Drum", 40), 52: ("Snare", 38), 53: ("Cymbal", 51),
        55: ("Crash", 49), 57: ("Anvil", 56), 59: ("Tam Tam", 52), 60: ("Tambourine", 54),
        62: ("Tenor Drum", 43), 64: ("Triangle", 81), 65: ("Castanets", 75), 67: ("Cowbell", 56),
        69: ("Slap", 39), 71: ("Whistle", 71), 72: ("Shaker", 70), 74: ("Wood Block", 76)
    ]

    static let bbcSelectors = [
        "Anvil": 56, "Bass Drum 1": 35, "Bass Drum 2": 36, "Cymbal": 51, "Military Drum": 40,
        "Piatti": 49, "Snare 1": 38, "Snare 2": 40, "Tam Tam": 52, "Tambourine": 54,
        "Tenor Drum": 43, "Toys": 76, "Triangle": 81
    ]
}

extension SoundPreset {
    public static let drumKit: Self = {
        var kit = Self(id: "builtin-drums", name: "Built-in Drum Kit", program: DrumKit.program)
        kit.percussionBank = true
        return kit
    }()

    public var isDrumKit: Bool { percussionBank == true }

    public var isBBCDrumKit: Bool {
        program == DrumKit.program && BBCArticulations.read(instrument)?.untunedPercussion == true
    }

    public var writtenInstrument: Instrument {
        guard isDrumKit || isBBCDrumKit else { return Instrument.lookup(program) }
        return Instrument(program: program, name: isDrumKit ? "Drum Kit" : "Untuned Percussion",
                          family: "Percussion", clef: .bass)
    }

    package var hasPercussionRanges: Bool {
        if isDrumKit { return true }
        guard instrument?.bypass == false, program == 47 || program == DrumKit.program || (8...15).contains(program)
        else { return false }
        return BBCArticulations.read(instrument) != nil
    }

    package func percussionPitches(for trigger: SoundTrigger?) -> Set<Int>? {
        if isDrumKit { return Set(DrumKit.pitches) }
        guard let patch = BBCArticulations.read(instrument),
              let notes = patch.notes(for: trigger ?? SoundTrigger()) else { return nil }
        return notes.subtracting(patch.keyswitches)
    }

    package func drumPreviewPitch(_ pitch: Int, trigger: SoundTrigger?) -> Int? {
        guard let patch = BBCArticulations.read(instrument), patch.untunedPercussion else { return nil }
        let item = patch.techniques.first { item in
            if let trigger { return item.trigger.selects(trigger) }
            return item.id == patch.activeID
        }
        guard let item, patch.notes(for: item.trigger)?.contains(pitch) == true else { return nil }
        return item.name == "Hits" ? DrumKit.bbcHits[pitch]?.gm : DrumKit.bbcSelectors[item.name]
    }

    public static func builtIns(for program: Int) -> [Self] {
        let melodic = Self.builtIn(program: program)
        return program == DrumKit.program ? [melodic, .drumKit] : [melodic]
    }
}

extension Track {
    package var drumKitPreview: Track? {
        if let percussion, !currentSound.isDrumKit {
            var source = self
            source.percussion = nil
            guard (try? source.assignInstrument(.drumKit)) != nil else { return nil }
            for index in source.notes.indices {
                guard let hit = percussion.first(where: { $0.pitch == notes[index].pitch }) else { return nil }
                source.notes[index].pitch = hit.fallback
                source.notes[index].spelling = nil
                source.notes[index].setPlaybackTechnique(nil)
            }
            return source
        }
        guard currentSound.isBBCDrumKit else { return nil }
        var source = self
        source.instrument?.bypass = false
        let kit = source.currentSound
        let owners = source.articulationControllerIDs
        var keys = [String: Int]()
        let notes = source.performanceNotes
        let map = PlaybackMap(kit, notes: notes)
        for note in notes {
            keys[note.id] = kit.drumPreviewPitch(note.pitch, trigger: map.trigger(for: note))
        }
        guard (try? source.applySound(.drumKit)) != nil else { return nil }
        for index in source.notes.indices {
            let id = source.notes[index].id
            if let key = keys[owners[id] ?? id] {
                source.notes[index].pitch = key
                source.notes[index].spelling = nil
            }
            source.notes[index].setPlaybackTechnique(nil)
        }
        return source
    }
}
