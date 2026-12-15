import copy
import io
import json
from pathlib import Path
import subprocess
import tempfile
import shlex
import uuid
import unittest
from unittest.mock import patch

from native import APK, canonical, declaration_slice, environment, load_suite, plan, sha, validate_build, validate_result
from run import ObservationUnavailable, execute, process_pid


class BuildEvidenceTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.suite_dir = self.root / 'suite'
        self.suite_dir.mkdir()
        self.original = b'package fixture\nclass Original\n'
        self.dependency = b'const val KEY = "fixture"\nprivate val unused = 0\nfun read() = KEY\n'
        for name, data in {'src/Original.kt': self.original, 'src/Boundary.kt': self.dependency,
                           'res/font/test.ttf': b'font-fixture'}.items():
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        subprocess.run(['git', 'init', '-q', str(self.root)], check=True)
        subprocess.run(['git', 'add', '.'], cwd=self.root, check=True)
        subprocess.run(['git', '-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid',
                        '-c', 'commit.gpgsign=false', 'commit', '-qm', 'Pinned fixture'], cwd=self.root, check=True)
        ref = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=self.root, text=True).strip()
        (self.root / 'src/Replacement.kt').write_bytes(b'package fixture\nclass Replacement\n')
        (self.suite_dir / 'Fixture.kt').write_text('package fixture.checks\nclass FixtureActivity\n')
        (self.suite_dir / 'contracts.py').write_text('def validate_result(result):\n    if result["observations"]["case"]["count"] != 2: raise ValueError("incomplete case")\n')
        self.suite = {
            'schema': 1, 'name': 'Synthetic', 'package': 'fixture.checks', 'namespace': 'fixture.resources', 'ref': ref,
            'fixtureSources': ['Fixture.kt'],
            'sources': [{'path': 'src/Original.kt', 'sha256': sha(self.original), 'replacement': 'src/Replacement.kt'}],
            'opaqueDependencies': [{'path': 'src/Boundary.kt', 'sha256': sha(self.dependency),
                                    'target': 'Boundary.kt', 'ranges': [[1, 1], [3, 3]], 'prefix': 'package fixture\n'}],
            'resources': [{'path': 'res/font/test.ttf', 'sha256': sha(b'font-fixture'), 'target': 'font/test.ttf'}],
            'maven': ['androidx.compose.material3:material3-android:1.3.2'],
            'observations': ['case'], 'captures': ['screen'], 'validator': 'contracts.py',
        }
        self.write_suite()

    def write_suite(self):
        (self.suite_dir / 'suite.json').write_text(json.dumps(self.suite))

    def stage(self, original=True):
        build = self.root / ('original-build' if original else 'replacement-build')
        _, files, identity, build_id = plan(self.suite_dir, original, self.root)
        build.mkdir()
        for name, data in files.items():
            path = build / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        apk = build / APK
        apk.parent.mkdir(parents=True)
        apk.write_bytes(b'synthetic-apk')
        metadata = {'identity': identity, 'buildId': build_id, 'apkSha256': sha(apk.read_bytes())}
        (build / 'build.json').write_text(json.dumps(metadata))
        return build, metadata

    def test_staged_original_and_replacement_are_bound_to_their_inputs(self):
        for original in (True, False):
            build, metadata = self.stage(original)
            _, validated = validate_build(build, self.suite_dir, original, self.root)
            self.assertEqual(validated, metadata)
        with self.assertRaisesRegex(ValueError, 'Only pinned originals'):
            validate_build(self.root / 'replacement-build', self.suite_dir, True, self.root)
        (self.root / 'src/Replacement.kt').write_bytes(b'changed candidate')
        with self.assertRaisesRegex(ValueError, 'identity changed'):
            validate_build(self.root / 'replacement-build', self.suite_dir, False, self.root)

    def test_resource_dependency_source_and_apk_tampering_are_rejected(self):
        build, _ = self.stage()
        names = ['app/src/main/java/targets/Original.kt', 'app/src/main/java/dependencies/Boundary.kt',
                 'app/src/main/res/font/test.ttf', 'app/src/main/java/fixture/Identity.kt',
                 'app/src/main/java/fixture/Fixture.kt', 'app/build.gradle', APK]
        for name in names:
            path = build / name
            before = path.read_bytes()
            path.write_bytes(before + b' changed')
            with self.subTest(name=name), self.assertRaises(ValueError):
                validate_build(build, self.suite_dir, True, self.root)
            path.write_bytes(before)

    def test_extra_native_source_and_missing_resource_are_rejected(self):
        build, _ = self.stage()
        extra = build / 'app/src/main/java/Unrecorded.java'
        extra.write_text('class Unrecorded {}')
        with self.assertRaisesRegex(ValueError, 'inventory changed'):
            validate_build(build, self.suite_dir, True, self.root)
        extra.unlink()
        (build / 'app/src/main/res/font/test.ttf').unlink()
        with self.assertRaises(FileNotFoundError):
            validate_build(build, self.suite_dir, True, self.root)

    def test_identity_and_suite_validator_tampering_are_rejected(self):
        build, metadata = self.stage()
        wrong = copy.deepcopy(metadata)
        wrong['buildId'] = 'other'
        (build / 'build.json').write_text(json.dumps(wrong))
        with self.assertRaises(ValueError):
            validate_build(build, self.suite_dir, True, self.root)
        (build / 'build.json').write_text(json.dumps(metadata))
        (self.suite_dir / 'contracts.py').write_text('def validate_result(result): pass\n')
        with self.assertRaises(ValueError):
            validate_build(build, self.suite_dir, True, self.root)

    def test_bad_pins_ranges_paths_and_duplicate_destinations_are_rejected(self):
        original = copy.deepcopy(self.suite)
        mutations = [
            lambda s: s['sources'][0].update(sha256='0' * 64),
            lambda s: s['opaqueDependencies'][0].update(ranges=[[0, 1]]),
            lambda s: s['opaqueDependencies'][0].update(ranges=[[1, 2], [2, 3]]),
            lambda s: s['sources'][0].update(target='../escape.kt'),
            lambda s: s['sources'].append(copy.deepcopy(s['sources'][0])),
            lambda s: s.update(package='com.usesenko.app'),
        ]
        for mutation in mutations:
            self.suite = copy.deepcopy(original)
            mutation(self.suite)
            self.write_suite()
            with self.assertRaises(ValueError):
                plan(self.suite_dir, True, self.root)
        self.assertEqual(declaration_slice(self.dependency, [[1, 1], [3, 3]], 'package fixture\n'),
                         b'package fixture\nconst val KEY = "fixture"\n\nfun read() = KEY\n\n')

    def test_nested_declaration_suffix_is_staged_and_identity_bound(self):
        _, _, previous, _ = plan(self.suite_dir, True, self.root)
        entry = self.suite['opaqueDependencies'][0]
        entry.update(prefix='package fixture\nclass Boundary {\n', suffix='}\n')
        self.write_suite()
        _, files, identity, _ = plan(self.suite_dir, True, self.root)
        expected = b'package fixture\nclass Boundary {\nconst val KEY = "fixture"\n\nfun read() = KEY\n\n}\n'
        target = 'app/src/main/java/dependencies/Boundary.kt'
        self.assertEqual(files[target], expected)
        self.assertEqual(identity['artifacts'][target], sha(expected))
        self.assertNotEqual(previous['inputs']['suite.json'], identity['inputs']['suite.json'])
        self.assertNotEqual(previous['artifacts'][target], identity['artifacts'][target])
        entry['suffix'] = 42
        self.write_suite()
        with self.assertRaises(ValueError):
            plan(self.suite_dir, True, self.root)

    def test_caller_and_explicit_toolchains_are_preserved(self):
        configured = {'JAVA_HOME': '/custom/java', 'ANDROID_HOME': '/custom/android', 'PATH': '/tools'}
        self.assertEqual(environment(values=configured), configured)
        overridden = environment('/selected/java', '/selected/android', {**configured, 'ANDROID_SDK_ROOT': '/old'})
        self.assertEqual(overridden['JAVA_HOME'], '/selected/java')
        self.assertEqual(overridden['ANDROID_HOME'], '/selected/android')
        self.assertEqual(overridden['ANDROID_SDK_ROOT'], '/selected/android')
        self.assertEqual(configured['ANDROID_HOME'], '/custom/android')
        self.assertEqual(environment(values={'JAVA_HOME': '/jdk', 'ANDROID_SDK_ROOT': '/sdk'})['ANDROID_HOME'], '/sdk')

    def test_custom_manifest_is_bound_and_must_declare_the_fixture_activity(self):
        manifest = self.suite_dir / 'FixtureManifest.xml'
        data = b'''<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application>
<activity android:name="fixture.checks.FixtureActivity" android:exported="true"/>
<provider android:name="androidx.core.content.FileProvider" android:authorities="fixture.checks.fileprovider" android:exported="false" android:grantUriPermissions="true"/>
</application></manifest>'''
        manifest.write_bytes(data)
        self.suite['fixtureManifest'] = manifest.name
        self.write_suite()
        build, metadata = self.stage()
        self.assertIn(b'fixture.checks.NativeFixtureApplication', (build / 'app/src/main/AndroidManifest.xml').read_bytes())
        self.assertEqual(metadata['identity']['inputs']['fixtureManifest/FixtureManifest.xml'], sha(data))
        validate_build(build, self.suite_dir, True, self.root)
        manifest.write_bytes(data.replace(b'grantUriPermissions="true"', b'grantUriPermissions="false"'))
        with self.assertRaises(ValueError):
            validate_build(build, self.suite_dir, True, self.root)
        manifest.write_bytes(data.replace(b'fixture.checks.FixtureActivity', b'fixture.checks.OtherActivity'))
        with self.assertRaisesRegex(ValueError, 'configured fully qualified activity'):
            plan(self.suite_dir, True, self.root)


