import ScoreCore

struct StructuralProfile {
    var bars = 0
    var ticks = 0
    var attacks = 0
    var velocitySum = 0
    var onsets = 0
    var pitchedOnsets = 0
    var offBeat = 0
    var subdivisions = 0
    var sounding = 0
    var closingRest = 0
    var partTicks = 0
    var voiceTicks = 0
    var peakVoices = 0
    var parts = Set<Int>()
    var rhythm: [Int]
    var chroma = [Int](repeating: 0, count: 12)
    var bass = [Int](repeating: 0, count: 12)
    var sonority: (tick: Int, duration: Int, mask: Int, bass: Int)?
    var changes = 0
    var pitchedTicks = 0
    var pitchSum = 0
    var upperTicks = 0
    var lowerTicks = 0
    var low = 128
    var high = -1

    init(grid: Int) {
        rhythm = [Int](repeating: 0, count: grid)
    }

    init(_ slice: ArraySlice<Self>) {
        self.init(grid: slice[slice.startIndex].rhythm.count)
        for bar in slice {
            bars += 1
            ticks += bar.ticks
            attacks += bar.attacks
            velocitySum += bar.velocitySum
            onsets += bar.onsets
            pitchedOnsets += bar.pitchedOnsets
            offBeat += bar.offBeat
            subdivisions += bar.subdivisions
            sounding += bar.sounding
            partTicks += bar.partTicks
            voiceTicks += bar.voiceTicks
            peakVoices = max(peakVoices, bar.peakVoices)
            parts.formUnion(bar.parts)
            for i in rhythm.indices { rhythm[i] += bar.rhythm[i] }
            for i in chroma.indices {
                chroma[i] += bar.chroma[i]
                bass[i] += bar.bass[i]
            }
            changes += bar.changes
            pitchedTicks += bar.pitchedTicks
            pitchSum += bar.pitchSum
            upperTicks += bar.upperTicks
            lowerTicks += bar.lowerTicks
            low = min(low, bar.low)
            high = max(high, bar.high)
        }
    }

    var meanPitch: Double { Double(pitchSum) / Double(max(1, pitchedTicks)) }
    var meanVelocity: Double { Double(velocitySum) / Double(max(1, attacks)) }
    var subdivisionShare: Double { Double(subdivisions) / Double(max(1, onsets)) }
    var meanVoices: Double { Double(voiceTicks) / Double(ticks) }
    var meanParts: Double { Double(partTicks) / Double(ticks) }
    var silence: Double { 1 - Double(sounding) / Double(ticks) }
    var attacksPerBar: Double { Double(attacks) / Double(bars) }
    var onsetsPerBar: Double { Double(onsets) / Double(bars) }
    var bassClass: Int? { bass.max().flatMap { $0 > 0 ? bass.firstIndex(of: $0) : nil } }

    private struct Event {
        let tick: Int
        let part: Int
        let pitch: Int?
        let delta: Int
        let velocity: Int
    }

    private struct Voices {
        var count = 0
        var byPart: [Int]
        var parts = Set<Int>()
        var pitches = [Int](repeating: 0, count: 128)
        var classes = [Int](repeating: 0, count: 12)
        var mask = 0
        var pitched = 0
        var sum = 0
        var low = 128
        var high = -1

        mutating func apply(_ event: Event) {
            count += event.delta
            byPart[event.part] += event.delta
            if byPart[event.part] == 0 { parts.remove(event.part) }
            else { parts.insert(event.part) }
            guard let pitch = event.pitch else { return }
            let pc = pitch % 12
            pitched += event.delta
            pitches[pitch] += event.delta
            classes[pc] += event.delta
            sum += event.delta * pitch
            if classes[pc] == 0 { mask &= ~(1 << pc) } else { mask |= 1 << pc }
            if pitched == 0 { low = 128; high = -1 }
            else if event.delta > 0 { low = min(low, pitch); high = max(high, pitch) }
            else {
                while pitches[low] == 0 { low += 1 }
                while pitches[high] == 0 { high -= 1 }
            }
        }
    }

    static func timeline(_ review: ScoreReview, ticks: Range<Int>) -> [Self] {
        let score = review.score
        let length = score.ticksPerBar
        let beat = length / score.numerator
        let grid = min(96, score.numerator * 4)
        var events: [Event] = []
        for (index, part) in review.parts.enumerated() {
            for attack in part.attacks where attack.end > ticks.lowerBound && attack.note.start < ticks.upperBound {
                let pitch = part.unpitched ? nil : attack.note.pitch
                events.append(Event(tick: max(ticks.lowerBound, attack.note.start), part: index,
                                    pitch: pitch, delta: 1, velocity: attack.note.start >= ticks.lowerBound ? attack.note.velocity : 0))
                if attack.end < ticks.upperBound {
                    events.append(Event(tick: attack.end, part: index, pitch: pitch, delta: -1, velocity: 0))
                }
            }
        }
        events.sort { $0.tick < $1.tick }
        var state = Voices(byPart: Array(repeating: 0, count: review.parts.count))
        var index = 0
        var previous = 0
        var result: [Self] = []
        for start in stride(from: ticks.lowerBound, to: ticks.upperBound, by: length) {
            var bar = Self(grid: grid)
            bar.bars = 1
            bar.ticks = length
            var tick = start
            while tick < start + length {
                let before = bar.attacks
                var pitchedAttack = false
                while index < events.count, events[index].tick == tick {
                    let event = events[index]
                    state.apply(event)
                    if event.velocity > 0 {
                        bar.attacks += 1
                        bar.velocitySum += event.velocity
                        if event.pitch != nil { pitchedAttack = true }
                        bar.parts.insert(event.part)
                    }
                    index += 1
                }
                if tick == start { bar.parts.formUnion(state.parts) }
                if bar.attacks > before {
                    bar.onsets += 1
                    if pitchedAttack { bar.pitchedOnsets += 1 }
                    bar.rhythm[(tick - start) * grid / length] += 1
                    if (tick - start) % beat != 0 { bar.offBeat += 1 }
                    if (tick - start) % (beat / 2) != 0 { bar.subdivisions += 1 }
                }
                let end = index < events.count ? min(start + length, events[index].tick) : start + length
                let duration = end - tick
                if state.count > 0 {
                    bar.sounding += duration
                    bar.closingRest = 0
                } else { bar.closingRest += duration }
                bar.voiceTicks += duration * state.count
                bar.partTicks += duration * state.parts.count
                bar.peakVoices = max(bar.peakVoices, state.count)
                if state.pitched > 0 {
                    bar.pitchedTicks += duration * state.pitched
                    bar.pitchSum += duration * state.sum
                    bar.upperTicks += duration * state.high
                    bar.lowerTicks += duration * state.low
                    bar.low = min(bar.low, state.low)
                    bar.high = max(bar.high, state.high)
                    bar.bass[state.low % 12] += duration
                    let prior = bar.sonority
                    if duration > (prior?.duration ?? 0) ||
                        (duration == prior?.duration && state.mask.nonzeroBitCount >= 3 && (prior?.mask.nonzeroBitCount ?? 0) < 3) {
                        bar.sonority = (tick, duration, state.mask, state.low % 12)
                    }
                    for pc in state.classes.indices { bar.chroma[pc] += duration * state.classes[pc] }
                    if previous != 0, previous != state.mask { bar.changes += 1 }
                }
                previous = state.mask
                tick = end
            }
            result.append(bar)
        }
        return result
    }
}
