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

    static func verify(_ url: URL) async throws {
        let plugin = Plugin(type: "aumu", subtype: "Sant", manufacturer: "SpFi", name: "BBC Symphony Orchestra")
        let notes = [60, 64, 67, 72].enumerated().map { Note(pitch: $1, start: $0 * 480, duration: 420) }
        let controls = [Control(number: 1, value: 100), Control(number: 11, value: 110)]
        let track = Track(volume: 0.55, notes: notes, controls: controls, instrument: plugin)
        var score = Score(tempo: 120, bars: 1, tracks: [track])
        let cold = try await Mixdown.render(score, to: url)
        guard cold.samplePeak > 0.001, cold.clippedSamples == 0 else {
            throw AudioFailure("Fresh export is silent or clipped.")
        }
        let rack = UnitRack()
        let session = try await RenderSession(score, start: 0, cycling: false, rack: rack, offline: false)
        let buffer = try RenderSession.buffer()
        var firstNotePeak: Float = 0
        while try session.next(buffer) {
            if session.rendered <= MusicalTime.sampleRate / 2 {
                firstNotePeak = max(firstNotePeak, session.blockPeak)
            }
        }
        guard firstNotePeak > 0.001 else { throw AudioFailure("The first playback note is silent.") }
        let unit = try await rack.unit(track)
        guard !unit.accessUnit({ $0.isLoadedInProcess }) else { throw AudioFailure("Playback used an in-process unit.") }
        var saved = plugin
        saved.state = try AUHost.snapshot(unit)
        let editor = try await AUHost.makeUnit(saved)
        guard !editor.accessUnit({ $0.isLoadedInProcess }) else { throw AudioFailure("Editor used an in-process unit.") }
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
