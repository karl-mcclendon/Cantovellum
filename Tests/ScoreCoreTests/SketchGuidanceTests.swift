import ScoreCore
import XCTest

final class SketchGuidanceTests: XCTestCase {
    func testRangedSpotResolvesEachFieldAndWithholdAtEveryBarBoundary() throws {
        let defaults = SketchIntent.Values(prominence: .subtle, fidelity: .recognizable, recurrence: .occasional)
        let intent = SketchIntent(scope: .global, defaults: defaults, locations: [
            .init(spotID: "crossing", values: .init(prominence: .featured)),
            .init(startBar: 3, endBar: 3, withhold: true),
            .init(startBar: 2, endBar: 2, values: .init(prominence: .supporting, fidelity: .faithful))
        ])
        let motif = Motif(intent: intent)
        let spot = Spot(id: "crossing", name: "Crossing", tick: 1_440, endTick: 6_240)
        let score = Score(bars: 4, motifs: [motif], spots: [spot])
        try score.validate()
        let directions = score.sketchGuidance(for: motif)
        XCTAssertTrue(directions.first?.hasPrefix("Whole score · Subtle · Recognizable · Occasional") == true)
        XCTAssertTrue(directions.contains { $0.hasPrefix("Bar 2 · Supporting · Faithful · Occasional") })
        let spans = directions.filter { $0.hasPrefix("Crossing · ") }
        XCTAssertEqual(spans.count, 4)
        XCTAssertTrue(spans.contains { $0.hasPrefix("Crossing · 1.4–2.1 · Featured · Recognizable · Occasional") })
        XCTAssertTrue(spans.contains { $0.hasPrefix("Crossing · 2.1–3.1 · Featured · Faithful · Occasional") })
        XCTAssertTrue(spans.contains("Crossing · 3.1–4.1 · Withhold. Leave this idea out here."))
        XCTAssertTrue(spans.contains { $0.hasPrefix("Crossing · 4.1–4.2 · Featured · Recognizable · Occasional") })
    }

    func testPointSpotTracksTempoAndMovesWithoutInheritingContinuousUse() throws {
        let defaults = SketchIntent.Values(prominence: .supporting, fidelity: .inspiration, recurrence: .continuous)
        let motif = Motif(intent: .init(scope: .local, defaults: defaults, locations: [
            .init(startBar: 2, endBar: 2, values: .init(fidelity: .faithful, recurrence: .continuous)),
            .init(startBar: 3, endBar: 3, withhold: true),
            .init(spotID: "cut", values: .init(prominence: .dominant)),
            .init(spotID: "pause", withhold: true)
        ]))
        let cut = Spot(id: "cut", name: "Cut", tick: 1_920, seconds: 2)
        let pause = Spot(id: "pause", name: "Pause", tick: 1_920)
        var score = Score(tempo: 120, bars: 4, motifs: [motif], spots: [cut, pause])
        func entrance() throws -> String {
            try score.validate()
            let line = try XCTUnwrap(score.sketchGuidance(for: motif).first { $0.hasPrefix("Cut · ") })
            XCTAssertFalse(line.contains("Continuous"))
            XCTAssertFalse(line.contains("Sustain"))
            return line
        }
        XCTAssertTrue(try entrance().hasPrefix("Cut · Entrance at 2.1 · Withhold"))
        XCTAssertTrue(score.sketchGuidance(for: motif).contains { $0.hasPrefix("Pause · Entrance at 2.1 · Withhold") })
        score.spots[1].tick += 1
        XCTAssertTrue(try entrance().hasPrefix("Cut · Entrance at 2.1 · Dominant · Faithful"))
        score.tempo = 60
        XCTAssertTrue(try entrance().hasPrefix("Cut · Entrance at 1.3 · Dominant · Inspiration"))
        score.tempo = 240
        XCTAssertTrue(try entrance().hasPrefix("Cut · Entrance at 3.1 · Withhold"))
        score.spots[0].seconds = 3
        XCTAssertTrue(try entrance().hasPrefix("Cut · Entrance at 4.1 · Dominant · Inspiration"))
        XCTAssertEqual(score.motifs[0], motif)
    }

    func testOverlappingCuesCombineFieldsAndWithholdOnlyWithinTheIntersection() throws {
        let score = Score(spots: [Spot(id: "door", name: "Door", tick: 0, endTick: 5_760),
                                  Spot(id: "voice", name: "Voice", tick: 960, endTick: 3_840),
                                  Spot(id: "rest", name: "Rest", tick: 1_920, endTick: 2_880)])
        let door = SketchIntent.Location(spotID: "door", values: .init(prominence: .featured))
        let voice = SketchIntent.Location(spotID: "voice", values: .init(fidelity: .faithful))
        let intent = SketchIntent(scope: .global, defaults: .init(fidelity: .inspiration, recurrence: .occasional),
                                  locations: [door, voice, .init(spotID: "rest", withhold: true),
                                              .init(startBar: 1, endBar: 2, values: .init(prominence: .subtle))])
        try intent.validate(in: score)
        let cues = intent.resolvedSegments(for: door, in: score)
        XCTAssertEqual(cues.map(\.label), ["Door · 1.1–1.3", "Door · 1.3–2.1", "Door · 2.1–2.3",
                                          "Door · 2.3–3.1", "Door · 3.1–4.1"])
        XCTAssertEqual(cues.map(\.withheld), [false, false, true, false, false])
        XCTAssertEqual(cues.map(\.values.fidelity), [.inspiration, .faithful, nil, .faithful, .inspiration])
        XCTAssertEqual(cues.first?.inherited.prominence, .subtle)
        XCTAssertNil(cues.last?.inherited.prominence)
        let answer = try XCTUnwrap(intent.resolvedSegments(for: voice, in: score).first)
        XCTAssertEqual(answer.values, .init(prominence: .featured, fidelity: .faithful, recurrence: .occasional))
        XCTAssertEqual(answer.inherited.fidelity, .inspiration)
        XCTAssertNil(answer.conflict)
        let lines = score.sketchGuidance(for: Motif(intent: intent))
        XCTAssertEqual(lines.filter { $0.contains("2.1–2.3") && $0.contains("Withhold") }.count, 3)
        XCTAssertEqual(lines.filter { $0.hasPrefix("Door · ") }, intent.instructions(for: door, in: score))
    }

