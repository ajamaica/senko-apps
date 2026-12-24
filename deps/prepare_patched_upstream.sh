#!/bin/sh
# Prepares one of Senko's patched upstream engines: the pinned commit with Senko's patches applied,
# at deps/.cache/<name>-patched. Cargo builds the engine's crates from there ([patch] sections in
# src/shared/core/Cargo.toml). Run it, through its wrapper, before any build or test of
# senko-core; it does nothing when the tree is already prepared, and stops with an error when a
# patch doesn't apply.
#   deps/prepare_patched_upstream.sh gridcraft [--unpatched]   (deps/prepare_gridcraft_patched.sh)
#   deps/prepare_patched_upstream.sh wordcraft                 (deps/prepare_wordcraft_patched.sh)
#
# GridCraft (Sheets): the pin is GRIDCRAFT_REV in senko-sheets-engine, the patches are in
# src/shared/core/patches/gridcraft, and its own suite runs in the tree. --unpatched prepares the
# pinned commit with only the patches listed in patches/gridcraft/api-only.txt: those that publish
# an item Senko calls and change nothing a read gives, so senko-sheets-engine compiles. It is for
# writing the reader pins (src/shared/sheets/reader/cases.json) from the unpatched reader; the
# next plain run restores the patched tree.
#
# WordCraft (Docs): the pin is WORDCRAFT_REV in senko-docs-engine, the patches are in
# src/shared/core/patches/wordcraft.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
NAME="${1:-}"
case "$NAME" in
  gridcraft) PROJECT=GridCraft; CONST=GRIDCRAFT_REV; CRATE=sheets ;;
  wordcraft) PROJECT=WordCraft; CONST=WORDCRAFT_REV; CRATE=docs ;;
  *) echo "usage: $0 gridcraft|wordcraft [--unpatched]" >&2; exit 2 ;;
esac
shift
MODE=patched
case "${1:-}" in
  "") ;;
  --unpatched) [ "$NAME" = gridcraft ] || { echo "--unpatched is for GridCraft only" >&2; exit 2; }; MODE=unpatched ;;
  *) echo "usage: $0 gridcraft [--unpatched] | $0 wordcraft" >&2; exit 2 ;;
esac
REV=$(sed -n "s/^pub const $CONST: &str = \"\([0-9a-f]*\)\";\$/\1/p" "$ROOT/src/shared/core/$CRATE/engine/src/lib.rs")
[ "${#REV}" -eq 40 ] || { echo "$CONST not found in senko-$CRATE-engine" >&2; exit 1; }
SRC="$ROOT/deps/.cache/$NAME-src"
OUT="$ROOT/deps/.cache/$NAME-patched"
PATCHES="$ROOT/src/shared/core/patches/$NAME"
STAMP="$ROOT/deps/.cache/$NAME-patched.stamp"
LOCK="$ROOT/deps/.cache/$NAME-patched.lock"

# One run at a time (parallel builds call this too). The lock is a directory holding the
# holder's pid. A lock is stale when its holder is gone, or when it has no pid after a minute
# (a holder killed between mkdir and writing the pid).
mkdir -p "$ROOT/deps/.cache"
TAKEOVER="$ROOT/deps/.cache/$NAME-patched.takeover"
stale() { # $1: the pid read from the lock, or ""
  if [ -n "$1" ]; then ! kill -0 "$1" 2>/dev/null
  else [ -n "$(find "$LOCK" -maxdepth 0 -mmin +1 2>/dev/null)" ]; fi
}
# Waiters that see the same stale lock take it over one at a time, under the takeover lock: a
# symlink whose target is its holder's pid, so it is created atomically with the pid. Under it
# the lock is removed only if it still holds the pid the waiter saw, so a lock another waiter
# has taken in the meantime is left alone. Returns 1 when another waiter holds the takeover.
take_over() { # $1: the stale pid
  if ! ln -s "$$" "$TAKEOVER" 2>/dev/null; then
    # A takeover lock whose holder is gone (killed inside take_over) expires. The rename is
    # atomic, so only one waiter moves it; if what it moved has another pid (a waiter took the
    # takeover in between), it is put back.
    owner=$(readlink "$TAKEOVER" 2>/dev/null || true)
    if [ -n "$owner" ] && ! kill -0 "$owner" 2>/dev/null && mv "$TAKEOVER" "$TAKEOVER.$$" 2>/dev/null; then
      moved=$(readlink "$TAKEOVER.$$" 2>/dev/null || true)
      [ "$moved" = "$owner" ] || ln -s "$moved" "$TAKEOVER" 2>/dev/null || true
      rm -f "$TAKEOVER.$$"
    fi
    return 1
  fi
  now=$(cat "$LOCK/pid" 2>/dev/null || true)
  if [ "$now" = "$1" ] && stale "$now"; then rm -rf "$LOCK"; fi
  rm -f "$TAKEOVER"
}
# On exit, release what is still ours, once. INT and TERM exit with the usual codes (a trap that
# only cleaned up would let the script carry on unlocked).
release() {
  [ "$(readlink "$TAKEOVER" 2>/dev/null)" != "$$" ] || rm -f "$TAKEOVER"
  [ "$(cat "$LOCK/pid" 2>/dev/null)" != "$$" ] || rm -rf "$LOCK"
}
trap release EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
waited=0
until mkdir "$LOCK" 2>/dev/null; do
  holder=$(cat "$LOCK/pid" 2>/dev/null || true)
  if stale "$holder" && take_over "$holder"; then
    continue
  fi
  [ "$waited" -lt 600 ] || { echo "Timed out waiting for $LOCK (held by ${holder:-?})" >&2; exit 1; }
  sleep 1
  waited=$((waited + 1))
