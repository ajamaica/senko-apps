# Senko

Your personal AI agent for iOS and Android: connect your model providers to an
on-device Linux shell, a browser, files, skills, memory, voice, scheduled tasks
and native device tools. Platform availability is in [FEATURE_MAP.md](FEATURE_MAP.md).

- [App Store](https://apps.apple.com/app/id6813225163)
- [Google Play](https://play.google.com/store/apps/details?id=com.usesenko.app)
- [senko.computer](https://senko.computer)

## Repository layout

| Path | What it is |
|---|---|
| `src/ios` | iOS, iPadOS and watchOS app (`src/ios/Senko.xcodeproj`) |
| `src/android` | Android app (Gradle project) |
| `src/shared` | Shared Rust core and guest files, from [senko-core](https://github.com/ajamaica/senko-core) as a git submodule |
| `deps` | Scripts that build native dependencies (FFmpeg, LAME, senko-core) |
| `scripts`, `tools` | Build, localization, style and debugging helpers |
| `docs/design` | Visual style and native UI specs |

## Building

```sh
git clone --recurse-submodules https://github.com/ajamaica/senko-apps.git
cd senko-apps
```

Then follow [BUILDING.md](BUILDING.md).

## License

Senko is free software under the [GNU General Public License v3](LICENSE).
It began as a fork of [OpenMinis](https://github.com/OpenMinis/OpenMinis)
(GPL v3); upstream copyright notices are kept. Bundled components keep their
own licenses: see [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
