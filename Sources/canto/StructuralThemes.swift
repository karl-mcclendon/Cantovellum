import ScoreCore

private struct ThemeEntry {
    let passage: Passage
    let tick: Int
}

private struct PhrasePoint {
    let tick: Int
    let pitch: Int
    let id: String
}

private struct PhraseStart {
    let part: Int
    let index: Int
    let tick: Int

    func overlaps(_ other: Self) -> Bool {
        part == other.part && abs(index - other.index) < 4
    }
}

private struct PhraseReturn {
    let start: PhraseStart
    let length: Int
    let inverted: Bool
    let shift: Int
    let scale: Double?
    let altered: Int?

    var strength: Int { length - (scale == nil ? 2 : 0) - (altered == nil ? 0 : 1) }
}

private struct PhraseFamily {
    let source: PhraseStart
    var best = 0
    var returns: [PhraseReturn] = []

    var rank: Int { best * 3 + min(returns.count, 16) }

    mutating func add(_ match: PhraseReturn) {
        if let last = returns.last, match.start.overlaps(last.start) { return }
        returns.append(match)
        best = max(best, match.strength)
    }

    var examples: [PhraseReturn] {
        let limit = 6
        guard returns.count > limit else { return returns }
        var indices = Set([0, returns.count - 1])
        func include(_ index: Int?) {
            if indices.count < limit, let index { indices.insert(index) }
        }
        include(returns.firstIndex { ($0.scale ?? 1) > 1 })
        include(returns.firstIndex { ($0.scale ?? 1) < 1 })
        include(returns.firstIndex { $0.inverted })
        include(returns.indices.max { returns[$0].shift < returns[$1].shift })
        include(returns.firstIndex { $0.altered != nil })
        include(returns.firstIndex { $0.scale == nil })
        include(returns.firstIndex { $0.strength == best })
        while indices.count < limit {
            let sorted = indices.sorted()
            let gaps = zip(sorted, sorted.dropFirst())
            guard let gap = gaps.max(by: { $0.1 - $0.0 < $1.1 - $1.0 }) else { break }
            include((gap.0 + gap.1) / 2)
        }
        return indices.sorted().map { returns[$0] }
    }
}

extension ScoreReview {
    func addThemes(in ticks: Range<Int>, to result: inout JSON) -> [Int] {
        addLinkedThemes(in: ticks, to: &result)
        let lines = parts.map { part -> [PhrasePoint] in
            var line: [PhrasePoint] = []
            guard !part.unpitched else { return line }
            for attack in part.attacks where ticks.contains(attack.note.start) {
                let note = attack.note
                if line.last?.tick == note.start { line.removeLast() }
                line.append(PhrasePoint(tick: note.start, pitch: note.pitch, id: note.id))
            }
            return line
        }
        var starts: [PhraseStart] = []
        for (part, line) in lines.enumerated() where line.count >= 4 {
            for i in 0...(line.count - 4) {
                starts.append(PhraseStart(part: part, index: i, tick: line[i].tick))
            }
        }
        starts.sort { $0.tick < $1.tick }
        var families: [[Int]: PhraseFamily] = [:]
        for start in starts {
            let line = lines[start.part]
            let cell = line[start.index..<(start.index + 4)]
            let gaps = zip(cell.dropFirst(), cell).map { $0.tick - $1.tick }
            guard gaps.allSatisfy({ $0 <= score.ticksPerBar }),
                  Set(cell.map { $0.pitch % 12 }).count >= 3 else { continue }
            let steps = zip(cell.dropFirst(), cell).map { $0.pitch - $1.pitch }
            let sign = (steps.first { $0 != 0 } ?? 0) < 0 ? -1 : 1
            let key = steps.map { $0 * sign }
            guard Set(key).count > 1, !key.allSatisfy({ (1...2).contains($0) }) else { continue }
            guard let source = families[key]?.source else {
                if families.count < 32_768 { families[key] = PhraseFamily(source: start) }
                else { result["recurrenceIndexLimited"] = true }
                continue
            }
            guard start.tick != source.tick, !source.overlaps(start),
                  let match = comparePhrase(source, start, lines: lines) else { continue }
            families[key]?.add(match)
        }
        let ranked = families.values.filter { !$0.returns.isEmpty }.sorted {
            if $0.rank != $1.rank { return $0.rank > $1.rank }
            return ($0.source.tick, $0.source.part) < ($1.source.tick, $1.source.part)
        }
        var selected: [PhraseFamily] = []
        var used: [PhraseStart] = []
        for family in ranked {
            if used.contains(where: { $0.overlaps(family.source) }) { continue }
            used.append(family.source)
            used.append(contentsOf: family.examples.map(\.start))
            selected.append(family)
            if selected.count == 4 { break }
        }
        result["recurrences"] = selected.map { describe($0, lines: lines) }
        guard let primary = selected.first else { return [] }
        var entries = [primary.source.tick]
        for match in primary.returns where entries.last != match.start.tick { entries.append(match.start.tick) }
        return entries
    }

