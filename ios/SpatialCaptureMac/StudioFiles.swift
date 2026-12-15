import SwiftUI
import UniformTypeIdentifiers

enum Output: String, CaseIterable {
    case archive = "zip", project = "json", glb, usdz, png
    var caption: String {
        switch self {
        case .usdz: L10n.text("현재 배치를 USDZ로 내보내기…")
        case .archive: L10n.text("촬영 원본과 프로젝트 저장 (.zip)…")
        case .project: L10n.text("프로젝트만 저장 (.json)…")
        case .glb: L10n.text("현재 배치를 GLB로 내보내기…")
        case .png: L10n.text("고해상도 이미지 저장…")
        }
    }
    var symbol: String {
        switch self {
        case .usdz: "arkit"
        case .archive: "doc.zipper"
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
        panel.title = inventoryOnly ? L10n.text("가구 측정 기록 가져오기") : L10n.text("모델, 촬영 기록 또는 편집 프로젝트 열기")
        panel.message = inventoryOnly
            ? L10n.text("촬영 ZIP이나 RoomPlan JSON을 선택하세요. 촬영 ZIP은 이 Mac에 사본을 보관합니다.")
            : L10n.text("프로젝트 ZIP은 배치와 사진을 함께 엽니다. 촬영 ZIP은 구간별로 엽니다. 원본 사본은 이 Mac에 보관합니다.")
        let types = inventoryOnly ? ["zip","json"] : ["glb","spatialhome","zip","json"]
        panel.allowedContentTypes = types.compactMap {UTType(filenameExtension:$0)}
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else {return}
        Task {await open(url,inventoryOnly:inventoryOnly)}
    }

    func open(_ url: URL, inventoryOnly: Bool = false) async {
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
                    let previous = space?.candidates ?? []
                    let same = previous.count == found.count && (try? PhotoReview.remap(capture,to:previous)) != nil
                    if !previous.isEmpty && !same {
                        let alert = NSAlert()
                        alert.messageText = L10n.text("이 공간의 촬영 가구를 교체할까요?")
                        alert.informativeText = L10n.text("후보 목록과 소유 구분, 기존 미리보기가 교체됩니다. 등록한 가구와 배치안은 유지됩니다.")
                        alert.addButton(withTitle:L10n.text("취소"))
                        alert.addButton(withTitle:L10n.text("교체"))
                        guard alert.runModal() == .alertSecondButtonReturn else {return}
                        review = previous
                        try removePhotos()
                    }
                    review = same ? previous : found
                    if space != nil {space?.candidates = review;persist()}
                    let target = space ?? Space(id:temporaryReviewID,name:"",candidates:review)
                    await importPhotos(url,capture:capture,targets:[target])
                    sheet = .review
                } else {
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
                try await importProject(project, original:original)
            }
        } catch {self.error = error.localizedDescription}
    }

    // A project is opened only by the editor. The helper passes an opaque
    // selection ID, never a path or the contents of the selected archive.
    func receiveProject(_ id: UUID, active: () -> Bool) async -> String {
        guard restored, !busy, canPersist, error == nil, beforeMove == nil,
              sheet == nil || sheet?.id == StudioSheet.aiHome.id else {return "busy"}
        busy = true
        defer {busy = false}
        do {
            let (file, original) = try await Task.detached(priority:.userInitiated) {
                try ModelStore().project(id)
            }.value
            guard active() else {return "failed"}
            try await importProject(file, original:original, active:active)
            if sheet?.id == StudioSheet.aiHome.id {sheet = nil}
            return "opened"
        } catch {return "failed"}
    }

    private func importProject(_ project: HomeFile, original: CaptureCopy?, active: () -> Bool = {true}) async throws {
        let file = original == nil ? project : project.independentCopy(in:index)
        let folder = disk
        let parts = try await Task.detached(priority:.userInitiated) {
            let parts: [SurfaceMesh]
            if let data = file.model {
                parts = try SceneGeometry.loadGLB(data)
            } else if let r = file.space.room {parts = SceneGeometry.room(r)}
            else {throw StudioError(L10n.text("편집 프로젝트에 모델이 없습니다."))}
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
            guard active() else {throw CancellationError()}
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
        UsageAnalytics.track(.modelOpened)
    }

    var defaultProject: Output {
        hasCapture || !reviewPhotos.isEmpty ? .archive : .project
    }

    func savePanel(_ output: Output) {
        guard let space, !busy else {return}
        if output == .archive && !hasCapture {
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
        panel.title = output.caption
        let ext = output.rawValue
        panel.nameFieldStringValue = space.name + " " + space.design.name + "." + ext
        if let type = UTType(filenameExtension:ext) {panel.allowedContentTypes = [type]}
        panel.message = switch output {
        case .usdz: L10n.text("지금 보이는 구조와 가구를 Quick Look에서 열 수 있는 USDZ 파일로 저장합니다.")
        case .glb: L10n.text("지금 보이는 구조와 가구를 저장합니다. iCloud Drive나 Google Drive 폴더에 저장한 뒤 공유할 수 있습니다.")
        case .archive: L10n.text("배치안과 원본 ZIP 전체를 함께 저장합니다. 다른 구간을 포함한 모든 촬영 사진과 카메라 정보가 들어 있는 개인용 파일입니다.")
        case .project: L10n.text("3D 구조, 배치안과 가구 후보를 JSON 파일에 저장합니다. 촬영 사진은 포함되지 않습니다.")
        case .png: L10n.text("현재 배치와 입체·평면 설정을 사용해 집 전체를 화면에 맞춰 렌더링합니다.")
        }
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
        busy = true
        defer {busy = false}
        let parts = exportParts, source = disk.model(space.id)
        let original = CapturePhotos.original(photoDirectory)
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
                        bytes = try JSONEncoder().encode(HomeFile(space:space,model:model,covers:output == .archive ? covers : nil))
                        guard bytes.count <= HomeFile.maximumBytes else {throw StudioError(L10n.text("프로젝트가 100 MiB를 초과했습니다."))}
                    }
                    if output == .archive {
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
        guard !busy,canPersist else {return}
        var next = index
        let removed = next.spaces.first {$0.id == id}
        next.spaces.removeAll {$0.id == id}
        for f in removed?.candidates ?? [] {next.covers?[f.id] = nil}
        let current = next.selected == id
        if current {next.selected = next.spaces.first?.id}
        do {
            try disk.persist(next)
            index = next
            if current {
                showInspector = false
                models = [];originals = [:];reviewPhotos = [:];selected = nil
                if let first = next.spaces.first {await switchTo(first)}
            }
            // Remove only the app's private copy of the original GLB, never the user's imported file.
            let directory = disk.photos(id)
            if FileManager.default.fileExists(atPath:directory.path) {try FileManager.default.removeItem(at:directory)}
            let copy = disk.model(id)
            if FileManager.default.fileExists(atPath:copy.path) {try FileManager.default.removeItem(at:copy)}
        }catch {self.error = error.localizedDescription}
    }
}
