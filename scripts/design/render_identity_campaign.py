#!/usr/bin/env python3
"""Render Senko's approved screenshot identity for every device and store locale.

uv run --with playwright --with pillow python scripts/design/render_identity_campaign.py
Apple hardware PNGs are separate local inputs; see campaign assets/README.md.
This renders local files only. It never uploads, changes source captures, or seeds devices.
"""

import argparse
import asyncio
import hashlib
import html
import json
import os
import platform
import shutil
import zipfile
from functools import cache
from pathlib import Path

from PIL import Image
from playwright.async_api import async_playwright

ROOT = Path(__file__).resolve().parents[2]
CAMPAIGN = ROOT / "docs/design/store-screenshots"
LAYOUTS = CAMPAIGN / "layouts"
DEVICES = json.loads((CAMPAIGN / "devices.json").read_text())
STORY = json.loads((CAMPAIGN / "story.json").read_text())
COPY = json.loads((CAMPAIGN / "localizations.json").read_text())
STORE_LOCALES = json.loads((ROOT / "fastlane/locales.json").read_text())
# Right-to-left languages mirror the composition; native captures stay unmirrored.
RTL = {"ar"}
DUO_FILES = [
    "01-home.png",
    "02-request.png",
    "03-research.png",
    "04-create.png",
    "05-itinerary.png",
    "06-reminder.png",
]


def local_url(path, start=LAYOUTS):
    return html.escape(os.path.relpath(path, start), quote=True)


@cache
def source_digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def svg(body, box="0 0 120 140"):
    return f'<svg viewBox="{box}" aria-hidden="true">{body}</svg>'


def artwork(kind):
    if kind == "files":
        return (
            '<div class="paper-tabs">'
            + "".join(
                f"<div>{svg(shape, '0 0 100 60')}<b>{title}</b></div>"
                for title, shape in [
                    (
                        "A thought.",
                        '<path d="M19 10h62v40H19zM30 21h40M30 30h33M30 39h22"/>',
                    ),
                    (
                        "A plan.",
                        '<path d="M19 10h62v40H19zM19 23h62M19 36h62M40 10v40M61 10v40"/>',
                    ),
                    (
                        "A possibility.",
                        '<rect x="20" y="7" width="60" height="45" rx="3"/><path d="m29 42 17-20 13 12 7-8 7 16"/>',
                    ),
                ]
            )
            + "</div>"
        )
    if kind == "thought":
        return (
            svg(
                '<path d="M18 17h85v63H60L37 99V80H18z"/><path d="M32 35h56M32 46h45M32 57h30"/>'
            )
            + '<div class="graphic-word">Ask.<br>Refine.<br>Go.</div>'
        )
    if kind == "orbit":
        return svg(
            '<circle cx="60" cy="60" r="43"/><ellipse cx="60" cy="60" rx="20" ry="43"/><path d="M17 60h86M25 36h70M25 84h70"/><path d="m76 98 12 26 5-12 13-4Z"/>'
        )
    if kind == "shapes":
        return (
            svg(
                '<rect x="13" y="10" width="83" height="95" rx="2"/><path d="m13 91 28-36 21 23 14-19 20 32"/><circle cx="70" cy="35" r="10"/><path d="M7 4h12v12H7zM90 4h12v12H90zM7 99h12v12H7zM90 99h12v12H90z"/>'
            )
            + '<div class="art-label">A little more<br>you.</div>'
        )
    if kind == "path":
        return (
            svg(
                '<circle cx="36" cy="18" r="7"/><path d="M36 25v32q0 25 27 25h10q27 0 27 27t-27 27H36q-24 0-24 25v25"/><circle cx="12" cy="194" r="7"/>',
                "0 0 120 220",
            )
            + '<div class="art-label">Your own<br>way there.</div>'
        )
    return (
        svg(
            '<rect x="18" y="12" width="82" height="88" rx="17"/><path d="m35 56 17 17 31-36"/><path d="M42 118h43M51 130h25"/>'
        )
        + '<div class="art-label">One less thing<br>on your mind.</div>'
    )


def translations(family):
    return {
        locale: language
        for language, locales in STORE_LOCALES[DEVICES[family]["store"]].items()
        for locale in locales
    }


def source_capture(family, language, index):
    device = DEVICES[family]
    base = ROOT / device["source"]
    candidate = base / language
    capture_locale = (
        language
        if candidate.is_dir()
        else ("en" if (base / "en").is_dir() else "en-US")
    )
    file = STORY["slides"][index]["capture"]
    if family.startswith("duo-") and capture_locale == "en-US":
        file = DUO_FILES[index]
    return base / capture_locale / file, capture_locale


