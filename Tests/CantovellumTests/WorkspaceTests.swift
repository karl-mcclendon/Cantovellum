import XCTest
import Orchestra
import ScoreCore
@testable import Cantovellum

final class WorkspaceTests: XCTestCase {
    @MainActor
    func testEnablingTheIntroAtRestRewindsAndUndoRestoresPosition() async {
        let score = Score(loopStart: 480, loopEnd: 1920, loopEnabled: true)
        let workspace = Workspace(score: score, sounds: SoundStore { SoundLibrary() })
        workspace.seek(to: 480)
        workspace.toggleLoopIntro()
        XCTAssertTrue(workspace.score.loopIntro)
        XCTAssertEqual(workspace.playhead, 0)
        workspace.undo()
        XCTAssertEqual(workspace.score, score)
        XCTAssertEqual(workspace.playhead, 480)
        workspace.redo()
        XCTAssertTrue(workspace.score.loopIntro)
        XCTAssertEqual(workspace.playhead, 0)
        workspace.toggleLoop()
        XCTAssertFalse(workspace.canPlayIntro)
        workspace.toggleLoop()
        XCTAssertTrue(workspace.score.loopIntro)
    }

    @MainActor
    private func hornWorkspace(_ notes: [Note]) throws -> Workspace {
        let normal = ArticulationMapping(written: .normal, technique: "Long", trigger: .init(kind: .keyswitch, number: 0))
        var sound = SoundPreset(name: "Horn", program: 60, instrument: Plugin(), mappings: [normal])
        try sound.upsertTechnique(PatchTechnique(id: "flutter", name: "Long Flutter", trigger: .init(kind: .keyswitch, number: 2)))
        var part = Track(name: "Horn", program: 60, notes: notes)
        try part.applySound(sound)
        return Workspace(score: Score(tracks: [part]), sounds: SoundStore { SoundLibrary() })
    }

    @MainActor
    func testMultiNoteWrittenMarksToggleIndependentlyFromOverrides() async throws {
        let first = Note(pitch: 60, articulation: .trillMinorSecond, playbackTechnique: "flutter")
        let next = Note(pitch: 62, start: 480, articulation: .accent)
        let workspace = try hornWorkspace([first, next])
        defer { workspace.conductor.stop() }
        workspace.selectedNoteIDs = [first.id, next.id]
        let original = workspace.score
        XCTAssertEqual(workspace.selectedNotes.commonMarks, [])
        workspace.togglePaletteMark(.trillMinorSecond)
        XCTAssertEqual(workspace.selectedNotes.commonMarks, [.trillMinorSecond])
        XCTAssertEqual(workspace.selectedNotes.map(\.marks), [[.trillMinorSecond], [.trillMinorSecond, .accent]])
        workspace.toggleWrittenMark(.trillMinorSecond)
        XCTAssertEqual(workspace.selectedNotes.map(\.marks), [[], [.accent]])
        workspace.togglePaletteMark(.normal)
        XCTAssertEqual(workspace.selectedNotes.commonMarks, [.normal])
        XCTAssertEqual(workspace.selectedNotes.map(\.playbackTechnique), ["flutter", nil])
        workspace.undo()
        workspace.undo()
        workspace.undo()
        XCTAssertEqual(workspace.score, original)
    }

    @MainActor
    func testArticulationChangesOnlySelectedAttacksAndPreservesMarkings() async throws {
        var first = Note(pitch: 60, tieToNext: true)
        first.marks = [.tenuto, .accent]
        let continuation = Note(pitch: 60, start: 480)
        let next = Note(pitch: 62, start: 960, articulation: .staccato)
        let other = Note(pitch: 65, start: 1440)
        let workspace = try hornWorkspace([first, continuation, next, other])
        let original = workspace.score
        workspace.selectedNoteIDs = [continuation.id]
        XCTAssertNil(workspace.setPlaybackTechnique("flutter"))
        XCTAssertNil(workspace.undoName)
        workspace.selectedNoteIDs = [first.id, continuation.id, next.id]
        XCTAssertEqual(workspace.setPlaybackTechnique("flutter")?.id, first.id)
        var expected = original
        let flutter = try XCTUnwrap(expected.tracks[0].currentSound.playableTechnique(id: "flutter"))
        expected.tracks[0].notes[0].setPlaybackTechnique(flutter)
        expected.tracks[0].notes[2].setPlaybackTechnique(flutter)
        XCTAssertEqual(workspace.score, expected)
        workspace.undo()
        XCTAssertEqual(workspace.score, original)
        workspace.redo()
        XCTAssertEqual(workspace.score, expected)
        XCTAssertNotNil(workspace.setPlaybackTechnique(nil))
        XCTAssertEqual(workspace.score, original)
    }

