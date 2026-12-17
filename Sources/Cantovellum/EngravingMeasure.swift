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
    private var s: CGFloat { grid.space }
    private func y(_ step: Int) -> CGFloat { row.y(step, space: s) }

    func render(_ index: Int, targets: inout [StaffTarget]) {
        guard let measure = row.measures[index] else {
            pen.rest(.whole, x: grid.barX(index) + grid.width(index)/2, y: row.center, ink: ink)
            return
        }
        for (tick, rhythm) in measure.rests {
            pen.rest(rhythm, x: grid.x(tick), y: row.center, ink: ink)
        }
        let columns = measure.columns
        var start = 0
        while start < columns.count {
            var end = start + 1
            let first = columns[start]
            if first.value.flags > 0 {
                while end < columns.count {
                    let next = columns[end]
                    let last = columns[end-1]
                    guard next.value.flags > 0,
                          next.tick / grid.groupTicks == first.tick / grid.groupTicks,
                          last.tick + last.value.ticks == next.tick else { break }
                    end += 1
                }
            }
            drawGroup(columns[start..<end], targets: &targets)
            start = end
        }
        drawSlurs(columns)
    }

    private func drawSlurs(_ columns: [StaffColumn]) {
        var start = 0
        while start < columns.count {
            guard columns[start].heads.contains(where: { $0.note.articulation == .legato }) else {
                start += 1
                continue
            }
            var end = start
            while end + 1 < columns.count,
                  columns[end].tick + columns[end].value.ticks == columns[end + 1].tick,
                  columns[end + 1].heads.contains(where: { $0.note.articulation == .legato }) {
                end += 1
            }
            if end > start {
                let group = columns[start...end]
                let highest = group.map(\.high).max()!
                let lowest = group.map(\.low).min()!
                let above = highest + lowest >= 2 * row.middle
                let direction: CGFloat = above ? -1 : 1
                let extreme = y(above ? highest : lowest)
                let outer = above ? min(extreme, row.center - s*2) : max(extreme, row.center + s*2)
                let leftY = y(above ? columns[start].high : columns[start].low)
                let rightY = y(above ? columns[end].high : columns[end].low)
                let offset = s * direction * 0.84
                let bow = min(s * 1.66, s + CGFloat(end-start) * 0.15*s)
                pen.curve(from: .init(x: grid.x(columns[start].tick), y: outer + offset + (leftY-outer)*0.23),
                          to: .init(x: grid.x(columns[end].tick), y: outer + offset + (rightY-outer)*0.23),
                          bow: direction * bow, ink: ink)
            }
            start = end + 1
        }
    }

    private func drawGroup(_ group: ArraySlice<StaffColumn>, targets: inout [StaffTarget]) {
        guard let first = group.first, let last = group.last else { return }
        let low = group.map(\.low).min()!
        let high = group.map(\.high).max()!
        let up = low + high < 2 * row.middle
        let direction: CGFloat = up ? -1 : 1
        let stemX: (StaffColumn) -> CGFloat = { grid.x($0.tick) - direction * s * 0.58 }
        let firstX = stemX(first)
        let distance = max(1, stemX(last) - firstX)
        let dy = y(up ? last.high : last.low) - y(up ? first.high : first.low)
        let slope = max(-0.95*s, min(0.95*s, dy * 0.35)) / distance
        let maxFlags = group.map(\.value.flags).max()!
        let stemLength = 3.48 + 0.55 * CGFloat(max(0, maxFlags - 2))
        let bases = group.map { column in
            y(up ? column.high : column.low) + direction * s * stemLength - (stemX(column) - firstX)*slope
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
                let anchor = y(up ? col.low : col.high)
                pen.line(stem, anchor + direction*s*0.09, stem, end, colInk, 0.135*s)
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
                pen.head(head.value, x: xx, y: yy, ink: shade, selected: isSelected)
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
                pen.text(dynamic, x, row.dynamicsY, pen.serif(s*1.98, italic: true), ink)
            }
            if let head = col.heads.first(where: { $0.first }) {
                articulation(head.note.articulation, col: col, up: up, stemEnd: end, ink: colInk)
            }
        }
        if first.value.triplet {
            let mid = (firstX + stemX(last)) * 0.5
            let pos = up ? min(row.center - 2*s, beamY(mid)) : max(row.center + 2*s, beamY(mid))
            pen.text("3", mid, pos + direction*s, pen.serif(s*1.45, italic: true), ink)
        }
    }

    private func articulation(_ style: Articulation, col: StaffColumn, up: Bool, stemEnd: CGFloat, ink: NSColor) {
        let x = grid.x(col.tick)
        let side: CGFloat = up ? 1 : -1
        let position = up ? col.low : col.high
        let edge = y(position)
        let yy = edge + side * s * (abs(position - row.middle) % 2 == 0 ? 1.5 : 1)
        let beyond = up ? max(yy, row.center + 3*s) : min(yy, row.center - 3*s)
        switch style {
        case .normal, .legato: break
        case .staccato:
            pen.dot(x, yy, 0.21*s, ink)
        case .tenuto:
            pen.line(x - 0.67*s, yy, x + 0.67*s, yy, ink, 0.17*s)
        case .accent:
            pen.line(x - 0.71*s, beyond - 0.35*s, x + 0.71*s, beyond, ink, 0.18*s)
            pen.line(x - 0.71*s, beyond + 0.35*s, x + 0.71*s, beyond, ink, 0.15*s)
        case .marcato:
            pen.line(x - 0.45*s, beyond + 0.5*s, x, beyond - 0.5*s, ink, 0.12*s)
            pen.line(x, beyond - 0.5*s, x + 0.45*s, beyond + 0.5*s, ink, 0.24*s)
        case .pizzicato:
            let top = min(row.center - 3.5*s, y(col.high)-s*1.55, stemEnd-s)
            pen.text("pizz.", x, top, pen.serif(s*1.45, italic: true), ink)
        case .tremolo:
            let stem = x + side * s * 0.58
            let cy = (y(up ? col.high : col.low) + stemEnd) * 0.5
            for mark in -1...1 {
                let ty = cy + CGFloat(mark) * s * 0.59
                pen.line(stem-0.65*s, ty + 0.3*s, stem+0.65*s, ty - 0.3*s, ink, 0.36*s)
            }
        }
    }
}
