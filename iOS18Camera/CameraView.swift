import Photos
import SwiftUI

// MARK: - Main camera UI (iOS 18 layout, portrait)

struct CameraView: View {
    @EnvironmentObject var manager: CameraManager
    @State private var showTray = false
    @State private var trayTab: TrayTab = .styles
    @State private var showFlashMenu = false
    @State private var showAbout = false
    @State private var showLastPhoto = false
    @State private var suppressTapUntil = Date.distantPast
    @State private var exposureDragStart: Float = 0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                CameraPreviewView(manager: manager)
                    .ignoresSafeArea()

                if manager.gridEnabled { GridOverlay() }

                // Focus box (yellow square + exposure sun)
                if let point = manager.focusPoint {
                    FocusBoxView(manager: manager, point: point, size: geo.size,
                                 exposureDragStart: $exposureDragStart)
                }

                // Countdown
                if manager.isCountingDown {
                    Text("\(manager.countdownValue)")
                        .font(.system(size: 96, weight: .thin))
                        .foregroundColor(.white)
                }

                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    if manager.isRecording { recordingPill }
                    if showTray { tray }
                    zoomPills
                    modeRow
                    shutterRow
                }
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
            if manager.mode != .portrait { showTray = false }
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

    // MARK: - Top bar

    private var topBar: some View {
        HStack {
            // Flash (tap = On/Off, long-press = menu Auto/On/Off)
            Button {
                manager.cycleFlash()
            } label: {
                Image(systemName: manager.flashMode.icon)
                    .font(.system(size: 18))
                    .foregroundColor(manager.flashMode == .off ? .white : .yellow)
                    .frame(width: 40, height: 40)
            }
            .onLongPressGesture { showFlashMenu.toggle() }

            Spacer()

            // Chevron: opens/closes the tray
            Button {
                withAnimation { showTray.toggle() }
            } label: {
                Image(systemName: showTray ? "chevron.down" : "chevron.up")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
            }

            Spacer()

            if manager.mode == .photo {
                Button {
                    manager.rawEnabled.toggle()
                } label: {
                    Text("RAW MAX")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(manager.rawEnabled ? .yellow : .white)
                        .frame(height: 40)
                }
                Button {
                    manager.livePhotoEnabled.toggle()
                } label: {
                    Text("LIVE")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(manager.livePhotoEnabled ? .yellow : .white)
                        .frame(height: 40)
                }
            }
            Button {
                showAbout = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 18))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .overlay(alignment: .topLeading) {
            if showFlashMenu {
                HStack(spacing: 16) {
                    ForEach(FlashMode.allCases, id: \.self) { mode in
                        Button(mode.rawValue.capitalized) {
                            manager.setFlash(mode)
                            showFlashMenu = false
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(manager.flashMode == mode ? .yellow : .white)
                    }
                }
                .padding(10)
                .background(Color.black.opacity(0.7))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .offset(y: 48)
            }
        }
    }

    // MARK: - Recording pill

    private var recordingPill: some View {
        HStack(spacing: 8) {
            Circle().fill(Color.red).frame(width: 10, height: 10)
            Text(formattedTime(manager.recordingSeconds))
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .foregroundColor(.white)
            if manager.isPaused {
                Text("PAUSED")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.yellow)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.5))
        .clipShape(Capsule())
        .padding(.bottom, 8)
    }

    // MARK: - Zoom pills

    private var zoomPills: some View {
        HStack(spacing: 8) {
            ForEach(manager.zoomFactors, id: \.self) { factor in
                Button {
                    manager.zoomToPreset(factor)
                } label: {
                    Text(zoomLabel(factor))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(isZoomActive(factor) ? .black : .white)
                        .frame(width: 34, height: 34)
                        .background(isZoomActive(factor) ? Color.yellow : Color.black.opacity(0.55))
                        .clipShape(Circle())
                }
            }
        }
        .padding(.bottom, 6)
    }

    private func zoomLabel(_ factor: CGFloat) -> String {
        if factor == 0.5 { return ".5" }
        if factor == 1 { return "1" }
        return "\(Int(factor))x"
    }

    private func isZoomActive(_ factor: CGFloat) -> Bool {
        abs(manager.zoomFactor - factor) < 0.15
    }

    // MARK: - Mode row

    private var modeRow: some View {
        HStack(spacing: 28) {
            ForEach(CameraMode.allCases, id: \.self) { mode in
                Button {
                    manager.setMode(mode)
                } label: {
                    Text(mode.displayName.uppercased())
                        .font(.system(size: 12, weight: manager.mode == mode ? .bold : .regular))
                        .foregroundColor(manager.mode == mode ? .yellow : .white)
                }
            }
        }
        .padding(.vertical, 8)
        .gesture(
            DragGesture().onEnded { value in
                let modes = CameraMode.allCases
                guard let index = modes.firstIndex(of: manager.mode) else { return }
                if value.translation.width < -30, index < modes.count - 1 {
                    manager.setMode(modes[index + 1])
                } else if value.translation.width > 30, index > 0 {
                    manager.setMode(modes[index - 1])
                }
            }
        )
    }

    // MARK: - Shutter row

    private var shutterRow: some View {
        HStack {
            // Thumbnail (last photo)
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
            .padding(.leading, 24)

            Spacer()

            if manager.isRecording {
                // Pause / stop / still-photo while recording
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
                Spacer()
                Button {
                    manager.stopRecording()
                } label: {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.red)
                        .frame(width: 28, height: 28)
                        .frame(width: 68, height: 68)
                        .background(Color.clear)
                        .overlay(Circle().stroke(Color.white, lineWidth: 3).frame(width: 68, height: 68))
                }
                Spacer()
                Button {
                    manager.capturePhoto()
                } label: {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 44, height: 44)
                        .overlay(Circle().stroke(Color.black.opacity(0.4), lineWidth: 1))
                }
            } else {
                // Shutter button
                Button(action: {}) {
                    ZStack {
                        Circle()
                            .stroke(Color.white, lineWidth: 4)
                            .frame(width: 72, height: 72)
                        Circle()
                            .fill(manager.mode == .video || manager.mode == .slomo ? Color.red : Color.white)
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
                        // Swipe shutter left = burst
                        if value.translation.width < -40 && manager.mode == .photo {
                            manager.captureBurst()
                        }
                    }
                )
            }

            Spacer()

            // Flip camera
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
            .padding(.trailing, 24)
        }
        .padding(.bottom, 28)
    }

    private func shutterTapped() {
        guard Date() > suppressTapUntil else { return }
        switch manager.mode {
        case .photo, .portrait:
            manager.capturePhoto()
        case .video, .slomo:
            if manager.isRecording { manager.stopRecording() }
            else { manager.startRecording() }
        }
    }

    // MARK: - Tray

    private var tray: some View {
        VStack(spacing: 0) {
            // Tab icons
            HStack(spacing: 24) {
                ForEach(trayTabs(for: manager.mode), id: \.self) { tab in
                    Button {
                        trayTab = tab
                    } label: {
                        Image(systemName: tab.icon)
                            .font(.system(size: 18))
                            .foregroundColor(trayTab == tab ? .yellow : .white)
                    }
                }
            }
            .padding(.vertical, 10)

            Divider().background(Color.white.opacity(0.3))

            trayContent
                .padding(.vertical, 12)
        }
        .background(Color.black.opacity(0.75))
    }

    private func trayTabs(for mode: CameraMode) -> [TrayTab] {
        switch mode {
        case .photo:
            return [.styles, .aspect, .timer, .flash, .exposure, .night]
        case .video:
            return [.resolution, .exposure]
        case .portrait:
            return [.lighting, .depth, .exposure, .flash]
        case .slomo:
            return [.exposure]
        }
    }

    @ViewBuilder
    private var trayContent: some View {
        switch trayTab {
        case .styles:
            StylesPickerView(manager: manager)
        case .aspect:
            HStack(spacing: 20) {
                ForEach(AspectRatio.allCases, id: \.self) { ratio in
                    Button(ratio.rawValue) { manager.aspect = ratio }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(manager.aspect == ratio ? .yellow : .white)
                }
            }
        case .timer:
            HStack(spacing: 20) {
                ForEach([0, 3, 5, 10], id: \.self) { seconds in
                    Button(seconds == 0 ? "Off" : "\(seconds)s") { manager.timerSeconds = seconds }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(manager.timerSeconds == seconds ? .yellow : .white)
                }
            }
        case .flash:
            HStack(spacing: 20) {
                ForEach(FlashMode.allCases, id: \.self) { mode in
                    Button(mode.rawValue.capitalized) { manager.setFlash(mode) }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(manager.flashMode == mode ? .yellow : .white)
                }
            }
        case .exposure:
            HStack(spacing: 12) {
                Image(systemName: "sun.min.fill").foregroundColor(.white)
                Slider(value: Binding(
                    get: { manager.exposureBias },
                    set: { manager.setExposureBias($0) }
                ), in: -2...2, step: 0.1)
                .accentColor(.yellow)
                Image(systemName: "sun.max.fill").foregroundColor(.white)
            }
            .padding(.horizontal, 16)
        case .night:
            HStack(spacing: 12) {
                Image(systemName: "moon.fill")
                    .foregroundColor(manager.nightModeEnabled ? .yellow : .white)
                Toggle("Night Mode", isOn: Binding(
                    get: { manager.nightModeEnabled },
                    set: { manager.setNightMode($0) }
                ))
                .foregroundColor(.white)
                Text("approximation")
                    .font(.system(size: 10))
                    .foregroundColor(.gray)
            }
            .padding(.horizontal, 16)
        case .resolution:
            VStack(spacing: 10) {
                HStack(spacing: 20) {
                    ForEach(["HD", "4K"], id: \.self) { res in
                        Button(res) { manager.setVideoFormat(resolution: res, fps: manager.videoFPS) }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(manager.videoResolution == res ? .yellow : .white)
                    }
                }
                HStack(spacing: 20) {
                    ForEach([24, 30, 60], id: \.self) { fps in
                        Button("\(fps) fps") { manager.setVideoFormat(resolution: manager.videoResolution, fps: fps) }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(manager.videoFPS == fps ? .yellow : .white)
                    }
                }
            }
        case .lighting:
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(PortraitLighting.allCases, id: \.self) { effect in
                        Button(effect.rawValue) { manager.portraitLighting = effect }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(manager.portraitLighting == effect ? .yellow : .white)
                    }
                }
                .padding(.horizontal, 16)
            }
        case .depth:
            HStack(spacing: 12) {
                Text("ƒ \(String(format: "%.1f", manager.portraitDepth))")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 44)
                Slider(value: $manager.portraitDepth, in: 1.4...16, step: 0.2)
                    .accentColor(.yellow)
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Helpers

    private func formattedTime(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private func updateStyleApplier() {
        if manager.mode == .video || manager.mode == .slomo {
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

// MARK: - Tray tabs

enum TrayTab: String, CaseIterable {
    case styles, aspect, timer, flash, exposure, night, resolution, lighting, depth

    var icon: String {
        switch self {
        case .styles: return "paintpalette"
        case .aspect: return "rectangle"
        case .timer: return "timer"
        case .flash: return "bolt.fill"
        case .exposure: return "sun.max"
        case .night: return "moon.fill"
        case .resolution: return "video"
        case .lighting: return "lightbulb"
        case .depth: return "f.cursive"
        }
    }
}

// MARK: - Focus box + grid

struct FocusBoxView: View {
    @ObservedObject var manager: CameraManager
    let point: CGPoint
    let size: CGSize
    @Binding var exposureDragStart: Float

    var body: some View {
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
        .position(x: point.x * size.width, y: point.y * size.height)
        .onAppear { exposureDragStart = manager.exposureBias }
        .onTapGesture {
            // Tap the box to clear focus.
            manager.unlockFocusAndExposure()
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
        .ignoresSafeArea()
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
                    Text("Portrait blur and lighting are depth-based approximations.")
                    Text("Night Mode is a long-exposure approximation, not Apple's multi-frame pipeline.")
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
