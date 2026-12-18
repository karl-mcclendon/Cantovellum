public enum ArticulationGroup: String, CaseIterable, Sendable {
    case common = "Common"
    case expression = "Expression"
    case ornaments = "Ornaments"
    case winds = "Winds & brass"
    case strings = "Strings"
    case muted = "Muted"
    case percussion = "Percussion & harp"

    public var marks: [Articulation] { Articulation.allCases.filter { $0.group == self } }
}

public enum Articulation: String, CaseIterable, Codable, Sendable {
    case normal, legato, staccato, tenuto, accent, marcato, pizzicato, tremolo
    case legatoText, staccatissimo, sforzando
    case trill, trillMajorSecond, trillMinorSecond, glissando
    case flutterTongue, multipleTonguing, fall, rip, cuivre
    case spiccato, flautando, colLegno, sulTasto, harmonic, shortHarmonic, bartokPizzicato
    case sulPonticello, sulPonticelloTremolo
    case conSordino, mutedMarcato, mutedStaccatissimo, mutedTremolo, mutedSpiccato
    case damped, halfDamped, stoppedHit, bisbigliando, bowed, roll
    case rods, dampedRods, rodsRoll, softMallets, dampedSoftMallets, softMalletRoll

    public var group: ArticulationGroup { label.group }
    public var title: String { label.title }
    public var isLegacy: Bool { group == .common }
    public var isLegato: Bool { self == .legato || self == .legatoText }
    public var isPizzicato: Bool { self == .pizzicato || self == .bartokPizzicato }
    public var isShort: Bool { ArticulationMapping.standard(self).gate < ArticulationMapping.standard(.normal).gate }

    public var usesRepeatedAttacks: Bool {
        switch self {
        case .tremolo, .mutedTremolo, .sulPonticelloTremolo, .flutterTongue, .multipleTonguing,
             .bisbigliando, .roll, .rodsRoll, .softMalletRoll: return true
        default: return false
        }
    }

    private var label: (group: ArticulationGroup, title: String) {
        switch self {
        case .normal: return (.common, "Normal")
        case .legato: return (.common, "Slur / Legato")
        case .staccato: return (.common, "Staccato")
        case .tenuto: return (.common, "Tenuto")
        case .accent: return (.common, "Accent")
        case .marcato: return (.common, "Marcato")
        case .pizzicato: return (.common, "Pizzicato")
        case .tremolo: return (.common, "Tremolo")
        case .legatoText: return (.expression, "Legato")
        case .staccatissimo: return (.expression, "Staccatissimo")
        case .sforzando: return (.expression, "Sforzando")
        case .trill: return (.ornaments, "Trill")
        case .trillMajorSecond: return (.ornaments, "Trill (major second)")
        case .trillMinorSecond: return (.ornaments, "Trill (minor second)")
        case .glissando: return (.ornaments, "Glissando")
        case .flutterTongue: return (.winds, "Flutter tongue")
        case .multipleTonguing: return (.winds, "Multiple tonguing")
        case .fall: return (.winds, "Fall")
        case .rip: return (.winds, "Rip")
        case .cuivre: return (.winds, "Cuivré")
        case .spiccato: return (.strings, "Spiccato")
        case .flautando: return (.strings, "Flautando")
        case .colLegno: return (.strings, "Col legno")
        case .sulTasto: return (.strings, "Sul tasto")
        case .harmonic: return (.strings, "Harmonic")
        case .shortHarmonic: return (.strings, "Short harmonic")
        case .bartokPizzicato: return (.strings, "Bartók pizzicato")
        case .sulPonticello: return (.strings, "Sul ponticello")
        case .sulPonticelloTremolo: return (.strings, "Sul ponticello tremolo")
        case .conSordino: return (.muted, "Con sordino")
        case .mutedMarcato: return (.muted, "Muted marcato")
        case .mutedStaccatissimo: return (.muted, "Muted staccatissimo")
        case .mutedTremolo: return (.muted, "Muted tremolo")
        case .mutedSpiccato: return (.muted, "Muted spiccato")
        case .damped: return (.percussion, "Damped")
        case .halfDamped: return (.percussion, "Half damped")
        case .stoppedHit: return (.percussion, "Stopped hit")
        case .bisbigliando: return (.percussion, "Bisbigliando")
        case .bowed: return (.percussion, "Bowed")
        case .roll: return (.percussion, "Roll")
        case .rods: return (.percussion, "Rods")
        case .dampedRods: return (.percussion, "Damped rods")
        case .rodsRoll: return (.percussion, "Roll with rods")
        case .softMallets: return (.percussion, "Soft mallets")
        case .dampedSoftMallets: return (.percussion, "Damped soft mallets")
        case .softMalletRoll: return (.percussion, "Soft mallet roll")
        }
    }
}
