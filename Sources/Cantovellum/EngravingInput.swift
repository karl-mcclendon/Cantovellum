import AppKit
import ScoreCore

struct StaffGuide: Equatable {
    var row: Int
    var pitch: Int
    var tick: Int
    var duration: Int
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
}

extension StaffCanvas {
    func clearGuide() {
        guide = nil
        marquee = nil
        cyclePreview = nil
        erased.removeAll()
        needsDisplay = true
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
        let pencil = workspace.tool != .pointer
        let scoreArea = CGRect(x: grid.origin, y: grid.header, width: max(0, bounds.width-grid.origin),
                               height: max(0, bounds.height-grid.header))
        if pencil { addCursorRect(scoreArea, cursor: .crosshair) }
        addCursorRect(CGRect(x: grid.origin, y: 0, width: scoreArea.width, height: grid.header), cursor: .pointingHand)
        addCursorRect(plusButton, cursor: .pointingHand)
        for row in staff.rows where row.bottom > frame.minY && row.top < frame.maxY {
            for i in 0...1 {
                let rect = button(row: row, slot: i).offsetBy(dx: 0, dy: -offset.y)
                if rect.intersects(bounds) { addCursorRect(rect.intersection(bounds), cursor: .pointingHand) }
            }
        }
        if !pencil, let item = selectedDuration {
            let rect = item.rect.offsetBy(dx: -offset.x, dy: -offset.y)
            if rect.intersects(scoreArea) { addCursorRect(rect.intersection(scoreArea), cursor: .resizeLeftRight) }
        }
    }

    private var selectedDuration: (index: Int, note: Note, rect: CGRect)? {
        guard workspace.selectedNoteIDs.count == 1,
              let i = score.tracks.firstIndex(where: { $0.id == workspace.selectedTrackID }),
              let note = score.tracks[i].notes.first(where: { workspace.selectedNoteIDs.contains($0.id) }) else { return nil }
        let right = grid.cursorX(note.start + note.duration)
        return (i, note, CGRect(x: right-6, y: staff.rows[i].bottom - 15, width: 12, height: 14))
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
        let near = max(4.0, grid.space * (precise ? 0.52 : 1.03))
        let targets = targets[index] ?? []
        var distance: CGFloat = near * near
        var result: StaffTarget?
        for candidate in targets {
            let dx = (candidate.anchor.x - point.x) * 0.78
            let dy = candidate.anchor.y - point.y
            if dx*dx + dy*dy <= distance {
                distance = dx*dx + dy*dy
                result = candidate
            }
        }
        return result
    }

    private func noteGuide(_ point: CGPoint, _ index: Int, flags: NSEvent.ModifierFlags) -> StaffGuide {
        let row = staff.rows[index]
        let step = row.step(point.y, space: grid.space)
        var midi = grid.key.pitch(step)
        if flags.contains(.option) {
            midi += flags.contains(.shift) ? -1 : 1
        }
        let tick = min(workspace.snapped(grid.tick(point.x)), max(0, grid.length - min(grid.length, workspace.snap)))
        return StaffGuide(row: index, pitch: min(127, max(0, midi)), tick: tick,
                          duration: min(max(1, workspace.snap), grid.length-tick))
    }

