# GlassesKit

Meta AI glasses for a SwiftUI app: guided setup, touch gestures and on-glasses speech recognition.
It wraps Meta's [Wearables Device Access Toolkit](https://github.com/meta/meta-wearables-dat-ios)
and knows nothing about music or GlassMA, so other apps can use it as is.

```swift
let glasses = GlassesManager()          // Configures the Meta SDK; safe if that fails.
glasses.onEvent = { event in
    switch event {
    case .tap: player.togglePlayPause()
    case .transcript(let text, isFinal: true): assistant.handle(text)
    default: break
    }
}

// Finds what is in the way (Meta AI missing, companion app missing, firmware too old, glasses not
// worn…), offers the one button that fixes it, and moves on by itself.
GlassesSetupView(glasses: glasses, text: .init(
    appName: "My App", voiceExample: "turn on the lights", readyMessage: "Tap to talk.")) { dismiss() }
```

Pass incoming URLs to `glasses.handleIncomingURL(_:)`, call `glasses.connectIfPossible()` when the
app becomes active, and see `ios/GlassMA/Info.plist` for the keys the SDK needs.

`GlassesKitMock` simulates glasses, including a missing or outdated companion app. Use it in
development builds only.

**App Store:** Meta doesn't support App Store distribution of apps using this SDK yet. See
[docs/PUBLISHING.md](../../docs/PUBLISHING.md).
