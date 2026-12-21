import Foundation
import ScoreCore

extension XMLElement {
    func children(_ name: String) -> [XMLElement] { elements(forName: name) }
    func child(_ name: String) -> XMLElement? { children(name).first }
    func attribute(_ name: String) -> String? { attribute(forName: name)?.stringValue }
    func text(_ name: String) -> String? { child(name)?.stringValue }
    func int(_ name: String) -> Int? { text(name).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } }
    func decimal(_ name: String) -> Double? { text(name).flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) } }
    var elements: [XMLElement] { children?.compactMap { $0 as? XMLElement } ?? [] }
}

extension MusicXML {
    static func read(_ data: Data, title: String) throws -> Score {
        let document = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        guard let root = document.rootElement(), ["score-partwise", "score-timewise"].contains(root.name) else {
            throw ScoreError.invalid("Expected an uncompressed MusicXML score.")
        }
        let name = root.child("work")?.text("work-title") ?? root.text("movement-title") ?? title
        var song = Song(score: Score(title: name, tempo: 120))
        let definitions = root.child("part-list")?.children("score-part") ?? []
        if root.name == "score-partwise" {
            for part in root.children("part") {
                let definition = definitions.first { $0.attribute("id") == part.attribute("id") }
                try song.readPart(part.children("measure"), definition: definition)
            }
        } else {
            let measures = root.children("measure")
            for definition in definitions {
                let parts = measures.compactMap { measure in
                    measure.children("part").first { $0.attribute("id") == definition.attribute("id") }
                }
                try song.readPart(parts, definition: definition)
            }
        }
        guard !song.score.tracks.isEmpty else { throw ScoreError.invalid("MusicXML contains no parts.") }
        try song.score.finishImport(end: song.end)
        return song.score
    }

    private struct Song {
        var score: Score
        var end = 0
        var firstTempo = Int.max
        var firstMeter = Int.max
        var firstKey = Int.max

        mutating func readPart(_ measures: [XMLElement], definition: XMLElement?) throws {
            guard !measures.isEmpty else { throw ScoreError.invalid("MusicXML part contains no measures.") }
            let midi = definition?.child("midi-instrument")
            let written = definition?.child("score-instrument")?.text("instrument-name") ?? definition?.text("part-name")
            let program = midi?.int("midi-program") ?? ((written.flatMap(Instrument.find)?.program ?? 0) + 1)
            guard (1...128).contains(program) else { throw ScoreError.invalid("Invalid MIDI program in MusicXML.") }
            let drums = midi?.int("midi-channel") == 10 || midi?.int("midi-unpitched") != nil
            let instrument = Instrument.lookup(drums ? DrumKit.program : program - 1)
            var track = Track(name: definition?.text("part-name") ?? (drums ? "Drum Kit" : instrument.name),
                              program: instrument.program, clef: drums ? .bass : instrument.clef,
                              volume: (midi?.decimal("volume") ?? 80) / 100,
                              pan: max(-1, min(1, (midi?.decimal("pan") ?? 0) / 90)))
            if drums { try track.applySound(.drumKit) }
            var part = Part(track: track, bar: score.ticksPerBar)
            if drums {
                for item in definition?.children("midi-instrument") ?? [] {
                    guard let id = item.attribute("id"), let key = item.int("midi-unpitched"), (1...128).contains(key) else { continue }
                    part.drumKeys[id] = key - 1
                    if let hit = SoundPreset.drumKit.percussionHits.first(where: { $0.pitch == key - 1 }) {
                        part.hits.append(hit)
                    }
                }
            }
            for measure in measures {
                try part.readMeasure(measure, song: &self)
            }
            end = max(end, part.start, (part.track.controls.map(\.tick).max() ?? -1) + 1)
            score.tracks.append(part.finish())
        }
    }

    private struct Part {
        var track: Track
        var bar: Int
        var divisions = 1.0
        var transpose = 0
        var start = 0
        var directions: [(tick: Int, velocity: Int?, pizzicato: Bool?)] = []
        var sforzandoTicks = Set<Int>()
        var ties: [String: Int] = [:]
        var tiedOnsets = [Int: Set<Int>]()
        var hasClef = false
        var drumKeys = [String: Int]()
        var hits = [PercussionHit]()

