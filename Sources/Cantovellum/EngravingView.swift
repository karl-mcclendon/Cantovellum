import AppKit
import SwiftUI
import ScoreCore

struct ScoreView: View {
    @EnvironmentObject private var workspace: Workspace
    @Binding var expandedMarkingSections: Set<String>
    @State private var spots = SpottingGeometry()

    var body: some View {
        GeometryReader { viewport in
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    if workspace.showsSpotMarkers {
                        SpottingLane(geometry: spots)
                    }
                    StaffView(spots: spots)
                }
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                if workspace.showsWriteToolbox {
                    let marks = workspace.correcting ? workspace.selectedNotes.commonMarks.filter { $0 != .normal } : workspace.nextMarks
                    WritingToolbox(height: viewport.size.height, activeMarks: marks, expandedMarkingSections: $expandedMarkingSections)
                        .frame(width: workspace.isPianoSketch ? 222 : viewport.size.width < 1150 ? 230 : 248)
                }
            }
        }
    }
}

private struct StaffView: NSViewRepresentable {
    @EnvironmentObject var workspace: Workspace
    let spots: SpottingGeometry

    func makeNSView(context: Context) -> NSScrollView {
        StaffScrollView(workspace, spots: spots)
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        (nsView as? StaffScrollView)?.synchronize()
    }
}

private final class StaffDocument: NSView {
    override var isFlipped: Bool { true }
}

private final class StaffScrollView: NSScrollView {
    private struct EntryState: Equatable {
        let tick: Int
        let duration: Int
        let accidental: Int?
        let marks: [Articulation]
        let chord: Bool
        let rest: Bool
        let step: StepSource

        @MainActor init(_ workspace: Workspace) {
            tick = workspace.entryTick
            duration = workspace.duration
            accidental = workspace.accidental
            marks = workspace.nextMarks
            chord = workspace.chord
            rest = workspace.restSelected
            step = workspace.stepSource
        }
    }

    let canvas: StaffCanvas
    private let spots: SpottingGeometry
    private var document = StaffDocument()
    private var positioning = false
    private var viewportWidth: CGFloat = 0
    private var zoom: Double
    private var selected: String
    private var noteIDs: Set<String>
    private var cursor: Int = -1
    private var reviewRevision: Int?
    private var snap: Int
    private var tool: EditorTool
    private var entry: EntryState
    private var anchor: CGPoint?

    init(_ workspace: Workspace, spots: SpottingGeometry) {
        canvas = StaffCanvas(workspace)
        self.spots = spots
        zoom = workspace.zoom
        selected = workspace.selectedTrackID
        noteIDs = workspace.selectedNoteIDs
        snap = workspace.snap
        tool = workspace.tool
        entry = EntryState(workspace)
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
        let priorWidth = viewportWidth
        viewportWidth = contentSize.width
        guard viewportWidth < priorWidth, canvas.workspace.showsWriteToolbox,
              canvas.drag == nil, !canvas.workspace.isPlaying else { return }
        let x = canvas.grid.x(canvas.workspace.entryTick)
        let span = viewportWidth - canvas.grid.origin
        if span > 80, x > contentView.bounds.maxX - 16 {
            scrollTo(CGPoint(x: x - canvas.grid.origin - span * 0.2, y: contentView.bounds.minY))
        }
    }

