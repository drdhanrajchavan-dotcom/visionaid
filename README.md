# Meta Glasses iOS Starter

Starter repo for building an iOS app with the Meta Wearables Device Access Toolkit (DAT).

This repo is initialized from Meta's official `CameraAccess` sample app and keeps the sample target name for now so the Xcode project stays close to the upstream reference. It now prototypes a social-awareness accessibility layer on top of DAT camera streaming, photo capture, MockDeviceKit debug support, voice questions, low-volume spoken output, and consented trusted contacts.

## What Is Set Up

- Git repository initialized.
- Meta DAT `AGENTS.md` installed for Codex and other agentic tools.
- Meta DAT `.claude/` skills installed for Claude Code.
- Official `CameraAccess.xcodeproj` copied in as the app starter.
- Swift package dependency pinned to `facebook/meta-wearables-dat-ios` version `0.6.0`.
- App signing changed away from Meta's internal team/profile values.
- Root `.gitignore` added for Xcode and local build artifacts.
- Simulator development wired through `MWDATMockDevice` / MockDeviceKit.
- XCUITest launch auto-pairs mock glasses with registration and permissions granted.

## Prototype App

The app is now shaped around social awareness for visually impaired users:

- Low-rate scene-understanding loop that samples the live stream every 5 seconds.
- Safety/social/answer priority model.
- Safety and direct answers speak immediately; social context waits for quiet moments detected from the mic.
- Voice questions through Speech recognition, with higher-resolution DAT photo capture for query context.
- Low-volume text-to-speech output through the active audio route.
- Trusted contacts sheet for consent-based photo registration.
- Dignity-first scene prompt in `SocialAwarenessPrompt.system`.

Scene understanding now defaults to LM Studio in normal Debug runs and falls back to the demo provider if the local server is unavailable. UI tests keep using the demo provider for deterministic runs.

## Simulator Mock Device Mapping

In a Debug simulator run outside XCTest:

- Bundled `plant.mp4` video -> MockDeviceKit glasses camera transport.
- Laptop webcam -> live simulator scene-awareness feed through the local Mac webcam bridge.
- Laptop mic -> voice questions and ambient pause detection through `AVAudioSession`.
- Laptop speaker -> low-volume spoken awareness through `AVSpeechSynthesizer`.

The SDK exposes `setCameraFeed(cameraFacing:)` for front/back camera mock input, but on the current iOS Simulator it can fail inside the simulator capture backend and prevent streaming from starting. Keep MockDeviceKit on a video file in Simulator. For laptop-camera input, run the local bridge below; the app will prefer that bridge for the visible feed and Gemma scene analysis while DAT keeps the simulator-safe mock video transport alive.

Start the Mac webcam bridge before pressing Start awareness in the simulator:

```bash
./scripts/start-mac-webcam-bridge.sh
```

On first run, macOS may ask for camera access for Terminal or the process that launched the bridge. Allow it in System Settings > Privacy & Security > Camera, then restart the bridge if needed. The bridge serves only localhost by default:

```text
http://127.0.0.1:8765/frame.jpg
http://127.0.0.1:8765/health
```

When the bridge is running, the simulator overlay says `Using Mac laptop camera`. If it is not running, the app continues to use the bundled mock video.

The DAT stream transport remains on the sample's stable low-resolution 24 FPS configuration because MockDeviceKit currently rejects the stream when photo capture is configured with a very low transport frame rate. The scene-understanding layer is still low-FPS: it samples frames every 5 seconds and only requests higher-resolution captures for queries.

## Local Gemma

LM Studio is available at:

```text
http://127.0.0.1:1234/v1/chat/completions
```

The app uses:

```text
gemma-4-e4b-it
```

Found local files:

```text
~/.lmstudio/models/lmstudio-community/gemma-4-E4B-it-GGUF/gemma-4-E4B-it-Q4_K_M.gguf
~/.lmstudio/models/lmstudio-community/gemma-4-E4B-it-GGUF/mmproj-gemma-4-E4B-it-BF16.gguf
```

Also present:

```text
~/.lmstudio/models/lmstudio-community/medgemma-4b-it-MLX-4bit/model.safetensors
~/.lmstudio/models/bartowski/google_gemma-4-31B-it-GGUF/
```

