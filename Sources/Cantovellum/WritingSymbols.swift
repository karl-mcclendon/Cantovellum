import ScoreCore
import SwiftUI

struct StepKeyboardView: View {
    @EnvironmentObject private var w: Workspace

    var body: some View {
        GeometryReader { proxy in
            let keyboard = AuditionKeybed(size: proxy.size, pitches: 0...12)
            ForEach(keyboard.keys, id: \.pitch) { key in
                let offset = key.pitch
                let shortcut = Workspace.stepKeys[offset].uppercased()
                let pitch = w.score.keySignature.name(w.stepPitch(offset))
                let held = w.stepChord.isHeld(offset)
                Button(shortcut) { w.tapStepKey(offset) }
                    .buttonStyle(StepPianoKey(black: key.black, held: held))
                    .frame(width: key.frame.width, height: key.frame.height)
                    .offset(x: key.frame.minX)
                    .accessibilityLabel("\(pitch), key \(shortcut)")
                    .accessibilitySortPriority(-Double(offset))
                    .accessibilityAddTraits(held ? .isSelected : [])
                    .help("Enter \(pitch)  \(shortcut)")
            }
        }
        .background(Color.mixerRail)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

private struct StepPianoKey: ButtonStyle {
    let black: Bool
    let held: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = held || configuration.isPressed
        let face = pressed ? Color.studioAccent : black ? .mixerRail : Color(white: 0.97)
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: 2.5, bottomTrailingRadius: 2.5)
        return configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(black && !pressed ? Color.white : .studioBase)
            .padding(.bottom, black ? 0 : 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: black ? .center : .bottom)
            .background(face, in: shape)
            .overlay(shape.strokeBorder(Color.black.opacity(0.18), lineWidth: 0.75))
            .padding(.horizontal, black ? 0 : 0.5)
            .contentShape(Rectangle())
    }
}

struct QuickMarkIcon: View {
    let mark: Articulation

    var body: some View {
        Group {
            switch mark {
            case .pizzicato, .legatoText, .trill, .sforzando:
                Text(mark == .trill ? "tr" : mark == .pizzicato ? "pizz." : mark == .sforzando ? "sfz" : "leg.")
                    .font(.custom("TimesNewRomanPS-BoldItalicMT", fixedSize: mark == .trill ? 16 : 10))
                    .lineLimit(1).minimumScaleFactor(0.8).frame(width: 18)
            default:
                Canvas { context, _ in
                    context.fill(symbol, with: .foreground)
                }
            }
        }
        .frame(width: 19, height: 20)
        .accessibilityHidden(true)
    }

    private var symbol: Path {
        Path { path in
            switch mark {
            case .staccato:
                path.addEllipse(in: CGRect(x: 7.25, y: 7.75, width: 4.5, height: 4.5))
            case .tenuto:
                path.addRect(CGRect(x: 3, y: 9, width: 13, height: 2))
            case .accent:
                path.addLines([CGPoint(x: 3, y: 5.5), CGPoint(x: 16, y: 9.5), CGPoint(x: 16, y: 11),
                               CGPoint(x: 3, y: 14.5), CGPoint(x: 3, y: 13), CGPoint(x: 13.5, y: 10.25),
                               CGPoint(x: 3, y: 7.75)])
                path.closeSubpath()
            case .marcato:
                path.addLines([CGPoint(x: 4, y: 15), CGPoint(x: 8.5, y: 5), CGPoint(x: 10, y: 5),
                               CGPoint(x: 15, y: 15), CGPoint(x: 12, y: 15), CGPoint(x: 9, y: 7.5),
                               CGPoint(x: 5.5, y: 15)])
                path.closeSubpath()
            case .tremolo, .roll:
                for y: CGFloat in [7, 11, 15] {
                    path.addLines([CGPoint(x: 4, y: y), CGPoint(x: 15, y: y - 4),
                                   CGPoint(x: 15, y: y - 2), CGPoint(x: 4, y: y + 2)])
                    path.closeSubpath()
                }
            default:
                break
            }
        }
    }
}
