#!/usr/bin/env python3
"""Run an isolated native suite and require exact behavior and rendered pixels."""
import argparse
import json
from pathlib import Path
import re
import shlex
import subprocess
import time
import uuid

from native import APK, canonical, environment, sha, validate_build, validate_result


class ObservationUnavailable(RuntimeError):
    """Transport/protocol uncertainty must not be treated as process termination."""


def remote_file(command, package, path):
    quoted = shlex.quote(path)
    script = f'if [ -f {quoted} ]; then printf "SENKO_FILE_V1 PRESENT\\n"; cat {quoted} || exit 9; else printf "SENKO_FILE_V1 ABSENT\\n"; fi'
    result = command('shell', '-T', 'run-as ' + package + ' sh -c ' + shlex.quote(script), check=False)
    if result.returncode:
        raise ObservationUnavailable('ADB could not establish remote file state')
    if result.stdout == b'SENKO_FILE_V1 ABSENT\n':
        return None
    prefix = b'SENKO_FILE_V1 PRESENT\n'
    if not result.stdout.startswith(prefix):
        raise ObservationUnavailable('Remote file response has no authoritative frame')
    return result.stdout[len(prefix):]


def process_pid(command, package):
    script = (f'pids=$(pidof {package} 2>/dev/null); status=$?; '
              'if [ "$status" -eq 1 ]; then printf "SENKO_PROCESS_V1 ABSENT\\n"; '
              'elif [ "$status" -eq 0 ] && [ -n "$pids" ]; then printf "SENKO_PROCESS_V1 LIVE %s\\n" "$pids"; '
              'else printf "SENKO_PROCESS_V1 UNKNOWN\\n"; fi')
    result = command('shell', '-T', script, check=False)
    if result.returncode:
        raise ObservationUnavailable('ADB could not establish remote process state')
    if result.stdout == b'SENKO_PROCESS_V1 ABSENT\n':
        return None
    match = re.fullmatch(rb'SENKO_PROCESS_V1 LIVE ([1-9][0-9]*)\n', result.stdout)
    if not match:
        raise ObservationUnavailable('Remote process presence is unknown or ambiguous')
    return int(match.group(1))


def active_execution(command, package):
    pid = process_pid(command, package)
    if pid is None:
        return None
    data = remote_file(command, package, 'files/native-fixture-active.json')
    stat = remote_file(command, package, f'/proc/{pid}/stat')
    if data is None or stat is None:
        raise ObservationUnavailable('Live fixture has not published verifiable ownership')
    try:
        owner = json.loads(data)
        start = stat.decode().rsplit(') ', 1)[1].split()[19]
        valid = (owner['schema'] == 1 and type(owner['pid']) is int and owner['pid'] == pid
                 and owner['processStart'] == start and re.fullmatch(r'[0-9]+', start)
                 and str(uuid.UUID(owner['runId'])) == owner['runId'] and isinstance(owner['buildId'], str))
    except (ValueError, KeyError, IndexError, TypeError, AttributeError, UnicodeError):
        valid = False
    if not valid:
        raise ObservationUnavailable('Fixture ownership does not match the live process identity')
    return owner


