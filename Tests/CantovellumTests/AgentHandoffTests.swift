import AppKit
import ScoreCore
import XCTest
@testable import Cantovellum

final class AgentHandoffTests: XCTestCase {
    private typealias Object = [String: Any]

    private func call(_ root: URL, _ tools: [(String, Object)]) throws -> [Object] {
        let child = Process()
        child.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("canto")
        child.arguments = ["mcp", "--root", root.path, "--isolated-sounds"]
        let input = Pipe(), output = Pipe()
        child.standardInput = input
        child.standardOutput = output
        var lines: [Object] = [
            ["jsonrpc": "2.0", "id": 0, "method": "initialize", "params": ["protocolVersion": "2025-11-25"]],
            ["jsonrpc": "2.0", "method": "notifications/initialized"]
        ]
        for (index, tool) in tools.enumerated() {
            let params: Object = ["name": tool.0, "arguments": tool.1]
            lines.append(["jsonrpc": "2.0", "id": index + 1, "method": "tools/call", "params": params])
        }
        var payload = Data()
        for line in lines {
            payload.append(try JSONSerialization.data(withJSONObject: line))
            payload.append(10)
        }
        try child.run()
        try input.fileHandleForWriting.write(contentsOf: payload)
        try input.fileHandleForWriting.close()
        let data = try XCTUnwrap(output.fileHandleForReading.readToEnd())
        child.waitUntilExit()
        XCTAssertEqual(child.terminationStatus, 0)
        var replies = data.split(separator: 10).dropFirst().makeIterator()
        return try tools.indices.map { index in
            let line = try XCTUnwrap(replies.next())
            let message = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line)) as? Object)
            XCTAssertEqual(message["id"] as? Int, index + 1)
            let result = try XCTUnwrap(message["result"] as? Object)
            return try XCTUnwrap(result["structuredContent"] as? Object)
        }
    }

    @MainActor
    func testComposerReferencesDriveAgentRevisionAndReload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("The Return.canto")
        let sketch = Motif(id: "home", name: "Mara", notes: [Note(id: "a", pitch: 69), Note(id: "b", pitch: 46)],
                           text: "A over B♭.", bassNoteIDs: ["b"])
        let spot = Spot(id: "look", name: "Recognition", text: "Wait.", tick: 22560, seconds: 47, motifID: sketch.id)
        let viola = Track(id: "vla", program: 41, notes: [Note(id: "arrival", pitch: 69, start: 22560, duration: 960)])
        let use = Passage(motifID: sketch.id, spotID: spot.id, trackID: viola.id, noteIDs: ["arrival"])
        let score = Score(tempo: 60, tracks: [viola], motifs: [sketch], brief: "Delay the bass.", spots: [spot], passages: [use])
        let w = Workspace(score: score)
        try w.persist(to: file)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func reference(selection: Bool = false) throws -> Object {
            w.copyReference(selection: selection, to: board)
            let json = try XCTUnwrap(board.string(forType: .string)?.split(separator: "\n").last)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? Object)
        }
        w.openSpot(spot.id)
        XCTAssertEqual(w.panel, .spotting)
        let cue = try reference()
        XCTAssertEqual(cue["spot"] as? String, spot.id)
        XCTAssertNil(cue["track"])
        w.panel = .score
        XCTAssertTrue(w.showsSpotMarkers)
        let cursor = try reference()
        XCTAssertNil(cursor["spot"])
        w.selectNote("arrival", trackID: viola.id)
        w.panel = .pianoRoll
        XCTAssertTrue(w.showsSpotMarkers)
        XCTAssertEqual(try reference()["noteIDs"] as? [String], ["arrival"])
        w.panel = .spotting
        XCTAssertEqual(try reference()["spot"] as? String, spot.id)
        let passage = try reference(selection: true)
        XCTAssertNil(passage["spot"])
        w.panel = .brief
        let brief = try reference()
        w.openSketch(sketch.id)
        let piano = try XCTUnwrap(w.pianoEditor)
        piano.selectNote("b", trackID: "bass")
        let bass = try reference()
        let reads = try call(root, [cue, cursor, passage, brief, bass].map { ("canto_read", $0) })
        XCTAssertTrue(reads.allSatisfy { $0["compact"] as? Bool == true })
        let scores = try reads.map { try XCTUnwrap($0["score"] as? Object) }
        XCTAssertEqual((scores[0]["spots"] as? [Object])?.first?["elapsedSeconds"] as? Double, 47)
        XCTAssertEqual(reads[1]["tick"] as? Int, 22560)
        XCTAssertEqual(reads[2]["noteIDs"] as? [String], ["arrival"])
        XCTAssertEqual(reads[2]["start"] as? Int, 21120)
        XCTAssertEqual(reads[2]["end"] as? Int, 24960)
        XCTAssertEqual(scores[3]["brief"] as? String, score.brief)
        XCTAssertEqual(reads[4]["noteIDs"] as? [String], ["b"])
        let note = try XCTUnwrap((reads[4]["noteIDs"] as? [String])?.first)
        let operations: [Object] = [
            ["op": "motif.note.set", "motif": sketch.id, "id": note, "pitch": "D3"],
            ["op": "spot.set", "id": spot.id, "text": "Enter with the A."]
        ]
        let edit: Object = ["file": file.lastPathComponent, "projectId": try XCTUnwrap(reads[4]["id"] as? String),
                            "revision": try XCTUnwrap(reads[4]["revision"] as? Int), "operations": operations]
        var preview = edit
        preview["dryRun"] = true
        let replies = try call(root, [("canto_edit", preview), ("canto_edit", edit), ("canto_read", cue)])
        XCTAssertEqual(replies[0]["revision"] as? Int, 1)
        XCTAssertEqual(replies[1]["revision"] as? Int, 2)
        XCTAssertEqual((replies.last?["error"] as? Object)?["code"] as? String, "conflict")
        w.checkForChanges()
        XCTAssertEqual(w.revisionReview?.changedSketchIDs, [sketch.id])
        XCTAssertEqual(w.revisionReview?.changedSpotIDs, [spot.id])
        XCTAssertEqual(w.pianoEditor?.score.tracks.last?.notes.first?.pitch, 50)
        XCTAssertEqual(w.score.tracks, score.tracks)
        XCTAssertEqual(w.score.passages, score.passages)
        w.panel = .spotting
        XCTAssertEqual(w.selectedSpot?.id, spot.id)
        XCTAssertEqual(w.selectedSpot?.text, "Enter with the A.")
        XCTAssertEqual(try reference()["revision"] as? Int, 2)
        XCTAssertNotNil(w.visibleReview)
        XCTAssertFalse(w.isDirty)
    }
}
