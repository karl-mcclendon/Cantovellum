import Foundation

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
        try validate()
        guard !motif.notes.isEmpty else { throw ScoreError.invalid("The motif is empty.") }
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
        return try motif.notes.map { source in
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
            guard (0...127).contains(note.pitch) else {
                throw ScoreError.invalid("Transformed pitch \(note.pitch) outside MIDI range in \(motif.name).")
            }
            if let velocity { note.velocity = velocity }
            return note
        }
    }
}

extension Score {
    @discardableResult
    public mutating func placeMotif(_ templateID: String, on trackID: String, at start: Int,
                                    transform: MotifTransform = .init(), count: Int = 1,
                                    interval: Int? = nil, spotID: String? = nil) throws -> [Note] {
        guard let track = tracks.firstIndex(where: { $0.id == trackID }) else {
            throw ScoreError.invalid("Unknown track \(trackID).")
        }
        guard let motif = motifs.first(where: { $0.id == templateID }) else {
            throw ScoreError.invalid("Unknown motif \(templateID).")
        }
        if let spotID, !spots.contains(where: { $0.id == spotID }) {
            throw ScoreError.invalid("Unknown spot \(spotID).")
        }
        guard (1...1024).contains(count), motif.notes.count <= 1_000_000 / count,
              (1...Int(Int32.max)).contains(interval ?? 1), start >= 0, start < lengthTicks else {
            throw ScoreError.invalid("Invalid placement start, interval, repeat count or too many generated notes.")
        }
        let relative = try transform.transformed(motif)
        let spacing = interval ?? max(1, Int((Double(motif.durationTicks) * transform.stretch).rounded()))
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
            links.append(Passage(motifID: templateID, spotID: spotID, trackID: trackID,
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
