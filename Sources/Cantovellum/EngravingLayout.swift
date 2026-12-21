import Foundation
import ScoreCore

extension KeySignature {
    func signature(_ clef: Clef) -> [Int] {
        let positions = fifths < 0 ? [0, 3, -1, 2, -2, 1, -3] : [4, 1, 5, 2, -1, 3, 0]
        return positions.prefix(abs(fifths)).map { location in
            switch clef {
            case .treble: return location
            case .bass: return location - 2
            case .alto: return location - 1
            case .tenor: return location >= 4 ? location - 6 : location + 1
            }
        }
    }
}

struct StaffRhythm {
    let ticks: Int
    let power: Int
    let dots: Int
    let triplet: Bool
    var flags: Int { max(0, power - 2) }

    static let whole = StaffRhythm(ticks: Score.ppq * 4, power: 0, dots: 0, triplet: false)
    static let values: [StaffRhythm] = {
        var result = [StaffRhythm]()
        for power in 0...6 {
            let base = whole.ticks >> power
            result.append(StaffRhythm(ticks: base, power: power, dots: 0, triplet: false))
            if power <= 5 {
                result.append(StaffRhythm(ticks: base * 3 / 2, power: power, dots: 1, triplet: false))
            }
            if power < 5 {
                result.append(StaffRhythm(ticks: base * 7 / 4, power: power, dots: 2, triplet: false))
            }
            if power > 0 && power <= 5 {
                result.append(StaffRhythm(ticks: base * 2 / 3, power: power, dots: 0, triplet: true))
            }
        }
        return result.sorted { $0.ticks > $1.ticks }
    }()

    static let byLength = Dictionary(uniqueKeysWithValues: values.map { ($0.ticks, $0) })

    static func closest(_ duration: Int) -> StaffRhythm {
        values.min { abs($0.ticks - duration) < abs($1.ticks - duration) } ?? .whole
    }

    static func split(start: Int, end: Int, beat: Int, rest: Bool = false,
                      _ draw: (Int, StaffRhythm) -> Void) {
        var tick = start
        while tick < end {
            let length = end - tick
            if !rest, let exact = byLength[length] {
                draw(tick, exact)
                break
            }
            let shift = tick % beat
            let toBeat = beat - shift
            var span = length
            if shift != 0, length > toBeat, rest || length > beat || length > 2 * toBeat {
                span = toBeat
            }
            if rest && shift == 0 && length > beat && length % beat != 0 {
                span = length - length % beat
            }
            let exact = byLength[span]
            let simple = values.first { $0.ticks <= span && !$0.triplet && $0.dots < 2 }
            let value = exact ?? simple ?? closest(span)
            draw(tick, value)
            tick += value.ticks
        }
    }
}

struct StaffHead {
    let note: Note
    let step: Int
    let shape: PercussionHead?
    let tick: Int
    let value: StaffRhythm
    let first: Bool
    let tied: Bool
    var accidental: Int?
}

struct StaffColumn {
    let tick: Int
    let heads: [StaffHead]
    let marks: Set<Articulation>
    let direction: PlayingDirection?
    let markings: StaffMarkings
    var dynamic: String?
    var value: StaffRhythm { heads[0].value }
    var low: Int { heads[0].step }
    var high: Int { heads[heads.count - 1].step }
    var approach: Bool { marks.contains(.fall) || marks.contains(.rip) }
    var second: Bool { zip(heads, heads.dropFirst()).contains { $1.step - $0.step < 2 } }
    var left: CGFloat {
        let count = heads.filter { $0.accidental != nil }.count
        return 0.72 + (second ? 1.13 : 0) + CGFloat(count) * 1.23
    }

    init(tick: Int, heads: [StaffHead], previous: StaffColumn?) {
        self.tick = tick
        self.heads = heads
        marks = Set(heads.filter(\.first).flatMap(\.note.marks))
        direction = heads.first { $0.first && $0.note.direction != nil }?.note.direction
        let continuing = previous.flatMap { $0.tick + $0.value.ticks == tick ? $0.marks : nil }
        markings = StaffMarkings(marks, direction: direction, continuing: continuing ?? [])
    }

