import ScoreCore
import XCTest

final class ControlCurveTests: XCTestCase {
    private typealias Point = ControlCurve.Point

    func testOutgoingStepsPreserveAnchorsAndReplaceOnlyTheSelectedController() throws {
        let curve = try ControlCurve(number: 11, step: 40, points: [
            Point(tick: 40, value: 0, step: 20), Point(tick: 100, value: 127, step: 50),
            Point(tick: 181, value: 0), Point(tick: 240, value: 127)
        ], lengthTicks: 480)
        var controls = [
            Control(tick: 241, value: 75), Control(tick: 40), Control(tick: 40),
            Control(tick: 100, number: 1, value: 20), Control(tick: 239), Control(tick: 240),
            Control(tick: 39, value: 80)
        ]
        XCTAssertEqual(curve.eventCount, 8)
        XCTAssertEqual(curve.replace(in: &controls), 4)
        XCTAssertEqual(controls.map(\.tick), [39, 40, 60, 80, 100, 100, 150, 181, 221, 240, 241])
        XCTAssertEqual(controls.map(\.value), [80, 0, 42, 85, 20, 127, 49, 0, 86, 127, 75])
        XCTAssertEqual(controls[4], Control(tick: 100, number: 1, value: 20))
        XCTAssertEqual(controls.filter { $0.number == 11 && $0.tick == 100 }.count, 1)
    }

    func testEndOfScoreClampsBeforeSamplingAndKeepsTheLastValue() throws {
        let curve = try ControlCurve(number: 1, step: 120, points: [
            Point(tick: 0, value: 0), Point(tick: 480, value: 127)
        ], lengthTicks: 480)
        var controls: [Control] = []
        XCTAssertEqual(curve.replace(in: &controls), 0)
        XCTAssertEqual(curve.eventCount, 5)
        XCTAssertEqual(controls.map(\.tick), [0, 120, 240, 360, 479])
        XCTAssertEqual(controls.map(\.value), [0, 32, 64, 95, 127])
        XCTAssertTrue(controls.allSatisfy { $0.number == 1 })
    }

    func testInvalidAnchorIdentifiesItsIndexAndField() {
        let first = Point(tick: 0, value: 10)
        let last = Point(tick: 480, value: 80)
        let invalid: [([Point], Int, String)] = [
            ([Point(tick: -1, value: 20), last], 0, "tick"),
            ([first, first, last], 1, "tick"),
            ([first, Point(tick: 180, value: 60), Point(tick: 110, value: 50)], 2, "tick"),
            ([first, Point(tick: 479, value: 80), last], 2, "tick"),
            ([first, last, Point(tick: 481, value: 40)], 1, "tick"),
            ([first, Point(tick: 481, value: 40)], 1, "tick"),
            ([first, Point(tick: 120, value: 128)], 1, "value"),
            ([Point(tick: 0, value: 0, step: 0), last], 0, "step"),
            ([first, Point(tick: 480, value: 20, step: 10)], 1, "step")
        ]
        for (points, index, field) in invalid {
            XCTAssertThrowsError(try ControlCurve(number: 11, step: 120, points: points, lengthTicks: 480)) { error in
                let point = error as? ControlCurve.InvalidPoint
                XCTAssertEqual(point?.index, index)
                XCTAssertEqual(point?.field, field)
            }
        }
        XCTAssertThrowsError(try ControlCurve(number: 11, step: 0, points: [first, last], lengthTicks: 480))
        XCTAssertThrowsError(try ControlCurve(number: 11, step: 1, points: [first], lengthTicks: 480))
        XCTAssertThrowsError(try ControlCurve(number: 128, step: 1, points: [first, last], lengthTicks: 480))
    }

    func testSampleCountIsAvailableBeforeAllocatingLargeCurves() throws {
        let curve = try ControlCurve(number: 11, step: 1, points: [
            Point(tick: 0, value: 0), Point(tick: 500_000, value: 127),
            Point(tick: 1_000_000, value: 64)
        ], lengthTicks: 1_000_001)
        XCTAssertEqual(curve.eventCount, 1_000_001)
    }

    func testSeventeenCurvesMatch996AdjacentRamps() throws {
        var rampCount = 0
        for part in 0..<17 {
            let segments = part < 10 ? 59 : 58
            var points: [Point] = []
            var tick = 0
            for index in 0...segments {
                let step = index < segments && index % 3 == 0 ? 25 : nil
                points.append(Point(tick: tick, value: (part * 7 + index * 13) % 128, step: step))
                tick += index % 2 == 0 ? 240 : 481
            }
            let curve = try ControlCurve(number: 11, step: 120, points: points, lengthTicks: tick)
            var controls: [Control] = []
            _ = curve.replace(in: &controls)
            var expected: [Control] = []
            for (start, end) in zip(points, points.dropFirst()) {
                if expected.last?.tick == start.tick { expected.removeLast() }
                for t in stride(from: start.tick, to: end.tick, by: start.step ?? 120) {
                    let fraction = Double(t - start.tick) / Double(end.tick - start.tick)
                    let value = Int((Double(start.value) + Double(end.value - start.value) * fraction).rounded())
                    expected.append(Control(tick: t, value: value))
                }
                expected.append(Control(tick: end.tick, value: end.value))
                rampCount += 1
            }
            XCTAssertEqual(curve.eventCount, expected.count)
            XCTAssertEqual(controls, expected)
        }
        XCTAssertEqual(rampCount, 996)
    }
}
