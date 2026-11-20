import SwiftUI

// iOS 18 Camera — a replica of the iOS 18 Camera app UI, built with
// AVFoundation. Photographic Styles, Portrait lighting and Night Mode are
// approximations (Core Image / depth), NOT Apple's own pipeline.
// See About in-app and README.md.

@main
struct iOS18CameraApp: App {
    @StateObject private var camera = CameraManager()

    var body: some Scene {
        WindowGroup {
            CameraView()
                .environmentObject(camera)
                .statusBar(hidden: true)
                .preferredColorScheme(.dark)
                .onAppear { camera.start() }
                .onDisappear { camera.stop() }
        }
    }
}
