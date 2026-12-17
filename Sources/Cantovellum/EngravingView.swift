import AppKit
import SwiftUI
import ScoreCore

struct ScoreView: NSViewRepresentable {
    @EnvironmentObject var workspace: Workspace

    func makeNSView(context: Context) -> NSScrollView {
        StaffScrollView(workspace)
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        (nsView as? StaffScrollView)?.synchronize()
    }
}

private final class StaffDocument: NSView {
    override var isFlipped: Bool { true }
}

private final class StaffScrollView: NSScrollView {
    let canvas: StaffCanvas
    private var document = StaffDocument()
    private var positioning = false
    private var zoom: Double
    private var selected: String
    private var noteIDs: Set<String>
    private var cursor: Int = -1
    private var snap: Int
    private var tool: EditorTool
    private var anchor: CGPoint?

    init(_ workspace: Workspace) {
        canvas = StaffCanvas(workspace)
        zoom = workspace.zoom
        selected = workspace.selectedTrackID
        noteIDs = workspace.selectedNoteIDs
        snap = workspace.snap
        tool = workspace.tool
        super.init(frame: .zero)
        borderType = .noBorder
        horizontalScrollElasticity = .none
        verticalScrollElasticity = .none
        drawsBackground = false
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        document.addSubview(canvas)
        documentView = document
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(moved),
                                               name: NSView.boundsDidChangeNotification, object: contentView)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        resizeDocument()
    }

    private func resizeDocument() {
        guard !positioning else { return }
        positioning = true
        if canvas.staff.fit(height: contentSize.height) {
            canvas.targets.removeAll()
            if canvas.drag == nil { canvas.clearGuide() }
            canvas.needsDisplay = true
            window?.invalidateCursorRects(for: canvas)
        }
        let extent = canvas.staff.size
        let size = CGSize(width: max(contentSize.width, extent.width), height: max(contentSize.height, extent.height))
        if size != document.frame.size { document.setFrameSize(size) }
        positioning = false
        moved()
    }

    private func scrollTo(_ point: CGPoint) {
        let limit = document.frame.size
        contentView.scroll(to: CGPoint(x: max(0, min(limit.width - contentSize.width, point.x)),
                                      y: max(0, min(limit.height - contentSize.height, point.y))))
        reflectScrolledClipView(contentView)
        moved()
    }

    @objc private func moved() {
        guard !positioning, canvas.frame != contentView.bounds else { return }
        canvas.frame = contentView.bounds
        canvas.needsDisplay = true
        canvas.updateCursor()
        window?.invalidateCursorRects(for: canvas)
    }

    override func magnify(with event: NSEvent) {
        anchor = canvas.convert(event.locationInWindow, from: nil)
        canvas.workspace.zoom = min(2, max(0.5, canvas.workspace.zoom * (1 + Double(event.magnification))))
    }

    func synchronize() {
        let workspace = canvas.workspace
        let next = workspace.score
        let old = canvas.staff
        let previousScore = canvas.score
        let fresh = next.id != previousScore.id
        let changed = previousScore != next
        let resized = zoom != workspace.zoom
        let grid = old.geometry
        var offset = contentView.bounds.origin
        let oldSelected = selected
        let selectionChanged = oldSelected != workspace.selectedTrackID || noteIDs != workspace.selectedNoteIDs
        let toolChanged = tool != workspace.tool || snap != workspace.snap
        selected = workspace.selectedTrackID
        noteIDs = workspace.selectedNoteIDs
        tool = workspace.tool
        snap = workspace.snap
        if changed || resized {
            canvas.score = next
            zoom = workspace.zoom
            canvas.staff = EngravingLayout(score: next, zoom: zoom, height: contentSize.height)
            canvas.targets.removeAll()
            canvas.clearGuide()
            if fresh {
                offset = .zero
                canvas.drag = nil
            } else if resized {
                let focus = anchor ?? CGPoint(x: grid.origin + max(0, contentSize.width-grid.origin)*0.5,
                                              y: contentSize.height*0.5)
                let tick = grid.tick(focus.x + offset.x)
                let vertical = (focus.y + offset.y) / max(1, old.size.height)
                if anchor != nil || offset.x > 0 {
                    offset.x = canvas.staff.geometry.x(tick) - focus.x
                }
                if anchor != nil || offset.y > 0 {
                    offset.y = canvas.staff.size.height * vertical - focus.y
                }
                anchor = nil
            }
            resizeDocument()
        }
        let current = canvas.staff.geometry
        if toolChanged {
            canvas.clearGuide()
            window?.invalidateCursorRects(for: canvas)
        }
        if selectionChanged, canvas.drag == nil,
           let i = next.tracks.firstIndex(where: { $0.id == selected }) {
            let row = canvas.staff.rows[i]
            if row.top < offset.y + current.header { offset.y = row.top-current.header }
            else if row.bottom > offset.y + contentSize.height { offset.y = row.bottom-contentSize.height }
            if let note = next.tracks[i].notes.first(where: { noteIDs.contains($0.id) }) {
                let x = current.x(note.start)
                let span = contentSize.width - current.origin
                if span > 80, x < offset.x + current.origin || x > offset.x + contentSize.width - 6 {
                    offset.x = x - current.origin - span * 0.2
                }
            }
        }
        if cursor != workspace.playhead || fresh {
            cursor = workspace.playhead
            let x = current.cursorX(cursor)
            let span = contentSize.width - current.origin
            if workspace.followPlayhead, canvas.drag == nil, span > 80,
               x < offset.x + current.origin || x > offset.x + contentSize.width - 16 {
                offset.x = x - current.origin - span * 0.15
            }
        }
        if offset != contentView.bounds.origin { scrollTo(offset) }
        canvas.updateCursor()
        if changed || resized || toolChanged || selectionChanged {
            canvas.needsDisplay = true
            window?.invalidateCursorRects(for: canvas)
        }
    }
}

