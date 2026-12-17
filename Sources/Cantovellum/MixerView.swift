import ScoreCore
import SwiftUI

struct MixerView: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        GeometryReader { proxy in
            let tracks = workspace.score.tracks
            let rows = tracks.map(\.effects.count).max() ?? 0
            let solo = tracks.contains { $0.solo }
            let height = max(458 + CGFloat(rows) * 27, proxy.size.height)
            let width = min(224, max(176, proxy.size.width / CGFloat(max(1, tracks.count))))
            ScrollViewReader { scroll in
                ScrollView([.horizontal, .vertical]) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                            ChannelStrip(track: track, index: index, rows: rows,
                                         selected: track.id == workspace.selectedTrackID,
                                         silenced: track.mute || (solo && !track.solo))
                                .frame(width: width, height: height)
                                .id(track.id)
                        }
                    }
                }
                .onAppear { scroll.scrollTo(workspace.selectedTrackID) }
                .onChange(of: workspace.selectedTrackID) { _, id in scroll.scrollTo(id) }
            }
        }
        .background(Color.studioBase)
    }
}

private struct ChannelStrip: View {
    @EnvironmentObject private var workspace: Workspace
    let track: Track
    let index: Int
    let rows: Int
    let selected: Bool
    let silenced: Bool
    private var color: Color { Color.trackColor(index) }