    private func comparePhrase(_ a: PhraseStart, _ b: PhraseStart, lines: [[PhrasePoint]]) -> PhraseReturn? {
        let left = lines[a.part], right = lines[b.part]
        let length = min(16, left.count - a.index, right.count - b.index, a.part == b.part ? b.index - a.index : 16)
        let l = left[a.index], r = right[b.index]
        let shift = r.pitch - l.pitch
        let inverted = (1...3).contains { right[b.index + $0].pitch - left[a.index + $0].pitch != shift }
        let scale = Double(right[b.index + 3].tick - r.tick) / Double(left[a.index + 3].tick - l.tick)
        func pitchMatches(_ i: Int) -> Bool {
            let offset = left[a.index + i].pitch - l.pitch
            return right[b.index + i].pitch - r.pitch == (inverted ? -offset : offset)
        }
        var altered: Int?
        var proportional = true
        var matched = 1
        for i in 1..<length {
            let x = left[a.index + i], y = right[b.index + i]
            guard x.tick - left[a.index + i - 1].tick <= score.ticksPerBar,
                  y.tick - right[b.index + i - 1].tick <= score.ticksPerBar else { break }
            if !pitchMatches(i) {
                guard i >= 4, altered == nil, i + 1 < length, pitchMatches(i + 1) else { break }
                altered = i
            }
            let fits = abs(Double(x.tick - l.tick) * scale - Double(y.tick - r.tick)) <= 1
            if i >= 4 && (!proportional || !fits) { break }
            proportional = proportional && fits
            matched += 1
        }
        guard matched >= 4 else { return nil }
        if let index = altered, index + 1 >= matched { matched = index; altered = nil }
        return PhraseReturn(start: b, length: matched, inverted: inverted, shift: shift,
                            scale: proportional ? roundedMeasure(scale) : nil, altered: altered)
    }

    private func describe(_ family: PhraseFamily, lines: [[PhrasePoint]]) -> JSON {
        func point(_ start: PhraseStart) -> JSON {
            ["track": parts[start.part].track.id, "tick": start.tick, "position": score.position(start.tick),
             "noteID": lines[start.part][start.index].id]
        }
        let source = family.source
        let line = lines[source.part]
        let notes = line[source.index..<(source.index + 4)]
        let intervals = zip(notes.dropFirst(), notes).map { $0.pitch - $1.pitch }
        let gaps = zip(notes.dropFirst(), notes).map { $0.tick - $1.tick }
        let returns = family.examples.map { match -> JSON in
            var item = point(match.start)
            item["notes"] = match.length
            if match.inverted { item["inverted"] = true }
            else { item["transpose"] = match.shift }
            if let scale = match.scale { item["timeScale"] = scale }
            else { item["rhythmChanged"] = true }
            if let altered = match.altered { item["alteredNote"] = altered + 1 }
            return item
        }
        return ["source": point(source), "intervals": intervals, "onsetGaps": gaps,
                "returnCount": family.returns.count, "omittedReturns": family.returns.count - returns.count, "returns": returns]
    }

