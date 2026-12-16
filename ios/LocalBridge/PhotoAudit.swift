import Foundation
import simd
import CoreImage
import ImageIO
import ZIPFoundation

/// One selected, verified scan. All identifiers in responses are local to this model.
/// Never use an AI supplied path, image, transform or piece of source code.
final class PhotoAudit {
    struct Manifest: Decodable {
        struct Plan: Decodable { let segment: String }
        struct Shot: Decodable {
            let segment, photo: String
            let orientation: Int
            let transform: [Float]?
            let tracking: String?
        }
        let roomPlans: [Plan], shots: [Shot]
    }
    struct Alignment: Decodable { let frames: [[[Float]]] }
    struct View {
        let section: Int, ordinal: Int
    }
    let id: UUID
    let scene: HomeScene
    let snapshot: CaptureCopy
    let manifest: Manifest
    let sections: [Int:Int]
    let pages: [[Int]]
    let views: [[View]]
    let inventory: [Fields]
    let references: [Block]

    /// A fitted counter is represented by a carcass and a horizontal cap in
    /// one component. Only expose the top as a reference, never an editable part.
    static func counters(_ scene:HomeScene) -> [Block] {
        let fixed = scene.boxes.filter { $0.layer == "fixed" && $0.component != nil }
        let parts = Dictionary(grouping:fixed,by: { $0.component })
        return fixed.compactMap { cap in
            guard cap.size.y < 0.09, min(cap.size.x,cap.size.z) >= 0.25,
                  let body = parts[cap.component]?.first(where: { b in
                      b.size.y > 0.4 && abs(b.size.x-cap.size.x) < 0.04 && abs(b.size.z-cap.size.z) < 0.04
                      && abs(b.center.x-cap.center.x) < 0.02 && abs(b.center.z-cap.center.z) < 0.02
                      && abs((cap.center.y-b.center.y)-(b.size.y+cap.size.y)/2) < 0.01
                  }) else {return nil}
            let bottom = body.center.y-body.size.y/2
            let size = SIMD3<Float>(cap.size.x,cap.center.y+cap.size.y/2-bottom,cap.size.z)
            return Block(layer:nil,kind:"countertop",component:nil,center:[cap.center.x,bottom,cap.center.z],
                         size:size,yaw:cap.yaw,color:cap.color)
        }
    }
    private(set) var issued = Set<Int>()
    private let context = CIContext(options: [.useSoftwareRenderer:true])

