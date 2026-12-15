"""Small shared transport for opaque Android UI characterization suites."""
import hashlib
import importlib.util
import json
import math
import os
from pathlib import Path, PurePosixPath
import re
import subprocess
import xml.etree.ElementTree as ET

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
APK = 'app/build/outputs/apk/debug/app-debug.apk'


def sha(data):
    return hashlib.sha256(data).hexdigest()


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(',', ':')).encode()


def relative(value):
    path = PurePosixPath(value)
    if not value or path.is_absolute() or '..' in path.parts or '\\' in value:
        raise ValueError('Expected a contained relative path')
    return str(path)


def contained(root, value):
    path = root / relative(value)
    if not path.resolve().is_relative_to(root.resolve()):
        raise ValueError('Input path escapes its root')
    return path


def environment(java_home=None, android_home=None, values=None):
    env = dict(os.environ if values is None else values)
    if java_home is not None:
        env['JAVA_HOME'] = str(java_home)
    if android_home is not None:
        env['ANDROID_HOME'] = str(android_home)
        if 'ANDROID_SDK_ROOT' in env:
            env['ANDROID_SDK_ROOT'] = str(android_home)
    if not env.get('JAVA_HOME'):
        local = Path('/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home')
        if local.is_dir():
            env['JAVA_HOME'] = str(local)
    if not env.get('ANDROID_HOME'):
        if env.get('ANDROID_SDK_ROOT'):
            env['ANDROID_HOME'] = env['ANDROID_SDK_ROOT']
        else:
            for local in (Path.home() / 'Library/Android/sdk', Path.home() / 'Android/Sdk'):
                if local.is_dir():
                    env['ANDROID_HOME'] = str(local)
                    break
    return env


def load_suite(directory):
    suite = json.loads((directory / 'suite.json').read_text())
    if suite.get('schema') != 1:
        raise ValueError('Unsupported suite schema')
    for key in ('package', 'namespace'):
        if not re.fullmatch(r'[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)+', suite[key]):
            raise ValueError('Invalid Android package/namespace')
    if suite['package'] == 'com.usesenko.app':
        raise ValueError('Fixture must use its own application ID')
    if not re.fullmatch(r'[0-9a-f]{40}', suite['ref']):
        raise ValueError('Original ref must be an immutable commit ID')
    for key in ('observations', 'captures'):
        names = suite[key]
        if not isinstance(names, list) or not names or len(names) != len(set(names)):
            raise ValueError('Expected nonempty unique ' + key + ' inventory')
        if any(not isinstance(name, str) or not re.fullmatch(r'[A-Za-z0-9_]+', name) for name in names):
            raise ValueError('Invalid ' + key + ' name')
    if not suite['fixtureSources'] or not suite['sources']:
        raise ValueError('Suite needs a fixture and target sources')
    return suite


def pinned_bytes(root, ref, entry):
    path = relative(entry['path'])
    if not re.fullmatch(r'[0-9a-f]{64}', entry['sha256']):
        raise ValueError('Invalid source hash: ' + path)
    result = subprocess.run(['git', 'show', ref + ':' + path], cwd=root, capture_output=True)
    if result.returncode or sha(result.stdout) != entry['sha256']:
        raise ValueError('Pinned input identity mismatch: ' + path)
    return result.stdout


def declaration_slice(data, ranges, prefix, suffix=""):
    if not isinstance(prefix, str) or not isinstance(suffix, str):
        raise ValueError("Opaque declaration wrappers must be strings")
    lines = data.splitlines(keepends=True)
    chunks = []
    previous = 0
    for first, last in ranges:
        if not isinstance(first, int) or not isinstance(last, int) or not previous < first <= last <= len(lines):
            raise ValueError('Invalid/overlapping opaque declaration range')
        chunks.append(b''.join(lines[first - 1:last]))
        previous = last
    if not chunks:
        raise ValueError('Opaque dependency needs declaration ranges')
    return prefix.encode() + b'\n'.join(chunks) + b'\n' + suffix.encode()


