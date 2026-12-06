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
        // Re-attach whenever SwiftUI updates, so the renderer is
        // wired up even if the view was created before the session
        // (and its video output) existed.
        context.coordinator.attach(to: uiView)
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

        init(manager: CameraManager) {
            self.manager = manager
        }

        /// Wire this coordinator as the video-output delegate (via the
        /// manager, which applies it as soon as the output exists) and
        /// set up the Metal context for the given view. Idempotent.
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

            var image = CIImage(cvPixelBuffer: pixelBuffer)

            // Defensive orientation: the output connection is set to
            // portrait, so delivered buffers should already be
            // portrait. If a landscape buffer still arrives, rotate it
            // to portrait (back camera: clockwise, front: counter-
            // clockwise — the front buffers are pre-mirrored by the
            // output connection).
            if image.extent.width > image.extent.height {
                image = manager.isFrontCamera
                    ? image.oriented(.left)
                    : image.oriented(.right)
            }

            image = applyStyle(to: image, params: manager.styleParams)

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
        /// contrast. Skips a filter entirely when its parameters are
        /// at identity, so Standard costs nothing.
        private func applyStyle(to image: CIImage, params: StyleFilterParams) -> CIImage {
            var out = image
            if params.warmth != 0 || params.tint != 0 {
                let filter = CIFilter(name: "CITemperatureAndTint")
                filter?.setValue(out, forKey: kCIInputImageKey)
                filter?.setValue(CIVector(x: 6500, y: 0), forKey: "inputNeutral")
                filter?.setValue(
                    CIVector(x: 6500 + CGFloat(params.warmth), y: CGFloat(params.tint)),
                    forKey: "inputTargetNeutral"
                )
                if let result = filter?.outputImage { out = result }
            }
            if params.saturation != 1 || params.brightness != 0 || params.contrast != 1 {
                let filter = CIFilter(name: "CIColorControls")
                filter?.setValue(out, forKey: kCIInputImageKey)
                filter?.setValue(Float(params.saturation), forKey: kCIInputSaturationKey)
                filter?.setValue(Float(params.brightness), forKey: kCIInputBrightnessKey)
                filter?.setValue(Float(params.contrast), forKey: kCIInputContrastKey)
                if let result = filter?.outputImage { out = result }
            }
            return out
        }
    }
}
