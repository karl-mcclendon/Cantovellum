import Foundation
import ScoreCore

extension Canto {
    static let sketchGuidanceHelp = "Follow the composer's sketch guidance when orchestrating. " +
        "Preserve existing notes unless asked to change them. Sketch directions do not change playback."

    private static let intentHelp = "Omit intent to keep it, supply the entire object to replace it, or null to clear it. " +
        "Global applies across the score. Local applies only at listed locations. Ask before placing an unassigned local sketch. " +
        "Use a spotID or inclusive startBar and endBar. Bar ranges cannot overlap. " +
        "A spot inherits missing fields from its bars, then defaults. Continuous use needs a span. " +
        "Set withhold to true and omit values to leave the sketch out there. " + sketchGuidanceHelp

    private static let commandExamples: [String: JSON] = [
        "skill": [:],
        "new": ["file": "cue.canto", "palette": "Chamber", "paletteRevision": 1],
        "plugins": ["search": "BBCSO"],
        "instruments": ["search": "Flute"],
        "instrument-save": ["name": "Airy flute", "from": "builtin-73", "family": "Woodwinds", "partName": "Flute",
                            "rules": [["op": "sound.map", "written": "staccato", "gate": 0.35]]],
        "instrument-remove": ["instrument": "instrument-id", "instrumentRevision": 1],
        "palettes": ["palette": "Chamber"],
        "palette-save": ["name": "Chamber", "parts": [["name": "Flute I", "instrument": "Airy flute"],
                                                       ["name": "Flute II", "instrument": "Airy flute"]]],
        "palette-capture": ["file": "cue.canto", "revision": 2, "name": "Concert Draft"],
        "palette-remove": ["palette": "palette-id", "paletteRevision": 1],
        "sketch-delete": ["file": "cue.canto", "id": "rise", "revision": 2, "dryRun": true],
        "structure": ["file": "cue.canto", "bars": "1-4", "sections": [["bars": "1-2", "name": "A"], ["bars": "3-4"]]],
        "harmony": ["file": "cue.canto", "at": "2:3"],
        "diagnose": ["file": "cue.canto", "bars": "1-4", "limit": 12],
        "listen": ["file": "cue.canto", "bars": "1-2", "builtin": true],
        "compare": ["file": "cue.canto", "bars": "1-2", "builtin": true, "revision": 2,
                    "operations": [["op": "notes.set", "track": "lead", "bars": "1-2", "velocityDelta": -8]]]
    ]

