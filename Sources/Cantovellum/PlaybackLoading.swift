import Orchestra
import SwiftUI

extension View {
    func playbackLoading(_ progress: InstrumentLoadingProgress?, cancel: @escaping () -> Void) -> some View {
        modifier(PlaybackWait(progress: progress, cancel: cancel))
    }
}

private struct PlaybackWait: ViewModifier {
    let progress: InstrumentLoadingProgress?
    let cancel: () -> Void
    @State private var visible = false

    func body(content: Content) -> some View {
        let presented = visible ? progress : nil
        content
            .disabled(presented != nil)
            .allowsHitTesting(progress == nil)
            .accessibilityHidden(presented != nil)
            .overlay {
                if let presented {
                    ZStack {
                        Color.black.opacity(0.52)
                            .contentShape(Rectangle())
                            .onTapGesture {}
                            .accessibilityHidden(true)
                        PlaybackLoading(progress: presented, cancel: cancel)
                    }
                }
            }
            .onExitCommand(perform: progress == nil ? nil : cancel)
            .task(id: progress != nil) {
                guard progress != nil else { visible = false; return }
                try? await Task.sleep(for: .milliseconds(120))
                if !Task.isCancelled { visible = true }
            }
    }
}

private struct PlaybackLoading: View {
    let progress: InstrumentLoadingProgress
    let cancel: () -> Void
    @AccessibilityFocusState private var focused: Bool

    private var count: String { "\(progress.completed) of \(progress.total) ready" }
    private var detail: String { progress.name.isEmpty ? "Preparing playback…" : progress.name }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Loading instruments").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    if progress.total > 0 {
                        Text(count).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                if progress.total > 0 {
                    GeometryReader { bounds in
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule().fill(Color.studioAccent)
                            .frame(width: bounds.size.width * CGFloat(progress.completed) / CGFloat(progress.total))
                    }
                    .frame(height: 8)
                }
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(detail)
                        .lineLimit(1).truncationMode(.middle)
                        .help(detail)
                }
            }
            .padding(20)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading instruments")
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityValue(progress.total > 0 ? "\(count). \(detail)" : detail)
            .accessibilityFocused($focused)
            Divider()
            HStack {
                Text("Playback starts automatically.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .help("Cancel playback and return to editing  Esc")
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 380)
        .background(Color.studioPanel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.18)))
        .shadow(color: .black.opacity(0.42), radius: 24, y: 10)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, cancel)
        .onAppear { focused = true }
    }
}
