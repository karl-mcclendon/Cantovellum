import ScoreCore
import SwiftUI

struct SpottingView: View {
    @EnvironmentObject private var w: Workspace

    var body: some View {
        VStack(spacing: 0) {
            SpottingOverview()
            GeometryReader { area in
                let columns = SpotColumns(width: area.size.width)
                VStack(spacing: 0) {
                    columns.header
                    if w.score.spots.isEmpty {
                        ContentUnavailableView {
                            Label("No spots", systemImage: "diamond")
                        } actions: {
                            Button("Add at Playhead", systemImage: "plus", action: w.addSpotAtPlayhead)
                                .buttonStyle(.borderedProminent)
                        }
                    } else {
                        sheet(columns)
                    }
                }
            }
        }
        .background(Color.studioBase)
    }

    private func sheet(_ columns: SpotColumns) -> some View {
        let spots = w.orderedSpots
        let selected = w.selectedSpot?.id
        let passages = Dictionary(grouping: w.score.passages, by: \.spotID)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(spots.enumerated()), id: \.element.id) { index, spot in
                        SpotRow(spot: spot, number: index + 1, selected: selected == spot.id,
                                links: passages[spot.id] ?? [], columns: columns)
                            .id(spot.id)
                    }
                }
            }
            .onChange(of: w.spotRevealID, initial: true) { _, request in
                guard let selected else { return }
                DispatchQueue.main.async {
                    guard w.spotRevealID == request, w.selectedSpot?.id == selected, w.panel == .spotting else { return }
                    proxy.scrollTo(selected, anchor: .center)
                }
            }
        }
    }
}

private struct SpotColumns {
    let width: CGFloat
    let number: CGFloat = 48
    let time: CGFloat = 154
    var sketch: CGFloat { min(226, max(134, width * 0.16)) }
    var score: CGFloat { min(222, max(144, width * 0.17)) }

    var header: some View {
        HStack(spacing: 0) {
            Text("#").frame(width: number)
            Text("Time").padding(.leading, 8).frame(width: time, alignment: .leading)
            Text("Direction").padding(.leading, 12).frame(maxWidth: .infinity, alignment: .leading)
            Text("Sketch").padding(.leading, 9).frame(width: sketch, alignment: .leading)
            Text("In score").padding(.leading, 10).frame(width: score, alignment: .leading)
        }
        .textCase(.uppercase)
        .font(.system(size: 10.5, weight: .semibold))
        .tracking(0.65)
        .foregroundStyle(.secondary)
        .frame(height: 28)
        .background(Color.studioPanel)
        .overlay(alignment: .bottom) { Color.studioLine.frame(height: 1) }
        .accessibilityAddTraits(.isHeader)
    }
}

