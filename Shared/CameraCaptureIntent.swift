import AppIntents
import LockedCameraCapture

// Launch intent for the Locked Camera Capture Extension.
// Included in ALL THREE targets (main app, widget extension, capture
// extension) — required by Apple (WWDC24 session 10204).
//
// appContext (max 4 KB) carries the small config shared between the app
// and the extension: last camera (front/back), last mode, active style.
// The extension reads appContext first, then falls back to defaults.

struct OpenCameraIntent: CameraCaptureIntent {
    static var title: LocalizedStringResource = "Open iOS 18 Camera"
    static var description: IntentDescription? = IntentDescription("Open the camera to take a photo or video.")

    @Parameter(title: "Mode")
    var mode: String?

    func perform() async throws -> some IntentResult {
        .result()
    }
}
