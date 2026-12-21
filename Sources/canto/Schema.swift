import Foundation
import ScoreCore

typealias JSON = [String: Any]
typealias Fields = [String: Field]

struct Failure: Error {
    var code: String
    var message: String
    var details: JSON

    init(_ message: String, code: String = "invalid", details: JSON = [:]) {
        self.code = code
        self.message = message
        self.details = details
    }

    var diagnostic: JSON { details.merging(["code": code, "message": message]) { _, new in new } }

    var response: JSON { ["ok": false, "error": diagnostic] }

    func inOperation(_ index: Int, _ name: String?) -> Failure {
        var failure = self
        failure.details["operationIndex"] = index
        failure.details["operation"] = name
        failure.details["schema"] = name.flatMap { Canto.operations[$0] == nil ? nil : $0 } ?? "operations"
        return failure
    }
}

indirect enum Field {
    case text(String = "", maxLength: Int? = nil)
    case choice([String])
    case integer(Int, Int)
    case number(Double, Double)
    case bool
    case nullable(Field)
    case namedNumber(String, Int, Int)
    case namedObject(Field, Field)
    case object(Fields, Fields, oneOf: [String] = [], together: [String] = [])
    case array(Field, Int, max: Int? = nil)
    case marks
    case operations
    case rules

    var schema: JSON { schema(discovery: false) }

    func schema(discovery: Bool) -> JSON {
        switch self {
        case .text(let description, let maximum):
            var value: JSON = ["type": "string", "minLength": 1]
            if !description.isEmpty { value["description"] = description }
            if let maximum { value["maxLength"] = maximum }
            return value
        case .choice(let values): return ["type": "string", "enum": values]
        case .integer(let min, let max): return ["type": "integer", "minimum": min, "maximum": max]
        case .number(let min, let max): return ["type": "number", "minimum": min, "maximum": max]
        case .bool: return ["type": "boolean"]
        case .nullable(let field): return ["anyOf": [field.schema, ["type": "null"]]]
        case .namedNumber(let description, let min, let max):
            return ["anyOf": [Field.text(description).schema, Field.integer(min, max).schema]]
        case .namedObject(let name, let object):
            return ["anyOf": [name.schema, object.schema]]
        case .object(let required, let optional, let choices, let together):
            let fields = required.merging(optional) { old, _ in old }
            var value: JSON = ["type": "object", "properties": fields.mapValues { $0.schema(discovery: discovery) },
                               "required": required.keys.sorted(), "additionalProperties": false]
            if !choices.isEmpty { value["oneOf"] = choices.map { ["required": [$0]] } }
            if !together.isEmpty {
                value["dependentRequired"] = Dictionary(uniqueKeysWithValues: together.map { key in
                    (key, together.filter { $0 != key })
                })
            }
            return value
        case .array(let item, let minimum, let maximum):
            var value: JSON = ["type": "array", "items": item.schema(discovery: discovery), "minItems": minimum]
            if let maximum { value["maxItems"] = maximum }
            return value
        case .marks:
            return ["type": "array", "items": Field.choice(Canto.writtenMarks).schema, "uniqueItems": true,
                    "description": "Unique written marks such as [\"staccato\",\"accent\"]. Use [] for ordinary notes."]
        case .operations, .rules:
            let fields: Fields
            let help: String
            if case .rules = self {
                fields = Canto.instrumentRules
                help = "Articulation edits without track. See canto_schema instrument-save. Example [{\"op\":\"sound.map\",\"written\":\"staccato\",\"gate\":0.35}]."
            } else {
                fields = Canto.operations
                help = "Ordered objects. Call canto_schema with command set to an op name for fields and an example. Example [{\"op\":\"note.add\",\"track\":\"piano\",\"pitch\":\"C4\",\"start\":0}]."
            }
            if discovery {
                return [
                    "type": "array", "minItems": 1,
                    "description": help,
                    "items": ["type": "object", "required": ["op"], "additionalProperties": true,
                              "properties": ["op": Field.choice(fields.keys.sorted()).schema]] as JSON
                ]
            }
            let variants = fields.keys.sorted().compactMap { fields[$0]?.schema }
            return ["type": "array", "items": ["oneOf": variants], "minItems": 1]
        }
    }

    func check(_ value: Any, _ path: String) throws {
        do {
            try validate(value, path)
        } catch var failure as Failure {
            if failure.details["path"] == nil { failure.details["path"] = path }
            throw failure
        }
    }

    private func validate(_ value: Any, _ path: String) throws {
        let number = (value as? NSNumber).flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? nil : $0 }
        switch self {
        case .text(_, let maximum):
            guard let text = value as? String, !text.isEmpty else { throw Failure("\(path) requires a string") }
            if let maximum, text.count > maximum { throw Failure("\(path) allows up to \(maximum) characters") }
        case .choice(let values):
            guard let text = value as? String, values.contains(text) else {
                throw Failure("\(path) must be one of \(values.joined(separator: ", "))")
            }
        case .integer(let min, let max):
            guard number != nil, let n = value as? Int, (min...max).contains(n) else {
                throw Failure("\(path) requires an integer in \(min)...\(max)")
            }
        case .number(let min, let max):
            guard let n = number?.doubleValue, (min...max).contains(n) else {
                throw Failure("\(path) requires a number in \(min)...\(max)")
            }
        case .bool:
            guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else {
                throw Failure("\(path) requires a boolean")
            }
        case .nullable(let field):
            if !(value is NSNull) { try field.check(value, path) }
        case .namedNumber(let description, let min, let max):
            try (value is String ? Field.text(description) : .integer(min, max)).check(value, path)
        case .namedObject(let name, let object):
            try (value is String ? name : object).check(value, path)
        case .object(let required, let optional, let choices, let together):
            guard let object = value as? JSON else { throw Failure("\(path) requires an object") }
            for key in required.keys.sorted() where object[key] == nil {
                throw Failure("Missing \(path).\(key)", details: ["path": "\(path).\(key)"])
            }
            for key in object.keys.sorted() {
                guard let field = required[key] ?? optional[key] else {
                    throw Failure("Unknown field \(path).\(key)", details: [
                        "path": "\(path).\(key)", "allowedFields": (Array(required.keys) + optional.keys).sorted()
                    ])
                }
                try field.check(object[key]!, "\(path).\(key)")
            }
            if !choices.isEmpty, choices.filter({ object[$0] != nil }).count != 1 {
                throw Failure("\(path) requires exactly one of \(choices.joined(separator: ", ")).",
                              details: ["oneOf": choices])
            }
            if together.contains(where: { object[$0] != nil }), let missing = together.first(where: { object[$0] == nil }) {
                throw Failure("Missing \(path).\(missing)", details: ["path": "\(path).\(missing)"])
            }
        case .array(let item, let minimum, let maximum):
            guard let items = value as? [Any], items.count >= minimum else {
                throw Failure("\(path) requires an array with at least \(minimum) elements")
            }
            if let maximum, items.count > maximum { throw Failure("\(path) allows up to \(maximum) elements") }
            for (index, element) in items.enumerated() { try item.check(element, "\(path)[\(index)]") }
        case .marks:
            guard let marks = value as? [String], Set(marks).count == marks.count,
                  marks.allSatisfy(Canto.writtenMarks.contains) else {
                throw Failure("\(path) needs unique marks from \(Canto.writtenMarks.joined(separator: ", ")). Use [] for ordinary notes.")
            }
        case .operations, .rules:
            let fields: Fields
            let key: String
            if case .rules = self {
                fields = Canto.instrumentRules
                key = "rules"
            } else {
                fields = Canto.operations
                key = "operations"
            }
            guard let items = value as? [Any], !items.isEmpty else {
                throw Failure("\(path) requires a nonempty array of edit objects")
            }
            for (index, item) in items.enumerated() {
                let location = "\(key)[\(index)]"
                let operation = (item as? JSON)?["op"] as? String
                guard let name = operation, let field = fields[name] else {
                    let topic = key == "rules" ? "instrument-save" : "operations"
                    throw Failure("Unknown or missing \(location).op. See canto schema \(topic).",
                                  details: ["path": "\(location).op"]).inOperation(index, operation)
                }
                do {
                    try field.check(item, location)
                } catch let failure as Failure {
                    throw failure.inOperation(index, name)
                }
            }
        }
    }
}