    private func addLinkedThemes(in ticks: Range<Int>, to result: inout JSON) {
        let passages = Dictionary(grouping: score.passages.filter { $0.motifID != nil }, by: \.trackID)
        var byID: [String: Note] = [:]
        var groups: [String: [ThemeEntry]] = [:]
        for part in parts {
            guard !part.unpitched, let uses = passages[part.track.id] else { continue }
            let linked = Set(uses.flatMap(\.noteIDs))
            for note in part.track.notes where linked.contains(note.id) { byID[note.id] = note }
            for use in uses {
                let notes = use.noteIDs.compactMap { byID[$0] }
                guard let id = use.motifID, let first = notes.map(\.start).min(), first < ticks.upperBound,
                      notes.contains(where: { $0.start + $0.duration > ticks.lowerBound }) else { continue }
                groups[id, default: []].append(ThemeEntry(passage: use, tick: first))
            }
        }
        let ids = groups.keys.sorted {
            let a = groups[$0]?.count ?? 0, b = groups[$1]?.count ?? 0
            return a == b ? $0 < $1 : a > b
        }
        if ids.count > 4 { result["omittedLinkedThemes"] = ids.count - 4 }
        let limit = 24 / max(1, min(4, ids.count))
        result["linkedThemes"] = ids.prefix(4).compactMap { id -> JSON? in
            guard let uses = groups[id], let motif = score.motifs.first(where: { $0.id == id }) else { return nil }
            let ordered = uses.sorted { ($0.tick, $0.passage.id) < ($1.tick, $1.passage.id) }
            let sketch = motif.notes.sorted(by: Selection.noteOrder)
            let sample = min(limit, uses.count)
            let entries = (0..<sample).map { index -> JSON in
                let i = index * (uses.count - 1) / max(1, sample - 1)
                let use = ordered[i]
                let notes = use.passage.noteIDs.compactMap { byID[$0] }.sorted(by: Selection.noteOrder)
                var entry: JSON = ["passageID": use.passage.id, "track": use.passage.trackID,
                                   "tick": use.tick, "position": score.position(use.tick), "notes": notes.count]
                if i > 0 { entry["gapTicks"] = use.tick - ordered[i - 1].tick }
                describePlacement(sketch, notes, in: &entry)
                return entry
            }
            return ["motifID": id, "count": uses.count, "entries": entries]
        }
    }

    private func describePlacement(_ sketch: [Note], _ notes: [Note], in entry: inout JSON) {
        guard sketch.count == notes.count, notes.count >= 2 else { return }
        let pairs = zip(sketch, notes)
        let shift = notes[0].pitch - sketch[0].pitch
        let sum = notes[0].pitch + sketch[0].pitch
        if pairs.allSatisfy({ $1.pitch - $0.pitch == shift }) { entry["transpose"] = shift }
        else if pairs.allSatisfy({ $1.pitch + $0.pitch == sum }) { entry["inverted"] = true }
        else {
            entry["changedIntervals"] = (1..<notes.count).filter { i in
                notes[i].pitch - notes[i - 1].pitch != sketch[i].pitch - sketch[i - 1].pitch
            }.count
        }
        let end = notes.count - 1
        let length = sketch[end].start - sketch[0].start
        guard length > 0, notes[end].start > notes[0].start else { return }
        let scale = Double(notes[end].start - notes[0].start) / Double(length)
        if pairs.allSatisfy({ abs(Double($0.start - sketch[0].start) * scale - Double($1.start - notes[0].start)) <= 1 }) {
            entry["timeScale"] = roundedMeasure(scale)
        } else { entry["rhythmChanged"] = true }
    }
}
