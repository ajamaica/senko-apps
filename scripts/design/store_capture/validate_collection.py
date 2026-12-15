#!/usr/bin/env python3
"""Verify every export and archive, check the gallery, and rewrite validation.json and the overview sheets.

Serve the repository root first: python3 -m http.server 8766 --bind 127.0.0.1
"""
import asyncio, collections, glob, hashlib, json, os, zipfile
from pathlib import Path
from PIL import Image
from playwright.async_api import async_playwright
ROOT = Path(__file__).resolve().parents[3]; C = ROOT / 'docs/design/store-screenshots'
rows = json.loads((C / 'manifest.json').read_text())['exports']
digest = lambda p: hashlib.sha256(Path(p).read_bytes()).hexdigest()
sources = {path: value for row in rows for path, value in (row.get('sources') or {row['source']: row['source_sha256']}).items()}
for path, value in sources.items():
    assert digest(ROOT / path) == value, path
for row in rows:
    image = C / row['file']; assert digest(image) == row['sha256'], image
    with Image.open(image) as png:
        assert list(png.size) == [row['width'], row['height']], image
        assert png.mode == 'RGB' or png.getextrema()[3] == (255, 255), image
listed = {str(C / r['file']) for r in rows}
stray = [f for f in glob.glob(str(C / 'exports/*/*/*.png')) if f not in listed]
assert not stray, stray[:3]
sets = collections.defaultdict(list)
for row in rows: sets[row['platform'], row['locale']].append(row)
for (family, locale), group in sets.items():
    with zipfile.ZipFile(C / f'downloads/senko-{family}-{locale}.zip') as z:
        assert z.testzip() is None and len(z.namelist()) == 6 == len(group)
with zipfile.ZipFile(C / 'downloads/senko-all-devices-all-locales.zip') as z:
    assert z.testzip() is None and len(z.namelist()) == len(rows) + 1
devices = list(json.loads((C / 'devices.json').read_text()))

async def main():
    errors = []
    async with async_playwright() as p:
        exe = sorted(glob.glob(os.path.expanduser('~/Library/Caches/ms-playwright/chromium-*/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing')))[-1]
        b = await p.chromium.launch(executable_path=exe)
        for width in (390, 768, 1440):
            page = await b.new_page(viewport={'width': width, 'height': 900})
            page.on('pageerror', lambda e: errors.append(str(e)))
            page.on('response', lambda r: errors.append(r.url) if r.status >= 400 and not r.url.endswith('favicon.ico') else None)
            for device in devices:
                await page.goto(f'http://127.0.0.1:8766/docs/design/store-screenshots/index.html#device={device}&locale=en-US')
                await page.reload(); await page.wait_for_load_state('networkidle')
                await page.evaluate("Promise.all([...document.images].map(i=>{i.loading='eager';return i.decode().catch(()=>{})}))")
                broken = await page.evaluate("[...document.images].filter(i=>!i.naturalWidth).map(i=>i.src)")
                errors += broken
                if width == 1440:
                    await page.set_viewport_size({'width': 1360, 'height': 900})
                    await page.screenshot(path=str(C / f'overview-{device}.png'), full_page=True)
                    await page.set_viewport_size({'width': 1440, 'height': 900})
        await b.close()
    return sorted(set(errors))

errors = asyncio.run(main()); assert not errors, errors[:5]
(C / 'validation.json').write_text(json.dumps({
    'image_count': len(rows), 'device_groups': len(devices), 'device_locale_sets': len(sets),
    'languages': len({r['language'] for r in rows}), 'source_captures_verified_unchanged': len(sources),
    'output_hashes_dimensions_opacity_size_verified': True, 'locale_archives_verified': len(sets), 'full_archive_verified': True,
    'gallery': {'devices': devices, 'responsive_widths': [390, 768, 1440], 'errors': errors}}, indent=2) + '\n')
print(len(rows), len(sets), len(sources), 'ok')