def slide_captures(family, language, index):
    """Every capture of a scene. `captures` in the story applies to these families for now."""
    source, capture_locale = source_capture(family, language, index)
    names = STORY["slides"][index].get("captures") if capture_locale != "en-US" or family in ("iphone", "ipad") else None
    return [source.with_name(name) for name in names or [source.name]], capture_locale


def localized_art(kind, language):
    markup = artwork(kind)
    original, translated = COPY["en"]["art"], COPY[language]["art"]
    for before, after in zip(original, translated, strict=True):
        markup = markup.replace(
            html.escape(before).replace("/", "<br>"),
            html.escape(after).replace("/", "<br>"),
        )
    return markup


def geometry(family, slide):
    device = DEVICES[family]
    kind = device["kind"]
    left = slide["layout"] == "left"
    if kind == "phone":
        return {}, None
    if kind == "tablet-portrait":
        values = {
            "copy_x": 45,
            "copy_y": 110,
            "copy_width": 920,
            "heading_size": 110 if slide["layout"] == "hero" else 96,
            "device_x": 45 if left else 320,
            "device_y": 430,
            "device_width": 670,
            "panel_x": 75 if left else 255,
            "panel_y": 403,
            "panel_right": 35,
            "panel_bottom": 43,
            "art_x": 810 if left else 52,
            "art_y": 640,
            "art_width": 140 if left else 170,
        }
        limit = 400
    elif kind == "fold-portrait":
        values = {
            "copy_x": 35,
            "copy_y": 102,
            "copy_width": 599,
            "heading_size": 84 if slide["layout"] == "hero" else 71,
            "device_x": 34,
            "device_y": 432,
            "device_width": 601,
            "panel_x": 20,
            "panel_y": 393,
            "panel_right": 20,
            "panel_bottom": 55,
            "art_x": 40,
            "art_y": 350,
            "art_width": 100,
        }
        limit = 365
    elif kind == "compact-portrait":
        values = {
            "copy_x": 40,
            "copy_y": 100,
            "copy_width": 619,
            "heading_size": 91 if slide["layout"] == "hero" else 75,
            "device_x": 38 if left else 257,
            "device_y": 370,
            "device_width": 400,
            "panel_x": 55 if left else 215,
            "panel_y": 345,
            "panel_right": 25,
            "panel_bottom": 50,
            "art_x": 515 if left else 45,
            "art_y": 505,
            "art_width": 125,
        }
        limit = 337
    elif kind == "fold-landscape":
        values = {
            "copy_x": 35,
            "copy_y": 165,
            "copy_width": 310,
            "heading_size": 64 if slide["layout"] == "hero" else 54,
            "device_x": 385,
            "device_y": 142,
            "device_width": 540,
            "panel_x": 365,
            "panel_y": 118,
            "panel_right": 12,
            "panel_bottom": 95,
            "art_x": 48,
            "art_y": 440,
            "art_width": 90,
        }
        limit = 414
    elif kind == "compact-landscape":
        values = {
            "copy_x": 45,
            "copy_y": 170,
            "copy_width": 480,
            "heading_size": 83 if slide["layout"] == "hero" else 70,
            "device_x": 600,
            "device_y": 90,
            "device_width": 380,
            "panel_x": 575,
            "panel_y": 68,
            "panel_right": 18,
            "panel_bottom": 55,
            "art_x": 58,
            "art_y": 470,
            "art_width": 88,
        }
        limit = 440
    else:
        values = {
            "copy_x": 35,
            "copy_y": 130,
            "copy_width": 280,
            "heading_size": 59 if slide["layout"] == "hero" else 49,
            "device_x": 355,
            "device_y": 102,
            "device_width": 570,
            "panel_x": 335,
            "panel_y": 80,
            "panel_right": 17,
            "panel_bottom": 50,
            "art_x": 47,
            "art_y": 367,
            "art_width": 76,
            "caption_size": 16,
        }
        limit = 342
    return values, limit


