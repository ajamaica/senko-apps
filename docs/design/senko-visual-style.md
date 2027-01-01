# Senko visual style

**Approved by the creator on 2026-10-27.** Use this direction for the website,
new store screenshot campaigns, and future iOS/Android design work. The approved
website is the visual reference. The [native identity refresh](native-identity/README.md)
applies this direction to onboarding and Home. The
[native style system](native-style-system.md) documents the shared implementation,
completed surface references, and workflow for extending it to other screens.

This supersedes older serif, travel-photography, and field-notebook art direction
in design documents. Existing interaction requirements, accessibility behavior,
and platform constraints still apply. [PRODUCT.md](../../PRODUCT.md) contains
product context; [website notes](website/README.md) describe the implementation.

## Character

Senko is **your personal AI computer**. It should feel warm, inventive, capable,
and personal. Express ambition through things people can actually make and do:
a useful spreadsheet, an edited image, a working website, a finished document.
The experience should feel crafted by people who care about the work.

Make the result the main visual. Use confident scale, careful composition, and
quiet details to create impact. Keep the language familiar and the interface
approachable, including for people who never configure a provider or open a terminal.

Approved phrases include **“Think it. Make it.”**, **“Make it yours.”**, and
**“Your setup. Still yours.”** They serve different roles: hero, section heading,
and central composition statement. Avoid repeating all three on every surface.

## Approved visual references

These are browser captures of the approved website, taken with reduced motion
so that the artwork is stable. They are visual references, not native app captures
or upload-ready store screenshots.

![Approved hero: Manrope, warm paper, copper, layered app examples](assets/approved-style-2026-10-27/hero.png)

![Approved setup composition and section heading](assets/approved-style-2026-10-27/setup-desktop.png)

Also see the [eight app examples](assets/approved-style-2026-10-27/app-examples.png),
[mobile composition](assets/approved-style-2026-10-27/setup-mobile.png), and
[cat beside downloads](assets/approved-style-2026-10-27/download-cat.png).

## Color

These are exact reference values from the approved website. Use semantic roles
when implementing them; native screens should use shared theme definitions.
The secondary surfaces are a small supporting palette, not separate brands.

| Role | Reference | Use |
| --- | --- | --- |
| Paper | `#F7F3E9` | Main canvas and generous open space |
| Ink | `#332F27` | Primary text and strong actions |
| Muted ink | `#756A59` | Secondary copy on paper |
| Rule | `#DED5C4` | Quiet borders and separators |
| Action copper | `#AA421D` | Primary emphasis, links and focus |
| Composition copper | `#AC4929` | Central identity panel |
| Cream on copper | `#FFF3DC` | Central statement on copper |
| Sage | `#DCE3CA` | Local-model panel and supportive capability surfaces |
| Pale sage | `#E7E9DD` | Connection surfaces |
| Lilac | `#E5E2EE` | Sync and selected supporting panels |
| Peach | `#E9D6C3` | Skills and creative surfaces |
| Sand | `#EEE4D8` | Provider and neutral illustration surfaces |
| Charcoal olive | `#35392F` | Environment/terminal-style panels |

Copper anchors a composition. Sage, lilac and peach provide variation around it.
Avoid assigning a different bright color to every control. The saturated orange
and yellow inside OFFBEAT are sample-project artwork, not app-wide UI tokens.
Use gradients only where they describe an illustrated object, as on the orange;
the surrounding interface stays mostly flat.

Dark mode follows the same warm relationships. Current Android theme references
include canvas `#201E1A`, surface `#292620`, raised surface `#353029`, text `#F2EADF`,
and accent `#FFAB7D`. Use neutral working surfaces and restrained accents, keeping
Home tiles neutral in both appearances. See the native guide for platform token
mapping; review the actual native screens in both appearances.

## Typography

**Manrope is the identity typeface, including headings. No serif display type.**
Use regular 400 for copy and medium 500 for headings. Reserve bold for small,
meaningful emphasis. Native platform fallback is appropriate for unsupported
scripts and system-owned controls. Keep code and formula content monospace;
native file-list labels follow their existing component typography.

The website’s typography establishes relationships rather than fixed app sizes:

| Element | Website reference | Transfer principle |
| --- | --- | --- |
| Hero | 76–154px, 0.96 line height, tight tracking | A short statement with clear scale and room around it |
| Section heading | 36–64px, 1.08 line height | Strong hierarchy above the content |
| Example heading | 34–56px, 1.1 line height | A plain name: Sheets, Photos, Docs |
| Feature heading | Around 20–21px, 1.2 line height | Compact and easy to scan |
| Supporting copy | 12–16px, generous line height | Short, readable explanations |

