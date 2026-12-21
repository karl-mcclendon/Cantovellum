import Foundation
import Orchestra
import ScoreCore

extension Canto {
    static let instrumentRules: Fields = {
        let rules = ["sound.map", "sound.map.reset", "sound.template", "sound.technique.set",
                     "sound.technique.remove", "sound.technique.reset"]
        var fields = Fields()
        for key in rules {
            guard case .object(var required, let optional, let choices, let together) = operations[key] else { continue }
            required["track"] = nil
            fields[key] = .object(required, optional, oneOf: choices, together: together)
        }
        return fields
    }()

    static let instrumentMetadata: Fields = [
        "name": .text("Instrument name"), "family": .text("Free text, e.g. Woodwinds or Synths"),
        "collection": .text("Library or edition, e.g. BBCSO Core"), "partName": .text("Default name for new parts"),
        "clef": .choice(Clef.allCases.map(\.rawValue)), "patch": .text("Patch label only. Capture state in the Mac app."),
        "fallback": .namedNumber("Built-in fallback name or zero-based program. Defaults to piano.", 0, 127),
        "drumHits": drumHits,
        "clear": .array(.choice(["family", "collection", "partName", "clef", "patch", "drumHits"]), 1)
    ]

    static let instrumentCommands: [Command] = {
        let search = Field.text("Space-separated search terms, e.g. BBCSO flute")
        let update = Field.text("Existing ID to revise in place. Supply its current revision.")
        let name = Field.text("Required for a new palette. Omit to keep the name when updating.")
        let row = Field.object([:], [
            "instrument": instrument, "instrumentRevision": revision,
            "id": .text("Existing palette row to retain, move or edit. Omit for a new row."),
            "copy": .text("Existing row ID. Duplicate the exact assignment under a new row ID."),
            "combine": .array(.text("Existing same-kit row ID in the desired hit order"), 2),
            "hits": hitSelection, "split": .bool,
            "name": .text("Part name, defaults to the instrument suggestion"),
            "clef": .nullable(.choice(Clef.allCases.map(\.rawValue)))
        ])
        return [
            Command("instruments", "Find saved instruments in configured and built-ins in instruments. " +
                    "Search by source, family, patch or hit. Inspect drumHits, techniques, mappings, fallback and sourceStatus with instrument. " +
                    "Set full to include generic mappings. " +
                    "Use its ID with track.add or instrument.apply in canto_edit.",
                    options: ["search": search, "instrument": instrument, "full": .bool]),
            Command("plugins", "Search registered Audio Units without loading them. Use a sources ID or name with canto_instrument_save. " +
                    "Select and capture a specific plug-in patch in the Mac app's Instrument Setup.",
                    options: ["search": search]),
            Command("instrument-save", "Create a named instrument with plugin for a registered source, from for a copy, or built-in playback by default. " +
                    "Capture a plug-in patch in Instrument Setup before assignment. Revise with update and instrumentRevision. " +
                    "Rules are mapping or technique edits without track. Set drumHits on a captured custom kit. " +
                    "Use canto_sound_save to publish a track instead. Scores keep their assignments.",
                    options: instrumentMetadata.merging([
                        "from": instrument, "fromRevision": revision, "plugin": .text("Registered instrument source ID or name"),
                        "update": update, "instrumentRevision": revision, "rules": .rules
                    ]) { old, _ in old }, readOnly: false),
            Command("instrument-remove", "Delete a library instrument at its current revision. Remove live palette references first. " +
                    "Existing scores retain their assigned copies.",
                    required: ["instrument": .text("Saved instrument ID"), "instrumentRevision": revision], readOnly: false),
            Command("palettes", "Search by palette, part, hit, instrument or source. Supply palette for ordered parts, hits and assignments. " +
                    "Use the ID or name with canto_new.", options: ["search": search, "palette": palette]),
            Command("palette-save", "Create with name and ordered parts. Each new row needs an instrument. Repeats are independent. " +
                    "For percussion select hits from drumHits. Use split for separate staves, combine for compatible rows or copy for a duplicate. " +
                    "To revise, supply update and paletteRevision. Replace parts in order, using existing row IDs alone to retain snapshots. " +
                    "Omit parts for a rename. Scores stay unchanged.",
                    options: ["name": name, "update": update, "paletteRevision": revision, "parts": .array(row, 1)],
                    readOnly: false),
            Command("palette-capture", "Save the ordered ensemble of a score. Preserve local and older assignments as snapshots. " +
                    "Supply name to create or update and paletteRevision to replace an existing palette. The score stays unchanged.",
                    ["file"], required: ["revision": revision],
                    options: ["projectId": .text("Expected project ID"), "name": name, "update": update, "paletteRevision": revision],
                    readOnly: false),
            Command("palette-remove", "Delete a palette by ID and revision. Existing scores and instruments stay unchanged.",
                    required: ["palette": .text("Saved palette ID"), "paletteRevision": revision], readOnly: false)
        ]
    }()

