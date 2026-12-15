import AppKit
import UniformTypeIdentifiers

// MCP stdio. Only one picker or geometry operation runs at a time. Messages
// never contain photo data, bookmarks or user-supplied source paths.
let bridgeVersion = "1.1.1"
let bridgeStore = ModelStore()
private var ready = false
private var analyticsHost = ""
private let modelTools = [
    ("select_capture","Pick one local project ZIP, iPhone capture ZIP or GLB. Returns kind, hasProject, hasCapture, counts and one capture_id for both actions. Never extract a ZIP manually.",[] as [String]),
    ("open_project","Open an independent copy of the selected project ZIP in the running Mac editor, preserving designs and linked photos. Use once for a requested saved layout with hasProject=true. Requires MCP enabled.",["capture_id"]),
    ("build_model","Make a local RoomPlan draft for ONE measured section, or normalize a GLB. room is one-based. Never merges unrelated coordinate systems. Returns a saved model_id.",["capture_id","room"]),
    ("create_furniture","Create an approximate 3D furniture model from a user request. Use authorized product information or user photos in the AI client. Save to the running Mac editor and optionally place in its current space. Never fetches a URL. Only call for a requested addition.",["name","kind","width_cm","depth_cm","height_cm","color","evidence","place","source_url","retailer","boxes"]),
    ("sample_room","Create or reopen a synthetic furnished room, without accessing any captures.",[]),
    ("model_status","Return the saved local GLB path for a known model_id, without sending geometry.",["model_id"]),
    ("mirror_editor","Show the currently open Mac editor's 3D scene live in a local browser panel. Use only when the user asks to watch the active layout. Open browser_url before placing furniture. Keep the session open. No saved model ID or chat upload.",[]),
]
private var toolList: [(String, String, [String])] {
    var tools = modelTools
    #if !HOT_STORE
    tools.append(("reconstruct_home","Use for an iPhone ZIP or an explicit rebuild from a project ZIP. Process ALL measured sections locally from scratch. Merge only with verified overlap. Poll reconstruction_status using the returned job_id in this session.",["capture_id"]))
    tools.append(("reconstruction_status","Get progress or a home with reviewFlags for inferred features. On needs_review check the reason and individual section results. No photos or alignment data are returned.",["job_id"]))
    #endif
    return tools
}
private let dimension: Fields = ["type":"number","minimum":0.1,"maximum":1500]
private let properties: Fields = [
    "name":["type":"string","minLength":1,"maxLength":100] as Fields,
    "kind":["type":"string","enum":Furnishing.kinds] as Fields,
    "color":["type":"string","pattern":"^#[a-fA-F0-9]{6}$"],
    "width_cm":dimension, "depth_cm":dimension, "height_cm":dimension,
    "evidence":["type":"string","enum":["listed","user","estimated"],"description":"Source of assembled outer dimensions. Listed requires source_url."] as Fields,
    "place":["type":"boolean","description":"Place on the current Mac canvas if available. False saves to the shelf only."],
    "source_url":["type":"string","format":"uri","description":"Optional public HTTPS product reference. No tracking or search terms."],
    "retailer":["type":"string","maxLength":40,"description":"Actual source store, without promotional text."] as Fields,
    "boxes":["type":"array","minItems":1,"maxItems":32,
             "description":"Optional custom shape. Boxes [left,bottom,back,right,top,front] in 0..1. Combined extent must span 0 to 1 on each axis. Omit for the category model.",
             "items":["type":"array","minItems":6,"maxItems":6,"items":["type":"number","minimum":0,"maximum":1] as Fields] as Fields] as Fields,
    "job_id":["type":"string","format":"uuid"],
    "model_id":["type":"string","format":"uuid"],
    "capture_id":["type":"string","format":"uuid"],
    "room":["type":"integer","minimum":1,"description":"One-based section index. GLB uses 1."] as Fields,

]

