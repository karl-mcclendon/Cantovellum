import Foundation
import ScoreCore
import Orchestra
import Interchange

func jsonObject<T: Encodable>(_ value: T) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
}

extension Canto {
    static func handle(_ name: String, arguments: JSON, root: URL? = nil, trustPlugins: Bool = false,
                       sharedSounds: Bool = true) async -> JSON {
        do {
            guard let command = commands.first(where: { $0.name == name }) else {
                throw Failure("Unknown command \(name). See canto --help", code: "usage")
            }
            try command.input.check(arguments, name)
            let library = sharedSounds ? nil : root?.appendingPathComponent(".cantovellum-sounds.json")
            var result = try await perform(command, arguments, root: root, trustPlugins: trustPlugins,
                                           libraryURL: library ?? SoundLibrary.defaultURL)
            result["ok"] = true
            return result
        } catch let failure as Failure {
            return failure.response
        } catch let error as ScoreError {
            switch error {
            case .invalid(let message):
                return Failure(message).response
            case .conflict(let expected, let actual):
                return Failure(error.localizedDescription, code: "conflict",
                               details: ["expected": expected as Any, "actual": actual as Any]).response
            }
        } catch CocoaError.fileReadNoSuchFile {
            return Failure("File does not exist", code: "not_found").response
        } catch {
            return Failure(error.localizedDescription, code: "io").response
        }
    }

