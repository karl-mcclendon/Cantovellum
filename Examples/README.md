# Example scores

These four editable scores play with the macOS General MIDI bank. Each
starts at revision 1 with the full score set to loop. AI agents helped
create the examples. *Waterside* began with eight notes entered by hand
in Cantovellum. An agent read the phrase through MCP and arranged it for
clarinet, violin, viola and cello.

## Edit a copy

After [building the app](../README.md#build-and-open), run from the
repository root in zsh. Press **Space** to play. Use **Save As** to keep
changes outside the temporary directory.

```zsh
scratch=$(mktemp -d) &&
  cp Examples/*.canto "$scratch/" &&
  echo "$scratch" &&
  open -a "$PWD/dist/Cantovellum.app" "$scratch/Waterside.canto"
```

## Listening guide

| Score | Length and meter | What to follow |
| --- | --- | --- |
| [Waterside](Waterside.canto) | 8 bars in 4/4 at 100 BPM | The clarinet introduces the eight-note phrase. The violin answers a fourth higher in bar 3 and reverses it an octave above the original in bar 5. |
| [Lamps in the Bracken](Lamps%20in%20the%20Bracken.canto) | 8 bars in 6/8 at 80 BPM | The flute opens over harp. In bar 5 the clarinet takes the phrase an octave lower and changes its ending. |
| [Undertow](Undertow.canto) | 8 bars in 7/8 at 106 BPM | Count 2 + 2 + 3. Follow the viola rising under the descending clarinet in bar 6, then the cello dropping an octave in the last bar. |
| [Brookwake](Brookwake.canto) | 72 bars in 4/4 at 72 BPM | Hear the flute’s six-note phrase in bars 2–4. The French horn stretches it across bars 24–27. Listen for all 12 parts in bars 49–56 and the flute’s reversal in bars 56–58. |

## Hear the horn in context

Use the same terminal to compare the four-bar mix and isolated horn.
Each render writes a new file. The CLI reports peak level and clipping.

```zsh
cue="${scratch:?Run the copy step first}/Brookwake.canto"
(
  set -eu
  dist/canto read "$cue" --track hn --bars 24-27 --compact
  dist/canto render "$cue" "$scratch/mix.wav" --bars 24-27
  dist/canto render "$cue" "$scratch/horn.wav" --track hn --bars 24-27
  afplay "$scratch/mix.wav"
  afplay "$scratch/horn.wav"
)
```

[The canon](canon.json) is an edit batch for the
[CLI walkthrough](../README.md#run-an-agent-edit). It builds a score from
scratch. To reuse an existing ensemble with empty parts, run

```zsh
dist/canto new "${scratch:?Run the copy step first}/next.canto" \
  --template "$scratch/Brookwake.canto" --meter 6/8
```

The example music, including the canon, is dedicated under
[CC0-1.0](LICENSE.txt). See [Licensing](../LICENSING.md) for the scope of
the dedication and exclusions for external sounds and recordings.
