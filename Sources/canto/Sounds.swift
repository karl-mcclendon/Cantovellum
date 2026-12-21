import Foundation
import ScoreCore
import Orchestra

final class SoundLookup {
    private let url: URL
    private lazy var snapshot = Result { try SoundLibrary.load(from: url) }
    var library: SoundLibrary { get throws { try snapshot.get() } }

    init(url: URL) { self.url = url }

    static func isSpecial(_ name: String) -> Bool {
        ["default", "builtin"].contains(name.lowercased())
    }

    func resolve(_ name: String, program: Int?, revision: Int? = nil, idOnly: Bool = false) throws -> SoundPreset {
        let choice: SoundPreset
        if !idOnly, Self.isSpecial(name) {
            guard let program else { throw Failure("Provide program when choosing \(name), e.g. Flute.") }
            choice = name.lowercased() == "builtin" ? .builtIn(program: program) : try library.defaultSound(for: program)
        } else if !idOnly, let builtIn = Instrument.all.lazy.flatMap({ SoundPreset.builtIns(for: $0.program) })
                    .first(where: { $0.id == name || $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            choice = builtIn
        } else if let exact = try library.sounds.first(where: { $0.id == name }) {
            choice = exact
        } else {
            let matches = try library.sounds.filter { !idOnly && $0.name.caseInsensitiveCompare(name) == .orderedSame }
            if let match = matches.first(where: { $0.program == program }) ?? matches.first {
                guard program != nil || matches.count == 1 else {
                    throw Failure("Multiple instruments named \(name). Use the instrument ID.", details: ["ids": matches.map(\.id)])
                }
                choice = match
            } else if !idOnly, let builtIn = Instrument.find(name) {
                choice = .builtIn(program: builtIn.program)
            } else {
                throw Failure("Unknown instrument \(name). Use instruments --search to find the ID in this library.",
                              code: "not_found")
            }
        }
        if let program, program != choice.program {
            throw Failure("\(choice.name) is for \(Instrument.lookup(choice.program).name). Choose a \(Instrument.lookup(program).name) sound.")
        }
        if let revision, choice.revision != revision {
            throw Failure("Instrument version changed. Inspect \(choice.id) in this same library before retrying.", code: "conflict",
                          details: ["sound": choice.id, "expected": revision, "actual": choice.revision])
        }
        return choice
    }
}

extension SoundPreset {
    var sourceStatus: String {
        instrument.map { AUHost.isRegistered($0) ? "available" : "missing" } ?? "builtin"
    }

    var fallbackName: String {
        isBBCDrumKit ? SoundPreset.drumKit.writtenInstrument.name : writtenInstrument.name
    }

    private func techniqueDetails() throws -> [JSON] {
        let items = techniques
        guard !items.isEmpty else { return [] }
        var links = [String: [String]]()
        for mark in Articulation.allCases {
            let row = mapping(for: mark)
            if let technique = items.first(where: { $0.matches(row) }) {
                links[technique.id, default: []].append(mark.rawValue)
            }
        }
        let reset = techniqueReset.trigger
        return try items.map { item in
            var result: JSON = ["id": item.id, "name": item.name, "trigger": try jsonObject(item.trigger),
                                "playable": canPlay(item.trigger, reset: reset), "written": links[item.id] ?? []]
            result["suggestedMark"] = item.suggestedMark?.rawValue
            if hasPercussionRanges, let playable = percussionPitches(for: item.trigger) {
                result["playablePitches"] = playable.sorted()
            }
            return result
        }
    }

    var summary: JSON {
        var result: JSON = ["id": id, "name": name, "revision": revision, "program": program,
                            "writtenInstrument": hasInstrumentMetadata ? suggestedPartName : writtenInstrument.name,
                            "source": instrument?.name ?? "General MIDI", "sourceID": instrument?.sourceID ?? "builtin",
                            "sourceStatus": sourceStatus,
                            "needsPatchCapture": needsPatchCapture,
                            "fallback": fallbackName,
                            "partName": suggestedPartName, "clef": suggestedClef.rawValue]
        result["family"] = family
        result["collection"] = collection
        let hitCount = percussionHits.count
        if hitCount > 0 { result["hitCount"] = hitCount }
        result["scope"] = Self.builtIns(for: program).contains(self) ? "builtin" : (revision == 0 ? "local" : "pinned")
        if isDrumKit { result["percussionBank"] = true }
        if let localMarks, !localMarks.isEmpty { result["localMarks"] = localMarks.map(\.rawValue) }
        if localPatch == true { result["localPatch"] = true }
        if !patch.isEmpty { result["patch"] = patch }
        if let instrument {
            result["hasState"] = instrument.state != nil
            result["bypass"] = instrument.bypass
        }
        return result
    }

