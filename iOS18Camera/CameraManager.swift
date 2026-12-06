import AVFoundation
import Photos
import SwiftUI
import UIKit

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

    /// Modes shown in the selector. Spatial video needs iPhone 15
    /// Pro or later — there is no public AVFoundation capability
    /// flag for it, so Pro models are identified by machine string
    /// (15 Pro / Pro Max, 16 Pro / Pro Max; newer Pro models need
    /// adding here). The reference photos and the iPhone 16 video
    /// show no SPATIAL mode on non-Pro phones.
    static var availableCases: [CameraMode] {
        allCases.filter { $0 != .spatial || supportsSpatialVideo }
    }

    static var supportsSpatialVideo: Bool {
        let proModels = ["iPhone16,1", "iPhone16,2", "iPhone17,1", "iPhone17,2"]
        return proModels.contains(machineIdentifier)
    }

    private static var machineIdentifier: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                String(validatingUTF8: $0) ?? ""
            }
        }
    }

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

    /// The AVCapturePhotoSettings flash mode for this setting.
    var avCaptureMode: AVCapturePhotoSettings.FlashMode {
        switch self {
        case .off: return .off
        case .auto: return .auto
        case .on: return .on
        }
    }
}

// MARK: - Formats (real, changeable — never hardcoded labels)

/// One selectable video format: resolution + frame rate. The top-bar
/// label always reads from the selected choice, never a hardcoded
/// string. `width`/`height` are the landscape frame dimensions used
/// to find a matching device format.
struct VideoFormatChoice: Identifiable, Hashable {
    let id: String
    let label: String
    let preset: AVCaptureSession.Preset
    let fps: Double
    let width: Int
    let height: Int
}

/// One selectable photo size, from the device's own
/// supportedMaxPhotoDimensions (12 MP on iPhone 14, up to 48 MP on
/// the 15/16 Pro wide camera). Hashable by id only — CMVideoDimensions
/// (a C struct) does not conform to Hashable.
struct PhotoFormatChoice: Identifiable, Hashable {
    let id: String
    let label: String
    let dimensions: CMVideoDimensions

    static func == (lhs: PhotoFormatChoice, rhs: PhotoFormatChoice) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - Manager

/// Holds the camera UI state and the AVCaptureSession for the live
/// preview. Phase 1.2 + Photographic Styles + the full overhaul:
/// per-mode geometry (measured from the real Camera app), zoom pills
/// per iPhone series, real changeable formats, tap-to-focus / AE-AF
/// lock, Action Mode, macro, timer countdown, and Phase 2 capture
/// (AVCapturePhotoOutput + AVCaptureMovieFileOutput, saved to Photos
/// with the selected Photographic Style baked into the photo).
final class CameraManager: NSObject, ObservableObject {
    // UI state
    @Published var mode: CameraMode = .photo
    @Published var flashMode: FlashMode = .auto
    /// True when the current camera has an LED flash (photo) / a
    /// torch (video light). The front camera has neither, so the
    /// flash control hides there instead of faking it.
    @Published var flashAvailable = false
    @Published var torchAvailable = false
    /// True while the video light (torch) is on (video family only).
    @Published var torchOn = false
    // Live Photo is OFF and has no toggle: this session also holds
    // an AVCaptureMovieFileOutput, so AVCapturePhotoOutput reports
    // isLivePhotoCaptureSupported == NO, and setting
    // livePhotoMovieFileURL with livePhotoCaptureEnabled == NO
    // throws an NSInvalidArgumentException on the shutter (the app
    // crashed on the first photo). Real Live Photos need video via
    // AVCaptureVideoDataOutput + AVAssetWriter instead of
    // MovieFileOutput — a later rework, not a flag flip.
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
    @Published var timerSeconds = 0 // 0 = Off, otherwise 3 / 5 / 10
    @Published var exposure: Double = 0

    /// Zoom pills for the current device + mode (e.g. 0.5x/1x on
    /// iPhone 14, 0.5x/1x/2x/5x on 15/16 Pro Max). The pill row is the
    /// only zoom control on screen; the radial dial appears only on
    /// long-press of a pill.
    @Published var zoomPills: [Double] = [0.5, 1.0]
    @Published var minZoomFactor = 0.5
    @Published var maxZoomFactor = 5.0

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
    @Published var stylesPickerOpen = false {
        didSet { styleThumbnails.setActive(stylesPickerOpen) }
    }
    /// Customize tone/color pad open (in the bottom black area).
    @Published var customizePadOpen = false
    /// Live thumbnails for the picker strip (one per style).
    let styleThumbnails = StyleThumbnailProvider()

    /// The selected style (Standard when the saved id is unknown).
    var selectedStyle: PhotoStyle { PhotoStyle.byID(selectedStyleID) }

    /// True when a non-Standard style is active (Styles icon highlight).
    var stylesSelected: Bool { selectedStyleID != PhotoStyle.standard.id }

