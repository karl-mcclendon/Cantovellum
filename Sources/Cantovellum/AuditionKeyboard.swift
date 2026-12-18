import AppKit
import ScoreCore
import SwiftUI

struct AuditionKeybed {
    struct Key {
        let pitch: Int
        let frame: CGRect
        var black: Bool { Pitch.isBlackKey(pitch) }
    }

    let keys: [Key]
    private let bounds: CGRect

    static func viewport(for notes: Set<Int>, startingAt start: Int? = nil) -> ClosedRange<Int> {
        let middle = Double((notes.min() ?? 60) + (notes.max() ?? 60)) / 2
        let centered = Int((middle / 12).rounded()) * 12 - 36
        let first = min(60, max(0, start ?? centered))
        return first...min(127, first + 72)
    }

    init(size: CGSize, pitches: ClosedRange<Int>) {
        bounds = CGRect(origin: .zero, size: size)
        let count = pitches.filter { !Pitch.isBlackKey($0) }.count
        let width = size.width / CGFloat(count)
        var naturals = [Key]()
        var sharps = [Key]()
        for pitch in pitches {
            let x = CGFloat(naturals.count) * width
            let frame: CGRect
            if Pitch.isBlackKey(pitch) {
                let offset: CGFloat
                switch pitch % 12 {
                case 1, 6: offset = -0.07
                case 3, 10: offset = 0.07
                default: offset = 0
                }
                frame = CGRect(x: x + width * (offset - 0.31), y: 0, width: width * 0.62, height: size.height * 0.61)
                sharps.append(Key(pitch: pitch, frame: frame))
            } else {
                frame = CGRect(x: x, y: 0, width: width, height: size.height)
                naturals.append(Key(pitch: pitch, frame: frame))
            }
        }
        keys = naturals + sharps
    }

    func pitch(at point: CGPoint) -> Int? {
        guard bounds.contains(point) else { return nil }
        return keys.last { $0.frame.contains(point) }?.pitch
    }
}

struct AuditionKeyboard: View {
    let range: AuditionRange
    let selection: String
    let compact: Bool
    let isLoading: Bool
    let press: (Int) -> Void
    let release: (Int) -> Void
    @Environment(\.isEnabled) private var enabled
    @FocusState private var focused: Bool
    @GestureState private var dragging = false
    @State private var start: Int?
    @State private var hover: Int?
    @State private var cursor: Int?
    @State private var held: Int?
    @State private var timedRelease: Task<Void, Never>?

    private var pitches: ClosedRange<Int> {
        AuditionKeybed.viewport(for: range.playable, startingAt: start)
    }

