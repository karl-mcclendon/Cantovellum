import Foundation
import ScoreCore

struct MusicalTime {
    static let sampleRate = 48_000
    static let release = 2 * sampleRate

    let tempo: Double
    let numerator: Int
    let denominator: Int
    let loop: Range<Int>?
    let framesPerTick: Double

    init(_ score: Score, cycling: Bool) {
        tempo = score.tempo
        numerator = score.numerator
        denominator = score.denominator
        loop = cycling ? score.loopStart..<score.loopEnd : nil
        framesPerTick = Double(Self.sampleRate * 60) / tempo / Double(Score.ppq)
    }

    func frames(_ ticks: Int) -> Int {
        Int((Double(ticks) * framesPerTick).rounded())
    }

    func ticks(_ frames: Int) -> Int {
        Int(Double(frames) / framesPerTick)
    }
}

struct Performance {
    struct Event {
        let frame: Int
        let track: Int
        let status: UInt8
        let key: UInt8
        let value: UInt8
        let pizzicato: Bool

        var priority: Int {
            if status == 0x80 { return 0 }
            if status == 0xb0 { return 1 }
            return 2
        }
    }

    let range: Range<Int>
    let frames: Int
    let events: [Event]

    init(_ tracks: [Track], range: Range<Int>, time: MusicalTime) {
        self.range = range
        let frames = time.frames(range.count)
        self.frames = frames
        var events: [Event] = []

        for (index, track) in tracks.enumerated() {
            func event(_ frame: Int, _ status: UInt8, _ key: Int, _ value: Int, _ pizzicato: Bool = false) {
                events.append(Event(frame: frame, track: index, status: status,
                                    key: UInt8(key), value: UInt8(value), pizzicato: pizzicato))
            }

            var initial: [Int: Int] = [:]
            var sustain = false
            for control in track.controls.sorted(by: { $0.tick < $1.tick }) where control.tick < range.upperBound {
                if control.number == 64 { sustain = control.value >= 64 }
                if control.tick <= range.lowerBound {
                    initial[control.number] = control.value
                } else {
                    if time.loop != nil, initial[control.number] == nil, control.number < 120 {
                        initial[control.number] = [7: 100, 10: 64, 11: 127][control.number] ?? 0
                    }
                    event(time.frames(control.tick - range.lowerBound), 0xb0, control.number, control.value)
                }
            }
            for number in initial.keys.sorted() {
                event(0, 0xb0, number, initial[number]!)
            }
            if sustain { event(frames - 1, 0xb0, 64, 0) }

            var next = [Int](repeating: range.upperBound, count: 128)
            for note in track.notes.sorted(by: { $0.start > $1.start }) where note.start < range.upperBound {
                let articulation = Gesture(note)
                let end = min(next[note.pitch], note.start + articulation.duration)
                next[note.pitch] = note.start
                guard end > max(note.start, range.lowerBound) else { continue }

                let step = note.articulation == .tremolo ? Score.ppq / 8 : articulation.duration
                let skip = max(0, range.lowerBound - note.start) / step
                for tick in stride(from: note.start + skip * step, to: end, by: step) {
                    let startFrame = time.frames(max(0, tick - range.lowerBound))
                    let stopFrame = min(frames - 1, time.frames(min(tick + step, end) - range.lowerBound))
                    let pizzicato = note.articulation == .pizzicato
                    event(startFrame, 0x90, note.pitch, articulation.velocity, pizzicato)
                    event(stopFrame, 0x80, note.pitch, 0, pizzicato)
                }
            }
        }

        self.events = events.sorted {
            if $0.frame != $1.frame { return $0.frame < $1.frame }
            return $0.priority < $1.priority
        }
    }
}

private struct Gesture {
    let velocity: Int
    let duration: Int

    init(_ note: Note) {
        let length: Double
        let accent: Int
        switch note.articulation {
        case .normal: (length, accent) = (0.92, 0)
        case .legato: (length, accent) = (1.04, 0)
        case .staccato: (length, accent) = (0.40, 0)
        case .tenuto: (length, accent) = (1.00, 3)
        case .accent: (length, accent) = (0.94, 18)
        case .marcato: (length, accent) = (0.70, 24)
        case .pizzicato: (length, accent) = (0.48, 6)
        case .tremolo: (length, accent) = (1.00, 0)
        }
        velocity = min(note.velocity + accent, 127)
        duration = max(1, Int((Double(note.duration) * length).rounded()))
    }
}

extension Track {
    var builtIn: Bool { instrument?.bypass != false }

    var needsPizzicato: Bool {
        builtIn && [40, 41, 42, 43, 44, 48, 49, 50, 51].contains(program)
            && notes.contains(where: { $0.articulation == .pizzicato })
    }
}
