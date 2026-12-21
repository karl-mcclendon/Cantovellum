import ScoreCore
import SwiftUI

struct WritingMarkings {
    let quick: [Articulation]
    let sections: [MarkingChoices.Group]

    init(track: Track?) {
        let strings = track.map(MixerFamily.init) == .strings
        let quick: [Articulation] = track?.percussion != nil
            ? [.staccato, .tenuto, .accent, .marcato, .roll, .sforzando]
            : [.staccato, .tenuto, .accent, .marcato, strings ? .pizzicato : .trill, .tremolo]
        self.quick = quick
        let choices = MarkingChoices(sound: track?.currentSound)
        let remaining = (choices.common + choices.groups.flatMap(\.marks)).filter { $0 != .normal && !quick.contains($0) }
        let families = Dictionary(grouping: remaining) { mark -> ArticulationGroup in
            switch mark {
            case .legato: .expression
            case .pizzicato: .strings
            default: mark.group
            }
        }
        let mapped = choices.patch.filter { !quick.contains($0) }
        var sections = [MarkingChoices.Group]()
        if !mapped.isEmpty { sections.append(.init(id: "On This Instrument", marks: mapped)) }
        for family in ArticulationGroup.allCases {
            if let marks = families[family] { sections.append(.init(id: family.rawValue, marks: marks)) }
        }
        self.sections = sections
    }
}

struct WritingToolbox: View {
    @EnvironmentObject private var w: Workspace
    let height: CGFloat
    let activeMarks: [Articulation]
    @Binding var expandedMarkingSections: Set<String>

