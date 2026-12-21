import AppKit
import ScoreCore

struct NoteOnset: Hashable {
    let tick: Int
    let pitch: Int

    init(_ note: Note) {
        tick = note.start
        pitch = note.pitch
    }
}

struct NoteStroke: Equatable {
    let start: Int
    var ids: Set<String>
}

@MainActor
protocol NoteCanvas: AnyObject {
    func cancelGesture() -> Bool
}

struct NoteGesture {
    let cursor: Workspace.EditCursor
    let tool: EditorTool
    let step: StepSource
    let accidental: Int?
    let chord: Bool

    @MainActor
    init(_ w: Workspace) {
        cursor = w.editCursor
        tool = w.tool
        step = w.stepSource
        accidental = w.accidental
        chord = w.chord
    }

    @MainActor
    func restore(in w: Workspace) {
        w.setInput(tool: tool, step: step)
        w.restoreCursor(cursor)
        w.accidental = accidental
        w.chord = chord
    }
}

extension Workspace {
    var entering: Bool { tool == .pencil || stepSource == .keyboard }
    var stepSuspended: Bool { stepSource == .keyboard && (isPlaying || isLoading || isPreviewing) }

    func position(_ tick: Int) -> String {
        guard tick < score.lengthTicks else { return "End" }
        let beat = Score.ppq * 4 / score.denominator
        let unit = tick % beat
        let place = "\(tick / score.ticksPerBar + 1).\(tick % score.ticksPerBar / beat + 1)"
        return unit == 0 ? place : place + "+\(unit)t"
    }

    var entryDescription: String {
        let mode = stepSuspended ? "Step suspended" : stepSource == .keyboard ? "Step" : "Write"
        let pitch = selectedNotes.map { selectedTrack?.percussionHit($0.pitch)?.name ?? score.keySignature.name($0) }.joined(separator: ", ")
        return [selectedTrack?.name, mode, pitch, "Next \(position(entryTick))", Self.durationName(duration)]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    var noteSelectionTitle: String {
        if selectedNoteIDs.count == 1, let track = selectedTrack, track.percussion != nil,
           let note = selectedNotes.first, let hit = track.percussionHit(note.pitch) { return hit.name }
        return "\(selectedNoteIDs.count) selected"
    }

    var phraseRange: Range<Int>? {
        if entering {
            guard let start = entryRun.first?.start, start < entryTick else { return nil }
            return start..<entryTick
        }
        guard !selectedNoteIDs.isEmpty else { return nil }
        let notes = selectedNotes
        guard let start = notes.map(\.start).min(), let end = notes.map({ $0.start + $0.duration }).max() else { return nil }
        return start..<end
    }

    var auditionRange: Range<Int> {
        if let phraseRange { return phraseRange }
        let start = entryTick == score.lengthTicks ? score.lengthTicks - score.ticksPerBar : entryTick
        return start..<min(score.lengthTicks, start + score.ticksPerBar)
    }

    var auditionTitle: String {
        if isPreviewing { return "Stop preview" }
        if phraseRange == nil { return "Hear bar" }
        return entering ? "Hear entry" : "Hear selection"
    }

    func hearPhrase() {
        if isPreviewing { stopPreview(); return }
        let range = auditionRange
        listen(to: score, from: range.lowerBound, to: range.upperBound)
    }

    func setInput(tool next: EditorTool, step: StepSource) {
        stepChord = StepChord()
        let writing = next == .pencil || step == .keyboard
        if writing && !entering {
            if let end = phraseRange?.upperBound { entryTick = end }
            selectedNoteIDs = []
            entryRun = []
        } else if !writing && entering {
            if !entryRun.isEmpty { selectedNoteIDs = Set(entryRun.flatMap(\.ids)) }
            entryRun = []
        }
        stepSource = step
        tool = next
        restSelected = false
    }

    func noteEntered(at tick: Int, end: Int, ids: Set<String>, adding: Bool) {
        if entering {
            if adding, entryRun.last?.start == tick {
                entryRun[entryRun.count - 1].ids.formUnion(ids)
            } else {
                if tick != entryTick { entryRun = [] }
                entryRun.append(NoteStroke(start: tick, ids: ids))
            }
        }
        selectedNoteIDs = ids
        restSelected = false
        entryTick = adding ? max(end, entryTick) : end
    }

    func deleteAtCursor() {
        guard entering else { deleteSelection(); return }
        guard !stepSuspended, let stroke = entryRun.last else { return }
        stepChord = StepChord()
        if !stroke.ids.isEmpty {
            editTrack(selectedTrackID, "Remove Entry") { track in
                track.notes.removeAll { stroke.ids.contains($0.id) }
            }
            guard selectedTrack?.notes.contains(where: { stroke.ids.contains($0.id) }) == false else { return }
        }
        entryRun.removeLast()
        entryTick = stroke.start
        selectedNoteIDs = entryRun.last?.ids ?? []
    }

    func selectAllNotes() {
        chooseTool(.pointer)
        selectedNoteIDs = Set(selectedTrack?.notes.map(\.id) ?? [])
        if let end = phraseRange?.upperBound { entryTick = end }
    }

    func navigateNote(forward: Bool, extending: Bool = false) {
        guard let track = selectedTrack, !track.notes.isEmpty else { return }
        chooseTool(.pointer)
        let notes = track.notes.sorted { ($0.start, $0.pitch, $0.id) < ($1.start, $1.pitch, $1.id) }
        let selected = notes.indices.filter { selectedNoteIDs.contains(notes[$0].id) }
        let previous = extending ? navigationAnchor : nil
        let moving = previous.flatMap { anchor in notes.firstIndex { $0.id == anchor.moving } }
        let target: Int
        if let current = moving ?? (forward ? selected.last : selected.first) {
            let next = current + (forward ? 1 : -1)
            target = !extending && !notes.indices.contains(next) ? current : next
        } else if forward {
            target = notes.firstIndex { $0.start >= entryTick } ?? notes.count - 1
        } else {
            target = notes.lastIndex { $0.start < entryTick } ?? 0
        }
        guard notes.indices.contains(target) else { return }
        let fixed = previous.flatMap { anchor in notes.firstIndex { $0.id == anchor.fixed } }
        let anchor = extending ? fixed ?? (forward ? selected.first : selected.last) ?? target : target
        selectedNoteIDs = Set(notes[min(target,anchor)...max(target,anchor)].map(\.id))
        navigationAnchor = (notes[anchor].id, notes[target].id)
        entryTick = phraseRange?.upperBound ?? entryTick
        audition(note: notes[target])
    }

    func nudge(horizontal x: Int, vertical y: Int, large: Bool) {
        guard !stepSuspended else { return }
        let delta = x * (large ? score.ticksPerBar : snap)
        if correcting {
            moveSelectedNotes(ticks: delta, semitones: y * (large ? 12 : 1))
        } else if x != 0 {
            placeCaret(at: entryTick + delta)
        }
    }
}
