import Foundation

public enum Clef: String, CaseIterable, Codable, Sendable {
    case treble, bass, alto, tenor
}

public enum Tonality: String, CaseIterable, Codable, Sendable {
    case major, minor
}

public enum PlayingDirection: String, CaseIterable, Codable, Sendable {
    case pizzicato, arco
}

public struct Note: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var pitch: Int {
        didSet { if pitch != oldValue { spelling = nil } }
    }
    public var start: Int
    public var duration: Int
    public var velocity: Int
    public var playbackTechnique: String? {
        didSet {
            if oldValue != playbackTechnique || playbackTechnique == nil { playbackTechniqueName = nil }
        }
    }
    public private(set) var playbackTechniqueName: String?

    public mutating func setPlaybackTechnique(_ item: PatchTechnique?) {
        playbackTechnique = item?.id
        playbackTechniqueName = item?.name
    }

    public var articulation: Articulation {
        didSet { if oldValue != articulation { additionalMarks = nil } }
    }
    public var spelling: String?
    public var direction: PlayingDirection?
    public var slurStart: Bool
    public var slurEnd: Bool
    public var tieToNext: Bool
    private var additionalMarks: [Articulation]?

    public var marks: [Articulation] {
        get { (articulation == .normal ? [] : [articulation]) + (additionalMarks ?? []) }
        set {
            var seen: Set<Articulation> = [.normal]
            let unique = newValue.filter { seen.insert($0).inserted }
            articulation = unique.first ?? .normal
            additionalMarks = unique.count > 1 ? Array(unique.dropFirst()) : nil
        }
    }

    public init(id: String = UUID().uuidString, pitch: Int = 60, start: Int = 0,
                duration: Int = 480, velocity: Int = 88, articulation: Articulation = .normal,
                spelling: String? = nil, slurStart: Bool = false, slurEnd: Bool = false,
                tieToNext: Bool = false, direction: PlayingDirection? = nil, playbackTechnique: String? = nil,
                playbackTechniqueName: String? = nil) {
        self.id = id
        self.pitch = pitch
        self.start = start
        self.duration = duration
        self.velocity = velocity
        self.playbackTechnique = playbackTechnique
        self.playbackTechniqueName = playbackTechnique == nil ? nil : playbackTechniqueName
        self.articulation = articulation
        self.spelling = spelling
        self.slurStart = slurStart
        self.slurEnd = slurEnd
        self.tieToNext = tieToNext
        self.direction = direction
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        pitch = try fields.decode(Int.self, forKey: .pitch)
        start = try fields.decode(Int.self, forKey: .start)
        duration = try fields.decode(Int.self, forKey: .duration)
        velocity = try fields.decode(Int.self, forKey: .velocity)
        playbackTechnique = try fields.decodeIfPresent(String.self, forKey: .playbackTechnique)
        playbackTechniqueName = try fields.decodeIfPresent(String.self, forKey: .playbackTechniqueName)
        articulation = try fields.decode(Articulation.self, forKey: .articulation)
        spelling = try fields.decodeIfPresent(String.self, forKey: .spelling)
        direction = try fields.decodeIfPresent(PlayingDirection.self, forKey: .direction)
        slurStart = try fields.decodeIfPresent(Bool.self, forKey: .slurStart) ?? false
        slurEnd = try fields.decodeIfPresent(Bool.self, forKey: .slurEnd) ?? false
        tieToNext = try fields.decodeIfPresent(Bool.self, forKey: .tieToNext) ?? false
        additionalMarks = try fields.decodeIfPresent([Articulation].self, forKey: .additionalMarks)
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(id, forKey: .id)
        try fields.encode(pitch, forKey: .pitch)
        try fields.encode(start, forKey: .start)
        try fields.encode(duration, forKey: .duration)
        try fields.encode(velocity, forKey: .velocity)
        try fields.encodeIfPresent(playbackTechnique, forKey: .playbackTechnique)
        try fields.encodeIfPresent(playbackTechniqueName, forKey: .playbackTechniqueName)
        try fields.encode(articulation, forKey: .articulation)
        try fields.encodeIfPresent(additionalMarks, forKey: .additionalMarks)
        try fields.encodeIfPresent(spelling, forKey: .spelling)
        try fields.encodeIfPresent(direction, forKey: .direction)
        if slurStart { try fields.encode(true, forKey: .slurStart) }
        if slurEnd { try fields.encode(true, forKey: .slurEnd) }
        if tieToNext { try fields.encode(true, forKey: .tieToNext) }
    }

    private enum CodingKeys: String, CodingKey {
        case id, pitch, start, duration, velocity, articulation, additionalMarks, spelling, direction
        case slurStart, slurEnd, tieToNext, playbackTechnique, playbackTechniqueName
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
    public var text: String
    public var length: Int?
    public var bassNoteIDs: [String]
    public var intent: SketchIntent?

    public init(id: String = UUID().uuidString, name: String = "Motif", notes: [Note] = [],
                text: String = "", length: Int? = nil, bassNoteIDs: [String] = [], intent: SketchIntent? = nil) {
        self.id = id
        self.name = name
        self.notes = notes
        self.text = text
        self.length = length
        self.bassNoteIDs = bassNoteIDs
        self.intent = intent
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        name = try fields.decode(String.self, forKey: .name)
        notes = try fields.decode([Note].self, forKey: .notes)
        text = try fields.decodeIfPresent(String.self, forKey: .text) ?? ""
        length = try fields.decodeIfPresent(Int.self, forKey: .length)
        bassNoteIDs = try fields.decodeIfPresent([String].self, forKey: .bassNoteIDs) ?? []
        intent = try fields.decodeIfPresent(SketchIntent.self, forKey: .intent)
    }

    public var durationTicks: Int { length ?? lastNoteEnd }

    package var lastNoteEnd: Int {
        notes.reduce(0) { longest, note in
            let (end, overflow) = note.start.addingReportingOverflow(note.duration)
            return max(longest, overflow ? Int.max : end)
        }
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
    public var program: Int {
        willSet { if newValue != program { retainPlaybackTechniqueNames() } }
        didSet { if oldValue != program { pin = nil } }
    }
    public var clef: Clef
    public var percussion: [PercussionHit]?
    public var volume: Double
    public var pan: Double
    public var mute: Bool
    public var solo: Bool
    public var reverb: Double
    var additionalSends: [String: Double]?

    public var sends: [String: Double] {
        get {
            var levels = additionalSends ?? [:]
            if reverb != 0 { levels[AuxChannel.hall.id] = reverb }
            return levels
        }
        set {
            var levels = newValue
            reverb = levels.removeValue(forKey: AuxChannel.hall.id) ?? 0
            additionalSends = levels.isEmpty ? nil : levels
        }
    }

    public func send(to id: String) -> Double {
        id == AuxChannel.hall.id ? reverb : additionalSends?[id] ?? 0
    }

    public mutating func setSend(_ value: Double, to id: String) {
        sends[id] = value == 0 ? nil : value
    }

    package mutating func restrictSends(to auxes: [AuxChannel]) {
        sends = sends.filter { id, _ in auxes.contains { $0.id == id } }
    }

    public var notes: [Note]
    public var controls: [Control]
    public var instrument: Plugin? {
        willSet { if newValue != instrument { retainPlaybackTechniqueNames() } }
        didSet {
            guard pin != nil else { return }
            guard oldValue?.type == instrument?.type, oldValue?.subtype == instrument?.subtype,
                  oldValue?.manufacturer == instrument?.manufacturer else {
                pin = nil
                return
            }
            if oldValue?.state != instrument?.state {
                pin?.patchStateChanged(from: oldValue, to: instrument)
            }
        }
    }
    public var effects: [Plugin]
    var pin: SoundPreset?

    private enum CodingKeys: String, CodingKey {
        case id, name, program, clef, percussion, volume, pan, mute, solo, reverb, notes, controls, instrument, effects
        case additionalSends = "sends"
        case pin = "sound"
    }

    public init(id: String = UUID().uuidString, name: String = "Piano", program: Int = 0,
                clef: Clef = .treble, volume: Double = 0.8, pan: Double = 0,
                mute: Bool = false, solo: Bool = false, reverb: Double = 0.2,
                notes: [Note] = [], controls: [Control] = [],
                instrument: Plugin? = nil, effects: [Plugin] = [], sends: [String: Double]? = nil) {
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
        if let sends { self.sends = sends }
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
    public var auxes: [AuxChannel]
    public var markers: [Marker]
    public var motifs: [Motif]
    public var brief: String
    public var spots: [Spot]
    public var passages: [Passage]
    public var loopStart: Int
    public var loopEnd: Int
    public var loopEnabled: Bool
    public var loopIntro: Bool

    public init(schemaVersion: Int = 1, id: String = UUID().uuidString, revision: Int = 0,
                title: String = "Untitled", tempo: Double = 100, numerator: Int = 4,
                denominator: Int = 4, key: Int = 0, mode: Tonality = .major, bars: Int = 16, tracks: [Track] = [],
                auxes: [AuxChannel] = AuxChannel.defaults, markers: [Marker] = [], motifs: [Motif] = [], loopStart: Int = 0,
                loopEnd: Int? = nil, loopEnabled: Bool = false, loopIntro: Bool = false,
                brief: String = "", spots: [Spot] = [], passages: [Passage] = []) {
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
        self.auxes = auxes
        self.markers = markers
        self.motifs = motifs
        self.brief = brief
        self.spots = spots
        self.passages = passages
        self.loopStart = loopStart
        self.loopEnd = loopEnd ?? 0
        self.loopEnabled = loopEnabled
        self.loopIntro = loopIntro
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
        auxes = try fields.decodeIfPresent([AuxChannel].self, forKey: .auxes) ?? AuxChannel.defaults
        markers = try fields.decode([Marker].self, forKey: .markers)
        motifs = try fields.decode([Motif].self, forKey: .motifs)
        brief = try fields.decodeIfPresent(String.self, forKey: .brief) ?? ""
        spots = try fields.decodeIfPresent([Spot].self, forKey: .spots) ?? []
        passages = try fields.decodeIfPresent([Passage].self, forKey: .passages) ?? []
        loopStart = try fields.decode(Int.self, forKey: .loopStart)
        loopEnd = try fields.decode(Int.self, forKey: .loopEnd)
        loopEnabled = try fields.decode(Bool.self, forKey: .loopEnabled)
        loopIntro = try fields.decodeIfPresent(Bool.self, forKey: .loopIntro) ?? false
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
        var returns = auxes
        for i in returns.indices {
            returns[i].mute = false
            returns[i].solo = false
        }
        return Score(title: title, tempo: tempo, numerator: numerator, denominator: denominator,
                     key: key, mode: mode, bars: bars, tracks: parts, auxes: returns)
    }

    public static func empty(bars: Int = 16) -> Score {
        Score(bars: bars, tracks: [Track()])
    }
}
