import ScoreCore
import SwiftUI

enum MixerFamily: String, CaseIterable {
    case winds = "Woodwinds"
    case brass = "Brass"
    case strings = "Strings"
    case percussion = "Percussion"
    case harp = "Harp"
    case keyboards = "Keyboards"
    case guitars = "Guitars & bass"
    case voices = "Voices"
    case other = "Other"

    init(_ track: Track) {
        switch track.program {
        case 64...79: self = .winds
        case 56...63: self = .brass
        case 40...45, 48...51: self = .strings
        case 8...15, 47, 112...119: self = .percussion
        case 46: self = .harp
        case 0...7, 16...23: self = .keyboards
        case 24...39: self = .guitars
        case 52...54: self = .voices
        default: self = .other
        }
    }

    var color: Color {
        switch self {
        case .winds: return .mixerPan
        case .brass: return .trackColor(2)
        case .strings: return .trackColor(1)
        case .harp, .percussion: return .trackColor(3)
        case .keyboards: return .trackColor(5)
        case .guitars: return .trackColor(6)
        case .voices: return .trackColor(8)
        case .other: return .mixerLabel
        }
    }
}

struct MixerPart: Identifiable {
    let index: Int
    let track: Track
    var id: String { track.id }
    var family: MixerFamily { MixerFamily(track) }
    var number: String { String(format: "%02d", index + 1) }

    func matches(_ query: String) -> Bool {
        let term = query.trimmingCharacters(in: .whitespaces)
        return term.isEmpty || track.name.localizedStandardContains(term) ||
            track.currentSound.writtenInstrument.name.localizedStandardContains(term) ||
            number == term || Int(term) == index + 1
    }
}

struct MixerLayout {
    static let headerHeight: CGFloat = 35
    static let returnWidth: CGFloat = 144
    let partsWidth: CGFloat
    let partWidth: CGFloat
    let capacity: Int
    let compact: Bool

    init(size: CGSize, hasReturn: Bool) {
        partsWidth = max(0, size.width - (hasReturn ? Self.returnWidth : 0))
        capacity = max(1, Int(partsWidth / 100))
        partWidth = partsWidth / CGFloat(capacity)
        compact = size.height < 550
    }
}

struct MixerView: View {
    @EnvironmentObject private var workspace: Workspace
    @State private var family: MixerFamily?
    @State private var firstID: String?
    @State private var finding = false

