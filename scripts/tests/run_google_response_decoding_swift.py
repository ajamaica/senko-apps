#!/usr/bin/env python3
"""Exercise the production Google decoder with the app's actual response/event types."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[2]
IOS = REPO / "src/ios"


def prepare(target):
    decoder = IOS / "Providers/Gemini/GoogleResponseDecoder.swift"
    assert decoder.exists(), "Production GoogleResponseDecoder is not implemented"
    shutil.copy(decoder, target)
    shutil.copy(IOS / "SenkoProviders/Models/LLMMessages.swift", target)
    source = (IOS / "Providers/Gemini/GeminiProvider.swift").read_text()
    start = source.index("enum GeminiStreamEvent {")
    end = source.index("// MARK: - Gemini Conversation Builder", start)
    (target / "GeminiStreamEvent.swift").write_text("import Foundation\n" + source[start:end])
    source = IOS / "SenkoTests/GoogleResponseDecoderTests.swift"
    (target / source.name).write_text(source.read_text().replace("@testable import Senko", ""))


def main():
    with tempfile.TemporaryDirectory(prefix="senko-google-decoding.") as temporary:
        package = Path(temporary)
        target = package / "Tests"
        target.mkdir()
        (package / "Package.swift").write_text('''// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "SenkoGoogleChecks", platforms: [.macOS(.v13)],
    targets: [.testTarget(name: "GoogleTests", path: "Tests")], swiftLanguageModes: [.v5])
''')
        prepare(target)
        subprocess.run(["swift", "test", "--package-path", str(package), "--jobs", "2", *sys.argv[1:]], check=True)


if __name__ == "__main__":
    main()
