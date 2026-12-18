import SwiftUI
import ScoreCore

struct Timeline: View {
    @EnvironmentObject private var w: Workspace
    @State private var cycle: Range<Int>?
    private var headerWidth: CGFloat { w.panel == .score ? StaffGeometry.partHeaderWidth : 188 }

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - headerWidth)
            let scale = width / CGFloat(w.score.lengthTicks)
            let rows = CGFloat(min(7, max(1, w.score.tracks.count)))
            let rowHeight = min(24, max(21, (geo.size.height - 22) / rows))
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    HStack {
                        Text("PARTS").tracking(1).font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(action: w.addTrack) {
                            Image(systemName: "plus").frame(width: 20, height: 20).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Add part  ⌥⌘N")
                        .accessibilityLabel("Add part")
                        Button { w.requestTrackRemoval(w.selectedTrackID) } label: {
                            Image(systemName: "minus").frame(width: 20, height: 20).contentShape(Rectangle())
                        }
                        .disabled(w.selectedTrack == nil)
                        .buttonStyle(.plain)
                        .help("Remove selected part…")
                        .accessibilityLabel("Remove selected part")
                    }
                    .padding(.horizontal, 9)
                    .frame(width: headerWidth)
                    Ruler(score: w.score, cycle: cycle)
                        .frame(width: width)
                        .contentShape(Rectangle())
                        .gesture(rulerGesture(scale: scale))
                        .help("Click to seek or drag to set a cycle range")
                        .accessibilityLabel("Arrangement ruler")
                }
                .frame(height: 22)
                .background(Color.studioBase)
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(w.score.tracks.enumerated()), id: \.element.id) { index, track in
                                let selected = track.id == w.selectedTrackID
                                let color = Color.trackColor(index)
                                HStack(spacing: 0) {
                                    PartHeader(track: track, color: color, selected: selected)
                                        .frame(width: headerWidth)
                                    OverviewRegion(track: track, color: color, bars: w.score.bars, scale: scale,
                                                   selected: selected, silent: track.mute || (!track.solo && w.score.tracks.contains(where: \.solo)))
                                        .equatable()
                                        .frame(width: width)
                                        .contentShape(Rectangle())
                                        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                                            w.selectTrack(track.id)
                                            w.seek(to: Int(drag.location.x / scale))
                                        })
                                        .help("Select \(track.name) and scrub")
                                }
                                .frame(height: rowHeight)
                                .overlay(alignment: .bottom) { Color.black.opacity(0.45).frame(height: 1) }
                                .id(track.id)
                            }
                        }
                    }
                    .onChange(of: w.selectedTrackID) { _, track in proxy.scrollTo(track) }
                }
            }
            .overlay(alignment: .topLeading) {
                Playhead(height: geo.size.height)
                    .offset(x: headerWidth + min(width - 1, CGFloat(w.playhead) * scale))
                    .allowsHitTesting(false)
            }
            .clipped()
        }
        .background(Color.studioPanel)
    }

    private func rulerGesture(scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                let start = w.snapped(Int(drag.startLocation.x / scale))
                let end = w.snapped(Int(drag.location.x / scale))
                cycle = abs(drag.translation.width) > 3 && start != end ? min(start, end)..<max(start, end) : nil
            }
            .onEnded { drag in
                if let cycle {
                    w.edit("Set Cycle") {
                        $0.loopStart = cycle.lowerBound
                        $0.loopEnd = cycle.upperBound
                        $0.loopEnabled = true
                    }
                    w.seek(to: cycle.lowerBound)
                } else {
                    w.seek(to: Int(drag.location.x / scale))
                }
                cycle = nil
            }
    }
}

private struct PartHeader: View {
    @EnvironmentObject private var w: Workspace
    let track: Track
    let color: Color
    let selected: Bool
    private var score: Bool { w.panel == .score }

    var body: some View {
        HStack(spacing: score ? 0 : 4) {
            color.frame(width: score ? 3 : 4)
            Button { w.selectTrack(track.id) } label: {
                Text(track.name)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                    .padding(.leading, score ? 8 : 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .help("Select \(track.name)")
            switchButton("M", track.mute, .studioAccent, "Mute") {
                w.editTrack(track.id, "Mute Part") { $0.mute.toggle() }
            }
            switchButton("S", track.solo, .studioLoop, "Solo") {
                w.editTrack(track.id, "Solo Part") { $0.solo.toggle() }
            }
        }
        .buttonStyle(.plain)
        .padding(.trailing, 7)
        .background(selected ? Color.studioRaised : Color.studioPanel)
        .contextMenu {
            Button("Select \(track.name)") { w.selectTrack(track.id) }
            Button("Part Settings…") { w.showPartSettings(track.id) }
            Button("Bounce Part…") { w.export(.audio, part: track) }.disabled(w.renderJob != nil)
            Divider()
            Button("Remove Part…", role: .destructive) { w.requestTrackRemoval(track.id) }
        }
    }

    private func switchButton(_ letter: String, _ active: Bool, _ color: Color, _ title: String,
                              _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(letter)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(active ? Color.studioBase : .white.opacity(0.68))
                .frame(width: 18, height: 16)
                .background(active ? color : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 3))
                .frame(width: score ? 23 : 18, height: score ? 21 : 16)
                .contentShape(Rectangle())
        }
        .help("\(title) \(track.name)")
        .accessibilityLabel("\(title) \(track.name)")
        .accessibilityValue(active ? "On" : "Off")
    }
}

