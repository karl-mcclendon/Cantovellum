import Foundation
import ScoreCore

extension MIDI {
    static func read(_ data: Data, title: String) throws -> Score {
        var file = Reader(input: Array(data)[...])
        guard try file.take(4).elementsEqual("MThd".utf8) else { throw malformed }
        let size = try file.number(4)
        guard size >= 6 else { throw malformed }
        let format = try file.number(2)
        let tracks = try file.number(2)
        let division = try file.number(2)
        guard (format == 0 && tracks == 1) || (format == 1 && tracks > 0),
              division > 0 && division < 0x8000 else {
            throw ScoreError.invalid("Expected format 0 or 1 MIDI with ticks per quarter note.")
        }
        _ = try file.take(size - 6)
        var song = Song(score: Score(title: title, tempo: 120), division: division)
        var count = 0
        while count < tracks {
            let type = try file.take(4)
            let length = try file.number(4)
            let chunk = try file.take(length)
            guard type.elementsEqual("MTrk".utf8) else { continue }
            try song.parse(Reader(input: chunk), first: count == 0)
            count += 1
        }
        try song.score.finishImport(end: song.end)
        return song.score
    }

    private static let malformed = ScoreError.invalid("Malformed or truncated MIDI file.")

    private struct Reader {
        var input: ArraySlice<UInt8>

        mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
            guard count <= input.count else { throw malformed }
            defer { input = input.dropFirst(count) }
            return input.prefix(count)
        }

        mutating func byte() throws -> UInt8 {
            guard let byte = input.popFirst() else { throw malformed }
            return byte
        }

        mutating func number(_ count: Int) throws -> Int {
            try take(count).reduce(0) { $0 << 8 | Int($1) }
        }

        mutating func variable() throws -> Int {
            var result = 0
            for _ in 0..<4 {
                let next = try byte()
                result = result << 7 | Int(next & 127)
                if next < 128 { return result }
            }
            throw malformed
        }

