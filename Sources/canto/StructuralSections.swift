import ScoreCore

private struct Contrast {
    let pitch: Double
    let rhythm: Double
    let register: Double
    let spanChange: Double
    let handoff: Bool
    let density: Double
    let texture: Double
    let silence: Double
    let dynamics: Double

    static func distance(_ a: [Int], _ b: [Int], shift: Int = 0) -> Double {
        let left = a.reduce(0, +), right = b.reduce(0, +)
        guard left > 0, right > 0 else { return left == right ? 0 : 1 }
        var sum = 0.0
        for i in a.indices {
            let j = (i + shift) % a.count
            sum += abs(Double(a[i]) / Double(left) - Double(b[j]) / Double(right))
        }
        return min(1, sum / 2)
    }

    static func harmony(_ a: StructuralProfile, _ b: StructuralProfile, shift: Int) -> Double {
        0.6 * distance(a.chroma, b.chroma, shift: shift) + 0.4 * distance(a.bass, b.bass, shift: shift)
    }

    init(_ a: StructuralProfile, _ b: StructuralProfile, shift: Int = 0) {
        func relative(_ x: Double, _ y: Double) -> Double { abs(x - y) / max(1, x, y) }
        pitch = Self.harmony(a, b, shift: shift)
        rhythm = max(Self.distance(a.rhythm, b.rhythm), min(1, 2 * abs(a.subdivisionShare - b.subdivisionShare)))
        let first = Double(a.bass.reduce(0, +)), last = Double(b.bass.reduce(0, +))
        if first > 0, last > 0 {
            let upper = Double(a.upperTicks) / first - Double(b.upperTicks) / last
            let lower = Double(a.lowerTicks) / first - Double(b.lowerTicks) / last
            register = min(1, max(abs(upper), abs(lower), abs(a.meanPitch - b.meanPitch)) / 10)
            spanChange = abs(upper - lower)
        } else {
            register = 0
            spanChange = 0
        }
        density = 0.5 * (relative(a.attacksPerBar, b.attacksPerBar) + relative(a.onsetsPerBar, b.onsetsPerBar))
        let common = a.parts.intersection(b.parts).count
        handoff = common == 0 && !a.parts.isEmpty && !b.parts.isEmpty
        let parts = 1 - Double(common) / Double(max(1, a.parts.count + b.parts.count - common))
        texture = 0.4 * relative(a.meanVoices, b.meanVoices) + 0.3 * relative(a.meanParts, b.meanParts)
            + 0.3 * (a.parts.isEmpty && b.parts.isEmpty ? 0 : parts)
        silence = abs(a.silence - b.silence)
        dynamics = min(a.attacks, b.attacks) > 0 ? min(1, abs(a.meanVelocity - b.meanVelocity) / 24) : 0
    }

    var components: [(String, Double)] {
        [("pitch and bass", pitch), ("rhythm", rhythm), ("register", register),
         ("density", density), ("texture", texture), ("silence", silence), ("velocity", dynamics)]
    }

    var distance: Double {
        0.27 * pitch + 0.17 * rhythm + 0.13 * register + 0.15 * density + 0.10 * texture + 0.08 * silence + 0.10 * dynamics
    }

    var novelty: Double {
        0.8 * distance + 0.2 * max(pitch, rhythm, register, density, texture, silence, dynamics)
    }
}

struct StructuralSection {
    let span: Range<Int>
    let name: String?
    let boundary: JSON

    static func explicit(_ sections: [JSON], ticks: Range<Int>, score: Score) throws -> [Self] {
        guard (1...24).contains(sections.count) else { throw Failure("Supply 1 to 24 sections.") }
        var next = ticks.lowerBound
        var result: [Self] = []
        for (index, item) in sections.enumerated() {
            let range = try Selection.barRange(item.required("bars"), in: score, field: "sections[\(index)].bars")
            guard range.lowerBound == next, range.upperBound <= ticks.upperBound else {
                throw Failure("Sections must cover the selection in order. Expecting bar \(next / score.ticksPerBar + 1).")
            }
            let name = item["name"] as? String
            if let name, name.count > 128 || name.allSatisfy(\.isWhitespace) {
                throw Failure("Use a nonblank section name of up to 128 characters.")
            }
            let first = (next - ticks.lowerBound) / score.ticksPerBar
            result.append(Self(span: first..<(first + range.count / score.ticksPerBar), name: name,
                               boundary: ["source": "explicit"]))
            next = range.upperBound
        }
        guard next == ticks.upperBound else { throw Failure("Sections must cover the last selected bar.") }
        return result
    }

