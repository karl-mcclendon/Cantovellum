import Foundation
import ScoreCore

extension Canto {
    private static let guides: [String: (description: String, example: JSON)] = [
        "score.set": ("Patch project settings. Key counts signed fifths. Set mode to major or minor. Tempo uses quarter notes per minute. " +
                      "Changing meter preserves existing ticks. The denominator must be a power of two.",
                      ["bars": 16, "tempo": 108, "numerator": 6, "denominator": 8, "key": -1, "mode": "minor"]),
        "loop.set": ("Set an exclusive loop end. In a four-bar project, 5:1:0 is the final boundary.",
                     ["start": "1:1:0", "end": "5:1:0", "enabled": true]),
        "track.add": ("Add a track. Choose a stable ID to refer to it later in the same batch. " +
                      "The program supplies the default name and clef. List choices with canto instruments.",
                      ["id": "vln", "program": "Violin", "pan": -0.25]),
        "track.set": ("Patch a track by ID. Use instrument:null for the built-in player and effects:[] to clear inserts. " +
                      "For Audio Units copy component objects from canto plugins.",
                      ["id": "vln", "volume": 0.76, "reverb": 0.18, "mute": false]),
        "track.move": ("Move a track to a zero-based staff index.", ["id": "vln", "index": 0]),
        "track.remove": ("Remove a track including its notes and controller data.", ["id": "vln"]),
        "note.add": ("Insert a note. Duration defaults to 480 ticks, velocity to 88, articulation to normal. " +
                     "Return assigned IDs in results.", ["track": "vln", "id": "n1", "pitch": "Bb4",
                                                         "start": "1:1:0", "duration": 720, "velocity": "mf"]),
        "notes.add": ("Add notes to one track. Each defaults to 480 ticks, velocity 88 and normal articulation. Use identical starts for chords.",
                      ["track": "vln", "notes": [["start": 0, "pitch": "D4"], ["start": 480, "pitch": "F#4"]]]),
        "note.set": ("Patch only the supplied fields on a note identified by track and note IDs.",
                     ["track": "vln", "id": "n1", "pitch": "C5", "articulation": "tenuto"]),
        "note.remove": ("Remove one note by ID from its track.", ["track": "vln", "id": "n1"]),
        "cc.set": ("Replace all points for this controller at one tick. CC11 controls expression.",
                   ["track": "vln", "number": 11, "tick": 0, "value": 64]),
        "cc.remove": ("Remove all points for this controller at one tick.", ["track": "vln", "number": 11, "tick": 0]),
        "cc.ramp": ("Replace points on the chosen controller across an inclusive range, interpolating from and to. " +
                    "Defaults to CC11 every 120 ticks. At the project boundary the final point moves to the last valid tick.",
                    ["track": "vln", "start": "1:1:0", "end": "2:1:0", "from": 48, "to": 110]),
        "marker.set": ("Replace markers at a tick with the specified label.", ["tick": "3:1:0", "name": "Answer"]),
        "marker.remove": ("Remove all markers at a tick.", ["tick": "3:1:0"]),
        "motif.define": ("Create or replace a pattern. Starts are relative to the pattern origin. " +
                         "Changing a pattern leaves all previously inserted notes untouched.",
                         ["id": "rise", "name": "Rise", "notes": [["pitch": "D4", "start": 0, "duration": 240],
                                                                 ["pitch": "E4", "start": 240, "duration": 240]]]),
        "motif.place": ("Insert ordinary notes from a defined pattern. Reverse time with retrograde, scale timing by " +
                        "stretch, invert around a MIDI pitch, then transpose in semitones. Velocity overrides all notes. " +
                        "Count defaults to one. Interval is the start-to-start distance in ticks and defaults to the " +
                        "scaled pattern length. Return fresh note IDs in results.",
                        ["id": "rise", "track": "vln", "start": "3:1:0", "count": 2, "interval": 960,
                         "stretch": 2, "transpose": 7, "velocity": "mp"]),
        "motif.remove": ("Remove a saved pattern. Existing notes stay editable.", ["id": "rise"])
    ]

    static func guide(_ focus: String?) throws -> JSON {
        var result: JSON = [
            "ppq": Score.ppq,
            "timing": "Use integer ticks or bar:beat:tick. Bar and beat start at 1, tick at 0. " +
                      "Beat length is 1920 / denominator. In 6/8, 2:2:30 is tick 1710. " +
                      "Duration defaults to 480 ticks in all meters. Use 240 for an eighth note. Interval and step use ticks."
        ]
        if focus == "operations" {
            result["operations"] = guides.mapValues(\.description)
        } else if let focus, let operation = operations[focus], let info = guides[focus] {
            var example = info.example
            example["op"] = focus
            result["operation"] = focus
            result["description"] = info.description
            result["inputSchema"] = operation.schema
            result["example"] = example
        } else {
            let selected = commands.filter { focus == nil || $0.name == focus }
            guard !selected.isEmpty else { throw Failure("Unknown command or operation. Try canto schema operations") }
            result["tools"] = selected.map(\.tool)
        }
        return result
    }
}
