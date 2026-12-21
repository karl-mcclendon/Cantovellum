import Orchestra
import SwiftUI
import ScoreCore

private struct MasterMeterView: View {
    @ObservedObject var meter: MasterMeter

    var body: some View {
        VStack(spacing: 3) {
            channel("L", meter.levels.left)
            channel("R", meter.levels.right)
        }
        .padding(.horizontal, 8)
        .frame(height: 38)
        .background(Color(red: 0.055, green: 0.080, blue: 0.096), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.black.opacity(0.8)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stereo master output")
        .accessibilityValue(readout)
        .help("Master sample peaks in dBFS\n\(readout)")
    }

    private func channel(_ name: String, _ level: MeterLevels.Channel) -> some View {
        let fill = CGFloat(min(1, max(0, ((level.dbFS ?? -60) + 60) / 60)))
        return HStack(spacing: 5) {
            Text(name).foregroundStyle(Color.studioAccent)
            ZStack(alignment: .leading) {
                Color.white.opacity(0.10)
                LinearGradient(stops: [
                    .init(color: .mint, location: 0),
                    .init(color: .green, location: 0.75),
                    .init(color: .yellow, location: 0.84),
                    .init(color: .orange, location: 1)
                ], startPoint: .leading, endPoint: .trailing)
                .mask(alignment: .leading) { Rectangle().frame(width: 86 * fill) }
                HStack(spacing: 0) {
                    ForEach(1..<20, id: \.self) { _ in
                        Spacer(minLength: 0)
                        Color.black.opacity(0.55).frame(width: 1)
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(width: 86, height: 7)
            .clipShape(RoundedRectangle(cornerRadius: 1.5))
            Text(level.clipped ? "CLIP" : level.dbFS.map { String(format: "%.1f", $0) } ?? "−∞")
                .foregroundStyle(level.clipped ? Color.red : Color.white.opacity(0.85))
                .frame(width: 32, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .semibold, design: .monospaced))
    }

    private var readout: String {
        func description(_ level: MeterLevels.Channel) -> String {
            let value = level.dbFS.map { String(format: "%.1f dBFS", $0) } ?? "below −60 dBFS"
            return level.clipped ? value + ", clipped" : value
        }
        return "Left \(description(meter.levels.left)), right \(description(meter.levels.right))"
    }
}

struct StudioView: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                TransportBar(showMeter: geometry.size.width >= 1340, compact: geometry.size.width < 1160,
                             playback: workspace.transport)
                EditorBar(width: geometry.size.width)
                Divider()
                if workspace.showTimeline && workspace.panel.editsParts {
                    Timeline()
                        .frame(height: min(geometry.size.height * 0.225,
                                           22 + 24 * CGFloat(min(7, max(1, workspace.score.tracks.count)))))
                    Divider()
                }
                Group {
                    switch workspace.panel {
                    case .score: ScoreView(expandedMarkingSections: $workspace.expandedMarkingSections)
                    case .pianoRoll: PianoRollView()
                    case .mixer: MixerView()
                    case .sketchbook: SketchbookView()
                    case .spotting: SpottingView()
                    case .brief: BriefView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                Divider()
                if let activity = workspace.agentActivity {
                    AgentActivityStrip(activity: activity, dismiss: workspace.clearAgentActivity)
                }
                if let review = workspace.visibleReview {
                    RevisionStrip(review: review)
                        .id(review.current.revision)
                }
                StatusStrip(editor: workspace.noteEditor ?? workspace)
                    .popover(item: $workspace.properties, arrowEdge: .top) { target in
                        PropertiesPopover(target: target).environmentObject(workspace)
                    }
            }
            .background(Color.studioBase)
        }
        .playbackLoading(workspace.showComposition ? nil : workspace.loadingProgress, cancel: workspace.cancelLoading)
        .sheet(isPresented: $workspace.showSettings) {
            ScoreSettings(title: workspace.score.title, bars: String(workspace.score.bars))
                .environmentObject(workspace)
        }
        .sheet(isPresented: $workspace.showComposition) {
            CompositionView().environmentObject(workspace)
        }
        .sheet(item: $workspace.sketchDirection) { draft in
            SketchDirectionEditor(draft: draft).environmentObject(workspace)
        }
        .sheet(item: $workspace.soundEditor) { editor in
            SoundLibraryView(workspace: workspace, editor: editor).environmentObject(workspace)
        }
        .alert("Articulation conflict", isPresented: Binding(
            get: { workspace.playbackIssue != nil },
            set: { if !$0 { workspace.playbackIssue = nil } }
        ), presenting: workspace.playbackIssue) { issue in
            let ids = workspace.affectedNotes(for: issue)
            if !ids.isEmpty {
                Button(ids.count > 1 ? "Select Chord" : "Select Note") {
                    workspace.selectPlaybackNotes(ids, on: issue.trackID)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { issue in
            Text(issue.message(in: workspace.score))
        }
        .tint(Color.studioAccent)
        .preferredColorScheme(.dark)
    }
}

struct StudioButton: ButtonStyle {
    var color: Color?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(color == nil ? Color.white.opacity(0.9) : Color.studioBase)
            .background((color ?? .studioRaised).gradient, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.09)))
            .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
            .brightness(configuration.isPressed ? -0.17 : 0)
    }
}

private struct ControlButton: View {
    let icon: String
    let hint: String
    var active: Color?
    var width: CGFloat = 32
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: width, height: 31).contentShape(Rectangle())
        }
        .buttonStyle(StudioButton(color: active))
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .help(hint)
        .accessibilityLabel(hint)
    }
}

