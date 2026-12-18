import SwiftUI

struct BriefView: View {
    @EnvironmentObject private var w: Workspace

    var body: some View {
        HStack(spacing: 0) {
            SketchSidebar(inBrief: true)
            Divider()
            VStack(spacing: 16) {
                HStack {
                    Text("Scoring brief").font(.system(size: 25, weight: .semibold))
                    Spacer()
                    Button(w.referenceTitle, systemImage: "doc.on.doc", action: w.copyReference)
                }
                .padding(.horizontal, 6)
                Divider()
                ProseEditor("Scoring brief", text: Binding(get: { w.score.brief }, set: { text in
                    w.editText("Edit Brief", key: "brief") { $0.brief = text }
                }), placeholder: "What should the music do?", fontSize: 16)
                .id(w.score.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: 680)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
    }
}
