import ScoreCore
import SwiftUI

struct SoundChange: Identifiable {
    let part: Track
    let lines: [String]
    let overrides: [String]
    var id: String { part.id }

    init(part: Track, target: SoundPreset) {
        self.part = part
        let old = part.currentSound
        overrides = (old.localPatch == true ? ["Patch"] : []) + (old.localMarks ?? []).map(\.title)
        var changes: [String] = []
        if old.name != target.name { changes.append("Name   \(old.name) → \(target.name)") }
        if old.patch != target.patch || old.instrument != target.instrument {
            let before = old.patch.isEmpty ? old.sourceName : old.patch
            let after = target.patch.isEmpty ? target.sourceName : target.patch
            changes.append(before == after ? "Patch settings changed" : "Patch   \(before) → \(after)")
        }
        if old.instrument?.bypass == true && target.instrument?.bypass != true {
            changes.append("Resumes plug-in playback.")
        }
        for mark in Articulation.allCases {
            let before = old.mapping(for: mark)
            let after = target.mapping(for: mark)
            if before == after { continue }
            var edits = [String]()
            if before.technique != after.technique { edits.append("\(before.technique) → \(after.technique)") }
            if before.match != after.match { edits.append("\(before.match.title) → \(after.match.title)") }
            if before.trigger != after.trigger { edits.append("\(Self.summary(before.trigger)) → \(Self.summary(after.trigger))") }
            if before.gate != after.gate {
                edits.append("length \((before.gate * 100).formatted())% → \((after.gate * 100).formatted())%")
            }
            if before.velocity != after.velocity { edits.append("velocity \(before.velocity) → \(after.velocity)") }
            if before.repeatTremolo != after.repeatTremolo { edits.append(after.repeatTremolo ? "repeat attacks" : "one attack") }
            changes.append(mark.title + "   " + edits.joined(separator: " · "))
        }
        lines = changes.isEmpty ? ["No playback changes."] : changes
    }

    static func comparison(_ tracks: [Track], target: SoundPreset) -> [SoundChange] {
        tracks.filter(target.replacesVersion).map { SoundChange(part: $0, target: target) }
    }

    private static func summary(_ trigger: SoundTrigger) -> String {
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
    @State private var problem = ""

    init(workspace: Workspace, sound: SoundPreset, preferredPart: String, didApply: @escaping () -> Void = {}) {
        self.workspace = workspace
        self.sound = sound
        self.didApply = didApply
        self.changes = SoundChange.comparison(workspace.score.tracks, target: sound)
        _selected = State(initialValue: changes.contains(where: { $0.id == preferredPart }) ? [preferredPart] : [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Review \(sound.versionName)", systemImage: "waveform")
                .font(.title3.weight(.semibold)).lineLimit(2)
            Text("Selected parts replace their current patch and map. Unchecked parts keep their versions.")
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
                        let parts = changes.filter { selected.contains($0.id) }.map(\.part)
                        if try workspace.updateSoundVersion(sound, parts: parts) {
                            didApply()
                            dismiss()
                        }
                    } catch { problem = error.localizedDescription }
                }
                .buttonStyle(.borderedProminent).disabled(selected.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 580, height: 428)
        .background(Color.studioPanel)
        .preferredColorScheme(.dark)
    }
}
