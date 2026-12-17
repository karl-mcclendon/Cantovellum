# ScoreCore

`import ScoreCore` exposes the project model and local storage API. Use the
[CLI and MCP guide](CLI.md) for JSON edit operations.

## Project schema 1

A `.canto` file is UTF-8 JSON. Public model values conform to `Codable`,
`Equatable` and `Sendable`. Score, Track, Note and Motif also conform to
`Identifiable`. Their initializers accept string IDs and default to UUIDs.

```swift
Score(schemaVersion: Int = 1, id: String = UUID().uuidString, revision: Int = 0,
      title: String = "Untitled", tempo: Double = 100, numerator: Int = 4,
      denominator: Int = 4, key: Int = 0, mode: Tonality = .major,
      bars: Int = 16, tracks: [Track] = [], markers: [Marker] = [],
      motifs: [Motif] = [],
      loopStart: Int = 0, loopEnd: Int? = nil, loopEnabled: Bool = false)

Track(id: String = UUID().uuidString, name: String = "Piano", program: Int = 0,
      clef: Clef = .treble, volume: Double = 0.8, pan: Double = 0,
      mute: Bool = false, solo: Bool = false, reverb: Double = 0.2,
      notes: [Note] = [], controls: [Control] = [],
      instrument: Plugin? = nil, effects: [Plugin] = [])

Note(id: String = UUID().uuidString, pitch: Int = 60, start: Int = 0,
     duration: Int = 480, velocity: Int = 88,
     articulation: Articulation = .normal)

Control(tick: Int = 0, number: Int = 11, value: Int = 100)
Marker(tick: Int = 0, name: String = "Marker")
Motif(id: String = UUID().uuidString, name: String = "Motif",
      notes: [Note] = [])
Plugin(type: String = "aumu", subtype: String = "samp",
       manufacturer: String = "appl", name: String = "Sampler",
       state: Data? = nil, bypass: Bool = false)
```

| Field | Contract |
| --- | --- |
| Timing | `Score.ppq` is 480. Tick zero starts bar 1. `ticksPerBar` is 1920 × numerator ÷ denominator. `lengthTicks` is bars × ticksPerBar. |
| Meter and tempo | One meter and tempo. Numerator 1–32, denominator a power of two from 1–64, tempo 20–400 quarter notes per minute. Length 1–10,000 bars. |
| Bounds | Notes have positive duration and must fit within the score. Controllers precede the end tick. Markers may sit at the end tick. A cycle has positive length and excludes its end tick. An omitted initializer end defaults to the score length. |
| Key | Signed fifths from −7 to 7. `Tonality` is `major` or `minor`. Absent or null `mode` decodes as major. Saving writes the mode. |
| IDs | Nonblank. Track IDs are unique per score. All parts share a note ID namespace. Template IDs are unique per score. Each template has its own note ID namespace. |
| MIDI | Pitch, GM program, controller number and value are 0–127. Velocity is 1–127. |
| Mix | Volume and reverb range from 0 to 1. Pan ranges from −1 to 1. Track order determines staff order. |
| Audio Units | Component codes contain four printable ASCII bytes, including spaces. JSON encodes optional state as Base64. Use [trusted components](Plugins.md). |
| Clefs | `treble`, `bass`, `alto`, `tenor` |
| Articulations | `normal`, `legato`, `staccato`, `tenuto`, `accent`, `marcato`, `pizzicato`, `tremolo` |

## Create a score

`Score()` starts with no tracks. `Score.empty(bars:)` starts with one piano
part and defaults to 16 bars. `Score.demo()` returns the orchestral demo.

`score.newFromEnsemble(title:)` returns a fresh score at revision 0.
The title defaults to `Untitled`. It keeps track order, IDs, clefs, patches,
effects, gain, pan, sends, tempo, meter, key, mode and bar count. It clears
notes, controllers, markers and phrase templates, resets mute and solo, and
disables cycling with the range set to the full score.

The app exposes this as **New Score with Current Ensemble**. The CLI uses
`canto new next.canto --template source.canto` and saves at revision 1.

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
`pitch(_:)` adds `alteration(_:)` to `naturalPitch(_:)`. Staff entry applies
⌥ or ⇧⌥ to this in-key pitch to raise or lower it by one semitone.
Changing key or mode respells stored MIDI pitches.

`Instrument.all` lists GM programs in order. `Instrument.lookup(_:)` and
`Instrument.find(_:)` expose program, name, family and default clef.
An unmatched search returns `nil`.

## Optional phrase templates

`defineMotif(_:)` stores a nonempty template of relative notes.
`placeMotif(_:on:at:transform:count:interval:)` inserts ordinary notes with
new IDs and returns them. `MotifTransform` accepts transpose, stretch,
retrograde, inversion pivot and velocity override. The repeat interval
defaults to the scaled phrase length. Redefining a template or calling
`removeMotif(_:)` leaves existing notes unchanged.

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
