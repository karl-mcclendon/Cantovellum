import ScoreCore
import SwiftUI

struct BuiltInQuery {
    private let terms: [Substring]
    private let exact: Instrument?

    init?(_ search: String) {
        var words = search.lowercased().split(whereSeparator: \.isWhitespace)
        if let index = words.firstIndex(where: { $0 == "gm" || $0 == "built-in" }) {
            words.remove(at: index)
        } else if let index = words.firstIndex(of: "general"), words.dropFirst(index + 1).first == "midi" {
            words.removeSubrange(index...index + 1)
        } else {
            return nil
        }
        terms = words
        exact = Instrument.find(words.joined(separator: " "))
    }

    func matches(_ item: Instrument, sound: SoundPreset? = nil) -> Bool {
        if let exact { return item == exact }
        let text = item.name + " " + item.family + " " + (sound?.name ?? "")
        return terms.allSatisfy { text.localizedStandardContains(String($0)) }
    }
}

struct InstrumentBrowser: View {
    let library: SoundLibrary
    let program: Int
    let selected: SoundPreset
    let onInstrument: (Instrument) -> Void
    let onSound: (SoundPreset) -> Void
    let onNew: (Plugin) -> Void

    @State private var search = ""
    @State private var savedOnly = false
    @State private var requestedProgram: Int?
    @State private var requestedSound: Int?
    @FocusState private var focus: Focus?

    private enum Focus { case search, catalog }

    private static func matches(_ terms: [Substring], item: Instrument, sound: SoundPreset? = nil) -> Bool {
        var text = item.name + " " + item.family
        if let sound {
            text += " " + [sound.name, sound.patch, sound.instrument?.name ?? "General MIDI"].joined(separator: " ")
        }
        return terms.allSatisfy { text.localizedStandardContains(String($0)) }
    }

    static func groups(in library: SoundLibrary, search: String, savedOnly: Bool) -> [[Instrument]] {
        let terms = search.split(whereSeparator: \.isWhitespace)
        let builtIn = BuiltInQuery(search)
        let exact = Instrument.find(search)
        let sounds = Dictionary(grouping: library.sounds, by: \.program)
        return Catalog.families.compactMap { family in
            let rows = family.filter { item in
                let saved = sounds[item.program] ?? []
                guard !savedOnly || !saved.isEmpty else { return false }
                let choices = SoundPreset.builtIns(for: item.program)
                if let builtIn { return choices.contains { builtIn.matches(item, sound: $0) } }
                if terms.isEmpty || exact == item { return true }
                return (choices + saved).contains { sound in
                    matches(terms, item: item, sound: sound)
                }
            }
            return rows.isEmpty ? nil : rows
        }
    }

    static func searchSound(in library: SoundLibrary, search: String, groups: [[Instrument]],
                            currentProgram: Int? = nil) -> SoundPreset? {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let terms = query.split(whereSeparator: \.isWhitespace)
        let instrument = Instrument.find(query)
        let items = groups.joined()
        if let builtIn = BuiltInQuery(search), let item = items.first(where: { $0.program == currentProgram }) ?? items.first {
            return SoundPreset.builtIns(for: item.program).first { builtIn.matches(item, sound: $0) }
        }
        guard !terms.isEmpty, !items.contains(where: { $0 == instrument || matches(terms, item: $0) }) else { return nil }
        let programs = Set(items.map(\.program))
        let results = ([SoundPreset.drumKit] + library.sounds).filter { sound in
            programs.contains(sound.program) && matches(terms, item: .lookup(sound.program), sound: sound)
        }
        let named = results.filter { $0.name.localizedCaseInsensitiveCompare(query) == .orderedSame }
        if named.count == 1 { return named.first }
        return results.count == 1 ? results.first : nil
    }

    private var choices: [SoundPreset] {
        let sounds = SoundPreset.builtIns(for: program) + library.sounds(for: program)
        return sounds.contains(selected) ? sounds : [selected] + sounds
    }

    var body: some View {
        let groups = Self.groups(in: library, search: search, savedOnly: savedOnly)
        GeometryReader { geometry in
            let compact = geometry.size.height < 500
            VStack(spacing: 0) {
                filters(groups)
                Divider()
                if groups.isEmpty {
                    empty
                } else {
                    catalog(groups, compact: compact)
                }
                Divider()
                sounds(choices, compact: compact)
                newSound
            }
        }
        .frame(width: 260)
        .background(Color.studioPanel)
    }

