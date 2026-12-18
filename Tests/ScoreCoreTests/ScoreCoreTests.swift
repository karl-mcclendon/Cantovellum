import Foundation
import ScoreCore
import XCTest

final class ScoreCoreTests: XCTestCase {
    func testPitchAndProgramRoundTrips() {
        for n in 0...127 {
            XCTAssertEqual(Pitch.parse(Pitch.name(n)), n)
            XCTAssertEqual(Pitch.parse(Pitch.name(n, flats: true)), n)
            XCTAssertEqual(Pitch.parse(String(n)), n)
            XCTAssertEqual(Instrument.lookup(n).program, n)
            XCTAssertEqual(Instrument.find(Instrument.lookup(n).name)?.program, n)
        }
        XCTAssertEqual(Instrument.all.count, 128)
        XCTAssertEqual(Instrument.find("Harp")?.program, 46)
        XCTAssertEqual(Instrument.find("French horn")?.program, 60)
        XCTAssertEqual(Instrument.lookup(41).clef, .alto)
        XCTAssertEqual(Pitch.parse("C4"), 60)
        XCTAssertEqual(Pitch.parse(" f♯3 "), 54)
        XCTAssertEqual(Pitch.parse("B♭3"), 58)
        XCTAssertEqual(Pitch.parse("B#3"), 60)
        XCTAssertNil(Pitch.parse("H4"))
        XCTAssertNil(Pitch.parse("G#9"))
        XCTAssertNil(Pitch.parse("C\(Int.max)"))
    }

    func testBuiltInScores() throws {
        let empty = Score.empty()
        try empty.validate()
        XCTAssertEqual(empty.tracks.count, 1)
        XCTAssertTrue(empty.tracks[0].notes.isEmpty)
        XCTAssertEqual(empty.loopEnd, empty.lengthTicks)
        let score = Score.demo()
        try score.validate()
        XCTAssertEqual(score.ticksPerBar, 1440)
        XCTAssertEqual(score.markers.map(\.tick), [0, 5760, 11520])
        XCTAssertTrue(score.tracks.allSatisfy { !$0.notes.isEmpty && !$0.controls.isEmpty })
        XCTAssertEqual(score.motifs.map(\.id), ["flight", "turn", "crest"])
        XCTAssertTrue(score.motifs.allSatisfy { $0.notes.first?.start == 0 })
        let crest = try XCTUnwrap(score.motifs.last)
        XCTAssertEqual(crest.notes.filter { crest.bassNoteIDs.contains($0.id) }.map(\.pitch), [47, 54])
        XCTAssertEqual(score.passages.filter { $0.motifID == crest.id }.map(\.trackID), ["flute", "cello"])
    }

    func testCycleIntroIsOptInForLegacyScoresAndSurvivesSave() throws {
        let source = Score(loopStart: 480, loopEnabled: true, loopIntro: true)
        let data = try JSONEncoder().encode(source)
        XCTAssertEqual(try JSONDecoder().decode(Score.self, from: data), source)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy.removeValue(forKey: "loopIntro")
        let old = try JSONDecoder().decode(Score.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertFalse(old.loopIntro)
        XCTAssertTrue(old.loopEnabled)
        XCTAssertEqual(old.loopStart, 480)
    }

    func testNewFromEnsemblePreservesSetupAndClearsPerformance() throws {
        var source = Score.demo()
        source.revision = 9
        source.mode = .minor
        source.tracks[0].mute = true
        source.tracks[1].solo = true
        source.tracks[2].instrument = Plugin(state: Data([0, 17, 255]))
        source.tracks[2].effects = [Plugin(type: "aufx", subtype: "dly ", state: Data([64]), bypass: true)]
        source.loopStart = 480
        source.loopEnd = 1440
        source.loopEnabled = true
        source.loopIntro = true
        let original = source

        let score = source.newFromEnsemble(title: "Second movement")
        try score.validate()
        XCTAssertEqual(source, original)
        XCTAssertNotEqual(score.id, source.id)
        XCTAssertEqual(score.revision, 0)
        XCTAssertEqual(score.title, "Second movement")
        XCTAssertEqual(score.tempo, source.tempo)
        XCTAssertEqual(score.numerator, source.numerator)
        XCTAssertEqual(score.denominator, source.denominator)
        XCTAssertEqual(score.key, source.key)
        XCTAssertEqual(score.mode, source.mode)
        XCTAssertEqual(score.bars, source.bars)
        XCTAssertEqual(score.loopStart, 0)
        XCTAssertEqual(score.loopEnd, score.lengthTicks)
        XCTAssertFalse(score.loopEnabled)
        XCTAssertFalse(score.loopIntro)
        XCTAssertTrue(score.markers.isEmpty)
        XCTAssertTrue(score.motifs.isEmpty)
        XCTAssertTrue(score.brief.isEmpty)
        XCTAssertTrue(score.spots.isEmpty)
        XCTAssertTrue(score.passages.isEmpty)
        XCTAssertEqual(score.tracks.count, source.tracks.count)
        for (part, oldPart) in zip(score.tracks, source.tracks) {
            let expected = Track(id: oldPart.id, name: oldPart.name, program: oldPart.program, clef: oldPart.clef,
                                 volume: oldPart.volume, pan: oldPart.pan, reverb: oldPart.reverb,
                                 instrument: oldPart.instrument, effects: oldPart.effects)
            XCTAssertEqual(part, expected)
        }
        let next = source.newFromEnsemble()
        XCTAssertEqual(next.title, "Untitled")
        XCTAssertNotEqual(next.id, score.id)
    }

    func testPlayingDirectionsMustAgreeWithinEachChord() throws {
        var score = Score(tracks: [
            Track(name: "Violin", notes: [
                Note(pitch: 60, direction: .pizzicato),
                Note(id: "upper", pitch: 64, direction: .pizzicato),
                Note(pitch: 67, start: 480, direction: .arco)
            ]),
            Track(name: "Cello", notes: [Note(pitch: 48, direction: .arco)])
        ])
        try score.validate()
        score.tracks[0].notes[1].direction = .arco
        XCTAssertThrowsError(try score.validate()) { error in
            for detail in ["Violin", "pizzicato", "arco", "tick 0", "upper"] {
                XCTAssertTrue(error.localizedDescription.contains(detail))
            }
        }
        score.tracks[0].notes[1].direction = nil
        try score.validate()
    }

    func testInvalidProjectData() {
        let invalid: [(inout Score) -> Void] = [
            { $0.schemaVersion = 4 }, { $0.revision = -1 }, { $0.id = "" },
            { $0.numerator = Int.max }, { $0.denominator = 0 }, { $0.bars = Int.max },
            { $0.tempo = .nan }, { $0.key = 8 }, { $0.loopEnd = 0 }, { $0.loopStart = -1 },
            { $0.tracks[0].program = 128 }, { $0.tracks[0].volume = .infinity },
            { $0.tracks[0].notes = [Note(start: Int.max, duration: Int.max)] },
            { $0.tracks[0].notes = [Note(start: 1, duration: Int.max)] },
            { $0.tracks[0].notes = [Note(pitch: 128)] },
            { $0.tracks[0].notes = [Note(velocity: 0)] },
            { $0.motifs = [Motif(id: "a"), Motif(id: "a")] },
            { $0.tracks[0].controls = [Control(value: -1)] },
            { $0.tracks[0].effects = [Plugin(type: "éé")] },
            { $0.tracks = [Track(id: "a"), Track(id: "a")] },
            { $0.tracks = [Track(notes: [Note(id: "b")]), Track(notes: [Note(id: "b")])] }
        ]
        for change in invalid {
            var project = Score.empty()
            change(&project)
            XCTAssertThrowsError(try project.validate()) {
                XCTAssertNotNil($0 as? ScoreError)
            }
        }
        XCTAssertEqual(Score(numerator: Int.max, denominator: 0, bars: Int.max).lengthTicks, 0)
    }

    private func projectURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("sample.canto")
    }

