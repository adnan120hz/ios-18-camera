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
    @Published var zoom: ZoomLevel = .one
    @Published var controlsExpanded = false
    @Published var showStylesOnboarding = true
    @Published var isRecording = false
    @Published var recordingElapsed: TimeInterval = 0
    @Published var isFrontCamera = false
    @Published var aspectRatio = "4:3"
    @Published var nightModeOn = false
    @Published var timerSeconds = 0 // 0 = Off, otherwise 3 / 5 / 10
    @Published var exposure: Double = 0
    @Published var stylesSelected = false

    /// Video format label for the top bar (video family only).
    var formatLabel: String {
        mode == .sloMo ? "HD · 240" : "HD · 30"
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
        mode = newMode
    }

    func setZoom(_ level: ZoomLevel) {
        zoom = level
        guard let device = videoInput?.device else { return }
        do {
            try device.lockForConfiguration()
            let clamped = min(max(level.factor, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
            device.videoZoomFactor = clamped
            device.unlockForConfiguration()
        } catch {
            // Zoom unsupported on this device — state still updates.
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