        mutating func finish() -> Track {
            track.notes.sort { $0.start < $1.start }
            directions.sort { $0.tick < $1.tick }
            var index = 0
            var velocity = 88
            for i in track.notes.indices {
                while index < directions.count && directions[index].tick <= track.notes[i].start {
                    velocity = directions[index].velocity ?? velocity
                    if let pizzicato = directions[index].pizzicato {
                        track.notes[i].direction = pizzicato ? .pizzicato : .arco
                    }
                    index += 1
                }
                if track.notes[i].velocity == 0 { track.notes[i].velocity = velocity }
                if sforzandoTicks.contains(track.notes[i].start) { track.notes[i].marks.append(.sforzando) }
                let note = track.notes[i]
                if tiedOnsets[note.start + note.duration]?.remove(note.pitch) != nil {
                    track.notes[i].tieToNext = true
                }
            }
            if !hits.isEmpty, hits.count == drumKeys.count, let placed = try? PercussionHit.placing(hits) {
                var mapped = track
                mapped.percussion = placed
                if (try? mapped.validatePercussion()) != nil { return mapped }
            }
            return track
        }

        func ticks(_ units: Double) throws -> Double {
            let result = units * Double(Score.ppq) / divisions
            guard abs(result) <= 614_400_000 else { throw ScoreError.invalid("Invalid MusicXML timing.") }
            return result
        }

        mutating func readMeasure(_ measure: XMLElement, song: inout Song) throws {
            var cursor = Double(start)
            var lastStart = cursor
            var extent = start
            for element in measure.elements {
                switch element.name {
                case "attributes":
                    try attributes(element, at: Int(cursor.rounded()), song: &song)
                case "direction", "sound":
                    let offset = try ticks(element.decimal("offset") ?? 0)
                    try direction(element, at: Int((cursor + offset).rounded()), song: &song)
                case "forward", "backup":
                    let movement = try ticks(element.decimal("duration") ?? 0)
                    guard movement > 0 else { throw ScoreError.invalid("Invalid MusicXML voice position.") }
                    cursor += element.name == "forward" ? movement : -movement
                    guard Int(cursor.rounded()) >= start else { throw ScoreError.invalid("MusicXML backup crosses a barline.") }
                case "note":
                    if element.child("grace") != nil { continue }
                    let chord = element.child("chord") != nil
                    let onset = chord ? lastStart : cursor
                    let span = try ticks(element.decimal("duration") ?? 0)
                    let onsetTick = Int(onset.rounded())
                    let duration = Int((onset + span).rounded()) - onsetTick
                    guard duration > 0 else { throw ScoreError.invalid("MusicXML note needs a positive duration.") }
                    if !chord {
                        lastStart = cursor
                        cursor += span
                    }
                    extent = max(extent, onsetTick + duration)
                    if element.child("rest") == nil {
                        try note(element, at: onsetTick, duration: duration)
                    }
                default: break
                }
                extent = max(extent, Int(cursor.rounded()))
                guard extent <= 614_400_000 else { throw ScoreError.invalid("MusicXML exceeds the project duration limit.") }
            }
            let implicit = measure.attribute("implicit") == "yes" || (measure.parent as? XMLElement)?.attribute("implicit") == "yes"
            start = implicit && extent > start ? extent : max(extent, start + bar)
        }

