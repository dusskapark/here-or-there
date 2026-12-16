import Foundation
import simd

extension SceneGeometry {
    // Keep only known product labels and allowlisted categories for inventory.
    // Never embed arbitrary node names, URLs, user labels, UUIDs or source metadata.
    private static let semanticNames: Set<String> = [
        "observed_mirror_furniture", "observed_tree_furniture",
        "observed_countertop_appliance_furniture",
        "observed_open_shelf_furniture", "observed_standing_desk_furniture",
        "observed_monitor_furniture",
        "observed_television_furniture",
        "observed_washer_furniture",
        "observed_dryer_furniture",
        "observed_keyboard_furniture",
        "observed_media_console_furniture",
        "observed_stepped_shelf_furniture",
        "observed_laundry_furniture", "observed_fridge_furniture",
        "observed_sofa_furniture", "observed_bed_furniture", "observed_table_furniture",
        "observed_desk_furniture", "observed_shelf_furniture", "observed_cabinet_furniture",
        "observed_wardrobe_furniture", "observed_chair_furniture", "observed_appliance_furniture",
        "observed_rug_furniture", "observed_other_furniture",
        "foundation_base", "loft_floor_loft", "kitchen_cabinetry_fixed", "living_sofa_furniture",
        "master_bed_furniture", "sofa_side_table_furniture", "dining_table_furniture",
        "dining_chair_left_furniture", "dining_chair_right_furniture", "shoe_cabinet_furniture",
        "entry_shelf_furniture", "small_room_storage_furniture", "study_chair_furniture",
        "small_room_chair_furniture", "small_room_desk_furniture", "balcony_washer_furniture",
        "balcony_dryer_furniture",
    ]

    /// One interleaved vertex stream per draw. Explicit fields avoid serializing SIMD padding.
    static func exportGLB(_ parts: [DrawPart]) throws -> Data {
        guard !parts.isEmpty else { throw GeometryError.invalid }
        guard parts.count <= 3000 else { throw GeometryError.tooLarge }
        var binary = Data()
        var views = [[String: Any]](), accessors = [[String: Any]]()
        var nodes = [[String: Any]](), meshes = [[String: Any]]()
        let limit = 32 * 1024 * 1024
        for (i, part) in parts.enumerated() {
            let mesh = part.mesh, transform = try GeometryTransform(part.transform)
            let count = mesh.vertices.count, refs = mesh.indices.count
            guard count >= 3, refs > 0, refs % 3 == 0 else { throw GeometryError.invalid }
            let start = binary.count, end = start + count * 40
            guard end + refs * 4 <= limit else { throw GeometryError.tooLarge }
            var lo = SIMD3<Float>(repeating: .infinity), hi = -lo, glass = false
            binary.count = end + refs * 4
            try binary.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                for (j, vertex) in mesh.vertices.enumerated() {
                    let p = try transform.position(vertex.position)
                    let n = try transform.normal(vertex.normal)
                    let c = vertex.color
                    lo = simd_min(lo, p)
                    hi = simd_max(hi, p)
                    if c.w < 1 { glass = true }
                    let offset = start + j * 40
                    for k in 0..<3 {
                        dst.storeBytes(of: p[k], toByteOffset: offset + k*4, as: Float.self)
                        dst.storeBytes(of: n[k], toByteOffset: offset + 12 + k*4, as: Float.self)
                    }
                    for k in 0..<4 {
                        guard (0...1).contains(c[k]) else { throw GeometryError.invalid }
                        dst.storeBytes(of: c[k], toByteOffset: offset + 24 + k*4, as: Float.self)
                    }
                }
                for j in mesh.indices.indices {
                    let k = transform.reflected ? j + [0, 1, -1][j % 3] : j
                    let index = mesh.indices[k]
                    guard index < count else { throw GeometryError.invalid }
                    dst.storeBytes(of: index, toByteOffset: end + j*4, as: UInt32.self)
                }
            }
            let view = views.count, first = accessors.count
            views.append(["buffer":0, "byteOffset":start, "byteLength":count*40, "byteStride":40, "target":34962])
            views.append(["buffer":0, "byteOffset":end, "byteLength":refs*4, "target":34963])
            accessors.append(["bufferView":view, "componentType":5126, "count":count, "type":"VEC3",
                              "min":[lo.x,lo.y,lo.z], "max":[hi.x,hi.y,hi.z]])
            accessors.append(["bufferView":view, "byteOffset":12, "componentType":5126, "count":count, "type":"VEC3"])
            accessors.append(["bufferView":view, "byteOffset":24, "componentType":5126, "count":count, "type":"VEC4"])
            accessors.append(["bufferView":view+1, "componentType":5125, "count":refs, "type":"SCALAR"])
            let attributes = ["POSITION":first, "NORMAL":first+1, "COLOR_0":first+2]
            let primitive: [String:Any] = ["attributes":attributes, "indices":first+3, "material":glass ? 1 : 0]
            meshes.append(["primitives":[primitive]])
            let layer = layers.contains(mesh.layer) ? mesh.layer : "fixed"
            let name = semanticNames.contains(mesh.name) && part.placementID == nil ? mesh.name : "part_\(i)_\(layer)"
            nodes.append(["mesh":i, "extras":["layer":layer], "name":name])
        }
        let materials: [[String:Any]] = ["OPAQUE", "BLEND"].map { mode in
            ["alphaMode":mode, "doubleSided":true, "pbrMetallicRoughness":["metallicFactor":0.0,"roughnessFactor":0.74]]
        }
        let json: [String: Any] = [
            "asset":["version":"2.0"], "scene":0, "scenes":[["nodes":Array(nodes.indices)]],
            "nodes":nodes, "meshes":meshes, "materials":materials, "accessors":accessors,
            "bufferViews":views, "buffers":[["byteLength":binary.count]],
        ]
        var metadata = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        while metadata.count % 4 != 0 { metadata.append(0x20) }
        let total = metadata.count + binary.count + 28
        guard metadata.count <= 4 * 1024 * 1024, total <= limit else { throw GeometryError.tooLarge }
        var bytes = Data(capacity: total)
        func word(_ value: UInt32) {
            withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
        }
        word(0x46546C67)
        word(2)
        word(UInt32(total))
        word(UInt32(metadata.count))
        word(0x4E4F534A)
        bytes.append(metadata)
        word(UInt32(binary.count))
        word(0x004E4942)
        bytes.append(binary)
        return bytes
    }
}