def layout(family, locale, language, index, sources, target):
    device = DEVICES[family]
    slide = STORY["slides"][index] | COPY[language]["slides"][index]
    cw, ch = device["canvas"]
    values, copy_limit = geometry(family, slide)
    style = {"height": f"{ch}px", "board-width": f"{cw}px"} | {
        key.replace("_", "-"): f"{value}px" for key, value in values.items()
    }
    classes = ["artboard", family, device["kind"], slide["theme"], slide["layout"]]
    if device["kind"] != "phone":
        classes.append("expanded")
    if cw > ch:
        classes.append("landscape")
    if language != "en":
        classes.append("localized")
    if len(sources) > 1:
        classes += ["stack", f"stack-{len(sources)}"]
    frame_markup = ""
    if frame := device.get("frame"):
        classes.append("apple-frame")
        fw, fh = frame["size"]
        x, y, sw, sh = frame["screen"]
        style |= {
            "frame-ratio": f"{fw} / {fh}",
            "screen-x": f"{100 * x / fw}%",
            "screen-y": f"{100 * y / fh}%",
            "screen-width": f"{100 * sw / fw}%",
            "screen-radius-x": f"{100 * frame['radius'] / sw}%",
            "screen-radius-y": f"{100 * frame['radius'] / sh}%",
        }
        frame_markup = f'<img class="hardware-frame" src="{local_url(CAMPAIGN / "assets" / frame["file"], target.parent)}" alt="" aria-hidden="true">'
    heading = "".join(f"<span>{html.escape(line)}</span>" for line in slide["headline"])
    contours = "".join(
        f'<path d="M{-170 + i * 25} 30C760 120 120 350 900 630"/>' for i in range(6)
    )
    inline = ";".join(f"--{key}:{value}" for key, value in style.items())
    devices = "".join(
        f'<div class="device d{number}"><img class="capture" src="{local_url(source, target.parent)}" alt="Senko: {html.escape(device["name"])}">{frame_markup}</div>'
        for number, source in enumerate(sources, 1)
    )
    return f'''<!doctype html><html lang="{language}"{' dir="rtl"' if language in RTL else ''}><head><meta charset="utf-8"><title>{html.escape(" ".join(slide["headline"]))} · Senko</title><link rel="stylesheet" href="{local_url(LAYOUTS / "campaign.css", target.parent)}"></head><body>
<main class="{" ".join(classes)}" style="{inline}" data-copy-limit="{copy_limit or 350}">
<div class="brand"><img src="{local_url(ROOT / "src/website/site/mark.svg", target.parent)}" alt="">senko</div><div class="category">{html.escape(slide["label"])}</div>
<div class="copy"><h1>{heading}</h1><p class="caption">{html.escape(slide["caption"])}</p></div>
<div class="backdrop"></div><svg class="contours" viewBox="0 0 660 650" aria-hidden="true">{contours}</svg>
<div class="art" aria-hidden="true">{localized_art(slide["art"], language)}</div>
{devices}
<div class="note"><span>{html.escape(COPY[language]["tagline"])}</span><span>senko</span></div></main></body></html>'''


