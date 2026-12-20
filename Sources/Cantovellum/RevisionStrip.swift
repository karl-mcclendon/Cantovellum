import ScoreCore
import SwiftUI

extension Workspace {
    func revealRevision(_ range: Range<Int>) {
        stopPreview()
        if !panel.hasScoreTimeline { panel = .score }
        chooseTool(.pointer)
        if let target = visibleReview?.target(in: range, original: isDirty) {
            selectTrack(target.part)
            selectedNoteIDs = target.notes
        } else {
            selectedNoteIDs = []
        }
        let tick = min(score.lengthTicks, range.lowerBound)
        entryTick = tick
        seek(to: tick)
    }
}

enum RevisionExcerpt: Hashable {
    case passage(Range<Int>)
    case piano(String)
    case mix

    func audio(in score: Score, at position: Int) -> (score: Score, ticks: Range<Int>)? {
        switch self {
        case .piano(let id):
            guard let sketch = score.motifs.first(where: { $0.id == id }), !sketch.notes.isEmpty else { return nil }
            let piano = sketch.pianoScore(in: score)
            return (piano, 0..<sketch.durationTicks)
        case .passage(let ticks):
            let start = max(0, ticks.lowerBound - score.ticksPerBar)
            let end = min(score.lengthTicks, ticks.upperBound + score.ticksPerBar)
            return start < end ? (score, start..<end) : nil
        case .mix:
            let start = position < score.lengthTicks ? position : 0
            return (score, start..<min(start + 4 * score.ticksPerBar, score.lengthTicks))
        }
    }
}

extension RevisionReview {
    func target(in range: Range<Int>, original: Bool) -> (part: String, notes: Set<String>)? {
        let source = original ? previous : current
        let other = original ? current : previous
        let parts = Dictionary(uniqueKeysWithValues: other.tracks.map { ($0.id, $0) })
        var fallback: String?
        for track in source.tracks {
            let prior = parts[track.id]
            guard prior != track else { continue }
            let notes = Dictionary(uniqueKeysWithValues: (prior?.notes ?? [])
                .filter { range.contains($0.start) }.map { ($0.id, $0) })
            let local = track.notes.filter { range.contains($0.start) }
            let changed = local.filter { $0 != notes[$0.id] }
            if !changed.isEmpty { return (track.id, Set(changed.map(\.id))) }
            if fallback == nil {
                let controls = track.controls.filter { range.contains($0.tick) }
                let oldControls = (prior?.controls ?? []).filter { range.contains($0.tick) }
                if notes.count > local.count || controls != oldControls { fallback = track.id }
            }
        }
        return fallback.map { ($0, []) }
    }

    func barRanges(in score: Score) -> [Range<Int>] {
        changedRanges.compactMap { ticks in
            let start = ticks.lowerBound / score.ticksPerBar
            let end = min(score.bars, (ticks.upperBound - 1) / score.ticksPerBar + 1)
            return start < end ? start..<end : nil
        }
    }

    var initialExcerpt: RevisionExcerpt? {
        if let ticks = changedRanges.first { return .passage(ticks) }
        if performanceChanged { return .mix }
        if let id = changedSketchIDs.first(where: hasPianoChange) { return .piano(id) }
        return nil
    }

    func hasPianoChange(_ id: String) -> Bool {
        let before = previous.motifs.first { $0.id == id }
        let after = current.motifs.first { $0.id == id }
        return (before?.notes ?? []) != (after?.notes ?? [])
    }
}

struct RevisionStrip: View {
    let review: RevisionReview
    @EnvironmentObject private var w: Workspace
    @State private var original = false
    @State private var showingChanges = false
    @State private var selection: RevisionExcerpt?

