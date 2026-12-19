# Cantovellum

Cantovellum is an experimental, open-source orchestration editor for macOS.
Write a melody on the staff, map its markings to a sound and bounce a mix
or individual parts. An agent can read the same score, arrange a passage
and return it as editable notes.

![Kestrel at Dawn in the six-part score editor](docs/images/score.png)

**Build from source** and work on copies. Save often with **⌘S**.
There is no autosave or crash recovery.

## Build and open

The app and CLI require macOS 27 or later. Build with Xcode 27
(Swift 6.4) and Make. From the repository root, run

```zsh
make package
open dist/Cantovellum.app
```

Run the locally signed app and CLI directly from `dist/`. Keep
`Cantovellum_Orchestra.bundle` beside the CLI. The package has
no external Swift dependencies. Built-in playback uses the macOS General
MIDI bank. Agents and plug-ins are optional. Only MP3 export requires a
local copy of LAME or FFmpeg with the LAME encoder.

The Make targets use Swift Build. CI runs on Apple silicon with Xcode 27.

## Write a phrase

Choose **File → Open Demo Score** and press **Space** to hear
*Kestrel at Dawn*. Drag across the score ruler to repeat a passage.
Press **⌘L** to toggle cycling. The [example scores](Examples/README.md)
include three eight-bar loops and a four-minute orchestral piece.

1. Press **⌘N** for a piano score or **⇧⌘N** to reuse the current ensemble
   and mix. Both open in **Select**. Use **⌘,** for title and length.
2. Click a rest and choose **Write here**. The writing tools open on the
   right. Press **3** for quarters, then type **C D E**. Each letter writes
   a note and advances the caret. **Grid** sets where clicks snap.
3. Press **Esc**, select D, press **⌘I** and choose **Markings → Staccato**.
   Drag the note vertically for pitch or horizontally for time.
   Use the blue handle for length.
4. Press **Space** to hear the phrase. Adjust velocity in **Piano Roll**
   (**⌘2**) or draw a swell in [Expression & Markers](docs/COMPOSITION.md)
   (**⌘E**). Open **Mixer** with **⌘3**. Press **⌘B** to bounce a
   [stereo mix](docs/AUDIO.md#bounce-formats) as WAV, M4A (AAC or Apple
   Lossless) or MP3.

For chromatic step entry, press **⌘K**. Hold **A D G** together for a C
major chord. Release all keys to advance by the chosen note duration.
See the [editor guide](docs/GUI.md) for mouse and keyboard shortcuts.

## Develop a cue