    func playbackDetails(using lookup: SoundLookup, plan: [NotePlayback], staffSound: SoundPreset? = nil) throws -> JSON {
        var result = summary
        result["techniques"] = try techniqueDetails()
        result["firstFreeKeyswitch"] = firstFreeKeyswitch
        result["hasCustomTechniques"] = hasCustomTechniques
        result["canRevertTechniques"] = canRevertTechniques
        if revision > 0 {
            if let library = try? lookup.library {
                if let latest = library.sounds.first(where: { $0.id == id }) {
                    result["libraryRevision"] = latest.revision
                    result["techniquesChanged"] = latest.techniques != techniques
                    result["changedMappings"] = Articulation.allCases.filter {
                        latest.mapping(for: $0) != mapping(for: $0)
                    }.map(\.rawValue)
                    if latest.revision == revision {
                        result["libraryStatus"] = latest == self ? "current" : "modified"
                    } else {
                        result["libraryStatus"] = "differentVersion"
                    }
                } else {
                    result["libraryStatus"] = "missing"
                }
            } else {
                result["libraryStatus"] = "unavailable"
            }
        }
        let configured = Set(mappings.map(\.written))
        var used = Set<Articulation>()
        for note in plan {
            used.formUnion(note.marks)
            for row in note.mappings { used.insert(row.written) }
        }
        result["mappings"] = try Articulation.allCases.compactMap { mark -> JSON? in
            let saved = mapping(for: mark)
            let automatic = !configured.contains(mark) && saved.trigger.sendsMIDI
            guard mark.isLegacy || automatic || configured.contains(mark) || used.contains(mark) else { return nil }
            let effective = (staffSound ?? self).effectiveMapping(for: mark)
            return ["written": mark.rawValue, "automatic": automatic, "configured": try jsonObject(saved),
                    "effective": try jsonObject(effective), "substituted": effective != saved]
        }
        return result
    }

    func inspection(in library: SoundLibrary, detailed: Bool, full: Bool = true) throws -> JSON {
        var result = summary
        if revision > 0 { result["scope"] = "library" }
        result["default"] = library.defaultSound(for: program).id == id
        if detailed {
            if !percussionHits.isEmpty { result["drumHits"] = percussionHits.map(\.details) }
            result["techniques"] = try techniqueDetails()
            result["firstFreeKeyswitch"] = firstFreeKeyswitch
            result["hasCustomTechniques"] = hasCustomTechniques
            let labels = Set(mappings.map(\.written))
            let rows = Articulation.allCases.map { mapping(for: $0) }.filter {
                full || $0.written == .normal || labels.contains($0.written) || $0.trigger.sendsMIDI
            }
            result["mappings"] = try jsonObject(rows)
            if !full { result["omittedMappings"] = Articulation.allCases.count - rows.count }
            if let instrument { result["instrument"] = Canto.component(instrument) }
        }
        return result
    }
}

extension Track {
    var partSummary: JSON {
        let preset = currentSound
        var sound = preset.summary
        if percussion != nil { sound["fallback"] = "Drum Kit" }
        let written = preset.hasInstrumentMetadata ? preset.partName ?? name : preset.writtenInstrument.name
        var part: JSON = ["id": id, "name": name, "clef": clef.rawValue, "program": program,
                          "writtenInstrument": percussion == nil ? written : name,
                          "sound": sound, "sends": sends]
        part.includeStaff(percussion)
        return part
    }

