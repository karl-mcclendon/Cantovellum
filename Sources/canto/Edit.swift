import Foundation
import Orchestra
import ScoreCore

extension Failure {
    func located(at location: String) -> Failure {
        var result = self
        if let child = details["path"] as? String {
            result.details["path"] = location + "." + child
        } else {
            result.details["path"] = location
        }
        return result
    }
}

extension Dictionary where Key == String, Value == Any {
    func required<T>(_ key: String) throws -> T {
        guard let value = self[key] as? T else { throw Failure("Invalid \(key)") }
        return value
    }

    func number(_ key: String) -> Double? { (self[key] as? NSNumber)?.doubleValue }

    func position(_ key: String, in score: Score) throws -> Int {
        if let value = self[key] as? Int { return value }
        let text: String = try required(key)
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        let unit = Score.ppq * 4 / score.denominator
        guard parts.count == 3, let bar = Int(parts[0]), (1...10001).contains(bar),
              let beat = Int(parts[1]), (1...score.numerator).contains(beat),
              let offset = Int(parts[2]), (0..<unit).contains(offset) else {
            throw Failure("\(key) requires ticks or bar:beat:tick in \(score.numerator)/\(score.denominator). " +
                          "Beat must be 1...\(score.numerator) and tick must be 0...\(unit - 1).").located(at: key)
        }
        return (bar - 1) * score.ticksPerBar + (beat - 1) * unit + offset
    }

    func velocity() throws -> Int? {
        if let velocity = self["velocity"] as? Int { return velocity }
        guard let dynamic = self["velocity"] as? String else { return nil }
        let values = ["ppp": 24, "pp": 36, "p": 49, "mp": 64, "mf": 80, "f": 96, "ff": 112, "fff": 127]
        guard let value = values[dynamic] else { throw Failure("Unknown dynamic \(dynamic)").located(at: "velocity") }
        return value
    }

    func note(in score: Score, updating source: Note? = nil, relative: Bool = false,
              sound: SoundPreset? = nil, staff: [PercussionHit]? = nil) throws -> Note {
        var note = source ?? Note(id: self["id"] as? String ?? UUID().uuidString)
        if let pitch = self["pitch"] as? String {
            guard let value = Pitch.parse(pitch) else { throw Failure("Invalid pitch \(pitch)").located(at: "pitch") }
            note.pitch = value
            let text = pitch.trimmingCharacters(in: .whitespacesAndNewlines)
            note.spelling = Int(text) == nil ? text : nil
        } else if let pitch = self["pitch"] as? Int {
            note.pitch = pitch
            note.spelling = nil
        }
        try chooseHit(for: &note, on: staff, inserting: source == nil)
        if self["start"] != nil { note.start = try position("start", in: score) }
        if let duration = self["duration"] as? Int { note.duration = duration }
        if let velocity = try velocity() { note.velocity = velocity }
        if let marks = self["marks"] as? [String] {
            guard self["articulation"] == nil else { throw Failure("Provide marks or articulation, not both") }
            note.marks = marks.compactMap(Articulation.init(rawValue:))
        } else if let name = self["articulation"] as? String, let style = Articulation(rawValue: name) {
            note.marks = [style]
        }
        if let technique = self["playbackTechnique"] as? String {
            guard let item = sound?.playableTechnique(id: technique) else {
                throw Failure("Unknown or unavailable technique \(technique). Choose a playable ID from this track’s sound.techniques in playback analysis.")
                    .located(at: "playbackTechnique")
            }
            note.setPlaybackTechnique(item)
        } else if self["playbackTechnique"] is NSNull {
            note.setPlaybackTechnique(nil)
        }
        if let value = self["slurStart"] as? Bool { note.slurStart = value }
        if let value = self["slurEnd"] as? Bool { note.slurEnd = value }
        if let value = self["tieToNext"] as? Bool { note.tieToNext = value }
        if self["direction"] != nil {
            note.direction = (self["direction"] as? String).flatMap(PlayingDirection.init(rawValue:))
        }
        let limit = relative ? 10_000 * score.ticksPerBar : score.lengthTicks
        guard note.start < limit else {
            throw Failure("Start tick \(note.start) must be earlier than tick \(limit).").located(at: "start")
        }
        let remaining = limit - note.start
        if note.duration > remaining {
            let label = self["duration"] == nil && source == nil ? "Default duration" : "Duration"
            throw Failure("\(label) of \(note.duration) ticks at tick \(note.start) exceeds the end at tick \(limit). " +
                          "Use at most \(remaining) ticks or extend the score first.",
                          details: ["maxDuration": remaining]).located(at: "duration")
        }
        return note
    }

    func notes(in score: Score, relative: Bool = false, sound: SoundPreset? = nil,
               staff: [PercussionHit]? = nil) throws -> [Note] {
        let entries: [JSON] = try required("notes")
        return try entries.enumerated().map { index, entry in
            do { return try entry.note(in: score, relative: relative, sound: sound, staff: staff) }
            catch let failure as Failure { throw failure.located(at: "notes[\(index)]") }
        }
    }

