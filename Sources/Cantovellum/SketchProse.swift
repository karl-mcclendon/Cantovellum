import AppKit
import SwiftUI

extension NSWindow {
    func didFocusScoreProse() {
        (activeProse?.delegate as? ProseTextView.Coordinator)?.parent.onFocus?()
    }

    var activeProse: NSTextView? {
        guard let text = firstResponder as? NSTextView, text.delegate is ProseTextView.Coordinator else { return nil }
        return text
    }

    func commitScoreText(preservingProse: Bool) {
        if preservingProse, let text = activeProse {
            if text.hasMarkedText() { text.unmarkText() }
            text.breakUndoCoalescing()
        } else {
            makeFirstResponder(nil)
        }
    }
}

struct ProseEditor: View {
    private let label: String
    @Binding private var text: String
    private let placeholder: String
    private let fontSize: CGFloat
    private let compact: Bool
    private let identifier: String?
    private let focusRequest: UUID?
    private let onFocus: (() -> Void)?
    @State private var hovering = false
    @State private var editing = false

    init(_ label: String, text: Binding<String>, placeholder: String = "", fontSize: CGFloat = 14,
         compact: Bool = false, identifier: String? = nil, focusRequest: UUID? = nil, onFocus: (() -> Void)? = nil) {
        self.label = label
        _text = text
        self.placeholder = placeholder
        self.fontSize = fontSize
        self.compact = compact
        self.identifier = identifier
        self.focusRequest = focusRequest
        self.onFocus = onFocus
    }

    var body: some View {
        ProseTextView(label: label, text: $text, fontSize: fontSize, compact: compact, identifier: identifier,
                      focusRequest: focusRequest, onFocus: onFocus, editing: $editing)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(.system(size: fontSize))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, compact ? 1 : 6)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
            }
            .background(editing ? Color.studioPanel : .clear, in: RoundedRectangle(cornerRadius: 5))
            .overlay {
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(editing ? Color.studioAccent : hovering ? .studioLine : .clear)
                    .allowsHitTesting(false)
            }
            .onHover { hovering = $0 }
    }
}

private struct ProseTextView: NSViewRepresentable {
    let label: String
    @Binding var text: String
    let fontSize: CGFloat
    let compact: Bool
    let identifier: String?
    let focusRequest: UUID?
    let onFocus: (() -> Void)?
    @Binding var editing: Bool

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ProseTextView
        let history = UndoManager()
        var lastRequest: UUID?

        init(_ parent: ProseTextView) { self.parent = parent }

        func undoManager(for view: NSTextView) -> UndoManager? { history }

        func textDidBeginEditing(_ notification: Notification) { parent.editing = true }

        func textDidEndEditing(_ notification: Notification) { parent.editing = false }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.cancelOperation(_:)), !textView.hasMarkedText() else { return false }
            return textView.window?.makeFirstResponder(nil) == true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isRichText = false
        view.importsGraphics = false
        view.drawsBackground = false
        view.allowsUndo = true
        view.textContainerInset = NSSize(width: 1, height: compact ? 1 : 6)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = compact ? 1 : fontSize * 0.28
        view.defaultParagraphStyle = paragraph
        view.font = .systemFont(ofSize: fontSize)
        view.textColor = .textColor
        view.insertionPointColor = NSColor(Color.studioAccent)
        view.setAccessibilityLabel(label)
        if let identifier { view.setAccessibilityIdentifier(identifier) }
        view.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else { return }
        if let focusRequest, focusRequest != coordinator.lastRequest {
            coordinator.lastRequest = focusRequest
            DispatchQueue.main.async { [weak view, weak coordinator] in
                guard coordinator?.parent.focusRequest == focusRequest, let view, let window = view.window,
                      !view.isHiddenOrHasHiddenAncestor else { return }
                window.makeFirstResponder(view)
            }
        }
        guard !view.hasMarkedText(), view.string != text else { return }
        let location = min(view.selectedRange().location, text.utf16.count)
        view.string = text
        view.setSelectedRange(NSRange(location: location, length: 0))
        coordinator.history.removeAllActions()
    }
}
