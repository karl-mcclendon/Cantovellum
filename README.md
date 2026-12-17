# Cantovellum

Cantovellum is an experimental, open-source orchestration editor for macOS.
Write a melody on the staff, shape its performance in the piano roll and
bounce a mix or individual parts. An agent can read the same score, arrange
a passage and return it as editable notes.

![Kestrel at Dawn in the six-part score editor](docs/images/score.png)

**Build from source** and work on copies. Save often with **⌘S**.
There is no autosave or crash recovery.

## Build and open

Use a Mac with Xcode selected and Make available. From the repository
root, run

```zsh
make package
open dist/Cantovellum.app
```

Run the locally signed app and CLI directly from `dist/`. The package has
no external Swift dependencies. Playback uses the macOS General MIDI bank.
Agents and plug-ins are optional.

The deployment target is macOS 14. The package declares Swift tools 5.10.
Local checks used Apple silicon, macOS 27.2.1, Xcode 27.3 and Swift 6.4.4.

## Write a phrase

Choose **File → Open Demo Score** and press **Space** to hear
*Kestrel at Dawn*. Drag across the score ruler to repeat a passage.
Press **C** to toggle cycling. The [example scores](Examples/README.md)
include three eight-bar loops and a four-minute orchestral piece.

| Task | Controls |
| --- | --- |
| Start a score | **⌘N** starts with piano. **⇧⌘N** keeps the current ensemble and mix in a fresh score. **⌘,** opens Score Settings for title and length. |
| Write on the staff | In **Score** (**⌘1**), press **P** and click to draw. Choose quarter notes with **3** or eighths with **4**. **⌥** raises the in-key pitch a semitone and **⇧⌥** lowers it. |
| Play in notes | Press **⌘K** for step entry. Hold **A D G** together for C, E and G. Release to advance one grid step. **Esc** exits. |
| Refine a part | In **Piano Roll** (**⌘2**), drag notes to move, right edges to resize and velocity stems to change attack. **⌘E** opens [Expression & Markers](docs/COMPOSITION.md). |
| Listen and export | Open **Mixer** with **⌘3**. **⌘B** bounces a stereo WAV. The File menu also exports a cycle, a single part, MIDI or MusicXML. |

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

Expect three string parts, 26 notes and revision 2. The WAV contains bars
3–4. Use a fresh output path for each render.

### Work with an agent

Close plug-in editors and save changes first. Configure an
[MCP client](docs/CLI.md) with the absolute path to `dist/canto` and
arguments `["mcp", "--root", "/absolute/path/to/scores"]`. Give the client
a dedicated directory of working copies. It can write files there.
Use the original file path. Saving through a symbolic link fails.

Try this request with a copy of *Brookwake* in that directory.

> In Brookwake.canto, soften the French horn in bars 24–27. Read part
> `hn` with `compact` enabled. Check `openingControls` for the expression
> level entering the passage. Preview with `dryRun` and apply only that
> change. Use the same read’s `id` as `projectId` and its `revision` for
> both calls. On conflict, reread and reconcile. Render bars 24–27 to a
> new WAV and report clipping.

Each automatic reload of the same clean score adds an undo step. **⌘Z**
restores the previous music in memory. Saving creates another revision.
**Reload from Disk** clears history. Use **Save As** to keep unsaved work.

## Compatibility and limits

- Keep the `.canto` master. [MIDI and MusicXML](docs/INTERCHANGE.md) omit
  project IDs, loop settings and plug-in state. Each score uses one tempo,
  meter and major or minor key. Staff notation is concert pitch.
- Step entry accepts Core MIDI notes. Physical controllers remain unverified.
  Real-time MIDI recording and print-ready parts are outside this preview.
- Install [Audio Units](docs/Plugins.md) and sample libraries separately.
  Opening a score that references plug-ins requires a trust decision.
  External edits that introduce a plug-in or change a preset pause reload
  for review. Use **Review…** to inspect the changes.
- The CLI requires `--trust-plugins` for Audio Unit renders. MCP cannot
  enable it. Read [Security](SECURITY.md) before sharing scores or
  configuring an agent.

[Editor guide](docs/GUI.md) · [CLI and MCP](docs/CLI.md) ·
[Project schema](docs/API.md) · [Audio](docs/AUDIO.md) ·
[Feature matrix](docs/FEATURES.md)

## Contributing and licensing

AI agents assisted with development and the example scores.
See [Contributing](CONTRIBUTING.md) for local checks. Maintainers can
review the [source publication checklist](docs/PUBLISHING.md) and
[release guide](docs/RELEASE.md).

[Apache-2.0](LICENSE) covers the software and documentation.
[CC0-1.0](Examples/LICENSE.txt) covers the example compositions and the
music in the built-in demo. Third-party instruments, samples and separate
recordings fall outside those grants. See [Licensing](LICENSING.md).