private struct TransportBar: View {
    let showMeter: Bool
    let compact: Bool
    @ObservedObject var playback: Workspace
    @EnvironmentObject private var w: Workspace

    private func barButton(forward: Bool) -> some View {
        let hint = forward ? "Forward one bar at the same beat  ]" : "Back one bar at the same beat  ["
        return Button { playback.moveBar(forward ? 1 : -1) } label: {
            Text((forward ? "+1" : "−1") + (compact ? "" : " bar"))
                .font(.system(size: 12, weight: .medium))
                .frame(width: compact ? 32 : 54, height: 31)
                .contentShape(Rectangle())
        }
        .buttonStyle(StudioButton())
        .accessibilityLabel(hint)
        .help(hint)
    }

    var body: some View {
        HStack(spacing: compact ? 6 : 12) {
            HStack(spacing: 3) {
                if w.panel.editsParts {
                    ControlButton(icon: "rectangle.topthird.inset.filled", hint: "Show arrangement  ⌘T",
                                  active: w.showTimeline ? .studioAccent : nil) { w.showTimeline.toggle() }
                }
                ControlButton(icon: "arrow.uturn.backward", hint: "Undo  ⌘Z", enabled: w.undoName != nil, action: w.undo)
                ControlButton(icon: "arrow.uturn.forward", hint: "Redo  ⇧⌘Z", enabled: w.redoName != nil, action: w.redo)
            }
            Spacer(minLength: 0)
            HStack(spacing: 3) {
                ControlButton(icon: "backward.end.fill", hint: "Stop and go to beginning" + (w.panel == .spotting ? "" : "  ↩"),
                              action: playback.stop)
                barButton(forward: false)
                ControlButton(icon: playback.isPlaying || playback.isLoading ? "pause.fill" : "play.fill",
                              hint: playback.isPreviewing ? "Stop preview  Space" : "Play or pause  Space",
                              active: playback.isPlaying ? .mint : nil, width: 44, action: playback.togglePlayback)
                barButton(forward: true)
                if w.noteEditor != nil || playback.isPreviewing {
                    Button(action: playback.hearPhrase) {
                        HStack(spacing: 6) {
                            Image(systemName: playback.isPreviewing ? "stop.fill" : "headphones")
                            if !compact {
                                Text(playback.auditionTitle)
                                Text("⇧Space").font(.system(size: 10)).opacity(0.8)
                            }
                        }
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: compact ? 34 : 170, height: 31)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(StudioButton(color: playback.isPreviewing ? .studioAccent : nil))
                    .accessibilityLabel(playback.auditionTitle)
                    .help(playback.isPreviewing ? "Stop preview and return to the playhead  Space" : playback.auditionTitle + " with all audible parts  ⇧Space")
                }
                ControlButton(icon: "repeat", hint: playback.canPlayIntro && playback.playbackScore.loopIntro
                              ? "Play intro once, then cycle  ⌘L" : "Cycle  ⌘L",
                              active: playback.score.loopEnabled && !playback.isPreviewing ? .studioLoop : nil,
                              enabled: !playback.isPreviewing, action: playback.toggleLoop)
                    .contextMenu {
                        Toggle("Play Intro Before Cycle", isOn: Binding(
                            get: { playback.canPlayIntro && playback.score.loopIntro },
                            set: { _ in playback.toggleLoopIntro() }
                        ))
                        .disabled(!playback.canPlayIntro || playback.isPreviewing)
                    }
            }
            .disabled(!w.hasTransport)
            LCD(playback: playback, compact: compact)
                .disabled(!w.hasTransport || playback.isPreviewing)
            Spacer(minLength: 0)
            if showMeter { MasterMeterView(meter: playback.conductor.meter) }
            if w.panel.editsParts {
                if compact {
                    ControlButton(icon: "music.note.list", hint: "Instrument Setup", enabled: w.canPresentSheet,
                                  action: w.configureInstruments)
                } else {
                    Button(action: w.configureInstruments) {
                        Label("Instruments", systemImage: "music.note.list").padding(.horizontal, 9).frame(height: 31)
                    }
                    .buttonStyle(StudioButton())
                    .fixedSize()
                    .disabled(!w.canPresentSheet)
                    .accessibilityLabel("Instrument Setup")
                    .help("Instrument Setup • Plug-ins, instruments and palettes")
                }
                ViewThatFits(in: .horizontal) {
                    Button { w.export(.audio) } label: {
                        Label("Bounce", systemImage: "waveform").padding(.horizontal, 10).frame(height: 31)
                    }
                    .buttonStyle(StudioButton())
                    .disabled(w.renderJob != nil)
                    ControlButton(icon: "waveform", hint: "Bounce Audio  ⌘B", enabled: w.renderJob == nil) { w.export(.audio) }
                }
                .help("Bounce Audio  ⌘B")
            } else {
                Label(playback.isPreviewing ? "Preview" : w.panel == .sketchbook ? "Piano" : "Full score",
                      systemImage: playback.isPreviewing ? "headphones" : w.panel == .sketchbook ? "pianokeys" : "music.note.list")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.studioAccent)
                    .frame(minWidth: 90)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 68)
        .background(LinearGradient(colors: [.studioRaised, .studioPanel], startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .bottom) { Color.black.opacity(0.55).frame(height: 1) }
    }
}

private struct LCD: View {
    @ObservedObject var playback: Workspace
    let compact: Bool
    @EnvironmentObject private var w: Workspace
    @State private var editTime = false
    @State private var editTempo = false
    @State private var editMeter = false
    @State private var editKey = false

