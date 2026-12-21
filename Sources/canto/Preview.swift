import Foundation
import ScoreCore

private let sampleLimit = 16

extension Score {
    var loopSummary: JSON { ["start": loopStart, "end": loopEnd, "enabled": loopEnabled, "intro": loopIntro] }

    fileprivate func includeIntent(_ motif: Motif, in value: inout JSON) throws {
        guard let intent = motif.intent else { return }
        if value["intent"] == nil { value["intent"] = try jsonObject(intent) }
        value["guidance"] = sketchGuidance(for: motif)
    }

    func overview(file: String) throws -> JSON {
        func excerpt(_ text: String, limit: Int = 160) -> String {
            let prefix = text.prefix(limit)
            return prefix.endIndex == text.endIndex ? text : String(prefix) + "…"
        }
        let parts: [JSON] = tracks.map { part in
            let sound = part.currentSound
            var value: JSON = ["id": part.id, "name": part.name, "program": part.program, "clef": part.clef.rawValue,
                               "sound": sound.name, "soundID": sound.id, "soundRevision": sound.revision,
                               "sourceStatus": sound.sourceStatus, "fallback": part.percussion == nil ? sound.fallbackName : "Drum Kit",
                               "mute": part.mute, "solo": part.solo,
                               "noteCount": part.notes.count, "controlCount": part.controls.count]
            value.includeStaff(part.percussion, compact: true)
            return value
        }
        let sketches: [JSON] = try motifs.map { motif in
            var value: JSON = ["id": motif.id, "name": excerpt(motif.name), "text": excerpt(motif.text),
                               "durationTicks": motif.durationTicks, "noteCount": motif.notes.count]
            try includeIntent(motif, in: &value)
            return value
        }
        let directions: [JSON] = try orderedSpots.map { spot in
            var value = try describe(spot)
            value["name"] = excerpt(spot.name)
            value["text"] = excerpt(spot.text)
            return value
        }
        let linked = Set(passages.flatMap(\.noteIDs))
        var spans: [String: Range<Int>] = [:]
        if !linked.isEmpty {
            for track in tracks {
                for note in track.notes where linked.contains(note.id) {
                    spans[note.id] = note.start..<(note.start + note.duration)
                }
            }
        }
        let uses: [JSON] = passages.map { passage in
            let notes = passage.noteIDs.compactMap { spans[$0] }
            var value: JSON = ["id": passage.id, "trackID": passage.trackID, "noteCount": passage.noteIDs.count]
            value["motifID"] = passage.motifID
            value["spotID"] = passage.spotID
            if let start = notes.map(\.lowerBound).min(), let end = notes.map(\.upperBound).max() {
                value["bars"] = "\(start / ticksPerBar + 1)-\((end - 1) / ticksPerBar + 1)"
            }
            return value
        }
        return [
            "id": id, "revision": revision, "reference": ["file": file, "projectId": id, "revision": revision] as JSON,
            "title": title, "brief": excerpt(brief, limit: 512), "tempo": tempo, "meter": "\(numerator)/\(denominator)",
            "key": key, "mode": mode.rawValue, "bars": bars, "ppq": Self.ppq, "ticksPerBar": ticksPerBar,
            "lengthTicks": lengthTicks, "duration": seconds(at: lengthTicks), "loop": loopSummary,
            "markers": try jsonObject(markers), "tracks": parts, "motifs": sketches, "spots": directions,
            "passages": uses, "auxes": auxes.map { ["id": $0.id, "name": $0.name] }
        ]
    }

    fileprivate var orderedSpots: [Spot] {
        spots.sorted { ($0.seconds ?? seconds(at: $0.tick)) < ($1.seconds ?? seconds(at: $1.tick)) }
    }

    func position(_ tick: Int) -> String {
        let unit = Score.ppq * 4 / denominator
        return "\(tick / ticksPerBar + 1):\(tick % ticksPerBar / unit + 1):\(tick % unit)"
    }

