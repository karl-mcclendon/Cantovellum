import ScoreCore
import SwiftUI

struct InstrumentSource: Identifiable {
    enum ID: Hashable {
        case audioUnit(String, String, String)
        case builtIn

        init(_ plugin: Plugin) {
            self = .audioUnit(plugin.type, plugin.subtype, plugin.manufacturer)
        }
    }

    let plugin: Plugin?
    let available: Bool
    let instruments: [SoundPreset]
    var id: ID { plugin.map(ID.init) ?? .builtIn }
    var name: String { plugin?.name ?? "Built-in" }
    private static let builtIns = Instrument.all.flatMap { SoundPreset.builtIns(for: $0.program) }

    static func sources(installed: [Plugin], saved: [SoundPreset], selected: Plugin?) -> [Self] {
        let bySource = Dictionary(grouping: saved) { $0.instrument.map(ID.init) ?? .builtIn }
        let available = Set(installed.map(ID.init))
        var seen = Set<ID>()
        var sources: [Self] = []
        for unit in installed + saved.compactMap(\.instrument) + [selected].compactMap({ $0 }) {
            let id = ID(unit)
            guard seen.insert(id).inserted else { continue }
            var plugin = unit
            plugin.state = nil
            plugin.bypass = false
            sources.append(Self(plugin: plugin, available: available.contains(id), instruments: bySource[id] ?? []))
        }
        sources.append(Self(plugin: nil, available: true, instruments: (bySource[.builtIn] ?? []) + builtIns))
        return sources
    }
}

struct PluginBrowser: View {
    let library: SoundLibrary
    let selected: Plugin?
    let onNew: (Plugin) -> Void
    let onSound: (SoundPreset) -> Void
    @State private var search = ""
    @State private var choice: InstrumentSource.ID?
    @FocusState private var focus: BrowserFocus?

    var body: some View {
        let filter = InstrumentSearch(search)
        let sources = InstrumentSource.sources(installed: Catalog.instruments, saved: library.sounds, selected: selected)
            .filter { filter.matches($0.plugin) }
        let key = choice ?? selected.map(InstrumentSource.ID.init)
        let source = sources.first { $0.id == key } ?? sources.first
        return HStack(spacing: 0) {
            VStack(spacing: 0) {
                BrowserSearch(noun: "plug-ins", search: $search, focus: $focus) {
                    choice = source?.id
                    focus = .list
                }
                Divider()
                options(sources, selection: source?.id)
            }
            .frame(width: 260)
            .background(Color.studioPanel)
            Divider()
            if let source {
                details(source)
            } else {
                VStack(spacing: 12) {
                    Text("No matching plug-ins").font(.headline)
                    Button("Show All Plug-ins") { search = ""; focus = .search }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .defaultFocus($focus, .search)
    }

    private func options(_ sources: [InstrumentSource], selection: InstrumentSource.ID?) -> some View {
        let binding = Binding(get: { selection }, set: { choice = $0 })
        return ScrollViewReader { proxy in
            List(sources, selection: binding) { item in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(2)
                        if !item.available {
                            Label("Missing plug-in", systemImage: "exclamationmark.triangle")
                                .font(.system(size: 11)).foregroundStyle(Color.studioLoop)
                        } else {
                            Text(item.instruments.count == 1 ? "1 instrument" : "\(item.instruments.count) instruments")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
                .browserRow(selected: item.id == selection)
                .tag(item.id)
                .help(item.name)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .focused($focus, equals: .list)
            .accessibilityLabel("Plug-ins")
            .onChange(of: selection, initial: true) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func details(_ source: InstrumentSource) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(source.name).font(.system(size: 18, weight: .semibold)).lineLimit(2).help(source.name)
                Spacer(minLength: 4)
                if let plugin = source.plugin, source.available {
                    Button("New Instrument", systemImage: "plus") { onNew(plugin) }
                        .buttonStyle(.borderedProminent)
                        .help("Open \(source.name) to capture a new instrument")
                }
            }
            if !source.available {
                Label("This plug-in is missing. Assigned parts keep their patches and use built-in playback.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Color.studioLoop)
            }
            Divider()
            Text("Instruments").font(.headline)
            if source.instruments.isEmpty {
                Text("No saved instruments").foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(source.instruments) { sound in
                            Button {
                                onSound(sound)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(sound.versionName).lineLimit(1).truncationMode(.middle)
                                        if let collection = sound.collection {
                                            Text(collection).font(.system(size: 11)).foregroundStyle(.secondary)
                                                .lineLimit(1).help(collection)
                                        }
                                    }
                                    Spacer(minLength: 8)
                                    if !sound.patch.isEmpty {
                                        Text(sound.patch).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary).font(.caption)
                                }
                                .padding(.vertical, 9)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Show \(sound.versionName) in Instruments")
                            Divider()
                        }
                    }
                }
                .id(source.id)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
