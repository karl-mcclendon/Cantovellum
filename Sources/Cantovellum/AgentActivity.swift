import Foundation
import ScoreCore

extension Workspace {
    func handleAgentRequest(_ request: AgentRequest) -> AgentReply {
        guard let fileURL else { return .unsaved }
        let target = AgentTarget(fileURL, score: score)
        let changed: Bool
        if diskWarning != nil {
            changed = true
        } else if let fileStamp {
            changed = fileStamp != FileStamp(fileURL)
        } else {
            changed = (try? ScoreStore.load(fileURL)).map(matchesBaseline) != true
        }
        let busy = closePluginEditors != nil || sketchDirection != nil
        switch request {
        case .active:
            let selection = isDirty || changed || busy ? nil : referenceData()?.1
            return .document(AgentDocument(target: target, dirty: isDirty, changedOnDisk: changed,
                                           busy: busy, panel: panel.rawValue, selection: selection))
        case .update(let requested, let activity):
            guard requested.path == target.path else { return .ignored }
            guard requested == target else {
                return activity.phase == .saving && (busy || isDirty || diskWarning != nil) ? .busy : .ignored
            }
            if activity.phase == .clear {
                clearAgentActivity()
                return .received
            }
            guard !isDirty, !changed, !busy else { return .busy }
            return receive(activity)
        }
    }

    func clearAgentActivity() {
        activityTimeout?.cancel()
        activityTimeout = nil
        if agentActivity != nil { agentActivity = nil }
    }

    private func receive(_ update: AgentActivity) -> AgentReply {
        guard update.warnings >= 0, update.draft?.isValid != false,
              update.message.isEmpty || AgentActivity.validMessage(update.message) else { return .ignored }
        let previous = agentActivity
        let same = previous?.token == update.token
        let next: AgentActivity
        let seconds: Int
        switch update.phase {
        case .rendered, .renderProgress:
            guard same, let previous, previous.phase == .rendering else { return .ignored }
            let finished = update.phase == .rendered
            next = AgentActivity(finished ? .rendered : .rendering, token: update.token, message: update.message,
                                 draft: previous.draft, warnings: previous.warnings)
            seconds = finished ? 15 : 120
        case .draft, .failed:
            guard same else { return .ignored }
            next = update
            seconds = update.phase == .draft ? 120 : 15
        case .working, .checking, .saving, .rendering:
            guard update.draft == nil || same else { return .ignored }
            next = update
            seconds = update.phase == .saving ? 15 : 120
        case .clear:
            return .ignored
        }
        activityTimeout?.cancel()
        agentActivity = next
        activityTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.clearAgentActivity()
        }
        return .received
    }
}
