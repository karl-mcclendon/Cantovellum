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
                    Text("Double-click to add   ·   Drag edges to resize   ·   Drag stems for velocity")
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
private final class RollCanvas: NSView {
    var spots: SpottingGeometry?
    private enum Mode {
        case seek, audition, draw, move, resize, marquee, velocity
    }

    private let keyWidth: CGFloat = 60
    private let ruler: CGFloat = 24
    private let lane: CGFloat = 58
    private let row: CGFloat = 16
    private var scale: CGFloat = 0.2
    private var lastTick = -1
    private var trackID = ""
    private var dragMode: Mode?
    private var start = NSPoint.zero
    private var point = NSPoint.zero
    private var original: Set<String> = []
    private var anchorNote: Note?
    private var anchorPitch: Int?
    private var workspace: Workspace?
    private var partColor: NSColor = .systemBlue
    private var lastSize = NSSize.zero
    private var dragOffset = 0
    private var dragInterval = 0
    private var top: CGFloat { visibleRect.minY + ruler }
    private var bottom: CGFloat { visibleRect.maxY - lane }
    private var left: CGFloat { visibleRect.minX + keyWidth }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func update(_ workspace: Workspace) {
        self.workspace = workspace
        if workspace.loadingProgress != nil, dragMode != nil { clearDrag() }
        guard let track = workspace.selectedTrack, let scroll = enclosingScrollView else { return }
        let size = scroll.contentSize
        let recenter = trackID != track.id || lastSize.width <= keyWidth
        let ratio = CGFloat(workspace.zoom) * 96 / CGFloat(Score.ppq)
        let focus = (visibleRect.midX - keyWidth) / scale
        let changedZoom = ratio != scale
        trackID = track.id
        scale = ratio
        lastSize = size
        let color = Color.trackColor(workspace.score.tracks.firstIndex(where: { $0.id == track.id }) ?? 0)
        partColor = NSColor(color)
        let width = max(size.width, keyWidth + CGFloat(workspace.score.lengthTicks) * scale)
        let newSize = NSSize(width: width, height: ruler + row * 128 + lane)
        if frame.size != newSize { setFrameSize(newSize) }
        if recenter {
            let pitch = workspace.selectedNotes.first?.pitch ?? track.notes.first?.pitch ?? 60
            let x = CGFloat(workspace.playhead) * scale - size.width * 0.15
            self.scroll(NSPoint(x: max(0, x), y: max(0, yAt(pitch) - max(300, size.height) / 2)))
        } else if changedZoom {
            self.scroll(NSPoint(x: max(0, xAt(Int(focus)) - size.width / 2), y: visibleRect.minY))
        } else if workspace.followPlayhead && lastTick != workspace.playhead && dragMode == nil {
            let x = xAt(workspace.playhead)
            if x < left || x > visibleRect.maxX - 8 {
                self.scroll(NSPoint(x: max(0, x - size.width * 0.2), y: visibleRect.minY))
            }
        }
        lastTick = workspace.playhead
        updateSpotting()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("\(track.name) piano roll, \(track.notes.count) notes")
        needsDisplay = true
    }

    @objc func didScroll() {
        updateSpotting()
        needsDisplay = true
    }

    private func updateSpotting() {
        guard let clip = enclosingScrollView?.contentView else { return }
        spots?.update(keyWidth: keyWidth, scale: scale, offset: clip.bounds.minX)
    }

    private func xAt(_ tick: Int) -> CGFloat { keyWidth + CGFloat(tick) * scale }
    private func yAt(_ pitch: Int) -> CGFloat { ruler + CGFloat(127 - pitch) * row }
    private func pitchAt(_ point: NSPoint) -> Int { max(0, min(127, 127 - Int((point.y - ruler) / row))) }
    private func tickAt(_ x: CGFloat) -> Int { max(0, Int((x - keyWidth) / scale)) }
    private func rect(_ note: Note) -> NSRect {
        NSRect(x: xAt(note.start), y: yAt(note.pitch) + 1, width: max(3, CGFloat(note.duration) * scale - 1), height: row - 2)
    }

