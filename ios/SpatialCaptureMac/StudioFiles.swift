import SwiftUI
import UniformTypeIdentifiers

enum Output: String, CaseIterable {
    case archive = "spatialhome", legacyZIP = "zip", project = "json", glb, usdz, png
    var caption: String {
        switch self {
        case .usdz: L10n.text("USDZ 내보내기…")
        case .archive: L10n.text("프로젝트 저장 (.spatialhome)…")
        case .legacyZIP: L10n.text("촬영 원본과 프로젝트 저장 (.zip)…")
        case .project: L10n.text("프로젝트만 저장 (.json)…")
        case .glb: L10n.text("GLB 내보내기…")
        case .png: L10n.text("고해상도 이미지 저장…")
        }
    }
    var isBackup: Bool { self == .archive || self == .legacyZIP || self == .project }

    var symbol: String {
        switch self {
        case .usdz: "arkit"
        case .archive: "house"
        case .legacyZIP: "doc.zipper"
        case .project: "doc.badge.plus"
        case .glb: "cube"
        case .png: "photo"
        }
    }
}

extension Studio {
    func processPendingFiles() async {
        guard restored else {return}
        while !pendingFiles.isEmpty {
            if busy {
                try? await Task.sleep(for:.milliseconds(80))
                if Task.isCancelled {return}
                continue
            }
            await open(pendingFiles.removeFirst())
        }
    }

    func restore() async {
        do {index = try disk.load()}
        catch {
            canPersist = false
            self.error = L10n.text("이전 목록을 열지 못했습니다. 저장본을 보존합니다. ") + error.localizedDescription
            return
        }
        if let previous = space ?? index.spaces.first {await switchTo(previous)}
    }

    func switchTo(_ new: Space) async {
        guard !busy else {return}
        busy = true
        defer {busy = false}
        do {
            let path = disk.model(new.id)
            let parts = try await Task.detached(priority:.userInitiated) {
                if let r = new.room {return SceneGeometry.room(r)}
                return try SceneGeometry.loadGLB(StudioDisk.read(path,maximum:64<<20))
            }.value
            activate(new,models:parts)
            if restored { UsageAnalytics.track(.modelOpened) }
        } catch {self.error = L10n.text("공간을 열 수 없습니다. ") + error.localizedDescription}
    }

    func openPanel(inventoryOnly: Bool = false) {
        let panel = NSOpenPanel()
        panel.title = inventoryOnly ? L10n.text("가구 측정 기록 가져오기") : L10n.text("촬영본, 프로젝트 또는 3D 파일 열기")
        panel.message = inventoryOnly
            ? L10n.text("촬영 ZIP이나 RoomPlan JSON을 선택하세요. 촬영 ZIP은 이 Mac에 사본을 보관합니다.")
            : L10n.text(".spatialhome과 프로젝트 ZIP은 저장한 배치와 사진을 엽니다. 촬영 ZIP은 겹치는 구간을 합치고 원본 사본을 이 Mac에 보관합니다.")
        let types = inventoryOnly ? ["zip","json"] : ["glb","spatialhome","zip","json"]
        panel.allowedContentTypes = types.compactMap {UTType(filenameExtension:$0)}
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else {return}
        Task {await open(url,inventoryOnly:inventoryOnly)}
    }

