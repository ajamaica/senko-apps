#!/usr/bin/env python3
"""Compile actual thinking policy code without the providers' network/UI dependencies."""
from pathlib import Path
import argparse
import shutil
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[2]
IOS = REPO / "src/ios"


def member(source, declaration):
    """These production members have four-space indentation and their own closing line."""
    start = source.index("    " + declaration)
    end = source.index("\n    }", start) + len("\n    }")
    return source[start:end]


def without_member(source, declaration):
    return source.replace(member(source, declaration), "")


def prepare(target, resolver_source=None, baseline_ref=None):
    def source_for(name, original):
        replacement = IOS / 'SenkoProviders/Thinking' / (name + '.swift')
        if baseline_ref and name in ['ThinkingRule', 'ThinkingWireFormat', 'ThinkingRuleCoding', 'ThinkingRuleResolver', 'ThinkingLevelCatalog']:
            return subprocess.check_output(['git', 'show', baseline_ref + ':' + str(original.relative_to(REPO))], cwd=REPO, text=True)
        if replacement.exists(): return replacement.read_text()
        return original.read_text() if original.exists() else None
    model = "\n".join((IOS / "SenkoProviders/Models" / (name + ".swift")).read_text() for name in ["ProviderModelCapabilities", "LLMModel", "BuiltInModels"])
    shutil.copy(IOS / "SenkoProviders/Models/ModelEntry.swift", target)
    # Only localized display strings and the app-store display adapter are excluded.
    # Model capabilities, wire-tier mappings, rules and their persistence use real code.
    model = without_member(model, "var displayName: String {")
    (target / "LLMModel.swift").write_text(model)
    for name in ["ThinkingRule", "ThinkingWireFormat", "ThinkingRuleCoding", "ThinkingRuleResolver",
                 "ThinkingEmission", "ThinkingNativePolicy", "ThinkingRuleCache", "ThinkingContext"]:
        source = IOS / f"Providers/Thinking/{name}.swift"
        if baseline_ref and name in ['ThinkingRuleCache', 'ThinkingContext']: continue
        text = resolver_source if name == "ThinkingRuleResolver" and resolver_source is not None else source_for(name, source)
        if text is None: continue
        if name == "ThinkingRuleCoding":
            for declaration in ["var displaySummary: String {", "var displayText: String {"]:
                text = without_member(text, declaration)
        if name == "ThinkingRuleResolver":
            text = without_member(text, "static func builtInRulesForDisplay(instanceId: String) -> [ThinkingRule] {")
            text = text.replace("    @MainActor\n", "")
        (target / source.name).write_text(text)
    for name in ["ThinkingLevelCatalog", "ModelsDevAPI", "ModelReleaseIndex", "ModelsDevCatalog", "ModelsDevStore"]:
        source = IOS / (f"SenkoProviders/Catalog/{name}.swift" if name in ["ModelsDevAPI", "ModelReleaseIndex"] else f"Providers/{name}.swift")
        text = source_for(name, source)
        if text is not None: (target / source.name).write_text(text)
    helpers = {
        "OpenAI/OpenAIAgentProvider": ["reasoningEffort", "injectThinkingParams", "wireEffort", "clampEffort"],
        "Anthropic/AnthropicAgentProvider": ["thinkingBudget", "thinkingEffort"],
        "Anthropic/AnthropicProvider": ["parseClaudeVersion", "modelUsesAdaptiveThinking", "modelAcceptsExplicitThinkingDisabled"],
    }
    for path, methods in helpers.items():
        source = IOS / f"SenkoProviders/{path}.swift"
        if not source.exists(): source = IOS / f"Providers/{path}.swift"
        text = source.read_text()
        name = path.split("/")[-1]
        declarations = "\n\n".join(member(text, f"static func {method}(") for method in methods)
        (target / f"{name}.swift").write_text(f"import Foundation\nenum {name} {{\n{declarations}\n}}\n")
    shutil.copy(IOS / "SenkoTests/TestSupport_AppLogger.swift", target)
    (target / "ThinkingLogger.swift").write_text('let thinkingLogger = AppLogger(category: "Thinking")\n')
    for name in ["ThinkingWireGoldenSnapshotTests", "ThinkingWireGeminiAnthropicSnapshotTests",
                 "ThinkingRulesRegressionTests", "ThinkingRulePersistenceTests", "ThinkingResolutionTests"]:
        source = IOS / f"SenkoTests/{name}.swift"
        if source.exists():
            # No expected values or assertions are transformed.
            text = source.read_text().replace("@testable import Senko", "")
            (target / source.name).write_text("import CoreFoundation\n" + text)


    shutil.copy(IOS / 'SenkoProviders/Models/SessionModelBinding.swift', target)
    characterization = (IOS / 'SenkoTests/Characterization/Providers/ThinkingRuleCharacterizationTests.swift').read_text()
    characterization = without_member(characterization, 'func testRuleStorageRoundTripAndRawRow() async throws {')
    (target / 'ThinkingRuleCharacterizationTests.swift').write_text(characterization.replace('@testable import Senko', ''))
    (target / 'CharacterizationBoundary.swift').write_text('import XCTest\nenum CharGolden { static func assertEqual(_ actual: String, _ expected: String, _ name: String, file: StaticString = #filePath, line: UInt = #line) { XCTAssertEqual(actual, expected, name, file: file, line: line) } }\n')

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--baseline-ref')
    options, remaining = parser.parse_known_args()
    with tempfile.TemporaryDirectory(prefix="senko-thinking.") as temporary:
        package = Path(temporary)
        target = package / "Tests"
        target.mkdir()
        (package / "Package.swift").write_text('''// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "SenkoThinkingChecks", platforms: [.macOS(.v13)],
    targets: [.testTarget(name: "ThinkingTests", path: "Tests")], swiftLanguageModes: [.v5])
''')
        prepare(target, baseline_ref=options.baseline_ref)
        result = subprocess.run(["swift", "test", "--package-path", str(package), "--jobs", "2", *remaining], capture_output=True, text=True)
        if result.returncode:
            with tempfile.NamedTemporaryFile(mode="w", prefix="senko-thinking-failure-", suffix=".log", delete=False) as log:
                log.write(result.stdout + result.stderr)
            print("Full compiler/test output saved to " + log.name)
        for line in (result.stdout + result.stderr).splitlines():
            if ('Test ' in line or 'Executed ' in line or ': error:' in line or line.startswith('error:')) and '|' not in line: print(line)
        raise SystemExit(result.returncode)


if __name__ == "__main__":
    main()
