import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Photos
import SwiftUI
import UIKit

@main
struct IOS18CameraApp: App {
    var body: some Scene {
        WindowGroup { CameraScreen() }
    }
}

private enum CaptureMode: String, CaseIterable {
    case cinematic = "CINEMATIC"
    case sloMo = "SLO-MO"
    case video = "VIDEO"
    case photo = "PHOTO"
    case portrait = "PORTRAIT"
    case pano = "PANO"

    var implemented: Bool { self == .photo || self == .video }
}

private struct CameraGrade {
    var style: String = "STANDARD"
    var tone: Double = 0
    var color: Double = 0
    var palette: Double = 1
    var ratio: CGFloat = 4.0 / 3.0
}

final class CameraModel: NSObject, ObservableObject {
    @Published var previewImage: UIImage?
    @Published var lastImage: UIImage?
    @Published var cameraReady = false
    @Published var message = "Allow camera access to start."
    @Published var isRecording = false
    @Published var isPaused = false
    @Published var isFrontCamera = false
    @Published var flashEnabled = false
    @Published var gridEnabled = false
    @Published var exposureBias: Float = 0
    @Published var tone: Double = 0
    @Published var color: Double = 0
    @Published var palette: Double = 100
    @Published var style = "STANDARD"
    @Published var ratioLabel = "4:3"
    @Published var timerSeconds = 0
    @Published var stabilizationEnabled = true
    @Published var lastCaptureDate: Date?
    @Published var zoomFactor: CGFloat = 1

    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "camera.session.queue")
    private let frameQueue = DispatchQueue(label: "camera.preview.queue", qos: .userInitiated)
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let imageContext = CIContext(options: [.useSoftwareRenderer: false])
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var captureGradeByID: [Int64: CameraGrade] = [:]
    private var currentGrade = CameraGrade()
    private let gradeLock = NSLock()
    private var latestFrameTime = Date.distantPast
    private var recordingURL: URL?
    private var recordingStartDate: Date?

    override init() {
        super.init()
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        videoOutput.setSampleBufferDelegate(self, queue: frameQueue)
    }

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            prepareSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                if granted { self.prepareSession() }
                else { DispatchQueue.main.async { self.message = "Camera access is off. Enable it in Settings to use the viewfinder." } }
            }
        default:
            message = "Camera access is off. Enable it in Settings to use the viewfinder."
        }
    }

    private func prepareSession() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.session.isRunning { self.configureAndStart() }
        }
    }

    private func configureAndStart() {
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else {
            session.commitConfiguration()
            DispatchQueue.main.async { self.message = "No compatible camera was found." }
            return
        }
        session.addInput(input)
        videoInput = input
        addOutput(photoOutput)
        addOutput(movieOutput)
        addOutput(videoOutput)
        setPortraitConnection(photoOutput.connection(with: .video))
        setPortraitConnection(movieOutput.connection(with: .video))
        setPortraitConnection(videoOutput.connection(with: .video))
        DispatchQueue.main.async {
            self.cameraReady = true
            self.message = ""
        }
        session.commitConfiguration()
        session.startRunning()
    }

    private func addOutput(_ output: AVCaptureOutput) {
        if session.canAddOutput(output) { session.addOutput(output) }
    }

    private func setPortraitConnection(_ connection: AVCaptureConnection?) {
        guard let connection, connection.isVideoOrientationSupported else { return }
        connection.videoOrientation = .portrait
    }

    func switchCamera() {
        guard !isRecording else { return }
        sessionQueue.async { [weak self] in
            guard let self, let oldInput = self.videoInput else { return }
            let nextPosition: AVCaptureDevice.Position = oldInput.device.position == .back ? .front : .back
            let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: nextPosition)
            guard let device = discovery.devices.first, let newInput = try? AVCaptureDeviceInput(device: device) else { return }
            self.session.beginConfiguration()
            self.session.removeInput(oldInput)
            if self.session.canAddInput(newInput) {
                self.session.addInput(newInput)
                self.videoInput = newInput
                DispatchQueue.main.async { self.isFrontCamera = nextPosition == .front }
            } else {
                self.session.addInput(oldInput)
            }
            self.session.commitConfiguration()
        }
    }

    func setStyle(_ name: String) { style = name; updateGrade() }
    func setTone(_ value: Double) { tone = value; updateGrade() }
    func setColor(_ value: Double) { color = value; updateGrade() }
    func setPalette(_ value: Double) { palette = value; updateGrade() }

    private func updateGrade() {
        gradeLock.lock()
        currentGrade.style = style
        currentGrade.tone = tone
        currentGrade.color = color
        currentGrade.palette = palette / 100.0
        currentGrade.ratio = ratioLabel == "1:1" ? 1 : (ratioLabel == "16:9" ? 16.0 / 9.0 : 4.0 / 3.0)
        gradeLock.unlock()
    }

    func cycleRatio() {
        switch ratioLabel {
        case "4:3": ratioLabel = "16:9"
        case "16:9": ratioLabel = "1:1"
        default: ratioLabel = "4:3"
        }
        updateGrade()
    }

    func resetGrade() {
        tone = 0
        color = 0
        palette = 100
        style = "STANDARD"
        updateGrade()
    }

    func setZoom(_ value: CGFloat) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoInput?.device else { return }
            let bounded = min(max(value, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
            device.ramp(toVideoZoomFactor: bounded, withRate: 5)
            DispatchQueue.main.async { self.zoomFactor = bounded }
        }
    }

    func setExposure(_ value: Float) {
        exposureBias = value
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoInput?.device, device.isExposureModeSupported(.continuousAutoExposure) else { return }
            let bounded = min(max(value, device.minExposureTargetBias), device.maxExposureTargetBias)
            device.setExposureTargetBias(bounded, completionHandler: nil)
        }
    }

    func focus(at point: CGPoint) {
        sessionQueue.async { [weak self] in
            guard let device = self?.videoInput?.device, let self else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = point
                    if device.isFocusModeSupported(.autoFocus) { device.focusMode = .autoFocus }
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = point
                    if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
                }
                device.unlockForConfiguration()
            } catch { }
        }
    }

    func toggleFlash() { flashEnabled.toggle() }
    func cycleTimer() { timerSeconds = timerSeconds == 0 ? 3 : (timerSeconds == 3 ? 10 : 0) }

    func capturePhoto() {
        guard cameraReady, !isRecording else { return }
        let settings = AVCapturePhotoSettings()
        let flashValue = NSNumber(value: AVCaptureDevice.FlashMode.on.rawValue)
        if photoOutput.supportedFlashModes.contains(flashValue) {
            settings.flashMode = flashEnabled ? .on : .off
        }
        gradeLock.lock()
        captureGradeByID[settings.uniqueID] = currentGrade
        gradeLock.unlock()
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    func toggleRecording() {
        if isRecording {
            sessionQueue.async { [weak self] in self?.movieOutput.stopRecording() }
            return
        }
        guard cameraReady else { return }
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        if status == .authorized { startRecording(allowAudio: true) }
        else if status == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in self?.startRecording(allowAudio: granted) }
        } else {
            startRecording(allowAudio: false)
            DispatchQueue.main.async { self.message = "Recording without audio because microphone access is off." }
        }
    }

    private func startRecording(allowAudio: Bool) {
        sessionQueue.async { [weak self] in
            guard let self, !self.movieOutput.isRecording else { return }
            if allowAudio, self.audioInput == nil,
               let mic = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: mic), self.session.canAddInput(input) {
                self.session.beginConfiguration()
                self.session.addInput(input)
                self.audioInput = input
                self.session.commitConfiguration()
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("capture-\(UUID().uuidString).mov")
            self.recordingURL = url
            if let connection = self.movieOutput.connection(with: .video) {
                self.setPortraitConnection(connection)
                if self.stabilizationEnabled && connection.isVideoStabilizationSupported {
                    connection.preferredVideoStabilizationMode = .auto
                } else if connection.isVideoStabilizationSupported {
                    connection.preferredVideoStabilizationMode = .off
                }
            }
            self.movieOutput.startRecording(to: url, recordingDelegate: self)
            DispatchQueue.main.async {
                self.isRecording = true
                self.isPaused = false
                self.recordingStartDate = Date()
                self.message = ""
            }
        }
    }

    func togglePause() {
        guard isRecording else { return }
        if #available(iOS 18.0, *) {
            sessionQueue.async { [weak self] in
                guard let self else { return }
                if self.movieOutput.isRecordingPaused { self.movieOutput.resumeRecording() }
                else { self.movieOutput.pauseRecording() }
                DispatchQueue.main.async { self.isPaused = self.movieOutput.isRecordingPaused }
            }
        }
    }

    func toggleStabilization() { stabilizationEnabled.toggle() }

    private func savePhoto(_ data: Data, grade: CameraGrade) {
        guard let input = CIImage(data: data), let rendered = render(input, grade: grade),
              let jpeg = UIImage(cgImage: rendered).jpegData(compressionQuality: 0.94) else {
            DispatchQueue.main.async { self.message = "Could not process the captured photo." }
            return
        }
        let image = UIImage(data: jpeg)
        requestAddOnlyAccess { [weak self] allowed in
            guard let self else { return }
            if allowed {
                PHPhotoLibrary.shared().performChanges({
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, data: jpeg, options: nil)
                }) { success, error in
                    DispatchQueue.main.async {
                        self.lastImage = image
                        self.lastCaptureDate = Date()
                        self.message = success ? "Saved to Photos" : (error?.localizedDescription ?? "Couldn't save to Photos.")
                    }
                }
            } else {
                DispatchQueue.main.async {
                    self.lastImage = image
                    self.message = "Photo preview ready. Allow Photos access to save captures."
                }
            }
        }
    }

    private func render(_ input: CIImage, grade: CameraGrade) -> CGImage? {
        let output: CIImage
        if grade.ratio > 0 {
            let extent = input.extent
            let sourceRatio = extent.width / extent.height
            var crop = extent
            if sourceRatio > grade.ratio {
                let width = extent.height * grade.ratio
                crop.origin.x += (extent.width - width) / 2
                crop.size.width = width
            } else {
                let height = extent.width / grade.ratio
                crop.origin.y += (extent.height - height) / 2
                crop.size.height = height
            }
            output = input.cropped(to: crop)
        } else { output = input }
        let strength = grade.palette
        let tone = grade.tone / 50.0 * strength
        let color = grade.color / 50.0 * strength
        let controls = CIFilter.colorControls()
        controls.inputImage = output
        controls.saturation = Float(1 + color * 0.35)
        controls.brightness = Float(tone * 0.12)
        controls.contrast = Float(1 + abs(tone) * 0.04)
        var graded = controls.outputImage ?? output
        let warm: CGFloat = grade.style == "AMBER" ? 0.035 : (grade.style == "ROSE GOLD" ? 0.018 : 0)
        let red = CGFloat(warm * strength)
        let blue = CGFloat(-warm * 0.7 * strength)
        if warm != 0 {
            let matrix = CIFilter.colorMatrix()
            matrix.inputImage = graded
            matrix.rVector = CIVector(x: 1, y: 0, z: 0, w: red)
            matrix.gVector = CIVector(x: 0, y: 1, z: 0, w: red * 0.18)
            matrix.bVector = CIVector(x: 0, y: 0, z: 1, w: blue)
            graded = matrix.outputImage ?? graded
        }
        return imageContext.createCGImage(graded, from: graded.extent)
    }

    private func requestAddOnlyAccess(_ completion: @escaping (Bool) -> Void) {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .authorized { completion(true); return }
        if status == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { completion($0 == .authorized) }
        } else { completion(false) }
    }

    private func saveVideo(at url: URL) {
        requestAddOnlyAccess { [weak self] allowed in
            guard let self else { return }
            guard allowed else {
                DispatchQueue.main.async { self.message = "Video is ready in the app's temporary storage. Allow Photos access to save it." }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }) { success, error in
                DispatchQueue.main.async {
                    self.message = success ? "Video saved to Photos" : (error?.localizedDescription ?? "Couldn't save video.")
                }
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}

extension CameraModel: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Date()
        guard now.timeIntervalSince(latestFrameTime) > 0.045,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        latestFrameTime = now
        gradeLock.lock()
        let grade = currentGrade
        gradeLock.unlock()
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cgImage = render(image, grade: grade) else { return }
        let uiImage = UIImage(cgImage: cgImage)
        DispatchQueue.main.async { [weak self] in self?.previewImage = uiImage }
    }
}

