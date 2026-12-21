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
        matches(sound, restrictingTo: nil)
    }

    fileprivate func matches(_ sound: SoundPreset, restrictingTo hits: [PercussionHit]?) -> Bool {
        if query.isEmpty || sound.id == query || sound.instrument?.sourceID == query { return true }
        if builtInOnly {
            guard SoundPreset.builtIns(for: sound.program).contains(sound) else { return false }
            if let exact { return sound.writtenInstrument == exact }
        } else if let exact, sound.writtenInstrument == exact, sound.id.hasPrefix("builtin-") || !sound.hasInstrumentMetadata {
            return true
        }
        let text = instrumentText(sound)
        if containsAllTerms(text) { return true }
        return (hits ?? sound.percussionHits).contains { matchesHit($0, source: text) }
    }

    package func matchingHits(_ sound: SoundPreset) -> [PercussionHit] {
        if builtInOnly && !SoundPreset.builtIns(for: sound.program).contains(sound) { return [] }
        let text = instrumentText(sound)
        guard !containsAllTerms(text) else { return [] }
        return sound.percussionHits.filter { matchesHit($0, source: text) }
    }

    private func matchesHit(_ hit: PercussionHit, source: String) -> Bool {
        containsAllTerms(source + " " + hit.id + " " + hit.name)
    }

    private func instrumentText(_ sound: SoundPreset) -> String {
        if builtInOnly { return sound.name + " " + sound.writtenInstrument.family }
        var text = [sound.name, sound.patch, sound.family, sound.collection, sound.partName,
                    sourceName(sound.instrument)].compactMap { $0 }.joined(separator: " ")
        if sound.id.hasPrefix("builtin-") || !sound.hasInstrumentMetadata {
            let instrument = sound.writtenInstrument
            text += " " + instrument.family + " " + instrument.name
        }
        return text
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
        let instruments = Dictionary(uniqueKeysWithValues: sounds.map { ($0.id, $0) })
        return palettes.filter { palette in
            palette.id == query || palette.name.localizedStandardContains(query) || palette.parts.contains { part in
                if part.name.localizedStandardContains(query) { return true }
                let sound = part.snapshot ?? instruments[part.instrumentID] ?? PalettePart.builtIns[part.instrumentID]
                return sound.map { filter.matches($0, restrictingTo: part.percussion) } ?? false
            }
        }
    }
}