done
echo $$ > "$LOCK/pid"

# What the tree must hold: the mode, the commit, the patch files, and the tree they produced.
inputs() {
  echo "$MODE"
  echo "$REV"
  for p in $(patch_files); do
    echo "$(basename "$p") $(git hash-object "$p")"
  done
}
# The patch files this mode applies, in order.
patch_files() {
  if [ "$MODE" = patched ]; then
    for p in "$PATCHES"/*.patch; do
      [ -e "$p" ] && echo "$p"
    done
  else
    while IFS= read -r name; do
      case "$name" in ''|'#'*) continue ;; esac
      echo "$PATCHES/$name"
    done < "$PATCHES/api-only.txt"
  fi
  return 0
}
tree_of() {
  git -C "$OUT" add -A >/dev/null 2>&1 && git -C "$OUT" write-tree
}
if [ -f "$STAMP" ] && [ "$(git -C "$OUT" rev-parse HEAD 2>/dev/null)" = "$REV" ]; then
  if [ "$(inputs; tree_of)" = "$(cat "$STAMP")" ]; then
    exit 0
  fi
fi

[ -d "$SRC/.git" ] || git clone --quiet "https://github.com/storytold/$NAME.git" "$SRC"
git -C "$SRC" cat-file -e "$REV^{commit}" 2>/dev/null || git -C "$SRC" fetch --quiet origin
git -C "$SRC" cat-file -e "$REV^{commit}" || { echo "$PROJECT $REV not found" >&2; exit 1; }
rm -f "$STAMP"
if [ -e "$OUT" ]; then
  git -C "$SRC" worktree remove --force "$OUT" 2>/dev/null || rm -rf "$OUT"
fi
git -C "$SRC" worktree prune
git -C "$SRC" worktree add --quiet --detach "$OUT" "$REV"
applied=0
for p in $(patch_files); do
  [ -e "$p" ] || { echo "$PROJECT patch $(basename "$p") is listed but missing" >&2; exit 1; }
  git -C "$OUT" apply --check "$p" || { echo "$PROJECT patch $(basename "$p") does not apply to $REV" >&2; exit 1; }
  git -C "$OUT" apply "$p"
  applied=$((applied + 1))
done
if [ "$MODE" = patched ]; then
  done_msg="patched with $applied patches"
else
  # senko-sheets-engine names one item patch 0010 adds (the formula length as shown), and that
  # patch changes what the parser accepts, so it is not applied. The stand-in lets the engine
  # compile for the pin writer; it counts a formula's characters as written, which only differs
  # for formulas near 8,192 characters with `_xlfn.` prefixes (no pinned file has one).
  printf '\n/// Senko --unpatched stand-in for patch 0010 (prepare_patched_upstream.sh): characters as\n/// written, without the `=`.\npub fn display_chars(src: &str) -> usize {\n    src.strip_prefix(%s).unwrap_or(src).chars().count()\n}\n' "'='" >> "$OUT/crates/formula/src/lib.rs"
  done_msg="UNPATCHED but for $applied API-only patches (for writing the reader pins only; rerun without --unpatched to restore)"
fi
{ inputs; tree_of; } > "$STAMP.tmp"
mv "$STAMP.tmp" "$STAMP"
echo "$PROJECT $REV $done_msg at deps/.cache/$NAME-patched"
