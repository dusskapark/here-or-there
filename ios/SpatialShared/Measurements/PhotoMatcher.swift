import Foundation
import simd

struct PhotoMatch: Codable, Hashable, Sendable {
    var file: String
    /// Upright image coordinates, normalized from the top left. Nil means context only.
    var rect: [Double]?
    var ordinal: Int
}

enum PhotoMatcher {
    private struct Manifest: Decodable {
        struct Plan: Decodable { var segment: String? }
        var roomPlans: [Plan]
        var shots: [Shot]?
    }

    private struct Shot: Decodable {
        var segment, photo, tracking, quality, room: String?
        var width, height, orientation: Int?
        var intrinsics, transform: [Float]?
        var important: Bool?
    }

    private struct Camera {
        let location, right, up, back: SIMD3<Float>
        let principal, focal: SIMD2<Float>
        let orientation, ordinal: Int
        let file, room: String
        let quality: Float

        init?(_ shot: Shot, ordinal: Int, file: String) {
            guard shot.tracking == "normal", let t = shot.transform, t.count == 16,
                  t.allSatisfy({ $0.isFinite && abs($0) < 1000 }),
                  let k = shot.intrinsics, k.count == 9, k.allSatisfy({ $0.isFinite }),
                  let w = shot.width, let h = shot.height, (1...32768).contains(w), (1...32768).contains(h),
                  let orientation = shot.orientation, (1...8).contains(orientation) else { return nil }
            let size = SIMD2(Float(w), Float(h))
            principal = SIMD2(k[6], k[7]) / size
            focal = SIMD2(k[0], k[4]) / size
            right = SIMD3(t[0], t[1], t[2])
            up = SIMD3(t[4], t[5], t[6])
            back = SIMD3(t[8], t[9], t[10])
            location = SIMD3(t[12], t[13], t[14])
            guard focal.min() > 0.05, focal.max() < 20, principal.min() >= 0, principal.max() <= 1,
                  abs(length(right)-1) < 0.02, abs(length(up)-1) < 0.02,
                  distance(cross(right,up), back) < 0.03, abs(t[15]-1) < 0.01 else { return nil }
            self.orientation = orientation
            self.ordinal = ordinal
            self.file = file
            room = shot.room ?? ""
            quality = (shot.quality == nil ? 1 : 0.70) * (shot.important == true ? 1.06 : 1)
        }

        // Intrinsics are already crop-adjusted for 2x. ARKit looks down -Z,
        // with +Y up in sensor space. Rotate only after projecting into the raw JPEG.
        func pixel(_ point: SIMD3<Float>) -> SIMD2<Float>? {
            let d = point - location
            let depth = -dot(back,d)
            guard depth > 0.06 else { return nil }
            let p = principal + focal * SIMD2(dot(right,d), -dot(up,d)) / depth
            switch orientation {
            case 2: return SIMD2(1-p.x,p.y)
            case 3: return SIMD2(1-p.x,1-p.y)
            case 4: return SIMD2(p.x,1-p.y)
            case 5: return SIMD2(p.y,p.x)
            case 6: return SIMD2(1-p.y,p.x)
            case 7: return SIMD2(1-p.y,1-p.x)
            case 8: return SIMD2(p.y,1-p.x)
            default: return p
            }
        }
    }

    private struct Panel {
        let center, axis: SIMD2<Float>
        let radius, bottom, top: Float

        init(_ wall: MeasuredWall, floor: Float) {
            center = SIMD2(wall.x,wall.z)
            let angle = wall.angle * .pi / 180
            axis = SIMD2(cos(angle),-sin(angle))
            radius = wall.width / 200
            bottom = floor + wall.bottom / 100
            top = bottom + wall.height / 100
        }

        func blocks(_ camera: SIMD3<Float>, _ point: SIMD3<Float>) -> Bool {
            let delta = point - camera
            let origin = SIMD2(camera.x,camera.z) - center
            let ray = SIMD2(delta.x,delta.z)
            let normal = SIMD2(-axis.y,axis.x)
            let crossing = dot(ray,normal)
            guard abs(crossing) > 0.01 else { return false }
            let t = -dot(origin,normal)/crossing
            guard t > 0.015, t < 0.985, abs(dot(origin + t*ray,axis)) < radius else { return false }
            let y = camera.y + t*delta.y
            return y >= bottom && y <= top
        }
    }

    private struct Target {
        let center: SIMD3<Float>
        let corners: [SIMD3<Float>]
        let blockers: [Panel]
        init(_ pose: Measurements.Pose) {
            let c = SIMD3(pose.center.x, pose.bottom + pose.height/2, pose.center.y)
            center = c
            let side = SIMD3(pose.axis.x,0,pose.axis.y) * (pose.width/2)
            let deep = SIMD3(-pose.axis.y,0,pose.axis.x) * (pose.depth/2)
            let up = SIMD3<Float>(0,pose.height/2,0)
            let bases = [c-side-deep, c-side+deep, c+side-deep, c+side+deep]
            corners = bases.flatMap { [$0-up, $0+up] }
            // A box overestimates the opaque area of a table or chair. Penalize
            // crossings of the midplanes, but never reject on furniture alone.
            let w = MeasuredWall(x: c.x,z: c.z,width: pose.width*100,height: pose.height*100,angle: pose.angle)
            let d = MeasuredWall(x: c.x,z: c.z,width: pose.depth*100,height: pose.height*100,angle: pose.angle+90)
            blockers = [Panel(w,floor:pose.bottom), Panel(d,floor:pose.bottom)]
        }
    }

    private struct Candidate {
        var camera: Camera
        var rect: [Double]?
        var score: Float
    }

