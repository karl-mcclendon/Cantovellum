import Foundation

extension Spot {
    fileprivate func guidanceTicks(in score: Score) -> Range<Int>? {
        let tick = start(in: score)
        guard tick >= 0, tick < Int.max else { return nil }
        return tick..<max(tick + 1, end(in: score) ?? tick)
    }

    package var displayTitle: String {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        let first = text.prefix(120).trimmingCharacters(in: .whitespacesAndNewlines).prefix { !$0.isNewline }
        return first.isEmpty ? "Untitled spot" : String(first)
    }
}

extension SketchIntent.Values {
    package func inheriting(_ base: Self) -> Self {
        Self(prominence: prominence ?? base.prominence, fidelity: fidelity ?? base.fidelity,
             recurrence: recurrence ?? base.recurrence)
    }

    package var summary: String {
        let choices = [prominence?.rawValue, fidelity?.rawValue, recurrence?.rawValue].compactMap { $0?.capitalized }
        return choices.isEmpty ? "Agent decides" : choices.joined(separator: " · ")
    }

    package var instruction: String {
        var phrases: [String] = []
        switch prominence {
        case .subtle: phrases.append("Keep the idea in the background.")
        case .supporting: phrases.append("Let it support the main idea.")
        case .featured: phrases.append("Give it a clear moment in the foreground.")
        case .dominant: phrases.append("Let it lead the music.")
        case nil: break
        }
        switch fidelity {
        case .inspiration: phrases.append("Borrow its character freely.")
        case .recognizable: phrases.append("Keep it recognizable through variations.")
        case .faithful: phrases.append("Follow the sketch closely. Keep any written pitches and rhythms.")
        case nil: break
        }
        switch recurrence {
        case .once: phrases.append("Use it once within the chosen scope.")
        case .occasional: phrases.append("Bring it back sparingly.")
        case .recurring: phrases.append("Return to it regularly.")
        case .continuous: phrases.append("Sustain it throughout the span.")
        case nil: break
        }
        return phrases.joined(separator: " ")
    }
}

extension SketchIntent.Location {
    package func tickRange(in score: Score) -> Range<Int>? {
        if let spotID {
            return score.spots.first { $0.id == spotID }?.guidanceTicks(in: score)
        }
        guard let startBar, let endBar, (1...10_000).contains(startBar),
              endBar >= startBar, endBar <= score.bars else { return nil }
        return (startBar - 1) * score.ticksPerBar..<endBar * score.ticksPerBar
    }

    package func label(in score: Score) -> String {
        if let spotID { return score.spots.first { $0.id == spotID }?.displayTitle ?? "Missing spot" }
        guard let startBar, let endBar else { return "Choose bars" }
        return startBar == endBar ? "Bar \(startBar)" : "Bars \(startBar)–\(endBar)"
    }
}

extension SketchIntent {
    package var scopeTitle: String { scope == .global ? "Whole score" : "Local only" }

    package func barDirection(at tick: Int, in score: Score) -> Location? {
        locations.first { $0.spotID == nil && $0.tickRange(in: score)?.contains(tick) == true }
    }

    package struct Segment: Equatable, Sendable {
        package let label: String
        package let values: Values
        package let inherited: Values
        package let withheld: Bool
        package let conflict: String?
        package let instruction: String

        fileprivate init(_ label: String, values: Values = .init(), inherited: Values = .init(),
                         withheld: Bool = false, conflict: String? = nil, onceAcross: String = "") {
            self.label = label
            self.values = withheld ? .init() : values
            self.inherited = inherited
            self.withheld = withheld
            self.conflict = withheld ? nil : conflict
            if withheld {
                instruction = "Leave this idea out here."
            } else {
                var directions = values
                if directions.recurrence == .once { directions.recurrence = nil }
                let once = values.recurrence == .once ? "Once across \(onceAcross)." : nil
                instruction = [once, directions.instruction, conflict].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            }
        }

        fileprivate var line: String {
            if withheld { return "\(label) · Withhold. \(instruction)" }
            var listed = values
            if listed.recurrence == .once { listed.recurrence = nil }
            if listed == Values(), !instruction.isEmpty { return "\(label) · \(instruction)" }
            return "\(label) · \(listed.summary)" + (instruction.isEmpty ? "" : ". " + instruction)
        }
    }

    package func resolvedSegments(for location: Location, in score: Score) -> [Segment] {
        var intent = self
        let selected = locations.firstIndex { target in
            if let id = location.spotID { return id == target.spotID }
            return target == location
        } ?? locations.count
        if selected == locations.count { intent.locations.append(location) }
        guard let rows = intent.resolve(in: score) else {
            return [Segment(location.label(in: score), conflict: Self.tooMany)]
        }
        return rows[selected]
    }

    package func instructions(for location: Location, in score: Score) -> [String] {
        let lines = resolvedSegments(for: location, in: score).map(\.line)
        return lines.isEmpty ? ["Choose a valid spot or score bar range."] : lines
    }

    fileprivate static let tooMany = "Too many overlapping sketch directions. Ask the composer to simplify them before placing this sketch."
    fileprivate var defaultScope: String { scope == .global ? "the whole score" : "all listed locations" }

    private struct Choices<T: Hashable> {
        var counts: [T: Int] = [:]

        mutating func add(_ value: T?) {
            if let value { counts[value, default: 0] += 1 }
        }

        func resolve(over fallback: T?, excluding own: T? = nil) -> T? {
            let omitted = own.flatMap { counts[$0] == 1 ? $0 : nil }
            switch counts.count - (omitted == nil ? 0 : 1) {
            case 0: return fallback
            case 1: return counts.keys.first { $0 != omitted }
            default: return nil
            }
        }
    }

