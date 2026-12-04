import Photos
import SwiftUI

// MARK: - Main camera UI (real iOS 18 layout, portrait)
//
// Rebuilt from the user's 8 reference screenshots of the real iOS 18 Camera
// (research/user-refs/ref1..ref8). The old tray-based UI is gone.
//
//   Top bar (black): flash | chevron | Live/f/timer+quality (per mode)
//   Viewfinder: live preview, 1x pill bottom-center, zoom dial arc,
//     pano guide, portrait lighting, focus box, grid, countdown
//   Bottom (black): controls row (chevron open) / mode row,
//     shutter row (thumbnail | shutter | flip)
//
// The hand in the reference screenshots is the subject in the viewfinder,
// not part of the UI — it is ignored.

struct CameraView: View {
    @EnvironmentObject var manager: CameraManager
    @State private var controlsOpen = false
    @State private var stylesOpen = false
    @State private var showDepthSlider = false
    @State private var showResolutionPanel = false
    @State private var zoomDialOpen = false
    @State private var showLastPhoto = false
    @State private var showAbout = false
    @State private var suppressTapUntil = Date.distantPast
    @State private var exposureDragStart: Float = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                previewArea
                bottomArea
            }
        }
        .onAppear {
            setupSaveHooks()
            updateStyleApplier()
            loadLastPhotoThumbnail()
        }
        .onChange(of: manager.mode) { _ in
            updateStyleApplier()
            manager.depthControl?.isEnabled = (manager.mode == .portrait)
            // Leaving photo/portrait closes the controls panel and sub-panels.
            if manager.mode != .photo && manager.mode != .portrait {
                controlsOpen = false
                stylesOpen = false
            }
            showDepthSlider = false
            showResolutionPanel = false
            zoomDialOpen = false
        }
        .onChange(of: manager.styleMode) { _ in updateStyleApplier() }
        .onChange(of: manager.gen1Style) { _ in updateStyleApplier() }
        .onChange(of: manager.gen1Tone) { _ in updateStyleApplier() }
        .onChange(of: manager.gen1Warmth) { _ in updateStyleApplier() }
        .onChange(of: manager.gen2Style) { _ in updateStyleApplier() }
        .onChange(of: manager.gen2Tone) { _ in updateStyleApplier() }
        .onChange(of: manager.gen2Color) { _ in updateStyleApplier() }
        .onChange(of: manager.gen2Palette) { _ in updateStyleApplier() }
        .sheet(isPresented: $showLastPhoto) {
            if let image = manager.lastPhoto {
                LastPhotoView(image: image)
            }
        }
        .sheet(isPresented: $showAbout) { AboutView() }
    }

    // MARK: - Top bar (per mode, from refs)

    private var topBar: some View {
        HStack {
            // Left
            switch manager.mode {
            case .photo, .portrait:
                flashButton
            case .video, .slomo:
                flashOffButton
            case .timelapse, .pano:
                // Refs 3 & 4: top bar empty in PANO / TIME-LAPSE.
                Color.clear.frame(width: 40, height: 40)
            }
            Spacer()
            // Center
            switch manager.mode {
            case .photo, .portrait:
                chevronButton
            case .video, .slomo:
                recordingTimerView
            case .timelapse, .pano:
                Color.clear.frame(width: 40, height: 40)
            }
            Spacer()
            // Right
            switch manager.mode {
            case .photo:
                liveButton
            case .video, .slomo:
                qualityButton
            case .portrait:
                depthButton
            case .timelapse, .pano:
                Color.clear.frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .frame(height: 52)
    }

    /// Flash: tap cycles Auto -> On -> Off. Bolt in a thin circle outline.
    private var flashButton: some View {
        Button {
            switch manager.flashMode {
            case .auto: manager.setFlash(.on)
            case .on: manager.setFlash(.off)
            case .off: manager.setFlash(.auto)
            }
        } label: {
            Image(systemName: manager.flashMode.icon)
                .font(.system(size: 17))
                .foregroundColor(manager.flashMode == .off ? .white : .yellow)
                .frame(width: 40, height: 40)
                .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1))
        }
    }

    /// Video / Slo-Mo top-left: flash-off icon (tap toggles flash).
    private var flashOffButton: some View {
        Button { manager.cycleFlash() } label: {
            Image(systemName: "bolt.slash")
                .font(.system(size: 17))
                .foregroundColor(manager.flashMode == .off ? .white : .yellow)
                .frame(width: 40, height: 40)
                .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1))
        }
    }

    /// Chevron: opens/closes the controls row. Yellow + down when open.
    private var chevronButton: some View {
        Button {
            withAnimation {
                controlsOpen.toggle()
                if !controlsOpen {
                    stylesOpen = false
                    showDepthSlider = false
                }
            }
        } label: {
            Image(systemName: controlsOpen ? "chevron.down" : "chevron.up")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(controlsOpen ? .yellow : .white)
                .frame(width: 40, height: 40)
                .background(Color.white.opacity(0.15))
                .clipShape(Circle())
        }
    }

    /// Live Photo toggle (photo mode). Dashed circle + slash when off.
    private var liveButton: some View {
        Button { manager.livePhotoEnabled.toggle() } label: {
            Image(systemName: manager.livePhotoEnabled ? "livephoto" : "livephoto.slash")
                .font(.system(size: 17))
                .foregroundColor(manager.livePhotoEnabled ? .yellow : .white)
                .frame(width: 40, height: 40)
                .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1))
        }
    }

    /// Portrait aperture (f): toggles the depth slider row.
    private var depthButton: some View {
        Button {
            withAnimation { showDepthSlider.toggle() }
        } label: {
            Image(systemName: "f.cursive")
                .font(.system(size: 17))
                .foregroundColor(showDepthSlider ? .yellow : .white)
                .frame(width: 40, height: 40)
                .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1))
        }
    }

    /// Video / Slo-Mo top-center: recording timer (red while recording).
    private var recordingTimerView: some View {
        HStack(spacing: 6) {
            if manager.isRecording {
                Circle().fill(Color.red).frame(width: 8, height: 8)
            }
            Text(recordingTimeString)
                .font(.system(size: 17, weight: .semibold, design: .monospaced))
                .foregroundColor(manager.isRecording ? (manager.isPaused ? .yellow : .red) : .white)
        }
        .frame(height: 40)
    }

    private var recordingTimeString: String {
        let s = manager.recordingSeconds
        return String(format: "%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }

    /// Video / Slo-Mo top-right: quality label. Video taps open resolution.
    private var qualityButton: some View {
        Button {
            if manager.mode == .video {
                withAnimation { showResolutionPanel.toggle() }
            }
        } label: {
            Text(manager.mode == .video
                 ? "\(manager.videoResolution) · \(manager.videoFPS)"
                 : "HD · 240")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .frame(height: 40)
        }
    }

    // MARK: - Preview area (viewfinder + overlays)

    private var previewArea: some View {
        ZStack {
            CameraPreviewView(manager: manager)
                .aspectRatio(manager.aspect.ratio, contentMode: .fill)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

            if manager.gridEnabled { GridOverlay() }

            if let point = manager.focusPoint {
                FocusBoxView(manager: manager, point: point,
                             exposureDragStart: $exposureDragStart)
            }

            if manager.isCountingDown {
                Text("\(manager.countdownValue)")
                    .font(.system(size: 96, weight: .thin))
                    .foregroundColor(.white)
            }

            if manager.mode == .pano { panoGuide }
            if manager.mode == .portrait && !zoomDialOpen { portraitLightingOverlay }

            // Zoom pill (bottom-center of the viewfinder) / zoom dial.
            VStack {
                Spacer()
                if zoomDialOpen {
                    ZoomDialView(manager: manager, isOpen: $zoomDialOpen)
                        .frame(height: 150)
                        .padding(.bottom, 4)
                } else {
                    zoomPill
                        .padding(.bottom, 12)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 1x pill (dark circle, white text) — tap opens the zoom dial.
    private var zoomPill: some View {
        Button {
            withAnimation { zoomDialOpen.toggle() }
        } label: {
            Text(zoomLabelText(manager.zoomFactor))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 52, height: 52)
                .background(Color.black.opacity(0.55))
                .clipShape(Circle())
        }
    }

    private func zoomLabelText(_ factor: CGFloat) -> String {
        if factor == 0.5 { return "0.5x" }
        if factor == 1 { return "1x" }
        if factor == abs(factor.rounded()) && factor < 10 {
            return "\(Int(factor))x"
        }
        return String(format: "%.1fx", factor)
    }

    // MARK: - Pano guide (ref 3)

    private var panoGuide: some View {
        GeometryReader { geo in
            ZStack {
                // Yellow guide line + white arrow at 45% height.
                Rectangle()
                    .fill(Color.yellow)
                    .frame(width: geo.size.width, height: 2)
                    .position(x: geo.size.width / 2, y: geo.size.height * 0.45)
                Image(systemName: "arrowtriangle.right.fill")
                    .font(.system(size: 28))
                    .foregroundColor(.white)
                    .position(x: geo.size.width * 0.22, y: geo.size.height * 0.45)
                // Pano strip thumbnail at the left edge.
                Group {
                    if let image = manager.lastPhoto {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Color.gray.opacity(0.4)
                    }
                }
                .frame(width: 56, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .position(x: 30, y: geo.size.height * 0.45)
                // Instruction bar.
                Text("Move iPhone continuously when taking a Panorama.")
                    .font(.system(size: 14))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.45))
                    .position(x: geo.size.width / 2, y: geo.size.height * 0.58)
            }
        }
    }

    // MARK: - Portrait lighting (ref 7)

    private var portraitLightingOverlay: some View {
        VStack {
            Spacer()
            Text(manager.portraitLighting.rawValue.uppercased())
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.black)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.yellow)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            HStack(spacing: 18) {
                ForEach(PortraitLighting.allCases, id: \.self) { effect in
                    Button {
                        manager.portraitLighting = effect
                    } label: {
                        if manager.portraitLighting == effect {
                            LightingHexagon()
                                .stroke(Color.yellow, lineWidth: 2)
                                .frame(width: 26, height: 26)
                                .overlay(Circle().fill(Color.yellow).frame(width: 8, height: 8))
                        } else {
                            Circle()
                                .stroke(Color.white.opacity(0.6), lineWidth: 1.5)
                                .frame(width: 22, height: 22)
                        }
                    }
                }
            }
            .padding(.top, 10)
            .padding(.bottom, 12)
        }
    }

    // MARK: - Bottom area (controls / mode row / shutter row)

    private var bottomArea: some View {
        VStack(spacing: 0) {
            if controlsOpen {
                controlsPanel
            } else if showResolutionPanel {
                resolutionPanel
            } else if showDepthSlider {
                depthSliderRow
            }
            if !controlsOpen && !showResolutionPanel && !showDepthSlider {
                modeRow
            }
            shutterRow
        }
        .background(Color.black)
        .padding(.bottom, 8)
    }

    // MARK: - Controls panel (ref 2: 5 circular buttons)

    private var controlsPanel: some View {
        VStack(spacing: 0) {
            if stylesOpen {
                StylesPanelView(manager: manager)
                    .padding(.top, 8)
            }
            HStack(spacing: 28) {
                controlButton(icon: manager.flashMode.icon,
                              active: manager.flashMode != .off,
                              label: flashControlLabel) {
                    switch manager.flashMode {
                    case .auto: manager.setFlash(.on)
                    case .on: manager.setFlash(.off)
                    case .off: manager.setFlash(.auto)
                    }
                }
                controlButton(icon: manager.livePhotoEnabled ? "livephoto" : "livephoto.slash",
                              active: manager.livePhotoEnabled,
                              label: "Live") {
                    manager.livePhotoEnabled.toggle()
                }
                controlButton(text: manager.aspect.rawValue,
                              active: false,
                              label: "Aspect") {
                    switch manager.aspect {
                    case .fourThree: manager.aspect = .sixteenNine
                    case .sixteenNine: manager.aspect = .square
                    case .square: manager.aspect = .fourThree
                    }
                }
                controlButton(icon: "timer",
                              active: manager.timerSeconds > 0,
                              label: timerControlLabel) {
                    switch manager.timerSeconds {
                    case 0: manager.timerSeconds = 3
                    case 3: manager.timerSeconds = 5
                    case 5: manager.timerSeconds = 10
                    default: manager.timerSeconds = 0
                    }
                }
                controlButton(iconView: AnyView(FiltersIconView()),
                              active: stylesOpen,
                              label: "Styles") {
                    withAnimation { stylesOpen.toggle() }
                }
            }
            .padding(.vertical, 12)
        }
    }

    private var flashControlLabel: String {
        switch manager.flashMode {
        case .auto: return "Auto"
        case .on: return "On"
        case .off: return "Off"
        }
    }

    private var timerControlLabel: String {
        manager.timerSeconds == 0 ? "Off" : "\(manager.timerSeconds)s"
    }

    private func controlButton(icon: String? = nil, text: String? = nil,
                               iconView: AnyView? = nil,
                               active: Bool, label: String,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.15))
                    .frame(width: 56, height: 56)
                if let iconView = iconView {
                    iconView
                } else if let icon = icon {
                    Image(systemName: icon)
                        .font(.system(size: 20))
                        .foregroundColor(active ? .yellow : .white)
                } else if let text = text {
                    Text(text)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                }
            }
        }
        .accessibilityLabel(label)
    }

    /// Depth slider row (portrait f button).
    private var depthSliderRow: some View {
        HStack(spacing: 12) {
            Text("ƒ \(String(format: "%.1f", manager.portraitDepth))")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 52)
            Slider(value: $manager.portraitDepth, in: 1.4...16, step: 0.2)
                .accentColor(.yellow)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    /// Video resolution / fps picker (tapping the "4K · 60" top label).
    private var resolutionPanel: some View {
        VStack(spacing: 10) {
            HStack(spacing: 24) {
                ForEach(["HD", "4K"], id: \.self) { res in
                    Button(res) { manager.setVideoFormat(resolution: res, fps: manager.videoFPS) }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(manager.videoResolution == res ? .yellow : .white)
                }
            }
            HStack(spacing: 24) {
                ForEach([24, 30, 60], id: \.self) { fps in
                    Button("\(fps)") { manager.setVideoFormat(resolution: manager.videoResolution, fps: fps) }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(manager.videoFPS == fps ? .yellow : .white)
                }
            }
        }
        .padding(.vertical, 12)
    }

    // MARK: - Mode row (scrollable, active mode yellow)

    private var modeRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 28) {
                    ForEach(CameraMode.allCases, id: \.self) { mode in
                        Button {
                            manager.setMode(mode)
                        } label: {
                            Text(mode.rawValue)
                                .font(.system(size: 13, weight: manager.mode == mode ? .bold : .regular))
                                .foregroundColor(manager.mode == mode ? .yellow : .white)
                        }
                        .id(mode)
                    }
                }
                .padding(.horizontal, 24)
            }
            .padding(.vertical, 10)
            .onAppear {
                proxy.scrollTo(manager.mode, anchor: .center)
            }
            .onChange(of: manager.mode) { _ in
                withAnimation { proxy.scrollTo(manager.mode, anchor: .center) }
            }
        }
    }

    // MARK: - Shutter row

    private var shutterRow: some View {
        HStack {
            // Left: thumbnail (or pause while recording video/slo-mo).
            Group {
                if manager.isRecording && (manager.mode == .video || manager.mode == .slomo) {
                    pauseButton
                } else if manager.isRecording {
                    Color.clear.frame(width: 56, height: 56)
                } else {
                    thumbnailButton
                }
            }
            .padding(.leading, 24)

            Spacer()

            // Center: shutter / stop.
            if manager.isRecording {
                stopButton
            } else {
                shutterButton
            }

            Spacer()

            // Right: still photo while recording video/slo-mo, else flip.
            Group {
                if manager.isRecording && (manager.mode == .video || manager.mode == .slomo) {
                    stillButton
                } else if manager.isRecording {
                    Color.clear.frame(width: 56, height: 56)
                } else {
                    flipButton
                }
            }
            .padding(.trailing, 24)
        }
        .padding(.bottom, 28)
    }

    private var thumbnailButton: some View {
        Button {
            if manager.lastPhoto != nil { showLastPhoto = true }
        } label: {
            if let image = manager.lastPhoto {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white, lineWidth: 1))
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.white.opacity(0.2))
                    .frame(width: 44, height: 44)
            }
        }
    }

    private var flipButton: some View {
        Button {
            manager.switchCamera()
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath.camera")
                .font(.system(size: 24))
                .foregroundColor(.white)
                .frame(width: 56, height: 56)
                .background(Color.black.opacity(0.4))
                .clipShape(Circle())
        }
    }

    /// Shutter: white circle (photo/portrait/pano), red circle (video/slo-mo/
    /// timelapse). Slo-mo & timelapse get the dotted ring (refs 4 & 6).
    private var shutterButton: some View {
        Button(action: {}) {
            ZStack {
                if manager.mode == .slomo || manager.mode == .timelapse {
                    Circle()
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 2, dash: [2, 4]))
                        .frame(width: 84, height: 84)
                }
                Circle()
                    .stroke(Color.white, lineWidth: 4)
                    .frame(width: 72, height: 72)
                Circle()
                    .fill(manager.mode == .video || manager.mode == .slomo || manager.mode == .timelapse
                          ? Color.red : Color.white)
                    .frame(width: 58, height: 58)
            }
        }
        .onTapGesture { shutterTapped() }
        .onLongPressGesture(minimumDuration: 0.35, pressing: { pressing in
            if pressing {
                if manager.mode == .photo { manager.startQuickTake() }
            } else {
                if manager.isQuickTaking {
                    manager.endQuickTake()
                    suppressTapUntil = Date().addingTimeInterval(0.3)
                }
            }
        }, perform: {})
        .simultaneousGesture(
            DragGesture().onEnded { value in
                if value.translation.width < -40 && manager.mode == .photo {
                    manager.captureBurst()
                }
            }
        )
    }

    /// Stop: red square in a white ring.
    private var stopButton: some View {
        Button {
            manager.stopRecording()
        } label: {
            ZStack {
                Circle()
                    .stroke(Color.white, lineWidth: 4)
                    .frame(width: 72, height: 72)
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.red)
                    .frame(width: 28, height: 28)
            }
        }
    }

    private var pauseButton: some View {
        Button {
            manager.togglePauseRecording()
        } label: {
            Image(systemName: manager.isPaused ? "play.fill" : "pause.fill")
                .font(.system(size: 20))
                .foregroundColor(.white)
                .frame(width: 56, height: 56)
                .background(Color.white.opacity(0.25))
                .clipShape(Circle())
        }
    }

    private var stillButton: some View {
        Button {
            manager.capturePhoto()
        } label: {
            Circle()
                .fill(Color.white)
                .frame(width: 44, height: 44)
                .overlay(Circle().stroke(Color.black.opacity(0.4), lineWidth: 1))
        }
    }

    private func shutterTapped() {
        guard Date() > suppressTapUntil else { return }
        switch manager.mode {
        case .photo, .portrait, .pano:
            manager.capturePhoto()
        case .video, .slomo, .timelapse:
            if manager.isRecording { manager.stopRecording() }
            else { manager.startRecording() }
        }
    }

    // MARK: - Helpers

    private func updateStyleApplier() {
        if manager.mode == .video || manager.mode == .slomo || manager.mode == .timelapse {
            manager.styleApplier = nil
            return
        }
        if manager.styleMode == .classic {
            let style = manager.gen1Style
            let tone = manager.gen1Tone
            let warmth = manager.gen1Warmth
            manager.styleApplier = { StylesEngine.applyGen1($0, style: style, tone: tone, warmth: warmth) }
        } else {
            let style = manager.gen2Style
            let tone = manager.gen2Tone
            let color = manager.gen2Color
            let palette = manager.gen2Palette
            manager.styleApplier = { StylesEngine.applyGen2($0, style: style, tone: tone, color: color, palette: palette) }
        }
    }

    private func setupSaveHooks() {
        manager.savePhotoData = { data in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                guard status == .authorized else { return }
                PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
                }
            }
        }
        manager.saveVideoURL = { url in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                guard status == .authorized else { return }
                PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
                }
            }
        }
    }

    private func loadLastPhotoThumbnail() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 1
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        guard let asset = assets.firstObject else { return }
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 120, height: 120),
            contentMode: .aspectFill,
            options: nil
        ) { image, _ in
            if let image = image {
                DispatchQueue.main.async { manager.lastPhoto = image }
            }
        }
    }
}