    private var score: Score { playback.transportScore }
    private var time: String {
        let bar = score.ticksPerBar
        let beat = Score.ppq * 4 / score.denominator
        let tick = playback.playhead
        return String(format: "%03d %02d %03d", tick / bar + 1, tick % bar / beat + 1, tick % beat)
    }

    var body: some View {
        HStack(spacing: 0) {
            Button { editTime = true } label: {
                let label = w.panel == .spotting ? Score.elapsedTime(score.seconds(at: playback.playhead)) : "BAR   BEAT   TICK"
                readout(label, time, width: compact ? 128 : 149)
            }
            .popover(isPresented: $editTime) {
                VStack(alignment: .leading) {
                    Text("Playhead").font(.headline)
                    Slider(value: Binding(get: { Double(playback.playhead) }, set: { playback.seek(to: Int($0)) }),
                           in: 0...Double(playback.score.lengthTicks))
                    Text(time).monospacedDigit()
                }.frame(width: 275).padding()
            }
            .help("Scrub the playhead")
            separator
            Group {
                Button { editTempo = true } label: {
                    readout("TEMPO", score.tempo.formatted(.number.precision(.fractionLength(0...2))), width: compact ? 70 : 86)
                }
                .popover(isPresented: $editTempo) { TempoEntry(tempo: score.tempo) }
                .help("Change tempo in quarter notes per minute")
                separator
                Button { editMeter = true } label: {
                    readout("METER", "\(score.numerator)/\(score.denominator)", width: compact ? 56 : 70)
                }
                .popover(isPresented: $editMeter) { MeterEntry(top: score.numerator, bottom: score.denominator) }
                .help("Change the time signature")
                separator
                Button { editKey = true } label: {
                    readout("KEY", score.keyLabel, width: compact ? 53 : 62)
                }
                .popover(isPresented: $editKey) { KeyEntry() }
                .help("Set the key signature and mode")
            }
            .disabled(w.panel == .sketchbook)
        }
        .buttonStyle(.plain)
        .frame(height: 50)
        .background(Color(red: 0.055, green: 0.080, blue: 0.096), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.black.opacity(0.85), lineWidth: 1.5))
        .shadow(color: .white.opacity(0.15), radius: 0.4, y: 1)
    }

    private var separator: some View { Color.studioAccent.opacity(0.2).frame(width: 1, height: 35) }

