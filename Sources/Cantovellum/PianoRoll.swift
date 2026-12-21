import AppKit
import ScoreCore
import SwiftUI

struct PianoRollView: View {
    @EnvironmentObject private var w: Workspace
    @State private var spots = SpottingGeometry()

    var body: some View {
        VStack(spacing: 0) {
            if let part = w.selectedTrack {
                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Picker("Part", selection: $w.selectedTrackID) {
                            ForEach(w.score.tracks) { track in Text(track.name).tag(track.id) }
                        }
                        .controlSize(.small)
                        Button {
                            w.partMenu(part).popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
                        } label: {
                            Image(systemName: "ellipsis.circle").frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Part actions")
                        .help("Part actions")
                    }
                    .frame(width: 250, alignment: .leading)
                    Spacer(minLength: 0)
                    Text(part.percussion == nil ? "⌘-click to add   ·   Drag edges to resize   ·   Drag stems for velocity" :
                         "⌘-click to add   ·   Drag between rows to change a hit   ·   Drag edges to resize")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Color.studioPanel)
                if w.showsSpotMarkers { SpottingLane(geometry: spots) }
                RollSurface(spots: spots)
            } else {
                ContentUnavailableView {
                    Label("No parts", systemImage: "pianokeys")
                } actions: {
                    Button("Add Part", action: w.addTrack)
                }
            }
        }
    }
}

private struct RollSurface: NSViewRepresentable {
    @EnvironmentObject private var workspace: Workspace
    let spots: SpottingGeometry

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.horizontalScrollElasticity = .none
        scroll.verticalScrollElasticity = .none
        let canvas = RollCanvas()
        canvas.spots = spots
        scroll.documentView = canvas
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(canvas, selector: #selector(RollCanvas.didScroll),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        (scroll.documentView as? RollCanvas)?.update(workspace)
    }
}

@MainActor
final class RollCanvas: NSView, NoteCanvas {
    var spots: SpottingGeometry?
    private enum Mode {
        case seek, audition, draw, move, resize, marquee, velocity, erase
    }