    static func pluginList(_ arguments: JSON) throws -> JSON {
        let search = InstrumentSearch(arguments["search"] as? String ?? "")
        let plugins = AUHost.available().filter(search.matches)
        var sources = plugins.filter { $0.type == "aumu" }.map { ["id": $0.sourceID, "name": $0.name] }
        if search.matches(nil) { sources.insert(["id": "builtin", "name": "General MIDI"], at: 0) }
        return ["plugins": try jsonObject(plugins), "sources": sources]
    }

    static func instruments(_ arguments: JSON, lookup: SoundLookup) throws -> JSON {
        let library = try lookup.library
        let full = arguments["full"] as? Bool == true
        if let name = arguments["instrument"] as? String {
            guard arguments["search"] == nil else { throw Failure("Use search to find instruments or instrument for a single result.") }
            let item = try lookup.resolve(name, program: nil)
            return ["instrument": try item.inspection(in: library, detailed: true, full: full)]
        }
        guard !full else { throw Failure("Use full with instrument for the complete mapping list.") }
        let search = InstrumentSearch(arguments["search"] as? String ?? "")
        func summary(_ sound: SoundPreset) throws -> JSON {
            var entry = try sound.inspection(in: library, detailed: false)
            let matches = search.matchingHits(sound)
            if !matches.isEmpty { entry["matchedHits"] = matches.map(\.details) }
            return entry
        }
        let configured = try library.sounds.filter(search.matches).map(summary)
        let builtIns = Instrument.all.compactMap { instrument -> JSON? in
            let preset = SoundPreset.builtIn(program: instrument.program)
            guard search.matches(preset) else { return nil }
            return ["id": preset.id, "name": instrument.name, "program": instrument.program,
                    "family": instrument.family, "clef": instrument.clef.rawValue]
        }
        var result: JSON = ["configured": configured, "instruments": builtIns]
        if search.matches(SoundPreset.drumKit) {
            result["drumKit"] = try summary(.drumKit)
        }
        return result
    }