def execute(suite_dir, build, output, serial, record=False, resume_run=None, android_home=None, timeout=90):
    from PIL import Image
    if output.exists():
        raise ValueError('Run output must not exist')
    if timeout <= 0:
        raise ValueError('Observation timeout must be positive')
    suite, metadata = validate_build(build, suite_dir, record)
    baseline = None if record else json.loads((suite_dir / 'baseline.json').read_text())
    output.mkdir(parents=True)
    sdk = environment(android_home=android_home).get('ANDROID_HOME')
    adb = str(Path(sdk) / 'platform-tools/adb') if sdk else 'adb'
    package = suite['package']
    run_id = str(uuid.UUID(resume_run)) if resume_run else str(uuid.uuid4())
    handle = {'runId': run_id, 'serial': serial, 'package': package, 'buildId': metadata['buildId'],
              'build': str(build.resolve()), 'suite': str(suite_dir.resolve())}
    (output / 'handle.json').write_text(json.dumps(handle, indent=2) + '\n')

    def command(*args, check=True):
        return subprocess.run([adb, '-s', serial, *args], capture_output=True, check=check, timeout=30)

    completed = False
    owned = None
    try:
        if not resume_run:
            if process_pid(command, package) is not None:
                raise RuntimeError('Fixture package is already live; inspect/resume its existing run before starting another')
            command('install', '-r', str(build / APK))
            command('shell', 'am', 'start', '-W', '-n', package + '/' + metadata['identity']['activity'], '--es', 'runId', run_id)
        started = time.monotonic()
        result = None
        while time.monotonic() - started < timeout:
            current = active_execution(command, package)
            if current is not None:
                execution = remote_file(command, package, f'files/native-fixture-run-{run_id}.json')
                if current['runId'] != run_id or current['buildId'] != metadata['buildId'] or execution is None or json.loads(execution) != current:
                    raise RuntimeError('Active fixture belongs to another execution; no cleanup will be performed')
                if owned is not None and owned != current:
                    raise RuntimeError('Fixture process identity changed; resume the actual execution before proceeding')
                owned = current
                handle['execution'] = owned
                (output / 'handle.json').write_text(json.dumps(handle, indent=2) + '\n')
            failure = remote_file(command, package, f'files/{run_id}/failure.json')
            if failure is not None:
                json.loads(failure)
                completed = True
                (output / 'failure.json').write_bytes(failure)
                raise RuntimeError('Native fixture reported failure; see ' + str(output / 'failure.json'))
            fetched = remote_file(command, package, f'files/{run_id}/result.json')
            if fetched is not None:
                result = json.loads(fetched)
                completed = True
                break
            if current is None:
                completed = True
                raise RuntimeError('Native fixture exited before reporting observations')
            time.sleep(0.5)
        if result is None:
            raise TimeoutError('Fixture is still live; resume the UUID in handle.json instead of restarting')
        # Save raw evidence even when completeness validation rejects it.
        (output / 'result.json').write_text(json.dumps(result, indent=2, ensure_ascii=False) + '\n')
        validate_result(suite, result, run_id, metadata['buildId'], suite_dir)
        captures = output / 'captures'
        captures.mkdir()
        pixels = {}
        for name in result['captures']:
            data = command('exec-out', 'run-as', package, 'cat', f'files/{run_id}/{name}.png').stdout
            path = captures / (name + '.png')
            path.write_bytes(data)
            with Image.open(path) as image:
                size = [result['environment']['width'], result['environment']['height']]
                if list(image.size) != size:
                    raise ValueError('Capture dimensions differ from native surface: ' + name)
                pixels[name] = {'size': size, 'rgbaSha256': sha(image.convert('RGBA').tobytes())}
        comparable = {'environment': result['environment'], 'observations': result['observations'], 'pixels': pixels}
        (output / 'comparable.json').write_text(json.dumps(comparable, indent=2, ensure_ascii=False) + '\n')
        (output / 'build.json').write_text(json.dumps(metadata, indent=2) + '\n')
        if baseline is not None and canonical(comparable) != canonical(baseline):
            different = [key for key in comparable if canonical(comparable[key]) != canonical(baseline.get(key))]
            raise ValueError('Native comparison differs: ' + ', '.join(different))
        print(json.dumps({'observations': len(result['observations']), 'captures': len(pixels), 'matches': not record, 'output': str(output)}))
        return comparable
    finally:
        # A timeout/transient transport failure is not evidence that execution ended.
        if completed:
            cleanup = {'status': 'not_owned'}
            try:
                current = active_execution(command, package)
                if current is None:
                    cleanup['status'] = 'absent'
                elif owned is not None and current == owned:
                    command('shell', 'am', 'force-stop', package)
                    cleanup['status'] = 'stopped'
                else:
                    cleanup['status'] = 'ownership_changed'
            except (ObservationUnavailable, subprocess.SubprocessError):
                cleanup['status'] = 'unknown'
            (output / 'cleanup.json').write_text(json.dumps(cleanup) + '\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--suite', type=Path, required=True)
    parser.add_argument('--build', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--serial', default='emulator-5554')
    parser.add_argument('--record', action='store_true')
    parser.add_argument('--resume-run')
    parser.add_argument('--android-home', type=Path)
    parser.add_argument('--timeout', type=float, default=90)
    args = parser.parse_args()
    execute(args.suite.resolve(), args.build.resolve(), args.output.resolve(), args.serial,
            args.record, args.resume_run, args.android_home, args.timeout)