    private static func evidence(_ index: Int, in targets: [Target], walls: [Panel], camera: Camera) -> Candidate? {
        let target = targets[index]
        guard let center = camera.pixel(target.center), center.min() >= -0.45, center.max() <= 1.45 else { return nil }
        var lo = center, hi = center, projected = 0
        for corner in target.corners {
            if let p = camera.pixel(corner) {
                lo = simd_min(lo,p)
                hi = simd_max(hi,p)
                projected += 1
            }
        }
        let origin = simd_max(lo,.zero)
        let size = simd_min(hi,SIMD2(repeating:1)) - origin
        let area = size.x*size.y
        guard size.min() > 0.035, area > 0.007 else { return nil }
        let coverage = area / ((hi.x-lo.x)*(hi.y-lo.y))
        var visible: Float = 0, samples: Float = 0
        for corner in target.corners + [target.center] {
            let point = target.center + (corner-target.center)*0.75
            guard let p = camera.pixel(point), p.min() >= 0, p.max() <= 1 else { continue }
            samples += 1
            if walls.contains(where: { $0.blocks(camera.location,point) }) { continue }
            let covered = targets.indices.contains { i in
                i != index && targets[i].blockers.contains { $0.blocks(camera.location,point) }
            }
            visible += covered ? 0.45 : 1
        }
        guard visible > 0 else { return nil }
        let centered = max(0,1-distance(center,SIMD2(repeating:0.5))*1.45)
        let completeness = min(coverage, samples/7)
        let sizeScore = min(1,sqrt(area/0.21))
        let score = (0.25 + 0.75*centered) * (0.24 + 0.76*completeness) * sizeScore
                    * (visible/samples) * camera.quality
        let strong = projected == 8 && visible >= 2 && coverage > 0.34 && area < 0.94
                  && center.min() >= -0.02 && center.max() <= 1.02
        let rect = strong ? [origin.x, origin.y, size.x, size.y].map(Double.init) : nil
        return Candidate(camera:camera,rect:rect,score:score)
    }

    // When the camera pans past a room without ever framing this object,
    // offer a few nearby photos only. Never mark an off-screen location.
    private static func nearby(_ target: Target, walls: [Panel], camera: Camera) -> Candidate? {
        let delta = target.center - camera.location
        let range = length(delta)
        guard range > 0.2, range < 4.5, !walls.contains(where: { $0.blocks(camera.location,target.center) }) else { return nil }
        let direction = dot(-camera.back,delta) / range
        guard direction > 0.1 else { return nil }
        let score = camera.quality * direction / (1 + range)
        return Candidate(camera:camera,rect:nil,score:score)
    }

    private static func select(_ candidates: [Candidate]) -> [PhotoMatch] {
        var pool = candidates
        var selected: [PhotoMatch] = []
        let limit = candidates.contains { $0.rect != nil } ? 6 : 3
        while selected.count < limit, let best = pool.max(by: { a,b in
            if (a.rect == nil) != (b.rect == nil) { return a.rect == nil }
            return a.score < b.score
        }) {
            let c = best.camera
            selected.append(PhotoMatch(file:c.file,rect:best.rect,ordinal:c.ordinal))
            pool.removeAll { $0.camera.file == c.file }
            for i in pool.indices {
                let other = pool[i].camera
                // Keep different viewpoints. Room labels can be stale, so use
                // them as a weak tie breaker, never as a coordinate system.
                if distance(c.location,other.location) < 0.38 && dot(c.back,other.back) > 0.94 {
                    pool[i].score *= 0.5
                }
                if selected.count == 1 && c.room != "미분류" && !c.room.isEmpty && c.room == other.room {
                    pool[i].score *= 1.05
                }
            }
        }
        return selected
    }

    static func match(_ url: URL, rooms: [MeasuredRoom]) throws -> [UUID:[PhotoMatch]] {
        guard url.pathExtension.lowercased() == "zip" else { return [:] }
        let source = try Measurements.captureContents(url)
        let manifest = try JSONDecoder().decode(Manifest.self, from: source.manifest)
        let shots = manifest.shots ?? []
        guard source.plans.count == rooms.count, shots.count <= 30_000 else { throw CocoaError(.fileReadCorruptFile) }
        var cameras = [String:[Camera]]()
        for (index,shot) in shots.enumerated() {
            guard let segment = shot.segment, !segment.isEmpty, let file = shot.photo,
                  source.photos.contains(file), let camera = Camera(shot,ordinal:index+1,file:file) else { continue }
            cameras[segment,default:[]].append(camera)
        }
        var result = [UUID:[PhotoMatch]]()
        var budget = 25_000_000
        for (i,room) in rooms.enumerated() {
            guard let segment = manifest.roomPlans[i].segment, let views = cameras[segment] else { continue }
            let survey = try Measurements.photoGeometry(source.plans[i],index:i+1,room:room)
            let targets = survey.poses.map(Target.init)
            let walls = room.walls.filter { !$0.isWindow }.map { Panel($0,floor:survey.floor) }
            budget -= views.count * targets.count * (walls.count + targets.count * 2)
            guard budget >= 0 else { throw CocoaError(.fileReadTooLarge) }
            for (index,item) in room.items.enumerated() {
                try Task.checkCancellation()
                var choices = views.compactMap { evidence(index,in:targets,walls:walls,camera:$0) }
                if choices.isEmpty {
                    choices = views.compactMap { nearby(targets[index],walls:walls,camera:$0) }
                }
                if !choices.isEmpty { result[item.id] = select(choices) }
            }
        }
        return result
    }
}
