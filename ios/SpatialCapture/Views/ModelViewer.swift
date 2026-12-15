import SwiftUI
import UniformTypeIdentifiers
import ImageIO
import WebKit
import ZIPFoundation

/// Only the app's own HTML can run. The selected document is always treated as binary data.
struct ModelViewer: View {
    let projectID: UUID
    let name: String

    init(project: Project) { self.init(projectID: project.id, name: project.name) }
    init(projectID: UUID, name: String) {
        self.projectID = projectID
        self.name = name
    }

    @Environment(\.dismiss) private var dismiss
    private enum Display: Sendable {
        case web(ViewerPage)
        case usdz(USDZPreview)
        var format: String {
            switch self { case .web(let page): page.standalone ? "가구 배치" : "GLB"; case .usdz: "USDZ" }
        }
    }
    @State private var display: Display?
    @State private var imported = false
    @State private var viewpoint = UUID()
    @State private var busy = true
    @State private var picking = false
    @State private var confirmation: Action?
    @State private var failure: String?
    @State private var notice: String?

    private enum Action { case replace, remove }
    private let store = ViewerModelStore()
    private let html = Bundle.main.url(forResource: "SpatialViewer", withExtension: "html")

    var body: some View {
        NavigationStack {
            Group {
                if busy {
                    ProgressView("모델 준비 중…")
                } else if let failure {
                    ContentUnavailableView {
                        Label("3D 모델을 열 수 없어요", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(failure)
                    } actions: {
                        Button("다시 시도") { load() }
                    }
                    .accessibilityIdentifier("model.failure")
                } else if case .web(let page) = display {
                    ViewerWebView(page: page) {
                        failure = "뷰어가 중단됐습니다. 다시 시도하거나 더 작은 GLB를 선택해 주세요."
                    }
                    .id(page.id)
                } else if case .usdz(let preview) = display {
                    USDZCanvas(preview: preview, viewpoint: viewpoint)
                        .id(ObjectIdentifier(preview))
                        .overlay(alignment: .bottom) {
                            Button("시점 초기화", systemImage: "arrow.counterclockwise") { viewpoint = UUID() }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .background(.regularMaterial, in: Capsule())
                                .padding()
                        }
                } else {
                    ContentUnavailableView {
                        Label("완성한 모델 가져오기", systemImage: "cube.transparent")
                    } description: {
                        Text("다운로드한 GLB 또는 USDZ를 이 공간에 저장해 오프라인으로 볼 수 있어요.\n\n촬영 데이터를 삭제해도 모델은 유지돼요. 모델은 이 기기에만 저장되며 백업되지 않아요.")
                    } actions: {
                        VStack(spacing: 12) {
                            importButton.buttonStyle(.borderedProminent)
                            standaloneButton.buttonStyle(.bordered)
                        }
                    }
                }
            }
            .navigationTitle(name + " · " + (display?.format ?? "3D 모델"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                        .accessibilityIdentifier("model.close")
                        .disabled(busy)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if imported {
                        Menu {
                            if case .usdz = display { standaloneButton }
                            if case .web(let page) = display, page.standalone {
                                Button("원래 모델 보기", systemImage: "cube") { load() }
                            }
                            Section {
                                Button("다른 모델로 교체", systemImage: "arrow.triangle.2.circlepath") {
                                    confirmation = .replace
                                }
                                Button("가져온 모델 삭제", systemImage: "trash", role: .destructive) {
                                    confirmation = .remove
                                }
                            } header: { Text("촬영 데이터 삭제 시에도 모델은 유지됩니다.") }
                        } label: { Label("모델 관리", systemImage: "ellipsis.circle") }
                        .disabled(busy)
                        .accessibilityIdentifier("model.manage")
                    } else if !busy && (failure != nil || display != nil) {
                        importButton
                    }
                }
            }
        }
        .task { load() }
        .fileImporter(isPresented: $picking, allowedContentTypes: ViewerModel.allowedContentTypes) { result in
            do { load(importing: try result.get()) }
            catch { notice = error.localizedDescription }
        }
        .alert(confirmation == .remove ? "이 공간의 모델을 삭제할까요?" : "이 공간의 모델을 교체할까요?",
               isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
               presenting: confirmation) { action in
            Button("취소", role: .cancel) {}
            if action == .remove {
                Button("모델 삭제", role: .destructive) { load(removing: true) }
            } else {
                Button("새 파일 선택", role: .destructive) { picking = true }
            }
        } message: { action in
            Text(action == .remove
                 ? "앱에 저장한 모델은 복구할 수 없어요. 원본 파일과 촬영 자료는 유지됩니다."
                 : "선택한 파일을 가져오면 기존 모델이 삭제되며 복구할 수 없어요. 원본 파일과 촬영 자료는 유지됩니다.")
        }
        .alert("모델 파일 확인", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("확인") {}
        } message: { Text(notice ?? "") }
    }

    private var standaloneButton: some View {
        Button("가구 배치", systemImage: "sofa") {
            busy = true
            let id = projectID, title = name
            Task {
                defer { busy = false }
                do {
                    guard let html else { throw ModelProblem.missingViewer }
                    let page = try await Task.detached(priority: .userInitiated) {
                        try ViewerPage(html: html, name: title, projectID: id, model: nil)
                    }.value
                    display = .web(page)
                } catch { notice = error.localizedDescription }
            }
        }.accessibilityIdentifier("model.planner")
    }

    private var importButton: some View {
        Button("모델 가져오기", systemImage: "square.and.arrow.down") { picking = true }
            .accessibilityIdentifier("model.import")
    }

    @MainActor private func load(importing source: URL? = nil, removing: Bool = false) {
        busy = true
        let id = projectID, title = name
        Task {
            defer { busy = false; imported = store.hasFile(for: id) }
            do {
                display = try await Task.detached(priority: .userInitiated) { [store, html] () throws -> Display? in
                    if removing { try store.remove(for: id) }
                    guard let file = source ?? store.file(for: id) else { return nil }
                    let model = try ViewerModel(reading: file)
                    let result: Display
                    switch model.format {
                    case .glb:
                        guard let html else { throw ModelProblem.missingViewer }
                        result = .web(try ViewerPage(html: html, name: title, projectID: id, model: model))
                    case .usdz:
                        guard let preview = model.preview else { throw ModelProblem.invalidUSDZ }
                        result = .usdz(preview)
                    }
                    if source != nil { try store.save(model, for: id) }
                    return result
                }.value
                failure = nil
            } catch {
                if source != nil || (removing && store.hasFile(for: id)) {
                    notice = error.localizedDescription
                } else {
                    display = nil
                    failure = error.localizedDescription
                }
            }
        }
    }
}

/// Renders the validated in-memory copy without touching projects, photos or the planner.
struct IncomingModelPreview: View {
    let model: ViewerModel
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var page: ViewerPage?
    @State private var viewpoint = UUID()
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Group {
                if let failure {
                    ContentUnavailableView("3D 모델을 열 수 없어요", systemImage: "exclamationmark.triangle",
                                           description: Text(failure))
                } else if let preview = model.preview {
                    USDZCanvas(preview: preview, viewpoint: viewpoint)
                } else if let page {
                    ViewerWebView(page: page) { failure = String(localized: "미리보기를 다시 열어 주세요.") }
                } else {
                    ProgressView("모델 준비 중…")
                }
            }
            .navigationTitle("3D 미리보기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }.accessibilityIdentifier("link.preview.close")
                }
            }
        }
        .task {
            guard model.format == .glb, page == nil else { return }
            do {
                guard let html = Bundle.main.url(forResource: "SpatialViewer", withExtension: "html") else {
                    throw ModelProblem.missingViewer
                }
                page = try await Task.detached(priority: .userInitiated) { [title, model] in
                    try ViewerPage(html: html, name: title, projectID: nil, model: model)
                }.value
            } catch { failure = error.localizedDescription }
        }
    }
}

