import SwiftUI

/// iOS 18 Camera UI — Phase 1 (refined to match the real iOS 18 Camera).
/// Black viewfinder sized by the selected aspect ratio (4:3 letterboxed,
/// 16:9 taller, 1:1 square), plain top-bar icons with no backgrounds,
/// scrollable mode selector, shutter / square thumbnail / plain flip row,
/// video timer + plain zoom text, Photographic Styles onboarding, and the
/// expandable controls row (all 6 tools fit). No photo/video capture yet —
/// the shutter animates and the video timer counts, but nothing is saved.
struct CameraView: View {
    @StateObject private var manager = CameraManager()
    @State private var photoFlash = false
    @State private var selectedControl: ControlKind?

    private enum ControlKind {
        case flash, night, styles, aspect, exposure, timer
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Live preview, sized by the selected aspect ratio and centered
            // vertically (4:3 letterboxed with black bars top/bottom,
            // 16:9 taller, 1:1 square). Black if no camera permission.
            // The top bar and bottom controls sit in the black areas.
            GeometryReader { geo in
                CameraPreviewView(session: manager.session)
                    .frame(
                        width: geo.size.width,
                        height: geo.size.width / manager.portraitAspect
                    )
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    .clipped()
            }
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.3), value: manager.aspectRatio)
            .gesture(
                DragGesture(minimumDistance: 20, coordinateSpace: .local)
                    .onEnded { value in
                        // Swipe up on the viewfinder opens the controls
                        // menu, swipe down closes it — like iOS Camera.
                        if value.translation.height < -30 {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                manager.controlsExpanded = true
                            }
                        } else if value.translation.height > 30 {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                manager.controlsExpanded = false
                            }
                        }
                    }
            )

            VStack(spacing: 0) {
                topBar
                Spacer()
                if manager.mode == .photo && manager.showStylesOnboarding {
                    stylesOnboarding
                    Spacer()
                }
                bottomArea
            }

            // Photo shutter flash (Phase 1 visual only).
            Color.white
                .opacity(photoFlash ? 0.85 : 0)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .onAppear { manager.start() }
        .onDisappear { manager.stop() }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack {
            // Left: flash (plain glyph, no background circle).
            Button { manager.cycleFlash() } label: {
                Image(systemName: manager.flashMode.iconName)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)

            Spacer()

            // Center: chevron (photo family) or recording timer (video family).
            if manager.mode.isVideoFamily {
                Text(manager.isRecording ? manager.recordingTimeString : "00:00:00")
                    .font(.system(size: 17, weight: .semibold, design: .monospaced))
                    .foregroundStyle(manager.isRecording ? .red : .white)
                    .onTapGesture {
                        // The timer doubles as the controls toggle in video
                        // modes, where the chevron is replaced by the timer.
                        withAnimation(.easeInOut(duration: 0.2)) {
                            manager.controlsExpanded.toggle()
                        }
                    }
            } else {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        manager.controlsExpanded.toggle()
                    }
                } label: {
                    // Plain chevron glyph, no background circle.
                    Image(systemName: manager.controlsExpanded ? "chevron.down" : "chevron.up")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            // Right: Night mode + Photographic Styles (photo) or format (video).
            if manager.mode.isVideoFamily {
                Text(manager.formatLabel)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 64, alignment: .trailing)
            } else {
                HStack(spacing: 22) {
                    Button { manager.nightModeOn.toggle() } label: {
                        Image(systemName: "moon")
                            .font(.system(size: 21))
                            .foregroundStyle(manager.nightModeOn ? Color.cameraYellow : .white)
                    }
                    .buttonStyle(.plain)
                    Button { manager.stylesSelected.toggle() } label: {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Color.cameraYellow)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    // MARK: - Photographic Styles onboarding (Photo mode, shown once)

    private var stylesOnboarding: some View {
        VStack(spacing: 18) {
            Text("Photographic Styles")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.white)

            Text("Personalize how you appear in photos with incredible nuance to get the exact look you want. Photographic Styles uses advanced scene understanding and adjusts specific colors in the scene, so you can express your creativity like never before.")
                .font(.system(size: 15))
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)

            Button { manager.showStylesOnboarding = false } label: {
                Text("Try It")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 9)
                    .background(Color.cameraYellow, in: Capsule())
            }

            Button { manager.showStylesOnboarding = false } label: {
                Text("Set Up Later")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.cameraYellow)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Bottom area

    private var bottomArea: some View {
        VStack(spacing: 12) {
            if manager.mode.isVideoFamily && !manager.controlsExpanded {
                zoomPills
            }

            if manager.controlsExpanded {
                controlsRow
                if selectedControl == .exposure {
                    exposureSlider
                }
            } else {
                modeSelector
            }

            HStack {
                thumbnailButton
                Spacer()
                shutterButton
                Spacer()
                flipButton
            }
            .padding(.horizontal, 30)
            .padding(.bottom, 6)
        }
    }

    // MARK: - Zoom (video family, plain text, no pill backgrounds)

    private var zoomPills: some View {
        HStack(spacing: 26) {
            ForEach(ZoomLevel.allCases, id: \.self) { level in
                Text(level.rawValue + "x")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(manager.zoom == level ? Color.cameraYellow : .white)
                    .onTapGesture { manager.setZoom(level) }
            }
        }
    }

    // MARK: - Mode selector

    private var modeSelector: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 30) {
                    ForEach(CameraMode.allCases) { mode in
                        Text(mode.rawValue)
                            .font(.system(size: 13, weight: manager.mode == mode ? .bold : .semibold))
                            .foregroundStyle(
                                manager.mode == mode
                                    ? Color.cameraYellow
                                    : Color.white.opacity(modeOpacity(for: mode))
                            )
                            .id(mode)
                            .onTapGesture {
                                withAnimation(.easeInOut(duration: 0.25)) {
                                    manager.setMode(mode)
                                    proxy.scrollTo(mode, anchor: .center)
                                }
                            }
                    }
                }
                .padding(.horizontal, 44)
            }
            .onChange(of: manager.mode) { _, newMode in
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(newMode, anchor: .center)
                }
            }
            .onAppear {
                DispatchQueue.main.async {
                    proxy.scrollTo(manager.mode, anchor: .center)
                }
            }
        }
        .frame(height: 28)
    }

    /// Inactive modes fade with distance from the active one.
    private func modeOpacity(for mode: CameraMode) -> Double {
        let all = CameraMode.allCases
        guard let activeIdx = all.firstIndex(of: manager.mode),
              let idx = all.firstIndex(of: mode) else { return 1 }
        switch abs(activeIdx - idx) {
        case 0: return 1
        case 1: return 0.9
        case 2: return 0.55
        default: return 0.35
        }
    }

    // MARK: - Controls row (expanded, all 6 fit the screen width)

    private var controlsRow: some View {
        HStack(spacing: 12) {
            controlButton(
                kind: .flash,
                icon: manager.flashMode.iconName,
                isActive: manager.flashMode != .off
            ) {
                selectedControl = .flash
                manager.cycleFlash()
            }

            controlButton(
                kind: .night,
                icon: "moon",
                isActive: manager.nightModeOn
            ) {
                selectedControl = .night
                manager.nightModeOn.toggle()
            }

            controlButton(
                kind: .styles,
                icon: "square.grid.2x2",
                isActive: manager.stylesSelected
            ) {
                selectedControl = .styles
                manager.stylesSelected.toggle()
            }

            controlButton(
                kind: .aspect,
                label: manager.aspectRatio,
                isActive: false
            ) {
                selectedControl = .aspect
                manager.cycleAspectRatio()
            }

            controlButton(
                kind: .exposure,
                icon: "plusminus",
                isActive: selectedControl == .exposure
            ) {
                selectedControl = selectedControl == .exposure ? nil : .exposure
            }

            controlButton(
                kind: .timer,
                icon: "timer",
                isActive: manager.timerSeconds > 0
            ) {
                selectedControl = .timer
                manager.cycleTimer()
            }
        }
    }

    private func controlButton(
        kind: ControlKind,
        icon: String? = nil,
        label: String? = nil,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(isActive ? 0.32 : 0.15))
                    .frame(width: 44, height: 44)
                if let label {
                    Text(label)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isActive ? Color.cameraYellow : .white)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var exposureSlider: some View {
        HStack(spacing: 12) {
            Image(systemName: "sun.min.fill")
                .foregroundStyle(.white.opacity(0.7))
            Slider(value: $manager.exposure, in: -2...2, step: 0.1)
                .tint(Color.cameraYellow)
            Image(systemName: "sun.max.fill")
                .foregroundStyle(.white.opacity(0.7))
            Text(String(format: "%+.1f", manager.exposure))
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 38, alignment: .trailing)
        }
        .padding(.horizontal, 28)
    }

    // MARK: - Shutter row

    // Square last-photo thumbnail (slightly rounded corners), not a circle.
    private var thumbnailButton: some View {
        Button {
            // Phase 2: open the photo library.
        } label: {
            RoundedRectangle(cornerRadius: 5)
                .fill(Color(white: 0.28))
                .frame(width: 44, height: 44)
                .overlay(
                    Image(systemName: "photo")
                        .font(.system(size: 16))
                        .foregroundStyle(.white.opacity(0.65))
                )
        }
        .buttonStyle(.plain)
    }

    private var shutterButton: some View {
        Button { shutterTapped() } label: {
            ZStack {
                Circle()
                    .stroke(Color.white, lineWidth: 4)
                    .frame(width: 72, height: 72)
                if manager.mode.isVideoFamily {
                    if manager.isRecording {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.red)
                            .frame(width: 28, height: 28)
                    } else {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 58, height: 58)
                    }
                } else {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 58, height: 58)
                }
            }
        }
        .buttonStyle(ScaleButtonStyle())
    }

    // Plain flip-camera glyph, no circle background.
    private var flipButton: some View {
        Button { manager.switchCamera() } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 24))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
        }
        .buttonStyle(.plain)
    }

    private func shutterTapped() {
        if manager.mode.isVideoFamily {
            manager.toggleRecording()
        } else {
            // Photo: white flash only in Phase 1 (no capture yet).
            withAnimation(.easeOut(duration: 0.12)) { photoFlash = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                withAnimation(.easeOut(duration: 0.2)) { photoFlash = false }
            }
        }
    }
}

// MARK: - Helpers

extension Color {
    /// iOS 18 Camera active-mode yellow (#FFD60A).
    static let cameraYellow = Color(red: 1.0, green: 0.84, blue: 0.04)
}

/// Press-down scale for the shutter button.
struct ScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1.0)
            .animation(.easeInOut(duration: 0.12), value: configuration.isPressed)
    }
}
