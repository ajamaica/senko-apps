#!/usr/bin/env bash
# Builds FFmpeg 6.1.2 for iOS (arm64) as the frameworks the app embeds:
#   deps/frameworks/lib{avcodec,avformat,avutil,avfilter,swresample,swscale}.framework
#   deps/frameworks/FFmpeg.framework   umbrella: the in-process `ffmpeg` command
#                                      (fftools) plus re-exports of the six libraries
#
#   bash deps/build_ffmpeg.sh          build (IOS_SDK_NAME=iphoneos|iphonesimulator)
#   bash deps/build_ffmpeg.sh clean    remove the output and restore the source tree
#
# Run deps/build_lame.sh first for the same SDK, or MP3 encoding is left out.
# Licensing: the result must stay LGPL, so never add --enable-gpl or --enable-nonfree.
set -euo pipefail

FFMPEG_VERSION=6.1.2
MIN_IOS=14.0
DEPS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DEPS/ffmpeg-$FFMPEG_VERSION"
PATCHES="$DEPS/ffmpeg-patch"
REDIRECT_HEADER="$PATCHES/fftools_stdio_redirect.h"
REDIRECT_SOURCE="$PATCHES/fftools_stdio_redirect.c"
BUILD="$DEPS/build/ffmpeg"
PREFIX="$BUILD/install"
FRAMEWORKS="$DEPS/frameworks"
LAME="$DEPS/lame-build"
TARBALL_URL="https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz"

LIBRARIES=(avutil swresample swscale avcodec avformat avfilter)
# The fftools translation units the `ffmpeg` command is made of.
FFTOOLS=(ffmpeg ffmpeg_dec ffmpeg_demux ffmpeg_enc ffmpeg_filter ffmpeg_hw ffmpeg_mux
         ffmpeg_mux_init ffmpeg_opt objpool sync_queue thread_queue cmdutils opt_common)
ENTRY_ORIGINAL='int main(int argc, char **argv)'
ENTRY_RENAMED='int ffmpeg_main(int argc, char **argv)'

say() { printf '[ffmpeg] %s\n' "$*"; }
warn() { printf '[ffmpeg] warning: %s\n' "$*" >&2; }
die() { printf '[ffmpeg] error: %s\n' "$*" >&2; exit 1; }

patch_is_applied() { patch -d "$SRC" -p1 -R --dry-run -f -s <"$1" >/dev/null 2>&1; }
patch_applies() { patch -d "$SRC" -p1 --dry-run -f -s <"$1" >/dev/null 2>&1; }

remove_frameworks() {
  local name
  for name in "${LIBRARIES[@]}"; do
    rm -rf "$FRAMEWORKS/lib$name.framework"
  done
  rm -rf "$FRAMEWORKS/FFmpeg.framework"
}

