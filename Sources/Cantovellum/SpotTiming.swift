import ScoreCore
import SwiftUI

struct SpotTiming {
    private(set) var fixed: Bool
    var ranged: Bool
    var start: String
    var end: String
    private var startTime: Double
    private var endTime: Double

    init(_ spot: Spot, in score: Score) {
        fixed = spot.seconds != nil
        ranged = spot.end(in: score) != nil
        let tick = spot.start(in: score)
        let initial = spot.elapsed(in: score)
        startTime = initial
        endTime = spot.endSeconds ?? spot.endTick.map { score.seconds(at: $0) }
            ?? initial + score.seconds(at: score.ticksPerBar)
        start = fixed ? Score.elapsedTime(startTime) : Self.position(tick, in: score)
        end = fixed ? Score.elapsedTime(endTime) : Self.position(min(score.lengthTicks, score.tick(at: endTime)), in: score)
    }

    static func position(_ tick: Int, in score: Score) -> String {
        let beat = Score.ppq * 4 / score.denominator
        return "\(tick / score.ticksPerBar + 1):\(tick % score.ticksPerBar / beat + 1):\(tick % beat)"
    }

    static func parsePosition(_ text: String, in score: Score) -> Int? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":", omittingEmptySubsequences: false)
        let unit = Score.ppq * 4 / score.denominator
        guard (1...3).contains(parts.count),
              let bar = Int(parts[0]), (1...score.bars + 1).contains(bar),
              let beat = parts.count > 1 ? Int(parts[1]) : 1, (1...score.numerator).contains(beat),
              let tick = parts.count > 2 ? Int(parts[2]) : 0, (0..<unit).contains(tick) else { return nil }
        let value = (bar - 1) * score.ticksPerBar + (beat - 1) * unit + tick
        return value <= score.lengthTicks ? value : nil
    }

    static func parseTime(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), let last = parts.last,
              last.allSatisfy({ $0.isNumber || $0 == "." }),
              let seconds = Double(last), seconds.isFinite, seconds >= 0,
              parts.count == 1 || seconds < 60 else { return nil }
        var minutes = 0.0
        for (i, digits) in parts.dropLast().enumerated() {
            guard let value = Int(digits), value >= 0, i == 0 || value < 60 else { return nil }
            minutes = minutes * 60 + Double(value)
        }
        return minutes * 60 + seconds
    }

    private func time(_ value: String, original: Double) -> Double? {
        value == Score.elapsedTime(original) ? original : Self.parseTime(value)
    }

    mutating func setFixed(_ newValue: Bool, in score: Score) {
        guard newValue != fixed else { return }
        if newValue {
            if let tick = Self.parsePosition(start, in: score) { startTime = score.seconds(at: tick) }
            if let tick = Self.parsePosition(end, in: score) { endTime = score.seconds(at: tick) }
            start = Score.elapsedTime(startTime)
            end = Score.elapsedTime(endTime)
        } else {
            start = Self.position(score.tick(at: time(start, original: startTime) ?? startTime), in: score)
            end = Self.position(score.tick(at: time(end, original: endTime) ?? endTime), in: score)
        }
        fixed = newValue
    }

    func applying(to spot: Spot, in score: Score) -> Spot? {
        var result = spot
        result.endSeconds = nil
        result.endTick = nil
        if fixed {
            guard let seconds = time(start, original: startTime), score.tick(at: seconds) < Int.max else { return nil }
            result.seconds = seconds
            result.tick = score.tick(at: seconds)
            if ranged {
                guard let finish = time(end, original: endTime), finish > seconds,
                      score.tick(at: finish) < Int.max else { return nil }
                result.endSeconds = finish
                result.endTick = score.tick(at: finish)
            }
        } else {
            guard let tick = Self.parsePosition(start, in: score) else { return nil }
            result.seconds = nil
            result.tick = tick
            if ranged {
                guard let finish = Self.parsePosition(end, in: score), finish > tick else { return nil }
                result.endTick = finish
            }
        }
        return result
    }
}

struct SpotTimingEditor: View {
    @EnvironmentObject private var w: Workspace
    @Environment(\.dismiss) private var dismiss
    let spot: Spot
    @State var timing: SpotTiming

    var body: some View {
        let updated = timing.applying(to: spot, in: w.score)
        VStack(alignment: .leading, spacing: 12) {
            Text("Spot timing").font(.headline)
            Picker("Duration", selection: $timing.ranged) {
                Text("Point").tag(false)
                Text("Range").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            Toggle("Lock to elapsed time", isOn: Binding(get: { timing.fixed },
                                                        set: { timing.setFixed($0, in: w.score) }))
                .help("Keep elapsed time fixed when the tempo changes.")
            VStack(alignment: .leading, spacing: 6) {
                Text(timing.fixed ? "Minutes:seconds.milliseconds" : "Bar:beat:tick")
                    .foregroundStyle(.secondary).font(.caption)
                field("Start", value: $timing.start)
                if timing.ranged { field("End", value: $timing.end) }
            }
            if let updated {
                if updated.exceedsScore(w.score) {
                    Text("This spot extends past the score.").foregroundStyle(Color.studioLoop)
                }
            } else {
                Text(timing.ranged ? "Enter valid positions with the end after the start." : "Enter a valid position.")
                    .foregroundStyle(Color.studioLoop)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    guard let updated else { return }
                    w.setSpotTiming(updated)
                    dismiss()
                }
                .disabled(updated == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 265)
        .padding(16)
    }

    private func field(_ label: String, value: Binding<String>) -> some View {
        HStack {
            Text(label).frame(width: 34, alignment: .leading)
            TextField(label, text: value).monospacedDigit()
            Button("Playhead") {
                let position = w.spotPosition
                value.wrappedValue = timing.fixed ? Score.elapsedTime(position.seconds ?? w.score.seconds(at: position.tick))
                    : SpotTiming.position(position.tick, in: w.score)
            }
            .accessibilityLabel("Set \(label) to Playhead")
        }
    }
}
