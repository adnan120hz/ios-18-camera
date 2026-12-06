import SwiftUI

/// iOS 18 Camera UI — full overhaul, matched to the real Camera app
/// (measured from the reference photos/videos):
/// - Per-mode geometry: Photo 4:3 is a letterboxed box (top bar
///   114 pt, bottom black 210 pt); Video/Slo-Mo/Time-Lapse/Cinematic/
///   Pano/Spatial and Photo 16:9 are a 16:9 box (top bar 78 pt,
///   preview ends at 771 pt on a 390x844 screen, mode selector +
///   shutter float over its lower part, bottom 73 pt pure black).
///   The preview is top-anchored, never vertically centered, and
///   shifts up ~18 pt when the controls open.
/// - Zoom pills per iPhone series (from the device's real lenses),
///   above the mode carousel; the radial dial appears only on
///   long-press of a pill.
/// - Controls row, iPhone 16 style: flash, live, styles (pad icon),
///   aspect, exposure, timer — no Night button (Night is automatic).
/// - Photographic Styles (iPhone 16 generation, 15 styles) with LIVE
///   thumbnails, picker + customize pad in the bottom black area.
/// - Tap-to-focus (yellow box + sun drag), long-press AE/AF Lock,
///   Action Mode, timer countdown, macro flower icon.
/// The preview is the hardened Metal-filtered pipeline
/// (AVCaptureVideoDataOutput → CIContext → MTKView); no SwiftUI
/// modifiers on it. Photo/video capture is implemented
/// (AVCapturePhotoOutput + AVCaptureMovieFileOutput, saved to Photos
/// with the selected Photographic Style baked into the photo).
struct CameraView: View {
    @StateObject private var manager = CameraManager()
    @State private var photoFlash = false
    @State private var selectedControl: ControlKind?
    /// Centered style in the picker strip (drives the live preview
    /// while swiping, and is scrolled to on tap / on open).
    @State private var pickerScrollID: String?
    /// Current press location on the preview (for tap-to-focus and
    /// long-press AE/AF lock) + when the press started.
    @State private var pressLocation: CGPoint?
    @State private var pressStart: Date?
    /// Exposure value when the sun drag started.
    @State private var sunDragStartExposure: Double?

    private enum ControlKind: String, CaseIterable {
        case flash, styles, aspect, exposure, timer, actionMode
    }

