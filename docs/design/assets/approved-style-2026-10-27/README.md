# Approved style references

Captured from the local English Senko website on 2026-10-27 after creator approval.
These PNGs freeze the reference for [Senko visual style](../../senko-visual-style.md).
They show the website, not native app screenshots or completed store exports.

| File | Source element | Browser viewport |
| --- | --- | --- |
| `hero.png` | `.studio-hero` | 1440 × 1000 |
| `app-examples.png` | `.creation-studio` | 1440 × 1000 |
| `setup-desktop.png` | `.setup-section` | 1440 × 1000 |
| `download-cat.png` | `.download-note` | 1440 × 1000 |
| `setup-mobile.png` | `.setup-section` | 390 × 844 |

Captured with Playwright/Chromium after fonts loaded, using reduced motion to show
complete static examples. Each file is an element screenshot, so its height can
exceed the browser viewport. No retouching, AI image generation, or native UI
modification was used. To refresh, run the website locally, use the viewports and
selectors above, wait for `document.fonts.ready`, and capture each element with
`prefers-reduced-motion: reduce`. Preserve this dated set when recording a later
approved direction.
