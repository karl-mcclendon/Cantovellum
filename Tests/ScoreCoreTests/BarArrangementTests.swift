import ScoreCore
import XCTest

final class BarArrangementTests: XCTestCase {
    private func score(_ notes: [Note] = [], controls: [Control] = []) -> Score {
        Score(tempo: 120, numerator: 1, bars: 4,
              tracks: [Track(id: "part", program: 42, pan: -0.3, notes: notes, controls: controls)])
    }

    func testConsecutiveRangesAreSeamlessButReportEachRequestedSegment() throws {
        let original = Score.demo()
        let result = try BarArrangement(original, bars: [1...4, 5...7, 8...12])
        XCTAssertEqual(result.score, original)
        let bar = original.ticksPerBar
        XCTAssertEqual(result.segments.map(\.source), [0..<(4 * bar), (4 * bar)..<(7 * bar), (7 * bar)..<(12 * bar)])
        XCTAssertEqual(result.segments.map(\.destination), result.segments.map(\.source))
        let reordered = try BarArrangement(original, bars: [9...12, 1...2, 3...4])
        let merged = try BarArrangement(original, bars: [9...12, 1...4])
        XCTAssertEqual(reordered.score, merged.score)
        XCTAssertEqual(reordered.score.brief, original.brief)
        XCTAssertEqual(reordered.score.motifs, original.motifs)
        XCTAssertEqual(reordered.score.auxes, original.auxes)
        XCTAssertEqual(reordered.score.tracks.map(\.id), original.tracks.map(\.id))
        XCTAssertEqual(reordered.score.tracks.map(\.pan), original.tracks.map(\.pan))
        XCTAssertEqual(reordered.score.id, original.id)
        XCTAssertEqual(reordered.score.revision, original.revision)
        try reordered.score.validate()
    }

    func testSpliceEndsATieAndRecoversOriginalAttackOnTheRetainedChain() throws {
        let source = score([
            Note(id: "a", velocity: 105, articulation: .accent, slurStart: true, tieToNext: true,
                 playbackTechnique: "long", playbackTechniqueName: "Long"),
            Note(id: "b", start: 480, velocity: 20, tieToNext: true),
            Note(id: "c", start: 960, velocity: 30, tieToNext: true),
            Note(id: "d", start: 1_440, velocity: 40, slurEnd: true)
        ])
        let result = try BarArrangement(source, bars: [1...1, 3...3, 4...4])
        let part = result.score.tracks[0]
        XCTAssertEqual(part.notes.map(\.id), ["a", "c", "d"])
        XCTAssertEqual(part.notes.map(\.tieToNext), [false, true, false])
        XCTAssertFalse(part.notes.contains { $0.slurStart || $0.slurEnd })
        XCTAssertEqual(part.performanceNotes.map(\.start), [0, 480])
        XCTAssertEqual(part.performanceNotes.map(\.duration), [480, 960])
        XCTAssertEqual(part.performanceNotes.map(\.velocity), [105, 105])
        XCTAssertEqual(part.notes[1].playbackTechnique, "long")
        XCTAssertEqual(part.notes[1].playbackTechniqueName, "Long")
        XCTAssertTrue(part.notes[1].marks.contains(.legato))
        XCTAssertTrue(part.notes[1].marks.contains(.accent))
        XCTAssertEqual(source.tracks[0].performanceNotes.count, 1)
    }