private enum ModelProblem: LocalizedError {
    case missingViewer, invalid, tooLarge, unsupported, invalidUSDZ, invalidFile

    var errorDescription: String? {
        switch self {
        case .missingViewer: "이 앱 빌드에는 오프라인 뷰어(SpatialViewer.html)가 없습니다. 뷰어가 포함된 빌드를 설치해 주세요."
        case .invalid: "유효한 GLB 2.0 파일이 아닙니다. 3D 메쉬가 포함된 파일을 선택해 주세요."
        case .invalidFile: "이 기기의 GLB 또는 USDZ 파일을 선택해 주세요."
        case .invalidUSDZ: "지원하지 않는 USDZ입니다. 외부 참조 없이 모델과 텍스처를 함께 저장한 USDZ를 선택해 주세요."
        case .tooLarge: "최대 32 MiB의 모델을 열 수 있습니다. 모델이나 텍스처를 줄여 주세요."
        case .unsupported: "모든 자료가 한 파일에 들어 있는 정적 GLB를 선택해 주세요. 외부 링크, 압축 메쉬와 애니메이션은 지원하지 않아요."
        }
    }
}

private struct ViewerPage: Identifiable, Sendable {
    let id = UUID()
    let html: String
    let script: String

    let standalone: Bool

    let previewOnly: Bool

