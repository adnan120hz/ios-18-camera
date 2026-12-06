import CoreImage
import SwiftUI
import UIKit

/// Live Photographic Style thumbnails for the styles picker strip.
///
/// The real iPhone 16 picker shows a LIVE thumbnail per style — the
/// current viewfinder scene with that style applied — not a static
/// color swatch. This provider renders the latest viewfinder frame
/// through each style's filter at small size (62x62), refreshed about
/// twice a second while the picker is open. Rendering happens on a
/// background queue; only the published thumbnails touch the main
/// thread. The source frame is a small downscaled CGImage handed over
/// by the preview coordinator — never a live pixel buffer, never
/// @Published state from the capture queue.
final class StyleThumbnailProvider: ObservableObject {
    @Published private(set) var thumbnails: [String: UIImage] = [:]

    private let lock = NSLock()
    private var _isActive = false
    private var latestSource: CGImage?
    private var timer: Timer?
    private var rendering = false
    private let renderQueue = DispatchQueue(
        label: "com.adnan120hz.camera.stylethumbs", qos: .utility
    )
    private lazy var ciContext = CIContext()

    /// Thread-safe: the capture queue checks this before handing over
    /// a frame (it must never read @Published state).
    var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isActive
    }

    /// Start/stop the refresh timer. Main thread only (called from
    /// the manager when the styles picker opens/closes).
    func setActive(_ active: Bool) {
        lock.lock()
        _isActive = active
        lock.unlock()
        timer?.invalidate()
        timer = nil
        if active {
            render()
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                self?.render()
            }
        }
    }

    /// Hand over a downscaled source frame (from the preview
    /// coordinator, on the capture queue). Cheap: just stores the
    /// reference under a lock.
    func offerSource(_ cgImage: CGImage) {
        lock.lock()
        latestSource = cgImage
        lock.unlock()
    }

    private func render() {
        guard !rendering else { return }
        lock.lock()
        guard let source = latestSource else {
            lock.unlock()
            return
        }
        lock.unlock()
        rendering = true
        renderQueue.async { [weak self] in
            guard let self else { return }
            var out: [String: UIImage] = [:]
            let sourceImage = CIImage(cgImage: source)
            for style in PhotoStyle.all {
                // Each tile shows the style at its defaults (tone 0,
                // color 0, intensity 1) — the style's own look, not the
                // user's current custom adjustments.
                let params = StyleFilterParams.resolved(
                    for: style, tone: 0, color: 0, intensity: 1
                )
                // Aspect-fill the filtered frame into a 62x62 tile
                // (scale to cover, centered, like the preview does).
                let filtered = params.applied(to: sourceImage)
                let iw = filtered.extent.width
                let ih = filtered.extent.height
                guard iw > 0, ih > 0 else { continue }
                let scale = max(62 / iw, 62 / ih)
                let tx = (62 - iw * scale) / 2
                let ty = (62 - ih * scale) / 2
                let tile = filtered.transformed(
                    by: CGAffineTransform(translationX: tx, y: ty).scaledBy(x: scale, y: scale)
                )
                if let cg = self.ciContext.createCGImage(
                    tile,
                    from: CGRect(x: 0, y: 0, width: 62, height: 62),
                    format: .RGBA8,
                    colorSpace: CGColorSpaceCreateDeviceRGB()
                ) {
                    out[style.id] = UIImage(cgImage: cg)
                }
            }
            DispatchQueue.main.async {
                self.thumbnails = out
                self.rendering = false
            }
        }
    }
}