    func open(_ url: URL, inventoryOnly: Bool = false, resultName: String? = nil) async {
        guard !busy, url.isFileURL else {return}
        busy = true
        defer {busy = false}
        let access = url.startAccessingSecurityScopedResource()
        defer {if access {url.stopAccessingSecurityScopedResource()}}
        do {
            let input = try await Task.detached(priority:.userInitiated) {try StudioInput.read(url)}.value
            switch input {
            case .capture(let capture):
                let found = capture.flatMap(\.items)
                let rooms = capture.filter { $0.width > 0 && $0.depth > 0 && $0.height > 0 }
                if inventoryOnly || rooms.isEmpty {
                    guard !found.isEmpty else {throw StudioError(L10n.text("이 파일에서 가구 치수를 찾지 못했습니다."))}
                    let previous = review
                    let same = previous.count == found.count && (try? PhotoReview.remap(capture,to:previous)) != nil
                    if !previous.isEmpty && !same {
                        let alert = NSAlert()
                        alert.messageText = L10n.text("이 공간의 촬영 가구를 교체할까요?")
                        alert.informativeText = L10n.text("후보 목록과 소유 구분, 기존 미리보기가 교체됩니다. 등록한 가구와 배치안은 유지됩니다.")
                        alert.addButton(withTitle:L10n.text("취소"))
                        alert.addButton(withTitle:L10n.text("교체"))
                        guard alert.runModal() == .alertSecondButtonReturn else {return}
                        try removePhotos()
                    }
                    if !same {
                        if var replaced = space {
                            replaced.additionalCaptures = nil
                            replaced.mergedCovers = nil
                            replaced.candidates = found
                            space = replaced
                            persist()
                        }
                        else {temporaryCandidates = found}
                    }
                    let target = space ?? Space(id:temporaryReviewID,name:"",candidates:review)
                    await importPhotos(url,capture:capture,targets:[target])
                    showReview()
                } else {
                    if rooms.count > 1 && url.pathExtension.lowercased() == "zip" {
                        do {
                            if try await openCombinedCapture(url, count: rooms.count) {
                                UsageAnalytics.track(.captureImported)
                                return
                            }
                        } catch is CancellationError { return }
                    }
                    var additions = [Space]()
                    for var room in rooms {
                        let candidates = room.items
                        room.items = []
                        let next = Space(name:room.name,room:room,candidates:candidates)
                        try next.validate()
                        additions.append(next)
                    }
                    guard let first = additions.first,let start = first.room else {return}
                    index.spaces.append(contentsOf:additions)
                    activate(first,models:SceneGeometry.room(start))
                    await importPhotos(url,capture:capture,targets:additions)
                    toast(L10n.text("촬영 {0}개 구간을 별도 공간으로 가져왔습니다.", rooms.count))
                }
                UsageAnalytics.track(.captureImported)
            case .project(let project,let original):
                guard !inventoryOnly else {
                    throw StudioError(L10n.text("편집 프로젝트는 가져오기(⌘O)로 여세요. 가구 측정 기록은 촬영 ZIP이나 RoomPlan JSON을 선택하세요."))
                }
                var file = project
                if url.standardizedFileURL == AIText.sampleURL?.standardizedFileURL {
                    file.space.name = AIText.pick("예제 거실", "Sample living room")
                }
                if let resultName {file.space.name = index.nextSpaceName(resultName)}
                try await importProject(file, original:original)
                if resultName != nil {announceSpace(file.space)}
            }
        } catch {self.error = error.localizedDescription}
    }

    // A saved ZIP still opens its original layout first. Rebuilding reads
    // the linked scan and adds a new space without overwriting that layout.
    func rebuildCapture() async {
        guard hasCapture, !busy, sheet == nil else { return }
        await open(CapturePhotos.original(photoDirectory))
    }

