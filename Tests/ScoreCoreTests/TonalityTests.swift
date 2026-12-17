import Foundation
import ScoreCore
import XCTest

final class TonalityTests: XCTestCase {
    func testLegacyFileGainsExplicitMajorModeWithoutChangingItsKey() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".canto")
        defer { try? FileManager.default.removeItem(at: url) }
        let original = Score(revision: 3, key: -1)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        legacy.removeValue(forKey: "mode")
        try JSONSerialization.data(withJSONObject: legacy).write(to: url)
        let loaded = try ScoreStore.load(url)
        XCTAssertEqual(loaded, original)
        var updated = try ScoreStore.save(loaded, to: url, expectedRevision: 3)
        let data = try Data(contentsOf: url)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(fields["mode"] as? String, "major")
        updated.mode = .minor
        let minor = try ScoreStore.save(updated, to: url, expectedRevision: 4)
        XCTAssertEqual(try ScoreStore.load(url), minor)
        XCTAssertEqual(minor.mode, .minor)
        legacy["mode"] = "invalid"
        XCTAssertThrowsError(try JSONDecoder().decode(Score.self, from: JSONSerialization.data(withJSONObject: legacy)))
    }

    func testMinorLeadingTonesAndEnharmonicOctaves() {
        XCTAssertEqual(Score(key: -1, mode: .minor).pitchName(61), "C#4")
        XCTAssertEqual(Score(key: -1).pitchName(61), "Db4")
        XCTAssertEqual(Score(key: -1, mode: .minor).pitchName(70), "Bb4")
        XCTAssertEqual(Score(key: 5, mode: .minor).pitchName(67), "F##4")
        XCTAssertEqual(Score(key: 7).pitchName(60), "B#3")
        XCTAssertEqual(Score(key: -7).pitchName(59), "Cb4")
        for fifths in -7...7 {
            for mode in Tonality.allCases {
                let key = KeySignature(fifths, mode: mode)
                for midi in 0...127 {
                    XCTAssertEqual(Pitch.parse(key.name(midi)), midi)
                    XCTAssertEqual(Pitch.parse(key.name(midi, unicode: false)), midi)
                }
            }
        }
    }
}