def plan(directory, original, root=ROOT):
    suite = load_suite(directory)
    inputs = {'suite.json': sha((directory / 'suite.json').read_bytes())}
    for name in ('native.py', 'build.py', 'run.py'):
        inputs['harness/' + name] = sha((HERE / name).read_bytes())
    files = {}

    def add(path, data):
        path = relative(path)
        if path in files:
            raise ValueError('Duplicate staged artifact: ' + path)
        files[path] = data

    for entry in suite['sources']:
        source = relative(entry['path'])
        data = pinned_bytes(root, suite['ref'], entry) if original else contained(root, entry['replacement']).read_bytes()
        inputs['target/' + source] = sha(data)
        target = relative(entry.get('target', Path(source).name))
        if not target.endswith('.kt'):
            raise ValueError('Target must be Kotlin source')
        add('app/src/main/java/targets/' + target, data)
    for entry in suite.get('opaqueDependencies', []):
        data = pinned_bytes(root, suite['ref'], entry)
        inputs['dependency/' + entry['path']] = sha(data)
        sliced = declaration_slice(data, entry['ranges'], entry.get('prefix', ''), entry.get('suffix', ''))
        add('app/src/main/java/dependencies/' + relative(entry['target']), sliced)
    for name in suite['fixtureSources']:
        data = contained(directory, name).read_bytes()
        inputs['fixture/' + relative(name)] = sha(data)
        add('app/src/main/java/fixture/' + relative(name), data)
    for name in suite.get('fixtureInputs', []) + ([suite['validator']] if suite.get('validator') else []):
        inputs['fixture/' + relative(name)] = sha(contained(directory, name).read_bytes())
    for entry in suite.get('resources', []):
        data = pinned_bytes(root, suite['ref'], entry)
        if not original and sha(contained(root, entry['path']).read_bytes()) != sha(data):
            raise ValueError('Current resource differs from pinned native resource: ' + entry['path'])
        inputs['resource/' + entry['path']] = sha(data)
        add('app/src/main/res/' + relative(entry['target']), data)
    for entry in suite.get('fixtureResources', []):
        data = contained(directory, entry['path']).read_bytes()
        inputs['fixtureResource/' + entry['path']] = sha(data)
        add('app/src/main/res/' + relative(entry['target']), data)
    package = suite['package']
    namespace = suite['namespace']
    activity = suite.get('activity', package + '.FixtureActivity')
    if not re.fullmatch(r'[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)+', activity):
        raise ValueError('Invalid fixture activity')
    maven = ['androidx.activity:activity:1.10.1', 'androidx.compose.ui:ui-android:1.9.1',
             'androidx.compose.foundation:foundation-android:1.9.1'] + suite.get('maven', [])
    if any(not re.fullmatch(r'[A-Za-z0-9_.-]+:[A-Za-z0-9_.-]+:[A-Za-z0-9_.-]+', value) for value in maven):
        raise ValueError('Dependencies must be exact Maven coordinates')
    add('settings.gradle', b"pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }\ndependencyResolutionManagement { repositories { google(); mavenCentral() } }\nrootProject.name = 'NativeUIContractChecks'\ninclude ':app'\n")
    add('build.gradle', b"plugins {\n id 'com.android.application' version '8.9.1' apply false\n id 'org.jetbrains.kotlin.android' version '2.1.0' apply false\n id 'org.jetbrains.kotlin.plugin.compose' version '2.1.0' apply false\n}\n")
    gradle = f"""plugins {{
 id 'com.android.application'
 id 'org.jetbrains.kotlin.android'
 id 'org.jetbrains.kotlin.plugin.compose'
}}
android {{
 namespace '{namespace}'
 compileSdk 36
 defaultConfig {{ applicationId '{package}'; minSdk 26; targetSdk 35; versionCode 1; versionName 'fixture' }}
 buildFeatures {{ compose true }}
 compileOptions {{ sourceCompatibility JavaVersion.VERSION_17; targetCompatibility JavaVersion.VERSION_17 }}
 kotlinOptions {{ jvmTarget = '17' }}
}}
dependencies {{
""" + ''.join(" implementation '" + value + "'\n" for value in maven) + '}\n'
    add('app/build.gradle', gradle.encode())
    add('gradle.properties', b'android.useAndroidX=true\norg.gradle.jvmargs=-Xmx2g\norg.gradle.caching=true\n')
    application = package + '.NativeFixtureApplication'
    manifest = f'''<manifest xmlns:android="http://schemas.android.com/apk/res/android">
<application android:name="{application}" android:theme="@android:style/Theme.Material.Light.NoActionBar" android:label="Native UI checks" android:allowBackup="false">
<activity android:name="{activity}" android:exported="true" />
</application></manifest>'''.encode()
    if suite.get('fixtureManifest'):
        manifest = contained(directory, suite['fixtureManifest']).read_bytes()
        inputs['fixtureManifest/' + relative(suite['fixtureManifest'])] = sha(manifest)
        parsed = ET.fromstring(manifest)
        names = [entry.get('{http://schemas.android.com/apk/res/android}name') for entry in parsed.findall('application/activity')]
        if parsed.tag != 'manifest' or activity not in names:
            raise ValueError('Fixture manifest must declare the configured fully qualified activity')
        app = parsed.find('application')
        attribute = '{http://schemas.android.com/apk/res/android}name'
        if app.get(attribute) not in (None, application):
            raise ValueError('Fixture manifest must use the shared execution-ownership application')
        app.set(attribute, application)
        ET.register_namespace('android', 'http://schemas.android.com/apk/res/android')
        manifest = ET.tostring(parsed, encoding='utf-8')
    add('app/src/main/AndroidManifest.xml', manifest)
    add('app/src/main/java/fixture/NativeFixtureApplication.kt', f'''package {package}

import android.app.Activity
import android.app.Application
import android.os.Bundle
import android.os.Process
import java.io.File
import org.json.JSONObject

/** Records the activity actually running, including same-process relaunches. */
class NativeFixtureApplication : Application(), Application.ActivityLifecycleCallbacks {{
    override fun onCreate() {{ super.onCreate(); registerActivityLifecycleCallbacks(this) }}
    private fun record(activity: Activity) {{
        val run = activity.intent?.getStringExtra("runId") ?: return
        if (!run.matches(Regex("[a-f0-9-]{{36}}"))) return
        val start = File("/proc/self/stat").readText().substringAfterLast(") ").trim().split(Regex("\\\\s+"))[19]
        val value = JSONObject().put("schema", 1).put("runId", run).put("buildId", BUILD_ID)
            .put("pid", Process.myPid()).put("processStart", start)
        val execution = File(filesDir, "native-fixture-run-$run.json")
        if (!execution.exists()) execution.writeText(value.toString())
        val pending = File(filesDir, "native-fixture-active.tmp")
        pending.writeText(value.toString())
        check(pending.renameTo(File(filesDir, "native-fixture-active.json")))
    }}
    override fun onActivityCreated(activity: Activity, state: Bundle?) {{ record(activity) }}
    override fun onActivityResumed(activity: Activity) {{ record(activity) }}
    override fun onActivityStarted(activity: Activity) {{}}
    override fun onActivityPaused(activity: Activity) {{}}
    override fun onActivityStopped(activity: Activity) {{}}
    override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) {{}}
    override fun onActivityDestroyed(activity: Activity) {{}}
}}
'''.encode())
    identity = {'schema': 1, 'original': original, 'package': package, 'activity': activity,
                'inputs': inputs, 'artifacts': {name: sha(data) for name, data in files.items()}}
    build_id = sha(canonical(identity))
    add('app/src/main/java/fixture/Identity.kt', f'package {package}\nconst val BUILD_ID = "{build_id}"\n'.encode())
    return suite, files, identity, build_id


