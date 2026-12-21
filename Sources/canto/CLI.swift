import Foundation
import Darwin

@main
struct CLI {
    static let help = """
    canto · Compose music with AI agents in Cantovellum

    Start with canto active for the open score and selection. Send updates
    with canto progress. Preview each sketch or section on the open file with
    edit --dry-run. Check delivered on both. Use compare to hear both versions.
    When adding independent sketches, save each as soon as it is ready.

    Usage
      canto help COMMAND | OPERATION | guide
      canto skill
      canto active
      canto list [DIRECTORY]
      canto progress FILE --revision N [--project-id ID] (--message TEXT | --done)
      canto new FILE [--blank | --template PROJECT.canto | --palette NAME_OR_ID [--palette-revision N]] [--title TEXT]
                     [--bars N] [--meter N/D] [--tempo BPM] [--key FIFTHS] [--mode major|minor]
      canto demo FILE
      canto overview FILE
      canto read FILE [--track ID] [--bars A-B] [--compact] [--motif ID | --spot ID | --passage ID]
                      [--field brief] [--tick N] [--note-ids JSON] [--exact]
      canto read [FILE] --reference JSON_OR_DASH [--exact]
      canto validate FILE
      canto analyze FILE [--track ID] [--bars A-B] [--playback]
                         [--revision N --json ARRAY | --revision N --input PATH]
      canto structure FILE [--track ID] [--bars A-B] [--limit N | --sections JSON]
                           [--revision N --arrangement RANGES]
      canto harmony FILE (--at POS | --tick N | --seconds N | --bars A-B | --start POS --end POS)
                         [--track ID] [--limit N]
      canto diagnose FILE [--track ID] [--bars A-B] [--limit N] [--offset N]
      canto listen FILE [OUTPUT.wav] [--source MIX.wav] [--bars A-B] [--context N] [--stereo]
      canto compare FILE [OUTPUT.wav] --revision N (--arrangement RANGES | --json ARRAY | --input PATH)
                         [--original-bars A-B]
                         [--bars A-B] [--context N] [--order ab|ba] [--unmatched] [--stereo]
      canto edit FILE --revision N [--project-id ID] [--dry-run] [--full]
                      [--json ARRAY | --input PATH]
      canto sketch-delete FILE --id ID --revision N [--project-id ID] [--dry-run] [--full]
      canto schema [COMMAND | OPERATION | commands | operations | markings | full]
      canto plugins [--search TEXT]
      canto instruments [--search TEXT | --instrument NAME_OR_ID [--full]]
      canto instrument-save (--name NAME | --update ID --instrument-revision N)
                            [--from NAME_OR_ID | --plugin NAME_OR_ID] [--fallback PROGRAM]
                            [--family TEXT] [--collection TEXT] [--part-name TEXT] [--clef CLEF] [--rules JSON]
                            [--drum-hits JSON]
      canto instrument-remove --instrument ID --instrument-revision N
      canto palettes [--search TEXT | --palette NAME_OR_ID]
      canto palette-save (--name NAME --parts JSON | --update ID --palette-revision N [--parts JSON] [--name NAME])
      canto palette-capture FILE --revision N (--name NAME | --update ID --palette-revision N)
      canto palette-remove --palette ID --palette-revision N
      canto sounds [--program NAME] [--sound NAME_OR_ID]
      canto sound-save FILE --revision N --track ID [--project-id ID] [--patch TEXT] [--drum-hits JSON]
                       (--name TEXT | --update ID --sound-revision N) [--default]
      canto sound-default --sound NAME_OR_ID [--program NAME] [--sound-revision N]
      canto sound-remove --sound ID --sound-revision N
      canto render FILE OUTPUT [--codec aac|alac] [--track ID] [--bus mix|dry|wet|aux:ID]
                   [--loop | --bars A-B | --spot ID] [--builtin | --trust-plugins]
                   [--revision N --json ARRAY | --revision N --input PATH]
      canto render FILE OUTPUT --motif ID [--loop | --spot ID] [--codec aac|alac]
      canto import SOURCE FILE
      canto export FILE OUTPUT
      canto mcp [--root DIRECTORY] [--isolated-sounds | --shared-sounds]

    Use overview for a saved score.
    Pass --project-id ID and --revision N to guard reads, reviews, edits and renders.
    Run canto skill for a short composer review guide. Review proposed edits with --revision and --input.
    To try a new form, use --revision N --arrangement 1-2,4,3 on structure, listen, compare or render.
    See canto help note.add for one operation or canto schema operations for the index.
    """

