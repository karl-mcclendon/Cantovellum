# Cantovellum feature matrix

The [quick start](../README.md) covers the editor and agent workflows.
For this experimental source release, **P0** identifies the current scope.
**Implemented** means the code path exists. **Partial** indicates a gap
or unverified hardware. **Unavailable** marks a missing feature.
The last column gives a reproducible check.

**P1** and **P2** group possible future work by priority. They carry no
release commitments. See the [release guide](RELEASE.md) for build checks.

## P0 · Compose and edit

| Capability | State and boundary | Acceptance gate |
| --- | --- | --- |
| Project time | Implemented. 480 ticks per quarter, one tempo, meter and major or minor key. | At 88 BPM in 6/8, bar 2 begins at tick 1440. Switching between F major and D minor changes spelling without transposing notes. |
| Score Settings | Implemented. Set title and length with `⌘,`. Shrinking cannot discard notes, CC events or markers. | Extend a four-bar score to eight bars. Add a note in bar 8, then verify that shrinking to four bars fails without data loss. |
| Orchestral parts | Implemented. Each part has a GM program, clef, notes and controllers. | Move cello above violin and verify both parts retain IDs, clefs and notes on reopen. |
| Ensemble reuse | Implemented. **New Score with Current Ensemble** and `new --template` copy part IDs, sounds, inserts, mix and musical settings. `new --meter N/D` sets or overrides the meter. | Start a fresh 6/8 score, then reuse its ensemble in 7/8. Expect 1440 and 1680 ticks per bar respectively. Check new score IDs, empty parts and reset mute, solo and cycle. |
| Staff input | Implemented. Concert pitch in treble, bass, alto and tenor clefs. Pencil and double-click follow the key. | In D major, enter F♯. Lower it with ⇧⌥ for F natural. Raise the in-key pitch with ⌥ for G. Compare the piano roll. |
| Step entry | Implemented. ⌘K enables chromatic computer keyboard input. Release the final key to advance one grid step. | At octave 4, play A and D together. Check C4 and E4 share an onset. Undo and confirm the insertion point returns. |
| Optional MIDI input | Partial. Core MIDI note events and velocity feed step entry. Tests use synthetic events. Physical hardware is unverified. | Select a controller via **Step → Find MIDI sources**. Enter a chord at different velocities, then unplug the controller and verify step input stops. |
| Staff rendering | Partial. Continuous staves show rests, chords, dots, beams, ties and articulations. Display approximates irregular timing. | Place a note across a barline. Confirm tied display, one stored note and unchanged ticks after switching views. |
| Inspector | Implemented. Edit pitch, onset, duration, velocity and articulation. | Select a chord, switch to tenuto and reopen. Verify all three pitches keep their intervals. |
| Piano roll | Implemented. Drag, resize, marquee, velocity, keyboard audition and fine movement. | Option-drag off grid, resize, then adjust velocity. Read back onset, duration and velocity by note ID. |
| Selection and clipboard | Implemented. Select within one part, copy to another, paste at the playhead, duplicate, delete, undo or redo. | Paste a chord into another part. Confirm unique IDs and equal intervals. Undo once to remove the chord. |
| Arrangement | Implemented. Overview, seek, markers, follow, zoom and cycle selection. | Select two notes, cycle them and confirm the range starts at the earliest onset and ends at the last release tick. |
| Optional phrase templates | Implemented through CLI and MCP. Placing a template writes ordinary notes with fresh IDs. | Place a phrase, then add a stretched inversion. Edit or remove the template and confirm both copies retain their pitches and timing. |
| Orchestration review | Partial. CLI checks pitch range for selected GM programs, unison overlaps and likely solo wind or brass polyphony. | Give a flute a chord and an out-of-range note. Verify warnings with track context and continued save access. |

## P0 · Perform, mix and render