    /// Resolved style parameters for the live preview, from the
    /// selected style + pad offsets, scaled by the intensity slider.
    /// Styles apply ONLY in Photo/Portrait — in every other mode the
    /// preview (and the saved photo) uses identity params, like the
    /// real Camera app. Consumed by the filter snapshot
    /// (publishFilterSnapshot), which the Metal-filtered preview reads
    /// per frame — never by the capture queue directly.
    var styleParams: StyleFilterParams {
        guard mode == .photo || mode == .portrait else { return .identity }
        return StyleFilterParams.resolved(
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
    /// from setMode, and once from init.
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

    deinit {
        if let old = macroObservedDevice {
            old.removeObserver(self, forKeyPath: "isMacroMode")
        }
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

    // MARK: - Formats (selected, persisted)

    @Published var selectedVideoFormatID: String = UserDefaults.standard.string(forKey: "videoFormatID") ?? "4k60" {
        didSet { UserDefaults.standard.set(selectedVideoFormatID, forKey: "videoFormatID") }
    }
    @Published var selectedSloMoFormatID: String = UserDefaults.standard.string(forKey: "sloMoFormatID") ?? "hd240" {
        didSet { UserDefaults.standard.set(selectedSloMoFormatID, forKey: "sloMoFormatID") }
    }
    @Published var selectedCinematicFormatID: String = UserDefaults.standard.string(forKey: "cinematicFormatID") ?? "4k30" {
        didSet { UserDefaults.standard.set(selectedCinematicFormatID, forKey: "cinematicFormatID") }
    }
    /// "4032x3024" style id of the chosen photo size.
    @Published var selectedPhotoDimensionsID: String = UserDefaults.standard.string(forKey: "photoFormatDims") ?? "4032x3024" {
        didSet { UserDefaults.standard.set(selectedPhotoDimensionsID, forKey: "photoFormatDims") }
    }
    /// "hevc" (HEIF) or "jpeg".
    @Published var selectedPhotoCodecID: String = UserDefaults.standard.string(forKey: "photoCodec") ?? "hevc" {
        didSet { UserDefaults.standard.set(selectedPhotoCodecID, forKey: "photoCodec") }
    }

    /// Video format label for the top bar (video family only). Reads
    /// from the selected format — never a hardcoded string.
    var formatLabel: String {
        switch mode {
        case .video: return resolvedVideoFormat().label
        case .sloMo: return resolvedSloMoFormat().label
        case .cinematic: return resolvedCinematicFormat().label
        default: return ""
        }
    }

    /// Current zoom as shown on the pills and dial
    /// ("0.5x", "1x", "2x", "2.5x", "3x", "5x", "3.1x", ...).
    var zoomFactorString: String { Self.zoomLabel(for: zoomFactor) }

    static func zoomLabel(for factor: Double) -> String {
        for pill in [0.5, 1.0, 2.0, 2.5, 3.0, 4.0, 5.0, 8.0] {
            if abs(factor - pill) < 0.01 {
                if pill == 0.5 { return "0.5×" }
                if pill.truncatingRemainder(dividingBy: 1) == 0 { return "\(Int(pill))×" }
                return String(format: "%.1f×", pill)
            }
        }
        if factor < 10 { return String(format: "%.1f×", factor) }
        return "\(Int(factor))×"
    }

    var recordingTimeString: String {
        let total = Int(recordingElapsed)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    // MARK: - Geometry (measured from the real Camera app, 390x844 pt)

    /// True when the viewfinder is a 16:9 box (top bar 78 pt, preview
    /// ends at 771 pt on a 390x844 screen) with the mode selector and
    /// shutter floating over its lower part and the bottom ~73 pt pure
    /// black — measured from the real Camera app. NOT full-bleed to
    /// the screen bottom. Video family, Pano and Spatial are 16:9;
    /// Photo is a box except 16:9 (16:9 like Video); Portrait is
    /// always a 4:3 box; Photo 1:1 is a square box.
    var isFullBleedMode: Bool {
        switch mode {
        case .video, .sloMo, .cinematic, .timeLapse, .pano, .spatial:
            return true
        case .photo:
            return aspectRatio == "16:9"
        case .portrait:
            return false
        }
    }

    /// Height of the black top bar: 114 pt for the 4:3 box modes,
    /// 78 pt for the 16:9 modes. When the controls open in a
    /// box mode the preview shifts up ~18 pt (and a further ~35 pt
    /// while the customize pad is open, so the pad fits the bottom
    /// black area).
    func topBarHeight(for size: CGSize) -> CGFloat {
        let scale = size.height / 844
        var top: CGFloat = (isFullBleedMode ? 78 : 114) * scale
        if !isFullBleedMode {
            if controlsExpanded { top -= 18 * scale }
            if customizePadOpen { top -= 35 * scale }
        }
        return max(top, 0)
    }

    /// Height of the viewfinder: a 16:9 box (width*16/9) in the 16:9
    /// modes — the preview ends at 771 pt on a 390x844 screen and does
    /// NOT run to the screen bottom; the aspect box in box modes
    /// (4:3 = width*4/3, 1:1 = width).
    func previewHeight(for size: CGSize) -> CGFloat {
        if isFullBleedMode { return size.width * 16 / 9 }
        if mode == .photo && aspectRatio == "1:1" { return size.width }
        return size.width * 4 / 3
    }

    /// The viewfinder rect, top-anchored (never vertically centered).
    func previewRect(in size: CGSize) -> CGRect {
        let top = topBarHeight(for: size)
        return CGRect(x: 0, y: top, width: size.width, height: previewHeight(for: size))
    }

    // MARK: - Action Mode

    /// Action Mode (running-man) on/off. Only in Video mode; when on,
    /// stabilization is cinematicExtended and the format caps at 2.8K.
    @Published var actionModeOn = false
    /// True when the current device/format supports Action Mode
    /// (iPhone 14+, except 16e — decided by capability, not by model).
    @Published var actionModeSupported = false

    func setActionMode(_ on: Bool) {
        guard on == false || actionModeSupported else { return }
        actionModeOn = on
        if on {
            // Cap the video format at 2.8K (or the highest the device
            // offers under it) — a 4K selection cannot stay.
            let choices = videoFormatChoices(for: .video)
            if !choices.contains(where: { $0.id == selectedVideoFormatID }) {
                if let cap = choices.max(by: { ($0.width, $0.fps) < ($1.width, $1.fps) }) {
                    selectedVideoFormatID = cap.id
                }
            }
        }
        applyModeFormat()
    }

    private func updateActionModeSupport() {
        guard let device = videoInput?.device else {
            actionModeSupported = false
            return
        }
        actionModeSupported = device.activeFormat.isVideoStabilizationModeSupported(.cinematicExtended)
    }

    // MARK: - Tap-to-focus / AE-AF Lock

    /// Focus point in unit coordinates of the preview view (0...1).
    @Published var focusPoint: CGPoint?
    @Published var focusBoxVisible = false
    @Published var aeafLocked = false
    private var focusBoxGeneration = 0

    /// Tap the viewfinder: focus + expose on that subject (yellow box
    /// + sun icon; drag the sun vertically to change exposure).
    func focus(at unitPoint: CGPoint) {
        guard let device = videoInput?.device else { return }
        // The sensor is landscape; in portrait the device point is
        // (y, 1 - x) — the standard AVCam conversion.
        let devicePoint = CGPoint(x: unitPoint.y, y: 1 - unitPoint.x)
        do {
            try device.lockForConfiguration()
            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = devicePoint
            }
            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = devicePoint
            }
            if device.isFocusModeSupported(.autoFocus) {
                device.focusMode = .autoFocus
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            device.unlockForConfiguration()
        } catch {
            // Focus unsupported — state still updates.
        }
        focusPoint = unitPoint
        aeafLocked = false
        focusBoxVisible = true
        scheduleFocusBoxHide()
    }

    /// Long-press the viewfinder: lock focus + exposure where the
    /// focus box is (on-screen "AE/AF LOCK" until released by tapping
    /// elsewhere).
    func lockFocusAndExposure() {
        guard let device = videoInput?.device else { return }
        let point = focusPoint ?? CGPoint(x: 0.5, y: 0.5)
        let devicePoint = CGPoint(x: point.y, y: 1 - point.x)
        do {
            try device.lockForConfiguration()
            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = devicePoint
            }
            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = devicePoint
            }
            if device.isFocusModeSupported(.locked) {
                device.focusMode = .locked
            }
            if device.isExposureModeSupported(.locked) {
                device.exposureMode = .locked
            }
            device.unlockForConfiguration()
        } catch {
            // Lock unsupported — state still updates.
        }
        focusPoint = point
        aeafLocked = true
        focusBoxVisible = true
    }

    /// Tap elsewhere after a lock: back to continuous focus/exposure.
    func unlockFocusAndExposure() {
        guard let device = videoInput?.device else { return }
        do {
            try device.lockForConfiguration()
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            device.unlockForConfiguration()
        } catch {
            // Unlock unsupported — state still updates.
        }
        aeafLocked = false
        focusBoxVisible = false
    }

    private func scheduleFocusBoxHide() {
        focusBoxGeneration += 1
        let generation = focusBoxGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, self.focusBoxGeneration == generation, !self.aeafLocked else { return }
            self.focusBoxVisible = false
        }
    }