async def render_set(browser, family, locale, language, semaphore):
    async with semaphore:
        device = DEVICES[family]
        width, height = device["size"]
        cw, ch = device["canvas"]
        page = await browser.new_page(
            viewport={"width": cw, "height": ch},
            device_scale_factor=width / cw,
            reduced_motion="reduce",
        )
        output = CAMPAIGN / "exports" / family / locale
        layouts = LAYOUTS / family / locale
        output.mkdir(parents=True, exist_ok=True)
        layouts.mkdir(parents=True, exist_ok=True)
        records = []
        try:
            for index, slide in enumerate(STORY["slides"]):
                sources, capture_locale = slide_captures(family, language, index)
                source = sources[0]
                source_hash = source_digest(source)
                if family.startswith("duo-"):
                    capture_manifest = json.loads(
                        (
                            source.parent.parent.parent / "capture-manifest.json"
                        ).read_text()
                    )
                    if capture_locale == "en-US":
                        assert capture_manifest[source.stem]["sha256"] == source_hash, (
                            source
                        )
                for each in sources:
                    with Image.open(each) as capture:
                        natural = list(capture.size)
                    if frame := device.get("frame"):
                        assert (
                            abs(
                                natural[0] / natural[1]
                                - frame["screen"][2] / frame["screen"][3]
                            )
                            < 0.001
                        ), (family, each, natural)
                        assert (CAMPAIGN / "assets" / frame["file"]).exists()
                file = layouts / f"{slide['id']}.html"
                file.write_text(layout(family, locale, language, index, sources, file))
                await page.goto(file.as_uri())
                await page.evaluate("document.fonts.ready")
                await page.evaluate(
                    "Promise.all([...document.images].map(img => img.decode()))"
                )
                # Reflow translated headlines and captions within their reserved areas.
                fit = await page.evaluate("""() => {
                  const board=document.querySelector('.artboard'), copy=document.querySelector('.copy'), h=document.querySelector('h1'), caption=document.querySelector('.caption');
                  const limit=Number(board.dataset.copyLimit), start=parseFloat(getComputedStyle(h).fontSize);
                  let size=start;
                  const tooWide=()=>[...h.querySelectorAll('span')].some(span=>span.scrollWidth>span.clientWidth+1);
                  while((copy.getBoundingClientRect().bottom>limit||tooWide())&&size>start*.64){size--;h.style.fontSize=size+'px';}
                  let cs=parseFloat(getComputedStyle(caption).fontSize);
                  while(copy.getBoundingClientRect().bottom>limit&&cs>14){cs--;caption.style.fontSize=cs+'px';}
                  const b=el=>{const r=el.getBoundingClientRect();return{x:r.x,y:r.y,width:r.width,height:r.height,right:r.right,bottom:r.bottom}};
                  return {copy:b(copy),device:b(document.querySelector('.device')),devices:[...document.querySelectorAll('.device')].map(b),capture:b(document.querySelector('.capture')),headlineSize:size,captionSize:cs,copyLimit:limit,overflow:tooWide(),fontLoaded:document.fonts.check('500 79px Manrope')};
                }""")
                assert fit["fontLoaded"] and not fit["overflow"], (file, fit)
                assert fit["copy"]["bottom"] <= fit["copyLimit"] + 1, (file, fit)
                for b in [fit["copy"], *fit["devices"]]:
                    assert (
                        b["x"] >= 0
                        and b["y"] >= 0
                        and b["right"] <= cw + 1
                        and b["bottom"] <= ch - 40
                    ), (file, b)
                a = fit["copy"]
                for b in fit["devices"]:
                    assert (
                        a["bottom"] <= b["y"]
                        or a["right"] <= b["x"]
                        or b["right"] <= a["x"]
                    ), (
                        file,
                        "copy overlaps device",
                    )
                c = fit["capture"]
                assert abs(c["width"] / c["height"] - natural[0] / natural[1]) < 0.001
                file.write_text(await page.content())
                image = output / f"{slide['id']}.png"
                await page.screenshot(path=str(image))
                with Image.open(image) as png:
                    assert png.size == (width, height), (
                        image,
                        png.size,
                        device["size"],
                    )
                    if png.mode == "RGBA":
                        assert png.getextrema()[3] == (255, 255)
                assert image.stat().st_size < 8_000_000, image
                hardware = None
                if frame:
                    hardware = frame | {
                        "sha256": source_digest(CAMPAIGN / "assets" / frame["file"]),
                        "source": "https://developer.apple.com/design/resources/#product-bezels",
                    }
                records.append(
                    {
                        "platform": family,
                        "locale": locale,
                        "language": language,
                        "capture_locale": capture_locale,
                        "scene": slide["id"],
                        "file": str(image.relative_to(CAMPAIGN)),
                        "width": width,
                        "height": height,
                        "sha256": digest(image),
                        "source": str(source.relative_to(ROOT)),
                        "source_sha256": source_hash,
                        "sources": {
                            str(each.relative_to(ROOT)): source_digest(each)
                            for each in sources
                        },
                        "layout": str(file.relative_to(CAMPAIGN)),
                        "bounds": fit,
                        "hardware_frame": hardware,
                    }
                )
            # Keep the approved English phone links working.
            if locale == "en-US" and family in ("iphone", "android"):
                for record in records:
                    image = CAMPAIGN / record["file"]
                    shutil.copyfile(image, output.parent / image.name)
            return records
        finally:
            await page.close()


def package(records):
    downloads = CAMPAIGN / "downloads"
    downloads.mkdir(exist_ok=True)
    groups = {}
    for row in records:
        groups.setdefault((row["platform"], row["locale"]), []).append(row)
    for (family, locale), rows in groups.items():
        assert len(rows) == 6, (family, locale, len(rows))
        with zipfile.ZipFile(
            downloads / f"senko-{family}-{locale}.zip", "w", zipfile.ZIP_DEFLATED
        ) as archive:
            for row in sorted(rows, key=lambda item: item["scene"]):
                image = CAMPAIGN / row["file"]
                archive.write(image, image.name)
        if locale == "en-US" and family in ("iphone", "android"):
            shutil.copyfile(
                downloads / f"senko-{family}-{locale}.zip",
                CAMPAIGN / f"senko-{family}-creative-identity.zip",
            )
    with zipfile.ZipFile(
        downloads / "senko-all-devices-all-locales.zip", "w", zipfile.ZIP_DEFLATED
    ) as archive:
        for row in sorted(records, key=lambda item: item["file"]):
            archive.write(CAMPAIGN / row["file"], row["file"].removeprefix("exports/"))
        archive.write(CAMPAIGN / "manifest.json", "manifest.json")


