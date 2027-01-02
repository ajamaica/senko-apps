#!/usr/bin/env python3
"""Content-addressed cache keys for Senko's native mobile dependencies.

Used by Bitrise workflows (restore-cache@3 / save-cache@1) and the local/CI
senko-core build scripts so precompiled archives, FFmpeg frameworks, and the
Alpine seed are reused whenever their exact inputs have not changed.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import platform as py_platform
import re
import subprocess
import sys
from pathlib import Path

SCHEMA_VERSION = "v1"
DEFAULT_IOS_DEPLOYMENT_TARGET = "27.0"
DEFAULT_ANDROID_NDK_VERSION = "28.0.12433566"
DEFAULT_ANDROID_CPPFLAGS = "-D__ANDROID_UNAVAILABLE_SYMBOLS_ARE_WEAK__"

IOS_FFMPEG_FRAMEWORKS = (
    "FFmpeg",
    "libavutil",
    "libswresample",
    "libswscale",
    "libavcodec",
    "libavformat",
    "libavfilter",
)


def repo_root(override: str | None = None) -> Path:
    if override:
        return Path(override).resolve()
    return Path(__file__).resolve().parents[2]


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _hash_paths(root: Path, rel_paths: list[str]) -> str:
    h = hashlib.sha256()
    for rel in sorted(rel_paths):
        path = root / rel
        if not path.is_file():
            continue
        h.update(rel.encode("utf-8"))
        h.update(b"\0")
        h.update(_sha256_file(path).encode("ascii"))
        h.update(b"\n")
    return h.hexdigest()


def _git_ls_files(repo: Path, subpath: str) -> list[str] | None:
    # Avoid inheriting iOS SDKROOT or custom DEVELOPER_DIR into macOS's xcrun git shim.
    git_env = {k: v for k, v in os.environ.items() if k not in ("DEVELOPER_DIR", "SDKROOT")}
    try:
        proc = subprocess.run(
            ["git", "-C", str(repo), "ls-files", "-co", "--exclude-standard", "-z", "--", subpath],
            capture_output=True,
            check=True,
            env=git_env,
        )
    except (OSError, subprocess.CalledProcessError):
        return None
    raw = [p.decode("utf-8", errors="surrogateescape") for p in proc.stdout.split(b"\0") if p]
    return sorted(raw)


def hash_core_sources(root: Path) -> str | None:
    """Hash all tracked and untracked (non-ignored) files under src/shared/core."""
    shared = root / "src/shared"
    if not (shared / "core/Cargo.toml").is_file():
        return None
    # src/shared is normally a git submodule; query it directly so git lists its files.
    files = _git_ls_files(shared, "core")
    base = shared
    if not files:
        files = _git_ls_files(root, "src/shared/core")
        base = root
    if not files:
        return None
    return _hash_paths(base, files)


def parse_rust_toolchain(root: Path, env: dict[str, str]) -> str:
    if env.get("RUSTUP_TOOLCHAIN"):
        return env["RUSTUP_TOOLCHAIN"]
    env_sh = root / "src/shared/core/scripts/env.sh"
    if env_sh.is_file():
        match = re.search(r"export RUSTUP_TOOLCHAIN=([^\s#]+)", env_sh.read_text(encoding="utf-8"))
        if match:
            return match.group(1).strip("'\"")
    return "1.95.0"


def _default_developer_dir(env: dict[str, str]) -> str:
    if env.get("DEVELOPER_DIR"):
        return env["DEVELOPER_DIR"]
    try:
        return subprocess.check_output(["xcode-select", "-p"], text=True).strip()
    except (OSError, subprocess.CalledProcessError):
        return ""


def _xcode_version_digest(developer_dir: str) -> str:
    if not developer_dir:
        return ""
    plist = Path(developer_dir).parent / "version.plist"
    if plist.is_file():
        return _sha256_file(plist)
    return developer_dir


def _ios_sdk_version(sdk: str, env: dict[str, str]) -> str:
    try:
        return subprocess.check_output(
            ["xcrun", "--sdk", sdk, "--show-sdk-version"],
            text=True,
            env=env,
        ).strip()
    except (OSError, subprocess.CalledProcessError):
        return ""


def _default_host_tag() -> str:
    system = py_platform.system()
    if system == "Darwin":
        return "darwin-x86_64"
    if system == "Linux":
        return "linux-x86_64"
    return f"{system.lower()}-{py_platform.machine().lower()}"


def _host_skill_target() -> str:
    return f"host-{py_platform.system().lower()}-{py_platform.machine().lower()}"


def core_key(
    root: Path,
    *,
    platform: str,
    target: str,
    profile: str,
    env: dict[str, str] | None = None,
    deployment_target: str | None = None,
    developer_dir: str | None = None,
    ndk_version: str | None = None,
    host_tag: str | None = None,
    cppflags: str | None = None,
) -> str | None:
    """Compute a deterministic prebuilt archive key, or None if core sources are unavailable."""
    env = dict(os.environ if env is None else env)
    sources_digest = hash_core_sources(root)
    if not sources_digest:
        return None

    common_scripts = [
        "deps/prepare_gridcraft_patched.sh",
        "deps/prepare_wordcraft_patched.sh",
        "deps/prepare_patched_upstream.sh",
        "scripts/ci/native_cache.py",
    ]
    facts: list[str] = [
        f"schema={SCHEMA_VERSION}",
        f"platform={platform}",
        f"target={target}",
        f"profile={profile}",
        f"sources={sources_digest}",
        f"toolchain={parse_rust_toolchain(root, env)}",
        f"rustflags={env.get('RUSTFLAGS', '')}",
        f"cargo_encoded_rustflags={env.get('CARGO_ENCODED_RUSTFLAGS', '')}",
    ]
    for k in sorted(k for k in env if k.startswith("CARGO_PROFILE_")):
        facts.append(f"env:{k}={env[k]}")

    if platform == "ios":
        dep_target = deployment_target or env.get("IPHONEOS_DEPLOYMENT_TARGET") or DEFAULT_IOS_DEPLOYMENT_TARGET
        dev_dir = developer_dir if developer_dir is not None else _default_developer_dir(env)
        facts.append(f"deployment_target={dep_target}")
        facts.append(f"xcode={_xcode_version_digest(dev_dir)}")
        scripts = common_scripts + ["deps/build_senko_core_ios.sh"]
    elif platform == "android":
        facts.append(f"ndk={ndk_version or DEFAULT_ANDROID_NDK_VERSION}")
        facts.append(f"host_tag={host_tag or _default_host_tag()}")
        facts.append(f"cppflags={DEFAULT_ANDROID_CPPFLAGS if cppflags is None else cppflags}")
        scripts = common_scripts + ["deps/build_senko_core_android.sh"]
    elif platform == "host-skill":
        facts.append("features=skill-archive,model-options,terminal")
        scripts = common_scripts + ["deps/build_skill_archive_host.sh"]
    else:
        raise ValueError(f"Unsupported platform: {platform}")

    facts.append(f"scripts={_hash_paths(root, scripts)}")
    digest = hashlib.sha256("\n".join(facts).encode("utf-8")).hexdigest()[:20]
    return f"{target}-{profile}-{digest}"


def ios_ffmpeg_key(
    root: Path,
    *,
    sdk: str,
    sdk_version: str | None = None,
    env: dict[str, str] | None = None,
) -> str:
    env = dict(os.environ if env is None else env)
    version = sdk_version if sdk_version is not None else _ios_sdk_version(sdk, env)
    patch_dir = root / "deps/ffmpeg-patch"
    rel_files = ["deps/build_lame.sh", "deps/build_ffmpeg.sh", "scripts/ci/native_cache.py"]
    if patch_dir.is_dir():
        for p in sorted(patch_dir.rglob("*")):
            if p.is_file():
                rel_files.append(p.relative_to(root).as_posix())
    payload = "\n".join(
        [
            f"schema={SCHEMA_VERSION}",
            f"sdk={sdk}",
            f"sdk_version={version}",
            f"files={_hash_paths(root, rel_files)}",
        ]
    )
    digest = hashlib.sha256(payload.encode("utf-8")).hexdigest()[:16]
    return f"ios-ffmpeg-{SCHEMA_VERSION}-{sdk}-{digest}"


def ios_seed_key(root: Path) -> str:
    rel_files = [
        "deps/prepare_alpine_rootfs.sh",
        "deps/prepare_runtime_seed.py",
        "scripts/ci/native_cache.py",
    ]
    payload = "\n".join([f"schema={SCHEMA_VERSION}", f"files={_hash_paths(root, rel_files)}"])
    digest = hashlib.sha256(payload.encode("utf-8")).hexdigest()[:16]
    return f"ios-seed-{SCHEMA_VERSION}-{digest}"


def bitrise_env_vars(
    root: Path,
    *,
    platform: str,
    mode: str,
    env: dict[str, str] | None = None,
    sdk_version: str | None = None,
    developer_dir: str | None = None,
    host_tag: str | None = None,
    host_skill_target: str | None = None,
) -> dict[str, str]:
    env = dict(os.environ if env is None else env)
    out: dict[str, str] = {"SENKO_CORE_PREBUILT_CI": "1"}
    if platform == "ios":
        if mode == "simulator":
            sdk, target, profile = "iphonesimulator", "aarch64-apple-ios-sim", "fast"
        elif mode == "device":
            sdk, target, profile = "iphoneos", "aarch64-apple-ios", "release"
        else:
            raise ValueError(f"Unsupported iOS mode: {mode}")
        ckey = core_key(
            root,
            platform="ios",
            target=target,
            profile=profile,
            env=env,
            deployment_target=DEFAULT_IOS_DEPLOYMENT_TARGET,
            developer_dir=developer_dir,
        )
        if not ckey:
            raise RuntimeError("Could not compute iOS senko-core cache key (missing src/shared/core?)")
        out["SENKO_CACHE_IOS_FFMPEG_KEY"] = ios_ffmpeg_key(root, sdk=sdk, sdk_version=sdk_version, env=env)
        out["SENKO_CACHE_IOS_SEED_KEY"] = ios_seed_key(root)
        out["SENKO_CACHE_IOS_CORE_KEY"] = f"ios-core-{SCHEMA_VERSION}-{ckey}"
        out["SENKO_CACHE_IOS_CORE_SUBDIR"] = ckey
    elif platform == "android":
        if mode not in ("debug", "release"):
            raise ValueError(f"Unsupported Android mode: {mode}")
        fast_key = core_key(
            root,
            platform="android",
            target="aarch64-linux-android",
            profile="fast",
            env=env,
            ndk_version=DEFAULT_ANDROID_NDK_VERSION,
            host_tag=host_tag,
            cppflags=DEFAULT_ANDROID_CPPFLAGS,
        )
        skill_target = host_skill_target or _host_skill_target()
        host_key = core_key(
            root,
            platform="host-skill",
            target=skill_target,
            profile="dev",
            env=env,
        )
        if not fast_key or not host_key:
            raise RuntimeError("Could not compute Android senko-core cache keys (missing src/shared/core?)")
        combined_debug = hashlib.sha256(f"{fast_key}\n{host_key}".encode()).hexdigest()[:20]
        out["SENKO_CACHE_ANDROID_CORE_FAST_SUBDIR"] = fast_key
        out["SENKO_CACHE_ANDROID_HOST_SKILL_SUBDIR"] = host_key
        out["SENKO_CACHE_ANDROID_CORE_DEBUG_KEY"] = f"android-core-debug-{SCHEMA_VERSION}-{combined_debug}"
        if mode == "release":
            rel_key = core_key(
                root,
                platform="android",
                target="aarch64-linux-android",
                profile="release",
                env=env,
                ndk_version=DEFAULT_ANDROID_NDK_VERSION,
                host_tag=host_tag,
                cppflags=DEFAULT_ANDROID_CPPFLAGS,
            )
            if not rel_key:
                raise RuntimeError("Could not compute Android release senko-core cache key")
            out["SENKO_CACHE_ANDROID_CORE_RELEASE_SUBDIR"] = rel_key
            out["SENKO_CACHE_ANDROID_CORE_RELEASE_KEY"] = f"android-core-release-{SCHEMA_VERSION}-{rel_key}"
    else:
        raise ValueError(f"Unsupported platform: {platform}")
    return out


def _export_envman(values: dict[str, str]) -> None:
    for key, value in values.items():
        subprocess.run(["envman", "add", "--key", key, "--value", value], check=True)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", help="Repository root override")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_core = sub.add_parser("core-key", help="Print content-addressed senko-core prebuilt key")
    p_core.add_argument("--platform", choices=("ios", "android", "host-skill"), required=True)
    p_core.add_argument("--target", required=True)
    p_core.add_argument("--profile", required=True)
    p_core.add_argument("--deployment-target")
    p_core.add_argument("--developer-dir")
    p_core.add_argument("--ndk-version")
    p_core.add_argument("--host-tag")
    p_core.add_argument("--cppflags")

    p_ff = sub.add_parser("ios-ffmpeg-key", help="Print iOS FFmpeg frameworks cache key")
    p_ff.add_argument("--sdk", choices=("iphoneos", "iphonesimulator"), required=True)
    p_ff.add_argument("--sdk-version")

    sub.add_parser("ios-seed-key", help="Print iOS Alpine rootfs seed cache key")

    p_br = sub.add_parser("bitrise-env", help="Compute Bitrise cache keys and export via envman")
    p_br.add_argument("--platform", choices=("ios", "android"), required=True)
    p_br.add_argument("--mode", choices=("simulator", "device", "debug", "release"), required=True)
    p_br.add_argument("--print", dest="print_only", action="store_true", help="Print KEY=VALUE instead of calling envman")

    args = parser.parse_args(argv)
    root = repo_root(args.root)

    if args.cmd == "core-key":
        key = core_key(
            root,
            platform=args.platform,
            target=args.target,
            profile=args.profile,
            deployment_target=args.deployment_target,
            developer_dir=args.developer_dir,
            ndk_version=args.ndk_version,
            host_tag=args.host_tag,
            cppflags=args.cppflags,
        )
        if key:
            print(key)
        return 0

    if args.cmd == "ios-ffmpeg-key":
        print(ios_ffmpeg_key(root, sdk=args.sdk, sdk_version=args.sdk_version))
        return 0

    if args.cmd == "ios-seed-key":
        print(ios_seed_key(root))
        return 0

    if args.cmd == "bitrise-env":
        values = bitrise_env_vars(root, platform=args.platform, mode=args.mode)
        if args.print_only:
            for k, v in values.items():
                print(f"{k}={v}")
        else:
            _export_envman(values)
            for k, v in values.items():
                print(f"[native-cache] {k}={v}")
        return 0

    return 2


if __name__ == "__main__":
    sys.exit(main())
