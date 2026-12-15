# Chat reskin proposal

Review-only mocks, 2026-10-30. Based on main `c8c7d2b20` and the creator's instruction:
**“remember is a reskin. Its very very important to mantain how it works.”**

Open [index.html](index.html) for three interactive previews. Generate local
screenshots with the command below before opening [states.html](states.html).
Generated screenshots are excluded from version control. State selectors are
review controls outside the phone. No native source is modified by this proposal.

## Visual scope

- Keep the existing centered Senko/model header, back navigation and options menu.
- Use the approved paper/ink surfaces, fine rules and Manrope hierarchy. Dark
  surfaces stay neutral; no new colored control backgrounds.
- Replace the pale tinted composer circles with outlined paper controls. Keep
  the current 48-point targets, plus on the left, mic and stateful action on the right.
- Keep user messages right-aligned and assistant content in the transcript.
  Artifacts keep their preview and Open action. Sample spreadsheet content is illustrative.
- Tool capsules remain compact; details expand only on demand. No dashboard,
  tabs, new progress timeline, automatic carousel, or invented approval cards.
- Style menus/sheets consistently without changing their routes or availability.
  Native context menus remain context menus. Keyboard rendering is illustrative;
  the actual keyboard, text selection and input accessory behavior stay system-owned.

## Behavior contract for implementation

This is a visual specification, not permission to replace Chat's state management.
Apply eventual native changes through existing theme and view components. Preserve
accessibility identifiers, handlers, ownership, lifetimes, gestures, preferences,
and platform-specific behavior. Do not implement a new send/queue state machine.

| Area | Existing behavior that must remain | Source |
| --- | --- | --- |
| Toolbar | Current back action, model picker, spoken-reply controls, conditional options; keep menu host stable while streaming | `src/ios/Views/Chat/ChatScreen/ChatToolbar.swift`; Android `ui/chat/screen/ChatMenu.kt` |
| Composer | Idle + no content = disabled Send; idle + text/attachment = Send; busy + no content = Stop; busy + content = Queue | iOS `ChatComposerParts.swift`, `ChatScreen/ChatScreenRules.swift`; Android `ui/chat/screen/ComposerRules.kt` |
| Drafts | Typing, pasting, shortcuts and attachments never silently send. Preserve draft across menus, navigation and voice/text transitions | iOS `ChatScreen/AIChatView.swift`; Android `ui/chat/ChatScreenComposer.kt` |
| Gestures / keyboard | Swipe up sends or queues under existing guards; empty swipe focuses; selection, keyboard shortcuts, Return preference, IME handling and keyboard restoration unchanged | iOS `ChatScreen/ChatComposerBar.swift`; Android `ui/chat/screen/ComposerRules.kt` |
| Attachments | Existing camera/photo/file sources, pick permissions, previews, removal, reorder, processing/failure states, paste folding and image-only send | iOS `ChatScreen/ChatSessionSheets.swift`, `ChatInputBar.swift`; Android `ui/chat/ChatComposerArea.kt` |
| Queued work | Existing queued bubble and Withdraw; preserve actual queue order, drain, restore and interruption semantics | iOS `ChatMessageViews.swift`; Android `ui/chat/ChatViewModelPromptQueue.kt` |
| Message actions | Long-press context menu; existing conditional Copy, Screenshot, Edit, Retry, Delete From Here, Compact Above; no editing/deletion while unavailable; retain destructive confirmations | iOS `ChatMessageViews.swift`; Android `ui/chat/ChatUserMessageUI.kt`, `messages/UserBubbleRules.kt` |
| Reading | Selection, links, Markdown, code, rich blocks, images and artifact handlers unchanged. Preserve follow-scroll intent, prior-turn jump, bottom jump and download button | iOS `ChatScreen/ChatMessagesArea.swift`, `RichBlocks/ArtifactCardView.swift`; Android `ui/chat/ChatMessageList.kt` |
| Tool activity | Existing status/duration, stop-command action where supported, detail output, copy, conditional rerun and memory undo. Don't replace individual cancellation with whole-chat Stop | iOS `AssistantBlockView.swift`; Android `ui/chat/ChatToolDetailUI.kt` |
| Waiting animation | Existing assistant-name label and three small animated dots; preserve visibility and Stop | iOS `AssistantBlockView.swift` (`TypingIndicator`); Android `ChatProgressIndicators.kt` |
| Recovery | Error details + Copy Error + Retry; interruption + Resume; preserve suspend, wait/watch, background-execution and startup handling | iOS `ChatMessageViews.swift`, `WaitBanner.swift`, `ChatScreen/ChatScreenChrome.swift`; Android `ui/chat/WaitBanner.kt` |
| Voice | Inline capture, Pause, transcript edit, settings, conversational turn-taking and review-before-send setting. Leaving/backgrounding stops capture. No recording is performed by the mock | iOS `Voice/InlineVoiceInputView.swift`; `PRODUCT.md` |
| Permissions | Existing conversational confirmations and specific offload permission dialog. Preserve Allow once, Allow in this session, Deny in this session; dismissal still denies for the session | Android `ui/chat/OffloadPermissionDialog.kt`, `ChatViewModelSystemPrompt.kt` |
| Options | Preserve conditional window actions, Move draft, speech toggles, workspace routes, Skills/Connected services/Memory/Token usage, Advanced, sync and diagnostics | iOS `ChatScreen/ChatToolbar.swift`; Android `ui/chat/screen/ChatMenu.kt` |
| Layout | Dynamic Type, keyboard safe area, tablet width/resize affordance, RTL and accessibility labels must survive styling | iOS `ChatComposerParts.swift`, `ChatScreen/ChatComposerBar.swift`; existing Android Chat components |

