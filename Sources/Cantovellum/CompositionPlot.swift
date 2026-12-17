import SwiftUI
import ScoreCore

struct ControllerPlot: View {
    let score: Score
    let events: [Control]
    let number: Int
    let tool: ControllerTool
    let grid: Int
    let color: Color
    let firstBar: Int
    let bars: Int
    let playhead: Int
    let selected: Int?
    @Binding var stroke: ControllerStroke?
    let seek: (Int) -> Void
    let finish: (ControllerStroke) -> Void
    @State private var hover: CGPoint?

    private var start: Int { firstBar * score.ticksPerBar }
    private var end: Int { (firstBar + bars) * score.ticksPerBar }
    private var visible: [Control] {
        var result = events.filter { (start...end).contains($0.tick) }
        if let previous = events.last(where: { $0.tick < start }) { result.insert(previous, at: 0) }
        return result
    }

    var body: some View {
        GeometryReader { proxy in
            let area = PlotArea(size: proxy.size, start: start, end: end, limit: score.lengthTicks)
            let original = visible
            let preview = stroke?.applying(to: original) ?? original
            Canvas { context, _ in
                drawGrid(&context, area)
                drawEvents(&context, area, preview)
                if (start...end).contains(playhead) {
                    context.stroke(area.vertical(playhead), with: .color(.studioCursor), lineWidth: 1.5)
                }
            }
            .overlay(alignment: .bottom) {
                HStack {
                    Text("\(events.count) points  ·  Click the ruler to seek")
                    Spacer()
                    if let point = stroke?.last ?? hover.map({ sample($0, area) }) {
                        Text("\(score.compositionTime(point.tick))    Tick \(point.tick)    Value \(point.value)")
                            .foregroundStyle(color)
                    }
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.bottom, 6)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let p) = phase, area.bounds.contains(p) { hover = p } else { hover = nil }
            }
            .gesture(gesture(area, original))
        }
        .background(Color.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.studioLine))
        .accessibilityLabel("CC \(number) from bar \(firstBar + 1) to \(firstBar + bars)")
        .onDisappear { stroke = nil }
    }

    private func drawGrid(_ context: inout GraphicsContext, _ area: PlotArea) {
        let bounds = area.bounds
        let beat = Score.ppq * 4 / score.denominator
        for tick in stride(from: start, to: end, by: beat) {
            let bar = tick % score.ticksPerBar == 0
            if bar {
                let label = Text("\(tick / score.ticksPerBar + 1)").font(.caption.weight(.semibold))
                context.draw(label, at: CGPoint(x: area.x(tick) + 3, y: 12), anchor: .leading)
            }
            context.stroke(area.vertical(tick), with: .color(.white.opacity(bar ? 0.23 : 0.07)))
        }
        if grid < beat, area.x(start + grid) - bounds.minX > 7 {
            for tick in stride(from: start, to: end, by: grid) where (tick - start) % beat != 0 {
                context.stroke(area.vertical(tick), with: .color(.white.opacity(0.035)))
            }
        }
        for level in [0, 32, 64, 96, 127] {
            let y = area.y(level)
            let threshold = number == 64 && level == 64
            let label = Text("\(level)").font(.caption.monospacedDigit()).foregroundColor(.secondary)
            context.draw(label, at: CGPoint(x: 30, y: y), anchor: .trailing)
            let line = Path(CGRect(x: bounds.minX, y: y, width: bounds.width, height: 1))
            context.fill(line, with: .color(threshold ? .studioLoop.opacity(0.65) : .studioLine))
        }
        if let stroke, stroke.tool == .erase {
            let x = area.x(stroke.range.lowerBound)
            let width = max(1, area.x(stroke.range.upperBound) - x)
            let span = CGRect(x: x, y: bounds.minY, width: width, height: bounds.height)
            context.fill(Path(span), with: .color(.studioCursor.opacity(0.25)))
        }
    }

    private func drawEvents(_ context: inout GraphicsContext, _ area: PlotArea, _ points: [Control]) {
        guard let first = points.first else { return }
        let x = area.x(max(first.tick, start))
        var curve = Path()
        var y = area.y(first.value)
        curve.move(to: CGPoint(x: x, y: y))
        for event in points.dropFirst() {
            let x = area.x(event.tick)
            curve.addLine(to: CGPoint(x: x, y: y))
            y = area.y(event.value)
            curve.addLine(to: CGPoint(x: x, y: y))
        }
        curve.addLine(to: CGPoint(x: area.bounds.maxX, y: y))
        context.stroke(curve, with: .color(color), lineWidth: 1.6)
        curve.addLine(to: CGPoint(x: area.bounds.maxX, y: area.bounds.maxY))
        curve.addLine(to: CGPoint(x: x, y: area.bounds.maxY))
        curve.closeSubpath()
        context.fill(curve, with: .color(color.opacity(0.12)))
        for event in points where event.tick >= start {
            let active = (stroke?.last.tick ?? selected) == event.tick
            let radius: CGFloat = active ? 5 : 3.5
            let dot = CGRect(x: area.x(event.tick) - radius, y: area.y(event.value) - radius,
                             width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: dot), with: .color(active ? .white : color))
            context.stroke(Path(ellipseIn: dot), with: .color(.studioBase))
        }
    }

    private func sample(_ p: CGPoint, _ area: PlotArea) -> Control {
        let snap = tool == .erase ? 1 : grid
        return Control(tick: area.tick(p.x, snap: snap), number: number, value: area.value(p.y))
    }

    private func gesture(_ area: PlotArea, _ original: [Control]) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { event in
                let origin = event.startLocation
                guard area.bounds.insetBy(dx: -6, dy: -6).contains(origin) else { return }
                if stroke == nil {
                    var initial = sample(origin, area)
                    if tool == .move || tool == .erase {
                        if let hit = area.closest(to: origin, in: original) { initial = hit }
                        else if tool == .move || abs(event.translation.width) < 3 { return }
                    }
                    stroke = ControllerStroke(tool: tool, start: initial)
                }
                guard var active = stroke else { return }
                if tool == .move || tool == .erase {
                    if hypot(event.translation.width, event.translation.height) < 3 { return }
                }
                active.extend(to: sample(event.location, area), grid: grid)
                stroke = active
            }
            .onEnded { event in
                if let active = stroke {
                    stroke = nil
                    finish(active)
                } else if event.startLocation.y < area.bounds.minY - 6 {
                    seek(area.tick(event.location.x, snap: grid))
                }
            }
    }
}

