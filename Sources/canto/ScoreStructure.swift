import ScoreCore

extension ScoreReview {
    static func structure(_ score: Score, arguments: JSON) throws -> JSON {
        let ticks = try (arguments["bars"] as? String).map { try Selection.barRange($0, in: score) } ?? 0..<score.lengthTicks
        let limit = arguments["limit"] as? Int ?? 12
        guard (1...24).contains(limit) else { throw Failure("Choose a section limit from 1 to 24.") }
        let explicit = try (arguments["sections"] as? [JSON]).map { sections in
            guard arguments["limit"] == nil else { throw Failure("Use limit for inferred sections only.") }
            return try StructuralSection.explicit(sections, ticks: ticks, score: score)
        }
        let review = try Self(score, arguments: arguments)
        let bars = StructuralProfile.timeline(review, ticks: ticks)
        var themes: JSON = [:]
        let recurrenceTicks = review.addThemes(in: ticks, to: &themes)
        let sections = explicit ?? StructuralSection.infer(bars, limit: limit, start: ticks.lowerBound,
                                                           score: score, recurrenceTicks: recurrenceTicks)
        let profiles = sections.map { StructuralProfile(bars[$0.span]) }
        let first = ticks.lowerBound / score.ticksPerBar + 1
        var result: JSON = [
            "id": score.id, "revision": score.revision, "scope": "written",
            "mode": explicit == nil ? "inferred" : "explicit", "start": ticks.lowerBound, "end": ticks.upperBound,
            "meter": "\(score.numerator)/\(score.denominator)", "tempo": score.tempo,
            "ticksPerBar": score.ticksPerBar, "ppq": Score.ppq, "trackCount": review.parts.count
        ]
        result["track"] = arguments["track"]
        let tracks = review.trackNames(for: themes)
        result["tracks"] = tracks
        if tracks.count < review.parts.count { result["omittedTracks"] = review.parts.count - tracks.count }
        result["sections"] = sections.indices.map { i -> JSON in
            let section = sections[i], profile = profiles[i]
            let firstBar = first + section.span.lowerBound
            let lastBar = first + section.span.upperBound - 1
            let start = (firstBar - 1) * score.ticksPerBar
            let end = lastBar * score.ticksPerBar
            var activity = profile.activity
            if review.parts.count <= 32, (1...6).contains(profile.parts.count), profile.parts.count < review.parts.count {
                activity["partIDs"] = profile.parts.sorted().map { review.parts[$0].track.id }
            }
            var item: JSON = [
                "bars": firstBar == lastBar ? "\(firstBar)" : "\(firstBar)-\(lastBar)",
                "firstBar": firstBar, "lastBar": lastBar, "start": start, "end": end,
                "startSeconds": score.seconds(at: start), "endSeconds": score.seconds(at: end),
                "boundary": section.boundary, "activity": activity,
                "harmony": review.movement(profile, bars: bars[section.span], firstBar: firstBar,
                                           previous: i > 0 ? profiles[i - 1] : nil)
            ]
            item["name"] = section.name
            if profile.pitchedTicks > 0 {
                item["register"] = ["low": score.pitchName(profile.low), "high": score.pitchName(profile.high),
                                    "meanMidi": roundedMeasure(profile.meanPitch)] as JSON
            }
            item["similarTo"] = StructuralSection.similar(to: i, sections: sections, profiles: profiles,
                                                         bars: bars, firstBar: first)
            return item
        }
        let landmarks = review.landmarks(in: ticks)
        result["landmarks"] = Array(landmarks.prefix(24))
        if landmarks.count > 24 { result["omittedLandmarks"] = landmarks.count - 24 }
        result.merge(themes) { _, new in new }
        return result
    }

