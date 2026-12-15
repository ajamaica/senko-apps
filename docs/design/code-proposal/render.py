"""Export the Code Phase 2 review mocks to screenshots/ (git-ignored) and check them.

Checks, per screen: no page errors, no horizontal overflow, every button has an icon, every button is at least
44 pt (iOS) / 48 dp (Android) both ways, no clipped button label. Also checks that mock.js's palette copy equals
src/shared/code/ui/syntax-palette.json, covers every Phase 1 scope, and that each colour is 4.5:1 or better
against the editor background and the current-line tint in both themes. Then tiles the screens into contact sheets.

Run: python3 docs/design/code-proposal/render.py
Needs Playwright and Google Chrome. If the running Python has no Playwright, the script re-runs itself with the
venv at <main checkout>/deps/.cache/code-mockups/venv when that exists.
"""
import json
import os
import re
import sys
from html import escape
from pathlib import Path

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parents[2]
OUT = ROOT / 'screenshots'
PALETTE_JSON = REPO / 'src/shared/code/ui/syntax-palette.json'
SCOPES_RS = REPO / 'src/shared/core/code/engine/src/syntax/highlight.rs'
EDITOR_BG = {'light': {'editor': '#FFFCF6', 'line': '#F5EEE2'}, 'dark': {'editor': '#201E1A', 'line': '#2A2721'}}

try:
    from playwright.sync_api import sync_playwright
except ImportError:
    for parent in [ROOT, *ROOT.parents]:
        venv_python = parent / 'deps/.cache/code-mockups/venv/bin/python'
        if venv_python.exists() and Path(sys.executable).resolve() != venv_python.resolve():
            os.execv(str(venv_python), [str(venv_python), __file__, *sys.argv[1:]])
    sys.exit('Playwright is missing. Create deps/.cache/code-mockups/venv with playwright installed (see README).')


