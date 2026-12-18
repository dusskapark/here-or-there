import Foundation

/// A saved draft keeps its generated GLB. Only its matching scan supplies the
/// title, furniture candidates and photos. Different walks have independent origins.
private struct DraftImport {
    let spaces: [Space]
    let firstModel: [SurfaceMesh]

    static func remove(_ spaces: [Space], from disk: StudioDisk) {
        for space in spaces {
            try? FileManager.default.removeItem(at:disk.photos(space.id))
            try? FileManager.default.removeItem(at:disk.model(space.id))
        }
    }
}

/// A name preview and its eventual import share one verified, temporary ZIP.
/// Cancelling releases it without writing anything to the space library.
struct DraftSource {
    private let jobs: [LocalModelJob]
    private let store: ModelStore
    private let capture: UUID
    private let snapshot: CaptureCopy
    private let rooms: [MeasuredRoom]
    private let sections: [MeasuredRoom]
    private static var invalid: StudioError {
        StudioError(AIText.pick("촬영 구간과 복원 결과가 일치하지 않습니다. 원본 ZIP을 확인하세요.",
                                "This result does not match the scan section. Check the original ZIP."))
    }

    init(_ jobs: [LocalModelJob], store: ModelStore = ModelStore()) throws {
        guard let capture = jobs.first?.capture, let count = jobs.first?.receipt?.roomCount,
              count > 0, jobs.allSatisfy({ $0.capture == capture && $0.receipt?.roomCount == count }),
              (jobs.count == 1 && jobs[0].isHome) ||
                (jobs.allSatisfy({ !$0.isHome }) && Set(jobs.compactMap { $0.receipt?.room }).count == jobs.count) else {throw Self.invalid}
        self.jobs = jobs.sorted { ($0.receipt?.room ?? 0) < ($1.receipt?.room ?? 0) }
        self.store = store
        self.capture = capture
        do {
            snapshot = try CaptureCopy {try store.copyCapture(capture,roomCount:count,to:$0)}
        } catch {
            throw StudioError(AIText.pick(
                "원본 촬영 ZIP을 확인하거나 복사할 수 없습니다. 원본과 여유 공간을 확인하세요. 파일을 옮겼다면 여기저기에서 원본 ZIP을 다시 여세요.",
                "The original scan ZIP could not be verified or copied. Check disk space and reopen the original ZIP in Here or There if it moved."))
        }
        rooms = try Measurements.read(snapshot.url)
        sections = rooms.filter(CaptureEngine.hasStructure)
        guard sections.count == count,
              jobs.allSatisfy({ $0.isHome || (1...count).contains($0.receipt?.room ?? 0) }) else {throw Self.invalid}
    }

    var proposedName: String {
        if jobs.first?.isHome == true {return ModelStore.fullHomeSpace(sections).name}
        return sections[(jobs.first?.receipt?.room ?? 1)-1].name
    }

    fileprivate func read(disk: StudioDisk) throws -> DraftImport {
        let count = sections.count
        var additions = [Space](), first = [SurfaceMesh]()
        try disk.prepare()
        do {
            for job in jobs {
                let data: Data, space: Space
                if job.isHome {
                    data = try store.registeredHome(job.id,capture:capture,roomCount:count)
                    var home = ModelStore.fullHomeSpace(sections)
                    if var metrics = job.receipt?.metrics {
                        metrics.sections = count
                        home.reconstruction = metrics
                    }
                    space = home
                } else {
                    guard let n = job.receipt?.room, n > 0, n <= count,
                          let draft = try? store.draft(job.id,capture:capture,room:n,roomCount:count) else {throw Self.invalid}
                    data = draft
                    space = Space(name:sections[n-1].name,candidates:sections[n-1].items)
                }
                try space.validate()
                let parts = try SceneGeometry.loadGLB(data)
                if additions.isEmpty {first = parts}
                additions.append(space)
                try data.write(to:disk.model(space.id),options:.atomic)
            }
            // Match against the full manifest so segment numbers survive skipped walks.
            try PhotoReview.cache(snapshot.url,capture:rooms,targets:additions,disk:disk,original:snapshot)
            return DraftImport(spaces:additions, firstModel:first)
        } catch {
            DraftImport.remove(additions,from:disk)
            throw error
        }
    }
}

extension StudioIndex {
    func nextSpaceName(_ base: String) -> String {
        let names = Set(spaces.map(\.name))
        var candidate = String(base.prefix(240))
        var number = 2
        while names.contains(candidate) {
            let suffix = " (\(number))"
            candidate = String(base.prefix(240 - suffix.count)) + suffix
            number += 1
        }
        return candidate
    }
}

extension Studio {
    func openDrafts(_ jobs: [LocalModelJob], store: ModelStore = ModelStore()) async {
        await importDrafts { try DraftSource(jobs,store:store).read(disk:$0) }
    }

    func openDraft(_ source: DraftSource, named name: String) async {
        await importDrafts(name:name) { try source.read(disk:$0) }
    }

    private func importDrafts(name: String? = nil, read: @escaping @Sendable (StudioDisk) throws -> DraftImport) async {
        guard !busy else {return}
        guard canPersist else {error = L10n.text("기존 공간 목록을 열 수 없어 새 공간을 추가하지 못했습니다."); return}
        busy = true
        defer {busy = false}
        let folder = disk
        do {
            let result = try await Task.detached(priority:.userInitiated) {
                try read(folder)
            }.value
            var updated = index
            var additions = result.spaces
            if let name, additions.count == 1 {additions[0].name = name}
            for i in additions.indices {
                additions[i].name = updated.nextSpaceName(additions[i].name)
                updated.spaces.append(additions[i])
            }
            guard let first = additions.first else {return}
            updated.selected = first.id
            do {try disk.persist(updated)}
            catch {
                DraftImport.remove(result.spaces,from:disk)
                throw error
            }
            index = updated
            activate(first,models:result.firstModel,persistSelection:false)
            if result.spaces.count == 1 {announceSpace(first)}
            else {toast(AIText.pick("새 공간 \(result.spaces.count)개를 추가했습니다.","Added \(result.spaces.count) new spaces."))}
        } catch {self.error = error.localizedDescription}
    }

    func announceSpace(_ space: Space) {
        toast(AIText.pick("새 공간","New space") + " · " + space.name)
    }
}
