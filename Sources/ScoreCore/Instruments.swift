import Foundation

public enum Pitch {
    private static let sharpNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    private static let flatNames = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]

    package static func isBlackKey(_ pitch: Int) -> Bool {
        [1, 3, 6, 8, 10].contains(pitch % 12)
    }

    public static func name(_ midi: Int, flats: Bool = false) -> String {
        guard (0...127).contains(midi) else { return "?" }
        return (flats ? flatNames : sharpNames)[midi % 12] + String(midi / 12 - 1)
    }

    public static func parse(_ text: String) -> Int? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let midi = Int(input) { return (0...127).contains(midi) ? midi : nil }
        guard let letter = input.first, let natural = sharpNames.firstIndex(of: letter.uppercased()) else {
            return nil
        }
        var suffix = input.dropFirst()
        let accidental: Int
        switch suffix.first {
        case "𝄪", "x": accidental = 2
        case "#", "♯":
            if suffix.hasPrefix("##") || suffix.hasPrefix("♯♯") {
                suffix = suffix.dropFirst()
                accidental = 2
            } else {
                accidental = 1
            }
        case "𝄫": accidental = -2
        case "b", "♭":
            if suffix.hasPrefix("bb") || suffix.hasPrefix("♭♭") {
                suffix = suffix.dropFirst()
                accidental = -2
            } else {
                accidental = -1
            }
        default: accidental = 0
        }
        if accidental != 0 || suffix.first == "♮" { suffix = suffix.dropFirst() }
        guard let octave = Int(suffix), (-2...9).contains(octave) else { return nil }
        let midi = 12 * (octave + 1) + natural + accidental
        return (0...127).contains(midi) ? midi : nil
    }
}

public struct Instrument: Codable, Equatable, Sendable, Identifiable {
    public var program: Int
    public var name: String
    public var family: String
    public var clef: Clef
    public var id: Int { program }

    public init(program: Int = 0, name: String = "Acoustic Grand Piano",
                family: String = "Piano", clef: Clef = .treble) {
        self.program = program
        self.name = name
        self.family = family
        self.clef = clef
    }

    private static let catalog = [
        ("Piano", ["Acoustic Grand Piano", "Bright Acoustic Piano", "Electric Grand Piano",
                   "Honky-tonk Piano", "Electric Piano 1", "Electric Piano 2", "Harpsichord", "Clavinet"]),
        ("Chromatic Percussion", ["Celesta", "Glockenspiel", "Music Box", "Vibraphone",
                                  "Marimba", "Xylophone", "Tubular Bells", "Dulcimer"]),
        ("Organ", ["Drawbar Organ", "Percussive Organ", "Rock Organ", "Church Organ",
                   "Reed Organ", "Accordion", "Harmonica", "Tango Accordion"]),
        ("Guitar", ["Nylon Guitar", "Steel Guitar", "Jazz Guitar", "Clean Guitar",
                    "Muted Guitar", "Overdriven Guitar", "Distortion Guitar", "Guitar Harmonics"]),
        ("Bass", ["Acoustic Bass", "Fingered Bass", "Picked Bass", "Fretless Bass",
                  "Slap Bass 1", "Slap Bass 2", "Synth Bass 1", "Synth Bass 2"]),
        ("Strings", ["Violin", "Viola", "Cello", "Contrabass", "Tremolo Strings",
                     "Pizzicato Strings", "Orchestral Harp", "Timpani"]),
        ("Ensemble", ["String Ensemble 1", "String Ensemble 2", "Synth Strings 1", "Synth Strings 2",
                      "Choir Aahs", "Voice Oohs", "Synth Voice", "Orchestra Hit"]),
        ("Brass", ["Trumpet", "Trombone", "Tuba", "Muted Trumpet",
                   "French Horn", "Brass Section", "Synth Brass 1", "Synth Brass 2"]),
        ("Reed", ["Soprano Sax", "Alto Sax", "Tenor Sax", "Baritone Sax",
                  "Oboe", "English Horn", "Bassoon", "Clarinet"]),
        ("Pipe", ["Piccolo", "Flute", "Recorder", "Pan Flute",
                  "Blown Bottle", "Shakuhachi", "Whistle", "Ocarina"]),
        ("Synth Lead", ["Square Lead", "Sawtooth Lead", "Calliope", "Chiff Lead",
                        "Charang", "Voice Lead", "Fifths", "Bass + Lead"]),
        ("Synth Pad", ["New Age", "Warm Pad", "Polysynth", "Space Voice",
                       "Bowed Glass", "Metallic Pad", "Halo Pad", "Sweep Pad"]),
        ("Synth Effects", ["Rain", "Soundtrack", "Crystal", "Atmosphere",
                           "Brightness", "Goblins", "Echoes", "Sci-Fi"]),
        ("World", ["Sitar", "Banjo", "Shamisen", "Koto", "Kalimba", "Bagpipe", "Fiddle", "Shanai"]),
        ("Percussion", ["Tinkle Bell", "Agogo", "Steel Drums", "Woodblock",
                        "Taiko Drum", "Melodic Tom", "Synth Drum", "Reverse Cymbal"]),
        ("Sound Effects", ["Guitar Fret Noise", "Breath Noise", "Seashore", "Bird Tweet",
                           "Telephone Ring", "Helicopter", "Applause", "Gunshot"])
    ]

    public static let all: [Instrument] = catalog.enumerated().flatMap { index, row in
        row.1.enumerated().map { offset, name in
            let program = index * 8 + offset
            let clef: Clef
            switch program {
            case 41: clef = .alto
            case 32...39, 42, 43, 47, 57, 58, 70: clef = .bass
            default: clef = .treble
            }
            return Instrument(program: program, name: name, family: row.0, clef: clef)
        }
    }

    public static func lookup(_ program: Int) -> Instrument {
        all.indices.contains(program) ? all[program] : all[0]
    }

    private static let suggestedRanges: [Int: ClosedRange<Int>] = [
        40: 55...103, 41: 48...91, 42: 36...84, 43: 28...67, 46: 24...103, 47: 38...57,
        56: 52...82, 57: 40...72, 58: 28...65, 59: 52...82, 60: 34...77,
        64: 56...88, 65: 49...81, 66: 44...76, 67: 36...69, 68: 58...91, 69: 52...81,
        70: 34...75, 71: 50...94, 72: 74...108, 73: 60...96
    ]

    public var suggestedRange: ClosedRange<Int>? { Self.suggestedRanges[program] }

    public static func find(_ query: String) -> Instrument? {
        let text = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let program = Int(text) { return all.indices.contains(program) ? all[program] : nil }
        let aliases = ["piano": 0, "bass": 32, "doublebass": 43, "violoncello": 42,
                       "strings": 48, "horn": 60, "harp": 46, "choir": 52]
        let key = text.filter { $0.isLetter || $0.isNumber }
        guard !key.isEmpty else { return nil }
        if let program = aliases[key] { return all[program] }
        return all.first {
            $0.name.lowercased().filter { $0.isLetter || $0.isNumber } == key
        }
    }
}