For simulator use, open LM Studio, start the local server on port 1234, and load `gemma-4-e4b-it`. The iOS simulator can call the Mac localhost endpoint directly. For a physical iPhone, use the Mac's LAN IP instead of `127.0.0.1` and keep the model server on a trusted network.

## Local Verification

This workspace has been checked with Xcode 26.4 command-line tools and the iOS 26.4.1 simulator runtime.

Build:

```bash
xcodebuild build \
  -project CameraAccess.xcodeproj \
  -scheme CameraAccess \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.4.1'
```

Unit tests:

```bash
xcodebuild test \
  -project CameraAccess.xcodeproj \
  -scheme CameraAccess \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.4.1' \
  -parallel-testing-enabled NO \
  -only-testing:CameraAccessTests
```

UI tests:

```bash
xcodebuild test \
  -project CameraAccess.xcodeproj \
  -scheme CameraAccess \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.4.1' \
  -parallel-testing-enabled NO \
  -only-testing:CameraAccessUITests
```

Run tests with normal simulator signing. Avoid `CODE_SIGNING_ALLOWED=NO` for test runs because DAT startup uses signing-related runtime services.

## Open The App

Open:

```bash
open CameraAccess.xcodeproj
```

Then in Xcode:

1. Select the `CameraAccess` app target.
2. Set your Apple developer team under Signing & Capabilities.
3. Change the bundle identifier from `com.example.MetaGlassesStarter` to one you own.
4. Run on a physical iPhone.

## Meta Setup

For Developer Mode:

1. Install/update the Meta AI app.
2. Pair your glasses in the Meta AI app.
3. Enable Developer Mode in Meta AI.
4. Launch the iOS app and tap Connect.

For release-channel testing later, replace the `MWDAT` values in `CameraAccess/Info.plist` with values from the Meta Wearables Developer Center:

- `MetaAppID`
- `ClientToken`
- `TeamID`
- `AppLinkURLScheme`

## Mock Device Testing

For simulator development, the SDK-provided MockDeviceKit is the device stand-in. There is no separate simulator assistant app to install in this repo path; the mock device support comes from the `MWDATMockDevice` package target.

The app has two mock-device paths:

- Debug menu: run a Debug build and open the on-screen MockDeviceKit controls.
- UI tests: launch with `--ui-testing`, which enables MockDeviceKit, marks the app registered/permitted, pairs Ray-Ban Meta mock glasses, sets a video feed, and sets a small captured-photo fixture.

`CameraAccess/TestResources/plant_capture.jpg` is intentionally small. The original `plant.png` is fine as a visual fixture, but it is large enough to make MockDeviceKit photo transport unreliable in simulator tests.

## Crash Note

If the app crashes at `static Wearables.shared.getter`, check startup order. `Wearables.configure()` must finish before anything touches `Wearables.shared` or `MockDeviceKit.shared`; MockDeviceKit internally uses the shared Wearables instance.

## Useful Entry Points

- App launch and SDK configuration: `CameraAccess/CameraAccessApp.swift`
- Registration and device list: `CameraAccess/ViewModels/WearablesViewModel.swift`
- Device session lifecycle: `CameraAccess/ViewModels/DeviceSessionManager.swift`
- Streaming and photo capture: `CameraAccess/ViewModels/StreamSessionViewModel.swift`
- Social awareness loop, voice query, TTS, and prompt: `CameraAccess/ViewModels/SocialAwarenessViewModel.swift`
- Social awareness overlay: `CameraAccess/Views/SocialAwarenessOverlayView.swift`
- Trusted contact registration: `CameraAccess/Views/TrustedContactsView.swift`
- DAT config and iOS permissions: `CameraAccess/Info.plist`
- Codex/agent guidance: `AGENTS.md`
- Claude Code guidance: `.claude/skills/`

## References

- Meta iOS SDK repo: https://github.com/facebook/meta-wearables-dat-ios
- Full AI-readable docs: https://wearables.developer.meta.com/llms.txt?full=true
- AI-assisted setup: https://wearables.developer.meta.com/docs/ai-assisted/
- SDK docs: https://wearables.developer.meta.com/docs/develop/

## Notes

The `llms.txt` docs are labeled v0.6, but some snippets still show the older direct `StreamSession(...)` pattern. For this project, prefer the current sample pattern: create/start a `DeviceSession`, then attach camera streaming with `deviceSession.addStream(config:)`.
