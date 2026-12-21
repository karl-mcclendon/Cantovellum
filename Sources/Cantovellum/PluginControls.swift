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

struct PartSoundControls: View {
    @EnvironmentObject private var workspace: Workspace
    let track: Track

    var body: some View {
        let sound = track.currentSound
        HStack(alignment: .firstTextBaseline) {
            Text("Instrument").foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
            Button {
                workspace.editSound(trackID: track.id)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(sound.versionName).lineLimit(1).truncationMode(.middle)
                        if track.instrument?.bypass == true {
                            Text("Using built-in temporarily").foregroundStyle(.secondary)
                        } else if sound.unavailable {
                            Label("Missing · \(track.fallbackName)", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(Color.studioLoop)
                        } else if track.instrument != nil {
                            Text(sound.sourceName).lineLimit(1).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.caption)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.studioAccent)
            .accessibilityLabel("Instrument Setup for \(track.name)")
            .accessibilityValue(sound.versionName)
            .help("Open \(sound.versionName) in Instrument Setup")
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
                    workspace.editPluginTrack(track.id, "Add Effect") { $0.effects.append(plugin) }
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
    let index: Int
    @ViewBuilder let choices: () -> Choices
    private var tint: Color { plugin.bypass ? .secondary : .mint }

    var body: some View {
        let unavailable = !Catalog.units.contains { $0.matches(plugin) }
        HStack(spacing: 0) {
            Button {
                workspace.changePlugins(on: track.id, "Toggle Bypass") {
                    $0.effects[index].bypass.toggle()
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
            .accessibilityLabel("Effect actions")
            .help("Manage effect")
        }
        .foregroundStyle(tint)
        .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
        .buttonStyle(.plain)
    }
}
