import Foundation
import ScoreCore

extension MusicXML {
    private static let combinations: [Articulation: [Articulation]] = [
        .flutterTongue: [.flutterTongue, .tremolo],
        .multipleTonguing: [.multipleTonguing, .tremolo],
        .bisbigliando: [.bisbigliando, .tremolo],
        .shortHarmonic: [.harmonic, .staccato],
        .sulPonticelloTremolo: [.sulPonticello, .tremolo],
        .mutedMarcato: [.conSordino, .marcato],
        .mutedStaccatissimo: [.conSordino, .staccatissimo],
        .mutedTremolo: [.conSordino, .tremolo],
        .mutedSpiccato: [.conSordino, .spiccato],
        .dampedRods: [.rods, .damped],
        .dampedSoftMallets: [.softMallets, .damped],
        .roll: [.tremolo],
        .rodsRoll: [.rods, .tremolo],
        .softMalletRoll: [.softMallets, .tremolo]
    ]
    private static let marksPrefix = "Cantovellum marks "
    private static let accidentals = [
        -3: "triple-flat", -2: "flat-flat", -1: "flat", 0: "natural", 1: "sharp", 2: "double-sharp", 3: "triple-sharp"
    ]

    static func printedMarks(_ marks: [Articulation]) -> [Articulation] {
        guard marks.contains(where: { combinations[$0] != nil }) else { return marks }
        var seen = Set<Articulation>()
        return marks.flatMap { combinations[$0] ?? [$0] }.filter { seen.insert($0).inserted }
    }

    static func notationXML(_ symbols: [Articulation], for note: Note, in key: KeySignature) -> String {
        var xml = ""
        for mark in symbols {
            switch mark {
            case .accent, .staccato, .staccatissimo, .spiccato, .tenuto:
                xml += "<articulations><\(mark.rawValue)/></articulations>"
            case .marcato: xml += "<articulations><strong-accent/></articulations>"
            case .legato: xml += "<articulations><other-articulation>legato</other-articulation></articulations>"
            case .fall: xml += "<articulations><plop/></articulations>"
            case .rip: xml += "<articulations><scoop/></articulations>"
            case .sforzando: xml += "<dynamics><sfz/></dynamics>"
            case .harmonic: xml += "<technical><harmonic/></technical>"
            case .bartokPizzicato: xml += "<technical><snap-pizzicato/></technical>"
            case .tremolo: xml += "<ornaments><tremolo type=\"single\">3</tremolo></ornaments>"
            case .trill: xml += "<ornaments><trill-mark/></ornaments>"
            case .trillMajorSecond, .trillMinorSecond:
                let half = mark == .trillMinorSecond
                let alter = note.pitch + (half ? 1 : 2) - key.naturalPitch(key.step(note) + 1)
                xml += "<ornaments><trill-mark trill-step=\"\(half ? "half" : "whole")\"/>"
                if let symbol = accidentals[alter] {
                    xml += "<accidental-mark placement=\"above\">\(symbol)</accidental-mark>"
                }
                xml += "</ornaments>"
            case .normal: break
            default:
                let words = mark == .pizzicato ? "pizz." : mark.title.lowercased()
                xml += "<technical><other-technical>\(escape(words))</other-technical></technical>"
            }
        }
        if symbols != note.marks {
            let names = note.marks.map(\.rawValue).joined(separator: " ")
            xml += "<other-notation type=\"single\" print-object=\"no\">\(marksPrefix)\(names)</other-notation>"
        }
        return xml
    }

    static func marks(_ note: XMLElement, notations: [XMLElement], step: Int?, pitch: Int) -> [Articulation] {
        var result = [Articulation]()
        var original: [Articulation]?
        for group in notations.flatMap(\.elements) {
            switch group.name {
            case "articulations", "technical":
                for mark in group.elements {
                    switch mark.name {
                    case "strong-accent": result.append(.marcato)
                    case "plop": result.append(.fall)
                    case "scoop": result.append(.rip)
                    case "snap-pizzicato": result.append(.bartokPizzicato)
                    case "double-tongue", "triple-tongue": result.append(.multipleTonguing)
                    case "other-technical", "other-articulation":
                        let words = mark.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if mark.name == "other-articulation", words == "legato" { result.append(.legato) }
                        else if let value = technique(words) { result.append(value) }
                    default:
                        if let tag = mark.name, let value = Articulation(rawValue: tag) { result.append(value) }
                    }
                }
            case "ornaments":
                let ornaments = group.elements
                for (index, ornament) in ornaments.enumerated() {
                    if ornament.name == "tremolo" { result.append(.tremolo) }
                    if ornament.name == "trill-mark" {
                        let accidental = ornaments.dropFirst(index + 1).prefix { $0.name == "accidental-mark" }
                            .first { $0.attribute("placement") != "below" }?.stringValue
                        result.append(trill(ornament.attribute("trill-step"), accidental: accidental, step: step, pitch: pitch))
                    }
                }
            case "dynamics" where group.child("sfz") != nil: result.append(.sforzando)
            case "glissando" where group.attribute("type") == "start": result.append(.glissando)
            case "other-notation":
                if let text = group.stringValue, text.hasPrefix(marksPrefix) {
                    original = text.dropFirst(marksPrefix.count).split(separator: " ").compactMap { Articulation(rawValue: String($0)) }
                }
            default: break
            }
        }
        if note.attribute("pizzicato") == "yes", !result.contains(where: \.isPizzicato) { result.append(.pizzicato) }
        if note.child("play")?.text("mute") == "on", !result.contains(.conSordino) { result.append(.conSordino) }
        if let original, printedMarks(original) == result { return original }
        return result
    }

    private static func technique(_ words: String) -> Articulation? {
        let text = words.lowercased()
        switch text {
        case "strong-accent": return .marcato
        case "pizz.": return .pizzicato
        case "sul pont.": return .sulPonticello
        case "con sord.": return .conSordino
        case "gliss.": return .glissando
        case "flz.": return .flutterTongue
        case "bisbigl.": return .bisbigliando
        default: return Articulation.allCases.first { $0.title.lowercased() == text } ?? Articulation(rawValue: words)
        }
    }

    private static func trill(_ interval: String?, accidental: String?, step: Int?, pitch: Int) -> Articulation {
        if interval == "half" { return .trillMinorSecond }
        if interval == "whole" { return .trillMajorSecond }
        guard let step, let accidental, let alter = accidentals.first(where: { $0.value == accidental })?.key else { return .trill }
        switch KeySignature(0).naturalPitch(step + 1) + alter - pitch {
        case 1: return .trillMinorSecond
        case 2: return .trillMajorSecond
        default: return .trill
        }
    }
}
