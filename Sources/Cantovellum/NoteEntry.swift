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
    let hits: [PercussionHit]?

    init(_ track: Track, tick: Int, duration: Int, pitches: Set<Int>) {
        let end = tick + duration
        hits = track.percussion
        let voices = track.percussion == nil ? track.notes : track.notes.filter { pitches.contains($0.pitch) }
        held = voices.filter { $0.start <= tick && $0.start + $0.duration > tick }
        nextStart = voices.lazy.map(\.start).filter { $0 > tick && $0 < end }.min()
        canAdd = !pitches.isEmpty && !held.isEmpty && held.allSatisfy { $0.start == tick && !pitches.contains($0.pitch) }
    }

    var exists: Bool { !held.isEmpty || nextStart != nil }

    @MainActor
    func resolve(_ name: String, tick: Int, key: KeySignature) -> Choice {
        let alert = NSAlert()
        alert.messageText = "Music already exists in “\(name)”"
        func names(_ notes: [Note]) -> String {
            let pitches = notes.prefix(6).map { note in
                hits?.first { $0.pitch == note.pitch }?.name ?? key.name(note)
            }.joined(separator: ", ")
            return notes.count > 6 ? "\(pitches) and \(notes.count - 6) more" : pitches
        }
        let sustained = held.filter { $0.start < tick }
        let attacks = held.filter { $0.start == tick }
        var effects: [String] = []
        if !sustained.isEmpty { effects.append("Replace shortens \(names(sustained)) to the insertion point.") }
        if !attacks.isEmpty { effects.append("Replace removes \(names(attacks)) at this position.") }
        if canAdd { effects.append("Add to Chord keeps all existing pitches.") }
        if let nextStart { effects.append("The new entry will last \(nextStart - tick) ticks, ending at the next note.") }
        alert.informativeText = effects.joined(separator: "\n")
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
        writingInspector && panel == .score && selectedTrack != nil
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
        guard let ticks = shownDuration, let rhythm = StaffRhythm.byLength[ticks],
              rhythm.dots <= 1, Self.noteLengths.indices.contains(rhythm.power) else { return nil }
        return rhythm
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
        guard selectedTrack?.percussion == nil else { return }
        guard correcting else {
            accidental = accidental == value ? nil : value
            chooseTool(.pencil)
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
        if !entering { chooseTool(.pencil) }
        chord.toggle()
    }

    private static let dragLengths = noteLengths.flatMap { [$0, $0 * 3 / 2] }

    func dragDuration(from start: Int, to end: Int, original: Int) -> Int {
        let available = score.lengthTicks - start
        guard available > 0 else { return 0 }
        let target = min(available, max(1, end - start))
        let step = max(1, snap)
        let bar = score.ticksPerBar
        let offset = start % bar
        let firstGrid = min(step - offset % step, bar - offset)
        var best = max(firstGrid, snapped(end) - start)
        for length in Self.dragLengths + [original] where length > 0 && length <= available {
            let distance = abs(length - target)
            let closest = abs(best - target)
            if distance < closest || (distance == closest && length > best) { best = length }
        }
        return best
    }

    func entryOnset(near tick: Int) -> Int {
        let onset = snapped(tick)
        guard onset == score.lengthTicks else { return onset }
        let bar = score.ticksPerBar
        let step = max(1, snap)
        return score.lengthTicks - bar + (bar - 1) / step * step
    }

    func placeCaret(at tick: Int) {
        entryTick = min(max(0, tick), score.lengthTicks)
        selectedNoteIDs = []
        restSelected = tool == .pointer && stepSource == .off
        stepChord = StepChord()
        entryRun = []
    }

    func stepLetter(_ letter: String, shift: Bool) {
        guard let i = ["c","d","e","f","g","a","b"].firstIndex(of: letter),
              let track = selectedTrack else { return }
        if track.percussion != nil {
            writingInspector = true
            showNotice("Choose a named hit or press ⌘K for step entry.")
            return
        }
        let key = score.keySignature
        if !entering { chooseTool(.pencil) }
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
        let target = add ? selectedNotes.first : nil
        write([pitch: 96], at: target?.start ?? entryTick, length: target?.duration ?? duration, adding: add,
              spelling: accidental.map { Pitch.spelling(step: step, alteration: $0) })
    }

    @discardableResult
    func write(_ pitches: [Int: Int], at tick: Int, length: Int, adding: Bool = false,
               spelling: String? = nil, step: Bool = false) -> Bool {
        guard let track = selectedTrack, tick >= 0, length > 0, !stepSuspended else { return false }
        guard tick < score.lengthTicks else {
            showNotice(isPianoSketch ? "End of sketch. Add a bar above the piano to continue."
                                     : "End of score. Extend the score to continue.")
            return false
        }
        var span = min(score.lengthTicks - tick, length)
        if pitches.isEmpty {
            noteEntered(at: tick, end: tick + span, ids: [], adding: false)
            return true
        }
        if track.percussion != nil, let missing = pitches.keys.first(where: { track.percussionHit($0) == nil }) {
            showNotice("Key \(missing) is outside \(track.name). Choose an assigned hit.")
            return false
        }
        let conflict = EntryConflict(track, tick: tick, duration: span, pitches: Set(pitches.keys))
        if let existing = conflict.held.first(where: { $0.start == tick && pitches[$0.pitch] != nil }) {
            showNotice("\(track.percussionHit(existing.pitch)?.name ?? "That pitch") already starts here.")
            audition(note: existing)
            return false
        }
        var choice: EntryConflict.Choice = .chord
        if conflict.exists && !(adding && conflict.canAdd) {
            choice = resolveConflict(conflict, track.name, tick, score.keySignature)
            guard choice != .cancel else { return false }
        }
        if let next = conflict.nextStart { span = next - tick }
        let notes = pitches.sorted { $0.key < $1.key }.map { pitch, velocity in
            var note = Note(pitch: pitch, start: tick, duration: span, velocity: velocity)
            note.spelling = track.percussion == nil ? spelling : nil
            note.marks = nextMarks
            return note
        }
        let affected = Set(conflict.held.map(\.id))
        editTrack(track.id, step ? "Step Entry" : "Write Note") { part in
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
        guard ids.isSubset(of: Set(selectedTrack?.notes.map(\.id) ?? [])) else { return false }
        accidental = nil
        let stacked = track.percussion != nil && track.notes.contains { $0.start == tick }
        noteEntered(at: tick, end: tick + span, ids: ids, adding: stacked || (choice == .chord && conflict.canAdd))
        if !step, let note = notes.first { audition(note: note) }
        return true
    }

    func writeRest() {
        guard !correcting, !stepSuspended else { return }
        if !entering { chooseTool(.pencil) }
        stepChord = StepChord()
        write([:], at: entryTick, length: duration, step: stepSource != .off)
    }

    func addNoteAtCaret() {
        if let hits = selectedTrack?.percussion {
            guard hits.count == 1, let hit = hits.first else {
                if panel == .score { writingInspector = true }
                showNotice(panel == .score ? "Choose a sound in Hits." : "Click a named hit row to write.")
                return
            }
            writeHit(hit)
            return
        }
        let pitch = selectedTrack?.notes.first?.pitch ?? 60
        write([pitch: 96], at: entryTick, length: duration, step: stepSource != .off)
    }

    @discardableResult
    func writeHit(_ hit: PercussionHit, adding: Bool = false) -> Bool {
        guard let track = selectedTrack, track.percussion?.contains(hit) == true, !stepSuspended else { return false }
        if !entering { chooseTool(.pencil) }
        let target = adding || chord ? selectedNotes.first : nil
        return write([hit.pitch: 96], at: target?.start ?? entryTick, length: duration, adding: true,
                     step: stepSource == .keyboard)
    }

    func moveSelectedHit(to hit: PercussionHit, ticks: Int = 0) {
        guard let track = selectedTrack, track.percussion?.contains(hit) == true,
              selectedNoteIDs.count == 1, let note = selectedNotes.first else { return }
        let offset = min(score.lengthTicks - note.start - note.duration, max(-note.start, ticks))
        editSelectedNotes("Change Percussion Hit") {
            $0.start += offset
            $0.pitch = hit.pitch
            $0.spelling = nil
        }
        if let changed = selectedNotes.first, changed.pitch == hit.pitch, changed.pitch != note.pitch {
            audition(note: changed)
        }
    }
}