def write_gallery(records):
    # The review UI is intentionally English; the selected artwork uses its locale.
    gallery_data = {"devices": DEVICES, "records": records, "copy": COPY}
    (CAMPAIGN / "gallery-data.json").write_text(
        json.dumps(gallery_data, ensure_ascii=False, separators=(",", ":"))
    )
    template = (CAMPAIGN / "gallery-template.html").read_text()
    (CAMPAIGN / "index.html").write_text(template)


async def render(families, locales, workers):
    jobs = [
        (family, locale, language)
        for family in families
        for locale, language in translations(family).items()
        if not locales or locale in locales
    ]
    assert jobs, "No matching platform/locale combinations"
    for family in families:
        if frame := DEVICES[family].get("frame"):
            assert (CAMPAIGN / "assets" / frame["file"]).exists(), (
                "Install the Apple hardware asset; see assets/README.md"
            )
    manifest = CAMPAIGN / "manifest.json"
    previous = json.loads(manifest.read_text())["exports"] if manifest.exists() else []
    selected = {(family, locale) for family, locale, _ in jobs}
    records = [
        row
        for row in previous
        if "locale" in row and (row["platform"], row["locale"]) not in selected
    ]
    async with async_playwright() as pw:
        executable = os.environ.get("CHROMIUM")
        if not executable and platform.system() == "Darwin":
            candidates = sorted(
                (Path.home() / "Library/Caches/ms-playwright").glob(
                    "chromium-*/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
                )
            )
            executable = str(candidates[-1]) if candidates else None
        browser = await pw.chromium.launch(headless=True, executable_path=executable)
        semaphore = asyncio.Semaphore(workers)

        async def run(family, locale, language):
            result = await render_set(browser, family, locale, language, semaphore)
            print(f"{family} / {locale}: 6 images verified", flush=True)
            return result

        try:
            results = await asyncio.gather(*(run(*job) for job in jobs))
            records += [row for group in results for row in group]
            rendered = {
                path for group in results for row in group for path in row["sources"]
            }
        finally:
            await browser.close()
    for path, expected in {
        path: digest_value
        for row in records
        for path, digest_value in (
            row.get("sources") or {row["source"]: row["source_sha256"]}
        ).items()
    }.items():
        # Captures are local; a preserved set rendered on another machine keeps its recorded hash.
        if not (ROOT / path).exists() and path not in rendered:
            continue
        assert digest(ROOT / path) == expected, f"Source capture changed: {path}"
    manifest.write_text(
        json.dumps(
            {
                "status": "approved direction; not uploaded",
                "source_captures_modified": False,
                "image_count": len(records),
                "exports": records,
            },
            ensure_ascii=False,
            indent=2,
        )
        + "\n"
    )
    package(records)
    write_gallery(records)
    print(
        f"Packaged {len(records)} images across {len({(r['platform'], r['locale']) for r in records})} device/locale sets.",
        flush=True,
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--platform", nargs="+", choices=[*DEVICES, "all"], default=["all"])
    parser.add_argument(
        "--locales",
        nargs="+",
        help="Render selected store locale codes; preserve others",
    )
    parser.add_argument("--workers", type=int, default=4)
    parser.add_argument(
        "--package-only",
        action="store_true",
        help="Rebuild downloads from existing PNGs without hardware assets or rendering",
    )
    args = parser.parse_args()
    if args.package_only:
        records = json.loads((CAMPAIGN / "manifest.json").read_text())["exports"]
        for record in records:
            assert digest(CAMPAIGN / record["file"]) == record["sha256"], record["file"]
        package(records)
        write_gallery(records)
        print(f"Packaged {len(records)} existing images.")
        raise SystemExit(0)
    assert 1 <= args.workers <= 6
    asyncio.run(
        render(
            list(DEVICES) if "all" in args.platform else args.platform,
            args.locales,
            args.workers,
        )
    )
