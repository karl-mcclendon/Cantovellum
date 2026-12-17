import CryptoKit
import Foundation

public enum TechniqueMatch: String, CaseIterable, Codable, Sendable {
    case exact, near, fallback
}

public enum TriggerKind: String, CaseIterable, Codable, Sendable {
    case none, unverified, keyswitch, controller
}

public struct SoundTrigger: Codable, Equatable, Sendable {
    public var kind: TriggerKind
    public var number: Int
    public var value: Int
    public var leadTicks: Int

    public init(kind: TriggerKind = .none, number: Int = 0, value: Int = 100, leadTicks: Int = 0) {
        self.kind = kind
        self.number = number
        self.value = value
        self.leadTicks = leadTicks
    }

    public var sendsMIDI: Bool { kind == .keyswitch || kind == .controller }
}

public struct ArticulationMapping: Codable, Equatable, Sendable {
    public var written: Articulation
    public var technique: String
    public var match: TechniqueMatch
    public var trigger: SoundTrigger
    public var gate: Double
    public var velocity: Int
    public var repeatTremolo: Bool

    public init(written: Articulation, technique: String, match: TechniqueMatch = .exact,
                trigger: SoundTrigger = SoundTrigger(), gate: Double = 1, velocity: Int = 0,
                repeatTremolo: Bool = false) {
        self.written = written
        self.technique = technique
        self.match = match
        self.trigger = trigger
        self.gate = gate
        self.velocity = velocity
        self.repeatTremolo = repeatTremolo
    }

    static func standard(_ mark: Articulation) -> Self {
        let data: (String, Double, Int)
        switch mark {
        case .normal: data = ("Natural", 0.92, 0)
        case .legato: data = ("Overlap notes", 1.04, 0)
        case .staccato: data = ("Shorten note", 0.4, 0)
        case .tenuto: data = ("Full length", 1, 3)
        case .accent: data = ("Stronger attack", 0.94, 18)
        case .marcato: data = ("Short, strong attack", 0.7, 24)
        case .pizzicato: data = ("Plucked attack", 0.48, 6)
        case .tremolo: data = ("Repeat notes", 1, 0)
        }
        return Self(written: mark, technique: data.0, match: mark == .normal ? .exact : .fallback,
                    gate: data.1, velocity: data.2, repeatTremolo: mark == .tremolo)
    }
}

public enum SoundTemplate: String, CaseIterable, Codable, Sendable {
    case builtIn, bbcsoCoreFlute, berkleeFlute
}

