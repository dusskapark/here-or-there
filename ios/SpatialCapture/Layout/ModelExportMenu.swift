import SwiftUI
import UniformTypeIdentifiers

/// Resolve the visible parts only when the user chooses a format.
struct ModelExportMenu: View {
    let session: LayoutSession
    @State private var preparing = false
    @State private var shared: SharedModelFile?
    @State private var presentingShare = false
    @State private var document: ExportDocument?
    @State private var saving = false
    @State private var fileType = UTType.data

    var body: some View {
        Menu {
            Section {
                options(share: true)
            }
            Section {
                options(share: false)
            }
        } label: {
            if preparing { ProgressView() }
            else { Label(L10n.text("공유 및 내보내기"), systemImage: "square.and.arrow.up") }
        }
        .accessibilityIdentifier("layout.export")
        .disabled(preparing)
        .sheet(isPresented: $presentingShare, onDismiss: {
            // Closing the sheet with the system close button or a swipe can
            // bypass UIActivityViewController's completion handler.
            shared?.remove()
            shared = nil
        }) {
            if let file = shared {
                ModelActivity(file: file) { error in
                    guard shared?.id == file.id else { return }
                    presentingShare = false
                    if let error { session.problem = error.localizedDescription }
                }
            }
        }
        .fileExporter(isPresented: $saving, document: document, contentTypes: [fileType], defaultFilename: "Layout") { result in
            document = nil
            switch result {
            case .success: UsageAnalytics.track(.modelExported)
            case .failure(let error): session.problem = error.localizedDescription
            }
        } onCancellation: {
            document = nil
        }
    }

    @ViewBuilder private func options(share: Bool) -> some View {
        ForEach(ModelFormat.allCases, id: \.self) { format in
            Button {
                export(format, share: share)
            } label: {
                let title = share
                    ? (format == .glb ? "GLB 공유…" : "USDZ 공유…")
                    : (format == .glb ? "GLB 내보내기…" : "USDZ 내보내기…")
                Label(L10n.text(title), systemImage: format == .glb ? "cube" : "arkit")
            }
            .accessibilityIdentifier("layout." + (share ? "share." : "save.") + format.rawValue)
        }
    }

    private func export(_ format: ModelFormat, share: Bool) {
        guard !preparing else { return }
        preparing = true
        let snapshot = session.exportParts
        Task {
            defer { preparing = false }
            do {
                if share {
                    shared = try await Task.detached(priority: .userInitiated) {
                        try SharedModelFile.write(snapshot, format: format)
                    }.value
                    presentingShare = true
                } else {
                    let bytes = try await Task.detached(priority: .userInitiated) {
                        try format.encode(snapshot)
                    }.value
                    fileType = format == .usdz ? .usdz : ViewerModel.allowedContentTypes[0]
                    document = ExportDocument(bytes: bytes)
                    saving = true
                }
            } catch { session.problem = error.localizedDescription }
        }
    }
}

private struct ExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { ViewerModel.allowedContentTypes }
    let bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

private struct ModelActivity: UIViewControllerRepresentable {
    let file: SharedModelFile
    let finish: (Error?) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, completed, _, error in
            if completed { UsageAnalytics.track(.modelExported) }
            file.remove()
            finish(error)
        }
        return sheet
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
