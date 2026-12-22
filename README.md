# iOS 18 Camera (community camera app)

A SwiftUI/AVFoundation camera MVP inspired by the supplied iOS Camera screenshots. It uses public Apple APIs only and does not modify iOS or call private APIs.

## Implemented in this MVP

- Live camera preview with a custom Core Image style preview and still-photo processing.
- Photo capture, Photo Library add-only saving, latest-capture preview.
- Video recording, microphone permission only when recording is requested, and pause/resume on iOS 18+.
- Front/back camera switching, 1×/2× zoom stops (clamped to the active device), flash, timer, exposure compensation, focus/exposure tap, composition grid, and aspect-ratio crop for saved photos.
- Custom Standard / Amber / Rose Gold grading controls. These are app-authored effects, not Apple Photographic Styles or Apple's skin-tone pipeline.
- High/automatic video stabilization when the active output connection reports support. This is not Apple Camera's Action mode and may have different crop, frame rate, or quality.

Only Photo and Video modes capture in this MVP. Cinematic, Slo-Mo, Portrait, and Panorama labels are shown as unavailable rather than silently producing a different kind of capture. Live Photos, hardware-dependent lens switching, and Camera Control integration are not implemented.

## Build locally

Requires Xcode 16.4 or compatible Xcode and iOS 17 SDK/deployment support:

```sh
xcodebuild -project ios-18-camera.xcodeproj \
  -scheme ios-18-camera -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' build
```

## GitHub Actions

The manual workflow is `.github/workflows/build-unsigned-ipa.yml`. Run **Build unsigned iOS IPA** using `workflow_dispatch`. It selects Xcode 16.4 on `macos-15`, builds without signing, wraps the `.app` in a `Payload/` directory, and uploads an artifact. No signing secrets are used.

An unsigned IPA is not installable directly by iOS. Sideload installation still requires an accepted signing/provisioning method. The workflow does not sign, install, or distribute the app.

## Permissions and device testing

Camera permission is required for the live viewfinder; microphone permission is requested only when video recording begins. The app requests add-only Photos access when saving an image or movie. Test capture, orientation, stabilization, supported frame rates and thermal behavior on physical iPhone hardware; simulator builds cannot verify these.

Minimum deployment target is iOS 17.0. The interface targets iPhone 14 and newer, with controls gated by runtime camera capabilities where available.
