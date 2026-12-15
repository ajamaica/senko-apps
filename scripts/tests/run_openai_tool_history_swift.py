#!/usr/bin/env python3
"""Compile the production tool-history repair with its XCTest cases."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[2]


def prepare(target):
    shutil.copy(REPO / "src/ios/Providers/OpenAI/OpenAIToolHistory.swift", target)
    source = REPO / "src/ios/SenkoTests/OpenAIToolHistoryTests.swift"
    (target / source.name).write_text(source.read_text().replace("@testable import Senko", ""))


def main():
    with tempfile.TemporaryDirectory(prefix="senko-tool-history.") as temporary:
        package = Path(temporary)
        target = package / "Tests"
        target.mkdir()
        (package / "Package.swift").write_text('''// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "SenkoToolHistoryChecks", platforms: [.macOS(.v13)],
    targets: [.testTarget(name: "ToolHistoryTests", path: "Tests")], swiftLanguageModes: [.v5])
''')
        prepare(target)
        subprocess.run(["swift", "test", "--package-path", str(package), "--jobs", "2", *sys.argv[1:]], check=True)


if __name__ == "__main__":
    main()