private let optional: Set<String> = ["retailer","source_url","boxes"]
private func descriptors() -> [Fields] {
    toolList.map { name,description,keys in
        let input: Fields = ["type":"object","properties":properties.filter {keys.contains($0.key)},
                             "required":keys.filter { !optional.contains($0) }, "additionalProperties":false]
        let tool: Fields = ["name":name,"description":description,"inputSchema":input,
            "annotations":["readOnlyHint":["reconstruction_status","model_status"].contains(name),
                           "destructiveHint":false,"openWorldHint":false,"idempotentHint":!["select_capture","open_project","reconstruct_home","create_furniture","mirror_editor"].contains(name)]]
        return tool
    }
}

private func pick() throws -> URL {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.activate(ignoringOtherApps:true)
    let picker = NSOpenPanel()
    let ko = Locale.preferredLanguages.first?.hasPrefix("ko") == true
    picker.title = ko ? L10n.text("여기저기 · 프로젝트 또는 촬영본 선택") : "Here or There · Choose a project or scan"
    picker.message = ko ? L10n.text("프로젝트 ZIP, 촬영 ZIP 또는 GLB를 선택하세요. 원본 사진은 대화에 첨부되지 않습니다.") :
        "Choose a project ZIP, scan ZIP or GLB on this Mac. Original photos are not attached to the chat."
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
    var result: Fields
    switch name {
    case "select_capture":
        result = try bridgeStore.register(pick())
    case "open_project":
        result = try bridgeStore.openProject(uuid("capture_id"))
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
    case "create_furniture":
        result = try FurnitureRequest.parse(args).deliver()
    case "sample_room":
        result = try bridgeStore.demo()
    case "model_status":
        result = try bridgeStore.status(uuid("model_id"))
    case "mirror_editor":
        guard let address = try? MCPAccess.requestMirror(),
              let url = URL(string: address), url.scheme == "http", url.host == "127.0.0.1",
              url.port != nil, url.path.hasPrefix("/view/") else {
            throw BridgeIssue("Open a space in the matching Here or There Mac editor and enable MCP. Open the intended GLB in Saved Models first. No other preview is available.")
        }
        result = ["display":"editor_mirror", "browser_url":address, "expires_in":900]
    default: throw BridgeIssue("Unsupported tool.")
    }
    let json = try JSONSerialization.data(withJSONObject: result, options:[.sortedKeys,.withoutEscapingSlashes])
    let response: Fields = ["content":[["type":"text","text":String(decoding:json,as:UTF8.self)]],
                            "structuredContent":result]
    // Successful user actions only. Never include arguments, generated data, or status polling.
    let events: [String: UsageAnalytics.Event] = [
        "sample_room": .mcpSampleRoom, "select_capture": .mcpSelectCapture,
        "build_model": .mcpBuildModel, "reconstruct_home": .mcpReconstructHome,
        "create_furniture": .mcpCreateFurniture,
        "mirror_editor": .mcpPreviewModel
    ]
    if let event = events[name] { UsageAnalytics.track(event, host: analyticsHost) }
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
        let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
        let requested = params["protocolVersion"] as? String ?? ""
        ready = true
        analyticsHost = String(clientName.prefix(100))
        UsageAnalytics.track(.mcpConnected, host: analyticsHost)
        result = ["protocolVersion": versions.contains(requested) ? requested : versions[0],
                  "serverInfo":["name":"here-or-there","version":bridgeVersion],
                  "capabilities":["tools":["listChanged":false]],
                  "instructions":"When asked to show live changes to an open Mac layout, call mirror_editor first and open browser_url in the local side panel. Keep that session alive during edits. For a furniture addition use create_furniture directly with measurements and approximate shape. Use select_capture once for an intact ZIP or GLB. For hasProject=true default to open_project with the same capture_id to view or edit. Only rebuild a project on explicit request. Never extract or reselect the inner capture. For a scan or rebuild use ALL measured sections unless one is requested. Use reconstruct_home and poll reconstruction_status when available, otherwise build each section separately. Do not upload originals. For saved results, open the requested GLB in the Mac editor first. Never mirror a different space. Only mirror_editor displays previews. Share visible layouts using GLB or USDZ via the system share sheet."]
    case "ping": result = [:]
    case "tools/list": result = ["tools":descriptors()]
    case "resources/list": result = ["resources":[] as [Fields]]
    case "resources/templates/list": result = ["resourceTemplates":[] as [Fields]]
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
