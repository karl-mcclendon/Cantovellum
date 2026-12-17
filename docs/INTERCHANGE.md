# MIDI and MusicXML

Use **File → Import MIDI or MusicXML…** to start a new project. Save the
result as a `.canto` file. Use **File → Export MIDI…** or
**File → Export MusicXML…** to share a score. Exports include every part,
including muted parts, over the full project length.

The CLI selects the format by extension. Each output path must be new.

```sh
canto demo cue.canto
canto export cue.canto cue.mid
canto export cue.canto cue.musicxml
canto import cue.mid from-midi.canto
canto import cue.musicxml from-xml.canto
```

## What transfers

| Data | Standard MIDI (`.mid`, `.midi`) | Uncompressed MusicXML (`.musicxml`, `.xml`) |
| --- | --- | --- |
| Structure | Read format 0 or 1. Write format 1 with a conductor track. | Read partwise or timewise. Write MusicXML 4.0 partwise. |
| Parts | One part per track and active channel. The first program change selects the GM instrument. | Separate part and instrument names. Prefer the MIDI program, then match a known instrument name. Apply chromatic transposition on import and export at concert pitch. |
| Timing | Rescale ticks per quarter to 480. Preserve trailing silence through the end-of-track event. A tie produces one attack. | Scale divisions to 480. Export overlapping voices, rests, chords and ties. Merge automatic barline splits on import. |
| Dynamics | Note-on velocity and controller events. | Per-note velocity, printed dynamics and playback directions. |
| Markers | Read markers and cue points. Write markers. | Rehearsal marks with offsets. |
| Notation | Cantovellum sequencer metadata preserves explicit spellings, multiple marks, slurs, tie segments, directions, clefs and overlapping notes at the same pitch. | Printed articulations, slurs, tremolo, pizzicato, arco and a text marking for individual legato notes. |
| Mixer | Initial CC 7, 10 and 91 carry volume, pan and reverb. A sequencer hint distinguishes these values from automation. | Standard volume and pan. A hidden direction preserves the reverb level. |
| Automation | MIDI controller messages. | Pedal playback directions. Hidden text directions preserve arbitrary CC data in Cantovellum. |

Import keeps the first tempo, meter and key signature for the entire score and
one instrument per part. Later changes are omitted. Both formats preserve the
signed fifths and major or minor mode. MusicXML uses explicit spellings
when supplied. Otherwise it spells pitches in the active key, including
raised minor leading tones such as C♯ in D minor. Timing rounds
to whole ticks. MIDI tempo rounds to whole microseconds per quarter note.

MusicXML import maps Ionian to major and Aeolian to minor. Omitted mode and
`none` default to major. Other modes are unsupported. Import reads written
measures once and skips grace notes. It does not expand repeats or preserve
engraving layout. Compressed `.mxl`, MIDI format 2 and SMPTE time divisions
are unsupported. MusicXML export requires at least one part. MIDI assigns 15
melodic channels per port, skipping channel 10.

The round-trip tests cover a part named Bob playing Flute, a D♭ carrying
both an accent and a staccato dot, a slur, a three-segment tie across a
barline and a pizzicato-to-arco change. MusicXML uses a hidden
`other-notation` marker to distinguish explicit ties from automatic bar
splits. External barline ties without that marker import as a single note.
Slurs and playing directions apply across a part. Nested and independent
per-voice slurs cannot be represented. MIDI editors that discard sequencer
metadata retain the sounding duration of tied notes.

Keep the original `.canto` file for project IDs, the current revision, motif
links, loops, mute and solo state, sound versions, articulation maps,
Audio Units and effects. Exports omit generated keyswitches and technique
controllers. Explicitly written low notes and controller automation remain.
Other applications may discard sequencer metadata and hidden directions.

## Swift

```swift
import Interchange
import ScoreCore

let score = try InterchangeIO.read(sourceURL)
try InterchangeIO.write(score, to: destinationURL)
```

The library validates imported and exported scores and writes atomically. The
Swift API can replace an existing destination.
