# Settings reskin proposal

Review-only mockups, 2026-10-30. Native implementation is pending creator approval.
Based on the current iOS and Android settings and the approved
[visual direction](../senko-visual-style.md). No native source changes.

Open [index.html](index.html) for the interactive review. Select a screen above
any phone; switch platform, appearance, or larger text using the review controls.
The root page retains its existing plan card and settings groups. Nothing becomes
a new tab, dashboard, or extra navigation level.

## Direction

Paper/ink surfaces, Manrope headings, thin rules, compact rows and circular
back/close/add/edit controls. Actions have visible button boundaries. App icons
use existing artwork. Dark surfaces remain neutral. Remove the old serif styling
from the plan card while retaining its actions and conditional usage.

The 18 scenarios cover Settings and its plan loading/active/error states,
Advanced, AI connection and its connected/error states, custom providers and an
empty list, provider details, integrations and credential entry/saved states,
MCP services and an empty list, the HTTP/STDIO service form, and Appearance.
Each is exported in light/dark for both platform configurations. Three larger-text
specimens and two overview boards supplement the individual screens.

## Existing feature map

| Area | Existing behavior to preserve | Native source |
| --- | --- | --- |
| Settings root | Existing group order, plan, privacy/device settings, Advanced; platform-specific destinations and deep links | iOS `Views/Settings/SettingsSheet.swift`; Android `ui/settings/SettingsScreen.kt` |
| Plan | Loading/error/retry, conditional 5-hour and weekly usage, extra token balance, plans, Top up, Restore purchases; no new account page | iOS `Providers/SenkoManaged.swift` (`SenkoSettingsPlanCard`, `SenkoUsageBars`); Android `managed/SenkoSettingsPlanCard` |
| AI connection | Senko setup and retry, privacy links, default model for new chats, optional custom providers | iOS `Providers/SenkoManaged.swift` (`SenkoAIConnectionView`); Android `managed/SenkoAIConnectionScreen` |
| Providers | Type grouping, configured/disabled state, add/edit/delete confirmation, models, native reordering, optional iCloud sync, voice services | iOS `SenkoProviders/Settings/ProviderInstancesView.swift`, `ProviderInstanceDetailView.swift`; Android `ui/settings/ProviderListScreen.kt`, `ProviderDetailScreen.kt` |
| Credentials | Mask/reveal, credential-type-specific sign-in, endpoint and provider-dependent options, model refresh and errors; existing persistence timing | Same provider detail files; mock values are fictional |
| Integrations | Actual seven-service catalog, search, token-saved versus verified state, masked input, permission guidance, skill enablement, explicit verification/replacement/disconnection | `src/shared/integrations/catalog.json`; iOS `Views/Settings/IntegrationsView.swift`; Android `ui/settings/IntegrationsScreen.kt` |
| Connected services | MCP stays under Advanced; HTTP/STDIO, enabled state, add/import/export, tools, native swipe/context menus | iOS `SenkoProviders/Settings/MCPIntegrationsView.swift`, `MCPFormSheet.swift`; Android `ui/settings/MCPIntegrationsScreen.kt` |
| MCP forms | Transport-dependent fields, auth-dependent OAuth fields, command arguments/timeouts, headers/env, variable references, validation and cancellation | Same form sources; preserve complete native validation and OAuth lifecycle |
| Appearance | System/light/dark, supported app icons, independent Chat Input / Message Text / App text scales, reset and language | iOS `Views/Settings/AppearanceSettingsView.swift`; Android `ui/settings/AppearanceScreen.kt` |
| Advanced | Model groups, skills, identity, memory, MCP, env, storage/folders/logs remain accessible; iOS adds device tools, on-device models and iCloud | Root settings sources above |

Native source paths above are relative to `src/ios` and
`src/android/app/src/main/java/com/usesenko/app` respectively.

## Boundaries

These are coded design mocks, not native screenshots. OS chrome is illustrative;
platform switching shows destination differences, not an emulator. Face ID is an
example of the conditional iOS security section; unavailable hardware must hide it.
App icon availability remains platform/device controlled. Sample model counts,
usage and credentials are fictional. “Enabled,” “Token saved,” and “Connected”
are not interchangeable states.

Navigation, appearance, input drafts, search, switches, disclosure, password
visibility and modal dismissal work locally. External operations show a review
boundary notice and perform no action. No network, purchase, restoration,
credential storage, provider query, or device setting is changed by these mocks.

The provider catalog, default-model picker and language sheet are representative
excerpts. Advanced destinations not drawn here use boundary notices; their native
screens and features remain required. This is not approval to remove model types,
OAuth flows, Home Assistant's server/HTTP controls, MCP reference/export options,
voice shadow settings, permissions, backup/restore, or destructive confirmations.
Native swipe/reorder gestures, model-specific fields, keyboard, accessibility,
large text and localization must be checked during implementation.

## Local export and checks

```sh
uv run --with playwright python docs/design/settings-reskin-proposal/render.py
```

Requires Chrome. Generates 77 PNGs into ignored `screenshots/` and builds
[gallery.html](gallery.html). Screenshot exports stay local, outside PRs.

The renderer checks horizontal overflow, root navigation, theme/icon selection,
credential masking, deletion cancellation, integration search, disabled connection
and service actions, HTTP/STDIO draft preservation, larger-text layouts, platform
availability and boundary notices. These checks validate the mock only.

Desktop review copy: `~/Desktop/Senko Settings proposal/index.html`.
