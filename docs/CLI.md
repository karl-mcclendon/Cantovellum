# canto

Run `make build` from the checkout for `.build/debug/canto`, or
`make package` for `dist/canto`. The CLI and local MCP server share
command definitions, validation and document storage with the app.

## First project

Run this zsh block from the repository root after `make build`. It requires
`jq`. Each run prints a new temporary directory and writes all results
there. A failed creation or preview stops the block before any edit.

```zsh
(
  set -eu
  canto="$PWD/.build/debug/canto"
  batch="$PWD/Examples/canon.json"
  scratch=$(mktemp -d)
  echo "$scratch"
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

Use `canto list [DIRECTORY]` to find visible `.canto` files directly in a
directory. The default is the current directory. Symbolic links are excluded.
Use `demo FILE` for an orchestrated example. By default `new FILE` creates
one piano track. Creation, import, export and render require new paths.

MIDI and uncompressed MusicXML use the extensions `.mid`, `.midi`, `.xml`
and `.musicxml`. Keep the original project to retain stable IDs, phrase
templates and Audio Unit settings.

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
order, names, clefs, programs, Audio Unit presets, effects, mix, meter, tempo,
key, mode and bar count. Notes, controller events, markers and saved patterns
start empty. Mute and solo reset. The loop is disabled and spans the new
project. The default title is `Untitled`. Override settings with `--title`,
`--bars`, `--meter`, `--tempo`, `--key` or `--mode`. For a new project or
template, `--meter N/D` accepts numerators 1–32 and power-of-two denominators
1–64. The loop spans the resulting bar count and meter. Choose either
`--template` or `--blank`.

Use `read --compact` to inspect projects with large presets. Each instrument and
effect retains its name, component codes and bypass flag. The read-only
`hasState` flag indicates whether the project stores a preset. Ordinary reads
include the original Base64 state. Compact reads work with track and bar
filters. Edit responses omit preset data unless `--full` is set.

## Sounds and written marks

The part name is independent of the written instrument (`program`) and playback
sound (`sound`). The app, CLI and MCP share one sound library by default.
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
Use `sounds --sound ID` for a saved mapping. A unique name also works. Use the
ID to disambiguate. Setting `--patch` labels a preset with its edition and
patch. Configure the actual Audio Unit in the app or supply its state first.
Use `{"op":"track.set","id":"fl","clearPatch":true}` to remove the label
while keeping mappings and Audio Unit state. Omit `patch` when clearing it.

`sound-save FILE --revision N --track ID --name NAME` copies the instrument,
patch and mappings into a new library entry. The score stays unchanged.
Use `--update SOUND_ID --sound-revision VERSION` to publish a new version.
Optionally supply a new name with `--name`. Add `--project-id` to guard against
score replacement. The response contains a ready-to-apply `apply` operation.
Review it, then use `edit` to adopt the sound. The score retains that version
even after library updates or removal. Mix, inserts and automation stay local.

`sound-default --sound ID` changes future parts. Reset with
`sound-default --program Flute --sound builtin`. Use
`sound-remove --sound ID --sound-revision VERSION` to delete a library entry.

For sample libraries, choose the written instrument, attach the Audio Unit with
`track.add` or `track.set`, then apply `sound.template` and configure rows with
`sound.map`. Attaching the Audio Unit after the template keeps the rows.
Replacing the component retains its mapping labels as a local copy and marks
the outgoing switch assignments as unverified. Recheck the loaded patch.
The flute templates suggest techniques. Until triggers are configured, the
player uses built-in timing and sends no switch for unverified techniques.
Set `normal` and other switches in one batch. Validation runs on the final map,
so a batch can migrate all switches from keys to controllers. Each trigger
has a `kind` of `none`, `unverified`, `keyswitch` or `controller`. Keyswitches take
a MIDI note `number` and optional velocity `value`. Controller triggers require
both a CC number and a value. Use the same trigger kind and CC number for
normal and marked techniques. `leadTicks` ranges from 0 to 480. Setting a MIDI
trigger resets the gate multiplier to 1 and disables repeated tremolo unless
overridden. Changing an AU technique name invalidates its previous trigger.
Inspect results with `analyze FILE --track ID --playback`. It reports effective
timing, switches and warnings without loading plug-ins.

`analyze FILE --track ID --playback` returns `.tracks[0].sound.mappings` even
for an empty part. Each row compares `configured` against `effective` playback
and reports whether it was `substituted`. The sound's `scope` is `builtin`,
`local` or `pinned`. A pinned sound includes its ID and revision. The optional
`localMarks` and `localPatch` identify edits to that copy. Check `libraryStatus`
for `current`, `modified`, `differentVersion`, `missing` or `unavailable`.
`changedMappings` lists differences from the available library version.

The per-note plan is in `.tracks[0].playback`. An incompatible pair of
techniques blocks playback of that part. Its events omit `trigger` and set
`blocked`. A `playback_conflict` in `.warnings` gives the affected `noteIDs`,
`tick` and `bar`. Controller conflicts give the CC number in `controller`
and identify the first automation point.

## Editing a shared score

For human and agent collaboration, pass both `--project-id` and `--revision`
from the same read. A file can be replaced by another project at the same
revision. The optional ID check detects this case. Project creation, reads,
previews and saved edits return top-level `id` and `revision` fields.

1. Save pending GUI edits. Run `canto read FILE` to get the score and its
   current ID and revision. Use `validate FILE` for a smaller summary.
2. Run `canto schema operations` for a summary or `canto schema note.add` for
   the fields, timing and an example. Supply operations as a JSON array via
   stdin, `--input PATH` or `--json ARRAY`.
3. Preview with `edit FILE --project-id ID --revision N --dry-run`. The response
   keeps the current revision, counts all changes to notes and tracks and
   samples up to 16 of each. Operation results and generated IDs are also
   sampled up to 16. Use `--full` for the entire proposed score and complete
   results. Supply explicit IDs when they need to survive a second run.
4. Omit `--dry-run` to commit the whole batch with the same ID and revision. The
   store checks the revision under a lock and replaces the file atomically. On
   conflict, reread, reconcile and resubmit. The CLI only sees saved changes. A
   committed edit returns all operation results. Add `--full` to include the
   saved score.

| Command | JSON path |
| --- | --- |
| `read`, `read --compact`, `edit --full` | `.score.tracks[].notes[]` |
| `edit --dry-run --full` | `.preview.tracks[].notes[]` |
| `edit --dry-run` | `.preview.notes[].note` for sampled changes |
| `analyze --playback` | `.tracks[].sound`, `.tracks[].playback[]`, `.warnings[]` |

Each returned written note includes a normalized `marks` array in addition
to the stored `articulation` and any `additionalMarks`. An empty array means
ordinary articulation. Playback marks may include directions and slurs.

Successful commands write one JSON object to stdout with `ok: true`. Edit
results follow operation order and include assigned IDs. Failures write JSON to
stderr with `ok: false`, `error.code` and `error.message`. Exit codes are 0 for
success, 2 for invalid input, 3 for conflicts and 1 for other errors. Failed
batches leave the project unchanged. On an ID mismatch, `error.code` is
`conflict` and the error includes `expectedProjectId`, `actualProjectId` and the
two revision numbers. Note errors identify zero-based paths such as
`operations[2].notes[1].duration`. If a note would cross the project boundary,
`error.maxDuration` gives the remaining ticks.

## Timing and selection

Positions accept integer ticks or `"bar:beat:tick"`. The origin is `"1:1:0"`.
Beats follow the meter denominator. A quarter lasts 480 ticks and a beat in 6/8
lasts 240. Duration, step and repeat interval are integer ticks. An omitted note
duration is always 480 ticks. For a note starting on the final beat in 7/8, set
`duration` to 240 or less. Loop ends are exclusive. A complete four-bar loop
ends at `"5:1:0"`. Tempo uses quarter notes per minute. Key is signed fifths.
Use `--key -1 --mode minor` for D minor or `--key -1 --mode major` for F major.
The same fields work in `score.set`.

`read` and `analyze` accept `--track ID` and `--bars A` or `--bars A-B`
inclusive. Notes overlapping the window retain absolute timing. Bar reads sort
notes by start, pitch and ID, and controllers by tick and controller number.
Reads without a bar range preserve the saved event order. Bar filters include
controller points and markers within the selected bars.

A bar-filtered read adds `openingControls` alongside `score`. For each selected
track and CC number it gives the last event strictly before the start. For
example, `.openingControls.lead["11"]` can contain `{"tick":3720,"value":116}`.
A point at the first tick is in `score` and supersedes this value. An empty map
indicates no earlier points. A marker at the project end is included with the
last bar. Pattern definitions remain available.

Analysis reports sounding ranges, peak voices, duplicate pitch overlaps and
heuristic warnings for common orchestral programs. Winds and brass assume one
player per track. A `multiple_voices` warning reports the first collision’s
absolute `tick`, one-based `bar` and all active `noteIDs` at that tick.
`peakVoices` reports the maximum across the selection, which can occur later.
These warnings do not block saving.

## Batch reference

Run `canto schema` for all tool schemas or `canto schema edit` for exact
required fields and bounds. The edit schema is at
`.tools[0].inputSchema.properties.operations.items.oneOf`. Unknown fields are
rejected. [The canon](../Examples/canon.json) demonstrates an ordered batch.

| Operation | Behavior |
| --- | --- |
| `score.set` | Patch title, tempo, bars, numerator, denominator, key and mode. Meter changes preserve absolute note ticks. A loop ending at project end follows the new length. |
| `loop.set` | Patch start, end or enabled. |
| `track.add`, `track.set`, `track.remove`, `track.move` | Use track ID. The move index is zero-based. Use `canto instruments` for General MIDI programs and names. Track creation infers the clef from the program. |
| `sound.apply` | Set `track` and `sound` by ID, unique name, `builtin` or `default`. Optional `soundRevision` guards against a changed library version. |
| `sound.template` | Replace one part’s mappings using `builtIn`, `bbcsoCoreFlute` or `berkleeFlute`. |
| `sound.map` | Edit one part's `written` mark. Set `technique`, `match`, `trigger`, `gate`, `velocity` offset or `repeatTremolo`. |
| `note.add`, `notes.add` | Supply a track ID and notes with pitch and start. A single note uses fields directly. Bulk insertion uses a notes array. Default duration is 480 and velocity is 88. |
| `note.set`, `note.remove` | Supply track and note ID. Patches preserve other fields. |
| `marker.set`, `marker.remove` | Replace or remove markers at a tick. Results include the marker name, or the list of names if several were removed together. |
| `cc.set`, `cc.remove` | Replace or remove a controller number at a tick on one track. |
| `cc.ramp` | Linearly interpolate from and to over the inclusive start and end ticks, replacing existing points on that controller. Defaults to CC11 expression every 120 ticks. If the end equals the project boundary, the final value lands on the preceding tick. The result gives the resolved start and end. |
| `motif.define` | Create or replace a template by ID with a name and relative notes. Redefinition affects future placements. |
| `motif.place` | Supply motif ID, track and start. Optionally reverse time with retrograde, stretch timing, invert pitch around a MIDI pivot, transpose in semitones, override velocity and repeat with count and interval. Default interval is the transformed length. |
| `motif.remove` | Delete the pattern. Its previous uses are ordinary editable notes and remain intact. |

Pitches accept scientific names such as `C4`, `F#5` and `Bb3`, or MIDI numbers
0–127. Velocities accept numbers 1–127 or `ppp pp p mp mf f ff fff`, mapped to
24, 36, 49, 64, 80, 96, 112 and 127.