struct Command {
    let name: String
    let summary: String
    let positional: [String]
    let required: Fields
    let options: Fields
    let oneOf: [String]
    let readOnly: Bool

    init(_ name: String, _ summary: String, _ positional: [String] = [], required: Fields = [:],
         options: Fields = [:], oneOf: [String] = [], readOnly: Bool = true) {
        self.name = name
        self.summary = summary
        self.positional = positional
        self.required = positional.filter { options[$0] == nil }.reduce(into: required) {
            $0[$1] = .text($1 == "file" ? "Project file with .canto extension" : "File path")
        }
        self.options = options
        self.oneOf = oneOf
        self.readOnly = readOnly
    }

    var input: Field { .object(required, options, oneOf: oneOf) }
    var toolName: String { "canto_" + name.replacingOccurrences(of: "-", with: "_") }
    var offersAudio: Bool { name == "listen" || name == "compare" }
    var allowsPluginTrust: Bool { name == "render" || offersAudio }
    var alternatives: [String] { offersAudio ? ["at", "tick", "seconds", "bars", "spot", "start"] : oneOf }

    func tool(discovery: Bool = false, supportsAudio: Bool = true) -> JSON {
        var schema = input.schema(discovery: discovery)
        if discovery {
            if options["start"] != nil { schema["oneOf"] = nil }
        } else {
            var dependencies: [String: [String]] = [:]
            if options["operations"] != nil { dependencies["operations"] = ["revision"] }
            if options["arrangement"] != nil { dependencies["arrangement"] = ["revision"] }
            if options["originalBars"] != nil { dependencies["originalBars"] = ["arrangement"] }
            if name == "new" { dependencies["paletteRevision"] = ["palette"] }
            if options["update"] != nil {
                let guardKey = name == "sound-save" ? "soundRevision" : (name == "instrument-save" ? "instrumentRevision" : "paletteRevision")
                dependencies["update"] = [guardKey]
                dependencies[guardKey] = ["update"]
            }
            if options["fromRevision"] != nil { dependencies["fromRevision"] = ["from"] }
            if options["start"] != nil {
                dependencies["start"] = ["end"]
                dependencies["end"] = ["start"]
            }
            if !dependencies.isEmpty { schema["dependentRequired"] = dependencies }
            var conflicts: [[String]] = []
            if options["arrangement"] != nil, name != "compare" {
                conflicts.append(["operations", "arrangement"])
                if options["source"] != nil { conflicts.append(["source", "arrangement"]) }
                if options["motif"] != nil { conflicts.append(["motif", "arrangement"]) }
            }
            if options["sections"] != nil { conflicts.append(["sections", "limit"]) }
            if name == "new" { conflicts.append(["template", "palette"]) }
            if name == "instruments" { conflicts.append(["search", "instrument"]) }
            if name == "palettes" { conflicts.append(["search", "palette"]) }
            if name == "instrument-save" { conflicts += [["from", "plugin"], ["from", "update"], ["plugin", "update"]] }
            if !conflicts.isEmpty { schema["not"] = ["anyOf": conflicts.map { ["required": $0] }] }
            if offersAudio {
                let selectors: [JSON] = alternatives.map { ["required": [$0]] }
                let window = selectors + [["not": ["anyOf": selectors]]]
                if oneOf.isEmpty { schema["oneOf"] = window }
                else { schema["allOf"] = [["oneOf": window]] }
            }
        }
        if offersAudio && !supportsAudio { schema["required"] = (Array(required.keys) + ["output"]).sorted() }
        let destructive = name == "edit" || name == "sketch-delete" || name.hasPrefix("sound-") ||
            name.hasPrefix("palette-") || name.hasPrefix("instrument-")
        return ["name": toolName, "description": summary, "inputSchema": schema,
                "annotations": ["readOnlyHint": readOnly, "destructiveHint": destructive,
                                "openWorldHint": false]]
    }
}

