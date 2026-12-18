import AppKit
import Orchestra
import ScoreCore
import SwiftUI

struct SoundPreview: Equatable {
    let draft: SoundPreset
    let written: Articulation?
    let technique: PatchTechnique?

    init(_ draft: SoundPreset, written: Articulation?, techniqueID: String?) {
        self.draft = draft
        self.written = written
        technique = written == nil ? draft.selectedTechnique(id: techniqueID) : nil
    }

    var mark: Articulation { written ?? .normal }

    var label: String {
        if let technique { return technique.name }
        let rule = draft.effectiveMapping(for: mark)
        return rule.technique == mark.title ? mark.title : "\(mark.title) · \(rule.technique)"
    }

    var range: AuditionRange {
        if let technique { return draft.auditionRange(for: technique) }
        return draft.auditionRange(for: mark)
    }

    var blocked: Bool {
        guard let technique else { return false }
        return !draft.canPlay(technique.trigger, reset: draft.techniqueReset.trigger)
    }

    var passageIssue: String? {
        if range.passagePitches.isEmpty { return "No playable pitches for \(label)." }
        if draft.auditionRange(for: .normal).passagePitches.isEmpty { return "No playable pitches for Normal." }
        return nil
    }

    enum KeyResult { case ignored, approved, playing }

    @MainActor
    func press(_ pitch: Int, on part: Track, using keyboard: KeyboardPreview, in workspace: Workspace,
               editorID: UUID, approvedInstrument: Plugin?) -> KeyResult {
        guard let editor = workspace.soundEditor, editor.id == editorID, !workspace.isPlaying, !workspace.isLoading,
              !blocked, range.canPlay(pitch) else { return .ignored }
        if let plugin = draft.instrument, approvedInstrument != plugin {
            var prompted = false
            guard workspace.sounds.approve(draft, for: part, review: { prompt in
                prompted = true
                return workspace.reviewPlugins(prompt)
            }) else { return .ignored }
            if prompted { return .approved }
        }
        keyboard.press(pitch, sound: draft, on: part, articulation: mark, playbackTechnique: technique?.id,
                       tempo: editor.isGlobal ? Score().tempo : workspace.score.tempo,
                       at: editor.isGlobal ? 0 : workspace.playhead,
                       auxes: editor.isGlobal ? AuxChannel.defaults : workspace.score.auxes)
        return .playing
    }
}

struct SoundEditorActions {
    enum Action: String {
        case apply = "Apply to Part"
        case review = "Review Updates…"
    }

    let primary: Action?
    let modified: Bool
    let unsaved: Bool
    let needsPatch: Bool
    let disabled: Bool
    var previewing: Bool { primary != nil }
    var closeTitle: String { previewing ? "Cancel" : "Close" }

    init(isGlobal: Bool, part: Track, base: SoundPreset, draft: SoundPreset,
         isSaved: Bool, invalid: Bool, hasReplacements: Bool) {
        let current = part.currentSound
        modified = base != draft || invalid
        unsaved = modified || hasReplacements
        needsPatch = draft.instrument != nil && draft.instrument?.state == nil && base != current
        if isGlobal || (!unsaved && draft == current) {
            primary = nil
        } else {
            primary = !modified && isSaved && draft.replacesVersion(on: part) ? .review : .apply
        }
        disabled = primary == nil || invalid || needsPatch || draft.unavailable
    }
}

