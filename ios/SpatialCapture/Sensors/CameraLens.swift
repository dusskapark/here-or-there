import ARKit
import AVFoundation
import SwiftUI

/// Keep the AR view mounted during short supplemental camera captures, so that the
/// session, world origin and render size stay stable when returning to the main lens.
struct LivePreview: View {
    @ObservedObject var engine: CaptureEngine

    var body: some View {
        ZStack {
            CameraPreview(engine: engine)
                .scaleEffect(engine.zoom.crop)
            if engine.supplemental {
                WidePreview(session: engine.ultra.session)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

private final class LensView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

private struct WidePreview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> LensView {
        let view = LensView()
        view.preview.videoGravity = .resizeAspectFill
        view.preview.session = session
        if let connection = view.preview.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        return view
    }
    func updateUIView(_ uiView: LensView, context: Context) {}
    static func dismantleUIView(_ uiView: LensView, coordinator: ()) {
        uiView.preview.session = nil
    }
}

extension ARWorldTrackingConfiguration {
    static var rearUltraFormat: ARConfiguration.VideoFormat? {
        supportedVideoFormats
            .filter { $0.captureDevicePosition == .back && $0.captureDeviceType == .builtInUltraWideCamera }
            .max { $0.imageResolution.width < $1.imageResolution.width }
    }
}
