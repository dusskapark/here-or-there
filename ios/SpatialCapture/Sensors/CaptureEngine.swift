import ARKit
import AVFoundation
import RealityKit
import RoomPlan
import SwiftUI

struct CameraPreview: UIViewRepresentable {
    let engine: CaptureEngine

    func makeUIView(context: Context) -> UIView {
        guard CaptureEngine.supportsCamera else { return UIView() }
        return engine.view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

@MainActor
final class CaptureEngine: NSObject, ObservableObject, ARSessionDelegate {
    static var supportsCamera: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        ARWorldTrackingConfiguration.isSupported
        #endif
    }

    static var supportsDepth: Bool {
        supportsCamera && ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
    }

    var automatic = true { didSet { ultra.automatic = automatic } }
    let coverage = ScanCoverage()
    let ultra = UltraWideCamera()
    @Published private(set) var zoom = CaptureZoom.wide
    @Published private(set) var switching = false
    @Published private(set) var supplemental = false
    private var detector: RoomDetector?
    private var mainFormat: ARConfiguration.VideoFormat?
    private var transition: Task<Void, Never>?
    private var awaitingLens: AVCaptureDevice.DeviceType?
    private var manualRoom: String?
    private var manualWide = false

    var hasUltra: Bool {
        if previewing { return true }
        return Self.supportsCamera && (ARWorldTrackingConfiguration.rearUltraFormat != nil || UltraWideCamera.isSupported)
    }

    #if DEBUG && targetEnvironment(simulator)
    var previewing = ProcessInfo.processInfo.arguments.contains("-CapturePreview")
    #else
    let previewing = false
    #endif
    var onFrame: ((SensorFrame) -> Void)?
    var onStatus: ((SensorStatus) -> Void)?

    fileprivate lazy var view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
    private var session: ARSession { view.session }
    private let encoder = FrameEncoder()
    private var tracker: RoomTracker?
    private var setup: ARWorldTrackingConfiguration?
    private var lastPose: CameraPose?
    private var guidanceFilter = CaptureGuidanceFilter()
    private var savedPose: CameraPose?
    private var polling: Task<Void, Never>?
    private var pending: Set<UUID> = []
    private var pendingManual: UUID?
    private var pendingStill: (id: UUID, tap: ARFrame)?
    private var lastTick = ContinuousClock.now
    private var feedback: (message: String, until: ContinuousClock.Instant)?
    private var stage = Stage.idle
    private enum Stage { case idle, running, paused, interrupted, failed, finishing, ended }

    func start(useDepth: Bool, rooms: [String]) {
        guard stage == .idle else { return }
        #if DEBUG && targetEnvironment(simulator)
        if previewing {
            stage = .running
            updatePreview()
            for x: Float in [0, 0.35] {
                if let sample = TestRoomScene.frame(at: x) { onFrame?(sample) }
            }
            return
        }
        #endif
        guard Self.supportsCamera else { fail(L10n.text("이 기기에서는 AR 카메라를 사용할 수 없어요.")); return }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            fail(L10n.text("설정에서 카메라 접근을 허용해 주세요."))
            return
        }
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        if let format = ARWorldTrackingConfiguration.recommendedVideoFormatForHighResolutionFrameCapturing {
            config.videoFormat = format
        }
        if useDepth && Self.supportsDepth { config.frameSemantics.insert(.sceneDepth) }
        detector = RoomDetector(rooms: rooms)
        mainFormat = config.videoFormat
        setup = config
        bindUltra()
        session.delegate = self
        stage = .running
        session.run(config)
        if config.frameSemantics.contains(.sceneDepth) && RoomCaptureSession.isSupported {
            let tracker = RoomTracker(session: session)
            self.tracker = tracker
            tracker.onUnexpectedEnd = { [weak self] in
                guard let self, self.stage == .running, !self.supplemental, !self.switching, let setup = self.setup else { return }
                self.session.run(setup)
                self.notice(L10n.text("구조 측정 중단 · 사진 촬영은 계속됩니다"))
            }
            tracker.run()
        }
        beginPolling()
    }

