import AVFoundation
import CoreImage
import simd

/// Physical rear ultrawide fallback for devices that don't expose the lens to ARKit.
/// The caller pauses the AR session first and waits for stop() before resuming it.
@MainActor
final class UltraWideCamera {
    static var isSupported: Bool {
        AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) != nil
    }

    var session: AVCaptureSession { stream.session }
    var onFrame: ((SensorFrame) -> Void)?
    var onSample: ((CVPixelBuffer, TimeInterval) -> Void)?
    var onError: ((String) -> Void)?
    var automatic = true {
        didSet { stream.setAutomatic(automatic) }
    }

    private enum Phase { case idle, starting, running, stopping }
    private var phase = Phase.idle
    private var manualPending = false
    private var stopping: Task<Void, Never>?
    private lazy var stream = UltraWideStream { [weak self] event in
        guard let self else { return }
        switch event {
        case let .sample(buffer, timestamp):
            if phase == .running { onSample?(buffer, timestamp) }
        case let .frame(frame):
            if frame.manual { manualPending = false }
            onFrame?(frame)
        case let .error(message):
            manualPending = false
            if phase == .running { onError?(message) }
        }
    }

    func start() async -> Bool {
        if let stopping { await stopping.value }
        if phase == .running { return true }
        guard phase == .idle, Self.isSupported,
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return false }
        phase = .starting
        let started = await stream.start(automatic: automatic)
        guard phase == .starting else { return false }
        phase = started ? .running : .idle
        return started
    }

    func stop() async {
        if let stopping { await stopping.value; return }
        guard phase != .idle else { return }
        phase = .stopping
        let operation = Task {
            await stream.stop()
            manualPending = false
            phase = .idle
            stopping = nil
        }
        stopping = operation
        await operation.value
    }

    @discardableResult
    func shutter() -> Bool {
        guard phase == .running, !manualPending, stream.hasRecentFrame else { return false }
        manualPending = true
        stream.shutter()
        return true
    }
}

/// Sample a coarse luma grid. Subtracting the mean compensates for a uniform
/// exposure shift after turning toward a bright window.
struct UltraWideSignature {
    let luma: [Float]

    init(luma: [Float]) { self.luma = luma }

    init?(image: CVPixelBuffer) {
        guard CVPixelBufferGetPlaneCount(image) >= 1,
              CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let input = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return nil }
        let bytes = input.assumingMemoryBound(to: UInt8.self)
        let width = CVPixelBufferGetWidthOfPlane(image, 0)
        let height = CVPixelBufferGetHeightOfPlane(image, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        var grid = [Float]()
        for row in 0..<12 {
            for column in 0..<16 {
                var sum = 0
                for j in 0..<4 {
                    let y = (row * 8 + j * 2 + 1) * height / 96
                    for i in 0..<4 {
                        let x = (column * 8 + i * 2 + 1) * width / 128
                        sum += Int(bytes[y * stride + x])
                    }
                }
                grid.append(Float(sum) / 16)
            }
        }
        luma = grid
    }

    func changed(since previous: Self?) -> Bool {
        guard let previous, previous.luma.count == luma.count, !luma.isEmpty else { return true }
        let n = Float(luma.count)
        let shift = (luma.reduce(0, +) - previous.luma.reduce(0, +)) / n
        let difference = zip(luma, previous.luma).reduce(Float.zero) { $0 + abs($1.0 - $1.1 - shift) }
        return difference / n >= 12
    }
}

