#!/usr/bin/env python3
"""Turns the inventory site into one self-contained index.html per page, for publishing.

    inline_site.py SITE_DIR OUT_DIR

For each SITE_DIR/<page>/index.html, replaces every src="img/..." and href="img/..." with a data: URI of the file
(JPEG, PNG, GIF and WebP only) and writes OUT_DIR/<page>/index.html. Prints one line per page: page, images inlined,
bytes. Exits 1 on a missing file, any other image type, a page left with an img/ reference, or a page with more than
300 data URIs.
"""
import base64
from pathlib import Path
import re
import sys

MIME = {".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".png": "image/png", ".gif": "image/gif", ".webp": "image/webp"}
MAX_DATA_URIS = 300
REF = re.compile(r'((?:src|href)=")(img/[^"]+)"')


def inline_page(folder: Path) -> tuple:
    """Returns (html, images inlined); raises ValueError for a missing file or an unsupported type."""
    count = 0

    def replace(match):
        nonlocal count
        path = folder / match.group(2)
        mime = MIME.get(path.suffix.lower())
        if mime is None:
            raise ValueError(f"{path}: unsupported image type (JPEG, PNG, GIF and WebP only)")
        if not path.is_file():
            raise ValueError(f"{path}: missing image")
        count += 1
        return f'{match.group(1)}data:{mime};base64,{base64.b64encode(path.read_bytes()).decode()}"'

    html = REF.sub(replace, (folder / "index.html").read_bytes().decode("utf-8"))
    return html, count


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    site, out = Path(sys.argv[1]), Path(sys.argv[2])
    failed = False
    for folder in sorted(p for p in site.iterdir() if (p / "index.html").is_file()):
        try:
            html, count = inline_page(folder)
        except ValueError as error:
            print(f"{folder.name}: {error}", file=sys.stderr)
            return 1
        left = html.count('="img/')
        uris = len(re.findall(r'="data:', html))
        if left or uris > MAX_DATA_URIS:
            print(f"{folder.name}: {left} img/ references left, {uris} data URIs (limit {MAX_DATA_URIS})", file=sys.stderr)
            failed = True
        (out / folder.name).mkdir(parents=True, exist_ok=True)
        data = html.encode("utf-8")
        (out / folder.name / "index.html").write_bytes(data)
        print(f"{folder.name} {count} {len(data)}")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