    fileprivate func describe(_ spot: Spot) throws -> JSON {
        var value = try jsonObject(spot) as? JSON ?? [:]
        let start = spot.start(in: self)
        let end = spot.end(in: self)
        value["anchor"] = spot.seconds == nil ? "music" : "time"
        value["tick"] = start
        value["position"] = position(start)
        value["elapsedSeconds"] = spot.seconds ?? seconds(at: start)
        value["outsideScore"] = (spot.endSeconds ?? spot.seconds ?? 0) > seconds(at: lengthTicks)
        if let end {
            value["endTick"] = end
            value["endPosition"] = position(end)
            value["endElapsedSeconds"] = spot.endSeconds ?? seconds(at: end)
        }
        return value
    }
}

extension Track {
    var channelSummary: JSON {
        var item = partSummary
        item["clef"] = clef.rawValue
        item["mute"] = mute
        item["solo"] = solo
        item["volume"] = volume
        item["pan"] = pan
        item["effects"] = effects.map(Canto.component)
        return item
    }
}

extension AuxChannel {
    var summary: JSON {
        var info: JSON = [
            "id": id, "name": name, "space": space?.rawValue as Any, "preDelay": preDelay,
            "decay": decay, "lowCut": lowCut, "highCut": highCut, "volume": volume,
            "mute": mute, "solo": solo, "effects": effects.map(Canto.component)
        ]
        if let impulse = customImpulse {
            info["customImpulse"] = ["name": impulse.name, "channels": impulse.channels,
                                     "frames": impulse.samples.count / (MemoryLayout<Float>.size * impulse.channels)] as JSON
        }
        return info
    }
}

extension Canto {
    static func component(_ plugin: Plugin) -> JSON {
        ["type": plugin.type, "subtype": plugin.subtype, "manufacturer": plugin.manufacturer,
         "name": plugin.name, "bypass": plugin.bypass, "hasState": plugin.state != nil]
    }

