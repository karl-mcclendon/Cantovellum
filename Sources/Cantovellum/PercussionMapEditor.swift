import ScoreCore
import SwiftUI

struct PercussionMapDraft: Equatable {
    struct Row: Identifiable, Equatable {
        let id: String
        var name: String
        var key: String
        var fallback: Int?
        var position: Int
        var head: PercussionHead

        init(hit: PercussionHit? = nil) {
            id = hit?.id ?? UUID().uuidString
            name = hit?.name ?? ""
            key = hit.map { String($0.pitch) } ?? ""
            fallback = hit?.fallback
            position = hit?.position ?? 0
            head = hit?.head ?? .normal
        }

        var preview: PercussionHit {
            PercussionHit(id: id, name: name.isEmpty ? "New hit" : name, pitch: Int(key) ?? 0,
                          fallback: fallback ?? 38, position: position, head: head)
        }
    }

    var rows: [Row]
    private let reserved: Set<String>

    init(_ sound: SoundPreset) {
        let hits = sound.percussionMap ?? []
        reserved = Set(hits.map(\.id))
        rows = hits.map { Row(hit: $0) }
        if rows.isEmpty { rows.append(Row()) }
    }

    func applying(to sound: SoundPreset) throws -> SoundPreset {
        guard sound.canDefinePercussion else {
            throw ScoreError.invalid("Capture a plug-in patch without an automatic percussion map first.")
        }
        var used = reserved
        var names = Set<String>()
        var keys = Set<Int>()
        let hits = try rows.map { row in
            let name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let slug = PercussionHit.identifier(for: name)
            guard !slug.isEmpty else { throw ScoreError.invalid("Name the percussion hit.") }
            guard names.insert(slug).inserted else { throw ScoreError.invalid("A hit named \(name) already exists.") }
            guard let pitch = Int(row.key.trimmingCharacters(in: .whitespaces)), (0...127).contains(pitch) else {
                throw ScoreError.invalid("Choose a MIDI key from 0 to 127 for \(name).")
            }
            guard keys.insert(pitch).inserted else { throw ScoreError.invalid("Another hit already uses key \(pitch).") }
            guard let fallback = row.fallback else { throw ScoreError.invalid("Choose a built-in fallback for \(name).") }
            var id = row.id
            if !reserved.contains(id) {
                let base = slug.utf8.count <= 120 ? slug : PercussionHit.identifier(for: String(slug.prefix(28)))
                id = base
                var suffix = 2
                while used.contains(id) {
                    id = "\(base)-\(suffix)"
                    suffix += 1
                }
                used.insert(id)
            }
            return PercussionHit(id: id, name: name, pitch: pitch, fallback: fallback,
                                 position: row.position, head: row.head)
        }
        var candidate = sound
        candidate.percussionMap = hits.isEmpty ? nil : hits
        try candidate.validate()
        return candidate
    }
}

extension SoundPreset {
    var canDefinePercussion: Bool {
        instrument?.state != nil && !isDrumKit && !isBBCDrumKit
    }
}