| Capability | State and boundary | Acceptance gate |
| --- | --- | --- |
| Transport | Implemented. Play, pause, seek, rewind, cycle and audition. Seeking restarts held notes and restores controller values. | Seek into a sustained chord after a CC11 change. Hear the chord at the new expression. Cycle twice without stuck notes. |
| Orchestral preview | Implemented. The preview uses 128 macOS General MIDI programs. Eight articulation values drive gate length, attack or repeated notes. Selected string programs switch to a pizzicato patch. | Render the same string phrase with staccato, tenuto, pizzicato and tremolo. Check attack counts and audible differences. |
| Expression & Markers | Implemented. ⌘E opens controller drawing, ramps and rehearsal marks. CLI and MCP accept points and ramps. | Draw a CC11 ramp, inspect its values, then undo in one action. Add a marker and seek from its flag. |
| Keyswitches | Partial. Low MIDI notes can trigger patches. They remain ordinary score notes. Library mappings and hidden switches are unavailable. | Send a low trigger before the first note to a known patch. Verify its pitch and order in MIDI export and its visibility in the score. |
| Mix | Implemented in the mixer, inspector and CLI. Part gain, pan, mute, solo, ordered inserts and shared hall send. | Solo a dry hard-left part. Right channel stays silent. Mute the soloist and check both channels. |
| Master meter | Implemented. Wide windows show sample peaks in dBFS. WAV bounces report peak level and clipped sample count. | Play a dry hard-left part and verify only the left meter responds. Render the passage and check `clippedSamples`. |
| Automation | Partial. MIDI CC points persist. Faders, sends and AU parameters have static saved values. | Compare a CC11 swell with a fixed fader after reopening. Verify the CC events in MIDI export. |
| Audio Units | Implemented for installed instruments and stereo effects. Component codes, bypass and available preset data persist. Libraries remain external. | Change an Apple delay preset, save, reopen and bounce. A missing active effect must fail explicitly. Bypass restores rendering. |
| WAV | Implemented. Stereo 48 kHz, 24-bit PCM. Whole-score renders include two seconds of release. One-hour score limit. | Render four 4/4 bars at 120 BPM. Expect 480,000 frames including release. Inspect peaks before delivery because output clips at ±0.99. |
| Cycle, bars and stem | Implemented. `render --bars A-B` selects inclusive bars and supports `--track`. Both range and cycle renders use pre-roll. A stem includes inserts and send regardless of solo or mute. | Render bar 1 of *Waterside*. Expect 2.4 seconds and 115,200 frames. Inspect the clipping count and verify the saved cycle is unchanged. |

## P0 · Exchange and collaborate

