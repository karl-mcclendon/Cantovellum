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

    var response: JSON {
        ["ok": false, "error": details.merging(["code": code, "message": message]) { _, new in new }]
    }
}

indirect enum Field {
    case text(String = "")
    case choice([String])
    case integer(Int, Int)
    case number(Double, Double)
    case bool
    case nullable(Field)
    case namedNumber(String, Int, Int)
    case object(Fields, Fields)
    case array(Field, Int)
    case operations

    var schema: JSON {
        switch self {
        case .text(let description):
            var value: JSON = ["type": "string", "minLength": 1]
            if !description.isEmpty { value["description"] = description }
            return value
        case .choice(let values): return ["type": "string", "enum": values]
        case .integer(let min, let max): return ["type": "integer", "minimum": min, "maximum": max]
        case .number(let min, let max): return ["type": "number", "minimum": min, "maximum": max]
        case .bool: return ["type": "boolean"]
        case .nullable(let field): return ["anyOf": [field.schema, ["type": "null"]]]
        case .namedNumber(let description, let min, let max):
            return ["anyOf": [Field.text(description).schema, Field.integer(min, max).schema]]
        case .object(let required, let optional):
            let fields = required.merging(optional) { old, _ in old }
            return ["type": "object", "properties": fields.mapValues(\.schema),
                    "required": required.keys.sorted(), "additionalProperties": false]
        case .array(let item, let minimum):
            return ["type": "array", "items": item.schema, "minItems": minimum]
        case .operations:
            let variants = Canto.operations.keys.sorted().compactMap { Canto.operations[$0]?.schema }
            return ["type": "array", "items": ["oneOf": variants], "minItems": 1]
        }
    }

    func check(_ value: Any, _ path: String) throws {
        let number = (value as? NSNumber).flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? nil : $0 }
        switch self {
        case .text:
            guard let text = value as? String, !text.isEmpty else { throw Failure("\(path) requires a string") }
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
        case .object(let required, let optional):
            guard let object = value as? JSON else { throw Failure("\(path) requires an object") }
            for key in required.keys.sorted() where object[key] == nil {
                throw Failure("Missing \(path).\(key)")
            }
            for key in object.keys.sorted() {
                guard let field = required[key] ?? optional[key] else { throw Failure("Unknown field \(path).\(key)") }
                try field.check(object[key]!, "\(path).\(key)")
            }
        case .array(let item, let minimum):
            guard let items = value as? [Any], items.count >= minimum else {
                throw Failure("\(path) requires an array with at least \(minimum) elements")
            }
            for (index, element) in items.enumerated() { try item.check(element, "\(path)[\(index)]") }
        case .operations:
            guard let items = value as? [JSON], !items.isEmpty else {
                throw Failure("\(path) requires a nonempty array of edit objects")
            }
            for (index, item) in items.enumerated() {
                guard let name = item["op"] as? String, let field = Canto.operations[name] else {
                    throw Failure("Unknown or missing \(path)[\(index)].op. See canto schema edit")
                }
                try field.check(item, "\(path)[\(index)]")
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
    let readOnly: Bool

    init(_ name: String, _ summary: String, _ positional: [String] = [], required: Fields = [:],
         options: Fields = [:], readOnly: Bool = true) {
        self.name = name
        self.summary = summary
        self.positional = positional
        self.required = positional.reduce(into: required) {
            $0[$1] = .text($1 == "file" ? "Project file with .canto extension" : "File path")
        }
        self.options = options
        self.readOnly = readOnly
    }

    var input: Field { .object(required, options) }

    var tool: JSON {
        ["name": "canto_" + name, "description": summary, "inputSchema": input.schema,
         "annotations": ["readOnlyHint": readOnly, "destructiveHint": name == "edit", "openWorldHint": false]]
    }
}

enum Canto {
    static let mode = Field.choice(["major", "minor"])
    static let commands: [Command] = {
        let selection: Fields = ["track": .text("Track ID"), "bars": .text("One-based inclusive range, e.g. 2-5")]
        return [
            Command("list", "List visible local .canto file names in the configured directory, excluding symbolic links."),
            Command("new", "Create a score with piano, blank for no tracks, or template for an existing ensemble. " +
                    "Template and blank are mutually exclusive. Options override the inherited project settings.",
                    ["file"], options: [
                "title": .text(), "bars": .integer(1, 10000), "tempo": .number(20, 400), "blank": .bool,
                "template": .text("Existing .canto project. Keep parts, mix, patches and meter. Clear music and reset mute and solo."),
                "key": .integer(-7, 7), "mode": mode,
                "meter": .text("Time signature such as 6/8. Numerator 1-32 and denominator a power of two from 1 to 64.")
            ], readOnly: false),
            Command("demo", "Create the example orchestration.", ["file"], readOnly: false),
            Command("read", "Read the score and revision. Filters keep overlapping notes in absolute ticks. " +
                    "Bar filters include the latest prior CCs in openingControls. Set compact to replace Audio Unit state data with hasState flags.",
                    ["file"], options: selection.merging(["compact": .bool]) { old, _ in old }),
            Command("validate", "Validate the complete score and return its revision.", ["file"]),
            Command("analyze", "Report track ranges, peak polyphony and voice warnings with first collision bar, tick and note IDs.",
                    ["file"], options: selection),
            Command("edit", "Apply an ordered transaction at the read revision. Pass projectId from read to detect replacement. " +
                    "dryRun previews without saving. Set full for the entire score. " +
                    "480 ticks per quarter. Positions accept ticks or bar:beat:tick with one-based bars and beats.",
                    ["file"], required: ["revision": .integer(1, Int.max - 1), "operations": .operations],
                    options: ["projectId": .text("Previously read project ID, recommended for shared projects"),
                              "dryRun": .bool, "full": .bool], readOnly: false),
            Command("instruments", "List General MIDI names, zero-based programs, families and clefs."),
            Command("plugins", "List registered Audio Unit instruments and effects without loading them."),
            Command("render", "Export WAV with two seconds of release. Choose bars or loop for a fixed-length cycle " +
                    "with pre-roll and no extra tail. Audio Units require trusted CLI rendering.",
                    ["file", "output"], options: selection.merging(["loop": .bool]) { old, _ in old }, readOnly: false),
            Command("import", "Import a MIDI or uncompressed MusicXML file into a new project.",
                    ["source", "file"], readOnly: false),
            Command("export", "Export MIDI or uncompressed MusicXML, selected by destination suffix.",
                    ["file", "output"], readOnly: false),
            Command("schema", "Get schemas and examples. Set command to an operation such as motif.place or use operations for a summary.",
                    options: ["command": .text("Command name without canto_, operation name, or operations")])
        ]
    }()

    static let operations: Fields = {
        let position = Field.namedNumber("bar:beat:tick, e.g. 2:1:0, or absolute ticks", 0, Int(Int32.max))
        let midi = Field.integer(0, 127)
        let duration = Field.integer(1, Int(Int32.max))
        let id = Field.text("Stable ID")
        let plugin = Field.object(["name": .text(), "type": .text(), "subtype": .text(), "manufacturer": .text()],
                                  ["bypass": .bool, "state": .text("Base64 preset")])
        let track: Fields = [
            "name": .text(), "program": .namedNumber("General MIDI instrument name", 0, 127),
            "clef": .choice(Clef.allCases.map(\.rawValue)), "volume": .number(0, 1), "pan": .number(-1, 1),
            "reverb": .number(0, 1), "mute": .bool, "solo": .bool, "instrument": .nullable(plugin),
            "effects": .array(plugin, 0)
        ]
        let note: Fields = ["pitch": .namedNumber("Scientific pitch, e.g. C#4 or Bb3", 0, 127), "start": position]
        let expression: Fields = [
            "duration": duration, "velocity": .namedNumber("ppp, pp, p, mp, mf, f, ff or fff", 1, 127),
            "articulation": .choice(Articulation.allCases.map(\.rawValue))
        ]
        let addNote = expression.merging(["id": id]) { old, _ in old }
        let notes = Field.array(.object(note, addNote), 1)
        var fields: Fields = [:]
        func register(_ name: String, _ required: Fields, _ optional: Fields = [:]) {
            fields[name] = .object(required.merging(["op": .choice([name])]) { old, _ in old }, optional)
        }
        register("score.set", [:], [
            "title": .text(), "tempo": .number(20, 400), "bars": .integer(1, 10000),
            "numerator": .integer(1, 32), "denominator": .integer(1, 64), "key": .integer(-7, 7), "mode": mode
        ])
        register("loop.set", [:], ["start": position, "end": position, "enabled": .bool])
        register("track.add", [:], track.merging(["id": id]) { old, _ in old })
        register("track.set", ["id": id], track)
        register("track.remove", ["id": id])
        register("track.move", ["id": id, "index": .integer(0, Int(Int32.max))])
        register("note.add", note.merging(["track": id]) { old, _ in old }, addNote)
        register("notes.add", ["track": id, "notes": notes])
        register("note.set", ["id": id, "track": id], note.merging(expression) { old, _ in old })
        register("note.remove", ["id": id, "track": id])
        register("cc.set", ["track": id, "tick": position, "number": midi, "value": midi])
        register("cc.remove", ["track": id, "tick": position, "number": midi])
        register("cc.ramp", ["track": id, "start": position, "end": position,
                             "from": midi, "to": midi], ["step": duration, "number": midi])
        register("marker.set", ["tick": position, "name": .text()])
        register("marker.remove", ["tick": position])
        register("motif.define", ["name": .text(), "notes": notes], ["id": id])
        register("motif.remove", ["id": id])
        register("motif.place", ["id": id, "track": id, "start": position], [
            "transpose": .integer(-127, 127), "stretch": .number(0.01, 100),
            "invertAround": midi, "retrograde": .bool, "count": .integer(1, 1024), "interval": duration,
            "velocity": expression["velocity"]!
        ])
        return fields
    }()
}
