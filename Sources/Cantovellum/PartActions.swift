import AppKit
import ScoreCore

extension Workspace {
    func addTrack() {
        configureInstruments()
    }

    @discardableResult
    func addInstrument(_ preset: SoundPreset) throws -> Bool {
        try preset.requireCapturedPatch()
        var part = try preset.makeTrack()
        part.name = Self.availablePartName(part.name, in: score.tracks.map(\.name))
        if !preset.unavailable {
            guard sounds.approve(preset, for: Track(name: part.name, program: part.program), review: reviewPlugins) else { return false }
        }
        insertTrack(part, after: selectedTrackID)
        return score.tracks.contains(where: { $0.id == part.id })
    }

    static func availablePartName(_ name: String, in existing: [String]) -> String {
        let used = Set(existing.map { $0.lowercased() })
        var next = name
        var suffix = 2
        while used.contains(next.lowercased()) {
            next = "\(name) \(suffix)"
            suffix += 1
        }
        return next
    }

    func addTrack(program: Int, drumKit: Bool = false) {
        var part = makePart(Instrument.lookup(program))
        if program == DrumKit.program, drumKit != (part.currentSound.isDrumKit || part.currentSound.isBBCDrumKit) {
            let sound = drumKit ? SoundPreset.drumKit : .builtIn(program: program)
            part.name = sound.writtenInstrument.name
            part.clef = sound.writtenInstrument.clef
            do { try part.applySound(sound) }
            catch { report(error.localizedDescription); return }
        }
        part.name = Self.availablePartName(part.name, in: score.tracks.map(\.name))
        insertTrack(part, after: selectedTrackID)
    }

    private func insertTrack(_ part: Track, after id: String) {
        var part = part
        part.restrictSends(to: score.auxes)
        let index = score.tracks.firstIndex { $0.id == id }.map { $0 + 1 } ?? score.tracks.count
        edit("Add Part") { $0.tracks.insert(part, at: index) }
        guard score.tracks.contains(where: { $0.id == part.id }) else { return }
        selectTrack(part.id)
        restSelected = true
    }

    func duplicateTrack(_ id: String) {
        guard commitPluginEdits?() != false, let part = score.tracks.first(where: { $0.id == id }) else { return }
        insertTrack(part.duplicate(), after: id)
    }

    func moveTrack(_ id: String, by offset: Int) {
        guard let index = score.tracks.firstIndex(where: { $0.id == id }),
              score.tracks.indices.contains(index + offset) else { return }
        edit("Move Part") { $0.tracks.swapAt(index, index + offset) }
    }

    func renameTrack(_ track: Track) {
        let alert = NSAlert()
        alert.messageText = "Rename “\(track.name)”"
        alert.informativeText = "The assigned instrument stays the same."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 270, height: 25))
        field.stringValue = track.name
        field.setAccessibilityLabel("Part name")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { editTrack(track.id, "Rename Part") { $0.name = name } }
    }

    func requestTrackRemoval(_ id: String) {
        guard let track = score.tracks.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = "Remove “\(track.name)”?"
        let notes = track.notes.count == 1 ? "1 note" : "\(track.notes.count) notes"
        alert.informativeText = "This removes \(notes), automation and sound settings from this score. You can undo the removal."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Remove Part").hasDestructiveAction = true
        if alert.runModal() == .alertSecondButtonReturn { removeTrack(id) }
    }

    func removeTrack(_ id: String) {
        guard finishPluginEdits(for: id), let index = score.tracks.firstIndex(where: { $0.id == id }) else { return }
        let track = score.tracks[index]
        let selected = selectedTrackID == id
        edit("Remove Part") { $0.tracks.remove(at: index) }
        if selected, !score.tracks.isEmpty { selectTrack(score.tracks[min(index, score.tracks.count - 1)].id) }
        showNotice("Removed “\(track.name)”")
    }

    func partMenu(_ track: Track) -> NSMenu {
        let menu = NSMenu(title: track.name)
        menu.command("Part Settings…") { self.showPartSettings(track.id) }
        menu.command("Rename Part…") { self.renameTrack(track) }
        menu.command("Instrument Setup…") { self.editSound(trackID: track.id) }
        menu.addItem(.separator())
        menu.command("Duplicate Part") { self.duplicateTrack(track.id) }
        menu.command("Move Part Up", enabled: { self.score.tracks.first?.id != track.id }) {
            self.moveTrack(track.id, by: -1)
        }
        menu.command("Move Part Down", enabled: { self.score.tracks.last?.id != track.id }) {
            self.moveTrack(track.id, by: 1)
        }
        menu.command("Select All Notes") {
            self.selectTrack(track.id)
            self.selectAllNotes()
        }
        menu.command("Bounce Part…", enabled: { self.renderJob == nil }) { self.export(.audio, part: track) }
        menu.addItem(.separator())
        menu.command("Remove Part…") { self.requestTrackRemoval(track.id) }
        return menu
    }

    func noteMenu(_ note: Note, on track: Track) -> NSMenu {
        if !correcting || selectedTrackID != track.id || !selectedNoteIDs.contains(note.id) {
            chooseTool(.pointer)
            selectNote(note.id, trackID: track.id)
        }
        let menu = NSMenu()
        menu.command("Note Properties…", "i") { self.showNoteProperties() }
        menu.command("Move Playhead to Selection") {
            if let tick = self.selectedNotes.map(\.start).min() { self.seek(to: tick) }
        }
        menu.command("Cycle Selected Notes", enabled: { !self.isPreviewing }) { self.loopSelection() }
        menu.addItem(.separator())
        menu.command("Duplicate Notes") { self.duplicateSelection() }
        menu.command("Delete") { self.deleteSelection() }
        return menu
    }
}
