import Foundation
import simd

enum SceneGeometry {
    static let layers: Set<String> = ["base", "low", "upper", "fixed", "loft", "loftProps", "furniture"]

    static func loadGLB(_ data: Data) throws -> [SurfaceMesh] {
        try data.withUnsafeBytes { raw in
            func word(_ offset: Int) -> Int { Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
            guard (32...64 * 1024 * 1024).contains(raw.count), raw.count % 4 == 0, word(0) == 0x46546C67,
                  word(4) == 2, word(8) == raw.count, word(16) == 0x4E4F534A else { throw GeometryError.invalid }
            let metadata = word(12), offset = metadata + 28
            guard metadata > 0, metadata <= 4 * 1024 * 1024, metadata % 4 == 0, offset < raw.count,
                  word(offset - 8) == raw.count - offset, word(offset - 4) == 0x004E4942,
                  let glb = try? JSONDecoder().decode(StaticGLB.self, from: data.dropFirst(20).prefix(metadata))
            else { throw GeometryError.invalid }
            return try glb.decode(UnsafeRawBufferPointer(rebasing: raw[offset...]))
        }
    }
}

enum GeometryError: LocalizedError {
    case invalid, unsupported, tooLarge
    var errorDescription: String? {
        switch self {
        case .invalid: L10n.text("3D 모델의 구조나 좌표가 올바르지 않습니다.")
        case .unsupported: L10n.text("외부 리소스, 압축, 애니메이션 없는 GLB 2.0 삼각형 모델을 사용해 주세요.")
        case .tooLarge: L10n.text("모델이 너무 큽니다. 가구나 모델의 복잡도를 줄여 주세요.")
        }
    }
}

/// Bake the transform once, including nonuniform scale, reflected winding and normal matrix.
struct GeometryTransform {
    let matrix: simd_float4x4
    let normalMatrix: simd_float3x3
    let reflected: Bool

    init(_ m: simd_float4x4) throws {
        let linear = simd_float3x3(m.columns.0.xyz, m.columns.1.xyz, m.columns.2.xyz)
        let d = simd_determinant(linear)
        guard d.isFinite, abs(d) > 1e-20, m.columns.0.w == 0, m.columns.1.w == 0,
              m.columns.2.w == 0, m.columns.3.w == 1 else { throw GeometryError.invalid }
        matrix = m
        normalMatrix = simd_transpose(simd_inverse(linear))
        reflected = d < 0
    }

    func position(_ point: SIMD3<Float>) throws -> SIMD3<Float> {
        let p = (matrix * SIMD4(point, 1)).xyz
        guard abs(p.x) <= 100_000, abs(p.y) <= 100_000, abs(p.z) <= 100_000 else { throw GeometryError.invalid }
        return p
    }

    func normal(_ vector: SIMD3<Float>) throws -> SIMD3<Float> {
        let n = simd_normalize(normalMatrix * vector)
        guard n.x.isFinite, n.y.isFinite, n.z.isFinite else { throw GeometryError.invalid }
        return n
    }
}

private extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}

private struct StaticGLB: Decodable {
    struct Asset: Decodable { let version: String }
    struct Unsupported: Decodable {}
    struct Buffer: Decodable { let byteLength: Int; let uri: String? }
    struct View: Decodable { let buffer, byteLength: Int; let byteOffset, byteStride: Int? }
    struct Accessor: Decodable {
        let bufferView, componentType, count: Int
        let type: String
        let byteOffset: Int?
        let sparse: Unsupported?
        let normalized: Bool?
    }
    struct Material: Decodable {
        struct PBR: Decodable { let baseColorFactor: [Float]? }
        let pbrMetallicRoughness: PBR?
        let alphaMode: String?
    }
    struct Mesh: Decodable {
        struct Primitive: Decodable {
            let attributes: [String: Int]
            let indices, material, mode: Int?
            let targets: [Unsupported]?
        }
        let primitives: [Primitive]
    }
    struct Node: Decodable {
        struct Extras: Decodable { let layer: String? }
        let name: String?
        let extras: Extras?
        let mesh, skin: Int?
        let children: [Int]?
        let translation, rotation, scale, matrix: [Float]?

        func localMatrix() throws -> simd_float4x4 {
            if let m = matrix {
                guard m.count == 16, translation == nil, rotation == nil, scale == nil else { throw GeometryError.invalid }
                func column(_ i: Int) -> SIMD4<Float> { SIMD4(m[i], m[i+1], m[i+2], m[i+3]) }
                return simd_float4x4(column(0), column(4), column(8), column(12))
            }
            let t = translation ?? [0,0,0], q = rotation ?? [0,0,0,1], s = scale ?? [1,1,1]
            guard t.count == 3, s.count == 3, q.count == 4 else { throw GeometryError.invalid }
            let quaternion = simd_quatf(ix: q[0], iy: q[1], iz: q[2], r: q[3])
            guard abs(quaternion.length - 1) < 0.001 else { throw GeometryError.invalid }
            var m = simd_float4x4(quaternion.normalized)
            m.columns.0 *= s[0]
            m.columns.1 *= s[1]
            m.columns.2 *= s[2]
            m.columns.3 = SIMD4(t[0], t[1], t[2], 1)
            return m
        }
    }
    struct Scene: Decodable { let nodes: [Int] }
    struct Image: Decodable { let uri: String?; let bufferView: Int? }