    private var excerpt: RevisionExcerpt? { selection ?? review.initialExcerpt }
    private var reverted: Bool { w.isDirty }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                showingChanges = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                    Text(reverted ? "Revision \(review.current.revision) undone" : "Revision \(review.current.revision)")
                        .fontWeight(.semibold)
                    Image(systemName: "chevron.down").font(.caption)
                }
                .foregroundStyle(Color.studioAccent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show changes to revision \(review.current.revision)")
            .help("Show changed bars, sketches, spots and brief")
            .popover(isPresented: $showingChanges, arrowEdge: .top) { details }
            Text(reverted ? "Save to keep the restored version." : summary)
                .lineLimit(1)
                .help(review.summary)
            Spacer(minLength: 4)
            if let excerpt, !reverted {
                Button(w.comparingRevision ? "Stop" : "Listen to Changes",
                       systemImage: w.comparingRevision ? "stop.fill" : "headphones") {
                    if w.comparingRevision { w.stopPreview() }
                    else { listen(excerpt, original: original) }
                }
                .disabled(!canPlay(excerpt, original: original))
                .fixedSize()
                Picker("Compare", selection: $original) {
                    Text("A · Original").tag(true).disabled(!canPlay(excerpt, original: true))
                    Text("B · Current").tag(false).disabled(!canPlay(excerpt, original: false))
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .onChange(of: original) { _, value in
                    if w.comparingRevision { listen(excerpt, original: value) }
                }
            }
            Button(reverted ? "Redo" : "Undo", systemImage: reverted ? "arrow.uturn.forward" : "arrow.uturn.backward") {
                if reverted { w.redo() } else { w.undo() }
            }
            .help(reverted ? "Redo external revision  ⇧⌘Z" : "Undo external revision  ⌘Z")
            Button("Dismiss review", systemImage: "xmark") {
                if w.comparingRevision { w.stopPreview() }
                w.revisionReview = nil
            }
            .buttonStyle(.plain)
            .labelStyle(.iconOnly)
            .help("Dismiss comparison without changing the score")
        }
        .controlSize(.small)
        .font(.system(size: 12))
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(Color.studioRaised.opacity(0.5))
        .onAppear { select(excerpt) }
    }

    private var summary: String {
        switch excerpt {
        case .passage(let ticks):
            return "\(barTitle(ticks)) · \(review.summary)"
        case .piano(let id):
            let sketch = review.current.motifs.first { $0.id == id } ?? review.previous.motifs.first { $0.id == id }
            return "Piano · \(sketch?.sketchTitle ?? "Sketch")"
        default: return review.summary
        }
    }

    private func barTitle(_ ticks: Range<Int>) -> String {
        let bar = review.current.ticksPerBar
        let first = ticks.lowerBound / bar + 1
        let last = (ticks.upperBound - 1) / bar + 1
        return first == last ? "Bar \(first)" : "Bars \(first)–\(last)"
    }

    private func canPlay(_ excerpt: RevisionExcerpt, original: Bool) -> Bool {
        let score = original ? review.previous : review.current
        switch excerpt {
        case .piano(let id): return score.motifs.contains { $0.id == id && !$0.notes.isEmpty }
        case .passage(let ticks): return ticks.lowerBound - score.ticksPerBar < score.lengthTicks
        case .mix: return true
        }
    }

    private func select(_ next: RevisionExcerpt?) {
        if w.comparingRevision { w.stopPreview() }
        selection = next
        original = next.map { !canPlay($0, original: false) } ?? false
    }

    private func listen(_ excerpt: RevisionExcerpt, original: Bool) {
        let source = original ? review.previous : review.current
        guard let clip = excerpt.audio(in: source, at: w.returnPosition) else { return }
        w.listen(to: clip.score, from: clip.ticks.lowerBound, to: clip.ticks.upperBound, revision: true)
    }

    private var details: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(review.summary).font(.headline)
                ForEach(review.changedRanges, id: \.self) { ticks in
                    Button(barTitle(ticks), systemImage: "music.note.list") {
                        showingChanges = false
                        select(.passage(ticks))
                        w.revealRevision(ticks)
                    }
                }
                if review.performanceChanged {
                    Button("Compare at playhead", systemImage: "waveform") {
                        showingChanges = false
                        select(.mix)
                    }
                }
                ForEach(review.changedSketchIDs, id: \.self) { id in
                    let before = review.previous.motifs.first { $0.id == id }
                    let after = review.current.motifs.first { $0.id == id }
                    change((after ?? before)?.sketchTitle ?? "Sketch", icon: "music.note",
                           before: before.map { sketchDescription($0, in: review.previous) },
                           after: after.map { sketchDescription($0, in: review.current) }) {
                        if review.hasPianoChange(id) { select(.piano(id)) }
                        w.openSketch(id)
                    }
                    if !reverted, after == nil, before?.notes.isEmpty == false {
                        Button("Listen to Original", systemImage: "headphones") {
                            showingChanges = false
                            select(.piano(id))
                            listen(.piano(id), original: true)
                        }
                    }
                }
                ForEach(review.changedSpotIDs, id: \.self) { id in
                    let before = review.previous.spots.first { $0.id == id }
                    let after = review.current.spots.first { $0.id == id }
                    change((after ?? before)?.displayTitle ?? "Spot", icon: "diamond",
                           before: before.map { spotDescription($0, in: review.previous) },
                           after: after.map { spotDescription($0, in: review.current) }) { w.openSpot(id) }
                }
                if review.briefChanged {
                    change("Brief", icon: "text.alignleft", before: review.previous.brief,
                           after: review.current.brief) { w.panel = .brief }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .textSelection(.enabled)
        }
        .frame(width: 395, height: 265)
    }

    private func sketchDescription(_ sketch: Motif, in score: Score) -> String {
        ([sketch.text] + score.sketchGuidance(for: sketch)).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func spotDescription(_ spot: Spot, in score: Score) -> String {
        let start = Score.elapsedTime(spot.elapsed(in: score))
        let end = spot.endSeconds ?? spot.endTick.map { score.seconds(at: $0) }
        let duration = end.map { "–" + Score.elapsedTime($0) } ?? ""
        let link = score.motifs.first { $0.id == spot.motifID }.map { " · " + $0.sketchTitle } ?? ""
        return "\(start)\(duration)\(link)  \(spot.text)"
    }

    private func change(_ title: String, icon: String, before: String?, after: String?,
                        action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Divider()
            if (reverted ? before : after) == nil {
                Label(title, systemImage: icon)
            } else {
                Button(title, systemImage: icon) {
                    showingChanges = false
                    action()
                }
            }
            if before != after {
                Text("A   " + (before ?? "Added in current revision")).foregroundStyle(.secondary)
                Text("B   " + (after ?? "Removed"))
            }
        }
    }
}
