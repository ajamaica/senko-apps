#!/usr/bin/env python3
"""Build the iOS unit tests once and run them on several simulators at the same time.

The suite takes about an hour on one simulator, and Xcode's own parallel testing cannot
clone the simulator on this stack. This splits the test classes into shards of equal
measured time, gives each shard its own simulator, and runs them side by side from one
build.

Every shard but the last names its classes. The last shard runs the whole target minus
the classes the others took, so a class this script has never seen still runs.

A failed test is tried up to three times, and the run fails only if a test fails every
time. A test that needed a retry is listed at the end so it gets fixed, not forgotten.

Usage: ios_unit_tests.py [--shards 2] [--simulator "Bitrise iOS default"] [--output DIR]
       ios_unit_tests.py --plan [--shards 2]
"""

import argparse
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TARGET = "SenkoTests"
TESTS = ROOT / "src/ios" / TARGET
SECONDS = Path(__file__).with_name("ios_unit_test_seconds.json")
CLASS = re.compile(r"^\s*(?:final\s+)?class\s+(\w+)\s*:\s*XCTestCase\b", re.MULTILINE)
DECLARED = re.compile(r"^\s*(?:final\s+)?class\s+(\w+)\b", re.MULTILINE)
CASE = re.compile(r"Test Case '-\[\w+\.(\w+) (\w+)\]' (passed|failed)")
SUITE_END = re.compile(r"Test Suite '(?:All tests|Selected tests)' (?:passed|failed)")
# xcodebuild sometimes never exits after the last test; give it this long without output.
QUIET_SECONDS = 300
DEFAULT_SECONDS = 1.0
# A test that runs longer than this is stopped and counted as failed, then retried. The
# slowest test takes under a minute; one stuck in a system call would otherwise never end.
TEST_SECONDS = 300


def test_classes(folder=TESTS, measured=()):
    """XCTestCase subclasses, plus measured classes that inherit from a shared base class."""
    direct, declared = set(), set()
    for path in folder.rglob("*.swift"):
        text = path.read_text(errors="replace")
        direct.update(CLASS.findall(text))
        declared.update(DECLARED.findall(text))
    return direct | (set(measured) & declared)


def plan(classes, seconds, shards):
    """Deal classes, slowest first, to whichever shard has the least time so far."""
    groups = [[] for _ in range(shards)]
    load = [0.0] * shards
    for name in sorted(classes, key=lambda c: (-seconds.get(c, DEFAULT_SECONDS), c)):
        lightest = load.index(min(load))
        groups[lightest].append(name)
        load[lightest] += seconds.get(name, DEFAULT_SECONDS)
    return groups, load


def shard_arguments(groups, index):
    if len(groups) == 1:
        return [f"-only-testing:{TARGET}"]
    if index < len(groups) - 1:
        return [f"-only-testing:{TARGET}/{name}" for name in groups[index]]
    taken = sorted(name for group in groups[:-1] for name in group)
    return [f"-only-testing:{TARGET}"] + [f"-skip-testing:{TARGET}/{name}" for name in taken]


def verdict(log_text):
    """(failed, retried, finished, count) from an xcodebuild log; a test's last result counts."""
    last = {}
    ever_failed = set()
    for cls, method, result in CASE.findall(log_text):
        test = f"{cls}/{method}"
        last[test] = result
        if result == "failed":
            ever_failed.add(test)
    failed = sorted(test for test, result in last.items() if result == "failed")
    retried = sorted(ever_failed - set(failed))
    return failed, retried, bool(SUITE_END.search(log_text)), len(last)


def simulators():
    listing = json.loads(
        subprocess.run(
            ["xcrun", "simctl", "list", "devices", "available", "-j"],
            check=True, capture_output=True, text=True,
        ).stdout
    )
    return [
        dict(device, runtime=runtime)
        for runtime, devices in listing["devices"].items()
        for device in devices
    ]


def shard_simulators(base_name, shards):
    """The named simulator, then one more of the same device and system per extra shard."""
    devices = simulators()
    matches = [d for d in devices if d["name"] == base_name]
    if not matches:
        sys.exit(f"No available simulator is named '{base_name}'.")
    base = max(matches, key=lambda d: [int(n) for n in re.findall(r"\d+", d["runtime"])])
    udids = [base["udid"]]
    for index in range(1, shards):
        name = f"{base_name} shard {index + 1}"
        existing = [d for d in devices if d["name"] == name and d["runtime"] == base["runtime"]]
        if existing:
            udids.append(existing[0]["udid"])
            continue
        created = subprocess.run(
            ["xcrun", "simctl", "create", name, base["deviceTypeIdentifier"], base["runtime"]],
            check=True, capture_output=True, text=True,
        ).stdout.strip()
        udids.append(created)
    return udids