    init(id: UUID, scene: HomeScene, alignment: Data, scan: CaptureCopy) throws {
        self.id = id
        self.scene = scene
        snapshot = scan
        let source = try Measurements.captureContents(scan.url)
        let rooms = try Measurements.read(scan.url)
        let matches = try PhotoMatcher.match(scan.url, rooms: rooms)
        let meta = try JSONDecoder().decode(Manifest.self, from: source.manifest)
        let frames = try JSONDecoder().decode(Alignment.self, from: alignment).frames
        let measured = rooms.indices.filter { CaptureEngine.hasStructure(rooms[$0]) }
        guard measured.count == frames.count, !frames.isEmpty, frames.count <= 12,
              meta.roomPlans.count == rooms.count, meta.shots.count <= 1200,
              scene.items.count <= 150 else {throw BridgeIssue("Scan and scene differ.")}
        manifest = meta
        let counters = Self.counters(scene)
        let anchors = scene.items + counters
        var linked = Array(repeating:[View](),count:anchors.count)
        var sectionMap = [Int:Int](), chosen = [Int](), origins = [Block]()
        for (n,i) in measured.enumerated() {
            let t = frames[n]
            guard t.count == 4, t.allSatisfy({ $0.count == 4 }) else { throw GeometryError.invalid }
            let shots = meta.shots.indices.filter {meta.shots[$0].segment == meta.roomPlans[i].segment}.map {$0+1}
            guard !shots.isEmpty else { throw GeometryError.invalid }
            for shot in shots {sectionMap[shot] = n+1}
            // Include room context even if RoomPlan missed every object in this walk.
            var selected = [shots[shots.count/5],shots[shots.count/2],shots[shots.count*4/5]]
            let survey = try Measurements.photoGeometry(source.plans[i], index:i+1, room:rooms[i])
            for (j,pose) in survey.poses.enumerated() {
                let item = rooms[i].items[j]
                let refs = (matches[item.id] ?? []).filter { shots.contains($0.ordinal) }
                guard !refs.isEmpty else {continue}
                let p = SIMD4(pose.center.x,pose.bottom,pose.center.y,Float(1))
                let center = SIMD3<Float>(t[0...2].map {simd_dot(SIMD4<Float>($0),p)})
                let index = anchors.indices.filter { k in
                    let b = anchors[k]
                    let kind = b.kind ?? ""
                    return (kind == item.type || (["table","desk"].contains(kind) && ["desk","table"].contains(item.type))
                            || (kind == "countertop" && ["shelf","table","desk","cabinet"].contains(item.type))
                            || (["fridge","laundry"].contains(kind) && item.type == "appliance"))
                        && simd_distance(b.center,center) < max(0.40,0.4*max(b.size.x,b.size.z))
                }.min {simd_distance(anchors[$0].center,center) < simd_distance(anchors[$1].center,center)}
                if let k = index {
                    linked[k].append(contentsOf:refs.map {View(section:n+1,ordinal:$0.ordinal)})
                    if linked[k].count == refs.count {
                        selected += refs.prefix(2).map(\.ordinal)
                    }
                }
            }
            // A walk may have no usable furniture detections at all. The floor
            // directly beneath a tracked camera is still a measured reference.
            if !linked.contains(where: { $0.contains(where: { $0.section == n+1 }) }) {
                for shot in selected {
                    let camera = meta.shots[shot-1]
                    guard camera.tracking == "normal", let m = camera.transform, m.count == 16,
                          m.allSatisfy({$0.isFinite && abs($0) < 1000}) else { continue }
                    let back = SIMD4<Float>(m[8],m[9],m[10],0)
                    let dx = simd_dot(SIMD4<Float>(t[0]),back), dz = simd_dot(SIMD4<Float>(t[2]),back)
                    guard hypot(dx,dz) > 0.5 else {continue}
                    let p = SIMD4<Float>(m[12],survey.floor,m[14],1)
                    let center = SIMD3<Float>(t[0...2].map {simd_dot(SIMD4<Float>($0),p)})
                    origins.append(Block(layer:nil,kind:"camera_floor",component:nil,center:center,
                                         size:.zero,yaw:atan2(dx,dz),color:0xc9bda9))
                    linked.append(([shot]+shots.filter {$0 != shot}).map {View(section:n+1,ordinal:$0)})
                    break
                }
            }
            for shot in selected where !chosen.contains(shot) {chosen.append(shot)}
        }
        sections = sectionMap
        views = linked
        references = counters+origins
        pages = stride(from:0,to:chosen.count,by:6).map {Array(chosen[$0..<min($0+6,chosen.count)])}
        inventory = (anchors+origins).enumerated().map { i,b in
            var row:Fields = ["anchor":i+1,"kind":b.kind ?? "other","width_cm":Int((100*b.size.x).rounded()),
             "height_cm":Int((100*b.size.y).rounded()),"depth_cm":Int((100*b.size.z).rounded()),
             "views":linked[i].prefix(12).map(\.ordinal)] as Fields
            if b.kind == "camera_floor" {
                row["originFrame"] = linked[i].first?.ordinal
            } else if b.kind == "countertop" {
                row["supportOnly"] = true
            } else {
                row["overlaps"] = scene.items.indices.filter {
                    i != $0 && Self.nearlyCoincident(b,scene.items[$0])
                }.map {$0+1}
            }
            return row
        }
    }

