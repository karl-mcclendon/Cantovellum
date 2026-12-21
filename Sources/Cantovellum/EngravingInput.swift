import AppKit
import ScoreCore

struct StaffGuide: Equatable {
    enum Action: Equatable {
        case write, chord, overlap, select, move, resize, map(Articulation)

        var label: String {
            switch self {
            case .write: return "Write"
            case .chord: return "Add to chord"
            case .overlap: return "Overlap…"
            case .select: return "Drag to move"
            case .move: return "Move"
            case .resize: return "Resize"
            case .map(let mark): return "Map " + mark.title
            }
        }
    }

    var row: Int
    var pitch: Int
    var tick: Int
    var duration: Int
    var spelling: String?
    var action: Action = .write
}

struct ScoreGesture {
    enum Action {
        case ruler(Int)
        case marquee(Set<String>)
        case write(StaffGuide)
        case move(StaffTarget, [Note])
        case erase
        case resize(Note)
    }
    let action: Action
    let origin: CGPoint
    let trackID: String?
    var moved = false
    enum Axis { case pitch, time, both }
    var axis: Axis?
}

@MainActor
private enum StaffToolTips {
    static let addPart: NSString = "Add part"
    static let removePart: NSString = "Remove selected part…"
    static let mute: NSString = "Mute"
    static let solo: NSString = "Solo"
    static let partActions: NSString = "Part actions"
    static let resize: NSString = "Drag to change duration"
}

extension StaffCanvas: NSViewToolTipOwner, NoteCanvas {
    func cancelGesture() -> Bool {
        guard drag != nil else { return false }
        gestureOrigin?.restore(in: workspace)
        clearDrag()
        return true
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
              userData data: UnsafeMutableRawPointer?) -> String {
        guard let index = indexAt(point), score.tracks.indices.contains(index) else { return "" }
        let track = score.tracks[index]
        if soundButton(row: staff.rows[index]).contains(CGPoint(x: point.x, y: point.y + offset.y)) {
            let sound = track.currentSound
            let status = sound.unavailable ? " · Missing \(sound.sourceName), playing \(track.fallbackName)" : ""
            return "Instrument Setup · \(sound.name)\(status)"
        }
        let title = "\(track.name) · Double-click to rename"
        guard let hits = track.percussion else { return title }
        return ([title] + hits.map {
            let position = hits.count == 1 ? "Center line" : PercussionHit.positionName($0.position)
            return "\($0.name) · \(position) · \($0.head.rawValue.capitalized)"
        }).joined(separator: "\n")
    }

    func clearGuide() {
        guide = nil
        positionHints = nil
        marquee = nil
        cyclePreview = nil
        erased.removeAll()
        needsDisplay = true
    }

    func clearDrag() {
        drag = nil
        gestureOrigin = nil
        clearGuide()
        window?.invalidateCursorRects(for: self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let region = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                    owner: self, userInfo: nil)
        addTrackingArea(region)
        tracking = region
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        removeAllToolTips()
        let pencil = workspace.tool != .pointer || workspace.stepSource == .keyboard
        let scoreArea = CGRect(x: grid.origin, y: grid.header, width: max(0, bounds.width-grid.origin),
                               height: max(0, bounds.height-grid.header))
        if pencil { addCursorRect(scoreArea, cursor: .crosshair) }
        addCursorRect(CGRect(x: grid.origin, y: 0, width: scoreArea.width, height: grid.header), cursor: .pointingHand)
        if !workspace.isPianoSketch { addPartCursors() }
        if workspace.tool != .eraser, let item = selectedDuration {
            let rect = item.rect.offsetBy(dx: -offset.x, dy: -offset.y)
            if rect.intersects(scoreArea) {
                addCursorRect(rect.intersection(scoreArea), cursor: .resizeLeftRight)
                addToolTip(rect.intersection(scoreArea), owner: StaffToolTips.resize, userData: nil)
            }
        }
    }

    private func addPartCursors() {
        addCursorRect(plusButton, cursor: .pointingHand)
        addCursorRect(minusButton, cursor: .pointingHand)
        addToolTip(plusButton, owner: StaffToolTips.addPart, userData: nil)
        addToolTip(minusButton, owner: StaffToolTips.removePart, userData: nil)
        let visible = bounds.divided(atDistance: grid.header, from: .minYEdge).remainder
        for row in staff.rows where row.bottom > frame.minY + grid.header && row.top < frame.maxY {
            let buttons: [(CGRect, AnyObject)] = [
                (nameButton(row: row), self),
                (button(row: row, slot: 0), StaffToolTips.mute),
                (button(row: row, slot: 1), StaffToolTips.solo),
                (moreButton(row: row), StaffToolTips.partActions),
                (soundButton(row: row), self)
            ]
            for (button, owner) in buttons {
                let rect = button.offsetBy(dx: 0, dy: -offset.y).intersection(visible)
                guard !rect.isEmpty else { continue }
                addCursorRect(rect, cursor: .pointingHand)
                addToolTip(rect, owner: owner, userData: nil)
            }
        }
    }

