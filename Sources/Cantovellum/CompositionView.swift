import SwiftUI
import ScoreCore

struct CompositionView: View {
    private enum Section: String, CaseIterable {
        case controllers = "Controllers", markers = "Markers"
    }

    @EnvironmentObject private var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var section = Section.controllers
    @State private var partID: String?
    @State private var seeking = false
    @State private var tick = ""

    private var destination: Binding<String> {
        Binding {
            if let partID, workspace.score.tracks.contains(where: { $0.id == partID }) { return partID }
            return workspace.selectedTrackID
        } set: { partID = $0 }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Expression & Markers", systemImage: "slider.horizontal.3").font(.headline)
                Spacer()
                Button("Done") {
                    if workspace.loadingProgress != nil { workspace.cancelLoading() }
                    else { dismiss() }
                }
                .keyboardShortcut(.cancelAction)
            }
            .overlay {
                Picker("Section", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 240)
            }
            .padding(.horizontal, 16).frame(height: 54)
            .background(Color.studioRaised.gradient)
            Divider()
            Group {
                switch section {
                case .controllers: ControllerEditor(partID: destination)
                case .markers: RehearsalMarkers()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            transport
        }
        .frame(width: 790, height: 504)
        .background(Color.studioBase).tint(Color.studioAccent)
        .playbackLoading(workspace.loadingProgress, cancel: workspace.cancelLoading)
        .interactiveDismissDisabled(workspace.loadingProgress != nil)
        .preferredColorScheme(.dark)
    }

    private var transport: some View {
        HStack(spacing: 10) {
            Button("Undo", systemImage: "arrow.uturn.backward", action: workspace.undo)
                .disabled(workspace.undoName == nil).help(workspace.undoName ?? "Undo")
            Button("Redo", systemImage: "arrow.uturn.forward", action: workspace.redo)
                .disabled(workspace.redoName == nil).help(workspace.redoName ?? "Redo")
            Spacer()
            Button {
                workspace.togglePlayback()
            } label: {
                Label(workspace.isPlaying || workspace.isLoading ? "Pause" : "Play",
                      systemImage: workspace.isPlaying || workspace.isLoading ? "pause.fill" : "play.fill")
            }
            .labelStyle(.iconOnly)
            Text("Playhead").foregroundStyle(.secondary)
            Button {
                tick = String(workspace.playhead)
                seeking = true
            } label: {
                Text(workspace.score.compositionTime(workspace.playhead))
                    .monospacedDigit().foregroundStyle(Color.studioAccent)
            }
            .help("Bar · beat · tick. Click to enter an absolute tick.")
            .popover(isPresented: $seeking) {
                HStack {
                    Text("Tick")
                    TextField("Tick", text: $tick).frame(width: 90).onSubmit(seek)
                    Button("Go", action: seek).disabled(seekTick == nil)
                }.padding()
            }
            Slider(value: Binding(get: { Double(workspace.playhead) },
                                  set: { workspace.seek(to: Int($0.rounded())) }),
                   in: 0...Double(workspace.score.lengthTicks))
                .frame(width: 230).accessibilityLabel("Playhead")
        }
        .padding(.horizontal, 16).frame(height: 46)
        .background(Color.studioPanel)
    }

    private var seekTick: Int? {
        guard let value = Int(tick), (0...workspace.score.lengthTicks).contains(value) else { return nil }
        return value
    }

    private func seek() {
        guard let seekTick else { return }
        workspace.seek(to: seekTick)
        seeking = false
    }
}

extension Score {
    func compositionTime(_ tick: Int) -> String {
        let beat = Score.ppq * 4 / denominator
        if tick == lengthTicks { return "End" }
        return String(format: "%03d · %02d · %03d", tick / ticksPerBar + 1, tick % ticksPerBar / beat + 1, tick % beat)
    }
}

struct CompositionPartPicker: View {
    @EnvironmentObject private var workspace: Workspace
    @Binding var partID: String

