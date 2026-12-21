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
        _ = (window?.firstResponder as? NoteCanvas)?.cancelGesture()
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
        file.command("New Empty Score") { w.newEmptyProject() }
        file.command("New Score from Palette…", enabled: canPresentSheet) {
            w.configureInstruments(section: .palettes)
        }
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
        let scoreFocus = { [weak self] in
            guard let keyWindow = NSApp?.keyWindow else { return true }
            return keyWindow === self?.window && keyWindow.attachedSheet == nil
                && !(keyWindow.firstResponder is NSControl) && !(keyWindow.firstResponder is NSText)
        }
        let canEditNotes = { scoreFocus() && w.noteEditor?.correcting == true }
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
        edit.command("Paste", "v", textEditing: true, enabled: { textView() != nil || (scoreFocus() && w.noteEditor?.canPaste == true) }) {
            if let text = textView() { text.paste(nil) } else { w.noteEditor?.pasteNotes() }
        }
        edit.command("Duplicate Notes", "d", enabled: canEditNotes) { w.noteEditor?.duplicateSelection() }
        edit.command("Delete", textEditing: true, enabled: { canEdit() || (scoreFocus() && w.noteEditor?.entryRun.isEmpty == false) }) {
            if let text = textView() { text.deleteBackward(nil) } else { w.noteEditor?.deleteAtCursor() }
        }
        edit.command("Select All", "a", textEditing: true, enabled: { textView() != nil || (scoreFocus() && w.noteEditor != nil) }) {
            if let text = textView() { text.selectAll(nil) }
            else { w.noteEditor?.selectAllNotes() }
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
        edit.command("Instrument Setup…", enabled: { w.panel.editsParts && w.selectedTrack != nil && canPresentSheet() }) { w.editSound() }

        let hasEditor = { w.noteEditor?.selectedTrack != nil && canPresentSheet() && scoreFocus() }
        edit.command("Select Tool     V", enabled: hasEditor) { w.noteEditor?.chooseTool(.pointer) }
        edit.command("Write Notes     N", enabled: hasEditor) { w.noteEditor?.chooseTool(.pencil) }
        edit.command("Erase Notes     E in Select", enabled: hasEditor) { w.noteEditor?.chooseTool(.eraser) }
        edit.command("Previous Note     ⌥←", enabled: hasEditor) { w.noteEditor?.navigateNote(forward: false) }
        edit.command("Next Note     ⌥→", enabled: hasEditor) { w.noteEditor?.navigateNote(forward: true) }
        edit.command("Step Input", "k", enabled: hasEditor,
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
        compose.command("Sketch Direction…", enabled: { hasSketch() && canPresentSheet() }) { w.editSketchDirection() }
        compose.command("Duplicate Sketch", enabled: hasSketch) { w.duplicateSketch() }
        compose.command("Delete Sketch…", enabled: hasSketch) {
            if let id = w.sketchID { w.requestSketchDeletion(id) }
        }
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
        let hasTransport = { w.hasTransport && scoreFocus() }
        play.command("Play / Pause     Space", enabled: { hasTransport() && (canPresentSheet() || w.showComposition) }) { w.transport.togglePlayback() }
        play.command("Stop and Rewind", enabled: hasTransport) { w.transport.stop() }
            .label = { w.panel == .spotting ? "Stop and Rewind" : "Stop and Rewind     Return" }
        play.command("Previous Barline     , or <", enabled: hasTransport) { w.transport.seekToBarline(forward: false) }
        play.command("Next Barline     . or >", enabled: hasTransport) { w.transport.seekToBarline(forward: true) }
        play.command("Back One Bar     [", enabled: hasTransport) { w.transport.moveBar(-1) }
        play.command("Forward One Bar     ]", enabled: hasTransport) { w.transport.moveBar(1) }
        play.command("Hear Selection     ⇧Space", enabled: hasEditor) { w.transport.hearPhrase() }
            .label = { w.transport.auditionTitle + "     ⇧Space" }
        play.addItem(.separator())
        play.command("Cycle", "l", enabled: { hasTransport() && !w.transport.isPreviewing },
                     checked: { w.transport.score.loopEnabled }) { w.transport.toggleLoop() }
        play.command("Play Intro Before Cycle", enabled: { hasTransport() && !w.transport.isPreviewing && w.transport.canPlayIntro },
                     checked: { w.transport.canPlayIntro && w.transport.score.loopIntro }) { w.transport.toggleLoopIntro() }
        play.command("Cycle Selected Notes", "l", [.command, .shift],
                     enabled: { hasEditor() && w.noteEditor?.phraseRange != nil && !w.transport.isPreviewing }) {
            w.noteEditor?.loopSelection()
        }.label = { w.noteEditor?.entering == true ? "Cycle Current Entry" : "Cycle Selected Notes" }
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
        if changed, isEditingText || firstResponder is NSControl { workspace?.noteEditor?.stepChord = StepChord() }
        if changed { didFocusScoreProse() }
        return changed
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, isEditingText, let writingTools, writingTools.window == self,
           writingTools.visibleRect.contains(writingTools.convert(event.locationInWindow, from: nil)) {
            commitScoreText(preservingProse: false)
        }
        if let workspace, workspace.transport.loadingProgress != nil, event.type == .keyDown || event.type == .keyUp {
            guard event.type == .keyDown, !event.isARepeat else { return }
            let plain = !isEditingText && !(firstResponder is NSControl) && attachedSheet == nil
                && event.modifierFlags.intersection([.control, .command, .option]).isEmpty
            if event.keyCode == 53 || (plain && event.keyCode == 49) {
                workspace.transport.cancelLoading()
            } else if plain && (event.keyCode == 36 || event.keyCode == 76) && workspace.panel != .spotting {
                workspace.transport.stop()
            }
            return
        }
        if event.type == .keyUp || event.type == .flagsChanged,
           isEditingText || !event.modifierFlags.intersection([.control, .command, .option]).isEmpty {
            workspace?.noteEditor?.stepChord = StepChord()
        }
        guard event.type == .keyDown || event.type == .keyUp, let document = workspace,
              !isEditingText, !(firstResponder is NSControl),
              event.modifierFlags.intersection([.control, .command]).isEmpty,
              NSApp.modalWindow == nil, attachedSheet == nil, document.canPresentSheet,
              document.hasTransport else { return super.sendEvent(event) }
        let editor = document.noteEditor
        let playback = document.transport
        let shift = event.modifierFlags.contains(.shift)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if event.modifierFlags.contains(.option) {
            guard let editor, event.type == .keyDown, event.keyCode == 123 || event.keyCode == 124
            else { return super.sendEvent(event) }
            editor.navigateNote(forward: event.keyCode == 124, extending: shift)
            return
        }
        if editor?.handleStepKey(key, down: event.type == .keyDown, repeating: event.isARepeat) == true { return }
        guard event.type == .keyDown else { return super.sendEvent(event) }
        switch event.keyCode {
        case 49:
            guard !event.isARepeat else { return }
            if shift && editor != nil { playback.hearPhrase() }
            else { playback.togglePlayback() }
        case 36, 76:
            guard !event.isARepeat else { return }
            if document.panel == .spotting { document.focusSpotDirection() }
            else { playback.stop() }
        case 53:
            guard !event.isARepeat else { return }
            if (firstResponder as? NoteCanvas)?.cancelGesture() == true { return }
            if playback.isPreviewing { playback.stopPreview() }
            else if let editor, !editor.stepChord.isEmpty { editor.stepChord = StepChord() }
            else if let editor { editor.exitTool() }
            else { super.sendEvent(event) }
        case _ where key == "," || key == "<": playback.seekToBarline(forward: false)
        case _ where key == "." || key == ">": playback.seekToBarline(forward: true)
        case _ where key == "[": playback.moveBar(-1)
        case _ where key == "]": playback.moveBar(1)
        case 125...126 where document.panel == .spotting:
            document.navigateSpot(by: event.keyCode == 125 ? 1 : -1)
        default:
            guard let editor else { return super.sendEvent(event) }
            switch event.keyCode {
            case 51, 117: editor.deleteAtCursor()
            case 123...126:
                let x = event.keyCode == 123 ? -1 : event.keyCode == 124 ? 1 : 0
                let y = event.keyCode == 125 ? -1 : event.keyCode == 126 ? 1 : 0
                editor.nudge(horizontal: x, vertical: y, large: shift)
            default:
                if event.isARepeat { return }
                if let number = Int(key), (1...6).contains(number) {
                    editor.setLength(Workspace.noteLengths[number - 1])
                } else if editor.tool == .pencil && key.count == 1 && "abcdefg".contains(key) {
                    editor.stepLetter(key, shift: shift)
                } else {
                    switch key {
                    case "7": editor.toggleDot()
                    case "8": editor.toggleTriplet()
                    case "0": editor.writeRest()
                    case "v": editor.chooseTool(.pointer)
                    case "n", "p": editor.chooseTool(.pencil)
                    case "e": editor.chooseTool(.eraser)
                    default: super.sendEvent(event)
                    }
                }
            }
        }
    }
}

