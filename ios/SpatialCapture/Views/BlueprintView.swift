import SwiftUI
import PDFKit
import ImageIO

struct BlueprintView: View {
    let file: URL?
    let mirrored: Bool
    let rotation: Int
    let hasReferencePlan: Bool
    @State private var preview: UIImage?
    @State private var failed = false

    var body: some View {
        GeometryReader { proxy in
            let swapped = rotation % 180 != 0
            let width = swapped ? proxy.size.height : proxy.size.width
            let height = swapped ? proxy.size.width : proxy.size.height
            Group {
                if file != nil {
                    if let preview {
                        Image(uiImage: preview)
                            .resizable()
                            .scaledToFit()
                            .frame(width: width, height: height)
                            .rotationEffect(.degrees(Double(rotation)))
                            .scaleEffect(x: mirrored ? -1 : 1, y: 1)
                            .accessibilityLabel(L10n.text("가져온 평면도"))
                    } else if failed {
                        Label(L10n.text("평면도를 열 수 없어요"), systemImage: "doc.badge.ellipsis")
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView(L10n.text("평면도 준비 중"))
                    }
                } else if hasReferencePlan {
                    #if HOT_LOCAL_REFERENCE && !HOT_STORE
                    ReferenceDiagram(mirrored: mirrored, rotation: rotation)
                        .accessibilityLabel(LocalProject.planLabel)
                    #endif
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "square.dashed")
                            .font(.system(size: 38, weight: .light))
                            .overlay(Image(systemName: "plus").font(.headline))
                            .foregroundStyle(.blue)
                        Text(L10n.text("평면도 없이도 촬영할 수 있어요"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .task(id: file) {
            preview = nil
            failed = false
            guard let file else { return }
            let result = await Self.thumbnail(file)
            guard !Task.isCancelled else { return }
            preview = result
            failed = result == nil
        }
    }

    private nonisolated static func thumbnail(_ url: URL) async -> UIImage? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if url.pathExtension.lowercased() == "pdf" {
            guard let page = PDFDocument(url: url)?.page(at: 0) else { return nil }
            let size = page.bounds(for: .cropBox).size
            let longest = max(size.width, size.height)
            guard longest.isFinite, size.width > 0, size.height > 0 else { return nil }
            return page.thumbnail(of: CGSize(width: size.width / longest * 1024,
                                             height: size.height / longest * 1024), for: .cropBox)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }
}