    // MARK: - Timer countdown

    @Published var countdownRemaining = 0
    @Published var countdownActive = false
    private var countdownTimer: Timer?

    /// Shutter with a timer: count down in the viewfinder, then take
    /// the photo. Without a timer the photo is taken immediately.
    func capturePhoto() {
        if timerSeconds > 0 && !countdownActive {
            countdownRemaining = timerSeconds
            countdownActive = true
            countdownTimer?.invalidate()
            countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                guard let self else { return }
                if self.countdownRemaining > 1 {
                    self.countdownRemaining -= 1
                } else {
                    self.countdownTimer?.invalidate()
                    self.countdownTimer = nil
                    self.countdownActive = false
                    self.capturePhotoNow()
                }
            }
            return
        }
        capturePhotoNow()
    }

    /// The actual capture: a still photo through AVCapturePhotoOutput,
    /// saved to Photos (with the selected Photographic Style baked
    /// into the file, not only the preview). The shutter flash pulses
    /// with every capture.
    func capturePhotoNow() {
        capturePulse += 1
        guard let photoOutput else { return }
        // Snapshot the capture context on the main thread — the photo
        // delegate runs on an arbitrary queue and must never read
        // @Published state.
        captureContextLock.lock()
        _captureContext = CaptureContext(style: styleParams, isFrontCamera: isFrontCamera)
        captureContextLock.unlock()
        // Still photos only — never set livePhotoMovieFileURL (see
        // the Live Photo note at the top of this class: it throws
        // on the shutter).
        let settings: AVCapturePhotoSettings
        if selectedPhotoCodecID == "hevc" && photoOutput.availablePhotoCodecTypes.contains(.hevc) {
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
        } else {
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        }
        // Flash: apply the selected mode to this capture, guarded by
        // what the current device actually supports. (The flash used
        // to be UI-only state — the setting was never handed to the
        // photo output, so the flash never fired.)
        if let device = videoInput?.device, device.isFlashAvailable,
           photoOutput.supportedFlashModes.contains(flashMode.avCaptureMode) {
            settings.flashMode = flashMode.avCaptureMode
        }
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    /// Incremented on every capture so the view can play the shutter
    /// flash (and, in Phase 2, the capture itself).
    @Published var capturePulse = 0

    // MARK: - Macro

    /// True while the camera is actually in macro mode (flower icon).
    @Published var macroActive = false
    private weak var macroObservedDevice: AVCaptureDevice?

    /// Enable automatic macro switching on the given device and watch
    /// its live macro state. There is NO public API to enable or
    /// disable automatic macro switching (the Auto Macro toggle lives
    /// in the system Camera app / Settings, not in AVFoundation) —
    /// the virtual device switches to the ultra-wide lens for macro
    /// on its own. So this only OBSERVES the live macro state,
    /// guarded so the flower icon appears only when the device
    /// actually reports it (never faked).
    private func setupMacro(for device: AVCaptureDevice) {
        if let old = macroObservedDevice {
            old.removeObserver(self, forKeyPath: "isMacroMode")
            macroObservedDevice = nil
        }
        macroActive = false
        guard device.responds(to: NSSelectorFromString("isMacroMode")) else { return }
        device.addObserver(self, forKeyPath: "isMacroMode", options: [.new], context: nil)
        macroObservedDevice = device
    }

    override func observeValue(
        forKeyPath keyPath: String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        if keyPath == "isMacroMode" {
            let active = (change?[.newKey] as? Bool) ?? false
            DispatchQueue.main.async { self.macroActive = active }
        } else {
            super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
        }
    }

    // Capture session (live preview + photo/video capture)
    let session = AVCaptureSession()
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var recordingTimer: Timer?
    private let sessionQueue = DispatchQueue(label: "com.adnan120hz.camera.session")

    /// Photo output for still capture and movie output for video
    /// recording. Both live in the same session as the filtered
    /// preview.
    private(set) var photoOutput: AVCapturePhotoOutput?
    private(set) var movieFileOutput: AVCaptureMovieFileOutput?

    /// Last photo/video thumbnail (bottom-left), fetched from Photos.
    @Published var lastPhotoThumbnail: UIImage?

    /// The capture context snapshotted on the main thread at shutter
    /// time (style params + camera side) — the photo delegate runs
    /// on an arbitrary queue and must never read @Published state.
    private struct CaptureContext {
        var style: StyleFilterParams
        var isFrontCamera: Bool
    }
    private let captureContextLock = NSLock()
    private var _captureContext = CaptureContext(style: .identity, isFrontCamera: false)
    private var photoAuthorizationRequested = false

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
    /// Also asks for Photos add-only access once, so captures can be
    /// saved to the library.
    func start() {
        requestPhotoAuthorizationIfNeeded()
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
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            if self.videoInput == nil {
                let position: AVCaptureDevice.Position = self.isFrontCamera ? .front : .back
                let device = position == .back
                    ? self.backInputDevice
                    : AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
                if let device,
                   let input = try? AVCaptureDeviceInput(device: device),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                    self.videoInput = input
                    self.setupMacro(for: device)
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
            // Photo output (still capture) + movie output (video
            // recording). Both coexist with the filtered preview.
            if self.photoOutput == nil {
                let output = AVCapturePhotoOutput()
                output.isHighResolutionCaptureEnabled = true
                if self.session.canAddOutput(output) {
                    self.session.addOutput(output)
                    self.photoOutput = output
                }
            }
            if self.movieFileOutput == nil {
                let output = AVCaptureMovieFileOutput()
                if self.session.canAddOutput(output) {
                    self.session.addOutput(output)
                    self.movieFileOutput = output
                }
            }
            // Audio input (video sound). If the mic is denied the
            // input simply isn't added and videos record silently.
            if self.audioInput == nil,
               let audioDevice = AVCaptureDevice.default(for: .audio),
               let audioInput = try? AVCaptureDeviceInput(device: audioDevice),
               self.session.canAddInput(audioInput) {
                self.session.addInput(audioInput)
                self.audioInput = audioInput
            }
            self.session.commitConfiguration()
            self.session.startRunning()
            // The session is up: apply the mode's real format and the
            // zoom pills for this device. (On the main thread — the
            // format snapshot reads @Published state, which the
            // session queue must never touch.)
            DispatchQueue.main.async {
                self.backZoomPillsCache = self.computeBackZoomPills()
                self.recomputeZoomPills()
                self.updateActionModeSupport()
                self.updateFlashAvailability()
                self.applyModeFormat()
                self.refreshLastPhotoThumbnail()
            }
        }
    }

    func stop() {
        setTorch(false)
        if isRecording {
            movieFileOutput?.stopRecording()
            isRecording = false
        }
        recordingTimer?.invalidate()
        recordingTimer = nil
        countdownTimer?.invalidate()
        countdownTimer = nil
        if session.isRunning {
            sessionQueue.async { [weak self] in
                self?.session.stopRunning()
            }
        }
    }

    // MARK: - Format resolution (device capability, never hardcoded)

    /// The back camera's input device: the best virtual device
    /// available (triple > dual-wide > dual > wide), so iOS switches
    /// physical lenses itself at the switch-over zoom factors.
    private var backInputDevice: AVCaptureDevice? {
        AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInDualCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }

    /// Video format candidates for a mode, filtered by what the
    /// current video device actually supports (matching frame
    /// dimensions + a frame-rate range that covers the fps, and a
    /// session preset the session accepts).
    func videoFormatChoices(for mode: CameraMode) -> [VideoFormatChoice] {
        guard let device = videoInput?.device else { return [] }
        let candidates: [VideoFormatChoice]
        switch mode {
        case .sloMo:
            candidates = Self.sloMoCandidates
        case .cinematic:
            candidates = Self.cinematicCandidates
        case .video:
            candidates = Self.videoCandidates
        default:
            return []
        }
        var out: [VideoFormatChoice] = []
        for choice in candidates {
            // Action Mode caps the format at 2.8K — 4K is not offered.
            if mode == .video && actionModeOn && choice.width > 2816 { continue }
            guard session.canSetSessionPreset(choice.preset) else { continue }
            let supported = device.formats.contains { format in
                let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                return dims.width == Int32(choice.width)
                    && dims.height == Int32(choice.height)
                    && format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= Float64(choice.fps) }
            }
            if supported { out.append(choice) }
        }
        // Action Mode's 2.8K entry: a device format around 2816x1584,
        // selected through .inputPriority (no session preset for it).
        if mode == .video && actionModeOn {
            let has2K8 = device.formats.contains { format in
                let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                return dims.width >= 2700 && dims.width <= 2900
                    && dims.height == dims.width * 9 / 16
                    && format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 60 }
            }
            if has2K8 {
                out.append(VideoFormatChoice(id: "2k8-60", label: "2.8K · 60", preset: .inputPriority, fps: 60, width: 2816, height: 1584))
            }
        }
        return out.sorted { ($0.width, $0.fps) < ($1.width, $1.fps) }
    }

    /// The selected video format, falling back to the best the device
    /// offers when the saved one is not supported (e.g. after a
    /// camera switch to the front camera). Before the session starts
    /// the saved selection itself is the label — never a different
    /// hardcoded fallback.
    func resolvedVideoFormat() -> VideoFormatChoice {
        let choices = videoFormatChoices(for: .video)
        if let match = choices.first(where: { $0.id == selectedVideoFormatID }) { return match }
        if choices.isEmpty, let saved = Self.videoCandidates.first(where: { $0.id == selectedVideoFormatID }) {
            return saved
        }
        return choices.max(by: { ($0.width, $0.fps) < ($1.width, $1.fps) })
            ?? Self.videoCandidates.first(where: { $0.id == "hd30" })!
    }

    func resolvedSloMoFormat() -> VideoFormatChoice {
        let choices = videoFormatChoices(for: .sloMo)
        if let match = choices.first(where: { $0.id == selectedSloMoFormatID }) { return match }
        if choices.isEmpty, let saved = Self.sloMoCandidates.first(where: { $0.id == selectedSloMoFormatID }) {
            return saved
        }
        return choices.max(by: { $0.fps < $1.fps })
            ?? Self.sloMoCandidates.first(where: { $0.id == "hd240" })!
    }

    func resolvedCinematicFormat() -> VideoFormatChoice {
        let choices = videoFormatChoices(for: .cinematic)
        if let match = choices.first(where: { $0.id == selectedCinematicFormatID }) { return match }
        if choices.isEmpty, let saved = Self.cinematicCandidates.first(where: { $0.id == selectedCinematicFormatID }) {
            return saved
        }
        return choices.first
            ?? Self.cinematicCandidates.first(where: { $0.id == "4k30" })!
    }

    /// All video format candidates (unfiltered — the device filter in
    /// videoFormatChoices decides which are actually offered).
    private static let videoCandidates: [VideoFormatChoice] = [
        VideoFormatChoice(id: "720p30", label: "720p · 30", preset: .hd1280x720, fps: 30, width: 1280, height: 720),
        VideoFormatChoice(id: "hd30", label: "HD · 30", preset: .hd1920x1080, fps: 30, width: 1920, height: 1080),
        VideoFormatChoice(id: "hd60", label: "HD · 60", preset: .hd1920x1080, fps: 60, width: 1920, height: 1080),
        VideoFormatChoice(id: "hd120", label: "HD · 120", preset: .hd1920x1080, fps: 120, width: 1920, height: 1080),
        VideoFormatChoice(id: "hd240", label: "HD · 240", preset: .hd1920x1080, fps: 240, width: 1920, height: 1080),
        VideoFormatChoice(id: "4k24", label: "4K · 24", preset: .hd4K3840x2160, fps: 24, width: 3840, height: 2160),
        VideoFormatChoice(id: "4k25", label: "4K · 25", preset: .hd4K3840x2160, fps: 25, width: 3840, height: 2160),
        VideoFormatChoice(id: "4k30", label: "4K · 30", preset: .hd4K3840x2160, fps: 30, width: 3840, height: 2160),
        VideoFormatChoice(id: "4k60", label: "4K · 60", preset: .hd4K3840x2160, fps: 60, width: 3840, height: 2160),
        VideoFormatChoice(id: "4k120", label: "4K · 120", preset: .hd4K3840x2160, fps: 120, width: 3840, height: 2160),
    ]

    private static let sloMoCandidates: [VideoFormatChoice] = [
        VideoFormatChoice(id: "hd120", label: "HD · 120", preset: .hd1920x1080, fps: 120, width: 1920, height: 1080),
        VideoFormatChoice(id: "hd240", label: "HD · 240", preset: .hd1920x1080, fps: 240, width: 1920, height: 1080),
    ]

    private static let cinematicCandidates: [VideoFormatChoice] = [
        VideoFormatChoice(id: "4k30", label: "4K · 30", preset: .hd4K3840x2160, fps: 30, width: 3840, height: 2160),
        VideoFormatChoice(id: "hd30", label: "HD · 30", preset: .hd1920x1080, fps: 30, width: 1920, height: 1080),
    ]

    /// Photo sizes the back wide camera actually supports (12 MP on
    /// iPhone 14, 12/24/48 MP on the 15/16 Pro wide camera).
    func photoFormatChoices() -> [PhotoFormatChoice] {
        guard let wide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else { return [] }
        var dims: [CMVideoDimensions] = []
        for format in wide.formats {
            for d in format.supportedMaxPhotoDimensions {
                if !dims.contains(where: { $0.width == d.width && $0.height == d.height }) {
                    dims.append(d)
                }
            }
        }
        dims.sort { $0.width * $0.height > $1.width * $1.height }
        return dims.map { d in
            let mp = Int(round(Double(d.width * d.height) / 1_000_000))
            return PhotoFormatChoice(id: "\(d.width)x\(d.height)", label: "\(mp) MP", dimensions: d)
        }
    }

    /// The selected photo size, falling back to the largest the device
    /// offers when the saved one is not supported.
    func resolvedPhotoFormat() -> PhotoFormatChoice? {
        let choices = photoFormatChoices()
        if let match = choices.first(where: { $0.id == selectedPhotoDimensionsID }) { return match }
        return choices.first
    }

    func setVideoFormat(_ choice: VideoFormatChoice, for mode: CameraMode) {
        switch mode {
        case .video: selectedVideoFormatID = choice.id
        case .sloMo: selectedSloMoFormatID = choice.id
        case .cinematic: selectedCinematicFormatID = choice.id
        default: return
        }
        applyModeFormat()
    }

    func setPhotoFormat(_ choice: PhotoFormatChoice) {
        selectedPhotoDimensionsID = choice.id
        applyModeFormat()
    }

    func setPhotoCodec(hevc: Bool) {
        selectedPhotoCodecID = hevc ? "hevc" : "jpeg"
    }

    /// Reconfigure the session for the current mode + selected
    /// formats. The format state is snapshotted here on the MAIN
    /// thread first — the session queue (which does the
    /// begin/commitConfiguration) must never read @Published state.
    /// Photo/Portrait use the .photo preset (full sensor resolution
    /// for capture; the preview renders at drawable size, so the
    /// extra pixels cost sampling, not a full-res filter pass).
    /// Video modes use the selected format's preset + active format +
    /// frame durations. Time-Lapse / Pano / Spatial record 1080p30.
    func applyModeFormat() {
        let mode = self.mode
        let videoFormat = self.resolvedVideoFormat()
        let sloMoFormat = self.resolvedSloMoFormat()
        let cinematicFormat = self.resolvedCinematicFormat()
        let photoDims = self.resolvedPhotoFormat()?.dimensions
        let actionMode = self.actionModeOn
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoInput?.device else { return }
            self.session.beginConfiguration()
            defer { self.session.commitConfiguration() }
            switch mode {
            case .photo, .portrait:
                self.session.sessionPreset = .photo
                if let dims = photoDims {
                    self.photoOutput?.maxPhotoDimensions = dims
                }
            case .video:
                self.applyVideoFormatChoice(videoFormat, device: device, actionMode: actionMode, mode: mode)
            case .sloMo:
                self.applyVideoFormatChoice(sloMoFormat, device: device, actionMode: false, mode: mode)
            case .cinematic:
                self.applyVideoFormatChoice(cinematicFormat, device: device, actionMode: false, mode: mode)
            case .timeLapse, .pano, .spatial:
                self.applyVideoFormatChoice(
                    VideoFormatChoice(id: "hd30", label: "HD · 30", preset: .hd1920x1080, fps: 30, width: 1920, height: 1080),
                    device: device, actionMode: false, mode: mode
                )
            }
        }
    }

    /// Apply one video format choice: session preset first, then the
    /// matching device format + frame durations + stabilization.
    /// (Setting the preset first keeps the active format compatible
    /// with it; .inputPriority leaves the format authoritative, which
    /// is how the 2.8K Action Mode format is selected.)
    private func applyVideoFormatChoice(
        _ choice: VideoFormatChoice,
        device: AVCaptureDevice,
        actionMode: Bool,
        mode: CameraMode
    ) {
        if choice.preset != .inputPriority {
            session.sessionPreset = choice.preset
        } else {
            session.sessionPreset = .inputPriority
        }
        let format = device.formats.first { fmt in
            let dims = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
            if choice.width == 2816 {
                return dims.width >= 2700 && dims.width <= 2900
                    && fmt.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= Float64(choice.fps) }
            }
            return dims.width == Int32(choice.width)
                && dims.height == Int32(choice.height)
                && fmt.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= Float64(choice.fps) }
        }
        guard let format else { return }
        do {
            try device.lockForConfiguration()
            device.activeFormat = format
            let duration = CMTime(value: 1, timescale: CMTimeScale(choice.fps))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            if actionMode && mode == .video && format.isVideoStabilizationModeSupported(.cinematicExtended) {
                setStabilizationMode(.cinematicExtended, supportedBy: format)
            } else if format.isVideoStabilizationModeSupported(.auto) {
                setStabilizationMode(.auto, supportedBy: format)
            }
            device.unlockForConfiguration()
        } catch {
            // Format switch unsupported — the preset still applies.
        }
    }

    /// Set the stabilization mode on the preview + recording
    /// connections. Stabilization lives on AVCaptureConnection, not
    /// on the device — setting it on the device does not compile.
    private func setStabilizationMode(
        _ mode: AVCaptureVideoStabilizationMode,
        supportedBy format: AVCaptureDevice.Format
    ) {
        guard format.isVideoStabilizationModeSupported(mode) else { return }
        if let connection = videoOutput?.connection(with: .video) {
            connection.preferredVideoStabilizationMode = mode
        }
        if let connection = movieFileOutput?.connection(with: .video) {
            connection.preferredVideoStabilizationMode = mode
        }
    }

    // MARK: Mode / zoom / camera

    func setMode(_ newMode: CameraMode) {
        if isRecording {
            toggleRecording()
        }
        // The video light belongs to the mode it was turned on in —
        // never carry it into another mode.
        setTorch(false)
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
        publishFilterSnapshot() // styles are photo/portrait only
        applyModeFormat()
        recomputeZoomPills()
        updateActionModeSupport()
    }

    /// Zoom pills for the back camera, from the device's real lenses:
    /// 0.5x when an ultra-wide lens exists, 1x, then one pill per
    /// telephoto switch-over factor (2x / 2.5x / 3x / 5x ...), plus a
    /// 2x pill on a 48MP Main sensor (a centre crop, not a lens).
    /// A single wide camera with a 48MP sensor (iPhone 16e) gets a
    /// 2x sensor-crop pill. No hardcoded model list.
    ///
    /// Two traps, both fixed here:
    /// - virtualDeviceSwitchOverVideoZoomFactors on a 12MP dual-wide
    ///   device ALSO reports 2.0 (a digital-zoom switch-over), which
    ///   is not a lens — the real Camera app shows no 2x pill on
    ///   iPhone 14 (0.5x, 1x only). So switch-over factors above 1x
    ///   count only when a real telephoto lens exists.
    /// - The 2x sensor-crop pill is a 48MP-sensor feature, not a
    ///   single-camera feature: iPhone 15/16 non-Pro (dual, 48MP)
    ///   and 14 Pro and later Pro (triple, 48MP) show it too, while
    ///   12MP phones never do.
    private var backZoomPillsCache: [Double] = [0.5, 1.0]

    private func computeBackZoomPills() -> [Double] {
        let types: [AVCaptureDevice.DeviceType] = [
            .builtInTripleCamera, .builtInDualCamera, .builtInDualWideCamera,
            .builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera,
        ]
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: types, mediaType: .video, position: .back
        )
        let devices = discovery.devices
        let hasUltraWide = devices.contains { $0.deviceType == .builtInUltraWideCamera }
            || devices.contains { $0.deviceType == .builtInTripleCamera || $0.deviceType == .builtInDualWideCamera }
        // A triple camera always carries a telephoto lens; otherwise
        // look for a standalone telephoto device.
        let hasTelephoto = devices.contains { $0.deviceType == .builtInTripleCamera }
            || devices.contains { $0.deviceType == .builtInTelephotoCamera }
        var pills: [Double] = []
        if hasUltraWide { pills.append(0.5) }
        pills.append(1.0)
        // Optical telephoto pills — only when a real telephoto lens
        // exists (its switch-over factors are the lens factors).
        if hasTelephoto, let input = backInputDevice {
            for factor in input.virtualDeviceSwitchOverVideoZoomFactors {
                let value = factor.doubleValue
                if value > 1.0, !pills.contains(where: { abs($0 - value) < 0.01 }) {
                    pills.append(value)
                }
            }
        }
        // 2x sensor-crop pill — only on a 48MP Main sensor (any of
        // the wide camera's formats reporting a >= 7000 px wide max
        // photo dimension). 12MP Main tops out at 4032 px wide.
        if let wide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
           wide.formats.contains(where: {
               $0.supportedMaxPhotoDimensions.contains(where: { $0.width >= 7000 })
           }),
           !pills.contains(where: { abs($0 - 2.0) < 0.01 }) {
            pills.append(2.0)
        }
        return pills.sorted()
    }

    /// Recompute the pill row for the current camera + mode. Portrait
    /// has no 0.5x pill; Pano is 1x only; the front camera is 1x only.
    func recomputeZoomPills() {
        guard let device = videoInput?.device else { return }
        if isFrontCamera {
            zoomPills = [1.0]
            minZoomFactor = 1.0
            maxZoomFactor = Double(device.maxAvailableVideoZoomFactor)
        } else {
            var pills = backZoomPillsCache
            if mode == .portrait {
                pills = pills.filter { $0 >= 1.0 }
            } else if mode == .pano {
                pills = [1.0]
            }
            zoomPills = pills
            minZoomFactor = backZoomPillsCache.first ?? 1.0
            maxZoomFactor = Double(device.maxAvailableVideoZoomFactor)
        }
        zoomFactor = min(max(zoomFactor, minZoomFactor), maxZoomFactor)
        applyZoom()
    }

    /// Continuous zoom, clamped to the current device's real range.
    /// The radial dial appears only on long-press of a pill — setting
    /// the zoom never shows it by itself.
    func setZoomFactor(_ factor: Double) {
        zoomFactor = min(max(factor, minZoomFactor), maxZoomFactor)
        applyZoom()
    }

    /// Tap a zoom pill: jump to that factor (the virtual device
    /// switches physical lenses itself at the switch-over factors).
    func selectZoomPill(_ factor: Double) {
        setZoomFactor(factor)
    }

    /// Show the zoom dial (long-press on a pill), hiding it 1.2 s
    /// after the last adjustment.
    func pokeZoomDial() {
        showZoomDial = true
        zoomDialGeneration += 1
        let generation = zoomDialGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.zoomDialGeneration == generation else { return }
            self.showZoomDial = false
        }
    }

    func hideZoomDial() {
        zoomDialGeneration += 1
        showZoomDial = false
    }

    private func applyZoom() {
        guard let device = videoInput?.device else { return }
        do {
            try device.lockForConfiguration()
            device.videoZoomFactor = min(
                max(CGFloat(zoomFactor), device.minAvailableVideoZoomFactor),
                device.maxAvailableVideoZoomFactor
            )
            device.unlockForConfiguration()
        } catch {
            // Zoom unsupported on this device — state still updates.
        }
    }

    /// Apply the exposure slider / sun drag to the device (exposure
    /// target bias, -2...2 EV).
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
        // Never flip mid-recording: swapping the input while the
        // movie output is recording corrupts the recording.
        guard !isRecording else { return }
        // The torch lives on the old device — turn it off before the
        // swap (the new device starts with the light off).
        setTorch(false)
        isFrontCamera.toggle()
        guard let currentInput = videoInput else { return }
        let newPosition: AVCaptureDevice.Position = isFrontCamera ? .front : .back
        let device = newPosition == .back
            ? backInputDevice
            : AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        guard let device,
              let newInput = try? AVCaptureDeviceInput(device: device) else {
            isFrontCamera.toggle()
            return
        }
        focusPoint = nil
        focusBoxVisible = false
        aeafLocked = false
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.removeInput(currentInput)
            if self.session.canAddInput(newInput) {
                self.session.addInput(newInput)
                self.videoInput = newInput
                self.setupMacro(for: device)
            } else {
                self.session.addInput(currentInput)
                DispatchQueue.main.async { self.isFrontCamera.toggle() }
            }
            // Keep the filtered preview mirrored for the front camera.
            if let connection = self.videoOutput?.connection(with: .video),
               connection.isVideoMirroringSupported {
                connection.isVideoMirrored = self.isFrontCamera
            }
            self.session.commitConfiguration()
            // Re-apply the mode's format + zoom pills on the main
            // thread (the format snapshot reads @Published state).
            DispatchQueue.main.async {
                self.applyModeFormat()
                self.recomputeZoomPills()
                self.updateActionModeSupport()
                self.updateFlashAvailability()
            }
        }
    }

    // MARK: Recording (AVCaptureMovieFileOutput, saved to Photos)

    /// Start/stop video recording. The red shutter shows the stop
    /// square while recording; the timer counts in the top bar.
    /// Time-Lapse records real-time video here (true interval capture
    /// is not implemented — see the report).
    func toggleRecording() {
        if isRecording {
            movieFileOutput?.stopRecording()
            isRecording = false
            recordingTimer?.invalidate()
            recordingTimer = nil
            // The video light goes off with the recording.
            setTorch(false)
            return
        }
        guard let movieOutput = movieFileOutput else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("video-\(UUID().uuidString).mov")
        movieOutput.startRecording(to: url, recordingDelegate: self)
        isRecording = true
        recordingElapsed = 0
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.recordingElapsed += 1
        }
    }

    // MARK: Control cycling

    /// Flash button: in the photo family it cycles Auto -> On -> Off
    /// (applied to the next photo capture); in the video family it is
    /// the video light — it toggles the device torch. flashMode tracks
    /// the torch so the button icon follows it.
    func cycleFlash() {
        if mode.isVideoFamily {
            let on = !torchOn
            setTorch(on)
            flashMode = on ? .on : .off
        } else {
            flashMode = flashMode.next()
        }
    }

    /// Video light: the device torch, on/off. Guarded by capability;
    /// a failed set leaves torchOn false (never faked). Turning the
    /// torch off is also safe when it was never on.
    func setTorch(_ on: Bool) {
        guard let device = videoInput?.device, device.isTorchAvailable else {
            torchOn = false
            return
        }
        do {
            try device.lockForConfiguration()
            if on {
                try device.setTorchModeOn(level: 1.0)
            } else {
                device.torchMode = .off
            }
            device.unlockForConfiguration()
            torchOn = on
        } catch {
            torchOn = false
        }
    }

    /// Refresh flash/torch availability for the current video device
    /// (call on the main thread after the input changes).
    private func updateFlashAvailability() {
        guard let device = videoInput?.device else {
            flashAvailable = false
            torchAvailable = false
            return
        }
        flashAvailable = device.isFlashAvailable
        torchAvailable = device.isTorchAvailable
    }

    func setAspectRatio(_ ratio: String) {
        aspectRatio = ratio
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

// MARK: - Photo capture delegate (AVCapturePhotoCaptureDelegate)

extension CameraManager: AVCapturePhotoCaptureDelegate {
    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        guard error == nil else { return }
        // The capture context snapshotted at shutter time — never
        // read @Published state on this (arbitrary) queue.
        captureContextLock.lock()
        let context = _captureContext
        captureContextLock.unlock()

        var photoData: Data?
        if context.style.isIdentity {
            // Unstyled: save the camera's own file data (full EXIF,
            // HEIF/JPEG as captured).
            photoData = photo.fileDataRepresentation()
        } else if let cg = photo.cgImageRepresentation() {
            // Styled: bake the same Core Image chain into the file.
            // (Re-rendered as JPEG — the preview filter is only a
            // preview; the file gets the same look.)
            let orientation: UIImage.Orientation = context.isFrontCamera ? .leftMirrored : .right
            let filtered = context.style.applied(to: CIImage(cgImage: cg))
            let ciContext = CIContext()
            if let outCG = ciContext.createCGImage(filtered, from: filtered.extent) {
                photoData = UIImage(cgImage: outCG, scale: 1, orientation: orientation)
                    .jpegData(compressionQuality: 0.92)
            }
            photoData = photoData ?? photo.fileDataRepresentation()
        } else {
            photoData = photo.fileDataRepresentation()
        }
        guard let data = photoData else { return }
        savePhotoToLibrary(data: data)
    }

    private func savePhotoToLibrary(data: Data) {
        guard photoLibraryAuthorized() else { return }
        PHPhotoLibrary.shared().performChanges({
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: data, options: nil)
        }) { [weak self] success, _ in
            if success { self?.refreshLastPhotoThumbnail() }
        }
    }
}

