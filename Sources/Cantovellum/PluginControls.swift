import Orchestra
import ScoreCore
import SwiftUI

private enum Catalog {
    static let units = AUHost.available()
    static let instruments = units.filter { $0.type == "aumu" }
    static let effects = units.filter { $0.type == "aufx" || $0.type == "aumf" }
    static let families = stride(from: 0, to: Instrument.all.count, by: 8).map { index in
        Array(Instrument.all[index...].prefix(8))
    }
}

private extension Plugin {
    var shortName: String { name.components(separatedBy: ": ").last ?? name }

    func matches(_ other: Plugin?) -> Bool {
        type == other?.type && subtype == other?.subtype && manufacturer == other?.manufacturer
    }
}

private struct UnitChoices: View {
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
        Group {
            if let plugin = track.instrument {
                PluginRow(track: track, plugin: plugin, index: nil) { choices }
            } else {
                let instrument = Instrument.lookup(track.program)
                Menu {
                    choices
                } label: {
                    Label(instrument.name, systemImage: "pianokeys")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.visible)
                .lineLimit(1)
                .padding(.horizontal, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 24)
                .background(Color.studioAccent.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(Color.studioAccent)
                .help("Change instrument • \(instrument.name)")
            }
        }
        .font(.system(size: 12, weight: .medium))
    }

    @ViewBuilder private var choices: some View {
        Section("Audio Units") {
            UnitChoices(choices: Catalog.instruments, selected: track.instrument) { plugin in
                if plugin.matches(track.instrument) {
                    workspace.editPlugin(in: track)
                } else {
                    workspace.changePlugins(on: track.id, "Change Instrument") { $0.instrument = plugin }
                }
            }
        }
        Section("General MIDI") {
            ForEach(Catalog.families.indices, id: \.self) { index in
                let family = Catalog.families[index]
                Menu(family[0].family) {
                    ForEach(family) { item in
                        Button {
                            workspace.changePlugins(on: track.id, "Change Instrument") {
                                if $0.name == Instrument.lookup($0.program).name { $0.name = item.name }
                                if $0.clef == Instrument.lookup($0.program).clef { $0.clef = item.clef }
                                $0.program = item.program
                                $0.instrument = nil
                            }
                        } label: {
                            if track.instrument == nil && item.program == track.program {
                                Label(item.name, systemImage: "checkmark")
                            } else {
                                Text(item.name)
                            }
                        }
                    }
                }
            }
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
        HStack(spacing: 0) {
            Button {
                workspace.changePlugins(on: track.id, "Toggle Bypass") {
                    if let index {
                        $0.effects[index].bypass.toggle()
                    } else {
                        $0.instrument?.bypass.toggle()
                    }
                }
            } label: {
                Image(systemName: "power").font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .help(plugin.bypass ? "Enable \(plugin.name)" : "Bypass \(plugin.name)")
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
            Menu {
                Button("Edit \(plugin.shortName)…") {
                    workspace.editPlugin(in: track, effectIndex: index)
                }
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
