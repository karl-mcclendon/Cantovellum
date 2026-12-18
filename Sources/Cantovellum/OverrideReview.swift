import Orchestra
import ScoreCore
import SwiftUI

extension SoundPreset {
    var playableArticulations: [PatchTechnique] {
        let reset = techniqueReset.trigger
        return techniques.filter { canPlay($0.trigger, reset: reset) }
    }
}

struct OverrideImpact: Identifiable {
    let id: String
    let name: String
    let notes: [Note]
    let continuations: [Note]

    static func groups(part: Track, target: SoundPreset, pending: [String: String?] = [:],
                       from source: SoundPreset? = nil) -> [Self] {
        guard part.notes.contains(where: { $0.playbackTechnique != nil }) else { return [] }
        let prior = source ?? part.currentSound
        let available = Set(target.playableArticulations.map(\.id))
        let retained = Set(target.techniques.map(\.id))
        let existing = prior.techniques
        let removed = Set(existing.map(\.id)).subtracting(retained)
        let lost = Set(prior.playableArticulations.map(\.id)).subtracting(available)
        var grouped: [String: [Note]] = [:]
        for note in part.notes {
            guard let original = note.playbackTechnique, let id = pending[original] ?? original,
                  removed.contains(id) || lost.contains(id) || (original != id && !available.contains(id)) else { continue }
            grouped[id, default: []].append(note)
        }
        guard !grouped.isEmpty else { return [] }
        let controllers = part.articulationControllerIDs
        return grouped.map { id, notes in
            let name = existing.first { $0.id == id }?.name ?? notes.first?.playbackTechniqueName ?? id
            let ordered = notes.sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
            return Self(id: id, name: name, notes: ordered, continuations: ordered.filter { controllers[$0.id] != nil })
        }.sorted { ($0.notes[0].start, $0.name) < ($1.notes[0].start, $1.name) }
    }

    var summary: String { "\(name) · \(notes.count) \(notes.count == 1 ? "note" : "notes")" }

    func locations(in score: Score, limit: Int = .max) -> [String] {
        notes.prefix(limit).map(score.noteLocation)
    }

    func resolve(_ choice: OverrideChoice, into pending: inout [String: String?]) {
        for note in notes {
            guard let original = note.playbackTechnique else { continue }
            switch choice {
            case .choose, .keep: break
            case .clear: pending.updateValue(nil, forKey: original)
            case let .replace(next):
                if original == next { pending.removeValue(forKey: original) }
                else { pending[original] = next }
            }
        }
    }
}

enum OverrideChoice: Hashable {
    case choose, keep, clear, replace(String)
}

struct OverrideDecision: View {
    let group: OverrideImpact
    let score: Score
    let choices: [PatchTechnique]
    var allowKeep = true
    @Binding var choice: OverrideChoice
    @State private var expanded = false

    var body: some View {
        let count = group.notes.count
        VStack(alignment: .leading, spacing: 6) {
            Text(group.summary).fontWeight(.semibold).foregroundStyle(Color.studioLoop)
            Text(group.locations(in: score, limit: 3).joined(separator: "   •   "))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if count > 3 {
                DisclosureGroup("More locations (\(count - 3))", isExpanded: $expanded) {
                    if expanded {
                        LazyVStack(alignment: .leading) {
                            ForEach(3..<count, id: \.self) { index in Text(score.noteLocation(group.notes[index])) }
                        }
                    }
                }
            }
            if let first = group.continuations.first {
                Text("Inactive tied notes · \(group.continuations.count), starting at \(score.noteLocation(first)). To reassign other notes, cancel and use Clear Inactive Override on the tied notes first.")
                    .foregroundStyle(Color.studioLoop).fixedSize(horizontal: false, vertical: true)
            }
            Picker("Playback", selection: $choice) {
                Text("Choose playback…").tag(OverrideChoice.choose)
                Text("As written · clear overrides").tag(OverrideChoice.clear)
                if allowKeep { Text("Keep unavailable · use written markings").tag(OverrideChoice.keep) }
                if group.continuations.isEmpty && !choices.isEmpty {
                    Divider()
                    ForEach(choices) { item in Text(item.name).tag(OverrideChoice.replace(item.id)) }
                }
            }
            .labelsHidden()
            .accessibilityLabel("Playback for \(group.name)")
        }
        .font(.system(size: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct OverrideReview: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let action: String
    let part: Track
    let target: SoundPreset
    let score: Score
    var pending: [String: String?] = [:]
    var source: SoundPreset?
    var detail: String?
    let apply: ([String: String?]) throws -> Bool
    @State private var decisions: [String: OverrideChoice] = [:]
    @State private var problem = ""

    var body: some View {
        let groups = OverrideImpact.groups(part: part, target: target, pending: pending, from: source)
        let choices = target.playableArticulations
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            if let detail { Text(detail).foregroundStyle(.secondary) }
            Text("These note overrides will become unavailable on \(part.name).")
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(groups) { group in
                        let allowKeep = source == nil && group.notes.allSatisfy { $0.playbackTechnique == group.id }
                        OverrideDecision(group: group, score: score, choices: choices, allowKeep: allowKeep,
                                         choice: Binding(get: { decisions[group.id] ?? .choose },
                                                         set: { decisions[group.id] = $0 }))
                        Divider()
                    }
                }
            }
            .frame(height: groups.count == 1 && groups[0].notes.count <= 3 && groups[0].continuations.isEmpty ? 100 : 220)
            if !problem.isEmpty { Text(problem).foregroundStyle(Color.studioLoop) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action) {
                    var result = pending
                    for group in groups { group.resolve(decisions[group.id] ?? .choose, into: &result) }
                    do {
                        if try apply(result) { dismiss() }
                    } catch { problem = error.localizedDescription }
                }
                .buttonStyle(.borderedProminent)
                .disabled(groups.contains { decisions[$0.id, default: .choose] == .choose })
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 460)
        .background(Color.studioPanel)
        .preferredColorScheme(.dark)
    }
}
