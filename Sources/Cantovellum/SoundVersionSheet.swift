import ScoreCore
import SwiftUI

extension ArticulationMapping {
    func changes(to next: Self) -> String {
        var edits = [String]()
        if technique != next.technique { edits.append("\(technique) → \(next.technique)") }
        if match != next.match { edits.append("\(match.title) → \(next.match.title)") }
        if trigger != next.trigger {
            edits.append("\(SoundChange.summary(trigger)) → \(SoundChange.summary(next.trigger))")
        }
        if gate != next.gate {
            edits.append("length \((gate * 100).formatted())% → \((next.gate * 100).formatted())%")
        }
        if velocity != next.velocity { edits.append("velocity \(velocity) → \(next.velocity)") }
        if repeatTremolo != next.repeatTremolo { edits.append(next.repeatTremolo ? "repeat attacks" : "one attack") }
        return edits.isEmpty ? "\(next.technique) · \(next.match.title)" : edits.joined(separator: " · ")
    }
}

struct SoundChange: Identifiable {
    let part: Track
    let lines: [String]
    let overrides: [String]
    let impacts: [OverrideImpact]
    let canUpdate: Bool
    var id: String { part.id }

    init(part: Track, target: SoundPreset) {
        self.part = part
        let old = part.currentSound
        overrides = (old.localPatch == true ? ["Patch"] : []) + (old.localMarks ?? []).map(\.title)
        var changes: [String] = []
        if old.name != target.name { changes.append("Name   \(old.name) → \(target.name)") }
        if part.percussion == nil, old.fallbackName != target.fallbackName {
            let label = target.instrument == nil ? "Built-in" : "Fallback"
            changes.append("\(label)   \(old.fallbackName) → \(target.fallbackName)")
        }
        if old.family != target.family || old.collection != target.collection {
            changes.append("Library family or collection changed.")
        }
        if old.partName != target.partName || old.preferredClef != target.preferredClef {
            changes.append("Suggestions for new parts changed. Existing names and clefs stay the same.")
        }
        if old.patch != target.patch || old.instrument != target.instrument {
            let before = old.patch.isEmpty ? old.sourceName : old.patch
            let after = target.patch.isEmpty ? target.sourceName : target.patch
            changes.append(before == after ? "Patch settings changed" : "Patch   \(before) → \(after)")
        }
        if old.instrument?.bypass == true && target.instrument?.bypass != true {
            changes.append("Resumes plug-in playback.")
        }
        var compatible = true
        if let hits = part.percussion {
            let catalog = target.percussionHits
            var remapped = false
            for hit in hits {
                guard let replacement = catalog.first(where: { $0.id == hit.id }) else {
                    changes.append("Missing hit   \(hit.name) · Keep this part on its current version.")
                    compatible = false
                    continue
                }
                var details = [String]()
                if hit.pitch != replacement.pitch { details.append("key \(hit.pitch) → \(replacement.pitch)") }
                if hit.fallback != replacement.fallback {
                    func drum(_ key: Int) -> String { "\(DrumKit.hit(key) ?? "Drum") (\(key))" }
                    details.append("fallback \(drum(hit.fallback)) → \(drum(replacement.fallback))")
                }
                let label = hit.name == replacement.name ? hit.name : "\(hit.name) → \(replacement.name)"
                if hit.name != replacement.name || !details.isEmpty {
                    changes.append(([label] + details).joined(separator: " · "))
                    remapped = true
                }
            }
            if remapped && compatible { changes.append("Written positions and noteheads stay the same.") }
        }
        canUpdate = compatible
        let previous = old.techniques
        let next = target.techniques
        for before in previous {
            guard let after = next.first(where: { $0.id == before.id }) else {
                changes.append("Remove articulation   \(before.name)")
                continue
            }
            if before.name != after.name {
                changes.append("Articulation   \(before.name) → \(after.name)")
            }
            if before.trigger != after.trigger {
                changes.append("\(after.name)   \(Self.summary(before.trigger)) → \(Self.summary(after.trigger))")
            }
        }
        for item in next where !previous.contains(where: { $0.id == item.id }) {
            changes.append("Add articulation   \(item.name) · \(Self.summary(item.trigger))")
        }
        impacts = OverrideImpact.groups(part: part, target: target)
        if !impacts.isEmpty { changes.append("Choose replacement articulations or use the written markings.") }
        for mark in Articulation.allCases {
            let before = old.mapping(for: mark)
            let after = target.mapping(for: mark)
            if before == after { continue }
            changes.append(mark.title + "   " + before.changes(to: after))
        }
        lines = changes.isEmpty ? ["No playback changes."] : changes
    }

