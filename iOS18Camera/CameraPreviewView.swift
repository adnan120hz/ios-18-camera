import AVFoundation
import AVKit
import SwiftUI
import UIKit

// Live viewfinder: AVCaptureVideoPreviewLayer inside a UIView.
// The hardware-button interaction (Camera Control / volume keys) lives on
// this view — AVCaptureEventInteraction must be in the view hierarchy to
// receive events (WWDC24 session 10204).

struct CameraPreviewView: UIViewRepresentable {
    @ObservedObject var manager: CameraManager

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView(manager: manager)
        view.setup()
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        uiView.updateOrientation()
    }
}

final class PreviewUIView: UIView {
    private let manager: CameraManager
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var eventInteraction: AVCaptureEventInteraction?

    init(manager: CameraManager) {
        self.manager = manager
        super.init(frame: .zero)
        backgroundColor = .black
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setup() {
        let layer = AVCaptureVideoPreviewLayer(session: manager.session)
        layer.videoGravity = .resizeAspectFill
        self.layer.addSublayer(layer)
        previewLayer = layer
        addCaptureEventInteraction()
        addGestures()
    }

    // MARK: Gestures (tap-to-focus, long-press AE/AF lock, pinch zoom)

    private func addGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        addGestureRecognizer(tap)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.6
        addGestureRecognizer(longPress)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        addGestureRecognizer(pinch)
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard let layer = previewLayer else { return }
        let point = recognizer.location(in: self)
        let devicePoint = layer.captureDevicePointConverted(fromLayerPoint: point)
        manager.focus(at: devicePoint)
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        if manager.focusLocked {
            manager.unlockFocusAndExposure()
        } else {
            manager.lockFocusAndExposure()
        }
    }

    private var pinchStartZoom: CGFloat = 1

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        switch recognizer.state {
        case .began:
            pinchStartZoom = manager.zoomFactor
        case .changed:
            manager.setZoom(pinchStartZoom * recognizer.scale, ramp: false)
        default:
            break
        }
    }

    func updateOrientation() {
        if let connection = previewLayer?.connection,
           connection.isVideoOrientationSupported {
            connection.videoOrientation = .portrait
        }
        previewLayer?.frame = bounds
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer?.frame = bounds
    }

    // MARK: Camera Control / volume-key events

    private func addCaptureEventInteraction() {
        guard #available(iOS 18.0, *) else { return }
        // Primary = Camera Control button / Action button / Volume Down.
        // Secondary = Volume Up only — swallowed with an empty handler so
        // the volume does not change while the camera is open.
        let interaction = AVCaptureEventInteraction(
            primaryAction: { [weak self] event in
                self?.handlePrimary(event)
            },
            secondaryAction: { _ in
                // Intentionally empty: Volume Up must not change volume here.
            })
        addInteraction(interaction)
        eventInteraction = interaction
    }

    private func handlePrimary(_ event: AVCaptureEvent) {
        switch event.phase {
        case .began:
            // Press-and-hold: start video recording (QuickTake / video).
            if manager.mode == .photo {
                manager.startQuickTake()
            } else if manager.mode == .video || manager.mode == .slomo {
                if !manager.isRecording { manager.startRecording() }
            }
        case .ended:
            if manager.isQuickTaking {
                manager.endQuickTake()
            } else if manager.mode == .photo {
                manager.capturePhoto()
            } else if (manager.mode == .video || manager.mode == .slomo) && manager.isRecording {
                manager.stopRecording()
            }
        case .cancelled:
            if manager.isQuickTaking { manager.endQuickTake() }
        @unknown default:
            break
        }
    }
}
