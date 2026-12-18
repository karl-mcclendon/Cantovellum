import AppKit
import ScoreCore

extension Array where Element == Note {
    var commonMarks: [Articulation] {
        guard let first else { return [] }
        if first.marks.isEmpty { return allSatisfy { $0.marks.isEmpty } ? [.normal] : [] }
        return first.marks.filter { mark in dropFirst().allSatisfy { $0.marks.contains(mark) } }
    }
}

struct EntryConflict {
    enum Choice { case cancel, replace, chord }
    let held: [Note]
    let nextStart: Int?
    let canAdd: Bool

    init(_ track: Track, tick: Int, duration: Int, pitches: Set<Int>) {
        let end = tick + duration
        held = track.notes.filter { $0.start <= tick && $0.start + $0.duration > tick }
        nextStart = track.notes.lazy.map(\.start).filter { $0 > tick && $0 < end }.min()
        canAdd = !pitches.isEmpty && !held.isEmpty && held.allSatisfy { $0.start == tick && !pitches.contains($0.pitch) }
    }

    var exists: Bool { !held.isEmpty || nextStart != nil }

    @MainActor
    func resolve(_ name: String, tick: Int, rest: Bool) -> Choice {
        let alert = NSAlert()
        alert.messageText = "Music already exists in “\(name)”"
        let cut = held.filter { $0.start < tick }.count
        let removed = held.count - cut
        var effects: [String] = []
        if cut > 0 { effects.append("Shorten \(cut) held note\(cut == 1 ? "" : "s") to the insertion point.") }
        if removed > 0 { effects.append("Remove \(removed) note\(removed == 1 ? "" : "s") at this position.") }
        if nextStart != nil { effects.append("Stop the new \(rest ? "rest" : "note") before the next attack.") }
        alert.informativeText = effects.joined(separator: " ")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: held.isEmpty ? "Shorten to Fit" : "Replace").hasDestructiveAction = !held.isEmpty
        if canAdd { alert.addButton(withTitle: "Add to Chord") }
        switch alert.runModal() {
        case .alertSecondButtonReturn: return .replace
        case .alertThirdButtonReturn where canAdd: return .chord
        default: return .cancel
        }
    }
}

extension Workspace {
    static let noteLengths = [1920, 960, 480, 240, 120, 60]
    static let noteLabels = ["Whole", "Half", "Quarter", "Eighth", "16th", "32nd"]

    static func durationName(_ ticks: Int) -> String {
        for (i, length) in noteLengths.enumerated() {
            if ticks == length { return noteLabels[i] }
            if ticks == length * 3 / 2 { return "Dotted " + noteLabels[i].lowercased() }
            if ticks == length * 2 / 3 { return noteLabels[i] + " triplet" }
        }
        return "\(ticks) ticks"
    }

    var correcting: Bool { tool == .pointer && !selectedNoteIDs.isEmpty && stepSource == .off }
    var shownDuration: Int? {
        guard correcting else { return duration }
        let lengths = Set(selectedNotes.map(\.duration))
        return lengths.count == 1 ? lengths.first : nil
    }

    func togglePaletteMark(_ mark: Articulation) {
        if correcting {
            toggleWrittenMark(mark)
        } else if mark == .normal {
            nextMarks = []
        } else if nextMarks.contains(mark) {
            nextMarks.removeAll { $0 == mark }
        } else {
            nextMarks.insert(mark, at: 0)
        }
    }

    func setLength(_ ticks: Int) {
        if correcting {
            editSelectedNotes("Change Duration") { note in
                note.duration = min(score.lengthTicks - note.start, ticks)
            }
        } else {
            duration = ticks
            if stepSource == .off { tool = .pencil }
        }
    }

    func toggleDot() {
        guard let value = shownDuration else { return }
        if Self.noteLengths.contains(value) { setLength(value * 3 / 2) }
        else if let base = Self.noteLengths.first(where: { $0 * 3 / 2 == value }) { setLength(base) }
    }

