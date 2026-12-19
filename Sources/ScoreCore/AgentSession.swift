import Foundation
import CoreFoundation

package struct AgentTarget: Codable, Equatable, Sendable {
    package let path: String
    package let projectId: String
    package let revision: Int

    package init(_ url: URL, score: Score) {
        path = url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent).path
        projectId = score.id
        revision = score.revision
    }
}

package struct AgentDocument: Codable, Sendable {
    package let target: AgentTarget
    package let dirty: Bool
    package let changedOnDisk: Bool
    package let busy: Bool
    package let panel: String
    package let selection: Data?

    package init(target: AgentTarget, dirty: Bool, changedOnDisk: Bool, busy: Bool, panel: String, selection: Data?) {
        self.target = target
        self.dirty = dirty
        self.changedOnDisk = changedOnDisk
        self.busy = busy
        self.panel = panel
        self.selection = selection
    }
}

package enum AgentRequest: Codable, Sendable {
    case active
    case update(AgentTarget, AgentActivity)
}

package enum AgentReply: Codable, Sendable {
    case document(AgentDocument)
    case unsaved, unavailable, received, ignored, busy
}

package struct AgentActivity: Codable, Sendable {
    package enum Phase: String, Codable, Sendable {
        case working, checking, draft, saving, rendering, renderProgress, rendered, failed, clear
    }

    package let token: UUID
    package let phase: Phase
    package let message: String
    package let draft: AgentDraft?
    package let warnings: Int

    package init(_ phase: Phase, token: UUID = UUID(), message: String = "",
                 draft: AgentDraft? = nil, warnings: Int = 0) {
        self.phase = phase
        self.token = token
        self.message = message
        self.draft = draft
        self.warnings = warnings
    }

    package static func validMessage(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.count <= 160 &&
        text.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
    }
}

package enum AgentSession {
    package static var name: String {
        name(for: ProcessInfo.processInfo.environment["CANTOVELLUM_SESSION"] ?? "editor")
    }

    package static func name(for suffix: String) -> String {
        return "local.cantovellum.agent.v1.\(getuid()).\(suffix)"
    }

    package static func send(_ request: AgentRequest, to name: String = name) -> AgentReply {
        guard let port = CFMessagePortCreateRemote(nil, name as CFString),
              let data = try? JSONEncoder().encode(request), data.count <= maximumBytes else { return .unavailable }
        var result: Unmanaged<CFData>?
        let code = CFMessagePortSendRequest(port, 1, data as CFData, 0.15, 0.75,
                                            CFRunLoopMode.defaultMode.rawValue, &result)
        guard code == kCFMessagePortSuccess, let bytes = result?.takeRetainedValue() else { return .unavailable }
        return (try? JSONDecoder().decode(AgentReply.self, from: bytes as Data)) ?? .unavailable
    }

    fileprivate static let maximumBytes = 512 * 1024
}

@MainActor
package final class AgentListener {
    private final class Handler {
        let handle: @MainActor (AgentRequest) -> AgentReply
        init(_ handle: @escaping @MainActor (AgentRequest) -> AgentReply) { self.handle = handle }
    }

    private let port: CFMessagePort

    package init?(name: String = AgentSession.name, handle: @escaping @MainActor (AgentRequest) -> AgentReply) {
        let handler = Handler(handle)
        var context = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(handler).toOpaque(),
                                           retain: { _ = Unmanaged<Handler>.fromOpaque($0!).retain(); return $0 },
                                           release: { Unmanaged<Handler>.fromOpaque($0!).release() },
                                           copyDescription: nil)
        var existing = DarwinBoolean(false)
        let callback: CFMessagePortCallBack = { _, _, bytes, info in
            guard let bytes, let info, CFDataGetLength(bytes) <= AgentSession.maximumBytes,
                  let request = try? JSONDecoder().decode(AgentRequest.self, from: bytes as Data) else { return nil }
            let receiver = Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue()
            let reply = MainActor.assumeIsolated { receiver.handle(request) }
            guard let data = try? JSONEncoder().encode(reply) else { return nil }
            return .passRetained(data as CFData)
        }
        guard let local = withExtendedLifetime(handler, {
            CFMessagePortCreateLocal(nil, name as CFString, callback, &context, &existing)
        }), !existing.boolValue else { return nil }
        port = local
        CFMessagePortSetDispatchQueue(port, .main)
    }

    deinit { CFMessagePortInvalidate(port) }
}
