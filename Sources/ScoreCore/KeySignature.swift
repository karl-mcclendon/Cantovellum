public struct KeySignature: Equatable, Sendable {
    public let fifths: Int
    public let mode: Tonality

    private static let natural = [0, 2, 4, 5, 7, 9, 11]
    private static let sharpRank = [2, 4, 6, 1, 3, 5, 7]
    private static let letters = ["C", "D", "E", "F", "G", "A", "B"]

    public init(_ fifths: Int, mode: Tonality = .major) {
        self.fifths = min(7, max(-7, fifths))
        self.mode = mode
    }

    private func letter(_ step: Int) -> Int { (step % 7 + 7) % 7 }

    public func alteration(_ step: Int) -> Int {
        let rank = Self.sharpRank[letter(step)]
        if fifths >= rank { return 1 }
        if fifths <= rank - 8 { return -1 }
        return 0
    }

    public func naturalPitch(_ step: Int) -> Int {
        let index = letter(step)
        return (1 + (step - index) / 7) * 12 + Self.natural[index]
    }

    public func pitch(_ step: Int) -> Int { naturalPitch(step) + alteration(step) }

    public func step(_ midi: Int) -> Int {
        let base = (midi / 12 - 1) * 7
        let leadingTone = letter(4 * fifths + 4)
        var result = base
        var best = Int.max
        for step in (base - 1)...(base + 7) {
            let offset = midi - naturalPitch(step)
            let keyOffset = alteration(step)
            if mode == .minor, letter(step) == leadingTone, offset == keyOffset + 1 { return step }
            guard abs(offset) <= 1 else { continue }
            let cost = 4 * abs(offset - keyOffset) + abs(offset) + (offset == (fifths < 0 ? 1 : -1) ? 1 : 0)
            if cost < best {
                best = cost
                result = step
            }
        }
        return result
    }

    public func spelling(_ midi: Int) -> (letter: String, alteration: Int, octave: Int) {
        let position = step(midi)
        let index = letter(position)
        return (Self.letters[index], midi - naturalPitch(position), (position - index) / 7)
    }

    public func name(_ midi: Int, unicode: Bool = true) -> String {
        guard (0...127).contains(midi) else { return "?" }
        let note = spelling(midi)
        let signs = unicode ? ["♭", "", "♯", "𝄪"] : ["b", "", "#", "##"]
        return note.letter + signs[1 + note.alteration] + String(note.octave)
    }
}

extension Score {
    public var keySignature: KeySignature { KeySignature(key, mode: mode) }
    public func pitchName(_ midi: Int) -> String { keySignature.name(midi, unicode: false) }
}
