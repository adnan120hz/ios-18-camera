import AVFoundation
import SwiftUI

// MARK: - Modes

/// Shooting modes in the iOS 18 Camera mode selector, in selector order.
enum CameraMode: String, CaseIterable, Identifiable {
    case timeLapse = "TIME-LAPSE"
    case sloMo = "SLO-MO"
    case cinematic = "CINEMATIC"
    case video = "VIDEO"
    case photo = "PHOTO"
    case portrait = "PORTRAIT"
    case spatial = "SPATIAL"
    case pano = "PANO"

    var id: String { rawValue }

    /// Modes that record video (red shutter, timer, zoom pills).
    var isVideoFamily: Bool {
        switch self {
        case .timeLapse, .sloMo, .cinematic, .video:
            return true
        case .photo, .portrait, .spatial, .pano:
            return false
        }
    }

    var isPhotoFamily: Bool { !isVideoFamily }
}

enum FlashMode: String, CaseIterable {
    case off = "Off"
    case auto = "Auto"
    case on = "On"

    var iconName: String {
        switch self {
        case .off: return "bolt.slash"
        case .auto: return "bolt"
        case .on: return "bolt.fill"
        }
    }

    func next() -> FlashMode {
        switch self {
        case .off: return .auto
        case .auto: return .on
        case .on: return .off
        }
    }
}

enum ZoomLevel: String, CaseIterable {
    case half = "0.5"
    case one = "1"
    case two = "2"

    var factor: CGFloat {
        switch self {
        case .half: return 0.5
        case .one: return 1.0
        case .two: return 2.0
        }
    }
}

// MARK: - Manager

/// Holds the camera UI state and the AVCaptureSession for the live preview.
/// Phase 1: UI + live preview only. No photo/video capture yet.
final class CameraManager: NSObject, ObservableObject {
    // UI state
    @Published var mode: CameraMode = .photo
    @Published var flashMode: FlashMode = .auto
    @Published var livePhotoOn = false
    @Published var zoomFactor: Double = 1.0
    @Published var showZoomDial = false
    @Published var portraitLighting = 0
    @Published var controlsExpanded = false
    @Published var showStylesOnboarding = !UserDefaults.standard.bool(forKey: "stylesOnboardingSeen")
    @Published var isRecording = false
    @Published var recordingElapsed: TimeInterval = 0
    @Published var isFrontCamera = false {
        didSet { publishFilterSnapshot() }
    }
    @Published var aspectRatio = "4:3"
    @Published var nightModeOn = false
    @Published var timerSeconds = 0 // 0 = Off, otherwise 3 / 5 / 10
    @Published var exposure: Double = 0

    // MARK: Photographic Styles (iPhone 16 generation on every device)

    /// Selected style id, persisted across launches.
    @Published var selectedStyleID: String = UserDefaults.standard.string(forKey: "photoStyleID") ?? PhotoStyle.standard.id {
        didSet {
            UserDefaults.standard.set(selectedStyleID, forKey: "photoStyleID")
            publishFilterSnapshot()
        }
    }
    /// Customize pad: tone (vertical, -1...1) and color (horizontal, -1...1).
    @Published var styleTone: Double = UserDefaults.standard.double(forKey: "photoStyleTone") {
        didSet {
            UserDefaults.standard.set(styleTone, forKey: "photoStyleTone")
            publishFilterSnapshot()
        }
    }
    @Published var styleColor: Double = UserDefaults.standard.double(forKey: "photoStyleColor") {
        didSet {
            UserDefaults.standard.set(styleColor, forKey: "photoStyleColor")
            publishFilterSnapshot()
        }
    }
    /// Intensity slider (0...1, default 1 = full style effect).
    @Published var styleIntensity: Double = (UserDefaults.standard.object(forKey: "photoStyleIntensity") as? Double) ?? 1.0 {
        didSet {
            UserDefaults.standard.set(styleIntensity, forKey: "photoStyleIntensity")
            publishFilterSnapshot()
        }
    }
    /// Styles picker strip open (replaces the mode selector).
    @Published var stylesPickerOpen = false
    /// Customize tone/color pad open (overlay over the viewfinder).
    @Published var customizePadOpen = false

