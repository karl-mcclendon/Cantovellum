import AppKit
import CoreText
import ScoreCore

extension NSColor {
    static let scorePaper = NSColor(srgbRed: 0.977, green: 0.969, blue: 0.944, alpha: 1)
    static let scoreInk = NSColor(srgbRed: 0.098, green: 0.104, blue: 0.114, alpha: 1)
    static let selectedInk = NSColor(srgbRed: 0.0, green: 0.35, blue: 0.69, alpha: 1)
    static let headerInk = NSColor(white: 0.96, alpha: 1)
}

struct StaffInk {
    let context: CGContext
    let space: CGFloat

    func line(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat,
              _ color: NSColor = .scoreInk, _ width: CGFloat = 1) {
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(width)
        context.move(to: CGPoint(x: x, y: y))
        context.addLine(to: CGPoint(x: x2, y: y2))
        context.strokePath()
    }

    func fill(_ rect: CGRect, _ color: NSColor, radius: CGFloat = 0) {
        context.setFillColor(color.cgColor)
        if radius > 0 {
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        } else {
            context.fill(rect)
        }
    }

    func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ ink: NSColor) {
        context.setFillColor(ink.cgColor)
        context.fillEllipse(in: CGRect(x: x-r, y: y-r, width: r*2, height: r*2))
    }

    func text(_ string: String, _ x: CGFloat, _ y: CGFloat, _ font: NSFont, _ color: NSColor = .scoreInk,
              centered: Bool = true, limit: CGFloat? = nil) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let value = string as NSString
        let size = value.size(withAttributes: attributes)
        let width = min(size.width + 1, limit ?? CGFloat.greatestFiniteMagnitude)
        let origin = CGPoint(x: centered ? x - width * 0.5 : x, y: y - size.height * 0.5)
        if width < size.width {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            value.draw(in: CGRect(origin: origin, size: CGSize(width: width, height: size.height + 1)),
                       withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
        } else {
            value.draw(at: origin, withAttributes: attributes)
        }
    }

    func serif(_ size: CGFloat, italic: Bool = false) -> NSFont {
        NSFont(name: italic ? "TimesNewRomanPS-BoldItalicMT" : "TimesNewRomanPS-BoldMT", size: size)
            ?? NSFont.boldSystemFont(ofSize: size)
    }

    private static let symbols: [Character: CGPath] = {
        let font = CTFontCreateWithName("AppleSymbols" as CFString, 100, nil)
        var result = [Character: CGPath]()
        for character in "𝄞𝄡𝄢♯♭♮𝄪𝄽𝄾𝄿𝅀𝅁" {
            let codes = Array(String(character).utf16)
            var glyphs = [CGGlyph](repeating: 0, count: codes.count)
            if CTFontGetGlyphsForCharacters(font, codes, &glyphs, codes.count),
               let glyph = glyphs.first, glyph != 0 {
                result[character] = CTFontCreatePathForGlyph(font, glyph, nil)
            }
        }
        return result
    }()

    private func symbol(_ character: Character, x: CGFloat, y: CGFloat, height: CGFloat, ink: NSColor) -> Bool {
        guard let path = Self.symbols[character] else { return false }
        let box = path.boundingBoxOfPath
        let ratio = height / max(1, box.height)
        context.saveGState()
        context.translateBy(x: x, y: y)
        context.scaleBy(x: ratio, y: -ratio)
        context.translateBy(x: -box.midX, y: -box.midY)
        context.setFillColor(ink.cgColor)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
        return true
    }

    func accidental(_ sign: Int, x: CGFloat, y: CGFloat, ink: NSColor) {
        let s = space
        if sign == -2 {
            accidental(-1, x: x - s*0.68, y: y, ink: ink)
            accidental(-1, x: x + s*0.12, y: y, ink: ink)
            return
        }
        if sign == 2 {
            if symbol("𝄪", x: x, y: y, height: s, ink: ink) { return }
            for dx in [-0.5, 0.5] as [CGFloat] {
                for dy in [-0.5, 0.5] as [CGFloat] {
                    context.move(to: .init(x: x + s*dx, y: y + s*dy))
                    context.addLine(to: .init(x: x + s*dx, y: y + s*dy*0.28))
                    context.addLine(to: .init(x: x - s*dx*0.15, y: y + s*dy*0.15))
                    context.addLine(to: .init(x: x + s*dx*0.28, y: y + s*dy))
                    context.closePath()
                    context.setFillColor(ink.cgColor)
                    context.fillPath()
                }
            }
            return
        }
        let height = sign < 0 ? 2.38 : sign == 0 ? 2.45 : 2.18
        if symbol(sign < 0 ? "♭" : sign > 0 ? "♯" : "♮", x: x,
                  y: y - (sign < 0 ? 0.37 * space : 0), height: height * space, ink: ink) { return }
        if sign < 0 {
            line(x - 0.32*s, y - 1.55*s, x - 0.32*s, y + 0.45*s, ink, 0.13*s)
            context.move(to: CGPoint(x: x - 0.32*s, y: y - 0.1*s))
            context.addCurve(to: CGPoint(x: x - 0.32*s, y: y + 0.45*s),
                             control1: CGPoint(x: x + 0.57*s, y: y - s), control2: CGPoint(x: x + 0.58*s, y: y))
            context.strokePath()
        } else {
            let w = sign == 0 ? 0.26*s : 0.48*s
            line(x - 0.2*s, y - s, x - 0.2*s, y + (sign == 0 ? 0.6 : 1.1)*s, ink, 0.1*s)
            line(x + 0.2*s, y - (sign == 0 ? 0.6 : 1.1)*s, x + 0.2*s, y + s, ink, 0.1*s)
            for d in [-0.39, 0.39] as [CGFloat] {
                line(x - w, y + (d + 0.13)*s, x + w, y + (d - 0.13)*s, ink, 0.23*s)
            }
        }
    }

    func percussionClef(x: CGFloat, y: CGFloat, ink: NSColor = .scoreInk) {
        for dx in [-0.4 * space, 0.4 * space] {
            line(x + dx, y - space, x + dx, y + space, ink, 0.48 * space)
        }
    }

    func clef(_ clef: Clef, x: CGFloat, y: CGFloat, ink: NSColor = .scoreInk) {
        let s = space
        switch clef {
        case .treble:
            if symbol("𝄞", x: x, y: y - 0.25*s, height: s * 7.1, ink: ink) { return }
            context.saveGState()
            context.translateBy(x: x, y: y)
            context.scaleBy(x: s, y: s)
            context.setStrokeColor(ink.cgColor)
            context.setLineWidth(0.26)
            context.move(to: .init(x: -0.56, y: 3.12))
            context.addCurve(to: .init(x: -0.24, y: -1.88), control1: .init(x: 1.43, y: 4), control2: .init(x: 0.35, y: 1.1))
            context.addCurve(to: .init(x: 0.32, y: -3.7), control1: .init(x: -0.45, y: -2.7), control2: .init(x: -0.11, y: -3.4))
            context.addCurve(to: .init(x: -1.25, y: 0.55), control1: .init(x: 1.86, y: -1.8), control2: .init(x: -1.28, y: -0.88))
            context.addCurve(to: .init(x: 1.27, y: 1.05), control1: .init(x: -1.3, y: 2.84), control2: .init(x: 1.27, y: 2.2))
            context.addCurve(to: .init(x: -0.54, y: 1.44), control1: .init(x: 1.37, y: -0.85), control2: .init(x: -1.35, y: -0.11))
            context.strokePath()
            dot(-0.56, 3.04, 0.36, ink)
            context.restoreGState()
        case .bass:
            if symbol("𝄢", x: x, y: y - 0.36*s, height: s * 3.35, ink: ink) { return }
            dot(x - s, y - s, 0.37*s, ink)
            dot(x + s, y - 1.5*s, 0.18*s, ink)
            dot(x + s, y - 0.5*s, 0.18*s, ink)
            context.setStrokeColor(ink.cgColor)
            context.setLineWidth(s * 0.31)
            context.move(to: .init(x: x - 1.2*s, y: y - s))
            context.addCurve(to: .init(x: x - 1.1*s, y: y + 1.4*s),
                             control1: .init(x: x - s, y: y - 3.75*s), control2: .init(x: x + 2.82*s, y: y - 1.22*s))
            context.strokePath()
        case .alto, .tenor:
            let cy = y - (clef == .tenor ? s : 0)
            if symbol("𝄡", x: x, y: cy, height: 4.05*s, ink: ink) { return }
            line(x-s, cy-2*s, x-s, cy+2*s, ink, s*0.38)
            line(x-0.58*s, cy-2*s, x-0.58*s, cy+2*s, ink, s*0.13)
            for m in [-s, s] {
                context.move(to: .init(x: x - 0.32*s, y: cy))
                context.addCurve(to: .init(x: x - 0.15*s, y: cy + 1.5*m),
                                 control1: .init(x: x + 1.84*s, y: cy + 0.35*m),
                                 control2: .init(x: x + 1.31*s, y: cy + 2.78*m))
                context.setLineWidth(s*0.31)
                context.strokePath()
            }
        }
    }

    @discardableResult
    func rest(_ value: StaffRhythm, x: CGFloat, y: CGFloat, ink: NSColor, singleLine: Bool = false) -> CGRect {
        let s = space
        let target: CGRect
        if value.power < 2 {
            let rise: CGFloat = value.power == 0 ? (singleLine ? 0 : 1) : 0.55
            let rect = CGRect(x: x - s*0.66, y: y - rise * s, width: 1.32*s, height: 0.55*s)
            fill(rect, ink)
            target = rect.insetBy(dx: -1, dy: -2)
        } else {
            let mark = Array("𝄽𝄾𝄿𝅀𝅁")[min(4, value.power - 2)]
            let height = value.power == 2 ? 3.05 : CGFloat(value.flags) * 0.85 + 1.1
            target = CGRect(x: x - s*0.72, y: y - height*s/2, width: s*1.44, height: height*s)
            if !symbol(mark, x: x, y: y, height: height*s, ink: ink) {
                context.saveGState()
                context.translateBy(x: x, y: y)
                context.scaleBy(x: s, y: s)
                if value.power == 2 {
                    let p = CGMutablePath()
                    p.move(to: .init(x: -0.39, y: -1.6))
                    p.addLine(to: .init(x: 0.47, y: -0.49))
                    p.addLine(to: .init(x: 0.05, y: 0.14))
                    p.addLine(to: .init(x: 0.5, y: 0.8))
                    p.addCurve(to: .init(x: -0.05, y: 1.53), control1: .init(x: -0.18, y: 0.44),
                               control2: .init(x: -0.45, y: 0.81))
                    p.addCurve(to: .init(x: 0.17, y: 0.53), control1: .init(x: -0.94, y: 0.66),
                               control2: .init(x: -0.33, y: 0.28))
                    p.addLine(to: .init(x: -0.45, y: -0.08))
                    p.addLine(to: .init(x: 0.02, y: -0.76))
                    p.closeSubpath()
                    context.addPath(p)
                    context.fillPath()
                } else {
                    let top = -CGFloat(value.flags + 1) * 0.45
                    line(0.52, top, -0.15, -top + 0.18, ink, 0.14)
                    for flag in 0..<value.flags {
                        let yy = top + 0.2 + CGFloat(flag) * 0.81
                        let xx = 0.49 - 0.6 * CGFloat(flag) / CGFloat(value.flags + 1)
                        dot(xx - 0.7, yy, 0.27, ink)
                        context.move(to: .init(x: xx - 0.79, y: yy + 0.13))
                        context.addQuadCurve(to: .init(x: xx, y: yy - 0.11), control: .init(x: xx - 0.5, y: yy + 0.48))
                        context.strokePath()
                    }
                }
                context.restoreGState()
            }
        }
        dots(value, x: x, y: y - s*0.5, ink: ink)
        return target
    }

    func dots(_ value: StaffRhythm, x: CGFloat, y: CGFloat, ink: NSColor) {
        for i in 0..<value.dots {
            dot(x + (1.11 + 0.55 * CGFloat(i)) * space, y, space * 0.16, ink)
        }
    }

    func head(_ value: StaffRhythm, x: CGFloat, y: CGFloat, ink: NSColor, selected: Bool = false,
              shape: PercussionHead = .normal) {
        let s = space
        if selected {
            dot(x, y, s*1.18, NSColor.selectedInk.withAlphaComponent(0.14))
        }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: x, y: y)
        context.scaleBy(x: s, y: s)
        context.setFillColor(ink.cgColor)
        switch shape {
        case .normal:
            if value.power > 0 { context.rotate(by: -0.38) }
            let w: CGFloat = value.power == 0 ? 1.78 : 1.34
            context.addEllipse(in: CGRect(x: -w/2, y: -0.485, width: w, height: 0.97))
            if value.power < 2 {
                context.rotate(by: value.power == 0 ? 0.82 : -0.14)
                context.addEllipse(in: CGRect(x: -0.53, y: -0.245, width: 1.06, height: 0.49))
            }
            context.drawPath(using: .eoFill)
        case .cross:
            let radius: CGFloat = value.power < 2 ? 0.41 : 0.55
            line(-radius, -radius, radius, radius, ink, 0.23)
            line(-radius, radius, radius, -radius, ink, 0.23)
            if value.power < 2 {
                context.setLineWidth(0.15)
                context.strokeEllipse(in: CGRect(x: -0.64, y: -0.64, width: 1.28, height: 1.28))
            }
        case .diamond, .triangle:
            context.move(to: .init(x: 0, y: -0.64))
            let edge: CGFloat = shape == .triangle ? 0.46 : 0
            context.addLine(to: .init(x: 0.62, y: edge))
            if shape == .diamond { context.addLine(to: .init(x: 0, y: 0.64)) }
            context.addLine(to: .init(x: -0.62, y: edge))
            context.closePath()
            context.setStrokeColor(ink.cgColor)
            context.setLineJoin(.round)
            context.setLineWidth(0.18)
            context.drawPath(using: value.power < 2 ? .stroke : .fillStroke)
        }
    }

    func ledger(_ step: Int, x: CGFloat, row: EngravedPart, ink: NSColor) {
        let offset = step - row.middle
        if abs(offset) < 6 { return }
        for distance in stride(from: 6, through: abs(offset), by: 2) {
            let y = row.center - CGFloat(distance * offset.signum()) * space * 0.5
            line(x - space, y, x + space, y, ink, 0.115 * space)
        }
    }

    func flags(_ count: Int, x: CGFloat, y: CGFloat, up: Bool, ink: NSColor) {
        let d = up ? space : -space
        context.setFillColor(ink.cgColor)
        for i in 0..<count {
            let yy = y + CGFloat(i) * d * 0.72
            let length = i == count - 1 ? 2.74 : 1.71
            context.move(to: CGPoint(x: x-0.055*space, y: yy))
            context.addCurve(to: CGPoint(x: x+0.72*space, y: yy + length*d),
                             control1: CGPoint(x: x+0.39*space, y: yy+1.06*d),
                             control2: CGPoint(x: x+1.65*space, y: yy+1.16*d))
            context.addQuadCurve(to: CGPoint(x: x, y: yy+0.86*d),
                                 control: CGPoint(x: x+1.3*space, y: yy+1.62*d))
            context.closePath()
            context.fillPath()
        }
    }

    func curve(from: CGPoint, to: CGPoint, bow: CGFloat, ink: NSColor) {
        let dx = to.x - from.x
        guard dx > space * 0.5 else { return }
        context.setFillColor(ink.cgColor)
        context.move(to: from)
        context.addCurve(to: to, control1: CGPoint(x: from.x + 0.24*dx, y: from.y + bow),
                         control2: CGPoint(x: to.x - 0.24*dx, y: to.y + bow))
        let inner = bow - (bow > 0 ? 1 : -1) * 0.23*space
        context.addCurve(to: from, control1: CGPoint(x: to.x - 0.24*dx, y: to.y + inner),
                         control2: CGPoint(x: from.x + 0.24*dx, y: from.y + inner))
        context.fillPath()
    }
}
