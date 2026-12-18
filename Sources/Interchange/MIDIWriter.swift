import Foundation
import ScoreCore

extension MIDI {
    static let signature = [UInt8(0x7D)] + "Cantovellum ".utf8
    static let notationSignature = signature + "notation ".utf8

    struct Segment: Codable {
        let duration: Int
        let velocity: Int
        let marks: [Articulation]
        let spelling: String?
        let direction: PlayingDirection?
        let slurStart: Bool
        let slurEnd: Bool

        init(_ note: Note) {
            duration = note.duration
            velocity = note.velocity
            marks = note.marks
            spelling = note.spelling
            direction = note.direction
            slurStart = note.slurStart
            slurEnd = note.slurEnd
        }
    }

    private struct Attack {
        var note: Note
        var segments: [Segment] = []
    }

    private static func attacks(_ track: Track) -> [Attack] {
        var events: [Attack] = []
        var ties = [Int: Int]()
        for note in track.notes.sorted(by: { $0.start < $1.start }) {
            let index: Int
            if let previous = ties[note.pitch], events[previous].note.start + events[previous].note.duration == note.start {
                index = previous
                events[index].segments.append(Segment(note))
                events[index].note.duration += note.duration
            } else {
                index = events.count
                var attack = Attack(note: note)
                if note.spelling != nil || note.direction != nil || note.tieToNext ||
                    note.slurStart || note.slurEnd || note.marks.count > 1 {
                    attack.segments = [Segment(note)]
                }
                events.append(attack)
            }
            if note.tieToNext { ties[note.pitch] = index }
            else if ties[note.pitch] == index { ties.removeValue(forKey: note.pitch) }
        }
        return events
    }

    static func channel(_ index: Int) -> UInt8 {
        let slot = index % 15
        return UInt8(slot < 9 ? slot : slot + 1)
    }

    static func mixer(volume: Double, pan: Double, reverb: Double) -> [Control] {
        [
            Control(number: 7, value: Int((volume * 127).rounded())),
            Control(number: 10, value: Int(((pan + 1) * 63.5).rounded())),
            Control(number: 91, value: Int((reverb * 127).rounded()))
        ]
    }

    static func write(_ score: Score) throws -> Data {
        guard score.tracks.count < 65535 else {
            throw ScoreError.invalid("MIDI supports at most 65534 parts and a conductor track.")
        }
        var data = Data("MThd".utf8)
        data.append(contentsOf: [0, 0, 0, 6, 0, 1])
        data.append(contentsOf: bytes(score.tracks.count + 1, count: 2))
        data.append(contentsOf: bytes(Score.ppq, count: 2))
        let tempo = Int((60_000_000 / score.tempo).rounded())
        var conductor = [
            Event.meta(3, Array(score.title.utf8)),
            Event.meta(0x51, bytes(tempo, count: 3)),
            Event.meta(0x58, [UInt8(score.numerator), UInt8(score.denominator.trailingZeroBitCount), 24, 8]),
            Event.meta(0x59, [UInt8(truncatingIfNeeded: score.key), score.mode == .minor ? 1 : 0])
        ]
        for marker in score.markers {
            conductor.append(.meta(6, Array(marker.name.utf8), tick: marker.tick))
        }
        try append(conductor, ending: score.lengthTicks, to: &data)
        var drumPort = 0
        for (index, original) in score.tracks.enumerated() {
            let track = original.drumKitPreview ?? original
            let drums = track.currentSound.isDrumKit
            let channel: UInt8 = drums ? 9 : channel(index)
            let port = drums ? drumPort : index / 15
            if drums { drumPort += 1 }
            var events = [
                Event.meta(3, Array(track.name.utf8)),
                Event.meta(0x21, [UInt8(port % 128)]),
                Event.meta(0x7F, signature + "part \(track.clef.rawValue) \(track.volume) \(track.pan) \(track.reverb)".utf8),
                Event(tick: 0, payload: [0xC0 | channel, UInt8(drums ? 0 : track.program)])
            ]
            let levels = mixer(volume: track.volume, pan: track.pan, reverb: track.reverb)
            for control in levels + track.controls {
                events.append(Event(tick: control.tick, payload: [0xB0 | channel, UInt8(control.number), UInt8(control.value)]))
            }
            var ends = [Int: Int]()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            for attack in attacks(track) {
                let note = attack.note
                let end = note.start + note.duration
                let pitch = UInt8(note.pitch)
                if !attack.segments.isEmpty {
                    let annotation = try encoder.encode(attack.segments)
                    guard annotation.count < 0x0FFF_FFFF - notationSignature.count else {
                        throw ScoreError.invalid("Too many tied segments in one MIDI event.")
                    }
                    events.append(.meta(0x7F, notationSignature + annotation, tick: note.start))
                }
                if note.articulation != .normal || note.start < ends[note.pitch, default: 0] {
                    let extra = "note \(note.articulation.rawValue) \(note.duration)"
                    events.append(.meta(0x7F, signature + extra.utf8, tick: note.start))
                }
                ends[note.pitch] = max(end, ends[note.pitch, default: 0])
                events.append(Event(tick: note.start, payload: [0x90 | channel, pitch, UInt8(note.velocity)]))
                events.append(Event(tick: end, payload: [0x80 | channel, pitch, 0], isRelease: true))
            }
            try append(events, ending: score.lengthTicks, to: &data)
        }
        return data
    }

    private struct Event {
        let tick: Int
        let payload: [UInt8]
        var isRelease = false

        static func meta(_ type: UInt8, _ data: [UInt8], tick: Int = 0) -> Event {
            Event(tick: tick, payload: [0xFF, type] + variable(data.count) + data)
        }
    }

    private static func append(_ events: [Event], ending: Int, to data: inout Data) throws {
        var stream = Data()
        var cursor = 0
        func emit(_ event: Event) {
            while event.tick - cursor > 0x0FFF_FFFF {
                stream.append(contentsOf: [0xFF, 0xFF, 0xFF, 0x7F, 0xFF, 1, 0])
                cursor += 0x0FFF_FFFF
            }
            stream.append(contentsOf: variable(event.tick - cursor))
            stream.append(contentsOf: event.payload)
            cursor = event.tick
        }
        for event in events.sorted(by: { a, b in
            a.tick == b.tick ? a.isRelease && !b.isRelease : a.tick < b.tick
        }) {
            emit(event)
        }
        emit(.meta(0x2F, [], tick: ending))
        guard stream.count <= UInt32.max else { throw ScoreError.invalid("MIDI track exceeds 4 GB.") }
        data.append(contentsOf: "MTrk".utf8)
        data.append(contentsOf: bytes(stream.count, count: 4))
        data.append(stream)
    }

    private static func bytes(_ value: Int, count: Int) -> [UInt8] {
        (0..<count).reversed().map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }

    private static func variable(_ value: Int) -> [UInt8] {
        var rest = value >> 7
        var buffer = [UInt8(value & 127)]
        while rest > 0 {
            buffer.append(UInt8(rest & 127) | 128)
            rest >>= 7
        }
        return buffer.reversed()
    }
}