    func forEachSymbol(middle: Int, up: Bool, _ draw: (StaffMarkings.Symbol, Articulation, CGFloat) -> Void) {
        guard !markings.symbols.isEmpty else { return }
        let step = up ? middle - low : high - middle
        var distance = CGFloat(step) * 0.5 + (step.isMultiple(of: 2) ? 1.5 : 1)
        for symbol in StaffMarkings.Symbol.allCases {
            guard let mark = markings.symbols[symbol] else { continue }
            if symbol != .dot && symbol != .tenuto { distance = max(3, distance) }
            if symbol == .snap { distance += 0.22 }
            draw(symbol, mark, up ? distance : -distance)
            distance += symbol.advance
        }
    }
}

struct StaffSlur {
    let source: Note
    let first: Int
    let last: Int
    let high: Int
    let low: Int
    let startHigh: Int
    let startLow: Int
    let endHigh: Int
    let endLow: Int
    let clearance: CGFloat

    init(_ columns: ArraySlice<StaffColumn>) {
        let start = columns[columns.startIndex]
        let end = columns[columns.endIndex - 1]
        source = (start.heads.first { $0.note.slurStart || $0.note.marks.contains(.legato) } ?? start.heads[0]).note
        first = start.tick
        last = end.tick
        startHigh = start.high
        startLow = start.low
        endHigh = end.high
        endLow = end.low
        high = columns.map(\.high).max() ?? startHigh
        low = columns.map(\.low).min() ?? startLow
        clearance = columns.map(\.markings.stackHeight).max() ?? 0
    }
}

struct StaffMeasure {
    var columns = [StaffColumn]()
    var rests = [(Int, StaffRhythm)]()

    func forEachGroup(middle: Int, groupTicks: Int, _ draw: (StemGroup) -> Void) {
        var start = 0
        while start < columns.count {
            var end = start + 1
            let first = columns[start]
            if first.value.triplet {
                let ticks = first.value.ticks
                let span = ticks * 3
                while end < columns.count, end - start < 3 {
                    let next = columns[end]
                    guard next.value.triplet, next.value.ticks == ticks,
                          columns[end-1].tick + ticks == next.tick else { break }
                    if groupTicks.isMultiple(of: span), next.tick.isMultiple(of: span) { break }
                    end += 1
                }
            } else if first.value.flags > 0 {
                while end < columns.count {
                    let next = columns[end]
                    let last = columns[end-1]
                    guard next.value.flags > 0, !next.value.triplet,
                          next.tick / groupTicks == first.tick / groupTicks,
                          last.tick + last.value.ticks == next.tick else { break }
                    end += 1
                }
            }
            draw(StemGroup(columns[start..<end], middle: middle))
            start = end
        }
    }
}

struct StemGroup {
    let columns: ArraySlice<StaffColumn>
    let up: Bool
    let length: CGFloat
    let flagDepth: CGFloat
    let beamRise: CGFloat
    let pianoExtent: CGFloat

    init(_ columns: ArraySlice<StaffColumn>, middle: Int) {
        self.columns = columns
        let low = columns.map(\.low).min()!
        let high = columns.map(\.high).max()!
        let centeredHit = low + high == 2 * middle && columns.first?.heads.first?.shape != nil
        up = low + high < 2 * middle || centeredHit
        let flags = columns.map(\.value.flags).max()!
        let repeated = columns.contains { $0.markings.tremolo != nil }
        if repeated && flags > 0 {
            let extra = CGFloat(flags - 1)
            flagDepth = columns.count > 1 ? 0.52 + 0.79 * extra : 2.74 + 0.72 * extra
        } else { flagDepth = 0 }
        length = 3.48 + max(0.55 * CGFloat(max(0, flags - 2)), flagDepth)
        let first = columns[columns.startIndex], last = columns[columns.endIndex - 1]
        let steps = up ? first.high - last.high : first.low - last.low
        beamRise = max(-0.95, min(0.95, CGFloat(steps) * 0.175))
        let slope = columns.count > 1 ? min(0.95, CGFloat(high - low) * 0.175) : 0
        let triplet: CGFloat = first.value.triplet ? 1.8 : 0
        pianoExtent = max(0, CGFloat(up ? high - middle : middle - low) / 2 + length) + slope + triplet
    }