Paths abbreviated as iOS are under `src/ios/Views/Chat/`; Android paths are under
`src/android/app/src/main/java/com/usesenko/app/`.

## Review coverage and limits

The initial 16 representative states in light/dark: completed result, working/Stop,
draft/Queue, attached draft with keyboard, attachment sources, message menu,
editing, failed reply, interrupted reply, thinking indicator, tool detail, options,
conversational voice, new chat, scheduled wait and earlier-message reading.
There are also compact-width/large-text specimens. The complete card pass below expands this coverage.

The design is shared by iOS/Android. These are **UI mocks**, not screenshots of a
running reskinned app. The OS bars and keyboard are illustrative. Conditional
features shown in sheets depend on actual configuration. The model picker is a
boundary placeholder, not a replacement provider UI. Voice and tool data are
fixtures. Native capabilities are not simulated beyond the few documented
review transitions; boundary actions show explanatory notices rather than
pretending to open real files, send requests, or run tools.

Specialized image/video attachments, slash/mention menus, permissions, session
lock/loading, waiting-on-other-tasks, speech playback and tablet resizing are
invariants for the implementation pass, not new layouts approved by these mocks.
No claim of native regression coverage is made by the mock checks.

## Verification and export

From repository root, with Chrome installed:

```sh
uv run --with playwright python docs/design/chat-reskin-proposal/render.py
```

Exports the expanded 162-image set described below.
Checks mock JavaScript errors, horizontal overflow, Stop/Queue transitions,
draft persistence through options, queued withdrawal, interruption/Resume,
attachment-only send, three attachment sources, deletion cancellation and voice
pause/review-mode controls. These checks only validate this review artifact.

Before native changes ship, exercise existing iOS/Android Chat tests and capture
native screens in light/dark with keyboard, streaming, queue, interruption,
attachments, voice, menus, long content and large text. Do not modify the behavior
rules just to match a static mock. No marketing version or build-number changes.

## Complete card pass — 2026-10-30

Added after creator review: [Computer & Thinking](computer.html) and the
[full card catalogue](cards.html). The original gallery remains available.

The expanded set contains **77 representative phone states**, each in light and
dark, plus the three overview boards in both appearances and two compact specimens
(162 PNGs total). It covers every one of the 24 renderers registered in
`RichBlockRegistry.swift`, not every possible data combination or platform variant.

### Senko Computer

