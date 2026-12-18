import Foundation
import ScoreCore
import XCTest

final class AuxChannelTests: XCTestCase {
    private func impulse(_ values: [Float], channels: Int = 1) -> CustomImpulse {
        CustomImpulse(name: "Room", samples: values.withUnsafeBytes { Data($0) }, channels: channels)
    }

    func testNewScoresUseOnlySymphonicHall() throws {
        for score in [Score(), Score.empty(), Score.demo()] {
            try score.validate()
            XCTAssertEqual(score.auxes.map(\.id), ["hall"])
            let aux = try XCTUnwrap(score.auxes.first)
            XCTAssertEqual(aux.name, "Symphonic Hall")
            XCTAssertEqual(aux.space, .symphonic)
            XCTAssertEqual(aux.volume, 0.4)
            XCTAssertEqual(aux.preDelay, 25)
            for part in score.tracks { XCTAssertEqual(part.sends, ["hall": part.reverb]) }
        }
        XCTAssertEqual(Track().sends, ["hall": 0.2])
        XCTAssertTrue(Track(reverb: 0).sends.isEmpty)
    }

    func testSavedStageAndHallMixSurvivesLoadingAndEnsembleReuse() throws {
        let part = Track(sends: ["stage": 0.16, "hall": 0.2])
        let saved = Score(tracks: [part], auxes: [.stage, .hall])
        let loaded = try JSONDecoder().decode(Score.self, from: JSONEncoder().encode(saved))
        try loaded.validate()
        XCTAssertEqual(loaded, saved)
        XCTAssertEqual(loaded.newFromEnsemble().auxes, [.stage, .hall])
        XCTAssertEqual(loaded.newFromEnsemble().tracks.first?.sends, part.sends)
    }

    func testLegacyScoreRetainsHallLevelsWithoutAddingStage() throws {
        let source = Score(tracks: [Track(id: "stage", reverb: 0.75), Track(id: "hall", reverb: 0)])
        let data = try JSONEncoder().encode(source)
        var file = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        file["auxes"] = nil
        var parts = try XCTUnwrap(file["tracks"] as? [[String: Any]])
        for i in parts.indices { parts[i]["sends"] = nil }
        file["tracks"] = parts
        let score = try JSONDecoder().decode(Score.self, from: JSONSerialization.data(withJSONObject: file))
        try score.validate()
        XCTAssertEqual(score.auxes, AuxChannel.defaults)
        XCTAssertEqual(AuxChannel(name: "Room", space: .hall).volume, 1)
        XCTAssertEqual(score.tracks[0].sends, ["hall": 0.75])
        XCTAssertTrue(score.tracks[1].sends.isEmpty)
        XCTAssertEqual(score.auxes[0].effectTrack.id, score.auxes[0].effectTrackID)
        XCTAssertNotEqual(score.auxes[0].effectTrack.id, score.tracks[0].id)
    }

    func testStableSendsThroughReorderingRemovalAndReload() throws {
        var score = Score.empty()
        score.auxes.append(AuxChannel(id: "echo", name: "Delay"))
        XCTAssertEqual(score.tracks[0].send(to: "echo"), 0)
        score.tracks[0].setSend(0.4, to: "echo")
        score.tracks[0].setSend(0.3, to: "hall")
        XCTAssertEqual(score.tracks[0].reverb, 0.3)
        score.tracks[0].reverb = 0.6
        XCTAssertEqual(score.tracks[0].send(to: "hall"), 0.6)
        score.auxes.reverse()
        score.auxes[0].name = "Repeats"
        XCTAssertEqual(score.tracks[0].send(to: score.auxes[0].id), 0.4)
        score.removeAux(id: "echo")
        XCTAssertEqual(score.tracks[0].sends, ["hall": 0.6])
        score.removeAux(id: "hall")
        try score.validate()
        XCTAssertTrue(score.auxes.isEmpty)
        XCTAssertTrue(score.tracks[0].sends.isEmpty)
        let saved = try JSONEncoder().encode(score)
        XCTAssertEqual(try JSONDecoder().decode(Score.self, from: saved), score)
    }

    func testEmbeddedAudioAndAuxEffectsSurviveSavingAndTemplates() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".canto")
        defer { try? FileManager.default.removeItem(at: url) }
        var score = Score.empty()
        var aux = AuxChannel(id: "room", name: "Room", space: .custom)
        aux.customImpulse = impulse([0, 0.5, -0.5, 1], channels: 4)
        aux.effects = [Plugin(type: "aufx", state: Data([0, 1, 2]))]
        aux.preDelay = 35
        aux.decay = 0.8
        aux.highCut = 7400
        aux.lowCut = 125
        aux.volume = 1.1
        aux.solo = true
        score.auxes[0].mute = true
        score.auxes.append(aux)
        score.tracks[0].sends = ["room": 0.75]
        let saved = try ScoreStore.save(score, to: url, expectedRevision: nil)
        let loaded = try ScoreStore.load(url)
        XCTAssertEqual(loaded, saved)
        XCTAssertEqual(loaded.auxes[1].effectTrack.effects, aux.effects)
        var template = loaded.newFromEnsemble()
        aux.solo = false
        XCTAssertEqual(template.auxes, AuxChannel.defaults + [aux])
        XCTAssertEqual(template.tracks[0].sends, ["room": 0.75])
        template.auxes[1].space = .grand
        XCTAssertNil(template.auxes[1].customImpulse)
        try template.validate()
    }

    func testInvalidBusesAndSends() {
        let invalid: [(inout Score) -> Void] = [
            { $0.auxes = (0...AuxChannel.limit).map { AuxChannel(name: "Return \($0)") } },
            { $0.auxes.append(.hall) }, { $0.auxes[1].id = " " },
            { $0.tracks[0].id = $0.auxes[1].effectTrackID },
            { $0.auxes[1].name = "\n" }, { $0.auxes[1].volume = .infinity },
            { $0.auxes[0].preDelay = -1 }, { $0.auxes[0].decay = 0.1 },
            { $0.auxes[0].lowCut = 3000 }, { $0.auxes[0].highCut = .nan },
            { $0.auxes[1].effects = [Plugin()] }, { $0.auxes[1].space = .custom },
            { $0.auxes[1].customImpulse = self.impulse([1]) },
            { $0.tracks[0].setSend(1.1, to: "stage") }, { $0.tracks[0].setSend(-0.1, to: "hall") },
            { $0.tracks[0].setSend(1, to: "missing") }, { $0.tracks[0].setSend(.nan, to: "stage") }
        ]
        for change in invalid {
            var score = Score(tracks: [Track()], auxes: [.stage, .hall])
            change(&score)
            XCTAssertThrowsError(try score.validate())
        }
    }

    func testMalformedEmbeddedAudio() throws {
        let excessive = CustomImpulse(name: "Long", samples: Data(count: (CustomImpulse.maxFrames + 1) * 4), channels: 1)
        for invalid in [impulse([]), impulse([0, 0]), impulse([1], channels: 2), impulse([1], channels: Int.max),
                        impulse([.nan]), impulse([.infinity]), impulse([1.1]), excessive] {
            XCTAssertThrowsError(try invalid.validate())
            let encoded = try JSONEncoder().encode(invalid)
            XCTAssertThrowsError(try JSONDecoder().decode(CustomImpulse.self, from: encoded))
        }
    }
}
