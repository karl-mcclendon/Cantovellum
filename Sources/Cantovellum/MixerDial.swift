import SwiftUI

enum DialScale: Equatable {
    case send, pan
    case linear(ClosedRange<Double>)
    case logarithmic(ClosedRange<Double>)

    var range: ClosedRange<Double> {
        switch self {
        case .send: return -60...0
        case .pan: return -100...100
        case let .linear(range), let .logarithmic(range): return range
        }
    }

    func position(for value: Double) -> Double {
        let lower = range.lowerBound
        let upper = range.upperBound
        switch self {
        case .send:
            let db = value > 0 ? max(lower, 20 * log10(value)) : lower
            return (db - lower) / (upper - lower)
        case .logarithmic:
            return log(value / lower) / log(upper / lower)
        case .linear, .pan:
            return (value - lower) / (upper - lower)
        }
    }

    func value(at position: Double) -> Double {
        let fraction = min(1, max(0, position))
        let lower = range.lowerBound
        let upper = range.upperBound
        switch self {
        case .send:
            return fraction == 0 ? 0 : pow(10, (lower + fraction * (upper - lower)) / 20)
        case .logarithmic:
            return (lower * pow(upper / lower, fraction)).rounded()
        case .linear, .pan:
            return (lower + fraction * (upper - lower)).rounded()
        }
    }

    func stepped(_ value: Double, up: Bool) -> Double {
        let direction: Double = up ? 1 : -1
        switch self {
        case .send: return self.value(at: position(for: value) + direction / (range.upperBound - range.lowerBound))
        case .logarithmic: return self.value(at: position(for: value) + direction / 100)
        case .linear, .pan: return min(range.upperBound, max(range.lowerBound, value + direction))
        }
    }
}

struct DialDrag {
    let scale: DialScale
    private(set) var value: Double
    private var position: Double
    private var lastY: CGFloat = 0

    init(value: Double, scale: DialScale) {
        self.scale = scale
        self.value = value
        position = scale.position(for: value)
    }

    mutating func update(translationY: CGFloat, fine: Bool) {
        guard translationY != lastY else { return }
        let travel: Double = scale == .pan ? 200 : 180
        let delta = Double(lastY - translationY) / travel
        position = min(1, max(0, position + (fine ? delta / 10 : delta)))
        value = scale.value(at: position)
        lastY = translationY
    }
}

struct MixerDial: View {
    static let diameter: CGFloat = 28
    @EnvironmentObject private var workspace: Workspace
    @Environment(\.isEnabled) private var enabled
    let title: String
    let label: String
    let value: Double
    let scale: DialScale
    var unit = ""
    var stripCompact: Bool? = nil
    var otherSends: Int = 0
    var showSends: (() -> Void)?
    var preview: ((Double) -> Void)?
    let commit: (Double) -> Void
    @State private var drag: DialDrag?

    private var current: Double { drag?.value ?? value }
    private var size: CGFloat { stripCompact.map { $0 ? 24 : 29 } ?? Self.diameter }

    private var display: String {
        if scale == .send { return DecibelField.display(current) }
        let amount = Int(current.rounded())
        if stripCompact != nil, scale == .pan {
            if amount == 0 { return "C" }
            return "\(amount < 0 ? "L" : "R") \(abs(amount))"
        }
        return "\(amount)\(unit)"
    }