    private struct Overlap {
        var prominence = Choices<Prominence>()
        var fidelity = Choices<Fidelity>()
        var recurrence = Choices<Recurrence>()
        var withheld = false
        var entrance = false
        var onceScope: String?

        mutating func add(_ location: Location, title: String, point: Bool) {
            withheld = withheld || location.withhold
            entrance = entrance || point
            prominence.add(location.values.prominence)
            fidelity.add(location.values.fidelity)
            recurrence.add(location.values.recurrence)
            if location.values.recurrence == .once {
                onceScope = onceScope == nil ? title : "each spot marked Once"
            }
        }

        var conflict: String? {
            var fields: [String] = []
            if prominence.counts.count > 1 { fields.append("prominence") }
            if fidelity.counts.count > 1 { fields.append("fidelity") }
            if recurrence.counts.count > 1 { fields.append("recurrence") }
            guard !fields.isEmpty else { return nil }
            return "Overlapping spots disagree on \(fields.joined(separator: ", ")). Ask the composer to clarify."
        }

        func values(over base: Values, excluding own: Values = .init()) -> Values {
            let repeatRule = recurrence.resolve(over: base.recurrence, excluding: own.recurrence)
            return Values(prominence: prominence.resolve(over: base.prominence, excluding: own.prominence),
                          fidelity: fidelity.resolve(over: base.fidelity, excluding: own.fidelity),
                          recurrence: entrance && repeatRule == .continuous ? nil : repeatRule)
        }
    }

    fileprivate func resolve(in score: Score) -> [[Segment]]? {
        var budget = 16_384
        guard locations.count <= budget else { return nil }
        var rows = [[Segment]](repeating: [], count: locations.count)
        var starts: [Int: [Int]] = [:]
        var ends: [Int: [Int]] = [:]
        var points = Set<Int>()
        var titles = [String](repeating: "", count: locations.count)
        let ids = Set(locations.compactMap(\.spotID))
        var spots: [String: Spot] = [:]
        if !ids.isEmpty {
            for spot in score.spots where ids.contains(spot.id) { spots[spot.id] = spot }
        }
        for (i, target) in locations.enumerated() {
            let span: Range<Int>
            if let id = target.spotID {
                guard let spot = spots[id], let range = spot.guidanceTicks(in: score) else { continue }
                span = range
                titles[i] = String(spot.displayTitle.prefix(120))
                if spot.end(in: score) == nil { points.insert(i) }
            } else {
                guard let range = target.tickRange(in: score) else { continue }
                span = range
                titles[i] = target.label(in: score)
                let owner = target.values.recurrence == .once ? titles[i].lowercased() : defaultScope
                rows[i] = [Segment(titles[i], values: target.values.inheriting(defaults), inherited: defaults,
                                   withheld: target.withhold, onceAcross: owner)]
                budget -= 1
            }
            starts[span.lowerBound, default: []].append(i)
            ends[span.upperBound, default: []].append(i)
        }
        guard !ids.isEmpty else { return rows }

        func position(_ tick: Int) -> String {
            let beat = Score.ppq * 4 / score.denominator
            let offset = tick % score.ticksPerBar
            return "\(tick / score.ticksPerBar + 1).\(offset / beat + 1)" + (offset % beat == 0 ? "" : "+\(offset % beat)")
        }

        let boundaries = Set(starts.keys).union(ends.keys).sorted()
        var active = Set<Int>()
        var bar: Int?
        for (start, end) in zip(boundaries, boundaries.dropFirst()) {
            for i in ends[start] ?? [] {
                if locations[i].spotID == nil { bar = nil } else { active.remove(i) }
            }
            for i in starts[start] ?? [] {
                if locations[i].spotID == nil { bar = i } else { active.insert(i) }
            }
            guard !active.isEmpty else { continue }
            budget -= active.count
            guard budget >= 0 else { return nil }
            let base = bar.map { locations[$0].values.inheriting(defaults) } ?? defaults
            var overlap = Overlap()
            if let bar { overlap.withheld = locations[bar].withhold }
            for i in active { overlap.add(locations[i], title: titles[i], point: points.contains(i)) }
            let values = overlap.values(over: base)
            let conflict = overlap.conflict
            let barScope = bar.flatMap { locations[$0].values.recurrence == .once ? titles[$0].lowercased() : nil }
            let scope = overlap.onceScope ?? barScope ?? defaultScope
            var timing = overlap.entrance ? "Entrance at \(position(start))" : "\(position(start))–\(position(end))"
            if start >= score.lengthTicks { timing += " · Outside the score" }
            for i in active {
                let inherited = overlap.values(over: base, excluding: locations[i].values)
                let owner = locations[i].values.recurrence == .once ? titles[i] : scope
                rows[i].append(Segment("\(titles[i]) · \(timing)", values: values, inherited: inherited,
                                       withheld: overlap.withheld, conflict: conflict, onceAcross: owner))
            }
        }
        return rows
    }
}

extension Score {
    package func sketchGuidance(for motif: Motif) -> [String] {
        guard let intent = motif.intent else { return [] }
        if intent.scope == .local && intent.locations.isEmpty {
            return ["Local only · No locations selected. Ask where to use this sketch before placing it."]
        }
        guard let rows = intent.resolve(in: self) else { return [SketchIntent.tooMany] }
        let scope = intent.scope == .global ? "Whole score" : "Local only · Use only at the listed locations"
        let first = SketchIntent.Segment(scope, values: intent.defaults, onceAcross: intent.defaultScope)
        return [first.line] + rows.flatMap { $0.map(\.line) }
    }
}