    func setAccidental(_ value: Int) {
        guard correcting else {
            accidental = accidental == value ? nil : value
            tool = .pencil
            return
        }
        let key = score.keySignature
        editSelectedNotes("Change Accidental") { note in
            let step = key.step(note)
            let pitch = key.naturalPitch(step) + value
            guard (0...127).contains(pitch) else { return }
            note.pitch = pitch
            note.spelling = Pitch.spelling(step: step, alteration: value)
        }
        if let note = selectedNotes.first { audition(note: note) }
    }

    func toggleChord() {
        tool = .pencil
        chord.toggle()
    }

    func placeCaret(at tick: Int) {
        entryTick = min(max(0, tick), score.lengthTicks)
        selectedNoteIDs = []
        restSelected = tool == .pointer
    }

    func stepLetter(_ letter: String, shift: Bool) {
        guard let i = ["c","d","e","f","g","a","b"].firstIndex(of: letter),
              let track = selectedTrack else { return }
        let key = score.keySignature
        let previous = selectedNotes.first ?? track.notes.filter { $0.start < entryTick }.max { $0.start < $1.start }
        let middle: Int
        switch track.clef {
        case .treble: middle = 31
        case .bass: middle = 22
        case .tenor: middle = 26
        case .alto: middle = 28
        }
        let ref = previous.map { key.step($0) } ?? middle
        let step = i + Int((Double(ref - i) / 7).rounded()) * 7
        let pitch = key.naturalPitch(step) + (accidental ?? key.alteration(step))
        guard (0...127).contains(pitch) else { showNotice("Pitch outside the MIDI range."); return }
        let add = chord || shift
        let tick = add ? selectedNotes.first?.start ?? entryTick : entryTick
        write([pitch: 96], at: tick, length: duration, adding: add,
              spelling: accidental.map { Pitch.spelling(step: step, alteration: $0) })
    }

    func write(_ pitches: [Int: Int], at tick: Int, length: Int, adding: Bool = false,
               spelling: String? = nil, step: Bool = false) {
        guard let track = selectedTrack, tick >= 0, length > 0 else { return }
        guard tick < score.lengthTicks else {
            showNotice("End of score. Extend the score to continue.")
            return
        }
        let rest = pitches.isEmpty
        var span = min(score.lengthTicks - tick, length)
        let conflict = EntryConflict(track, tick: tick, duration: span, pitches: Set(pitches.keys))
        if adding, let existing = conflict.held.first(where: { $0.start == tick && pitches[$0.pitch] != nil }) {
            selectNote(existing.id, trackID: track.id)
            audition(note: existing)
            return
        }
        var choice: EntryConflict.Choice = .chord
        if conflict.exists && !(adding && conflict.canAdd) {
            choice = resolveConflict(conflict, track.name, tick, rest)
            guard choice != .cancel else { return }
        }
        if let next = conflict.nextStart { span = next - tick }
        let notes = pitches.sorted { $0.key < $1.key }.map { pitch, velocity in
            var note = Note(pitch: pitch, start: tick, duration: span, velocity: velocity)
            note.spelling = spelling
            note.marks = nextMarks
            return note
        }
        let affected = Set(conflict.held.map(\.id))
        editTrack(track.id, step ? "Step Entry" : rest ? "Insert Rest" : "Write Note", recordPosition: step) { part in
            if choice == .replace {
                part.notes.removeAll { affected.contains($0.id) && $0.start == tick }
                for i in part.notes.indices where affected.contains(part.notes[i].id) {
                    part.notes[i].duration = tick - part.notes[i].start
                    part.notes[i].tieToNext = false
                }
            }
            part.notes.append(contentsOf: notes)
        }
        let ids = Set(notes.map(\.id))
        guard ids.isSubset(of: Set(selectedTrack?.notes.map(\.id) ?? [])) else { return }
        selectedNoteIDs = ids
        restSelected = false
        accidental = nil
        entryTick = adding && conflict.canAdd ? max(tick + span, entryTick) : tick + span
        if step { seek(to: entryTick) }
        else if let note = notes.first { audition(note: note) }
    }

    func writeRest() {
        write([:], at: entryTick, length: duration, step: stepSource != .off)
    }

    func addNoteAtCaret() {
        let pitch = selectedTrack?.notes.first?.pitch ?? 60
        write([pitch: 96], at: entryTick, length: duration, step: stepSource != .off)
    }
}