    func scoreExtent(middle: Int) -> CGFloat {
        var reach = abs(beamRise)
        for i in columns.indices {
            let edge = up ? columns[i].high - middle : middle - columns[i].low
            let interior = i > columns.startIndex && i < columns.endIndex - 1
            reach = max(reach, CGFloat(edge) * 0.5 + length + (interior ? abs(beamRise) : 0))
        }
        return columns.first?.value.triplet == true ? max(2, reach) + 1.8 : reach
    }
}

private struct ScoreStaffSpacing {
    static let gripClearance: CGFloat = 7.5
    let above: CGFloat
    let below: CGFloat
    let dynamics: CGFloat

    init(measures: [Int: StaffMeasure], slurs: [StaffSlur], middle: Int, grid: StaffGeometry) {
        var top: CGFloat = 3.8
        var bottom: CGFloat = 3.35
        var baseline: CGFloat = 3.45
        let radius = grid.ticksForDynamic
        let dynamicTicks = measures.mapValues { measure in
            measure.columns.compactMap { column in
                column.dynamic != nil || column.marks.contains(.sforzando) ? column.tick : nil
            }
        }
        func includeDepth(_ depth: CGFloat, from first: Int, to last: Int) {
            bottom = max(bottom, depth)
            guard depth + 1.15 > baseline else { return }
            let range = (first - radius)...(last + radius)
            for bar in max(0, range.lowerBound / grid.barTicks)...(range.upperBound / grid.barTicks) {
                if dynamicTicks[bar]?.contains(where: range.contains) == true {
                    baseline = depth + 1.15
                    return
                }
            }
        }
        for span in slurs {
            let upper = span.high + span.low >= 2 * middle
            let edge = max(2, CGFloat(upper ? span.high - middle : middle - span.low) * 0.5)
            let ends = upper ? span.startHigh + span.endHigh - 2 * middle : 2 * middle - span.startLow - span.endLow
            let reach = edge + span.clearance + max(2.1, 2.45 - (edge - CGFloat(ends) * 0.25) * 0.23)
            if upper { top = max(top, reach) }
            else { includeDepth(reach, from: span.first, to: span.last) }
        }
        for measure in measures.values {
            measure.forEachGroup(middle: middle, groupTicks: grid.groupTicks) { group in
                guard let first = group.columns.first, let last = group.columns.last else { return }
                if first.value.power > 0 {
                    let extent = group.scoreExtent(middle: middle) + 0.1
                    if group.up { top = max(top, extent) }
                    else { includeDepth(extent, from: first.tick, to: last.tick) }
                }
                for column in group.columns {
                    let accidental = column.heads.contains { $0.accidental != nil }
                    let tied = column.heads.contains(where: \.tied)
                    let clearance: CGFloat = column.approach ? 1.75 : accidental ? 1.6 : tied ? 1.3 : 0.85
                    top = max(top, CGFloat(column.high - middle) * 0.5 + clearance)
                    var depth = CGFloat(middle - column.low) * 0.5 + clearance
                    column.forEachSymbol(middle: middle, up: group.up) { symbol, _, offset in
                        let reach: CGFloat = symbol == .tenuto ? 0.15 : symbol == .dot ? 0.25 : symbol.advance / 2
                        top = max(top, reach - offset)
                        depth = max(depth, reach + offset)
                    }
                    includeDepth(depth, from: column.tick, to: column.tick)
                }
            }
        }
        above = top + 0.4
        dynamics = baseline
        below = measures.isEmpty ? bottom : max(bottom, baseline + 1)
    }
}

struct EngravedPart {
    let middle: Int
    let percussion: [PercussionHit]?
    var singleLine: Bool { percussion?.count == 1 }
    var lines: ClosedRange<Int> { singleLine ? 0...0 : -2...2 }

    func hit(at step: Int) -> PercussionHit? {
        singleLine ? percussion?.first : percussion?.first { $0.position == step }
    }

    let measures: [Int: StaffMeasure]
    let slurs: [StaffSlur]
    private let highSpace: CGFloat
    private let lowSpace: CGFloat
    private let scoreDepth: CGFloat?
    private let directionSpace: CGFloat
    private(set) var top: CGFloat = 0
    private(set) var directionY: CGFloat = 0
    private(set) var center: CGFloat = 0
    private(set) var bottom: CGFloat = 0
    private(set) var dynamicsY: CGFloat = 0

    func staffSpaces(padding: CGFloat) -> CGFloat {
        above(padding) + (scoreDepth ?? (below(padding) + tail(padding)))
    }