    static func document(_ score: Score, compact: Bool = false, exact: Bool = false, context: Score? = nil) throws -> JSON {
        var stripped = score
        for index in stripped.motifs.indices {
            stripped.motifs[index].notes.sort(by: Selection.noteOrder)
        }
        if compact {
            stripped.auxes = []
            for index in stripped.tracks.indices {
                stripped.tracks[index].instrument = nil
                stripped.tracks[index].effects = []
            }
        }
        guard var document = try jsonObject(stripped) as? JSON, var tracks = document["tracks"] as? [JSON],
              var motifs = document["motifs"] as? [JSON] else {
            throw Failure("Could not encode the score", code: "encoding")
        }
        func includeMarks(_ source: [Note], track: Track? = nil, bass: Set<String>? = nil, in part: inout JSON) {
            guard var notes = part["notes"] as? [JSON] else { return }
            let names = Dictionary((track?.currentSound.techniques ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            for i in notes.indices {
                notes[i]["marks"] = source[i].marks.map(\.rawValue)
                let hit = track?.percussionHit(source[i].pitch)
                hit?.describeNote(in: &notes[i])
                if exact {
                    notes[i]["position"] = score.position(source[i].start)
                    if hit == nil { notes[i]["pitchName"] = source[i].spelling ?? score.pitchName(source[i].pitch) }
                }
                if let bass { notes[i]["staff"] = bass.contains(source[i].id) ? "bass" : "treble" }
                if let id = source[i].playbackTechnique, let name = names[id] {
                    notes[i]["playbackTechniqueName"] = name
                }
            }
            part["notes"] = notes
        }
        for (index, motif) in stripped.motifs.enumerated() {
            includeMarks(motif.notes, bass: Set(motif.bassNoteIDs), in: &motifs[index])
            motifs[index]["durationTicks"] = motif.durationTicks
            try (context ?? score).includeIntent(motif, in: &motifs[index])
        }
        for (index, track) in score.tracks.enumerated() {
            includeMarks(track.notes, track: track, in: &tracks[index])
            tracks[index].includeStaff(track.percussion)
            if exact {
                let keys: Set<String> = ["id", "name", "clef", "program", "notes", "controls", "hits", "staffLines"]
                tracks[index] = tracks[index].filter { keys.contains($0.key) }
                continue
            }
            guard compact else { continue }
            tracks[index]["percussion"] = nil
            if var pin = track.sound {
                pin.instrument = nil
                tracks[index]["sound"] = try jsonObject(pin)
            }
            tracks[index]["instrument"] = track.instrument.map(component)
            tracks[index]["effects"] = track.effects.map(component)
        }
        document["tracks"] = tracks
        if exact { document["brief"] = nil }
        document["motifs"] = motifs
        document["spots"] = try score.orderedSpots.map(score.describe)
        if compact { document["auxes"] = score.auxes.map(\.summary) }
        return document
    }

    static func compact(_ results: [JSON]) -> [JSON] {
        var remaining = sampleLimit
        var remainingPassages = sampleLimit
        return results.prefix(sampleLimit).map { result in
            guard let ids = result["ids"] as? [String] else { return result }
            var summary = result
            summary["count"] = ids.count
            summary["ids"] = Array(ids.prefix(remaining))
            remaining -= min(remaining, ids.count)
            if let links = result["passageIDs"] as? [String] {
                summary["passageCount"] = links.count
                summary["passageIDs"] = Array(links.prefix(remainingPassages))
                remainingPassages -= min(remainingPassages, links.count)
            }
            return summary
        }
    }
}

private func changes<T: Identifiable & Equatable>(
    _ old: [T], _ new: [T], including ids: Set<String> = [], describe: (T?, T?) throws -> JSON
) rethrows -> JSON? where T.ID == String {
    guard !ids.isEmpty || old != new else { return nil }
    let before = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
    let after = Dictionary(uniqueKeysWithValues: new.map { ($0.id, $0) })
    var sample: [JSON] = []
    var count = 0
    for item in new + old.filter({ after[$0.id] == nil }) {
        let previous = before[item.id]
        let current = after[item.id]
        guard ids.contains(item.id) || previous != current else { continue }
        count += 1
        guard sample.count < sampleLimit else { continue }
        var change = try describe(previous, current)
        change["id"] = item.id
        change["action"] = previous == nil ? "added" : (current == nil ? "removed" : "updated")
        sample.append(change)
    }
    return count == 0 ? nil : ["count": count, "sample": sample]
}

private struct SketchNote: Identifiable, Equatable {
    let note: Note
    let staff: String
    var id: String { note.id }

    static func notes(_ motif: Motif?) -> [Self] {
        guard let motif else { return [] }
        let bass = Set(motif.bassNoteIDs)
        return motif.notes.sorted(by: Selection.noteOrder).map {
            Self(note: $0, staff: bass.contains($0.id) ? "bass" : "treble")
        }
    }

    func summary() throws -> JSON {
        var value = try jsonObject(note) as? JSON ?? [:]
        value["marks"] = note.marks.map(\.rawValue)
        value["staff"] = staff
        return value
    }
}

extension Editor {
    private func previewComposition(from original: Score, in result: inout JSON) throws {
        func excerpt(_ text: String) -> String { text.count <= 512 ? text : String(text.prefix(512)) + "…" }
        func sketch(_ motif: Motif, in score: Score) throws -> JSON {
            var value: JSON = ["name": excerpt(motif.name), "text": excerpt(motif.text),
                               "durationTicks": motif.durationTicks, "noteCount": motif.notes.count]
            value["length"] = motif.length
            try score.includeIntent(motif, in: &value)
            return value
        }
        func spot(_ item: Spot, in score: Score) throws -> JSON {
            var value = try score.describe(item)
            value["name"] = excerpt(item.name)
            value["text"] = excerpt(item.text)
            return value
        }
        func passage(_ item: Passage) -> JSON {
            var value: JSON = ["trackID": item.trackID, "noteCount": item.noteIDs.count,
                               "noteIDs": Array(item.noteIDs.prefix(sampleLimit))]
            value["motifID"] = item.motifID
            value["spotID"] = item.spotID
            return value
        }
        if original.brief != score.brief {
            result["briefChange"] = ["before": excerpt(original.brief), "after": excerpt(score.brief)]
        }
        let sketches = RevisionReview.changedSketchIDs(previous: original, current: score)
        result["motifChanges"] = try changes(original.motifs, score.motifs, including: Set(sketches)) { old, new in
            var value: JSON = [:]
            value["before"] = try old.map { try sketch($0, in: original) }
            value["after"] = try new.map { try sketch($0, in: score) }
            value["noteChanges"] = try changes(SketchNote.notes(old), SketchNote.notes(new)) { previous, current in
                var note: JSON = [:]
                note["before"] = try previous?.summary()
                note["after"] = try current?.summary()
                return note
            }
            return value
        }
        result["spotChanges"] = try changes(original.spots, score.spots) { old, new in
            var value: JSON = [:]
            value["before"] = try old.map { try spot($0, in: original) }
            value["after"] = try new.map { try spot($0, in: score) }
            return value
        }
        result["passageChanges"] = changes(original.passages, score.passages) { old, new in
            var value: JSON = [:]
            value["before"] = old.map(passage)
            value["after"] = new.map(passage)
            return value
        }
    }

    func preview(from original: Score) throws -> JSON {
        var sample: [JSON] = []
        var tracks: [JSON] = []
        var counts = ["added": 0, "updated": 0, "removed": 0]
        var changed = 0
        let before = Dictionary(uniqueKeysWithValues: original.tracks.enumerated().map { ($1.id, ($0, $1)) })
        let after = Dictionary(uniqueKeysWithValues: score.tracks.enumerated().map { ($1.id, ($0, $1)) })
        let removed = original.tracks.filter { after[$0.id] == nil }
        for track in score.tracks + removed {
            let old = before[track.id]
            let new = after[track.id]
            if old?.0 == new?.0, old?.1 == new?.1 { continue }
            changed += 1
            if tracks.count < sampleLimit {
                let action = old == nil ? "added" : (new == nil ? "removed" : "updated")
                var item = track.channelSummary
                item["action"] = action
                item["noteCount"] = track.notes.count
                item["controlCount"] = track.controls.count
                item["index"] = new?.0
                tracks.append(item)
            }
            func record(_ note: Note, _ action: String) throws {
                counts[action, default: 0] += 1
                if sample.count < sampleLimit {
                    var value = try jsonObject(note) as? JSON ?? [:]
                    value["marks"] = note.marks.map(\.rawValue)
                    let source = action == "removed" ? old?.1 : new?.1
                    var entry: JSON = ["track": track.id, "action": action]
                    if let hit = source?.percussionHit(note.pitch) {
                        hit.describeNote(in: &value)
                    } else {
                        entry["pitchName"] = note.spelling ?? score.pitchName(note.pitch)
                    }
                    entry["note"] = value
                    sample.append(entry)
                }
            }
            var previous = Dictionary(uniqueKeysWithValues: (old?.1.notes ?? []).map { ($0.id, $0) })
            for note in new?.1.notes ?? [] {
                let prior = previous.removeValue(forKey: note.id)
                if prior != note { try record(note, prior == nil ? "added" : "updated") }
            }
            for note in old?.1.notes ?? [] where previous[note.id] != nil { try record(note, "removed") }
        }
        var result: JSON = [
            "id": score.id, "title": score.title, "tempo": score.tempo, "bars": score.bars,
            "key": score.key, "mode": score.mode.rawValue,
            "numerator": score.numerator, "denominator": score.denominator, "ticksPerBar": score.ticksPerBar,
            "markerCount": score.markers.count, "motifCount": score.motifs.count,
            "loop": score.loopSummary, "auxes": score.auxes.map(\.summary),
            "trackChanges": changed, "tracks": tracks, "noteChanges": counts, "notes": sample, "sampleLimit": sampleLimit
        ]
        try previewComposition(from: original, in: &result)
        return result
    }
}
