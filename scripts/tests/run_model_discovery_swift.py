#!/usr/bin/env python3
"""Compile complete production discovery adapters with real model/error/URL types."""
from pathlib import Path
import argparse
import shutil
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[2]
IOS = REPO / "src/ios"


def prepare(target, baseline_ref=None):
    for name in ["LiveModelDiscovery", "ModelDiscoveryCache"]:
        shutil.copy(IOS / "Providers" / (name + ".swift"), target)
    for path in (IOS / "SenkoProviders/Discovery").glob("*.swift"):
        shutil.copy(path, target)
    if baseline_ref:
        (target / "SubscriptionModelCatalogs.swift").unlink()
        for name in ["OpenAI/OpenAIModelsAPI", "Anthropic/AnthropicModelsAPI", "Gemini/GeminiModelsAPI",
                     "Antigravity/AntigravityModelsAPI", "OpenRouter/OpenRouterModelsAPI", "xAI/xAIModelsAPI", "Kimi/KimiModelsAPI"]:
            (target / (Path(name).name + ".swift")).write_text(subprocess.check_output(
                ["git", "show", baseline_ref + ":src/ios/Providers/" + name + ".swift"], cwd=REPO, text=True))
    shutil.copy(IOS / "SenkoProviders/Models/ProviderModelCapabilities.swift", target)
    shutil.copy(IOS / "SenkoProviders/Models/LLMModel.swift", target)
    shutil.copy(IOS / "SenkoProviders/Models/BuiltInModels.swift", target)
    shutil.copy(IOS / "SenkoProviders/Thinking/ThinkingLevelCatalog.swift", target)
    for name in ["LLMError", "URLBuilding"]:
        shutil.copy(IOS / f"SenkoProviders/Transport/{name}.swift", target)
    (target / "OwnerStubs.swift").write_text('''import Foundation
func AppLocalized(_ text: String, comment: String = "") -> String { text }
// Unrelated owners only. Discovery tests inject enrichment and transport.
enum ModelsDevAPI {
    static func enrichModel(_ model: LLMModel) -> LLMModel { model }
    static func enrichModels(_ models: [LLMModel]) -> [LLMModel] { models }
}
enum AntigravityOAuthManager {
    static let cloudCodeBaseURLs = ["https://daily-cloudcode-pa.sandbox.googleapis.com", "https://cloudcode-pa.googleapis.com"]
}
''')
    shutil.copy(IOS / "SenkoTests/TestSupport_AppLogger.swift", target)
    source = IOS / "SenkoTests/ModelDiscoveryTests.swift"
    # Native tests must qualify the app error because SenkoTests also compiles
    # its own LLMError. Here all actual production sources share one module.
    (target / source.name).write_text(source.read_text()
        .replace("@testable import Senko", "")
        .replace("Senko.LLMError", "LLMError"))

    for name in ["OpenAIModelDiscoveryTests", "ProviderDiscoveryCatalogTests"]:
        source = IOS / "SenkoTests" / (name + ".swift")
        (target/source.name).write_text(source.read_text().replace("@testable import Senko", "").replace("Senko.LLMError", "LLMError"))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--baseline-ref")
    options, remaining = parser.parse_known_args()
    with tempfile.TemporaryDirectory(prefix="senko-model-discovery.") as temporary:
        package = Path(temporary)
        target = package / "Tests"
        target.mkdir()
        (package / "Package.swift").write_text('''// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "SenkoDiscoveryChecks", platforms: [.macOS(.v13)],
    targets: [.testTarget(name: "DiscoveryTests", path: "Tests")], swiftLanguageModes: [.v5])
''')
        prepare(target, baseline_ref=options.baseline_ref)
        result = subprocess.run(["swift", "test", "--package-path", str(package), "--jobs", "2", *remaining], capture_output=True, text=True)
        if result.returncode:
            with tempfile.NamedTemporaryFile(mode="w", prefix="senko-discovery-failure-", suffix=".log", delete=False) as log:
                log.write(result.stdout + result.stderr)
            print("Full output saved to " + log.name)
        for line in (result.stdout + result.stderr).splitlines():
            if ("Test " in line or "Executed " in line or ": error:" in line or line.startswith("error:") or line.startswith("ENDPOINT ")) and "|" not in line:
                print(line)
        raise SystemExit(result.returncode)


if __name__ == "__main__":
    main()
