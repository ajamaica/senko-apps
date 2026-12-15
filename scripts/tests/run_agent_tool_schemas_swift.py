#!/usr/bin/env python3
"""Run the production schema encoder with the app's canonical tool declarations."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[2]
IOS = REPO / "src/ios"


def prepare(target):
    shutil.copy(IOS / "Providers/AgentToolJSONEncoder.swift", target)
    shutil.copy(IOS / "SenkoProviders/Models/AgentTools.swift", target)
    source = IOS / "SenkoTests/AgentToolJSONEncoderTests.swift"
    (target / source.name).write_text(source.read_text().replace("@testable import Senko", ""))


def main():
    with tempfile.TemporaryDirectory(prefix="senko-tool-schemas.") as temporary:
        package = Path(temporary)
        target = package / "Tests"
        target.mkdir()
        (package / "Package.swift").write_text('''// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "SenkoToolSchemaChecks", platforms: [.macOS(.v13)],
    targets: [.testTarget(name: "SchemaTests", path: "Tests")], swiftLanguageModes: [.v5])
''')
        prepare(target)
        subprocess.run(["swift", "test", "--package-path", str(package), "--jobs", "2", *sys.argv[1:]], check=True)


if __name__ == "__main__":
    main()
