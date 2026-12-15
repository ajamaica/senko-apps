#!/usr/bin/env python3
"""Print the failed tests from an .xcresult bundle as the last lines of a CI log.

Bitrise's step summary truncates xcodebuild output before the test failures, so
reviewers only see the exit status. This always exits 0: it reports, it never
changes the build result.
"""

import json
import subprocess
import sys


def failures(summary):
    """Return (test, message) pairs from `xcresulttool get test-results summary`."""
    return [
        (
            item.get("testIdentifierString") or item.get("testName") or "unknown test",
            (item.get("failureText") or "").strip(),
        )
        for item in summary.get("testFailures") or []
    ]


def failure_locations(tests):
    """Failure Message node names (`File.swift:LINE: message`) from the test tree."""
    found = []

    def walk(node, test):
        if node.get("nodeType") == "Test Case":
            test = node.get("nodeIdentifier") or node.get("name") or test
        if node.get("nodeType") == "Failure Message":
            found.append((test or "unknown test", node.get("name", "")))
        for child in node.get("children") or []:
            walk(child, test)

    for node in tests.get("testNodes") or []:
        walk(node, None)
    return found


def render(summary, tests=None):
    found = failures(summary)
    lines = [
        "== Test summary ==",
        (
            f"result: {summary.get('result', 'unknown')}  "
            f"passed: {summary.get('passedTests', '?')}  "
            f"failed: {summary.get('failedTests', '?')}  "
            f"skipped: {summary.get('skippedTests', '?')}"
        ),
    ]
    if found:
        lines.append("Failing tests:")
        for test, message in found:
            lines.append(f"  {test}")
            for line in message.splitlines() or ["(no failure message)"]:
                lines.append(f"      {line}")
    located = failure_locations(tests or {})
    if located:
        lines.append("Failure locations:")
        for test, where in located:
            lines.append(f"  {test}: {where}")
    if not found and not located and summary.get("result") == "Failed":
        lines.append("No assertion failures recorded: the test runner or app likely crashed.")
    return "\n".join(lines)


def main(path):
    if not path:
        print("No .xcresult path provided; nothing to summarize.")
        return 0
    try:
        summary = json.loads(xcresult(path, "summary"))
    except (OSError, subprocess.SubprocessError, ValueError) as error:
        print(f"Could not summarize {path}: {error}")
        return 0
    try:
        tests = json.loads(xcresult(path, "tests"))
    except (OSError, subprocess.SubprocessError, ValueError):
        tests = None  # locations are a bonus; the summary still prints
    print(render(summary, tests))
    return 0


def xcresult(path, kind):
    return subprocess.run(
        ["xcrun", "xcresulttool", "get", "test-results", kind, "--path", path],
        check=True, capture_output=True, text=True, timeout=300,
    ).stdout


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else ""))
