# Senko product and feature map

Source review: 2026-09-14; paths and platform notes updated 2026-10-29.
This is an implementation inventory.

## What the product does

Senko is a native mobile AI agent. A user describes a task; the selected
model can repeatedly call tools, inspect their results, and continue until it
can answer or produce an artifact. Its tools combine an on-device Linux
environment, an embedded browser, persistent files and memory, and native
phone integrations. Skills teach the agent workflows; MCP connects additional
tools and services.

The agent runtime and Linux environment run on the phone. Model inference is
provided through configured endpoints and credentials. Prompts, attachments,
and tool results can therefore leave the device. The repository does not
establish that all AI processing is offline.

## Core feature inventory

| Area | Implemented capabilities | Source entry points |
| --- | --- | --- |
| Device identity and connections | Stable Keychain device ID and CloudKit zone naming, Unicode device names, network path monitoring and reusable streaming-session resets; read failures preserve the stored ID | [iOS identity](src/ios/Shared/PersistentDeviceIdentity.swift), [path monitoring](src/ios/Shared/ConnectionPathMonitor.swift), [session registry](src/ios/Shared/StreamingSessionPool.swift) |
| AI providers | OpenAI-compatible chat and Responses APIs, Anthropic, Gemini, OpenRouter, Antigravity, xAI and Kimi Code paths; API keys and provider-specific OAuth; custom endpoints/models | [iOS provider models](src/ios/SenkoProviders/Models), [Android providers](src/android/app/src/main/java/com/usesenko/app/provider), [Android provider settings](src/android/app/src/main/java/com/usesenko/app/ui/settings) |
| Model routing | Named model groups, fallback and load balancing, configurable thinking levels; vision-group routing lets a text-oriented agent use another model to inspect images | [iOS routing](src/ios/SenkoProviders/Routing/ModelGroupRouter.swift), [Android tools](src/android/app/src/main/java/com/usesenko/app/tools) |
| Agent execution | Streaming replies, repeated tool calls, concurrent tool execution, interruption/resumption, retry/fallback, loop detection, and context compaction | [iOS agent](src/ios/Agent/Chat/ChatViewModelState.swift), [iOS streaming](src/ios/Agent/Chat/ConversationStreaming.swift), [iOS fallback](src/ios/Agent/Chat/ConversationRouting.swift), [iOS background execution](src/ios/Agent/Chat/ConversationBackground.swift), [iOS compaction](src/ios/Agent/Chat/ConversationCompaction.swift), [request limits](src/ios/Agent/Chat/ModelRequestLimits.swift), [iOS token estimates](src/ios/Shared/ContextTokenCounter.swift), [Android agent](src/android/app/src/main/java/com/usesenko/app/ui/chat/ChatViewModel.kt) |
| Linux computer | Alpine Linux, package installation, scripts, shell commands, file reading/writing/editing, terminal access; both apps run the shared Rust runtime | [shared runtime](src/shared/core/runtime/README.md), [iOS kernel](src/ios/Terminal/RustRuntimeKernel.swift), [iOS shell execution](src/ios/Agent/Chat/ShellCommandExecution.swift), [Android sandbox](src/android/app/src/main/java/com/usesenko/app/sandbox), [build instructions](BUILDING.md) |
| Browser automation | Up to three tabs, navigation, clicks, typing, scrolling, screenshots, DOM/text extraction, JavaScript execution, downloads, cookies, configurable viewport, and collection from infinite-scroll pages | [Android tool schema](src/android/app/src/main/java/com/usesenko/app/data/model/AgentToolSchema.kt), [iOS browser](src/ios/SenkoBrowser), [iOS browser CLI bridge](src/ios/NativeOffloads/BrowserBridge.swift) |
| Weather | Current conditions, hourly/daily/minute forecasts, alerts and weather cards from Apple Weather; remote daily dates follow the forecast location while clock times stay in device time | [iOS WeatherKit bridge](src/ios/NativeOffloads/WeatherBridge.swift), [weather CLI](src/ios/NativeOffloads/WeatherTool.swift), [card contract](src/shared/blocks/weather/README.md) |
| Files and workspaces | Persistent session files and attachments, shared/mounted folders, native previews and `senko://` resource links | [iOS filesystem router](src/ios/Agent/Runtime), [iOS file mentions](src/ios/Agent/Chat/ConversationFileMentions.swift), [iOS URL services](src/ios/Agent/Chat/ConversationURLServices.swift), [Android mounts](src/android/app/src/main/java/com/usesenko/app/ui/settings/MountedFoldersScreen.kt) |
| Skills | `SKILL.md` instructions with optional scripts/assets, imports, global enablement and per-session overrides; on-demand prompt exposure | [iOS skills](src/ios/SenkoStores/SkillStore.swift), [Android skill settings](src/android/app/src/main/java/com/usesenko/app/ui/settings/SkillsManagementScreen.kt) |
| MCP integrations | Server configuration, JSON import/export, HTTP and stdio transport configuration, OAuth support and per-session enablement; guest CLI invokes MCP servers | [iOS MCP store](src/ios/SenkoStores/MCPStore.swift), [Android MCP](src/android/app/src/main/java/com/usesenko/app/mcp), [guest MCP CLI](src/shared/default_mount/usr/local/lib/senko-mcp-cli) |
| Memory | Persistent daily memory logs, user-maintained global memory, keyword retrieval, memory enable/disable controls and memory-write revocation UI | [iOS memory tools](src/ios/Agent/Chat/DailyMemoryTools.swift), [Android tools](src/android/app/src/main/java/com/usesenko/app/data/model/AgentToolSchema.kt) |
| Personality | Configurable agent name, icon, personality and response style through `SOUL.md` | [iOS Soul store](src/ios/SenkoStores/SoulStore.swift), [Android Soul settings](src/android/app/src/main/java/com/usesenko/app/ui/settings/SoulSettingsScreen.kt) |
| Voice and media | Dictation, speech recognition, text-to-speech, voice correction, media playback and multimodal model calls; capabilities depend on the chosen provider | [iOS voice](src/ios/Providers/Voice), [iOS word segmentation](src/ios/Shared/LanguageWordSegmentation.swift), [Android speech](src/android/app/src/main/java/com/usesenko/app/speech), [player CLI sessions](src/ios/NativeOffloads/PlayerSessions.swift), [model-use CLI](src/ios/NativeOffloads/ModelUseBridge.swift) |
| Conversations | Persistent history, grouping, duplication, retrying messages, attachments and rich rendering; session CLI can search history and send prompts to new/existing sessions; rich block cards (map, choices, chart, weather, agenda, checklist, track, countdown, contact, table, recipe, clock, artifact, receipt, score, stock, trip, sense; health and home on iOS) through a shared registry: [contract](src/shared/blocks/README.md) | [iOS persistence](src/ios/Agent/Chat/ConversationPersistence.swift), [iOS attachments](src/ios/Agent/Chat/ConversationAttachments.swift), [iOS titles](src/ios/Agent/Chat/ConversationTitles.swift), [iOS session CLI](src/ios/NativeOffloads/SessionsBridge.swift), [Android session CLI](src/android/app/src/main/java/com/usesenko/app/sandbox/offload/commands/SessionsOffloadHandler.kt), [iOS duplication](src/ios/SenkoStores/SessionForkManager.swift) |
| Mini web apps | View local HTML applications in a dedicated web view and add home-screen launchers/shortcuts | [iOS web apps](src/ios/WebApp), [Android web apps](src/android/app/src/main/java/com/usesenko/app/webapp) |
| Backups | Export/import `.senkobak` archives (older `.minisbak` ones still restore), passphrase encryption, backup history and remote destinations: SMB, WebDAV, SFTP, S3-compatible storage and FTP | [iOS backups](src/ios/SenkoBackup), [Android backups](src/android/app/src/main/java/com/usesenko/app/backup) |
| Permissions and configuration | Per-tool allow/ask/deny controls, OS permission handling, environment variables, configuration confirmations/audit support and usage statistics | [iOS permissions](src/ios/SenkoShell/Permissions), [Android permissions](src/android/app/src/main/java/com/usesenko/app/offload/permissions/OffloadPermissionManager.kt), [iOS configuration](src/ios/SenkoConfig) |

