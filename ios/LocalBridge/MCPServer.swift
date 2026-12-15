import AppKit
import UniformTypeIdentifiers

// MCP stdio. Only one picker or geometry operation runs at a time. Messages
// never contain photo data, bookmarks or user-supplied source paths.
private let uri = "ui://here-or-there/preview-v1.html"
private let mime = "text/html;profile=mcp-app"
let bridgeVersion = "0.7.0"
let bridgeStore = ModelStore()
private var hasUI = false
private var ready = false
private var browser: BrowserPreview?
private var connectionStatus: Fields { ["connected":true, "host":MCPAccess.stdio.hostName] }
private let modelTools = [
    ("select_capture","Ask the user to select one local v1 ZIP or a finished GLB. Verify it and return a capture_id and counts. Opens a Mac file picker.",[] as [String]),
    ("build_model","Make a local RoomPlan draft for ONE measured section, or normalize a GLB. room is one-based. Never merges unrelated coordinate systems. Returns a saved model_id.",["capture_id","room"]),
    ("sample_room","Create or reopen a synthetic furnished room, without accessing any captures.",[]),
    ("model_status","Return the saved local preview and GLB paths for a known model_id, without sending geometry.",["model_id"]),
    ("preview_model","Show this model as a 3D card if supported. Otherwise open browser_url in the local side panel. The loopback URL lasts up to 15 minutes or until replaced/session ends. Only use for a requested preview.",["model_id","plan","browser"]),
    ("prepare_share","Create a local-only isolated HTML export for Sites or Claude Code Artifacts. Physically omit movable objects when empty is true. Never publishes.",["model_id","target","empty","plan"])
]
private var toolList: [(String, String, [String])] {
    var tools = modelTools
    #if !HOT_STORE
    tools.append(("reconstruct_home","Default for a measured ZIP. Process ALL measured sections locally from scratch. Merge only with verified overlap. Poll reconstruction_status using the returned job_id in this session.",["capture_id"]))
    tools.append(("reconstruction_status","Get progress or a home with reviewFlags for inferred features. On needs_review check the reason and individual section results. No photos or alignment data are returned.",["job_id"]))
    #endif
    guard hasUI else { return tools }
    return tools + [("connection_status","Check this preview's current MCP connection.",[])]
}
private let properties: Fields = [
    "job_id":["type":"string","format":"uuid"],
    "model_id":["type":"string","format":"uuid"],
    "capture_id":["type":"string","format":"uuid"],
    "room":["type":"integer","minimum":1,"description":"One-based section index. GLB uses 1."] as Fields,
    "plan":["type":"boolean","description":"Start in plan view. Defaults to 3D."],
    "browser":["type":"boolean","description":"Force a private loopback preview in the local browser panel instead of transferring geometry to a card."],
    "empty":["type":"boolean","description":"Exclude all tagged furniture and loft props from the file."],
    "target":["type":"string","enum":["sites","artifacts"]] as Fields
]

private let optional: Set<String> = ["plan","browser"]
private func descriptors() -> [Fields] {
    toolList.map { name,description,keys in
        let input: Fields = ["type":"object","properties":properties.filter {keys.contains($0.key)},
                             "required":keys.filter { !optional.contains($0) }, "additionalProperties":false]
        var tool: Fields = ["name":name,"description":description,"inputSchema":input,
            "annotations":["readOnlyHint":["reconstruction_status","model_status","preview_model","connection_status"].contains(name),
                           "destructiveHint":false,"openWorldHint":false,"idempotentHint":!["prepare_share","select_capture","reconstruct_home"].contains(name)]]
        if name == "preview_model" && hasUI {
            tool["_meta"] = ["ui":["resourceUri":uri], "ui/resourceUri":uri, "openai/outputTemplate":uri] as Fields
        } else if name == "connection_status" {
            tool["_meta"] = ["ui":["visibility":["app"]]]
        }
        return tool
    }
}

