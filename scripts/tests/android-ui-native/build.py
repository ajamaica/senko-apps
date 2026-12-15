#!/usr/bin/env python3
"""Build one declarative Android UI suite with private opaque source staging."""
import argparse
import json
from pathlib import Path
import subprocess

from native import APK, ROOT, environment, plan, sha


def build(suite, output, original, gradle, java_home=None, android_home=None):
    if output.exists():
        raise ValueError('Build output must not exist')
    _, files, identity, build_id = plan(suite, original)
    output.mkdir(parents=True)
    for name, data in files.items():
        path = output / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    # Preserve a reviewable manifest even when a native compiler rejects the fixture.
    (output / 'input-manifest.json').write_text(json.dumps({'identity': identity, 'buildId': build_id}, indent=2) + '\n')
    with (output / 'build.log').open('w') as log:
        result = subprocess.run([str(gradle), '-p', str(output), ':app:assembleDebug', '--console=plain'],
                                env=environment(java_home, android_home), stdout=log, stderr=subprocess.STDOUT)
    if result.returncode:
        for line in (output / 'build.log').read_text(errors='replace').splitlines():
            if line.startswith(('e: file:', 'FAILURE:', 'BUILD FAILED')) or (line.startswith('> Task ') and 'FAILED' in line):
                print(line)
        raise RuntimeError('Native build failed; private log: ' + str(output / 'build.log'))
    metadata = {'identity': identity, 'buildId': build_id, 'apkSha256': sha((output / APK).read_bytes()),
                'checkout': subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()}
    (output / 'build.json').write_text(json.dumps(metadata, indent=2) + '\n')
    print(json.dumps({'apk': str(output / APK), 'buildId': build_id, 'original': original}))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--suite', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--original', action='store_true')
    parser.add_argument('--gradle', type=Path, default=ROOT / 'src/android/gradlew')
    parser.add_argument('--java-home', type=Path)
    parser.add_argument('--android-home', type=Path)
    args = parser.parse_args()
    build(args.suite.resolve(), args.output.resolve(), args.original, args.gradle, args.java_home, args.android_home)
