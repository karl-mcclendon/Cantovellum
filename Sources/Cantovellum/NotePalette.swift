import AppKit
import SwiftUI
import ScoreCore

struct EditorBar: View {
    @EnvironmentObject private var w: Workspace
    let width: CGFloat
    private var compact: Bool { width < 1300 }
    private var tiny: Bool { width < (compact ? 1250 : 1560) }

    var body: some View {
        HStack(spacing: tiny ? 4 : 6) {
            if compact {
                editor.pickerStyle(.menu).frame(width: 103)
            } else {
                editor.pickerStyle(.segmented).frame(width: 414)
            }
            if w.panel == .mixer {
                Spacer()
                Button("Add Part", systemImage: "plus", action: w.addTrack)
            } else if w.panel == .spotting {
                Spacer()
                spotControls
            } else if let editor = w.noteEditor {
                NotationControls(width: width, tiny: tiny).environmentObject(editor)
            } else {
                Spacer()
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
        }
        .labelsHidden()
        .help(EditorPanel.allCases.enumerated().map { "\($1.rawValue)  ⌘\($0 + 1)" }.joined(separator: "    "))
    }

    private var spotControls: some View {
        HStack(spacing: 12) {
            if w.score.spots.count > 1 {
                let spots = w.orderedSpots
                let id = w.spotID ?? spots.first?.id
                ControlGroup {
                    Button("Previous spot", systemImage: "chevron.up") { w.navigateSpot(by: -1) }
                        .disabled(id == spots.first?.id)
                        .help("Previous spot  ↑")
                    Button("Next spot", systemImage: "chevron.down") { w.navigateSpot(by: 1) }
                        .disabled(id == spots.last?.id)
                        .help("Next spot  ↓")
                }
                .labelStyle(.iconOnly)
                .controlSize(.regular)
                .fixedSize()
            }
            Button(action: w.addSpotAtPlayhead) {
                HStack(spacing: 7) {
                    Label("Add Spot", systemImage: "plus")
                    Text("⇧⌘M").font(.system(size: 11)).opacity(0.8)
                }
                .padding(.horizontal, 10)
                .frame(height: 29)
                .contentShape(Rectangle())
            }
            .buttonStyle(StudioButton(color: .studioAccent))
            .accessibilityLabel("Add spot at playhead")
            .help("Add spot at playhead  ⇧⌘M")
        }
    }
}

private struct NotationControls: View {
    @EnvironmentObject private var w: Workspace
    let width: CGFloat
    let tiny: Bool
    private var hints: Bool { width >= 1420 || (width >= 1100 && width < 1300) }

