import Darwin
import Foundation

public struct SoundLibrary: Sendable {
    private struct Catalog: Codable, Equatable, Sendable {
        var schemaVersion = 1
        var revision = 0
        var sounds: [SoundPreset] = []
        var defaults: [Int: String] = [:]
        var palettes: [InstrumentPalette]?

        private static let reserved = Set(["builtin", "default", SoundPreset.drumKit.name.lowercased()] + Instrument.all.map {
            SoundPreset.builtIn(program: $0.program).name.lowercased()
        })

        func validate() throws {
            guard (1...3).contains(schemaVersion), (0..<Int.max).contains(revision) else {
                throw ScoreError.invalid("Unsupported sound library version.")
            }
            var ids = Set<String>()
            var instruments = [String: SoundPreset]()
            var names = [Int: Set<String>]()
            for sound in sounds {
                let key = sound.id.lowercased()
                guard sound.revision > 0, key == key.trimmingCharacters(in: .whitespacesAndNewlines),
                      !Self.reserved.contains(key), !key.hasPrefix("builtin-"), !key.hasPrefix("local-"),
                      ids.insert(key).inserted else {
                    throw ScoreError.invalid("Invalid or duplicate sound ID in the library.")
                }
                instruments[sound.id] = sound
            }
            for sound in sounds {
                try sound.validate()
                let label = sound.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !Self.reserved.contains(label), !ids.contains(label), !label.hasPrefix("builtin-"),
                      !label.hasPrefix("local-") else {
                    throw ScoreError.invalid("This sound name is reserved. Choose a different name.")
                }
                guard names[sound.program, default: []].insert(label).inserted else {
                    throw ScoreError.invalid("Choose a unique sound name for \(Instrument.lookup(sound.program).name).")
                }
            }
            for (program, id) in defaults {
                if program == DrumKit.program && id == SoundPreset.drumKit.id { continue }
                guard let sound = instruments[id], sound.program == program else {
                    throw ScoreError.invalid("The default sound for program \(program) is missing or incompatible.")
                }
                try sound.requireCapturedPatch()
            }
            var paletteIDs = Set<String>()
            var paletteNames = [String: String]()
            for palette in palettes ?? [] {
                try palette.validate()
                guard palette.revision > 0, paletteIDs.insert(palette.id.lowercased()).inserted else {
                    throw ScoreError.invalid("Invalid palette revision or duplicate palette ID.")
                }
                let label = palette.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard paletteNames.updateValue(palette.id.lowercased(), forKey: label) == nil else {
                    throw ScoreError.invalid("A palette named \(palette.name) already exists.")
                }
                for part in palette.parts {
                    let preset = try part.resolve { instruments[$0] }
                    try preset.requireCapturedPatch()
                }
            }
            for (name, id) in paletteNames where name != id && paletteIDs.contains(name) {
                throw ScoreError.invalid("The palette name \(name) matches another palette’s ID.")
            }
        }
    }

