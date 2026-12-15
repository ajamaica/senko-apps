import hashlib
import json
import struct
import tempfile
import unittest
import zlib
from pathlib import Path

import identity_screenshots as ids


def png(width, height, color_type=2, trns=False):
    header = struct.pack('>IIBBBBB', width, height, 8, color_type, 0, 0, 0)

    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))

    extra = chunk(b'tRNS', b'\x00\x00\x00\x00\x00\x00') if trns else b''
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header) + extra + chunk(b'IDAT', zlib.compress(b''))
            + chunk(b'IEND', b''))


class CampaignFixture:
    """A tiny manifest-backed campaign with every store locale."""

    def __init__(self, root, families):
        self.root = Path(root)
        rows = []
        for platform, (width, height, color, store) in families.items():
            for locale in ids.store_locales(store):
                for index in range(1, ids.SCENES + 1):
                    scene = f'0{index}-scene'
                    rel = f'exports/{platform}/{locale}/{scene}.png'
                    data = png(width, height, color)
                    (self.root / rel).parent.mkdir(parents=True, exist_ok=True)
                    (self.root / rel).write_bytes(data)
                    rows.append(dict(platform=platform, locale=locale, scene=scene, file=rel, width=width,
                                     height=height, sha256=hashlib.sha256(data).hexdigest()))
        (self.root / 'manifest.json').write_text(json.dumps({'exports': rows}))


class IdentityScreenshotsTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name) / 'campaign'
        self.out = Path(self.tmp.name) / 'out'

    def tearDown(self):
        self.tmp.cleanup()

    def test_ios_stages_each_locale_for_deliver(self):
        CampaignFixture(self.root, {'iphone': (1320, 2868, 2, 'ios'), 'ipad': (2064, 2752, 2, 'ios')})
        count = ids.stage_ios(self.out, self.root)
        locales = ids.store_locales('ios')
        self.assertEqual(count, len(locales) * 12)
        self.assertEqual(sorted(p.name for p in self.out.iterdir()), locales)
        self.assertIn('iphone-01-scene.png', [p.name for p in (self.out / 'en-US').iterdir()])

    def test_android_stages_only_the_families_given(self):
        CampaignFixture(self.root, {'android-tablet7': (1920, 1080, 2, 'android'),
                                    'android-tablet10': (1920, 1080, 2, 'android')})
        ids.stage_android(self.out, ['tablet7'], self.root)
        self.assertEqual([p.name for p in (self.out / 'en-US' / 'images').iterdir()], ['sevenInchScreenshots'])

    def test_play_size_rules(self):
        self.assertIsNone(ids.play_problem(1080, 1920))
        self.assertIsNone(ids.play_problem(1080, 2160))
        self.assertIn('2:1', ids.play_problem(1080, 2340))
        self.assertIn('320-3840', ids.play_problem(300, 500))
        CampaignFixture(self.root, {'android': (1080, 2340, 2, 'android')})
        with self.assertRaisesRegex(ids.ScreenshotError, 'Google Play rejects the phone'):
            ids.stage_android(self.out, ['phone'], self.root)

    def test_refuses_transparency_tampering_and_missing_locales(self):
        CampaignFixture(self.root, {'iphone': (1320, 2868, 6, 'ios')})
        with self.assertRaisesRegex(ids.ScreenshotError, 'transparency'):
            ids.records('iphone', self.root)

        tinted = self.root / 'exports/iphone/en-US/01-scene.png'
        CampaignFixture(self.root, {'iphone': (1320, 2868, 2, 'ios')})
        manifest = json.loads((self.root / 'manifest.json').read_text())
        tinted.write_bytes(png(1320, 2868, 2, trns=True))
        for row in manifest['exports']:
            if row['file'] == 'exports/iphone/en-US/01-scene.png':
                row['sha256'] = hashlib.sha256(tinted.read_bytes()).hexdigest()
        (self.root / 'manifest.json').write_text(json.dumps(manifest))
        with self.assertRaisesRegex(ids.ScreenshotError, 'transparency'):
            ids.records('iphone', self.root)

        CampaignFixture(self.root, {'iphone': (1320, 2868, 2, 'ios')})
        (self.root / 'exports/iphone/en-US/01-scene.png').write_bytes(png(1320, 2868) + b'x')
        with self.assertRaisesRegex(ids.ScreenshotError, 'checksum'):
            ids.records('iphone', self.root)

        CampaignFixture(self.root, {'iphone': (1320, 2868, 2, 'ios')})
        manifest = json.loads((self.root / 'manifest.json').read_text())
        manifest['exports'] = [r for r in manifest['exports'] if r['locale'] != 'ja']
        (self.root / 'manifest.json').write_text(json.dumps(manifest))
        with self.assertRaisesRegex(ids.ScreenshotError, r"missing \['ja'\]"):
            ids.check_locales('iphone', ids.records('iphone', self.root), 'ios')

    @unittest.skipUnless((ids.CAMPAIGN / 'manifest.json').is_file(), 'no screenshot collection; set SENKO_STORE_SCREENSHOTS')
    def test_the_committed_collection_is_ready_for_both_stores(self):
        self.assertEqual(ids.stage_ios(self.out / 'ios'), len(ids.store_locales('ios')) * 12)
        self.assertEqual(ids.stage_android(self.out / 'android', ['tablet7', 'tablet10']),
                         len(ids.store_locales('android')) * 12)


if __name__ == '__main__':
    unittest.main()
