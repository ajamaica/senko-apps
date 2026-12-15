"""Guard against lossy conversion of actual high-bit native screenshots."""
from pathlib import Path
import struct
import tempfile
import unittest
import zlib

import native_png


def chunk(kind, payload):
    return struct.pack('>I', len(payload)) + kind + payload + struct.pack('>I', zlib.crc32(kind + payload))


def png(sample=257, level=6, depth=16, profile=b'profile', filter_byte=0):
    header = struct.pack('>IIBBBBB', 1, 1, depth, 6, 0, 0, 0)
    samples = struct.pack('>4H', sample, 1000, 2000, 65535) if depth == 16 else bytes([1, 3, 7, 255])
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header)
            + chunk(b'tEXt', profile) + chunk(b'IDAT', zlib.compress(bytes([filter_byte]) + samples, level))
            + chunk(b'IEND', b''))


class NativePNGTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)

    def put(self, name, value):
        path = self.root / name
        path.write_bytes(value)
        return path

    def test_low_bit_difference_is_not_discarded(self):
        first = self.put('first.png', png(257))
        second = self.put('second.png', png(258))
        with self.assertRaisesRegex(ValueError, 'samples or metadata differ'):
            native_png.require_equal(first, second)

    def test_lossless_deflate_variation_preserves_equality(self):
        first = self.put('first.png', png(level=0))
        second = self.put('second.png', png(level=9))
        self.assertNotEqual(first.read_bytes(), second.read_bytes())
        self.assertEqual(native_png.require_equal(first, second)['bitsPerChannel'], 16)

    def test_depth_conversion_is_rejected(self):
        with self.assertRaisesRegex(ValueError, 'samples or metadata differ'):
            native_png.require_equal(self.put('native.png', png()), self.put('converted.png', png(depth=8)))

    def test_metadata_change_is_rejected(self):
        with self.assertRaisesRegex(ValueError, 'samples or metadata differ'):
            native_png.require_equal(self.put('a.png', png()), self.put('b.png', png(profile=b'other')))

    def test_bad_crc_and_truncation_are_rejected(self):
        data = bytearray(png())
        data[40] ^= 1
        for bad in (bytes(data), png()[:-1], png() + b'extra'):
            with self.subTest(length=len(bad)), self.assertRaises(ValueError):
                native_png.signature(self.put('bad.png', bad))

    def test_invalid_filter_is_rejected(self):
        with self.assertRaisesRegex(ValueError, 'sample stream'):
            native_png.signature(self.put('bad.png', png(filter_byte=5)))

    def test_symlink_is_rejected(self):
        actual = self.put('native.png', png())
        linked = self.root / 'link.png'
        linked.symlink_to(actual)
        with self.assertRaisesRegex(ValueError, 'regular file'):
            native_png.signature(linked)


if __name__ == '__main__':
    unittest.main()
