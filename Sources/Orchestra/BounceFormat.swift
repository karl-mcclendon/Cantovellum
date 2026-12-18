import AVFoundation
import ScoreCore

public enum BounceFormat: String, CaseIterable, Sendable {
    case wav, aac, alac, mp3

    public var fileExtension: String {
        switch self {
        case .wav, .mp3: return rawValue
        case .aac, .alac: return "m4a"
        }
    }

    public var codec: String { self == .wav ? "pcm" : rawValue }
    public var isAvailable: Bool { self != .mp3 || MP3Encoder.installed != nil }

    public static func resolve(_ requested: BounceFormat?, for destination: URL) throws -> BounceFormat {
        let suffix = destination.pathExtension.lowercased()
        if let requested {
            guard requested.fileExtension == suffix else {
                throw ScoreError.invalid("Use a .\(requested.fileExtension) destination for \(requested.codec.uppercased()) audio.")
            }
            return requested
        }
        switch suffix {
        case "wav": return .wav
        case "m4a": return .aac
        case "mp3": return .mp3
        default: throw ScoreError.invalid("Expected a .wav, .m4a or .mp3 destination.")
        }
    }

    var recordingSettings: [String: Any] {
        var settings: [String: Any] = [AVSampleRateKey: MusicalTime.sampleRate, AVNumberOfChannelsKey: 2]
        switch self {
        case .wav, .mp3:
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = 24
            settings[AVLinearPCMIsFloatKey] = false
            settings[AVLinearPCMIsBigEndianKey] = false
        case .aac:
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            settings[AVEncoderBitRateKey] = 256_000
        case .alac:
            settings[AVFormatIDKey] = kAudioFormatAppleLossless
            settings[AVEncoderBitDepthHintKey] = 24
        }
        return settings
    }
}

struct MP3Encoder {
    private let executable: URL

    static var installed: MP3Encoder? {
        for tool in ["lame", "ffmpeg"] {
            for directory in ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "/usr/bin"] {
                let url = URL(fileURLWithPath: directory).appendingPathComponent(tool)
                if FileManager.default.isExecutableFile(atPath: url.path) { return MP3Encoder(executable: url) }
            }
        }
        return nil
    }

    static func required() throws -> MP3Encoder {
        guard let installed else {
            throw AudioFailure("MP3 export requires LAME or FFmpeg. Install one in a standard Homebrew or MacPorts location, or choose M4A or WAV.")
        }
        return installed
    }

    func encode(_ source: URL, to destination: URL) async throws {
        let process = Process()
        process.executableURL = executable
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin"]
        if executable.lastPathComponent == "lame" {
            process.arguments = ["--silent", "--cbr", "-b", "320", "-T", "--noreplaygain", source.path, destination.path]
        } else {
            process.arguments = ["-nostdin", "-n", "-i", source.path, "-c:a", "libmp3lame", "-b:a", "320k",
                                 "-write_xing", "1", destination.path]
        }
        try Task.checkCancellation()
        try process.run()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    process.waitUntilExit()
                    continuation.resume()
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
        guard process.terminationReason == .exit, process.terminationStatus == 0,
              let file = try? AVAudioFile(forReading: destination), file.length > 0,
              file.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEGLayer3 else {
            throw AudioFailure("\(executable.lastPathComponent) could not encode the MP3. Check the encoder and available disk space.")
        }
    }
}