    private func trackNames(for themes: JSON) -> [JSON] {
        var referenced = Set<String>()
        if parts.count > 32 {
            for group in themes["linkedThemes"] as? [JSON] ?? [] {
                for entry in group["entries"] as? [JSON] ?? [] {
                    if let id = entry["track"] as? String { referenced.insert(id) }
                }
            }
            for group in themes["recurrences"] as? [JSON] ?? [] {
                if let source = group["source"] as? JSON, let id = source["track"] as? String { referenced.insert(id) }
                for entry in group["returns"] as? [JSON] ?? [] {
                    if let id = entry["track"] as? String { referenced.insert(id) }
                }
            }
        }
        return parts.enumerated().compactMap { index, part -> JSON? in
            guard index < 32 || referenced.contains(part.track.id) else { return nil }
            return ["id": part.track.id, "name": String(part.track.name.prefix(128))]
        }
    }

    private func landmarks(in ticks: Range<Int>) -> [JSON] {
        var references: [(Int, String?)] = score.markers.map { ($0.tick, nil) }
        references.append(contentsOf: score.spots.map { ($0.start(in: score), $0.id) })
        return references.filter { ticks.contains($0.0) || ($0.0 == score.lengthTicks && ticks.upperBound == $0.0) }
            .sorted { $0.0 < $1.0 }.map { tick, id in
                var entry: JSON = ["tick": tick, "position": score.position(tick), "kind": id == nil ? "marker" : "spot"]
                entry["spotID"] = id
                return entry
            }
    }

    private func movement(_ profile: StructuralProfile, bars: ArraySlice<StructuralProfile>,
                          firstBar: Int, previous: StructuralProfile?) -> JSON {
        func name(_ pc: Int) -> String {
            String(score.pitchName(60 + pc).prefix { !$0.isNumber })
        }
        var result: JSON = ["ambiguous": true, "centerCandidates": [JSON](),
                            "changesPerBar": roundedMeasure(Double(profile.changes) / Double(profile.bars))]
        guard profile.pitchedTicks > 0 else { return result }
        result["progression"] = progression(bars)
        if let previous, previous.pitchedTicks > 0 {
            result["distanceFromPrevious"] = StructuralSection.pitchChange(previous, profile)
        }
        let bassTicks = profile.bass.reduce(0, +)
        let classes = profile.chroma.indices.filter { profile.chroma[$0] > 0 }
        if classes.count >= 3, profile.pitchedOnsets >= 3 {
            var ranks: [(pc: Int, weight: Double)] = []
            for pc in classes {
                let weight = 0.55 * Double(profile.bass[pc]) / Double(bassTicks)
                    + 0.45 * Double(profile.chroma[pc]) / Double(profile.pitchedTicks)
                ranks.append((pc, weight))
            }
            ranks.sort { $0.weight > $1.weight }
            result["centerCandidates"] = ranks.prefix(2).map { ["pitch": name($0.pc), "weight": roundedMeasure($0.weight)] as JSON }
            result["ambiguous"] = ranks[0].weight < 0.24 || ranks[0].weight - ranks[1].weight < 0.08 ||
                bassTicks * 4 < profile.ticks
        }
        var path: [(bar: Int, pc: Int)] = []
        for (index, bar) in bars.enumerated() {
            if let pc = bar.bassClass, path.last?.pc != pc { path.append((firstBar + index, pc)) }
        }
        let sample = min(path.count, 6)
        result["bassPath"] = (0..<sample).map { index -> JSON in
            let point = path[index * (path.count - 1) / max(1, sample - 1)]
            return ["bar": point.bar, "pitch": name(point.pc)]
        }
        if path.count > sample { result["omittedBassChanges"] = path.count - sample }
        return result
    }
}

private extension StructuralProfile {
    var activity: JSON {
        var result: JSON = [
            "attacks": attacks, "attacksPerBar": roundedMeasure(attacksPerBar), "onsetsPerBar": roundedMeasure(onsetsPerBar),
            "offBeatShare": roundedMeasure(Double(offBeat) / Double(max(1, onsets))),
            "parts": parts.count, "meanParts": roundedMeasure(meanParts), "meanVoices": roundedMeasure(meanVoices),
            "peakVoices": peakVoices, "silenceShare": roundedMeasure(silence)
        ]
        if attacks > 0 { result["meanVelocity"] = roundedMeasure(meanVelocity) }
        return result
    }
}
