import AppKit
import ScoreCore

struct StaffTarget {
    var note: Note
    var anchor: CGPoint
    var tick: Int
}

struct StaffMeasurePainter {
    let pen: StaffInk
    let row: EngravedPart
    let grid: StaffGeometry
    let selected: Set<String>
    let ink: NSColor
    let restTick: Int?
    var onMark: ((CGRect, Note, Articulation) -> Void)?
    private var s: CGFloat { grid.space }
    private func y(_ step: Int) -> CGFloat { row.y(step, space: s) }

    func render(_ index: Int, targets: inout [StaffTarget], rests: inout [(rect: CGRect, tick: Int)]) {
        func rest(_ rhythm: StaffRhythm, x: CGFloat, tick: Int) {
            let rect = pen.rest(rhythm, x: x, y: row.center, ink: tick == restTick ? .selectedInk : ink,
                                singleLine: row.singleLine)
            rests.append((rect, tick))
        }
        guard let measure = row.measures[index] else {
            rest(.whole, x: grid.barX(index) + grid.width(index)/2, tick: index * grid.barTicks)
            return
        }
        for (tick, rhythm) in measure.rests {
            rest(rhythm, x: grid.x(tick), tick: tick)
        }
        measure.forEachGroup(middle: row.middle, groupTicks: grid.groupTicks) { group in
            drawGroup(group, targets: &targets)
        }
    }

    func drawSlurs(in bars: Range<Int>) {
        let first = bars.lowerBound * grid.barTicks
        let end = bars.upperBound * grid.barTicks
        for span in row.slurs where span.last >= first && span.first < end {
            let above = span.high + span.low >= 2 * row.middle
            let direction: CGFloat = above ? -1 : 1
            let outer = above ? min(y(span.high), row.center - s*2) : max(y(span.low), row.center + s*2)
            let leftY = y(above ? span.startHigh : span.startLow)
            let rightY = y(above ? span.endHigh : span.endLow)
            let offset = s * direction * (0.84 + span.clearance)
            let x1 = grid.x(span.first)
            let x2 = grid.x(span.last)
            let bow = min(s * 1.66, s + (x2 - x1) * 0.04)
            let a = outer + offset + (leftY-outer)*0.23
            let b = outer + offset + (rightY-outer)*0.23
            pen.curve(from: .init(x: x1, y: a), to: .init(x: x2, y: b), bow: direction * bow, ink: ink)
            let centerY = (a+b)/2 + direction * (bow*0.75 - 0.08*s)
            let width = min(s*3, (x2-x1)/3)
            let rect = CGRect(x: (x1+x2)/2 - width/2, y: centerY - s*0.42, width: width, height: s*0.84)
            onMark?(rect, span.source, .legato)
        }
    }

    private func drawGroup(_ stems: StemGroup, targets: inout [StaffTarget]) {
        let group = stems.columns
        guard let first = group.first, let last = group.last else { return }
        let up = stems.up
        let direction: CGFloat = up ? -1 : 1
        let stemX: (StaffColumn) -> CGFloat = { grid.x($0.tick) - direction * s * 0.58 }
        let firstX = stemX(first)
        let distance = max(1, stemX(last) - firstX)
        let slope = stems.beamRise * s / distance
        let bases = group.map { column in
            y(up ? column.high : column.low) + direction * s * stems.length - (stemX(column) - firstX)*slope
        }
        let base = up ? min(row.center, bases.min()!) : max(row.center, bases.max()!)
        let beamY: (CGFloat) -> CGFloat = { base + ($0 - firstX) * slope }
        let allSelected = group.allSatisfy { column in column.heads.allSatisfy { selected.contains($0.note.id) } }
        let ink = allSelected ? NSColor.selectedInk : self.ink

        if group.count > 1 {
            for i in group.indices {
                let x1 = stemX(group[i])
                let next = i + 1 < group.endIndex ? group[i+1] : nil
                for k in 0..<group[i].value.flags {
                    let x2: CGFloat
                    if let next, next.value.flags > k {
                        x2 = stemX(next)
                    } else if i > group.startIndex && group[i-1].value.flags > k {
                        continue
                    } else {
                        let length = min(1.05*s, distance * 0.34)
                        x2 = next == nil ? x1 - length : x1 + length
                    }
                    let gap = direction * s * (0.19 + 0.79 * CGFloat(k))
                    pen.line(x1, beamY(x1)-gap, x2, beamY(x2)-gap, ink, 0.49*s)
                }
            }
        }

        for col in group {
            let x = grid.x(col.tick)
            let stem = stemX(col)
            let end = beamY(stem)
            let colInk = col.heads.contains { selected.contains($0.note.id) } ? NSColor.selectedInk : ink
            if col.value.power > 0 {
                let edge = up ? col.heads.first : col.heads.last
                let inset: CGFloat = edge?.shape == .triangle ? 0.46 : direction * 0.09
                let anchor = y(up ? col.low : col.high) + s * inset
                pen.line(stem, anchor, stem, end, colInk, 0.135*s)
                if group.count == 1 { pen.flags(col.value.flags, x: stem, y: end, up: up, ink: colInk) }
            }
            var previousStep: Int?
            var displaced = false
            var accidentals = [Int]()
            let secondLeft = !up && zip(col.heads, col.heads.dropFirst()).contains { $1.step - $0.step < 2 }
            let accidentalX = x - (secondLeft ? 1.13 * s : 0)
            for head in (up ? col.heads : col.heads.reversed()) {
                let isSelected = selected.contains(head.note.id)
                let shade = isSelected ? NSColor.selectedInk : self.ink
                if let prev = previousStep, abs(prev-head.step) <= 1 {
                    displaced.toggle()
                } else { displaced = false }
                previousStep = head.step
                let xx = x - (displaced ? direction * 1.13*s : 0)
                let yy = y(head.step)
                targets.append(.init(note: head.note, anchor: .init(x: xx, y: yy), tick: head.tick))
                pen.ledger(head.step, x: xx, row: row, ink: shade)
                if let sign = head.accidental {
                    let column = accidentals.firstIndex(where: { abs($0-head.step) >= 6 }) ?? accidentals.count
                    if column == accidentals.count { accidentals.append(head.step) } else { accidentals[column] = head.step }
                    let gap = (1.42 + CGFloat(column) * 1.23) * s
                    pen.accidental(sign, x: accidentalX - gap, y: yy, ink: shade)
                }
                pen.head(head.value, x: xx, y: yy, ink: shade, selected: isSelected, shape: head.shape ?? .normal)
                let adjust = (head.step - row.middle) % 2 == 0 ? s * 0.5 : 0
                pen.dots(head.value, x: xx, y: yy-adjust, ink: shade)
                if head.tied {
                    let next = grid.x(head.tick + head.value.ticks)
                    let yTie = yy - direction * 0.5*s
                    pen.curve(from: .init(x: xx + 0.53*s, y: yTie), to: .init(x: next - 0.53*s, y: yTie),
                              bow: -direction * s, ink: shade)
                }
            }
            if let dynamic = col.dynamic {
                let dx = col.marks.contains(.sforzando) ? -1.4*s : 0
                pen.text(dynamic, x+dx, row.dynamicsY, pen.serif(s*1.98, italic: true), ink)
            }
            articulations(col, up: up, stemEnd: end - direction * s * stems.flagDepth, ink: colInk)
        }
        if first.value.triplet {
            let mid = (firstX + stemX(last)) * 0.5
            let pos = up ? min(row.center - 2*s, beamY(mid)) : max(row.center + 2*s, beamY(mid))
            let labelY = pos + direction*s
            if group.count == 3, first.value.flags == 0 {
                for side: CGFloat in [-1, 1] {
                    let x = mid + side * (distance * 0.5 + s * 0.14)
                    let gap = mid + side * s * 0.68
                    let edge = labelY + (x - mid) * slope
                    pen.line(x, edge - direction * s * 0.54, x, edge, ink, s * 0.11)
                    pen.line(x, edge, gap, labelY + (gap - mid) * slope, ink, s * 0.11)
                }
            }
            pen.text("3", mid, labelY, pen.serif(s*1.45, italic: true), ink)
        }
    }

