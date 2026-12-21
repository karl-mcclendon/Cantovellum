import Foundation
import ScoreCore

extension Canto {
    static let hit = Field.text("Hit ID or name on the selected staff. A single-hit staff can infer it. Omit pitch.")
    static let hitPosition = Field.integer(PercussionHit.positionRange.lowerBound, PercussionHit.positionRange.upperBound)
    static let hitHead = Field.choice(PercussionHead.allCases.map(\.rawValue))
    static let hitSelection = Field.nullable(.array(.namedObject(
        .text("Hit ID or name from the instrument's drumHits"),
        .object(["id": .text("Hit ID or name")], ["position": hitPosition, "head": hitHead])
    ), 1, max: 128))
    static let drumHits = Field.array(.object([
        "name": .text("Name of the hit"), "pitch": .integer(0, 127),
        "fallback": .integer(DrumKit.pitches.lowerBound, DrumKit.pitches.upperBound)
    ], [
        "id": .text("Stable lowercase hit ID. Defaults to the normalized name."),
        "position": hitPosition, "head": hitHead
    ]), 1, max: 128)
}

extension PercussionHit {
    init(_ row: JSON) throws {
        let name: String = try row.required("name")
        try self.init(id: row["id"] as? String ?? Self.identifier(for: name), name: name,
                      pitch: row.required("pitch"), fallback: row.required("fallback"),
                      position: row["position"] as? Int ?? 0,
                      head: (row["head"] as? String).flatMap(PercussionHead.init(rawValue:)) ?? .normal)
    }

    var details: JSON {
        ["id": id, "name": name, "pitch": pitch, "note": Pitch.name(pitch), "fallback": fallback,
         "position": position, "head": head.rawValue]
    }

    static func selected(_ query: String, from catalog: [Self]) throws -> Self {
        do { return try resolve(query, in: catalog) }
        catch { throw Failure(error.localizedDescription, details: ["availableHits": catalog.map(\.id)]) }
    }

    func describeNote(in value: inout JSON) {
        value["hit"] = id
        value["hitName"] = name
        value["fallback"] = fallback
    }
}

extension Dictionary where Key == String, Value == Any {
    mutating func includeStaff(_ hits: [PercussionHit]?, compact: Bool = false) {
        guard let hits else { return }
        self["staffLines"] = hits.count == 1 ? 1 : 5
        if compact { self["hits"] = hits.map(\.id) }
        else {
            self["hits"] = hits.map { hit -> JSON in
                var row = hit.details
                row["displayPosition"] = hits.count == 1 ? 0 : hit.position
                return row
            }
        }
    }

    func resolvedHits(on instrument: SoundPreset, previous: [PercussionHit]?, split: Bool = false) throws -> [PercussionHit]? {
        if self["hits"] is NSNull { return nil }
        guard let entries = self["hits"] as? [Any] else {
            guard let previous else { return nil }
            return try instrument.remapPercussion(previous)
        }
        let catalog = instrument.percussionHits
        guard !catalog.isEmpty else {
            throw Failure("\(instrument.name) has no named hits. Inspect its drumHits or configure a captured kit first.")
                .located(at: "hits")
        }
        var hits = [PercussionHit]()
        var fixed = [Int]()
        var automatic = [Int]()
        var seen = Set<String>()
        for (index, entry) in entries.enumerated() {
            let row = entry as? JSON ?? [:]
            let query: String = try (entry as? String) ?? row.required("id")
            var hit: PercussionHit
            do { hit = try .selected(query, from: catalog) }
            catch let failure as Failure { throw failure.located(at: "hits[\(index)]") }
            guard seen.insert(hit.id).inserted else {
                throw Failure("\(hit.name) occurs twice on this staff. Select each hit once.").located(at: "hits[\(index)]")
            }
            let prior = previous?.first { $0.id == hit.id }
            if prior != nil || row["position"] != nil { fixed.append(index) }
            else { automatic.append(index) }
            hit.position = row["position"] as? Int ?? prior?.position ?? hit.position
            hit.head = (row["head"] as? String).flatMap(PercussionHead.init(rawValue:)) ?? prior?.head ?? hit.head
            hits.append(hit)
        }
        guard !split else { return hits }
        do {
            if !fixed.isEmpty { try instrument.validatePercussion(fixed.map { hits[$0] }) }
            let order = fixed + automatic
            let placed = try PercussionHit.placing(order.map { hits[$0] })
            for (index, hit) in zip(order, placed) { hits[index] = hit }
            try instrument.validatePercussion(hits)
        } catch {
            throw Failure(error.localizedDescription).located(at: "hits")
        }
        return hits
    }