    private func drawText(_ text: String, _ x: CGFloat, _ y: CGFloat, _ color: NSColor, size: CGFloat = 10) {
        (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium), .foregroundColor: color
        ])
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
        for pitch in 0...127 {
            let y = yAt(pitch)
            guard y + row >= top && y <= bottom else { continue }
            if !keyIsBlack(pitch) {
                fill(NSRect(x: left, y: y, width: grid.width, height: row), .white.withAlphaComponent(0.046))
            }
            let alpha = pitch % 12 == 0 ? 0.2 : 0.04
            fill(NSRect(x: left, y: y + row - 1, width: grid.width, height: 1), .white.withAlphaComponent(alpha))
        }
        let first = tickAt(left)
        let last = min(w.score.lengthTicks, tickAt(area.maxX))
        let beat = Score.ppq * 4 / w.score.denominator
        let snap = max(1, w.snap)
        let bar = w.score.ticksPerBar
        for (span, opacity) in [(snap, 0.06), (beat, 0.09), (bar, 0.2)] where CGFloat(span) * scale >= 3 {
            for tick in stride(from: first / span * span, through: last, by: span) {
                fill(NSRect(x: xAt(tick).rounded(), y: top, width: 1, height: grid.height), .white.withAlphaComponent(opacity))
            }
        }
        let visibleNotes = track.notes.filter { $0.start <= last && $0.start + $0.duration >= first }
        for note in visibleNotes {
            let selected = w.selectedNoteIDs.contains(note.id)
            var box = rect(note)
            if selected && dragMode == .move {
                box.origin.x += CGFloat(dragOffset) * scale
                box.origin.y -= CGFloat(dragInterval) * row
            }
            if selected && dragMode == .resize { box.size.width = max(3, box.width + CGFloat(dragOffset) * scale) }
            guard box.intersects(grid) else { continue }
            let color = partColor.withAlphaComponent(0.45 + CGFloat(note.velocity) / 235)
            let shape = NSBezierPath(roundedRect: box, xRadius: 2, yRadius: 2)
            (selected ? NSColor.white : color).setFill()
            shape.fill()
            if box.width > 32 {
                drawText(w.score.keySignature.name(note.pitch + (selected && dragMode == .move ? dragInterval : 0)),
                         box.minX + 4, box.minY + 0.5, NSColor(.studioBase), size: 10)
            }
            if selected && box.width > 14 {
                fill(NSRect(x: box.maxX - 4, y: box.minY + 3, width: 1.5, height: box.height - 6), .darkGray)
            }
        }
        if dragMode == .draw {
            let box = rect(entry(at: start, through: point, w: w))
            fill(box, partColor.withAlphaComponent(0.75))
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
        if w.score.loopEnabled {
            let x = xAt(w.score.loopStart)
            fill(NSRect(x: x, y: area.minY, width: xAt(w.score.loopEnd) - x, height: 3), NSColor(.studioLoop))
        }
        let barInterval = max(1, Int(ceil(40 / (CGFloat(bar) * scale)))) * bar
        for tick in stride(from: first / barInterval * barInterval, through: last, by: barInterval) {
            drawText("\(tick / bar + 1)", xAt(tick) + 4, area.minY + 5, .secondaryLabelColor, size: 11)
        }
        fill(NSRect(x: left, y: bottom, width: grid.width, height: lane), NSColor(.studioPanel))
        for note in visibleNotes {
            let selected = w.selectedNoteIDs.contains(note.id)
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
        for pitch in 0...127 {
            let y = yAt(pitch)
            guard y + row >= top && y <= bottom else { continue }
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

    private func entry(at start: NSPoint, through end: NSPoint, w: Workspace) -> Note {
        let snap = max(1, w.snap)
        let startTick = min(w.score.lengthTicks - 1, tickAt(start.x))
        let a = startTick - startTick % w.score.ticksPerBar % snap
        let b = w.snapped(tickAt(end.x))
        let onset = end.x + 4 < start.x ? min(a, b) : a
        let length = min(w.score.lengthTicks - onset, abs(end.x - start.x) < 4 ? w.duration : max(1, abs(b - a)))
        return Note(pitch: pitchAt(start), start: onset, duration: length, velocity: 96)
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
        start = convert(event.locationInWindow, from: nil)
        point = start
        dragMode = nil
        dragOffset = 0
        dragInterval = 0
        let extend = !event.modifierFlags.intersection([.shift, .command]).isEmpty
        if start.y < top {
            dragMode = .seek
            w.seek(to: tickAt(start.x))
        } else if start.y >= bottom {
            let nearby = track.notes.filter { abs(xAt($0.start) - start.x) < 6 }
            guard let target = nearby.min(by: { abs($0.velocity - velocity) < abs($1.velocity - velocity) }) else { return }
            if !w.selectedNoteIDs.contains(target.id) || extend { w.selectNote(target.id, trackID: track.id, extending: extend) }
            dragMode = .velocity
        } else if start.x < left {
            dragMode = .audition
            anchorPitch = pitchAt(start)
            w.audition(pitch: pitchAt(start))
        } else if let target = track.notes.last(where: { rect($0).contains(start) }) {
            if w.tool == .eraser {
                w.selectNote(target.id, trackID: track.id)
                w.deleteSelection()
                return
            }
            if extend || !w.selectedNoteIDs.contains(target.id) { w.selectNote(target.id, trackID: track.id, extending: extend) }
            guard w.selectedNoteIDs.contains(target.id) else { return }
            anchorNote = target
            dragMode = rect(target).maxX - start.x < min(rect(target).width / 3, 7) ? .resize : .move
            w.audition(note: target)
        } else if start.x < xAt(w.score.lengthTicks), w.tool == .pencil || event.clickCount == 2 {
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
            w.seek(to: tickAt(point.x))
        case .audition:
            let pitch = pitchAt(point)
            if pitch != anchorPitch {
                anchorPitch = pitch
                w.audition(pitch: pitch)
            }
        case .move, .resize:
            let selection = w.selectedNotes
            guard let anchor = anchorNote, !selection.isEmpty else { return }
            let resolution = event.modifierFlags.contains(.option) ? 1 : w.snap
            let delta = Int(((point.x - start.x) / (scale * CGFloat(resolution))).rounded()) * resolution
            let lower = dragMode == .resize ? 1 - selection.map(\.duration).min()! : -selection.map(\.start).min()!
            let upper = w.score.lengthTicks - selection.map { $0.start + $0.duration }.max()!
            dragOffset = min(upper, max(lower, delta))
            if dragMode == .move {
                dragInterval = max(-selection.map(\.pitch).min()!, min(127 - selection.map(\.pitch).max()!, pitchAt(point) - anchor.pitch))
            }
        case .marquee:
            w.selectedNoteIDs = original.union(track.notes.lazy.filter { self.rect($0).intersects(self.marquee) }.map(\.id))
        default: break
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { clearDrag() }
        guard let w = workspace, w.loadingProgress == nil else { return }
        point = convert(event.locationInWindow, from: nil)
        switch dragMode {
        case .draw:
            let note = entry(at: start, through: point, w: w)
            w.addNote(pitch: note.pitch, start: note.start, duration: note.duration, velocity: note.velocity)
        case .move:
            w.moveSelectedNotes(ticks: dragOffset, semitones: dragInterval)
        case .resize:
            w.editSelectedNotes("Resize Notes") { $0.duration += dragOffset }
        case .velocity:
            w.editSelectedNotes("Change Velocity") { $0.velocity = velocity }
        default: break
        }
    }

    private func clearDrag() {
        dragMode = nil
        anchorNote = nil
        anchorPitch = nil
        needsDisplay = true
    }
}
