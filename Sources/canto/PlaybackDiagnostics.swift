import ScoreCore
import Orchestra

extension PlaybackIssue {
    func failure(in score: Score) -> Failure {
        var details: JSON = ["kind": kind, "track": trackID, "scope": "track", "noteIDs": noteIDs,
                             "tick": tick, "bar": bar(in: score), "beat": beat(in: score)]
        details["controller"] = controller
        details["pitch"] = pitch
        var guidance = message(in: score)
        if kind == "incompatible_techniques" {
            if noteIDs.count == 1 {
                guidance += " Check the written mappings on \(noteIDs[0]) or set one playbackTechnique with note.set."
            } else {
                guidance += " Use note.set with the same playbackTechnique for \(noteIDs.joined(separator: ", ")) in one edit."
            }
        }
        return Failure(guidance, code: "playback_conflict", details: details)
    }
}

struct OverrideIssue {
    let noteID: String
    let controllingNoteID: String?
    let failure: Failure
}

struct RemovedTechnique {
    let item: PatchTechnique
    let soundID: String
    let automaticMark: Articulation?
}

private extension Note {
    func location(in score: Score) -> JSON {
        ["note": id, "tick": start, "bar": start / score.ticksPerBar + 1,
         "beat": start % score.ticksPerBar / (Score.ppq * 4 / score.denominator) + 1]
    }
}

struct PlaybackRanges {
    struct Warning {
        enum Limit {
            case patch(Set<Int>)
            case instrument(ClosedRange<Int>)
        }

        let note: Note
        let pitch: Int
        let limit: Limit

        func diagnostic(track: String, in score: Score) -> JSON {
            var item = note.location(in: score)
            item["code"] = "range"
            item["track"] = track
            item["pitch"] = score.pitchName(pitch)
            switch limit {
            case .patch(let playable):
                item["source"] = "patch"
                item["playablePitches"] = playable.sorted()
            case .instrument(let range):
                item["source"] = "instrument"
                item["suggestedRange"] = [score.pitchName(range.lowerBound), score.pitchName(range.upperBound)]
            }
            return item
        }
    }

    let suggested: ClosedRange<Int>?
    private(set) var hasVerifiedRange = false
    var canCheck: Bool { suggested != nil || !attacks.isEmpty }
    private let sound: SoundPreset
    private let owners: [String: String]
    private let attacks: [String: NotePlayback]
    private var cached: [(trigger: SoundTrigger?, pitches: Set<Int>?)] = []

    init(_ track: Track, sound: SoundPreset, plan: [NotePlayback]? = nil) {
        self.sound = sound
        suggested = track.percussion == nil ? track.currentSound.suggestedRange : nil
        if track.percussion == nil, sound.hasPercussionRanges {
            owners = track.articulationControllerIDs
            attacks = Dictionary(uniqueKeysWithValues: (plan ?? track.playbackPlan).map { ($0.noteID, $0) })
        } else {
            owners = [:]
            attacks = [:]
        }
    }

    private mutating func playablePitches(_ trigger: SoundTrigger?) -> Set<Int>? {
        if let known = cached.first(where: { $0.trigger == trigger }) { return known.pitches }
        let pitches = sound.percussionPitches(for: trigger)
        cached.append((trigger, pitches))
        return pitches
    }

    mutating func warning(for note: Note) -> Warning? {
        if !attacks.isEmpty, let attack = attacks[owners[note.id] ?? note.id],
           let pitches = playablePitches(attack.trigger) {
            hasVerifiedRange = true
            guard !pitches.contains(attack.pitch) else { return nil }
            return Warning(note: note, pitch: attack.pitch, limit: .patch(pitches))
        }
        guard let suggested, !suggested.contains(note.pitch) else { return nil }
        return Warning(note: note, pitch: note.pitch, limit: .instrument(suggested))
    }
}