    var body: some View {
        VStack(spacing: 10) {
            Button {
                workspace.selectTrack(track.id)
            } label: {
                HStack(spacing: 7) {
                    Text(String(format: "%02d", index + 1))
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(color)
                    Text(track.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Select \(track.name)")
            InstrumentSlot(track: track)
            SoundPicker(track: track)
            InsertSlots(track: track)
                .frame(height: CGFloat(rows) * 27 + 24, alignment: .top)
            Divider()
            ChannelSlider(track: track, control: .reverb)
            ChannelSlider(track: track, control: .pan)
            Divider()
            ChannelFader(track: track, color: color, silenced: silenced)
            HStack {
                ChannelSwitches(track: track)
                Spacer()
                Button {
                    workspace.export(.wav, part: track)
                } label: {
                    Image(systemName: "square.and.arrow.up").frame(width: 24, height: 23)
                }
                .buttonStyle(.plain)
                .disabled(workspace.renderJob != nil)
                .help("Bounce \(track.name)…")
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .background(selected ? Color.studioRaised : .studioPanel)
        .overlay(alignment: .top) { color.frame(height: selected ? 5 : 3) }
        .overlay(alignment: .trailing) { Color.black.opacity(0.45).frame(width: 1) }
        .contentShape(Rectangle())
        .onTapGesture { workspace.selectTrack(track.id) }
    }
}

struct ChannelSwitches: View {
    @EnvironmentObject private var workspace: Workspace
    let track: Track

    var body: some View {
        HStack(spacing: 3) {
            toggle("Mute", \.mute, .studioAccent)
            toggle("Solo", \.solo, .studioLoop)
        }
    }

    private func toggle(_ title: String, _ path: WritableKeyPath<Track, Bool>, _ color: Color) -> some View {
        let active = track[keyPath: path]
        return Button {
            workspace.editTrack(track.id, "\(title) Part") { $0[keyPath: path].toggle() }
        } label: {
            Text(String(title.prefix(1)))
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(active ? Color.studioBase : .white.opacity(0.78))
                .frame(width: 29, height: 22)
                .background((active ? color : .studioBase).gradient, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.studioLine))
        }
        .buttonStyle(.plain)
        .help("\(title) \(track.name)")
        .accessibilityLabel(title)
        .accessibilityValue(active ? "On" : "Off")
    }
}

struct ChannelSlider: View {
    enum Control: String {
        case volume = "Volume", pan = "Pan", reverb = "Reverb"

        var path: WritableKeyPath<Track, Double> {
            switch self {
            case .volume: return \.volume
            case .pan: return \.pan
            case .reverb: return \.reverb
            }
        }

        var range: ClosedRange<Double> { self == .pan ? -100...100 : 0...100 }
    }

    @EnvironmentObject private var workspace: Workspace
    let track: Track
    let control: Control
    @State private var drag: Double?

    var body: some View {
        let label = control.rawValue
        let value = drag ?? track[keyPath: control.path] * 100
        let suffix = control == .pan ? "" : "%"
        HStack(spacing: 6) {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: 40, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { drag = $0.rounded() }), in: control.range) { editing in
                if !editing, let drag {
                    set(drag)
                    self.drag = nil
                }
            }
            .accessibilityLabel(label)
            InspectorValue(label: label, value: String(Int(value.rounded())) + suffix) { input in
                let text = !suffix.isEmpty && input.hasSuffix(suffix) ? String(input.dropLast()) : input
                guard let number = Double(text.trimmingCharacters(in: .whitespaces)), control.range.contains(number) else {
                    workspace.showNotice("\(label) must be \(Int(control.range.lowerBound))–100.")
                    return
                }
                set(number)
            }
            .frame(width: 47)
            .help(control == .pan ? "Left −100, center 0, right 100" : "\(label) in percent")
        }
    }

    private func set(_ number: Double) {
        workspace.editTrack(track.id, "Set \(control.rawValue)") { $0[keyPath: control.path] = number / 100 }
    }
}

private struct ChannelFader: View {
    @EnvironmentObject private var workspace: Workspace
    let track: Track
    let color: Color
    let silenced: Bool
    @State private var drag: Double?
    private var level: Double { drag ?? track.volume }
    private var decibels: String { level > 0 ? String(format: "%.1f dB", 20 * log10(level)) : "−∞ dB" }

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { geometry in
                let travel = max(1, geometry.size.height - 30)
                let top = travel * (1 - sqrt(level))
                ZStack(alignment: .top) {
                    scale(travel)
                    Capsule().fill(Color.black.opacity(0.55))
                        .frame(width: 6, height: travel)
                        .padding(.top, 15)
                    Capsule().fill(silenced ? Color.secondary : color)
                        .frame(width: 4, height: travel - top)
                        .offset(y: top + 15)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(LinearGradient(colors: [Color(white: 0.89), Color(white: 0.47), Color(white: 0.7)],
                                             startPoint: .top, endPoint: .bottom))
                        .overlay(Rectangle().fill(Color.studioBase).frame(height: 2))
                        .frame(width: 34, height: 30)
                        .shadow(color: .black.opacity(0.6), radius: 2, y: 2)
                        .offset(y: top)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { event in
                        let position = min(1, max(0, 1 - (event.location.y - 15) / travel))
                        drag = position * position
                    }
                    .onEnded { _ in
                        set(level)
                        drag = nil
                    })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Volume of \(track.name)")
                .accessibilityValue(decibels)
                .accessibilityAdjustableAction { direction in
                    set(min(1, max(0, level + (direction == .increment ? 0.01 : -0.01))))
                }
            }
            InspectorValue(label: "Volume in decibels", value: decibels, tint: silenced ? .secondary : color) { input in
                let text = input.lowercased().replacingOccurrences(of: "db", with: "")
                    .replacingOccurrences(of: "−", with: "-").trimmingCharacters(in: .whitespaces)
                if text == "-∞" || text == "-inf" {
                    set(0)
                } else if let db = Double(text), db.isFinite, db <= 0 {
                    set(pow(10, db / 20))
                } else {
                    workspace.showNotice("Enter a level up to 0 dB or −∞ for silence.")
                }
            }
            .frame(width: 88)
            .help("Enter a volume in dB")
        }
        .help("Volume • \(track.name)")
    }

    private func scale(_ travel: CGFloat) -> some View {
        ZStack {
            ForEach([0, -3, -6, -12, -18, -30, -60], id: \.self) { db in
                let position = travel * (1 - pow(10, Double(db) / 40))
                HStack(spacing: 7) {
                    Text(db == -60 ? "−∞" : String(db)).frame(width: 26, alignment: .trailing)
                    Rectangle().frame(width: 10, height: 1)
                    Spacer().frame(width: 30)
                    Rectangle().frame(width: 10, height: 1)
                    Spacer().frame(width: 26)
                }
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(height: 30)
                .offset(y: db == -60 ? travel : position)
            }
        }
    }

    private func set(_ value: Double) {
        workspace.editTrack(track.id, "Set Volume") { $0.volume = value }
    }
}
