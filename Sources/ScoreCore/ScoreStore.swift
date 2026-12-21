import Darwin
import Foundation

public enum ScoreStore {
    private struct Header: Decodable {
        var schemaVersion: Int
    }

    public static func load(_ url: URL) throws -> Score {
        guard url.isFileURL else { throw ScoreError.invalid("Choose a local project file.") }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        var score: Score
        do {
            score = try decoder.decode(Score.self, from: data)
        } catch let error as DecodingError {
            if let version = try? decoder.decode(Header.self, from: data).schemaVersion {
                try Score.checkSchema(version)
            }
            throw ScoreError.invalid("Cannot read \(url.lastPathComponent). \(description(of: error))")
        }
        try score.validate()
        score.synchronizeSpotTimes()
        return score
    }

    @discardableResult
    public static func save(_ score: Score, to url: URL, expectedRevision: Int?,
                            allowReplacement: Bool = false) throws -> Score {
        guard url.isFileURL else { throw ScoreError.invalid("Choose a local project file.") }
        try score.validate()
        let directory = url.deletingLastPathComponent()
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            if errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }

        try rejectSymbolicLink(url)
        let existing: Score?
        do {
            existing = try load(url)
        } catch CocoaError.fileReadNoSuchFile {
            existing = nil
        }
        let actual = existing?.revision
        guard expectedRevision == actual else {
            throw ScoreError.conflict(expected: expectedRevision, actual: actual)
        }
        if let existing, !allowReplacement && existing.id != score.id {
            throw ScoreError.invalid("A different project now occupies this path. Reload it or save a copy.")
        }
        guard actual != Int.max else { throw ScoreError.invalid("Revision limit reached. Save a copy.") }

        var committed = score
        committed.synchronizeSpotTimes()
        if score.schemaVersion == 5 || (existing?.id == score.id && existing?.schemaVersion == 5) ||
            score.tracks.contains(where: { $0.percussion != nil || $0.pin?.percussionMap != nil }) {
            committed.schemaVersion = 5
        } else if (existing?.id == score.id && existing?.schemaVersion == 4) || score.motifs.contains(where: { $0.intent != nil }) {
            committed.schemaVersion = 4
        } else if !score.brief.isEmpty || !score.spots.isEmpty || !score.passages.isEmpty ||
            score.motifs.contains(where: { $0.notes.isEmpty || !$0.text.isEmpty || $0.length != nil || !$0.bassNoteIDs.isEmpty }) {
            committed.schemaVersion = max(score.schemaVersion, 3)
        } else if score.tracks.contains(where: { $0.pin != nil || $0.notes.contains(where: \.requiresSchemaTwo) }) ||
            score.motifs.contains(where: { $0.notes.contains(where: \.requiresSchemaTwo) }) {
            committed.schemaVersion = max(score.schemaVersion, 2)
        }
        committed.revision = (actual ?? 0) + 1
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        var bytes = try encoder.encode(committed)
        bytes.append(10)
        try rejectSymbolicLink(url)
        try bytes.write(to: url, options: .atomic)
        return committed
    }

    private static func rejectSymbolicLink(_ url: URL) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if errno == ENOENT { return }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard info.st_mode & mode_t(S_IFMT) != mode_t(S_IFLNK) else {
            throw ScoreError.invalid("Cannot save through a symbolic link. Open the original project file or save a copy at a new path.")
        }
    }

    private static func description(of error: DecodingError) -> String {
        let context: DecodingError.Context
        switch error {
        case let .keyNotFound(key, details):
            return "Missing \(key.stringValue) in \(path(details))."
        case let .typeMismatch(_, details), let .valueNotFound(_, details), let .dataCorrupted(details):
            context = details
        @unknown default:
            return "Invalid project JSON."
        }
        return "Invalid \(path(context)). \(context.debugDescription)"
    }

    private static func path(_ context: DecodingError.Context) -> String {
        (["project"] + context.codingPath.map(\.stringValue)).joined(separator: ".")
    }
}