Terminal running/completed/failed, Browser running/completed/loading, file read,
file write, diff, image read, memory and generic output. The native tool sheet keeps
its **Senko Computer** header, Close, per-tool accessory, scrollable body, pinned
status footer and Previous/Next step navigation. The existing compact activity
bar is represented for both Browser and Terminal, including its thumbnail.

Source: `src/ios/Views/Chat/ToolLive/{ToolLiveSheet,ToolLiveCards,ToolSheetChrome,FloatingToolBar,ToolLiveModel}.swift`;
Android `ui/chat/ChatToolDetailUI.kt` and `ui/chat/messages/ToolSheetModel.kt`.

- Shell output stays dark in both appearances, selectable, with link handling.
  CPU/memory ribbon appears only for the live call. Open Terminal keeps prefill
  semantics; it never becomes a Run command.
- Browser preserves action/URL chips, URL copy, current/saved screenshot fallback,
  loading state and result. Preview artwork is a fictional page, not a live capture.
  iOS live takeover retains its existing pause/return callbacks. Android retains
  its existing session-browser opener; the reskin must not port iOS takeover semantics.
- Thinking here means the **small waiting animation**, as clarified by the creator.
  Preserve the current `<assistant name> is thinking…` label and three staggered
  dots. Style only the typography/color; retain the existing visibility conditions,
  custom Soul name, lifecycle and Stop behavior. Reduced Motion uses static dots.
  No reasoning card is proposed. The separate reasoning UI found in source is
  outside this reskin review and must not be added, removed or modified because
  of this mock correction.
- Diff bands retain +/− signs and semantic colors. Memory Undo stays in its
  existing conditional context menu; it is not a new unconditional sheet action.

### Rich-card catalogue

| Registered type | Preserved content/action |
| --- | --- |
| map | Native map/pins and existing detail/navigation |
| choices | Existing guarded prompt send; selection/locking rules |
| chart | Inline chart; existing full-screen chart/data view |
| weather | Current/hourly forecast, detail/attribution and Refresh |
| agenda | Saved event links; draft calendar action and history gate |
| checklist | Local ticks or permission-checked iOS reminders; rollback on failure |
| health | Existing iOS-only metrics/rings, detail and Refresh |
| track | Status, route, timeline, detail/source/Refresh |
| home | iOS-only accessories/scenes, exact-ID commands and history gate |
| document | File title/word count and existing Open action |
| spreadsheet | Grid preview, sheet metadata and Sheets opener |
| image-project | Compact thumbnail, dimensions, editable-project metadata, Open Image |
| slide-project | Compact thumbnail, slide count, Open Slides |
| countdown | Countdown display, no new action |
| contact | Only existing Call/Email/Directions/Website URL actions |
| table | Inline rows and existing full-screen table |
| recipe | Ingredients summary and existing full-screen ticks/source |
| clock | Local time zones/day offsets, no new action |
| artifact | Compact title/subtitle/description and Open; no invented preview |
| receipt | Items/totals; local tip/split calculation and existing item detail |
| score | Existing match detail/source/Refresh |
| stock | Existing quote detail/source/Refresh; fictional sample quote |
| trip | Itinerary summary and existing detail/directions/links |
| sense | Existing sensor metrics/detail/Refresh |

The catalogue uses representative data; optional rings/scenes/alerts and other
conditional content remain governed by the current renderer, not removed by the
mock. Source of truth: `src/shared/blocks/README.md` and each per-type contract;
`src/ios/Views/Chat/RichBlocks/RichBlockRegistry.swift`; project cards in
`src/ios/Images/Agent/ImagesProjectCard.swift` and `src/ios/Decks/Agent/DeckProjectCard.swift`.

Additional specimens show a history card before **Enable actions**, an inline
permission error, and a disabled busy action. Those gates and the guarded
sendPrompt/runCommand/openURL paths are unchanged. No mock action touches native
state, network, calendar, reminders, accessories or permissions.

### Clarification: Thinking is the small animation

The creator clarified that “Thinking” meant the compact waiting indicator, not
an expanded reasoning card. Removed those reasoning specimens from this proposal.
`thinking` now shows the original inline label with a restrained three-dot lift,
including Reduced Motion support. Native source remains unchanged.