    static func nearlyCoincident(_ a: Block, _ b: Block) -> Bool {
        let ratio = a.size/b.size
        return simd_distance(a.center,b.center) <= min(0.16,0.3*min(a.size.x,a.size.z))
            && abs(cos(a.yaw-b.yaw)) > 0.97 && ratio.min() >= 0.8 && ratio.max() <= 1.25
    }

    // Decode a bounded preview from the actual camera frame, orient from the
    // manifest, and re-encode pixels alone. No EXIF, file names or ZIP bytes.
    private func image(_ ordinal: Int, archive: Archive) throws -> Fields {
        let shot = manifest.shots[ordinal-1]
        guard let entry = archive[shot.photo], entry.type == .file, entry.uncompressedSize <= 32 << 20,
              shot.photo.hasPrefix("photos/"), (1...8).contains(shot.orientation) else {throw GeometryError.invalid}
        var bytes = Data()
        let crc = try archive.extract(entry) { chunk in
            guard bytes.count + chunk.count <= 32 << 20 else {throw GeometryError.invalid}
            bytes.append(chunk)
        }
        let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceThumbnailMaxPixelSize:480, kCGImageSourceCreateThumbnailWithTransform:false]
        guard crc == entry.checksum, let src = CGImageSourceCreateWithData(bytes as CFData,nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(src,0,options as CFDictionary) else {throw GeometryError.invalid}
        let view = CIImage(cgImage:thumb).oriented(forExifOrientation:Int32(shot.orientation))
        let data = NSMutableData()
        guard let cg = context.createCGImage(view,from:view.extent,format:.RGBA8,colorSpace:CGColorSpace(name:CGColorSpace.sRGB)!),
              let dst = CGImageDestinationCreateWithData(data,"public.jpeg" as CFString,1,nil) else {throw GeometryError.invalid}
        CGImageDestinationAddImage(dst,cg,[kCGImageDestinationLossyCompressionQuality:0.76] as CFDictionary)
        guard CGImageDestinationFinalize(dst), data.length < 400_000 else {throw GeometryError.invalid}
        let pixels = try Self.jpegPixels(data as Data)
        return ["type":"image","mimeType":"image/jpeg","data":pixels.base64EncodedString()]
    }

    // ImageIO can add its own EXIF and ICC markers even to a new CGImage.
    // Accept only the encoder's single-scan JPEG and drop ancillary segments.
    static func jpegPixels(_ data:Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.starts(with:[0xff,0xd8]) else {throw GeometryError.invalid}
        var result = Data(bytes.prefix(2)), at = 2
        while at+4 <= bytes.count {
            guard bytes[at] == 0xff else {throw GeometryError.invalid}
            let marker = bytes[at+1]
            let length = Int(bytes[at+2])*256 + Int(bytes[at+3])
            let end = at+2+length
            guard length >= 2, end <= bytes.count else {throw GeometryError.invalid}
            if marker == 0xda {
                guard bytes.suffix(2).elementsEqual([0xff,0xd9]) else {throw GeometryError.invalid}
                result.append(contentsOf:bytes[at...])
                return result
            }
            if !(0xe0...0xef).contains(marker), marker != 0xfe {
                result.append(contentsOf:bytes[at..<end])
            }
            at = end
        }
        throw GeometryError.invalid
    }