extension Workspace {
    private struct CopiedHits: Codable {
        let notes: [Note]
        let hitIDs: [String]
    }

    private var noteType: NSPasteboard.PasteboardType { .init("local.cantovellum.notes") }
    var canPaste: Bool { selectedTrack != nil && NSPasteboard.general.availableType(from: [noteType]) != nil }

    func copySelection(to board: NSPasteboard = .general) {
        guard let track = selectedTrack else { return }
        let notes = selectedNotes
        let data: Data?
        if track.percussion != nil {
            let ids = notes.compactMap { track.percussionHit($0.pitch)?.id }
            guard ids.count == notes.count else { return }
            data = try? JSONEncoder().encode(CopiedHits(notes: notes, hitIDs: ids))
        } else {
            data = try? JSONEncoder().encode(notes)
        }
        guard let data else { return }
        board.clearContents()
        board.setData(data, forType: noteType)
    }

    func pasteNotes(from board: NSPasteboard = .general) {
        guard !stepSuspended, let track = selectedTrack, let data = board.data(forType: noteType) else { return }
        let decoder = JSONDecoder()
        var notes: [Note]
        if let copy = try? decoder.decode(CopiedHits.self, from: data) {
            guard let hits = track.percussion, copy.notes.count == copy.hitIDs.count else {
                showNotice("Paste named percussion onto a staff with the same hits.")
                return
            }
            notes = copy.notes
            for i in notes.indices {
                let id = copy.hitIDs[i]
                guard let hit = hits.first(where: { $0.id == id }) else {
                    showNotice("\(track.name) has no hit for \(id). Nothing was pasted.")
                    return
                }
                notes[i].pitch = hit.pitch
                notes[i].spelling = nil
            }
        } else {
            guard let copy = try? decoder.decode([Note].self, from: data) else { return }
            guard track.percussion == nil else {
                showNotice("Copy from a named percussion staff to paste into \(track.name).")
                return
            }
            notes = copy
        }
        guard notes.allSatisfy({ (0...614_400_000).contains($0.start) && (1...614_400_000).contains($0.duration) }) else { return }
        stepChord = StepChord()
        insert(notes, at: entryTick)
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
        guard (workspace?.editingSound != true && workspace?.sketchDirection == nil)
                || (textEditing && NSApp?.keyWindow?.firstResponder is NSTextView) else { return false }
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