def validate_build(build, directory, record=False, root=ROOT):
    metadata = json.loads((build / 'build.json').read_text())
    original = metadata['identity']['original']
    if type(original) is not bool or (record and not original):
        raise ValueError('Only pinned originals can record a baseline')
    suite, files, identity, build_id = plan(directory, original, root)
    if metadata['identity'] != identity or metadata['buildId'] != build_id:
        raise ValueError('Suite, inputs, or build identity changed since compilation')
    for path, data in files.items():
        if (build / path).read_bytes() != data:
            raise ValueError('Staged build artifact changed: ' + path)
    expected = {path for path in files if path.startswith('app/src/main/')}
    actual = {str(path.relative_to(build)) for path in (build / 'app/src/main').rglob('*') if path.is_file()}
    if actual != expected:
        raise ValueError('Staged native source/resource inventory changed')
    if sha((build / APK).read_bytes()) != metadata['apkSha256']:
        raise ValueError('APK identity mismatch')
    return suite, metadata


def validate_result(suite, result, run_id, build_id, directory=None):
    if result.get('runId') != run_id or result.get('buildId') != build_id:
        raise ValueError('Native run/build identity mismatch')
    if result.get('captures') != suite['captures']:
        raise ValueError('Native capture inventory differs')
    if not isinstance(result.get('observations'), dict) or set(result['observations']) != set(suite['observations']):
        raise ValueError('Native observation inventory differs')
    env = result.get('environment', {})
    required = {'sdk', 'width', 'height', 'density', 'fontScale'}
    if not required <= env.keys() or any(type(env[key]) not in (int, float) or not math.isfinite(env[key]) or env[key] <= 0 for key in required):
        raise ValueError('Invalid native environment')
    if 'environment' in suite and any(env.get(key) != value for key, value in suite['environment'].items()):
        raise ValueError('Unsupported native environment')
    if suite.get('validator'):
        if directory is None:
            raise ValueError('Suite validator requires its directory')
        spec = importlib.util.spec_from_file_location('native_suite_validator', contained(directory, suite['validator']))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        module.validate_result(result)
