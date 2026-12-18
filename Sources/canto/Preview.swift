import Foundation
import ScoreCore

private let sampleLimit = 16

extension Score {
    var loopSummary: JSON { ["start": loopStart, "end": loopEnd, "enabled": loopEnabled, "intro": loopIntro] }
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

    static func document(_ score: Score, compact: Bool = false) throws -> JSON {
        var stripped = score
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
        func includeMarks(_ source: [Note], sound: SoundPreset? = nil, in part: inout JSON) {
            guard var notes = part["notes"] as? [JSON] else { return }
            let names = Dictionary((sound?.techniques ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            for i in notes.indices {
                notes[i]["marks"] = source[i].marks.map(\.rawValue)
                if let id = source[i].playbackTechnique, let name = names[id] {
                    notes[i]["playbackTechniqueName"] = name
                }
            }
            part["notes"] = notes
        }
        for index in motifs.indices { includeMarks(score.motifs[index].notes, in: &motifs[index]) }
        for (index, track) in score.tracks.enumerated() {
            includeMarks(track.notes, sound: track.currentSound, in: &tracks[index])
            guard compact else { continue }
            if var pin = track.sound {
                pin.instrument = nil
                tracks[index]["sound"] = try jsonObject(pin)
            }
            tracks[index]["instrument"] = track.instrument.map(component)
            tracks[index]["effects"] = track.effects.map(component)
        }
        document["tracks"] = tracks
        document["motifs"] = motifs
        if compact { document["auxes"] = score.auxes.map(\.summary) }
        return document
    }

    static func compact(_ results: [JSON]) -> [JSON] {
        var remaining = sampleLimit
        return results.prefix(sampleLimit).map { result in
            guard let ids = result["ids"] as? [String] else { return result }
            var summary = result
            summary["count"] = ids.count
            summary["ids"] = Array(ids.prefix(remaining))
            remaining -= min(remaining, ids.count)
            return summary
        }
    }
}

extension Editor {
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
                var item = track.partSummary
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
                    sample.append(["track": track.id, "action": action, "pitchName": note.spelling ?? score.pitchName(note.pitch),
                                   "note": value])
                }
            }
            var previous = Dictionary(uniqueKeysWithValues: (old?.1.notes ?? []).map { ($0.id, $0) })
            for note in new?.1.notes ?? [] {
                let prior = previous.removeValue(forKey: note.id)
                if prior != note { try record(note, prior == nil ? "added" : "updated") }
            }
            for note in old?.1.notes ?? [] where previous[note.id] != nil { try record(note, "removed") }
        }
        return [
            "id": score.id, "title": score.title, "tempo": score.tempo, "bars": score.bars,
            "key": score.key, "mode": score.mode.rawValue,
            "numerator": score.numerator, "denominator": score.denominator, "ticksPerBar": score.ticksPerBar,
            "markerCount": score.markers.count, "motifCount": score.motifs.count,
            "loop": score.loopSummary, "auxes": score.auxes.map(\.summary),
            "trackChanges": changed, "tracks": tracks, "noteChanges": counts, "notes": sample, "sampleLimit": sampleLimit
        ]
    }
}
