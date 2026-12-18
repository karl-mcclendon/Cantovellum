import ScoreCore
import XCTest
@testable import Orchestra

final class SamplerLifecycleTests: XCTestCase {
    func testScoreAndPianoCanStartAndStopOverlappingRenderSessions() async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for program in [0, 41] {
                group.addTask {
                    let track = Track(program: program, notes: [Note(pitch: 64)])
                    let score = Score(bars: 1, tracks: [track])
                    let rack = UnitRack()
                    let buffer = try RenderSession.buffer()
                    for _ in 0..<4 {
                        let session = try await RenderSession(score, start: 0, cycling: false, rack: rack, offline: false)
                        XCTAssertTrue(try session.next(buffer))
                        XCTAssertGreaterThan(buffer.frameLength, 0)
                    }
                }
            }
            try await group.waitForAll()
        }
    }
}
