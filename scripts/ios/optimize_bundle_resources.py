#!/usr/bin/env python3
"""Shrink large bundled resources inside the built iOS .app bundle.

Runs after Copy Bundle Resources:
1. Prunes SwiftMath_SwiftMath.bundle to only the default font (latinmodern-math)
   plus license notices (~6.2 MB saved).
2. Prunes unread fields from models-dev-api.json and LZMA-compresses five large
   text/JSON resources to .xz (~9.8 MB saved); the app's loaders transparently
   decompress via Foundation's NSData.decompressed(using: .lzma).
"""

import json
import lzma
import os
import shutil
import sys
from pathlib import Path

KEEP_SWIFTMATH = {
    "latinmodern-math.otf",
    "latinmodern-math.plist",
    "LICENSE",
    "OFL.txt",
    "GUST-FONT-LICENSE.txt",
}


def prune_swiftmath(bundle: Path) -> None:
    fonts_dir = bundle / "SwiftMath_SwiftMath.bundle" / "mathFonts.bundle"
    if not fonts_dir.is_dir():
        return
    for entry in fonts_dir.iterdir():
        if entry.name not in KEEP_SWIFTMATH:
            if entry.is_dir():
                shutil.rmtree(entry)
            else:
                entry.unlink()


def prune_models_dev(raw: bytes) -> bytes:
    """Keep only the fields ModelsDevCatalog decodes."""
    data = json.loads(raw)
    pruned = {}
    for pk, pv in data.items():
        if not isinstance(pv, dict):
            continue
        p_out = {"id": pv.get("id", pk)}
        if "name" in pv:
            p_out["name"] = pv["name"]
        if "api" in pv:
            p_out["api"] = pv["api"]
        if isinstance(pv.get("models"), dict):
            m_out = {}
            for mk, mv in pv["models"].items():
                if not isinstance(mv, dict):
                    continue
                row = {"id": mv.get("id", mk)}
                for k in ("name", "family", "reasoning", "release_date", "interleaved"):
                    if k in mv:
                        row[k] = mv[k]
                if isinstance(mv.get("modalities"), dict):
                    mod = {k: mv["modalities"][k] for k in ("input", "output") if k in mv["modalities"]}
                    if mod:
                        row["modalities"] = mod
                if isinstance(mv.get("limit"), dict):
                    lim = {k: mv["limit"][k] for k in ("context", "output") if k in mv["limit"]}
                    if lim:
                        row["limit"] = lim
                if isinstance(mv.get("cost"), dict):
                    cst = {k: mv["cost"][k] for k in ("input", "output") if k in mv["cost"]}
                    if cst:
                        row["cost"] = cst
                if "reasoning_options" in mv:
                    row["reasoning_options"] = mv["reasoning_options"]
                m_out[mk] = row
            p_out["models"] = m_out
        pruned[pk] = p_out
    return json.dumps(pruned, separators=(",", ":"), ensure_ascii=False).encode("utf-8")


def compress_resource(bundle: Path, filename: str, transform=None) -> None:
    src = bundle / filename
    if not src.is_file():
        return
    dst = bundle / (filename + ".xz")
    raw = src.read_bytes()
    if transform is not None:
        raw = transform(raw)
    compressed = lzma.compress(raw, format=lzma.FORMAT_XZ, preset=6)
    tmp = bundle / (filename + ".xz.tmp")
    tmp.write_bytes(compressed)
    os.replace(tmp, dst)
    src.unlink()


def main() -> int:
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} <app-resources-dir>", file=sys.stderr)
        return 2
    bundle = Path(sys.argv[1])
    if not bundle.is_dir():
        return 0
    prune_swiftmath(bundle)
    compress_resource(bundle, "models-dev-api.json", transform=prune_models_dev)
    compress_resource(bundle, "jieba.dict.utf8")
    compress_resource(bundle, "hmm_model.utf8")
    compress_resource(bundle, "cl100k_base.tiktoken")
    compress_resource(bundle, "senko-core-licenses.txt")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
