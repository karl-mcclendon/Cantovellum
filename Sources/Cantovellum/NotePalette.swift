import SwiftUI
import ScoreCore

struct EditorBar: View {
    @EnvironmentObject private var w: Workspace
    let width: CGFloat
    private var compact: Bool { width < 1310 }
    private var tiny: Bool { width < 1090 }
    private let lengths = [(1920, "1/1"), (960, "1/2"), (480, "1/4"), (240, "1/8"), (120, "1/16"),
                           (60, "1/32"), (320, "1/4 T"), (160, "1/8 T"), (80, "1/16 T")]

    var body: some View {
        HStack(spacing: tiny ? 4 : 6) {
            if compact {
                editor.pickerStyle(.menu).frame(width: tiny ? 84 : 91)
            } else {
                editor.pickerStyle(.segmented).frame(width: 196)
            }
            if w.panel == .mixer {
                Spacer()
                Button("Add Part", systemImage: "plus", action: w.addTrack)
            } else {
                controls.fixedSize()
                if w.panel == .score {
                    palette.fixedSize()
                } else {
                    Picker("Length", selection: $w.duration) {
                        ForEach(lengths, id: \.0) { ticks, label in Text(label).tag(ticks) }
                        if !lengths.contains(where: { $0.0 == w.duration }) {
                            Text(Workspace.durationName(w.duration)).tag(w.duration)
                        }
                    }.frame(width: 146)
                }
                grid.fixedSize()
                StepControl(compact: width < 980).fixedSize()
                Spacer(minLength: 1)
                if width >= 980 {
                    Button { w.showComposition = true } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .help("Expression & Markers  ⌘E")
                    .accessibilityLabel("Expression and markers")
                }
                if !tiny {
                    Button { w.followPlayhead.toggle() } label: {
                        Image(systemName: "arrow.right.to.line").foregroundStyle(w.followPlayhead ? Color.studioAccent : .secondary)
                            .frame(width: 22, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Follow playhead")
                    .accessibilityValue(w.followPlayhead ? "On" : "Off")
                    .help("Follow playhead  ⇧⌘F")
                }
                zoom
            }
        }
        .font(.system(size: 12, weight: .medium))
        .lineLimit(1)
        .controlSize(.small)
        .padding(.horizontal, tiny ? 5 : 9)
        .frame(height: 47)
        .background(Color.studioPanel)
    }

    private var editor: some View {
        Picker("Editor", selection: $w.panel) {
            ForEach(EditorPanel.allCases, id: \.self) { panel in Text(panel.rawValue).tag(panel) }
        }.labelsHidden().help("Score  ⌘1    Piano Roll  ⌘2    Mixer  ⌘3")
    }

    private var controls: some View {
        HStack(spacing: 1) {
            tool(.pointer, "cursorarrow", "Select", "V")
            tool(.pencil, "pencil", w.restSelected ? "Write here" : "Write", "N or P")
            tool(.eraser, "eraser", "Erase", "E in Select")
        }.panelGroup()
    }

    private func tool(_ tool: EditorTool, _ icon: String, _ title: String, _ key: String) -> some View {
        Button {
            w.chooseTool(tool)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                if tool == .pencil || (!compact && tool == .pointer) || width >= 1510 { Text(title) }
            }
            .padding(.horizontal, tiny ? 4 : 7)
            .frame(minWidth: tiny ? 23 : 27, minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(Segment(active: w.tool == tool && w.stepSource == .off))
        .accessibilityLabel(title)
        .help(title + "  " + key)
    }

    private var grid: some View {
        HStack(spacing: 4) {
            Text("Grid").foregroundStyle(.secondary)
            Picker("Grid", selection: $w.snap) {
                ForEach(lengths, id: \.0) { ticks, label in Text(label).tag(ticks) }
            }
            .labelsHidden().frame(width: 67)
            .help("Snap positions within each bar. Note duration stays unchanged.")
        }
    }

    private var zoom: some View {
        HStack(spacing: 4) {
            if width >= 1410 {
                Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
                Slider(value: $w.zoom, in: 0.5...2, step: 0.05).frame(width: 74)
                Button("\(Int((w.zoom * 100).rounded()))%") { w.zoom = 1 }
                    .buttonStyle(.plain).frame(width: 38).monospacedDigit().help("Reset zoom  ⌘0")
            } else {
                Menu("\(Int((w.zoom * 100).rounded()))%") {
                    if width < 980 {
                        Button("Expression & Markers…") { w.showComposition = true }
                        Divider()
                    }
                    if tiny {
                        Toggle("Follow Playhead", isOn: $w.followPlayhead)
                        Divider()
                    }
                    ForEach([50,75,90,100,125,150,175,200], id: \.self) { value in
                        Button("\(value)%") { w.zoom = Double(value)/100 }
                    }
                }.frame(width: 61).help("Zoom")
            }
        }
    }

    private var palette: some View {
        HStack(spacing: tiny ? 4 : 7) {
            Text(w.correcting ? "Selected" : w.tool == .pencil || w.stepSource != .off ? "Next" : "Duration")
                .foregroundStyle(.secondary).font(.system(size: 11, weight: .semibold))
            durationButtons
            if w.stepSource == .off {
                accidentals
                Button("Chord") { w.toggleChord() }
                    .buttonStyle(Segment(active: w.chord, padded: true))
                    .help("Add a tone at the same onset. Shift-click or Shift + A–G in Write.")
            }
            Button("Rest") { w.writeRest() }
                .buttonStyle(Segment(active: false, padded: true))
                .help("Insert a rest at the writing position and advance  0")
            marks
        }
    }

    private var durationButtons: some View {
        let ticks = w.correcting || w.tool == .pencil || w.stepSource != .off ? w.shownDuration ?? 0 : 0
        let dotted = Workspace.noteLengths.contains { $0 * 3 / 2 == ticks }
        return HStack(spacing: 1) {
            ForEach(0..<6, id: \.self) { i in
                let value = Workspace.noteLengths[i]
                let label = Workspace.noteLabels[i] + " note"
                let selected = ticks == value || ticks == value * 3 / 2
                Button { w.setLength(value) } label: {
                    HStack(spacing: 1) {
                        DurationIcon(power: i)
                        if width >= 1300 { Text("\(i+1)").font(.system(size: 10)).opacity(0.78) }
                    }
                    .frame(width: width >= 1300 ? 35 : tiny ? 22 : 26, height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(Segment(active: selected)).accessibilityLabel(label).help("\(label)  \(i+1)")
            }
            Button { w.toggleDot() } label: {
                Circle().frame(width: 4, height: 4).frame(width: 22, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(Segment(active: dotted)).help("Dotted duration  .").accessibilityLabel("Dotted duration")
            .disabled(!dotted && !Workspace.noteLengths.contains(ticks))
        }.panelGroup()
    }

    private var accidentals: some View {
        HStack(spacing: 1) {
            ForEach(-1...1, id: \.self) { sign in
                let name = ["Flat", "Natural", "Sharp"][sign+1]
                Button { w.setAccidental(sign) } label: {
                    Text(["♭","♮","♯"][sign+1]).font(.system(size: 18))
                        .frame(width: tiny ? 22 : 24, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(Segment(active: !w.correcting && w.accidental == sign))
                .accessibilityLabel(name).help(name + (w.correcting ? " on selection" : " on next note"))
            }
        }.panelGroup()
    }

    private func markActive(_ mark: Articulation) -> Bool {
        w.correcting ? w.selectedNotes.allSatisfy { $0.marks.contains(mark) } : w.nextMarks.contains(mark)
    }

    private var marks: some View {
        Menu {
            ForEach([Articulation.staccato, .tenuto, .accent, .marcato, .tremolo], id: \.self) { mark in
                Toggle(mark.rawValue.capitalized, isOn: Binding(get: { markActive(mark) }, set: { active in
                    if w.correcting { w.toggleWrittenMark(mark) }
                    else if active { w.nextMarks.append(mark) }
                    else { w.nextMarks.removeAll { $0 == mark } }
                }))
            }
            Button("Clear Marks") {
                if w.correcting { w.toggleWrittenMark(.normal) } else { w.nextMarks = [] }
            }
            if w.correcting {
                Divider()
                Button("Slur", action: w.toggleSlur)
                Button("Tie", action: w.toggleTie)
            }
        } label: {
            if compact {
                Image(systemName: "music.note")
            } else {
                Text("Marks")
            }
        }
        .frame(width: compact ? 39 : 69)
        .tint((w.correcting ? w.selectedNotes.contains { !$0.marks.isEmpty } : !w.nextMarks.isEmpty) ? Color.studioAccent : .secondary)
        .accessibilityLabel("Articulation marks")
        .help("Articulation marks")
    }
}

private struct Segment: ButtonStyle {
    let active: Bool
    var padded = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, padded ? 6 : 0)
            .frame(minHeight: 28)
            .foregroundStyle(active ? Color.studioBase : .white)
            .background(active ? Color.studioAccent : padded ? Color.studioRaised : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
            .brightness(configuration.isPressed ? -0.16 : 0)
            .accessibilityAddTraits(active ? [.isSelected] : [])
    }
}

private extension View {
    func panelGroup() -> some View {
        padding(2).background(Color.black.opacity(0.17), in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct DurationIcon: View {
    let power: Int

    var body: some View {
        Canvas { ctx, size in
            let y: CGFloat = power == 0 ? 12 : 19
            let x: CGFloat = power == 0 ? 8 : 5.5
            ctx.translateBy(x: x, y: y)
            ctx.rotate(by: .degrees(-22))
            let head = Path(ellipseIn: CGRect(x: -4.4, y: -2.8, width: 8.8, height: 5.6))
            if power <= 1 { ctx.stroke(head, with: .foreground, lineWidth: 1.5) }
            else { ctx.fill(head, with: .foreground) }
            if power == 0 { return }
            ctx.rotate(by: .degrees(22))
            ctx.translateBy(x: -x, y: -y)
            var path = Path()
            path.move(to: CGPoint(x: 9, y: 18))
            path.addLine(to: CGPoint(x: 9, y: 2))
            ctx.stroke(path, with: .foreground, lineWidth: 1.35)
            for i in 0..<max(0, power-2) {
                let top = CGFloat(i*4)+2
                var flag = Path()
                flag.move(to: CGPoint(x: 8.4, y: top))
                flag.addCurve(to: CGPoint(x: 14, y: top+9), control1: CGPoint(x: 13, y: top+5), control2: CGPoint(x: 16, y: top+4))
                flag.addQuadCurve(to: CGPoint(x: 8.4, y: top+4), control: CGPoint(x: 14, y: top+6))
                ctx.fill(flag, with: .foreground)
            }
        }.frame(width: 16, height: 24)
    }
}
