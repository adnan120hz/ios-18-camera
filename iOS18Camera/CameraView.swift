import SwiftUI

/// iOS 18 Camera UI — Phase 1.2 + Photographic Styles (iPhone 16
/// generation on every device: 15 styles in Undertones + Moods,
/// applied to the live preview as SwiftUI view modifiers, tone/color
/// pad + intensity slider). The preview is the 1.2
/// AVCaptureVideoPreviewLayer implementation — the Metal-filtered
/// pipeline (AVCaptureVideoDataOutput → CIContext → MTKView) froze
/// the phone on launch and was removed.
/// Matched to the real Camera app on the user's phone: distinct
/// top-bar circle styles, single zoom indicator with a zoom dial,
/// dotted shutter ring for Time-Lapse / Slo-Mo, video quality
/// labels, Pano guide, Portrait lighting, per-mode controls row.
/// Black viewfinder sized by the selected aspect ratio (4:3
/// letterboxed, 16:9 taller, 1:1 square). No photo/video capture
/// yet — the shutter animates and the video timer counts, but nothing
/// is saved.
struct CameraView: View {
    @StateObject private var manager = CameraManager()
    @State private var photoFlash = false
    @State private var selectedControl: ControlKind?
    /// Centered style in the picker strip (drives the live preview
    /// while swiping, and is scrolled to on tap / on open).
    @State private var pickerScrollID: String?

