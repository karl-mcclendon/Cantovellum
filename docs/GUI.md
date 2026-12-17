# Editor integration

Each editor uses a zero-argument SwiftUI view and receives the single shared
`@EnvironmentObject var workspace: Workspace`. Contributing views are
`ScoreView()`, `PianoRollView()`, `InspectorView()`, and `MixerView()`.
The shell owns window controls, menus, transport, overview, editor tabs,
and the inspector toggle. Each editor owns its own internal scrolling.

## Workspace API

The following members belong to `@MainActor final class Workspace: ObservableObject`.
All document mutations pass through one synchronous transaction. Commit
a drag on release so that Undo reverses the entire operation. The workspace
validates edits and updates playback and the document's dirty state.

```swift
@Published private(set) var score: Score
@Published var selectedTrackID: String
@Published var selectedNoteIDs: Set<String>
var selectedTrack: Track? { get }
var selectedNotes: [Note] { get }
@Published private(set) var playhead: Int
@Published private(set) var isPlaying: Bool
@Published var snap: Int = 240
@Published var tool: EditorTool = .pointer
@Published var zoom: Double = 1
@Published var panel: EditorPanel = .score
@Published var showInspector: Bool = true
@Published var showTimeline: Bool = true
@Published var followPlayhead: Bool = true

func edit(_ name: String, recordPosition: Bool = false,
          _ change: (inout Score) -> Void)
func editTrack(_ id: String, _ name: String, recordPosition: Bool = false,
               _ change: (inout Track) -> Void)
func editSelectedNotes(_ name: String, _ change: (inout Note) -> Void)
func selectTrack(_ id: String)
func selectNote(_ id: String, trackID: String, extending: Bool = false)
func addNote(pitch: Int, start: Int, duration: Int? = nil,
             velocity: Int = 96, trackID: String? = nil)
func moveSelectedNotes(ticks: Int, semitones: Int)
func deleteSelection()
func snapped(_ tick: Int) -> Int
func seek(to tick: Int)
func addTrack()
func removeTrack(_ id: String)
func togglePlayback()
func stop()
func report(_ message: String)
```

- `EditorTool` cases are `.pointer`, `.pencil`, and `.eraser`.
- `EditorPanel` cases are `.score`, `.pianoRoll`, and `.mixer`.
- `Color.trackColor(_ index: Int)` uses the zero-based index in the score.
- Selection is confined to the active track. Extending selection toggles a
  note. Select the track before assigning a new set of note IDs.
- Snap is in ticks. Call `snapped(_:)` before adding or moving notes unless
  the requested operation deliberately bypasses the grid.
- The workspace receives all playhead positions in absolute score ticks.
- Use `report(_:)` for errors that require user acknowledgement.

## Plugins

- `workspace.conductor` is the shared playback and audition host.
- The plugin editor registers `workspace.commitPluginEdits: (() -> Bool)?`
  to snapshot open units before saving, switching or closing. Return false
  to cancel the action on snapshot failure.
- The plugin editor registers `workspace.closePluginEditors: (() -> Void)?`
  to close all editors when the score is replaced. Clear these hooks after
  closing the last editor. Automatic reload waits until editors close.
- The inspector receives 280 points of horizontal space.

## Appearance

Use the shared SwiftUI colors `Color.studioBase`, `.studioPanel`,
`.studioRaised`, `.studioLine`, `.studioAccent`, `.studioLoop`,
and `.studioCursor`. Zoom ranges from 0.5 to 2.0.

`workspace.audition(pitch: Int, trackID: String? = nil, velocity: Int = 96)`
previews a key while stopped. Adding or transposing notes auditions automatically.

## Desktop shortcuts

