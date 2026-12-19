import Foundation

struct Design: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var items: [PlacedItem] = []
}

/// A model owns its geometry and position. Only these fields follow a capture.
struct ModelIdentity: Codable, Equatable {
    var id: UUID
    var owner: FurnitureOwner?
    var mobility: Furnishing.Mobility?

    init(_ item: Furnishing) {
        id = item.id
        owner = item.owner
        mobility = item.mobility
    }

    func apply(to item: inout Furnishing) {
        item.id = id
        item.owner = owner
        item.mobility = mobility
    }
}

// Persist only the measurements and review flags for this specific model.
// Counts of placements and capture records change as the user edits the space.
struct HomeMetrics: Codable, Equatable, Sendable {
    var sections: Int?
    var floorAreaM2: Double?
    var trimmedProjections: Int?
    var estimatedFlights: Int?
    var estimatedPlatforms: Int?
    var unsampledRegions: Int?

    var adjustedOutline: Bool { (trimmedProjections ?? 0) > 0 }
    var estimatedStairs: Bool { (estimatedFlights ?? 0) > 0 }
    var estimatedLoft: Bool { (estimatedPlatforms ?? 0) > 0 }
}

struct Space: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    // An imported GLB lives beside the workspace manifest. Measured rooms need no binary model.
    var room: MeasuredRoom?
    var reconstruction: HomeMetrics?
    var designs = [Design(name: L10n.text("배치안 1"))]
    var active = 0
    var candidates: [Furnishing] = []
    // Original mesh indices are scoped to this space's immutable GLB.
    var modelFurniture: [Int:Furnishing]?
    // Unlinking restores the original identity even after reopening a project.
    var beforeCaptureLink: [Int:ModelIdentity]?
    // The first scan is the model's existing furniture ID. Keep the other
    // observations intact so each can retain its measurements and photos.
    var additionalCaptures: [Int:[UUID]]?
    // Ordinals are unique within the space's ZIP. A grouped cover must not
    // overwrite either scan's own cover when the observations are split.
    var mergedCovers: [Int:Int]?

    var mergedCaptureIDs: Set<UUID> {Set(additionalCaptures?.values.flatMap{$0} ?? [])}

    func primaryCapture(_ id: UUID) -> UUID {
        guard let key = additionalCaptures?.first(where:{$0.value.contains(id)})?.key else {return id}
        return modelFurniture?[key]?.id ?? id
    }

    func captureIDs(for key: Int) -> [UUID] {
        guard let id = modelFurniture?[key]?.id, candidates.contains(where:{$0.id == id}) else {return []}
        return [id] + (additionalCaptures?[key] ?? [])
    }

    func mergedKey(for id: UUID) -> Int? {
        additionalCaptures?.first { key,others in
            modelFurniture?[key]?.id == id || others.contains(id)
        }?.key
    }

    // Raw observations remain the import/export and split source. All normal
    // browsing and placement share one record, with the actual model's size.
    var captureRecords: [Furnishing] {
        guard let additionalCaptures else {return candidates}
        let secondary = mergedCaptureIDs
        let unchecked = Set(candidates.lazy.filter(\.needsCheck).map(\.id))
        var models = [UUID:Furnishing]()
        for (key,others) in additionalCaptures {
            guard var model = modelFurniture?[key] else {continue}
            model.group = ""
            model.needsCheck = model.needsCheck || unchecked.contains(model.id) || !unchecked.isDisjoint(with:others)
            models[model.id] = model
        }
        return candidates.compactMap {item in secondary.contains(item.id) ? nil : models[item.id] ?? item}
    }

    func observations(of id: UUID) -> [Furnishing] {
        let primary = primaryCapture(id)
        guard let key = modelFurniture?.first(where:{$0.value.id == primary})?.key,
              let others = additionalCaptures?[key] else {return candidates.filter{$0.id == primary}}
        let records = Dictionary(uniqueKeysWithValues:candidates.map {($0.id,$0)})
        return ([primary] + others).compactMap {records[$0]}
    }

    var isModel: Bool { room == nil }
    var design: Design {
        get { designs[active] }
        set { designs[active] = newValue }
    }

    func validate() throws {
        let bad = StudioError(L10n.text("공간 치수 또는 배치 파일을 확인하세요."))
        guard name.count <= 240, designs.indices.contains(active), designs.count <= 100,
              Set(designs.map(\.id)).count == designs.count, candidates.count <= 2000,
              Set(candidates.map(\.id)).count == candidates.count, candidates.allSatisfy(\.valid) else { throw bad }
        if let modelFurniture {
            guard isModel, modelFurniture.count <= 150,
                  modelFurniture.allSatisfy({$0.key >= 0 && $0.value.valid}) else {throw bad}
        }
        if let beforeCaptureLink {
            guard beforeCaptureLink.keys.allSatisfy({modelFurniture?[$0] != nil}) else {throw bad}
        }
        if let additionalCaptures {
            let ids = Set(candidates.map(\.id))
            let linked = (modelFurniture ?? [:]).values.map(\.id)
            var used = Set(linked)
            for (key, other) in additionalCaptures {
                guard let primary = modelFurniture?[key]?.id, ids.contains(primary),
                      linked.filter({$0 == primary}).count == 1, !other.isEmpty,
                      other.allSatisfy({ids.contains($0) && used.insert($0).inserted}) else {throw bad}
            }
        }
        if let mergedCovers {
            guard mergedCovers.allSatisfy({additionalCaptures?[$0.key] != nil && (1...30_000).contains($0.value)})
            else {throw bad}
        }
        for layout in designs {
            guard layout.name.count <= 240, layout.items.count <= 150,
                  Set(layout.items.map(\.id)).count == layout.items.count,
                  layout.items.allSatisfy({ $0.item.valid && abs($0.x) <= 2000 && abs($0.z) <= 2000 && abs($0.angle) <= 3600 && abs($0.elevation ?? 0) <= 2000 })
            else { throw bad }
        }
        if let r = room {
            guard [r.width,r.depth,r.height].allSatisfy({ (1...20000).contains($0) }),
                  abs(r.center.x) <= 1000, abs(r.center.y) <= 1000,
                  r.walls.count <= 4096, r.floors.count <= 32,
                  r.walls.allSatisfy({ abs($0.x) <= 1000 && abs($0.z) <= 1000 && abs($0.angle) <= 3600 &&
                      (0...20000).contains($0.width) && (0...5000).contains($0.height) && abs($0.bottom) <= 5000 }),
                  r.floors.allSatisfy({ points in points.count <= 1024 && points.allSatisfy { abs($0.x) <= 1000 && abs($0.y) <= 1000 } })
            else {throw bad}
        }
    }
}

