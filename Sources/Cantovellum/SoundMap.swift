import AppKit
import ScoreCore
import SwiftUI

extension TechniqueMatch {
    var title: String {
        switch self {
        case .exact: return "Exact"
        case .near: return "Near match"
        case .fallback: return "Simulated"
        }
    }
}

extension TriggerKind {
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
        let choices = MarkingChoices(sound: draft)
        VStack(spacing: 0) {
            HStack {
                Menu("AS WRITTEN") {
                    MarkingMenuItems(sound: draft, selected: [mark]) { mark = $0 }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .frame(width: 134, alignment: .leading)
                .accessibilityLabel("Jump to written marking")
                .help("Jump to any written marking")
                Text("PLAYS AS")
                Spacer()
                Text("MATCH").frame(width: 71, alignment: .leading)
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Color.studioPanel)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 0) {
                        rows(choices.common)
                        if !choices.patch.isEmpty {
                            section("On This Instrument", marks: choices.patch)
                        }
                        ForEach(choices.groups) { group in
                            section(group.id, marks: group.marks)
                        }
                    }
                }
                .onChange(of: choices.patch, initial: true) { reader.scrollTo(mark, anchor: .center) }
                .onChange(of: mark) { _, value in reader.scrollTo(value) }
            }
        }
    }

    @ViewBuilder private func section(_ title: String, marks: [Articulation]) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
            .background(Color.studioPanel)
        rows(marks)
    }

    private func rows(_ marks: [Articulation]) -> some View {
        ForEach(marks, id: \.self) { written in
            row(written).id(written)
            Divider()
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
                    .frame(width: 134, alignment: .leading)
                Text(item.technique).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                Text(unverified ? "Unverified" : item.match.title)
                    .font(.system(size: 11))
                    .foregroundStyle(unverified || item.match == .near ? Color.studioLoop : item.match == .exact ? .mint : .secondary)
                    .frame(width: 71, alignment: .leading)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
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
    @Binding var invalid: [PlaybackField: String]
    let draft: SoundPreset
    let override: String?
    let assign: (PatchTechnique?) -> Void
    let restore: () -> Void
    let select: (Articulation) -> Void

    private var automatic: Bool {
        !draft.mappings.contains(where: { $0.written == row.written }) && draft.automaticMapping(for: row.written) != nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let override {
                    Label(override, systemImage: "music.note")
                        .foregroundStyle(Color.studioLoop)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider()
                }
                Text(row.written.title).font(.headline)
                if draft.instrument != nil {
                    let current = draft.technique(for: row.written)
                    Text(automatic ? "Patch articulation · Automatic" : "Patch articulation").foregroundStyle(.secondary)
                    Menu(current?.name ?? "Manual playback rule") {
                        ForEach(draft.techniques) { item in
                            Button {
                                assign(item)
                            } label: {
                                if item.id == current?.id {
                                    Label(item.name, systemImage: "checkmark")
                                } else {
                                    Text(item.name)
                                }
                            }
                            .disabled(item.id == current?.id)
                        }
                    }
                    .accessibilityLabel("Patch articulation for \(row.written.title)")
                    .accessibilityValue(current?.name ?? "Manual playback rule")
                    if row.written == .normal && draft.mappings.contains(where: { $0.written != .normal && $0.trigger.sendsMIDI }) {
                        Text("Normal restores the patch after a switch. Keep the same switch type and controller number.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: 12) {
                    Button("Use Generic Rule") { assign(nil) }
                        .disabled(!draft.hasRule(for: row.written) && invalid.isEmpty)
                        .help("Unlink this marking and use its built-in timing and velocity.")
                    if draft.revision > 0 {
                        Button("Restore Saved Rule", action: restore)
                            .disabled(draft.localMarks?.contains(row.written) != true && invalid.isEmpty)
                            .help("Restore the assignment, match, switch and timing from v\(draft.revision).")
                    }
                }
                .buttonStyle(.link)
                Divider()
                Text("Playback rule").fontWeight(.semibold)
                TextField("Technique name", text: $row.technique).textFieldStyle(.roundedBorder)
                    .help("Changing the name or switch creates a separate rule for this marking.")
                Picker("Match", selection: $row.match) {
                    ForEach(TechniqueMatch.allCases, id: \.self) { match in Text(match.title).tag(match) }
                }
                if row.written == .staccato && row.technique == "Staccatissimo" {
                    Text("Shorter than written staccato. The dot stays on the staff.")
                        .foregroundStyle(Color.studioLoop)
                    Button("Shorten Long instead") {
                        invalid = [:]
                        row = ArticulationMapping(written: .staccato, technique: "Shorten Long", match: .fallback, gate: 0.4)
                    }
                }
                if draft.instrument != nil {
                    let normal = automatic ? draft.techniqueReset : draft.mapping(for: .normal)
                    Divider()
                    TriggerControls(trigger: Binding(get: { row.trigger }, set: { trigger in
                        if trigger.sendsMIDI && trigger.kind != row.trigger.kind {
                            row.gate = row.written.isLegato ? 1.04 : 1
                            row.repeatTremolo = false
                        }
                        row.trigger = trigger
                    }), invalid: $invalid, normal: normal.trigger, selectNormal: { select(.normal) })
                }
                Divider()
                Text("Playback").fontWeight(.semibold)
                PlaybackNumber(field: .length, value: Binding(
                    get: { Int((row.gate * 100).rounded()) },
                    set: { row.gate = Double($0) / 100 }
                ), invalid: $invalid)
                PlaybackNumber(field: .offset, value: $row.velocity, invalid: $invalid)
                if row.written.usesRepeatedAttacks {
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
}

struct TriggerControls: View {
    @Binding var trigger: SoundTrigger
    @Binding var invalid: [PlaybackField: String]
    let normal: SoundTrigger
    var selectNormal: (() -> Void)?
    var freeKey: Int?

    var body: some View {
        Text("Patch trigger").fontWeight(.semibold)
        Picker("Patch trigger", selection: Binding(get: { trigger.kind }, set: { kind in
            guard trigger.kind != kind else { return }
            var next = SoundTrigger(kind: kind)
            if kind == .controller && normal.kind == .controller { next.number = normal.number }
            if kind == .keyswitch, let freeKey { next.number = freeKey }
            invalid = invalid.filter { $0.key == .length || $0.key == .offset }
            trigger = next
        })) {
            ForEach(TriggerKind.allCases, id: \.self) { kind in Text(kind.title).tag(kind) }
        }
        .labelsHidden()
        switch trigger.kind {
        case .unverified:
            Text("No switch is sent until you configure a trigger.")
                .foregroundStyle(Color.studioLoop)
        case .none:
            Text("Uses the ordinary patch sound.").foregroundStyle(.secondary)
        case .keyswitch:
            PlaybackNumber(field: .key, value: $trigger.number, invalid: $invalid)
            if invalid[.key] == nil {
                if trigger.number == freeKey {
                    Text("\(Pitch.name(trigger.number)) · Unassigned in this list. Verify in the patch.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("\(Pitch.name(trigger.number)) in Cantovellum · Middle C = 60").foregroundStyle(.secondary)
                }
            } else if let freeKey {
                Button("Use unassigned key \(freeKey)") {
                    invalid[.key] = nil
                    trigger.number = freeKey
                }
                .help("Unused on this sound. Verify the key in the instrument’s patch.")
            }
            PlaybackNumber(field: .velocity, value: $trigger.value, invalid: $invalid)
        case .controller:
            PlaybackNumber(field: .controller, value: $trigger.number, invalid: $invalid)
            PlaybackNumber(field: .value, value: $trigger.value, invalid: $invalid)
        }
        if trigger.sendsMIDI {
            PlaybackNumber(field: .lead, value: $trigger.leadTicks, invalid: $invalid)
            if let selectNormal, trigger.conflicts(withReset: normal) {
                Button("Set Normal reset…", action: selectNormal)
                    .help("Normal must use the same switch type and controller number.")
            }
        }
    }
}

enum PlaybackField: String {
    case key = "MIDI note", velocity = "Velocity", controller = "CC number", value = "Value"
    case lead = "Lead ticks", length = "Length %", offset = "Velocity ±"

    var bounds: ClosedRange<Int> {
        switch self {
        case .key, .value: return 0...127
        case .velocity: return 1...127
        case .controller: return 0...119
        case .lead: return 0...Score.ppq
        case .length: return 5...200
        case .offset: return -126...126
        }
    }

    func parse(_ text: String, invalid: inout [Self: String]) -> Int? {
        guard let n = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), bounds.contains(n) else {
            invalid[self] = text
            return nil
        }
        invalid[self] = nil
        return n
    }
}

private struct PlaybackNumber: View {
    let field: PlaybackField
    @Binding var value: Int
    @Binding var invalid: [PlaybackField: String]

    var body: some View {
        let title = field.rawValue
        let bounds = field.bounds
        let range = "Enter a whole number from \(bounds.lowerBound) to \(bounds.upperBound)."
        let failed = invalid[field] != nil
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                TextField(title, text: Binding(get: { invalid[field] ?? String(value) }, set: { raw in
                    if let next = field.parse(raw, invalid: &invalid) { value = next }
                }))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .multilineTextAlignment(.center)
                .textFieldStyle(.roundedBorder)
                .frame(width: 60)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(failed ? Color.studioLoop : .clear))
                .accessibilityHint(range)
                Stepper(title, value: Binding(get: { value }, set: { next in
                    invalid[field] = nil
                    value = next
                }), in: bounds).labelsHidden()
            }
            if failed {
                Text(range).font(.caption).foregroundStyle(Color.studioLoop)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .help(range)
    }
}

struct SoundStaff: View {
    let draft: SoundPreset
    @Binding var mark: Articulation
    @State private var browsing: Int?

    var body: some View {
        let pages = MarkingChoices(sound: draft).staffPages
        let selected = pages.firstIndex { $0.contains(mark) } ?? 0
        let page = browsing.flatMap { pages.indices.contains($0) ? $0 : nil } ?? selected
        HStack(spacing: 0) {
            arrow(back: true, page: page, count: pages.count)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    Canvas { context, size in
                        context.withCGContext { StaffInk(context: $0, space: 8).clef(.treble, x: size.width / 2, y: 31) }
                    }
                    .frame(width: 40, height: 60)
                    Text("\(page + 1) / \(pages.count)")
                        .font(.system(size: 10).monospacedDigit())
                        .frame(height: 24)
                        .accessibilityLabel("Markings page \(page + 1) of \(pages.count)")
                }
                ForEach(pages[page], id: \.self) { item in
                    Button {
                        mark = item
                        browsing = nil
                    } label: {
                        VStack(spacing: 0) {
                            MarkGlyph(mark: item, selected: mark == item)
                                .frame(height: 60)
                            Text(item == .legato ? "Slur" : item.title)
                                .font(.system(size: 10, weight: .medium))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .frame(height: 24)
                        }
                        .frame(maxWidth: .infinity)
                        .background(mark == item ? Color.studioAccent.opacity(0.23) : .clear, in: RoundedRectangle(cornerRadius: 4))
                        .foregroundStyle(Color(nsColor: mark == item ? .selectedInk : .scoreInk))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Map \(item.title)")
                    .accessibilityAddTraits(mark == item ? [.isSelected] : [])
                    .help(draft.assignmentLabel(for: item))
                }
            }
            .background {
                Canvas { context, size in
                    for n in 0..<5 {
                        context.fill(Path(CGRect(x: 0, y: CGFloat(14 + n * 8), width: size.width, height: 1)),
                                     with: .color(Color(nsColor: .scoreInk).opacity(0.65)))
                    }
                }
            }
            arrow(back: false, page: page, count: pages.count)
        }
        .foregroundStyle(Color(nsColor: .scoreInk))
        .padding(.vertical, 5)
        .background(Color(nsColor: .scorePaper), in: RoundedRectangle(cornerRadius: 6))
        .onChange(of: mark) { browsing = nil }
        .onChange(of: pages) { browsing = nil }
    }

    private func arrow(back: Bool, page: Int, count: Int) -> some View {
        let title = back ? "Previous markings" : "Next markings"
        return Button {
            browsing = back ? page - 1 : page + 1
        } label: {
            Image(systemName: back ? "chevron.left" : "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 26, height: 84)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
        .disabled(back ? page == 0 : page == count - 1)
    }
}

private struct MarkGlyph: View {
    let mark: Articulation
    let selected: Bool

    var body: some View {
        Canvas { context, size in
            let x = size.width / 2
            let marks = StaffMarkings([mark], direction: nil)
            let ink: NSColor = selected ? .selectedInk : .scoreInk
            context.withCGContext { cg in
                let pen = StaffInk(context: cg, space: 8)
                func head(_ x: CGFloat, _ y: CGFloat) {
                    pen.head(StaffRhythm(ticks: Score.ppq, power: 2, dots: 0, triplet: false), x: x, y: y, ink: ink)
                    pen.line(x + 4.6, y, x + 4.6, 10, ink, 1.3)
                }
                if mark == .legato {
                    head(x-10, 38)
                    head(x+10, 34)
                    pen.line(x-6, 11, x+15, 11, ink, 3)
                    cg.setLineWidth(1.5)
                    cg.move(to: CGPoint(x: x-10, y: 44))
                    cg.addQuadCurve(to: CGPoint(x: x+10, y: 40), control: CGPoint(x: x, y: 55))
                    cg.strokePath()
                } else {
                    head(x, 34)
                }
                for symbol in StaffMarkings.Symbol.allCases where marks.symbols[symbol] != nil {
                    let y: CGFloat = marks.symbols.count > 1 && symbol == .dot ? 42 : 52
                    pen.symbol(symbol, at: x, y: y, side: 1, ink: ink)
                }
                if marks.tremolo != nil {
                    for y in [CGFloat(16), 21, 26] { pen.line(x-1, y+3, x+10, y-3, ink, 2.6) }
                }
                if mark == .fall || mark == .rip {
                    pen.approach(to: x-7, y: 34, dy: mark == .fall ? -13 : 13, ink: ink)
                }
            }
            for (index, direction) in marks.directions.enumerated() {
                let y: CGFloat = index == 0 && marks.symbols.isEmpty ? 53 : 6
                context.draw(Text(direction.text).font(Font(StaffMarkings.font(7))), at: CGPoint(x: x, y: y))
            }
            if mark == .sforzando {
                context.draw(Text("sfz").font(Font(StaffMarkings.font(9))), at: CGPoint(x: x, y: 53))
            }
        }
    }
}
