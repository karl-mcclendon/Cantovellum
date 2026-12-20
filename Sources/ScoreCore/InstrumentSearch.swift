import Foundation

package struct InstrumentSearch: Sendable {
    package let query: String
    package let builtInOnly: Bool
    private let terms: [String]
    private let exact: Instrument?

    package init(_ search: String) {
        query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var words = query.lowercased().split(whereSeparator: \.isWhitespace)
        if let index = words.firstIndex(where: { $0 == "gm" || $0 == "built-in" || $0 == "builtin" }) {
            words.remove(at: index)
            builtInOnly = true
        } else if let index = words.firstIndex(of: "general"), words.dropFirst(index + 1).first == "midi" {
            words.removeSubrange(index...index + 1)
            builtInOnly = true
        } else {
            builtInOnly = false
        }
        terms = words.map(String.init)
        exact = Instrument.find(words.joined(separator: " "))
    }

    package func matches(_ source: Plugin?) -> Bool {
        if let source, source.sourceID == query { return true }
        if builtInOnly, source != nil { return false }
        return containsAllTerms(sourceName(source))
    }

    package func matches(_ sound: SoundPreset) -> Bool {
        if query.isEmpty || sound.id == query || sound.instrument?.sourceID == query { return true }
        if builtInOnly {
            guard SoundPreset.builtIns(for: sound.program).contains(sound) else { return false }
            if let exact { return sound.writtenInstrument == exact }
            return containsAllTerms(sound.name + " " + sound.writtenInstrument.family)
        }
        var text = [sound.name, sound.patch, sound.family, sound.collection, sound.partName,
                    sourceName(sound.instrument)].compactMap { $0 }.joined(separator: " ")
        if sound.id.hasPrefix("builtin-") || !sound.hasInstrumentMetadata {
            let instrument = sound.writtenInstrument
            if instrument == exact { return true }
            text += " " + instrument.family + " " + instrument.name
        }
        return containsAllTerms(text)
    }

    private func containsAllTerms(_ text: String) -> Bool {
        terms.allSatisfy { text.localizedStandardContains($0) }
    }

    private func sourceName(_ source: Plugin?) -> String {
        guard let source else { return "Built-in General MIDI GM" }
        if source.type == "aumu", source.subtype == "Sant", source.manufacturer == "SpFi" {
            return "\(source.name) BBCSO BBC Symphony Orchestra Spitfire Audio"
        }
        return source.name
    }
}

extension Plugin {
    package var sourceID: String { "\(type):\(manufacturer):\(subtype)" }
}

extension SoundLibrary {
    package func matchingPalettes(_ search: String) -> [InstrumentPalette] {
        let filter = InstrumentSearch(search)
        let query = filter.query
        guard !query.isEmpty else { return palettes }
        let matches = Set(sounds.filter(filter.matches).map(\.id))
        return palettes.filter { palette in
            palette.id == query || palette.name.localizedStandardContains(query) || palette.parts.contains { part in
                if part.name.localizedStandardContains(query) { return true }
                if let snapshot = part.snapshot { return filter.matches(snapshot) }
                if matches.contains(part.instrumentID) { return true }
                return PalettePart.builtIns[part.instrumentID].map(filter.matches) ?? false
            }
        }
    }
}
