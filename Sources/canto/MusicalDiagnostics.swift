import Foundation
import ScoreCore

extension ScoreReview {
    private struct Finding {
        enum Evidence {
            case dynamics(median: Double, local: Double)
            case rhythm([Int])
        }

        let attacks: ArraySlice<Attack>
        let tick: Int
        let evidence: Evidence
    }

    static func diagnose(_ score: Score, arguments: JSON) throws -> JSON {
        let ticks = try (arguments["bars"] as? String).map { try Selection.barRange($0, in: score) } ?? 0..<score.lengthTicks
        let offset = arguments["offset"] as? Int ?? 0
        guard offset >= 0 else { throw Failure("Use a nonnegative offset.") }
        let review = try Self(score, arguments: arguments)
        var findings = review.parts.flatMap { review.findings($0, in: ticks) }
        findings.sort { $0.tick < $1.tick }
        let page = findings.dropFirst(offset).prefix(review.limit)
        var result = review.summary
        result["start"] = ticks.lowerBound
        result["end"] = ticks.upperBound
        result["rules"] = [
            "medians": "Compare the whole track and a local window of the attack plus up to four attacks on each side. Ties count once.",
            "quietAttack": "Velocity at most 24 and at most half both median velocities.",
            "loudAttack": "Velocity at least 112 and at least 32 above both median velocities.",
            "repeatedRhythm": "At least four adjacent bars with two or more identical attack offsets per bar. " +
                "Chords count once. Pitch, velocity and duration may vary. Runs include their full extent across the selection."
        ]
        result["findings"] = page.map { review.describe($0) }
        result["total"] = findings.count
        if offset + page.count < findings.count { result["nextOffset"] = offset + page.count }
        return result
    }

    private func medianVelocity(_ attacks: ArraySlice<Attack>) -> Double {
        let values = attacks.map(\.note.velocity).sorted()
        return Double(values[(values.count - 1) / 2] + values[values.count / 2]) / 2
    }

    private func findings(_ part: Part, in ticks: Range<Int>) -> [Finding] {
        let attacks = part.attacks
        guard !attacks.isEmpty else { return [] }
        let median = medianVelocity(attacks[...])
        let length = score.ticksPerBar
        var result: [Finding] = []
        var first = 0
        var previousBar = -1
        var pattern: [Int] = []
        func finishRun(_ end: Int) {
            guard first < end, pattern.count >= 2 else { return }
            let tick = attacks[first].note.start
            let firstBar = tick / length
            guard previousBar - firstBar + 1 >= 4, tick < ticks.upperBound,
                  (previousBar + 1) * length > ticks.lowerBound else { return }
            result.append(Finding(attacks: attacks[first..<end], tick: tick, evidence: .rhythm(pattern)))
        }
        var index = 0
        while index < attacks.count {
            let bar = attacks[index].note.start / length
            let start = index
            var offsets: [Int] = []
            while index < attacks.count, attacks[index].note.start / length == bar {
                let note = attacks[index].note
                if ticks.contains(note.start), note.velocity <= 24 || note.velocity >= 112 {
                    let local = medianVelocity(attacks[max(0, index - 4)..<min(attacks.count, index + 5)])
                    let velocity = Double(note.velocity)
                    if 2 * velocity <= min(median, local) || velocity >= max(median, local) + 32 {
                        result.append(Finding(attacks: attacks[index...index], tick: note.start,
                                              evidence: .dynamics(median: median, local: local)))
                    }
                }
                let offset = note.start % length
                if offsets.last != offset { offsets.append(offset) }
                index += 1
            }
            if bar != previousBar + 1 || offsets != pattern {
                finishRun(start)
                first = start
                pattern = offsets
            }
            previousBar = bar
        }
        finishRun(index)
        return result
    }

    private func describe(_ finding: Finding) -> JSON {
        let attacks = finding.attacks
        let first = attacks[attacks.startIndex]
        let firstBar = finding.tick / score.ticksPerBar + 1
        var item = location(finding.tick)
        item["track"] = first.track
        item["noteIDs"] = attacks.prefix(Self.evidenceLimit).map(\.note.id)
        item["noteCount"] = attacks.count
        if attacks.count > Self.evidenceLimit { item["omittedNoteIDs"] = attacks.count - Self.evidenceLimit }
        switch finding.evidence {
        case let .dynamics(median, local):
            item.merge(describe(first)) { current, _ in current }
            item["kind"] = first.note.velocity <= 24 ? "quietAttack" : "loudAttack"
            item["medianVelocity"] = median
            item["localMedianVelocity"] = local
            item["bar"] = firstBar
        case let .rhythm(offsets):
            addLinks(attacks, to: &item)
            let lastBar = attacks[attacks.endIndex - 1].note.start / score.ticksPerBar + 1
            let ends = offsets.dropFirst() + [score.ticksPerBar + offsets[0]]
            let gaps = zip(ends, offsets).map { $0 - $1 }
            let unit = gaps.reduce(0) { a, b in
                var x = a, y = b
                while y != 0 { (x, y) = (y, x % y) }
                return x
            }
            item["kind"] = "repeatedRhythm"
            item["firstBar"] = firstBar
            item["lastBar"] = lastBar
            item["barCount"] = lastBar - firstBar + 1
            item["endTick"] = lastBar * score.ticksPerBar
            item["offsets"] = Array(offsets.prefix(Self.evidenceLimit))
            item["unitTicks"] = unit
            item["grouping"] = gaps.prefix(Self.evidenceLimit).map { String($0 / unit) }.joined(separator: "+")
            if offsets.count > Self.evidenceLimit { item["omittedOffsets"] = offsets.count - Self.evidenceLimit }
        }
        return item
    }
}
