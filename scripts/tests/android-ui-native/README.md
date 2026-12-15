# Shared native Android UI checks

This small runner separates reusable APK staging/transport from a suite's native
fixture and behavior contracts. Existing suites keep their original infrastructure
and recorded identities; adopting this helper does not rewrite old baselines.

A suite provides `suite.json`, Kotlin fixture sources, and an optional Python
result validator. The builder compiles pinned original or current replacement
sources into an isolated application. The runner checks native observations and
the complete RGBA pixels of each captured surface against `baseline.json`.
This does not claim full-application assembly or coverage.

```sh
python3 scripts/tests/android-ui-native/build.py \
  --suite scripts/tests/android-theme --original --output /tmp/theme-original
python3 scripts/tests/android-ui-native/run.py \
  --suite scripts/tests/android-theme --build /tmp/theme-original \
  --output /tmp/theme-original-run
```

Use Python with Pillow for captures and transport tests. Builds use JDK 17,
Android platform 36, AGP 8.9.1, Kotlin 2.1.0, Activity 1.10.1, and Compose 1.9.1.
The repository wrapper is the default Gradle command; `--gradle` can select a
matching local Gradle 8.11.1 installation. Existing `JAVA_HOME`, `ANDROID_HOME`,
and `ANDROID_SDK_ROOT` configuration is honored. Explicit `--java-home` and
`--android-home` select paths for one build; the runner also accepts
`--android-home`. An explicit SDK override updates both SDK aliases if needed.

Build/run directories must be new. Gradle's local build cache is enabled, so
fresh evidence directories can reuse verified task outputs without mixing staged
original and replacement sources. Compiler logs remain private; failures print
diagnostic headers only. Source bodies, deleted-source patches, and bytecode are
never printed by these tools.

## Suite schema

`suite.json` uses schema version 1 and these fields:

| Field | Meaning |
| --- | --- |
| `schema` | Integer `1` |
| `name` | Human-readable suite label |
| `package` | Isolated application ID and package for generated `BUILD_ID`; cannot be Senko's application ID |
| `namespace` | Android resource namespace, which may differ from the fixture package |
| `activity` | Optional fully qualified activity; defaults to `<package>.FixtureActivity` |
| `ref` | Immutable 40-character original Git commit |
| `fixtureSources` | Suite-relative Kotlin files to compile, such as `Fixture.kt` |
| `fixtureInputs` | Optional additional suite-relative input files to bind to the build identity |
| `sources` | Target entries with repository-relative `path`, original `sha256`, and repository-relative `replacement`; optional staging `target` filename |
| `opaqueDependencies` | Optional pinned dependency entries with `path`, `sha256`, Kotlin `target`, ascending inclusive 1-based `ranges`, and an independently authored `prefix` |
| `resources` | Optional pinned repository resources with `path`, `sha256`, and `target` relative to `res/` |
| `fixtureResources` | Optional suite-local resources with `path` and `target` relative to `res/` |
| `fixtureManifest` | Optional suite-relative complete manifest for isolated providers or other required fixture components; must declare the configured fully qualified activity |
| `maven` | Optional exact additional dependency coordinates, such as `androidx.compose.material3:material3-android:1.3.2` |
| `observations` | Complete unique native observation names |
| `captures` | Complete ordered capture names; may be a subset of observations |
| `environment` | Optional expected native environment fields |
| `validator` | Optional suite-relative Python module exporting `validate_result(result)` |

For opaque dependency slices, derive declaration boundaries from safe parser
metadata first. The helper checks the entire dependency's pinned bytes before
copying those ranges privately. It does not infer declaration boundaries or
display the sliced text. Both original and replacement builds use the same
pinned dependency bytes. Bundled fonts can be copied with `resources`; a
replacement build rejects current resources that differ from the recorded pins.

Targets, dependencies, and fixtures are staged in separate directories. A
target's default staging filename is the original path's basename in both modes;
`target` can make collisions explicit. All package declarations and source bytes
are preserved. Replacement production paths still participate in the suite
identity and current-byte verification.

