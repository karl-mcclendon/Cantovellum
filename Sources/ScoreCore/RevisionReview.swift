import Foundation

public struct RevisionReview: Equatable, Sendable {
    public let previous: Score
    public let current: Score
    public let summary: String
    public let changedRanges: [Range<Int>]
    public let performanceChanged: Bool
    public let changedSketchIDs: [String]
    public let changedSpotIDs: [String]
    public let briefChanged: Bool

    public var changedTicks: Range<Int>? {
        guard let first = changedRanges.first, let last = changedRanges.last else { return nil }
        return first.lowerBound..<last.upperBound
    }

    package static func changedSketchIDs(previous: Score, current: Score) -> [String] {
        var sketches = Self.changes(previous.motifs, current.motifs).compactMap { ($0.new ?? $0.old)?.id }
        if previous.spots != current.spots || previous.tempo != current.tempo ||
            previous.bars != current.bars || previous.numerator != current.numerator || previous.denominator != current.denominator {
            let changed = Set(sketches)
            for sketch in current.motifs where sketch.intent != nil && !changed.contains(sketch.id) {
                if previous.sketchGuidance(for: sketch) != current.sketchGuidance(for: sketch) { sketches.append(sketch.id) }
            }
        }
        return sketches
    }

    public init(previous: Score, current: Score) {
        self.previous = previous
        self.current = current
        briefChanged = previous.brief != current.brief
        changedSketchIDs = Self.changedSketchIDs(previous: previous, current: current)
        var adjusted = previous
        adjusted.tempo = current.tempo
        adjusted.synchronizeSpotTimes()
        changedSpotIDs = Self.changes(adjusted.spots, current.spots).compactMap { ($0.new ?? $0.old)?.id }

        var events: [(start: Int, end: Int)] = []
        var changes: [String] = []
        func include(_ note: Note) {
            guard note.start >= 0, note.duration > 0, note.start <= Int.max - note.duration else { return }
            events.append((note.start, note.start + note.duration))
        }

        let parts = Self.changes(previous.tracks, current.tracks)
        let auxChanged = Self.changes(previous.auxes, current.auxes).contains { pair in
            guard var old = pair.old, let new = pair.new else { return true }
            old.name = new.name
            return old != new
        }
        performanceChanged = previous.tempo != current.tempo || auxChanged || parts.contains { pair in
            guard var old = pair.old, let new = pair.new else { return true }
            old.name = new.name
            old.clef = new.clef
            old.notes = new.notes
            old.controls = new.controls
            return old != new
        }
        for part in parts {
            let name = part.new?.name ?? part.old?.name ?? "Part"
            let notes = Self.changes(part.old?.notes ?? [], part.new?.notes ?? [])
            for note in notes {
                if let original = note.old { include(original) }
                if let revised = note.new { include(revised) }
            }
            let before = part.old?.controls ?? []
            let after = part.new?.controls ?? []
            if before != after {
                let old = Dictionary(grouping: before, by: \.tick)
                let new = Dictionary(grouping: after, by: \.tick)
                for tick in Set(old.keys).union(new.keys) where old[tick] != new[tick] && tick >= 0 && tick < Int.max {
                    events.append((tick, tick))
                }
            }
            if parts.count == 1, let note = notes.first, notes.count == 1,
               let original = note.old, let revised = note.new, original.start != revised.start {
                let before = Self.timestamp(previous.seconds(at: original.start))
                let after = Self.timestamp(current.seconds(at: revised.start))
                changes.append("\(name) moved from \(before) to \(after)")
            } else if parts.count == 1, !notes.isEmpty {
                changes.append("\(name) · \(notes.count) \(notes.count == 1 ? "note" : "notes") changed")
            } else if parts.count == 1, before != after {
                changes.append("\(name) · Controller changes")
            } else if parts.count == 1 {
                changes.append("\(name) updated")
            }
        }
        changedRanges = Self.group(events, gap: current.ticksPerBar * 2)
        if parts.count > 1 { changes.append("\(parts.count) parts") }
        if auxChanged { changes.append("Aux mix") }
        if previous.tempo != current.tempo { changes.append("Tempo") }
        if briefChanged { changes.append("Brief") }
        if !changedSketchIDs.isEmpty {
            changes.append("\(changedSketchIDs.count) \(changedSketchIDs.count == 1 ? "sketch" : "sketches")")
        }
        if !changedSpotIDs.isEmpty {
            changes.append("\(changedSpotIDs.count) \(changedSpotIDs.count == 1 ? "spot" : "spots")")
        }
        if previous.passages != current.passages { changes.append("Passage links") }
        summary = changes.isEmpty ? "Score updated" : changes.joined(separator: " · ")
    }

    private static func group(_ events: [(start: Int, end: Int)], gap: Int) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var lastEnd = 0
        for event in events.sorted(by: { $0.start < $1.start }) {
            let upper = max(event.start + 1, event.end)
            if let previous = ranges.last, event.start - lastEnd < gap {
                ranges[ranges.count - 1] = previous.lowerBound..<max(previous.upperBound, upper)
            } else {
                ranges.append(event.start..<upper)
            }
            lastEnd = max(lastEnd, event.end)
        }
        return ranges
    }

    private static func changes<T: Identifiable & Equatable>(_ previous: [T], _ current: [T])
        -> [(old: T?, new: T?)] {
        var originals = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [(T?, T?)] = []
        for value in current {
            let original = originals.removeValue(forKey: value.id)
            if original != value { result.append((original, value)) }
        }
        for value in previous where originals[value.id] != nil { result.append((value, nil)) }
        return result
    }

    private static func timestamp(_ seconds: Double) -> String {
        guard let milliseconds = Int(exactly: (seconds * 1_000).rounded()) else { return "—" }
        let time = String(format: "%02ld:%02ld", milliseconds / 60_000, milliseconds / 1_000 % 60)
        return milliseconds % 1_000 == 0 ? time : time + String(format: ".%03ld", milliseconds % 1_000)
    }
}