    private func above(_ padding: CGFloat) -> CGFloat { highSpace + directionSpace + padding * 1.55 }

    private func below(_ padding: CGFloat) -> CGFloat { lowSpace + padding * 0.35 }

    private func tail(_ padding: CGFloat) -> CGFloat { 1.6 + padding * 0.5 }

    mutating func position(at top: CGFloat, space: CGFloat, padding: CGFloat, margin: CGFloat = 0) {
        self.top = top
        directionY = top + margin + (directionSpace - StaffMarkings.lineHeight / 2 + padding * 0.7) * space
        center = top + margin + above(padding) * space
        dynamicsY = center + below(padding) * space
        if let scoreDepth { bottom = center + scoreDepth * space + ScoreStaffSpacing.gripClearance }
        else { bottom = dynamicsY + max(17, tail(padding) * space) + margin }
    }

    private static func displayedTick(_ tick: Int) -> Int {
        let unit = tick % 40 == 0 && tick % 60 != 0 ? 40 : 30
        return (tick + unit / 2) / unit * unit
    }

    init(track: Track, geometry: StaffGeometry) {
        percussion = track.percussion
        if track.percussion != nil {
            middle = 0
        } else {
            switch track.clef {
            case .treble: middle = 34
            case .alto: middle = 28
            case .tenor: middle = 26
            case .bass: middle = 22
            }
        }

        var measures = [Int: StaffMeasure]()
        let bar = geometry.barTicks
        var high = middle + 5
        var low = middle - 5
        if let hits = track.percussion, hits.count > 1 {
            for hit in hits {
                high = max(high, hit.position)
                low = min(low, hit.position)
            }
        }
        var grouped = [Int: [StaffHead]]()
        let key = geometry.key
        for note in track.notes {
            let hit = track.percussionHit(note.pitch)
            let step = track.percussionPosition(note.pitch) ?? key.step(note)
            high = max(high, step)
            low = min(low, step)
            let start = min(geometry.length - 1, Self.displayedTick(note.start))
            let finish = note.start + note.duration
            let exact = start == note.start && StaffRhythm.byLength[note.duration] != nil
            let end = min(geometry.length, max(start + 1, exact ? finish : Self.displayedTick(finish)))
            var segment = start
            while segment < end {
                let stop = min(end, (segment / bar + 1) * bar)
                StaffRhythm.split(start: segment, end: stop, beat: geometry.groupTicks) { tick, value in
                    grouped[tick, default: []].append(StaffHead(note: note, step: step, shape: hit?.head,
                                                               tick: tick, value: value,
                                                               first: tick == start,
                                                               tied: tick + value.ticks < end || note.tieToNext))
                }
                segment = stop
            }
        }

        var lastVelocity: Int?
        var lastEnd = 0
        var currentBar = -1
        var state = [Int: Int]()
        let levels = ["ppp", "pp", "p", "mp", "mf", "f", "ff", "fff"]
        var lastLevel: Int?
        var spans = [StaffSlur]()
        var span = [StaffColumn]()
        var explicit = false
        var lines = 0
        for tick in grouped.keys.sorted() {
            let index = tick / bar
            if index != currentBar {
                currentBar = index
                state.removeAll(keepingCapacity: true)
            }
            var chord = grouped[tick]!.sorted { $0.step == $1.step ? $0.note.pitch < $1.note.pitch : $0.step < $1.step }
            for i in chord.indices where track.percussion == nil {
                let step = chord[i].step
                let sign = chord[i].note.pitch - key.naturalPitch(step)
                if chord[i].first {
                    if (state[step] ?? key.alteration(step)) != sign { chord[i].accidental = sign }
                    state[step] = sign
                }
            }
            var column = StaffColumn(tick: tick, heads: chord, previous: measures[index]?.columns.last)
            let marks = column.marks
            lines = max(lines, column.markings.directions.count)
            let starts = chord.contains { $0.first && $0.note.slurStart }
            let ends = chord.contains { $0.first && $0.note.slurEnd }
            if !explicit, let last = span.last,
               starts || !marks.contains(.legato) || last.tick + last.value.ticks != tick || last.tick / bar != index {
                if span.count > 1 { spans.append(StaffSlur(span[...])) }
                span.removeAll(keepingCapacity: true)
            }
            if explicit {
                span.append(column)
                if ends {
                    if span.count > 1 { spans.append(StaffSlur(span[...])) }
                    span.removeAll(keepingCapacity: true)
                    explicit = false
                }
            }
            if starts {
                explicit = true
                span = [column]
            } else if !explicit && !ends && marks.contains(.legato) {
                span.append(column)
            }
            if let velocity = chord.filter(\.first).map(\.note.velocity).max() {
                let level = [23, 39, 54, 71, 89, 105, 118].filter { velocity > $0 }.count
                if lastVelocity == nil || lastEnd + bar <= tick
                    || (level != lastLevel && abs((lastVelocity ?? 0) - velocity) >= 16) {
                    column.dynamic = levels[level]
                    lastVelocity = velocity
                    lastLevel = level
                }
            }
            let next = max(index * bar, lastEnd)
            if next + 29 < tick {
                StaffRhythm.split(start: next, end: tick, beat: geometry.groupTicks, rest: true) {
                    measures[index, default: StaffMeasure()].rests.append(($0, $1))
                }
            }
            measures[index, default: StaffMeasure()].columns.append(column)
            for head in chord { lastEnd = max(lastEnd, tick + head.value.ticks) }
        }

        var above = CGFloat(high - middle) * 0.5 + 2.2
        var below = CGFloat(middle - low) * 0.5 + 2
        let reference = middle
        for (index, measure) in measures {
            if geometry.piano, measure.columns.contains(where: { $0.value.triplet || !$0.marks.isEmpty || $0.direction != nil }) {
                measure.forEachGroup(middle: middle, groupTicks: geometry.groupTicks) { group in
                    if group.up { above = max(above, group.pianoExtent + 0.3) }
                    else { below = max(below, group.pianoExtent + 1.3) }
                    for col in group.columns where !col.markings.symbols.isEmpty {
                        let edge = CGFloat(group.up ? reference - col.low : col.high - reference) * 0.5
                        let extent = max(3, edge + 1.5) + col.markings.stackHeight
                        if group.up { below = max(below, extent + 0.7) }
                        else { above = max(above, extent) }
                    }
                }
            }
            let end = (index + 1) * bar
            let last = measure.columns.flatMap(\.heads).map { $0.tick + $0.value.ticks }.max() ?? end
            if last + 29 < end {
                StaffRhythm.split(start: last, end: end, beat: geometry.groupTicks, rest: true) {
                    measures[index]?.rests.append(($0, $1))
                }
            }
        }
        if !explicit, span.count > 1 { spans.append(StaffSlur(span[...])) }
        slurs = spans
        self.measures = measures
        directionSpace = CGFloat(lines) * StaffMarkings.lineHeight
        if !geometry.piano {
            let spacing = ScoreStaffSpacing(measures: measures, slurs: spans, middle: middle, grid: geometry)
            highSpace = track.percussion == nil ? spacing.above : max(spacing.above, CGFloat(high) / 2 + 1)
            lowSpace = spacing.dynamics
            scoreDepth = track.percussion == nil ? spacing.below : max(spacing.below, CGFloat(-low) / 2 + 1)
            return
        }
        for span in spans {
            if span.high + span.low >= 2 * middle {
                above = max(above, max(2, CGFloat(span.high - middle) * 0.5) + span.clearance + 2.6)
            } else {
                below = max(below, max(2, CGFloat(middle - span.low) * 0.5) + span.clearance + 3.6)
            }
        }
        highSpace = above
        lowSpace = below
        scoreDepth = nil
    }

