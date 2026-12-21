import Foundation

public enum PercussionHead: String, Codable, CaseIterable, Sendable {
    case normal, cross, diamond, triangle
}

public struct PercussionHit: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var pitch: Int
    public var fallback: Int
    public var position: Int
    public var head: PercussionHead

    public init(id: String, name: String, pitch: Int, fallback: Int,
                position: Int = 0, head: PercussionHead = .normal) {
        self.id = id
        self.name = name
        self.pitch = pitch
        self.fallback = fallback
        self.position = position
        self.head = head
    }

    public static let positionRange = -8...8

    public static func positionName(_ position: Int) -> String {
        switch position {
        case -8: "Second line below"
        case -7: "Second space below"
        case -6: "Line below"
        case -5: "Space below"
        case -4...4: position.isMultiple(of: 2) ? "Line \(3 + position / 2)" : "Space \((position + 5) / 2)"
        case 5: "Space above"
        case 6: "Line above"
        case 7: "Second space above"
        case 8: "Second line above"
        default: "Outside staff"
        }
    }

    public static func identifier(for name: String) -> String {
        name.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: "-")
    }

    public static func resolve(_ query: String, in hits: [Self]) throws -> Self {
        let key = identifier(for: query)
        let matches = hits.filter { $0.id == key || identifier(for: $0.name) == key }
        guard matches.count == 1, let match = matches.first else {
            let reason = matches.isEmpty ? "Unknown" : "Ambiguous"
            throw ScoreError.invalid("\(reason) percussion hit “\(query)”. Choose a hit from \(hits.map(\.id).joined(separator: ", ")).")
        }
        return match
    }

    public static func placing(_ hits: [Self]) throws -> [Self] {
        guard hits.count <= positionRange.count else {
            throw ScoreError.invalid("One shared staff holds up to \(positionRange.count) hits. Use separate staves for more.")
        }
        var free = Set(positionRange)
        return try hits.map { original in
            var hit = original
            guard positionRange.contains(hit.position),
                  let step = free.min(by: { (abs($0 - hit.position), $0) < (abs($1 - hit.position), $1) }) else {
                throw ScoreError.invalid("Choose a written position from −8 to 8 for \(hit.name).")
            }
            free.remove(step)
            hit.position = step
            return hit
        }
    }

    static func validate(_ hits: [Self], shared: Bool) throws {
        guard !hits.isEmpty else { throw ScoreError.invalid("Select at least one percussion hit.") }
        var ids = Set<String>()
        var keys = Set<Int>()
        var labels = [String: String]()
        var positions = [Int: String]()
        for hit in hits {
            guard PatchTechnique.validLabel(hit.id, limit: 128), hit.id == identifier(for: hit.id),
                  PatchTechnique.validLabel(hit.name), !identifier(for: hit.name).isEmpty,
                  (0...127).contains(hit.pitch), DrumKit.pitches.contains(hit.fallback),
                  positionRange.contains(hit.position) else {
                throw ScoreError.invalid("Invalid percussion hit \(hit.name). Check the ID, name, MIDI key, built-in drum and position.")
            }
            guard ids.insert(hit.id).inserted, keys.insert(hit.pitch).inserted else {
                throw ScoreError.invalid("Each percussion hit needs a unique ID and MIDI key. Check \(hit.name) on key \(hit.pitch).")
            }
            for key in [hit.id, identifier(for: hit.name)] {
                if let owner = labels.updateValue(hit.id, forKey: key), owner != hit.id {
                    throw ScoreError.invalid("Use distinct names and IDs for \(hit.name) and \(owner).")
                }
            }
            if shared, let other = positions.updateValue(hit.name, forKey: hit.position) {
                throw ScoreError.invalid("\(other) and \(hit.name) share \(positionName(hit.position)). Choose different written positions.")
            }
        }
    }
}

extension PalettePart {
    public func splitPercussion() throws -> [Self] {
        guard let percussion else { throw ScoreError.invalid("Choose named hits before splitting \(name).") }
        try PercussionHit.validate(percussion, shared: false)
        return percussion.enumerated().map { index, hit in
            var part = self
            if index != 0 { part.id = UUID().uuidString }
            part.name = hit.name
            part.percussion = [hit]
            return part
        }
    }

    public func combiningPercussion(_ other: Self) throws -> Self {
        guard let first = percussion, let next = other.percussion,
              instrumentID == other.instrumentID, snapshot == other.snapshot else {
            throw ScoreError.invalid("Only named hits from the same instrument and saved version can share a staff.")
        }
        let hits = first + next
        try PercussionHit.validate(hits, shared: false)
        var result = self
        result.percussion = try PercussionHit.placing(hits)
        return result
    }
}