private func pick() throws -> URL {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.activate(ignoringOtherApps:true)
    let picker = NSOpenPanel()
    let ko = Locale.preferredLanguages.first?.hasPrefix("ko") == true
    picker.title = ko ? "여기저기 · 촬영본 선택" : "Here or There · Choose a capture"
    picker.message = ko ? "ZIP 또는 GLB 한 개를 이 Mac에서 검사합니다. 원본 사진은 대화에 첨부되지 않습니다." :
        "Check one ZIP or GLB on this Mac. Original photos are not attached to the chat."
    picker.allowedContentTypes = [.zip,UTType(filenameExtension:"glb") ?? UTType(importedAs:"org.khronos.glb")]
    picker.canChooseDirectories = false
    picker.allowsMultipleSelection = false
    guard picker.runModal() == .OK, let url = picker.url else { throw BridgeIssue("Selection cancelled.") }
    return url
}
private func invoke(_ name:String, _ args:Fields) throws -> Fields {
    guard let spec = toolList.first(where:{$0.0 == name}), args.keys.allSatisfy(spec.2.contains),
          spec.2.allSatisfy({optional.contains($0) || args[$0] != nil}) else {throw BridgeIssue("Unknown tool or invalid arguments.")}
    func uuid(_ key:String) throws -> UUID {
        guard let raw = args[key] as? String, let id = UUID(uuidString:raw) else {throw BridgeIssue("Expected a local UUID.")}
        return id
    }
    func flag(_ key:String) throws -> Bool {
        guard let n = args[key] as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else {
            throw BridgeIssue("Expected a boolean.")
        }
        return n.boolValue
    }
    let plan = args["plan"] == nil ? false : try flag("plan")
    var result: Fields, meta: Fields?
    switch name {
    case "connection_status":
        result = connectionStatus
    case "select_capture":
        result = try bridgeStore.register(pick())
    case "build_model":
        guard let n = args["room"] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              let room = args["room"] as? Int, room >= 1 else { throw BridgeIssue("Expected a section index starting at 1.") }
        result = try bridgeStore.build(uuid("capture_id"), room: room)
    #if !HOT_STORE
    case "reconstruct_home":
        result = try bridgeStore.startHome(uuid("capture_id"))
    case "reconstruction_status":
        result = try bridgeStore.homeStatus(uuid("job_id"))
    #endif
    case "sample_room":
        result = try bridgeStore.demo()
    case "model_status":
        result = try bridgeStore.status(uuid("model_id"))
    case "preview_model":
        let id = try uuid("model_id")
        result = try bridgeStore.status(id)
        let browserOnly = args["browser"] == nil ? false : try flag("browser")
        if hasUI && !browserOnly {
            let packed = try bridgeStore.card(id,plan:plan)
            if let data = packed["compressed"] as? String, data.utf8.count <= 2<<20 { meta = packed }
        }
        result["display"] = meta == nil ? "local_html" : "mcp_app"
        if meta == nil, let session = try? BrowserPreview(bridgeStore.localPage(id,plan:plan), status:connectionStatus),
           let url = session.address() {
            browser?.stop()
            browser = session
            result["browser_url"] = url
            result["display"] = "browser_panel"
        }
        // Some hosts forward only _meta to the card. Supply a display hint,
        // never the local URL or geometry, when the model stays on this Mac.
        if hasUI, meta == nil, let display = result["display"] as? String { meta = ["display":display] }
    case "prepare_share":
        guard let target = args["target"] as? String, ["sites","artifacts"].contains(target) else {
            throw BridgeIssue("Choose sites or artifacts.")
        }
        result = try bridgeStore.share(uuid("model_id"), empty:flag("empty"), plan:plan, host:target)
    default: throw BridgeIssue("Unsupported tool.")
    }
    let json = try JSONSerialization.data(withJSONObject: result, options:[.sortedKeys,.withoutEscapingSlashes])
    var response: Fields = ["content":[["type":"text","text":String(decoding:json,as:UTF8.self)]],
                            "structuredContent":result]
    if let meta { response["_meta"] = meta }
    return response
}

func safeError(_ error: Error) -> String {
    if let issue = error as? BridgeIssue { return issue.message }
    if let issue = error as? CaptureEngine.Issue { return issue.localizedDescription }
    return "Cannot access the selected local data. Check the app installation, file or job ID and select the source again."
}

