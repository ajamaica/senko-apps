# Right-to-left tour

The pseudo right-to-left tour of every screen, before Arabic strings exist (Phase 1 of
Arabic support). This file holds the iOS half (Task 7a) and the
Android half (Task 7b, below). The Arabic tour (Phase 3) reuses the screen list.

## iOS method (2026-11-09)

- Simulator: "Senko Duo rtl" (iPhone Duo, iOS 27.1), **outer display only** (iPhone class, 466×678 pt). The
  inner display was folded, so the Duo inner layouts are a gap (below).
- Build: `xcodebuild build-for-testing … -derivedDataPath build/DerivedData-rtl CODE_SIGN_IDENTITY=-
  CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=`, then `test-without-building` of a temporary XCUITest (adapted from
  the 2026-11-07 Impeccable tour kit; not committed). It walks sections and saves `XCUIScreen.main` screenshots
  (outer display) plus an accessibility dump per screen. Host `simctl io screenshot` began returning a stale
  SpringBoard frame mid-run, so those captures were thrown away and retaken in-test.
- Fixture: a temporary, uncommitted seed behind `--uitest-history` added three chats: a mixed Arabic/English one
  (Arabic + English paragraphs, bullet and numbered lists, quotes, a Swift code block, an Arabic table, a
  `bash` tool call with output, then contact, trip, chart and weather cards), an English-only one, and a pinned
  Arabic-titled one inside the folder "رحلات Travel". Arabic was typed through the pasteboard (Paste menu).
- Modes, all with the same fixture:
  - **LTR baseline**: `-AppleLanguages (en) -AppleLocale en_US`.
  - **Pseudo RTL**: `-AppleLanguages (he) -AppleLocale he_IL -AppleTextDirection YES
    -NSForceRightToLeftWritingDirection YES`. The brief's two flags alone do nothing: Senko's own `AppDirection`
    resolves direction from the language and forces it onto the root and UIKit, so with English it stays LTR.
    Hebrew has no Senko strings, so the UI shows English text in a mirrored layout. Hebrew number/date formats
    (°C, "25 Sep") come with it.
  - **Plain RTL**: Hebrew without the two forcing flags. `NSForceRightToLeftWritingDirection` forces every text
    field's writing direction right-to-left, which hides how islands and placeholders really align, so a few
    screens were rechecked without it.
  - **In-app language**: system English, `-appLanguage he` (the `appLanguage` override path from Task 1).
- Since the final branch review (2026-11-09), `AppDirection` forces a direction only for an in-app language the app
  ships, and otherwise follows iOS. To repeat this tour: the two pseudolanguage flags alone now mirror the app
  (English text), plain Hebrew stays left-to-right (Senko ships no Hebrew, so iOS resolves English), and
  `-appLanguage he` forces nothing until a `he.lproj` exists.
- Full-size screenshots stay in `build/rtl-tour/ios/{ltr,rtl,rtlplain}/` (gitignored). The contact sheets
  in `ios/` pair each LTR shot (white frame) with its RTL shot (copper frame).

| Sheet | Screens |
|---|---|
| `ios/01-home.jpg` | onboarding, Home, History, select/row menu, Explore tasks, Plans, Top up, in-app-language Home + Settings |
| `ios/02-chat.jpg` | mixed reply (lists, quotes, code, table), user bubble, cards, English reply, composer, chat options, tool sheet |
| `ios/03-settings.jpg` | Settings, AI connection, Appearance sliders, New automation, Backup, GitHub, Model groups, Storage, Assistant identity |
| `ios/04-office.jpg` | Office library, Docs editor + format, Sheets grid + formula bar + tab menu, Slides editor + Insert + Format |
| `ios/05-media-tools.jpg` | Browser start + Arabic query, Files + Move to, Videos editor + mixer, Camera, Translate, Images |

## iOS findings

Verdicts: **mirrored** (chrome mirrors as it should), **island** (stays left-to-right on purpose), **content**
(reads in its own direction), **defect** (fixed in the commit named, or a follow-up). Pseudo RTL unless noted.