| Capability | State and boundary | Acceptance gate |
| --- | --- | --- |
| Native project | Implemented. Schema 1 JSON holds stable IDs, revision, mode, markers, cycle and AU state. | Reopen a project with no `mode` and verify major. Reject duplicate note IDs, invalid bounds and a future schema without rewriting the source. |
| Safe saves | Implemented. Manual saves check revision and identity under a local lock, reject symbolic link destinations and replace files atomically. | Race two writers at the same revision. Exactly one succeeds. Try saving through a symlink and check the link and target remain unchanged. |
| Crash recovery | Unavailable. Unsaved edits and undo history reside in memory. | Work on a disposable copy. After a forced exit, reopen the last saved revision and verify that it remains readable. |
| External revisions | Implemented. Each detected automatic reload of the same clean score adds a separate undo action. Manual reload and replacement by another project clear undo history. | Save a local edit, then load revision 2 automatically. Undo only the external edit. Check the local edit remains, disk is still at 2, and saving creates revision 3. |
| Pending edits | Implemented. Unsaved edits or open plug-in editors block automatic replacement. | Edit externally while the app has unsaved work. Confirm a warning, preserve a copy with Save As and reopen both versions. |
| CLI inspection | Implemented. List projects, inspect operations with `schema operations` and read by track or bar. `--compact` replaces AU state with presence flags. | Check `schema note.set` returns an example and the input schema. Read the canon’s echo part in bar 3 and confirm A4 at tick 3840. |
| Bar reads | Implemented. Within each part, notes sort by onset, pitch and ID. CC events sort by tick and controller. `openingControls` reports the last event per controller strictly before the range. | Read part `hn` in bars 24–27 of [Brookwake](../Examples/Brookwake.canto). Verify CC11 enters at 62 from tick 44138 and the first event in the range is at tick 44618. |
| Batch operations | Implemented. Ordered edits, dry-run summary, optional full preview and atomic save. `--revision` is required. Optional `--project-id` checks both preview and commit. | Pass the wrong ID at a matching revision. Expect conflict exit 3 on preview and commit. An invalid final operation must leave the file unchanged. |
| Local MCP | Implemented. Stdio tools share CLI validation. `canto_edit` accepts `projectId`, `revision` and `dryRun`. | Read a score and preview an edit. Reject parent paths, symlinks, hidden files, mismatched IDs and stale revisions. |
| Plug-in review | Implemented. Opening a score with Audio Units requires review, including bypassed units. Newly assigned plug-ins and changed presets block automatic reload. | Change a preset externally. Verify the editor keeps its current score. Choose **Review…**, inspect the component and decline. Check the score remains unchanged. |
| Render permissions | Implemented. The CLI requires `--trust-plugins` when a score contains Audio Units. MCP has no override. | Try an AU render from MCP and from the shell without the flag. Both must fail without publishing a WAV. |
| MIDI | Implemented. Import format 0 or 1 with metrical timing. Export format 1. Rescale to 480 ticks per quarter. | Split a two-channel format 0 file, export and reimport. Check pitch, velocity, CC, program, bar count and rounding. Reject SMPTE timing. |
| MusicXML | Implemented for uncompressed partwise and timewise input and partwise concert-pitch output. Grace notes, layout and repeat expansion are omitted. | Import a transposing part with tied notes and multiple voices. Reimport the export and compare concert pitches and durations. |
| Transfer limits | Partial. First tempo, key and meter apply throughout. Other applications may drop custom metadata. | Round-trip D minor through MIDI and MusicXML. Retain the native score for revisions, loops and plug-in state. |
| Accessibility | Partial. Menu shortcuts, tool labels, mute and solo state, editor groups and zoom. Individual note navigation needs verification. | Use keyboard commands to switch views, move a selected note and undo. With VoiceOver, check the selected part and mute state. Record unreachable actions. |
| Local distribution | Implemented. Build a local CLI and an ad hoc signed app for the current Mac. The deployment target is macOS 14. | Run `make package`, verify the app signature, open a saved score in Finder and query its revision with `dist/canto`. |

## P0 · Verification

Record the revision, macOS and toolchain versions, sound bank or plug-in,
and audio device. Include the [example score](../Examples/README.md),
part and bar numbers when reporting a failure.

| Check | Evidence required |
| --- | --- |
| Automated suite | With `jq` installed, `make check` runs [score and storage](../Tests/ScoreCoreTests), [editing](../Tests/CantovellumTests), [audio](../Tests/OrchestraTests) and [interchange](../Tests/InterchangeTests) checks. |
| CLI and MCP | After `make package`, run `/bin/zsh scripts/cli-smoke.zsh dist/canto` with `jq`. Require clean exit and the smoke success message. |
| Optional BBC verification | With [BBC Symphony Orchestra](Plugins.md) configured, run `CANTOVELLUM_TEST_BBC=1 swift test --filter AUReadinessTests`. Check separate hosting, the initial attack, a fresh render and a render from a saved patch. |
| Human to agent to audio | Create the [canon](../Examples/canon.json) via the [quick start](../README.md). Change one velocity by hand and save. Read the ID and revision and use both for a different note edit via CLI. Observe reload and check both notes. Bounce and listen. |
| Failed writes | Try malformed input, an existing CLI output path and an unavailable AU. Verify the existing score and output remain byte-identical. |
| Listening | Compare live playback, a mix, a stem and three consecutive cycle repetitions. Check start attacks, release tails, loop clicks and clipping. Log the part and bar of any discrepancy. |

## P1 · Production proposals

