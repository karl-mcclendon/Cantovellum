import AppKit
import AVFoundation
import CoreAudioKit
import Orchestra
import ScoreCore
import SwiftUI

extension Track {
    func auditionPitch(fallback: Int) -> Int {
        guard let instrument, !instrument.bypass,
              instrument.matches(Plugin(type: "aumu", subtype: "Sant", manufacturer: "SpFi")) else { return fallback }
        switch program {
        case 9: return 88
        case 13: return 79
        case 14: return 67
        case 43: return 43
        case 47: return 48
        case 57: return 53
        case 58: return 41
        case 72: return 84
        case 117: return 60
        default: return fallback
        }
    }
}

extension Workspace {
    func auditionPart(_ track: Track) {
        let note = (selectedTrackID == track.id ? selectedNotes.first : nil) ?? track.notes.first
        if let note {
            audition(note: note, trackID: track.id)
        } else {
            audition(pitch: track.auditionPitch(fallback: 60), trackID: track.id)
        }
    }

    func editPlugin(in track: Track, effectIndex: Int? = nil) {
        if effectIndex == nil, track.instrument != nil, track.sound != nil {
            editSound(trackID: track.id, editPatch: true)
            return
        }
        PluginEditors.shared.open(track: track, effect: effectIndex, in: self)
    }

    func finishPluginEdits(for trackID: String) -> Bool {
        PluginEditors.shared.finish(trackID: trackID)
    }

    func changePlugins(on trackID: String, _ name: String, _ change: (inout Track) -> Void) {
        guard PluginEditors.shared.finish(trackID: trackID) else { return }
        editPluginTrack(trackID, name, change)
    }

    func editPluginTrack(_ id: String, _ name: String, _ change: (inout Track) -> Void) {
        if let aux = score.auxes.first(where: { $0.effectTrackID == id }) {
            editAux(aux.id, name) { aux in
                var track = aux.effectTrack
                change(&track)
                aux.effects = track.effects
            }
        } else {
            editTrack(id, name, change)
        }
    }
}

@MainActor
private final class PluginEditors: NSObject, NSWindowDelegate {
    static let shared = PluginEditors()

    private struct Slot: Hashable {
        let trackID: String
        let effect: Int?

        func plugin(in track: Track) -> Plugin? {
            guard let effect else { return track.instrument }
            return track.effects.indices.contains(effect) ? track.effects[effect] : nil
        }
    }

    @MainActor private final class Session {
        let slot: Slot
        let plugin: Plugin
        let window: NSWindow
        var task: Task<Void, Never>?
        var unit: AVAudioUnit?
        var initialState: Data?

        init(slot: Slot, plugin: Plugin, window: NSWindow) {
            self.slot = slot
            self.plugin = plugin
            self.window = window
        }
    }

    private weak var workspace: Workspace?
    private var sessions: [Slot: Session] = [:]

