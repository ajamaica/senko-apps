#!/usr/bin/env python3
"""Run the production Chat history encoder with actual agent message types."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[2]
IOS = REPO / "src/ios"


def prepare(target):
    shutil.copy(IOS / "Providers/OpenAI/OpenAIChatHistoryEncoder.swift", target)
    shutil.copy(IOS / "SenkoProviders/Models/AgentMessages.swift", target)
    shutil.copy(IOS / "SenkoProviders/Models/AgentTools.swift", target)
    source = IOS / "SenkoTests/OpenAIChatHistoryEncoderTests.swift"
    (target / source.name).write_text(source.read_text().replace("@testable import Senko", ""))


def main():
    with tempfile.TemporaryDirectory(prefix="senko-chat-history.") as temporary:
        package = Path(temporary)
        target = package / "Tests"
        target.mkdir()
        (package / "Package.swift").write_text('''// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "SenkoChatHistoryChecks", platforms: [.macOS(.v13)],
    targets: [.testTarget(name: "ChatHistoryTests", path: "Tests")], swiftLanguageModes: [.v5])
''')
        prepare(target)
        subprocess.run(["swift", "test", "--package-path", str(package), "--jobs", "2", *sys.argv[1:]], check=True)


if __name__ == "__main__":
    main()