    func testSaveChecksRevisionAndIdentity() throws {
        let file = try projectURL()
        var score = Score.demo()
        score.tracks[0].instrument = Plugin(state: Data([0, 1, 255]))
        score.tracks[0].effects = [Plugin(type: "aufx", subtype: "dly ", bypass: true)]
        let saved = try ScoreStore.save(score, to: file, expectedRevision: nil)
        XCTAssertEqual(saved.revision, 1)
        XCTAssertEqual(try ScoreStore.load(file), saved)
        let otherFile = try projectURL()
        try ScoreStore.save(score, to: otherFile, expectedRevision: nil)
        XCTAssertEqual(try Data(contentsOf: file), try Data(contentsOf: otherFile))

        XCTAssertThrowsError(try ScoreStore.save(saved, to: file, expectedRevision: nil)) {
            XCTAssertEqual($0 as? ScoreError, .conflict(expected: nil, actual: 1))
        }
        let updated = try ScoreStore.save(saved, to: file, expectedRevision: saved.revision)
        XCTAssertEqual(updated.revision, 2)
        XCTAssertThrowsError(try ScoreStore.save(saved, to: file, expectedRevision: 1)) {
            XCTAssertEqual($0 as? ScoreError, .conflict(expected: 1, actual: 2))
        }
        XCTAssertThrowsError(try ScoreStore.save(Score(), to: file, expectedRevision: 2))
        XCTAssertEqual(try ScoreStore.load(file), updated)
        let new = try ScoreStore.save(Score(), to: file, expectedRevision: 2, allowReplacement: true)
        XCTAssertEqual(try ScoreStore.load(file), new)
        XCTAssertEqual(new.revision, 3)
    }

    func testRejectsMalformedAndFutureProjectsWithoutOverwriting() throws {
        let file = try projectURL()
        for input in ["{", #"{"schemaVersion":4}"#, #"{"schemaVersion":"1"}"#] {
            let data = Data(input.utf8)
            try data.write(to: file)
            XCTAssertThrowsError(try ScoreStore.load(file))
            XCTAssertThrowsError(try ScoreStore.save(Score(), to: file, expectedRevision: nil))
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
    }

    func testConcurrentSaveHasExactlyOneWinner() async throws {
        let file = try projectURL()
        let base = try ScoreStore.save(Score.empty(), to: file, expectedRevision: nil)
        let winners = try await withThrowingTaskGroup(of: String?.self) { group in
            for index in 0..<12 {
                group.addTask {
                    var edit = base
                    edit.title = "Edit \(index)"
                    do {
                        return try ScoreStore.save(edit, to: file, expectedRevision: base.revision).title
                    } catch ScoreError.conflict(expected: 1, actual: 2) {
                        return nil
                    }
                }
            }
            var results: [String] = []
            for try await winner in group {
                if let winner { results.append(winner) }
            }
            return results
        }
        let saved = try ScoreStore.load(file)
        XCTAssertEqual(saved.revision, 2)
        XCTAssertEqual(winners, [saved.title])
    }
}