    @MainActor
    func testArticulationRefusesConflictingSwitchesAndAllowsClearingMissingSelection() async throws {
        let lower = Note(pitch: 60, start: 2400)
        let upper = Note(pitch: 64, start: 2400)
        let workspace = try hornWorkspace([lower, upper])
        let original = workspace.score
        workspace.selectedNoteIDs = [lower.id]
        XCTAssertNil(workspace.setPlaybackTechnique("unknown"))
        XCTAssertNil(workspace.setPlaybackTechnique("flutter"))
        XCTAssertEqual(workspace.score, original)
        XCTAssertNil(workspace.undoName)
        let issue = try XCTUnwrap(workspace.playbackIssue)
        XCTAssertTrue(issue.message(in: original).contains("Bar 2, beat 2"))
        XCTAssertEqual(workspace.selectedNoteIDs, [lower.id])
        workspace.selectPlaybackNotes(workspace.affectedNotes(for: issue), on: issue.trackID)
        XCTAssertNil(workspace.playbackIssue)
        XCTAssertEqual(workspace.selectedNoteIDs, [lower.id, upper.id])
        XCTAssertEqual(workspace.entryTick, 2400)
        XCTAssertNotNil(workspace.setPlaybackTechnique("flutter"))
        XCTAssertEqual(workspace.selectedNotes.map(\.playbackTechnique), ["flutter", "flutter"])
        XCTAssertTrue(workspace.useSound(.builtIn(program: 60), on: workspace.selectedTrackID))
        XCTAssertEqual(workspace.selectedNotes.map(\.playbackTechnique), ["flutter", "flutter"])
        XCTAssertNotNil(workspace.setPlaybackTechnique(nil))
        XCTAssertEqual(workspace.selectedNotes, [lower, upper])
    }

    @MainActor
    func testArticulationTieControllerAndWrittenRuleShowTheSameAttack() async throws {
        let first = Note(pitch: 62, start: 1920, tieToNext: true, playbackTechnique: "flutter")
        let middle = Note(pitch: 62, start: 2400, tieToNext: true)
        let last = Note(pitch: 62, start: 2880, articulation: .staccato)
        let workspace = try hornWorkspace([first, middle, last])
        let part = try XCTUnwrap(workspace.selectedTrack)
        workspace.selectNote(last.id, trackID: part.id)
        XCTAssertNil(workspace.setPlaybackTechnique("flutter"))
        XCTAssertNil(workspace.undoName)
        workspace.editSound(mark: .staccato)
        let controller = try XCTUnwrap(workspace.soundEditor?.note)
        XCTAssertEqual(controller.id, first.id)
        XCTAssertEqual(workspace.score.noteLocation(controller), "D4 · bar 2, beat 1")
        XCTAssertTrue(part.playbackSummary(for: controller, using: part.currentSound).contains("Long Flutter"))
        workspace.soundEditor = nil
        workspace.selectPlaybackNotes([try XCTUnwrap(part.articulationControllerIDs[last.id])], on: part.id)
        XCTAssertEqual(workspace.selectedNoteIDs, [first.id])
        XCTAssertNotNil(workspace.setPlaybackTechnique(nil))
        XCTAssertNil(workspace.selectedTrack?.notes.first?.playbackTechniqueName)
        XCTAssertEqual(workspace.selectedTrack?.notes.last, last)
    }

