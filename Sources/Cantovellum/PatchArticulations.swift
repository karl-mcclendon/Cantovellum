import AppKit
import Orchestra
import ScoreCore
import SwiftUI

extension SoundPreset {
    func selectedTechnique(id: String?) -> PatchTechnique? {
        guard instrument != nil else { return nil }
        let items = techniques
        if let selected = items.first(where: { $0.id == id }) { return selected }
        if let normal = technique(for: .normal) { return normal }
        let reset = techniqueReset
        return items.first { $0.name == reset.technique && $0.trigger == reset.trigger } ?? items.first
    }

    var resetIssue: String? {
        let reset = mapping(for: .normal).trigger
        guard let blocked = mappings.first(where: {
            $0.written != .normal && $0.trigger.conflicts(withReset: reset)
        }) else { return nil }
        let required = blocked.trigger.kind == .keyswitch ? "a keyswitch" : "CC \(blocked.trigger.number)"
        return "\(blocked.written.title) needs \(required) on Normal. Reassign or clear \(blocked.written.title) before changing the reset."
    }
}

extension SoundTrigger {
    func conflicts(withReset normal: SoundTrigger) -> Bool {
        sendsMIDI && (kind != normal.kind || kind == .controller && number != normal.number)
    }
}

private extension SoundTrigger {
    var switchLabel: String {
        switch kind {
        case .keyswitch: return "\(Pitch.name(number))  ·  \(number)"
        case .controller: return "CC \(number)  ·  \(value)"
        case .none, .unverified: return kind.title
        }
    }
}

enum InstrumentInspectorTab {
    case setup, articulations, mappings
}

struct PatchArticulations: View {
    @Binding var draft: SoundPreset
    @Binding var tab: InstrumentInspectorTab
    @Binding var mark: Articulation
    @Binding var techniqueID: String?
    @Binding var editing: PatchTechnique?
    @Binding var problem: String
    @Binding var confirmation: Change?
    @Binding var invalid: [Articulation: [PlaybackField: String]]
    let notePlayback: String?
    let review: (Change, SoundPreset) -> Void
    let template: (SoundTemplate) -> Void
    let compact: Bool
    let onPlugin: (Plugin) -> Void
    let onPatch: () -> Void
    @State private var showStaff = false

    struct Change {
        let title: String
        let message: String
        let action: String
        var role: ButtonRole? = .destructive
        let apply: () -> Void
    }

