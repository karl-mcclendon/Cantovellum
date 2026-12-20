import Foundation
import ScoreCore

extension SoundLookup {
    func palette(_ name: String, revision: Int?, idOnly: Bool = false) throws -> InstrumentPalette {
        guard let item = try library.palettes.first(where: {
            $0.id == name || !idOnly && $0.name.caseInsensitiveCompare(name) == .orderedSame
        }) else {
            throw Failure("Unknown palette \(name). Use palettes to find the current ID in this library.", code: "not_found")
        }
        if let revision, item.revision != revision {
            throw Failure("Palette version changed. Inspect \(item.id) before retrying.", code: "conflict",
                          details: ["palette": item.id, "expected": revision, "actual": item.revision])
        }
        return item
    }

    func palettePart(_ row: JSON, existing: [String: PalettePart]) throws -> PalettePart {
        var part: PalettePart
        if let id = row["id"] as? String {
            guard let current = existing[id] else {
                throw Failure("Unknown palette row \(id). Keep an existing row ID or omit id for a new part.", code: "not_found")
            }
            part = current
        } else {
            guard row["instrument"] != nil else { throw Failure("A new palette part needs an instrument ID or name.") }
            part = PalettePart(name: "", instrumentID: "")
        }
        if let label = row["instrument"] as? String {
            let sound = try resolve(label, program: nil, revision: row["instrumentRevision"] as? Int)
            try sound.requireCapturedPatch()
            part.instrumentID = sound.id
            part.snapshot = nil
            if part.name.isEmpty { part.name = sound.suggestedPartName }
        } else if row["instrumentRevision"] != nil {
            throw Failure("instrumentRevision requires instrument.")
        }
        if let name = row["name"] as? String { part.name = name }
        if row["clef"] != nil { part.clef = (row["clef"] as? String).flatMap(Clef.init(rawValue:)) }
        return part
    }
}

extension InstrumentPalette {
    var summary: JSON { ["id": id, "name": name, "revision": revision, "partCount": parts.count] }

    func inspection(in library: SoundLibrary) throws -> JSON {
        var result = summary
        result["parts"] = try parts.map { part -> JSON in
            let item = try library.resolve(part)
            let snapshot = part.snapshot != nil
            var sound = item.summary
            if !snapshot, item.revision > 0 { sound["scope"] = "library" }
            var row: JSON = ["id": part.id, "name": part.name, "clef": (part.clef ?? item.suggestedClef).rawValue,
                             "instrument": item.id, "snapshot": snapshot, "sound": sound]
            if item.revision > 0 { row["instrumentRevision"] = item.revision }
            return row
        }
        return result
    }
}

extension Canto {
    static func paletteCommand(_ command: String, _ arguments: JSON, lookup: SoundLookup, score: Score? = nil) throws -> JSON {
        var library = try lookup.library
        let revision = arguments["paletteRevision"] as? Int
        let name = arguments["name"] as? String
        switch command {
        case "palettes":
            if let label = arguments["palette"] as? String {
                guard arguments["search"] == nil else { throw Failure("Use search for a list or palette for a single result.") }
                let palette = try lookup.palette(label, revision: nil)
                return ["palette": try palette.inspection(in: library)]
            }
            let search = arguments["search"] as? String ?? ""
            return ["palettes": library.matchingPalettes(search).map(\.summary)]
        case "palette-remove":
            let palette = try lookup.palette(arguments.required("palette"), revision: revision, idOnly: true)
            try library.removePalette(palette)
            return ["removed": palette.summary]
        default: break
        }
        var palette: InstrumentPalette
        if let update = arguments["update"] as? String {
            guard let revision else { throw Failure("Updating requires paletteRevision (--palette-revision). Inspect the palette first.") }
            palette = try lookup.palette(update, revision: revision, idOnly: true)
            if let name { palette.name = name }
            guard score != nil || arguments["parts"] != nil || name != nil else {
                throw Failure("Provide a new name or ordered parts to update the palette.")
            }
        } else {
            guard let name, revision == nil else {
                throw Failure("Use name for a new palette or update ID and paletteRevision to revise one.")
            }
            palette = InstrumentPalette(name: name)
        }
        if let score {
            palette.parts = library.palette(name: palette.name, tracks: score.tracks).parts
        } else if let rows = arguments["parts"] as? [JSON] {
            let existing = Dictionary(uniqueKeysWithValues: palette.parts.map { ($0.id, $0) })
            palette.parts = try rows.enumerated().map { index, row in
                do { return try lookup.palettePart(row, existing: existing) }
                catch let issue as Failure { throw issue.located(at: "parts[\(index)]") }
            }
        }
        guard !palette.parts.isEmpty else { throw Failure("A palette needs at least one part. Supply parts or capture a score with tracks.") }
        let saved = try library.savePalette(palette)
        var result: JSON = ["palette": try saved.inspection(in: library)]
        if let score {
            result["id"] = score.id
            result["revision"] = score.revision
        }
        return result
    }
}