extension CameraModel: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        gradeLock.lock()
        let grade = captureGradeByID.removeValue(forKey: photo.resolvedSettings.uniqueID) ?? currentGrade
        gradeLock.unlock()
        if let error {
            DispatchQueue.main.async { self.message = error.localizedDescription }
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            DispatchQueue.main.async { self.message = "The camera returned an empty photo." }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { self.savePhoto(data, grade: grade) }
    }
}

extension CameraModel: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if let audio = self.audioInput {
                self.session.beginConfiguration()
                self.session.removeInput(audio)
                self.audioInput = nil
                self.session.commitConfiguration()
            }
            DispatchQueue.main.async {
                self.isRecording = false
                self.isPaused = false
                self.recordingStartDate = nil
                if let error { self.message = error.localizedDescription }
            }
            if error == nil { self.saveVideo(at: outputFileURL) }
            else { try? FileManager.default.removeItem(at: outputFileURL) }
        }
    }
}

private struct CameraScreen: View {
    @StateObject private var camera = CameraModel()
    @State private var expanded = false
    @State private var styleEditor = false
    @State private var mode: CaptureMode = .photo
    @State private var focusPoint: CGPoint?
    @State private var showLastImage = false
    @State private var countdown = 0
    @State private var showMessage = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let yellow = Color(red: 1.0, green: 0.82, blue: 0.08)

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                if let image = camera.previewImage {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped().ignoresSafeArea().contentShape(Rectangle())
                        .gesture(SpatialTapGesture().onEnded { value in focus(at: value.location, size: geometry.size) })
                } else if !camera.cameraReady {
                    VStack(spacing: 14) {
                        Image(systemName: "camera.fill").font(.system(size: 42))
                        Text(camera.message).multilineTextAlignment(.center)
                        Button("Try Camera Access") { camera.start() }
                            .buttonStyle(.borderedProminent).tint(yellow).foregroundStyle(.black)
                    }.foregroundStyle(.white).padding(28)
                }
                if camera.gridEnabled { GridOverlay().stroke(.white.opacity(0.42), lineWidth: 0.7).ignoresSafeArea() }
                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 20)
                    if let point = focusPoint {
                        RoundedRectangle(cornerRadius: 8).stroke(yellow, lineWidth: 1.5)
                            .frame(width: 66, height: 66).position(point)
                            .transition(.opacity.combined(with: .scale(scale: 1.12)))
                    }
                    zoomRow
                    if styleEditor { stylePanel }
                    else if expanded { controlsPanel }
                    Spacer(minLength: 12)
                    modePicker
                    captureRow
                }
                .padding(.top, max(geometry.safeAreaInsets.top, 8) + 6)
                .padding(.bottom, max(geometry.safeAreaInsets.bottom, 8) + 5)
                .padding(.horizontal, 17)
                if countdown > 0 {
                    Text("\(countdown)").font(.system(size: 96, weight: .light, design: .rounded))
                        .foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 12).transition(.opacity)
                }
            }
            .statusBarHidden().preferredColorScheme(.dark)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: expanded)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: styleEditor)
            .onAppear { camera.start() }
            .onChange(of: camera.message) { _, value in if !value.isEmpty { showMessage = true } }
            .alert("Camera", isPresented: $showMessage) {
                Button("OK", role: .cancel) { camera.message = "" }
            } message: { Text(camera.message) }
            .sheet(isPresented: $showLastImage) {
                if let image = camera.lastImage {
                    ZStack(alignment: .topTrailing) {
                        Color.black.ignoresSafeArea()
                        Image(uiImage: image).resizable().scaledToFit().ignoresSafeArea()
                        Button { showLastImage = false } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 30)).foregroundStyle(.white)
                        }.padding(24)
                    }.presentationBackground(.black)
                }
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button { camera.toggleFlash() } label: {
                Image(systemName: camera.flashEnabled ? "bolt.fill" : "bolt.slash.fill")
                    .foregroundStyle(camera.flashEnabled ? yellow : .white).frame(width: 44, height: 44)
                    .background(.black.opacity(0.32), in: Circle())
            }.accessibilityLabel(camera.flashEnabled ? "Flash on" : "Flash off")
            Spacer()
            Button {
                withAnimation { expanded.toggle(); styleEditor = false }
                UISelectionFeedbackGenerator().selectionChanged()
            } label: {
                Image(systemName: expanded ? "chevron.down" : "chevron.up")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 38, height: 38).background(.black.opacity(0.35), in: Circle())
            }.accessibilityLabel(expanded ? "Hide camera controls" : "Show camera controls")
            Spacer()
            Button { camera.gridEnabled.toggle() } label: {
                Image(systemName: "grid").foregroundStyle(camera.gridEnabled ? yellow : .white)
                    .frame(width: 42, height: 42).background(.black.opacity(0.32), in: Circle())
            }.accessibilityLabel(camera.gridEnabled ? "Hide composition grid" : "Show composition grid")
            Button { withAnimation { styleEditor.toggle(); expanded = false } } label: {
                Image(systemName: "circle.grid.3x3.fill").foregroundStyle(styleEditor ? yellow : .white)
                    .frame(width: 42, height: 42).background(.black.opacity(0.32), in: Circle())
            }.accessibilityLabel("Photo style controls")
        }.buttonStyle(.plain)
    }

    private var zoomRow: some View {
        HStack(spacing: 12) {
            ForEach([CGFloat(1), CGFloat(2)], id: \.self) { zoom in
                Button { camera.setZoom(zoom) } label: {
                    Text(zoom == 1 ? "1×" : "2×").font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(abs(camera.zoomFactor - zoom) < 0.1 ? yellow : .white)
                        .padding(.horizontal, 12).padding(.vertical, 7).background(.black.opacity(0.38), in: Capsule())
                }.accessibilityLabel("Zoom \(Int(zoom)) times")
            }
            if mode == .video {
                Text(camera.stabilizationEnabled ? "STABILIZED" : "STANDARD")
                    .font(.system(size: 9, weight: .bold, design: .rounded)).tracking(0.7)
                    .foregroundStyle(camera.stabilizationEnabled ? yellow : .white.opacity(0.7))
                    .padding(.horizontal, 9).padding(.vertical, 7).background(.black.opacity(0.38), in: Capsule())
                    .onTapGesture { camera.toggleStabilization() }
                    .accessibilityHint("Toggle supported video stabilization")
            }
        }.padding(.bottom, 12)
    }

    private var controlsPanel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                controlButton("bolt.fill", title: "Flash", value: camera.flashEnabled ? "On" : "Off") { camera.toggleFlash() }
                controlButton("square.grid.3x3", title: "Grid", value: camera.gridEnabled ? "On" : "Off") { camera.gridEnabled.toggle() }
                controlButton("circle.grid.3x3.fill", title: "Style", value: camera.style) { styleEditor = true; expanded = false }
                controlButton("aspectratio", title: "Ratio", value: camera.ratioLabel) { camera.cycleRatio() }
                controlButton("plusminus.circle", title: "Exposure", value: String(format: "%+.1f", camera.exposureBias)) { }
                if mode == .photo {
                    controlButton("timer", title: "Timer", value: camera.timerSeconds == 0 ? "Off" : "\(camera.timerSeconds)s") { camera.cycleTimer() }
                }
            }
            HStack(spacing: 10) {
                Text("−2").font(.caption2)
                Slider(value: Binding(get: { Double(camera.exposureBias) }, set: { camera.setExposure(Float($0)) }), in: -2...2, step: 0.1).tint(yellow)
                Text("+2").font(.caption2)
            }.foregroundStyle(.white).padding(.horizontal, 12)
        }.padding(.vertical, 10)
            .background(.ultraThinMaterial.opacity(0.9), in: RoundedRectangle(cornerRadius: 21))
            .overlay(RoundedRectangle(cornerRadius: 21).stroke(.white.opacity(0.12), lineWidth: 1))
    }

    private func controlButton(_ icon: String, title: String, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 17, weight: .regular)).frame(width: 34, height: 30)
                Text(title).font(.system(size: 10, weight: .medium))
                Text(value).font(.system(size: 9, weight: .semibold)).foregroundStyle(yellow).lineLimit(1)
            }.foregroundStyle(.white).frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var stylePanel: some View {
        VStack(spacing: 11) {
            HStack(spacing: 9) {
                metricPill("TONE", value: Int(camera.tone))
                metricPill("COLOR", value: Int(camera.color))
                metricPill("PALETTE", value: Int(camera.palette))
                Button { camera.resetGrade(); UIImpactFeedbackGenerator(style: .light).impactOccurred() } label: {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white).frame(width: 34, height: 34).background(.white.opacity(0.12), in: Circle())
                }.accessibilityLabel("Reset style adjustments")
            }
            HStack {
                Text("TONE + COLOR").font(.system(size: 9, weight: .bold)).tracking(1.3)
                Spacer()
                Text("APP STYLE").font(.system(size: 8, weight: .medium)).tracking(0.8).foregroundStyle(.white.opacity(0.55))
            }.foregroundStyle(.white.opacity(0.85))
            HStack(spacing: 20) {
                ForEach(["STANDARD", "AMBER", "ROSE GOLD"], id: \.self) { option in
                    Button {
                        camera.setStyle(option)
                        UISelectionFeedbackGenerator().selectionChanged()
                    } label: {
                        VStack(spacing: 5) {
                            Text(option).font(.system(size: 10, weight: camera.style == option ? .bold : .medium))
                                .foregroundStyle(camera.style == option ? .white : .white.opacity(0.55))
                            Circle().fill(camera.style == option ? yellow : .white.opacity(0.35))
                                .frame(width: camera.style == option ? 7 : 5, height: camera.style == option ? 7 : 5)
                        }
                    }.buttonStyle(.plain)
                }
            }
            ColorAdjustmentPad(tone: camera.tone, color: camera.color) { tone, color in
                camera.setTone(tone); camera.setColor(color)
            }.frame(height: 118).clipShape(RoundedRectangle(cornerRadius: 16))
            HStack {
                Text("PALETTE").font(.system(size: 9, weight: .bold)).tracking(1)
                Slider(value: Binding(get: { camera.palette }, set: camera.setPalette), in: 0...100).tint(yellow)
                Text("\(Int(camera.palette))").font(.system(size: 10, weight: .semibold, design: .rounded)).monospacedDigit()
            }.foregroundStyle(.white)
        }.padding(12)
            .background(.ultraThinMaterial.opacity(0.94), in: RoundedRectangle(cornerRadius: 21))
            .overlay(RoundedRectangle(cornerRadius: 21).stroke(.white.opacity(0.12), lineWidth: 1))
    }

    private func metricPill(_ name: String, value: Int) -> some View {
        VStack(spacing: 2) {
            Text(name).font(.system(size: 7, weight: .bold)).tracking(0.7).foregroundStyle(.white.opacity(0.62))
            Text(name == "PALETTE" ? "\(value)" : String(format: "%+d", value))
                .font(.system(size: 10, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white)
        }.frame(maxWidth: .infinity).padding(.vertical, 6).background(.white.opacity(0.11), in: Capsule())
    }

    private var modePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 19) {
                ForEach(CaptureMode.allCases, id: \.self) { item in
                    Button {
                        guard item.implemented else { return }
                        mode = item
                        UISelectionFeedbackGenerator().selectionChanged()
                    } label: {
                        Text(item.rawValue).font(.system(size: 12, weight: mode == item ? .bold : .medium, design: .rounded))
                            .tracking(mode == item ? 1.2 : 0.7)
                            .foregroundStyle(mode == item ? yellow : (item.implemented ? .white.opacity(0.63) : .white.opacity(0.25)))
                            .scaleEffect(mode == item ? 1.08 : 1)
                    }.buttonStyle(.plain).accessibilityHint(item.implemented ? "Select mode" : "Not implemented in this MVP")
                }
            }.frame(maxWidth: .infinity).padding(.vertical, 12)
        }.contentMargins(.horizontal, 2)
    }

    private var captureRow: some View {
        HStack(spacing: 36) {
            Button { showLastImage = true } label: {
                Group {
                    if let image = camera.lastImage { Image(uiImage: image).resizable().scaledToFill() }
                    else { Image(systemName: "photo.on.rectangle.angled").font(.system(size: 19)).foregroundStyle(.white.opacity(0.8)) }
                }.frame(width: 45, height: 45).clipShape(RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.8), lineWidth: 1))
            }.accessibilityLabel("View last capture")
            Button {
                if mode == .video { camera.toggleRecording() } else { captureWithTimer() }
            } label: {
                ZStack {
                    Circle().fill(.white).frame(width: 76, height: 76)
                    Circle().stroke(.black.opacity(0.72), lineWidth: 2).frame(width: 67, height: 67)
                    if mode == .video && camera.isRecording {
                        RoundedRectangle(cornerRadius: camera.isPaused ? 4 : 2).fill(.red)
                            .frame(width: camera.isPaused ? 23 : 26, height: camera.isPaused ? 23 : 26)
                    } else if mode == .video { Circle().fill(.red).frame(width: 29, height: 29) }
                    else { Circle().fill(.white).frame(width: 60, height: 60) }
                }.scaleEffect(camera.isRecording ? 0.96 : 1)
            }.buttonStyle(.plain)
                .accessibilityLabel(mode == .video ? (camera.isRecording ? "Stop recording" : "Start recording") : "Take photo")
            Button { camera.switchCamera() } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera").font(.system(size: 20, weight: .regular))
                    .foregroundStyle(.white).frame(width: 45, height: 45).background(.black.opacity(0.34), in: Circle())
            }.disabled(camera.isRecording).accessibilityLabel("Switch camera")
        }.overlay(alignment: .trailing) {
            if camera.isRecording {
                if #available(iOS 18.0, *) {
                    Button { camera.togglePause() } label: {
                        Image(systemName: camera.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 38, height: 38).background(.red.opacity(0.82), in: Circle())
                    }.offset(x: 47).accessibilityLabel(camera.isPaused ? "Resume recording" : "Pause recording")
                }
            }
        }.padding(.top, 4)
    }

    private func focus(at location: CGPoint, size: CGSize) {
        let normalized = CGPoint(x: min(max(location.x / size.width, 0), 1), y: min(max(location.y / size.height, 0), 1))
        camera.focus(at: normalized)
        focusPoint = location
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) {
            withAnimation(.easeOut(duration: 0.2)) { focusPoint = nil }
        }
    }

    private func captureWithTimer() {
        guard camera.timerSeconds > 0 else { camera.capturePhoto(); return }
        countdown = camera.timerSeconds
        Task { @MainActor in
            while countdown > 0 {
                try? await Task.sleep(for: .seconds(1))
                countdown -= 1
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            camera.capturePhoto()
        }
    }
}

