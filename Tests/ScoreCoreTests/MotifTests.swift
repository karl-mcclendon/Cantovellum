import Foundation
import ScoreCore
import XCTest

final class MotifTests: XCTestCase {
    private let pattern = Motif(id: "rise", name: "Rise", notes: [
        Note(id: "a", pitch: 60, start: 0, duration: 240, velocity: 55, articulation: .accent),
        Note(id: "b", pitch: 64, start: 240, duration: 480, velocity: 88)
    ])

    func testTransformAndInsertOrdinaryNotes() throws {
        var score = Score(tracks: [Track(id: "vln")])
        try score.defineMotif(pattern)
        let transform = MotifTransform(transpose: 7, stretch: 2, retrograde: true, invertAround: 60, velocity: 72)
        let notes = try score.placeMotif("rise", on: "vln", at: 480, transform: transform, count: 2)
        XCTAssertEqual(notes.map(\.pitch), [67, 63, 67, 63])
        XCTAssertEqual(notes.map(\.start), [1440, 480, 2880, 1920])
        XCTAssertEqual(notes.map(\.duration), [480, 960, 480, 960])
        XCTAssertEqual(notes[0].articulation, .accent)
        XCTAssertEqual(Set(notes.map(\.id)).count, 4)
        XCTAssertTrue(notes.allSatisfy { $0.velocity == 72 })
        score.tracks[0].notes[0].pitch = 70
        score.tracks[0].notes.removeLast()
        let edited = score.tracks[0].notes
        try score.defineMotif(Motif(id: "rise", notes: [Note()]))
        try score.removeMotif("rise")
        XCTAssertEqual(score.tracks[0].notes, edited)
        try score.validate()
    }

    func testRetrogradeReversesTiesAndSlursBeforeScalingAndTransposition() throws {
        let phrase = Motif(id: "held", notes: [
            Note(pitch: 60, start: 240, duration: 480, tieToNext: true),
            Note(pitch: 60, start: 0, duration: 240, slurStart: true, tieToNext: true),
            Note(pitch: 60, start: 720, duration: 240),
            Note(pitch: 64, start: 960, duration: 480, slurEnd: true)
        ])
        var score = Score(tracks: [Track(id: "vln")], motifs: [phrase])
        try score.validate()
        let transform = MotifTransform(transpose: 2, stretch: 0.5, retrograde: true)
        let notes = try score.placeMotif("held", on: "vln", at: 480, transform: transform).sorted { $0.start < $1.start }
        try score.validate()
        XCTAssertEqual(notes.map(\.start), [480, 720, 840, 1080])
        XCTAssertEqual(notes.map(\.tieToNext), [false, true, true, false])
        XCTAssertEqual(notes.map(\.slurStart), [true, false, false, false])
        XCTAssertEqual(notes.map(\.slurEnd), [false, false, false, true])
        let attacks = score.tracks[0].performanceNotes
        XCTAssertEqual(attacks.map(\.pitch), [66, 62])
        XCTAssertEqual(attacks.map(\.duration), [240, 480])
        XCTAssertEqual(attacks.map(\.marks), [[.legato], [.legato]])
    }

