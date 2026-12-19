package struct ControlCurve: Sendable {
    package struct Point: Sendable {
        package var tick: Int
        package let value: Int
        package let step: Int?

        package init(tick: Int, value: Int, step: Int? = nil) {
            self.tick = tick
            self.value = value
            self.step = step
        }
    }

    package struct InvalidPoint: Error {
        package let index: Int
        package let field: String
        package let message: String
    }

    private let points: [Point]
    private let number: Int
    private let step: Int
    package let eventCount: Int
    package var first: Point { points[0] }
    package var last: Point { points[points.count - 1] }

    package init(number: Int, step: Int, points: [Point], lengthTicks: Int) throws {
        guard (0...127).contains(number), (1...Int(Int32.max)).contains(step) else {
            throw ScoreError.invalid("Use a MIDI controller from 0 to 127 and a positive tick step.")
        }
        guard points.count >= 2, (1...Int(Int32.max)).contains(lengthTicks) else {
            throw ScoreError.invalid("A controller curve needs at least two points within the project.")
        }
        var anchors = points
        let final = anchors.count - 1
        if anchors[final].tick == lengthTicks { anchors[final].tick -= 1 }
        var count = 1
        for (index, point) in anchors.enumerated() {
            guard (0..<lengthTicks).contains(point.tick) else {
                throw InvalidPoint(index: index, field: "tick",
                                   message: "Controller events must precede tick \(lengthTicks).")
            }
            guard (0...127).contains(point.value) else {
                throw InvalidPoint(index: index, field: "value", message: "Use a MIDI value from 0 to 127.")
            }
            if let override = point.step {
                guard index < final else {
                    throw InvalidPoint(index: index, field: "step", message: "The final point has no outgoing segment.")
                }
                guard (1...Int(Int32.max)).contains(override) else {
                    throw InvalidPoint(index: index, field: "step", message: "Use a positive tick step.")
                }
            }
            guard index > 0 else { continue }
            let previous = anchors[index - 1]
            guard point.tick > previous.tick else {
                throw InvalidPoint(index: index, field: "tick",
                                   message: "Controller points must increase in time. The last possible tick is \(lengthTicks - 1).")
            }
            count += (point.tick - previous.tick - 1) / (previous.step ?? step) + 1
        }
        self.number = number
        self.step = step
        self.points = anchors
        eventCount = count
    }

    package func replace(in controls: inout [Control]) -> Int {
        let initial = controls.count
        let span = first.tick...last.tick
        controls.removeAll { $0.number == number && span.contains($0.tick) }
        let replaced = initial - controls.count
        controls.reserveCapacity(controls.count + eventCount)
        for (start, end) in zip(points, points.dropFirst()) {
            for tick in stride(from: start.tick, to: end.tick, by: start.step ?? step) {
                let fraction = Double(tick - start.tick) / Double(end.tick - start.tick)
                let value = Int((Double(start.value) + Double(end.value - start.value) * fraction).rounded())
                controls.append(Control(tick: tick, number: number, value: value))
            }
        }
        controls.append(Control(tick: last.tick, number: number, value: last.value))
        controls.sort { ($0.tick, $0.number) < ($1.tick, $1.number) }
        return replaced
    }
}