    func plugin(instrument: Bool) throws -> Plugin {
        let type: String = try required("type")
        guard instrument ? type == "aumu" : ["aufx", "aumf"].contains(type) else {
            throw Failure(instrument ? "Expected an aumu instrument" : "Expected an aufx or aumf effect")
        }
        var plugin = try Plugin(type: type, subtype: required("subtype"), manufacturer: required("manufacturer"),
                                name: required("name"), bypass: self["bypass"] as? Bool ?? false)
        if let base64 = self["state"] as? String {
            guard let state = Data(base64Encoded: base64) else { throw Failure("Invalid Base64 preset") }
            plugin.state = state
        }
        return plugin
    }

    func writtenProgram() throws -> Int? {
        if let name = self["program"] as? String {
            guard let found = Instrument.find(name) else { throw Failure("Unknown program \(name). See canto instruments.") }
            return found.program
        }
        return self["program"] as? Int
    }

    func track(updating source: Track? = nil, sounds: SoundLookup) throws -> Track {
        let named = self["instrument"] as? String
        let specified = try writtenProgram() ?? (named == nil ? source?.program : nil)
        let changed = source?.program != specified
        if let source, changed, source.instrument != nil, self["instrument"] == nil, self["sound"] == nil {
            throw Failure("Changing this instrument would replace the Audio Unit. Choose sound default, builtin or a saved sound.")
        }
        guard self["instrument"] == nil || self["sound"] == nil else {
            throw Failure("Choose instrument or sound.")
        }
        guard self["soundRevision"] == nil || self["sound"] != nil else {
            throw Failure("soundRevision requires sound")
        }
        guard self["instrumentRevision"] == nil || named != nil else {
            throw Failure("instrumentRevision requires an instrument ID or name.")
        }
        var selected: SoundPreset?
        if let name = named ?? self["sound"] as? String {
            selected = try sounds.resolve(name, program: specified ?? (SoundLookup.isSpecial(name) ? source?.program ?? 0 : nil),
                                          revision: self[named == nil ? "soundRevision" : "instrumentRevision"] as? Int)
        } else if self["instrument"] == nil, source == nil || changed {
            let preset = try sounds.resolve("default", program: specified ?? 0)
            if preset.revision > 0 || preset.isDrumKit { selected = preset }
        }
        let program = specified ?? selected?.program ?? 0
        let instrument = selected?.writtenInstrument ?? Instrument.lookup(program)
        let explicit = named != nil || self["sound"] != nil && selected?.hasInstrumentMetadata == true
        let suggestedName = explicit ? selected?.suggestedPartName : selected?.partName
        var track = source ?? Track(id: self["id"] as? String ?? UUID().uuidString,
                                    name: suggestedName ?? instrument.name, clef: selected?.suggestedClef ?? instrument.clef)
        if track.notes.isEmpty, self["hits"] != nil { track.percussion = nil }
        track.program = program
        if source != nil, changed, named == nil { track.clef = instrument.clef }
        if let name = self["name"] as? String { track.name = name }
        if let name = self["clef"] as? String, let clef = Clef(rawValue: name) { track.clef = clef }
        if let volume = number("volume") { track.volume = volume }
        if let pan = number("pan") { track.pan = pan }
        if let reverb = number("reverb") { track.reverb = reverb }
        if let mute = self["mute"] as? Bool { track.mute = mute }
        if let solo = self["solo"] as? Bool { track.solo = solo }
        if self["instrument"] is NSNull { try track.applySound(.builtIn(program: program)) }
        if let unit = self["instrument"] as? JSON {
            let previous = track.sound
            track.instrument = try unit.plugin(instrument: true)
            if track.sound == nil, let previous, !previous.mappings.isEmpty {
                var next = track.currentSound
                if previous.instrument == nil { next.patch = previous.patch }
                next.mappings = previous.mappings
                next.invalidateTriggers()
                try track.stageSound(next)
            }
        }
        if let selected {
            try selected.requireCapturedPatch()
            try track.applySound(selected)
        }
        try track.selectHits(self, previous: source?.percussion, suggestName: source == nil)
        if let bypass = self["bypass"] as? Bool {
            guard track.instrument != nil else { throw Failure("Bypass requires an Audio Unit instrument.") }
            track.instrument?.bypass = bypass
        }
        guard self["clearPatch"] == nil || self["patch"] == nil else {
            throw Failure("Provide patch or clearPatch, not both.")
        }
        if self["patch"] != nil || self["clearPatch"] as? Bool == true && !track.currentSound.patch.isEmpty {
            var pin = track.currentSound
            pin.patch = self["patch"] as? String ?? ""
            try track.stageSound(pin)
        }
        if let effects = self["effects"] as? [JSON] { track.effects = try effects.map { try $0.plugin(instrument: false) } }
        return track
    }
}