    func testVariationsUseSourceIDsAfterTransformAndPreserveThePianoSketch() throws {
        let sketch = Motif(id: "theme", notes: [
            Note(id: "answer", pitch: 65, start: 480, duration: 240),
            Note(id: "bass", pitch: 24, start: 0, duration: 720),
            Note(id: "pickup", pitch: 60, start: 120, duration: 120)
        ], text: "Leave the last note unresolved.", length: 960, bassNoteIDs: ["bass"])
        let spot = Spot(id: "reveal", name: "Recognition", tick: 1920)
        var score = Score(tracks: [Track(id: "viola")], motifs: [sketch], spots: [spot])
        let transform = MotifTransform(transpose: -12, stretch: 2, retrograde: true, velocity: 64)
        let placement = try transform.prepare(sketch, noteIDs: ["pickup", "answer"]) { source in
            var copy = source
            if source.id == "pickup" {
                XCTAssertEqual(source.start, 1440)
                copy.pitch = 47
                copy.start = 1320
                copy.duration = 360
                copy.velocity = 49
                copy.marks = [.tenuto]
                copy.slurEnd = true
            } else { copy.slurStart = true }
            return copy
        }
        let landing = try XCTUnwrap(placement.notes.first { $0.id == "pickup" })
        let notes = try score.placeMotif(placement, on: "viola", at: spot.tick - landing.start, count: 2,
                                         spotID: spot.id, passageIDs: ["statement", "echo"])
        XCTAssertEqual(notes.map(\.start), [1080, 1920, 3000, 3840])
        XCTAssertEqual(notes.map(\.pitch), [53, 47, 53, 47])
        XCTAssertEqual(notes.map(\.velocity), [64, 49, 64, 49])
        XCTAssertEqual(notes.map(\.duration), [480, 360, 480, 360])
        XCTAssertEqual(notes[1].marks, [.tenuto])
        XCTAssertTrue(notes[2].slurStart && notes[3].slurEnd)
        XCTAssertEqual(Set(notes.map(\.id)).count, 4)
        XCTAssertEqual(score.passages.map(\.id), ["statement", "echo"])
        XCTAssertEqual(score.passages.flatMap(\.noteIDs), notes.map(\.id))
        XCTAssertTrue(score.passages.allSatisfy { $0.motifID == sketch.id && $0.spotID == spot.id })
        XCTAssertEqual(score.motifs, [sketch])
        XCTAssertEqual(score.spots, [spot])
        try score.validate()
    }

    func testSelectionKeepsImplicitSketchSpanAndChecksPassageIDsBeforeWriting() throws {
        let placement = try MotifTransform(retrograde: true).prepare(pattern, noteIDs: ["a"])
        var score = Score(bars: 1, tracks: [Track(id: "p")], motifs: [pattern])
        let notes = try score.placeMotif(placement, on: "p", at: 0, count: 2, passageIDs: ["one", "two"])
        XCTAssertEqual(notes.map(\.start), [480, 1200])
        let before = score
        for ids in [["one", "new"], ["new", "new"], [" ", "new"], ["new"], []] {
            XCTAssertThrowsError(try score.placeMotif(placement, on: "p", at: 0, count: 2, passageIDs: ids))
        }
        XCTAssertThrowsError(try score.placeMotif(placement, on: "p", at: 481, count: 2, passageIDs: ["a", "b"]))
        XCTAssertEqual(score, before)
    }

    func testVariationsRejectUnknownOrRepeatedNotesInvalidTimingAndBrokenTies() throws {
        let transform = MotifTransform()
        for ids in [["missing"], ["a", "a"], []] {
            XCTAssertThrowsError(try transform.prepare(pattern, noteIDs: ids))
        }
        for replacement in [Note(id: "x"), Note(id: "a", pitch: 128), Note(id: "a", velocity: 0),
                            Note(id: "a", start: -1), Note(id: "a", start: .max),
                            Note(id: "a", duration: 0), Note(id: "a", tieToNext: true)] {
            XCTAssertThrowsError(try transform.prepare(pattern, noteIDs: ["a"]) { _ in replacement })
        }
    }

    func testLegacyNoteLinksAreIgnoredAndOmittedOnSave() throws {
        let score = Score(tracks: [Track(notes: [Note()])], motifs: [pattern])
        let json = String(decoding: try JSONEncoder().encode(score), as: UTF8.self)
        let legacy = json.replacingOccurrences(of: #""pitch":"#, with: #""motifID":"deleted","pitch":"#)
        XCTAssertNotEqual(legacy, json)
        let restored = try JSONDecoder().decode(Score.self, from: Data(legacy.utf8))
        try restored.validate()
        XCTAssertEqual(restored, score)
        let saved = String(decoding: try JSONEncoder().encode(restored), as: UTF8.self)
        XCTAssertFalse(saved.contains("motifID"))
    }

    func testInvalidRepeatOrPitchLeavesScoreUnchanged() throws {
        var score = Score(bars: 1, tracks: [Track(id: "vln")], motifs: [pattern])
        let before = score
        XCTAssertThrowsError(try score.placeMotif("rise", on: "vln", at: 0, count: 2, interval: 1500))
        XCTAssertThrowsError(try score.placeMotif("rise", on: "vln", at: 0, transform: .init(transpose: 64)))
        XCTAssertThrowsError(try score.placeMotif("rise", on: "vln", at: 0, transform: .init(stretch: .nan)))
        XCTAssertEqual(score, before)
    }
}