private struct OverviewRegion: View, Equatable {
    let track: Track
    let color: Color
    let bars: Int
    let scale: CGFloat
    let selected: Bool
    let silent: Bool

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(bars)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(selected ? color.opacity(0.1) : .studioBase))
            for bar in stride(from: 0, to: bars, by: max(1, Int(8 / step))) {
                let rect = CGRect(x: CGFloat(bar) * step, y: 0, width: 1, height: size.height)
                context.fill(Path(rect), with: .color(.studioLine))
            }
            guard let start = track.notes.map(\.start).min(), let end = track.notes.map({ $0.start + $0.duration }).max() else { return }
            let low = track.notes.map(\.pitch).min() ?? 60
            let high = track.notes.map(\.pitch).max() ?? 60
            let px = min(1.8, 12 / CGFloat(max(1, high - low)))
            let rect = CGRect(x: CGFloat(start) * scale + 1, y: 2, width: max(2, CGFloat(end - start) * scale - 2), height: max(1, size.height - 5))
            let outline = Path(roundedRect: rect, cornerRadius: 3)
            context.opacity = silent ? 0.35 : 1
            context.fill(outline, with: .color(color.opacity(selected ? 0.45 : 0.24)))
            context.stroke(outline, with: .color(color.opacity(selected ? 0.8 : 0.35)), lineWidth: 0.7)
            var notes = Path()
            for note in track.notes {
                let x = CGFloat(note.start) * scale
                let y = rect.midY - 1 - (CGFloat(note.pitch) - CGFloat(high + low) / 2) * px
                notes.addRect(CGRect(x: x + 1, y: y, width: max(1, CGFloat(note.duration) * scale - 1.5), height: 1.7))
            }
            context.fill(notes, with: .color(color))
        }
    }
}

private struct Ruler: View {
    let score: Score
    let cycle: Range<Int>?

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(score.bars)
            let scale = size.width / CGFloat(score.lengthTicks)
            if let region = cycle ?? (score.loopEnabled ? score.loopStart..<score.loopEnd : nil) {
                let rect = CGRect(x: CGFloat(region.lowerBound) * scale, y: 0,
                                  width: CGFloat(region.count) * scale, height: size.height)
                context.fill(Path(rect), with: .color(.studioLoop.opacity(0.23)))
                context.fill(Path(CGRect(x: rect.minX, y: 0, width: rect.width, height: 3)), with: .color(.studioLoop))
            }
            let strideCount = Int(pow(2.0, max(0, ceil(log2(36 / Double(step))))))
            let markers = score.markers.sorted { $0.tick < $1.tick }
            var markerIndex = 0
            var markerEnd: CGFloat = 0
            for bar in stride(from: 0, to: score.bars, by: strideCount) {
                let x = CGFloat(bar) * step
                if x >= markerEnd {
                    context.fill(Path(CGRect(x: x, y: 5, width: 1, height: 17)), with: .color(.studioLine))
                }
                var numberEnd = x
                if x + 5 >= markerEnd {
                    let number = context.resolve(Text("\(bar + 1)").font(.system(size: 10, weight: .medium).monospacedDigit()).foregroundColor(.secondary))
                    context.draw(number, at: CGPoint(x: x + 5, y: 12), anchor: .leading)
                    numberEnd = x + 9 + number.measure(in: size).width
                }
                let nextTick = (bar + strideCount) * score.ticksPerBar
                while markerIndex < markers.count, markers[markerIndex].tick < nextTick {
                    let marker = markers[markerIndex]
                    markerIndex += 1
                    let anchor = CGFloat(marker.tick) * scale
                    guard anchor + 4 >= markerEnd else { continue }
                    let left = max(numberEnd, anchor + 4)
                    let width = min(160, size.width - left - 2)
                    guard width >= 16 else { continue }
                    let label = context.resolve(Text(marker.name).font(.system(size: 10, weight: .semibold)).foregroundColor(.studioAccent))
                    context.draw(label, in: CGRect(x: left, y: 5, width: width, height: 14))
                    markerEnd = left + min(width, label.measure(in: size).width) + 3
                }
            }
        }
    }
}

struct Playhead: View {
    let height: CGFloat

    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: -5, y: 0))
            path.addLine(to: CGPoint(x: 5, y: 0))
            path.addLine(to: CGPoint(x: 5, y: 5))
            path.addLine(to: CGPoint(x: 0, y: 10))
            path.addLine(to: CGPoint(x: -5, y: 5))
            path.closeSubpath()
            path.addRect(CGRect(x: -0.75, y: 0, width: 1.5, height: height))
        }
        .fill(Color.studioCursor)
        .frame(width: 0, height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