// MARK: - Small shapes / icons

/// Hexagon outline (portrait lighting selector, selected effect).
struct LightingHexagon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let cx = rect.midX
        let cy = rect.midY
        let r = min(rect.width, rect.height) / 2
        for i in 0..<6 {
            let angle = CGFloat(i) * .pi / 3 - .pi / 2
            let point = CGPoint(x: cx + r * cos(angle), y: cy + r * sin(angle))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

/// Filters icon: two overlapping circles (Photographic Styles).
struct FiltersIconView: View {
    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white, lineWidth: 1.8)
                .frame(width: 22, height: 22)
                .offset(x: -6, y: 3)
            Circle()
                .stroke(Color.white, lineWidth: 1.8)
                .frame(width: 22, height: 22)
                .offset(x: 6, y: -3)
        }
        .frame(width: 34, height: 34)
    }
}

// MARK: - Zoom dial (ref 1: arc with 0.5 / 1 / 2 / 5 / 10, current zoom yellow)

struct ZoomDialView: View {
    @ObservedObject var manager: CameraManager
    @Binding var isOpen: Bool

    var body: some View {
        GeometryReader { geo in
            ZoomDialContent(manager: manager, isOpen: $isOpen, size: geo.size)
        }
    }
}

/// The dial content, given its size. All geometry is computed in `body`
/// (regular code) before the `return`, since @ViewBuilder closures forbid
/// local `let` bindings.
private struct ZoomDialContent: View {
    @ObservedObject var manager: CameraManager
    @Binding var isOpen: Bool
    var size: CGSize