    private var selectedDuration: (index: Int, note: Note, rect: CGRect)? {
        guard workspace.correcting, workspace.selectedNoteIDs.count == 1,
              let i = score.tracks.firstIndex(where: { $0.id == workspace.selectedTrackID }),
              let note = score.tracks[i].notes.first(where: { workspace.selectedNoteIDs.contains($0.id) }) else { return nil }
        let right = grid.x(note.start + note.duration)
        return (i, note, CGRect(x: right-9, y: staff.rows[i].bottom - 18, width: 18, height: 18))
    }

    private func resizeTarget(at point: CGPoint, row: Int, head: StaffTarget?) -> Note? {
        guard let item = selectedDuration, item.index == row, item.rect.contains(point) else { return nil }
        if !grid.piano, head != nil, point.y < item.rect.midY { return nil }
        return item.note
    }

    private func indexAt(_ point: CGPoint) -> Int? {
        guard point.y >= grid.header else { return nil }
        return staff.rows.firstIndex { $0.top <= point.y + offset.y && $0.bottom > point.y + offset.y }
    }

    private func local(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    private func documentPoint(_ point: CGPoint) -> CGPoint {
        .init(x: point.x + offset.x, y: point.y + offset.y)
    }

    private func hit(_ point: CGPoint, _ index: Int, precise: Bool = false) -> StaffTarget? {
        let near = max(5.0, grid.space * (precise ? 0.8 : 1.08))
        let targets = targets[index] ?? []
        let row = staff.rows[index]
        let position = precise && row.percussion != nil && !row.singleLine ? row.step(point.y, space: grid.space) : nil
        var distance: CGFloat = near * near
        var result: StaffTarget?
        for candidate in targets {
            let dx = (candidate.anchor.x - point.x) * 0.78
            let dy = candidate.anchor.y - point.y
            if let position, row.step(candidate.anchor.y, space: grid.space) != position { continue }
            if precise && abs(dy) >= grid.space * 0.43 { continue }
            if dx*dx + dy*dy <= distance {
                distance = dx*dx + dy*dy
                result = candidate
            }
        }
        return result
    }

    private func onset(_ point: CGPoint, _ index: Int) -> Int {
        if let rest = restTargets[index]?.first(where: { $0.rect.contains(point) }) { return rest.tick }
        return workspace.entryOnset(near: grid.tick(point.x))
    }

    private func noteGuide(_ point: CGPoint, _ index: Int, flags: NSEvent.ModifierFlags) -> StaffGuide? {
        let row = staff.rows[index]
        let step = row.step(point.y, space: grid.space)
        let pitch: Int
        var spelling: String?
        if row.percussion != nil {
            guard let hit = row.hit(at: step) else { return nil }
            pitch = hit.pitch
        } else {
            let natural = grid.key.naturalPitch(step)
            var midi = natural + (workspace.accidental ?? grid.key.alteration(step))
            if flags.contains(.option) { midi += flags.contains(.shift) ? -1 : 1 }
            pitch = min(127, max(0, midi))
            if workspace.accidental != nil, midi == pitch, abs(midi - natural) <= 1 {
                spelling = Pitch.spelling(step: step, alteration: midi - natural)
            }
        }
        let adding = row.percussion != nil || workspace.chord || flags.contains(.shift) && !flags.contains(.option)
        let tick = onset(point, index)
        let span = min(max(1, workspace.duration), grid.length-tick)
        let track = score.tracks[index]
        let conflict = EntryConflict(track, tick: tick, duration: span, pitches: [pitch])
        let stacked = row.percussion != nil && track.notes.contains { $0.start == tick }
        let action: StaffGuide.Action = conflict.exists ? (adding && conflict.canAdd ? .chord : .overlap)
            : (stacked ? .chord : .write)
        return StaffGuide(row: index, pitch: pitch, tick: tick, duration: span, spelling: spelling, action: action)
    }

    override func mouseMoved(with event: NSEvent) {
        guard drag == nil else { return }
        let pt = local(event)
        var preview: StaffGuide?
        var hints: (row: Int, tick: Int)?
        if workspace.stepSource == .off, workspace.tool != .eraser, let i = indexAt(pt),
           pt.x >= grid.origin, pt.x + offset.x < grid.end {
            let pos = documentPoint(pt)
            let pencil = workspace.tool == .pencil || event.modifierFlags.contains(.command)
            let candidate = hit(pos, i, precise: pencil)
            if !workspace.isPianoSketch, workspace.tool == .pointer,
                      let mark = markTargets[i]?.first(where: { $0.rect.contains(pos) }) {
                let note = mark.note
                preview = StaffGuide(row: i, pitch: note.pitch, tick: note.start, duration: note.duration,
                                     spelling: note.spelling, action: .map(mark.mark))
            } else if resizeTarget(at: pos, row: i, head: candidate) != nil {
                preview = nil
            } else if let target = candidate {
                let note = target.note
                preview = StaffGuide(row: i, pitch: note.pitch, tick: target.tick, duration: note.duration,
                                     spelling: note.spelling, action: .select)
            } else if pencil {
                preview = noteGuide(pos, i, flags: event.modifierFlags)
                if preview == nil { hints = (i, onset(pos, i)) }
            }
        }
        if preview != guide || hints?.row != positionHints?.row || hints?.tick != positionHints?.tick {
            guide = preview
            positionHints = hints
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if drag == nil { clearGuide() }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = local(event)
        guard !workspace.isPianoSketch, workspace.loadingProgress == nil, let i = indexAt(point) else { return nil }
        let track = score.tracks[i]
        if point.x < grid.labelWidth { return workspace.partMenu(track) }
        guard point.x >= grid.origin, let target = hit(documentPoint(point), i) else { return nil }
        return workspace.noteMenu(target.note, on: track)
    }

    override func mouseDown(with event: NSEvent) {
        guard workspace.loadingProgress == nil else { return }
        window?.makeFirstResponder(self)
        clearGuide()
        drag = nil
        gestureOrigin = NoteGesture(workspace)
        let pt = local(event)
        let pos = documentPoint(pt)
        if pt.y < grid.header {
            if !workspace.isPianoSketch && plusButton.contains(pt) {
                workspace.addTrack()
            } else if !workspace.isPianoSketch && minusButton.contains(pt) {
                workspace.requestTrackRemoval(workspace.selectedTrackID)
            } else if pt.x >= grid.origin {
                let tick = workspace.snapped(grid.tick(pos.x))
                drag = ScoreGesture(action: .ruler(tick), origin: pos, trackID: nil)
            }
            return
        }
        guard let i = indexAt(pt) else { return }
        let track = score.tracks[i]
        let row = staff.rows[i]
        if pt.x < grid.origin {
            if workspace.isPianoSketch {
                workspace.selectTrack(track.id)
                workspace.selectedNoteIDs = []
                return
            }
            let labelPoint = CGPoint(x: pt.x, y: pos.y)
            if button(row: row, slot: 0).contains(labelPoint) {
                workspace.editTrack(track.id, "Mute Part") { $0.mute.toggle() }
            } else if button(row: row, slot: 1).contains(labelPoint) {
                workspace.editTrack(track.id, "Solo Part") { $0.solo.toggle() }
            } else if moreButton(row: row).contains(labelPoint) {
                workspace.partMenu(track).popUp(positioning: nil, at: pt, in: self)
            } else if soundButton(row: row).contains(labelPoint) {
                workspace.selectTrack(track.id)
                workspace.editSound(trackID: track.id)
            } else {
                workspace.selectTrack(track.id)
                if event.clickCount == 2 { workspace.renameTrack(track) }
                else { workspace.selectedNoteIDs = [] }
            }
            return
        }
        guard pos.x <= grid.end + 6 else { return }
        workspace.selectTrack(track.id)
        if workspace.stepSource == .keyboard {
            workspace.placeCaret(at: onset(pos, i))
            return
        }
        if workspace.tool == .pointer, openArticulation(at: pos, row: i) { return }
        let flags = event.modifierFlags
        let pencil = workspace.tool == .pencil || flags.contains(.command) || event.clickCount == 2
        let candidate = hit(pos, i, precise: pencil)
        let extending = workspace.tool == .pointer && flags.contains(.shift) || flags.contains(.command)
        var gesture: ScoreGesture.Action
        if workspace.tool == .eraser {
            if let candidate { erased.insert(candidate.note.id) }
            gesture = .erase
        } else if let selected = resizeTarget(at: pos, row: i, head: candidate) {
            gesture = .resize(selected)
        } else if let target = candidate {
            let note = target.note
            if workspace.entering {
                workspace.chooseTool(.pointer)
                if !extending { workspace.selectedNoteIDs = [] }
            }
            if extending || !workspace.selectedNoteIDs.contains(note.id) {
                workspace.selectNote(note.id, trackID: track.id, extending: extending)
            }
            guard workspace.selectedNoteIDs.contains(note.id) else { return }
            workspace.entryTick = workspace.phraseRange?.upperBound ?? note.start + note.duration
            workspace.audition(note: note, trackID: track.id)
            gesture = .move(target, workspace.selectedNotes)
        } else if pencil {
            guard let entry = noteGuide(pos, i, flags: flags) else {
                workspace.showNotice("No hit at this position. Choose a named hit or hover over the part name for its positions.")
                return
            }
            guide = entry
            gesture = .write(entry)
        } else {
            if !extending { workspace.selectedNoteIDs = [] }
            gesture = .marquee(workspace.selectedNoteIDs)
        }
        drag = ScoreGesture(action: gesture, origin: pos, trackID: track.id)
        needsDisplay = true
    }

    private func dragDestination(_ target: StaffTarget, group: [Note], index: Int,
                                 delta: CGPoint) -> StaffGuide? {
        let change = Int((-delta.y * 2 / grid.space).rounded())
        let row = staff.rows[index]
        let pitch: Int
        if row.percussion != nil {
            let step = row.step(target.anchor.y, space: grid.space)
            guard group.count == 1 || change == 0, let hit = row.hit(at: step + change) else { return nil }
            pitch = hit.pitch
        } else {
            let step = grid.key.step(target.note)
            let interval = change == 0 ? 0 : grid.key.pitch(step + change) - target.note.pitch
            let minPitch = group.map(\.pitch).min() ?? target.note.pitch
            let maxPitch = group.map(\.pitch).max() ?? target.note.pitch
            pitch = target.note.pitch + max(-minPitch, min(127 - maxPitch, interval))
        }
        let newTick = grid.tick(grid.x(target.tick) + delta.x)
        let offset = abs(delta.x) < 3 ? 0 : workspace.snapped(newTick) - target.tick
        let earliest = group.map(\.start).min() ?? target.note.start
        let latest = group.map { $0.start + $0.duration }.max() ?? target.note.start + target.note.duration
        let ticks = min(grid.length - latest, max(-earliest, offset))
        return StaffGuide(row: index, pitch: pitch, tick: target.note.start + ticks,
                          duration: target.note.duration, spelling: change == 0 ? target.note.spelling : nil,
                          action: .move)
    }

    override func mouseDragged(with event: NSEvent) {
        guard workspace.loadingProgress == nil, let gesture = drag else { return }
        let pt = local(event)
        let pos = documentPoint(pt)
        var delta = CGPoint(x: pos.x - gesture.origin.x, y: pos.y - gesture.origin.y)
        let verticalThreshold = workspace.selectedTrack?.percussion != nil ? min(3, grid.space * 0.45) : 3
        guard gesture.moved || abs(delta.x) >= 3 || abs(delta.y) >= verticalThreshold else { return }
        drag?.moved = true
        if case let .ruler(start) = gesture.action {
            let end = workspace.snapped(grid.tick(pos.x))
            cyclePreview = min(start,end)..<max(start,end)
            needsDisplay = true
            return
        }
        guard let i = score.tracks.firstIndex(where: { $0.id == gesture.trackID }) else { return }
        switch gesture.action {
        case .ruler: break
        case .erase:
            if let hit = hit(pos, i) { erased.insert(hit.note.id) }
        case .write(var entry):
            let finish = grid.tick(pos.x)
            if finish > entry.tick && delta.x > 3 {
                entry.duration = workspace.dragDuration(from: entry.tick, to: finish, original: entry.duration)
            }
            guide = entry
        case .resize(let note):
            let end = grid.tick(grid.x(note.start + note.duration) + delta.x)
            let length = workspace.dragDuration(from: note.start, to: end, original: note.duration)
            guide = StaffGuide(row: i, pitch: note.pitch, tick: note.start, duration: length,
                               spelling: note.spelling, action: .resize)
        case .marquee(let existing):
            let rect = CGRect(x: min(gesture.origin.x, pos.x), y: min(gesture.origin.y, pos.y),
                              width: max(1, abs(delta.x)), height: max(1, abs(delta.y)))
            marquee = rect
            let hits = (targets[i] ?? []).filter { rect.contains($0.anchor) }.map(\.note.id)
            workspace.selectedNoteIDs = existing.union(hits)
        case .move(let target, let group):
            if gesture.axis == nil {
                drag?.axis = abs(delta.x) > abs(delta.y) * 1.35 ? .time : abs(delta.y) > abs(delta.x) * 1.35 ? .pitch : .both
            }
            if drag?.axis == .time { delta.y = 0 }
            if drag?.axis == .pitch { delta.x = 0 }
            guard let next = dragDestination(target, group: group, index: i, delta: delta) else {
                guide = nil
                needsDisplay = true
                return
            }
            if (guide?.pitch ?? target.note.pitch) != next.pitch {
                var moved = target.note
                moved.pitch = next.pitch
                moved.start = next.tick
                workspace.audition(note: moved, trackID: gesture.trackID)
            }
            guide = next
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let gesture = drag else { return }
        drag = nil
        defer { clearDrag() }
        guard workspace.loadingProgress == nil else { return }
        guard gesture.trackID == nil || gesture.trackID == workspace.selectedTrackID else { return }
        switch gesture.action {
        case .ruler(let start):
            if let cyclePreview, !cyclePreview.isEmpty {
                workspace.setCycle(cyclePreview)
            } else {
                workspace.seek(to: start)
            }
        case .marquee:
            if !gesture.moved && workspace.selectedNoteIDs.isEmpty,
               let i = score.tracks.firstIndex(where: { $0.id == gesture.trackID }) {
                workspace.placeCaret(at: onset(gesture.origin, i))
            } else if let end = workspace.phraseRange?.upperBound {
                workspace.entryTick = end
            }
        case .erase:
            if !erased.isEmpty {
                workspace.editTrack(workspace.selectedTrackID, "Erase Notes") { track in
                    track.notes.removeAll { erased.contains($0.id) }
                }
            }
        case .write(let entry):
            let written = workspace.write([entry.pitch: 96], at: entry.tick, length: guide?.duration ?? entry.duration,
                                          adding: entry.action == .chord, spelling: entry.spelling)
            if !written { gestureOrigin?.restore(in: workspace) }
        case .move(let target, let group):
            guard let guide, gesture.moved else {
                if gesture.moved, workspace.selectedTrack?.percussion != nil {
                    workspace.showNotice(group.count > 1 ? "Select one note to change its hit."
                                         : "Drop the note on an assigned percussion position.")
                } else if !gesture.moved && event.modifierFlags.intersection([.shift, .command]).isEmpty {
                    workspace.selectNote(target.note.id, trackID: workspace.selectedTrackID)
                }
                return
            }
            let delta = guide.tick - target.note.start
            if workspace.selectedTrack?.percussion != nil, guide.pitch != target.note.pitch {
                guard let hit = workspace.selectedTrack?.percussionHit(guide.pitch) else { return }
                workspace.moveSelectedHit(to: hit, ticks: delta)
            } else {
                workspace.moveSelectedNotes(ticks: delta, semitones: guide.pitch - target.note.pitch)
            }
        case .resize:
            if let guide { workspace.editSelectedNotes("Resize Note") { $0.duration = guide.duration } }
        }
    }

    func drawGuide(_ pen: StaffInk) {
        let ctx = pen.context
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: CGRect(x: grid.origin, y: grid.header, width: max(0, bounds.width-grid.origin),
                            height: max(0, bounds.height-grid.header)))
        ctx.translateBy(x: -offset.x, y: -offset.y)
        let color = NSColor.selectedInk
        if let selection = marquee {
            pen.fill(selection, color.withAlphaComponent(0.12))
            ctx.setStrokeColor(color.cgColor)
            ctx.stroke(selection, width: 1)
        }
        if !erased.isEmpty {
            for candidate in targets.values.joined() where erased.contains(candidate.note.id) {
                let center = candidate.anchor
                pen.dot(center.x, center.y, grid.space, NSColor.systemRed.withAlphaComponent(0.7))
            }
        }
        let durationInset: CGFloat = grid.piano ? 9 : 4.25
        if let range = workspace.phraseRange, selectedDuration == nil, drag == nil,
           let i = score.tracks.firstIndex(where: { $0.id == workspace.selectedTrackID }) {
            let y = staff.rows[i].bottom - durationInset - 2
            let start = grid.x(range.lowerBound)
            let end = grid.x(range.upperBound)
            pen.line(start, y, end, y, color, 1.6)
            for x in [start, end] { pen.line(x, y - 4, x, y, color, 1.6) }
        }
        if let item = selectedDuration, workspace.tool != .eraser, drag == nil {
            let y = item.rect.maxY - durationInset
            let grip: CGFloat = grid.piano ? 12 : 6.5
            pen.line(grid.x(item.note.start), y, item.rect.midX, y, color, 1.8)
            pen.fill(.init(x: item.rect.midX-3.5, y: y-grip/2, width: 7, height: grip), color, radius: 2)
        }
        if let hint = positionHints, staff.rows.indices.contains(hint.row) {
            let row = staff.rows[hint.row]
            let x = grid.x(hint.tick)
            let rhythm = StaffRhythm.closest(workspace.duration)
            let ink = color.withAlphaComponent(0.42)
            for hit in row.percussion ?? [] {
                let y = row.y(hit.position, space: grid.space)
                pen.ledger(hit.position, x: x, row: row, ink: ink)
                pen.head(rhythm, x: x, y: y, ink: ink, shape: hit.head)
            }
        }
        guard let guide, staff.rows.indices.contains(guide.row) else { return }
        let row = staff.rows[guide.row]
        let s = grid.space
        let x = grid.x(guide.tick)
        let end = grid.x(guide.tick + guide.duration)
        let note = Note(pitch: guide.pitch, spelling: guide.spelling)
        let track = score.tracks[guide.row]
        let hit = track.percussionHit(guide.pitch)
        let step = track.percussionPosition(guide.pitch) ?? grid.key.step(note)
        let y = row.y(step, space: s)
        drawCaption(guide, sound: hit?.name ?? grid.key.name(note), x: x, y: y, pen)
        if guide.action == .select { return }
        if case .map = guide.action { return }
        pen.fill(CGRect(x: x, y: row.top, width: end-x, height: row.bottom-row.top), color.withAlphaComponent(0.065))
        pen.line(x, row.top, x, row.bottom, color.withAlphaComponent(0.58), 0.9)
        let durationY = row.bottom - durationInset
        pen.line(x, durationY, end, durationY, color, 2.5)
        let rhythm = StaffRhythm.closest(guide.duration)
        pen.ledger(step, x: x, row: row, ink: color)
        let direction: CGFloat = step < row.middle || (hit != nil && step == row.middle) ? -1 : 1
        pen.head(rhythm, x: x, y: y, ink: color, selected: true, shape: hit?.head ?? .normal)
        if hit == nil {
            let sign = guide.pitch - grid.key.naturalPitch(step)
            if sign != grid.key.alteration(step) { pen.accidental(sign, x: x-1.42*s, y: y, ink: color) }
        }
        if rhythm.power != 0 {
            let xx = x - direction * 0.58*s
            let tip = y + direction * 3.5*s
            pen.line(xx, hit?.head == .triangle ? y + 0.46*s : y, xx, tip, color, 0.14*s)
            pen.flags(rhythm.flags, x: xx, y: tip, up: direction < 0, ink: color)
        }
        let adjust = hit != nil && step.isMultiple(of: 2) ? s * 0.5 : 0
        pen.dots(rhythm, x: x, y: y-adjust, ink: color)
    }

    private func drawCaption(_ guide: StaffGuide, sound: String, x: CGFloat, y: CGFloat, _ pen: StaffInk) {
        let bar = guide.tick/grid.barTicks + 1
        let beat = (guide.tick % grid.barTicks)/grid.beatTicks + 1
        let offsetTick = guide.tick % grid.beatTicks
        let position = "\(bar).\(beat)" + (offsetTick > 0 ? "+\(offsetTick)" : "")
        let length = Workspace.durationName(guide.duration)
        let action = guide.action == .chord && staff.rows[guide.row].percussion != nil ? "Add hit" : guide.action.label
        let caption = "\(action)  \(sound)    \(position)    \(length)"
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        let w = min((caption as NSString).size(withAttributes: [.font: font]).width + 18,
                    max(18, bounds.width-grid.origin-13))
        let left = max(grid.origin + offset.x + 3, min(x+12, frame.maxX-w-10))
        let top = max(grid.header+offset.y+4, min(y-45, frame.maxY-23))
        pen.fill(.init(x: left, y: top, width: w, height: 21), .selectedInk, radius: 5)
        pen.text(caption, left+w/2, top+10.5, font, .white, limit: w - 16)
    }
}