    static let guide = """
    Composing together
      The composer and agent share one .canto score. Start from the saved
      selection, brief or sketch. Preview each sketch or section as you work
      with edit --dry-run on the open file. Temporary copies cannot update
      the composer's window. Use compare to hear the proposal in context.
      A new sketch appears in the draft strip during preview. Save it to
      make it playable in the Sketchbook.
      When adding independent sketches, save each verified sketch before
      starting the next. Refresh canto active after each save. Honor requests
      for previews only or a single transaction.

    Files
      Use canto active to find the open document. Check ready before using its
      reference. For a saved, clean project, try canto active | canto read --reference - --compact.
      Use canto list [DIRECTORY] for other projects.
      FILE is a .canto project. Create, import, export and render require a new path.
      Import/export support .mid, .midi, .musicxml and .xml (uncompressed).
      New projects start at revision 1 with piano. Use --blank for zero tracks.
      --template reuses track IDs, patches, mix, meter, tempo, key, mode and bars.
      Brief, sketches, spots, passages, music, loops, mute and solo reset. Explicit
      settings override inherited values. The template stays unchanged.
      Read with --compact to omit impulse samples and Audio Unit presets.
      Set meter with --meter 6/8. The denominator must be a power of two.
      Key counts signed fifths from -7 to 7. D minor uses --key -1 --mode minor.
      Reads include track and note IDs. Bars are one-based and inclusive. Overlapping
      notes retain their original absolute start. Bar reads include the latest
      prior CC by track and number in openingControls.
      Render .wav (24-bit PCM), .m4a (AAC 256 kbps, or --codec alac for 24-bit
      Apple Lossless), or .mp3 (320 kbps, needs local LAME or FFmpeg).
      Full renders include instrument release and aux tails. --loop or --bars renders the
      exact selection with pre-roll and no extra tail. Results include start and
      end ticks, format, codec, duration in seconds, samplePeak, peakDBFS and clippedSamples.
      Trust Audio Units only for known scores. --builtin previews the score in
      General MIDI without loading any saved plug-ins or inserts. It keeps
      convolution and silences returns that depend on active inserts alone.

    Composition
      Read score.brief for creative direction, motifs for piano sketches, spots
      for timed direction and passages for the score notes linked to them.
      \(Canto.sketchGuidanceHelp)
      Check motifs[].intent and guidance, or sketchGuidance for bars, spots and passages.
      Use motif.set to replace intent in full. Null clears it. Omission keeps it.
      Focus on one ID for linked notes only. Add --bars for surrounding music.
      Use --field brief for just the brief, --tick for the bar at the playhead
      or --note-ids '["n1","n2"]' with --track or --motif for a selection.
      Use score.set with brief and motif.define with text to begin without notes.
      Use spot.add with tick for musical positions or seconds for fixed time.
      Use motif.place with spot and alignNote to land a pickup on a picture cue.
      Select sketch noteIDs and use overrides keyed by source id to phrase a copy.
      Give each repeat a passage ID in passageIDs for later edits in the batch.
      Render --motif for the sketch alone on piano. Add --loop for its exact length.
      Use sketch-delete with the sketch ID from overview and the current revision.
      For a batch of edits, use motif.remove for each sketch to delete.

    Review
      Run canto skill for a short composer review guide. Use canto structure FILE
      for inferred sections, texture, harmony and recurrences across the score.
      To test a form without saving, use --revision N --arrangement 1-2,4,3
      on structure, listen, compare or render. Repeat a range to replay it.
      Select bars in the proposal. On compare, --original-bars A-B selects A.
      Read a bar with --exact for chronological notes, pitch names and positions.
      Run canto harmony FILE --at 2:3 or --seconds 3.6 for one moment. Use
      --bars 1-4 or --start 1:1 --end 5:1 for every change. End is exclusive.
      Frames list attacks, holds and releases. Resolve each ID in notes.
      Use diagnose for unusually quiet or loud attacks and recurring rhythms.
      Compare what you heard on a first listen with the brief and timed spots.
      Supply --revision N and --input edits.json to review a proposed score.
      Listen and compare accept --bars, --spot, --at, --tick, --seconds or
      --start and --end. For --at, --start and --end, use an absolute tick
      or bar:beat[:tick]. A point selects its bar when it fits. Context defaults
      to one bar on each side of points, spots and automatically selected edits.
      Without a window, listen starts at the beginning. Compare selects changed
      bars for local edits or the first changed join for a new arrangement.
      Use next.start, next.end and next.context to continue. The timeline
      maps clip offsets to the score.
      Use --source MIX.wav on listen for an existing full mix at tick zero.
      For a score, choose --builtin or --trust-plugins as for render.
      Omit OUTPUT.wav for a compact mono WAV in audio (base64). Add --stereo
      for compact stereo. Supplying a new WAV path writes 48 kHz stereo.
      Compare places the original A and proposal B in one clip with a 0.4 s gap.
      Use --order ba to hear B first or --unmatched to hear a gain change.

    Mixer
      New scores have one Symphonic Hall return (ID hall). Set sends with send.set.
      Use aux.set for a factory space, a local WAV or AIFF impulse, or effects.
      Pre-delay uses ms, decay is a multiplier and filter cutoffs use Hz.
      --bus dry omits returns, wet isolates them, aux:hall selects the hall return.

    Instruments and palettes
      Search saved instruments with canto instruments --search "BBCSO flute".
      Search registered sources with canto plugins --search BBCSO. Capture a
      particular patch in Instrument Setup on the Mac. CLI edits never load it.
      Use instrument-save to create, duplicate or revise a named instrument.
      The fallback defaults to piano. A palette lists independent parts in order.
      New scores retain their assignments when a palette or instrument changes.
      Try canto help instrument-save and canto help palette-save for examples.
      In edit, track.add accepts instrument by ID or unique name. Change one
      assignment with instrument.apply. Use instrumentRevision to check versions.
      Program-based tracks inherit a default. Use sound "builtin" to opt out. Use
      canto sounds --program Flute to find sounds. Read .sound.techniques
      and .sound.mappings with canto sounds --sound ID.
      Use canto instruments --instrument builtin-drums to inspect drumHits.
      On a palette row, hits:["snare","triangle"] creates one shared staff.
      Add split:true for one staff per hit. Use combine with row IDs to join
      compatible staves. In edit, supply hits on track.add or track.set.
      Set hit by name or ID on note.add or note.set. Omit pitch and hit
      to use a staff's only hit. Omit hits on the part for ordinary pitch entry.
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
      Check warnings for pitches outside patch ranges. For a proposed batch, run
      canto analyze FILE --revision N --input edits.json before saving. Add
      --playback for performed timing and patch details. Use --bars or --track
      to inspect the proposed music, including new tracks.
      At the start of multi-step work and between drafts, run
      canto progress FILE --project-id ID --revision N --message "Shaping the brass entrance".
      Check delivered on progress messages and previews. A preview can succeed
      offline with delivered=false. Recheck canto active and access to the app.
      Report persistent delivery failures. Clear the message with --done.
      For shared projects, pass --project-id and --revision using id and revision
      from the same read. This detects file replacement at the same revision.
      On conflict, read again and reconcile before retrying. Use stable IDs
      for references within a batch. Generated IDs appear in results.
      Positions use integer ticks or "bar:beat:tick" (1:1:0 is tick 0, beat follows
      meter). Durations and repeat intervals use ticks. A quarter lasts 480 ticks.
      Omitted durations default to 480 ticks, even in 7/8. For the last eighth
      note use 240. CC ramps ending at the project boundary finish one tick earlier.
      Use cc.curve for a series of ramps. Each point can set the step for
      its outgoing segment. See canto help cc.curve.
      Pitches accept C4, Bb3, F#5 or MIDI 0-127. Velocity accepts ppp to fff or 1-127.
      Combine unique marks with "marks":["staccato","accent"]. Clear them with
      "marks":[] or "articulation":"normal". Supply one of these fields per note.
      Use canto schema markings for written IDs and titles. For example, use
      "articulation":"spiccato" or "marks":["conSordino","spiccato"].
      Use canto schema operations for summaries. Run canto schema motif.place
      or any operation name for fields, limits and an example. Available operations
      score.set   loop.set    loop.selection   marker.set    marker.remove
      track.add   track.set   track.move    track.remove    track.duplicate
      aux.add     aux.set     aux.move      aux.remove    send.set
      effect.add  effect.set  effect.move   effect.remove
      instrument.apply        sound.apply    sound.map   sound.map.reset   sound.template
      sound.technique.set     sound.technique.remove     sound.technique.reset
      note.add    notes.add   note.set      note.remove     notes.set    notes.remove    notes.duplicate
      cc.set      cc.ramp     cc.curve      cc.remove
      motif.define            motif.set     motif.place    motif.remove
      motif.capture           motif.duplicate
      motif.note.add          motif.note.set              motif.note.remove
      spot.add    spot.set    spot.remove
      passage.add passage.set passage.remove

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
        {"op":"motif.define","id":"rise","name":"Rise","text":"Arrive on E.","notes":[
          {"pitch":"D4","start":0,"duration":240},{"id":"arrival","pitch":"E4","start":240}]},
        {"op":"spot.add","id":"look","name":"Recognition","tick":"3:1:0","motif":"rise"},
        {"op":"motif.place","id":"rise","track":"vln","spot":"look","alignNote":"arrival"}
      ]
      JSON
      canto read cue.canto --spot look --compact
      canto render cue.canto excerpt.wav --bars 2-3
      canto render cue.canto archive.m4a --codec alac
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
      analyze returns .tracks and .warnings directly. With operations it also
      reports .preview, .resultCount, sampled .results and .editWarnings.
      Exit 0 success, 2 invalid input, 3 conflict, 1 other failure. MCP uses JSON-RPC
      over stdio. Its tools accept plain file names under --root (default cwd).
    """

