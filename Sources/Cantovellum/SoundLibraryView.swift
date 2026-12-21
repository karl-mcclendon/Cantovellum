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
              editor.isGlobal || workspace.score.tracks.contains(part),
              !blocked, range.canPlay(pitch) else { return .ignored }
        if let plugin = draft.instrument, approvedInstrument != plugin {
            var prompted = false
            guard workspace.sounds.approve(draft, for: part, review: { prompt in
                prompted = true
                return workspace.reviewPlugins(prompt)
            }) else { return .ignored }
            if prompted { return .approved }
        }
        var context = part
        context.notes = []
        context.program = draft.program
        keyboard.press(pitch, sound: draft, on: context, articulation: mark, playbackTechnique: technique?.id,
                       tempo: editor.isGlobal ? Score().tempo : workspace.score.tempo,
                       at: editor.isGlobal ? 0 : workspace.playhead,
                       auxes: editor.isGlobal ? AuxChannel.defaults : workspace.score.auxes)
        return .playing
    }
}

struct SoundEditorActions {
    enum Action: String {
        case apply = "Assign"
        case add = "Add as Part"
        case review = "Review Updates…"

        func title(for part: Track) -> String {
            self == .apply ? "Assign to \(part.name)" : rawValue
        }
    }

    let primary: Action?
    let modified: Bool
    let unsaved: Bool
    let needsPatch: Bool
    let needsName: Bool
    let disabled: Bool
    let closeTitle: String
    var previewing: Bool { primary == .apply || primary == .review }

    init(isGlobal: Bool, part: Track, base: SoundPreset, draft: SoundPreset,
         isSaved: Bool, invalid: Bool, hasReplacements: Bool,
         creating: Bool = false, justSaved: Bool = false, stale: Bool = false) {
        let current = part.currentSound
        modified = creating || base != draft || invalid
        unsaved = modified || hasReplacements
        needsName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        needsPatch = draft.instrument != nil && draft.instrument?.state == nil &&
            (isGlobal || draft.instrument != current.instrument || base != current)
        if isGlobal {
            primary = .add
        } else if !unsaved && draft == current {
            primary = nil
        } else {
            primary = !modified && isSaved && draft.replacesVersion(on: part) ? .review : .apply
        }
        disabled = primary == nil || invalid || needsPatch || needsName || draft.unavailable || stale
        closeTitle = unsaved ? "Cancel" : (isGlobal || primary == nil || justSaved ? "Close" : "Cancel Preview")
    }

    static func duplicate(_ draft: SoundPreset, in library: SoundLibrary) -> SoundPreset {
        var copy = draft
        copy.id = UUID().uuidString
        copy.revision = 0
        copy.clearLocalEdits()
        copy.usesProgramAsFallback = true
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = name.isEmpty ? "New Instrument" : "\(name) Copy"
        copy.name = root
        var number = 2
        while library.sounds.contains(where: { $0.name.localizedCaseInsensitiveCompare(copy.name) == .orderedSame }) {
            copy.name = "\(root) \(number)"
            number += 1
        }
        return copy
    }
}