    // File > Open works without a running MCP server. Own one private snapshot
    // across matching and import so the photo links always refer to the same scan.
    private func openCombinedCapture(_ url: URL, count: Int) async throws -> Bool {
        let store = ModelStore()
        let snapshot = try await Task.detached(priority: .userInitiated) {
            try CaptureCopy { target in try FileManager.default.copyItem(at: url, to: target) }
        }.value
        let work = snapshot.url.deletingLastPathComponent()
        let counts = try await Task.detached(priority: .userInitiated) { () -> [String:Int] in
            // Legacy RoomPlan-only ZIPs have no camera frames or photo checksums.
            // Never pass them to the worker. Scans with frames must verify in full.
            let bytes = try Measurements.captureContents(snapshot.url).manifest
            let manifest = try JSONSerialization.jsonObject(with: bytes) as? [String:Any]
            if manifest?["shots"] == nil || (manifest?["shots"] as? [Any])?.isEmpty == true { return [:] }
            return try CaptureEngine.inspect(snapshot.url)
        }.value
        guard counts["roomCount"] == count, (counts["poseCount"] ?? 0) >= count * 3 else {return false}
        guard let task = store.bundledWorker(in: work) else {
            throw StudioError(L10n.text("앱에 포함된 복원 엔진을 열 수 없습니다."))
        }
        var cancelled = false
        try task.run()
        defer {
            if task.isRunning { task.terminate() }
            stopReconstruction = nil
            reconstructionProgress = nil
        }
        stopReconstruction = { [weak self] in
            cancelled = true
            self?.stopReconstruction = nil
            if task.isRunning { task.terminate() }
        }
        while task.isRunning {
            let status = store.progress(work)
            reconstructionProgress = ReconstructionStep(status)
            try await Task.sleep(for: .milliseconds(300))
        }
        stopReconstruction = nil
        if cancelled { throw CancellationError() }
        // Insufficient overlap is a review case. Keep independent measured sections.
        if task.terminationStatus == 2 { return false }
        guard task.terminationStatus == 0 else {
            throw StudioError(L10n.text("공간을 합치지 못했습니다. 원본은 그대로 보관됩니다."))
        }
        reconstructionProgress = ReconstructionStep(["phase":"modeling"])
        let project = try await Task.detached(priority: .userInitiated) {
            let (model, metrics) = try store.completedHome(in: work, count: count)
            let sections = try Measurements.read(snapshot.url).filter(CaptureEngine.hasStructure)
            guard sections.count == count else { throw CaptureEngine.Issue.invalid }
            let encoded = try JSONSerialization.data(withJSONObject:metrics)
            var space = ModelStore.fullHomeSpace(sections)
            space.reconstruction = try JSONDecoder().decode(HomeMetrics.self, from:encoded)
            let file = HomeFile(space:space,model:model)
            try file.validate()
            return (file, encoded)
        }.value
        var home = project.0
        home.space.name = index.nextSpaceName(home.space.name)
        try await importProject(home, original:snapshot)
        // A missing cache never prevents local editing. An older project with
        // no cache can prepare its own baseline when a prompt is created.
        if hasCapture, let data = project.0.model {
            let source = CapturePhotos.original(photoDirectory)
            let encoded = project.1
            await Task.detached(priority:.utility) {
                guard let metrics = try? JSONSerialization.jsonObject(with:encoded) as? Fields else {return}
                try? store.cacheOpenedHome(source:source,work:work,data:data,metrics:metrics)
            }.value
            // The first import populated photo thumbnails before the registered
            // frames were saved. Use those frames immediately, not just on reopen.
            loadCaptureSuggestions()
        }
        return true
    }

    private func importProject(_ project: HomeFile, original: CaptureCopy?) async throws {
        let archive = original != nil || project.includesCapture != nil
        let file = archive ? project.independentCopy(in:index) : project
        let folder = disk
        let parts = try await Task.detached(priority:.userInitiated) {
            let parts: [SurfaceMesh]
            if let data = file.model {
                parts = try SceneGeometry.loadGLB(data)
            } else if let r = file.space.room {parts = SceneGeometry.room(r)}
            else {throw StudioError(L10n.text("프로젝트에 3D 파일이 없습니다."))}
            do {
                if let original {
                    let capture = try Measurements.read(original.url)
                    try PhotoReview.cache(original.url,capture:capture,targets:[file.space],disk:folder,original:original)
                }
                if let data = file.model {
                    try folder.prepare()
                    try data.write(to:folder.model(file.space.id),options:[.atomic])
                }
            } catch {
                try? FileManager.default.removeItem(at:folder.photos(file.space.id))
                throw error
            }
            return parts
        }.value
        do {
            var next = index
            if original != nil, let covers = file.covers {
                next.covers = (next.covers ?? [:]).merging(covers) { current,_ in current }
            }
            next.spaces.append(file.space)
            next.selected = file.space.id
            if canPersist {try disk.persist(next)}
            index = next
        } catch {
            try? FileManager.default.removeItem(at:folder.photos(file.space.id))
            try? FileManager.default.removeItem(at:folder.model(file.space.id))
            throw error
        }
        activate(file.space,models:parts,persistSelection:!canPersist)
        if let view = file.savedView {
            layer = view.layer == .original && !supportsOriginal ? .edit : view.layer
            plan = view.plan
            high = view.high
            loft = view.loft
        }
        UsageAnalytics.track(.modelOpened)
    }