    private var hits: [PercussionHit]?
    private var keyWidth: CGFloat { hits == nil ? 60 : 150 }
    private let ruler: CGFloat = 24
    private let lane: CGFloat = 58
    private var row: CGFloat { hits == nil ? 16 : 28 }
    private var scale: CGFloat = 0.2
    private var lastTick = -1
    private var trackID = ""
    private var dragMode: Mode?
    private var gestureOrigin: NoteGesture?
    private var adding = false
    private var cyclePreview: Range<Int>?
    private var lastCaret = -1
    private var lastAnnouncement: String?
    private var start = NSPoint.zero
    private var point = NSPoint.zero
    private var original: Set<String> = []
    private var anchorNote: Note?
    private var anchorPitch: Int?
    private var tracking: NSTrackingArea?
    private var hover: NSPoint?
    private var workspace: Workspace?
    private var partColor: NSColor = .systemBlue
    private var lastSize = NSSize.zero
    private var dragOffset = 0
    private var dragInterval = 0
    private var dragHit: PercussionHit?
    private var top: CGFloat { visibleRect.minY + ruler }
    private var bottom: CGFloat { visibleRect.maxY - lane }
    private var left: CGFloat { visibleRect.minX + keyWidth }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func update(_ workspace: Workspace) {
        self.workspace = workspace
        if workspace.loadingProgress != nil || workspace.selectedTrackID != trackID { clearDrag() }
        guard let track = workspace.selectedTrack, let scroll = enclosingScrollView else { return }
        let size = scroll.contentSize
        let layout = track.percussion?.sorted { $0.position > $1.position }
        let recenter = trackID != track.id || lastSize.width <= keyWidth || hits != layout
        if hits != layout {
            clearDrag()
            hover = nil
            hits = layout
        }
        let ratio = CGFloat(workspace.zoom) * 96 / CGFloat(Score.ppq)
        let focus = (visibleRect.midX - keyWidth) / scale
        let changedZoom = ratio != scale
        trackID = track.id
        scale = ratio
        lastSize = size
        let color = Color.trackColor(workspace.score.tracks.firstIndex(where: { $0.id == track.id }) ?? 0)
        partColor = NSColor(color)
        let width = max(size.width, keyWidth + CGFloat(workspace.score.lengthTicks) * scale)
        let height = ruler + row * CGFloat(hits?.count ?? 128) + lane
        let newSize = NSSize(width: width, height: max(height, size.height))
        if frame.size != newSize { setFrameSize(newSize) }
        if recenter {
            let pitch = workspace.selectedNotes.first?.pitch ?? track.notes.first?.pitch ?? hits?.first?.pitch ?? 60
            let target = workspace.entering || workspace.restSelected ? workspace.entryTick : workspace.phraseRange?.lowerBound ?? workspace.playhead
            let x = CGFloat(target) * scale - size.width * 0.15
            self.scroll(NSPoint(x: max(0, x), y: max(0, yAt(pitch) - max(300, size.height) / 2)))
        } else if changedZoom {
            self.scroll(NSPoint(x: max(0, xAt(Int(focus)) - size.width / 2), y: visibleRect.minY))
        } else if dragMode == nil && lastCaret != workspace.entryTick && !workspace.isPlaying {
            let x = xAt(workspace.entryTick)
            let y = workspace.selectedNotes.first.map { yAt($0.pitch) }
            let dx = x < left || x > visibleRect.maxX - 8 ? max(0, x - size.width * 0.25) : visibleRect.minX
            let dy = y.map { $0 < top || $0 + row > bottom ? max(0, $0 - size.height / 2) : visibleRect.minY }
            self.scroll(NSPoint(x: dx, y: dy ?? visibleRect.minY))
        } else if workspace.followPlayhead && lastTick != workspace.playhead && dragMode == nil {
            let x = xAt(workspace.playhead)
            if x < left || x > visibleRect.maxX - 8 {
                self.scroll(NSPoint(x: max(0, x - size.width * 0.2), y: visibleRect.minY))
            }
        }
        lastCaret = workspace.entryTick
        lastTick = workspace.playhead
        updateSpotting()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("\(track.name) piano roll, \(track.notes.count) notes")
        if let window, window.firstResponder === self || window.firstResponder === window {
            let label = workspace.selectedNotes.first.map { track.percussionHit($0.pitch)?.name ?? workspace.score.keySignature.name($0) }
            let message = workspace.entering ? workspace.entryDescription :
                "\(track.name), \(workspace.selectedNoteIDs.count) selected, \(label ?? ""), \(workspace.position(workspace.entryTick))"
            if message != lastAnnouncement {
                lastAnnouncement = message
                setAccessibilityValue(message)
                NSAccessibility.post(element: self, notification: .valueChanged)
                NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                     userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            }
        }
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        guard dragMode == nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        let inside = point.x >= left && point.y >= top && point.y < bottom && pitchAt(point) != nil
        let next = inside && workspace?.tool == .pencil ? point : nil
        if hover != next {
            hover = next
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        hover = nil
        needsDisplay = true
    }

    @objc func didScroll() {
        hover = nil
        updateSpotting()
        needsDisplay = true
    }

    private func updateSpotting() {
        guard let clip = enclosingScrollView?.contentView else { return }
        spots?.update(keyWidth: keyWidth, scale: scale, offset: clip.bounds.minX)
    }

    private func xAt(_ tick: Int) -> CGFloat { keyWidth + CGFloat(tick) * scale }
    private func yAt(_ pitch: Int) -> CGFloat {
        let index = hits?.firstIndex { $0.pitch == pitch } ?? (127 - pitch)
        return ruler + CGFloat(index) * row
    }

    private func pitchAt(_ point: NSPoint) -> Int? {
        let index = Int(floor((point.y - ruler) / row))
        if let hits {
            guard point.y >= top, point.y < bottom, hits.indices.contains(index) else { return nil }
            return hits[index].pitch
        }
        return max(0, min(127, 127 - index))
    }

    private func tickAt(_ x: CGFloat) -> Int { max(0, Int((x - keyWidth) / scale)) }
    private func rect(_ note: Note) -> NSRect {
        NSRect(x: xAt(note.start), y: yAt(note.pitch) + 1, width: max(3, CGFloat(note.duration) * scale - 1), height: row - 2)
    }

    private func drawText(_ text: String, _ x: CGFloat, _ y: CGFloat, _ color: NSColor, size: CGFloat = 10) {
        (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium), .foregroundColor: color
        ])
    }

    private func drawHit(_ hit: PercussionHit, in box: NSRect, color: NSColor, truncate: Bool = false) {
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        let rect = NSRect(x: box.minX + 6, y: box.midY - 7, width: max(0, box.width - 12), height: 15)
        if !truncate && (hit.name as NSString).size(withAttributes: [.font: font]).width > rect.width { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        (hit.name as NSString).draw(in: rect, withAttributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: style
        ])
    }

    private func drawLabel(_ label: String, above box: NSRect, color: NSColor) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        let width = ceil((label as NSString).size(withAttributes: [.font: font]).width) + 8
        let x = max(left, min(dragMode == nil ? box.minX : box.maxX - width, visibleRect.maxX - width))
        let y = box.minY < top + 20 ? box.maxY + 2 : box.minY - 19
        fill(NSRect(x: x, y: y, width: width, height: 17), NSColor(.studioBase))
        drawText(label, x + 4, y + 2, color, size: 11)
    }

    private func fill(_ rect: NSRect, _ color: NSColor) {
        color.setFill()
        rect.fill()
    }

    private func keyIsBlack(_ pitch: Int) -> Bool { [1, 3, 6, 8, 10].contains(pitch % 12) }

    override func draw(_ dirtyRect: NSRect) {
        guard let w = workspace, let track = w.selectedTrack else { return }
        let area = visibleRect
        fill(area, NSColor(.studioBase))
        guard area.width > keyWidth, bottom > top else { return }
        let grid = NSRect(x: left, y: top, width: area.width - keyWidth, height: bottom - top)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: grid).addClip()
        for index in 0..<(hits?.count ?? 128) {
            let pitch = hits?[index].pitch ?? index
            let y = yAt(pitch)
            guard y + row >= top && y <= bottom else { continue }
            if hits != nil ? index.isMultiple(of: 2) : !keyIsBlack(pitch) {
                fill(NSRect(x: left, y: y, width: grid.width, height: row), .white.withAlphaComponent(0.046))
            }
            let alpha = hits != nil || pitch % 12 == 0 ? 0.2 : 0.04
            fill(NSRect(x: left, y: y + row - 1, width: grid.width, height: 1), .white.withAlphaComponent(alpha))
        }
        let first = tickAt(left)
        let last = min(w.score.lengthTicks, tickAt(area.maxX))
        let beat = Score.ppq * 4 / w.score.denominator
        let snap = max(1, w.snap)
        let bar = w.score.ticksPerBar
        let gridBottom = hits.map { min(bottom, ruler + row * CGFloat($0.count)) } ?? bottom
        for (span, opacity) in [(snap, 0.06), (beat, 0.09), (bar, 0.2)] where CGFloat(span) * scale >= 3 {
            for tick in stride(from: first / span * span, through: last, by: span) {
                fill(NSRect(x: xAt(tick).rounded(), y: top, width: 1, height: gridBottom - top), .white.withAlphaComponent(opacity))
            }
        }
        let visibleNotes = track.notes.filter { $0.start <= last && $0.start + $0.duration >= first }
        for note in visibleNotes {
            let selected = w.correcting && w.selectedNoteIDs.contains(note.id)
            var box = rect(note)
            var hit = track.percussionHit(note.pitch)
            if selected && dragMode == .move {
                box.origin.x += CGFloat(dragOffset) * scale
                if let dragHit {
                    hit = dragHit
                    box.origin.y = yAt(dragHit.pitch) + 1
                } else {
                    box.origin.y -= CGFloat(dragInterval) * row
                }
            }
            if selected && dragMode == .resize { box.size.width = max(3, box.width + CGFloat(dragOffset) * scale) }
            guard box.intersects(grid) else { continue }
            let color = partColor.withAlphaComponent(0.45 + CGFloat(note.velocity) / 235)
            let shape = NSBezierPath(roundedRect: box, xRadius: 2, yRadius: 2)
            (selected ? NSColor.white : color).setFill()
            shape.fill()
            if let hit, box.width > 32 {
                drawHit(hit, in: box, color: NSColor(.studioBase))
            } else if box.width > 32 {
                drawText(w.score.keySignature.name(note.pitch + (selected && dragMode == .move ? dragInterval : 0)),
                         box.minX + 4, box.minY + 0.5, NSColor(.studioBase), size: 10)
            }
            if selected && box.width > 14 {
                fill(NSRect(x: box.maxX - 4, y: box.minY + 3, width: 1.5, height: box.height - 6), .darkGray)
            }
        }
        let accent = NSColor(.studioAccent)
        if let range = w.phraseRange {
            let a = xAt(range.lowerBound)
            let b = xAt(range.upperBound)
            fill(NSRect(x: a, y: bottom - 3, width: b - a, height: 2), accent)
            for x in [a, b] { fill(NSRect(x: x - 1, y: bottom - 7, width: 2, height: 6), accent) }
        }
        if w.entering || w.restSelected {
            let x = xAt(w.entryTick)
            fill(NSRect(x: x - 1, y: top, width: 2, height: grid.height), accent)
            fill(NSRect(x: x, y: top, width: 6, height: 4), accent)
        }
        if dragMode == .draw, let note = entry(at: start, through: point, w: w) {
            let box = rect(note)
            fill(box, partColor.withAlphaComponent(0.75))
            let name = track.percussionHit(note.pitch).map { $0.name + " · " } ?? ""
            drawLabel(name + Workspace.durationName(note.duration), above: box, color: accent)
        } else if dragMode == .move, let dragHit, let note = anchorNote {
            var box = rect(note)
            box.origin.x += CGFloat(dragOffset) * scale
            box.origin.y = yAt(dragHit.pitch)
            drawLabel(dragHit.name, above: box, color: accent)
        } else if dragMode == .resize, var note = anchorNote {
            note.duration += dragOffset
            drawLabel(Workspace.durationName(note.duration), above: rect(note), color: accent)
        } else if dragMode == nil, w.tool == .pencil, let hover,
                  hover.x < xAt(w.score.lengthTicks), !visibleNotes.contains(where: { rect($0).contains(hover) }),
                  let note = entry(at: hover, through: hover, w: w) {
            let conflict = EntryConflict(track, tick: note.start, duration: note.duration, pitches: [note.pitch])
            let color = conflict.exists ? NSColor(.studioLoop) : accent
            let box = rect(note)
            fill(box, color.withAlphaComponent(0.45))
            let label = "\(track.percussionHit(note.pitch)?.name ?? w.score.keySignature.name(note))   \(w.position(note.start))"
            drawLabel(label, above: box, color: color)
        } else if dragMode == .marquee {
            fill(marquee, partColor.withAlphaComponent(0.2))
            partColor.setStroke()
            NSBezierPath(rect: marquee).stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        fill(NSRect(x: left, y: area.minY, width: grid.width, height: ruler), NSColor(.studioPanel))
        if let review = w.visibleReview {
            for bars in review.barRanges(in: w.score) {
                let x = xAt(bars.lowerBound * bar)
                let width = xAt(bars.upperBound * bar) - x
                let tint = NSColor(.studioAccent)
                fill(NSRect(x: x, y: area.minY, width: width, height: ruler), tint.withAlphaComponent(0.16))
                fill(NSRect(x: x, y: top - 3, width: width, height: 3), tint)
            }
        }
        if let cycle = cyclePreview ?? (w.score.loopEnabled ? w.score.loopStart..<w.score.loopEnd : nil) {
            let x = xAt(cycle.lowerBound)
            fill(NSRect(x: x, y: area.minY, width: xAt(cycle.upperBound) - x, height: 3), NSColor(.studioLoop))
        }
        let barInterval = max(1, Int(ceil(40 / (CGFloat(bar) * scale)))) * bar
        for tick in stride(from: first / barInterval * barInterval, through: last, by: barInterval) {
            drawText("\(tick / bar + 1)", xAt(tick) + 4, area.minY + 5, .secondaryLabelColor, size: 11)
        }
        fill(NSRect(x: left, y: bottom, width: grid.width, height: lane), NSColor(.studioPanel))
        for note in visibleNotes {
            let selected = w.correcting && w.selectedNoteIDs.contains(note.id)
            let value = selected && dragMode == .velocity ? velocity : note.velocity
            let y = area.maxY - 5 - CGFloat(value) / 127 * (lane - 10)
            let x = xAt(note.start)
            fill(NSRect(x: x, y: y, width: 3, height: area.maxY - 4 - y), selected ? .white : partColor)
            fill(NSRect(x: x - 2, y: y, width: 7, height: 3), selected ? .white : partColor)
        }
        fill(NSRect(x: xAt(w.playhead), y: area.minY, width: 1.5, height: area.height), NSColor(.studioCursor))
        drawKeyboard(w, area: area)
    }

    private func drawKeyboard(_ w: Workspace, area: NSRect) {
        let x = area.minX
        fill(NSRect(x: x, y: area.minY, width: keyWidth, height: area.height), NSColor(.studioBase))
        for index in 0..<(hits?.count ?? 128) {
            let pitch = hits?[index].pitch ?? index
            let y = yAt(pitch)
            guard y + row >= top && y <= bottom else { continue }
            if let hits {
                var box = NSRect(x: x, y: y, width: keyWidth - 1, height: row - 1)
                let offset = w.selectedTrack?.percussion?.firstIndex { $0.id == hits[index].id }
                let held = offset.map(w.stepChord.isHeld) == true
                fill(box, pitch == anchorPitch || held ? partColor : NSColor(.studioRaised))
                if w.stepSource == .keyboard, let offset, Workspace.hitKeys.indices.contains(offset) {
                    drawText(Workspace.hitKeys[offset].uppercased(), x + 7, y + 7, .white, size: 11)
                    box.origin.x += 18
                    box.size.width -= 18
                }
                drawHit(hits[index], in: box, color: .white, truncate: true)
                continue
            }
            let black = keyIsBlack(pitch)
            let width = black ? keyWidth * 0.68 : keyWidth
            let color: NSColor = black ? NSColor(.studioRaised) : NSColor(white: 0.88, alpha: 1)
            fill(NSRect(x: x, y: y, width: width - 1, height: row - 1), pitch == anchorPitch ? partColor : color)
            if pitch % 12 == 0 { drawText(Pitch.name(pitch), x + 32, y + 1, .darkGray) }
        }
        fill(NSRect(x: x, y: area.minY, width: keyWidth, height: ruler), NSColor(.studioBase))
        drawText("BAR", x + 11, area.minY + 6, .secondaryLabelColor)
        fill(NSRect(x: x, y: bottom, width: keyWidth, height: lane), NSColor(.studioBase))
        drawText("Velocity", x + 8, bottom + 9, .secondaryLabelColor)
        if dragMode == .velocity { drawText("\(velocity)", x + 19, bottom + 28, .white, size: 12) }
    }

    private var marquee: NSRect {
        NSRect(x: min(point.x, start.x), y: min(point.y, start.y), width: abs(point.x - start.x), height: abs(point.y - start.y))
    }

    private var velocity: Int {
        max(1, min(127, Int((visibleRect.maxY - point.y - 5) / (lane - 10) * 127)))
    }

    private func entry(at start: NSPoint, through end: NSPoint, w: Workspace) -> Note? {
        guard let pitch = pitchAt(start) else { return nil }
        var onset = w.entryOnset(near: tickAt(start.x))
        let finish = tickAt(end.x)
        var length = min(w.score.lengthTicks - onset, w.duration)
        if end.x - start.x >= 4, finish > onset {
            length = w.dragDuration(from: onset, to: finish, original: length)
        } else if start.x - end.x >= 4 {
            let earlier = w.snapped(finish)
            if earlier < onset {
                length = onset - earlier
                onset = earlier
            }
        }
        return Note(pitch: pitch, start: onset, duration: length, velocity: 96)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let w = workspace, w.loadingProgress == nil, let track = w.selectedTrack else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        guard point.x >= left, point.y >= top, point.y < bottom,
              let note = track.notes.last(where: { rect($0).contains(point) }) else { return nil }
        return w.noteMenu(note, on: track)
    }

    override func mouseDown(with event: NSEvent) {
        guard let w = workspace, w.loadingProgress == nil, let track = w.selectedTrack else { return }
        window?.makeFirstResponder(self)
        hover = nil
        gestureOrigin = NoteGesture(w)
        adding = event.modifierFlags.contains(.shift) || w.chord
        start = convert(event.locationInWindow, from: nil)
        point = start
        dragMode = nil
        dragOffset = 0
        dragInterval = 0
        dragHit = nil
        let extend = !event.modifierFlags.intersection([.shift, .command]).isEmpty
        if start.y < top {
            dragMode = .seek
            cyclePreview = nil
        } else if start.y >= bottom {
            let nearby = track.notes.filter { abs(xAt($0.start) - start.x) < 6 }
            guard let target = nearby.min(by: { abs($0.velocity - velocity) < abs($1.velocity - velocity) }) else { return }
            w.chooseTool(.pointer)
            if !w.selectedNoteIDs.contains(target.id) || extend { w.selectNote(target.id, trackID: track.id, extending: extend) }
            dragMode = .velocity
        } else if start.x < left {
            guard let pitch = pitchAt(start) else { return }
            dragMode = .audition
            anchorPitch = pitch
            w.audition(pitch: pitch)
        } else if w.stepSource == .keyboard {
            w.placeCaret(at: w.entryOnset(near: tickAt(start.x)))
            return
        } else if let target = track.notes.last(where: { rect($0).contains(start) }) {
            if w.tool == .eraser {
                dragMode = .erase
                anchorNote = target
                return
            }
            let wasWriting = w.entering
            w.chooseTool(.pointer)
            if wasWriting || extend || !w.selectedNoteIDs.contains(target.id) { w.selectNote(target.id, trackID: track.id, extending: extend) }
            guard w.selectedNoteIDs.contains(target.id) else { return }
            anchorNote = target
            dragMode = rect(target).maxX - start.x < min(rect(target).width / 3, 7) ? .resize : .move
            w.audition(note: target)
        } else if start.x < xAt(w.score.lengthTicks), w.tool == .pencil || event.modifierFlags.contains(.command) || event.clickCount == 2 {
            guard pitchAt(start) != nil else {
                w.showNotice("Click a named hit row to write.")
                return
            }
            dragMode = .draw
        } else if w.tool == .pointer {
            original = extend ? w.selectedNoteIDs : []
            w.selectedNoteIDs = original
            dragMode = .marquee
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let w = workspace, w.loadingProgress == nil, let track = w.selectedTrack else { return }
        point = convert(event.locationInWindow, from: nil)
        switch dragMode {
        case .seek:
            let a = w.snapped(tickAt(start.x)), b = w.snapped(tickAt(point.x))
            cyclePreview = a == b ? nil : min(a, b)..<max(a, b)
        case .audition:
            if let pitch = pitchAt(point), pitch != anchorPitch {
                anchorPitch = pitch
                w.audition(pitch: pitch)
            }
        case .move, .resize:
            let selection = w.selectedNotes
            guard let anchor = anchorNote, !selection.isEmpty else { return }
            let movement = (point.x - start.x) / scale
            let delta: Int
            if event.modifierFlags.contains(.option) {
                delta = Int(movement.rounded())
            } else if dragMode == .resize {
                let end = anchor.start + anchor.duration + Int(movement.rounded())
                delta = w.dragDuration(from: anchor.start, to: end, original: anchor.duration) - anchor.duration
            } else {
                delta = Int((movement / CGFloat(w.snap)).rounded()) * w.snap
            }
            let lower = dragMode == .resize ? 1 - selection.map(\.duration).min()! : -selection.map(\.start).min()!
            let upper = w.score.lengthTicks - selection.map { $0.start + $0.duration }.max()!
            dragOffset = min(upper, max(lower, delta))
            if dragMode == .move {
                if hits != nil {
                    dragHit = selection.count == 1 ? pitchAt(point).flatMap(track.percussionHit) : nil
                } else if let pitch = pitchAt(point) {
                    dragInterval = max(-selection.map(\.pitch).min()!, min(127 - selection.map(\.pitch).max()!, pitch - anchor.pitch))
                }
            }
        case .marquee:
            w.selectedNoteIDs = original.union(track.notes.lazy.filter { self.rect($0).intersects(self.marquee) }.map(\.id))
        default: break
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let mode = dragMode
        dragMode = nil
        defer { clearDrag() }
        guard let w = workspace, w.loadingProgress == nil else { return }
        point = convert(event.locationInWindow, from: nil)
        switch mode {
        case .seek:
            if let cyclePreview { w.setCycle(cyclePreview) }
            else { w.seek(to: w.snapped(tickAt(start.x))) }
        case .marquee:
            if abs(point.x - start.x) < 3 && abs(point.y - start.y) < 3 && original.isEmpty {
                w.placeCaret(at: w.entryOnset(near: tickAt(start.x)))
            } else if let end = w.phraseRange?.upperBound { w.entryTick = end }
        case .erase:
            if let anchorNote {
                w.selectNote(anchorNote.id, trackID: w.selectedTrackID)
                w.deleteSelection()
            }
        case .draw:
            guard let note = entry(at: start, through: point, w: w) else { return }
            if !w.write([note.pitch: note.velocity], at: note.start, length: note.duration, adding: adding) {
                gestureOrigin?.restore(in: w)
            }
        case .move:
            if hits != nil, pitchAt(point) != anchorNote?.pitch {
                if w.selectedNoteIDs.count == 1, let pitch = pitchAt(point), let hit = w.selectedTrack?.percussionHit(pitch) {
                    w.moveSelectedHit(to: hit, ticks: dragOffset)
                } else {
                    w.showNotice("Drag one note onto a named hit row.")
                }
            } else if dragOffset == 0 && dragInterval == 0, let anchorNote,
               event.modifierFlags.intersection([.shift, .command]).isEmpty {
                w.selectNote(anchorNote.id, trackID: w.selectedTrackID)
            } else {
                w.moveSelectedNotes(ticks: dragOffset, semitones: dragInterval)
            }
        case .resize:
            w.editSelectedNotes("Resize Notes") { $0.duration += dragOffset }
        case .velocity:
            w.editSelectedNotes("Change Velocity") { $0.velocity = velocity }
        default: break
        }
    }

    func cancelGesture() -> Bool {
        guard dragMode != nil else { return false }
        if let workspace { gestureOrigin?.restore(in: workspace) }
        clearDrag()
        return true
    }

    private func clearDrag() {
        cyclePreview = nil
        gestureOrigin = nil
        dragMode = nil
        dragHit = nil
        anchorNote = nil
        anchorPitch = nil
        needsDisplay = true
    }
}
