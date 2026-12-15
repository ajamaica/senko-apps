#!/usr/bin/env python3
"""Verify the creative-identity screenshots and stage them for Fastlane.

The approved 2026-10-27 collection lives in docs/design/store-screenshots.
Its manifest.json records every export's device, locale, scene, size and SHA-256.

  identity_screenshots.py --platform ios --out DIR
      DIR/<locale>/<device>-<scene>.png for iPhone (1320x2868) and iPad (2064x2752),
      the layout `deliver` reads; it picks each device's slot from the image size.
  identity_screenshots.py --platform android --out DIR [--families tablet7,tablet10]
      DIR/<locale>/images/<type>/<scene>.png, the layout `supply` reads. Only the
      families given are staged; supply leaves the other screenshot types alone.

Every staged image must match the manifest, be an opaque PNG, cover every store
locale in fastlane/locales.json, and, on Android, meet Google Play's size rules.
Prints a JSON summary; exits 1 with the reason when anything fails.
"""
import argparse
import hashlib
import json
import os
import shutil
import struct
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
# The approved screenshots are kept outside this repository; SENKO_STORE_SCREENSHOTS points at them.
CAMPAIGN = Path(os.environ.get('SENKO_STORE_SCREENSHOTS') or REPO / 'docs/design/store-screenshots')
SCENES = 6
IOS = {'iphone': (1320, 2868), 'ipad': (2064, 2752)}
ANDROID = {
    'phone': ('android', 'phoneScreenshots'),
    'tablet7': ('android-tablet7', 'sevenInchScreenshots'),
    'tablet10': ('android-tablet10', 'tenInchScreenshots'),
}


class ScreenshotError(Exception):
    pass


def png_info(path):
    """(width, height, opaque): opaque means no alpha channel and no tRNS chunk."""
    data = path.read_bytes()
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        raise ScreenshotError(f'{path} is not a PNG')
    width, height = struct.unpack('>II', data[16:24])
    opaque = data[25] in (0, 2)
    offset = 8
    while offset + 8 <= len(data):
        length, kind = struct.unpack('>I4s', data[offset:offset + 8])
        if kind == b'tRNS':
            opaque = False
        if kind in (b'IDAT', b'IEND'):
            break
        offset += 12 + length
    return width, height, opaque


def play_problem(width, height):
    """Google Play: each side 320-3840 px, and the long side at most twice the short one."""
    short, long = sorted((width, height))
    if short < 320 or long > 3840:
        return f'{width}x{height} is outside 320-3840 px'
    if long > 2 * short:
        return f'{width}x{height} is longer than 2:1 ({long / short:.2f}:1)'
    return None


def store_locales(platform):
    groups = json.loads((REPO / 'fastlane/locales.json').read_text())[platform]
    return sorted({locale for group in groups.values() for locale in group})


def records(platform, campaign=CAMPAIGN):
    """Manifest records for one device family, grouped by locale and checked."""
    manifest = json.loads((campaign / 'manifest.json').read_text())
    rows = [r for r in manifest['exports'] if r['platform'] == platform]
    by_locale = {}
    for row in rows:
        path = campaign / row['file']
        if not path.is_file():
            raise ScreenshotError(f'Missing {row["file"]}')
        if hashlib.sha256(path.read_bytes()).hexdigest() != row['sha256']:
            raise ScreenshotError(f'{row["file"]} does not match its manifest checksum')
        width, height, opaque = png_info(path)
        if (width, height) != (row['width'], row['height']):
            raise ScreenshotError(f'{row["file"]} is {width}x{height}, manifest says {row["width"]}x{row["height"]}')
        if not opaque:
            raise ScreenshotError(f'{row["file"]} has transparency; the stores need opaque PNGs')
        by_locale.setdefault(row['locale'], []).append((row['scene'], path, (width, height)))
    for locale, items in by_locale.items():
        if len(items) != SCENES:
            raise ScreenshotError(f'{platform} {locale} has {len(items)} screenshots, expected {SCENES}')
        items.sort()
    return by_locale


def check_locales(platform, by_locale, store):
    missing = sorted(set(store_locales(store)) - set(by_locale))
    extra = sorted(set(by_locale) - set(store_locales(store)))
    if missing or extra:
        raise ScreenshotError(f'{platform} locales differ from fastlane/locales.json: missing {missing}, extra {extra}')


def stage_ios(out, campaign=CAMPAIGN):
    staged = 0
    for family, size in IOS.items():
        by_locale = records(family, campaign)
        check_locales(family, by_locale, 'ios')
        for locale, items in by_locale.items():
            for scene, path, dims in items:
                if dims != size:
                    raise ScreenshotError(f'{path} is {dims[0]}x{dims[1]}, expected {size[0]}x{size[1]}')
                target = out / locale / f'{family}-{scene}.png'
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(path, target)
                staged += 1
    return staged


def stage_android(out, families, campaign=CAMPAIGN):
    staged = 0
    for name in families:
        if name not in ANDROID:
            raise ScreenshotError(f'Unknown Android family {name!r}; use {", ".join(ANDROID)}')
        family, image_type = ANDROID[name]
        by_locale = records(family, campaign)
        check_locales(family, by_locale, 'android')
        for locale, items in by_locale.items():
            for scene, path, (width, height) in items:
                problem = play_problem(width, height)
                if problem:
                    raise ScreenshotError(f'Google Play rejects the {name} screenshots: {problem}')
                target = out / locale / 'images' / image_type / f'{scene}.png'
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(path, target)
                staged += 1
    return staged


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--platform', choices=['ios', 'android'], required=True)
    parser.add_argument('--out', required=True, type=Path)
    parser.add_argument('--families', default=','.join(ANDROID), help='Android only: comma-separated')
    args = parser.parse_args(argv)
    if args.out.exists():
        shutil.rmtree(args.out)
    try:
        if args.platform == 'ios':
            count = stage_ios(args.out)
        else:
            families = [f.strip() for f in args.families.split(',') if f.strip()]
            count = stage_android(args.out, families)
    except ScreenshotError as error:
        print(f'error: {error}', file=sys.stderr)
        return 1
    print(json.dumps({'platform': args.platform, 'staged': count, 'out': str(args.out)}))
    return 0


if __name__ == '__main__':
    sys.exit(main())
