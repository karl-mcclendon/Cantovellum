import ScoreCore
import XCTest

final class SymbolicLinkTests: XCTestCase {
    func testSaveRejectsIntactAndDanglingSymbolicLinks() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: directory) }
        let score = directory.appendingPathComponent("score.canto")
        let link = directory.appendingPathComponent("link.canto")
        let saved = try ScoreStore.save(.empty(), to: score, expectedRevision: nil)
        try files.createSymbolicLink(atPath: link.path, withDestinationPath: score.lastPathComponent)
        XCTAssertEqual(try ScoreStore.load(link), saved)
        var edit = saved
        edit.title = "Modified"
        for replacement in [false, true] {
            XCTAssertThrowsError(try ScoreStore.save(edit, to: link, expectedRevision: saved.revision,
                                                     allowReplacement: replacement)) { error in
                XCTAssertTrue(error.localizedDescription.contains("symbolic link"))
                XCTAssertTrue(error.localizedDescription.contains("original"))
            }
            XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: link.path), score.lastPathComponent)
            XCTAssertEqual(try ScoreStore.load(score), saved)
        }
        try files.removeItem(at: score)
        XCTAssertThrowsError(try ScoreStore.save(edit, to: link, expectedRevision: nil))
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: link.path), score.lastPathComponent)
        XCTAssertFalse(files.fileExists(atPath: score.path))
    }
}