    mutating func editSound(_ operation: String, _ args: JSON, sounds: SoundLookup) throws -> JSON {
        var preset = currentSound
        var row: ArticulationMapping?
        switch operation {
        case "sound.apply", "instrument.apply":
            let key = operation == "sound.apply" ? "sound" : "instrument"
            let name: String = try args.required(key)
            let expected = SoundLookup.isSpecial(name) ? program : nil
            let choice = try sounds.resolve(name, program: expected, revision: args[key + "Revision"] as? Int)
            try choice.requireCapturedPatch()
            let previous = percussion
            if notes.isEmpty, args["hits"] != nil { percussion = nil }
            try assignInstrument(choice)
            try selectHits(args, previous: previous)
            return partSummary
        case "sound.template":
            guard let value = SoundTemplate(rawValue: try args.required("template")) else { throw Failure("Unknown template") }
            guard value == .builtIn || program == 73 || preset.hasInstrumentMetadata else {
                throw Failure("Choose a Flute track for this template.")
            }
            preset.applyTemplate(value)
        case "sound.technique.set":
            let trigger: JSON = try args.required("trigger")
            let item = try PatchTechnique(id: args.required("id"), name: args.required("name"), trigger: trigger.soundTrigger())
            do { try preset.upsertTechnique(item) }
            catch {
                guard item.trigger.sendsMIDI, let owner = preset.techniques.first(where: {
                    $0.id != item.id && item.trigger.selects($0.trigger)
                }) else { throw error }
                var details: JSON = ["ownerID": owner.id, "ownerName": owner.name, "track": id,
                                     "techniqueId": item.id, "path": "trigger"]
                if item.trigger.kind == .keyswitch { details["firstFreeKeyswitch"] = preset.firstFreeKeyswitch }
                throw Failure(error.localizedDescription, details: details)
            }
        case "sound.technique.remove":
            try preset.removeTechnique(id: args.required("id"), checkMappings: false)
        case "sound.technique.reset":
            preset.revertTechniques()
        case "sound.map.reset":
            guard preset.revision > 0 else {
                throw Failure("This sound has no pinned rules. Use sound.map with techniqueId null or reapply a sound.template.")
            }
            if let value = args["written"] as? String, let written = Articulation(rawValue: value) {
                try preset.restoreMapping(for: written, checkCatalog: false)
                row = preset.mapping(for: written)
            } else {
                try preset.restoreMappings(checkCatalog: false)
            }
        default:
            guard let written = Articulation(rawValue: try args.required("written")) else { throw Failure("Unknown written mark") }
            guard args.count > 3 else { throw Failure("Specify a mapping change, e.g. techniqueId, gate or trigger.") }
            if args["techniqueId"] is NSNull {
                guard args.count == 4 else { throw Failure("Clear the written mapping separately from other mapping changes.") }
                preset.removeMapping(for: written)
                row = preset.mapping(for: written)
                break
            }
            if let id = args["techniqueId"] as? String {
                guard args["technique"] == nil, args["trigger"] == nil else {
                    throw Failure("The selected techniqueId supplies the name and trigger. Omit technique and trigger.")
                }
                guard let item = preset.techniques.first(where: { $0.id == id }) else {
                    throw Failure("Unknown technique \(id). Inspect instruments --instrument NAME_OR_ID or analyze the track with --playback.")
                }
                preset.assignTechnique(item, to: written)
            }
            var mapping = preset.mapping(for: written)
            if let value = args["technique"] as? String, mapping.technique != value {
                mapping.technique = value
                if instrument != nil { mapping.trigger = .init(kind: .unverified) }
            }
            if let value = args["match"] as? String, let match = TechniqueMatch(rawValue: value) { mapping.match = match }
            if let trigger = args["trigger"] as? JSON {
                mapping.trigger = try trigger.soundTrigger()
                if mapping.trigger.sendsMIDI {
                    mapping.gate = 1
                    mapping.repeatTremolo = false
                }
            }
            if let value = args.number("gate") { mapping.gate = value }
            if let value = args["velocity"] as? Int { mapping.velocity = value }
            if let value = args["repeatTremolo"] as? Bool { mapping.repeatTremolo = value }
            preset.setMapping(mapping)
            row = mapping
        }
        try stageSound(preset)
        var result = partSummary
        if let row { result["mapping"] = try jsonObject(row) }
        if operation.hasPrefix("sound.technique.") { result["techniqueId"] = args["id"] }
        if operation == "sound.template" || operation == "sound.map.reset" && row == nil {
            result["mappings"] = try jsonObject(preset.mappings)
        }
        return result
    }
}

private extension Dictionary where Key == String, Value == Any {
    func soundTrigger() throws -> SoundTrigger {
        guard let kind = TriggerKind(rawValue: try required("kind")) else { throw Failure("Unknown trigger kind") }
        switch kind {
        case .none, .unverified:
            guard count == 1 else { throw Failure("Only keyswitch or controller triggers take MIDI settings.") }
            return SoundTrigger(kind: kind)
        case .keyswitch, .controller:
            guard let number = self["number"] as? Int else { throw Failure("Trigger needs a MIDI note or controller number.") }
            guard kind != .controller || self["value"] != nil else { throw Failure("Controller trigger needs a value.") }
            return SoundTrigger(kind: kind, number: number, value: self["value"] as? Int ?? 100,
                                leadTicks: self["leadTicks"] as? Int ?? 0)
        }
    }
}

extension Canto {
    static func libraryCommand(_ command: String, _ arguments: JSON, url: URL) throws -> JSON {
        let lookup = SoundLookup(url: url)
        switch command {
        case "instruments": return try instruments(arguments, lookup: lookup)
        case "instrument-save": return try saveInstrument(arguments, lookup: lookup)
        case "palettes", "palette-save", "palette-remove":
            return try paletteCommand(command, arguments, lookup: lookup)
        default: break
        }
        var library = try lookup.library
        let program = try arguments.writtenProgram()
        if command == "sounds", arguments["sound"] == nil {
            var presets = library.sounds.filter { program == nil || $0.program == program }
            if let program { presets.insert(contentsOf: SoundPreset.builtIns(for: program), at: 0) }
            return ["sounds": try presets.map { try $0.inspection(in: library, detailed: false) },
                    "templates": SoundTemplate.allCases.map(\.rawValue)]
        }
        let key = command == "instrument-remove" ? "instrument" : "sound"
        let preset = try lookup.resolve(arguments.required(key), program: program,
                                        revision: arguments[key + "Revision"] as? Int, idOnly: command.hasSuffix("-remove"))
        switch command {
        case "sound-remove", "instrument-remove":
            try library.remove(preset)
            let replacement = library.defaultSound(for: preset.program)
            return ["removed": try preset.inspection(in: library, detailed: false),
                    "default": try replacement.inspection(in: library, detailed: false)]
        case "sound-default":
            try preset.requireCapturedPatch()
            try library.setDefault(preset)
            return ["default": try preset.inspection(in: library, detailed: false)]
        default:
            return ["sound": try preset.inspection(in: library, detailed: true)]
        }
    }

