import AppKit
import Combine
import Orchestra
import ScoreCore

enum InstrumentSetupSection: String, CaseIterable {
    case plugins = "Plug-ins"
    case instruments = "Instruments"
    case palettes = "Palettes"
}

struct SoundEditor: Identifiable {
    let id = UUID()
    let track: Track
    let mark: Articulation
    var note: Note?
    var editPatch = false
    var isGlobal = false
    var focusMapping = false
    var section: InstrumentSetupSection = .instruments

    static func preview(for instrument: Instrument, library: SoundLibrary) -> Track {
        let sound = library.defaultSound(for: instrument.program)
        let written = sound.writtenInstrument
        var track = Track(name: written.name, program: instrument.program, clef: written.clef)
        try? track.applySound(sound)
        return track
    }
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
            problem = "Instrument library unavailable. " + error.localizedDescription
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
    var unavailable: Bool {
        guard let instrument else { return false }
        return !Catalog.instruments.contains { $0.matches(instrument) }
    }

    var fallbackName: String {
        isBBCDrumKit || isDrumKit ? "Drum Kit" : Instrument.lookup(program).name
    }

    var versionName: String { revision > 0 ? "\(name) · v\(revision)" : name }

    var sourceName: String {
        guard let instrument else { return "General MIDI" }
        return instrument.shortName
    }

    func replacesVersion(on part: Track) -> Bool {
        let existing = part.currentSound
        return revision > 0 && existing.id == id && existing != self
    }
}

extension Score {
    func resolvingMissingInstruments(allowing: (Plugin) -> Bool = { _ in true }) -> Score {
        var copy = self
        for (index, track) in tracks.enumerated() {
            guard let plugin = track.instrument, !plugin.bypass, allowing(plugin), track.currentSound.unavailable else { continue }
            copy.tracks[index].instrument?.bypass = true
        }
        return copy
    }
}

extension Track {
    var fallbackName: String { percussion == nil ? currentSound.fallbackName : "Drum Kit" }

    func playbackSummary(for note: Note, using sound: SoundPreset) -> String {
        let playback = (percussion == nil ? sound : percussionPlaybackSound).playback(for: note)
        let requested = playback.requestedTechnique.flatMap { id in
            playback.requestedTechniqueName ?? currentSound.techniques.first { $0.id == id }?.name ?? id
        }
        if sound.instrument?.bypass != true && sound.unavailable {
            let fallback = percussion == nil ? sound.fallbackName : "Drum Kit"
            return (requested.map { "\($0) unavailable. " } ?? "") + "\(sound.sourceName) missing. Playing \(fallback) temporarily."
        }
        if let requested, playback.playbackTechnique != nil {
            return "Note override · \(requested) takes precedence over written markings."
        }
        let rules = playback.mappings.map(\.technique).joined(separator: " + ")
        let written = "As written · \(rules)"
        guard let requested else { return written }
        return "\(requested) unavailable. \(written)"
    }

    func applyingSound(_ preset: SoundPreset, replacements: [String: String?] = [:], score: Score? = nil) throws -> Track {
        var part = self
        try part.assignInstrument(preset)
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
    func addPercussion(_ draft: PalettePercussionDraft) throws {
        let result = try draft.result(for: draft.original, library: sounds.library)
        var parts = try sounds.library.tracks(for: result.palette)
        guard let first = parts.first, parts.allSatisfy({ $0.percussion != nil && $0.currentSound == draft.sound }) else {
            throw ScoreError.invalid("Choose percussion hits from the selected instrument.")
        }
        if !draft.sound.unavailable {
            guard sounds.approve(draft.sound, for: Track(program: first.program), review: reviewPlugins) else {
                throw ScoreError.invalid("The instrument was not approved. No percussion parts were added.")
            }
        }
        var names = score.tracks.map(\.name)
        for i in parts.indices {
            parts[i].name = Self.availablePartName(parts[i].name, in: names)
            parts[i].restrictSends(to: score.auxes)
            names.append(parts[i].name)
        }
        let insertion = score.tracks.firstIndex { $0.id == selectedTrackID }.map { $0 + 1 } ?? score.tracks.count
        edit("Add Percussion") { $0.tracks.insert(contentsOf: parts, at: insertion) }
        guard score.tracks.contains(where: { $0.id == first.id }) else {
            throw ScoreError.invalid("Could not add the percussion staves to this score.")
        }
        selectTrack(first.id)
        restSelected = true
    }

    func makePart(_ instrument: Instrument) -> Track {
        sounds.makePart(instrument)
    }

    func configureInstruments() {
        configureInstruments(section: .instruments)
    }

    func configureInstruments(section: InstrumentSetupSection) {
        guard canPresentSheet else { return }
        sounds.reload()
        let library = sounds.library
        let instrument = Instrument.lookup(selectedTrack?.program ?? 0)
        let preferred = library.defaultSound(for: instrument.program)
        let preset: SoundPreset
        if let current = selectedTrack?.currentSound,
           let latest = library.sounds.first(where: { $0.id == current.id }),
           current.instrument != nil || current.hasInstrumentMetadata || preferred.revision == 0 {
            preset = latest
        } else if let first = library.sounds.first, selectedTrack == nil || preferred.revision == 0 {
            preset = first
        } else {
            preset = preferred
        }
        let previewName = preset.hasInstrumentMetadata ? preset.suggestedPartName : preset.writtenInstrument.name
        let preview = (try? preset.makeTrack(name: previewName)) ??
            SoundEditor.preview(for: instrument, library: library)
        soundEditor = SoundEditor(track: preview, mark: .normal, isGlobal: true, section: section)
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

    @discardableResult
    func useSound(_ sound: SoundPreset, on trackID: String,
                  replacements: [String: String?] = [:]) -> Bool {
        guard let original = score.tracks.first(where: { $0.id == trackID }) else { return false }
        do {
            return try applySound(sound, on: original, replacements: replacements)
        } catch let conflict as SoundConflict {
            playbackIssue = conflict.issue
            return false
        } catch {
            report(error.localizedDescription)
            return false
        }
    }

    func applySound(_ sound: SoundPreset, on original: Track,
                    replacements: [String: String?] = [:]) throws -> Bool {
        guard finishPluginEdits(for: original.id) else { return false }
        guard let current = score.tracks.first(where: { $0.id == original.id }),
              current.currentSound == original.currentSound, current.notes == original.notes else {
            throw ScoreError.invalid("\(original.name) changed. Reopen the sound to review the current notes and articulations.")
        }
        let part = try current.applyingSound(sound, replacements: replacements, score: score)
        guard sounds.approve(sound, for: current, review: reviewPlugins) else { return false }
        editTrack(part.id, "Assign Instrument") { $0 = part }
        return score.tracks.first { $0.id == part.id } == part
    }

    func toggleSoundBypass(on original: Track) throws {
        guard let part = score.tracks.first(where: { $0.id == original.id }),
              part.currentSound == original.currentSound, part.instrument != nil else {
            throw ScoreError.invalid("The instrument changed. Reopen Instrument Setup.")
        }
        var preset = part.currentSound
        preset.instrument?.bypass.toggle()
        _ = try part.applyingSound(preset, score: score)
        editTrack(part.id, "Toggle Built-in Playback") { $0.instrument?.bypass.toggle() }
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
}
