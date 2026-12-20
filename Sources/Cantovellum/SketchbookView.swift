import ScoreCore
import SwiftUI

struct SketchbookView: View {
    @EnvironmentObject private var w: Workspace

    var body: some View {
        HStack(spacing: 0) {
            SketchSidebar()
            Divider()
            if let sketch = w.selectedSketch, let editor = w.pianoEditor {
                SketchDraft(sketch: sketch, editor: editor)
                    .id(ObjectIdentifier(editor))
            } else {
                ContentUnavailableView {
                    Label("No sketches", systemImage: "music.note.list")
                } description: {
                    Text("Start with a thought or a few notes on piano.")
                } actions: {
                    Button("New Sketch", action: w.newSketch).buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct SketchDraft: View {
    @EnvironmentObject private var w: Workspace
    let sketch: Motif
    @ObservedObject var editor: Workspace
    @FocusState private var naming: Bool

    var body: some View {
        GeometryReader { viewport in
            draft(height: viewport.size.height)
        }
    }

    private func draft(height: CGFloat) -> some View {
        let expansion = min(1, max(0, (height - 440) / 60))
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    TextField("Untitled sketch", text: Binding(get: { sketch.name }, set: {
                        w.setSketchText($0, in: sketch.id, title: true)
                    }))
                    .accessibilityLabel("Sketch name")
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .semibold))
                    .lineLimit(1)
                    .frame(minWidth: 0, idealWidth: 220, maxWidth: .infinity, alignment: .leading)
                    .focused($naming)
                    .onSubmit { naming = false }
                    .onChange(of: naming) { _, focused in if !focused { w.endTextEdit() } }
                    Button("Direction…", systemImage: "slider.horizontal.3", action: w.editSketchDirection)
                        .help("Tell the agent where and how to use this sketch")
                    Button("Duplicate", systemImage: "plus.square.on.square", action: w.duplicateSketch)
                        .accessibilityLabel("Duplicate sketch")
                    Button(w.referenceTitle, systemImage: "doc.on.doc", action: w.copyReference)
                    Button("Delete…", systemImage: "trash", role: .destructive) {
                        w.requestSketchDeletion(sketch.id)
                    }
                    .accessibilityLabel("Delete sketch")
                    .help("Delete sketch")
                }
                .padding(.horizontal, 6)
                VStack(alignment: .leading, spacing: 2) {
                    ProseEditor("Sketch text", text: Binding(get: { sketch.text }, set: {
                        w.setSketchText($0, in: sketch.id)
                    }), placeholder: "Describe the musical idea…")
                    if let intent = sketch.intent {
                        SketchDirectionSummary(intent: intent)
                    }
                }
                .frame(minHeight: 60, idealHeight: 60 + 22 * expansion, maxHeight: 60 + 46 * expansion)
            }
            .padding(.horizontal, 18)
            .padding(.top, 8 + 7 * expansion)
            .padding(.bottom, 6 + 4 * expansion)
            .controlSize(.small)
            Divider()
            SketchControls(sketch: sketch, editor: editor)
            ScoreView(expandedMarkingSections: $w.expandedMarkingSections)
                .environmentObject(editor)
                .frame(maxWidth: .infinity, minHeight: 145, maxHeight: .infinity)
        }
    }
}

private struct SketchControls: View {
    @EnvironmentObject private var w: Workspace
    let sketch: Motif
    @ObservedObject var editor: Workspace
    @State private var inserting = false

    private var auditioning: Bool { editor.isPlaying || editor.isLoading }

