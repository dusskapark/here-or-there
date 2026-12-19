import SwiftUI
import AVFoundation

/// A coordinate segment lasts for exactly one continuous AR session.
/// A queued write must finish before the next snapshot or the final RoomPlan commit.
private actor CaptureWriter {
    private var project: Project
    private let store: CaptureStore
    let segment = UUID()
    init(_ project: Project, store: CaptureStore) {
        self.project = project
        self.store = store
    }

    func append(_ frame: SensorFrame, room: String, important: Bool) throws {
        var next = project
        next.resolveNearbyShots(in: segment, name: room, at: frame.timestamp, pose: frame.transform)
        try store.append(frame, room: room, segment: segment, important: important, to: &next)
        project = next
    }

    func resolve(name: String, at time: TimeInterval, pose: [Float]) throws {
        var next = project
        guard next.resolveNearbyShots(in: segment, name: name, at: time, pose: pose) else { return }
        try store.save(next)
        project = next
    }

    func complete(roomPlan: Data?) -> (Project, String?) {
        do {
            if let roomPlan { try store.addRoomPlan(roomPlan, segment: segment, to: &project) }
            return (project, nil)
        } catch { return (project, error.localizedDescription) }
    }
}

/// The reference drawing has no AR-world registration. Never plot a live pose on it.
struct CapturePlan {
    let file: URL?
    let mirrored: Bool
    let rotation: Int
    let hasReferencePlan: Bool

    init?(_ project: Project, store: CaptureStore) {
        guard project.hasReferencePlan || project.blueprint != nil else { return nil }
        file = project.blueprint.map { store.url($0, in: project) }
        mirrored = project.mirrored
        rotation = project.rotation
        hasReferencePlan = project.hasReferencePlan
    }
}

@MainActor
final class CaptureCoordinator: ObservableObject, Identifiable {
    let id = UUID()
    let engine = CaptureEngine()
    let rooms: [String]
    let minutes: Int
    let plan: CapturePlan?
    let useDepth: Bool
    @Published var automatic: Bool { didSet { engine.automatic = automatic } }
    @Published var important = false
    @Published private(set) var paused = false
    @Published private(set) var ready = false
    @Published private(set) var finishing = false
    @Published private(set) var elapsed = 0
    @Published private(set) var count = 0
    @Published private(set) var status = SensorStatus()
    @Published private(set) var path: [CGPoint] = []
    @Published private(set) var message: String?

    private var pendingImportant = false
    private let writer: CaptureWriter
    private var captureActivity: CaptureActivity?
    private var writes: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var notice: Task<Void, Never>?
    private var started = false
    private var lastError: String?
    private var hadDepth = false
    private var done: (Project, String?) -> Void

    init(project: Project, store: CaptureStore, useDepth: Bool, automatic: Bool,
         done: @escaping (Project, String?) -> Void) {
        self.writer = CaptureWriter(project, store: store)
        self.captureActivity = store.captureActivity(for: project.id)
        self.rooms = project.rooms
        self.plan = CapturePlan(project, store: store)
        self.minutes = project.minutes
        self.useDepth = useDepth
        self.automatic = automatic
        self.done = done
    }

    func start() {
        guard !started else { return }
        started = true
        UIApplication.shared.isIdleTimerDisabled = true
        engine.automatic = automatic
        engine.onStatus = { [weak self] state in self?.receive(state) }
        engine.onFrame = { [weak self] frame in self?.save(frame) }
        engine.start(useDepth: useDepth, rooms: rooms)
        UsageAnalytics.track(.captureStarted)
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self else { return }
                if !paused && status.error == nil && status.tracking != "interrupted" {
                    elapsed += 1
                    if minutes > 0 && elapsed == minutes * 60 - 60 { show(L10n.text("1분 남았어요. 빠진 곳을 확인해 주세요")) }
                    if minutes > 0 && elapsed == minutes * 60 { show(L10n.text("목표 시간에 도달했어요. 계속 찍을 수 있어요")) }
                }
            }
        }
    }

    private func receive(_ state: SensorStatus) {
        if state.tracking == "interrupted" && state.tracking != status.tracking {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
        if let label = state.inferredRoom, status.inferredRoom != label, let pose = state.transform,
           let time = state.frameTime, state.tracking == "normal" {
            writes = Task { [previous = writes] in
                await previous?.value
                do { try await writer.resolve(name: label, at: time, pose: pose) }
                catch { recordError(error) }
            }
        }
        status = state
        hadDepth = hadDepth || state.depthActive
        if let error = state.error { lastError = error }
        ready = state.error == nil && ["normal", "limited", "supplemental"].contains(state.tracking)
        if let t = state.transform, t.count == 16, state.tracking == "normal" {
            let p = CGPoint(x: Double(t[12]), y: Double(t[14]))
            if let q = path.last, hypot(q.x-p.x, q.y-p.y) < 0.08 { return }
            path.append(p)
            if path.count > 1200 { path = path.enumerated().compactMap { $0.offset.isMultiple(of: 2) ? $0.element : nil } }
        }
    }

    func togglePause() {
        guard !finishing else { return }
        paused.toggle()
        UIApplication.shared.isIdleTimerDisabled = !paused
        if paused { engine.pause() } else { engine.resume() }
    }

    func shutter() {
        if engine.shutter() {
            pendingImportant = important
            important = false
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private func save(_ frame: SensorFrame) {
        let starred = frame.manual && pendingImportant
        if frame.manual { pendingImportant = false }
        let location = frame.inferredRoom ?? Project.unclassified
        writes = Task { [previous = writes] in
            await previous?.value
            do {
                try await writer.append(frame, room: location, important: starred)
                engine.coverage.commit(frame)
                count += 1
                if frame.manual || count == 1 {
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                    if let warning = frame.quality { show(L10n.text("저장됨 · ") + warning) }
                    else if starred { show(L10n.text("중요 가구로 저장했어요")) }
                }
            } catch { recordError(error) }
        }
    }

    private func recordError(_ error: Error) {
        lastError = L10n.text("저장 실패 · ") + error.localizedDescription
        if !paused && !finishing { togglePause() }
        show(lastError!)
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    private func show(_ text: String) {
        notice?.cancel()
        message = text
        notice = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.message = nil
        }
    }

    func finish() {
        guard !finishing else { return }
        finishing = true
        timer?.cancel()
        UIApplication.shared.isIdleTimerDisabled = false
        Task {
            let plan = await engine.finish()
            await writes?.value
            let (project, writeError) = await writer.complete(roomPlan: plan)
            captureActivity = nil
            let warning = useDepth && plan == nil && count > 0
                ? (hadDepth ? L10n.text("방 구조를 완성하지 못했습니다. 저장한 사진과 깊이 정보를 검토하세요.") : L10n.text("깊이 정보가 없어 사진 위주로 기록했습니다.")) : nil
            if writeError == nil && (count > 0 || plan != nil) { UsageAnalytics.track(.captureCompleted) }
            done(project, writeError ?? lastError ?? warning)
        }
    }
}
