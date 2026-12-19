import ScoreCore
import SwiftUI

struct AgentActivityStrip: View {
    let activity: AgentActivity
    let dismiss: () -> Void
    @State private var expanded = false

    private var title: String {
        switch activity.phase {
        case .working: return "Agent"
        case .checking: return "Checking edits"
        case .draft: return "Agent draft"
        case .saving: return "Saving edits"
        case .rendering, .renderProgress: return "Rendering"
        case .rendered: return "Render complete"
        case .failed: return "Agent operation failed"
        case .clear: return ""
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Label(title, systemImage: activity.phase == .failed ? "exclamationmark.triangle" : "waveform")
                .fontWeight(.semibold)
                .foregroundStyle(activity.phase == .failed ? Color.studioLoop : Color.studioAccent)
                .fixedSize()
            if !activity.message.isEmpty {
                Text(activity.message).lineLimit(1).help(activity.message).monospacedDigit()
            }
            if let draft = activity.draft {
                Text(draft.caption).lineLimit(1).help(draft.caption)
                Spacer(minLength: 0)
                if !draft.lanes.isEmpty {
                    Button { expanded.toggle() } label: {
                        HStack(spacing: 8) {
                            DraftPlot(draft: draft)
                                .frame(width: 158, height: 28)
                                .background(Color.studioBase, in: RoundedRectangle(cornerRadius: 4))
                            Image(systemName: "chevron.up")
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Inspect proposed notes and controller changes")
                    .accessibilityLabel("Inspect agent draft")
                    .accessibilityValue(draft.caption)
                    .popover(isPresented: $expanded, arrowEdge: .top) {
                        DraftDetails(draft: draft)
                    }
                }
                if activity.warnings > 0 {
                    Label("\(activity.warnings) \(activity.warnings == 1 ? "warning" : "warnings")",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.studioLoop)
                        .fixedSize()
                }
                Text("Preview only").foregroundStyle(.secondary).fixedSize()
            } else {
                Spacer(minLength: 0)
            }
            Button("Dismiss agent activity", systemImage: "xmark", action: dismiss)
                .buttonStyle(.plain)
                .labelStyle(.iconOnly)
                .frame(width: 22, height: 22)
                .help("Hide agent activity")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(Color.studioRaised.opacity(0.6))
        .onChange(of: activity.token) { _, _ in expanded = false }
    }
}

private extension AgentDraft {
    var barRange: Range<Int> {
        start / ticksPerBar ..< max(start / ticksPerBar + 1, (end + ticksPerBar - 1) / ticksPerBar)
    }

    var caption: String {
        guard end > start else { return summary }
        let first = barRange.lowerBound + 1
        let last = barRange.upperBound
        let range = first == last ? "Bar \(first)" : "Bars \(first)–\(last)"
        return "\(range) · \(summary)"
    }
}

struct DraftDetails: View {
    let draft: AgentDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(draft.caption).font(.headline).lineLimit(2)
            HStack(spacing: 15) {
                if draft.added > 0 { Text("\(draft.added) added") }
                if draft.updated > 0 { Text("\(draft.updated) changed") }
                if draft.removed > 0 { Text("\(draft.removed) removed") }
                Spacer()
                Label("Previous", systemImage: "minus").foregroundStyle(Color.studioCursor)
                Label("Draft", systemImage: "minus").foregroundStyle(Color.studioAccent)
            }
            .font(.caption)
            Canvas { context, size in
                let bars = draft.barRange
                let width = max(1, size.width - 8) / CGFloat(bars.count)
                let interval = max(1, Int(ceil(32 / width)))
                for index in stride(from: 0, to: bars.count, by: interval) {
                    let label = Text("\(bars.lowerBound + index + 1)").font(.caption.monospacedDigit()).foregroundColor(.secondary)
                    let x = min(4 + width * CGFloat(index), size.width - 25)
                    context.draw(label, at: CGPoint(x: x, y: size.height / 2), anchor: .leading)
                }
            }
            .frame(height: 12)
            .padding(.leading, 132)
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(draft.lanes.indices, id: \.self) { index in
                        let lane = draft.lanes[index]
                        HStack(spacing: 8) {
                            Text(lane.name).lineLimit(2).frame(width: 124, alignment: .leading)
                            DraftPlot(draft: draft, laneIndex: index)
                                .frame(height: 50)
                                .background(Color.studioBase, in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }
            }
            .frame(height: min(324, CGFloat(draft.lanes.count) * 54))
            Text(draft.laneCount > draft.lanes.count
                 ? "Showing \(draft.lanes.count) of \(draft.laneCount) lanes. The score is unchanged."
                 : "The score is unchanged. Dense passages show a sample of the changes.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 565)
    }
}

private struct DraftPlot: View {
    let draft: AgentDraft
    var laneIndex: Int?

    var body: some View {
        Canvas { context, size in
            let width = max(1, size.width - 8)
            let height = max(1, size.height - 7)
            let bars = draft.barRange
            let start = bars.lowerBound * draft.ticksPerBar
            let span = CGFloat(bars.count * draft.ticksPerBar)
            func x(_ tick: Int) -> CGFloat { 4 + width * CGFloat(tick - start) / span }
            let interval = max(1, Int(ceil(CGFloat(bars.count) * (laneIndex == nil ? 8 : 32) / width)))
            for bar in stride(from: bars.lowerBound + interval, to: bars.upperBound, by: interval) {
                context.fill(Path(CGRect(x: x(bar * draft.ticksPerBar), y: 0, width: 1, height: size.height)),
                             with: .color(.studioLine))
            }
            for index in draft.lanes.indices where laneIndex == index || laneIndex == nil {
                let lane = draft.lanes[index]
                let pitch = lane.marks.map(\.pitch)
                let low = pitch.min() ?? 0
                let high = pitch.max() ?? 127
                let range = CGFloat(max(8, high - low))
                let center = CGFloat(high + low) / 2
                let ink = laneIndex == nil ? Color.trackColor(index) : Color.studioAccent
                var previous: CGPoint?
                for mark in lane.marks {
                    let y = size.height / 2 - (CGFloat(mark.pitch) - center) * height / range
                    let point = CGPoint(x: x(mark.start), y: y)
                    let color: Color = mark.removed ? .studioCursor : ink
                    if lane.controller, let previous, !mark.removed {
                        var segment = Path()
                        segment.move(to: previous)
                        segment.addLine(to: point)
                        context.stroke(segment, with: .color(color), lineWidth: 1)
                    }
                    let length = max(2, x(mark.end) - point.x - 1)
                    let rect = CGRect(x: point.x, y: point.y - 1, width: length, height: laneIndex == nil ? 2 : 3)
                    context.fill(Path(rect), with: .color(color))
                    previous = mark.removed ? nil : point
                }
            }
        }
        .accessibilityHidden(true)
    }
}
