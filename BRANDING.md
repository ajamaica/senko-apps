# Senko identity

- Product: Senko. Domain: https://senko.computer.
- Android application ID and namespace: `com.usesenko.app`.
- iOS bundle: `com.usesenko.app`; extensions use `.ShareExtension`, `.FileProvider`, and `.AgentWidget`.
- App group: `group.com.usesenko.app`; iCloud: `iCloud.com.usesenko.app`.
- iOS project and scheme: `src/ios/Senko.xcodeproj`, `Senko`.
- Primary deep links: `senko://`.
- Native UI, localized permission prompts, agent prompts, exports, shortcuts,
  widgets, provider headers, and launcher icons use Senko.

## Compatibility

Senko installs separately from OpenMinis. Data, keychain entries, cloud containers,
and permissions are separate; OpenMinis installs are not migrated.
Senko's own names are `senko` throughout: backups are `.senkobak` (format
`senkobak/1`, encryption `senkobak-enc/1`), the guest filesystem is `/var/senko`,
guest commands are `senko-*`, MCP callbacks use `senko-mcp://`, and iCloud sync
uses the `senko-shared`, `senko-devices` and `senko-secrets` zones. What older
Senko builds left behind still works: `.minisbak` packages (`minisbak/1`,
`minisbak-enc/1`) open and restore, iCloud backups holding `minis.db` restore,
`/var/minis` is a symlink to `/var/senko`, and the `minis-mcp://` callback stays
registered on iOS. On first launch a device re-uploads what it had synced to the
old `minis-*` zones; builds before the rename keep syncing only among themselves,
and the Sync sheet offers to delete the old zones once every device is updated.
Original license, dependency repository URLs, and historical issue references remain.
The development repository is `ajamaica/senko`; it was previously `jarvisathq/minis-next`.

## Release setup

Provision the new iOS bundle IDs, app group, and iCloud container in the owner's
Apple developer account before signing a device build. No signing identities are
committed. Configure release signing on Android before distributing release builds.

Domain references target senko.computer. The website service (`src/website`,
see [docs/WEBSITE.md](docs/WEBSITE.md)) serves the landing, privacy, support and
terms pages. The iOS home-screen launcher requires `/launch.html` on that domain. Senko is published
as its own listing on the [App Store](https://apps.apple.com/app/id6813225163) and
[Google Play](https://play.google.com/store/apps/details?id=com.usesenko.app).
No upstream store listing or endorsement is claimed.

## Validation

Android debug APK build, 30 targeted JVM tests, and 20 Android 15 emulator tests
passed. The fresh application displayed “Welcome to Senko”. Android localization
XML and iOS plists, entitlements, and localization JSON parse successfully. Xcode
recognizes the renamed project and schemes. All required native
dependencies were built from source, and the full unsigned iOS arm64 device
build passed.
iPhone runtime validation requires Apple signing and provisioning.
