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
    case midi = "mid", xml = "musicxml", audio
}

extension Workspace {
    private func commitEditing(preservingProse: Bool = false) -> Bool {
        NSApp?.mainWindow?.commitScoreText(preservingProse: preservingProse)
        return commitPluginEdits?() != false
    }

    func prepareToReplace() -> Bool {
        guard sketchDirection == nil else {
            showNotice("Apply or cancel the sketch direction first.")
            return false
        }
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

    func newEmptyProject() {
        guard prepareToReplace() else { return }
        replace(with: Score())
    }

    func newFromEnsemble() {
        guard prepareToReplace() else { return }
        replace(with: score.newFromEnsemble())
    }

    @discardableResult
    func newFromPalette(_ palette: InstrumentPalette) throws -> Bool {
        sounds.reload()
        if let problem = sounds.problem { throw ScoreError.invalid(problem) }
        guard sounds.library.palettes.contains(palette) else {
            throw ScoreError.invalid("This palette changed in the library. Select the latest version.")
        }
        let next = try Score(tracks: sounds.library.tracks(for: palette))
        try next.validate()
        guard prepareToReplace() else { return false }
        return replace(with: next)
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

    private func destination(_ ext: String, title: String, name: String, bounce: BounceOptions? = nil) -> URL? {
        let panel = NSSavePanel()
        panel.title = title
        if let type = UTType(filenameExtension: ext) { panel.allowedContentTypes = [type] }
        panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-") + "." + ext
        panel.canCreateDirectories = true
        bounce?.configure(panel)
        panel.directoryURL = fileURL?.deletingLastPathComponent()
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    @discardableResult
    func save(as saveAs: Bool = false) -> Bool {
        guard commitEditing(preservingProse: true) else { return false }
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
        if action == .poll, sketchDirection != nil || (stamp != nil && stamp == fileStamp) { return false }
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
        export(.audio, aux: aux)
    }

    func export(_ format: ExportFormat, part: Track? = nil, loop: Bool = false, aux: AuxChannel? = nil) {
        guard renderJob == nil else { return }
        guard commitEditing() else { return }
        let snapshot = format == .audio ? score.resolvingMissingInstruments() : score
        if format == .audio {
            let missing = score.tracks.filter { track in
                (part == nil || track.id == part?.id) && track.instrument?.bypass == false && track.currentSound.unavailable
            }
            if !missing.isEmpty {
                let alert = NSAlert()
                alert.messageText = "Bounce with built-in instruments?"
                alert.informativeText = missing.map { "\($0.name) · \($0.currentSound.sourceName) missing, using \($0.currentSound.fallbackName)" }
                    .joined(separator: "\n")
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Bounce with Fallbacks")
                guard alert.runModal() == .alertSecondButtonReturn else { return }
            }
        }
        let name = [snapshot.title, part?.name, aux?.name].compactMap { $0 }.joined(separator: " — ")
        let options = format == .audio ? BounceOptions(snapshot, format: lastBounceFormat, aux: aux, loop: loop) : nil
        guard let url = destination(options?.format.fileExtension ?? format.rawValue,
                                    title: options == nil ? "Export Score" : "Bounce Audio", name: name, bounce: options)
        else { return }
        let bounce = options?.selection
        if let bounce { lastBounceFormat = bounce.format }
        renderJob = url.lastPathComponent
        Task {
            defer { renderJob = nil }
            do {
                if let bounce {
                    let stats = try await Mixdown.render(snapshot, to: url, trackID: part?.id,
                                                         loop: bounce.loop, output: bounce.output, format: bounce.format)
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