    private let minZoom: CGFloat = 0.5
    private let maxZoom: CGFloat = 10
    private let minAngle: CGFloat = -60
    private let maxAngle: CGFloat = 60
    private let presets: [CGFloat] = [0.5, 1, 2, 5, 10]

    private func fraction(for zoom: CGFloat) -> CGFloat {
        let z = max(minZoom, min(maxZoom, zoom))
        return CGFloat(log(Double(z / minZoom)) / log(Double(maxZoom / minZoom)))
    }

    private func angle(for zoom: CGFloat) -> CGFloat {
        minAngle + fraction(for: zoom) * (maxAngle - minAngle)
    }

    private func zoom(forAngle angle: CGFloat) -> CGFloat {
        let f = (angle - minAngle) / (maxAngle - minAngle)
        let clamped = max(0, min(1, f))
        return minZoom * CGFloat(pow(Double(maxZoom / minZoom), Double(clamped)))
    }

    private func zoomTicks() -> [CGFloat] {
        [0.5, 1, 1.5, 2, 3, 4, 5, 6, 7, 8, 9, 10]
    }

    private func zoomLabelText(_ factor: CGFloat) -> String {
        if factor == 0.5 { return "0.5x" }
        if factor == 1 { return "1x" }
        if factor == abs(factor.rounded()) && factor < 10 {
            return "\(Int(factor))x"
        }
        return String(format: "%.1fx", factor)
    }

