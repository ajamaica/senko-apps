#!/usr/bin/env bash
# Keeps Android emulators and iOS simulators from piling up on a development Mac.
#
#   scripts/dev/devices.sh status
#   scripts/dev/devices.sh emulator <avd> [port]   start one headless, capped emulator
#   scripts/dev/devices.sh stop <serial|udid>      stop one emulator or simulator
#   scripts/dev/devices.sh reap [hours] [--yes]    stop devices up longer than [hours] (default 12)
#
# Every booted device keeps 1-4 GB of memory and several busy processes, whether
# or not anything is using it. Start one, use it, and stop it when the work is done.
set -euo pipefail

SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
ADB="$SDK/platform-tools/adb"
EMULATOR="$SDK/emulator/emulator"
# Most emulators allowed at once before `emulator` refuses to start another.
MAX_EMULATORS="${SENKO_MAX_EMULATORS:-2}"
EMULATOR_MEMORY_MB="${SENKO_EMULATOR_MEMORY_MB:-3072}"
EMULATOR_CORES="${SENKO_EMULATOR_CORES:-2}"

# etime is [[dd-]hh:]mm:ss; prints whole hours.
hours_of() {
    awk -v t="$1" 'BEGIN {
        d = 0; if (split(t, a, "-") == 2) { d = a[1]; t = a[2] }
        n = split(t, p, ":"); h = (n == 3) ? p[1] : 0
        print d * 24 + h
    }'
}

# Lines of "<serial> <pid> <hours> <rss MB> <avd>" for running emulators.
emulators() {
    ps -Ao pid=,etime=,rss=,args= | grep '[q]emu-system' | while read -r pid etime rss args; do
        avd=$(sed -n 's/.*-avd \([^ ]*\).*/\1/p' <<<"$args")
        port=$(sed -n 's/.*-port \([0-9]*\).*/\1/p' <<<"$args")
        echo "emulator-${port:-5554} $pid $(hours_of "$etime") $((rss / 1024)) ${avd:-?}"
    done
}

# Lines of "<udid> <pid> <hours> <name>" for booted simulators.
simulators() {
    xcrun simctl list devices booted 2>/dev/null | sed -n 's/^ *\(.*\) (\([0-9A-F-]\{36\}\)) (Booted).*/\2 \1/p' |
        while read -r udid name; do
            line=$(ps -Ao pid=,etime=,args= | grep '[l]aunchd_sim' | grep "$udid" | head -1 || true)
            pid=$(awk '{print $1}' <<<"$line")
            etime=$(awk '{print $2}' <<<"$line")
            echo "$udid ${pid:--} $(hours_of "${etime:-0:00}") $name"
        done
}

status() {
    echo "Load: $(sysctl -n vm.loadavg)   cores: $(sysctl -n hw.ncpu)   memory free: $(memory_pressure 2>/dev/null | sed -n 's/.*free percentage: //p')"
    echo "Emulators (serial, hours up, MB, AVD):"
    emulators | awk '{printf "  %s  %sh  %s MB  %s\n", $1, $3, $4, $5}'
    echo "Simulators (udid, hours up, name):"
    simulators | awk '{printf "  %s  %sh  ", $1, $3; for (i = 4; i <= NF; i++) printf "%s ", $i; print ""}'
    echo "Gradle and Kotlin daemons (MB):"
    ps -Ao rss=,args= | grep -E '[G]radleDaemon|[K]otlinCompileDaemon' |
        awk '{printf "  %d MB  %s\n", $1 / 1024, ($0 ~ /KotlinCompileDaemon/) ? "Kotlin" : "Gradle"}'
}

start_emulator() {
    local avd="${1:?usage: devices.sh emulator <avd> [port]}" port="${2:-}"
    local running
    running=$(emulators)
    if grep -q " $avd\$" <<<"$running"; then
        echo "Already running: $(grep " $avd\$" <<<"$running" | awk '{print $1}')"
        return 0
    fi
    local count
    count=$(grep -c . <<<"$running" || true)
    if [ "$count" -ge "$MAX_EMULATORS" ]; then
        echo "$count emulators are already running (limit $MAX_EMULATORS). Reuse one, or stop one with" >&2
        echo "'devices.sh stop <serial>' (see 'devices.sh status'). SENKO_MAX_EMULATORS raises the limit." >&2
        return 1
    fi
    if [ -z "$port" ]; then
        port=5554
        while grep -q "^emulator-$port " <<<"$running" || lsof -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; do
            port=$((port + 2))
        done
    fi
    # Headless, no audio, a memory and core cap, and the default quick-boot snapshot.
    nohup "$EMULATOR" -avd "$avd" -port "$port" -no-window -no-audio -no-boot-anim \
        -memory "$EMULATOR_MEMORY_MB" -cores "$EMULATOR_CORES" >/dev/null 2>&1 &
    "$ADB" -s "emulator-$port" wait-for-device
    until [ "$("$ADB" -s "emulator-$port" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do
        sleep 2
    done
    echo "emulator-$port"
}

stop_device() {
    local id="${1:?usage: devices.sh stop <serial|udid>}"
    case "$id" in
        emulator-*) "$ADB" -s "$id" emu kill ;;
        *) xcrun simctl shutdown "$id" ;;
    esac
}

reap() {
    local limit=12 yes=0 arg
    for arg in "$@"; do
        case "$arg" in
            --yes) yes=1 ;;
            *) limit="$arg" ;;
        esac
    done
    local found=0
    while read -r serial _ hours _ avd; do
        [ -n "$serial" ] && [ "$hours" -ge "$limit" ] || continue
        found=1
        echo "emulator $serial ($avd) up ${hours}h"
        [ "$yes" = 1 ] && stop_device "$serial"
    done < <(emulators)
    while read -r udid _ hours name; do
        [ -n "$udid" ] && [ "$hours" -ge "$limit" ] || continue
        found=1
        echo "simulator $udid ($name) up ${hours}h"
        [ "$yes" = 1 ] && stop_device "$udid"
    done < <(simulators)
    if [ "$found" = 0 ]; then
        echo "Nothing has been up for ${limit}h or more."
    elif [ "$yes" = 0 ]; then
        echo "Listed only. Add --yes to stop them."
    fi
}

case "${1:-status}" in
    status) status ;;
    emulator) shift; start_emulator "$@" ;;
    stop) shift; stop_device "$@" ;;
    reap) shift; reap "$@" ;;
    *) sed -n '2,8p' "$0" >&2; exit 2 ;;
esac
