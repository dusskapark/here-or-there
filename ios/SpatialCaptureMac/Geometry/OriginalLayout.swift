import Foundation
import simd

/// GLB vertices are in world coordinates. Keep all triangles and materials, changing
/// only the pivot so that picking, rotation and dimensions use the same centre.
struct OriginalPart {
    let mesh: SurfaceMesh
    let placement: PlacedItem

    init?(_ source: SurfaceMesh, index: Int, number: Int, floor: Float) {
        guard let first = source.vertices.first else { return nil }
        var low = first.position, high = low
        for v in source.vertices {
            low = simd_min(low, v.position)
            high = simd_max(high, v.position)
        }
        let size = (high - low) * 100
        var center = (high + low) * 0.5
        center.y = low.y
        let (label, type) = Self.labels[source.name] ?? ("가구 \(number)", "other")
        let name = source.name.hasPrefix("observed_") && Self.labels[source.name] != nil ? "\(label) \(number)" : label
        let f = Furnishing(name:name,type:type,width:size.x,depth:size.z,height:size.y,source:"model")
        guard f.valid, abs(center.x) <= 2000, abs(center.z) <= 2000, abs(low.y-floor) <= 2000 else { return nil }
        var local = source
        local.id = UUID()
        for i in local.vertices.indices { local.vertices[i].position -= center }
        mesh = local
        placement = PlacedItem(item:f,x:center.x,z:center.z,modelIndex:index,elevation:low.y-floor)
    }

    static func collect(from meshes: [SurfaceMesh], floor: Float) -> [Int:Self] {
        let indices = meshes.indices.filter { meshes[$0].layer == "furniture" }
        guard indices.count <= 150 else { return [:] }
        var result = [Int:Self]()
        for (n,index) in indices.enumerated() {
            guard let part = Self(meshes[index],index:index,number:n+1,floor:floor) else { return [:] }
            result[index] = part
        }
        return result
    }

    private static let labels: [String:(String,String)] = [
        "observed_laundry_furniture":("세탁기·건조기","appliance"),
        "observed_fridge_furniture":("냉장고","appliance"),
        "observed_sofa_furniture":("소파","sofa"),
        "observed_bed_furniture":("침대","bed"),
        "observed_table_furniture":("테이블","table"),
        "observed_desk_furniture":("책상","desk"),
        "observed_shelf_furniture":("선반","shelf"),
        "observed_cabinet_furniture":("수납장","cabinet"),
        "observed_wardrobe_furniture":("옷장","wardrobe"),
        "observed_chair_furniture":("의자","chair"),
        "observed_appliance_furniture":("가전","appliance"),
        "observed_rug_furniture":("러그","rug"),
        "observed_other_furniture":("가구","other"),

    ]
}

extension Studio {
    @discardableResult
    func activateOriginal(_ id: UUID? = nil, name: String? = nil) -> Bool {
        guard !busy, canPersist, let s = space, !originals.isEmpty else {return false}
        let placed = originals.keys.sorted().compactMap { originals[$0]?.placement }
        if let id, !placed.contains(where:{$0.id == id}) {return false}
        guard s.designs.count < 100 else {toast("배치안은 100개까지 만들 수 있습니다.");return false}
        let design = Design(name:name ?? nextDesignName(base:"현재 배치 사본"),items:placed)
        space?.designs.append(design)
        changeDesign(s.designs.count)
        select(id)
        toast("원본을 보존하고 \(design.name)을 만들었습니다.")
        return true
    }

    func mesh(for p: PlacedItem) -> SurfaceMesh {
        if let index = p.modelIndex, let original = originals[index] {
            return original.mesh
        }
        return SceneGeometry.furniture(p.item)
    }
}
