import AppKit
import ScoreCore
import SwiftUI

extension Articulation {
    var title: String { self == .legato ? "Slur / Legato" : rawValue.capitalized }
}

extension TechniqueMatch {
    var title: String {
        switch self {
        case .exact: return "Exact"
        case .near: return "Near match"
        case .fallback: return "Simulated"
        }
    }
}

private extension TriggerKind {
    var title: String {
        switch self {
        case .none: return "No switch"
        case .keyswitch: return "Keyswitch"
        case .controller: return "Controller"
        case .unverified: return "Unverified"
        }
    }
}

struct SoundMapList: View {
    let draft: SoundPreset
    @Binding var mark: Articulation

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("AS WRITTEN").frame(width: 104, alignment: .leading)
                Text("PLAYS AS")
                Spacer()
                Text("MATCH").frame(width: 85, alignment: .leading)
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Color.studioPanel)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Articulation.allCases, id: \.self) { written in
                            row(written).id(written)
                            Divider()
                        }
                    }
                }
                .onAppear { reader.scrollTo(mark) }
                .onChange(of: mark) { _, value in reader.scrollTo(value) }
            }
        }
    }

    private func row(_ written: Articulation) -> some View {
        let item = draft.mapping(for: written)
        let selected = written == mark
        let unverified = item.trigger.kind == .unverified
        return Button {
            mark = written
        } label: {
            HStack {
                Text(written.title).fontWeight(.semibold)
                    .frame(width: 104, alignment: .leading)
                Text(item.technique).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                Text(unverified ? "Unverified" : item.match.title)
                    .font(.system(size: 11))
                    .foregroundStyle(unverified || item.match == .near ? Color.studioLoop : item.match == .exact ? .mint : .secondary)
                    .frame(width: 85, alignment: .leading)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 12)
            .frame(minHeight: 41)
            .background(selected ? Color.studioAccent.opacity(0.2) : .clear)
            .overlay(alignment: .leading) { if selected { Color.studioAccent.frame(width: 3) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .help("\(written.title) → \(item.technique) · \(item.match.title) · \(item.trigger.kind.title)")
    }
}

struct MappingDetails: View {
    @Binding var row: ArticulationMapping
    let normal: ArticulationMapping
    let hasPlugin: Bool
    let select: (Articulation) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                Text(row.written.title).font(.headline)
                TextField("Technique name", text: $row.technique).textFieldStyle(.roundedBorder)
                    .help("Label for the mapped technique. Configure its switch or playback adjustments below.")
                Picker("Match", selection: $row.match) {
                    ForEach(TechniqueMatch.allCases, id: \.self) { match in Text(match.title).tag(match) }
                }
                if row.written == .staccato && row.technique == "Staccatissimo" {
                    Text("Shorter than written staccato. The dot stays on the staff.")
                        .foregroundStyle(Color.studioLoop)
                    Button("Shorten Long instead") {
                        row = ArticulationMapping(written: .staccato, technique: "Shorten Long", match: .fallback, gate: 0.4)
                    }
                }
                if hasPlugin {
                    Divider()
                    triggerControls
                }
                Divider()
                Text("Playback").fontWeight(.semibold)
                number("Length %", Binding(
                    get: { Int((row.gate * 100).rounded()) },
                    set: { row.gate = Double($0) / 100 }
                ), 5...200)
                number("Velocity ±", $row.velocity, -126...126)
                if row.written == .tremolo {
                    Toggle("Repeat attacks", isOn: $row.repeatTremolo)
                        .disabled(row.trigger.sendsMIDI)
                }
                Text("For a sampled short note use 100% length. Velocity is an offset from the written note.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 12))
            .controlSize(.small)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.studioPanel)
    }

    @ViewBuilder private var triggerControls: some View {
        Text("Patch trigger").fontWeight(.semibold)
        Picker("Patch trigger", selection: Binding(get: { row.trigger.kind }, set: { kind in
            if row.trigger.kind == kind { return }
            var trigger = SoundTrigger(kind: kind)
            if kind == .controller && normal.trigger.kind == .controller { trigger.number = normal.trigger.number }
            row.trigger = trigger
            if trigger.sendsMIDI {
                row.gate = row.written == .legato ? 1.04 : 1
                row.repeatTremolo = false
            }
        })) {
            ForEach(TriggerKind.allCases, id: \.self) { kind in Text(kind.title).tag(kind) }
        }
        .labelsHidden()
        switch row.trigger.kind {
        case .unverified:
            Text("No switch is sent. Playback uses simulated articulation until you set a trigger.")
                .foregroundStyle(Color.studioLoop)
        case .none:
            Text("Uses the ordinary patch and the playback adjustments below.").foregroundStyle(.secondary)
        case .keyswitch:
            number("MIDI note", $row.trigger.number, 0...127)
            Text("\(Pitch.name(row.trigger.number)) in Cantovellum · Middle C = 60").foregroundStyle(.secondary)
            number("Velocity", $row.trigger.value, 1...127)
        case .controller:
            number("CC number", $row.trigger.number, 0...119)
            number("Value", $row.trigger.value, 0...127)
        }
        if row.trigger.sendsMIDI {
            number("Lead ticks", $row.trigger.leadTicks, 0...Score.ppq)
            if row.trigger.kind != normal.trigger.kind ||
                row.trigger.kind == .controller && normal.trigger.number != row.trigger.number {
                Button("Set Normal reset…") { select(.normal) }
                    .help("Normal must use the same switch type and controller number.")
            }
        }
    }

    private func number(_ title: String, _ value: Binding<Int>, _ bounds: ClosedRange<Int>) -> some View {
        HStack {
            Text(title)
            Spacer()
            InspectorValue(label: title, value: String(value.wrappedValue)) { raw in
                guard let n = Int(raw), bounds.contains(n) else { NSSound.beep(); return }
                value.wrappedValue = n
            }
            .frame(width: 60)
            Stepper(title, value: value, in: bounds).labelsHidden()
        }
        .help("\(title) · \(bounds.lowerBound)–\(bounds.upperBound)")
    }
}

struct SoundStaff: View {
    @Binding var mark: Articulation

    var body: some View {
        HStack(spacing: 0) {
            Text("𝄞").font(.custom("AppleSymbols", size: 56)).frame(width: 50)
                .padding(.bottom, 14)
            ForEach(Articulation.allCases, id: \.self) { item in
                Button {
                    mark = item
                } label: {
                    VStack(spacing: 0) {
                        MarkGlyph(mark: item)
                            .frame(height: 62)
                        Text(item == .legato ? "Slur" : item.title)
                            .font(.system(size: 10, weight: .medium)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 6)
                    .background(mark == item ? Color.studioAccent.opacity(0.23) : .clear, in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(Color(nsColor: mark == item ? .selectedInk : .scoreInk))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Map \(item.title)")
                .accessibilityAddTraits(mark == item ? [.isSelected] : [])
            }
        }
        .foregroundStyle(Color(nsColor: .scoreInk))
        .padding(.horizontal, 9)
        .background {
            Canvas { context, size in
                for n in 0..<5 {
                    context.fill(Path(CGRect(x: 8, y: 14 + n * 8, width: Int(size.width) - 16, height: 1)),
                                 with: .color(Color(nsColor: .scoreInk).opacity(0.65)))
                }
            }
        }
        .padding(.vertical, 6)
        .background(Color(nsColor: .scorePaper), in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct MarkGlyph: View {
    let mark: Articulation

    var body: some View {
        Canvas { context, size in
            let ink = GraphicsContext.Shading.foreground
            func line(_ x: CGFloat, _ y: CGFloat, _ u: CGFloat, _ v: CGFloat, thickness: CGFloat = 1.4) {
                var path = Path()
                path.move(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: u, y: v))
                context.stroke(path, with: ink, lineWidth: thickness)
            }
            func head(_ x: CGFloat, _ y: CGFloat) {
                context.fill(Path(ellipseIn: CGRect(x: x-5, y: y-3.4, width: 10, height: 7)), with: ink)
                line(x+4.4, y, x+4.4, 10)
            }
            let x = size.width / 2
            if mark == .legato {
                head(x-10, 38)
                head(x+10, 34)
                line(x-6, 11, x+15, 11, thickness: 3)
                var bow = Path()
                bow.move(to: CGPoint(x: x-10, y: 44))
                bow.addQuadCurve(to: CGPoint(x: x+10, y: 40), control: CGPoint(x: x, y: 55))
                context.stroke(bow, with: ink, lineWidth: 1.5)
            } else {
                head(x, 34)
            }
            switch mark {
            case .staccato: context.fill(Path(ellipseIn: CGRect(x: x-2, y: 49, width: 4, height: 4)), with: ink)
            case .tenuto: line(x-5, 51, x+5, 51, thickness: 2)
            case .accent:
                line(x-6, 49, x+6, 52)
                line(x-6, 55, x+6, 52)
            case .marcato:
                line(x-5, 56, x, 49)
                line(x, 49, x+5, 56, thickness: 2)
            case .pizzicato: context.draw(Text("pizz.").font(.system(size: 10).italic()), at: CGPoint(x: x, y: 52))
            case .tremolo:
                for y in [CGFloat(16), 21, 26] { line(x-2, y+3, x+11, y-3, thickness: 2) }
            default: break
            }
        }
    }
}