struct PercussionMapEditor: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var workspace: Workspace
    @StateObject private var audition = PercussionAudition()
    @State private var draft: PercussionMapDraft
    @State private var selection: String?
    @FocusState private var focus: Field?
    private let sound: SoundPreset
    private let apply: ([PercussionHit]?) -> Void

    private enum Field { case name, key, fallback }

    init(sound: SoundPreset, apply: @escaping ([PercussionHit]?) -> Void) {
        self.sound = sound
        self.apply = apply
        let map = PercussionMapDraft(sound)
        _draft = State(initialValue: map)
        _selection = State(initialValue: map.rows.first?.id)
    }

    var body: some View {
        let result = Result { try draft.applying(to: sound) }
        let candidate = try? result.get()
        let changed = candidate?.percussionMap != sound.percussionMap
        return VStack(spacing: 0) {
            HStack {
                Text("Percussion Hits").font(.headline)
                Spacer()
                Text(sound.versionName).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }
            .padding(14)
            .background(Color.studioPanel)
            Divider()
            HStack(spacing: 0) {
                list
                Divider()
                if let index = draft.rows.firstIndex(where: { $0.id == selection }) {
                    let hit = candidate?.percussionMap?[index]
                    details(binding(for: draft.rows[index]), candidate: candidate, hit: hit)
                } else {
                    Text("No named hits. The whole instrument remains available.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Divider()
            HStack(spacing: 10) {
                feedback(result)
                Spacer(minLength: 4)
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply Changes") {
                    guard let candidate else { return }
                    apply(candidate.percussionMap)
                    dismiss()
                }
                .disabled(candidate == nil || !changed)
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .help("Apply to the instrument draft. ⌘Return")
            }
            .padding(.horizontal, 14)
            .frame(height: 56)
            .background(Color.studioPanel)
        }
        .frame(width: 734, height: 446)
        .background(Color.studioBase)
        .tint(.studioAccent)
        .preferredColorScheme(.dark)
        .onAppear { if sound.percussionMap == nil { focus = .name } }
        .onChange(of: selection) { _, _ in audition.stop() }
        .onChange(of: draft) { _, _ in audition.stop() }
        .onDisappear { audition.stop() }
    }

    @ViewBuilder
    private func feedback(_ result: Result<SoundPreset, Error>) -> some View {
        if case .failure(let problem) = result {
            message(problem.localizedDescription, warning: true)
        } else if !audition.problem.isEmpty {
            message(audition.problem, warning: true)
        } else if draft.rows.isEmpty {
            message("Applying removes the custom map from this instrument.", warning: true)
        } else {
            message("Save Instrument to make these hits available in Palettes.")
        }
    }

    private func message(_ text: String, warning: Bool = false) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(warning ? Color.studioLoop : Color.secondary)
            .lineLimit(2).help(text)
    }

    private var list: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                List(draft.rows, selection: $selection) { row in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.name.isEmpty ? "New hit" : row.name)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                            .help(row.name)
                        Text(row.key.isEmpty ? "Choose a key" : "Key \(row.key)")
                            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .browserRow(selected: row.id == selection)
                    .tag(row.id)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .accessibilityLabel("Percussion hits")
                .onChange(of: selection) { _, next in if let next { proxy.scrollTo(next) } }
            }
            Divider()
            HStack {
                Button("Add Hit", systemImage: "plus") {
                    let row = PercussionMapDraft.Row()
                    draft.rows.append(row)
                    selection = row.id
                    focus = .name
                }
                .disabled(draft.rows.count >= 128)
                Button("Remove Hit", systemImage: "minus") {
                    guard let index = draft.rows.firstIndex(where: { $0.id == selection }) else { return }
                    draft.rows.remove(at: index)
                    selection = draft.rows.indices.contains(index) ? draft.rows[index].id : draft.rows.last?.id
                }
                .disabled(selection == nil)
            }
            .controlSize(.small)
            .padding(10)
        }
        .frame(width: 218)
        .background(Color.studioPanel)
    }

    private func binding(for row: PercussionMapDraft.Row) -> Binding<PercussionMapDraft.Row> {
        Binding(get: { draft.rows.first { $0.id == row.id } ?? row }, set: { updated in
            guard let index = draft.rows.firstIndex(where: { $0.id == row.id }) else { return }
            draft.rows[index] = updated
        })
    }

    private func details(_ row: Binding<PercussionMapDraft.Row>, candidate: SoundPreset?,
                         hit: PercussionHit?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                field("Hit name") {
                    TextField("Hit name", text: row.name, prompt: Text("e.g. Steel Bell"))
                        .focused($focus, equals: .name)
                        .onSubmit { focus = .key }
                }
                field("Source key") {
                    TextField("Source key", text: row.key, prompt: Text("0–127"))
                        .focused($focus, equals: .key)
                        .onSubmit { focus = .fallback }
                }
                .frame(width: 88)
            }
            HStack(alignment: .bottom) {
                field("Built-in fallback") {
                    Picker("Built-in fallback", selection: row.fallback) {
                        Text("Choose a drum…").tag(Int?.none)
                        ForEach(DrumKit.pitches, id: \.self) { pitch in
                            Text("\(DrumKit.hit(pitch) ?? "Drum") · \(pitch)").tag(Int?.some(pitch))
                        }
                    }
                    .focused($focus, equals: .fallback)
                }
                Button(sound.instrument?.bypass == true ? "Audition Fallback" : "Audition", systemImage: "speaker.wave.2") {
                    if let hit, let candidate { audition.play(hit, on: candidate, in: workspace) }
                }
                .disabled(hit == nil || audition.isLoading || workspace.isLoading || workspace.isPlaying)
            }
            Divider()
            HStack(alignment: .top, spacing: 12) {
                field("Shared staff position") {
                    Picker("Shared staff position", selection: row.position) {
                        ForEach(PercussionHit.positionRange.reversed(), id: \.self) { step in
                            Text(PercussionHit.positionName(step)).tag(step)
                        }
                    }
                }
                field("Notehead") {
                    Picker("Notehead", selection: row.head) {
                        ForEach(PercussionHead.allCases, id: \.self) { head in
                            Text(head.rawValue.capitalized).tag(head)
                        }
                    }
                }
            }
            let example = row.wrappedValue.preview
            PercussionStaffPreview(hits: [example], selectedID: example.id, separate: false,
                                   showSharedPosition: true) { _ in }
                .frame(height: 112)
        }
        .labelsHidden()
        .textFieldStyle(.roundedBorder)
        .controlSize(.small)
        .padding(.horizontal, 16)
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12, weight: .medium))
            content().accessibilityLabel(title)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
