import CryptoKit
import Foundation

public struct PatchTechnique: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var trigger: SoundTrigger

    public init(id: String = UUID().uuidString, name: String, trigger: SoundTrigger) {
        self.id = id
        self.name = name
        self.trigger = trigger
    }

    static let maximumCount = 256

    static func validLabel(_ label: String, limit: Int = 512) -> Bool {
        label.utf8.count <= limit && label.contains { !$0.isWhitespace } &&
            label.rangeOfCharacter(from: .controlCharacters) == nil
    }

    static func identifier(_ source: String, _ description: String) -> String {
        let digest = SHA256.hash(data: Data(description.utf8))
        return source + "-" + digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    package func matches(_ mapping: ArticulationMapping) -> Bool {
        (mapping.match != .fallback || mapping.trigger.sendsMIDI) &&
            name == mapping.technique && trigger.selects(mapping.trigger)
    }

    private var normalizedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    fileprivate func conflicts(with other: Self) -> Bool {
        normalizedName == other.normalizedName || (trigger.sendsMIDI && trigger.selects(other.trigger))
    }

    fileprivate static func firstFree(in items: [Self], mappings: [ArticulationMapping], controller: Int? = nil,
                                      hits: [PercussionHit] = []) -> Int? {
        let triggers = items.map(\.trigger) + mappings.map(\.trigger)
        let used = Set(triggers.compactMap { trigger -> Int? in
            if let controller {
                return trigger.kind == .controller && trigger.number == controller ? trigger.value : nil
            }
            return trigger.kind == .keyswitch ? trigger.number : nil
        })
        let reserved = controller == nil ? used.union(hits.map(\.pitch)) : used
        return (0...127).first { !reserved.contains($0) }
    }

    fileprivate func validateSwitch(among items: [Self], mappings: [ArticulationMapping], hits: [PercussionHit] = []) throws {
        if let problem = trigger.problem { throw ScoreError.invalid(problem) }
        if trigger.kind == .keyswitch, let hit = hits.first(where: { $0.pitch == trigger.number }) {
            throw ScoreError.invalid("MIDI key \(hit.pitch) plays \(hit.name). Choose another keyswitch.")
        }
        guard trigger.sendsMIDI, let owner = items.first(where: { $0.id != id && trigger.selects($0.trigger) })
        else { return }
        let cc = trigger.kind == .controller
        let control = cc ? "CC \(trigger.number) value \(trigger.value)" : "MIDI key \(trigger.number)"
        let available = Self.firstFree(in: items, mappings: mappings, controller: cc ? trigger.number : nil, hits: hits)
        let kind = cc ? "value" : "key"
        let suggestion = available.map { "Verify free \(kind) \($0) in the patch, or reassign \(owner.name)." }
            ?? "All \(kind)s are assigned. Reassign \(owner.name) first."
        throw ScoreError.invalid("\(control) belongs to \(owner.name). \(suggestion)")
    }

    static func validate(_ items: [Self], hasInstrument: Bool, mappings: [ArticulationMapping]) throws {
        guard hasInstrument || items.isEmpty else {
            throw ScoreError.invalid("Load an Audio Unit before adding patch articulations.")
        }
        guard items.count <= maximumCount, Set(items.map(\.id)).count == items.count else {
            throw ScoreError.invalid("Use at most \(maximumCount) articulations with distinct IDs.")
        }
        var names = Set<String>()
        for item in items {
            guard validLabel(item.id, limit: 128), validLabel(item.name) else {
                throw ScoreError.invalid("Invalid patch articulation ID or name.")
            }
            guard names.insert(item.normalizedName).inserted else {
                throw ScoreError.invalid("An articulation named \(item.name) already exists on this sound.")
            }
            try item.validateSwitch(among: items, mappings: mappings)
        }
    }
}

extension SoundTrigger {
    var valid: Bool { problem == nil }

    var problem: String? {
        if kind == .controller, !(0...119).contains(number) {
            return "Controller \(number) is out of range. Enter a CC number from 0 to 119."
        }
        if !(0...127).contains(number) {
            return "MIDI key \(number) is out of range. Enter a key from 0 to 127."
        }
        if kind == .keyswitch, !(1...127).contains(value) {
            return "Velocity \(value) is out of range. Enter a velocity from 1 to 127."
        }
        if !(0...127).contains(value) {
            return "MIDI value \(value) is out of range. Enter a value from 0 to 127."
        }
        if !(0...Score.ppq).contains(leadTicks) {
            return "Lead \(leadTicks) is out of range. Enter 0 to \(Score.ppq) ticks."
        }
        return nil
    }

    package func selects(_ other: Self) -> Bool {
        guard kind == other.kind else { return false }
        switch kind {
        case .keyswitch: return number == other.number
        case .controller: return number == other.number && value == other.value
        case .none, .unverified: return true
        }
    }
}

extension SoundPreset {
    public var hasCustomTechniques: Bool { customTechniques != nil }
    public var firstFreeKeyswitch: Int? {
        instrument == nil ? nil : PatchTechnique.firstFree(in: techniques, mappings: mappings, hits: percussionHits)
    }

    public var techniques: [PatchTechnique] {
        guard instrument != nil else { return [] }
        if let customTechniques { return customTechniques }
        if let patch = BBCArticulations.read(instrument) {
            if patch.techniques.count == 1, let item = patch.techniques.first, item.trigger.sendsMIDI,
               let row = (savedMappings ?? mappings).first(where: { $0.written == .normal }),
               row.technique == item.name, row.trigger.kind == .none {
                return [PatchTechnique(id: item.id, name: item.name, trigger: row.trigger)]
            }
            return patch.techniques
        }
        return mappedTechniques(from: mappings)
    }