    private func articulations(_ col: StaffColumn, up: Bool, stemEnd: CGFloat, ink: NSColor) {
        let marks = col.marks
        guard !marks.isEmpty || col.direction != nil else { return }
        let x = grid.x(col.tick)
        let side: CGFloat = up ? 1 : -1
        func target(_ style: Articulation, _ y: CGFloat, width: CGFloat, height: CGFloat, dx: CGFloat = 0) {
            let head = col.heads.first { head in
                guard head.first else { return false }
                if style == .normal { return head.note.direction == .arco }
                if style == .pizzicato, head.note.direction == .pizzicato { return true }
                return head.note.marks.contains(style)
            }
            guard let note = head?.note else { return }
            let rect = CGRect(x: x + dx - width*s/2, y: y - height*s/2, width: width*s, height: height*s)
            onMark?(rect, note, style)
        }
        col.forEachSymbol(middle: row.middle, up: up) { symbol, mark, offset in
            let yy = row.center + offset * s
            pen.symbol(symbol, at: x, y: yy, side: side, ink: ink)
            target(mark, yy, width: 1.55, height: symbol.advance - 0.18)
        }
        for (index, label) in col.markings.directions.enumerated() {
            let top = row.directionY - CGFloat(index) * StaffMarkings.lineHeight * s
            pen.text(label.text, x, top, StaffMarkings.font(s), ink)
            target(label.mark, top, width: StaffMarkings.width(label.text, space: s) / s, height: 1.75)
        }
        if marks.contains(.sforzando) {
            let dx = col.dynamic == nil ? 0 : 1.65*s
            pen.text("sfz", x+dx, row.dynamicsY, pen.serif(s*1.98, italic: true), ink)
            target(.sforzando, row.dynamicsY, width: 2.5, height: 1.9, dx: dx)
        }
        if col.approach {
            for style in [Articulation.fall, .rip] where marks.contains(style) {
                let dy = (style == .fall ? -1.6 : 1.6) * s
                let dx = -(col.left + 0.2) * s
                let cy = y(style == .fall ? col.high : col.low)
                pen.approach(to: x+dx, y: cy, dy: dy, ink: ink)
                target(style, cy + dy/2, width: 1.9, height: 1.58, dx: dx - 0.95*s)
            }
        }
        if let style = col.markings.tremolo {
            let stem = col.value.power == 0 ? x : x + side * s * 0.58
            let cy = (y(up ? col.high : col.low) + stemEnd) * 0.5
            target(style, cy, width: 1.35, height: 1.9, dx: stem - x)
            for mark in -1...1 {
                let ty = cy + CGFloat(mark) * s * 0.59
                pen.line(stem-0.65*s, ty + 0.3*s, stem+0.65*s, ty - 0.3*s, ink, 0.36*s)
            }
        }
    }
}
