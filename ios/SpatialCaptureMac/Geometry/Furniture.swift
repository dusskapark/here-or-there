import Foundation
import simd

typealias SurfaceColor = SIMD4<Float>

extension SIMD4 where Scalar == Float {
    init(srgb hex: UInt32, alpha: Float = 1) {
        func linear(_ shift: Int) -> Float {
            let value = Float((hex >> shift) & 255) / 255
            return value <= 0.04045 ? value / 12.92 : powf((value + 0.055) / 1.055, 2.4)
        }
        self.init(linear(16), linear(8), linear(0), alpha)
    }
}

extension SurfaceMesh {
    /// A flat panel uses 24 vertices. Soft furniture adds a narrow rounded border
    /// by projecting the face grid onto a smaller box plus a radius.
    mutating func box(_ center: SIMD3<Float>, _ size: SIMD3<Float>, _ color: SurfaceColor,
                      radius: Float = 0, yaw: Float = 0) {
        let half = size * 0.5
        guard half.min() > 0 else { return }
        let r = min(radius, half.min() * 0.85)
        let inner = half - r
        let count = r > 0 ? 4 : 2
        let c = cosf(yaw), s = sinf(yaw)
        func rotate(_ v: SIMD3<Float>) -> SIMD3<Float> { SIMD3(v.x*c+v.z*s, v.y, v.z*c-v.x*s) }
        func sample(_ axis: Int, _ i: Int) -> Float {
            if i == 0 { return -half[axis] }
            if i == count-1 { return half[axis] }
            return i == 1 ? -inner[axis] : inner[axis]
        }
        for axis in 0..<3 {
            let u = (axis+1)%3, v = (axis+2)%3
            for sign: Float in [-1,1] {
                var point = SIMD3<Float>.zero, normal = SIMD3<Float>.zero
                point[axis] = sign * half[axis]
                normal[axis] = sign
                for j in 0..<count {
                    point[v] = sample(v, j)
                    for i in 0..<count {
                        point[u] = sample(u, i) * sign
                        var p = point
                        if r > 0 {
                            let anchor = simd_clamp(point, -inner, inner)
                            normal = simd_normalize(point-anchor)
                            p = anchor + normal*r
                        }
                        let index = UInt32(vertices.count), step = UInt32(count)
                        vertices.append(SurfaceVertex(position: center+rotate(p), normal: rotate(normal), color: color))
                        if i > 0 && j > 0 {
                            indices += [index-step-1, index-step, index, index-step-1, index, index-1]
                        }
                    }
                }
            }
        }
    }
}

