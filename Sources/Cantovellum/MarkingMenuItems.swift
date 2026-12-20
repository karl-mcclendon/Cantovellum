import ScoreCore
import SwiftUI

struct MarkingChoices {
    struct Group: Identifiable {
        let id: String
        let marks: [Articulation]
    }

    let common: [Articulation]
    let patch: [Articulation]
    let groups: [Group]

    var staffPages: [[Articulation]] {
        let more = patch + groups.flatMap(\.marks)
        return [common] + stride(from: 0, to: more.count, by: 6).map { Array(more.dropFirst($0).prefix(6)) }
    }

    init(sound: SoundPreset?, suggested: Articulation? = nil) {
        let preferred = Set((sound?.techniques.compactMap(\.suggestedMark) ?? []) + (sound?.mappings.map(\.written) ?? []))
        common = ArticulationGroup.common.marks.filter { $0 != suggested }
        patch = Articulation.allCases.filter { $0 != suggested && !$0.isLegacy && preferred.contains($0) }
        groups = ArticulationGroup.allCases.compactMap { group in
            guard group != .common else { return nil }
            let rest = group.marks.filter { $0 != suggested && !preferred.contains($0) }
            return rest.isEmpty ? nil : Group(id: group.rawValue, marks: rest)
        }
    }
}

extension SoundPreset {
    func hasRule(for written: Articulation) -> Bool {
        mapping(for: written) != Self.builtIn(program: program).mapping(for: written)
    }

    func assignmentLabel(for written: Articulation) -> String {
        guard hasRule(for: written) else { return written.title }
        return "\(written.title)  →  \(mapping(for: written).technique)"
    }
}

struct MarkingMenuItems: View {
    let sound: SoundPreset?
    let selected: [Articulation]
    var normalTitle: String = "Normal"
    var assigning: PatchTechnique?
    let choose: (Articulation) -> Void

    var body: some View {
        let suggested = assigning?.suggestedMark
        let choices = MarkingChoices(sound: sound, suggested: suggested)
        if let suggested {
            Section("Suggested") { choice(suggested) }
        }
        ForEach(choices.common, id: \.self) { choice($0) }
        if !choices.patch.isEmpty {
            Divider()
            if choices.patch.count <= 6 {
                Section("On This Instrument") {
                    ForEach(choices.patch, id: \.self) { choice($0) }
                }
            } else {
                Menu("On This Instrument") {
                    ForEach(choices.patch, id: \.self) { choice($0) }
                }
            }
        }
        if !choices.groups.isEmpty {
            Divider()
            ForEach(choices.groups) { group in
                Menu(group.id) {
                    ForEach(group.marks, id: \.self) { choice($0) }
                }
            }
        }
    }

    private func choice(_ mark: Articulation) -> some View {
        let checked = selected.contains(mark)
        let title = assigning != nil ? sound?.assignmentLabel(for: mark) ?? mark.title :
            mark == .normal ? normalTitle : mark.title
        return Button {
            choose(mark)
        } label: {
            if checked {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
        .disabled(checked && assigning != nil)
    }
}