    override func mouseMoved(with event: NSEvent) {
        guard drag == nil else { return }
        let pt = local(event)
        var preview: StaffGuide?
        if workspace.tool == .pencil, let i = indexAt(pt), pt.x >= grid.origin, pt.x + offset.x < grid.end {
            let pos = documentPoint(pt)
            if hit(pos, i, precise: true) == nil {
                preview = noteGuide(pos, i, flags: event.modifierFlags)
            }
        }
        if preview != guide {
            guide = preview
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if drag == nil { clearGuide() }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        clearGuide()
        drag = nil
        let pt = local(event)
        let pos = documentPoint(pt)
        if pt.y < grid.header {
            if plusButton.contains(pt) {
                workspace.addTrack()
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
            let labelPoint = CGPoint(x: pt.x, y: pos.y)
            if button(row: row, slot: 0).contains(labelPoint) {
                workspace.editTrack(track.id, "Mute Part") { $0.mute.toggle() }
            } else if button(row: row, slot: 1).contains(labelPoint) {
                workspace.editTrack(track.id, "Solo Part") { $0.solo.toggle() }
            } else {
                workspace.selectTrack(track.id)
                if event.clickCount == 2 { workspace.selectedNoteIDs = Set(track.notes.map(\.id)) }
                else { workspace.selectedNoteIDs = [] }
            }
            return
        }
        guard pos.x <= grid.end + 6 else { return }
        workspace.selectTrack(track.id)
        let flags = event.modifierFlags
        let candidate = hit(pos, i, precise: workspace.tool == .pencil)
        let extending = flags.contains(.shift) || flags.contains(.command)
        var gesture: ScoreGesture.Action
        if workspace.tool == .eraser {
            if let candidate { erased.insert(candidate.note.id) }
            gesture = .erase
        } else if workspace.tool == .pointer, let selected = selectedDuration, selected.index == i,
                  selected.rect.contains(pos) {
            gesture = .resize(selected.note)
        } else if let target = candidate {
            let note = target.note
            if extending || !workspace.selectedNoteIDs.contains(note.id) {
                workspace.selectNote(note.id, trackID: track.id, extending: extending)
            }
            guard workspace.selectedNoteIDs.contains(note.id) else { return }
            workspace.audition(pitch: note.pitch, trackID: track.id, velocity: note.velocity)
            gesture = .move(target, workspace.selectedNotes)
        } else if workspace.tool == .pencil || event.clickCount == 2 {
            let entry = noteGuide(pos, i, flags: flags)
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
                                 delta: CGPoint) -> StaffGuide {
        let step = grid.key.step(target.note.pitch)
        let change = Int((-delta.y * 2 / grid.space).rounded())
        let interval = change == 0 ? 0 : grid.key.pitch(step + change) - target.note.pitch
        let minPitch = group.map(\.pitch).min() ?? target.note.pitch
        let maxPitch = group.map(\.pitch).max() ?? target.note.pitch
        let semitones = max(-minPitch, min(127 - maxPitch, interval))
        let newTick = grid.tick(grid.x(target.tick) + delta.x)
        let offset = abs(delta.x) < 3 ? 0 : workspace.snapped(newTick) - target.tick
        let earliest = group.map(\.start).min() ?? target.note.start
        let latest = group.map { $0.start + $0.duration }.max() ?? target.note.start + target.note.duration
        let ticks = min(grid.length - latest, max(-earliest, offset))
        return StaffGuide(row: index, pitch: target.note.pitch + semitones, tick: target.note.start + ticks,
                          duration: target.note.duration)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let gesture = drag else { return }
        let pt = local(event)
        let pos = documentPoint(pt)
        let delta = CGPoint(x: pos.x - gesture.origin.x, y: pos.y - gesture.origin.y)
        guard gesture.moved || abs(delta.x) >= 3 || abs(delta.y) >= 3 else { return }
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
            let finish = workspace.snapped(grid.tick(pos.x))
            entry.duration = min(grid.length-entry.tick, max(workspace.snap, finish-entry.tick))
            guide = entry
        case .resize(let note):
            let end = workspace.snapped(grid.tick(pos.x))
            guide = StaffGuide(row: i, pitch: note.pitch, tick: note.start,
                               duration: min(grid.length - note.start, max(workspace.snap, end-note.start)))
        case .marquee(let existing):
            let rect = CGRect(x: min(gesture.origin.x, pos.x), y: min(gesture.origin.y, pos.y),
                              width: max(1, abs(delta.x)), height: max(1, abs(delta.y)))
            marquee = rect
            let hits = (targets[i] ?? []).filter { rect.contains($0.anchor) }.map(\.note.id)
            workspace.selectedNoteIDs = existing.union(hits)
        case .move(let target, let group):
            let next = dragDestination(target, group: group, index: i, delta: delta)
            if (guide?.pitch ?? target.note.pitch) != next.pitch {
                workspace.audition(pitch: next.pitch, trackID: gesture.trackID, velocity: target.note.velocity)
            }
            guide = next
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let gesture = drag else { return }
        defer {
            drag = nil
            clearGuide()
            window?.invalidateCursorRects(for: self)
        }
        guard gesture.trackID == nil || gesture.trackID == workspace.selectedTrackID else { return }
        switch gesture.action {
        case .ruler(let start):
            if let cyclePreview, !cyclePreview.isEmpty {
                workspace.edit("Set Cycle") {
                    $0.loopStart = cyclePreview.lowerBound
                    $0.loopEnd = cyclePreview.upperBound
                    $0.loopEnabled = true
                }
                workspace.seek(to: cyclePreview.lowerBound)
            } else {
                workspace.seek(to: start)
            }
        case .marquee:
            if !gesture.moved && workspace.selectedNoteIDs.isEmpty {
                workspace.seek(to: workspace.snapped(grid.tick(gesture.origin.x)))
            }
        case .erase:
            if !erased.isEmpty {
                workspace.editTrack(workspace.selectedTrackID, "Erase Notes") { track in
                    track.notes.removeAll { erased.contains($0.id) }
                }
            }
        case .write(let entry):
            workspace.addNote(pitch: entry.pitch, start: entry.tick, duration: guide?.duration ?? entry.duration,
                              trackID: gesture.trackID)
        case .move(let target, _):
            guard let guide, gesture.moved else { return }
            workspace.moveSelectedNotes(ticks: guide.tick - target.note.start, semitones: guide.pitch - target.note.pitch)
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
        if let item = selectedDuration, workspace.tool == .pointer, guide == nil {
            let y = item.rect.midY
            pen.line(grid.x(item.note.start), y, item.rect.midX, y, color, 1.8)
            pen.fill(.init(x: item.rect.midX-2.25, y: y-4.5, width: 4.5, height: 9), color, radius: 1.2)
        }
        guard let guide, staff.rows.indices.contains(guide.row) else { return }
        let row = staff.rows[guide.row]
        let s = grid.space
        let x = grid.x(guide.tick)
        let end = grid.cursorX(guide.tick + guide.duration)
        let step = grid.key.step(guide.pitch)
        let y = row.y(step, space: s)
        let unit = max(1, workspace.snap)
        let count = grid.barTicks / unit
        if count <= 64, grid.barWidth/CGFloat(max(1, count)) > 8 {
            for bar in visibleBars {
                for sub in 0..<count {
                    let xx = grid.x(grid.barTicks*bar + unit*sub)
                    pen.line(xx, row.center-s*3, xx, row.center+s*3, color.withAlphaComponent(0.18), 0.6)
                }
            }
        }
        pen.fill(CGRect(x: x, y: row.top, width: end-x, height: row.bottom-row.top), color.withAlphaComponent(0.065))
        pen.line(x, row.top, x, row.bottom, color.withAlphaComponent(0.58), 0.9)
        pen.line(x, row.bottom-8, end, row.bottom-8, color, 2.5)
        let rhythm = StaffRhythm.closest(guide.duration)
        pen.ledger(step, x: x, row: row, ink: color)
        let direction: CGFloat = step < row.middle ? -1 : 1
        pen.head(rhythm, x: x, y: y, ink: color, selected: true)
        let sign = guide.pitch - grid.key.naturalPitch(step)
        if sign != grid.key.alteration(step) { pen.accidental(sign, x: x-1.42*s, y: y, ink: color) }
        if rhythm.power != 0 {
            let xx = x - direction * 0.58*s
            let tip = y + direction * 3.5*s
            pen.line(xx, y, xx, tip, color, 0.14*s)
            pen.flags(rhythm.flags, x: xx, y: tip, up: direction < 0, ink: color)
        }
        pen.dots(rhythm, x: x, y: y, ink: color)
        let bar = guide.tick/grid.barTicks + 1
        let beat = (guide.tick % grid.barTicks)/grid.beatTicks + 1
        let caption = "\(grid.key.name(guide.pitch))   \(bar) · \(beat)"
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        let w = (caption as NSString).size(withAttributes: [.font: font]).width + 18
        let left = min(x+12, frame.maxX-w-10)
        let top = max(grid.header+offset.y+4, min(y-37, frame.maxY-23))
        pen.fill(.init(x: left, y: top, width: w, height: 21), color, radius: 5)
        pen.text(caption, left+w/2, top+10.5, font, .white)
    }
}
