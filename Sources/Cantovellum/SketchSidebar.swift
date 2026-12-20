import ScoreCore
import SwiftUI

struct SketchSidebar: View {
    @EnvironmentObject private var w: Workspace
    var inBrief = false

    private var spots: [Spot] {
        guard !inBrief else { return w.orderedSpots }
        guard let sketch = w.selectedSketch else { return [] }
        let targets = Set(sketch.intent?.locations.compactMap(\.spotID) ?? [])
        return w.orderedSpots.filter { $0.motifID == sketch.id || targets.contains($0.id) }
    }

    private func detail(_ spot: Spot) -> String {
        let time = Score.elapsedTime(spot.elapsed(in: w.score))
        guard !inBrief, let sketch = w.selectedSketch else { return time }
        return time + (spot.motifID == sketch.id ? " · Linked" : " · Direction")
    }

    private var passages: [Passage] {
        w.score.passages.filter { $0.motifID != nil && $0.motifID == w.sketchID }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 3) {
                HStack {
                    heading("Sketches")
                    Spacer()
                    Button("New sketch", systemImage: "plus", action: w.newSketch)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .padding(.trailing, 9)
                        .help("New sketch  ⌃⌘N")
                }
                ForEach(w.score.motifs) { item in
                    SketchLink(title: item.sketchTitle, icon: "music.note", detail: item.intent?.scopeTitle,
                               selected: !inBrief && w.sketchID == item.id) {
                        w.openSketch(item.id)
                    }
                    .contextMenu {
                        Button("Open Sketch") { w.openSketch(item.id) }
                        Divider()
                        Button("Delete Sketch…", systemImage: "trash", role: .destructive) {
                            w.requestSketchDeletion(item.id)
                        }
                    }
                }
                if w.score.motifs.isEmpty { hint("No sketches") }
                Divider().padding(.vertical, 9)
                heading(inBrief ? "Spotting" : "Sketch spots")
                ForEach(spots) { spot in
                    SketchLink(title: spot.displayTitle, icon: "diamond", tint: .studioLoop,
                               detail: detail(spot)) {
                        w.openSpot(spot.id)
                    }
                }
                if spots.isEmpty { hint(inBrief ? "No spots" : "No spots for this sketch") }
                if !inBrief, w.selectedSketch != nil {
                    Divider().padding(.vertical, 9)
                    heading("Used in score")
                    ForEach(passages) { passage in
                        SketchLink(title: w.passageLabel(passage), icon: "music.note.list") {
                            w.openPassage(passage)
                        }
                        .contextMenu {
                            Button("Go to passage") { w.openPassage(passage) }
                            Button("Unlink passage", role: .destructive) { w.unlinkPassage(passage) }
                        }
                    }
                    if passages.isEmpty { hint("No score entries") }
                    if let id = w.sketchID, !w.selectedNoteIDs.isEmpty,
                       !passages.contains(where: { $0.trackID == w.selectedTrackID && Set($0.noteIDs) == w.selectedNoteIDs }) {
                        Button("Link score selection", systemImage: "link.badge.plus") {
                            w.linkSelection(motifID: id)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.studioAccent)
                        .padding(8)
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 12)
        }
        .frame(width: 212)
        .background(Color.studioPanel)
    }

    private func heading(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.65)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .accessibilityAddTraits(.isHeader)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 5)
    }
}

private struct SketchLink: View {
    let title: String
    let icon: String
    var tint: Color = .studioAccent
    var detail: String?
    var selected = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 16).foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(selected ? .semibold : .regular).lineLimit(2)
                    if let detail {
                        Text(detail)
                            .font(.system(size: 11.5)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.84)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if icon != "music.note" {
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 9)
            .background(selected ? Color.studioAccent.opacity(0.17) : hovering ? .studioRaised : .clear,
                        in: RoundedRectangle(cornerRadius: 5))
            .overlay(alignment: .leading) {
                if selected { Capsule().fill(tint).frame(width: 2).padding(.vertical, 3) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .onHover { hovering = $0 }
        .help(title)
    }
}