private struct ColorAdjustmentPad: View {
    let tone: Double
    let color: Double
    let changed: (Double, Double) -> Void
    private let dotColor = Color.white.opacity(0.55)

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                LinearGradient(colors: [.black, Color(red: 0.25, green: 0.19, blue: 0.16), Color(red: 0.7, green: 0.48, blue: 0.36)], startPoint: .bottom, endPoint: .top)
                LinearGradient(colors: [.cyan.opacity(0.38), .clear, .orange.opacity(0.42)], startPoint: .leading, endPoint: .trailing)
                Canvas { context, size in
                    for row in 0..<5 {
                        for column in 0..<13 {
                            let x = CGFloat(column) * size.width / 12
                            let y = CGFloat(row) * size.height / 4
                            let rect = CGRect(x: x - 1.4, y: y - 1.4, width: 2.8, height: 2.8)
                            context.fill(Path(ellipseIn: rect), with: .color(dotColor))
                        }
                    }
                }
                Circle().stroke(.white.opacity(0.3), lineWidth: 3).frame(width: 25, height: 25).position(selection(in: geometry.size))
                Circle().stroke(.white, lineWidth: 2).background(Circle().fill(.clear))
                    .frame(width: 14, height: 14).position(selection(in: geometry.size))
            }.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    changed((value.location.y / geometry.size.height - 0.5) * 100,
                            (value.location.x / geometry.size.width - 0.5) * 100)
                })
                .accessibilityElement().accessibilityLabel("Tone and color adjustment pad")
                .accessibilityValue("Tone \(Int(tone)), color \(Int(color))")
        }
    }

    private func selection(in size: CGSize) -> CGPoint {
        CGPoint(x: min(max((color / 100 + 0.5) * size.width, 8), size.width - 8),
                y: min(max((tone / 100 + 0.5) * size.height, 8), size.height - 8))
    }
}

private struct GridOverlay: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for fraction in [1.0 / 3.0, 2.0 / 3.0] {
            let x = rect.width * fraction
            let y = rect.height * fraction
            path.move(to: CGPoint(x: x, y: rect.minY)); path.addLine(to: CGPoint(x: x, y: rect.maxY))
            path.move(to: CGPoint(x: rect.minX, y: y)); path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}
