import AppKit
import ScoreCore
import SwiftUI

struct PercussionStaffPreview: View {
    let hits: [PercussionHit]
    let selectedID: String?
    let separate: Bool
    var showSharedPosition = false
    let onSelect: (String) -> Void

    @State private var hover: String?

    var displayed: [PercussionHit] {
        if separate, let hit = hits.first(where: { $0.id == selectedID }) ?? hits.first { return [hit] }
        return hits
    }

    var singleLine: Bool { !showSharedPosition && (separate || hits.count == 1) }

    private func caption(_ hit: PercussionHit) -> String {
        let position = singleLine ? "Center line" : PercussionHit.positionName(hit.position)
        return "\(hit.name) · \(position) · \(hit.head.rawValue.capitalized)"
    }

    var body: some View {
        let notes = displayed
        let current = notes.first { $0.id == hover } ?? notes.first { $0.id == selectedID } ?? notes.first
        return VStack(spacing: 0) {
            if let current {
                HStack(spacing: 0) {
                    Canvas { context, size in
                        context.withCGContext { cg in
                            let pen = StaffInk(context: cg, space: min(9, size.height / 10))
                            let y = size.height / 2
                            let extent = singleLine ? pen.space : pen.space * 2
                            for line in singleLine ? 0...0 : -2...2 {
                                let at = y + CGFloat(line) * pen.space
                                pen.line(0, at, size.width, at, .scoreInk, 0.8)
                            }
                            pen.line(0.5, y - extent, 0.5, y + extent)
                            pen.line(size.width - 1, y - extent, size.width - 1, y + extent, .scoreInk, 2)
                            pen.percussionClef(x: 15, y: y)
                        }
                    }
                    .accessibilityHidden(true)
                    .overlay {
                        HStack(spacing: 0) {
                            ForEach(notes) { hit in
                                symbol(hit, highlighted: hit.id == current.id)
                            }
                        }
                        .padding(.leading, 30)
                        .padding(.trailing, 8)
                    }
                }
                Text(caption(current))
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(Color(nsColor: .scoreInk))
                    .help(caption(current))
                    .padding(.bottom, 6)
            } else {
                Text("Select hits to preview notation.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color(nsColor: .scoreInk))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 10)
        .background(Color(nsColor: .scorePaper), in: RoundedRectangle(cornerRadius: 6))
    }

    private func symbol(_ hit: PercussionHit, highlighted: Bool) -> some View {
        let step = singleLine ? 0 : hit.position
        return Button { onSelect(hit.id) } label: {
            Canvas { context, size in
                context.withCGContext { cg in
                    let space = min(9, size.height / 10)
                    let pen = StaffInk(context: cg, space: space)
                    let x = size.width / 2
                    let y = size.height / 2 - CGFloat(step) * space / 2
                    let ink: NSColor = highlighted ? .selectedInk : .scoreInk
                    for distance in stride(from: 6, through: abs(step), by: 2) {
                        let at = size.height / 2 - CGFloat(distance * step.signum()) * space / 2
                        pen.line(x - space, at, x + space, at)
                    }
                    let direction: CGFloat = step > 0 ? -1 : 1
                    let stem = x + direction * 0.55 * space
                    pen.line(stem, y, stem, y - direction * 3.25 * space, ink, 1.2)
                    pen.head(.closest(Score.ppq), x: x, y: y, ink: ink, selected: highlighted, shape: hit.head)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(caption(hit))
        .accessibilityAddTraits(selectedID == hit.id ? .isSelected : [])
        .help(caption(hit))
        .onHover { inside in
            if inside { hover = hit.id }
            else if hover == hit.id { hover = nil }
        }
    }
}
