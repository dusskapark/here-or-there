import AppKit

/// Only the visible geometry crosses the share boundary. Keep project data out
/// of both the poster and document, including user-entered names and URLs.
struct LayoutPreview: Sendable {
    let parts: [DrawPart]
    let plan: Bool
    let poster: Data

    @MainActor init(parts: [DrawPart], plan: Bool, floorY: Float) throws {
        guard !parts.isEmpty else { throw GeometryError.invalid }
        self.parts = parts
        self.plan = plan
        let image = try MetalViewport.snapshot(parts:parts, selected:nil, warnings:[], plan:plan,
                                               zoom:1, floorY:floorY, size:CGSize(width:1440,height:900))
        guard let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data:data),
              let jpeg = bitmap.representation(using:.jpeg, properties:[.compressionFactor:0.85]) else {
            throw StudioError("배치안 미리보기 이미지를 만들지 못했습니다.")
        }
        poster = jpeg
    }

    func html() throws -> Data { try package().html }

    // The local handoff writes the exact same GLB as the embedded preview.
    func package(portable: Bool = false) throws -> (model: Data, html: Data) {
        let resource = portable ? "Viewer" : "LayoutPreview"
        guard let url = Bundle.main.url(forResource:resource, withExtension:"html") else {
            throw StudioError("공유용 뷰어를 찾을 수 없습니다.")
        }
        let template = try Data(contentsOf:url)
        guard let slot = template.range(of:Data("<!--LAYOUT-->".utf8)) else {
            throw StudioError("공유용 뷰어를 읽을 수 없습니다.")
        }
        let glb = try SceneGeometry.exportGLB(parts)
        // Foundation .zlib produces raw DEFLATE for fflate.inflateSync.
        let packed = try (glb as NSData).compressed(using:.zlib) as Data
        var result = Data(capacity:template.count + (packed.count + poster.count) * 4/3 + 512)
        result.append(template[..<slot.lowerBound])
        result.append(Data(#"<div id="cover"><img alt="3D" src="data:image/jpeg;base64,"#.utf8))
        result.append(poster.base64EncodedData())
        result.append(Data("""
        "><p>3D로 보려면 이 파일을 브라우저에서 여세요.<span>Open this file in a browser for an interactive view.</span></p></div>
        <script type="application/octet-stream" id="layout" data-plan="\(plan ? 1 : 0)" data-bytes="\(glb.count)">
        """.utf8))
        result.append(packed.base64EncodedData())
        result.append(Data("</script>".utf8))
        result.append(template[slot.upperBound...])
        return (glb, result)
    }
}
