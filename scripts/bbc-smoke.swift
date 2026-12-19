import AVFoundation
import ScoreCore

@main struct BBCSmoke {
    static func main() async {
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) {
            fail("BBC Symphony Orchestra did not complete within 30 seconds.")
        }
        do {
            let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            try await verify(directory.appendingPathComponent("test.wav"))
            print("BBC Symphony Orchestra passed playback, export and patch restoration in a separate process.")
        } catch {
            fail(error.localizedDescription)
        }
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }

    static func openingPower(_ score: Score, rack: UnitRack) async throws -> Double {
        let session = try await RenderSession(score, start: 0, cycling: false, rack: rack, offline: false)
        let buffer = try RenderSession.buffer()
        let window = MusicalTime.sampleRate / 5
        let channels = Int(buffer.format.channelCount)
        var energy = 0.0
        var firstNotePeak: Float = 0
        while try session.next(buffer) {
            if session.rendered <= MusicalTime.sampleRate / 2 {
                firstNotePeak = max(firstNotePeak, session.blockPeak)
            }
            let start = session.rendered - Int(buffer.frameLength)
            guard start < window, let samples = buffer.floatChannelData else { continue }
            for channel in 0..<channels {
                for frame in 0..<(min(session.rendered, window) - start) {
                    let sample = Double(samples[channel][frame])
                    energy += sample * sample
                }
            }
        }
        guard firstNotePeak > 0.001 else { throw AudioFailure("The first playback note is silent.") }
        return energy / Double(window * channels)
    }

    static func verify(_ url: URL) async throws {
        let plugin = Plugin(type: "aumu", subtype: "Sant", manufacturer: "SpFi", name: "BBC Symphony Orchestra")
        let notes = [60, 64, 67, 72].enumerated().map { Note(pitch: $1, start: $0 * 480, duration: 420) }
        let controls = [
            Control(number: 1, value: 38), Control(number: 11, value: 90),
            Control(tick: 1440, number: 1, value: 39), Control(tick: 1440, number: 11, value: 91)
        ]
        let track = Track(volume: 0.55, notes: notes, controls: controls, instrument: plugin)
        var score = Score(tempo: 120, bars: 1, tracks: [track])
        let cold = try await Mixdown.render(score, to: url)
        guard cold.samplePeak > 0.001, cold.clippedSamples == 0 else {
            throw AudioFailure("Fresh export is silent or clipped.")
        }
        let rack = UnitRack()
        let opening = try await openingPower(score, rack: rack)
        let replay = try await openingPower(score, rack: rack)
        guard opening <= replay * 10 else {
            throw AudioFailure("The first 200 ms are over 10 dB louder on first playback than on replay.")
        }
        let unit = try await rack.unit(track)
        guard !unit.withAUAudioUnit({ $0.isLoadedInProcess }) else { throw AudioFailure("Playback used an in-process unit.") }
        var saved = plugin
        saved.state = try AUHost.snapshot(unit)
        let editor = try await AUHost.makeUnit(saved)
        guard !editor.withAUAudioUnit({ $0.isLoadedInProcess }) else { throw AudioFailure("Editor used an in-process unit.") }
        try await AUHost.waitForPatch(in: editor)
        saved.state = try AUHost.snapshot(editor)
        guard saved.state?.isEmpty == false else { throw AudioFailure("Editor state is empty.") }
        score.tracks[0].instrument = saved
        score.tracks[0].notes.removeFirst()
        let stats = try await Mixdown.render(score, to: url)
        guard stats.samplePeak > 0.001, stats.clippedSamples == 0 else {
            throw AudioFailure("Restored export is silent or clipped.")
        }
        let file = try AVAudioFile(forReading: url)
        guard let rest = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 24_000) else {
            throw AudioFailure("Could not read the opening rest.")
        }
        try file.read(into: rest)
        let levels = MasterBlock.process(rest, remaining: nil, countClips: true)
        guard rest.frameLength == rest.frameCapacity, max(levels.left.peak, levels.right.peak) < 0.00001 else {
            throw AudioFailure("The restored export did not preserve the opening rest.")
        }
    }
}
