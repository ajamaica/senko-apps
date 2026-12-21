#!/usr/bin/env python3
"""Prepare PhotoCraft's pinned Rust compiler in an ignored, repo-owned directory."""
import argparse
import hashlib
import os
from pathlib import Path
import platform
import subprocess
import urllib.request

RUST_VERSION = "1.95.0"
RUSTUP_VERSION = "1.29.1"
# Published checksums for these exact rustup-init releases on static.rust-lang.org.
BOOTSTRAPS = {
    ("Darwin", "arm64"): ("aarch64-apple-darwin", "ec1b9233e7f72990ecd8e62063fa7f6c3dfc2bec8e97f88bff165f9100ac696a"),
    ("Linux", "x86_64"): ("x86_64-unknown-linux-gnu", "dda7234360b7f578ca8b0ddcb80145646fa61a67c1720a5abc7051b35c9fcb71"),
}
TARGETS = ["aarch64-apple-ios", "aarch64-apple-ios-sim", "aarch64-apple-ios-macabi", "aarch64-linux-android"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", choices=TARGETS)
    parser.add_argument("--root", type=Path)
    args = parser.parse_args()
    root = (args.root or Path(__file__).resolve().parents[2] / "build/photocraft-rust").resolve()
    host = BOOTSTRAPS.get((platform.system(), platform.machine()))
    if host is None:
        parser.error("Images builds require Apple Silicon macOS or x86_64 Linux.")
    root.mkdir(parents=True, exist_ok=True)
    env = os.environ.copy()
    env.update(CARGO_HOME=str(root / "cargo"), RUSTUP_HOME=str(root / "rustup"),
               RUSTUP_TOOLCHAIN=RUST_VERSION, RUSTUP_INIT_SKIP_PATH_CHECK="yes")
    rustup = root / "cargo/bin/rustup"
    if not rustup.is_file():
        triple, checksum = host
        url = f"https://static.rust-lang.org/rustup/archive/{RUSTUP_VERSION}/{triple}/rustup-init"
        with urllib.request.urlopen(url, timeout=120) as response:
            data = response.read()
        if hashlib.sha256(data).hexdigest() != checksum:
            raise SystemExit("Pinned rustup download checksum mismatch.")
        bootstrap = root / "rustup-init"
        bootstrap.write_bytes(data)
        bootstrap.chmod(0o700)
        try:
            subprocess.run([str(bootstrap), "-y", "--no-modify-path", "--profile", "minimal",
                            "--default-toolchain", "none"], env=env, check=True)
        finally:
            bootstrap.unlink(missing_ok=True)
    subprocess.run([str(rustup), "toolchain", "install", RUST_VERSION, "--profile", "minimal",
                    "--component", "rustfmt,clippy", "--target", args.target, "--no-self-update"],
                   env=env, check=True)
    subprocess.run([str(root / "cargo/bin/rustc"), "--version"], env=env, check=True)
    print(f"Images Rust {RUST_VERSION} ready for {args.target}: {root}")


if __name__ == "__main__":
    main()
