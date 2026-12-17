# Audio Unit instruments and effects

Choose an instrument or add an insert on a track. Open its editor, select a
patch, audition it, close the editor and save the score. A score stores the
plug-in settings the Audio Unit provides. Other Macs need the same Audio
Units, licenses and sample libraries.

## Reviewing shared scores

When you open a score with Audio Units, the editor asks for **Trust and Open**
before accepting any plug-in references. This includes bypassed instruments
and effects. Each open requires a new decision. The editor keeps no global
list of trusted projects or plug-ins.

Review each part and slot. The dialog shows the component type, subtype and
manufacturer codes, the locally installed name when available, the name
supplied by the score, the preset size and bypass status. The score supplies
its own labels. Verify the component codes against the expected instrument or
effect. Playback, audition, plug-in editing and audio export can run installed
software and apply saved presets.

If an external revision adds an Audio Unit, changes its assignment, component,
preset or bypass state, or replaces the project with one containing Audio
Units, automatic reload pauses. Playback uses the currently open score. Click
**Review…** in the status bar to inspect the latest saved revision.
**Trust and Reload** accepts the reviewed snapshot. Cancel keeps the current
score. A later version with further plug-in changes needs another review.

Normal edits to the open score and external note changes with unchanged Audio
Unit assignments require no extra confirmation. The CLI has a
[separate trust check](CLI.md) for audio rendering.

## BBC Symphony Orchestra

Cantovellum requires macOS to host BBC Symphony Orchestra in a separate
process for editing, playback and export. This isolates the score editor from
a crash and a shutdown stall observed when running BBC inside the app. Other
Audio Units use the macOS default.

If separate hosting is unavailable, Cantovellum stops before applying the
patch or rendering notes. Bypass the instrument to hear the track's General
MIDI sound while keeping the saved patch, or choose a different instrument.
Existing scores need no conversion.

BBC Symphony Orchestra can accept MIDI before its first patch is ready.
Cantovellum checks for the plug-in's explicit empty state before audition,
playback and WAV export. When the initial patch becomes available, Cantovellum
applies that state once before sending notes. New rendering instances also
finish initialization before restoring a saved patch. The check leaves already
loaded patches and unrecognized state formats unchanged.

Sample loading can continue after the patch appears. For a new rendering
instance, Cantovellum tries a note from the track in a separate offline engine
for up to two seconds. This skips muted parts, initial zero expression or
volume, very short notes and pitches outside C1 through C8. The engine
discards those buffers. An unresponsive note can be intentional, so rendering
proceeds when the check ends. This preparation can advance a library's sample
rotation.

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

With a configured BBC Symphony Orchestra installation, run the opt-in check
from the project directory.

```sh
CANTOVELLUM_TEST_BBC=1 swift test --filter AUReadinessTests
```

The test runs `zsh scripts/bbc-smoke.zsh`, which can also run directly from
the project directory. The script builds a temporary native host from the same
audio sources because XCTest can reject separate-process Audio Unit hosting.
The host allows 30 seconds for the checks after compilation. It sends no audio
to the device and the script removes its temporary files.

The check verifies process isolation for the editor and playback, the first
note, a fresh export and an export with a saved patch and an opening rest. The
default patch must respond to C4 through C5. The other checks use built-in
Audio Units and synthetic data.