    @MainActor
    func testTieRejectsNewlyHiddenOverrideAndAllowsRepairingLegacyTies() async throws {
        var first = Note(pitch: 62, start: 1920)
        let second = Note(pitch: 62, start: 2400, playbackTechnique: "flutter")
        let workspace = try hornWorkspace([first, second])
        workspace.selectedNoteIDs = [first.id]
        workspace.toggleTie()
        let issue = try XCTUnwrap(workspace.playbackIssue)
        XCTAssertEqual(issue.noteIDs, [second.id])
        XCTAssertTrue(issue.message.contains("D4 · bar 2, beat 1"))
        XCTAssertFalse(try XCTUnwrap(workspace.selectedTrack?.notes.first).tieToNext)
        XCTAssertNil(workspace.undoName)
        workspace.selectPlaybackNotes(workspace.affectedNotes(for: issue), on: issue.trackID)
        XCTAssertNotNil(workspace.setPlaybackTechnique(nil))
        workspace.selectedNoteIDs = [first.id]
        workspace.toggleTie()
        XCTAssertTrue(try XCTUnwrap(workspace.selectedTrack?.notes.first).tieToNext)
        first.tieToNext = true
        let legacy = try hornWorkspace([first, second])
        legacy.selectedNoteIDs = [second.id]
        legacy.editSelectedNotes("Set Velocity") { $0.velocity = 70 }
        XCTAssertEqual(legacy.selectedNotes.first?.velocity, 70)
        legacy.editSelectedNotes("Clear Inactive Override") { $0.setPlaybackTechnique(nil) }
        XCTAssertNil(legacy.selectedNotes.first?.playbackTechnique)
        XCTAssertNil(legacy.playbackIssue)
    }

    @MainActor
    func testChangingSoundOffersNamedFallbackOrClearInOneUndo() async throws {
        let note = Note(pitch: 62, start: 2400, articulation: .staccato, playbackTechnique: "flutter")
        let workspace = try hornWorkspace([note])
        let original = workspace.score
        let part = original.tracks[0]
        let next = SoundPreset.builtIn(program: part.program)
        workspace.showPartSettings(part.id)
        workspace.editSound(trackID: part.id)
        XCTAssertNil(workspace.properties)
        let editor = try XCTUnwrap(workspace.soundEditor)
        XCTAssertEqual(editor.track, part)
        XCTAssertEqual(OverrideImpact.groups(part: editor.track, target: next).map(\.id), ["flutter"])
        XCTAssertEqual(workspace.score, original)
        XCTAssertNil(workspace.undoName)
        XCTAssertTrue(try workspace.applySound(next, on: part))
        workspace.soundEditor = nil
        let changed = try XCTUnwrap(workspace.selectedTrack)
        let retained = try XCTUnwrap(changed.notes.first)
        XCTAssertEqual(retained.playbackTechniqueName, "Long Flutter")
        let summary = changed.playbackSummary(for: retained, using: next)
        XCTAssertTrue(summary.contains("Long Flutter unavailable"))
        XCTAssertTrue(summary.contains("Shorten note"))
        XCTAssertEqual(changed.playbackPlan.first?.requestedTechnique, "flutter")
        XCTAssertNil(changed.playbackPlan.first?.playbackTechnique)
        workspace.undo()
        XCTAssertEqual(workspace.score, original)
        XCTAssertTrue(try workspace.applySound(next, on: part, replacements: ["flutter": nil]))
        XCTAssertNil(workspace.selectedTrack?.notes.first?.playbackTechnique)
        XCTAssertNil(workspace.selectedTrack?.notes.first?.playbackTechniqueName)
        XCTAssertEqual(workspace.selectedTrack?.notes.first?.marks, [.staccato])
        workspace.undo()
        XCTAssertEqual(workspace.score, original)
    }

    @MainActor
    func testRestoringASoundWithConflictingOverridesOffersTheWholeChord() async throws {
        let first = Note(pitch: 60, start: 2400, playbackTechnique: "flutter", playbackTechniqueName: "Long Flutter")
        let second = Note(pitch: 64, start: 2400)
        let track = Track(program: 60, notes: [first, second])
        let workspace = Workspace(score: Score(tracks: [track]), sounds: SoundStore { SoundLibrary() })
        let setup = try hornWorkspace([])
        let target = try XCTUnwrap(setup.selectedTrack?.currentSound)
        workspace.sounds.trust(try XCTUnwrap(target.instrument))
        XCTAssertFalse(workspace.useSound(target, on: track.id))
        let issue = try XCTUnwrap(workspace.playbackIssue)
        XCTAssertEqual(workspace.selectedTrack, track)
        XCTAssertNil(workspace.undoName)
        XCTAssertEqual(workspace.affectedNotes(for: issue), [first.id, second.id])
        workspace.selectPlaybackNotes(workspace.affectedNotes(for: issue), on: issue.trackID)
        XCTAssertNotNil(workspace.setPlaybackTechnique(nil))
        XCTAssertTrue(workspace.useSound(target, on: track.id))
        XCTAssertEqual(workspace.selectedTrack?.currentSound, target)
    }