    func testReprisesClipHoldsAndSpansAndLinkEachOccurrenceDeterministically() throws {
        var source = score([
            Note(id: "held", start: 240, duration: 1_440),
            Note(id: "held~2", pitch: 72, start: 480, duration: 120)
        ])
        source.motifs = [Motif(id: "theme", text: "Long bow.")]
        source.markers = [Marker(tick: 480, name: "Skipped"), Marker(tick: 960, name: "Return"),
                          Marker(tick: 1_920, name: "End")]
        source.spots = [
            Spot(id: "s", name: "Shape", tick: 120, endTick: 1_200, motifID: "theme"),
            Spot(id: "f", name: "Cut", tick: 720, seconds: 0.75),
            Spot(id: "e", name: "Last frame", tick: 1_920)
        ]
        source.passages = [
            Passage(id: "p", motifID: "theme", spotID: "s", trackID: "part", noteIDs: ["held"]),
            Passage(id: "q", spotID: "f", trackID: "part", noteIDs: ["held"])
        ]
        let order = [1...1, 3...4, 3...4]
        let result = try BarArrangement(source, bars: order)
        let arranged = result.score
        XCTAssertEqual(try BarArrangement(source, bars: order).score, arranged)
        XCTAssertEqual(result.segments.map(\.destination), [0..<480, 480..<1_440, 1_440..<2_400])
        XCTAssertEqual(arranged.bars, 5)
        XCTAssertEqual(arranged.tracks[0].notes.map(\.start), [240, 480, 1_440])
        XCTAssertEqual(arranged.tracks[0].notes.map(\.duration), [240, 720, 720])
        let ids = arranged.tracks[0].notes.map(\.id)
        XCTAssertEqual(ids.first, "held")
        XCTAssertEqual(Set(ids).count, 3)
        XCTAssertFalse(ids.contains("held~2"))
        let musical = arranged.spots.filter { $0.motifID == "theme" }
        XCTAssertEqual(musical.map(\.tick), [120, 480, 1_440])
        XCTAssertEqual(musical.compactMap(\.endTick), [480, 720, 1_680])
        XCTAssertEqual(arranged.spots.filter { $0.seconds != nil }, [source.spots[1]])
        XCTAssertEqual(arranged.spots.filter { $0.name == "Last frame" }.map(\.tick), [1_440, 2_400])
        XCTAssertEqual(arranged.markers.map(\.tick), [480, 1_440, 1_440, 2_400])
        XCTAssertFalse(arranged.markers.contains { $0.name == "Skipped" })
        let uses = arranged.passages.filter { $0.motifID == "theme" }
        XCTAssertEqual(uses.first?.id, "p")
        XCTAssertEqual(uses.map(\.noteIDs), ids.map { [$0] })
        XCTAssertEqual(uses.compactMap(\.spotID), musical.map(\.id))
        XCTAssertEqual(arranged.passages.filter { $0.spotID == "f" }.map(\.noteIDs), ids.map { [$0] })
        try arranged.validate()
    }

    func testRemovedSpotKeepsSurvivingSketchAndAbsoluteClockLinks() throws {
        var source = score([Note(id: "n")])
        source.motifs = [Motif(id: "m")]
        source.spots = [Spot(id: "s", name: "Music", tick: 480),
                        Spot(id: "f", name: "Picture", tick: 1_440, seconds: 1.5)]
        source.passages = [
            Passage(id: "both", motifID: "m", spotID: "s", trackID: "part", noteIDs: ["n"]),
            Passage(id: "music", spotID: "s", trackID: "part", noteIDs: ["n"]),
            Passage(id: "film", spotID: "f", trackID: "part", noteIDs: ["n"])
        ]
        let result = try BarArrangement(source, bars: [1...1]).score
        XCTAssertEqual(result.passages.map(\.id), ["both", "film"])
        XCTAssertNil(result.passages[0].spotID)
        XCTAssertEqual(result.passages[0].motifID, "m")
        XCTAssertEqual(result.spots, [source.spots[1]])
        XCTAssertGreaterThan(result.spots[0].start(in: result), result.lengthTicks)
        XCTAssertEqual(result.tracks[0].notes, source.tracks[0].notes)
    }

    func testPassageInAnotherSectionUsesTheNearestRetainedOccurrenceOfItsSpot() throws {
        var source = score([Note(id: "n", start: 960)])
        source.spots = [Spot(id: "s", name: "Lead in", tick: 0)]
        source.passages = [Passage(spotID: "s", trackID: "part", noteIDs: ["n"])]
        let result = try BarArrangement(source, bars: [1...1, 3...3, 1...1, 3...3]).score
        XCTAssertEqual(result.spots.map(\.tick), [0, 960])
        XCTAssertEqual(result.passages.compactMap(\.spotID), result.spots.map(\.id))
        XCTAssertEqual(result.passages.flatMap(\.noteIDs), result.tracks[0].notes.map(\.id))
    }

    func testRestartedPitchDoesNotReviveASupersededHold() throws {
        let source = score([
            Note(id: "earlier", pitch: 60, start: 0, duration: 1_440),
            Note(id: "active", pitch: 67, start: 0, duration: 1_440),
            Note(id: "later", pitch: 60, start: 720, duration: 120)
        ])
        let result = try BarArrangement(source, bars: [3...3]).score
        XCTAssertEqual(result.tracks[0].notes.map(\.id), ["active"])
        XCTAssertEqual(result.tracks[0].notes.first?.duration, 480)
    }