    func testSimultaneousConflictsRequireClarificationForOnlyTheContestedFields() throws {
        let first = SketchIntent.Location(spotID: "a", values: .init(prominence: .subtle, fidelity: .faithful, recurrence: .once))
        let other = SketchIntent.Location(spotID: "b", values: .init(prominence: .dominant, fidelity: .faithful, recurrence: .recurring))
        let score = Score(spots: [Spot(id: "a", name: "First", tick: 480),
                                  Spot(id: "b", name: "Second", tick: 480),
                                  Spot(id: "c", name: "Silence", tick: 480)])
        var intent = SketchIntent(scope: .local, defaults: .init(prominence: .featured), locations: [first, other])
        let result = try XCTUnwrap(intent.resolvedSegments(for: first, in: score).first)
        XCTAssertEqual(result.values, .init(fidelity: .faithful))
        XCTAssertEqual(result.inherited, other.values)
        XCTAssertTrue(result.conflict?.contains("prominence, recurrence") == true)
        XCTAssertTrue(result.instruction.contains("Ask the composer"))
        XCTAssertFalse(result.instruction.contains("Once"))
        intent.locations.reverse()
        XCTAssertEqual(intent.resolvedSegments(for: first, in: score), [result])
        intent.locations.append(.init(spotID: "c", withhold: true))
        let silent = try XCTUnwrap(intent.resolvedSegments(for: first, in: score).first)
        XCTAssertTrue(silent.withheld)
        XCTAssertEqual(silent.values, .init())
        XCTAssertNil(silent.conflict)
    }

    func testPointAffectsOnlyItsEntranceAndUnlistedSpotsCanPreviewInheritedSettings() throws {
        let score = Score(spots: [Spot(id: "bow", name: "Bow", tick: 0, endTick: 960),
                                  Spot(id: "pause", name: "Pause", tick: 480),
                                  Spot(id: "cut", name: "Cut", tick: 481)])
        let bow = SketchIntent.Location(spotID: "bow", values: .init(prominence: .dominant, recurrence: .continuous))
        let intent = SketchIntent(scope: .global, locations: [bow, .init(spotID: "pause", withhold: true)])
        let segments = intent.resolvedSegments(for: bow, in: score)
        XCTAssertEqual(segments.map(\.withheld), [false, true, false])
        XCTAssertEqual(segments.map(\.values.recurrence), [.continuous, nil, .continuous])
        let cut = try XCTUnwrap(intent.resolvedSegments(for: .init(spotID: "cut"), in: score).first)
        XCTAssertEqual(cut.label, "Cut · Entrance at 1.2+1")
        XCTAssertEqual(cut.values, .init(prominence: .dominant))
        XCTAssertEqual(cut.inherited, cut.values)
    }

    func testOnceRefersToItsDeclaringScopeAcrossSplitSegments() throws {
        let score = Score(spots: [Spot(id: "door", name: "Door opens", tick: 0, endTick: 5_760)])
        let cue = SketchIntent.Location(spotID: "door")
        var intent = SketchIntent(scope: .global, defaults: .init(recurrence: .once), locations: [
            cue, .init(startBar: 2, endBar: 2, values: .init(prominence: .featured))
        ])
        let global = intent.instructions(for: cue, in: score)
        XCTAssertEqual(global.count, 3)
        XCTAssertTrue(global.allSatisfy { $0.contains("Once across the whole score") })
        intent.scope = .local
        intent.locations[1].values.recurrence = .once
        let local = intent.instructions(for: cue, in: score)
        XCTAssertEqual(local.filter { $0.contains("Once across all listed locations") }.count, 2)
        XCTAssertEqual(local.filter { $0.contains("Once across bar 2") }.count, 1)
        intent.locations[0].values.recurrence = .once
        let named = intent.instructions(for: cue, in: score)
        XCTAssertEqual(named.count, 3)
        XCTAssertTrue(named.allSatisfy { $0.contains("Once across Door opens") && !$0.contains("Use it once") })
    }

    func testExcessiveIntersectionsNeverReturnPartialDirections() {
        let spots = (0..<200).map { Spot(id: "\($0)", name: "Theme", tick: $0, endTick: 1_920) }
        let intent = SketchIntent(scope: .global, locations: spots.map { .init(spotID: $0.id) })
        let score = Score(spots: spots)
        let guidance = score.sketchGuidance(for: Motif(intent: intent))
        XCTAssertEqual(guidance.count, 1)
        XCTAssertTrue(guidance.first?.contains("simplify") == true)
    }
}
