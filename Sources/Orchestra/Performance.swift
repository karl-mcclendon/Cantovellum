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
    struct Event: Equatable {
        var frame: Int
        let track: Int
        let status: UInt8
        let key: UInt8
        let value: UInt8
        let pizzicato: Bool
        let generated: Bool

        var priority: Int {
            if status == 0x80 { return 0 }
            if generated { return 2 }
            return status == 0xb0 ? 1 : 3
        }
    }

    let range: Range<Int>
    let frames: Int
    private(set) var events: [Event]

    init(_ tracks: [Track], range: Range<Int>, time: MusicalTime) throws {
        self.range = range
        let frames = time.frames(range.count)
        self.frames = frames
        var events: [Event] = []

        for (index, track) in tracks.enumerated() {
            let plan = track.playbackPlan
            if let conflict = track.playbackIssues(in: plan, from: range.lowerBound).first { throw AudioFailure(conflict.message) }

            func event(_ frame: Int, _ status: UInt8, _ key: Int, _ value: Int,
                       pizzicato: Bool = false, generated: Bool = false) {
                events.append(Event(frame: frame, track: index, status: status,
                                    key: UInt8(key), value: UInt8(value), pizzicato: pizzicato, generated: generated))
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

            var switches: [Int: SoundTrigger] = [:]
            var next = [Int](repeating: range.upperBound, count: 128)
            for note in plan.reversed() where note.start < range.upperBound {
                let end = min(next[note.pitch], note.start + note.duration)
                next[note.pitch] = note.start
                guard end > max(note.start, range.lowerBound) else { continue }

                let step = note.attackInterval
                let skip = max(0, range.lowerBound - note.start) / step
                let pizzicato = note.marks.contains(.pizzicato)
                for tick in stride(from: note.start + skip * step, to: end, by: step) {
                    let startFrame = time.frames(max(0, tick - range.lowerBound))
                    let stopFrame = min(frames - 1, time.frames(min(tick + step, end) - range.lowerBound))
                    if let trigger = note.trigger, !track.builtIn {
                        switches[startFrame] = trigger
                    }
                    event(startFrame, 0x90, note.pitch, note.velocity, pizzicato: pizzicato)
                    event(stopFrame, 0x80, note.pitch, 0, pizzicato: pizzicato)
                }
            }

            var lastAttack: Int?
            var selected: SoundTrigger?
            for (attack, trigger) in switches.sorted(by: { $0.key < $1.key }) {
                defer { lastAttack = attack }
                guard selected?.selectsSameTechnique(as: trigger) != true else { continue }
                let requested = attack - time.frames(trigger.leadTicks)
                let earliest = lastAttack.map { $0 + 1 } ?? requested
                let start = max(requested, earliest)
                if trigger.kind == .controller {
                    event(start, 0xb0, trigger.number, trigger.value, generated: true)
                } else {
                    event(start, 0x90, trigger.number, trigger.value, generated: true)
                    event(attack + 1, 0x80, trigger.number, 0, generated: true)
                }
                selected = trigger
            }
        }

        self.events = events.sorted(by: Self.inOrder)
    }

    private static func inOrder(_ lhs: Event, _ rhs: Event) -> Bool {
        if lhs.frame != rhs.frame { return lhs.frame < rhs.frame }
        return lhs.priority < rhs.priority
    }

    func primingBBCDynamics(on tracks: Set<Int>) -> Self {
        guard !tracks.isEmpty else { return self }
        let frame = -AudioGraph.block
        var initial: [Event] = []
        for event in events.prefix(while: { $0.frame <= 0 }) where event.frame == 0 && !event.generated {
            guard event.status == 0xb0, event.key == 1, event.value == 0, tracks.contains(event.track) else { continue }
            initial.append(Event(frame: frame, track: event.track, status: 0xb0, key: 1, value: 1,
                                 pizzicato: false, generated: true))
        }
        guard !initial.isEmpty else { return self }
        var result = self
        result.events.insert(contentsOf: initial, at: events.prefix { $0.frame < frame }.count)
        return result
    }

    func preparing(_ loop: Performance) -> Self {
        let early = loop.events.prefix { $0.frame < 0 }
        guard !early.isEmpty else { return self }
        var lastAttack: [Int: Int] = [:]
        for event in events where event.status == 0x90 && !event.generated {
            lastAttack[event.track] = event.frame
        }
        var result = self
        for var event in early {
            let earliest = lastAttack[event.track].map { $0 + 1 } ?? 0
            event.frame = max(earliest, frames + event.frame)
            result.events.append(event)
        }
        result.events.sort(by: Self.inOrder)
        return result
    }
}

extension Track {
    var builtIn: Bool { instrument?.bypass != false }

    var needsPizzicato: Bool {
        builtIn && [40, 41, 42, 43, 44, 48, 49, 50, 51].contains(program)
            && notes.contains { $0.marks.contains(.pizzicato) || $0.direction == .pizzicato }
    }
}
