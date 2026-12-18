import AppKit
import ScoreCore
import SwiftUI

struct SpottingOverviewScale: Equatable {
    let width: CGFloat
    let duration: Double
    let length: Int

    init(score: Score, width: CGFloat) {
        self.width = max(1, width)
        length = score.lengthTicks
        duration = score.seconds(at: length)
    }

    func x(_ seconds: Double) -> CGFloat? {
        guard duration > 0, seconds >= 0, seconds <= duration else { return nil }
        return CGFloat(seconds / duration) * width
    }

    func tick(_ x: CGFloat) -> Int {
        Int((min(1, max(0, x / width)) * CGFloat(length)).rounded())
    }

    func span(_ spot: Spot, in score: Score) -> Range<CGFloat>? {
        guard let start = x(spot.elapsed(in: score)),
              let end = spot.endSeconds ?? spot.endTick.map({ score.seconds(at: $0) }),
              let stop = x(min(duration, end)), stop > start else { return nil }
        return start..<stop
    }

    func pins(_ ordered: [Spot], in score: Score, selected: String?) -> [SpottingGeometry.Pin] {
        SpottingGeometry.grouped(ordered, right: width + 30, selected: selected) { x($0.elapsed(in: score)) }
    }
}

struct SpottingOverview: View {
    @EnvironmentObject private var w: Workspace
    @State private var scrub: CGFloat?

    var body: some View {
        GeometryReader { area in
            let scale = SpottingOverviewScale(score: w.score, width: area.size.width)
            let position = w.spotPosition
            let elapsed = position.seconds ?? w.score.seconds(at: position.tick)
            ZStack(alignment: .topLeading) {
                SpottingRuler(scale: scale).equatable()
                SpottingMusic(tracks: w.score.tracks, length: scale.length)
                    .equatable()
                    .frame(height: 33)
                    .offset(y: 53)
                SpottingOverviewMarkers(scale: scale, score: w.score, ordered: w.orderedSpots, selection: w.spotID)
                    .equatable()
                if let x = scrub ?? scale.x(elapsed) {
                    cursor
                        .offset(x: x - 7, y: 48)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .backgroundPreferenceValue(SpottingMarkerBounds.self) { markers in
                GeometryReader { geo in
                    seekSurface(scale, excluding: markers.map { geo[$0] }, elapsed: elapsed)
                }
            }
        }
        .padding(.horizontal, 22)
        .frame(height: 91)
        .background(Color.studioBase)
        .overlay(alignment: .bottom) { Color.black.opacity(0.4).frame(height: 1) }
        .clipped()
    }

    private func seekSurface(_ scale: SpottingOverviewScale, excluding markers: [CGRect], elapsed: Double) -> some View {
        SpottingSeekSurface(markers: markers) { location, phase in
            if phase == .leftMouseDown { w.finishSpotEditing() }
            scrub = phase == .leftMouseUp ? nil : min(scale.width, max(0, location))
            let tick = scale.tick(location)
            if phase == .leftMouseUp || (!w.isPlaying && !w.isLoading) {
                if w.isPreviewing || w.playhead != tick { w.seek(to: tick) }
            }
        }
        .frame(width: scale.width, height: 91)
        .accessibilityElement()
        .accessibilityLabel("Spotting overview")
        .accessibilityValue(Score.elapsedTime(elapsed))
        .accessibilityAdjustableAction { direction in
            w.finishSpotEditing()
            let beat = Score.ppq * 4 / w.score.denominator
            let tick = min(w.spotPosition.tick, scale.length)
            switch direction {
            case .increment: w.seek(to: tick + beat)
            case .decrement: w.seek(to: tick - beat)
            @unknown default: break
            }
        }
        .help("Click or drag to seek")
    }

    private var cursor: some View {
        Canvas { context, size in
            let x = size.width / 2
            var marker = Path()
            marker.move(to: CGPoint(x: x - 5, y: 0))
            marker.addLine(to: CGPoint(x: x + 5, y: 0))
            marker.addLine(to: CGPoint(x: x + 5, y: 5))
            marker.addLine(to: CGPoint(x: x, y: 10))
            marker.addLine(to: CGPoint(x: x - 5, y: 5))
            marker.closeSubpath()
            let line = Path(CGRect(x: x - 1, y: 9, width: 2, height: size.height - 9))
            context.stroke(marker, with: .color(.studioBase), lineWidth: 2)
            context.stroke(line, with: .color(.studioBase), lineWidth: 2)
            context.fill(line, with: .color(.studioCursor))
            context.fill(marker, with: .color(.studioCursor))
        }
        .frame(width: 14, height: 43)
    }
}

private struct SpottingSeekSurface: NSViewRepresentable {
    let markers: [CGRect]
    let move: (CGFloat, NSEvent.EventType) -> Void

    func makeNSView(context: Context) -> SpottingScrubber { SpottingScrubber() }

    func updateNSView(_ view: SpottingScrubber, context: Context) {
        view.markers = markers
        view.move = move
    }
}

final class SpottingScrubber: NSView {
    var markers: [CGRect] = []
    var move: (CGFloat, NSEvent.EventType) -> Void = { _, _ in }
    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return markers.contains(where: { $0.contains(local) }) ? nil : super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) { seek(event) }
    override func mouseDragged(with event: NSEvent) { seek(event) }
    override func mouseUp(with event: NSEvent) { seek(event) }

    private func seek(_ event: NSEvent) {
        move(convert(event.locationInWindow, from: nil).x, event.type)
    }
}

private struct SpottingRuler: View, Equatable {
    let scale: SpottingOverviewScale