    var body: some View {
        GeometryReader { proxy in
            let score = workspace.score
            let all = score.tracks.enumerated().map { MixerPart(index: $0.offset, track: $0.element) }
            let parts = all.filter { family == nil || $0.family == family }
            let auxIndex = workspace.mixerAuxIndex
            let layout = MixerLayout(size: proxy.size, hasReturn: auxIndex != nil)
            let solo = score.tracks.contains(where: \.solo)
            VStack(spacing: 0) {
                toolbar(parts, all: all, layout: layout)
                    .frame(height: MixerLayout.headerHeight)
                HStack(spacing: 0) {
                    if parts.isEmpty {
                        Button(score.tracks.isEmpty ? "Add Part" : "Show All Parts") {
                            if score.tracks.isEmpty { workspace.addTrack() } else { family = nil }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 0) {
                                ForEach(parts) { part in
                                    ChannelStrip(part: part, compact: layout.compact, solo: solo)
                                        .frame(width: layout.partWidth)
                                }
                            }
                            .scrollTargetLayout()
                        }
                        .frame(width: layout.partsWidth)
                        .scrollTargetBehavior(.viewAligned)
                        .scrollPosition(id: $firstID, anchor: .leading)
                        .scrollIndicators(.hidden)
                        .id(layout.partWidth)
                    }
                    if let auxIndex {
                        let aux = score.auxes[auxIndex]
                        AuxStrip(aux: aux, index: auxIndex, compact: layout.compact)
                            .frame(width: MixerLayout.returnWidth)
                            .id(aux.id)
                    }
                }
            }
            .onChange(of: workspace.selectedTrackID, initial: true) { _, id in
                if let family, all.first(where: { $0.id == id })?.family != family {
                    self.family = nil
                    firstID = id
                } else {
                    reveal(id, in: parts, capacity: layout.capacity)
                }
            }
            .onChange(of: layout.capacity) { _, count in
                reveal(workspace.selectedTrackID, in: parts, capacity: count)
            }
            .onChange(of: parts.map(\.id)) { _, ids in
                if let firstID, !ids.contains(firstID) { self.firstID = ids.first }
            }
        }
        .background(Color.studioBase)
    }

    private func reveal(_ id: String, in parts: [MixerPart], capacity: Int) {
        guard let index = parts.firstIndex(where: { $0.id == id }) else { return }
        let start = parts.firstIndex { $0.id == firstID } ?? 0
        if index < start || index >= start + capacity { firstID = id }
    }

    private func toolbar(_ parts: [MixerPart], all: [MixerPart], layout: MixerLayout) -> some View {
        let narrow = layout.partsWidth < 620
        let capacity = layout.capacity
        let last = max(0, parts.count - capacity)
        let start = min(last, parts.firstIndex { $0.id == firstID } ?? 0)
        return HStack(spacing: narrow ? 5 : 10) {
            Menu {
                Button("All parts") {
                    family = nil
                    firstID = all.first?.id
                }
                Divider()
                ForEach(MixerFamily.allCases.filter { item in all.contains { $0.family == item } }, id: \.self) { item in
                    Button(item.rawValue) {
                        family = item
                        firstID = all.first { $0.family == item }?.id
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal.decrease").foregroundStyle(Color.mixerLabel)
                    Text(family?.rawValue ?? "All parts")
                }
            }
            .menuStyle(.borderlessButton)
            .tint(.primary)
            .fixedSize()
            .help("Filter by instrument family")
            Divider().frame(height: 15)
            if last == 0 {
                Text(parts.count == 1 ? "1 part" : "\(parts.count) parts")
                    .foregroundStyle(Color.mixerLabel)
            } else {
                Text("\(start + 1)–\(start + capacity) of \(parts.count)").foregroundStyle(Color.mixerLabel)
                Button {
                    firstID = parts[max(0, start - capacity)].id
                } label: {
                    Image(systemName: "chevron.left").frame(width: 16, height: 24).contentShape(Rectangle())
                }
                .disabled(start == 0)
                .help("Previous parts")
                .accessibilityLabel("Previous parts")
                Button {
                    firstID = parts[min(last, start + capacity)].id
                } label: {
                    Image(systemName: "chevron.right").frame(width: 16, height: 24).contentShape(Rectangle())
                }
                .disabled(start == last)
                .help("Next parts")
                .accessibilityLabel("Next parts")
            }
            Spacer(minLength: 2)
            if let index = workspace.mixerAuxIndex {
                if !narrow { Text("Send").foregroundStyle(Color.mixerLabel) }
                destination(index)
            }
            Spacer(minLength: 2)
            Button { finding = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    if !narrow { Text("Find part") }
                }
                .foregroundStyle(Color.mixerLabel)
                .frame(minWidth: 22, minHeight: 24)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Find part")
            .help("Find a part by name, instrument or number")
            .popover(isPresented: $finding) {
                MixerSearch(parts: all) { part in
                    finding = false
                    if family != nil && family != part.family { family = nil }
                    workspace.selectTrack(part.id)
                    firstID = part.id
                }
            }
            Divider().frame(height: 15)
            Button(action: workspace.addAux) {
                Label("Add Aux", systemImage: "plus")
                    .foregroundStyle(Color.mixerSend)
                    .frame(width: narrow ? 80 : 112, height: 24)
                    .contentShape(Rectangle())
            }
            .disabled(workspace.score.auxes.count >= AuxChannel.limit)
            .help("Add an effects return")
        }
        .lineLimit(1)
        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
        .controlSize(.small)
        .buttonStyle(.plain)
        .padding(.horizontal, narrow ? 8 : 13)
    }

    private func destination(_ index: Int) -> some View {
        let auxes = workspace.score.auxes
        return Menu {
            ForEach(Array(auxes.enumerated()), id: \.element.id) { i, aux in
                let name = "A\(i + 1)   \(aux.name)" + (aux.mute ? "  (muted)" : "") + (aux.solo ? "  (solo)" : "")
                Button {
                    workspace.mixerAuxID = aux.id
                } label: {
                    if i == index { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
            }
        } label: {
            Text("A\(index + 1)   \(auxes[index].name)")
        }
        .menuStyle(.borderlessButton)
        .tint(.mixerSend)
        .padding(.horizontal, 8)
        .frame(minWidth: 95, maxWidth: 174, minHeight: 23)
        .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 4))
        .accessibilityLabel("Send destination for all parts")
        .accessibilityValue(auxes[index].name)
        .help("Show sends to \(auxes[index].name) and pin its return")
    }
}

