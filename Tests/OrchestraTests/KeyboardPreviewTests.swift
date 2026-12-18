import AVFoundation
@testable import Orchestra
import ScoreCore
import XCTest

final class KeyboardPreviewTests: XCTestCase {
    private typealias Key = KeyboardInput.Key
    private let c = Key(pitch: 60, velocity: 90)

    private func setup(_ mark: Articulation = .normal, sound: SoundPreset = .builtIn(program: 0),
                       technique: String? = nil, part: Track = Track()) -> KeyboardSetup {
        KeyboardSetup(sound: sound, part: part, articulation: mark, playbackTechnique: technique,
                      tempo: 120, tick: 240)
    }

    private func prepare(_ setup: KeyboardSetup) throws -> (Performance, KeyboardVoices) {
        let (score, _) = try setup.prepare(c)
        let time = MusicalTime(score, cycling: false)
        let first = try Performance(score.tracks, range: 0..<score.lengthTicks, time: time)
        return (first, KeyboardVoices(setup, time: time, first: first))
    }

    private func switchedSound() throws -> SoundPreset {
        var sound = SoundPreset(name: "Draft", program: 0, instrument: Plugin(), mappings: [
            .init(written: .normal, technique: "Long", trigger: .init(kind: .keyswitch, number: 0)),
            .init(written: .staccato, technique: "Short", trigger: .init(kind: .keyswitch, number: 2))
        ])
        try sound.upsertTechnique(.init(id: "extra", name: "Extra",
                                        trigger: .init(kind: .keyswitch, number: 9, leadTicks: 24)))
        return sound
    }

    func testDraftReplacesPartWithoutUsingItsNotesOrMutatingTheScore() throws {
        let part = Track(volume: 0.6, pan: 0.1, mute: true, notes: [Note(pitch: 9)],
                         controls: [.init(tick: 320, number: 1, value: 127),
                                    .init(tick: 240, number: 1, value: 40), .init(number: 1, value: 30),
                                    .init(number: 64, value: 127)])
        let sound = try switchedSound()
        let selected = setup(sound: sound, technique: "extra", part: part)
        let (score, _) = try selected.prepare(c)
        let preview = try XCTUnwrap(score.tracks.first)
        XCTAssertEqual(preview.currentSound, sound)
        XCTAssertEqual(preview.notes.map(\.pitch), [60])
        XCTAssertEqual(preview.volume, part.volume)
        XCTAssertEqual(preview.pan, part.pan)
        XCTAssertFalse(preview.mute)
        XCTAssertEqual(preview.controls, [.init(number: 1, value: 40)])
        XCTAssertTrue(part.mute)
        XCTAssertNil(part.instrument)
        XCTAssertEqual(part.notes.map(\.pitch), [9])
        let (performance, ready) = try prepare(selected)
        XCTAssertEqual(performance.events.first?.key, 9)
        XCTAssertEqual(performance.events.first?.frame, -1200)
        var voices = ready
        let first = try XCTUnwrap(voices.next(c))
        XCTAssertEqual(first.map(\.key), [1, 60, 9])
        XCTAssertEqual(first.map(\.status), [0xb0, 0x90, 0x80])
        XCTAssertEqual(first.map(\.frame), [0, 0, 1])
        XCTAssertEqual(voices.finish().map(\.key), [60, 0, 0])
    }

    func testRejectsAllSwitchKeysInvalidOverridesAndControllerCollisions() throws {
        let sound = try switchedSound()
        for pitch in [0, 2, 9] {
            XCTAssertThrowsError(try setup(sound: sound).prepare(Key(pitch: pitch, velocity: 90)))
        }
        XCTAssertThrowsError(try setup(sound: sound, technique: "missing").prepare(c))
        let controller = SoundPreset(name: "CC", program: 0, instrument: Plugin(), mappings: [
            .init(written: .normal, technique: "Ordinary", trigger: .init(kind: .controller, number: 21, value: 4)),
            .init(written: .accent, technique: "Bright", trigger: .init(kind: .controller, number: 21, value: 95),
                  velocity: 12)
        ])
        XCTAssertThrowsError(try prepare(setup(.accent, sound: controller, part: Track(controls: [.init(number: 21)]))))
        var (_, voices) = try prepare(setup(.accent, sound: controller))
        let first = try XCTUnwrap(voices.next(c))
        XCTAssertEqual(first.map(\.status), [0xb0, 0x90])
        XCTAssertEqual(first.map(\.value), [95, 102])
        XCTAssertEqual(voices.finish().last?.value, 4)
    }

