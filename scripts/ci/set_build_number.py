#!/usr/bin/env python3
"""Assign a store build number from this Bitrise project's monotonic counter."""

import os
from pathlib import Path
import re
import sys


def update(platform: str, root: Path, counter: str) -> int:
    if not re.fullmatch(r"[1-9][0-9]*", counter):
        raise ValueError("BITRISE_BUILD_NUMBER must be a positive integer")
    # Leave headroom above pre-CI local/store builds. Do not lower this offset
    # or reset the Bitrise counter once artifacts have been distributed.
    number = 1000 + int(counter)
    if number > 2_100_000_000:
        raise ValueError("Build number exceeds Google Play's versionCode limit")
    if platform == "ios":
        path = root / "src/ios/Senko.xcodeproj/project.pbxproj"
        pattern = r"CURRENT_PROJECT_VERSION = (\d+);"
        replacement = f"CURRENT_PROJECT_VERSION = {number};"
    elif platform == "android":
        path = root / "src/android/app/build.gradle.kts"
        pattern = r"versionCode = (\d+)"
        replacement = f"versionCode = {number}"
    else:
        raise ValueError("Expected ios or android")
    original = path.read_text()
    existing = [int(value) for value in re.findall(pattern, original)]
    if not existing:
        raise ValueError(f"No build numbers found in {path}")
    if number <= max(existing):
        raise ValueError("CI number must exceed source build numbers; advance the Bitrise counter")
    path.write_text(re.sub(pattern, replacement, original))
    return number


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: set_build_number.py ios|android")
    try:
        result = update(
            sys.argv[1], Path(__file__).resolve().parents[2],
            os.environ.get("BITRISE_BUILD_NUMBER", ""),
        )
    except ValueError as error:
        sys.exit(str(error))
    print(f"Assigned {sys.argv[1]} build number {result}")
