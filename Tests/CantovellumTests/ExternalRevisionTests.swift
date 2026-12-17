import ScoreCore
import XCTest
@testable import Cantovellum

final class ExternalRevisionTests: XCTestCase {
    @MainActor
    func testAutomaticReloadCanBeUndoneAndSaved() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".canto")
        defer { try? FileManager.default.removeItem(at: file) }
        let project = Workspace(score: .empty())
        project.edit("Name") { $0.title = "Sketch" }
        try project.persist(to: file)
        var agent = project.score
        agent.title = "Agent Edit"
        agent.tempo = 150
        agent = try ScoreStore.save(agent, to: file, expectedRevision: 1)
        project.checkForChanges()
        XCTAssertEqual(project.score, agent)
        XCTAssertEqual(project.undoName, "External Revision 2")
        XCTAssertFalse(project.isDirty)
        project.undo()
        XCTAssertTrue(project.isDirty)
        XCTAssertEqual(project.score.title, "Sketch")
        XCTAssertEqual(project.score.revision, 2)
        XCTAssertEqual(project.undoName, "Name")
        XCTAssertEqual(try ScoreStore.load(file), agent)
        project.redo()
        XCTAssertEqual(project.score, agent)
        XCTAssertFalse(project.isDirty)
        project.undo()
        try project.persist(to: file)
        XCTAssertFalse(project.isDirty)
        XCTAssertEqual(project.score.revision, 3)
        XCTAssertEqual(try ScoreStore.load(file).title, "Sketch")
    }

    @MainActor
    func testIdentityChangesAndManualReloadClearHistory() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".canto")
        defer { try? FileManager.default.removeItem(at: file) }
        let project = Workspace(score: .empty())
        project.edit("Name") { $0.title = "First" }
        try project.persist(to: file)
        let different = try ScoreStore.save(.empty(), to: file, expectedRevision: 1, allowReplacement: true)
        project.checkForChanges()
        XCTAssertEqual(project.score, different)
        XCTAssertNil(project.undoName)
        project.edit("Name") { $0.title = "Second" }
        try project.persist(to: file)
        project.reload()
        XCTAssertNil(project.undoName)
        XCTAssertFalse(project.isDirty)
    }
}

extension ExternalRevisionTests {
    @MainActor
    func testNewerRevisionDuringEachReadIsDetectedOnNextPoll() async throws {
        for action in [Workspace.DocumentRead.open, .reload, .poll] {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".canto")
            defer { try? FileManager.default.removeItem(at: file) }
            let project = Workspace(score: .empty())
            try project.persist(to: file)
            project.checkForChanges()
            let initial = project.score
            var edit = initial
            edit.title = "First edit"
            let first = try ScoreStore.save(edit, to: file, expectedRevision: initial.revision)
            let firstStamp = try XCTUnwrap(FileStamp(file))
            try project.readProject(file, for: action) { url in
                let loaded = try ScoreStore.load(url)
                var next = loaded
                next.title = "Second edit during read"
                try ScoreStore.save(next, to: url, expectedRevision: loaded.revision)
                return loaded
            }
            XCTAssertEqual(project.score, first)
            XCTAssertEqual(project.fileStamp, firstStamp)
            project.checkForChanges()
            XCTAssertEqual(project.score.title, "Second edit during read")
            XCTAssertEqual(project.score.revision, first.revision + 1)
            XCTAssertEqual(project.fileStamp, FileStamp(file))
        }
    }

    @MainActor
    func testSaveAndUnchangedPollDoNotHideSubsequentWrite() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".canto")
        defer { try? FileManager.default.removeItem(at: file) }
        let project = Workspace(score: .empty())
        try project.persist(to: file)
        XCTAssertNil(project.fileStamp)
        try project.readProject(file, for: .poll) { url in
            let loaded = try ScoreStore.load(url)
            var next = loaded
            next.title = "Changed after read"
            try ScoreStore.save(next, to: url, expectedRevision: loaded.revision)
            return loaded
        }
        XCTAssertNotEqual(project.fileStamp, FileStamp(file))
        project.checkForChanges()
        XCTAssertEqual(project.score.title, "Changed after read")
        var edit = project.score
        edit.title = "Updated after save"
        let saved = try ScoreStore.save(edit, to: file, expectedRevision: project.score.revision)
        edit.title = "Updated again"
        let latest = try ScoreStore.save(edit, to: file, expectedRevision: saved.revision)
        project.didSave(saved, to: file)
        project.checkForChanges()
        XCTAssertEqual(project.score, latest)
        try project.persist(to: file)
        project.edit("Local") { $0.title = "Unsaved" }
        project.checkForChanges()
        XCTAssertNil(project.diskWarning)
        XCTAssertEqual(project.score.title, "Unsaved")
    }

    @MainActor
    func testSameFileViaSecondPathCannotBypassConflict() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Score.canto")
        let alternate = folder.appendingPathComponent("score.canto")
        let project = Workspace(score: .empty())
        try project.persist(to: file)
        var agent = project.score
        agent.title = "External"
        let latest = try ScoreStore.save(agent, to: file, expectedRevision: project.score.revision)
        if !FileManager.default.fileExists(atPath: alternate.path) {
            try FileManager.default.linkItem(at: file, to: alternate)
        }
        project.edit("Local") { $0.title = "Local" }
        XCTAssertThrowsError(try project.persist(to: alternate))
        XCTAssertEqual(try ScoreStore.load(alternate), latest)
        XCTAssertEqual(project.score.title, "Local")
        XCTAssertTrue(project.isDirty)
    }
}
