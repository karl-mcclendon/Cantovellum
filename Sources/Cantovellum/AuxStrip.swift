import ScoreCore
import SwiftUI

struct AuxStrip: View {
    @EnvironmentObject private var workspace: Workspace
    let aux: AuxChannel
    let index: Int
    let compact: Bool
    @State private var editing = false

    var body: some View {
        let silenced = aux.mute || (!aux.solo && workspace.score.auxes.contains(where: \.solo))
        MixerStrip(track: aux.effectTrack, aux: aux, number: "A\(index + 1)", color: .mixerSend, compact: compact,
                   selected: false, silenced: silenced, select: { editing = true }) {
            VStack(spacing: compact ? 3 : 7) {
                if aux.space != nil {
                    readout("Pre-delay", "\(Int(aux.preDelay.rounded())) ms")
                    readout("Decay", "\(Int((aux.decay * 100).rounded()))%")
                } else {
                    Text("Effects Only").font(.system(size: 11)).foregroundStyle(Color.mixerLabel)
                }
                Button { editing = true } label: {
                    Label(aux.space == nil ? "Choose room" : "Edit room", systemImage: "slider.horizontal.3")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.mixerSend)
                        .frame(maxWidth: .infinity, minHeight: compact ? 22 : 25)
                        .background(Color.mixerSend.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .help(aux.customImpulse?.name ?? aux.space?.title ?? "Choose or import a room")
                .popover(isPresented: $editing) { RoomEditor(id: aux.id) }
            }
            .padding(.horizontal, 12)
        } actions: {
            Button("Return Settings…") { editing = true }
            Button("Move Earlier") { workspace.moveAux(aux.id, by: -1) }.disabled(index == 0)
            Button("Move Later") { workspace.moveAux(aux.id, by: 1) }.disabled(index + 1 == workspace.score.auxes.count)
            Divider()
            Button("Bounce Return…") { workspace.exportAux(aux) }
                .disabled(workspace.renderJob != nil)
            Divider()
            Button("Remove Aux", role: .destructive) { workspace.removeAux(aux.id) }
        }
    }

    private func readout(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Color.mixerLabel)
            Spacer(minLength: 2)
            Text(value).monospacedDigit()
        }
        .font(.system(size: 11, weight: .medium))
    }
}

struct RoomEditor: View {
    @EnvironmentObject private var workspace: Workspace
    let id: String

    var body: some View {
        if let aux = workspace.score.auxes.first(where: { $0.id == id }) {
            RoomControls(aux: aux)
                .padding(14)
                .frame(width: 304)
                .controlSize(.small)
        }
    }
}

private struct RoomControls: View {
    @EnvironmentObject private var workspace: Workspace
    let aux: AuxChannel

    var body: some View {
        VStack(spacing: 9) {
            HStack {
                Text("Return").font(.system(size: 11)).foregroundStyle(.secondary)
                    .frame(width: 54, alignment: .leading)
                InspectorValue(label: "Aux name", value: aux.name, name: true) { name in
                    guard !name.isEmpty, name.count <= 128 else {
                        workspace.showNotice("Enter an aux name of 1–128 characters.")
                        return
                    }
                    workspace.editAux(aux.id, "Rename Aux") { $0.name = name }
                }
                .help("Rename \(aux.name)")
            }
            spaceMenu
            if aux.space != nil {
                Divider()
                parameter("Pre-delay", \.preDelay, .linear(0...250), " ms")
                parameter("Decay", \.decay, .linear(25...200), "%", multiplier: 100)
                parameter("Low cut", \.lowCut, .logarithmic(20...2000), " Hz")
                parameter("High cut", \.highCut, .logarithmic(2000...20000), " Hz")
            }
        }
    }

    private var spaceMenu: some View {
        let name = aux.customImpulse?.name ?? aux.space?.title ?? "Effects Only"
        return HStack(spacing: 6) {
            Text("Space").font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: 54, alignment: .leading)
            Menu {
                space(nil)
                Divider()
                ForEach(ReverbSpace.allCases.filter { $0 != .custom }, id: \.self) { preset in
                    space(preset)
                }
                Divider()
                if let impulse = aux.customImpulse {
                    Label(impulse.name, systemImage: "checkmark")
                }
                Button("Import Impulse…") { workspace.importImpulse(for: aux) }
            } label: {
                Text(name).lineLimit(1)
            }
            .accessibilityLabel("Reverb space for \(aux.name)")
            .accessibilityValue(name)
            .help("\(name) • Select a space or import a WAV or AIFF impulse response")
        }
        .frame(height: 24)
    }

    private func space(_ preset: ReverbSpace?) -> some View {
        let label = preset?.title ?? "Effects Only"
        return Button {
            workspace.editAux(aux.id, "Change Space") { $0.space = preset }
        } label: {
            if aux.space == preset {
                Label(label, systemImage: "checkmark")
            } else {
                Text(label)
            }
        }
    }

    private func parameter(_ title: String, _ path: WritableKeyPath<AuxChannel, Double>,
                           _ scale: DialScale, _ unit: String, multiplier: Double = 1) -> some View {
        MixerDial(title: title, label: "\(aux.name) \(title)", value: aux[keyPath: path] * multiplier,
                  scale: scale, unit: unit) { number in
            workspace.editAux(aux.id, "Set \(title)") { $0[keyPath: path] = number / multiplier }
        }
    }
}
