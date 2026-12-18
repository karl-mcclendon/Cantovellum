import AppKit
import ScoreCore
import SwiftUI

final class SpottingGeometry: ObservableObject {
    private var staff: StaffGeometry?
    private var keyWidth: CGFloat = 60
    private var scale: CGFloat = 0.2
    private var offset: CGFloat = 0
    private var pending = false

    var leading: CGFloat { staff?.origin ?? keyWidth }

    func update(staff: StaffGeometry, offset: CGFloat) {
        self.staff = staff
        self.offset = offset
        notify()
    }

    func update(keyWidth: CGFloat, scale: CGFloat, offset: CGFloat) {
        guard keyWidth != self.keyWidth || scale != self.scale || offset != self.offset else { return }
        self.keyWidth = keyWidth
        self.scale = scale
        self.offset = offset
        notify()
    }

    private func notify() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            self?.pending = false
            self?.objectWillChange.send()
        }
    }

    func x(_ tick: Int) -> CGFloat {
        (staff?.x(tick) ?? (keyWidth + CGFloat(tick) * scale)) - offset
    }

    func tick(_ x: CGFloat) -> Int {
        staff?.tick(x + offset) ?? max(0, Int(((x + offset - keyWidth) / scale).rounded()))
    }

    struct Pin: Identifiable {
        var id: String { spot.id }
        var x: CGFloat
        var spot: Spot
        var group: [Spot]
        var width: CGFloat = 0
    }

    func pins(_ spots: [Spot], in score: Score, width: CGFloat, selected: String?) -> [Pin] {
        let duration = score.seconds(at: score.lengthTicks)
        return Self.grouped(spots, right: width + 10, selected: selected) { spot in
            guard spot.elapsed(in: score) <= duration else { return nil }
            let x = self.x(spot.start(in: score))
            guard x >= leading, x <= width else { return nil }
            return min(width - 10, x)
        }
    }

    static func grouped(_ spots: [Spot], right: CGFloat, selected: String?, position: (Spot) -> CGFloat?) -> [Pin] {
        var result: [Pin] = []
        for spot in spots {
            guard let anchor = position(spot) else { continue }
            if let prior = result.last, anchor - prior.x < 56 {
                let index = result.count - 1
                result[index].group.append(spot)
                if spot.id == selected {
                    result[index].spot = spot
                    result[index].x = anchor
                }
            } else {
                result.append(Pin(x: anchor, spot: spot, group: [spot]))
            }
        }
        for i in result.indices {
            let edge = i + 1 < result.count ? result[i + 1].x - 3 : right
            result[i].width = min(160, edge - result[i].x)
        }
        return result
    }

    func span(_ spot: Spot, in score: Score, width: CGFloat) -> Range<CGFloat>? {
        guard let end = spot.end(in: score) else { return nil }
        let left = max(leading, x(spot.start(in: score)))
        let right = min(width, x(min(end, score.lengthTicks)))
        return left < right ? left..<right : nil
    }
}

struct SpottingLane: View {
    @EnvironmentObject private var w: Workspace
    @ObservedObject var geometry: SpottingGeometry
    @State private var dragTick: Int?

