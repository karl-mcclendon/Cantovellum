# Editor guide

Scores open in **Select**. The writing caret marks the next insertion.
The playhead marks where playback and paste begin. Click a rest to place
the caret or the ruler to seek. Writing a melody leaves the playhead in
place. Step entry moves both positions together.

## Starting a cue

**⌘N** starts a piano score. **⇧⌘N** reuses the current part order, IDs,
names, clefs, sounds, inserts, mix, tempo, meter, key and length. It creates
a new project and clears notes, controllers, markers, phrase templates,
mute, solo and cycle.

Click **Tempo**, **Meter** or **Key** in the transport to change it for the
whole score. Click the bar count or press **⌘,** to set the title and
length. Shortening the score cannot discard musical events.

Instruments load in the background when you open a score. You can edit
while they load. If you press **Play** before they're ready, the editor
dims and shows the current part and progress. Playback starts automatically
when ready. Choose **Cancel** or press **Esc** to return to editing without
starting playback.

## Write on the staff

1. Click a rest and choose **Write here** or press **N**. With nothing
   selected, choosing a duration also starts Write.
2. Choose **1–6** for whole, half, quarter, eighth, sixteenth or
   thirty-second notes. Press **.** to add or remove a duration dot.
   The dot stays active until cleared or a base duration is chosen.
3. Hover to check pitch, position, length and possible overlap. Click to
   write or type **A–G** at the caret. Letters follow the key and choose
   a nearby octave. The caret advances by the entered duration.
4. Press **0** or click **Rest** to advance through silence. At the end of
   the score, extend it with **⌘,** to keep writing.

**Grid** sets the spacing for snapped positions within each bar. Changing
it leaves the duration and existing notes unchanged. For example, a dotted
quarter on an eighth grid advances three divisions.

**♭**, **♮** and **♯** apply to the next note in Write. For a relative
change, **⌥**-click raises the in-key pitch one semitone and **⇧⌥**-click
lowers it. Enter a name like `Db4` in the inspector to keep that spelling
across key changes. A pitch change clears the previous spelling.

**⇧** plus a letter adds a tone to the selected note's onset. **⇧**-click
at an existing onset to add a pitch there. **Chord** keeps this behavior
active until toggled off or you leave Write. Clicking an existing notehead
selects and auditions it.

If entry overlaps music, review the proposed change. **Replace** shortens
held notes at the insertion point and removes attacks there. A later attack
limits the new duration. **Shorten to Fit** preserves that later attack.
**Add to Chord** is available for distinct pitches sharing the same start.
**Cancel** leaves the music intact.

## Correct a note or phrase

Press **Esc** to return to Select. Click one notehead, **⇧**-click to
toggle additional notes, or drag a selection rectangle within one part.
The palette reads **Selected** when it edits those notes. **Next** applies
to future entries in Write or Step.

- Start a drag vertically to change pitch or horizontally to move in time.
  A diagonal drag can change both. With one note selected, drag the blue
  handle below the staff to change length. **Delete** leaves silence.
- Use the inspector (**⌘I**) for pitch, position, length and velocity.
  Bar and beat start at 1. Ticks start at 0, with 480 per quarter.
- Use **Marks** in the palette or **Markings** in the inspector. **On This
  Sound** groups markings associated with the current patch. Other choices
  are grouped by technique or instrument family. In Write and Step, the
  palette applies to new notes until you change it.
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

Use **Add part** or **⌥⌘N** to choose an instrument. Double-click a part
name to rename it. The row menu includes **Duplicate Part** and **Remove
Part…**. The **−** beside Add removes the selected part after confirmation.
**⌘Z** restores its position, music, selection and settings. You can remove
the last part and add another.

Choose **Cantovellum → Instrument Setup…** or click **Sounds** in the
toolbar to [set up sounds](Plugins.md) across projects. The left pane
lists instruments by family and shows their defaults. Search by instrument,
family or saved sound. You can audition and save sounds with no parts in
the score.