    private enum ControlKind: String, CaseIterable {
        case flash, night, livePhoto, aspect, timer, styles, exposure
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Live preview, sized by the selected aspect ratio and
            // centered vertically (4:3 letterboxed with black bars
            // top/bottom, 16:9 taller, 1:1 square). The top bar and
            // bottom controls sit in the black areas.
            GeometryReader { geo in
                // The style effect is SwiftUI view modifiers on the
                // preview itself (saturation / brightness / contrast /
                // warm-cool tint) — cheap GPU-composited view effects,
                // no per-frame filtering. Standard = identity, B&W
                // styles resolve to saturation 0. Updates live while
                // swiping styles or dragging the tone/color pad.
                CameraPreviewView(session: manager.session)
                    .saturation(manager.styleParams.saturation)
                    .brightness(manager.styleParams.brightness)
                    .contrast(manager.styleParams.contrast)
                    .colorMultiply(manager.styleParams.swiftUITint)
                    .frame(
                        width: geo.size.width,
                        height: geo.size.width / manager.portraitAspect
                    )
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    .clipped()

                // Zoom dial overlay, anchored to the preview's bottom
                // edge, shown while the zoom is being adjusted.
                if manager.showZoomDial {
                    ZoomDialView(manager: manager)
                        .frame(width: geo.size.width, height: 190)
                        .position(
                            x: geo.size.width / 2,
                            y: geo.size.height / 2
                                + (geo.size.width / manager.portraitAspect) / 2 - 95
                        )
                        .transition(.opacity)
                        .animation(.easeInOut(duration: 0.2), value: manager.showZoomDial)
                }

                // Panorama guide overlay, centered on the preview.
                if manager.mode == .pano {
                    panoGuide
                        .frame(width: geo.size.width)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
            }
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.3), value: manager.aspectRatio)
            .animation(.easeInOut(duration: 0.2), value: manager.showZoomDial)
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
                                manager.stylesPickerOpen = false
                                manager.customizePadOpen = false
                            }
                        }
                    }
            )

            VStack(spacing: 0) {
                // The real Camera app hides the top bar in Pano and
                // Time-Lapse (full-bleed viewfinder).
                if manager.mode != .pano && manager.mode != .timeLapse {
                    topBar
                }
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

            // Customize tone/color pad overlay (Styles picker).
            if manager.customizePadOpen {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture { manager.customizePadOpen = false }
                styleCustomizePad
            }
        }
        .onAppear { manager.start() }
        .onDisappear { manager.stop() }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack {
            // Left: flash in a THIN WHITE CIRCLE OUTLINE.
            Button { manager.cycleFlash() } label: {
                ZStack {
                    Circle()
                        .stroke(Color.white, lineWidth: 1.5)
                        .frame(width: 36, height: 36)
                    Image(systemName: manager.flashMode.iconName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)

            Spacer()

            // Center: chevron in a DARK FILLED circle (photo family)
            // or the recording timer (video family).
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
                        if !manager.controlsExpanded {
                            manager.stylesPickerOpen = false
                            manager.customizePadOpen = false
                        }
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.18))
                            .frame(width: 36, height: 36)
                        Image(systemName: manager.controlsExpanded ? "chevron.down" : "chevron.up")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(manager.controlsExpanded ? Color.cameraYellow : .white)
                    }
                    .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            // Right: Live Photo in a THIN DOTTED CIRCLE OUTLINE (photo
            // family), depth "f" in a thin outline (Portrait), or the
            // format label (video family).
            if manager.mode.isVideoFamily {
                Text(manager.formatLabel)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 64, alignment: .trailing)
            } else if manager.mode == .portrait {
                Button { /* Phase 2: depth control */ } label: {
                    ZStack {
                        Circle()
                            .stroke(Color.white, lineWidth: 1.5)
                            .frame(width: 36, height: 36)
                        Text("f")
                            .font(.system(size: 19, weight: .medium, design: .serif))
                            .italic()
                            .foregroundStyle(.white)
                    }
                    .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
            } else {
                Button { manager.livePhotoOn.toggle() } label: {
                    ZStack {
                        Circle()
                            .stroke(Color.white, style: StrokeStyle(lineWidth: 1.5, dash: [2, 2.5]))
                            .frame(width: 36, height: 36)
                        Image(systemName: manager.livePhotoOn ? "livephoto" : "livephoto.slash")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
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

            Button { manager.dismissStylesOnboarding(openPicker: true) } label: {
                Text("Try It")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 9)
                    .background(Color.cameraYellow, in: Capsule())
            }

            Button { manager.dismissStylesOnboarding(openPicker: false) } label: {
                Text("Set Up Later")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.cameraYellow)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Panorama guide (Pano mode only)

    private var panoGuide: some View {
        VStack(spacing: 14) {
            ZStack(alignment: .leading) {
                // Yellow horizontal guide line across the viewfinder.
                Rectangle()
                    .fill(Color.cameraYellow)
                    .frame(height: 2)
                HStack(spacing: 18) {
                    // Small thumbnail strip (mini preview of the pano so far).
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(white: 0.28))
                        .frame(width: 64, height: 96)
                        .overlay(
                            Image(systemName: "photo")
                                .font(.system(size: 16))
                                .foregroundStyle(.white.opacity(0.65))
                        )
                    Image(systemName: "arrow.right")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                }
                .padding(.leading, 16)
            }
            .frame(height: 96)
            Text("Move iPhone continuously when taking a Panorama.")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background(Color.black.opacity(0.35))
        }
    }

    // MARK: - Bottom area

    private var bottomArea: some View {
        VStack(spacing: 12) {
            if manager.mode == .portrait {
                if !manager.controlsExpanded {
                    portraitLightingRow
                }
            } else if !manager.showZoomDial {
                // The zoom dial replaces the indicator while adjusting.
                zoomIndicator
            }

            if manager.controlsExpanded {
                controlsRow
                if selectedControl == .exposure {
                    exposureSlider
                }
            }
            // The styles picker sits where the mode selector was
            // (under the controls row when it is open).
            if manager.stylesPickerOpen {
                stylesPicker
            } else if !manager.controlsExpanded {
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

    // MARK: - Zoom indicator (single dark circle, lower viewfinder)

    /// Tap to cycle 0.5x -> 1x -> 2x; the zoom dial appears while
    /// adjusting. Hidden in Portrait (lighting row takes its place)
    /// and while the dial is showing.
    private var zoomIndicator: some View {
        Button { manager.cycleZoom() } label: {
            ZStack {
                Circle()
                    .fill(Color.black.opacity(0.45))
                    .frame(width: 56, height: 56)
                Text(manager.zoomFactorString)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Portrait lighting (Portrait mode only)

    private var portraitLightingRow: some View {
        VStack(spacing: 10) {
            Text(CameraManager.portraitLightingNames[manager.portraitLighting])
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color.cameraYellow, in: RoundedRectangle(cornerRadius: 5))
            HStack(spacing: 22) {
                Button { manager.portraitLighting = 0 } label: {
                    Image(systemName: "cube")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(manager.portraitLighting == 0 ? Color.cameraYellow : .white.opacity(0.85))
                }
                .buttonStyle(.plain)
                ForEach(1..<CameraManager.portraitLightingNames.count, id: \.self) { idx in
                    Button { manager.portraitLighting = idx } label: {
                        Circle()
                            .fill(manager.portraitLighting == idx ? Color.cameraYellow : Color.white.opacity(0.35))
                            .frame(width: 13, height: 13)
                            .overlay(Circle().stroke(Color.white.opacity(0.65), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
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

    // MARK: - Controls row (expanded, per-mode tool set)

    /// Tools shown in the expanded controls row. Photo family gets the
    /// full set (flash, Night mode, Live Photo, aspect, timer, Styles,
    /// exposure); video family and Pano get flash / exposure / timer.
    private var controlToolsForMode: [ControlKind] {
        switch manager.mode {
        case .photo, .portrait, .spatial:
            return [.flash, .night, .livePhoto, .aspect, .timer, .styles, .exposure]
        default:
            return [.flash, .exposure, .timer]
        }
    }

    private var controlsRow: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            ForEach(controlToolsForMode, id: \.self) { kind in
                controlToolButton(kind)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func controlToolButton(_ kind: ControlKind) -> some View {
        switch kind {
        case .flash:
            controlButtonShell(isActive: manager.flashMode != .off) {
                selectedControl = .flash
                manager.cycleFlash()
            } content: {
                Image(systemName: manager.flashMode.iconName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(manager.flashMode != .off ? Color.cameraYellow : .white)
            }
        case .night:
            controlButtonShell(isActive: manager.nightModeOn) {
                selectedControl = .night
                manager.nightModeOn.toggle()
            } content: {
                Image(systemName: "moon")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(manager.nightModeOn ? Color.cameraYellow : .white)
            }
        case .livePhoto:
            controlButtonShell(isActive: manager.livePhotoOn) {
                selectedControl = .livePhoto
                manager.livePhotoOn.toggle()
            } content: {
                Image(systemName: manager.livePhotoOn ? "livephoto" : "livephoto.slash")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(manager.livePhotoOn ? Color.cameraYellow : .white)
            }
        case .aspect:
            controlButtonShell(isActive: false) {
                selectedControl = .aspect
                manager.cycleAspectRatio()
            } content: {
                Text(manager.aspectRatio)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }
        case .timer:
            controlButtonShell(isActive: manager.timerSeconds > 0) {
                selectedControl = .timer
                manager.cycleTimer()
            } content: {
                Image(systemName: "timer")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(manager.timerSeconds > 0 ? Color.cameraYellow : .white)
            }
        case .styles:
            controlButtonShell(isActive: manager.stylesSelected) {
                selectedControl = .styles
                withAnimation(.easeInOut(duration: 0.2)) {
                    manager.stylesPickerOpen.toggle()
                    if manager.stylesPickerOpen {
                        manager.customizePadOpen = false
                        pickerScrollID = manager.selectedStyleID
                    }
                }
            } content: {
                stylesIcon
            }
        case .exposure:
            controlButtonShell(isActive: selectedControl == .exposure) {
                selectedControl = selectedControl == .exposure ? nil : .exposure
            } content: {
                Image(systemName: "plusminus")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(selectedControl == .exposure ? Color.cameraYellow : .white)
            }
        }
    }

    /// Dark filled circle shell shared by every controls-row tool (40pt,
    /// so all 7 photo-family tools fit the screen width).
    private func controlButtonShell<Content: View>(
        isActive: Bool,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(isActive ? 0.32 : 0.15))
                    .frame(width: 40, height: 40)
                content()
            }
        }
        .buttonStyle(.plain)
    }

    /// Photographic Styles icon: two overlapping circles (as in the
    /// real Camera app's controls row).
    private var stylesIcon: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.85), lineWidth: 1.8)
                .frame(width: 15, height: 15)
                .offset(x: -3.5, y: -3)
            Circle()
                .stroke(manager.stylesSelected ? Color.cameraYellow : Color.white.opacity(0.85), lineWidth: 1.8)
                .frame(width: 15, height: 15)
                .offset(x: 3.5, y: 3)
        }
        .frame(width: 24, height: 24)
    }

    // MARK: - Photographic Styles picker (iPhone 16 generation)

    /// Horizontal swipe strip of style thumbnails over the live
    /// preview: Undertones on the left, Moods on the right. Swiping
    /// the strip previews each style live on the viewfinder (the
    /// centered style becomes the selected one); tapping a thumbnail
    /// selects it too. Opened from the Styles button in the controls
    /// row (or from the onboarding "Try It").
    private var stylesPicker: some View {
        VStack(spacing: 6) {
            // Header: selected style name + group, Customize, close.
            HStack(spacing: 8) {
                Text(manager.selectedStyle.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                Text(manager.selectedStyle.group.rawValue)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                Button {
                    manager.customizePadOpen = true
                } label: {
                    Text("Customize")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.cameraYellow)
                }
                .buttonStyle(.plain)
                Button {
                    manager.stylesPickerOpen = false
                    manager.customizePadOpen = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.15), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(PhotoStyle.all) { style in
                        styleThumbnail(style)
                        // Divider between the Undertones and the Moods.
                        if style.id == "amber" {
                            Rectangle()
                                .fill(Color.white.opacity(0.3))
                                .frame(width: 1, height: 56)
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20)
            }
            .scrollPosition(id: $pickerScrollID)
            .scrollTargetBehavior(.viewAligned)
            .onChange(of: pickerScrollID) { _, newID in
                if let newID {
                    manager.selectStyle(PhotoStyle.byID(newID))
                }
            }
            .onAppear {
                pickerScrollID = manager.selectedStyleID
            }
        }
    }

    /// One style thumbnail: a gradient swatch in the style's colors
    /// with the name underneath. Selected = yellow ring + yellow name.
    private func styleThumbnail(_ style: PhotoStyle) -> some View {
        let isSelected = manager.selectedStyleID == style.id
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                pickerScrollID = style.id
                manager.selectStyle(style)
            }
        } label: {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 9)
                    .fill(
                        LinearGradient(
                            colors: style.swatch,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 62, height: 62)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9)
                            .stroke(
                                isSelected ? Color.cameraYellow : Color.white.opacity(0.25),
                                lineWidth: isSelected ? 2.5 : 1
                            )
                    )
                Text(style.name)
                    .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? Color.cameraYellow : .white.opacity(0.85))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(width: 66)
            }
        }
        .buttonStyle(.plain)
        .id(style.id)
    }

    // MARK: - Customize tone/color pad

    /// Square tone/color pad + intensity slider + reset, over the
    /// viewfinder. Drag vertically for Tone (up = brighter), drag
    /// horizontally for Color (right = warmer). The live preview
    /// updates while dragging. Tap outside (or Done) to close.
    private var styleCustomizePad: some View {
        VStack(spacing: 14) {
            Text("Customize — \(manager.selectedStyle.name)")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)

            // 2D pad: horizontal cool -> warm, vertical dark -> light.
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.45, green: 0.55, blue: 0.75),
                        Color(red: 0.55, green: 0.55, blue: 0.55),
                        Color(red: 0.85, green: 0.65, blue: 0.35),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                LinearGradient(
                    colors: [Color.white.opacity(0.35), Color.clear, Color.black.opacity(0.45)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                // Position dot for the current tone/color.
                Circle()
                    .fill(Color.white)
                    .frame(width: 22, height: 22)
                    .shadow(color: .black.opacity(0.4), radius: 3)
                    .position(
                        x: (manager.styleColor + 1) / 2 * 260,
                        y: (1 - manager.styleTone) / 2 * 260
                    )
            }
            .frame(width: 260, height: 260)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        manager.styleColor = min(max((value.location.x / 260) * 2 - 1, -1), 1)
                        manager.styleTone = min(max(1 - (value.location.y / 260) * 2, -1), 1)
                    }
            )

            // Intensity slider.
            HStack(spacing: 12) {
                Text("Intensity")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                Slider(value: $manager.styleIntensity, in: 0...1)
                    .tint(Color.cameraYellow)
                Text("\(Int(manager.styleIntensity * 100))%")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .frame(width: 40, alignment: .trailing)
            }

            HStack {
                Button("Reset") {
                    manager.resetStyleAdjustments()
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.cameraYellow)
                .buttonStyle(.plain)
                Spacer()
                Button("Done") {
                    manager.customizePadOpen = false
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(Color.cameraYellow, in: Capsule())
                .buttonStyle(.plain)
            }
        }
        .padding(20)
        .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 28)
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
        .onChange(of: manager.exposure) { _, _ in manager.applyExposure() }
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
                if manager.mode.isVideoFamily {
                    // Dotted white ring for Time-Lapse / Slo-Mo,
                    // plain ring for Video / Cinematic.
                    if manager.mode == .timeLapse || manager.mode == .sloMo {
                        Circle()
                            .stroke(Color.white, style: StrokeStyle(lineWidth: 3, dash: [2, 5]))
                            .frame(width: 80, height: 80)
                    } else {
                        Circle()
                            .stroke(Color.white, lineWidth: 4)
                            .frame(width: 72, height: 72)
                    }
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
                        .stroke(Color.white, lineWidth: 4)
                        .frame(width: 72, height: 72)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 58, height: 58)
                }
            }
        }
        .buttonStyle(ScaleButtonStyle())
    }

    // Flip camera in a DARK FILLED circle (bottom-right), as in the
    // real Camera app.
    private var flipButton: some View {
        Button { manager.switchCamera() } label: {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 48, height: 48)
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 22))
                    .foregroundStyle(.white)
            }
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