    func page(_ page: Int, extra: [Int]) throws -> (Fields,[Fields]) {
        guard (1...pages.count).contains(page), extra.count <= 6, Set(extra).count == extra.count,
              extra.allSatisfy({sections[$0] != nil}) else {throw BridgeIssue("Invalid page or frame numbers.")}
        let ids = extra.isEmpty ? pages[page-1] : extra
        let zip = try Archive(url:snapshot.url,accessMode:.read)
        let images = try ids.map { n in try autoreleasepool {try image(n,archive:zip)} }
        issued.formUnion(ids)
        let pending = pages.indices.filter {!Set(pages[$0]).isSubset(of:issued)}.map {$0+1}
        var result: Fields = ["status":"reviewing","page":page,"pageCount":pages.count,
            "remainingPages":pending, "frames":ids.map { ["frame":$0,"section":sections[$0]!] },
            "model_id":id.uuidString,"next":pending.isEmpty ? "save_project_edits":"get_project_photos"]
        if page == 1 && extra.isEmpty {
            result["items"] = inventory
            result["sectionFrames"] = Dictionary(grouping:sections.keys,by:{sections[$0]!}).sorted {$0.key < $1.key}
                .map {["section":$0.key,"frames":$0.value.sorted()] as Fields}
        }
        return (result,images)
    }
}

struct PhotoEdit: Codable {
    let action: String
    let anchor: Int
    let frames: [Int]
    let kind: String?
    let duplicate: Int?
    let parts: [String]?
    let width_cm, height_cm, depth_cm, right_cm, front_cm, yaw_deg: Float?
    let on_top: Bool?
    let color: String?
    static let kinds = Furnishing.kinds + ["monitor","television","keyboard","laundry","washer","dryer",
                                          "fridge","media_console","stepped_shelf","mirror","tree","open_shelf","standing_desk",
                                          "countertop_appliance"]
    private static let cm: Fields = ["type":"number","minimum":1,"maximum":600]
    private static let offset: Fields = ["type":"number","minimum":-300,"maximum":300]
    static let schema: Fields = [
        "type":"array","maxItems":40,
        "items":["type":"object","additionalProperties":false,"required":["action","anchor","frames"],
            "properties":[
                "action":["type":"string","enum":["replace","split","add"]] as Fields,
                "anchor":["type":"integer","minimum":1] as Fields,
                "duplicate":["type":"integer","minimum":1,"description":"Only for replace. Fold one confirmed overlapping detection into the retained anchor. Cite views from both."] as Fields,
                "frames":["type":"array","minItems":2,"maxItems":6,"uniqueItems":true,"items":["type":"integer"]] as Fields,
                "kind":["type":"string","enum":kinds] as Fields,
                "parts":["type":"array","minItems":2,"maxItems":4,"items":["type":"string","enum":kinds] as Fields] as Fields,
                "width_cm":cm,"height_cm":cm,"depth_cm":cm,
                "right_cm":offset,"front_cm":offset,"on_top":["type":"boolean"],
                "yaw_deg":["type":"number","minimum":-180,"maximum":180] as Fields,
                "color":["type":"string","pattern":"^#[0-9a-fA-F]{6}$"]
            ] as Fields] as Fields]
    static func parse(_ raw:Any) throws -> [Self] {
        guard let rows = raw as? [Fields], rows.count <= 40,
              let spec = schema["items"] as? Fields, let props = spec["properties"] as? Fields,
              rows.allSatisfy({ $0.allSatisfy { props[$0.key] != nil && !($0.value is NSNull) } }),
              let edits = try? JSONDecoder().decode([Self].self,from:JSONSerialization.data(withJSONObject:rows)) else {
            throw BridgeIssue("Invalid photo edits.")
        }
        return edits
    }
}

extension PhotoAudit {
    typealias Block = HomeScene.Block