    static func comparison(_ tracks: [Track], target: SoundPreset) -> [SoundChange] {
        tracks.filter(target.replacesVersion).map { SoundChange(part: $0, target: target) }
    }

    fileprivate static func summary(_ trigger: SoundTrigger) -> String {
        switch trigger.kind {
        case .none: return "No switch"
        case .unverified: return "Unverified"
        case .keyswitch: return "Key \(trigger.number), velocity \(trigger.value), \(trigger.leadTicks)t lead"
        case .controller: return "CC \(trigger.number) = \(trigger.value), \(trigger.leadTicks)t lead"
        }
    }
}

struct SoundVersionSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let workspace: Workspace
    private let sound: SoundPreset
    private let changes: [SoundChange]
    private let didApply: () -> Void
    @State private var selected: Set<String>
    @State private var decisions: [String: [String: OverrideChoice]]
    @State private var problem = ""

    init(workspace: Workspace, sound: SoundPreset, preferredPart: String, pending: [String: String?] = [:],
         didApply: @escaping () -> Void = {}) {
        self.workspace = workspace
        self.sound = sound
        self.didApply = didApply
        self.changes = SoundChange.comparison(workspace.score.tracks, target: sound)
        _selected = State(initialValue: changes.contains(where: { $0.id == preferredPart && $0.canUpdate }) ? [preferredPart] : [])
        let available = Set(sound.playableArticulations.map(\.id))
        _decisions = State(initialValue: [preferredPart: pending.mapValues { id in
            guard let id else { return .clear }
            return available.contains(id) ? .replace(id) : .choose
        }])
    }

    var body: some View {
        let checked = changes.filter { selected.contains($0.id) }
        let choices = sound.playableArticulations
        VStack(alignment: .leading, spacing: 14) {
            Label("Review \(sound.versionName)", systemImage: "waveform")
                .font(.title3.weight(.semibold)).lineLimit(2)
            Text("Update the instrument on the checked parts. Part names, notation and mix stay the same.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(changes) { change in
                        let part = change.part
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle(isOn: Binding(get: { selected.contains(part.id) }, set: { value in
                                if value { selected.insert(part.id) } else { selected.remove(part.id) }
                            })) {
                                Text("\(part.name)   ·   v\(part.currentSound.revision) → v\(sound.revision)").font(.headline)
                            }
                            .disabled(!change.canUpdate)
                            if !change.overrides.isEmpty {
                                Text("Local edits   " + change.overrides.joined(separator: ", "))
                                    .foregroundStyle(Color.studioLoop)
                                    .font(.system(size: 12)).padding(.leading, 20)
                            }
                            ForEach(change.lines.indices, id: \.self) { index in
                                Text(change.lines[index])
                                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                                    .padding(.leading, 20)
                            }
                            ForEach(change.impacts) { group in
                                OverrideDecision(group: group, score: workspace.score, choices: choices,
                                                 choice: decision(part: part.id, group: group.id))
                                    .padding(.leading, 20)
                                    .disabled(!selected.contains(part.id))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(selected.contains(part.id) ? Color.studioAccent.opacity(0.11) : .clear)
                        Divider()
                    }
                }
            }
            .background(Color.studioBase, in: RoundedRectangle(cornerRadius: 5))
            if !problem.isEmpty { Text(problem).foregroundStyle(Color.studioLoop) }
            HStack {
                Text("\(selected.count) of \(changes.count) selected").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Update Selected Parts") {
                    do {
                        guard workspace.sounds.libraryForReview()?.sounds.contains(sound) == true else {
                            throw ScoreError.invalid("The library changed. Select the latest instrument and review again.")
                        }
                        var replacements = [String: [String: String?]]()
                        for change in checked {
                            for group in change.impacts {
                                let choice = decisions[change.id]?[group.id] ?? .choose
                                group.resolve(choice, into: &replacements[change.id, default: [:]])
                            }
                        }
                        if try workspace.updateSoundVersion(sound, parts: checked.map(\.part), byPart: replacements) {
                            didApply()
                            dismiss()
                        }
                    } catch { problem = error.localizedDescription }
                }
                .buttonStyle(.borderedProminent)
                .disabled(selected.isEmpty || checked.contains { change in
                    change.impacts.contains { (decisions[change.id]?[$0.id] ?? .choose) == .choose }
                })
            }
        }
        .padding(20)
        .frame(width: 580, height: 428)
        .background(Color.studioPanel)
        .preferredColorScheme(.dark)
    }

    private func decision(part: String, group: String) -> Binding<OverrideChoice> {
        Binding(get: { decisions[part]?[group] ?? .choose }, set: { decisions[part, default: [:]][group] = $0 })
    }
}
