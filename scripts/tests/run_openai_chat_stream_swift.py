#!/usr/bin/env python3
"""Test the production chat decoder with the actual agent events, usage and errors."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[2]
IOS = REPO / "src/ios"


def prepare(target):
    for name in ["OpenAIChatStreamDecoder", "ThinkPrefixDecoder"]:
        shutil.copy(IOS / f"Providers/OpenAI/{name}.swift", target)
    # These declarations are Foundation-only. Provider protocols/network adapters
    # below them are unrelated to the event decoder and are not replaced with stubs.
    shutil.copy(IOS / "SenkoProviders/Models/AgentMessages.swift", target)
    shutil.copy(IOS / "SenkoProviders/Models/AgentTools.swift", target)
    shutil.copy(IOS / "SenkoProviders/Models/AgentEvents.swift", target)
    shutil.copy(IOS / "SenkoProviders/Models/ToolArgumentsJSON.swift", target)
    shutil.copy(IOS / "SenkoProviders/Models/LLMMessages.swift", target)
    shutil.copy(IOS / "SenkoProviders/Transport/LLMError.swift", target)
    for name in ["ThinkPrefixDecoderTests", "OpenAIChatStreamDecoderTests", "OpenAIChatStreamTransportTests"]:
        source = IOS / f"SenkoTests/{name}.swift"
        if source.exists():
            (target / source.name).write_text(source.read_text().replace("@testable import Senko", ""))


def main():
    with tempfile.TemporaryDirectory(prefix="senko-chat-stream.") as temporary:
        package = Path(temporary)
        target = package / "Tests"
        target.mkdir()
        (package / "Package.swift").write_text('''// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "SenkoChatStreamChecks", platforms: [.macOS(.v13)],
    targets: [.testTarget(name: "ChatStreamTests", path: "Tests")], swiftLanguageModes: [.v5])
''')
        prepare(target)
        subprocess.run(["swift", "test", "--package-path", str(package), "--jobs", "2", *sys.argv[1:]], check=True)


if __name__ == "__main__":
    main()
