import ScoreCore
import XCTest
@testable import Cantovellum

final class PluginReviewTests: XCTestCase {
    private let instrument = Plugin(type: "aumu", subtype: "Test", manufacturer: "Fake",
                                    name: "Score label", state: Data([1, 2]), bypass: true)
    private let effect = Plugin(type: "aufx", subtype: "Test", manufacturer: "Fake", name: "Filter")

    private var file: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".canto")
    }

    @MainActor
    func testOpenAlwaysRequiresApprovalBeforePublishingReferences() async throws {
        let path = file
        defer { try? FileManager.default.removeItem(at: path) }
        let source = Score(tracks: [Track(name: "Violin", instrument: instrument, effects: [effect])])
        let saved = try ScoreStore.save(source, to: path, expectedRevision: nil)
        let w = Workspace(score: .empty())
        w.edit("Title") { $0.title = "Local draft" }
        var decision = false
        var count = 0
        w.reviewPlugins = { review in
            count += 1
            XCTAssertFalse(review.reload)
            XCTAssertEqual(review.revision, 1)
            XCTAssertEqual(review.assignments.map(\.codes), ["aumu/Test/Fake", "aufx/Test/Fake"])
            XCTAssertEqual(review.assignments.map(\.role), ["Instrument", "Insert 1"])
            XCTAssertEqual(review.assignments.first?.plugin.state, Data([1, 2]))
            return decision
        }
        XCTAssertFalse(try w.readProject(path, for: .open))
        XCTAssertNil(w.fileURL)
        XCTAssertEqual(w.score.title, "Local draft")
        XCTAssertTrue(w.isDirty)
        XCTAssertNil(w.selectedTrack?.instrument)
        XCTAssertEqual(w.undoName, "Title")
        decision = true
        XCTAssertTrue(try w.readProject(path, for: .open))
        XCTAssertEqual(w.score, saved)
        XCTAssertTrue(try w.readProject(path, for: .open))
        XCTAssertEqual(count, 3)
    }

    @MainActor
    func testAutomaticReloadHoldsChangedPresetAndReviewsExactlyOneSnapshot() async throws {
        let path = file
        defer { try? FileManager.default.removeItem(at: path) }
        let w = Workspace(score: Score(tracks: [Track(instrument: instrument)]))
        try w.persist(to: path)
        let approved = w.score
        var update = approved
        update.tracks[0].instrument?.state = Data([1, 3])
        update = try ScoreStore.save(update, to: path, expectedRevision: 1)
        w.reviewPlugins = { _ in XCTFail("Polling must not present a modal dialog."); return true }
        w.checkForChanges()
        w.checkForChanges()
        XCTAssertEqual(w.diskWarning, .plugins)
        XCTAssertEqual(w.score, approved)
        XCTAssertNil(w.undoName)
        XCTAssertFalse(w.isDirty)
        w.reviewPlugins = { _ in false }
        w.reload()
        XCTAssertEqual(w.score, approved)
        XCTAssertEqual(w.diskWarning, .plugins)
        var later = update
        later.tracks[0].instrument?.state = Data([1, 4])
        w.reviewPlugins = { review in
            XCTAssertTrue(review.reload)
            XCTAssertEqual(review.assignments.first?.plugin.state, Data([1, 3]))
            do {
                try ScoreStore.save(later, to: path, expectedRevision: 2)
            } catch {
                XCTFail(error.localizedDescription)
            }
            return true
        }
        w.reload(review: true)
        XCTAssertEqual(w.score, update)
        XCTAssertNil(w.diskWarning)
        XCTAssertEqual(w.undoName, "External Revision 2")
        w.undo()
        XCTAssertEqual(w.score.tracks, approved.tracks)
        XCTAssertTrue(w.isDirty)
        w.redo()
        XCTAssertEqual(w.score, update)
        XCTAssertFalse(w.isDirty)
        w.checkForChanges()
        XCTAssertEqual(w.score, update)
        XCTAssertEqual(w.diskWarning, .plugins)
        XCTAssertEqual(try ScoreStore.load(path).revision, 3)
    }

    @MainActor
    func testUnchangedAssignmentsCanReloadButChangesAndLocalConflictsWait() async throws {
        let path = file
        defer { try? FileManager.default.removeItem(at: path) }
        let w = Workspace(score: Score(tracks: [Track(instrument: instrument), Track()]))
        w.reviewPlugins = { _ in XCTFail("No modal dialog expected."); return false }
        try w.persist(to: path)
        var update = w.score
        update.tracks[0].notes = [Note()]
        update.tracks.reverse()
        update = try ScoreStore.save(update, to: path, expectedRevision: 1)
        w.checkForChanges()
        XCTAssertEqual(w.score, update)
        XCTAssertNil(w.diskWarning)
        var external = update
        external.tracks[0].effects = [effect]
        try ScoreStore.save(external, to: path, expectedRevision: 2)
        w.edit("Local") { $0.tempo = 120 }
        w.checkForChanges()
        XCTAssertTrue(w.isDirty)
        XCTAssertEqual(w.diskWarning, .changed)
        XCTAssertTrue(w.score.tracks[0].effects.isEmpty)
        w.undo()
        w.checkForChanges()
        XCTAssertEqual(w.diskWarning, .plugins)
        XCTAssertEqual(w.score, update)
        w.editTrack(update.tracks[0].id, "Local Add") { $0.effects.append(self.effect) }
        XCTAssertEqual(w.score.tracks[0].effects, [effect])
        XCTAssertTrue(w.replace(with: w.score.newFromEnsemble()))
        XCTAssertEqual(w.score.tracks[0].effects, [effect])
    }

    @MainActor
    func testDifferentProjectNeedsReviewEvenWithIdenticalUnits() async throws {
        let path = file
        defer { try? FileManager.default.removeItem(at: path) }
        let w = Workspace(score: Score(tracks: [Track(instrument: instrument)]))
        try w.persist(to: path)
        var other = w.score
        other.id = UUID().uuidString
        try ScoreStore.save(other, to: path, expectedRevision: 1, allowReplacement: true)
        w.checkForChanges()
        XCTAssertEqual(w.diskWarning, .plugins)
        XCTAssertNotEqual(w.score.id, other.id)
    }

    func testAssignmentsCompareComponentsStateBypassAndSlots() throws {
        let source = Score(tracks: [Track(name: "Part", instrument: instrument, effects: [effect])])
        func review(_ change: (inout Track) -> Void) -> PluginReview? {
            var incoming = source
            change(&incoming.tracks[0])
            return PluginReview(incoming, comparingTo: source, url: nil, reload: true)
        }
        XCTAssertNil(review { $0.volume = 0.5 })
        XCTAssertNil(review { $0.instrument = nil; $0.effects = [] })
        XCTAssertNotNil(review { $0.instrument?.bypass = false })
        XCTAssertNotNil(review { $0.effects[0].manufacturer = "ABCD" })
        XCTAssertNotNil(review { $0.effects[0].state = Data([1, 2]) })
        XCTAssertNotNil(review { $0.instrument?.state = nil })
        XCTAssertNotNil(review { $0.id = UUID().uuidString })
        let change = try XCTUnwrap(review { $0.effects.insert(self.instrument, at: 0) })
        XCTAssertEqual(change.assignments.map(\.insert), [1, 2])
        let label = change.assignments[0].description(installed: [instrument])
        XCTAssertTrue(label.contains("aumu/Test/Fake"))
        XCTAssertTrue(label.contains("Score label"))
        XCTAssertTrue(label.contains("Bypassed"))
    }
}
