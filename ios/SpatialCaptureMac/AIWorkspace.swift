import Foundation

/// Match the editor language on first run. The panel can be switched independently.
enum AIText {
    static func pick(_ korean: String, _ english: String) -> String {
        (UserDefaults.standard.string(forKey: "studio.ai.language") ?? L10n.language) == "en" ? english : korean
    }
    static var title: String { pick("3D 작업 및 AI 연결…", "3D projects & AI connections…") }
}

/// Deep links select a local action. The picker and the open editor determine the input.
enum AIRequest {
    case capture, sample, mirror

    private var instruction: String {
        switch self {
        case .capture:
            AIText.pick("select_capture로 ZIP을 한 번 선택해 줘. hasProject가 참이면 같은 capture_id로 open_project를 호출해서 배치와 사진을 열고 여기서 마쳐 줘. 촬영본만 있으면 이 Mac에서 모든 측정 구간을 처리해 줘. reconstruct_home과 reconstruction_status를 이용해 겹침이 검증되면 한 공간으로 합치고, 합칠 수 없으면 구간별 초안과 이유를 알려 줘. 저장된 GLB를 Mac 편집기에서 열 수 있게 안내해 줘. 파일은 올리지 마.",
                        "Use select_capture once on the intact ZIP. If hasProject is true, call open_project with the same capture_id to open the saved layout with its photos and stop. Otherwise process all measured sections locally on this Mac. Use reconstruct_home and reconstruction_status when available. Combine only verified overlaps. Otherwise save individual drafts and explain why. Return local GLB paths to open in the Mac editor. Keep originals and models local.")
        case .sample:
            AIText.pick("sample_room으로 가상 거실을 만들고 이 Mac의 저장한 모델에서 여는 방법을 알려 줘.",
                        "Use sample_room to create a living room and show me how to open it in Saved Models on this Mac.")
        case .mirror:
            AIText.pick("지금 이 Mac의 여기저기 편집기에서 연 배치를 mirror_editor로 오른쪽 패널에 실시간으로 보여 줘. 모델을 업로드하지 마.",
                        "Use mirror_editor to show the open Mac layout live in the local side panel. Do not upload the model.")
        }
    }

    var codex: String {
        "[@Here or There](plugin://\(PluginConnection.id)) " + instruction
    }
    var claude: String {
        return "/here-or-there:build " + instruction
    }
    var draftURL: URL? {
        var components = URLComponents()
        components.scheme = "codex"
        components.host = "new"
        components.queryItems = [URLQueryItem(name: "prompt", value: codex)]
        return components.url
    }
}

struct LocalModelJob: Identifiable, Sendable {
    let id: UUID
    let folder: URL
    let date: Date

    var model: URL { folder.appendingPathComponent("model.glb") }

    struct Receipt: Decodable, Sendable {
        let kind: String
        let room: Int?
        let roomCount: Int?
        let capture_id: String?
        let quality: String?
        struct Quality: Decodable, Sendable {
            let estimatedPlatforms: Int?
            let unsampledRegions: Int?
        }
        let metrics: Quality?
    }
    let receipt: Receipt?

    init(id: UUID, folder: URL, date: Date) {
        self.id = id
        self.folder = folder
        self.date = date
        let file = folder.appendingPathComponent("result.json")
        if Self.regular(file), let data = try? StudioDisk.read(file, maximum: 64 << 10) {
            receipt = try? JSONDecoder().decode(Receipt.self, from: data)
        } else { receipt = nil }
    }

    var reviewNote: String? {
        guard isHome, let metrics = receipt?.metrics else {return nil}
        var notes: [String] = []
        if (metrics.estimatedPlatforms ?? 0) > 0 {
            notes.append(AIText.pick("다락 추정 · 높이 확인", "Estimated loft · check height"))
        }
        if let n = metrics.unsampledRegions, n > 0 {
            notes.append(AIText.pick("바닥색 미확인 \(n)곳", "Unverified floor finishes in \(n) areas"))
        }
        return notes.isEmpty ? nil : notes.joined(separator:" · ")
    }

    var isHome: Bool {receipt?.quality == "registered_home"}

    var capture: UUID? {
        guard receipt?.kind == "zip", let key = receipt?.capture_id else { return nil }
        return UUID(uuidString: key)
    }

    struct Row: Identifiable {
        let job: LocalModelJob
        let batch: [LocalModelJob]?
        var id: UUID { job.id }
    }

