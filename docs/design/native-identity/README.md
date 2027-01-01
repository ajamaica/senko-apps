# Native identity refresh

A focused adoption of the [approved visual style](../senko-visual-style.md) in
Home and onboarding on iOS and Android. The request composer, cat, tool order,
History destination, permissions, and task behavior remain familiar.

## What changed

- Paper, ink, copper, muted text, and rules now match the approved palette.
- All six Home tools use the existing neutral surfaces in light and dark mode.
  Supporting sage, lilac, peach, and sand colors remain in the approved onboarding
  examples. Copper action buttons retain their existing treatment.
- Onboarding replaces the Kyoto story and photography with three short pages:
  Sheets + Docs, Photos + Slides, and Websites + Organize. Previews are labeled
  examples; they do not execute tasks or simulate progress. They were drawn
  natively until 2027-01-01 and are now photographs of paper models (see
  [Paper pictures in onboarding](#paper-pictures-in-onboarding-2027-01-01)).
- Manrope replaces serif headings in onboarding, History, and the Home plan
  invitation. iOS bundles regular, medium, and bold weights with Dynamic Type
  support for headings.
  Platform fallback handles scripts outside the font's coverage. The wordmark
  uses Android’s Manrope Bold on both platforms, with matching size and tracking
  on Home and onboarding, and stays compact so enlarged navigation labels have room.
- Eleven onboarding strings reuse approved campaign/website translations across
  all 17 app languages. Existing Skip, Back, Next, and completion persistence
  remain in place. No new permission request or auto-advance is introduced.

## Implementation

- iOS: `SenkoDesign`, `SenkoIntroduction`, and the Home tool treatment in
  `src/ios/Views/SenkoHome.swift`; font registration in `Info.plist` and the Xcode
  resources phase. Font provenance and license live in `Resources/IdentityFonts`.
- Android: `Theme.kt` owns the supporting palette and publishes it from the
  resolved app theme. `SenkoOnboarding.kt` shows the examples; `SenkoHomeScreen.kt`
  retains the neutral Home tool surfaces.

Entrance animations run once per page and honor reduced motion. The pictures
remain decorative to screen readers; example names and navigation are readable.
The page content scrolls independently of Skip and the bottom navigation, so
large text and long translations remain reachable.

The normal-text color pairs meet 4.5:1 contrast in light and dark mode. This is an incremental adoption, not a redesign of every
editor or settings surface.

## Validation

- Android debug build and `InAppThemeSourceGuardTest` passed. Checked real
  onboarding navigation, completion persistence, and Home in light and dark mode.
- iOS simulator build and four onboarding UI tests passed: completion, immediate
  Skip, large text, and German/Japanese localization. Verified the final wordmark
  and neutral Home tiles in actual app captures.
- All eleven new keys are present in all seventeen languages on both platforms;
  resource parsing and whitespace checks pass.
- Local iOS validation used cached simulator FFmpeg binaries in an isolated
  framework directory because the checkout's FFmpeg frameworks target devices.
  No shared dependency or project search path was changed for this workaround.

Current review captures are saved in `~/Desktop/Senko new look` (six per platform:
three onboarding pages, Home light/dark, and onboarding dark). These are unedited
app captures from the Android emulator and iOS simulator.

The final iOS wordmark matches Android’s bundled Manrope Bold glyphs and metrics.
The simulator build passed after this correction, and onboarding completion plus
light/dark Home were rechecked while refreshing all six iOS captures.


## Review captures

| Surface | iOS | Android |
| --- | --- | --- |
| Onboarding | [Capture](screenshots/ios-onboarding.png) | [Capture](screenshots/android-onboarding.png) |
| Home, light | [Capture](screenshots/ios-home-light.png) | [Capture](screenshots/android-home-light.png) |
| Home, dark | [Capture](screenshots/ios-home-dark.png) | [Capture](screenshots/android-home-dark.png) |

## Paper pictures in onboarding, 2027-01-01

The creator chose photographs of paper models in place of the drawn examples.
They are the six pictures the website shows for the same names. The three pages,
every string, Skip, Back, progress, the final action, completion persistence and
the card surfaces are unchanged.

- **Picture box.** Both cards of a page have the same picture box. It is as wide
  as its card and at least half as tall as it is wide (145 points high on a
  390-point phone; the drawings were 150 and 70), which is the approved mock.
  Where the window has room left under the cards, the two boxes share it and
  grow up to two thirds as tall as they are wide, the shape at which every
  model shows whole. Where it has none, the boxes stay at the mock's shape and
  the page scrolls above the pinned controls, as before. iOS:
  `IdentityPictureBox`. Android: `IdentityPage` and `identityPictureHeight`.
- **Crop.** Each picture fills its box and is cropped around its model, not the
  middle of the file. The model's vertical centre, in pixels from the top of the
  1000×1250 source: Sheets 624, Docs 577, Photos 593, Slides 624, Websites 672,
  Organize 687. iOS: `IdentityPictureCrop` in `src/ios/Views/SenkoHome.swift`.
  Android: `IdentityPictureCrop` in `SenkoOnboarding.kt`.
- **Files.** Android ships the website's WebP files unchanged in
  `drawable-nodpi/onboarding_<name>.webp` (30 to 41 KB each). An iOS asset
  catalog does not accept WebP, so `Onboarding<Name>.imageset` holds the same
  1000×1250 pixels as JPEG (104 to 134 KB each). Nothing is resampled. The
  pictures contain no text.
- **Motion.** The card entrance is kept. The drawings' one pass is gone with the
  drawings; a photograph is still. Reduced motion shows the finished page at once.
- **Dark appearance.** The paper is light in both appearances. On the dark card
  surfaces each picture takes the `scrim` token (black 12%) so it does not glare.
  The card surfaces did not change.
- **Accessibility.** The pictures are hidden from VoiceOver and TalkBack. The
  example name and `EXAMPLE` are read together, as before.
- **iPhone Duo's outer display.** The display is short, so two stacked cards
  left the second one cut at the pinned controls. There the two examples sit
  side by side, each with its name above `EXAMPLE` and a square picture that
  holds the whole model, and both show without scrolling. Skip is a circle in
  the side rail, under the clock, like other screens' top actions. Text sizes
  above the default keep the stacked cards, which scroll
  (`SenkoIntroduction.pairsExamples`).

At the mock's shape the tallest models run past the picture's edge: the title
bar of the Websites window, and the rings and checklist of the Organize
calendar. That is why the box grows where it can. On a 411 by 914 dp phone
every page has the room, so all six models show whole without scrolling.

Validation, 2027-01-01:

- Android: debug build and `IdentityPictureCropTest`. On an emulator: forward,
  Back, Skip, the final action and completion after a relaunch; light and dark;
  animations disabled (a page change is one frame); a 320 dp wide phone at 1.5×
  text; an 800 dp wide tablet; Turkish, the longest headline.
- iOS: simulator build, `IdentityPictureCropTests` and the four onboarding UI
  tests (completion, immediate Skip from the side rail, largest text, German and
  Japanese), on the iPhone Duo's outer display in light, and completion again in
  dark. The stacked layout was seen there only at the largest text size. The
  Duo's inner display, an ordinary iPhone and an iPad were not checked.
- The growing picture box: on Android, a 1080×2400 phone (all three pages, both
  models whole, nothing scrolls), a 360 dp wide phone at 1.5× text and a wide
  short window (the mock's shape, scrolling), and an 800 dp wide tablet (the
  tallest shape). On iOS the stacked page was laid out in a hosted window at
  430×932, 390×844 and 390×560 points on the Duo simulator: the first two fill
  the window without scrolling, the last scrolls to its end.
- `scripts/style/check_style.py` passes.

The onboarding captures under [Review captures](#review-captures) were replaced
with this version: the iOS one is the Duo's outer display, the Android one a
1080×2400 phone.

## Home layout, 2026-10-28

The approved Home proposal is now implemented
in SwiftUI and Compose. This is a Home-only change; onboarding and the existing
file browser, Office, Production, and editor destinations keep their behavior.

- The request opens the existing Chat composer. Its lower row contains voice and
  send. The Home input + was removed on 2026-10-30; Chat attachments remain.
- As of 2026-10-30, Camera / Browser / Files and Voice / Office / Production
  use six neutral tiles in two rows of three. Accessibility text sizes stack them
  vertically. The other Home polish remains.
- Home shows the first four pinned artifacts as file icons and names. View all
  opens the existing preview cards for every pinned artifact. Opening and removing
  artifacts keep their existing behavior. No artifact means no row, divider,
  View all, or reserved spacing. This uses pinned creations, not a new file catalog.
- Phone actions retain their pins, editable drafts, and Explore tasks +. New iOS
  installs default to Add an event and Find a contact, matching Android; saved pins
  remain unchanged.
- The subscription invitation is compact and dismissible. The separate OpenAI
  account link remains available through Settings; it is omitted from the compact
  Home invitation to match the approved mock. History still pulls up
  from the bottom. Extra section headings are removed; light and dark utility
  controls remain neutral.

Actual simulator/emulator review captures are in `~/Desktop/Senko built Home`.
Populated captures use temporary local sample files, removed after review.
The earlier captures above document the preceding identity refresh.

Validation: both native builds passed, including the iOS UI-test build. iOS
History dragging, task pin replacement and draft preparation, and the largest
Dynamic Type layout passed UI tests. Android's artifact instrumentation test
covers empty Home, four visible pins, the fifth item in View all, and removal back
to empty. The Android theme guard passed. Actual light/dark captures and artifact
opening were checked on both platforms; all new strings cover 17 languages.

### Matching the approved Home mock

The Home proportions now follow revision 07 directly: 22-point side gutters,
48-point space above the composer (adjusted for the native iOS header), a 118-point
composer at standard text size, compact outline tools, and folded-paper artifact
icons with a small file-type marker. Dark file markers remain neutral. The outline
icons are copied from the authored proposal SVGs into native vector resources.

The plan invitation sits at the bottom of the available content area, with space
between it and the phone tasks. Content still scrolls when larger text, extra pins,
or a shorter window need more room. The Home banner uses wider contour lines;
onboarding keeps its existing linework. The file browser and editor screens are
outside this change.

A side-by-side review is available locally at `~/Desktop/Senko built Home/Compare Home.html`. It places the approved mock next to unedited native captures.

The History lip follows the mock too: full-width 24-point top corners, a one-point
outline, a 38×4 handle, the same outline History icon, and 15-point Manrope text.
Its 57-point resting grip grows for larger text and respects each platform's
system navigation area. The native pull-up and collapse gestures are retained.

The final lip revision passed both native builds, the iOS History drag/reopen
and largest-Dynamic-Type checks, and an Android emulator pull-up/pull-down check.
Android font scale 2.0 was visually checked above the system gesture bar.

Review captures: [iOS light](home-2026-10-28/ios-home-light.png), [iOS dark](home-2026-10-28/ios-home-dark.png), [Android light](home-2026-10-28/android-home-light.png), [Android dark](home-2026-10-28/android-home-dark.png). Empty states: [iOS](home-2026-10-28/ios-home-empty.png), [Android](home-2026-10-28/android-home-empty.png). These are unedited native screenshots with temporary sample artifacts, not store assets.

### Home restoration, 2026-10-30

The creator preferred the original six-tile navigation. Both apps now restore it
with neutral surfaces, the newer outline icons, and direct Voice workspace entry.
Updated native screenshots are in `~/Desktop/Senko restored Home`.