    private func readout(_ label: String, _ value: String, width: CGFloat) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(Color.studioAccent.opacity(0.8))
            Text(value).font(.system(size: 20, weight: .medium, design: .monospaced))
                .lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(Color(red: 0.77, green: 0.94, blue: 1))
        }
        .frame(width: width, height: 46)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension Score {
    static func keyName(_ fifths: Int, mode: Tonality) -> String {
        let names = mode == .major
            ? ["C♭", "G♭", "D♭", "A♭", "E♭", "B♭", "F", "C", "G", "D", "A", "E", "B", "F♯", "C♯"]
            : ["A♭", "E♭", "B♭", "F", "C", "G", "D", "A", "E", "B", "F♯", "C♯", "G♯", "D♯", "A♯"]
        return names[fifths + 7]
    }

    var keyLabel: String { Score.keyName(key, mode: mode) + (mode == .minor ? "m" : "") }
}

private struct KeyEntry: View {
    @EnvironmentObject private var w: Workspace
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Tonality.allCases, id: \.self) { mode in
                Text(mode.rawValue.capitalized).font(.headline)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(40)), count: 5)) {
                    ForEach(-7...7, id: \.self) { fifths in
                        let active = w.score.mode == mode && w.score.key == fifths
                        Button {
                            w.edit("Change Key") { score in
                                score.key = fifths
                                score.mode = mode
                            }
                            dismiss()
                        } label: {
                            Text(Score.keyName(fifths, mode: mode)).frame(width: 40, height: 24)
                                .foregroundStyle(active ? Color.studioBase : .white)
                                .background(active ? Color.studioAccent : .studioRaised, in: RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(Score.keyName(fifths, mode: mode)) \(mode.rawValue)")
                    }
                }
            }
        }
        .frame(width: 232).padding()
    }
}

private struct TempoEntry: View {
    @EnvironmentObject private var w: Workspace
    @Environment(\.dismiss) private var dismiss
    @State var tempo: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tempo").font(.headline)
            HStack {
                TextField("Quarter notes per minute", value: $tempo, format: .number)
                    .frame(width: 80)
                    .onSubmit(apply)
                Stepper("BPM", value: $tempo, in: 20...400)
                Spacer()
                Button("Set", action: apply).keyboardShortcut(.defaultAction)
            }
            Slider(value: $tempo, in: 20...400, step: 1)
        }
        .frame(width: 236).padding()
    }

    private func apply() {
        w.edit("Change Tempo") { $0.tempo = min(400, max(20, tempo)) }
        dismiss()
    }
}

private struct MeterEntry: View {
    @EnvironmentObject private var w: Workspace
    @Environment(\.dismiss) private var dismiss
    @State var top: Int
    @State var bottom: Int