    var body: some View {
        let width = size.width
        let height = size.height
        let radius = (width / 2 - 24) / 0.866
        let cx = width / 2
        let cy = 16 + radius
        let currentAngleDeg = angle(for: manager.zoomFactor)
        let currentAngle = currentAngleDeg * .pi / 180
        let px = cx + (radius + 4) * sin(currentAngle)
        let py = cy - (radius + 4) * cos(currentAngle)
        let lx = cx + (radius - 48) * sin(currentAngle)
        let ly = cy - (radius - 48) * cos(currentAngle)
        return ZStack {
            // Dark arc background.
            DialBackgroundShape(radius: radius, cx: cx, cy: cy,
                                minAngle: minAngle, maxAngle: maxAngle,
                                height: height)
                .fill(Color.black.opacity(0.45))

            // Tick marks along the arc.
            ForEach(zoomTicks(), id: \.self) { zoom in
                ZoomTickMark(zoom: zoom, radius: radius, cx: cx, cy: cy,
                             angle: angle(for: zoom), isPreset: presets.contains(zoom))
            }

            // Preset numbers (rotated to follow the arc).
            ForEach(presets, id: \.self) { preset in
                ZoomPresetButton(manager: manager, preset: preset, radius: radius, cx: cx, cy: cy,
                                 angle: angle(for: preset))
            }

            // Current-zoom pointer: yellow triangle + label (tap label to close).
            Image(systemName: "triangle.fill")
                .font(.system(size: 10))
                .foregroundColor(.yellow)
                .rotationEffect(.degrees(Double(currentAngleDeg) + 180))
                .position(x: px, y: py)
            Button {
                withAnimation { isOpen = false }
            } label: {
                Text(zoomLabelText(manager.zoomFactor))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.yellow)
            }
            .position(x: lx, y: ly)
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .gesture(
            DragGesture().onChanged { value in
                let dx = value.location.x - cx
                let dy = value.location.y - cy
                var degrees = atan2(dx, -dy) * 180 / .pi
                degrees = max(minAngle, min(maxAngle, degrees))
                manager.setZoom(zoom(forAngle: degrees), ramp: false)
            }
        )
    }
}