    private static let guides: [String: (description: String, example: JSON)] = [
        "score.set": ("Patch project settings. Set brief to free-form direction or null to clear it. " +
                      "Key counts signed fifths. Set mode to major or minor. Tempo uses quarter notes per minute. " +
                      "Changing meter preserves existing ticks. The denominator must be a power of two.",
                      ["brief": "Hold the bass back until Mara looks up.", "bars": 16, "tempo": 60]),
        "loop.set": ("Set the cycle with an exclusive end. With enabled and intro true, playback before the cycle " +
                     "continues into it once. Only the cycle repeats. New scores default to intro false.",
                     ["start": "3:1:0", "end": "5:1:0", "enabled": true, "intro": true]),
        "loop.selection": ("Enable the cycle from first attack to last release. Choose noteIDs, passage or bars (attacks only) on one track.",
                           ["track": "vln", "passage": "answer"]),
        "track.add": ("Add a part. Choose an instrument by ID or name from canto instruments. " +
                      "Omit name and clef to use its suggestions. Supply instrumentRevision to reject changes. " +
                      "Select hits from drumHits for percussion, e.g. instrument builtin-drums with hits [\"snare\",\"triangle\"]. " +
                      "Alternatively set program for its default sound or supply an Audio Unit object in instrument.",
                      ["id": "fl", "name": "Flute I", "instrument": "Airy flute", "instrumentRevision": 1]),
        "track.set": ("Patch one part. Set bypass true to temporarily use built-in playback and retain a pinned Audio Unit. " +
                      "Replace hits to set a percussion layout. Set hits to null on an empty part to return to the whole kit. " +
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
        "effect.add": ("Append an insert to a track or aux, or supply a zero-based index. Use a component from canto plugins.",
                       ["track": "vln", "plugin": ["type": "aufx", "subtype": "dely", "manufacturer": "appl", "name": "AUDelay"]]),
        "effect.set": ("Bypass or enable one insert on a track or aux. Use the zero-based index from analyze. Preset data is preserved.",
                       ["track": "vln", "index": 0, "bypass": true]),
        "effect.move": ("Move one insert on a track or aux from index to its new zero-based position, retaining presets.",
                        ["aux": "hall", "index": 1, "to": 0]),
        "effect.remove": ("Remove one insert on a track or aux by zero-based index. Later indices shift down.",
                          ["track": "vln", "index": 0]),
        "instrument.apply": ("Assign a configured instrument to one part by ID or unique name. " +
                             "Omit instrumentRevision to use the current version. Preserves name, clef, mix and music. " +
                             "Existing percussion attacks are remapped by hit ID. The new kit must contain the selected hits. " +
                             "Check warnings for existing note overrides and preview with dryRun before saving.",
                             ["track": "fl", "instrument": "Airy flute", "instrumentRevision": 1]),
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
                     "Supply pitch for pitched parts or hit by name or ID for percussion. Omit both on a single-hit staff. " +
                     "Return assigned IDs in results.", ["track": "vln", "id": "n1", "pitch": "Bb4",
                                                         "start": "1:1:0", "duration": 720, "velocity": "mf"]),
        "notes.add": ("Add notes to one track. Each defaults to 480 ticks, velocity 88 and normal articulation. " +
                      "Use pitch on pitched parts or hit on a named percussion staff. Give different hits the same start to play together.",
                      ["track": "vln", "notes": [["start": 0, "pitch": "D4"], ["start": 480, "pitch": "F#4"]]]),
        "note.set": ("Patch supplied fields by track and note IDs. Use articulation for one mark or marks for combinations. " +
                     "Change a named percussion note with hit. Omit pitch and playbackTechnique for that change. " +
                     "Clear with marks:[] or articulation:normal. Use slurStart and slurEnd on phrase endpoints. " +
                     "tieToNext joins an adjacent same-pitch note. Direction persists until changed. Set null to clear it. " +
                     "Set playbackTechnique to a playable sound.techniques ID on the first note of a tie, or null to follow the score. " +
                     "Set the same technique on simultaneous attacks in one edit.",
                     ["track": "vln", "id": "n1", "pitch": "C5", "marks": ["staccato", "accent"]]),
        "note.remove": ("Remove one note by ID from its track.", ["track": "vln", "id": "n1"]),
        "notes.set": ("Choose exactly one of noteIDs, passage or bars on a track. Bars select notes starting in that range. " +
                      "Use hit to reassign percussion attacks. " +
                      "Transpose in semitones, shift in ticks, or set common note fields. Use velocityDelta to preserve relative dynamics or velocity to set a single level. IDs and links stay intact.",
                      ["track": "vln", "bars": "2-3", "transpose": 2, "shift": 120, "velocityDelta": -8]),
        "notes.remove": ("Delete notes on one track by noteIDs, passage or bars (attacks only). Empty passage links are removed.",
                         ["track": "vln", "noteIDs": ["n1", "n2"]]),
        "notes.duplicate": ("Copy noteIDs, passage or bars (attacks only) to a new start and optional target track. " +
                            "Copy named percussion to a staff with the same hit IDs. " +
                            "Default to the end of the selection on the same track. Transpose in semitones. Copies get fresh IDs and no passage links.",
                            ["track": "vln", "bars": "1-2", "start": "3:1:0", "transpose": -5]),
        "track.duplicate": ("Copy a part after its source, preserving the sound, effects, mix, notes and controls. The new notes have fresh IDs.",
                            ["source": "vln", "id": "vln2", "name": "Violin II"]),
        "cc.set": ("Replace all points for this controller at one tick. CC11 controls expression.",
                   ["track": "vln", "number": 11, "tick": 0, "value": 64]),
        "cc.remove": ("Remove all points for this controller at one tick.", ["track": "vln", "number": 11, "tick": 0]),
        "cc.ramp": ("Replace points on the chosen controller across an inclusive range, interpolating from and to. " +
                    "Defaults to CC11 every 120 ticks. At the project boundary the final point moves to the last valid tick.",
                    ["track": "vln", "start": "1:1:0", "end": "2:1:0", "from": 48, "to": 110]),
        "cc.curve": ("Replace one controller lane between two or more points in strictly increasing tick order. " +
                     "Interpolate linearly, including each anchor once. Defaults to CC11 every 120 ticks. " +
                     "A point's step controls the segment to the next point. Omit step on the final point. " +
                     "A project-end anchor moves to the last valid tick.",
                     ["track": "vln", "number": 11, "step": 120, "points": [
                        ["tick": "1:1:0", "value": 48], ["tick": "2:1:0", "value": 110, "step": 240],
                        ["tick": "3:1:0", "value": 64]]]),
        "marker.set": ("Replace markers at a tick with the specified label.", ["tick": "3:1:0", "name": "Answer"]),
        "marker.remove": ("Remove all markers at a tick.", ["tick": "3:1:0"]),
        "motif.define": ("Create a named piano sketch. Text alone is enough. For an existing ID, notes replaces all sketch notes when supplied. " +
                         "Starts are relative to the sketch. Length includes rests. New notes below C4 default to bass, others to treble. " +
                         "Use staff for crossovers. Editing a sketch preserves previous placements. " + intentHelp,
                         ["id": "rise", "name": "Rise", "text": "Land on E when she looks up.", "notes": [
                            ["id": "pickup", "pitch": "D4", "start": 0, "duration": 240],
                            ["id": "arrival", "pitch": "E4", "start": 240]]]),
        "motif.capture": ("Save a track selection as a piano sketch and link its original notes as a passage. Choose noteIDs, passage or bars (attacks only). " +
                          "The first attack becomes tick 0. Notes below C4 use bass staff. Patch overrides stay on the original notes.",
                          ["track": "vln", "bars": "1-2", "id": "theme", "name": "Opening theme"]),
        "motif.duplicate": ("Copy a sketch with fresh note IDs. Keep its intent, text, staff assignments and length. Existing spot and passage links stay with the original.",
                            ["source": "theme", "id": "answer", "name": "Answer"]),
        "motif.set": ("Patch sketch name, text, length or intent by ID. Null clears text or resets length to the last note end. " + intentHelp,
                      ["id": "rise", "intent": [
                          "scope": "global", "defaults": ["prominence": "supporting", "recurrence": "occasional"],
                          "locations": [["spotID": "look", "values": ["prominence": "dominant", "fidelity": "faithful"]]]
                      ] as JSON]),
        "motif.note.add": ("Add a piano note relative to the sketch. Staff defaults to bass below C4 and treble otherwise.",
                           ["motif": "rise", "id": "pedal", "pitch": "D3", "staff": "bass", "start": 240]),
        "motif.note.set": ("Patch one sketch note by ID. Preserve the existing staff unless staff is supplied.",
                           ["motif": "rise", "id": "pedal", "pitch": "B2", "duration": 960]),
        "motif.note.remove": ("Remove a single note from the sketch. Score notes stay intact.",
                              ["motif": "rise", "id": "pedal"]),
        "motif.place": ("Copy a sketch to a track at start or at a spot. Use spot with alignNote to land a sketch note on the spot. " +
                        "With an explicit start, spot links the passage without changing its timing. " +
                        "Select unique noteIDs to copy part of the sketch while preserving its full span. " +
                        "Apply retrograde, stretch, invertAround, transpose and velocity, then overrides before alignment. " +
                        "Each override uses a selected source id once, with at least one note.set field. Its start is relative to the transformed sketch. " +
                        "Count defaults to one. Interval is the start-to-start distance in ticks and defaults to the scaled sketch length. " +
                        "Supply one unique passage ID per repeat in passageIDs to reference each copy later in the batch. Returns new note IDs and passageIDs.",
                        ["id": "rise", "track": "vln", "spot": "look", "alignNote": "arrival", "velocity": "mp",
                         "noteIDs": ["pickup", "arrival"], "overrides": [["id": "arrival", "velocity": "f", "marks": ["tenuto"]]],
                         "passageIDs": ["recognition"]]),
        "motif.remove": ("Delete a sketch and unlink it from spots and passages. Existing score notes stay editable.", ["id": "rise"]),
        "spot.add": ("Add private direction at tick (musical) or seconds (fixed time). Supply endTick or endSeconds for a range. " +
                     "Name is optional. A motif ID indicates the intended sketch. Several spots may share an onset.",
                     ["id": "look", "seconds": 47, "text": "Start swell here.", "motif": "rise"]),
        "spot.set": ("Patch a spot by ID. Set tick or seconds to change the anchor. Null clears name, text, motif, or the matching range end. " +
                     "Moving a spot leaves linked music in place.",
                     ["id": "look", "endSeconds": 51, "text": "Ease back under the dialogue."]),
        "spot.remove": ("Delete a spot, its local sketch directions and its passage links. Preserve sketches and score notes.", ["id": "look"]),
        "passage.add": ("Link existing notes on one track to a motif, a spot or both. Use this for variations or music written by hand.",
                        ["id": "answer", "track": "vln", "noteIDs": ["n1"], "motif": "rise", "spot": "look"]),
        "passage.set": ("Patch the track, noteIDs or links by passage ID. Null removes one link. Keep at least one motif or spot.",
                        ["id": "answer", "noteIDs": ["n1", "n2"]]),
        "passage.remove": ("Detach a passage, preserving score notes, sketches and spots.", ["id": "answer"])
    ]