    var body: some View {
        HStack {
            Stepper("\(top)", value: $top, in: 1...32)
            Text("/")
            Picker("Beat unit", selection: $bottom) {
                ForEach([1, 2, 4, 8, 16, 32, 64], id: \.self) { Text("\($0)").tag($0) }
            }.labelsHidden().frame(width: 70)
            Button("Set") {
                w.edit("Change Meter") { score in
                    let full = score.loopEnd == score.lengthTicks
                    score.numerator = top
                    score.denominator = bottom
                    if full { score.loopEnd = score.lengthTicks }
                }
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
        .fixedSize()
        .padding()
    }
}


private struct StatusStrip: View {
    @ObservedObject var editor: Workspace
    @EnvironmentObject private var w: Workspace

    private var nextNote: some View {
        let step = editor.selectedTrack?.percussion == nil ? "Step   C\(editor.stepOctave)" : "Step"
        let mode = editor.stepSuspended ? "Step suspended" : editor.stepSource == .keyboard ? step : "Write"
        let marks = editor.nextMarks.isEmpty ? "" : " · " + editor.upcomingMarkings
        return Text(mode + "   " + editor.position(editor.entryTick) + "   " + Workspace.durationName(editor.duration) + marks)
            .foregroundStyle(Color.studioAccent)
            .help(editor.nextMarks.map(\.title).joined(separator: ", "))
            .layoutPriority(1)
    }

    var body: some View {
        HStack(spacing: 12) {
            if let warning = w.diskWarning {
                Label(warning.rawValue, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.studioLoop)
                Button("Save As…") { w.save(as: true) }
                Button(warning == .plugins ? "Review…" : "Reload") { w.reload(review: warning == .plugins) }
            } else if let job = w.renderJob {
                ProgressView().controlSize(.mini)
                Text("Exporting \(job)")
            } else if let notice = editor.notice ?? w.notice {
                Text(notice).foregroundStyle(Color.studioAccent)
                if w.undoName == "Remove Part" {
                    Button("Undo", action: w.undo).help("Restore removed part  ⌘Z")
                }
            } else if w.transport.isPreviewing {
                Text("Preview").foregroundStyle(Color.studioAccent)
                Text("Space to stop and return to the playhead")
            } else if w.panel == .brief {
                Text("Scoring brief").foregroundStyle(Color.studioAccent)
                Text("⇧⌘C  Copy reference for agent")
            } else if w.panel == .spotting {
                Text(w.score.spots.count == 1 ? "1 spot" : "\(w.score.spots.count) spots")
                    .foregroundStyle(Color.studioAccent)
                Text("⇧⌘M  Add at playhead      ↑ ↓  Select      ↩  Edit      ⇧⌘C  Copy reference for agent")
            } else if w.panel == .sketchbook && w.pianoEditor == nil {
                Button("New sketch", action: w.newSketch)
            } else if editor.panel == .score && editor.selectedTrack == nil {
                Button("Add a part to start writing", action: editor.addTrack)
            } else if w.noteEditor != nil && editor.entering && editor.entryTick == editor.score.lengthTicks {
                if editor.isPianoSketch {
                    Text("End of sketch · Increase the bar count above the piano to keep writing.")
                } else {
                    Button("End of score · Extend…") { w.showSettings = true }
                }
            } else if w.noteEditor != nil && editor.entering {
                nextNote
                if editor.stepSuspended {
                    Text("Pause to resume Step")
                } else if let hits = editor.selectedTrack?.percussion {
                    if editor.stepSource == .keyboard {
                        let keys = Workspace.hitKeys.prefix(hits.count).joined(separator: " ").uppercased()
                        Text("\(keys)    Hold keys together    Release to advance    0 Rest")
                    } else if editor.panel == .score {
                        Text("Click a hit position or open Hits    0 Rest    Drag to correct    Esc Select")
                    } else {
                        Text("Click a hit row to write    0 Rest    Drag to correct    Esc Select")
                    }
                } else if editor.stepSource == .keyboard {
                    Text("A W S E D F T G Y H U J K    Z / X Octave    0 Rest    Release chord to advance")
                } else {
                    Text("Click or A–G to enter    ⇧ Add to chord    0 Rest    Drag to correct    Esc Select")
                }
            } else if editor.restSelected && w.noteEditor != nil {
                Button("Write here") { editor.chooseTool(.pencil) }
                Text("Caret \(editor.position(editor.entryTick))    N Write    ⌘-click to insert one note    ⇧Space Hear bar")
            } else if editor.panel != .mixer && editor.tool == .eraser {
                Text("Erase").foregroundStyle(Color.studioAccent)
                Text("Click a note to remove it. Esc returns to Select.")
            } else if editor.panel != .mixer && !editor.selectedNoteIDs.isEmpty {
                if w.panel.hasScoreTimeline {
                    Button(action: w.showNoteProperties) {
                        Label(editor.noteSelectionTitle, systemImage: "info.circle")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.studioAccent)
                    .help("Note Properties  ⌘I")
                } else {
                    Text(editor.noteSelectionTitle)
                }
                if editor.selectedTrack?.percussion != nil {
                    Text("⌥← → Select hit    ⇧ Extend    ⌘I Note Properties    ⌫ Delete    ⇧Space Hear selection")
                } else {
                    Text("⌥← → Select note    ⇧ Extend    ↑ ↓ Transpose    ⌫ Delete    ⇧Space Hear selection")
                }
            } else if editor.panel == .score {
                Text("Select").foregroundStyle(Color.studioAccent)
                Text("N Write    ⌘K Step    ⌘-click to insert one note    ,  . Jump to barline    ⇧Space Hear bar")
            } else {
                Text("Space  Play / Pause      ↩  Stop      ⌘L  Cycle")
                if editor.panel != .mixer { Text("V  Select      N  Write      E  Erase") }
            }
            Spacer(minLength: 8)
            if w.panel.editsParts {
                Button("\(w.score.bars) bars") { w.showSettings = true }
                    .buttonStyle(.plain).foregroundStyle(Color.studioAccent)
                    .help("Score settings  ⌘,")
                Text(w.score.tracks.count == 1 ? "1 part" : "\(w.score.tracks.count) parts")
            }
            if let url = w.fileURL {
                Label("Rev \(w.score.revision)", systemImage: "doc")
                    .help("\(url.path)  •  Last saved revision \(w.score.revision)")
            }
            if w.isDirty { Text("Unsaved").foregroundStyle(Color.studioLoop) }
        }
        .font(.system(size: 11).monospacedDigit())
        .foregroundStyle(.secondary)
        .controlSize(.mini)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 25)
        .background(Color.studioPanel)
    }
}