/// One tick mark on the zoom arc.
private struct ZoomTickMark: View {
    var zoom: CGFloat
    var radius: CGFloat
    var cx: CGFloat
    var cy: CGFloat
    var angle: CGFloat
    var isPreset: Bool

    var body: some View {
        let a = angle * .pi / 180
        let len: CGFloat = isPreset ? 12 : 6
        let x1 = cx + radius * sin(a)
        let y1 = cy - radius * cos(a)
        let x2 = cx + (radius - len) * sin(a)
        let y2 = cy - (radius - len) * cos(a)
        return Path { path in
            path.move(to: CGPoint(x: x1, y: y1))
            path.addLine(to: CGPoint(x: x2, y: y2))
        }
        .stroke(Color.white.opacity(isPreset ? 0.9 : 0.5), lineWidth: 1.5)
    }
}

/// One preset number button on the zoom arc.
private struct ZoomPresetButton: View {
    @ObservedObject var manager: CameraManager
    var preset: CGFloat
    var radius: CGFloat
    var cx: CGFloat
    var cy: CGFloat
    var angle: CGFloat

    var body: some View {
        let a = angle * .pi / 180
        let x = cx + (radius - 26) * sin(a)
        let y = cy - (radius - 26) * cos(a)
        let label = preset == 0.5 ? "0.5" : "\(Int(preset))"
        return Button {
            manager.setZoom(preset, ramp: false)
        } label: {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 34, height: 22)
        }
        .rotationEffect(.degrees(Double(angle)))
        .position(x: x, y: y)
    }
}

