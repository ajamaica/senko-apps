#!/usr/bin/env bash
# Builds FFmpeg 6.1.2 for iOS or Mac Catalyst (arm64) as the frameworks the app embeds:
#   deps/frameworks/lib{avcodec,avformat,avutil,avfilter,swresample,swscale}.framework
#   deps/frameworks/FFmpeg.framework   umbrella: the in-process `ffmpeg` command
#                                      (fftools) plus re-exports of the six libraries
#
#   bash deps/build_ffmpeg.sh          build (IOS_SDK_NAME=iphoneos|iphonesimulator|maccatalyst)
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
VERSIONED_FRAMEWORK=0
case "$SDK" in
  iphoneos)
    XC_SDK=iphoneos
    MIN_FLAG="-miphoneos-version-min=$MIN_IOS"
    PLATFORM=iPhoneOS
    ;;
  iphonesimulator)
    XC_SDK=iphonesimulator
    MIN_FLAG="-mios-simulator-version-min=$MIN_IOS"
    PLATFORM=iPhoneSimulator
    ;;
  maccatalyst)
    XC_SDK=macosx
    PLATFORM=MacOSX
    VERSIONED_FRAMEWORK=1
    ;;
  *) die "IOS_SDK_NAME must be iphoneos, iphonesimulator, or maccatalyst, not '$SDK'" ;;
esac

# Apple's toolchain, even when Homebrew's llvm is first on PATH.
tool() { xcrun --sdk "$XC_SDK" -f "$1"; }
SYSROOT="$(xcrun --sdk "$XC_SDK" --show-sdk-path)"
CC="$(tool clang)"
AR="$(tool ar)"
RANLIB="$(tool ranlib)"
NM="$(tool nm)"
STRIP="$(tool strip)"
INSTALL_NAME_TOOL="$(tool install_name_tool)"
OTOOL="$(tool otool)"
if [[ "$SDK" == maccatalyst ]]; then
  ARCH=(-target "arm64-apple-ios${MIN_IOS}-macabi" -isysroot "$SYSROOT")
else
  ARCH=(-arch arm64 -isysroot "$SYSROOT" "$MIN_FLAG")