    private func bindUltra() {
        ultra.automatic = automatic
        ultra.onSample = { [weak self] image, timestamp in
            guard let self, self.stage == .running, self.supplemental, !self.switching else { return }
            self.detector?.observeSupplemental(image, timestamp: timestamp)
            self.publishUltra()
        }
        ultra.onFrame = { [weak self] photo in
            guard let self, self.stage != .ended else { return }
            var frame = photo
            frame.zoom = CaptureZoom.ultra.rawValue
            frame.inferredRoom = frame.manual ? self.manualRoom : self.detector?.name
            if frame.manual { self.manualWide = false }
            self.onFrame?(frame)
        }
        ultra.onError = { [weak self] message in
            guard let self, self.stage == .running, self.supplemental else { return }
            self.manualWide = false
            self.notice(message)
            self.select(.wide)
        }
    }

    private func publishUltra() {
        onStatus?(SensorStatus(guidance: "", tracking: "supplemental", inferredRoom: detector?.name))
    }

    func select(_ lens: CaptureZoom) {
        guard stage == .running, !switching, zoom != lens, pendingManual == nil, !manualWide else { return }
        #if DEBUG && targetEnvironment(simulator)
        if previewing { zoom = lens; updatePreview(); return }
        #endif
        guard let setup, let mainFormat else { return }
        let format = lens == .ultra ? ARWorldTrackingConfiguration.rearUltraFormat : mainFormat
        let needsAV = format == nil
        guard !needsAV || UltraWideCamera.isSupported else { return }
        let changesCamera = supplemental || zoom == .ultra || lens == .ultra
        savedPose = nil
        coverage.hide()
        if !changesCamera {
            zoom = lens
            return
        }
        switching = true
        polling?.cancel()
        detector?.switchLens()
        lastPose = nil
        onStatus?(SensorStatus(guidance: L10n.text("렌즈 전환 중"), tracking: "switching"))
        if needsAV { session.pause() }
        transition = Task { [weak self] in
            guard let self else { return }
            defer { self.switching = false }
            if self.supplemental { await self.ultra.stop() }
            self.supplemental = false
            guard self.stage == .running else { self.zoom = .wide; return }
            if needsAV {
                let ok = await self.ultra.start()
                guard self.stage == .running else {
                    await self.ultra.stop()
                    self.zoom = .wide
                    return
                }
                if ok {
                    self.zoom = .ultra
                    self.supplemental = true
                    self.publishUltra()
                    return
                }
                await self.ultra.stop()
                guard self.stage == .running else { return }
                self.notice(L10n.text("초광각을 열 수 없어 1×로 돌아왔어요"))
            }
            self.zoom = format == nil ? .wide : lens
            let target = format ?? mainFormat
            setup.videoFormat = target
            self.awaitingLens = target.captureDeviceType
            self.session.run(setup)
            self.beginPolling()
        }
    }

    func pause() {
        guard stage == .running || stage == .interrupted else { return }
        stage = .paused
        polling?.cancel()
        coverage.hide()
        detector?.switchLens()
        if setup != nil { session.pause() }
        if supplemental || switching {
            // Always return to the tracked lens after backgrounding.
            transition = Task { [weak self, previous = transition] in
                await previous?.value
                guard let self else { return }
                await self.ultra.stop()
                self.manualWide = false
                self.supplemental = false
                self.zoom = .wide
                if let mainFormat = self.mainFormat { self.setup?.videoFormat = mainFormat }
            }
        }
        onStatus?(SensorStatus(guidance: L10n.text("일시정지"), tracking: "paused"))
    }