Use `articulation` for one mark or `marks` for a combination. An empty array
clears the marks. Set `slurStart` and `slurEnd` on phrase endpoints.
`tieToNext` requires an adjacent same-pitch note in the completed transaction.
`direction` accepts `pizzicato`, `arco`, or null to clear the direction there.

## Audition an excerpt

Use `canto render cue.canto excerpt.wav --bars 2-3` for two complete bars. The
equivalent MCP arguments for `canto_render` are
`{"file":"cue.canto","output":"excerpt.wav","bars":"2-3"}`. Add `--track ID` or
`"track":"ID"` for one part. Bar numbers start at 1. The first tick of bar 2 is
included and the first tick of bar 4 is excluded. The result reports absolute
`start` and `end` ticks.

Choose either `--bars` or `--loop`. Both render a fixed-length cycle. Pre-roll
repeats the selected region to carry release tails into its start. It does not
play the preceding bars. Sustained notes restart at the boundary. The WAV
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

Rendering a score with Audio Units requires `--trust-plugins` in the shell. Only
use it with trusted documents and components. Use `--builtin` for a General MIDI
preview without instruments or effects from plug-ins. To temporarily bypass a
single Audio Unit while preserving the patch, use `track.set` with
`"bypass":true`. Full WAV output includes two
seconds of release. Loop rendering uses the exact configured region even when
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

**The app, CLI and MCP share saved sounds and instrument defaults** in
`~/Library/Application Support/Cantovellum/Sounds.json`. A connected client
can read, create, update and remove sounds and change defaults. The editor
accepts [matching instruments and presets](Plugins.md#reviewing-shared-scores)
saved by the client without prompting. An explicit `--shared-sounds` still
selects this default behavior. To use another shared
file, set `CANTOVELLUM_SOUND_LIBRARY` to the same absolute path in each
process's environment.

- Save a flute sound in the app. List it with `canto sounds --program Flute`
  or call `canto_sounds` with `{"program":"Flute"}`.
- Save a sound with `canto_sound_save` or `canto sound-save`. The app's
  [Sound Library](Plugins.md#save-and-compare-versions) refreshes automatically.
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

Discover tools with `tools/list` and project names with `canto_list` and empty
arguments. Listing stays inside the configured directory. Tool names prefix
the command with `canto_` and replace hyphens with underscores.
Call `canto_read`, then `canto_edit`. Use the returned `id` as `projectId` and
the matching `revision` in place of the example values.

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