def luminance(hex_colour):
    channels = [int(hex_colour[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    lin = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in channels]
    return 0.2126 * lin[0] + 0.7152 * lin[1] + 0.0722 * lin[2]


def contrast(a, b):
    hi, lo = sorted((luminance(a), luminance(b)), reverse=True)
    return (hi + 0.05) / (lo + 0.05)


def check_palette():
    palette = json.loads(PALETTE_JSON.read_text())
    block = SCOPES_RS.read_text().split('pub const SCOPES', 1)[1].split('];', 1)[0]
    scopes = re.findall(r'"([a-z.]+)"', block)
    assert set(palette) == {'light', 'dark'}, 'palette needs exactly light and dark'
    rows, failures = [], []
    for scope in scopes:
        row = [scope]
        for theme in ('light', 'dark'):
            colour = palette[theme].get(scope)
            assert colour and re.fullmatch(r'#[0-9A-F]{6}', colour), (theme, scope, 'missing or not #RRGGBB')
            on_editor = contrast(colour, EDITOR_BG[theme]['editor'])
            on_line = contrast(colour, EDITOR_BG[theme]['line'])
            if min(on_editor, on_line) < 4.5:
                failures.append((theme, scope, round(on_editor, 2), round(on_line, 2)))
            row += [colour, on_editor, on_line]
        rows.append(row)
    for theme in ('light', 'dark'):
        extra = set(palette[theme]) - set(scopes)
        assert not extra, (theme, 'names not in SCOPES', extra)
    assert not failures, ('below 4.5:1', failures)
    return palette, scopes, rows


def print_palette(rows):
    print('\nSyntax palette contrast (editor background / current-line tint):')
    print(f"{'scope':24} {'light':8} {'editor':>6} {'line':>6}   {'dark':8} {'editor':>6} {'line':>6}")
    for scope, lc, le, ll, dc, de, dl in rows:
        print(f'{scope:24} {lc:8} {le:6.2f} {ll:6.2f}   {dc:8} {de:6.2f} {dl:6.2f}')
    low = min(min(r[2], r[3], r[5], r[6]) for r in rows)
    print(f'Lowest ratio: {low:.2f}:1')


CHECK_JS = r"""(platform) => {
  const dev = document.querySelector('[data-device]');
  const min = platform === 'android' ? 48 : 44;
  const dr = dev.getBoundingClientRect();
  const problems = [];
  const desc = e => (e.dataset.testid || e.getAttribute('aria-label') || e.className.baseVal || e.className || e.tagName) + ' "' + (e.textContent || '').trim().slice(0, 40) + '"';
  if (dev.scrollWidth > dev.clientWidth + 1) problems.push('device overflows sideways');
  const boxes = '.screen-col,.pane,.sheet .body,.sheet .foot,.scroll,.panes,.find,.toolrow,.navbar,.wide-top,.footbar,.tabbar,.modes,.summary,.banner,.empty,.menu,.statusline,.pane-head,.termslot,.midtabs,.qo-panel,.proj,.rfile .head';
  dev.querySelectorAll(boxes).forEach(e => { if (e.scrollWidth > e.clientWidth + 1) problems.push('overflow ' + (e.scrollWidth - e.clientWidth) + 'px: ' + desc(e)); });
  dev.querySelectorAll('button').forEach(b => {
    const r = b.getBoundingClientRect();
    if (!(r.width > 0 && r.right > dr.left + 1 && r.left < dr.right - 1 && r.bottom > dr.top && r.top < dr.bottom)) return;
    if (!b.hasAttribute('data-row') && !b.querySelector('svg.icon, img.mark, .box, .thumb')) problems.push('button without icon: ' + desc(b));
    if (r.width < min - 0.5 || r.height < min - 0.5) problems.push(`target ${r.width.toFixed(0)}x${r.height.toFixed(0)} < ${min}: ` + desc(b));
    if (b.scrollWidth > b.clientWidth + 1) problems.push('clipped label: ' + desc(b));
  });
  const truncated = [...dev.querySelectorAll('*')].filter(e => getComputedStyle(e).textOverflow === 'ellipsis' && e.scrollWidth > e.clientWidth + 1).map(desc);
  return { problems, truncated };
}"""


def main():
    palette, scopes, rows = check_palette()
    OUT.mkdir(exist_ok=True)
    for old in OUT.glob('*'):
        old.unlink()
    shots, errors, problems, truncations = [], [], [], []
    with sync_playwright() as p:
        browser = p.chromium.launch(channel='chrome')
        page = browser.new_page(viewport={'width': 1400, 'height': 1000}, device_scale_factor=2, reduced_motion='reduce')
        page.on('pageerror', lambda e: errors.append(str(e)))
        page.on('console', lambda msg: errors.append(msg.text) if msg.type == 'error' else None)

        def go(query):
            page.goto((ROOT / 'index.html').as_uri() + '?' + query)
            page.evaluate('document.fonts.ready')
            page.evaluate('Promise.all([...document.images].map(i => i.decode()))')

        go('screen=palette')
        mock_palette = page.evaluate('PALETTE')
        assert mock_palette == palette, 'mock.js PALETTE differs from syntax-palette.json'
        page.locator('[data-device]').screenshot(path=str(OUT / 'palette.png'))
        states = page.evaluate('STATES')
        labels = {s[0]: s[1] for s in states}

        def shoot(screen, kind, platform, theme, extra='', name=None, caption=None):
            go(f'screen={screen}&kind={kind}&platform={platform}&theme={theme}{extra}')
            result = page.evaluate(CHECK_JS, platform)
            tag = f'{kind}-{platform}-{screen}-{theme}{extra.replace("&failure=", "-")}'
            problems.extend(f'{tag}: {x}' for x in result['problems'])
            truncations.extend(f'{tag}: {x}' for x in result['truncated'])
            filename = name or f'{tag}.png'
            page.locator('[data-device]').screenshot(path=str(OUT / filename))
            shots.append({'file': filename, 'screen': screen, 'kind': kind, 'platform': platform, 'theme': theme,
                          'caption': caption or labels.get(screen, screen)})

        for screen, label, note, kinds in states:
            for theme in ('light', 'dark'):
                if 'phone' in kinds:
                    for platform in ('ios', 'android'):
                        shoot(screen, 'phone', platform, theme)
                if 'duo' in kinds:
                    shoot(screen, 'duo', 'ios', theme)
                for kind in ('ipad', 'duoOpen'):
                    if kind in kinds:
                        shoot(screen, kind, 'ios', theme)
                if 'tablet' in kinds:
                    shoot(screen, 'tablet', 'android', theme)
        failures = page.evaluate('Object.keys(FAILURES)')
        for failure in failures:
            for theme in ('light', 'dark'):
                shoot('clone-failed', 'phone', 'ios', theme, f'&failure={failure}', caption=f'Clone failed · {failure}')
        page.close()

        # Contact sheets: the screens tiled with captions, a handful of images to review everything.
        sheets = {
            'phone-ios-light': [s for s in shots if s['kind'] == 'phone' and s['platform'] == 'ios' and s['theme'] == 'light'],
            'phone-ios-dark': [s for s in shots if s['kind'] == 'phone' and s['platform'] == 'ios' and s['theme'] == 'dark'],
            'phone-android-light': [s for s in shots if s['kind'] == 'phone' and s['platform'] == 'android' and s['theme'] == 'light'],
            'phone-android-dark': [s for s in shots if s['kind'] == 'phone' and s['platform'] == 'android' and s['theme'] == 'dark'],
            'wide-light': [s for s in shots if s['kind'] in ('ipad', 'duoOpen', 'tablet') and s['theme'] == 'light'],
            'wide-dark': [s for s in shots if s['kind'] in ('ipad', 'duoOpen', 'tablet') and s['theme'] == 'dark'],
            'duo-folded': [s for s in shots if s['kind'] == 'duo'],
            'clone-failures': [s for s in shots if s['caption'].startswith('Clone failed')],
        }
        # The per-failure captures have their own sheet; the phone sheets keep the single default failure capture.
        for key in ('phone-ios-light', 'phone-ios-dark'):
            sheets[key] = [s for s in sheets[key] if not s['caption'].startswith('Clone failed')]
        kind_names = {'phone': '', 'duo': 'Duo folded', 'ipad': 'iPad', 'duoOpen': 'Duo unfolded', 'tablet': 'Android tablet'}
        ctx = browser.new_context(device_scale_factor=1.5)
        sheet_page = ctx.new_page()
        sheet_page.on('pageerror', lambda e: errors.append(str(e)))
        contact = []
        for name, items in sheets.items():
            wide = name.startswith('wide')
            width, cols = (560, 3) if wide else (250, 6 if name != 'clone-failures' else 9)
            if name == 'duo-folded':
                cols = 5
            figures = ''.join(
                f'<figure><img src="{escape(s["file"])}" style="width:{width}px"><figcaption>{escape(s["caption"])}'
                f'{" · " + kind_names[s["kind"]] if kind_names[s["kind"]] else ""}{" · " + s["theme"] if name in ("duo-folded", "clone-failures") else ""}</figcaption></figure>'
                for s in items)
            title = name.replace('-', ' ').capitalize()
            html = f'''<!doctype html><meta charset="utf-8"><link rel="stylesheet" href="../style.css">
<style>body{{margin:0;padding:28px;background:#eae5da;font:13px Manrope,sans-serif;color:#332f27}}h1{{margin:0 0 4px;font-weight:500;font-size:24px}}
p{{margin:0 0 20px;color:#6b604f}}main{{display:grid;grid-template-columns:repeat({cols},{width}px);gap:26px 22px;align-items:start}}
figure{{margin:0}}figcaption{{margin-top:8px;font-size:12.5px;line-height:1.35}}img{{display:block}}</style>
<h1>Senko Code · Phase 2 · {escape(title)}</h1><p>{len(items)} screens. Review mocks; illustrative system chrome.</p><main>{figures}</main>'''
            sheet_html = OUT / f'sheet-{name}.html'
            sheet_html.write_text(html)
            sheet_page.set_viewport_size({'width': cols * width + (cols - 1) * 22 + 56, 'height': 800})
            sheet_page.goto(sheet_html.as_uri())
            sheet_page.evaluate('document.fonts.ready')
            sheet_page.evaluate('Promise.all([...document.images].map(i => i.decode()))')
            target = OUT / f'contact-{name}.png'
            sheet_page.screenshot(path=str(target), full_page=True)
            contact.append(target)
        browser.close()

    print_palette(rows)
    if truncations:
        print(f'\nIntentional ellipses ({len(truncations)}): long names and paths truncate in rows, tabs and banners.')
    print('\nContact sheets:')
    for c in contact:
        print(f'  {c}')
    assert not errors, ('page errors', errors)
    assert not problems, ('layout problems', problems)
    print(f'\nPASS: {len(shots)} screens + palette, {len(contact)} contact sheets; no page errors, overflow, '
          f'text-only buttons, small targets or clipped labels; {len(scopes)} scopes at 4.5:1 or better.')


if __name__ == '__main__':
    main()
