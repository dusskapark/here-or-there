import Foundation
import simd

/// The bridge returns aggregate counts and newly encoded geometry only. Camera
/// coordinates, names and source documents never cross the bridge.
enum CaptureEngine {
    enum Issue: LocalizedError {
        case invalid, damaged, tooLarge, noStructure, room, empty
        var errorDescription: String? {
            switch self {
            case .invalid: L10n.text("지원하는 로컬 SpatialCapture v1 ZIP 또는 정적 GLB 파일을 선택하세요.")
            case .damaged: L10n.text("촬영 파일의 구조 또는 체크섬이 올바르지 않습니다.")
            case .tooLarge: L10n.text("허용한 모델 또는 촬영 자료의 크기를 초과했습니다.")
            case .noStructure: L10n.text("구조를 만들 수 있는 RoomPlan 측정값이 없습니다. 사진만으로 방을 추정하지 않습니다.")
            case .room: L10n.text("가져올 수 있는 촬영 구간 번호를 1부터 선택하세요.")
            case .empty: L10n.text("가구를 제외하고 표시할 구조가 없습니다.")
            }
        }
    }

    private struct Walk {
        let room: MeasuredRoom
        let poses: [Measurements.Pose]
        let floor: Float
    }

    private struct Input {
        let meshes: [SurfaceMesh]?
        let walks: [Walk]
        let counts: [String:Int]
    }

    private static func safe<T>(_ body: () throws -> T) throws -> T {
        do { return try body() }
        catch let issue as Issue { throw issue }
        catch GeometryError.tooLarge { throw Issue.tooLarge }
        catch { throw Issue.invalid }
    }

    static func inspect(_ url: URL) throws -> [String:Int] {
        try safe { try input(url).counts }
    }

    static func build(_ url: URL, room: Int) throws -> Data {
        try safe {
            let source = try input(url)
            let count = source.counts["roomCount"] ?? 0
            guard count > 0 else { throw Issue.noStructure }
            guard room > 0, room <= count else { throw Issue.room }
            if let meshes = source.meshes { return try export(meshes, empty: false) }
            let walk = source.walks[room-1]
            var parts = SceneGeometry.room(walk.room).map { DrawPart(mesh: $0) }
            guard !parts.isEmpty else { throw Issue.noStructure }
            for (item, pose) in zip(walk.room.items, walk.poses) {
                var furniture = item
                switch item.type {
                case "sofa", "bed": furniture.color = "#DED1BC"
                case "chair": furniture.color = "#4B4D52"
                case "table", "desk": furniture.color = "#CE9F71"
                default: furniture.color = "#E5E2D9"
                }
                guard min(item.width, item.height, item.depth) > 0 else { continue }
                let placement = part(furniture, at: pose.center, yaw: pose.angle, elevation: max(0,pose.bottom-walk.floor))
                parts.append(placement)
            }
            return try SceneGeometry.exportGLB(parts)
        }
    }

    static func clean(_ glb: Data, empty: Bool) throws -> Data {
        try safe { try export(SceneGeometry.loadGLB(glb), empty: empty) }
    }

    private static func export(_ meshes: [SurfaceMesh], empty: Bool) throws -> Data {
        let parts = meshes.compactMap { mesh -> DrawPart? in
            if empty && ["furniture","loftProps"].contains(mesh.layer) { return nil }
            return DrawPart(mesh: mesh)
        }
        guard !parts.isEmpty else { throw Issue.empty }
        // GLBExport recreates the entire document, with only allowlisted semantic
        // names, layer tags, numeric geometry and linear colors from the input.
        return try SceneGeometry.exportGLB(parts)
    }

    // Draft numbers skip empty scans. Keep the original index for photo matching.
    static func hasStructure(_ room: MeasuredRoom) -> Bool {
        !room.walls.isEmpty || !room.floors.isEmpty
    }

    private static func input(_ url: URL) throws -> Input {
        guard url.isFileURL, [nil, "", "localhost"].contains(url.host), url.query == nil, url.fragment == nil
        else { throw Issue.invalid }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size > 0 else {
            throw Issue.invalid
        }
        switch url.pathExtension.lowercased() {
        case "glb":
            guard size <= 64 << 20 else { throw Issue.tooLarge }
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            guard let bytes = try file.read(upToCount: size+1), bytes.count == size else { throw Issue.invalid }
            return try Input(meshes: SceneGeometry.loadGLB(bytes), walks: [], counts: [
                "photoCount":0, "poseCount":0, "depthCount":0, "segmentCount":0, "roomCount":1,
            ])
        case "zip":
            let capture = try VerifiedCapture(url, size: size)
            var walks = [Walk]()
            for (i, data) in capture.plans.enumerated() {
                let room = try Measurements.parse(data, name: "", index: i+1)
                guard hasStructure(room) else { continue }
                let geometry = try Measurements.photoGeometry(data, index: i+1, room: room)
                walks.append(Walk(room: room, poses: geometry.poses, floor: geometry.floor))
            }
            var counts = capture.counts
            counts["roomCount"] = walks.count
            return Input(meshes: nil, walks: walks, counts: counts)
        default: throw Issue.invalid
        }
    }

    private static func part(_ item: Furnishing, at position: SIMD2<Float>, yaw: Float, elevation: Float) -> DrawPart {
        var transform = simd_float4x4(simd_quatf(angle: yaw * (.pi / 180), axis: [0,1,0]))
        transform.columns.3 = [position.x, elevation, position.y, 1]
        return DrawPart(mesh: SceneGeometry.furniture(item), transform: transform)
    }

    /// An invented open-front living room. No files, imported coordinates or inventory.
    static func sample() throws -> Data {
        try safe {
            var room = MeasuredRoom(name: "", width: 520, depth: 420, height: 275)
            room.walls = [
                MeasuredWall(x:0,z:-2.1,width:530,height:275,angle:0),
                MeasuredWall(x:-2.6,z:0,width:420,height:275,angle:90),
                MeasuredWall(x:2.6,z:0,width:420,height:67,angle:90),
                MeasuredWall(x:2.6,z:0,width:420,height:28,angle:90,bottom:247),
                MeasuredWall(x:2.6,z:0,width:420,height:180,angle:90,bottom:67,isWindow:true),
            ]
            var parts = SceneGeometry.room(room).map { DrawPart(mesh: $0) }
            func add(_ type: String, _ color: String, _ w: Float, _ d: Float, _ h: Float,
                     _ x: Float, _ z: Float, _ yaw: Float = 0, _ base: Float = 0) {
                let item = Furnishing(name:"",type:type,width:w,depth:d,height:h,color:color)
                parts.append(part(item, at: [x,z], yaw: yaw, elevation: base))
            }
            add("rug","#A5B8B5",265,176,1.6,0,0)
            add("sofa","#F0DFCA",216,91,87,-0.18,-1.46)
            add("table","#C59564",112,60,45,-0.18,-0.18,0,0.016)
            add("chair","#765047",63,62,89,1.78,-0.43,-68)
            add("shelf","#EBEBE4",135,36,180,-2.34,-1.12,90)
            add("cabinet","#A67858",140,42,74,-2.31,0.84,90)
            return try SceneGeometry.exportGLB(parts)
        }
    }
}
