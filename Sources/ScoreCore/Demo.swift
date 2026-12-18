extension Score {
    public static func demo() -> Score {
        typealias Measure = [(pitch: Int, eighths: Int)]
        let eighth = ppq / 2
        let bar = eighth * 6
        let dynamics = [0, 4, 7, -2, -5, -2, 4, 8, 13, 7, 3, -6]
        let expression = [102, 107, 110, 102, 94, 100, 109, 115, 119, 110, 105, 98]
        let theme: Measure = [(78, 2), (81, 1), (83, 1), (81, 2)]
        let answer: Measure = [(76, 1), (73, 1), (71, 1), (73, 1), (76, 2)]

        func part(_ id: String, _ name: String, _ program: Int, _ pan: Double, _ volume: Double,
                  _ velocity: Int, _ music: [Measure]) -> Track {
            var track = Track(id: id, name: name, program: program, clef: Instrument.lookup(program).clef,
                              volume: volume, pan: pan, reverb: 0.32)
            for (measure, events) in music.enumerated() {
                let start = measure * bar
                track.controls.append(Control(tick: start, number: 11, value: expression[measure]))
                var beat = 0
                for (pitch, length) in events {
                    defer { beat += length }
                    guard pitch > 0 else { continue }
                    let stress = beat == 0 ? 4 : (beat == 3 ? 2 : -3)
                    let articulation: Articulation = program == 46 ? .normal : (length >= 3 ? .tenuto : .legato)
                    track.notes.append(Note(id: "\(id)-\(measure + 1)-\(beat)", pitch: pitch,
                                            start: start + beat * eighth, duration: length * eighth,
                                            velocity: velocity + dynamics[measure] + stress,
                                            articulation: articulation))
                }
            }
            for (beat, level) in [(3, 84), (4, 69), (5, 50)] {
                track.controls.append(Control(tick: 11 * bar + beat * eighth, number: 11, value: level))
            }
            return track
        }

        let flute = part("flute", "Flute", 73, -0.14, 0.84, 86, [
            theme, answer,
            [(74, 2), (78, 1), (81, 1), (78, 2)],
            [(76, 1), (74, 1), (71, 1), (73, 2)],
            [(0, 3), (74, 1), (76, 1), (79, 1)],
            [(78, 3), (76, 1), (74, 2)],
            [(76, 2), (78, 1), (79, 3)],
            [(74, 1), (76, 1), (78, 1), (76, 2), (73, 1)],
            [(78, 2), (83, 1), (85, 1), (83, 2)],
            [(81, 1), (79, 2), (78, 1), (76, 1), (74, 1)],
            [(76, 1), (78, 1), (81, 1), (79, 1), (76, 1), (73, 1)],
            [(74, 5)]
        ])

        let oboe = part("oboe", "Oboe", 68, 0.18, 0.63, 76, [
            [(69, 3), (66, 3)], [(64, 3), (69, 3)],
            [(71, 3), (66, 3)], [(67, 3), (69, 2)],
            [(71, 2), (74, 1), (76, 1), (74, 2)],
            [(69, 1), (66, 1), (64, 1), (66, 1), (69, 2)],
            [(67, 2), (71, 1), (74, 1), (71, 2)],
            [(69, 2), (71, 1), (69, 1), (67, 1), (64, 1)],
            [(74, 2), (78, 1), (76, 1), (74, 2)],
            [(71, 3), (74, 1), (71, 2)],
            [(69, 3), (73, 1), (76, 2)], [(69, 5)]
        ])

        let horn = part("horn", "Horn", 60, -0.32, 0.56, 68, [
            [(62, 6)], [(64, 6)], [(62, 6)], [(62, 3), (64, 2)],
            [(62, 6)], [(57, 6)], [(59, 6)], [(64, 6)],
            [(66, 6)], [(62, 6)], [(64, 3), (61, 3)], [(62, 6)]
        ])

        let harpNotes = [
            [62, 69, 74, 78, 74, 69], [61, 64, 69, 76, 73, 69],
            [59, 66, 71, 74, 71, 66], [55, 62, 71, 57, 64, 73],
            [55, 62, 67, 71, 74, 79], [54, 62, 66, 69, 74, 69],
            [52, 59, 64, 67, 71, 74], [57, 64, 69, 73, 76, 81],
            [59, 66, 71, 78, 74, 71], [55, 62, 67, 74, 71, 67],
            [57, 64, 69, 76, 73, 69], [62, 69, 74, 78]
        ]
        let harp = part("harp", "Harp", 46, -0.5, 0.71, 76, harpNotes.map { $0.map { ($0, 1) } })

        let violin = part("violin", "Violin", 40, -0.22, 0.58, 73, [
            [(74, 3), (71, 1), (69, 2)], [(73, 3), (71, 1), (69, 2)],
            [(71, 2), (69, 1), (71, 1), (74, 2)], [(67, 2), (71, 1), (76, 3)],
            [(67, 3), (71, 3)], [(74, 2), (73, 1), (71, 1), (69, 2)],
            [(76, 3), (74, 3)], [(74, 3), (73, 3)],
            [(71, 3), (74, 3)], [(74, 2), (76, 1), (74, 1), (71, 2)],
            [(73, 3), (71, 1), (69, 2)], [(66, 6)]
        ])

        let cello = part("cello", "Cello", 42, 0.32, 0.73, 77, [
            [(50, 3), (45, 3)], [(49, 3), (52, 3)], [(47, 3), (54, 3)], [(43, 3), (45, 3)],
            [(43, 3), (50, 3)], [(42, 3), (45, 3)], [(52, 3), (47, 3)], [(45, 3), (52, 3)],
            [(47, 3), (54, 3)], [(43, 3), (50, 3)], [(45, 3), (52, 3)], [(50, 6)]
        ])

        func phrase(_ track: Track, _ measure: Int) -> [Note] {
            track.notes.filter { $0.start / bar == measure }.map { note in
                Note(id: "source-\(note.id)", pitch: note.pitch, start: note.start - measure * bar,
                     duration: note.duration, velocity: note.velocity, articulation: note.articulation)
            }
        }
        func passage(_ track: Track, _ measure: Int, _ motif: String, at spot: String? = nil) -> Passage {
            let notes = track.notes.filter { $0.start / bar == measure }
            return Passage(id: "\(track.id)-bar-\(measure + 1)", motifID: motif, spotID: spot,
                           trackID: track.id, noteIDs: notes.map(\.id))
        }
        let bass = phrase(cello, 8)
        let sketches = [
            Motif(id: "flight", name: "Flight", notes: phrase(flute, 0),
                  text: "Two quick wingbeats between longer notes. Let the last A float."),
            Motif(id: "turn", name: "Turn", notes: phrase(flute, 1),
                  text: "Answer Flight with a dip and a return. Keep all four short notes connected."),
            Motif(id: "crest", name: "Crest", notes: phrase(flute, 8) + bass,
                  text: "Widen the first leap in Flight. Rise from B to F♯ in the left hand.",
                  bassNoteIDs: bass.map(\.id))
        ]
        let spots = [
            Spot(id: "wingbeats", name: "First wingbeats", text: "Let the flute lead over the harp.",
                 tick: 0, motifID: "flight"),
            Spot(id: "lift", name: "Lift off", text: "Pass both phrases to the oboe. Leave room above it for the flute.",
                 tick: 4 * bar, endTick: 6 * bar, motifID: "flight"),
            Spot(id: "treeline", name: "Clear the trees", text: "Let the flute and cello climb together here.",
                 tick: 8 * bar, motifID: "crest")
        ]
        return Score(title: "Kestrel at Dawn", tempo: 88, numerator: 6, denominator: 8, key: 2, bars: 12,
                     tracks: [flute, oboe, horn, harp, violin, cello],
                     markers: [Marker(name: "First light"), Marker(tick: 4 * bar, name: "The ascent"),
                               Marker(tick: 8 * bar, name: "Open sky")],
                     motifs: sketches,
                     brief: "Follow the kestrel from its perch into open air. Keep the harp moving beneath the woodwinds. Save the highest note for the moment the bird clears the trees.",
                     spots: spots, passages: [
                        passage(flute, 0, "flight", at: "wingbeats"), passage(flute, 1, "turn"),
                        passage(oboe, 4, "flight", at: "lift"), passage(oboe, 5, "turn", at: "lift"),
                        passage(flute, 8, "crest", at: "treeline"), passage(cello, 8, "crest", at: "treeline")
                     ])
    }
}
