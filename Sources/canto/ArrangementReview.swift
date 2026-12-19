import ScoreCore

struct ArrangementReview {
    let score: Score
    let firstChange: Int?
    let metadata: JSON

    init(_ source: Score, ranges: [String]) throws {
        let bar = source.ticksPerBar
        let spans = try ranges.enumerated().map { index, text in
            let ticks = try Selection.barRange(text, in: source, field: "arrangement[\(index)]")
            return (ticks.lowerBound / bar + 1)...(ticks.upperBound / bar)
        }
        let arrangement = try BarArrangement(source, bars: spans)
        score = arrangement.score
        func label(_ range: Range<Int>) -> String {
            let first = range.lowerBound / bar + 1
            let last = range.upperBound / bar
            return first == last ? String(first) : "\(first)-\(last)"
        }
        let segments: [JSON] = arrangement.segments.map { segment in
            let a = segment.source
            let b = segment.destination
            return [
                "sourceBars": label(a), "bars": label(b),
                "sourceStart": a.lowerBound, "sourceEnd": a.upperBound,
                "start": b.lowerBound, "end": b.upperBound,
                "sourceStartSeconds": source.seconds(at: a.lowerBound),
                "sourceEndSeconds": source.seconds(at: a.upperBound),
                "startSeconds": source.seconds(at: b.lowerBound), "endSeconds": source.seconds(at: b.upperBound)
            ]
        }
        var info: JSON = ["sourceBars": source.bars, "bars": score.bars, "segments": segments,
                          "duration": score.seconds(at: score.lengthTicks)]
        let divergence = arrangement.segments.first { $0.source != $0.destination }
        firstChange = divergence?.destination.lowerBound ?? (score.bars < source.bars ? score.lengthTicks : nil)
        if let firstChange {
            var change: JSON = ["bar": firstChange / bar + 1, "tick": firstChange,
                                "seconds": source.seconds(at: firstChange)]
            if let divergence { change["sourceBar"] = divergence.source.lowerBound / bar + 1 }
            info["firstChange"] = change
        }
        metadata = info
    }
}