    var body: some View {
        HStack(spacing: tiny ? 4 : 6) {
            controls.fixedSize()
            Divider().frame(height: 25)
            selection
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(minWidth: 60)
                .help(w.correcting ? "Duration changes the selected notes." : "Duration applies to the next note.")
            rhythm.fixedSize()
            grid.fixedSize()
            Spacer(minLength: 1)
            if w.correcting {
                corrections
            } else if w.panel == .score {
                Button {
                    w.writingInspector.toggle()
                } label: {
                    Label(w.selectedTrack?.percussion == nil ? "Markings" : "Hits", systemImage: "sidebar.right")
                        .foregroundStyle(w.showsWriteToolbox ? Color.studioAccent : .primary)
                }
                .disabled(w.selectedTrack == nil)
                .help(w.selectedTrack?.percussion == nil ? "Show or hide the writing inspector for accidentals, chords and markings" :
                        "Show or hide named hits and markings")
            }
            if !w.isPianoSketch {
                Button { w.showComposition = true } label: {
                    Label("Expression", systemImage: "slider.horizontal.3")
                }
                .help("Expression & Markers  ⌘E")
                .accessibilityLabel("Expression and markers")
            }
            Button { w.followPlayhead.toggle() } label: {
                Image(systemName: "arrow.right.to.line").foregroundStyle(w.followPlayhead ? Color.studioAccent : .secondary)
                    .frame(width: 26, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Follow playhead")
            .accessibilityValue(w.followPlayhead ? "On" : "Off")
            .help("Follow playhead  ⇧⌘F")
            zoom
        }
        .labelStyle(EditorLabel(compact: tiny))
    }

    @ViewBuilder private var selection: some View {
        if w.correcting && w.selectedTrack?.percussion != nil && w.selectedNoteIDs.count == 1 {
            ViewThatFits(in: .horizontal) {
                Text(w.noteSelectionTitle).fixedSize()
                Text("1 hit")
            }
            .frame(maxWidth: tiny ? 60 : 125)
        } else {
            Text(w.correcting ? w.noteSelectionTitle : "Next note")
        }
    }

    private var controls: some View {
        HStack(spacing: 1) {
            tool(.pointer, "cursorarrow", "Select", "V")
            tool(.pencil, "pencil", "Write", "N or P")
            tool(.pointer, "pianokeys", "Step", "⌘K", step: true)
                .disabled(w.selectedTrack == nil)
        }
        .padding(2)
        .background(Color.black.opacity(0.17), in: RoundedRectangle(cornerRadius: 6))
    }

    private func tool(_ tool: EditorTool, _ icon: String, _ title: String, _ key: String, step: Bool = false) -> some View {
        let active = step ? w.stepSource == .keyboard : w.stepSource == .off && w.tool == tool
        return Button {
            _ = NSApp?.keyWindow?.makeFirstResponder(nil)
            if step { w.toggleStep() } else { w.chooseTool(tool) }
        } label: {
            HStack(spacing: 4) {
                if hints { Image(systemName: icon) }
                Text(title)
                if hints { shortcut(key == "N or P" ? "N" : key) }
            }
            .padding(.horizontal, tiny ? 4 : 7)
            .frame(minWidth: tiny ? 23 : 27, minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(Segment(active: active))
        .accessibilityLabel(title)
        .help(title + "  " + key)
    }

    private func shortcut(_ key: String) -> some View {
        Text(key).font(.system(size: 10, weight: .medium, design: .rounded)).opacity(0.75)
    }

    private var rhythm: some View {
        let power = w.paletteRhythm?.power
        return HStack(spacing: 1) {
            ForEach(Workspace.noteLengths.indices, id: \.self) { index in
                Button {
                    w.setLength(Workspace.noteLengths[index])
                } label: {
                    HStack(spacing: 1) {
                        DurationIcon(power: index)
                        if hints { shortcut(String(index + 1)) }
                    }.frame(width: hints ? 33 : 25)
                }
                .buttonStyle(Segment(active: power == index))
                .accessibilityLabel(Workspace.noteLabels[index] + " note")
                .help(Workspace.noteLabels[index] + " note  \(index + 1)")
            }
            modifier("Dot", "7", active: w.isDotted, action: w.toggleDot)
                .disabled(!w.canToggleDot)
            modifier("Triplet", "8", active: w.isTriplet, action: w.toggleTriplet)
                .disabled(!w.canToggleTriplet)
            modifier("Rest", "0", active: false, action: w.writeRest)
                .disabled(w.correcting || w.stepSuspended || w.selectedTrack == nil)
        }
        .padding(2)
        .background(Color.black.opacity(0.17), in: RoundedRectangle(cornerRadius: 6))
    }

    private func modifier(_ title: String, _ key: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                if hints { shortcut(key) }
            }.padding(.horizontal, tiny ? 5 : 7)
        }
        .buttonStyle(Segment(active: active))
        .accessibilityLabel(title)
        .help(title + "  " + key)
    }

    private var grid: some View {
        HStack(spacing: 4) {
            Text("Grid").foregroundStyle(.secondary)
            Picker("Grid", selection: $w.snap) {
                ForEach(Workspace.gridLengths, id: \.0) { ticks, label in Text(label).tag(ticks) }
            }
            .labelsHidden().frame(width: 67)
            .help("Snap positions within each bar. Note duration stays unchanged.")
        }
    }

    private var zoom: some View {
        HStack(spacing: 4) {
            if width >= 1640 {
                Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
                Slider(value: $w.zoom, in: 0.5...2, step: 0.05).frame(width: 74)
                Button("\(Int((w.zoom * 100).rounded()))%") { w.zoom = 1 }
                    .buttonStyle(.plain).frame(width: 38).monospacedDigit().help("Reset zoom  ⌘0")
            } else {
                Menu("\(Int((w.zoom * 100).rounded()))%") {
                    ForEach([50,75,90,100,125,150,175,200], id: \.self) { value in
                        Button("\(value)%") { w.zoom = Double(value)/100 }
                    }
                }.frame(width: 61).help("Zoom")
            }
        }
    }

    private var corrections: some View {
        let notes = w.selectedNotes
        let first = notes.min { $0.start < $1.start }
        let last = notes.max { $0.start < $1.start }
        let slurred = first?.slurStart == true && last?.slurEnd == true
        return Menu(tiny ? "Edit" : "Edit Notes") {
            if let hits = w.selectedTrack?.percussion {
                Menu("Change Hit") {
                    ForEach(hits) { hit in
                        Button(hit.name) { w.moveSelectedHit(to: hit) }
                    }
                }
                .disabled(notes.count != 1 || hits.count < 2)
            } else {
                Button("♭  Flat") { w.setAccidental(-1) }
                Button("♮  Natural") { w.setAccidental(0) }
                Button("♯  Sharp") { w.setAccidental(1) }
            }
            Divider()
            Menu("Markings") {
                MarkingMenuItems(sound: w.selectedTrack?.currentSound, selected: notes.commonMarks,
                                 normalTitle: "Clear Marks", choose: w.toggleWrittenMark)
            }
            if w.panel == .score {
                Button(w.writingInspector ? "Hide Markings Inspector" : "Show Markings Inspector") {
                    w.writingInspector.toggle()
                }
            }
            Button(slurred ? "Remove Slur" : "Slur", action: w.toggleSlur)
                .disabled(first?.start == last?.start)
            Button(first?.tieToNext == true ? "Untie" : "Tie", action: w.toggleTie)
            if !w.isPianoSketch {
                Divider()
                Button("Note Properties…", action: w.showNoteProperties).keyboardShortcut("i")
            }
        }
        .fixedSize()
        .accessibilityLabel("Edit selected notes")
        .help(w.selectedTrack?.percussion == nil ? "Change accidentals, markings, slurs and ties on the selection." :
                "Change the selected hit, markings, slurs and ties.")
    }
}

private struct EditorLabel: LabelStyle {
    let compact: Bool

    func makeBody(configuration: Configuration) -> some View {
        if compact { configuration.icon } else { Label(configuration).labelStyle(.titleAndIcon) }
    }
}

private struct Segment: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    let active: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minHeight: 28)
            .foregroundStyle(active ? Color.studioBase : .white)
            .background(active ? Color.studioAccent : Color.clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
            .brightness(configuration.isPressed ? -0.16 : 0)
            .opacity(enabled ? 1 : 0.4)
            .accessibilityAddTraits(active ? [.isSelected] : [])
    }
}

struct DurationIcon: View {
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