    static func infer(_ bars: [StructuralProfile], limit: Int, start: Int, score: Score, recurrenceTicks: [Int]) -> [Self] {
        let width = min(6, max(1, bars.count / 6))
        let spacing = max(1, (width * 2 + 2) / 3, bars.count / (limit * 6))
        let margin = min(spacing, max(1, bars.count / 20))
        let length = score.ticksPerBar
        let beat = length / score.numerator
        var entries: [Int: Double] = [:]
        for (previous, tick) in zip(recurrenceTicks, recurrenceTicks.dropFirst()) {
            let bar = (tick - start) / length
            let gap = Double(tick - previous) / Double(length)
            let placement = tick % length < beat ? 1.0 : 0.5
            let cue = min(1, max(0, (gap - 1) / 3)) * placement
            entries[bar] = max(entries[bar] ?? 0, cue)
        }
        var peaks: [(bar: Int, strength: Double, window: Int, reasons: [String])] = []
        if limit > 1 {
            for i in 1..<bars.count where i >= margin && bars.count - i >= margin {
                guard bars[i - 1].sounding > 0 || bars[i].sounding > 0 else { continue }
                let radius = min(width, i, bars.count - i)
                let left = StructuralProfile(bars[(i - radius)..<i])
                let right = StructuralProfile(bars[i..<(i + radius)])
                let contrast = Contrast(left, right)
                let sustained = contrast.silence >= 0.7 && max(left.attacks, right.attacks) >= 3
                guard sustained || min(left.onsets, right.onsets) >= 2 else { continue }
                let local = radius <= 2 ? contrast : Contrast(StructuralProfile(bars[(i - 2)..<i]),
                                                               StructuralProfile(bars[i..<(i + 2)]))
                let entry = entries[i] ?? 0
                var rest = 0.0
                if bars[i - 1].closingRest > 0, bars[i - 1].sounding > 0, bars[i].attacks > 0 {
                    let nearby = (i - radius..<(i + radius)).filter { $0 != i - 1 && bars[$0].sounding > 0 }
                    let mean = nearby.reduce(0) { $0 + bars[$1].closingRest } / max(1, nearby.count)
                    rest = min(1, max(0, Double(bars[i - 1].closingRest - mean) * 2 / Double(beat)))
                }
                let spread = min(1, max(0, (min(contrast.spanChange, local.spanChange) - 9) / 9))
                let handoff = radius >= 2 && contrast.handoff && local.handoff
                let change = 0.55 * contrast.novelty + 0.45 * local.novelty
                let reinforcement = radius < 2 ? 0 : max(0.14 * spread, handoff ? 0.30 : 0)
                let strength = min(1, change + 0.18 * entry + 0.20 * rest + reinforcement)
                guard change >= 0.13 || handoff, strength >= 0.36 else { continue }
                var evidence = zip(contrast.components, local.components).map { ($0.0, 0.55 * $0.1 + 0.45 * $1.1) }
                evidence.append(("rest before entry", rest))
                evidence.append(("return after gap", entry))
                if handoff { evidence.append(("change of parts", 1)) }
                let reasons = evidence.filter { $0.1 >= 0.2 }.sorted { $0.1 > $1.1 }.prefix(3).map(\.0)
                peaks.append((i, strength, radius, reasons))
            }
        }
        peaks.sort { $0.strength > $1.strength }
        var starts: [Int: JSON] = [0: ["source": "start"]]
        for peak in peaks where starts.count < limit {
            guard starts.keys.allSatisfy({ $0 == 0 || abs($0 - peak.bar) >= spacing }) else { continue }
            starts[peak.bar] = ["source": "inferred", "contrast": roundedMeasure(peak.strength),
                                "windowBars": peak.window, "evidence": peak.reasons]
        }
        let edges = starts.keys.sorted() + [bars.count]
        return zip(edges, edges.dropFirst()).map { first, end in
            Self(span: first..<end, name: nil, boundary: starts[first] ?? [:])
        }
    }

    static func similar(to index: Int, sections: [Self], profiles: [StructuralProfile],
                        bars: [StructuralProfile], firstBar: Int) -> JSON? {
        let target = profiles[index]
        guard target.onsets >= 3 else { return nil }
        var best = 0.68
        var result: JSON?
        for prior in 0..<index where profiles[prior].onsets >= 3 {
            let source = profiles[prior]
            var shift = 0
            var distance = Contrast.harmony(source, target, shift: 0)
            if min(source.pitchedTicks, target.pitchedTicks) > 0 {
                for candidate in 1..<12 {
                    let d = Contrast.harmony(source, target, shift: candidate)
                    if d < distance - (shift == 0 ? 0.15 : 0) {
                        distance = d
                        shift = candidate
                    }
                }
            }
            let left = sections[prior].span, right = sections[index].span
            let count = min(16, max(left.count, right.count))
            var aligned = 0.0
            for i in 0..<count {
                let a = bars[left.lowerBound + i * left.count / count]
                let b = bars[right.lowerBound + i * right.count / count]
                aligned += Contrast(a, b, shift: shift).distance
            }
            let overall = Contrast(source, target, shift: shift)
            let score = 1 - 0.5 * (overall.distance + aligned / Double(count))
            guard score > best else { continue }
            best = score
            var match: JSON = ["firstBar": firstBar + left.lowerBound, "lastBar": firstBar + left.upperBound - 1,
                               "score": roundedMeasure(score), "rhythm": roundedMeasure(1 - overall.rhythm),
                               "texture": roundedMeasure(1 - overall.texture)]
            if min(source.pitchedTicks, target.pitchedTicks) > 0 {
                match["pitch"] = roundedMeasure(1 - overall.pitch)
                if shift != 0 { match["pitchClassShift"] = shift <= 6 ? shift : shift - 12 }
            }
            result = match
        }
        return result
    }

    static func pitchChange(_ previous: StructuralProfile, _ current: StructuralProfile) -> Double {
        roundedMeasure(Contrast.harmony(previous, current, shift: 0))
    }
}

func roundedMeasure(_ value: Double) -> Double { (value * 100).rounded() / 100 }
