import Foundation
import simd

/// Rebuild the walkable area from this layout's floor, partitions and current
/// furniture. World coordinates are metres. No room IDs depend on a scan order.
struct RoomPlacement {
    enum Result {
        case placed(PlacedItem), unknownRoom, noFit
    }

    private typealias Point = SIMD2<Float>
    private let step: Float
    private let origin: Point
    private let width, depth: Int
    private var count: Int { width * depth }
    private var floor: [Bool]
    private var obstruction: [Bool]
    private var offsets: [Int] { [1,-1,width,-width] }

    init?(models:[SurfaceMesh], floorY:Float, height:Float) {
        let bases = models.filter { $0.layer == "base" }
        var low = Point(repeating:.infinity), high = -low
        for m in bases {
            for v in m.vertices {
                let p = Point(v.position.x,v.position.z)
                low = min(low,p)
                high = max(high,p)
            }
        }
        let size = high-low
        guard size.min() > 0, size.max() <= 40, max(abs(low).max(),abs(high).max()) <= 2000 else {return nil}
        step = max(0.075,size.max()/200)
        origin = low - step*2
        width = Int(ceil(size.x/step))+4
        depth = Int(ceil(size.y/step))+4
        floor = Array(repeating:false,count:width*depth)
        obstruction = floor
        // Bound work on untrusted meshes, including many overlapping triangles.
        var budget = 4_000_000
        for mesh in models where !["furniture","loftProps"].contains(mesh.layer) {
            for t in stride(from:0,to:mesh.indices.count-2,by:3) {
                let a = mesh.vertices[Int(mesh.indices[t])].position
                let b = mesh.vertices[Int(mesh.indices[t+1])].position
                let c = mesh.vertices[Int(mesh.indices[t+2])].position
                let bottom = min(a.y,b.y,c.y)-floorY, top = max(a.y,b.y,c.y)-floorY
                let ground = mesh.layer == "base" && bottom >= -0.065 && top <= 0.065
                let clearance = mesh.layer == "loft" ? height : max(height,1.85)
                guard ground || (top > 0.065 && bottom < clearance) else {continue}
                func grid(_ v:SIMD3<Float>) -> Point { (Point(v.x,v.z)-origin)/step }
                let u = grid(a), v = grid(b), w = grid(c)
                guard u.isFinitePoint, v.isFinitePoint, w.isFinitePoint else {return nil}
                let start = max(Point.zero, min(u,min(v,w))).rounded(.down)
                let end = min(Point(Float(width-1),Float(depth-1)),max(u,max(v,w))).rounded(.down)
                guard start.x <= end.x, start.y <= end.y else {continue}
                budget -= Int(end.x-start.x+1)*Int(end.y-start.y+1)
                guard budget >= 0 else {return nil}
                // Separating axes against each cell. Thin vertical walls project
                // to lines, so testing just the triangle interior loses doors.
                let axes = [u-v,v-w,w-u].map { Point(-$0.y,$0.x) }
                let limits = axes.map { axis -> (Float,Float) in
                    let margin = ground ? Float(0) : (abs(axis.x)+abs(axis.y))*0.5
                    return (min(dot(u,axis),dot(v,axis),dot(w,axis))-margin,
                            max(dot(u,axis),dot(v,axis),dot(w,axis))+margin)
                }
                for z in Int(start.y)...Int(end.y) {
                    cells: for x in Int(start.x)...Int(end.x) {
                        let p = Point(Float(x)+0.5,Float(z)+0.5)
                        for k in 0..<3 {
                            let d = dot(p,axes[k])
                            if d < limits[k].0-0.0001 || d > limits[k].1+0.0001 {continue cells}
                        }
                        if ground { floor[z*width+x] = true } else { obstruction[z*width+x] = true }
                    }
                }
            }
        }
    }

    private func center(_ i:Int) -> Point {
        origin + (Point(Float(i%width),Float(i/width))+0.5)*step
    }

    /// Summed-area table for constant-time clearance checks at every orientation.
    private struct Mask {
        let stride: Int
        let rows: Int
        let sums: [Int]
        init(_ blocked:[Bool], _ width:Int) {
            stride = width+1
            rows = blocked.count/width
            var data = Array(repeating:0,count:(rows+1)*stride)
            for z in 0..<rows {
                var line = 0
                for x in 0..<width {
                    if blocked[z*width+x] {line += 1}
                    data[(z+1)*stride+x+1] = data[z*stride+x+1]+line
                }
            }
            sums = data
        }
        func clear(_ x:Int, _ z:Int, _ rx:Int, _ rz:Int) -> Bool {
            let a = x-rx, b = x+rx+1, c = z-rz, d = z+rz+1
            guard a >= 0, b < stride, c >= 0, d <= rows else {return false}
            return sums[d*stride+b]-sums[d*stride+a] == sums[c*stride+b]-sums[c*stride+a]
        }
    }

