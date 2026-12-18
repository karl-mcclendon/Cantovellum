import AppKit
import Orchestra
import ScoreCore
import UniformTypeIdentifiers

enum MixLevel {
    case volume(String)
    case pan(String)
    case send(String, String)
    case gain(String)

    var title: String {
        switch self {
        case .volume: return "Volume"
        case .pan: return "Pan"
        case .send: return "Send"
        case .gain: return "Return Level"
        }
    }

    func apply(_ value: Double, to score: inout Score) {
        switch self {
        case let .volume(id):
            guard let index = score.tracks.firstIndex(where: { $0.id == id }) else { return }
            score.tracks[index].volume = value
        case let .pan(id):
            guard let index = score.tracks.firstIndex(where: { $0.id == id }) else { return }
            score.tracks[index].pan = value
        case let .send(part, aux):
            guard let index = score.tracks.firstIndex(where: { $0.id == part }),
                  score.auxes.contains(where: { $0.id == aux }) else { return }
            score.tracks[index].setSend(value, to: aux)
        case let .gain(id):
            guard let index = score.auxes.firstIndex(where: { $0.id == id }) else { return }
            score.auxes[index].volume = value
        }
    }
}

extension Workspace {
    var mixerAuxIndex: Int? {
        score.auxes.firstIndex { $0.id == mixerAuxID } ?? score.auxes.indices.first
    }

    func adjust(_ level: MixLevel, to value: Double, preview: Bool = false) {
        if preview {
            guard isPlaying, !isLoading else { return }
            var mix = score
            level.apply(value, to: &mix)
            conductor.update(mix)
        } else {
            edit("Set \(level.title)") { level.apply(value, to: &$0) }
        }
    }

    func editAux(_ id: String, _ name: String, _ change: (inout AuxChannel) -> Void) {
        guard let index = score.auxes.firstIndex(where: { $0.id == id }) else { return }
        edit(name) { change(&$0.auxes[index]) }
    }

    func addAux() {
        guard score.auxes.count < AuxChannel.limit else { return }
        var number = score.auxes.count + 1
        while score.auxes.contains(where: { $0.name == "Aux \(number)" }) { number += 1 }
        let aux = AuxChannel(name: "Aux \(number)")
        edit("Add Aux") { $0.auxes.append(aux) }
        if score.auxes.last?.id == aux.id { mixerAuxID = aux.id }
    }

    func moveAux(_ id: String, by offset: Int) {
        guard let index = score.auxes.firstIndex(where: { $0.id == id }),
              score.auxes.indices.contains(index + offset) else { return }
        let pinned = mixerAuxIndex.map { score.auxes[$0].id }
        edit("Move Aux") { $0.auxes.swapAt(index, index + offset) }
        mixerAuxID = pinned
    }

    func removeAux(_ id: String) {
        guard let aux = score.auxes.first(where: { $0.id == id }), finishPluginEdits(for: aux.effectTrackID) else { return }
        edit("Remove Aux") { $0.removeAux(id: id) }
    }

    func importImpulse(for aux: AuxChannel) {
        let panel = NSOpenPanel()
        panel.title = "Import Impulse for \(aux.name)"
        panel.message = "Embed a mono, stereo or four-channel WAV or AIFF file up to 12 seconds long."
        panel.allowedContentTypes = [.wav, .aiff]
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let impulse = try ImpulseLoader.load(url)
            editAux(aux.id, "Import Impulse") {
                $0.space = .custom
                $0.customImpulse = impulse
            }
        } catch {
            report(error.localizedDescription)
        }
    }
}