    private func filters(_ groups: [[Instrument]]) -> some View {
        let count = Set(library.sounds.map(\.program)).count
        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                Button { focus = .search } label: { Image(systemName: "magnifyingglass") }
                    .keyboardShortcut("f")
                    .accessibilityLabel("Find instrument")
                    .help("Find instrument  ⌘F")
                TextField("Search instruments or sounds", text: $search)
                    .textFieldStyle(.plain)
                    .focused($focus, equals: .search)
                    .onSubmit {
                        guard !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        let exact = Instrument.find(search)
                        if let sound = Self.searchSound(in: library, search: search, groups: groups, currentProgram: program) {
                            focus = .catalog
                            if selected != sound { onSound(sound) }
                        } else if let item = groups.joined().first(where: { $0 == exact }) ?? groups.first?.first {
                            focus = .catalog
                            if item.program != program { onInstrument(item) }
                        }
                    }
                if !search.isEmpty {
                    Button {
                        search = ""
                        focus = .search
                    } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("Clear search")
                }
            }
            .font(.system(size: 12))
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(Color.studioBase, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focus == .search ? Color.studioAccent : .studioLine))
            Picker("Instruments", selection: $savedOnly) {
                Text("All \(Instrument.all.count)").tag(false)
                Text("Saved \(count)").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .accessibilityValue(savedOnly ? "\(count) instruments with saved sounds" : "All \(Instrument.all.count) instruments")
            .help("Show all \(Instrument.all.count) instruments or only the \(count) with saved sounds")
        }
        .padding(10)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Text(search.isEmpty ? "No saved sounds" : "No matching instruments")
                .font(.headline)
            Button("Show All Instruments") {
                search = ""
                savedOnly = false
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func catalog(_ groups: [[Instrument]], compact: Bool) -> some View {
        let selection = Binding<Int?>(get: { requestedProgram ?? program }, set: { requestedProgram = $0 })
        return ScrollViewReader { proxy in
            List(selection: selection) {
                ForEach(groups, id: \.first?.family) { group in
                    Text(group[0].family.uppercased())
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                        .selectionDisabled()
                    ForEach(group) { item in
                        instrumentRow(item, compact: compact).tag(item.program)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .focused($focus, equals: .catalog)
            .accessibilityLabel("Instruments")
            .onChange(of: requestedProgram) { _, id in
                guard let id else { return }
                requestedProgram = nil
                if id != program { onInstrument(Instrument.lookup(id)) }
            }
            .onChange(of: groups, initial: true) { _, items in
                if items.joined().contains(where: { $0.program == program }) {
                    proxy.scrollTo(program, anchor: .center)
                } else if let first = items.first?.first {
                    proxy.scrollTo(first.program, anchor: .top)
                }
            }
            .onChange(of: program) { _, id in proxy.scrollTo(id) }
        }
    }

    private func instrumentRow(_ item: Instrument, compact: Bool) -> some View {
        let preferred = library.defaultSound(for: item.program)
        let builtIn = preferred.revision == 0
        let layout = compact ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
        return layout {
            Text(item.name)
                .font(.system(size: 12, weight: .medium))
                .layoutPriority(1)
            if compact { Spacer(minLength: 0) }
            Text(builtIn ? "Built-in" : preferred.name)
                .font(.system(size: 11))
                .foregroundStyle(item.program == program ? Color.primary : builtIn ? .secondary : .studioAccent)
        }
        .lineLimit(1)
        .padding(.vertical, 2)
        .browserRow(selected: item.program == program)
        .help("\(item.name) · Default for new parts · \(preferred.versionName)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityValue("Default \(preferred.versionName)")
    }

    private func sounds(_ options: [SoundPreset], compact: Bool) -> some View {
        let instrument = Instrument.lookup(program)
        let preferred = library.defaultSound(for: program)
        let selection = Binding<Int?>(get: { requestedSound ?? options.firstIndex(of: selected) }, set: { requestedSound = $0 })
        return VStack(spacing: 0) {
            Text("\(instrument.name) sounds")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Color.studioRaised)
            ScrollViewReader { proxy in
                List(options.indices, id: \.self, selection: selection) { index in
                    let sound = options[index]
                    soundRow(sound, isDefault: sound == preferred, compact: compact)
                        .tag(index)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .accessibilityLabel("Sounds for \(instrument.name)")
                .onChange(of: requestedSound) { _, index in
                    guard let index else { return }
                    requestedSound = nil
                    if options.indices.contains(index), options[index] != selected { onSound(options[index]) }
                }
                .onChange(of: selected, initial: true) { _, next in
                    if let index = options.firstIndex(of: next) { proxy.scrollTo(index) }
                }
            }
            .frame(height: CGFloat(min(options.count, 4)) * (compact ? 28 : 44) + 8)
        }
    }

    private func soundRow(_ sound: SoundPreset, isDefault: Bool, compact: Bool) -> some View {
        let missing = sound.unavailable
        let usage = [isDefault ? "Default for new parts" : nil, missing ? "Plug-in unavailable" : nil]
            .compactMap { $0 }.joined(separator: ", ")
        return HStack(spacing: 8) {
            Image(systemName: isDefault ? "star.fill" : "waveform")
                .foregroundStyle(isDefault ? Color.studioLoop : .studioAccent)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(sound.name).font(.system(size: 12, weight: .medium))
                if !compact {
                    Text(sound.sourceName + (sound.revision > 0 ? " · v\(sound.revision)" : ""))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if missing { Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.studioLoop) }
        }
        .browserRow(selected: sound == selected)
        .help([sound.versionName, sound.sourceName, sound.patch, usage].filter { !$0.isEmpty }.joined(separator: " · "))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sound.versionName)
        .accessibilityValue([sound.sourceName, usage].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private var newSound: some View {
        Menu {
            UnitChoices(choices: Catalog.instruments, selected: nil, choose: onNew)
            if Catalog.instruments.isEmpty { Text("No Audio Units available") }
        } label: {
            Label("New Audio Unit Sound", systemImage: "plus")
        }
        .help("Create a sound for \(Instrument.lookup(program).name) using an installed Audio Unit")
        .padding(10)
    }
}

private extension View {
    func browserRow(selected: Bool) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(selected ? Color.studioAccent.opacity(0.2) : .clear)
            .overlay(alignment: .leading) { if selected { Color.studioAccent.frame(width: 3) } }
            .listRowInsets(EdgeInsets())
    }
}
