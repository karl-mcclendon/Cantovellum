# ScoreCore

`import ScoreCore` exposes the project model and local storage API. Use the
[CLI and MCP guide](CLI.md) for JSON edit operations.

## Project schemas 1–5

A `.canto` file is UTF-8 JSON. Opening it leaves the file untouched.
`ScoreStore.save` upgrades the file when its contents require a newer schema.
Subsequent saves retain that version even after removing the new fields.

| Schema | Minimum version required by the content |
| --- | --- |
| 1 | Basic projects, including existing motifs with notes. |
| 2 | Pinned sounds, playback articulations, explicit spellings, multiple marks, playing directions, slur endpoints or ties on score or sketch notes. |
| 3 | A brief, spots, passage links, or a sketch with text, explicit length, bass staff assignments or no notes. |
| 4 | A sketch with [directions for the agent](#sketch-directions). |
| 5 | A named percussion staff or an assigned sound with a custom percussion map. |

Schemas 1 and 2 load with an empty brief, spots and passages when those
fields are absent. Existing motif notes and IDs survive the upgrade.
Placing a motif records a passage, so saving the placement requires at
least schema 3. Sketches in older scores load with `intent` unset.
Saving a sketch direction upgrades the score to schema 4. Clearing it
later keeps schema 4.

Earlier readers reject newer schemas. Older schema 2 readers may drop
playback articulations and custom lists on save. Readers predating aux
channels can discard the extra sends, return settings and embedded impulses.

The project model values conform to `Codable`, `Equatable` and `Sendable`.
Score, Track, Note, Motif, Spot and Passage conform to `Identifiable`.
Their initializers accept string IDs and default to UUIDs.

```swift
Score(schemaVersion: Int = 1, id: String = UUID().uuidString, revision: Int = 0,
      title: String = "Untitled", tempo: Double = 100, numerator: Int = 4,
      denominator: Int = 4, key: Int = 0, mode: Tonality = .major,
      bars: Int = 16, tracks: [Track] = [], auxes: [AuxChannel] = AuxChannel.defaults,
      markers: [Marker] = [],
      motifs: [Motif] = [],
      loopStart: Int = 0, loopEnd: Int? = nil, loopEnabled: Bool = false,
      loopIntro: Bool = false, brief: String = "", spots: [Spot] = [],
      passages: [Passage] = [])

Track(id: String = UUID().uuidString, name: String = "Piano", program: Int = 0,
      clef: Clef = .treble, volume: Double = 0.8, pan: Double = 0,
      mute: Bool = false, solo: Bool = false, reverb: Double = 0.2,
      notes: [Note] = [], controls: [Control] = [],
      instrument: Plugin? = nil, effects: [Plugin] = [],
      sends: [String: Double]? = nil)

AuxChannel(id: String = UUID().uuidString, name: String, space: ReverbSpace? = nil,
           volume: Double = 1)
CustomImpulse(name: String, samples: Data, channels: Int)

Note(id: String = UUID().uuidString, pitch: Int = 60, start: Int = 0,
     duration: Int = 480, velocity: Int = 88,
     articulation: Articulation = .normal, spelling: String? = nil,
     slurStart: Bool = false, slurEnd: Bool = false,
     tieToNext: Bool = false, direction: PlayingDirection? = nil,
     playbackTechnique: String? = nil)

Control(tick: Int = 0, number: Int = 11, value: Int = 100)
Marker(tick: Int = 0, name: String = "Marker")
Motif(id: String = UUID().uuidString, name: String = "Motif",
      notes: [Note] = [], text: String = "", length: Int? = nil,
      bassNoteIDs: [String] = [], intent: SketchIntent? = nil)
Spot(id: String = UUID().uuidString, name: String, text: String = "",
     tick: Int, endTick: Int? = nil, seconds: Double? = nil,
     endSeconds: Double? = nil, motifID: String? = nil)
Passage(id: String = UUID().uuidString, motifID: String? = nil,
        spotID: String? = nil, trackID: String, noteIDs: [String])
Plugin(type: String = "aumu", subtype: String = "samp",
       manufacturer: String = "appl", name: String = "Sampler",
       state: Data? = nil, bypass: Bool = false)
```

| Field | Contract |
| --- | --- |
| Timing | `Score.ppq` is 480. Tick zero starts bar 1. `ticksPerBar` is 1920 × numerator ÷ denominator. `lengthTicks` is bars × ticksPerBar. |
| Meter and tempo | One meter and tempo. Numerator 1–32, denominator a power of two from 1–64, tempo 20–400 quarter notes per minute. Length 1–10,000 bars. |
| Bounds | Notes have positive duration and must fit within the score. Controllers precede the end tick. Markers may sit at the end tick. A cycle has positive length and excludes its end tick. An omitted initializer end defaults to the score length. |
| Cycle | With `loopEnabled` and `loopIntro` true, playback from before the cycle plays the intro once and repeats only the cycle. An absent `loopIntro` defaults to false. |
| Key | Signed fifths from −7 to 7. `Tonality` is `major` or `minor`. Absent or null `mode` decodes as major. Saving writes the mode. |
| IDs | Nonblank. Track, sketch, spot and passage IDs are unique within each collection. All score parts share a note ID namespace. Each sketch has its own note ID namespace. |
| MIDI | Pitch, GM program, controller number and value are 0–127. Velocity is 1–127. |
| Mix | Track volume and sends range from 0 to 1. Pan ranges from −1 to 1. Aux volume ranges from 0 to 2. Track order determines staff order. |
| Audio Units | Component codes contain four printable ASCII bytes, including spaces. JSON encodes optional state as Base64. Use [trusted components](Plugins.md). |
| Clefs | `treble`, `bass`, `alto`, `tenor` |
| Articulations | `normal`, `legato`, `staccato`, `tenuto`, `accent`, `marcato`, `pizzicato`, `tremolo` |

## Create a score

`Score()` starts with no tracks. `Score.empty(bars:)` starts with one piano
part and defaults to 16 bars. `Score.demo()` returns the orchestral demo.

`score.newFromEnsemble(title:)` returns a fresh score at revision 0.
The title defaults to `Untitled`. It keeps track order, IDs, clefs, patches,
effects, gain, pan, sends, auxes, tempo, meter, key, mode and bar count. It clears
notes, controllers, markers, the brief, sketches, spots and passages.
It resets mute and solo and disables cycling with the range set to the
full score.

The app exposes this as **New Score with Current Ensemble**. The CLI uses
`canto new next.canto --template source.canto` and saves at revision 1.

## Aux channels

`Score.auxes` holds up to eight ordered returns. `AuxChannel.defaults`
contains one Symphonic Hall return with ID `hall`, space `.symphonic`
and gain 0.4. New parts send 0.2 to it. Added returns start at unity.
A track initialized with `reverb: 0` starts dry.
Passing `sends` replaces the default send. Use `track.send(to:)` and
`track.setSend(_:to:)` with an aux ID and a linear gain. Renaming and
reordering preserve routing. `score.removeAux(id:)` clears the associated
sends. The Audio Unit host reserves track ID `aux:ID` for each return.

JSON keeps the send to ID `hall` in `reverb` and additional sends in `sends`
by ID. Scores with no `auxes` field load Symphonic Hall with the saved
`reverb` levels. An explicit `auxes` array, including an empty array, is preserved.

Set `space` to `.chamber`, `.stage`, `.symphonic`, `.hall` or `.grand`.
Use `nil` for effects only. Pre-delay is 0–250 ms, decay is a 0.25–2
multiplier, low cut is 20–2000 Hz and high cut is 2000–20000 Hz. Each
return also holds `volume`, `mute`, `solo` and ordered Audio Unit `effects`.

For a custom space set `space = .custom` and assign `customImpulse`. Changing
to another space clears the embedded audio. `ImpulseLoader.load(_:)` in
`Orchestra` converts a local WAV or AIFF file to 48 kHz interleaved Float32
samples, stored as Base64 in the project. Each impulse lasts up to 12 seconds
with one, two or four channels. True stereo uses LL, LR, RL, RR in source-first
order. Loading the project requires no access to the original file.

## Pitch and spelling

`Pitch.parse(_:)` accepts scientific pitch names and numeric strings.
C4 is MIDI 60. `Pitch.name(_:flats:)` offers a fixed spelling.
`score.pitchName(_:)` uses ASCII accidentals in the active key.
`score.keySignature.name(_:unicode:)` defaults to Unicode accidentals.

```swift
let minor = Score(key: -1, mode: .minor)
let major = Score(key: -1, mode: .major)
assert(minor.pitchName(61) == "C#4")
assert(major.pitchName(61) == "Db4")
```

`KeySignature.spelling(_:)` returns letter, alteration and octave.
`step(_:)` maps MIDI to a diatonic position. C4 is step 28. At a given step,
`pitch(_:)` adds `alteration(_:)` to `naturalPitch(_:)`. Pass a `Note` to
`step(_:)`, `spelling(_:)` or `name(_:unicode:)` to honor its explicit
spelling. A spelling such as `Db4` must agree with the MIDI pitch. Changing
the pitch clears it. A key change respells only notes without an override.

`Instrument.all` lists GM programs in order. `Instrument.lookup(_:)` and
`Instrument.find(_:)` expose program, name, family and default clef.
An unmatched search returns `nil`.

## Written marks and phrases

Set `note.marks` to an array such as `[.staccato, .accent]`. An empty array
means ordinary playing. The first mark occupies the legacy `articulation`
field and any others use `additionalMarks`. Changing the primary articulation
directly to a different value clears the other marks.

`note.playbackTechnique` optionally selects a `PatchTechnique.id` from
`track.currentSound.techniques` without changing the marks. A missing ID
or `nil` follows the written marks. See [playback rules](AUDIO.md).

`track.performanceNotes` derives the ordered attacks without editing the score.

- `tieToNext` joins an adjacent note of the same pitch. A broken tie fails
  validation. Call `track.clearBrokenTies()` after edits that remove targets.
- `slurStart` and `slurEnd` enclose separate attacks, including both endpoints.
  Slurs operate on the part, with one active span at a time.
- A `direction` of `pizzicato` persists until `arco`. The `pizzicato` mark
  alone applies to one note.

## Reusable sounds

A part has an independent name, clef and assigned instrument
(`currentSound`). `program` is the built-in playback program and can
serve as a fallback for a named patch. A score stores metadata in
`track.sound` and the optional Audio Unit once in `track.instrument`.
The Swift `sound` accessor combines both. Library revisions leave
existing scores untouched.

```swift
var library = try SoundLibrary.load()
var draft = SoundPreset(name: "Short flute", program: 73)
draft.setMapping(.init(written: .staccato, technique: "Shorten note",
                       match: .fallback, gate: 0.32))
let saved = try library.save(draft, makeDefault: true)
var bob = Track(name: "Bob", program: 73)
try bob.applySound(library.defaultSound(for: bob.program))
assert(bob.sound == saved)
```

Use `sounds(for:)` for saved alternatives. With no default, `defaultSound(for:)`
returns the built-in sound. `setDefault(_:)` accepts a current library sound
or the standard `SoundPreset.builtIn(program:)`. Applying a different sound
preserves clef, notation, controller curves, mix and insert effects. Use
`assignInstrument(_:)` to switch programs. `applySound(_:)` requires the
same program. Bypassing the instrument retains its state for later use.

The library retains the latest version of each sound. Save a new ID at
revision zero, or edit a saved copy and pass its current revision to
`save(_:makeDefault:)`. New library names are unique across programs.
Sound IDs, built-in labels, `default`, `builtin` and names starting with
`builtin-` or `local-` are reserved, ignoring case. `remove(_:)`
clears a matching default. Writes lock the directory, check for concurrent
changes and replace the file atomically. Reload after a conflict.

The default file is `~/Library/Application Support/Cantovellum/Sounds.json`.
Use `CANTOVELLUM_SOUND_LIBRARY` or `SoundLibrary.load(from:)` to select a
different file. Loading a missing file returns an empty library. Invalid
files and symbolic links fail. The file size limit is 256 MiB. UTF-8 limits
are 128 bytes per ID, 512 per sound or technique name and 1,024 per patch.

### Instruments and palettes

Creating a `SoundPreset` without a program makes piano the initial
fallback. Optional `family`, `collection`, `partName` and `preferredClef`
describe the instrument and provide defaults for `makeTrack()`.
`capturePatch(_:)` saves state supplied by the assigned Audio Unit.
The instrument library upgrades to schema 2 on saving new metadata
or palettes. Named percussion layouts and custom hit maps require schema 3.

```swift
let flute = try library.save(SoundPreset(name: "Chamber Flute", program: 73,
                                        family: "Woodwinds", partName: "Flute"))
let duet = try library.savePalette(InstrumentPalette(name: "Duet", parts: [
    PalettePart(name: "Flute I", instrumentID: flute.id),
    PalettePart(name: "Flute II", instrumentID: flute.id)
]))
let score = Score(tracks: try library.tracks(for: duet))
let captured = library.palette(name: "Tour", tracks: score.tracks)
```

Palettes store ordered names, optional clefs and instrument references.
`palette(name:tracks:)` keeps snapshots for local or older assignments.
Each call to `tracks(for:)` produces independent parts with unique IDs.
`savePalette(_:)` and `removePalette(_:)` check the supplied version.
A referenced library instrument must be removed from linked rows before
deletion. Pinned copies remain usable.

### Percussion staves

`SoundPreset.percussionHits` returns the available kit, including offline
assignments. Set `percussionMap` on a captured Audio Unit for a custom kit.
Every hit has a stable ID, display name, source MIDI key, built-in fallback
key, position and head. Hit IDs, names and source keys must be unique.
Suggested positions may repeat in a kit. Use `PercussionHit.placing(_:)`
to resolve collisions on a shared staff.

`PalettePart.percussion` and `Track.percussion` are optional ordered hit
lists. Omit the list for an unrestricted instrument. A single hit renders
on a centered line. A shared staff uses up to 17 unique positions from
−8 through +8, with 0 on the middle line and positive values above it.
An empty list is invalid. Use `splitPercussion()` for independent rows and
`combiningPercussion(_:)` to join parts from one matching source.

`Note.pitch` holds the source key. Resolve it through
`track.percussionHit(_:)` to recover its identity. `assignInstrument(_:)`
remaps the notes by hit ID and rejects a kit missing any assigned hit.
Editing an instrument remaps only linked palette rows. Capture and new
score creation copy the staff layout.

### Patch articulations

`SoundPreset.techniques` lists each articulation’s `id`, `name` and
`trigger`. It reads supported BBCSO patch state or derives entries from
the sound’s mappings. Existing scores and libraries need no conversion.
`upsertTechnique(_:)` and `removeTechnique(id:)` save the edited list in
`customTechniques` with up to 256 entries. `revertTechniques()` restores
automatic detection and preserves the current mappings.

`assignTechnique(_:to:)` links a technique to a written mark. Reassign
linked marks or call `removeMapping(for:)` before removing a technique.

### Playback mappings

Each `ArticulationMapping` has a written mark, technique name, match quality
(`exact`, `near`, `fallback`), gate multiplier (0.05–2), velocity offset
(−126 to 126), optional tremolo repetition and a trigger. `mapping(for:)`
returns the standard behavior for a missing row. `applyTemplate(_:)` replaces
the map. The `bbcsoCoreFlute` and `berkleeFlute` templates mark patch triggers
as unverified. Confirm assignments against the loaded patch before using them.

Triggers use `none`, `unverified`, `keyswitch` or `controller`. Active triggers
require an Audio Unit and a Normal reset of the same kind. Keyswitch pitches
range from 0–127 with velocities 1–127. Controller rows share the Normal CC
number (0–119) with values 0–127. Lead time is 0–480 ticks. Updating the
track's plug-in state marks active triggers unverified.

## Brief, sketches and spotting

`score.brief` holds the overall musical direction. A sketch holds a musical
idea and a spot describes what should happen at a point or over a span.
A passage links actual score notes to either or both. These fields stay
in the project. MIDI and MusicXML exports include the placed music and
keep spotting directions separate from score markers.

```swift
var score = Score(tempo: 120, tracks: [Track(id: "piano")],
                  brief: "Leave space for dialogue.")
let sketch = Motif(id: "home", name: "Home", notes: [
    Note(id: "left", pitch: 48, duration: 960),
    Note(id: "right", pitch: 67, start: 480)
], text: "Leave the fifth open.", length: 1920, bassNoteIDs: ["left"])
try score.defineMotif(sketch)
let spot = Spot(id: "door", name: "Door opens", text: "Start the swell here.",
                tick: score.tick(at: 6), seconds: 6, endSeconds: 8, motifID: sketch.id)
score.spots.append(spot)
try score.placeMotif(sketch.id, on: "piano", at: spot.start(in: score),
                     spotID: spot.id)
try score.validate()
```

### Piano sketches

`score.motifs` stores the sketches. `defineMotif(_:)` adds or replaces a
sketch by ID. A sketch can start as text alone. Its note ticks are relative
to the sketch start. `bassNoteIDs` lists notes on the lower staff. All other
notes use the upper staff. A tie must stay on one staff.

`durationTicks` uses `length` when set, including trailing rests. An explicit
length must cover all notes and be between one tick and 10,000 bars in the
current meter. Without it, the duration ends at the last note release or
is zero for an empty sketch.

### Sketch directions

`Motif.intent` guides an agent arranging the sketch. Changing it leaves
the original sketch notes, existing placements and playback unchanged.
`nil` means the sketch has no direction.

Set `scope` to `global` for the whole score or `local` for listed locations
only. An empty local list leaves the sketch unassigned.

Both `defaults` and each location’s `values` accept any combination
of these optional fields.

| Field | Choices |
| --- | --- |
| `prominence` | `subtle`, `supporting`, `featured`, `dominant` |
| `fidelity` | `inspiration`, `recognizable`, `faithful` |
| `recurrence` | `once`, `occasional`, `recurring`, `continuous` |

Each entry in `locations` identifies a spot by `spotID` or a range of
score bars by `startBar` and `endBar`. Bar numbers start at 1 and include
both ends. Ranges cannot overlap. Each spot ID may appear once.
Resolve each field independently, using the spot, then the matching
bars, then the defaults.

Set `withhold` to `true` and omit custom values to keep the sketch out
of a location. Withholding takes priority wherever locations overlap.
Overlapping spots can specify different fields. If they disagree on a
field, the agent should ask for clarification. A spot without an end
marks an entrance and cannot specify or inherit `continuous`. A setting
of `once` applies across the scope where it was set, even if another
setting changes midway through.
See the [Mara example](CLI.md#set-sketch-directions) for the JSON edit.

### Spot timing

- For musical time, use `tick` and optionally `endTick` within
  `0...score.lengthTicks`. The tick positions stay fixed when tempo changes.
- For elapsed time, use nonnegative `seconds` and optionally `endSeconds`.
  These take precedence over cached ticks. The time stays fixed when tempo
  changes, even if it falls beyond the end of the score.

An end must follow its start. Omit the end to mark a point. Call
`spot.start(in: score)` and `spot.end(in: score)` for current tick positions.
`score.seconds(at:)` and `score.tick(at:)` convert between units, rounding
to the nearest tick. Loading and saving refresh cached ticks.

Use `score.removeSpot(_:)` to remove a spot and its references from
sketch directions and passages. Placed notes remain intact.

### Passage links

`placeMotif(_:on:at:transform:count:interval:spotID:)` requires a sketch
with notes. It returns new score notes with fresh IDs and records a passage
per repetition. The `at` argument sets the placement tick. An optional
`spotID` links the passage to that spot. The spot's own `motifID` records
the intended sketch independently of what was placed.

`MotifTransform` accepts transpose, stretch, retrograde, inversion pivot
and velocity override. The default repeat interval is the scaled sketch
duration. Changing the source sketch, calling `removeMotif(_:)` or moving
a spot leaves the placed notes unchanged.

To link an existing variation, append a `Passage` with a `trackID`, one or
more distinct note IDs on that track and a `motifID`, `spotID` or both.
After deleting notes, tracks, sketches or spots directly, call
`score.reconcileComposition()` before validation. This clears deleted
references, retains surviving links and removes passages when the last
note or last reference disappears. Saving rejects dangling IDs.

## Save and revise

```swift
try ScoreStore.save(.demo(), to: url, expectedRevision: nil)
var draft = try ScoreStore.load(url)
draft.tempo = 96
draft = try ScoreStore.save(draft, to: url, expectedRevision: draft.revision)
```

Use `nil` for creation and the last read revision for updates. The store
validates reads and writes, serializes local saves with a directory lock,
checks identity and revision, then atomically replaces the file. Keep the
returned score. `allowReplacement: true` permits explicit Save As over
another valid project at the expected destination revision.

`validate()` throws `ScoreError.invalid` on invalid project data.
A revision mismatch throws `ScoreError.conflict`. Reread before retrying.

A clean editor records automatic reload of the same project as one undoable
change. Undo preserves the current revision in memory. Saving the restored
content creates a new revision. Manual reload and a different project ID
clear the editor’s undo history.

`RevisionReview(previous:current:)` compares two snapshots. It exposes
`summary`, `briefChanged`, `changedSketchIDs` and `changedSpotIDs`.
`changedRanges` lists the affected score notes and controller events in
both versions, including the original position of a moved note. Gaps of
less than two bars in the current meter join adjacent changes. Each range
ends at the last note release or one tick past the last controller event.
`changedTicks` covers all ranges, or is `nil` when there are none.
`performanceChanged` flags tempo, mix and part sound changes so callers can
compare playback at the current position even without note edits.