fi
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
EXTRA_CFLAGS="$ARCH_FLAGS -Oz -fPIC -DCONFIG_FFMPEG_MAIN=1"
# configure enables iconv by name but does not add the library to the link line.
# -headerpad_max_install_names gives install_name_tool room for versioned framework paths.
EXTRA_LDFLAGS="$ARCH_FLAGS -liconv -Wl,-headerpad_max_install_names"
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
  --disable-everything \
  --enable-audiotoolbox \
  --enable-videotoolbox \
  --enable-hwaccel=h264_videotoolbox,hevc_videotoolbox,vp9_videotoolbox,prores_videotoolbox \
  --enable-decoder=h264,hevc,mpeg4,vp8,vp9,av1,mpeg2video,mpeg1video,mjpeg,prores,rawvideo,gif,png,bmp,webp,tiff,flv,h263,theora,wmv3,vc1,aac,aac_at,mp3,mp3float,mp2,opus,vorbis,flac,alac,alac_at,ac3,eac3,pcm_s16le,pcm_s16be,pcm_s24le,pcm_s24be,pcm_s32le,pcm_s32be,pcm_f32le,pcm_f32be,pcm_u8,pcm_alaw,pcm_mulaw,adpcm_ima_wav,adpcm_ms,amrnb,amrwb,wmav2,subrip,srt,ass,ssa,webvtt,mov_text \
  --enable-encoder=h264_videotoolbox,hevc_videotoolbox,prores_videotoolbox,mpeg4,mjpeg,png,gif,bmp,tiff,rawvideo,aac,aac_at,alac,alac_at,flac,opus,vorbis,pcm_s16le,pcm_s16be,pcm_s24le,pcm_s32le,pcm_f32le,pcm_u8,pcm_alaw,pcm_mulaw,ac3,srt,subrip,ass,webvtt,mov_text \
  --enable-demuxer=mov,matroska,mp3,wav,aac,ogg,flac,hls,mpegts,mpegps,flv,avi,asf,gif,image2,image2pipe,mjpeg,mpjpeg,rawvideo,h264,hevc,srt,ass,webvtt,concat,aiff,caf,m4v,pcm_s16le,pcm_f32le,amr,webp,png_pipe,jpeg_pipe,bmp_pipe \
  --enable-muxer=mp4,mov,ipod,matroska,webm,mp3,wav,adts,ogg,opus,flac,hls,mpegts,flv,avi,gif,image2,image2pipe,mjpeg,rawvideo,null,srt,ass,webvtt,aiff,caf,pcm_s16le,pcm_f32le,segment,tee \
  --enable-parser=h264,hevc,mpeg4video,vp8,vp9,av1,aac,aac_latm,mpegaudio,opus,vorbis,flac,mjpeg,png,gif,bmp,webp,ac3 \
  --enable-bsf=aac_adtstoasc,h264_mp4toannexb,hevc_mp4toannexb,extract_extradata,dump_extradata,null,remove_extra \
  --enable-filter=scale,crop,pad,transpose,hflip,vflip,rotate,fps,format,null,copy,trim,setpts,select,concat,overlay,split,setsar,setdar,fade,eq,hue,gblur,boxblur,unsharp,drawbox,palettegen,paletteuse,color,testsrc,testsrc2,nullsrc,nullsink,buffer,buffersink,hstack,vstack,xstack,tile,thumbnail,showinfo,blackdetect,reverse,loop,tpad,negate,colorkey,chromakey,blend,lutrgb,curves,yadif,bwdif,deband,hqdn3d,aformat,aresample,anull,acopy,atrim,asetpts,aselect,amix,amerge,asplit,volume,loudnorm,dynaudnorm,atempo,afade,highpass,lowpass,bandpass,equalizer,adelay,apad,alimiter,acompressor,silencedetect,silenceremove,volumedetect,astats,anullsrc,anullsink,abuffer,abuffersink,aevalsrc,sine,channelsplit,channelmap,pan,areverse \
  --enable-network \
  --enable-securetransport \
  --enable-protocol=file,pipe,http,https,hls,tcp,tls,crypto,concat,data \
  --disable-avdevice \
  --disable-postproc \
  --disable-devices \
  "${MP3_FLAGS[@]}" \
  >"$BUILD/configure.log" || { tail -30 ffbuild/config.log >&2; die "configure failed"; }

if grep -Eq '^CONFIG_(GPL|NONFREE)=yes' ffbuild/config.mak; then
  die "configuration is not LGPL; check the configure flags"
fi

# Security.framework's macOS tbd exports SecItemImport so configure's link probe
# succeeds, but the header marks SecItemImport unavailable on Mac Catalyst.
if [[ "$SDK" == maccatalyst ]]; then
  sed -i '' 's/^#define HAVE_SECITEMIMPORT 1$/#define HAVE_SECITEMIMPORT 0/' config.h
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
write_info_plist() { # <plist path> <executable> <bundle id>
  local min_key="MinimumOSVersion"
  if [[ "$VERSIONED_FRAMEWORK" -eq 1 ]]; then
    min_key="LSMinimumSystemVersion"
  fi
  cat >"$1" <<PLIST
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
  <key>$min_key</key><string>$MIN_IOS</string>
</dict>
</plist>
PLIST
}

sign() { codesign --force --sign - --timestamp=none "$1" >/dev/null; }

framework_install_name() { # <name>
  if [[ "$VERSIONED_FRAMEWORK" -eq 1 ]]; then
    printf '@rpath/%s.framework/Versions/A/%s' "$1" "$1"
  else
    printf '@rpath/%s.framework/%s' "$1" "$1"
  fi
}

