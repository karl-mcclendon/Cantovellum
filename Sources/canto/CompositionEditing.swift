import Foundation
import ScoreCore

extension Editor {
    private func motifIndex(_ id: String) throws -> Int {
        guard let index = score.motifs.firstIndex(where: { $0.id == id }) else {
            throw Failure("Unknown sketch \(id)", code: "not_found")
        }
        return index
    }

    func linkedSpot(_ id: String?) throws -> Spot? {
        guard let id else { return nil }
        guard let spot = score.spots.first(where: { $0.id == id }) else {
            throw Failure("Unknown spot \(id)", code: "not_found")
        }
        return spot
    }

    mutating func editMotif(_ name: String, _ data: JSON) throws -> JSON {
        if let key = data["motif"] as? String {
            let index = try motifIndex(key)
            if name == "motif.note.add" {
                let note = try data.note(in: score, relative: true)
                guard !score.motifs[index].notes.contains(where: { $0.id == note.id }) else {
                    throw Failure("Duplicate note \(note.id) in sketch \(key)")
                }
                score.motifs[index].notes.append(note)
                if (data["staff"] as? String).map({ $0 == "bass" }) ?? (note.pitch < 60) {
                    score.motifs[index].bassNoteIDs.append(note.id)
                }
                return ["motif": key, "id": note.id]
            }
            let id: String = try data.required("id")
            guard let n = score.motifs[index].notes.firstIndex(where: { $0.id == id }) else {
                throw Failure("Unknown note \(id) in sketch \(key)", code: "not_found")
            }
            if name == "motif.note.remove" {
                score.motifs[index].notes.remove(at: n)
                score.motifs[index].bassNoteIDs.removeAll { $0 == id }
            } else {
                let source = score.motifs[index].notes[n]
                score.motifs[index].notes[n] = try data.note(in: score, updating: source, relative: true)
                if let staff = data["staff"] as? String {
                    score.motifs[index].bassNoteIDs.removeAll { $0 == id }
                    if staff == "bass" { score.motifs[index].bassNoteIDs.append(id) }
                }
            }
            return ["motif": key, "id": id]
        }
        let id = data["id"] as? String ?? UUID().uuidString
        if name == "motif.define", !score.motifs.contains(where: { $0.id == id }) {
            score.motifs.append(Motif(id: id))
        }
        let index = try motifIndex(id)
        if name == "motif.remove" {
            try score.removeMotif(id)
            return ["id": id]
        }
        if let title = data["name"] as? String { score.motifs[index].name = title }
        if data["text"] != nil { score.motifs[index].text = data["text"] as? String ?? "" }
        if data["length"] != nil { score.motifs[index].length = data["length"] as? Int }
        if let intent = data["intent"] {
            score.motifs[index].intent = intent is NSNull ? nil :
                try JSONDecoder().decode(SketchIntent.self, from: JSONSerialization.data(withJSONObject: intent))
        }
        var result: JSON = ["id": id]
        if let input = data["notes"] as? [JSON] {
            let notes = try data.notes(in: score, relative: true)
            score.motifs[index].notes = notes
            score.motifs[index].bassNoteIDs = zip(input, notes).compactMap { entry, note in
                let bass = (entry["staff"] as? String).map { $0 == "bass" } ?? (note.pitch < 60)
                return bass ? note.id : nil
            }
            result["ids"] = notes.map(\.id)
        }
        return result
    }

    mutating func editSpot(_ name: String, _ data: JSON) throws -> JSON {
        let id = data["id"] as? String ?? UUID().uuidString
        let index = score.spots.firstIndex { $0.id == id }
        var spot: Spot
        if name == "spot.add" {
            guard index == nil else { throw Failure("Duplicate spot \(id)") }
            guard data["seconds"] != nil || data["tick"] != nil else { throw Failure("Supply tick or seconds for the spot.") }
            spot = Spot(id: id, name: "", tick: 0)
        } else if let index {
            if name == "spot.remove" {
                score.removeSpot(id)
                return ["id": id]
            }
            spot = score.spots[index]
        } else {
            throw Failure("Unknown spot \(id)", code: "not_found")
        }
        if data["name"] != nil { spot.name = data["name"] as? String ?? "" }
        if data["text"] != nil { spot.text = data["text"] as? String ?? "" }
        if data["motif"] != nil {
            spot.motifID = data["motif"] as? String
            if let key = spot.motifID { _ = try motifIndex(key) }
        }
        let fixed = data["seconds"] != nil || (data["tick"] == nil && spot.seconds != nil)
        guard fixed ? data["tick"] == nil && data["endTick"] == nil : data["seconds"] == nil && data["endSeconds"] == nil else {
            throw Failure("Use tick/endTick for a musical position or seconds/endSeconds for fixed time. Use one unit per spot.")
        }
        if fixed {
            spot.seconds = data.number("seconds") ?? spot.seconds
            spot.endSeconds = data["endSeconds"] == nil
                ? spot.endSeconds ?? spot.endTick.map { score.seconds(at: $0) } : data.number("endSeconds")
            spot.tick = spot.start(in: score)
            spot.endTick = spot.end(in: score)
        } else {
            if data["tick"] != nil { spot.tick = try data.position("tick", in: score) }
            if data["endTick"] != nil {
                spot.endTick = data["endTick"] is NSNull ? nil : try data.position("endTick", in: score)
            } else {
                spot.endTick = spot.end(in: score)
            }
            spot.seconds = nil
            spot.endSeconds = nil
        }
        if let index { score.spots[index] = spot } else { score.spots.append(spot) }
        return ["id": id, "tick": spot.tick, "elapsedSeconds": spot.seconds ?? score.seconds(at: spot.tick),
                "anchor": spot.seconds == nil ? "music" : "time"]
    }

    mutating func editPassage(_ name: String, _ data: JSON) throws -> JSON {
        let id = data["id"] as? String ?? UUID().uuidString
        let index = score.passages.firstIndex { $0.id == id }
        var passage: Passage
        if name == "passage.add" {
            guard index == nil else { throw Failure("Duplicate passage \(id)") }
            passage = Passage(id: id, trackID: try data.required("track"), noteIDs: try data.required("noteIDs"))
        } else if let index {
            if name == "passage.remove" {
                score.passages.remove(at: index)
                return ["id": id]
            }
            passage = score.passages[index]
        } else {
            throw Failure("Unknown passage \(id)", code: "not_found")
        }
        if let track = data["track"] as? String { passage.trackID = track }
        if let notes = data["noteIDs"] as? [String] { passage.noteIDs = notes }
        if data["motif"] != nil { passage.motifID = data["motif"] as? String }
        if data["spot"] != nil { passage.spotID = data["spot"] as? String }
        guard passage.motifID != nil || passage.spotID != nil else {
            throw Failure("Link a motif or spot to the passage. To detach it, use passage.remove.")
        }
        if let key = passage.motifID { _ = try motifIndex(key) }
        _ = try linkedSpot(passage.spotID)
        guard let track = score.tracks.first(where: { $0.id == passage.trackID }) else {
            throw Failure("Unknown track \(passage.trackID)", code: "not_found")
        }
        let valid = Set(track.notes.map(\.id))
        if let missing = passage.noteIDs.first(where: { !valid.contains($0) }) {
            throw Failure("Unknown note \(missing) on track \(track.id)", code: "not_found")
        }
        if let index { score.passages[index] = passage } else { score.passages.append(passage) }
        return ["id": id]
    }
}
