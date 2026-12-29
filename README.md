<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/logo-dark.svg">
    <img src="brand/logo-light.svg" alt="" width="200">
  </picture>
</p>
<h1 align="center">GlassMA</h1>
<p align="center">Your <a href="https://music-assistant.io">Music Assistant</a> library, on your Meta AI glasses.</p>

<p align="center">
  <img src="docs/screenshots/listen.png" width="200" alt="Player">
  <img src="docs/screenshots/library.png" width="200" alt="Library">
  <img src="docs/screenshots/players.png" width="200" alt="Players">
  <img src="docs/screenshots/glasses.png" width="200" alt="Glasses setup">
</p>

- **Listen in sync.** Your glasses become a Music Assistant player, alone or grouped with your speakers.
- **Hands free.** Tap to pause, swipe to skip, or say "play some jazz in the kitchen".
- **Sign in your way.** Home Assistant, username and password, or an access token.
- **Guided setup.** Finds your server, and works out what your glasses still need.

## Install

You need an iPhone on iOS 17.2 or later, a Music Assistant server, and Meta AI glasses paired in the Meta AI app.

1. In Meta AI, open **Settings › App Info**, tap the version five times, and turn on **Developer Mode**.
   Meta may ask you to verify a developer account first.
2. In [SideStore](https://sidestore.io), add this source:
   `https://raw.githubusercontent.com/imduffy15/glassma/main/sidestore/source.json`
3. Install GlassMA and follow the setup.

GlassMA isn't on the App Store because Meta doesn't support that yet. See [Publishing](docs/PUBLISHING.md).

## Controls

| Glasses | Does |
|---|---|
| Tap | Play or pause |
| Swipe forward / back | Next / previous |
| Slide along the temple | Volume |
| Capture button | Voice command |
| Capture button twice | Next |

## Develop

```bash
mise install
mise run test-core        # Protocol tests, macOS or Linux
mise run generate-xcode   # Then open ios/GlassMA.xcodeproj
mise run test-ios         # Glasses setup against simulated glasses
mise run test-ui          # The whole app against a pretend server
mise run build-ipa        # Unsigned IPA for sideloading
```

Run the **GlassMA Dev** scheme to work without glasses: **Settings › Simulated Glasses** can add a pair,
send gestures and speech, and imitate an outdated companion app.

| Path | What |
|---|---|
| `Packages/GlassMACore` | Music Assistant and Sendspin clients, sign-in, voice command parsing |
| `Packages/GlassesKit` | Glasses setup, gestures and speech, usable by other apps |
| `ios/GlassMA` | The SwiftUI app |
| `brand` | Logo source; `mise run brand` rebuilds the icons |

Builds with Meta credentials don't need Developer Mode. Put them in `ios/Config/Local.xcconfig`, which git ignores:

```xcconfig
META_APP_ID = ...
CLIENT_TOKEN = ...
DEVELOPMENT_TEAM = ...
```

## Legal

[Privacy](docs/PRIVACY.md) · [Terms](docs/TERMS.md) · [MIT License](LICENSE)

GlassMA is an independent project, not affiliated with Meta, EssilorLuxottica, Music Assistant or Home Assistant.
