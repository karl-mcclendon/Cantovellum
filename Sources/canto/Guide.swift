import Foundation
import ScoreCore

extension Canto {
    private static let guides: [String: (description: String, example: JSON)] = [
        "score.set": ("Patch project settings. Key counts signed fifths. Set mode to major or minor. Tempo uses quarter notes per minute. " +
                      "Changing meter preserves existing ticks. The denominator must be a power of two.",
                      ["bars": 16, "tempo": 108, "numerator": 6, "denominator": 8, "key": -1, "mode": "minor"]),
        "loop.set": ("Set the cycle with an exclusive end. With enabled and intro true, playback before the cycle " +
                     "continues into it once. Only the cycle repeats. New scores default to intro false.",
                     ["start": "3:1:0", "end": "5:1:0", "enabled": true, "intro": true]),
        "track.add": ("Add a track. Choose a stable ID to refer to it later in the same batch. " +
                      "Program sets written instrument and clef. New parts use its default sound unless explicitly overridden. " +
                      "See canto sounds --program Flute. Use instrument for a raw Audio Unit.",
                      ["id": "fl", "name": "Bob", "program": "Flute", "sound": "default", "pan": -0.25]),
        "track.set": ("Patch one part. Set bypass true to temporarily use built-in playback and retain a pinned Audio Unit. " +
                      "Use instrument:null to replace it permanently. Use effects:[] to clear inserts. " +
                      "Use patch for the edition and patch label or clearPatch:true to remove only the label. " +
                      "Reverb sets the send to aux ID hall. Use send.set for any aux. Copy Audio Unit components from canto plugins.",
                      ["id": "vln", "volume": 0.76, "reverb": 0.18, "mute": false]),
        "track.move": ("Move a track to a zero-based staff index.", ["id": "vln", "index": 0]),
        "track.remove": ("Remove a track including its notes and controller data.", ["id": "vln"]),
        "aux.add": ("Add an aux return. Set space to a bundled room or impulse to a WAV or AIFF file. " +
                    "Omit both for an effects-only return. New sends start off.",
                    ["id": "church", "name": "Church", "space": "grand"]),
        "aux.set": ("Patch a return by ID. Use space:null to remove convolution, impulse to embed a WAV or AIFF file, " +
                    "or effects:[] to clear inserts. Pre-delay uses milliseconds, decay is a multiplier, cuts use Hz and volume is linear.",
                    ["id": "hall", "space": "symphonic", "preDelay": 30, "decay": 1.1, "lowCut": 110, "highCut": 8000]),
        "aux.move": ("Move an aux to a zero-based return index.", ["id": "hall", "index": 0]),
        "aux.remove": ("Remove an aux and all sends to it.", ["id": "hall"]),
        "send.set": ("Set a post-fader send from a track to an aux. Linear level runs from 0 (off) to 1 (unity).",
                     ["track": "vln", "aux": "hall", "level": 0.2]),
        "sound.apply": ("Pin the current library version by ID or unique name. Optional soundRevision rejects a changed version. " +
                        "Use builtin to replace the sound or default to adopt this instrument's current default. Retains mix and music.",
                        ["track": "fl", "sound": "Airy flute", "soundRevision": 1]),
        "sound.template": ("Set the Audio Unit instrument on the track first. Replace one part's mapping rows. " +
                           "Flute templates start with unverified triggers and use built-in " +
                           "timing until configured. Confirm the loaded instrument and patch. Use sound.map to assign triggers.",
                           ["track": "fl", "template": "bbcsoCoreFlute"]),
        "sound.technique.set": ("Add or replace one articulation by ID. Supply its name and complete trigger. " +
                                "Use an unused MIDI key (0–127). Check sound.firstFreeKeyswitch against the loaded patch. " +
                                "Linked written mappings follow edits. Use sound-save to reuse this catalog in other scores.",
                                ["track": "hn", "id": "flutter", "name": "Flutter", "trigger": ["kind": "keyswitch", "number": 14]]),
        "sound.technique.remove": ("Remove an articulation by ID. Reassign or clear its note overrides and written mappings in the same edit.",
                                   ["track": "hn", "id": "flutter"]),
        "sound.technique.reset": ("Restore the catalog and its linked triggers. Use sound.map.reset to restore written rules.", ["track": "hn"]),
        "sound.map.reset": ("Restore an original written rule, including match and trigger. Omit written to restore all rules. " +
                            "Use sound.map with techniqueId null for generic fallback instead.",
                            ["track": "hn", "written": "staccato"]),
        "sound.map": ("Edit a written mapping. Select a patch technique by techniqueId, or enter technique and trigger manually. " +
                      "Set techniqueId to null alone to clear the explicit mapping. Use sound-save separately to reuse it. Gate scales note length, " +
                      "velocity adds a signed offset. A MIDI trigger sets gate to 1 and disables mechanical repetition unless " +
                      "overridden. Load an Audio Unit, then map normal and other switches together. The final map must use one switch kind and CC number. " +
                      "Keyswitch numbers are MIDI pitches. Controller numbers are 0–119 and require value. " +
                      "Use unverified for an unknown switch, none for no switch. Analyze with playback to inspect actual results.",
                      ["track": "fl", "written": "staccato", "technique": "Shorten Long", "match": "fallback", "gate": 0.4]),
        "note.add": ("Insert a note. Duration defaults to 480 ticks, velocity to 88, articulation to normal. " +
                     "Return assigned IDs in results.", ["track": "vln", "id": "n1", "pitch": "Bb4",
                                                         "start": "1:1:0", "duration": 720, "velocity": "mf"]),
        "notes.add": ("Add notes to one track. Each defaults to 480 ticks, velocity 88 and normal articulation. Use identical starts for chords.",
                      ["track": "vln", "notes": [["start": 0, "pitch": "D4"], ["start": 480, "pitch": "F#4"]]]),
        "note.set": ("Patch supplied fields by track and note IDs. Use articulation for one mark or marks for combinations. " +
                     "Clear with marks:[] or articulation:normal. Use slurStart and slurEnd on phrase endpoints. " +
                     "tieToNext joins an adjacent same-pitch note. Direction persists until changed. Set null to clear it. " +
                     "Set playbackTechnique to a playable sound.techniques ID on the first note of a tie, or null to follow the score. " +
                     "Set the same technique on simultaneous attacks in one edit.",
                     ["track": "vln", "id": "n1", "pitch": "C5", "marks": ["staccato", "accent"]]),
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
        if focus == "markings" {
            result["markings"] = Articulation.allCases.map { mark in
                ["written": mark.rawValue, "title": mark.title, "group": mark.group.rawValue]
            }
        } else if focus == "operations" {
            result["operations"] = guides.mapValues(\.description)
        } else if let focus, let operation = operations[focus], let info = guides[focus] {
            var example = info.example
            example["op"] = focus
            result["operation"] = focus
            result["description"] = info.description
            result["inputSchema"] = operation.schema
            result["example"] = example
        } else {
            let selected = commands.filter { focus == nil || $0.name == focus || $0.toolName == focus }
            guard !selected.isEmpty else { throw Failure("Unknown command or operation. Try canto schema operations") }
            result["tools"] = selected.map(\.tool)
        }
        return result
    }
}
