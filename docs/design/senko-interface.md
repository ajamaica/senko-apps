# Senko: the phone assistant interface

**Current visual direction (2026-10-27):** use
[Senko visual style](senko-visual-style.md) for new app work. Manrope headings,
warm graphic compositions, and concrete app examples supersede the earlier
serif/travel direction described in this implementation history. The validation
records below describe their original work, not validation of a new visual rollout.

The core experience is Home → request draft → action progress → result. This
replaces mandatory exposure to provider selection, model groups and terminal
configuration. The design context is recorded in [PRODUCT.md](../../PRODUCT.md).

## Visual language

Warm paper and charcoal canvases, ink text and a restrained ember accent. An open
ring with a small dot is the in-app mark. The original implementation used serif display headings; the approved direction
now calls for Manrope headings. Body text remains direct and readable. Android bundles static Manrope
weights (400/500/700) and the SIL Open Font License. Static instances avoid the
variable font's default light weight. The original iOS implementation used native body and serif display type; audit
current font registration and shared styles when adopting the new direction.

The Senko mark, not sparkles or stars, marks what Senko itself offers or
recommends: Ask Senko and the Recommended model. It is drawn in ember
from one source per platform: `SenkoMarkIcon` (the `SenkoMark` asset,
template-rendered) on iOS and `R.drawable.senko_mark` tinted with
`colorScheme.primary` on Android. Generic AI glyphs such as `sparkles` or
`AutoAwesome` are not used for Senko's own choices.

## Navigation and disclosure

- Home: one short heading, a request composer, Calendar and Contacts shortcuts,
  and a compact Reminders section. It lists up to three pending Senko notification
  reminders, with See all to expand and Add to open an editable scheduling draft.
  It refreshes while visible without requesting permissions. System Clock alarms
  and the Apple Reminders library are separate and are not included in this list.
  Conversation previews live in History. The duplicate More tools menu is removed;
  chat retains Terminal/Browser access, and iOS Advanced settings retains Alarms,
  Device environment and Browser settings.
- History: full-message search, pinned and group filters, conversation menus,
  and bulk selection with move/export/delete. Organization stays in the new UI;
  there is no link to the legacy conversation list.