    func y(_ step: Int, space: CGFloat) -> CGFloat {
        center - CGFloat(step - middle) * space / 2
    }

    func step(_ y: CGFloat, space: CGFloat) -> Int {
        middle + Int(((center - y) * 2 / space).rounded())
    }
}

struct StaffGeometry {
    static let partHeaderWidth: CGFloat = 152
    let key: KeySignature
    let barTicks: Int
    let groupTicks: Int
    let beatTicks: Int
    let length: Int
    let zoom: Double
    var space: CGFloat
    private let beatWidth: CGFloat
    var ticksForDynamic: Int { Int(ceil(3.5 * space * CGFloat(barTicks) / beatWidth)) }
    private let prefixWidth: CGFloat
    let piano: Bool
    var viewportWidth: CGFloat = 0
    var barWidth: CGFloat {
        let fitted = (viewportWidth - origin - 32) / CGFloat(barCount)
        return max(beatWidth + inset, fitted * zoom)
    }
    private var prefixStart: CGFloat { piano ? 7 : labelWidth }
    var staffStart: CGFloat { prefixStart + 1.45 * space }
    var origin: CGFloat { prefixStart + space * prefixWidth }
    let labelWidth: CGFloat
    let header: CGFloat
    var inset: CGFloat { space * 2.25 }
    let barCount: Int
    private var positions = [CGFloat]()
    private var compressed = [Int: [(tick: Int, x: CGFloat)]]()

