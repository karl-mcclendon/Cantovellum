import ScoreCore
import SwiftUI

struct SketchDirectionDraft: Identifiable {
    let id: String
    let title: String
    let projectID: String
    let original: SketchIntent?
    var scope: SketchIntent.Scope?
    var defaults: SketchIntent.Values
    var locations: [SketchIntent.Location]
    var selected: Int?

    init(_ sketch: Motif, in score: Score) {
        id = sketch.id
        title = sketch.sketchTitle
        projectID = score.id
        original = sketch.intent
        scope = original?.scope
        defaults = original?.defaults ?? .init()
        locations = original?.locations ?? []
    }

    var intent: SketchIntent? {
        guard let scope else { return nil }
        var saved = locations
        for index in saved.indices where saved[index].withhold {
            saved[index].values = .init()
        }
        return SketchIntent(scope: scope, defaults: defaults, locations: saved)
    }

    var location: SketchIntent.Location? {
        guard let selected, locations.indices.contains(selected) else { return nil }
        return locations[selected]
    }

    var values: SketchIntent.Values {
        get { location?.values ?? defaults }
        set {
            if let selected { locations[selected].values = newValue }
            else { defaults = newValue }
        }
    }

    mutating func add(_ location: SketchIntent.Location) {
        if scope == nil { scope = .local }
        selected = locations.count
        locations.append(location)
    }

    mutating func removeLocation() {
        guard let index = selected else { return }
        selected = nil
        locations.remove(at: index)
    }

    func availableBar(near playhead: Int, in score: Score) -> Int? {
        let ranges = locations.compactMap { location -> ClosedRange<Int>? in
            guard let start = location.startBar, let end = location.endBar, start <= end,
                  start > 0, end <= score.bars else { return nil }
            return start...end
        }.sorted { $0.lowerBound < $1.lowerBound }
        func firstFree(from start: Int) -> Int? {
            var bar = start
            for range in ranges where range.contains(bar) { bar = range.upperBound + 1 }
            return bar <= score.bars ? bar : nil
        }
        return firstFree(from: min(score.bars, playhead / score.ticksPerBar + 1)) ?? firstFree(from: 1)
    }

