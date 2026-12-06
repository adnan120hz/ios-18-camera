import AVFoundation
import CoreImage
import MetalKit
import SwiftUI
import UIKit

/// Live camera preview with the selected Photographic Style applied
/// in real time.
///
/// AVCaptureVideoPreviewLayer cannot take a CIFilter, so the preview
/// renders the frames itself: an AVCaptureVideoDataOutput feeds
/// CMSampleBuffers to a coordinator that applies the style's Core
/// Image chain (temperature/tint + color controls) and draws the
/// result into an MTKView with a CIContext (the AVCamFilter pattern).
///
/// The preview is aspect-filled and portrait-oriented, like the
/// preview layer it replaces. If the session has no input (no
/// permission / no camera) no frames arrive and the view stays black,
/// which is the correct fallback for the viewfinder.
///
/// HARDENED vs the 91d68083 version (which froze the phone on
/// launch):
/// - The sample-buffer delegate is registered ONCE, from makeUIView.
///   updateUIView never touches it — re-registering the delegate on
///   every SwiftUI state change churned the capture pipeline.
/// - The capture queue never touches @Published state. It reads only
///   a lock-protected snapshot (manager.filterSnapshot) that the
///   manager publishes on the main thread whenever a style input or
///   the camera side changes.
/// - The CIContext is created once, lazily, in attach().
struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    @ObservedObject var manager: CameraManager

    func makeCoordinator() -> Coordinator {
        Coordinator(manager: manager)
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.framebufferOnly = false
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.backgroundColor = .black
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        // Deliberately empty. The delegate is registered once from
        // makeUIView (see attach) and the MTKView sizes its drawables
        // from its own bounds — re-registering the delegate here on
        // every SwiftUI update froze the phone in 91d68083.
    }

    static func dismantleUIView(_ uiView: MTKView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
        private let manager: CameraManager
        private let queue = DispatchQueue(
            label: "com.adnan120hz.camera.filter", qos: .userInitiated
        )
        private var mtkView: MTKView?
        private var context: CIContext?
        private var commandQueue: MTLCommandQueue?
        private var frameCounter = 0

        init(manager: CameraManager) {
            self.manager = manager
        }

        /// Wire this coordinator as the video-output delegate (via the
        /// manager, which applies it as soon as the output exists) and
        /// set up the Metal context for the given view. Called once
        /// from makeUIView — never from updateUIView.
        func attach(to view: MTKView) {
            mtkView = view
            if context == nil, let device = view.device {
                context = CIContext(mtlDevice: device)
                commandQueue = device.makeCommandQueue()
            }
            manager.registerFilterDelegate(self, queue: queue)
        }

        func detach() {
            manager.registerFilterDelegate(nil, queue: nil)
            mtkView = nil
        }

        // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

        func captureOutput(
            _ output: AVCaptureOutput,
            didOutput sampleBuffer: CMSampleBuffer,
            from connection: AVCaptureConnection
        ) {
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
                  let mtkView,
                  let drawable = mtkView.currentDrawable,
                  let commandBuffer = commandQueue?.makeCommandBuffer(),
                  let context
            else { return }

            // The ONLY manager state read on this queue: a
            // lock-protected snapshot published on the main thread.
            // Never read @Published state here.
            let snapshot = manager.filterSnapshot

            var image = CIImage(cvPixelBuffer: pixelBuffer)

            // Defensive orientation: the output connection is set to
            // portrait, so delivered buffers should already be
            // portrait. If a landscape buffer still arrives, rotate it
            // to portrait (back camera: clockwise, front: counter-
            // clockwise — the front buffers are pre-mirrored by the
            // output connection).
            if image.extent.width > image.extent.height {
                image = snapshot.isFrontCamera
                    ? image.oriented(.left)
                    : image.oriented(.right)
            }

            // The unstyled source, kept for the live style thumbnails.
            let sourceImage = image

            image = applyStyle(to: image, params: snapshot.params)

            // Hand a small downscaled copy of the UNSTYLED frame to the
            // live style thumbnails (every 15th frame, only while the
            // picker is open). The render is at the downscaled extent,
            // so it costs almost nothing.
            frameCounter += 1
            if frameCounter % 15 == 0,
               manager.styleThumbnails.isActive,
               let context {
                let s = min(1.0, 160.0 / max(sourceImage.extent.width, 1))
                let small = sourceImage.transformed(by: CGAffineTransform(scaleX: s, y: s))
                if let cg = context.createCGImage(small, from: small.extent) {
                    manager.styleThumbnails.offerSource(cg)
                }
            }

            let dw = mtkView.drawableSize.width
            let dh = mtkView.drawableSize.height
            guard dw > 0, dh > 0 else { return }

            // Aspect-fill: scale the frame to cover the drawable,
            // centered. Then flip vertically — a CIImage's origin is
            // bottom-left, the Metal texture is presented top-left.
            let iw = image.extent.width
            let ih = image.extent.height
            let scale = max(dw / iw, dh / ih)
            let tx = (dw - iw * scale) / 2
            let ty = (dh - ih * scale) / 2
            let aspectFill = CGAffineTransform(translationX: tx, y: ty)
                .scaledBy(x: scale, y: scale)
            let flip = CGAffineTransform(scaleX: 1, y: -1)
                .translatedBy(x: 0, y: -dh)
            image = image.transformed(by: aspectFill).transformed(by: flip)

            context.render(
                image,
                to: drawable.texture,
                commandBuffer: commandBuffer,
                bounds: CGRect(origin: .zero, size: mtkView.drawableSize),
                colorSpace: CGColorSpaceCreateDeviceRGB()
            )
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }

        // MARK: - Style filter chain

        /// Temperature/tint (warmth) then saturation/brightness/
        /// contrast — the shared StyleFilterParams chain (one filter
        /// implementation for preview, thumbnails and saved photos).
        private func applyStyle(to image: CIImage, params: StyleFilterParams) -> CIImage {
            params.applied(to: image)
        }
    }
}
