import Orchestra
import ScoreCore
import SwiftUI

enum Catalog {
    static let units = AUHost.available()
    static let instruments = units.filter { $0.type == "aumu" }
    static let effects = units.filter { $0.type == "aufx" || $0.type == "aumf" }
    static let families = stride(from: 0, to: Instrument.all.count, by: 8).map { index in
        Array(Instrument.all[index...].prefix(8))
    }
}

extension Plugin {
    var shortName: String { name.components(separatedBy: ": ").last ?? name }

    func matches(_ other: Plugin?) -> Bool {
        type == other?.type && subtype == other?.subtype && manufacturer == other?.manufacturer
    }
}

struct UnitChoices: View {
    let choices: [Plugin]
    let selected: Plugin?
    let choose: (Plugin) -> Void

    var body: some View {
        ForEach(choices.indices, id: \.self) { index in
            let plugin = choices[index]
            Button {
                choose(plugin)
            } label: {
                if plugin.matches(selected) {
                    Label(plugin.name, systemImage: "checkmark")
                } else {
                    Text(plugin.name)
                }
            }
        }
    }
}

struct InstrumentSlot: View {
    @EnvironmentObject private var workspace: Workspace
    let track: Track

    var body: some View {
        let written = Instrument.lookup(track.program)
        Menu {
            ForEach(Catalog.families.indices, id: \.self) { index in
                let family = Catalog.families[index]
                Menu(family[0].family) {
                    ForEach(family) { item in
                        Button {
                            workspace.changeInstrument(item, on: track)
                        } label: {
                            if item.program == track.program {
                                Label(item.name, systemImage: "checkmark")
                            } else {
                                Text(item.name)
                            }
                        }
                    }
                }
            }
        } label: {
            Text(written.name).lineLimit(1)
        }
        .accessibilityLabel("Written instrument")
        .accessibilityValue(written.name)
        .help("Written instrument • \(written.name)")
    }
}

struct SoundPicker: View {
    @EnvironmentObject private var workspace: Workspace
    let track: Track

    var body: some View {
        SoundMenu(track: track, store: workspace.sounds)
    }
}

private struct SoundMenu: View {
    @EnvironmentObject private var workspace: Workspace
    let track: Track
    @ObservedObject var store: SoundStore
    @State private var comparing: SoundPreset?

    var body: some View {
        let sound = track.currentSound
        let preferred = store.library.defaultSound(for: track.program)
        let bypass = track.instrument?.bypass == true
        Menu {
            Section("Sounds for \(Instrument.lookup(track.program).name)") {
                let builtIn = SoundPreset.builtIn(program: track.program)
                let choices = [builtIn] + store.library.sounds(for: track.program).filter { $0.id != builtIn.id }
                ForEach(choices, id: \.id) { choice in
                    Button {
                        if choice.replacesVersion(on: track) { comparing = choice }
                        else { workspace.useSound(choice, on: track.id) }
                    } label: {
                        let title = choice.versionName + (choice.id == preferred.id ? "  ★" : "")
                        if choice == sound {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title + (choice.unavailable ? " (missing)" : ""))
                        }
                    }
                    .disabled(choice.unavailable)
                }
            }
            Divider()
            Button("Sound Library…") { workspace.editSound(trackID: track.id) }
            if let plugin = track.instrument {
                Button("Edit \(plugin.shortName)…") { workspace.editPlugin(in: track) }
                    .disabled(sound.unavailable)
                Button(bypass ? "Restore \(sound.name)" : "Use Built-in Temporarily") {
                    workspace.toggleSoundBypass(track.id)
                }
                .disabled(bypass && sound.unavailable)
            }
        } label: {
            Text(bypass ? "Built-in · \(sound.name) bypassed" : sound.versionName)
                .lineLimit(1)
        }
        .accessibilityLabel("Playback sound")
        .accessibilityValue(sound.versionName)
        .help("Playback sound • \(sound.versionName)")
        .sheet(item: $comparing) { sound in
            SoundVersionSheet(workspace: workspace, sound: sound, preferredPart: track.id)
        }
    }
}

struct SoundInspector: View {
    @EnvironmentObject private var workspace: Workspace
    let track: Track

