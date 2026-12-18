import Foundation
import ScoreCore
import Orchestra

struct Selection {
    let score: Score
    let ticks: Range<Int>

    static func noteOrder(_ lhs: Note, _ rhs: Note) -> Bool {
        (lhs.start, lhs.pitch, lhs.id) < (rhs.start, rhs.pitch, rhs.id)
    }

    static func barRange(_ text: String, in score: Score) throws -> Range<Int> {
        let bounds = text.split(separator: "-", omittingEmptySubsequences: false)
        guard (1...2).contains(bounds.count), let first = Int(bounds[0]), let last = Int(bounds[bounds.count - 1]),
              first >= 1, first <= last, last <= score.bars else {
            throw Failure("Use --bars A or --bars A-B within 1...\(score.bars)")
        }
        return (first - 1) * score.ticksPerBar ..< last * score.ticksPerBar
    }

    func openingControls(from source: Score) -> JSON {
        let selected = Set(score.tracks.map(\.id))
        var controls: JSON = [:]
        for track in source.tracks where selected.contains(track.id) {
            var previous: [Int: Control] = [:]
            for point in track.controls where point.tick < ticks.lowerBound {
                if let old = previous[point.number], old.tick > point.tick { continue }
                previous[point.number] = point
            }
            var values: JSON = [:]
            for (number, event) in previous {
                values[String(number)] = ["tick": event.tick, "value": event.value]
            }
            controls[track.id] = values
        }
        return controls
    }

    init(_ source: Score, arguments: JSON) throws {
        var value = source
        if let id = arguments["track"] as? String {
            guard let track = value.tracks.first(where: { $0.id == id }) else {
                throw Failure("Unknown track \(id)", code: "not_found")
            }
            value.tracks = [track]
        }
        if let text = arguments["bars"] as? String {
            let range = try Self.barRange(text, in: source)
            ticks = range
            for i in value.tracks.indices {
                value.tracks[i].notes.removeAll { $0.start >= range.upperBound || $0.start + $0.duration <= range.lowerBound }
                value.tracks[i].notes.sort(by: Self.noteOrder)
                value.tracks[i].controls.removeAll { !range.contains($0.tick) }
                value.tracks[i].controls.sort { ($0.tick, $0.number) < ($1.tick, $1.number) }
            }
            value.markers.removeAll {
                !range.contains($0.tick) && !($0.tick == source.lengthTicks && range.upperBound == source.lengthTicks)
            }
        } else {
            ticks = 0..<source.lengthTicks
        }
        score = value
    }

