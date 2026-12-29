# Changelog

## [0.1.2](https://github.com/imduffy15/glassma/compare/v0.1.1...v0.1.2) (2026-12-29)


### Features

* **ios:** guided setup, Home Assistant sign-in, self-healing connections and brand ([ae4a210](https://github.com/imduffy15/glassma/commit/ae4a210cd9fc12677c05b4ae0f6b734db25f927e))
* **ios:** protect sign-in on untrusted networks and add publishing docs ([8c26911](https://github.com/imduffy15/glassma/commit/8c26911fd93c3df6d2ce4415206e5f43a4747bd7))


### Bug Fixes

* **ci:** select Xcode 26.3 on macos-15 for Meta DAT 1.2.0 ([c0137e3](https://github.com/imduffy15/glassma/commit/c0137e3869eb995259708994aa4f6def3f828041))
* **ci:** use macos-15 for IPA builds and respect Local.xcconfig locally ([943fd09](https://github.com/imduffy15/glassma/commit/943fd094045179b6a0e8c68fb4ec536a3127d6f2))
* **ci:** use macos-26-intel (Xcode 26.6 / Swift 6.4) for Meta DAT 1.2.0 IPA builds ([0372cd0](https://github.com/imduffy15/glassma/commit/0372cd028d515c34ceb046585da6634cf49ab3fd))
* **ios:** clear MWDAT attestation keys for Developer Mode sideloading ([435588b](https://github.com/imduffy15/glassma/commit/435588becb8cdc58440e80c4bc12bac89c23d470))
* **ios:** close gaps in the server address checks ([5c8db38](https://github.com/imduffy15/glassma/commit/5c8db38f3451ed4e6434d74234bf5c5b91142a7d))
* **ios:** fix Color ternary shape styles and exhaustive InputEvent switch for Swift 6.4 ([db8950b](https://github.com/imduffy15/glassma/commit/db8950ba396eb7f12b4630ccb9d87f1c751826cc))

## [0.1.1](https://github.com/imduffy15/glassma/compare/v0.1.0...v0.1.1) (2026-12-29)


### Features

* initial iOS GlassMA app for Meta Ray-Ban Gen 2 and Music Assistant ([b2b76c1](https://github.com/imduffy15/glassma/commit/b2b76c19373d9b8bf90c319e9998d5dcf534ca5a))
* **sidestore:** add unsigned IPA build task, release workflow, and SideStore source feed ([b3a1d73](https://github.com/imduffy15/glassma/commit/b3a1d7319605f563af740305a4ad986eed239774))


### Bug Fixes

* **ci:** disable mise cache in release IPA workflow to prevent cache poisoning ([fdf7374](https://github.com/imduffy15/glassma/commit/fdf7374811c876740dff2e4817f793938f31b0eb))
* **ci:** run fast Linux Swift + plist checks in CI and move macOS Xcode build to manual dispatch ([0950d6b](https://github.com/imduffy15/glassma/commit/0950d6b22377e6994c2b2476f7e32a4901c2041c))