Tight tracking belongs to large Latin display text, not body copy or every script.
Native text must scale with Dynamic Type/font settings. Marketing font sizes and
small decorative labels are not specifications for native controls. On screenshots,
judge the exported slide at store-thumbnail size before approving the headline.

## Composition and shape

Use deliberate variation in scale: a dominant statement, medium examples, and
smaller supporting capabilities. Keep aligned edges and consistent gutters so
asymmetry feels composed. The setup board uses a large copper center surrounded
by varied rectangular panels, with expressive vector illustrations and short copy.

Website reference measurements:

- Setup tiles: 14px gutters, 18px corners, usually 24px internal padding.
- Mobile setup tiles: 12px gutters, 14px corners, 16–20px padding.
- Main example cards: 10px corners and 32px padding; miniature app windows use
  smaller 5–6px corners and fine borders.
- Larger sections breathe with roughly 52–88px separation, depending on viewport.

Corners should soften functional objects. Keep shadows subtle and concentrated
on overlapping objects in the hero; flat feature tiles do not need a shadow each.
Use fine copper contour lines sparingly on an identity surface. They remain
low contrast, behind content, and outside accessibility navigation.

The approved website order is hero → eight examples → native screenshots →
**Make it yours.** composition → download invitation with cat → compact footer.
Keep the composition after the screenshots. The app-name navigation strip and
“The tools behind the ideas” accordion were explicitly removed.

## Product examples and illustration

The core example vocabulary is **Sheets, Photos, Websites, Organize, Docs,
Slides, Video, Terminal**. Keep the names plain; do not prefix every one with “AI”.
Use editable-looking documents, cells, selection handles, slide shapes, timelines,
waveforms, file stacks and restrained line icons. Give each example a believable
result and a small story: a brief becomes slides, a project budget adds up,
a studio idea becomes a website.

The eight examples are pictured as photographs of paper models: all eight on the
website, and six (Sheets, Docs, Photos, Slides, Websites, Organize) in the apps’
onboarding. They are made pictures, not evidence of a live app execution, and
contain no text. Preserve that distinction when reusing them. For store campaigns,
use actual native captures to demonstrate the app, with graphic composition around
them. Any fabricated example data should be identified in campaign source notes.
Do not draw fictional controls into a captured app screen.

Avoid lifestyle-photo hero sections, stock imagery, generic robot graphics,
repeated sparkle symbols, and vague claims that Senko can do everything. Photos
inside a genuine photo-editing task or a user’s document can still be content.
The paper-model photographs are made for Senko and are not stock imagery.
For integrations and device features, check platform scope in
[FEATURE_MAP.md](../../FEATURE_MAP.md). In particular, keep iCloud Apple-specific, qualify local models by device compatibility,
and preserve the distinction between Android scheduled tasks and iPhone Shortcuts.

## Motion

Animate the work inside an example: cells settle, document lines appear, slide
shapes enter, the video playhead advances, terminal output writes. Keep the cards
and stories in place. No rotating carousel, automatic slide replacement,
comparison scrubber, or decorative countdown.

The approved web demos use passes up to 5.2 seconds, followed by 1.6 seconds at
rest. They repeat only while visible, provide Stop/Replay, stop when the tab is
hidden, and pause on user edits. Reduced motion presents static, complete content.
A photograph of a paper model stays still; in onboarding only the card around it
enters. These timings describe marketing previews; native task progress must follow real
state and never loop to imply work that is not happening.

Choose the motion implementation appropriate to the existing platform. The
website uses SVG, Web Animations and requestAnimationFrame. Native implementations
should use their existing animation systems; this visual direction does not
require introducing React Native or a new animation framework.

## Mascot

Use the approved white Senko cat with warm brown brush outlines and peach cheeks.
Follow the [mascot reference](../mascot/README.md), preserving proportions and
expression. The cat adds a small human touch near an invitation or a quiet moment.
It should not become the dominant illustration on every screen.

On the website it peeks over the closing download badges, **outside the feature
composition**, as explicitly requested. In the app, the existing Home composer
placement is a starting point. Keep it clear of editable text and controls,
decorative to screen readers, and subordinate to real status or error messages.

## Applying this to store screenshots

Treat each slide as one clear claim with one main piece of visual evidence.
Use paper, a short Manrope headline, a prominent native capture or result, and
at most a few supporting graphic elements. A feature collage can close the story;
do not compress the entire sixteen-tile website board onto every phone slide.
Use the same type hierarchy and margins across the set, while varying scale and
arrangement enough to keep the sequence interesting.

