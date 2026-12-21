import Foundation

package struct MotifPlacement: Sendable {
    fileprivate let motifID: String
    fileprivate let spacing: Int
    package let notes: [Note]
}

public struct MotifTransform: Codable, Equatable, Sendable {
    public var transpose: Int
    public var stretch: Double
    public var retrograde: Bool
    public var invertAround: Int?
    public var velocity: Int?

    public init(transpose: Int = 0, stretch: Double = 1, retrograde: Bool = false,
                invertAround: Int? = nil, velocity: Int? = nil) {
        self.transpose = transpose
        self.stretch = stretch
        self.retrograde = retrograde
        self.invertAround = invertAround
        self.velocity = velocity
    }

    private func validate() throws {
        guard (-127...127).contains(transpose), (0.01...100).contains(stretch),
              (0...127).contains(invertAround ?? 0), (1...127).contains(velocity ?? 1) else {
            throw ScoreError.invalid("Invalid motif transposition, stretch, inversion pivot or velocity.")
        }
    }

    public func transformed(_ motif: Motif) throws -> [Note] {
        try prepare(motif).notes
    }

    package func prepare(_ motif: Motif, noteIDs: [String]? = nil,
                         update: (Note) throws -> Note = { $0 }) throws -> MotifPlacement {
        try validate()
        guard !motif.notes.isEmpty else { throw ScoreError.invalid("The motif is empty.") }
        var remaining = noteIDs.map { Set($0) }
        if let noteIDs, noteIDs.isEmpty || remaining?.count != noteIDs.count {
            throw ScoreError.invalid("Select at least one sketch note and specify each note ID only once.")
        }
        var length = 0
        var tieTargets = Set<Track.Attack>()
        for note in motif.notes {
            guard (0...127).contains(note.pitch), (1...127).contains(note.velocity), note.start >= 0,
                  note.duration > 0, note.start <= Int(UInt32.max) - note.duration else {
                throw ScoreError.invalid("Invalid source note in \(motif.name).")
            }
            length = max(length, note.start + note.duration)
            if retrograde && note.tieToNext {
                tieTargets.insert(Track.Attack(pitch: note.pitch, tick: note.start + note.duration))
            }
        }
        if let span = motif.length {
            guard span >= length && span <= Int(UInt32.max) else {
                throw ScoreError.invalid("Invalid sketch length for \(motif.name).")
            }
            length = span
        }
        func scaled(_ tick: Int) -> Int { Int((Double(tick) * stretch).rounded()) }
        var relative: [Note] = []
        relative.reserveCapacity(noteIDs?.count ?? motif.notes.count)
        for source in motif.notes {
            if remaining != nil, remaining?.remove(source.id) == nil { continue }
            var note = source
            let start = retrograde ? length - source.start - source.duration : source.start
            note.start = scaled(start)
            note.duration = max(1, scaled(start + source.duration) - note.start)
            if retrograde {
                note.tieToNext = tieTargets.remove(Track.Attack(pitch: source.pitch, tick: source.start)) != nil
                note.slurStart = source.slurEnd
                note.slurEnd = source.slurStart
            }
            if let pivot = invertAround { note.pitch = 2 * pivot - source.pitch }
            note.pitch += transpose
            if let velocity { note.velocity = velocity }
            note = try update(note)
            guard (0...127).contains(note.pitch) else {
                throw ScoreError.invalid("Transformed pitch \(note.pitch) outside MIDI range in \(motif.name).")
            }
            guard note.id == source.id, (1...127).contains(note.velocity), note.start >= 0,
                  note.duration > 0, note.start <= Int.max - note.duration else {
                throw ScoreError.invalid("Invalid override for note \(source.id) in \(motif.name).")
            }
            relative.append(note)
        }
        if let missing = remaining?.min() {
            throw ScoreError.invalid("Unknown note \(missing) in sketch \(motif.id).")
        }
        if let index = Track.brokenTies(relative).first {
            throw ScoreError.invalid("Sketch note \(relative[index].id) needs a matching tied continuation. Include the next note or set tieToNext to false.")
        }
        return MotifPlacement(motifID: motif.id, spacing: max(1, scaled(length)), notes: relative)
    }
}

