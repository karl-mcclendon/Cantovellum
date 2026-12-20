import ScoreCore
import SwiftUI

struct PaletteEditor: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var store: SoundStore
    @Binding var dirty: Bool
    let close: () -> Void

    private enum Field: Hashable { case name, part(String) }
    @FocusState private var browserFocus: BrowserFocus?
    @FocusState private var focus: Field?
    @State private var search = ""
    @State private var base: InstrumentPalette?
    @State private var draft = InstrumentPalette(name: "")
    @State private var creating = false
    @State private var choice: SoundPreset?
    @State private var problem = ""
    @State private var status = ""
    @State private var confirmDelete = false
    @State private var confirmDiscard = false
    @State private var pending: (() -> Void)?

    private var library: SoundLibrary { store.library }
    private var editing: Bool { creating || base != nil }
    private var modified: Bool { creating || (base != nil && draft != base) }
    private var results: [InstrumentPalette] { library.matchingPalettes(search) }
    private var selectedInstrument: SoundPreset {
        if let choice, choice.revision == 0 { return choice }
        return library.sounds.first { $0.id == choice?.id && !$0.needsPatchCapture } ??
            library.sounds.first { !$0.needsPatchCapture } ?? .builtIn(program: 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                Divider()
                if editing {
                    details
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "music.note.list").font(.largeTitle).foregroundStyle(Color.studioAccent)
                        Text("No palettes yet").font(.headline)
                        Text("Save this ensemble or choose instruments for a new score.").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Divider()
            footer
        }
        .controlSize(.small)
        .onAppear { load(library.palettes.first) }
        .onChange(of: modified, initial: true) { _, value in dirty = value }
        .onChange(of: library.revision) { _, _ in
            guard !modified, store.problem == nil else { return }
            let next = library.palettes.first { $0.id == base?.id } ?? library.palettes.first
            if next != base { load(next) }
        }
        .alert("Discard palette changes?", isPresented: $confirmDiscard) {
            Button("Keep Editing", role: .cancel) { pending = nil }
            Button("Discard", role: .destructive) {
                let action = pending
                pending = nil
                action?()
            }
        }
        .alert("Delete “\(draft.name)”?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete Palette", role: .destructive, action: remove)
        } message: { Text("Scores created from this palette keep their parts.") }
    }

    private var sidebar: some View {
        let selection = Binding<String?>(get: { base?.id }, set: { id in
            if let palette = results.first(where: { $0.id == id }) { choose(palette) }
        })
        return VStack(alignment: .leading, spacing: 0) {
            BrowserSearch(noun: "palettes or parts", search: $search, focus: $browserFocus) {
                if let palette = results.first { choose(palette) }
            }
            Divider()
            List(selection: selection) {
                ForEach(results) { palette in
                    let selected = palette.id == base?.id
                    VStack(alignment: .leading, spacing: 3) {
                        Text(palette.name).fontWeight(.medium).lineLimit(2)
                        Text("\(palette.parts.count) \(palette.parts.count == 1 ? "part" : "parts") · v\(palette.revision)")
                            .foregroundStyle(.secondary).font(.caption)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(selected ? Color.studioAccent.opacity(0.2) : .clear)
                    .overlay(alignment: .leading) { if selected { Color.studioAccent.frame(width: 3) } }
                    .contentShape(Rectangle())
                    .listRowInsets(EdgeInsets())
                    .tag(palette.id)
                }
                if results.isEmpty && !search.isEmpty { Text("No matching palettes").foregroundStyle(.secondary) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .focused($browserFocus, equals: .list)
            .accessibilityLabel("Palettes")
            Divider()
            Button { request { create(InstrumentPalette(name: "")) } } label: {
                Label("New Palette", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .padding([.horizontal, .top], 10)
            Button {
                request { create(library.palette(name: workspace.score.title, tracks: workspace.score.tracks)) }
            } label: {
                Text("Save Ensemble as Palette").frame(maxWidth: .infinity)
            }
            .disabled(workspace.score.tracks.isEmpty)
            .help("Copy part names, clefs and instrument assignments from this score.")
            .padding(10)
        }
        .frame(width: 260)
        .background(Color.studioPanel)
        .defaultFocus($browserFocus, .search)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Palette name", text: $draft.name)
                    .font(.system(size: 16, weight: .semibold))
                    .textFieldStyle(.roundedBorder)
                    .focused($focus, equals: .name)
                    .accessibilityLabel("Palette name")
                Text("\(draft.parts.count) \(draft.parts.count == 1 ? "part" : "parts")").foregroundStyle(.secondary)
                Menu {
                    Button("Duplicate Palette") {
                        var copy = draft
                        copy.id = UUID().uuidString
                        copy.revision = 0
                        copy.name += " Copy"
                        create(copy)
                    }
                    Button("Delete Palette…", role: .destructive) { confirmDelete = true }
                        .disabled(base == nil || modified)
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Palette actions")
            }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 10) {
                        if draft.parts.isEmpty { Text("Choose an instrument below to add the first part.").foregroundStyle(.secondary) }
                        ForEach($draft.parts) { $row in
                            partRow($row).id(row.id)
                        }
                    }
                    .padding(4)
                }
                .onChange(of: focus) { _, field in
                    if case .part(let id) = field { proxy.scrollTo(id) }
                }
                .onChange(of: draft.parts.map(\.id)) { _, _ in
                    if case .part(let id) = focus { proxy.scrollTo(id) }
                }
            }
            Divider()
            HStack {
                Text("Instrument").foregroundStyle(.secondary)
                PaletteInstrumentPicker(library: library, selected: selectedInstrument) { choice = $0 }
                    .frame(maxWidth: 330)
                Button("Add Part", systemImage: "plus") { add(selectedInstrument) }
                    .help("Add another independent part, including a repeat of an existing instrument.")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func partRow(_ binding: Binding<PalettePart>) -> some View {
        let row = binding.wrappedValue
        let instrument = try? library.resolve(row)
        let index = draft.parts.firstIndex { $0.id == row.id } ?? 0
        let number = index + 1
        let active = focus == .part(row.id)
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Part \(number)").foregroundStyle(.secondary)
                TextField("Part name", text: binding.name)
                    .textFieldStyle(.roundedBorder)
                    .focused($focus, equals: .part(row.id))
                    .accessibilityLabel("Part \(number) name")
                    .help("\(row.name) · ⌥↑ or ⌥↓ to move")
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(row.snapshot == nil ? "Instrument" : "Pinned copy")
                    if instrument?.unavailable == true {
                        Label("Missing plug-in", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Color.studioLoop)
                    }
                }
                .lineLimit(1).foregroundStyle(.secondary)
                PaletteInstrumentPicker(library: library, selected: instrument, pinned: row.snapshot != nil) { preset in
                    binding.instrumentID.wrappedValue = preset.id
                    binding.snapshot.wrappedValue = nil
                }
                .accessibilityLabel("Instrument for part \(number)")
            }
            .frame(width: 205, alignment: .leading)
            HStack(spacing: 6) {
                Button { move(row.id, by: -1) } label: { Image(systemName: "arrow.up") }
                    .keyboardShortcut(active ? KeyboardShortcut(.upArrow, modifiers: .option) : nil)
                    .disabled(index == 0)
                    .help("Move part up  ⌥↑").accessibilityLabel("Move part \(number) up")
                Button { move(row.id, by: 1) } label: { Image(systemName: "arrow.down") }
                    .keyboardShortcut(active ? KeyboardShortcut(.downArrow, modifiers: .option) : nil)
                    .disabled(number >= draft.parts.count)
                    .help("Move part down  ⌥↓").accessibilityLabel("Move part \(number) down")
                Button { duplicate(row) } label: { Image(systemName: "plus.square.on.square") }
                    .help("Duplicate part").accessibilityLabel("Duplicate part \(number)")
                Button { removeRow(row.id) } label: { Image(systemName: "minus.circle") }
                    .help("Remove from palette").accessibilityLabel("Remove part \(number)")
            }
            .padding(.top, 18)
        }
        .padding(5)
        .background(active ? Color.studioAccent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 5))
    }

    private var footer: some View {
        let feedback = store.problem ?? (!problem.isEmpty ? problem : modified ? "Unsaved palette · ⌥↑ and ⌥↓ move the focused part." :
            status.isEmpty ? "Palettes start new scores. Existing scores keep their parts." : status)
        return HStack(spacing: 10) {
            Text(feedback).foregroundStyle(problem.isEmpty && store.problem == nil ? Color.secondary : .studioLoop)
                .font(.system(size: 12)).lineLimit(3).help(feedback)
            Spacer(minLength: 4)
            Button(modified ? "Cancel" : "Close") { request(close) }.keyboardShortcut(.cancelAction)
            Button("Save Palette", action: save)
                .keyboardShortcut("s")
                .disabled(!modified || store.problem != nil)
            Button("New Score from Palette") {
                do { if try workspace.newFromPalette(draft) { close() } }
                catch { problem = error.localizedDescription }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!editing || modified || store.problem != nil)
            .help("Create a score with independent copies of these parts  ⌘↩")
        }
        .padding(.horizontal, 16)
        .frame(height: 55)
        .background(Color.studioPanel)
    }

    private func request(_ action: @escaping () -> Void) {
        if modified {
            pending = action
            confirmDiscard = true
        } else {
            action()
        }
    }

    private func choose(_ palette: InstrumentPalette) {
        guard palette != base else { return }
        request { load(palette) }
    }

    private func load(_ palette: InstrumentPalette?) {
        base = palette
        draft = palette ?? InstrumentPalette(name: "")
        creating = false
        problem = ""
        status = ""
        focus = nil
    }

    private func create(_ palette: InstrumentPalette) {
        load(nil)
        creating = true
        draft = palette
        search = ""
        focus = .name
    }

    private func add(_ instrument: SoundPreset) {
        let name = Workspace.availablePartName(instrument.suggestedPartName, in: draft.parts.map(\.name))
        let row = PalettePart(name: name, instrumentID: instrument.id)
        draft.parts.append(row)
        focus = .part(row.id)
    }

    private func duplicate(_ row: PalettePart) {
        guard let index = draft.parts.firstIndex(where: { $0.id == row.id }) else { return }
        var copy = row
        copy.id = UUID().uuidString
        copy.name = Workspace.availablePartName(row.name, in: draft.parts.map(\.name))
        draft.parts.insert(copy, at: index + 1)
        focus = .part(copy.id)
    }

    private func removeRow(_ id: String) {
        guard let index = draft.parts.firstIndex(where: { $0.id == id }) else { return }
        draft.parts.remove(at: index)
        focus = draft.parts.isEmpty ? .name : .part(draft.parts[min(index, draft.parts.count - 1)].id)
    }

    private func move(_ id: String, by delta: Int) {
        guard let index = draft.parts.firstIndex(where: { $0.id == id }),
              draft.parts.indices.contains(index + delta) else { return }
        draft.parts.swapAt(index, index + delta)
        focus = .part(id)
    }

    private func save() {
        do {
            let saved = try store.update { try $0.savePalette(draft) }
            load(saved)
            search = ""
            status = "Saved \(saved.name). Existing scores are unchanged."
        } catch { problem = error.localizedDescription }
    }

    private func remove() {
        guard let base else { return }
        do {
            try store.update { try $0.removePalette(base) }
            load(library.palettes.first)
            status = "Palette deleted. Existing scores are unchanged."
        } catch { problem = error.localizedDescription }
    }
}

