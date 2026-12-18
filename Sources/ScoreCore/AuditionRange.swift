public struct AuditionRange: Equatable, Sendable {
    public enum Source: Sendable {
        case patch, suggested, midi
    }

    public let playable: Set<Int>
    public let keyswitches: Set<Int>
    public let selectedKeyswitch: Int?
    public let source: Source
    public internal(set) var hitNames = [Int: String]()

    public func canPlay(_ pitch: Int) -> Bool {
        if source == .patch { return playable.contains(pitch) }
        return (0...127).contains(pitch) && !keyswitches.contains(pitch)
    }
}

extension SoundPreset {
    public func auditionRange(for technique: PatchTechnique? = nil) -> AuditionRange {
        auditionRange(trigger: technique?.trigger ?? SoundTrigger())
    }

    public func auditionRange(for written: Articulation) -> AuditionRange {
        auditionRange(trigger: mapping(for: written).trigger)
    }

    private func auditionRange(trigger: SoundTrigger) -> AuditionRange {
        if isDrumKit {
            return AuditionRange(playable: Set(DrumKit.pitches), keyswitches: [], selectedKeyswitch: nil,
                                 source: .patch, hitNames: DrumKit.hitNames)
        }
        let suggested = Instrument.lookup(program).suggestedRange
        let selected = trigger.sendsMIDI ? trigger : mapping(for: .normal).trigger
        var switches = Set<Int>()
        var hits = [Int: String]()
        var patchNotes: Set<Int>?
        var key: Int?
        if let instrument, !instrument.bypass {
            let patch = BBCArticulations.metadata(instrument)
            patchNotes = patch?.notes(for: selected)
            if let patch, patch.untunedPercussion, let notes = patchNotes,
               let hitsItem = patch.techniques.first(where: { $0.name == "Hits" }),
               selected.sendsMIDI ? hitsItem.trigger.selects(selected) : hitsItem.id == patch.activeID {
                hits = DrumKit.bbcHits.filter { notes.contains($0.key) }.mapValues(\.label)
            }
            switches = patch?.keyswitches ?? []
            for control in techniques.map(\.trigger) + mappings.map(\.trigger) + [selected]
                where control.kind == .keyswitch && (0...127).contains(control.number) {
                switches.insert(control.number)
            }
            if selected.kind == .keyswitch, switches.contains(selected.number) { key = selected.number }
        }
        let notes = patchNotes ?? Set(suggested ?? 0...127)
        return AuditionRange(playable: notes.subtracting(switches), keyswitches: switches, selectedKeyswitch: key,
                             source: patchNotes != nil ? .patch : suggested != nil ? .suggested : .midi, hitNames: hits)
    }
}
