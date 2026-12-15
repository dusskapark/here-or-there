import AppKit

/// The picker and sharing services keep their delegates weakly. The document
/// retains this session until cancellation or the selected service finishes.
@MainActor final class ModelSharing: NSObject, @MainActor NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    private weak var studio: Studio?
    private var file: SharedModelFile?
    private var picker: NSSharingServicePicker?
    private var service: NSSharingService?

    init(studio: Studio) { self.studio = studio }

    func present(_ parts: [DrawPart], format: ModelFormat, from view: NSView) async {
        do {
            let item = try await Task.detached(priority: .userInitiated) {
                try SharedModelFile.write(parts, format: format)
            }.value
            file = item
            guard studio != nil, view.window?.isVisible == true else { finish(nil); return }
            let picker = NSSharingServicePicker(items: [item.url])
            self.picker = picker
            picker.delegate = self
            let anchor = NSRect(x: max(0, view.bounds.maxX - 52), y: view.isFlipped ? 0 : view.bounds.maxY - 1, width: 1, height: 1)
            picker.show(relativeTo: anchor, of: view, preferredEdge: .minY)
        } catch { finish(error) }
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, delegateFor sharingService: NSSharingService) -> NSSharingServiceDelegate? {
        self
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        guard let service else { finish(nil); return }
        self.service = service
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        UsageAnalytics.track(.modelExported)
        finish(nil)
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        finish(error)
    }

    private func finish(_ failure: Error?) {
        picker?.delegate = nil
        picker = nil
        service = nil
        file?.remove()
        file = nil
        studio?.sharing = nil
        guard let failure else { return }
        let error = failure as NSError
        if error.domain == NSCocoaErrorDomain && error.code == NSUserCancelledError { return }
        studio?.error = failure.localizedDescription
    }
}

extension Studio {
    func shareModel(_ format: ModelFormat) {
        guard space != nil, !busy, sharing == nil, let view = mirror.view ?? NSApp.keyWindow?.contentView else { return }
        let session = ModelSharing(studio: self)
        let snapshot = exportParts
        sharing = session
        Task { await session.present(snapshot, format: format, from: view) }
    }
}