    init(html url: URL, name: String, projectID: UUID?, model: ViewerModel?) throws {
        previewOnly = projectID == nil
        standalone = model == nil
        var source = try String(contentsOf: url, encoding: .utf8)
        guard let head = source.range(of: "<head>", options: .caseInsensitive) else { throw ModelProblem.missingViewer }
        // Apply the policy before any bundled script. Blob URLs are needed for embedded textures.
        source.insert(contentsOf: """
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; base-uri 'none'; form-action 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src blob: data:; connect-src blob: data:; font-src data:">
        """, at: head.upperBound)
        html = source
        guard let projectID else {
            guard let model else { throw ModelProblem.invalidFile }
            script = try ViewerModel.script(name: name, projectID: nil, model: model, planner: nil, captures: [])
            return
        }
        let planner = ViewerPlannerStore()
        // A viewer can be reopened immediately after an edit in a different project.
        let saved = ViewerPlannerStore.queue.sync { planner.read() }
        script = try ViewerModel.script(name: name, projectID: projectID, model: model,
                                        planner: saved, captures: planner.captures(for: projectID))
    }
}

private struct ViewerWebView: UIViewRepresentable {
    let page: ViewerPage
    let failed: () -> Void

    func makeCoordinator() -> Delegate { Delegate(failed: failed) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        if !page.previewOnly {
            config.userContentController.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "savePlanner")
            config.userContentController.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "lookupIkea")
        }
        config.userContentController.addUserScript(WKUserScript(
            source: page.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.allowsLinkPreview = false
        web.loadHTMLString(page.html, baseURL: nil)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: Delegate) {
        web.navigationDelegate = nil
        web.stopLoading()
        web.configuration.userContentController.removeScriptMessageHandler(forName: "savePlanner", contentWorld: .page)
        web.configuration.userContentController.removeScriptMessageHandler(forName: "lookupIkea", contentWorld: .page)
        coordinator.productLookup?.cancel()
        web.configuration.userContentController.removeAllUserScripts()
    }

    @MainActor final class Delegate: NSObject, WKNavigationDelegate, WKScriptMessageHandlerWithReply {
        private var initial = true
        var productLookup: Task<Void, Never>?
        private let failed: () -> Void
        init(failed: @escaping () -> Void) { self.failed = failed }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                                   replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
            if !initial, message.frameInfo.isMainFrame, message.name == "lookupIkea",
               let url = message.body as? String {
                productLookup?.cancel()
                productLookup = Task {
                    do {
                        let text = try await IkeaProductPage.fetch(url)
                        replyHandler(text, nil)
                    } catch { replyHandler(nil, "IKEA 상품 정보를 읽을 수 없습니다.") }
                }
                return
            }
            guard !initial, message.frameInfo.isMainFrame, message.name == "savePlanner",
                  let value = message.body as? String, value.utf8.count <= ViewerPlannerStore.limit else {
                replyHandler(nil, "저장할 배치 데이터를 확인해 주세요. 최대 2 MiB까지 저장할 수 있어요.")
                return
            }
            // Queue writes in arrival order, including rapid edits and closing the viewer.
            ViewerPlannerStore.queue.async {
                do {
                    try ViewerPlannerStore().save(value)
                    DispatchQueue.main.async { replyHandler(true, nil) }
                } catch {
                    DispatchQueue.main.async { replyHandler(nil, "이 기기에 가구 배치를 저장할 수 없어요.") }
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            let allow = initial && action.targetFrame?.isMainFrame == true && action.request.url?.absoluteString == "about:blank"
            if allow { initial = false }
            decisionHandler(allow ? .allow : .cancel)
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed() }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed() }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed() }
    }
}

