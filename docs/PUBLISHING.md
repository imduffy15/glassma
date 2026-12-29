# Publishing

## Where GlassMA can be published

| Channel | Status |
|---|---|
| SideStore / AltStore | Works today, with Developer Mode on in Meta AI |
| Meta release channels | Beta: invited testers, needs a verified organisation. Production: also needs Meta's review |
| App Store | **Blocked by Meta's SDK** |

Meta's [iOS guide](https://wearables.developer.meta.com/docs/develop/dat/build-integration-ios/) says App Store
publishing "is not currently supported" and that the SDK's use of `ExternalAccessory` leads to rejection.
Nothing in this repository can work around that. The rest is ready for when it changes.

Since 9 December 2026 Meta also asks for a
[verified developer account](https://wearables.developer.meta.com/docs/develop/dat/getting-started-toolkit/)
before Developer Mode can be used.

## Release checklist

1. `mise run check`, `mise run test-ios` and `mise run test-ui`.
2. On real glasses: pair from scratch, lock the phone for ten minutes, unlock it and check that music still responds.
3. Merge the Release Please pull request, then publish the release. The IPA is built and attached.
4. Update `date` and `localizedDescription` in `sidestore/source.json`.

For a production build, put the Meta and Apple IDs in `ios/Config/Local.xcconfig`, and replace the
`glassma://` callback with a universal link, which Meta requires outside Developer Mode.

## Store listing

- **Name:** GlassMA
- **Subtitle:** Music Assistant on glasses
- **Category:** Music
- **Keywords:** music assistant,home assistant,smart glasses,sendspin,multiroom,voice,self-hosted
- **Privacy policy:** https://github.com/imduffy15/glassma/blob/main/docs/PRIVACY.md
- **Terms:** https://github.com/imduffy15/glassma/blob/main/docs/TERMS.md
- **Data collection:** none
- **Icons:** `ios/GlassMA/Assets.xcassets/AppIcon.appiconset` (1024 px light and dark)
- **Screenshots:** `docs/screenshots`

> Your Music Assistant library, on your glasses. Listen in sync with the speakers around your home. Tap the
> temple to pause, swipe to skip, or just ask for a song.
