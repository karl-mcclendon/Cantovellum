import AppKit
import Interchange
import Orchestra
import ScoreCore
import UniformTypeIdentifiers

struct FileStamp: Equatable {
    let date: Date
    let size: Int
    let number: UInt64
    let volume: UInt64

    init?(_ url: URL) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path),
              let date = attrs[.modificationDate] as? Date,
              let size = attrs[.size] as? NSNumber,
              let number = attrs[.systemFileNumber] as? NSNumber,
              let volume = attrs[.systemNumber] as? NSNumber else { return nil }
        self.date = date
        self.size = size.intValue
        self.number = number.uint64Value
        self.volume = volume.uint64Value
    }

    static func sameFile(_ original: URL?, _ destination: URL) -> Bool {
        guard let original else { return false }
        if original.standardizedFileURL == destination.standardizedFileURL { return true }
        guard let source = FileStamp(original), let target = FileStamp(destination) else { return false }
        return source.number == target.number && source.volume == target.volume
    }
}

enum DiskWarning: String {
    case changed = "File changed on disk. Save a copy or reload."
    case plugins = "Audio Unit changes need review before reloading."
    case unreadable = "Cannot read the file on disk. Save a copy to preserve this score."
}

enum ExportFormat: String {
    case midi = "mid", xml = "musicxml", wav = "wav"
}

extension Workspace {
    private func commitEditing() -> Bool {
        NSApp?.mainWindow?.makeFirstResponder(nil)
        return commitPluginEdits?() != false
    }

