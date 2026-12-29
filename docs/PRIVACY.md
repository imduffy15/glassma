# Privacy Policy

Last updated: 29 December 2026

GlassMA has no accounts, ads, analytics or servers of its own. Its developer receives nothing about you.

## What stays on your iPhone

- Your server's address and your settings, in the app's storage. Deleting the app removes them.
- Your sign-in token, in the iOS Keychain. **Settings › Server › Sign Out** removes it and, when the
  server can be reached, revokes it there. Sign out before deleting the app, because iOS may keep
  Keychain items afterwards.

Your password is sent once to your own server to sign in, and is never stored.

## Who the app talks to

- **Your Music Assistant server:** your token, a device name, searches, and playback commands. You run
  this server; we have no access to it. If its address starts with `http://`, that traffic isn't encrypted.
- **Home Assistant:** if you sign in with it, its own login page opens in a secure browser window.
  GlassMA doesn't see what you type there.
- **Artwork hosts:** covers may load straight from the music service your server gets them from.
- **Meta:** pairing, gestures and speech use Meta's Wearables Device Access Toolkit and the Meta AI app,
  under [Meta's privacy policy](https://www.meta.com/legal/privacy-policy/). GlassMA opts out of the
  toolkit's analytics.

## Microphone

GlassMA listens only after you ask it to, by pressing **Speak** or the capture button. Speech is turned
into text by Meta's toolkit. GlassMA uses the text to run your command and doesn't keep recordings.

## Contact

[Open an issue](https://github.com/imduffy15/glassma/issues). Issues are public, so leave out anything private.
Changes to this policy appear in this file's history.
