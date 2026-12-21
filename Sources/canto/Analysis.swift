import Foundation
import ScoreCore
import Orchestra

struct Selection {
    let score: Score
    let ticks: Range<Int>

    static func noteOrder(_ lhs: Note, _ rhs: Note) -> Bool {
        (lhs.start, lhs.pitch, lhs.id) < (rhs.start, rhs.pitch, rhs.id)
    }

    static func barRange(_ text: String, in score: Score, field: String? = nil) throws -> Range<Int> {
        let bounds = text.split(separator: "-", omittingEmptySubsequences: false)
        guard (1...2).contains(bounds.count), let first = Int(bounds[0]), let last = Int(bounds[bounds.count - 1]),
              first >= 1, first <= last, last <= score.bars else {
            if let field {
                throw Failure("Use a bar or range within 1...\(score.bars) for \(field).", details: ["path": field])
            }
            throw Failure("Use --bars A or --bars A-B within 1...\(score.bars)")
        }
        return (first - 1) * score.ticksPerBar ..< last * score.ticksPerBar
    }

    static func resolveReference(_ arguments: JSON, in score: Score) throws -> JSON {
        var filters = arguments
        if arguments["field"] != nil {
            let others = ["bars", "track", "motif", "passage", "spot", "tick", "noteIDs"]
            guard !others.contains(where: { arguments[$0] != nil }) else {
                throw Failure("Read the brief separately from music selections.")
            }
        }
        if let tick = arguments["tick"] as? Int {
            guard tick <= score.lengthTicks, arguments["bars"] == nil else {
                throw Failure("Supply a tick within 0...\(score.lengthTicks) or a bar range.")
            }
            filters["bars"] = String(min(score.bars, tick / score.ticksPerBar + 1))
        }
        if let ids = arguments["noteIDs"] as? [String] {
            let source: [Note]
            if let motif = arguments["motif"] as? String {
                guard let sketch = score.motifs.first(where: { $0.id == motif }) else {
                    throw Failure("Unknown sketch \(motif)", code: "not_found")
                }
                source = sketch.notes
            } else if let track = arguments["track"] as? String {
                guard let part = score.tracks.first(where: { $0.id == track }) else {
                    throw Failure("Unknown track \(track)", code: "not_found")
                }
                source = part.notes
            } else {
                throw Failure("Supply the selected noteIDs with a motif or track ID.")
            }
            let wanted = Set(ids)
            guard wanted.count == ids.count else { throw Failure("Select each note ID once.") }
            let notes = source.filter { wanted.contains($0.id) }
            if let missing = wanted.subtracting(notes.map(\.id)).sorted().first {
                throw Failure("Unknown selected note \(missing)", code: "not_found")
            }
            if arguments["motif"] == nil {
                if let bars = filters["bars"] as? String {
                    let range = try barRange(bars, in: score)
                    guard notes.allSatisfy({ $0.start < range.upperBound && $0.start + $0.duration > range.lowerBound }) else {
                        throw Failure("The supplied bar range excludes selected notes.")
                    }
                } else if let start = notes.map(\.start).min(), let end = notes.map({ $0.start + $0.duration }).max() {
                    filters["bars"] = "\(start / score.ticksPerBar + 1)-\((end - 1) / score.ticksPerBar + 1)"
                }
            }
        }
        return filters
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

    func focusedSketchGuidance(in source: Score, arguments: JSON) -> [JSON]? {
        let passage = arguments["passage"] == nil ? nil : score.passages.first
        let spot = arguments["spot"] as? String ?? passage?.spotID
        let bars = arguments["bars"] != nil
        guard spot != nil || passage != nil || bars, source.motifs.contains(where: { $0.intent != nil }) else {
            return nil
        }
        var spots = bars ? Self.spots(in: source, ticks: ticks) : Set<String>()
        if let spot { spots.insert(spot) }
        let notes: Set<String> = bars && !source.passages.isEmpty ? Set(score.tracks.flatMap { $0.notes.map(\.id) }) : []
        let passages = source.passages.filter { item in
            if let passage { return item.id == passage.id }
            if let track = arguments["track"] as? String, item.trackID != track { return false }
            return item.spotID.map(spots.contains) == true || (bars && item.noteIDs.contains(where: notes.contains))
        }
        spots.formUnion(passages.compactMap(\.spotID))
        var linked = Set(passages.compactMap(\.motifID))
        linked.formUnion(source.spots.filter { spots.contains($0.id) }.compactMap(\.motifID))
        let span = spot.flatMap { SketchIntent.Location(spotID: $0).tickRange(in: source) }
        let summaries: [JSON] = source.motifs.compactMap { motif in
            guard let intent = motif.intent else { return nil }
            let applies = linked.contains(motif.id) || intent.scope == .global || intent.locations.contains { location in
                if location.spotID.map(spots.contains) == true { return true }
                guard let target = location.tickRange(in: source) else { return false }
                return (bars && ticks.overlaps(target)) || span?.overlaps(target) == true
            }
            guard applies else { return nil }
            return ["id": motif.id, "name": motif.name, "guidance": source.sketchGuidance(for: motif)]
        }
        return summaries.isEmpty ? nil : summaries
    }

    private static func spots(in score: Score, ticks: Range<Int>) -> Set<String> {
        let window = score.seconds(at: ticks.lowerBound)..<score.seconds(at: ticks.upperBound)
        var spots = Set<String>()
        for spot in score.spots {
            let start = spot.seconds ?? score.seconds(at: spot.tick)
            let end = spot.endSeconds ?? spot.endTick.map { score.seconds(at: $0) }
            if window.contains(start) || (ticks.upperBound == score.lengthTicks && start == window.upperBound) ||
                (start < window.lowerBound && (end ?? start) > window.lowerBound) {
                spots.insert(spot.id)
            }
        }
        return spots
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
        try Self.focusComposition(&value, arguments: arguments, ticks: ticks)
        score = value
    }

    private static func focusComposition(_ score: inout Score, arguments: JSON, ticks: Range<Int>) throws {
        if arguments["exact"] as? Bool == true {
            let keys = ["spot", "motif", "passage", "bars"].filter { arguments[$0] != nil }
            guard keys.count == 1, let key = keys.first,
                  key == "bars" || arguments["track"] == nil,
                  key == "bars" || key == "motif" || arguments["noteIDs"] == nil else {
                throw Failure("Use exact with one spot, sketch, passage, bar range or selection of notes.")
            }
            var selected = (arguments["noteIDs"] as? [String]).map { Set($0) }
            score.auxes = []
            score.markers = []
            score.brief = ""
            if let id = arguments["spot"] as? String {
                score.spots.removeAll { $0.id != id }
                guard !score.spots.isEmpty else { throw Failure("Unknown spot \(id)", code: "not_found") }
            } else { score.spots = [] }
            if let id = arguments["passage"] as? String {
                score.passages.removeAll { $0.id != id }
                guard let passage = score.passages.first else { throw Failure("Unknown passage \(id)", code: "not_found") }
                selected = Set(passage.noteIDs)
                score.tracks.removeAll { $0.id != passage.trackID }
            } else { score.passages = [] }
            if key == "motif" || key == "spot" { score.tracks = [] }
            if let id = arguments["motif"] as? String {
                score.motifs.removeAll { $0.id != id }
                guard !score.motifs.isEmpty else { throw Failure("Unknown sketch \(id)", code: "not_found") }
                if let selected {
                    score.motifs[0].notes.removeAll { !selected.contains($0.id) }
                    score.motifs[0].bassNoteIDs.removeAll { !selected.contains($0) }
                }
            } else { score.motifs = [] }
            if let selected {
                for index in score.tracks.indices {
                    score.tracks[index].notes.removeAll { !selected.contains($0.id) }
                    score.tracks[index].controls = []
                }
            }
            return
        }
        if arguments["field"] as? String == "brief" {
            score.tracks = []
            score.auxes = []
            score.markers = []
            score.motifs = []
            score.spots = []
            score.passages = []
            return
        }
        let keys = ["spot", "motif", "passage"].filter { arguments[$0] != nil }
        guard keys.count <= 1 else { throw Failure("Focus on one spot, motif or passage ID at a time.") }
        if let track = arguments["track"] as? String {
            score.passages.removeAll { $0.trackID != track }
        }
        if let key = keys.first, let id = arguments[key] as? String {
            switch key {
            case "motif":
                score.motifs.removeAll { $0.id != id }
                guard !score.motifs.isEmpty else { throw Failure("Unknown sketch \(id)", code: "not_found") }
                score.passages.removeAll { $0.motifID != id }
            case "spot":
                score.spots.removeAll { $0.id != id }
                guard !score.spots.isEmpty else { throw Failure("Unknown spot \(id)", code: "not_found") }
                score.passages.removeAll { $0.spotID != id }
            default:
                score.passages.removeAll { $0.id != id }
                guard !score.passages.isEmpty else { throw Failure("Unknown passage \(id) in selection", code: "not_found") }
            }
            if key != "spot" {
                var linked = Set(score.passages.compactMap(\.spotID))
                if key == "motif", let intent = score.motifs.first?.intent {
                    linked.formUnion(intent.locations.compactMap(\.spotID))
                }
                score.spots.removeAll { !linked.contains($0.id) && !(key == "motif" && $0.motifID == id) }
            }
            if key != "motif" {
                let linked = Set(score.passages.compactMap(\.motifID) + score.spots.compactMap(\.motifID))
                score.motifs.removeAll { motif in
                    if key == "spot", motif.intent?.locations.contains(where: { $0.spotID == id }) == true { return false }
                    return !linked.contains(motif.id)
                }
            }
            if arguments["bars"] == nil {
                let linked = Set(score.passages.flatMap(\.noteIDs))
                for i in score.tracks.indices {
                    score.tracks[i].notes.removeAll { !linked.contains($0.id) }
                    score.tracks[i].controls = []
                }
                score.markers = []
            }
        } else if arguments["bars"] != nil, !score.spots.isEmpty || !score.passages.isEmpty {
            var spots = Self.spots(in: score, ticks: ticks)
            let notes = Set(score.tracks.flatMap { $0.notes.map(\.id) })
            score.passages.removeAll { passage in
                !passage.noteIDs.contains(where: notes.contains) && passage.spotID.map(spots.contains) != true
            }
            spots.formUnion(score.passages.compactMap(\.spotID))
            score.spots.removeAll { !spots.contains($0.id) }
        }
    }

    func analysis(in source: Score, playback: Bool, sounds: SoundLookup) throws -> JSON {
        var warnings: [JSON] = []
        var tracks: [JSON] = []
        let originals = Dictionary(uniqueKeysWithValues: source.tracks.map { ($0.id, $0) })
        for track in score.tracks {
            let notes = track.notes.sorted(by: Self.noteOrder)
            let ends = notes.map { $0.start + $0.duration }.sorted()
            let original = originals[track.id] ?? track
            let sound = original.playbackSound
            let percussion = sound.hasPercussionRanges
            let inspect = original.sound != nil || playback || percussion || notes.contains {
                $0.playbackTechnique != nil || $0.marks.contains(where: { !$0.isLegacy })
            }
            let plan = inspect ? original.playbackPlan(in: ticks) : []
            var ranges = PlaybackRanges(original, sound: sound, plan: plan)
            var last: [Int: Note] = [:]
            var ended = 0, peak = 0
            var firstCollision: Int?
            for (index, note) in notes.enumerated() {
                while ended < ends.count && ends[ended] <= note.start { ended += 1 }
                let voices = index + 1 - ended
                if voices > 1, firstCollision == nil { firstCollision = note.start }
                peak = max(peak, voices)
                if let issue = ranges.warning(for: note) {
                    warnings.append(issue.diagnostic(track: track.id, in: score))
                }
                if let previous = last[note.pitch], previous.start + previous.duration > note.start {
                    warnings.append(["code": "unison_overlap", "track": track.id, "note": note.id,
                                     "previous": previous.id, "tick": note.start])
                    if previous.start + previous.duration >= note.start + note.duration { continue }
                }
                last[note.pitch] = note
            }
            let assigned = original.currentSound
            let written = assigned.hasInstrumentMetadata ? Instrument.find(assigned.suggestedPartName) : assigned.writtenInstrument
            if original.percussion == nil, let program = written?.program, (56...60).contains(program) || (64...79).contains(program),
               let tick = firstCollision {
                let ids = notes.prefix { $0.start <= tick }.filter { $0.start + $0.duration > tick }.map(\.id)
                warnings.append(["code": "multiple_voices", "track": track.id, "peakVoices": peak,
                                 "tick": tick, "bar": tick / score.ticksPerBar + 1, "noteIDs": ids])
            }
            var item = track.channelSummary
            item["notes"] = notes.count
            item["peakVoices"] = peak
            if let plugin = original.instrument, !AUHost.isRegistered(plugin) {
                let fallback = original.percussion == nil ? assigned.fallbackName : "Drum Kit"
                let message = plugin.bypass ? "The missing plug-in is bypassed. This part uses \(fallback)."
                    : "The app plays \(fallback) temporarily. Use --builtin to preview or instrument.apply to replace the assignment."
                warnings.append(["code": "missing_instrument", "track": track.id, "name": plugin.name,
                                 "instrument": assigned.name, "fallback": fallback,
                                 "bypass": plugin.bypass, "message": message])
            }
            if inspect {
                let issues = original.playbackIssues(in: plan, range: ticks)
                if playback {
                    let sound = original.currentSound
                    let performance = original.percussion == nil ? nil : original.playbackSound
                    var details = try sound.playbackDetails(using: sounds, plan: plan, staffSound: performance)
                    var namedHits: [String: PercussionHit] = [:]
                    if original.percussion != nil {
                        details["fallback"] = "Drum Kit"
                        for note in original.notes { namedHits[note.id] = original.percussionHit(note.pitch) }
                    }
                    item["sound"] = details
                    item["playbackBlocked"] = !issues.isEmpty
                    var events = try jsonObject(plan) as? [JSON] ?? []
                    let names = Dictionary(sound.techniques.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
                    for i in events.indices {
                        namedHits[plan[i].noteID]?.describeNote(in: &events[i])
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
            if let range = ranges.suggested, !ranges.hasVerifiedRange {
                item["suggestedRange"] = [score.pitchName(range.lowerBound), score.pitchName(range.upperBound)]
            }
            if original.percussion == nil, let low = notes.map(\.pitch).min(), let high = notes.map(\.pitch).max() {
                item["range"] = [score.pitchName(low), score.pitchName(high)]
            }
            tracks.append(item)
        }
        return ["tracks": tracks, "auxes": source.auxes.map(\.summary), "warnings": warnings, "loop": source.loopSummary]
    }
}