In the inspector, **Instrument** changes the written instrument, default
clef and sound. Existing pitches stay at concert pitch. **Sound** changes
playback while keeping the name, clef, notes, marks, controllers, mix and
inserts. Choose **Configure Part Sound…** from **Edit** or the **Sound**
menu, or click the sound name beside a staff. The waveform button beside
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
or keep them for reuse with the original sound. The inspector shows the
saved name and the written rule used during fallback. **⌘Z** restores
the previous sound and note choices together.

## Step entry

Press **⌘K** or click **Step**. Use **A W S E D F T G Y H U J K** to enter
a chromatic octave from C to C. **Z** and **X** lower and raise the octave.
**R** advances one rest. Set duration with **1–6**. Hold notes together and
release the final key to insert a chord and advance by the chosen duration.
Undo restores the previous insertion point. **Esc** leaves Step.

For a controller, click the arrow beside **Step**, choose **Find MIDI
sources** and select one device. A private Core MIDI port receives notes
and velocities while the main editor has focus. Text fields, other windows
and dialogs suspend input. Switching projects or starting playback exits
Step. The app publishes no MIDI source or destination. Physical controller
input remains unverified.

## Arrangement and piano roll

Press **⌘T** to show the arrangement. Drag across the score or arrangement
ruler to set a cycle. Drag within a part lane to select the part and scrub.
Mute and solo affect playback.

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
The mixer remembers its inspector visibility separately from the editors.

The destination above the strips starts at **A1 Symphonic Hall**. Selecting
another destination shows its send on every part and pins its return on
the right. A **+N** badge counts the part's other active sends. Click it
or use **… → All Sends** to adjust them together in one panel.

Drag a dial vertically and hold **Shift** for finer control. Click any
value to type it. Pan accepts `L 20`, `R 20` or signed values from −100 to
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
| ⇧⌘I / ⌘B | Import MIDI or MusicXML, or bounce the full score to WAV |
| ⌘1 / ⌘2 / ⌘3 | Score, Piano Roll or Mixer |
| ⌘T / ⌘I | Toggle arrangement or inspector |
| ⌘− / ⌘= / ⌘0 | Zoom out, zoom in or restore 100% |
| Space / Return | Play or pause, or stop and rewind |
| [ / ] | Move back or forward by one bar |
| ⌘L / ⇧⌘L / ⇧⌘F | Toggle cycle, cycle selected notes or follow playhead |
| V / N or P | Select or Write |
| E / C in Select | Erase or toggle cycle. In staff Write these letters enter pitches. |
| 1–6 / . / 0 in Write | Choose duration, toggle the dot or advance a rest |
| ⌥← / ⌥→ | Visit the previous or next note with the score focused |
| ← / → | Move selection by a grid step, or a bar with Shift |
| ↑ / ↓ | Transpose by semitone, or octave with Shift |
| ⌘A / ⇧⌘A | Select all notes in the active part or clear selection |
| ⌘X / ⌘C / ⌘V | Cut, copy or paste notes at the playhead |
| ⌘D | Duplicate notes immediately after the selection |
| ⌘Z / ⇧⌘Z | Undo or redo |

The File menu also includes the demo, recent files, MIDI and MusicXML
export and WAV export of a selected part or the cycle.

## External edits

Save manually. There is no crash recovery. Keep a copy for older builds
before using [schema 2 features](API.md). Opening a score stops playback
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
Each editor owns its scrolling. The inspector occupies 280 points. Zoom
ranges from 50% to 200%. Use the [shared palette](../Sources/Cantovellum/Palette.swift)
for studio colors.

Commit a drag on release as one validated edit. Keep selection within the
active part. Use absolute ticks for the caret and playhead. The undo snapshot
includes selection and caret. Step entry also records the playhead. The
[plug-in editor](../Sources/Cantovellum/PluginEditors.swift) captures open
units before a save or document replacement. A failed capture can cancel
the action. Close the affected part's editors before changing its sound.
