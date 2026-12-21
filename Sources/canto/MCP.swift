import Foundation

enum MCP {
    static func serve(root: URL, sharedSounds: Bool) async {
        var initialized = false
        let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
        var structured = true
        var supportsAudio = false
        while let line = readLine() {
            guard let value = try? JSONSerialization.jsonObject(with: Data(line.utf8), options: .fragmentsAllowed) else {
                error(NSNull(), -32700, "Parse error")
                continue
            }
            guard let request = value as? JSON, request["jsonrpc"] as? String == "2.0",
                  let method = request["method"] as? String else {
                error(NSNull(), -32600, "Invalid request")
                continue
            }
            guard let id = request["id"] else { continue }
            let validNumber = (id as? NSNumber).map { CFGetTypeID($0) != CFBooleanGetTypeID() } ?? false
            guard id is String || validNumber else {
                error(NSNull(), -32600, "Invalid request ID")
                continue
            }
            let params = request["params"] as? JSON ?? [:]
            let result: JSON
            switch method {
            case "initialize":
                guard let requested = params["protocolVersion"] as? String else {
                    error(id, -32602, "Expected protocolVersion")
                    continue
                }
                let version = versions.contains(requested) ? requested : versions[0]
                structured = version >= "2025-06-18"
                supportsAudio = version >= "2025-03-26"
                initialized = true
                result = [
                    "protocolVersion": version,
                    "capabilities": ["tools": ["listChanged": false]],
                    "serverInfo": ["name": "cantovellum", "version": "0.1.2"],
                    "instructions": "Compose with the musician on the same editable Cantovellum score. " +
                        "Use the brief, piano sketches and timed directions for musical context. " +
                        "Read motif intent and guidance or sketchGuidance for focused bars, spots and passages. " +
                        Canto.sketchGuidanceHelp + " " +
                        "Use canto_active for the open project in this directory. Check ready before reusing reference (file, projectId, revision). " +
                        "Use canto_list for other files and canto_overview for a project index. " +
                        "Search configured instruments with canto_instruments. Use canto_instrument_save to create or revise. " +
                        "In canto_edit set instrument on track.add or instrument.apply. " +
                        "Find palettes with canto_palettes, save ordered parts with canto_palette_save or capture a score with canto_palette_capture. " +
                        "For percussion inspect drumHits with canto_instruments. Set hits on each staff, split=true for separate palette rows, " +
                        "then use hit instead of pitch for note entry. " +
                        "Use palette in canto_new to copy the assignments into an independent score. " +
                        "Pass Copy Reference JSON to canto_read, or select track and bars, motif (piano sketch), spot (timed direction) or passage (linked notes). " +
                        "Use compact to omit preset bytes or bars with exact for chronological notes and positions. " +
                        "For a composer review, call canto_skill with no arguments. Use canto_structure for form and recurrence, " +
                        "canto_harmony for voicing and held notes, canto_diagnose for velocity outliers and repeated rhythms, " +
                        "canto_listen for score-aligned clips and canto_compare for original/proposal audio. " +
                        "Try another form without saving using revision and arrangement (ordered source ranges like [\"1-2\",\"4\",\"3\"]) " +
                        "on canto_structure, canto_listen, canto_compare or canto_render. " +
                        (supportsAudio ? "Omit output for inline WAV. " : "Supply a new WAV output file with this protocol. ") +
                        "Use builtin for scores with Audio Units or listen to an existing full-mix source WAV. " +
                        "Call canto_schema with command operations for the index, an op name for fields and an example, or markings for notation. " +
                        "For multi-step work, send canto_progress at the start and between drafts. Use done=true to clear the message. " +
                        "Check delivered on progress messages and previews even when ok=true. If false, recheck canto_active and the server root. " +
                        "Report persistent delivery failures. " +
                        "Preview each sketch or section as it takes shape on the open file. Temporary copies cannot update the draft strip. " +
                        "Check proposed operations with canto_analyze using the current revision. Inspect warnings and editWarnings. Set playback for technique IDs. " +
                        "Preview with canto_edit dryRun or canto_render with operations. Save with canto_edit using the same projectId, revision and operations. " +
                        "When adding independent sketches, save each verified sketch before starting the next so the composer can audition it. " +
                        "Honor preview-only or single-transaction requests. Refresh canto_active after each save. On conflict read again and reconcile. " +
                        (sharedSounds ? "The sound library is shared with the Mac app and CLI. Instruments and palettes are reusable there. " +
                            "Changing a default affects future parts across projects." :
                            "The sound library is isolated to this server's root directory.")
                ]
            case "ping": result = [:]
            case "tools/list" where initialized:
                result = ["tools": Canto.commands.map { $0.tool(discovery: true, supportsAudio: supportsAudio) }]
            case "tools/call" where initialized:
                guard let name = params["name"] as? String,
                      let command = Canto.commands.first(where: { $0.toolName == name }),
                      params["arguments"] == nil || params["arguments"] is JSON else {
                    error(id, -32602, "Unknown tool or invalid arguments")
                    continue
                }
                let arguments = params["arguments"] as? JSON ?? [:]
                var response: JSON
                if command.offersAudio, !supportsAudio, arguments["output"] == nil {
                    response = Failure("Supply a new .wav output file or use MCP 2025-03-26 or later for inline audio.").response
                } else {
                    response = await Canto.handle(command.name, arguments: arguments, root: root, sharedSounds: sharedSounds)
                }
                let audio = response.removeValue(forKey: "audio") as? String
                let text = String(decoding: CLI.encode(response), as: UTF8.self)
                var blocks: [JSON] = [["type": "text", "text": text]]
                if command.offersAudio, supportsAudio, response["ok"] as? Bool == true, let audio {
                    blocks.append(["type": "audio", "mimeType": "audio/wav", "data": audio])
                }
                var content: JSON = ["content": blocks, "isError": response["ok"] as? Bool != true]
                if structured { content["structuredContent"] = response }
                result = content
            default:
                error(id, initialized ? -32601 : -32002, initialized ? "Method not found" : "Initialize first")
                continue
            }
            CLI.emit(["jsonrpc": "2.0", "id": id, "result": result])
        }
    }

    private static func error(_ id: Any, _ code: Int, _ message: String) {
        CLI.emit(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }
}