private enum ViewerFiles {
    static var testRoot: URL? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-LibraryUITest"), args.indices.contains(i + 1),
           let id = UUID(uuidString: args[i + 1]) {
            return FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString)
        }
        #endif
        return nil
    }

    static var base: URL {
        testRoot ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static func prepare(_ root: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.complete])
        var folder = root
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)
    }
}

/// One protected planner document for all spaces. Project keys live in the JS state.
/// Measurement candidates are supplied from the current capture on every open.
struct ViewerPlannerStore: Sendable {
    static let limit = 2 * 1024 * 1024
    fileprivate static let queue = DispatchQueue(label: "SpatialCapture.planner", qos: .userInitiated)
    private let root: URL
    private let scans: CaptureStore
    private var file: URL { root.appendingPathComponent("planner.json") }

    init(root: URL? = nil, scans: CaptureStore? = nil) {
        self.root = root ?? ViewerFiles.base.appendingPathComponent("SpatialPlanner", isDirectory: true)
        self.scans = scans ?? CaptureStore(root: ViewerFiles.testRoot)
    }

    func read() -> String? {
        guard let bytes = try? Self.readBounded(file, maxBytes: Self.limit),
              (try? JSONSerialization.jsonObject(with: bytes)) is [String: Any] else { return nil }
        return String(data: bytes, encoding: .utf8)
    }

    func save(_ json: String) throws {
        guard json.utf8.count <= Self.limit else { throw CocoaError(.fileWriteOutOfSpace) }
        let data = Data(json.utf8)
        guard try JSONSerialization.jsonObject(with: data) is [String: Any] else { throw CocoaError(.fileWriteUnknown) }
        try ViewerFiles.prepare(root)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
    }

