import AppKit
import Orchestra
import ScoreCore
import SwiftUI

extension Score {
    func noteLocation(_ note: Note) -> String {
        let beat = Score.ppq * 4 / denominator
        let offset = note.start % beat
        let extra = offset == 0 ? "" : " + \(offset)t"
        let pitch = note.spelling ?? pitchName(note.pitch)
        return "\(pitch) · bar \(note.start / ticksPerBar + 1), beat \(note.start % ticksPerBar / beat + 1)\(extra)"
    }
}

struct InspectorView: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        if let index = workspace.score.tracks.firstIndex(where: { $0.id == workspace.selectedTrackID }) {
            let track = workspace.score.tracks[index]
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PartInspector(track: track, index: index)
                    if workspace.panel != .mixer {
                        NoteInspector(track: track, notes: workspace.selectedNotes)
                            .id(workspace.selectedNoteIDs)
                    }
                    InspectorSection("Channel") {
                        if workspace.panel == .mixer {
                            HStack {
                                Text("Volume").foregroundStyle(.secondary)
                                Spacer()
                                DecibelField(label: "Volume in decibels", level: track.volume, limit: 1) {
                                    workspace.adjust(.volume(track.id), to: $0)
                                }
                                .frame(width: 80)
                            }
                        } else {
                            VolumeSlider(track: track)
                        }
                        PanDial(track: track)
                    }
                    if !workspace.score.auxes.isEmpty {
                        InspectorSection("Sends") {
                            ChannelSends(track: track)
                        }
                    }
                    InspectorSection("Audio FX") {
                        InsertSlots(track: track)
                    }
                }
                .id(track.id)
                .font(.system(size: 12))
                .controlSize(.small)
            }
        } else {
            Button("Add Part", systemImage: "plus", action: workspace.addTrack)
        }
    }
}

private struct InspectorSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold))
                .tracking(1.15)
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)
            content()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Color.studioLine.frame(height: 1) }
    }
}

private struct PartInspector: View {
    @EnvironmentObject private var workspace: Workspace
    let track: Track
    let index: Int

    var body: some View {
        let color = workspace.panel == .mixer ? MixerFamily(track).color : Color.trackColor(index)
        VStack(spacing: 9) {
            HStack(spacing: 7) {
                Text(String(format: "%02d", index + 1))
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.studioBase)
                    .padding(.horizontal, 6)
                    .frame(height: 20)
                    .background(color, in: RoundedRectangle(cornerRadius: 4))
                InspectorValue(label: "Part name", value: track.name, name: true) { text in
                    guard !text.isEmpty else { return }
                    workspace.editTrack(track.id, "Rename Part") { $0.name = text }
                }
                Menu {
                    Button("Add Part", action: workspace.addTrack)
                    Button("Move Part Up") { move(-1) }.disabled(index == 0)
                    Button("Move Part Down") { move(1) }.disabled(index + 1 >= workspace.score.tracks.count)
                    Divider()
                    Button("Bounce Part…") { workspace.export(.audio, part: track) }.disabled(workspace.renderJob != nil)
                    Button("Remove Part…", role: .destructive) { workspace.requestTrackRemoval(track.id) }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 15))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Part actions")
            }
            SoundInspector(track: track)
            HStack(spacing: 8) {
                Picker("Clef", selection: Binding(get: { track.clef }, set: { clef in
                    workspace.editTrack(track.id, "Change Clef") { $0.clef = clef }
                })) {
                    ForEach(Clef.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                Spacer(minLength: 0)
                ChannelSwitches(track: track)
                Button {
                    workspace.auditionPart(track)
                } label: {
                    Image(systemName: "speaker.wave.2.fill").frame(width: 18)
                }
                .buttonStyle(.plain)
                .disabled(workspace.isPlaying || workspace.isLoading)
                .help("Audition instrument")
            }
        }
        .padding(14)
        .background(Color.studioRaised.opacity(0.44))
        .overlay(alignment: .bottom) { Color.studioLine.frame(height: 1) }
    }

    private func move(_ offset: Int) {
        workspace.edit("Move Part") { $0.tracks.swapAt(index, index + offset) }
    }
}

