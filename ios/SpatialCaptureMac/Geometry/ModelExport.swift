import Foundation
import simd
import zlib

enum ModelFormat: String, CaseIterable, Sendable {
    case glb, usdz

    func encode(_ parts: [DrawPart]) throws -> Data {
        switch self {
        case .glb: return try SceneGeometry.exportGLB(parts)
        case .usdz: return try USDPackage.export(parts)
        }
    }
}

/// A snapshot for one share operation. Never put source paths or user labels in its name.
struct SharedModelFile: Identifiable, Sendable {
    let url: URL
    var id: URL { url }

    static func write(_ parts: [DrawPart], format: ModelFormat, under root: URL = FileManager.default.temporaryDirectory)
        throws -> Self
    {
        let data = try format.encode(parts)
        let folder = root.appendingPathComponent("SpatialModel-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let file = folder.appendingPathComponent("Layout." + format.rawValue)
            #if os(iOS)
                try data.write(to: file, options: [.atomic, .completeFileProtection])
            #else
                try data.write(to: file, options: .atomic)
            #endif
            return Self(url: file)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    func remove() { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
}

/// One self-contained Y-up stage in metres. Flat colours use real Preview Surface
/// materials for Quick Look. Preserve interpolated vertex colours on gradients.
private enum USDPackage {
    private static let limit = (32 << 20) - 256
    private static func vector(_ p: SIMD3<Float>) -> String { "(\(p.x),\(p.y),\(p.z))" }
    private static func rgb(_ c: SIMD4<Float>) -> String { vector([c.x, c.y, c.z]) }

    private struct Batch {
        var vertices: [SurfaceVertex] = []
        var indices: [Int] = []
        var low = SIMD3<Float>(repeating: .infinity)
        var high = SIMD3<Float>(repeating: -.infinity)
        mutating func add(_ vertex: SurfaceVertex) -> Int {
            low = simd_min(low, vertex.position)
            high = simd_max(high, vertex.position)
            vertices.append(vertex)
            return vertices.count - 1
        }
    }
    static func export(_ parts: [DrawPart]) throws -> Data {
        guard !parts.isEmpty else { throw GeometryError.invalid }
        guard parts.count <= 3000 else { throw GeometryError.tooLarge }
        var palette = [SIMD4<Float>: Int]()
        var batches = [Batch()]  // index 0 is the vertex-colour fallback
        var vertexCount = 0
        var indexCount = 0
        for part in parts {
            try Task.checkCancellation()
            let mesh = part.mesh
            let transform = try GeometryTransform(part.transform)
            guard !mesh.indices.isEmpty, mesh.indices.count.isMultiple(of: 3) else { throw GeometryError.invalid }
            indexCount += mesh.indices.count
            guard indexCount <= 4_000_000 else { throw GeometryError.tooLarge }
            var seen = [UInt64: Int]()
            for start in stride(from: 0, to: mesh.indices.count, by: 3) {
                let a = Int(mesh.indices[start])
                let b = Int(mesh.indices[start + 1])
                let c = Int(mesh.indices[start + 2])
                guard max(a, b, c) < mesh.vertices.count else { throw GeometryError.invalid }
                let tint = mesh.vertices[a].color
                var group = 0
                if tint == mesh.vertices[b].color && tint == mesh.vertices[c].color {
                    if let existing = palette[tint] {
                        group = existing
                    } else if palette.count < 256 {
                        group = batches.count
                        palette[tint] = group
                        batches.append(Batch())
                    }
                }
                let triangle = transform.reflected ? SIMD3(a, c, b) : SIMD3(a, b, c)
                for j in 0..<3 {
                    let index = triangle[j]
                    let key = UInt64(group) << 32 | UInt64(index)
                    let mapped: Int
                    if let old = seen[key] {
                        mapped = old
                    } else {
                        vertexCount += 1
                        guard vertexCount <= 800_000 else { throw GeometryError.tooLarge }
                        let v = mesh.vertices[index]
                        guard (0..<4).allSatisfy({ (0...1).contains(v.color[$0]) }) else { throw GeometryError.invalid }
                        mapped = batches[group].add(
                            SurfaceVertex(
                                position: try transform.position(v.position),
                                normal: try transform.normal(v.normal), color: v.color))
                        seen[key] = mapped
                    }
                    batches[group].indices.append(mapped)
                }
            }
        }
        var data = Data()
        func emit(_ text: String) throws {
            data.append(contentsOf: text.utf8)
            guard data.count <= limit else { throw GeometryError.tooLarge }
        }
        func array(_ label: String, count: Int, vertex: Bool = false, element: (Int) -> String) throws {
            try emit(label + " = [")
            var line = ""
            for i in 0..<count {
                if i > 0 { line += "," }
                line += element(i)
                if line.utf8.count > 8192 {
                    try Task.checkCancellation()
                    try emit(line)
                    line = ""
                }
            }
            try emit(line + (vertex ? "] (interpolation = \"vertex\")\n" : "]\n"))
        }
        try emit(
            "#usda 1.0\n(\n defaultPrim = \"Layout\"\n upAxis = \"Y\"\n metersPerUnit = 1\n)\ndef Xform \"Layout\" {\n")
        for (i, batch) in batches.enumerated() where !batch.vertices.isEmpty {
            let color = batch.vertices[0].color
            if i > 0 {
                try emit(
                    """
                    def Material "Paint\(i)" {
                        token outputs:surface.connect = </Layout/Paint\(i)/Shader.outputs:surface>
                        def Shader "Shader" {
                            uniform token info:id = "UsdPreviewSurface"
                            color3f inputs:diffuseColor = \(rgb(color))
                            float inputs:roughness = 0.74
                            float inputs:opacity = \(color.w)
                            token outputs:surface
                        }
                    }
                    def Mesh "Part\(i)" (prepend apiSchemas = ["MaterialBindingAPI"]) {
                        rel material:binding = </Layout/Paint\(i)>

                    """)
            } else {
                try emit("def Mesh \"Part0\" {\n")
            }
            try emit("uniform token subdivisionScheme = \"none\"\nuniform bool doubleSided = true\n")
            try emit("float3[] extent = [\(vector(batch.low)),\(vector(batch.high))]\n")
            try array("int[] faceVertexCounts", count: batch.indices.count / 3) { _ in "3" }
            try array("int[] faceVertexIndices", count: batch.indices.count) { String(batch.indices[$0]) }
            let v = batch.vertices
            try array("point3f[] points", count: v.count) { vector(v[$0].position) }
            try array("normal3f[] normals", count: v.count, vertex: true) { vector(v[$0].normal) }
            try array("color3f[] primvars:displayColor", count: i == 0 ? v.count : 1, vertex: i == 0) { rgb(v[$0].color) }
            try array("float[] primvars:displayOpacity", count: i == 0 ? v.count : 1, vertex: i == 0) {
                String(v[$0].color.w)
            }
            try emit("}\n")
        }
        try emit("}\n")
        return pack(data)
    }

    // USDZ requires a stored ZIP member whose payload starts on a 64-byte boundary.
    // Use a padding extra field, no data descriptor and no additional members.
    private static func pack(_ stage: Data) -> Data {
        let name = Data("Layout.usda".utf8)
        let pad = 64 - 30 - name.count
        let crc = stage.withUnsafeBytes { raw in
            UInt32(crc32(0, raw.bindMemory(to: UInt8.self).baseAddress, UInt32(raw.count)))
        }
        var file = Data()
        func short(_ value: Int) {
            withUnsafeBytes(of: UInt16(value).littleEndian) { file.append(contentsOf: $0) }
        }
        func word(_ value: UInt32) {
            withUnsafeBytes(of: value.littleEndian) { file.append(contentsOf: $0) }
        }
        func member(_ extra: Int) {
            short(20)
            short(0)
            short(0)
            short(0)
            short(33)
            word(crc)
            word(UInt32(stage.count))
            word(UInt32(stage.count))
            short(name.count)
            short(extra)
        }
        word(0x0403_4b50)
        member(pad)
        file.append(name)
        short(0x1986)
        short(pad - 4)
        file.append(Data(count: pad - 4))
        file.append(stage)
        let offset = file.count
        word(0x0201_4b50)
        short(20)
        member(0)
        short(0)
        short(0)
        short(0)
        word(0)
        word(0)
        file.append(name)
        let length = file.count - offset
        word(0x0605_4b50)
        short(0)
        short(0)
        short(1)
        short(1)
        word(UInt32(length))
        word(UInt32(offset))
        short(0)
        return file
    }
}