private struct PaletteInstrumentPicker: View {
    let library: SoundLibrary
    let selected: SoundPreset?
    var pinned = false
    let choose: (SoundPreset) -> Void
    @State private var showing = false
    @State private var search = ""
    @State private var highlighted: String?
    @FocusState private var focus: BrowserFocus?

    var body: some View {
        let title = selected?.versionName ?? "Choose Instrument"
        Button {
            search = ""
            highlighted = pinned ? nil : selected?.id
            showing = true
        } label: {
            HStack {
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 5)
                Image(systemName: "chevron.up.chevron.down").font(.caption)
            }
            .contentShape(Rectangle())
        }
        .accessibilityValue(title)
        .help(title)
        .popover(isPresented: $showing) { chooser }
    }

    private var chooser: some View {
        let directory = InstrumentDirectory(library: library, search: search)
        let results = directory.groups.flatMap(\.sounds)
        let active = results.first { $0.id == highlighted } ?? (pinned && search.isEmpty ? nil : results.first)
        return VStack(spacing: 0) {
            if pinned, let selected {
                Button("Keep pinned copy · \(selected.versionName)") { showing = false }
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help("Keep the version saved in this palette.")
                    .padding(.top, 10)
            }
            BrowserSearch(noun: "instruments", search: $search, focus: $focus) {
                if pinned && search.isEmpty {
                    showing = false
                } else if let match = directory.submitted(currentProgram: selected?.program ?? 0), !match.needsPatchCapture {
                    select(match)
                } else if !results.isEmpty {
                    focus = .list
                }
            }
            Divider()
            ScrollViewReader { proxy in
                List(selection: $highlighted) {
                    ForEach(results) { preset in
                        Button { select(preset) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(preset.versionName).lineLimit(1).truncationMode(.middle)
                                    if preset.needsPatchCapture {
                                        Text("Capture patch first").foregroundStyle(Color.studioLoop)
                                    } else if preset.unavailable {
                                        Label("Missing", systemImage: "exclamationmark.triangle")
                                            .foregroundStyle(Color.studioLoop)
                                    }
                                }
                                Text([preset.sourceName, preset.collection, preset.family].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(preset.needsPatchCapture)
                        .help(preset.needsPatchCapture ? "Capture this patch in Instruments before adding it." : preset.versionName)
                        .tag(preset.id)
                        .id(preset.id)
                    }
                    if results.isEmpty { Text("No matching instruments").foregroundStyle(.secondary) }
                }
                .listStyle(.plain)
                .focused($focus, equals: .list)
                .onChange(of: search, initial: true) { _, query in
                    let id = query.isEmpty ? (pinned ? nil : selected?.id) : results.first?.id
                    highlighted = id
                    if let id { proxy.scrollTo(id, anchor: .top) }
                }
                .onKeyPress(.return) {
                    if let active { select(active) }
                    return .handled
                }
            }
        }
        .frame(width: 320, height: 310)
        .defaultFocus($focus, .search)
        .onExitCommand { showing = false }
    }

    private func select(_ sound: SoundPreset) {
        guard !sound.needsPatchCapture else { return }
        showing = false
        choose(sound)
    }
}
