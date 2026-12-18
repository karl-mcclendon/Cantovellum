import Foundation
@testable import Orchestra
import ScoreCore
import XCTest

final class PatchTechniquePlaybackTests: XCTestCase {
    private func horn(_ notes: [Note]) throws -> Track {
        var sound = SoundPreset(name: "Horn", program: 60, instrument: Plugin(), mappings: [
            .init(written: .normal, technique: "Long", trigger: .init(kind: .keyswitch, number: 1)),
            .init(written: .staccato, technique: "Short", trigger: .init(kind: .keyswitch, number: 2))
        ])
        try sound.upsertTechnique(.init(id: "muted", name: "Muted", trigger: .init(kind: .keyswitch, number: 9, leadTicks: 24)))
        var part = Track(program: 60, notes: notes)
        try part.applySound(sound)
        return part
    }

    private func performance(_ part: Track, start: Int = 0) throws -> Performance {
        try Performance([part], range: start..<1920, time: MusicalTime(Score(tempo: 120), cycling: false))
    }

    func testOverrideSupersedesSwitchAndRepetitionButKeepsMarksAndDynamics() throws {
        var note = Note(start: 480, velocity: 76, playbackTechnique: "muted")
        note.marks = [.staccato, .tremolo, .accent]
        let part = try horn([Note(), note, Note(start: 960)])
        let plan = part.playbackPlan
        XCTAssertEqual(plan.compactMap { $0.trigger?.number }, [1, 9, 1])
        XCTAssertEqual(plan[1].marks, note.marks)
        XCTAssertEqual(plan[1].playbackTechnique, "muted")
        XCTAssertTrue(plan[1].mappings.isEmpty)
        XCTAssertFalse(plan[1].repeatTremolo)
        XCTAssertEqual(plan[1].duration, 480)
        XCTAssertEqual(plan[1].velocity, 94)
        XCTAssertTrue(part.playbackConflicts.isEmpty)
        let events = try performance(part).events.filter { $0.status == 0x90 }
        XCTAssertEqual(events.filter(\.generated).map(\.key), [1, 9, 1])
        XCTAssertEqual(events.filter(\.generated).map(\.frame), [0, 22_800, 48_000])
        XCTAssertEqual(events.filter { !$0.generated }.count, 3)
        XCTAssertEqual(try performance(part, start: 600).events.first?.key, 9)
        XCTAssertEqual(AUHost.preparationNotes(for: part).compactMap { $0.trigger?.number }, [1, 9])
    }

    func testOverrideAuditionUsesOnlyTheMiddleAttackAndFirstAttackOfTies() throws {
        let head = Note(tieToNext: true, playbackTechnique: "muted")
        let part = try horn([head, Note(start: 480, articulation: .staccato)])
        let score = Score(tracks: [part])
        let preview = Audition.passage(part, articulation: .normal, pitch: 60, in: score, at: 0, playbackTechnique: "muted")
        XCTAssertEqual(preview.tracks[0].playbackPlan.compactMap { $0.trigger?.number }, [1, 9, 1])
        XCTAssertEqual(part.articulationTargets(part.notes), [part.notes[0]])
        XCTAssertEqual(part.notes[0].playbackTechniqueName, "Muted")
        XCTAssertTrue(part.articulationTargets([part.notes[1]]).isEmpty)
        XCTAssertEqual(part.playbackPlan.map(\.duration), [960])
        XCTAssertEqual(part.playbackPlan.first?.trigger?.number, 9)
        XCTAssertEqual(Audition.note(head, on: part, in: score).tracks[0].playbackPlan, part.playbackPlan)
        let tail = Audition.note(part.notes[1], on: part, in: score).tracks[0].playbackPlan
        XCTAssertEqual(tail.first?.trigger?.number, 9)
        XCTAssertEqual(tail.first?.start, 480)
        XCTAssertEqual(tail.first?.duration, 480)
        XCTAssertEqual(score.tracks[0], part)
    }

    func testAbsentAndUnverifiedOverridesFollowTheWrittenPart() throws {
        let original = try horn([Note(articulation: .staccato, playbackTechnique: "muted")])
        var other = original
        other.notes[0].playbackTechnique = "absent"
        let fallback = try XCTUnwrap(other.playbackPlan.first)
        XCTAssertEqual(fallback.requestedTechnique, "absent")
        XCTAssertNil(fallback.playbackTechnique)
        XCTAssertEqual(fallback.trigger?.number, 2)

        var changed = original
        changed.instrument?.state = Data([0, 1])
        var bypassed = original
        bypassed.instrument?.bypass = true
        for part in [changed, bypassed] {
            XCTAssertNil(part.currentSound.playableTechnique(id: "muted"))
            XCTAssertEqual(part.playbackPlan.first?.requestedTechnique, "muted")
            XCTAssertNil(part.playbackPlan.first?.playbackTechnique)
            XCTAssertNil(part.playbackPlan.first?.trigger)
            XCTAssertEqual(part.playbackPlan.first?.duration, 192)
        }
    }

