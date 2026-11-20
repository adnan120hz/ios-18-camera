import AVFoundation

// MARK: - Camera Control (iOS 18)
//
// Three separate mechanisms (WWDC24 session 10204, WWDC25 session 253):
//  A. Click (Camera Control / Action button / Volume Down) arrives as an
//     AVCaptureEventInteraction on the preview view — see CameraPreviewView.
//  B. Light-press / swipe shows a system overlay (Clean Preview) with the
//     controls registered here via AVCaptureControl. The app never sees
//     the light-press or the swipe itself.
//  C. Launch from the button needs the Locked Camera Capture Extension
//     (CaptureExtension target).
//
// On iPhone 14 `session.supportsControls` is false, so this whole block is
// skipped without crashing. The volume-button shutter (mechanism A) still
// works on iPhone 14.

@available(iOS 18.0, *)
extension CameraManager: AVCaptureSessionControlsDelegate {

    func registerSystemControls() {
        guard #available(iOS 18.0, *) else { return }
        // Field reports: reading supportsControls can throw an unrecognized
        // selector on devices without Camera Control hardware — guard first.
        guard session.responds(to: #selector(getter: AVCaptureSession.supportsControls)) else { return }
        guard session.supportsControls else { return }
        guard let device = videoInput?.device else { return }

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        var controls: [AVCaptureControl] = []

        // 1. Zoom (system)
        let zoom = AVCaptureSystemZoomSlider(device: device)
        controls.append(zoom)

        // 2. Exposure (system)
        let exposure = AVCaptureSystemExposureBiasSlider(device: device)
        controls.append(exposure)

        // 3. Styles (custom index picker — the 15 gen-2 style names)
        let styleNames = StyleGen2.allCases.map { $0.rawValue }
        let styles = AVCaptureIndexPicker("Styles", symbolName: "paintpalette",
                                          localizedIndexTitles: styleNames)
        styles.valueChangedHandler = { [weak self] control in
            guard let self = self,
                  let picker = control as? AVCaptureIndexPicker else { return }
            let index = picker.selectedIndex
            guard styleNames.indices.contains(index) else { return }
            DispatchQueue.main.async {
                self.styleMode = .palette
                self.gen2Style = StyleGen2.allCases[index]
            }
        }
        controls.append(styles)

        // 4. Palette (custom slider 0...100)
        let palette = AVCaptureSlider("Palette", symbolName: "slider.horizontal.3", in: 0...100)
        palette.valueChangedHandler = { [weak self] control in
            guard let self = self,
                  let slider = control as? AVCaptureSlider else { return }
            DispatchQueue.main.async { self.gen2Palette = Double(slider.value) }
        }
        controls.append(palette)

        // 5. Depth (custom stepped slider — Portrait only)
        let depth = AVCaptureSlider("Depth", symbolName: "f.cursive", in: 1.4...16, step: 0.2)
        depth.valueChangedHandler = { [weak self] control in
            guard let self = self,
                  let slider = control as? AVCaptureSlider else { return }
            DispatchQueue.main.async { self.portraitDepth = Double(slider.value) }
        }
        depth.isEnabled = (mode == .portrait)
        controls.append(depth)

        // If the device allows fewer controls, drop Depth first, then Palette.
        let maxCount = session.responds(to: #selector(getter: AVCaptureSession.maxControlsCount))
            ? session.maxControlsCount : controls.count
        var kept = controls
        while kept.count > maxCount {
            if kept.last === depth { kept.removeLast() }
            else if kept.count > 3 { kept.removeLast() }
            else { break }
        }

        for control in kept where session.canAddControl(control) {
            session.addControl(control)
        }
        session.setControlsDelegate(self, queue: sessionQueue)
        self.depthControl = depth
        self.stylesControl = styles
    }

    // AVCaptureSessionControlsDelegate — the overlay became active.
    // (No action needed; the overlay is drawn by iOS. Kept for logging.)
    func sessionControlsDidBecomeActive(_ session: AVCaptureSession) {}
    func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) {}
}