    /// The selected style (Standard when the saved id is unknown).
    var selectedStyle: PhotoStyle { PhotoStyle.byID(selectedStyleID) }

    /// True when a non-Standard style is active (Styles icon highlight).
    var stylesSelected: Bool { selectedStyleID != PhotoStyle.standard.id }

    /// Resolved style parameters for the live preview, from the
    /// selected style + pad offsets, scaled by the intensity slider.
    /// Consumed by the filter snapshot (publishFilterSnapshot), which
    /// the Metal-filtered preview reads per frame — never by the
    /// capture queue directly.
    var styleParams: StyleFilterParams {
        StyleFilterParams.resolved(
            for: selectedStyle, tone: styleTone, color: styleColor, intensity: styleIntensity
        )
    }

    // MARK: - Filter snapshot (thread-safe, for the capture queue)

    /// The style parameters + camera side the filtered preview needs,
    /// snapshotted under a lock. The capture queue reads ONLY this —
    /// never @Published state (reading @Published off the main thread
    /// was part of the 91d68083 freeze).
    struct FilterSnapshot {
        var params: StyleFilterParams
        var isFrontCamera: Bool
    }

    private let filterSnapshotLock = NSLock()
    private var _filterSnapshot = FilterSnapshot(params: .identity, isFrontCamera: false)

    /// Thread-safe read for the capture queue.
    var filterSnapshot: FilterSnapshot {
        filterSnapshotLock.lock()
        defer { filterSnapshotLock.unlock() }
        return _filterSnapshot
    }

    /// Recompute the snapshot from the current style inputs and camera
    /// side. Main thread only (it reads @Published state). Called
    /// from the style inputs' didSet, from isFrontCamera's didSet,
    /// and once from init.
    private func publishFilterSnapshot() {
        let snapshot = FilterSnapshot(params: styleParams, isFrontCamera: isFrontCamera)
        filterSnapshotLock.lock()
        _filterSnapshot = snapshot
        filterSnapshotLock.unlock()
    }

    override init() {
        super.init()
        publishFilterSnapshot()
    }

    func selectStyle(_ style: PhotoStyle) {
        selectedStyleID = style.id
    }

    /// Return tone/color/intensity to the style's defaults.
    func resetStyleAdjustments() {
        styleTone = 0
        styleColor = 0
        styleIntensity = 1
    }

    /// Dismiss the Photographic Styles onboarding (shown once ever).
    /// "Try It" also opens the styles picker.
    func dismissStylesOnboarding(openPicker: Bool) {
        UserDefaults.standard.set(true, forKey: "stylesOnboardingSeen")
        showStylesOnboarding = false
        if openPicker {
            controlsExpanded = true
            stylesPickerOpen = true
        }
    }

    /// Portrait lighting effect names, in selector order.
    static let portraitLightingNames = [
        "NATURAL LIGHT", "STUDIO LIGHT", "CONTOUR LIGHT",
        "STAGE LIGHT", "STAGE LIGHT MONO", "HIGH-KEY LIGHT MONO",
    ]

    private var zoomDialGeneration = 0

    /// Video format label for the top bar (video family only).
    var formatLabel: String {
        switch mode {
        case .video: return "4K · 60"
        case .sloMo: return "HD · 240"
        case .cinematic, .timeLapse: return "4K · 30"
        default: return ""
        }
    }

    /// Current zoom as shown in the zoom indicator and dial
    /// ("0.5x", "1x", "2x", "3.1x", ...).
    var zoomFactorString: String {
        let f = zoomFactor
        if abs(f - 0.5) < 0.01 { return "0.5x" }
        if abs(f - 1) < 0.01 { return "1x" }
        if abs(f - 2) < 0.01 { return "2x" }
        if f < 10 { return String(format: "%.1fx", f) }
        return "10x"
    }

