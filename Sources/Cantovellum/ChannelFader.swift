import Orchestra
import SwiftUI

struct ChannelFader: View {
    @EnvironmentObject private var workspace: Workspace
    let target: MixLevel
    let name: String
    let meterID: String
    let level: Double
    let limit: Double
    let compact: Bool
    let silenced: Bool
    @State private var drag: Double?

    private var current: Double { drag ?? level }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let travel = max(1, geo.size.height - 26)
                let x = geo.size.width / 2
                ZStack(alignment: .topLeading) {
                    scale(travel, x: x)
                    handle(travel)
                        .frame(width: 44, height: geo.size.height)
                        .position(x: x, y: geo.size.height / 2)
                    StripMeter(meters: workspace.conductor.channelMeters, id: meterID, name: name)
                        .frame(width: 9.5, height: travel)
                        .position(x: x + 27, y: 13 + travel / 2)
                }
            }
            .padding(.top, compact ? 1 : 11)
            .padding(.bottom, compact ? 3 : 15)
            DecibelField(label: "\(target.title) of \(name) in decibels", level: current, limit: limit,
                         tint: silenced ? .secondary : limit > 1 ? .mixerSend : .primary,
                         unboxed: true, change: set)
                .frame(width: 84)
                .help("Enter a level in dB for \(name)")
        }
    }

    private func handle(_ travel: CGFloat) -> some View {
        let top = 13 + travel * (1 - sqrt(current / limit))
        return ZStack {
            Capsule().fill(Color.mixerRail).frame(width: 5, height: travel + 2)
            RoundedRectangle(cornerRadius: 3)
                .fill(LinearGradient(colors: [Color(red: 0.85, green: 0.87, blue: 0.90),
                                              Color(red: 0.60, green: 0.65, blue: 0.69)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(Rectangle().fill(Color.studioBase).frame(height: 2))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.white.opacity(0.35)))
                .frame(width: 24, height: 16)
                .shadow(color: .black.opacity(0.58), radius: 1.5, y: 2)
                .opacity(silenced ? 0.52 : 1)
                .offset(y: top - 13 - travel / 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { event in
                let start = 13 + travel * (1 - sqrt(level / limit))
                let onCap = abs(event.startLocation.y - start) <= 10
                let y = onCap ? start + event.translation.height : event.location.y
                let position = min(1, max(0, 1 - (y - 13) / travel))
                let value = onCap && event.translation.height == 0 ? level : position * position * limit
                drag = value
                workspace.adjust(target, to: value, preview: true)
            }
            .onEnded { _ in
                if let drag { set(drag) }
                drag = nil
            })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(target.title) of \(name)")
        .accessibilityValue(DecibelField.display(current))
        .accessibilityAdjustableAction { direction in
            set(min(limit, max(0, current + (direction == .increment ? 0.01 : -0.01))))
        }
    }

    private func scale(_ travel: CGFloat, x: CGFloat) -> some View {
        let ticks: [Int]
        if travel < 95 {
            ticks = limit > 1 ? [6, 0, -12, -60] : [0, -6, -18, -60]
        } else if travel < 145 {
            ticks = limit > 1 ? [6, 0, -6, -12, -30, -60] : [0, -6, -12, -30, -60]
        } else {
            ticks = limit > 1 ? [6, 0, -6, -12, -18, -30, -60] : [0, -3, -6, -12, -18, -30, -60]
        }
        return ForEach(ticks, id: \.self) { db in
            let y = 13 + travel * (1 - (db == -60 ? 0 : pow(10, Double(db) / 40) / sqrt(limit)))
            let label = db == -60 ? "−∞" : (db > 0 ? "+" : "") + String(db).replacingOccurrences(of: "-", with: "−")
            Text(label)
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(db == 0 ? Color.primary : .mixerScale)
                .frame(width: 24, alignment: .trailing)
                .position(x: x - 38, y: y)
                .accessibilityHidden(true)
            Rectangle().fill(Color.mixerLabel.opacity(db == 0 ? 1 : 0.65))
                .frame(width: db == 0 ? 9 : 6, height: 1)
                .position(x: x - 20, y: y)
        }
    }

    private func set(_ value: Double) {
        workspace.adjust(target, to: value)
    }
}

private struct StripMeter: View {
    @ObservedObject var meters: ChannelMeters
    let id: String
    let name: String

    var body: some View {
        let levels = meters.levels(for: id)
        let readout = "Left \(value(levels.left)), right \(value(levels.right))"
        return Canvas { context, size in
            let colors = Gradient(stops: [
                .init(color: .mixerSend.opacity(0.55), location: 0),
                .init(color: .trackColor(1), location: 0.76),
                .init(color: .yellow, location: 0.88),
                .init(color: .orange, location: 1)
            ])
            func height(_ db: Double?) -> CGFloat {
                min(1, max(0, ((db ?? -60) + 60) / 60)) * size.height
            }
            for (x, channel) in [(CGFloat.zero, levels.left), (5.5, levels.right)] {
                let bounds = CGRect(x: x, y: 0, width: 4, height: size.height)
                context.fill(Path(bounds), with: .color(.mixerRail))
                if let db = channel.dbFS {
                    let h = height(db)
                    let fill = CGRect(x: x, y: size.height - h, width: 4, height: h)
                    context.fill(Path(fill), with: .linearGradient(colors, startPoint: CGPoint(x: 0, y: size.height),
                                                                  endPoint: .zero))
                }
                let segments = Path { path in
                    path.move(to: CGPoint(x: bounds.midX, y: size.height))
                    path.addLine(to: CGPoint(x: bounds.midX, y: 0))
                }
                context.stroke(segments, with: .color(.black.opacity(0.45)),
                               style: StrokeStyle(lineWidth: 4, dash: [0.6, 3.4]))
                if let peak = channel.peakDBFS {
                    let mark = CGRect(x: x, y: max(0, size.height - height(peak)), width: 4, height: 1.5)
                    context.fill(Path(mark), with: .color(peak > -10 ? .yellow : .mixerSend))
                }
                if channel.clipped {
                    context.fill(Path(CGRect(x: x, y: 0, width: 4, height: 4)), with: .color(.red))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 1.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stereo meter for \(name)")
        .accessibilityValue(readout)
        .help("\(name) • \(readout)")
    }

    private func value(_ channel: MeterLevels.Channel) -> String {
        if channel.clipped { return "clipping" }
        return channel.dbFS.map { String(format: "%.1f dBFS", $0) } ?? "below −60 dBFS"
    }
}