    func analysis(in source: Score, playback: Bool, sounds: SoundLookup) throws -> JSON {
        var warnings: [JSON] = []
        var tracks: [JSON] = []
        let originals = Dictionary(uniqueKeysWithValues: source.tracks.map { ($0.id, $0) })
        let available = score.tracks.contains(where: { $0.instrument != nil }) ? AUHost.available() : []
        for track in score.tracks {
            let notes = track.notes.sorted(by: Self.noteOrder)
            let ends = notes.map { $0.start + $0.duration }.sorted()
            let range = Instrument.lookup(track.program).suggestedRange
            let original = originals[track.id] ?? track
            let sound = original.playbackSound
            let percussion = sound.hasPercussionRanges
            let inspect = original.sound != nil || playback || percussion || notes.contains {
                $0.playbackTechnique != nil || $0.marks.contains(where: { !$0.isLegacy })
            }
            let plan = inspect ? original.playbackPlan(in: ticks) : []
            let attacks = percussion ? Dictionary(uniqueKeysWithValues: plan.map { ($0.noteID, $0) }) : [:]
            let owners = percussion ? original.articulationControllerIDs : [:]
            var hasVerifiedRange = false
            var last: [Int: Note] = [:]
            var ended = 0, peak = 0
            var firstCollision: Int?
            for (index, note) in notes.enumerated() {
                while ended < ends.count && ends[ended] <= note.start { ended += 1 }
                let voices = index + 1 - ended
                if voices > 1, firstCollision == nil { firstCollision = note.start }
                peak = max(peak, voices)
                if let event = attacks[owners[note.id] ?? note.id],
                   let playable = sound.percussionPitches(for: event.trigger) {
                    hasVerifiedRange = true
                    if !playable.contains(event.pitch) {
                        warnings.append(["code": "range", "track": track.id, "note": note.id,
                                         "pitch": score.pitchName(event.pitch), "tick": note.start,
                                         "source": "patch", "playablePitches": playable.sorted()])
                    }
                } else if let range, !range.contains(note.pitch) {
                    warnings.append(["code": "range", "track": track.id, "note": note.id,
                                     "pitch": score.pitchName(note.pitch), "tick": note.start])
                }
                if let previous = last[note.pitch], previous.start + previous.duration > note.start {
                    warnings.append(["code": "unison_overlap", "track": track.id, "note": note.id,
                                     "previous": previous.id, "tick": note.start])
                    if previous.start + previous.duration >= note.start + note.duration { continue }
                }
                last[note.pitch] = note
            }
            if (56...60).contains(track.program) || (64...79).contains(track.program), let tick = firstCollision {
                let ids = notes.prefix { $0.start <= tick }.filter { $0.start + $0.duration > tick }.map(\.id)
                warnings.append(["code": "multiple_voices", "track": track.id, "peakVoices": peak,
                                 "tick": tick, "bar": tick / score.ticksPerBar + 1, "noteIDs": ids])
            }
            var item = track.partSummary
            item["notes"] = notes.count
            item["peakVoices"] = peak
            if let plugin = original.instrument, !available.contains(where: {
                $0.type == plugin.type && $0.subtype == plugin.subtype && $0.manufacturer == plugin.manufacturer
            }) {
                let message = plugin.bypass ? "The missing instrument is bypassed. This part uses built-in playback."
                    : "Install this instrument or set track.set bypass to true."
                warnings.append(["code": "missing_instrument", "track": track.id, "name": plugin.name,
                                 "bypass": plugin.bypass, "message": message])
            }
            if inspect {
                let issues = original.playbackIssues(in: plan, range: ticks)
                if playback {
                    let sound = original.currentSound
                    item["sound"] = try sound.playbackDetails(using: sounds, plan: plan)
                    item["playbackBlocked"] = !issues.isEmpty
                    var events = try jsonObject(plan) as? [JSON] ?? []
                    let names = Dictionary(sound.techniques.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
                    for i in events.indices {
                        if let id = plan[i].requestedTechnique {
                            let name = names[id] ?? plan[i].requestedTechniqueName
                            events[i]["requestedTechniqueName"] = name
                            if plan[i].playbackTechnique != nil { events[i]["playbackTechniqueName"] = name }
                        }
                        if !issues.isEmpty {
                            events[i]["trigger"] = nil
                            events[i]["blocked"] = true
                        }
                    }
                    item["playback"] = events
                }
                warnings.append(contentsOf: issues.map { $0.failure(in: source).diagnostic })
                let overrides = original.overrideIssues(in: source)
                if !overrides.isEmpty {
                    let visible = Set(notes.map(\.id)).union(plan.map(\.noteID))
                    warnings.append(contentsOf: overrides.filter { visible.contains($0.noteID) }.map { $0.failure.diagnostic })
                }
                var reported = Set<Articulation>()
                for event in plan {
                    for effective in event.mappings where reported.insert(effective.written).inserted {
                        let row = original.playbackSound.mapping(for: effective.written)
                        let unverified = row.trigger.kind == .unverified
                        guard unverified || row.match != .exact &&
                            (!row.written.isLegacy || original.playbackSound.mappings.contains(row)) else { continue }
                        warnings.append(["code": unverified ? "unverified_trigger" : "technique_match",
                                         "track": track.id, "note": event.noteID, "tick": event.start,
                                         "bar": event.start / score.ticksPerBar + 1, "written": row.written.rawValue,
                                         "requested": row.technique, "playsAs": effective.technique, "match": row.match.rawValue])
                    }
                }
            }
            if let range, !hasVerifiedRange {
                item["suggestedRange"] = [score.pitchName(range.lowerBound), score.pitchName(range.upperBound)]
            }
            if let low = notes.map(\.pitch).min(), let high = notes.map(\.pitch).max() {
                item["range"] = [score.pitchName(low), score.pitchName(high)]
            }
            tracks.append(item)
        }
        return ["tracks": tracks, "auxes": source.auxes.map(\.summary), "warnings": warnings, "loop": source.loopSummary]
    }
}
