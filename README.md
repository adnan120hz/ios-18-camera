# iOS 18 Camera

A SwiftUI camera app that recreates the iOS 18 Camera experience.

## Phase 1 — UI

The interface, matching the iOS 18 Camera app:

- Black full-screen viewfinder with a live camera preview (AVFoundation).
- Top bar: flash, chevron (expand/collapse controls), Night mode + Photographic
  Styles, and in video modes the recording timer + format label (`HD · 30`,
  `HD · 240` for slo-mo).
- Mode selector: TIME-LAPSE, SLO-MO, CINEMATIC, VIDEO, PHOTO, PORTRAIT,
  SPATIAL, PANO. The active mode is yellow; tapping a mode switches it.
- Shutter: white in photo modes, red in video modes (turns into a stop
  square while recording). Thumbnail (bottom-left) and flip-camera
  (bottom-right).
- Video modes show zoom pills (0.5x / 1x / 2) above the mode selector.
- Photo mode shows the Photographic Styles onboarding card once
  (Try It / Set Up Later).
- Expanded controls row (chevron, or swipe up on the viewfinder): flash,
  Night mode, Styles, aspect ratio (4:3 / 16:9 / 1:1), exposure slider,
  timer (Off / 3s / 5s / 10s).

No photo/video capture yet — that is Phase 2.

## Build

- Bundle ID: `com.adnan120hz.ios18camera`
- Deployment target: iOS 17.0
- No app extensions (ESign cannot sign the locked-capture extension, so the
  project ships the main app only).

GitHub Actions (`.github/workflows/build-ipa.yml`) builds an unsigned IPA
on every push to `main`.
