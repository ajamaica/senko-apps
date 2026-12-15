#!/usr/bin/env python3
"""Run Anthropic wire tests with the pinned SDK and isolated app boundaries."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--sdk-path', type=Path, default=os.environ.get('SENKO_SWIFT_ANTHROPIC_PATH'))
parser.add_argument('--ref', help='Compile original Anthropic bodies from this revision opaquely')
args, remaining = parser.parse_known_args()
root = Path(__file__).resolve().parents[3]
ios = root / 'src/ios'
here = Path(__file__).resolve().parent
if args.sdk_path is None:
    candidates = sorted((Path.home() / 'Library/Developer/Xcode/DerivedData').glob('*/SourcePackages/checkouts/SwiftAnthropic'))
    if not candidates:
        parser.error('Pass --sdk-path pointing to the SwiftAnthropic checkout from Xcode package resolution')
    args.sdk_path = candidates[-1]
sdk = args.sdk_path.resolve()
pins = json.loads((ios / 'Senko.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved').read_text())['pins']
expected = next(pin['state']['revision'] for pin in pins if pin['identity'].lower() == 'swiftanthropic')
actual = subprocess.check_output(['git', '-C', str(sdk), 'rev-parse', 'HEAD'], text=True).strip()
if actual != expected:
    parser.error('SDK checkout does not match the revision pinned by the app')
subprocess.run(['git', '-C', str(sdk), 'diff', '--quiet', 'HEAD', '--', 'Sources/Anthropic'], check=True)


def member(source, signature):
    start = source.index('    ' + signature)
    end = source.index('\n    }', start) + len('\n    }')
    return source[start:end]


with tempfile.TemporaryDirectory(prefix='senko-anthropic-provider-') as folder:
    package = Path(folder)
    module = package / 'Sources/Senko'
    tests = package / 'Tests/SenkoTests'
    ui = package / 'Sources/UIKit'
    for path in [module, tests, ui]:
        path.mkdir(parents=True)
    (package / 'Package.swift').write_text('''// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "SenkoAnthropicChecks", platforms: [.macOS(.v14)], targets: [
 .target(name: "UIKit"), .target(name: "SwiftAnthropic"),
 .target(name: "Senko", dependencies: ["UIKit", "SwiftAnthropic"]),
 .testTarget(name: "SenkoTests", dependencies: ["Senko", "SwiftAnthropic"], swiftSettings: [.swiftLanguageMode(.v6)])
], swiftLanguageModes: [.v5])
''')
    # Export the committed tree: untracked or ignored Swift files in a local
    # checkout must never become test inputs under a verified revision.
    archive = subprocess.check_output(['git', '-C', str(sdk), 'archive', expected, 'Sources/Anthropic'])
    subprocess.run(['tar', '-xf', '-', '-C', str(package)], input=archive, check=True)
    (package / 'Sources/Anthropic').rename(package / 'Sources/SwiftAnthropic')
    for name in ['Models', 'Transport', 'Thinking', 'Diagnostics']:
        for path in (ios / 'SenkoProviders' / name).glob('*.swift'):
            shutil.copy(path, module)
    for path in (ios / 'Providers/Thinking').glob('*.swift'):
        shutil.copy(path, module)
    original_targets = ['AnthropicProvider.swift', 'AnthropicAgentProvider.swift', 'OAuthHTTPClient.swift']
    for folder in ['Providers/Anthropic', 'SenkoProviders/Anthropic']:
        if args.ref and folder == 'SenkoProviders/Anthropic':
            continue
        for path in (ios / folder).glob('*.swift'):
            if not args.ref or path.name not in original_targets:
                shutil.copy(path, module)
    if args.ref:
        for name in original_targets:
            path = 'src/ios/Providers/Anthropic/' + name
            (module / name).write_text(subprocess.check_output(['git', 'show', args.ref + ':' + path], cwd=root, text=True))
    for name in ['Shared/LLMSessionRegistry.swift', 'SenkoTests/TestSupport_AppLogger.swift']:
        shutil.copy(ios / name, module)
    # Only the replacement adapter's public thinking helpers are needed here.
    source = (ios / 'SenkoProviders/OpenAI/OpenAIAgentProvider.swift').read_text()
    helpers = '\n'.join(member(source, 'static func ' + name + '(') for name in ['reasoningEffort', 'wireEffort', 'clampEffort', 'injectThinkingParams'])
    (module / 'OpenAIAgentProvider.swift').write_text('import Foundation\nenum OpenAIAgentProvider {\n' + helpers + '\n}\n')
    shutil.copy(here.parent / 'openai-provider/Boundaries.swift', module)
    shutil.copy(here / 'UIKit.swift', ui)
    shutil.copy(here / 'HostServices.swift', module)
    (module / 'ProviderCustomization.swift').write_text('enum ProviderCustomizationGenerated { static let anthropicOAuthIdentifierPrompt = "" }\n')
    shutil.copy(ios / 'SenkoTests/Characterization/Providers/ProviderCharSupport.swift', tests)
    (tests / 'CharJSON.swift').write_text('import Foundation\nenum CharJSON { static func object(_ data: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] } }\n')
    for path in (ios / 'SenkoTests/Characterization/Providers').glob('Anthropic*CharacterizationTests.swift'):
        shutil.copy(path, tests)
    for path in here.glob('*Tests.swift'):
        shutil.copy(path, tests)
    result = subprocess.run(['swift', 'test', '--package-path', str(package), '--jobs', '3', *remaining], capture_output=True, text=True)
    if result.returncode:
        with tempfile.NamedTemporaryFile(mode='w', prefix='senko-anthropic-failure-', suffix='.log', delete=False) as log:
            log.write(result.stdout + result.stderr)
        print('Full compiler/test output saved to ' + log.name)
    for line in (result.stdout + result.stderr).splitlines():
        if '|' not in line and (line.startswith(('Test ', 'error:')) or line.lstrip().startswith('Executed ') or re.search(r':\d+(?::\d+)?: error:', line)):
            print(line)
    raise SystemExit(result.returncode)
