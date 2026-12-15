import SwiftUI

struct LiveCaptureView: View {
    @ObservedObject var capture: CaptureCoordinator
    @ObservedObject private var engine: CaptureEngine
    @State private var confirmClose = false
    @State private var expandedMap = false
    @State private var showCoverage = true
    @State private var hasUltra = false

    init(capture: CaptureCoordinator) {
        self.capture = capture
        self.engine = capture.engine
    }

    private var active: Bool {
        !capture.paused && !capture.finishing && !engine.switching && capture.status.error == nil
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            preview
            LinearGradient(stops: [
                .init(color: .black.opacity(0.28), location: 0),
                .init(color: .clear, location: 0.28),
                .init(color: .clear, location: 0.65),
                .init(color: .black.opacity(0.52), location: 1)
            ], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            if capture.paused || capture.status.error != nil || engine.switching {
                Color.black.opacity(0.46).ignoresSafeArea()
            }
            GeometryReader { geometry in
                let compact = geometry.size.height < 650
                VStack(spacing: compact ? 6 : 10) {
                    header
                    if let error = capture.status.error {
                        unavailable(error)
                    } else {
                        if active { mapAndKey(compact: compact, width: geometry.size.width) }
                        Spacer(minLength: 0)
                        if active && expandedMap && engine.supplemental {
                            supplementalNotice
                        }
                        if let message {
                            Text(message)
                                .font(.footnote.weight(.semibold))
                                .multilineTextAlignment(.center)
                                .padding(.vertical, 7).padding(.horizontal, 14)
                                .background(.black.opacity(0.72), in: Capsule())
                                .accessibilityIdentifier("capture.notice")
                        }
                        lenses
                        controls(compact: compact)
                    }
                }
                .padding(.horizontal, geometry.size.width < 360 ? 10 : 16)
                .padding(.vertical, compact ? 5 : 8)
            }
            .disabled(capture.finishing)

            if capture.finishing {
                Color.black.opacity(0.54).ignoresSafeArea()
                ProgressView(L10n.text("촬영 자료를 정리하고 있어요"))
                    .tint(.white)
                    .padding(24)
                    .captureSurface(RoundedRectangle(cornerRadius: 24))
            }
        }
        .foregroundStyle(.white)
        .tint(.white)
        .buttonStyle(.plain)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        .alert(L10n.text("촬영을 마칠까요?"), isPresented: $confirmClose) {
            Button(L10n.text("계속 촬영"), role: .cancel) {}
            Button(L10n.text("저장 후 검토")) { capture.finish() }
        } message: {
            Text(L10n.text("지금까지 저장한 사진을 검토할 수 있어요."))
        }
        .onChange(of: active) { _, value in
            if !value { expandedMap = false }
        }
        .task {
            capture.start()
            hasUltra = engine.hasUltra
        }
    }

