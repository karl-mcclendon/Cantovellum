import Foundation

public enum ReverbSpace: String, CaseIterable, Codable, Sendable {
    case chamber, stage, symphonic, hall, grand, custom

    public var title: String {
        switch self {
        case .chamber: return "Chamber"
        case .stage: return "Stage"
        case .symphonic: return "Symphonic Hall"
        case .hall: return "Hall"
        case .grand: return "Grand Hall"
        case .custom: return "Custom"
        }
    }
}

public struct CustomImpulse: Codable, Equatable, Sendable {
    public static let sampleRate = 48_000
    public static let maxFrames = sampleRate * 12

    public let name: String
    public let samples: Data
    public let channels: Int
    private let validAudio: Bool

    private enum CodingKeys: String, CodingKey {
        case name, samples, channels
    }

    public init(name: String, samples: Data, channels: Int) {
        self.name = name
        self.samples = samples
        self.channels = channels
        validAudio = Self.checkAudio(samples, channels: channels)
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let channels = try fields.decode(Int.self, forKey: .channels)
        let encoded = try fields.decode(String.self, forKey: .samples)
        guard [1, 2, 4].contains(channels),
              encoded.utf8.count <= Self.maxFrames * channels * MemoryLayout<Float>.size / 3 * 4,
              let samples = Data(base64Encoded: encoded) else {
            throw ScoreError.invalid("Invalid embedded impulse. Use up to 12 seconds of mono, stereo or four-channel audio.")
        }
        try self.init(name: fields.decode(String.self, forKey: .name), samples: samples, channels: channels)
        try validate()
    }

    private static func checkAudio(_ samples: Data, channels: Int) -> Bool {
        guard [1, 2, 4].contains(channels), samples.count <= maxFrames * channels * MemoryLayout<Float>.size,
              samples.count.isMultiple(of: channels * MemoryLayout<Float>.size) else { return false }
        return samples.withUnsafeBytes { bytes in
            var audible = false
            for index in stride(from: 0, to: bytes.count, by: MemoryLayout<Float>.size) {
                let sample = bytes.loadUnaligned(fromByteOffset: index, as: Float.self)
                guard abs(sample) <= 1 else { return false }
                if sample != 0 { audible = true }
            }
            return audible
        }
    }

    public func validate() throws {
        guard PatchTechnique.validLabel(name), validAudio else {
            throw ScoreError.invalid("An impulse needs a name and up to 12 seconds of non-silent mono, stereo or four-channel audio with samples between −1 and 1.")
        }
    }
}

public struct AuxChannel: Identifiable, Codable, Equatable, Sendable {
    public static let limit = 8
    public static let stage = AuxChannel(id: "stage", name: "Stage", space: .stage, volume: 0.63)
    public static let hall = AuxChannel(id: "hall", name: "Hall", space: .hall, volume: 0.4)
    public static let defaults = [
        AuxChannel(id: hall.id, name: ReverbSpace.symphonic.title, space: .symphonic, volume: hall.volume)
    ]

    public var id: String
    public var name: String
    public var space: ReverbSpace? {
        didSet { if space != .custom { customImpulse = nil } }
    }
    public var customImpulse: CustomImpulse?
    public var preDelay: Double
    public var decay: Double = 1
    public var lowCut: Double = 100
    public var highCut: Double
    public var volume: Double
    public var mute = false
    public var solo = false
    public var effects: [Plugin] = []

    public init(id: String = UUID().uuidString, name: String, space: ReverbSpace? = nil, volume: Double = 1) {
        self.id = id
        self.name = name
        self.space = space
        self.volume = volume
        preDelay = space == .stage ? 8 : 25
        highCut = space == .stage ? 12_000 : 8_000
    }

    public var effectTrackID: String { "aux:" + id }

    public var effectTrack: Track { Track(id: effectTrackID, name: name, reverb: 0, effects: effects) }
}

extension Score {
    public mutating func removeAux(id: String) {
        guard let index = auxes.firstIndex(where: { $0.id == id }) else { return }
        auxes.remove(at: index)
        for i in tracks.indices { tracks[i].setSend(0, to: id) }
    }
}
