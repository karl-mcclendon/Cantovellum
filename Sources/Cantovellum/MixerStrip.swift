import Orchestra
import ScoreCore
import SwiftUI

struct ChannelStrip: View {
    @EnvironmentObject private var workspace: Workspace
    let part: MixerPart
    let compact: Bool
    let solo: Bool
    @State private var showSends = false
    private var track: Track { part.track }

    var body: some View {
        let selected = workspace.selectedTrackID == part.id
        MixerStrip(track: track, number: part.number, color: part.family.color, compact: compact,
                   selected: selected, silenced: track.mute || (solo && !track.solo),
                   select: { workspace.selectTrack(part.id) }) {
            HStack(spacing: 0) {
                let target = MixLevel.pan(part.id)
                MixerDial(title: "Pan", label: "Pan of \(track.name)", value: track.pan * 100,
                          scale: .pan, stripCompact: compact,
                          preview: { workspace.adjust(target, to: $0 / 100, preview: true) }) {
                    workspace.adjust(target, to: $0 / 100)
                }
                if let index = workspace.mixerAuxIndex {
                    let aux = workspace.score.auxes[index]
                    let send = MixLevel.send(part.id, aux.id)
                    let others = workspace.score.auxes.filter { $0.id != aux.id && track.send(to: $0.id) > 0 }
                    MixerDial(title: "A\(index + 1)", label: "Send \(track.name) to \(aux.name)",
                              value: track.send(to: aux.id), scale: .send, stripCompact: compact,
                              otherSends: others.count, showSends: { showSends = true },
                              preview: { workspace.adjust(send, to: $0, preview: true) }) {
                        workspace.adjust(send, to: $0)
                    }
                    .id(aux.id)
                }
            }
            .popover(isPresented: $showSends) {
                PartSends(trackID: part.id)
            }
        } actions: {
            Button("Show Part Inspector") {
                workspace.selectTrack(part.id)
                workspace.showInspector = true
            }
            Button("All Sends…") { showSends = true }.disabled(workspace.score.auxes.isEmpty)
            Button("Configure Part Sound…") { workspace.editSound(trackID: part.id) }
            Button("Bounce Part…") { workspace.export(.audio, part: track) }.disabled(workspace.renderJob != nil)
            Divider()
            Button("Rename Part…") { workspace.renameTrack(track) }
            Button("Duplicate Part") { workspace.duplicateTrack(part.id) }
            Button("Move Left") { move(-1) }.disabled(part.index == 0)
            Button("Move Right") { move(1) }.disabled(part.index + 1 == workspace.score.tracks.count)
            Divider()
            Button("Remove Part…", role: .destructive) { workspace.requestTrackRemoval(part.id) }
        }
        .contentShape(Rectangle())
        .onTapGesture { workspace.selectTrack(part.id) }
    }

    private func move(_ delta: Int) {
        guard let index = workspace.score.tracks.firstIndex(where: { $0.id == part.id }),
              workspace.score.tracks.indices.contains(index + delta) else { return }
        workspace.edit("Move Part") { $0.tracks.swapAt(index, index + delta) }
    }
}

private struct PartSends: View {
    @EnvironmentObject private var workspace: Workspace
    let trackID: String

    var body: some View {
        if let track = workspace.score.tracks.first(where: { $0.id == trackID }) {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(track.name) • Sends").font(.headline).lineLimit(1)
                ChannelSends(track: track)
            }
            .padding(14)
            .frame(width: 288)
        }
    }
}

struct MixerStrip<Controls: View, Actions: View>: View {
    @EnvironmentObject private var workspace: Workspace
    let track: Track
    var aux: AuxChannel?
    let number: String
    let color: Color
    let compact: Bool
    let selected: Bool
    let silenced: Bool
    let select: () -> Void
    @ViewBuilder let controls: () -> Controls
    @ViewBuilder let actions: () -> Actions
    @State private var showFX = false