    var body: some View {
        if let stripCompact {
            VStack(spacing: stripCompact ? 3 : 6) {
                stripTitle
                knob
                entry.controlSize(.mini)
            }
            .frame(width: 49, height: stripCompact ? 70 : 96)
            .opacity(enabled ? 1 : 0.45)
        } else {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 11, weight: scale == .send ? .medium : .regular))
                    .foregroundStyle(scale == .send ? Color.mint : .secondary)
                    .lineLimit(2).minimumScaleFactor(0.9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                knob
                entry.frame(width: scale == .pan || scale == .send ? 64 : 71)
            }
        }
    }

    private var stripTitle: some View {
        HStack(spacing: 3) {
            Text(title)
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(scale == .pan ? Color.mixerLabel : .mixerSend)
                .lineLimit(1)
            if otherSends > 0, let showSends {
                Button(action: showSends) {
                    Text("+\(otherSends)")
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color.mixerSend)
                        .padding(.horizontal, 3)
                        .background(Color.mixerSend.opacity(0.14), in: Capsule())
                        .contentShape(Rectangle().inset(by: -2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show all sends")
                .help("Show all sends for this part")
            }
        }
    }

    private var knob: some View {
        dial(current)
            .frame(width: stripCompact == nil ? 34 : 45, height: size)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { event in
                    var movement = drag ?? DialDrag(value: value, scale: scale)
                    let previous = movement.value
                    movement.update(translationY: event.translation.height, fine: NSEvent.modifierFlags.contains(.shift))
                    drag = movement
                    if movement.value != previous { preview?(movement.value) }
                }
                .onEnded { _ in
                    if let drag, drag.value != value { commit(drag.value) }
                    drag = nil
                }, including: enabled ? .all : .none)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(display)
            .accessibilityAdjustableAction { if enabled { commit(scale.stepped(current, up: $0 == .increment)) } }
            .help("\(label) • Drag up or down. Hold Shift for fine adjustments.")
    }

    @ViewBuilder private var entry: some View {
        if scale == .send {
            DecibelField(label: label, level: current, limit: 1, unboxed: stripCompact != nil, change: commit)
                .help("Enter a send level in dB or −inf to turn it off")
        } else {
            InspectorValue(label: label, value: display, unboxed: stripCompact != nil, change: enter)
                .help(scale == .pan ? "Left −100, center 0, right 100" : "Enter \(title.lowercased())")
        }
    }

    private func enter(_ input: String) {
        let suffix = unit.lowercased().trimmingCharacters(in: .whitespaces)
        var text = input.lowercased().replacingOccurrences(of: "−", with: "-")
        if scale == .pan {
            if text == "c" { commit(0); return }
            if text.hasPrefix("l") || text.hasPrefix("r") {
                let direction = text.removeFirst()
                text = (direction == "l" ? "-" : "+") + text.trimmingCharacters(in: .whitespaces)
            }
        }
        if !suffix.isEmpty, text.hasSuffix(suffix) { text.removeLast(suffix.count) }
        let range = scale.range
        guard let number = Double(text.trimmingCharacters(in: .whitespaces)), range.contains(number) else {
            workspace.showNotice("\(title) must be \(Int(range.lowerBound))–\(Int(range.upperBound))\(unit).")
            return
        }
        commit(number)
    }

    private func dial(_ value: Double) -> some View {
        let position = scale.position(for: value)
        let origin = scale == .pan ? 0.5 : 0
        let strip = stripCompact != nil
        let tint = scale == .pan ? (strip ? Color.mixerPan : .studioAccent) : (strip ? Color.mixerSend : .mint)
        let stroke = StrokeStyle(lineWidth: strip ? 2.25 : 2.5, lineCap: .round)
        let face = strip ? [Color(red: 0.31, green: 0.345, blue: 0.388), Color(red: 0.204, green: 0.231, blue: 0.263)]
                         : [Color(white: 0.37), Color(white: 0.19)]
        let sweep = 280.0 / 360
        return ZStack {
            Circle().trim(from: 0, to: sweep)
                .stroke(strip ? Color.mixerRail : .black.opacity(0.55), style: stroke)
                .rotationEffect(.degrees(130))
            if position != origin {
                Circle().trim(from: min(origin, position) * sweep, to: max(origin, position) * sweep)
                    .stroke(tint, style: stroke)
                    .rotationEffect(.degrees(130))
            }
            if scale == .pan {
                Circle().fill(tint).frame(width: strip ? 2.5 : 3, height: strip ? 2.5 : 3)
                    .offset(y: strip ? -size / 2 : -12.5)
            }
            Circle()
                .fill(LinearGradient(colors: face, startPoint: .top, endPoint: .bottom))
                .overlay(Circle().strokeBorder(drag == nil ? Color.studioLine : tint))
                .shadow(color: .black.opacity(strip ? 0.48 : 0.6), radius: strip ? 0.8 : 1, y: 1)
                .padding(3)
            Capsule()
                .fill(Color.white.opacity(scale == .send && value == 0 ? 0.5 : 1))
                .frame(width: 2, height: strip ? size * 0.26 : 7)
                .offset(y: strip ? -size * 0.21 : -5)
                .rotationEffect(.degrees(-140 + 280 * position))
        }
        .padding(strip ? 0 : 1.5)
        .frame(width: size, height: size)
    }
}
