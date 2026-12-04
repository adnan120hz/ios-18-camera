import AVFoundation
import CoreImage
import Photos
import UIKit

// MARK: - Modes & settings

enum CameraMode: String, CaseIterable {
    // Order = the mode row order in real iOS 18 (left to right).
    case timelapse = "TIME-LAPSE"
    case slomo = "SLO-MO"
    case video = "VIDEO"
    case photo = "PHOTO"
    case portrait = "PORTRAIT"
    case pano = "PANO"

    var displayName: String {
        switch self {
        case .timelapse: return "Time-Lapse"
        case .photo: return "Photo"
        case .video: return "Video"
        case .portrait: return "Portrait"
        case .slomo: return "Slo-Mo"
        case .pano: return "Pano"
        }
    }
}

enum FlashMode: String, CaseIterable {
    case auto, on, off

    var icon: String {
        switch self {
        case .auto: return "bolt.badge.a"
        case .on: return "bolt.fill"
        case .off: return "bolt.slash"
        }
    }
}

enum AspectRatio: String, CaseIterable {
    case fourThree = "4:3"
    case sixteenNine = "16:9"
    case square = "Square"

    /// Width / height of the captured image.
    var ratio: CGFloat {
        switch self {
        case .fourThree: return 4.0 / 3.0
        case .sixteenNine: return 16.0 / 9.0
        case .square: return 1.0
        }
    }
}

enum PortraitLighting: String, CaseIterable {
    case natural = "Natural Light"
    case studio = "Studio Light"
    case contour = "Contour Light"
    case stage = "Stage Light"
    case stageMono = "Stage Light Mono"
    case highKeyMono = "High-Key Light Mono"

    var isMono: Bool { self == .stageMono || self == .highKeyMono }
}

// MARK: - Camera engine

final class CameraManager: NSObject, ObservableObject {
    // Session
    let session = AVCaptureSession()
    let sessionQueue = DispatchQueue(label: "camera.session")
    var videoInput: AVCaptureDeviceInput?
    private var backCamera: AVCaptureDevice?
    private var frontCamera: AVCaptureDevice?
    private var ultraWideCamera: AVCaptureDevice?
    private var teleCamera: AVCaptureDevice?

    // Outputs
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private var photoDelegate: PhotoCaptureDelegate?
    private var videoDelegate: VideoRecordDelegate?

    // MARK: Published UI state
    @Published var isRunning = false
    @Published var isAuthorized = false
    @Published var mode: CameraMode = .photo
    @Published var isFrontCamera = false
    @Published var zoomFactor: CGFloat = 1
    @Published var zoomFactors: [CGFloat] = [0.5, 1, 2, 5]
    @Published var flashMode: FlashMode = .off
    @Published var timerSeconds: Int = 0          // 0 = Off, 3, 5, 10
    @Published var aspect: AspectRatio = .fourThree
    @Published var livePhotoEnabled = true
    @Published var rawEnabled = false
    @Published var gridEnabled = false
    @Published var exposureBias: Float = 0
    @Published var isRecording = false
    @Published var isPaused = false
    @Published var recordingSeconds: Int = 0
    @Published var isCountingDown = false
    @Published var countdownValue = 0
    @Published var focusPoint: CGPoint?           // 0...1 in preview space
    @Published var focusLocked = false
    @Published var lastPhoto: UIImage?
    @Published var videoResolution: String = "4K"
    @Published var videoFPS: Int = 30
    @Published var nightModeEnabled = false
    @Published var isQuickTaking = false

    // Styles (both generations are standalone features in this app)
    @Published var styleMode: StyleMode = .classic
    @Published var gen1Style: StyleGen1 = .standard
    @Published var gen1Tone: Double = 0
    @Published var gen1Warmth: Double = 0
    @Published var gen2Style: StyleGen2 = .coolRose
    @Published var gen2Tone: Double = 72
    @Published var gen2Color: Double = 54
    @Published var gen2Palette: Double = 100

    // Portrait
    @Published var portraitLighting: PortraitLighting = .natural
    @Published var portraitDepth: Double = 1.4    // f-number display