## Platform-specific capabilities and gaps

| Capability | iOS | Android |
| --- | --- | --- |
| Calendar | Native calendar operations; EventKit reminder operations also available | Native calendar handler |
| Health | Extensive HealthKit handler, including queries and writes | Not available; Health Connect was removed after a Google Play rejection |
| Contacts | `apple-contacts`: search (name, email, phone digits), read, create, edit and delete; no notes (Apple restricts them) | `android-contacts`: the same commands, plus notes |
| Smart home | HomeKit devices, rooms, scenes and accessory operations | No matching native HomeKit integration |
| Bluetooth and NFC | Registered BLE and NFC read/write handlers (`apple-nfc`: NDEF, raw tags, APDU, EMV); `write --type prompt` makes tap-to-prompt tags, opened through a Shortcuts NFC automation | `android-nfc`: NDEF scan and write while Senko is on screen, tap-to-prompt tags that open Senko directly; no BLE handler, no raw tag commands |
| Motion and environment sensors | `apple-sensors`: Core Motion activity, motion, orientation, magnetic heading, barometric pressure, absolute altitude | `android-sensors`: motion, orientation, magnetic heading, pressure and pressure altitude, ambient light, proximity; no activity (needs Google Play services) |
| Photos, location, clipboard, weather, alarms, notifications and playback | Native handlers | Native handlers, with platform-specific operations |
| Local media/image processing | FFmpeg, Apple Vision and NLP offloads | Media/speech handlers; no equivalent registered Vision/NLP offloads identified |
| Control other apps | Shortcuts, URL opening and supported native APIs | Shizuku integration; AccessibilityService automation was removed after a Google Play rejection |
| Scheduled agent work | Saved automations in Settings: run at a place (arrive or leave), from Shortcuts triggers such as Time of Day and Notification, or from a webhook (Senko subscription: a private URL, a notification per event, and a tap runs the saved prompt on the event in a new chat); App Intents also start, follow up, retry and inspect sessions | Built-in scheduler: once, daily, weekdays or custom days; start a chat, follow up or rerun a message; execution history. Webhook tasks (Senko subscribers): a private URL per task; an event sent to it is pushed to the phone (needs Firebase values in the build), and a tap on the notification or on the event in the task's list opens a new chat with the saved prompt, the event marked as outside data and attached as a file |
| System entry points | Share extension, widgets, Live Activity infrastructure and Files provider | Share handling, app lock, text-selection action, digital assistant entry, Quick Settings tiles, Files provider, pinned and dynamic shortcuts, and foreground-service status infrastructure |
| Live cloud sync | CloudKit/iCloud sync for selected data categories and devices | No equivalent live iCloud sync implementation found; backup/restore is a separate feature |

