#!/usr/bin/env bash
# Puts the Alpine aarch64 minirootfs that the Android sandbox boots from into the
# app's assets. Gradle's validateRuntimeAssets refuses to package without it.
# Safe to rerun: an existing seed is left alone.
set -euo pipefail

alpine_version="3.21.3"
alpine_branch="v${alpine_version%.*}"
seed_url="https://dl-cdn.alpinelinux.org/alpine/${alpine_branch}/releases/aarch64/alpine-minirootfs-${alpine_version}-aarch64.tar.gz"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
assets_dir="$repo_root/src/android/app/src/main/assets"
seed="$assets_dir/alpine-minirootfs.tar.gz"

if [[ -f "$seed" ]]; then
  echo "Android sandbox seed already present: $seed"
  exit 0
fi

mkdir -p "$assets_dir"
echo "Downloading Alpine $alpine_version aarch64 minirootfs..."
if ! curl --fail --location --silent --show-error "$seed_url" -o "$seed"; then
  rm -f "$seed"
  echo "error: could not download $seed_url" >&2
  exit 1
fi
echo "Android sandbox seed written to $seed"