    var body: some View {
        VStack(spacing: 0) {
            color.frame(height: 2)
            header
                .padding(.horizontal, 10)
                .frame(height: compact ? 47 : 60)
            divider
            controls()
                .frame(height: compact ? 70 : 96)
            divider
            ChannelFader(target: aux.map { .gain($0.id) } ?? .volume(track.id), name: track.name,
                         meterID: track.id, level: aux?.volume ?? track.volume, limit: aux == nil ? 1 : 2,
                         compact: compact, silenced: silenced)
            Group {
                if let aux { ChannelSwitches(aux: aux) }
                else { ChannelSwitches(track: track) }
            }
            .padding(.top, compact ? 7 : 10)
            .padding(.bottom, compact ? 8 : 13)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(aux != nil ? Color.mixerReturn : selected ? .mixerSelected : .mixerStrip)
        .overlay(alignment: .trailing) { Color.mixerRail.frame(width: 1) }
        .overlay(alignment: .leading) {
            if selected { Color.mixerPan.frame(width: 2) }
        }
        .controlSize(.small)
    }

    private var divider: some View { Color.white.opacity(0.08).frame(height: 1) }

    private var header: some View {
        VStack(alignment: .leading, spacing: compact ? 0 : 3) {
            HStack(spacing: 5) {
                Text(number).font(.system(size: 11, weight: .bold).monospacedDigit()).foregroundStyle(color)
                Spacer(minLength: 0)
                Button { showFX = true } label: {
                    Text(track.effects.isEmpty ? "FX" : "FX \(track.effects.count)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(track.effects.isEmpty ? Color.mixerLabel : Color.mixerSend)
                        .lineLimit(1)
                        .frame(minWidth: 22, minHeight: 21)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Edit effects on \(track.name)")
                .accessibilityLabel("Effects for \(track.name)")
                .accessibilityValue("\(track.effects.count) effects")
                .popover(isPresented: $showFX) { ChannelEffects(id: track.id) }
                Menu {
                    actions()
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.mixerLabel)
                        .frame(width: 16, height: 20)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .tint(.mixerLabel)
                .fixedSize()
                .help("Manage \(track.name)")
                .accessibilityLabel("Manage \(track.name)")
            }
            .frame(height: 21)
            Button(action: select) {
                Text(track.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(aux == nil ? "Select \(track.name)" : "Edit \(track.name)")
        }
    }
}

private struct ChannelEffects: View {
    @EnvironmentObject private var workspace: Workspace
    let id: String

    var body: some View {
        if let part = workspace.score.tracks.first(where: { $0.id == id }) ??
            workspace.score.auxes.first(where: { $0.effectTrackID == id })?.effectTrack {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(part.name) • Audio FX").font(.headline).lineLimit(1)
                ScrollView {
                    InsertSlots(track: part)
                }
                .frame(height: min(300, 24 + CGFloat(part.effects.count) * 27))
            }
            .controlSize(.small)
            .padding(14)
            .frame(width: 288)
        }
    }
}

struct ChannelSwitches: View {
    @EnvironmentObject private var workspace: Workspace
    let track: Track?
    let aux: AuxChannel?

    init(track: Track) {
        self.track = track
        aux = nil
    }

    init(aux: AuxChannel) {
        self.aux = aux
        track = nil
    }

    var body: some View {
        HStack(spacing: 6) {
            toggle("Mute", \.mute, \.mute, .studioAccent)
            toggle("Solo", \.solo, \.solo, .studioLoop)
        }
    }

    private func toggle(_ title: String, _ partPath: WritableKeyPath<Track, Bool>,
                        _ auxPath: WritableKeyPath<AuxChannel, Bool>, _ color: Color) -> some View {
        let active = track?[keyPath: partPath] ?? aux?[keyPath: auxPath] ?? false
        let name = track?.name ?? aux?.name ?? ""
        return Button {
            if let track {
                workspace.editTrack(track.id, "\(title) Part") { $0[keyPath: partPath].toggle() }
            } else if let aux {
                workspace.editAux(aux.id, "\(title) Aux") { $0[keyPath: auxPath].toggle() }
            }
        } label: {
            Text(String(title.prefix(1)))
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(active ? Color.studioBase : .white.opacity(0.78))
                .frame(width: 34, height: 24)
                .background(active ? color : Color.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.studioLine))
        }
        .buttonStyle(.plain)
        .help("\(title) \(name)")
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityLabel("\(title) \(name)")
        .accessibilityValue(active ? "On" : "Off")
    }
}