Use **Brief** (⌘6) to describe the scene. In **Sketchbook** (⌘4), write a
piano phrase or start with text. Duplicate a sketch to explore a variation.
Open **Spotting** (⌘5), play the score and press **⇧⌘M** at the cut.
Type “Start the swell here.” Link a sketch and listen in context before
inserting notes. The [editor guide](docs/GUI.md#sketchbook-and-spotting)
covers timing, passage links and agent handoff.

## Mix an orchestra

Open **Mixer** with **⌘3**. New scores start with one shared **Symphonic Hall**
convolution return. Adjust each part's send dial or move the return fader
for the whole ensemble. Use **Add Aux** for additional rooms or effects.
The [mixing guide](docs/AUDIO.md#auxiliary-channels) covers the five
bundled spaces, custom impulses, shared Audio Units and dry and wet stems.

## Reuse a sound

Choose **Cantovellum → Instrument Setup…** or click **Sounds** in the
toolbar, even with no parts in the score. Search for `Flute` and press
Return. Choose **Built-in Flute → Written Markings**, select **Staccato**
and set **Length %** to 30. Click **Audition** to hear the shorter middle
note without changing the score.

For a sampled instrument, **Articulations** lists the selected patch’s
techniques. In the score, select notes, press **⌘I** and use **Articulation**
to hear a specific technique while keeping the printed marks.
Choose **As written** to follow the sound’s marking rules again.

Choose **Save As…** to name the sound, then **Make Default** for new
flutes across projects. The app, CLI and MCP share sounds and defaults.
Existing parts keep their copies. To change one, select it and choose
**Edit → Configure Part Sound…**. See [sounds and Audio Units](docs/Plugins.md)
for patch capture, version updates and keyswitches.

## Run an agent edit

The editor, `canto` CLI and local Model Context Protocol (MCP) server share
one revisioned `.canto` file. This example uses zsh and `jq` to preview and
apply a [four-bar canon](Examples/canon.json) in a temporary directory.

```zsh
(
  set -eu
  canto="$PWD/dist/canto"
  batch="$PWD/Examples/canon.json"
  scratch=$(mktemp -d)
  echo "$scratch"
  export CANTOVELLUM_SOUND_LIBRARY="$scratch/Sounds.json"
  score="$scratch/canon.canto"
  created=$("$canto" new "$score" --blank --meter 4/4)
  project=$(jq -er .id <<<"$created")
  revision=$(jq -er .revision <<<"$created")
  edit=(edit "$score" --project-id "$project" --revision "$revision")
  "$canto" "${edit[@]}" --input "$batch" --dry-run
  "$canto" "${edit[@]}" --input "$batch"
  "$canto" render "$score" "$scratch/answer.wav" --bars 3-4
  open -a "$PWD/dist/Cantovellum.app" "$score"
)
```

The temporary library keeps personal sound defaults out of this example.
Expect three string parts, 26 notes and revision 2. The WAV contains bars
3–4. Use a fresh output path for each render.

### Work with an agent

Close plug-in editors and save changes first. Configure an
[MCP client](docs/CLI.md) with the absolute path to `dist/canto` and
arguments `["mcp", "--root", "/absolute/path/to/scores"]`. Use a dedicated
directory of working copies. Scores and exports stay within that root.
Saving through a symbolic link fails.

Start with `canto_active` or `canto active` to find the open document.
When `ready` is true, reuse `reference` for guarded operations and
`selection` for a focused read. Use `canto_overview` or `canto overview FILE`
to inspect the whole project.

For a [composer review](docs/CLI.md#review-a-score), run `canto skill` or
`canto_skill` in MCP. Listen through with `canto listen` before checking
form and thematic development with `canto structure`. Audition cuts,
repeats and reordered sections with `canto compare --arrangement` without
changing the score. Use `canto harmony` and `canto diagnose` for details.

For longer edits, send a short `canto_progress` message when work starts.
Preview each phrase or section against the open project as you go.
The app shows proposed note and controller changes without saving them.
Use `motif.place` to vary individual sketch notes and `cc.curve` for
expression. Check the proposed playback with `canto_analyze` or
`canto analyze FILE --revision N --input edits.json --playback`.
[Audition the proposal](docs/CLI.md#audition-an-excerpt) before saving.

**MCP clients can modify the shared sound library by default.** The editor
accepts matching instruments and presets without further confirmation.
After updating `canto`, restart the MCP server. To keep using the previous
library inside the root, add [`--isolated-sounds`](docs/CLI.md#mcp-over-stdio)
before restarting. The previous library stays intact. No sounds migrate
automatically.

**Copy Reference** (⇧⌘C) copies a readable label and the JSON for a focused
[agent read](docs/CLI.md#composing-together). Use the score's folder as the
MCP root. After a saved edit, open the revision menu to inspect prose or
choose a changed passage. **Listen to Changes** compares the original
and current music. **Undo** restores the previous version in memory.

Try this request with a copy of *Brookwake* in that directory.

> In Brookwake.canto, soften the French horn in bars 24–27. Read part
> `hn` with `compact` enabled. Check `openingControls` for the expression
> level entering the passage. Preview with `dryRun` and apply only that
> change. Use the same read’s `id` as `projectId` and its `revision` for
> both calls. On conflict, reread and reconcile. Render bars 24–27 to a
> new WAV and report clipping.

Each automatic reload of the same clean score adds an undo step.
Saving the restored score creates another revision.
**Reload from Disk** clears history. Use **Save As** to keep unsaved work.

## Compatibility and limits

- Keep the `.canto` master. Saving a custom sound, playback articulation,
  explicit spelling, combined marks, slur, tie or playing direction upgrades
  the file to at least [schema 2](docs/API.md). Brief, spotting, passage
  links and extended sketch data require schema 3. Keep a copy for older builds.
- [MIDI and MusicXML](docs/INTERCHANGE.md) omit playback articulations, sound
  maps, plug-in state, project IDs and loops. Each score uses one tempo,
  meter and major or minor key. Staff notation is concert pitch.
- Score entry uses the mouse and computer keyboard. MIDI files can be
  imported or exported. Print-ready parts are outside this preview.
- Install [Audio Units](docs/Plugins.md) and sample libraries separately.
  Opening a score stops playback and prepares built-in sounds and trusted
  patches in the background. Press **Play** while loading to see progress.
  Use only trusted scores and plug-ins. [External edits](docs/Plugins.md#reviewing-shared-scores)
  that add or change an instrument outside the Sound Library or an insert
  effect pause automatic reload for review.
- The CLI requires `--trust-plugins` to render Audio Units. MCP cannot
  enable it. Use `--builtin` or MCP's `"builtin":true` for a General MIDI
  preview without plug-ins. Read [Security](SECURITY.md) before sharing
  scores or configuring an agent.

[Editor guide](docs/GUI.md) · [CLI and MCP](docs/CLI.md) ·
[Project schema](docs/API.md) · [Audio](docs/AUDIO.md) ·
[Feature matrix](docs/FEATURES.md)

## Contributing and licensing

AI agents assisted with development and the example scores.
See [Contributing](CONTRIBUTING.md) for local checks. Maintainers can
review the [source publication checklist](docs/PUBLISHING.md) and
[release guide](docs/RELEASE.md).

[Apache-2.0](LICENSE) covers the software and documentation.
The [bundled room responses](Sources/Orchestra/Impulses/NOTICE.txt) use CC BY 4.0.
[CC0-1.0](Examples/LICENSE.txt) covers the example compositions and the
music in the built-in demo. Third-party instruments, samples and separate
recordings fall outside those grants. See [Licensing](LICENSING.md).