    let asset: Asset
    let scene: Int?
    let scenes: [Scene]
    let nodes: [Node]
    let meshes: [Mesh]
    let materials: [Material]?
    let buffers: [Buffer]
    let bufferViews: [View]
    let accessors: [Accessor]
    let images: [Image]?
    let animations, skins: [Unsupported]?
    let extensionsRequired, extensionsUsed: [String]?

    // Every binary read uses a layout whose final component has already passed bounds checks.
    struct Layout {
        let offset, stride, count, component, width: Int
        let type: String
        let normalized: Bool

        func vector(_ raw: UnsafeRawBufferPointer, _ i: Int) -> SIMD3<Float> {
            let p = offset + i * stride
            return SIMD3(raw.loadUnaligned(fromByteOffset: p, as: Float.self),
                         raw.loadUnaligned(fromByteOffset: p+4, as: Float.self),
                         raw.loadUnaligned(fromByteOffset: p+8, as: Float.self))
        }

        func unsigned(_ raw: UnsafeRawBufferPointer, _ i: Int) -> UInt32 {
            switch width {
            case 1: UInt32(raw[i])
            case 2: UInt32(raw.loadUnaligned(fromByteOffset: i, as: UInt16.self))
            default: raw.loadUnaligned(fromByteOffset: i, as: UInt32.self)
            }
        }

        func color(_ raw: UnsafeRawBufferPointer, _ i: Int) throws -> SIMD4<Float> {
            var value = SIMD4<Float>(repeating: 1)
            for c in 0..<(type == "VEC3" ? 3 : 4) {
                let p = offset + i * stride + c * width
                value[c] = width == 4 ? raw.loadUnaligned(fromByteOffset: p, as: Float.self)
                    : Float(unsigned(raw, p)) / (width == 1 ? 255 : 65535)
                guard (0...1).contains(value[c]) else { throw GeometryError.invalid }
            }
            return value
        }
    }

    func layouts(size: Int) throws -> [Layout] {
        for v in bufferViews {
            let start = v.byteOffset ?? 0
            guard v.buffer == 0, start >= 0, start < size, v.byteLength > 0, v.byteLength <= size - start
            else { throw GeometryError.invalid }
            if let n = v.byteStride, n < 4 || n > 252 || n % 4 != 0 { throw GeometryError.invalid }
        }
        let widths = [5120:1, 5121:1, 5122:2, 5123:2, 5125:4, 5126:4]
        let lengths = ["VEC2":2, "VEC3":3, "VEC4":4, "SCALAR":1]
        return try accessors.map { a in
            guard a.sparse == nil, bufferViews.indices.contains(a.bufferView),
                  let w = widths[a.componentType], let n = lengths[a.type] else { throw GeometryError.unsupported }
            let v = bufferViews[a.bufferView], offset = a.byteOffset ?? 0
            let step = v.byteStride ?? n*w
            guard (1...6_000_000).contains(a.count), offset >= 0, offset < v.byteLength,
                  step >= w*n, offset % w == 0, (v.byteOffset ?? 0) % w == 0,
                  (a.count-1)*step + w*n <= v.byteLength-offset else { throw GeometryError.invalid }
            return Layout(offset: (v.byteOffset ?? 0)+offset, stride: step, count: a.count,
                          component: a.componentType, width: w, type: a.type, normalized: a.normalized ?? false)
        }
    }