    var defaultProject: Output { .archive }
    var needsOriginalForProject: Bool { !hasCapture && !reviewPhotos.isEmpty }

    var exportLayoutTitle: String {
        layer == .original ? AIText.pick("현재 배치 · 원본","Current layout · Original") : layoutTitle
    }

    var backupScope: String {
        let count = space?.designs.count ?? 0
        return AIText.pick("배치안 \(count)개 전체",count == 1 ? "1 saved layout" : "All \(count) saved layouts")
    }

    func exportCommand(_ output: Output) -> String {
        guard space != nil else {return output.caption}
        return output.caption + "  ·  " + (output.isBackup ? backupScope : exportLayoutTitle)
    }

    func exportFilename(_ output: Output) -> String {
        let target = output.isBackup ? AIText.pick("프로젝트","Project") : layoutTitle
        func safeName(_ value: String, bytes: Int) -> String {
            let cleaned = value.components(separatedBy:CharacterSet(charactersIn:"/:").union(.controlCharacters)).joined(separator:"-")
            var result = ""
            for character in cleaned {
                guard result.utf8.count + character.utf8.count <= bytes else {break}
                result.append(character)
            }
            return result
        }
        // Reserve room for the layout name even when the imported space name is long.
        let suffix = safeName(target,bytes:144) + "." + output.rawValue
        let prefix = safeName(space?.name ?? "",bytes:254 - suffix.utf8.count)
        return prefix + " " + suffix
    }

    var exportPreviewNote: String? {
        guard let preview = replacementPreview else {return nil}
        return AIText.pick("미리보기 중인 \(preview.match.item.displayTitle)은 포함되지 않습니다. 교체를 확정하면 반영됩니다.",
                           "\(preview.match.item.displayTitle) is a preview. Confirm the replacement to include it.")
    }

    func savePanel(_ output: Output) {
        guard let space, !busy else {return}
        if (output == .legacyZIP && !hasCapture) || (output == .archive && needsOriginalForProject) {
            guard !space.candidates.isEmpty else {
                error = L10n.text("연결된 촬영 기록이 없습니다. 프로젝트만 저장하려면 JSON을 선택하세요.")
                return
            }
            let picker = NSOpenPanel()
            picker.allowedContentTypes = [.zip]
            picker.title = L10n.text("이 공간을 촬영한 원본 ZIP 선택")
            picker.message = L10n.text("원본 ZIP을 한 번 선택하면 이 Mac에 사본을 보관합니다. 다음부터는 사진과 배치를 함께 저장할 수 있습니다.")
            guard picker.runModal() == .OK, let source = picker.url else {return}
            Task {
                await connectPhotos(source,forProject:true)
                if let photoIssue {error = photoIssue}
                else if hasCapture && self.space?.id == space.id {savePanel(output)}
            }
            return
        }
        let panel = NSSavePanel()
        panel.title = exportCommand(output)
        let ext = output.rawValue
        panel.nameFieldStringValue = exportFilename(output)
        if let type = UTType(filenameExtension:ext) {panel.allowedContentTypes = [type]}
        let details = switch output {
        case .usdz: AIText.pick("선택한 배치의 구조와 가구를 Quick Look에서 열 수 있는 USDZ 파일로 저장합니다.","Save this layout’s structure and furniture in a USDZ file for Quick Look.")
        case .glb: AIText.pick("선택한 배치의 구조와 가구를 GLB 파일로 저장합니다. 촬영 사진은 포함되지 않습니다.","Save this layout’s structure and furniture as GLB without scan photos.")
        case .archive where !hasCapture:
            L10n.text("3D 모델과 모든 배치안을 저장합니다. 연결된 촬영 원본이 없어 사진은 포함되지 않습니다.")
        case .archive, .legacyZIP:
            L10n.text("3D 모델과 모든 배치안, 다른 구간의 사진과 카메라 정보까지 포함한 촬영 원본 전체를 저장합니다. 공유할 대상을 확인하세요.")
        case .project: L10n.text("3D 구조, 배치안과 가구 후보를 JSON 파일에 저장합니다. 촬영 사진은 포함되지 않습니다.")
        case .png: AIText.pick("선택한 입체·평면 시점에서 집 전체가 보이도록 PNG로 저장합니다.","Save the entire space as a PNG using the selected 3D or floor plan view.")
        }
        let scope = space.name + "  ›  " + (output.isBackup ? backupScope : exportLayoutTitle)
        panel.message = [scope,details,exportPreviewNote].compactMap{$0}.joined(separator:"\n")
        guard panel.runModal() == .OK, let url = panel.url else {return}
        Task {await save(output,to:url)}
    }