struct Editor {
    var score: Score
    private(set) var warnings: [JSON] = []
    var warningCount: Int {
        warnings.reduce(0) { count, warning in
            if warning["code"] as? String == "range_summary",
               let total = warning["count"] as? Int, let sample = warning["reported"] as? Int {
                return count + total - sample
            }
            return count + 1
        }
    }
    private var assignedOverrides = Set<String>()
    private var removedTechniques: [String: [String: RemovedTechnique]] = [:]
    private var restoredMappings: [String: [Articulation: ArticulationMapping]] = [:]
    private var generated = 0
    private let sounds: SoundLookup
    private let loadImpulse: (String) throws -> CustomImpulse

    init(_ score: Score, libraryURL: URL, loadImpulse: @escaping (String) throws -> CustomImpulse) {
        self.score = score
        sounds = SoundLookup(url: libraryURL)
        self.loadImpulse = loadImpulse
    }

    mutating func apply(_ operations: [JSON], path: String = "operations") throws -> [JSON] {
        let original = score
        var results: [JSON] = []
        var mapped = [String: [Int]]()
        for (index, operation) in operations.enumerated() {
            do {
                let name: String = try operation.required("op")
                var result = try execute(name, operation)
                if name.hasPrefix("sound.map") || name.hasPrefix("sound.technique."), let id = operation["track"] as? String {
                    mapped[id, default: []].append(index)
                }
                result["op"] = name
                results.append(result)
            } catch {
                let issue = error as? Failure ?? Failure(error.localizedDescription)
                var failure = issue.located(at: "\(path)[\(index)]").inOperation(index, operation["op"] as? String)
                if let path = failure.details["path"] as? String { failure.message = "\(path) — \(failure.message)" }
                throw failure
            }
        }
        for track in score.tracks {
            guard let indices = mapped[track.id] else { continue }
            if let restored = restoredMappings[track.id] {
                let preset = track.currentSound
                let marks = Articulation.allCases.filter { mark in
                    guard let saved = restored[mark] else { return false }
                    let row = preset.mapping(for: mark)
                    return row.technique == saved.technique && row.trigger.selects(saved.trigger)
                }
                do { try preset.validateRestoredMappings(marks) }
                catch {
                    throw Failure("\(error.localizedDescription) Use sound.technique.reset before sound.map.reset in the same edit.",
                                  details: ["track": track.id, "operationIndices": indices])
                }
            }
            if let removed = removedTechniques[track.id] {
                try track.checkRemovedTechniques(removed, in: score)
            }
            do { try track.currentSound.validate() }
            catch {
                throw Failure("Invalid final sound map for \(track.name). \(error.localizedDescription)",
                              details: ["track": track.id, "operationIndices": indices])
            }
        }
        score.reconcileComposition()
        do { try score.validate() }
        catch {
            for track in score.tracks {
                if let duplicate = track.duplicateHitFailure(operations: operations, results: results) { throw duplicate }
            }
            throw error
        }
        for track in score.tracks {
            let issues = track.overrideIssues(in: score)
            if issues.contains(where: { $0.controllingNoteID != nil }) {
                let prior = original.tracks.first { $0.id == track.id }?.articulationControllerIDs
                for issue in issues {
                    if let controller = issue.controllingNoteID,
                       assignedOverrides.contains(issue.noteID) || prior?[issue.noteID] != controller {
                        throw issue.failure
                    }
                }
            }
            warnings.append(contentsOf: issues.map { $0.failure.diagnostic })
        }
        if let conflict = score.newPlaybackIssues(comparedTo: original).first { throw conflict.failure(in: score) }
        for track in score.tracks { track.appendRangeWarnings(in: score, to: &warnings) }
        return results
    }

    private func trackIndex(_ data: JSON, key: String) throws -> Int {
        let id: String = try data.required(key)
        guard let index = score.tracks.firstIndex(where: { $0.id == id }) else {
            throw Failure("Unknown track \(id)", code: "not_found")
        }
        return index
    }