    @MainActor
    func testSoundReassignmentValidatesTheWholeEditAndKeepsOtherVersionsPinned() async throws {
        let note = Note(pitch: 62, start: 2400, articulation: .staccato, playbackTechnique: "flutter")
        let source = try hornWorkspace([note])
        var part = try XCTUnwrap(source.selectedTrack)
        var sound = part.currentSound
        sound.revision = 1
        try part.applySound(sound)
        var other = part
        other.id = UUID().uuidString
        other.notes[0].id = UUID().uuidString
        var clear = part
        clear.id = UUID().uuidString
        clear.notes[0].id = UUID().uuidString
        try sound.removeTechnique(id: "flutter")
        var missing = part
        missing.id = UUID().uuidString
        missing.notes[0].id = UUID().uuidString
        try missing.applySound(sound)
        let workspace = Workspace(score: Score(tracks: [part, other, missing, clear]), sounds: SoundStore { SoundLibrary() })
        let original = workspace.score
        try sound.upsertTechnique(.init(id: "short", name: "Short", trigger: .init(kind: .keyswitch, number: 3)))
        sound.revision = 2
        workspace.showPartSettings(part.id)
        XCTAssertEqual(workspace.properties, .part)
        workspace.editSound(trackID: part.id)
        XCTAssertNil(workspace.properties)
        let editor = try XCTUnwrap(workspace.soundEditor)
        XCTAssertEqual(editor.track, part)
        let actions = SoundEditorActions(isGlobal: editor.isGlobal, part: editor.track, base: sound, draft: sound,
                                         isSaved: true, invalid: false, hasReplacements: false)
        XCTAssertEqual(actions.primary, .review)
        XCTAssertEqual(workspace.score, original)
        workspace.soundEditor = nil
        XCTAssertThrowsError(try workspace.updateSoundVersion(sound, parts: [clear, part],
            byPart: [clear.id: ["flutter": nil], part.id: ["flutter": "missing"]]))
        XCTAssertEqual(workspace.score, original)
        XCTAssertNil(workspace.undoName)
        XCTAssertTrue(try workspace.updateSoundVersion(sound, parts: [part, missing, clear],
            byPart: [part.id: ["flutter": "short"], missing.id: ["flutter": nil], clear.id: ["flutter": nil]]))
        let changed = try XCTUnwrap(workspace.selectedTrack)
        XCTAssertEqual(changed.notes.first?.playbackTechniqueName, "Short")
        XCTAssertEqual(changed.playbackPlan.first?.playbackTechnique, "short")
        XCTAssertEqual(changed.notes.first?.marks, [.staccato])
        XCTAssertEqual(changed.currentSound.revision, 2)
        XCTAssertEqual(workspace.score.tracks[1], other)
        XCTAssertEqual(workspace.score.tracks[2].currentSound.revision, 2)
        XCTAssertEqual(workspace.score.tracks[2].notes, missing.notes)
        XCTAssertEqual(workspace.score.tracks[3].currentSound.revision, 2)
        XCTAssertNil(workspace.score.tracks[3].notes.first?.playbackTechnique)
        XCTAssertNil(workspace.score.tracks[3].notes.first?.playbackTechniqueName)
        workspace.undo()
        XCTAssertEqual(workspace.score, original)
        workspace.redo()
        XCTAssertEqual(workspace.selectedTrack, changed)
        XCTAssertThrowsError(try workspace.applySound(sound, on: part, replacements: ["flutter": nil]))
    }

    @MainActor
    func testArticulationRepairsOneChordAtATimeWithoutMovingTheConflict() async throws {
        let first = Note(pitch: 60, playbackTechnique: "flutter")
        let upper = Note(pitch: 64)
        let second = Note(pitch: 62, start: 480, playbackTechnique: "flutter")
        let last = Note(pitch: 65, start: 480)
        let workspace = try hornWorkspace([first, upper, second, last])
        XCTAssertEqual(workspace.selectedTrack?.playbackConflicts.count, 2)
        workspace.selectedNoteIDs = [first.id]
        XCTAssertNotNil(workspace.setPlaybackTechnique(nil))
        XCTAssertEqual(workspace.selectedTrack?.playbackConflicts.count, 1)
        let partial = workspace.score
        workspace.selectedNoteIDs = [upper.id, last.id]
        XCTAssertNil(workspace.setPlaybackTechnique("flutter"))
        XCTAssertEqual(workspace.score, partial)
        workspace.selectedNoteIDs = [last.id]
        XCTAssertNotNil(workspace.setPlaybackTechnique("flutter"))
        XCTAssertEqual(workspace.selectedTrack?.playbackConflicts, [])
        workspace.undo()
        XCTAssertEqual(workspace.score, partial)
    }

