import AVFoundation
import ScoreCore
import XCTest
@testable import Orchestra

final class SamplerLifecycleTests: XCTestCase {
    private func render(_ score: Score, startingAt tick: Int, rack: UnitRack, blocks: Int = 10) async throws -> [Float] {
        let session = try await RenderSession(score, start: tick, cycling: false, rack: rack, offline: false,
                                              release: 24_000, end: Audition.end(of: score), meterChannels: true)
        let buffer = try RenderSession.buffer()
        var samples = [Float]()
        for _ in 0..<blocks {
            guard try session.next(buffer) else { break }
            samples.append(contentsOf: UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        }
        return samples
    }

    private func assertSameSound(_ samples: [Float], as reference: [Float], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(samples.count, reference.count, file: file, line: line)
        let energy = reference.reduce(0) { $0 + $1 * $1 }
        XCTAssertGreaterThan(energy, 0.001, file: file, line: line)
        let difference = zip(samples, reference).reduce(Float(0)) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
        XCTAssertLessThan(difference, energy * 0.01, file: file, line: line)
    }

    func testRepeatedAuditionsKeepTheLoadedSound() async throws {
        var drums = Track(program: DrumKit.program, reverb: 0)
        try drums.applySound(.drumKit)
        for track in [Track(program: 0), Track(program: 41), Track(program: 73), drums] {
            let rack = UnitRack()
            let source = Score(tempo: 100, bars: 2, tracks: [track])
            let pitch = track.currentSound.isDrumKit ? 38 : 60
            func preview(_ tick: Int) -> Score {
                let note = Note(pitch: pitch, start: tick, duration: 240, velocity: 96)
                return Audition.note(note, on: track, in: source)
            }
            let first = try await render(preview(0), startingAt: 0, rack: rack)
            for tick in [240, 480, 720] {
                let repeated = try await render(preview(tick), startingAt: tick, rack: rack)
                assertSameSound(repeated, as: first)
            }
        }
    }

    func testPreloadedPlaybackAndInterruptedAuditionsShareTheSamePatch() async throws {
        let notes = [Note(pitch: 67, duration: 240, articulation: .pizzicato), Note(pitch: 69, start: 240, duration: 240)]
        let track = Track(program: 40, reverb: 0, notes: notes)
        let score = Score(tempo: 100, bars: 1, tracks: [track])
        let expected = try await render(score, startingAt: 0, rack: UnitRack(), blocks: 40)
        let rack = UnitRack()
        let plan = InstrumentPlan(score, allowing: { _ in true })
        _ = try await rack.prepare(score, plan: plan, stems: StemCache(), before: nil) { _, _ in }
        let first = try await render(score, startingAt: 0, rack: rack, blocks: 40)
        assertSameSound(first, as: expected)
        for note in notes {
            let preview = Audition.note(note, on: track, in: score)
            _ = try await render(preview, startingAt: note.start, rack: rack, blocks: 1)
            let repeated = try await render(preview, startingAt: note.start, rack: rack)
            let fresh = try await render(preview, startingAt: note.start, rack: UnitRack())
            assertSameSound(repeated, as: fresh)
        }
        let playback = try await render(score, startingAt: 0, rack: rack, blocks: 40)
        assertSameSound(playback, as: expected)
    }

    func testScoreAndPianoCanStartAndStopOverlappingRenderSessions() async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for program in [0, 41] {
                group.addTask {
                    let track = Track(program: program, notes: [Note(pitch: 64)])
                    let score = Score(bars: 1, tracks: [track])
                    let rack = UnitRack()
                    let buffer = try RenderSession.buffer()
                    for _ in 0..<4 {
                        let session = try await RenderSession(score, start: 0, cycling: false, rack: rack, offline: false)
                        XCTAssertTrue(try session.next(buffer))
                        XCTAssertGreaterThan(buffer.frameLength, 0)
                    }
                }
            }
            try await group.waitForAll()
        }
    }
}
