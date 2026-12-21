import ScoreCore

extension AuditionRange {
    package var passagePitches: Set<Int> {
        if playable.isEmpty && source == .suggested { return Set((0...127).filter(canPlay)) }
        return playable
    }

    fileprivate func nearestPitch(to target: Int) -> Int? {
        let pitch = min(127, max(0, target))
        return passagePitches.min { (abs($0 - pitch), $0) < (abs($1 - pitch), $1) }
    }
}

enum Audition {
    static func note(_ note: Note, on track: Track, in score: Score) -> Score {
        var preview = track
        if let index = preview.notes.firstIndex(where: { $0.id == note.id }) {
            preview.notes[index] = note
        } else {
            preview.notes.append(note)
        }
        var held = preview.performanceNote(for: note)
        held.duration = min(held.duration - (note.start - held.start), score.lengthTicks - note.start)
        held.start = note.start
        held.slurStart = false
        held.slurEnd = false
        held.direction = nil
        held.tieToNext = false
        preview.notes = [held]
        preview.mute = false
        return Score(tempo: score.tempo, numerator: score.numerator, denominator: score.denominator,
                     key: score.key, mode: score.mode, bars: score.bars, tracks: [preview], auxes: score.auxes)
    }

    static func passage(_ track: Track, articulation: Articulation, pitch: Int, in score: Score,
                        at tick: Int, playbackTechnique: String? = nil) -> Score {
        var preview = track
        let step = Score.ppq
        if let hits = track.percussion, let first = track.percussionHit(pitch) ?? hits.first {
            preview.notes = [first, hits.first(where: { $0.id != first.id }) ?? first, first].enumerated().map { index, hit in
                Note(pitch: hit.pitch, start: index * step, duration: step, articulation: index == 1 ? articulation : .normal)
            }
            preview.mute = false
            preview.controls = controls(on: track, at: tick)
            return Score(tempo: score.tempo, bars: 1, tracks: [preview], auxes: score.auxes)
        }
        let sound = track.currentSound
        let technique = playbackTechnique.flatMap { sound.playableTechnique(id: $0) }
        let middle = technique.map { sound.auditionRange(for: $0) } ?? sound.auditionRange(for: articulation)
        guard let first = sound.auditionRange(for: .normal).nearestPitch(to: pitch),
              let second = middle.nearestPitch(to: first > 125 ? first - 2 : first + 2) else {
            return Score(tempo: score.tempo, bars: 1, tracks: [])
        }
        preview.notes = [
            Note(pitch: first, duration: step),
            Note(pitch: second, start: step, duration: step, articulation: articulation, playbackTechnique: playbackTechnique),
            Note(pitch: first, start: 2 * step, duration: step)
        ]
        preview.mute = false
        preview.controls = controls(on: track, at: tick)
        return Score(tempo: score.tempo, bars: 1, tracks: [preview], auxes: score.auxes)
    }

    static func controls(on track: Track, at tick: Int) -> [Control] {
        var values: [Int: Int] = [:]
        for point in track.controls.sorted(by: { $0.tick < $1.tick }) where point.tick <= tick {
            values[point.number] = point.value
        }
        return values.map { Control(number: $0.key, value: $0.value) }
    }

    static func end(of score: Score) -> Int {
        guard let notes = score.tracks.first?.playbackPlan,
              let limit = notes.map({ $0.start + $0.duration }).max() else { return score.lengthTicks }
        return min(score.lengthTicks, limit)
    }
}
