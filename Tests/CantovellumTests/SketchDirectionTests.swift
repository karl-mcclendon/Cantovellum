import ScoreCore
import XCTest
@testable import Cantovellum

final class SketchDirectionTests: XCTestCase {
    private func document() -> Score {
        let sketch = Motif(id: "mara", name: "Mara", notes: [Note(id: "high", pitch: 64, duration: 480)],
                           text: "Wait for the breath.", length: 1920)
        let spot = Spot(id: "door", name: "Door opens", tick: 1920, motifID: sketch.id)
        let track = Track(id: "vla", name: "Viola", program: 41, notes: [Note(id: "low", pitch: 55)])
        return Score(tempo: 120, bars: 8, tracks: [track], motifs: [sketch], spots: [spot])
    }

    @MainActor
    func testOnlyApplyCommitsAndUndoKeepsPianoSelectionAndParts() async throws {
        let original = document()
        let w = Workspace(score: original)
        w.openSketch("mara")
        let piano = try XCTUnwrap(w.pianoEditor)
        piano.selectNote("high", trackID: piano.score.tracks[0].id)
        w.editSketchDirection()
        var draft = try XCTUnwrap(w.sketchDirection)
        XCTAssertNil(draft.scope)
        XCTAssertFalse(w.canPresentSheet)
        draft.scope = .global
        draft.defaults = .init(prominence: .subtle, fidelity: .inspiration, recurrence: .occasional)
        draft.add(.init(startBar: 2, endBar: 4, values: .init(fidelity: .faithful)))
        draft.add(.init(spotID: "door"))
        draft.values.prominence = .dominant
        XCTAssertNil(w.undoName)
        XCTAssertEqual(w.score, original)
        w.sketchDirection = nil
        w.editSketchDirection()
        XCTAssertNil(w.sketchDirection?.intent)
        XCTAssertTrue(w.applySketchDirection(draft))
        w.sketchDirection = nil
        var expected = original
        expected.motifs[0].intent = draft.intent
        XCTAssertEqual(w.score, expected)
        XCTAssertEqual(w.undoName, "Change Sketch Direction")
        XCTAssertTrue(piano === w.pianoEditor)
        XCTAssertEqual(piano.selectedNoteIDs, ["high"])
        w.undo()
        XCTAssertEqual(w.score, original)
        XCTAssertNil(w.undoName)
        w.redo()
        XCTAssertEqual(w.score, expected)
        XCTAssertEqual(piano.selectedNoteIDs, ["high"])
        XCTAssertFalse(w.applySketchDirection(draft))
        try w.score.validate()
    }

    @MainActor
    func testDraftDefersFileReplacementAndAgentEditsUntilDismissed() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".canto")
        defer { try? FileManager.default.removeItem(at: url) }
        let w = Workspace(score: document())
        try w.persist(to: url)
        let original = w.score
        w.openSketch("mara")
        w.editSketchDirection()
        let target = AgentTarget(url, score: w.score)
        guard case .document(let active) = w.handleAgentRequest(.active) else { return XCTFail() }
        XCTAssertTrue(active.busy)
        XCTAssertNil(active.selection)
        guard case .busy = w.handleAgentRequest(.update(target, AgentActivity(.saving))) else { return XCTFail() }
        XCTAssertFalse(w.prepareToReplace())
        var changed = w.score
        changed.motifs[0].intent = .init(scope: .global)
        let saved = try ScoreStore.save(changed, to: url, expectedRevision: changed.revision)
        w.checkForChanges()
        XCTAssertEqual(w.score, original)
        w.sketchDirection = nil
        w.checkForChanges()
        XCTAssertEqual(w.score, saved)
        guard case .document(let reloaded) = w.handleAgentRequest(.active) else { return XCTFail() }
        XCTAssertFalse(reloaded.busy)
    }

    @MainActor
    func testRemovingLastLocationKeepsLocalUntilExplicitlyCleared() async throws {
        let w = Workspace(score: document())
        w.openSketch("mara")
        var draft = SketchDirectionDraft(w.score.motifs[0], in: w.score)
        draft.add(.init(spotID: "door", values: .init(prominence: .featured)))
        XCTAssertEqual(draft.scope, .local)
        draft.locations[0].withhold = true
        XCTAssertEqual(draft.intent?.locations.first?.values, .init())
        draft.locations[0].withhold = false
        XCTAssertEqual(draft.intent?.locations.first?.values.prominence, .featured)
        XCTAssertTrue(w.applySketchDirection(draft))
        let before = w.score
        w.confirmSpotDirectionsRemoval = { spot, count in
            XCTAssertEqual(spot.id, "door")
            XCTAssertEqual(count, 1)
            return false
        }
        w.requestSpotDeletion("door")
        XCTAssertEqual(w.score, before)
        w.confirmSpotDirectionsRemoval = { _, _ in true }
        w.requestSpotDeletion("door")
        XCTAssertEqual(w.selectedSketch?.intent, SketchIntent(scope: .local))
        XCTAssertTrue(w.score.sketchGuidance(for: w.score.motifs[0]).first?.contains("Ask where") == true)
        w.undo()
        XCTAssertEqual(w.score, before)
        var current = SketchDirectionDraft(w.score.motifs[0], in: w.score)
        current.selected = 0
        current.removeLocation()
        XCTAssertEqual(current.intent, .init(scope: .local))
        current.scope = nil
        XCTAssertTrue(w.applySketchDirection(current))
        XCTAssertNil(w.selectedSketch?.intent)
        XCTAssertEqual(w.score.spots, before.spots)
    }

    @MainActor
    func testRejectsInvalidLocationsAndStaleDirectionWithoutChangingMusic() async throws {
        let original = document()
        let w = Workspace(score: original)
        w.openSketch("mara")
        var draft = SketchDirectionDraft(original.motifs[0], in: original)
        draft.add(.init(startBar: 2, endBar: 3))
        for target in [SketchIntent.Location(startBar: 3, endBar: 5),
                       .init(startBar: 4, endBar: 9), .init(spotID: "missing"),
                       .init(spotID: "door", values: .init(recurrence: .continuous))] {
            draft.add(target)
            XCTAssertNotNil(draft.problem(in: w.score))
            XCTAssertFalse(w.applySketchDirection(draft))
            draft.removeLocation()
        }
        XCTAssertEqual(w.score, original)
        XCTAssertNil(w.undoName)
        w.edit("Change direction") { $0.motifs[0].intent = .init(scope: .global) }
        XCTAssertFalse(w.applySketchDirection(draft))
        XCTAssertEqual(w.selectedSketch?.intent, SketchIntent(scope: .global))
        w.undo()
        XCTAssertEqual(w.score, original)
    }

    func testNewRangeStartsAtAnUnusedBarNearThePlayhead() {
        let score = document()
        var draft = SketchDirectionDraft(score.motifs[0], in: score)
        let middle = 3 * score.ticksPerBar
        XCTAssertEqual(draft.availableBar(near: middle, in: score), 4)
        draft.add(.init(startBar: 5, endBar: 6))
        draft.add(.init(startBar: 3, endBar: 4))
        XCTAssertEqual(draft.availableBar(near: middle, in: score), 7)
        draft.add(.init(startBar: 7, endBar: 8))
        XCTAssertEqual(draft.availableBar(near: middle, in: score), 1)
        draft.add(.init(startBar: 1, endBar: 2))
        XCTAssertNil(draft.availableBar(near: middle, in: score))
    }
}
