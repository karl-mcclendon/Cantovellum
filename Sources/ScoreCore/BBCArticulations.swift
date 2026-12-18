import Foundation

final class BBCArticulations {
    private static let cache: NSCache<NSData, BBCArticulations> = {
        let result = NSCache<NSData, BBCArticulations>()
        result.countLimit = 64
        result.totalCostLimit = 16 * 1024 * 1024
        return result
    }()

    let techniques: [PatchTechnique]
    let untunedPercussion: Bool
    let activeID: String?
    let keyswitches: Set<Int>
    let suggestedTechniques: [Articulation: PatchTechnique]
    private let ranges: [String: Set<Int>]

    static func read(_ instrument: Plugin?) -> BBCArticulations? {
        guard let patch = metadata(instrument), !patch.techniques.isEmpty else { return nil }
        return patch
    }

    static func metadata(_ instrument: Plugin?) -> BBCArticulations? {
        guard let instrument, instrument.type == "aumu", instrument.subtype == "Sant",
              instrument.manufacturer == "SpFi", let state = instrument.state,
              state.count <= 2 * 1024 * 1024, state.starts(with: "bplist00".utf8) else { return nil }
        let key = state as NSData
        if let previous = cache.object(forKey: key) { return previous }
        let result = BBCArticulations(state)
        cache.setObject(result, forKey: key, cost: state.count)
        return result
    }

    private init(_ state: Data) {
        let (rows, untuned) = Self.articulations(state) ?? ([], false)
        untunedPercussion = untuned
        let keys = rows.flatMap(\.keys)
        let counts = Dictionary(keys.map { ($0, 1) }, uniquingKeysWith: +)
        keyswitches = Set(counts.keys)
        var parsed: [PatchTechnique] = []
        var bounds = [String: Set<Int>]()
        var active = [String]()
        var seen = Set<String>()
        for entry in rows {
            let row = entry.fields
            guard let fullName = row["a_name"], PatchTechnique.validLabel(fullName),
                  let name = fullName.components(separatedBy: " - ").last, PatchTechnique.validLabel(name),
                  seen.insert(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()).inserted else {
                techniques = []
                activeID = nil
                suggestedTechniques = [:]
                ranges = [:]
                return
            }
            let trigger = Self.trigger(entry, singleVoice: rows.count == 1, counts: counts)
            let id = PatchTechnique.identifier("bbcso", fullName)
            parsed.append(PatchTechnique(id: id, name: name, trigger: trigger))
            bounds[id] = Self.notes(row, name: name, trigger: trigger, untuned: untuned)
            if row["a_active"] == "2" && trigger.kind != .unverified { active.append(id) }
        }
        techniques = parsed
        activeID = active.count == 1 ? active.first : nil
        suggestedTechniques = Dictionary(grouping: parsed, by: \.suggestedMark)
            .reduce(into: [:]) { result, entry in
                if let mark = entry.key, !mark.isLegacy, entry.value.count == 1 {
                    result[mark] = entry.value[0]
                }
            }
        ranges = bounds
    }

    func notes(for trigger: SoundTrigger) -> Set<Int>? {
        let id = trigger.sendsMIDI ? techniques.first { $0.trigger.selects(trigger) }?.id : activeID
        return id.flatMap { ranges[$0] }
    }

    private static func notes(_ row: [String: String], name: String, trigger: SoundTrigger, untuned: Bool) -> Set<Int>? {
        guard row["r_transpose"] ?? "0" == "0", row["r_layerTranspose"] ?? "0" == "0",
              let low = row["rr_neighbourMin"].flatMap(Int.init), let high = row["rr_neighbourMax"].flatMap(Int.init),
              0 <= low, low <= high, high <= 127 else { return nil }
        let notes = Set(low...high)
        guard untuned, low == 48, trigger.kind == .keyswitch else { return notes }
        switch (name, trigger.number, high) {
        case ("Hits", 0, 74):
            return notes.filter { !Pitch.isBlackKey($0) }
        case ("Anvil", 1, 53), ("Military Drum", 5, 57), ("Snare 1", 7, 57),
             ("Snare 2", 8, 57), ("Tenor Drum", 11, 57), ("Toys", 12, 60):
            return notes.subtracting([49, 51])
        case ("Bass Drum 1", 2, 58), ("Piatti", 6, 57), ("Triangle", 13, 57):
            return notes.subtracting([49, 51, 54, 55, 56])
        case ("Bass Drum 2", 3, 59): return notes.subtracting([49, 51, 55, 58])
        case ("Tam Tam", 9, 60): return notes.subtracting([49, 51, 54, 56])
        case ("Tambourine", 10, 57): return notes.subtracting([49, 51, 53, 54, 55, 56])
        default: return notes
        }
    }

