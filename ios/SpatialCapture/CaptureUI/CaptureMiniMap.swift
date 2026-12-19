import SwiftUI

/// A live floor sketch and a reference drawing use different coordinate spaces.
/// The position arrow is only ever drawn on the live sketch.
struct CaptureMiniMap: View {
    @ObservedObject var capture: CaptureCoordinator
    let lines: [ScanMapLine]
    let compact: Bool
    let supplemental: Bool
    @Binding var expanded: Bool
    @State private var usePlan = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var reference: Bool {
        capture.plan != nil && (usePlan || supplemental)
    }

    var body: some View {
        let width: CGFloat = expanded ? (compact ? 208 : 248) : (compact ? 96 : 106)
        let height: CGFloat = expanded ? (compact ? 136 : 181) : (compact ? 68 : 78)
        VStack(spacing: 6) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                VStack(spacing: 2) {
                    Group {
                        if reference, let plan = capture.plan {
                            BlueprintView(file: plan.file, mirrored: plan.mirrored,
                                          rotation: plan.rotation, hasReferencePlan: plan.hasReferencePlan)
                                .padding(4)
                                .background(.white, in: RoundedRectangle(cornerRadius: 11))
                                .environment(\.colorScheme, .light)
                        } else {
                            CaptureRoute(points: capture.path, transform: capture.status.transform,
                                         tracking: capture.status.tracking == "normal", lines: lines)
                        }
                    }
                    .frame(width: width, height: height)
                    HStack {
                        Text(reference ? L10n.text("참고 도면") : (lines.isEmpty ? L10n.text("이동 경로") : L10n.text("실시간 지도")))
                        Spacer()
                        Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }
                    .font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    .padding(.horizontal, 4).frame(width: width)
                }
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("capture.map")
            .accessibilityLabel(reference ? L10n.text("참고 평면도") : L10n.text("실시간 미니맵"))
            .accessibilityValue(expanded ? L10n.text("확대") : L10n.text("축소"))
            .accessibilityHint(expanded ? L10n.text("탭하여 작게 보기") : L10n.text("탭하여 크게 보기"))
            if expanded, capture.plan != nil, !supplemental {
                Picker(L10n.text("지도 종류"), selection: $usePlan) {
                    Text(L10n.text("실시간")).tag(false)
                    Text(L10n.text("평면도")).tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: width)
                .accessibilityIdentifier("capture.map.mode")
            }
        }
        .padding(7)
        .captureSurface(RoundedRectangle(cornerRadius: 19))
    }
}