final class StaffCursor: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let ink = NSColor(Color.studioCursor)
        let pen = StaffInk(context: context, space: 8)
        pen.line(7, 0, 7, bounds.height, ink, 1.55)
        context.move(to: CGPoint(x: 1.25, y: 0))
        context.addLine(to: CGPoint(x: 12.75, y: 0))
        context.addLine(to: CGPoint(x: 12.75, y: 4))
        context.addLine(to: CGPoint(x: 7, y: 10))
        context.addLine(to: CGPoint(x: 1.25, y: 4))
        context.closePath()
        context.setFillColor(ink.cgColor)
        context.fillPath()
    }
}

final class StaffCanvas: NSView {
    let workspace: Workspace
    var score: Score
    var staff: EngravingLayout
    var targets = [Int: [StaffTarget]]()
    var drag: ScoreGesture?
    var guide: StaffGuide?
    var marquee: CGRect?
    var cyclePreview: Range<Int>?
    var erased = Set<String>()
    var tracking: NSTrackingArea?
    private let cursor = StaffCursor()

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }
    var grid: StaffGeometry { staff.geometry }
    var offset: CGPoint { frame.origin }
    var visibleBars: Range<Int> {
        let first = max(0, grid.barAt(offset.x + grid.origin) - 1)
        let end = min(grid.barCount, max(first, grid.barAt(frame.maxX) + 2))
        return first..<max(first,end)
    }

    init(_ workspace: Workspace) {
        self.workspace = workspace
        score = workspace.score
        staff = EngravingLayout(score: workspace.score, zoom: workspace.zoom)
        super.init(frame: .zero)
        addSubview(cursor)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Score")
        setAccessibilityHelp("Double-click to write a note. Drag notes to change pitch or time. Click the ruler to seek or drag to cycle.")
    }

    required init?(coder: NSCoder) { nil }

    func updateCursor() {
        let x = grid.cursorX(workspace.playhead) - offset.x
        cursor.isHidden = x < grid.origin || x > bounds.width
        let top = grid.header - 7
        cursor.frame = CGRect(x: x - 7, y: top, width: 14, height: max(0, bounds.height - top))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let pen = StaffInk(context: context, space: grid.space)
        pen.fill(bounds, .scorePaper)
        pen.fill(.init(x: 0, y: 0, width: grid.labelWidth, height: bounds.height), NSColor(Color.studioBase))
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: grid.header, width: bounds.width, height: max(0, bounds.height - grid.header)))
        context.translateBy(x: 0, y: -offset.y)
        targets.removeAll(keepingCapacity: true)
        let solo = score.tracks.contains(where: \.solo)
        for i in staff.rows.indices {
            let row = staff.rows[i]
            guard row.top < frame.maxY, row.bottom > offset.y + grid.header else { continue }
            let track = score.tracks[i]
            let selected = track.id == workspace.selectedTrackID
            let muted = track.mute || solo && !track.solo
            if selected {
                pen.fill(.init(x: grid.labelWidth, y: row.top, width: bounds.width, height: row.bottom-row.top),
                         NSColor.selectedInk.withAlphaComponent(0.047))
            }
            drawLabel(i, pen, row, track, selected)
            drawStaff(i, pen, row, track, muted: muted, selected: selected)
        }
        context.restoreGState()
        drawGuide(pen)
        drawRuler(pen)
        if score.tracks.isEmpty {
            pen.text("Add a part to start writing", grid.labelWidth + 26, grid.header + 37,
                     .systemFont(ofSize: 15, weight: .medium), .scoreInk, centered: false)
        }
    }

    private func drawLabel(_ i: Int, _ p: StaffInk, _ row: EngravedPart, _ track: Track, _ selected: Bool) {
        let w = grid.labelWidth
        let color = NSColor(Color.trackColor(i))
        let rect = CGRect(x: 0, y: row.top, width: w, height: row.bottom-row.top)
        p.fill(rect, NSColor(selected ? Color.studioRaised : Color.studioPanel))
        if selected { p.fill(rect, color.withAlphaComponent(0.085)) }
        p.fill(CGRect(x: 0, y: row.top, width: 4, height: rect.height), color)
        let sub = NSColor(white: 0.75, alpha: 1)
        p.text(String(format: "%02d", i + 1), 23, row.center-13,
               .monospacedDigitSystemFont(ofSize: 10, weight: .medium), selected ? color : sub)
        p.text(track.name, 41, row.center-13, .systemFont(ofSize: 12, weight: .semibold),
               .headerInk, centered: false, limit: w-48)
        for (slot, active) in [track.mute, track.solo].enumerated() {
            let rect = button(row: row, slot: slot)
            let on = NSColor(slot == 0 ? Color.studioAccent : Color.studioLoop)
            p.fill(rect, active ? on : NSColor.white.withAlphaComponent(0.09), radius: 4)
            p.text(slot == 0 ? "M" : "S", rect.midX, rect.midY, .systemFont(ofSize: 10, weight: .semibold),
                   active ? .scoreInk : .headerInk)
        }
        p.line(0, row.bottom, w, row.bottom, NSColor.black.withAlphaComponent(0.34))
        p.line(w - 0.5, row.top, w - 0.5, row.bottom, .black)
    }

    func button(row: EngravedPart, slot: Int) -> CGRect {
        CGRect(x: 41 + CGFloat(slot)*27, y: row.center + 3, width: 24, height: 19)
    }

    var plusButton: CGRect {
        CGRect(x: grid.labelWidth-31, y: (grid.header-22)*0.5, width: 23, height: 22)
    }

    private func drawStaff(_ index: Int, _ p: StaffInk, _ row: EngravedPart,
                           _ track: Track, muted: Bool, selected: Bool) {
        let y = row.center
        let s = grid.space
        let start = grid.labelWidth + 1.45*s
        let lineColor = NSColor.scoreInk.withAlphaComponent(muted ? 0.32 : 0.61)
        let ink = NSColor.scoreInk.withAlphaComponent(muted ? 0.43 : 1)
        let end = min(bounds.width, grid.end - offset.x)
        for n in -2...2 {
            let yy = y + s*CGFloat(n)
            p.line(start, yy, end, yy, lineColor, max(0.66, s*0.085))
        }
        p.line(start, y-2*s, start, y+2*s, lineColor, 1.05)
        p.clef(track.clef, x: start + 1.98*s, y: y)
        for (j, step) in grid.key.signature(track.clef).enumerated() {
            p.accidental(grid.key.fifths.signum(), x: start + s*(4.3 + 1.12*CGFloat(j)),
                         y: y - 0.5*s*CGFloat(step), ink: ink)
        }
        let f = p.serif(s*2.62)
        let meterX = grid.origin - (score.numerator > 9 || score.denominator > 9 ? 2.05 : 1.42)*s
        p.text(String(score.numerator), meterX, y-s, f, ink)
        p.text(String(score.denominator), meterX, y+s, f, ink)
        let ctx = p.context
        ctx.saveGState()
        ctx.clip(to: CGRect(x: grid.origin, y: row.top, width: max(0, bounds.width-grid.origin), height: row.bottom-row.top))
        ctx.translateBy(x: -offset.x, y: 0)
        let painter = StaffMeasurePainter(pen: p, row: row, grid: grid,
                                          selected: selected ? workspace.selectedNoteIDs : [], ink: ink)
        var hits = [StaffTarget]()
        for bar in visibleBars {
            let x = grid.barX(bar)
            if bar > 0 { p.line(x, y-2*s, x, y+2*s, lineColor, max(0.88, s*0.115)) }
            painter.render(bar, targets: &hits)
        }
        targets[index] = hits
        let right = grid.end
        p.line(right-0.51*s, y-2*s, right-0.51*s, y+2*s, ink, 0.12*s)
        p.line(right, y-2*s, right, y+2*s, ink, 0.33*s)
        ctx.restoreGState()
    }

    private func drawRuler(_ p: StaffInk) {
        let h = grid.header
        let w = bounds.width
        let c = p.context
        p.fill(.init(x: 0, y: 0, width: w, height: h), NSColor(Color.studioBase))
        p.fill(.init(x: 0, y: 0, width: grid.labelWidth, height: h), NSColor(Color.studioPanel))
        p.line(0, h - 0.5, w, h - 0.5, .black)
        p.text("Parts", 14, h*0.5, .systemFont(ofSize: 11, weight: .semibold), .headerInk, centered: false)
        p.text(String(score.tracks.count), 54, h*0.5, .monospacedDigitSystemFont(ofSize: 11, weight: .medium),
               NSColor(white: 0.7, alpha: 1), centered: false)
        let add = plusButton
        p.line(add.midX-5, add.midY, add.midX+5, add.midY, .headerInk, 1.45)
        p.line(add.midX, add.midY-5, add.midX, add.midY+5, .headerInk, 1.45)
        p.text("Bars", (grid.origin + grid.labelWidth) * 0.5, h*0.5,
               .systemFont(ofSize: 10.5, weight: .medium), NSColor(white: 0.75, alpha: 1))
        c.saveGState()
        c.clip(to: CGRect(x: grid.origin, y: 0, width: max(0, w-grid.origin), height: h))
        c.translateBy(x: -offset.x, y: 0)
        if let cycle = cyclePreview ?? (score.loopEnabled ? score.loopStart..<score.loopEnd : nil) {
            let left = cycle.lowerBound % grid.barTicks == 0 ? grid.barX(cycle.lowerBound/grid.barTicks) : grid.x(cycle.lowerBound)
            let right = cycle.upperBound % grid.barTicks == 0 ? grid.barX(cycle.upperBound/grid.barTicks) : grid.x(cycle.upperBound)
            let color = NSColor(Color.studioLoop)
            p.fill(.init(x: left, y: h-27, width: right-left, height: 27), color.withAlphaComponent(0.22))
            p.fill(.init(x: left, y: h-27, width: right-left, height: 3), color)
        }
        let major = NSColor(white: 0.9, alpha: 1)
        let minor = NSColor(white: 0.65, alpha: 0.8)
        for bar in visibleBars {
            let x = grid.barX(bar)
            p.text(String(bar+1), grid.x(bar*grid.barTicks), h-15.5, .monospacedDigitSystemFont(ofSize: 11, weight: .semibold), major)
            if grid.barWidth / CGFloat(score.numerator) > 9 {
                for beat in 1..<score.numerator {
                    let xx = grid.x(bar*grid.barTicks + beat*grid.beatTicks)
                    p.line(xx, h - 6, xx, h, minor, 0.75)
                }
            }
            p.line(x, h - 17, x, h, minor)
        }
        let markers = score.markers.sorted { $0.tick < $1.tick }
        for (index, marker) in markers.enumerated() {
            let x = marker.tick % grid.barTicks == 0 ? grid.barX(marker.tick/grid.barTicks) : grid.x(marker.tick)
            let next = index+1 < markers.count ? grid.x(markers[index+1].tick) - grid.inset : grid.end
            let width = max(0, next-x)
            guard x < frame.maxX, next >= frame.minX + grid.origin else { continue }
            p.fill(.init(x: x+0.5, y: 1, width: max(0, width-1), height: 17), NSColor(Color.studioRaised), radius: 2)
            p.text(marker.name, max(x, frame.minX+grid.origin)+7, 9, .systemFont(ofSize: 10, weight: .medium), .headerInk,
                   centered: false, limit: max(0, next-max(x, frame.minX+grid.origin)-13))
        }
        c.restoreGState()
    }
}