    var body: some View {
        let sound = track.currentSound
        let note = workspace.selectedNotes.first
        let mark = note?.articulation ?? .normal
        let row = sound.mapping(for: mark)
        let bypass = track.instrument?.bypass == true
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Instrument").foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
                InstrumentSlot(track: track)
            }
            HStack {
                Text("Sound").foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
                SoundPicker(track: track)
            }
            if let plugin = track.instrument {
                PluginRow(track: track, plugin: plugin, index: nil) {
                    Button("Sound Library…") { workspace.editSound(trackID: track.id) }
                }
            }
            Button {
                workspace.editSound(trackID: track.id, mark: mark)
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "waveform")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sound Library").fontWeight(.semibold)
                        if sound.unavailable {
                            Text(bypass ? "Missing plug-in · Using built-in" : "Missing plug-in").foregroundStyle(Color.studioLoop)
                        } else if bypass {
                            Text("Using built-in temporarily")
                        } else if note == nil {
                            Text("Configure articulation map")
                        } else {
                            Text("\(mark.rawValue.capitalized) → \(row.technique)")
                                .lineLimit(2)
                            if row.trigger.kind == .unverified || row.match != .exact {
                                Text(row.trigger.kind == .unverified ? "Unverified trigger" : row.match.title)
                                    .foregroundStyle(Color.studioLoop)
                            }
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 11))
                .padding(8)
                .background(Color.studioAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.studioAccent)
            .help("Configure sounds and map written markings to playback")
        }
    }
}

struct InsertSlots: View {
    @EnvironmentObject private var workspace: Workspace
    let track: Track

    var body: some View {
        VStack(spacing: 3) {
            ForEach(track.effects.indices, id: \.self) { index in
                PluginRow(track: track, plugin: track.effects[index], index: index) {
                    Button("Move Up") { move(index, -1) }.disabled(index == 0)
                    Button("Move Down") { move(index, 1) }.disabled(index + 1 >= track.effects.count)
                    Divider()
                    Button("Remove Effect", role: .destructive) {
                        workspace.changePlugins(on: track.id, "Remove Effect") {
                            $0.effects.remove(at: index)
                        }
                    }
                }
            }
            Menu {
                UnitChoices(choices: Catalog.effects, selected: nil) { plugin in
                    workspace.editTrack(track.id, "Add Effect") { $0.effects.append(plugin) }
                }
            } label: {
                Label("Add Effect", systemImage: "plus")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.visible)
            .tint(.secondary)
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 24)
            .background(Color.studioBase.opacity(0.74), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.studioLine))
            .help("Add an Audio Unit insert")
        }
        .font(.system(size: 12))
    }

    private func move(_ index: Int, _ direction: Int) {
        workspace.changePlugins(on: track.id, "Move Effect") {
            $0.effects.swapAt(index, index + direction)
        }
    }
}

private struct PluginRow<Choices: View>: View {
    @EnvironmentObject private var workspace: Workspace
    let track: Track
    let plugin: Plugin
    let index: Int?
    @ViewBuilder let choices: () -> Choices
    private var tint: Color { plugin.bypass ? .secondary : index == nil ? .studioAccent : .mint }

    var body: some View {
        let unavailable = !Catalog.units.contains { $0.matches(plugin) }
        HStack(spacing: 0) {
            Button {
                if let index {
                    workspace.changePlugins(on: track.id, "Toggle Bypass") {
                        $0.effects[index].bypass.toggle()
                    }
                } else {
                    workspace.toggleSoundBypass(track.id)
                }
            } label: {
                Image(systemName: "power").font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .disabled(plugin.bypass && unavailable)
            .help(plugin.bypass && unavailable ? "Plug-in unavailable" : plugin.bypass ? "Enable \(plugin.name)" : "Bypass \(plugin.name)")
            Button {
                workspace.editPlugin(in: track, effectIndex: index)
            } label: {
                Text(plugin.shortName)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 24)
                    .contentShape(Rectangle())
            }
            .help("Edit \(plugin.name)")
            .disabled(unavailable)
            Menu {
                Button("Edit \(plugin.shortName)…") {
                    workspace.editPlugin(in: track, effectIndex: index)
                }
                .disabled(unavailable)
                Divider()
                choices()
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    .frame(width: 22, height: 24)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(index == nil ? "Change instrument" : "Manage effect")
        }
        .foregroundStyle(tint)
        .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
        .buttonStyle(.plain)
    }
}
