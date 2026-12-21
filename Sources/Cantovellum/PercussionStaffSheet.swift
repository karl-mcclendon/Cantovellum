import ScoreCore
import SwiftUI

struct PercussionStaffSheet: View {
    private struct Swap: Identifiable {
        let first: PercussionHit
        let second: PercussionHit
        var id: String { first.id }
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject var workspace: Workspace
    @State var draft: PalettePercussionDraft
    var availableSize: CGSize? = nil
    let apply: (PalettePercussionDraft, Bool) throws -> Void
    @StateObject private var audition = PercussionAudition()
    @State private var search = ""
    @State private var selectedID: String?
    @State private var highlighted: String?
    @State private var problem = ""
    @State private var swap: Swap?
    @State private var wholeKit = false
    @FocusState private var focus: BrowserFocus?
    @FocusState private var naming: Bool

    private var hits: [PercussionHit] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty { return draft.catalog }
        return draft.catalog.filter {
            $0.name.localizedStandardContains(query) || $0.id.localizedStandardContains(query) || String($0.pitch) == query
        }
    }

    private var fallback: Bool { draft.sound.unavailable || draft.sound.instrument?.bypass == true }

    var body: some View {
        let screen = availableSize ?? NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 820)
        return VStack(spacing: 0) {
            title
            Divider()
            HStack(spacing: 0) {
                catalog
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    layout
                    if !draft.previewHits.isEmpty {
                        PercussionStaffPreview(hits: draft.previewHits, selectedID: selectedID,
                                               separate: draft.splitting) { selectedID = $0 }
                            .frame(height: 112)
                    }
                    if !draft.hits.isEmpty {
                        assignments
                    } else {
                        Text(draft.movingLast ? "The destination staff is shown above." : "Select hits to make a staff.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            Divider()
            footer
        }
        .frame(width: min(930, max(790, screen.width - 96)), height: min(630, max(450, screen.height - 94)))
        .controlSize(.small)
        .background(Color.studioBase)
        .tint(.studioAccent)
        .preferredColorScheme(.dark)
        .onAppear {
            selectedID = draft.hits.first?.id
            if draft.hits.isEmpty { focus = .search } else { naming = true }
        }
        .onDisappear { audition.stop() }
        .onChange(of: workspace.isPlaying || workspace.isLoading) { _, busy in
            if busy { audition.stop() }
        }
        .alert(item: $swap) { pair in
            Alert(title: Text("Swap positions?"),
                  message: Text("\(pair.second.name) occupies \(PercussionHit.positionName(pair.second.position)). Swap with \(pair.first.name)?"),
                  primaryButton: .default(Text("Swap Positions")) {
                      attempt { try draft.setPosition(pair.second.position, for: pair.first.id, swapping: pair.second.id) }
                  }, secondaryButton: .cancel(Text("Keep Positions")))
        }
        .alert("Use the whole kit?", isPresented: $wholeKit) {
            Button("Keep Layout", role: .cancel) {}
            Button("Use Whole Kit", role: .destructive) { commit(whole: true) }
        } message: {
            Text("Remove the named layout from \(draft.source.name). The instrument and all other staves stay unchanged.")
        }
    }

    private var title: some View {
        HStack {
            Text(draft.adding ? "Add Percussion" : "Edit Percussion")
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            if !draft.forScore, draft.source.snapshot != nil { Text("Pinned copy").foregroundStyle(.secondary) }
            Text(draft.sound.versionName).lineLimit(1).truncationMode(.middle).help(draft.sound.versionName)
            if fallback {
                Label("Built-in playback", systemImage: "exclamationmark.triangle").foregroundStyle(Color.studioLoop)
            }
        }
        .padding(.horizontal, 16).frame(height: 44)
        .background(Color.studioRaised)
    }

    private var catalog: some View {
        let results = hits
        return VStack(alignment: .leading, spacing: 0) {
            BrowserSearch(noun: "hits", search: $search, focus: $focus) {
                let match = (try? PercussionHit.resolve(search, in: results)) ?? (results.count == 1 ? results.first : nil)
                if let match {
                    if draft.hits.contains(where: { $0.id == match.id }) {
                        selectedID = match.id
                        highlighted = match.id
                    } else {
                        toggle(match)
                        focus = .search
                    }
                } else {
                    highlighted = results.first?.id
                    focus = .list
                }
            }
            Divider()
            List(selection: $highlighted) {
                ForEach(results) { hit in
                    let selected = draft.hits.contains { $0.id == hit.id }
                    let moved = draft.moved(hit.id)
                    Button { toggle(hit) } label: {
                        HStack(spacing: 7) {
                            Image(systemName: selected ? "checkmark.square.fill" : "square")
                                .foregroundStyle(selected ? Color.studioAccent : Color.secondary)
                            Text(hit.name).lineLimit(2)
                            Spacer(minLength: 2)
                            Text(moved ? "Moved" : "\(hit.pitch)").monospacedDigit().foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(moved || draft.movingLast || (selected && !draft.canRemove))
                    .tag(hit.id)
                    .help("\(hit.name) · Key \(hit.pitch)")
                    .accessibilityLabel(hit.name)
                    .accessibilityValue(moved ? "Moved" : selected ? "Selected" : "Available")
                }
                if results.isEmpty { Text("No matching hits").foregroundStyle(.secondary) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .focused($focus, equals: .list)
            .accessibilityLabel("Instrument hits")
            .onKeyPress(keys: [.space, .return]) { press in
                guard press.modifiers.intersection([.command, .control, .option]).isEmpty else { return .ignored }
                guard let hit = results.first(where: { $0.id == highlighted }) ?? results.first else { return .ignored }
                toggle(hit)
                return .handled
            }
            Divider()
            Text("\(draft.hits.count) of \(draft.catalog.count) hits selected")
                .foregroundStyle(.secondary)
                .padding(12)
        }
        .frame(width: 220)
        .background(Color.studioPanel)
    }

    private var layout: some View {
        HStack(spacing: 10) {
            if draft.splitting {
                Text("\(draft.hits.count) staves · Named by hit").frame(maxWidth: .infinity, alignment: .leading)
            } else if draft.movingLast {
                Text("Move the final hit").fontWeight(.medium)
            } else {
                TextField("Staff name", text: Binding(get: { draft.name }, set: { draft.rename($0) }))
                    .textFieldStyle(.roundedBorder)
                    .focused($naming)
                    .accessibilityLabel("Staff name")
            }
            if draft.hits.count > 1 {
                Picker("Staff grouping", selection: Binding(get: { draft.separate }, set: { value in
                    attempt { try draft.setSeparate(value) }
                })) {
                    Text("Shared Staff").tag(false)
                    Text("Separate Staves").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(!draft.canShare)
                .help("One shared staff has a single mix. Separate staves each have their own mix.")
            } else if !draft.hits.isEmpty {
                Text("One centered line").foregroundStyle(.secondary)
            }
        }
        .frame(height: 26)
    }

    private var assignments: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Hit").frame(maxWidth: .infinity, alignment: .leading)
                Text("Position").frame(width: 113, alignment: .leading)
                HStack(spacing: 5) {
                    Text("Notehead")
                    Button(action: nextHead) { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.studioAccent)
                        .keyboardShortcut("h", modifiers: [.command, .control])
                        .accessibilityLabel("Next notehead for selected hit")
                        .help("Cycle the selected hit’s notehead  ⌃⌘H")
                }
                .frame(width: 94, alignment: .leading)
                Text("Move to staff").frame(width: 90, alignment: .leading)
                Spacer().frame(width: 32)
            }
            .padding(.horizontal, 5)
            .padding(.bottom, 7)
            .foregroundStyle(.secondary)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(draft.hits) { hit in
                            assignment(hit).id(hit.id)
                            Divider()
                        }
                    }
                }
                .onChange(of: selectedID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }
    }

    private func assignment(_ hit: PercussionHit) -> some View {
        let fallbackName = DrumKit.hit(hit.fallback) ?? "Drum \(hit.fallback)"
        return HStack(spacing: 6) {
            Button {
                selectedID = hit.id
                problem = ""
                audition.play(hit, on: draft.sound, in: workspace)
            } label: { Image(systemName: "speaker.wave.2") }
            .accessibilityLabel("Audition \(hit.name)")
            .help(fallback ? "Audition \(fallbackName) using built-in drums" : "Audition \(hit.name)")
            .disabled(audition.isLoading || workspace.isPlaying || workspace.isLoading)
            Button { selectedID = hit.id } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(hit.name).fontWeight(.medium)
                    Text("Key \(hit.pitch)").foregroundStyle(.secondary)
                    if !draft.sound.isDrumKit {
                        Text("Fallback · \(fallbackName)").foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show \(hit.name) in the staff preview")
            .accessibilityAddTraits(selectedID == hit.id ? .isSelected : [])
            .help("\(hit.name) · Key \(hit.pitch) · Built-in \(fallbackName), \(hit.fallback)")
            position(hit).frame(width: 113, alignment: .leading)
            headPicker(hit).frame(width: 94)
            moveMenu(hit).frame(width: 90)
            Button { toggle(hit) } label: { Image(systemName: "minus.circle") }
                .frame(width: 32)
                .disabled(!draft.canRemove)
                .accessibilityLabel("Remove \(hit.name)")
                .help(draft.canRemove ? "Remove \(hit.name)" : "Keep one hit or remove the staff from the palette.")
        }
        .padding(5)
        .background(selectedID == hit.id ? Color.studioAccent.opacity(0.12) : .clear)
    }

    private func headPicker(_ hit: PercussionHit) -> some View {
        let head = Binding(get: { hit.head }, set: { value in
            selectedID = hit.id
            draft.setHead(value, for: hit.id)
        })
        return Picker("Notehead for \(hit.name)", selection: head) {
            ForEach(PercussionHead.allCases, id: \.self) { item in
                Text(item.rawValue.capitalized).tag(item)
            }
        }
        .labelsHidden()
        .help("Choose a notehead for \(hit.name). ⌃⌘H cycles the selected hit.")
    }

    private func nextHead() {
        let heads = PercussionHead.allCases
        guard let hit = draft.hits.first(where: { $0.id == selectedID }) ?? draft.hits.first,
              let i = heads.firstIndex(of: hit.head) else { return }
        selectedID = hit.id
        draft.setHead(heads[(i + 1) % heads.count], for: hit.id)
    }

    @ViewBuilder
    private func position(_ hit: PercussionHit) -> some View {
        if draft.splitting || draft.hits.count == 1 {
            Text("Center line").foregroundStyle(.secondary)
                .help("Shared position · \(PercussionHit.positionName(hit.position))")
        } else {
            Menu(PercussionHit.positionName(hit.position)) {
                ForEach(PercussionHit.positionRange.reversed(), id: \.self) { position in
                    let other = draft.hits.first { $0.position == position && $0.id != hit.id }
                    let label = PercussionHit.positionName(position)
                    Button(other.map { "\(label) · \($0.name)" } ?? label) {
                        selectedID = hit.id
                        if let other { swap = Swap(first: hit, second: other) }
                        else { attempt { try draft.setPosition(position, for: hit.id) } }
                    }
                }
            }
            .accessibilityLabel("Position for \(hit.name)")
            .accessibilityValue(PercussionHit.positionName(hit.position))
        }
    }

    private func moveMenu(_ hit: PercussionHit) -> some View {
        Menu("Move to…") {
            Button("New Staff") { move(hit, to: nil) }
                .disabled(draft.hits.count == 1)
            Divider()
            ForEach(Array(draft.parts.enumerated()), id: \.element.id) { index, row in
                if row.id != draft.source.id {
                    let reason = destinationIssue(row, for: hit)
                    Button("Part \(index + 1) · \(row.name)\(reason.map { " · \($0)" } ?? "")") {
                        move(hit, to: row.id)
                    }
                    .disabled(reason != nil)
                }
            }
        }
        .accessibilityLabel("Move \(hit.name) to staff")
    }

    private func destinationIssue(_ row: PalettePart, for hit: PercussionHit) -> String? {
        guard let existing = row.percussion else { return "No hit layout" }
        guard row.instrumentID == draft.source.instrumentID, row.snapshot == draft.source.snapshot else {
            return "Different source"
        }
        if existing.contains(where: { $0.id == hit.id || $0.pitch == hit.pitch }) { return "Already present" }
        if existing.count >= PercussionHit.positionRange.count { return "Full" }
        return nil
    }

    private var message: String {
        if !problem.isEmpty { return problem }
        if !audition.problem.isEmpty { return audition.problem }
        if let move = draft.moveMessage { return move }
        if !search.isEmpty && selectedID != nil { return "⌃⌘H cycles the selected notehead." }
        if !draft.canShare { return "A shared staff holds up to \(PercussionHit.positionRange.count) hits." }
        if !draft.canApply { return "Choose at least one hit and name this staff." }
        if audition.isLoading { return "Loading \(draft.sound.name)…" }
        if draft.splitting { return "Each staff has its own mix." }
        return draft.forScore ? "Add to this score only." : "Changes stay in this palette."
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if draft.hasMoves {
                Button("Undo Last Move") { attempt { try draft.undoMove() } }
            } else if draft.canUseWholeKit {
                Button("Use Whole Kit…") { wholeKit = true }
                    .buttonStyle(.link)
            }
            Text(message)
                .lineLimit(3).help(message)
                .foregroundStyle(problem.isEmpty && audition.problem.isEmpty ? Color.secondary : Color.studioLoop)
            Spacer(minLength: 4)
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button(draft.action) { commit(whole: false) }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(!draft.canApply)
                .help(draft.forScore ? "Add to this score  ⌘↩" : "Apply to this palette draft  ⌘↩")
        }
        .padding(.horizontal, 16).frame(height: 55)
        .background(Color.studioPanel)
    }

    private func toggle(_ hit: PercussionHit) {
        attempt {
            try draft.toggle(hit)
            selectedID = draft.hits.first(where: { $0.id == hit.id })?.id ?? draft.hits.last?.id
            highlighted = hit.id
        }
    }

    private func move(_ hit: PercussionHit, to destination: String?) {
        attempt {
            try draft.move(hit.id, to: destination)
            selectedID = draft.hits.first?.id ?? hit.id
        }
    }

    private func commit(whole: Bool) {
        attempt {
            try apply(draft, whole)
            dismiss()
        }
    }

    private func attempt(_ operation: () throws -> Void) {
        problem = ""
        do { try operation() }
        catch { problem = error.localizedDescription }
    }
}