// MARK: - Video recording delegate (AVCaptureFileOutputRecordingDelegate)

extension CameraManager: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        DispatchQueue.main.async { [weak self] in
            self?.isRecording = false
            self?.recordingElapsed = 0
        }
        guard error == nil else {
            try? FileManager.default.removeItem(at: outputFileURL)
            return
        }
        saveVideoToLibrary(fileURL: outputFileURL)
    }

    private func saveVideoToLibrary(fileURL: URL) {
        guard photoLibraryAuthorized() else {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        PHPhotoLibrary.shared().performChanges({
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .video, fileURL: fileURL, options: nil)
        }) { [weak self] success, _ in
            try? FileManager.default.removeItem(at: fileURL)
            if success { self?.refreshLastPhotoThumbnail() }
        }
    }
}

// MARK: - Photos library (authorization + last-photo thumbnail)

extension CameraManager {
    /// Ask once for Photos add-only access (so captures can be saved).
    /// Main thread only.
    func requestPhotoAuthorizationIfNeeded() {
        guard !photoAuthorizationRequested else { return }
        photoAuthorizationRequested = true
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { _ in }
    }

    private func photoLibraryAuthorized() -> Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        return status == .authorized || status == .limited
    }

    /// Fetch the most recent photo/video from the library for the
    /// bottom-left thumbnail. Called once at launch and after every
    /// successful save.
    func refreshLastPhotoThumbnail() {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 1
        let assets = PHAsset.fetchAssets(with: options)
        guard let asset = assets.firstObject else {
            DispatchQueue.main.async { self.lastPhotoThumbnail = nil }
            return
        }
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 88, height: 88),
            contentMode: .aspectFill,
            options: nil
        ) { [weak self] image, _ in
            DispatchQueue.main.async { self?.lastPhotoThumbnail = image }
        }
    }
}