| Keys | Action |
| --- | --- |
| ⌘N / ⌘O | Create or open a score |
| ⇧⌘N | Create a score using the current ensemble |
| ⌘, | Set the title and length |
| ⌘K | Toggle step entry |
| ⌘E | Open [Expression & Markers](COMPOSITION.md) |
| ⌘S / ⇧⌘S | Save or Save As |
| ⇧⌘R | Reload from disk |
| ⇧⌘I | Import MIDI or MusicXML |
| ⌘B | Bounce the full score to WAV |
| ⌘1 / ⌘2 / ⌘3 | Show score, piano roll or mixer |
| ⌘T / ⌘I | Toggle arrangement or inspector |
| ⌘− / ⌘= / ⌘0 | Zoom out, zoom in or restore 100% |
| ⌥⌘N | Add a part |
| ⌘U | Open the selected part’s instrument editor |
| Space / Return | Play or pause / stop and rewind |
| [ / ] | Move back or forward by one bar |
| C / ⌘L | Toggle cycle |
| ⇧⌘L | Cycle the selected notes |
| ⇧⌘F | Follow the playhead |
| V / P / E | Select, draw or erase |
| 1 / 2 / 3 / 4 / 5 / 6 | Set whole, half, quarter, eighth, sixteenth or thirty-second duration |
| ← / → | Move selected notes by one grid step, or by a bar with Shift |
| ↑ / ↓ | Transpose selected notes by semitone, or by octave with Shift |
| ⌘A / ⇧⌘A | Select all notes in the active part or clear selection |
| ⌘X / ⌘C / ⌘V | Cut, copy or paste notes at the playhead |
| ⌘D | Duplicate selected notes immediately after the selection |
| ⌘Z / ⇧⌘Z | Undo or redo one transaction |

The File menu also includes the demo score, recent files, MIDI and
MusicXML export, WAV export of one part and WAV export of a cycle.

## Starting a cue

File → New Score opens an empty piano score with the pencil selected.
File → New Score with Current Ensemble copies the part order and IDs,
sounds, inserts, levels, pan, sends, key, meter, tempo and length. It
resets mute, solo and cycle, and starts without notes, controllers or
markers. The new project has its own ID and revision.

Click the bar count or choose File → Score Settings to retitle the score
and adjust its length. Shortening is rejected if it would drop musical
events. Click KEY in the transport to choose a major or minor tonic.

## Step entry

Press ⌘K or click Step. Use A W S E D F T G Y H U J K to enter a chromatic
octave from C to C. Z and X move the keyboard down and up an octave. R
advances one rest. Set the duration with 1–6 or Grid & Length. Hold notes
together and release all keys to insert a chord and advance one step.
Undo restores the previous insertion point. Esc leaves step mode.

To use a controller, click the arrow beside Step, choose Find MIDI sources,
then select a connected source. One private input port receives note-on
and note-off events from that source. Velocity is preserved. Only the
frontmost editor accepts input. Text fields, other windows and dialogs
do not accept MIDI notes. Switching projects or starting playback turns
step mode off. The app publishes no MIDI source or destination.

## Arrangement and piano roll

Click the ruler to move the playhead. Drag across the arrangement ruler
to enable a cycle on the current grid. Drag within a part lane to select
that part and scrub. Mute and solo buttons apply to playback.

In the piano roll, click a key to audition a pitch. Double-click an empty
cell to add a note, or choose the pencil and drag to set the duration.
With the pointer, drag across empty cells to select multiple notes. Drag
a selected note to move the group, or its right edge to resize. Option
bypasses snapping when moving or resizing. Drag stems in the bottom lane
to change velocity.

## External edits

Opening a score that references Audio Units requires **Trust and Open**.
Review the component identifiers, installed names, parts and presets in the
[Audio Unit confirmation](Plugins.md#reviewing-shared-scores).

A clean score automatically reloads ordinary disk edits without resetting
the playhead. External Audio Unit changes wait for **Review…** in the status
bar. **Trust and Reload** accepts the displayed revision. Cancel leaves
the active score intact. Automatic reload and approval via Review each
create one External Revision action for a clean score with the same ID.
Undo restores the previous music in memory while preserving the latest
revision. Redo returns to the clean disk version. Saving an undo creates
another revision. File → Reload from Disk and replacement by a different
project clear undo history.

Unsaved edits and open plug-in editors defer reload. Save As keeps local
edits in a separate file. Reload from Disk requests confirmation before
discarding unsaved edits. Save checks the disk
version against the last loaded or saved score, then checks its revision
under the project store lock. A conflict leaves the current score untouched.

Open the original project file to update a score accessed through a symbolic
link. Saving through a link is rejected to preserve both the link and the
original file. Save As can write a separate copy at a new path.