/// The session, delegate callbacks, shutter operations, and encoding all run on one serial queue.
/// AVCaptureVideoDataOutput drops late frames instead of retaining a backlog of large buffers.
private final class UltraWideStream: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Event: @unchecked Sendable {
        case sample(CVPixelBuffer, TimeInterval)
        case frame(SensorFrame)
        case error(String)
    }

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "SpatialCapture.UltraWide", qos: .userInitiated)
    private let deliver: @MainActor @Sendable (Event) -> Void
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var lastFrame: CMSampleBuffer?
    private var automatic = true
    private var active = false
    private var previous: UltraWideSignature?
    private var sampledAt = -Double.infinity
    private var savedAt = -Double.infinity
    private var checkedAt = -Double.infinity
    private var observers = [NSObjectProtocol]()
    private let freshness = NSLock()
    private var lastArrival: ContinuousClock.Instant?

    init(deliver: @escaping @MainActor @Sendable (Event) -> Void) {
        self.deliver = deliver
    }

    var hasRecentFrame: Bool {
        freshness.withLock {
            guard let lastArrival else { return false }
            return lastArrival.duration(to: .now) < .seconds(1)
        }
    }

    private func send(_ event: Event) {
        DispatchQueue.main.async { [deliver] in deliver(event) }
    }

    private func configure() -> Bool {
        guard let lens = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: lens) else { return false }
        let output = AVCaptureVideoDataOutput()
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { return false }
        session.addInput(input)
        if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        output.alwaysDiscardsLateVideoFrames = true
        output.automaticallyConfiguresOutputBufferDimensions = false
        output.deliversPreviewSizedOutputBuffers = false
        let formats = [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        guard let format = formats.first(where: { output.availableVideoPixelFormatTypes.contains($0) }),
              let connection = output.connection(with: .video) else { return false }
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
        if connection.isVideoRotationAngleSupported(0) { connection.videoRotationAngle = 0 }
        if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .off }
        if connection.isCameraIntrinsicMatrixDeliverySupported { connection.isCameraIntrinsicMatrixDeliveryEnabled = true }
        output.setSampleBufferDelegate(self, queue: queue)
        return true
    }

    func start(automatic: Bool) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                self.automatic = automatic
                if configure() {
                    for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
                        let observer = NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) {
                            [weak self] _ in
                            self?.queue.async { [weak self] in
                                guard let self, self.active else { return }
                                self.send(.error(L10n.text("초광각 카메라가 중단됐어요. 1×로 돌아가 다시 시도하세요.")))
                            }
                        }
                        observers.append(observer)
                    }
                    session.startRunning()
                    active = session.isRunning && !session.isInterrupted
                }
                if !active { tearDown() }
                continuation.resume(returning: active)
            }
        }
    }

    func stop() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                tearDown()
                // All preceding encodes post their callbacks on this same main queue.
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }

    private func tearDown() {
        active = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        for output in session.outputs {
            (output as? AVCaptureVideoDataOutput)?.setSampleBufferDelegate(nil, queue: nil)
            session.removeOutput(output)
        }
        session.inputs.forEach { session.removeInput($0) }
        session.commitConfiguration()
        lastFrame = nil
        freshness.withLock { lastArrival = nil }
        previous = nil
        sampledAt = -.infinity
        checkedAt = -.infinity
        savedAt = -.infinity
    }

    func setAutomatic(_ value: Bool) {
        queue.async { self.automatic = value }
    }

    func shutter() {
        queue.async { [self] in
            guard active, let lastFrame else { send(.error(L10n.text("초광각 화면을 다시 확인해 주세요."))); return }
            save(lastFrame, manual: true)
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard active, let image = sampleBuffer.imageBuffer else { return }
        let time = sampleBuffer.presentationTimeStamp.seconds
        guard time.isFinite else { return }
        lastFrame = sampleBuffer
        freshness.withLock { lastArrival = .now }
        if time - sampledAt >= 0.7 {
            sampledAt = time
            send(.sample(image, time))
        }
        guard automatic, time - checkedAt >= 0.2 else { return }
        checkedAt = time
        let heat = ProcessInfo.processInfo.thermalState
        guard heat != .critical, time - savedAt >= (heat == .serious ? 3 : 1.1),
              let quality = FrameAssessment.sample(image), quality.warning == nil,
              let signature = UltraWideSignature(image: image), signature.changed(since: previous) else { return }
        save(sampleBuffer, manual: false)
    }

    private func save(_ buffer: CMSampleBuffer, manual: Bool) {
        autoreleasepool {
            guard let image = buffer.imageBuffer,
                  let images = FrameEncoder.jpegs(CIImage(cvPixelBuffer: image), context: context) else {
                send(.error(L10n.text("초광각 사진을 저장하지 못했습니다. 한 번 더 촬영해 주세요.")))
                return
            }
            savedAt = buffer.presentationTimeStamp.seconds
            previous = UltraWideSignature(image: image)
            let frame = SensorFrame(
                jpeg: images.full, thumbnail: images.thumbnail, date: Date(),
                timestamp: savedAt, width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image),
                transform: nil, intrinsics: Self.intrinsics(buffer), tracking: "supplemental",
                quality: FrameAssessment.sample(image)?.warning,
                depth: nil, confidence: nil, depthWidth: nil, depthHeight: nil,
                orientation: Int(CGImagePropertyOrientation.right.rawValue), manual: manual
            )
            send(.frame(frame))
        }
    }

    private static func intrinsics(_ sample: CMSampleBuffer) -> [Float]? {
        guard let data = CMGetAttachment(sample, key: kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix,
                                         attachmentModeOut: nil) as? Data,
              data.count >= MemoryLayout<simd_float3x3>.size else { return nil }
        let k = data.withUnsafeBytes { $0.loadUnaligned(as: simd_float3x3.self) }
        let packed = [k.columns.0, k.columns.1, k.columns.2].flatMap { [$0.x, $0.y, $0.z] }
        return packed.allSatisfy(\.isFinite) ? packed : nil
    }
}