    var body: some View {
        Canvas { context, size in
            guard scale.duration > 0 else { return }
            let target = scale.duration / max(1, Double(size.width) / 76)
            let order = pow(10.0, floor(log10(target)))
            let step = order * (target <= order ? 1 : target <= order * 2 ? 2 : target <= order * 5 ? 5 : 10)
            func label(_ seconds: Double, at x: CGFloat, anchor: UnitPoint) {
                let clock = Score.elapsedTime(seconds)
                let time = clock.hasSuffix(".000") ? String(clock.dropLast(4)) : clock
                let text = Text(time).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundColor(.secondary)
                context.draw(text, at: CGPoint(x: x, y: 10), anchor: anchor)
            }
            label(0, at: 0, anchor: .leading)
            if size.width >= 135 { label(scale.duration, at: size.width, anchor: .trailing) }
            let unit = step / 4
            for i in 0...Int(scale.duration / unit) {
                let elapsed = Double(i) * unit
                guard let x = scale.x(elapsed) else { continue }
                let major = i.isMultiple(of: 4)
                let line = CGRect(x: x, y: 19, width: 1, height: major ? size.height - 19 : 4)
                context.fill(Path(line), with: .color(major ? .white.opacity(0.1) : .studioLine))
                if major, x >= 68, x < size.width - 100 { label(elapsed, at: x, anchor: .center) }
            }
        }
        .allowsHitTesting(false)
    }
}

private struct SpottingOverviewMarkers: View, Equatable {
    let scale: SpottingOverviewScale
    let score: Score
    let ordered: [Spot]
    let selection: String?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.scale == rhs.scale && lhs.selection == rhs.selection && lhs.ordered == rhs.ordered
    }

    var body: some View {
        let selected = ordered.first(where: { $0.id == selection })?.id ?? ordered.first?.id
        let pins = scale.pins(ordered, in: score, selected: selected)
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                for spot in ordered {
                    guard let span = scale.span(spot, in: score) else { continue }
                    let width = max(1, span.upperBound - span.lowerBound)
                    let color = spot.exceedsScore(score) ? Color.studioLoop : .studioAccent
                    let active = spot.id == selected
                    let rail = CGRect(x: span.lowerBound, y: active ? 49 : 46, width: width, height: active ? 3 : 2)
                    context.fill(Path(rail), with: .color(color.opacity(active ? 1 : 0.52)))
                    if active {
                        let region = CGRect(x: rail.minX, y: rail.maxY, width: width, height: size.height - rail.maxY)
                        context.fill(Path(region), with: .color(color.opacity(0.1)))
                    }
                }
                for pin in pins {
                    var guide = Path()
                    guide.move(to: CGPoint(x: pin.x, y: 46))
                    guide.addLine(to: CGPoint(x: pin.x, y: size.height - 5))
                    let color = pin.id == selected ? Color.studioAccent : Color.white.opacity(0.33)
                    context.stroke(guide, with: .color(color), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                }
            }
            .allowsHitTesting(false)
            ForEach(pins) { pin in
                SpottingMarker(pin: pin, selected: pin.id == selected, movable: false)
                    .offset(x: pin.x - 10, y: 22)
            }
        }
    }
}

private struct SpottingMusic: View, Equatable {
    let tracks: [Track]
    let length: Int

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.1)))
            let parts = tracks.indices.filter { !tracks[$0].notes.isEmpty }
            guard !parts.isEmpty, length > 0 else { return }
            let solo = tracks.contains(where: \.solo)
            let bands = min(8, parts.count)
            let row = size.height / CGFloat(bands)
            let height = min(3, row * 0.46)
            let scale = size.width / CGFloat(length)
            let budget = max(2, min(4096, Int(size.width * 8) / parts.count))
            for (index, part) in parts.enumerated() {
                let track = tracks[part]
                let count = min(budget, track.notes.count)
                let samples = (0..<count).map { $0 * (track.notes.count - 1) / max(1, count - 1) }
                let low = samples.lazy.map { track.notes[$0].pitch }.min() ?? 60
                let high = samples.lazy.map { track.notes[$0].pitch }.max() ?? 60
                let center = CGFloat(high + low) / 2
                let unit = min(1.5, (row - height - 1) / CGFloat(max(1, high - low)))
                let y = (CGFloat(index * bands / parts.count) + 0.5) * row - height / 2
                var path = Path()
                for sample in samples {
                    let note = track.notes[sample]
                    let x = CGFloat(note.start) * scale
                    let width = max(1, CGFloat(note.duration) * scale - 1)
                    path.addRect(CGRect(x: x, y: y + (center - CGFloat(note.pitch)) * unit, width: width, height: height))
                }
                let silent = track.mute || (solo && !track.solo)
                context.fill(path, with: .color(.trackColor(part).opacity(silent ? 0.22 : 0.86)))
            }
        }
        .allowsHitTesting(false)
    }
}
