import Foundation
import ScoreCore

public struct NotePlayback: Codable, Equatable, Sendable {
    public let noteID: String
    public let start: Int
    public let pitch: Int
    public let duration: Int
    public let velocity: Int
    public let marks: [Articulation]
    public let requestedTechnique: String?
    public let requestedTechniqueName: String?
    public let playbackTechnique: String?
    public let mappings: [ArticulationMapping]
    public let trigger: SoundTrigger?
    public let repeatTremolo: Bool

    var attackInterval: Int { repeatTremolo ? Score.ppq / 8 : duration }
    var plucked: Bool { playbackTechnique == nil && marks.contains(where: \.isPizzicato) }

    init(_ note: Note, map: PlaybackMap) {
        noteID = note.id
        start = note.start
        pitch = note.pitch
        marks = note.marks
        let rows = map.mappings(for: marks)
        velocity = min(127, max(1, note.velocity + rows.reduce(0) { $0 + $1.velocity }))
        requestedTechnique = note.playbackTechnique
        requestedTechniqueName = note.playbackTechnique.flatMap { map.names[$0] ?? note.playbackTechniqueName }
        trigger = map.trigger(for: note)
        if let id = note.playbackTechnique, map.overrides[id] != nil {
            playbackTechnique = id
            mappings = []
            duration = note.duration
            repeatTremolo = false
            return
        }
        playbackTechnique = nil
        mappings = rows
        let selected = mappings.first { $0.trigger.sendsMIDI }
        let bodies = mappings.filter { $0.written != .accent || rows.count == 1 }
        let gate = selected?.gate ?? bodies.map(\.gate).min() ?? 1
        duration = max(1, Int((Double(note.duration) * gate).rounded()))
        repeatTremolo = selected == nil && mappings.contains { $0.repeatTremolo }
    }
}

extension SoundPreset {
    public func playback(for note: Note) -> NotePlayback {
        NotePlayback(note, map: PlaybackMap(self, notes: [note]))
    }
}

extension SoundTrigger {
    func selectsSameTechnique(as other: Self) -> Bool {
        kind == other.kind && number == other.number && value == other.value
    }
}

public struct PlaybackIssue: Hashable, LocalizedError, Sendable {
    fileprivate struct Selection: Hashable {
        let noteID: String
        let kind: TriggerKind
        let number: Int
        let value: Int
    }

    fileprivate var selections = Set<Selection>()
    public let trackID: String
    public let kind: String
    public let tick: Int
    public let noteIDs: [String]
    public let message: String
    public let controller: Int?
    public let pitch: Int?

    package init(trackID: String, kind: String, tick: Int, noteIDs: [String], message: String,
                 controller: Int? = nil, pitch: Int? = nil) {
        self.trackID = trackID
        self.kind = kind
        self.tick = tick
        self.noteIDs = noteIDs
        self.message = message
        self.controller = controller
        self.pitch = pitch
    }

    public var errorDescription: String? { message }

    public func bar(in score: Score) -> Int {
        tick / score.ticksPerBar + 1
    }

    public func beat(in score: Score) -> Int {
        tick % score.ticksPerBar / (Score.ppq * 4 / score.denominator) + 1
    }

    public func message(in score: Score) -> String {
        "Bar \(bar(in: score)), beat \(beat(in: score)). \(message)"
    }

    fileprivate func covers(_ issue: PlaybackIssue) -> Bool {
        kind == issue.kind && controller == issue.controller && pitch == issue.pitch &&
            issue.selections.isSubset(of: selections) && Set(issue.noteIDs).isSubset(of: noteIDs)
    }
}

extension Score {
    public var playbackIssues: [PlaybackIssue] { tracks.flatMap(\.playbackIssues) }

    public func newPlaybackIssues(comparedTo previous: Score) -> [PlaybackIssue] {
        let originals = Dictionary(uniqueKeysWithValues: previous.tracks.map { ($0.id, $0) })
        return tracks.flatMap { track in
            guard let original = originals[track.id] else { return track.playbackIssues }
            return track.newPlaybackIssues(comparedTo: original)
        }
    }
}

extension Track {
    public var playbackPlan: [NotePlayback] {
        playbackPlan(in: 0..<Int.max)
    }

    public func playbackPlan(in range: Range<Int>) -> [NotePlayback] {
        playbackPlan(in: range, minimumWrittenDuration: 0)
    }

    func playbackPlan(in range: Range<Int>, minimumWrittenDuration: Int) -> [NotePlayback] {
        guard !range.isEmpty else { return [] }
        if instrument?.bypass == true, let kit = drumKitPreview {
            return kit.playbackPlan(in: range, minimumWrittenDuration: minimumWrittenDuration)
        }
        let resolved = performanceNotes.prefix { $0.start < range.upperBound }
        let attacks = resolved.drop { $0.start < range.lowerBound }
        var selected = Array(attacks)
        if attacks.startIndex > resolved.startIndex {
            var pitches = Set(attacks.prefix { $0.start == range.lowerBound }.map(\.pitch))
            let previous = resolved[..<attacks.startIndex].reversed().filter { pitches.insert($0.pitch).inserted }
            let map = PlaybackMap(playbackSound, notes: previous)
            let held = previous.reversed().filter { $0.start + NotePlayback($0, map: map).duration > range.lowerBound }
            selected.insert(contentsOf: held, at: 0)
        }
        let map = PlaybackMap(playbackSound, notes: selected)
        return selected.compactMap { $0.duration >= minimumWrittenDuration ? NotePlayback($0, map: map) : nil }
    }

