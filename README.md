# GlassMA — Music Assistant for Meta Ray-Ban Gen 2 (iOS)

Native iOS companion app built with the official **Meta Wearables Device Access Toolkit (DAT) SDK 1.2.0** that connects **Meta Ray-Ban Gen 2** glasses directly to **Music Assistant**.

## Features

- **Native Sendspin Audio Sink (`player@v1`, `controller@v1`, `metadata@v1`)**: Registers your Ray-Ban Meta Gen 2 glasses as a first-class synchronized Music Assistant player over WebSocket (`ws://<host>:8927/sendspin`) and streams lossless PCM directly over Bluetooth A2DP with configurable multi-room Bluetooth latency compensation.
- **Full Music Assistant WebSocket Client (API Schema 28–133+)**:
  - Sign in with username/password (automatically mints and Keychain-stores a long-lived access token) or paste an existing long-lived token.
  - Browse Playlists, Tracks, Albums, Artists, and Radio, or search across all Music Assistant providers.
  - Control any player in your home, transfer active queues to/from your glasses, and sync-group your glasses with room speakers.
- **Meta Wearables DAT 1.2.0 Integration (`MWDATCore`, `MWDATInputs`, `MWDATSpeech`, `MWDATMockDevice`)**:
  - Meta AI registration & `glassma://` callback handling.
  - `MWDATInputs` temple tap/swipe/drag/capture gesture mapping + out-of-the-box iOS `MPRemoteCommandCenter` / Bluetooth AVRCP support (works while your iPhone is locked in your pocket).
  - `MWDATSpeech` on-glasses speech recognition with natural voice commands (`"play Daft Punk"`, `"play chill jazz radio"`, `"play Miles Davis in the living room"`, `"what's playing"`, `"volume 60"`, `"transfer music to kitchen"`, `"group with living room"`) and ear-level TTS voice confirmations.
  - `VoiceInvocationsStream` support for `"Hey Meta, start GlassMA"`.
  - Built-in Debug `MockDeviceKit` simulator for hardware-free testing.

## Project Structure

```text
.
├── mise.toml                          # Reproducible toolchain & task runner (Swift, XcodeGen, Zizmor, gh)
├── Packages/GlassMACore/              # Cross-platform Swift 6 package (MA WS client, Sendspin, ClockSync, VoiceCommandParser)
├── ios/
│   ├── project.yml                    # XcodeGen project definition referencing meta-wearables-dat-ios 1.2.0
│   ├── Config/MetaWearables.xcconfig  # DAT build settings (override locally via untracked Local.xcconfig)
│   └── GlassMA/                       # Native SwiftUI iOS app (AVAudioEngine, MediaPlayer, MWDAT*)
├── release-please-config.json         # Automated semantic releases & version bumps
└── .github/
    ├── dependabot.yml                 # Automated dependency updates (GitHub Actions & SwiftPM)
    ├── zizmor.yml                     # GitHub Actions security audit configuration
    └── workflows/                     # CI (Linux Swift tests + macOS Xcode build), Release Please, Zizmor
```

## Quick Start

### 1. Install dependencies with `mise`

```bash
mise trust
mise install
```

### 2. Run cross-platform unit tests & workflow security audit

```bash
mise run test-core
mise run audit-workflows
```

### 3. Configure Meta Wearables credentials (for non-Developer-Mode builds)

Create `ios/Config/Local.xcconfig` (gitignored):

```xcconfig
META_APP_ID = <your Meta Wearables Application ID>
CLIENT_TOKEN = <your Meta Wearables Client Token>
DEVELOPMENT_TEAM = <your 10-character Apple Developer Team ID>
```

> For local testing with **Developer Mode** enabled in the Meta AI iOS app (`Settings -> Your glasses -> Developer Mode`), `META_APP_ID` and `CLIENT_TOKEN` can remain `0`.

### 4. Install on iPhone with SideStore (No €99 Apple Developer Fee)

1. Install **SideStore** onto your iPhone once from your Mac using SideStore's installer (`iloader` / AltServer) with a free Apple ID, and install **StosVPN** from the iOS App Store for wireless 7-day auto-refresh.
2. Enable **Developer Mode** in the Meta AI iOS app (`Settings -> Your glasses -> Developer Mode`).
3. Build an unsigned `GlassMA.ipa` locally on your Mac in one command:

```bash
mise run build-ipa
# Output: build/GlassMA.ipa
```

4. AirDrop `build/GlassMA.ipa` to your iPhone and open it in **SideStore** (or add the SideStore source URL `https://raw.githubusercontent.com/imduffy15/glassma/main/sidestore/source.json` once a GitHub Release has published `GlassMA.ipa`).

### 5. Or build & run directly in Xcode (macOS)

```bash
mise run generate-xcode
open ios/GlassMA.xcodeproj
```

Select your Apple signing team under **Signing & Capabilities**, connect your iPhone, and run on-device (or build for iOS Simulator via `mise run build-ios`).

## Ray-Ban Meta Gen 2 Controls

| Action | Music Assistant Behavior |
|---|---|
| Temple Tap / `Select` | Play / Pause |
| Swipe Forward / Double Tap | Next Track |
| Swipe Back / Triple Tap | Previous Track |
| Temple Drag / Nav Up & Down | Volume Up / Down |
| Capture Press | Start on-glasses voice command |
| Bluetooth Disconnect | Optional auto-pause |

## License

MIT
