# Compose with an agent using the example scores

*Waterside* began with eight notes entered by hand in Cantovellum.
An agent read the phrase through MCP and arranged it for clarinet,
violin, viola and cello. Try changing how the instruments answer one
another, then listen to your version alongside the original.

All four pieces were composed with AI agents. Each starts at revision 1
with the full score set to loop and plays with the macOS General MIDI bank.

## Edit a copy

After [building the app](../README.md#build-and-open), run from the
repository root in zsh. Press **Space** to play. Use **Save As** to keep
changes outside the temporary directory.

```zsh
scores=$(mktemp -d) &&
  cp Examples/*.canto "$scores/" &&
  printf 'Command  %s\nFolder   %s\n' "$PWD/dist/canto" "$scores" &&
  open -a "$PWD/dist/Cantovellum.app" "$scores/Waterside.canto"
```

## Listening guide

[Connect your agent](../README.md#connect-your-agent) to the copy in
`$scores`. Select a phrase and press **⇧⌘C** to copy its reference.
Paste it with a request and ask to hear a preview before saving.

| Score | Listen for | Ask your agent |
| --- | --- | --- |
| [Waterside](Waterside.canto) · 8 bars in 4/4 at 100 BPM | The violin answers the clarinet a fourth higher in bar 3 and plays the theme backwards an octave higher in bar 5. | “Let the violin wait until beat 3 to answer. Keep the last four notes where they are.” |
| [Lamps in the Bracken](Lamps%20in%20the%20Bracken.canto) · 8 bars in 6/8 at 80 BPM | The flute opens over harp. In bar 5 the clarinet takes the phrase an octave lower and changes its ending. | “Keep the clarinet’s new ending. Write a harp figure that leads back to the opening flute.” |
| [Undertow](Undertow.canto) · 8 bars in 7/8 at 106 BPM | Count 2 + 2 + 3. The viola rises under the descending clarinet in bar 6. The cello drops an octave in the last bar. | “Try grouping bar 6 as 3 + 2 + 2. Keep the contrary motion and the final cello drop.” |
| [Brookwake](Brookwake.canto) · 72 bars in 4/4 at 72 BPM | The horn stretches the flute theme from bars 2–4 across bars 24–27. All 12 parts play in bars 49–56. The flute reverses the theme in bars 56–58. | “Does the full ensemble arrive too soon? Let me hear a version that holds the brass back four bars.” |

To reproduce the [violin comparison](../docs/CLI.md#preview-the-violin-answer)
from the command line, use the same terminal and a fresh copy of *Waterside*.

## Hear the horn in context

Ask the agent to soften the French horn in bars 24–27 of *Brookwake*
without flattening its swell. Compare the four-bar mix and isolated horn
before deciding how much to change. Each render writes a new file.
The CLI reports peak level and clipping.

```zsh
cue="${scores:?Run the copy step first}/Brookwake.canto"
(
  set -eu
  dist/canto read "$cue" --track hn --bars 24-27 --compact
  dist/canto render "$cue" "$scores/mix.wav" --bars 24-27
  dist/canto render "$cue" "$scores/horn.wav" --track hn --bars 24-27
  afplay "$scores/mix.wav"
  afplay "$scores/horn.wav"
)
```

## Start a new arrangement

[The canon](canon.json) is the set of edits behind a
[four-bar arrangement](../docs/CLI.md#first-project) for three strings.
To compose with the *Brookwake* ensemble but start with empty parts, run

```zsh
dist/canto new "${scores:?Run the copy step first}/next.canto" \
  --template "$scores/Brookwake.canto" --meter 6/8
```

The example music, including the canon, is dedicated under
[CC0-1.0](LICENSE.txt). See [Licensing](../LICENSING.md) for the scope of
the dedication and exclusions for external sounds and recordings.