struct SoundLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var workspace: Workspace
    @ObservedObject private var store: SoundStore
    private let editorID: UUID
    private let isGlobal: Bool
    private let note: Note?
    @StateObject private var preview = Conductor()
    @StateObject private var keyboard = KeyboardPreview()
    @State private var playingPassage = false
    @State private var approvedInstrument: Plugin?
    @State private var part: Track
    @State private var base: SoundPreset
    @State private var draft: SoundPreset
    @State private var mark: Articulation
    @State private var showingMappings: Bool
    @State private var techniqueID: String?
    @State private var editingTechnique: PatchTechnique?
    @State private var techniqueChange: PatchArticulations.Change?
    @State private var invalid: [Articulation: [PlaybackField: String]] = [:]
    @State private var replacements: [String: String?] = [:]
    @State private var review: NoteReview?
    @State private var search = ""
    @FocusState private var searching: Bool
    @State private var status = ""
    @State private var statusRevision: Int?
    @State private var problem = ""
    @State private var saveInfo: SaveInfo?
    @State private var openPatch = false
    @State private var confirmDiscard = false
    @State private var confirmDelete = false
    @State private var confirmTemplate = false
    @State private var pendingTemplate: SoundTemplate = .builtIn
    @State private var comparing: SoundPreset?
    @State private var didUpdate = false
    @State private var nextAction: (() -> Void)?

    private struct SaveInfo: Identifiable {
        let id = UUID()
        let update: Bool
    }

    private struct NoteReview: Identifiable {
        let id = UUID()
        let target: SoundPreset
        var change: PatchArticulations.Change?
    }

    init(workspace: Workspace, editor: SoundEditor) {
        self.workspace = workspace
        self.store = workspace.sounds
        editorID = editor.id
        isGlobal = editor.isGlobal
        note = editor.note
        _part = State(initialValue: editor.track)
        _base = State(initialValue: editor.track.currentSound)
        _draft = State(initialValue: editor.track.currentSound)
        _mark = State(initialValue: editor.mark)
        _showingMappings = State(initialValue: editor.focusMapping)
        _openPatch = State(initialValue: editor.editPatch && !editor.track.currentSound.unavailable)
    }

    private var instrument: Instrument { part.currentSound.writtenInstrument }
    private var preferred: SoundPreset { store.library.defaultSound(for: part.program) }
    private var builtIns: [SoundPreset] { SoundPreset.builtIns(for: part.program) }
    private var saved: [SoundPreset] { store.library.sounds(for: part.program) }
    private var isSaved: Bool { saved.contains(base) }
    private var isCustom: Bool { !builtIns.contains(base) && !isSaved }
    private var invalidMark: Articulation? { Articulation.allCases.first { invalid[$0]?.isEmpty == false } }
    private var actions: SoundEditorActions {
        SoundEditorActions(isGlobal: isGlobal, part: part, base: base, draft: draft,
                           isSaved: isSaved, invalid: invalidMark != nil, hasReplacements: !replacements.isEmpty)
    }
    private var editing: Bool { actions.unsaved || editingDetails }
    private var editingDetails: Bool { openPatch || saveInfo != nil || editingTechnique != nil || techniqueChange != nil || review != nil }
    private var revision: SoundPreset? { saved.first { $0.id == base.id && $0.revision == base.revision } }
    private var refreshedSound: SoundPreset? {
        guard isGlobal, base.revision > 0, !isSaved, store.problem == nil,
              !editing, !confirmDelete, !confirmTemplate else { return nil }
        return saved.first { $0.id == base.id } ?? preferred
    }
    private var defaultHelp: String {
        if draft.unavailable { return "This plug-in is unavailable." }
        if actions.modified || isCustom { return "Save this sound before making it the default." }
        if base == preferred { return "Already the default for new \(instrument.name) parts." }
        return "Use this sound on new \(instrument.name) parts across projects."
    }
    private var selection: SoundPreview {
        SoundPreview(draft, written: showingMappings ? mark : nil, techniqueID: techniqueID)
    }

    private var notePlayback: String? {
        guard showingMappings, var selected = note, let id = selected.playbackTechnique else { return nil }
        if let next = replacements[id] {
            selected.setPlaybackTechnique(draft.techniques.first { $0.id == next })
        }
        return workspace.score.noteLocation(selected) + "\n" + part.playbackSummary(for: selected, using: draft)
    }

    private var auditionDisabled: Bool {
        workspace.soundEditor?.id != editorID || workspace.isPlaying || workspace.isLoading ||
            editingDetails || comparing != nil || confirmDiscard || confirmDelete || confirmTemplate ||
            invalidMark != nil || draft.unavailable || draft.instrument?.bypass == true ||
            actions.needsPatch || draft.resetIssue != nil || selection.blocked
    }

    private var auditionHelp: String {
        if let issue = selection.passageIssue { return issue }
        if let technique = selection.technique {
            if technique.trigger.kind == .unverified { return "Verify the trigger before auditioning this articulation." }
            if selection.blocked { return "Assign a matching switch to Normal before auditioning." }
            return "Audition plays Normal → \(technique.name) → Normal."
        }
        return !showingMappings || mark == .normal ? "Audition plays three notes with the normal articulation."
            : "Audition plays Normal → \(mark.title) → Normal."
    }

    private func piano(compact: Bool) -> some View {
        let current = selection
        return AuditionKeyboard(range: current.range, selection: current.label, compact: compact,
                                isLoading: keyboard.isLoading, press: press, release: keyboard.release)
            .disabled(auditionDisabled)
            .onChange(of: current) { previous, next in
                let keep = previous.draft.program == next.draft.program && previous.draft.instrument == next.draft.instrument
                stopPreview(keepingInstrument: keep)
            }
            .onChange(of: auditionDisabled) { _, disabled in
                if disabled { stopPreview() }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
                stopPreview(keepingInstrument: true)
            }
    }

    private var editor: some View {
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 820)
        let height = min(730, max(500, screen.height - 108))
        let compact = height < 570
        return VStack(spacing: 0) {
            titleBar
            Divider()
            HStack(spacing: 0) {
                if isGlobal { browser } else { shelf(compact: compact) }
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    soundTitle
                    PatchArticulations(draft: $draft, showingMappings: $showingMappings, mark: $mark,
                                       techniqueID: $techniqueID, editing: $editingTechnique,
                                       problem: $problem, confirmation: $techniqueChange, invalid: $invalid,
                                       notePlayback: notePlayback, review: reviewChange, template: template, compact: compact)
                }
            }
            Divider()
            piano(compact: screen.height < 720)
            Divider()
            footer
        }
        .frame(width: min(1120, max(880, screen.width - 64)), height: height)
        .background(Color.studioBase)
        .foregroundStyle(.primary)
        .tint(.studioAccent)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(actions.unsaved)
    }

    var body: some View {
        editor
        .sheet(isPresented: $openPatch) {
            if let plugin = draft.instrument {
                SoundPatchEditor(plugin: plugin) { snapshot in
                    draft.capturePatch(snapshot)
                    if let plugin = draft.instrument { store.trust(plugin) }
                    techniqueID = nil
                    inform("Patch captured. Check your articulations and written markings.")
                }
            }
        }
        .sheet(item: $saveInfo) { info in
            SoundSaveSheet(draft: draft, update: info.update,
                           updatingDefault: info.update && base.id == preferred.id, save: save)
        }
        .sheet(item: $comparing, onDismiss: { if didUpdate { dismiss() } }) { sound in
            SoundVersionSheet(workspace: workspace, sound: sound, preferredPart: part.id,
                              pending: replacements) { didUpdate = true }
        }
        .sheet(item: $review, onDismiss: { if didUpdate { dismiss() } }) { request in
            OverrideReview(title: request.change?.title ?? "Change sound for \(part.name)?",
                           action: request.change?.action ?? SoundEditorActions.Action.apply.rawValue, part: part, target: request.target,
                           score: workspace.score, pending: replacements,
                           source: request.change == nil ? nil : draft, detail: request.change?.message) { choices in
                if let change = request.change {
                    _ = try part.applyingSound(request.target, replacements: choices, score: workspace.score)
                    replacements = choices
                    change.apply()
                    return true
                }
                didUpdate = try workspace.applySound(request.target, on: part, replacements: choices)
                return didUpdate
            }
        }
        .alert("Replace this articulation map?", isPresented: $confirmTemplate) {
            Button("Keep Map", role: .cancel) {}
            Button("Replace Map", role: .destructive) {
                invalid = [:]
                draft.applyTemplate(pendingTemplate)
            }
        } message: {
            Text("This replaces the mapping edits and trigger settings in your draft. The saved sound stays unchanged.")
        }
        .alert("Discard sound changes?", isPresented: $confirmDiscard) {
            Button("Keep Editing", role: .cancel) { nextAction = nil }
            Button("Discard", role: .destructive) {
                nextAction?()
                nextAction = nil
            }
        } message: {
            Text(isGlobal ? "This draft has not been saved to the library." : "The pending changes to \(part.name) will be lost.")
        }
        .alert("Remove \(base.name) from My Library?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive, action: remove)
        } message: {
            Text("Existing parts keep their saved versions.")
        }
        .onChange(of: draft) { previous, next in
            for written in invalid.keys where previous.mapping(for: written).trigger.kind != next.mapping(for: written).trigger.kind {
                invalid[written] = invalid[written]?.filter { $0.key == .length || $0.key == .offset }
            }
            problem = ""
            if actions.modified { status = "" }
        }
        .onChange(of: editing, initial: true) { _, pending in
            if workspace.soundEditor?.id == editorID { workspace.hasUnsavedSoundDraft = pending }
        }
        .onChange(of: refreshedSound) { _, sound in
            if let sound { load(sound) }
        }
        .onChange(of: isGlobal ? preview.errorMessage : nil) { _, error in
            if let error { problem = error }
        }
        .onDisappear { stopPreview() }
    }

    private var titleBar: some View {
        HStack(spacing: 14) {
            Label(isGlobal ? "Instrument Setup" : "Part Sound", systemImage: "waveform")
                .font(.system(size: 15, weight: .semibold))
            Divider().frame(height: 20)
            if isGlobal {
                Text(instrument.name).fontWeight(.semibold)
                Text("Defaults for new parts across projects").foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                Text(part.name).fontWeight(.semibold).help(part.name)
                if part.name.localizedCaseInsensitiveCompare(instrument.name) != .orderedSame {
                    Text(instrument.name).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Label("Current sound", systemImage: "pin.fill").foregroundStyle(.secondary).fixedSize()
                    Text(part.currentSound.versionName).foregroundStyle(Color.studioAccent).truncationMode(.middle)
                }
                .help("\(part.name) uses \(part.currentSound.versionName) in this score.")
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: 48)
        .background(Color.studioRaised)
    }

    private var browser: some View {
        InstrumentBrowser(library: store.library, program: part.program, selected: base, onInstrument: { item in
            if item.program != part.program { request { select(item) } }
        }, onSound: { sound in
            if sound != base { request { select(Instrument.lookup(sound.program), sound: sound) } }
        }, onNew: { plugin in
            request { configure(plugin) }
        })
    }

    private func select(_ item: Instrument, sound: SoundPreset? = nil) {
        if item.program != part.program {
            var next = SoundEditor.preview(for: item, library: store.library)
            next.id = part.id
            part = next
            mark = .normal
        }
        load(sound ?? store.library.defaultSound(for: item.program))
    }

    private func shelf(compact: Bool) -> some View {
        let scope = "Used across projects. Existing parts keep their saved sound and map."
        return VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            HStack {
                Text("My Library").font(.headline)
                Spacer()
                Button { searching = true } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.plain).keyboardShortcut("f")
                    .accessibilityLabel("Find sound").help("Find sound  ⌘F")
            }
            TextField("Search \(instrument.name) sounds", text: $search)
                .textFieldStyle(.roundedBorder)
                .focused($searching)
                .onSubmit {
                    guard !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          let sound = searchResults.first else { return }
                    searching = false
                    if sound != base { request { load(sound) } }
                }
            Menu {
                UnitChoices(choices: Catalog.instruments, selected: nil) { plugin in
                    request { configure(plugin) }
                }
                if Catalog.instruments.isEmpty { Text("No Audio Units available") }
            } label: {
                Label("New Audio Unit Sound", systemImage: "plus")
            }
            .help("Open an isolated instrument editor and capture a patch.")
            ScrollViewReader { proxy in
                let results = searchResults
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        if results.isEmpty { Text("No matching sounds").foregroundStyle(.secondary) }
                        ForEach(results.indices, id: \.self) { index in
                            soundRow(results[index], compact: compact).id(index)
                        }
                    }
                }
                .onChange(of: results.firstIndex(of: base), initial: true) { _, index in
                    if let index { proxy.scrollTo(index) }
                }
            }
            Divider()
            Text("NEW \(instrument.name.uppercased()) PARTS")
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            Menu(preferred.name) {
                ForEach(builtIns + saved) { sound in
                    Button(sound.name) { setDefault(sound) }
                        .disabled(sound.unavailable)
                }
            }
            .help(scope)
            if !compact {
                Text(scope)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(width: 218)
        .background(Color.studioPanel)
    }

    private var searchResults: [SoundPreset] {
        var sounds = builtIns + saved
        if isCustom && base != part.currentSound { sounds.insert(base, at: 0) }
        if !sounds.contains(part.currentSound) { sounds.insert(part.currentSound, at: 0) }
        return Self.partSoundResults(sounds, search: search)
    }

    static func partSoundResults(_ sounds: [SoundPreset], search: String) -> [SoundPreset] {
        if let builtIn = BuiltInQuery(search) {
            return sounds.filter { SoundPreset.builtIns(for: $0.program).contains($0) && builtIn.matches(.lookup($0.program), sound: $0) }
        }
        let terms = search.split(whereSeparator: \.isWhitespace)
        return sounds.filter { sound in
            let text = sound.name + " " + sound.patch + " " + sound.sourceName
            return terms.allSatisfy { text.localizedStandardContains(String($0)) }
        }
    }

    private func subtitle(_ sound: SoundPreset) -> String {
        if !builtIns.contains(sound) && !saved.contains(sound) {
            if sound == part.currentSound { return "This score" }
            return sound.revision > 0 ? "Previous v\(sound.revision)" : "New sound"
        }
        return sound.sourceName + (sound.revision > 0 ? " · v\(sound.revision)" : "")
    }

    @ViewBuilder private func soundRow(_ sound: SoundPreset, compact: Bool) -> some View {
        let selected = base == sound
        let usage = [
            selected ? "Selected for preview" : nil,
            sound == part.currentSound ? "Current sound for \(part.name)" : nil,
            sound == preferred ? "Default for new parts" : nil,
            sound.unavailable ? "Plug-in unavailable" : nil
        ].compactMap { $0 }.joined(separator: ", ")
        Button {
            if !selected { request { load(sound) } }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "waveform").font(.title3).foregroundStyle(Color.studioAccent)
                if compact {
                    Text(sound.versionName).font(.system(size: 12, weight: .medium)).lineLimit(2)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(sound.name).fontWeight(.medium).lineLimit(2)
                        Text(subtitle(sound))
                            .lineLimit(1).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                VStack(spacing: 3) {
                    if sound == preferred {
                        Image(systemName: "star.fill").foregroundStyle(Color.studioLoop).help("Default for new parts")
                    }
                    if sound == part.currentSound {
                        Image(systemName: "checkmark").foregroundStyle(Color.studioAccent).help("Current sound for \(part.name)")
                    }
                    if sound.unavailable { Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.studioLoop) }
                }
                .font(.system(size: 10, weight: .bold))
            }
            .padding(compact ? 6 : 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.studioAccent.opacity(0.19) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(selected ? Color.studioAccent.opacity(0.40) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help([sound.versionName, sound.patch, usage].filter { !$0.isEmpty }.joined(separator: " · "))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sound.versionName)
        .accessibilityValue(usage)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
        .accessibilityRemoveTraits(selected ? [] : [.isSelected])
    }

    private var soundTitle: some View {
        let actions = self.actions
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if actions.previewing {
                    Text(actions.modified ? "Edited preview" : "Preview")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.studioLoop)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Color.studioLoop.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                        .fixedSize()
                        .help("Previewing \(draft.versionName). \(part.name) keeps its current settings until you apply the changes.")
                }
                Text(draft.versionName)
                    .font(.system(size: 18, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .truncationMode(.middle)
                    .help(draft.versionName)
                if isGlobal && actions.modified { Text("Edited").foregroundStyle(Color.studioLoop) }
                Spacer(minLength: 2)
                Button("Save As…") { saveInfo = SaveInfo(update: false) }
                    .disabled(invalidMark != nil)
                    .help("Save a copy in My Library. Existing parts keep their current sound.")
                Button("Save Version…") { saveInfo = SaveInfo(update: true) }
                    .disabled(invalidMark != nil || (isGlobal ? !isSaved : revision == nil))
                    .help("Save a new version in My Library. Existing parts keep their current sound.")
                if isGlobal && draft == preferred {
                    Label("Default", systemImage: "star.fill").foregroundStyle(Color.studioLoop)
                        .help(defaultHelp)
                } else {
                    Button("Make Default", systemImage: "star") { setDefault(base) }
                        .disabled(actions.modified || base == preferred || isCustom || draft.unavailable)
                        .help(defaultHelp)
                }
                Menu {
                    if !isGlobal {
                        Button(SoundEditorActions.Action.review.rawValue) { reviewUpdates() }
                            .disabled(actions.modified || !isSaved || actions.needsPatch || draft.unavailable ||
                                      !workspace.score.tracks.contains(where: draft.replacesVersion))
                    }
                    Button("Revert Changes") { request { load(base) } }.disabled(!actions.unsaved)
                    Button("Remove from Library…", role: .destructive) { confirmDelete = true }
                        .disabled(!isSaved || actions.unsaved)
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Sound actions")
            }
            HStack(spacing: 10) {
                Text(draft.sourceName)
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .lineLimit(1).help(draft.instrument?.name ?? "General MIDI")
                if draft.instrument != nil {
                    TextField("Patch or edition", text: $draft.patch)
                        .textFieldStyle(.roundedBorder)
                        .help("Optional label. Use Edit Patch to change the loaded sample.")
                    Button(draft.instrument?.state == nil ? "Load Patch…" : "Edit Patch…") {
                        if store.approve(draft, for: part, review: workspace.reviewPlugins) { openPatch = true }
                    }
                        .disabled(draft.unavailable)
                }
                Spacer(minLength: 0)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 16).padding(.vertical, 13)
    }

    private var partGuidance: String {
        switch actions.primary {
        case .apply: return "Apply to Part updates only \(part.name) in this score and closes Part Sound."
        case .review: return "Review Updates… lets you compare versions and choose which parts to update."
        case nil: return "\(part.name) keeps its current sound."
        }
    }

    private var message: String {
        let actions = self.actions
        if let invalidMark { return "Correct the highlighted values in Written Markings → \(invalidMark.title)." }
        if let error = keyboard.errorMessage { return error }
        if !problem.isEmpty { return problem }
        if workspace.isPlaying || workspace.isLoading { return "Pause playback to try the selected sound." }
        if let loadError = store.problem { return loadError }
        if base.revision > 0 && (revision == nil || (isGlobal && !isSaved)) {
            let current = saved.first { $0.id == base.id }
            let change = current.map { "My Library has v\($0.revision)." } ?? "This sound is no longer in My Library."
            if isGlobal { return change + " Choose Save As to keep this draft." }
            return change + (actions.modified ? " Save As preserves your draft." : " This score keeps its saved sound.")
        }
        if draft.unavailable {
            if isGlobal { return "\(draft.sourceName) is missing. Select another sound for this instrument." }
            return "\(draft.sourceName) is missing. Use built-in temporarily from the Sound menu."
        }
        if draft.instrument != nil && draft.instrument?.state == nil {
            return "Choose Load Patch… and capture a patch before using this sound."
        }
        if draft.instrument?.bypass == true { return "Bypassed. Edit the patch to restore playback." }
        if let issue = draft.resetIssue { return issue }
        if selection.blocked || selection.passageIssue != nil { return auditionHelp }
        if !replacements.isEmpty { return "Note changes are staged. \(partGuidance)" }
        if !status.isEmpty && statusRevision == store.library.revision { return status }
        if showingMappings && draft.mapping(for: mark).trigger.kind == .unverified {
            return "Unverified trigger. Audition uses simulated articulation until configured."
        }
        if actions.previewing { return partGuidance }
        if actions.modified { return "Save changes to the library for future parts. Existing scores keep their versions." }
        return auditionHelp
    }

    private var footer: some View {
        let passageMeter = isGlobal ? preview.meter : workspace.conductor.meter
        let actions = self.actions
        let status = message
        return HStack(spacing: 12) {
            Text(status)
                .lineLimit(3)
                .font(.system(size: 12))
                .foregroundStyle(problem.isEmpty && invalidMark == nil && keyboard.errorMessage == nil ? Color.secondary : Color.studioLoop)
                .help(status)
            if let invalidMark, !showingMappings || mark != invalidMark {
                Button("Show") { mark = invalidMark; showingMappings = true }
            }
            Spacer(minLength: 0)
            AuditionMeter(meter: keyboard.isReady || keyboard.isLoading ? keyboard.meter : passageMeter)
            Button("Audition", systemImage: "speaker.wave.2", action: audition)
                .disabled(auditionDisabled || selection.passageIssue != nil)
                .help(auditionHelp)
            Divider().frame(height: 22)
            HStack(spacing: 8) {
                Button(actions.closeTitle) {
                    stopPreview()
                    request { dismiss() }
                }
                .keyboardShortcut(.cancelAction)
                .help(isGlobal ? "Close Instrument Setup. Saved library changes are kept." :
                      "Close Part Sound without changing \(part.name). Saved library changes are kept.")
                if let action = actions.primary {
                    Button(action.rawValue) {
                        switch action {
                        case .apply: applyDraft()
                        case .review: reviewUpdates()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .fontWeight(.semibold)
                    .disabled(actions.disabled)
                    .help(action == .review ? "Compare \(part.name) with the library version. Updating selected parts closes Part Sound." :
                          "Apply this preview to \(part.name) and close Part Sound. My Library is unchanged.")
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, 16).frame(height: 55)
        .background(Color.studioPanel)
    }

    private func request(_ action: @escaping () -> Void) {
        if actions.unsaved {
            nextAction = action
            confirmDiscard = true
        } else {
            action()
        }
    }

    private func inform(_ text: String) {
        status = text
        statusRevision = store.library.revision
        problem = ""
    }

    private func load(_ sound: SoundPreset, keepReplacements: Bool = false) {
        approvedInstrument = nil
        if isGlobal && draft.instrument != sound.instrument { preview.invalidateAudioUnit(trackID: part.id) }
        if sound.id != base.id { techniqueID = nil }
        invalid = [:]
        if !keepReplacements { replacements = [:] }
        base = sound
        draft = sound
        inform("")
    }

    private func configure(_ plugin: Plugin) {
        search = ""
        store.trust(plugin)
        load(SoundPreset(name: "\(plugin.shortName) · \(instrument.name)", program: part.program, instrument: plugin))
        openPatch = true
    }

    private func template(_ template: SoundTemplate) {
        var next = draft
        next.applyTemplate(template)
        guard draft.mappings != next.mappings else { return }
        if draft.mappings.isEmpty && invalidMark == nil &&
            !Articulation.allCases.contains(where: { draft.automaticMapping(for: $0) != nil }) {
            draft = next
        } else {
            pendingTemplate = template
            confirmTemplate = true
        }
    }

    private func setDefault(_ preset: SoundPreset) {
        do {
            try store.update { try $0.setDefault(preset) }
            inform("New \(instrument.name) parts will use \(preset.name). Existing parts are unchanged.")
        } catch { problem = error.localizedDescription }
    }

    private func remove() {
        do {
            try store.update { try $0.remove(base) }
            load(isGlobal ? preferred : part.currentSound)
            inform("Removed from the library. Existing scores keep their versions.")
        } catch { problem = error.localizedDescription }
    }

    private func save(_ sound: SoundPreset, preferred: Bool) throws {
        let result = try store.update { try $0.save(sound, makeDefault: preferred) }
        search = ""
        load(result, keepReplacements: true)
        if isGlobal {
            let scope = result == self.preferred ? " New \(instrument.name) parts will use this version." : ""
            inform("Saved \(result.versionName)." + scope)
        } else {
            inform("Saved \(result.versionName) to My Library. \(partGuidance)")
        }
    }

    private func reviewChange(_ change: PatchArticulations.Change, target: SoundPreset) {
        if OverrideImpact.groups(part: part, target: target, pending: replacements, from: draft).isEmpty {
            techniqueChange = change
        } else {
            review = NoteReview(target: target, change: change)
        }
    }

    private func reviewUpdates() {
        stopPreview()
        comparing = draft
    }

    private func requirePatch() throws {
        if actions.needsPatch {
            throw ScoreError.invalid("Load and capture a patch before using this sound.")
        }
    }

    private func applyDraft() {
        stopPreview()
        do {
            try requirePatch()
            if !OverrideImpact.groups(part: part, target: draft, pending: replacements).isEmpty {
                review = NoteReview(target: draft)
            } else if try workspace.applySound(draft, on: part, replacements: replacements) {
                dismiss()
            }
        } catch { problem = error.localizedDescription }
    }

    private func validatedPart() -> Track? {
        do {
            try requirePatch()
            return try part.applyingSound(draft, replacements: replacements, score: workspace.score)
        } catch {
            problem = error.localizedDescription
            return nil
        }
    }

    private func stopPassage() {
        guard playingPassage else { return }
        playingPassage = false
        if isGlobal {
            preview.stop()
        } else if !workspace.isPlaying && !workspace.isLoading {
            workspace.conductor.stop()
        }
    }

    private func stopPreview(keepingInstrument: Bool = false) {
        keyboard.stop(keepingInstrument: keepingInstrument)
        stopPassage()
    }

    private func press(_ pitch: Int) {
        guard !auditionDisabled else { return }
        stopPassage()
        switch selection.press(pitch, on: part, using: keyboard, in: workspace,
                               editorID: editorID, approvedInstrument: approvedInstrument) {
        case .ignored: return
        case .approved: inform("Sound approved. Press a key to play \(draft.name).")
        case .playing:
            if approvedInstrument != draft.instrument { approvedInstrument = draft.instrument }
            if !problem.isEmpty || !status.isEmpty { inform("") }
        }
    }

    private func audition() {
        guard !auditionDisabled, selection.passageIssue == nil, let track = validatedPart(),
              store.approve(draft, for: part, review: workspace.reviewPlugins) else { return }
        keyboard.stop(keepingInstrument: true)
        playingPassage = true
        let written = selection.mark
        let technique = selection.technique?.id
        if isGlobal {
            problem = ""
            preview.auditionPassage(track, articulation: written, in: Score(tracks: [track]),
                                    pitch: track.auditionPitch(fallback: 72), playbackTechnique: technique)
            return
        }
        let pitch = workspace.selectedTrackID == part.id ? workspace.selectedNotes.first?.pitch : nil
        workspace.conductor.auditionPassage(track, articulation: written, in: workspace.score,
                                             pitch: pitch ?? track.auditionPitch(fallback: 72), playbackTechnique: technique)
    }
}

private struct AuditionMeter: View {
    @ObservedObject var meter: MasterMeter

    var body: some View {
        let level = max(meter.levels.left.dbFS ?? -60, meter.levels.right.dbFS ?? -60)
        let peak = meter.levels.left.clipped || meter.levels.right.clipped
        return VStack(alignment: .trailing, spacing: 3) {
            Text(level > -60 ? String(format: "%.1f dBFS", level) : "−∞ dBFS")
                .font(.system(size: 10, design: .monospaced))
            Capsule().fill(Color.studioBase)
                .frame(width: 84, height: 5)
                .overlay(alignment: .leading) {
                    Capsule().fill(peak ? Color.studioCursor : .mint)
                        .frame(width: 84 * max(0, min(1, (level + 60) / 60)))
                }
        }
        .foregroundStyle(.secondary)
        .help("Output peak")
    }
}

private struct SoundSaveSheet: View {
    @Environment(\.dismiss) private var dismiss
    let draft: SoundPreset
    let update: Bool
    let updatingDefault: Bool
    let save: (SoundPreset, Bool) throws -> Void
    @State private var name = ""
    @State private var preferred = false
    @State private var problem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(update ? "Save a New Version" : "Save As New Sound").font(.headline)
            TextField("Sound name", text: $name).textFieldStyle(.roundedBorder)
            if updatingDefault {
                Label("New \(draft.writtenInstrument.name) parts will use this version.", systemImage: "star.fill")
            } else {
                Toggle("Make default for new \(draft.writtenInstrument.name) parts", isOn: $preferred)
            }
            Text(update ? "Existing scores keep their current version." : "The patch, articulations and written mappings are shared across scores.")
                .foregroundStyle(.secondary)
            if !problem.isEmpty { Text(problem).foregroundStyle(Color.studioLoop) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    var sound = draft
                    sound.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !update {
                        sound.id = UUID().uuidString
                        sound.revision = 0
                    }
                    do {
                        if sound.instrument != nil && sound.instrument?.state == nil {
                            throw ScoreError.invalid("Load and capture a patch before saving.")
                        }
                        try save(sound, preferred)
                        dismiss()
                    } catch { problem = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20).frame(width: 380).background(Color.studioPanel)
        .preferredColorScheme(.dark)
        .onAppear {
            name = draft.name + (!update && (draft.revision > 0 || draft.id.hasPrefix("builtin-")) ? " Copy" : "")
        }
    }
}
