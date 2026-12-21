import ScoreCore
import SwiftUI

struct InstrumentDirectory {
    struct Group: Identifiable {
        enum ID: Hashable {
            case score, draft, saved(String), builtIn(String)
        }

        let id: ID
        let sounds: [SoundPreset]

        var title: String {
            switch id {
            case .score: return "In this score"
            case .draft: return "Instrument draft"
            case .saved(let family): return family.isEmpty ? "My Instruments" : family
            case .builtIn(let family): return "Built-in · \(family)"
            }
        }
    }

    struct Key: Hashable {
        let group: Group.ID
        let id: String
    }

    private static let builtIns = Catalog.families.map { family in
        Group(id: .builtIn(family[0].family), sounds: family.flatMap { SoundPreset.builtIns(for: $0.program) })
    }

    let groups: [Group]
    private let filter: InstrumentSearch

    init(library: SoundLibrary, current: SoundPreset? = nil, selected: SoundPreset? = nil, search: String = "") {
        let filter = InstrumentSearch(search)
        self.filter = filter
        func isCopy(_ sound: SoundPreset) -> Bool {
            !SoundPreset.builtIns(for: sound.program).contains(sound) && !library.sounds.contains(sound)
        }

        var groups: [Group] = []
        if let current, isCopy(current), filter.matches(current) {
            groups.append(Group(id: .score, sounds: [current]))
        }
        if let selected, selected != current, isCopy(selected), filter.matches(selected) {
            groups.append(Group(id: .draft, sounds: [selected]))
        }
        let saved = Dictionary(grouping: library.sounds.filter(filter.matches)) { $0.family ?? "" }
        for name in saved.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            let sorted = saved[name, default: []].sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            groups.append(Group(id: .saved(name), sounds: sorted))
        }
        for group in Self.builtIns {
            let sounds = filter.query.isEmpty ? group.sounds : group.sounds.filter(filter.matches)
            if !sounds.isEmpty { groups.append(Group(id: group.id, sounds: sounds)) }
        }
        self.groups = groups
    }

    func key(for sound: SoundPreset) -> Key? {
        guard let group = groups.first(where: { $0.sounds.contains(sound) }) else { return nil }
        return Key(group: group.id, id: sound.id)
    }

    func sound(for key: Key) -> SoundPreset? {
        groups.first { $0.id == key.group }?.sounds.first { $0.id == key.id }
    }

    func submitted(currentProgram: Int) -> SoundPreset? {
        let query = filter.query
        guard !query.isEmpty else { return nil }
        let hits = groups.flatMap(\.sounds)
        if filter.builtInOnly {
            return hits.first { $0.program == currentProgram } ?? hits.first
        }
        if hits.count == 1 { return hits.first }
        let named = hits.filter { $0.name.localizedCaseInsensitiveCompare(query) == .orderedSame }
        if named.count == 1 { return named.first }
        let matches = hits.filter { !$0.id.hasPrefix("builtin-") && $0.name.localizedStandardContains(query) }
        return matches.count == 1 ? matches.first : nil
    }
}

enum BrowserFocus { case search, list }

struct BrowserSearch: View {
    let noun: String
    @Binding var search: String
    var focus: FocusState<BrowserFocus?>.Binding
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button { focus.wrappedValue = .search } label: { Image(systemName: "magnifyingglass") }
                .keyboardShortcut("f")
                .accessibilityLabel("Find \(noun)")
                .help("Find \(noun)  ⌘F")
            TextField("Search \(noun)", text: $search)
                .textFieldStyle(.plain)
                .focused(focus, equals: .search)
                .onSubmit(submit)
                .onKeyPress(.downArrow) {
                    focus.wrappedValue = .list
                    return .handled
                }
            if !search.isEmpty {
                Button {
                    search = ""
                    focus.wrappedValue = .search
                } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("Clear search")
            }
        }
        .font(.system(size: 12))
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(Color.studioBase, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focus.wrappedValue == .search ? Color.studioAccent : .studioLine))
        .padding(10)
    }
}

struct InstrumentBrowser: View {
    let library: SoundLibrary
    let selected: SoundPreset
    let current: SoundPreset?
    @Binding var search: String
    let onSound: (SoundPreset) -> Void
    let onNew: () -> Void
    var focusRequest = 0

