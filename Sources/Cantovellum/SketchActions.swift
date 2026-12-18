import AppKit
import ScoreCore

extension Motif {
    func pianoScore(in document: Score) -> Score {
        let bass = Set(bassNoteIDs)
        let staves = [
            Track(id: "treble", name: "Treble staff", clef: .treble, notes: notes.filter { !bass.contains($0.id) }),
            Track(id: "bass", name: "Bass staff", clef: .bass, notes: notes.filter { bass.contains($0.id) })
        ]
        let bars = max(length == nil ? 2 : 1, (durationTicks + document.ticksPerBar - 1) / document.ticksPerBar)
        return Score(id: "\(document.id)/\(id)", title: sketchTitle, tempo: document.tempo,
                     numerator: document.numerator, denominator: document.denominator, key: document.key,
                     mode: document.mode, bars: bars, tracks: staves)
    }

    mutating func applyPianoNotes(_ piano: Score) {
        let current = piano.tracks.flatMap(\.notes)
        var byID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        let retained = notes.compactMap { byID.removeValue(forKey: $0.id) }
        notes = retained + current.filter { byID[$0.id] != nil }
        let bass = piano.tracks.filter { $0.clef == .bass }.flatMap { $0.notes.map(\.id) }
        if Set(bassNoteIDs) != Set(bass) { bassNoteIDs = bass }
        if let length, lastNoteEnd > length { self.length = lastNoteEnd }
    }
}

extension Workspace {
    var selectedSketch: Motif? { score.motifs.first { $0.id == sketchID } }

    func openSketch(_ id: String) {
        guard score.motifs.contains(where: { $0.id == id }) else { return }
        endTextEdit()
        stopPreview()
        sketchID = id
        if panel == .sketchbook { syncPianoEditor() }
        else { panel = .sketchbook }
    }

    private func releasePianoEditor() {
        guard let editor = pianoEditor else { return }
        stopPreview()
        editor.onEdited = nil
        editor.setStepSource(.off)
        editor.stop()
        pianoEditor = nil
    }

    func syncPianoEditor() {
        guard !isPianoSketch else { return }
        guard panel == .sketchbook, let sketch = selectedSketch ?? score.motifs.first else {
            releasePianoEditor()
            return
        }
        if sketchID != sketch.id { sketchID = sketch.id }
        var next = sketch.pianoScore(in: score)
        if let editor = pianoEditor, editor.score.id == next.id {
            if sketch.notes.isEmpty && (editor.isPlaying || editor.isLoading) { editor.stop() }
            let current = editor.score
            next.loopEnabled = current.loopEnabled
            next.loopIntro = current.loopIntro
            if current.loopEnd < current.lengthTicks { next.loopEnd = min(next.lengthTicks, current.loopEnd) }
            if current.loopStart < next.loopEnd { next.loopStart = current.loopStart }
            editor.updatePianoScore(next)
            return
        }
        releasePianoEditor()
        let editor = Workspace(score: next, sounds: sounds, isPianoSketch: true)
        editor.onEdited = { [weak self, weak editor] piano, cursor in
            guard let self, let editor, self.pianoEditor === editor,
                  let index = self.score.motifs.firstIndex(where: { $0.id == self.sketchID }) else { return }
            var updated = self.score.motifs[index]
            updated.applyPianoNotes(piano)
            guard updated != self.score.motifs[index] else { return }
            self.edit("Edit Sketch Notes", piano: cursor) { $0.motifs[index] = updated }
            if self.selectedSketch != updated { self.syncPianoEditor() }
        }
        pianoEditor = editor
    }

    private func addSketch(_ draft: Motif, action: String, source: Passage? = nil) {
        var sketch = draft
        var suffix = 2
        let existing = Set(score.motifs.map(\.sketchTitle))
        while existing.contains(sketch.sketchTitle) {
            sketch.name = "\(draft.sketchTitle) \(suffix)"
            suffix += 1
        }
        edit(action) {
            $0.motifs.append(sketch)
            if let source { $0.passages.append(source) }
        }
        openSketch(sketch.id)
    }

    func newSketch() {
        addSketch(Motif(name: "Untitled sketch", length: score.ticksPerBar * 2), action: "New Sketch")
    }

