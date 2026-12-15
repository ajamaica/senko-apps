# Settings reskin

Settings follows the [approved visual style](senko-visual-style.md) and
[Settings proposal](settings-reskin-proposal/README.md): paper/ink surfaces,
Manrope, compact groups, neutral row icons, copper primary actions, and circular
close/add/edit/export controls. Dark surfaces remain neutral.

## Implementation

- Android uses the existing SettingsPage/SettingsGroup/SettingsItem kit. Groups
  have fine outlines; the suite theme control supplies its own outline.
- iOS adds an explicitly applied `senkoSettingsChrome` modifier. Other consumers
  of `senkoSettingsPage` (including Files and Chat sheets) are unchanged.
- Settings, Advanced, plan/AI connection, providers, Integrations, connected
  services and Appearance retain their current destinations and owners.
- Plan titles use the app font. Top up and Restore share space when possible,
  with a stacked fallback for longer labels and larger text. Only real billing
  state supplies plan names, usage, errors and enabled/disabled actions.
- Appearance keeps independent text settings and platform-native persistence.
  iOS retains its native segmented theme picker and adapts the icon grid to two
  columns at accessibility text sizes. Android reuses the suite mode control.
- Provider edit mode, reorder, swipe, export, key masking, model fields and
  deletion confirmation remain. MCP draft, OAuth, HTTP/STDIO fields, reference
  menus, export/import and save validation remain with their existing owners.
- Settings root closes with X; pushed screens still go back. iOS keeps the native
  navigation back control and gesture instead of substituting a new navigation
  stack. Appearance keeps its existing slider/pop-gesture protection.

## Review artifacts

Actual simulator captures are stored locally in `~/Desktop/Senko built Settings`.
The interactive proposal is in `~/Desktop/Senko Settings proposal`. Native
captures and mock exports are not part of the PR.

## Compact controls — creator correction

All refreshed workspace and sheet chrome uses the Files proportions: 40pt/dp
visible circle, 18pt/dp glyph, 48pt/dp interactive area. `SuiteCircleLabel` and
`SenkoCircleButton` own these measurements so Settings, Voice, Browser, Office,
Production and Files stay aligned. Chat tool/sheet controls use the same sizes;
camera and image viewers retain contrasting surfaces. Inline clear/error/status
symbols are not navigation controls. Keep existing callbacks and identifiers.

## Advanced and detail pages, iOS 2026-10-31

Permissions, Usage, Erase local conversations, App lock, About and Model Groups
moved from `senkoSettingsPage` to `senkoSettingsChrome` with `surface` rows.
`SenkoSettingsRowLabel` in SenkoHome is the shared Integrations-shaped row: neutral
icon column, medium name, optional copper status. Destructive rows use the themed
error color with an icon and dim when disabled. Model group member dots are neutral
because the provider name sits beside them. Android already used the Settings kit.

Skills, Memory, Environment variables, Storage, Shared folders, External folders
and Logs follow the same pattern, including their detail screens and sheets. File
names, paths, variable names and editors stay monospaced. The Logs segmented picker
and the native search, swipe and toolbar actions on these pages are unchanged.

Browser settings uses pushed pages for Identity, Page size and Website data, so
it has one native back control and keeps the close button when shown as a sheet.

## Validation

- Android debug build; 227 selected unit tests covering Settings models,
  navigation, managed account/billing, integrations and provider repositories.
- 12 Android device tests covering root/Advanced restoration and Close,
  theme publication, all three font sliders and reset, language cancellation,
  provider edit/delete and credential cancellation, MCP import validation,
  Chat sheet dismissal, and Browser close/address cancellation.
- 85 iOS Settings, Appearance, font, provider/credential-cache, connected-service,
  managed-account and related model tests.
- 22 iOS checks for the compact-control pass: Appearance, Settings navigation,
  and all eight Chat screen characterization scenarios (including tool sheets).
  These overlap the prior Settings run and are not 22 additional unique tests.
- 15 iOS native audio/image preview tests passed after applying the same close-control
  geometry to media viewers.
- Native Android review: light/dark, larger text, Settings/Advanced, AI connection,
  provider list, Integrations/detail and MCP list/add. Review drafts were dismissed
  without saving; system font scale and appearance were restored afterward.

The Android root navigation UI test now expects “Close” at the root and “Back”
in Advanced. iOS retains the native theme picker so the existing mounted-control
external-update test remains valid. Android’s suite theme control preserves its
selectable-group semantics; its existing persistence/selection test is unchanged.

Final iOS native review covered Settings and Appearance in light/dark, providers,
connected services, the Appearance → Settings back action, and Settings Close →
Home. The root hides the duplicate native back affordance; pushed destinations
keep native back navigation. The simulator was restored to light appearance.
