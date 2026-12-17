import Foundation

public enum Clef: String, CaseIterable, Codable, Sendable {
    case treble, bass, alto, tenor
}

public enum Tonality: String, CaseIterable, Codable, Sendable {
    case major, minor
}

public enum Articulation: String, CaseIterable, Codable, Sendable {
    case normal, legato, staccato, tenuto, accent, marcato, pizzicato, tremolo
}

public struct Note: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var pitch: Int
    public var start: Int
    public var duration: Int
    public var velocity: Int
    public var articulation: Articulation

    public init(id: String = UUID().uuidString, pitch: Int = 60, start: Int = 0,
                duration: Int = 480, velocity: Int = 88, articulation: Articulation = .normal) {
        self.id = id
        self.pitch = pitch
        self.start = start
        self.duration = duration
        self.velocity = velocity
        self.articulation = articulation
    }
}

public struct Control: Codable, Equatable, Sendable {
    public var tick: Int
    public var number: Int
    public var value: Int

    public init(tick: Int = 0, number: Int = 11, value: Int = 100) {
        self.tick = tick
        self.number = number
        self.value = value
    }
}

public struct Marker: Codable, Equatable, Sendable {
    public var tick: Int
    public var name: String

    public init(tick: Int = 0, name: String = "Marker") {
        self.tick = tick
        self.name = name
    }
}

public struct Motif: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var notes: [Note]

    public init(id: String = UUID().uuidString, name: String = "Motif", notes: [Note] = []) {
        self.id = id
        self.name = name
        self.notes = notes
    }
}

public struct Plugin: Codable, Equatable, Sendable {
    public var type: String
    public var subtype: String
    public var manufacturer: String
    public var name: String
    public var state: Data?
    public var bypass: Bool

    public init(type: String = "aumu", subtype: String = "samp", manufacturer: String = "appl",
                name: String = "Sampler", state: Data? = nil, bypass: Bool = false) {
        self.type = type
        self.subtype = subtype
        self.manufacturer = manufacturer
        self.name = name
        self.state = state
        self.bypass = bypass
    }
}

public struct Track: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var program: Int
    public var clef: Clef
    public var volume: Double
    public var pan: Double
    public var mute: Bool
    public var solo: Bool
    public var reverb: Double
    public var notes: [Note]
    public var controls: [Control]
    public var instrument: Plugin?
    public var effects: [Plugin]

    public init(id: String = UUID().uuidString, name: String = "Piano", program: Int = 0,
                clef: Clef = .treble, volume: Double = 0.8, pan: Double = 0,
                mute: Bool = false, solo: Bool = false, reverb: Double = 0.2,
                notes: [Note] = [], controls: [Control] = [],
                instrument: Plugin? = nil, effects: [Plugin] = []) {
        self.id = id
        self.name = name
        self.program = program
        self.clef = clef
        self.volume = volume
        self.pan = pan
        self.mute = mute
        self.solo = solo
        self.reverb = reverb
        self.notes = notes
        self.controls = controls
        self.instrument = instrument
        self.effects = effects
    }
}

public struct Score: Identifiable, Codable, Equatable, Sendable {
    public static let ppq = 480
    public var schemaVersion: Int
    public var id: String
    public var revision: Int
    public var title: String
    public var tempo: Double
    public var numerator: Int
    public var denominator: Int
    public var key: Int
    public var mode: Tonality
    public var bars: Int
    public var tracks: [Track]
    public var markers: [Marker]
    public var motifs: [Motif]
    public var loopStart: Int
    public var loopEnd: Int
    public var loopEnabled: Bool

    public init(schemaVersion: Int = 1, id: String = UUID().uuidString, revision: Int = 0,
                title: String = "Untitled", tempo: Double = 100, numerator: Int = 4,
                denominator: Int = 4, key: Int = 0, mode: Tonality = .major, bars: Int = 16, tracks: [Track] = [],
                markers: [Marker] = [], motifs: [Motif] = [], loopStart: Int = 0,
                loopEnd: Int? = nil, loopEnabled: Bool = false) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.revision = revision
        self.title = title
        self.tempo = tempo
        self.numerator = numerator
        self.denominator = denominator
        self.key = key
        self.mode = mode
        self.bars = bars
        self.tracks = tracks
        self.markers = markers
        self.motifs = motifs
        self.loopStart = loopStart
        self.loopEnd = loopEnd ?? 0
        self.loopEnabled = loopEnabled
        if loopEnd == nil { self.loopEnd = lengthTicks }
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try fields.decode(Int.self, forKey: .schemaVersion)
        id = try fields.decode(String.self, forKey: .id)
        revision = try fields.decode(Int.self, forKey: .revision)
        title = try fields.decode(String.self, forKey: .title)
        tempo = try fields.decode(Double.self, forKey: .tempo)
        numerator = try fields.decode(Int.self, forKey: .numerator)
        denominator = try fields.decode(Int.self, forKey: .denominator)
        key = try fields.decode(Int.self, forKey: .key)
        mode = try fields.decodeIfPresent(Tonality.self, forKey: .mode) ?? .major
        bars = try fields.decode(Int.self, forKey: .bars)
        tracks = try fields.decode([Track].self, forKey: .tracks)
        markers = try fields.decode([Marker].self, forKey: .markers)
        motifs = try fields.decode([Motif].self, forKey: .motifs)
        loopStart = try fields.decode(Int.self, forKey: .loopStart)
        loopEnd = try fields.decode(Int.self, forKey: .loopEnd)
        loopEnabled = try fields.decode(Bool.self, forKey: .loopEnabled)
    }

    public var ticksPerBar: Int {
        guard (1...32).contains(numerator), denominator > 0 else { return 0 }
        return Self.ppq * 4 * numerator / denominator
    }

    public var lengthTicks: Int {
        let ticks = ticksPerBar
        guard ticks > 0, bars > 0, bars <= Int.max / ticks else { return 0 }
        return ticks * bars
    }

    public func newFromEnsemble(title: String = "Untitled") -> Score {
        let parts = tracks.map { track in
            var part = track
            part.notes = []
            part.controls = []
            part.mute = false
            part.solo = false
            return part
        }
        return Score(title: title, tempo: tempo, numerator: numerator, denominator: denominator,
                     key: key, mode: mode, bars: bars, tracks: parts)
    }

    public static func empty(bars: Int = 16) -> Score {
        Score(bars: bars, tracks: [Track()])
    }
}