    private var compact: Bool { height < 620 }
    private var short: Bool { height < 380 }
    private var step: Bool { w.stepSource == .keyboard }
    private var inset: CGFloat { compact ? 10 : 12 }
    private var gap: CGFloat { compact ? 5 : 7 }
    private var buttonHeight: CGFloat { compact ? 25 : 29 }
    private var sectionInset: CGFloat { short ? 6 : compact ? 8 : 11 }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, inset)
                .padding(.vertical, sectionInset)
            Divider()
            ScrollViewReader { scroll in
                if !compact {
                    entryControls
                        .padding(.horizontal, inset)
                        .padding(.vertical, sectionInset)
                    Divider()
                    markingTitle
                        .padding(.horizontal, inset)
                        .padding(.top, sectionInset)
                        .padding(.bottom, gap)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: sectionInset) {
                        if compact {
                            entryControls.padding(.top, sectionInset).id("pitch")
                            Divider()
                        }
                        markings(scroll).id("markings")
                    }
                    .padding(.horizontal, inset)
                    .padding(.bottom, sectionInset)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: step) { _, _ in
                    if compact { scroll.scrollTo("pitch", anchor: .top) }
                }
            }
        }
        .controlSize(.small)
        .font(.system(size: 12, weight: .medium))
        .background(Color.studioPanel)
        .background { WritingToolsRegion().allowsHitTesting(false) }
        .overlay(alignment: .leading) { Color.black.opacity(0.55).frame(width: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Score writing tools")
    }

    @ViewBuilder private var entryControls: some View {
        if let hits = w.selectedTrack?.percussion {
            percussion(hits).disabled(w.stepSuspended)
        } else if step {
            keyboard.disabled(w.stepSuspended)
        } else {
            pitch
        }
    }

    private func percussion(_ hits: [PercussionHit]) -> some View {
        let selected = Set(w.selectedNotes.map(\.pitch))
        let count = min(hits.count, compact ? 4 : 6)
        let height = CGFloat(count) * (buttonHeight + gap) - gap
        return VStack(alignment: .leading, spacing: gap) {
            HStack {
                sectionLabel(w.correcting ? "Change hit" : "Hits")
                Spacer()
                if !step && !w.correcting && hits.count > 1 {
                    Button("Same beat  ⇧", action: w.toggleChord)
                        .buttonStyle(WritingButton(active: w.chord, height: buttonHeight))
                        .frame(width: 96)
                        .help("Add the next hit at the preceding onset. Shift-click to do this once.")
                }
            }
            ScrollView {
                VStack(spacing: gap) {
                    ForEach(hits.indices, id: \.self) { index in
                        let hit = hits[index]
                        let place = hits.count == 1 ? "Center" : PercussionHit.positionName(hit.position)
                        let key = Workspace.hitKeys[index].uppercased()
                        Button {
                            if step {
                                w.tapStepKey(index)
                            } else if w.correcting {
                                w.moveSelectedHit(to: hit)
                            } else {
                                w.writeHit(hit, adding: NSEvent.modifierFlags.contains(.shift))
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if step { Text(key).fontWeight(.bold).frame(width: 14) }
                                Text(hit.name).lineLimit(1)
                                Spacer(minLength: 0)
                                Text(place).font(.caption).opacity(0.8)
                            }
                            .padding(.horizontal, 8)
                        }
                        .buttonStyle(WritingButton(active: step ? w.stepChord.isHeld(index) : selected.contains(hit.pitch),
                                                  height: buttonHeight))
                        .disabled(w.correcting && w.selectedNoteIDs.count != 1)
                        .accessibilityLabel(hit.name)
                        .accessibilityValue(step ? "\(place), key \(key)" : place)
                        .help("\(hit.name) · \(place) · MIDI \(hit.pitch)")
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: height)
            if step {
                Text("Hold keys together. Release to advance.").font(.caption).foregroundStyle(.secondary)
            } else if w.correcting && w.selectedNoteIDs.count > 1 {
                Text("Select one note to change its hit.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var position: String {
        let tick = w.entryTick
        if tick >= w.score.lengthTicks { return w.isPianoSketch ? "End of sketch" : "End of score" }
        let beat = Score.ppq * 4 / w.score.denominator
        let offset = tick % beat
        let place = "Bar \(tick / w.score.ticksPerBar + 1) · Beat \(tick % w.score.ticksPerBar / beat + 1)"
        return offset == 0 ? place : place + " + \(offset)t"
    }

    private var location: some View {
        HStack(spacing: 5) {
            if !w.isPianoSketch {
                Text(w.selectedTrack?.name ?? "")
                    .foregroundStyle(Color.studioAccent)
                    .lineLimit(1)
                    .help(w.selectedTrack?.name ?? "")
                Spacer(minLength: 0)
            }
            Text(position)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .layoutPriority(1)
                .help("Writing position · " + position)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.system(size: compact ? 11 : 12, weight: .medium))
    }

    private var header: some View {
        VStack(spacing: gap) {
            HStack(spacing: 6) {
                if compact {
                    location
                } else {
                    Text(w.correcting ? w.noteSelectionTitle : "Next note").font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                }
                Button { w.writingInspector = false } label: {
                    HStack(spacing: 6) {
                        if !compact { Text("Close") }
                        Image(systemName: "xmark")
                    }
                    .frame(minWidth: 21, minHeight: 21)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Close writing inspector")
                .help("Close writing inspector")
            }
            if !compact { location }
        }
    }

    private func sectionLabel(_ name: String) -> some View {
        Text(name.uppercased())
            .font(.system(size: 10, weight: .bold))
            .tracking(1.05)
            .foregroundStyle(.secondary)
    }

    private var pitch: some View {
        VStack(alignment: .leading, spacing: gap) {
            if !short { sectionLabel("Pitch") }
            HStack(spacing: 4) {
                ForEach(-1...1, id: \.self) { value in
                    let name = ["Flat", "Natural", "Sharp"][value + 1]
                    Button {
                        w.setAccidental(value)
                    } label: {
                        Text(["♭", "♮", "♯"][value + 1]).font(.system(size: 19, weight: .medium))
                    }
                    .buttonStyle(WritingButton(active: w.accidental == value, height: buttonHeight))
                    .accessibilityLabel(name)
                    .help(name + (w.correcting ? " on selected notes" : " on the next note only"))
                }
                Button("Chord   ⇧", action: w.toggleChord)
                    .buttonStyle(WritingButton(active: w.chord, height: buttonHeight))
                    .frame(width: 84)
                    .disabled(w.correcting)
                    .accessibilityLabel("Chord")
                    .help("Keep adding pitches at the same onset. Shift-click or Shift + A–G for one tone.")
            }
            if !compact {
                Text(w.correcting ? "Changes apply to the selected notes." : "Press N to write. Hold ⇧ to add a chord tone.")
                    .foregroundStyle(.secondary)
                    .font(.system(size: 11.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var keyboard: some View {
        VStack(alignment: .leading, spacing: gap) {
            HStack(spacing: 7) {
                sectionLabel("Octave")
                Spacer()
                Button("− Z") { w.stepOctave -= 1 }
                    .disabled(w.stepOctave <= -1)
                    .accessibilityLabel("Octave down")
                Text("C\(w.stepOctave)").monospacedDigit().frame(minWidth: 26)
                Button("+ X") { w.stepOctave += 1 }
                    .disabled(w.stepOctave >= 8)
                    .accessibilityLabel("Octave up")
            }
            StepKeyboardView().frame(height: compact ? 48 : 58)
            if !short {
                Text("Release all keys to advance.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var markingTitle: some View {
        HStack(spacing: 6) {
            sectionLabel("Markings")
            if !activeMarks.isEmpty {
                Text("\(activeMarks.count) active")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.studioAccent)
                    .help(activeMarks.map(\.title).joined(separator: ", "))
            }
            Spacer()
            Button("Clear") { w.togglePaletteMark(.normal) }
                .buttonStyle(.plain)
                .foregroundStyle(Color.studioAccent)
                .disabled(!w.correcting && activeMarks.isEmpty)
                .accessibilityLabel(w.correcting ? "Clear selected markings" : "Clear next markings")
        }
    }

    private func markings(_ scroll: ScrollViewProxy) -> some View {
        let choices = WritingMarkings(track: w.selectedTrack)
        return VStack(alignment: .leading, spacing: gap) {
            if compact { markingTitle }
            markGrid(choices.quick, icons: true)
            VStack(spacing: 0) {
                ForEach(choices.sections) { section in
                    markingSection(section, scroll: scroll)
                }
            }
        }
    }

    private func markingSection(_ group: MarkingChoices.Group, scroll: ScrollViewProxy) -> some View {
        let expanded = expandedMarkingSections.contains(group.id)
        let active = group.marks.filter(activeMarks.contains)
        return VStack(spacing: 0) {
            Divider()
            Button {
                expandedMarkingSections.formSymmetricDifference([group.id])
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    Text(group.id).fontWeight(.semibold).fixedSize()
                    Spacer(minLength: 0)
                    if !active.isEmpty {
                        Text(!expanded && active.count == 1 ? active[0].title : "\(active.count) active")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.studioAccent)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: buttonHeight + 1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(group.id)
            .accessibilityValue(([expanded ? "Expanded" : "Collapsed"] + active.map(\.title)).joined(separator: ", "))
            .help(active.isEmpty ? group.id : active.map(\.title).joined(separator: ", "))
            if expanded {
                markGrid(group.marks, icons: false)
                    .padding(.bottom, gap)
            }
        }
        .onChange(of: expanded) { _, open in
            guard open else { return }
            DispatchQueue.main.async { scroll.scrollTo(group.id) }
        }
    }

    private func markGrid(_ marks: [Articulation], icons: Bool) -> some View {
        Grid(horizontalSpacing: gap, verticalSpacing: gap) {
            ForEach(Array(stride(from: 0, to: marks.count, by: 2)), id: \.self) { row in
                GridRow {
                    markButton(marks[row], icon: icons)
                        .gridCellColumns(row + 1 == marks.count ? 2 : 1)
                    if row + 1 < marks.count { markButton(marks[row + 1], icon: icons) }
                }
            }
        }
    }

    private func markButton(_ mark: Articulation, icon: Bool) -> some View {
        Button {
            w.togglePaletteMark(mark)
        } label: {
            HStack(spacing: 4) {
                if icon { QuickMarkIcon(mark: mark) }
                Text(mark.title).font(.system(size: 11.5, weight: .medium))
                    .lineLimit(icon ? 1 : 2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.9)
                if icon { Spacer(minLength: 0) }
            }
            .padding(.horizontal, 6)
        }
        .buttonStyle(WritingButton(active: activeMarks.contains(mark), height: icon ? buttonHeight : 32))
        .accessibilityLabel(mark.title)
        .help(mark.title + (w.correcting ? " on selected notes" : " on upcoming notes until cleared"))
    }
}

private struct WritingToolsRegion: NSViewRepresentable {
    final class Region: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            (window as? EditorWindow)?.writingTools = self
        }
    }

    func makeNSView(context: Context) -> Region { Region() }
    func updateNSView(_ view: Region, context: Context) {}
}

private struct WritingButton: ButtonStyle {
    var active = false
    let height: CGFloat
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .foregroundStyle(active ? Color.studioBase : .white)
            .background(active ? Color.studioAccent : .studioRaised,
                        in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
            .brightness(configuration.isPressed ? -0.13 : 0)
            .opacity(enabled ? 1 : 0.42)
            .accessibilityAddTraits(active ? [.isSelected] : [])
    }
}