    private mutating func execute(_ name: String, _ data: JSON) throws -> JSON {
        switch name {
        case "score.set":
            let fullEnd = score.loopEnd == score.lengthTicks
            if let title = data["title"] as? String { score.title = title }
            if data["brief"] != nil { score.brief = data["brief"] as? String ?? "" }
            if let tempo = data.number("tempo") { score.tempo = tempo }
            if let bars = data["bars"] as? Int { score.bars = bars }
            if let key = data["key"] as? Int { score.key = key }
            if let value = data["mode"] as? String, let mode = Tonality(rawValue: value) { score.mode = mode }
            if let numerator = data["numerator"] as? Int { score.numerator = numerator }
            if let denominator = data["denominator"] as? Int {
                guard denominator.nonzeroBitCount == 1 else { throw Failure("Denominator must be a power of 2") }
                score.denominator = denominator
            }
            if fullEnd { score.loopEnd = score.lengthTicks }
            return ["lengthTicks": score.lengthTicks]
        case "loop.set":
            if data["start"] != nil { score.loopStart = try data.position("start", in: score) }
            if data["end"] != nil { score.loopEnd = try data.position("end", in: score) }
            if let enabled = data["enabled"] as? Bool { score.loopEnabled = enabled }
            if let intro = data["intro"] as? Bool { score.loopIntro = intro }
            return score.loopSummary
        case "track.add":
            var track = try data.track(sounds: sounds)
            guard !score.tracks.contains(where: { $0.id == track.id }) else { throw Failure("Duplicate track \(track.id)") }
            track.restrictSends(to: score.auxes)
            score.tracks.append(track)
            return track.partSummary
        case "track.duplicate":
            let index = try trackIndex(data, key: "source")
            let id = data["id"] as? String ?? UUID().uuidString
            guard !score.tracks.contains(where: { $0.id == id }) else { throw Failure("Duplicate track \(id)") }
            try reserve(score.tracks[index].notes.count + score.tracks[index].controls.count)
            let copy = score.tracks[index].duplicate(id: id, name: data["name"] as? String)
            score.tracks.insert(copy, at: index + 1)
            return copy.partSummary
        case "track.set", "track.remove", "track.move":
            let index = try trackIndex(data, key: "id")
            let track = score.tracks[index]
            if name == "track.set" {
                score.tracks[index] = try data.track(updating: track, sounds: sounds)
                return score.tracks[index].partSummary
            } else if name == "track.remove" {
                score.tracks.remove(at: index)
                return ["id": track.id, "name": track.name, "removedNotes": track.notes.count,
                        "removedControls": track.controls.count, "removedInserts": track.effects.count]
            } else {
                let destination: Int = try data.required("index")
                guard score.tracks.indices.contains(destination) else { throw Failure("Track index outside score") }
                score.tracks.remove(at: index)
                score.tracks.insert(track, at: destination)
            }
            return ["id": track.id]
        case "aux.add", "aux.set", "aux.move", "aux.remove":
            return try editAux(name, data)
        case "send.set":
            let index = try trackIndex(data, key: "track")
            let id: String = try data.required("aux")
            guard score.auxes.contains(where: { $0.id == id }) else {
                throw Failure("Unknown aux channel \(id)", code: "not_found")
            }
            guard let level = data.number("level") else { throw Failure("Invalid send level") }
            score.tracks[index].setSend(level, to: id)
            return ["track": score.tracks[index].id, "aux": id, "level": level]
        case "sound.map", "sound.map.reset", "sound.apply", "instrument.apply", "sound.template", "sound.technique.set",
             "sound.technique.remove", "sound.technique.reset":
            let index = try trackIndex(data, key: "track")
            let removing = name == "sound.technique.remove" || name == "sound.technique.reset"
            let prior = removing ? score.tracks[index].currentSound : nil
            let resetting = name == "sound.map.reset" ? score.tracks[index].currentSound : nil
            let result = try score.tracks[index].editSound(name, data, sounds: sounds)
            if let resetting, let marks = resetting.localMarks {
                let track = score.tracks[index]
                let preset = track.currentSound
                for mark in marks where resetting.mapping(for: mark) != preset.mapping(for: mark) {
                    restoredMappings[track.id, default: [:]][mark] = preset.mapping(for: mark)
                }
            }
            if let prior {
                let track = score.tracks[index]
                let remaining = Set(track.currentSound.techniques.map(\.id))
                for item in prior.techniques where !remaining.contains(item.id) {
                    removedTechniques[track.id, default: [:]][item.id] = RemovedTechnique(
                        item: item, soundID: prior.id, automaticMark: prior.automaticMark(for: item))
                }
            }
            return result
        case "effect.add", "effect.set", "effect.move", "effect.remove":
            return try editEffect(name, data)
        case "note.add", "notes.add":
            let index = try trackIndex(data, key: "track")
            let sound = score.tracks[index].currentSound
            let staff = score.tracks[index].percussion
            let notes = try name == "notes.add" ? data.notes(in: score, sound: sound, staff: staff)
                : [data.note(in: score, sound: sound, staff: staff)]
            for note in notes where note.playbackTechnique != nil { assignedOverrides.insert(note.id) }
            score.tracks[index].notes.append(contentsOf: notes)
            var result: JSON = ["ids": notes.map(\.id)]
            if notes.count == 1 { score.tracks[index].percussionHit(notes[0].pitch)?.describeNote(in: &result) }
            return result
        case "notes.set", "notes.remove", "notes.duplicate", "loop.selection", "motif.capture":
            return try editSelection(name, data)
        case "note.set", "note.remove":
            let index = try trackIndex(data, key: "track")
            let id: String = try data.required("id")
            guard let n = score.tracks[index].notes.firstIndex(where: { $0.id == id }) else {
                throw Failure("Unknown note \(id) on track \(score.tracks[index].id)", code: "not_found")
            }
            if name == "note.set" {
                if data["playbackTechnique"] is String { assignedOverrides.insert(id) }
                score.tracks[index].notes[n] = try data.note(in: score, updating: score.tracks[index].notes[n],
                                                            sound: score.tracks[index].currentSound,
                                                            staff: score.tracks[index].percussion)
                var result: JSON = ["id": id]
                score.tracks[index].percussionHit(score.tracks[index].notes[n].pitch)?.describeNote(in: &result)
                return result
            } else {
                score.tracks[index].notes.remove(at: n)
            }
            return ["id": id]
        case "marker.set", "marker.remove":
            let tick = try data.position("tick", in: score)
            let labels = score.markers.filter { $0.tick == tick }.map(\.name)
            score.markers.removeAll { $0.tick == tick }
            if let label = data["name"] as? String {
                score.markers.append(Marker(tick: tick, name: label))
                score.markers.sort { $0.tick < $1.tick }
                return ["tick": tick, "name": label]
            }
            guard let label = labels.first else { throw Failure("No marker at \(tick)", code: "not_found") }
            return labels.count == 1 ? ["tick": tick, "name": label] : ["tick": tick, "names": labels]
        case "cc.set", "cc.remove", "cc.ramp", "cc.curve":
            return try control(data, operation: name)
        case "motif.duplicate":
            let source: String = try data.required("source")
            guard let sketch = score.motifs.first(where: { $0.id == source }) else {
                throw Failure("Unknown sketch \(source)", code: "not_found")
            }
            let id = data["id"] as? String ?? UUID().uuidString
            guard !score.motifs.contains(where: { $0.id == id }) else { throw Failure("Duplicate sketch \(id)") }
            try reserve(sketch.notes.count)
            let copy = sketch.duplicate(id: id, name: data["name"] as? String)
            score.motifs.append(copy)
            return ["id": id, "ids": copy.notes.map(\.id)]
        case "motif.define", "motif.set", "motif.remove", "motif.note.add", "motif.note.set", "motif.note.remove":
            return try editMotif(name, data)
        case "spot.add", "spot.set", "spot.remove":
            return try editSpot(name, data)
        case "passage.add", "passage.set", "passage.remove":
            return try editPassage(name, data)
        case "motif.place":
            return try place(data)
        default:
            throw Failure("Unknown operation \(name)")
        }
    }