enum Canto {
    static let mode = Field.choice(["major", "minor"])
    static let writtenMarks = Articulation.allCases.filter { $0 != .normal }.map(\.rawValue)
    static let revision = Field.integer(1, Int.max - 1)
    static let program = Field.namedNumber("Written instrument name, e.g. Flute, or zero-based GM program", 0, 127)
    static let sound = Field.text("Saved sound ID or unique name, builtin for GM, builtin-drums for the drum kit (117), default for program default")
    static let instrument = Field.text("Configured instrument ID or unique name from canto_instruments, or a built-in ID such as builtin-73")
    static let palette = Field.text("Palette ID or unique name from canto_palettes")
    static let commands: [Command] = {
        let identity: Fields = ["projectId": .text("Expected project ID"), "revision": revision]
        let editOptions: Fields = ["projectId": .text("Previously read project ID, recommended for shared projects"),
                                   "dryRun": .bool, "full": .bool]
        let selection: Fields = identity.merging([
            "track": .text("Track ID"), "bars": .text("One-based inclusive range, e.g. 2-5")
        ]) { old, _ in old }
        let position = Field.namedNumber("Absolute tick or bar:beat[:tick], e.g. 2:3:240", 0, Int(Int32.max))
        let window: Fields = [
            "at": position, "tick": .integer(0, Int(Int32.max)), "seconds": .number(0, Double(Int32.max)),
            "start": position, "end": .namedNumber("Exclusive end paired with start. Tick or bar:beat[:tick].", 0, Int(Int32.max))
        ]
        let arrangement = Field.array(.text("Source bar or inclusive range, e.g. 3 or 5-8. Repeat or reorder up to 10,000 bars."), 1, max: 128)
        let section = Field.object(["bars": .text("One-based inclusive range, e.g. 1-4")],
                                   ["name": .text("Optional section name", maxLength: 128)])
        let review = selection.merging(["operations": Field.operations, "limit": .integer(1, 512)]) { old, _ in old }
        var clip = selection.merging(window) { old, _ in old }
        clip["revision"] = nil
        clip["operations"] = .operations
        clip["arrangement"] = arrangement
        clip["output"] = .text("New .wav file for 48 kHz stereo. Required on MCP 2024-11-05.")
        clip["spot"] = .text("Spot ID")
        clip["context"] = .integer(0, 8)
        clip["builtin"] = .bool
        clip["stereo"] = .bool
        let deliveryHelp = " Previews return delivered=true only when the open editor accepts the draft."
        let proposalHelp = "For a preview, supply revision and either operations or an arrangement of source bars in playback order. " +
            "Select bars in the resulting score." + deliveryHelp
        let clipHelp = "Choose at most one of bars, spot, at, tick, seconds or start with exclusive end. " +
            "Context adds surrounding bars. For the next clip, reuse next with the same project and playback options. " +
            "Inline WAV defaults to mono. Set stereo for two channels. Audio Units require CLI trust."
        return [
            Command("skill", "Get the short composer review guide. No project, arguments or installation required."),
            Command("active", "Find the open Cantovellum project. Check ready before reusing reference (file, projectId and revision). " +
                    "Unsaved changes make ready false. MCP reveals only projects directly inside its root."),
            Command("progress", "Show a short milestone in the matching open project without editing it. " +
                    "Send message with the current revision at the start of multi-step work and between drafts. Verify delivered is true. Use done=true to clear.",
                    ["file"], required: ["revision": revision],
                    options: ["projectId": .text("Expected project ID"), "message": .text("One line, up to 160 characters"), "done": .bool],
                    oneOf: ["message", "done"], readOnly: false),
            Command("list", "List visible local .canto file names in the configured directory, excluding symbolic links."),
            Command("new", "Create a piano score or choose one of blank, template or palette. " +
                    "A palette creates independent parts with the listed names and assignments. Use paletteRevision to reject changes.",
                    ["file"], options: [
                "title": .text(), "bars": .integer(1, 10000), "tempo": .number(20, 400), "blank": .bool,
                "template": .text("Existing .canto project. Keep parts, mix, patches and meter. Clear music and reset mute and solo."),
                "palette": palette, "paletteRevision": revision,
                "key": .integer(-7, 7), "mode": mode,
                "meter": .text("Time signature such as 6/8. Numerator 1-32 and denominator a power of two from 1 to 64.")
            ], readOnly: false),
            Command("demo", "Create the example orchestration.", ["file"], readOnly: false),
            Command("overview", "Start here. Get a project index with timing, brief excerpt, tracks, sketches with intent and guidance, spots and passages. Reuse reference in read, edit, analyze, validate, render or export.",
                    ["file"], options: identity),
            Command("read", "Read the revision, score.brief, motifs (piano sketches), spots (directions), passages (actual uses) and tracks. " +
                    "Check motif intent and guidance, or sketchGuidance for a spot, passage or bar range. " + sketchGuidanceHelp + " " +
                    "Pass the JSON from Copy Reference directly. ProjectId and revision guard against replacement and stale context. " +
                    "Focus on one spot, motif or passage by ID. Sketch notes are in onset order. Bar filters keep overlapping notes in absolute ticks, related spots and the latest prior CCs in openingControls. " +
                    "Set compact to omit impulse samples and Audio Unit state. Set exact for only the requested notes, bars, sketch, spot or passage with pitch names and positions.",
                    ["file"], options: selection.merging([
                        "compact": .bool, "spot": .text("Spot ID"), "motif": .text("Sketch ID"), "passage": .text("Passage ID"),
                        "exact": .bool, "field": .choice(["brief"]),
                        "tick": .integer(0, Int(Int32.max)), "noteIDs": .array(.text("Selected track or sketch note ID"), 1)
                    ]) { old, _ in old }),
            Command("validate", "Check the complete score for structural and playback conflicts. Report unavailable and ignored overrides in warnings.", ["file"], options: identity),
            Command("analyze", "Inspect notes, ranges, mix, sends, inserts and warnings. Supply operations with revision to check proposed music before saving. " +
                    "Track and bars select the proposed score. Effects are in zero-based order on each track and aux. Set playback to verify overrides and playbackTechniqueName in .tracks[0].playback, " +
                    "and inspect .tracks[0].sound.techniques, library status, " +
                    "effective mappings, trigger conflicts and performed timing without loading Audio Units." + deliveryHelp,
                    ["file"], options: selection.merging(["playback": .bool, "operations": .operations]) { old, _ in old }),
            Command("structure", "Map the score or a selection into sections. Check boundaries, texture, harmony.progression, linked themes and recurrences. " +
                    "Infer up to limit sections (default 12) or give sections covering the selection exactly in order. " + proposalHelp,
                    ["file"], options: selection.merging([
                        "operations": .operations, "arrangement": arrangement, "limit": .integer(1, 24),
                        "sections": .array(section, 1, max: 24)
                    ]) { old, _ in old }),
            Command("harmony", "Inspect written attacks, holds, releases, voicing, bass and chord candidates at a point or across a range. " +
                    "Choose exactly one of at, tick, seconds, bars or start with exclusive end. Look up note IDs in notes. " +
                    "Default limit 96 frames. Continue with nextTick. Supply revision with proposed operations." + deliveryHelp,
                    ["file"], options: review.merging(window) { old, _ in old },
                    oneOf: ["at", "tick", "seconds", "bars", "start"]),
            Command("diagnose", "Find unusually quiet or loud attacks and repeated rhythmic patterns with positions, note IDs and rule details. " +
                    "Default limit 96 findings. Continue with offset set to nextOffset. Supply revision with proposed operations." + deliveryHelp,
                    ["file"], options: review.merging(["offset": .integer(0, Int(Int32.max))]) { old, _ in old }),
            Command("listen", "Hear a passage or page from the start. Use source for a full mix starting at tick zero. " + proposalHelp + " " + clipHelp,
                    ["file", "output"], options: clip.merging([
                        "revision": revision,
                        "source": .text("Existing full-mix PCM WAV. Omit operations, arrangement, track and playback engine flags.")
                    ]) { old, _ in old }, readOnly: false),
            Command("compare", "Hear A (original) and B (proposal) in one WAV without saving. Supply revision and exactly one of operations or arrangement. " +
                    "Defaults to the first changed join for an arrangement, changed bars for local edits or the score start. Select B with a window. " +
                    "Default order ab with RMS matching. Set unmatched for gain changes. " + clipHelp + deliveryHelp,
                    ["file", "output"], required: ["revision": revision], options: clip.merging([
                        "originalBars": .text("Optional A range for an arrangement, e.g. 3-4. Defaults to the same position or the original ending."),
                        "order": .choice(["ab", "ba"]), "unmatched": .bool
                    ]) { old, _ in old }, oneOf: ["operations", "arrangement"], readOnly: false),
            Command("edit", "Apply an ordered transaction at the read revision. Pass projectId from read to detect replacement. " +
                    sketchGuidanceHelp + " Use motif.set to replace intent or clear it with null. " +
                    "Use dryRun to preview each sketch or section on the open file without saving. When adding independent sketches, save each as it is ready. " +
                    "Inspect warnings for patch range issues. Set full for a complete proposed preview or saved score. " +
                    "Use notes.set to change a selection, motif.capture to save it as a sketch, and motif.place to insert a variation. " +
                    "Use the first note of a tie and a shared technique for simultaneous attacks. Check warnings after a sound change. " +
                    "480 ticks per quarter. Positions accept ticks or bar:beat:tick with one-based bars and beats." + deliveryHelp,
                    ["file"], required: ["revision": revision, "operations": .operations], options: editOptions, readOnly: false),
            Command("sketch-delete", "Delete a sketch and its links by ID. Notes in the score and spotting directions stay in place. " +
                    "A dry run previews the deletion without saving." + deliveryHelp,
                    ["file"], required: ["revision": revision, "id": .text("Sketch ID from motifs in canto_overview")],
                    options: editOptions, readOnly: false),
            Command("sounds", "List saved sounds and defaults. Filter by program, e.g. Flute, to include built-in playback. " +
                    "Pass sound to inspect .sound.techniques and .sound.mappings. Drum kits include .sound.drumHits. Use technique IDs in canto_edit.",
                    options: ["program": program, "sound": sound]),
            Command("sound-save", "Save one track's patch and map to the library without changing the score. " +
                    "Provide name for a new sound or update and soundRevision to publish a version. " +
                    "Set default to use for new parts. Apply to existing parts separately with sound.apply.",
                    ["file"], required: ["track": .text("Track ID"), "revision": revision],
                    options: instrumentMetadata.merging([
                        "projectId": .text("Project ID from read"), "update": .text("Saved instrument ID"),
                        "soundRevision": revision, "default": .bool
                    ]) { old, _ in old }, readOnly: false),
            Command("sound-default", "Set the sound for future parts only. Use sound builtin with program to reset.",
                    required: ["sound": sound], options: ["program": program, "soundRevision": revision], readOnly: false),
            Command("sound-remove", "Remove one library entry by ID and version. Scores retain their pinned copies.",
                    required: ["sound": .text("Saved sound ID"), "soundRevision": revision], readOnly: false),
            Command("render", "Select audio by output extension. Use .wav for 24-bit PCM, .mp3 for 320 kbps MP3 " +
                    "(requires local LAME or FFmpeg), or .m4a for AAC at 256 kbps or Apple Lossless (codec alac). " +
                    "The codec option is for .m4a only and defaults to aac. Full renders include release and return tails. " +
                    "Choose bars, spot or loop for a fixed-length cycle " +
                    "with pre-roll and no extra tail. Set builtin for a General MIDI preview without plug-ins. " +
                    "Set motif for piano alone, add loop for its exact length or spot to hear it against the score. " +
                    proposalHelp + " Omit motif with an arrangement. " +
                    "Audio Units require trusted CLI rendering.",
                    ["file", "output"], options: selection.merging([
                        "loop": .bool, "builtin": .bool, "codec": .choice(["aac", "alac"]),
                        "bus": .text("mix (default), dry, wet or aux:ID, e.g. aux:hall"),
                        "motif": .text("Piano sketch ID. Omit track, bars and bus."),
                        "spot": .text("Hear this spot with a bar on each side, or add motif to try a sketch here. Omit bars and loop."),
                        "operations": .operations, "arrangement": arrangement
                    ]) { old, _ in old }, readOnly: false),
            Command("import", "Import a MIDI or uncompressed MusicXML file into a new project.",
                    ["source", "file"], readOnly: false),
            Command("export", "Export MIDI or uncompressed MusicXML, selected by destination suffix.",
                    ["file", "output"], options: identity, readOnly: false),
            Command("schema", "Get schemas and examples. Set command to commands for the tool index, markings for written IDs and titles, " +
                    "operations for a summary or an operation such as motif.place for details.",
                    options: ["command": .text("Command or operation name, commands, operations, markings or full. Omit for tool discovery.")])
        ] + instrumentCommands
    }()

