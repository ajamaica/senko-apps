"""Lossless comparison for deterministic native RGBA PNG captures.

This compares the complete native filtered sample stream and all non-IDAT
chunks. It permits different lossless DEFLATE encodings, but deliberately does
not normalize PNG filters, color profiles, bit depths, or channel samples.
Equivalent images encoded with different row filters may therefore fail. This
guard supplements semantic/image comparisons; it never weakens them.
"""
import hashlib
from pathlib import Path
import struct
import zlib


def signature(path):
    path = Path(path)
    if not path.is_file() or path.is_symlink():
        raise ValueError('Native PNG must be a regular file')
    raw = path.read_bytes()
    if raw[:8] != b'\x89PNG\r\n\x1a\n':
        raise ValueError('Native PNG signature differs')
    offset = 8
    chunks = []
    compressed = bytearray()
    ended = False
    idat_ended = False
    while offset < len(raw):
        if offset + 12 > len(raw):
            raise ValueError('Truncated native PNG chunk')
        size = struct.unpack('>I', raw[offset:offset + 4])[0]
        kind = raw[offset + 4:offset + 8]
        end = offset + 12 + size
        if end > len(raw):
            raise ValueError('Truncated native PNG payload')
        payload = raw[offset + 8:offset + 8 + size]
        crc = struct.unpack('>I', raw[end - 4:end])[0]
        if zlib.crc32(kind + payload) != crc:
            raise ValueError('Native PNG checksum differs')
        if not chunks and (kind != b'IHDR' or size != 13):
            raise ValueError('Native PNG header missing')
        if kind == b'IDAT':
            if idat_ended:
                raise ValueError('Non-contiguous native PNG sample stream')
            compressed.extend(payload)
        else:
            if compressed:
                idat_ended = True
            chunks.append((kind, payload))
        offset = end
        if kind == b'IEND':
            if size != 0 or offset != len(raw):
                raise ValueError('Invalid native PNG end')
            ended = True
            break
    if not ended or not compressed or sum(k == b'IHDR' for k, _ in chunks) != 1:
        raise ValueError('Incomplete native PNG')
    width, height, depth, color, compression, filtering, interlace = struct.unpack('>IIBBBBB', chunks[0][1])
    if not (width > 0 and height > 0 and depth in (8, 16) and color == 6
            and compression == filtering == interlace == 0):
        raise ValueError('Unsupported native RGBA PNG format')
    row_bytes = 1 + width * 4 * (depth // 8)
    size = height * row_bytes
    if size > 256 * 1024 * 1024:
        raise ValueError('Native PNG sample stream too large')
    decoder = zlib.decompressobj()
    samples = decoder.decompress(compressed, size + 1)
    if (len(samples) != size or not decoder.eof or decoder.unused_data
            or decoder.unconsumed_tail or any(samples[i] > 4 for i in range(0, size, row_bytes))):
        raise ValueError('Invalid native PNG sample stream')
    return {
        'width': width, 'height': height, 'bitsPerChannel': depth,
        'nonIdatChunks': [(kind.decode('ascii'), hashlib.sha256(data).hexdigest()) for kind, data in chunks],
        'filteredNativeSamplesSha256': hashlib.sha256(samples).hexdigest(),
    }


def require_equal(actual, reference):
    actual_signature = signature(actual)
    if actual_signature != signature(reference):
        raise ValueError('Lossless native PNG samples or metadata differ: ' + Path(actual).name)
    return actual_signature
