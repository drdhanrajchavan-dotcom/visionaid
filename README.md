# VisionAid

VisionAid is an accessibility product prototype built on Meta Ray-Ban glasses and the Meta Wearables Device Access Toolkit (DAT). It gives blind and low-vision users spoken scene awareness, sign reading, and hands-free environmental guidance through an iPhone companion app.

This repo is optimized for a revenue-track hackathon story: the product is not just a technical demo, it is a paid-accessibility service concept for schools, clinics, disability organizations, employers, and families who want to sponsor safer independent navigation for blind users.

## Revenue Track Positioning

VisionAid is positioned as a sponsor-backed accessibility product.

Potential customers and buyers:
- Families sponsoring access for a blind family member
- Schools and universities supporting visually impaired students
- Employers funding workplace accessibility tools
- Clinics, rehabilitation programs, and nonprofits distributing assistive access

Why this can be monetized:
- It reduces friction versus custom hardware by using consumer smart glasses plus iPhone
- It turns raw camera input into spoken context with low interaction cost
- It can be sold as sponsored access, organizational licensing, or device-plus-service bundles

Landing-page CTA for this project:
- “Sponsor access for a blind user”

## What Was Done Yesterday

Yesterday’s work was setup only, done through Claude:
- copied in Meta’s official `CameraAccess` sample as the starting point
- configured the Meta DAT SDK in Xcode
- pinned `meta-wearables-dat-ios` to `0.6.0`
- fixed signing and local project setup so the sample could build and run
- added the initial repository structure and agent guidance files

Yesterday did not include the VisionAid product layer itself.

## What Was Built Today

Today’s work turned the starter app into a product prototype:
- social-awareness experience for blind and low-vision users
- live spoken narration from camera input
- Apple Vision observation extraction before narration
- on-device Gemma 3 narration path for iPhone using MLX Swift
- LM Studio local-model path retained for laptop and local debugging
- debug toggle to switch between `Gemma`, `LM Studio`, and `Demo`
- automatic fallback from Gemma to LM Studio when Gemma fails
- voice query support with Speech recognition
- spoken answers with `AVSpeechSynthesizer`
- trusted contacts flow for consent-based contact awareness
- simulator demo loop using MockDeviceKit plus a Mac webcam bridge

## Current Product Architecture

The app has two narration paths on purpose:

1. `Gemma` via MLX Swift
: Intended for physical iPhone use. This is the on-device path.

2. `LM Studio`
: Intended for local development and laptop-based testing. This path talks to a local model server on the Mac.

Both paths remain in the codebase.

Current narration stack:
- Meta DAT handles glasses connection and camera streaming
- Apple Vision extracts structured observations from frames
- A narration backend converts those observations into 1-2 sentence spoken guidance
- TTS reads the result aloud to the user

## Demo Modes

### Physical iPhone

Use this mode for the real product story:
- Meta Ray-Ban glasses stream through DAT
- iPhone runs Gemma locally through MLX Swift
- narration happens on device
- no internet is required for narration once the model is available locally

### Simulator and Laptop Demo

Use this mode for local development and screen-recorded demos:
- MockDeviceKit stands in for glasses transport
- bundled mock video keeps DAT transport stable in simulator
- Mac webcam bridge feeds live laptop-camera frames into the awareness UI
- LM Studio can be used as the local narration backend on the Mac

## Key Features

- scene narration for navigation and context
- sign and text reading from observed frames
- safety-oriented spoken guidance
- voice questions about the current scene
- trusted contacts awareness model
- quiet-moment speaking behavior to avoid interrupting conversation

## Local Development Setup

### 1. Open the project

```bash
open CameraAccess.xcodeproj
```

### 2. Configure signing

In Xcode:
1. select the `CameraAccess` target
2. choose your Apple development team
3. replace the default bundle identifier with one you own

### 3. Meta DAT prerequisites

