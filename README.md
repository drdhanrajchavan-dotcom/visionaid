# VisionAid

An open reference implementation of an **on-device scene narration pipeline** for iOS, built on Meta Ray-Ban glasses via the [Meta Wearables Device Access Toolkit](https://github.com/facebook/meta-wearables-dat-ios) (DAT).

VisionAid streams camera frames from the glasses, extracts structured observations with Apple Vision, converts them into short spoken descriptions using a quantized language model running locally on the iPhone, and speaks them aloud. No frame ever leaves the device.

The intended users are blind and low-vision people who want ambient context about their surroundings — what's in the room, what a sign says, whether someone is nearby.

> [!IMPORTANT]
> **This is not a mobility aid and not a safety device.** VisionAid provides supplementary context only. It must not be relied on for obstacle avoidance, street crossing, hazard detection, or any decision where an error could cause injury. It is not a substitute for a white cane, a guide dog, or orientation-and-mobility training. The narration model is small, quantized, and will confidently describe things that are not there. See [Limitations](#limitations).

> [!NOTE]
> **Status: early prototype.** The DAT SDK is in developer preview. This project has not yet been tested with blind or low-vision users, has no evaluation harness, and has known gaps listed in [Roadmap](#roadmap). Treat it as a working architectural reference, not a shippable product.

---

## Why this exists

The DAT SDK gives developers camera access on Meta's AI glasses, but wiring a complete assistive pipeline on top of it involves several decisions that aren't obvious from the SDK surface alone:

- how to get from raw frames to something a language model can usefully describe, without shipping every frame to a server
- how to run a language model on-device on iPhone with acceptable latency
- how to develop and demo any of this without owning a pair of glasses

VisionAid is a worked answer to all three, published so the next person building assistive tech on DAT doesn't have to rediscover it. The simulator path in particular — MockDeviceKit plus a Mac webcam bridge — removes the hardware requirement for day-to-day development, which is useful to anyone building on DAT, assistive or otherwise.

## Architecture

```
Meta Ray-Ban glasses
        │  (DAT camera stream)
        ▼
  Apple Vision  ──►  structured observations
        │             (objects, text, faces, layout)
        ▼
Narration backend  ──►  1–2 sentence description
        │             Gemma 3 1B (MLX Swift, on-device)
        │             LM Studio (local dev only)
        ▼
AVSpeechSynthesizer  ──►  spoken output
```

Two narration backends exist deliberately:

| Backend | Runs on | Purpose |
| --- | --- | --- |
| **Gemma 3 via MLX Swift** | iPhone, on-device | The real path. `LLMRegistry.gemma3_1B_qat_4bit`. No network required once the model is cached. |
| **LM Studio** | Mac, `127.0.0.1:1234` | Local development and simulator work only. Not a shipping path. |

The app falls back from Gemma to LM Studio automatically when Gemma fails to load, and a debug toggle switches between Gemma, LM Studio, and a canned Demo mode.

**Why on-device matters here:** the camera feed of a blind user's home, workplace, and daily movements is about as sensitive as personal data gets. Keeping inference local is a design constraint, not an optimisation.

## Features

- Continuous scene narration from the glasses camera
- Sign and text reading from observed frames
- Voice queries about the current scene (Speech framework → narration backend → TTS)
- Trusted-contacts model for consent-based recognition of known people
- Quiet-moment heuristics so narration doesn't talk over conversation

## Requirements

- Xcode 26 or later, iOS 26 SDK
- An Apple Developer account for signing
- For the hardware path: Meta Ray-Ban glasses, the Meta AI app, Developer Mode enabled, and a registered organisation in the [Wearables Developer Center](https://wearables.developer.meta.com/)
- For the simulator path: a Mac with a webcam. No glasses needed.
- `meta-wearables-dat-ios` is pinned to 0.6.0 via SPM

## Getting started

```bash
git clone https://github.com/drdhanrajchavan-dotcom/visionaid.git
cd visionaid
open CameraAccess.xcodeproj
```

In Xcode, select the `CameraAccess` target, choose your development team, and replace the bundle identifier with one you own.

### Build

```bash
xcodebuild build \
  -skipMacroValidation \
  -project CameraAccess.xcodeproj \
  -scheme CameraAccess \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.4.1'
```

`-skipMacroValidation` is required on the command line because the MLX Hugging Face integration uses Swift macros.

### Simulator development (no glasses required)

Start the webcam bridge first:

```bash
./scripts/start-mac-webcam-bridge.sh
```

It serves frames at `http://127.0.0.1:8765/frame.jpg` with a health check at `/health`. Run the app in the simulator; MockDeviceKit stands in for the glasses transport, bundled mock media keeps the DAT session stable, and the overlay indicates when live Mac camera frames are in use.

MLX/Metal is not reliable under the iOS simulator, so on-device narration must be validated on physical hardware. Use LM Studio as the narration backend for simulator work.

### Tests

```bash
xcodebuild test \
  -skipMacroValidation \
  -project CameraAccess.xcodeproj \
  -scheme CameraAccess \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.4.1' \
  -parallel-testing-enabled NO \
  -only-testing:CameraAccessTests
```

Swap `-only-testing:CameraAccessUITests` for the UI suite.

## Project layout

| Path | Responsibility |
| --- | --- |
| `CameraAccess/CameraAccessApp.swift` | App launch, SDK setup |
| `CameraAccess/ViewModels/WearablesViewModel.swift` | Registration and device state |
| `CameraAccess/ViewModels/DeviceSessionManager.swift` | DAT device-session lifecycle |
| `CameraAccess/ViewModels/StreamSessionViewModel.swift` | Streaming and photo capture |
| `CameraAccess/ViewModels/SocialAwarenessViewModel.swift` | Narration orchestration, voice queries, TTS |
| `CameraAccess/ViewModels/GemmaNarrationClient.swift` | On-device Gemma narration |
| `CameraAccess/ViewModels/VisionObservationExtractor.swift` | Apple Vision observation extraction |
| `CameraAccess/Views/SocialAwarenessOverlayView.swift` | Live awareness UI |
| `Tools/MacWebcamBridge/` | Simulator webcam bridge |
| `scripts/start-mac-webcam-bridge.sh` | Bridge launcher |
| `AGENTS.md` | Repository coding guidance for AI agents |

## Limitations

Stated plainly, because understating these in an accessibility project would be harmful:

- **The narration model hallucinates.** Gemma 3 1B at 4-bit will describe objects that aren't present and miss objects that are. There is currently no confidence signal exposed to the user.
- **No evaluation.** Narration quality is unmeasured. There is no benchmark, no regression test, and no way to tell whether a change made output better or worse.
- **Latency is uncharacterised** on physical hardware under sustained use, as is thermal and battery behaviour.
- **Not user-tested.** No blind or low-vision user has evaluated this. Design decisions about when to speak and what to prioritise are currently guesses.
- **Text reading inherits Apple Vision's limits** — angled, low-contrast, handwritten, and non-Latin-script text will fail at varying rates.
- **Developer preview SDK.** DAT behaviour may change; distribution requires Meta's Integration Review.

## Roadmap

- [ ] On-device validation on physical iPhone + glasses, with latency and thermal measurements
- [ ] A narration evaluation harness: held-out frames, reference descriptions, automated scoring, run on every change
- [ ] Extract the narration layer (Vision extraction → model → speech) into a standalone, DAT-independent Swift package under an OSI licence
- [ ] Structured user testing with blind and low-vision users through disability organisations
- [ ] Explicit uncertainty in narration output rather than uniformly confident phrasing
- [ ] VoiceOver audit of the companion app UI

## Contributing

Issues and pull requests are welcome, particularly from people with lived experience of vision loss and from developers working on DAT.

Before contributing, note the licensing constraints in [LICENSE](LICENSE) and [NOTICE](NOTICE): this repository derives from Meta's `CameraAccess` sample and is **not** under an open source licence. Contributions to DAT-derived portions are governed by the Meta Wearables Developer Terms. If you want to contribute under an OSI licence, the extracted narration package (see Roadmap) is the right target once it exists.

## Licence and provenance

This repository is **source-available, not open source.** It began as a fork of Meta's `CameraAccess` sample from `facebook/meta-wearables-dat-ios` and is governed by the [Meta Wearables Developer Terms](https://wearables.developer.meta.com/terms). See [LICENSE](LICENSE) and [NOTICE](NOTICE) for the details and for which files are original work.

VisionAid is an independent project. It is not affiliated with, endorsed by, or sponsored by Meta Platforms, Inc. or its affiliates.

## References

- [Meta Wearables DAT for iOS](https://github.com/facebook/meta-wearables-dat-ios)
- [Meta Wearables developer documentation](https://wearables.developer.meta.com/docs/develop/)
- [MLX Swift](https://github.com/ml-explore/mlx-swift)