private struct NoteInspector: View {
    @EnvironmentObject private var workspace: Workspace
    let track: Track
    let notes: [Note]
    private var firstTick: Int { notes.map(\.start).min() ?? 0 }
    private var beatTicks: Int { Score.ppq * 4 / workspace.score.denominator }
    private var barTicks: Int { workspace.score.ticksPerBar }
    private var pitchName: String {
        guard let pitch = common(\.pitch) else { return "" }
        if let spelling = common(\.spelling) ?? nil { return spelling }
        return workspace.score.pitchName(pitch)
    }

    var body: some View {
        InspectorSection(notes.isEmpty ? "Notes" : notes.count > 1 ? "\(notes.count) Notes" : "Note") {
            if notes.isEmpty {
                HStack {
                    Text(track.notes.count == 1 ? "1 note" : "\(track.notes.count) notes").foregroundStyle(.secondary)
                    Spacer()
                    Button("Select All") { workspace.selectedNoteIDs = Set(track.notes.map(\.id)) }
                        .disabled(track.notes.isEmpty)
                    Button("Add Note") { workspace.addNoteAtCaret() }
                        .help("Insert a note at the writing position")
                }
            } else {
                let owners = track.articulationControllerIDs
                let attacks = notes.filter { owners[$0.id] == nil }
                pitch
                let hits = drumHits
                if !hits.isEmpty { drumHit(hits) }
                position
                duration
                dynamics
                markings(attacks: attacks)
                articulation(attacks: attacks, owners: owners)
                phrase
                actions
            }
        }
    }

    private var drumHits: [Int: String] {
        let sound = track.currentSound
        if sound.isDrumKit { return sound.auditionRange().hitNames }
        guard sound.isBBCDrumKit, sound.instrument?.bypass == false,
              let hits = sound.techniques.first(where: { $0.name == "Hits" }),
              notes.allSatisfy({ note in
                  let trigger = sound.playback(for: note).trigger
                  return trigger.map(hits.trigger.selects) ?? (sound.selectedTechnique(id: nil)?.id == hits.id)
              }) else { return [:] }
        return sound.auditionRange(for: hits).hitNames
    }

    private func drumHit(_ names: [Int: String]) -> some View {
        row("Drum") {
            Menu(common(\.pitch).flatMap { names[$0] } ?? "Choose hit") {
                ForEach(names.keys.sorted(), id: \.self) { key in
                    Button("\(names[key] ?? "") · \(key)") {
                        workspace.editSelectedNotes("Change Drum Hit") {
                            $0.pitch = key
                            $0.spelling = nil
                        }
                        if let note = workspace.selectedNotes.first { workspace.audition(note: note) }
                    }
                }
            }
            .accessibilityLabel("Drum hit")
        }
    }

    private var pitch: some View {
        row("Pitch") {
            InspectorValue(label: "Pitch", value: pitchName) { text in
                guard let value = Pitch.parse(text) else {
                    workspace.showNotice("Enter a pitch like C4, F♯3 or MIDI 0–127.")
                    return
                }
                workspace.editSelectedNotes("Set Pitch") {
                    $0.pitch = value
                    $0.spelling = Int(text) == nil ? text : nil
                }
                if let note = workspace.selectedNotes.first { workspace.audition(note: note) }
            }
            .help("Enter a note name with octave or MIDI pitch")
            HStack(spacing: 2) {
                ForEach([-12, -1, 1, 12], id: \.self) { amount in
                    Button {
                        workspace.moveSelectedNotes(ticks: 0, semitones: amount)
                    } label: {
                        Text(amount > 0 ? "+\(amount)" : "−\(-amount)")
                            .font(.system(size: 10, weight: .medium))
                            .frame(width: 24, height: 22)
                            .background(Color.studioRaised, in: RoundedRectangle(cornerRadius: 3))
                    }
                    .buttonStyle(.plain)
                    .help("Transpose \(amount) semitones")
                }
            }
        }
    }

