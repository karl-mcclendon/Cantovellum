import Foundation
import ScoreCore

public struct NotePlayback: Codable, Equatable, Sendable {
    public let noteID: String
    public let start: Int
    public let pitch: Int
    public let duration: Int
    public let velocity: Int
    public let marks: [Articulation]
    public let mappings: [ArticulationMapping]
    public let trigger: SoundTrigger?
    public let repeatTremolo: Bool

    var attackInterval: Int { repeatTremolo ? Score.ppq / 8 : duration }

    fileprivate init(_ note: Note, sound: SoundPreset) {
        noteID = note.id
        start = note.start
        pitch = note.pitch
        marks = note.marks
        let written = marks.isEmpty ? [.normal] : marks
        mappings = written.map { sound.effectiveMapping(for: $0) }
        let selected = mappings.first { $0.trigger.sendsMIDI }
        trigger = selected?.trigger ?? sound.mapping(for: .normal).trigger.active
        let bodies = mappings.filter { $0.written != .accent || written.count == 1 }
        let gate = selected?.gate ?? bodies.map(\.gate).min() ?? 1
        duration = max(1, Int((Double(note.duration) * gate).rounded()))
        velocity = min(127, max(1, note.velocity + mappings.reduce(0) { $0 + $1.velocity }))
        repeatTremolo = selected == nil && mappings.contains { $0.repeatTremolo }
    }
}

extension SoundPreset {
    public func effectiveMapping(for mark: Articulation) -> ArticulationMapping {
        let row = mapping(for: mark)
        guard row.trigger.kind == .unverified || instrument?.bypass == true else { return row }
        return SoundPreset.builtIn(program: program).mapping(for: mark)
    }
}

extension SoundTrigger {
    var active: Self? { sendsMIDI ? self : nil }

    func selectsSameTechnique(as other: Self) -> Bool {
        kind == other.kind && number == other.number && value == other.value
    }
}

package struct PlaybackIssue {
    package let kind: String
    package let tick: Int
    package let noteIDs: [String]
    package let message: String
    package var controller: Int? = nil
}

extension Track {
    public var playbackPlan: [NotePlayback] {
        let sound = playbackSound
        return performanceNotes.map { NotePlayback($0, sound: sound) }
    }

    public var playbackConflicts: [String] {
        playbackIssues(in: playbackPlan).map(\.message)
    }

    public var playbackSound: SoundPreset {
        instrument?.bypass == true ? .builtIn(program: program) : currentSound
    }

    package func playbackIssues(in notes: [NotePlayback], from restart: Int = 0) -> [PlaybackIssue] {
        guard !builtIn else { return [] }
        let sound = playbackSound
        let switches = sound.mappings.map(\.trigger).filter(\.sendsMIDI)
        guard !switches.isEmpty else { return [] }
        var conflicts: [PlaybackIssue] = []
        let keys = Set(switches.filter { $0.kind == .keyswitch }.map(\.number))
        let controllers = Set(switches.filter { $0.kind == .controller }.map(\.number))
        for number in controllers.sorted() {
            guard let tick = controls.lazy.filter({ $0.number == number }).map(\.tick).min() else { continue }
            conflicts.append(PlaybackIssue(kind: "controller_overlap", tick: tick, noteIDs: [],
                message: "\(name) uses CC \(number) for both automation and articulation switching. Change the switch or move the automation.",
                controller: number))
        }
        var reported = Set<Int>()
        var held = [Int: Int]()
        var seek = restart > 0 ? restart : nil
        var start = notes.startIndex
        while start < notes.endIndex || seek != nil {
            let tick = min(start < notes.endIndex ? notes[start].start : Int.max, seek ?? Int.max)
            let resuming = tick == seek
            if resuming { seek = nil }
            var end = start
            while end < notes.endIndex && notes[end].start == tick {
                held[notes[end].pitch] = nil
                end += 1
            }
            var group = Array(start..<end)
            for i in held.values {
                let elapsed = tick - notes[i].start
                if elapsed < notes[i].duration && (resuming || elapsed.isMultiple(of: notes[i].attackInterval)) {
                    group.append(i)
                }
            }
            for i in start..<end {
                let note = notes[i]
                if note.repeatTremolo || note.start < restart && note.start + note.duration > restart {
                    held[note.pitch] = i
                }
            }
            var first: SoundTrigger?
            var incompatible = false
            for i in group {
                let note = notes[i]
                if keys.contains(note.pitch), reported.insert(note.pitch).inserted {
                    conflicts.append(PlaybackIssue(kind: "keyswitch_pitch", tick: tick, noteIDs: [note.noteID],
                        message: "\(name) plays \(Pitch.name(note.pitch)) (MIDI \(note.pitch)) at tick \(tick). That pitch is reserved for a keyswitch. Remap it before playback."))
                }
                guard let trigger = note.trigger else { continue }
                if first == nil { first = trigger }
                if first?.selectsSameTechnique(as: trigger) == false ||
                    note.mappings.contains(where: { $0.trigger.sendsMIDI && !$0.trigger.selectsSameTechnique(as: trigger) }) {
                    incompatible = true
                }
            }
            if incompatible {
                conflicts.append(PlaybackIssue(kind: "incompatible_techniques", tick: tick, noteIDs: group.sorted().map { notes[$0].noteID },
                    message: "\(name) requests incompatible articulations on one channel at tick \(tick). Separate the parts or choose a shared technique."))
            }
            start = end
        }
        return conflicts
    }
}
