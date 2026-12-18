import AVFoundation
@testable import Orchestra
import ScoreCore
import XCTest

final class AuxRoutingTests: XCTestCase {
    private func bounce(_ score: Score, _ output: MixOutput = .mix, loop: Bool = false,
                        part: String? = nil) async throws -> [Float] {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let stats = try await Mixdown.render(score, to: file, trackID: part, loop: loop, output: output)
        XCTAssertEqual(stats.clippedSamples, 0)
        let audio = try AVAudioFile(forReading: file)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat,
                                                   frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: buffer)
        let channels = try XCTUnwrap(buffer.floatChannelData)
        let n = Int(audio.length)
        return Array(UnsafeBufferPointer(start: channels[0], count: n)) +
            Array(UnsafeBufferPointer(start: channels[1], count: n))
    }

    private func peak<C: Collection>(_ samples: C) -> Float where C.Element == Float {
        samples.reduce(0) { max($0, abs($1)) }
    }

    private func checkSum(_ a: [Float], _ b: [Float], against mix: [Float],
                          file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.count, mix.count, file: file, line: line)
        XCTAssertEqual(b.count, mix.count, file: file, line: line)
        guard a.count == mix.count, b.count == mix.count else { return }
        var error: Float = 0
        for i in a.indices { error = max(error, abs(a[i] + b[i] - mix[i])) }
        XCTAssertLessThan(error, 0.000002, file: file, line: line)
    }

    func testDefaultWetStemIsTheSymphonicHallReturn() async throws {
        let score = Score(tempo: 120, numerator: 1, bars: 1, tracks: [Track(notes: [Note(duration: 180)])])
        let wet = try await bounce(score, .wet)
        let hall = try await bounce(score, .aux("hall"))
        XCTAssertGreaterThan(peak(wet), 0.00001)
        XCTAssertTrue(wet == hall)
    }

    func testFactoryReturnsAndDrySignalRecombineAndDecayAcrossTheStereoField() async throws {
        let part = Track(volume: 0.3, pan: -1, notes: [Note(duration: 180)], sends: ["stage": 0.16, "hall": 0.2])
        let score = Score(tempo: 120, numerator: 1, bars: 1, tracks: [part], auxes: [.stage, .hall])
        let dry = try await bounce(score, .dry)
        let wet = try await bounce(score, .wet)
        let mix = try await bounce(score)
        let stage = try await bounce(score, .aux("stage"))
        let hall = try await bounce(score, .aux("hall"))
        XCTAssertGreaterThan(peak(dry), 0.001)
        XCTAssertEqual(peak(dry.suffix(dry.count / 2)), 0)
        for space in [stage, hall] {
            XCTAssertGreaterThan(peak(space.prefix(space.count / 2)), 0.00001)
            XCTAssertGreaterThan(peak(space.suffix(space.count / 2)), 0.00001)
        }
        XCTAssertGreaterThan(peak(hall.prefix(hall.count / 2).dropFirst(120_000)), 0.0000005)
        checkSum(stage, hall, against: wet)
        checkSum(dry, wet, against: mix)
    }

    func testParallelSendFollowsFaderPanAndSoloWithoutChangingDrySignal() async throws {
        var bus = AuxChannel(id: "parallel", name: "Parallel")
        bus.volume = 2
        let left = Track(volume: 0.2, pan: -1, notes: [Note()], sends: [bus.id: 0.25])
        let right = Track(volume: 0.1, pan: 1, notes: [Note(pitch: 72)], sends: [bus.id: 0.5])
        var score = Score(tempo: 120, numerator: 1, bars: 1, tracks: [left, right], auxes: [bus])
        let dry = try await bounce(score, .dry)
        let wet = try await bounce(score, .wet)
        let mix = try await bounce(score)
        let n = dry.count / 2
        XCTAssertEqual(n, 120_000)
        XCTAssertGreaterThan(peak(dry.prefix(n)), 0.001)
        XCTAssertGreaterThan(peak(dry.suffix(n)), 0.001)
        XCTAssertEqual(peak(wet.prefix(n)), peak(dry.prefix(n)) * 0.5, accuracy: 0.000001)
        XCTAssertEqual(peak(wet.suffix(n)), peak(dry.suffix(n)), accuracy: 0.000001)
        checkSum(dry, wet, against: mix)
        score.auxes[0].solo = true
        let solo = try await bounce(score)
        XCTAssertTrue(wet == solo)
        score.tracks[1].solo = true
        let single = try await bounce(score)
        XCTAssertEqual(peak(single.prefix(n)), 0)
        XCTAssertEqual(peak(single.suffix(n)), peak(wet.suffix(n)), accuracy: 0.000001)
        score.auxes[0].mute = true
        let muted = try await bounce(score)
        XCTAssertEqual(peak(muted), 0)
        score.tracks[0].mute = true
        let stem = try await bounce(score, .aux(bus.id), part: left.id)
        XCTAssertEqual(peak(stem), peak(wet.prefix(n)), accuracy: 0.000001)
        XCTAssertEqual(peak(stem.suffix(n)), 0)
    }

    func testCycleIncludesDelayedReturnFromEarlierPasses() async throws {
        var aux = AuxChannel(id: "room", name: "Long", space: .custom)
        var samples = [Float](repeating: 0, count: 140_001)
        samples[140_000] = 1
        aux.customImpulse = CustomImpulse(name: "Delayed", samples: samples.withUnsafeBytes { Data($0) }, channels: 1)
        aux.preDelay = 0
        let part = Track(volume: 0.2, notes: [Note(duration: 48)], sends: [aux.id: 1])
        let score = Score(tempo: 120, bars: 1, tracks: [part], auxes: [aux], loopEnd: 80)
        let cycle = try await bounce(score, .wet, loop: true)
        XCTAssertEqual(cycle.count, 8_000)
        XCTAssertGreaterThan(peak(cycle), 0.0001)
    }

    func testAuxEffectFailureAndBypass() async throws {
        var aux = AuxChannel(id: "effect", name: "Delay")
        aux.effects = [Plugin(type: "aufx", subtype: "****", name: "Missing FX")]
        let part = Track(notes: [Note()], sends: [aux.id: 0.5])
        var score = Score(tempo: 120, bars: 1, tracks: [part], auxes: [aux])
        do {
            _ = try await bounce(score)
            XCTFail("A missing aux effect must fail explicitly.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Missing FX"))
        }
        let dry = try await bounce(score, .dry)
        XCTAssertGreaterThan(peak(dry), 0.001)
        score.auxes[0].effects[0].bypass = true
        let wet = try await bounce(score, .wet)
        XCTAssertGreaterThan(peak(wet), 0.001)
        do {
            _ = try await bounce(score, .aux("missing"))
            XCTFail("Unknown aux should fail explicitly.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("auxiliary"))
        }
    }

    func testUnusedEffectDoesNotBlockPlaybackAndActivatesOnFirstSend() async throws {
        var aux = AuxChannel(id: "delay", name: "Delay")
        aux.effects = [Plugin(type: "aufx", subtype: "****", name: "Missing FX")]
        var score = Score(bars: 1, tracks: [Track(reverb: 0, notes: [Note()])], auxes: [aux])
        let session = try await RenderSession(score, start: 0, cycling: false, rack: UnitRack(), offline: false)
        XCTAssertFalse(session.graph.requiresRouting(score))
        score.tracks[0].setSend(0.3, to: aux.id)
        XCTAssertTrue(session.graph.requiresRouting(score))
        score.tracks[0].mute = true
        XCTAssertFalse(session.graph.requiresRouting(score))
        _ = try await RenderSession(score, start: 0, cycling: false, rack: UnitRack(), offline: false)
        score.tracks[0].mute = false
        score.tracks.append(Track(solo: true, reverb: 0))
        XCTAssertFalse(session.graph.requiresRouting(score))
        _ = try await RenderSession(score, start: 0, cycling: false, rack: UnitRack(), offline: false)
        score.tracks.removeLast()
        score.auxes[0].mute = true
        XCTAssertFalse(session.graph.requiresRouting(score))
    }

    func testEffectTailsAlignWithDryAndIndividualPartStems() async throws {
        let delay = try XCTUnwrap(AUHost.available().first {
            $0.type == "aufx" && $0.subtype == "dely" && $0.manufacturer == "appl"
        })
        var aux = AuxChannel(id: "echo", name: "Echo", space: .chamber)
        aux.effects = [delay]
        let sent = Track(volume: 0.1, notes: [Note()], sends: [aux.id: 0.5])
        let direct = Track(volume: 0.1, reverb: 0, notes: [Note(pitch: 72)])
        let score = Score(tempo: 120, numerator: 1, bars: 1, tracks: [sent, direct], auxes: [aux])
        let wet = try await bounce(score, .wet)
        let dry = try await bounce(score, .dry)
        let stem = try await bounce(score, .dry, part: direct.id)
        XCTAssertGreaterThan(peak(wet), 0.0001)
        XCTAssertEqual(dry.count, wet.count)
        XCTAssertEqual(stem.count, wet.count)
        XCTAssertGreaterThan(stem.count / 2, 120_000)
    }
}
