# Instruments, palettes and Audio Units

Open **Cantovellum → Instrument Setup…** or click **Instruments** in the
toolbar. The same panel opens when you click the assigned instrument
under a part name. The header identifies the part you are editing.

| Section | Purpose | Example |
| --- | --- | --- |
| Plug-ins | Find an installed Audio Unit or the built-in source. | BBC Symphony Orchestra, Kontakt, SWAM, Serum |
| Instruments | Save a named patch, articulation rules and optional defaults for new parts. | Core Flute, Discover Flute, Glass Tide |
| Palettes | Arrange instruments in order and give each part a name. | Flute I, Flute II, Bass Flute, Violin, Highland Pipes, Pad |

A score keeps each part’s written name, clef, music, mix and a copy of
its assigned instrument. You can switch Flute II from Core to Discover
and keep the name Flute II. A score can open without the original library.

## Configure a sound

1. In **Plug-ins**, press **⌘F** and search for a source such as BBCSO.
   Choose **New Instrument**, select the patch in its editor, wait for
   the samples and click **Capture Patch**. For a custom built-in sound,
   select an existing instrument and click **Duplicate**.
2. In **Setup**, name the instrument. Use **Collection** to distinguish
   editions such as Core and Discover. Family, suggested part name and
   clef are optional. The built-in fallback defaults to piano. A synth
   patch needs no orchestral classification. If an agent has created an
   entry without a patch, use **Load Patch…**, **Capture Patch** and
   **Save Instrument** before assigning it. **Edit Patch…** changes
   the actual patch. The patch text field is a label.