    @MainActor
    func testSelectionTransactions() async throws {
        let bass = Track(name: "Bass", notes: [Note(pitch: 44, start: 60), Note(pitch: 48, start: 540)])
        let score = Score(tracks: [Track(), bass])
        let w = Workspace(score: score)
        w.selectNote(bass.notes[0].id, trackID: bass.id)
        w.selectNote(bass.notes[1].id, trackID: bass.id, extending: true)
        XCTAssertEqual(w.selectedTrack, bass)
        XCTAssertEqual(w.selectedNotes.count, 2)
        w.moveSelectedNotes(ticks: -240, semitones: 0)
        XCTAssertEqual(w.selectedNotes.map(\.start), [0, 480])
        w.deleteSelection()
        XCTAssertTrue(w.selectedNotes.isEmpty)
        XCTAssertEqual(w.selectedTrack?.notes, [])
        w.undo()
        XCTAssertEqual(w.selectedNotes.map(\.start), [0, 480])
        w.undo()
        XCTAssertEqual(w.score, score)
        XCTAssertFalse(w.isDirty)
        w.redo()
        XCTAssertEqual(w.selectedNotes.map(\.start), [0, 480])
        w.selectTrack(score.tracks[0].id)
        XCTAssertTrue(w.selectedNoteIDs.isEmpty)
    }

    @MainActor
    func testDuplicationAndBounds() async throws {
        let note = Note(start: 240, duration: 480)
        let track = Track(notes: [note])
        let w = Workspace(score: Score(bars: 1, tracks: [track]))
        w.selectNote(note.id, trackID: track.id)
        w.duplicateSelection()
        XCTAssertEqual(w.selectedNotes.first?.start, 720)
        XCTAssertNotEqual(w.selectedNotes.first?.id, note.id)
        w.loopSelection()
        XCTAssertEqual(w.score.loopStart, 720)
        XCTAssertEqual(w.score.loopEnd, 1200)
        XCTAssertEqual(w.playhead, 720)
        w.insert([note], at: 1800)
        XCTAssertEqual(w.selectedTrack?.notes.count, 2)
        w.moveSelectedNotes(ticks: 2000, semitones: 0)
        XCTAssertEqual(w.selectedNotes.first?.start, 1440)
        try w.score.validate()
    }

    @MainActor
    func testSaveUndoAndConflict() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("test.canto")
        let w = Workspace(score: .empty())
        w.edit("Change Title") { $0.title = "Original" }
        try w.persist(to: url)
        XCTAssertFalse(w.isDirty)
        w.undo()
        XCTAssertEqual(w.score.revision, 1)
        XCTAssertTrue(w.isDirty)
        w.redo()
        XCTAssertFalse(w.isDirty)
        var external = w.score
        external.title = "Agent"
        external = try ScoreStore.save(external, to: url, expectedRevision: 1)
        w.checkForChanges()
        XCTAssertEqual(w.score, external)
        XCTAssertFalse(w.isDirty)
        XCTAssertEqual(w.undoName, "External Revision 2")
        w.edit("Change Title") { $0.title = "Local" }
        external.tempo = 150
        external = try ScoreStore.save(external, to: url, expectedRevision: 2)
        w.checkForChanges()
        XCTAssertNotNil(w.diskWarning)
        XCTAssertEqual(w.score.title, "Local")
        XCTAssertThrowsError(try w.persist(to: url))
        XCTAssertEqual(try ScoreStore.load(url), external)
        let copy = dir.appendingPathComponent("copy.canto")
        try w.persist(to: copy)
        XCTAssertEqual(w.score.title, "Local")
        XCTAssertEqual(w.score.revision, 1)
        XCTAssertFalse(w.isDirty)
        XCTAssertEqual(try ScoreStore.load(url), external)
    }
}