A starting story sequence for the next campaign, to refine against real captures:

| Beat | Possible headline | Evidence to capture |
| --- | --- | --- |
| Identity | Think it. Make it. | Native request entry and a finished result |
| Practical work | Put ideas into shape. | A real sheet or document with readable content |
| Creative work | Make something that feels like you. | An edited image, slides or video result |
| Building | From idea to something real. | A working website or saved mini app |
| Everyday actions | A little more done. | A real organizer/reminder flow |
| Ownership | Make it yours. | Actual skills, models or integration settings |

This is a reusable creative brief, not a promised feature order or a completed
screenshot campaign. Choose examples the target build actually supports. Preserve
capture aspect ratio and readable UI; use crops only when the action and context
remain clear. Keep any device frame secondary to the app.

Capture iOS and Android separately. Store the original captures, sample fixtures,
editable compositions, translated captions and export manifests together. Reuse
existing capture/render infrastructure where useful, while replacing its older
serif/travel art direction. Derive required output dimensions from the campaign’s
target devices and current submission requirements when producing final assets.
Localize and reflow copy rather than shrinking long translations to fit.

## Applying this inside the app

Translate the visual relationships into usable native UI: paper/charcoal surfaces,
Manrope headings, copper emphasis, soft supporting colors, useful result previews,
and the existing cat. A marketing composition does not require a collage dashboard
or giant slogans in the working app.

| Surface | Application |
| --- | --- |
| Home | Keep the request composer, six neutral Camera/Browser/Files/Voice/Office/Production tiles, optional artifacts and bottom History pull-up; follow current PRODUCT rules |
| Chat | Let results and artifacts carry color; keep reading, progress and actions clear |
| Editors | Preserve familiar toolbars, selection states, canvases and file actions; express identity in surrounding chrome |
| Settings | Use orderly rows and restrained section surfaces; keep advanced configuration discoverable |
| Onboarding | Introduce concrete outcomes with short copy and purposeful movement |
| Empty/success states | A small mascot moment and one useful next action |

Adopt changes through existing shared theme/type/component definitions rather than
scattered per-screen constants. Both apps have shared identity type helpers;
preserve native Chat text and document typography. Follow the
[native implementation guide](native-style-system.md). Native adoption needs
light/dark and large-text review, locale coverage, visible focus/selection,
VoiceOver/TalkBack labels, and touch targets consistent with the existing 48pt/dp
product guidance. Preserve permissions, review/send behavior, navigation and Stop.

## Review before calling a new surface finished

- Does the result or next action lead the composition?
- Does it look related to these references through type, color and spacing?
- Is the copy concrete, brief and accurate for this platform?
- Are examples real captures or clearly identified illustrations?
- Does the layout survive small screens, long translations and large text?
- Is motion optional and tied to either an illustration or real app state?
- Is the cat a small intentional moment, with no collision with controls?

## Implementation references

- [Website styles](../../src/website/site/identity.css) and
  [base palette](../../src/website/site/style.css).
- [Website composition](../../src/website/templates/index.html) and
  [motion](../../src/website/site/stories.js).
- [Android theme](../../src/android/app/src/main/java/com/usesenko/app/ui/theme/SenkoTheme.kt).
- [Native style system and reskin workflow](native-style-system.md).
- [Existing native interface notes](senko-interface.md), including historical
  implementation/validation details.
- [Store screenshots](store-screenshots/README.md), with capture sources in
  `store-screenshots/sources/`.

## Action affordances, 2026-10-30

Standalone text actions must have a visible button shape. Use an outlined pill or
filled surface for Select all, Deselect all, Group options, empty-state actions,
and confirmation controls; do not style them like passive labels. Keep neutral
surfaces, visible pressed/disabled states, and at least 48-point touch targets.
Navigation breadcrumbs and menu/list rows retain their established context.

## Compact navigation controls, 2026-10-30

The creator requested smaller, consistent close controls across the refreshed
native screens. Use the existing Files proportions: a **40pt/dp visible circle**,
**18pt/dp regular-weight glyph**, and **48pt/dp touch area**. Apply the same scale
to adjacent back, add, edit and more controls. Keep the circle's fine outline;
use contrasting surfaces over camera/media content. Reuse `SuiteCircleLabel`
on iOS and `SenkoCircleButton`/`SenkoCloseButton` on Android. Inline clear/status
symbols retain their contextual sizes. Do not shrink the interactive area along
with the visible circle.