    static let operations: Fields = {
        let position = Field.namedNumber("bar:beat:tick, e.g. 2:1:0, or absolute ticks", 0, Int(Int32.max))
        let midi = Field.integer(0, 127)
        let duration = Field.integer(1, Int(Int32.max))
        let id = Field.text("Stable ID")
        let plugin = Field.object(["name": .text(), "type": .text(), "subtype": .text(), "manufacturer": .text()],
                                  ["bypass": .bool, "state": .text("Base64 preset")])
        let track: Fields = [
            "name": .text(), "program": program, "sound": sound, "soundRevision": revision,
            "bypass": .bool, "patch": .text("Patch and edition label for this track"),
            "clef": .choice(Clef.allCases.map(\.rawValue)), "volume": .number(0, 1), "pan": .number(-1, 1),
            "reverb": .number(0, 1), "mute": .bool, "solo": .bool, "instrument": .nullable(.namedObject(instrument, plugin)),
            "instrumentRevision": revision, "hits": hitSelection,
            "effects": .array(plugin, 0)
        ]
        let aux: Fields = [
            "space": .nullable(.choice(ReverbSpace.allCases.filter { $0 != .custom }.map(\.rawValue))),
            "impulse": .text("Local WAV or AIFF impulse file to embed instead of a factory space"),
            "preDelay": .number(0, 250), "decay": .number(0.25, 2),
            "lowCut": .number(20, 2000), "highCut": .number(2000, 20000),
            "volume": .number(0, 2), "mute": .bool, "solo": .bool, "effects": .array(plugin, 0)
        ]
        let note: Fields = ["pitch": .namedNumber("Scientific pitch, e.g. C#4 or Bb3", 0, 127), "start": position]
        var expression: Fields = [
            "duration": duration, "velocity": .namedNumber("ppp, pp, p, mp, mf, f, ff or fff", 1, 127),
            "articulation": .choice(Articulation.allCases.map(\.rawValue)),
            "marks": .marks,
            "slurStart": .bool, "slurEnd": .bool, "tieToNext": .bool,
            "direction": .nullable(.choice(PlayingDirection.allCases.map(\.rawValue)))
        ]
        let sketchMarkings = expression.merging(["staff": Field.choice(["treble", "bass"])]) { old, _ in old }
        let sketchNote = sketchMarkings.merging(["id": id]) { old, _ in old }
        let motifNotes = Field.array(.object(note, sketchNote), 0)
        let techniqueID = Field.text("Patch technique ID from sound.techniques in playback analysis")
        expression["playbackTechnique"] = .nullable(techniqueID)
        let addNote = expression.merging([
            "id": id, "hit": hit, "pitch": .namedNumber("Scientific pitch or selected percussion key. Omit for a named hit.", 0, 127)
        ]) { old, _ in old }
        let notes = Field.array(.object(["start": position], addNote), 1)
        let trigger = Field.object(["kind": .choice(TriggerKind.allCases.map(\.rawValue))], [
            "number": midi, "value": midi, "leadTicks": .integer(0, 480)
        ])
        var fields: Fields = [:]
        func register(_ name: String, _ required: Fields, _ optional: Fields = [:], oneOf: [String] = []) {
            fields[name] = .object(required.merging(["op": .choice([name])]) { old, _ in old }, optional, oneOf: oneOf)
        }
        register("score.set", [:], [
            "title": .text(), "brief": .nullable(.text("Creative direction for the whole score. Null clears it.")),
            "tempo": .number(20, 400), "bars": .integer(1, 10000),
            "numerator": .integer(1, 32), "denominator": .integer(1, 64), "key": .integer(-7, 7), "mode": mode
        ])
        register("loop.set", [:], ["start": position, "end": position, "enabled": .bool, "intro": .bool])
        register("track.add", [:], track.merging(["id": id]) { old, _ in old })
        let copy: Fields = ["id": .text("New unique ID"), "name": .text("Name of the copy")]
        register("track.duplicate", ["source": id], copy)
        register("track.set", ["id": id], track.merging(["clearPatch": .bool]) { old, _ in old })
        register("track.remove", ["id": id])
        register("track.move", ["id": id, "index": .integer(0, Int(Int32.max))])
        register("aux.add", ["name": .text()], aux.merging(["id": id]) { old, _ in old })
        register("aux.set", ["id": id], aux.merging(["name": .text()]) { old, _ in old })
        register("aux.move", ["id": id, "index": .integer(0, AuxChannel.limit - 1)])
        register("aux.remove", ["id": id])
        register("send.set", ["track": id, "aux": id, "level": .number(0, 1)])
        let channel: Fields = ["track": id, "aux": id]
        let slot = Field.integer(0, Int(Int32.max))
        register("effect.add", ["plugin": plugin], channel.merging(["index": slot]) { old, _ in old }, oneOf: ["track", "aux"])
        register("effect.set", ["index": slot, "bypass": .bool], channel, oneOf: ["track", "aux"])
        register("effect.move", ["index": slot, "to": slot], channel, oneOf: ["track", "aux"])
        register("effect.remove", ["index": slot], channel, oneOf: ["track", "aux"])
        register("sound.apply", ["track": id, "sound": sound], ["soundRevision": revision, "hits": hitSelection])
        register("instrument.apply", ["track": id, "instrument": instrument], ["instrumentRevision": revision, "hits": hitSelection])
        register("sound.template", ["track": id, "template": .choice(SoundTemplate.allCases.map(\.rawValue))])
        register("sound.technique.set", ["track": id, "id": id, "name": .text(), "trigger": trigger])
        register("sound.technique.remove", ["track": id, "id": techniqueID])
        register("sound.technique.reset", ["track": id])
        register("sound.map.reset", ["track": id], ["written": .choice(Articulation.allCases.map(\.rawValue))])
        register("sound.map", ["track": id, "written": .choice(Articulation.allCases.map(\.rawValue))], [
            "techniqueId": .nullable(techniqueID),
            "technique": .text("Played technique name"), "match": .choice(TechniqueMatch.allCases.map(\.rawValue)),
            "trigger": trigger,
            "gate": .number(0.05, 2), "velocity": .integer(-126, 126), "repeatTremolo": .bool
        ])
        register("note.add", ["track": id, "start": position], addNote)
        register("notes.add", ["track": id, "notes": notes])
        let notePatch = note.merging(expression) { old, _ in old }
        register("note.set", ["id": id, "track": id], notePatch.merging(["hit": hit]) { old, _ in old })
        register("note.remove", ["id": id, "track": id])
        let selection: Fields = ["noteIDs": .array(id, 1), "bars": .text("One-based bars, e.g. 2-5. Select attacks only."),
                                 "passage": .text("Passage ID on this track")]
        func registerSelection(_ name: String, _ optional: Fields = [:]) {
            register(name, ["track": id], selection.merging(optional) { old, _ in old }, oneOf: selection.keys.sorted())
        }
        registerSelection("notes.set", expression.merging([
            "transpose": .integer(-127, 127), "shift": .integer(-Int(Int32.max), Int(Int32.max)),
            "velocityDelta": .integer(-126, 126), "hit": hit
        ]) { old, _ in old })
        registerSelection("notes.remove")
        registerSelection("notes.duplicate", [
            "target": .text("Destination track ID. Defaults to the original track."),
            "start": position, "transpose": .integer(-127, 127)
        ])
        registerSelection("loop.selection")
        register("cc.set", ["track": id, "tick": position, "number": midi, "value": midi])
        register("cc.remove", ["track": id, "tick": position, "number": midi])
        register("cc.ramp", ["track": id, "start": position, "end": position,
                             "from": midi, "to": midi], ["step": duration, "number": midi])
        let point = Field.object(["tick": position, "value": midi], ["step": duration])
        register("cc.curve", ["track": id, "points": .array(point, 2)], ["number": midi, "step": duration])
        register("marker.set", ["tick": position, "name": .text()])
        register("marker.remove", ["tick": position])
        let prose = Field.nullable(.text("Free-form musical intent. Null clears it."))
        let length = Field.nullable(duration)
        let values = Field.object([:], [
            "prominence": .choice(SketchIntent.Prominence.allCases.map(\.rawValue)),
            "fidelity": .choice(SketchIntent.Fidelity.allCases.map(\.rawValue)),
            "recurrence": .choice(SketchIntent.Recurrence.allCases.map(\.rawValue))
        ])
        let bar = Field.integer(1, 10000)
        let location = Field.object([:], [
            "spotID": .text("Score spot ID"), "startBar": bar, "endBar": bar,
            "withhold": .bool, "values": values
        ], oneOf: ["spotID", "startBar"], together: ["startBar", "endBar"])
        let intent = Field.nullable(.object(["scope": .choice(SketchIntent.Scope.allCases.map(\.rawValue))],
                                            ["defaults": values, "locations": .array(location, 0)]))
        registerSelection("motif.capture", ["id": id, "name": .text(), "text": prose])
        register("motif.duplicate", ["source": id], copy)
        register("motif.define", ["name": .text()], ["id": id, "text": prose, "notes": motifNotes, "length": length, "intent": intent])
        register("motif.set", ["id": id], ["name": .text(), "text": prose, "length": length, "intent": intent])
        register("motif.note.add", note.merging(["motif": id]) { old, _ in old }, sketchNote)
        register("motif.note.set", ["motif": id, "id": id], note.merging(sketchMarkings) { old, _ in old })
        register("motif.note.remove", ["motif": id, "id": id])
        register("motif.remove", ["id": id])
        let sourceID = Field.text("Original note ID in the sketch")
        register("motif.place", ["id": id, "track": id], [
            "start": position, "spot": .text("Link this spot. Its onset is the default start."),
            "alignNote": .text("Sketch note ID whose attack lands on the spot. Omit start."),
            "noteIDs": .array(sourceID, 1),
            "overrides": .array(.object(["id": sourceID], notePatch), 1),
            "passageIDs": .array(.text("New unique passage ID, one per repeat"), 1),
            "transpose": .integer(-127, 127), "stretch": .number(0.01, 100),
            "invertAround": midi, "retrograde": .bool, "count": .integer(1, 1024), "interval": duration,
            "velocity": expression["velocity"]!
        ])
        let elapsed = Field.number(0, Double(Int32.max))
        let spot: Fields = [
            "name": .nullable(.text("Optional title. Without one, the app shows the first line of text.")),
            "text": prose, "motif": .nullable(id), "tick": position, "endTick": .nullable(position),
            "seconds": elapsed, "endSeconds": .nullable(elapsed)
        ]
        register("spot.add", [:], spot.merging(["id": id]) { old, _ in old })
        register("spot.set", ["id": id], spot)
        register("spot.remove", ["id": id])
        let links: Fields = ["motif": .nullable(id), "spot": .nullable(id)]
        let passage: Fields = ["track": id, "noteIDs": .array(id, 1)]
        register("passage.add", passage, links.merging(["id": id]) { old, _ in old })
        register("passage.set", ["id": id], passage.merging(links) { old, _ in old })
        register("passage.remove", ["id": id])
        return fields
    }()
}