public struct SoundPreset: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var program: Int
    public var revision: Int
    public var instrument: Plugin?
    public var patch: String {
        didSet {
            guard revision > 0, patch != oldValue else { return }
            let saved = originalPatch ?? oldValue
            originalPatch = patch == saved ? nil : saved
        }
    }
    public var mappings: [ArticulationMapping] {
        didSet {
            guard revision > 0, mappings != oldValue else { return }
            if originalMappings == nil { originalMappings = oldValue }
            if let saved = originalMappings, localMarks == nil {
                mappings = saved
                originalMappings = nil
            }
        }
    }
    private var originalMappings: [ArticulationMapping]?
    private var originalPatch: String?
    private var originalStateDigest: Data?

    public var localMarks: [Articulation]? {
        guard let originalMappings else { return nil }
        let changed = Articulation.allCases.filter { mark in
            let previous = originalMappings.first { $0.written == mark } ?? .standard(mark)
            return previous != mapping(for: mark)
        }
        return changed.isEmpty ? nil : changed
    }

    public var localPatch: Bool? { originalPatch != nil || originalStateDigest != nil ? true : nil }

    mutating func clearLocalEdits() {
        originalMappings = nil
        originalPatch = nil
        originalStateDigest = nil
    }

    public init(id: String = UUID().uuidString, name: String, program: Int, revision: Int = 0,
                instrument: Plugin? = nil, patch: String = "", mappings: [ArticulationMapping] = []) {
        self.id = id
        self.name = name
        self.program = program
        self.revision = revision
        self.instrument = instrument
        self.patch = patch
        self.mappings = mappings
    }

    public static func builtIn(program: Int) -> Self {
        Self(id: "builtin-\(program)", name: "Built-in \(Instrument.lookup(program).name)", program: program)
    }

    public func mapping(for written: Articulation) -> ArticulationMapping {
        mappings.first { $0.written == written } ?? .standard(written)
    }

    public mutating func setMapping(_ mapping: ArticulationMapping) {
        if let index = mappings.firstIndex(where: { $0.written == mapping.written }) {
            mappings[index] = mapping
        } else {
            mappings.append(mapping)
        }
    }

    package mutating func patchStateChanged(from oldState: Data?, to newState: Data?) {
        if revision > 0 {
            func digest(_ state: Data?) -> Data { state.map { Data(SHA256.hash(data: $0)) } ?? Data() }
            let previous = originalStateDigest ?? digest(oldState)
            originalStateDigest = digest(newState) == previous ? nil : previous
        }
        invalidateTriggers()
    }

    package mutating func invalidateTriggers() {
        var next = mappings
        for i in next.indices where next[i].trigger.sendsMIDI {
            next[i].trigger.kind = .unverified
        }
        mappings = next
    }

    public mutating func applyTemplate(_ template: SoundTemplate) {
        guard template != .builtIn else { mappings = []; return }
        let core = template == .bbcsoCoreFlute
        let trigger = SoundTrigger(kind: .unverified)
        var next: [ArticulationMapping] = [
            .init(written: .normal, technique: core ? "Long" : "Sustains", trigger: trigger),
            .init(written: .legato, technique: core ? "Legato (Extended)" : "Sustains + Legato",
                  trigger: trigger, gate: 1.04),
            .init(written: .staccato, technique: core ? "Staccatissimo" : "Staccato",
                  match: core ? .near : .exact, trigger: trigger)
        ]
        if core {
            next.append(.init(written: .tenuto, technique: "Tenuto", trigger: trigger))
            next.append(.init(written: .marcato, technique: "Marcato", trigger: trigger))
        }
        mappings = next
    }

    public func validate() throws {
        func label(_ value: String, max: Int, allowEmpty: Bool = false) -> Bool {
            value.utf8.count <= max && (allowEmpty || value.contains { !$0.isWhitespace }) &&
                value.rangeOfCharacter(from: .controlCharacters) == nil
        }
        guard label(id, max: 128), label(name, max: 512), label(patch, max: 1024, allowEmpty: true),
              (0...127).contains(program), (0..<Int.max).contains(revision) else {
            throw ScoreError.invalid("Invalid sound name, ID, patch, instrument or version.")
        }
        if let instrument {
            try instrument.validate()
            guard instrument.type == "aumu", label(instrument.name, max: 1024) else {
                throw ScoreError.invalid("Choose an Audio Unit instrument for \(name).")
            }
        }
        if let originalPatch, !label(originalPatch, max: 1024, allowEmpty: true) {
            throw ScoreError.invalid("\(name) has an invalid original patch label.")
        }
        if let originalStateDigest, !originalStateDigest.isEmpty && originalStateDigest.count != 32 {
            throw ScoreError.invalid("\(name) has an invalid original patch fingerprint.")
        }
        if let originalMappings {
            try SoundPreset(name: name, program: program, instrument: instrument, mappings: originalMappings).validate()
        }
        guard mappings.count <= Articulation.allCases.count, Set(mappings.map(\.written)).count == mappings.count else {
            throw ScoreError.invalid("\(name) has duplicate articulation mappings.")
        }
        let reset = mapping(for: .normal).trigger
        for row in mappings {
            let trigger = row.trigger
            guard label(row.technique, max: 512), (0.05...2).contains(row.gate), (-126...126).contains(row.velocity),
                  (0...127).contains(trigger.number), (0...127).contains(trigger.value),
                  (0...Score.ppq).contains(trigger.leadTicks),
                  trigger.kind != .keyswitch || trigger.value > 0,
                  trigger.kind != .controller || trigger.number < 120 else {
                throw ScoreError.invalid("\(name) has invalid \(row.written.rawValue) playback settings.")
            }
            guard trigger.sendsMIDI else { continue }
            guard instrument != nil else {
                throw ScoreError.invalid("Load an Audio Unit before assigning keyswitches or controllers.")
            }
            guard trigger.kind == reset.kind, trigger.kind != .controller || trigger.number == reset.number else {
                throw ScoreError.invalid("Set Normal to the same switch type and controller as \(row.written.rawValue) to restore the ordinary sound.")
            }
        }
    }
}

extension Track {
    public var sound: SoundPreset? {
        guard var result = pin else { return nil }
        result.instrument = instrument
        return result
    }

    public var currentSound: SoundPreset {
        if let sound { return sound }
        guard let instrument else { return .builtIn(program: program) }
        return SoundPreset(id: "local-\(id)", name: instrument.name, program: program, instrument: instrument)
    }

    public mutating func applySound(_ preset: SoundPreset) throws {
        try preset.validate()
        try stageSound(preset)
    }

    package mutating func stageSound(_ preset: SoundPreset) throws {
        guard preset.program == program else {
            throw ScoreError.invalid("\(preset.name) is for \(Instrument.lookup(preset.program).name). Select a \(Instrument.lookup(program).name) sound.")
        }
        instrument = preset.instrument
        pin = preset == .builtIn(program: program) ? nil : preset
        pin?.instrument = nil
    }
}
