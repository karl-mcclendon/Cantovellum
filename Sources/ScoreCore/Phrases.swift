import Foundation

extension Note {
    var usesWrittenNotation: Bool {
        spelling != nil || direction != nil || slurStart || slurEnd || tieToNext || marks.count > 1
    }
}

extension Track {
    struct Attack: Hashable {
        let pitch: Int
        let tick: Int
    }

    static func brokenTies(_ notes: [Note]) -> [Int] {
        guard notes.contains(where: \.tieToNext) else { return [] }
        let attacks = Set(notes.map { Attack(pitch: $0.pitch, tick: $0.start) })
        return notes.indices.filter { i in
            let note = notes[i]
            guard note.tieToNext else { return false }
            let (tick, overflow) = note.start.addingReportingOverflow(note.duration)
            return overflow || !attacks.contains(Attack(pitch: note.pitch, tick: tick))
        }
    }

    public mutating func clearBrokenTies() {
        for i in Self.brokenTies(notes) { notes[i].tieToNext = false }
    }

    public var performanceNotes: [Note] {
        let ordered = notes.sorted { $0.start < $1.start }
        let lastSlurEnd = ordered.last(where: \.slurEnd)?.start
        var result = [Note]()
        result.reserveCapacity(ordered.count)
        var ties = [Attack: Int]()
        var pizzicato = false
        var slurred = false
        var first = 0
        while first < ordered.count {
            let tick = ordered[first].start
            var end = first + 1
            while end < ordered.count && ordered[end].start == tick { end += 1 }
            let chord = ordered[first..<end]
            let begins = chord.contains(where: \.slurStart) && (lastSlurEnd ?? 0) > tick
            let closes = chord.contains(where: \.slurEnd)
            if let direction = chord.first(where: { $0.direction != nil })?.direction {
                pizzicato = direction == .pizzicato
            }
            for var note in chord {
                if slurred || begins { note.marks.append(.legato) }
                if pizzicato { note.marks.append(.pizzicato) }
                let attack = Attack(pitch: note.pitch, tick: tick)
                let index: Int
                if let tied = ties.removeValue(forKey: attack) {
                    index = tied
                    result[index].duration += note.duration
                } else {
                    index = result.count
                    result.append(note)
                    result[index].tieToNext = false
                }
                if note.tieToNext {
                    ties[Attack(pitch: note.pitch, tick: tick + note.duration)] = index
                }
            }
            slurred = begins || (slurred && !closes)
            first = end
        }
        return result
    }
}
