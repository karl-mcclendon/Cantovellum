import XCTest
import ScoreCore
@testable import Cantovellum

final class CompositionTests: XCTestCase {
    func testRampDirectionAndLastTick() throws {
        let start = Control(tick: 1440, value: 0)
        let end = Control(tick: 1919, value: 127)
        var forward = ControllerStroke(tool: .ramp, start: start)
        var backward = ControllerStroke(tool: .ramp, start: end)
        forward.extend(to: end, grid: 120)
        backward.extend(to: start, grid: 120)
        let points = forward.applying(to: [])
        XCTAssertEqual(points, backward.applying(to: []))
        XCTAssertEqual(points.map(\.tick), [1440, 1560, 1680, 1800, 1919])
        XCTAssertEqual(points.map(\.value), [0, 32, 64, 95, 127])
        try Score(bars: 1, tracks: [Track(controls: points)]).validate()
    }

    func testPencilBacktrackingAndRampReplacement() {
        let start = Control(tick: 0, value: 0)
        let apex = Control(tick: 240, value: 120)
        let last = Control(tick: 120, value: 20)
        let existing = Control(tick: 180, value: 42)
        var pencil = ControllerStroke(tool: .pencil, start: start)
        var ramp = ControllerStroke(tool: .ramp, start: start)
        for point in [apex, last] {
            pencil.extend(to: point, grid: 60)
            ramp.extend(to: point, grid: 60)
        }
        XCTAssertEqual(pencil.applying(to: [existing]).map(\.value), [0, 30, 20, 70, 120])
        XCTAssertEqual(ramp.applying(to: [existing]).map(\.value), [0, 10, 20, 42])
    }

    func testMoveReplacesDestinationAndPreservesIntermediatePoints() {
        let first = Control(tick: 15, number: 1, value: 60)
        let middle = Control(tick: 29, number: 1, value: 67)
        let other = Control(tick: 45, number: 64, value: 127)
        let final = Control(tick: 45, number: 1, value: 40)
        var move = ControllerStroke(tool: .move, start: first)
        move.extend(to: final, grid: 30)
        let events = [first, middle, other, Control(tick: 45, number: 1, value: 88)]
        XCTAssertEqual(move.applying(to: events), [middle, other, final])
    }

    @MainActor
    func testSingleUndoForRangeErase() async throws {
        let before = Control(tick: 12, value: 88)
        let after = Control(tick: 321, value: 70)
        let other = Control(tick: 144, number: 64, value: 127)
        let first = Control(tick: 120, value: 100)
        let last = Control(tick: 240, value: 85)
        let part = Track(controls: [before, first, other, Control(tick: 180), last, after])
        let score = Score(tracks: [Track(controls: [first]), part])
        let workspace = Workspace(score: score)
        var erase = ControllerStroke(tool: .erase, start: last)
        erase.extend(to: first, grid: 120)
        workspace.editTrack(part.id, "Erase CC 11") { $0.controls = erase.applying(to: $0.controls) }
        let edited = workspace.score
        XCTAssertEqual(edited.tracks[1].controls, [before, other, after])
        XCTAssertEqual(edited.tracks[0], score.tracks[0])
        XCTAssertEqual(workspace.selectedTrackID, score.tracks[0].id)
        try edited.validate()
        workspace.undo()
        XCTAssertEqual(workspace.score, score)
        workspace.redo()
        XCTAssertEqual(workspace.score, edited)
    }
}

