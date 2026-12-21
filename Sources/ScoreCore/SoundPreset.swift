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
        case .legato, .legatoText: data = ("Overlap notes", 1.04, 0)
        case .staccato: data = ("Shorten note", 0.4, 0)
        case .staccatissimo, .mutedStaccatissimo: data = ("Very short attack", 0.2, 0)
        case .spiccato, .mutedSpiccato: data = ("Short, light attack", 0.32, -4)
        case .tenuto: data = ("Full length", 1, 3)
        case .accent: data = ("Stronger attack", 0.94, 18)
        case .sforzando: data = ("Strong attack", 0.92, 28)
        case .marcato, .mutedMarcato: data = ("Short, strong attack", 0.7, 24)
        case .pizzicato: data = ("Plucked attack", 0.48, 6)
        case .bartokPizzicato: data = ("Strong plucked attack", 0.32, 24)
        case .colLegno: data = ("Percussive attack", 0.24, 8)
        case .shortHarmonic: data = ("Short, soft attack", 0.4, -10)
        case .trill, .trillMajorSecond, .trillMinorSecond, .glissando, .fall, .rip, .bowed:
            data = ("Ordinary note", 0.92, 0)
        case .flautando, .sulTasto, .conSordino, .harmonic, .softMallets: data = ("Soft attack", 0.92, -10)
        case .cuivre, .sulPonticello: data = ("Firm attack", 0.92, 8)
        case .damped: data = ("Damp note", 0.35, 0)
        case .halfDamped: data = ("Shorten decay", 0.65, 0)
        case .stoppedHit: data = ("Stop note early", 0.18, 0)
        case .rods: data = ("Light attack", 0.7, -5)
        case .dampedRods: data = ("Short, light attack", 0.35, -5)
        case .dampedSoftMallets: data = ("Short, soft attack", 0.35, -10)
        case .tremolo, .sulPonticelloTremolo, .roll, .flutterTongue, .multipleTonguing:
            data = ("Repeat notes", 1, 0)
        case .mutedTremolo, .bisbigliando, .rodsRoll, .softMalletRoll: data = ("Repeat softly", 1, -10)
        }
        return Self(written: mark, technique: data.0, match: mark == .normal ? .exact : .fallback,
                    gate: data.1, velocity: data.2, repeatTremolo: mark.usesRepeatedAttacks)
    }
}

public enum SoundTemplate: String, CaseIterable, Codable, Sendable {
    case builtIn, bbcsoCoreFlute, berkleeFlute
}

public struct SoundPreset: Codable, Equatable, Sendable, Identifiable {
    public var id: String {
        willSet {
            guard id != newValue, instrument != nil, customTechniques == nil,
                  !mappings.isEmpty, BBCArticulations.read(instrument) == nil else { return }
            let derived = techniques
            if !derived.isEmpty { customTechniques = derived }
        }
    }
    public var name: String
    public var program: Int
    public var revision: Int
    public var family: String?
    public var collection: String?
    public var partName: String?
    public var preferredClef: Clef?
    public var usesProgramAsFallback: Bool?
    public var percussionMap: [PercussionHit]?
    var percussionBank: Bool?
    public var instrument: Plugin? {
        didSet {
            guard let previous = oldValue, let instrument else { return }
            if previous.type != instrument.type || previous.subtype != instrument.subtype ||
                previous.manufacturer != instrument.manufacturer || previous.state != instrument.state {
                patchStateChanged(from: previous, to: instrument)
            }
        }
    }
    var customTechniques: [PatchTechnique]? {
        didSet {
            guard revision > 0, customTechniques != oldValue else { return }
            if originalTechniqueDigest == nil, oldValue != nil, instrument != nil {
                originalCustomTechniques = oldValue
            }
            let before = originalTechniqueDigest ?? Self.catalogDigest(oldValue)
            originalTechniqueDigest = before == Self.catalogDigest(customTechniques) ? nil : before
            if originalTechniqueDigest == nil { originalCustomTechniques = nil }
        }
    }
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
    private var originalTechniqueDigest: Data?
    private var originalCustomTechniques: [PatchTechnique]?