    @ViewBuilder private var position: some View {
        row("Position") {
            number("Bar", firstTick / barTicks + 1, 1...workspace.score.bars) {
                move(to: ($0 - 1) * barTicks + firstTick % barTicks)
            }
            number("Beat", firstTick % barTicks / beatTicks + 1, 1...workspace.score.numerator) {
                move(to: firstTick / barTicks * barTicks + ($0 - 1) * beatTicks + firstTick % beatTicks)
            }
            number("Tick in beat", firstTick % beatTicks, 0...(beatTicks - 1)) {
                move(to: firstTick / beatTicks * beatTicks + $0)
            }
        }
        .help("Bar, beat and tick of the earliest selected note")
        row("Start tick") {
            number("Absolute start tick", firstTick, 0...(workspace.score.lengthTicks - 1), move)
        }
    }

    private var duration: some View {
        row("Length") {
            number("Length in ticks", common(\.duration), 1...maxDuration, setLength)
            Menu("Ticks") {
                ForEach([1920, 960, 480, 240, 120, 60, 30], id: \.self) { ticks in
                    Button("1/\(1920 / ticks)   ·   \(ticks)") { setLength(ticks) }
                        .disabled(ticks > maxDuration)
                }
            }
            .frame(width: 68)
            .help("Set a rhythmic duration")
        }
    }

    private var maxDuration: Int {
        workspace.score.lengthTicks - (notes.map(\.start).max() ?? 0)
    }

    private func setLength(_ ticks: Int) {
        workspace.editSelectedNotes("Set Note Length") { $0.duration = ticks }
    }

    @State private var velocity: Double?
    private var dynamics: some View {
        row("Velocity") {
            Slider(value: Binding(get: { velocity ?? Double(notes.first?.velocity ?? 96) },
                                  set: { velocity = $0.rounded() }), in: 1...127) { editing in
                if !editing, let velocity {
                    workspace.editSelectedNotes("Set Velocity") { $0.velocity = Int(velocity) }
                    self.velocity = nil
                }
            }
            number("Velocity", velocity.map { Int($0) } ?? common(\.velocity), 1...127) { value in
                workspace.editSelectedNotes("Set Velocity") { $0.velocity = value }
            }
            .frame(width: 48)
        }
    }

    @ViewBuilder private func markings(attacks: [Note]) -> some View {
        let marks = common(\.marks)
        let title = marks.map { $0.isEmpty ? "None" : $0.map(\.title).joined(separator: " + ") } ?? "Mixed"
        let warning = mappingWarning(for: marks, attacks: attacks)
        row("Markings") {
            Menu {
                MarkingMenuItems(sound: track.currentSound, selected: notes.commonMarks,
                                 normalTitle: "Clear Marks", choose: workspace.toggleWrittenMark)
            } label: {
                Text(title).lineLimit(1).truncationMode(.middle)
            }
            .accessibilityLabel("Written markings")
            .accessibilityValue(title)
            .help("\(title) · Toggle markings on the staff. Clear Marks removes all markings on the selected notes.")
            Button {
                workspace.editSound(trackID: track.id, mark: warning?.written ?? notes.first?.articulation)
            } label: { Image(systemName: "waveform") }
            .accessibilityLabel("Map the selected marking")
            .help("Map the selected marking to a playback articulation")
        }
        if let warning {
            let reason = warning.trigger.kind == .unverified ? "Unverified trigger" : warning.match.title
            Text("\(reason) · \(warning.written.title) → \(warning.technique)")
                .font(.system(size: 11))
                .foregroundStyle(Color.studioLoop)
                .lineLimit(2)
        }
    }

    private func mappingWarning(for marks: [Articulation]?, attacks: [Note]) -> ArticulationMapping? {
        guard let marks, attacks.contains(where: { $0.playbackTechnique == nil }),
              track.instrument?.bypass != true, !track.currentSound.unavailable else { return nil }
        let mappings = (marks.isEmpty ? [.normal] : marks).map(track.currentSound.mapping(for:))
        return mappings.first { $0.trigger.kind == .unverified } ?? mappings.first { $0.match != .exact }
    }

