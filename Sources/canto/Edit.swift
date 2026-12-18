import Foundation
import Orchestra
import ScoreCore

private extension Failure {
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

    func note(in score: Score, updating source: Note? = nil, relative: Bool = false, sound: SoundPreset? = nil) throws -> Note {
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

    func notes(in score: Score, relative: Bool = false, sound: SoundPreset? = nil) throws -> [Note] {
        let entries: [JSON] = try required("notes")
        return try entries.enumerated().map { index, entry in
            do { return try entry.note(in: score, relative: relative, sound: sound) }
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
        let specified = try writtenProgram() ?? source?.program
        let changed = source?.program != specified
        if let source, changed, source.instrument != nil, self["instrument"] == nil, self["sound"] == nil {
            throw Failure("Changing this instrument would replace the Audio Unit. Choose sound default, builtin or a saved sound.")
        }
        guard self["instrument"] == nil || self["sound"] == nil else {
            throw Failure("Provide a saved sound or a raw Audio Unit instrument, not both.")
        }
        guard self["soundRevision"] == nil || self["sound"] != nil else {
            throw Failure("soundRevision requires sound")
        }
        var selected: SoundPreset?
        if let name = self["sound"] as? String {
            selected = try sounds.resolve(name, program: specified ?? (SoundLookup.isSpecial(name) ? 0 : nil),
                                          revision: self["soundRevision"] as? Int)
        } else if self["instrument"] == nil, source == nil || changed {
            let preset = try sounds.resolve("default", program: specified ?? 0)
            if preset.revision > 0 || preset.isDrumKit { selected = preset }
        }
        let program = specified ?? selected?.program ?? 0
        let instrument = selected?.writtenInstrument ?? Instrument.lookup(program)
        var track = source ?? Track(id: self["id"] as? String ?? UUID().uuidString,
                                    name: instrument.name, clef: instrument.clef)
        track.program = program
        if changed { track.clef = instrument.clef }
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
        if let selected { try track.applySound(selected) }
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

    mutating func apply(_ operations: [JSON]) throws -> [JSON] {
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
                var failure = issue.located(at: "operations[\(index)]")
                failure.details["operationIndex"] = index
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
        try score.validate()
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
        case "sound.map", "sound.map.reset", "sound.apply", "sound.template", "sound.technique.set",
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
        case "note.add", "notes.add":
            let index = try trackIndex(data, key: "track")
            let sound = score.tracks[index].currentSound
            let notes = try name == "notes.add" ? data.notes(in: score, sound: sound) : [data.note(in: score, sound: sound)]
            for note in notes where note.playbackTechnique != nil { assignedOverrides.insert(note.id) }
            score.tracks[index].notes.append(contentsOf: notes)
            return ["ids": notes.map(\.id)]
        case "note.set", "note.remove":
            let index = try trackIndex(data, key: "track")
            let id: String = try data.required("id")
            guard let n = score.tracks[index].notes.firstIndex(where: { $0.id == id }) else {
                throw Failure("Unknown note \(id) on track \(score.tracks[index].id)", code: "not_found")
            }
            if name == "note.set" {
                if data["playbackTechnique"] is String { assignedOverrides.insert(id) }
                score.tracks[index].notes[n] = try data.note(in: score, updating: score.tracks[index].notes[n],
                                                            sound: score.tracks[index].currentSound)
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
        case "cc.set", "cc.remove", "cc.ramp":
            return try control(data, ramp: name == "cc.ramp")
        case "motif.define":
            let motif = try Motif(id: data["id"] as? String ?? UUID().uuidString, name: data.required("name"),
                                  notes: data.notes(in: score, relative: true))
            try score.defineMotif(motif)
            return ["id": motif.id]
        case "motif.remove":
            let id: String = try data.required("id")
            guard score.motifs.contains(where: { $0.id == id }) else {
                throw Failure("Unknown motif \(id)", code: "not_found")
            }
            try score.removeMotif(id)
            return ["id": id]
        case "motif.place":
            return try place(data)
        default:
            throw Failure("Unknown operation \(name)")
        }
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

    private mutating func control(_ data: JSON, ramp: Bool) throws -> JSON {
        let index = try trackIndex(data, key: "track")
        let number = data["number"] as? Int ?? 11
        let start = try data.position(ramp ? "start" : "tick", in: score)
        let requested = ramp ? try data.position("end", in: score) : start
        guard start < score.lengthTicks else {
            throw Failure("Controller events must precede tick \(score.lengthTicks).").located(at: ramp ? "start" : "tick")
        }
        guard requested <= score.lengthTicks else {
            throw Failure("Ramp end exceeds tick \(score.lengthTicks).").located(at: "end")
        }
        let end = min(requested, score.lengthTicks - 1)
        var values: [Control] = []
        if ramp {
            guard end > start else {
                throw Failure("CC ramp needs two distinct ticks inside the project.").located(at: "end")
            }
            let step = data["step"] as? Int ?? 120
            try reserve((end - start + step - 1) / step + 1)
            let from: Int = try data.required("from")
            let to: Int = try data.required("to")
            for tick in stride(from: start, to: end, by: step) {
                let fraction = Double(tick - start) / Double(end - start)
                let value = Int((Double(from) + Double(to - from) * fraction).rounded())
                values.append(Control(tick: tick, number: number, value: value))
            }
            values.append(Control(tick: end, number: number, value: to))
        } else if let value = data["value"] as? Int {
            values = [Control(tick: start, number: number, value: value)]
        }
        let count = score.tracks[index].controls.count
        score.tracks[index].controls.removeAll { $0.number == number && (start...end).contains($0.tick) }
        if values.isEmpty && count == score.tracks[index].controls.count {
            throw Failure("No CC \(number) at \(start)", code: "not_found")
        }
        score.tracks[index].controls.append(contentsOf: values)
        score.tracks[index].controls.sort { ($0.tick, $0.number) < ($1.tick, $1.number) }
        return ["points": values.count, "start": start, "end": end]
    }

    private mutating func place(_ data: JSON) throws -> JSON {
        let index = try trackIndex(data, key: "track")
        let id: String = try data.required("id")
        guard let motif = score.motifs.first(where: { $0.id == id }), !motif.notes.isEmpty else {
            throw Failure("Unknown or empty motif \(id)", code: "not_found")
        }
        let start = try data.position("start", in: score)
        let transform = try MotifTransform(
            transpose: data["transpose"] as? Int ?? 0, stretch: data.number("stretch") ?? 1,
            retrograde: data["retrograde"] as? Bool ?? false, invertAround: data["invertAround"] as? Int,
            velocity: data.velocity()
        )
        let count = data["count"] as? Int ?? 1
        try reserve(motif.notes.count * count)
        let first = score.tracks[index].notes.count
        var notes = try score.placeMotif(id, on: score.tracks[index].id, at: start, transform: transform,
                                         count: count, interval: data["interval"] as? Int)
        if transform.retrograde {
            notes.sort(by: Selection.noteOrder)
            score.tracks[index].notes.replaceSubrange(first..., with: notes)
        }
        return ["ids": notes.map(\.id)]
    }
}
