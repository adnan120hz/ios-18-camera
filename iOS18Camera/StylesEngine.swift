import AVFoundation
import CoreImage
import UIKit

// MARK: - Photographic Styles (approximation)
//
// Apple has NO public API for the Photographic Styles pipeline. Everything
// here is a Core Image approximation: brightness / shadow / saturation /
// white-balance shifts + contrast. It is labelled as an approximation in
// the app's About screen and README — never "Apple's styles".

enum StyleMode: String, CaseIterable {
    case classic = "Classic"   // gen-1: 5 styles + Tone/Warmth
    case palette = "Palette"   // gen-2: 15 styles + Tone/Color/Palette
}

enum StyleGen1: String, CaseIterable {
    case standard = "Standard"
    case richContrast = "Rich Contrast"
    case vibrant = "Vibrant"
    case warm = "Warm"
    case cool = "Cool"
}

enum StyleGen2: String, CaseIterable {
    // Undertones
    case coolRose = "Cool Rose"
    case neutral = "Neutral"
    case roseGold = "Rose Gold"
    case gold = "Gold"
    case amber = "Amber"
    // Moods
    case vibrant = "Vibrant"
    case natural = "Natural"
    case luminous = "Luminous"
    case dramatic = "Dramatic"
    case quiet = "Quiet"
    case cosy = "Cosy"
    case ethereal = "Ethereal"
    case mutedBW = "Muted B&W"
    case starkBW = "Stark B&W"
    case bright = "Bright"

    var isUndertone: Bool {
        switch self {
        case .coolRose, .neutral, .roseGold, .gold, .amber: return true
        default: return false
        }
    }

    static var undertones: [StyleGen2] { [.coolRose, .neutral, .roseGold, .gold, .amber] }
    static var moods: [StyleGen2] { [.vibrant, .natural, .luminous, .dramatic, .quiet, .cosy, .ethereal, .mutedBW, .starkBW, .bright] }
}

/// One style's base Core Image adjustments (before the user's sliders).
struct StyleRecipe {
    var saturation: Double = 1
    var contrast: Double = 1
    var brightness: Double = 0
    var temperatureShift: Double = 0   // Kelvin, + = warmer
    var tintShift: Double = 0
}

enum StylesEngine {

    // MARK: Gen-1 recipes

    static func gen1Recipe(_ style: StyleGen1) -> StyleRecipe {
        switch style {
        case .standard: return StyleRecipe()
        case .richContrast: return StyleRecipe(saturation: 1.05, contrast: 1.15, brightness: -0.02)
        case .vibrant: return StyleRecipe(saturation: 1.30, contrast: 1.05)
        case .warm: return StyleRecipe(saturation: 1.05, temperatureShift: 900)
        case .cool: return StyleRecipe(saturation: 1.02, temperatureShift: -900)
        }
    }

    // MARK: Gen-2 recipes

    static func gen2Recipe(_ style: StyleGen2) -> StyleRecipe {
        switch style {
        case .coolRose: return StyleRecipe(saturation: 1.05, temperatureShift: -500, tintShift: 8)
        case .neutral: return StyleRecipe()
        case .roseGold: return StyleRecipe(saturation: 1.08, temperatureShift: 500, tintShift: 6)
        case .gold: return StyleRecipe(saturation: 1.10, temperatureShift: 800)
        case .amber: return StyleRecipe(saturation: 1.12, temperatureShift: 1200)
        case .vibrant: return StyleRecipe(saturation: 1.35, contrast: 1.08)
        case .natural: return StyleRecipe(saturation: 1.05, contrast: 1.02)
        case .luminous: return StyleRecipe(saturation: 1.05, brightness: 0.08, contrast: 0.95)
        case .dramatic: return StyleRecipe(saturation: 1.15, contrast: 1.25, brightness: -0.06)
        case .quiet: return StyleRecipe(saturation: 0.85, contrast: 0.95, brightness: 0.03)
        case .cosy: return StyleRecipe(saturation: 1.05, temperatureShift: 700, brightness: 0.02)
        case .ethereal: return StyleRecipe(saturation: 0.90, brightness: 0.10, contrast: 0.90)
        case .mutedBW: return StyleRecipe(saturation: 0, contrast: 1.05)
        case .starkBW: return StyleRecipe(saturation: 0, contrast: 1.35, brightness: -0.02)
        case .bright: return StyleRecipe(saturation: 1.05, brightness: 0.10)
        }
    }

