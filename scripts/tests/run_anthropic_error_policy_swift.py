#!/usr/bin/env python3
"""Compile actual Anthropic error methods, body storage, policy and LLMError without SDKs."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[2]
IOS = REPO / "src/ios"


def prepare(target):
    shutil.copy(IOS / "SenkoProviders/Transport/LLMError.swift", target)
    policy = IOS / "Providers/Anthropic/AnthropicErrorPolicy.swift"
    if policy.exists():
        shutil.copy(policy, target)
    replacement = IOS / "SenkoProviders/Anthropic/AnthropicProvider.swift"
    source = (replacement if replacement.exists() else IOS / "Providers/Anthropic/AnthropicProvider.swift").read_text()
    start = source.index("    func mapError(_ error: Error) -> LLMError {")
    end = source.rindex("\n}") if replacement.exists() else source.index("\n}\n\n// MARK: - Mapping Helpers", start)
    # Only construction is stubbed. All error methods are extracted verbatim.
    provider = 'import Foundation\nfinal class AnthropicProvider {\n    init(apiKey: String) {}\n'
    provider += source[start:end] + "\n}\n"
    (target / "ProviderErrorAdapter.swift").write_text(provider)
    shutil.copy(IOS / "SenkoProviders/Diagnostics/LastAPIErrorBody.swift", target)
    tests = IOS / "SenkoTests/AnthropicErrorPolicyTests.swift"
    (target / tests.name).write_text(tests.read_text().replace("@testable import Senko", "").replace("Senko.LLMError", "LLMError"))


def main():
    with tempfile.TemporaryDirectory(prefix="senko-anthropic-errors.") as temporary:
        package = Path(temporary)
        target = package / "Tests"
        target.mkdir()
        (package / "Package.swift").write_text('''// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "SenkoAnthropicErrorChecks", platforms: [.macOS(.v13)],
    targets: [.testTarget(name: "ErrorTests", path: "Tests")], swiftLanguageModes: [.v5])
''')
        prepare(target)
        subprocess.run(["swift", "test", "--package-path", str(package), "--jobs", "2", *sys.argv[1:]], check=True)


if __name__ == "__main__":
    main()