    var exportParts: [DrawPart] {
        var view = visible
        if layer == .original {
            // Selection IDs exist only for mouse picking. Retain semantic names on export.
            for i in view.indices {view[i].placementID = nil}
        }
        return view
    }

    func save(_ output: Output, to url: URL) async {
        guard let space, !busy else {return}
        if output == .archive && needsOriginalForProject {
            error = L10n.text("이 공간을 촬영한 원본 ZIP 선택")
            return
        }
        busy = true
        defer {busy = false}
        let parts = output.isBackup ? [] : exportParts, source = disk.model(space.id)
        let view = output == .archive ? HomeFile.SavedView(layer:layer,plan:plan,high:high,loft:loft) : nil
        let includeCapture = output == .legacyZIP || (output == .archive && hasCapture)
        let original = includeCapture ? CapturePhotos.original(photoDirectory) : nil
        let ids = Set(space.candidates.map(\.id))
        let covers = index.covers?.filter {ids.contains($0.key)}
        do {
            if output == .png {
                let image = try MetalViewport.snapshot(parts:parts,selected:nil,warnings:[],plan:plan,
                                                       zoom:1,floorY:floorY,size:CGSize(width:2880,height:1800))
                guard let bytes = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data:bytes),
                      let png = bitmap.representation(using:.png,properties:[:]) else {throw StudioError(L10n.text("이미지를 저장하지 못했습니다."))}
                try png.write(to:url,options:.atomic)
            } else {
                try await Task.detached(priority:.userInitiated) {
                    let bytes: Data
                    if let format = ModelFormat(rawValue:output.rawValue) {bytes = try format.encode(parts)}
                    else {
                        let model = try space.isModel ? StudioDisk.read(source,maximum:64<<20) : nil
                        let file = HomeFile(space:space,model:model,covers:includeCapture ? covers : nil,
                                            includesCapture:output == .archive ? includeCapture : nil,savedView:view)
                        try file.validate()
                        bytes = try JSONEncoder().encode(file)
                        guard bytes.count <= HomeFile.maximumBytes else {throw StudioError(L10n.text("프로젝트가 100 MiB를 초과했습니다."))}
                    }
                    if output == .archive || output == .legacyZIP {
                        try ProjectZIP.write(bytes,original:original,to:url)
                    } else {
                        try bytes.write(to:url,options:.atomic)
                    }
                }.value
            }
            UsageAnalytics.track(.modelExported)
            toast(L10n.text("{0} 저장 완료", url.lastPathComponent))
        } catch {self.error = error.localizedDescription}
    }

    func removeSpace(_ id: UUID) async {
        guard canDeleteSpace, let removed = index.spaces.first(where: { $0.id == id }) else {return}
        var next = index
        next.spaces.removeAll {$0.id == id}
        let remainingCandidates = Set(next.spaces.flatMap { $0.candidates.map(\.id) })
        for f in removed.candidates where !remainingCandidates.contains(f.id) {next.covers?[f.id] = nil}
        let current = next.selected == id
        if current {next.selected = nil}
        do {
            try disk.persist(next)
        } catch {
            self.error = error.localizedDescription
            return
        }
        index = next
        for copy in [disk.photos(id), disk.model(id)] where FileManager.default.fileExists(atPath: copy.path) {
            do { try FileManager.default.removeItem(at: copy) }
            catch { self.error = error.localizedDescription }
        }
        if current {
            clearActiveSpace()
            if let first = next.spaces.first {await switchTo(first)}
        }
    }
}
