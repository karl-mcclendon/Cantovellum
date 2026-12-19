import Foundation

package struct AgentDraft: Codable, Sendable {
    package struct Mark: Codable, Sendable {
        package let start: Int
        package let end: Int
        package let pitch: Int
        package let removed: Bool

        init(_ note: Note, removed: Bool = false) {
            start = note.start
            end = note.start + note.duration
            pitch = note.pitch
            self.removed = removed
        }

        init(_ control: Control, removed: Bool) {
            start = control.tick
            end = control.tick + 1
            pitch = control.value
            self.removed = removed
        }
    }

    package struct Lane: Codable, Sendable {
        package let name: String
        package let controller: Bool
        package let marks: [Mark]
    }

    package let summary: String
    package let ticksPerBar: Int
    package private(set) var lanes: [Lane] = []
    package private(set) var start = 0
    package private(set) var end = 0
    package private(set) var added = 0
    package private(set) var updated = 0
    package private(set) var removed = 0
    package private(set) var laneCount = 0

    package init(from original: Score, to candidate: Score) {
        let review = RevisionReview(previous: original, current: candidate)
        summary = String(review.summary.prefix(220))
        ticksPerBar = candidate.ticksPerBar
        var prior = Dictionary(uniqueKeysWithValues: original.tracks.map { ($0.id, $0) })
        for track in candidate.tracks {
            let old = prior.removeValue(forKey: track.id)
            if old?.notes != track.notes {
                compare(track.name, old?.notes ?? [], track.notes)
            }
            if old?.controls != track.controls {
                let before = Dictionary(grouping: old?.controls ?? [], by: \.number)
                let after = Dictionary(grouping: track.controls, by: \.number)
                for number in Set(before.keys).union(after.keys).sorted() where before[number] != after[number] {
                    let previous = before[number, default: []]
                    let current = after[number, default: []]
                    let priorByTick = Dictionary(previous.map { ($0.tick, $0.value) }, uniquingKeysWith: { _, new in new })
                    let ticks = Set(current.map(\.tick))
                    var markers = current.filter { priorByTick[$0.tick] != $0.value }.map { Mark($0, removed: false) }
                    markers += previous.filter { !ticks.contains($0.tick) }.map { Mark($0, removed: true) }
                    include("\(track.name) · CC\(number)", markers.sorted { $0.start < $1.start }, controller: true)
                }
            }
        }
        for track in original.tracks where prior[track.id] != nil {
            compare(track.name, track.notes, [])
        }
        for id in review.changedSketchIDs {
            let old = original.motifs.first { $0.id == id }
            let new = candidate.motifs.first { $0.id == id }
            compare(new?.sketchTitle ?? old?.sketchTitle ?? "Sketch", old?.notes ?? [], new?.notes ?? [])
        }
    }

    private mutating func compare(_ name: String, _ before: [Note], _ after: [Note]) {
        var prior = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) })
        var marks: [Mark] = []
        for note in after {
            let old = prior.removeValue(forKey: note.id)
            guard note != old else { continue }
            if let old {
                updated += 1
                if old.start != note.start || old.duration != note.duration || old.pitch != note.pitch {
                    marks.append(Mark(old, removed: true))
                }
            } else {
                added += 1
            }
            marks.append(Mark(note))
        }
        removed += prior.count
        marks += prior.values.map { Mark($0, removed: true) }
        include(name, marks.sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) })
    }

    private mutating func include(_ name: String, _ marks: [Mark], controller: Bool = false) {
        guard let first = marks.first else { return }
        start = laneCount == 0 ? first.start : min(first.start, start)
        end = max(end, marks.lazy.map(\.end).max() ?? first.end)
        laneCount += 1
        guard lanes.count < 32 else { return }
        let sample = marks.count <= 128 ? marks : (0..<128).map { marks[$0 * (marks.count - 1) / 127] }
        lanes.append(Lane(name: String(name.prefix(80)), controller: controller, marks: sample))
    }

    package var isValid: Bool {
        guard (1...Int(UInt32.max)).contains(ticksPerBar), start >= 0, end >= start, end <= Int(UInt32.max),
              summary.count <= 220, lanes.count <= 32, laneCount >= lanes.count,
              [added, updated, removed, laneCount].allSatisfy({ (0...Int(UInt32.max)).contains($0) }) else { return false }
        return lanes.allSatisfy { lane in
            lane.name.count <= 80 && (1...128).contains(lane.marks.count) &&
            lane.marks.allSatisfy { $0.start >= start && $0.end > $0.start && $0.end <= end && (0...127).contains($0.pitch) }
        }
    }
}