    private static func readBounded(_ url: URL, maxBytes: Int) throws -> Data {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let values = try url.resourceValues(forKeys: keys)
        guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? 0) <= maxBytes else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: maxBytes + 1), data.count <= maxBytes else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return data
    }

    func captures(for id: UUID) -> [[String: Any]] {
        guard let project = try? scans.load(id) else { return [] }
        var remaining = 48 * 1024 * 1024
        return project.roomPlans.prefix(32).map { plan -> [String: Any] in
            guard plan.file.hasPrefix("rooms/"), plan.file.hasSuffix(".json"),
                  let data = try? Self.readBounded(scans.url(plan.file, in: project), maxBytes: min(remaining, 8 * 1024 * 1024))
            else { return [:] }
            remaining -= data.count
            guard let room = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
            // Send only the geometry fields needed by the local planner, never the encoded
            // core model, project manifest, photos, camera poses or source identifiers.
            func rows(_ key: String, limit: Int) -> [[String: Any]] {
                let rows = room[key] as? [[String: Any]] ?? []
                return rows.count <= limit ? rows : []
            }
            let objects = rows("objects", limit: 512).map { object -> [String: Any] in
                var filtered = object.filter { ["dimensions", "transform"].contains($0.key) }
                for key in ["category", "confidence"] {
                    filtered[key] = (object[key] as? [String: Any])?.keys.first ?? object[key] as? String
                }
                filtered["attributes"] = (object["attributes"] as? [String: String])?.filter {
                    ["StorageType", "TableType"].contains($0.key)
                }
                return filtered
            }
            let floors = rows("floors", limit: 32).map { floor in
                floor.filter { ["transform", "polygonCorners"].contains($0.key) }
            }
            var result: [String: Any] = ["objects": objects, "floors": floors]
            for key in ["walls", "doors", "windows", "openings"] {
                result[key] = rows(key, limit: key == "walls" ? 512 : 128).map { surface in
                    surface.filter { ["dimensions", "transform"].contains($0.key) }
                }
            }
            return result
        }
    }
}

/// Separate from CaptureStore's manifests, scan deletion and archives.
struct ViewerModelStore: Sendable {
    private static let mutations = NSLock()
    private let root: URL

    init(root: URL? = nil) {
        self.root = root ?? ViewerFiles.base.appendingPathComponent("SpatialModels", isDirectory: true)
    }

    private func url(_ id: UUID, _ format: ViewerModel.Format) -> URL {
        root.appendingPathComponent(id.uuidString).appendingPathExtension(format.rawValue)
    }
    func hasFile(for id: UUID) -> Bool { file(for: id) != nil }
    func file(for id: UUID) -> URL? {
        ViewerModel.Format.allCases.map { url(id, $0) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
    func remove(for id: UUID) throws {
        Self.mutations.lock()
        defer { Self.mutations.unlock() }
        // Remove both formats if the app was interrupted between a write and cleanup.
        for format in ViewerModel.Format.allCases {
            let path = url(id, format)
            if FileManager.default.fileExists(atPath: path.path) { try removeFile(path) }
        }
    }

    private func removeFile(_ path: URL) throws {
        guard try path.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw ModelProblem.invalidFile
        }
        try FileManager.default.removeItem(at: path)
    }

    func save(_ model: ViewerModel, for id: UUID) throws {
        Self.mutations.lock()
        defer { Self.mutations.unlock() }
        try ViewerFiles.prepare(root)
        let destination = url(id, model.format)
        let previous = url(id, model.format == .glb ? .usdz : .glb)
        try model.bytes.write(to: destination, options: [.atomic, .completeFileProtection])
        if FileManager.default.fileExists(atPath: previous.path) {
            do { try removeFile(previous) }
            catch {
                try? removeFile(destination)
                throw error
            }
        }
    }
}

/// Import a bounded snapshot before replacing a previous model. Never retain the provider's URL.
struct ViewerModel: Sendable {
    static let maximumBytes = 32 * 1024 * 1024
    enum Format: String, Sendable, CaseIterable { case glb, usdz }
    static let allowedContentTypes: [UTType] = [
        UTType(filenameExtension: "glb") ?? UTType(importedAs: "org.khronos.glb", conformingTo: .data), .usdz
    ]
    let format: Format
    let bytes: Data
    let sampleLayout: Bool
    let preview: USDZPreview?

    init(reading url: URL) throws {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
              let kind = Format(rawValue: url.pathExtension.lowercased()) else { throw ModelProblem.invalidFile }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else { throw ModelProblem.invalidFile }
        guard (info.fileSize ?? 0) <= Self.maximumBytes else { throw ModelProblem.tooLarge }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try self.init(bytes: file.read(upToCount: Self.maximumBytes + 1) ?? Data(), format: kind)
    }

