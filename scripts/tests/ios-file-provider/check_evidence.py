#!/usr/bin/env python3
"""Verify frozen original observations and the exact shipped source receipts."""
import gzip
import hashlib
import json
from pathlib import Path
import subprocess

from run_probe import normalize

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
GIT = '/Applications/Xcode.app/Contents/Developer/usr/bin/git'
FROZEN = '682111b6d'

def sha(data):
    return hashlib.sha256(data).hexdigest()

def frozen(path):
    relative = str(path.relative_to(ROOT))
    original = subprocess.check_output([GIT, 'show', FROZEN + ':' + relative], cwd=ROOT)
    assert path.read_bytes() == original, relative

manifest = json.loads((HERE / 'baseline-manifest.json').read_text())
frozen(HERE / 'baseline-manifest.json')
total = 0
for domain, entry in manifest.items():
    if domain == 'upgrade-seed':
        for name, digest in entry.items():
            assert sha((HERE / 'upgrade-seed' / name).read_bytes()) == digest
        continue
    expected_path = HERE / (domain + '-expected.json')
    frozen(expected_path)
    expected = json.loads(expected_path.read_text())
    assert sha(expected_path.read_bytes()) == entry['sha256']
    assert len(expected) == entry['records']
    for suffix in ['', '-replay']:
        receipt_path = HERE / (domain + '-original' + suffix + '-receipt.json')
        frozen(receipt_path)
        receipt = json.loads(receipt_path.read_text())
        raw = gzip.decompress((HERE / (domain + '-original' + suffix + '-raw.json.gz')).read_bytes())
        assert sha(raw) == receipt['observations_sha256']
        assert receipt['compileExit'] == receipt['runExit'] == 0
        assert normalize(json.loads(raw), receipt['normalizationRoot']) == expected
    receipt = json.loads((HERE / (domain + '-replacement-receipt.json')).read_text())
    assert receipt['passed'] and receipt['compileExit'] == receipt['runExit'] == 0
    for name, digest in {**receipt['sources'], **receipt['fixtures']}.items():
        assert sha((ROOT / name).read_bytes()) == digest, name
    raw = gzip.decompress((HERE / (domain + '-replacement-raw.json.gz')).read_bytes())
    assert sha(raw) == receipt['observations_sha256']
    actual = normalize(json.loads(raw), receipt['normalizationRoot'])
    assert len(actual) == receipt['records'] == entry['records']
    if domain in {'watch', 'dynamic-watch'}:
        def signals(rows):
            return {k: [s for s in values if s.startswith(('domain:', 'signal:'))] for k, values in rows.items()}
        assert signals(actual) == signals(expected)
        assert receipt['diagnostic_deltas'] == {k: {'expected': expected[k], 'actual': actual[k]}
                                                for k in expected if actual[k] != expected[k]}
    else:
        assert actual == expected
    total += receipt['records']

existing = json.loads((HERE / 'existing-receipt.json').read_text())
assert existing['compileExit'] == existing['runExit'] == 0 and existing['tests'] == 8
for name, digest in existing['sources'].items():
    assert sha((ROOT / name).read_bytes()) == digest
extension = json.loads((HERE / 'extension-receipt.json').read_text())
assert extension['returncode'] == 0
assert any('Executed 32 tests, with 0 failures' in line for line in extension['summary'])
assert any('Executed 1 test, with 0 failures' in line for line in extension['summary'])
for name, digest in extension['sources'].items():
    assert sha((ROOT / name).read_bytes()) == digest, name
print(f'PASS: {total} frozen native records, 8 enumeration tests, 32 extension tests, 1 full-disk test')
