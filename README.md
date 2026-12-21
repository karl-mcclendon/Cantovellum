# Cantovellum

Cantovellum is an **agent-first music composition system for macOS**.
You and your AI agent compose in the same editable score. Start with
a brief or a few notes. Audition the agent’s arrangement, rewrite a
phrase by hand, then ask for a variation that keeps your changes.

**[Download for Mac](https://github.com/karl-mcclendon/Cantovellum/releases/download/v0.1.3/Cantovellum-0.1.3-4-arm64-971909d08e14.zip)**
· [v0.1.3 preview and checksum](https://github.com/karl-mcclendon/Cantovellum/releases/tag/v0.1.3)
· [Build from source](#build-and-open)

The signed and notarized preview runs on Apple silicon with macOS 27 or
later. Unzip it, drag Cantovellum to Applications and press **Space** in
the app to hear the demo. Save with **⌘S**. There is no autosave.
The app includes the [agent tools](#connect-your-agent).

Listen to [bars 21–31 of *Knotwork*](https://cantovellum.mcclendo.net/#listen),
composed with Astra 6.3 Max and rendered with BBCSO Core.

For an editable example, try [*Waterside*](Examples/README.md). An agent
arranged eight handwritten notes for clarinet, violin, viola and cello.
The clarinet plays the theme in bar 1. The violin answers in bar 3.
Try changing the timing with your agent.

> What if the violin waited until beat three to answer the clarinet?
> Keep the last four notes of bar 3 where they are. Let me hear bars
> 2–4 both ways before we save.

![Waterside with four violin notes selected in bar 3 and the agent’s proposed edit below the score](docs/images/score.png)

## Build and open

Building from source requires macOS 27 or later, Xcode 27 (Swift 6.4)
and Make. From the repository root, build the app
and open a working copy of *Waterside* in a temporary folder.

```zsh
make package &&
  scores=$(mktemp -d) &&
  cp Examples/Waterside.canto "$scores/" &&
  printf 'Command  %s\nFolder   %s\n' "$PWD/dist/canto" "$scores" &&
  open -a "$PWD/dist/Cantovellum.app" "$scores/Waterside.canto"
```

Press **Space** to listen. Playback uses the macOS General MIDI bank.
Save often with **⌘S**. There is no autosave or crash recovery.
Use **Save As** to keep work outside the temporary folder.

## Connect your agent

Use your own agent alongside the Mac app. It reads and edits your saved
`.canto` file through the local Model Context Protocol (MCP) server or
the `canto` CLI.

If you installed a prebuilt app, choose **Cantovellum → Copy Agent
Command Path** to get the path to its bundled `canto` executable.
Use a folder of working copies for your agent.

**For MCP**, add a stdio server to your client. Use the copied command
path or the printed `Command` as the executable. Replace the root path
below with your scores folder.

```json
["mcp", "--root", "/absolute/path/to/scores", "--isolated-sounds"]
```

This limits the server to scores directly in that folder and keeps
its instrument library there. **Without `--isolated-sounds`, the client can
modify your shared instruments, palettes and defaults.** See
[MCP setup](docs/CLI.md#mcp-over-stdio) and [access and audio sharing](SECURITY.md#mcp-access).

**For an agent with shell access**, give it the path to `canto`
and ask it to run `canto active` to find your score and selection.

## Work with an agent

1. In *Waterside*, select the first four violin notes in bar 3. Press
   **⇧⌘C** (**Copy Reference**). Paste the reference and the request
   above into your agent conversation.
2. Ask for an [A/B clip](docs/CLI.md#listen-and-compare) and a
   [preview](docs/CLI.md#preview-the-violin-answer). Listen to the
   original, then the later entrance. Click the timeline in **Agent draft**
   to inspect the four proposed removals. The score is still unchanged.
3. Ask the agent to save the version you prefer or try another phrasing.
   After the app reloads the saved score, click the revision number and
   choose **Listen to Changes**. **⌘Z** restores the previous music.
4. In **Piano Roll** (**⌘2**), drag the velocity stems to soften the
   violin. Save and ask the agent to build on your edit.

> Keep the violin phrasing I just saved. Write a quieter answer for
> viola in bar 5 using the opening rhythm. Leave the cello alone.

Close plug-in editors and save local changes before an agent edit.
Each [automatic reload](docs/GUI.md#external-edits) adds one undo step.
Saving after undo creates a new revision. **Reload from Disk** clears history.

## Start your own piece

Press **⌘N** for a piano score or **⇧⌘N** to reuse the current ensemble
and mix. Save in your working folder. You can start collaborating before
you write a note.

| Start from | In Cantovellum | Ask your agent |
| --- | --- | --- |
| A scene | Write the direction in **Brief** (⌘6). | “Sketch two openings on piano. In one, hold back the bass until the door opens.” |
| A melody | Write a phrase in **Sketchbook** (⌘4). Use [Direction…](docs/GUI.md#give-a-sketch-direction) to choose where and how it should appear. | “Keep my sketch intact. Give the last three notes to the cello and let the flute answer.” |
| A cut | Press **⇧⌘M** during playback to add a spot. | “Make the final A land here. Start the swell two beats earlier.” |
| A full draft | Open a [score](Examples/README.md) and save your changes. | “Where does the middle lose momentum? Let me hear the strongest cut in context.” |

See how to [write on the staff](docs/GUI.md#write-on-the-staff),
[arrange a four-bar canon](docs/CLI.md#first-project) or
[review a score by ear](docs/CLI.md#review-a-score).

## Shape the sound

Use [Expression & Markers](docs/COMPOSITION.md) (**⌘E**) to draw a swell.
Use [Instrument Setup](docs/Plugins.md) to capture patches, map written
markings and [save a starting palette](docs/Plugins.md#start-a-score)
with instruments from multiple plug-ins. Mix the parts and shared reverb in
[Mixer](docs/AUDIO.md#auxiliary-channels) (**⌘3**). Press **⌘B** to
[bounce](docs/AUDIO.md#bounce-formats) a mix or stems as WAV, M4A
(AAC or Apple Lossless) or MP3. MP3 requires LAME or FFmpeg with the
LAME encoder.

## Compatibility and limits

- For source builds, run the locally signed app and CLI from `dist/`. Keep
  `Cantovellum_Orchestra.bundle` beside the CLI. The package has no
  external Swift dependencies.
- Keep the `.canto` master. Saving new notation, sounds, sketches or
  directions can [upgrade the file format](docs/API.md). Keep a copy for
  older builds.
- [MIDI and MusicXML](docs/INTERCHANGE.md) omit playback articulations, sound
  maps, plug-in state, project IDs and loops. Each score uses one tempo,
  meter and major or minor key. Staff notation is concert pitch.
- Enter notes with the mouse or computer keyboard. This preview does
  not support print-ready parts.
- Install [Audio Units](docs/Plugins.md) and sample libraries separately.
  Use only trusted scores and plug-ins. [External edits](docs/Plugins.md#reviewing-shared-scores)
  that add or change an instrument outside the instrument library or an insert
  effect pause automatic reload for review.
- The CLI requires `--trust-plugins` to render Audio Units. MCP cannot
  enable it. Use `--builtin` or MCP's `"builtin":true` for a General MIDI
  preview without plug-ins. Read [Security](SECURITY.md) before sharing
  scores or configuring an agent.

[Editor guide](docs/GUI.md) · [CLI and MCP](docs/CLI.md) ·
[Project schema](docs/API.md) · [Audio](docs/AUDIO.md) ·
[Feature matrix](docs/FEATURES.md)

## Contributing and licensing

Cantovellum is an independently maintained open-source project.
Use [GitHub Issues](https://github.com/karl-mcclendon/Cantovellum/issues)
to report bugs, request features or share how Cantovellum works with
your agent, plug-ins and MIDI devices.

The maintainer sets the roadmap and accepts code contributions selectively.
Please [discuss proposed code changes](CONTRIBUTING.md#propose-a-change)
before starting work.

Every feature is free. To support development, [leave a one-time tip on
GitHub](https://github.com/sponsors/karl-mcclendon?frequency=one-time&amount=20)
or choose **Cantovellum → Support Cantovellum…**. The suggested amount
is $20. You can change it before paying.

AI agents assisted with development and the example scores.
[Apache-2.0](LICENSE) covers the software and documentation.
The [bundled room responses](Sources/Orchestra/Impulses/NOTICE.txt) use CC BY 4.0.
[CC0-1.0](Examples/LICENSE.txt) covers the example compositions and the
music in the built-in demo. Third-party instruments, samples and separate
recordings fall outside those grants. See [Licensing](LICENSING.md).

For publishing, see the [source publication checklist](docs/PUBLISHING.md)
and [release guide](docs/RELEASE.md).
