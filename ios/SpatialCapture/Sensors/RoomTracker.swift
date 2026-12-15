import ARKit
import RoomPlan

/// RoomPlan refines the most recent live snapshot on stop. Retain that snapshot as a fallback
/// in case the scan is too short, too large, or the final reconstruction exceeds the wait budget.
@MainActor
final class RoomTracker: RoomCaptureSessionDelegate {
    private let roomSession: RoomCaptureSession
    private(set) var snapshot: CapturedRoom?
    private(set) var ended = false
    private(set) var finalized = false
    var onUnexpectedEnd: (() -> Void)?
    private var stopping = false

    init(session: ARSession) {
        roomSession = RoomCaptureSession(arSession: session)
        roomSession.delegate = self
    }

    func run() {
        var config = RoomCaptureSession.Configuration()
        config.isCoachingEnabled = false
        roomSession.run(configuration: config)
    }

    func stop() {
        guard !ended, !stopping else { return }
        stopping = true
        roomSession.stop(pauseARSession: true)
    }

    func json() -> Data? {
        guard let snapshot else { return nil }
        return try? JSONEncoder().encode(snapshot)
    }

    nonisolated func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        Task { @MainActor [weak self] in
            guard let self, !self.ended else { return }
            self.snapshot = room
        }
    }

    nonisolated func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData,
                                    error: Error?) {
        Task { @MainActor [weak self] in
            guard let self, !self.ended else { return }
            self.ended = true
            if !self.stopping { self.onUnexpectedEnd?() }
            defer { self.finalized = true }
            guard error == nil else { return }
            if let result = try? await RoomBuilder(options: []).capturedRoom(from: data) {
                self.snapshot = result
            }
        }
    }
}
