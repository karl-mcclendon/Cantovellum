import AppKit
import AVFoundation
import CoreAudioKit
import Orchestra
import ScoreCore
import SwiftUI

struct SoundPatchEditor: View {
    @Environment(\.dismiss) private var dismiss
    let plugin: Plugin
    let capture: (Data) -> Void
    @State private var unit: AVAudioUnit?
    @State private var initialState: Data?
    @State private var controller: NSViewController?
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label(plugin.shortName, systemImage: "waveform")
                    .font(.headline)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Capture Patch") {
                    guard let unit else { return }
                    do {
                        let state = try AUHost.snapshot(unit)
                        capture(state == initialState ? plugin.state ?? state : state)
                        dismiss()
                    } catch { issue = error.localizedDescription }
                }
                .buttonStyle(.borderedProminent)
                .disabled(controller == nil)
            }
            .padding(14)
            Divider()
            if let controller {
                let size = viewSize(controller)
                let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 820)
                ScrollView([.horizontal, .vertical]) {
                    PatchController(controller: controller)
                        .frame(width: size.width, height: size.height)
                }
                .frame(width: min(max(size.width, 560), screen.width - 70),
                       height: min(size.height, screen.height - 230))
            } else if issue == nil {
                ProgressView("Opening \(plugin.shortName)…")
                    .frame(width: 560, height: 160)
            }
            Divider()
            Text(issue ?? "Load the desired patch, wait for samples to finish loading, then capture its settings.")
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(issue == nil ? Color.secondary : Color.studioLoop)
                .padding(14)
        }
        .frame(minWidth: 560)
        .background(Color.studioPanel)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        .task { await load() }
    }

    private func viewSize(_ controller: NSViewController) -> CGSize {
        let preferred = controller.preferredContentSize
        let size = preferred.width > 0 && preferred.height > 0 ? preferred : controller.view.frame.size
        return CGSize(width: max(size.width, 320), height: max(size.height, 180))
    }

    private func load() async {
        do {
            let instance = try await AUHost.makeUnit(plugin)
            try Task.checkCancellation()
            unit = instance
            initialState = try? AUHost.snapshot(instance)
            let custom: NSViewController? = await withCheckedContinuation { continuation in
                instance.withAUAudioUnit {
                    $0.requestViewController { result in continuation.resume(returning: result) }
                }
            }
            try Task.checkCancellation()
            if let custom {
                controller = custom
            } else {
                let generic = AUGenericViewController()
                instance.withAUAudioUnit { generic.auAudioUnit = $0 }
                generic.preferredContentSize = CGSize(width: 540, height: 420)
                controller = generic
            }
        } catch {
            issue = error.localizedDescription
        }
    }
}

private struct PatchController: NSViewControllerRepresentable {
    let controller: NSViewController
    func makeNSViewController(context: Context) -> NSViewController { controller }
    func updateNSViewController(_ nsViewController: NSViewController, context: Context) {}
}