    init(bytes: Data, format: Format = .glb) throws {
        guard bytes.count <= Self.maximumBytes else { throw ModelProblem.tooLarge }
        self.format = format
        if format == .usdz {
            do {
                try USDZ.validate(bytes)
                self.preview = try USDZPreview(data: bytes)
            } catch { throw ModelProblem.invalidUSDZ }
            self.bytes = bytes
            self.sampleLayout = false
            return
        }
        preview = nil
        func word(_ offset: Int) -> Int {
            bytes.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
        }
        guard bytes.count >= 32, word(0) == 0x46546C67, word(4) == 2, word(8) == bytes.count,
              word(16) == 0x4E4F534A else { throw ModelProblem.invalid }
        let metadata = word(12), binary = metadata + 28
        guard metadata > 0, metadata <= 4 * 1024 * 1024, metadata % 4 == 0, binary < bytes.count,
              word(binary - 4) == 0x004E4942, word(binary - 8) == bytes.count - binary, bytes.count % 4 == 0,
              let document = try? JSONDecoder().decode(GLTF.self, from: bytes.dropFirst(20).prefix(metadata))
        else { throw ModelProblem.invalid }
        self.sampleLayout = try document.validate(binary: bytes.dropFirst(binary))
        self.bytes = bytes
    }

    func script(name: String, projectID: UUID, planner: String? = nil, captures: [[String: Any]] = []) throws -> String {
        try Self.script(name: name, projectID: projectID, model: self, planner: planner, captures: captures)
    }

    static func script(name: String, projectID: UUID?, model: ViewerModel?,
                       planner: String?, captures: [[String: Any]]) throws -> String {
        if let model, model.format != .glb { throw ModelProblem.invalidFile }
        let payload: [String: Any] = [
            "name": name, "sampleLayout": model?.sampleLayout ?? false, "model": model?.bytes.base64EncodedString() ?? "",
            "projectID": projectID?.uuidString as Any? ?? NSNull(), "previewOnly": projectID == nil,
            "planner": planner as Any? ?? NSNull(), "captures": captures
        ]
        let json = try JSONSerialization.data(withJSONObject: payload, options: [.withoutEscapingSlashes])
        // A user script is not HTML. Escape markup and line separators as an additional precaution.
        let literal = String(decoding: json, as: UTF8.self)
            .replacingOccurrences(of: "<", with: "\\u003C")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        return "window.SpatialViewer=Object.freeze(" + literal + ");"
    }
}

/// Static, self-contained glTF 2.0 subset. Check ranges before passing bytes to the WebGL loader.
private struct GLTF: Decodable {
    struct Asset: Decodable { let version: String }
    struct Buffer: Decodable { let byteLength: Int; let uri: String? }
    struct View: Decodable { let buffer, byteLength: Int; let byteOffset, byteStride: Int? }
    struct Image: Decodable { let bufferView: Int?; let mimeType, uri: String? }
    struct Accessor: Decodable {
        let bufferView, componentType, count: Int
        let byteOffset: Int?
        let type: String
        let sparse: Ignored?
    }
    struct Primitive: Decodable {
        let attributes: [String: Int]
        let indices, mode: Int?
        let targets: [Ignored]?
    }
    struct Mesh: Decodable { let primitives: [Primitive] }
    struct Node: Decodable {
        struct Extras: Decodable { let layer: String? }
        let name: String?
        let mesh: Int?
        let extras: Extras?
        let children: [Int]?
    }
    struct Scene: Decodable { let nodes: [Int] }
    struct Ignored: Decodable {}
    let asset: Asset
    let scene: Int?
    let scenes: [Scene]
    let nodes: [Node]
    let meshes: [Mesh]
    let buffers: [Buffer]
    let bufferViews: [View]
    let accessors: [Accessor]
    let images: [Image]?
    let animations, skins: [Ignored]?
    let extensionsUsed, extensionsRequired: [String]?