extension SceneGeometry {
    static func furniture(_ item: Furnishing) -> SurfaceMesh {
        var mesh = SurfaceMesh(name: item.name, layer: "furniture", vertices: [], indices: [])
        let size = SIMD3<Float>(item.width, item.height, item.depth) / 100
        guard size.min() > 0, size.max() < 1000, size.x.isFinite, size.y.isFinite, size.z.isFinite else { return mesh }
        let color = item.color.hasPrefix("#") ? String(item.color.dropFirst()) : item.color
        let body = SurfaceColor(srgb: UInt32(color, radix: 16) ?? 0x84A0AC)
        let shadow = body * SIMD4(0.56,0.56,0.56,1)
        let iron = SurfaceColor(srgb: 0x403d38), linen = SurfaceColor(srgb: 0xf5eee4)
        let oak = SurfaceColor(srgb: 0xaa7f52), accent = SurfaceColor(srgb: 0xb6bfc4)
        // x and z symmetric about the footprint, y starts at the floor, front faces +Z.
        func part(_ x: Float, _ y: Float, _ z: Float, _ w: Float, _ h: Float, _ d: Float,
                  _ tint: SurfaceColor, _ r: Float = 0.006) {
            mesh.box(SIMD3(x,y,z)*size, SIMD3(w,h,d)*size, tint, radius: r)
        }
        if let boxes = item.boxes, item.validBoxes {
            for b in boxes {
                part((b[0]+b[3]-1)/2,(b[1]+b[4])/2,(b[2]+b[5]-1)/2,
                     b[3]-b[0],b[4]-b[1],b[5]-b[2],body)
            }
            return mesh
        }
        let sides: [Float] = [-1,1]
        func legs(_ height: Float, _ width: Float, _ tint: SurfaceColor) {
            for x in sides {
                for z in sides {
                    part(x*(0.47-width/2), height/2, z*0.4, width, height, min(width*1.2,0.14), tint)
                }
            }
        }
        switch item.type {
        case "sofa":
            legs(0.13,0.045,iron)
            part(0,0.235,0,1,0.23,1,shadow,0.034)
            part(0,0.61,-0.407,1,0.71,0.186,body,0.04)
            for s in sides { part(s*0.44,0.51,0.055,0.12,0.39,0.89,body,0.045) }
            let n = max(1, min(6, Int((size.x/0.8).rounded())))
            let w = Float(0.76)/Float(n)
            for j in 0..<n {
                let x = (Float(j)+0.5)*w - 0.38
                part(x,0.427,0.09,w*0.988,0.17,0.815,body,0.036)
                part(x,0.751,-0.229,w*0.988,0.498,0.225,body,0.063)
            }
        case "bed":
            part(0,0.5,-0.48,1,1,0.04,body)
            part(0,0.15,0.02,1,0.3,0.96,shadow)
            part(0,0.409,0.02,0.986,0.24,0.957,linen,0.04)
            part(0,0.541,0.16,0.996,0.091,0.68,body,0.026)
            part(0,0.593,0.343,1,0.05,0.178,accent,0.012)
            let pillows: [Float] = size.x < 1.2 ? [0] : [-0.233,0.233]
            for x in pillows { part(x,0.594,-0.336,pillows.count == 1 ? 0.75 : 0.417,0.17,0.202,linen,0.061) }
        case "chair":
            legs(0.53,0.084,iron)
            part(0,0.544,0,1,0.097,1,body,0.019)
            for s in sides { part(s*0.41,0.753,-0.448,0.088,0.463,0.087,iron) }
            part(0,0.862,-0.443,1,0.276,0.112,body,0.019)
        case "desk", "table":
            part(0,0.962,0,1,0.076,1,body)
            if item.type == "table" {
                legs(0.925,0.072,body)
                if item.height <= 50 { part(0,0.337,0,0.945,0.049,0.84,body) }
            } else {
                part(-0.464,0.462,0,0.05,0.924,0.96,body)
                part(0.348,0.462,0,0.283,0.924,0.95,shadow)
                for j in 0..<3 {
                    let y = 0.18 + Float(j)*0.29
                    part(0.348,y,0.485,0.274,0.278,0.03,body)
                    part(0.348,y+0.075,0.497,0.074,0.018,0.006,iron)
                }
            }
        case "shelf":
            let grid = item.height <= 100 && item.depth >= 30
            let cols = max(1,min(12,Int((size.x/(grid ? 0.38 : 0.85)).rounded())))
            let rows = max(1,min(15,Int((size.y/(grid ? 0.37 : 0.334)).rounded())))
            let w = min(0.1,0.026/size.x), h = min(0.1,0.026/size.y)
            if !grid { part(0,0.5,-0.49,1,1,0.02,shadow) }
            for i in 0...cols { part((Float(i)/Float(cols)-0.5)*(1-w),0.5,0,w,1,1,body) }
            for j in 0...rows { part(0,h/2+(1-h)*Float(j)/Float(rows),0,1-2*w,h,1,body) }
        case "cabinet", "wardrobe", "appliance":
            part(0,0.035,0,0.94,0.07,0.89,shadow)
            part(0,0.535,-0.045,1,0.93,0.91,shadow)
            let n = max(1,min(10,Int((size.x/0.52).rounded())))
            let w = 1/Float(n)
            for i in 0..<n {
                let x = (Float(i)+0.5)*w - 0.5
                part(x,0.535,0.441,w*0.98,0.923,0.062,body)
                part(x+(i%2 == 0 ? 0.367 : -0.367)*w,0.52,0.483,w*0.047,0.125,0.034,iron)
            }
        case "rug":
            part(0,0.45,0,1,0.9,1,shadow,0.013)
            part(0,0.925,0,0.94,0.15,0.94,body,0)
        default:
            part(0,0.5,0,1,1,1,body)
            part(0,0.5,0.492,0.93,0.9,0.016,oak)
        }
        return mesh
    }
}