    var body: some View {
        GeometryReader { geo in
            cameraBody(geo: geo)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.3), value: manager.aspectRatio)
        .animation(.easeInOut(duration: 0.3), value: manager.controlsExpanded)
        .animation(.easeInOut(duration: 0.2), value: manager.showZoomDial)
        .onAppear { manager.start() }
        .onDisappear { manager.stop() }
        .onChange(of: manager.capturePulse) { _, _ in
            // Shutter flash on every capture.
            withAnimation(.easeOut(duration: 0.12)) { photoFlash = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                withAnimation(.easeOut(duration: 0.2)) { photoFlash = false }
            }
        }
    }

    /// The camera screen for one geometry size. (A plain function, not
    /// a ViewBuilder — the preview rect is a local `let` here.)
    private func cameraBody(geo: GeometryProxy) -> some View {
        let rect = manager.previewRect(in: geo.size)
        return ZStack {
            Color.black.ignoresSafeArea()

            // Live preview, top-anchored per mode (see
            // manager.previewRect). The style effect is applied
            // per frame inside the Metal-filtered preview.
            CameraPreviewView(session: manager.session, manager: manager)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .clipped()
                .gesture(previewGestures(previewSize: rect.size))

            // Panorama guide overlay, centered on the preview.
            if manager.mode == .pano {
                panoGuide
                    .frame(width: rect.width)
                    .position(x: rect.midX, y: rect.midY)
            }

            // Portrait lighting (yellow pill + cube/circles), inside
            // the preview above the mode row — measured: pill center
            // 74 pt above the preview bottom, cube row 35 pt above
            // it. Never in the bottom black area.
            if manager.mode == .portrait && !manager.controlsExpanded && !manager.stylesPickerOpen && !manager.customizePadOpen {
                portraitLightingOverlay
                    .position(x: rect.midX, y: rect.maxY - 53)
            }

            // Zoom dial overlay (long-press on a pill only),
            // anchored to the preview's bottom edge.
            if manager.showZoomDial {
                ZoomDialView(manager: manager)
                    .frame(width: rect.width, height: 190)
                    .position(x: rect.midX, y: rect.maxY - 95)
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.2), value: manager.showZoomDial)
            }

            // Tap-to-focus box + sun, AE/AF Lock text, countdown.
            focusOverlay(in: rect)

            // Tone/color/intensity values at the top of the screen
            // while the customize pad is open.
            if manager.customizePadOpen {
                Text("Tone \(signed(manager.styleTone))  ·  Color \(signed(manager.styleColor))  ·  \(Int(manager.styleIntensity * 100))%")
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .position(x: geo.size.width / 2, y: manager.topBarHeight(for: geo.size) + 16)
            }

            VStack(spacing: 0) {
                topBar
                    .frame(height: manager.topBarHeight(for: geo.size))
                Spacer()
                bottomControls
                    // The bottom stack (mode row + shutter) sits at
                    // the SAME screen position in every mode — mode
                    // center 660 pt, shutter center 723.5 pt on a
                    // 390x844 screen — so it is lifted off the
                    // screen bottom in the 16:9 modes (where it
                    // floats over the preview's lower part) AND in
                    // the box modes (where it sits in the black area
                    // below the box), leaving the bottom ~87 pt
                    // black in box modes.
                    .padding(.bottom, bottomLift(for: geo.size, previewRect: rect))
            }
            // ROOT CAUSE of the misplaced stack (measured on device):
            // a VStack with a Spacer inside a ZStack sizes to its
            // content instead of filling the screen — the stack sat
            // ~110 pt too high in Photo (mode row 568-584 pt, shutter
            // center ~611 pt, instead of 651-668 / 723.5 pt) and the
            // mode + shutter rows fell off-screen in Video (only the
            // zoom pills visible). The bottomLift padding only shifts
            // the stack inside that already-short, centered VStack,
            // so it can never land at the reference positions.
            // Pinning the VStack to the GeometryReader size makes the
            // Spacer expand fully: top bar at y 0, stack bottom at
            // 763 pt (Photo) / ~762 pt (Video), mode center ~661 pt,
            // shutter center ~723.5 pt — the measured reference
            // positions in every mode. The preview rect is untouched
            // (it is already positioned absolutely from geo.size).
            .frame(width: geo.size.width, height: geo.size.height)

            // Photographic Styles onboarding (Photo mode, once).
            if manager.mode == .photo && manager.showStylesOnboarding {
                Color.black.opacity(0.75)
                    .ignoresSafeArea()
                stylesOnboarding
            }

            // Photo shutter flash overlay.
            Color.white
                .opacity(photoFlash ? 0.85 : 0)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        // Pin the whole screen to the GeometryReader size too — the
        // ZStack must not size itself to a subset of the screen
        // (same root cause as the VStack frame above).
        .frame(width: geo.size.width, height: geo.size.height)
    }

    /// Extra bottom padding for bottomControls: lifts the stack so
    /// its bottom ends ~81 pt above the screen bottom on a 390x844
    /// screen — the shutter row then ends at ~757 pt, the mode row
    /// at ~651-668 pt, in EVERY mode (measured: mode center 660 pt,
    /// shutter center 723.5 pt in Photo, Video, Slo-Mo, Time-Lapse,
    /// Pano and Portrait alike). The old code returned 0 in box
    /// modes, anchoring the stack to the screen bottom ~80 pt too
    /// low.
    private func bottomLift(for size: CGSize, previewRect rect: CGRect) -> CGFloat {
        let scale = size.height / 844
        if manager.isFullBleedMode {
            return size.height - rect.maxY + 9
        }
        return 81 * scale
    }

    private func signed(_ value: Double) -> String {
        String(format: "%+.2f", value)
    }

    // MARK: - Preview gestures (focus tap, AE/AF long-press, controls swipe)

    /// One composed gesture on the preview: a tap focuses, a
    /// long-press locks AE/AF, a vertical swipe opens/closes the
    /// controls. A tap is a quick, still touch (under 0.5 s, moved
    /// under 10 pt) — swipes and holds are not taps.
    private func previewGestures(previewSize: CGSize) -> some Gesture {
        let tapDrag = DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if pressStart == nil {
                    pressStart = Date()
                    pressLocation = value.location
                }
                pressLocation = value.location
            }
            .onEnded { value in
                defer { pressStart = nil }
                guard let start = pressStart else { return }
                let duration = Date().timeIntervalSince(start)
                let moved = hypot(value.translation.width, value.translation.height)
                guard duration < 0.5, moved < 10,
                      let location = pressLocation,
                      previewSize.width > 0, previewSize.height > 0 else { return }
                let unit = CGPoint(
                    x: location.x / previewSize.width,
                    y: location.y / previewSize.height
                )
                if manager.aeafLocked {
                    manager.unlockFocusAndExposure()
                } else {
                    manager.focus(at: unit)
                }
            }
        let swipeDrag = DragGesture(minimumDistance: 20, coordinateSpace: .local)
            .onEnded { value in
                // Swipe up on the viewfinder opens the controls menu,
                // swipe down closes it — like iOS Camera.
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
        let longPress = LongPressGesture(minimumDuration: 0.5)
            .onEnded { _ in
                guard let location = pressLocation,
                      previewSize.width > 0, previewSize.height > 0 else { return }
                let unit = CGPoint(
                    x: location.x / previewSize.width,
                    y: location.y / previewSize.height
                )
                // Focus here first (if not already focused), then lock.
                if manager.focusPoint == nil {
                    manager.focus(at: unit)
                }
                manager.lockFocusAndExposure()
            }
        return tapDrag.simultaneously(with: swipeDrag).simultaneously(with: longPress)
    }

    // MARK: - Focus / countdown overlay

    @ViewBuilder
    private func focusOverlay(in rect: CGRect) -> some View {
        // AE/AF Lock text at the top of the preview.
        if manager.aeafLocked {
            Text("AE/AF LOCK")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.cameraYellow)
                .position(x: rect.midX, y: rect.minY + 30)
        }
        // Countdown number in the middle of the preview.
        if manager.countdownActive {
            Text("\(manager.countdownRemaining)")
                .font(.system(size: 72, weight: .bold))
                .foregroundStyle(.white)
                .position(x: rect.midX, y: rect.midY)
        }
        // Yellow focus box + sun icon (drag the sun vertically to
        // change the exposure, like the real Camera app).
        if let point = manager.focusPoint, manager.focusBoxVisible {
            RoundedRectangle(cornerRadius: 4)
                .stroke(Color.cameraYellow, lineWidth: 1.5)
                .frame(width: 80, height: 80)
                .position(x: rect.minX + point.x * rect.width, y: rect.minY + point.y * rect.height)
            Image(systemName: "sun.max.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.cameraYellow)
                .frame(width: 36, height: 36)
                .position(x: rect.minX + point.x * rect.width + 56, y: rect.minY + point.y * rect.height)
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            if sunDragStartExposure == nil {
                                sunDragStartExposure = manager.exposure
                            }
                            let start = sunDragStartExposure ?? 0
                            // Drag up = brighter, down = darker.
                            manager.exposure = min(max(start + (-value.translation.height / 120) * 2, -2), 2)
                            manager.applyExposure()
                        }
                        .onEnded { _ in
                            sunDragStartExposure = nil
                        }
                )
        }
    }

    // MARK: - Top bar

    /// Per-mode top bar. The real Camera app hides the icons in Pano
    /// and Time-Lapse (the top bar is empty there) — but the SPACE
    /// stays (the 16:9 box still starts at 78 pt there).
    private var topBar: some View {
        Group {
            if manager.mode == .pano || manager.mode == .timeLapse {
                EmptyView()
            } else {
                HStack {
                    // Left: flash in a THIN WHITE CIRCLE OUTLINE.
                    // Hidden when this camera has neither a flash nor
                    // a torch (front camera) — a dead control is
                    // worse than no control.
                    if manager.flashAvailable || manager.torchAvailable {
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
                    }

                    // Action Mode (running man) next to the flash,
                    // Video mode only, when the device supports it.
                    if manager.mode == .video && manager.actionModeSupported {
                        Button { manager.setActionMode(!manager.actionModeOn) } label: {
                            Image(systemName: "figure.run")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(manager.actionModeOn ? Color.cameraYellow : .white)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                    }

                    // Macro flower indicator, while the camera is in
                    // macro mode. (No public API can toggle macro, so
                    // this is an indicator only, not a button.)
                    if manager.macroActive && manager.mode.isPhotoFamily {
                        Image(systemName: "flower")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Color.cameraYellow)
                            .frame(width: 44, height: 44)
                    }

                    Spacer()

                    // Center: chevron in a DARK FILLED circle (photo
                    // family) or the recording timer (video family).
                    if manager.mode.isVideoFamily {
                        Text(manager.isRecording ? manager.recordingTimeString : "00:00:00")
                            .font(.system(size: 17, weight: .semibold, design: .monospaced))
                            .foregroundStyle(manager.isRecording ? .red : .white)
                            .onTapGesture {
                                // The timer doubles as the controls
                                // toggle in video modes, where the
                                // chevron is replaced by the timer.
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

                    // Right: Styles pad (iPhone 16 entry point) +
                    // Live Photo (photo) / depth "f" (Portrait) /
                    // format label (video family).
                    if manager.mode == .photo || manager.mode == .portrait {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                manager.controlsExpanded = true
                                manager.stylesPickerOpen = true
                                manager.customizePadOpen = false
                            }
                        } label: {
                            Image(systemName: "square.grid.3x3")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(manager.stylesSelected ? Color.cameraYellow : .white)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                    }
                    if manager.mode.isVideoFamily {
                        formatLabelMenu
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
                    }
                    // No Live Photo button: Live Photo cannot work in
                    // this session (MovieFileOutput present) — the
                    // toggle crashed the app on the shutter.
                }
                .padding(.horizontal, 16)
            }
        }
    }

    /// The video format label (top-right, video family). Tapping it
    /// opens the REAL format menu — the label always reads from the
    /// active format, never a hardcoded string.
    private var formatChoices: [VideoFormatChoice] {
        manager.videoFormatChoices(for: manager.mode)
    }

    @ViewBuilder
    private var formatLabelMenu: some View {
        if formatChoices.isEmpty {
            Text(manager.formatLabel)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 72, alignment: .trailing)
        } else {
            Menu {
                ForEach(formatChoices) { choice in
                    Button(choice.label) {
                        manager.setVideoFormat(choice, for: manager.mode)
                    }
                }
            } label: {
                Text(manager.formatLabel)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 72, alignment: .trailing)
            }
            // A Menu label renders with a dark capsule background by
            // default — the real app shows plain white text, no pill.
            .buttonStyle(.plain)
        }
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
        // Measured: the yellow line is a hairline (~0.5 pt) at the
        // preview's vertical center (422 pt on a 390x844 screen);
        // the thumbnail strip is 66x79 pt centered on the line; the
        // arrow is a fat block arrow, 43x39 pt; the instruction bar
        // is ~24 pt tall with its text centered ~69 pt below the
        // line. The old VStack put the line ~25 pt too high, the
        // line 4x too thick, the strip too tall and the arrow too
        // small.
        ZStack {
            // Yellow horizontal guide line across the viewfinder.
            Rectangle()
                .fill(Color.cameraYellow)
                .frame(height: 0.5)
            // Thumbnail strip + arrow, centered on the line, at the
            // left edge of the viewfinder.
            HStack {
                HStack(spacing: 14) {
                    // Small thumbnail strip (mini preview of the pano so far).
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(white: 0.28))
                        .frame(width: 66, height: 79)
                        .overlay(
                            Image(systemName: "photo")
                                .font(.system(size: 16))
                                .foregroundStyle(.white.opacity(0.65))
                        )
                    PanoArrowShape()
                        .fill(Color.white)
                        .frame(width: 43, height: 39)
                }
                .padding(.leading, 8)
                Spacer()
            }
            Text("Move iPhone continuously when taking a Panorama.")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
                .background(Color.black.opacity(0.35))
                .offset(y: 69)
        }
        .frame(height: 170)
    }

    // MARK: - Bottom area

    private var bottomControls: some View {
        VStack(spacing: 10) {
            if manager.customizePadOpen {
                styleCustomizePad
            } else {
                // The zoom pills stay visible while the controls are
                // open (the real app keeps the "1x" circle, shifted
                // up with the preview) — only the styles picker
                // hides them. The 17 pt bottom padding sets the
                // measured pill-to-mode gap (~26 pt center to center
                // 63.5 pt).
                if !manager.stylesPickerOpen && manager.zoomPills.count > 1 {
                    zoomPillRow
                        .padding(.bottom, 17)
                }
                if manager.controlsExpanded && !manager.stylesPickerOpen {
                    controlsRow
                        .padding(.bottom, 7)
                    if selectedControl == .exposure {
                        exposureSlider
                    }
                }
                // The styles picker sits where the mode selector was.
                // The mode selector is HIDDEN while the controls are
                // open — the controls row takes its place (the old
                // build showed both). The 4 pt bottom padding sets
                // the measured mode-to-shutter gap (~13.5 pt).
                if manager.stylesPickerOpen {
                    stylesPicker
                } else if !manager.controlsExpanded {
                    modeSelector
                        .padding(.bottom, 4)
                }
                HStack {
                    thumbnailButton
                    Spacer()
                    shutterButton
                    Spacer()
                    // No flip in Pano (panoramas need the back
                    // camera) — keep a clear spacer so the shutter
                    // stays centered.
                    if manager.mode == .pano {
                        Color.clear.frame(width: 48, height: 48)
                    } else {
                        flipButton
                    }
                }
                .padding(.horizontal, 18)
            }
        }
        .padding(.bottom, 6)
    }

    // MARK: - Zoom pill row (per-series, above the mode carousel)

    /// Dark circles, white text, the active pill yellow — like the
    /// iPhone 16 pill row. Tap a pill to switch lenses; long-press a
    /// pill for the radial zoom dial. Hidden in Portrait when the
    /// lighting row is up, while the controls are open, and while the
    /// styles picker is open (the picker takes that space).
    private var zoomPillRow: some View {
        HStack(spacing: 14) {
            ForEach(manager.zoomPills, id: \.self) { factor in
                ZoomPillButton(manager: manager, factor: factor)
            }
        }
    }

    // MARK: - Portrait lighting (Portrait mode only)

    /// Yellow pill with black text (measured 128x23 pt) + cube and
    /// selector circles below it. Shown as a preview overlay (see
    // cameraBody) — the gray plain text in the old build was a
    /// misread of a dark video frame; the real label is a yellow
    /// pill, and it sits INSIDE the preview, not in the bottom
    /// black area.
    private var portraitLightingOverlay: some View {
        VStack(spacing: 16) {
            Text(CameraManager.portraitLightingNames[manager.portraitLighting])
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 14)
                .padding(.vertical, 3)
                .background(Color.cameraYellow, in: Capsule())
            HStack(spacing: 22) {
                Button { manager.portraitLighting = 0 } label: {
                    Image(systemName: "cube")
                        .font(.system(size: 28, weight: .semibold))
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
                HStack(spacing: 35) {
                    ForEach(CameraMode.availableCases) { mode in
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
        let all = CameraMode.availableCases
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

    /// Tools shown in the expanded controls row, iPhone 16 order:
    /// flash, styles (pad icon), aspect, exposure, timer. No Night
    /// button — Night mode is automatic, not a row button. No Live
    /// Photo button — Live Photo cannot work in this session (it
    /// crashed the app on the shutter). Video mode gets flash /
    /// exposure / Action Mode instead.
    private var controlToolsForMode: [ControlKind] {
        let tools: [ControlKind]
        switch manager.mode {
        case .photo, .portrait, .spatial:
            tools = [.flash, .styles, .aspect, .exposure, .timer]
        case .video:
            tools = manager.actionModeSupported ? [.flash, .exposure, .actionMode] : [.flash, .exposure]
        case .sloMo, .cinematic, .pano:
            tools = [.flash, .exposure]
        case .timeLapse:
            tools = [.exposure]
        }
        // No flash on this camera (front camera has no LED) — drop
        // the button instead of showing a dead control.
        if !manager.flashAvailable && !manager.torchAvailable {
            return tools.filter { $0 != .flash }
        }
        return tools
    }

    private var controlsRow: some View {
        // Spread edge-to-edge (measured: first/last circle centers
        // 41 pt from the screen edges, ~77 pt pitch) — not clustered
        // in the middle.
        HStack(spacing: 0) {
            ForEach(controlToolsForMode, id: \.self) { kind in
                controlToolButton(kind)
                if kind != controlToolsForMode.last {
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 18)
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
        case .styles:
            controlButtonShell(isActive: manager.stylesPickerOpen) {
                selectedControl = .styles
                withAnimation(.easeInOut(duration: 0.2)) {
                    manager.stylesPickerOpen.toggle()
                    if manager.stylesPickerOpen {
                        manager.customizePadOpen = false
                        pickerScrollID = manager.selectedStyleID
                    }
                }
            } content: {
                Image(systemName: "square.grid.3x3")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(manager.stylesPickerOpen ? Color.cameraYellow : .white)
            }
        case .aspect:
            // Aspect + photo size + HEIF/JPEG, in one menu (the
            // resolution is real and changeable, not a label).
            Menu {
                Section("Aspect") {
                    ForEach(["4:3", "16:9", "1:1"], id: \.self) { ratio in
                        Button(ratio) { manager.setAspectRatio(ratio) }
                    }
                }
                Section("Photo Size") {
                    ForEach(manager.photoFormatChoices()) { choice in
                        Button(choice.label) { manager.setPhotoFormat(choice) }
                    }
                }
                Section("Format") {
                    Button("HEIF") { manager.setPhotoCodec(hevc: true) }
                    Button("JPEG") { manager.setPhotoCodec(hevc: false) }
                }
            } label: {
                controlCircle(isActive: false) {
                    Text(manager.aspectRatio)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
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
        case .exposure:
            controlButtonShell(isActive: selectedControl == .exposure) {
                selectedControl = selectedControl == .exposure ? nil : .exposure
            } content: {
                Image(systemName: "plusminus")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(selectedControl == .exposure ? Color.cameraYellow : .white)
            }
        case .actionMode:
            controlButtonShell(isActive: manager.actionModeOn) {
                selectedControl = .actionMode
                manager.setActionMode(!manager.actionModeOn)
            } content: {
                Image(systemName: "figure.run")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(manager.actionModeOn ? Color.cameraYellow : .white)
            }
        }
    }

    /// Dark filled circle shell shared by every controls-row tool.
    private func controlButtonShell<Content: View>(
        isActive: Bool,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Button(action: action) {
            controlCircle(isActive: isActive, content: content)
        }
        .buttonStyle(.plain)
    }

    private func controlCircle<Content: View>(
        isActive: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        ZStack {
            Circle()
                .fill(Color.white.opacity(isActive ? 0.32 : 0.15))
                .frame(width: 44, height: 44)
            content()
        }
    }

    // MARK: - Photographic Styles picker (iPhone 16 generation)

    /// Horizontal swipe strip of LIVE style thumbnails in the bottom
    /// black area (replacing the mode selector while open). Each tile
    /// shows the current scene with that style applied — not a
    /// gradient swatch. Swiping the strip previews each style live on
    /// the viewfinder (the centered style becomes the selected one);
    /// tapping a thumbnail selects it too.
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

    /// One style thumbnail: the live scene through the style's filter
    /// (62x62), with the name underneath. Selected = yellow ring +
    /// yellow name. Until the first live frame renders, a dark tile.
    private func styleThumbnail(_ style: PhotoStyle) -> some View {
        let isSelected = manager.selectedStyleID == style.id
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                pickerScrollID = style.id
                manager.selectStyle(style)
            }
        } label: {
            VStack(spacing: 5) {
                StyleThumbnailTile(style: style, provider: manager.styleThumbnails, isSelected: isSelected)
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

    // MARK: - Customize tone/color pad (bottom black area)

    /// Square tone/color pad + intensity slider + reset, in the
    /// bottom black area (replacing the mode selector and shutter
    /// while open — never a modal over the viewfinder). Drag
    /// vertically for Tone (up = brighter), drag horizontally for
    /// Color (right = warmer). The live preview updates while
    /// dragging. The tone/color/intensity values show at the top of
    /// the screen while adjusting (see body).
    /// The pad is 180x180 — a 260 pt pad cannot fit the measured
    /// bottom black area (210 pt) without covering the preview.
    private var styleCustomizePad: some View {
        VStack(spacing: 10) {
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
                        x: (manager.styleColor + 1) / 2 * 180,
                        y: (1 - manager.styleTone) / 2 * 180
                    )
            }
            .frame(width: 180, height: 180)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        manager.styleColor = min(max((value.location.x / 180) * 2 - 1, -1), 1)
                        manager.styleTone = min(max(1 - (value.location.y / 180) * 2, -1), 1)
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
            .padding(.horizontal, 20)

            HStack {
                // Circular-arrow reset, like the real Camera app.
                Button { manager.resetStyleAdjustments() } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.cameraYellow)
                        .frame(width: 36, height: 36)
                        .background(Color.white.opacity(0.15), in: Circle())
                }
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
            .padding(.horizontal, 20)
        }
    }

    /// Exposure slider: sun icon + horizontal track, no permanent
    /// numeric label (the value shows only while adjusting, in the
    /// real Camera app).
    private var exposureSlider: some View {
        HStack(spacing: 12) {
            Image(systemName: "sun.min.fill")
                .foregroundStyle(.white.opacity(0.7))
            Slider(value: $manager.exposure, in: -2...2, step: 0.1)
                .tint(Color.cameraYellow)
        }
        .padding(.horizontal, 28)
        .onChange(of: manager.exposure) { _, _ in manager.applyExposure() }
    }

    // MARK: - Shutter row

    // Square last-photo thumbnail (slightly rounded corners), not a
    // circle. Shows the most recent photo/video from the library.
    private var thumbnailButton: some View {
        Button {
            // Phase 2: open the photo library.
        } label: {
            if let image = manager.lastPhotoThumbnail {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            } else {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(white: 0.28))
                    .frame(width: 48, height: 48)
                    .overlay(
                        Image(systemName: "photo")
                            .font(.system(size: 16))
                            .foregroundStyle(.white.opacity(0.65))
                    )
            }
        }
        .buttonStyle(.plain)
    }

    private var shutterButton: some View {
        Button { shutterTapped() } label: {
            ZStack {
                if manager.mode.isVideoFamily {
                    // Dotted white ring for Time-Lapse / Slo-Mo,
                    // plain ring for Video / Cinematic. Measured:
                    // outer ring 67 pt, ~3 pt stroke; dotted ring
                    // ~70 pt diameter, dense ticks.
                    if manager.mode == .timeLapse || manager.mode == .sloMo {
                        Circle()
                            .stroke(Color.white, style: StrokeStyle(lineWidth: 3, dash: [1.5, 2.5]))
                            .frame(width: 70, height: 70)
                    } else {
                        Circle()
                            .stroke(Color.white, lineWidth: 3)
                            .frame(width: 67, height: 67)
                    }
                    if manager.isRecording {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.red)
                            .frame(width: 28, height: 28)
                    } else {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 57, height: 57)
                    }
                } else {
                    Circle()
                        .stroke(Color.white, lineWidth: 3)
                        .frame(width: 67, height: 67)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 56, height: 56)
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
            manager.capturePhoto()
        }
    }
}

// MARK: - Live style thumbnail tile

/// One 62x62 picker tile: the live scene through the style's filter
/// when available, a dark tile until the first frame renders.
private struct StyleThumbnailTile: View {
    let style: PhotoStyle
    @ObservedObject var provider: StyleThumbnailProvider
    let isSelected: Bool

    var body: some View {
        Group {
            if let image = provider.thumbnails[style.id] {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: 62, height: 62)
            } else {
                RoundedRectangle(cornerRadius: 9)
                    .fill(Color(white: 0.22))
                    .frame(width: 62, height: 62)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(
                    isSelected ? Color.cameraYellow : Color.white.opacity(0.25),
                    lineWidth: isSelected ? 2.5 : 1
                )
        )
    }
}

// MARK: - Zoom pill button

/// One zoom pill: dark circle, white text, the active pill yellow.
/// Tap to switch lenses; long-press for the radial zoom dial.
private struct ZoomPillButton: View {
    @ObservedObject var manager: CameraManager
    let factor: Double

    private var isActive: Bool { abs(manager.zoomFactor - factor) < 0.01 }

    var body: some View {
        Button { manager.selectZoomPill(factor) } label: {
            Text(CameraManager.zoomLabel(for: factor))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isActive ? Color.cameraYellow : .white)
                .frame(width: 48, height: 48)
                // The circle must be a visible dark gray: black at
                // 45% over the black background is invisible, so the
                // pills read as bare text. White 0.28 reads as the
                // real app's dark pill circle against black and
                // against the preview alike.
                .background(
                    Circle().fill(Color(white: 0.28))
                )
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.5)
                .onEnded { _ in manager.pokeZoomDial() }
        )
    }
}

// MARK: - Zoom dial

/// Semicircular zoom dial, as in the real Camera app: an arc with
/// tick marks, the current zoom in yellow with a yellow pointer
/// triangle, and focal-length labels. Drag horizontally to adjust
/// the zoom (log scale, within the device's real range); the dial
/// hides shortly after the last adjustment. It appears ONLY on
/// long-press of a zoom pill — never as the main zoom control.
/// (Its exact long-press look is unverified from the references;
/// this is a simple reasonable dial.)
struct ZoomDialView: View {
    @ObservedObject var manager: CameraManager
    @State private var dragStartFactor: Double?

    private var minLog: Double { log2(max(manager.minZoomFactor, 0.1)) }
    private var maxLog: Double { log2(max(manager.maxZoomFactor, manager.minZoomFactor * 2)) }
    private static let startAngle = -154.0   // degrees
    private static let sweep = 128.0         // degrees

    private func angle(for factor: Double) -> Double {
        let clamped = min(max(factor, manager.minZoomFactor), manager.maxZoomFactor)
        let t = (log2(clamped) - minLog) / (maxLog - minLog)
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
            var z = manager.minZoomFactor
            while z <= manager.maxZoomFactor * 1.001 {
                let a = angle(for: z)
                let major = manager.zoomPills.contains(where: { abs($0 - z) < 0.02 })
                    || abs(z - manager.maxZoomFactor) < 0.02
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
            for value in manager.zoomPills {
                if abs(log2(value) - log2(manager.zoomFactor)) > 0.2 {
                    context.draw(
                        Text(CameraManager.zoomLabel(for: value).replacingOccurrences(of: "×", with: ""))
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(.white),
                        at: point(angleDegrees: angle(for: value), r: radius - 34)
                    )
                }
            }

            // Focal-length labels (approximate: 26 mm wide, 52 mm 2x).
            for (value, text) in [(1.0, "26 MM"), (2.0, "52 MM")] {
                if value >= manager.minZoomFactor && value <= manager.maxZoomFactor {
                    context.draw(
                        Text(text)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.white.opacity(0.75)),
                        at: point(angleDegrees: angle(for: value), r: radius - 56)
                    )
                }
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

/// Fat block arrow for the Pano guide (measured 43x39 pt) — the
/// SF "arrow.right" glyph is too small and too thin.
private struct PanoArrowShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + 13))
        p.addLine(to: CGPoint(x: rect.minX + 26, y: rect.minY + 13))
        p.addLine(to: CGPoint(x: rect.minX + 26, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.minX + 26, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + 26, y: rect.maxY - 13))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - 13))
        p.closeSubpath()
        return p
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
