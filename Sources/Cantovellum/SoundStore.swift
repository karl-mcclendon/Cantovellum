import AppKit
import Combine
import Orchestra
import ScoreCore

struct SoundEditor: Identifiable {
    let id = UUID()
    let track: Track
    let mark: Articulation
    var note: Note?
    var editPatch = false
    var isGlobal = false
    var focusMapping = false

    static func preview(for instrument: Instrument, library: SoundLibrary) -> Track {
        let sound = library.defaultSound(for: instrument.program)
        let written = sound.writtenInstrument
        var track = Track(name: written.name, program: instrument.program, clef: written.clef)
        try? track.applySound(sound)
        return track
    }
}

struct SoundAssignment: Identifiable {
    let id = UUID()
    let part: Track
    let sound: SoundPreset
    let instrument: Instrument?

    var updatesVersion: Bool { instrument == nil && sound.replacesVersion(on: part) }
}

private struct SoundConflict: LocalizedError {
    let issue: PlaybackIssue
    let errorDescription: String?

    init(_ issue: PlaybackIssue, in score: Score?) {
        self.issue = issue
        errorDescription = score.map { issue.message(in: $0) } ?? issue.message
    }
}

@MainActor
final class SoundStore: ObservableObject {
    @Published private(set) var library = SoundLibrary()
    @Published private(set) var problem: String?
    private let read: @Sendable () throws -> SoundLibrary
    private var trusted: [Plugin] = []
    private var fileStamp: FileStamp?
    private var needsPostSaveRefresh = false
    private var refreshing = false

    init(read: @escaping @Sendable () throws -> SoundLibrary = { try SoundLibrary.load() }) {
        self.read = read
        reload()
    }

    func reload() {
        let stamp = FileStamp(library.url)
        publish(Result { try read() }, stamp: stamp)
    }

    func refreshIfNeeded() async {
        guard !refreshing else { return }
        let url = library.url
        let stamp = FileStamp(url)
        guard needsPostSaveRefresh || stamp != fileStamp else { return }
        refreshing = true
        defer { refreshing = false }
        let result = await Task.detached(priority: .utility) { [read] in
            Result { try read() }
        }.value
        guard url == library.url, needsPostSaveRefresh || stamp != fileStamp, stamp == FileStamp(url) else { return }
        publish(result, stamp: stamp)
    }

    private func publish(_ result: Result<SoundLibrary, Error>, stamp: FileStamp?) {
        needsPostSaveRefresh = false
        fileStamp = stamp
        switch result {
        case let .success(next):
            if next.url != library.url { fileStamp = FileStamp(next.url) }
            library = next
            problem = nil
        case let .failure(error):
            library = SoundLibrary(url: library.url)
            problem = "Sound Library unavailable. " + error.localizedDescription
        }
    }

    func update<T>(_ change: (inout SoundLibrary) throws -> T) throws -> T {
        var fresh = try read()
        let value = try change(&fresh)
        needsPostSaveRefresh = true
        library = fresh
        problem = nil
        return value
    }

    func makePart(_ instrument: Instrument) -> Track {
        reload()
        let sound = library.defaultSound(for: instrument.program)
        let written = sound.writtenInstrument
        var part = Track(name: written.name, program: instrument.program, clef: written.clef)
        do {
            try part.applySound(sound)
            if sound.unavailable { part.instrument?.bypass = true }
        } catch {
            problem = error.localizedDescription
        }
        return part
    }

    func trust(_ plugin: Plugin) {
        if !isTrusted(plugin) { trusted.append(plugin) }
    }

    func isTrusted(_ plugin: Plugin) -> Bool {
        trusted.contains(plugin)
    }

    func libraryForReview() -> SoundLibrary? {
        try? read()
    }

    func approve(_ preset: SoundPreset, for part: Track, review: (PluginReview) -> Bool) -> Bool {
        guard let plugin = preset.instrument, plugin != part.instrument, !isTrusted(plugin),
              libraryForReview()?.allowsInstrument(plugin) != true else { return true }
        let candidate = Track(name: part.name, program: part.program, instrument: plugin)
        let preview = Score(title: preset.name, tracks: [candidate])
        guard let prompt = PluginReview(preview, comparingTo: nil, url: nil, librarySound: preset.name),
              review(prompt) else { return false }
        trust(plugin)
        return true
    }
}

extension Plugin {
    func matchesPreset(_ other: Plugin) -> Bool {
        matches(other) && state == other.state
    }
}

extension SoundLibrary {
    func allowsInstrument(_ plugin: Plugin) -> Bool {
        sounds.contains { sound in
            guard let saved = sound.instrument else { return false }
            return saved.matchesPreset(plugin) && (!saved.bypass || plugin.bypass)
        }
    }
}

