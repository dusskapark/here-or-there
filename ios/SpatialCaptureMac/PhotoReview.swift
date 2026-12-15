import SwiftUI
import UniformTypeIdentifiers

/// IDs are regenerated whenever a ZIP is read. Require the entire original
/// sequence, including its segment and measurements, before reusing old IDs.
enum PhotoReview {
    static func remap(_ capture: [MeasuredRoom], to items: [Furnishing]) throws -> [UUID:UUID] {
        let groups = Set(items.map(\.group))
        let source = capture.flatMap(\.items).filter { groups.contains($0.group) }
        let mismatch = StudioError("촬영 구간이나 가구 치수가 다릅니다. 이 공간을 촬영한 원본 ZIP을 선택하세요.")
        guard !items.isEmpty, source.count == items.count else {throw mismatch}
        var result = [UUID:UUID]()
        for (f, old) in zip(source,items) {
            guard f.group == old.group, f.name == old.name, f.type == old.type,
                  f.width == old.width, f.depth == old.depth, f.height == old.height,
                  f.confidence == old.confidence else {throw mismatch}
            result[f.id] = old.id
        }
        return result
    }

    static func cache(_ source: URL, capture: [MeasuredRoom], targets: [Space], disk: StudioDisk,
                      original: CaptureCopy? = nil) throws {
        let snapshot = try original ?? CaptureCopy {try FileManager.default.copyItem(at:source,to:$0)}
        let url = snapshot.url
        let matches = try PhotoMatcher.match(url, rooms:capture)
        var failure: Error?
        for target in targets {
            let ids = target.candidates.isEmpty ? [:] : try remap(capture,to:target.candidates)
            var mapped = [UUID:[PhotoMatch]]()
            for (key, id) in ids {mapped[id] = matches[key]}
            do {
                _ = try CapturePhotos.store(url,matches:mapped,directory:disk.photos(target.id),snapshot:snapshot)
            } catch {failure = error}
        }
        if let failure {throw failure}
    }
}

extension Studio {
    var photoDirectory: URL {disk.photos(space?.id ?? temporaryReviewID)}

    func refreshPhotos() {
        let ids = Set((space?.candidates ?? review).map(\.id))
        reviewPhotos = ids.isEmpty ? [:] : CapturePhotos.read(photoDirectory).filter {ids.contains($0.key)}
        hasCapture = FileManager.default.fileExists(atPath:CapturePhotos.original(photoDirectory).path)
        photoRevision += 1
    }

    func showReview(focusing id: UUID? = nil) {
        guard let current = space else {return}
        focusedCandidate = id
        review = current.candidates
        photoIssue = nil
        sheet = .review
    }

    func assign(_ owner: FurnitureOwner?, to id: UUID) {
        guard let n = review.firstIndex(where:{$0.id == id}) else {return}
        review[n].owner = owner
        if let i = space?.candidates.firstIndex(where:{$0.id == id}) {space?.candidates[i].owner = owner}
        if let i = index.inventory.firstIndex(where:{$0.id == id}) {index.inventory[i].owner = owner}
        persist()
    }

    func cover(_ id: UUID) -> PhotoMatch? {
        let list = reviewPhotos[id] ?? []
        return list.first { $0.ordinal == index.covers?[id] } ?? list.first
    }

    func setCover(_ match: PhotoMatch, for id: UUID) {
        if index.covers == nil {index.covers = [:]}
        index.covers?[id] = match.ordinal
        persist()
    }

    func removePhotos() throws {
        let directory = photoDirectory
        if FileManager.default.fileExists(atPath:directory.path) {try FileManager.default.removeItem(at:directory)}
        for f in review {index.covers?[f.id] = nil}
        persist()
        refreshPhotos()
        photoIssue = nil
    }

    func pickPhotos() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.title = "촬영 원본 ZIP 연결"
        panel.message = "가구 치수를 확인하고 이 Mac에 원본 ZIP 사본과 사진 미리보기를 보관합니다."
        guard panel.runModal() == .OK, let url = panel.url else {return}
        Task {await connectPhotos(url)}
    }

    func connectPhotos(_ url: URL, forProject: Bool = false) async {
        guard !busy, forProject ? space?.candidates.isEmpty == false : !review.isEmpty else {return}
        let target = space ?? Space(id:temporaryReviewID,name:"",candidates:review)
        let folder = disk
        busy = true
        photoIssue = nil
        defer {busy = false}
        let access = url.startAccessingSecurityScopedResource()
        defer {if access {url.stopAccessingSecurityScopedResource()}}
        do {
            try await Task.detached(priority:.userInitiated) {
                let capture = try Measurements.read(url)
                try PhotoReview.cache(url,capture:capture,targets:[target],disk:folder)
            }.value
            refreshPhotos()
        } catch {photoIssue = error.localizedDescription}
    }

    func importPhotos(_ url: URL, capture: [MeasuredRoom], targets: [Space]) async {
        let folder = disk
        photoIssue = nil
        if url.pathExtension.lowercased() == "zip" {
            do {
                try await Task.detached(priority:.userInitiated) {
                    try PhotoReview.cache(url,capture:capture,targets:targets,disk:folder)
                }.value
            } catch {photoIssue = error.localizedDescription}
        }
        refreshPhotos()
    }
}
