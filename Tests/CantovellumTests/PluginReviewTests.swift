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
    func testOpenAndReopenSkipReviewForUnknownInstrumentsAndInsertsWithoutLibrary() async throws {
        let path = file
        let url = path.appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: path) }
        var enabled = instrument
        enabled.bypass = false
        var violin = Track(name: "Violin", program: 40, effects: [effect])
        try violin.applySound(SoundPreset(name: "Solo violin", program: 40, revision: 1, instrument: enabled))
        let source = Score(tracks: [violin, Track(instrument: instrument)])
        let saved = try ScoreStore.save(source, to: path, expectedRevision: nil)
        let w = Workspace(score: .empty(), sounds: SoundStore { try SoundLibrary.load(from: url) })
        w.reviewPlugins = { _ in XCTFail("Opening a score must not prompt for Audio Units."); return false }
        w.seek(to: 480)
        w.togglePlayback()
        XCTAssertTrue(w.isLoading)
        XCTAssertTrue(try w.readProject(path, for: .open))
        XCTAssertEqual(w.score, saved)
        XCTAssertEqual(w.fileURL, path)
        XCTAssertFalse(w.isLoading)
        XCTAssertFalse(w.isPlaying)
        XCTAssertEqual(w.playhead, 0)
        XCTAssertTrue(try w.readProject(path, for: .open))
        XCTAssertEqual(w.score, saved)
        XCTAssertFalse(w.isDirty)
        XCTAssertNil(w.diskWarning)
    }

    @MainActor
    func testAutomaticReloadChecksCurrentLibraryPatchButExplicitOpenAcceptsEarlierVersion() async throws {
        let path = file
        let url = path.appendingPathExtension("json")
        defer {
            try? FileManager.default.removeItem(at: path)
            try? FileManager.default.removeItem(at: url)
        }
        let w = Workspace(score: .empty(), sounds: SoundStore { try SoundLibrary.load(from: url) })
        w.reviewPlugins = { _ in XCTFail("Unexpected review during open or polling."); return false }
        var writer = SoundLibrary(url: url)
        var plugin = instrument
        plugin.bypass = false
        let first = try writer.save(SoundPreset(name: "Solo violin", program: 40, instrument: plugin))
        var violin = Track(program: 40)
        try violin.applySound(first)
        violin.instrument?.name = "Score-specific label"
        let source = Score(tracks: [violin, Track(program: 41, instrument: instrument)])
        let saved = try ScoreStore.save(source, to: path, expectedRevision: nil)
        XCTAssertTrue(try w.readProject(path, for: .open))
        XCTAssertEqual(w.score, saved)

        var updated = first
        updated.instrument?.state = Data([1, 3])
        let second = try writer.save(updated)
        var next = saved
        try next.tracks[0].applySound(second)
        next = try ScoreStore.save(next, to: path, expectedRevision: saved.revision)
        w.checkForChanges()
        XCTAssertEqual(w.score, next)
        XCTAssertNil(w.diskWarning)
        XCTAssertFalse(w.isDirty)

        let reverted = try ScoreStore.save(saved, to: path, expectedRevision: next.revision)
        w.checkForChanges()
        XCTAssertEqual(w.diskWarning, .plugins)
        XCTAssertEqual(w.score, next)
        XCTAssertTrue(try w.readProject(path, for: .open))
        XCTAssertEqual(w.score, reverted)
        XCTAssertNil(w.diskWarning)
    }

    @MainActor
    func testDecliningReloadOfUnrecognizedInstrumentsAndInsertsPreservesLocalDraft() async throws {
        let path = file
        let url = path.appendingPathExtension("json")
        defer {
            try? FileManager.default.removeItem(at: path)
            try? FileManager.default.removeItem(at: url)
        }
        var library = SoundLibrary(url: url)
        let saved = try library.save(SoundPreset(name: "Solo violin", program: 40, instrument: instrument))
        var altered = Track(program: 40)
        try altered.applySound(saved)
        altered.instrument?.state = Data([1, 3])
        var enabled = instrument
        enabled.bypass = false
        var other = instrument
        other.manufacturer = "Else"
        let w = Workspace(score: .empty(), sounds: SoundStore { try SoundLibrary.load(from: url) })
        try w.persist(to: path)
        var external = w.score
        external.tracks = [Track(instrument: instrument, effects: [effect, instrument]), altered,
                           Track(instrument: enabled), Track(instrument: other)]
        try ScoreStore.save(external, to: path, expectedRevision: 1)
        w.edit("Title") { $0.title = "Local draft" }
        let draft = w.score
        var reviews = [PluginReview]()
        w.reviewPlugins = { reviews.append($0); return false }
        XCTAssertFalse(try w.readProject(path, for: .poll))
        XCTAssertEqual(w.diskWarning, .changed)
        XCTAssertTrue(reviews.isEmpty)
        XCTAssertFalse(try w.readProject(path, for: .reload))
        XCTAssertEqual(reviews.count, 1)
        let review = try XCTUnwrap(reviews.first)
        XCTAssertEqual(review.revision, 2)
        let changes = review.assignments
        XCTAssertEqual(changes.map(\.track), [1, 1, 2, 3, 4])
        XCTAssertEqual(changes.map(\.role), ["Insert 1", "Insert 2", "Instrument", "Instrument", "Instrument"])
        XCTAssertEqual(changes.map(\.plugin), [effect, instrument, try XCTUnwrap(altered.instrument), enabled, other])
        XCTAssertEqual(w.diskWarning, .plugins)
        XCTAssertEqual(w.score, draft)
        XCTAssertTrue(w.isDirty)
        XCTAssertEqual(w.undoName, "Title")
    }

    @MainActor
    func testReloadDoesNotTrustCachedPatchesFromMissingOrUnreadableLibrary() async throws {
        let path = file
        let url = path.appendingPathExtension("json")
        defer {
            try? FileManager.default.removeItem(at: path)
            try? FileManager.default.removeItem(at: url)
        }
        var library = SoundLibrary(url: url)
        try library.save(SoundPreset(name: "Solo violin", program: 40, instrument: instrument))
        let w = Workspace(score: .empty(), sounds: SoundStore { try SoundLibrary.load(from: url) })
        try w.persist(to: path)
        var external = w.score
        external.tracks = [Track(instrument: instrument)]
        let saved = try ScoreStore.save(external, to: path, expectedRevision: 1)
        var prompts = 0
        w.reviewPlugins = { _ in prompts += 1; return false }
        try FileManager.default.removeItem(at: url)
        XCTAssertFalse(try w.readProject(path, for: .reload))
        try Data("invalid".utf8).write(to: url, options: .atomic)
        XCTAssertFalse(try w.readProject(path, for: .reload))
        XCTAssertTrue(try w.readProject(path, for: .open))
        XCTAssertEqual(w.score, saved)
        XCTAssertEqual(prompts, 2)
    }

    @MainActor
    func testAutomaticReloadHoldsChangedPresetAndReviewsExactlyOneSnapshot() async throws {
        let path = file
        defer { try? FileManager.default.removeItem(at: path) }
        let w = Workspace(score: Score(tracks: [Track(instrument: instrument)]), sounds: SoundStore { SoundLibrary() })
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
            XCTAssertEqual(review.assignments.map(\.codes), ["aumu/Test/Fake"])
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
        let w = Workspace(score: Score(tracks: [Track(instrument: instrument), Track()]), sounds: SoundStore { SoundLibrary() })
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
        let w = Workspace(score: Score(tracks: [Track(instrument: instrument)]), sounds: SoundStore { SoundLibrary() })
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
            return PluginReview(incoming, comparingTo: source, url: nil)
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