    func problem(in score: Score) -> String? {
        guard projectID == score.id, let sketch = score.motifs.first(where: { $0.id == id }),
              sketch.intent == original else { return "The sketch changed. Reopen its direction to continue." }
        do {
            try intent?.validate(in: score)
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

extension Workspace {
    func editSketchDirection() {
        guard canPresentSheet, panel == .sketchbook, let sketch = selectedSketch else { return }
        endTextEdit()
        pianoEditor?.stepChord = StepChord()
        sketchDirection = SketchDirectionDraft(sketch, in: score)
    }

    @discardableResult
    func applySketchDirection(_ draft: SketchDirectionDraft) -> Bool {
        guard draft.problem(in: score) == nil,
              let index = score.motifs.firstIndex(where: { $0.id == draft.id }) else { return false }
        edit("Change Sketch Direction") { $0.motifs[index].intent = draft.intent }
        return score.motifs[index].intent == draft.intent
    }
}

struct SketchDirectionSummary: View {
    @EnvironmentObject private var w: Workspace
    let intent: SketchIntent

    private var summary: String {
        if intent.scope == .local && intent.locations.isEmpty { return "No locations selected" }
        if let target = w.sketchTarget {
            let tick = target.start(in: w.score)
            let applicable = intent.locations.contains { $0.tickRange(in: w.score)?.contains(tick) == true }
            if applicable, let segment = intent.resolvedSegments(for: .init(spotID: target.id), in: w.score).first {
                let details = segment.withheld ? "Withhold" : segment.conflict != nil ? "Review directions" : segment.values.summary
                return "\(target.displayTitle) · \(details)"
            }
            if intent.scope == .local { return "\(target.displayTitle) · Outside selected locations" }
        }
        if intent.scope == .local, intent.locations.count == 1, let only = intent.locations.first {
            let details = only.withhold ? "Withhold" : only.values.inheriting(intent.defaults).summary
            return "\(only.label(in: w.score)) · \(details)"
        }
        if intent.locations.isEmpty { return intent.defaults.summary }
        return "Defaults · \(intent.defaults.summary)"
    }

    var body: some View {
        Button(action: w.editSketchDirection) {
            HStack(spacing: 8) {
                Text(intent.scopeTitle).fontWeight(.semibold).foregroundStyle(Color.studioAccent)
                Text(summary)
                    .foregroundStyle(intent.scope == .local && intent.locations.isEmpty ? Color.studioLoop : .primary)
                    .layoutPriority(-1)
                if intent.locations.count > 1 {
                    Text("· \(intent.locations.count) locations").foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .font(.callout)
            .padding(.horizontal, 6)
            .frame(height: 21)
        }
        .buttonStyle(.plain)
        .help("Edit sketch direction")
    }
}

struct SketchDirectionEditor: View {
    @EnvironmentObject private var w: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SketchDirectionDraft

    init(draft: SketchDirectionDraft) {
        _draft = State(initialValue: draft)
    }

    var body: some View {
        let problem = draft.problem(in: w.score)
        let segments = draft.location.flatMap { draft.intent?.resolvedSegments(for: $0, in: w.score) } ?? []
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "slider.horizontal.3").foregroundStyle(Color.studioAccent).font(.title2)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Sketch direction · \(draft.title)").font(.headline).lineLimit(1)
                    Text("Tell the agent how to use this idea. Your notes and existing parts stay as written.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .frame(height: 64)
            Divider()
            HStack(spacing: 0) {
                sidebar
                Divider()
                VStack(alignment: .leading, spacing: 13) {
                    Group {
                        if let location = draft.location, let index = draft.selected {
                            locationHeader(location, index: index)
                        } else {
                            defaultsHeader
                        }
                    }
                    .frame(height: 49, alignment: .topLeading)
                    choices(segments)
                        .disabled(draft.scope == nil || draft.location?.withhold == true)
                    preview(problem, segments: segments)
                }
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.studioBase)
            }
            .frame(height: 352)
            Divider()
            HStack(spacing: 12) {
                if draft.selected != nil {
                    Button("Remove location", role: .destructive) { draft.removeLocation() }
                } else if draft.scope != nil {
                    Button("Reset defaults") { draft.defaults = .init() }
                        .disabled(draft.defaults == .init())
                }
                Spacer()
                if w.score.schemaVersion < 4 && draft.intent != nil {
                    Text("Older versions won’t open this score after you save.")
                        .font(.caption).foregroundStyle(.secondary)
                        .help("After saving, older versions of Cantovellum cannot open this score.")
                }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    if w.applySketchDirection(draft) { dismiss() }
                }
                .disabled(problem != nil || draft.original == draft.intent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 18)
            .frame(height: 52)
        }
        .frame(width: 742)
        .background(Color.studioPanel)
        .tint(Color.studioAccent)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            row("Sketch defaults", subtitle: draft.intent?.scopeTitle ?? "No direction", index: nil)
            Text("LOCATIONS").font(.caption.weight(.semibold)).tracking(0.6).foregroundStyle(.secondary)
                .padding(.leading, 10).padding(.top, 6)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(draft.scope == nil ? 0..<0 : draft.locations.indices, id: \.self) { index in
                            let target = draft.locations[index]
                            row(target.label(in: w.score), subtitle: subtitle(target), index: index).id(index)
                        }
                        if draft.scope == nil || draft.locations.isEmpty {
                            Text("No locations selected").font(.callout).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
                        }
                    }
                }
                .onChange(of: draft.selected) { _, index in
                    if let index { proxy.scrollTo(index) }
                }
            }
            Menu {
                let available = draft.availableBar(near: w.returnPosition, in: w.score)
                Button("Score bars…") {
                    if let bar = available { draft.add(.init(startBar: bar, endBar: bar)) }
                }
                .disabled(available == nil)
                if !w.score.spots.isEmpty {
                    Section("Spots") {
                        ForEach(w.orderedSpots) { spot in
                            Button("\(spot.displayTitle) · \(Score.elapsedTime(spot.elapsed(in: w.score)))") {
                                draft.add(.init(spotID: spot.id))
                            }
                            .disabled(draft.locations.contains { $0.spotID == spot.id })
                        }
                    }
                }
            } label: {
                Label("Add location", systemImage: "plus")
            }
            .frame(maxWidth: .infinity)
            .disabled(draft.scope == nil && draft.original != nil)
        }
        .padding(10)
        .frame(width: 202)
    }

    private func subtitle(_ target: SketchIntent.Location) -> String {
        if target.withhold { return "Withhold" }
        if let id = target.spotID, let spot = w.score.spots.first(where: { $0.id == id }) {
            let time = Score.elapsedTime(spot.elapsed(in: w.score))
            guard let prominence = target.values.prominence else { return time }
            return "\(time) · \(prominence.rawValue.capitalized)"
        }
        return target.values == .init() ? "Use defaults" : target.values.summary
    }

    private func row(_ title: String, subtitle: String, index: Int?) -> some View {
        let active = draft.selected == index
        return Button {
            draft.selected = index
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .background(active ? Color.studioAccent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isSelected] : [])
    }

    private var defaultsHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Scope", selection: $draft.scope) {
                Text("Unset").tag(SketchIntent.Scope?.none)
                Text("Whole score").tag(SketchIntent.Scope.global)
                Text("Local only").tag(SketchIntent.Scope.local)
            }
            .pickerStyle(.segmented)
            .buttonSizing(.flexible)
            .labelsHidden()
            Group {
                switch draft.scope {
                case .global: Text("The idea can appear anywhere. Local settings take precedence.")
                case .local: Text("Use this idea only at the spots or score bars you choose.")
                case nil: Text("The agent has no specific direction for this sketch.")
                }
            }
            .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func locationHeader(_ target: SketchIntent.Location, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let id = target.spotID {
                    Picker("Spot", selection: Binding(get: { id }, set: { draft.locations[index].spotID = $0 })) {
                        ForEach(w.orderedSpots) { spot in
                            Text("\(spot.displayTitle) · \(Score.elapsedTime(spot.elapsed(in: w.score)))")
                                .tag(spot.id)
                                .disabled(spot.id != id && draft.locations.contains { $0.spotID == spot.id })
                        }
                    }
                    .lineLimit(1)
                } else {
                    Text("Score bars")
                    barField("First bar", index, \.startBar)
                    Text("through").foregroundStyle(.secondary)
                    barField("Last bar", index, \.endBar)
                }
                Spacer(minLength: 8)
                Toggle("Withhold", isOn: Binding(get: { target.withhold }, set: { flag in
                    draft.locations[index].withhold = flag
                }))
                .fixedSize()
                .help("Keep this sketch out of the music here")
            }
            Text(target.withhold ? "Withhold overrides all other directions here."
                 : "Change just the settings that should differ here.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func barField(_ label: String, _ index: Int, _ field: WritableKeyPath<SketchIntent.Location, Int?>) -> some View {
        let number = Binding<Int>(get: {
            draft.locations.indices.contains(index) ? draft.locations[index][keyPath: field] ?? 1 : 1
        }, set: { value in
            guard draft.locations.indices.contains(index) else { return }
            draft.locations[index][keyPath: field] = value
        })
        return HStack(spacing: 3) {
            TextField(label, value: number, format: .number.grouping(.never))
                .monospacedDigit().frame(width: 58)
                .accessibilityLabel(label)
            Stepper(label, value: number, in: 1...w.score.bars).labelsHidden()
        }
    }

    private func choices(_ segments: [SketchIntent.Segment]) -> some View {
        let spot = draft.location?.spotID.flatMap { id in w.score.spots.first { $0.id == id } }
        let bars = spot.flatMap { draft.intent?.barDirection(at: $0.start(in: w.score), in: w.score) }
        let point = spot != nil && spot?.end(in: w.score) == nil
        return VStack(alignment: .leading, spacing: 10) {
            choice("Prominence", hint: "How central is the idea?", field: \.prominence, segments: segments, bars: bars)
            choice("Fidelity", hint: "How closely should the music follow it?", field: \.fidelity, segments: segments, bars: bars)
            choice("Recurrence", hint: point ? "This spot marks an entrance." : "How often should it appear?",
                   field: \.recurrence, segments: segments, bars: bars, excluding: point ? .continuous : nil)
        }
    }

    private func choice<T: RawRepresentable & CaseIterable & Hashable>(
        _ title: String, hint: String, field: WritableKeyPath<SketchIntent.Values, T?>,
        segments: [SketchIntent.Segment], bars: SketchIntent.Location?, excluding: T? = nil
    ) -> some View where T.RawValue == String {
        let local = draft.selected != nil
        let sources = Set(segments.map { $0.inherited[keyPath: field] })
        let inherited = sources.first ?? nil
        let fallback = sources.count > 1 ? "Varies" :
            inherited == excluding ? "Agent decides" : inherited?.rawValue.capitalized ?? "Agent decides"
        let source: String
        if draft.location?.withhold == true { source = "Withheld" }
        else if draft.values[keyPath: field] != nil { source = "Set here" }
        else if !local { source = "No preference" }
        else if sources.count > 1 { source = "Varies across this spot" }
        else if let bars, let value = bars.values[keyPath: field], value == inherited {
            source = "From \(bars.label(in: w.score).lowercased())"
        } else if let inherited, inherited != draft.defaults[keyPath: field] {
            source = "From another spot"
        } else { source = "From sketch defaults" }
        let selection = Binding<T?>(get: { draft.values[keyPath: field] },
                                    set: { draft.values[keyPath: field] = $0 })
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                Text(hint).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .leading, spacing: 2) {
                Picker(title, selection: selection) {
                    if local {
                        Section("Inherit") { Text(fallback).tag(T?.none) }
                    } else {
                        Text(fallback).tag(T?.none)
                    }
                    Divider()
                    ForEach(Array(T.allCases), id: \.self) { value in
                        Text(value.rawValue.capitalized).tag(value).disabled(value == excluding)
                    }
                }
                .pickerStyle(.menu)
                .buttonSizing(.flexible)
                .labelsHidden()
                .accessibilityHint(source)
                .help(local ? "Choose Inherit to follow changes to the underlying setting." : hint)
                Text(source).font(.caption).foregroundStyle(.secondary).padding(.leading, 6)
            }
            .frame(width: 210, alignment: .leading)
        }
    }

    private func guidanceText(_ segments: [SketchIntent.Segment]) -> String {
        guard let intent = draft.intent else {
            return draft.original == nil
                ? "Choose Whole score for a theme that can appear anywhere, or Local only to reserve it for a scene."
                : "Apply to clear all directions for this sketch, including local settings."
        }
        if let location = draft.location {
            if location.withhold {
                let label = location.label(in: w.score)
                return location.spotID == nil
                    ? "Leave \(draft.title) out of \(label.lowercased())."
                    : "Leave \(draft.title) out at “\(label)”."
            }
            return segments.map { segment in
                let instruction = segment.instruction.isEmpty ? "Let the agent decide how to use this idea." : segment.instruction
                return "\(segment.label) · \(instruction)"
            }.joined(separator: "\n")
        }
        if intent.scope == .local && intent.locations.isEmpty {
            return "No locations selected. Ask where to use this sketch before placing it."
        }
        let text = intent.defaults.instruction
        return text.isEmpty ? "Leave prominence, fidelity and recurrence to the agent." : text
    }

    private func preview(_ problem: String?, segments: [SketchIntent.Segment]) -> some View {
        let conflict = segments.contains { $0.conflict != nil }
        return VStack(alignment: .leading, spacing: 5) {
            Text(problem != nil ? "Check location" : conflict ? "Review overlapping spots" : "Agent direction")
                .font(.caption.weight(.semibold))
                .foregroundStyle(problem == nil && !conflict ? Color.studioAccent : Color.studioLoop)
            ScrollView {
                Text(problem ?? guidanceText(segments))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .background(Color.studioPanel, in: RoundedRectangle(cornerRadius: 7))
    }
}