extension SoundPreset {
    mutating func capturePatch(_ state: Data) {
        guard var plugin = instrument else { return }
        plugin.state = state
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
    func playbackSummary(for note: Note, using sound: SoundPreset) -> String {
        let playback = sound.playback(for: note)
        let requested = playback.requestedTechnique.flatMap { id in
            playback.requestedTechniqueName ?? currentSound.techniques.first { $0.id == id }?.name ?? id
        }
        if sound.instrument?.bypass != true && sound.unavailable {
            return (requested.map { "\($0) unavailable. " } ?? "") + "Restore or bypass \(sound.sourceName)."
        }
        if let requested, playback.playbackTechnique != nil {
            return "Note override · \(requested) takes precedence over written markings."
        }
        let rules = playback.mappings.map(\.technique).joined(separator: " + ")
        let written = "As written · \(rules)"
        guard let requested else { return written }
        return "\(requested) unavailable. \(written)"
    }

    func applyingSound(_ preset: SoundPreset, as replacement: Instrument? = nil,
                       replacements: [String: String?] = [:], score: Score? = nil) throws -> Track {
        var part = self
        if let replacement {
            if name == currentSound.writtenInstrument.name { part.name = preset.writtenInstrument.name }
            part.program = replacement.program
            part.clef = preset.writtenInstrument.clef
        }
        try part.applySound(preset)
        if !replacements.isEmpty {
            let choices = preset.playableArticulations
            for index in part.notes.indices {
                guard let prior = part.notes[index].playbackTechnique, let next = replacements[prior] else { continue }
                let choice = choices.first { $0.id == next }
                if next != nil && choice == nil {
                    throw ScoreError.invalid("Choose an available articulation on \(preset.name) or clear the override.")
                }
                part.notes[index].setPlaybackTechnique(choice)
            }
            if let score, let issue = part.newTieIssue(comparedTo: self, in: score) {
                throw SoundConflict(issue, in: score)
            }
        }
        if let issue = part.newPlaybackIssues(comparedTo: self).first {
            throw SoundConflict(issue, in: score)
        }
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

    func configureInstruments() {
        guard canPresentSheet else { return }
        sounds.reload()
        let instrument = Instrument.lookup(selectedTrack?.program ?? 0)
        let preview = SoundEditor.preview(for: instrument, library: sounds.library)
        soundEditor = SoundEditor(track: preview, mark: .normal, isGlobal: true)
    }

    func editSound(trackID: String? = nil, mark: Articulation? = nil, editPatch: Bool = false) {
        let id = trackID ?? selectedTrackID
        guard canPresentSheet, finishPluginEdits(for: id),
              let track = score.tracks.first(where: { $0.id == id }) else { return }
        sounds.reload()
        let selected = id == selectedTrackID ? selectedNotes : []
        let note = selected.first
        soundEditor = SoundEditor(track: track, mark: mark ?? note?.articulation ?? .normal,
                                  note: selected.count == 1 ? note.map(track.performanceNote(for:)) : nil,
                                  editPatch: editPatch, focusMapping: mark != nil)
    }

    func requestSound(_ sound: SoundPreset, on track: Track, for instrument: Instrument? = nil) {
        guard canPresentSheet, finishPluginEdits(for: track.id),
              let current = score.tracks.first(where: { $0.id == track.id }) else { return }
        let assignment = SoundAssignment(part: current, sound: sound, instrument: instrument)
        if assignment.updatesVersion || !OverrideImpact.groups(part: current, target: sound).isEmpty {
            soundAssignment = assignment
        } else {
            useSound(sound, on: current.id, for: instrument)
        }
    }

    @discardableResult
    func useSound(_ sound: SoundPreset, on trackID: String, for instrument: Instrument? = nil,
                  replacements: [String: String?] = [:]) -> Bool {
        guard let original = score.tracks.first(where: { $0.id == trackID }) else { return false }
        do {
            return try applySound(sound, on: original, for: instrument, replacements: replacements)
        } catch let conflict as SoundConflict {
            playbackIssue = conflict.issue
            return false
        } catch {
            report(error.localizedDescription)
            return false
        }
    }

    func applySound(_ sound: SoundPreset, on original: Track, for instrument: Instrument? = nil,
                    replacements: [String: String?] = [:]) throws -> Bool {
        guard finishPluginEdits(for: original.id) else { return false }
        guard let current = score.tracks.first(where: { $0.id == original.id }),
              current.currentSound == original.currentSound, current.notes == original.notes else {
            throw ScoreError.invalid("\(original.name) changed. Reopen the sound to review the current notes and articulations.")
        }
        let part = try current.applyingSound(sound, as: instrument, replacements: replacements, score: score)
        guard sounds.approve(sound, for: current, review: reviewPlugins) else { return false }
        editTrack(part.id, instrument == nil ? "Change Sound" : "Change Instrument") { $0 = part }
        return score.tracks.first { $0.id == part.id } == part
    }

    func toggleSoundBypass(_ trackID: String) {
        guard finishPluginEdits(for: trackID),
              let part = score.tracks.first(where: { $0.id == trackID }), part.instrument != nil else { return }
        var preset = part.currentSound
        preset.instrument?.bypass.toggle()
        do {
            _ = try part.applyingSound(preset, score: score)
            editTrack(trackID, "Toggle Built-in Playback") { $0.instrument?.bypass.toggle() }
        } catch let conflict as SoundConflict {
            playbackIssue = conflict.issue
        } catch { report(error.localizedDescription) }
    }

    func updateSoundVersion(_ sound: SoundPreset, parts: [Track], byPart: [String: [String: String?]] = [:]) throws -> Bool {
        guard !parts.isEmpty else { return false }
        for part in parts {
            guard finishPluginEdits(for: part.id) else { return false }
        }
        var result = score
        for part in parts {
            guard let index = result.tracks.firstIndex(where: { $0.id == part.id }),
                  result.tracks[index].currentSound == part.currentSound, result.tracks[index].notes == part.notes,
                  sound.replacesVersion(on: part) else {
                throw ScoreError.invalid("\(part.name) changed. Reopen the comparison to review the current sound.")
            }
            let impacted = Set(OverrideImpact.groups(part: part, target: sound).map(\.id))
            let choices = (byPart[part.id] ?? [:]).filter { impacted.contains($0.key) }
            result.tracks[index] = try result.tracks[index].applyingSound(sound, replacements: choices, score: score)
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
        requestSound(next, on: track, for: item)
    }
}
