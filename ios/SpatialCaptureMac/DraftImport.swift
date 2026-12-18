import Foundation

/// A saved draft keeps its generated GLB. Only its matching scan supplies the
/// title, furniture candidates and photos. Different walks have independent origins.
private struct DraftImport {
    let spaces: [Space]
    let firstModel: [SurfaceMesh]

    static func read(_ jobs: [LocalModelJob], store: ModelStore, disk: StudioDisk) throws -> Self {
        let invalid = StudioError(AIText.pick("촬영 구간과 복원 결과가 일치하지 않습니다. 원본 ZIP을 확인하세요.",
                                               "This result does not match the scan section. Check the original ZIP."))
        guard let capture = jobs.first?.capture, let count = jobs.first?.receipt?.roomCount,
              count > 0, jobs.allSatisfy({ $0.capture == capture && $0.receipt?.roomCount == count }),
              (jobs.count == 1 && jobs[0].isHome) ||
                (jobs.allSatisfy({ !$0.isHome }) && Set(jobs.compactMap { $0.receipt?.room }).count == jobs.count) else {throw invalid}
        let snapshot: CaptureCopy
        do {
            snapshot = try CaptureCopy {try store.copyCapture(capture,roomCount:count,to:$0)}
        } catch {
            throw StudioError(AIText.pick(
                "원본 촬영 ZIP을 확인하거나 복사할 수 없습니다. 원본과 여유 공간을 확인하세요. 파일을 옮겼다면 여기저기에서 원본 ZIP을 다시 여세요.",
                "The original scan ZIP could not be verified or copied. Check disk space and reopen the original ZIP in Here or There if it moved."))
        }
        let rooms = try Measurements.read(snapshot.url)
        let sections = rooms.filter(CaptureEngine.hasStructure)
        guard sections.count == count else {throw invalid}
        var additions = [Space](), first = [SurfaceMesh]()
        try disk.prepare()
        do {
            for job in jobs.sorted(by: { ($0.receipt?.room ?? 0) < ($1.receipt?.room ?? 0) }) {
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
                          let draft = try? store.draft(job.id,capture:capture,room:n,roomCount:count) else {throw invalid}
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
            return Self(spaces:additions, firstModel:first)
        } catch {
            remove(additions,from:disk)
            throw error
        }
    }

    static func remove(_ spaces: [Space], from disk: StudioDisk) {
        for space in spaces {
            try? FileManager.default.removeItem(at:disk.photos(space.id))
            try? FileManager.default.removeItem(at:disk.model(space.id))
        }
    }
}

extension Studio {
    func openDrafts(_ jobs: [LocalModelJob], store: ModelStore = ModelStore()) async {
        guard !busy else {return}
        guard canPersist else {error = L10n.text("기존 공간 목록을 열 수 없어 새 공간을 추가하지 못했습니다."); return}
        busy = true
        defer {busy = false}
        let folder = disk
        do {
            let result = try await Task.detached(priority:.userInitiated) {
                try DraftImport.read(jobs,store:store,disk:folder)
            }.value
            var additions = result.spaces
            if jobs.first?.isHome == true, let name = additions.first?.name {
                let names = Set(index.spaces.map(\.name))
                var number = 2
                while names.contains(additions[0].name) {
                    let suffix = " (\(number))"
                    additions[0].name = String(name.prefix(240 - suffix.count)) + suffix
                    number += 1
                }
            }
            guard let first = additions.first else {return}
            var updated = index
            updated.spaces.append(contentsOf:additions)
            updated.selected = first.id
            do {try disk.persist(updated)}
            catch {
                DraftImport.remove(result.spaces,from:disk)
                throw error
            }
            index = updated
            activate(first,models:result.firstModel,persistSelection:false)
            toast(jobs.first?.isHome == true ? L10n.text("전체 공간을 촬영 원본과 함께 열었습니다.") : L10n.text("촬영 {0}개 구간을 원본과 함께 열었습니다.", result.spaces.count))
        } catch {self.error = error.localizedDescription}
    }
}