private struct PlotArea {
    let bounds: CGRect
    let start: Int
    let end: Int
    let limit: Int

    init(size: CGSize, start: Int, end: Int, limit: Int) {
        bounds = CGRect(x: 38, y: 27, width: max(1, size.width - 52), height: max(1, size.height - 61))
        self.start = start
        self.end = end
        self.limit = limit
    }

    func x(_ tick: Int) -> CGFloat {
        bounds.minX + CGFloat(tick - start) * bounds.width / CGFloat(end - start)
    }

    func y(_ value: Int) -> CGFloat {
        bounds.maxY - CGFloat(value) / 127 * bounds.height
    }

    func tick(_ x: CGFloat, snap: Int) -> Int {
        let offset = (x - bounds.minX) / bounds.width * CGFloat(end - start)
        return min(limit - 1, end, start + max(0, Int((offset / CGFloat(snap)).rounded()) * snap))
    }

    func value(_ y: CGFloat) -> Int {
        min(127, max(0, Int(((bounds.maxY - y) / bounds.height * 127).rounded())))
    }

    func vertical(_ tick: Int) -> Path {
        Path { path in
            path.move(to: CGPoint(x: x(tick), y: bounds.minY))
            path.addLine(to: CGPoint(x: x(tick), y: bounds.maxY))
        }
    }

    func closest(to location: CGPoint, in points: [Control]) -> Control? {
        var distance: CGFloat = 10
        var chosen: Control?
        for point in points where point.tick >= start {
            let d = hypot(x(point.tick) - location.x, y(point.value) - location.y)
            if d <= distance {
                distance = d
                chosen = point
            }
        }
        return chosen
    }
}

