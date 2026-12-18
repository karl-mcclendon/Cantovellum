# Expression & Markers

Press ⌘E to open the editor. Play and pause, scrub with the bottom slider,
or click the playhead position to enter an absolute tick. Positions show
bar, beat and tick within the beat. Bars and beats start at 1. Absolute
ticks start at 0, with 480 ticks per quarter note.

## Controllers

Choose a part and a MIDI controller. The menu lists modulation (CC 1),
expression (CC 11) and sustain (CC 64) first. The numbered submenus cover
CC 0–127. A sustain value of 64 or higher holds the pedal down.

Use the bar arrows or horizontal slider to scroll. Zoom sets the number
of visible bars. Click the ruler to seek. **At Playhead** brings the
current position into view and loads the last value there, if one exists.

| Tool | Action |
| --- | --- |
| Move | Click a point to inspect its tick and value. Drag to move it and replace any point at its destination. |
| Pencil | Click to set one point or draw a curve. The stroke replaces events in the covered tick range. |
| Ramp | Drag in either direction to replace the range with evenly spaced changes between two values. |
| Erase | Click a point or drag across a time range to remove its points. |

Grid controls drawing resolution independently of note entry. Each
horizontal step shows the value held until the next event. The inspector
arrows visit the previous or next event on the chosen controller.

For exact entry, type a tick and a value from 0 to 127, then click
**Set Point**. This replaces all events on that controller at that tick.
Entering a different tick adds a point and leaves the previous one
intact. **Delete** removes the event at the specified tick. The last
valid controller tick is one tick before the score ends.

Each drag is one undoable change. Selecting a part here leaves the active
part and note selection in the main editor unchanged.

## Markers

Use [Spotting](GUI.md#sketchbook-and-spotting) for scoring directions
such as “start swell here.” A spot can follow elapsed time or musical
position. Rehearsal markers use musical ticks and appear in exports.

Set the playhead, enter a rehearsal mark or section name and press
Return. Click a flag or its position to seek. **Edit** changes the name
and absolute tick together. Markers can sit at the score end and several
can share a tick. The trash button removes one marker. Use Undo or Redo
in the footer to reverse or reapply edits.