    func chooseHit(for note: inout Note, on staff: [PercussionHit]?, inserting: Bool) throws {
        if let label = self["hit"] as? String {
            guard self["pitch"] == nil else { throw Failure("Choose one of hit or pitch.").located(at: "hit") }
            guard let staff else {
                throw Failure("This track has no named hits. Select hits on track.add or track.set before entering a hit.")
                    .located(at: "hit")
            }
            do { note.pitch = try PercussionHit.selected(label, from: staff).pitch }
            catch let failure as Failure { throw failure.located(at: "hit") }
        } else if inserting, self["pitch"] == nil {
            if let staff {
                guard staff.count == 1, let hit = staff.first else {
                    throw Failure("Supply a hit for this shared staff.", details: ["availableHits": staff.map(\.id)])
                        .located(at: "hit")
                }
                note.pitch = hit.pitch
            } else {
                throw Failure("Supply a pitch for this track.").located(at: "pitch")
            }
        }
        guard let staff else { return }
        guard staff.contains(where: { $0.pitch == note.pitch }) else {
            throw Failure("Key \(note.pitch) is outside this staff. Choose a named hit.",
                          details: ["availableHits": staff.map(\.id)]).located(at: "pitch")
        }
        guard self["playbackTechnique"] as? String == nil else {
            throw Failure("Named hits use the kit's hit map. Omit playbackTechnique.").located(at: "playbackTechnique")
        }
        note.spelling = nil
    }
}

extension Track {
    func duplicateHitFailure(operations: [JSON], results: [JSON]) -> Failure? {
        guard percussion != nil else { return nil }
        var attacks: [Int: [Int: String]] = [:]
        for note in notes {
            guard let first = attacks[note.start, default: [:]].updateValue(note.id, forKey: note.pitch),
                  let hit = percussionHit(note.pitch) else { continue }
            let pair = [first, note.id]
            var issue = Failure("\(name) already has \(hit.name) at tick \(note.start).",
                                details: ["noteIDs": pair, "track": id, "hit": hit.id, "tick": note.start])
            for index in results.indices.reversed() {
                let row = operations[index]
                let result = results[index]
                guard (result["track"] as? String ?? row["track"] as? String) == id else { continue }
                let changed = result["ids"] as? [String] ?? [result["id"] as? String].compactMap { $0 }
                guard let n = changed.lastIndex(where: pair.contains) else { continue }
                var location = "operations[\(index)]"
                var change = row
                if let batch = row["notes"] as? [JSON], batch.indices.contains(n) {
                    location += ".notes[\(n)]"
                    change = batch[n]
                }
                if let key = ["hit", "pitch", "start", "shift"].first(where: { change[$0] != nil }) {
                    location += ".\(key)"
                }
                issue.details["path"] = location
                return issue.inOperation(index, row["op"] as? String)
            }
            return issue
        }
        return nil
    }

    mutating func selectHits(_ arguments: JSON, previous: [PercussionHit]?, suggestName: Bool = false) throws {
        guard arguments["hits"] != nil else { return }
        if arguments["hits"] is NSNull, percussion != nil, !notes.isEmpty {
            throw Failure("Clearing these hits would leave notes without their assignments. Remove their notes first.")
                .located(at: "hits")
        }
        percussion = try arguments.resolvedHits(on: currentSound, previous: previous)
        do { try validatePercussion() }
        catch { throw Failure(error.localizedDescription).located(at: "hits") }
        if suggestName, arguments["name"] == nil, let percussion {
            name = percussion.count == 1 ? percussion[0].name : "Percussion"
        }
    }
}
