#!/bin/sh
# Builds libsenko_core for the Mac, checks that it exports every engine's entry point, and runs
# the Sheets and Docs C harnesses against it.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/src/shared/core/scripts/env.sh"
sh "$ROOT/deps/prepare_gridcraft_patched.sh"
sh "$ROOT/deps/prepare_wordcraft_patched.sh"
cargo build --profile fast --locked --manifest-path "$MANIFEST" -p senko-core
LIB="$CARGO_TARGET_DIR/fast/libsenko_core.a"
for entry in ss_call sd_call wd_call sv_call si_call se_call se_set_credential_provider; do
    nm -gU "$LIB" 2>/dev/null | grep -q " T _$entry\$" || { echo "libsenko_core.a does not export $entry" >&2; exit 1; }
done
# Every Apple link of libsenko_core needs these (the app gets them from Xcode): Videos renders with
# wgpu's Metal backend (Foundation brings the Objective-C runtime) and decodes video with
# VideoToolbox (CoreMedia, CoreVideo), and Images (PhotoCraft) uses CoreText, Security and iconv.
APPLE_FRAMEWORKS="-framework Metal -framework QuartzCore -framework Foundation -framework CoreFoundation -framework CoreGraphics -framework CoreText -framework Security -framework VideoToolbox -framework CoreMedia -framework CoreVideo -liconv"
OUT="$CARGO_TARGET_DIR/bridge-harness"
mkdir -p "$OUT"
# Every engine's header in one translation unit, as the apps see them: no two engines may share a
# type, function or constant name (Docs' wd_* and Presentations' sd_* once clashed).
printf '#include "senko_sheets.h"\n#include "senko_docs.h"\n#include "senko_decks.h"\n#include "senko_videos.h"\n#include "senko_images.h"\n#include "senko_code.h"\nint main(void) { return 0; }\n' > "$OUT/headers.c"
cc -std=c11 -Wall -Wextra -Werror -I"$ROOT/src/shared/core/include" -fsyntax-only "$OUT/headers.c"
cc -std=c11 -Wall -Wextra -Werror -I"$ROOT/src/shared/core/include" \
  "$ROOT/src/shared/core/tests/harness.c" "$LIB" $APPLE_FRAMEWORKS -o "$OUT/sheets-harness"
"$OUT/sheets-harness" "$ROOT/src/shared/sheets/files/f02-formulas.xlsx"
cc -std=c11 -Wall -Wextra -Werror -I"$ROOT/src/shared/core/include" \
  "$ROOT/src/shared/core/tests/docs_harness.c" "$LIB" $APPLE_FRAMEWORKS -o "$OUT/docs-harness"
"$OUT/docs-harness" "$ROOT/src/shared/docs/fixtures/01-plain.docx"