    private func resizeDocument() {
        guard !positioning else { return }
        positioning = true
        if canvas.staff.fit(height: contentSize.height, width: contentSize.width) {
            canvas.targets.removeAll()
            canvas.restTargets.removeAll()
            canvas.markTargets.removeAll()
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
        if !positioning, canvas.workspace.showsSpotMarkers {
            spots.update(staff: canvas.staff.geometry, offset: contentView.bounds.origin.x)
        }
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
        if workspace.loadingProgress != nil, canvas.drag != nil { canvas.clearDrag() }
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
        let newEntry = EntryState(workspace)
        let entryChanged = entry != newEntry
        let caretMoved = entry.tick != newEntry.tick
        let beganWriting = (workspace.tool == .pencil && tool != .pencil)
            || (newEntry.step == .keyboard && entry.step == .off)
        entry = newEntry
        selected = workspace.selectedTrackID
        noteIDs = workspace.selectedNoteIDs
        tool = workspace.tool
        snap = workspace.snap
        if changed || resized {
            canvas.score = next
            zoom = workspace.zoom
            canvas.staff = EngravingLayout(score: next, zoom: zoom, height: contentSize.height, width: contentSize.width,
                                           piano: workspace.isPianoSketch)
            canvas.targets.removeAll()
            canvas.restTargets.removeAll()
            canvas.markTargets.removeAll()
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
        if toolChanged || entryChanged && canvas.drag == nil {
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
        if caretMoved || beganWriting,
           canvas.showsEntry, canvas.drag == nil, !workspace.isPlaying {
            let x = current.x(entry.tick)
            let span = contentSize.width - current.origin
            if span > 80, x < offset.x + current.origin || x > offset.x + contentSize.width - 16 {
                offset.x = x - current.origin - span * 0.2
            }
        }
        if cursor != workspace.playhead || fresh {
            cursor = workspace.playhead
            let x = current.cursorX(cursor)
            let span = contentSize.width - current.origin
            if workspace.followPlayhead, !canvas.showsEntry || workspace.isPlaying, canvas.drag == nil, span > 80,
               x < offset.x + current.origin || x > offset.x + contentSize.width - 16 {
                offset.x = x - current.origin - span * 0.15
            }
        }
        if offset != contentView.bounds.origin { scrollTo(offset) }
        if workspace.showsSpotMarkers {
            spots.update(staff: canvas.staff.geometry, offset: contentView.bounds.origin.x)
        }
        canvas.updateCursor()
        if reviewRevision != workspace.visibleReview?.current.revision {
            reviewRevision = workspace.visibleReview?.current.revision
            canvas.needsDisplay = true
        }
        if changed || resized || toolChanged || selectionChanged || entryChanged {
            canvas.needsDisplay = true
            window?.invalidateCursorRects(for: canvas)
            canvas.announceSelection()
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

@MainActor
private final class AccessibleHead: NSAccessibilityElement {
    struct ID: Hashable {
        let part: String
        let note: String
    }

    let id: ID
    weak var canvas: StaffCanvas?

    init(id: ID, parent: StaffCanvas) {
        self.id = id
        canvas = parent
        super.init()
        setAccessibilityParent(parent)
        setAccessibilityRole(.button)
        setAccessibilityHelp("Select this note. Option and the left or right arrow select adjacent notes.")
    }

    override func accessibilityPerformPress() -> Bool {
        guard let canvas,
              let part = canvas.workspace.score.tracks.first(where: { $0.id == id.part }),
              let note = part.notes.first(where: { $0.id == id.note }) else { return false }
        canvas.focusNote(note, in: part)
        return true
    }
}

class StaffCanvas: NSView {
    struct MarkTarget {
        let rect: CGRect
        let note: Note
        let mark: Articulation
    }

    let workspace: Workspace
    var score: Score
    var staff: EngravingLayout
    var targets = [Int: [StaffTarget]]()
    var restTargets = [Int: [(rect: CGRect, tick: Int)]]()
    var markTargets = [Int: [MarkTarget]]()
    var drag: ScoreGesture?
    var gestureOrigin: NoteGesture?
    var guide: StaffGuide?
    var positionHints: (row: Int, tick: Int)?
    var marquee: CGRect?
    var cyclePreview: Range<Int>?
    var erased = Set<String>()
    var tracking: NSTrackingArea?
    private let cursor = StaffCursor()
    private var accessibleHeads = [AccessibleHead.ID: AccessibleHead]()
    private var lastAnnouncement: String?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }
    var grid: StaffGeometry { staff.geometry }
    var showsEntry: Bool { workspace.tool == .pencil || workspace.restSelected || workspace.stepSource != .off }
    var offset: CGPoint { frame.origin }
    var visibleBars: Range<Int> {
        let first = max(0, grid.barAt(offset.x + grid.origin) - 1)
        let end = min(grid.barCount, max(first, grid.barAt(frame.maxX) + 2))
        return first..<max(first,end)
    }

    init(_ workspace: Workspace) {
        self.workspace = workspace
        score = workspace.score
        staff = EngravingLayout(score: workspace.score, zoom: workspace.zoom, piano: workspace.isPianoSketch)
        super.init(frame: .zero)
        addSubview(cursor)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(workspace.isPianoSketch ? "Piano sketch" : "Score")
        let help = "Option and the left or right arrow select notes. Drag vertically for pitch or horizontally for time."
        setAccessibilityHelp(workspace.isPianoSketch ? help : help
            + " Drag one percussion note vertically to change its hit. In Select, click a mark to open its playback mapping.")
    }

    required init?(coder: NSCoder) { nil }

    fileprivate func focusNote(_ note: Note, in track: Track) {
        window?.makeFirstResponder(self)
        workspace.chooseTool(.pointer)
        workspace.selectNote(note.id, trackID: track.id)
        workspace.entryTick = note.start + note.duration
        announceSelection()
    }

    func navigateNote(forward: Bool) {
        workspace.navigateNote(forward: forward)
        announceSelection()
    }

    private func positionLabel(_ tick: Int) -> String {
        if tick >= grid.length { return "End of score" }
        let offset = tick % grid.beatTicks
        let beat = (tick % grid.barTicks) / grid.beatTicks + 1
        return "Bar \(tick / grid.barTicks + 1), beat \(beat)" + (offset == 0 ? "" : ", tick \(offset)")
    }

    private func noteLabel(_ note: Note, in track: Track) -> String {
        var details = [track.name, positionLabel(note.start)]
        if let hit = track.percussionHit(note.pitch) {
            details.append(hit.name)
            details.append(track.percussion?.count == 1 ? "Center line" : PercussionHit.positionName(hit.position))
            details.append(hit.head.rawValue + " notehead")
        } else {
            details.append(grid.key.name(note)
                .replacingOccurrences(of: "♯", with: " sharp ")
                .replacingOccurrences(of: "♭", with: " flat "))
        }
        details.append(Workspace.durationName(note.duration))
        details += note.marks.map { $0.title.lowercased() }
        if let direction = note.direction { details.append(direction.rawValue) }
        if note.slurStart { details.append("slur starts") }
        if note.slurEnd { details.append("slur ends") }
        if note.tieToNext { details.append("tied to next") }
        return details.joined(separator: ", ")
    }

    override func accessibilityValue() -> Any? {
        guard let track = workspace.selectedTrack else { return "No parts" }
        if workspace.entering { return workspace.entryDescription }
        let selection = workspace.selectedNotes
        if let first = selection.min(by: { $0.start < $1.start }) {
            let count = selection.count == 1 ? "Selected" : "\(selection.count) notes selected, starting at"
            return "\(count), \(noteLabel(first, in: track))"
        }
        let status = workspace.restSelected ? "Rest selected" : "No notes selected"
        return "\(track.name), \(status), \(positionLabel(workspace.entryTick)), next length \(Workspace.durationName(workspace.duration))"
    }

    func announceSelection() {
        guard let window, window.firstResponder === self || window.firstResponder === window,
              let message = accessibilityValue() as? String,
              message != lastAnnouncement else { return }
        lastAnnouncement = message
        NSAccessibility.post(element: self, notification: .valueChanged)
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    override func accessibilityChildren() -> [Any]? {
        let visible = CGRect(x: offset.x + grid.origin, y: offset.y + grid.header,
                             width: max(0, bounds.width-grid.origin), height: max(0, bounds.height-grid.header))
        var current = [AccessibleHead.ID: AccessibleHead]()
        var children = [AccessibleHead]()
        for i in targets.keys.sorted() where score.tracks.indices.contains(i) {
            let track = score.tracks[i]
            let entries = (targets[i] ?? []).sorted {
                if $0.tick != $1.tick { return $0.tick < $1.tick }
                return track.percussion == nil ? $0.note.pitch < $1.note.pitch : $0.anchor.y > $1.anchor.y
            }
            for hit in entries where visible.contains(hit.anchor) {
                let id = AccessibleHead.ID(part: track.id, note: hit.note.id)
                guard current[id] == nil else { continue }
                let child = accessibleHeads[id] ?? AccessibleHead(id: id, parent: self)
                child.setAccessibilityLabel(noteLabel(hit.note, in: track))
                child.setAccessibilitySelected(workspace.selectedTrackID == track.id && workspace.correcting && workspace.selectedNoteIDs.contains(hit.note.id))
                let radius = grid.space * 0.75
                child.setAccessibilityFrameInParentSpace(CGRect(x: hit.anchor.x - offset.x - radius,
                    y: hit.anchor.y - offset.y - radius, width: radius*2, height: radius*2))
                current[id] = child
                children.append(child)
            }
        }
        accessibleHeads = current
        return children
    }

    func openArticulation(at point: CGPoint, row index: Int) -> Bool {
        guard !workspace.isPianoSketch, workspace.tool == .pointer, score.tracks.indices.contains(index),
              let mark = markTargets[index]?.first(where: { $0.rect.contains(point) }),
              workspace.score.tracks.contains(where: { $0.id == score.tracks[index].id && $0.notes.contains(mark.note) })
        else { return false }
        workspace.selectNote(mark.note.id, trackID: score.tracks[index].id)
        workspace.editSound(trackID: score.tracks[index].id, mark: mark.mark)
        return true
    }

    func updateCursor() {
        let inset = workspace.isPlaying ? 0 : grid.space * 1.45
        let x = grid.cursorX(workspace.playhead) - offset.x - inset
        cursor.isHidden = x < grid.origin || x > bounds.width
        let top = grid.header - 7
        cursor.frame = CGRect(x: x - 7, y: top, width: 14, height: max(0, bounds.height - top))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let pen = StaffInk(context: context, space: grid.space)
        pen.fill(bounds, .scorePaper)
        if !grid.piano {
            pen.fill(.init(x: 0, y: 0, width: grid.labelWidth, height: bounds.height), NSColor(Color.studioBase))
        }
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: grid.header, width: bounds.width, height: max(0, bounds.height - grid.header)))
        context.translateBy(x: 0, y: -offset.y)
        targets.removeAll(keepingCapacity: true)
        restTargets.removeAll(keepingCapacity: true)
        markTargets.removeAll(keepingCapacity: true)
        let solo = score.tracks.contains(where: \.solo)
        for i in staff.rows.indices {
            let row = staff.rows[i]
            guard row.top < frame.maxY, row.bottom > offset.y + grid.header else { continue }
            let track = score.tracks[i]
            let selected = track.id == workspace.selectedTrackID
            let muted = track.mute || solo && !track.solo
            if !grid.piano {
                if selected {
                    pen.fill(.init(x: grid.labelWidth, y: row.top, width: bounds.width, height: row.bottom-row.top),
                             NSColor(srgbRed: 0.91, green: 0.95, blue: 0.98, alpha: 1))
                }
                drawLabel(i, pen, row, track, selected)
            }
            drawStaff(i, pen, row, track, muted: muted, selected: selected)
            if !grid.piano {
                pen.line(grid.labelWidth, row.bottom, bounds.width, row.bottom, NSColor.scoreInk.withAlphaComponent(0.095))
            }
        }
        if grid.piano { drawGrandStaff(pen) }
        context.restoreGState()
        drawGuide(pen)
        drawRuler(pen)
        if score.tracks.isEmpty {
            pen.text("Add a part to start writing", grid.labelWidth + 26, grid.header + 37,
                     .systemFont(ofSize: 15, weight: .medium), .scoreInk, centered: false)
        }
    }

    private func drawLabel(_ i: Int, _ p: StaffInk, _ row: EngravedPart, _ track: Track, _ selected: Bool) {
        let color = NSColor(Color.trackColor(i))
        let rect = CGRect(x: 0, y: row.top, width: grid.labelWidth, height: row.bottom-row.top)
        p.fill(rect, NSColor(Color.studioPanel))
        if selected { p.fill(rect, color.withAlphaComponent(0.14)) }
        p.fill(CGRect(x: 0, y: row.top, width: 3, height: rect.height), color)
        let sub = selected ? NSColor(srgbRed: 0.85, green: 0.89, blue: 0.93, alpha: 1)
                           : NSColor(srgbRed: 0.71, green: 0.75, blue: 0.79, alpha: 1)
        let name = nameButton(row: row).insetBy(dx: 4, dy: 0)
        p.text(track.name, name.minX, name.midY, .systemFont(ofSize: 12.5, weight: .semibold),
               selected ? .white : .headerInk, centered: false, limit: name.width)
        for (slot, active) in [track.mute, track.solo].enumerated() {
            let face = button(row: row, slot: slot).insetBy(dx: 2.5, dy: 3)
            let on = NSColor(slot == 0 ? Color.studioAccent : Color.studioLoop)
            p.fill(face, active ? on : NSColor.white.withAlphaComponent(selected ? 0.1 : 0.07), radius: 3)
            p.text(slot == 0 ? "M" : "S", face.midX, face.midY, .systemFont(ofSize: 10, weight: .semibold),
                   active ? .scoreInk : selected ? .headerInk : NSColor(white: 0.82, alpha: 1))
        }
        let assignment = track.currentSound
        drawSoundName(assignment, in: soundButton(row: row),
                      ink: assignment.unavailable ? NSColor(Color.studioLoop) : sub, pen: p)
        let more = moreButton(row: row)
        for offset in -1...1 { p.dot(more.midX + CGFloat(offset)*4.5, more.midY, 1.4, sub) }
        p.line(0, row.bottom, rect.maxX, row.bottom, NSColor.black.withAlphaComponent(0.34))
        p.line(rect.maxX - 0.5, row.top, rect.maxX - 0.5, row.bottom, .black)
    }

    private func drawSoundName(_ sound: SoundPreset, in rect: CGRect, ink: NSColor, pen: StaffInk) {
        let font = NSFont.systemFont(ofSize: 11)
        let limit = rect.width - 25
        var title = (sound.unavailable ? "⚠ " + sound.name : sound.name) as NSString
        if title.size(withAttributes: [.font: font]).width > limit,
           sound == .builtIn(program: sound.program) || sound == .drumKit {
            title = String(sound.name.dropFirst("Built-in ".count)) as NSString
        }
        let size = title.size(withAttributes: [.font: font])
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        title.draw(in: CGRect(x: rect.minX + 4, y: rect.midY - size.height / 2, width: limit, height: size.height + 1),
                   withAttributes: [.font: font, .foregroundColor: ink, .paragraphStyle: style])
        let x = rect.minX + 11 + min(limit, size.width)
        pen.line(x, rect.midY-3, x+3, rect.midY, ink, 1.2)
        pen.line(x, rect.midY+3, x+3, rect.midY, ink, 1.2)
    }

    func nameButton(row: EngravedPart) -> CGRect {
        let mute = button(row: row, slot: 0)
        return CGRect(x: 7, y: mute.minY, width: mute.minX - 7, height: mute.height)
    }

    func moreButton(row: EngravedPart) -> CGRect {
        let solo = button(row: row, slot: 1)
        return solo.offsetBy(dx: 0, dy: solo.height)
    }

    func soundButton(row: EngravedPart) -> CGRect {
        let more = moreButton(row: row)
        return CGRect(x: 7, y: more.minY, width: more.minX - 7, height: more.height)
    }

    func button(row: EngravedPart, slot: Int) -> CGRect {
        let height = min(22, (row.bottom - row.top) / 2)
        return CGRect(x: grid.labelWidth - 7 - CGFloat(2 - slot)*23, y: (row.top + row.bottom)/2 - height,
                      width: 23, height: height)
    }

    var plusButton: CGRect {
        CGRect(x: grid.labelWidth - 55, y: (grid.header-24)/2, width: 23, height: 24)
    }

    var minusButton: CGRect {
        CGRect(x: grid.labelWidth - 30, y: (grid.header-24)/2, width: 23, height: 24)
    }

    private func drawStaff(_ index: Int, _ p: StaffInk, _ row: EngravedPart,
                           _ track: Track, muted: Bool, selected: Bool) {
        let y = row.center
        let s = grid.space
        let start = grid.staffStart
        let lineColor = NSColor.scoreInk.withAlphaComponent(muted ? 0.32 : 0.61)
        let ink = NSColor.scoreInk.withAlphaComponent(muted ? 0.43 : 1)
        let end = min(bounds.width, grid.end - offset.x)
        let barHeight = row.singleLine ? s : 2 * s
        for n in row.lines {
            let yy = y + s*CGFloat(n)
            p.line(start, yy, end, yy, lineColor, max(0.66, s*0.085))
        }
        p.line(start, y-barHeight, start, y+barHeight, lineColor, 1.05)
        if row.percussion != nil {
            p.percussionClef(x: start + 1.98*s, y: y, ink: ink)
        } else {
            p.clef(track.clef, x: start + 1.98*s, y: y, ink: grid.piano && selected ? .selectedInk : .scoreInk)
            for (j, step) in grid.key.signature(track.clef).enumerated() {
                p.accidental(grid.key.fifths.signum(), x: start + s*(4.3 + 1.12*CGFloat(j)),
                             y: y - 0.5*s*CGFloat(step), ink: ink)
            }
        }
        let f = p.serif(s*2.62)
        let meterX = grid.origin - (score.numerator > 9 || score.denominator > 9 ? 2.05 : 1.42)*s
        p.text(String(score.numerator), meterX, y-s, f, ink)
        p.text(String(score.denominator), meterX, y+s, f, ink)
        let ctx = p.context
        ctx.saveGState()
        ctx.clip(to: CGRect(x: grid.origin, y: row.top, width: max(0, bounds.width-grid.origin), height: row.bottom-row.top))
        ctx.translateBy(x: -offset.x, y: 0)
        if selected, showsEntry { drawEntry(p, row: row) }
        var marks = [MarkTarget]()
        let painter = StaffMeasurePainter(pen: p, row: row, grid: grid,
                                          selected: selected && workspace.correcting ? workspace.selectedNoteIDs : [], ink: ink,
                                          restTick: selected && workspace.restSelected ? workspace.entryTick : nil) {
            marks.append(MarkTarget(rect: $0, note: $1, mark: $2))
        }
        var hits = [StaffTarget]()
        var rests = [(rect: CGRect, tick: Int)]()
        for bar in visibleBars {
            let x = grid.barX(bar)
            if bar > 0 { p.line(x, y-barHeight, x, y+barHeight, lineColor, max(0.88, s*0.115)) }
            painter.render(bar, targets: &hits, rests: &rests)
        }
        painter.drawSlurs(in: visibleBars)
        targets[index] = hits
        restTargets[index] = rests
        markTargets[index] = marks
        let right = grid.end
        p.line(right-0.51*s, y-barHeight, right-0.51*s, y+barHeight, ink, 0.12*s)
        p.line(right, y-barHeight, right, y+barHeight, ink, 0.33*s)
        ctx.restoreGState()
    }

    private func drawEntry(_ p: StaffInk, row: EngravedPart) {
        let s = grid.space
        let ink = NSColor.selectedInk
        let unit = max(1, workspace.snap)
        let y = row.center
        let ctx = p.context
        ctx.saveGState()
        ctx.setLineDash(phase: 0, lengths: [2, 3])
        for bar in visibleBars {
            let first = bar * grid.barTicks
            var lastX = -CGFloat.infinity
            for tick in stride(from: first, to: first + grid.barTicks, by: unit) {
                let x = grid.x(tick)
                guard x - lastX > 7 else { continue }
                let strong = (tick - first).isMultiple(of: grid.beatTicks)
                p.line(x, y - s*3.2, x, y + s*3.2, ink.withAlphaComponent(strong ? 0.24 : 0.15), 0.8)
                lastX = x
            }
        }
        ctx.restoreGState()
        let tick = min(grid.length, max(0, workspace.entryTick))
        let x = grid.x(tick) - s * 0.87
        let top = y - 3.25*s
        let bottom = y + 3.25*s
        let width = min(6, s*0.74)
        p.line(x, top, x, bottom, ink, 1.6)
        for edge in [top, bottom] {
            p.line(x - 0.8, edge, x + width, edge, ink, 1.6)
        }
    }

    private func drawPartControls(_ p: StaffInk) {
        let h = grid.header
        p.text("Parts", 11, h*0.5, .systemFont(ofSize: 11, weight: .semibold), .headerInk, centered: false)
        p.text(String(score.tracks.count), 47, h*0.5, .monospacedDigitSystemFont(ofSize: 11, weight: .medium),
               NSColor(white: 0.7, alpha: 1), centered: false)
        let add = plusButton
        let accent = NSColor(Color.studioAccent)
        p.line(add.midX-5, add.midY, add.midX+5, add.midY, accent, 1.45)
        p.line(add.midX, add.midY-5, add.midX, add.midY+5, accent, 1.45)
        let remove = minusButton
        p.line(remove.midX-5, remove.midY, remove.midX+5, remove.midY,
               .headerInk.withAlphaComponent(workspace.selectedTrack == nil ? 0.31 : 1), 1.45)
    }

    private func drawRuler(_ p: StaffInk) {
        let h = grid.header
        let w = bounds.width
        let c = p.context
        p.fill(.init(x: 0, y: 0, width: w, height: h), NSColor(Color.studioBase))
        if !grid.piano {
            p.fill(.init(x: 0, y: 0, width: grid.labelWidth, height: h), NSColor(Color.studioPanel))
            drawPartControls(p)
        }
        p.line(0, h - 0.5, w, h - 0.5, .black)
        p.text("Bars", (grid.origin + grid.labelWidth) * 0.5, h*0.5,
               .systemFont(ofSize: 10.5, weight: .medium), NSColor(white: 0.75, alpha: 1))
        c.saveGState()
        c.clip(to: CGRect(x: grid.origin, y: 0, width: max(0, w-grid.origin), height: h))
        c.translateBy(x: -offset.x, y: 0)
        if let review = workspace.visibleReview {
            for bars in review.barRanges(in: score) {
                let x = grid.barX(bars.lowerBound)
                let width = grid.barX(bars.upperBound) - x
                let tint = NSColor(Color.studioAccent)
                p.fill(.init(x: x, y: h-23, width: width, height: 23), tint.withAlphaComponent(0.16))
                p.fill(.init(x: x, y: h-3, width: width, height: 3), tint)
            }
        }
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
