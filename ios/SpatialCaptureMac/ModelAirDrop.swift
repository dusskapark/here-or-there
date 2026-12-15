import AppKit

/// One private temporary directory per handoff. No project or furniture names in the file name.
struct AirDropModelFile: Sendable {
    let url: URL
    static func write(_ parts: [DrawPart], under root: URL = FileManager.default.temporaryDirectory) throws -> Self {
        let data = try SceneGeometry.exportGLB(parts)
        let folder = root.appendingPathComponent("SpatialModel-" + UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        do {
            let file = folder.appendingPathComponent("Layout-\(Int(Date().timeIntervalSince1970)).glb")
            try data.write(to:file,options:.atomic)
            return Self(url:file)
        } catch {
            try? FileManager.default.removeItem(at:folder)
            throw error
        }
    }
    func remove() {try? FileManager.default.removeItem(at:url.deletingLastPathComponent())}
}

/// AppKit holds its delegate weakly. The studio retains the session until the picker
/// reports completion or cancellation so AirDrop has time to read the local file.
@MainActor final class ModelAirDrop: NSObject, NSSharingServiceDelegate {
    private var file: AirDropModelFile?
    private var service: NSSharingService?
    private weak var studio: Studio?
    init(studio: Studio) {self.studio = studio}

    func present(_ parts: [DrawPart]) async {
        do {
            let item = try await Task.detached(priority:.userInitiated) {
                try AirDropModelFile.write(parts)
            }.value
            file = item
            guard let drop = NSSharingService(named:.sendViaAirDrop),drop.canPerform(withItems:[item.url]) else {
                throw StudioError("AirDrop을 사용할 수 없습니다. Wi-Fi와 Bluetooth를 확인하거나 GLB로 내보내기를 선택하세요.")
            }
            service = drop
            drop.delegate = self
            drop.perform(withItems:[item.url])
        } catch {finish(error)}
    }

    func sharingService(_ sharingService:NSSharingService,didShareItems items:[Any]) {
        finish(nil)
    }
    func sharingService(_ sharingService:NSSharingService,didFailToShareItems items:[Any],error:Error) {
        finish(error)
    }
    private func finish(_ failure: Error?) {
        service?.delegate = nil
        service = nil
        file?.remove()
        file = nil
        studio?.airDrop = nil
        guard let failure else {return}
        let error = failure as NSError
        if error.domain == NSCocoaErrorDomain && error.code == NSUserCancelledError {return}
        studio?.error = failure.localizedDescription
    }
}

extension Studio {
    func sendModelViaAirDrop() {
        guard space != nil, !busy, airDrop == nil else {return}
        let session = ModelAirDrop(studio:self)
        let snapshot = exportParts
        airDrop = session
        Task {await session.present(snapshot)}
    }
}
