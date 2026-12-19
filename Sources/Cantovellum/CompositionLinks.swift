import AppKit
import ScoreCore

extension Score {
    static func elapsedTime(_ seconds: Double) -> String {
        guard let ms = Int(exactly: (seconds * 1000).rounded()), ms >= 0 else { return "—" }
        return String(format: "%02ld:%02ld.%03ld", ms / 60_000, ms / 1000 % 60, ms % 1000)
    }

    func bars(containing notes: [Note]) -> ClosedRange<Int>? {
        guard let first = notes.map(\.start).min(),
              let last = notes.map({ $0.start + $0.duration - 1 }).max() else { return nil }
        return (first / ticksPerBar + 1)...(last / ticksPerBar + 1)
    }
}

extension ClosedRange where Bound == Int {
    var barNumbers: String { lowerBound == upperBound ? "\(lowerBound)" : "\(lowerBound)–\(upperBound)" }
}

extension Workspace {
    func openPassage(_ passage: Passage) {
        guard let track = score.tracks.first(where: { $0.id == passage.trackID }) else { return }
        let ids = Set(passage.noteIDs)
        let notes = track.notes.filter { ids.contains($0.id) }
        guard let start = notes.map(\.start).min() else { return }
        if !panel.hasScoreTimeline { panel = .score }
        if let id = passage.spotID { spotID = id }
        selectTrack(track.id)
        chooseTool(.pointer)
        selectedNoteIDs = Set(notes.map(\.id))
        entryTick = start
        seek(to: start)
    }

    func passageLabel(_ passage: Passage) -> String {
        guard let track = score.tracks.first(where: { $0.id == passage.trackID }) else { return "Missing part" }
        let ids = Set(passage.noteIDs)
        guard let bars = score.bars(containing: track.notes.filter { ids.contains($0.id) }) else { return track.name }
        return "\(track.name) · \(bars.barNumbers)"
    }

    func linkSelection(motifID: String? = nil, spotID: String? = nil) {
        let ids = selectedNotes.map(\.id)
        guard !ids.isEmpty, motifID != nil || spotID != nil else { return }
        let passage = Passage(motifID: motifID, spotID: spotID, trackID: selectedTrackID, noteIDs: ids)
        let selected = Set(ids)
        guard !score.passages.contains(where: {
            $0.motifID == motifID && $0.spotID == spotID && $0.trackID == selectedTrackID && selected == Set($0.noteIDs)
        }) else { showNotice("This selection is already linked."); return }
        edit("Link Passage") { $0.passages.append(passage) }
    }

    func unlinkPassage(_ passage: Passage) {
        edit("Unlink Passage") { $0.passages.removeAll { $0.id == passage.id } }
    }

    var referenceTitle: String {
        isDirty || fileURL == nil ? "Save & Copy Reference" : "Copy Reference"
    }

    func referenceText(selection: Bool = false) -> String? {
        guard let (title, data) = referenceData(selection: selection) else { return nil }
        return title + "\n" + String(decoding: data, as: UTF8.self)
    }

    func referenceData(selection: Bool = false) -> (String, Data)? {
        guard let fileURL, !isDirty else { return nil }
        var fields: [String: Any] = ["file": fileURL.lastPathComponent, "projectId": score.id,
                                     "revision": score.revision, "compact": true]
        var title = score.title
        if panel == .sketchbook, let sketch = selectedSketch {
            fields["motif"] = sketch.id
            title += " · \(sketch.sketchTitle)"
            if let pianoEditor, !pianoEditor.selectedNoteIDs.isEmpty {
                fields["noteIDs"] = pianoEditor.selectedNoteIDs.sorted()
            }
        } else if panel == .brief {
            fields["field"] = "brief"
            title += " · Scoring brief"
        } else if panel == .spotting, !selection, let spot = selectedSpot {
            fields["spot"] = spot.id
            title += " · \(spot.displayTitle) · \(Score.elapsedTime(spot.elapsed(in: score)))"
        } else if panel.editsParts || (panel == .spotting && selection), let part = selectedTrack {
            title += " · \(part.name)"
            fields["track"] = part.id
            if let bars = score.bars(containing: selectedNotes) {
                fields["bars"] = "\(bars.lowerBound)-\(bars.upperBound)"
                fields["noteIDs"] = selectedNoteIDs.sorted()
                title += " · \(bars.barNumbers)"
            } else {
                fields["tick"] = returnPosition
                title += " · \(score.compositionTime(returnPosition))"
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        return (title, data)
    }

    func copyReference() { copyReference(selection: false) }

    func copyReference(selection: Bool, to pasteboard: NSPasteboard = .general) {
        NSApp?.mainWindow?.commitScoreText(preservingProse: true)
        if isDirty || fileURL == nil {
            guard save() else { return }
        }
        guard let reference = referenceText(selection: selection) else { return }
        pasteboard.clearContents()
        guard pasteboard.setString(reference, forType: .string) else {
            showNotice("Couldn’t copy the reference. Try again.")
            return
        }
        showNotice("Copied reference to revision \(score.revision). Paste it into your agent chat.")
    }
}
