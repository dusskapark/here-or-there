import Foundation

/// UI follows the app. The language preference only affects text sent to the AI client.
enum AIText {
    static func pick(_ korean: String, _ english: String) -> String {
        L10n.language == "ko" ? korean : english
    }
    static var results: String { pick("복원 결과", "Scan Results") }
    static var assistant: String { pick("AI 도구", "AI Tools") }
    static var refine: String { pick("AI로 가구 보완", "Refine Furniture with AI") }
    static var mirror: String { pick("현재 배치 미러링", "Mirror Layout") }
    static var example: String { pick("예제 거실 열기", "Open Sample Living Room") }
    static var sampleURL: URL? { Bundle.main.url(forResource:"LivingRoom", withExtension:"glb") }
}

/// Project links include only a revocable, short-lived identifier.
enum AIRequest {
    case project(UUID), connection, mirror

    private func prompt(_ korean: String, _ english: String) -> String {
        (UserDefaults.standard.string(forKey: "studio.ai.language") ?? L10n.language) == "en" ? english : korean
    }

    private var instruction: String {
        switch self {
        case .project(let id):
            prompt("여기저기 프로젝트 \(id.uuidString)을 get_project로 확인해 줘. 준비 중이면 같은 ID로 기다려 줘. 사진이 허용된 경우 get_project_photos로 모든 구간을 보고 두 시점에서 확인한 가구만 save_project_edits로 새 복원 결과로 저장해 줘. 사진이 꺼져 있으면 측정 결과만 알려 줘. 파일을 다시 선택하거나 미러링하지 마.",
                        "Check Here or There project \(id.uuidString) with get_project. Poll the same ID while preparing. If photosEnabled, inspect all sections with get_project_photos and use save_project_edits once on a copy with two views per change. Otherwise report measurements only. Do not select files or start mirroring.")
        case .connection:
            prompt("여기저기 플러그인 도구 이름만 알려 줘. 프로젝트와 사진은 열지 마.",
                        "List the Here or There plugin tools without opening a project or photos.")
        case .mirror:
            prompt("지금 이 Mac의 여기저기 편집기에서 연 배치를 mirror_editor로 오른쪽 패널에 실시간으로 보여 줘. 3D 파일을 업로드하지 마.",
                        "Use mirror_editor to show the open Mac layout live in the local side panel. Do not upload the 3D file.")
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
        struct PhotoCheck: Decodable, Sendable { let status: String }
        let photoReview: PhotoCheck?
        let sceneHash: String?
        struct Quality: Decodable, Sendable {
            let floorAreaM2: Double?
            let trimmedProjections: Int?
            let estimatedFlights: Int?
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

    var reviewNotes: [String] {
        guard isHome, let metrics = receipt?.metrics else {return []}
        var notes: [String] = []
        if reviewed {
            notes.append(AIText.pick("사진으로 추정한 가구 치수를 확인하세요.", "Check the furniture dimensions estimated from photos."))
        }
        if !reviewed && receipt?.sceneHash != nil {
            notes.append(AIText.pick("AI로 사진을 검토하지 않은 결과입니다.","AI hasn’t reviewed the scan photos."))
        }
        if (metrics.trimmedProjections ?? 0) > 0 {
            notes.append(AIText.pick("보정한 바닥 외곽을 확인하세요.", "Check the adjusted floor outline."))
        }
        if (metrics.estimatedFlights ?? 0) > 0 {
            notes.append(AIText.pick("다락을 켜고 추정한 위쪽 계단을 확인하세요.", "Turn on Loft to check the estimated upper stairs."))
        } else if (metrics.estimatedPlatforms ?? 0) > 0 {
            notes.append(AIText.pick("추정한 다락 높이를 확인하세요.", "Check the estimated loft height."))
        }
        if let n = metrics.unsampledRegions, n > 0 {
            notes.append(AIText.pick("바닥 마감 미확인 \(n)곳", n == 1 ? "Unverified floor finish in one area" : "Unverified floor finishes in \(n) areas"))
        }
        return notes
    }

    var reviewed: Bool { receipt?.photoReview?.status == "reviewed" }
    var isHome: Bool {receipt?.quality == "registered_home"}

    var capture: UUID? {
        guard receipt?.kind == "zip", let key = receipt?.capture_id else { return nil }
        return UUID(uuidString: key)
    }

    var label: String {
        guard let receipt else { return AIText.pick("저장한 배치안", "Saved layout") }
        switch receipt.kind {
        case "sample": return AIText.pick("예제 거실", "Sample living room")
        case "zip":
            if isHome {
                if reviewed {
                    return AIText.pick("가구 보완본", "Space with refined furniture")
                }
                return AIText.pick("전체 공간", "Whole space")
            }
            if let n = receipt.room, let total = receipt.roomCount, n > 0, n <= total {
                return AIText.pick("촬영 구간", "Section") + " \(n)/\(total)"
            }
            return AIText.pick("촬영한 공간", "Captured space")
        default: return AIText.pick("가져온 3D 파일", "Imported 3D file")
        }
    }

    // Only the receipt can establish that two versions or sections came from the same scan.
    // Keep unknown sources separate. Each entry can still be opened independently.
    struct Scan: Identifiable {
        let id: UUID
        var versions: [LocalModelJob] = []
        var sections: [LocalModelJob] = []
        var newest: LocalModelJob? { versions.first ?? sections.first }
        // Never interpret a partial group as a complete capture.
        var batch: [LocalModelJob]? {
            guard sections.count > 1, sections.enumerated().allSatisfy({ index, section in
                section.capture == id && section.receipt?.roomCount == sections.count &&
                    section.receipt?.room == index + 1
            }) else {return nil}
            return sections
        }
    }

    static func scans(_ jobs: [Self]) -> [Scan] {
        var index = [UUID:Int]()
        var scans = [Scan]()
        for job in jobs.sorted(by: { $0.date > $1.date }) where job.receipt?.kind == "zip" {
            let key = job.capture ?? job.id
            if index[key] == nil {
                index[key] = scans.count
                scans.append(Scan(id:key))
            }
            guard let i = index[key] else { continue }
            if job.isHome { scans[i].versions.append(job) }
            else { scans[i].sections.append(job) }
        }
        for i in scans.indices {
            scans[i].sections.sort { ($0.receipt?.room ?? 0) < ($1.receipt?.room ?? 0) }
        }
        return scans
    }

    var summary: String {
        var parts = [String]()
        if let n = receipt?.roomCount, n > 0 {
            parts.append(AIText.pick("\(n)개 구간", n == 1 ? "1 section" : "\(n) sections"))
        }
        if let area = receipt?.metrics?.floorAreaM2, area > 0 {
            parts.append(area.formatted(.number.precision(.fractionLength(0...1))) + " m²")
        }
        return parts.joined(separator:" · ")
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
                throw StudioError(AIText.pick("복원 결과 폴더를 확인하세요.","Check the scan results folder."))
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
