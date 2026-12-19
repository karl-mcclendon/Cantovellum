import AppKit
import Combine
import ScoreCore
import SwiftUI

@main
@MainActor
final class ApplicationController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    static let tipURL = URL(string: "https://github.com/sponsors/karl-mcclendon?frequency=one-time&amount=20")!
    private let workspace: Workspace
    private var window: EditorWindow?
    private var fileMonitor: AnyCancellable?
    private var titleMonitor: AnyCancellable?
    private var agentListener: AgentListener?
    private let recent = NSMenu(title: "Open Recent")
    private var openedFromFinder = false
    private var allowedToClose = false
    private var checkingForUpdates = false

    init(workspace: Workspace) {
        self.workspace = workspace
        super.init()
    }

    static func main() {
        let app = NSApplication.shared
        let controller = ApplicationController(workspace: Workspace())
        app.setActivationPolicy(.regular)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = makeMenu()
        NSApp.servicesMenu = menu.services
        NSApp.windowsMenu = menu.windows
        NSApp.mainMenu = menu.root
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1400, height: 900)
        let frame = NSRect(x: 0, y: 0, width: min(1510, visible.width - 40), height: min(960, visible.height - 70))
        let window = EditorWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
        self.window = window
        window.workspace = workspace
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentMinSize = NSSize(width: 900, height: 580)
        window.contentView = NSHostingView(rootView: StudioView().environmentObject(workspace))
        window.center()
        window.setFrameAutosaveName("CantovellumEditor")
        titleMonitor = Publishers.CombineLatest3(workspace.$fileURL, workspace.$isDirty, workspace.$score.map(\.title).removeDuplicates())
            .sink { [weak window] url, dirty, title in
                window?.title = title + " — Cantovellum"
                window?.representedURL = url
                window?.isDocumentEdited = dirty
            }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if !openedFromFinder, let path = CommandLine.arguments.dropFirst().first(where: {
            !$0.hasPrefix("-") && ["canto", "mid", "midi", "musicxml", "xml"].contains(URL(fileURLWithPath: $0).pathExtension.lowercased())
        }) {
            workspace.open(URL(fileURLWithPath: NSString(string: path).expandingTildeInPath))
        }
        agentListener = AgentListener { [weak workspace] request in
            workspace?.handleAgentRequest(request) ?? .unavailable
        }
        fileMonitor = Timer.publish(every: 1, on: .main, in: .default).autoconnect().sink { [weak self] _ in
            guard let self else { return }
            self.refreshSoundLibrary()
            guard NSApp.modalWindow == nil, self.window?.attachedSheet == nil,
                  self.workspace.canPresentSheet, self.workspace.properties == nil,
                  self.window?.defersReload != true else { return }
            self.workspace.checkForChanges()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        refreshSoundLibrary()
    }

    private func refreshSoundLibrary() {
        Task { [workspace] in await workspace.sounds.refreshIfNeeded() }
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        openedFromFinder = true
        workspace.open(url)
        window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if allowedToClose { return .terminateNow }
        return confirmClose() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        agentListener = nil
        workspace.closePluginEditors?()
        workspace.pianoEditor?.conductor.reset()
        workspace.conductor.reset()
    }

    private func confirmClose() -> Bool {
        if let file = workspace.renderJob {
            workspace.report("Wait until “\(file)” finishes exporting before closing Cantovellum.")
            return false
        }
        return workspace.prepareToReplace()
    }

    func windowDidResignKey(_ notification: Notification) {
        workspace.noteEditor?.stepChord = StepChord()
        workspace.endTextEdit()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard confirmClose() else { return false }
        allowedToClose = true
        NSApp.terminate(nil)
        return false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let documents = NSDocumentController.shared
        for url in documents.recentDocumentURLs {
            let item = menu.command(url.lastPathComponent) { [workspace] in workspace.open(url) }
            item.toolTip = url.path
        }
        if menu.items.isEmpty {
            menu.command("No Recent Scores", enabled: { false }) {}
        } else {
            menu.addItem(.separator())
            menu.command("Clear Menu") { documents.clearRecentDocuments(nil) }
        }
        menu.scopeCommands(to: workspace)
    }

    private func checkForUpdates() {
        guard !checkingForUpdates, let window else { return }
        let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        checkingForUpdates = true
        Task {
            defer { checkingForUpdates = false }
            let result = await UpdateCheck.fetch(installed: installed)
            result.present(installed: installed, in: window)
        }
    }

    func makeMenu() -> (root: NSMenu, services: NSMenu, windows: NSMenu) {
        let w = workspace
        let canPresentSheet = { [weak self] in w.canPresentSheet && self?.window?.attachedSheet == nil }
        let root = NSMenu()
        let app = root.section("Cantovellum")
        app.command("About Cantovellum") {
            let credits = NSAttributedString(string: "Leave a one-time tip on GitHub", attributes: [.link: Self.tipURL])
            NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        }
        app.command("Check for Updates…", enabled: { [weak self] in
            self?.checkingForUpdates == false && canPresentSheet()
        }) { [weak self] in self?.checkForUpdates() }
            .label = { [weak self] in self?.checkingForUpdates == true ? "Checking for Updates…" : "Check for Updates…" }
        app.command("Support Cantovellum…") { NSWorkspace.shared.open(Self.tipURL) }
            .toolTip = "Leave a one-time tip on GitHub"
        app.addItem(.separator())
        app.command("Instrument Setup…", enabled: canPresentSheet) { w.configureInstruments() }
        if let command = Bundle.main.url(forAuxiliaryExecutable: "canto") {
            app.command("Copy Agent Command Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command.path, forType: .string)
            }
        }
        app.addItem(.separator())
        let services = app.section("Services")
        app.addItem(.separator())
        app.standard("Hide Cantovellum", #selector(NSApplication.hide(_:)), "h")
        app.standard("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        app.standard("Show All", #selector(NSApplication.unhideAllApplications(_:)))
        app.addItem(.separator())
        app.standard("Quit Cantovellum", #selector(NSApplication.terminate(_:)), "q")

        let file = root.section("File")
        file.command("New Score", "n") { w.newProject() }
        file.command("New Score with Current Ensemble", "n", [.command, .shift],
                     enabled: { !w.score.tracks.isEmpty }) { w.newFromEnsemble() }
        file.command("Open Demo Score") { w.newProject(demo: true) }
        file.command("Open…", "o") { w.chooseProject() }
        recent.delegate = self
        file.addItem(withTitle: recent.title, action: nil, keyEquivalent: "").submenu = recent
        file.command("Import MIDI or MusicXML…", "i", [.command, .shift]) { w.chooseProject(importing: true) }
        file.addItem(.separator())
        file.command("Score Settings…", ",", enabled: canPresentSheet) { w.showSettings = true }
        file.standard("Close", #selector(NSWindow.performClose(_:)), "w")
        file.command("Save", "s") { w.save() }
        file.command("Save As…", "s", [.command, .shift]) { w.save(as: true) }
        file.command("Reload from Disk", "r", [.command, .shift], enabled: { w.fileURL != nil }) { w.reload() }
        file.addItem(.separator())
        let canExport = { w.renderJob == nil }
        file.command("Export MIDI…", enabled: canExport) { w.export(.midi) }
        file.command("Export MusicXML…", enabled: canExport) { w.export(.xml) }
        file.command("Bounce Audio…", "b", enabled: canExport) { w.export(.audio) }
        file.command("Bounce Cycle…", enabled: canExport) { w.export(.audio, loop: true) }
        file.command("Bounce Selected Part…", enabled: { canExport() && w.selectedTrack != nil }) { w.export(.audio, part: w.selectedTrack) }

        let edit = root.section("Edit")
        let textView = { NSApp?.keyWindow?.firstResponder as? NSTextView }
        let canEditNotes = { textView() == nil && w.noteEditor?.selectedNoteIDs.isEmpty == false }
        let canEdit = { textView() != nil || canEditNotes() }
        let undoName = { w.editingSound ? nil : w.undoName }
        let redoName = { w.editingSound ? nil : w.redoName }
        edit.command("Undo", "z", textEditing: true, enabled: { textView()?.undoManager?.canUndo == true || undoName() != nil }) {
            if let undo = textView()?.undoManager, undo.canUndo { undo.undo() } else { w.undo() }
        }.label = { undoName().map { "Undo " + $0 } ?? "Undo" }
        edit.command("Redo", "z", [.command, .shift], textEditing: true,
                     enabled: { textView()?.undoManager?.canRedo == true || redoName() != nil }) {
            if let undo = textView()?.undoManager, undo.canRedo { undo.redo() } else { w.redo() }
        }.label = { redoName().map { "Redo " + $0 } ?? "Redo" }
        edit.addItem(.separator())
        let copy: () -> Void = {
            if let text = textView() { text.copy(nil) } else { w.noteEditor?.copySelection() }
        }
        edit.command("Cut", "x", textEditing: true, enabled: canEdit) {
            if let text = textView() { text.cut(nil) } else { copy(); w.noteEditor?.deleteSelection() }
        }
        edit.command("Copy", "c", textEditing: true, enabled: canEdit, copy)
        edit.command("Paste", "v", textEditing: true, enabled: { textView() != nil || w.noteEditor?.canPaste == true }) {
            if let text = textView() { text.paste(nil) } else { w.noteEditor?.pasteNotes() }
        }
        edit.command("Duplicate Notes", "d", enabled: canEditNotes) { w.noteEditor?.duplicateSelection() }
        edit.command("Delete", textEditing: true, enabled: canEdit) {
            if let text = textView() { text.deleteBackward(nil) } else { w.noteEditor?.deleteSelection() }
        }
        edit.command("Select All", "a", textEditing: true, enabled: { textView() != nil || w.noteEditor != nil }) {
            if let text = textView() { text.selectAll(nil) }
            else if let editor = w.noteEditor { editor.selectedNoteIDs = Set(editor.selectedTrack?.notes.map(\.id) ?? []) }
        }
        edit.command("Deselect All", "a", [.command, .shift], enabled: canEditNotes) { w.noteEditor?.selectedNoteIDs = [] }
        edit.addItem(.separator())
        edit.command("Note Properties…", "i", enabled: { w.panel.hasScoreTimeline && canEditNotes() && canPresentSheet() }) {
            w.showNoteProperties()
        }
        edit.command("Add Note at Caret", enabled: { w.panel.hasScoreTimeline && w.selectedTrack != nil && canPresentSheet() }) {
            w.addNoteAtCaret()
        }
        edit.addItem(.separator())
        edit.command("Add Part", "n", [.command, .option], enabled: { w.panel.editsParts }) { w.addTrack() }
        edit.command("Remove Selected Part…", enabled: { w.panel.editsParts && w.selectedTrack != nil }) { w.requestTrackRemoval(w.selectedTrackID) }
        edit.command("Part Settings…", enabled: { w.panel.editsParts && w.selectedTrack != nil && canPresentSheet() }) {
            w.showPartSettings(w.selectedTrackID)
        }
        edit.command("Configure Part Sound…", enabled: { w.panel.editsParts && w.selectedTrack != nil && canPresentSheet() }) { w.editSound() }

        edit.command("Step Input", "k", enabled: { w.noteEditor?.selectedTrack != nil && canPresentSheet() },
                     checked: { (w.noteEditor?.stepSource ?? .off) != .off }) { w.noteEditor?.toggleStep() }
        edit.command("Expression & Markers…", "e", enabled: { w.panel.editsParts && canPresentSheet() }) { w.showComposition = true }
        edit.command("Open Instrument Editor…", "u", enabled: { w.panel.editsParts && w.selectedTrack?.instrument != nil && canPresentSheet() }) {
            if let track = w.selectedTrack { w.editPlugin(in: track) }
        }

        let compose = root.section("Compose")
        let hasSketch = { w.panel == .sketchbook && w.selectedSketch != nil }
        compose.command("New Sketch", "n", [.command, .control]) { w.newSketch() }
        compose.command("Save Selection as Sketch", "k", [.command, .shift],
                        enabled: { w.panel.hasScoreTimeline && canEditNotes() }) { w.captureSketch() }
        compose.command("Duplicate Sketch", enabled: hasSketch) { w.duplicateSketch() }
        compose.command("Remove Sketch…", enabled: hasSketch) { w.requestSketchRemoval() }
        compose.addItem(.separator())
        compose.command("Show Spotting Sheet", "p", [.command, .shift]) { w.panel = .spotting }
        let canSpot = { w.panel.hasScoreTimeline || w.panel == .spotting }
        compose.command("Add Spot at Playhead", "m", [.command, .shift], enabled: canSpot) {
            w.addSpotAtPlayhead()
        }
        compose.command("Copy Reference", "c", [.command, .shift]) { w.copyReference() }
            .label = { w.referenceTitle }
        compose.command("Copy Selection Reference", enabled: { canSpot() && !w.selectedNoteIDs.isEmpty }) {
            w.copyReference(selection: true)
        }.label = { w.isDirty || w.fileURL == nil ? "Save & Copy Selection Reference" : "Copy Selection Reference" }

        let play = root.section("Transport")
        let hasTransport = { w.hasTransport }
        play.command("Play / Pause     Space", enabled: { hasTransport() && (canPresentSheet() || w.showComposition) }) { w.transport.togglePlayback() }
        play.command("Stop and Rewind", enabled: hasTransport) { w.transport.stop() }
            .label = { w.panel == .spotting ? "Stop and Rewind" : "Stop and Rewind     Return" }
        play.command("Previous Bar     [", enabled: hasTransport) { w.transport.seek(to: w.transport.playhead - w.transport.score.ticksPerBar) }
        play.command("Next Bar     ]", enabled: hasTransport) { w.transport.seek(to: w.transport.playhead + w.transport.score.ticksPerBar) }
        play.addItem(.separator())
        play.command("Cycle", "l", enabled: { hasTransport() && !w.isPreviewing },
                     checked: { w.transport.score.loopEnabled }) { w.transport.toggleLoop() }
        play.command("Play Intro Before Cycle", enabled: { hasTransport() && !w.isPreviewing && w.transport.canPlayIntro },
                     checked: { w.transport.canPlayIntro && w.transport.score.loopIntro }) { w.transport.toggleLoopIntro() }
        play.command("Cycle Selected Notes", "l", [.command, .shift], enabled: { canEditNotes() && !w.isPreviewing }) { w.noteEditor?.loopSelection() }
        play.command("Follow Playhead", "f", [.command, .shift], enabled: { w.noteEditor != nil },
                     checked: { w.noteEditor?.followPlayhead == true }) { w.noteEditor?.followPlayhead.toggle() }

        let view = root.section("View")
        for (index, panel) in EditorPanel.allCases.enumerated() {
            view.command(panel.rawValue, String(index + 1), checked: { w.panel == panel }) { w.panel = panel }
        }
        view.addItem(.separator())
        view.command("Arrangement", "t", enabled: { w.panel.editsParts }, checked: { w.showTimeline && w.panel.editsParts }) { w.showTimeline.toggle() }
        view.addItem(.separator())
        view.command("Zoom In", "=", enabled: { w.noteEditor != nil }) { if let editor = w.noteEditor { editor.zoom = min(2, editor.zoom + 0.1) } }
        view.command("Zoom Out", "-", enabled: { w.noteEditor != nil }) { if let editor = w.noteEditor { editor.zoom = max(0.5, editor.zoom - 0.1) } }
        view.command("Actual Size", "0", enabled: { w.noteEditor != nil }) { w.noteEditor?.zoom = 1 }
        view.addItem(.separator())
        view.standard("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.control, .command])
        let windows = root.section("Window")
        windows.standard("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        windows.standard("Zoom", #selector(NSWindow.performZoom(_:)))
        windows.addItem(.separator())
        windows.standard("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))
        for menu in [file, edit, compose, play, view] { menu.scopeCommands(to: w) }
        return (root, services, windows)
    }
}

final class EditorWindow: NSWindow {
    weak var workspace: Workspace?
    weak var writingTools: NSView?
    var isEditingText: Bool { firstResponder is NSText || firstResponder is NSTextField }
    var defersReload: Bool { activeProse?.hasMarkedText() ?? isEditingText }

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let wasText = isEditingText
        let changed = super.makeFirstResponder(responder)
        if changed, wasText { workspace?.endTextEdit() }
        if changed, isEditingText { workspace?.noteEditor?.stepChord = StepChord() }
        if changed { didFocusScoreProse() }
        return changed
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, isEditingText, let writingTools, writingTools.window == self,
           writingTools.visibleRect.contains(writingTools.convert(event.locationInWindow, from: nil)) {
            commitScoreText(preservingProse: false)
        }
        if let workspace, workspace.loadingProgress != nil, event.type == .keyDown || event.type == .keyUp {
            if event.type == .keyDown, event.keyCode == 53, !event.isARepeat {
                workspace.cancelLoading()
            }
            return
        }
        if event.type == .keyUp || event.type == .flagsChanged,
           isEditingText || !event.modifierFlags.intersection([.control, .command, .option]).isEmpty {
            workspace?.noteEditor?.stepChord = StepChord()
        }
        guard event.type == .keyDown || event.type == .keyUp, let document = workspace, !isEditingText,
              event.modifierFlags.intersection([.control, .command, .option]).isEmpty,
              NSApp.modalWindow == nil, attachedSheet == nil, document.canPresentSheet,
              document.hasTransport else { return super.sendEvent(event) }
        let w = document.noteEditor ?? document
        if let key = event.charactersIgnoringModifiers?.lowercased(),
           w.handleStepKey(key, down: event.type == .keyDown, repeating: event.isARepeat) { return }
        guard event.type == .keyDown else { return super.sendEvent(event) }
        let shift = event.modifierFlags.contains(.shift)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if w.panel.hasScoreTimeline, let number = Int(key), (1...6).contains(number) {
            w.setLength(Workspace.noteLengths[number - 1])
            return
        }
        if w.panel == .score, w.stepSource == .off, w.tool == .pencil, "abcdefg0".contains(key), key.count == 1 {
            if !event.isARepeat {
                if key == "0" { w.writeRest() }
                else { w.stepLetter(key, shift: shift) }
            }
            return
        }
        switch event.keyCode {
        case 49: if !event.isARepeat { document.transport.togglePlayback() }
        case 36, 76:
            if w.panel == .spotting {
                if !event.isARepeat { w.focusSpotDirection() }
            } else {
                document.transport.stop()
            }
        case _ where key == "c": if !document.isPreviewing { w.toggleLoop() }
        case _ where key == "[": document.transport.seek(to: document.transport.playhead - document.transport.score.ticksPerBar)
        case _ where key == "]": document.transport.seek(to: document.transport.playhead + document.transport.score.ticksPerBar)
        case _ where w.panel == .spotting && (event.keyCode == 125 || event.keyCode == 126):
            w.navigateSpot(by: event.keyCode == 125 ? 1 : -1)
        case _ where !w.panel.hasScoreTimeline: super.sendEvent(event)
        case 51, 117: w.deleteSelection()
        case 53: w.exitTool()
        case 123, 124, 125, 126:
            if w.selectedNoteIDs.isEmpty { return super.sendEvent(event) }
            let x = event.keyCode == 123 ? -1 : event.keyCode == 124 ? 1 : 0
            let y = event.keyCode == 125 ? -1 : event.keyCode == 126 ? 1 : 0
            w.moveSelectedNotes(ticks: x * (shift ? w.score.ticksPerBar : w.snap), semitones: y * (shift ? 12 : 1))
        default:
            switch key {
            case "v": w.chooseTool(.pointer)
            case "n", "p": w.chooseTool(.pencil)
            case "e": w.chooseTool(.eraser)
            case ".": w.toggleDot()
            default: super.sendEvent(event)
            }
        }
    }
}

private extension Workspace {
    var noteType: NSPasteboard.PasteboardType { .init("local.cantovellum.notes") }
    var canPaste: Bool { selectedTrack != nil && NSPasteboard.general.availableType(from: [noteType]) != nil }

    func copySelection() {
        guard let data = try? JSONEncoder().encode(selectedNotes) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: noteType)
    }

    func pasteNotes() {
        guard let data = NSPasteboard.general.data(forType: noteType),
              let notes = try? JSONDecoder().decode([Note].self, from: data),
              notes.allSatisfy({ (0...614_400_000).contains($0.start) && (1...614_400_000).contains($0.duration) })
        else { return }
        insert(notes, at: playhead)
    }
}

@MainActor
final class ActionItem: NSMenuItem, NSMenuItemValidation {
    weak var workspace: Workspace?
    var textEditing = false
    var handler: () -> Void = {}
    var available: () -> Bool = { true }
    var checked: () -> Bool = { false }
    var label: (() -> String)?

    private var canInvoke: Bool {
        guard workspace?.loadingProgress == nil else { return false }
        guard workspace?.editingSound != true || (textEditing && NSApp?.keyWindow?.firstResponder is NSTextView) else { return false }
        return available()
    }

    @objc func invoke(_ sender: Any?) {
        if canInvoke { handler() }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        state = checked() ? .on : .off
        if let label { title = label() }
        return canInvoke
    }
}

@MainActor
extension NSMenu {
    fileprivate func scopeCommands(to workspace: Workspace) {
        for case let item as ActionItem in items { item.workspace = workspace }
    }

    func section(_ name: String) -> NSMenu {
        let menu = NSMenu(title: name)
        addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = menu
        return menu
    }

    func standard(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) {
        addItem(withTitle: title, action: action, keyEquivalent: key).keyEquivalentModifierMask = modifiers
    }

    @discardableResult
    func command(_ title: String, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command,
                 textEditing: Bool = false,
                 enabled: @escaping () -> Bool = { true }, checked: @escaping () -> Bool = { false },
                 _ run: @escaping () -> Void) -> ActionItem {
        let item = ActionItem(title: title, action: #selector(ActionItem.invoke(_:)), keyEquivalent: key)
        item.target = item
        item.textEditing = textEditing
        item.handler = run
        item.available = enabled
        item.checked = checked
        item.keyEquivalentModifierMask = modifiers
        addItem(item)
        return item
    }
}
