import Foundation
import ScoreCore
import XCTest

final class BBCArticulationsTests: XCTestCase {
    private func row(_ name: String, key: Int, enabled: Int = 1, velocity: Int = 1, extra: String = "") -> String {
        """
        <ARTIC>
          <SETTING id="a_name" value="Flute - \(name)"/>
          <SETTING id="a_active" value="\(name == "Long" ? 2 : 0)"/>
          <SETTING id="t_type" value="1"/>
          <SETTING id="t_keyswitch" value="\(key)"/>
          <SETTING id="t_enabled" value="\(enabled)"/>
          <SETTING id="t_latch" value="0"/>
          <SETTING id="t_midiChannel" value="1"/>
          <SETTING id="t_velFrom" value="\(velocity)"/>
          <SETTING id="t_velTo" value="127"/>
          \(extra)
        </ARTIC>
        """
    }

    private func sound(adding extra: String) throws -> SoundPreset {
        let rows = row("Long", key: 0) + row("Long Flutter", key: 1) + row("Multitongue", key: 2) + extra
        let xml = "<SPITFIREAUDIO_AUNTIE><ARTICS>\(rows)</ARTICS></SPITFIREAUDIO_AUNTIE>"
        var blob = Data("VC2!".utf8)
        withUnsafeBytes(of: UInt32(xml.utf8.count).littleEndian) { blob.append(contentsOf: $0) }
        blob.append(contentsOf: xml.utf8)
        blob.append(0)
        let state = try PropertyListSerialization.data(fromPropertyList: ["jucePluginState": blob], format: .binary, options: 0)
        let plugin = Plugin(subtype: "Sant", manufacturer: "SpFi", state: state)
        return SoundPreset(name: "Flute", program: 73, instrument: plugin)
    }

    func testOnlySharedKeysBecomeUnverifiedIncludingUnsupportedAndMalformedTriggers() throws {
        for conflict in [
            row("Other", key: 1),
            row("Other", key: 1, velocity: 80),
            row("Other", key: 1, extra: #"<SETTING id="t_velTo" value="110"/>"#),
            row("Other", key: 1, enabled: 0, extra: #"<SETTING id="t_enabled" value="1"/>"#)
        ] {
            let preset = try sound(adding: conflict)
            XCTAssertEqual(preset.techniques.map(\.trigger.kind), [.keyswitch, .unverified, .keyswitch, .unverified])
            XCTAssertNil(preset.automaticMapping(for: .flutterTongue))
            XCTAssertEqual(preset.automaticMapping(for: .multipleTonguing)?.trigger.number, 2)
        }
    }

    func testDuplicateKeyFieldsReserveEveryCandidateAndCannotHideAConflict() throws {
        for (first, second) in [(1, 3), (3, 1)] {
            let other = row("Other", key: first, extra: #"<SETTING id="t_keyswitch" value="\#(second)"/>"#)
            let preset = try sound(adding: other)
            XCTAssertEqual(preset.auditionRange().keyswitches, [0, 1, 2, 3])
            XCTAssertNil(preset.automaticMapping(for: .flutterTongue))
            XCTAssertEqual(preset.automaticMapping(for: .multipleTonguing)?.trigger.number, 2)
        }
    }

    func testResetRequiresAnUnambiguousEnabledKey() throws {
        let conflict = try sound(adding: row("Other", key: 0, velocity: 80))
        XCTAssertFalse(conflict.techniqueReset.trigger.sendsMIDI)
        XCTAssertNil(conflict.automaticMapping(for: .flutterTongue))
        let disabled = try sound(adding: row("Other", key: 0, enabled: 0))
        XCTAssertEqual(disabled.automaticMapping(for: .flutterTongue)?.trigger.number, 1)
    }
}