        mutating func attributes(_ element: XMLElement, at tick: Int, song: inout Song) throws {
            if let value = element.decimal("divisions") {
                guard value > 0, value.isFinite else { throw ScoreError.invalid("Invalid MusicXML divisions.") }
                divisions = value
            }
            if let key = element.child("key"), let fifths = key.int("fifths"), tick < song.firstKey {
                let mode = key.text("mode")?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                switch mode {
                case "minor", "aeolian": song.score.mode = .minor
                case "major", "ionian", "none", nil: song.score.mode = .major
                default: throw ScoreError.invalid("Cantovellum supports major and minor keys.")
                }
                song.score.key = fifths
                song.firstKey = tick
            }
            if let time = element.child("time"), time.child("senza-misura") == nil {
                guard let beats = time.int("beats"), (1...32).contains(beats),
                      let unit = time.int("beat-type"), [1, 2, 4, 8, 16, 32, 64].contains(unit) else {
                    throw ScoreError.invalid("Unsupported MusicXML meter.")
                }
                bar = Score.ppq * 4 * beats / unit
                if tick < song.firstMeter {
                    song.score.numerator = beats
                    song.score.denominator = unit
                    song.firstMeter = tick
                }
            }
            if let clef = element.child("clef"), !hasClef {
                hasClef = true
                switch clef.text("sign") {
                case "percussion": track.clef = .bass
                case "F": track.clef = .bass
                case "C": track.clef = clef.int("line") == 4 ? .tenor : .alto
                default: track.clef = .treble
                }
            }
            if let transposition = element.child("transpose") {
                let chromatic = transposition.int("chromatic") ?? 0
                let octaves = transposition.int("octave-change") ?? 0
                guard (-127...127).contains(chromatic), (-10...10).contains(octaves) else {
                    throw ScoreError.invalid("Invalid MusicXML transposition.")
                }
                transpose = chromatic + 12 * octaves
            }
        }

        func velocityPercent(_ text: String?) -> Int? {
            guard let text, let percent = Double(text), percent.isFinite else { return nil }
            return Int(min(127, max(1, (percent * 0.9).rounded())))
        }

        func marking(_ node: XMLElement) -> Int? {
            for symbol in node.children("dynamics").flatMap(\.elements) {
                if let dynamic = MusicXML.dynamics.first(where: { $0.name == symbol.name }) { return dynamic.value }
            }
            return nil
        }

        mutating func direction(_ element: XMLElement, at tick: Int, song: inout Song) throws {
            let sound = element.name == "sound" ? element : element.child("sound")
            var tempo = sound?.attribute("tempo").flatMap(Double.init)
            var controllerNumber: Int?
            var velocity: Int?
            var pizzicato: Bool?
            for type in element.children("direction-type") {
                if let metronome = type.child("metronome"), tempo == nil, let rate = metronome.decimal("per-minute") {
                    let scale = ["whole": 4.0, "half": 2.0, "quarter": 1.0, "eighth": 0.5, "16th": 0.25]
                    let beat = scale[metronome.text("beat-unit") ?? "quarter"] ?? 1
                    tempo = rate * beat * (metronome.child("beat-unit-dot") == nil ? 1 : 1.5)
                }
                if let rehearsal = type.text("rehearsal") {
                    let marker = Marker(tick: tick, name: rehearsal)
                    if song.score.tracks.isEmpty || !song.score.markers.contains(marker) {
                        song.score.markers.append(marker)
                    }
                }
                if let words = type.text("words")?.lowercased() {
                    if words.hasPrefix("pizz") { pizzicato = true }
                    if words.hasPrefix("arco") { pizzicato = false }
                }
                if type.child("dynamics")?.child("sfz") != nil { sforzandoTicks.insert(tick) }
                if let text = type.text("other-direction"), text.hasPrefix("Cantovellum reverb "),
                   let level = Double(text.dropFirst("Cantovellum reverb ".count)) {
                    track.reverb = level
                }
                if let text = type.text("other-direction"), text.hasPrefix("Cantovellum CC ") {
                    let fields = text.split(separator: " ")
                    guard fields.count == 4, let number = Int(fields[2]), let value = Int(fields[3]) else {
                        throw ScoreError.invalid("Invalid controller in MusicXML.")
                    }
                    controllerNumber = number
                    track.controls.append(Control(tick: tick, number: number, value: value))
                }
                velocity = marking(type) ?? velocity
            }
            if let tempo, tempo > 0, tick < song.firstTempo {
                song.score.tempo = tempo
                song.firstTempo = tick
            }
            velocity = velocityPercent(sound?.attribute("dynamics")) ?? velocity
            if let value = sound?.attribute("pizzicato") { pizzicato = value == "yes" }
            if velocity != nil || pizzicato != nil { directions.append((tick, velocity, pizzicato)) }
            for (number, key) in pedalNames.sorted(by: { $0.key < $1.key }) where controllerNumber != number {
                guard let raw = sound?.attribute(key) else { continue }
                let percent = Double(raw) ?? (raw == "yes" ? 100 : 0)
                let value = Int(max(0, min(127, (percent * 1.27).rounded())))
                track.controls.append(Control(tick: tick, number: number, value: value))
            }
        }