    func duplicateSketch() {
        guard let selectedSketch else { return }
        addSketch(selectedSketch.duplicate(), action: "Duplicate Sketch")
    }

    func captureSketch() {
        guard panel.hasScoreTimeline, let track = selectedTrack,
              let capture = score.capture(selectedNotes, on: track) else { return }
        addSketch(capture.sketch, action: "Save Selection as Sketch", source: capture.passage)
    }

    func requestSketchRemoval() {
        guard let sketch = selectedSketch else { return }
        let alert = NSAlert()
        alert.messageText = "Remove “\(sketch.sketchTitle)”?"
        alert.informativeText = "This removes the sketch and its links. The score and spotting notes stay intact."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Remove Sketch").hasDestructiveAction = true
        if alert.runModal() == .alertSecondButtonReturn { removeSketch(sketch.id) }
    }

    func removeSketch(_ id: String) {
        guard let index = score.motifs.firstIndex(where: { $0.id == id }) else { return }
        let selected = sketchID == id
        edit("Remove Sketch") { $0.motifs.remove(at: index) }
        if selected && !score.motifs.isEmpty {
            openSketch(score.motifs[min(index, score.motifs.count - 1)].id)
        }
    }

    func setSketchBars(_ bars: Int) {
        guard (1...10_000).contains(bars),
              let index = score.motifs.firstIndex(where: { $0.id == sketchID }) else { return }
        let ticks = bars * score.ticksPerBar
        guard score.motifs[index].lastNoteEnd <= ticks else {
            showNotice("Move or remove notes beyond the new end first.")
            return
        }
        edit("Change Sketch Length") { $0.motifs[index].length = ticks }
    }

    func setSketchText(_ value: String, in id: String, title: Bool = false) {
        guard let index = score.motifs.firstIndex(where: { $0.id == id }) else { return }
        if title {
            editText("Rename Sketch", key: "sketch-name-\(id)") { $0.motifs[index].name = value }
        } else {
            editText("Edit Sketch Text", key: "sketch-text-\(id)") { $0.motifs[index].text = value }
        }
    }

    var sketchTarget: Spot? {
        if let spotID, let chosen = score.spots.first(where: { $0.id == spotID }) { return chosen }
        let spots = orderedSpots
        return spots.first { $0.motifID == sketchID } ?? spots.first
    }

    func sketchInsertionTick(spotID: String?) -> Int? {
        guard let spotID else { return returnPosition }
        return score.spots.first { $0.id == spotID }?.start(in: score)
    }

    func togglePianoAudition(_ sketch: Motif) {
        guard isPianoSketch else { return }
        if isPlaying || isLoading { stop(); return }
        guard !sketch.notes.isEmpty else { return }
        seek(to: 0)
        if score.loopEnabled { togglePlayback() }
        else { listen(to: score, from: 0, to: sketch.durationTicks) }
    }

    func sketchPreview(at spot: Spot) throws -> Score {
        try sketchAudition(at: spot).score
    }

    private func sketchAudition(at spot: Spot) throws -> (score: Score, range: Range<Int>) {
        let source = panel == .sketchbook ? selectedSketch : score.motifs.first { $0.id == spot.motifID }
        guard let source else { throw ScoreError.invalid("Add piano notes to try this sketch.") }
        return try score.audition(source, at: spot)
    }

    func trySketch(at spot: Spot) {
        do {
            let preview = try sketchAudition(at: spot)
            listen(to: preview.score, from: preview.range.lowerBound, to: preview.range.upperBound)
        } catch {
            showNotice(error.localizedDescription)
        }
    }

    @discardableResult
    func insertSketch(on trackID: String, spotID: String?) -> Bool {
        guard let sketch = selectedSketch, !sketch.notes.isEmpty,
              let tick = sketchInsertionTick(spotID: spotID) else { return false }
        do {
            var result = score
            try result.placeMotif(sketch.id, on: trackID, at: tick, spotID: spotID)
            try result.validate()
            guard let passage = result.passages.last else { return false }
            edit("Insert Sketch") { $0 = result }
            guard score.passages.contains(passage) else { return false }
            openPassage(passage)
            return true
        } catch {
            showNotice(error.localizedDescription)
            return false
        }
    }
}