    static func saveInstrument(_ arguments: JSON, lookup: SoundLookup) throws -> JSON {
        var library = try lookup.library
        guard ["from", "plugin", "update"].filter({ arguments[$0] != nil }).count <= 1 else {
            throw Failure("Choose one of from, plugin or update.")
        }
        guard arguments["from"] != nil || arguments["fromRevision"] == nil else {
            throw Failure("fromRevision requires from.")
        }
        var item: SoundPreset
        if let id = arguments["update"] as? String {
            guard let version = arguments["instrumentRevision"] as? Int else {
                throw Failure("Updating requires instrumentRevision (--instrument-revision). Inspect the instrument first.")
            }
            item = try lookup.resolve(id, program: nil, revision: version, idOnly: true)
        } else {
            guard let name = arguments["name"] as? String, arguments["instrumentRevision"] == nil else {
                throw Failure("Provide name to create an instrument or update ID and instrumentRevision for a revision.")
            }
            if let source = arguments["from"] as? String {
                item = try lookup.resolve(source, program: nil, revision: arguments["fromRevision"] as? Int)
                item.id = UUID().uuidString
                item.revision = 0
                item.usesProgramAsFallback = true
            } else {
                let plugin = try (arguments["plugin"] as? String).flatMap(Plugin.source)
                item = SoundPreset(name: name, instrument: plugin)
            }
        }
        try item.configure(arguments)
        if let rules = arguments["rules"] as? [JSON] {
            var track = try item.makeTrack(name: item.name)
            track.id = item.id
            var editor = Editor(Score(tracks: [track]), libraryURL: library.url) { _ in
                throw Failure("Instrument rules cannot load impulse files.")
            }
            let operations = rules.map { $0.merging(["track": track.id]) { _, new in new } }
            do {
                _ = try editor.apply(operations, path: "rules")
            } catch var issue as Failure {
                issue.details["track"] = nil
                issue.details["instrument"] = item.name
                if issue.details["path"] == nil {
                    let removed = issue.details["techniqueIDs"] as? [String] ?? []
                    let index = rules.lastIndex { rule in
                        guard !removed.isEmpty, let op = rule["op"] as? String else { return false }
                        return op == "sound.technique.reset" ||
                            op == "sound.technique.remove" && removed.contains(rule["id"] as? String ?? "")
                    }
                    issue.details["path"] = index.map { "rules[\($0)]" } ?? "rules"
                }
                throw issue
            }
            item = editor.score.tracks[0].currentSound
        }
        if let existing = library.sounds.first(where: { $0.id == item.id }), existing == item {
            throw Failure("No changes to \(item.name). Provide metadata or rules to update.")
        }
        let saved = try library.save(item)
        var result: JSON = ["instrument": try saved.inspection(in: library, detailed: false)]
        if let capture = saved.captureInstructions {
            result["capture"] = capture
        } else {
            result["add"] = ["op": "track.add", "instrument": saved.id, "instrumentRevision": saved.revision] as JSON
        }
        return result
    }
}

extension Plugin {
    static func source(_ name: String) throws -> Plugin? {
        if ["builtin", "general midi"].contains(name.lowercased()) { return nil }
        let plugins = AUHost.available().filter { $0.type == "aumu" }
        if let found = plugins.first(where: { $0.sourceID == name }) { return found }
        let matches = plugins.filter {
            $0.name.caseInsensitiveCompare(name) == .orderedSame ||
            $0.name.components(separatedBy: ": ").last?.caseInsensitiveCompare(name) == .orderedSame ||
            name.caseInsensitiveCompare("BBCSO") == .orderedSame && InstrumentSearch(name).matches($0)
        }
        guard let match = matches.first else {
            throw Failure("Unknown instrument source \(name). Find an installed source ID with plugins --search.",
                          code: "not_found")
        }
        guard matches.count == 1 else {
            throw Failure("Multiple plug-ins named \(name). Use a source ID.", details: ["ids": matches.map(\.sourceID)])
        }
        return match
    }
}

extension SoundPreset {
    var captureInstructions: String? {
        guard needsPatchCapture, let instrument else { return nil }
        return "In Instrument Setup on the Mac, select \(name), load the patch in \(instrument.name) and save the instrument. Patch labels do not load presets."
    }

    mutating func configure(_ arguments: JSON) throws {
        if let name = arguments["name"] as? String { self.name = name }
        if let value = arguments["fallback"] {
            guard let program = try ["program": value].writtenProgram() else { throw Failure("Invalid fallback.") }
            guard !(isBBCDrumKit || isDrumKit) || program == DrumKit.program else {
                throw Failure("This drum kit requires the built-in percussion fallback (program \(DrumKit.program)).")
            }
            self.program = program
            usesProgramAsFallback = true
        }
        if let value = arguments["partName"] as? String { partName = value }
        if let value = arguments["family"] as? String { family = value }
        if let value = arguments["collection"] as? String { collection = value }
        if let value = arguments["clef"] as? String { preferredClef = Clef(rawValue: value) }
        if let value = arguments["patch"] as? String { patch = value }
        if let entries = arguments["drumHits"] as? [JSON] {
            percussionMap = try entries.map { try PercussionHit($0) }
        }
        for key in arguments["clear"] as? [String] ?? [] {
            guard arguments[key] == nil else { throw Failure("Cannot set and clear \(key) together.") }
            switch key {
            case "family": family = nil
            case "collection": collection = nil
            case "partName": partName = nil
            case "clef": preferredClef = nil
            case "patch": patch = ""
            case "drumHits": percussionMap = nil
            default: throw Failure("Unknown field \(key).")
            }
        }
    }
}