struct StudioIndex: Codable, Equatable {
    var spaces: [Space] = []
    var selected: UUID?
    var covers: [UUID:Int]?
    var inventory: [Furnishing] = []
    func validate() throws {
        guard Set(spaces.map(\.id)).count == spaces.count, inventory.allSatisfy(\.valid),
              Set(inventory.map(\.id)).count == inventory.count else {throw StudioError(L10n.text("저장된 보관함을 확인하세요."))}
        try spaces.forEach {try $0.validate()}
    }
}

enum ViewLayer: String, Codable { case original, empty, edit }

// Portable project. Only the chosen space and the measurements it references travel with it.
struct HomeFile: Codable {
    struct SavedView: Codable {
        var layer: ViewLayer
        var plan, high, loft: Bool
    }

    var version = 1
    var space: Space
    var model: Data?
    var covers: [UUID:Int]?
    // Older project ZIPs always include the original. A new document without
    // a scan explicitly says so, so a missing capture never goes unnoticed.
    var includesCapture: Bool?
    var savedView: SavedView?

    static let maximumBytes = 100 << 20

    // Cover selections are keyed by candidate ID in the local library.
    // Reopening a backup must not replace a different selection in the existing space.
    func independentCopy(in index: StudioIndex) -> HomeFile {
        let used = Set(index.spaces.flatMap { $0.candidates.map(\.id) })
        var file = self
        var replacement = [UUID:UUID]()
        for i in space.candidates.indices {
            let old = space.candidates[i].id
            guard used.contains(old) else {continue}
            let id = UUID()
            replacement[old] = id
            file.space.candidates[i].id = id
            if let ordinal = file.covers?.removeValue(forKey:old) {file.covers?[id] = ordinal}
        }
        for (key, item) in space.modelFurniture ?? [:] {
            if let id = replacement[item.id] {file.space.modelFurniture?[key]?.id = id}
        }
        file.space.additionalCaptures = space.additionalCaptures?.mapValues { group in
            group.map {replacement[$0] ?? $0}
        }
        for i in space.designs.indices {
            for j in space.designs[i].items.indices {
                if let id = replacement[space.designs[i].items[j].item.id] {
                    file.space.designs[i].items[j].item.id = id
                }
            }
        }
        return file
    }

    func validate() throws {
        guard version == 1, space.isModel == (model != nil), (model?.count ?? 0) <= 64 << 20 else {
            throw StudioError(L10n.text("지원하지 않는 프로젝트 버전이거나 3D 파일이 올바르지 않습니다."))
        }
        try space.validate()
        if let covers {
            let ids = Set(space.candidates.map(\.id))
            guard covers.allSatisfy({ ids.contains($0.key) && (1...30_000).contains($0.value) }) else {
                throw StudioError(L10n.text("프로젝트의 대표 사진 정보를 확인하세요."))
            }
        }
    }
}

