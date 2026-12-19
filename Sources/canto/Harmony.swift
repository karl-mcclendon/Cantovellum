import Foundation
import ScoreCore

extension ScoreReview {
    static func harmony(_ score: Score, arguments: JSON) throws -> JSON {
        let selectors = ["at", "tick", "seconds", "bars", "start"].filter { arguments[$0] != nil }
        guard selectors.count == 1, (arguments["start"] != nil) == (arguments["end"] != nil) else {
            throw Failure("Choose one instant with at, tick or seconds, or a window with bars or start and end.")
        }
        let start: Int, end: Int
        if let bars = arguments["bars"] as? String {
            let range = try Selection.barRange(bars, in: score)
            start = range.lowerBound
            end = range.upperBound
        } else if let lower = arguments["start"], let upper = arguments["end"] {
            start = try ReviewTime.tick(lower, in: score)
            end = try ReviewTime.tick(upper, in: score)
            guard start < end else { throw Failure("End must be later than start.") }
        } else if let seconds = arguments.number("seconds") {
            start = try ReviewTime.tick(seconds: seconds, in: score)
            end = start
        } else if let point = arguments["at"] ?? arguments["tick"] {
            start = try ReviewTime.tick(point, in: score)
            end = start
        } else {
            throw Failure("Choose a valid instant or window.")
        }
        let review = try Self(score, arguments: arguments)
        return review.frames(start: start, end: end)
    }

    private struct Change {
        var attacks: [Int] = []
        var releases: [Int] = []
    }

    private func frames(start: Int, end: Int) -> JSON {
        let last = start == end || end == score.lengthTicks ? end : end - 1
        let notes = parts.flatMap { part in
            part.attacks.filter { $0.note.start <= last && $0.end >= start }
        }.sorted {
            ($0.note.pitch, $0.track, $0.note.id) < ($1.note.pitch, $1.track, $1.note.id)
        }
        var changes = [start: Change()]
        var active = Set<Int>()
        for (i, attack) in notes.enumerated() {
            let tick = attack.note.start
            if tick < start {
                active.insert(i)
            } else {
                changes[tick, default: Change()].attacks.append(i)
            }
            if attack.end <= last { changes[attack.end, default: Change()].releases.append(i) }
        }

        var result = summary
        var catalog: [String: JSON] = [:]
        var frames: [JSON] = []
        for tick in changes.keys.sorted() {
            guard frames.count < limit, catalog.count < 4096 else {
                result["nextTick"] = tick
                break
            }
            guard let change = changes[tick] else { continue }
            active.subtract(change.releases)
            let holds = active.sorted()
            active.formUnion(change.attacks)
            var frame = location(tick)
            for (key, indices) in [("attacks", change.attacks), ("holds", holds), ("releases", change.releases)] {
                frame[key] = indices.prefix(Self.evidenceLimit).map { i in
                    let id = notes[i].note.id
                    if catalog[id] == nil { catalog[id] = describe(notes[i]) }
                    return id
                }
                if indices.count > Self.evidenceLimit { frame[key + "Count"] = indices.count }
            }
            let pitched = active.sorted().compactMap { notes[$0].unpitched ? nil : notes[$0].note }
            interpret(pitched, silent: active.isEmpty, in: &frame)
            frames.append(frame)
        }
        result["start"] = start
        result["end"] = end
        result["frames"] = frames
        result["notes"] = catalog
        return result
    }

    private static let chords: [[Int]: String] = [
        [0, 4, 7]: "", [0, 3, 7]: "m", [0, 3, 6]: "dim", [0, 4, 8]: "aug",
        [0, 2, 7]: "sus2", [0, 5, 7]: "sus4",
        [0, 4, 7, 9]: "6", [0, 3, 7, 9]: "m6",
        [0, 4, 7, 10]: "7", [0, 4, 7, 11]: "maj7", [0, 3, 7, 10]: "m7",
        [0, 3, 6, 10]: "m7b5", [0, 3, 6, 9]: "dim7", [0, 3, 7, 11]: "m(maj7)",
        [0, 2, 4, 7]: "add9", [0, 2, 3, 7]: "m(add9)", [0, 5, 7, 10]: "7sus4",
        [0, 2, 4, 7, 10]: "9", [0, 2, 4, 7, 11]: "maj9", [0, 2, 3, 7, 10]: "m9"
    ]