private struct MixerSearch: View {
    let parts: [MixerPart]
    let select: (MixerPart) -> Void
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let matches = parts.filter { $0.matches(query) }
        VStack(alignment: .leading, spacing: 8) {
            TextField("Find part", text: $query)
                .focused($focused)
                .onSubmit { if let first = matches.first { select(first) } }
            if matches.isEmpty {
                Text("No matching parts").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(matches) { part in
                            Button { select(part) } label: {
                                HStack {
                                    Text(part.number).monospacedDigit().foregroundStyle(part.family.color)
                                    Text(part.track.name).lineLimit(1)
                                    Spacer()
                                }
                                .frame(height: 23)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: min(250, CGFloat(matches.count) * 25))
            }
        }
        .padding(12)
        .frame(width: 260)
        .onAppear { focused = true }
    }
}

struct VolumeSlider: View {
    @EnvironmentObject private var workspace: Workspace
    let track: Track
    @State private var drag: Double?

    var body: some View {
        let value = drag ?? track.volume * 100
        HStack(spacing: 6) {
            Text("Volume").font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: 54, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { value in
                drag = value.rounded()
                workspace.adjust(.volume(track.id), to: value.rounded() / 100, preview: true)
            }), in: 0...100) { editing in
                if !editing, let drag {
                    workspace.adjust(.volume(track.id), to: drag / 100)
                    self.drag = nil
                }
            }
            .accessibilityLabel("Volume")
            InspectorValue(label: "Volume", value: "\(Int(value.rounded()))%") { input in
                let text = input.hasSuffix("%") ? String(input.dropLast()) : input
                guard let number = Double(text.trimmingCharacters(in: .whitespaces)), (0...100).contains(number) else {
                    workspace.showNotice("Volume must be 0–100.")
                    return
                }
                workspace.adjust(.volume(track.id), to: number / 100)
            }
            .frame(width: 64)
            .help("Volume in percent")
        }
    }
}

struct PanDial: View {
    @EnvironmentObject private var workspace: Workspace
    let track: Track

    var body: some View {
        let target = MixLevel.pan(track.id)
        MixerDial(title: "Pan", label: "Pan", value: track.pan * 100, scale: .pan,
                  preview: { workspace.adjust(target, to: $0 / 100, preview: true) }) {
            workspace.adjust(target, to: $0 / 100)
        }
    }
}

struct ChannelSends: View {
    static let spacing: CGFloat = 4
    let track: Track
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        VStack(spacing: Self.spacing) {
            ForEach(workspace.score.auxes) { aux in
                let target = MixLevel.send(track.id, aux.id)
                MixerDial(title: aux.name, label: "Send \(track.name) to \(aux.name)",
                          value: track.send(to: aux.id), scale: .send,
                          preview: { workspace.adjust(target, to: $0, preview: true) }) {
                    workspace.adjust(target, to: $0)
                }
            }
        }
    }
}

struct DecibelField: View {
    @EnvironmentObject private var workspace: Workspace
    let label: String
    let level: Double
    let limit: Double
    var tint: Color?
    var unboxed = false
    let change: (Double) -> Void

    static func display(_ level: Double) -> String {
        level > 0 ? String(format: "%.1f dB", 20 * log10(level)) : "−∞ dB"
    }

    static func parse(_ input: String, limit: Double) -> Double? {
        let text = input.lowercased().replacingOccurrences(of: "db", with: "")
            .replacingOccurrences(of: "−", with: "-").trimmingCharacters(in: .whitespaces)
        if text == "-∞" || text == "-inf" { return 0 }
        guard let db = Double(text), db.isFinite, db <= 20 * log10(limit) else { return nil }
        return min(limit, pow(10, db / 20))
    }

    var body: some View {
        InspectorValue(label: label, value: Self.display(level), tint: tint, unboxed: unboxed) { input in
            guard let value = Self.parse(input, limit: limit) else {
                workspace.showNotice("Enter a level up to \(Self.display(limit)) or −∞ for silence.")
                return
            }
            change(value)
        }
    }
}
