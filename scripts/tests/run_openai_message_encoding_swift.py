#!/usr/bin/env python3
"""Run the production message encoder with the app's canonical message declarations."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[2]
IOS = REPO / "src/ios"


def prepare(target):
    shutil.copy(IOS / "Providers/OpenAI/OpenAIMessageEncoder.swift", target)
    shutil.copy(IOS / "SenkoProviders/Models/LLMMessages.swift", target)
    source = IOS / "SenkoTests/OpenAIMessageEncoderTests.swift"
    (target / source.name).write_text(source.read_text().replace("@testable import Senko", ""))


def main():
    with tempfile.TemporaryDirectory(prefix="senko-message-encoding.") as temporary:
        package = Path(temporary)
        target = package / "Tests"
        target.mkdir()
        (package / "Package.swift").write_text('''// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "SenkoMessageChecks", platforms: [.macOS(.v13)],
    targets: [.testTarget(name: "MessageTests", path: "Tests")], swiftLanguageModes: [.v5])
''')
        prepare(target)
        subprocess.run(["swift", "test", "--package-path", str(package), "--jobs", "2", *sys.argv[1:]], check=True)


if __name__ == "__main__":
    main()
