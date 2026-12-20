import ScoreCore
import XCTest
@testable import Cantovellum
@testable import Orchestra

final class RevisionPlaybackTests: XCTestCase {
    private func original() -> Score {
        let note = Note(id: "a", pitch: 45, start: 3840, duration: 480)
        let track = Track(id: "part", name: "Bass", program: 43, clef: .bass, notes: [note])
        let sketch = Motif(id: "sketch", name: "Arrival", notes: [Note(id: "low", pitch: 45, duration: 480)],
                           text: "Alone", bassNoteIDs: ["low"])
        return Score(revision: 1, tempo: 120, bars: 12, tracks: [track], motifs: [sketch], loopEnabled: true)
    }

    @MainActor
    func testComparisonIsBoundedRestoresPlayheadAndLeavesBothScoresAlone() async throws {
        let old = original()
        var new = old
        new.tracks[0].notes[0].start = 6720
        new.revision = 2
        let conductor = Conductor(beforePreparing: { _ in }, output: {})
        defer { conductor.reset() }
        let w = Workspace(score: old, conductor: conductor)
        w.seek(to: 3360)
        XCTAssertTrue(w.replace(with: new, action: .poll))
        let review = try XCTUnwrap(w.visibleReview)
        XCTAssertEqual(review.summary, "Bass moved from 00:04 to 00:07")
        XCTAssertEqual(review.barRanges(in: new), [2..<4])
        let focus = try XCTUnwrap(review.initialExcerpt)
        for source in [old, new] {
            let excerpt = try XCTUnwrap(focus.audio(in: source, at: w.returnPosition))
            XCTAssertEqual(excerpt.ticks, 1920..<9120)
            w.listen(to: excerpt.score, from: excerpt.ticks.lowerBound, to: excerpt.ticks.upperBound, revision: true)
            XCTAssertEqual(w.returnPosition, 3360)
            XCTAssertTrue(w.comparingRevision)
            XCTAssertEqual(w.transportScore.tracks, source.tracks)
            XCTAssertFalse(w.transportScore.loopEnabled)
            XCTAssertEqual(w.score, new)
            XCTAssertFalse(w.isDirty)
        }
        w.stopPreview()
        XCTAssertEqual(w.playhead, 3360)
        XCTAssertFalse(w.comparingRevision)
        XCTAssertEqual(w.transportScore, new)
        XCTAssertEqual(review.previous, old)
        XCTAssertEqual(review.current, new)
    }

    @MainActor
    func testDocumentUndoRestoresPianoStepPositionWithoutMovingScorePlayhead() async throws {
        let w = Workspace(score: original())
        w.seek(to: 3360)
        w.openSketch("sketch")
        let piano = try XCTUnwrap(w.pianoEditor)
        piano.selectTrack("bass")
        piano.seek(to: 120)
        piano.placeCaret(at: 480)
        piano.duration = 480
        piano.setStepSource(.keyboard)
        piano.enterStep([48: 80])
        let written = try XCTUnwrap(piano.selectedNotes.first)
        XCTAssertEqual(piano.playhead, 120)
        w.undo()
        XCTAssertEqual(piano.playhead, 120)
        XCTAssertEqual(piano.entryTick, 480)
        XCTAssertEqual(piano.selectedTrackID, "bass")
        XCTAssertEqual(w.playhead, 3360)
        XCTAssertFalse(w.isDirty)
        w.redo()
        XCTAssertEqual(piano.entryTick, 960)
        XCTAssertEqual(piano.playhead, 120)
        XCTAssertEqual(piano.selectedNotes, [written])
        piano.deleteSelection()
        XCTAssertTrue(piano.selectedNotes.isEmpty)
        w.undo()
        XCTAssertEqual(piano.selectedNotes, [written])
        XCTAssertEqual(w.playhead, 3360)
    }

    @MainActor
    func testRevealingChangedBarsSelectsTheAffectedPartInPianoRoll() async throws {
        var original = original()
        original.tracks.insert(Track(id: "other"), at: 0)
        let w = Workspace(score: original)
        w.panel = .pianoRoll
        var agent = original
        agent.revision += 1
        agent.tracks[1].notes[0].start += 480
        agent.tracks[0].notes.append(Note(id: "late", pitch: 51, start: 17000, duration: 240))
        XCTAssertTrue(w.replace(with: agent, action: .poll))
        let review = try XCTUnwrap(w.visibleReview)
        XCTAssertEqual(review.changedRanges.count, 2)
        w.revealRevision(try XCTUnwrap(review.changedRanges.first))
        XCTAssertEqual(w.panel, .pianoRoll)
        XCTAssertEqual(w.selectedTrackID, "part")
        XCTAssertEqual(w.selectedNoteIDs, ["a"])
        XCTAssertEqual(w.playhead, 3840)
        w.revealRevision(try XCTUnwrap(review.changedRanges.last))
        XCTAssertEqual(w.selectedTrackID, "other")
        XCTAssertEqual(w.selectedNoteIDs, ["late"])
        XCTAssertEqual(w.playhead, 17000)
        XCTAssertFalse(w.isDirty)
    }

