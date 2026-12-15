import SwiftUI

extension View {
    @ViewBuilder
    func captureGlassGroup() -> some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 4) { self }
        } else {
            self
        }
    }

    func captureSurface(
        _ shape: some Shape,
        interactive: Bool = false,
        prominent: Bool = false
    ) -> some View {
        modifier(CaptureSurface(shape: shape, interactive: interactive, prominent: prominent))
    }
}

private struct CaptureSurface<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let prominent: Bool
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder
    func body(content: Content) -> some View {
        let blue = Color(red: 0.05, green: 0.33, blue: 0.96)
        if opaque || contrast == .increased {
            content.background(prominent ? blue : Color(white: 0.09), in: shape)
        } else if #available(iOS 26, *) {
            content.glassEffect(.regular.tint(prominent ? blue : .black.opacity(0.48))
                .interactive(interactive), in: shape)
        } else {
            content
                .background(prominent ? blue : .black.opacity(0.45), in: shape)
                .background(.thinMaterial, in: shape)
                .overlay(shape.stroke(.white.opacity(0.16), lineWidth: 0.5))
        }
    }
}