        mutating func block() throws -> ArraySlice<UInt8> {
            let count = try variable()
            return try take(count)
        }
    }

    private struct Settings {
        let clef: Clef
        let volume: Double
        let pan: Double
        let reverb: Double

        init?(_ fields: [String]) {
            guard fields.count == 5, fields[0] == "part", let clef = Clef(rawValue: fields[1]),
                  let volume = Double(fields[2]), (0...1).contains(volume),
                  let pan = Double(fields[3]), (-1...1).contains(pan),
                  let reverb = Double(fields[4]), (0...1).contains(reverb) else { return nil }
            self.clef = clef
            self.volume = volume
            self.pan = pan
            self.reverb = reverb
        }

        func apply(to track: inout Track) {
            track.clef = clef
            let controls = mixer(volume: volume, pan: pan, reverb: reverb)
            if track.controls.starts(with: controls) {
                track.controls.removeFirst(controls.count)
                track.volume = volume
                track.pan = pan
                track.reverb = reverb
            }
        }
    }

    private final class Part {
        var track = Track()
        var hasProgram = false
        var held = [Int: [(index: Int, expected: Int?)]]()
        var segments = [Int: [Segment]]()

        func event(_ status: UInt8, _ a: Int, _ b: Int, tick: Int, extra: (Articulation, Int)?, annotation: [Segment]?) {
            switch status {
            case 0x90 where b > 0:
                held[a, default: []].append((track.notes.count, extra.map { tick + $0.1 }))
                if let annotation { segments[track.notes.count] = annotation }
                track.notes.append(Note(pitch: a, start: tick, duration: 1, velocity: b, articulation: extra?.0 ?? .normal))
            case 0x80, 0x90:
                guard held[a]?.isEmpty == false else { return }
                let position = held[a]?.firstIndex { $0.expected == tick } ?? 0
                let note = held[a, default: []].remove(at: position)
                close(note.index, at: tick)
            case 0xB0:
                track.controls.append(Control(tick: tick, number: a, value: b))
            case 0xC0 where !hasProgram:
                track.program = a
                hasProgram = true
            default: break
            }
        }

        func close(_ index: Int, at tick: Int) {
            track.notes[index].duration = max(1, tick - track.notes[index].start)
        }

        func finish(at tick: Int, name: String?, settings: Settings?) -> Track {
            for notes in held.values {
                for note in notes { close(note.index, at: tick) }
            }
            if !segments.isEmpty {
                track.notes = track.notes.enumerated().flatMap { index, note -> [Note] in
                    guard let chain = segments[index], !chain.isEmpty else { return [note] }
                    var written = [Note]()
                    var offset = 0
                    for (i, item) in chain.enumerated() {
                        guard item.duration > 0, item.duration <= note.duration - offset else { return [note] }
                        var segment = Note(pitch: note.pitch, start: note.start + offset, duration: item.duration,
                                           velocity: i == 0 ? note.velocity : item.velocity,
                                           slurStart: item.slurStart, slurEnd: item.slurEnd,
                                           tieToNext: i + 1 < chain.count, direction: item.direction)
                        if let spelling = item.spelling, Pitch.parse(spelling) == note.pitch { segment.spelling = spelling }
                        segment.marks = item.marks
                        written.append(segment)
                        offset += item.duration
                    }
                    return offset == note.duration ? written : [note]
                }.sorted { $0.start < $1.start }
            }
            let instrument = Instrument.lookup(track.program)
            track.name = name ?? instrument.name
            track.clef = instrument.clef
            settings?.apply(to: &track)
            return track
        }
    }

    private struct Song {
        var score: Score
        let division: Int
        var end = 0
        var tempoTick = Int.max
        var meterTick = Int.max
        var keyTick = Int.max

        mutating func parse(_ chunk: Reader, first: Bool) throws {
            var reader = chunk
            var name: String?
            var settings: Settings?
            var extra: (Articulation, Int)?
            var annotation: [Segment]?
            var running: UInt8?
            var rawTick = 0
            var tick = 0
            var parts = [Int: Part]()
            while !reader.input.isEmpty {
                rawTick += try reader.variable()
                guard rawTick <= 614_400_000 * division / Score.ppq else {
                    throw ScoreError.invalid("MIDI duration exceeds the project limit.")
                }
                tick = (rawTick * Score.ppq + division / 2) / division
                guard let next = reader.input.first else { throw malformed }
                if next >= 128 {
                    running = try reader.byte()
                }
                guard let status = running else { throw malformed }
                if status == 0xFF {
                    running = nil
                    let type = try reader.byte()
                    let block = try reader.block()
                    if type == 0x2F { break }
                    switch type {
                    case 3:
                        name = text(block)
                        if first { score.title = name ?? score.title }
                    case 6, 7:
                        score.markers.append(Marker(tick: tick, name: text(block)))
                    case 0x51 where tick < tempoTick:
                        let micros = block.reduce(0) { $0 << 8 | Int($1) }
                        guard block.count == 3 && micros > 0 else { throw malformed }
                        score.tempo = 60_000_000 / Double(micros)
                        tempoTick = tick
                    case 0x58 where tick < meterTick:
                        let value = Array(block)
                        guard value.count >= 2 && value[1] <= 6 else { throw malformed }
                        score.numerator = Int(value[0])
                        score.denominator = 1 << value[1]
                        meterTick = tick
                    case 0x59 where tick < keyTick:
                        guard block.count == 2, let key = block.first, let mode = block.last, mode <= 1 else {
                            throw malformed
                        }
                        score.key = Int(Int8(bitPattern: key))
                        score.mode = mode == 1 ? .minor : .major
                        keyTick = tick
                    case 0x7F where block.starts(with: notationSignature):
                        annotation = try? JSONDecoder().decode([Segment].self, from: Data(block.dropFirst(notationSignature.count)))
                    case 0x7F where block.starts(with: signature):
                        let fields = text(block.dropFirst(signature.count)).split(separator: " ").map(String.init)
                        if fields.first == "part" {
                            settings = Settings(fields)
                        } else if fields.count == 3, fields[0] == "note",
                                  let articulation = Articulation(rawValue: fields[1]),
                                  let duration = Int(fields[2]), (1...614_400_000).contains(duration) {
                            extra = (articulation, duration)
                        }
                    default: break
                    }
                } else if status == 0xF0 || status == 0xF7 {
                    running = nil
                    _ = try reader.block()
                } else {
                    guard status < 0xF0 else { throw malformed }
                    let kind = status & 0xF0
                    let channel = Int(status & 15)
                    let a = Int(try reader.byte())
                    let b = kind == 0xC0 || kind == 0xD0 ? 0 : Int(try reader.byte())
                    guard a < 128, b < 128 else { throw malformed }
                    if [0x80, 0x90, 0xB0, 0xC0].contains(kind) {
                        if parts[channel] == nil { parts[channel] = Part() }
                        parts[channel]?.event(kind, a, b, tick: tick, extra: extra, annotation: annotation)
                        if kind == 0x90 && b > 0 {
                            extra = nil
                            annotation = nil
                        }
                    }
                }
            }
            end = max(end, tick)
            for (channel, part) in parts.sorted(by: { $0.key < $1.key }) {
                let label = parts.count == 1 ? name : name.map { "\($0) \(channel + 1)" }
                var track = part.finish(at: tick, name: label, settings: settings)
                if channel == 9 {
                    track.program = DrumKit.program
                    if label == nil { track.name = "Drum Kit" }
                    if settings == nil { track.clef = .bass }
                    try track.applySound(.drumKit)
                }
                end = max(end, track.notes.map { $0.start + $0.duration }.max() ?? 0,
                          (track.controls.last?.tick ?? -1) + 1)
                score.tracks.append(track)
            }
        }

        private func text(_ bytes: ArraySlice<UInt8>) -> String {
            String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) ?? ""
        }
    }
}