    private static func perform(_ command: Command, _ arguments: JSON, root: URL?, trustPlugins: Bool,
                                libraryURL: URL) async throws -> JSON {
        func path(_ key: String, value: String? = nil) throws -> URL {
            guard let raw = value ?? (arguments[key] as? String), !raw.utf8.contains(0) else { throw Failure("Invalid \(key)") }
            guard let root else { return URL(fileURLWithPath: raw) }
            guard !raw.hasPrefix("."), !raw.contains("/") else {
                throw Failure("MCP requires a file name directly inside its root directory")
            }
            let url = root.appendingPathComponent(raw, isDirectory: false)
            guard (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == nil else {
                throw Failure("MCP does not follow symbolic links")
            }
            if key == "file" || key == "template", url.pathExtension.lowercased() != "canto" {
                throw Failure("Expected a .canto project for \(key)")
            }
            return url
        }
        func metadata(_ score: Score) -> JSON {
            ["id": score.id, "revision": score.revision, "title": score.title, "bars": score.bars,
             "key": score.key, "mode": score.mode.rawValue, "meter": "\(score.numerator)/\(score.denominator)",
             "ticksPerBar": score.ticksPerBar, "tracks": score.tracks.map(\.partSummary), "auxes": score.auxes.map(\.summary)]
        }
        let name = command.name
        switch name {
        case "active":
            return LiveSession.active(root: root)
        case "list":
            let folder = root ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                    options: .skipsHiddenFiles)
            let projects = files.compactMap { file -> String? in
                guard file.pathExtension.lowercased() == "canto", !file.lastPathComponent.hasPrefix("."),
                      let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true,
                      values.isSymbolicLink == false else { return nil }
                return file.lastPathComponent
            }
            return ["files": projects.sorted()]
        case "schema":
            return try guide(arguments["command"] as? String)
        case "skill":
            return ["skill": """
                Listen blind, end to end. Trace the emotional arc, tension and release.
                Mark form, thematic development, pacing, transitions and payoff by ear.
                Check against structure, then the brief and sketch directions.
                A/B a structural alternative in context.
                Lead with a musical judgment and timestamps. Technical checks last.
                """]
        case "plugins":
            return try pluginList(arguments)
        case "sounds", "sound-default", "sound-remove", "instruments", "instrument-save", "instrument-remove",
             "palettes", "palette-save", "palette-remove":
            return try libraryCommand(name, arguments, url: libraryURL)
        default: break
        }
        let url = try path("file")
        switch name {
        case "demo", "new", "import":
            var score: Score
            var palette: InstrumentPalette?
            switch name {
            case "import":
                let source = try path("source")
                try checkFormat(source)
                score = try InterchangeIO.read(source)
            case "demo":
                score = Score.demo()
            default:
                let blank = arguments["blank"] as? Bool == true
                guard arguments["paletteRevision"] == nil || arguments["palette"] != nil else {
                    throw Failure("paletteRevision requires palette.")
                }
                if let name = arguments["palette"] as? String {
                    guard !blank, arguments["template"] == nil else {
                        throw Failure("Choose one of blank, template or palette.")
                    }
                    let lookup = SoundLookup(url: libraryURL)
                    let selected = try lookup.palette(name, revision: arguments["paletteRevision"] as? Int)
                    score = try Score(tracks: lookup.library.tracks(for: selected))
                    palette = selected
                } else if arguments["template"] != nil {
                    guard !blank else { throw Failure("Use either blank or template") }
                    score = try ScoreStore.load(path("template")).newFromEnsemble()
                } else {
                    score = blank ? Score() : Score.empty()
                    if !blank {
                        let piano = try SoundLibrary.load(from: libraryURL).defaultSound(for: 0)
                        if piano.revision > 0 { try score.tracks[0].applySound(piano) }
                    }
                }
                if let bars = arguments["bars"] as? Int { score.bars = bars }
                if let meter = arguments["meter"] as? String {
                    let parts = meter.split(separator: "/", omittingEmptySubsequences: false)
                    guard parts.count == 2, let top = Int(parts[0]), let bottom = Int(parts[1]) else {
                        throw Failure("Use a meter such as 6/8")
                    }
                    score.numerator = top
                    score.denominator = bottom
                }
                score.loopEnd = score.lengthTicks
                if let title = arguments["title"] as? String { score.title = title }
                if let tempo = arguments["tempo"] as? NSNumber { score.tempo = tempo.doubleValue }
                if let key = arguments["key"] as? Int { score.key = key }
                if let value = arguments["mode"] as? String, let mode = Tonality(rawValue: value) { score.mode = mode }
            }
            var result = try metadata(ScoreStore.save(score, to: url, expectedRevision: nil))
            result["palette"] = palette?.summary
            return result
        default: break
        }
        var score = try ScoreStore.load(url)
        let expectedID = arguments["projectId"] as? String
        let expectedRevision = arguments["revision"] as? Int
        func checkIdentity(_ current: Score) throws {
            if let expectedID, expectedID != current.id {
                throw Failure("A different project occupies this path. Read it again before editing.",
                              code: "conflict", details: ["expectedProjectId": expectedID, "actualProjectId": current.id,
                                                          "expected": expectedRevision as Any, "actual": current.revision])
            }
        }
        try checkIdentity(score)
        if let expectedRevision, expectedRevision != score.revision {
            if name == "read" || name == "overview" {
                throw Failure("This reference is stale. Read again without revision and compare the selection before editing.",
                              code: "conflict", details: ["expected": expectedRevision, "actual": score.revision])
            }
            throw ScoreError.conflict(expected: expectedRevision, actual: score.revision)
        }
        let live = LiveSession(score, at: url)
        defer { live.finish() }
        func proposedEdit() throws -> (editor: Editor, results: [JSON]) {
            guard expectedRevision != nil else { throw Failure("Supply revision when previewing operations.") }
            let operations: [JSON]
            if name == "sketch-delete" {
                let id: String = try arguments.required("id")
                operations = [["op": "motif.remove", "id": id]]
            } else {
                operations = try arguments.required("operations")
            }
            live.begin()
            var editor = Editor(score, libraryURL: libraryURL) { file in
                try ImpulseLoader.load(path("impulse", value: file))
            }
            let results = try editor.apply(operations)
            return (editor, results)
        }
        func proposalFields(_ proposal: (editor: Editor, results: [JSON])) throws -> JSON {
            ["preview": try proposal.editor.preview(from: score), "warnings": proposal.editor.warnings,
             "results": compact(proposal.results), "resultCount": proposal.results.count]
        }
        if arguments["originalBars"] != nil, arguments["arrangement"] == nil {
            throw Failure("Use originalBars only when comparing an arrangement.")
        }
        let arrangement = try arguments["arrangement"].map { _ in
            guard expectedRevision != nil else { throw Failure("Supply revision when auditioning an arrangement.") }
            guard arguments["operations"] == nil, arguments["source"] == nil, arguments["motif"] == nil else {
                throw Failure("For an arrangement, omit operations, source and motif.")
            }
            live.begin()
            return try ArrangementReview(score, ranges: arguments.required("arrangement"))
        }
        switch name {
        case "progress":
            return try live.progress(arguments)
        case "overview":
            return try score.overview(file: arguments.required("file"))
        case "validate":
            if let conflict = score.playbackIssues.first { throw conflict.failure(in: score) }
            var result = metadata(score)
            result["warnings"] = score.tracks.flatMap { $0.overrideIssues(in: score).map { $0.failure.diagnostic } }
            return result
        case "structure", "harmony", "diagnose", "listen", "compare":
            let proposal = try arguments["operations"].map { _ in try proposedEdit() }
            let candidate = arrangement?.score ?? proposal?.editor.score ?? score
            var result: JSON = ["id": score.id, "revision": score.revision]
            result["arrangement"] = arrangement?.metadata
            if let proposal { result.merge(try proposalFields(proposal)) { _, new in new } }
            let review: JSON
            if command.offersAudio {
                let output = try arguments["output"].map { _ in try path("output") }
                let source = try arguments["source"].map { _ in try path("source") }
                let session = try ListeningSession(score: candidate, original: name == "compare" ? score : nil,
                                                   arguments: arguments, source: source, output: output, trustPlugins: trustPlugins,
                                                   firstChange: arrangement?.firstChange)
                if proposal != nil || arrangement != nil {
                    result["delivered"] = live.preview(candidate, warnings: proposal?.editor.warningCount ?? 0, rendering: true)
                } else {
                    live.rendering()
                }
                review = try await session.listen(progress: live.renderProgress)
                live.rendered()
            } else {
                switch name {
                case "structure": review = try ScoreReview.structure(candidate, arguments: arguments)
                case "harmony": review = try ScoreReview.harmony(candidate, arguments: arguments)
                default: review = try ScoreReview.diagnose(candidate, arguments: arguments)
                }
                if proposal != nil || arrangement != nil {
                    result["delivered"] = live.preview(candidate, warnings: proposal?.editor.warningCount ?? 0)
                }
            }
            result.merge(review) { _, new in new }
            return result
        case "read", "analyze":
            let proposal = try arguments["operations"].map { _ in try proposedEdit() }
            let candidate = proposal?.editor.score ?? score
            let filters = try Selection.resolveReference(arguments, in: candidate)
            let selection = try Selection(candidate, arguments: filters)
            var result: JSON
            if name == "read" {
                let exact = arguments["exact"] as? Bool == true
                let compact = exact || arguments["compact"] as? Bool == true
                result = ["score": try document(selection.score, compact: compact, exact: exact, context: candidate)]
                result["sketchGuidance"] = selection.focusedSketchGuidance(in: candidate, arguments: filters)
                if exact { result["exact"] = true }
                if filters["bars"] != nil, !exact || filters["noteIDs"] == nil {
                    result["openingControls"] = selection.openingControls(from: score)
                }
                if compact { result["compact"] = true }
                result["tick"] = arguments["tick"]
                result["noteIDs"] = arguments["noteIDs"]
                result["field"] = arguments["field"]
            } else {
                result = try selection.analysis(in: candidate, playback: arguments["playback"] as? Bool == true,
                                                sounds: SoundLookup(url: libraryURL))
                if let proposal {
                    result["preview"] = try proposal.editor.preview(from: score)
                    result["resultCount"] = proposal.results.count
                    result["results"] = compact(proposal.results)
                    func warningKey(_ warning: JSON) -> [String?] {
                        ["code", "track", "note"].map { warning[$0] as? String }
                    }
                    var remaining = Set(proposal.editor.warnings.map(warningKey))
                    var rangeCounts: [String: Int] = [:]
                    var warningCount = proposal.editor.warningCount
                    for warning in result["warnings"] as? [JSON] ?? [] {
                        let included = remaining.remove(warningKey(warning)) != nil
                        if warning["code"] as? String == "range", let track = warning["track"] as? String {
                            rangeCounts[track, default: 0] += 1
                        } else if !included {
                            warningCount += 1
                        }
                    }
                    result["editWarnings"] = proposal.editor.warnings.filter { warning in
                        if warning["code"] as? String == "range_summary", let track = warning["track"] as? String,
                           let total = warning["count"] as? Int {
                            return rangeCounts[track, default: 0] < total
                        }
                        return remaining.contains(warningKey(warning))
                    }
                    result["delivered"] = live.preview(candidate, warnings: warningCount)
                }
            }
            result["id"] = score.id
            result["revision"] = score.revision
            result["start"] = selection.ticks.lowerBound
            result["end"] = selection.ticks.upperBound
            return result
        case "palette-capture":
            return try paletteCommand(name, arguments, lookup: SoundLookup(url: libraryURL), score: score)
        case "edit", "sketch-delete", "sound-save":
            let revision: Int = try arguments.required("revision")
            if name == "sound-save" {
                return try saveSound(arguments, score: score, url: libraryURL)
            }
            let (editor, results) = try proposedEdit()
            let full = arguments["full"] as? Bool == true
            if arguments["dryRun"] as? Bool == true {
                let preview = full ? try document(editor.score) : try editor.preview(from: score)
                let delivered = live.preview(editor.score, warnings: editor.warningCount)
                return ["id": score.id, "revision": revision, "dryRun": true, "full": full, "resultCount": results.count,
                        "results": full ? results : compact(results),
                        "preview": preview, "warnings": editor.warnings, "delivered": delivered]
            }
            let saved: Score
            try live.saving()
            do {
                saved = try ScoreStore.save(editor.score, to: url, expectedRevision: revision)
                live.saved()
            } catch {
                if expectedID != nil, let current = try? ScoreStore.load(url) { try checkIdentity(current) }
                throw error
            }
            var result: JSON = ["id": saved.id, "revision": saved.revision, "dryRun": false,
                                "results": results, "warnings": editor.warnings]
            if full { result["score"] = try document(saved) }
            return result
        case "render", "export":
            let output = try path("output")
            var result: JSON = ["id": score.id, "revision": score.revision, "output": arguments["output"] as Any]
            if let arrangement {
                result["arrangement"] = arrangement.metadata
                score = arrangement.score
                result["delivered"] = live.preview(score, warnings: 0, rendering: true)
            } else if arguments["operations"] != nil {
                let proposal = try proposedEdit()
                result.merge(try proposalFields(proposal)) { _, new in new }
                score = proposal.editor.score
                result["delivered"] = live.preview(score, warnings: proposal.editor.warningCount, rendering: true)
            }
            let motif = arguments["motif"] as? String
            let spot = arguments["spot"] as? String
            let standalone = motif != nil && spot == nil
            let builtin = standalone || arguments["builtin"] as? Bool == true
            var loop = arguments["loop"] as? Bool == true
            if spot != nil, loop || arguments["bars"] != nil {
                throw Failure("Use one of spot, bars or loop to choose a render window.")
            }
            if motif != nil, arguments["track"] != nil || arguments["bars"] != nil || arguments["bus"] != nil || (standalone && trustPlugins) {
                throw Failure("For a piano sketch, omit track, bars and bus. Only the full mix at a spot can use trusted plug-ins.")
            }
            if let spot {
                guard let target = score.spots.first(where: { $0.id == spot }) else {
                    throw Failure("Unknown spot \(spot)", code: "not_found")
                }
                let window: Range<Int>
                if let motif {
                    guard let source = score.motifs.first(where: { $0.id == motif }) else {
                        throw Failure("Unknown sketch \(motif)", code: "not_found")
                    }
                    let preview = try score.audition(source, at: target)
                    score = preview.score
                    window = preview.range
                } else {
                    guard let range = target.previewRange(in: score) else {
                        throw Failure("Spot \(spot) starts beyond the score. Extend the score or move the spot.")
                    }
                    window = range
                }
                score.loopStart = window.lowerBound
                score.loopEnd = window.upperBound
                loop = true
            }
            let bus = arguments["bus"] as? String ?? "mix"
            let mixOutput: MixOutput
            switch bus {
            case "mix": mixOutput = .mix
            case "dry": mixOutput = .dry
            case "wet": mixOutput = .wet
            default:
                guard bus.hasPrefix("aux:") else { throw Failure("Use mix, dry, wet or aux:ID for bus.") }
                let id = String(bus.dropFirst(4))
                guard score.auxes.contains(where: { $0.id == id }) else {
                    throw Failure("Unknown aux channel \(id)", code: "not_found")
                }
                mixOutput = .aux(id)
            }
            let format: BounceFormat?
            var renderScore = score
            if name == "export" {
                format = nil
                try checkFormat(output)
            } else {
                let codec = (arguments["codec"] as? String).flatMap(BounceFormat.init(rawValue:))
                format = try BounceFormat.resolve(codec, for: output)
                if let motif, standalone {
                    renderScore = try pianoSketch(motif, in: score)
                } else {
                    renderScore = try score.preparedForRender(track: arguments["track"] as? String, builtin: builtin,
                                                              trustPlugins: trustPlugins)
                }
            }
            if let bars = arguments["bars"] as? String {
                guard !loop else { throw Failure("Choose either bars or loop for a render") }
                let window = try Selection.barRange(bars, in: score)
                renderScore.loopStart = window.lowerBound
                renderScore.loopEnd = window.upperBound
                loop = true
            }
            var stats: RenderStats?
            if name == "render", arguments["operations"] == nil, arrangement == nil { live.rendering() }
            try await writeNew(output) { temporary in
                if let format {
                    do {
                        stats = try await Mixdown.render(renderScore, to: temporary,
                                                         trackID: arguments["track"] as? String, loop: loop,
                                                         output: mixOutput, format: format, progress: live.renderProgress)
                    } catch let issue as PlaybackIssue {
                        throw issue.failure(in: renderScore)
                    }
                } else {
                    try InterchangeIO.write(score, to: temporary)
                }
            }
            if let stats, let format {
                live.rendered()
                result["format"] = format.fileExtension
                result["codec"] = format.codec
                result["motif"] = motif
                result["spot"] = spot
                result["builtin"] = builtin
                result["bus"] = bus
                result["start"] = loop ? renderScore.loopStart : 0
                result["end"] = loop ? renderScore.loopEnd : renderScore.lengthTicks
                result["duration"] = stats.duration
                result["samplePeak"] = stats.samplePeak
                result["peakDBFS"] = stats.peakDBFS as Any
                result["clippedSamples"] = stats.clippedSamples
            }
            return result
        default:
            throw Failure("Unknown command \(name)")
        }
    }