extension Score {
    @discardableResult
    public mutating func placeMotif(_ templateID: String, on trackID: String, at start: Int,
                                    transform: MotifTransform = .init(), count: Int = 1,
                                    interval: Int? = nil, spotID: String? = nil) throws -> [Note] {
        guard let motif = motifs.first(where: { $0.id == templateID }) else {
            throw ScoreError.invalid("Unknown motif \(templateID).")
        }
        return try placeMotif(transform.prepare(motif), on: trackID, at: start, count: count,
                              interval: interval, spotID: spotID)
    }

    @discardableResult
    package mutating func placeMotif(_ placement: MotifPlacement, on trackID: String, at start: Int,
                                     count: Int = 1, interval: Int? = nil, spotID: String? = nil,
                                     passageIDs: [String]? = nil) throws -> [Note] {
        guard let track = tracks.firstIndex(where: { $0.id == trackID }) else {
            throw ScoreError.invalid("Unknown track \(trackID).")
        }
        guard tracks[track].percussion == nil else {
            throw ScoreError.invalid("Piano sketches have no percussion assignments. Write named hits on \(tracks[track].name).")
        }
        guard let motif = motifs.first(where: { $0.id == placement.motifID }) else {
            throw ScoreError.invalid("Unknown motif \(placement.motifID).")
        }
        if let spotID, !spots.contains(where: { $0.id == spotID }) {
            throw ScoreError.invalid("Unknown spot \(spotID).")
        }
        let relative = placement.notes
        guard (1...1024).contains(count), relative.count <= 1_000_000 / count,
              (1...Int(Int32.max)).contains(interval ?? 1), start >= 0, start < lengthTicks else {
            throw ScoreError.invalid("Invalid placement start, interval, repeat count or too many generated notes.")
        }
        if let passageIDs {
            guard passageIDs.count == count else {
                throw ScoreError.invalid("Provide one passage ID per repetition (\(count) required).")
            }
            var used = Set(passages.map(\.id))
            for id in passageIDs {
                guard id.contains(where: { !$0.isWhitespace }) else { throw ScoreError.invalid("Passage ID is blank.") }
                guard used.insert(id).inserted else { throw ScoreError.invalid("Duplicate passage \(id).") }
            }
        }
        let spacing = interval ?? placement.spacing
        var notes: [Note] = []
        var links: [Passage] = []
        notes.reserveCapacity(relative.count * count)
        for index in 0..<count {
            let offset = start + index * spacing
            let first = notes.count
            for source in relative {
                guard offset < lengthTicks, source.start + source.duration <= lengthTicks - offset else {
                    throw ScoreError.invalid("Placement of \(motif.name) at tick \(offset) extends outside the score.")
                }
                var note = source
                note.id = UUID().uuidString
                note.start += offset
                notes.append(note)
            }
            links.append(Passage(id: passageIDs?[index] ?? UUID().uuidString, motifID: motif.id, spotID: spotID, trackID: trackID,
                                 noteIDs: notes[first...].map(\.id)))
        }
        tracks[track].notes.append(contentsOf: notes)
        passages.append(contentsOf: links)
        return notes
    }

    public mutating func defineMotif(_ motif: Motif) throws {
        var candidate = self
        if let index = motifs.firstIndex(where: { $0.id == motif.id }) {
            candidate.motifs[index] = motif
        } else {
            candidate.motifs.append(motif)
        }
        candidate.reconcileComposition()
        try candidate.validate()
        self = candidate
    }

    public mutating func removeMotif(_ id: String) throws {
        guard let index = motifs.firstIndex(where: { $0.id == id }) else {
            throw ScoreError.invalid("Unknown motif \(id).")
        }
        motifs.remove(at: index)
        reconcileComposition()
    }
}
