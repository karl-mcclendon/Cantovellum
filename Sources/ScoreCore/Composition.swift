import Foundation

public struct Spot: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var text: String
    public var tick: Int
    public var endTick: Int?
    public var seconds: Double?
    public var endSeconds: Double?
    public var motifID: String?

    public init(id: String = UUID().uuidString, name: String, text: String = "", tick: Int,
                endTick: Int? = nil, seconds: Double? = nil, endSeconds: Double? = nil,
                motifID: String? = nil) {
        self.id = id
        self.name = name
        self.text = text
        self.tick = tick
        self.endTick = endTick
        self.seconds = seconds
        self.endSeconds = endSeconds
        self.motifID = motifID
    }

    public func start(in score: Score) -> Int {
        seconds.map { score.tick(at: $0) } ?? tick
    }

    public func end(in score: Score) -> Int? {
        seconds == nil ? endTick : endSeconds.map { score.tick(at: $0) }
    }

    package func previewRange(in score: Score) -> Range<Int>? {
        guard (seconds ?? score.seconds(at: tick)) <= score.seconds(at: score.lengthTicks) else { return nil }
        let start = self.start(in: score)
        let end = min(score.lengthTicks, self.end(in: score) ?? start)
        return max(0, start - score.ticksPerBar)..<min(score.lengthTicks, end + score.ticksPerBar)
    }
}

public struct Passage: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var motifID: String?
    public var spotID: String?
    public var trackID: String
    public var noteIDs: [String]

    public init(id: String = UUID().uuidString, motifID: String? = nil, spotID: String? = nil,
                trackID: String, noteIDs: [String]) {
        self.id = id
        self.motifID = motifID
        self.spotID = spotID
        self.trackID = trackID
        self.noteIDs = noteIDs
    }
}

extension Track {
    package func duplicate(id: String = UUID().uuidString, name: String? = nil) -> Track {
        var copy = self
        copy.id = id
        copy.name = name ?? self.name + " copy"
        for index in copy.notes.indices { copy.notes[index].id = UUID().uuidString }
        return copy
    }
}

extension Motif {
    package var sketchTitle: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled sketch" : name
    }

    package func duplicate(id: String = UUID().uuidString, name: String? = nil) -> Motif {
        var copy = self
        copy.id = id
        copy.name = name ?? sketchTitle + " copy"
        let bass = Set(bassNoteIDs)
        copy.bassNoteIDs = []
        for index in copy.notes.indices {
            let lower = bass.contains(copy.notes[index].id)
            copy.notes[index].id = UUID().uuidString
            if lower { copy.bassNoteIDs.append(copy.notes[index].id) }
        }
        return copy
    }
}

extension Score {
    package func capture(_ selection: [Note], on track: Track, id: String = UUID().uuidString,
                         name: String? = nil, text: String = "") -> (sketch: Motif, passage: Passage)? {
        guard let start = selection.map(\.start).min() else { return nil }
        var piano = Track(notes: selection.map { original in
            var copy = original
            copy.id = UUID().uuidString
            copy.start -= start
            copy.playbackTechnique = nil
            return copy
        })
        piano.clearBrokenTies()
        let bass = piano.notes.filter { $0.pitch < 60 }.map(\.id)
        let sketch = Motif(id: id, name: name ?? "\(track.name) · Bar \(start / ticksPerBar + 1)",
                           notes: piano.notes, text: text, bassNoteIDs: bass)
        return (sketch, Passage(motifID: id, trackID: track.id, noteIDs: selection.map(\.id)))
    }

    package func audition(_ source: Motif, at spot: Spot) throws -> (score: Score, range: Range<Int>) {
        guard !source.notes.isEmpty else { throw ScoreError.invalid("Add piano notes to try this sketch.") }
        let start = spot.start(in: self)
        guard start >= 0, start < lengthTicks, source.lastNoteEnd <= lengthTicks - start else {
            throw ScoreError.invalid("Extend the score or choose an earlier spot to fit this sketch.")
        }
        var preview = self
        let piano = Track(name: source.sketchTitle, solo: tracks.contains(where: \.solo))
        preview.tracks.append(piano)
        try preview.placeMotif(source.id, on: piano.id, at: start)
        try preview.validate()
        let margin = min(ticksPerBar, 2 * Self.ppq)
        return (preview, max(0, start - margin)..<min(lengthTicks, start + source.lastNoteEnd + margin))
    }

    public func seconds(at tick: Int) -> Double {
        guard tick >= 0, tempo > 0, tempo.isFinite else { return 0 }
        return Double(tick) * 60 / (tempo * Double(Self.ppq))
    }

    public func tick(at seconds: Double) -> Int {
        guard seconds >= 0, seconds.isFinite, tempo > 0, tempo.isFinite else { return 0 }
        let ticks = (seconds * tempo * Double(Self.ppq) / 60).rounded()
        return Int(exactly: ticks) ?? Int.max
    }

    mutating func synchronizeSpotTimes() {
        for i in spots.indices where spots[i].seconds != nil {
            let start = spots[i].start(in: self)
            let end = spots[i].end(in: self)
            if spots[i].tick != start { spots[i].tick = start }
            if spots[i].endTick != end { spots[i].endTick = end }
        }
    }

    var passageNotesByTrack: [String: Set<String>] {
        let linked = Set(passages.map(\.trackID))
        var ids = [String: Set<String>]()
        for track in tracks where linked.contains(track.id) {
            ids[track.id] = Set(track.notes.map(\.id))
        }
        return ids
    }

    public mutating func removeSpot(_ id: String) {
        guard let index = spots.firstIndex(where: { $0.id == id }) else { return }
        spots.remove(at: index)
        for i in motifs.indices {
            motifs[i].intent?.locations.removeAll { $0.spotID == id }
        }
        passages.removeAll { $0.spotID == id && $0.motifID == nil }
        for i in passages.indices where passages[i].spotID == id { passages[i].spotID = nil }
    }

    public mutating func reconcileComposition() {
        synchronizeSpotTimes()
        let motifIDs = Set(motifs.map(\.id))
        for i in spots.indices {
            if let id = spots[i].motifID, !motifIDs.contains(id) { spots[i].motifID = nil }
        }
        guard !passages.isEmpty else { return }
        let spotIDs = Set(spots.map(\.id))
        let notes = passageNotesByTrack
        passages = passages.compactMap { source in
            guard let remaining = notes[source.trackID] else { return nil }
            var passage = source
            if let id = source.motifID, !motifIDs.contains(id) { passage.motifID = nil }
            if let id = source.spotID, !spotIDs.contains(id) { passage.spotID = nil }
            guard passage.motifID != nil || passage.spotID != nil else { return nil }
            passage.noteIDs.removeAll { !remaining.contains($0) }
            return passage.noteIDs.isEmpty ? nil : passage
        }
    }
}