    func validate(binary: Data) throws -> Bool {
        guard asset.version == "2.0", buffers.count == 1, buffers[0].uri == nil,
              (animations ?? []).isEmpty, (skins ?? []).isEmpty,
              (extensionsRequired ?? []).isEmpty,
              !(extensionsUsed ?? []).contains(where: { $0.contains("compression") || $0.contains("instancing") })
        else { throw ModelProblem.unsupported }
        let size = buffers[0].byteLength
        guard size > 0, size <= binary.count, binary.count - size < 4, nodes.count <= 10_000 else { throw ModelProblem.invalid }
        for view in bufferViews {
            let start = view.byteOffset ?? 0
            guard view.buffer == 0, start >= 0, start < size, view.byteLength > 0, view.byteLength <= size - start else {
                throw ModelProblem.invalid
            }
        }
        let dimensions = ["SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4]
        let widths = [5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4]
        for entry in accessors {
            guard entry.sparse == nil, bufferViews.indices.contains(entry.bufferView),
                  let n = dimensions[entry.type], let width = widths[entry.componentType] else { throw ModelProblem.unsupported }
            let view = bufferViews[entry.bufferView], offset = entry.byteOffset ?? 0
            let stride = view.byteStride ?? n * width
            guard offset >= 0, offset < view.byteLength, entry.count > 0, entry.count <= 8_000_000,
                  stride >= n * width, stride <= 252, stride % width == 0,
                  ((view.byteOffset ?? 0) + offset) % width == 0,
                  (entry.count - 1) * stride + n * width <= view.byteLength - offset else { throw ModelProblem.invalid }
        }
        for mesh in meshes {
            guard !mesh.primitives.isEmpty else { throw ModelProblem.invalid }
            for part in mesh.primitives {
                guard (part.targets ?? []).isEmpty, [4, 5, 6].contains(part.mode ?? 4),
                      let position = part.attributes["POSITION"], accessors.indices.contains(position),
                      accessors[position].componentType == 5126, accessors[position].type == "VEC3",
                      accessors[position].count >= 3, part.attributes.values.allSatisfy({
                          accessors.indices.contains($0) && accessors[$0].count == accessors[position].count
                      }) else { throw ModelProblem.invalid }
                if let index = part.indices {
                    guard accessors.indices.contains(index), accessors[index].type == "SCALAR",
                          accessors[index].count >= 3, [5121, 5123, 5125].contains(accessors[index].componentType)
                    else { throw ModelProblem.invalid }
                }
            }
        }
        try checkTextures(binary)
        let active = scene ?? 0
        guard scenes.indices.contains(active), scenes.count <= 64 else { throw ModelProblem.invalid }
        var layers: [String: String] = [:]
        for (index, scene) in scenes.enumerated() {
            var seen = Set<Int>(), hasMesh = false
            func visit(_ id: Int, depth: Int) throws {
                guard depth < 128, nodes.indices.contains(id), seen.insert(id).inserted else { throw ModelProblem.invalid }
                let node = nodes[id]
                if let mesh = node.mesh {
                    guard meshes.indices.contains(mesh) else { throw ModelProblem.invalid }
                    hasMesh = true
                    if index == active, let name = node.name { layers[name] = node.extras?.layer }
                }
                for child in node.children ?? [] { try visit(child, depth: depth + 1) }
            }
            for root in scene.nodes { try visit(root, depth: 0) }
            if index == active && !hasMesh { throw ModelProblem.invalid }
        }
        return layers["foundation_base"] == "base" && layers["loft_floor_loft"] == "loft"
            && layers["kitchen_cabinetry_fixed"] == "fixed" && layers["living_sofa_furniture"] == "furniture"
    }

    private func checkTextures(_ binary: Data) throws {
        var pixels = 0
        for image in images ?? [] {
            guard image.uri == nil, let i = image.bufferView, bufferViews.indices.contains(i),
                  let mime = image.mimeType, ["image/png", "image/jpeg"].contains(mime) else { throw ModelProblem.unsupported }
            let view = bufferViews[i]
            let contents = binary.dropFirst(view.byteOffset ?? 0).prefix(view.byteLength)
            guard let source = CGImageSourceCreateWithData(contents as CFData, nil),
                  CGImageSourceGetType(source) as String? == (mime == "image/png" ? "public.png" : "public.jpeg"),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
                  (1...4096).contains(w), (1...4096).contains(h) else { throw ModelProblem.invalid }
            pixels += w * h
            if pixels > 24_000_000 { throw ModelProblem.tooLarge }
        }
    }
}

/// A single USD layer plus embedded textures. No files are unpacked to disk.
/// SceneKit handles binary crate semantics. Only text-layer dependencies can be
/// enumerated here, so this is a container check, not a complete USD validator.
private enum USDZ {
    static func validate(_ data: Data) throws {
        let invalid = ModelProblem.invalidUSDZ
        guard data.count > 64, data.starts(with: [0x50, 0x4b, 3, 4]) else { throw invalid }
        let archive = try Archive(data: data, accessMode: .read, pathEncoding: nil)
        var paths = Set<String>(), offset = 0
        var textLayer: String?
        for entry in archive {
            let path = entry.path
            let ext = (path as NSString).pathExtension.lowercased()
            let root = offset == 0
            guard entry.type == .file, !entry.isCompressed, entry.uncompressedSize == entry.compressedSize,
                  entry.uncompressedSize > 0, entry.uncompressedSize <= data.count,
                  paths.count < 256, paths.insert(path).inserted,
                  path.rangeOfCharacter(from: CharacterSet(charactersIn: ":\\%?#@").union(.controlCharacters)) == nil,
                  !path.components(separatedBy: "/").contains(where: { ["", ".", ".."].contains($0) }),
                  root ? (["usd", "usda", "usdc"].contains(ext) && !path.contains("/"))
                       : ["jpg", "jpeg", "png", "exr", "avif"].contains(ext) else { throw invalid }

            // Match the physical order and names to the directory SceneKit will see.
            guard offset + 30 <= data.count else { throw invalid }
            let header = data.dropFirst(offset)
            func short(_ index: Int) -> Int {
                header.withUnsafeBytes { Int(UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: index, as: UInt16.self))) }
            }
            let start = offset + 30 + short(26) + short(28)
            guard header.starts(with: [0x50, 0x4b, 3, 4]), short(6) & 9 == 0,
                  header.dropFirst(30).prefix(short(26)).elementsEqual(path.utf8),
                  start % 64 == 0, start + Int(entry.uncompressedSize) <= data.count else { throw invalid }
            offset = start + Int(entry.uncompressedSize)
            let checksum = try archive.extract(entry) { _ in }
            guard checksum == entry.checksum else { throw invalid }
            guard root else { continue }
            let layer = data.dropFirst(start).prefix(Int(entry.uncompressedSize))
            if ext != "usdc", layer.starts(with: "#usda 1.0".utf8) {
                guard let text = String(data: layer, encoding: .utf8), text.contains("def ") else { throw invalid }
                textLayer = text
            } else {
                guard ext != "usda", layer.count >= 96, layer.starts(with: "PXR-USDC".utf8),
                      !["https://", "http://", "file://", "../"].contains(where: { layer.range(of: Data($0.utf8)) != nil })
                else { throw invalid }
            }
        }
        guard !paths.isEmpty, data.dropFirst(offset).starts(with: [0x50, 0x4b, 1, 2]) else { throw invalid }
        if let textLayer {
            // Accept only package-local asset literals such as @./textures/stone.png@.
            let parts = textLayer.components(separatedBy: "@")
            guard !parts.count.isMultiple(of: 2) else { throw invalid }
            for i in stride(from: 1, to: parts.count, by: 2) {
                let path = parts[i].hasPrefix("./") ? String(parts[i].dropFirst(2)) : parts[i]
                guard paths.contains(path) else { throw invalid }
            }
        }
    }
}
