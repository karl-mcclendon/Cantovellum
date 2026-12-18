extension PatchTechnique {
    public var suggestedMark: Articulation? {
        switch name {
        case "Long", "Short Sustained", "Short Hits", "Hits", "Piano": return .normal
        case "Legato (Extended)": return .legato
        case "Legato": return .legatoText
        case "Short Staccato": return .staccato
        case "Short Staccatissimo": return .staccatissimo
        case "Short Tenuto": return .tenuto
        case "Short Marcato", "Long Marcato Attack": return .marcato
        case "Short Pizzicato": return .pizzicato
        case "Tremolo": return .tremolo
        case "Long Trills": return .trill
        case "Trill (Major 2nd)": return .trillMajorSecond
        case "Trill (Minor 2nd)": return .trillMinorSecond
        case "Long Flutter": return .flutterTongue
        case "Multitongue": return .multipleTonguing
        case "Falls": return .fall
        case "Rips": return .rip
        case "Long Cuivre": return .cuivre
        case "Long Sfz": return .sforzando
        case "Long CS", "Long (Muted)": return .conSordino
        case "Short Marcato (Muted)": return .mutedMarcato
        case "Short Staccatissimo (Muted)": return .mutedStaccatissimo
        case "Short Spiccato": return .spiccato
        case "Long Flautando": return .flautando
        case "Short Col Legno": return .colLegno
        case "Long Sul Tasto": return .sulTasto
        case "Long Harmonics": return .harmonic
        case "Short Harmonics": return .shortHarmonic
        case "Short Pizzicato Bartok": return .bartokPizzicato
        case "Long Sul Pont": return .sulPonticello
        case "Tremolo Sul Pont": return .sulPonticelloTremolo
        case "Tremolo CS": return .mutedTremolo
        case "Short Spiccato CS", "Short Spicc CS": return .mutedSpiccato
        case "Short Damped", "Short Hits Damped": return .damped
        case "Short Damped Medium": return .halfDamped
        case "Short Hits Super Damped": return .stoppedHit
        case "Short Gliss": return .glissando
        case "Long Bisbigliando Trem": return .bisbigliando
        case "Short Hits Bowed": return .bowed
        case "Long Rolls": return .roll
        case "Short Hits Hotrods": return .rods
        case "Hotrods Hits Damped": return .dampedRods
        case "Long Rolls Hotrods": return .rodsRoll
        case "Short Hits Soft": return .softMallets
        case "Short Hits Damped Soft": return .dampedSoftMallets
        case "Long Rolls Soft": return .softMalletRoll
        default: return nil
        }
    }
}

extension SoundPreset {
    package func automaticMark(for item: PatchTechnique) -> Articulation? {
        guard let patch = BBCArticulations.read(instrument),
              let mark = patch.suggestedTechniques.first(where: { $0.value.id == item.id })?.key,
              !mappings.contains(where: { $0.written == mark }),
              let rule = automaticMapping(for: mark), item.matches(rule) else { return nil }
        return mark
    }

    public func automaticMapping(for written: Articulation) -> ArticulationMapping? {
        guard !written.isLegacy, let patch = BBCArticulations.read(instrument),
              let detected = patch.suggestedTechniques[written], detected.trigger.sendsMIDI else { return nil }
        let item: PatchTechnique
        if let customTechniques {
            guard let edited = customTechniques.first(where: { $0.id == detected.id }) else { return nil }
            item = edited
        } else {
            item = detected
        }
        let reset = techniqueReset.trigger
        guard item.trigger.sendsMIDI, reset.kind == item.trigger.kind,
              reset.kind != .controller || reset.number == item.trigger.number else { return nil }
        return ArticulationMapping(written: written, technique: item.name, trigger: item.trigger,
                                   gate: written.isLegato ? 1.04 : 1)
    }

    private static let combinations: [(Articulation, Articulation, Articulation)] = [
        (.conSordino, .marcato, .mutedMarcato),
        (.conSordino, .staccatissimo, .mutedStaccatissimo),
        (.conSordino, .spiccato, .mutedSpiccato),
        (.conSordino, .tremolo, .mutedTremolo),
        (.sulPonticello, .tremolo, .sulPonticelloTremolo),
        (.harmonic, .staccato, .shortHarmonic),
        (.rods, .damped, .dampedRods),
        (.rods, .roll, .rodsRoll),
        (.softMallets, .damped, .dampedSoftMallets),
        (.softMallets, .roll, .softMalletRoll)
    ]

    public func playbackMarks(for marks: [Articulation]) -> [Articulation] {
        guard marks.count > 1, marks.contains(where: { !$0.isLegacy }) else { return marks }
        var result = marks
        if marks.contains(.legatoText) { result.removeAll { $0 == .legato } }
        if marks.contains(.bartokPizzicato) { result.removeAll { $0 == .pizzicato } }
        if marks.contains(.staccatissimo) { result.removeAll { $0 == .staccato } }
        if marks.contains(.trillMajorSecond) || marks.contains(.trillMinorSecond) {
            result.removeAll { $0 == .trill }
        }
        for (first, second, combined) in Self.combinations {
            if result.contains(combined) {
                result.removeAll { $0 == first || $0 == second }
            } else if let a = result.firstIndex(of: first), let b = result.firstIndex(of: second),
                      mappings.contains(where: { $0.written == combined }) || automaticMapping(for: combined) != nil {
                result[min(a, b)] = combined
                result.remove(at: max(a, b))
            }
        }
        return result
    }
}