| Screen | LTR ok | RTL verdict | Fix commit / follow-up |
|---|---|---|---|
| Onboarding (3 steps) | yes | mirrored; example art (a sheet) unmirrored like grids. Skip glyph pointed against "Keep going" | defect fixed a1f9e0307 (now `arrow.forward.to.line`, review round 1) |
| Home (tiles, Ask Senko, task chips, promo) | yes | mirrored. Ask Senko send arrow and "View all" chevron (asset images) didn't mirror | defect fixed a1f9e0307 |
| History drawer (Duo) | yes | defect: rail reserved twice (drawer stopped at the rail and content kept a left gap) | fixed a1f9e0307 |
| History rows, pin, folder label, search | yes | content: titles/previews in their own direction, pin after an Arabic title; search text follows its content | — |
| History swipe actions | yes | mirrored (system): swipe right reveals Delete/More on the left | — |
| Select chats, Change Group sheet | yes | mirrored | — |
| Explore tasks | yes | mirrored | — |
| Plans / paywall, Top up | yes | mirrored; refill meters fill from the right | — |
| Start task composer | yes | content (English left) / mirrored chrome | — |
| Chat: assistant markdown | yes | content: each paragraph, bullet, number and quote bar on its own side | — |
| Chat: markdown table | yes | defect: an Arabic table ran left to right | fixed 5c4ffb1b8 |
| Chat: code block | yes | island (code LTR, copy button at right) | — |
| Chat: user bubble, mixed paragraphs | **no** (also LTR) | defect: one base direction for all paragraphs (".Mexico City") | fixed 5c4ffb1b8; long-press preview card fixed in review round 1 |
| Chat: tool row + Senko Computer sheet | yes | defect: "$ bash" and output on the right | fixed 2cbb577e8 |
| Chat: contact, trip, chart, weather cards | yes | mirrored; chart plot island (x axis LTR); directions diamond absolute | — |
| Chat: jump buttons | yes | mirrored (trailing); overlap the user bubble in both directions (pre-existing) | — |
| Chat options, attachment menu, model picker | yes | mirrored | — |
| Composer typing, Return, Arabic after English | yes | content: each line on its own side | — |
| Composer placeholder (plain RTL) | yes | defect: English hint on the left of an RTL composer | fixed fbea19b9f |
| Settings root + every row page (AI connection, Custom providers, Integrations, GitHub, Automations, New automation, Appearance, Language, Chat preferences, Usage, Permissions, Background, Backup, Erase, App lock, Advanced, About) | yes | mirrored; switches, segmented controls, disclosure chevrons mirror | — |
| Advanced sub-pages (Model groups, Skills, Memory, Storage, On-device models, Device environment, Environment variables, Alarms, Browser settings, Assistant identity, Connected services) | yes | mirrored; Storage/Memory titles content-direction | — |
| Appearance text-size sliders | yes | mirrored; tapping near "Increase" gives Extra large (drag inference holds) | — |
| In-app language RTL (`appLanguage`), sheets | yes | defect: Home mirrored but Settings and other sheets opened LTR | fixed 2086ec97f |
| Browser start, toolbar, menu, tabs | yes | mirrored; back/forward swap sides and glyphs | — |
| Browser address (URL, Arabic query + suggestions) | yes | content; Arabic query right, suggestions mirrored | URL alignment: follow-up F2 |
| Files, select, options menu, Move to | yes | mirrored rows; path breadcrumb island | — |
| Terminal tab (landing) | yes | mirrored landing; terminal canvas not opened | gap G4 |
| Docs library, template picker, editor, format panel, Draft with Senko | yes | mirrored chrome; document canvas keeps its own direction | — |
| Sheets grid, cell text | yes | island (A at left, Arabic cell text left) | — |
| Sheets formula bar | yes | mirrored bar; field islanded but typed Arabic aligns by app language | follow-up F2 |
| Sheets tab menu (Move Earlier/Later) | yes | mirrored (Earlier →, Later ← in RTL) | — |
| Slides library, editor, Insert gallery, Format sheet, ⋯ menu, Ask | yes | mirrored chrome; slide canvas island; transport glyphs absolute | — |
| Images library, editor tool strip | yes | mirrored; canvas island | layer panel: gap G4 |
| Videos library, editor, transport, timeline | yes | island (timeline, transport, track names left) | — |
| Videos timecode readout | yes | defect: "/ 00:06:00 00:00:12" | fixed 2b458b232 |
| Videos tool bar, rail, mixer (volume, pan, mute) | yes | mirrored; volume fills from the right; pan bipolar island | — |
| Camera (Ask/Read/Translate/Measure) | yes | mirrored mode row; swipe right from Ask selects Read (next) | — |
| Voice: Senko, Translate, Notes | yes | mirrored; Translate keeps physical speaker sides | — |

