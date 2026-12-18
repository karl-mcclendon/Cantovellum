import AppKit

extension StaffCanvas {
    func drawGrandStaff(_ pen: StaffInk) {
        guard staff.rows.count == 2 else { return }
        let s = grid.space
        let x = grid.staffStart
        let upper = staff.rows[0].center, lower = staff.rows[1].center
        let top = upper - 2*s, bottom = lower + 2*s
        let ink = NSColor.scoreInk.withAlphaComponent(0.61)
        pen.line(x, upper + 2*s, x, lower - 2*s, ink, 1.05)
        let context = pen.context
        for direction: CGFloat in [-1, 1] {
            context.saveGState()
            context.translateBy(x: x - 0.28*s, y: (top + bottom)/2)
            context.scaleBy(x: s, y: direction * (bottom - top)/2)
            context.move(to: .init(x: -1, y: 0))
            context.addCurve(to: .init(x: 0, y: 1), control1: .init(x: 1.2, y: 0.29), control2: .init(x: -1.9, y: 0.74))
            context.addCurve(to: .init(x: -0.55, y: 0), control1: .init(x: -1.15, y: 0.72), control2: .init(x: 1.45, y: 0.27))
            context.closePath()
            context.setFillColor(NSColor.scoreInk.cgColor)
            context.fillPath()
            context.restoreGState()
        }
        for bar in visibleBars where bar > 0 {
            let line = grid.barX(bar) - offset.x
            if line >= grid.origin { pen.line(line, upper + 2*s, line, lower - 2*s, ink, max(0.88, s*0.115)) }
        }
        let end = grid.end - offset.x
        if end >= grid.origin {
            pen.line(end - 0.51*s, upper + 2*s, end - 0.51*s, lower - 2*s, .scoreInk, 0.12*s)
            pen.line(end, upper + 2*s, end, lower - 2*s, .scoreInk, 0.33*s)
        }
    }
}
