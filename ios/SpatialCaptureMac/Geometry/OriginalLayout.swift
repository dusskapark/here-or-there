import Foundation
import simd

/// GLB vertices are in world coordinates. Keep all triangles and materials, changing
/// only the pivot so that picking, rotation and dimensions use the same centre.
struct OriginalPart {
    let mesh: SurfaceMesh
    var placement: PlacedItem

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
        let (label, type) = Self.labels[source.name] ?? (L10n.text("가구 {0}", number), "other")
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
        "observed_mirror_furniture":(L10n.text("거울"),"other"),
        "observed_countertop_appliance_furniture":(L10n.text("가전"),"appliance"),
        "observed_tree_furniture":(L10n.text("트리"),"other"),
        "observed_open_shelf_furniture":(L10n.text("선반"),"shelf"),
        "observed_standing_desk_furniture":(L10n.text("높이 조절 책상"),"desk"),
        "observed_monitor_furniture":(L10n.text("모니터"),"appliance"),
        "observed_television_furniture":(L10n.text("TV"),"appliance"),
        "observed_washer_furniture":(L10n.text("세탁기"),"appliance"),
        "observed_dryer_furniture":(L10n.text("건조기"),"appliance"),
        "observed_keyboard_furniture":(L10n.text("키보드"),"other"),
        "observed_media_console_furniture":(L10n.text("TV 장"),"cabinet"),
        "observed_stepped_shelf_furniture":(L10n.text("계단식 수납장"),"shelf"),
        "observed_laundry_furniture":(L10n.text("세탁기·건조기"),"appliance"),
        "observed_fridge_furniture":(L10n.text("냉장고"),"appliance"),
        "observed_sofa_furniture":(L10n.text("소파"),"sofa"),
        "observed_bed_furniture":(L10n.text("침대"),"bed"),
        "observed_table_furniture":(L10n.text("테이블"),"table"),
        "observed_desk_furniture":(L10n.text("책상"),"desk"),
        "observed_shelf_furniture":(L10n.text("선반"),"shelf"),
        "observed_cabinet_furniture":(L10n.text("수납장"),"cabinet"),
        "observed_wardrobe_furniture":(L10n.text("옷장"),"wardrobe"),
        "observed_chair_furniture":(L10n.text("의자"),"chair"),
        "observed_appliance_furniture":(L10n.text("가전"),"appliance"),
        "observed_rug_furniture":(L10n.text("러그"),"rug"),
        "observed_other_furniture":(L10n.text("가구"),"other"),
        "living_sofa_furniture":(L10n.text("거실 소파"),"sofa"), "living_tree_furniture":(L10n.text("거실 화분"),"other"),
        "master_bed_furniture":(L10n.text("안방 침대"),"bed"), "sofa_side_table_furniture":(L10n.text("소파 옆 탁자"),"table"),
        "dining_table_furniture":(L10n.text("식탁"),"table"), "dining_chair_left_furniture":(L10n.text("식탁 의자 1"),"chair"),
        "dining_chair_right_furniture":(L10n.text("식탁 의자 2"),"chair"), "shoe_cabinet_furniture":(L10n.text("신발장"),"cabinet"),
        "entry_shelf_furniture":(L10n.text("현관 선반"),"shelf"), "small_room_storage_furniture":(L10n.text("작은방 수납장"),"cabinet"),
        "study_chair_furniture":(L10n.text("책상 의자"),"chair"), "small_room_chair_furniture":(L10n.text("작은방 의자"),"chair"),
        "small_room_desk_furniture":(L10n.text("작은방 책상"),"desk"), "balcony_washer_furniture":(L10n.text("세탁기"),"appliance"),
        "balcony_dryer_furniture":(L10n.text("건조기"),"appliance"), "compact_dishwasher_furniture":(L10n.text("식기세척기"),"appliance"),
        "desktop_monitor_furniture":(L10n.text("모니터"),"appliance"), "dressing_mirror_furniture":(L10n.text("거울"),"other"),
        "shelf_accents_furniture":(L10n.text("선반 소품"),"other"), "television_furniture":("TV","appliance")
    ]
}

#if os(macOS)
extension Studio {
    var originalLayoutItems: [PlacedItem] {
        var placed = originals.keys.sorted().compactMap { originals[$0]?.placement }
        let sourceIDs = Set(placed.map(\.id))
        placed.append(contentsOf:fixedItems.filter{$0.modelIndex == nil && !sourceIDs.contains($0.id)})
        return placed
    }

    @discardableResult
    func activateOriginal(_ id: UUID? = nil, name: String? = nil) -> Bool {
        guard !busy, canPersist, let s = space, !originals.isEmpty else {return false}
        let placed = originalLayoutItems
        guard placed.count <= 150 else {return false}
        if let id, !placed.contains(where:{$0.id == id}) {return false}
        guard s.designs.count < 100 else {toast(L10n.text("배치안은 100개까지 만들 수 있습니다."));return false}
        let design = Design(name:name ?? nextDesignName(),items:placed)
        space?.designs.append(design)
        changeDesign(s.designs.count)
        select(id)
        announceLayout(design)
        return true
    }

    func mesh(for p: PlacedItem) -> SurfaceMesh {
        if let index = p.modelIndex, let original = originals[index] {
            return original.mesh
        }
        return SceneGeometry.furniture(p.item)
    }
}
#endif

// Identical layer, pivot and placement rules in both Apple editors.
extension SceneGeometry {
    static func floorLevel(_ models: [SurfaceMesh]) -> Float {
        // Registered homes store a separate walking surface above the foundation rim.
        // Keep furniture dropped from the inventory on the floor, even after reopening.
        let surface = models.first.flatMap { mesh -> Float? in
            guard mesh.layer == "base", !mesh.vertices.isEmpty,
                  mesh.vertices.allSatisfy({ $0.normal.y > 0.999 }) else {return nil}
            return mesh.vertices.map { $0.position.y }.min()
        }
        return surface ?? models.compactMap { mesh in
            mesh.vertices.reduce(Float.infinity) {min($0,$1.position.y)}
        }.min() ?? 0
    }

    static func furniturePart(_ item:PlacedItem, mesh:SurfaceMesh, floorY:Float) -> DrawPart {
        let quaternion = simd_quatf(angle:item.angle * .pi/180,axis:SIMD3(0,1,0))
        var pose = simd_float4x4(quaternion)
        pose.columns.3 = SIMD4(item.x,floorY + (item.elevation ?? 0),item.z,1)
        return DrawPart(mesh:mesh,transform:pose,placementID:item.id)
    }

    static func drawParts(_ models: [SurfaceMesh], floorY: Float, high: Bool, loft: Bool, original: Bool,
                          originals: [Int:OriginalPart], items: [PlacedItem], cache: [UUID:SurfaceMesh]) -> [DrawPart] {
        var parts = models.enumerated().compactMap { index, m -> DrawPart? in
            if m.layer == "upper" && !high {return nil}
            if m.layer == "loft" && !loft {return nil}
            if m.layer == "loftProps" && !(loft && original) {return nil}
            if m.layer == "furniture" && !original {return nil}
            if let original = originals[index] {
                let p = original.placement
                var pose = matrix_identity_float4x4
                pose.columns.3 = [p.x,floorY + (p.elevation ?? 0),p.z,1]
                return DrawPart(mesh:original.mesh,transform:pose,placementID:p.id)
            }
            return DrawPart(mesh:m)
        }
        if !items.isEmpty {
            for item in items {
                guard let mesh = cache[item.id] else {continue}
                parts.append(furniturePart(item,mesh:mesh,floorY:floorY))
            }
        }
        return parts
    }
}
