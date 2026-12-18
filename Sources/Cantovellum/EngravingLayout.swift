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

    static func closest(_ duration: Int) -> StaffRhythm {
        values.min { abs($0.ticks - duration) < abs($1.ticks - duration) } ?? .whole
    }

    static func split(start: Int, end: Int, beat: Int, rest: Bool = false,
                      _ draw: (Int, StaffRhythm) -> Void) {
        var tick = start
        while tick < end {
            let length = end - tick
            if !rest, let exact = values.first(where: { $0.ticks == length }) {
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
            let exact = values.first { $0.ticks == span }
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
            if first.value.flags > 0 {
                while end < columns.count {
                    let next = columns[end]
                    let last = columns[end-1]
                    guard next.value.flags > 0,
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
    let extent: CGFloat

    init(_ columns: ArraySlice<StaffColumn>, middle: Int) {
        self.columns = columns
        let low = columns.map(\.low).min()!
        let high = columns.map(\.high).max()!
        up = low + high < 2 * middle
        let flags = columns.map(\.value.flags).max()!
        let repeated = columns.contains { $0.markings.tremolo != nil }
        if repeated && flags > 0 {
            let extra = CGFloat(flags - 1)
            flagDepth = columns.count > 1 ? 0.52 + 0.79 * extra : 2.74 + 0.72 * extra
        } else { flagDepth = 0 }
        length = 3.48 + max(0.55 * CGFloat(max(0, flags - 2)), flagDepth)
        let slope = columns.count > 1 ? min(0.95, CGFloat(high - low) * 0.175) : 0
        let triplet: CGFloat = columns.first?.value.triplet == true ? 1.8 : 0
        extent = max(0, CGFloat(up ? high - middle : middle - low) / 2 + length) + slope + triplet
    }
}

struct EngravedPart {
    let middle: Int
    let measures: [Int: StaffMeasure]
    let slurs: [StaffSlur]
    private let highSpace: CGFloat
    private let lowSpace: CGFloat
    private let directionSpace: CGFloat
    private(set) var top: CGFloat = 0
    private(set) var directionY: CGFloat = 0
    private(set) var center: CGFloat = 0
    private(set) var bottom: CGFloat = 0
    private(set) var dynamicsY: CGFloat = 0

    func height(padding: CGFloat) -> CGFloat {
        above(padding) + below(padding) + tail(padding)
    }

    private func above(_ padding: CGFloat) -> CGFloat { highSpace + directionSpace + padding * 1.55 }

    private func below(_ padding: CGFloat) -> CGFloat { lowSpace + padding * 0.35 }

    private func tail(_ padding: CGFloat) -> CGFloat { 1.6 + padding * 0.5 }

    mutating func position(at top: CGFloat, space: CGFloat, padding: CGFloat) {
        self.top = top
        directionY = top + (directionSpace - StaffMarkings.lineHeight / 2 + padding * 0.7) * space
        center = top + above(padding) * space
        dynamicsY = center + below(padding) * space
        bottom = dynamicsY + max(17, tail(padding) * space)
    }

    private static func displayedTick(_ tick: Int) -> Int {
        let unit = tick % 40 == 0 && tick % 60 != 0 ? 40 : 30
        return (tick + unit / 2) / unit * unit
    }

    init(track: Track, geometry: StaffGeometry) {
        switch track.clef {
        case .treble: middle = 34
        case .alto: middle = 28
        case .tenor: middle = 26
        case .bass: middle = 22
        }

        var measures = [Int: StaffMeasure]()
        let bar = geometry.barTicks
        var high = middle + 5
        var low = middle - 5
        var grouped = [Int: [StaffHead]]()
        let key = geometry.key
        for note in track.notes {
            let step = key.step(note)
            high = max(high, step)
            low = min(low, step)
            let start = min(geometry.length - 1, Self.displayedTick(note.start))
            let end = min(geometry.length, max(start + 1, Self.displayedTick(note.start + note.duration)))
            var segment = start
            while segment < end {
                let stop = min(end, (segment / bar + 1) * bar)
                StaffRhythm.split(start: segment, end: stop, beat: geometry.groupTicks) { tick, value in
                    grouped[tick, default: []].append(StaffHead(note: note, step: step, tick: tick, value: value,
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
            for i in chord.indices {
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
            if measure.columns.contains(where: { !$0.marks.isEmpty || $0.direction != nil }) {
                measure.forEachGroup(middle: middle, groupTicks: geometry.groupTicks) { group in
                    if group.up { above = max(above, group.extent + 0.3) }
                    else { below = max(below, group.extent + 1.3) }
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
        for span in spans {
            if span.high + span.low >= 2 * middle {
                above = max(above, max(2, CGFloat(span.high - middle) * 0.5) + span.clearance + 2.6)
            } else {
                below = max(below, max(2, CGFloat(middle - span.low) * 0.5) + span.clearance + 3.6)
            }
        }
        directionSpace = CGFloat(lines) * StaffMarkings.lineHeight
        highSpace = above
        lowSpace = below
    }

    func y(_ step: Int, space: CGFloat) -> CGFloat {
        center - CGFloat(step - middle) * space / 2
    }

    func step(_ y: CGFloat, space: CGFloat) -> Int {
        middle + Int(((center - y) * 2 / space).rounded())
    }
}

struct StaffGeometry {
    let key: KeySignature
    let barTicks: Int
    let groupTicks: Int
    let beatTicks: Int
    let length: Int
    let zoom: Double
    var space: CGFloat
    private let beatWidth: CGFloat
    private let prefixWidth: CGFloat
    var barWidth: CGFloat { beatWidth + inset }
    var origin: CGFloat { labelWidth + space * prefixWidth }
    let labelWidth: CGFloat
    let header: CGFloat
    var inset: CGFloat { space * 2.25 }
    let barCount: Int
    private var positions = [CGFloat]()
    private var compressed = [Int: [(tick: Int, x: CGFloat)]]()

    init(_ score: Score, zoom: Double) {
        key = score.keySignature
        self.zoom = zoom
        barTicks = max(1, score.ticksPerBar)
        beatTicks = max(1, Score.ppq * 4 / max(score.denominator, 1))
        groupTicks = score.numerator > 3 && score.numerator % 3 == 0 && score.denominator >= 8
            ? beatTicks * 3 : beatTicks
        barCount = max(1, score.bars)
        length = barCount * barTicks
        space = max(5.75, 8.2 * sqrt(zoom))
        beatWidth = max(2, CGFloat(barTicks) / CGFloat(Score.ppq)) * 51 * zoom
        labelWidth = 188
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
                    let flag = column.value.flags > 0 && column.low + column.high < row.middle * 2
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

    init(score: Score, zoom: Double, height: CGFloat = 0) {
        let grid = StaffGeometry(score, zoom: zoom)
        geometry = grid
        rows = score.tracks.map { EngravedPart(track: $0, geometry: grid) }
        fit(height: height)
    }

    @discardableResult
    mutating func fit(height: CGFloat) -> Bool {
        let viewport = floor(max(0, height))
        guard viewport != viewportHeight else { return false }
        viewportHeight = viewport
        let compact = rows.reduce(CGFloat.zero) { $0 + $1.height(padding: 0) }
        let normal = rows.reduce(CGFloat.zero) { $0 + $1.height(padding: 1) }
        let available = viewport > 0 ? max(0, viewport - geometry.header - 4) : normal * 8.2
        let padding = min(1, max(0, (available / 8.2 - compact) / max(1, normal - compact)))
        let base = min(8.2, max(6.3, available / max(1, compact)))
        let space = max(5.75, base * sqrt(geometry.zoom))
        if space != geometry.space || size == .zero {
            geometry.space = space
            geometry.align(rows)
        }
        var top = geometry.header
        for i in rows.indices {
            rows[i].position(at: top, space: space, padding: padding)
            top = rows[i].bottom
        }
        size = CGSize(width: geometry.end + 32, height: ceil(top + 3))
        return true
    }
}