    private static let incomplete: [[Int]: String] = [
        [0, 7, 11]: "maj7(no3)", [0, 7, 10]: "7(no3)", [0, 2, 6, 7]: "(add9,#11,no3)",
        [0, 6, 7, 11]: "maj7(#11,no3)",
        [0, 4, 11]: "maj7(no5)", [0, 4, 10]: "7(no5)", [0, 3, 10]: "m7(no5)", [0, 3, 11]: "m(maj7,no5)"
    ]

    private static func chords(_ classes: [Int], names: [String]) -> (candidates: [String], ambiguous: Bool) {
        guard classes.count >= 3 else { return ([], true) }
        var candidates: [String] = []
        for (i, root) in classes.enumerated() {
            let intervals = classes.map { ($0 - root + 12) % 12 }.sorted()
            if let suffix = chords[intervals] {
                candidates.append(names[i] + suffix + (i == 0 ? "" : "/" + names[0]))
            }
        }
        if candidates.isEmpty, let suffix = incomplete[classes.map({ ($0 - classes[0] + 12) % 12 }).sorted()] {
            return ([names[0] + suffix], true)
        }
        return (candidates, candidates.count != 1)
    }

    func progression(_ bars: ArraySlice<StructuralProfile>) -> JSON {
        var changes: [(tick: Int, mask: Int, bass: Int)] = []
        var previous = 0
        for bar in bars {
            guard let frame = bar.sonority else { previous = 0; continue }
            guard frame.mask != previous || frame.bass != changes.last?.bass else { continue }
            changes.append((frame.tick, frame.mask, frame.bass))
            previous = frame.mask
        }
        let count = min(8, changes.count)
        let frames: [JSON] = (0..<count).map { index in
            let frame = changes[index * (changes.count - 1) / max(1, count - 1)]
            let classes = (0..<12).map { ($0 + frame.bass) % 12 }.filter { frame.mask & (1 << $0) != 0 }
            let names = classes.map { String(score.pitchName(60 + $0).prefix { !$0.isNumber }) }
            let chord = Self.chords(classes, names: names)
            var item: JSON = ["bar": frame.tick / score.ticksPerBar + 1, "tick": frame.tick,
                              "bass": names[0], "ambiguous": chord.ambiguous]
            if !chord.candidates.isEmpty { item["candidates"] = chord.candidates }
            if chord.ambiguous { item["pitchClasses"] = names }
            return item
        }
        return ["frames": frames, "omitted": changes.count - count]
    }

    private func interpret(_ notes: [Note], silent: Bool, in frame: inout JSON) {
        var classes: [Int] = []
        var names: [String] = []
        for note in notes {
            let pitch = note.pitch % 12
            if classes.contains(pitch) { continue }
            classes.append(pitch)
            let spelling = score.keySignature.name(note, unicode: false)
            names.append(String(spelling.prefix { !$0.isNumber && $0 != "-" }))
        }
        frame["voicing"] = notes.prefix(Self.evidenceLimit).map { $0.spelling ?? score.pitchName($0.pitch) }
        if notes.count > Self.evidenceLimit { frame["voicingCount"] = notes.count }
        frame["pitchClasses"] = names
        let aboveBass = classes.map { ($0 - classes[0] + 12) % 12 }
        frame["intervalsAboveBass"] = aboveBass
        frame["candidates"] = [String]()
        frame["ambiguous"] = false
        guard let bass = notes.first else {
            frame["kind"] = silent ? "silence" : "unpitched"
            return
        }
        frame["bass"] = bass.spelling ?? score.pitchName(bass.pitch)
        if classes.count == 1 {
            frame["kind"] = "single"
        } else if classes.count == 2 {
            let intervals = ["unison", "minor second", "major second", "minor third", "major third", "perfect fourth",
                             "tritone", "perfect fifth", "minor sixth", "major sixth", "minor seventh", "major seventh"]
            let distance = aboveBass[1]
            frame["kind"] = "dyad"
            frame["interval"] = intervals[distance]
            frame["intervalSemitones"] = distance
        } else {
            let chord = Self.chords(classes, names: names)
            frame["ambiguous"] = chord.ambiguous
            frame["candidates"] = chord.candidates
            frame["kind"] = chord.candidates.isEmpty ? "unclassified" : "chord"
        }
    }
}