    func mappedTechniques(from rows: [ArticulationMapping]) -> [PatchTechnique] {
        var result: [PatchTechnique] = []
        for row in rows where row.match != .fallback || row.trigger.sendsMIDI {
            guard row.written == .normal || row.trigger.kind != .none else { continue }
            let item = mappedTechnique(row)
            if !result.contains(where: item.conflicts) { result.append(item) }
        }
        return result
    }

    private func mappedTechnique(_ row: ArticulationMapping) -> PatchTechnique {
        let key = [id, String(program), instrument?.subtype ?? "", instrument?.manufacturer ?? "", row.technique]
        return PatchTechnique(id: PatchTechnique.identifier("mapped", key.joined(separator: "\u{0}")),
                              name: row.technique, trigger: row.trigger)
    }

    public var techniqueReset: ArticulationMapping {
        if let row = mappings.first(where: { $0.written == .normal }) { return row }
        if let id = BBCArticulations.read(instrument)?.activeID,
           let item = techniques.first(where: { $0.id == id && $0.trigger.sendsMIDI }) {
            return ArticulationMapping(written: .normal, technique: item.name, trigger: item.trigger)
        }
        return .standard(.normal)
    }

    public func technique(for written: Articulation) -> PatchTechnique? {
        let row = mapping(for: written)
        guard row.match != .fallback || row.trigger.sendsMIDI else { return nil }
        return techniques.first { $0.matches(row) }
    }

    public mutating func assignTechnique(_ item: PatchTechnique, to written: Articulation) {
        if written != .normal, item.trigger.sendsMIDI, !mappings.contains(where: { $0.written == .normal }) {
            let reset = techniqueReset
            if reset.trigger.sendsMIDI { setMapping(reset) }
        }
        var row = mapping(for: written)
        if row.match != .fallback, item.matches(row), mappings.contains(where: { $0.written == written }) { return }
        if row.match == .fallback || !mappings.contains(where: { $0.written == written }) {
            row.gate = written.isLegato ? 1.04 : 1
            row.velocity = 0
            row.repeatTremolo = false
        }
        row.technique = item.name
        row.trigger = item.trigger
        row.match = .exact
        if item.trigger.sendsMIDI { row.repeatTremolo = false }
        setMapping(row)
    }

    public mutating func removeMapping(for written: Articulation) {
        if !written.isLegacy, BBCArticulations.read(instrument)?.suggestedTechniques[written] != nil {
            setMapping(.standard(written))
            return
        }
        guard mappings.contains(where: { $0.written == written }) else { return }
        retainMappedTechniques(beforeReplacing: written, with: nil)
        mappings.removeAll { $0.written == written }
    }

    mutating func retainMappedTechniques(beforeReplacing written: Articulation, with row: ArticulationMapping?) {
        guard instrument != nil, BBCArticulations.read(instrument) == nil else { return }
        if customTechniques == nil, let prior = technique(for: written),
           prior.name != row?.technique || (row?.match == .fallback && row?.trigger.sendsMIDI != true) {
            customTechniques = techniques
        }
        guard var items = customTechniques, let row, row.trigger.sendsMIDI, row.trigger.valid,
              PatchTechnique.validLabel(row.technique) else { return }
        let item = mappedTechnique(row)
        guard !items.contains(where: { $0.id != item.id && item.conflicts(with: $0) }) else { return }
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            guard !mappings.contains(where: { $0.written != written && items[index].matches($0) }) else { return }
            items[index] = item
        } else if items.count < PatchTechnique.maximumCount {
            items.append(item)
        }
        customTechniques = items
    }

    public mutating func upsertTechnique(_ item: PatchTechnique) throws {
        var changed = techniques
        try item.validateSwitch(among: changed, mappings: mappings, hits: percussionMap ?? [])
        let previous = changed.firstIndex { $0.id == item.id }
        let old = previous.map { changed[$0] }
        if let previous {
            if old == item { return }
            changed[previous] = item
        } else {
            changed.append(item)
        }
        try PatchTechnique.validate(changed, hasInstrument: instrument != nil, mappings: mappings)
        customTechniques = changed
        if let old {
            mappings = mappings.map { row in
                guard old.matches(row) else { return row }
                var next = row
                next.technique = item.name
                if old.trigger != item.trigger { next.trigger = item.trigger }
                if next.trigger.sendsMIDI { next.repeatTremolo = false }
                return next
            }
        }
    }

    public mutating func removeTechnique(id: String) throws {
        try removeTechnique(id: id, checkMappings: true)
    }

    package mutating func removeTechnique(id: String, checkMappings: Bool) throws {
        var remaining = techniques
        guard let index = remaining.firstIndex(where: { $0.id == id }) else {
            throw ScoreError.invalid("Choose an articulation on this sound.")
        }
        let item = remaining.remove(at: index)
        if checkMappings, let mark = mappings.first(where: item.matches)?.written ?? automaticMark(for: item) {
            throw ScoreError.invalid("Reassign or clear the \(mark.rawValue) marking before removing \(item.name).")
        }
        customTechniques = remaining
    }

    public mutating func revertTechniques() {
        guard canRevertTechniques, let changed = customTechniques else { return }
        let detected = BBCArticulations.read(instrument) != nil
        customTechniques = detected ? nil : savedCustomTechniques
        let defaults = detected || customTechniques != nil ? techniques : mappedTechniques(from: savedMappings ?? [])
        guard !defaults.isEmpty else { return }
        mappings = mappings.map { row in
            guard row.trigger.kind != .unverified,
                  let linked = changed.first(where: { $0.matches(row) && $0.trigger == row.trigger }),
                  let source = defaults.first(where: { $0.id == linked.id }) else { return row }
            var restored = row
            restored.technique = source.name
            restored.trigger = source.trigger
            return restored
        }
    }
}
