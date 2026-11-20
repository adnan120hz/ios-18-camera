import AppIntents
import SwiftUI
import WidgetKit

// Widget Extension — provides the Control Center / Lock Screen / Action
// button control that launches the Locked Camera Capture Extension.

@main
struct WidgetExtension: WidgetBundle {
    var body: some Widget {
        CameraControlWidget()
    }
}

struct CameraControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.adnan120hz.ios18camera.control") {
            ControlWidgetButton(action: OpenCameraIntent()) {
                Label("Camera", systemImage: "camera")
            }
        }
        .displayName("iOS 18 Camera")
        .description("Open the camera to take a photo or video.")
    }
}
