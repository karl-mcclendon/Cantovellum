import Foundation

public enum ScoreError: Error, LocalizedError, Equatable, Sendable {
    case invalid(String)
    case conflict(expected: Int?, actual: Int?)

    public var errorDescription: String? {
        switch self {
        case let .invalid(message):
            return message
        case let .conflict(expected, actual):
            let wanted = expected.map { "revision \($0)" } ?? "a new file"
            let found = actual.map { "revision \($0)" } ?? "no file"
            return "Save conflict. Expected \(wanted), found \(found). Reload the project or save a copy."
        }
    }
}

private func require(_ valid: Bool, _ message: @autoclosure () -> String) throws {
    if !valid { throw ScoreError.invalid(message()) }
}

private func checkID(_ id: String, kind: String, seen: inout Set<String>) throws {
    try require(id.contains { !$0.isWhitespace }, "\(kind) ID is blank.")
    try require(seen.insert(id).inserted, "Duplicate \(kind) ID \(id).")
}

extension Score {
    static func checkSchema(_ version: Int) throws {
        try require((1...5).contains(version), "Unsupported project schema \(version). Expected version 1 through 5.")
    }

    public func validate() throws {
        try Self.checkSchema(schemaVersion)
        try require(id.contains { !$0.isWhitespace }, "Score ID is blank.")
        try require(revision >= 0, "Project revision must be nonnegative.")
        try require((20...400).contains(tempo), "Tempo must be between 20 and 400 BPM.")
        try require((1...32).contains(numerator), "Time signature numerator must be between 1 and 32.")
        try require([1, 2, 4, 8, 16, 32, 64].contains(denominator),
                    "Time signature denominator must be a power of two between 1 and 64.")
        try require((-7...7).contains(key), "Key signature must be between −7 and 7 fifths.")
        try require((1...10_000).contains(bars), "Project length must be between 1 and 10000 bars.")
        let end = lengthTicks
        try require(loopStart >= 0 && loopStart < loopEnd && loopEnd <= end,
                    "Loop must have a positive length and fit within ticks 0 through \(end).")
        for marker in markers {
            try require((0...end).contains(marker.tick), "Marker \(marker.name) lies outside the project.")
        }

        func checkNotes(_ notes: [Note], from part: String, limit: Int, ids: inout Set<String>) throws {
            var directions = [Int: PlayingDirection]()
            for note in notes {
                try checkID(note.id, kind: "note", seen: &ids)
                try require((0...127).contains(note.pitch), "\(part) note \(note.id) needs a MIDI pitch from 0 to 127.")
                try require((1...127).contains(note.velocity), "\(part) note \(note.id) needs a velocity from 1 to 127.")
                if let technique = note.playbackTechnique {
                    try require(PatchTechnique.validLabel(technique, limit: 128),
                                "\(part) note \(note.id) has an invalid playback technique ID.")
                }
                if let name = note.playbackTechniqueName {
                    try require(note.playbackTechnique != nil && PatchTechnique.validLabel(name),
                                "\(part) note \(note.id) has an invalid playback technique name.")
                }
                try require(note.start >= 0 && note.start < limit && note.duration > 0 && note.duration <= limit - note.start,
                            "\(part) note \(note.id) needs a positive duration within ticks 0 through \(limit).")
                if let spelling = note.spelling {
                    try require(Pitch.writtenStep(spelling, pitch: note.pitch) != nil,
                                "\(part) note \(note.id) has a spelling that does not match its pitch.")
                }
                if let direction = note.direction,
                   let previous = directions.updateValue(direction, forKey: note.start), previous != direction {
                    throw ScoreError.invalid("\(part) has both pizzicato and arco at tick \(note.start). Choose one direction for the chord or clear the direction on note \(note.id).")
                }
                let marks = note.marks
                try require(marks.count <= Articulation.allCases.count && Set(marks).count == marks.count &&
                            !marks.contains(.normal) && (marks.isEmpty || note.articulation != .normal),
                            "\(part) note \(note.id) has invalid or duplicate articulations.")
            }
            if let index = Track.brokenTies(notes).first {
                throw ScoreError.invalid("\(part) note \(notes[index].id) must tie to an adjacent note of the same pitch.")
            }
        }

        var templateIDs = Set<String>()
        for motif in motifs {
            try checkID(motif.id, kind: "motif", seen: &templateIDs)
            var ids = Set<String>()
            let limit = motif.length ?? 10_000 * ticksPerBar
            try require((1...10_000 * ticksPerBar).contains(limit), "Invalid sketch length for \(motif.name).")
            try checkNotes(motif.notes, from: motif.name, limit: limit, ids: &ids)
            let bass = Set(motif.bassNoteIDs)
            try require(bass.count == motif.bassNoteIDs.count && ids.isSuperset(of: bass),
                        "Bass staff in \(motif.name) refers to a missing or repeated note.")
            if !bass.isEmpty && motif.notes.contains(where: \.tieToNext) {
                let lower = motif.notes.filter { bass.contains($0.id) }
                let upper = motif.notes.filter { !bass.contains($0.id) }
                try require(Track.brokenTies(lower).isEmpty && Track.brokenTies(upper).isEmpty,
                            "A tie in \(motif.name) must continue on the same piano staff.")
            }
        }
        try require(auxes.count <= AuxChannel.limit, "A score supports up to \(AuxChannel.limit) aux channels.")
        var auxIDs = Set<String>()
        for aux in auxes {
            try checkID(aux.id, kind: "aux channel", seen: &auxIDs)
            try require(PatchTechnique.validLabel(aux.id, limit: 128), "Invalid aux channel ID.")
            try require(PatchTechnique.validLabel(aux.name, limit: 512) && aux.name.count <= 128,
                        "An aux channel needs a name of up to 128 characters.")
            try require((0...2).contains(aux.volume), "\(aux.name) volume must be between 0 and 2.")
            try require((0...250).contains(aux.preDelay), "\(aux.name) pre-delay must be between 0 and 250 ms.")
            try require((0.25...2).contains(aux.decay), "\(aux.name) decay must be between 0.25 and 2.")
            try require((20...2000).contains(aux.lowCut) && (2000...20000).contains(aux.highCut),
                        "\(aux.name) needs a low cut of 20–2000 Hz and a high cut of 2000–20000 Hz.")
            try require((aux.space == .custom) == (aux.customImpulse != nil),
                        "\(aux.name) must have an embedded impulse only when using a custom space.")
            try aux.customImpulse?.validate()
            for effect in aux.effects {
                try require(["aufx", "aumf"].contains(effect.type), "\(aux.name) needs an Audio Unit effect.")
                try effect.validate()
            }
        }
        var trackIDs = Set<String>()
        let effectIDs = Set(auxes.map(\.effectTrackID))
        var noteIDs = Set<String>()
        for track in tracks {
            try checkID(track.id, kind: "track", seen: &trackIDs)
            try require(!effectIDs.contains(track.id), "Track \(track.id) conflicts with an aux effect ID.")
            try require((0...127).contains(track.program), "\(track.name) needs a GM program from 0 to 127.")
            try require((0...1).contains(track.volume), "\(track.name) volume must be between 0 and 1.")
            try require((-1...1).contains(track.pan), "\(track.name) pan must be between −1 and 1.")
            try require((0...1).contains(track.reverb), "\(track.name) reverb must be between 0 and 1.")
            for (id, level) in track.additionalSends ?? [:] {
                try require(id != AuxChannel.hall.id, "Use reverb for the Hall send on \(track.name).")
                try require(auxIDs.contains(id) || id == AuxChannel.stage.id, "Unknown aux channel \(id) on \(track.name).")
                try require((0...1).contains(level), "\(track.name) send to \(id) must be between 0 and 1.")
            }
            try checkNotes(track.notes, from: track.name, limit: end, ids: &noteIDs)
            for point in track.controls {
                try require((0..<end).contains(point.tick), "\(track.name) controller event lies outside the project.")
                try require((0...127).contains(point.number) && (0...127).contains(point.value),
                            "\(track.name) controller number and value must be between 0 and 127.")
            }
            if let instrument = track.instrument { try instrument.validate() }
            if let sound = track.sound {
                try require(track.pin?.instrument == nil && sound.program == track.program,
                            "\(track.name) has an incompatible or nested sound.")
                try sound.validate()
            }
            try track.validatePercussion()
            for effect in track.effects { try effect.validate() }
        }
        try validateComposition(motifIDs: templateIDs)
    }

