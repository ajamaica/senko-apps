#!/usr/bin/env python3
"""Verify release identity before changing store versions or publishing source."""

import os
import re
import subprocess
from pathlib import Path

TAG_PATTERN = r"v?(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:\.(0|[1-9][0-9]*))?"


def release_version(tag):
    if not re.fullmatch(TAG_PATTERN, tag):
        raise ValueError("Release tag must be a version such as v1.5 or v1.5.1")
    return tag.removeprefix("v")


def verified_release(root, env=None):
    env = os.environ if env is None else env
    if env.get("SENKO_RELEASE_BUILD") != "true" or env.get("BITRISE_PULL_REQUEST"):
        raise ValueError(
            "Source and release metadata publication require a release build, never a PR"
        )
    tag = env.get("BITRISE_GIT_TAG", "")
    version = release_version(tag)

    def git(*args):
        return subprocess.check_output(
            ["git", "-C", str(root), *args], text=True
        ).strip()

    if git("rev-parse", "--is-shallow-repository") == "true":
        subprocess.run(
            ["git", "-C", str(root), "fetch", "--unshallow", "origin"], check=True
        )
    subprocess.run(
        [
            "git",
            "-C",
            str(root),
            "fetch",
            "origin",
            f"refs/tags/{tag}:refs/tags/{tag}",
            "main",
        ],
        check=True,
    )
    head = git("rev-parse", "HEAD")
    if git("rev-parse", f"refs/tags/{tag}^{{commit}}") != head:
        raise ValueError("Release tag does not identify the checked-out commit")
    expected = env.get("SENKO_RELEASE_COMMIT", "")
    if expected and expected != head:
        raise ValueError("Release checkout differs from the GitHub release commit")
    if subprocess.run(
        ["git", "-C", str(root), "merge-base", "--is-ancestor", head, "origin/main"],
        check=False,
    ).returncode:
        raise ValueError("Release commit must be part of main")
    return tag, version


if __name__ == "__main__":
    try:
        tag, version = verified_release(Path(__file__).resolve().parents[2])
        print(f"Verified release {tag} (store version {version})")
    except (ValueError, subprocess.SubprocessError) as error:
        raise SystemExit(str(error)) from None
