import SwiftUI
import MetalKit
import simd

/// Yaw and pitch belong to the viewer. Nothing in this view can edit a placement.
struct FurnitureOrbit {
    var yaw: Float = 0
    var pitch: Float = 0

    func camera(for type: String, bounds: StudioBounds, size: SIMD2<Float>) -> StudioCamera {
        let angle = FurniturePreviews.viewingAngle(type)
        var camera = StudioCamera(bounds:bounds,size:size)
        camera.yaw = angle.0 + yaw
        camera.elevation = min(1.45, max(0.08, angle.1 + pitch))
        // The circumscribed footprint keeps the scale constant throughout a turn.
        let diameter = length(SIMD2(bounds.size.x,bounds.size.z))
        let height = bounds.size.y * cos(camera.elevation) + diameter * sin(camera.elevation)
        camera.zoom = min(0.86 * camera.span.x / max(diameter,0.001),
                          0.86 * camera.span.y / max(height,0.001))
        return camera
    }
}

struct FurnitureTurntable: View {
    let item: Furnishing
    let mesh: SurfaceMesh?
    @State private var orbit = FurnitureOrbit()
    @GestureState private var drag = CGSize.zero
    private let text = AIText.pick

    private func rotated(_ delta: CGSize) -> FurnitureOrbit {
        let initial = FurniturePreviews.viewingAngle(item.type).1
        let yaw = orbit.yaw - Float(delta.width) * .pi / 128
        let pitch = min(1.45-initial,max(0.08-initial,orbit.pitch + Float(delta.height) / 105))
        return FurnitureOrbit(yaw:yaw.truncatingRemainder(dividingBy:2 * .pi),pitch:pitch)
    }

    var body: some View {
        VStack(spacing:0) {
            OrbitSurface(item:item,mesh:mesh,orbit:rotated(drag))
                .allowsHitTesting(false)
                .frame(maxWidth:.infinity).frame(height:174)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:2)
                    .updating($drag) {value,state,_ in state = value.translation}
                    .onEnded {value in orbit = rotated(value.translation)})
                .onTapGesture(count:2) {orbit = .init()}
                .accessibilityElement(children:.ignore)
                .accessibilityLabel(text("360도 미리보기","360° preview"))
                .accessibilityValue(item.displayTitle)
                .accessibilityIdentifier("furniture.preview.orbit")
            HStack(spacing:6) {
                Text("360°").font(.callout.bold())
                Text(text("드래그로 회전","Drag to rotate")).font(.callout).foregroundStyle(.primary.opacity(0.78))
                Spacer(minLength:0)
                action("chevron.left",text("미리보기 왼쪽 회전","Orbit left")) {orbit = rotated(CGSize(width:32,height:0))}
                action("arrow.counterclockwise",text("시점 초기화","Reset view")) {orbit = .init()}
                action("chevron.right",text("미리보기 오른쪽 회전","Orbit right")) {orbit = rotated(CGSize(width:-32,height:0))}
            }.padding(.horizontal,11).frame(height:34)
        }
        .background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:14))
        .clipShape(RoundedRectangle(cornerRadius:14))
        .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(.primary.opacity(0.09)))
    }

    private func action(_ symbol:String, _ name:String, perform:@escaping ()->Void) -> some View {
        Button(action:perform) {
            Image(systemName:symbol).frame(width:23,height:26).contentShape(Rectangle())
        }.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
}

private struct OrbitSurface: NSViewRepresentable {
    let item: Furnishing
    let mesh: SurfaceMesh?
    let orbit: FurnitureOrbit

    func makeNSView(context: Context) -> OrbitView {
        OrbitView(frame:.zero,device:MTLCreateSystemDefaultDevice())
    }
    func updateNSView(_ view:OrbitView, context:Context) {
        view.show(item,mesh:mesh,orbit:orbit)
    }
}

/// On-demand Metal draws only while the camera, item or viewport changes.
private final class OrbitView: MTKView {
    private var renderer: StudioRenderer?
    private var item: Furnishing?
    private var meshID: UUID?
    private var orbit = FurnitureOrbit()
    private let errorLabel = NSTextField(wrappingLabelWithString:StudioFailure.render.localizedDescription)

    override init(frame:NSRect,device:MTLDevice?) {
        super.init(frame:frame,device:device)
        isPaused = true
        enableSetNeedsDisplay = true
        colorPixelFormat = StudioRenderer.outputFormat
        colorspace = CGColorSpace(name:CGColorSpace.sRGB)
        if let device {renderer = try? StudioRenderer(device:device)}
        renderer?.backdrop = .showroom
        errorLabel.alignment = .center
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(errorLabel)
        NSLayoutConstraint.activate([
            errorLabel.centerXAnchor.constraint(equalTo:centerXAnchor),
            errorLabel.centerYAnchor.constraint(equalTo:centerYAnchor),
            errorLabel.widthAnchor.constraint(lessThanOrEqualTo:widthAnchor,multiplier:0.85)
        ])
        errorLabel.isHidden = renderer != nil
    }
    required init(coder:NSCoder) {fatalError("Use init(frame:device:)")}

    func show(_ product:Furnishing, mesh:SurfaceMesh?, orbit:FurnitureOrbit) {
        guard let renderer else {return}
        let changed = meshID != mesh?.id || item != product
        guard changed || orbit.yaw != self.orbit.yaw || orbit.pitch != self.orbit.pitch else {return}
        if changed {
            let source = mesh ?? SceneGeometry.furniture(FurniturePreviews.displayItem(product))
            do {
                guard !source.indices.isEmpty else {throw StudioFailure.invalidGeometry}
                try renderer.update([DrawPart(mesh:source)],refit:true)
                item = product
                meshID = mesh?.id
            } catch {
                item = nil
                errorLabel.isHidden = false
                return
            }
        }
        self.orbit = orbit
        needsDisplay = true
    }

    override func draw(_ dirtyRect:NSRect) {
        guard let renderer, let item, bounds.width > 0, bounds.height > 0,
              let drawable = currentDrawable else {return}
        renderer.camera = orbit.camera(for:item.type,bounds:renderer.camera.bounds,
                                       size:[Float(bounds.width),Float(bounds.height)])
        do {
            try renderer.draw(into:drawable.texture,presenting:drawable,scale:Float(window?.backingScaleFactor ?? 1))
            errorLabel.isHidden = true
        } catch {errorLabel.isHidden = false}
    }
}
