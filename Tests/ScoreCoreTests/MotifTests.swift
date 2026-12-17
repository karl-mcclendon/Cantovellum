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
