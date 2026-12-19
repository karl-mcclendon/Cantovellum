import Foundation
import ScoreCore

enum ReviewTime {
    static func tick(_ value: Any, in score: Score) throws -> Int {
        var position = value
        if let text = value as? String {
            if let absolute = Int(text) {
                position = absolute
            } else if text.filter({ $0 == ":" }).count == 1 {
                position = text + ":0"
            }
        }
        let tick = try (["position": position] as JSON).position("position", in: score)
        guard (0...score.lengthTicks).contains(tick) else {
            throw Failure("Choose a position between 1:1:0 and \(score.position(score.lengthTicks)).")
        }
        return tick
    }

    static func tick(seconds: Double, in score: Score) throws -> Int {
        guard (0...score.seconds(at: score.lengthTicks)).contains(seconds) else {
            throw Failure("Choose a time within the score.")
        }
        return score.tick(at: seconds)
    }
}

struct ListeningWindow {
    let ticks: Range<Int>
    let automaticJoin: Int?
    let metadata: JSON

    private static func changedTicks(from original: Score, to proposed: Score, track: String?) -> Range<Int>? {
        func audibleParts(_ score: Score) -> Score {
            var copy = score
            if let track { copy.tracks.removeAll { $0.id != track } }
            for i in copy.tracks.indices where copy.tracks[i].notes.contains(where: \.tieToNext) {
                copy.tracks[i].notes = copy.tracks[i].performanceNotes
            }
            return copy
        }
        let review = RevisionReview(previous: audibleParts(original), current: audibleParts(proposed))
        return review.performanceChanged ? nil : review.changedTicks
    }

    init(in score: Score, comparing proposed: Score? = nil, arguments: JSON, maxDuration: Double,
         firstChange: Int? = nil) throws {
        let length = score.lengthTicks
        let bar = score.ticksPerBar
        let capacity = Int((maxDuration * score.tempo * Double(Score.ppq) / 60).rounded(.down))
        let selectors = ["bars", "at", "tick", "seconds", "spot", "start"].filter { arguments[$0] != nil }
        guard selectors.count <= 1, (arguments["start"] == nil) == (arguments["end"] == nil) else {
            throw Failure("Choose one of bars, at, tick, seconds, spot or a start and exclusive end.")
        }

        var requested: Range<Int>
        var point: Int?
        var changes: Range<Int>?
        let join = selectors.isEmpty ? firstChange : nil
        automaticJoin = join
        if let bars = arguments["bars"] as? String {
            requested = try Selection.barRange(bars, in: score)
        } else if let start = arguments["start"], let end = arguments["end"] {
            let from = try ReviewTime.tick(start, in: score)
            let to = try ReviewTime.tick(end, in: score)
            guard from < to else { throw Failure("The end must be later than the start.") }
            requested = from..<to
        } else if let join {
            let context = arguments["context"] as? Int ?? 1
            let before: Int
            if join == length {
                before = min(capacity, max(1, context) * bar)
            } else if capacity < 2 * bar {
                before = context == 0 ? 0 : capacity / 2
            } else {
                before = min(context, capacity / bar / 2) * bar
            }
            let start = max(0, join - before)
            requested = start..<min(length, start + capacity, join + (context + 1) * bar)
        } else if selectors.isEmpty {
            changes = proposed.flatMap { Self.changedTicks(from: score, to: $0, track: arguments["track"] as? String) }
            if let changes {
                let start = bar > capacity ? changes.lowerBound : changes.lowerBound / bar * bar
                let end = ((changes.upperBound - 1) / bar + 1) * bar
                requested = start..<end
            } else {
                requested = 0..<length
            }
        } else {
            let tick: Int
            var until: Int?
            if let id = arguments["spot"] as? String {
                guard let spot = score.spots.first(where: { $0.id == id }) else {
                    throw Failure("Unknown spot \(id)", code: "not_found")
                }
                tick = spot.start(in: score)
                until = spot.end(in: score)
            } else if let seconds = arguments.number("seconds") {
                tick = try ReviewTime.tick(seconds: seconds, in: score)
            } else if let value = arguments["at"] ?? arguments["tick"] {
                tick = try ReviewTime.tick(value, in: score)
            } else {
                throw Failure("Invalid listening position.")
            }
            guard tick < length else { throw Failure("The listening point must be before the end of the score.") }
            point = tick
            let last = min(length, max(tick + 1, until ?? tick))
            let barStart = tick / bar * bar
            let barEnd = ((last - 1) / bar + 1) * bar
            if bar > capacity {
                let start = max(barStart, tick - capacity / 2)
                requested = start..<min(barEnd, max(start + capacity, last))
            } else {
                requested = barStart..<barEnd
            }
        }

        guard requested.upperBound <= length, requested.upperBound <= (proposed?.lengthTicks ?? length) else {
            throw Failure("Choose a listening window that fits both versions.")
        }
        let context = arguments["context"] as? Int ?? (point == nil && changes == nil && join == nil ? 0 : 1)
        let from = requested.lowerBound
        let padding = join == nil ? context * bar : 0
        let left = min(padding, from)
        let right = min(padding, min(length, proposed?.lengthTicks ?? length) - requested.upperBound)
        let step = bar <= capacity ? bar : max(1, min(Score.ppq, capacity / 4))
        let focusEnd: Int
        let start: Int
        let end: Int
        if requested.count <= capacity {
            let room = capacity - requested.count
            let available = room / step
            let before = min(left, max((available + 1) / 2, available - right / step) * step)
            start = from - before
            focusEnd = requested.upperBound
            end = focusEnd + min(right, (room - before) / step * step)
        } else {
            let centered = point != nil && bar > capacity
            let before = centered ? 0 : min(left, capacity / 2 / step * step)
            start = from - before
            let aligned = (start + capacity) / step * step
            end = aligned > from ? aligned : start + capacity
            focusEnd = end
        }
        ticks = start..<end

        let origin = score.seconds(at: start)
        let firstBar = (start / bar + 1) * bar
        var boundaries = [start]
        boundaries += stride(from: firstBar, to: end, by: bar)
        let timeline: [JSON] = boundaries.prefix(128).map { tick in
            let seconds = score.seconds(at: tick)
            return ["tick": tick, "position": score.position(tick), "seconds": seconds, "offsetSeconds": seconds - origin]
        }
        var result: JSON = [
            "start": start, "end": end, "position": score.position(start), "endPosition": score.position(end),
            "startSeconds": origin, "endSeconds": score.seconds(at: end), "focusStart": from, "focusEnd": focusEnd,
            "autoFocused": changes != nil || join != nil,
            "context": context, "timeline": timeline, "tempo": score.tempo, "ticksPerBar": bar, "ppq": Score.ppq,
            "meter": "\(score.numerator)/\(score.denominator)"
        ]
        if timeline.count < boundaries.count { result["timelineTruncated"] = true }
        if let changes {
            result["changeStart"] = changes.lowerBound
            result["changeEnd"] = changes.upperBound
        }
        if let join {
            result["changeStart"] = join
            result["changeOffsetSeconds"] = score.seconds(at: join) - origin
        }
        if let point {
            result["point"] = point
            result["pointOffsetSeconds"] = score.seconds(at: point) - origin
        }
        if focusEnd < requested.upperBound {
            result["next"] = ["start": focusEnd, "end": requested.upperBound, "context": arguments["context"] as? Int ?? 1]
        }
        metadata = result
    }
}
