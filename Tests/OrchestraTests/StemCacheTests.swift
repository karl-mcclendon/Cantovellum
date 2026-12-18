@testable import Orchestra
import ScoreCore
import XCTest

final class StemCacheTests: XCTestCase {
    private let instrument = Plugin(subtype: "Sant", manufacturer: "SpFi")

    func testPreflightSelectsShortPartsWithinBudgetRegardlessOfOrderOrMix() throws {
        var score = Score(tempo: 120, bars: 200)
        score.tracks = (0..<StemCache.liveLimit).map { _ in
            Track(notes: [Note(duration: score.lengthTicks)], instrument: instrument)
        }
        XCTAssertTrue(StemCache.candidates(score).isEmpty)
        score.tracks += [
            Track(id: "b", notes: [Note(duration: 240)], instrument: instrument),
            Track(id: "a", notes: [Note(duration: 240)], instrument: instrument),
            Track(id: "empty", instrument: instrument), Track(id: "built-in")
        ]
        try score.validate()
        XCTAssertEqual(StemCache.candidates(score, byteBudget: 2_400_000), ["a", "empty"])
        score.tracks.reverse()
        score.tracks[2].mute = true
        score.tracks[2].pan = 0.5
        score.tracks[3].solo = true
        XCTAssertEqual(StemCache.candidates(score, byteBudget: 2_400_000), ["a", "empty"])
        XCTAssertEqual(StemCache.candidates(score, byteBudget: 0), ["empty"])
    }

    func testLongScoreDefersExcessLiveInstrumentsUntilPlay() throws {
        var score = Score(tempo: 20, numerator: 32, denominator: 1, bars: 10_000)
        score.tracks = (0..<(StemCache.liveLimit + 3)).map { _ in
            Track(notes: [Note(duration: score.lengthTicks)], instrument: instrument)
        }
        try score.validate()
        XCTAssertTrue(StemCache.candidates(score).isEmpty)
        let background = InstrumentPlan(score, allowing: { _ in true })
        XCTAssertFalse(background.complete)
        XCTAssertEqual(background.parts.filter { $0.instrument == nil }.count, 3)
        let play = InstrumentPlan(score, foreground: true, allowing: { _ in true })
        XCTAssertTrue(play.complete)
        for part in play.parts {
            guard case .live = part.instrument else { return XCTFail("An oversized part was cached or omitted.") }
        }
        score.loopEnabled = true
        score.loopStart = score.loopEnd - Score.ppq
        XCTAssertEqual(StemCache.candidates(score).count, score.tracks.count)
        score.loopIntro = true
        XCTAssertTrue(StemCache.candidates(score).isEmpty)
    }

    func testFrozenPlaybackRetainsIntroRepeatsSeekAndMixer() async throws {
        let track = Track(program: 40, reverb: 0, notes: [
            Note(pitch: 57, duration: 240, articulation: .pizzicato),
            Note(pitch: 64, start: 480), Note(pitch: 69, start: 960)
        ])
        let score = Score(tempo: 120, bars: 1, tracks: [track], loopStart: 480, loopEnd: 1440,
                          loopEnabled: true, loopIntro: true)
        let cache = StemCache()
        async let first: Void = cache.freeze(track, in: score)
        async let second: Void = cache.freeze(track, in: score)
        _ = try await (first, second)
        let frozen = await cache.parts()
        XCTAssertEqual(frozen[track.id]?.frames, 132_000)
        let session = try await RenderSession(score, start: 0, cycling: true, rack: UnitRack(), offline: true,
                                              frozen: frozen)
        let buffer = try RenderSession.buffer()
        for boundary in [72_000, 120_000, 168_000] {
            var peak: Float = 0
            while session.rendered < boundary {
                guard try session.next(buffer) else { return XCTFail("The repeated instrument stopped.") }
                peak = max(peak, session.blockPeak)
            }
            XCTAssertGreaterThan(peak, 0.001)
            XCTAssertEqual(session.rendered, boundary)
            XCTAssertEqual(session.tick(at: boundary), 480)
        }
        let seek = try await RenderSession(score, start: 720, cycling: true, rack: UnitRack(), offline: true,
                                           frozen: frozen)
        XCTAssertTrue(try seek.next(buffer))
        XCTAssertGreaterThan(seek.blockPeak, 0.001)
        var mixed = score
        mixed.tracks[0].mute = true
        mixed.tracks[0].volume = 0.5
        mixed.tracks[0].pan = -0.4
        mixed.tracks[0].name = "Renamed"
        try await cache.freeze(mixed.tracks[0], in: mixed)
        let reused = await cache.parts()
        XCTAssertTrue(frozen[track.id] === reused[track.id])
        seek.graph.mix(mixed)
        for _ in 0..<4 { XCTAssertTrue(try seek.next(buffer)) }
        XCTAssertEqual(seek.blockPeak, 0, accuracy: 0.00001)
    }

    func testChangesInvalidateOnlyAffectedAudioAndEmptyPartsSkipPluginLoading() async throws {
        let first = Track(instrument: instrument)
        let second = Track(instrument: instrument)
        let score = Score(tracks: [first, second])
        let cache = StemCache(byteBudget: 0)
        try await cache.freeze(first, in: score)
        try await cache.freeze(second, in: score)
        let saved = await cache.parts()
        XCTAssertEqual(saved[first.id]?.frames, 0)
        var changed = score
        changed.tracks[0].controls = [Control(number: 1, value: 42)]
        await cache.discardUnused(changed, candidates: [first.id, second.id])
        let remaining = await cache.parts()
        XCTAssertNil(remaining[first.id])
        XCTAssertTrue(remaining[second.id] === saved[second.id])
        changed.tempo += 1
        await cache.discardUnused(changed, candidates: [first.id, second.id])
        let cleared = await cache.parts()
        XCTAssertTrue(cleared.isEmpty)
        changed.tracks[0].notes = [Note()]
        do {
            _ = try await RenderSession(changed, start: 0, cycling: false, rack: UnitRack(), offline: true,
                                        frozen: saved)
            XCTFail("Stale audio reached the graph.")
        } catch is CancellationError {}
    }

    func testPedalDoesNotReintroduceTheOpeningNoteOnLaterLoops() async throws {
        let track = Track(program: 40, reverb: 0, notes: [Note(duration: 240)],
                          controls: [Control(number: 64, value: 127)])
        let score = Score(tempo: 120, bars: 7, tracks: [track], loopStart: 960, loopEnd: 12_480,
                          loopEnabled: true, loopIntro: true)
        let cache = StemCache()
        try await cache.freeze(track, in: score)
        let parts = await cache.parts()
        let session = try await RenderSession(score, start: 0, cycling: true, rack: UnitRack(), offline: true,
                                              frozen: parts)
        let buffer = try RenderSession.buffer()
        for second in [13, 25, 37] {
            let boundary = second * MusicalTime.sampleRate
            var latePeak: Float = 0
            while session.rendered < boundary {
                guard try session.next(buffer) else { return XCTFail("Playback stopped before the wrap.") }
                if session.rendered > boundary - 6 * MusicalTime.sampleRate {
                    latePeak = max(latePeak, session.blockPeak)
                }
            }
            if second == 13 { XCTAssertGreaterThan(latePeak, 0.001) }
            else { XCTAssertLessThan(latePeak, 0.0001) }
        }
    }
}