    // Keep sections adjacent even when jobs from several scans finished out of order.
    // Offer one batch action per complete capture. Import verifies the receipts again.
    static func rows(_ jobs: [Self]) -> [Row] {
        var groups = [UUID:[Self]](), rows = [Row]()
        for job in jobs {
            if !job.isHome, let key = job.capture { groups[key, default: []].append(job) }
        }
        var shown = Set<UUID>()
        for job in jobs {
            guard !job.isHome, let key = job.capture, let group = groups[key], group.count > 1 else {
                rows.append(Row(job:job,batch:nil))
                continue
            }
            guard shown.insert(key).inserted else {continue}
            let ordered = group.sorted { ($0.receipt?.room ?? 0) < ($1.receipt?.room ?? 0) }
            let complete = ordered.enumerated().allSatisfy { index, entry in
                entry.receipt?.roomCount == ordered.count && entry.receipt?.room == index + 1
            }
            for (index, entry) in ordered.enumerated() {
                rows.append(Row(job:entry,batch:complete && index == 0 ? ordered : nil))
            }
        }
        return rows
    }

    var label: String {
        guard let receipt else { return AIText.pick("저장한 배치", "Saved layout") }
        switch receipt.kind {
        case "sample": return AIText.pick("가상 거실", "Sample living room")
        case "zip":
            if isHome, let total = receipt.roomCount {
                return AIText.pick("전체 공간 · \(total)개 구간", "Full home · \(total) sections")
            }
            if let n = receipt.room, let total = receipt.roomCount, n > 0, n <= total {
                return AIText.pick("측정 구간", "Measured section") + " \(n)/\(total)"
            }
            return AIText.pick("촬영한 공간", "Captured space")
        default: return AIText.pick("가져온 모델", "Imported model")
        }
    }

    static var root: URL {
        MCPAccess.supportDirectory.appendingPathComponent("Models", isDirectory:true)
    }

    static func regular(_ file: URL) -> Bool {
        guard let values = try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink == false
    }

    // The bridge shares this folder. Reject symlinked destinations before
    // writing anything, including an intermediate Here or There directory.
    static func checkFolder(_ url: URL, create: Bool) throws {
        let manager = FileManager.default
        for folder in [url.deletingLastPathComponent(),url] {
            if create { try manager.createDirectory(at:folder,withIntermediateDirectories:true,
                                                    attributes:[.posixPermissions:0o700]) }
            let values = try manager.attributesOfItem(atPath:folder.path)
            guard values[.type] as? FileAttributeType == .typeDirectory else {
                throw StudioError(AIText.pick("작업 폴더 경로를 확인하세요.","Check the local models folder."))
            }
        }
    }

    /// Browse completed jobs only. Refresh on demand when returning from the host.
    static func list(in root: URL = root) throws -> [LocalModelJob] {
        let fm = FileManager.default
        guard fm.fileExists(atPath:root.path) else { return [] }
        try checkFolder(root,create:false)
        let keys: Set<URLResourceKey> = [.isDirectoryKey,.isSymbolicLinkKey,.contentModificationDateKey]
        let folders = try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:Array(keys),options:.skipsHiddenFiles)
        return folders.compactMap { url in
            guard let id = UUID(uuidString:url.lastPathComponent),
                  let values = try? url.resourceValues(forKeys:keys),
                  values.isDirectory == true, values.isSymbolicLink == false else { return nil }
            let job = LocalModelJob(id:id,folder:url,date:values.contentModificationDate ?? .distantPast)
            return regular(job.model) ? job : nil
        }.sorted { $0.date > $1.date }
    }

}

/// These strings are for manual setup only. Automatic setup passes argv directly.
struct PluginCommands {
    private let path: String
    init?(_ folder: URL?) {
        guard let folder, folder.isFileURL, folder.path.hasPrefix("/"),
              folder.path.rangeOfCharacter(from:.controlCharacters) == nil else { return nil }
        path = folder.path
    }

    private let plugin = PluginConnection.id
    var codex: String {
        let quoted = "'" + path.replacingOccurrences(of:"'",with:"'\\''") + "'"
        return "codex plugin marketplace add " + quoted + " && codex plugin add " + plugin
    }
    var claudeMarketplace: String {
        // This is a Claude slash-command argument rather than a POSIX shell command.
        let quoted = path.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"")
        return "/plugin marketplace add \"" + quoted + "\""
    }
    var claudeInstall: String { "/plugin install " + plugin }
}