class NativeInventoryTest(unittest.TestCase):
    def setUp(self):
        self.suite = {'captures': ['screen'], 'observations': ['case']}
        self.result = {'runId': 'run', 'buildId': 'build', 'captures': ['screen'], 'observations': {'case': {'count': 2}},
                       'environment': {'sdk': 35, 'width': 10, 'height': 20, 'density': 2, 'fontScale': 1}}

    def test_complete_native_result(self):
        validate_result(self.suite, self.result, 'run', 'build')

    def test_stale_ids_missing_or_duplicate_inventory(self):
        changes = [('runId', 'old'), ('buildId', 'old'), ('captures', []),
                   ('captures', ['screen', 'screen']), ('observations', {})]
        for name, value in changes:
            result = {**self.result, name: value}
            with self.subTest(name=name, value=value), self.assertRaises(ValueError):
                validate_result(self.suite, result, 'run', 'build')

    def test_environment_and_case_hook_reject_bad_evidence(self):
        for value in (0, -1, float('nan'), float('inf')):
            result = copy.deepcopy(self.result)
            result['environment']['width'] = value
            with self.assertRaises(ValueError):
                validate_result(self.suite, result, 'run', 'build')
        with self.assertRaisesRegex(ValueError, 'Unsupported native environment'):
            validate_result({**self.suite, 'environment': {'fontScale': 2}}, self.result, 'run', 'build')
        with tempfile.TemporaryDirectory() as folder:
            directory = Path(folder)
            (directory / 'check.py').write_text('def validate_result(result):\n    raise ValueError("missing input transition")\n')
            with self.assertRaisesRegex(ValueError, 'missing input transition'):
                validate_result({**self.suite, 'validator': 'check.py'}, self.result, 'run', 'build', directory)

    def test_json_comparison_preserves_number_boolean_types(self):
        self.assertNotEqual(canonical({'v': True}), canonical({'v': 1}))
        self.assertNotEqual(canonical({'v': 1}), canonical({'v': 1.0}))


