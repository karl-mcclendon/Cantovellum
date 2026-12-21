import Foundation
import ScoreCore

struct ScoreReview {
    static let evidenceLimit = 128

    struct Attack {
        let note: Note
        let track: String
        let unpitched: Bool
        var end: Int
        var tiedNoteIDs: [String] = []
    }

    struct Part {
        let track: Track
        let unpitched: Bool
        let attacks: [Attack]

        init(_ track: Track) {
            self.track = track
            let sound = track.currentSound
            unpitched = track.percussion != nil || sound.isDrumKit || sound.isBBCDrumKit
            let controllers = track.articulationControllerIDs
            var roots: [String: Int] = [:]
            var attacks: [Attack] = []
            for note in track.notes.sorted(by: Selection.noteOrder) {
                if let root = controllers[note.id], let index = roots[root] {
                    attacks[index].end = note.start + note.duration
                    attacks[index].tiedNoteIDs.append(note.id)
                } else {
                    if note.tieToNext { roots[note.id] = attacks.count }
                    attacks.append(Attack(note: note, track: track.id, unpitched: unpitched, end: note.start + note.duration))
                }
            }
            self.attacks = attacks
        }
    }

    let score: Score
    let parts: [Part]
    let limit: Int
    private let passages: [String: [Int]]

    init(_ score: Score, arguments: JSON) throws {
        self.score = score
        limit = arguments["limit"] as? Int ?? 96
        guard (1...512).contains(limit) else { throw Failure("Choose a limit from 1 to 512.") }
        let id = arguments["track"] as? String
        let tracks = score.tracks.filter { id == nil || $0.id == id }
        if let id, tracks.isEmpty { throw Failure("Unknown track \(id)", code: "not_found") }
        parts = tracks.map(Part.init)
        var lookup: [String: [Int]] = [:]
        for (index, passage) in score.passages.enumerated() where id == nil || passage.trackID == id {
            for noteID in passage.noteIDs { lookup[noteID, default: []].append(index) }
        }
        passages = lookup
    }

    var summary: JSON {
        let tracks: [JSON] = parts.map { part in
            var item: JSON = ["id": part.track.id, "name": part.track.name, "mute": part.track.mute,
                              "solo": part.track.solo, "unpitched": part.unpitched]
            if let hits = part.track.percussion { item["hits"] = hits.map(\.id) }
            return item
        }
        return ["id": score.id, "revision": score.revision, "scope": "written", "tracks": tracks,
                "meter": "\(score.numerator)/\(score.denominator)", "ticksPerBar": score.ticksPerBar,
                "tempo": score.tempo, "ppq": Score.ppq]
    }

    func location(_ tick: Int) -> JSON {
        ["tick": tick, "position": score.position(tick), "seconds": score.seconds(at: tick)]
    }

    func addLinks(_ attacks: ArraySlice<Attack>, to item: inout JSON) {
        var indices = Set<Int>()
        for attack in attacks {
            if let matches = passages[attack.note.id] { indices.formUnion(matches) }
            for id in attack.tiedNoteIDs {
                if let matches = passages[id] { indices.formUnion(matches) }
            }
        }
        let linked = indices.sorted().prefix(Self.evidenceLimit).map { score.passages[$0] }
        item["passageIDs"] = linked.map(\.id)
        item["motifIDs"] = Set(linked.compactMap(\.motifID)).sorted()
        item["spotIDs"] = Set(linked.compactMap(\.spotID)).sorted()
        if indices.count > linked.count { item["omittedPassages"] = indices.count - linked.count }
    }

    func describe(_ attack: Attack) -> JSON {
        let note = attack.note
        var item: JSON = [
            "id": note.id, "track": attack.track, "pitch": note.pitch,
            "pitchName": note.spelling ?? score.pitchName(note.pitch),
            "velocity": note.velocity, "start": note.start, "end": attack.end,
            "tiedNoteIDs": Array(attack.tiedNoteIDs.prefix(Self.evidenceLimit))
        ]
        if attack.unpitched, let hit = parts.first(where: { $0.track.id == attack.track })?.track.percussionHit(note.pitch) {
            item["pitchName"] = nil
            item["hit"] = hit.id
            item["hitName"] = hit.name
        }
        if attack.tiedNoteIDs.count > Self.evidenceLimit {
            item["omittedTiedNotes"] = attack.tiedNoteIDs.count - Self.evidenceLimit
        }
        addLinks([attack], to: &item)
        return item
    }
}