    // MARK: Apply

    /// Gen-1: style + Tone (-100...+100) + Warmth (-100...+100).
    static func applyGen1(_ image: CIImage, style: StyleGen1, tone: Double, warmth: Double) -> CIImage {
        let r = gen1Recipe(style)
        var out = image
        out = out.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: r.saturation,
            kCIInputContrastKey: r.contrast,
            kCIInputBrightnessKey: r.brightness + tone / 100.0 * 0.12
        ])
        let temperature = 6500 + r.temperatureShift + warmth * 9
        out = out.applyingFilter("CITemperatureAndTint", parameters: [
            "inputNeutral": CIVector(x: temperature, y: 6500 + r.tintShift)
        ])
        return out
    }

    /// Gen-2: style + Tone (0...100) + Color (0...100) + Palette (0...100).
    /// Palette lerps between the original and the fully styled image.
    static func applyGen2(_ image: CIImage, style: StyleGen2, tone: Double, color: Double, palette: Double) -> CIImage {
        let r = gen2Recipe(style)
        let toneNorm = tone / 100.0        // 0 = deep shadows, 1 = bright shadows
        let colorNorm = color / 100.0      // 0 = desaturated, 1 = saturated
        var out = image
        out = out.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: r.saturation * (0.6 + 0.8 * colorNorm),
            kCIInputContrastKey: r.contrast,
            kCIInputBrightnessKey: r.brightness + (toneNorm - 0.5) * 0.16
        ])
        let temperature = 6500 + r.temperatureShift
        out = out.applyingFilter("CITemperatureAndTint", parameters: [
            "inputNeutral": CIVector(x: temperature, y: 6500 + r.tintShift)
        ])
        // Palette: blend original <-> styled.
        let mix = max(0, min(1, palette / 100.0))
        guard mix < 1 else { return out }
        guard mix > 0 else { return image }
        let mask = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: CGFloat(mix)))
            .cropped(to: image.extent)
        return out.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: image,
            kCIInputMaskImageKey: mask
        ])
    }

    // MARK: Portrait — depth-based background blur + lighting (approximation)

    /// Applies a depth-masked background blur and a lighting effect.
    /// `aperture` is the f-number shown in the UI (smaller = stronger blur).
    static func applyPortrait(image: CIImage, depth: AVDepthData, aperture: Double, lighting: PortraitLighting) -> CIImage {
        let depthMap = CIImage(cvPixelBuffer: depth.depthDataMap)
        // Foreground mask: near pixels (small depth) are foreground.
        // Normalise depth into a 0...1 mask via a smooth threshold.
        let focusDepth: Double = 0.35
        let mask = depthMap
            .applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0,
                kCIInputBrightnessKey: 1.0 - focusDepth,
                kCIInputContrastKey: 2.0
            ])
        let blurRadius = max(0, (4.0 - aperture) * 6.0)
        var background = image.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blurRadius])
        var foreground = image

        // Lighting effects (approximation of Apple's 6 effects).
        switch lighting {
        case .natural:
            break
        case .studio:
            foreground = foreground.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.4])
        case .contour:
            foreground = foreground.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1.2, kCIInputBrightnessKey: 0.02
            ])
        case .stage:
            background = background.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: -0.9, kCIInputSaturationKey: 0.2
            ])
        case .stageMono:
            background = background.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: -0.9, kCIInputSaturationKey: 0
            ])
            foreground = foreground.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        case .highKeyMono:
            background = background.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: 0.9, kCIInputSaturationKey: 0
            ])
            foreground = foreground.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0, kCIInputBrightnessKey: 0.1
            ])
        }

        return foreground.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: background,
            kCIInputMaskImageKey: mask
        ])
    }
}