clean() {
  rm -rf "$BUILD"
  rmdir "$DEPS/build" 2>/dev/null || true
  remove_frameworks
  rmdir "$FRAMEWORKS" 2>/dev/null || true
  if [[ -d "$SRC" ]]; then
    if [[ -f "$SRC/ffbuild/config.mak" ]]; then
      make -C "$SRC" distclean >/dev/null 2>&1 || true
    fi
    local entry="$SRC/fftools/ffmpeg.c"
    if [[ -f "$entry" ]] && grep -qxF "$ENTRY_RENAMED" "$entry"; then
      sed -i '' "s/^int ffmpeg_main(int argc, char \*\*argv)\$/$ENTRY_ORIGINAL/" "$entry"
    fi
    local patches=() index
    shopt -s nullglob
    patches=("$PATCHES"/*.patch)
    shopt -u nullglob
    for ((index = ${#patches[@]} - 1; index >= 0; index--)); do
      if patch_is_applied "${patches[index]}"; then
        patch -d "$SRC" -p1 -R -f -s <"${patches[index]}" >/dev/null
        say "reverted $(basename "${patches[index]}")"
      fi
    done
  fi
  say "cleaned"
}

if [[ "${1:-}" == clean ]]; then
  clean
  exit 0
fi
[[ $# -eq 0 ]] || die "usage: $0 [clean]"

SDK="${IOS_SDK_NAME:-iphoneos}"
case "$SDK" in
  iphoneos) MIN_FLAG="-miphoneos-version-min=$MIN_IOS"; PLATFORM=iPhoneOS ;;
  iphonesimulator) MIN_FLAG="-mios-simulator-version-min=$MIN_IOS"; PLATFORM=iPhoneSimulator ;;
  *) die "IOS_SDK_NAME must be iphoneos or iphonesimulator, not '$SDK'" ;;
esac

# Apple's toolchain, even when Homebrew's llvm is first on PATH.
tool() { xcrun --sdk "$SDK" -f "$1"; }
SYSROOT="$(xcrun --sdk "$SDK" --show-sdk-path)"
CC="$(tool clang)"
AR="$(tool ar)"
RANLIB="$(tool ranlib)"
NM="$(tool nm)"
STRIP="$(tool strip)"
INSTALL_NAME_TOOL="$(tool install_name_tool)"
OTOOL="$(tool otool)"
ARCH=(-arch arm64 -isysroot "$SYSROOT" "$MIN_FLAG")
# configure takes the same flags as one string.
ARCH_FLAGS="${ARCH[*]}"
JOBS="$(sysctl -n hw.ncpu)"

# --- source -----------------------------------------------------------------
if [[ ! -d "$SRC" ]]; then
  say "fetching FFmpeg $FFMPEG_VERSION"
  tarball="$(mktemp "$DEPS/ffmpeg-XXXXXX.tar.xz")"
  trap 'rm -f "$tarball"' EXIT
  curl --fail --location --silent --show-error "$TARBALL_URL" -o "$tarball"
  tar -xJf "$tarball" -C "$DEPS"
  [[ -d "$SRC" ]] || die "the tarball did not contain ffmpeg-$FFMPEG_VERSION/"
fi
[[ -f "$REDIRECT_HEADER" && -f "$REDIRECT_SOURCE" ]] || die "missing $PATCHES/fftools_stdio_redirect.{c,h}"

shopt -s nullglob
for patch_file in "$PATCHES"/*.patch; do
  name="$(basename "$patch_file")"
  if patch_is_applied "$patch_file"; then
    say "patch $name already applied"
  elif patch_applies "$patch_file"; then
    patch -d "$SRC" -p1 -f -s <"$patch_file" >/dev/null
    say "applied $name"
  else
    die "$name does not apply cleanly to ffmpeg-$FFMPEG_VERSION"
  fi
done
shopt -u nullglob

# The app calls the command's entry point, so it cannot stay `main`.
ENTRY_FILE="$SRC/fftools/ffmpeg.c"
if ! grep -qxF "$ENTRY_RENAMED" "$ENTRY_FILE"; then
  sed -i '' "s/^int main(int argc, char \*\*argv)\$/$ENTRY_RENAMED/" "$ENTRY_FILE"
  grep -qxF "$ENTRY_RENAMED" "$ENTRY_FILE" || die "could not rename main() in fftools/ffmpeg.c"
fi

# --- configure and build the libraries ---------------------------------------
EXTRA_CFLAGS="$ARCH_FLAGS -fPIC -DCONFIG_FFMPEG_MAIN=1"
# configure enables iconv by name but does not add the library to the link line.
EXTRA_LDFLAGS="$ARCH_FLAGS -liconv"
MP3_FLAGS=()
if [[ -f "$LAME/lib/libmp3lame.a" ]]; then
  EXTRA_CFLAGS+=" -I$LAME/include"
  EXTRA_LDFLAGS+=" -L$LAME/lib"
  MP3_FLAGS=(--enable-libmp3lame --enable-encoder=libmp3lame)
  say "MP3 encoding enabled (libmp3lame from $LAME)"
else
  warn "no $LAME/lib/libmp3lame.a: building without MP3 encoding (run deps/build_lame.sh first)"
fi

rm -rf "$BUILD"
mkdir -p "$BUILD"
cd "$SRC"
# Device and simulator builds share this tree, so drop the previous configuration.
if [[ -f ffbuild/config.mak ]]; then
  make distclean >/dev/null
fi

say "configuring for $SDK (arm64, iOS $MIN_IOS+)"
# Autodetection is off so Homebrew libraries on the build machine cannot leak in;
# everything the app needs is enabled by name.
./configure \
  --prefix="$PREFIX" \
  --enable-cross-compile \
  --target-os=darwin \
  --arch=arm64 \
  --cc="$CC" \
  --ar="$AR" \
  --ranlib="$RANLIB" \
  --nm="$NM" \
  --strip="$STRIP" \
  --sysroot="$SYSROOT" \
  --extra-cflags="$EXTRA_CFLAGS" \
  --extra-ldflags="$EXTRA_LDFLAGS" \
  --install-name-dir=@rpath \
  --enable-shared \
  --disable-static \
  --enable-pic \
  --enable-small \
  --disable-programs \
  --disable-doc \
  --disable-debug \
  --disable-autodetect \
  --enable-pthreads \
  --enable-zlib \
  --enable-bzlib \
  --enable-iconv \
  --enable-audiotoolbox \
  --enable-videotoolbox \
  --enable-hwaccel=h264_videotoolbox \
  --enable-hwaccel=hevc_videotoolbox \
  --enable-network \
  --enable-securetransport \
  --disable-protocols \
  --enable-protocol=file,pipe,http,https,hls,tcp,tls \
  --enable-demuxer=hls \
  --disable-avdevice \
  --disable-postproc \
  --disable-devices \
  --disable-filter=scale_vt \
  "${MP3_FLAGS[@]}" \
  >"$BUILD/configure.log" || { tail -30 ffbuild/config.log >&2; die "configure failed"; }

if grep -Eq '^CONFIG_(GPL|NONFREE)=yes' ffbuild/config.mak; then
  die "configuration is not LGPL; check the configure flags"
fi

say "building libraries"
make -j"$JOBS" >"$BUILD/make.log" 2>&1 || { tail -40 "$BUILD/make.log" >&2; die "make failed"; }
make install >>"$BUILD/make.log" 2>&1 || die "make install failed"

# --- the fftools archive ------------------------------------------------------
# Built through FFmpeg's own rules so the objects get the same flags as the
# libraries, with the stdio redirect header force-included into each one.
say "building the fftools archive"
FFTOOLS_OBJECTS=()
for unit in "${FFTOOLS[@]}"; do
  FFTOOLS_OBJECTS+=("fftools/$unit.o")
done
rm -f "${FFTOOLS_OBJECTS[@]}"
make -j"$JOBS" CC="$CC -include $REDIRECT_HEADER" "${FFTOOLS_OBJECTS[@]}" >>"$BUILD/make.log" 2>&1 \
  || { tail -40 "$BUILD/make.log" >&2; die "compiling fftools failed"; }
# The redirect itself must see the real stdio functions, so no force-include here.
"$CC" "${ARCH[@]}" -Os -fPIC -std=c11 -I"$SRC" -c "$REDIRECT_SOURCE" -o "$BUILD/fftools_stdio_redirect.o"
FFTOOLS_ARCHIVE="$BUILD/libfftools.a"
"$AR" rcs "$FFTOOLS_ARCHIVE" "${FFTOOLS_OBJECTS[@]}" "$BUILD/fftools_stdio_redirect.o"
"$RANLIB" "$FFTOOLS_ARCHIVE"

# --- frameworks ----------------------------------------------------------------
write_info_plist() { # <framework dir> <executable> <bundle id>
  cat >"$1/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>$2</string>
  <key>CFBundleIdentifier</key><string>$3</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>$2</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>$FFMPEG_VERSION</string>
  <key>CFBundleVersion</key><string>$FFMPEG_VERSION</string>
  <key>CFBundleSupportedPlatforms</key><array><string>$PLATFORM</string></array>
  <key>MinimumOSVersion</key><string>$MIN_IOS</string>
</dict>
</plist>
PLIST
}

sign() { codesign --force --sign - --timestamp=none "$1" >/dev/null; }

# Point every @rpath/libNAME.*.dylib reference at @rpath/libNAME.framework/libNAME.
rewrite_references() { # <binary>
  local reference name
  while read -r reference; do
    name="${reference#@rpath/}"
    name="${name%%.*}"
    "$INSTALL_NAME_TOOL" -change "$reference" "@rpath/$name.framework/$name" "$1"
  done < <("$OTOOL" -L "$1" | awk 'NR > 1 && $1 ~ /^@rpath\/lib[a-z0-9]+\..*dylib$/ { print $1 }')
}

remove_frameworks
mkdir -p "$FRAMEWORKS"
for name in "${LIBRARIES[@]}"; do
  framework="$FRAMEWORKS/lib$name.framework"
  mkdir -p "$framework/Headers"
  cp -L "$PREFIX/lib/lib$name.dylib" "$framework/lib$name"
  chmod u+w "$framework/lib$name"
  "$INSTALL_NAME_TOOL" -id "@rpath/lib$name.framework/lib$name" "$framework/lib$name"
  rewrite_references "$framework/lib$name"
  cp -R "$PREFIX/include/lib$name/." "$framework/Headers/"
  write_info_plist "$framework" "lib$name" "org.ffmpeg.lib$name"
  sign "$framework"
done

say "linking FFmpeg.framework"
UMBRELLA="$FRAMEWORKS/FFmpeg.framework"
mkdir -p "$UMBRELLA/Headers"
for name in "${LIBRARIES[@]}"; do
  cp -R "$PREFIX/include/lib$name" "$UMBRELLA/Headers/"
done
cat >"$UMBRELLA/Headers/FFmpeg.h" <<'HEADER'
/* Umbrella header for FFmpeg.framework: the FFmpeg libraries plus the entry
 * points of the in-process ffmpeg command. Generated by deps/build_ffmpeg.sh. */
#ifndef FFMPEG_FRAMEWORK_H
#define FFMPEG_FRAMEWORK_H

#include "libavutil/avutil.h"
#include "libavutil/opt.h"
#include "libavutil/imgutils.h"
#include "libavutil/pixdesc.h"
#include "libavutil/hwcontext.h"
#include "libavutil/hwcontext_videotoolbox.h"
#include "libavcodec/avcodec.h"
#include "libavformat/avformat.h"
#include "libavfilter/avfilter.h"
#include "libswscale/swscale.h"
#include "libswresample/swresample.h"

#ifdef __cplusplus
extern "C" {
#endif

/* fftools' main(), renamed so the app can call it. Not reentrant. */
int ffmpeg_main(int argc, char **argv);
/* Puts fftools' file-scope state back to its start values before a new run. */
void ffmpeg_reset_statics(void);

/* From 0002-runtime-file-access-and-cancellation.patch: path resolution,
 * standard descriptors and cancellation for one in-process run. */
void avpriv_senko_set_runtime(void *context, char *(*resolve)(void *, const char *, int),
                              int input, int output, int error);
void avpriv_senko_request_abort(void);
int avpriv_senko_interrupted(void);

#ifdef __cplusplus
}
#endif

#endif /* FFMPEG_FRAMEWORK_H */
HEADER

REEXPORTS=()
for name in "${LIBRARIES[@]}"; do
  REEXPORTS+=("-Wl,-reexport_framework,lib$name")
done
"$CC" -dynamiclib "${ARCH[@]}" \
  -install_name @rpath/FFmpeg.framework/FFmpeg \
  -current_version "$FFMPEG_VERSION" -compatibility_version 1.0 \
  -F "$FRAMEWORKS" "${REEXPORTS[@]}" \
  -Wl,-force_load,"$FFTOOLS_ARCHIVE" \
  -framework VideoToolbox -framework CoreMedia -framework CoreVideo \
  -framework CoreFoundation -framework CoreServices -framework Security \
  -framework AudioToolbox \
  -lz -lbz2 -liconv \
  -o "$UMBRELLA/FFmpeg"
write_info_plist "$UMBRELLA" FFmpeg org.ffmpeg.FFmpeg
sign "$UMBRELLA"

# --- summary -------------------------------------------------------------------
say "frameworks for $SDK in $FRAMEWORKS:"
for name in "${LIBRARIES[@]}"; do
  binary="$FRAMEWORKS/lib$name.framework/lib$name"
  printf '  lib%-12s %s\n' "$name" "$("$OTOOL" -D "$binary" | tail -1)"
done
if "$NM" -gU "$UMBRELLA/FFmpeg" | grep -q ' _ffmpeg_main$'; then
  say "FFmpeg.framework exports ffmpeg_main"
else
  die "FFmpeg.framework does not export ffmpeg_main"
fi