enum StudioInput {
    case capture([MeasuredRoom])
    case project(HomeFile, original: CaptureCopy? = nil)

    // RoomPlan also has a version. Only a top-level space identifies an editing project.
    private struct Document: Decodable {
        enum Keys: CodingKey { case space }
        let project: HomeFile?

        init(from decoder: Decoder) throws {
            let keys = try decoder.container(keyedBy: Keys.self)
            project = keys.contains(.space) ? try HomeFile(from: decoder) : nil
        }
    }

    static func read(_ url: URL) throws -> StudioInput {
        let ext = url.pathExtension.lowercased()
        // Early .spatialhome documents contained plain JSON. Never interpret
        // a renamed raw scan as a project or silently reconstruct it.
        if ext == "spatialhome", try ProjectZIP.hasArchiveHeader(url) {
            guard let project = try ProjectZIP.read(url) else {
                throw StudioError(L10n.text("편집 프로젝트 형식을 확인하세요."))
            }
            return project
        }
        switch ext {
        case "zip":
            if let project = try ProjectZIP.read(url) {return project}
            return .capture(try Measurements.read(url))
        case "glb":
            let stem = String(url.deletingPathExtension().lastPathComponent.prefix(240))
            #if HOT_LOCAL_PROJECTS
            let name = LocalModel.displayName(stem)
            #else
            let name = stem
            #endif
            let data = try StudioDisk.read(url, maximum: 64 << 20)
            return .project(HomeFile(space: Space(name: name), model: data))
        case "json", "spatialhome":
            let data = try Measurements.readJSON(url, maximum: HomeFile.maximumBytes)
            let document: Document
            do { document = try JSONDecoder().decode(Document.self, from: data) }
            catch is DecodingError { throw StudioError(L10n.text("편집 프로젝트 또는 RoomPlan JSON 형식을 확인하세요.")) }
            if var file = document.project {
                try file.validate()
                guard file.includesCapture != true else {throw StudioError(L10n.text("편집 프로젝트 형식을 확인하세요."))}
                file.space.id = UUID()
                return .project(file)
            }
            guard ext == "json" else { throw StudioError(L10n.text("편집 프로젝트 형식을 확인하세요.")) }
            return .capture([try Measurements.standaloneRoom(data, from: url)])
        default:
            throw StudioError(L10n.text("GLB, 촬영 ZIP, 편집 프로젝트 또는 RoomPlan JSON을 선택하세요."))
        }
    }
}

struct StudioDisk: Sendable {
    var root: URL
    static var local: Self {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return Self(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        }
        let base = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        #if DEBUG
        if let root = ProcessInfo.processInfo.environment["HERE_OR_THERE_TEST_ROOT"], root.hasPrefix("/") {
            return Self(root:URL(fileURLWithPath:root).appendingPathComponent("Studio",isDirectory:true))
        }
        return Self(root:base.appendingPathComponent("Here or There Studio Debug/Studio",isDirectory:true))
        #else
        return Self(root:base.appendingPathComponent("Spatial Capture/Studio",isDirectory:true))
        #endif
    }
    var index: URL { root.appendingPathComponent("spaces.json") }
    func photos(_ id: UUID) -> URL {
        root.appendingPathComponent("Photos",isDirectory:true).appendingPathComponent(id.uuidString,isDirectory:true)
    }
    func model(_ id: UUID) -> URL {root.appendingPathComponent(id.uuidString + ".glb")}
    func prepare() throws {
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
    }
    static func read(_ url: URL, maximum: Int) throws -> Data {
        let values = try url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
        guard values.isRegularFile == true, let count = values.fileSize, count <= maximum else {
            throw StudioError(L10n.text("파일 크기를 확인하세요. 이 형식은 최대 {0} MiB까지 지원합니다.", maximum / 1024 / 1024))
        }
        let f = try FileHandle(forReadingFrom:url)
        defer {try? f.close()}
        guard let data = try f.read(upToCount:maximum + 1), data.count == count else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }
    func load() throws -> StudioIndex {
        guard FileManager.default.fileExists(atPath:index.path) else {return StudioIndex()}
        let result = try JSONDecoder().decode(StudioIndex.self,from:Self.read(index,maximum:32*1024*1024))
        try result.validate()
        return result
    }
    func persist(_ book: StudioIndex) throws {
        try prepare()
        try book.validate()
        let data = try JSONEncoder().encode(book)
        guard data.count <= 32 * 1024 * 1024 else {throw StudioError(L10n.text("저장할 공간 목록이 너무 큽니다."))}
        try data.write(to:index,options:.atomic)
    }
}