// MARK: - Zoom dial

/// Semicircular zoom dial over the lower viewfinder, as in the real
/// Camera app: an arc with tick marks, the current zoom in yellow with
/// a yellow pointer triangle, and focal-length labels (26 MM / 52 MM).
/// Drag horizontally to adjust the zoom (0.5x–10x, log scale); the
/// dial hides shortly after the last adjustment.
struct ZoomDialView: View {
    @ObservedObject var manager: CameraManager
    @State private var dragStartFactor: Double?

    private static let minLog = log2(0.5)    // -1
    private static let maxLog = log2(10.0)   // ~3.32
    private static let startAngle = -154.0   // degrees
    private static let sweep = 128.0         // degrees

    private func angle(for factor: Double) -> Double {
        let clamped = min(max(factor, 0.5), 10)
        let t = (log2(clamped) - Self.minLog) / (Self.maxLog - Self.minLog)
        return Self.startAngle + t * Self.sweep
    }

    var body: some View {
        Canvas { context, size in
            let cx = size.width / 2
            let cy = size.height + 55
            let radius = size.height + 27
            func point(angleDegrees: Double, r: CGFloat) -> CGPoint {
                let a = angleDegrees * .pi / 180
                return CGPoint(x: cx + r * CGFloat(cos(a)), y: cy + r * CGFloat(sin(a)))
            }

            // Arc.
            var arc = Path()
            arc.addArc(
                center: CGPoint(x: cx, y: cy), radius: radius,
                startAngle: .degrees(Self.startAngle),
                endAngle: .degrees(Self.startAngle + Self.sweep),
                clockwise: false
            )
            context.stroke(arc, with: .color(.white.opacity(0.9)), lineWidth: 1.5)

            // Tick marks (log-spaced, quarter-octave steps).
            var z = 0.5
            while z <= 10.001 {
                let a = angle(for: z)
                let major = [0.5, 1.0, 2.0, 5.0, 10.0].contains(where: { abs($0 - z) < 0.02 })
                let len: CGFloat = major ? 18 : 10
                var tick = Path()
                tick.move(to: point(angleDegrees: a, r: radius))
                tick.addLine(to: point(angleDegrees: a, r: radius - len))
                context.stroke(
                    tick,
                    with: .color(.white.opacity(major ? 0.95 : 0.65)),
                    lineWidth: major ? 2 : 1.2
                )
                z *= pow(2.0, 0.25)
            }

            // Number labels (hidden when the current zoom sits on them).
            for (value, text) in [(1.0, "1"), (2.0, "2"), (10.0, "10")] {
                if abs(log2(value) - log2(manager.zoomFactor)) > 0.2 {
                    context.draw(
                        Text(text)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(.white),
                        at: point(angleDegrees: angle(for: value), r: radius - 34)
                    )
                }
            }

            // Focal-length labels.
            for (value, text) in [(1.0, "26 MM"), (2.0, "52 MM")] {
                context.draw(
                    Text(text)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white.opacity(0.75)),
                    at: point(angleDegrees: angle(for: value), r: radius - 56)
                )
            }

            // Current zoom: yellow pointer triangle on the arc (tip
            // pointing inward) + yellow value just inside it.
            let currentAngle = angle(for: manager.zoomFactor)
            let aRad = currentAngle * .pi / 180
            let dir = CGPoint(x: CGFloat(cos(aRad)), y: CGFloat(sin(aRad)))
            let side = CGPoint(x: -dir.y, y: dir.x)
            let tip = point(angleDegrees: currentAngle, r: radius - 12)
            let base = point(angleDegrees: currentAngle, r: radius)
            var tri = Path()
            tri.move(to: tip)
            tri.addLine(to: CGPoint(x: base.x + side.x * 7, y: base.y + side.y * 7))
            tri.addLine(to: CGPoint(x: base.x - side.x * 7, y: base.y - side.y * 7))
            tri.closeSubpath()
            context.fill(tri, with: .color(Color.cameraYellow))
            context.draw(
                Text(manager.zoomFactorString)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(Color.cameraYellow),
                at: point(angleDegrees: currentAngle, r: radius - 34)
            )
        }
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    if dragStartFactor == nil { dragStartFactor = manager.zoomFactor }
                    let start = dragStartFactor ?? 1
                    let newLog = log2(start) + Double(value.translation.width) / 180.0
                    manager.setZoomFactor(pow(2.0, newLog))
                }
                .onEnded { _ in
                    dragStartFactor = nil
                    manager.pokeZoomDial()
                }
        )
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
