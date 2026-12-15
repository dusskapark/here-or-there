#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// An intentionally synthetic backdrop for testing HUD layout on a camera-free simulator.
struct TestRoomScene: View {
    @MainActor static func frame(at x: Float) -> SensorFrame? {
        let renderer = ImageRenderer(content: TestRoomScene().frame(width: 195, height: 422))
        guard let image = renderer.uiImage?.jpegData(compressionQuality: 0.85) else { return nil }
        return SensorFrame(
            jpeg: image, thumbnail: image, date: Date(), timestamp: 1 + Double(x),
            width: 195, height: 422,
            transform: [1,0,0,0, 0,1,0,0, 0,0,1,0, x,1,0,1],
            intrinsics: [200,0,0, 0,200,0, 97.5,211,1], tracking: "normal",
            quality: nil, depth: nil, confidence: nil, depthWidth: nil, depthHeight: nil,
            orientation: 1, manual: false, inferredRoom: L10n.text("거실"))
    }

    // Layout and coverage use the same perspective corners, centered at the crop origin.
    private static let back = [CGPoint(x: 68, y: 239), CGPoint(x: 323, y: 239),
                               CGPoint(x: 323, y: 554), CGPoint(x: 68, y: 554)]
    private static let left = [CGPoint(x: -100, y: 4), back[0], back[3], CGPoint(x: -100, y: 753)]
    private static let right = [back[1], CGPoint(x: 490, y: 4), CGPoint(x: 490, y: 753), back[2]]
    private static let window = [CGPoint(x: 87, y: 269), CGPoint(x: 176, y: 269),
                                 CGPoint(x: 176, y: 522), CGPoint(x: 87, y: 522)]

    static func surfaces(zoom: CGFloat) -> [ScanSurface] {
        func project(_ shape: [CGPoint]) -> [CGPoint] {
            shape.map { CGPoint(x: 0.5 + ($0.x / 390 - 0.5) * zoom,
                                y: 0.5 + ($0.y / 844 - 0.5) * zoom) }
        }
        return [
            ScanSurface(kind: .wall, points: project(left), state: .unseen),
            ScanSurface(kind: .wall, points: project(right), state: .single),
            ScanSurface(kind: .wall, points: project(back), state: .multiple),
            ScanSurface(kind: .window, points: project(window), state: .single)
        ]
    }

    static var mapLines: [ScanMapLine] {
        func edge(_ x: CGFloat, _ z: CGFloat, _ u: CGFloat, _ v: CGFloat,
                  _ kind: ScanSurface.Kind = .wall) -> ScanMapLine {
            ScanMapLine(start: CGPoint(x: x, y: z), end: CGPoint(x: u, y: v), kind: kind)
        }
        return [
            edge(-1.9, -3.6, 1.9, -3.6), edge(-1.62, -3.6, -0.29, -3.6, .window),
            edge(-1.9, -3.6, -1.9, 1.1), edge(1.9, -3.6, 1.9, 1.1),
            edge(-1.9, 1.1, 1.9, 1.1), edge(-1.52, 1.1, -0.63, 1.1, .door),
            edge(1.9, -0.62, 1.9, 0.52, .opening),
            edge(1.9, -3.6, 4.65, -3.6), edge(4.65, -3.6, 4.65, 1.1),
            edge(1.9, 1.1, 4.65, 1.1), edge(1.9, -1.02, 4.65, -1.02),
            edge(2.31, -1.02, 3.12, -1.02, .door), edge(4.65, -3.19, 4.65, -1.54, .window)
        ]
    }

    var body: some View {
        GeometryReader { proxy in
            // Overscan fills the edges when the UI test switches to the 0.78× preview.
            Canvas { context, size in
                context.translateBy(x: size.width / 2, y: size.height / 2)
                context.scaleBy(x: proxy.size.width / 390, y: proxy.size.height / 844)
                context.translateBy(x: -195, y: -422)
                Self.paint(&context)
            }
            .frame(width: proxy.size.width * 1.4, height: proxy.size.height * 1.4)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
    }

    private static func paint(_ context: inout GraphicsContext) {
        func color(_ rgb: Int) -> Color {
            Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
        }
        func shade(_ path: Path, _ light: Int, _ dark: Int, vertical: Bool = true) {
            let box = path.boundingRect
            context.fill(path, with: .linearGradient(Gradient(colors: [color(light), color(dark)]),
                startPoint: box.origin, endPoint: CGPoint(x: vertical ? box.minX : box.maxX,
                                                        y: vertical ? box.maxY : box.minY)))
        }
        func polygon(_ vertices: [CGPoint]) -> Path {
            var path = Path()
            path.addLines(vertices)
            path.closeSubpath()
            return path
        }
        func block(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                   _ front: Int, _ bottom: Int? = nil, _ radius: CGFloat = 0) {
            shade(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: radius),
                  front, bottom ?? front)
        }
        func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ front: Int, _ bottom: Int) {
            shade(Path(ellipseIn: CGRect(x: x, y: y, width: w, height: h)), front, bottom)
        }
        func shadow(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            let rect = CGRect(x: x, y: y, width: w, height: h)
            var layer = context
            layer.translateBy(x: rect.midX, y: rect.midY)
            layer.scaleBy(x: w / h, y: 1)
            layer.fill(Path(ellipseIn: CGRect(x: -h/2, y: -h/2, width: h, height: h)),
                       with: .radialGradient(Gradient(colors: [.black.opacity(0.38), .clear]),
                                             center: .zero, startRadius: 0, endRadius: h/2))
        }

