#!/bin/sh
# Checks the lock in deps/prepare_gridcraft_patched.sh. It prepares the tree first, so each later
# run only takes the lock, finds the tree current and exits; the cases then plant locks around it:
#   - a lock with no pid, over a minute old, is taken over (not waited on for 600 s);
#   - two waiters on a dead holder's lock both finish and leave nothing behind;
#   - a takeover lock left by a killed waiter expires;
#   - a live holder is waited for, and TERM ends a waiting run with 143 without touching its lock.
set -u
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
PREPARE="$ROOT/deps/prepare_gridcraft_patched.sh"
LOCK="$ROOT/deps/.cache/gridcraft-patched.lock"
TAKEOVER="$ROOT/deps/.cache/gridcraft-patched.takeover"
fail=0
check() { # $1: what, $2...: the test
  what=$1; shift
  if "$@"; then echo "ok: $what"; else echo "FAIL: $what"; fail=1; fi
}
dead_pid() { sh -c 'echo $$'; }
clean() { [ ! -e "$LOCK" ] && [ ! -L "$TAKEOVER" ]; }
quick() { # runs prepare; true when it succeeds within $1 seconds
  start=$(date +%s)
  sh "$PREPARE" >/dev/null || return 1
  [ $(( $(date +%s) - start )) -lt "$1" ]
}

[ ! -e "$LOCK" ] || { echo "A prepare run is in progress ($LOCK); try again later." >&2; exit 1; }
sh "$PREPARE" >/dev/null || { echo "prepare failed" >&2; exit 1; }

mkdir "$LOCK"; touch -t 202601010000 "$LOCK"
check "a pid-less lock over a minute old is taken over" quick 20
check "nothing left behind" clean

racing() {
  for round in 1 2 3 4 5; do
    mkdir "$LOCK"; dead_pid > "$LOCK/pid"
    sh "$PREPARE" >/dev/null & a=$!
    sh "$PREPARE" >/dev/null & b=$!
    wait "$a" || return 1
    wait "$b" || return 1
    clean || return 1
  done
}
check "two waiters on a dead holder's lock, 5 rounds" racing

mkdir "$LOCK"; dead_pid > "$LOCK/pid"; ln -s "$(dead_pid)" "$TAKEOVER"
check "a takeover lock with a dead holder expires" quick 20
check "nothing left behind" clean

live() {
  mkdir "$LOCK"; echo $$ > "$LOCK/pid"
  sh "$PREPARE" >/dev/null 2>&1 & waiter=$!
  sleep 3
  kill -0 "$waiter" 2>/dev/null || return 1          # still waiting on the live holder
  kill -TERM "$waiter"
  wait "$waiter"; status=$?
  [ "$status" = 143 ] || { echo "  exit status $status, not 143"; return 1; }
  [ "$(cat "$LOCK/pid" 2>/dev/null)" = $$ ] || return 1  # the holder's lock is untouched
  rm -rf "$LOCK"
}
check "a live holder is waited for; TERM exits 143 and leaves its lock" live
check "nothing left behind" clean

[ "$fail" = 0 ] && echo "prepare lock checks passed"
exit "$fail"