| Priority area | Proposed capability | Acceptance gate |
| --- | --- | --- |
| Recovery | Autosave journal and recoverable checkpoints | Terminate during an unsaved edit. Restore the draft separately and verify the last saved revision is intact. |
| Musical time | Tempo curves, meter and key changes, pickup measures | Change 6/8 to 4/4 under a tempo ramp. Verify bar positions, click, WAV frame count and interchange timing. |
| MIDI recording | Count-in, metronome, real-time recording and multichannel routing | Capture a chord with sustain and velocity. Quantize a copy while retaining original performance ticks. |
| Performance | Separate written rhythm from onset, gate, dynamics and controller curves | Delay a horn entrance and shape expression without moving its printed beat. Reopen and repeat the bounce. |
| Articulation profiles | Per-library keyswitch, CC and channel rules with lead times | Map two articulations. Start midway through a phrase and verify the correct switch precedes the attack without appearing on the staff. |
| Orchestra setup | Transposing instruments, per-player ranges and mapped percussion | Add a B♭ clarinet and mapped percussion. Written D sounds as C. A percussion hit retains its sound and staff position. |
| Arrangement | Named regions and section editing | Move an eight-bar section to a new position. Verify its markers, notes and controller changes stay aligned. |
| Automation and mix | Fader and AU lanes, buses, sends, per-bus metering and latency compensation | Automate a bus and insert an effect with known latency. Verify aligned impulses and matching live and offline gain changes. |
| AU reliability | Dependency report, substitution and freeze | Open a frozen part with a missing library. Keep its preset, play cached audio and restore editable playback after relinking. |
| Delivery | Batch stems, named cycle exports, configurable tails and loudness report | Export all parts on one common timeline. Verify file duration, channel format and peak report for each. |
| Exchange | Compressed MusicXML, tempo maps and import diagnostics | Read a multipart `.mxl` with unsupported markings. Identify omitted elements by part and measure before saving. |
| Agent review | Scoped permissions and selective reversal of prior edits | Limit an agent to viola bars 5–8. Reject out-of-range operations. Revert one accepted batch without disturbing a later independent edit. |
| Accessibility | Note-level VoiceOver, focus restoration and high contrast | Enter, inspect and change a chord without a pointer. Announce pitch, position, length and dynamics. Keep focus after undo. |
| Performance QA | Large-score fixtures, event timing and memory regression checks | Measure a 64-part, 100,000-note fixture on a named reference Mac. Record open time, peak memory, edit latency and underruns across ten cycles. |

## P2 · Advanced proposals

| Area | Proposed capability | Acceptance gate |
| --- | --- | --- |
| Engraving | Independent voices, nested tuplets, grace notes, cross-staff beams, enharmonic spelling and custom slurs | Compare a reference passage in the editor, MusicXML and PDF. Preserve voice assignments and manual spelling after reopening. |
| Parts and printing | Page layout, rehearsal marks, cues, multimeasure rests and transposed part extraction | Produce a conductor PDF and individual parts. Match bar numbers, page turns and sounding pitches across outputs. |
| Studio routing | Multi-output instruments, sidechains, surround buses and external MIDI | Route a drum instrument to independent outputs and duck a bus. Export and verify isolated returns and timing. |
| Picture and game cues | Timecode, picture sync, hit points, alternate sections and synchronized layers | Align a hit point to a chosen frame. Render adjacent loops and verify all layers switch at the same sample. |
| Project portability | Schema migration, asset manifests and library version checks | Open an older project on a second Mac. Preserve its original bytes and report every missing external dependency. |
| Collaboration | Named change sets, concurrent edits and explicit conflict resolution | Merge independent part edits. Require a decision for conflicting edits of the same note and preserve both proposals. |
| Distribution | Signed and notarized builds, upgrade checks and rollback | Launch on a clean supported Mac, open an existing project and confirm a previous build can still read the original file. |

[Quick start](../README.md) · [CLI and MCP](CLI.md) · [Schema](API.md) ·
[Rendering](AUDIO.md) · [Interchange](INTERCHANGE.md) ·
[Examples](../Examples/README.md)