    func testLoadingKeepsOnlyLatestTapAndIgnoresReleaseOfPreviousPitch() throws {
        let input = KeyboardInput(c)
        input.press(Key(pitch: 62, velocity: 118))
        input.release(60)
        XCTAssertFalse(input.key.released)
        input.release(62)
        let key = input.key
        var (_, voices) = try prepare(setup(.accent))
        var events: [Performance.Event] = []
        for _ in 0..<500 {
            guard let block = voices.next(key) else { break }
            events += block
        }
        XCTAssertEqual(events.map(\.key), [62, 62])
        XCTAssertEqual(events.map(\.status), [0x90, 0x80])
        XCTAssertEqual(events.map(\.value), [127, 0])
        XCTAssertEqual(events.last?.frame, 7200)
        XCTAssertNil(voices.next(key))
        XCTAssertTrue(voices.finish().isEmpty)
        XCTAssertEqual(voices.next(c)?.first?.key, 60)
    }

    func testHoldRetriggerDragAndStopBalanceEveryAttack() throws {
        var (_, voices) = try prepare(setup(.legato))
        XCTAssertEqual(voices.next(c)?.map(\.status), [0x90])
        for _ in 0..<300 { XCTAssertEqual(voices.next(c), []) }
        let same = Key(pitch: 60, velocity: 80)
        XCTAssertEqual(voices.next(same)?.map(\.status), [0x80, 0x90])
        let next = Key(pitch: 62, velocity: 100)
        XCTAssertEqual(voices.next(next)?.map(\.key), [62])
        XCTAssertEqual(Set(voices.finish().map(\.key)), [60, 62])
        var releases: [Performance.Event] = []
        for _ in 0..<8 { releases += try XCTUnwrap(voices.next(next)) }
        XCTAssertEqual(releases.map(\.key), [60])
        XCTAssertEqual(voices.finish().map(\.key), [62])
        XCTAssertEqual(voices.finish().map(\.status), [0x80])
    }

    func testUnverifiedWrittenFallbackAndRepeatIntervals() throws {
        let sound = SoundPreset(name: "Unverified", program: 0, instrument: Plugin(), mappings: [
            .init(written: .staccato, technique: "Short", trigger: .init(kind: .unverified), gate: 1)
        ])
        var (_, short) = try prepare(setup(.staccato, sound: sound))
        var (_, tremolo) = try prepare(setup(.tremolo))
        var staccato: [Performance.Event] = []
        var repeated: [Performance.Event] = []
        for _ in 0..<40 {
            staccato += try XCTUnwrap(short.next(c))
            repeated += try XCTUnwrap(tremolo.next(c))
        }
        XCTAssertEqual(staccato.map(\.frame), [0, 9600])
        XCTAssertEqual(repeated.filter { $0.status == 0x90 }.map(\.frame), [0, 3000, 6000, 9000])
    }

    func testLiveBufferPathRendersAndReleasesThroughOfflineGraph() async throws {
        let selected = setup()
        let (score, _) = try selected.prepare(c)
        let session = try await RenderSession(score, start: 0, cycling: false, rack: UnitRack(), offline: true)
        var voices = KeyboardVoices(selected, time: session.time, first: session.first)
        let buffer = try RenderSession.buffer()
        var key = c
        key.released = true
        var peak: Float = 0
        var tail: Float = 0
        for _ in 0..<500 {
            let frame = voices.frame
            guard let events = voices.next(key) else { break }
            var index = 0
            try session.graph.render(events, from: frame, count: KeyboardVoices.block, eventIndex: &index, into: buffer)
            let levels = MasterBlock.process(buffer, remaining: nil, countClips: false)
            peak = max(peak, levels.left.peak, levels.right.peak)
            if frame > 90_000 { tail = max(tail, levels.left.peak, levels.right.peak) }
        }
        XCTAssertGreaterThan(peak, 0.001)
        XCTAssertLessThan(tail, peak * 0.1)
        XCTAssertNil(voices.next(key))
    }

    @MainActor
    func testDismissBeforePreparationClearsPendingPlayback() {
        let keyboard = KeyboardPreview()
        keyboard.press(60, sound: .builtIn(program: 0), on: Track(), articulation: .normal)
        XCTAssertTrue(keyboard.isLoading)
        keyboard.stop()
        XCTAssertFalse(keyboard.isLoading)
        XCTAssertFalse(keyboard.isReady)
        XCTAssertNil(keyboard.errorMessage)
        XCTAssertEqual(keyboard.meter.levels, MeterLevels())
    }
}
