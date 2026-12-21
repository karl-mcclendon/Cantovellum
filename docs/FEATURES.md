# Cantovellum feature matrix

The [quick start](../README.md) follows a composer and an agent as they
revise the same passage. The [editor](GUI.md) and [agent](CLI.md) guides
cover each side of that exchange.

For this experimental source release, **P0** identifies the current scope.
**Implemented** means the code path exists. **Partial** indicates a gap
or unverified hardware. **Unavailable** marks a missing feature.
The last column gives acceptance criteria for each reproducible check.

**P1** and **P2** group possible future work by priority. They carry no
release commitments. See the [release guide](RELEASE.md) for build checks.

## P0 · Compose with an agent

| Capability | State and boundary | Acceptance gate |
| --- | --- | --- |
| Brief and Sketchbook | Implemented. Plain text, two piano staves, independent variations and linked uses. | Start with text. Add bass notes, duplicate the sketch, edit the copy and check the first version and score stay intact. |
| [Sketch directions](CLI.md#set-sketch-directions) | Guide the agent’s use of a sketch across the score or only at selected spots and bars. | Set global recurrence, fidelity for bars 11–12 and prominence at a spot in bar 12. Check that CLI and MCP report all three choices at the spot. Verify playback stays unchanged. |
| Spotting | A full-width timeline and editable sheet link timed directions to sketches and score passages. | Capture two spots at one time. Lock one to seconds and change tempo. Check only the musical spot changes elapsed time. Follow a marker from Score and check the correct row opens. |
| Passage links | Implemented. Placement creates notes with fresh IDs and links them to the sketch or spot. | Preview a sketch at a spot without writing notes. Insert it, move a note, follow the link and remove the sketch. The music must stay intact. |
| Agent references | Implemented. A saved reference carries the file, project, revision and active selection. | Send the copied JSON to MCP. Confirm it returns the intended music. Save a new revision and check the old reference reports a conflict. |
| Pending edits | The connected app reports unsaved work and open plug-in editors. Either blocks a matching agent save and prevents automatic replacement. | Make a local edit. Check that `active` omits the reference and `edit` reports a conflict. Save and check the new reference. |
| Sketch variations | `motif.place` selects and varies notes by source ID, retaining links to the original sketch and spot. | Phrase a subset, align its modified attack to a spot and repeat. Check the two passage IDs and unchanged source. |
| Controller curves | `cc.curve` interpolates between ordered points with an optional sampling interval for each segment. | Compare the generated events against a sequence of matching ramps. Each shared anchor appears once. |
| Live previews | The open score shows agent milestones, draft note and controller changes and render progress. | Preview a section, inspect the proposed changes, then dismiss. The saved score, undo history and selection stay intact. |
| Orchestration review | Dry runs and saves check patch pitches and instrument ranges. Proposed analysis also checks overlaps, solo part polyphony and playback mappings. | Give a flute a chord and a mapped drum an unavailable note. Check the warnings by part and confirm the preview leaves the file unchanged. |
| Audition a proposal | [Compare](CLI.md#preview-the-violin-answer) renders the original and proposed music into one clip without saving. | In *Waterside*, leave the first two beats of the violin silent in bar 3. Compare bars 2–4. Verify that the second take delays the answer and the score stays at revision 1. |
| Review the form | [Structure and arrangement](CLI.md#try-another-arrangement) support cuts, repeats and reordered sections in memory. | In the four-bar canon, skip bar 3. Check the new join from bar 2 to bar 4 and verify the saved score still has four bars. |
| Batch operations | Implemented. Ordered edits, dry-run summary, optional full preview and atomic save. `--revision` is required. Optional `--project-id` checks both preview and commit. | Pass the wrong ID at a matching revision. Expect conflict exit 3 on preview and commit. An invalid final operation must leave the file unchanged. |
| External revisions | Implemented. Each detected automatic reload of the same clean score adds a separate undo action. Manual reload and replacement by another project clear undo history. | Save a local edit, then load revision 2 automatically. Undo only the external edit. Check the local edit remains, disk is still at 2, and saving creates revision 3. |
| Compare changes | Implemented. Review text and listen to the original or current score passage or piano sketch. | Move a bass entrance from 00:04 to 00:07 externally. Check the original onset on A, the later onset on B and the restored playhead after stopping. |
| CLI inspection | Implemented. List projects, inspect operations with `schema operations` and read by track or bar. `--compact` replaces AU state with presence flags. | Check `schema note.set` returns an example and the input schema. Read the canon’s echo part in bar 3 and confirm A4 at tick 3840. |
| Bar reads | Implemented. Within each part, notes sort by onset, pitch and ID. CC events sort by tick and controller. `openingControls` reports the last event per controller strictly before the range. | Read part `hn` in bars 24–27 of [Brookwake](../Examples/Brookwake.canto). Verify CC11 enters at 62 from tick 44138 and the first event in the range is at tick 44618. |
| Local MCP | Implemented. Stdio tools share CLI validation. Scores, imports and exports stay inside the root in both sound modes. | Preview a score edit. Reject parent paths, symlinks, hidden project files, mismatched IDs and stale revisions. Reject an export outside the root. |

## P0 · Compose and edit

| Capability | State and boundary | Acceptance gate |
| --- | --- | --- |
| Project time | Implemented. 480 ticks per quarter, one tempo, meter and major or minor key. | At 88 BPM in 6/8, bar 2 begins at tick 1440. Switching between F major and D minor changes spelling without transposing notes. |
| Score Settings | Implemented. Set title and length with `⌘,`. Shrinking cannot discard notes, CC events or markers. | Extend a four-bar score to eight bars. Add a note in bar 8, then verify that shrinking to four bars fails without data loss. |
| Orchestral parts | Implemented. Name, written instrument, clef and playback sound are separate. | Rename Flute to Bob. Move it above Violin and reopen. Verify the names, programs, IDs and notes. Duplicate Bob and check for new part and note IDs. |
| Removal | Implemented. **−** and **Remove Part…** request confirmation by name. | Cancel removal, then remove the last part. Verify Add remains available. Undo once and check the selection, music, controls, mix and sound. |
| Ensemble reuse | Implemented. **New Score with Current Ensemble** and `new --template` copy part IDs, sounds, inserts, mix and musical settings. `new --meter N/D` sets or overrides the meter. | Start a fresh 6/8 score, then reuse its ensemble in 7/8. Expect 1440 and 1680 ticks per bar respectively. Check new score IDs, empty parts and reset mute, solo and cycle. |
| Staff input | Implemented. Scores open in Select. Write accepts clicks or A–G at concert pitch in treble, bass, alto and tenor clefs. | Click a rest, press N, then type C and E. Check both pitches, an advancing caret and a stationary playhead. Esc returns to Select. |
| Rhythm and spelling | Implemented. Grid starts at each bar. Length and dot persist separately from the one-use accidental. | Set 6/8 and D major. On an eighth grid enter a dotted quarter F♮ on bar 2 beat 2. Expect tick 1680 and length 720. Rest one eighth, then enter a quarter F. Expect F♯ at 2640 with one attack across the barline. |
| Chords and correction | Implemented. Shift adds a tone in Write. Select edits individual heads or groups. | At 50% zoom write C, then ⇧D. Click D again and verify two notes remain. Shorten D, undo and redo. C and controller data must stay unchanged. |
| Overlap handling | Implemented for staff and step entry. Replacement can shorten held notes and preserves later attacks. | Insert at tick 240 across a held quarter and an attack at 480. Cancel and check the caret and selection. Repeat with Replace. Both the held and inserted notes should last 240 ticks. |
| Step entry | Implemented. ⌘K enables chromatic computer keyboard input. Release the final key to advance by the chosen duration. | Choose quarter notes on a sixteenth grid. At octave 4, play A and D together. Check C4 and E4 share an onset and the caret advances 480 ticks. Undo to restore both positions. |
| Write toolbox | Staff and Step share duration, dotted or triplet rhythm, grid, rest and persistent markings. Entry uses the mouse and computer keyboard. | Open Write in Score and Sketchbook, switch to Step, then press Esc. Verify the staff regains its full width, duration stays independent of grid and note corrections remain in Edit Notes. |
| Staff rendering | Partial. Continuous staves show rests, chords, dots, beams, ties and articulations. Display approximates irregular timing. | Place a note across a barline. Confirm tied display, one stored note and unchanged ticks after switching views. |
| Note properties and phrases | Press ⌘I to edit pitch, position, length, velocity, multiple marks, ties, slurs and directions. One active slur per part. | Combine Accent and Staccato. Slur two attacks and tie the second to an adjacent identical pitch. Reopen and check both marks, three written notes and two sounding attacks. |
| Piano roll | Implemented. Drag, resize, marquee, velocity, keyboard audition and fine movement. | Option-drag off grid, resize, then adjust velocity. Read back onset, duration and velocity by note ID. |
| Selection and clipboard | Implemented. Select within one part, copy to another, paste at the playhead, duplicate, delete, undo or redo. | Paste a chord into another part. Confirm unique IDs and equal intervals. Undo once to remove the chord. |
| Arrangement | Implemented. Overview, seek, markers, follow, zoom and cycle selection. | Select two notes, cycle them and confirm the range starts at the earliest onset and ends at the last release tick. |

## P0 · Sounds and articulation maps

Use the [sound guide](Plugins.md) for patch capture. Choose a disposable
library for checks that change defaults. The [CLI example](CLI.md#sounds-and-written-marks)
isolates its library in a temporary directory.

| Capability | State and boundary | Acceptance gate |
| --- | --- | --- |
| Instrument Setup | Implemented. **Cantovellum → Instrument Setup…** and **Instruments** work without a selected part. Plug-ins, instruments and palettes share a panel. | With no parts, search by family and choose Flute. Edit and audition a map, save it, then find Flute by the saved sound’s name. Verify the score is unchanged. |
| Palettes | Ordered, named parts from any source. Existing scores retain the assignments they started with. | Run the [instrument workflows](InstrumentWorkflows.md) including repeated parts, versioning and missing plug-ins. |
| Sound assignment | Implemented. Switching sounds preserves the written part, automation, mix and inserts. | Click a staccato dot in Select. Change Length to 30% and use the draft for Bob. Check the written dot and timing, then undo and verify the original map. |
| Patch articulations | Implemented. Each sound lists its techniques independently of written markings. Supported BBCSO patches supply them automatically. | Add an articulation, assign it to a marking and audition. Edit the switch and verify the linked rule updates. Reset the marking and verify the articulation remains available. |
| Note playback | Note Properties edits selected attacks and identifies the first note of a tie. Sound changes offer reassignment for unavailable overrides. | Assign conflicting switches to a chord. Verify the bar and beat, use **Select Chord** and assign one switch. Click a dot to check the override. Change sounds, review affected notes and undo. |
| Library defaults | Implemented. Each instrument can have a default across projects. Each score stores its assigned versions. | Make a saved flute sound the default. Add Flute in a new project and save. Select **Built-in Flute** and click **Make Default**. Remove the saved sound from the library and reopen the score. Verify the first part keeps the saved sound and new flutes use built-in playback. |
| Shared sounds | Implemented. The app, CLI and MCP read and write one library by default. All three honor `CANTOVELLUM_SOUND_LIBRARY`. | Save a flute sound in the app. List it with CLI and MCP. Set a different default via MCP. Add a Flute in the app and CLI and verify both use it. Existing parts keep their versions. |
| Library refresh | Implemented. The app checks for library changes each second and on activation. | Leave an edited draft open. Save a new version via MCP. Verify the library refreshes while the draft and assigned part retain their settings. |
| Isolated sounds | Implemented. MCP `--isolated-sounds` uses `<root>/.cantovellum-sounds.json` even with a shared library override. | Start with an existing root library. Verify its sounds are available in isolated mode. Change a default there and check the shared library is unchanged. |
| Version updates | Implemented. The library keeps the latest version. Compare parts and replace the checked copies in one edit. | Assign v1 to three flutes. Change Staccato locally on one. Save a v2 from another. Review the differing rows, update two parts and verify the third stays at v1. Undo the update and verify the local edit returns. |
| Library conflicts | Implemented. Library and score revisions are independent. | Save v2 externally, then attempt an update using v1. Expect rejection with the library and score unchanged. Reload and check the current revision. |
| Flute templates | Partial. BBCSO Core and Berlin Orchestra Created with Berklee supply suggested techniques. Patch switches need manual verification. | Apply the BBCSO example. Verify Staccatissimo is unverified and playback simulates the dot. Select **Shorten Long instead** and verify 40% length with the dot intact. |
| Patch triggers | Implemented. Keyswitches or CCs with a Normal reset and up to 480 ticks of lead. One switch channel per part. | Configure a known patch. Audition Normal → Staccato → Normal. Seek to each note, cycle and bounce. Check technique order, reset and absence of stray notes. Verify generated switches are absent from MIDI and MusicXML. |
| Collision detection | Implemented. Reserved pitches, switching CCs used by automation and incompatible simultaneous techniques block playback. | Trigger each conflict separately. Check `analyze --playback` for the affected part. Remap the trigger or separate the parts, then render. |
| Missing instruments | Partial. Temporary bypass preserves the patch and map. Sample availability depends on the plug-in. | Open a trusted fixture with an unavailable instrument. Choose **Use Built-in Temporarily**. Verify no switches, retained preset data and audible General MIDI playback. |

## P0 · Perform, mix and render

| Capability | State and boundary | Acceptance gate |
| --- | --- | --- |
| Transport | Implemented. Play, pause, seek, rewind, cycle and audition. Seeking restarts held notes and restores controller values. | Seek into a sustained chord after a CC11 change. Hear the chord at the new expression. Cycle twice without stuck notes. |
| Orchestral preview | Implemented. The 128 macOS General MIDI programs use length, attack and repetition adjustments. Selected strings have a separate pizzicato patch. | Start midway through a Pizzicato direction, then pass Arco. Verify the return to bowed playback. Confirm a single Pizzicato mark affects only one note. |
| Expression & Markers | Implemented. ⌘E opens controller drawing, ramps and rehearsal marks. CLI and MCP accept points and ramps. | Draw a CC11 ramp, inspect its values, then undo in one action. Add a marker and seek from its flag. |
| Combined marks | Implemented. Velocity offsets add. Sampled techniques can replace simulated shortening or repetition. | With the built-in map, apply Staccato and Accent to a 480-tick note at velocity 90. Expect 192 ticks and velocity 108 in playback. With a sampled tremolo switch expect a single attack. |
| Mix | Part gain, pan, mute, solo, ordered inserts and independent post-fader sends. [Auxiliary channels](#auxiliary-channels-and-convolution-reverb) share effects across parts. | Solo a dry hard-left part. Right channel stays silent. Mute the soloist and check both channels. |
| Master meter | Wide windows show sample peaks in dBFS. Bounces report peak level and clipped sample count before encoding. | Play a dry hard-left part and verify only the left meter responds. Render the passage and check `clippedSamples`. |
| Automation | Partial. MIDI CC points persist. Faders, sends and AU parameters have static saved values. | Compare a CC11 swell with a fixed fader after reopening. Verify the CC events in MIDI export. |
| Audio Units | Implemented for installed instruments and stereo effects. Component codes, bypass and available preset data persist. Libraries remain external. | Change an Apple delay preset, save, reopen and bounce. A missing active effect must fail explicitly. Bypass restores rendering. |
| WAV | Stereo 48 kHz, 24-bit PCM. Whole-score renders include instrument release and return tails. One-hour score limit. | Render four dry 4/4 bars at 120 BPM with sends off. Expect 480,000 frames. Enable Symphonic Hall and verify that the file includes its tail. Inspect peaks before delivery because output clips at ±0.99. |
| M4A and MP3 | M4A offers AAC at 256 kbps or 24-bit Apple Lossless. MP3 uses local LAME or FFmpeg at 320 kbps. | Bounce one cycle in each format. Check the codec, stereo channels and frame count after decoding. Compare lossless samples with WAV. |
| Cycle, bars and stem | Implemented. `render --bars A-B` selects inclusive bars and supports `--track`. Both range and cycle renders use pre-roll. A stem includes inserts and send regardless of solo or mute. | Render bar 1 of *Waterside*. Expect 2.4 seconds and 115,200 frames. Inspect the clipping count and verify the saved cycle is unchanged. |

### Auxiliary channels and convolution reverb

The [mixing guide](AUDIO.md#auxiliary-channels) describes the signal path,
factory rooms, controls and bounce options.

| Feature | Behavior | Acceptance check |
| --- | --- | --- |
| Starting mix | New scores have one Symphonic Hall return. Each new part sends to it at −14 dB. Saved aux configurations are preserved. | Verify one send per part. Open a saved Stage and Hall mix and verify both returns and levels. |
| Mixer navigation | Filter by family, find a part by name, number or instrument, and page through strips. Open Part Settings from a strip’s menu. | Open Brookwake at 900 × 580. Check seven strips plus a return and find the basses. |
| Channel meters | Stereo sample peaks after the fader on each part and return, with one-second peak hold. | Hard-pan one part and verify the corresponding meter. Mute it and check the remaining reverb tail on the return. |
| General-purpose returns | Add, rename, move and remove up to eight auxes. The send selector pins one return and shows its dial on each part. | Rename and move a return. Verify sends follow it. Remove it, undo and check the restored settings. |
| Part sends | Adjust each send in dB from the mixer. Send levels follow part inserts, volume, pan, mute and solo. | Drag during playback, undo once, then enter −20 dB in All Sends. Verify the mixer reads −20 dB. |
| Return monitoring | Fader, mute and solo on each return. Solo a part to hear its sends. Solo a return to isolate the processed sound. | Solo one part and one return together. Verify only that part's contribution reaches the output. |
| Factory rooms | Chamber, Stage, Symphonic Hall, Hall and Grand Hall ship with the app and CLI. Stage and Hall preserve four measured paths. | Play a hard-left part through Stage and Hall. Verify energy in both return channels and a silent right channel on the dry stem. |
| Room controls | Select the space and adjust pre-delay, decay, low cut and high cut independently. | Compare a short, bright Stage with a delayed, dark Hall on the same phrase. Reopen and compare the settings. |
| Custom impulses | Import mono, stereo or four-channel WAV and AIFF. The score embeds the converted audio. | Move the source file after saving. Reopen and render the same return. Reject silent, malformed and oversized responses. |
| Shared plug-ins | Each return has ordered Audio Unit effects with editor, preset state, bypass and reload review. Effects Only skips convolution. | Add a delay to an empty return, raise a send and bypass the effect. Check that editing the saved preset externally triggers review. |
| Playback and cache | Note previews, performance and export use the score's routing. Cached instruments stay dry. | Change a send on a cached part without regenerating its instrument audio. Compare the preview and exported routing. |
| Stems | Export the full mix, dry parts, all wet returns or an individual aux, optionally for one part. | With deterministic instruments and no clipping, sum dry and wet. Compare with the mix within 24-bit rounding. |
| Game loops | Continuous reverb across repeats. Range exports warm up for the tail length and write exactly one cycle. | Use a response longer than 32 cycles. Confirm the delayed sound reaches the exported cycle and its frame count is unchanged. |
| CLI and MCP | Inspect auxes, edit sends, apply return operations and select an output bus. Existing plug-in trust rules apply. | Change an aux from a batch, read it back, and render a single return. Check rejection of unknown buses and untrusted effects. |
| Distribution | Bundle the adapted responses, attribution, source links and redistribution terms. | Render with a relocated package and verify all five spaces and the notices are present. |

## P0 · Project files and interchange

| Capability | State and boundary | Acceptance gate |
| --- | --- | --- |
| Native project | Implemented. Schemas 1–5 preserve IDs, revision, mode, markers, cycle and AU state. | Open a schema 1 file without `mode`. Verify major and unchanged bytes. Reject duplicate note IDs, invalid bounds and schema 6 without writing the file. |
| Named percussion | Schema 5 stores the chosen hits and layout with the part. | Split a kit, combine two staves and write simultaneous attacks. Save and reopen. Check named hits, positions and built-in fallback. |
| File upgrades | Saving a pinned sound, playback articulation, explicit spelling, multiple marks, slur endpoint, tie or playing direction requires schema 2. A brief, spot, passage link or extended sketch requires schema 3. Agent directions for a sketch require schema 4. | Save a title change to a schema 1 score. Check it stays at 1. Add two marks to a note, save and check schema 2. Remove the marks and verify schema 2 persists. Save a sketch direction, clear it and reopen. Check schema 4 persists. |
| Safe saves | Implemented. Manual saves check revision and identity under a local lock, reject symbolic link destinations and replace files atomically. | Race two writers at the same revision. Exactly one succeeds. Try saving through a symlink and check the link and target remain unchanged. |
| Crash recovery | Unavailable. Unsaved edits and undo history reside in memory. | Work on a disposable copy. After a forced exit, reopen the last saved revision and verify that it remains readable. |
| Plug-in review | Implemented. Opening a score stops playback without a plug-in prompt. External edits that add or change an unmatched instrument or an insert effect pause automatic reload. | During playback, open a trusted score with an instrument outside the library and an insert. Verify playback stops without a prompt. Assign a saved sound externally and verify automatic reload. Change the insert preset externally. Choose **Review…** and decline. Verify the previous preset remains active. |
| Render permissions | Implemented. Rendering Audio Units requires CLI `--trust-plugins`. MCP only supports a built-in preview of such scores. | Request an AU render from MCP and the shell without trust. Both fail without a WAV. Retry with `builtin` enabled and confirm a new WAV with no score changes. |
| MIDI | Implemented. Import format 0 or 1 with metrical timing. Export format 1. Rescale to 480 ticks per quarter. | Split a two-channel format 0 file, export and reimport. Check pitch, velocity, CC, program, bar count and rounding. Reject SMPTE timing. |
| MusicXML | Implemented for uncompressed partwise and timewise input and partwise concert-pitch output. Grace notes, layout and repeat expansion are omitted. | Import a transposing part with tied notes and multiple voices. Reimport the export and compare concert pitches and durations. |
| Written notation | Implemented for Cantovellum round trips. MIDI uses sequencer metadata. MusicXML distinguishes written ties from automatic barline splits. | Export and reimport Bob playing Flute with D♭, Accent and Staccato, a slur, an explicit tie and Pizzicato followed by Arco. Check the name, instrument, spelling, marks and attack count. |
| Transfer limits | Partial. First tempo, key and meter apply throughout. Other applications may drop custom metadata. | Round-trip D minor through MIDI and MusicXML. Retain the native score for revisions, loops, sound maps and plug-in state. |
| Accessibility | Partial. Keyboard navigation, note labels, menu shortcuts and zoom. End-to-end VoiceOver use needs verification. | Focus the staff and press ⌥→ through a chord. Expect ascending pitches at the same tick. With VoiceOver check the part, pitch, position, length and marks. |
| Local distribution | Implemented. Build an ad hoc signed app and CLI for macOS 27 or later. | Run `make package`, verify the app signature, open a saved score in Finder and query its revision with `dist/canto`. |

## P0 · Verification

Record the revision, macOS and toolchain versions, sound bank or plug-in,
and audio device. Include the [example score](../Examples/README.md),
part and bar numbers when reporting a failure.

| Check | Evidence required |
| --- | --- |
| Automated suite | With `jq` installed, `make check` runs [score and storage](../Tests/ScoreCoreTests), [editing](../Tests/CantovellumTests), [audio](../Tests/OrchestraTests) and [interchange](../Tests/InterchangeTests) checks. |
| CLI and MCP | After `make package`, run `/bin/zsh scripts/cli-smoke.zsh dist/canto` with `jq`. Require clean exit including [sound library checks](../scripts/sound-smoke.zsh). |
| Audio mapping | The [playback checks](../Tests/OrchestraTests/PlaybackPlanTests.swift) use Apple’s sampler for CC switching. Verify audible outer notes, a suppressed middle note and matching frame counts in the live rendering path and offline WAV. |
| BBC Symphony Orchestra | `make check` [detects the instrument](Plugins.md#local-verification). When registered, verify separate hosting, the first attack, fresh export and saved patch restoration. When absent, verify that export reports the missing instrument and writes no WAV. |
| Collaborative editing | Create the [canon](../Examples/canon.json) with the [CLI walkthrough](CLI.md#first-project). Change one velocity by hand and save. Use the saved project ID and revision for an agent edit to another note. Verify both changes after reload, then undo the agent edit and verify the manual change remains. |
| Failed writes | Try malformed input, an existing CLI output path and an unavailable AU. Verify the existing score and output remain byte-identical. |
| Listening | Compare live playback, a mix, a stem and three consecutive cycle repetitions. Check start attacks, release tails, loop clicks and clipping. Log the part and bar of any discrepancy. |

## P1 · Production proposals

| Priority area | Proposed capability | Acceptance gate |
| --- | --- | --- |
| Recovery | Autosave journal and recoverable checkpoints | Terminate during an unsaved edit. Restore the draft separately and verify the last saved revision is intact. |
| Musical time | Tempo curves, meter and key changes, pickup measures | Change 6/8 to 4/4 under a tempo ramp. Verify bar positions, click, WAV frame count and interchange timing. |
| Performance | Separate written rhythm from onset, gate, dynamics and controller curves | Delay a horn entrance and shape expression without moving its printed beat. Reopen and repeat the bounce. |
| Articulation routing | Independent channels and combined techniques within one part | Play a chord with different sampled techniques per note. Check the channel and reset for each attack. |
| Orchestra setup | Transposing instruments, per-player ranges and mapped percussion | Add a B♭ clarinet and mapped percussion. Written D sounds as C. A percussion hit retains its sound and staff position. |
| Arrangement | Named regions and section editing | Move an eight-bar section to a new position. Verify its markers, notes and controller changes stay aligned. |
| Automation and mix | Fader, send and AU automation lanes, per-bus metering and latency compensation | Automate a bus and insert an effect with known latency. Verify aligned impulses and matching live and offline gain changes. |
| AU reliability | Dependency report, substitution and freeze | Open a frozen part with a missing library. Keep its preset, play cached audio and restore editable playback after relinking. |
| Delivery | Batch stems, named cycle exports, configurable tails and loudness report | Export all parts on one common timeline. Verify file duration, channel format and peak report for each. |
| Exchange | Compressed MusicXML, tempo maps and import diagnostics | Read a multipart `.mxl` with unsupported markings. Identify omitted elements by part and measure before saving. |
| Agent review | Scoped permissions and selective reversal of prior edits | Limit an agent to viola bars 5–8. Reject out-of-range operations. Revert one accepted batch without disturbing a later independent edit. |
| Accessibility | Complete keyboard access, focus restoration and high contrast | Enter, inspect and change a chord without a pointer. Announce pitch, position, length and dynamics. Keep focus after undo. |
| Performance QA | Large-score fixtures, event timing and memory regression checks | Measure a 64-part, 100,000-note fixture on a named reference Mac. Record open time, peak memory, edit latency and underruns across ten cycles. |

## P2 · Advanced proposals

| Area | Proposed capability | Acceptance gate |
| --- | --- | --- |
| Engraving | Independent voices, nested tuplets, grace notes, cross-staff beams and per-voice slurs | Compare a reference passage in the editor, MusicXML and PDF. Preserve voice assignments and manual spelling after reopening. |
| Parts and printing | Page layout, rehearsal marks, cues, multimeasure rests and transposed part extraction | Produce a conductor PDF and individual parts. Match bar numbers, page turns and sounding pitches across outputs. |
| Studio routing | Multi-output instruments, sidechains, surround buses and external MIDI | Route a drum instrument to independent outputs and duck a bus. Export and verify isolated returns and timing. |
| Picture and game cues | Timecode, picture sync, hit points, alternate sections and synchronized layers | Align a hit point to a chosen frame. Render adjacent loops and verify all layers switch at the same sample. |
| Project portability | Asset manifests and sample dependency checks | Open an older project on a second Mac. Preserve its original bytes and report every missing external dependency. |
| Collaboration | Named change sets, concurrent edits and explicit conflict resolution | Merge independent part edits. Require a decision for conflicting edits of the same note and preserve both proposals. |
| Distribution | Signed and notarized builds, upgrade checks and rollback | Launch on a clean supported Mac, open an existing project and confirm a previous build can still read the original file. |

[Quick start](../README.md) · [CLI and MCP](CLI.md) · [Schema](API.md) ·
[Rendering](AUDIO.md) · [Interchange](INTERCHANGE.md) ·
[Examples](../Examples/README.md)
