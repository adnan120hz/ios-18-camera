import SwiftUI

/// Photographic Styles, iPhone 16 generation ("Photographic Styles 2").
///
/// The user decided the app ALWAYS uses this generation on every iPhone
/// (13/14/15 included) — no model gating, never the older 5-preset set
/// (Standard / Rich Contrast / Vibrant / Warm / Cool).
///
/// - Undertones (tuned for skin tones, left side of the picker):
///   Cool Rose, Neutral, Rose Gold, Gold, Amber (+ Standard).
/// - Moods (whole-image look, right side of the picker):
///   Vibrant, Natural, Luminous, Dramatic, Quiet, Cozy, Ethereal,
///   Muted Black and White, Stark Black and White.
///
/// Each style is a set of color adjustments (saturation, brightness,
/// contrast, warmth, tint) applied to the live preview as SwiftUI
/// view modifiers at full intensity (1.0). Tone (vertical pad drag)
/// and Color (horizontal pad drag) add offsets; the intensity slider
/// scales the whole effect toward the unedited image. This is a
/// plausible per-style look, not Apple's exact scene-aware processing.
enum PhotoStyleGroup: String {
    case undertone = "Undertones"
    case mood = "Moods"
}

struct PhotoStyle: Identifiable, Hashable {
    let id: String
    let name: String
    let group: PhotoStyleGroup

    /// Base CI adjustments at full intensity.
    let saturation: Double    // CIColorControls inputSaturation (1 = neutral)
    let brightness: Double    // CIColorControls inputBrightness (-1...1)
    let contrast: Double      // CIColorControls inputContrast (1 = neutral)
    let warmth: Double        // CITemperatureAndTint target temperature offset (Kelvin)
    let tint: Double          // CITemperatureAndTint target tint offset

    /// Representative gradient colors for the style thumbnail swatch.
    let swatch: [Color]

    /// The two black-and-white styles (saturation 0 at full intensity).
    var isBlackAndWhite: Bool { saturation == 0 }

    static let standard = PhotoStyle(
        id: "standard", name: "Standard", group: .undertone,
        saturation: 1, brightness: 0, contrast: 1, warmth: 0, tint: 0,
        swatch: [Color(white: 0.55), Color(white: 0.8), Color(white: 0.45)]
    )

    /// All 15 styles in picker order: Standard, then the Undertones,
    /// then the Moods — exactly the iPhone 16 picker order.
    static let all: [PhotoStyle] = [
        standard,
        // Undertones
        PhotoStyle(id: "cool-rose", name: "Cool Rose", group: .undertone,
                   saturation: 1.08, brightness: 0.01, contrast: 1.02, warmth: -350, tint: 8,
                   swatch: [Color(red: 0.91, green: 0.71, blue: 0.78), Color(red: 0.79, green: 0.55, blue: 0.66), Color(red: 0.66, green: 0.42, blue: 0.53)]),
        PhotoStyle(id: "neutral", name: "Neutral", group: .undertone,
                   saturation: 1.0, brightness: 0, contrast: 1.0, warmth: 0, tint: 0,
                   swatch: [Color(red: 0.69, green: 0.66, blue: 0.62), Color(red: 0.85, green: 0.82, blue: 0.77), Color(red: 0.54, green: 0.50, blue: 0.45)]),
        PhotoStyle(id: "rose-gold", name: "Rose Gold", group: .undertone,
                   saturation: 1.10, brightness: 0.02, contrast: 1.01, warmth: 250, tint: 10,
                   swatch: [Color(red: 0.94, green: 0.78, blue: 0.66), Color(red: 0.91, green: 0.69, blue: 0.56), Color(red: 0.85, green: 0.60, blue: 0.47)]),
        PhotoStyle(id: "gold", name: "Gold", group: .undertone,
                   saturation: 1.12, brightness: 0.01, contrast: 1.01, warmth: 500, tint: 4,
                   swatch: [Color(red: 0.94, green: 0.82, blue: 0.56), Color(red: 0.91, green: 0.75, blue: 0.38), Color(red: 0.85, green: 0.66, blue: 0.25)]),
        PhotoStyle(id: "amber", name: "Amber", group: .undertone,
                   saturation: 1.15, brightness: 0, contrast: 1.03, warmth: 700, tint: -2,
                   swatch: [Color(red: 0.91, green: 0.66, blue: 0.28), Color(red: 0.85, green: 0.56, blue: 0.19), Color(red: 0.75, green: 0.47, blue: 0.13)]),
        // Moods
        PhotoStyle(id: "vibrant", name: "Vibrant", group: .mood,
                   saturation: 1.35, brightness: 0.02, contrast: 1.12, warmth: 0, tint: 0,
                   swatch: [Color(red: 1.0, green: 0.42, blue: 0.37), Color(red: 1.0, green: 0.72, blue: 0.30), Color(red: 0.30, green: 0.66, blue: 1.0)]),
        PhotoStyle(id: "natural", name: "Natural", group: .mood,
                   saturation: 1.05, brightness: 0.01, contrast: 1.02, warmth: 50, tint: 0,
                   swatch: [Color(red: 0.49, green: 0.78, blue: 0.31), Color(red: 0.66, green: 0.85, blue: 0.53), Color(red: 0.35, green: 0.66, blue: 0.28)]),
        PhotoStyle(id: "luminous", name: "Luminous", group: .mood,
                   saturation: 1.05, brightness: 0.08, contrast: 0.98, warmth: 100, tint: 0,
                   swatch: [Color(red: 1.0, green: 0.94, blue: 0.78), Color(red: 1.0, green: 0.91, blue: 0.66), Color(red: 0.97, green: 0.86, blue: 0.56)]),
        PhotoStyle(id: "dramatic", name: "Dramatic", group: .mood,
                   saturation: 0.85, brightness: -0.06, contrast: 1.25, warmth: -100, tint: 0,
                   swatch: [Color(red: 0.23, green: 0.23, blue: 0.28), Color(red: 0.12, green: 0.12, blue: 0.16), Color(red: 0.31, green: 0.31, blue: 0.37)]),
        PhotoStyle(id: "quiet", name: "Quiet", group: .mood,
                   saturation: 0.70, brightness: 0.03, contrast: 0.95, warmth: -150, tint: 0,
                   swatch: [Color(red: 0.72, green: 0.78, blue: 0.82), Color(red: 0.66, green: 0.72, blue: 0.78), Color(red: 0.60, green: 0.66, blue: 0.72)]),
        PhotoStyle(id: "cozy", name: "Cozy", group: .mood,
                   saturation: 1.10, brightness: 0.02, contrast: 1.05, warmth: 450, tint: 2,
                   swatch: [Color(red: 0.85, green: 0.63, blue: 0.47), Color(red: 0.78, green: 0.56, blue: 0.41), Color(red: 0.72, green: 0.47, blue: 0.35)]),
        PhotoStyle(id: "ethereal", name: "Ethereal", group: .mood,
                   saturation: 0.85, brightness: 0.12, contrast: 0.90, warmth: -50, tint: 6,
                   swatch: [Color(red: 0.91, green: 0.88, blue: 0.94), Color(red: 0.85, green: 0.82, blue: 0.91), Color(red: 0.94, green: 0.91, blue: 0.97)]),
        PhotoStyle(id: "muted-bw", name: "Muted Black and White", group: .mood,
                   saturation: 0, brightness: 0.02, contrast: 0.95, warmth: 0, tint: 0,
                   swatch: [Color(white: 0.60), Color(white: 0.48), Color(white: 0.72)]),
        PhotoStyle(id: "stark-bw", name: "Stark Black and White", group: .mood,
                   saturation: 0, brightness: -0.02, contrast: 1.30, warmth: 0, tint: 0,
                   swatch: [Color(white: 0.12), Color(white: 0.94), Color(white: 0.04)]),
    ]