    private static func catalogDigest(_ items: [PatchTechnique]?) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return Data(SHA256.hash(data: (try? encoder.encode(items)) ?? Data()))
    }

    public var localMarks: [Articulation]? {
        guard let originalMappings else { return nil }
        let changed = Articulation.allCases.filter { mark in
            let previous = originalMappings.first { $0.written == mark }
            let current = mappings.first { $0.written == mark }
            if mark.isLegacy { return (previous ?? .standard(mark)) != (current ?? .standard(mark)) }
            return previous != current
        }
        return changed.isEmpty ? nil : changed
    }

    public var localPatch: Bool? {
        originalPatch != nil || originalStateDigest != nil || originalTechniqueDigest != nil ? true : nil
    }

    package mutating func clearLocalEdits() {
        originalMappings = nil
        originalPatch = nil
        originalStateDigest = nil
        originalTechniqueDigest = nil
        originalCustomTechniques = nil
    }

    public init(id: String = UUID().uuidString, name: String, program: Int? = nil, revision: Int = 0,
                instrument: Plugin? = nil, patch: String = "", mappings: [ArticulationMapping] = [],
                family: String? = nil, collection: String? = nil, partName: String? = nil,
                preferredClef: Clef? = nil) {
        self.id = id
        self.name = name
        self.program = program ?? (BBCArticulations.read(instrument)?.untunedPercussion == true ? DrumKit.program : 0)
        self.usesProgramAsFallback = program == nil ? true : nil
        self.revision = revision
        self.instrument = instrument
        self.patch = patch
        self.mappings = mappings
        self.family = family
        self.collection = collection
        self.partName = partName
        self.preferredClef = preferredClef
    }

    public static func builtIn(program: Int) -> Self {
        Self(id: "builtin-\(program)", name: "Built-in \(Instrument.lookup(program).name)", program: program)
    }

    public var suggestedPartName: String {
        partName ?? (id.hasPrefix("builtin-") ? writtenInstrument.name : name)
    }

    public var suggestedClef: Clef { preferredClef ?? writtenInstrument.clef }

    package var hasInstrumentMetadata: Bool {
        percussionMap != nil || usesProgramAsFallback == true || family != nil || collection != nil ||
            partName != nil || preferredClef != nil
    }

    public var suggestedRange: ClosedRange<Int>? {
        guard percussionMap == nil else { return nil }
        guard hasInstrumentMetadata else { return writtenInstrument.suggestedRange }
        return Instrument.find(suggestedPartName)?.suggestedRange
    }

    public func makeTrack(name: String? = nil, clef: Clef? = nil) throws -> Track {
        let label = name ?? suggestedPartName
        guard PatchTechnique.validLabel(label) else { throw ScoreError.invalid("Choose a valid part name.") }
        var track = Track(name: label, program: program, clef: clef ?? suggestedClef)
        try track.applySound(self)
        return track
    }

    public var needsPatchCapture: Bool {
        usesProgramAsFallback == true && instrument != nil && instrument?.state == nil
    }

    public func requireCapturedPatch() throws {
        if needsPatchCapture {
            throw ScoreError.invalid("Open \(name) in Instrument Setup, load and capture a patch, then save the instrument before using it.")
        }
    }

    public mutating func capturePatch(_ state: Data) {
        guard var plugin = instrument else { return }
        let wasUntuned = isBBCDrumKit
        plugin.state = state
        plugin.bypass = false
        instrument = plugin
        if BBCArticulations.read(plugin)?.untunedPercussion == true {
            program = DrumKit.program
        } else if wasUntuned && usesProgramAsFallback == true {
            program = 0
        }
    }

    public func mapping(for written: Articulation) -> ArticulationMapping {
        mappings.first { $0.written == written } ?? automaticMapping(for: written) ?? .standard(written)
    }

    var savedMappings: [ArticulationMapping]? {
        guard originalStateDigest != nil else { return originalMappings }
        return originalMappings?.map { row in
            var restored = row
            if restored.trigger.sendsMIDI { restored.trigger.kind = .unverified }
            return restored
        }
    }

    var savedCustomTechniques: [PatchTechnique]? {
        originalStateDigest == nil ? originalCustomTechniques : nil
    }

    public var canRevertTechniques: Bool {
        hasCustomTechniques && (revision == 0 || originalTechniqueDigest != nil || BBCArticulations.read(instrument) != nil)
    }

    public mutating func restoreMapping(for written: Articulation) throws {
        try restoreMapping(for: written, checkCatalog: true)
    }

    package mutating func restoreMapping(for written: Articulation, checkCatalog: Bool) throws {
        guard let savedMappings, localMarks?.contains(written) == true else { return }
        var rows = mappings.filter { $0.written != written }
        if let row = savedMappings.first(where: { $0.written == written }) { rows.append(row) }
        try restore(rows, checking: checkCatalog ? [written] : [])
    }

    public mutating func restoreMappings() throws {
        try restoreMappings(checkCatalog: true)
    }

    package mutating func restoreMappings(checkCatalog: Bool) throws {
        guard let savedMappings, let localMarks else { return }
        try restore(savedMappings, checking: checkCatalog ? localMarks : [])
    }

    private mutating func restore(_ rows: [ArticulationMapping], checking marks: [Articulation]) throws {
        var proposed = self
        proposed.mappings = rows
        try proposed.validateRestoredMappings(marks)
        self = proposed
    }

    private var savedCatalog: [PatchTechnique] {
        if let savedCustomTechniques { return savedCustomTechniques }
        guard let originalTechniqueDigest else { return [] }
        if let patch = BBCArticulations.read(instrument) { return patch.techniques }
        guard originalTechniqueDigest == Self.catalogDigest(nil) else { return [] }
        return mappedTechniques(from: savedMappings ?? mappings)
    }

    public func validateRestoredMappings(_ marks: [Articulation]) throws {
        guard !marks.isEmpty else { return }
        let current = techniques
        for row in mappings where marks.contains(row.written) && row.trigger.sendsMIDI {
            let trigger = row.trigger
            let control = trigger.kind == .keyswitch ? "MIDI key \(trigger.number)" : "CC \(trigger.number) value \(trigger.value)"
            let rule = "The saved \(row.written.rawValue) rule uses \(row.technique) on \(control)."
            let remedy = "Restore the articulation list first or choose another articulation."
            if let owner = current.first(where: { trigger.selects($0.trigger) }) {
                guard owner.matches(row) else {
                    throw ScoreError.invalid("\(rule) \(control) now belongs to \(owner.name). \(remedy)")
                }
            } else if savedCatalog.contains(where: { $0.matches(row) }) {
                throw ScoreError.invalid("\(rule) \(row.technique) is no longer assigned there. \(remedy)")
            }
        }
    }

    public mutating func setMapping(_ mapping: ArticulationMapping) {
        if !mapping.written.isLegacy, mapping.trigger.sendsMIDI,
           !mappings.contains(where: { $0.written == .normal }), automaticMapping(for: mapping.written) != nil {
            setMapping(techniqueReset)
        }
        retainMappedTechniques(beforeReplacing: mapping.written, with: mapping)
        if let index = mappings.firstIndex(where: { $0.written == mapping.written }) {
            mappings[index] = mapping
        } else {
            mappings.append(mapping)
        }
    }

    mutating func patchStateChanged(from previousPlugin: Plugin?, to nextPlugin: Plugin?) {
        let replaced = previousPlugin?.type != nextPlugin?.type || previousPlugin?.subtype != nextPlugin?.subtype ||
            previousPlugin?.manufacturer != nextPlugin?.manufacturer
        if revision > 0 {
            func digest(_ state: Data?) -> Data { state.map { Data(SHA256.hash(data: $0)) } ?? Data() }
            let previous = originalStateDigest ?? digest(previousPlugin?.state)
            originalStateDigest = !replaced && digest(nextPlugin?.state) == previous ? nil : previous
        }
        if customTechniques != nil {
            if replaced {
                customTechniques = nil
            } else if let next = BBCArticulations.read(nextPlugin), let previous = BBCArticulations.read(previousPlugin),
                      Set(previous.techniques.map(\.id)).isDisjoint(with: next.techniques.map(\.id)) {
                customTechniques = nil
            }
        }
        invalidateTriggers()
        if replaced {
            percussionMap = nil
            originalMappings = savedMappings
            originalCustomTechniques = nil
        }
    }

    package mutating func invalidateTriggers() {
        if let items = customTechniques {
            customTechniques = items.map { item in
                var next = item
                if item.trigger.sendsMIDI { next.trigger.kind = .unverified }
                return next
            }
        }
        var next = mappings
        for i in next.indices where next[i].trigger.sendsMIDI {
            next[i].trigger.kind = .unverified
        }
        mappings = next
    }

    public mutating func applyTemplate(_ template: SoundTemplate) {
        guard template != .builtIn else {
            let inferred = BBCArticulations.read(instrument)?.suggestedTechniques ?? [:]
            mappings = Articulation.allCases.compactMap { inferred[$0] == nil ? nil : .standard($0) }
            return
        }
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
        for value in [family, collection, partName].compactMap({ $0 }) where !label(value, max: 512) {
            throw ScoreError.invalid("\(name) has an invalid family, collection or suggested part name.")
        }
        guard !isDrumKit || program == DrumKit.program && instrument == nil else {
            throw ScoreError.invalid("The built-in drum bank requires a percussion part without an Audio Unit.")
        }
        if let instrument {
            try instrument.validate()
            guard instrument.type == "aumu", label(instrument.name, max: 1024) else {
                throw ScoreError.invalid("Choose an Audio Unit instrument for \(name).")
            }
        }
        try validatePercussionMap()
        if let originalPatch, !label(originalPatch, max: 1024, allowEmpty: true) {
            throw ScoreError.invalid("\(name) has an invalid original patch label.")
        }
        if let originalStateDigest, !originalStateDigest.isEmpty && originalStateDigest.count != 32 {
            throw ScoreError.invalid("\(name) has an invalid original patch fingerprint.")
        }
        if let originalTechniqueDigest, originalTechniqueDigest.count != 32 {
            throw ScoreError.invalid("\(name) has an invalid articulation catalog fingerprint.")
        }
        if let customTechniques {
            try PatchTechnique.validate(customTechniques, hasInstrument: instrument != nil, mappings: mappings)
        }
        if let originalCustomTechniques {
            try PatchTechnique.validate(originalCustomTechniques, hasInstrument: instrument != nil,
                                        mappings: originalMappings ?? mappings)
            guard originalTechniqueDigest == Self.catalogDigest(originalCustomTechniques) else {
                throw ScoreError.invalid("\(name) has an inconsistent saved articulation catalog.")
            }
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
            if let problem = trigger.problem { throw ScoreError.invalid("\(name) \(row.written.rawValue). \(problem)") }
            guard label(row.technique, max: 512), (0.05...2).contains(row.gate), (-126...126).contains(row.velocity) else {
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
    public mutating func reassignPlaybackTechnique(id: String, to replacement: PatchTechnique?) {
        for index in notes.indices where notes[index].playbackTechnique == id {
            notes[index].setPlaybackTechnique(replacement)
        }
    }

    mutating func retainPlaybackTechniqueNames() {
        guard notes.contains(where: { $0.playbackTechnique != nil }) else { return }
        let items = Dictionary(currentSound.techniques.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard !items.isEmpty else { return }
        for index in notes.indices {
            guard let id = notes[index].playbackTechnique, let item = items[id],
                  item.name != notes[index].playbackTechniqueName else { continue }
            notes[index].setPlaybackTechnique(item)
        }
    }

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

    public mutating func assignInstrument(_ preset: SoundPreset) throws {
        try preset.requireCapturedPatch()
        var updated = self
        updated.program = preset.program
        try updated.applySound(preset)
        self = updated
    }

    package mutating func stageSound(_ preset: SoundPreset) throws {
        guard preset.program == program else {
            throw ScoreError.invalid("\(preset.name) is for \(Instrument.lookup(preset.program).name). Select a \(Instrument.lookup(program).name) sound.")
        }
        try reassignPercussion(to: preset)
        if instrument == preset.instrument { retainPlaybackTechniqueNames() }
        instrument = preset.instrument
        pin = preset == .builtIn(program: program) ? nil : preset
        pin?.instrument = nil
        retainPlaybackTechniqueNames()
    }
}
