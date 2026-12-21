# Composing with agents through canto

`canto` gives an agent access to the score you’re editing in Cantovellum.
It can read your selection, develop a sketch, show a draft in the editor
and play the original and proposed music in one clip. When it saves,
you can edit the new notes directly in the app.

Use the [setup guide](../README.md#connect-your-agent) to connect through
the shell or [MCP over stdio](#mcp-over-stdio). Both interfaces use the
same commands, validation and project storage. Run `make build` from the
checkout for `.build/debug/canto` or `make package` for `dist/canto`.

## Start with a saved project

Use `canto active` or `canto_active` with empty arguments to find the project
open in Cantovellum. Check `ready` before using its `reference`. Pending edits
in the app or a changed file on disk require reconciliation first. The CLI
returns an absolute path. MCP only exposes files directly inside its root.
Use `reference` for the project as a whole. When present, `selection` contains
the current Copy Reference arguments for a focused `canto_read`.

```zsh
canto active | canto read --reference - --compact
canto active | jq -ce .selection | canto read --reference -
```

Run `canto overview FILE` or call `canto_overview` with `{"file":"cue.canto"}`.
The index includes timing, markers, loop, track and sketch IDs, note counts,
spots and passage links. The brief is limited to 512 characters and sketch
and spot text to 160. Use `read --field brief` or a focused read for the full
text. The index excludes notes, controller events and preset bytes.

Reuse the fields in `reference` (`file`, `projectId` and `revision`) in the
next MCP call. In the shell, use `--project-id ID --revision N` to check
the same snapshot when reading, [reviewing](#review-a-score), editing,
rendering or exporting. If it changed, inspect the project again.

| Goal | CLI | MCP |
| --- | --- | --- |
| Find an instrument | `instruments --search "BBCSO flute"` | `canto_instruments` with `search` |
| Find a percussion hit | `instruments --search snare` | `canto_instruments` with `search: "snare"` |
| Inspect an ensemble | `palettes --palette Chamber` | `canto_palettes` with `palette` |
| Start from a palette | `new cue.canto --palette Chamber` | `canto_new` with `file` and `palette` |
| Get the composer review guide | `skill` | `canto_skill` with `{}` |
| Map the form of a score | `structure cue.canto` | `canto_structure` with `file` |
| Audition a shorter ending | `compare cue.canto --revision 2 --arrangement 1-2,4` | `canto_compare` with `file`, `revision` and `arrangement: ["1-2","4"]` |
| Inspect the music in two bars | `read cue.canto --track fl --bars 2-3 --exact` | `canto_read` with `track`, `bars` and `exact: true` |
| Inspect one passage | `read cue.canto --passage answer --exact` | `canto_read` with `passage` and `exact: true` |
| Check a voicing | `harmony cue.canto --at 2:3` | `canto_harmony` with `at: "2:3"` |
| Find velocity outliers and repeated rhythms | `diagnose cue.canto --bars 1-4` | `canto_diagnose` with `bars: "1-4"` |
| Hear a passage | `listen cue.canto clip.wav --bars 1-2` | `canto_listen` with `bars: "1-2"` |
| Compare the proposal to the original | `compare cue.canto pair.wav --bars 1-2 --revision 2 --input edit.json` | `canto_compare` with `bars`, `revision` and `operations` |
| Look up an operation | `help notes.set` or `schema notes.set` | `canto_schema` with `{"command":"notes.set"}` |
| Check an edit | `edit cue.canto --revision 2 --input edit.json --dry-run` | `canto_edit` with `operations` and `dryRun: true` |
| Check the proposed playback | `analyze cue.canto --revision 2 --input edit.json --playback` | `canto_analyze` with `operations`, `revision` and `playback: true` |
| Show a milestone in the app | `progress cue.canto --revision 2 --message "Shaping the brass entrance"` | `canto_progress` with `revision` and `message` |
| Hear the proposal | `render cue.canto test.wav --bars 2-3 --revision 2 --input edit.json` | `canto_render` with the same `operations`, `bars` and a new `output` |

Prefix shell commands with `canto`. Use `canto COMMAND --help` for flags
or `canto help guide` for the full walkthrough.

## Preview the violin answer

In [*Waterside*](../Examples/README.md#edit-a-copy), the violin echoes
the clarinet in bar 3. Try leaving the first two beats of that answer
silent. Compare the full quartet in bars 2–4 so you hear the lead-in
and the next phrase.

Use the [quick start](../README.md#build-and-open) to open a fresh copy
of the score. In the same terminal, run this zsh example with `jq`.
It reads the eight violin notes in order and proposes removing the
first four. The comparison and the draft use the same saved revision.

```zsh
(
  set -eu
  file="${scores:?Run the quick start first}/Waterside.canto"
  violin=$(dist/canto read "$file" --track vn --bars 3 --exact)
  project=$(jq -er .id <<<"$violin")
  revision=$(jq -er .revision <<<"$violin")
  edits=$(jq -ce '[{op:"notes.remove", track:"vn",
    noteIDs:[.score.tracks[0].notes[:4][].id]}]' <<<"$violin")
  proposal=(--project-id "$project" --revision "$revision" --json "$edits")
  dist/canto compare "$file" "$scores/answer.wav" --bars 2-4 "${proposal[@]}"
  dist/canto edit "$file" --dry-run "${proposal[@]}"
  afplay "$scores/answer.wav"
)
```

The clip plays the original first, then the later violin entrance.
When the dry run returns `delivered: true`, inspect **Agent draft** in the
editor. If it returns `false`, [check the connection](#keep-work-visible-in-the-editor).
The score remains at revision 1. Use a new WAV name to repeat the comparison.

With MCP, pass the composer's **Copy Reference** JSON to `canto_read`.
Use the four selected `noteIDs` in a `notes.remove` operation on track
`vn`. Pass the same `file`, `projectId`, `revision` and `operations` to
`canto_compare` with `bars: "2-4"` and to `canto_edit` with `dryRun: true`.
If your client cannot play inline audio, set `output` to a new WAV file
name for the comparison. To save the chosen version, follow
[Editing a shared score](#editing-a-shared-score). Read the new revision
before continuing.

## First project

Build a [four-bar canon](../Examples/canon.json) from a piano sketch.
The violin introduces the subject and the viola answers at half speed.
Run this zsh block from the repository root after `make build`. It requires
`jq`. Each run prints a new temporary directory and keeps the score,
sound library and exports there. A failed creation or preview stops the
block before any edit.

```zsh
(
  set -eu
  canto="$PWD/.build/debug/canto"
  batch="$PWD/Examples/canon.json"
  scratch=$(mktemp -d)
  echo "$scratch"
  export CANTOVELLUM_SOUND_LIBRARY="$scratch/Sounds.json"
  cd "$scratch"
  created=$("$canto" new cue.canto --blank)
  project=$(jq -er .id <<<"$created")
  revision=$(jq -er .revision <<<"$created")
  edit=(edit cue.canto --project-id "$project" --revision "$revision")
  "$canto" "${edit[@]}" --input "$batch" --dry-run
  "$canto" "${edit[@]}" --input "$batch"
  "$canto" read cue.canto --track lead --bars 1-2
  "$canto" analyze cue.canto
  "$canto" export cue.canto cue.mid
  "$canto" export cue.canto cue.musicxml
  "$canto" import cue.mid imported.canto
  "$canto" render cue.canto cue.wav
  "$canto" render cue.canto excerpt.wav --bars 2-3
  "$canto" render cue.canto lead.wav --loop --track lead
)
```

Expect three string parts, 26 notes and revision 2. Open `cue.canto` in
Cantovellum to change the answer by hand or ask the agent for a variation.

Use `canto list [DIRECTORY]` to find visible `.canto` files directly in a
directory. The default is the current directory. Symbolic links are excluded.
Use `demo FILE` for an orchestrated example. By default `new FILE` creates
one piano track. Creation, import, export and render require new paths.

MIDI and uncompressed MusicXML use the extensions `.mid`, `.midi`, `.xml`
and `.musicxml`. Keep the original project to retain stable IDs, the brief,
piano sketches, spotting directions, passage links and Audio Unit settings.

## Review a score

Run `canto skill` or call `canto_skill` with `{}` for the built-in composer
review guide. Both return the same short text in `skill`. No project or
separate installation is required.

For a blind first listen, hear the mix before reading the brief. Note where
the music changes pace, which voices lead and where the climax lands. Then
compare that impression with the brief, sketches and timed directions in
`overview`. Inspect the passages in question and audition changes in context.

These review commands leave the score intact. Reuse the ID and revision
for every step. With `--input` or `--json`, supply the revision and a nonempty
edit array. The equivalent MCP field is `operations`.

### Map the form

`structure` covers the whole score by default. Narrow it with `--bars`
or `--track`. Try these examples on the [first project](#first-project).

```zsh
canto structure cue.canto
canto structure cue.canto --track lead --limit 3
canto structure cue.canto --bars 1-4 --sections \
  '[{"bars":"1-2","name":"Subject"},{"bars":"3-4","name":"Answer"}]'
```

Inspect `sections` for changes in activity, register and harmony. Listen at
each proposed boundary to check whether you hear a transition. Compare
`linkedThemes` (explicit passage links) with `recurrences` (similar melodic
figures inferred from the notes). Each recurrence shows representative
`returns` and the full `returnCount`. Markers and spots appear separately
in `landmarks`. Their text has no effect on the inferred form.

Read `boundary.evidence` for the changes across a transition and `similarTo`
for a possible earlier related section. Compare `activity.onsetsPerBar`
(chords count once) with `activity.attacksPerBar` (every attack counts).
`harmony.centerCandidates` weighs bass and pitch durations. Verify possible
centers by ear. Each section's `harmony.progression` samples up to eight
changes from the longest sounding pitched frame per bar. Check `frames`
for ambiguous candidates and `omitted` for the remaining change count.
Run `canto harmony` for the individual changes within bars.

Choose one method for `canto_structure` or the CLI.

- **Infer sections.** Set `limit` to cap their number at 1–24. The default
  cap is 12. The result can have fewer sections.
- **Supply sections.** Pass `sections` as an array of up to 24 ranges in
  order covering the selected bars once, with no gaps or overlaps. Each
  object requires `bars`. An optional `name` can have up to 128 characters.
  Omit `limit`.

### Try another arrangement

To test an earlier cadence, skip bar 3 of the four-bar example. These
commands analyze the shorter score, write a listening clip, compare the
join and render the complete alternative to a new file.

```zsh
canto structure cue.canto --revision 2 --arrangement 1-2,4
canto listen cue.canto short.wav --revision 2 --arrangement 1-2,4 --builtin
canto compare cue.canto join.wav --revision 2 --arrangement 1-2,4 --builtin
canto render cue.canto cut.wav --revision 2 --arrangement 1-2,4 --builtin
```

List source bars in playback order. A range includes both endpoints.
Omit a bar to cut it, repeat it to hear it again or reorder ranges to
move a section. For example, `--arrangement 1-2,1,3-4` returns to bar 1
before continuing. The CLI also accepts a JSON array. MCP uses that array
directly. Use 1–128 ranges totaling at most 10,000 bars. The projection
limit is one million events, passage references and sketch locations
combined.

For a specific A/B, call `canto_compare` with the following arguments.
This plays the original last three bars against the proposed last two.

```json
{
  "file": "cue.canto",
  "revision": 2,
  "arrangement": ["1-2", "4"],
  "originalBars": "2-4",
  "bars": "2-3",
  "builtin": true
}
```

- **A** is the original. Select it with `--original-bars` (`originalBars`)
  only when comparing arrangements. With an explicit B window, A defaults
  to the same position, clipped to fit, or the original ending.
- **B** is the proposed arrangement. All other selectors, including
  `--bars` and `--sections`, refer to the proposed score. With no window,
  `compare` focuses on the first changed join. The sides can differ in length.
- **Check the mapping.** In `arrangement.segments`, `sourceBars` maps to
  `bars` with ticks and seconds for each. `arrangement.firstChange` marks
  the first difference when present. For A/B clips, `originalWindow`
  describes A and the top-level timeline describes B.

Spots tied to bars follow the music. Spots tied to seconds stay at their
picture time. An arrangement requires the source revision. Use it only on
`structure`, `listen`, `compare` or `render`. Omit edit operations,
`listen --source` and `render --motif`. The proposal stays in memory.
`edit` does not accept an arrangement.

### Harmony and diagnoses

```zsh
canto harmony cue.canto --at 2:3
canto harmony cue.canto --seconds 3.6
canto harmony cue.canto --start 2:3 --end 3:1 --limit 12
canto diagnose cue.canto --track lead --bars 1-4
```

- **Harmony** accepts one point (`at`, `tick`, `seconds`) or range (`bars`,
  `start` with exclusive `end`). Positions accept absolute ticks or
  `bar:beat[:tick]`. Each frame lists the `voicing` from low to high,
  including doublings. Distinct `pitchClasses` correspond to semitone
  `intervalsAboveBass` modulo 12. Chord `candidates` can include inversions.
  If no exact chord fits, an interpretation with an omitted third or fifth
  is marked `ambiguous`. Unpitched percussion stays out of chord labels.
  Resolve `attacks`, `holds` and `releases` in the `notes` dictionary by ID.
  A held pitch may begin before the range. A release at score end is
  included. Continue at `nextTick` with the original end, or inspect a
  final release with `--tick`.
- **Diagnose** compares unusually quiet or loud attacks to both the part's
  median velocity and the median of up to four attacks on each side plus
  the current attack. Ties count once. It also finds runs of four or more
  bars with the same attack pattern. Check `rules` and the note IDs in
  `findings` against the phrasing. Pass `nextOffset` as `--offset` to continue.
  Use `analyze --playback` for performed timing and sound mappings.

Both default to 96 results. Use `--limit` from 1 to 512 and `--track` to narrow
the response. For the underlying notes in time order, use
`canto read cue.canto --bars 1-2 --exact`.

### Listen and compare

These examples use the lead in the [first project](#first-project).

```zsh
canto listen cue.canto phrase.wav --bars 1-2 --context 1 --builtin
canto listen cue.canto beat.wav --source cue.wav --at 2:3
canto compare cue.canto pair.wav --bars 1-2 --revision 2 --builtin --json \
  '[{"op":"notes.set","track":"lead","bars":"1-2","velocityDelta":-8}]'
```

For a saved plug-in sound, use `--trust-plugins` in the CLI on a trusted
project. For a General MIDI preview, use `--builtin`. To review a recorded
mix, `listen --source` accepts mono or stereo WAV starting at score time
zero (16-, 24- or 32-bit integer PCM at 8–192 kHz).
Omit operations, arrangement, track and engine flags with a source.
Check that the bounce matches the score revision before relying on its timing.

Choose a point, range or `--spot ID`. A point selects its bar when it fits.
Explicit selections take precedence. Without a selection, `listen` starts
at the beginning. For local note or controller edits, `compare` selects
the changed bars, including both positions of a move and tied durations.
Check `autoFocused`, `changeStart` and `changeEnd`. Global mix changes or
unchanged music start at the beginning.

Set `--context` from 0 to 8 bars on each side. It defaults to 1 for points,
spots and automatically selected changes and 0 for explicit ranges.
Use `focusStart` and `focusEnd` for new coverage, `start` and `end` for actual
ticks including context, and `timeline` for bar positions and clip offsets.
For another page, reuse `next.start`, `next.end` and `next.context` with the
same file, revision and playback options. Pages follow bar boundaries when
possible. A bar longer than the clip limit is split within the bar. Context
shrinks as needed. `timeline` includes at most 128 entries. If
`timelineTruncated` is true, request fewer bars for the remaining offsets.

**Compare** plays A (the original) then B (the proposal) with a
0.4-second gap. Pass `--order ba` to reverse them. Keep the tempo and meter
unchanged. Use `--unmatched` when evaluating a gain change. RMS matching
can cancel the entire difference on an isolated track.

Matching attenuates the louder take. It skips pairs with either take at
or below −90 dBFS RMS. A common gain reduction still applies if needed to
keep peaks at or below −1 dBFS. Check `stats.matched`, `stats.matchReason`
and the two entries in `stats.segments`.

| Segment fields | Meaning |
| --- | --- |
| `side`, `startSeconds`, `endSeconds` | A or B and its location in the delivered clip |
| `sourceRMSDBFS`, `clippedSamples` | Original audio level and count of source samples at or beyond full scale |
| `rmsDBFS` | Level used for matching, after conversion and up to 2 ms of fade at each edge, excluding the gap |
| `gainDB`, `outputRMSDBFS`, `outputPeakDBFS` | Applied gain and levels of the delivered take |

| Delivery | Listen per clip | Compare per side |
| --- | --- | --- |
| Inline mono | 29.5 s | 14.5 s |
| Inline stereo (`--stereo`) | 14.75 s | 7.15 s |
| New 48 kHz stereo WAV file | 60 s | 60 s |

Supply a new file name positionally or with `--output` to write the clip.
Omit it for a compact WAV. The CLI places base64 in `audio`. MCP clients
using the
[audio format](https://modelcontextprotocol.io/specification/2025-03-26/server/tools#audio-content)
receive one `audio/wav` block after the JSON text. The bytes appear only
in that block. MCP 2024-11-05 requires a new `output` file. All MCP file
names, including `source`, must be directly inside the configured root.

For example, call `canto_compare` with the current revision and operations.

```json
{
  "file": "cue.canto",
  "bars": "1-2",
  "revision": 2,
  "builtin": true,
  "order": "ba",
  "operations": [
    {"op": "notes.set", "track": "lead", "bars": "1-2", "velocityDelta": -8}
  ]
}
```

## Reuse an ensemble

This independent example uses the parts and mix from *Waterside*.

```zsh
(
  set -eu
  canto="$PWD/.build/debug/canto"
  source="$PWD/Examples/Waterside.canto"
  scratch=$(mktemp -d)
  echo "$scratch"
  cd "$scratch"
  "$canto" new variation.canto --template "$source" \
    --title Variation --bars 12 --meter 6/8
  "$canto" read variation.canto --compact
)
```

A template creates a separate project at revision 1. It retains track IDs and
order, names, clefs, programs, Audio Unit presets, effects, sends, auxes,
meter, tempo, key, mode and bar count. Notes, controller events, markers,
the brief, sketches, spots and passages start empty. Mute and solo reset.
The loop is disabled and spans the new
project. The default title is `Untitled`. Override settings with `--title`,
`--bars`, `--meter`, `--tempo`, `--key` or `--mode`. For a new project or
template, `--meter N/D` accepts numerators 1–32 and power-of-two denominators
1–64. The loop spans the resulting bar count and meter. Choose one of
`--template`, `--blank` or [a palette](#instruments-and-palettes).

Use `read --compact` to inspect projects with large presets. Each instrument and
effect retains its name, component codes and bypass flag. The read-only
`hasState` flag indicates whether the project stores a preset. Ordinary reads
include the original Base64 state. Compact reads work with track and bar
filters. Compact reads also replace custom impulse samples with the recording
name, channel count and frame count. Edit responses omit preset and impulse
bytes unless `--full` is set.

## Instruments and palettes

An **instrument** combines a plug-in or built-in source with a patch,
articulation rules and a built-in fallback. A **palette** lists named parts
and their instruments in score order. `new --palette` copies those assignments
into an empty score. Subsequent changes to the palette, library or score stay
independent. Use `--template` to copy a score's mix and project settings too.

This zsh example uses a disposable library and built-in sounds. The two flute
parts share a starting instrument. Only the second part changes on assignment.

```zsh
(
  set -eu
  canto="$PWD/.build/debug/canto"
  cd "$(mktemp -d)"
  export CANTOVELLUM_SOUND_LIBRARY="$PWD/library.json"
  "$canto" instrument-save --name "Core Flute" --from builtin-73 \
    --family Woodwinds --part-name Flute \
    --rules '[{"op":"sound.map","written":"staccato","gate":0.35}]'
  "$canto" instrument-save --name "Glass Tide" --fallback "Warm Pad" --family Synths
  "$canto" palette-save --name Chamber --parts '[
    {"name":"Flute I","instrument":"Core Flute"},
    {"name":"Flute II","instrument":"Core Flute"},
    {"name":"Highland Pipes","instrument":"builtin-109"}]'
  "$canto" new cue.canto --palette Chamber --palette-revision 1 > score.json
  second=$(jq -r '.tracks[1].id' score.json)
  jq -n --arg part "$second" '[
    {op:"instrument.apply",track:$part,instrument:"Glass Tide",instrumentRevision:1}
  ]' > assign.json
  "$canto" edit cue.canto --revision 1 --input assign.json --dry-run
  "$canto" edit cue.canto --revision 1 --input assign.json
  "$canto" palette-capture cue.canto --revision 2 --name "Concert Draft"
)
```

### Configure and assign an instrument

1. Search `plugins --search BBCSO` for registered sources and
   `instruments --search "BBCSO flute"` for saved instruments. Results
   include `configured` and built-in `instruments`. Select by stable ID or
   unique name. A saved name takes precedence over a built-in program name.
2. Use `instrument-save --name NAME --plugin ID` to reference a registered
   source. The command leaves the plug-in unloaded. If `needsPatchCapture`
   is true, open [Instrument Setup](Plugins.md#configure-a-sound) on the Mac
   to capture and save the patch before assigning it, making it a default
   or adding it to a palette. `--patch` only sets a label.
   `--from ID` copies an existing instrument, including its captured state.
   Use `--from-revision N` to verify the source version. Omitting a source
   creates a built-in instrument. `--fallback` defaults to piano.
3. Inspect `instruments --instrument ID` for the source, fallback, techniques
   and mappings. Add `--full` to include generic mappings. Use
   `instrument-save --update ID --instrument-revision N`
   to publish new settings. Pass `--rules` an ordered array of `sound.map`,
   `sound.template` or `sound.technique.*` operations without `track`.
   `--clear '["family","collection","partName","clef","patch"]'` clears the
   listed fields. `sound-save` publishes an existing score assignment instead.
4. Add a part with `{"op":"track.add","id":"solo","instrument":"Glass Tide"}`.
   An explicit `name` or `clef` overrides the instrument's suggestions. Use
   `instrument.apply` for an existing part. Its name, clef, notes, controllers,
   effects and mix stay intact. Inspect preview warnings for techniques absent
   from the replacement. Supply `instrumentRevision` to reject stale assignments.

`overview FILE` includes `soundID`, `soundRevision`, `fallback` and
`sourceStatus` for each part. A source can be `builtin`, `available` or
`missing`. A registered plug-in may still need its patch or samples. If a
plug-in is unavailable, the score keeps its saved state. Use `render --builtin`
for a plug-in-free preview. `analyze --playback` also shows the assigned and
current library revisions.

### Revise a palette

Use `palettes --search TEXT` to find a palette by name, part, selected hit,
instrument, source or collection. `palettes --palette NAME_OR_ID` returns
ordered rows in `palette.parts`.
Each row has an independent `id`, a part `name`, an `instrument` ID, a `clef`
and an assignment summary. New rows use the current instrument at score
creation. `palette-capture FILE --revision N --name NAME` preserves local
edits and older assignments as snapshots. These rows have `snapshot: true`.

Revise with `palette-save --update ID --palette-revision N`. Pass only
`--name` to rename. When supplying `--parts`, give the complete list in the
desired order. Keep a snapshot by passing its row ID alone. A new `instrument`
explicitly replaces that assignment. Omitted rows are removed. For example,
`[{"id":"row-b"},{"id":"row-a","name":"Solo"},{"instrument":"Glass Tide"}]`
moves the second part first, renames the first and adds a new part. Each new
row can specify `instrumentRevision` to check the library at save time.

Use `palette-remove --palette ID --palette-revision N` to delete a palette.
`instrument-remove --instrument ID --instrument-revision N` rejects deletion
while any palette has a live reference. Existing scores retain their copies.

### Named percussion staves

A palette row creates one staff and one mix. Set `hits` to choose the
sounds on that staff. One hit has a centered line. Two to seventeen hits
share five lines. Add `"split":true` to create independent one-line parts
in hit order, including larger selections. Split names each staff after its
hit. For custom names, supply individual rows. Omit `hits` for a whole kit
with [ordinary key and selector entry](#choose-percussion).

`instruments --search snare` finds kits with `matchedHits`. Inspect
`instruments --instrument builtin-drums` or a saved instrument ID for
`drumHits`. Each entry has an ID, name, source key (`pitch`), built-in drum
key (`fallback`), written `position` and notehead (`head`). Use a hit ID
or exact name. A saved BBCSO Core kit supplies the verified **Hits** bank.
Its Bass Drum key 48 approximates Acoustic Bass Drum (35) in a built-in
preview. The separate built-in Bass Drum is key 36. Switching instruments
matches the ID `bass-drum`, independent of the preview key.

This zsh example writes a drum and cymbal together on a shared staff, then
plays Triangle on its own line. It uses a temporary library and score.

```zsh
(
  set -eu
  canto="$PWD/.build/debug/canto"
  cd "$(mktemp -d)"
  export CANTOVELLUM_SOUND_LIBRARY="$PWD/library.json"
  "$canto" palette-save --name Battery --parts '[
    {"instrument":"builtin-drums","name":"Drums","hits":["snare","crash"]},
    {"instrument":"builtin-drums","hits":["triangle"]}]'
  "$canto" new cue.canto --palette Battery --palette-revision 1 > score.json
  jq '[
    {op:"notes.add",track:.tracks[0].id,notes:[
      {start:0,hit:"snare"},{start:0,hit:"crash"}]},
    {op:"note.add",track:.tracks[1].id,start:480}
  ]' score.json > hits.json
  "$canto" edit cue.canto --revision 1 --input hits.json --dry-run
  "$canto" edit cue.canto --revision 1 --input hits.json
  "$canto" analyze cue.canto --playback
)
```

For MCP, pass those same `parts` to `canto_palette_save`, then use
`canto_new` with `palette`. Send the `operations` array to `canto_edit`.
`track.add` and `track.set` also accept `hits`. To create multiple tracks
in an open score, include one `track.add` per staff in the same batch.

| Palette change | Row object in the replacement `parts` array |
| --- | --- |
| Split all selected hits | `{"id":"drums","split":true}` |
| Move Crash to a new staff | `{"id":"drums","hits":["snare"]}` and `{"copy":"drums","name":"Crash","hits":["crash"]}` |
| Rejoin two rows | `{"combine":["drums","crash-row"],"name":"Battery"}` |
| Swap two written positions | `{"id":"drums","hits":[{"id":"snare","position":5},{"id":"crash","position":1}]}` |
| Restore whole kit | `{"id":"drums","hits":null}` |

Use row IDs from `palettes --palette NAME`. Include each retained row
in the desired order. `copy` reads the original snapshot. Split and combine
retain the first row ID. Combine accepts rows with the same kit and saved
assignment. Changing positions affects notation only. Positive steps go up
from the middle line (0). Positions range from −8 to +8. Heads are `normal`,
`cross`, `diamond` or `triangle`. A single hit retains its shared `position`
for later joins. Its `displayPosition` is 0 on the single line. Existing
scores keep their layouts after a palette edit.

Change a note by ID with `note.set` and `hit`. Set the same `start` for
different simultaneous hits. Each note accepts a hit or a mapped source
key in `pitch`. Omit both to use the only hit on a one-line staff. Named
hits reject selector overrides, unmapped keys and duplicate attacks on
the same hit at one tick. `instrument.apply` remaps existing notes by hit
ID. An incompatible assignment fails before saving. `overview` reports
ordered hit IDs and `staffLines`. Compact reads and playback events include
`hit`, `hitName` and `fallback`.

For another [captured kit](Plugins.md#untuned-percussion), use `instrument-save`
with `--update ID --instrument-revision N` and `--drum-hits JSON` to replace
the catalog. `sound-save` accepts the same option. The MCP field is `drumHits`.

```json
[{"id":"steel-bell","name":"Steel Bell","pitch":72,"fallback":56,"head":"diamond"}]
```

Give each hit a distinct ID, name and playable source key. An omitted ID
defaults to the normalized name. Keep that ID when changing its name or key.
Choose a drum fallback between 35 and 81. Existing scores and captured
snapshots keep the old keys. Linked palettes follow the new keys by ID.
`--clear '["drumHits"]'` removes an unreferenced custom map.

When editing an inspected catalog, keep the IDs and omit the derived `note`
field. For palette layouts, send only the ID and written attributes.

```zsh
canto instruments --instrument "$kit" |
  jq '.instrument.drumHits | map(del(.note))'
canto palettes --palette Battery |
  jq '.palette.parts[0].hits | map({id,position,head})'
```

### MCP equivalents

Use the same objects with camelCase argument names and native arrays. An
example `canto_palette_save` call uses these arguments.

```json
{
  "name": "Chamber",
  "parts": [
    {"name": "Flute I", "instrument": "builtin-73"},
    {"name": "Flute II", "instrument": "builtin-73"}
  ]
}
```

Use `canto_new` with `{"file":"cue.canto","palette":"Chamber","paletteRevision":1}`.
The result includes new track IDs for `canto_edit`. Discover the full rules
schema through `canto_schema` with `{"command":"instrument-save"}`. For a
private test library, start `canto mcp --root DIRECTORY --isolated-sounds`.

## Sounds and written marks

The part name is independent of its playback assignment (`sound`).
`program` selects the built-in fallback for configured instruments and
remains the written instrument for older program-based parts. The app, CLI
and MCP share one sound library by default.
This example sets `CANTOVELLUM_SOUND_LIBRARY` to a temporary file in a subshell.

```zsh
(
  set -eu
  canto="$PWD/.build/debug/canto"
  cd "$(mktemp -d)"
  export CANTOVELLUM_SOUND_LIBRARY="$PWD/library.json"
  "$canto" new dawn.canto --blank --meter 6/8
  "$canto" edit dawn.canto --revision 1 <<'JSON'
[
  {"op":"track.add","id":"fl","name":"Bob","program":"Flute"},
  {"op":"sound.map","track":"fl","written":"staccato","technique":"Short","gate":0.35},
  {"op":"note.add","track":"fl","id":"n","pitch":"D5","start":"1:2:0","duration":120,"marks":["staccato","accent"]}
]
JSON
  "$canto" sound-save dawn.canto --track fl --revision 2 \
    --name "Airy flute" --default > saved.json
  jq '[.apply]' saved.json | "$canto" edit dawn.canto --revision 2
  "$canto" analyze dawn.canto --playback
  "$canto" sounds --program Flute
  "$canto" new next.canto --blank
  "$canto" edit next.canto --revision 1 --json '[{"op":"track.add","program":"Flute"}]'
)
```

New parts inherit the program default. Supply `"sound":"builtin"` to opt out.
Use `sounds --sound ID` for saved articulations and mappings. A unique name also
works. Use the ID to disambiguate. Setting `--patch` labels a preset with its
edition and patch. Configure the actual Audio Unit in the app or supply its
state first.
Use `{"op":"track.set","id":"fl","clearPatch":true}` to remove the label
while keeping mappings and Audio Unit state. Omit `patch` when clearing it.

`sound-save FILE --revision N --track ID --name NAME` copies the instrument,
patch, articulation catalog and mappings into a new library entry. The score
stays unchanged.
Use `--update SOUND_ID --sound-revision VERSION` to publish a new version.
Optionally supply a new name with `--name`. Add `--project-id` to guard against
score replacement. The response contains a ready-to-apply `apply` operation
or `capture` instructions when an instrument still needs patch state.
Review `apply`, then use `edit` to adopt the sound. The score retains that version
even after library updates or removal. Mix, inserts and automation stay local.

`sound-default --sound ID` changes future parts. Reset with
`sound-default --program Flute --sound builtin`. Use
`sound-remove --sound ID --sound-revision VERSION` to delete a library entry.

### Choose percussion

For independent parts or a shared staff with named hits, see
[Named percussion staves](#named-percussion-staves). For a whole kit,
use `"sound":"builtin-drums"` on `track.add` for the General MIDI kit.
Program 117 groups this kit, Melodic Tom and BBCSO Untuned Percussion.
Use `canto sounds --program 117` to list available sounds and
`canto sounds --sound builtin-drums` for the `drumHits` list.

For BBCSO Core Untuned Percussion, inspect the saved sound ID with
`canto sounds --sound ID`. The `drumHits` list describes **Hits**. Other
selectors have their own `playablePitches`. Choose a selector with
`playbackTechnique` and a pitch from its list. Analysis checks the active
percussion key set when available and otherwise uses the instrument’s
suggested range. See [percussion playback](AUDIO.md#percussion).

### Find a written mark

Use `canto schema markings` or call `canto_schema` with
`{"command":"markings"}`. Each entry includes a display `title`, a `group`
and the `written` ID accepted by `sound.map`, `sound.map.reset` and note
edits. Use one `articulation` or a list of unique `marks`. Clear a note
with `"marks":[]` or `"articulation":"normal"`.

```zsh
canto schema markings | jq -r '.markings[] | [.group, .title, .written] | @tsv'
```

```json
[
  {"op":"note.add","track":"vn","pitch":"G4","start":0,"marks":["conSordino","spiccato"]},
  {"op":"note.add","track":"vn","pitch":"A4","start":480,"articulation":"trillMinorSecond"}
]
```

The first note keeps both marks. If the patch has a rule for
`mutedSpiccato`, the attack uses that one rule. The second note requests
a semitone trill. Use `trillMajorSecond` for a whole tone or `trill` for
an unspecified trill. Check `analyze FILE --playback` for the resolved
rule and any [fallback](AUDIO.md#written-marks-and-playback).

### Choose a patch articulation

Written marks belong to the score. The available playback techniques belong to
the sound. Inspect `.sound.techniques` with `sounds --sound ID`, or inspect the
part's current copy with `analyze FILE --track ID --playback`. Both list IDs,
names, triggers, linked `written` marks and whether the current configuration
allows a note override (`playable`). An optional `suggestedMark` is a
name-based suggestion. Check `written` for actual links. Neither response
contains preset data.

```zsh
canto analyze cue.canto --track hn --playback |
  jq '.tracks[0].sound.techniques[] | select(.playable) |
    {id, name, suggestedMark, written}'
```

Use a returned ID in `note.add`, `notes.add` or `note.set` for a single attack,
or in `sound.map` for every occurrence of a written mark on that part.
For example, given a technique with ID `flutter`, these are two separate edits.

```json
[
  {"op":"note.set","track":"hn","id":"n1","playbackTechnique":"flutter"},
  {"op":"sound.map","track":"hn","written":"flutterTongue","techniqueId":"flutter"}
]
```

An override preserves notation and velocity offsets. It uses the full note
length and replaces the written switch and repetition. Set `playbackTechnique`
to `null` to follow the score again.

- **Ties** use the first note. Assigning an override to a continuation fails
  with `tie_continuation` and `controllingNoteID`. On older scores this warning
  identifies an ignored override. Clear it with `null` or untie to activate it.
- **Chords** share a channel. If an edit would request incompatible switches,
  send one `note.set` per affected attack in the same batch, using one playable
  ID. The error lists the affected `noteIDs`.
- **Sound changes** preserve the requested ID. When unavailable, playback
  follows the written marks. Preview, edit, validation and analysis report
  `unavailable_technique`. Restoring the same ID reactivates the override.
  A matching name alone does not select a replacement.

Verify playback with `analyze FILE --track ID --playback`. Events in
`.tracks[0].playback` include `requestedTechnique` and, when known,
`requestedTechniqueName`. A resolved override also includes
`playbackTechnique` and `playbackTechniqueName`. Otherwise, `mappings` shows
the written rules used for playback.

### Configure an Audio Unit

Recognized BBC Symphony Orchestra presets supply techniques from the saved
patch. For other instruments, start with the sound's existing mappings or add
techniques using `sound.technique.set`. Each entry takes a stable ID, a unique
name and a complete trigger. Assign a compatible `normal` switch before using
other switches on notes. Editing an entry updates its linked mappings.
Use `sound-save` to reuse the changes.

Before removing a technique or resetting the catalog, preview the edit with
`--dry-run`. If the technique is in use, the error lists direct note
overrides in `count`, `noteIDs` and `notes` with bar and beat. The `written`
list includes explicit and automatic links, even if no note has an override.
Clear or reassign those uses in the same transaction, in either order.

| Intent | Operation |
| --- | --- |
| Follow the written marks on a note | `note.set` with `"playbackTechnique":null` |
| Use generic playback for a written mark | `sound.map` with `"techniqueId":null` |
| Restore a pinned rule with its original match and trigger | `sound.map.reset` with `track` and `written` |
| Restore all rules from the pinned version | `sound.map.reset` with `track` only |
| Restore the catalog and linked triggers, retaining independent rules | `sound.technique.reset` |

On a recognized BBC Symphony Orchestra patch, `sound.technique.reset`
restores the detected patch catalog and its triggers. In this batch,
`sound.map.reset` then restores the pinned written rules, including each
rule's match and trigger. If the Audio Unit state changed, restored MIDI
triggers are marked `unverified`. Neither operation reads the library.

```json
[
  {"op":"sound.technique.reset","track":"hn"},
  {"op":"sound.map.reset","track":"hn"}
]
```

To restore a customized library catalog along with its rules and patch state,
reapply the saved sound. Use the pinned `id` and `revision` from
`.tracks[0].sound` in `canto analyze cue.canto --track hn --playback` as
`sound` and `soundRevision`. The revision guard rejects a newer library
version. It cannot retrieve a previous version.

```json
[
  {"op":"sound.apply","track":"hn","sound":"saved-sound-id","soundRevision":1}
]
```

The optional flute templates work with `sound.template` and `sound.map`.
Attaching an Audio Unit after the template keeps the rows.
Replacing the component retains its mapping labels as a local copy and marks
the outgoing switch assignments as unverified. Recheck the loaded patch.
The flute templates suggest techniques. Until triggers are configured, the
player uses built-in timing and sends no switch for unverified techniques.
Set `normal` and other switches in one batch. Validation runs on the final map,
so a batch can migrate all switches from keys to controllers. Each trigger
has a `kind` of `none`, `unverified`, `keyswitch` or `controller`. Keyswitches take
a MIDI note `number` from 0 to 127 and optional velocity `value` from 1 to 127.
A duplicate key error includes `ownerID`, `ownerName` and, when available,
`firstFreeKeyswitch`. Verify the suggested key against the loaded patch.
Controller triggers require
both a CC number and a value. Use the same trigger kind and CC number for
normal and marked techniques. `leadTicks` ranges from 0 to 480. Setting a MIDI
trigger resets the gate multiplier to 1 and disables repeated tremolo unless
overridden. Changing a mapping's `technique` name manually on an Audio Unit
invalidates its previous trigger.
Inspect results with `analyze FILE --track ID --playback`. It reports effective
timing, switches and warnings without loading plug-ins.

`analyze FILE --track ID --playback` returns `.tracks[0].sound.mappings` even
for an empty part. It includes common marks, assigned and automatic rules,
and any other marks used in the passage. Each row compares `configured`
against `effective` playback and reports whether it was `substituted`.
`automatic` identifies a switch inferred from the saved BBCSO patch.
The sound's `scope` is `builtin`,
`local` or `pinned`. A pinned sound includes its ID and revision. The optional
`localMarks` and `localPatch` identify edits to that copy. Check `libraryStatus`
for `current`, `modified`, `differentVersion`, `missing` or `unavailable`.
`changedMappings` lists differences from the available library version.
`techniquesChanged` compares catalogs. `hasCustomTechniques` indicates that the
sound has an explicitly saved catalog. `canRevertTechniques` reports whether
the catalog can be reset.

Preview and edit reject new playback conflicts in the final transaction.
Older scores remain readable and can be repaired incrementally. `validate`
checks the whole score. Analysis and rendering check the selected range,
including attacks restarted at its beginning. A conflict in bar 2 alone
does not block rendering bar 1.

The `playback_conflict` diagnostic gives the track, affected `noteIDs`,
`tick`, `bar` and `beat`. Controller conflicts include the CC number in
`controller`. Validation and rendering return the conflict in `.error`.
Analysis reports it in `.warnings` and sets `playbackBlocked` on the part.
Blocked events omit `trigger` and set `blocked`.

## Editing a shared score

For human and agent collaboration, pass both `--project-id` and `--revision`
from the same read. A file can be replaced by another project at the same
revision. The optional ID check detects this case. Project creation, reads,
previews and saved edits return top-level `id` and `revision` fields.

1. Check `canto active` for pending edits to the open project. Run
   `canto overview FILE` for the ID, revision and project index. Use `read`
   to inspect the relevant music.
2. Run `canto schema operations` for a summary or `canto schema note.add` for
   the fields, timing and an example. Supply operations as a JSON array via
   stdin, `--input PATH` or `--json ARRAY`.
3. Preview with `edit FILE --project-id ID --revision N --dry-run`. The response
   keeps the current revision, counts all changes to notes and tracks and
   samples up to 16 of each. Operation results and generated IDs are also
   sampled up to 16. Use `--full` for the entire proposed score and complete
   results. Supply explicit IDs when they need to survive a second run.
4. Run `analyze FILE --project-id ID --revision N --input edits.json` to
   check the proposal without saving. Add `--playback` for the performed notes.
   Filters apply after the edits, so `--track` and `--bars` can target a newly
   created part or section. Inspect `warnings` for the selection and
   `editWarnings` for additional issues from the whole batch.
5. Omit `--dry-run` to save with the same project ID and revision. The
   store checks the revision under a lock and replaces the file atomically. On
   conflict, reread, reconcile and resubmit. The CLI only sees saved changes. A
   committed edit returns all operation results. Add `--full` to include the
   saved score.

### Keep work visible in the editor

At the start of multi-step work and between drafts, send a short update.

```zsh
canto progress FILE --project-id ID --revision N --message "Voicing bars 9–16"
```

Check the top-level `delivered` field on each progress update and preview.
Both CLI and MCP return `delivered: true` for a preview only when the
matching editor acknowledges the draft itself. A successful preview can
return `ok: true` and `delivered: false` when the editor is offline, busy
or displaying another project. The preview and any generated audio remain
usable.

If delivery fails, recheck
`canto active`, the file path, project ID and revision. A sandbox can allow
file reads while blocking access to the running app. MCP also requires
the file to be directly inside its root. Report any persistent delivery
failure to the composer. Clear the message with `--done`. In MCP, use
`canto_progress` with a one-line `message` of up to 160 characters or
`done: true`.

Preview each sketch or section on the open file as it takes shape.
The **Agent draft** strip shows proposed notes. A temporary copy cannot
update that window. Local edits, reloads and inactivity clear the draft.

The composer can audition a new sketch in **Sketchbook** after it is saved.
When adding independent sketches, save each verified sketch before starting
the next. Refresh `canto active` after each save and use the new revision.
Reconcile unsaved changes or an open plug-in editor before saving again.
For preview-only work or a requested single save, preview the accumulated
changes as each sketch is ready.

### Read the results

Preview responses include `.delivered` for `edit --dry-run` (including
`--full`) and for `analyze`, `structure`, `harmony`, `diagnose`, `listen`,
`compare` and `render` with proposed operations or a supported arrangement.
For audio previews it records acceptance of the initial draft, independent
of subsequent render progress. Saves and ordinary reads omit the field.

| Command | JSON path |
| --- | --- |
| `read`, `read --compact`, `edit --full` | `.score.tracks[].notes[]` |
| `edit --dry-run --full` | `.preview.tracks[].notes[]` |
| `edit --dry-run` | `.preview.notes[].note` for sampled changes |
| `analyze --revision N --input edits.json` | `.preview`, `.resultCount`, `.results[]`, `.warnings[]`, `.editWarnings[]` |
| `analyze --playback` | `.tracks[].sound`, `.tracks[].playback[]`, `.warnings[]` |

Each returned written note includes a normalized `marks` array in addition
to the stored `articulation` and any `additionalMarks`. An empty array means
ordinary articulation. Playback marks may include directions and slurs.

Successful commands write one JSON object to stdout with `ok: true`. Edit
results follow operation order and include assigned IDs. Failures write JSON to
stderr with `ok: false`, `error.code` and `error.message`. Exit codes are 0 for
success, 2 for invalid input (including `playback_conflict` and
`tie_continuation`), 3 for revision or file conflicts and 1 for other errors. Failed
batches leave the project unchanged. On an ID mismatch, `error.code` is
`conflict` and the error includes `expectedProjectId`, `actualProjectId` and the
two revision numbers. Note errors identify zero-based paths such as
`operations[2].notes[1].duration`. If a note would cross the project boundary,
`error.maxDuration` gives the remaining ticks. For an invalid operation,
`error.operationIndex` locates the failed entry and `error.schema` is the
topic to pass to `canto schema` or `canto_schema`. An unknown field also
returns `error.allowedFields`.

## Composing together

Start with a brief, a piano sketch and a direction at a point in the film.
All three can exist before the first track. On a new 16-bar project at 60 BPM,
use this batch to land the final A at 00:47, with E and G leading into it.

```zsh
canto new return.canto --blank --bars 16 --tempo 60
canto edit return.canto --revision 1 <<'JSON'
[
  {"op":"score.set","brief":"Delay the bass until Mara looks up."},
  {"op":"motif.define","id":"mara","name":"Mara",
   "text":"The A should feel like home."},
  {"op":"spot.add","id":"look","name":"Recognition","seconds":47,
   "text":"Start swell here.","motif":"mara"},
  {"op":"motif.note.add","motif":"mara","id":"e",
   "pitch":"E4","start":0,"duration":240},
  {"op":"motif.note.add","motif":"mara","id":"g",
   "pitch":"G4","start":240,"duration":240},
  {"op":"motif.note.add","motif":"mara","id":"a",
   "pitch":"A4","start":480,"duration":960},
  {"op":"track.add","id":"vla","program":"Viola"},
  {"op":"motif.place","id":"mara","track":"vla","spot":"look","alignNote":"a"}
]
JSON
canto read return.canto --spot look --compact
canto render return.canto mara.wav --motif mara
```

To try a two-note answer in the same project, select the original sketch
IDs and override individual notes. The operation preserves the sketch's
full span, transforms the selected notes, then applies the overrides before
spot alignment. An override's `start` is relative to the transformed sketch.
Each `passageIDs` entry names one repeat for subsequent operations.

```zsh
canto analyze return.canto --revision 2 --track vla --bars 13-14 --input - <<'JSON'
[
  {"op":"motif.place","id":"mara","track":"vla","start":"13:2:0",
   "noteIDs":["g","a"],"transpose":-5,"count":2,"interval":1920,
   "overrides":[{"id":"a","velocity":"mp","marks":["tenuto"]}],
   "passageIDs":["answer","echo"]},
  {"op":"notes.set","track":"vla","passage":"echo","velocityDelta":-8},
  {"op":"cc.curve","track":"vla","number":11,"step":120,
   "points":[{"tick":"13:1:0","value":56},{"tick":"13:3:0","value":90,"step":240},
             {"tick":"15:1:0","value":44}]}
]
JSON
```

Use `read --motif ID`, `--spot ID` or `--passage ID` to inspect a single item,
its links and the linked score notes. The brief and track details remain
available even when no notes are linked. Add `--bars 11-13` for surrounding
music in those bars. For MCP, the same read uses
`{"file":"return.canto","spot":"look","compact":true,"bars":"11-13"}`.

**Copy Reference** in the app includes a JSON line. Pass it directly to
`canto_read` to verify the project ID and revision and read the selection
without preset bytes. On a stale revision, omit `revision` for a fresh
read and compare the selection before editing. Keep `projectId` to detect
file replacement.
Use `--field brief` for the brief, `--tick N` for the bar at the playhead or
`--note-ids '["a"]'` with `--motif mara` or a track ID. The response repeats
the selected `noteIDs` alongside the surrounding sketch or bars.

In the shell, pipe either the entire **Copy Reference** text or its JSON
line to `canto read --reference -` from the score directory. Alternatively
use `canto read /path/to/cue.canto --reference -`. The file name must
match, and the identity and revision checks still apply.

Add `--exact` (`exact: true`) to isolate the selected notes, a passage
and its notes, one sketch, one spot, or a bar range. Exact reads include
`pitchName` and `position` on notes. They omit unrelated composition
material, the brief, mixer settings, presets and effects. Exact bar reads
include controllers and `openingControls` unless you specify `noteIDs`.

- **Brief** lives in `score.brief`. Set it with `score.set`. Clear the brief or
  a sketch or spot's `text` with JSON `null`.
- **Sketches** live in `score.motifs`. Starts are relative to the sketch.
  Each note has an ID local to that sketch and a piano `staff`. On creation,
  notes below C4 default to `bass` and the rest to `treble`. Override either
  with `staff`. Stored `bassNoteIDs` lists the lower staff, so an empty list
  puts every note on treble. Set `length` in ticks to include trailing rests.
  With `length` omitted or cleared, `durationTicks` follows the last note end.
- **Spots** live in `score.spots`. Use `tick` and optional `endTick` for musical
  time, or `seconds` and optional `endSeconds` for fixed elapsed time. Changing
  tempo preserves the chosen anchor. Clear the matching end with `null` to
  return to a single point. Reads report `anchor` (`music` or `time`), `tick`,
  `position`, `elapsedSeconds` and the corresponding range end fields.
  Fixed spots beyond the project carry `outsideScore: true`. A spot's
  `motifID` records the intended sketch. Several spots may share a time.
- **Passages** in `score.passages` identify actual uses by `trackID` and
  `noteIDs`. Each references a `motifID`, a `spotID` or both. Placement returns
  `ids` for the new notes and `passageIDs` for the links. Editing a sketch or
  moving a spot leaves the copied music intact. Use `note.set` for a copy
  and `motif.note.set` for the sketch. To link a variation, use `passage.add`
  with existing score note IDs. Removing notes prunes empty passages.

Compact previews show `briefChange` and changed groups in `motifChanges`,
`spotChanges` and `passageChanges`. Each group includes `count` and up to 16
entries in `sample` with before and after values where applicable. Sketch
edits include nested `noteChanges`. Use `--dry-run --full` for complete text
and all notes.

### Delete a sketch

Run `canto overview FILE` to find the sketch ID in `motifs` and the current
`revision`. The following command previews deleting Mara from the example
above. Omit `--dry-run` to save. For a shared project, also pass
`--project-id` with the project ID from the overview.

```zsh
canto sketch-delete return.canto --id mara --revision 2 --dry-run
```

For MCP, call `canto_sketch_delete` with
`{"file":"return.canto","id":"mara","revision":2,"dryRun":true}`.
Omit `dryRun` to save. Both interfaces preserve the score notes and
spotting directions. They remove links to the sketch and keep any
passage that still links to a spot.

To delete several sketches in one revision, include one
`{"op":"motif.remove","id":"mara"}` per sketch in `canto edit` or `canto_edit`.

### Set sketch directions

Use `intent` on `motif.define` or `motif.set` to tell the agent where and
how to use a sketch. Changing these directions leaves the notes and
playback unchanged.

Preview a direction for Mara in the example above. Keep the theme out
of bars 1–4, then let it recur in the background. Bring it forward when
Mara looks up at 00:47.

```zsh
canto edit return.canto --revision 2 --dry-run <<'JSON'
[
  {"op":"motif.set","id":"mara","intent":{
    "scope":"global",
    "defaults":{"prominence":"subtle","fidelity":"recognizable","recurrence":"occasional"},
    "locations":[
      {"startBar":1,"endBar":4,"withhold":true},
      {"startBar":11,"endBar":12,"values":{"fidelity":"faithful"}},
      {"spotID":"look","values":{"prominence":"featured","recurrence":"once"}}
    ]}}
]
JSON
```

At the `look` spot in bar 12, the agent should feature one faithful
statement of Mara’s theme. Each field comes from the spot first, then
the score bars, then the defaults. `once` means one statement within
the applicable scope.

Use `global` for the whole score or `local` for listed locations only.
If the local list is empty, ask where to use the sketch before placing
it. See [sketch directions](API.md#sketch-directions) for the choices.

Omit `intent` to keep the current direction. An object replaces the entire
direction, including its locations. Set `intent` to `null` to clear it.

After saving, `canto overview return.canto` and
`canto read return.canto --motif mara` show the saved `intent` and
plain-language `guidance` on the sketch. Reads by spot, passage or bars
also return `sketchGuidance` for applicable sketches, including local
restrictions on linked sketches.

## Timing and selection

Positions accept integer ticks or `"bar:beat:tick"`. The origin is `"1:1:0"`.
Beats follow the meter denominator. A quarter lasts 480 ticks and a beat in 6/8
lasts 240. Duration, step and repeat interval are integer ticks. An omitted note
duration is always 480 ticks. For a note starting on the final beat in 7/8, set
`duration` to 240 or less. Loop ends are exclusive. A complete four-bar loop
ends at `"5:1:0"`. Tempo uses quarter notes per minute. Key is signed fifths.
Use `--key -1 --mode minor` for D minor or `--key -1 --mode major` for F major.
The same fields work in `score.set`.

For a 70-bar cue in 4/4 at 80 BPM, play the first 90 seconds once and repeat
the following two minutes with this edit.

```json
[{"op":"loop.set","start":"31:1:0","end":"71:1:0","enabled":true,"intro":true}]
```

`read` exposes `score.loopIntro`. Check `loop.intro` in `analyze` or the edit
preview. When `intro` is false, playback from before the cycle jumps to its
start. A cycle render always excludes the intro.

`read` and `analyze` accept `--track ID` and `--bars A` or `--bars A-B`
inclusive. Notes overlapping the window retain absolute timing. Bar reads sort
notes by start, pitch and ID, and controllers by tick and controller number.
Track reads without a bar range preserve the saved event order. Sketch notes
are always sorted by start, pitch and ID in responses. Bar filters include
controller points and markers within the selected bars.

A bar-filtered read adds `openingControls` alongside `score`. For each selected
track and CC number it gives the last event strictly before the start. For
example, `.openingControls.lead["11"]` can contain `{"tick":3720,"value":116}`.
A point at the first tick is in `score` and supersedes this value. An empty map
indicates no earlier points. A marker at the project end is included with the
last bar. Bar reads include overlapping spots and passages linked to the
visible notes or spots. Passage note IDs can extend beyond the window.
Sketch definitions remain available.

Analysis reports sounding ranges, peak voices, duplicate pitch overlaps and
heuristic warnings for common orchestral programs. Winds and brass assume one
player per track. A `multiple_voices` warning reports the first collision’s
absolute `tick`, one-based `bar` and all active `noteIDs` at that tick.
`peakVoices` reports the maximum across the selection, which can occur later.
Dry runs and saves also report `range` issues. A verified patch reports
`source: "patch"` and `playablePitches` for the active technique. Otherwise
the instrument's `suggestedRange` applies when available. Large edit batches
can return a `range_summary` per track. Use `analyze` for all affected notes
in a selection. These warnings do not block saving.

## Batch reference

Run `canto schema` for the same compact catalog as MCP `tools/list`. Both
list every allowed operation name. Use `canto schema operations` for
descriptions, `canto schema note.add` for one example and schema, or
`canto schema edit` for every operation's fields and bounds. Use
`canto schema full` to expand every tool. The full edit schema is at
`.tools[0].inputSchema.properties.operations.items.oneOf`. Unknown fields are
rejected. [The canon](../Examples/canon.json) demonstrates an ordered batch.

**Selection edits** require `track` and exactly one of `noteIDs`, `passage`
or `bars`. Bar edits affect notes starting in the inclusive bar range.
A note held over from a previous bar stays unchanged. An empty selection,
missing or repeated ID, invalid pitch or out-of-bounds shift rejects the batch.

```json
[
  {"op":"motif.capture","track":"fl","bars":"1-2","id":"opening","name":"Opening"},
  {"op":"notes.set","track":"fl","bars":"1-2","velocity":"mp","transpose":2},
  {"op":"loop.selection","track":"fl","bars":"1-2"}
]
```

| Operation | Behavior |
| --- | --- |
| `score.set` | Patch title, brief, tempo, bars, numerator, denominator, key and mode. Meter changes preserve absolute note ticks. A loop ending at project end follows the new length. |
| `loop.set` | Patch start, end, enabled or intro. Both switches default to false. |
| `loop.selection` | Enable the cycle from the first selected attack to the last selected note end. |
| `track.add`, `track.set`, `track.remove`, `track.move` | Use track ID. The move index is zero-based. Add by `instrument` ID or name to use its suggested part name and clef. `program` alone selects its default sound. |
| `track.duplicate` | Copy `source` immediately after the original, with its sound, mix, music and controls. Optionally set the new `id` and `name`. |
| `aux.add`, `aux.set`, `aux.remove`, `aux.move` | Use a stable aux ID. Supply a name when adding. Moving changes the zero-based display index. Removing also clears the sends. |
| `send.set` | Set a post-fader send by `track` and `aux` ID. Linear `level` runs from 0 (off) to 1 (unity). |
| `effect.add` | Choose `track` or `aux`. Supply an effect from `canto plugins` in `plugin` and an optional zero-based `index`. The default appends. |
| `effect.set`, `effect.move`, `effect.remove` | Select one channel and `index`. Set `bypass`, move `to` another zero-based index, or remove the insert. Remaining presets stay intact. |
| `instrument.apply` | Set `track` and `instrument` by ID or unique name. Optional `instrumentRevision` guards against a changed version. Keeps the written part, mix and music. |
| `sound.apply` | Set `track` and `sound` by ID, unique name, `builtin` or `default`. Optional `soundRevision` guards against a changed library version. |
| `sound.template` | Replace one part’s mappings using `builtIn`, `bbcsoCoreFlute` or `berkleeFlute`. |
| `sound.map` | Map a `written` mark to a `techniqueId` or supply `technique` and `trigger` manually. Adjust `match`, `gate`, `velocity` offset or `repeatTremolo`. |
| `sound.map.reset` | Restore one pinned rule by `written`, or omit `written` for all rules on the track. |
| `sound.technique.set` | Create or edit a technique on a `track` by `id`. Supply `name` and `trigger`. |
| `sound.technique.remove` | Remove a technique by `track` and `id`. Reassign or clear its uses in the same transaction. |
| `sound.technique.reset` | Restore the selected track's catalog and linked triggers. |
| `note.add`, `notes.add` | Supply a track ID and notes with pitch and start. A single note uses fields directly. Bulk insertion uses a notes array. Default duration is 480 and velocity is 88. |
| `note.set`, `note.remove` | Supply track and note ID. Patches preserve other fields. |
| `notes.set`, `notes.remove` | Patch a selection or remove it. Use `transpose` in semitones, `shift` in ticks, or common fields such as `duration`, `velocity` and `marks`. Choose `velocityDelta` instead of `velocity` to adjust dynamics by a signed amount while preserving their relative levels. All resulting velocities must be in 1–127. |
| `notes.duplicate` | Copy the selection to `target` at `start` with optional `transpose`. Defaults to the original track at the end of the selection. Copies get fresh IDs. |
| `marker.set`, `marker.remove` | Replace or remove markers at a tick. Results include the marker name, or the list of names if several were removed together. |
| `cc.set`, `cc.remove` | Replace or remove a controller number at a tick on one track. |
| `cc.ramp` | Linearly interpolate from and to over the inclusive start and end ticks, replacing existing points on that controller. Defaults to CC11 expression every 120 ticks. If the end equals the project boundary, the final value lands on the preceding tick. The result gives the resolved start and end. |
| `cc.curve` | Supply a track and two or more `points` with `tick` and `value` in strictly increasing tick order. Uses the same interpolation, defaults and boundaries as `cc.ramp`. An optional point `step` overrides the overall step until the next anchor. Omit it on the last point. Results give the input `anchors` count and sampled `points` count. |
| `motif.define`, `motif.set`, `motif.remove` | Define a piano sketch with a name and optional ID, text, length, notes and [agent direction](#set-sketch-directions). Redefining an ID replaces its notes only when supplied. Set patches metadata. Removing a sketch preserves its score notes. |
| `motif.capture` | Save selected notes as a piano sketch and link their source as a passage. Returns `id`, sketch note `ids` and `passageID`. The first attack becomes tick zero. |
| `motif.duplicate` | Copy `source` with fresh note IDs. Keep the text, staff assignments, length and sketch directions. Optionally supply a new `id` and `name`. Existing passage links stay with the original. |
| `motif.note.add`, `motif.note.set`, `motif.note.remove` | Use `motif` and sketch note `id`. Add requires pitch and start. Set preserves the staff unless explicitly changed. |
| `motif.place` | Supply motif ID, track and start or spot. Select a subset with `noteIDs`. Apply retrograde, stretch, invertAround, transpose and velocity, then `overrides` with one entry per selected source `id` to change using `note.set` fields. Use `alignNote` to land a selected note on the spot. Repeat with count and interval. The default interval is the scaled sketch length. Optional `passageIDs` takes one unique ID per repeat. |
| `spot.add`, `spot.set`, `spot.remove` | Supply `tick` or `seconds`. Without a name, the app displays the first line of text. Set patches by ID. Optional `name`, `text`, `motif`, `endTick` or `endSeconds` accept null. Removing a spot clears its local sketch directions and preserves sketches and score notes. |
| `passage.add`, `passage.set`, `passage.remove` | Add with `track`, `noteIDs` and at least one of `motif` or `spot`. Set updates links by ID. Remove detaches the link and leaves notes intact. |

Pitches accept scientific names such as `C4`, `F#5` and `Bb3`, or MIDI numbers
0–127. Velocities accept numbers 1–127 or `ppp pp p mp mf f ff fff`, mapped to
24, 36, 49, 64, 80, 96, 112 and 127.

Use `articulation` for one mark or `marks` for a combination. An empty array
clears the marks. Set `slurStart` and `slurEnd` on phrase endpoints.
`tieToNext` requires an adjacent same-pitch note in the completed transaction.
`direction` accepts `pizzicato`, `arco`, or null to clear the direction there.

## Aux returns and stems

New scores have one Symphonic Hall return with ID `hall`, space `symphonic`
and gain 0.4. New parts send 0.2 to it. Additional returns start at unity
with sends off. Inspect all send levels and return settings with
`canto analyze cue.canto | jq '{tracks, auxes}'`. Full project JSON stores
the send to ID `hall` as `reverb` and other levels in `sends`.

Inspect the ordered `effects` arrays on tracks and auxes in `analyze`.
Each entry includes `hasState` and `bypass`. Use an individual operation
such as `{"op":"effect.set","track":"fl","index":0,"bypass":true}` to
preserve the preset without sending its bytes. Assigning the `effects`
array in `track.set` or `aux.set` replaces the complete chain. Resolve
indices in order after each insertion, move or removal.

This batch changes the default room, adds a return and sets two send levels.

```json
[
  {"op":"aux.set","id":"hall","space":"grand","preDelay":30,"decay":0.95},
  {"op":"send.set","track":"lead","aux":"hall","level":0.3},
  {"op":"aux.add","id":"near","name":"Near","space":"chamber","lowCut":120,"highCut":11000},
  {"op":"send.set","track":"lead","aux":"near","level":0.15}
]
```

Choose `chamber`, `stage`, `symphonic`, `hall` or `grand` for `space`.
Use `"space":null` for effects only, or supply `"impulse":"Room.wav"`
to embed a WAV or AIFF file. MCP accepts only a regular file directly
in the root directory. Custom IRs can have one, two or four channels
and last up to 12 seconds. Switching spaces discards the previous impulse.

Each score supports eight returns. `preDelay` uses milliseconds, `decay` is
a multiplier and `lowCut` and `highCut` use Hz. Return `volume` ranges from
0 to 2. Use `mute`, `solo` and an ordered `effects` array as needed.

```zsh
canto render cue.canto parts.wav --bus dry --loop
canto render cue.canto returns.wav --bus wet --loop
canto render cue.canto flute-hall.wav --track fl --bus aux:hall --loop
```

The default bus is `mix`. Use `dry` for parts with their own inserts, `wet`
for the audible returns, or `aux:ID` for one return regardless of its mute
or solo state. MCP takes the same values in `bus`. The response identifies
the selected bus.

## Choose a bounce format

The output filename selects the [audio format](AUDIO.md#bounce-formats).
M4A defaults to AAC. Use `--codec alac` for Apple Lossless. The codec
option applies only to `.m4a` files. MP3 requires local LAME or FFmpeg
with the LAME encoder.

```zsh
canto render cue.canto master.wav
canto render cue.canto review.m4a
canto render cue.canto archive.m4a --codec alac
canto render cue.canto preview.mp3 --bars 2-3
```

The same choices apply to parts, buses, cycles and sketches. For MCP,
call `canto_render` with
`{"file":"cue.canto","output":"archive.m4a","codec":"alac"}`.
Results include `format` (`wav`, `m4a` or `mp3`) and `codec` (`pcm`,
`aac`, `alac` or `mp3`). Peak and clipping statistics describe the mix
before encoding.

## Audition an excerpt

To bounce a cut, repeat or reordered section, supply
[an arrangement](#try-another-arrangement) and the source revision.

To hear proposed edits, supply the same `--revision`, `--project-id` and
`--input` or `--json` to `render` as to `edit`. In MCP pass `operations`
and the guarded `reference` fields to `canto_render`. Only the audio file
is written. The response includes the same `preview` summary as an edit
dry run, warnings, sampled results and the source revision. A revision
is required whenever you supply operations.

Use `render cue.canto scene.wav --spot look` to hear the spot or its
range with one bar of context on each side. Add `--motif rise` to play
the sketch on piano against the score at the spot, with up to two quarter
notes of context on either side of the music. Use `--builtin` to preview
scores with plug-ins from MCP. These previews leave the saved score intact.

Use `canto render return.canto mara.wav --motif mara` to hear just the
sketch on built-in piano, even in an empty arrangement. It uses the project
tempo and meter and skips saved plug-ins and effects. The full render ends
after the last bar and release. Add `--loop` for the exact sketch duration,
including written rests. In MCP use `canto_render` with
`{"file":"return.canto","output":"mara.wav","motif":"mara"}`.

Use `canto render cue.canto excerpt.wav --bars 2-3` for two complete bars. The
equivalent MCP arguments for `canto_render` are
`{"file":"cue.canto","output":"excerpt.wav","bars":"2-3"}`. Add `--track ID` or
`"track":"ID"` for one part. Bar numbers start at 1. The first tick of bar 2 is
included and the first tick of bar 4 is excluded. The result reports absolute
`start` and `end` ticks.

Choose one of `--bars`, `--spot` or `--loop` for a fixed-length cycle. Pre-roll
repeats the selected region to carry release tails into its start. It does not
play the preceding bars. Sustained notes restart at the boundary. The mix
contains one cycle with no appended tail. The saved loop and revision stay
unchanged.

Convert absolute ticks to seconds with `tick * 60 / (480 * tempo)`. A bar lasts
`numerator * 4 / denominator * 60 / tempo` seconds. Output duration rounds to
the nearest 48 kHz sample.

## Audio Units

`canto plugins` lists registered components. Copy a listed instrument object
into `track.set` under `instrument` or supply an ordered array under `effects`.
Use `null` to clear the instrument and `[]` to clear effects. Retain component
code spaces. A component may include a Base64 state and a bypass flag.

Rendering Audio Units on parts or returns requires `--trust-plugins` in
the shell. Use it only with trusted documents and components.
Use `--builtin` for a General MIDI preview without plug-ins. Convolution
stays active. If a return relies entirely on active inserts, the preview
silences that return to prevent a second dry signal. This leaves the score
unchanged. To temporarily bypass a
single Audio Unit while preserving the patch, use `track.set` with
`"bypass":true`. Full audio output includes two seconds of instrument release
plus the return tail. Loop rendering uses the exact configured region even when
playback looping is disabled. The response reports `duration` in seconds,
`samplePeak` as a linear amplitude, `peakDBFS` in dBFS (null for silence) and
`clippedSamples` as a count across both channels before the ±0.99 output
ceiling. Loop pre-roll is excluded.

## MCP over stdio

Set the client command to the absolute path of the built `canto` executable and
pass arguments `["mcp", "--root", "/absolute/path/to/scores"]`. The directory
must exist. The default is the working directory. Scores, imports and exports
must use plain file names directly inside the root. Projects end in `.canto`.
Hidden files, symbolic links and nested paths are rejected.

**The app, CLI and MCP share saved instruments, defaults and palettes** in
`~/Library/Application Support/Cantovellum/Sounds.json`. A connected client
can read, create, update and remove instruments and palettes, and change
defaults. The editor
accepts [matching instruments and presets](Plugins.md#reviewing-shared-scores)
saved by the client without prompting. An explicit `--shared-sounds` still
selects this default behavior. To use another shared
file, set `CANTOVELLUM_SOUND_LIBRARY` to the same absolute path in each
process's environment.

- Save a flute in the app. List it with `canto instruments --search Flute`
  or call `canto_instruments` with `{"search":"Flute"}`.
- Save an instrument with `canto_instrument_save` or `canto instrument-save`.
  [Instrument Setup](Plugins.md#save-and-compare-versions) refreshes automatically.
  A new default applies to future parts. Open drafts and existing parts
  keep their copies.

**After updating the binary, restart the MCP server.** To keep using an
older root library or isolate a test client, use `--isolated-sounds` as
the only sound mode flag. This uses `<root>/.cantovellum-sounds.json` even
when `CANTOVELLUM_SOUND_LIBRARY` is set. The update neither imports nor
deletes the previous library.

Use `canto_new` with
`{"file":"variation.canto","template":"cue.canto","bars":12,"meter":"6/8"}` to
reuse an ensemble, then `canto_read` with
`{"file":"variation.canto","compact":true}`. Both project names must be plain
`.canto` file names inside the configured directory.

Discover tools with `tools/list`. Call `canto_active` for the open project or
`canto_list` for all project names, each with empty arguments. Both stay
inside the configured directory. Tool names prefix
the command with `canto_` and replace hyphens with underscores.
Call `canto_overview`, then `canto_read` for the selection. Pass the fields
from `reference` to `canto_edit` in place of the example values.

```json
{
  "file": "cue.canto",
  "projectId": "32D1CA7B-AEA5-41DF-925A-197E42D64A16",
  "revision": 2,
  "dryRun": true,
  "operations": [
    {"op": "note.set", "track": "lead", "id": "cadence", "velocity": "mp"}
  ]
}
```

Set `full` to true for a complete preview. To inspect a single operation, call
`canto_schema` with `{"command":"motif.place"}`. The server returns JSON as text
and includes structured content on supported protocol versions. Tool failures
set `isError`. Audio Unit rendering requires the shell. The server does not
expose a trust flag.

## Verification

Run `/bin/zsh scripts/cli-smoke.zsh .build/debug/canto` with `jq` installed. The
checks use a temporary directory and cover rollback, stale writes, filtering,
ensemble templates, compact preset reads, pattern insertion, controller
carry-in, interchange, excerpt rendering and MCP.
