import Foundation
import ScoreCore

private let sampleLimit = 16

extension Canto {
    static func compactScore(_ score: Score) throws -> JSON {
        func component(_ plugin: Plugin) -> JSON {
            ["type": plugin.type, "subtype": plugin.subtype, "manufacturer": plugin.manufacturer,
             "name": plugin.name, "bypass": plugin.bypass, "hasState": plugin.state != nil]
        }
        var stripped = score
        for index in stripped.tracks.indices {
            stripped.tracks[index].instrument = nil
            stripped.tracks[index].effects = []
        }
        guard var document = try jsonObject(stripped) as? JSON, var tracks = document["tracks"] as? [JSON] else {
            throw Failure("Could not encode the compact score", code: "encoding")
        }
        for (index, track) in score.tracks.enumerated() {
            tracks[index]["instrument"] = track.instrument.map(component)
            tracks[index]["effects"] = track.effects.map(component)
        }
        document["tracks"] = tracks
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
                var item: JSON = ["id": track.id, "action": action, "name": track.name, "program": track.program,
                                  "noteCount": track.notes.count, "controlCount": track.controls.count]
                item["index"] = new?.0
                tracks.append(item)
            }
            func record(_ note: Note, _ action: String) throws {
                counts[action, default: 0] += 1
                if sample.count < sampleLimit {
                    sample.append(["track": track.id, "action": action, "pitchName": score.pitchName(note.pitch),
                                   "note": try jsonObject(note)])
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
            "loop": ["start": score.loopStart, "end": score.loopEnd, "enabled": score.loopEnabled] as JSON,
            "trackChanges": changed, "tracks": tracks, "noteChanges": counts, "notes": sample, "sampleLimit": sampleLimit
        ]
    }
}