    // Host-provided hooks (main app saves to Photos; the capture extension
    // writes into its session content directory instead).
    var savePhotoData: ((Data) -> Void)?
    var saveVideoURL: ((URL) -> Void)?
    var styleApplier: ((CIImage) -> CIImage)?

    // Camera Control overlay controls (iOS 18, kept to enable/disable
    // Depth when the mode changes).
    var depthControl: AVCaptureControl?
    var stylesControl: AVCaptureControl?

    private var recordingTimer: Timer?
    private var countdownTimer: Timer?
    private var currentVideoURL: URL?

    // MARK: Lifecycle

    func start() {
        checkAuthorization { [weak self] granted in
            guard let self = self else { return }
            DispatchQueue.main.async { self.isAuthorized = granted }
            guard granted else { return }
            self.sessionQueue.async { self.configureSession() }
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { self.isRunning = false }
        }
    }

    private func checkAuthorization(completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { completion($0) }
        default:
            completion(false)
        }
    }

    private func configureSession() {
        session.beginConfiguration()
        session.sessionPreset = .photo

        // Cameras
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera],
            mediaType: .video, position: .back)
        for device in discovery.devices {
            switch device.deviceType {
            case .builtInWideAngleCamera: backCamera = device
            case .builtInUltraWideCamera: ultraWideCamera = device
            case .builtInTelephotoCamera: teleCamera = device
            default: break
            }
        }
        let frontDiscovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .front)
        frontCamera = frontDiscovery.devices.first

        guard let back = backCamera,
              let input = try? AVCaptureDeviceInput(device: back),
              session.canAddInput(input) else {
            session.commitConfiguration()
            return
        }
        session.addInput(input)
        videoInput = input

        // Audio input for video
        if let audio = AVCaptureDevice.default(for: .audio),
           let audioInput = try? AVCaptureDeviceInput(device: audio),
           session.canAddInput(audioInput) {
            session.addInput(audioInput)
        }

        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
            photoOutput.isDepthDataDeliveryEnabled = photoOutput.isDepthDataDeliverySupported
            photoOutput.maxPhotoQualityPrioritization = .quality
        }
        if session.canAddOutput(movieOutput) {
            session.addOutput(movieOutput)
        }
        session.commitConfiguration()

        session.startRunning()
        DispatchQueue.main.async { [weak self] in
            self?.isRunning = true
            self?.updateZoomFactors()
            self?.applyExposureBias()
        }
        registerSystemControls()
    }

    // MARK: Camera switching

    func switchCamera() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            let target = self.isFrontCamera ? self.backCamera : self.frontCamera
            guard let device = target,
                  let input = try? AVCaptureDeviceInput(device: device) else { return }
            self.session.beginConfiguration()
            if let current = self.videoInput { self.session.removeInput(current) }
            if self.session.canAddInput(input) {
                self.session.addInput(input)
                self.videoInput = input
            }
            self.session.commitConfiguration()
            DispatchQueue.main.async {
                self.isFrontCamera.toggle()
                self.updateZoomFactors()
            }
        }
    }

    private func updateZoomFactors() {
        var factors: [CGFloat] = [1]
        if ultraWideCamera != nil { factors.insert(0.5, at: 0) }
        if teleCamera != nil { factors.append(2) }
        factors.append(5)
        zoomFactors = factors
        if !factors.contains(zoomFactor) { zoomFactor = 1 }
    }

    // MARK: Zoom

    func setZoom(_ factor: CGFloat, ramp: Bool = true) {
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.videoInput?.device else { return }
            let clamped = max(1, min(factor, min(device.activeFormat.videoMaxZoomFactor, 10)))
            do {
                try device.lockForConfiguration()
                if ramp {
                    device.ramp(toVideoZoomFactor: clamped, withRate: 8)
                } else {
                    device.videoZoomFactor = clamped
                }
                device.unlockForConfiguration()
                DispatchQueue.main.async { self.zoomFactor = clamped }
            } catch { /* ignore */ }
        }
    }

    /// Zoom to a preset pill (.5 / 1 / 2 / 5x). Picks the matching physical
    /// lens when one exists, otherwise digital zoom on the wide camera.
    func zoomToPreset(_ factor: CGFloat) {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            var device: AVCaptureDevice? = self.backCamera
            var digital: CGFloat = factor
            if factor == 0.5, let ultra = self.ultraWideCamera { device = ultra; digital = 1 }
            else if factor == 2, let tele = self.teleCamera { device = tele; digital = 1 }
            guard let target = device,
                  let input = try? AVCaptureDeviceInput(device: target) else {
                self.setZoom(factor)
                return
            }
            self.session.beginConfiguration()
            if let current = self.videoInput { self.session.removeInput(current) }
            if self.session.canAddInput(input) {
                self.session.addInput(input)
                self.videoInput = input
            }
            self.session.commitConfiguration()
            self.setZoom(digital, ramp: false)
            DispatchQueue.main.async { self.zoomFactor = factor }
        }
    }

    // MARK: Focus / exposure

    func focus(at point: CGPoint) {
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.videoInput?.device else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = point
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = point
                    device.exposureMode = .autoExpose
                }
                device.unlockForConfiguration()
                DispatchQueue.main.async {
                    self.focusPoint = point
                    self.focusLocked = false
                }
            } catch { /* ignore */ }
        }
    }

    func lockFocusAndExposure() {
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.videoInput?.device else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusModeSupported(.locked) { device.focusMode = .locked }
                if device.isExposureModeSupported(.locked) { device.exposureMode = .locked }
                device.unlockForConfiguration()
                DispatchQueue.main.async { self.focusLocked = true }
            } catch { /* ignore */ }
        }
    }

    func unlockFocusAndExposure() {
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.videoInput?.device else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
                if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
                device.unlockForConfiguration()
                DispatchQueue.main.async {
                    self.focusLocked = false
                    self.focusPoint = nil
                }
            } catch { /* ignore */ }
        }
    }

    func setExposureBias(_ bias: Float) {
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.videoInput?.device else { return }
            let clamped = max(device.minExposureTargetBias, min(bias, device.maxExposureTargetBias))
            do {
                try device.lockForConfiguration()
                device.setExposureTargetBias(clamped)
                device.unlockForConfiguration()
                DispatchQueue.main.async { self.exposureBias = clamped }
            } catch { /* ignore */ }
        }
    }

    private func applyExposureBias() {
        setExposureBias(exposureBias)
    }

    // MARK: Flash

    func cycleFlash() {
        // Tap: toggle On/Off. Long-press (menu in the tray) sets Auto.
        flashMode = (flashMode == .on) ? .off : .on
        applyFlashToDevice()
    }

    func setFlash(_ mode: FlashMode) {
        flashMode = mode
        applyFlashToDevice()
    }

    private func applyFlashToDevice() {
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.videoInput?.device, device.hasFlash else { return }
            do {
                try device.lockForConfiguration()
                switch self.flashMode {
                case .auto:
                    if device.isFlashModeSupported(.auto) { device.flashMode = .auto }
                case .on:
                    if device.isFlashModeSupported(.on) { device.flashMode = .on }
                case .off:
                    if device.isFlashModeSupported(.off) { device.flashMode = .off }
                }
                device.unlockForConfiguration()
            } catch { /* ignore */ }
        }
    }

    // MARK: Mode

    func setMode(_ newMode: CameraMode) {
        guard newMode != mode else { return }
        if isRecording { stopRecording() }
        mode = newMode
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.session.beginConfiguration()
            switch newMode {
            case .photo, .portrait, .pano:
                self.session.sessionPreset = .photo
            case .video:
                self.session.sessionPreset = self.videoResolution == "4K" ? .hd4K3840x2160 : .hd1920x1080
                self.applyVideoFPS()
            case .slomo:
                self.session.sessionPreset = .hd1920x1080
                self.applySloMoFormat()
            case .timelapse:
                // Approximation: records normal video (real Time-Lapse
                // captures frames at intervals). Labelled in About.
                self.session.sessionPreset = .hd1920x1080
            }
            self.session.commitConfiguration()
        }
    }

    private func applyVideoFPS() {
        guard let device = videoInput?.device else { return }
        do {
            try device.lockForConfiguration()
            let duration = CMTime(value: 1, timescale: CMTimeScale(videoFPS))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            device.unlockForConfiguration()
        } catch { /* ignore */ }
    }

    /// Change video resolution / frame rate (tray control, Video mode).
    func setVideoFormat(resolution: String, fps: Int) {
        videoResolution = resolution
        videoFPS = fps
        guard mode == .video, !isRecording else { return }
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = resolution == "4K" ? .hd4K3840x2160 : .hd1920x1080
            self.applyVideoFPS()
            self.session.commitConfiguration()
        }
    }

    private func applySloMoFormat() {
        guard let device = videoInput?.device else { return }
        // Pick the first format that supports 120 fps at 1080p.
        for format in device.formats {
            let ranges = format.videoSupportedFrameRateRanges
            guard ranges.contains(where: { $0.maxFrameRate >= 120 }) else { continue }
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard dims.width >= 1920 else { continue }
            do {
                try device.lockForConfiguration()
                device.activeFormat = format
                let duration = CMTime(value: 1, timescale: 120)
                device.activeVideoMinFrameDuration = duration
                device.activeVideoMaxFrameDuration = duration
                device.unlockForConfiguration()
                return
            } catch { continue }
        }
    }

    // MARK: Photo capture

    func capturePhoto() {
        if timerSeconds > 0 {
            startCountdown { [weak self] in self?.capturePhotoNow() }
        } else {
            capturePhotoNow()
        }
    }

    private func startCountdown(completion: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.isCountingDown = true
            self.countdownValue = self.timerSeconds
            self.countdownTimer?.invalidate()
            self.countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
                guard let self = self else { timer.invalidate(); return }
                self.countdownValue -= 1
                if self.countdownValue <= 0 {
                    timer.invalidate()
                    self.isCountingDown = false
                    completion()
                }
            }
        }
    }

    private func capturePhotoNow() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            let settings: AVCapturePhotoSettings
            if self.rawEnabled, let rawType = self.photoOutput.availableRawPhotoPixelFormatTypes.first {
                settings = AVCapturePhotoSettings(rawPixelFormatType: rawType)
            } else {
                settings = AVCapturePhotoSettings()
            }
            settings.flashMode = self.avFlashMode()
            if self.livePhotoEnabled, self.mode == .photo {
                settings.livePhotoMovieFileURL = self.tempLivePhotoURL()
            }
            if self.mode == .portrait, self.photoOutput.isDepthDataDeliverySupported {
                settings.isDepthDataDeliveryEnabled = true
            }
            let delegate = PhotoCaptureDelegate(manager: self)
            self.photoDelegate = delegate
            self.photoOutput.capturePhoto(with: settings, delegate: delegate)
        }
    }

    private func avFlashMode() -> AVCaptureDevice.FlashMode {
        switch flashMode {
        case .auto: return .auto
        case .on: return .on
        case .off: return .off
        }
    }

    private func tempLivePhotoURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("mov")
    }

    /// Burst: capture a short sequence of stills.
    func captureBurst(count: Int = 10) {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            for _ in 0..<count {
                let settings = AVCapturePhotoSettings()
                settings.flashMode = .off
                let delegate = PhotoCaptureDelegate(manager: self)
                self.photoDelegate = delegate
                self.photoOutput.capturePhoto(with: settings, delegate: delegate)
                Thread.sleep(forTimeInterval: 0.12)
            }
        }
    }

    // MARK: Video recording

    func startRecording() {
        sessionQueue.async { [weak self] in
            guard let self = self, !self.movieOutput.isRecording else { return }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension("mov")
            self.currentVideoURL = url
            self.movieOutput.startRecording(to: url, recordingDelegate: self.videoDelegate ?? {
                let d = VideoRecordDelegate(manager: self)
                self.videoDelegate = d
                return d
            }())
            DispatchQueue.main.async {
                self.isRecording = true
                self.isPaused = false
                self.recordingSeconds = 0
                self.recordingTimer?.invalidate()
                self.recordingTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    guard let self = self else { return }
                    if !self.isPaused { self.recordingSeconds += 1 }
                }
            }
        }
    }

    func stopRecording() {
        sessionQueue.async { [weak self] in
            guard let self = self, self.movieOutput.isRecording else { return }
            self.movieOutput.stopRecording()
            DispatchQueue.main.async {
                self.isRecording = false
                self.isPaused = false
                self.recordingTimer?.invalidate()
            }
        }
    }

    /// iOS 18: pause/resume a recording into the SAME file.
    func togglePauseRecording() {
        sessionQueue.async { [weak self] in
            guard let self = self, self.movieOutput.isRecording else { return }
            if #available(iOS 18.0, *) {
                if self.isPaused {
                    self.movieOutput.resumeRecording()
                } else {
                    self.movieOutput.pauseRecording()
                }
                DispatchQueue.main.async { self.isPaused.toggle() }
            }
        }
    }

    /// QuickTake: hold the shutter in Photo mode to record video.
    func startQuickTake() {
        guard mode == .photo, !isRecording else { return }
        isQuickTaking = true
        startRecording()
    }

    func endQuickTake() {
        guard isQuickTaking else { return }
        isQuickTaking = false
        stopRecording()
    }

    // MARK: Night mode (approximation)

    func setNightMode(_ enabled: Bool) {
        nightModeEnabled = enabled
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.videoInput?.device else { return }
            // Approximation: extend the exposure duration when Night is on.
            // Real Night Mode is a multi-frame Apple pipeline; this is a
            // single-frame long-exposure approximation, labelled in About.
            do {
                try device.lockForConfiguration()
                if enabled {
                    if device.isExposureModeSupported(.custom) {
                        device.setExposureModeCustom(duration: CMTime(value: 1, timescale: 4),
                                                     iso: device.iso,
                                                     completionHandler: nil)
                    }
                } else {
                    if device.isExposureModeSupported(.continuousAutoExposure) {
                        device.exposureMode = .continuousAutoExposure
                    }
                }
                device.unlockForConfiguration()
            } catch { /* ignore */ }
        }
    }

    // MARK: Saving (host-provided)

    func handleCapturedPhoto(data: Data, depthData: AVDepthData?) {
        var image = CIImage(data: data)
        // Photographic Styles first (they work in Portrait too), then the
        // depth-based blur + lighting for Portrait mode.
        if let img = image, let applier = styleApplier {
            image = applier(img)
        }
        if mode == .portrait, let depth = depthData, let img = image {
            image = StylesEngine.applyPortrait(image: img, depth: depth,
                                               aperture: portraitDepth,
                                               lighting: portraitLighting)
        }
        if let img = image {
            let cropped = cropToAspect(img)
            let context = CIContext()
            if let cg = context.createCGImage(cropped, from: cropped.extent) {
                let uiImage = UIImage(cgImage: cg)
                DispatchQueue.main.async { [weak self] in self?.lastPhoto = uiImage }
                if let jpeg = uiImage.jpegData(compressionQuality: 0.92) {
                    savePhotoData?(jpeg)
                    return
                }
            }
        }
        savePhotoData?(data)
    }

    private func cropToAspect(_ image: CIImage) -> CIImage {
        let extent = image.extent
        let target = aspect.ratio
        let current = extent.width / extent.height
        guard abs(current - target) > 0.01 else { return image }
        var rect = extent
        if current > target {
            // Too wide: crop width (16:9 from 4:3, Square from 4:3).
            let w = extent.height * target
            rect.origin.x = extent.midX - w / 2
            rect.size.width = w
        } else {
            let h = extent.width / target
            rect.origin.y = extent.midY - h / 2
            rect.size.height = h
        }
        return image.cropped(to: rect)
    }

    func handleRecordedVideo(url: URL) {
        saveVideoURL?(url)
    }
}

// MARK: - Photo delegate

private final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    weak var manager: CameraManager?

    init(manager: CameraManager) { self.manager = manager }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation() else { return }
        manager?.handleCapturedPhoto(data: data, depthData: photo.depthData)
    }
}

// MARK: - Video delegate

private final class VideoRecordDelegate: NSObject, AVCaptureFileOutputRecordingDelegate {
    weak var manager: CameraManager?

    init(manager: CameraManager) { self.manager = manager }

    func fileOutput(_ output: AVCaptureFileOutput,
                    didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        guard error == nil else { return }
        manager?.handleRecordedVideo(url: outputFileURL)
    }
}