    private static let flags = ["--dry-run": "dryRun", "--project-id": "projectId",
                                "--original-bars": "originalBars",
                                "--instrument-revision": "instrumentRevision", "--palette-revision": "paletteRevision",
                                "--part-name": "partName", "--from-revision": "fromRevision", "--drum-hits": "drumHits",
                                "--note-ids": "noteIDs", "--sound-revision": "soundRevision"]

    private static func help(for topic: String) throws -> String {
        if topic == "guide" { return help + "\n\n" + guide }
        if topic == "mcp" {
            return """
            canto mcp [--root DIRECTORY] [--isolated-sounds | --shared-sounds]
            Serve MCP over stdio. Files must be directly inside the root (default cwd).
            Instruments, palettes and defaults are shared with the Mac app unless --isolated-sounds is set.
            """
        }
        if case .object(let required, let optional, let choices, _) = Canto.operations[topic] {
            let info = try Canto.guide(topic)
            let example: JSON = try info.required("example")
            let description: String = try info.required("description")
            let other = optional.keys.filter { !choices.contains($0) }.sorted()
            let choice = choices.isEmpty ? "" : "\nOne of     " + choices.joined(separator: ", ")
            return """
            \(topic) · \(description)
            Required   \(required.keys.sorted().joined(separator: ", "))\(choice)
            Optional   \(other.isEmpty ? "none" : other.joined(separator: ", "))
            Example    [\(String(decoding: encode(example), as: UTF8.self))]
            Use canto schema \(topic) for types and limits.
            """
        }
        guard let command = Canto.commands.first(where: { $0.name == topic || $0.toolName == topic }) else {
            throw Failure("Unknown topic \(topic). See canto --help or canto schema operations.", code: "usage")
        }
        var usage = "canto \(command.name)"
        if command.name == "list" { usage += " [DIRECTORY]" }
        if command.name == "schema" { usage += " [COMMAND | OPERATION | commands | operations | markings | full]" }
        for key in command.positional {
            usage += command.options[key] == nil ? " " + key.uppercased() : " [\(key.uppercased()).wav]"
        }
        var alternatives: [String] = []
        let acceptsArrangement = command.options["arrangement"] != nil
        for fields in [command.required, command.options] {
            for key in fields.keys.sorted() where !command.positional.contains(key) && key != "command" {
                if key == "end", fields["start"] != nil { continue }
                if acceptsArrangement, key == "operations" || key == "arrangement" { continue }
                if command.name == "structure", key == "sections" || key == "limit" { continue }
                guard let field = fields[key] else { continue }
                var option = flags.first(where: { $0.value == key })?.key ?? "--\(key)"
                switch field {
                case .bool: break
                case .integer, .number: option += " N"
                case .array, .rules: option += " JSON"
                case .choice(let values): option += " " + values.joined(separator: "|")
                case .operations: option = "--json ARRAY | --input PATH"
                default:
                    let labels = ["projectId": "ID", "track": "ID", "spot": "ID", "motif": "ID", "passage": "ID",
                                  "bars": "A-B", "originalBars": "A-B", "meter": "N/D", "bus": "mix|dry|wet|aux:ID", "template": "FILE",
                                  "message": "TEXT", "at": "POS", "start": "POS", "source": "MIX.wav"]
                    option += " " + (labels[key] ?? key.uppercased())
                }
                if key == "start", fields["end"] != nil { option += " --end POS" }
                if command.alternatives.contains(key) {
                    alternatives.append(option)
                    continue
                }
                usage += command.options[key] == nil && key != "operations" ? " \(option)" : " [\(option)]"
            }
        }
        if !alternatives.isEmpty {
            let options = alternatives.joined(separator: " | ")
            usage += command.offersAudio || command.oneOf.isEmpty ? " [\(options)]" : " (\(options))"
        }
        if command.name == "structure" { usage += " [--limit N | --sections JSON]" }
        if acceptsArrangement {
            let proposal = "--arrangement RANGES | --json ARRAY | --input PATH"
            usage += command.name == "compare" ? " (\(proposal))" : " [\(proposal)]"
        }
        if command.allowsPluginTrust { usage += " [--trust-plugins]" }
        var extra = ""
        switch command.name {
        case "new":
            extra = "\ncanto new cue.canto --palette Chamber --palette-revision 1"
        case "instruments":
            extra = "\ncanto instruments --search \"BBCSO flute\"\ncanto instruments --instrument builtin-drums" +
                "\nInspect drumHits for IDs, source key (pitch), GM fallback and written position."
        case "instrument-save":
            extra = """

            Use --name to create, --update ID --instrument-revision N to revise.
            --plugin takes a sources ID from canto plugins. Capture patch state in the Mac app.
            --fallback accepts a program number or name. --part-name and --clef set defaults for new parts.
            --rules takes a JSON array of sound.map, sound.template and sound.technique edits without track.
            Set --drum-hits on a captured custom kit to replace its list of named hits.
            Example --drum-hits '[{"name":"Steel Bell","pitch":72,"fallback":81,"head":"diamond"}]'
            canto instrument-save --name "Airy flute" --from builtin-73 --part-name Flute --family Woodwinds \\
              --rules '[{"op":"sound.map","written":"staccato","gate":0.35}]'
            """
        case "palette-save":
            extra = """

            canto palette-save --name Chamber --parts '[{"name":"Flute I","instrument":"builtin-73"},{"name":"Flute II","instrument":"builtin-73"}]'
            Inspect with canto palettes --palette Chamber. To reorder and retain snapshots, use --update ID --palette-revision N
            and supply all rows in the desired order, e.g. --parts '[{"id":"row-b"},{"id":"row-a","name":"Solo"}]'.
            canto palette-save --name Battery --parts '[{"instrument":"builtin-drums","hits":["snare","triangle"]}]'
            Use split:true on that row for separate staves. Join with {"combine":["row-a","row-b"],"name":"Drums"}.
            Each hit can also be an object, e.g. {"id":"triangle","position":4,"head":"triangle"}.
            """
        case "palette-capture":
            extra = "\ncanto palette-capture cue.canto --revision 2 --name \"Concert Draft\""
        case "active":
            extra = "\nRead the saved score with canto active | canto read --reference - --compact."
        case "read":
            usage += "\ncanto read [FILE] --reference JSON_OR_DASH [--exact]"
            extra = "\nPipe canto active or Copy Reference to canto read --reference -. For a bare file name, run from the score directory."
        case "analyze":
            extra = "\nTo inspect a proposal, include --revision and --json or --input. Check warnings and editWarnings."
        case "structure":
            extra = "\nUse --limit 1–24 for inferred sections, or give at most 24 sections with no gaps or overlaps." +
                "\ncanto structure cue.canto --bars 1-4 --sections '[{\"bars\":\"1-2\",\"name\":\"A\"},{\"bars\":\"3-4\"}]'"
        case "harmony":
            extra = "\nPOS is a tick or bar:beat[:tick]. Try canto harmony cue.canto --at 2:3 or --bars 1-4."
        case "diagnose":
            extra = "\nTry canto diagnose cue.canto --bars 1-4. Inspect findings and rules before changing the music."
        case "listen", "compare":
            extra = "\nPOS is a tick or bar:beat[:tick]. Context adds 0–8 bars. Use --builtin or --trust-plugins for a score with Audio Units." +
                "\nSupply OUTPUT.wav or --output OUTPUT.wav for a new 48 kHz stereo file. Omit it for base64 WAV in audio."
            extra += command.name == "compare"
                ? "\nFor edits, pass an array on stdin, with --json or --input. Use --unmatched to hear gain changes." +
                    "\nWith --arrangement, choose B with --bars and optionally A with --original-bars."
                : "\nFor --source, use a full-mix PCM WAV and omit --track, --builtin, --trust-plugins and proposals."
        case "edit":
            extra = "\nSupply a JSON array on stdin, with --json or with --input. See canto schema operations or canto help note.set."
        case "sketch-delete":
            extra = "\nFind the sketch ID under motifs in canto overview FILE. Add --full to see the complete score." +
                "\ncanto sketch-delete cue.canto --id rise --revision 2 --dry-run"
        default: break
        }
        if acceptsArrangement {
            extra += "\nUse --revision 2 --arrangement 1-2,4,3 for source bars 1, 2, 4, 3. The score stays unchanged."
        }
        return usage + "\n" + command.summary + extra
    }

    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let result: JSON
        do {
            if args.isEmpty || args.first == "help" || args.contains("--help") || args.contains("-h") {
                let topic = args.first(where: { !["help", "-h", "--help"].contains($0) })
                print(try topic.map(help(for:)) ?? help)
                return
            }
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

    private static func reference(_ value: String) throws -> JSON {
        let data = value == "-" ? FileHandle.standardInput.readDataToEndOfFile() : Data(value.utf8)
        let input = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        func decode(_ text: String) -> JSON? {
            try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? JSON
        }
        let envelope = decode(input) ?? input.split(whereSeparator: \.isNewline).last.flatMap { decode(String($0)) }
        if envelope?["ready"] as? Bool == false {
            throw Failure("The open project is unavailable or has unsaved changes. Check canto active before reading.")
        }
        guard let object = envelope?["reference"] as? JSON ?? envelope,
              let name = object["file"] as? String, !name.utf8.contains(0),
              name.hasPrefix("/") || !name.contains("/"), !name.hasPrefix("."),
              name.lowercased().hasSuffix(".canto"), object["projectId"] is String, object["revision"] != nil else {
            throw Failure("Expected canto active, Copy Reference or JSON with a .canto file, projectId and revision.")
        }
        return object
    }

    private static func parse(_ command: Command, _ arguments: [String]) throws -> (JSON, Bool) {
        var tokens = arguments.makeIterator()
        var positional = command.positional
        if command.name == "schema" { positional = ["command"] }
        var input: JSON = [:]
        var payload: Data?
        var copied: JSON?
        var trust = false
        let acceptsOperations = command.required["operations"] != nil || command.options["operations"] != nil
        while let token = tokens.next() {
            guard token.hasPrefix("--") else {
                guard !positional.isEmpty else { throw Failure("Unexpected argument \(token)", code: "usage") }
                let key = positional.removeFirst()
                guard input[key] == nil else { throw Failure("Duplicate \(key)") }
                input[key] = token
                continue
            }
            if command.name == "read", token == "--reference" {
                guard copied == nil, let value = tokens.next() else {
                    throw Failure("Use --reference once with JSON or - for stdin.", code: "usage")
                }
                copied = try reference(value)
                continue
            }
            if acceptsOperations, token == "--input" || token == "--json" {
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
            if command.allowsPluginTrust, token == "--trust-plugins", !trust {
                trust = true
                continue
            }
            let key = flags[token] ?? String(token.dropFirst(2))
            if key == "arrangement", command.options[key] == nil {
                throw Failure("Use --arrangement only with structure, listen, compare or render. It leaves the score unchanged.", code: "usage")
            }
            guard key != "operations", let field = command.required[key] ?? command.options[key],
                  !command.positional.contains(key) || command.options[key] != nil, input[key] == nil else {
                throw Failure("Unknown or duplicate option \(token). See canto \(command.name) --help", code: "usage")
            }
            if case .bool = field { input[key] = true; continue }
            guard let value = tokens.next(), !value.hasPrefix("--") else {
                throw Failure("Missing value for \(token)", code: "usage")
            }
            switch field {
            case .integer:
                guard let number = Int(value) else { throw Failure("\(token) requires an integer") }
                input[key] = number
            case .number:
                guard let number = Double(value) else { throw Failure("\(token) requires a number") }
                input[key] = number
            case .namedNumber where ["at", "start", "end"].contains(key):
                if let tick = Int(value) { input[key] = tick } else { input[key] = value }
            case .array where key == "arrangement" && !value.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("["):
                input[key] = value.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            case .array, .rules:
                guard let items = try? JSONSerialization.jsonObject(with: Data(value.utf8)) as? [Any] else {
                    throw Failure("\(token) requires a JSON array")
                }
                input[key] = items
            default: input[key] = value
            }
        }
        if var copied {
            if let file = input["file"] as? String, let expected = copied["file"] as? String {
                let supplied = URL(fileURLWithPath: file)
                let matches = expected.hasPrefix("/")
                    ? supplied.standardizedFileURL == URL(fileURLWithPath: expected).standardizedFileURL
                    : supplied.lastPathComponent == expected
                guard matches else {
                    throw Failure("The supplied file must match the reference.")
                }
                copied["file"] = nil
            }
            for (key, value) in copied {
                guard input[key] == nil else { throw Failure("Copy Reference already provides \(key).") }
                input[key] = value
            }
        }
        if input["arrangement"] != nil, input["revision"] == nil {
            throw Failure("--arrangement requires --revision N", code: "usage")
        }
        if input["originalBars"] != nil, input["arrangement"] == nil {
            throw Failure("--original-bars requires --arrangement.")
        }
        if command.required["operations"] != nil || payload != nil || (command.name == "compare" && input["arrangement"] == nil) {
            guard input["file"] != nil, input["revision"] != nil else {
                throw Failure("Edit operations require FILE and --revision N", code: "usage")
            }
            let interactive = isatty(STDIN_FILENO) != 0
            let data = payload ?? (interactive ? Data() : FileHandle.standardInput.readDataToEndOfFile())
            if payload == nil, data.isEmpty {
                if command.name == "compare" {
                    throw Failure("Supply --arrangement RANGES or pass edits with --json ARRAY, --input PATH or stdin.", code: "usage")
                }
                if interactive { throw Failure("Pipe an edit array or provide --json ARRAY or --input PATH", code: "usage") }
            }
            do {
                input["operations"] = try JSONSerialization.jsonObject(with: data)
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