    func testIncompatibleChordAndReservedPitchBlockDirectSwitches() throws {
        let lead = Note(pitch: 60, playbackTechnique: "muted")
        let chord = try horn([lead, Note(pitch: 64)])
        XCTAssertEqual(chord.playbackIssues(in: chord.playbackPlan).map(\.kind), ["incompatible_techniques"])
        XCTAssertThrowsError(try performance(chord))
        let collision = try horn([lead, Note(pitch: 9, start: 480)])
        XCTAssertEqual(collision.playbackIssues(in: collision.playbackPlan).map(\.kind), ["keyswitch_pitch"])
        XCTAssertThrowsError(try performance(collision))
    }

    func testRangeExcludesEarlierAndLaterConflictsFromPlansSwitchesAndPreparation() throws {
        let part = try horn([
            Note(pitch: 60, playbackTechnique: "muted"), Note(pitch: 64),
            Note(pitch: 9, start: 480), Note(id: "inside", start: 720, articulation: .staccato),
            Note(pitch: 60, start: 960, playbackTechnique: "muted"), Note(pitch: 64, start: 960)
        ])
        XCTAssertEqual(part.playbackIssues.map(\.tick), [0, 480, 960])
        let range = 480..<960
        let plan = part.playbackPlan(in: range)
        XCTAssertEqual(plan.map(\.pitch), [9, 60])
        XCTAssertTrue(part.playbackIssues(in: plan, range: range).isEmpty)
        XCTAssertEqual(AUHost.preparationNotes(for: part, in: range).map(\.noteID), ["inside"])
        let time = MusicalTime(Score(tempo: 120, loopStart: 480, loopEnd: 960), cycling: true)
        let events = try Performance([part], range: range, time: time).events.filter { $0.status == 0x90 }
        XCTAssertEqual(events.filter(\.generated).map(\.key), [1, 2])
        XCTAssertEqual(events.filter { !$0.generated }.map(\.key), [9, 60])
    }

    func testCycleRestartsTiedOverridesAndReportsOnlyTheControllingNote() throws {
        var part = try horn([
            Note(id: "head", start: 1440, tieToNext: true, playbackTechnique: "muted"),
            Note(id: "tail", start: 1920),
            Note(id: "other", pitch: 64, start: 1920)
        ])
        let range = 1920..<3840
        let time = MusicalTime(Score(tempo: 120, loopStart: 1920, loopEnd: 3840), cycling: true)
        XCTAssertTrue(part.playbackIssues.isEmpty)
        XCTAssertThrowsError(try Performance([part], range: range, time: time)) { error in
            let issue = error as? PlaybackIssue
            XCTAssertEqual(issue?.noteIDs, ["head", "other"])
            XCTAssertEqual(issue?.tick, range.lowerBound)
        }
        part.notes.removeLast()
        XCTAssertEqual(AUHost.preparationNotes(for: part, in: range).map(\.noteID), ["head"])
        let performance = try Performance([part], range: range, time: time)
        let events = performance.preparing(performance).events
        XCTAssertEqual(events.filter { $0.generated && $0.status == 0x90 }.map(\.frame), [-1200, 94_800])
        XCTAssertEqual(events.filter { !$0.generated }.map(\.frame), [0, 24_000])
    }

    func testSeekDoesNotReviveAnOverrideCutOffByAnEarlierReattack() throws {
        let part = try horn([
            Note(pitch: 60, duration: 1440, playbackTechnique: "muted"),
            Note(pitch: 60, start: 240, duration: 120), Note(pitch: 64, start: 480)
        ])
        XCTAssertEqual(part.playbackPlan(in: 480..<960).map(\.pitch), [64])
        XCTAssertEqual(AUHost.preparationNotes(for: part, in: 480..<960).map(\.pitch), [64])
        XCTAssertEqual(try performance(part, start: 480).events.filter { !$0.generated }.map(\.key), [64, 64])
    }

    func testEditsCanRepairAnExistingScoreIncrementallyButCannotMoveTheConflict() throws {
        let part = try horn([
            Note(id: "early", playbackTechnique: "muted"), Note(pitch: 64),
            Note(id: "lower", start: 1680, playbackTechnique: "muted"), Note(id: "upper", pitch: 64, start: 1680)
        ])
        let score = Score(numerator: 6, denominator: 8, tracks: [part])
        var edited = score
        edited.tracks[0].name = "Horn I"
        edited.tracks[0].notes[0].playbackTechnique = nil
        XCTAssertTrue(edited.newPlaybackIssues(comparedTo: score).isEmpty)
        let remaining = try XCTUnwrap(edited.playbackIssues.first)
        XCTAssertEqual(remaining.trackID, part.id)
        XCTAssertEqual(remaining.noteIDs, ["lower", "upper"])
        XCTAssertEqual(remaining.bar(in: edited), 2)
        XCTAssertEqual(remaining.beat(in: edited), 2)
        XCTAssertTrue(remaining.message(in: edited).contains("Bar 2, beat 2"))
        edited.tracks[0].notes[2].start += 240
        edited.tracks[0].notes[3].start += 240
        XCTAssertEqual(edited.newPlaybackIssues(comparedTo: score).map(\.tick), [1920])
    }