    @ViewBuilder private func articulation(attacks: [Note], owners: [String: String]) -> some View {
        let sound = track.currentSound
        let choices = sound.techniques
        let current = attacks.first?.playbackTechnique
        let mixed = attacks.contains { $0.playbackTechnique != current }
        let name = choices.first { $0.id == current }?.name ?? attacks.first?.playbackTechniqueName
        let title = attacks.isEmpty ? "Tied continuation" : mixed ? "Mixed" :
            current == nil ? "As written" : name ?? "Unavailable"
        let saved = Set(attacks.compactMap(\.playbackTechnique))
        if sound.instrument != nil || !saved.isEmpty || choices.count > 1 {
            let bypassed = sound.instrument?.bypass == true
            let missing = !bypassed && sound.unavailable
            let reset = sound.techniqueReset.trigger
            let playable = Set(choices.compactMap { !missing && sound.canPlay($0.trigger, reset: reset) ? $0.id : nil })
            row("Articulation") {
                Menu {
                    techniqueChoice("As written", id: nil, checked: !mixed && current == nil)
                    if !choices.isEmpty {
                        Divider()
                        ForEach(choices) { item in
                            let enabled = playable.contains(item.id)
                            techniqueChoice(enabled ? item.name : "\(item.name) (unavailable)",
                                            id: item.id, checked: !mixed && item.id == current)
                                .disabled(!enabled)
                        }
                    }
                } label: {
                    Text(title).lineLimit(1).truncationMode(.middle)
                }
                .disabled(attacks.isEmpty || (saved.isEmpty && (choices.isEmpty || missing || bypassed)))
                .accessibilityLabel("Playback articulation")
                .accessibilityValue(title)
                .help("\(title) · Choose an articulation from \(sound.name) without changing the printed markings.")
            }
            if !saved.isSubset(of: playable) {
                let affected = attacks.filter { $0.playbackTechnique.map { !playable.contains($0) } == true }
                Text(unavailableSummary(affected, sound: sound))
                    .font(.system(size: 11)).foregroundStyle(Color.studioLoop)
                    .fixedSize(horizontal: false, vertical: true)
            } else if playable.isEmpty && !attacks.isEmpty && !missing && !bypassed {
                Text(choices.isEmpty ? "Add articulations in Part Sound."
                     : "Verify the switches and Normal reset in Part Sound.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        if attacks.count < notes.count {
            tieGuidance(Set(notes.compactMap { owners[$0.id] }))
        }
    }

    private func unavailableSummary(_ affected: [Note], sound: SoundPreset) -> String {
        if affected.count == 1, let note = affected.first {
            return track.playbackSummary(for: track.performanceNote(for: note), using: sound)
        }
        let choices = Dictionary(uniqueKeysWithValues: sound.techniques.map { ($0.id, $0.name) })
        let names = Set(affected.compactMap { note in
            note.playbackTechnique.map { choices[$0] ?? note.playbackTechniqueName ?? $0 }
        }).sorted().joined(separator: ", ")
        let fallback = sound.instrument?.bypass != true && sound.unavailable ?
            "Restore or bypass the missing instrument." : "Playback follows the written markings."
        return "\(affected.count) notes · \(names) unavailable. \(fallback)"
    }

    @ViewBuilder private func tieGuidance(_ ids: Set<String>) -> some View {
        if let first = track.notes.first(where: { ids.contains($0.id) }) {
            let location = workspace.score.noteLocation(first)
            let title = ids.count == 1 ? "Select First Note" : "Select First Notes"
            let guidance = ids.count == 1 ? "Tie controlled by \(location)." :
                "The first notes of \(ids.count) ties control their articulations."
            VStack(alignment: .leading, spacing: 4) {
                Text(guidance)
                if notes.count == 1 {
                    Text(track.playbackSummary(for: track.performanceNote(for: first), using: track.currentSound))
                    if let note = notes.first, let hidden = note.playbackTechnique {
                        let name = track.currentSound.techniques.first { $0.id == hidden }?.name
                            ?? note.playbackTechniqueName ?? hidden
                        Text("\(name) on this continuation plays only if untied.")
                        Button("Clear Inactive Override") {
                            workspace.editSelectedNotes("Clear Inactive Override") { $0.setPlaybackTechnique(nil) }
                        }
                    }
                }
                Button(title) { workspace.selectPlaybackNotes(ids, on: track.id) }
            }
            .font(.system(size: 11))
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func techniqueChoice(_ name: String, id: String?, checked: Bool) -> some View {
        Button {
            if let note = workspace.setPlaybackTechnique(id), track.instrument?.bypass == true || !track.currentSound.unavailable {
                workspace.audition(note: note)
            }
        } label: {
            if checked { Label(name, systemImage: "checkmark") } else { Text(name) }
        }
    }

    @ViewBuilder private var phrase: some View {
        row("Phrase") {
            let ordered = notes.sorted { $0.start < $1.start }
            let slurred = ordered.first?.slurStart == true && ordered.last?.slurEnd == true
            Button(slurred ? "Remove Slur" : "Slur", action: workspace.toggleSlur)
                .disabled(ordered.first?.start == ordered.last?.start)
                .help("Select two or more successive notes to add or remove a slur.")
            Button(ordered.first?.tieToNext == true ? "Untie" : "Tie", action: workspace.toggleTie)
                .help("Tie to the next adjacent note of the same pitch.")
        }
        row("Direction") {
            let direction = track.notes.first { $0.start == firstTick && $0.direction != nil }?.direction
            Menu(direction?.rawValue.capitalized ?? "None") {
                Button("None") { workspace.setDirection(nil) }
                ForEach(PlayingDirection.allCases, id: \.self) { choice in
                    Button(choice.rawValue.capitalized) { workspace.setDirection(choice) }
                }
            }
            .help("At the start of the selection, sustained until another direction.")
        }
    }

    private var actions: some View {
        HStack(spacing: 7) {
            Button("Duplicate", action: workspace.duplicateSelection)
            Button("Cycle", action: workspace.loopSelection)
            Spacer()
            Button {
                workspace.seek(to: firstTick)
            } label: {
                Image(systemName: "backward.end")
            }
            .help("Move playhead to selection")
            Button(role: .destructive, action: workspace.deleteSelection) {
                Image(systemName: "trash")
            }
            .help("Delete selected notes")
        }
        .padding(.top, 2)
    }

    private func move(to tick: Int) {
        workspace.moveSelectedNotes(ticks: tick - firstTick, semitones: 0)
    }

    private func common<T: Equatable>(_ path: KeyPath<Note, T>) -> T? {
        guard let first = notes.first?[keyPath: path], notes.allSatisfy({ $0[keyPath: path] == first }) else { return nil }
        return first
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 5) {
            Text(title).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
            content()
        }
    }

    private func number(_ title: String, _ value: Int?, _ range: ClosedRange<Int>,
                        _ change: @escaping (Int) -> Void) -> some View {
        InspectorValue(label: title, value: value.map(String.init) ?? "") { text in
            guard let value = Int(text), range.contains(value) else {
                workspace.showNotice("\(title) must be \(range.lowerBound)–\(range.upperBound).")
                return
            }
            change(value)
        }
        .help(title)
    }
}

struct InspectorValue: View {
    let label: String
    let value: String
    var name = false
    var tint: Color?
    var unboxed = false
    let change: (String) -> Void
    @Environment(\.controlSize) private var controlSize

    var body: some View {
        let compact = controlSize == .mini
        ValueField(label: label, value: value, name: name, tint: tint, unboxed: unboxed, compact: compact, change: change)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, unboxed ? 0 : 4)
            .frame(height: unboxed ? (compact ? 14 : 17) : 23)
            .background(Color.studioBase.opacity(name || unboxed ? 0 : 0.94), in: RoundedRectangle(cornerRadius: 4))
    }

    private struct ValueField: NSViewRepresentable {
        let label: String
        let value: String
        let name: Bool
        let tint: Color?
        let unboxed: Bool
        let compact: Bool
        let change: (String) -> Void

        private var font: NSFont {
            if name { return .systemFont(ofSize: 14, weight: .semibold) }
            if unboxed { return .monospacedDigitSystemFont(ofSize: compact ? 11 : 13, weight: compact ? .medium : .semibold) }
            return .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        }

        func makeNSView(context: Context) -> NSTextField {
            let field = NSTextField()
            field.delegate = context.coordinator
            field.font = font
            field.isBordered = false
            field.drawsBackground = false
            field.placeholderString = "Mixed"
            field.usesSingleLineMode = true
            field.lineBreakMode = .byTruncatingTail
            field.alignment = name ? .left : .center
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return field
        }

        func updateNSView(_ field: NSTextField, context: Context) {
            let old = context.coordinator.parent
            context.coordinator.parent = self
            field.setAccessibilityLabel(label)
            field.isEnabled = context.environment.isEnabled
            if field.currentEditor() == nil, field.stringValue != value || old.tint != tint || old.compact != compact {
                display(in: field)
            }
        }

        private func display(in field: NSTextField) {
            field.font = font
            field.textColor = tint.map(NSColor.init) ?? .labelColor
            field.stringValue = value
            guard unboxed, value.hasSuffix(" dB") else { return }
            let text = NSMutableAttributedString(attributedString: field.attributedStringValue)
            text.addAttributes([.font: NSFont.systemFont(ofSize: compact ? 9 : 10, weight: .medium),
                                .foregroundColor: NSColor(Color.mixerLabel)],
                               range: NSRange(location: text.length - 2, length: 2))
            field.attributedStringValue = text
        }

        func makeCoordinator() -> Coordinator { Coordinator(self) }

        final class Coordinator: NSObject, NSTextFieldDelegate {
            var parent: ValueField
            init(_ parent: ValueField) { self.parent = parent }

            func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
                guard commandSelector == #selector(NSResponder.insertNewline(_:)) ||
                      commandSelector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) else { return false }
                return control.window?.makeFirstResponder(nil) == true
            }

            func controlTextDidEndEditing(_ notification: Notification) {
                guard let field = notification.object as? NSTextField else { return }
                let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                parent.display(in: field)
                guard text != parent.value else { return }
                parent.change(text)
            }
        }
    }
}