# Point every @rpath/libNAME.*.dylib reference at the embedded framework binary.
rewrite_references() { # <binary>
  local reference name
  while read -r reference; do
    name="${reference#@rpath/}"
    name="${name%%.*}"
    "$INSTALL_NAME_TOOL" -change "$reference" "$(framework_install_name "$name")" "$1"
  done < <("$OTOOL" -L "$1" | awk 'NR > 1 && $1 ~ /^@rpath\/lib[a-z0-9]+\..*dylib$/ { print $1 }')
}

finalize_versioned_links() { # <framework dir> <binary name>
  ln -s A "$1/Versions/Current"
  ln -s "Versions/Current/$2" "$1/$2"
  ln -s "Versions/Current/Headers" "$1/Headers"
  ln -s "Versions/Current/Resources" "$1/Resources"
}

remove_frameworks
mkdir -p "$FRAMEWORKS"
for name in "${LIBRARIES[@]}"; do
  framework="$FRAMEWORKS/lib$name.framework"
  if [[ "$VERSIONED_FRAMEWORK" -eq 1 ]]; then
    mkdir -p "$framework/Versions/A/Headers" "$framework/Versions/A/Resources"
    binary="$framework/Versions/A/lib$name"
    headers_dir="$framework/Versions/A/Headers"
    plist_path="$framework/Versions/A/Resources/Info.plist"
  else
    mkdir -p "$framework/Headers"
    binary="$framework/lib$name"
    headers_dir="$framework/Headers"
    plist_path="$framework/Info.plist"
  fi
  cp -L "$PREFIX/lib/lib$name.dylib" "$binary"
  chmod u+w "$binary"
  "$INSTALL_NAME_TOOL" -id "$(framework_install_name "lib$name")" "$binary"
  rewrite_references "$binary"
  "$STRIP" -x "$binary"
  cp -R "$PREFIX/include/lib$name/." "$headers_dir/"
  write_info_plist "$plist_path" "lib$name" "org.ffmpeg.lib$name"
  if [[ "$VERSIONED_FRAMEWORK" -eq 1 ]]; then
    finalize_versioned_links "$framework" "lib$name"
  fi
  sign "$framework"
done

say "linking FFmpeg.framework"
UMBRELLA="$FRAMEWORKS/FFmpeg.framework"
if [[ "$VERSIONED_FRAMEWORK" -eq 1 ]]; then
  mkdir -p "$UMBRELLA/Versions/A/Headers" "$UMBRELLA/Versions/A/Resources"
  UMBRELLA_BIN="$UMBRELLA/Versions/A/FFmpeg"
  UMBRELLA_HEADERS="$UMBRELLA/Versions/A/Headers"
  UMBRELLA_PLIST="$UMBRELLA/Versions/A/Resources/Info.plist"
else
  mkdir -p "$UMBRELLA/Headers"
  UMBRELLA_BIN="$UMBRELLA/FFmpeg"
  UMBRELLA_HEADERS="$UMBRELLA/Headers"
  UMBRELLA_PLIST="$UMBRELLA/Info.plist"
fi
for name in "${LIBRARIES[@]}"; do
  cp -R "$PREFIX/include/lib$name" "$UMBRELLA_HEADERS/"
done
cat >"$UMBRELLA_HEADERS/FFmpeg.h" <<'HEADER'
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
  -install_name "$(framework_install_name FFmpeg)" \
  -current_version "$FFMPEG_VERSION" -compatibility_version 1.0 \
  -F "$FRAMEWORKS" "${REEXPORTS[@]}" \
  -Wl,-force_load,"$FFTOOLS_ARCHIVE" \
  -framework VideoToolbox -framework CoreMedia -framework CoreVideo \
  -framework CoreFoundation -framework CoreServices -framework Security \
  -framework AudioToolbox \
  -lz -lbz2 -liconv \
  -o "$UMBRELLA_BIN"
"$STRIP" -x "$UMBRELLA_BIN"
write_info_plist "$UMBRELLA_PLIST" FFmpeg org.ffmpeg.FFmpeg
if [[ "$VERSIONED_FRAMEWORK" -eq 1 ]]; then
  finalize_versioned_links "$UMBRELLA" FFmpeg
fi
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
