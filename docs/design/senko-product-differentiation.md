# Senko product differentiation review

2026-09-14. Direction: a phone assistant for people who should not need to understand models, shells, tokens, or agent internals. Useful expert capabilities stay in Advanced with better organization.

This is a heuristic review of the current Android/iOS source and selected device flows, not a usability study or a side-by-side test of the upstream Minis release. Scores are provisional. Recent polish improves presentation; it does not by itself remove inherited interaction complexity.

## What already works

- One recognizable ring-and-dot identity, consistent Home/History navigation, and a compact request composer.
- Managed guest access removes the provider-key requirement for normal text inference.
- Starter requests and dictation remain editable drafts. Stop, permission choices, and destructive-action confirmations remain available.

Visual anti-pattern verdict: the primary surfaces now have a distinctive identity. The remaining generic impression comes mainly from assistant configuration and chat-management workflows, rather than a lack of decoration. More decorative animation is not the next priority.

## Changes completed during this pass

- Brand launch screen, visible gap in the top-bar mark, and small assistant/thinking marks.
- Restrained Settings/Advanced icons; About no longer contains Links or the Android update checker.
- Steady voice states, a Voice settings entry, larger microphone/menu targets, grouped chat actions, and larger command rows.
- Advanced duplicates removed: managed access card, Appearance, usage, Permissions, background settings, Backup, and About where duplicated. Their regular Settings entries remain. Unique storage, sync, security, integrations, diagnostics and provider controls remain available.

## Highest-impact remaining issues

| Priority | Current friction and evidence | Proposed Senko behavior | First implementation scope |
|---|---|---|---|
| P1 | `/` starts with Clear, Compact, Memory and Thinking, rather than phone tasks. These overlap chat management and expose runtime decisions. See `ChatViewModel.availableSlashCommands` and `AIChatViewModel+SlashCommands.swift`. | `/` becomes **Actions**: capabilities available on this phone, with concise labels and an access state. Technical commands stay in Advanced or an explicitly enabled expert menu. | Build a capability-backed action catalogue; preserve all existing handlers and custom skills. Do not offer unsupported actions as if they work. |
| P1 | Permissions begins with **Configuration Tool / Allow minis-config**, followed by tool-oriented switches. See `OffloadPermissionScreen.kt` and the `perm_*` strings. | **What Senko can access**: Contacts, Calendar, Notifications, Screen interaction. Each says what it enables and whether access is ready. | Separate user capabilities from CLI/config permissions. Retain technical permissions in Advanced. Request system access at the point of use and distinguish app policy from OS permission. |
| P1 | Task progress and completion live primarily in conversation/tool blocks. History organizes conversations rather than verified phone outcomes. See `ChatAssistantMessageUI.kt`, `ChatModels.kt`, `ChatRepository`, and `SenkoHistory.kt`. | A request has a clear **working / needs you / done / failed / stopped** state and an outcome receipt, such as an event title, scheduled time, and Open in Calendar. | Introduce a persisted task/result model based on actual tool outcomes. Keep raw execution detail collapsed. Preserve Stop and report partial outcomes honestly. Add Undo only where an operation genuinely supports reversal. |
| P1 | Voice still falls back to an engine/provider setup explanation when no recognizer is available. Voice settings still opens the underlying model picker. See `VoiceEngineUnavailableNotice` and `VoiceInputPickerSheet`. | Voice works with an available device recognizer by default. Everyday voice settings expose language and input behavior; provider routing belongs in Advanced. | Verify a system-recognition fallback and provide one concrete recovery action. Managed speech requires a separate backend/provider decision; text inference availability does not prove ASR availability. |
| P1 | All managed HTTP 429 responses become **Your usage limit has been reached**. This conflates exhausted allowance and temporary throttling. See `managed/SenkoApiClient.kt: managedErrorMessage`. | Distinguish **try again shortly**, **daily allowance reached**, and **service temporarily busy**, with an actionable retry time when supplied by the server. | Add structured server error codes and Retry-After handling; preserve the draft and avoid retries that can duplicate an external action. |

Suggested skill sequence for these issues: `/distill` for action/menu separation, `/clarify` for capability and error wording, `/harden` for task/error states, then `/polish` after the flows work.

## Additional repetition and avoidable complexity