    /// Separating axes for two oriented footprints. Furniture starts at its
    /// support elevation, while structural boxes are centred vertically.
    static func intersectsStructure(_ piece:Block, _ box:Block) -> Bool {
        guard let layer = box.layer, layer != "base", layer != "loft",
              box.center.y+box.size.y/2 > piece.center.y+0.02,
              box.center.y-box.size.y/2 < piece.center.y+piece.size.y-0.005 else {return false}
        let d = SIMD2<Float>(piece.center.x-box.center.x,piece.center.z-box.center.z)
        let u = SIMD2<Float>(cos(piece.yaw),-sin(piece.yaw)), v = SIMD2<Float>(-u.y,u.x)
        let a = SIMD2<Float>(cos(box.yaw),-sin(box.yaw)), b = SIMD2<Float>(-a.y,a.x)
        for axis in [u,v,a,b] {
            let p = piece.size.x*abs(simd_dot(u,axis)) + piece.size.z*abs(simd_dot(v,axis))
            let q = box.size.x*abs(simd_dot(a,axis)) + box.size.z*abs(simd_dot(b,axis))
            if 2*abs(simd_dot(axis,d)) >= p+q-0.002 {return false}
        }
        return true
    }

    func revised(_ edits:[PhotoEdit]) throws -> HomeScene {
        guard pages.flatMap({$0}).allSatisfy(issued.contains) else { throw BridgeIssue("Review every proposed page first.") }
        var replaced = Set<Int>(), duplicates = Set<Int>(), items = scene.items, additions = [Block]()
        func contains(_ p: SIMD3<Float>) -> Bool {
            scene.triangles.contains { t in
                guard t.points.count == 3, abs(t.points[0].y - p.y) < 0.25 else {return false}
                let signs = (0...2).map { i -> Float in
                    let a = t.points[i], b = t.points[(i+1)%3]
                    return (p.x-a.x)*(b.z-a.z) - (p.z-a.z)*(b.x-a.x)
                }
                return signs.allSatisfy {$0 >= -0.00001} || signs.allSatisfy {$0 <= 0.00001}
            }
        }
        for edit in edits.sorted(by: { $0.action != "add" && $1.action == "add" }) {
            let bad = BridgeIssue("Invalid edit, missing corroboration or unsupported placement. Keep uncertain objects for review.")
            guard edit.anchor > 0, views.indices.contains(edit.anchor-1), (2...6).contains(edit.frames.count),
                  Set(edit.frames).isSubset(of:issued),
                  Set(edit.frames.map {manifest.shots[$0-1].photo}).count == edit.frames.count else {throw bad}
            let i = edit.anchor-1
            let isReference = i >= items.count
            let base = isReference ? references[i-items.count] : items[i], a = base.yaw
            guard !duplicates.contains(i) else {throw bad}
            var linked = views[i]
            if isReference && base.kind == "countertop" {
                guard edit.action == "add", edit.on_top == true else {throw bad}
            } else if isReference {
                guard edit.action == "add", edit.on_top != true, let origin = linked.first,
                      edit.frames.contains(origin.ordinal), let depth = edit.front_cm, depth < 0 else {throw bad}
            }
            if let other = edit.duplicate {
                guard edit.action == "replace", !isReference, other >= 1, other <= items.count,
                      other-1 != i, Self.nearlyCoincident(scene.items[i],scene.items[other-1]),
                      replaced.insert(other-1).inserted, duplicates.insert(other-1).inserted,
                      linked.contains(where:{edit.frames.contains($0.ordinal)}),
                      views[other-1].contains(where:{edit.frames.contains($0.ordinal)}) else {throw bad}
                linked += views[other-1]
            }
            let seen = Set(linked.map(\.ordinal))
            guard !Set(edit.frames).isDisjoint(with:seen),
                  edit.frames.allSatisfy({n in linked.contains(where:{$0.section == sections[n]})}) else {throw bad}
            let right = SIMD3<Float>(cos(a),0,-sin(a)), front = SIMD3<Float>(sin(a),0,cos(a))
            let rgb:UInt32
            if let color = edit.color {
                guard color.count == 7, color.first == "#", let hex = UInt32(color.dropFirst(),radix:16) else {throw bad}
                rgb = hex
            } else { rgb = base.color }
            let turn = edit.yaw_deg ?? 0
            guard abs(turn) <= 180 else {throw bad}
            let yaw = a + turn * .pi / 180
            let isAdd = edit.action == "add"
            guard isAdd || (edit.on_top == nil && edit.right_cm == nil && edit.front_cm == nil
                && replaced.insert(i).inserted && Set(edit.frames).isSubset(of:seen)) else {throw bad}
            if edit.action == "split" {
                guard let kinds = edit.parts, (2...4).contains(kinds.count),
                      edit.kind == nil, edit.width_cm == nil, edit.height_cm == nil, edit.depth_cm == nil,
                      kinds.allSatisfy(PhotoEdit.kinds.contains), turn == 0 else {throw bad}
                var size = base.size
                size.x /= Float(kinds.count)
                guard size.x >= 0.18 else {throw bad}
                for (j,kind) in kinds.enumerated() {
                    if ["washer","dryer","laundry"].contains(kind), !(0.42...0.95).contains(size.x) {throw bad}
                    let dx = (Float(j)+0.5)*size.x - base.size.x/2
                    let b = Block(layer:nil,kind:kind,component:nil,center:base.center+right*dx,
                                  size:size-SIMD3<Float>(0.009,0,0),yaw:a,color:rgb)
                    if j == 0 { items[i] = b } else {additions.append(b)}
                }
                continue
            }
            guard (isAdd || edit.action == "replace"), edit.parts == nil, let kind = edit.kind,
                  PhotoEdit.kinds.contains(kind) else {throw bad}
            if isAdd && (edit.width_cm == nil || edit.height_cm == nil || edit.depth_cm == nil) {throw bad}
            let size = SIMD3<Float>(edit.width_cm.map {$0/100} ?? base.size.x,
                                    edit.height_cm.map {$0/100} ?? base.size.y,
                                    edit.depth_cm.map {$0/100} ?? base.size.z)
            let dx = (edit.right_cm ?? 0)/100, dz = (edit.front_cm ?? 0)/100
            guard size.min() >= 0.01, size.max() <= 6, abs(dx) <= 3, abs(dz) <= 3 else { throw bad }
            var center = base.center + right*dx + front*dz
            if edit.on_top == true {
                let c = abs(cos(yaw-a)), s = abs(sin(yaw-a))
                guard 2*abs(dx)+size.x*c+size.z*s <= base.size.x+0.02,
                      2*abs(dz)+size.z*c+size.x*s <= base.size.z+0.02,
                      ["table","desk","standing_desk","cabinet","shelf","media_console","open_shelf","countertop"].contains(base.kind ?? "") else {throw bad}
                center.y += base.size.y
            } else if isAdd {
                guard contains(center) else {throw bad}
            } else {
                guard size.x <= base.size.x*1.5, size.z <= base.size.z*1.5, size.y <= base.size.y*1.75 else {throw bad}
            }
            let b = Block(layer:nil,kind:kind,component:nil,center:center,size:size,yaw:yaw,color:rgb)
            if isAdd {
                if edit.on_top != true {
                    let across = SIMD3<Float>(cos(yaw),0,-sin(yaw))*(size.x/2)
                    let along = SIMD3<Float>(sin(yaw),0,cos(yaw))*(size.z/2)
                    let corners = [center+across+along,center+across-along,center-across+along,center-across-along]
                    guard corners.allSatisfy(contains),
                          !scene.boxes.contains(where:{Self.intersectsStructure(b,$0)}) else {
                        throw BridgeIssue("Floor placement at anchor \(edit.anchor) crosses a wall, fixture or floor edge. Recheck its offsets against photos or omit it.")
                    }
                }
                guard !(items+additions).contains(where: { simd_distance($0.center,center) < 0.08 }) else {throw bad}
                additions.append(b)
            } else {items[i] = b}
        }
        let kept = items.indices.filter {!duplicates.contains($0)}.map {items[$0]}
        return HomeScene(boxes:scene.boxes,items:kept+additions,triangles:scene.triangles)
    }
}