    func open(track: Track, effect: Int?, in workspace: Workspace) {
        let slot = Slot(trackID: track.id, effect: effect)
        guard let plugin = slot.plugin(in: track) else { return }
        if let session = sessions[slot] {
            session.window.makeKeyAndOrderFront(nil)
            return
        }

        self.workspace = workspace
        workspace.commitPluginEdits = { [weak self] in self?.commitAll() ?? true }
        workspace.closePluginEditors = { [weak self] in self?.closeAll() }

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 108),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "\(track.name) — \(plugin.name)"
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: ProgressView("Opening \(plugin.name)…").padding())
        window.delegate = self
        let session = Session(slot: slot, plugin: plugin, window: window)
        sessions[slot] = session
        window.center()
        window.makeKeyAndOrderFront(nil)
        session.task = Task { [weak session, weak workspace] in
            guard let workspace else { return }
            do {
                let unit = try await workspace.conductor.audioUnit(for: track, effectIndex: effect)
                guard !Task.isCancelled, let session else { return }
                session.unit = unit
                session.initialState = try? AUHost.snapshot(unit)
                unit.withAUAudioUnit { audioUnit in
                    audioUnit.requestViewController { [weak session] controller in
                        Task { @MainActor in
                            guard let session, self.sessions[slot] === session else { return }
                            self.present(controller, for: session)
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled, let session else { return }
                self.remove(session)
                workspace.report(error.localizedDescription)
            }
        }
    }

    private func present(_ custom: NSViewController?, for session: Session) {
        guard let unit = session.unit else { return }
        let controller: NSViewController
        if let custom {
            controller = custom
        } else {
            let generic = AUGenericViewController()
            unit.withAUAudioUnit { generic.auAudioUnit = $0 }
            controller = generic
        }
        let window = session.window
        let size = controller.preferredContentSize
        let original = size.width > 0 && size.height > 0 ? size : controller.view.frame.size
        let screen = window.screen?.visibleFrame.size ?? NSSize(width: 1024, height: 768)
        let width = min(max(original.width, 320), screen.width - 32)
        let height = min(max(original.height, 180), screen.height - 72)
        if custom != nil && (original.width > width || original.height > height) {
            let wrapper = NSViewController()
            wrapper.addChild(controller)
            let scroll = NSScrollView()
            scroll.hasVerticalScroller = true
            scroll.hasHorizontalScroller = true
            controller.view.setFrameSize(original)
            scroll.documentView = controller.view
            wrapper.view = scroll
            window.contentViewController = wrapper
        } else {
            window.contentViewController = controller
        }
        window.setContentSize(custom == nil ? NSSize(width: 540, height: 420) : NSSize(width: width, height: height))
        if workspace?.score.auxes.contains(where: { $0.effectTrackID == session.slot.trackID }) == true {
            window.center()
            return
        }
        let accessory = NSTitlebarAccessoryViewController()
        let button = NSButton(title: "Audition", target: self, action: #selector(audition(_:)))
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.toolTip = "Preview the selected note through this part’s instrument and effects"
        button.sizeToFit()
        accessory.layoutAttribute = .right
        accessory.view = button
        window.addTitlebarAccessoryViewController(accessory)
        window.center()
    }

    @objc private func audition(_ sender: NSButton) {
        guard let workspace, let session = sessions.values.first(where: { $0.window === sender.window }),
              let track = workspace.score.tracks.first(where: { $0.id == session.slot.trackID }) else { return }
        if workspace.isPlaying || workspace.isLoading {
            workspace.showNotice("Pause playback before auditioning the part.")
        } else if session.plugin.bypass {
            workspace.showNotice("Enable \(session.plugin.name) before auditioning it.")
        } else {
            workspace.auditionPart(track)
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let session = sessions.values.first(where: { $0.window === sender }) else { return true }
        return commit([session], closing: true, sender: sender)
    }

    func finish(trackID: String) -> Bool {
        commit(sessions.values.filter { $0.slot.trackID == trackID }, closing: true)
    }

    private func commitAll() -> Bool {
        commit(Array(sessions.values), closing: false)
    }

    private func commit(_ targets: [Session], closing: Bool, sender: NSWindow? = nil) -> Bool {
        guard !targets.isEmpty, let workspace else { return true }
        var changes: [Slot: Data] = [:]
        var finished = [Session]()
        for session in targets {
            if closing { finished.append(session) }
            let slot = session.slot
            guard let track = workspace.score.tracks.first(where: { $0.id == slot.trackID })
                    ?? workspace.score.auxes.first(where: { $0.effectTrackID == slot.trackID })?.effectTrack,
                  slot.plugin(in: track) == session.plugin, let unit = session.unit else { continue }
            session.window.makeFirstResponder(nil)
            do {
                let state = try AUHost.snapshot(unit)
                if let saved = session.plugin.state, state == saved || state == session.initialState { continue }
                changes[slot] = state
            } catch {
                let alert = NSAlert()
                alert.messageText = "Couldn’t save changes to \(session.plugin.name)"
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: "Keep Editing")
                alert.addButton(withTitle: "Discard Changes").hasDestructiveAction = true
                guard alert.runModal() == .alertSecondButtonReturn else { return false }
            }
            if !closing { finished.append(session) }
        }
        for session in finished { remove(session, close: session.window !== sender) }
        guard !changes.isEmpty else { return true }
        workspace.edit("Edit Audio Units") { score in
            for (slot, state) in changes {
                if let index = score.tracks.firstIndex(where: { $0.id == slot.trackID }) {
                    if let effect = slot.effect {
                        score.tracks[index].effects[effect].state = state
                    } else {
                        score.tracks[index].instrument?.state = state
                    }
                } else if let effect = slot.effect, let index = score.auxes.firstIndex(where: { $0.effectTrackID == slot.trackID }) {
                    score.auxes[index].effects[effect].state = state
                }
            }
        }
        return true
    }

    private func closeAll() {
        for session in Array(sessions.values) { remove(session) }
    }

    private func remove(_ session: Session, close: Bool = true) {
        sessions[session.slot] = nil
        session.task?.cancel()
        workspace?.invalidateAudioUnit(trackID: session.slot.trackID, effectIndex: session.slot.effect)
        session.window.delegate = nil
        if close { session.window.close() }
        if sessions.isEmpty {
            workspace?.commitPluginEdits = nil
            workspace?.closePluginEditors = nil
            workspace = nil
        }
    }
}
