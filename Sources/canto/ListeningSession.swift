import Foundation
import Orchestra
import ScoreCore

extension Score {
    func preparedForRender(track: String?, builtin: Bool, trustPlugins: Bool) throws -> Score {
        if let track, !tracks.contains(where: { $0.id == track }) {
            throw Failure("Unknown track \(track)", code: "not_found")
        }
        guard !builtin || !trustPlugins else { throw Failure("Choose either --builtin or --trust-plugins.") }
        guard builtin else {
            let hasPlugins = tracks.contains { $0.instrument != nil || !$0.effects.isEmpty } ||
                auxes.contains { !$0.effects.isEmpty }
            if !trustPlugins && hasPlugins {
                throw Failure("Use builtin for a preview without Audio Units, or --trust-plugins in the shell for trusted components.",
                              code: "trust_required")
            }
            return self
        }
        var copy = self
        for (index, aux) in auxes.enumerated() {
            if aux.space == nil, aux.effects.contains(where: { !$0.bypass }) {
                copy.auxes[index].volume = 0
            }
            copy.auxes[index].effects = []
        }
        for (index, track) in tracks.enumerated() {
            var part = track
            if let kit = part.drumKitPreview {
                part = kit
            } else {
                try part.applySound(part.currentSound.isDrumKit ? .drumKit : .builtIn(program: part.program))
            }
            part.effects = []
            copy.tracks[index] = part
        }
        return copy
    }
}

struct ListeningSession {
    private let score: Score
    private let original: Score?
    private let window: ListeningWindow
    private let originalWindow: ListeningWindow?
    private let track: String?
    private let source: URL?
    private let output: URL?
    private let stereo: Bool
    private let order: ReviewAudio.Order
    private let match: Bool
    private let metadata: JSON

    init(score: Score, original: Score?, arguments: JSON, source: URL?, output: URL?, trustPlugins: Bool,
         firstChange: Int? = nil) throws {
        let builtin = arguments["builtin"] as? Bool == true
        let track = arguments["track"] as? String
        let stereo = arguments["stereo"] as? Bool == true || output != nil
        let duration = ReviewAudio.maxDuration(comparison: original != nil, stereo: stereo, compact: output == nil)
        if let original {
            guard score.tempo == original.tempo, score.numerator == original.numerator, score.denominator == original.denominator else {
                throw Failure("A/B requires the same tempo and meter. Use listen separately for a timing change.")
            }
        }
        let window: ListeningWindow
        if let original, arguments["arrangement"] != nil {
            window = try ListeningWindow(in: score, arguments: arguments, maxDuration: duration, firstChange: firstChange)
            if let bars = arguments["originalBars"] as? String {
                let range = try Selection.barRange(bars, in: original, field: "originalBars")
                var selection: JSON = ["start": range.lowerBound, "end": range.upperBound]
                selection["context"] = arguments["context"]
                originalWindow = try ListeningWindow(in: original, arguments: selection, maxDuration: duration)
            } else if let join = window.automaticJoin {
                originalWindow = try ListeningWindow(in: original, arguments: arguments, maxDuration: duration,
                                                     firstChange: join)
            } else {
                let end = min(original.lengthTicks, window.ticks.upperBound)
                let start = window.ticks.lowerBound < end ? window.ticks.lowerBound : max(0, end - window.ticks.count)
                originalWindow = try ListeningWindow(in: original, arguments: ["start": start, "end": end],
                                                     maxDuration: duration)
            }
        } else {
            window = try ListeningWindow(in: original ?? score, comparing: original == nil ? nil : score,
                                         arguments: arguments, maxDuration: duration)
            originalWindow = nil
        }
        if let output {
            guard output.pathExtension.lowercased() == "wav" else { throw Failure("Choose a new .wav output file.") }
            guard !FileManager.default.fileExists(atPath: output.path) else {
                throw Failure("Output already exists", code: "conflict")
            }
        }
        if let source {
            guard arguments["operations"] == nil, track == nil, !builtin, !trustPlugins else {
                throw Failure("For an existing mix, omit operations, track, builtin and --trust-plugins.")
            }
            guard source.pathExtension.lowercased() == "wav",
                  try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw Failure("Use a full-mix PCM WAV file starting at tick zero.")
            }
            self.original = nil
            self.score = score
        } else {
            self.original = try original?.preparedForRender(track: track, builtin: builtin, trustPlugins: trustPlugins)
            self.score = try score.preparedForRender(track: track, builtin: builtin, trustPlugins: trustPlugins)
        }
        self.track = track
        self.source = source
        self.output = output
        self.stereo = stereo
        self.window = window
        order = arguments["order"] as? String == "ba" ? .ba : .ab
        match = arguments["unmatched"] as? Bool != true
        var info = window.metadata
        info["originalWindow"] = originalWindow?.metadata
        info["builtin"] = builtin
        info["track"] = track
        info["source"] = arguments["source"]
        info["output"] = arguments["output"]
        info["spot"] = arguments["spot"]
        metadata = info
    }

    private func audio(progress: @escaping (Int) -> Void) async throws -> ReviewAudio.Output {
        func render(_ take: Score, _ range: Range<Int>, progress: @escaping (Int) -> Void) async throws -> ReviewAudio.Take {
            do {
                return try await ReviewAudio.render(take, range: range, trackID: track, progress: progress)
            } catch let issue as PlaybackIssue {
                throw issue.failure(in: take)
            }
        }
        let first: ReviewAudio.Take
        let second: ReviewAudio.Take?
        if let original {
            first = try await render(original, originalWindow?.ticks ?? window.ticks) { progress($0 / 2) }
            progress(50)
            second = try await render(score, window.ticks) { progress(50 + $0 / 2) }
        } else if let source {
            let seconds = score.seconds(at: window.ticks.lowerBound)..<score.seconds(at: window.ticks.upperBound)
            first = try ReviewAudio.read(source, seconds: seconds)
            second = nil
        } else {
            first = try await render(score, window.ticks, progress: progress)
            second = nil
        }
        return try ReviewAudio.encode(first, proposed: second, order: order, stereo: stereo,
                                      match: match, compact: output == nil, independentWindows: originalWindow != nil)
    }

    func listen(progress: @escaping (Int) -> Void) async throws -> JSON {
        let clip = try await audio(progress: progress)
        var result = metadata
        result["stats"] = try jsonObject(clip.stats)
        if let output {
            try await Canto.writeNew(output) { temporary in
                try clip.wav.write(to: temporary, options: .withoutOverwriting)
            }
        } else {
            result["audio"] = clip.wav.base64EncodedString()
        }
        return result
    }
}
