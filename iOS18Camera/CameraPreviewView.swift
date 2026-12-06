import AVFoundation
import SwiftUI
import UIKit

/// Live camera preview backed by the manager's AVCaptureSession.
/// Uses an explicit AVCaptureVideoPreviewLayer sublayer (the pattern from
/// Apple's AVCam sample) whose frame is synced in layoutSubviews and in
/// updateUIView, so the layer always matches the view bounds even as
/// SwiftUI resizes it (e.g. when the aspect ratio changes).
/// If the session has no input (no permission / no camera) the layer
/// stays black, which is the correct fallback for the viewfinder.
struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewContainerView {
        let view = PreviewContainerView()
        view.backgroundColor = .black
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        if let connection = layer.connection,
           connection.isVideoOrientationSupported {
            connection.videoOrientation = .portrait
        }
        view.layer.addSublayer(layer)
        view.previewLayer = layer
        return view
    }

    func updateUIView(_ uiView: PreviewContainerView, context: Context) {
        // Re-assert the session and the frame whenever SwiftUI updates
        // the view, so the preview can never silently detach.
        if uiView.previewLayer?.session !== session {
            uiView.previewLayer?.session = session
        }
        uiView.previewLayer?.frame = uiView.bounds
        uiView.setNeedsLayout()
    }

    final class PreviewContainerView: UIView {
        var previewLayer: AVCaptureVideoPreviewLayer?

        override func layoutSubviews() {
            super.layoutSubviews()
            previewLayer?.frame = bounds
        }
    }
}