3. For patches with articulations, open **Articulations**. Supported
   BBCSO patches supply their techniques. **Add Articulation…** lets
   you enter a name and [patch trigger](#map-a-patch) manually.
4. Click a linked marking to edit its playback or use **Assign to Marking**
   to add or replace a link. Check the existing technique before replacing it.
5. Pause playback and [try the sound](#try-a-sound). **Audition** plays
   Normal, the selected technique and Normal again.
6. Click **Save Instrument** to keep it in the library. Existing parts
   keep their versions. From the global panel, choose **Add as Part** to
   add a new line to the score.

## Start a score

- Choose **File → New Empty Score** and use **⌥⌘N** to add individual
  instruments. **File → New Score** retains the piano starting part.
- Choose **File → New Score from Palette…** to open **Palettes**.
  Select a palette and click **New Score from Palette**.
- To build a reusable template, click **New Palette**. Choose an
  instrument by name, plug-in or family and click **Add Part** for each
  line. You can use the same instrument twice. Name the parts independently.
  Drag the handle to the left of a part to reorder it, or focus the part
  name and use **⌥↑** or **⌥↓**. Click **Save Palette** to keep the order.
- **Save Ensemble as Palette** copies names, clefs, order and instrument
  assignments from the score. It leaves out notes, automation and mix.
  For an exact copy of the current ensemble including its routing, use
  **File → New Score with Current Ensemble**.

Ordinary rows use the latest saved version when you start a score.
A **Pinned copy** preserves an older or locally edited assignment captured
from a score. Selecting a library instrument in that row replaces the copy.
Changing or deleting a palette leaves existing scores intact.

## Untuned percussion

Each palette row becomes a staff with its own mixer strip. A shared staff
uses one kit and one mix. Separate staves give each player independent
levels, effects and parts. You can combine both layouts in one palette.

1. In **Instrument Setup → Palettes**, choose **BBCSO Core · Untuned
   Percussion** or **Built-in Drum Kit**. Choose **Percussion…** to select
   named hits. **Add Part** still adds the whole kit. For an existing kit
   row, use the **Percussion…** link beside its part number.
2. Choose **Bass Drum**, **Snare**, **Triangle** and **Crash** on BBCSO.
   Audition each hit. Choose **Separate Staves** for four one-line parts
   or **Shared Staff** for one five-line part. Give the shared staff a name.
3. Set each hit's position and notehead in the preview. Select an occupied
   position to swap the two hits. **⌃⌘H** cycles the selected notehead.
   The MIDI keys stay fixed.
4. Apply the draft. Reopen **4 hits…** and move Triangle to **New Staff**
   for a three-hit staff and a separate Triangle. To rejoin them, open
   **Triangle…** and move its hit to the original staff. Destinations must
   use the same kit and saved copy. **Use Whole Kit…** removes the layout.
5. Choose **Save Palette**, then **New Score from Palette**. To add the
   same layouts directly to an open score, select the instrument in
   **Instruments** and choose **Percussion…** beside **Add as Part**.

On a single line, every attack plays the assigned hit. On a shared staff,
hover a position for its name and click to write. Click another assigned
position at the same beat to stack the hits. Clicking an existing attack
selects it. Drag horizontally to change timing or vertically to move a
single note to another assigned hit. A shared staff has 17 positions,
from the second ledger line below to the second ledger line above.

BBCSO Core uses its 16-key **Hits** bank. Keep a whole kit for other
keyswitches and techniques. Pitched percussion such as timpani and
vibraphone uses ordinary pitched parts.

For a captured kit such as Kontakt, open **Instruments → Setup → Set Up
Percussion…**. Give each hit a unique name, a playable MIDI key and a
built-in drum fallback. Choose **Apply Changes** and **Save Instrument**.
The fallback plays when the plug-in is missing or bypassed. A sample such
as Anvil can use a different drum as an approximation. Editing an existing
hit's key updates linked palette rows. Existing scores retain their copy.

MIDI export uses the built-in drum keys. MusicXML carries the written
positions, noteheads, instrument names and fallback keys using the
[MusicXML percussion format](https://www.w3.org/2021/06/musicxml40/tutorial/percussion/).
Keep the `.canto` score to preserve the original plug-in and exact hit map.

See the [workflow checklist](InstrumentWorkflows.md) for a mixed ensemble.

## Choose a written marking

In **Instrument Setup**, **Assign to Marking** suggests a
mark for recognized techniques. Common marks are always available.
**On This Instrument** groups additional marks from the patch and its rules.
Browse the remaining choices by category, including **Ornaments**,
**Winds & brass**, **Strings**, **Muted** and **Percussion & harp**.

For supported BBCSO patches, **Automatic** identifies a verified switch
for a new marking. Existing rules take priority. For example, a flute
can play the word **Legato** with the Legato technique and keep **Slur /
Legato** assigned to Legato (Extended). **Multiple tonguing** uses
Multitongue. A mark without a matching sample uses a generic playback
rule until you assign a technique.

Open **Written Markings** to adjust timing and velocity. Use **As Written**
to jump to any marking, scroll the list or use the arrows beside the staff
to browse symbols. Click a symbol to edit its rule. On short screens,
click **Staff** to show the symbols. **Match**
describes the result as **Exact**, **Near match** or **Simulated**.

**Edit…** updates the articulation and its linked marking rules. Before
**Remove…**, reassign linked markings or click **Unlink** beside each one.

| Action | Effect |
| --- | --- |
| **Restore List…** | Restores the patch list and linked switches. Independent marking rules keep their edits. |
| **Unlink** or **Use Generic Rule** | Removes the selected marking’s assignment and uses built-in timing and velocity. |
| **Restore Saved Rule** | Restores one marking from the saved version, including its match, switch, lead time, timing and velocity. |
| **Restore Saved Rules…** | Restores every marking from the saved version. The articulation list keeps its edits. |

If the patch state has changed, verify restored switches again.

## Try a sound

In **Instrument Setup**, hold a piano key or drag across
keys to play the selected draft. Release to end the note. The arrows at
the right shift the keyboard by an octave. With the keyboard focused,
use **←** and **→** to choose a pitch and hold **Space** to play.

**Articulations** plays the highlighted technique even if it has no
written marking. **Written Markings** plays the selected rule, including
simulated playback for an unverified trigger. For example, compare
**Legato** with **Legato (Extended)** by selecting each and playing the
same notes. Neither changes the score or the saved sound.

**Audition** chooses a pitch in the selected technique’s range for the
middle note and uses Normal’s range for the first and last notes. It skips
keyswitches and known gaps in the samples. If either range has no playable
pitch, you can still try individual available keys on the keyboard.

| Keyboard label | Playable keys |
| --- | --- |
| **Playable** | Only highlighted notes play the selected articulation. |
| **Suggested** | Highlights the instrument’s typical range. You can try dimmed notes too. |
| **MIDI** | The range is unknown. Try any unreserved pitch from 0 to 127. |
| **Keyswitch** | Reserved keys select articulations and cannot be played as notes. |

## Configure a part

Click the assignment under Flute II, or select the part and choose
**Edit → Instrument Setup…**. **⌘F** focuses search. Type a name,
family, collection, patch or plug-in. Press **Return** to preview the first
match if unique. With multiple results, choose one in the list. Select
the version next to **Assigned** to return to the score copy.

Clicking a printed staccato dot in Select opens its mapping and shows any
note override. Auditioning from a part uses the score tempo and controller
values at the playhead. Opening the library directly previews independently.

- **Assign** or **⌘Return** changes the target part, preserving its name,
  clef, notes, marks, controllers, mix and inserts. Save the score with **⌘S**.
- **Cancel Preview** or **Esc** keeps the assignment. With unsaved edits,
  choose **Keep Editing** or **Discard**. Library saves stay in effect.
- **Review Updates…** lets you choose which parts get a newer version.

To use a technique on individual notes without assigning a marking, select
them in the score, press **⌘I** and open **Articulation**. Choose
**As written** to clear that override. The staff stays unchanged.

Before removing an articulation used by notes, review the count and
locations for each affected group. Choose a replacement or **As written ·
clear overrides**. **Assign** updates the sound and notes
together. Changing sounds or updating versions also lets you **Keep
unavailable**. Those notes follow their written markings until the same
articulation ID is available again.

## Save and compare versions

| Action | Effect |
| --- | --- |
| **Duplicate** | Creates a separate draft. Name it and click **Save Instrument** to create version 1. |
| **Save Instrument** | Saves the current instrument in the library. Existing assignments stay pinned. |
| **… → Make Default** | Sets the default for the indicated built-in program. Select the built-in version to reset it. |
| **Review Updates…** | Compares the latest library version with parts using the same instrument ID, including local changes. |
| **… → Remove from Library…** | Removes the instrument and default. Replace linked palette rows first. Saved scores retain their copies. |

In **Instrument Setup**, select the latest version and open **Review Updates…**.
Check the patch, trigger and playback differences for each part.
**Update Selected Parts** replaces the checked parts' patches and maps,
including local edits.
**⌘Z** undoes the score update as one action. Library saves, defaults and
removals persist independently of score undo.

By default, the app, CLI and [MCP](CLI.md#mcp-over-stdio) share instruments,
palettes and defaults in
`~/Library/Application Support/Cantovellum/Sounds.json`. To share another
library, set `CANTOVELLUM_SOUND_LIBRARY` to the same absolute path in each
process. An MCP server started with `--isolated-sounds` uses a
separate library inside its root.

The app checks for changes every second and when it becomes active.
**Instrument Setup** refreshes automatically. Your draft
and the versions assigned to existing parts stay intact. If another client
saves a newer version, choose **Duplicate** to keep a separate copy of your
draft or select the latest version to review it.

## Map a patch

**Map Templates** replaces the map. For a Flute part with an Audio Unit,
the **BBCSO Core · Solo Flute** example suggests Staccatissimo as a near
match for Staccato. **Shorten Long instead** simulates the dot at 40% of
the written length. The **Berlin Orchestra Created with Berklee · Flute**
example suggests Staccato. Both templates start with **Unverified**
switches. They supply technique names without testing the installed patch.

1. Check the loaded patch's own assignments. Configure **Normal** first
   so playback can restore the ordinary sound after a marked note.
2. Choose **Keyswitch** and enter a MIDI pitch (0–127) and velocity
   (1–127), or choose **Controller** and enter a CC number (0–119) and
   value (0–127). A suggested free key is unused in this sound’s list.
   Confirm it in the instrument’s patch. All active rows need
   the same switch type and, for controllers, the same CC number.
   **Lead ticks** allows up to 480 ticks of advance.
3. Configure the marked rows. For a sampled short note, use **Length %**
   of 100. Leave **Repeat attacks** off for sampled tremolo. **Velocity ±**
   offsets the note's velocity. Changing the saved instrument state returns
   active triggers to **Unverified**. Confirm the assignments again.
4. Audition, start playback on the marked note and bounce the passage.
   Listen for stray low notes and check the return to Normal.
   `canto analyze FILE --playback` reports the effective techniques, timing
   and conflicts without running plug-ins.

Unverified rows use built-in articulation timing. A **No switch** row uses
its own playback adjustments. In either case the Normal trigger can restore
the ordinary patch. A keyswitch pitch cannot also be a written note. Reserve
a separate CC for switching. Split parts that need different simultaneous
switches. See [playback behavior](AUDIO.md) for combined marks and limits.

## Edit a part or bypass a missing plug-in

Press **⌘U** to edit an assigned Audio Unit instrument. Use **Add Effect**
for a stereo insert. Audition, close the editor and save the score. The
score stores the settings each Audio Unit supplies. Other Macs need the
same plug-ins, licenses and sample libraries.

If the Audio Unit is missing, the app plays the built-in fallback
automatically and retains the assigned patch and articulation map. Click
the assignment to see which fallback is playing. **Keep Fallback** keeps
the original assignment. **Choose Replacement** lets you assign another
instrument. Undo restores the original assignment.

For an installed instrument, **Use Built-in Temporarily** saves an explicit
bypass. Choose **Restore Plug-in** to enable it again. Missing insert
effects need separate attention. An installed plug-in may still require
its samples or license.
For a preview without any plug-ins, use `canto render FILE preview.wav --builtin`.

## Reviewing shared scores

Open scores only from trusted sources. Opening a score stops playback
without a prompt. The editor silently prepares built-in sounds, instruments
matching your instrument library and presets you trusted in this session.
Other embedded presets and inserts wait for an audio action. Playback,
audition, plug-in editing and audio export can run installed Audio Units and
apply settings embedded in the score.

After you choose **Play**, the editor can prepare those same enabled
presets again as you edit the open score. Opening a different score or
reopening this one checks the library and session approvals again.

You can edit immediately. If you press **Play** before preparation finishes,
the editor dims and displays progress until playback starts. **Cancel** or
**Esc** cancels the pending playback request and leaves the playhead in place.

You can select a saved sound or add a part with that default without a
plug-in prompt. If a draft no longer matches the library, **Trust Sound**
approves that preset for the current session only.

When reloading external changes, the editor skips review for each
instrument that matches the current instrument library. An external edit that
adds or changes an unmatched instrument or an insert effect pauses automatic
reload, even if the plug-in is bypassed. The editor checks all assignments
when the project ID changes.

The Audio Unit type, subtype and manufacturer codes must match a saved
instrument. Preset data must be byte-for-byte identical or absent from both.
Names and sound IDs do not affect the match. If every matching entry is
bypassed, an external edit that enables the instrument requires review.

Playback continues with the current score while reload is pending. Click
**Review…** in the status bar to inspect the latest saved revision. For
each part and slot, check the component codes, locally installed name
when available, preset size and bypass status. The score supplies its own
labels. Verify the codes against the expected instrument or effect.
**Trust and Reload** accepts that revision and can start preparing the
approved plug-ins immediately. Cancel keeps the current score.

Normal edits to the open score and external note changes with unchanged Audio
Unit assignments require no extra confirmation. The CLI has a
[separate trust check](CLI.md) for audio rendering.

## BBC Symphony Orchestra

Cantovellum requires macOS to host BBC Symphony Orchestra in a separate
process for editing, playback and export. This isolates the score editor from
a crash and a shutdown stall observed when running BBC inside the app. Other
Audio Units use the macOS default.

Cantovellum prepares up to one live BBC instrument per 4 GiB of RAM in
the background, with a minimum limit of two. Larger ensembles use a cache
of dry audio prepared one part at a time. The cache uses at most one eighth
of physical memory or 1.5 GiB, whichever is smaller. Parts that do not fit
play live. Live instruments above the background limit load when you
press **Play**.

Editing a part can rebuild its audio. Tempo and cycle changes
can affect every part. Mixer levels, pan, mute, solo, inserts and aux sends
still apply during playback.

If separate hosting is unavailable, Cantovellum stops before applying the
patch or rendering notes. Bypass the instrument to hear the track's General
MIDI sound while keeping the saved patch, or choose a different instrument.
Existing scores need no conversion.

BBC Symphony Orchestra can accept MIDI before its first patch is ready.
Cantovellum checks for the plug-in's explicit empty state before audition,
playback and audio export. When the initial patch becomes available, Cantovellum
applies that state once before sending notes. New rendering instances also
finish initialization before restoring a saved patch. The check leaves already
loaded patches and unrecognized state formats unchanged.

Samples can still be loading when a patch appears. Each new rendering
instance shares a five-second limit across all sample checks. Cantovellum
plays test notes offline for the track's techniques and discards the audio.
It skips muted parts, zero initial expression or volume, very short notes
and pitches outside C1 through C8. These checks can advance the sample
rotation. Rendering proceeds even if a test note stays silent. Cantovellum
sends the score's opening controller values when playback or export starts.
Sending them during the checks can cause BBC Symphony Orchestra to ignore
them at the first note.

If the empty state persists for five seconds, open the instrument editor, load
a playable patch and wait for loading to finish. Close the editor and save the
score. Cantovellum rejects an empty snapshot. The editor remains accessible
during loading.

The readiness check covers the observed state format for `aumu/Sant/SpFi`. It
cannot detect every missing sample, license failure or silent patch. For
silence, check the plug-in's own status, the patch's playable range, dynamics
and expression. Route audio to its main stereo output.

## Serum 2

Use Serum 2 as an instrument and Serum 2 FX as an insert. Audition the track
before saving parameter edits. In local tests, both units retained a volume
change after processing notes. Before processing audio they could report the
changed value but save the original value.

## Local verification

The regular test suite checks the macOS Audio Unit registry for BBC
Symphony Orchestra (`aumu/Sant/SpFi`). To run just that check from the
project directory, use

```sh
swift test --filter AUReadinessTests/testBBCPlaybackAndExportOrMissingInstrument
```

When the plug-in is absent, the test verifies that export identifies the
missing instrument and creates no WAV. An empty instrument registry fails
the test.

When the plug-in is registered, the test runs `scripts/bbc-smoke.zsh`.
Run the script directly to require a working installation. It builds a
temporary native host from the same audio sources because XCTest can
reject separate-process Audio Unit hosting. The host allows 30 seconds
after compilation, sends no audio to the device and leaves no exports
behind.

The check verifies process isolation for the editor and playback, the first
note, a fresh export and an export with a saved patch and an opening rest.
The default patch must respond to C4 through C5. This check does not verify
flute switches. The regular suite exercises controller switching and reset
with Apple's sampler and checks keyswitch timing using synthetic events.
