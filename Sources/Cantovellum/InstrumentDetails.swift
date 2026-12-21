import ScoreCore
import SwiftUI

struct InstrumentDetails: View {
    @Binding var draft: SoundPreset
    let onPlugin: (Plugin) -> Void
    let onPatch: () -> Void
    @State private var editingPercussion = false

    private func optional(_ key: WritableKeyPath<SoundPreset, String?>) -> Binding<String> {
        Binding(get: { draft[keyPath: key] ?? "" }, set: { draft[keyPath: key] = $0.isEmpty ? nil : $0 })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    field("Instrument name", text: $draft.name, prompt: "Name your instrument")
                    field("Family", text: optional(\.family), prompt: "Optional")
                }
                HStack(spacing: 14) {
                    field("Suggested part name", text: optional(\.partName), prompt: draft.suggestedPartName,
                          fallback: draft.suggestedPartName)
                    field("Collection", text: optional(\.collection), prompt: "Optional")
                }
                Divider()
                if let plugin = draft.instrument {
                    patch(plugin)
                }
                if draft.canDefinePercussion || !draft.percussionHits.isEmpty {
                    percussion
                }
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Suggested clef").fontWeight(.medium)
                        if draft.unavailable {
                            Text(draft.suggestedClef.rawValue.capitalized).foregroundStyle(.secondary)
                        } else {
                            Picker("Suggested clef", selection: $draft.preferredClef) {
                                Text("Automatic · \(draft.writtenInstrument.clef.rawValue.capitalized)").tag(Clef?.none)
                                ForEach(Clef.allCases, id: \.self) { clef in
                                    Text(clef.rawValue.capitalized).tag(Clef?.some(clef))
                                }
                            }
                            .labelsHidden()
                            .help("Sets the clef for new parts. Existing parts keep their clefs.")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    fallback
                }
            }
            .controlSize(.small)
            .font(.system(size: 12))
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .sheet(isPresented: $editingPercussion) {
            PercussionMapEditor(sound: draft) { draft.percussionMap = $0 }
        }
    }

    private func field(_ label: String, text: Binding<String>, prompt: String, fallback: String = "—") -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).fontWeight(.medium)
            if draft.unavailable {
                Text(text.wrappedValue.isEmpty ? fallback : text.wrappedValue)
                    .textSelection(.enabled)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                TextField(label, text: text, prompt: Text(prompt))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(label)
                    .help(text.wrappedValue.isEmpty ? label : text.wrappedValue)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func patch(_ plugin: Plugin) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Plug-in").foregroundStyle(.secondary)
                Text(plugin.name).lineLimit(1).truncationMode(.middle).help(plugin.name)
                Button {
                    onPlugin(plugin)
                } label: {
                    HStack(spacing: 5) {
                        Text("Show in Plug-ins")
                        Image(systemName: "chevron.right").font(.caption)
                    }
                    .foregroundStyle(Color.studioAccent)
                }
                .buttonStyle(.link)
                .fixedSize()
                Spacer(minLength: 4)
                if !draft.unavailable {
                    Button(plugin.state == nil ? "Load Patch…" : "Edit Patch…", action: onPatch)
                        .fixedSize()
                }
            }
            field("Patch label", text: $draft.patch, prompt: "Optional")
            if !draft.unavailable {
                Text(plugin.state == nil ? "Load and capture a patch before using this instrument." :
                        "Patch captured. Editing the label keeps the loaded patch.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var percussion: some View {
        let hits = draft.percussionHits
        return HStack(spacing: 10) {
            if draft.canDefinePercussion && !draft.unavailable {
                Button(hits.isEmpty ? "Set Up Percussion…" : "Edit Percussion Hits…") {
                    editingPercussion = true
                }
                .help("Define named hits for single and shared percussion staves in palettes.")
            }
            if !hits.isEmpty {
                Text(hits.count == 1 ? "1 percussion hit" : "\(hits.count) percussion hits")
                    .foregroundStyle(.secondary)
                    .help(hits.map(\.name).joined(separator: ", "))
            }
        }
    }

    private var fallback: some View {
        let title = draft.instrument == nil ? "Built-in instrument" :
            (draft.percussionMap == nil ? "Built-in fallback" : "Whole instrument fallback")
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).fontWeight(.medium)
            if draft.unavailable || draft.isDrumKit || draft.isBBCDrumKit || draft.id.hasPrefix("builtin-") {
                Text(draft.fallbackName).foregroundStyle(.secondary)
                    .lineLimit(1).help(draft.fallbackName)
            } else {
                Picker(title, selection: Binding(get: { draft.program }, set: { program in
                    draft.program = program
                    draft.usesProgramAsFallback = true
                })) {
                    ForEach(Catalog.families, id: \.first?.family) { family in
                        Section(family[0].family) {
                            ForEach(family) { item in
                                Text(item.name).tag(item.program)
                            }
                        }
                    }
                }
                .labelsHidden()
                .help(draft.instrument == nil ? "Choose the built-in playback instrument." :
                       "Used for playback when the plug-in is unavailable.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