    static func guide(_ focus: String?) throws -> JSON {
        var result: JSON = [
            "ppq": Score.ppq,
            "timing": "Use integer ticks or bar:beat:tick. Bar and beat start at 1, tick at 0. " +
                      "Beat length is 1920 / denominator. In 6/8, 2:2:30 is tick 1710. " +
                      "Duration defaults to 480 ticks in all meters. Use 240 for an eighth note. Interval and step use ticks."
        ]
        if focus == "commands" {
            result["commands"] = Dictionary(uniqueKeysWithValues: commands.map { ($0.toolName, $0.summary) })
        } else if focus == "markings" {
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
            let selected = commands.filter { focus == nil || focus == "full" || $0.name == focus || $0.toolName == focus }
            guard !selected.isEmpty else { throw Failure("Unknown command or operation. Try canto schema operations") }
            result["tools"] = selected.map { $0.tool(discovery: focus == nil) }
            if selected.count == 1 {
                let command = selected[0]
                result["example"] = commandExamples[command.name]
                if command.options["arrangement"] != nil {
                    var example: JSON = ["file": "cue.canto", "revision": 2, "arrangement": ["1-2", "4", "3"]]
                    if command.allowsPluginTrust { example["builtin"] = true }
                    if command.name == "compare" {
                        example["originalBars"] = "2-3"
                        example["bars"] = "2-3"
                    }
                    if command.name == "render" { example["output"] = "alternate.wav" }
                    result["arrangementExample"] = example
                }
            }
        }
        return result
    }
}
