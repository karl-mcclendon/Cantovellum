import Foundation

private func validID(_ value: String) -> Bool {
    PatchTechnique.validLabel(value, limit: 128) && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
}

public struct InstrumentPalette: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var revision: Int
    public var parts: [PalettePart]

    public init(id: String = UUID().uuidString, name: String, revision: Int = 0, parts: [PalettePart] = []) {
        self.id = id
        self.name = name
        self.revision = revision
        self.parts = parts
    }

    func validate() throws {
        guard validID(id), PatchTechnique.validLabel(name), (0..<Int.max).contains(revision) else {
            throw ScoreError.invalid("Choose a valid palette ID, name and revision.")
        }
        guard !parts.isEmpty else { throw ScoreError.invalid("Add at least one part to \(name).") }
        var ids = Set<String>()
        for part in parts {
            guard validID(part.id), ids.insert(part.id.lowercased()).inserted else {
                throw ScoreError.invalid("Each part in \(name) needs a distinct, nonempty ID.")
            }
            guard PatchTechnique.validLabel(part.name) else {
                throw ScoreError.invalid("Each part in \(name) needs a valid name.")
            }
        }
    }
}

public struct PalettePart: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var instrumentID: String
    public var clef: Clef?
    public var snapshot: SoundPreset?
    public var percussion: [PercussionHit]?

    public init(id: String = UUID().uuidString, name: String, instrumentID: String,
                clef: Clef? = nil, snapshot: SoundPreset? = nil, percussion: [PercussionHit]? = nil) {
        self.id = id
        self.name = name
        self.instrumentID = instrumentID
        self.clef = clef
        self.snapshot = snapshot
        self.percussion = percussion
    }

    static let builtIns = Dictionary(uniqueKeysWithValues: Instrument.all
        .flatMap { SoundPreset.builtIns(for: $0.program) }.map { ($0.id, $0) })

    func resolve(using lookup: (String) -> SoundPreset?) throws -> SoundPreset {
        guard validID(instrumentID) else { throw ScoreError.invalid("Choose an instrument for \(name).") }
        if let snapshot {
            guard snapshot.id == instrumentID else {
                throw ScoreError.invalid("The saved instrument on \(name) does not match \(instrumentID).")
            }
            if instrumentID.lowercased().hasPrefix("builtin-") {
                guard let original = Self.builtIns[instrumentID], original.program == snapshot.program,
                      original.isDrumKit == snapshot.isDrumKit, snapshot.instrument == nil else {
                    throw ScoreError.invalid("The built-in instrument on \(name) does not match \(instrumentID).")
                }
            }
            try snapshot.validate()
            if let percussion { try snapshot.validatePercussion(percussion) }
            return snapshot
        }
        guard let instrument = Self.builtIns[instrumentID] ?? lookup(instrumentID) else {
            throw ScoreError.invalid("Instrument \(instrumentID) is missing. Choose a replacement for \(name).")
        }
        if let percussion { try instrument.validatePercussion(percussion) }
        return instrument
    }
}
