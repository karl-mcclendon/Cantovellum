extension SoundPreset {
    public func playableTechnique(id: String) -> PatchTechnique? {
        guard let item = techniques.first(where: { $0.id == id }),
              canPlay(item.trigger, reset: techniqueReset.trigger) else { return nil }
        return item
    }

    public func canPlay(_ trigger: SoundTrigger, reset: SoundTrigger) -> Bool {
        guard instrument?.bypass != true else { return false }
        if trigger.kind == .none { return true }
        return instrument != nil && trigger.sendsMIDI && trigger.kind == reset.kind &&
            (trigger.kind != .controller || trigger.number == reset.number)
    }

    public func effectiveMapping(for mark: Articulation) -> ArticulationMapping {
        let row = mapping(for: mark)
        guard row.trigger.kind == .unverified || instrument?.bypass == true else { return row }
        return SoundPreset.builtIn(program: program).mapping(for: mark)
    }
}

package struct PlaybackMap {
    private let sound: SoundPreset
    private var rules = [[Articulation]: [ArticulationMapping]]()
    package private(set) var names = [String: String]()
    package private(set) var overrides = [String: PatchTechnique]()
    package private(set) var reset: SoundTrigger?

    package func mappings(for marks: [Articulation]) -> [ArticulationMapping] {
        if let rows = rules[marks] { return rows }
        let written = marks.isEmpty ? [.normal] : sound.playbackMarks(for: marks)
        return written.map { sound.effectiveMapping(for: $0) }
    }

    package func trigger(for note: Note) -> SoundTrigger? {
        if let id = note.playbackTechnique, let item = overrides[id] {
            return item.trigger.active ?? reset
        }
        return mappings(for: note.marks).first { $0.trigger.sendsMIDI }?.trigger ?? reset
    }

    package init(_ sound: SoundPreset, notes: [Note]) {
        self.sound = sound
        reset = sound.mapping(for: .normal).trigger.active
        if sound.instrument?.bypass == true { reset = nil }
        let requested = Set(notes.lazy.compactMap(\.playbackTechnique))
        if !requested.isEmpty, sound.instrument?.bypass != true {
            let normal = sound.techniqueReset.trigger
            for item in sound.techniques where requested.contains(item.id) {
                names[item.id] = item.name
                guard sound.canPlay(item.trigger, reset: normal) else { continue }
                overrides[item.id] = item
                if item.trigger.sendsMIDI { reset = normal }
            }
        }
        for note in notes {
            let marks = note.marks
            if rules[marks] == nil { rules[marks] = mappings(for: marks) }
            if reset == nil, sound.instrument != nil, note.playbackTechnique.flatMap({ overrides[$0] }) == nil,
               rules[marks]?.contains(where: { $0.trigger.sendsMIDI }) == true {
                reset = sound.techniqueReset.trigger.active
            }
        }
    }
}

extension SoundTrigger {
    package var active: Self? { sendsMIDI ? self : nil }
}
