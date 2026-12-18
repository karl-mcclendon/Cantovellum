import AppKit
import Orchestra
import ScoreCore
import UniformTypeIdentifiers

private extension BounceFormat {
    var title: String {
        switch self {
        case .wav: return "WAV — 24-bit PCM"
        case .aac: return "M4A — AAC (lossy), 256 kbps"
        case .alac: return "M4A — Apple Lossless, 24-bit"
        case .mp3: return isAvailable ? "MP3 — 320 kbps" : "MP3 (requires LAME or FFmpeg)"
        }
    }
}

@MainActor
final class BounceOptions: NSObject {
    let view = NSStackView()
    let formats = NSPopUpButton()
    let buses = NSPopUpButton()
    let cycle = NSButton(checkboxWithTitle: "Cycle only", target: nil, action: nil)
    private weak var panel: NSSavePanel?
    private let outputs: [MixOutput]

    var format: BounceFormat { BounceFormat.allCases[formats.indexOfSelectedItem] }
    var selection: (format: BounceFormat, output: MixOutput, loop: Bool) {
        (format, outputs[buses.indexOfSelectedItem], cycle.state == .on)
    }

    init(_ score: Score, format: BounceFormat, aux: AuxChannel?, loop: Bool) {
        outputs = [.mix, .dry, .wet] + score.auxes.map { .aux($0.id) }
        super.init()
        formats.menu?.autoenablesItems = false
        for choice in BounceFormat.allCases {
            formats.addItem(withTitle: choice.title)
            formats.lastItem?.isEnabled = choice.isAvailable
        }
        if format.isAvailable, let index = BounceFormat.allCases.firstIndex(of: format) {
            formats.selectItem(at: index)
        }
        formats.setAccessibilityLabel("Bounce format")
        formats.target = self
        formats.action = #selector(changeFormat)
        buses.addItems(withTitles: ["Full Mix", "Dry (Parts Only)", "Wet (Returns Only)"])
        for (index, channel) in score.auxes.enumerated() {
            buses.addItem(withTitle: "Aux \(index + 1) — \(channel.name)")
        }
        if let aux, let index = outputs.firstIndex(of: .aux(aux.id)) { buses.selectItem(at: index) }
        buses.setAccessibilityLabel("Bounce output")
        buses.cell?.lineBreakMode = .byTruncatingTail
        cycle.state = loop ? .on : .off
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Format"), formats],
            [NSTextField(labelWithString: "Output"), buses],
            [NSGridCell.emptyContentView, cycle]
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).width = 268
        grid.column(at: 1).xPlacement = .fill
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        view.addArrangedSubview(grid)
        view.edgeInsets = .init(top: 8, left: 12, bottom: 8, right: 12)
        view.setFrameSize(view.fittingSize)
    }

    func configure(_ panel: NSSavePanel) {
        self.panel = panel
        panel.accessoryView = view
        panel.isExtensionHidden = false
        panel.prompt = "Bounce"
        changeFormat()
    }

    @objc private func changeFormat() {
        guard let panel, let type = UTType(filenameExtension: format.fileExtension) else { return }
        let name = panel.nameFieldStringValue
        let suffix = (name as NSString).pathExtension.lowercased()
        let hasSuffix = BounceFormat.allCases.contains { $0.fileExtension == suffix }
        let base = hasSuffix ? (name as NSString).deletingPathExtension : name
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = base.isEmpty ? "" : base + "." + format.fileExtension
    }
}