    private var current: Int? {
        if let cursor, pitches.contains(cursor), range.canPlay(cursor) { return cursor }
        let middle = (pitches.lowerBound + pitches.upperBound) / 2
        let suggested = pitches.filter { range.playable.contains($0) }
        let choices = suggested.isEmpty ? pitches.filter(range.canPlay) : suggested
        return choices.min { abs($0 - middle) < abs($1 - middle) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: compact ? 24 : 28)
            GeometryReader { proxy in
                keyboard(AuditionKeybed(size: proxy.size, pitches: pitches))
            }
            .padding(.bottom, compact ? 6 : 8)
        }
        .padding(.horizontal, 16)
        .frame(height: compact ? 78 : 108)
        .background(Color.studioPanel)
        .onChange(of: range, initial: true) { _, updated in
            reset()
            if start == nil || !updated.playable.allSatisfy(pitches.contains) {
                start = AuditionKeybed.viewport(for: updated.playable).lowerBound
            }
        }
        .onChange(of: selection) { reset() }
        .onChange(of: enabled) { reset() }
        .onChange(of: focused) { if !focused { hold(nil) } }
        .onChange(of: dragging) { if !dragging { hold(nil) } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in reset() }
        .onDisappear { reset() }
    }

    private var header: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: "pianokeys").foregroundStyle(Color.studioAccent)
                Text(selection).fontWeight(.semibold).help(selection)
            }
            .font(.system(size: 12))
            .layoutPriority(-1)
            legend(rangeLabel, color: .studioAccent).help(rangeHelp)
            if let pitch = range.selectedKeyswitch {
                legend("Keyswitch \(Pitch.name(pitch)) · \(pitch)", color: .studioLoop)
                    .help("This key selects the articulation. Keyswitches are reserved and cannot be played as notes.")
            } else if !range.keyswitches.isEmpty {
                legend("Keyswitches", color: .studioLoop)
            }
            Spacer(minLength: 0)
            feedback
            HStack(spacing: 3) {
                shiftButton(-12)
                Text("\(Pitch.name(pitches.lowerBound))–\(Pitch.name(pitches.upperBound))")
                    .monospacedDigit().frame(width: 54)
                shiftButton(12)
            }
        }
        .font(.system(size: 11))
        .lineLimit(1)
    }

    private var rangeHelp: String {
        switch range.source {
        case .patch: "Only highlighted notes play this articulation."
        case .suggested: "Suggested instrument range. Dimmed notes can also be played."
        case .midi: "The patch range is unknown. Try any note except reserved keyswitches."
        }
    }

    private var rangeLabel: String {
        guard let low = range.playable.min(), let high = range.playable.max() else {
            return range.source == .suggested ? "No suggested notes" : "No notes"
        }
        if range.source == .midi {
            return range.keyswitches.isEmpty ? "MIDI 0–127" : "MIDI · \(range.playable.count) notes"
        }
        if !(low...high).allSatisfy(range.playable.contains) {
            let kind = range.source == .patch ? "playable" : "suggested"
            return "\(range.playable.count) \(kind) notes"
        }
        let span = low == high ? Pitch.name(low) : "\(Pitch.name(low))–\(Pitch.name(high))"
        return range.source == .patch ? "Playable \(span)" : "Suggested \(span)"
    }

    private func legend(_ label: String, color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(label)
        }
        .fixedSize()
    }

    @ViewBuilder private var feedback: some View {
        if isLoading {
            Label("Loading sound…", systemImage: "waveform").foregroundStyle(Color.studioAccent)
        }
        if let pitch = held ?? hover ?? (focused ? current : nil) {
            HStack(spacing: 8) {
                if let detail = detail(for: pitch) { Text(detail).foregroundStyle(.secondary) }
                Text("\(Pitch.name(pitch)) · MIDI \(pitch)")
                    .monospacedDigit().fontWeight(.semibold)
                    .foregroundStyle(range.keyswitches.contains(pitch) ? Color.studioLoop : Color.studioAccent)
            }
        } else if enabled && !isLoading && current != nil {
            Text("Click or drag to play").foregroundStyle(.secondary)
        }
    }

    private func detail(for pitch: Int) -> String? {
        if range.keyswitches.contains(pitch) { return "Keyswitch" }
        if !range.canPlay(pitch) { return "Outside patch range" }
        if !range.playable.contains(pitch) { return "Outside suggested range" }
        if let name = range.hitNames[pitch] { return name }
        return focused && hover == nil ? "← → choose · Space plays" : nil
    }

    private func shiftButton(_ delta: Int) -> some View {
        let label = delta < 0 ? "Show lower octave" : "Show higher octave"
        let atLimit = delta < 0 ? pitches.lowerBound == 0 : pitches.upperBound == 127
        return Button {
            reset()
            start = pitches.lowerBound + delta
        } label: {
            Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
                .fontWeight(.semibold).frame(width: 20, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(atLimit).opacity(atLimit ? 0.35 : 1)
        .accessibilityLabel(label).help(label)
    }

    private func keyboard(_ bed: AuditionKeybed) -> some View {
        Canvas { context, _ in
            let rollover = hover ?? (focused ? current : nil)
            for key in bed.keys { draw(key, in: &context, rollover: rollover) }
        }
        .background(Color.black.opacity(0.7))
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .opacity(enabled ? 1 : 0.52)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active(let point) = phase { hover = bed.pitch(at: point) } else { hover = nil }
        }
        .gesture(DragGesture(minimumDistance: 0)
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { event in
                focused = true
                hover = bed.pitch(at: event.location)
                hold(hover)
            }
            .onEnded { _ in hold(nil) })
        .focusable()
        .focused($focused)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .space], phases: .all, action: handleKey)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Audition keyboard, \(selection), \(rangeLabel)")
        .accessibilityValue(current.map {
            let name = range.hitNames[$0].map { $0 + ", " }
            return "\(name ?? "")\(Pitch.name($0)), MIDI \($0)"
        } ?? "No notes")
        .accessibilityHint("Adjust the pitch, then activate to play.")
        .accessibilityAdjustableAction { move($0 == .increment ? 1 : -1) }
        .accessibilityAction {
            guard enabled, let current else { return }
            hold(nil)
            hold(current)
            timedRelease = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { hold(nil) }
            }
        }
    }

    private func handleKey(_ event: KeyPress) -> KeyPress.Result {
        guard enabled, !dragging else { return .ignored }
        if event.key == .space, event.phase == .up { hold(nil); return .handled }
        guard event.modifiers.intersection([.command, .control, .option, .shift]).isEmpty else { return .ignored }
        if event.key == .space {
            if event.phase == .down { hold(current) }
        } else if event.phase != .up {
            move(event.key == .rightArrow ? 1 : -1)
        }
        return .handled
    }

    private func move(_ step: Int) {
        guard let current else { return }
        var next = current + step
        while pitches.contains(next), !range.canPlay(next) { next += step }
        guard pitches.contains(next) else { return }
        hover = nil
        cursor = next
        if held != nil { hold(timedRelease == nil ? next : nil) }
    }

    private func reset() {
        hold(nil)
        hover = nil
        cursor = nil
    }

    private func hold(_ candidate: Int?) {
        let next = candidate.flatMap { enabled && range.canPlay($0) ? $0 : nil }
        guard held != next else { return }
        timedRelease?.cancel()
        timedRelease = nil
        if let held { release(held) }
        held = next
        if let next {
            cursor = next
            press(next)
        }
    }

    private func draw(_ key: AuditionKeybed.Key, in context: inout GraphicsContext, rollover: Int?) {
        let pitch = key.pitch
        let pressed = held == pitch
        let hovering = rollover == pitch && enabled && range.canPlay(pitch)
        let reserved = range.keyswitches.contains(pitch)
        let highlighted = range.playable.contains(pitch)
        let frame = key.black ? key.frame : key.frame.insetBy(dx: 0.5, dy: 0)
        let face = Path(roundedRect: frame, cornerRadius: 2.5)
        if key.black {
            context.fill(Path(roundedRect: frame.insetBy(dx: -1, dy: -1.5), cornerRadius: 3), with: .color(.black.opacity(0.6)))
        }
        let tint: Color
        if pressed {
            tint = .studioAccent
        } else if pitch == range.selectedKeyswitch {
            tint = .studioLoop
        } else if key.black {
            tint = highlighted ? .studioBase : .studioRaised
        } else {
            tint = highlighted ? Color(white: 0.96) : Color(white: 0.45)
        }
        context.fill(face, with: .color(tint))
        context.fill(face, with: .linearGradient(Gradient(colors: [.black.opacity(0.22), .clear, .white.opacity(0.10)]),
                                                 startPoint: CGPoint(x: frame.midX, y: 0),
                                                 endPoint: CGPoint(x: frame.midX, y: frame.maxY)))
        if hovering && !pressed {
            context.fill(face, with: .color(Color.studioAccent.opacity(0.45)))
        }
        if highlighted || reserved {
            let lip = CGRect(x: frame.minX + 1, y: frame.maxY - 3, width: frame.width - 2, height: 3)
            context.fill(Path(roundedRect: lip, cornerRadius: 1), with: .color(reserved ? .studioLoop : .studioAccent))
        }
        if pitch % 12 == 0 {
            let label = Text(Pitch.name(pitch)).font(.system(size: compact ? 9 : 10, weight: .semibold))
                .foregroundColor(.studioBase)
            context.draw(label, at: CGPoint(x: frame.midX, y: frame.maxY - (compact ? 10 : 13)))
        }
    }
}