    private func selectedNotes(_ data: JSON, on track: Track) throws -> [Int] {
        if let bars = data["bars"] as? String {
            let range = try Selection.barRange(bars, in: score)
            let indices = track.notes.indices.filter { range.contains(track.notes[$0].start) }
            guard !indices.isEmpty else {
                throw Failure("No notes start in bars \(bars) on \(track.id).", code: "not_found").located(at: "bars")
            }
            return indices
        }
        let ids: [String]
        if let passage = data["passage"] as? String {
            guard let link = score.passages.first(where: { $0.id == passage && $0.trackID == track.id }) else {
                throw Failure("Unknown passage \(passage) on \(track.id).", code: "not_found").located(at: "passage")
            }
            ids = link.noteIDs
        } else {
            ids = try data.required("noteIDs")
        }
        var wanted = Set(ids)
        guard wanted.count == ids.count else { throw Failure("Select each note ID once.").located(at: "noteIDs") }
        let indices = track.notes.indices.filter { wanted.remove(track.notes[$0].id) != nil }
        if let missing = ids.firstIndex(where: wanted.contains) {
            let location = data["passage"] == nil ? "noteIDs[\(missing)]" : "passage"
            throw Failure("Unknown note \(ids[missing]) on \(track.id).", code: "not_found").located(at: location)
        }
        return indices
    }

