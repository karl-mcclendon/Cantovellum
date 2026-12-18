import Foundation

enum MCP {
    static func serve(root: URL, sharedSounds: Bool) async {
        var initialized = false
        let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
        var structured = true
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
                initialized = true
                result = [
                    "protocolVersion": version,
                    "capabilities": ["tools": ["listChanged": false]],
                    "serverInfo": ["name": "cantovellum", "version": "0.1.0"],
                    "instructions": "Find .canto projects with canto_list. Use plain file names within the configured directory. " +
                        "Use canto_read before " +
                        "canto_edit and pass id as projectId together with revision. " +
                        "Reconcile conflicts against a fresh read. Use dryRun to preview. " +
                        "List choices with canto_sounds by program. Use sound.apply in canto_edit with track and sound IDs. " +
                        "Use canto_schema with command markings for written IDs. Set articulation or marks on notes. " +
                        "Use canto_analyze with playback for sound.techniques. Override notes with playbackTechnique by ID, " +
                        "or set it to null to follow written marks. Use the first note of each tie and a shared ID for a chord. " +
                        "Map a mark with sound.map and techniqueId. Restore one or all rules with sound.map.reset. " +
                        "Save a part's sound with canto_sound_save using file, track, revision and name. " +
                        (sharedSounds ? "The sound library is shared with the Mac app and CLI. Saved sounds are reusable there. " +
                            "Changing a default affects future parts across projects. " :
                            "The sound library is isolated to this server's root directory. ") +
                        "Use send.set for post-fader sends, aux.set for returns and bus on canto_render for stems. " +
                        "Applying a sound copies its preset into the score. Use compact reads and omit full previews to exclude preset bytes and impulse samples."
                ]
            case "ping": result = [:]
            case "tools/list" where initialized:
                result = ["tools": Canto.commands.map(\.tool)]
            case "tools/call" where initialized:
                guard let name = params["name"] as? String,
                      let command = Canto.commands.first(where: { $0.toolName == name }),
                      params["arguments"] == nil || params["arguments"] is JSON else {
                    error(id, -32602, "Unknown tool or invalid arguments")
                    continue
                }
                let response = await Canto.handle(command.name, arguments: params["arguments"] as? JSON ?? [:],
                                                  root: root, sharedSounds: sharedSounds)
                let text = String(decoding: CLI.encode(response), as: UTF8.self)
                var content: JSON = ["content": [["type": "text", "text": text]], "isError": response["ok"] as? Bool != true]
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
