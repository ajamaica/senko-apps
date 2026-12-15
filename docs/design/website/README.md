# Senko website direction

The approved cross-surface direction is documented in
[Senko visual style](../senko-visual-style.md), including screenshot and native-app
adaptation. This file records website-specific implementation details.

Creator direction, updated 2026-10-27:

- Keep Senko’s warm paper, ink, and copper palette and the app’s Manrope type.
- Show useful creations: **Sheets, Photos, Websites, Organize, Docs, Slides, Video, Terminal**. Do not prefix
  each category with “AI”. Keep “your personal AI computer” as the positioning.
- Use product examples and graphic artwork instead of lifestyle photography.
- Keep every card in place: no rotating panels, comparison sliders, or timed
  story changes. The creator subsequently requested vector animation within
  each example. Visible previews now repeat gently with replay/stop controls and a static
  reduced-motion alternative. The hero’s mini apps animate too.
- Keep the footer compact, with useful links and language choice.
- Both official localized store badges link directly from the header, including
  on mobile. They also remain in the closing download section.

Visual references supplied by the creator: [Matta](https://matta.ai/),
[Allgood Studio](https://allgoodstudio.com/), and [Clico](https://tryclico.com/).
Their assets and page copy are not incorporated into Senko.

## Messaging

Organized 2026-10-28 so the page repeats one idea instead of many slogans:

- **Positioning:** “Your personal AI computer.” Used in the page title, hero
  eyebrow, meta description, and structured data.
- **Tagline:** “Think it. Make it.” Used for the hero headline, social
  description, and footer. Do not add new taglines beside it.
- **Section headings** are plain and descriptive. Each eyebrow matches its
  header link (“Inside Senko”, “Integrations”) or states the action (“Get Senko”).
  The creator-approved “Make it yours.” and “Your setup. Still yours.” stay in
  the integrations section only.
- **Captions** are one practical sentence naming what you can make or do and
  the file formats involved. Avoid fragment slogans (“a moment worth watching”).
- The closing question, “What have you been meaning to make?”, is the only
  closing line.

## Search and sharing

Each language page has its own title, meta description, canonical URL, hreflang
alternates, Open Graph/Twitter card, the App Store smart banner, and schema.org
`WebSite` + `MobileApplication` JSON-LD. `/robots.txt` and `/sitemap.xml` (with
hreflang alternates) are generated in `main.py`. The examples grid has a
visually hidden `h2`, so the heading outline stays complete without changing the
approved layout. `site/og.png` (1200 × 630) is a capture of the hero at that
viewport with the header links and button hidden; recapture it when the hero
changes.

## Current examples

The page uses eight always-visible, interactive illustrations:

- **Sheets:** editable quantities, calculated row and grand totals, and a CSV
  export containing the current numeric values. The initial example total is
  $720. Amounts are fictional, not Senko pricing.
- **Photos:** an original SVG orange illustration on an editing canvas. Native
  radio buttons change its background using CSS, including without JavaScript.
  This is a graphic editing illustration, not a photograph or live AI editor.
- **Websites:** a miniature preview links to a real responsive example at
  `src/website/site/examples/offbeat.html`. OFFBEAT is a fictional studio, with
  working Work/About anchors and a return link to Senko. The sample is in English.
- **Organize:** native checkboxes and a completed count. Changes are local to the
  page and do not create real calendar events or tasks.

- **Docs:** a directly editable sample brief with a text download that includes
  the visitor’s changes. A decorative typing overlay animates a copy; focusing
  or editing the actual field immediately cancels it. User edits are never replaced.
- **Slides:** all three slides are visible together; a downloadable `.pptx`
  contains editable text and shapes.
- **Video:** an inline SVG motion composition with a repeating five-second composition
  and timeline playhead. The same original artwork is available as a downloadable
  eight-second 1080p MP4. The tracks are illustrative, not editing controls.
- **Terminal:** a clearly labeled browser simulation. `ls` restores the sample
  file list; `python3 budget.py` illustrates summing the current sheet amounts.
  No remote shell or arbitrary code execution is involved.

The hero uses oversized app typography and an original layered composition of a
sheet, presentation, document, terminal, and Senko request illustration. The category navigation strip was removed at the creator’s request. The page never cycles through different cards or stories. Individual examples
now animate in place following the creator’s latest motion request. The former “tools behind the ideas”
accordion has been removed.

These are authored website examples, not captured app results. The page labels
this clearly. All surrounding copy is localized in the 17 supported languages;
OFFBEAT and its document, slide, and video examples are English-language sample projects.

No photographs or travel assets are used in this version.
The old Lisbon assets were removed. Artwork is inline SVG and CSS, with no image
prompts or image generation used for this revision. Manrope regular and medium
are WOFF2 conversions of the app’s bundled Android fonts. The existing
`src/website/site/Manrope-OFL.txt` contains their license.


## Integrations

The integrations section is a warm, asymmetric composition with a central identity
tile and 15 capability tiles. It covers providers, local models, MCP, environment
variables, secrets, cloud sync, skills, memory, voice, camera, browser, files,
automations, permissions, widgets, and backups. See [FEATURE_MAP.md](../../../FEATURE_MAP.md)
for source evidence and platform qualifications. The approved peeking cat sits
beside the closing download badges, outside the composition. The section has a
direct header link, appears after the native screenshots, and is introduced by
“Make it yours.” The central panel keeps “Your setup. Still yours.”
Local model downloads cover compatible Apple and Android devices, including the
Android LiteRT-LM implementation merged in #657. iCloud sync remains Apple-specific.

Copy was checked against these implementation sources:

- `src/ios/SenkoProviders/Models/ProviderType.swift`: provider names.
- `src/ios/Views/Settings/LocalModelsSettingsView.swift`: downloadable on-device models.
- `src/android/app/src/main/java/com/usesenko/app/ui/settings/LocalModelsScreen.kt`: Android model downloads and device-memory compatibility.
- `src/ios/SenkoSync/UI/CloudSyncSettingsV2View.swift`: iCloud and category choices.
- `src/ios/SenkoShell/Settings/EnvironmentSettingsView.swift`: values and optional masking.
- `src/ios/Shared/EnvVarStore.swift`: credential storage.
- `src/android/app/src/main/java/com/usesenko/app/ui/settings/MCPIntegrationsScreen.kt`: configurable MCP servers.

## Rebuilding sample assets

Run `uv run --with pillow --with python-pptx python docs/design/website/build_samples.py`
from the repository root with FFmpeg on PATH. This creates `offbeat.pptx`,
`offbeat-poster.png`, and `offbeat.mp4` under `src/website/site/examples/`.
The slide shapes and all graphic frames are original programmatic artwork.


## Motion implementation

The site remains server-rendered HTML/CSS, using inline SVG, the Web Animations
API, and requestAnimationFrame for decorative text previews. The creator suggested
[React Native Reanimated](https://docs.swmansion.com/react-native-reanimated/).
It supports web through React Native APIs; introducing that component stack is
unnecessary for these DOM/SVG demonstrations, so no React dependency was added.

Each animation pass lasts at most 5.2 seconds, with a 1.6-second resting pause
before repeating while at least 25% of its card is visible. The hero and all eight
examples provide stop/replay controls. Explicit Stop or editing a field pauses
that preview until Replay. Leaving the viewport or backgrounding the tab cancels
active motion; returning resumes unpaused previews. The final usable content is always
present. `prefers-reduced-motion` disables previews and hides their controls,
including when changed while the page is open. Native controls and all useful
content work without animations; static SVG and editable documents also remain
available without JavaScript. Typing overlays are hidden from assistive technology;
terminal results update their accessible output immediately.