    var body: some View {
        let items = draft.instrument == nil ? [] : draft.techniques
        VStack(alignment: .leading, spacing: 0) {
            controls(items)
            if tab == .setup {
                InstrumentDetails(draft: $draft, onPlugin: onPlugin, onPatch: onPatch)
            } else if tab == .mappings {
                mappings
            } else if let current = draft.selectedTechnique(id: techniqueID) {
                let links = Dictionary(grouping: Articulation.allCases, by: { draft.technique(for: $0)?.id })
                Divider()
                GeometryReader { space in
                    HStack(spacing: 0) {
                        catalog(items, current: current, links: links)
                        Divider()
                        details(current, marks: links[current.id] ?? [])
                            .frame(width: min(252, max(210, space.size.width * 0.32)))
                            .disabled(draft.unavailable)
                    }
                }
            } else {
                Divider()
                empty
            }
        }
        .sheet(item: $editing) { item in
            let editingExisting = items.contains { $0.id == item.id }
            TechniqueEditor(item: item, editing: editingExisting, draft: draft,
                            marks: editingExisting ? linkedMarks(item) : []) { next in
                draft = next
                techniqueID = item.id
            }
        }
        .alert(confirmation?.title ?? "", isPresented: Binding(
            get: { confirmation != nil },
            set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { change in
            Button("Cancel", role: .cancel) {}
            Button(change.action, role: change.role, action: change.apply)
        } message: { change in Text(change.message) }
    }

    private func controls(_ items: [PatchTechnique]) -> some View {
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Picker("Instrument editor", selection: $tab) {
                Text("Setup").tag(InstrumentInspectorTab.setup)
                Text(items.isEmpty ? "Articulations" : "Articulations (\(items.count))").tag(InstrumentInspectorTab.articulations)
                Text("Written Markings").tag(InstrumentInspectorTab.mappings)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if tab != .setup && (!draft.unavailable || (tab == .mappings && compact)) {
                tools
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var tools: some View {
        HStack(spacing: 10) {
            Spacer()
            if tab == .mappings {
                if compact {
                    Button("Staff") { showStaff = true }
                        .help("Select a written marking on the staff")
                        .popover(isPresented: $showStaff) {
                            SoundStaff(draft: draft, mark: Binding(get: { mark }, set: {
                                mark = $0
                                showStaff = false
                            }))
                            .frame(width: 580)
                            .padding(8)
                        }
                }
                if !draft.unavailable, draft.localMarks != nil {
                    Button("Restore Saved Rules…") {
                        guard let next = restored() else { return }
                        confirmation = Change(title: "Restore all written rules from v\(draft.revision)?",
                                              message: "This replaces the marking assignments, matches, triggers and timing. The articulation list stays unchanged.",
                                              action: "Restore") {
                            draft = next
                            invalid = [:]
                        }
                    }
                }
                Menu("Map Templates") {
                    Button("General MIDI") { template(.builtIn) }
                    if draft.instrument != nil {
                        Button("BBCSO Core · Solo Flute") { template(.bbcsoCoreFlute) }
                        Button("Berlin Orchestra Created with Berklee · Flute") { template(.berkleeFlute) }
                    }
                }
                .fixedSize().disabled(draft.unavailable)
                .help("Replace this map. Verify switches against the loaded patch.")
            } else if draft.instrument != nil {
                Button("Add Articulation…", systemImage: "plus") {
                    editing = PatchTechnique(name: "", trigger: .init(kind: .unverified))
                }
                if draft.canRevertTechniques {
                    Button("Restore List…") {
                        var next = draft
                        next.revertTechniques()
                        stage(next, title: "Restore the patch list?", action: "Restore",
                              message: "Discard custom articulations and restore linked patch switches. Use Restore Saved Rule in Written Markings to revert a separate rule.")
                    }
                }
            }
        }
    }

    private var mappings: some View {
        VStack(spacing: 0) {
            if !compact {
                SoundStaff(draft: draft, mark: $mark)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }
            Divider()
            HStack(spacing: 0) {
                SoundMapList(draft: draft, mark: $mark)
                Divider()
                MappingDetails(row: Binding(get: { draft.mapping(for: mark) }, set: { draft.setMapping($0) }),
                               invalid: Binding(get: { invalid[mark] ?? [:] }, set: { invalid[mark] = $0 }),
                               draft: draft, override: notePlayback,
                               assign: { assign($0, to: mark) }, restore: { assign(nil, to: mark, restore: true) },
                               select: { mark = $0 })
                    .frame(width: 252)
                    .id(mark)
                    .disabled(draft.unavailable)
            }
        }
    }

    private var empty: some View {
        let builtIn = draft.instrument == nil
        return VStack(spacing: 12) {
            Image(systemName: builtIn ? "pianokeys" : "waveform")
                .font(.system(size: 28)).foregroundStyle(Color.studioAccent)
            Text(builtIn ? "Built-in \(Instrument.lookup(draft.program).name)" : "No patch articulations configured")
                .font(.headline)
            Text(builtIn ? "This built-in instrument uses timing and velocity to interpret written markings." :
                 draft.unavailable ? "The saved instrument has no custom articulations." :
                 "Add the articulations and switches from the instrument’s patch, or use written playback rules.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            Button(draft.unavailable ? "View Written Markings" : "Edit Written Markings") { tab = .mappings }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func linkedMarks(_ item: PatchTechnique) -> [Articulation] {
        Articulation.allCases.filter { draft.technique(for: $0)?.id == item.id }
    }

    private func catalog(_ items: [PatchTechnique], current: PatchTechnique, links: [String?: [Articulation]]) -> some View {
        let selection = Binding<String?>(get: { current.id }, set: { if let id = $0 { techniqueID = id } })
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("ARTICULATION").frame(maxWidth: .infinity, alignment: .leading)
                Text("SWITCH").frame(width: 82, alignment: .leading)
                Text("MARKING").frame(width: 134, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .frame(height: 29)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .background(Color.studioPanel)
            ScrollViewReader { proxy in
                List(items, selection: selection) { item in
                    let marks = links[item.id] ?? []
                    let labels = marks.map(\.title).joined(separator: ", ")
                    let selected = item.id == current.id
                    HStack(spacing: 8) {
                        Text(item.name).fontWeight(.medium).lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(item.trigger.switchLabel)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(item.trigger.kind == .unverified ? Color.studioLoop : Color.secondary)
                            .frame(width: 82, alignment: .leading)
                        VStack(alignment: .leading, spacing: 4) {
                            if marks.isEmpty { Text("—").foregroundStyle(.secondary) }
                            ForEach(marks, id: \.self) { written in
                                Button(written.title) {
                                    techniqueID = item.id
                                    show(written)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.studioAccent)
                                .help("Edit \(written.title) → \(item.name)")
                                .accessibilityLabel("Map \(written.title)")
                            }
                        }
                        .font(.system(size: 11))
                        .frame(width: 134, alignment: .leading)
                    }
                    .font(.system(size: 12))
                    .padding(6)
                    .frame(minHeight: 30)
                    .background(selected ? Color.studioAccent.opacity(0.20) : .clear)
                    .overlay(alignment: .leading) { if selected { Color.studioAccent.frame(width: 3) } }
                    .contentShape(Rectangle())
                    .tag(item.id)
                    .help([item.name, item.trigger.switchLabel, labels].filter { !$0.isEmpty }.joined(separator: " · "))
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(item.name)
                    .accessibilityValue(item.trigger.switchLabel + (labels.isEmpty ? "" : ", " + labels))
                    .listRowInsets(EdgeInsets())
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .accessibilityLabel("Patch articulations")
                .onChange(of: current.id, initial: true) { previous, id in
                    proxy.scrollTo(id, anchor: compact && previous == id ? .center : nil)
                }
            }
        }
    }

    private func details(_ item: PatchTechnique, marks: [Articulation]) -> some View {
        let trigger = item.trigger
        return ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                Text(item.name).font(.system(size: 15, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Edit…") { editing = item }
                    Button("Remove…", role: .destructive) { remove(item) }
                        .disabled(!marks.isEmpty)
                        .help(marks.isEmpty ? "Remove articulation" : "Reassign linked markings before removing this articulation.")
                }
                Divider()
                Text("Written markings").fontWeight(.semibold)
                ForEach(marks, id: \.self) { written in
                    HStack {
                        Button {
                            show(written)
                        } label: {
                            HStack(spacing: 4) {
                                Text(written.title).fixedSize(horizontal: false, vertical: true)
                                Spacer()
                                Text(draft.mapping(for: written).match.title)
                                    .font(.caption).foregroundStyle(.secondary).fixedSize()
                                Image(systemName: "chevron.right")
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.studioAccent)
                        Button("Unlink") { assign(nil, to: written) }
                            .help("Use the generic playback rule for \(written.title).")
                            .accessibilityLabel("Unlink \(written.title)")
                    }
                }
                Menu("Assign to Marking") {
                    MarkingMenuItems(sound: draft, selected: marks, assigning: item) { written in
                        assign(item, to: written)
                    }
                }
                .fixedSize()
                if marks.isEmpty {
                    Text("Choose this articulation in Note Properties (⌘I) or assign a written marking.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                Text("Patch trigger").fontWeight(.semibold)
                if trigger.sendsMIDI {
                    LabeledContent(trigger.kind.title, value: trigger.switchLabel)
                    if trigger.kind == .keyswitch { LabeledContent("Velocity", value: String(trigger.value)) }
                    LabeledContent("Lead ticks", value: String(trigger.leadTicks))
                } else {
                    Text(trigger.kind.title)
                }
                if trigger.kind == .unverified {
                    Text("Edit the trigger to verify this articulation.").foregroundStyle(Color.studioLoop)
                } else if trigger.sendsMIDI && draft.instrument?.bypass != true && !draft.canPlay(trigger, reset: draft.techniqueReset.trigger) {
                    Text("Assign a matching trigger to Normal to restore the patch after each articulation.")
                        .foregroundStyle(Color.studioLoop)
                    Button("Configure Normal…") { show(.normal) }
                }
            }
            .controlSize(.small)
            .font(.system(size: 12))
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.studioPanel)
        .id(item.id)
    }

    private func show(_ written: Articulation) {
        mark = written
        tab = .mappings
    }

    private func restored(_ written: Articulation? = nil) -> SoundPreset? {
        var next = draft
        do {
            if let written { try next.restoreMapping(for: written) }
            else { try next.restoreMappings() }
            return next
        } catch {
            let title = written.map { "Cannot restore \($0.title)" } ?? "Cannot restore saved rules"
            confirmation = Change(title: title, message: error.localizedDescription,
                                  action: "Show Articulations", role: nil) {
                tab = .articulations
            }
            return nil
        }
    }

    private func assign(_ item: PatchTechnique?, to written: Articulation, restore: Bool = false) {
        var next = draft
        if restore {
            guard let saved = restored(written) else { return }
            next = saved
        } else if let item { next.assignTechnique(item, to: written) }
        else { next.removeMapping(for: written) }
        let target = next.mapping(for: written)
        if let issue = next.resetIssue, written == .normal || target.trigger.sendsMIDI {
            problem = issue
            return
        }
        let update = {
            draft = next
            invalid[written] = nil
            if let item { techniqueID = item.id }
            mark = written
        }
        guard item == nil || draft.hasRule(for: written) else {
            update()
            return
        }
        let title = restore ? "Restore \(written.title) from v\(draft.revision)?" :
            item == nil ? "Use generic \(written.title) playback?" : "Replace the \(written.title) rule?"
        let reset = written == .normal ? "\nNormal also restores the patch after each articulation." : ""
        let message = draft.mapping(for: written).changes(to: target) + reset
        confirmation = Change(title: title, message: message, action: restore ? "Restore" : "Replace", apply: update)
    }

    private func remove(_ item: PatchTechnique) {
        do {
            var next = draft
            try next.removeTechnique(id: item.id)
            stage(next, title: "Remove \(item.name)?", action: "Remove",
                  message: "This removes the articulation from the draft. Other parts keep their current instrument.")
        } catch { problem = error.localizedDescription }
    }

    private func stage(_ next: SoundPreset, title: String, action: String, message: String) {
        let change = Change(title: title, message: message, action: action) {
            draft = next
            techniqueID = nil
        }
        review(change, next)
    }
}

private struct TechniqueEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var item: PatchTechnique
    let editing: Bool
    let draft: SoundPreset
    let marks: [Articulation]
    let save: (SoundPreset) -> Void
    @State private var invalid: [PlaybackField: String] = [:]

    private var update: Result<SoundPreset, Error>? {
        var candidate = item
        candidate.name = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard invalid.isEmpty, !candidate.name.isEmpty else { return nil }
        return Result {
            var next = draft
            try next.upsertTechnique(candidate)
            if draft.resetIssue == nil, let issue = next.resetIssue { throw ScoreError.invalid(issue) }
            return next
        }
    }

    var body: some View {
        let update = self.update
        VStack(alignment: .leading, spacing: 12) {
            Text(editing ? "Edit Articulation" : "Add Articulation").font(.headline)
            TextField("Articulation name", text: $item.name).textFieldStyle(.roundedBorder)
            TriggerControls(trigger: $item.trigger, invalid: $invalid,
                            normal: draft.techniqueReset.trigger, freeKey: draft.firstFreeKeyswitch)
            if !marks.isEmpty {
                Text("Also updates " + marks.map(\.title).joined(separator: ", ") + " in Written Markings.")
                    .foregroundStyle(.secondary)
            }
            if case let .failure(error) = update {
                Text(error.localizedDescription).foregroundStyle(Color.studioLoop)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(editing ? "Apply" : "Add") {
                    guard case let .success(next) = update else { return }
                    save(next)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled((try? update?.get()) == nil)
            }
        }
        .padding(20).frame(width: 380)
        .background(Color.studioPanel)
        .preferredColorScheme(.dark)
    }
}
