import SceneKit
import SwiftUI

/// Parse a private snapshot before replacing an existing model. After decoding, the
/// scene is handed off to the main actor, which owns all camera and UI interactions.
final class USDZPreview: @unchecked Sendable {
    let scene: SCNScene
    let center: SIMD3<Float>
    let radius: Float

    init(data: Data) throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false,
                               attributes: [.protectionKey: FileProtectionType.complete])
        defer { try? fm.removeItem(at: folder) }
        // SceneKit needs the extension to choose its USDZ reader. Never point it
        // at a provider-owned directory or a folder containing other projects.
        let file = folder.appendingPathComponent("Model.usdz")
        try data.write(to: file, options: .completeFileProtection)
        let scene = try SCNScene(url: file, options: [
            .checkConsistency: true, .overrideAssetURLs: true, .assetDirectoryURLs: [folder],
            .convertToYUp: true, .createNormalsIfAbsent: true
        ])
        var hasGeometry = false
        scene.rootNode.enumerateChildNodes { node, _ in
            if let geometry = node.geometry, geometry.elementCount > 0 { hasGeometry = true }
            node.removeAllAnimations()
            node.camera = nil
            node.light = nil
        }
        let bounds = scene.rootNode.boundingBox
        let lo = SIMD3<Float>(bounds.min), hi = SIMD3<Float>(bounds.max)
        let radius = simd_length(hi - lo) * 0.5
        guard hasGeometry, radius.isFinite, radius > 0 else { throw CocoaError(.fileReadCorruptFile) }
        self.center = (hi + lo) * 0.5
        self.radius = radius
        self.scene = scene
    }
}

struct USDZCanvas: UIViewRepresentable {
    let preview: USDZPreview
    let viewpoint: UUID

    final class Coordinator {
        var lastViewpoint: UUID?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.backgroundColor = UIColor(Color.paper)
        view.antialiasingMode = .multisampling4X
        view.scene = preview.scene
        view.autoenablesDefaultLighting = true
        view.allowsCameraControl = true
        view.accessibilityIdentifier = "model.usdz"
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        guard context.coordinator.lastViewpoint != viewpoint else { return }
        context.coordinator.lastViewpoint = viewpoint
        let point = SCNNode()
        let camera = SCNCamera()
        camera.projectionDirection = .horizontal
        camera.fieldOfView = 42
        camera.zNear = Double(preview.radius) * 0.002
        camera.zFar = Double(preview.radius) * 100
        point.camera = camera
        let direction = simd_normalize(SIMD3<Float>(0.34, 1.18, 0.82))
        point.simdPosition = preview.center + direction * (preview.radius * 3.1)
        point.simdLook(at: preview.center)
        view.pointOfView = point
        let orbit = view.defaultCameraController
        orbit.stopInertia()
        orbit.interactionMode = .orbitTurntable
        orbit.automaticTarget = false
        orbit.target = SCNVector3(preview.center)
    }
}