    /// Portrait width:height of the preview for the selected aspect ratio.
    /// 4:3 -> 3:4, 16:9 -> 9:16, 1:1 -> 1:1. The preview is sized by this
    /// (letterboxed for 4:3 and 1:1, taller for 16:9), not full-screen.
    var portraitAspect: CGFloat {
        switch aspectRatio {
        case "16:9": return 9.0 / 16.0
        case "1:1": return 1.0
        default: return 3.0 / 4.0
        }
    }

    var recordingTimeString: String {
        let total = Int(recordingElapsed)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    // Capture session (live preview only in Phase 1)
    let session = AVCaptureSession()
    private var videoInput: AVCaptureDeviceInput?
    private var recordingTimer: Timer?

    /// Video data output feeding the filtered live preview
    /// (AVCaptureVideoPreviewLayer cannot take a CIFilter, so the
    /// preview renders the frames itself). Created in startSession.
    private(set) var videoOutput: AVCaptureVideoDataOutput?

    /// The preview view's sample-buffer delegate, held weakly and
    /// applied whenever the output exists (the output is created
    /// asynchronously, so registration must survive that ordering).
    private weak var filterDelegate: (any AVCaptureVideoDataOutputSampleBufferDelegate)?
    private var filterDelegateQueue: DispatchQueue?

    /// Register the preview renderer as the video-output delegate.
    /// Safe to call before the output exists — it is applied as soon
    /// as startSession creates it. Idempotent: the output's delegate
    /// is only (re)set when the delegate or queue actually changed.
    /// The coordinator calls this ONCE from makeUIView — never from
    /// updateUIView (re-registering on every SwiftUI update was part
    /// of the 91d68083 freeze).
    func registerFilterDelegate(
        _ delegate: (any AVCaptureVideoDataOutputSampleBufferDelegate)?,
        queue: DispatchQueue?
    ) {
        let sameDelegate = filterDelegate === delegate
        let sameQueue = filterDelegateQueue === queue
        filterDelegate = delegate
        filterDelegateQueue = queue
        guard let output = videoOutput, !sameDelegate || !sameQueue else { return }
        if let delegate, let queue {
            output.setSampleBufferDelegate(delegate, queue: queue)
        } else {
            output.setSampleBufferDelegate(nil, queue: nil)
        }
    }

    // MARK: Session

    /// Request camera access (if needed) and start the preview session.
    /// If access is denied the preview stays black — the UI still works.
    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard granted else { return }
                self?.startSession()
            }
        default:
            break
        }
    }

    private func startSession() {
        guard !session.isRunning else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            // .high (1280x720) — the filtered live preview renders every
            // frame through Core Image; full-sensor .photo frames would
            // be wasted work for the viewfinder. Phase 2 capture will
            // reconfigure the session when it needs full resolution.
            self.session.sessionPreset = .high
            self.session.beginConfiguration()
            if self.videoInput == nil {
                let position: AVCaptureDevice.Position = self.isFrontCamera ? .front : .back
                if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
                   let input = try? AVCaptureDeviceInput(device: device),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                    self.videoInput = input
                }
            }
            if self.videoOutput == nil {
                let output = AVCaptureVideoDataOutput()
                output.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
                ]
                output.alwaysDiscardsLateVideoFrames = true
                if self.session.canAddOutput(output) {
                    self.session.addOutput(output)
                    self.videoOutput = output
                    if let connection = output.connection(with: .video) {
                        if connection.isVideoOrientationSupported {
                            connection.videoOrientation = .portrait
                        }
                        if connection.isVideoMirroringSupported {
                            connection.isVideoMirrored = self.isFrontCamera
                        }
                    }
                    if let delegate = self.filterDelegate,
                       let queue = self.filterDelegateQueue {
                        output.setSampleBufferDelegate(delegate, queue: queue)
                    }
                }
            }
            self.session.commitConfiguration()
            self.session.startRunning()
        }
    }

    func stop() {
        recordingTimer?.invalidate()
        recordingTimer = nil
        if session.isRunning {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.session.stopRunning()
            }
        }
    }

    // MARK: Mode / zoom / camera

    func setMode(_ newMode: CameraMode) {
        if isRecording {
            toggleRecording()
        }
        // The styles picker belongs to the photo family; close it
        // (and the customize pad) when leaving for another mode.
        stylesPickerOpen = false
        customizePadOpen = false
        // Flash defaults per family, like the real Camera app:
        // video modes start with flash off, photo modes with Auto.
        if newMode.isVideoFamily != mode.isVideoFamily {
            flashMode = newMode.isVideoFamily ? .off : .auto
        }
        mode = newMode
    }

    func setZoom(_ level: ZoomLevel) {
        setZoomFactor(level.factor)
    }

    /// Continuous zoom (0.5x–10x), applied to the device and shown on the
    /// zoom dial, which stays visible briefly after each adjustment.
    func setZoomFactor(_ factor: Double) {
        zoomFactor = min(max(factor, 0.5), 10)
        applyZoom()
        pokeZoomDial()
    }

    /// Tap the zoom indicator: cycle 0.5x -> 1x -> 2x -> 0.5x.
    func cycleZoom() {
        if zoomFactor < 0.75 {
            setZoomFactor(1.0)
        } else if zoomFactor < 1.5 {
            setZoomFactor(2.0)
        } else {
            setZoomFactor(0.5)
        }
    }

    /// Show the zoom dial, hiding it 1.2 s after the last adjustment.
    func pokeZoomDial() {
        showZoomDial = true
        zoomDialGeneration += 1
        let generation = zoomDialGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.zoomDialGeneration == generation else { return }
            self.showZoomDial = false
        }
    }

    private func applyZoom() {
        guard let device = videoInput?.device else { return }
        do {
            try device.lockForConfiguration()
            device.videoZoomFactor = min(
                max(zoomFactor, device.minAvailableVideoZoomFactor),
                device.maxAvailableVideoZoomFactor
            )
            device.unlockForConfiguration()
        } catch {
            // Zoom unsupported on this device — state still updates.
        }
    }

    /// Apply the exposure slider to the device (exposure target bias).
    func applyExposure() {
        guard let device = videoInput?.device else { return }
        do {
            try device.lockForConfiguration()
            device.setExposureTargetBias(Float(exposure)) { _ in
                device.unlockForConfiguration()
            }
        } catch {
            // Exposure bias unsupported — state still updates.
        }
    }

    func switchCamera() {
        isFrontCamera.toggle()
        guard let currentInput = videoInput else { return }
        let newPosition: AVCaptureDevice.Position = isFrontCamera ? .front : .back
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: newPosition),
              let newInput = try? AVCaptureDeviceInput(device: device) else {
            isFrontCamera.toggle()
            return
        }
        session.beginConfiguration()
        session.removeInput(currentInput)
        if session.canAddInput(newInput) {
            session.addInput(newInput)
            videoInput = newInput
        } else {
            session.addInput(currentInput)
            isFrontCamera.toggle()
        }
        // Keep the filtered preview mirrored for the front camera.
        if let connection = videoOutput?.connection(with: .video),
           connection.isVideoMirroringSupported {
            connection.isVideoMirrored = isFrontCamera
        }
        session.commitConfiguration()
    }

    // MARK: Recording (timer only in Phase 1 — no file is written yet)

    func toggleRecording() {
        isRecording.toggle()
        if isRecording {
            recordingElapsed = 0
            recordingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.recordingElapsed += 1
            }
        } else {
            recordingTimer?.invalidate()
            recordingTimer = nil
            recordingElapsed = 0
        }
    }

    // MARK: Control cycling

    func cycleFlash() {
        flashMode = flashMode.next()
    }

    func cycleAspectRatio() {
        switch aspectRatio {
        case "4:3": aspectRatio = "16:9"
        case "16:9": aspectRatio = "1:1"
        default: aspectRatio = "4:3"
        }
    }

    func cycleTimer() {
        switch timerSeconds {
        case 0: timerSeconds = 3
        case 3: timerSeconds = 5
        case 5: timerSeconds = 10
        default: timerSeconds = 0
        }
    }
}
