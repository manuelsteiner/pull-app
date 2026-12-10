#if os(iOS)
@preconcurrency import AVFoundation
import SwiftUI
import Vision

struct PullQRScanner: View {
    private enum Permission { case checking, allowed, denied }

    let scanned: (PullPairingRequest) -> Void
    let manual: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var permission = Permission.checking
    @State private var unavailable = false
    @State private var feedback: String?

    var body: some View {
        VStack(spacing: 18) {
            switch permission {
            case .checking:
                ProgressView("Checking camera access…")
            case .denied:
                Text("Camera access is off. You can enter the pairing code manually.")
            case .allowed:
                if unavailable {
                    Text("The camera is unavailable. You can enter the pairing code manually.")
                } else if scenePhase == .active {
                    QRPreview(detected: handleDetection, unavailable: { unavailable = true })
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .accessibilityHidden(true)
                    Text(feedback ?? "Keep the whole pairing QR code visible. If it’s blurry, move the phone back slightly.")
                        .accessibilityIdentifier("pairing-scan-feedback")
                }
            }
            Button("Enter code manually", action: manual)
                .pullGlassButton(fallback: .bordered)
                .controlSize(.large)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: 520, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        .background(Palette.background)
        .task {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: permission = .allowed
            case .notDetermined:
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                if !Task.isCancelled { permission = granted ? .allowed : .denied }
            default: permission = .denied
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, permission != .checking {
                permission = AVCaptureDevice.authorizationStatus(for: .video) == .authorized ? .allowed : .denied
                unavailable = false
            }
        }
    }

    private func handleDetection(_ detection: PairingQRDetection) {
        switch detection {
        case let .pairing(request):
            scanned(request)
        case .unreadable:
            feedback = "The QR code is visible but hard to read. Show the entire code, avoid reflections, or enter the code manually."
        case .invalidOrigin:
            feedback = "This QR code doesn’t have a valid server address. Enter the address and code manually."
        case .unsupported:
            feedback = "This isn’t a valid pull-web pairing code. In pull-web, open Settings → Pair a phone."
        }
    }
}

enum PairingQRDetection {
    case pairing(PullPairingRequest)
    case unreadable, invalidOrigin, unsupported

    static func recognize(_ handler: VNImageRequestHandler) -> PairingQRDetection? {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        guard (try? handler.perform([request])) != nil, let results = request.results, !results.isEmpty else {
            return nil
        }
        return interpret(results.map(\.payloadStringValue))
    }

    static func interpret(_ payloads: [String?]) -> PairingQRDetection {
        var feedback = Self.unreadable
        for case let value? in payloads {
            guard value.utf8.count <= 2048, let url = URL(string: value) else {
                if case .unreadable = feedback { feedback = .unsupported }
                continue
            }
            do { return .pairing(try PullWebAPI.pairingRequest(from: url)) }
            catch PullWebError.origin { feedback = .invalidOrigin }
            catch {
                if case .unreadable = feedback { feedback = .unsupported }
            }
        }
        return feedback
    }
}

private struct QRPreview: UIViewControllerRepresentable {
    let detected: (PairingQRDetection) -> Void
    let unavailable: () -> Void

    func makeUIViewController(context: Context) -> QRController {
        QRController(detected: detected, unavailable: unavailable)
    }

    func updateUIViewController(_ controller: QRController, context: Context) {}

    static func dismantleUIViewController(_ controller: QRController, coordinator: ()) {
        controller.stop()
    }
}

private final class CameraPreview: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

@MainActor
private final class QRController: UIViewController {
    private let camera = QRSession()
    private let detected: (PairingQRDetection) -> Void
    private let unavailable: () -> Void
    private var scanning = false
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?

    init(detected: @escaping (PairingQRDetection) -> Void, unavailable: @escaping () -> Void) {
        self.detected = detected
        self.unavailable = unavailable
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let surface = CameraPreview()
        surface.preview.videoGravity = .resizeAspectFill
        surface.preview.session = camera.session
        view = surface
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        scanning = true
        camera.start { [weak self] result in
            guard let self, self.scanning else { return }
            if case .pairing = result { self.stop() }
            self.detected(result)
        } ready: { [weak self] device in
            guard let self, self.scanning else { return }
            guard let device else {
                self.stop()
                self.unavailable()
                return
            }
            self.observeRotation(device)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        stop()
        super.viewWillDisappear(animated)
    }

    func stop() {
        scanning = false
        rotationObservation = nil
        rotation = nil
        camera.stop()
    }

    private func observeRotation(_ device: AVCaptureDevice) {
        guard let preview = (view as? CameraPreview)?.preview else { return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview)
        rotation = coordinator
        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) {
            [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            MainActor.assumeIsolated {
                let preview = (self?.viewIfLoaded as? CameraPreview)?.preview
                if let connection = preview?.connection, connection.isVideoRotationAngleSupported(angle) {
                    connection.videoRotationAngle = angle
                }
            }
        }
    }
}

// Capture and Vision work share one serial queue. Late frames are dropped.
private final class QRSession: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.pull.native.qr-camera")
    private let output = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    private var detected: (@MainActor @Sendable (PairingQRDetection) -> Void)?
    private var nextScan = ContinuousClock.now

    func start(
        detected: @escaping @MainActor @Sendable (PairingQRDetection) -> Void,
        ready: @escaping @MainActor @Sendable (AVCaptureDevice?) -> Void
    ) {
        queue.async {
            if self.device == nil { self.device = self.configure() }
            guard let device = self.device else {
                Task { @MainActor in ready(nil) }
                return
            }
            self.nextScan = .now
            self.detected = detected
            self.output.setSampleBufferDelegate(self, queue: self.queue)
            if !self.session.isRunning { self.session.startRunning() }
            let started = self.session.isRunning
            Task { @MainActor in ready(started ? device : nil) }
        }
    }

    func stop() {
        queue.async {
            self.detected = nil
            self.output.setSampleBufferDelegate(nil, queue: nil)
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        let now = ContinuousClock.now
        guard let detected, now >= nextScan else { return }
        nextScan = now.advanced(by: .milliseconds(200))
        guard let result = PairingQRDetection.recognize(VNImageRequestHandler(cmSampleBuffer: sampleBuffer)) else { return }
        if case .pairing = result { self.detected = nil }
        Task { @MainActor in detected(result) }
    }

    private func configure() -> AVCaptureDevice? {
        guard let device = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device) else { return nil }

        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            device.unlockForConfiguration()
        }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
        guard session.canAddInput(input) else { return nil }
        session.addInput(input)
        guard session.canAddOutput(output) else {
            session.removeInput(input)
            return nil
        }
        output.alwaysDiscardsLateVideoFrames = true
        session.addOutput(output)
        return device
    }
}
#endif