1. **Setup after setup.** The managed account view still offers Continue with Senko even when access is ready. Keep a compact connection status in Settings and reveal repair/reset only when needed. Do not make the user repeatedly bootstrap access.
2. **Typed system instructions.** Starter drafts contain instructions such as “Ask me for…”; the Reminders draft even names `android-notification` or `apple-notification`. Replace these with human task prompts and keep execution instructions outside the visible composer. Preserve review before execution.
3. **Hidden gestures.** Dictation still requires double-tap to edit and long-press for deletion; swipe/hold variants add learning cost. Offer visible Edit/Clear controls with clear destructive behavior. Existing expert gestures can remain optional accelerators.
4. **Overlapping conversation controls.** Clear/Compact and model-related controls appear in multiple chat surfaces. Give `+` only attachment actions, `/` phone actions, and `…` conversation actions. Configuration lives in Advanced. Keep one canonical destination per setting.
5. **Reminders scope.** Home currently lists scheduled Senko notifications, not every system alarm or Apple Reminder. Preserve that distinction until a capability-backed aggregation model exists. Do not rename it “all reminders” or silently fabricate a complete phone view.
6. **History versus activity.** Do not merely rename History to Tasks: conversation records do not prove completion. First add task receipts, then allow Completed / Needs attention / Running views linked to the original conversation.

## Proposed settings ownership

| Regular Settings | Advanced only |
|---|---|
| Connection status and recovery | Custom providers, model selection and fallback policies |
| Appearance | Expert chat controls: compaction, context/cache behavior, thinking controls |
| Activity & usage | Diagnostics, logs, request export and troubleshooting |
| Permissions grouped by phone capability | Configuration-tool policy, shell environment and variables |
| Background activity | Device environment, browser administration, external mounts |
| Backup & restore | Storage management and optional sync details |
| Voice language and basic behavior | Speech engines and provider routing |
| About | Assistant identity/instructions, custom skills and connected services |

Advanced UX rules: one entry per setting; purpose-based groups; a short explanation before unfamiliar controls; current values visible; safe defaults; no repeating the managed onboarding card. “Assistant identity” is more understandable than “Soul”; “Connected services” can explain MCP inside its detail page. Keep underlying protocol identifiers intact.

## Proposed delivery order

1. **Reduce decision load:** consolidate remaining chat controls, improve the managed connection status, remove visible implementation instructions, and present capability-based Permissions. No agent-engine rewrite required.
2. **Give Senko its own task experience:** phone action catalogue, structured progress, recoverable failures, and verified outcome receipts. This is the strongest differentiation from a general agent chat client.
3. **Make repeated tasks effortless:** save successful phone actions as editable shortcuts. Require a new review when recipients, dates, or other consequential inputs change; do not blindly replay stale commands.
4. **Improve activity and voice:** outcome-based activity views once receipts exist; usable default speech and a simple voice preferences page.
5. **Polish and validate:** small/narrow screens, large text, dark mode, denied permission, offline launch, interrupted task, and returning from another app. Review the main flow with first-time users before expanding the catalogue.

## Heuristic scorecard (provisional)

| Heuristic | Score / 4 | Reason |
|---|---:|---|
| System status | 3 | Progress and Stop exist; cross-app completion needs stronger receipts. |
| Real-world language | 2 | Phone-focused Home still leads into runtime/provider terminology. |
| User control | 3 | Drafts and cancellation work; some gesture-only actions remain. |
| Consistency | 3 | Shared branding and removal of duplicates help; capability surfaces still differ. |
| Error prevention | 3 | Existing permission and destructive-action checks; task previews can improve. |
| Recognition over recall | 2 | Hidden gestures, commands, and setting names require prior knowledge. |
| Efficiency | 3 | Strong expert controls; everyday routes require too many conceptual steps. |
| Minimal presentation | 3 | Main UI is restrained; deep menus still carry excessive runtime choices. |
| Error recovery | 2 | Generic quota errors and voice setup cliffs lack a clear next action. |
| Contextual help | 2 | Much of the explanation is technical rather than tied to the current phone task. |
| Total | 26 / 40 | Better presentation; workflow simplification is the next major improvement. |

Cognitive-load checklist for a first phone task: focus, grouping, visual hierarchy and basic chunking pass. One-decision-at-a-time, minimal choices, working-memory demands and progressive disclosure still fail on deeper paths: **4/8 failures**. This is a heuristic warning, not a measured failure rate.

Persona walkthroughs:
- **First-time phone user:** Calendar is understandable, but a provider/compact/config menu introduces concepts unrelated to creating an event. Give this user actions and access states.
- **Voice-first user with limited dexterity:** larger microphone targets help; double-tap editing and hold-to-delete remain difficult to discover and operate. Provide visible alternatives.
- **Experienced user:** retain shell, providers, custom skills, import/export and keyboard shortcuts. Put these in a predictable Advanced structure rather than deleting functionality to simplify the surface.

Acceptance scenario: a fresh managed user can request a calendar event, provide missing details, allow only the required access, see the actual event receipt and open it—without encountering API keys, providers, minis-config, compaction, shell commands, or a misleading success message.