extension Workspace {
    func setPlaybackTechnique(_ id: String?) -> Note? {
        guard let original = selectedTrack else { return nil }
        let targets = original.articulationTargets(selectedNotes)
        let changed = Set(targets.filter { $0.playbackTechnique != id }.map(\.id))
        guard !changed.isEmpty else { return nil }
        let technique = id.flatMap(original.currentSound.playableTechnique(id:))
        if id != nil && (original.currentSound.unavailable || technique == nil) {
            showNotice("That articulation is unavailable for this sound.")
            return nil
        }
        editTrack(original.id, "Change Articulation") { part in
            for index in part.notes.indices where changed.contains(part.notes[index].id) {
                part.notes[index].setPlaybackTechnique(technique)
            }
        }
        return selectedNotes.first { changed.contains($0.id) && $0.playbackTechnique == id }
    }

    func setDirection(_ direction: PlayingDirection?) {
        guard let first = selectedNotes.min(by: { $0.start < $1.start }) else { return }
        editTrack(selectedTrackID, "Set Playing Direction") { part in
            for index in part.notes.indices where part.notes[index].start == first.start {
                part.notes[index].direction = part.notes[index].id == first.id ? direction : nil
            }
        }
    }

    func toggleWrittenMark(_ style: Articulation) {
        let remove = selectedNotes.allSatisfy { $0.marks.contains(style) }
        editSelectedNotes("Change Markings") { note in
            if style == .normal {
                note.marks = []
            } else if remove {
                note.marks.removeAll { $0 == style }
            } else if !note.marks.contains(style) {
                note.marks.insert(style, at: 0)
            }
        }
        if let note = selectedNotes.first { audition(note: note) }
    }

    func toggleSlur() {
        let ordered = selectedNotes.sorted { $0.start < $1.start }
        guard let first = ordered.first, let last = ordered.last, first.start < last.start else {
            showNotice("Select two or more successive notes to slur.")
            return
        }
        let remove = first.slurStart && last.slurEnd
        editSelectedNotes(remove ? "Remove Slur" : "Add Slur") { note in
            if note.id == first.id { note.slurStart = !remove }
            if note.id == last.id { note.slurEnd = !remove }
        }
    }

    func toggleTie() {
        guard let first = selectedNotes.min(by: { $0.start < $1.start }) else { return }
        guard first.tieToNext || selectedTrack?.notes.contains(where: {
            $0.start == first.start + first.duration && $0.pitch == first.pitch
        }) == true else {
            showNotice("A tie needs an adjacent note of the same pitch.")
            return
        }
        editSelectedNotes(first.tieToNext ? "Remove Tie" : "Add Tie") {
            if $0.id == first.id { $0.tieToNext.toggle() }
        }
    }
}