private struct SpotRow: View {
    @EnvironmentObject private var w: Workspace
    let spot: Spot
    let number: Int
    let selected: Bool
    let links: [Passage]
    let columns: SpotColumns
    @State private var editingTime = false
    @State private var trying = false
    @State private var directionRequest: UUID?
    @FocusState private var naming: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: select) {
                    Text(String(format: "%02d", number))
                        .font(.system(size: 12, weight: selected ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(selected ? Color.studioAccent : Color.secondary)
                        .frame(width: columns.number, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Select spot \(number), \(spot.displayTitle)")
                .accessibilityAddTraits(selected ? [.isSelected] : [])
                .help("Select spot")
                timing.frame(width: columns.time)
                direction.padding(.leading, 6).padding(.trailing, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                sketch.padding(.horizontal, 9).frame(width: columns.sketch)
                passages.padding(.horizontal, 10).frame(width: columns.score, alignment: .leading)
            }
            .padding(.vertical, 7)
            if selected { actions }
        }
        .font(.system(size: 13))
        .controlSize(.small)
        .background(selected ? Color.studioAccent.opacity(0.13) : .clear)
        .overlay(alignment: .leading) {
            if selected { Color.studioAccent.frame(width: 3) }
        }
        .overlay(alignment: .bottom) { Color.studioLine.frame(height: 1) }
    }

    private func select() {
        w.finishSpotEditing()
        w.selectSpot(spot.id)
    }

    private var timing: some View {
        let elapsed = Score.elapsedTime(spot.elapsed(in: w.score))
        let end = spot.endSeconds ?? spot.endTick.map { w.score.seconds(at: $0) }
        let locked = spot.seconds != nil
        return HStack(spacing: 4) {
            Button { w.openSpot(spot.id) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(elapsed).font(.system(size: 13, weight: .medium, design: .monospaced))
                    if let end {
                        Text("→ \(Score.elapsedTime(end))").foregroundStyle(.secondary)
                    }
                    if spot.exceedsScore(w.score) {
                        Text("Past score end").foregroundStyle(Color.studioLoop)
                    } else {
                        Text(w.score.compositionTime(spot.start(in: w.score))).foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 11.5, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Go to \(spot.displayTitle)")
            .accessibilityValue(elapsed)
            .help("Go to \(elapsed)")
            Button {
                select()
                editingTime = true
            } label: {
                Image(systemName: locked ? "lock.fill" : "music.note")
                    .foregroundStyle(locked ? Color.studioLoop : Color.secondary)
                    .frame(width: 28, height: 30)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Edit spot timing")
            .accessibilityValue(locked ? "Locked to elapsed time" : "Follows score tempo")
            .help(locked ? "Edit timing · Locked to elapsed time" : "Edit timing · Follows score tempo")
            .popover(isPresented: $editingTime) {
                SpotTimingEditor(spot: spot, timing: SpotTiming(spot, in: w.score)).id(spot.id)
            }
        }
        .padding(.horizontal, 8)
        .buttonStyle(.plain)
    }

    private func text(_ field: WritableKeyPath<Spot, String>) -> Binding<String> {
        Binding(get: { spot[keyPath: field] }, set: { w.editSpotText(spot.id, field: field, text: $0) })
    }

    private var direction: some View {
        VStack(alignment: .leading, spacing: 1) {
            TextField("Spot name", text: text(\.name))
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .frame(minWidth: 0, idealWidth: 220, maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .accessibilityLabel("Spot name")
                .accessibilityIdentifier("spot-name-\(spot.id)")
                .focused($naming)
                .onChange(of: naming) { _, focused in if focused { w.selectSpot(spot.id) } }
                .onSubmit { directionRequest = UUID() }
                .onExitCommand { naming = false }
            Text(verbatim: spot.text)
                .lineLimit(2...5)
                .lineSpacing(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 37)
                .hidden()
                .overlay {
                    ProseEditor("Spot text", text: text(\.text), placeholder: "What should the music do?",
                                fontSize: 13, compact: true, identifier: "spot-text-\(spot.id)",
                                focusRequest: w.pendingSpotFocus == spot.id ? w.spotRevealID : directionRequest) {
                        if w.pendingSpotFocus == spot.id { w.pendingSpotFocus = nil }
                        directionRequest = nil
                        w.selectSpot(spot.id)
                    }
                }
        }
    }

    private var sketch: some View {
        Picker("Linked sketch", selection: Binding(get: { spot.motifID }, set: { id in
            select()
            w.editSpot(spot.id, "Change Linked Sketch") { $0.motifID = id }
        })) {
            Text("None").tag(String?.none)
            ForEach(w.score.motifs) { item in Text(item.sketchTitle).tag(Optional(item.id)) }
        }
        .labelsHidden()
        .lineLimit(1)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel("Linked sketch")
        .accessibilityIdentifier("spot-sketch-\(spot.id)")
        .disabled(w.score.motifs.isEmpty)
    }

    private var canLink: Bool {
        !w.selectedNoteIDs.isEmpty && !links.contains {
            $0.trackID == w.selectedTrackID && Set($0.noteIDs) == w.selectedNoteIDs
        }
    }

    private var linkButton: some View {
        Button("Link Selection") {
            select()
            w.linkSelection(motifID: spot.motifID, spotID: spot.id)
        }
        .help("Link the selected score notes to this spot and its sketch")
    }

    @ViewBuilder
    private var passages: some View {
        if let first = links.first {
            let label = w.passageLabel(first)
            HStack(spacing: 5) {
                Button {
                    select()
                    w.openPassage(first)
                } label: {
                    HStack(spacing: 4) {
                        Text(label).lineLimit(1)
                        Image(systemName: "arrow.up.right").font(.caption)
                    }
                }
                .foregroundStyle(Color.studioAccent)
                .buttonStyle(.plain)
                .help("Go to \(label)")
                Menu {
                    ForEach(links.dropFirst()) { passage in
                        Button(w.passageLabel(passage)) { select(); w.openPassage(passage) }
                    }
                    if canLink { linkButton }
                    Divider()
                    ForEach(links) { passage in
                        Button("Unlink \(w.passageLabel(passage))") { select(); w.unlinkPassage(passage) }
                    }
                } label: {
                    if links.count > 1 { Text("+\(links.count - 1)") }
                    else { Image(systemName: "ellipsis.circle") }
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Passage actions")
                .help("Open or unlink score passages")
            }
        } else if canLink {
            linkButton
        } else {
            Text("—").foregroundStyle(.secondary)
                .accessibilityLabel("No linked passages")
                .help("Select notes in the score to link them here.")
        }
    }

    private var actions: some View {
        let range = spot.previewRange(in: w.score)
        let preview = w.isPreviewing && !w.comparingRevision
        let listening = preview && !trying
        let trial = preview && trying
        return HStack(spacing: 8) {
            Button(listening ? "Stop Preview" : "Listen in Score", systemImage: listening ? "stop.fill" : "play.fill") {
                select()
                if listening { w.stopPreview() }
                else if let range {
                    trying = false
                    w.listen(to: w.score, from: range.lowerBound, to: range.upperBound)
                }
            }
            .disabled(range == nil && !listening)
            if let id = spot.motifID, let item = w.score.motifs.first(where: { $0.id == id }) {
                Button(trial ? "Stop Preview" : "Try Sketch", systemImage: trial ? "stop.fill" : "pianokeys") {
                    select()
                    w.stopPreview()
                    if !trial {
                        trying = true
                        w.trySketch(at: spot)
                    }
                }
                .disabled((item.notes.isEmpty || range == nil) && !trial)
                .accessibilityLabel(trial ? "Stop preview" : "Try sketch at spot")
                .help(trial ? "Stop piano preview" : "Hear \(item.sketchTitle) on piano over the score without inserting notes.")
                Button("Open Sketch", systemImage: "book") { select(); w.openSketch(id) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open sketch")
            }
            Spacer(minLength: 4)
            Button("Move to Playhead", systemImage: "arrow.right.to.line") {
                select()
                w.moveSpot(spot.id, to: w.spotPosition.tick)
            }
            Button(w.referenceTitle, systemImage: "doc.on.doc", action: w.copyReference)
            Button("Delete Spot", systemImage: "trash", role: .destructive) { select(); w.requestSpotDeletion(spot.id) }
                .labelStyle(.iconOnly)
                .help("Delete spot")
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .padding(.leading, columns.number + 8)
        .padding(.trailing, 14)
        .padding(.bottom, 10)
    }
}