    public var playbackConflicts: [String] {
        playbackIssues.map(\.message)
    }

    public var playbackIssues: [PlaybackIssue] {
        builtIn ? [] : playbackIssues(in: playbackPlan)
    }

    public func newPlaybackIssues(comparedTo previous: Track) -> [PlaybackIssue] {
        guard !builtIn else { return [] }
        guard id == previous.id else { return playbackIssues }
        guard instrument != previous.instrument || sound != previous.sound || program != previous.program ||
                notes != previous.notes || controls != previous.controls else { return [] }
        let issues = playbackIssues
        guard !issues.isEmpty else { return [] }
        let existing = Dictionary(grouping: previous.playbackIssues, by: \.tick)
        return issues.filter { issue in
            existing[issue.tick]?.contains { $0.covers(issue) } != true
        }
    }

    public var playbackSound: SoundPreset {
        guard instrument?.bypass == true else { return percussionPlaybackSound }
        return percussion != nil || currentSound.isBBCDrumKit ? .drumKit : .builtIn(program: program)
    }

    package func playbackIssues(in notes: [NotePlayback], from restart: Int) -> [PlaybackIssue] {
        playbackIssues(in: notes, range: restart..<Int.max)
    }

    public func playbackIssues(in plan: [NotePlayback], range: Range<Int> = 0..<Int.max) -> [PlaybackIssue] {
        guard !builtIn, !range.isEmpty else { return [] }
        let restart = range.lowerBound
        let notes = plan.filter { $0.start < range.upperBound && $0.start + $0.duration > restart }
        let sound = playbackSound
        var keys = Set<Int>()
        var controllers = Set<Int>()
        func reserve(_ trigger: SoundTrigger) {
            if trigger.kind == .keyswitch { keys.insert(trigger.number) }
            if trigger.kind == .controller { controllers.insert(trigger.number) }
        }
        for row in sound.mappings { reserve(row.trigger) }
        for note in notes {
            if let trigger = note.trigger { reserve(trigger) }
            for row in note.mappings where row.trigger.sendsMIDI { reserve(row.trigger) }
        }
        if !keys.isEmpty || !controllers.isEmpty {
            reserve(sound.techniqueReset.trigger)
        }
        guard !keys.isEmpty || !controllers.isEmpty else { return [] }
        var conflicts: [PlaybackIssue] = []
        for number in controllers.sorted() {
            guard let tick = controls.lazy.filter({ $0.number == number && $0.tick < range.upperBound }).map(\.tick).min()
                else { continue }
            conflicts.append(PlaybackIssue(trackID: id, kind: "controller_overlap", tick: max(restart, tick), noteIDs: [],
                message: "\(name) uses CC \(number) for both automation and articulation switching. Change the switch or move the automation.",
                controller: number))
        }
        var held = [Int: Int]()
        var start = notes.startIndex
        while start < notes.endIndex {
            let tick = max(restart, notes[start].start)
            var end = start
            while end < notes.endIndex && notes[end].start <= tick {
                held[notes[end].pitch] = nil
                end += 1
            }
            var group = Array(start..<end)
            for i in held.values {
                let elapsed = tick - notes[i].start
                if elapsed < notes[i].duration && elapsed.isMultiple(of: notes[i].attackInterval) {
                    group.append(i)
                }
            }
            for i in start..<end {
                let note = notes[i]
                if note.repeatTremolo {
                    held[note.pitch] = i
                }
            }
            var first: SoundTrigger?
            var incompatible = false
            for i in group {
                let note = notes[i]
                if i >= start && keys.contains(note.pitch) {
                    conflicts.append(PlaybackIssue(trackID: id, kind: "keyswitch_pitch", tick: tick, noteIDs: [note.noteID],
                        message: "\(name) plays \(Pitch.name(note.pitch)) (MIDI \(note.pitch)) at tick \(tick). That pitch is reserved for a keyswitch. Remap it before playback.",
                        pitch: note.pitch))
                }
                guard let trigger = note.trigger else { continue }
                if first == nil { first = trigger }
                if first?.selectsSameTechnique(as: trigger) == false ||
                    note.mappings.contains(where: { $0.trigger.sendsMIDI && !$0.trigger.selectsSameTechnique(as: trigger) }) {
                    incompatible = true
                }
            }
            if incompatible {
                var issue = PlaybackIssue(trackID: id, kind: "incompatible_techniques", tick: tick,
                    noteIDs: group.sorted().map { notes[$0].noteID },
                    message: "\(name) requests incompatible articulations on one channel at tick \(tick). Separate the parts or choose a shared technique.")
                for i in group {
                    let note = notes[i]
                    let triggers = [note.trigger].compactMap { $0 } + note.mappings.map(\.trigger)
                    for trigger in triggers where trigger.sendsMIDI {
                        issue.selections.insert(.init(noteID: note.noteID, kind: trigger.kind,
                                                      number: trigger.number, value: trigger.value))
                    }
                }
                conflicts.append(issue)
            }
            start = end
        }
        return conflicts
    }
}