    func decode(_ raw: UnsafeRawBufferPointer) throws -> [SurfaceMesh] {
        guard asset.version == "2.0", buffers.count == 1, buffers[0].uri == nil,
              (skins ?? []).isEmpty, (animations ?? []).isEmpty, (extensionsRequired ?? []).isEmpty,
              !(extensionsUsed ?? []).contains(where: { $0.contains("compression") || $0.contains("instancing") })
        else { throw GeometryError.unsupported }
        let size = buffers[0].byteLength, active = scene ?? 0
        guard size > 0, size <= raw.count, raw.count-size < 4, scenes.indices.contains(active),
              scenes.count <= 64, nodes.count <= 10_000 else { throw GeometryError.invalid }
        for image in images ?? [] {
            guard image.uri == nil, let index = image.bufferView, bufferViews.indices.contains(index)
            else { throw GeometryError.unsupported }
        }
        let data = try layouts(size: size)
        let colors: [SIMD4<Float>] = try (materials ?? []).map { material in
            let rgba = material.pbrMetallicRoughness?.baseColorFactor ?? [1,1,1,1]
            guard rgba.count == 4, rgba.allSatisfy({ (0...1).contains($0) }) else { throw GeometryError.invalid }
            return SIMD4(rgba[0], rgba[1], rgba[2], material.alphaMode == "OPAQUE" ? 1 : rgba[3])
        }
        var result = [SurfaceMesh](), seen = Set<Int>(), vertices = 0, indices = 0
        func visit(_ index: Int, _ parent: simd_float4x4, _ inherited: String, _ depth: Int) throws {
            guard depth < 128, nodes.indices.contains(index), seen.insert(index).inserted else { throw GeometryError.invalid }
            let node = nodes[index]
            guard node.skin == nil else { throw GeometryError.unsupported }
            let matrix = try parent * node.localMatrix()
            let layer = node.extras?.layer.flatMap { SceneGeometry.layers.contains($0) ? $0 : nil } ?? inherited
            if let mesh = node.mesh {
                guard meshes.indices.contains(mesh), !meshes[mesh].primitives.isEmpty else { throw GeometryError.invalid }
                let transform = try GeometryTransform(matrix)
                var surface = SurfaceMesh(name: node.name ?? "mesh_\(index)", layer: layer, vertices: [], indices: [])
                for p in meshes[mesh].primitives {
                    guard (p.mode ?? 4) == 4, (p.targets ?? []).isEmpty else { throw GeometryError.unsupported }
                    guard let id = p.attributes["POSITION"], data.indices.contains(id),
                          p.attributes.values.allSatisfy({ data.indices.contains($0) && data[$0].count == data[id].count }),
                          p.indices.map({ data.indices.contains($0) }) ?? true,
                          p.material.map({ colors.indices.contains($0) }) ?? true else { throw GeometryError.invalid }
                    let position = data[id], normal = p.attributes["NORMAL"].map { data[$0] }
                    let color = p.attributes["COLOR_0"].map { data[$0] }, refs = p.indices.map { data[$0] }
                    let count = refs?.count ?? position.count
                    vertices += position.count
                    indices += count
                    guard vertices <= 2_000_000, indices <= 6_000_000 else { throw GeometryError.tooLarge }
                    guard count % 3 == 0, position.count >= 3, position.component == 5126,
                          position.type == "VEC3", !position.normalized else { throw GeometryError.invalid }
                    if let refs {
                        guard refs.type == "SCALAR", [5121,5123,5125].contains(refs.component),
                              !refs.normalized, refs.stride == refs.width else { throw GeometryError.invalid }
                    }
                    if let normal {
                        guard normal.type == "VEC3", normal.component == 5126, !normal.normalized else { throw GeometryError.invalid }
                    }
                    if let color {
                        guard ["VEC3","VEC4"].contains(color.type),
                              color.normalized ? [5121,5123].contains(color.component) : color.component == 5126
                        else { throw GeometryError.invalid }
                    }
                    let tint = p.material.map { colors[$0] } ?? SIMD4<Float>(repeating: 1)
                    try surface.append(raw, transform, position, normal, color, tint, refs, count)
                }
                result.append(surface)
            }
            for child in node.children ?? [] { try visit(child, matrix, layer, depth+1) }
        }
        for root in scenes[active].nodes { try visit(root, matrix_identity_float4x4, "fixed", 0) }
        guard !result.isEmpty else { throw GeometryError.invalid }
        return result
    }
}

private extension SurfaceMesh {
    mutating func append(_ raw: UnsafeRawBufferPointer, _ transform: GeometryTransform,
                         _ position: StaticGLB.Layout, _ normal: StaticGLB.Layout?,
                         _ color: StaticGLB.Layout?, _ tint: SIMD4<Float>,
                         _ refs: StaticGLB.Layout?, _ count: Int) throws {
        let base = vertices.count
        for i in 0..<position.count {
            let point = try transform.position(position.vector(raw, i))
            let n = try normal.map { try transform.normal($0.vector(raw, i)) } ?? .zero
            let rgba = try color.map { try $0.color(raw, i) * tint } ?? tint
            vertices.append(SurfaceVertex(position: point, normal: n, color: rgba))
        }
        func index(_ i: Int) throws -> Int {
            let local = refs.map { Int($0.unsigned(raw, $0.offset + i * $0.stride)) } ?? i
            guard local < position.count else { throw GeometryError.invalid }
            return base + local
        }
        for i in stride(from: 0, to: count, by: 3) {
            let a = try index(i), b = try index(i + (transform.reflected ? 2 : 1)), c = try index(i + (transform.reflected ? 1 : 2))
            indices.append(UInt32(a))
            indices.append(UInt32(b))
            indices.append(UInt32(c))
            if normal == nil {
                let face = simd_cross(vertices[b].position - vertices[a].position, vertices[c].position - vertices[a].position)
                vertices[a].normal += face
                vertices[b].normal += face
                vertices[c].normal += face
            }
        }
        if normal == nil {
            for i in base..<vertices.count {
                let n = vertices[i].normal
                vertices[i].normal = simd_length_squared(n) > 0 ? simd_normalize(n) : SIMD3(0,1,0)
            }
        }
    }
}