    private mutating func editSelection(_ name: String, _ data: JSON) throws -> JSON {
        let index = try trackIndex(data, key: "track")
        let track = score.tracks[index]
        let indices = try selectedNotes(data, on: track)
        if name == "loop.selection" || name == "notes.duplicate" {
            let notes = indices.map { track.notes[$0] }
            guard let start = notes.map(\.start).min(), let end = notes.map({ $0.start + $0.duration }).max() else {
                throw Failure("Select at least one note.")
            }
            if name == "loop.selection" {
                score.loopStart = start
                score.loopEnd = end
                score.loopEnabled = true
                return score.loopSummary
            }
            let target = try data["target"] == nil ? index : trackIndex(data, key: "target")
            let destination = score.tracks[target]
            guard (track.percussion == nil) == (destination.percussion == nil) else {
                throw Failure("Copy named percussion between mapped staves. Choose a compatible track.").located(at: "target")
            }
            let tick = try data["start"] == nil ? end : data.position("start", in: score)
            guard tick <= score.lengthTicks - (end - start) else {
                throw Failure("Move the first copied attack earlier or extend the score.",
                              details: ["maxStart": score.lengthTicks - (end - start)]).located(at: "start")
            }
            try reserve(notes.count)
            let transpose = data["transpose"] as? Int ?? 0
            if track.percussion != nil, transpose != 0 {
                throw Failure("Named hits cannot be transposed. Choose a hit with note.set.").located(at: "transpose")
            }
            var copy = Track(notes: notes)
            for i in copy.notes.indices {
                var pitch = copy.notes[i].pitch + transpose
                if let hit = track.percussionHit(notes[i].pitch) {
                    guard let replacement = destination.percussion?.first(where: { $0.id == hit.id }) else {
                        throw Failure("\(destination.name) has no hit for \(hit.name).").located(at: "target")
                    }
                    pitch = replacement.pitch
                }
                guard (0...127).contains(pitch) else {
                    throw Failure("Transposition puts note \(notes[i].id) outside MIDI range.",
                                  details: ["noteID": notes[i].id]).located(at: "transpose")
                }
                copy.notes[i].pitch = pitch
                copy.notes[i].start += tick - start
                copy.notes[i].id = UUID().uuidString
            }
            copy.clearBrokenTies()
            score.tracks[target].notes.append(contentsOf: copy.notes)
            return ["ids": copy.notes.map(\.id), "track": score.tracks[target].id, "start": tick, "count": notes.count]
        }
        if name == "motif.capture" {
            guard track.percussion == nil else {
                throw Failure("Piano sketches cannot retain named percussion. Use notes.duplicate to copy these hits.")
            }
            let id = data["id"] as? String ?? UUID().uuidString
            guard !score.motifs.contains(where: { $0.id == id }) else { throw Failure("Duplicate sketch \(id)") }
            try reserve(indices.count)
            guard let result = score.capture(indices.map { track.notes[$0] }, on: track, id: id,
                                             name: data["name"] as? String, text: data["text"] as? String ?? "") else {
                throw Failure("Select notes to capture.")
            }
            score.motifs.append(result.sketch)
            score.passages.append(result.passage)
            return ["id": id, "ids": result.sketch.notes.map(\.id), "passageID": result.passage.id]
        }
        let ids = indices.map { track.notes[$0].id }
        if name == "notes.remove" {
            let selected = Set(ids)
            score.tracks[index].notes.removeAll { selected.contains($0.id) }
        } else {
            guard data.keys.contains(where: { !["op", "track", "bars", "passage", "noteIDs"].contains($0) }) else {
                throw Failure("Supply a change such as velocity, transpose or shift.")
            }
            let transpose = data["transpose"] as? Int ?? 0
            if track.percussion != nil, transpose != 0 {
                throw Failure("Use hit to change named percussion instead of transpose.").located(at: "transpose")
            }
            let shift = data["shift"] as? Int ?? 0
            if data["velocity"] != nil, data["velocityDelta"] != nil {
                throw Failure("Choose velocity or velocityDelta.").located(at: "velocityDelta")
            }
            let delta = data["velocityDelta"] as? Int ?? 0
            let sound = track.currentSound
            var notes = track.notes
            for i in indices {
                var note = notes[i]
                note.pitch += transpose
                note.start += shift
                note.velocity += delta
                do {
                    guard (0...127).contains(note.pitch) else {
                        throw Failure("Transposition puts note \(note.id) outside MIDI range.").located(at: "transpose")
                    }
                    guard (0..<score.lengthTicks).contains(note.start) else {
                        throw Failure("Shift puts note \(note.id) outside the score.").located(at: "shift")
                    }
                    guard (1...127).contains(note.velocity) else {
                        throw Failure("Velocity \(note.velocity) on note \(note.id) is outside 1...127.").located(at: "velocityDelta")
                    }
                    notes[i] = try data.note(in: score, updating: note, sound: sound, staff: track.percussion)
                    if data["playbackTechnique"] is String { assignedOverrides.insert(note.id) }
                } catch var failure as Failure {
                    failure.details["noteID"] = note.id
                    throw failure
                }
            }
            score.tracks[index].notes = notes
        }
        return ["ids": ids, "count": ids.count]
    }