    private static func pianoSketch(_ id: String, in score: Score) throws -> Score {
        guard let motif = score.motifs.first(where: { $0.id == id }) else {
            throw Failure("Unknown sketch \(id)", code: "not_found")
        }
        guard !motif.notes.isEmpty else { throw Failure("Sketch \(id) has no notes. Use motif.note.add first.") }
        let bass = Set(motif.bassNoteIDs)
        let tracks = [
            Track(id: "treble", reverb: 0, notes: motif.notes.filter { !bass.contains($0.id) }),
            Track(id: "bass", clef: .bass, reverb: 0, notes: motif.notes.filter { bass.contains($0.id) })
        ]
        let length = motif.durationTicks
        let bars = (length + score.ticksPerBar - 1) / score.ticksPerBar
        return Score(title: motif.name, tempo: score.tempo, numerator: score.numerator, denominator: score.denominator,
                     key: score.key, mode: score.mode, bars: bars, tracks: tracks, auxes: [], loopEnd: length)
    }

    private static func checkFormat(_ url: URL) throws {
        guard ["mid", "midi", "xml", "musicxml"].contains(url.pathExtension.lowercased()) else {
            throw Failure("Expected .mid, .midi, .xml or .musicxml")
        }
    }

    static func writeNew(_ output: URL, _ write: (URL) async throws -> Void) async throws {
        let manager = FileManager.default
        guard !manager.fileExists(atPath: output.path) else {
            throw Failure("Output already exists", code: "conflict")
        }
        let folder = output.deletingLastPathComponent().appendingPathComponent(".canto-" + UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: folder) }
        let temporary = folder.appendingPathComponent(output.lastPathComponent)
        try await write(temporary)
        try manager.moveItem(at: temporary, to: output)
    }
}
