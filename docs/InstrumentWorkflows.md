# Instrument Setup walkthrough

Use a scratch score and a test library. The sample ensemble has Flute I
and Flute II playing BBC Core Flute v1, a SWAM violin, and Highland Pipes
with Opus unavailable. Substitute equivalent local patches if needed.

## Library and assignment

| Step | Action | Expected result |
| --- | --- | --- |
| 1 | Open Instrument Setup and find BBCSO under Plug-ins. | One source lists separate Core and Discover flutes. |
| 2 | Create Glass Tide from a Serum patch. Capture it without selecting a family, fallback or articulation. | Saving adds a named instrument. No part changes. |
| 3 | Find Glass Tide by name and by source. Add a family and fallback. Search for Kontakt Bass Flute. | The version changes. A custom instrument retains its name regardless of fallback. |
| 4 | Click the assignment under Flute II and audition Staccato. | The target is Flute II, the patch is Core v1, and playback returns to Normal. |
| 5 | Change Staccato to a shorter technique and save a library revision. Reopen Flute II. | Both parts retain v1. The assigned copy and newer library version are distinguishable. |
| 6 | Preview Discover, return to the assigned version, then preview Discover and cancel. | Neither preview changes either part. |
| 7 | Focus search with ⌘F, type Discover, then press Return and ⌘Return to assign to Flute II. | Flute I, part names, clefs, notes, marks, automation, mix and effects are unchanged. |
| 8 | Open Highland Pipes, play, save and reopen with Opus missing. | The built-in fallback is identified. The intended patch, switches and version survive. |
| 9 | Assign an available replacement to Highland Pipes and undo. | The missing assignment and fallback return. |
| 10 | Add Glass Tide as an independent part. | Existing assignments remain unchanged. |

## Palettes

| Step | Action | Expected result |
| --- | --- | --- |
| 11 | Save the ensemble as Concert Draft. | Names, order and assignments match, including Core v1 and the missing Opus patch. |
| 12 | Build Chamber Glass with two Core flutes, SWAM Violin, Glass Tide and Kontakt Bass Flute. Name the flutes I and II and the pad Glass Atmosphere · Upper Harmonics. | Duplicate instruments have independent role names. |
| 13 | Focus the Bass Flute name. Use ⌥↑ twice to move it below Flute II. Add and remove another row. Save and reopen. | Five rows remain in the chosen order. |
| 14 | Start a score from Chamber Glass and change only Flute II to Discover. | Flute I and the saved palette remain unchanged. |
| 15 | Remove a row from the saved palette. | The score retains five parts and its Discover assignment. |
| 16 | Open the long-named part in a compact window. Search and select by keyboard, then press Escape. | The target remains identifiable. Cancel preserves the score and prompts before discarding unsaved edits. |

## CLI and MCP verification

Run the [workflow script](../scripts/instrument-workflows.py) against a
built CLI. The script creates disposable scores, uses a temporary library
for the CLI and starts an isolated MCP server. It exercises both interfaces
without opening a plug-in editor.

```zsh
python3 scripts/instrument-workflows.py dist/canto
```

| Task | Expected result |
| --- | --- |
| List sources and find instruments by patch, collection, family and source. | The response identifies configured instruments, fallback, availability and patch capture status. |
| Configure a source without captured state. | Assignment, defaults and palette creation explain how to capture the patch. |
| Create, copy and revise an instrument. | IDs distinguish copies. Revision checks reject stale updates. |
| Map a technique to Staccato. Remove it while still linked. | The rejected edit preserves the saved rule and version. |
| Save two named flutes and other parts as a palette. Reorder by row ID. | Starting a score creates independent part IDs in the chosen order. |
| Preview and commit a new assignment for Flute II. | Preview leaves the file unchanged. Assignment preserves notation, mix, effects and controllers. |
| Inspect a score with a missing source. Render a built-in preview. | The intended instrument remains identifiable and the preview contains audio. |
| Save the ensemble and reorder captured rows. | Local changes and older versions stay pinned. |
| Remove a referenced instrument, retry stale writes and use unknown IDs. | Rejected operations leave both the score and library byte-for-byte unchanged. |

See [Instruments and palettes](CLI.md#instruments-and-palettes) for
commands and request examples. Use the Mac app to select and capture
a vendor patch.