    private mutating func editEffect(_ operation: String, _ data: JSON) throws -> JSON {
        func apply(to effects: inout [Plugin]) throws -> JSON {
            let index = data["index"] as? Int ?? effects.count
            let upper = operation == "effect.add" ? effects.count : effects.count - 1
            guard index >= 0, index <= upper else {
                throw Failure("Invalid insert index \(index). This channel has \(effects.count) inserts.",
                              details: ["effectCount": effects.count]).located(at: "index")
            }
            var result: JSON = ["index": index]
            switch operation {
            case "effect.add":
                let component: JSON = try data.required("plugin")
                let plugin: Plugin
                do { plugin = try component.plugin(instrument: false) }
                catch let failure as Failure { throw failure.located(at: "plugin") }
                effects.insert(plugin, at: index)
                result["effect"] = Canto.component(plugin)
            case "effect.set":
                effects[index].bypass = try data.required("bypass")
                result["effect"] = Canto.component(effects[index])
            case "effect.move":
                let destination: Int = try data.required("to")
                guard effects.indices.contains(destination) else {
                    throw Failure("Choose a destination in 0...\(effects.count - 1).").located(at: "to")
                }
                let plugin = effects.remove(at: index)
                effects.insert(plugin, at: destination)
                result["to"] = destination
                result["effect"] = Canto.component(plugin)
            case "effect.remove":
                result["effect"] = Canto.component(effects.remove(at: index))
            default: throw Failure("Unknown insert action \(operation)")
            }
            result["track"] = data["track"]
            result["aux"] = data["aux"]
            return result
        }
        if let id = data["aux"] as? String {
            guard let index = score.auxes.firstIndex(where: { $0.id == id }) else {
                throw Failure("Unknown aux channel \(id)", code: "not_found").located(at: "aux")
            }
            return try apply(to: &score.auxes[index].effects)
        }
        let index = try trackIndex(data, key: "track")
        return try apply(to: &score.tracks[index].effects)
    }

    private mutating func editAux(_ operation: String, _ data: JSON) throws -> JSON {
        let id = data["id"] as? String ?? UUID().uuidString
        let space = (data["space"] as? String).flatMap(ReverbSpace.init(rawValue:))
        if operation == "aux.add" {
            guard score.auxes.count < AuxChannel.limit else {
                throw Failure("A score supports up to \(AuxChannel.limit) aux channels.")
            }
            guard !score.auxes.contains(where: { $0.id == id }) else { throw Failure("Duplicate aux channel \(id)") }
            score.auxes.append(try AuxChannel(id: id, name: data.required("name"), space: space))
        }
        guard let index = score.auxes.firstIndex(where: { $0.id == id }) else {
            throw Failure("Unknown aux channel \(id)", code: "not_found")
        }
        var aux = score.auxes[index]
        if operation == "aux.remove" {
            score.removeAux(id: id)
            return ["id": id, "name": aux.name, "removedInserts": aux.effects.count]
        }
        if operation == "aux.move" {
            let destination: Int = try data.required("index")
            guard score.auxes.indices.contains(destination) else { throw Failure("Aux index outside score") }
            score.auxes.remove(at: index)
            score.auxes.insert(aux, at: destination)
            return ["id": id, "index": destination]
        }
        if let name = data["name"] as? String { aux.name = name }
        if let file = data["impulse"] as? String {
            guard data["space"] == nil else { throw Failure("Choose either impulse or space.") }
            aux.space = .custom
            aux.customImpulse = try loadImpulse(file)
        } else if data["space"] != nil {
            aux.space = space
        }
        if let value = data.number("preDelay") { aux.preDelay = value }
        if let value = data.number("decay") { aux.decay = value }
        if let value = data.number("lowCut") { aux.lowCut = value }
        if let value = data.number("highCut") { aux.highCut = value }
        if let value = data.number("volume") { aux.volume = value }
        if let value = data["mute"] as? Bool { aux.mute = value }
        if let value = data["solo"] as? Bool { aux.solo = value }
        if let effects = data["effects"] as? [JSON] { aux.effects = try effects.map { try $0.plugin(instrument: false) } }
        score.auxes[index] = aux
        return aux.summary
    }

    private mutating func reserve(_ count: Int) throws {
        guard count <= 1_000_000 - generated else { throw Failure("Batch exceeds one million generated events") }
        generated += count
    }

    private mutating func control(_ data: JSON, operation: String) throws -> JSON {
        let index = try trackIndex(data, key: "track")
        let number = data["number"] as? Int ?? 11
        var result: JSON = ["track": score.tracks[index].id, "number": number]
        if operation == "cc.set" || operation == "cc.remove" {
            let tick = try data.position("tick", in: score)
            guard tick < score.lengthTicks else {
                throw Failure("Controller events must precede tick \(score.lengthTicks).").located(at: "tick")
            }
            let count = score.tracks[index].controls.count
            score.tracks[index].controls.removeAll { $0.number == number && $0.tick == tick }
            let replaced = count - score.tracks[index].controls.count
            let value = data["value"] as? Int
            if let value {
                score.tracks[index].controls.append(Control(tick: tick, number: number, value: value))
            } else if replaced == 0 {
                throw Failure("No CC \(number) at \(tick)", code: "not_found")
            }
            score.tracks[index].controls.sort { ($0.tick, $0.number) < ($1.tick, $1.number) }
            result["points"] = value == nil ? 0 : 1
            result["replacedPoints"] = replaced
            result["start"] = tick
            result["end"] = tick
            result["value"] = value
            return result
        }
        let step = data["step"] as? Int ?? 120
        let points: [ControlCurve.Point]
        if operation == "cc.curve" {
            let anchors: [JSON] = try data.required("points")
            points = try anchors.enumerated().map { offset, point in
                do {
                    return try ControlCurve.Point(tick: point.position("tick", in: score),
                                                  value: point.required("value"), step: point["step"] as? Int)
                } catch let failure as Failure {
                    throw failure.located(at: "points[\(offset)]")
                }
            }
            result["anchors"] = points.count
        } else {
            points = try [
                .init(tick: data.position("start", in: score), value: data.required("from")),
                .init(tick: data.position("end", in: score), value: data.required("to"))
            ]
        }
        let curve: ControlCurve
        do {
            curve = try ControlCurve(number: number, step: step, points: points, lengthTicks: score.lengthTicks)
        } catch let issue as ControlCurve.InvalidPoint {
            let key = operation == "cc.curve" ? "points[\(issue.index)].\(issue.field)" : (issue.index == 0 ? "start" : "end")
            throw Failure(issue.message).located(at: key)
        }
        try reserve(curve.eventCount)
        result["replacedPoints"] = curve.replace(in: &score.tracks[index].controls)
        result["points"] = curve.eventCount
        result["start"] = curve.first.tick
        result["end"] = curve.last.tick
        result["from"] = curve.first.value
        result["to"] = curve.last.value
        result["step"] = step
        return result
    }