    static func saveSound(_ arguments: JSON, score: Score, url: URL) throws -> JSON {
        let id: String = try arguments.required("track")
        guard let track = score.tracks.first(where: { $0.id == id }) else {
            throw Failure("Unknown track \(id)", code: "not_found")
        }
        let lookup = SoundLookup(url: url)
        var library = try lookup.library
        var preset = track.currentSound
        if let target = arguments["update"] as? String {
            guard let revision = arguments["soundRevision"] as? Int else {
                throw Failure("Publishing a version requires soundRevision (--sound-revision). Read the current version in this library.")
            }
            let current = try lookup.resolve(target, program: nil, revision: revision, idOnly: true)
            preset.id = current.id
            preset.revision = revision
            preset.name = arguments["name"] as? String ?? current.name
        } else {
            guard let name = arguments["name"] as? String, arguments["soundRevision"] == nil else {
                throw Failure("Use name for a new sound, or update ID and soundRevision for a new version.")
            }
            preset.id = UUID().uuidString
            preset.name = name
            preset.revision = 0
        }
        try preset.configure(arguments)
        if arguments["default"] as? Bool == true { try preset.requireCapturedPatch() }
        let saved = try library.save(preset, makeDefault: arguments["default"] as? Bool == true)
        var result: JSON = ["id": score.id, "revision": score.revision, "sound": try saved.inspection(in: library, detailed: false)]
        if let capture = saved.captureInstructions {
            result["capture"] = capture
        } else {
            result["apply"] = ["op": "sound.apply", "track": id, "sound": saved.id, "soundRevision": saved.revision] as JSON
        }
        return result
    }
}
