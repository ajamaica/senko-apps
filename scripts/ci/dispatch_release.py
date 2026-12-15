#!/usr/bin/env python3
"""Dispatch both platform release builds at one immutable GitHub release commit."""

import json
import os
import re
import subprocess
import urllib.error
import urllib.request
from pathlib import Path

from release_context import release_version


def payload(tag, commit):
    release_version(tag)
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("Invalid release commit")
    return {
        "hook_info": {"type": "bitrise"},
        "build_params": {
            "branch": "main",
            "tag": tag,
            "commit_hash": commit,
            "workflow_id": "release_store",
            "environments": [
                {"key": "SENKO_RELEASE_COMMIT", "value": commit, "is_expand": False},
            ],
        },
    }


def main():
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    release = event["release"]
    if event.get("action") != "published" or release.get("draft"):
        raise ValueError("Only published GitHub releases can dispatch store builds")
    tag = release["tag_name"]
    release_version(tag)
    token = os.environ.get("BITRISE_API_TOKEN", "")
    apps = {
        platform: os.environ.get(f"BITRISE_{platform.upper()}_APP_SLUG", "")
        for platform in ("ios", "android")
    }
    if not token or not all(apps.values()):
        raise ValueError(
            "Set GitHub secret BITRISE_API_TOKEN and variables BITRISE_IOS_APP_SLUG / BITRISE_ANDROID_APP_SLUG"
        )
    if apps["ios"] == apps["android"] or any(
        not re.fullmatch(r"[a-zA-Z0-9-]+", slug) for slug in apps.values()
    ):
        raise ValueError("Provide two distinct valid Bitrise app IDs")
    subprocess.run(
        ["git", "fetch", "origin", f"refs/tags/{tag}:refs/tags/{tag}", "main"],
        check=True,
    )
    commit = subprocess.check_output(
        ["git", "rev-parse", f"refs/tags/{tag}^{{commit}}"], text=True
    ).strip()
    subprocess.run(
        ["git", "merge-base", "--is-ancestor", commit, "origin/main"], check=True
    )
    data = json.dumps(payload(tag, commit)).encode()
    # Dispatch independently: an Android API failure must not conceal a queued iOS build.
    failures = []
    for platform, slug in apps.items():
        request = urllib.request.Request(
            f"https://api.bitrise.io/v0.1/apps/{slug}/builds",
            data=data,
            headers={
                "Authorization": token,
                "Content-Type": "application/json",
                "Accept": "application/json",
            },
            method="POST",
        )
        try:
            # No automatic POST retry: an ambiguous timeout may have queued a build.
            with urllib.request.urlopen(request, timeout=45) as response:
                result = json.load(response)
            if result.get("status") != "ok":
                raise ValueError("Bitrise did not confirm build creation")
            url = result.get("build_url", "")
            print(f"Queued {platform} release {tag}: {url}")
            with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
                summary.write(f"- {platform}: {url}\n")
        except (urllib.error.URLError, ValueError, OSError):
            failures.append(platform)
            print(
                f"Could not confirm {platform} dispatch. Check Bitrise before retrying to avoid duplicate builds."
            )
    if failures:
        raise ValueError("Release dispatch needs attention: " + ", ".join(failures))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, subprocess.SubprocessError) as error:
        raise SystemExit(str(error)) from None
