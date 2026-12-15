#!/usr/bin/env python3
"""Validate alternate icon declarations and sizes in source or a built .app."""

import argparse
import plistlib
import struct
from pathlib import Path


def png_size(path):
    with path.open("rb") as image:
        if image.read(8) != b"\x89PNG\r\n\x1a\n":
            raise ValueError(f"Not a PNG: {path}")
        while chunk := image.read(8):
            length, kind = struct.unpack(">I4s", chunk)
            data = image.read(length)
            image.read(4)  # CRC; Xcode may add a CgBI chunk before IHDR.
            if kind == b"IHDR":
                return struct.unpack(">II", data[:8])
    raise ValueError(f"Missing PNG dimensions: {path}")


def validate(root, resources):
    with (root / "Info.plist").open("rb") as source:
        info = plistlib.load(source)
    names = None
    count = 0
    for key, required in (
        ("CFBundleIcons", {120, 180}),
        ("CFBundleIcons~ipad", {120, 180, 152, 167}),
    ):
        icons = info[key]["CFBundleAlternateIcons"]
        if not icons or (names is not None and set(icons) != names):
            raise ValueError("iPhone and iPad must declare the same alternate icons")
        names = set(icons)
        for name, icon in icons.items():
            sizes = set()
            for family in icon["CFBundleIconFiles"]:
                found = False
                for suffix in (".png", "@2x.png", "@3x.png"):
                    path = resources / (family + suffix)
                    if path.is_file():
                        found = True
                        width, height = png_size(path)
                        if width != height:
                            raise ValueError(f"Non-square icon: {path}")
                        sizes.add(width)
                if not found:
                    raise ValueError(f"Missing icon family: {family}")
            if missing := required - sizes:
                raise ValueError(f"{key}/{name}: missing sizes {sorted(missing)}")
            count += 1
    print(f"Validated {count} alternate icon declarations and required PNG sizes.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", type=Path, help="Validate a built Senko.app instead of source")
    args = parser.parse_args()
    root = args.bundle or Path(__file__).resolve().parents[1] / "src/ios"
    validate(root, root if args.bundle else root / "Resources")