    private func preparePlacement(_ data: JSON, motif: Motif, transform: MotifTransform,
                                  track: Track) throws -> MotifPlacement {
        let overrides = data["overrides"] as? [JSON] ?? []
        if data["overrides"] != nil, overrides.isEmpty {
            throw Failure("Supply at least one sketch note override.").located(at: "overrides")
        }
        let sound = overrides.isEmpty ? nil : track.currentSound
        var changes = [String: Int]()
        for (index, fields) in overrides.enumerated() {
            let id: String = try fields.required("id")
            guard fields.count > 1 else {
                throw Failure("Specify a change for sketch note \(id).").located(at: "overrides[\(index)]")
            }
            guard changes.updateValue(index, forKey: id) == nil else {
                throw Failure("Override sketch note \(id) only once.").located(at: "overrides[\(index)].id")
            }
        }
        let placement = try transform.prepare(motif, noteIDs: data["noteIDs"] as? [String]) { source in
            guard let index = changes.removeValue(forKey: source.id) else { return source }
            do {
                return try overrides[index].note(in: score, updating: source, relative: true, sound: sound)
            } catch let failure as Failure {
                throw failure.located(at: "overrides[\(index)]")
            }
        }
        if let index = changes.values.min() {
            let id: String = try overrides[index].required("id")
            throw Failure("Sketch note \(id) is missing from the placement of \(motif.id).", code: "not_found")
                .located(at: "overrides[\(index)].id")
        }
        return placement
    }

    private mutating func place(_ data: JSON) throws -> JSON {
        let index = try trackIndex(data, key: "track")
        let id: String = try data.required("id")
        guard let motif = score.motifs.first(where: { $0.id == id }) else {
            throw Failure("Unknown motif \(id)", code: "not_found")
        }
        guard !motif.notes.isEmpty else { throw Failure("Sketch \(id) has no notes. Use motif.note.add first.") }
        let transform = try MotifTransform(
            transpose: data["transpose"] as? Int ?? 0, stretch: data.number("stretch") ?? 1,
            retrograde: data["retrograde"] as? Bool ?? false, invertAround: data["invertAround"] as? Int,
            velocity: data.velocity()
        )
        let spot = try linkedSpot(data["spot"] as? String)
        let placement = try preparePlacement(data, motif: motif, transform: transform, track: score.tracks[index])
        let start: Int
        if let noteID = data["alignNote"] as? String {
            guard let spot, data["start"] == nil else { throw Failure("Use alignNote with spot and omit start.") }
            guard let note = placement.notes.first(where: { $0.id == noteID }) else {
                throw Failure("Sketch note \(noteID) is missing from the placement of \(id).", code: "not_found")
                    .located(at: "alignNote")
            }
            start = spot.start(in: score) - note.start
            guard start >= 0 else { throw Failure("This pickup needs \(-start) more ticks before the spot.") }
        } else if data["start"] != nil {
            start = try data.position("start", in: score)
        } else if let spot {
            start = spot.start(in: score)
        } else {
            throw Failure("Place the sketch at start or specify a spot ID.")
        }
        let count = data["count"] as? Int ?? 1
        try reserve(placement.notes.count * count)
        let first = score.tracks[index].notes.count
        var notes = try score.placeMotif(placement, on: score.tracks[index].id, at: start, count: count,
                                         interval: data["interval"] as? Int, spotID: spot?.id,
                                         passageIDs: data["passageIDs"] as? [String])
        for note in notes where note.playbackTechnique != nil { assignedOverrides.insert(note.id) }
        if transform.retrograde || data["noteIDs"] != nil || data["overrides"] != nil {
            notes.sort(by: Selection.noteOrder)
            score.tracks[index].notes.replaceSubrange(first..., with: notes)
        }
        return ["ids": notes.map(\.id), "start": start, "passageIDs": score.passages.suffix(count).map(\.id)]
    }
}
