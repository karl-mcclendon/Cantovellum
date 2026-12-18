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
    static let gridLengths = [(1920, "1/1"), (960, "1/2"), (480, "1/4"), (240, "1/8"), (120, "1/16"),
                              (60, "1/32"), (640, "1/2 T"), (320, "1/4 T"), (160, "1/8 T"),
                              (80, "1/16 T"), (40, "1/32 T")]

    var showsWriteToolbox: Bool {
        panel == .score && selectedTrack != nil && (tool == .pencil || stepSource == .keyboard)
    }

    var upcomingMarkings: String {
        guard let first = nextMarks.first else { return "" }
        return nextMarks.count == 1 ? first.title : "\(first.title) +\(nextMarks.count - 1)"
    }

    func exitTool() {
        if tool == .pointer && stepSource == .off { selectedNoteIDs = [] }
        restSelected = false
        chooseTool(.pointer)
    }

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

    var paletteRhythm: StaffRhythm? {
        guard let ticks = shownDuration else { return nil }
        return StaffRhythm.values.first {
            $0.ticks == ticks && $0.dots <= 1 && Self.noteLengths.indices.contains($0.power)
        }
    }

    var isDotted: Bool { paletteRhythm?.dots == 1 }
    var isTriplet: Bool { paletteRhythm?.triplet == true }
    var canToggleDot: Bool { paletteRhythm != nil }
    var canToggleTriplet: Bool { (paletteRhythm?.power ?? 0) > 0 }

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
        guard let rhythm = paletteRhythm else { return }
        let base = Self.noteLengths[rhythm.power]
        setLength(rhythm.dots == 1 ? base : base * 3 / 2)
    }

    func toggleTriplet() {
        guard let rhythm = paletteRhythm, rhythm.power > 0 else { return }
        let base = Self.noteLengths[rhythm.power]
        setLength(rhythm.triplet ? base : base * 2 / 3)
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
        restSelected = tool == .pointer && stepSource == .off
        if stepSource == .keyboard { seek(to: entryTick) }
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
        guard (0...127).contains(pitch) else { showNotice("Pitch outside the supported range of C−1 to G9."); return }
        let add = chord || shift
        let tick = add ? selectedNotes.first?.start ?? entryTick : entryTick
        write([pitch: 96], at: tick, length: duration, adding: add,
              spelling: accidental.map { Pitch.spelling(step: step, alteration: $0) })
    }

    func write(_ pitches: [Int: Int], at tick: Int, length: Int, adding: Bool = false,
               spelling: String? = nil, step: Bool = false) {
        guard let track = selectedTrack, tick >= 0, length > 0 else { return }
        guard tick < score.lengthTicks else {
            showNotice(isPianoSketch ? "End of sketch. Add a bar above the piano to continue."
                                     : "End of score. Extend the score to continue.")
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