    @State private var requested: InstrumentDirectory.Key?
    @FocusState private var focus: BrowserFocus?

    var body: some View {
        let directory = InstrumentDirectory(library: library, current: current, selected: selected, search: search)
        return VStack(spacing: 0) {
            BrowserSearch(noun: "instruments", search: $search, focus: $focus) {
                guard !directory.groups.isEmpty else { return }
                focus = .list
                if let sound = directory.submitted(currentProgram: selected.program), sound != selected { onSound(sound) }
            }
            Divider()
            if directory.groups.isEmpty {
                VStack(spacing: 10) {
                    Text("No matching instruments").font(.headline)
                    Button("Show All Instruments") { search = ""; focus = .search }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                catalog(directory)
            }
            Divider()
            Button(action: onNew) {
                Label("New Instrument", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .help("Choose a plug-in and capture a patch")
            .padding(10)
        }
        .frame(width: 260)
        .background(Color.studioPanel)
        .defaultFocus($focus, .search)
        .onChange(of: focusRequest) { _, _ in
            search = ""
            focus = .search
        }
    }

    private func catalog(_ directory: InstrumentDirectory) -> some View {
        let active = directory.key(for: selected)
        let selection = Binding(get: { requested ?? active }, set: { requested = $0 })
        return ScrollViewReader { proxy in
            List(selection: selection) {
                ForEach(directory.groups) { group in
                    Text(group.title.uppercased())
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                        .selectionDisabled()
                    ForEach(group.sounds) { sound in
                        let key = InstrumentDirectory.Key(group: group.id, id: sound.id)
                        row(sound, assigned: sound == current, pinned: group.id == .score)
                            .tag(key).id(key)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .focused($focus, equals: .list)
            .accessibilityLabel("Instruments")
            .onChange(of: requested) { _, key in
                guard let key else { return }
                requested = nil
                if let sound = directory.sound(for: key), sound != selected { onSound(sound) }
            }
            .onChange(of: active, initial: true) { previous, key in
                if let key { proxy.scrollTo(key, anchor: previous == key ? .center : nil) }
            }
            .onChange(of: search) { _, text in
                if text.isEmpty, let active {
                    proxy.scrollTo(active, anchor: .center)
                } else if let group = directory.groups.first, let first = group.sounds.first {
                    proxy.scrollTo(InstrumentDirectory.Key(group: group.id, id: first.id))
                }
            }
        }
    }

    private func row(_ sound: SoundPreset, assigned: Bool, pinned: Bool) -> some View {
        let missing = sound.unavailable
        let preferred = (sound.revision > 0 || sound.isDrumKit) && library.defaultSound(for: sound.program) == sound
        let builtIn = sound.id.hasPrefix("builtin-") && !pinned
        let description = [sound.sourceName, sound.collection, sound.revision > 0 ? "v\(sound.revision)" : nil,
                           missing ? "Missing" : nil].compactMap { $0 }.joined(separator: " · ")
        let usage = [pinned ? "Pinned to this score" : assigned ? "Assigned to this part" : nil,
                     preferred ? "Default for new parts" : nil].compactMap { $0 }.joined(separator: ", ")
        return HStack(spacing: 7) {
            VStack(alignment: .leading, spacing: 2) {
                Text(builtIn ? sound.writtenInstrument.name : sound.name).font(.system(size: 12, weight: .medium))
                if !builtIn {
                    Text(description).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .truncationMode(.middle)
            Spacer(minLength: 0)
            if preferred { Image(systemName: "star.fill").foregroundStyle(Color.studioLoop).help("Default for new parts") }
            if assigned { Image(systemName: "pin.fill").foregroundStyle(Color.studioAccent).help("Assigned to this part") }
            if missing { Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.studioLoop) }
        }
        .browserRow(selected: sound == selected)
        .help([sound.versionName, description, sound.patch, usage].filter { !$0.isEmpty }.joined(separator: " · "))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sound.versionName)
        .accessibilityValue([description, usage].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

extension View {
    func browserRow(selected: Bool) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(selected ? Color.studioAccent.opacity(0.2) : .clear)
            .overlay(alignment: .leading) { if selected { Color.studioAccent.frame(width: 3) } }
            .listRowInsets(EdgeInsets())
    }
}
