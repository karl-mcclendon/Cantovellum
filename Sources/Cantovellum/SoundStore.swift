import AppKit
import Combine
import Orchestra
import ScoreCore

struct SoundEditor: Identifiable {
    let id = UUID()
    let track: Track
    let mark: Articulation
    var editPatch = false
}

@MainActor
final class SoundStore: ObservableObject {
    @Published private(set) var library = SoundLibrary()
    @Published private(set) var problem: String?
    private let read: () throws -> SoundLibrary
    private var trusted: [Plugin] = []

    init(read: @escaping () throws -> SoundLibrary = { try SoundLibrary.load() }) {
        self.read = read
        reload()
    }

    func reload() {
        do {
            library = try read()
            problem = nil
        } catch {
            library = SoundLibrary()
            problem = "Sound Library unavailable. " + error.localizedDescription
        }
    }

    func update<T>(_ change: (inout SoundLibrary) throws -> T) throws -> T {
        var fresh = try read()
        let value = try change(&fresh)
        library = fresh
        problem = nil
        return value
    }

    func makePart(_ instrument: Instrument) -> Track {
        reload()
        var part = Track(name: instrument.name, program: instrument.program, clef: instrument.clef)
        let sound = library.defaultSound(for: instrument.program)
        do {
            try part.applySound(sound)
            if sound.unavailable { part.instrument?.bypass = true }
        } catch {
            problem = error.localizedDescription
        }
        return part
    }

    func trust(_ plugin: Plugin) {
        if !trusted.contains(plugin) { trusted.append(plugin) }
    }

    func libraryForReview() -> SoundLibrary? {
        try? read()
    }

    func approve(_ preset: SoundPreset, for part: Track, review: (PluginReview) -> Bool) -> Bool {
        guard let plugin = preset.instrument, plugin != part.instrument, !trusted.contains(plugin),
              libraryForReview()?.allowsInstrument(plugin) != true else { return true }
        let candidate = Track(name: part.name, program: part.program, instrument: plugin)
        let preview = Score(title: preset.name, tracks: [candidate])
        guard let prompt = PluginReview(preview, comparingTo: nil, url: nil, librarySound: preset.name),
              review(prompt) else { return false }
        trust(plugin)
        return true
    }
}

extension SoundLibrary {
    func allowsInstrument(_ plugin: Plugin) -> Bool {
        sounds.contains { sound in
            guard let saved = sound.instrument else { return false }
            return saved.matches(plugin) && saved.state == plugin.state && (!saved.bypass || plugin.bypass)
        }
    }
}

extension SoundPreset {
    mutating func capturePatch(_ state: Data) {
        guard var plugin = instrument else { return }
        if plugin.state != state {
            patchStateChanged(from: plugin.state, to: state)
            plugin.state = state
        }
        plugin.bypass = false
        instrument = plugin
    }

    var unavailable: Bool {
        guard let instrument else { return false }
        return !Catalog.instruments.contains { $0.matches(instrument) }
    }

    var versionName: String { revision > 0 ? "\(name) · v\(revision)" : name }

    var sourceName: String {
        guard let instrument else { return "General MIDI" }
        return instrument.shortName
    }

    func replacesVersion(on part: Track) -> Bool {
        let existing = part.currentSound
        return revision > 0 && existing.id == id && existing.program == program && existing != self
    }
}

extension Track {
    func applyingSound(_ preset: SoundPreset, as replacement: Instrument? = nil) throws -> Track {
        var part = self
        if let replacement {
            if name == Instrument.lookup(program).name { part.name = replacement.name }
            part.program = replacement.program
            part.clef = replacement.clef
        }
        try part.applySound(preset)
        if let conflict = part.playbackConflicts.first { throw ScoreError.invalid(conflict) }
        if preset.unavailable && preset.instrument?.bypass != true {
            throw ScoreError.invalid("\(preset.sourceName) is unavailable. The current sound is unchanged.")
        }
        return part
    }
}

extension Workspace {
    func makePart(_ instrument: Instrument) -> Track {
        sounds.makePart(instrument)
    }

    func editSound(trackID: String? = nil, mark: Articulation? = nil, editPatch: Bool = false) {
        let id = trackID ?? selectedTrackID
        guard soundEditor == nil, finishPluginEdits(for: id),
              let track = score.tracks.first(where: { $0.id == id }) else { return }
        setStepSource(.off)
        sounds.reload()
        let note = id == selectedTrackID ? selectedNotes.first : nil
        soundEditor = SoundEditor(track: track, mark: mark ?? note?.articulation ?? .normal, editPatch: editPatch)
    }

    @discardableResult
    func useSound(_ sound: SoundPreset, on trackID: String, for instrument: Instrument? = nil) -> Bool {
        guard finishPluginEdits(for: trackID),
              let original = score.tracks.first(where: { $0.id == trackID }) else { return false }
        do {
            let part = try original.applyingSound(sound, as: instrument)
            guard sounds.approve(sound, for: original, review: reviewPlugins) else { return false }
            editTrack(trackID, instrument == nil ? "Change Sound" : "Change Instrument") { $0 = part }
            return score.tracks.first { $0.id == trackID } == part
        } catch {
            report(error.localizedDescription)
            return false
        }
    }

    func toggleSoundBypass(_ trackID: String) {
        guard finishPluginEdits(for: trackID),
              let part = score.tracks.first(where: { $0.id == trackID }), part.instrument != nil else { return }
        var preset = part.currentSound
        preset.instrument?.bypass.toggle()
        do {
            _ = try part.applyingSound(preset)
            editTrack(trackID, "Toggle Built-in Playback") { $0.instrument?.bypass.toggle() }
        } catch { report(error.localizedDescription) }
    }

    func updateSoundVersion(_ sound: SoundPreset, parts: [Track]) throws -> Bool {
        guard !parts.isEmpty else { return false }
        for part in parts {
            guard finishPluginEdits(for: part.id) else { return false }
        }
        var result = score
        for part in parts {
            guard let index = result.tracks.firstIndex(where: { $0.id == part.id }),
                  result.tracks[index].currentSound == part.currentSound, sound.replacesVersion(on: part) else {
                throw ScoreError.invalid("\(part.name) changed. Reopen the comparison to review the current sound.")
            }
            result.tracks[index] = try result.tracks[index].applyingSound(sound)
        }
        if let part = parts.first(where: { $0.instrument != sound.instrument }) {
            guard sounds.approve(sound, for: part, review: reviewPlugins) else { return false }
        }
        edit("Update Sound Version") { $0 = result }
        return score == result
    }

    func changeInstrument(_ item: Instrument, on track: Track) {
        guard track.program != item.program else { return }
        sounds.reload()
        let next = sounds.library.defaultSound(for: item.program)
        if !track.notes.isEmpty || track.instrument != nil || track.sound != nil || track.clef != item.clef {
            let alert = NSAlert()
            alert.messageText = "Change \(track.name) to \(item.name)?"
            alert.informativeText = "Use the \(item.clef.rawValue) clef and \(next.versionName). Written pitches, markings, mix and effects will be retained."
            alert.addButton(withTitle: "Change Instrument")
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        useSound(next, on: track.id, for: item)
    }
}
