import Foundation
import ScoreCore

public enum InterchangeIO {
    public static func read(_ url: URL) throws -> Score {
        let filename = url.deletingPathExtension().lastPathComponent
        let score: Score
        switch url.pathExtension.lowercased() {
        case "mid", "midi":
            score = try MIDI.read(Data(contentsOf: url), title: filename)
        case "musicxml", "xml":
            score = try MusicXML.read(Data(contentsOf: url), title: filename)
        default:
            throw unsupported
        }
        try score.validate()
        return score
    }

    public static func write(_ score: Score, to url: URL) throws {
        try score.validate()
        let data: Data
        switch url.pathExtension.lowercased() {
        case "mid", "midi":
            data = try MIDI.write(score)
        case "musicxml", "xml":
            data = try MusicXML.write(score)
        default:
            throw unsupported
        }
        try data.write(to: url, options: .atomic)
    }

    private static let unsupported = ScoreError.invalid("Choose a .mid, .midi, .musicxml or .xml file.")
}

enum MusicXML {}

enum MIDI {}

extension Score {
    mutating func finishImport(end: Int) throws {
        guard ticksPerBar > 0 else { throw ScoreError.invalid("Unsupported time signature.") }
        let extent = max(end, markers.map(\.tick).max() ?? 0)
        bars = max(1, (extent + ticksPerBar - 1) / ticksPerBar)
        loopEnd = lengthTicks
    }
}