extension Track {
    func appendRangeWarnings(in score: Score, to warnings: inout [JSON]) {
        guard !notes.isEmpty else { return }
        var ranges = PlaybackRanges(self, sound: playbackSound)
        guard ranges.canCheck else { return }
        let limit = 128
        var count = 0
        var sample: [PlaybackRanges.Warning] = []
        var omitted: Note?
        for note in notes {
            guard let issue = ranges.warning(for: note) else { continue }
            count += 1
            if sample.count < limit { sample.append(issue) }
            else if omitted == nil { omitted = note }
        }
        sample.sort { Selection.noteOrder($0.note, $1.note) }
        for issue in sample { warnings.append(issue.diagnostic(track: id, in: score)) }
        if let omitted {
            warnings.append(["code": "range_summary", "track": id, "count": count, "reported": limit,
                             "note": omitted.id, "tick": omitted.start,
                             "message": "Showing \(limit) of \(count) range warnings. Analyze this track by bars for all affected note IDs."])
        }
    }

    func overrideIssues(in score: Score) -> [OverrideIssue] {
        guard notes.contains(where: { $0.playbackTechnique != nil }) else { return [] }
        let controllers = articulationControllerIDs
        let preset = currentSound
        let reset = preset.techniqueReset.trigger
        let items = Dictionary(preset.techniques.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return notes.compactMap { note in
            guard let requested = note.playbackTechnique else { return nil }
            let item = items[requested]
            let controller = controllers[note.id]
            if controller == nil, let item, preset.canPlay(item.trigger, reset: reset) { return nil }
            let name = item?.name ?? note.playbackTechniqueName
            var details = note.location(in: score)
            details["track"] = id
            details["requested"] = requested
            details["requestedTechniqueName"] = name
            let failure: Failure
            if let controller {
                details["controllingNoteID"] = controller
                failure = Failure("Note \(note.id) continues a tie controlled by \(controller). " +
                                  "Set playbackTechnique on \(controller), clear it on \(note.id) with null, or untie first.",
                                  code: "tie_continuation", details: details)
            } else {
                let label = name.map { "\($0) (\(requested))" } ?? requested
                failure = Failure("Note \(note.id) requests \(label), unavailable on \(preset.name). " +
                                  "Playback follows the written marks. Restore the sound or set a playable ID or null.",
                                  code: "unavailable_technique", details: details)
            }
            return OverrideIssue(noteID: note.id, controllingNoteID: controller, failure: failure)
        }
    }

    func checkRemovedTechniques(_ removed: [String: RemovedTechnique], in score: Score) throws {
        let preset = currentSound
        let remaining = Set(preset.techniques.map(\.id))
        let missing = removed.filter { !remaining.contains($0.key) }
        guard !missing.isEmpty else { return }
        let affected = notes.filter { note in
            guard let id = note.playbackTechnique else { return false }
            return missing[id] != nil
        }.sorted(by: Selection.noteOrder)
        var inUse = Set(affected.compactMap(\.playbackTechnique))
        let written = Articulation.allCases.compactMap { mark -> String? in
            let row = preset.mappings.first { $0.written == mark }
            let link = missing.values.first { removed in
                if let row { return removed.item.matches(row) }
                return removed.soundID == preset.id && removed.automaticMark == mark
            }
            guard let link, preset.technique(for: mark) == nil else { return nil }
            inUse.insert(link.item.id)
            return mark.rawValue
        }
        guard !affected.isEmpty || !written.isEmpty else { return }
        let noteIDs = affected.map(\.id)
        let references = affected.map { note -> JSON in
            var detail = note.location(in: score)
            detail["techniqueId"] = note.playbackTechnique
            return detail
        }
        let ids = inUse.sorted()
        let names = ids.compactMap { missing[$0]?.item }.map { "\($0.name) (\($0.id))" }
        var message = "Cannot remove \(names.joined(separator: ", ")) from \(name)."
        if !affected.isEmpty {
            let count = affected.count == 1 ? "one note" : "\(affected.count) notes"
            message += " Reassign or clear playbackTechnique on \(count) in this edit " +
                       "(\(noteIDs.prefix(8).joined(separator: ", "))\(affected.count > 8 ? ", …" : ""))."
        }
        if !written.isEmpty {
            message += " Reassign or clear \(written.joined(separator: ", ")) with sound.map in this edit."
        }
        throw Failure(message, details: ["track": id, "techniqueIDs": ids, "written": written,
                                         "count": affected.count, "noteIDs": noteIDs, "notes": references])
    }
}