struct SoundLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var workspace: Workspace
    @ObservedObject private var store: SoundStore
    private let availableSize: CGSize?
    private let editorID: UUID
    private let isGlobal: Bool
    private let note: Note?
    @StateObject private var preview = Conductor()
    @StateObject private var keyboard = KeyboardPreview()
    @State private var playingPassage = false
    @State private var approvedInstrument: Plugin?
    private let part: Track
    @State private var base: SoundPreset
    @State private var draft: SoundPreset
    @State private var mark: Articulation
    @State private var section: InstrumentSetupSection
    @State private var tab: InstrumentInspectorTab
    @State private var selectedPlugin: Plugin?
    @State private var paletteDirty = false
    @State private var creating = false
    @State private var justSaved = false
    @State private var techniqueID: String?
    @State private var editingTechnique: PatchTechnique?
    @State private var techniqueChange: PatchArticulations.Change?
    @State private var invalid: [Articulation: [PlaybackField: String]] = [:]
    @State private var replacements: [String: String?] = [:]
    @State private var review: NoteReview?
    @State private var search = ""
    @State private var focusRequest = 0
    @State private var status = ""
    @State private var statusRevision: Int?
    @State private var problem = ""
    @State private var openPatch = false
    @State private var percussionEditor: PalettePercussionDraft?
    @State private var confirmDiscard = false
    @State private var confirmDelete = false
    @State private var confirmTemplate = false
    @State private var pendingTemplate: SoundTemplate = .builtIn
    @State private var comparing: SoundPreset?
    @State private var didUpdate = false
    @State private var nextAction: (() -> Void)?

    private struct NoteReview: Identifiable {
        let id = UUID()
        let target: SoundPreset
        var change: PatchArticulations.Change?
    }

    init(workspace: Workspace, editor: SoundEditor, availableSize: CGSize? = nil) {
        self.workspace = workspace
        self.store = workspace.sounds
        self.availableSize = availableSize
        editorID = editor.id
        isGlobal = editor.isGlobal
        note = editor.note
        part = editor.track
        _base = State(initialValue: editor.track.currentSound)
        _draft = State(initialValue: editor.track.currentSound)
        _mark = State(initialValue: editor.mark)
        _section = State(initialValue: editor.section)
        _tab = State(initialValue: editor.focusMapping ? .mappings : .setup)
        _selectedPlugin = State(initialValue: editor.track.instrument)
        _openPatch = State(initialValue: editor.editPatch && !editor.track.currentSound.unavailable)
    }

    private var current: SoundPreset? { isGlobal ? nil : part.currentSound }
    private var stale: Bool {
        workspace.soundEditor?.id != editorID || (!isGlobal && !workspace.score.tracks.contains(part))
    }
    private var preferred: SoundPreset { store.library.defaultSound(for: base.program) }
    private var latest: SoundPreset? { store.library.sounds.first { $0.id == base.id } }
    private var isSaved: Bool { latest == base }
    private var isBuiltIn: Bool { SoundPreset.builtIns(for: base.program).contains(base) }
    private var isOlderVersion: Bool { base.revision > 0 && latest?.revision != base.revision }
    private var invalidMark: Articulation? { Articulation.allCases.first { invalid[$0]?.isEmpty == false } }
    private var actions: SoundEditorActions {
        SoundEditorActions(isGlobal: isGlobal, part: part, base: base, draft: draft, isSaved: isSaved,
                           invalid: invalidMark != nil, hasReplacements: !replacements.isEmpty,
                           creating: creating, justSaved: justSaved, stale: stale)
    }

    private var dirty: Bool {
        switch section {
        case .plugins: return false
        case .instruments: return actions.unsaved
        case .palettes: return paletteDirty
        }
    }

    private var editing: Bool { dirty || editingDetails }
    private var editingDetails: Bool { openPatch || editingTechnique != nil || techniqueChange != nil || review != nil }
    private var canSave: Bool {
        !isOlderVersion && invalidMark == nil && !actions.needsName &&
            (draft.instrument == nil || draft.instrument?.state != nil) &&
            !draft.unavailable && (actions.modified || (!isSaved && !isBuiltIn))
    }

    private var selection: SoundPreview {
        switch tab {
        case .setup: return SoundPreview(draft, written: .normal, techniqueID: nil)
        case .articulations: return SoundPreview(draft, written: nil, techniqueID: techniqueID)
        case .mappings: return SoundPreview(draft, written: mark, techniqueID: nil)
        }
    }

    private var notePlayback: String? {
        guard tab == .mappings, var selected = note, let id = selected.playbackTechnique else { return nil }
        if let next = replacements[id] {
            selected.setPlaybackTechnique(draft.techniques.first { $0.id == next })
        }
        return workspace.score.noteLocation(selected) + "\n" + part.playbackSummary(for: selected, using: draft)
    }

    private var auditionDisabled: Bool {
        stale || section != .instruments || workspace.isPlaying || workspace.isLoading ||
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
        return tab != .mappings || mark == .normal ? "Audition plays three notes with the normal articulation."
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
        let screen = availableSize ?? NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 820)
        let height = min(730, max(500, screen.height - 108))
        let width = min(1120, max(860, screen.width - 64))
        return VStack(spacing: 0) {
            titleBar
            Divider()
            contextBar
            Divider()
            switch section {
            case .plugins:
                PluginBrowser(library: store.library, selected: selectedPlugin, onNew: configure, onSound: select)
                Divider()
                closeButton
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 55, maxHeight: 55, alignment: .trailing)
                    .background(Color.studioPanel)
            case .instruments:
                HStack(spacing: 0) {
                    browser
                    Divider()
                    VStack(alignment: .leading, spacing: 0) {
                        instrumentTitle
                        PatchArticulations(draft: $draft, tab: $tab, mark: $mark,
                                           techniqueID: $techniqueID, editing: $editingTechnique,
                                           problem: $problem, confirmation: $techniqueChange, invalid: $invalid,
                                           notePlayback: notePlayback, review: reviewChange, template: template,
                                           compact: height < 640 || width < 960, onPlugin: showPlugin, onPatch: editPatch)
                    }
                }
                Divider()
                piano(compact: height < 640)
                Divider()
                footer
            case .palettes:
                PaletteEditor(workspace: workspace, store: store, dirty: $paletteDirty) { dismiss() }
            }
        }
        .frame(width: width, height: height)
        .background(Color.studioBase)
        .foregroundStyle(.primary)
        .tint(.studioAccent)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(dirty)
    }

    var body: some View {
        editor
        .sheet(item: $percussionEditor, onDismiss: { if didUpdate { dismiss() } }) { editor in
            PercussionStaffSheet(workspace: workspace, draft: editor) { current, _ in
                try requirePatch()
                guard current.sound == draft else {
                    throw ScoreError.invalid("This instrument changed. Reopen Percussion to choose its current hits.")
                }
                try workspace.addPercussion(current)
                didUpdate = true
            }
        }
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
        .sheet(item: $comparing, onDismiss: { if didUpdate { dismiss() } }) { sound in
            SoundVersionSheet(workspace: workspace, sound: sound, preferredPart: part.id,
                              pending: replacements) { didUpdate = true }
        }
        .sheet(item: $review, onDismiss: { if didUpdate { dismiss() } }) { request in
            OverrideReview(title: request.change?.title ?? "Assign \(request.target.name) to \(part.name)?",
                           action: request.change?.action ?? SoundEditorActions.Action.apply.title(for: part), part: part, target: request.target,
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
            Text("This replaces the mapping edits and trigger settings in your draft. The saved instrument stays unchanged.")
        }
        .alert(section == .palettes ? "Discard palette changes?" : "Discard instrument changes?", isPresented: $confirmDiscard) {
            Button("Keep Editing", role: .cancel) { nextAction = nil }
            Button("Discard", role: .destructive) {
                nextAction?()
                nextAction = nil
            }
        } message: {
            Text("Unsaved edits will be lost. Saved library changes stay in effect.")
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
        .onChange(of: store.library.revision) { _, _ in
            guard section == .instruments, isGlobal, base.revision > 0, !editing,
                  !confirmDelete, !confirmTemplate, comparing == nil, let latest, latest != base else { return }
            load(latest)
        }
        .onChange(of: isGlobal ? preview.errorMessage : nil) { _, error in
            if let error { problem = error }
        }
        .onDisappear { stopPreview() }
    }

    private var titleBar: some View {
        HStack(spacing: 14) {
            Label("Instrument Setup", systemImage: "waveform")
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            Picker("Section", selection: Binding(get: { section }, set: navigate)) {
                ForEach(InstrumentSetupSection.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .background(Color.studioRaised)
    }

    private var contextBar: some View {
        HStack(spacing: 10) {
            Button(action: close) {
                Label(workspace.score.title, systemImage: "chevron.left")
                    .truncationMode(.middle)
                    .frame(maxWidth: 190, alignment: .leading)
                    .fixedSize()
                    .foregroundStyle(Color.studioAccent)
            }
            .help("Return to \(workspace.score.title)")
            Divider().frame(height: 16)
            if let current {
                Text(part.name).fontWeight(.semibold).help(part.name)
                Text("Assigned").foregroundStyle(.secondary).fixedSize()
                Button {
                    request { select(current) }
                } label: {
                    Text(current.versionName).truncationMode(.middle).foregroundStyle(Color.studioAccent)
                }
                .help("Return to \(current.versionName) as saved on \(part.name).")
                Spacer(minLength: 0)
                if let plugin = current.instrument, !current.unavailable, section == .instruments {
                    Button(plugin.bypass ? "Restore Plug-in" : "Use Built-in Temporarily", action: toggleBypass)
                        .disabled(dirty || stale)
                        .help("Switch playback on \(part.name) and keep its patch and articulation map.")
                }
            } else {
                Text("Library").foregroundStyle(.secondary)
                Spacer()
            }
        }
        .buttonStyle(.link)
        .font(.system(size: 12))
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: 34)
        .background(Color.studioPanel)
    }

    private var browser: some View {
        InstrumentBrowser(library: store.library, selected: base, current: current, search: $search, onSound: { sound in
            request { load(sound) }
        }, onNew: {
            navigate(.plugins)
        }, focusRequest: focusRequest)
    }

    private var instrumentTitle: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(actions.needsName ? "New Instrument" : draft.versionName)
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(draft.versionName)
                if actions.modified {
                    Text("Unsaved").foregroundStyle(Color.studioLoop)
                } else if actions.previewing {
                    Text("Preview").foregroundStyle(Color.studioAccent)
                }
                if draft == preferred {
                    Image(systemName: "star.fill").foregroundStyle(Color.studioLoop)
                        .help("Default for new \(base.writtenInstrument.name) parts")
                }
                Spacer(minLength: 2)
                Button("Duplicate", action: duplicate)
                    .disabled(invalidMark != nil || draft.unavailable)
                    .help("Start a new instrument with these settings.")
                Button("Save Instrument", action: save)
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!canSave)
                    .help("Save to the library. Existing parts keep their versions.  ⌘S")
                instrumentMenu
            }
            if draft.unavailable {
                missingNotice
            } else if base.revision > 0 && !isSaved {
                versionNotice
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var instrumentMenu: some View {
        Menu {
            Button("Make Default for \(base.writtenInstrument.name)") { setDefault(base) }
                .disabled(actions.modified || base == preferred || !(isSaved || isBuiltIn) || draft.unavailable || draft.needsPatchCapture)
            if !isGlobal {
                Button(SoundEditorActions.Action.review.rawValue) { reviewUpdates() }
                    .disabled(actions.modified || !isSaved || actions.needsPatch || draft.unavailable ||
                              stale || !workspace.score.tracks.contains(where: draft.replacesVersion))
            }
            Button(creating ? "Discard Draft" : "Revert Changes") {
                request { load(creating ? current ?? part.currentSound : base) }
            }.disabled(!actions.unsaved)
            Button("Remove from Library…", role: .destructive) { confirmDelete = true }
                .disabled(!isSaved || actions.unsaved)
        } label: { Image(systemName: "ellipsis.circle") }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Instrument actions")
    }

    private var missingNotice: some View {
        let unavailable = Label("\(draft.sourceName) unavailable", systemImage: "exclamationmark.triangle")
            .foregroundStyle(Color.studioLoop)
        let playback = Text("Playing \(draft.fallbackName) temporarily.")
        return HStack {
            if draft == current {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        unavailable
                        playback
                    }
                    .fixedSize()
                    VStack(alignment: .leading, spacing: 2) {
                        unavailable
                        playback
                    }
                }
            } else {
                unavailable
            }
            Spacer(minLength: 0)
            Button("Choose Replacement") {
                search = ""
                focusRequest += 1
            }
            .fixedSize()
            if draft == current {
                Button("Keep Fallback", action: close).fixedSize()
            }
        }
        .font(.system(size: 12))
        .lineLimit(2)
    }

    private var versionNotice: some View {
        HStack {
            if let latest {
                Text(isOlderVersion ? "Viewing v\(base.revision) · Library v\(latest.revision)" :
                     "This part has changes to v\(base.revision).")
                Button("View Library Version") { request { select(latest) } }
            } else {
                Text("Only in this score. Duplicate to save a library copy.")
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
    }

    private var partGuidance: String {
        switch actions.primary {
        case .apply: return "⌘Return assigns only to \(part.name). Save Instrument updates the library."
        case .add: return "⌘Return adds \(draft.suggestedPartName) to this score. Save Instrument updates the library."
        case .review: return "⌘Return compares versions and lets you choose which parts to update."
        case nil: return "Saving to the library leaves existing parts unchanged."
        }
    }

    private var message: String {
        if let invalidMark { return "Correct the highlighted values in Written Markings → \(invalidMark.title)." }
        if let error = keyboard.errorMessage { return error }
        if !problem.isEmpty { return problem }
        if stale { return "The part changed. Reopen Instrument Setup before auditioning or assigning." }
        if let loadError = store.problem { return loadError }
        if draft.unavailable { return "Read-only while the plug-in is missing. Choose an available instrument or keep the current assignment." }
        if actions.needsName { return "Enter an instrument name in Setup." }
        if actions.needsPatch { return "Open the plug-in and capture the patch before saving or assigning." }
        if draft.instrument?.bypass == true { return "Using \(draft.fallbackName) temporarily. Restore the plug-in for its own playback." }
        if let issue = draft.resetIssue { return issue }
        if !replacements.isEmpty { return "Note changes are staged. \(partGuidance)" }
        if !status.isEmpty && statusRevision == store.library.revision { return status }
        if workspace.isPlaying || workspace.isLoading { return "Pause playback to audition." }
        if selection.blocked || selection.passageIssue != nil { return auditionHelp }
        if tab == .mappings && draft.mapping(for: mark).trigger.kind == .unverified {
            return "Unverified trigger. Audition uses simulated articulation until configured."
        }
        if isOlderVersion && actions.modified { return "Duplicate the draft to save it separately from the current library version." }
        return partGuidance
    }

    private var closeButton: some View {
        Button(section == .instruments ? actions.closeTitle : "Close", action: close)
            .keyboardShortcut(.cancelAction)
            .help("Close Instrument Setup. Saved library changes stay in effect.")
    }

    private var footer: some View {
        let passageMeter = isGlobal ? preview.meter : workspace.conductor.meter
        let status = message
        return HStack(spacing: 12) {
            Text(status)
                .lineLimit(3)
                .font(.system(size: 12))
                .foregroundStyle(problem.isEmpty && invalidMark == nil && keyboard.errorMessage == nil ? Color.secondary : Color.studioLoop)
                .help(status)
            if let invalidMark, tab != .mappings || mark != invalidMark {
                Button("Show") { mark = invalidMark; tab = .mappings }
            }
            Spacer(minLength: 0)
            AuditionMeter(meter: keyboard.isReady || keyboard.isLoading ? keyboard.meter : passageMeter)
            Button("Audition", systemImage: "speaker.wave.2", action: audition)
                .disabled(auditionDisabled || selection.passageIssue != nil)
                .help(auditionHelp)
                .fixedSize()
            Divider().frame(height: 22)
            closeButton.fixedSize()
            if let action = actions.primary {
                if action == .add, !draft.percussionHits.isEmpty {
                    Button("Percussion…") {
                        stopPreview()
                        percussionEditor = PalettePercussionDraft(palette: InstrumentPalette(name: draft.name),
                                                                  sound: draft, forScore: true)
                    }
                    .fixedSize()
                    .disabled(actions.needsName || actions.needsPatch || invalidMark != nil || stale)
                    .help("Choose named hits and add them on separate staves or a shared staff.")
                }
                Button {
                    switch action {
                    case .apply, .add: applyDraft()
                    case .review: reviewUpdates()
                    }
                } label: {
                    Text(action.title(for: part))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 215)
                        .fixedSize()
                }
                .fixedSize()
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .fontWeight(.semibold)
                .disabled(actions.disabled)
                .help("\(action.title(for: part))  ⌘Return")
            }
        }
        .padding(.horizontal, 16).frame(height: 55)
        .background(Color.studioPanel)
    }

    private func request(_ action: @escaping () -> Void) {
        stopPreview()
        if dirty {
            nextAction = action
            confirmDiscard = true
        } else {
            action()
        }
    }

    private func close() {
        request { dismiss() }
    }

    private func inform(_ text: String) {
        status = text
        statusRevision = store.library.revision
        problem = ""
    }

    private func load(_ sound: SoundPreset, creating: Bool = false, keepReplacements: Bool = false) {
        stopPreview()
        approvedInstrument = nil
        if isGlobal && draft.instrument != sound.instrument { preview.invalidateAudioUnit(trackID: part.id) }
        if sound.id != base.id { techniqueID = nil }
        if sound.program != base.program && isGlobal { mark = .normal }
        invalid = [:]
        if !keepReplacements { replacements = [:] }
        self.creating = creating
        justSaved = false
        base = sound
        draft = sound
        inform("")
    }

    private func navigate(_ destination: InstrumentSetupSection) {
        guard section != destination else { return }
        request {
            if destination == .plugins { selectedPlugin = draft.instrument }
            if destination == .instruments || actions.unsaved {
                load(current ?? latest ?? part.currentSound)
            }
            search = ""
            paletteDirty = false
            section = destination
        }
    }

    private func select(_ sound: SoundPreset) {
        paletteDirty = false
        section = .instruments
        search = ""
        load(sound)
    }

    private func showPlugin(_ plugin: Plugin) {
        selectedPlugin = plugin
        navigate(.plugins)
    }

    private func configure(_ plugin: Plugin) {
        store.trust(plugin)
        section = .instruments
        tab = .setup
        search = ""
        load(SoundPreset(name: plugin.shortName, instrument: plugin), creating: true)
        openPatch = true
    }

    private func editPatch() {
        guard !stale, !draft.unavailable, store.approve(draft, for: part, review: workspace.reviewPlugins) else { return }
        stopPreview()
        openPatch = true
    }

    private func duplicate() {
        search = ""
        tab = .setup
        load(SoundEditorActions.duplicate(draft, in: store.library), creating: true, keepReplacements: true)
    }

    private func toggleBypass() {
        guard !stale else { return }
        stopPreview()
        do {
            try workspace.toggleSoundBypass(on: part)
            dismiss()
        } catch { problem = error.localizedDescription }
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
            inform("New \(preset.writtenInstrument.name) parts will use \(preset.name). Existing parts are unchanged.")
        } catch { problem = error.localizedDescription }
    }

    private func remove() {
        do {
            try store.update { try $0.remove(base) }
            select(current ?? preferred)
            inform("Removed from the library. Existing scores keep their versions.")
        } catch { problem = error.localizedDescription }
    }

    private func save() {
        guard canSave else { return }
        do {
            if isBuiltIn && base.name == draft.name {
                throw ScoreError.invalid("Give this custom instrument a name in Setup or choose Duplicate.")
            }
            var instrument = draft
            if instrument.revision == 0 { instrument.usesProgramAsFallback = true }
            let result = try store.update { try $0.save(instrument) }
            search = ""
            load(result, keepReplacements: true)
            justSaved = true
            inform("Saved \(result.versionName) to the library. Existing parts are unchanged.")
        } catch { problem = error.localizedDescription }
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
        if stale { throw ScoreError.invalid("Reopen Instrument Setup to use the latest score.") }
        if actions.needsPatch {
            throw ScoreError.invalid("Load and capture a patch before using this instrument.")
        }
    }

    private func applyDraft() {
        stopPreview()
        do {
            try requirePatch()
            if isGlobal {
                if try workspace.addInstrument(draft) { dismiss() }
            } else if !OverrideImpact.groups(part: part, target: draft, pending: replacements).isEmpty {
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
        case .approved: inform("Instrument approved. Press a key to play \(draft.name).")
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