    var body: some View {
        let target = w.sketchTarget
        HStack(spacing: 10) {
            Button(auditioning ? "Stop" : "Audition", systemImage: auditioning ? "stop.fill" : "play.fill") {
                w.stopPreview()
                editor.togglePianoAudition(sketch)
            }
            .buttonStyle(.borderedProminent)
            .disabled(sketch.notes.isEmpty && !auditioning)
            .help("Listen on piano")
            if let target {
                let trying = w.isPreviewing && !w.comparingRevision
                Button(trying ? "Stop preview" : "Try at", systemImage: trying ? "stop.fill" : "square.stack.3d.up") {
                    if trying { w.stopPreview() }
                    else { w.trySketch(at: target) }
                }
                .accessibilityLabel(trying ? "Stop preview" : "Try at spot")
                .help("Hear the piano over the score at \(target.displayTitle) without inserting notes.")
                .disabled(sketch.notes.isEmpty)
                Picker("Preview spot", selection: Binding(get: { target.id }, set: {
                    w.stopPreview()
                    w.spotID = $0
                })) {
                    ForEach(w.orderedSpots) { spot in
                        Text("\(Score.elapsedTime(spot.elapsed(in: w.score)))  \(spot.displayTitle)").tag(spot.id)
                    }
                }
                .monospacedDigit()
                .labelsHidden()
                .accessibilityLabel("Preview spot")
                .help(target.displayTitle)
                .frame(minWidth: 108, idealWidth: 190, maxWidth: 240, alignment: .leading)
            }
            Spacer(minLength: 0)
            let bar = w.score.ticksPerBar
            let minimum = max(1, (sketch.lastNoteEnd + bar - 1) / bar)
            let count = editor.score.bars
            Stepper(count == 1 ? "1 bar" : "\(count) bars",
                    value: Binding(get: { count }, set: w.setSketchBars), in: minimum...10_000)
                .fixedSize()
                .accessibilityLabel("Sketch length in bars")
                .help("Add a bar or trim an empty final bar.")
            Button("Insert…", systemImage: "music.note.list") {
                w.stopPreview()
                inserting = true
            }
            .accessibilityLabel("Insert into score")
            .disabled(sketch.notes.isEmpty || w.score.tracks.isEmpty)
            .help(w.score.tracks.isEmpty ? "Add a part to the score first." : "Insert a copy into the score.")
            .popover(isPresented: $inserting) {
                SketchPlacement(sketch: sketch, trackID: w.selectedTrackID, spotID: target?.id)
            }
        }
        .controlSize(.small)
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: 43)
        .background(Color.studioPanel)
    }
}

private struct SketchPlacement: View {
    @EnvironmentObject private var w: Workspace
    @Environment(\.dismiss) private var dismiss
    let sketch: Motif
    @State var trackID: String
    @State var spotID: String?

    var body: some View {
        let tick = w.sketchInsertionTick(spotID: spotID)
        let fits = tick.map { $0 < w.score.lengthTicks && sketch.lastNoteEnd <= w.score.lengthTicks - $0 } ?? false
        VStack(alignment: .leading, spacing: 12) {
            Text("Insert “\(sketch.sketchTitle)”").font(.headline).lineLimit(2)
            Picker("Part", selection: $trackID) {
                ForEach(w.score.tracks) { track in Text(track.name).tag(track.id) }
            }
            .lineLimit(1)
            Picker("At", selection: $spotID) {
                Text("Score playhead").tag(String?.none)
                if tick == nil { Text("Removed spot").tag(spotID).disabled(true) }
                ForEach(w.orderedSpots) { spot in
                    Text("\(Score.elapsedTime(spot.elapsed(in: w.score)))  \(spot.displayTitle)").tag(Optional(spot.id))
                }
            }
            .lineLimit(1)
            if let tick, fits {
                Text("Starts at \(w.score.compositionTime(tick))").monospacedDigit()
                Text("Copies notes from both staves. Later sketch edits leave these notes unchanged.")
                    .foregroundStyle(.secondary)
            } else if tick == nil {
                Text("This spot was removed. Choose a new position.").foregroundStyle(Color.studioLoop)
            } else {
                Text("Extend the score or choose an earlier position to fit the sketch.")
                    .foregroundStyle(Color.studioLoop)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Insert Copy") {
                    if w.insertSketch(on: trackID, spotID: spotID) { dismiss() }
                }
                .disabled(!fits || !w.score.tracks.contains(where: { $0.id == trackID }))
                .keyboardShortcut(.defaultAction)
            }
        }
        .lineLimit(nil)
        .frame(width: 290)
        .padding(16)
    }
}