private func handle(_ line: String) -> Fields? {
    var id: Any = NSNull()
    func failure(_ code: Int, _ message: String) -> Fields {
        ["jsonrpc":"2.0", "id":id, "error":["code":code,"message":message] as Fields]
    }
    guard line.utf8.count <= 1<<20, let parsed = try? JSONSerialization.jsonObject(with: Data(line.utf8)) else {
        return failure(-32700,"Invalid JSON")
    }
    guard let request = parsed as? Fields, request["jsonrpc"] as? String == "2.0",
          let method = request["method"] as? String else {return failure(-32600,"Invalid request")}
    guard let requestID = request["id"] else {return nil}
    id = requestID
    let params = request["params"] as? Fields ?? [:]
    var result: Fields
    guard ready || method == "initialize" || method == "ping" else {return failure(-32002,"Initialize first")}
    switch method {
    case "initialize":
        guard !ready else { return failure(-32600,"Already initialized") }
        let clientName = (params["clientInfo"] as? Fields)?["name"] as? String ?? ""
        do { try MCPAccess.stdio.initialized(client: clientName) }
        catch { return failure(-32000, "Local MCP access is unavailable.") }
        let client = params["capabilities"] as? Fields
        let extensions = client?["extensions"] as? Fields
        let ui = extensions?["io.modelcontextprotocol/ui"] as? Fields
        hasUI = (ui?["mimeTypes"] as? [String])?.contains(mime) == true
        let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
        let requested = params["protocolVersion"] as? String ?? ""
        ready = true
        result = ["protocolVersion": versions.contains(requested) ? requested : versions[0],
                  "serverInfo":["name":"here-or-there","version":bridgeVersion],
                  "capabilities":["tools":["listChanged":false],"resources":["listChanged":false,"subscribe":false]],
                  "instructions":"Use select_capture once. Default to ALL measured sections. Use reconstruct_home and poll reconstruction_status when available, otherwise build each section separately. Do not upload originals. Ask before sending private geometry to a chat or publishing. Use the local preview path when UI is unavailable."]
    case "ping": result = [:]
    case "tools/list": result = ["tools":descriptors()]
    case "resources/list":
        result = ["resources":hasUI ? [["uri":uri,"mimeType":mime,"name":"Here or There · 3D"]] : []]
    case "resources/templates/list": result = ["resourceTemplates":[]]
    case "resources/read":
        guard hasUI, params["uri"] as? String == uri, let page = try? bridgeStore.template("Card") else {
            return failure(-32002, "Unknown UI resource")
        }
        let csp:Fields = ["connectDomains":[] as [String], "resourceDomains":[] as [String]]
        let item:Fields = ["uri":uri,"mimeType":mime,"text":page,"_meta":["ui":["csp":csp,"prefersBorder":false] as Fields]]
        result = ["contents":[item]]
    case "tools/call":
        guard MCPAccess.stdio.allowed else { return nil }
        guard let name = params["name"] as? String, toolList.contains(where:{$0.0 == name}),
              params["arguments"] == nil || params["arguments"] is Fields else {return failure(-32602,"Unknown tool or invalid arguments")}
        do { result = try invoke(name,params["arguments"] as? Fields ?? [:]) }
        catch { result = ["isError":true, "content":[["type":"text","text":safeError(error)]]] }
    default: return failure(-32601, "Method not found")
    }
    return ["jsonrpc":"2.0","id":id,"result":result]
}

func output(_ response: Fields) {
    guard var data = try? JSONSerialization.data(withJSONObject:response,options:[.withoutEscapingSlashes]) else { return }
    data.append(10)
    guard MCPAccess.stdio.allowed else { return }
    FileHandle.standardOutput.write(data)
}

private func runStdio() throws {
    try MCPAccess.stdio.start()
    defer {
        browser?.stop()
        MCPAccess.stdio.finish()
    }
    while let line = readLine(), MCPAccess.stdio.allowed {
        autoreleasepool { if let response = handle(line) { output(response) } }
    }
}

func serveMCP() {
    umask(0o077)
    do { try runStdio() }
    catch {
        FileHandle.standardError.write(Data("Local MCP access is disabled or unavailable.\n".utf8))
        exit(77)
    }
}