/// Filled shape under the zoom arc (dark translucent region).
struct DialBackgroundShape: Shape {
    var radius: CGFloat
    var cx: CGFloat
    var cy: CGFloat
    var minAngle: CGFloat
    var maxAngle: CGFloat
    var height: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let start = CGPoint(x: cx + radius * sin(minAngle * .pi / 180),
                            y: cy - radius * cos(minAngle * .pi / 180))
        let end = CGPoint(x: cx + radius * sin(maxAngle * .pi / 180),
                          y: cy - radius * cos(maxAngle * .pi / 180))
        path.move(to: start)
        path.addArc(center: CGPoint(x: cx, y: cy), radius: radius,
                    startAngle: .degrees(Double(minAngle - 90)),
                    endAngle: .degrees(Double(maxAngle - 90)), clockwise: false)
        path.addLine(to: CGPoint(x: end.x, y: height))
        path.addLine(to: CGPoint(x: start.x, y: height))
        path.closeSubpath()
        return path
    }
}

    // MARK: - Focus box + grid (kept from the old UI)

    struct FocusBoxView: View {
        @ObservedObject var manager: CameraManager
        let point: CGPoint
        @Binding var exposureDragStart: Float

        var body: some View {
            GeometryReader { geo in
                ZStack {
                    Rectangle()
                        .stroke(Color.yellow, lineWidth: 1.5)
                        .frame(width: 80, height: 80)
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 14))
                        .foregroundColor(.yellow)
                        .offset(y: 56)
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    let delta = Float(-value.translation.height / 100)
                                    manager.setExposureBias(exposureDragStart + delta)
                                }
                                .onEnded { _ in
                                    exposureDragStart = manager.exposureBias
                                }
                        )
                    if manager.focusLocked {
                        Text("AE/AF LOCK")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.yellow)
                            .offset(y: -52)
                    }
                }
                .position(x: point.x * geo.size.width, y: point.y * geo.size.height)
                .onAppear { exposureDragStart = manager.exposureBias }
                .onTapGesture {
                    manager.unlockFocusAndExposure()
                }
            }
        }
    }

    struct GridOverlay: View {
        var body: some View {
            GeometryReader { geo in
                Path { path in
                    for i in 1...2 {
                        let x = geo.size.width * CGFloat(i) / 3
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: geo.size.height))
                        let y = geo.size.height * CGFloat(i) / 3
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: geo.size.width, y: y))
                    }
                }
                .stroke(Color.white.opacity(0.5), lineWidth: 0.5)
            }
        }
    }

    // MARK: - Last photo + About

    struct LastPhotoView: View {
        let image: UIImage

        var body: some View {
            ZStack {
                Color.black.ignoresSafeArea()
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .ignoresSafeArea()
            }
        }
    }

    struct AboutView: View {
        var body: some View {
            NavigationView {
                List {
                    Section("About") {
                        Text("iOS 18 Camera — a replica of the iOS 18 Camera app, built with AVFoundation. Not affiliated with Apple.")
                    }
                    Section("Honest notes") {
                        Text("Photographic Styles (Classic + Palette) are Core Image approximations, not Apple's pipeline.")
                        Text("Portrait blur and lighting are depth-based approximations; the live preview is not blurred, the effect is applied at capture.")
                        Text("Night Mode is a long-exposure approximation, not Apple's multi-frame pipeline.")
                        Text("Time-Lapse records normal video (real Time-Lapse captures frames at intervals). Panorama shows the capture guide and saves a normal photo — no stitching.")
                        Text("Camera Control: click = shutter (works on this phone via Volume Down). Light-press / swipe overlay and launch from the button need an iPhone 16 and the Locked Camera Capture Extension.")
                    }
                    Section("Version") {
                        Text("1.0 (build 1)")
                    }
                }
                .navigationTitle("About")
            }
        }
    }
