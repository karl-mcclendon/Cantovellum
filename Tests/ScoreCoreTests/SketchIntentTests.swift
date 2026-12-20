import Foundation
import ScoreCore
import XCTest

final class SketchIntentTests: XCTestCase {
    private func file() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".canto")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testScopeIsExplicitAndMissingOptionalFieldsHaveNoInstructions() throws {
        func decode(_ json: String) throws -> SketchIntent {
            try JSONDecoder().decode(SketchIntent.self, from: Data(json.utf8))
        }
        XCTAssertThrowsError(try decode("{}"))
        XCTAssertThrowsError(try decode(#"{"scope":"local","defaults":{"fidelity":"exact"}}"#))
        XCTAssertEqual(try decode(#"{"scope":"local"}"#), SketchIntent(scope: .local))
        XCTAssertEqual(try decode(#"{"scope":"global","locations":[{"spotID":"door"}]}"#),
                       SketchIntent(scope: .global, locations: [.init(spotID: "door")]))
        let score = Score()
        XCTAssertEqual(score.sketchGuidance(for: Motif()), [])
        let sketch = Motif(intent: .init(scope: .local))
        try sketch.intent?.validate(in: score)
        XCTAssertTrue(score.sketchGuidance(for: sketch).first?.hasPrefix("Local only · No locations selected") == true)
    }

    func testOnlyIntentUpgradesExistingSchemasAndClearingItKeepsVersionFour() throws {
        for version in 1...3 {
            let url = file()
            let original = Score(schemaVersion: version, motifs: [Motif(notes: [Note()])])
            var score = try ScoreStore.save(original, to: url, expectedRevision: nil)
            XCTAssertEqual(score.schemaVersion, version)
            XCTAssertNil(try ScoreStore.load(url).motifs[0].intent)
            XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains(#""intent""#))
            score.motifs[0].intent = .init(scope: .local)
            score = try ScoreStore.save(score, to: url, expectedRevision: score.revision)
            XCTAssertEqual(score.schemaVersion, 4)
            XCTAssertEqual(try ScoreStore.load(url), score)

            score.brief = "Leave space."
            score.motifs[0].intent = nil
            let cleared = try ScoreStore.save(score, to: url, expectedRevision: score.revision)
            XCTAssertEqual(cleared.schemaVersion, 4)
            XCTAssertEqual(try ScoreStore.load(url), cleared)
            let restored = try ScoreStore.save(original, to: url, expectedRevision: cleared.revision)
            XCTAssertEqual(restored.schemaVersion, 4)
            let replacement = try ScoreStore.save(Score(), to: url, expectedRevision: restored.revision, allowReplacement: true)
            XCTAssertEqual(replacement.schemaVersion, 1)
        }
    }

    func testIntentRoundTripsAndDuplicateKeepsTargetsWithIndependentMusic() throws {
        let intent = SketchIntent(scope: .global,
                                  defaults: .init(prominence: .supporting, fidelity: .recognizable, recurrence: .recurring),
                                  locations: [.init(startBar: 1, endBar: 1, withhold: true),
                                              .init(spotID: "exit", values: .init(prominence: .dominant))])
        let original = Motif(id: "source", notes: [Note(id: "note")], bassNoteIDs: ["note"], intent: intent)
        var copy = original.duplicate(id: "copy")
        XCTAssertEqual(copy.intent, intent)
        XCTAssertNotEqual(copy.notes[0].id, original.notes[0].id)
        XCTAssertEqual(copy.bassNoteIDs, [copy.notes[0].id])
        copy.intent?.scope = .local
        XCTAssertEqual(original.intent?.scope, .global)
        let score = Score(motifs: [original, copy], spots: [Spot(id: "exit", name: "Exit", tick: 2_400)])
        let url = file()
        let saved = try ScoreStore.save(score, to: url, expectedRevision: nil)
        XCTAssertEqual(try ScoreStore.load(url).motifs, score.motifs)
        XCTAssertEqual(saved.schemaVersion, 4)
    }

    func testRejectsInvalidAndAmbiguousLocationsWithoutRepairingInput() throws {
        let spots = [Spot(id: "hit", name: "Hit", tick: 0), Spot(id: "cut", name: "Cut", tick: 480, seconds: 0.5)]
        let invalid: [[SketchIntent.Location]] = [
            [.init()], [.init(startBar: 1)], [.init(endBar: 2)], [.init(spotID: "missing")],
            [.init(spotID: "hit", startBar: 1, endBar: 2)], [.init(spotID: "hit", endBar: 1)],
            [.init(spotID: "hit"), .init(spotID: "hit", withhold: true)],
            [.init(startBar: 0, endBar: 1)], [.init(startBar: 1, endBar: .max)], [.init(startBar: 3, endBar: 2)],
            [.init(startBar: 3, endBar: 4), .init(startBar: 1, endBar: 3)],
            [.init(startBar: 1, endBar: 4), .init(startBar: 2, endBar: 2, withhold: true)],
            [.init(spotID: "hit", withhold: true, values: .init(fidelity: .inspiration))],
            [.init(startBar: 1, endBar: 1, withhold: true, values: .init(recurrence: .once))],
            [.init(spotID: "hit", values: .init(recurrence: .continuous))],
            [.init(spotID: "cut", values: .init(recurrence: .continuous))]
        ]
        for locations in invalid {
            let intent = SketchIntent(scope: .global, locations: locations)
            var score = Score(bars: 4, motifs: [Motif(intent: intent)], spots: spots)
            XCTAssertThrowsError(try intent.validate(in: score), "\(locations)")
            score.reconcileComposition()
            XCTAssertEqual(score.motifs[0].intent, intent)
            XCTAssertThrowsError(try score.validate(), "\(locations)")
        }
    }

    func testSpotRemovalPreservesOtherTargetsAndNeverBroadensLocalScope() throws {
        let hit = SketchIntent.Location(spotID: "hit")
        let kept = SketchIntent.Location(spotID: "end", values: .init(recurrence: .continuous))
        let bars = SketchIntent.Location(startBar: 2, endBar: 2, withhold: true)
        let sketches = [Motif(id: "a", intent: .init(scope: .local, locations: [hit])),
                        Motif(id: "b", intent: .init(scope: .global, locations: [kept, hit, bars]))]
        var score = Score(tracks: [Track(id: "p", notes: [Note(id: "n")])], motifs: sketches,
                          spots: [Spot(id: "hit", name: "Hit", tick: 0),
                                  Spot(id: "end", name: "End", tick: 0, seconds: 1, endSeconds: 2)],
                          passages: [Passage(spotID: "hit", trackID: "p", noteIDs: ["n"]),
                                     Passage(motifID: "a", spotID: "hit", trackID: "p", noteIDs: ["n"])])
        try score.validate()
        score.removeSpot("hit")
        try score.validate()
        XCTAssertEqual(score.spots.map(\.id), ["end"])
        XCTAssertEqual(score.motifs[0].intent, SketchIntent(scope: .local))
        XCTAssertEqual(score.motifs[1].intent?.locations, [kept, bars])
        XCTAssertEqual(score.passages.count, 1)
        XCTAssertEqual(score.passages.first?.motifID, "a")
        XCTAssertNil(score.passages.first?.spotID)
    }

    func testReviewShowsChangedGuidanceWhenTempoMovesATimedSpot() throws {
        let sketch = Motif(id: "door", intent: .init(scope: .global, locations: [
            .init(startBar: 2, endBar: 2, withhold: true),
            .init(spotID: "enter", values: .init(prominence: .dominant))
        ]))
        let spot = Spot(id: "enter", name: "Enter", tick: 1920, seconds: 2)
        let before = Score(tempo: 120, bars: 8, motifs: [sketch, Motif()], spots: [spot])
        var after = before
        after.tempo = 60
        try after.validate()
        XCTAssertEqual(RevisionReview(previous: before, current: after).changedSketchIDs, ["door"])
        after = before
        after.spots.append(Spot(name: "Unrelated", tick: 2000))
        XCTAssertEqual(RevisionReview(previous: before, current: after).changedSketchIDs, [])
    }

    func testArrangementClipsRangesRepeatsMusicalTargetsAndKeepsFixedSpotsOnce() throws {
        let values = SketchIntent.Values(prominence: .featured)
        let intent = SketchIntent(scope: .local, defaults: .init(fidelity: .faithful),
                                  locations: [.init(startBar: 2, endBar: 3, values: values),
                                              .init(spotID: "hit", withhold: true), .init(spotID: "fixed")])
        let dropped = SketchIntent(scope: .local, locations: [.init(spotID: "hit~2"), .init(startBar: 5, endBar: 5)])
        let source = Score(tempo: 120, numerator: 1, bars: 5, motifs: [Motif(intent: intent), Motif(intent: dropped)],
                           spots: [Spot(id: "hit", name: "Hit", tick: 960),
                                   Spot(id: "hit~2", name: "Dropped", tick: 1_920),
                                   Spot(id: "fixed", name: "Clock", tick: 240, seconds: 0.25)])
        let preview = try BarArrangement(source, bars: [3...4, 2...3, 2...2]).score
        let expected = SketchIntent(scope: .local, defaults: intent.defaults, locations: [
            .init(startBar: 1, endBar: 1, values: values), .init(startBar: 3, endBar: 4, values: values),
            .init(startBar: 5, endBar: 5, values: values), .init(spotID: "hit", withhold: true),
            .init(spotID: "hit~2-2", withhold: true), .init(spotID: "fixed")
        ])
        XCTAssertEqual(preview.motifs[0].intent, expected)
        XCTAssertEqual(preview.motifs[1].intent, SketchIntent(scope: .local))
        XCTAssertEqual(source.motifs[0].intent, intent)
        XCTAssertEqual(source.motifs[1].intent, dropped)
        try preview.validate()
    }

    func testArrangementCountsRepeatedSketchLocationsAgainstTheExpansionLimit() {
        let track = Track(controls: Array(repeating: Control(), count: 7_811))
        let spot = Spot(id: "hit", name: "Hit", tick: 0)
        for location in [SketchIntent.Location(spotID: "hit"), .init(startBar: 1, endBar: 1)] {
            let motif = Motif(intent: .init(scope: .local, locations: [location]))
            let source = Score(bars: 1, tracks: [track], motifs: [motif], spots: [spot])
            XCTAssertThrowsError(try BarArrangement(source, bars: Array(repeating: 1...1, count: 128))) {
                XCTAssertTrue($0.localizedDescription.contains("one million"))
            }
        }
    }
}
