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
            // A wide unit remains intact unless multiple fronts have been confirmed.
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

    /// Shapes are relative to the measured support, never a home's coordinate system.
    private func reviewed(_ item: Block, kind: String, fallback: Furnishing) -> SurfaceMesh {
        if ["laundry","washer","dryer","fridge"].contains(kind) {
            return appliance(item,kind:kind)
        }
        var piece = SurfaceMesh(name:kind,layer:"furniture",vertices:[],indices:[])
        let w = item.size.x, h = item.size.y, d = item.size.z
        let shell = SurfaceColor(srgb:item.color), dark = SurfaceColor(srgb:0x242930)
        func box(_ x:Float,_ y:Float,_ z:Float,_ dx:Float,_ dy:Float,_ dz:Float,_ c:SurfaceColor) {
            piece.box([x*w,y*h,z*d],[dx*w,dy*h,dz*d],c,radius:0.003)
        }
        switch kind {
        case "countertop_appliance":
            box(0,0.5,-0.025,1,1,0.95,shell)
            box(0,0.5,0.467,0.925,0.91,0.066,dark)
            box(0,0.53,0.502,0.79,0.57,0.012,SurfaceColor(srgb:0x515961))
            box(0,0.872,0.501,0.51,0.021,0.01,shell)
        case "standing_desk":
            box(0,0.982,0,1,0.036,1,shell)
            for x: Float in [-0.4,0.4] {
                box(x,0.49,0,0.052,0.95,0.14,dark)
                box(x,0.016,0,0.061,0.032,0.92,dark)
            }
        case "mirror":
            box(0,0.027,0,0.8,0.054,1,shell)
            box(0,0.2,0,0.06,0.36,0.09,shell)
            for (r,z,tint): (Float,Float,SurfaceColor) in [(1,0,shell),(0.94,0.03,SurfaceColor(srgb:0xb0c6ce))] {
                let center = SIMD3<Float>(0,0.63*h,z*d)
                let index = UInt32(piece.vertices.count)
                piece.vertices.append(SurfaceVertex(position:center,normal:[0,0,1],color:tint))
                for i in 0...32 {
                    let a = Float(i)*Float.pi/16
                    let p = center+SIMD3<Float>(cosf(a)*r*w/2,sinf(a)*r*h*0.37,0)
                    piece.vertices.append(SurfaceVertex(position:p,normal:[0,0,1],color:tint))
                    if i>0 {piece.indices += [index,index+UInt32(i),index+UInt32(i+1)]}
                }
            }
        case "tree":
            box(0,0.13,0,0.08,0.26,0.08,dark)
            box(0,0.016,0,0.76,0.032,0.04,dark)
            box(0,0.016,0,0.04,0.032,0.76,dark)
            for level in 0..<4 {
                let radius = 0.5-Float(level)*0.09, low = 0.17+0.16*Float(level)
                let top = SIMD3<Float>(0,h*(low+0.35),0)
                func rim(_ n: Int) -> SIMD3<Float> {
                    let angle = Float(n)*Float.pi/8
                    return [w*radius*cosf(angle),h*low,d*radius*sinf(angle)]
                }
                for i in 0..<16 {
                    let a = rim(i), b = rim(i+1)
                    let normal = simd_normalize(simd_cross(top-a,b-a))
                    let start = UInt32(piece.vertices.count)
                    for p in [a,top,b] {piece.vertices.append(SurfaceVertex(position:p,normal:normal,color:shell))}
                    piece.indices += [start,start+1,start+2]
                }
            }
        case "open_shelf":
            let columns = max(1,min(8,Int(round(w/0.45))))
            let rows = max(1,min(8,Int(round(h/0.5))))
            for j in 0...columns {box((Float(j)/Float(columns)-0.5)*0.978,0.5,0,0.022,1,1,shell)}
            for j in 0...rows {box(0,0.01+Float(j)/Float(rows)*0.98,0,1,0.02,1,shell)}
        case "monitor","television":
            let lift:Float = kind == "monitor" ? 0.19 : 0.11
            box(0,0.017,0,0.42,0.034,1,shell)
            box(0,lift/2,-0.2,0.064,lift,0.22,shell)
            box(0,(1+lift)/2,0,1,1-lift,0.25,shell)
            box(0,(1+lift)/2,0.133,0.965,(1-lift)*0.923,0.02,SurfaceColor(srgb:0x101923))
        case "keyboard":
            box(0,0.27,0,1,0.54,1,shell)
            for col in 0..<14 {
                for row in 0..<5 {
                    box((Float(col)-6.5)/14,0.76,(Float(row)-2)/5,0.061,0.48,0.167,dark)
                }
            }
        case "media_console":
            box(0,0.96,0,1,0.08,1,shell)
            box(0,0.1,0,1,0.067,1,shell)
            for x:Float in [-0.486,-0.17,0.17,0.486] {box(x,0.46,0,0.028,0.92,0.97,shell)}
            for x:Float in [-0.33,0.33] {box(x,0.53,0,0.31,0.04,0.95,shell)}
        case "stepped_shelf":
            for stack in 0..<3 {
                let x = Float(stack-1)/3, v = Float(stack+1)/3
                for side:Float in [-1,1] {box(x+side*0.155,v/2,0,0.021,v,1,shell)}
                box(x,v-0.014,0,0.31,0.028,1,shell)
                for drawer in 0...stack {
                    let tint:UInt32 = drawer.isMultiple(of:2) ? 0xe6dbcd : 0xa97753
                    box(x,(Float(drawer)+0.48)/3,0,0.28,0.268,0.965,SurfaceColor(srgb:tint))
                }
            }
        default: return SceneGeometry.furniture(fallback)
        }
        return piece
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
            var piece = reviewed(item, kind:kind, fallback:f)
            piece.name = "observed_" + kind + "_furniture"
            parts.append(DrawPart(mesh:piece,transform:pose))
        }
        let data = try SceneGeometry.exportGLB(parts)
        _ = try SceneGeometry.loadGLB(data)
        return data
    }
}
