import SwiftUI

extension Color {
    private static func graphite(_ rgb: UInt32) -> Color {
        Color(.sRGB, red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
              blue: Double(rgb & 255) / 255, opacity: 1)
    }

    static let studioBase = graphite(0x1D2025)
    static let studioPanel = graphite(0x262A30)
    static let studioRaised = graphite(0x343A43)
    static let studioAccent = graphite(0x77C9F6)
    static let studioLine = Color.white.opacity(0.11)
    static let studioLoop = graphite(0xF5BE55)
    static let studioCursor = graphite(0xFF756B)
    static let mixerSend = graphite(0x61DAC8)
    static let mixerPan = graphite(0x80C7FF)
    static let mixerRail = graphite(0x101319)
    static let mixerStrip = graphite(0x252931)
    static let mixerSelected = graphite(0x303B49)
    static let mixerReturn = graphite(0x203032)
    static let mixerLabel = graphite(0xACB4BF)
    static let mixerScale = graphite(0x8F9BA9)
    private static let palette: [Color] = [0x66B9FF, 0x60D5B0, 0xFFC16A, 0xCA9AF6, 0xFC889C,
                                           0x66DCEA, 0xB9D775, 0xF09469, 0x9BA5FF, 0xEB83D0].map(graphite)

    static func trackColor(_ index: Int) -> Color {
        palette[max(0, index) % palette.count]
    }
}