- install the Meta AI app on the phone
- pair the Meta Ray-Ban glasses
- enable Developer Mode in the Meta AI app

### 4. Build

```bash
xcodebuild build \
  -skipMacroValidation \
  -project CameraAccess.xcodeproj \
  -scheme CameraAccess \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.4.1'
```

`-skipMacroValidation` is needed on the CLI because the MLX Hugging Face integration uses Swift macros.

## Simulator Workflow

For simulator development:
- MockDeviceKit provides the simulated glasses device
- DAT transport uses bundled mock media for stability
- the Mac webcam bridge provides live laptop camera frames to the awareness layer

Start the webcam bridge before running the simulator demo:

```bash
./scripts/start-mac-webcam-bridge.sh
```

Bridge endpoints:

```text
http://127.0.0.1:8765/frame.jpg
http://127.0.0.1:8765/health
```

When active, the simulator overlay shows that the Mac laptop camera is being used.

## Narration Backends

### On-device Gemma

The app includes `GemmaNarrationClient` for on-device narration on iPhone.

Current model path in code:
- `LLMRegistry.gemma3_1B_qat_4bit`

Notes:
- model download/load state is visible in the app
- there is a debug preload control so the model can be warmed before a demo
- the simulator is not a reliable proof target for MLX on this machine because MLX/Metal crashes during simulator runtime
- physical iPhone validation is the correct path for on-device proof

### LM Studio

LM Studio remains in the app for local testing.

Default local endpoint:

```text
http://127.0.0.1:1234/v1/chat/completions
```

Use LM Studio when:
- developing locally on the Mac
- running simulator demos
- debugging scene understanding without relying on the iPhone MLX path

## Verification

Build:

```bash
xcodebuild build \
  -skipMacroValidation \
  -project CameraAccess.xcodeproj \
  -scheme CameraAccess \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.4.1'
```

Unit tests:

```bash
xcodebuild test \
  -skipMacroValidation \
  -project CameraAccess.xcodeproj \
  -scheme CameraAccess \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.4.1' \
  -parallel-testing-enabled NO \
  -only-testing:CameraAccessTests
```

UI tests:

```bash
xcodebuild test \
  -skipMacroValidation \
  -project CameraAccess.xcodeproj \
  -scheme CameraAccess \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.4.1' \
  -parallel-testing-enabled NO \
  -only-testing:CameraAccessUITests
```

## Important Files

- `CameraAccess/CameraAccessApp.swift`: app launch and SDK setup
- `CameraAccess/ViewModels/WearablesViewModel.swift`: registration and device state
- `CameraAccess/ViewModels/DeviceSessionManager.swift`: DAT device-session lifecycle
- `CameraAccess/ViewModels/StreamSessionViewModel.swift`: streaming and photo capture
- `CameraAccess/ViewModels/SocialAwarenessViewModel.swift`: narration orchestration, voice queries, TTS
- `CameraAccess/ViewModels/GemmaNarrationClient.swift`: on-device Gemma narration
- `CameraAccess/ViewModels/VisionObservationExtractor.swift`: Apple Vision observation extraction
- `CameraAccess/Views/SocialAwarenessOverlayView.swift`: live awareness UI
- `Tools/MacWebcamBridge/`: local simulator webcam bridge
- `scripts/start-mac-webcam-bridge.sh`: bridge launcher
- `AGENTS.md`: repository-specific coding guidance

## References

- Meta DAT SDK: https://github.com/facebook/meta-wearables-dat-ios
- Meta developer docs: https://wearables.developer.meta.com/docs/develop/
- Meta AI-readable docs: https://wearables.developer.meta.com/llms.txt?full=true

## Current Status

This repo is no longer just a Meta SDK starter.

It is now a working VisionAid prototype with:
- Meta DAT streaming
- Apple Vision scene extraction
- on-device Gemma path for iPhone
- LM Studio fallback/local-debug path
- a simulator-friendly demo loop

That is the state the public repo should represent.
