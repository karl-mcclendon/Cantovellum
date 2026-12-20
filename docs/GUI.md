# Composing with an agent in the editor

You and your agent share a saved `.canto` score. Use the editor to write
music, mark a passage for the agent and listen to the changes. You can
edit the agent’s notes with the same tools you use for your own.

## Share a passage

[Connect your agent](../README.md#connect-your-agent), close any plug-in
editors and save with **⌘S**. Select a phrase in Score or Piano Roll,
then press **⇧⌘C** (**Compose → Copy Reference**). Paste the reference
into the agent conversation with a musical request.

> Use this phrase as the start of a duet. Let the viola answer the
> clarinet one bar later. Keep the clarinet as written and let me hear
> both lines before you save.

You can also share a [brief, sketch or spot](#sketchbook-and-spotting).
**Copy Reference** follows the visible editor. In Spotting it targets the
selected row. **Compose → Copy Selection Reference** targets the notes
selected in Score or Piano Roll. The app prompts you to save if needed.

The reference includes a readable label and a JSON line for an
[agent read](CLI.md#composing-together). An agent can also find the
current score and selection through [`canto active`](CLI.md#start-with-a-saved-project)
when the score is saved and current. MCP can only access scores directly
in the configured folder.

## Review a draft and continue writing

Watch the strip above the status bar for progress and proposed changes.
Click the timeline in **Agent draft** to inspect each part. Red shows
previous notes and blue shows proposed notes. Controller lanes show
changes to expression and other curves. A preview leaves the score,
selection and undo history intact. **×** hides the update while work continues.

Ask the agent for an [A/B clip](CLI.md#listen-and-compare) to hear the
proposal before saving. Ask for another version or tell it which to save.

After the app [reloads the saved score](#external-edits), click the
revision number to review the changes. The score and piano-roll rulers
highlight affected bars. Choose a passage or changed sketch and press
**Listen to Changes**. Switch between **A · Original** and **B · Current**
to restart the excerpt. **Stop** restores the playhead.

Use **Undo** to restore the previous version or keep editing the new one.
Each automatic reload of the same score adds one undo step. Save your
edits and copy a fresh reference for the next variation.

## Starting a cue

**⌘N** starts a piano score. **⇧⌘N** reuses the current part order, IDs,
names, clefs, sounds, inserts, mix, tempo, meter, key and length. It creates
a new project and clears notes, controllers, markers, brief, sketches,
spots, passage links, mute, solo and cycle.

Click **Tempo**, **Meter** or **Key** in the transport to change it for the
whole score. Click the bar count or press **⌘,** to set the title and
length. Shortening the score cannot discard musical events.

Instruments load in the background when you open a score. You can edit
while they load. If you press **Play** before they're ready, the editor
dims and shows the current part and progress. Playback starts automatically
when ready. Choose **Cancel** or press **Esc** to return to editing without
starting playback.

## Sketchbook and Spotting

**Brief** (⌘6) holds the direction for the whole score. Describe what the
audience should hear or what to avoid. The sidebar opens sketches and spots.
All three editors accept plain text without a category or required tags.

In **Sketchbook** (⌘4), click **+** or press **⌃⌘N**. Type the idea, write
on either piano staff, or do both. Click a clef to switch staves without
moving the insertion point. The active clef turns blue. The sketch uses
the score's tempo, meter and key. Adjust the bar count above the piano.
**Audition** plays the sketch alone. **Duplicate** creates an independent
variation.

To delete a sketch, click **Delete…** beside its title or choose
**Compose → Delete Sketch…**. You can also right-click any sketch in the
Sketchbook or Brief sidebar and choose **Delete Sketch…**. Confirm the
name before deleting. Notes already in the score and spotting directions
stay in place. Press **⌘Z** to restore the sketch and its links.

### Give a sketch direction

Click **Direction…** beside the sketch name. Choose **Whole score** if
the idea can appear anywhere, or **Local only** to reserve it for selected
spots or bars. If you leave the location empty, the agent gets a
request to check with you before using the sketch.

Choose how prominent the idea should be, how closely the agent should
follow it and how often it should appear. Leave any field at **Agent
decides**. **Add location** lets you change individual settings for a
spot or a range of score bars. A spot without an end marks an entrance.
Use a span for **Continuous**.

For example, set a theme to **Subtle** and **Occasional** across the score.
Choose **Faithful** for bars 8–10, then **Dominant** for a door opening in
bar 9. The preview for that spot combines all three choices. Use **Withhold**
for bars 1–7 to keep the theme out of the opening.

**Apply** saves the direction in one undoable edit. **Reset defaults**
keeps the locations. **Unset** clears the entire direction on Apply.
Deleting a spot removes its directions. The app asks for confirmation
when that affects a sketch. Directions guide the agent through the
[CLI and MCP](CLI.md#set-sketch-directions). They leave existing notes,
playback and manual insertion unchanged.

### Work with spots

**Spotting** (⌘5 or ⇧⌘P) shows the score timeline above a chronological
sheet. In Score, Piano Roll or Spotting, press **⇧⌘M** during playback to
capture the playhead and type “Wait for the glance. Start the swell here.”
The new row gets focus and playback continues. The name is optional.

Select a row by its number or edit the direction without moving the
playhead. Click a timestamp or a timeline marker to seek. Outside a text
field, use **↑** and **↓** to select adjacent spots, including ones at the
same time. **Return** focuses the direction and **Esc** leaves the editor.
The markers in Score and Piano Roll also open the sheet.

Click the music note or lock beside a timestamp to change the start,
add an end or switch timing. Musical positions follow tempo changes.
Locked positions keep the same elapsed time, even beyond the score.
**Listen in Score** plays the surrounding music.

Choose a sketch in the **Sketch** column and use **Try Sketch** to hear
it over the score. From Sketchbook, **Try at** plays over the chosen spot.
**Insert…** copies notes from both staves to a part at the spot or score playhead.
Changing the sketch or moving the spot later leaves those notes in place.

To work in the other direction, select notes in one part and choose
**Compose → Save Selection as Sketch**. To associate an existing variation,
select the passage and link it from the sketch or spot. Follow a link to
select the actual notes. Removing a link keeps the music intact.

## Write on the staff

Scores open in **Select**. The blue caret marks where you write or paste.
The red playhead marks where you listen. Click empty space in a part to
place the caret. Click the ruler to move the playhead. **⌘**-click empty
space to insert one note and stay in Select.

1. Press **N** for **Write**. After selecting notes, Write starts at the
   end of the selection. After **Delete**, it starts where the selection began.
2. Choose **1–6** for whole, half, quarter, eighth, sixteenth or
   thirty-second notes. **7** toggles a dot and **8** toggles a triplet
   for half notes through thirty-seconds. Choosing a base duration clears
   either modifier. **Next note** and **Selected** show what will change.
3. Hover over the staff to see pitch and position. Click to write, drag to
   set length, or type **A–G**. Letters follow the key signature and choose
   the nearest octave. **⇧** plus a letter adds a tone to the last onset.
4. Press **0** to advance a rest without removing music. **Delete** backs
   up one entry, including all tones of a chord. At the end of the score,
   extend it with **⌘,** to keep writing.
5. Press **⇧Space** to hear the phrase. **V** selects the whole run for
   correction. Switch between **Select**, **Write** and **Step** in the
   same row. Open **Markings** for the optional writing inspector.

**Grid** sets the spacing for snapped positions within each bar. Changing
it leaves the duration and existing notes unchanged. In Score and Piano Roll,
drag right in Write or resize a note to choose a plain or dotted length.
The preview shows the duration before you release the mouse. A dotted
eighth is available even on a **1/8** grid. To place triplets with the mouse,
choose the matching **T** grid, such as **1/8 T**.

**♭**, **♮** and **♯** apply to the next note in Write. For a relative
change, **⌥**-click raises the in-key pitch one semitone and **⇧⌥**-click
lowers it. Enter a name like `Db4` in **Note Properties** to keep that spelling
across key changes. A pitch change clears the previous spelling.

In Write, **⇧**-click at an existing onset to add a pitch there.
**Chord** stays active until toggled off or you leave Write. Clicking
an existing notehead selects and auditions it.

If entry overlaps music, review the proposed change. **Replace** shortens
held notes at the insertion point and removes attacks there. A later attack
limits the new duration. **Shorten to Fit** preserves that later attack.
**Add to Chord** is available for distinct pitches sharing the same start.
**Cancel** leaves the music intact. A pitch can start only once at a given
tick in a part during entry.

## Correct a note or phrase

Press **V** to select the phrase you just wrote. Click a notehead,
**⇧**-click or **⌘**-click to toggle notes, or drag a box within a part.
**⌥←** and **⌥→** select adjacent notes. Hold **⇧** to extend or shrink
the selection. Use the duration row or **Edit Notes** to change it.
**Esc** cancels a drag, audition or held chord first. Otherwise it returns
to Select, then clears the selection.

- Start a drag vertically to change pitch or horizontally to move in time.
  A diagonal drag can change both. With one note selected, drag the blue
  handle below the staff to change length. **Delete** leaves silence.
- In Score or Piano Roll, select notes and press **⌘I** or right-click a
  note and choose **Note Properties…** for pitch, position, length and velocity.
  Right-clicking a note in a selection keeps the whole selection.
  Bar and beat start at 1. Ticks start at 0, with 480 per quarter.
- Use **Markings** in **Edit Notes** or **Note Properties**. **On This
  Sound** groups markings associated with the current patch. Other choices
  are grouped by technique or instrument family.
- In the writing inspector, click a section heading below the six quick
  markings to expand or collapse it. You can keep several sections open
  together. Score and Sketchbook remember the open sections for the session.
  Click a marking to toggle it for the selected notes or, in Write or
  Step, for upcoming notes. **Clear** removes all active markings.
  Collapsing a section keeps its markings active.
- Select several notes to combine markings such as **Accent** and
  **Spiccato**. A check means every selected note has that marking.
  Choose it again to remove it, or use **Clear Marks** to remove all
  written markings while keeping directions, ties and slurs.
- **Legato** prints a text instruction. Use **Slur** for a phrase.
  Trills show **tr**, **tr H.T.** for a minor second (half step), or
  **tr W.T.** for a major second (whole step).
- In Select, click a symbol or text direction on the staff to open its
  [playback map](Plugins.md). **Part Sound** shows the selected note’s
  override alongside the written rule. The override takes precedence.
- To change just the sound, select one or more notes and choose a patch
  technique under **Articulation**. **As written** restores playback from
  the markings. On a tied continuation, **Select First Note** selects
  the attack that controls playback for the entire tie.
- A chord shares one switch on the part’s MIDI channel. If an edit
  requests incompatible switches, the alert gives the bar and beat.
  Choose **Select Chord**, then assign one articulation to those notes.
  The rejected edit leaves the score unchanged.
- For a **Tie**, select the first of two adjacent notes of the same pitch.
  They sound as one attack. Clear the second note’s override before
  tying. For ties in older scores, **Clear Inactive Override** removes
  an override from a continuation. A single note crossing a barline
  displays a tie automatically.
- For a **Slur**, select notes at two or more onsets. The span includes
  intervening notes and keeps separate attacks. Slurs apply across the
  part, one active span at a time.
- **Direction → Pizzicato** lasts until **Arco**. Use **Markings →
  Pizzicato** for one note. **Direction → None** removes a direction at
  the start of the selection.

## Parts and sounds

Click **+** beside **Parts** or press **⌥⌘N** to choose an instrument.
Click a part name to select it, or double-click to rename it. **M** mutes
the part and **S** solos it. Click the sound below the name to configure
it. Hover over either name to see the full text.

The **…** menu includes **Duplicate Part** and **Remove Part…**. The **−**
beside **+** removes the selected part after confirmation. **⌘Z** restores
its position, music, selection and settings. You can remove the last part
and add another.

Choose **Cantovellum → Instrument Setup…** or click **Sounds** in the
toolbar to [set up sounds](Plugins.md) across projects. The left pane
lists instruments by family and shows their defaults. Search by instrument,
family or saved sound. You can audition and save sounds with no parts in
the score.

Choose **… → Part Settings…** on the staff, beside the Piano Roll part
picker or on a mixer strip. **Edit → Part Settings…** opens the same
controls for the selected part. **Instrument** changes the written
instrument, default clef and sound. Existing pitches stay at concert pitch.
Choose **Clef** to change only the staff clef. **Sound** changes
playback while keeping the name, clef, notes, marks, controllers, mix and
inserts. **Configure Part Sound…** is also available in the **Edit** and
**Sound** menus. The waveform button beside
**Markings** opens the selected note’s mapping.

In **Part Sound** and **Instrument Setup**, pause playback and click or
drag across the piano keys to hear the selected sound and articulation.
**Written Markings** plays the selected rule. The keyboard shows the
[note range and reserved switches](Plugins.md#try-a-sound) for the draft.
In **Part Sound**, choose **Apply to Part** to use the previewed sound
on this part or **Cancel** to keep the current sound. If you see
**Review Updates…**, choose
[which parts to update](Plugins.md#save-and-compare-versions).

If a sound change makes overrides unavailable, review the affected pitches,
bars and beats. Choose a replacement, clear the overrides with **As written**,
or keep them for reuse with the original sound. **Note Properties** shows the
saved name and the written rule used during fallback. **⌘Z** restores
the previous sound and note choices together.

## Step entry

Press **⌘K** or choose **Step**. Click the staff or piano roll to place the
caret. Use **A W S E D F T G Y H U J K** for the chromatic octave from C
to C. **Z** and **X** lower and raise the octave. **0** or **R** advances
a rest. Release the last held key to insert a chord and advance once.
Undo restores the previous insertion point. **N** returns to letter entry.

Playback suspends Step. Pause to resume at the same caret and octave.
Seeking, changing parts or losing focus cancels an unfinished chord.

## Listen while editing

**Space** plays or pauses. Press `,` or `<` to jump to the start of the
current bar and `.` or `>` to jump to its end. From a barline, each press
moves one full bar in that direction. With Cycle off, jumping to the final
barline stops playback. Use `[` and `]` to move one bar at the same beat.

**Return** stops at the beginning. The next play includes the opening
once before repeating a later cycle, without changing the saved cycle.

**⇧Space** plays the blue bracket once with the audible parts, ignoring
cycle. In Select, the bracket spans the first onset through the last
release. In Write or Step, it spans the current entry through the caret.
With no phrase, hear up to one bar from the caret. Playback returns to the
original position, paused. **Space** or **Esc** returns early.

Try it in [Waterside](../Examples/Waterside.canto). Select the first four
violin notes of bar 3. Press **⇧Space**, then **Delete** and **N 4 A C D C**.
Press **⇧Space** again to hear the replacement. Press **V**, then **↑**
to transpose the four notes. **⌘Z** undoes the transposition.

## Arrangement and piano roll

Press **⌘T** to show the arrangement. Drag across the score, piano roll or
arrangement ruler to set a cycle. Drag within a part lane to select the
part and scrub. Mute and solo affect playback.

To play an opening once, set a cycle that starts after the first tick and
choose **Transport → Play Intro Before Cycle**. You can also Control-click
the cycle button. Enabling this while stopped rewinds to the beginning.
Press **Space** to play. Only the highlighted range repeats. **Return**
rewinds to the intro. The score saves this setting.

In **Piano Roll** (**⌘2**), click a key to audition a pitch. Double-click
an empty cell to add a note or drag in Write to set its duration. In Select,
drag across empty cells to select notes. Drag a note to move the group or
its right edge to resize. **⌥** bypasses snapping for moves and resizes.
Drag stems in the bottom lane to change velocity.

## Mixer

Press **⌘3** to open the mixer. Scroll horizontally or use the arrows to
page through the parts. **All parts** filters by family. **Find part**
accepts a name, instrument or part number. Select a part by its name.

The destination above the strips starts at **A1 Symphonic Hall**. Selecting
another destination shows its send on every part and pins its return on
the right. A **+N** badge counts the part's other active sends. Click it
or use **… → All Sends** to adjust them together in one panel.

Drag a dial vertically and hold **Shift** for finer control. Click any
value to type it. Levels accept dB or a percentage such as `84%` and
display in dB. Pan accepts `L 20`, `R 20` or signed values from −100 to
100. Enter `C` or `0` to center it. Type `-inf` to turn off a send.
The bars next to each fader show left and right levels with a one-second
peak hold. **M** mutes a channel and **S** solos it.

**FX** opens a channel's insert chain. **Add Aux** adds a shared return.
Use **Choose room** or **Edit room** to rename the return, choose a space
or import an impulse. Pre-delay, decay, low cut and high cut take effect
when you release the dial. The **…** menu contains channel actions,
including individual bounces. **⌘B** opens a bounce panel with mix,
dry, wet and individual return outputs. See the
[mixing guide](AUDIO.md#auxiliary-channels) for routing and game loops.

## Desktop shortcuts

| Keys | Action |
| --- | --- |
| ⌘N / ⇧⌘N / ⌘O | New score, new with current ensemble or open |
| ⌘, / ⌥⌘N | Score Settings or Add Part |
| ⌘K / ⌘E / ⌘U | Step input, [Expression & Markers](COMPOSITION.md) or the selected Audio Unit instrument editor |
| ⌘S / ⇧⌘S / ⇧⌘R | Save, Save As or Reload from Disk |
| ⇧⌘I / ⌘B | Import MIDI or MusicXML, or open Bounce Audio |
| ⌘1 / ⌘2 / ⌘3 | Score, Piano Roll or Mixer |
| ⌘4 / ⌘5 / ⌘6 | Sketchbook, Spotting or Brief |
| ⌃⌘N / ⇧⌘K | New sketch or save selected notes as a sketch |
| ⇧⌘P / ⇧⌘M | Open Spotting or add a spot at the playhead |
| ↑ / ↓ in Spotting | Select the previous or next spot without seeking |
| Return / Esc in Spotting | Start or finish editing a direction |
| ⇧⌘C | Copy the current reference for an agent |
| ⌘T / ⌘I | Toggle arrangement or open Note Properties for the selection |
| ⌘− / ⌘= / ⌘0 | Zoom out, zoom in or restore 100% |
| Space / Return | Play or pause, or stop and rewind outside Spotting |
| ⇧Space | Hear the selection, current entry or one bar, then return |
| `,` / `.` or `<` / `>` | Jump to the previous or next barline |
| `[` / `]` | Move back or forward one bar at the same beat |
| ⌘L / ⇧⌘L / ⇧⌘F | Toggle cycle, cycle the phrase or follow playhead |
| V / N or P | Select or Write |
| E in Select | Erase. In Write, E enters a pitch. |
| 1–6 / 7 / 8 / 0 | Choose duration, dot, triplet or rest |
| ⌥← / ⌥→ | Select the adjacent note. Hold Shift to extend or shrink |
| ← / → | Move selection by a grid step, or a bar with Shift |
| ↑ / ↓ | Transpose by semitone, or octave with Shift |
| ⌘A / ⇧⌘A | Select all notes in the active part or clear selection |
| ⌘X / ⌘C / ⌘V | Cut, copy or paste notes at the caret |
| ⌘D | Duplicate notes immediately after the selection |
| ⌘Z / ⇧⌘Z | Undo or redo |

**File → Bounce Audio** (⌘B) opens the save dialog. Choose a
[format](AUDIO.md#bounce-formats), output bus and optionally **Cycle only**.
The filename extension follows the format. The first bounce defaults to
WAV. The app remembers the last choice until you quit. **Bounce Cycle**
and **Bounce Selected Part** use the same format choices.

## External edits

Save manually. There is no crash recovery. Keep a copy for older builds
before using [features from schemas 2–4](API.md). Opening a score stops playback
without a plug-in prompt. Use only trusted scores and plug-ins.

A clean score reloads ordinary disk edits without rewinding, including
instruments that [match the Sound Library](Plugins.md#reviewing-shared-scores).
If an external edit adds or changes an unmatched instrument or an insert
effect, click **Review…** in the status bar. **Trust and Reload** accepts
the displayed revision. Cancel keeps the active score.

Each automatic or approved reload of the same clean project adds one undo
step. Undo restores the previous music and keeps the latest revision number.
Redo returns to the disk version. Saving the restored music creates another
revision. Manual reload and a different project ID clear undo history.

Unsaved changes and open plug-in editors defer reload. Save checks the disk
contents, project ID and revision. A conflict leaves the current score
untouched. Use **Save As** for a separate copy. **Reload from Disk** requests
confirmation before discarding edits. Open the original file to update a
score accessed through a symbolic link. Saving through a link fails.

## Editor integration

The [main window](../Sources/Cantovellum/Transport.swift) supplies one
[shared workspace](../Sources/Cantovellum/Workspace.swift) to the editors.
The writing inspector takes staff space only when requested. Each editor
owns its scrolling. Zoom ranges from 50% to 200%. Use the
[shared palette](../Sources/Cantovellum/Palette.swift) for studio colors.

Commit a drag on release as one validated edit. Keep selection within the
active part. Use absolute ticks for the caret and playhead. The undo snapshot
includes the selection, caret and current run of entries. The
[plug-in editor](../Sources/Cantovellum/PluginEditors.swift) captures open
units before a save or document replacement. A failed capture can cancel
the action. Close the affected part's editors before changing its sound.
