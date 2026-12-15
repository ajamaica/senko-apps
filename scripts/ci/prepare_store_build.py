#!/usr/bin/env python3
"""Give development builds numbered icons; release builds retain pristine icons."""

import argparse
import json
import os
import re
import subprocess
from pathlib import Path

from release_context import verified_release


def icon_paths(root, platform):
    if platform == "ios":
        paths = set()
        for catalog in (root / "src/ios").glob("**/*.appiconset/Contents.json"):
            for item in json.loads(catalog.read_text())["images"]:
                if item.get("filename"):
                    paths.add(catalog.parent / item["filename"])
        paths.update((root / "src/ios/Resources/AlternateIcons").glob("*.png"))
        return sorted(paths)
    res = root / "src/android/app/src/main/res"
    return sorted(
        set(res.glob("mipmap*/ic_launcher*.png"))
        | set(res.glob("drawable/senko_launcher_mark*.xml"))
        | set(res.glob("drawable/senko_launcher_monochrome.xml"))
        # The default launcher icon is the cat, drawn from this one bitmap.
        | set(res.glob("drawable-nodpi/senko_cat_icon.png"))
    )


def draw_badge(path, number, font_path):
    from PIL import Image, ImageDraw, ImageFont

    with Image.open(path) as source:
        original_mode = source.mode
        image = source.convert("RGBA")
    w, h = image.size
    # Adaptive foreground artwork is scaled into a masked viewport. Place the
    # label within the central safe region rather than on its clipped edge.
    adaptive = "foreground" in path.name
    cx, cy = w * 0.5, h * (0.70 if adaptive else 0.79)
    label = str(number)
    font_size = max(8, round(w * (0.09 if adaptive else 0.12)))
    font = ImageFont.truetype(str(font_path), font_size)
    draw = ImageDraw.Draw(image)
    while draw.textlength(label, font=font) > w * 0.52 and font_size > 4:
        font_size -= 1
        font = ImageFont.truetype(str(font_path), font_size)
    width = max(draw.textlength(label, font=font) + w * 0.08, w * 0.38)
    height = font_size * 1.65
    draw.rounded_rectangle(
        (cx - width / 2, cy - height / 2, cx + width / 2, cy + height / 2),
        radius=height / 4,
        fill="#AF461F",
    )
    draw.text((cx, cy), label, font=font, anchor="mm", fill="#FFF9ED")
    image.convert("RGB" if original_mode == "RGB" else "RGBA").save(path)


def badge_vector(path, number):
    # Android adaptive foregrounds and themed icons are vector geometry, so the
    # build identifier is drawn as simple digit paths in the 108dp viewport.
    # Colored marks get a pill behind the digits; the monochrome layer keeps
    # bare digits so the launcher-supplied tint still applies.
    digits = [
        "111101101101111",
        "010110010010111",
        "111001111100111",
        "111001111001111",
        "101101111001001",
        "111100111001111",
        "111100111101111",
        "111001001001001",
        "111101111101111",
        "111101111001111",
    ]
    text = str(number)
    cell = min(1.5, 28 / (len(text) * 4 - 1))
    text_width = (len(text) * 4 - 1) * cell
    x0 = 54 - text_width / 2
    y0 = 76
    commands = []
    for index, char in enumerate(text):
        for pixel, filled in enumerate(digits[int(char)]):
            if filled == "1":
                x = x0 + (index * 4 + pixel % 3) * cell
                y = y0 + (pixel // 3) * cell
                commands.append(f"M{x:.3f},{y:.3f}h{cell:.3f}v{cell:.3f}h{-cell:.3f}z")
    paths = []
    if "monochrome" in path.name:
        digit_fill = "#FF000000"
    else:
        digit_fill = "#FFFFF9ED"
        w, h, r = text_width + 4.5, 5 * cell + 3, 2.5
        left, top = 54 - w / 2, y0 + 2.5 * cell - h / 2
        paths.append(
            f'<path android:fillColor="#FFAF461F" android:pathData="'
            f"M{left + r:.3f},{top:.3f}h{w - 2 * r:.3f}a{r},{r} 0,0 1,{r},{r}"
            f"v{h - 2 * r:.3f}a{r},{r} 0,0 1,{-r},{r}h{-(w - 2 * r):.3f}"
            f'a{r},{r} 0,0 1,{-r},{-r}v{-(h - 2 * r):.3f}a{r},{r} 0,0 1,{r},{-r}z" />'
        )
    paths.append(
        f'<path android:fillColor="{digit_fill}" android:pathData="{" ".join(commands)}" />'
    )
    xml = path.read_text().replace("</vector>", "\n".join(paths) + "\n</vector>")
    path.write_text(xml)


def set_version(root, platform, version):
    if platform == "ios":
        path = root / "src/ios/Senko.xcodeproj/project.pbxproj"
        pattern, replacement = (
            r"MARKETING_VERSION = [0-9.]+;",
            f"MARKETING_VERSION = {version};",
        )
    else:
        path = root / "src/android/app/build.gradle.kts"
        pattern, replacement = r'versionName = "[0-9.]+"', f'versionName = "{version}"'
    source = path.read_text()
    updated, count = re.subn(pattern, replacement, source)
    if not count:
        raise ValueError("Could not find marketing version")
    path.write_text(updated)


def prepare(root, platform):
    if os.environ.get("SENKO_RELEASE_BUILD") == "true":
        tag, version = verified_release(root)
        # Fresh release checkout must never accidentally contain a CI overlay.
        paths = icon_paths(root, platform)
        subprocess.run(
            [
                "git",
                "-C",
                str(root),
                "diff",
                "--exit-code",
                "HEAD",
                "--",
                *[str(p.relative_to(root)) for p in paths],
            ],
            check=True,
            stdout=subprocess.DEVNULL,
        )
        set_version(root, platform, version)
        subprocess.run(
            ["envman", "add", "--key", "APP_STORE_VERSION", "--value", version],
            check=True,
        )
        print(f"Release {tag}: original icons; store version {version}")
        return
    if os.environ.get("BITRISE_GIT_TAG"):
        raise ValueError("Tagged builds must use the release_store workflow")
    counter = os.environ.get("BITRISE_BUILD_NUMBER", "")
    if not re.fullmatch(r"[1-9][0-9]*", counter):
        raise ValueError("BITRISE_BUILD_NUMBER must be a positive integer")
    number = 1000 + int(counter)
    font = root / "src/android/app/src/main/res/font/manrope_bold.ttf"
    paths = icon_paths(root, platform)
    if not paths:
        raise ValueError("No launcher icons found")
    for path in paths:
        if path.suffix == ".xml":
            badge_vector(path, number)
        else:
            draw_badge(path, number, font)
    print(f"Numbered {len(paths)} {platform} icons with build {number}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", choices=["ios", "android"])
    args = parser.parse_args()
    prepare(Path(__file__).resolve().parents[2], args.platform)
