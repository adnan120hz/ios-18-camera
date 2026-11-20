# iOS 18 Camera

A replica of the iOS 18 Camera app, built with SwiftUI + AVFoundation.
Built with Xcode 16 (below Xcode 26), so there is no Liquid Glass anywhere
in the app.

Not affiliated with Apple. Not the Apple Camera app.

## Features (v1.0)

- Live viewfinder, modes Photo / Video / Portrait / Slo-Mo
- Mode row + swipe, chevron tray, zoom pills (.5 / 1 / 2 / 5x) + pinch zoom
- Tap-to-focus + exposure drag, AE/AF LOCK (long-press)
- Shutter + QuickTake (hold shutter in Photo mode = video), burst (swipe shutter left)
- Flip camera, last-photo thumbnail, flash (tap + long-press menu Auto/On/Off)
- Timer Off / 3s / 5s / 10s, aspect ratio 4:3 / 16:9 / Square
- Exposure slider, grid overlay, RAW MAX + Live Photo (when the device supports them)
- **Video pause / resume** (`AVCaptureMovieFileOutput.pauseRecording()` /
  `resumeRecording()`) — one file, unlimited pause/resume cycles
- **Photographic Styles — both generations as standalone features**
  (no iPhone-model gating, by design):
  - Classic (gen-1): Standard, Rich Contrast, Vibrant, Warm, Cool +
    Tone / Warmth sliders
  - Palette (gen-2): 15 styles (5 Undertones + 10 Moods) + 2D Tone×Color
    pad + Palette slider
- Portrait: 6 lighting effects + Depth ƒ slider
- Night Mode toggle (long-exposure approximation)
- Video resolution HD / 4K + 24 / 30 / 60 fps

## Camera Control

Three separate mechanisms (WWDC24 session 10204, WWDC25 session 253):

1. **Click = shutter.** `AVCaptureEventInteraction` on the preview view.
   Primary = Camera Control button / Action button / Volume Down.
   Secondary = Volume Up only, swallowed with an empty handler so the
   volume does not change while the camera is open. **Testable on iPhone 14
   via the volume buttons.**
2. **Light-press / swipe = system overlay.** iOS draws a Clean Preview
   overlay with the controls this app registers via `AVCaptureControl`
   (Zoom, Exposure, Styles picker with the 15 gen-2 names, Palette slider,
   Depth slider). The app never receives the light-press or swipe itself.
   `session.supportsControls` is false on iPhone 14, so the block is
   skipped without crashing. **Needs an iPhone 16 to test.**
3. **Launch from the button = Locked Camera Capture Extension.**
   The `CaptureExtension` target provides the lock-screen camera
   experience, and the `WidgetExtension` target provides the Control
   Center / Lock Screen / Action button control (`CameraCaptureIntent`).
   **Needs an iPhone 16 to test.** Sideloading the extension with a free
   personal certificate is **not yet verified** — if it fails to install,
   the fallback is v1.0 without the extensions (main app only: in-app
   Camera Control + volume shutter still work).

## Honest notes

- Photographic Styles, Portrait blur/lighting, and Night Mode are
  **approximations** (Core Image / depth). Apple has no public API for
  its Photographic Styles pipeline, Portrait lighting, or Night Mode.
  They are labelled as approximations in the app's About screen.
- Styles are applied at capture time (not live in the viewfinder) in v1.0.
- Portrait only, v1.0. Landscape support comes later.

## Build

GitHub Actions (`.github/workflows/build-ipa.yml`, runner `macos-15`):
picks the newest Xcode 16 on the runner, archives unsigned, packages an
unsigned IPA artifact (`iOS18Camera-IPA`).

Locally (needs a Mac with Xcode 16):

```sh
xcodebuild archive -project iOS18Camera.xcodeproj -target iOS18Camera \
  -sdk iphoneos -configuration Release \
  -archivePath build/iOS18Camera.xcarchive CODE_SIGNING_ALLOWED=NO
mkdir -p Payload
cp -R build/iOS18Camera.xcarchive/Products/Applications/iOS18Camera.app Payload/
ditto -c -k --sequesterRsrc --keepParent Payload iOS18Camera-unsigned.ipa
```

## Structure

- `iOS18Camera/` — main app (SwiftUI + AVFoundation engine)
- `CaptureExtension/` — Locked Camera Capture Extension (lock-screen camera)
- `WidgetExtension/` — Control widget + `CameraCaptureIntent`
- `Shared/` — `CameraCaptureIntent`, included in all three targets
