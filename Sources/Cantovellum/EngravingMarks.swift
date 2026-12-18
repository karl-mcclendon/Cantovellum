import AppKit
import ScoreCore

struct StaffMarkings {
    enum Symbol: CaseIterable {
        case dot, tenuto, wedge, accent, marcato, harmonic, snap

        var advance: CGFloat {
            switch self {
            case .dot, .tenuto: 1
            case .wedge, .accent, .marcato, .harmonic: 1.3
            case .snap: 1.8
            }
        }
    }

    static let lineHeight: CGFloat = 2
    private(set) var symbols = [Symbol: Articulation]()
    private(set) var directions = [(mark: Articulation, text: String)]()
    private(set) var tremolo: Articulation?

    var stackHeight: CGFloat { symbols.keys.reduce(0) { $0 + $1.advance } }

    init(_ marks: Set<Articulation>, direction: PlayingDirection?, continuing: Set<Articulation> = []) {
        if direction == .arco { directions.append((.normal, "arco")) }
        if direction == .pizzicato, !marks.contains(.pizzicato) { directions.append((.pizzicato, "pizz.")) }
        guard !marks.isEmpty else { return }
        let ordered = marks.count == 1 ? Array(marks) : Articulation.allCases.filter(marks.contains)
        for mark in ordered {
            func label(_ text: String) { directions.append((mark, text)) }
            func symbol(_ kind: Symbol) {
                if symbols[kind] == nil { symbols[kind] = mark }
            }
            if mark.usesRepeatedAttacks, tremolo == nil { tremolo = mark }
            switch mark {
            case .normal, .legato, .tremolo, .sforzando, .fall, .rip: break
            case .staccato: symbol(.dot)
            case .tenuto: symbol(.tenuto)
            case .staccatissimo: symbol(.wedge)
            case .accent: symbol(.accent)
            case .marcato: symbol(.marcato)
            case .pizzicato: label("pizz.")
            case .legatoText: label("legato")
            case .trill: label("tr")
            case .trillMajorSecond: label("tr W.T.")
            case .trillMinorSecond: label("tr H.T.")
            case .glissando: label("gliss.")
            case .flutterTongue: label("flz.")
            case .multipleTonguing: label("multi-tongue")
            case .cuivre: label("cuivré")
            case .spiccato, .mutedSpiccato:
                symbol(.dot)
                if !continuing.contains(mark) || symbols[.dot] != mark {
                    label("spicc.")
                    if mark == .mutedSpiccato { label("con sord.") }
                }
            case .flautando: label("flaut.")
            case .colLegno: label("col legno")
            case .sulTasto: label("sul tasto")
            case .harmonic: symbol(.harmonic)
            case .shortHarmonic:
                if symbols[.dot] != nil && symbols[.harmonic] != nil { label("short harm.") }
                symbol(.dot)
                symbol(.harmonic)
            case .bartokPizzicato: symbol(.snap)
            case .sulPonticello, .sulPonticelloTremolo: label("sul pont.")
            case .conSordino, .mutedTremolo: label("con sord.")
            case .mutedMarcato:
                symbol(.marcato)
                label("con sord.")
            case .mutedStaccatissimo:
                symbol(.wedge)
                label("con sord.")
            case .damped: label("damp.")
            case .halfDamped: label("½ damp.")
            case .stoppedHit: label("stopped")
            case .bisbigliando: label("bisbigl.")
            case .bowed: label("arco")
            case .roll:
                if tremolo != .roll { label("roll") }
            case .rods, .rodsRoll: label("rods")
            case .dampedRods: label("damped rods")
            case .softMallets, .softMalletRoll: label("soft mallets")
            case .dampedSoftMallets:
                label("damp.")
                label("soft mallets")
            }
        }
    }

    static func font(_ space: CGFloat) -> NSFont {
        let size = max(9, space * 1.5)
        return NSFont(name: "TimesNewRomanPS-BoldItalicMT", size: size) ?? .boldSystemFont(ofSize: size)
    }

    static func width(_ text: String, space: CGFloat) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font(space)]).width + 2
    }
}

extension StaffInk {
    func symbol(_ symbol: StaffMarkings.Symbol, at x: CGFloat, y: CGFloat, side: CGFloat, ink: NSColor) {
        let s = space
        switch symbol {
        case .dot:
            dot(x, y, 0.21*s, ink)
        case .tenuto:
            line(x - 0.67*s, y, x + 0.67*s, y, ink, 0.17*s)
        case .wedge:
            context.setFillColor(ink.cgColor)
            context.move(to: CGPoint(x: x, y: y - side * 0.56*s))
            context.addLine(to: CGPoint(x: x - 0.31*s, y: y + side * 0.5*s))
            context.addLine(to: CGPoint(x: x + 0.31*s, y: y + side * 0.5*s))
            context.closePath()
            context.fillPath()
        case .accent:
            line(x - 0.71*s, y - 0.35*s, x + 0.71*s, y, ink, 0.18*s)
            line(x - 0.71*s, y + 0.35*s, x + 0.71*s, y, ink, 0.15*s)
        case .marcato:
            line(x - 0.45*s, y + 0.5*s, x, y - 0.5*s, ink, 0.12*s)
            line(x, y - 0.5*s, x + 0.45*s, y + 0.5*s, ink, 0.24*s)
        case .harmonic, .snap:
            let cy = symbol == .snap ? y - side * 0.22*s : y
            let r = (symbol == .snap ? 0.5 : 0.42) * s
            context.setStrokeColor(ink.cgColor)
            context.setLineWidth(0.15*s)
            context.strokeEllipse(in: CGRect(x: x-r, y: cy-r, width: 2*r, height: 2*r))
            if symbol == .snap { line(x, cy, x, cy + side * 1.05*s, ink, 0.15*s) }
        }
    }

    func approach(to x: CGFloat, y: CGFloat, dy: CGFloat, ink: NSColor) {
        context.setStrokeColor(ink.cgColor)
        context.setLineWidth(0.18 * space)
        context.move(to: CGPoint(x: x - 1.9 * space, y: y + dy))
        context.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: x - 1.25 * space, y: y))
        context.strokePath()
    }
}