`fixtureManifest` lets a suite exercise real platform boundaries such as
`FileProvider` without replacing them with a test double. The custom manifest's
bytes are bound to the input identity, and its generated artifact is checked too.
The builder injects the shared execution-ownership Application; a custom
Application class is rejected. Keep
providers non-exported and authority names inside the isolated fixture package;
intercept outgoing intents in the fixture instead of launching external apps.

The fixture should use its own app-private files and preferences. If persistent
state is involved, namespace it by the run ID or explicitly restore only the
fixture-owned state. This helper does not clear app data, reset emulators, or
clear logs.

## Native protocol

The activity reads the string intent extra `runId`. The builder generates
`const val BUILD_ID` in the fixture package. Use a fresh app-private directory
`files/<runId>/` and write `result.json` only when all native cases are complete:

```json
{
  "runId": "the intent UUID",
  "buildId": "the generated BUILD_ID",
  "environment": {
    "sdk": 35,
    "width": 1080,
    "height": 2400,
    "density": 2.625,
    "fontScale": 1
  },
  "observations": {"case_name": {"value": "native observation"}},
  "captures": ["case_name"]
}
```

Save each PNG as `<capture-name>.png` in the same run directory. Capture dimensions
must equal the reported native surface. Extra environment fields are retained and
compared exactly. On a terminal native failure, write `failure.json`; its content
is saved privately rather than printed. A suite validator can reject missing
matrix rows, lifecycle transitions, or nested values after the shared inventory
checks pass. Validator code is part of the build identity.

`--record` is allowed only for a pinned original build. It writes candidate
`comparable.json` and captured PNGs in the requested output directory, never into
the committed baseline automatically. Review original observations, replay them,
then retain the baseline and provenance in the suite. Comparison is exact JSON
(including number/boolean types) and RGBA hashes, without masks or normalization.

## Evidence and execution lifecycle

`build.json` binds the suite, helper/fixture/validator files, source bytes,
dependency slices, resources, generated configuration, and APK checksum. Running
a stale or modified build is rejected before installation. Extra native source
or resource files are also rejected. `input-manifest.json` remains available for
diagnosing a failed build without displaying staged bodies.

`handle.json` persists the attempted run ID and build/device identity. The generated
Application records the Activity's actual run ID/build ID, PID, and Linux process
start ticks on creation/resume, including a per-run record that prevents a reused
UUID from claiming an earlier execution. The runner checks that native ownership
against the live process before observing a run and again before cleanup.

A live fixture blocks a fresh launch. Process presence uses a framed response
produced by the remote shell; an ADB transport error or an unframed response is
unknown state, never evidence of termination. Observation timeouts and transient
ADB failures leave execution intact. After inspecting the existing handle,
retrieve the same execution with a fresh output directory and
`--resume-run <UUID>`. Resume neither installs nor launches an APK. Resuming an old
UUID while a newer run is live is rejected without stopping the newer run. A
terminal result/failure permits cleanup only while its original ownership still
matches; `cleanup.json` records stopped, absent, changed, or unknown ownership.

```sh
python3 -m unittest discover -s scripts/tests/android-ui-native -p test_native.py
```

The host tests use a synthetic temporary Git repository and mocked ADB transport.
They reject resource/dependency/source/APK tampering, inventory drift, invalid
pins and slice boundaries, stale IDs, missing/duplicate captures, unsupported
environments, and suite-specific incomplete cases. They also exercise compare-mode
success, changed observations, one-pixel drift, missing PNGs, ADB disconnects,
same-process run changes, and timeout resume without reinstall/relaunch. Actual
Android build/render proof belongs to each consuming suite.

Opaque dependency slices accept an optional `suffix` string as well as `prefix`.
Use these for a declaration nested in a minimal class wrapper. Both wrapper
strings are bound by the suite input hash and generated artifact hash; omitting
`suffix` preserves the existing empty-suffix behavior.
