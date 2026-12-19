import Foundation
import ScoreCore

private extension AgentReply {
    var delivered: Bool {
        if case .received = self { return true }
        return false
    }
}

final class LiveSession {
    private let original: Score
    private let target: AgentTarget
    private let token = UUID()
    private var checking = false

    init(_ score: Score, at url: URL) {
        self.original = score
        target = AgentTarget(url, score: score)
    }

    static func active(root: URL?) -> JSON {
        let unavailable: JSON = ["active": false, "ready": false, "status": "unavailable"]
        let reply = AgentSession.send(.active)
        if case .unsaved = reply, root == nil {
            return ["active": true, "ready": false, "dirty": true, "status": "unsaved"]
        }
        guard case .document(let document) = reply else { return unavailable }
        let target = document.target
        let url = URL(fileURLWithPath: target.path)
        if let root {
            guard !url.lastPathComponent.hasPrefix("."),
                  url.deletingLastPathComponent().path == root.resolvingSymlinksInPath().path
            else { return unavailable }
        }
        guard url.pathExtension.lowercased() == "canto",
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink == false else { return unavailable }
        let file = root == nil ? url.path : url.lastPathComponent
        let ready = !document.dirty && !document.changedOnDisk && !document.busy
        let status = document.changedOnDisk ? "changed" : (document.busy ? "busy" : "ready")
        var result: JSON = ["active": true, "ready": ready, "dirty": document.dirty,
                            "status": document.dirty ? "dirty" : status,
                            "file": file, "id": target.projectId, "projectId": target.projectId,
                            "revision": target.revision, "panel": document.panel]
        if ready {
            let reference: JSON = ["file": file, "projectId": target.projectId, "revision": target.revision]
            if let data = document.selection, let fields = try? JSONSerialization.jsonObject(with: data) as? JSON {
                result["selection"] = fields.merging(reference) { _, new in new }
            }
            result["reference"] = reference
        }
        return result
    }

    private func send(_ phase: AgentActivity.Phase, message: String = "", draft: AgentDraft? = nil,
                      warnings: Int = 0) -> AgentReply {
        let activity = AgentActivity(phase, token: token, message: message, draft: draft, warnings: warnings)
        return AgentSession.send(.update(target, activity))
    }

    func progress(_ arguments: JSON) throws -> JSON {
        let response: AgentReply
        if arguments["done"] as? Bool == true, arguments["message"] == nil {
            response = send(.clear)
        } else if let message = arguments["message"] as? String, arguments["done"] == nil,
                  AgentActivity.validMessage(message) {
            response = send(.working, message: message.trimmingCharacters(in: .whitespaces))
        } else {
            throw Failure("Supply a single-line message of 1 to 160 characters or done=true.")
        }
        return ["id": target.projectId, "revision": target.revision, "delivered": response.delivered]
    }

    func begin() {
        checking = send(.checking).delivered
    }

    func preview(_ candidate: Score, warnings: Int, rendering: Bool = false) -> Bool {
        guard checking else { return false }
        let draft = AgentDraft(from: original, to: candidate)
        let delivered = send(rendering ? .rendering : .draft, draft: draft, warnings: warnings).delivered
        checking = rendering && delivered
        return delivered
    }

    func saving() throws {
        switch send(.saving) {
        case .received: checking = true
        case .busy:
            throw Failure("The open document has unsaved edits or pending changes. Reconcile them before saving.",
                          code: "conflict")
        default: break
        }
    }

    func rendering() {
        checking = send(.rendering).delivered
    }

    func renderProgress(_ percent: Int) {
        if checking { checking = send(.renderProgress, message: "\(percent)%").delivered }
    }

    func saved() { checking = false }
    func rendered() {
        if checking { _ = send(.rendered) }
        checking = false
    }
    func finish() {
        if checking { _ = send(.failed) }
    }
}
