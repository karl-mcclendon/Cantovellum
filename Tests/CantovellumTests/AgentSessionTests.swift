import ScoreCore
import XCTest
@testable import Cantovellum

final class AgentSessionTests: XCTestCase {
    private typealias Object = [String: Any]

    private func run(_ session: String, _ arguments: [String], input: Data = Data()) async throws -> Object {
        let executable = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("canto")
        let data = try await Task.detached {
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            var environment = ProcessInfo.processInfo.environment
            environment["CANTOVELLUM_SESSION"] = session
            process.environment = environment
            let output = Pipe()
            let stdin = Pipe()
            process.standardOutput = output
            process.standardError = output
            process.standardInput = stdin
            try process.run()
            try stdin.fileHandleForWriting.write(contentsOf: input)
            try stdin.fileHandleForWriting.close()
            let result = try output.fileHandleForReading.readToEnd()
            process.waitUntilExit()
            return result ?? Data()
        }.value
        let line = try XCTUnwrap(data.split(separator: 10).last, String(decoding: data, as: UTF8.self))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line)) as? Object)
    }

    private func mcp(_ session: String, root: URL, tool: String, arguments: Object = [:]) async throws -> Object {
        let requests: [Object] = [
            ["jsonrpc":"2.0", "id":1, "method":"initialize", "params":["protocolVersion":"2025-11-25"]],
            ["jsonrpc":"2.0", "method":"notifications/initialized"],
            ["jsonrpc":"2.0", "id":2, "method":"tools/call", "params":["name":tool, "arguments":arguments]]
        ]
        var input = Data()
        for request in requests {
            input.append(try JSONSerialization.data(withJSONObject: request))
            input.append(10)
        }
        let reply = try await run(session, ["mcp", "--root", root.path, "--isolated-sounds"], input: input)
        return try XCTUnwrap((reply["result"] as? Object)?["structuredContent"] as? Object)
    }

    @MainActor
    func testLiveDiscoveryDraftAndCheckpoint() async throws {
        let session = UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(session, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Study in F.canto")
        let track = Track(id: "fl", name: "Flute", program: 73, notes: [Note(id: "first", pitch: 65)])
        let workspace = Workspace(score: Score(tracks: [track]))
        let listener = try XCTUnwrap(AgentListener(name: AgentSession.name(for: session)) { request in
            workspace.handleAgentRequest(request)
        })
        defer { withExtendedLifetime(listener) {} }
        let unsaved = try await run(session, ["active"])
        XCTAssertEqual(unsaved["status"] as? String, "unsaved")
        XCTAssertNil(unsaved["reference"])
        try workspace.persist(to: url)
        workspace.checkForChanges()
        workspace.selectNote("first", trackID: track.id)
        let original = workspace.score
        let bytes = try Data(contentsOf: url)
        let active = try await run(session, ["active"])
        XCTAssertEqual(active["ready"] as? Bool, true)
        let reference = try XCTUnwrap(active["reference"] as? Object)
        XCTAssertEqual(reference["file"] as? String, url.resolvingSymlinksInPath().path)
        XCTAssertEqual(reference.count, 3)
        let pipe = try await run(session, ["read", "--reference", "-", "--compact"],
                                 input: JSONSerialization.data(withJSONObject: active))
        XCTAssertEqual(pipe["id"] as? String, original.id)
        let outside = try await mcp(session, root: root.deletingLastPathComponent(), tool: "canto_active")
        XCTAssertEqual(outside["active"] as? Bool, false)
        XCTAssertNil(outside["file"])
        XCTAssertNil(outside["id"])
        XCTAssertNil(outside["selection"])
        let inside = try await mcp(session, root: root, tool: "canto_active")
        let selection = try XCTUnwrap(inside["selection"] as? Object)
        XCTAssertEqual(selection["noteIDs"] as? [String], ["first"])
        XCTAssertEqual(selection["file"] as? String, url.lastPathComponent)
        let ref = try XCTUnwrap(inside["reference"] as? Object)
        var step = ref
        step["message"] = "Orchestrating bars 1–2"
        let progress = try await mcp(session, root: root, tool: "canto_progress", arguments: step)
        XCTAssertEqual(progress["delivered"] as? Bool, true)
        XCTAssertEqual(workspace.agentActivity?.message, "Orchestrating bars 1–2")
        let copy = root.appendingPathComponent("Other.canto")
        try bytes.write(to: copy)
        let wrong = try await run(session, ["progress", copy.path, "--revision", "1", "--message", "Ignore me"])
        XCTAssertEqual(wrong["delivered"] as? Bool, false)
        XCTAssertEqual(workspace.agentActivity?.message, "Orchestrating bars 1–2")
        let operations: [Object] = [
            ["op":"note.set", "track":"fl", "id":"first", "pitch":"A4"],
            ["op":"note.add", "track":"fl", "id":"reply", "pitch":"D5", "start":"2:1:0"],
            ["op":"cc.curve", "track":"fl", "points":[["tick":0,"value":40],["tick":1920,"value":101]]]
        ]
        var proposal = ref
        proposal["operations"] = operations
        let review = try await mcp(session, root: root, tool: "canto_analyze", arguments: proposal)
        XCTAssertEqual(review["ok"] as? Bool, true)
        XCTAssertEqual(review["delivered"] as? Bool, true)
        let draft = try XCTUnwrap(workspace.agentActivity?.draft)
        XCTAssertEqual(draft.lanes.count, 2)
        XCTAssertEqual(draft.updated, 1)
        XCTAssertEqual(draft.added, 1)
        XCTAssertEqual(draft.lanes[0].marks.filter(\.removed).map(\.pitch), [65])
        XCTAssertEqual(draft.lanes[1].marks.last?.pitch, 101)
        proposal["operations"] = [["op": "note.add", "track": "fl", "pitch": "C5", "start": 0]]
        let polyphony = try await mcp(session, root: root, tool: "canto_analyze", arguments: proposal)
        XCTAssertEqual((polyphony["warnings"] as? [Object])?.first?["code"] as? String, "multiple_voices")
        XCTAssertEqual(workspace.agentActivity?.warnings, 1)
        let batch = String(decoding: try JSONSerialization.data(withJSONObject: operations), as: UTF8.self)
        let command = ["edit", url.path, "--project-id", original.id, "--revision", "1", "--json", batch]
        let preview = try await run(session, command + ["--dry-run"])
        XCTAssertEqual(preview["ok"] as? Bool, true)
        XCTAssertEqual(preview["delivered"] as? Bool, true)
        XCTAssertEqual(workspace.agentActivity?.phase, .draft)
        XCTAssertEqual(workspace.score, original)
        XCTAssertEqual(workspace.selectedNoteIDs, ["first"])
        XCTAssertNil(workspace.undoName)
        XCTAssertFalse(workspace.isDirty)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        let render = try await run(session, ["render", url.path, root.appendingPathComponent("draft.wav").path,
                                             "--builtin", "--bars", "1-2", "--revision", "1", "--json", batch])
        XCTAssertEqual(render["ok"] as? Bool, true)
        XCTAssertEqual(render["delivered"] as? Bool, true)
        XCTAssertEqual(workspace.agentActivity?.phase, .rendered)
        XCTAssertEqual(workspace.agentActivity?.draft?.added, 1)
        let outOfRange = (0..<300).map { ["pitch": 35, "start": $0 * 40, "duration": 40] }
        proposal["operations"] = [["op": "notes.add", "track": "fl", "notes": outOfRange]]
        proposal["dryRun"] = true
        let warnings = try await mcp(session, root: root, tool: "canto_edit", arguments: proposal)
        XCTAssertEqual(warnings["ok"] as? Bool, true)
        XCTAssertEqual(warnings["delivered"] as? Bool, true)
        XCTAssertEqual(workspace.agentActivity?.warnings, 300)
        proposal["file"] = copy.lastPathComponent
        let other = try await mcp(session, root: root, tool: "canto_edit", arguments: proposal)
        XCTAssertEqual(other["ok"] as? Bool, true)
        XCTAssertEqual(other["delivered"] as? Bool, false)
        XCTAssertEqual(workspace.agentActivity?.warnings, 300)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        _ = try await run(session, ["progress", url.path, "--revision", "1", "--done"])
        XCTAssertNil(workspace.agentActivity)
        workspace.closePluginEditors = {}
        let busy = try await run(session, ["active"])
        XCTAssertEqual(busy["status"] as? String, "busy")
        XCTAssertNil(busy["reference"])
        workspace.closePluginEditors = nil
        workspace.edit("Rename") { $0.title = "Local change" }
        let dirty = try await run(session, ["active"])
        XCTAssertEqual(dirty["dirty"] as? Bool, true)
        XCTAssertNil(dirty["reference"])
        let offline = try await run(session, command + ["--dry-run"])
        XCTAssertEqual(offline["ok"] as? Bool, true)
        XCTAssertEqual(offline["delivered"] as? Bool, false)
        XCTAssertNil(workspace.agentActivity)
        let conflict = try await run(session, command)
        XCTAssertEqual((conflict["error"] as? Object)?["code"] as? String, "conflict")
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        workspace.undo()
        let commit = try await run(session, command)
        XCTAssertEqual(commit["revision"] as? Int, 2)
        XCTAssertNil(commit["delivered"])
        workspace.checkForChanges()
        XCTAssertNil(workspace.agentActivity)
        XCTAssertEqual(workspace.score.tracks[0].notes.count, 2)
        XCTAssertNotNil(workspace.visibleReview)
        workspace.undo()
        XCTAssertEqual(workspace.score.tracks, original.tracks)
    }

    @MainActor
    func testPreviewRequiresAcknowledgementOfTheDraft() async throws {
        let session = UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(session, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Preview.canto")
        _ = try ScoreStore.save(.empty(), to: url, expectedRevision: nil)
        var phases: [AgentActivity.Phase] = []
        let listener = try XCTUnwrap(AgentListener(name: AgentSession.name(for: session)) { request in
            guard case .update(_, let activity) = request else { return .ignored }
            phases.append(activity.phase)
            return activity.phase == .checking ? .received : .ignored
        })
        defer { withExtendedLifetime(listener) {} }
        let edits = #"[{"op":"score.set","tempo":95}]"#
        let preview = try await run(session, ["edit", url.path, "--revision", "1", "--dry-run", "--json", edits])
        XCTAssertEqual(preview["ok"] as? Bool, true)
        XCTAssertEqual(preview["delivered"] as? Bool, false)
        XCTAssertEqual(phases, [.checking, .draft])

        phases.removeAll()
        let render = try await mcp(session, root: root, tool: "canto_render", arguments: [
            "file": url.lastPathComponent, "revision": 1, "arrangement": ["1"], "output": "preview.wav", "builtin": true
        ])
        XCTAssertEqual(render["ok"] as? Bool, true)
        XCTAssertEqual(render["delivered"] as? Bool, false)
        XCTAssertEqual(phases, [.checking, .rendering])
    }

    @MainActor
    func testEachSketchReachesTheDraftStripThenTheSketchbook() async throws {
        let session = UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(session, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = Workspace(score: .empty())
        try workspace.persist(to: root.appendingPathComponent("Sketches.canto"))
        workspace.panel = .sketchbook
        let listener = try XCTUnwrap(AgentListener(name: AgentSession.name(for: session)) { request in
            workspace.handleAgentRequest(request)
        })
        defer { withExtendedLifetime(listener) {} }

        for (index, name) in ["Call", "Answer"].enumerated() {
            let active = try await mcp(session, root: root, tool: "canto_active")
            var edit = try XCTUnwrap(active["reference"] as? Object)
            XCTAssertEqual(edit["revision"] as? Int, index + 1)
            let pitch = 64 + index
            edit["operations"] = [["op": "motif.define", "id": name, "name": name,
                                   "notes": [["pitch": pitch, "start": 0]]]] as [Object]
            edit["dryRun"] = true
            let preview = try await mcp(session, root: root, tool: "canto_edit", arguments: edit)
            XCTAssertEqual(preview["ok"] as? Bool, true)
            XCTAssertEqual(preview["delivered"] as? Bool, true)
            let draft = try XCTUnwrap(workspace.agentActivity?.draft)
            XCTAssertEqual(draft.lanes.map(\.name), [name])
            XCTAssertEqual(draft.lanes.first?.marks.first?.pitch, pitch)
            XCTAssertEqual(workspace.score.motifs.count, index)

            edit["dryRun"] = nil
            let saved = try await mcp(session, root: root, tool: "canto_edit", arguments: edit)
            XCTAssertEqual(saved["revision"] as? Int, index + 2)
            XCTAssertNil(saved["delivered"])
            workspace.checkForChanges()
            XCTAssertEqual(workspace.score.motifs.count, index + 1)
            workspace.openSketch(name)
            XCTAssertEqual(workspace.pianoEditor?.score.tracks.first?.notes.first?.pitch, pitch)
        }
    }

    @MainActor
    func testDraftLifecycleAndLaneBounds() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".canto")
        defer { try? FileManager.default.removeItem(at: url) }
        let workspace = Workspace(score: Score(tracks: [Track(id: "solo", controls: [Control()])]))
        try workspace.persist(to: url)
        let target = AgentTarget(url, score: workspace.score)
        let token = UUID()
        var candidate = workspace.score
        candidate.tracks[0].controls = []
        candidate.tracks[0].notes = (0..<300).map { Note(pitch: 50 + $0 % 24, start: $0 * 48, duration: 48) }
        let draft = AgentDraft(from: workspace.score, to: candidate)
        XCTAssertTrue(draft.isValid)
        XCTAssertEqual(draft.added, 300)
        XCTAssertEqual(draft.lanes[0].marks.count, 128)
        XCTAssertEqual(draft.lanes.last?.marks.first?.removed, true)
        func send(_ update: AgentActivity) {
            _ = workspace.handleAgentRequest(.update(target, update))
        }
        send(AgentActivity(.checking, token: token))
        send(AgentActivity(.rendering, token: token, draft: draft, warnings: 300))
        send(AgentActivity(.renderProgress, token: token, message: "43%"))
        XCTAssertEqual(workspace.agentActivity?.warnings, 300)
        XCTAssertEqual(workspace.agentActivity?.draft?.added, 300)
        send(AgentActivity(.rendered))
        XCTAssertEqual(workspace.agentActivity?.message, "43%")
        send(AgentActivity(.rendered, token: token))
        XCTAssertEqual(workspace.agentActivity?.phase, .rendered)
        workspace.clearAgentActivity()
        send(AgentActivity(.rendered, token: token))
        XCTAssertNil(workspace.agentActivity)
        send(AgentActivity(.working, message: "Checking parts"))
        workspace.edit("Name") { $0.title = "A different name" }
        XCTAssertNil(workspace.agentActivity)
    }
}
