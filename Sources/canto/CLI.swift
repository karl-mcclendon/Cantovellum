import Foundation
import Darwin

@main
struct CLI {
    static let help = """
    canto · Cantovellum score editor
    Usage
      canto list [DIRECTORY]
      canto new FILE [--blank | --template PROJECT.canto] [--title TEXT]
                     [--bars N] [--meter N/D] [--tempo BPM] [--key FIFTHS] [--mode major|minor]
      canto demo FILE
      canto read FILE [--track ID] [--bars A-B] [--compact]
      canto validate FILE
      canto analyze FILE [--track ID] [--bars A-B] [--playback]
      canto edit FILE --revision N [--project-id ID] [--dry-run] [--full]
                      [--json ARRAY | --input PATH]
      canto schema [COMMAND | OPERATION | operations | markings]
      canto instruments | plugins
      canto sounds [--program NAME] [--sound NAME_OR_ID]
      canto sound-save FILE --revision N --track ID [--project-id ID] [--patch TEXT]
                       (--name TEXT | --update ID --sound-revision N) [--default]
      canto sound-default --sound NAME_OR_ID [--program NAME] [--sound-revision N]
      canto sound-remove --sound ID --sound-revision N
      canto render FILE OUTPUT.wav [--track ID] [--bus mix|dry|wet|aux:ID]
                   [--loop | --bars A-B] [--builtin | --trust-plugins]
      canto import SOURCE FILE
      canto export FILE OUTPUT
      canto mcp [--root DIRECTORY] [--isolated-sounds | --shared-sounds]

    Files
      FILE is a .canto project. Create, import, export and render require a new path.
      Import/export support .mid, .midi, .musicxml and .xml (uncompressed).
      New projects start at revision 1 with piano. Use --blank for zero tracks.
      --template reuses track IDs, patches, mix, meter, tempo, key, mode and bars.
      Notes, controls, markers, patterns, loops, mute and solo reset. Explicit
      settings override inherited values. The template stays unchanged.
      Read with --compact to omit impulse samples and Audio Unit presets.
      Set meter with --meter 6/8. The denominator must be a power of two.
      Key counts signed fifths from -7 to 7. D minor uses --key -1 --mode minor.
      Reads include track and note IDs. Bars are one-based and inclusive. Overlapping
      notes retain their original absolute start. Bar reads include the latest
      prior CC by track and number in openingControls.
      Full WAV renders include instrument release and aux tails. --loop or --bars renders the
      exact selection with pre-roll and no extra tail. Results include start and
      end ticks, duration in seconds, samplePeak, peakDBFS and clippedSamples.
      Trust Audio Units only for known scores. --builtin previews the score in
      General MIDI without loading any saved plug-ins or inserts. It keeps
      convolution and silences returns that depend on active inserts alone.

    Mixer
      New scores have one Symphonic Hall return (ID hall). Set sends with send.set.
      Use aux.set for a factory space, a local WAV or AIFF impulse, or effects.
      Pre-delay uses ms, decay is a multiplier and filter cutoffs use Hz.
      --bus dry omits returns, wet isolates them, aux:hall selects the hall return.

    Sounds
      Part name, written program and playback sound are independent. New tracks
      inherit the program default. Use sound "builtin" to opt out. Use
      canto sounds --program Flute to find sounds. Read .sound.techniques
      and .sound.mappings with canto sounds --sound ID.
      Use sound "builtin-drums" for the drum kit. List the playable hits with
      canto sounds --sound builtin-drums. Program 117 includes both drum banks
      and Melodic Tom when BBCSO Untuned Percussion is installed.
      Save a track's sound with --name, or publish a new version with --update.
      Saving leaves the project unchanged. Apply versions explicitly with
      sound.apply. Use sound.map to edit a written mark on one part.
      For an Audio Unit, set instrument, apply sound.template, then set triggers
      for normal and other marks together. Only the final map must be coherent.
      Analyze with --playback for local edits, effective mappings, switches,
      gate lengths and conflicts. Inspect .tracks[0].sound.mappings.
      Choose a playable ID from .tracks[0].sound.techniques for a note's
      playbackTechnique. Use null to follow the written marks. Use sound.map
      with techniqueId to map a written mark across the part.
      Set overrides on the first note of a tie. Choose the same technique for
      simultaneous attacks in one edit. Clear or reassign uses before removal
      or in that edit. sound.map.reset restores one written rule or all rules.
      sound.technique.reset restores the catalog and its linked triggers.
      Verify overrides in .tracks[0].playback with analyze --playback.
      Each resolved override includes playbackTechnique and playbackTechniqueName.
      The app, CLI and MCP use one sound library. Set
      CANTOVELLUM_SOUND_LIBRARY to use a different library file for that process.
      MCP --root limits project access. A trusted client can change the shared
      library and read saved presets through score reads or full previews.
      --isolated-sounds uses .cantovellum-sounds.json under --root instead.
      --shared-sounds explicitly selects the default behavior.

    Edits
      Supply a nonempty JSON array on stdin, inline with --json or from --input.
      Operations run in order and save together. --dry-run summarizes the proposed
      changes without saving. --full includes the entire preview or saved score.
      For shared projects, pass --project-id and --revision using id and revision
      from the same read. This detects file replacement at the same revision.
      On conflict, read again and reconcile before retrying. Use stable IDs
      for references within a batch. Generated IDs appear in results.
      Positions use integer ticks or "bar:beat:tick" (1:1:0 is tick 0, beat follows
      meter). Durations and repeat intervals use ticks. A quarter lasts 480 ticks.
      Omitted durations default to 480 ticks, even in 7/8. For the last eighth
      note use 240. CC ramps ending at the project boundary finish one tick earlier.
      Pitches accept C4, Bb3, F#5 or MIDI 0-127. Velocity accepts ppp to fff or 1-127.
      Combine unique marks with "marks":["staccato","accent"]. Clear them with
      "marks":[] or "articulation":"normal". Supply one of these fields per note.
      Use canto schema markings for written IDs and titles. For example, use
      "articulation":"spiccato" or "marks":["conSordino","spiccato"].
      Use canto schema operations for summaries. Run canto schema motif.place
      or any operation name for fields, limits and an example. Available operations
      score.set   loop.set    marker.set    marker.remove
      track.add   track.set   track.move    track.remove
      aux.add     aux.set     aux.move      aux.remove    send.set
      sound.apply sound.map   sound.map.reset   sound.template
      sound.technique.set     sound.technique.remove     sound.technique.reset
      note.add    notes.add   note.set      note.remove
      cc.set      cc.ramp     cc.remove
      motif.define            motif.place   motif.remove

    Example
      canto new cue.canto --blank --bars 8
      canto edit cue.canto --revision 1 <<'JSON'
      [
        {"op":"track.add","id":"vln","program":"Violin"},
        {"op":"note.add","track":"vln","pitch":"G4","start":"2:1:0","duration":960}
      ]
      JSON
      canto read cue.canto --track vln --bars 2
      canto edit cue.canto --revision 2 <<'JSON'
      [
        {"op":"motif.define","id":"rise","name":"Rise","notes":[
          {"pitch":"D4","start":0,"duration":240},{"pitch":"E4","start":240}]},
        {"op":"motif.place","id":"rise","track":"vln","start":"3:1:0","count":2}
      ]
      JSON
      canto render cue.canto excerpt.wav --bars 2-3
      canto export cue.canto cue.mid
      canto new variation.canto --template cue.canto --tempo 92 --meter 6/8
      canto read variation.canto --compact

    Reusable flute
      canto new dawn.canto --blank --meter 6/8
      canto edit dawn.canto --revision 1 <<'JSON'
      [
        {"op":"track.add","id":"fl","name":"Bob","program":"Flute","sound":"builtin"},
        {"op":"sound.map","track":"fl","written":"staccato","technique":"Short","gate":0.35},
        {"op":"note.add","track":"fl","pitch":"D5","start":"1:2:0","duration":120,"articulation":"staccato"}
      ]
      JSON
      canto sound-save dawn.canto --track fl --revision 2 --name "Airy flute"
      canto edit dawn.canto --revision 2 --json '[{"op":"sound.apply","track":"fl","sound":"Airy flute"}]'
      canto analyze dawn.canto --track fl --playback

    Output
      JSON on stdout. Failures produce JSON on stderr with error.code and message.
      read and edit --full return .score. edit --dry-run returns .preview
      (a summary, or the full proposed score with --full). Inspect written marks
      with .score.tracks[0].notes[0].marks or .preview.tracks[0].notes[0].marks.
      analyze returns .tracks and .warnings directly.
      Exit 0 success, 2 invalid input, 3 conflict, 1 other failure. MCP uses JSON-RPC
      over stdio. Its tools accept plain file names under --root (default cwd).
    """

    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.isEmpty || args.first == "help" || args.contains("--help") || args.first == "-h" {
            print(help)
            return
        }
        let result: JSON
        do {
            if args.first == "mcp" {
                var path: String?
                var shared: Bool?
                var options = args.dropFirst().makeIterator()
                while let option = options.next() {
                    if option == "--root", path == nil, let value = options.next(), !value.hasPrefix("--") {
                        path = value
                    } else if option == "--shared-sounds" || option == "--isolated-sounds" {
                        guard shared == nil else {
                            throw Failure("Specify at most one sound mode, --shared-sounds or --isolated-sounds.", code: "usage")
                        }
                        shared = option == "--shared-sounds"
                    } else {
                        throw Failure("Usage: canto mcp [--root DIRECTORY] [--isolated-sounds | --shared-sounds]", code: "usage")
                    }
                }
                let directoryPath = path ?? FileManager.default.currentDirectoryPath
                var directory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: directoryPath, isDirectory: &directory), directory.boolValue else {
                    throw Failure("Expected an existing directory for --root", code: "usage")
                }
                await MCP.serve(root: URL(fileURLWithPath: directoryPath, isDirectory: true).resolvingSymlinksInPath(),
                                sharedSounds: shared ?? true)
                return
            }
            guard let command = Canto.commands.first(where: { $0.name == args[0] }) else {
                throw Failure("Unknown command. See canto --help", code: "usage")
            }
            if command.name == "list", args.count == 2 {
                let directory = URL(fileURLWithPath: args[1], isDirectory: true)
                result = await Canto.handle(command.name, arguments: [:], root: directory)
            } else {
                let (input, trust) = try parse(command, Array(args.dropFirst()))
                result = await Canto.handle(command.name, arguments: input, trustPlugins: trust)
            }
        } catch let failure as Failure {
            result = failure.response
        } catch {
            result = Failure(error.localizedDescription, code: "io").response
        }
        if let error = result["error"] as? JSON {
            emit(result, to: .standardError)
            switch error["code"] as? String {
            case "conflict": exit(3)
            case "usage", "invalid", "tie_continuation", "playback_conflict": exit(2)
            default: exit(1)
            }
        }
        emit(result)
    }

    private static func parse(_ command: Command, _ arguments: [String]) throws -> (JSON, Bool) {
        var tokens = arguments.makeIterator()
        var positional = command.positional
        if command.name == "schema" { positional = ["command"] }
        var input: JSON = [:]
        var payload: Data?
        var trust = false
        while let token = tokens.next() {
            guard token.hasPrefix("--") else {
                guard !positional.isEmpty else { throw Failure("Unexpected argument \(token)", code: "usage") }
                let key = positional.removeFirst()
                guard input[key] == nil else { throw Failure("Duplicate \(key)") }
                input[key] = token
                continue
            }
            if command.name == "edit", token == "--input" || token == "--json" {
                guard payload == nil, let value = tokens.next() else {
                    throw Failure("Provide one --json ARRAY or --input PATH", code: "usage")
                }
                if token == "--json" {
                    payload = Data(value.utf8)
                } else {
                    payload = value == "-" ? FileHandle.standardInput.readDataToEndOfFile()
                                           : try Data(contentsOf: URL(fileURLWithPath: value))
                }
                continue
            }
            if command.name == "render", token == "--trust-plugins", !trust {
                trust = true
                continue
            }
            let key: String
            switch token {
            case "--dry-run": key = "dryRun"
            case "--project-id": key = "projectId"
            case "--sound-revision": key = "soundRevision"
            default: key = String(token.dropFirst(2))
            }
            guard key != "operations", let field = command.required[key] ?? command.options[key],
                  !command.positional.contains(key), input[key] == nil else {
                throw Failure("Unknown or duplicate option \(token). See canto --help", code: "usage")
            }
            if case .bool = field { input[key] = true; continue }
            guard let value = tokens.next() else { throw Failure("Missing value for \(token)", code: "usage") }
            switch field {
            case .integer:
                guard let number = Int(value) else { throw Failure("\(token) requires an integer") }
                input[key] = number
            case .number:
                guard let number = Double(value) else { throw Failure("\(token) requires a number") }
                input[key] = number
            default: input[key] = value
            }
        }
        if command.name == "edit" {
            guard input["file"] != nil, input["revision"] != nil else {
                throw Failure("Edit requires FILE and --revision N", code: "usage")
            }
            guard payload != nil || isatty(STDIN_FILENO) == 0 else {
                throw Failure("Pipe an edit array or provide --json ARRAY or --input PATH", code: "usage")
            }
            do {
                input["operations"] = try JSONSerialization.jsonObject(with: payload ?? FileHandle.standardInput.readDataToEndOfFile())
            } catch {
                throw Failure("Expected a JSON edit array. \(error.localizedDescription)")
            }
        }
        return (input, trust)
    }

    static func encode(_ object: JSON) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]))
            ?? Data(#"{"ok":false,"error":{"code":"encoding","message":"JSON encoding failed"}}"#.utf8)
    }

    static func emit(_ object: JSON, to file: FileHandle = .standardOutput) {
        var line = encode(object)
        line.append(10)
        file.write(line)
    }
}
