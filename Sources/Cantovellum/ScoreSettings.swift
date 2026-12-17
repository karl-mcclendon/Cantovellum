import SwiftUI
import ScoreCore

extension Score {
    func resized(title: String, bars: Int) throws -> Score {
        var result = self
        result.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.title.isEmpty else { throw ScoreError.invalid("Enter a title.") }
        guard (1...10_000).contains(bars) else { throw ScoreError.invalid("Use a length from 1 to 10,000 bars.") }
        result.bars = bars
        let end = result.lengthTicks
        if result.loopStart >= end { result.loopStart = 0 }
        if result.loopEnd == lengthTicks || result.loopEnd > end { result.loopEnd = end }
        if result.markers.contains(where: { $0.tick > end }) || result.tracks.contains(where: { part in
            part.notes.contains { $0.start + $0.duration > end } || part.controls.contains { $0.tick >= end }
        }) {
            throw ScoreError.invalid("Move or remove notes, markers or controller events beyond the new end first.")
        }
        try result.validate()
        return result
    }
}

struct ScoreSettings: View {
    @EnvironmentObject private var w: Workspace
    @Environment(\.dismiss) private var dismiss
    @State var title: String
    @State var bars: String
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Score Settings", systemImage: "music.note.list").font(.headline)
            Grid(alignment: .leading, verticalSpacing: 12) {
                GridRow {
                    Text("Title")
                    TextField("Title", text: $title)
                }
                GridRow {
                    Text("Length")
                    HStack {
                        TextField("Bars", text: $bars).frame(width: 82)
                        Text("bars")
                    }
                }
            }
            if let problem {
                Text(problem).fixedSize(horizontal: false, vertical: true).foregroundStyle(Color.studioLoop)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply", action: apply).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 400)
        .background(Color.studioPanel)
        .preferredColorScheme(.dark)
    }

    private func apply() {
        do {
            let updated = try w.score.resized(title: title, bars: Int(bars) ?? 0)
            w.edit("Score Settings") { $0 = updated }
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}