    func testControllerStateIsChasedAndResetAtJumpsWithOnsetWinning() throws {
        let source = score(controls: [
            Control(tick: 200, number: 1, value: 102), Control(tick: 200, number: 7, value: 73),
            Control(tick: 200, number: 10, value: 15), Control(tick: 200, number: 11, value: 61),
            Control(tick: 200, number: 64, value: 127), Control(tick: 480, number: 11, value: 97),
            Control(tick: 480, number: 64, value: 127), Control(tick: 960, number: 11, value: 90),
            Control(tick: 960, number: 10, value: 30), Control(tick: 960, number: 7, value: 40),
            Control(tick: 960, number: 1, value: 75), Control(tick: 960, number: 64, value: 97),
            Control(tick: 1_440, number: 11, value: 80), Control(tick: 1_440, number: 120, value: 0)
        ])
        let result = try BarArrangement(source, bars: [4...4, 2...2, 1...1]).score
        let controls = result.tracks[0].controls
        func values(_ tick: Int, _ number: Int) -> [Int] {
            controls.filter { $0.tick == tick && $0.number == number }.map(\.value)
        }
        XCTAssertEqual(values(0, 11), [80])
        XCTAssertEqual(values(0, 1), [75])
        XCTAssertEqual(values(480, 11), [97])
        XCTAssertEqual(values(480, 7), [73])
        XCTAssertEqual(values(480, 64), [0, 127])
        XCTAssertEqual(values(960, 1), [0])
        XCTAssertEqual(values(960, 7), [100])
        XCTAssertEqual(values(960, 10), [64])
        XCTAssertEqual(values(960, 11), [127])
        XCTAssertEqual(values(960, 64), [0])
        XCTAssertEqual(values(1_160, 11), [61])
        XCTAssertEqual(controls.filter { $0.number == 120 }.map(\.tick), [0])
    }

    func testDirectionsAndContainedSlursRespectIndependentSourceContexts() throws {
        let source = score([
            Note(start: 0), Note(start: 480, direction: .pizzicato),
            Note(start: 960, duration: 240, slurStart: true),
            Note(start: 1_200, duration: 240, slurEnd: true),
            Note(start: 1_440, direction: .arco)
        ])
        let part = try BarArrangement(source, bars: [3...3, 1...1, 4...4]).score.tracks[0]
        XCTAssertEqual(part.notes[0].direction, .pizzicato)
        XCTAssertTrue(part.notes[0].slurStart)
        XCTAssertTrue(part.notes[1].slurEnd)
        XCTAssertEqual(part.notes[2].direction, .arco)
        XCTAssertEqual(part.performanceNotes.map { $0.marks.contains(.pizzicato) }, [true, true, false, false])
        XCTAssertEqual(part.performanceNotes.map { $0.marks.contains(.legato) }, [true, true, false, false])
    }

    func testLoopsFollowContinuousMaterialAndDisableWhenCut() throws {
        let source = Score(numerator: 6, denominator: 8, bars: 4, loopStart: 1_560, loopEnd: 4_200,
                           loopEnabled: true, loopIntro: true)
        let kept = try BarArrangement(source, bars: [2...2, 3...3, 1...1]).score
        XCTAssertEqual(kept.loopStart, 120)
        XCTAssertEqual(kept.loopEnd, 2_760)
        XCTAssertTrue(kept.loopEnabled)
        XCTAssertTrue(kept.loopIntro)
        let cut = try BarArrangement(source, bars: [1...1, 3...4]).score
        XCTAssertEqual(cut.loopStart, 0)
        XCTAssertEqual(cut.loopEnd, cut.lengthTicks)
        XCTAssertFalse(cut.loopEnabled)
        XCTAssertFalse(cut.loopIntro)
    }

    func testRejectsInvalidPlansAndExcessiveExpansionWithoutMutatingSource() {
        let source = score()
        for ranges: [ClosedRange<Int>] in [[], [0...1], [2...5], [Int.min...Int.max], Array(repeating: 1...1, count: 129)] {
            XCTAssertThrowsError(try BarArrangement(source, bars: ranges))
        }
        XCTAssertThrowsError(try BarArrangement(Score(bars: 10_000), bars: [1...10_000, 1...1]))
        let dense = score(controls: Array(repeating: Control(), count: 7_813))
        XCTAssertThrowsError(try BarArrangement(dense, bars: Array(repeating: 1...1, count: 128))) { error in
            XCTAssertTrue(error.localizedDescription.contains("one million"))
        }
        XCTAssertEqual(dense.tracks[0].controls.count, 7_813)
    }
}
