# Meta Glasses iOS Starter

Starter repo for building an iOS app with the Meta Wearables Device Access Toolkit (DAT).

This repo is initialized from Meta's official `CameraAccess` sample app and keeps the sample target name for now so the Xcode project stays close to the upstream reference. It already includes registration, camera permission flow, `DeviceSession` management, camera streaming, photo capture, and MockDeviceKit debug support.

## What Is Set Up

- Git repository initialized.
- Meta DAT `AGENTS.md` installed for Codex and other agentic tools.
- Meta DAT `.claude/` skills installed for Claude Code.
- Official `CameraAccess.xcodeproj` copied in as the app starter.
- Swift package dependency pinned to `facebook/meta-wearables-dat-ios` version `0.6.0`.
- App signing changed away from Meta's internal team/profile values.
- Root `.gitignore` added for Xcode and local build artifacts.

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

## Useful Entry Points

- App launch and SDK configuration: `CameraAccess/CameraAccessApp.swift`
- Registration and device list: `CameraAccess/ViewModels/WearablesViewModel.swift`
- Device session lifecycle: `CameraAccess/ViewModels/DeviceSessionManager.swift`
- Streaming and photo capture: `CameraAccess/ViewModels/StreamSessionViewModel.swift`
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
