import AppKit
import Orchestra
import ScoreCore
import SwiftUI

struct SoundLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var workspace: Workspace
    @ObservedObject private var store: SoundStore
    private let editorID: UUID
    private let isGlobal: Bool
    @StateObject private var preview = Conductor()
    @State private var part: Track
    @State private var base: SoundPreset
    @State private var draft: SoundPreset
    @State private var mark: Articulation
    @State private var search = ""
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

    init(workspace: Workspace, editor: SoundEditor) {
        self.workspace = workspace
        self.store = workspace.sounds
        editorID = editor.id
        isGlobal = editor.isGlobal
        _part = State(initialValue: editor.track)
        _base = State(initialValue: editor.track.currentSound)
        _draft = State(initialValue: editor.track.currentSound)
        _mark = State(initialValue: editor.mark)
        _openPatch = State(initialValue: editor.editPatch && !editor.track.currentSound.unavailable)
    }

    private var instrument: Instrument { Instrument.lookup(part.program) }
    private var preferred: SoundPreset { store.library.defaultSound(for: part.program) }
    private var builtIn: SoundPreset { .builtIn(program: part.program) }
    private var saved: [SoundPreset] { store.library.sounds(for: part.program).filter { $0.id != builtIn.id } }
    private var isSaved: Bool { saved.contains(base) }
    private var isCustom: Bool { base != builtIn && !isSaved }
    private var modified: Bool { base != draft }
    private var isApplied: Bool { draft == part.currentSound }
    private var revision: SoundPreset? { saved.first { $0.id == base.id && $0.revision == base.revision } }
    private var refreshedSound: SoundPreset? {
        guard isGlobal, base.revision > 0, !isSaved, store.problem == nil,
              !modified, !openPatch, saveInfo == nil, !confirmDelete, !confirmTemplate else { return nil }
        return saved.first { $0.id == base.id } ?? preferred
    }
    private var defaultHelp: String {
        if draft.unavailable { return "This plug-in is unavailable." }
        if modified || isCustom { return "Save this sound before making it the default." }
        if base == preferred { return "Already the default for new \(instrument.name) parts." }
        return "Use this sound on new \(instrument.name) parts across projects."
    }
    private var useLabel: String {
        if isApplied { return "In use" }
        if !modified && isSaved && draft.replacesVersion(on: part) {
            return "Review Updates…"
        }
        return "Use for \(part.name)"
    }

    private var mapping: Binding<ArticulationMapping> {
        Binding(get: { draft.mapping(for: mark) }, set: { draft.setMapping($0) })
    }

    private var auditionHelp: String {
        mark == .normal ? "Audition plays three notes with the normal articulation."
            : "Audition plays Normal → \(mark.title) → Normal."
    }

    var body: some View {
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 820)
        VStack(spacing: 0) {
            titleBar
            Divider()
            HStack(spacing: 0) {
                if isGlobal { browser } else { shelf }
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    soundTitle
                    SoundStaff(mark: $mark)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                    Divider()
                    HStack(spacing: 0) {
                        SoundMapList(draft: draft, mark: $mark)
                        Divider()
                        MappingDetails(row: mapping, normal: draft.mapping(for: .normal),
                                       hasPlugin: draft.instrument != nil, select: { mark = $0 })
                            .frame(width: 252)
                    }
                }
            }
            Divider()
            footer
        }
        .frame(width: min(1120, max(880, screen.width - 64)), height: min(730, max(500, screen.height - 108)))
        .background(Color.studioBase)
        .foregroundStyle(.primary)
        .tint(.studioAccent)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(modified)
        .sheet(isPresented: $openPatch) {
            if let plugin = draft.instrument {
                SoundPatchEditor(plugin: plugin) { snapshot in
                    draft.capturePatch(snapshot)
                    if let plugin = draft.instrument { store.trust(plugin) }
                    inform("Patch captured. Verify your Normal and marked triggers before auditioning.")
                }
            }
        }
        .sheet(item: $saveInfo) { info in
            SoundSaveSheet(draft: draft, update: info.update,
                           updatingDefault: info.update && base.id == preferred.id, save: save)
        }
        .sheet(item: $comparing, onDismiss: { if didUpdate { dismiss() } }) { sound in
            SoundVersionSheet(workspace: workspace, sound: sound, preferredPart: part.id) { didUpdate = true }
        }
        .alert("Replace this articulation map?", isPresented: $confirmTemplate) {
            Button("Keep Map", role: .cancel) {}
            Button("Replace Map", role: .destructive) { draft.applyTemplate(pendingTemplate) }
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
            Text(isGlobal ? "This draft has not been saved to the library." : "This draft has not been saved or assigned to \(part.name).")
        }
        .alert("Remove \(base.name) from My Library?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive, action: remove)
        } message: {
            Text("Existing parts keep their saved versions.")
        }
        .onChange(of: draft) { _, _ in
            problem = ""
            if modified { status = "" }
        }
        .onChange(of: modified || openPatch || saveInfo != nil, initial: true) { _, pending in
            if workspace.soundEditor?.id == editorID { workspace.hasUnsavedSoundDraft = pending }
        }
        .onChange(of: refreshedSound) { _, sound in
            if let sound { load(sound) }
        }
        .onChange(of: isGlobal ? preview.errorMessage : nil) { _, error in
            if let error { problem = error }
        }
        .onDisappear { if isGlobal { preview.stop() } }
    }

    private var titleBar: some View {
        HStack(spacing: 14) {
            Label(isGlobal ? "Instrument Setup" : "Part Sound", systemImage: "waveform")
                .font(.system(size: 15, weight: .semibold))
            Divider().frame(height: 20)
            if isGlobal {
                Text(instrument.name).fontWeight(.semibold)
                Text("Defaults for new parts across projects").foregroundStyle(.secondary)
            } else {
                Text(part.name).fontWeight(.semibold)
                Text(instrument.name).foregroundStyle(.secondary)
                Label(part.currentSound.versionName, systemImage: "pin.fill")
                    .foregroundStyle(Color.studioAccent)
                    .help("Current sound stored in this score")
            }
            Spacer(minLength: 0)
            Button("Done") { request { dismiss() } }.keyboardShortcut(.cancelAction)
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

    private var shelf: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("My Library").font(.headline)
            TextField("Search \(instrument.name) sounds", text: $search)
                .textFieldStyle(.roundedBorder)
            Menu {
                UnitChoices(choices: Catalog.instruments, selected: nil) { plugin in
                    request { configure(plugin) }
                }
                if Catalog.instruments.isEmpty { Text("No Audio Units available") }
            } label: {
                Label("New Audio Unit Sound", systemImage: "plus")
            }
            .help("Open an isolated instrument editor and capture a patch.")
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if part.currentSound != builtIn && !saved.contains(part.currentSound) {
                        soundRow(part.currentSound, subtitle: "This score")
                    }
                    if isCustom && base != part.currentSound {
                        soundRow(base, subtitle: base.revision > 0 ? "Previous v\(base.revision)" : "New sound")
                    }
                    soundRow(builtIn)
                    ForEach(saved) { sound in soundRow(sound) }
                }
            }
            Divider()
            Text("NEW \(instrument.name.uppercased()) PARTS")
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            Menu(preferred.name) {
                ForEach([builtIn] + saved) { sound in
                    Button(sound.name) { setDefault(sound) }
                        .disabled(sound.unavailable)
                }
            }
            Text("Used across projects. Existing parts keep their saved sound and map.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 218)
        .background(Color.studioPanel)
    }

    @ViewBuilder private func soundRow(_ sound: SoundPreset, subtitle: String? = nil) -> some View {
        if search.isEmpty || (sound.name + " " + sound.patch + " " + sound.sourceName)
            .localizedCaseInsensitiveContains(search) {
            let selected = base == sound
            let usage = [
                selected ? "Selected for preview" : nil,
                sound == part.currentSound ? "Pinned to \(part.name)" : nil,
                sound == preferred ? "Default for new parts" : nil,
                sound.unavailable ? "Plug-in unavailable" : nil
            ].compactMap { $0 }.joined(separator: ", ")
            Button {
                if !selected { request { load(sound) } }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "waveform").font(.title3).foregroundStyle(Color.studioAccent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(sound.name).fontWeight(.medium).lineLimit(2)
                        Text(subtitle ?? sound.sourceName + (sound.revision > 0 ? " · v\(sound.revision)" : ""))
                            .lineLimit(1).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    VStack(spacing: 3) {
                        if sound == preferred {
                            Image(systemName: "star.fill").foregroundStyle(Color.studioLoop).help("Default for new parts")
                        }
                        if sound == part.currentSound {
                            Image(systemName: "checkmark").foregroundStyle(Color.studioAccent).help("In use")
                        }
                        if sound.unavailable { Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.studioLoop) }
                    }
                    .font(.system(size: 10, weight: .bold))
                }
                .padding(9)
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
    }

    private var soundTitle: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(draft.versionName)
                    .font(.system(size: 18, weight: .semibold))
                    .lineLimit(1)
                    .help(draft.versionName)
                if modified { Text("Edited").foregroundStyle(Color.studioLoop) }
                Spacer(minLength: 2)
                Button("Save As…") { saveInfo = SaveInfo(update: false) }
                    .help("Save a copy as a new sound")
                Button("Save Version…") { saveInfo = SaveInfo(update: true) }
                    .disabled(isGlobal ? !isSaved : revision == nil)
                    .help("Publish a new version. Current parts stay pinned.")
                if isGlobal && draft == preferred {
                    Label("Default", systemImage: "star.fill").foregroundStyle(Color.studioLoop)
                        .help(defaultHelp)
                } else {
                    Button("Make Default", systemImage: "star") { setDefault(base) }
                        .disabled(modified || base == preferred || isCustom || draft.unavailable)
                        .help(defaultHelp)
                }
                Menu {
                    if !isGlobal {
                        Button("Review Updates…") { comparing = draft }
                            .disabled(modified || !isSaved || !workspace.score.tracks.contains(where: draft.replacesVersion))
                    }
                    Button("Revert Changes") { request { load(base) } }.disabled(!modified)
                    Button("Remove from Library…", role: .destructive) { confirmDelete = true }
                        .disabled(!isSaved || modified)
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
                Menu("Map Templates") {
                    Button("General MIDI") { template(.builtIn) }
                    if instrument.program == 73 {
                        Button("BBCSO Core · Solo Flute") { template(.bbcsoCoreFlute) }
                            .disabled(draft.instrument == nil)
                        Button("Berlin Orchestra Created with Berklee · Flute") { template(.berkleeFlute) }
                            .disabled(draft.instrument == nil)
                    }
                }
                .fixedSize().help("Replace this map. Verify switches against the loaded patch.")
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 16).padding(.vertical, 13)
    }

    private var message: String {
        if !problem.isEmpty { return problem }
        if let loadError = store.problem { return loadError }
        if base.revision > 0 && (revision == nil || (isGlobal && !isSaved)) {
            let current = saved.first { $0.id == base.id }
            let change = current.map { "My Library has v\($0.revision)." } ?? "This sound is no longer in My Library."
            if isGlobal { return change + " Choose Save As to keep this draft." }
            return change + (modified ? " Save As preserves your draft." : " This score keeps its saved sound.")
        }
        if draft.unavailable {
            if isGlobal { return "\(draft.sourceName) is missing. Select another sound for this instrument." }
            return "\(draft.sourceName) is missing. Use built-in temporarily from the Sound menu."
        }
        if draft.instrument != nil && draft.instrument?.state == nil {
            return "Load a patch to capture its settings."
        }
        if draft.instrument?.bypass == true { return "Bypassed. Edit the patch to restore playback." }
        if !status.isEmpty && statusRevision == store.library.revision { return status }
        if draft.mapping(for: mark).trigger.kind == .unverified {
            return "Unverified trigger. Audition uses simulated articulation until configured."
        }
        if modified {
            if isGlobal { return "Save changes to the library for future parts. Existing scores keep their versions." }
            return "Use for \(part.name) changes only this score. Save As creates a reusable sound."
        }
        return auditionHelp
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text(message)
                .lineLimit(3)
                .font(.system(size: 12))
                .foregroundStyle(problem.isEmpty ? Color.secondary : Color.studioLoop)
                .help(message)
            Spacer(minLength: 0)
            AuditionMeter(meter: isGlobal ? preview.meter : workspace.conductor.meter)
            Button("Audition", systemImage: "speaker.wave.2", action: audition)
                .disabled(workspace.isPlaying || workspace.isLoading || draft.unavailable || draft.instrument?.bypass == true)
                .help(auditionHelp)
            if !isGlobal {
                Button(useLabel) {
                    if !modified && isSaved && draft.replacesVersion(on: part) {
                        comparing = draft
                        return
                    }
                    guard validatedPart() != nil, workspace.useSound(draft, on: part.id) else { return }
                    dismiss()
                }
                .lineLimit(1)
                .buttonStyle(.borderedProminent)
                .disabled(isApplied || draft.unavailable)
            }
        }
        .padding(.horizontal, 16).frame(height: 55)
        .background(Color.studioPanel)
    }

    private func request(_ action: @escaping () -> Void) {
        if modified {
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

    private func load(_ sound: SoundPreset) {
        if isGlobal {
            preview.stop()
            if draft.instrument != sound.instrument { preview.invalidateAudioUnit(trackID: part.id) }
        }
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
        if draft.mappings.isEmpty {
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
        load(result)
        if isGlobal {
            let scope = result == self.preferred ? " New \(instrument.name) parts will use this version." : ""
            inform("Saved \(result.versionName)." + scope)
        } else {
            inform("Saved \(result.versionName). Choose Use for \(part.name) to apply it.")
        }
    }

    private func validatedPart() -> Track? {
        do {
            if draft.instrument != nil && draft.instrument?.state == nil && base != part.currentSound {
                throw ScoreError.invalid("Load and capture a patch before using this sound.")
            }
            return try part.applyingSound(draft)
        } catch {
            problem = error.localizedDescription
            return nil
        }
    }

    private func audition() {
        guard let track = validatedPart(), store.approve(draft, for: part, review: workspace.reviewPlugins) else { return }
        if isGlobal {
            problem = ""
            preview.auditionPassage(track, articulation: mark, in: Score(tracks: [track]),
                                    pitch: track.auditionPitch(fallback: 72))
            return
        }
        let pitch = workspace.selectedTrackID == part.id ? workspace.selectedNotes.first?.pitch : nil
        workspace.conductor.auditionPassage(track, articulation: mark, in: workspace.score,
                                             pitch: pitch ?? track.auditionPitch(fallback: 72))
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
                Label("New \(Instrument.lookup(draft.program).name) parts will use this version.", systemImage: "star.fill")
            } else {
                Toggle("Make default for new \(Instrument.lookup(draft.program).name) parts", isOn: $preferred)
            }
            Text(update ? "Existing scores keep their current version." : "Only the patch and articulation map are shared across scores.")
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
