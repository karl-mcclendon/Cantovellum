import ScoreCore

enum Audition {
    static func note(_ note: Note, on track: Track, in score: Score) -> Score {
        var preview = track
        if let index = preview.notes.firstIndex(where: { $0.id == note.id }) {
            preview.notes[index] = note
        } else {
            preview.notes.append(note)
        }
        var held = preview.performanceNotes.first { $0.id == note.id } ?? note
        held.duration = min(held.duration, score.lengthTicks - note.start)
        held.slurStart = false
        held.slurEnd = false
        held.direction = nil
        held.tieToNext = false
        preview.notes = [held]
        preview.mute = false
        return Score(tempo: score.tempo, numerator: score.numerator, denominator: score.denominator,
                     key: score.key, mode: score.mode, bars: score.bars, tracks: [preview])
    }

    static func passage(_ track: Track, articulation: Articulation, pitch: Int, in score: Score, at tick: Int) -> Score {
        var preview = track
        let step = Score.ppq
        let second = pitch > 125 ? pitch - 2 : pitch + 2
        preview.notes = [
            Note(pitch: pitch, duration: step),
            Note(pitch: second, start: step, duration: step, articulation: articulation),
            Note(pitch: pitch, start: 2 * step, duration: step)
        ]
        preview.mute = false
        var values: [Int: Int] = [:]
        for point in track.controls.sorted(by: { $0.tick < $1.tick }) where point.tick <= tick {
            values[point.number] = point.value
        }
        preview.controls = values.map { Control(number: $0.key, value: $0.value) }
        return Score(tempo: score.tempo, bars: 1, tracks: [preview])
    }

    static func end(of score: Score) -> Int {
        guard let notes = score.tracks.first?.playbackPlan,
              let limit = notes.map({ $0.start + $0.duration }).max() else { return score.lengthTicks }
        return min(score.lengthTicks, limit)
    }
}
