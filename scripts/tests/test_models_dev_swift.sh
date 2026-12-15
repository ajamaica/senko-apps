#!/usr/bin/env bash
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/../.." && pwd)"
package_dir="$(mktemp -d "${TMPDIR:-/tmp}/senko-models-dev.XXXXXX")"
trap 'rm -rf "$package_dir"' EXIT
mkdir -p "$package_dir/Tests"
cat > "$package_dir/Package.swift" <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "SenkoModelsDevChecks",
    platforms: [.macOS(.v13)],
    targets: [.testTarget(name: "CatalogTests", path: "Tests")],
    swiftLanguageModes: [.v5]
)
SWIFT
for source in ModelsDevAPI ModelsDevCatalog ModelsDevStore ModelReleaseIndex; do
    source_file="$repo_dir/src/ios/Providers/$source.swift"
    if [ ! -f "$source_file" ]; then source_file="$repo_dir/src/ios/SenkoProviders/Catalog/$source.swift"; fi
    if [ "$source" = "ModelsDevAPI" ] && [ ! -f "$source_file" ]; then source_file="$repo_dir/src/ios/SenkoProviders/Catalog/CatalogSnapshotAccess.swift"; fi
    cp "$source_file" "$package_dir/Tests/"
done
# Compile complete production model declarations without session/provider wiring.
python3 - "$repo_dir" "$package_dir" <<'PY'
from pathlib import Path
import sys
repo,package=map(Path,sys.argv[1:])
names = ['SenkoProviders/Models/' + name for name in ['ProviderModelCapabilities', 'LLMModel', 'BuiltInModels', 'ModelEntry']] + ['SenkoProviders/Thinking/ThinkingLevelCatalog']
s = '\n'.join((repo/'src/ios'/(name+'.swift')).read_text() for name in names)
s += '\nfunc AppLocalized(_ text: String, comment: String = "") -> String { text }\n'
(package/'Tests/LLMModel.swift').write_text(s)
PY
for source in ModelsDevCatalogTests ModelsDevStoreTests ModelRankingTests TestSupport_AppLogger; do
    sed '/@testable import Senko/d' "$repo_dir/src/ios/SenkoTests/$source.swift" > "$package_dir/Tests/$source.swift"
done
SENKO_CATALOG_FIXTURE="$repo_dir/src/ios/Resources/models-dev-api.json" swift test --package-path "$package_dir" --jobs 2 "$@"