def run_shards(commands, logs):
    """Run every command at once; stop one that has finished its tests but will not exit."""
    running = []
    for command, log in zip(commands, logs):
        handle = open(log, "wb")  # noqa: SIM115 (closed when its process ends)
        running.append([subprocess.Popen(command, stdout=handle, stderr=subprocess.STDOUT), log, handle])
    codes = [None] * len(running)
    while any(code is None for code in codes):
        time.sleep(10)
        for index, (process, log, handle) in enumerate(running):
            if codes[index] is not None:
                continue
            code = process.poll()
            quiet = time.time() - os.path.getmtime(log) > QUIET_SECONDS
            if code is None and quiet and SUITE_END.search(Path(log).read_text(errors="replace")):
                process.terminate()
                code = process.wait()
            if code is not None:
                codes[index] = code
                handle.close()
    return codes


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--shards", type=int, default=int(os.environ.get("SENKO_IOS_TEST_SHARDS", "2")))
    parser.add_argument("--simulator", default=os.environ.get("SENKO_IOS_TEST_SIMULATOR", "Bitrise iOS default"))
    parser.add_argument("--output", default=str(ROOT / "build/ios-unit-tests"))
    parser.add_argument("--xctestrun", help="Use this built test bundle instead of building.")
    parser.add_argument("--plan", action="store_true", help="Print the shards and stop.")
    args, extra = parser.parse_known_args()
    if args.shards < 1:
        sys.exit("--shards must be at least 1")

    seconds = json.loads(SECONDS.read_text()) if SECONDS.exists() else {}
    groups, load = plan(test_classes(measured=seconds), seconds, args.shards)
    for index, group in enumerate(groups):
        print(f"Shard {index + 1}: {len(group)} classes, about {load[index] / 60:.0f} min measured", flush=True)
    if args.plan:
        return 0

    output = Path(args.output)
    output.mkdir(parents=True, exist_ok=True)
    udids = shard_simulators(args.simulator, args.shards)
    xctestrun = args.xctestrun
    if not xctestrun:
        derived = output / "DerivedData"
        subprocess.run(
            ["xcodebuild", "build-for-testing", "-project", str(ROOT / "src/ios/Senko.xcodeproj"),
             "-scheme", "Senko", "-destination", f"platform=iOS Simulator,id={udids[0]}",
             "-derivedDataPath", str(derived), *extra],
            check=True,
        )
        built = sorted((derived / "Build/Products").glob("*.xctestrun"))
        if not built:
            sys.exit("The build produced no .xctestrun file.")
        xctestrun = str(built[0])

    commands, logs = [], []
    for index, udid in enumerate(udids):
        bundle = output / f"shard-{index + 1}.xcresult"
        subprocess.run(["rm", "-rf", str(bundle)], check=True)
        commands.append(
            ["xcodebuild", "test-without-building", "-xctestrun", xctestrun,
             "-destination", f"platform=iOS Simulator,id={udid}",
             "-parallel-testing-enabled", "NO", "-collect-test-diagnostics", "never",
             "-retry-tests-on-failure", "-test-iterations", "3",
             "-test-timeouts-enabled", "YES",
             "-default-test-execution-time-allowance", str(TEST_SECONDS),
             "-maximum-test-execution-time-allowance", str(TEST_SECONDS),
             "-resultBundlePath", str(bundle), *shard_arguments(groups, index)]
        )
        logs.append(str(output / f"shard-{index + 1}.log"))
    started = time.time()
    codes = run_shards(commands, logs)

    ok = True
    total = 0
    all_failed, all_retried = [], []
    for index, (code, log) in enumerate(zip(codes, logs)):
        failed, retried, finished, count = verdict(Path(log).read_text(errors="replace"))
        total += count
        all_failed += failed
        all_retried += retried
        state = "finished" if finished else f"did not finish (xcodebuild exit {code})"
        print(f"Shard {index + 1}: {count} tests, {len(failed)} failed, {len(retried)} passed on a retry, {state}")
        if failed or not finished or count == 0:
            ok = False
    print(f"{total} tests in {(time.time() - started) / 60:.0f} min on {len(udids)} simulators")
    if all_retried:
        print("Passed only on a retry (flaky, please fix):")
        for test in all_retried:
            print(f"  {test}")
    if all_failed:
        print("Failed:")
        for test in all_failed:
            print(f"  {test}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
