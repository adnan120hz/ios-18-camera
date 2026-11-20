import LockedCameraCapture
import SwiftUI

// Locked Camera Capture Extension — the camera experience that opens from
// the Lock Screen, Control Center, or the Action button while the phone
// is locked (iOS 18+, WWDC24 session 10204).
//
// Hard rules (Apple terminates the extension if violated):
//  - show the camera viewfinder IMMEDIATELY — no welcome screen;
//  - keep a capture session active and use AVCaptureEventInteraction for
//    hardware buttons;
//  - NO network access, NO App Group, NO shared UserDefaults;
//  - the extension container is wiped when the extension suspends.

@main
struct CaptureExtension: LockedCameraCaptureExtension {
    var body: some LockedCameraCaptureExtensionScene {
        LockedCameraCaptureUIScene { session in
            CaptureView(session: session)
        }
    }
}

struct CaptureView: View {
    let session: LockedCameraCaptureSession
    @StateObject private var camera = CameraManager()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreviewView(manager: camera)
                .ignoresSafeArea()

            VStack {
                Spacer()
                HStack {
                    Spacer()
                    // Shutter
                    Button {
                        camera.capturePhoto()
                    } label: {
                        ZStack {
                            Circle()
                                .stroke(Color.white, lineWidth: 4)
                                .frame(width: 72, height: 72)
                            Circle()
                                .fill(Color.white)
                                .frame(width: 58, height: 58)
                        }
                    }
                    Spacer()
                    // Open the full app (explicit user tap only)
                    Button {
                        Task {
                            do {
                                try await session.openApplication(
                                    for: NSUserActivity(activityType: NSUserActivityTypeLockedCameraCapture)
                                )
                            } catch {
                                // Opening failed (e.g. device still locked) — ignore.
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.forward.app")
                            .font(.system(size: 22))
                            .foregroundColor(.white)
                            .frame(width: 48, height: 48)
                            .background(Color.white.opacity(0.25))
                            .clipShape(Circle())
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 32)
            }
        }
        .onAppear {
            // Captures go into the session content directory; the main app
            // picks them up via LockedCameraCaptureManager.
            camera.savePhotoData = { [weak camera] data in
                let url = session.sessionContentURL
                    .appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension("jpg")
                try? data.write(to: url)
                _ = camera
            }
            camera.start()
        }
        .onDisappear {
            camera.stop()
        }
    }
}