    func testEffectiveOverrideNameFollowsResolvedTechniqueThenSavedLabel() throws {
        var part = try horn([Note(articulation: .staccato, playbackTechnique: "muted")])
        let active = part.currentSound.playback(for: part.notes[0])
        XCTAssertEqual(active.requestedTechniqueName, "Muted")
        XCTAssertEqual(active.playbackTechnique, "muted")
        XCTAssertTrue(active.mappings.isEmpty)
        try part.applySound(.builtIn(program: 60))
        let fallback = try XCTUnwrap(part.playbackPlan.first)
        XCTAssertEqual(fallback.requestedTechniqueName, "Muted")
        XCTAssertNil(fallback.playbackTechnique)
        XCTAssertEqual(fallback.mappings.map(\.written), [.staccato])
    }

    func testChangingAnExistingConflictChecksActualSwitchesButAllowsRemovingNotes() throws {
        let part = try horn([Note(playbackTechnique: "muted"), Note(pitch: 64), Note(pitch: 67)])
        var edited = part
        edited.notes[1].articulation = .staccato
        XCTAssertEqual(edited.newPlaybackIssues(comparedTo: part).map(\.kind), ["incompatible_techniques"])
        var remapped = part
        var sound = part.currentSound
        sound.mappings[0].trigger.number = 7
        try remapped.applySound(sound)
        XCTAssertEqual(remapped.newPlaybackIssues(comparedTo: part).map(\.kind), ["incompatible_techniques"])
        edited.notes.remove(at: 1)
        edited.notes.reverse()
        XCTAssertEqual(edited.playbackIssues.count, 1)
        XCTAssertTrue(edited.newPlaybackIssues(comparedTo: part).isEmpty)
    }

    func testControllerOverrideResetsAndRejectsConflictingAutomation() throws {
        var sound = SoundPreset(name: "Horns", program: 60, instrument: Plugin(), mappings: [
            .init(written: .normal, technique: "Open", trigger: .init(kind: .controller, number: 21, value: 0))
        ])
        try sound.upsertTechnique(.init(id: "muted", name: "Muted", trigger: .init(kind: .controller, number: 21, value: 127)))
        var part = Track(program: 60, notes: [Note(playbackTechnique: "muted"), Note(start: 480)])
        try part.applySound(sound)
        let switches = try performance(part).events.filter(\.generated)
        XCTAssertEqual(switches.map(\.value), [127, 0])
        part.controls = [Control(number: 21)]
        XCTAssertEqual(part.playbackIssues(in: part.playbackPlan).map(\.kind), ["controller_overlap"])
    }

    func testUnassignedSwitchRequiresCompatibleNormalAndDoesNotReserveOldNotes() throws {
        var sound = SoundPreset(name: "Horns", program: 60, instrument: Plugin())
        let item = PatchTechnique(id: "muted", name: "Muted", trigger: .init(kind: .keyswitch, number: 9))
        try sound.upsertTechnique(item)
        var part = Track(program: 60, notes: [Note(articulation: .staccato, playbackTechnique: item.id)])
        for reset in [SoundTrigger(), SoundTrigger(kind: .controller, number: 21), SoundTrigger(kind: .unverified)] {
            sound.setMapping(.init(written: .normal, technique: "Open", trigger: reset))
            XCTAssertNil(sound.playableTechnique(id: item.id))
            try part.applySound(sound)
            XCTAssertNil(part.playbackPlan.first?.playbackTechnique)
            XCTAssertEqual(part.playbackPlan.first?.duration, 192)
        }
        sound.setMapping(.init(written: .normal, technique: "Open", trigger: .init(kind: .keyswitch, number: 1)))
        try part.applySound(sound)
        XCTAssertEqual(sound.playableTechnique(id: item.id), item)
        XCTAssertEqual(part.playbackPlan.first?.trigger?.number, 9)
        part.notes = [Note(pitch: 9)]
        XCTAssertEqual(part.playbackPlan.first?.trigger?.number, 1)
        XCTAssertTrue(part.playbackConflicts.isEmpty)
    }

    func testOptionalOverrideIsPortableAndValidatedEvenWithoutAnInstrument() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var note = Note(articulation: .accent)
        let legacy = try JSONEncoder().encode(note)
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("playbackTechnique"))
        XCTAssertEqual(try JSONDecoder().decode(Note.self, from: legacy), note)
        note.playbackTechnique = "muted"
        var score = Score(tracks: [Track(notes: [note])])
        let saved = try ScoreStore.save(score, to: file, expectedRevision: nil)
        XCTAssertEqual(saved.schemaVersion, 2)
        XCTAssertEqual(try ScoreStore.load(file).tracks[0].notes, [note])
        for id in [" ", "bad\nvalue", String(repeating: "a", count: 129)] {
            score.tracks[0].notes[0].playbackTechnique = id
            XCTAssertThrowsError(try score.validate())
        }
    }
}