    static func byID(_ id: String) -> PhotoStyle {
        all.first { $0.id == id } ?? standard
    }
}

/// Resolved style parameters for one preview frame: the style's
/// base adjustments, plus the Customize pad offsets (tone/color),
/// all scaled by the intensity slider toward the unedited image.
/// Applied per frame to the live preview by the Metal-filtered
/// pipeline (CameraPreviewView: CITemperatureAndTint +
/// CIColorControls). This is a plausible per-style look, not Apple's
/// exact scene-aware processing.
struct StyleFilterParams {
    var saturation: Double
    var brightness: Double
    var contrast: Double
    var warmth: Double
    var tint: Double

    static let identity = StyleFilterParams(
        saturation: 1, brightness: 0, contrast: 1, warmth: 0, tint: 0
    )

    /// True when every parameter is at its neutral value (no visible
    /// effect — Standard at default adjustments).
    var isIdentity: Bool {
        saturation == 1 && brightness == 0 && contrast == 1 && warmth == 0 && tint == 0
    }

    /// Apply the style's Core Image chain to an image:
    /// temperature/tint (warmth) then saturation/brightness/contrast.
    /// Skips a filter entirely when its parameters are at identity, so
    /// Standard costs nothing. Shared by the live preview
    /// (CameraPreviewView), the live style thumbnails, and the saved
    /// photo — one filter implementation everywhere.
    func applied(to image: CIImage) -> CIImage {
        var out = image
        if warmth != 0 || tint != 0 {
            let filter = CIFilter(name: "CITemperatureAndTint")
            filter?.setValue(out, forKey: kCIInputImageKey)
            filter?.setValue(CIVector(x: 6500, y: 0), forKey: "inputNeutral")
            filter?.setValue(
                CIVector(x: 6500 + CGFloat(warmth), y: CGFloat(tint)),
                forKey: "inputTargetNeutral"
            )
            if let result = filter?.outputImage { out = result }
        }
        if saturation != 1 || brightness != 0 || contrast != 1 {
            let filter = CIFilter(name: "CIColorControls")
            filter?.setValue(out, forKey: kCIInputImageKey)
            filter?.setValue(Float(saturation), forKey: kCIInputSaturationKey)
            filter?.setValue(Float(brightness), forKey: kCIInputBrightnessKey)
            filter?.setValue(Float(contrast), forKey: kCIInputContrastKey)
            if let result = filter?.outputImage { out = result }
        }
        return out
    }

    /// tone: -1...1 from the pad's vertical drag (up = brighter).
    /// color: -1...1 from the pad's horizontal drag (right = warmer).
    /// intensity: 0...1 — 0 shows the unedited image.
    static func resolved(
        for style: PhotoStyle, tone: Double, color: Double, intensity: Double
    ) -> StyleFilterParams {
        // Pad offsets added to the style base, then everything is
        // scaled by intensity toward identity.
        let saturation = style.saturation + color * 0.10
        let brightness = style.brightness + tone * 0.15
        let contrast = style.contrast + tone * 0.05
        let warmth = style.warmth + color * 800
        let tint = style.tint
        let k = min(max(intensity, 0), 1)
        return StyleFilterParams(
            saturation: 1 + (saturation - 1) * k,
            brightness: brightness * k,
            contrast: 1 + (contrast - 1) * k,
            warmth: warmth * k,
            tint: tint * k
        )
    }
}