    private var preview: some View {
        ZStack {
            #if DEBUG && targetEnvironment(simulator)
            if engine.previewing {
                TestRoomScene().scaleEffect(engine.zoom == .ultra ? 0.78 : engine.zoom.crop)
            } else { LivePreview(engine: engine) }
            #else
            LivePreview(engine: engine)
            #endif
            if active && !engine.supplemental && showCoverage {
                CoverageOverlay(coverage: engine.coverage)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button { confirmClose = true } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .captureSurface(Circle(), interactive: true)
            }
            .accessibilityLabel(L10n.text("촬영 종료"))
            Spacer(minLength: 0)
            VStack(spacing: 2) {
                HStack(spacing: 5) {
                    Image(systemName: "viewfinder")
                    Text(capture.status.inferredRoom.map { $0 + L10n.text(" 추정") } ?? L10n.text("공간 인식 중"))
                        .accessibilityIdentifier("capture.room")
                }
                .font(.subheadline.bold())
                HStack(spacing: 5) {
                    Text(time(capture.elapsed)).monospacedDigit()
                        .foregroundStyle(capture.minutes > 0 && capture.elapsed >= capture.minutes * 60 ? .orange : .white)
                    Text("·")
                    Text(engine.supplemental ? L10n.text("초광각") : (capture.status.depthActive ? "LiDAR" : L10n.text("사진")))
                }
                .font(.caption2.weight(.medium))
            }
            .lineLimit(1).minimumScaleFactor(0.72)
            .padding(.horizontal, 16).frame(minHeight: 44)
            .captureSurface(Capsule())
            Spacer(minLength: 0)
            Button { capture.automatic.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: capture.automatic ? "sparkles" : "hand.tap")
                    Text(capture.automatic ? L10n.text("자동") : L10n.text("수동"))
                }
                .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 12).frame(minHeight: 44)
                .captureSurface(Capsule(), interactive: true, prominent: capture.automatic)
            }
            .disabled(capture.status.error != nil)
            .accessibilityLabel(L10n.text("자동 촬영"))
            .accessibilityValue(capture.automatic ? L10n.text("켬") : L10n.text("끔"))
            .accessibilityIdentifier("capture.auto")
        }
        .captureGlassGroup()
    }

    private func mapAndKey(compact: Bool, width: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 6) {
            if capture.plan != nil || !engine.supplemental {
                CaptureMiniMap(capture: capture, lines: engine.coverage.mapLines, compact: compact || width < 360,
                               supplemental: engine.supplemental, expanded: $expandedMap)
            }
            Spacer(minLength: 0)
            if !expandedMap {
                if engine.supplemental {
                    supplementalNotice
                } else {
                    SurfaceKey(visible: $showCoverage)
                }
            }
        }
        .onChange(of: engine.supplemental) { _, _ in expandedMap = false }
    }

    private var supplementalNotice: some View {
        Label(L10n.text("위치 기록 안 됨"), systemImage: "location.slash")
            .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 11).padding(.vertical, 8)
            .captureSurface(Capsule())
            .accessibilityIdentifier("capture.supplemental")
    }

    private var message: String? {
        if capture.paused { return L10n.text("일시정지") }
        if engine.switching { return L10n.text("렌즈 전환 중") }
        if let message = capture.message { return message }
        if capture.important { return L10n.text("다음 수동 사진에 별표 표시") }
        if !capture.status.guidance.isEmpty { return capture.status.guidance }
        return nil
    }

    private var lenses: some View {
        HStack(spacing: 3) {
            ForEach(CaptureZoom.allCases, id: \.self) { lens in
                let current = engine.zoom == lens
                let enabled = lens != .ultra || hasUltra
                Button { engine.select(lens) } label: {
                    Text(lens.label)
                        .font(.system(size: current ? 15 : 14, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(current ? Color(red: 1, green: 0.84, blue: 0.24) : .white)
                        .frame(width: 44, height: 44)
                        .background(current ? .black.opacity(0.56) : .clear, in: Circle())
                        .contentShape(Circle())
                }
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.32)
                .accessibilityLabel(lens.label + (enabled ? "" : L10n.text(" 미지원")))
                .accessibilityAddTraits(current ? .isSelected : [])
                .accessibilityIdentifier("capture.zoom." + lens.label)
            }
        }
        .padding(3)
        .captureSurface(Capsule())
        .disabled(!active)
    }

    private func controls(compact: Bool) -> some View {
        HStack(spacing: 0) {
            Button(action: capture.togglePause) {
                Image(systemName: capture.paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 46, height: 46)
                    .background(.white.opacity(0.16), in: Circle())
            }
            .disabled(!capture.ready && !capture.paused)
            .accessibilityLabel(capture.paused ? L10n.text("촬영 재개") : L10n.text("일시정지"))
            .accessibilityIdentifier("capture.pause")
            Spacer(minLength: 0)
            VStack(spacing: 2) {
                Image(systemName: "photo.stack")
                Text(L10n.text("{0}장", capture.count)).font(.caption2.bold()).monospacedDigit()
            }
            .lineLimit(1).minimumScaleFactor(0.65)
            .frame(width: 44)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(L10n.text("저장한 사진 {0}장", capture.count))
            Spacer(minLength: 0)
            Button(action: capture.shutter) {
                Circle().fill(.white)
                    .padding(6)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 3))
                    .frame(width: compact ? 60 : 72, height: compact ? 60 : 72)
                    .overlay {
                        if capture.important {
                            Image(systemName: "star.fill").font(.title2).foregroundStyle(.orange)
                        }
                    }
                    .contentShape(Circle())
            }
            .opacity(active && capture.ready ? 1 : 0.35)
            .disabled(!active || !capture.ready)
            .accessibilityLabel(capture.important ? L10n.text("중요 가구 촬영") : L10n.text("수동 촬영"))
            Spacer(minLength: 0)
            Button { capture.important.toggle() } label: {
                Image(systemName: capture.important ? "star.fill" : "star")
                    .font(.title3.weight(.medium)).foregroundStyle(capture.important ? .yellow : .white)
                    .frame(width: 44, height: 44).contentShape(Circle())
            }
            .accessibilityLabel(L10n.text("중요 가구"))
            .accessibilityValue(capture.important ? L10n.text("선택됨") : L10n.text("선택 안 됨"))
            .accessibilityHint(L10n.text("다음 수동 사진을 중요한 가구로 표시합니다"))
            Spacer(minLength: 0)
            Button(action: capture.finish) {
                Image(systemName: "checkmark")
                    .font(.system(size: 21, weight: .bold))
                    .frame(width: 46, height: 46)
                    .background(Color.captureBlue, in: Circle())
            }
            .accessibilityLabel(L10n.text("저장 후 검토"))
            .accessibilityIdentifier("capture.done")
        }
        .padding(.vertical, compact ? 8 : 10)
        .padding(.horizontal, compact ? 12 : 18)
        .frame(maxWidth: 410)
        .captureSurface(Capsule())
    }

    private func unavailable(_ detail: String) -> some View {
        ScrollView {
                VStack(spacing: 16) {
                    Image(systemName: "camera.fill").font(.largeTitle)
                    Text(L10n.text("촬영을 계속할 수 없어요")).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.87))
                    Button(action: capture.finish) {
                        Text(capture.count == 0 ? L10n.text("돌아가기") : L10n.text("저장한 사진 검토"))
                            .font(.headline).padding(.horizontal, 24).frame(minHeight: 48)
                            .captureSurface(Capsule(), interactive: true, prominent: true)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding(24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center)
    }

    private func time(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