### Tour checks from Tasks 1–6

| Check (source) | Verdict |
|---|---|
| Live language switch mirrors nav bars/toolbars without relaunch (T1) | partly: the in-app RTL path at launch failed for sheets → fixed 2086ec97f (scene trait + test incl. LTR→RTL→LTR). A live switch needs an RTL language in the picker: Phase 3 |
| Appearance refresh vs `.id(language)` rebuild for hosted UIKit chrome (T1) | covered by the scene trait override (re-applied on change); live check Phase 3 |
| `.forceLeftToRight` globally in LTR, web/terminal views (T1) | ok: browser and tool output LTR in the LTR run |
| `.id(language)` on device-locale change with empty `appLanguage` (T1) | not tourable (needs a device-language change while running); unchanged |
| Number-field placeholders in LTR islands (5b M-2) | placeholders left in plain RTL; typed RTL text aligns by app language → F2 |
| Audio PiP default corner bottom-right (5b M-6) | not reached (needs audio playing in chat); gap G3 |
| Drag sites: swipe-to-send cue, camera mode swipe, text-size slider (5b) | slider ok, camera ok (tour); swipe-to-send cue could not be captured mid-gesture (gap G3; unit-tested in 5b) |
| Duo side-rail actions position (5b) | ok: rail actions stay on the hardware rail; drawer rail inset fixed |
| Videos floating notice, bipolar fill (5b) | pan slider centred and islanded (tour). Floating notice: not triggered in the tour (gap G4); its x is measured from the leading column edge, which mirrors with the columns (5b audit, no conversion needed) |
| Image/slide canvas context menus read RTL (5b) | slide ⋯ menu mirrored; canvas long-press menus not opened (G4) |
| Videos pan slider (5b concern 3) | island-correct |
| Arabic in islanded fields aligns left (5b concern 4, T6 #5) | follow-up F2 |
| Code block copy button / attachment inset (5b concern 5) | island-correct |
| Mixed replies, lists, numbering, quote bars (5c #1) | content-correct |
| Composer: Arabic after English, caret, IME, placeholder (5c #2) | line sides ok; caret on empty line unit-tested; placeholder fixed fbea19b9f; IME not tourable (G3) |
| User bubbles multi-paragraph, queued bubble (5c #3, T6 #6) | multi-paragraph fixed 5c4ffb1b8; queued bubble needs a running turn (G3) |
| Home history/search Arabic title + pin (5c #4) | content-correct |
| Move-to picker rows with age label (5c #5) | mirrored; folder rows ok (Arabic folder row only reachable by scrolling, captured once) |
| Live Activity and widget titles (5c #6) | not reachable without a running turn (G2) |
| Pinned task chips fill from the right (5c #7) | mirrored-correct |
| Cached replies keep the old fallback after a language switch (5c) | needs a live switch to an RTL language: Phase 3 (F1) |
| Thinking/tool text, memory previews (5c) | tool output fixed (2cbb577e8); memory page ok; stored thinking not shown in history, so the thinking row was not reached (G3) |
| Images layer disclosure hit area (5c I-2) | not reached in the tour (G4); covered by ImagesHitAreaDirectionTests |
| Swipe cue, camera, history swipe, islands' menus, formula bar, bubbles' blank lines, markdown, pill/range bar, timeline, hinge regions, Translate (T6 #1–11) | Android items; the iOS counterparts are in the rows above (hinge regions need the inner display: G1) |

### Follow-ups and gaps

- **F1** Cached assistant replies keep the fallback direction they were rendered with after a live language
  switch (5c). Needs an RTL language in the picker; check in Phase 3.
- **F2** Islanded single-line `TextField`s (formula bar, browser address with a URL, number fields): the
  placeholder sits left, but typed text aligns by the app's language (UIKit `.natural`), so an URL or Arabic
  cell text sits on the right in RTL. Readable and directionally correct per run; fixing it needs a direction-layer
  text field that sets UIKit's alignment. Deferred to Phase 3, where real Arabic input shows which side readers expect.
- **Phase 3 tour list (Arabic), beyond every screen above:**
  - system and remote presenters under the in-app language path: alerts, confirmation dialogs, date pickers,
    the share sheet, PHPicker, the document picker, and the Camera picker (they run in other processes or
    take traits from their own hosts);
  - an Arabic system with Senko's language set to English (the forced left-to-right path);
  - re-tour every sheet on the in-app path (only Settings was rechecked after 2086ec97f), and a live switch to
    Arabic and back without relaunch (F1).
- **G1** Duo inner display (unfolded layouts, hinge regions): the simulator was folded; needs a manual unfold in DeviceHub.
- **G2** Live Activity and widgets: render in the system process and need a running agent turn.
- **G3** Not capturable with XCUITest here: swipe-to-send cue mid-gesture, Japanese IME composition, queued
  bubble, audio PiP, the live thinking row (all unit-tested in Tasks 5b/5c where testable).
- **G4** Not reached: the terminal canvas (needs the runtime opened), the Images layer panel (tool strip scrolled),
  canvas long-press menus. IslandAppearanceTests and ImagesHitAreaDirectionTests cover the direction parts.
- Pre-existing, not direction: `ChatComposerRewriteTests.testATrailingNewlineAtTheCapScrolls` fails on the
  branch base as well; chat jump buttons overlap the user bubble in both directions.

## Android method (2026-11-09)

- Emulator: `emulator-5600`, AVD Senko_Impeccable (Pixel-class phone, Android 14, 1080×2400). It has no fold
  states (`cmd device_state print-states` lists only DEFAULT), so hinge/Duo regions are a gap (below).
- Build: `./gradlew :app:assembleDebug` (fast profile), installed with `adb install -r`. Driver: the 2026-11-02
  adb tour driver (`a.py`, copied, uiautomator dump + taps) plus a scripted tour (`full_tour.sh <ltr|rtl>`), all in
  `build/rtl-tour/` (gitignored).
- Pseudo RTL: `debug.force_rtl` needs both halves and a framework restart: `adb root`, `settings put global
  debug.force_rtl 1`, `setprop debug.force_rtl true`, **wait a few seconds** (a `stop; start` right after `settings
  put` reloads the old value), then `adb shell 'stop; start'`. `am get-config` shows `ldrtl`. The setting alone, or a
  config nudge such as a font-scale change, does nothing. English strings in a mirrored layout, as on iOS.
- Real RTL locale paths (both mirror Senko):
  - **In-app language** (what Senko's picker uses on API 33+, `LocaleManager.applicationLocales`): Senko re-applies its
    own saved language at launch (`MainActivity.applySavedLanguage`), so `cmd locale set-app-locales … he` alone is
    undone. Writing `app_language=he` into `appearance_prefs.xml` (root) and relaunching set the app locale to `[he]`:
    Home, Settings and Appearance mirrored while the system stayed LTR. The picker shows "System" because Hebrew isn't
    in its list.
  - **System language** Hebrew (Settings › Languages; `setprop persist.sys.locale` and `settings put system
    system_locales` are reset at boot on this image): Senko on "Follow system" mirrored, with the system bars.
  Both restored afterwards (Senko pref removed, app locales empty, system language English (US) only).
- Fixture: the mock OpenAI server from the brief no longer existed, so a local one (`mock_openai.py`, uncommitted) was
  added in Senko as an OpenAI custom provider at `http://10.0.2.2:8790`. Replies by keyword: the iOS fixture's mixed
  Arabic/English markdown (lists, quotes, Swift code, an Arabic table), an English reply, the four cards (contact, trip,
  chart, weather) and a `shell_execute` tool call. Arabic text went in through Ask Senko (`PROCESS_TEXT` intent) and
  the clipboard; a 4 s test clip and a photo were pushed to the emulator for Videos.
- Full screenshots stay in `build/rtl-tour/android/{ltr,rtl,applang,syslocale}/` (gitignored). The contact sheets in
  `android/` pair each LTR shot (white frame) with its RTL shot (copper frame); a lone copper frame has no LTR pair.

| Sheet | Screens |
|---|---|
| `android/01-home.jpg` | onboarding (3 steps), Home, History, row swipes (both ways), search, Explore tasks, Plans, Top up, delete dialog |
| `android/02-chat.jpg` | mixed reply (lists, quotes, code, table), cards, English reply, composer typing, swipe-to-send cue, Senko Computer sheet, weather detail, chat options, attachment menu |
| `android/03-settings.jpg` | Settings, AI connection, Integrations, Appearance, Chat preferences, Usage, Backup, Model groups, Assistant identity, Memory, Storage, Shared folders, language picker |
| `android/04-office.jpg` | Office library, Docs editor + format sheet, Sheets grid + formula bar with Arabic, cell menu, tab menu, Slides editor, Insert, ⋯ menu, canvas menu (RTL only: see G8) |
| `android/05-media-tools.jpg` | Browser start, URL, Arabic query, menu, Files, Videos library/editor/mixer/clip menu, Images editor/layers/canvas menu, Terminal, Camera (mode swipe, focus ring), Voice Translate/Notes |
| `android/06-language-paths.jpg` | in-app language Hebrew (Home, Settings, Appearance) and system Hebrew (same screens) |

## Android findings

Same verdicts as iOS. Pseudo RTL unless noted; "LTR ok" is the baseline run after the fixes.

| Screen | LTR ok | RTL verdict | Fix commit / follow-up |
|---|---|---|---|
| Onboarding (3 steps) | yes | mirrored; example art unmirrored (decorative, as iOS). Skip glyph (▶︎\|) pointed against "Keep going" | defect fixed 89ee94f32 (`mirrorInRtl`) |
| Home (tiles, Ask Senko, chips, promo, mascot) | yes | mirrored; send arrow and chevrons auto-mirror | — |
| History rows, pin, search | yes | content: English title starts left with its pin after it; Arabic preview right; search field mirrored | — |
| History swipe | yes | mirrored: swipe right reveals More/Delete on the left, swipe left reveals Pin on the right | — |
| Explore tasks, Plans, Top up, dialogs | yes | mirrored; refill meters fill from the right; dialog buttons on the left | — |
| Chat: assistant markdown | yes | defect: an English list, numbered list or quote in the RTL UI put its marker/bar on the far right of left-aligned text | fixed dfc74ae69 (each item/quote in its own direction, iOS rule) |
| Chat: markdown table | yes | defect: cells placed physically, so an Arabic table always ran left to right | fixed dfc74ae69 (table in its own direction); now matches iOS 5c4ffb1b8 in both app directions |
| Chat: code block | yes | island (code LTR); header row mirrors (copy button left), as decided in Task 6 | — |
| Chat: user bubble, mixed paragraphs + blank lines | yes | content: each paragraph on its own side, blank lines kept; bubble on the end edge | — |
| Chat: Senko Computer sheet | yes | defect: tool output and "Unknown tool" text on the right; pager skip glyphs unmirrored | fixed ae5b76c74 (shell card island, output content-directed, pager mirrors) |
| Chat: contact, trip, chart, weather cards + weather detail | yes | mirrored; chart plots island (x axis LTR), legend mirrors; daily range bar low at start (right); directions diamond absolute | — |
| Composer, typing, swipe-to-send cue | yes | content: English typed text left; cue disc under the finger, capsule to its left | — |
| Chat options, attachment menu | yes | mirrored | — |
| Settings root + AI connection, custom provider form, Integrations, Appearance (sliders, icons), Chat preferences, Scheduled Tasks, Usage, Permissions, Background, Backup, Advanced, About | yes | mirrored; key/URL fields LTR (Task 6); switches, chevrons, return/send glyphs mirror; text-size sliders fill from the right | — |
| Advanced: Model groups, Skills, Memory, Connected services, Env vars, External folders, Logs | yes | mirrored | — |
| Storage chat rows, Shared folders paths | yes | defect: "## Kyoto weekend" shown as "Kyoto weekend ##", "/var/senko/shared" as "var/senko/shared/" | fixed b3bb4f73a; fix round 1 made it opt-in (`userContent` rows only: chat titles, paths, model/provider/skill names, memory files), so localized chrome keeps the app direction |
| Assistant identity instructions (prose field) | yes | defect: English instructions right-aligned with scrambled punctuation | fixed b3bb4f73a (prose `TextFieldRow`s content-directed) |
| Appearance › Language picker | yes | mirrored | — |
| Files + breadcrumb | yes | mirrored rows; breadcrumb island | — |
| Browser start, toolbar, menu, back/forward | yes | mirrored; back/forward swap sides and glyphs | — |
| Browser address (URL, Arabic query + suggestions) | yes | content: URL keeps its order, Arabic query right; suggestions mirrored. Fill-in ↖ glyph pointed away from the field start | glyph fixed 89ee94f32; URL sits on the right of the field: F2 (as iOS) |
| Terminal tab + canvas + key bar | yes | island (canvas and key bar LTR, output LTR) | — |
| Docs library, editor, Draft with Senko | yes | mirrored chrome; page keeps its own direction. Numbering glyph unmirrored beside a mirrored bullets glyph | fixed 89ee94f32 (`numberedListGlyph`) |
| Docs / Sheets alignment buttons | n/a (G8) | defect: AutoMirrored align glyphs, so a left-aligned letter showed the right-align glyph selected | fixed 1fb221387 (physical glyphs; group order still mirrors, F5) |
| Sheets grid, cell text, formula bar | yes (earlier run) | island grid (A at left, Arabic cell text left); formula field keeps Arabic left inside its island; bar mirrors | — |
| Sheets cell menu, tab menu (Move Earlier/Later) | yes (earlier run) | menus read RTL; tabs mirror; first tab: Move Earlier disabled | — |
| Slides editor, Insert, Format, ⋯ menu, canvas menu | n/a (G8) | mirrored chrome; slide canvas island; rail starts right; play glyphs absolute | — |
| Videos editor, transport, timeline | yes | island (transport, ruler, track names left); timecode read "00:00:01 / 00:00:00" | fixed 8dcc7ba7d |
| Videos mixer (volume, pan), clip menu | yes | volume fills from the right; pan centred island; clip menu reads RTL and opens from the press point toward the end | — |
| Images editor, tool strip, layers panel, canvas menu | yes | mirrored chrome (strip scrolls from the right); canvas island; menu anchors at the press and opens toward the reading end (flips to fit near the edge) | — |
| Camera (mode switcher, zoom chips, focus ring) | yes | mirrored; swipe right on the mode bar selects READ (next); indicator under the chosen mode; focus ring at the tap | — |
| Voice: Translate, Notes, Senko | yes | mirrored tab bar and segments; Translate keeps physical speaker sides in both directions | — |
| System notification (task completed) | — | mirrored by the system | — |
| In-app language Hebrew, system Hebrew | — | both mirror Senko (sheet 06) | — |

### Tour checks (Android)

| Check (source) | Verdict |
|---|---|
| T6 #1 swipe-to-send cue | ok: disc under the finger, "Release to send" capsule to its left (captured mid-gesture with `input motionevent`) |
| T6 #2 camera mode swipe, indicator, focus ring, live-text labels | swipe and indicator ok, focus ring at the tap; live-text labels not reachable (the virtual scene has no text: G7) |
| T6 #3 history row swipe; English title in RTL | ok: pin from the right; English title and its pin start on the left |
| T6 #4 islands' hosted menus (sheet grid, clip) | ok: both read RTL; clip menu anchored at the physical press |
| T6 #5 formula bar / LTR fields with Arabic | ok on Android: Arabic stays left in the formula field (better than iOS F2); key, URL fields LTR. Browser address (not islanded, R12) right-aligns a URL: F2 |
| T6 #6 user bubbles with blank lines | ok |
| T6 #7 markdown short English paragraphs left, quote bar, table dividers | paragraphs ok; quote bar and table were defects, fixed dfc74ae69 (quote bar on its own text's start edge, dividers follow the table) |
| T6 #8 suite pill, weather range bar, slide rail divider, mention thumb, reply shimmer | pill (Production/Office/Voice switchers), range bar and rail ok; mention-picker thumb and live shimmer not captured (need a mention list / a running reply: G7) |
| T6 #9 video timeline/transport/pan LTR, track names left | ok; timecode fixed 8dcc7ba7d |
| T6 #10 hinge/Duo regions | gap G6 (no foldable AVD) |
| T6 #11 Translate physical speaker sides | ok (same sides in LTR and RTL) |
| T6 markdown `fillMaxWidth`/MdText LTR and RTL | ok in both runs (02-chat) |
| 5b M-2 number-field placeholders in islands | provider/URL fields: placeholder follows the field, typed text LTR; video value wells read "dB 0.0" in pseudo RTL (F3) |
| 5b drag inference sites (slider, camera, swipe cue) | ok (text-size slider fills from the right, camera, swipe cue) |
| 5b context menus inside canvas islands read RTL | ok (image, slide, clip, grid menus) |
| 5c thinking/tool text, memory previews | tool text fixed ae5b76c74; memory page ok; the live thinking row wasn't shown by the mock (G7) |
| 5c cached replies after a language switch; T1 live switch | Phase 3 (needs Arabic in the picker): F1 |
| 5c Live Activity / widget titles | Android: notification ok; home-screen widgets and Quick Settings tiles not placed (G7) |

### Follow-ups and gaps (Android)

- **F2** (shared with iOS) Browser address field right-aligns a URL in RTL; order is correct. Phase 3.
- **F3** (shared with iOS: `src/ios/Videos/UI/VideosChrome.swift:59`, `src/ios/Videos/UI/VideosScreen.swift:336`)
  Numeric expressions inside mirrored text reorder under RTL bidi: "1920 × 1080" shows as "1080 × 1920", the tool pager
  "1 / 2" as "2 / 1", "0.0 dB" as "dB 0.0", "1×" as "×1". An Arabic reader reads them right to left, so whether they
  need LTR isolates (U+2066…2069) in code and in the Arabic format strings is a native-reader call for Phase 3. Not a
  blanket fix: the pager must **not** get an LRI…PDI, because its row mirrors and the visual "2 / 1" keeps "1" next to
  Previous (on the right). The video detail line "16:9 · 1080 × 1920" is a further nuance: an isolate would fix the
  dimensions but the ratio and the "·" separators still flow right to left. The video timecode was fixed because it
  belongs to the transport island.
- **F4** (Task 6 concern, unchanged) Neutral paragraphs in assistant markdown and the composer follow the app
  direction, not the previous strong paragraph.
- **F5** Docs alignment buttons now show physical glyphs, but the button group still mirrors (Align left sits on the
  right in RTL). Islanding the group needs the ribbon's group renderer to allow it; Phase 3 with Arabic Office
  conventions. Also, on both platforms a paragraph with no alignment (nil / "start") maps to the physical "Align left"
  button, so an Arabic paragraph that sits on the right may show Align left selected. The same physical glyphs now cover
  the Slides ribbon and keyboard bar and the Videos title panel (fix round 1).
- **G6** Fold/Duo hinge regions (Slides, Images, video form slot): the AVD has no fold states.
- **G7** Not reached: camera live-text labels, mention-picker thumb, live reply shimmer and thinking row, queued
  bubble, audio PiP, home-screen widgets and Quick Settings tiles.
- **G8** LTR baselines for Docs, Slides and the Sheets menus in sheet 04: the emulator's System UI kept restarting
  under host load (load average ~30) during the final LTR pass, so sheet 04 is RTL only. Only the Sheets grid, formula
  bar and menus have an LTR check (the first LTR pass, viewed but overwritten by the crashed rerun).
- Not direction: the scripted tour's tool sheet opened the same `ls` output for both calls (the mock reused one
  tool-call id).
