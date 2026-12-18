import ScoreCore
import XCTest
@testable import Cantovellum

final class AuditionKeyboardTests: XCTestCase {
    func testSixOctavesFitNeighboringFluteArticulationsWithoutMovingKeys() {
        let initial = AuditionKeybed.viewport(for: Set(60...96))
        XCTAssertEqual(initial.count, 73)
        XCTAssertEqual(initial.lowerBound % 12, 0)
        XCTAssertLessThan(initial.lowerBound, 60)
        XCTAssertGreaterThan(initial.upperBound, 98)
        for pitches in [60...94, 60...98] {
            let viewport = AuditionKeybed.viewport(for: Set(pitches), startingAt: initial.lowerBound)
            XCTAssertEqual(viewport, initial)
            XCTAssertTrue(pitches.allSatisfy(viewport.contains))
        }
    }

    func testEveryMIDINoteHasAReachableKeyAtBothWindowSizes() {
        for size in [CGSize(width: 848, height: 48), CGSize(width: 1088, height: 72)] {
            var reached = Set<Int>()
            for start in stride(from: 0, through: 60, by: 12) {
                let pitches = AuditionKeybed.viewport(for: [], startingAt: start)
                let bed = AuditionKeybed(size: size, pitches: pitches)
                XCTAssertEqual(bed.keys.count, pitches.count)
                for key in bed.keys {
                    let frame = key.frame
                    XCTAssertGreaterThanOrEqual(frame.width, key.black ? 12 : 19)
                    let point = CGPoint(x: frame.midX, y: frame.maxY - 4)
                    XCTAssertEqual(bed.pitch(at: point), key.pitch)
                    if let pitch = bed.pitch(at: point) { reached.insert(pitch) }
                }
            }
            XCTAssertEqual(reached, Set(0...127))
        }
    }

    func testSharpsTakePriorityOnlyOverThePartOfEachNaturalTheyCover() throws {
        let bed = AuditionKeybed(size: CGSize(width: 1088, height: 72), pitches: 24...96)
        let black = bed.keys.filter(\.black).map(\.pitch)
        XCTAssertEqual(black.filter { (60...71).contains($0) }, [61, 63, 66, 68, 70])
        for pitch in black {
            let frame = try XCTUnwrap(bed.keys.first { $0.pitch == pitch }).frame
            for (x, lowerPitch) in [(frame.minX + 1, pitch - 1), (frame.maxX - 1, pitch + 1)] {
                XCTAssertEqual(bed.pitch(at: CGPoint(x: x, y: frame.maxY - 1)), pitch)
                XCTAssertEqual(bed.pitch(at: CGPoint(x: x, y: frame.maxY + 1)), lowerPitch)
            }
        }
    }

    func testDraggingOutsideTheKeybedClearsThePitch() {
        let bed = AuditionKeybed(size: CGSize(width: 848, height: 48), pitches: 60...127)
        XCTAssertEqual(bed.pitch(at: .zero), 60)
        XCTAssertEqual(bed.pitch(at: CGPoint(x: 847.9, y: 47.9)), 127)
        XCTAssertNil(bed.pitch(at: CGPoint(x: -1, y: 12)))
        XCTAssertNil(bed.pitch(at: CGPoint(x: 848, y: 12)))
        XCTAssertNil(bed.pitch(at: CGPoint(x: 374, y: -1)))
        XCTAssertNil(bed.pitch(at: CGPoint(x: 374, y: 48)))
    }
}