    func prepareToReplace() -> Bool {
        guard !hasUnsavedSoundDraft || confirmDiscardSound() else { return false }
        guard commitEditing() else { return false }
        guard isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to “\(score.title)”?"
        alert.informativeText = "Discarding changes will remove your unsaved edits."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let discard = alert.addButton(withTitle: "Discard")
        discard.hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    func newProject(demo: Bool = false) {
        guard prepareToReplace() else { return }
        var next = demo ? Score.demo() : Score.empty()
        if !demo { next.tracks = [sounds.makePart(Instrument.lookup(0))] }
        replace(with: next)
    }

    func newFromEnsemble() {
        guard prepareToReplace() else { return }
        replace(with: score.newFromEnsemble())
    }

    @discardableResult
    func open(_ url: URL) -> Bool {
        guard prepareToReplace() else { return false }
        do {
            let ext = url.pathExtension.lowercased()
            if ["xml", "musicxml", "mid", "midi"].contains(ext) {
                guard replace(with: try InterchangeIO.read(url), imported: true) else { return false }
                showNotice("Imported \(url.lastPathComponent)")
            } else {
                guard try readProject(url, for: .open) else { return false }
                NSDocumentController.shared.noteNewRecentDocumentURL(url)
            }
            return true
        } catch {
            report(error.localizedDescription)
            return false
        }
    }

    func chooseProject(importing: Bool = false) {
        let panel = NSOpenPanel()
        panel.title = importing ? "Import MIDI or MusicXML" : "Open Score"
        panel.allowedContentTypes = (importing ? ["mid", "midi", "musicxml", "xml"] : ["canto"]).compactMap {
            UTType(filenameExtension: $0)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url)
    }

    private func destination(_ ext: String, title: String, name: String, accessory: NSView? = nil) -> URL? {
        let panel = NSSavePanel()
        panel.title = title
        if let type = UTType(filenameExtension: ext) { panel.allowedContentTypes = [type] }
        panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-") + "." + ext
        panel.canCreateDirectories = true
        panel.accessoryView = accessory
        panel.directoryURL = fileURL?.deletingLastPathComponent()
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    @discardableResult
    func save(as saveAs: Bool = false) -> Bool {
        guard commitEditing() else { return false }
        let target = saveAs || fileURL == nil
            ? destination("canto", title: "Save Score", name: score.title)
            : fileURL
        guard let url = target else { return false }
        do {
            try persist(to: url)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            return true
        } catch {
            report(error.localizedDescription)
            return false
        }
    }

    func persist(to url: URL) throws {
        let sameFile = FileStamp.sameFile(fileURL, url)
        var expected: Int?
        if sameFile {
            guard let disk = try? ScoreStore.load(url), matchesBaseline(disk) else {
                if diskWarning != .plugins { diskWarning = .changed }
                throw ScoreError.invalid("The file changed or was removed. Use Save As to keep your edits in a separate file, or reload the disk version.")
            }
            expected = score.revision
        } else if FileManager.default.fileExists(atPath: url.path) {
            expected = try ScoreStore.load(url).revision
        }
        let saved = try ScoreStore.save(score, to: url, expectedRevision: expected, allowReplacement: !sameFile && expected != nil)
        didSave(saved, to: url)
    }

    enum DocumentRead { case open, reload, poll, review }

    @discardableResult
    func readProject(_ url: URL, for action: DocumentRead, load: (URL) throws -> Score = ScoreStore.load) throws -> Bool {
        let stamp = FileStamp(url)
        if action == .poll, let stamp, stamp == fileStamp { return false }
        let disk = try load(url)
        if action == .poll {
            if matchesBaseline(disk) {
                fileStamp = stamp
                diskWarning = nil
                return false
            }
            guard !isDirty, closePluginEditors == nil else {
                if diskWarning != .changed { diskWarning = .changed }
                return false
            }
        }
        return replace(with: disk, url: url, stamp: stamp, action: action)
    }

    func checkForChanges() {
        guard let fileURL else { return }
        do {
            try readProject(fileURL, for: .poll)
        } catch {
            if diskWarning != .unreadable { diskWarning = .unreadable }
        }
    }

    func reload(review: Bool = false) {
        guard let fileURL else { return }
        guard commitEditing() else { return }
        if isDirty {
            let alert = NSAlert()
            alert.messageText = "Reload “\(fileURL.lastPathComponent)”?"
            alert.informativeText = "Reloading discards your unsaved edits. Use Save As to keep a copy first."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Reload").hasDestructiveAction = true
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        do {
            try readProject(fileURL, for: review && !isDirty ? .review : .reload)
        } catch {
            report(error.localizedDescription)
        }
    }

    func exportAux(_ aux: AuxChannel) {
        export(.wav, aux: aux)
    }

    func export(_ format: ExportFormat, part: Track? = nil, loop: Bool = false, aux: AuxChannel? = nil) {
        guard renderJob == nil else { return }
        guard commitEditing() else { return }
        let snapshot = score
        let name = [snapshot.title, part?.name, aux?.name].compactMap { $0 }.joined(separator: " — ")
        let options = format == .wav ? BounceOptions(snapshot, aux: aux, loop: loop) : nil
        guard let url = destination(format.rawValue, title: format == .wav ? "Bounce Audio" : "Export Score",
                                    name: name, accessory: options?.view)
        else { return }
        renderJob = url.lastPathComponent
        Task {
            defer { renderJob = nil }
            do {
                if format == .wav {
                    let stats = try await Mixdown.render(snapshot, to: url, trackID: part?.id,
                                                         loop: options?.cycle.state == .on, output: options?.output ?? .mix)
                    let peak = stats.peakDBFS.map { String(format: "%.1f dBFS", $0) } ?? "−∞ dBFS"
                    let clips = stats.clippedSamples == 1 ? "1 clipped sample" : "\(stats.clippedSamples.formatted()) clipped samples"
                    showNotice("Peak \(peak)   ·   \(clips)   ·   Exported \(url.lastPathComponent)")
                } else {
                    try await Task.detached { try InterchangeIO.write(snapshot, to: url) }.value
                    showNotice("Exported \(url.lastPathComponent)")
                }
            } catch {
                if let issue = error as? PlaybackIssue, score == snapshot {
                    playbackIssue = issue
                } else {
                    report((error as? PlaybackIssue)?.message(in: snapshot) ?? error.localizedDescription)
                }
            }
        }
    }
}

@MainActor
private struct BounceOptions {
    let view: NSStackView
    let cycle = NSButton(checkboxWithTitle: "Cycle only", target: nil, action: nil)
    private let buses = NSPopUpButton()
    private let outputs: [MixOutput]
    var output: MixOutput { outputs[buses.indexOfSelectedItem] }

    init(_ score: Score, aux: AuxChannel?, loop: Bool) {
        outputs = [.mix, .dry, .wet] + score.auxes.map { .aux($0.id) }
        buses.addItems(withTitles: ["Full Mix", "Dry (Parts Only)", "Wet (Returns Only)"])
        for (index, channel) in score.auxes.enumerated() {
            buses.addItem(withTitle: "Aux \(index + 1) — \(channel.name)")
        }
        if let aux, let index = outputs.firstIndex(of: .aux(aux.id)) { buses.selectItem(at: index) }
        buses.setAccessibilityLabel("Bounce output")
        cycle.state = loop ? .on : .off
        view = NSStackView(views: [NSTextField(labelWithString: "Output"), buses, cycle])
        view.spacing = 12
        view.edgeInsets = .init(top: 8, left: 12, bottom: 8, right: 12)
        view.setFrameSize(view.fittingSize)
    }
}