    private struct Row {
        let fields: [String: String]
        let keys: Set<Int>
        let valid: Bool
    }

    private static func trigger(_ entry: Row, singleVoice: Bool, counts: [Int: Int]) -> SoundTrigger {
        let row = entry.fields
        let unknown = SoundTrigger(kind: .unverified)
        guard entry.valid, row["t_enabled"] == "1" else { return unknown }
        if row["t_type"] == "0", singleVoice, row["a_active"] == "2" { return SoundTrigger() }
        guard let key = entry.keys.first, counts[key] == 1, row["t_midiChannel"] == "1", row["t_latch"] == "0",
              row["t_velFrom"] == "1", row["t_velTo"] == "127" else { return unknown }
        return SoundTrigger(kind: .keyswitch, number: key, leadTicks: 24)
    }

    private static func articulations(_ state: Data) -> (rows: [Row], untuned: Bool)? {
        guard let plist = try? PropertyListSerialization.propertyList(from: state, format: nil) as? [String: Any],
              let blob = plist["jucePluginState"] as? Data, blob.count >= 10, blob.starts(with: "VC2!".utf8),
              blob.last == 0, blob[4..<8].enumerated().reduce(0, { $0 | (Int($1.element) << ($1.offset * 8)) }) == blob.count - 9
        else { return nil }
        let xml = blob.subdata(in: 8..<(blob.count - 1))
        guard !xml.contains(0), xml.range(of: Data("<!".utf8)) == nil,
              let doc = try? XMLDocument(data: xml, options: [.nodeLoadExternalEntitiesNever]),
              let root = doc.rootElement(), root.name == "SPITFIREAUDIO_AUNTIE",
              let container = root.elements(forName: "ARTICS").first,
              root.elements(forName: "ARTICS").count == 1 else { return nil }
        let meta = root.elements(forName: "META").first
        let untuned = meta?.attribute(forName: "family")?.stringValue == "Percussion" &&
            meta?.attribute(forName: "name")?.stringValue == "Core - Untuned Percussion"
        let articulations = container.elements(forName: "ARTIC")
        guard articulations.count <= PatchTechnique.maximumCount else { return nil }
        let requested: Set<String> = ["a_name", "a_active", "t_enabled", "t_type", "t_keyswitch",
                                      "t_midiChannel", "t_latch", "t_velFrom", "t_velTo"]
        let optional: Set<String> = ["rr_neighbourMin", "rr_neighbourMax", "r_transpose", "r_layerTranspose"]
        let rows = articulations.map { row -> Row in
            var fields: [String: String] = [:]
            var keys = Set<Int>()
            var valid = true
            var enabled = false
            var switched = false
            for entry in row.elements(forName: "SETTING") {
                guard let id = entry.attribute(forName: "id")?.stringValue else { continue }
                if optional.contains(id) {
                    fields[id] = fields[id] == nil ? entry.attribute(forName: "value")?.stringValue ?? "" : ""
                    continue
                }
                guard requested.contains(id) else { continue }
                guard let value = entry.attribute(forName: "value")?.stringValue else {
                    valid = false
                    continue
                }
                if id == "t_enabled", value == "1" { enabled = true }
                if id == "t_type", value == "1" { switched = true }
                if id == "t_keyswitch", let key = Int(value), (0...127).contains(key) { keys.insert(key) }
                if fields[id] == nil { fields[id] = value } else { valid = false }
            }
            return Row(fields: fields, keys: enabled && switched ? keys : [], valid: valid)
        }
        return (rows, untuned)
    }
}