- Document chats: a chat that belongs to a document (Sheets, Slides, Docs,
  Photos, Videos, and Code projects in internal builds) appears in the main chat list with that app's icon and the
  document's name; tapping it reopens the document with its chat. The Senko
  mark rule above is unchanged: the app icon names the document's app, not a
  Senko choice. Ask Senko in Docs, Slides, Sheets, Photos and Videos (iOS and Android)
  opens the shared `EditorChatPanel` on the normal chat engine; there are no
  per-app Ask cards. Each app supplies a `ChatEditorHost` for its open document
  (Docs `DocsEditorHost`, Photos `ImagesEditorHost`, Videos `VideosEditorHost`, on both platforms). Each
  document keeps its history in its own chat, and that chat's rows in the chat
  list open the document: Docs reopens the file by its id (iOS through
  `DocsEditorDocuments.open`, Android through `OfficeEditorActivity.intent` with
  `ask`) with the panel at half; Photos and Videos reopen the project with the panel at
  half (iOS through the store by id, Android through `ImagesActivity.intent` or
  `VideosActivity.intent` with `ask`).
  - Entry points: unchanged ids. Photos `images.ask` (header) and
    `images.move.ask` (Move bar), with the canvas menu's Ask Senko row; Videos
    `videos.ask` (header) and `videos.context.askSenko` (context bar), with the
    clip menu's Ask Senko row. The panel's ids are the shared
    `src/shared/editor/chat-panel-ids.json` list under the prefixes `images.ask`
    and `videos.ask`.
  - Placement: an overlay sheet on phones; a side column in an expanded window;
    on the Duo outer screen a sheet with its actions in the rail; on an Android
    hinge the panel takes the pane opposite reading start and the editor stays
    put. Photos and Videos use this same placement (Videos no longer docks a
    card under its monitor in landscape). A window shorter than 480 pt/dp uses
    the panel's compact rule.
  - Lock: from Senko's first edit until its message ends, the user's edits wait.
    In Sheets only edits wait (cell input, undo and redo, formats, sheet
    operations); Copy, Share, PDF, selecting, moving and switching sheets keep
    working. In Slides the hold keeps the deck busy, which also stops export,
    print, copying and playing the deck (the iOS Document menu says why; a new
    name waits), canvas selection and changing slides (selection is an engine
    command in Slides, so it would make Senko's next edit stale). In Photos and
    Videos the hold starts at Senko's first change and lasts until the message
    ends: the person's edits, keys, menu commands and History moves wait, and
    Videos' transport (scrub, Play) keeps working. A `senko-images` or
    `senko-videos` write to the open project, from this chat or its tools, goes
    through the same host, so it is part of the message's one Undo.
  - Docs: the host wraps the editor's agent surface as the function tool
    `senko_docs_edit` (outline, read, edit, append). Entry points, all labelled
    "Ask Senko" with the ember Senko mark. iOS, on the Office app shell: one at a
    time, in the bar, on Duo's rail or on the ribbon (`office.ask`), and in the
    keyboard bar (`office.keyboard.ask`) while the keyboard covers the rail's;
    each carries the selection as a chip ("Selection · N words"). Android: the
    top bar (`office.editor.topDraft`, no selection), the keyboard bar
    (`office.editor.draft`) and the format sheet (`office.format.draft`), the
    last two with the chip. There is no
    Draft card and no Keep step: the document changes live. The lock holds from
    Senko's first change until the message ends: typing and IME, Undo and Redo,
    formats, tables, pictures and Replace wait, and autosave is deferred;
    selecting, moving the cursor, Find, Copy, Share and zoom keep working. A
    `senko-docs` write to the open document from the panel's own chat goes
    through the host; one from another chat is refused as busy. An unlocked
    agent write still shows "Updated by Senko". Undo: the host marks WordCraft's
    history at the first change and squashes it into one "Senko Edit" step when
    the message ends (`wd_call` actions 29-31, `WD_HISTORY_MARK`, `SQUASH`,
    `UNMARK`); the panel's Undo turns off once the document has changed since.
  - Notes: only the panel's own edits skip Sheets' "Senko edited this sheet"
    note (the panel offers their Undo). Another chat's edit, even while the
    panel's message holds the sheet, still shows the note with its own Undo; with
    the panel open the note sits at the top of the grid, clear of the panel.
  - Undo: one Undo per message. Slides squashes its history; Sheets counts the
    edits and replays undo. Photos and Videos mark History at Senko's first
    change and squash it into one "Senko Edit" step on every way out (done,
    Stop, an error, the panel or editor closing, the background).
  - Sheets formula drafts: while the user is typing in the formula bar, Senko's
    first edit waits up to 10 s for the user to finish, then refuses as busy; it
    never commits or cancels the draft, and the panel's Undo is off while the
    formula bar is open. Opening the panel commits a draft in progress on iOS;
    Android leaves it open.
  - Code (internal builds only, behind `CodeFeature`): Senko Code joins the
    editors on the same `EditorChatPanel` and chat engine, with host
    `CodeEditorHost`. Its row in the chat list has the Code icon and the
    project's name and opens the project on Senko. Placement: Code passes the
    shared `fill` placement, so the panel fills the Senko tab on phones and the
    folded Duo, and the Senko column on iPad, the unfolded Duo and Android
    tablets and foldables (Senko becomes a tab of the middle column when the
    column doesn't fit). `fill` has no grabber, detents, size button or ✕, and
    never collapses itself; its header gap is fixed in `fill` only, so the
    other editors don't move. The other editors pass no placement and are
    unchanged. Lock: Code narrows the shared rule. It never pauses typing;
    instead an edit to a file the person typed in during the last 10 s, or one
    with unsaved edits, waits as a pending suggestion with Accept and Reject,
    and the engine's revision check refuses a write over newer typing. The
    panel's Undo reverts every file of the latest message, or none. Cards
    (diff, command, approval) and the trust and containment rules are in
    [code/senko.md](code/senko.md).
  - Keyboard: when the panel collapses for Senko's edit, the keyboard is
    dismissed unless the user has typed a follow-up, and always when there is
    little room.
  - No model set up: after a send finds no model, the panel shows "Open AI
    Settings" (icon and label) at the top of the conversation on both platforms
    (`<prefix>.settings`). In Slides and Sheets it saves and closes the editor
    first, then opens Settings › Providers.
  - Document ids: Docs uses the `com.usesenko.doc.id` (iOS) /
    `user.senko.doc.id` (Android) xattr, plus an inode stamp (`.inode`); saves
    and `senko-docs` writes put the id back after the atomic replace. Slides
    reuses the deck xattr; Sheets uses the
    `com.usesenko.sheet.id` (iOS) / `user.senko.sheet.id` (Android) xattr, plus
    an inode stamp (`.inode`) to detect copies. Senko's own writes, including a
    `senko-sheets` edit of a closed file, put the id back after the atomic
    replace.
- Chat: compact identity header, plain composer copy, accessible Tools control,
  and active progress. Completed tool details stay in the conversation.
- Settings: connection, appearance, activity, permissions, background activity,
  backup and About. Provider/model/runtime controls live in Advanced.
- Home is the new default launch destination. Explicit saved launch preferences
  and incoming shares/deep links retain their routing.

Suggestions and the Home composer open editable drafts through the existing
session-bound transfer mechanism. They do not auto-send, grant permissions or
run actions. No chat data is migrated or removed. Existing custom providers,
model groups, folder management, terminal access and tool detail views remain
available. Backend inference and guest-session contracts are unchanged.

### A chat card's full screen (iOS)

Every card that opens full screen uses one layout and one set of actions
(`richCardDetailBar`, `RichCardDetailList`, `richCardDetailPanel` in
`RichCardActions.swift`). Android does not have this yet.

- Layout: `paper` behind `surface` cards. A list keeps the system list margins;
  a scrolling screen puts each block (a chart, a table, a summary) on its own
  card with the same margins.
- Lead: a card that is short inline leads with its main figure at `display`
  size (the score between the two sides, the price, the receipt total, the
  checklist's progress) instead of repeating the inline card.
- Actions, in this order, in the bar or in the iPhone Duo side rail: Done, Pin
  as widget, Refresh (cards with a refresh prompt), More (Share, Copy). Pin,
  Share and Copy work from the card's text summary (`RichCardSummary`): a
  title, one headline, an optional caption and label/value rows. A card with
  no summary (a map) shows Done only.

Pin as widget stores that summary for the Pinned Card widget (small, medium,
large). The widget holds text only; the card's data and the chat stay in the
app, and a tap opens the card's chat. There is one pin per card subject (a
city's weather, a ticker, a game, a tracking number, else the card's title),
newest first, at most 12. A pinned card that says when its data was checked
(weather, stock, score, track, sense) is updated when a newer card for the same
subject is drawn in a chat, so Refresh updates the widget. The other cards stay
as they were when pinned.

## Validation

Both native builds passed. Seven Android managed tests and twelve iOS managed
tests passed. Two iOS UI tests cover Home/History/Settings/Advanced/back navigation
and suggested-task draft creation without sending. The draft UI test requires
configured AI access and explicitly skips when access is unavailable.

Physical Android validation covered Home, History, Settings, Advanced, return
navigation, and a starter opening the expected editable draft with Send available.
Light iOS and dark Android screenshots were reviewed. Display text, buttons and
navigation labels use native accessibility semantics; Android text follows system
font scaling and the iOS home heading follows Dynamic Type. A complete VoiceOver/
TalkBack audit across the retained advanced screens remains separate work.

## Introduction and permissions

The first visit to Home shows a three-scene Kyoto story on Android and iOS:

1. A request fans out into flight and weather example cards.
2. Flight options, a forecast, and a price chart show different result formats.
3. A short Kyoto itinerary leads into an illustrated trip preview.

The warm paper/charcoal palette, copper linework, serif headings, and orange
primary action carry through all scenes. The cards and copy are native views,
not a rasterized mockup. Finite, staggered entrances and a chart reveal respect
system reduced-motion/animator settings; large text stacks paired
cards and removes rotation. Content scrolls independently of persistent Skip,
Back, progress, and Next controls. Examples are labeled, bundled, and offline;
no card sends a prompt, books a flight, or executes a tool. Prices and weather
are illustrative rather than live data. The final action completes onboarding
and opens Home without a permission prompt. No onboarding copy mentions websites.

Completion retains the existing version-2 preference on both platforms, so
people who already completed the introduction are not forced through it again.
Skip also persists completion. Existing deep-link and shared-content routing
is unchanged. Permission controls remain in Settings and contextual features.

The bundled Kyoto image was generated with the built-in image generation tool
for this flow and exported as a 960px JPEG (about 280 KB per platform). It lives
in `OnboardingKyoto.imageset` on iOS and `drawable-nodpi/onboarding_kyoto.jpg`
on Android. The generation prompt was:

> Create a single beautiful editorial travel photograph to be used as the hero
> image in a small Kyoto travel website preview inside a mobile app. Landscape
> 3:2. Authentic Kyoto Higashiyama street, traditional wooden machiya on both
> sides, Yasaka pagoda in the middle distance, warm autumn daylight, restrained
> copper orange maple foliage, pale warm sky, natural cinematic photographic
> depth. A quiet inviting scene. High-end travel editorial photography,
> realistic architecture. No text, no logos, no UI, no borders, no watermark.
> Strong central composition legible when cropped to a wide thumbnail. This is
> an image asset only.

The new copy is translated into all 17 existing locales: English, German,
Spanish, Filipino, French, Indonesian, Japanese, Korean, Malay, Polish,
Brazilian Portuguese, Romanian, Russian, Thai, Turkish, Simplified Chinese,
and Traditional Chinese. All 45 Android strings and 46 iOS keys (including
progress) have complete coverage; existing catalog entries remain unchanged.

Validation for the Kyoto flow: Android debug build and iOS simulator build
passed. Four iOS UI tests passed for completion/permissions, immediate Skip
and completion persistence, the largest app text setting, and German/Japanese
navigation. Android emulator checks covered forward/back navigation, completion
and Skip persistence, light/dark appearance, disabled animations, a 343dp-wide
viewport with 1.5× system text, and an 800dp tablet viewport in Japanese.
Longer translations and large text remain scrollable above the pinned controls.

Review screenshots: [iOS request](onboarding-kyoto/ios-01-idea.png),
[iOS answers](onboarding-kyoto/ios-02-answers.png),
[iOS plan](onboarding-kyoto/ios-03-plan.png),
[Android request](onboarding-kyoto/android-01-idea.png),
[Android answers](onboarding-kyoto/android-02-answers.png),
[Android plan](onboarding-kyoto/android-03-plan.png),
[German](onboarding-kyoto/ios-de-2.png),
[Japanese](onboarding-kyoto/ios-ja-3.png),
[dark / reduced motion](onboarding-kyoto/android-dark-reduced.png), and
[Japanese tablet](onboarding-kyoto/android-ja-tablet.png).

Settings → Permissions contains the full set of access controls. Removing the
setup shortcut does not change permission grants or native permission prompts.

Notifications and microphone access are optional on both platforms. Android also
explains Accessibility access, including reading screen content and interacting
with other apps, before opening the system Accessibility settings. iOS explains
that available actions depend on the OS and the target app. Other permissions
remain requested in the context of a task. No permission is granted by completing
onboarding, and no action is run by this screen.

Permission status refreshes after returning from system settings. Denied requests
keep the app usable; permanently denied requests link to app settings. The flow
uses the existing paper/ink/ember palette, scalable text, scrollable content, and
an immediate Not now action in permission setup. It does not replace deep-link or shared-content
navigation with an onboarding redirect.

Validation: Android debug build passed on the connected device. Manual checks
covered native notification denial, continuing without access, completion across
restart and the app-settings fallback after repeated denial.
The iOS build and all four SenkoHomeUITests passed, covering onboarding skip and
access alongside Home/History/Settings navigation and editable starter drafts.

Product positioning: Senko automates phone tasks. Home starters focus on adding
calendar events, finding contacts, and setting reminders. Each opens an editable
request that asks for missing details; selecting a starter performs no device
action. Avoid general life planning and writing-coach examples.

History organization uses the existing stores and action handlers. Conversation
menus offer pinning, title/category editing, duplication, grouping, export, and
confirmed deletion. iOS retains conversation locks and iCloud actions. Group
menus support renaming, pinning, starting a conversation, and removing groups
with an explicit choice about keeping their conversations. New groups can be
created from Move to group. Device tools remain available in chat and Advanced settings.

Quota update: the Railway daily allowance was raised to 1,000,000 tokens for
testing and verified through the deployed bootstrap endpoint on 2026-09-14.

History validation: Android debug build passed. Five iOS Home UI tests passed,
including History filters, selection actions, and conversation menus. A focused
follow-up also verified opening and cancelling title editing from History. After reconnecting the Android phone, runtime checks passed for History filters,
selection controls, and return navigation.

Home copy stays minimal: one question and Calendar/Contacts/Reminder shortcuts.
Explanatory slogans, reassurance text, and recent-conversation previews have been
removed from Home. Error and loading states still appear when relevant.

The Home/History polish pass adds consistent shortcut icons and touch targets,
wraps shortcuts at larger text sizes, aligns headings and margins, and keeps
selected filter colors within the ember palette. History has an explicit search
icon and clear action, compact conversation previews, and contextual empty-state
actions. Selection is disabled when there are no visible conversations.

Settings polish: concise labels, consistent outlined icons, aligned row spacing,
cream section surfaces, and a single Permissions entry. Welcome and permission
setup replay entries are removed. Advanced options remain available.

Chat polish keeps the existing conversation layout and makes composer controls
48-point touch targets. The slash control highlights while its menu is open.
Move to… uses its own row so it cannot cover draft text. Android announces
queued messages as Add to queue instead of Send. Sending,
queueing, cancellation and microphone permission behavior remain unchanged.

Launch uses a centered Senko ring-and-dot mark on theme-aware paper/charcoal,
with matching Android starting-window colors and an iOS launch storyboard.
Advanced settings shares the restrained accent icons from primary Settings.
About retains app identity and version information; Links and the Android
update checker are removed.

The header and default assistant identity now share the open ring-and-dot mark,
including its visible gap. Chat uses a small accent mark instead of sparkles;
custom assistant icons remain supported. Thinking details use the brand accent.

Voice input now uses steady Tap to speak / Listening / Ready to send states,
a theme-aware microphone, and a single Voice settings entry. Transcripts remain
editable in Review before sending mode. Conversational voice is now the default: completed utterances send automatically, replies are spoken, and listening resumes after playback; Pause stops the loop. Chat menus use larger command rows, grouped
conversation/device/assistant actions, warm surfaces, and concise attachment labels.

The model picker uses the settings anatomy on both platforms: sentence-case
title, uppercase section labels over surface cards, 48pt/60dp rows with an ember
check, and a plain capability line ("Images · PDF", "Creates images") instead of
model ids and modality codes. In a chat, the default group leads as Recommended
with the Senko mark; a group's routed model reads Active. Test model, Copy model
ID and Copy Shortcut Model ID live in the long-press menu, which VoiceOver and
TalkBack also offer as actions.

The editor chat panel puts chat's own transcript and composer inside Docs,
Sheets, Slides and the other editors (`CollectionViewMessageListV3` and the
shared composer parts on iOS, `ChatConversationHost` and `ChatComposerArea` on
Android, against the same chat view model). It has three detents. Collapsed
shows the grabber, the Senko mark with the last reply's first line, and the
composer. Half is the larger of 50% of the container and a floor that keeps the
header, Updated row, chip, composer and 160pt of conversation visible, never
above full. Full is the container minus the top safe area. A drag snaps to the
nearest detent; a fling faster than 1000 pt/s (dp/s) moves one step. The panel
opens at half and collapses by itself the first time Senko edits the document in
a message. Expand is hidden when half already equals full. Expanded windows use
a side panel: on iOS (iPad, unfolded Duo) 30% of the width clamped to 360-420pt;
on Android at width 700dp and height 480dp or more, and with a vertical hinge it
fills the half beyond the hinge. The folded Duo outer screen gets the phone
sheet, with its close and Model buttons in the side rail (`sideRailActions`).
Actions an editor can't run (delete from here, open in terminal, edit model
groups, New Session) are hidden, not disabled. A chip adds an "About: <label>"
line to the sent message, and an "Updated by Senko" row offers Undo.
