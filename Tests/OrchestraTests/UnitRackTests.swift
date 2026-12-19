import AVFoundation
import Orchestra
import ScoreCore
import XCTest

final class UnitRackTests: XCTestCase {
    private func mix(_ unit: AVAudioUnit) throws -> AUParameter {
        try XCTUnwrap(unit.withAUAudioUnit { $0.parameterTree?.parameter(withAddress: AUParameterAddress(kDelayParam_WetDryMix)) })
    }

    @MainActor
    func testRestoringOrDiscardingEditsBeforePlaybackReplacesOnlyTheEditedInsert() async throws {
        var delay = Plugin(type: "aufx", subtype: "dely", manufacturer: "appl", name: "Delay")
        let preset = try await AUHost.makeUnit(delay)
        try mix(preset).value = 25
        delay.state = try AUHost.snapshot(preset)
        let track = Track(effects: [delay, delay])
        let score = Score(tracks: [track])
        let conductor = Conductor()
        conductor.update(score)
        let first = try await conductor.audioUnit(for: track, effectIndex: 0)
        let edited = try await conductor.audioUnit(for: track, effectIndex: 1)
        XCTAssertEqual(try mix(edited).value, 25, accuracy: 0.001)
        try mix(edited).value = 75
        var changed = score
        changed.tracks[0].effects[1].state = try AUHost.snapshot(edited)
        conductor.invalidateAudioUnit(trackID: track.id, effectIndex: 1)
        conductor.update(changed)
        conductor.update(score)
        let restored = try await conductor.audioUnit(for: track, effectIndex: 1)
        XCTAssertFalse(edited === restored)
        XCTAssertEqual(try mix(restored).value, 25, accuracy: 0.001)
        try mix(restored).value = 50
        conductor.invalidateAudioUnit(trackID: track.id, effectIndex: 1)
        let reopened = try await conductor.audioUnit(for: track, effectIndex: 1)
        XCTAssertEqual(try mix(reopened).value, 25, accuracy: 0.001)
        let unchanged = try await conductor.audioUnit(for: track, effectIndex: 0)
        XCTAssertTrue(first === unchanged)
    }
}