    init(_ score: Score, zoom: Double, piano: Bool = false) {
        key = score.keySignature
        self.piano = piano
        self.zoom = zoom
        barTicks = max(1, score.ticksPerBar)
        beatTicks = max(1, Score.ppq * 4 / max(score.denominator, 1))
        groupTicks = score.numerator > 3 && score.numerator % 3 == 0 && score.denominator >= 8
            ? beatTicks * 3 : beatTicks
        barCount = max(1, score.bars)
        length = barCount * barTicks
        space = max(5.75, 8.2 * sqrt(zoom))
        beatWidth = max(2, CGFloat(barTicks) / CGFloat(Score.ppq)) * 51 * zoom
        labelWidth = piano ? 0 : Self.partHeaderWidth
        header = score.markers.isEmpty ? 29 : 46
        prefixWidth = 8.75 + CGFloat(abs(score.key)) * 1.12 + (score.numerator > 9 || score.denominator > 9 ? 1.1 : 0)
    }

    mutating func align(_ rows: [EngravedPart]) {
        var shifts = [Int: [Int: (left: CGFloat, right: CGFloat)]]()
        var labelWidths = [String: CGFloat]()
        for row in rows {
            for (index, measure) in row.measures {
                for column in measure.columns {
                    var halfWidth: CGFloat = 0
                    for label in column.markings.directions {
                        let width = labelWidths[label.text] ?? StaffMarkings.width(label.text, space: space) / space
                        labelWidths[label.text] = width
                        halfWidth = max(halfWidth, width / 2)
                    }
                    if column.marks.contains(.sforzando) { halfWidth = max(halfWidth, column.dynamic == nil ? 1.4 : 2.9) }
                    let left = max(halfWidth, column.left + (column.approach ? 2.15 : 0))
                    let flag = column.value.flags > 0 && (column.low + column.high < row.middle * 2 || row.singleLine)
                    let right = max(halfWidth, flag ? 1.85 : 0.72,
                                    0.72 + (column.second ? 1.1 : 0) + CGFloat(column.value.dots) * 0.61)
                    let previous = shifts[index]?[column.tick] ?? (0, 0)
                    shifts[index, default: [:]][column.tick] = (max(previous.0, left), max(previous.1, right))
                }
                for (tick, rhythm) in measure.rests {
                    if shifts[index]?[tick] == nil {
                        shifts[index, default: [:]][tick] = (0.72, 0.72 + CGFloat(rhythm.dots) * 0.61)
                    }
                }
            }
        }
        compressed.removeAll(keepingCapacity: true)
        positions = [origin]
        for index in 0..<barCount {
            let base = positions[index]
            guard let columns = shifts[index] else {
                positions.append(base + barWidth)
                continue
            }
            let first = index * barTicks
            let endTick = first + barTicks
            let unit = (barWidth-inset) / CGFloat(barTicks)
            var padding: CGFloat = 0
            var previous = base
            var stops = [(tick: Int, x: CGFloat)]()
            for tick in columns.keys.sorted() {
                guard let widths = columns[tick] else { continue }
                let x = base + inset + CGFloat(tick-first)*unit + padding
                let needed = previous + (widths.left + 0.45)*space - x
                padding += max(0, needed)
                let adjusted = x + max(0, needed)
                stops.append((tick, adjusted))
                previous = adjusted + widths.right*space
            }
            let right = max(previous + space * 0.4, base + barWidth + padding)
            positions.append(right)
            if right > base + barWidth {
                if stops.first?.tick != first { stops.insert((first, base+inset), at: 0) }
                stops.append((endTick, right))
                compressed[index] = stops
            }
        }
    }

    var end: CGFloat { positions.last ?? origin }

    func barX(_ index: Int) -> CGFloat { positions[min(barCount, max(0, index))] }

