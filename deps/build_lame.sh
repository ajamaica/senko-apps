#!/usr/bin/env bash
# Builds a static arm64 libmp3lame for iOS or Mac Catalyst, which deps/build_ffmpeg.sh
# links into libavcodec for MP3 encoding. Run it before the FFmpeg build, for the same SDK.
#
#   bash deps/build_lame.sh          build (IOS_SDK_NAME=iphoneos|iphonesimulator|maccatalyst)
#   bash deps/build_lame.sh clean    remove the build output
#
# Output: deps/lame-build/lib/libmp3lame.a and deps/lame-build/include/lame/lame.h.
set -euo pipefail

LAME_VERSION=3.100
MIN_IOS=14.0
DEPS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DEPS/lame-$LAME_VERSION"
PREFIX="$DEPS/lame-build"
TARBALL_URL="https://downloads.sourceforge.net/project/lame/lame/$LAME_VERSION/lame-$LAME_VERSION.tar.gz"

say() { printf '[lame] %s\n' "$*"; }
die() { printf '[lame] error: %s\n' "$*" >&2; exit 1; }

# The source is tracked in git, so cleaning resets the tree instead of deleting it.
source_is_tracked() {
  git -C "$DEPS" ls-files --error-unmatch "lame-$LAME_VERSION/configure" >/dev/null 2>&1
}

unconfigure() {
  if [[ -f "$SRC/Makefile" ]]; then
    make -C "$SRC" distclean >/dev/null || true
  fi
  # distclean also deletes generated files that are committed (lame.spec), so put
  # back any tracked file it removed.
  if source_is_tracked; then
    local removed=()
    while IFS= read -r -d '' path; do
      removed+=("$path")
    done < <(git -C "$DEPS" ls-files -z --deleted -- "lame-$LAME_VERSION")
    if ((${#removed[@]})); then
      git -C "$DEPS" checkout -- "${removed[@]}"
    fi
  fi
}

if [[ "${1:-}" == clean ]]; then
  rm -rf "$PREFIX"
  if [[ -d "$SRC" ]]; then
    if source_is_tracked; then
      unconfigure
    else
      rm -rf "$SRC"
    fi
  fi
  say "cleaned"
  exit 0
fi
[[ $# -eq 0 ]] || die "usage: $0 [clean]"

SDK="${IOS_SDK_NAME:-iphoneos}"
case "$SDK" in
  iphoneos)
    XC_SDK=iphoneos
    MIN_FLAG="-miphoneos-version-min=$MIN_IOS"
    ;;
  iphonesimulator)
    XC_SDK=iphonesimulator
    MIN_FLAG="-mios-simulator-version-min=$MIN_IOS"
    ;;
  maccatalyst)
    XC_SDK=macosx
    MIN_FLAG="-target arm64-apple-ios${MIN_IOS}-macabi"
    ;;
  *) die "IOS_SDK_NAME must be iphoneos, iphonesimulator, or maccatalyst, not '$SDK'" ;;
esac

if [[ ! -d "$SRC" ]]; then
  say "fetching LAME $LAME_VERSION source"
  tarball="$(mktemp "$DEPS/lame-XXXXXX.tar.gz")"
  trap 'rm -f "$tarball"' EXIT
  curl --fail --location --silent --show-error "$TARBALL_URL" -o "$tarball"
  tar -xzf "$tarball" -C "$DEPS"
  [[ -d "$SRC" ]] || die "the tarball did not contain lame-$LAME_VERSION/"
fi

# Use Apple's toolchain even when Homebrew's llvm is first on PATH. LAME 3.100's
# decoder sources call functions they never declare, which current clang rejects
# unless that error is turned back into a warning (see CFLAGS below).
SYSROOT="$(xcrun --sdk "$XC_SDK" --show-sdk-path)"
CC="$(xcrun --sdk "$XC_SDK" -f clang)"
if [[ "$SDK" == maccatalyst ]]; then
  ARCH_FLAGS="$MIN_FLAG -isysroot $SYSROOT"
else
  ARCH_FLAGS="-arch arm64 -isysroot $SYSROOT $MIN_FLAG"
fi

say "building for $SDK (arm64, iOS $MIN_IOS+)"
cd "$SRC"
unconfigure
./configure \
  --host=aarch64-apple-darwin \
  --prefix="$PREFIX" \
  --enable-static \
  --disable-shared \
  --with-pic \
  --disable-frontend \
  --disable-decoder \
  --disable-gtktest \
  CC="$CC" \
  CFLAGS="$ARCH_FLAGS -Os -fPIC -Wno-error=implicit-function-declaration" \
  LDFLAGS="$ARCH_FLAGS" \
  AR="$(xcrun --sdk "$XC_SDK" -f ar)" \
  RANLIB="$(xcrun --sdk "$XC_SDK" -f ranlib)" \
  NM="$(xcrun --sdk "$XC_SDK" -f nm)" \
  >/dev/null
# The tracked tree carries object files that may come from another SDK.
make clean >/dev/null
make -j"$(sysctl -n hw.ncpu)" >/dev/null
rm -rf "$PREFIX"
make install >/dev/null

ARCHIVE="$PREFIX/lib/libmp3lame.a"
[[ -f "$ARCHIVE" ]] || die "build finished without $ARCHIVE"
[[ -f "$PREFIX/include/lame/lame.h" ]] || die "build finished without lame/lame.h"
say "done: $ARCHIVE ($SDK)"