    @MainActor
    func testRevealingRemovedPartFromSpottingClearsUnrelatedNoteSelection() async throws {
        var before = original()
        before.spots = [Spot(id: "cut", name: "Cut", tick: 3840)]
        before.tracks.append(Track(id: "kept", notes: [Note(id: "held", pitch: 65, duration: 480)]))
        let w = Workspace(score: before)
        w.selectNote("held", trackID: "kept")
        w.openSpot("cut")
        var after = before
        after.tracks.removeFirst()
        after.revision += 1
        XCTAssertTrue(w.replace(with: after, action: .poll))
        XCTAssertEqual(w.panel, .spotting)
        XCTAssertEqual(w.selectedSpot?.id, "cut")
        XCTAssertEqual(w.selectedNoteIDs, ["held"])
        w.revealRevision(try XCTUnwrap(w.visibleReview?.changedRanges.first))
        XCTAssertEqual(w.panel, .score)
        XCTAssertTrue(w.selectedNoteIDs.isEmpty)
        XCTAssertEqual(w.playhead, 3840)
    }

    @MainActor
    func testReviewCanOnlyUndoOrRedoTheExternalRevision() async throws {
        let original = original()
        var agent = original
        agent.revision += 1
        agent.brief = "Delayed entrance"
        let w = Workspace(score: original)
        XCTAssertTrue(w.replace(with: agent, action: .poll))
        XCTAssertNotNil(w.visibleReview)
        XCTAssertNil(w.visibleReview?.initialExcerpt)
        w.editText("Edit Brief", key: "brief") { $0.brief += "." }
        w.editText("Edit Brief", key: "brief") { $0.brief += " Keep it quiet." }
        XCTAssertNil(w.visibleReview)
        w.undo()
        XCTAssertEqual(w.score, agent)
        XCTAssertNotNil(w.visibleReview)
        w.undo()
        XCTAssertNotNil(w.visibleReview)
        XCTAssertTrue(w.isDirty)
        XCTAssertEqual(w.score.brief, original.brief)
        w.redo()
        XCTAssertNotNil(w.visibleReview)
        XCTAssertEqual(w.score, agent)
        w.editText("Edit Brief", key: "brief") { $0.brief = "Change" }
        XCTAssertNil(w.visibleReview)
        w.undo()
        w.undo()
        w.editText("Edit Brief", key: "brief") { $0.brief = "New direction" }
        XCTAssertNil(w.visibleReview)
        XCTAssertNil(w.redoName)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".canto")
        defer { try? FileManager.default.removeItem(at: file) }
        try w.persist(to: file)
        XCTAssertNil(w.revisionReview)
    }

    func testSketchChangesPlayOnlyPianoForThePhraseLength() throws {
        let before = original()
        var revised = before
        revised.motifs[0].notes[0].pitch = 47
        let review = RevisionReview(previous: before, current: revised)
        let focus = try XCTUnwrap(review.initialExcerpt)
        XCTAssertEqual(focus, .piano("sketch"))
        for source in [before, revised] {
            let excerpt = try XCTUnwrap(focus.audio(in: source, at: 5400))
            XCTAssertEqual(excerpt.score.tracks.count, 2)
            XCTAssertTrue(excerpt.score.tracks.allSatisfy { $0.program == 0 && $0.instrument == nil })
            XCTAssertEqual(excerpt.score.tracks[1].notes, source.motifs[0].notes)
            XCTAssertEqual(excerpt.ticks, 0..<480)
        }
        revised.motifs = []
        XCTAssertNil(focus.audio(in: revised, at: 0))
        revised = before
        revised.motifs[0].text = "Delay the entrance"
        XCTAssertNil(RevisionReview(previous: before, current: revised).initialExcerpt)
    }

    func testMixAndSectionPreviewsClampAtScoreEdges() throws {
        let before = original()
        var after = before
        after.tracks[0].volume = 0.35
        let review = RevisionReview(previous: before, current: after)
        XCTAssertEqual(review.initialExcerpt, .mix)
        let end = after.lengthTicks
        XCTAssertEqual(RevisionExcerpt.mix.audio(in: after, at: end - 480)?.ticks, (end - 480)..<end)
        XCTAssertEqual(RevisionExcerpt.mix.audio(in: after, at: end)?.ticks, 0..<(after.ticksPerBar * 4))
        XCTAssertEqual(RevisionExcerpt.passage(0..<480).audio(in: after, at: 0)?.ticks, 0..<2400)
        XCTAssertNil(RevisionExcerpt.passage(40000..<40200).audio(in: after, at: 0))
    }
}