        mutating func note(_ element: XMLElement, at tick: Int, duration: Int) throws {
            guard let pitchNode = element.child("pitch") ?? element.child("unpitched"),
                  let step = pitchNode.text("step") ?? pitchNode.text("display-step"),
                  let octave = pitchNode.int("octave") ?? pitchNode.int("display-octave"),
                  (-2...9).contains(octave), let pitchClass = Pitch.parse(step + "-1") else {
                throw ScoreError.invalid("Invalid pitch in MusicXML.")
            }
            let alter = pitchNode.decimal("alter") ?? 0
            guard abs(alter) <= 12 else { throw ScoreError.invalid("Invalid accidental in MusicXML.") }
            let unpitched = pitchNode.name == "unpitched"
            let drum = unpitched ? element.child("instrument")?.attribute("id").flatMap { drumKeys[$0] } ??
                (drumKeys.count == 1 ? drumKeys.values.first : nil) : nil
            let pitch = drum ?? (12 * (octave + 1) + pitchClass + Int(alter.rounded()) + transpose)
            let voice = (element.text("staff") ?? "1") + "/" + (element.text("voice") ?? "1")
            let key = "\(voice)/\(pitch)"
            let notations = element.children("notations")
            let links = element.children("tie") + notations.flatMap { $0.children("tied") }
            let types = links.compactMap { $0.attribute("type") }
            let stop = types.contains("stop") || types.contains("continue")
            let start = types.contains("start") || types.contains("continue")
            let explicit = notations.contains { $0.children("other-notation").contains { $0.stringValue == "Cantovellum tie" } }
            let slurs = notations.flatMap { $0.children("slur") }
            let noteVelocity = velocityPercent(element.attribute("dynamics")) ?? notations.compactMap { marking($0) }.first ?? 0
            let index: Int
            if stop, !explicit, tick == self.start, let i = ties[key], track.notes[i].start + track.notes[i].duration == tick {
                index = i
                track.notes[i].duration += duration
                if slurs.contains(where: { $0.attribute("type") == "stop" }) { track.notes[i].slurEnd = true }
            } else {
                index = track.notes.count
                var note = Note(pitch: pitch, start: tick, duration: duration, velocity: noteVelocity)
                if stop { tiedOnsets[tick, default: []].insert(pitch) }
                let writtenStep = ["C", "D", "E", "F", "G", "A", "B"].firstIndex(of: step).map { octave * 7 + $0 }
                note.marks = MusicXML.marks(element, notations: notations, step: writtenStep, pitch: pitch - transpose)
                note.slurStart = slurs.contains { $0.attribute("type") == "start" }
                note.slurEnd = slurs.contains { $0.attribute("type") == "stop" }
                if let drum, let index = hits.firstIndex(where: { $0.pitch == drum }) {
                    if let writtenStep, hits.count > 1, PercussionHit.positionRange.contains(writtenStep - 34) {
                        hits[index].position = writtenStep - 34
                    }
                    let shape = element.text("notehead") ?? "normal"
                    hits[index].head = shape == "x" ? .cross : PercussionHead(rawValue: shape) ?? .normal
                } else if transpose == 0, abs(alter) <= 2, let writtenStep {
                    note.spelling = Pitch.spelling(step: writtenStep, alteration: Int(alter.rounded()))
                }
                track.notes.append(note)
            }
            ties[key] = start ? index : nil
        }
    }
}