    func width(_ index: Int) -> CGFloat { barX(index+1)-barX(index) }

    func barAt(_ x: CGFloat) -> Int {
        var low = 0
        var high = barCount
        while low < high {
            let mid = low + (high-low)/2
            if positions[mid + 1] > x { high = mid } else { low = mid+1 }
        }
        return low
    }

    func x(_ tick: Int) -> CGFloat {
        guard tick < length else { return end }
        let index = tick / barTicks
        if let stops = compressed[index] {
            let i = stops.lastIndex { $0.tick <= tick } ?? 0
            let a = stops[i], b = stops[i+1]
            return a.x + (b.x - a.x) * CGFloat(tick-a.tick)/CGFloat(b.tick-a.tick)
        }
        let fraction = CGFloat(tick % barTicks) / CGFloat(barTicks)
        return barX(index) + inset + (barWidth - inset) * fraction
    }

    func tick(_ x: CGFloat) -> Int {
        let index = barAt(x)
        if index == barCount { return length }
        if let stops = compressed[index] {
            let i = stops.lastIndex { $0.x <= x } ?? 0
            let a = stops[i], b = stops[i+1]
            return a.tick + Int((max(0,x-a.x)*CGFloat(b.tick-a.tick)/(b.x-a.x)).rounded())
        }
        let offset = x - barX(index) - inset
        return min(length, index * barTicks + Int((max(0, offset) * CGFloat(barTicks) / (barWidth - inset)).rounded()))
    }

    func cursorX(_ tick: Int) -> CGFloat {
        if tick >= length { return end }
        let remaining = barTicks - tick % barTicks
        let tail = min(Score.ppq / 4, barTicks / 4)
        guard remaining < tail else { return x(tick) }
        let next = tick + remaining
        let weight = CGFloat(remaining) / CGFloat(tail)
        return x(next - tail) * weight + (next == length ? end : x(next)) * (1 - weight)
    }
}

struct EngravingLayout {
    private(set) var geometry: StaffGeometry
    private(set) var rows: [EngravedPart]
    private(set) var size: CGSize = .zero
    private var viewportHeight: CGFloat = -1

    init(score: Score, zoom: Double, height: CGFloat = 0, width: CGFloat = 0, piano: Bool = false) {
        let grid = StaffGeometry(score, zoom: zoom, piano: piano)
        geometry = grid
        rows = score.tracks.map { EngravedPart(track: $0, geometry: grid) }
        fit(height: height, width: width)
    }

    @discardableResult
    mutating func fit(height: CGFloat, width: CGFloat = 0) -> Bool {
        let viewport = floor(max(0, height))
        let fittedWidth = geometry.piano ? floor(max(0, width)) : 0
        let resized = geometry.viewportWidth != fittedWidth
        guard viewport != viewportHeight || resized else { return false }
        viewportHeight = viewport
        geometry.viewportWidth = fittedWidth
        let compact = rows.reduce(CGFloat.zero) { $0 + $1.staffSpaces(padding: 0) }
        let normal = geometry.piano ? rows.reduce(CGFloat.zero) { $0 + $1.staffSpaces(padding: 1) } : compact
        let grips = geometry.piano ? 0 : ScoreStaffSpacing.gripClearance * CGFloat(rows.count)
        let available = viewport > 0 ? max(0, viewport - geometry.header - grips - 4) : normal * 8.2
        let padding = geometry.piano ? min(1, max(0, (available / 8.2 - compact) / max(1, normal - compact))) : 0
        let normalSpace = min(8.2, max(6.3, available / max(1, compact)))
        let base = geometry.piano ? max(normalSpace, min(13, available / max(1, normal))) : normalSpace
        let space = max(5.75, base * sqrt(geometry.zoom))
        if space != geometry.space || size == .zero || resized {
            geometry.space = space
            geometry.align(rows)
        }
        let margin = geometry.piano ? min(2.5*space, max(0, (available - normal*space)/4)) : 0
        var top = geometry.header
        for i in rows.indices {
            rows[i].position(at: top, space: space, padding: padding, margin: margin)
            top = rows[i].bottom
        }
        let contentWidth = geometry.end + 12 <= fittedWidth ? fittedWidth : geometry.end + 32
        size = CGSize(width: contentWidth, height: ceil(top + 3))
        return true
    }
}