    var body: some View {
        HStack(spacing: 6) {
            if let index = workspace.score.tracks.firstIndex(where: { $0.id == partID }) {
                Circle().fill(Color.trackColor(index)).frame(width: 8, height: 8)
            }
            Picker("Part", selection: $partID) {
                if workspace.score.tracks.isEmpty { Text("No parts").tag("") }
                ForEach(Array(workspace.score.tracks.enumerated()), id: \.element.id) { index, track in
                    Text("\(index + 1)   \(track.name)").lineLimit(1).tag(track.id)
                }
            }
            .labelsHidden()
            .disabled(workspace.score.tracks.isEmpty)
        }
    }
}

private struct RehearsalMarkers: View {
    @EnvironmentObject private var workspace: Workspace
    @State private var name = ""
    @State private var editing: Int?
    @State private var source = Marker()
    @State private var draft = ""
    @State private var tick = ""

    private var markers: [Marker] { workspace.score.markers }
    private var newName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var editedName: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Label("Rehearsal markers", systemImage: "flag.fill").font(.headline)
                Spacer()
                TextField("Marker name", text: $name).frame(width: 235).onSubmit(add)
                Button("Add at Playhead", systemImage: "plus", action: add)
                    .buttonStyle(.borderedProminent).disabled(newName.isEmpty)
            }
            Divider()
            if markers.isEmpty {
                ContentUnavailableView("No markers", systemImage: "flag",
                                       description: Text("Set the playhead and enter a marker name above."))
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(markers.enumerated()).sorted { $0.element.tick < $1.element.tick }, id: \.offset) { index, marker in
                            markerRow(marker, index)
                        }
                    }
                }
            }
        }
        .padding(16)
        .onChange(of: markers) { editing = nil }
    }

    private func markerRow(_ marker: Marker, _ index: Int) -> some View {
        HStack(spacing: 12) {
            Button {
                workspace.seek(to: marker.tick)
            } label: {
                Label(workspace.score.compositionTime(marker.tick), systemImage: "flag.fill")
                    .foregroundStyle(marker.tick == workspace.playhead ? Color.studioLoop : Color.studioAccent)
                    .font(.system(.body, design: .monospaced))
                    .frame(width: 164, alignment: .leading)
            }
            .buttonStyle(.plain).help("Go to \(marker.name)")
            if editing == index, marker == source {
                TextField("Name", text: $draft).onSubmit { save(index) }
                Text("Tick").foregroundStyle(.secondary)
                TextField("Tick", text: $tick).frame(width: 96).onSubmit { save(index) }
                Button("Cancel") { editing = nil }
                Button("Save") { save(index) }
                    .disabled(editedName.isEmpty || editedTick == nil)
            } else {
                Text(marker.name).lineLimit(1)
                Spacer()
                Text("Tick \(marker.tick)").monospacedDigit().foregroundStyle(.secondary)
                Button("Edit") {
                    source = marker
                    draft = marker.name
                    tick = String(marker.tick)
                    editing = index
                }
                Button("Delete", systemImage: "trash", role: .destructive) {
                    guard markers.indices.contains(index), markers[index] == marker else { return }
                    workspace.edit("Delete Marker") { $0.markers.remove(at: index) }
                }.labelStyle(.iconOnly)
            }
        }
        .padding(.horizontal, 12).frame(height: 42)
        .background(Color.studioPanel, in: RoundedRectangle(cornerRadius: 6))
    }

    private var editedTick: Int? {
        guard let value = Int(tick), (0...workspace.score.lengthTicks).contains(value) else { return nil }
        return value
    }

    private func add() {
        guard !newName.isEmpty else { return }
        workspace.edit("Add Marker") {
            $0.markers.append(Marker(tick: workspace.playhead, name: newName))
        }
        name = ""
    }

    private func save(_ index: Int) {
        guard let editedTick, !editedName.isEmpty, markers.indices.contains(index), markers[index] == source else { return }
        workspace.edit("Edit Marker") { $0.markers[index] = Marker(tick: editedTick, name: editedName) }
        editing = nil
    }
}