    func resume() {
        guard stage == .paused else { return }
        stage = .running
        #if DEBUG && targetEnvironment(simulator)
        if previewing { updatePreview(); return }
        #endif
        guard let setup else { return }
        lastPose = nil
        transition = Task { [weak self, previous = transition] in
            await previous?.value
            guard let self, self.stage == .running else { return }
            self.session.run(setup)
            self.beginPolling()
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    private func updatePreview() {
        supplemental = zoom == .ultra
        if supplemental { coverage.hide() } else { coverage.preview(zoom: zoom.crop) }
        onStatus?(SensorStatus(guidance: "", tracking: supplemental ? "supplemental" : "normal",
                               transform: supplemental ? nil : matrix_identity_float4x4.packedColumns,
                               depthActive: !supplemental, inferredRoom: L10n.text("거실")))
    }
    #endif

    /// Manual capture preserves the exact tap frame as a fallback. At most one high-resolution
    /// request and one other encoding may be outstanding, so ARKit never backs up a frame queue.
    @discardableResult
    func shutter() -> Bool {
        guard stage == .running, !switching, !previewing, pendingManual == nil, !manualWide else { return false }
        manualRoom = detector?.name
        if supplemental {
            manualWide = ultra.shutter()
            return manualWide
        }
        guard let tapFrame = session.currentFrame, lastPose != nil, lastTick.duration(to: .now) < .seconds(1) else {
            notice(L10n.text("카메라가 준비되면 다시 눌러주세요"))
            return false
        }
        let id = UUID()
        pendingManual = id
        pending.insert(id)
        guard ProcessInfo.processInfo.thermalState != .serious, setup?.videoFormat.isRecommendedForHighResolutionFrameCapturing == true else {
            encode(tapFrame, id: id, manual: true)
            return true
        }
        pendingStill = (id, tapFrame)
        session.captureHighResolutionFrame { [weak self] frame, _ in
            Task { @MainActor in self?.completeStill(id, frame: frame) }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            self?.completeStill(id, frame: nil)
        }
        return true
    }

    private func completeStill(_ id: UUID, frame: ARFrame?) {
        guard let still = pendingStill, still.id == id else { return }
        pendingStill = nil
        // A delayed exposure may no longer be aimed at the object selected by the user.
        let timely = frame.flatMap { abs($0.timestamp - still.tap.timestamp) < 0.45 ? $0 : nil }
        encode(timely ?? still.tap, id: id, manual: true)
    }

    func finish() async -> Data? {
        guard stage != .finishing, stage != .ended else { return nil }
        stage = .finishing
        polling?.cancel()
        coverage.hide()
        await transition?.value
        if supplemental { await ultra.stop() }
        tracker?.stop()
        if setup != nil {
            session.pause()
            session.delegate = nil
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while (!pending.isEmpty || tracker?.finalized == false) && ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { break }
        }
        if !pending.isEmpty {
            onStatus?(SensorStatus(guidance: L10n.text("사진 저장 지연"), tracking: "paused",
                                    error: L10n.text("마지막 사진이 저장되지 않았을 수 있어요. 검토 화면에서 확인하세요.")))
        }
        pendingStill = nil
        pendingManual = nil
        pending.removeAll()
        stage = .ended
        return tracker?.json()
    }

    private func beginPolling() {
        polling?.cancel()
        lastTick = .now
        // Ignore the paused session's last frame until a fresh camera frame arrives.
        let baseline = session.currentFrame?.timestamp ?? 0
        guidanceFilter = CaptureGuidanceFilter()
        // Reproject only the existing contours between heavier sensing passes.
        // Never hold an ARFrame across an await, including while paused.
        polling = Task { [weak self] in
            var nextAnalysis = ContinuousClock.now
            while !Task.isCancelled && self != nil {
                if ContinuousClock.now >= nextAnalysis {
                    nextAnalysis = ContinuousClock.now.advanced(by: .milliseconds(125))
                    self?.sample(after: baseline)
                } else {
                    self?.followCamera()
                }
                let delay = (self?.coverage.surfaces.isEmpty != false || ProcessInfo.processInfo.thermalState == .serious) ? 125 : 32
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            }
        }
    }

    private func followCamera() {
        guard stage == .running, !switching, !supplemental, !coverage.surfaces.isEmpty,
              let frame = session.currentFrame else { return }
        coverage.reproject(frame: frame, viewport: view.bounds.size, zoom: zoom.crop)
    }

    private func sample(after baseline: TimeInterval) {
        guard stage == .running, !switching, !supplemental else { return }
        let thermal = ProcessInfo.processInfo.thermalState
        if thermal == .critical {
            fail(L10n.text("기기 온도가 너무 높습니다. 식힌 후 촬영을 이어가세요."))
            return
        }
        guard let frame = session.currentFrame, frame.timestamp > (lastPose?.timestamp ?? baseline) else {
            if lastTick.duration(to: .now) > .seconds(10) { fail(L10n.text("카메라 응답이 없습니다. 촬영을 다시 시작해 주세요.")) }
            return
        }
        if let awaitingLens {
            guard session.configuration?.videoFormat.captureDeviceType == awaitingLens else {
                if lastTick.duration(to: .now) > .seconds(3) {
                    self.awaitingLens = nil
                    if zoom == .ultra { select(.wide) }
                    else { fail(L10n.text("기본 카메라를 다시 열 수 없어요.")) }
                }
                return
            }
            self.awaitingLens = nil
        }
        lastTick = .now
        let pose = CameraPose(frame)
        let fast = pose.movingQuickly(since: lastPose)
        lastPose = pose
        let depth = frame.sceneDepth != nil && setup?.frameSemantics.contains(.sceneDepth) == true
        let room = tracker?.snapshot
        let tracking = frame.camera.trackingState
        detector?.observe(frame: frame, room: room)
        coverage.observe(frame: frame, viewport: view.bounds.size, zoom: zoom.crop, room: room)
        let issue = tracking.suggestion ?? (fast && automatic ? L10n.text("움직임이 빨라 자동 저장 대기 중") : nil)
            ?? FrameAssessment.sample(frame.capturedImage, zoom: zoom.crop)?.warning
        let warm = thermal == .serious
        var guidance = guidanceFilter.display(issue, at: frame.timestamp)
        if warm { guidance = L10n.text("발열로 촬영 빈도를 낮췄어요") }
        if let feedback, feedback.until > .now { guidance = feedback.message }
        onStatus?(SensorStatus(guidance: guidance,
                               tracking: tracking.label,
                               transform: tracking.label == "normal" ? pose.transform.packedColumns : nil,
                               walls: room?.walls.count ?? 0,
                               openings: (room?.doors.count ?? 0) + (room?.windows.count ?? 0) + (room?.openings.count ?? 0),
                               depthActive: depth, inferredRoom: detector?.name, frameTime: frame.timestamp))
        guard stage == .running, automatic, pending.isEmpty, issue == nil,
              pose.shouldSave(after: savedPose, depth: depth, warm: warm, zoom: zoom.crop) else { return }
        let id = UUID()
        pending.insert(id)
        encode(frame, id: id, manual: false)
    }

    private func encode(_ frame: ARFrame, id: UUID, manual: Bool) {
        let includeDepth = setup?.frameSemantics.contains(.sceneDepth) == true
        let pose = CameraPose(frame)
        let received = Date()
        let lens = zoom
        let label = manual ? manualRoom : detector?.name
        coverage.prepare(frame, zoom: lens.crop, room: tracker?.snapshot)
        Task { [weak self, encoder] in
            let result = await encoder.encode(frame, received: received, manual: manual, includeDepth: includeDepth, zoom: lens.crop)
            guard let self, self.pending.remove(id) != nil else { return }
            if self.pendingManual == id { self.pendingManual = nil }
            guard var result else {
                self.notice(L10n.text("사진 처리에 실패했어요. 다시 촬영해 주세요."))
                return
            }
            result.zoom = lens.rawValue
            result.inferredRoom = label
            if self.zoom == lens, result.tracking == "normal", result.quality == nil,
               pose.timestamp > (self.savedPose?.timestamp ?? 0) {
                self.savedPose = pose
            }
            self.onFrame?(result)
        }
    }

    private func notice(_ message: String) {
        feedback = (message, .now + .seconds(3))
    }

    private func fail(_ message: String) {
        stage = .failed
        coverage.hide()
        polling?.cancel()
        if setup != nil { session.pause() }
        onStatus?(SensorStatus(guidance: message, tracking: "unavailable", error: message))
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self, !self.supplemental, !self.switching, self.stage == .running || self.stage == .interrupted else { return }
            self.fail(L10n.text("공간 추적 중단 · ") + error.localizedDescription)
        }
    }

    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        Task { @MainActor [weak self] in
            guard let self, self.stage == .running, !self.supplemental, !self.switching else { return }
            self.coverage.hide()
            self.stage = .interrupted
            self.onStatus?(SensorStatus(guidance: L10n.text("카메라 사용이 잠시 중단됐어요"), tracking: "interrupted"))
        }
    }

    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        Task { @MainActor [weak self] in
            guard let self, self.stage == .interrupted else { return }
            self.stage = .running
            self.lastPose = nil
            self.beginPolling()
        }
    }

    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }
}

private extension ARCamera.TrackingState {
    var suggestion: String? {
        switch self {
        case .normal: return nil
        case .limited(.excessiveMotion): return L10n.text("움직임이 빨라 위치 추적 대기 중")
        case .limited(.relocalizing): return L10n.text("이전 위치와 연결 중")
        case .limited(.insufficientFeatures): return L10n.text("특징점 부족 · 위치 추적 대기 중")
        case .limited(.initializing): return L10n.text("공간 인식 중")
        default: return L10n.text("카메라 위치를 확인하고 있어요")
        }
    }
}