    var body: some View {
        GeometryReader { area in
            let selected = w.selectedSpot?.id
            let pins = geometry.pins(w.orderedSpots, in: w.score, width: area.size.width, selected: selected)
            ZStack(alignment: .topLeading) {
                ranges(selected: selected)
                header
                ForEach(pins) { pin in
                    SpottingMarker(pin: pin, selected: pin.id == selected, movable: true)
                        .highPriorityGesture(move(pin.spot))
                        .offset(x: pin.x - 10, y: 2)
                }
                if let dragTick {
                    let x = geometry.x(dragTick)
                    Color.studioAccent.frame(width: 1).offset(x: x)
                    Text(w.score.compositionTime(dragTick))
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color.studioBase)
                        .frame(width: 112, height: 25)
                        .background(Color.studioAccent, in: RoundedRectangle(cornerRadius: 5))
                        .offset(x: min(max(geometry.leading, x + 3), area.size.width - 113), y: 4)
                }
            }
        }
        .frame(height: 34)
        .background(Color.studioPanel)
        .overlay(alignment: .bottom) { Color.black.opacity(0.4).frame(height: 1) }
        .clipped()
    }

    private var header: some View {
        HStack(spacing: 6) {
            if geometry.leading > 120 {
                Text("Spotting").font(.system(size: 11, weight: .semibold))
                Spacer()
            }
            Button(action: w.addSpotAtPlayhead) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 24, height: 22)
                    .foregroundStyle(Color.studioAccent)
                    .background(Color.studioRaised, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
            .help("Add spot at playhead  ⇧⌘M")
            .accessibilityLabel("Add spot at playhead")
        }
        .padding(.horizontal, 12)
        .frame(width: geometry.leading, height: 34)
        .background(Color.studioPanel)
    }

    private func ranges(selected: String?) -> some View {
        Canvas { context, area in
            var others = Path()
            var active = Path()
            for spot in w.score.spots {
                guard let range = geometry.span(spot, in: w.score, width: area.width) else { continue }
                let left = range.lowerBound
                let length = range.upperBound - left
                if spot.id == selected {
                    active.addRect(CGRect(x: left, y: area.height - 4, width: max(1, length), height: 3))
                } else {
                    others.addRect(CGRect(x: left, y: area.height - 7, width: max(1, length), height: 2))
                }
            }
            context.fill(others, with: .color(.studioAccent.opacity(0.45)))
            context.fill(active, with: .color(.studioAccent))
        }
    }

    private func move(_ spot: Spot) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { event in
                let x = geometry.x(spot.start(in: w.score)) + event.translation.width
                let raw = geometry.tick(x)
                let target = NSEvent.modifierFlags.contains(.option) ? raw : w.snapped(raw)
                dragTick = spot.moved(to: target, in: w.score).tick
            }
            .onEnded { _ in
                defer { dragTick = nil }
                guard let dragTick, w.score.spots.contains(spot) else { return }
                w.moveSpot(spot.id, to: dragTick)
            }
    }
}

struct SpottingMarkerBounds: PreferenceKey {
    static let defaultValue: [Anchor<CGRect>] = []

    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value.append(contentsOf: nextValue())
    }
}

struct SpottingMarker: View {
    @EnvironmentObject private var w: Workspace
    let pin: SpottingGeometry.Pin
    let selected: Bool
    let movable: Bool

    var body: some View {
        let color = selected ? Color.studioAccent : Color.white.opacity(0.76)
        let label = HStack(spacing: 6) {
            Image(systemName: selected ? "diamond.fill" : "diamond").font(.system(size: 11))
                .frame(width: 12)
            if pin.width > 32 {
                if pin.group.count > 1 {
                    Text("×\(pin.group.count)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
                }
                if pin.group.count == 1 || pin.width > 70 { Text(pin.spot.displayTitle).lineLimit(1) }
            }
        }
        .font(.system(size: 12, weight: selected ? .semibold : .medium))
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .frame(height: 24)
        .foregroundStyle(color)
        .background(selected ? Color.studioAccent.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .anchorPreference(key: SpottingMarkerBounds.self, value: .bounds) { movable ? [] : [$0] }
        .frame(maxWidth: pin.width, alignment: .leading)
        let title = pin.group.count == 1 ? pin.spot.displayTitle : "\(pin.group.count) nearby spots · \(pin.spot.displayTitle)"
        return Button {
            guard pin.group.count > 1 else { w.openSpot(pin.id); return }
            let menu = NSMenu(title: "Nearby Spots")
            for spot in pin.group {
                let name = "\(Score.elapsedTime(spot.elapsed(in: w.score)))   \(spot.displayTitle)"
                menu.command(name, checked: { w.selectedSpot?.id == spot.id }) { w.openSpot(spot.id) }
            }
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        } label: { label }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(Score.elapsedTime(pin.spot.elapsed(in: w.score)))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .help(movable ? "\(title) · Drag to move. Hold Option to ignore the grid." : "\(title) · \(Score.elapsedTime(pin.spot.elapsed(in: w.score)))")
    }
}