        // Ivory return walls and a tapered oak floor.
        block(-100, -190, 590, 1250, 0xc2bab0, 0xfffdf7)
        block(-100, 554, 590, 510, 0xad815a, 0xeac59d)
        for x in stride(from: -84, through: 474, by: 38) {
            let edge = CGFloat(x)
            let end = 195 + (edge - 195) * 4.25
            let plank = polygon([CGPoint(x: edge, y: 554), CGPoint(x: edge + 38, y: 554),
                                 CGPoint(x: end + 161, y: 1060), CGPoint(x: end, y: 1060)])
            context.fill(plank, with: .color(.white.opacity(x.isMultiple(of: 4) ? 0.095 : 0.025)))
            context.stroke(plank, with: .color(.brown.opacity(0.28)), lineWidth: 0.75)
        }
        shade(polygon(left), 0xb5aca0, 0xe6dfd6, vertical: false)
        shade(polygon(right), 0xddd4c5, 0xc2b6a6, vertical: false)
        shade(polygon(back), 0xfff9ed, 0xd7cdbf, vertical: false)
        block(68, 543, 255, 11, 0xf1ece0, 0xd1c7bc)
        for side in [left, right] {
            let a = side[2], b = side[3]
            shade(polygon([a, b, CGPoint(x: b.x, y: b.y - (b.y-420)/12),
                          CGPoint(x: a.x, y: a.y - (a.y-420)/12)]), 0xe9e1d6, 0xc5bcb3)
        }

        // Recessed window, pale skyline, glazing rails and sill.
        shade(polygon(window), 0x736a63, 0xc4bdb4)
        block(92, 274, 79, 242, 0x8db9d6, 0xfaf9ec)
        for (i, height) in [70, 101, 81, 132, 99, 112].enumerated() {
            let x = CGFloat(i) * 13 + 92
            block(x, 516 - CGFloat(height), 13, CGFloat(height), 0xe8e8e0, 0x79959d)
            for j in stride(from: 7, to: height, by: 11) {
                block(x+2, 516-CGFloat(j), 8, 5, 0x96b0b8)
            }
        }
        block(128, 270, 5, 249, 0x57636a)
        block(90, 368, 83, 5, 0x58646a)
        block(84, 517, 95, 7, 0xfdfaf1, 0xb2aaa2)
        block(92, 271, 79, 18, 0xe3dbcd, 0xbeb6ac)
        block(215, 301, 76, 99, 0x89684f, 0x695344)
        block(218, 304, 70, 92, 0xf8f4e8)
        block(226, 312, 54, 76, 0xe6d4bb)
        oval(235, 324, 27, 27, 0xc9764d, 0xb7613b)
        block(243, 348, 28, 40, 0x586c67, 0x334440, 14)
        block(243, 365, 28, 23, 0x465c56, 0x334440)

        // Rug, upholstered sofa, throw cushions and a low coffee table.
        shade(polygon([CGPoint(x: 73, y: 576), CGPoint(x: 311, y: 576),
                       CGPoint(x: 382, y: 692), CGPoint(x: -5, y: 692)]), 0xc2b5a0, 0xe7decb)
        shadow(82, 530, 305, 89)
        for x: CGFloat in [154, 309] { block(x, 548, 10, 23, 0x584438) }
        block(133, 485, 203, 71, 0x897f71, 0x746b60, 8)
        for x: CGFloat in [147, 234] {
            block(x, 454, 86, 65, 0xe2dccd, 0xa29a88, 10)
            block(x, 501, 86, 36, 0xeee9d8, 0xbdb3a0, 8)
            block(x, 520, 86, 16, 0xc4bba7, 0xa39a89, 6)
        }
        block(130, 479, 24, 74, 0xe6dfcf, 0xa39a89, 9)
        block(314, 479, 24, 74, 0xc2b9a6, 0x897f72, 9)
        block(159, 467, 43, 44, 0x859da0, 0x47656e, 10)
        block(267, 474, 42, 38, 0xd49568, 0x97583d, 10)
        shadow(52, 586, 244, 74)
        for x: CGFloat in [107, 222] { block(x, 569, 9, 54, 0x745340, 0x573b2f) }
        oval(84, 550, 171, 42, 0x8f684f, 0x694634)
        oval(84, 544, 171, 38, 0xe0b88c, 0xb78b68)
        block(168, 549, 48, 17, 0x596868, 0x334545, 2)
        block(171, 546, 46, 15, 0xede4d2, 0xcebea5, 2)
        oval(114, 524, 26, 33, 0xf3eee2, 0xb5a58b)
        for i in 0..<5 {
            let x = CGFloat(i) * 6 + 106
            let y = CGFloat((i * 13) % 17) + 498
            oval(x, y, 17, 30, 0x81976c, 0x395946)
        }
    }
}
#endif