    // The outside border is always blocked. Label connected cores wide enough
    // for a room, then grow them back to the walls through free cells only.
    private func regions(_ free:[Bool], growingInto space:[Bool]? = nil) -> [Int] {
        var labels = Array(repeating:0,count:count)
        var queue = [Int](), head = 0
        let moves = offsets
        func flood(_ allowed:[Bool]) {
            while head < queue.count {
                let i = queue[head]
                head += 1
                for delta in moves {
                    let j = i+delta
                    if allowed[j] && labels[j] == 0 {
                        labels[j] = labels[i]
                        queue.append(j)
                    }
                }
            }
        }
        for i in free.indices where free[i] && labels[i] == 0 {
            labels[i] = i+1
            queue.append(i)
            flood(free)
        }
        if let space {
            head = 0
            flood(space)
        }
        return labels
    }

    private struct Anchor {
        let zone:Int
        let position:Point
        let tags:Set<String>
    }

    private static func key(_ s:String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
    private static let roles: [(names:Set<String>, cues:Set<String>)] = [
        (["아이방","어린이방","놀이방","kidsroom","kidroom","childsroom","childrensroom","nursery","playroom"],
         ["crib","toybox","toystorage","kidsshelf","아기침대","장난감장","장난감수납장"]),
        (["침실","안방","bedroom","masterbedroom"],["bed","침대"]),
        (["거실","livingroom","lounge"],["sofa","mediaconsole","소파"]),
        (["서재","작업실","study","office","homeoffice"],["desk","standingdesk","책상"]),
        (["주방","부엌","kitchen"],["fridge","stove","냉장고"]),
        (["식당","다이닝룸","diningroom"],["diningtable","식탁"]),
        (["세탁실","laundry","laundryroom"],["laundry","washer","세탁기"])
    ]

    private func target(_ name:String?, near:String?, space:Space, anchors:[Anchor], zones:Set<Int>) -> (Int?,[Point])? {
        let key = Self.key(name ?? "")
        let role = Self.roles.first { $0.names.contains(key) }
        let title = Self.key(space.name)
        let named = !key.isEmpty && (key == title || role?.names.contains(title) == true)
        var possible = zones
        let nearby = near.map { hint in anchors.filter { $0.tags.contains(Self.key(hint)) } } ?? []
        if near != nil { possible.formIntersection(nearby.map(\.zone)) }
        if !key.isEmpty && !named {
            // A user-specified landmark can identify a room that the GLB has
            // no name for. A plain desk or shelf alone never implies a nursery.
            if zones.count == 1, space.room != nil, Self.roles.contains(where: { $0.names.contains(title) }) {
                return nil
            }
            var cues = anchors.filter { !$0.tags.isDisjoint(with:role?.cues ?? [key]) }
            if role?.names.contains("아이방") == true && cues.isEmpty {
                cues = anchors.filter { anchor in
                    anchor.tags.contains("steppedshelf") && anchors.contains {
                        $0.zone == anchor.zone && !$0.tags.isDisjoint(with:["desk","standingdesk"])
                    }
                }
            }
            if !cues.isEmpty { possible.formIntersection(cues.map(\.zone)) }
            else if near == nil {return nil}
        }
        if name == nil && near == nil {return (nil,[])}
        guard possible.count == 1, let zone = possible.first else {return nil}
        return (zone,nearby.filter { $0.zone == zone }.map(\.position))
    }

    func choose(_ item:Furnishing, space:Space, models:[SurfaceMesh], others:[PlacedItem],
                room:String?, near:String?, sampleLayout:Bool) -> Result {
        if let measured = space.room, item.height > measured.height {return .noFit}
        let walls = floor.indices.map { !floor[$0] || obstruction[$0] }
        let barrier = Mask(walls,width)
        let radius = Int(0.57/step)
        let cores = floor.indices.map { barrier.clear($0%width,$0/width,radius,radius) }
        let zone = regions(cores,growingInto:walls.map(!))
        let zones = Set(zone).subtracting([0])
        guard !zones.isEmpty else {return .noFit}
        var anchors = [Anchor]()
        var blocked = walls
        for other in others {
            let p = Point(other.x,other.z)
            guard p.isFinitePoint, abs(p).max() <= 2000, other.angle.isFinite, other.item.valid else {return .noFit}
            let cell = (p-origin)/step
            let x = Int(cell.x), z = Int(cell.y)
            let w = other.item.width/200, d = other.item.depth/200
            let angle = other.angle * .pi/180
            let u = Point(cos(angle),-sin(angle)), v = Point(-u.y,u.x)
            let r = Int(ceil((w+d)/step))+1
            guard x+r >= 0, x-r < width, z+r >= 0, z-r < depth else {continue}
            var tags:Set<String> = [Self.key(other.item.type),Self.key(other.item.name)]
            if let k = other.modelIndex, models.indices.contains(k) {
                tags.insert(Self.key(models[k].name.replacingOccurrences(of:"observed_",with:"").replacingOccurrences(of:"_furniture",with:"")))
            }
            var votes = [Int:Int]()
            for row in max(0,z-r)...min(depth-1,z+r) {
                for col in max(0,x-r)...min(width-1,x+r) {
                    let i = row*width+col, delta = center(i)-p
                    if abs(dot(delta,u)) <= w+step*0.71 && abs(dot(delta,v)) <= d+step*0.71 {
                        if zone[i] > 0 {votes[zone[i],default:0] += 1}
                        if other.item.type != "rug", (other.elevation ?? 0) < max(1.85,item.height/100) {blocked[i] = true}
                    }
                }
            }
            if let best = votes.max(by:{ $0.value < $1.value }), best.value*2 > votes.values.reduce(0,+) {
                anchors.append(Anchor(zone:best.key,position:p,tags:tags))
            }
        }
        guard let (wanted,landmarks) = target(room,near:near,space:space,anchors:anchors,zones:zones) else {return .unknownRoom}

        let occupied = Mask(blocked,width)
        let margin = Int(ceil(0.30/step - 0.5)) // half of a 60 cm walking lane
        let walk = floor.indices.map { occupied.clear($0%width,$0/width,margin,margin) }
        let paths = regions(walk)
        let moves = offsets
        let gates = zone.indices.map { i in zone[i] > 0 && moves.contains { zone[i+$0] > 0 && zone[i+$0] != zone[i] } }
        let entrances = Mask(gates,width)
        // A clear spot trapped behind furniture is not a reachable shelf.
        // When there is a walkable entrance, require access from that network.
        var entryPaths = [Int:Set<Int>]()
        for i in gates.indices where gates[i] && paths[i] != 0 {
            entryPaths[zone[i],default:[]].insert(paths[i])
        }
        let available = Mask(zone.indices.map { blocked[$0] || zone[$0] == 0 || (wanted != nil && zone[$0] != wanted) },width)
        let halfW = Int(ceil(item.width/200/step)), halfD = Int(ceil(item.depth/200/step))
        let aisle = Int(ceil(0.60/step))
        let againstWall = ["shelf","storage","wardrobe","cabinet","desk","bed","sofa"].contains(item.type)
        var options = [(score:Float, index:Int, turn:Int, rx:Int, rz:Int, front:Int)]()
        for i in zone.indices where !blocked[i] && zone[i] > 0 && (wanted == nil || zone[i] == wanted) {
            let x = i%width, z = i/width
            for (turn,dx,dz) in [(0,0,1),(90,1,0),(180,0,-1),(270,-1,0)] {
                let rx = dx == 0 ? halfW : halfD, rz = dx == 0 ? halfD : halfW
                guard available.clear(x,z,rx,rz), entrances.clear(x,z,rx+margin,rz+margin) else {continue}
                let distance = halfD+aisle/2+1
                let fx = x+dx*distance, fz = z+dz*distance
                guard available.clear(fx,fz,dx == 0 ? halfW : aisle/2,dz == 0 ? halfW : aisle/2),
                      walk[fz*width+fx] else {continue}
                if let lanes = entryPaths[zone[i]], !lanes.contains(paths[fz*width+fx]) {continue}
                var score:Float = cores[i] ? 0 : 1
                if againstWall {
                    // Prefer a wall behind the full back, never an opening.
                    score = 0
                    for lateral in [-halfW,0,halfW] {
                        let backX = x-dx*(halfD+1)+dz*lateral
                        let backZ = z-dz*(halfD+1)-dx*lateral
                        if barrier.clear(backX,backZ,0,0) {score += 2}
                    }
                }
                if let distance = landmarks.map({ simd_distance($0,center(i)) }).min() { score += distance }
                if !occupied.clear(fx,fz,margin+1,margin+1) {score += 1}
                options.append((score,i,turn,rx,rz,fz*width+fx))
            }
        }
        // A valid new walking area must preserve every existing connected
        // route outside the new footprint, including routes between doors.
        for option in options.sorted(by: { $0.score < $1.score }).prefix(96) {
            let i = option.index, p = center(i)
            let placed = PlacedItem(item:item,x:p.x,z:p.y,angle:Float(option.turn))
            guard Measurements.warnings(others+[placed],room:space.room,sampleLayout:sampleLayout,only:placed.id)[placed.id] == nil else {continue}
            var after = walk
            for z in max(0,i/width-option.rz-margin)...min(depth-1,i/width+option.rz+margin) {
                for x in max(0,i%width-option.rx-margin)...min(width-1,i%width+option.rx+margin) {after[z*width+x] = false}
            }
            guard after[option.front] else {continue}
            let remaining = regions(after)
            var links = [Int:Int]()
            let connected = after.indices.allSatisfy { cell in
                guard after[cell] else {return true}
                if let component = links[paths[cell]] {return component == remaining[cell]}
                links[paths[cell]] = remaining[cell]
                return true
            }
            if connected { return .placed(placed) }
        }
        return .noFit
    }
}

private extension SIMD2 where Scalar == Float {
    var isFinitePoint: Bool {x.isFinite && y.isFinite}
}
