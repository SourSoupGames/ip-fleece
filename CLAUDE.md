# CLAUDE.md — Recorder

Personal-use iOS audio recorder and demo library for a musician, modelled on the Samsung Galaxy Voice Recorder. It captures song ideas, rehearsals, vocals and acoustic instruments, then plays the collection back continuously or shuffled. It is not for the App Store.

The app is displayed as **Fleece** (`CFBundleDisplayName`). The bundle ID, target, product name, IPA and internal folders (`Application Support/Recorder/…`) stay `Recorder`. Never rename those. The visual design direction is `Fleece-design/DESIGN.md`, which is local only (gitignored).

**The full product spec is in `docs/SPEC.md`.** Read the relevant section before working on a feature. `docs/DEVICE_CHECKLIST.md` is the developer's on-phone test list.

## Principles
- Audio is irreplaceable. Never silently discard, overwrite or delete a recording. An awkwardly named file beats a lost one.
- Recordings are ordinary `.m4a` files in a Files-visible folder, with date-based names. The filesystem is the library; there is no database.
- Keep it small, native and dependency-free. Reliable capture comes before polish.
- Don't add features beyond `docs/SPEC.md` without asking. In particular, there is **no in-app file import** in v1.

## Hard constraints
- **No Mac.** The developer works on Windows. Xcode, the simulator and every build run on GitHub Actions macOS runners. The repo is **public**, so runner minutes are free.
- **XcodeGen.** `project.yml` is the single source of truth for targets, sources, Info.plist keys, deployment target and build settings. Never hand-edit or commit `.xcodeproj` / `.pbxproj`.
- **Free Apple ID signing.** CI builds an unsigned IPA, and the developer signs and installs it with Sideloadly. Nothing may need a paid account: no iCloud/CloudKit entitlements, App Groups, push notifications or Siri. Background audio (`UIBackgroundModes: [audio]`) and document-picker folder access are fine.
- **Bundle ID `com.lukehaney.recorder` is fixed once installed.** Changing it creates a new app container and orphans the user's recordings. The display name can change.
- **Apple frameworks only:** SwiftUI, UIKit where needed, Foundation, AVFoundation, MediaPlayer, UniformTypeIdentifiers, Observation, plus CoreMotion (tilt and shake) and SpriteKit (the info page's letters only). No third-party packages.
- **No guessing APIs.** No private APIs, and no invented signatures. If unsure, say so and check the SDK docs.
- Never tell the user to uninstall the app as an update or troubleshooting step. Uninstalling deletes `Documents/`.

## Stack
- iOS 17.0 deployment target. SwiftUI. Swift 5 language mode (`SWIFT_VERSION: "5.0"`); no Swift 6 strict-concurrency migration.
- `@Observable` models created once at the app root and injected. Never create audio engines in view bodies.
- `AVAudioRecorder` (capture and metering), `AVAudioPlayer` plus an explicit queue (playback), `AVAudioSession`, `MPRemoteCommandCenter` / `MPNowPlayingInfoCenter`.
- UI state lives on the main actor. File enumeration, coordination, copying and metadata loading run off the main thread.

## Layout
```
project.yml
Recorder/
  RecorderApp.swift
  Models/   Recording, RecordingStore, RecordingFilename, StorageLocation, RecoveryStore
  Audio/    AudioSessionManager, RecorderEngine, PlaybackEngine, PlaybackQueue
  Views/    RecordView, LibraryView, PlayerBar, RecordingRow, LiveWaveformView
  Resources/Assets.xcassets
RecorderTests/   RecordingFilenameTests, PlaybackQueueTests, RecordingStoreTests
.github/workflows/build.yml, test.yml
docs/SPEC.md, docs/DEVICE_CHECKLIST.md
```
Add files when a phase needs them. Don't scaffold empty ones.

## Build (CI)
- Runner `macos-15` (or a current image). Pin an Xcode version that the runner image manifest lists, never "latest". Pin action and XcodeGen versions. Log `xcodebuild -version`, `swift --version` and `xcodegen --version`.
- Cancel superseded runs on the same branch with workflow concurrency.
- `build.yml` (push, PR, manual) only does `xcodegen generate`, the unsigned device build, packaging and upload. All shell steps use `set -euo pipefail`.

```bash
xcodebuild -project Recorder.xcodeproj -scheme Recorder -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build

APP="build/Build/Products/Release-iphoneos/Recorder.app"
test -d "$APP"
mkdir -p ipa-staging/Payload && cp -R "$APP" ipa-staging/Payload/
(cd ipa-staging && zip -qr ../Recorder.ipa Payload)
unzip -l Recorder.ipa | grep -q 'Payload/Recorder.app/Info.plist'
```
- Upload `Recorder.ipa` on success, and the build log in all cases.
- Unit tests (XCTest) run only from the manually triggered `test.yml`, on a simulator chosen from `xcrun simctl list devices available`. Never hard-code a simulator name. Tests cover pure logic and temp-directory file operations only, never the mic, iCloud or lock screen.
- Never put credentials, certificates or provisioning profiles in the repo or CI.
- `.gitignore`: `*.xcodeproj`, `build/`, `ipa-staging/`, `*.ipa`, DerivedData.

## Implementation phases (in order; one phase per change set)
1. **Sideload proof.** Minimal app, `project.yml`, CI and IPA. The user installs it, then installs an update over the top.
2. **Recorder.** Permissions, session coordination, record/pause/resume/stop, stereo capture, recovery staging, safe naming, Files visibility, level meter.
3. **Library and playback.** Enumeration, display names, sorting, refresh, metadata, play/scrub, rename, share, confirmed delete.
4. **Continuous listening.** Queue, continuous/shuffle/repeat, player bar, background playback, lock-screen controls.
5. **Storage resilience.** External folder, bookmarks, coordinated transfer and retry, iCloud placeholders, recovery UI, interruption and route-change hardening.
6. **Polish.** Scrolling waveform, accessibility, large-library performance, timer and battery checks, full regression pass.

Each phase ends with a green build (tests are run manually) and a short list of device checks for the user.

## Working rules
- Say which phase and spec section a change addresses. Make one complete, compiling change, not several partial ones.
- Fix CI failures from the actual log. Don't rewrite unrelated code.
- Show and explain any diff to `project.yml` or the workflow.
- Be exact about verification: distinguish "reviewed", "CI green", "tests pass" and "user confirmed on device". A feature without device confirmation is **implemented, unverified**.
- No `try!`, no force-unwraps on file or audio resources, and no `try?` that hides an important error.
- Comment only the non-obvious parts: security-scoped access, session lifecycle, recovery, queue invariants.
- Never run destructive migrations or clear Documents, recovery storage, preferences or bookmarks without explicit approval.
- After each change, summarise the changed files, what was verified, the known limitations and the next device checks.
