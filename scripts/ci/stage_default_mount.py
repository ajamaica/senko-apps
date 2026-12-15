#!/usr/bin/env python3
"""Stage platform and shared guest files into an Xcode-generated resource folder."""

import argparse
import os
import shutil
import tempfile
from pathlib import Path


def stage(platform: Path, shared: Path, destination: Path):
    for source in (platform, shared):
        if not source.is_dir():
            raise FileNotFoundError(source)
    destination.parent.mkdir(parents=True, exist_ok=True)
    # Finish the new payload before replacing the previous generated output.
    with tempfile.TemporaryDirectory(prefix=".default-mount-", dir=destination.parent) as tmp:
        payload = Path(tmp) / "payload"
        for source in (platform, shared):
            shutil.copytree(source, payload, dirs_exist_ok=True, symlinks=True,
                            ignore=shutil.ignore_patterns("__pycache__", "*.pyc", ".DS_Store"))
        if destination.exists():
            shutil.rmtree(destination)
        payload.replace(destination)
        # Xcode tracks the folder resource timestamp; copytree preserves old source metadata.
        os.utime(destination, None)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", type=Path)
    parser.add_argument("shared", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    stage(args.platform, args.shared, args.destination)