class FakeDevice:
    def __init__(self, complete=True):
        from PIL import Image
        self.running = False
        self.run_id = None
        self.pid = 1234
        self.start = '9999'
        self.complete = complete
        self.calls = []
        self.probes = 0
        self.disconnect_on_probe = None
        self.missing_capture = False
        self.change_owner_after_capture = False
        self.observation = 'complete'
        self.image = Image.new('RGBA', (10, 20), (1, 2, 3, 255))
        self.records = {}

    def owner(self):
        return {'schema': 1, 'runId': self.run_id, 'buildId': 'build', 'pid': self.pid, 'processStart': self.start}

    def launch(self, run_id):
        self.running = True
        self.run_id = run_id
        self.records[run_id] = self.owner()

    def result(self, run_id):
        return {'runId': run_id, 'buildId': 'build', 'captures': ['screen'], 'observations': {'case': self.observation},
                'environment': {'sdk': 35, 'width': 10, 'height': 20, 'density': 2, 'fontScale': 1}}

    def png(self):
        data = io.BytesIO()
        self.image.save(data, format='PNG')
        return data.getvalue()

    def command(self, args, **kwargs):
        command = args[3:]
        self.calls.append(command)
        code, data = 0, b''
        if command[:3] == ['shell', 'am', 'start']:
            self.launch(command[-1])
        elif command[:3] == ['shell', 'am', 'force-stop']:
            self.running = False
        elif command[:2] == ['shell', '-T'] and 'SENKO_PROCESS_V1' in command[2]:
            self.probes += 1
            if self.disconnect_on_probe == self.probes:
                code, data = 1, b'error: device offline'
            else:
                data = f'SENKO_PROCESS_V1 LIVE {self.pid}\n'.encode() if self.running else b'SENKO_PROCESS_V1 ABSENT\n'
        elif command[:2] == ['shell', '-T'] and 'SENKO_FILE_V1' in command[2]:
            script = shlex.split(command[2])[-1]
            path = shlex.split(script)[3]
            payload = None
            if path == 'files/native-fixture-active.json' and self.running:
                payload = json.dumps(self.owner()).encode()
            elif path.startswith('files/native-fixture-run-'):
                run_id = path.removeprefix('files/native-fixture-run-').removesuffix('.json')
                if run_id in self.records: payload = json.dumps(self.records[run_id]).encode()
            elif path.startswith('/proc/') and self.running:
                payload = f'{self.pid} (fixture) '.encode() + ' '.join(['S'] + ['0'] * 18 + [self.start]).encode()
            elif path.endswith('/result.json') and self.complete:
                payload = json.dumps(self.result(path.split('/')[1])).encode()
            data = b'SENKO_FILE_V1 ABSENT\n' if payload is None else b'SENKO_FILE_V1 PRESENT\n' + payload
        elif command[0] == 'exec-out':
            data = b'cat: No such file' if self.missing_capture else self.png()
            if self.change_owner_after_capture:
                self.launch(str(uuid.uuid4()))
        return subprocess.CompletedProcess(args, code, data, b'')


class NativeTransportTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.suite = {'package': 'fixture.checks', 'captures': ['screen'], 'observations': ['case']}
        self.metadata = {'buildId': 'build', 'identity': {'activity': 'fixture.checks.FixtureActivity'}}

    def run_device(self, device, name, record=True, resume_run=None, timeout=90):
        with patch('run.validate_build', return_value=(self.suite, self.metadata)), \
                patch('run.subprocess.run', side_effect=device.command), patch('builtins.print'):
            return execute(self.root, self.root, self.root / name, 'device', record=record, resume_run=resume_run, timeout=timeout)

    def test_live_timeout_is_resumed_without_reinstall_or_relaunch(self):
        device = FakeDevice(complete=False)
        with patch('run.time.monotonic', side_effect=[0, 0, 2]), patch('run.time.sleep'):
            with self.assertRaises(TimeoutError):
                self.run_device(device, 'timed', timeout=1)
        run_id = json.loads((self.root / 'timed/handle.json').read_text())['runId']
        self.assertTrue(device.running)
        self.assertFalse(any('force-stop' in call for call in device.calls))
        device.calls.clear()
        device.complete = True
        self.run_device(device, 'resumed', resume_run=run_id)
        self.assertFalse(any(call[0] == 'install' or 'start' in call for call in device.calls))
        self.assertEqual(sum('force-stop' in call for call in device.calls), 1)

    def test_adb_disconnect_is_not_process_termination(self):
        device = FakeDevice(complete=False)
        device.disconnect_on_probe = 3
        with patch('run.time.monotonic', side_effect=[0, 0, 0.5]), patch('run.time.sleep'):
            with self.assertRaises(ObservationUnavailable):
                self.run_device(device, 'disconnected', timeout=1)
        self.assertTrue(device.running)
        self.assertFalse(any('force-stop' in call for call in device.calls))
        self.assertNotIn('cleanup.json', [p.name for p in (self.root / 'disconnected').iterdir()])
        # Recovered transport retrieves the same execution without a new launch.
        run_id = json.loads((self.root / 'disconnected/handle.json').read_text())['runId']
        device.complete = True
        device.calls.clear()
        self.run_device(device, 'recovered', resume_run=run_id)
        self.assertFalse(any(call[0] == 'install' or 'start' in call for call in device.calls))

    def test_old_uuid_cannot_stop_a_newer_same_process_run(self):
        device = FakeDevice()
        old_id, current_id = str(uuid.uuid4()), str(uuid.uuid4())
        device.launch(old_id)
        device.launch(current_id)
        with self.assertRaisesRegex(RuntimeError, 'another execution'):
            self.run_device(device, 'old-resume', resume_run=old_id)
        self.assertTrue(device.running)
        self.assertEqual(device.run_id, current_id)
        self.assertFalse(any('force-stop' in call for call in device.calls))

    def test_ownership_is_rechecked_before_cleanup(self):
        device = FakeDevice()
        device.change_owner_after_capture = True
        self.run_device(device, 'changed-owner')
        self.assertTrue(device.running)
        self.assertFalse(any('force-stop' in call for call in device.calls))
        self.assertEqual(json.loads((self.root / 'changed-owner/cleanup.json').read_text())['status'], 'ownership_changed')

    def test_fresh_run_refuses_an_existing_live_fixture(self):
        device = FakeDevice()
        device.launch(str(uuid.uuid4()))
        with self.assertRaisesRegex(RuntimeError, 'already live'):
            self.run_device(device, 'already-live')
        self.assertEqual(len(device.calls), 1)
        self.assertTrue(device.running)

    def test_comparison_success_changed_observation_pixel_and_missing_capture(self):
        from PIL import UnidentifiedImageError
        reference = FakeDevice()
        baseline = {'environment': reference.result('unused')['environment'], 'observations': {'case': 'complete'},
                    'pixels': {'screen': {'size': [10, 20], 'rgbaSha256': sha(reference.image.tobytes())}}}
        (self.root / 'baseline.json').write_text(json.dumps(baseline))
        self.assertEqual(self.run_device(reference, 'compare-pass', record=False), baseline)
        changed = FakeDevice()
        changed.observation = 'changed behavior'
        with self.assertRaisesRegex(ValueError, 'observations'):
            self.run_device(changed, 'compare-observation', record=False)
        changed = FakeDevice()
        changed.image.putpixel((0, 0), (255, 0, 0, 255))
        with self.assertRaisesRegex(ValueError, 'pixels'):
            self.run_device(changed, 'compare-pixel', record=False)
        missing = FakeDevice()
        missing.missing_capture = True
        with self.assertRaises(UnidentifiedImageError):
            self.run_device(missing, 'compare-missing', record=False)

    def test_unframed_process_failure_is_unknown(self):
        def command(*args, **kwargs):
            return subprocess.CompletedProcess(args, 0, b'not a remote presence result', b'')
        with self.assertRaises(ObservationUnavailable):
            process_pid(command, 'fixture.checks')


if __name__ == '__main__':
    unittest.main()