    private func validateComposition(motifIDs: Set<String>) throws {
        var spotIDs = Set<String>()
        for spot in spots {
            try checkID(spot.id, kind: "spot", seen: &spotIDs)
            if let id = spot.motifID {
                try require(motifIDs.contains(id), "Spot \(spot.id) refers to unknown sketch \(id).")
            }
            if let seconds = spot.seconds {
                try require(seconds.isFinite && seconds >= 0 && tick(at: seconds) < Int.max,
                            "Spot \(spot.id) needs a nonnegative time in seconds.")
                if let end = spot.endSeconds {
                    try require(end.isFinite && end > seconds && tick(at: end) < Int.max,
                                "Spot \(spot.id) must end after it starts.")
                } else {
                    try require(spot.endTick == nil, "Use endSeconds for a fixed-time spot.")
                }
            } else {
                try require(spot.endSeconds == nil, "Use endTick for a musical spot.")
                try require((0...lengthTicks).contains(spot.tick), "Spot \(spot.id) lies outside the project.")
                if let end = spot.endTick {
                    try require(end > spot.tick && end <= lengthTicks,
                                "Spot \(spot.id) must end after it starts and within the project.")
                }
            }
        }
        if motifs.contains(where: { $0.intent != nil }) {
            let spans = sketchSpotSpans
            for motif in motifs { try motif.intent?.validate(bars: bars, spotSpans: spans) }
        }
        guard !passages.isEmpty else { return }
        let noteIDs = passageNotesByTrack
        var passageIDs = Set<String>()
        for passage in passages {
            try checkID(passage.id, kind: "passage", seen: &passageIDs)
            try require(passage.motifID != nil || passage.spotID != nil,
                        "Passage \(passage.id) needs a sketch or spot.")
            if let id = passage.motifID {
                try require(motifIDs.contains(id), "Passage \(passage.id) refers to unknown sketch \(id).")
            }
            if let id = passage.spotID {
                try require(spotIDs.contains(id), "Passage \(passage.id) refers to unknown spot \(id).")
            }
            guard let notes = noteIDs[passage.trackID] else {
                throw ScoreError.invalid("Passage \(passage.id) refers to unknown track \(passage.trackID).")
            }
            try require(!passage.noteIDs.isEmpty, "Passage \(passage.id) needs at least one note.")
            var ids = Set<String>()
            for id in passage.noteIDs {
                try require(notes.contains(id), "Note \(id) is missing from track \(passage.trackID).")
                try checkID(id, kind: "passage note", seen: &ids)
            }
        }
    }
}

extension Plugin {
    private static func validCode(_ code: String) -> Bool {
        code.utf8.count == 4 && code.utf8.allSatisfy { (32...126).contains($0) }
    }

    func validate() throws {
        try require(Self.validCode(type) && Self.validCode(subtype) && Self.validCode(manufacturer),
                    "Audio Unit \(name) needs four printable ASCII characters per component code.")
    }
}
