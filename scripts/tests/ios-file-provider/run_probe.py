#!/usr/bin/env python3
"""Run original or shipped File Provider code against the same isolated native probe."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
DEV = Path('/Applications/Xcode.app/Contents/Developer')
REF = 'a76fc1805edde5057d7013e080df3f40ce6d7431'
NAMES = {'FileProviderItem': 'ProviderFileRecord', 'FileProviderEnumerator': 'ProviderDirectoryEnumerator',
         'AppGroupChangeWatcher': 'ProviderDirectoryWatcher', 'FPSyncTraceLog': 'ProviderSyncTrace'}
PROBES = {'items': 'Item', 'enumeration': 'Enumeration', 'retention': 'Retention', 'upgrade': 'Upgrade',
          'trace': 'Trace', 'watch': 'Watch', 'missing-watch': 'MissingWatch', 'dynamic-watch': 'DynamicWatch'}

def sha(data):
    return hashlib.sha256(data).hexdigest()

def normalize(value, root):
    if isinstance(value, str):
        return value.replace(str(root), '<ROOT>')
    if isinstance(value, list):
        return [normalize(x, root) for x in value]
    if isinstance(value, dict):
        return {k: normalize(v, root) for k, v in value.items()}
    return value

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('domain', choices=PROBES)
    parser.add_argument('--original', action='store_true')
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    probe = HERE / (PROBES[args.domain] + 'Probe.swift')
    watcher = args.domain in {'watch', 'missing-watch', 'dynamic-watch'}
    units = ['AppGroupChangeWatcher'] if watcher else ['FPSyncTraceLog'] if args.domain == 'trace' else ['FileProviderItem']
    if args.domain in {'enumeration', 'retention', 'upgrade'}:
        units += ['FileProviderEnumerator', 'FileProviderRules', 'FileProviderDisk']
    fixtures = [probe]
    if watcher:
        fixtures.append(HERE / 'WatchServices.swift')
    elif args.domain != 'trace':
        fixtures.append(ROOT / 'scripts/tests/FileProviderTestSupport.swift')
    receipt = {'original': args.original, 'originalRef': REF, 'started_at': time.time(),
               'sources': {}, 'fixtures': {str(p.relative_to(ROOT)): sha(p.read_bytes()) for p in fixtures}}
    env = os.environ.copy()
    env['TZ'] = 'America/Los_Angeles'
    try:
        with tempfile.TemporaryDirectory(prefix='senko-file-provider-') as temporary:
            sources = []
            for unit in units:
                name = unit if args.original else NAMES.get(unit, unit)
                path = f'src/ios/FileProvider/{name}.swift'
                raw = subprocess.check_output([str(DEV / 'usr/bin/git'), 'show', REF + ':' + path], cwd=ROOT) if args.original else (ROOT / path).read_bytes()
                receipt['sources'][path] = sha(raw)
                transformed = raw
                if args.domain in {'items', 'trace'}:
                    transformed = transformed.replace(b'Date()', b'FixtureClock.now')
                    receipt['clock_substitutions'] = raw.count(b'Date()')
                if watcher or args.domain == 'trace':
                    transformed = re.sub(rb'FileManager\.default\.containerURL\(\s*forSecurityApplicationGroupIdentifier:', b'FixtureContainer.url(forSecurityApplicationGroupIdentifier:', transformed)
                    if args.domain == 'trace':
                        assert transformed != raw and b'FixtureContainer.url' in transformed
                    transformed = re.sub(rb'^import UIKit\s*$', b'', transformed, flags=re.M)
                    transformed = transformed.replace(b'UserDefaults.standard', b'Fixture.defaults')
                source = Path(temporary) / (unit + '.swift')
                source.write_bytes(transformed)
                sources.append(str(source))
            command = [str(DEV / 'Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc'), '-sdk',
                       str(DEV / 'Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk'),
                       '-target', 'arm64-apple-macos15.0', *sources, *map(str, fixtures), '-o', str(out / 'probe')]
            with open('/tmp/senko-compiler.lock', 'a') as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                result = subprocess.run(command, capture_output=True, env=env)
            log = result.stdout + result.stderr
            (out / 'compile.log').write_bytes(log)
            receipt.update(compileExit=result.returncode, compile_log_sha256=sha(log))
            if result.returncode:
                print('\n'.join(line for line in log.decode(errors='replace').splitlines() if ': error:' in line))
                raise SystemExit(result.returncode)
        receipt['executable_sha256'] = sha((out / 'probe').read_bytes())
        if args.domain == 'upgrade':
            seed = HERE / 'upgrade-seed'
            manifest = json.loads((HERE / 'baseline-manifest.json').read_text())['upgrade-seed']
            for name, digest in manifest.items():
                assert sha((seed / name).read_bytes()) == digest
            for folder in ['SenkoFileProvider', 'SenkoConfig']:
                shutil.copytree(seed / folder, out / folder, symlinks=True)
            shutil.copyfile(seed / 'anchors.json', out / 'anchors.json')
            receipt['seed_files'] = manifest
        result = subprocess.run([str(out / 'probe'), str(out)], capture_output=True, timeout=120, env=env)
        (out / 'run.log').write_bytes(result.stdout + result.stderr)
        receipt['runExit'] = result.returncode
        assert result.returncode == 0, 'Probe execution failed; inspect its isolated run log'
        raw = (out / 'observations.json').read_bytes()
        actual = normalize(json.loads(raw), out)
        expected = json.loads((HERE / (args.domain + '-expected.json')).read_text())
        receipt.update(records=len(actual), observations_sha256=sha(raw))
        if args.domain in {'watch', 'dynamic-watch'}:
            # Directory event diagnostic timing is nondeterministic; retain it in the receipt.
            # Signal and domain events, including duplicates and their order, remain exact.
            receipt['diagnostic_deltas'] = {k: {'expected': expected[k], 'actual': actual[k]}
                                            for k in expected if actual[k] != expected[k]}
            def functional(rows):
                return {k: [s for s in values if s.startswith(('domain:', 'signal:'))] for k, values in rows.items()}
            assert functional(actual) == functional(expected), 'Signal sequence differs'
        else:
            assert actual == expected, 'Frozen observable contract differs'
        receipt['passed'] = True
        print(f'PASS: {args.domain}: {len(actual)} frozen records')
    finally:
        receipt['finished_at'] = time.time()
        (out / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')

if __name__ == '__main__':
    main()