    public static var defaultURL: URL {
        if let path = ProcessInfo.processInfo.environment["CANTOVELLUM_SOUND_LIBRARY"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Cantovellum", isDirectory: true)
            .appendingPathComponent("Sounds.json")
    }

    private static let fileLimit = 256 * 1024 * 1024
    public let url: URL
    private var catalog = Catalog()
    public var sounds: [SoundPreset] { catalog.sounds }
    public var palettes: [InstrumentPalette] { catalog.palettes ?? [] }
    public var revision: Int { catalog.revision }

    public init(url: URL = Self.defaultURL) {
        self.url = url
    }

    public func sounds(for program: Int) -> [SoundPreset] {
        sounds.filter { $0.program == program }
    }

    public func defaultSound(for program: Int) -> SoundPreset {
        if program == DrumKit.program, catalog.defaults[program] == SoundPreset.drumKit.id { return .drumKit }
        guard let id = catalog.defaults[program], let sound = sounds.first(where: { $0.id == id })
        else { return .builtIn(program: program) }
        return sound
    }

    public static func load(from url: URL = Self.defaultURL) throws -> Self {
        guard url.isFileURL else { throw ScoreError.invalid("Choose a local sound library.") }
        var library = Self(url: url)
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        if descriptor < 0 {
            if errno == ENOENT { return library }
            if errno == ELOOP { throw ScoreError.invalid("Open the original sound library, not a symbolic link.") }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_size > 0, info.st_size <= fileLimit else {
            throw ScoreError.invalid("Choose a nonempty sound library file up to 256 MB.")
        }
        let data = try file.read(upToCount: Int(info.st_size)) ?? Data()
        do {
            library.catalog = try JSONDecoder().decode(Catalog.self, from: data)
        } catch {
            throw ScoreError.invalid("Cannot read the sound library at \(url.path). Restore a valid library file.")
        }
        try library.catalog.validate()
        return library
    }

    @discardableResult
    public mutating func save(_ preset: SoundPreset, makeDefault: Bool = false) throws -> SoundPreset {
        try preset.validate()
        var sound = preset
        sound.clearLocalEdits()
        sound.name = sound.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if sound.revision == 0, sound.id.hasPrefix("builtin-") || sound.id.hasPrefix("local-") {
            sound.id = UUID().uuidString
        }
        var update = catalog
        let index = update.sounds.firstIndex { $0.id == sound.id }
        let label = sound.name.lowercased()
        if index.map({ update.sounds[$0].name.lowercased() }) != label,
           update.sounds.contains(where: { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == label }) {
            throw ScoreError.invalid("An instrument named \(sound.name) already exists.")
        }
        if let i = index {
            let previous = update.sounds[i]
            guard previous.revision == sound.revision else {
                throw ScoreError.invalid("This sound changed in the library. Reload it or save a new sound.")
            }
            if previous.program != sound.program, update.defaults[previous.program] == sound.id {
                update.defaults[previous.program] = nil
            }
            sound.revision += 1
            update.sounds[i] = sound
            if var palettes = update.palettes {
                for index in palettes.indices {
                    var palette = palettes[index]
                    for p in palette.parts.indices {
                        let row = palette.parts[p]
                        guard row.instrumentID == sound.id, row.snapshot == nil, let hits = row.percussion else { continue }
                        do {
                            palette.parts[p].percussion = try sound.remapPercussion(hits)
                        } catch {
                            throw ScoreError.invalid("\(palette.name) uses \(row.name). \(error.localizedDescription)")
                        }
                    }
                    if palette != palettes[index] {
                        palette.revision += 1
                        palettes[index] = palette
                    }
                }
                update.palettes = palettes
            }
        } else {
            guard sound.revision == 0 else {
                throw ScoreError.invalid("This sound is no longer in the library. Save it as a new sound.")
            }
            sound.revision = 1
            update.sounds.append(sound)
        }
        if makeDefault { update.defaults[sound.program] = sound.id }
        try commit(update)
        return sound
    }

    public mutating func setDefault(_ sound: SoundPreset) throws {
        var update = catalog
        if sound == .builtIn(program: sound.program) {
            update.defaults[sound.program] = nil
        } else {
            guard sound == .drumKit || sounds.contains(sound) else {
                throw ScoreError.invalid("Save changes to this sound before making it the default.")
            }
            update.defaults[sound.program] = sound.id
        }
        try commit(update)
    }

    public mutating func remove(_ sound: SoundPreset) throws {
        guard let index = sounds.firstIndex(of: sound) else {
            throw ScoreError.invalid("Select the current library version of this sound to remove it.")
        }
        if let palette = palettes.first(where: { palette in
            palette.parts.contains { $0.instrumentID == sound.id && $0.snapshot == nil }
        }) {
            throw ScoreError.invalid("Replace or remove \(sound.name) in the \(palette.name) palette before deleting it.")
        }
        var update = catalog
        update.sounds.remove(at: index)
        if update.defaults[sound.program] == sound.id { update.defaults[sound.program] = nil }
        try commit(update)
    }

    @discardableResult
    public mutating func savePalette(_ palette: InstrumentPalette) throws -> InstrumentPalette {
        var entry = palette
        entry.name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var entries = palettes
        if let i = entries.firstIndex(where: { $0.id == entry.id }) {
            guard entries[i].revision == entry.revision else {
                throw ScoreError.invalid("This palette changed in the library. Reload it or save a new palette.")
            }
            entry.revision += 1
            entries[i] = entry
        } else {
            guard entry.revision == 0 else {
                throw ScoreError.invalid("This palette is no longer in the library. Save it as a new palette.")
            }
            entry.revision = 1
            entries.append(entry)
        }
        var update = catalog
        update.palettes = entries
        try commit(update)
        return entry
    }

    public mutating func removePalette(_ palette: InstrumentPalette) throws {
        var entries = palettes
        guard let index = entries.firstIndex(of: palette) else {
            throw ScoreError.invalid("Select the current library version of this palette to remove it.")
        }
        entries.remove(at: index)
        var update = catalog
        update.palettes = entries
        try commit(update)
    }

    public func resolve(_ part: PalettePart) throws -> SoundPreset {
        try part.resolve { id in sounds.first { $0.id == id } }
    }

    public func palette(name: String, tracks: [Track]) -> InstrumentPalette {
        let parts = tracks.map { track in
            let assigned = track.currentSound
            let current = PalettePart.builtIns[assigned.id] ?? sounds.first { $0.id == assigned.id }
            return PalettePart(name: track.name, instrumentID: assigned.id, clef: track.clef,
                               snapshot: current == assigned ? nil : assigned, percussion: track.percussion)
        }
        return InstrumentPalette(name: name, parts: parts)
    }

    public func tracks(for palette: InstrumentPalette) throws -> [Track] {
        try palette.validate()
        return try palette.parts.map { part in
            let preset = try resolve(part)
            try preset.requireCapturedPatch()
            var track = try preset.makeTrack(name: part.name, clef: part.clef)
            track.percussion = part.percussion
            return track
        }
    }

    private mutating func commit(_ update: Catalog) throws {
        guard url.isFileURL else { throw ScoreError.invalid("Choose a local sound library.") }
        var next = update
        if next.schemaVersion == 3 || next.sounds.contains(where: { $0.percussionMap != nil }) ||
            next.palettes?.contains(where: { palette in
                palette.parts.contains { $0.percussion != nil || $0.snapshot?.percussionMap != nil }
            }) == true {
            next.schemaVersion = 3
        } else if next.palettes != nil || next.sounds.contains(where: \.hasInstrumentMetadata) {
            next.schemaVersion = 2
        }
        next.revision += 1
        try next.validate()
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let directory = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard directory >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(directory) }
        while flock(directory, LOCK_EX) != 0 {
            if errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        guard try Self.load(from: url).catalog == catalog else {
            throw ScoreError.invalid("The sound library changed on disk. Reload it before saving.")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(next)
        guard data.count <= Self.fileLimit else { throw ScoreError.invalid("The sound library exceeds 256 MB.") }
        try data.write(to: url, options: .atomic)
        catalog = next
    }
}
