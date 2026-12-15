import Foundation
import simd

/// Typed, metric scene from the local solver. The Python worker cannot supply
/// file references, GLB extras or executable material definitions.
struct HomeScene: Decodable {
    struct Block: Decodable {
        let layer, kind: String?
        let component: Int?
        let center, size: SIMD3<Float>
        let yaw: Float
        let color: UInt32
        var valid: Bool {
            center.min() >= -1000 && center.max() <= 1000 && size.min() > 0 && size.max() <= 200 &&
            yaw.isFinite && color <= 0xffffff
        }
    }
    struct Triangle: Decodable {
        let points: [SIMD3<Float>]
        let color: UInt32
    }
    let boxes: [Block], items: [Block], triangles: [Triangle]

    private func appliance(_ item: Block, kind: String) -> SurfaceMesh {
        var result = SurfaceMesh(name:kind,layer:"furniture",vertices:[],indices:[])
        let w = item.size.x, h = item.size.y, d = item.size.z
        let body = SurfaceColor(srgb:item.color), dark = SurfaceColor(srgb:0x384049)
        result.box([0,h/2,-0.04*d],[w,h,d*0.92],body,radius:0.014)
        if kind == "fridge" {
            for (mid,height) in [(Float(0.155),Float(0.30)),(0.656,0.68)] {
                result.box([0,h*mid,d*0.46],[w*0.99,h*height,d*0.08],body,radius:0.012)
            }
            result.box([0,h*0.31,d*0.455],[w*0.98,h*0.01,d*0.07],dark)
        } else {
            // One measurement remains one movable assembly, including wide detections.
            result.box([0,h*0.86,d*0.45],[w*0.95,h*0.16,d*0.06],body*SIMD4(0.75,0.75,0.75,1))
            result.box([w*0.23,h*0.86,d*0.489],[w*0.24,h*0.08,d*0.02],dark)
            let r = min(w*0.40,h*0.32)
            for (radius,z,color) in [(r,d*0.47,SurfaceColor(srgb:0xb4b9bd)),(r*0.83,d*0.49,dark)] {
                let center = SIMD3<Float>(0,h*0.42,z)
                let index = UInt32(result.vertices.count)
                result.vertices.append(SurfaceVertex(position:center,normal:[0,0,1],color:color))
                for i in 0...32 {
                    let a = Float(i)*Float.pi/16
                    let pos = center+SIMD3<Float>(cosf(a)*radius,sinf(a)*radius,0)
                    result.vertices.append(SurfaceVertex(position:pos,normal:[0,0,1],color:color))
                    if i>0 {result.indices += [index,index+UInt32(i),index+UInt32(i+1)]}
                }
            }
        }
        return result
    }

    func model() throws -> Data {
        guard !triangles.isEmpty, triangles.count <= 20000, !boxes.isEmpty, boxes.count <= 18000,
              items.count <= 150 else {throw GeometryError.tooLarge}
        func mesh(_ layer: String) -> SurfaceMesh {
            SurfaceMesh(name:layer,layer:layer,vertices:[],indices:[])
        }
        var base = mesh("base")
        for face in triangles {
            let p = face.points
            guard p.count == 3, p.allSatisfy({$0.min() >= -1000 && $0.max() <= 1000}) else {
                throw GeometryError.invalid
            }
            let i = UInt32(base.vertices.count)
            for v in p {base.vertices.append(SurfaceVertex(position:v,normal:[0,1,0],color:SurfaceColor(srgb:face.color)))}
            base.indices += simd_cross(p[1]-p[0],p[2]-p[0]).y > 0 ? [i,i+1,i+2] : [i,i+2,i+1]
        }
        var parts = [DrawPart(mesh:base)]
        // Preserve independent wall runs and fitted assemblies for Blender editing.
        // Never accept an object name from the capture.
        let groups = Dictionary(grouping:boxes) { block in
            String(block.component ?? 0) + ":" + (block.layer ?? "")
        }
        for key in groups.keys.sorted() {
            guard let tag = groups[key]?.first?.layer else {throw GeometryError.invalid}
            let glass = tag.hasSuffix("Glass")
            let layer = glass ? String(tag.dropLast(5)) : tag
            guard ["base","low","upper","loft","fixed"].contains(layer) else {throw GeometryError.invalid}
            var piece = mesh(layer)
            for block in groups[key] ?? [] {
                guard block.valid else {throw GeometryError.invalid}
                piece.box(block.center,block.size,SurfaceColor(srgb:block.color,alpha:glass ? 0.26 : 1),yaw:block.yaw)
            }
            parts.append(DrawPart(mesh:piece))
        }
        for item in items {
            guard item.valid, let kind = item.kind else {throw GeometryError.invalid}
            let f = Furnishing(name:kind,type:kind,width:item.size.x*100,depth:item.size.z*100,
                               height:item.size.y*100,color:String(format:"#%06x",item.color))
            var pose = simd_float4x4(simd_quatf(angle:item.yaw,axis:[0,1,0]))
            pose.columns.3 = SIMD4(item.center,1)
            var piece = ["fridge","laundry"].contains(kind) ? appliance(item, kind:kind) : SceneGeometry.furniture(f)
            piece.name = "observed_" + kind + "_furniture"
            parts.append(DrawPart(mesh:piece,transform:pose))
        }
        let data = try SceneGeometry.exportGLB(parts)
        _ = try SceneGeometry.loadGLB(data)
        return data
    }
}
