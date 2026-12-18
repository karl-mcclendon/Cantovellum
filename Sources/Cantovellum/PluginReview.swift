import AppKit
import Orchestra
import ScoreCore

struct PluginReview {
    struct Assignment {
        let track: Int
        let name: String
        let insert: Int?
        let plugin: Plugin
        let previous: Plugin?

        var role: String { insert.map { "Insert \($0)" } ?? "Instrument" }
        var codes: String { "\(plugin.type)/\(plugin.subtype)/\(plugin.manufacturer)" }

        private var state: String {
            let value = plugin.state.map { "\($0.count.formatted()) bytes" } ?? "Default"
            return previous != nil && previous?.state != plugin.state ? "Preset changed (\(value))" : "Preset (\(value))"
        }

        func description(installed: [Plugin]) -> String {
            let match = installed.first {
                $0.type == plugin.type && $0.subtype == plugin.subtype && $0.manufacturer == plugin.manufacturer
            }
            let status = plugin.bypass ? "Bypassed" : "Enabled"
            let title = match.map { clean($0.name) } ?? "Not found locally"
            return """
            Part \(track)   \(clean(name))   ·   \(role)
            \(codes)   ·   \(title)
            Score label “\(clean(plugin.name))”   ·   \(state)   ·   \(status)
            """
        }
    }

    let fileName: String
    let revision: Int
    let assignments: [Assignment]
    let librarySound: String?

    init?(_ incoming: Score, comparingTo previous: Score?, url: URL?, librarySound: String? = nil,
          loadLibrary: () -> SoundLibrary? = { nil }) {
        lazy var library = loadLibrary()
        let tracks = Dictionary(uniqueKeysWithValues: (previous?.tracks ?? []).map { ($0.id, $0) })
        var changes: [Assignment] = []
        for (index, track) in incoming.tracks.enumerated() {
            let old = tracks[track.id]
            if let unit = track.instrument, unit != old?.instrument, library?.allowsInstrument(unit) != true {
                changes.append(Assignment(track: index + 1, name: track.name, insert: nil, plugin: unit, previous: old?.instrument))
            }
            for (slot, unit) in track.effects.enumerated() {
                let last = old.flatMap { $0.effects.indices.contains(slot) ? $0.effects[slot] : nil }
                if unit != last {
                    changes.append(Assignment(track: index + 1, name: track.name, insert: slot + 1, plugin: unit, previous: last))
                }
            }
        }
        guard !changes.isEmpty else { return nil }
        self.fileName = clean(url?.lastPathComponent ?? incoming.title)
        self.revision = incoming.revision
        self.assignments = changes
        self.librarySound = librarySound
    }

    @MainActor
    func confirm() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        if let librarySound {
            alert.messageText = "Review Audio Unit from Sound Library"
            alert.informativeText = "“\(clean(librarySound))” can run an installed plug-in and apply its saved settings. Trust this preset only if you recognize its source. Approval lasts for this session."
        } else {
            alert.messageText = "Review Audio Unit changes before reloading"
            alert.informativeText = """
            “\(fileName)”   ·   Revision \(revision)

            Playing, auditioning, editing or exporting audio can run installed plug-ins and apply saved presets. Continue only if you trust the source of this score and its changes.
            """
        }
        let installed = AUHost.available()
        let details = NSTextView()
        details.isEditable = false
        details.isSelectable = true
        details.drawsBackground = false
        details.isHorizontallyResizable = false
        details.isVerticallyResizable = true
        details.textContainerInset = NSSize(width: 5, height: 7)
        details.font = .systemFont(ofSize: 12)
        details.string = assignments.map { $0.description(installed: installed) }.joined(separator: "\n\n")
        details.setAccessibilityLabel("Audio Units and presets")
        let pane = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: CGFloat(min(245, 88 * assignments.count))))
        pane.hasVerticalScroller = true
        pane.autohidesScrollers = true
        pane.borderType = .bezelBorder
        details.frame = NSRect(origin: .zero, size: pane.contentSize)
        details.textContainer?.widthTracksTextView = true
        details.autoresizingMask = [.width]
        pane.documentView = details
        details.sizeToFit()
        alert.accessoryView = pane
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: librarySound != nil ? "Trust Sound" : "Trust and Reload")
        return alert.runModal() == .alertSecondButtonReturn
    }
}

private func clean(_ label: String) -> String {
    let characters = label.unicodeScalars.prefix(96).filter {
        !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)
    }
    return String(String.UnicodeScalarView(characters))
}
