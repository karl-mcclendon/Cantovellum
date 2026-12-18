import AVFoundation
@testable import Orchestra
import ScoreCore
import XCTest

final class OrchestraTests: XCTestCase {
    private func destination() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func peaks(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let frames = AVAudioFrameCount(file.length)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        try file.read(into: buffer)
        let samples = try XCTUnwrap(buffer.floatChannelData)
        return (0..<2).map { channel in
            UnsafeBufferPointer(start: samples[channel], count: Int(frames)).max() ?? 0
        }
    }

    func testPlaybackChasesControllersAndNotesAtSeek() throws {
        let track = Track(notes: [
            Note(start: 0, duration: 480, articulation: .tenuto),
            Note(start: 480, duration: 480, articulation: .staccato)
        ], controls: [Control(tick: 120, number: 11, value: 62), Control(tick: 0, number: 11, value: 30)])
        let time = MusicalTime(Score(tempo: 120), cycling: false)
        let events = try Performance([track], range: 240..<960, time: time).events
        XCTAssertEqual(events.map(\.frame), [0, 0, 12000, 12000, 21600])
        XCTAssertEqual(events.map(\.status), [0xb0, 0x90, 0x80, 0x90, 0x80])
        XCTAssertEqual(events.first?.value, 62)
    }

    func testTremoloAndAccents() throws {
        let track = Track(notes: [
            Note(pitch: 60, duration: 480, articulation: .tremolo),
            Note(pitch: 65, start: 480, velocity: 120, articulation: .marcato)
        ])
        let time = MusicalTime(Score(), cycling: false)
        let events = try Performance([track], range: 0..<960, time: time).events
        let attacks = events.filter { $0.status == 0x90 }
        XCTAssertEqual(attacks.count, 9)
        XCTAssertEqual(attacks.last?.value, 127)
        XCTAssertEqual(events.filter { $0.status == 0x80 }.count, 9)
    }

    func testWAVRepeatabilityAndExactCycleLength() async throws {
        let track = Track(program: 40, notes: [
            Note(start: 24, duration: 480), Note(start: 540, duration: 270, articulation: .pizzicato)
        ])
        let score = Score(tempo: 95, bars: 1, tracks: [track], loopStart: 24, loopEnd: 834, loopEnabled: true)
        let url = destination()
        try await Mixdown.render(score, to: url)
        let original = try Data(contentsOf: url)
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.fileFormat.sampleRate, 48_000)
        XCTAssertEqual(file.fileFormat.channelCount, 2)
        XCTAssertEqual(file.fileFormat.streamDescription.pointee.mBitsPerChannel, 24)
        let tail = score.auxes.map { Convolution.tailFrames($0) }.max() ?? 0
        XCTAssertGreaterThan(tail, 2 * MusicalTime.sampleRate)
        XCTAssertEqual(file.length, AVAudioFramePosition(217_263 + tail))
        XCTAssertGreaterThan(try peaks(url)[0], 0.01)
        try await Mixdown.render(score, to: url)
        XCTAssertEqual(try Data(contentsOf: url), original)
        try await Mixdown.render(score, to: url, loop: true)
        XCTAssertEqual(try AVAudioFile(forReading: url).length, 51_158)
        XCTAssertGreaterThan(try peaks(url)[0], 0.01)
    }

    func testMixerAndStemRouting() async throws {
        let left = Track(pan: -1, solo: true, reverb: 0, notes: [Note()])
        let right = Track(pan: 1, reverb: 0, notes: [Note(pitch: 69)])
        var score = Score(tempo: 120, numerator: 1, bars: 1, tracks: [left, right])
        let url = destination()
        try await Mixdown.render(score, to: url)
        let solo = try peaks(url)
        XCTAssertGreaterThan(solo[0], 0.01)
        XCTAssertEqual(solo[1], 0, accuracy: 0.00001)
        score.tracks[0].mute = true
        try await Mixdown.render(score, to: url)
        XCTAssertEqual(try peaks(url), [0, 0])
        try await Mixdown.render(score, to: url, trackID: right.id)
        let stem = try peaks(url)
        XCTAssertEqual(stem[0], 0, accuracy: 0.00001)
        XCTAssertGreaterThan(stem[1], 0.01)
        score.tracks[1].controls = [Control(number: 11, value: 0)]
        try await Mixdown.render(score, to: url, trackID: right.id)
        XCTAssertEqual(try peaks(url), [0, 0])
    }

    func testAudioUnitStateAndBypass() async throws {
        var plugin = try XCTUnwrap(AUHost.available().first {
            $0.type == "aufx" && $0.subtype == "dely" && $0.manufacturer == "appl"
        })
        let unit = try await AUHost.makeUnit(plugin)
        plugin.state = try AUHost.snapshot(unit)
        let restored = try await AUHost.makeUnit(plugin)
        XCTAssertFalse(try AUHost.snapshot(restored).isEmpty)
        var score = Score(tempo: 120, bars: 1, tracks: [Track(notes: [Note()], effects: [plugin])])
        let url = destination()
        try await Mixdown.render(score, to: url)
        let previous = try Data(contentsOf: url)
        score.tracks[0].effects[0] = Plugin(type: "aufx", subtype: "****", name: "Unavailable")
        do {
            try await Mixdown.render(score, to: url)
            XCTFail("A missing insert must not be silently skipped.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Unavailable"))
        }
        XCTAssertEqual(try Data(contentsOf: url), previous)
        score.tracks[0].effects[0].bypass = true
        try await Mixdown.render(score, to: url)
        XCTAssertGreaterThan(try peaks(url)[0], 0.01)
    }
}