### Weather attribution and thinking identity

The Apple Weather mock visibly includes the Apple Weather text mark and a
**Data sources** link to `https://weatherkit.apple.com/legal-attribution.html`.
This mirrors the native `WeatherAttributionView` fallback. In the real app retain
WeatherKit's supplied light/dark combined marks and legalPageURL, and retain the
fallback when loading attribution fails. Attribution must remain visible wherever
Apple weather data is presented, including inline and expanded views. Android's
non-Apple data keeps its actual provider attribution; a visual reskin does not
change data providers. Reference: [Apple WeatherAttribution](https://developer.apple.com/documentation/weatherkit/weatherattribution).

The small waiting indicator uses the actual bundled native Senko mark in light
and dark, beside the existing assistant name and animated dots. The mark is
static; only the three dots move. Existing reduced-motion behavior is preserved.

### Hidden reply usage

Preserve the iOS `ChatMessageViews.swift` behavior: `showUsage` starts false;
a blank-area tap within the bottom 100 points of the assistant row toggles the
ctx/input/output/cache capsule, only when usage exists. Text selection, links,
rich-card controls and tool actions must keep priority. The mock includes a
`reply-usage` specimen and a blank padded area under the response to demonstrate
toggling; this is not a new permanently visible button.

The existing Chat options → Chat details → Token usage route is also represented.
The iOS `TokenUsageSheet` includes Output Speed (`tok/s`). The current Android
`ChatTokenUsageSheet.kt` has context, tokens, cache and loops but no speed row;
preserve platform differences instead of adding features as part of the reskin.

### Images, attachments and agent steps

[Images & steps](media.html) adds 18 source-grounded specimens:

- Composer: ready image, files, mixed attachments, image-only, local preparation
  and partial failure. Ready thumbnails/file tiles remain 64 points, wrapping
  in the existing area; native drag reordering stays unchanged. Pending iOS photo
  preparation has no remove button. Failed items can be removed independently.
  While preparation is pending, iOS Send remains unavailable; a ready image alone
  is sufficient after loading. This is local import, not invented upload progress.
- Sent content: image and file tiles remain above the right-aligned user message,
  in original order. Image taps open that message's gallery at the selected image;
  file taps retain the existing preview route. Queued attachments stay paired with
  their text and Withdraw.
- Assistant: inline image, multiple inline images, and returned file/artifact.
  Image replies keep aspect ratio and their existing preview interaction. No new
  Generate/Edit/Download button row is inserted under the assistant's images.
- Preview: composer image previews remain the existing attachment/Quick Look
  route; sent/reply images retain the black gallery and its existing iOS Close,
  Copy, Download, Print and Share controls. Filenames, swipe order, double-tap
  zoom, single-tap chrome visibility and downward dismissal remain. Android keeps
  its own viewer actions. Mock gestures demonstrate the visual state only; the
  implementation must retain native zoom/pan/paging arbitration and permission
  handling, not replace it with the prototype's pointer handlers.
- Agent progress: small waiting animation; memory access; completed file-read
  steps alongside a running command; and completed steps with a memory write.
  Existing tool capsules open Senko Computer. Individual tool Stop remains
  distinct from the composer's whole-turn Stop. Memory write Undo remains
  conditional in its native context menu, with confirmation. The examples are
  static review states, not a new timeline or automatic cycling sequence.

Primary sources: `src/ios/Views/Chat/ChatInputBar.swift` (`InputAttachmentGridView`,
`AttachmentChip`, `UserAttachmentList`, `QueuedAttachmentPreview`),
`ChatComposerParts.swift`, `ChatScreen/ChatScreenRules.swift`,
`Markdown/Attachments/ImageAttachment.swift`, `Media/ImagePreview.swift`,
`src/ios/SenkoShell/Media/ChatImageGallery.swift`, and Android
`ui/chat/ChatUserMessageUI.kt`. Tool/memory behavior remains grounded in
`AssistantBlockView.swift` and the ToolLive sources listed above.

Artwork is reused from the approved suite proposal (`offbeat-poster.png` and
`orange.svg`) as sample message media. No user file is uploaded or edited.