Registration evidence: [iOS native command registry](src/ios/Terminal/RustNativeRegistry.swift) and
[Android application initialization](src/android/app/src/main/java/com/usesenko/app/ApplicationStartup.kt).
Scheduling: [iOS intents](src/ios/Agent/Intents), [iOS automations](src/ios/Agent/Automations), [iOS webhook client and event routing](src/ios/SenkoBackground/Webhooks),
[iOS webhook editor](src/ios/SenkoShell/Webhooks) and
[Android scheduled tasks](src/android/app/src/main/java/com/usesenko/app/scheduled).
Android webhook tasks: [store, links and push](src/android/app/src/main/java/com/usesenko/app/webhooks) and
[screens](src/android/app/src/main/java/com/usesenko/app/ui/webhooks).

## How a task runs

```mermaid
flowchart TD
  U[User prompt, shared content or scheduled trigger] --> A[Native app agent loop]
  C[History, personality, skills and memory] --> A
  A --> P[Configured AI provider]
  P --> D{Model response}
  D -->|Tool calls| T[Tool execution]
  T --> L[On-device Linux and files]
  T --> B[Embedded browser]
  L --> N[Native phone features]
  L --> M[MCP integrations]
  L --> R[Tool results]
  B --> R
  N --> R
  M --> R
  R --> A
  D -->|Answer or artifact| O[Chat, files, media or local web app]
```

Native offloads make shell commands such as `apple-healthkit` or
`android-calendar` invoke host-platform code. This lets scripts compose phone
features with normal Linux commands without installing a separate Linux
implementation of each phone API.

## Example workflows

- Meal photo → model analysis → nutrition entry through iOS HealthKit.
- Shared event page → browser/text extraction → native calendar event.
- Mounted notes folder → search and edit Markdown → changes saved to that folder.
- Website research → browser extraction → Python analysis → report or chart.
- Requested HTML utility → files in the workspace → in-app preview → home-screen launcher.
- Scheduled prompt → agent execution → result notification and saved conversation.
- Android app task → Shizuku-backed app control, after enabling the integration.

These describe compositions supported by the architecture, not automated tests
performed during this review. External-site access, permissions, accounts,
model capability and device execution limits can affect each workflow.

## What matters for our independent version

1. **Feature parity is platform-specific.** Preserve a common core and explicitly
   track the integration differences above. Health integration is available only on iOS.
2. **Provider setup remains external.** Having an OAuth adapter does not prove
   that a provider will accept our build. The repository omits the Claude
   OAuth customization described in [BUILDING.md](BUILDING.md).
3. **CloudKit needs our identity.** The current entitlement and sync engine use
   `iCloud.com.usesenko.app`; our shipping build needs our own provisioned
   container and signing setup. See [entitlements](src/ios/Senko.entitlements)
   and [sync engine](src/ios/SenkoSync).
4. **The iOS home-screen launcher has a hosted dependency.**
   [SaveWebAppSheet](src/ios/SenkoShell/Browser/SaveWebAppSheet.swift) builds URLs
   for `https://senko.computer/launch.html`. We need to account for that service
   when making the feature independent.
5. **Permissions are configurable, not universally ask-first.** Many native
   integrations default to app-level bypass, while Android's Shizuku
   integration defaults to not allowed. OS permissions remain a separate layer.
6. **Background execution is constrained.** iOS has background-expiration paths;
   Android uses foreground services and scheduled dispatch. This is not proof
   of unrestricted always-on execution.
7. **Skills and integrations require their own setup.** The repository includes
   the machinery; community skill collections and third-party accounts are not
   automatically provisioned by copying this repository.
8. **Validation is scoped.** Both apps build in CI (Bitrise:
   `src/ios/bitrise.yml`, `src/android/bitrise.yml`): pull requests run iOS unit
   tests and Android unit tests and lint; UI and instrumented suites run manually. Live provider calls, real health records and complete backup round
   trips remain outside automated validation.

The product's defining capability is the combination: a model can move between
websites, files, scripts and phone APIs within one task, with durable context
and reusable workflows.
