#!/usr/bin/env python3
"""Compile actual native adapters and compare against pre-rewrite option contracts."""
import json, os, pathlib, subprocess
ROOT=pathlib.Path(__file__).resolve().parents[3]
OUT=pathlib.Path(os.environ['CARGO_TARGET_DIR'])/'model-options-checks';OUT.mkdir(parents=True,exist_ok=True)
def run(*args,**kwargs):subprocess.run(list(map(str,args)),check=True,**kwargs)
def capture(path,*args):
    with path.open('w') as output:run(*args,stdout=output)
run('cargo','fmt','--manifest-path',ROOT/'src/shared/core/Cargo.toml','-p','senko-model-options','--check')
run('cargo','test','--locked','--manifest-path',ROOT/'src/shared/core/Cargo.toml','-p','senko-model-options')
run('cargo','clippy','--locked','--manifest-path',ROOT/'src/shared/core/Cargo.toml','-p','senko-model-options','--all-targets','--','-D','warnings')
run('python3',ROOT/'scripts/tests/model-options/fixtures.py',OUT/'cases.jsonl')
run('python3',ROOT/'scripts/tests/model-options/baseline.py',OUT/'baseline')
run('sh',ROOT/'deps/build_skill_archive_host.sh',env=dict(os.environ,SENKO_SKILL_HOST_OUTPUT=str(OUT)))
archive=pathlib.Path(os.environ['CARGO_TARGET_DIR'])/'debug/libsenko_core.a'
swift=['xcrun','swiftc','-swift-version','6','-parse-as-library','-I',ROOT/'src/shared/core/include']
run(*swift,ROOT/'src/ios/NativeOffloads/ModelUseOptions.swift',ROOT/'scripts/tests/model-options/Harness.swift',archive,'-o',OUT/'swift-host')
run(*swift,'-D','BASELINE',OUT/'baseline/Legacy.swift',ROOT/'scripts/tests/model-options/Harness.swift','-o',OUT/'swift-before')
capture(OUT/'ios-after.jsonl',OUT/'swift-host',OUT/'cases.jsonl')
capture(OUT/'ios-before.jsonl',OUT/'swift-before',OUT/'cases.jsonl')
cache=pathlib.Path(os.environ.get('GRADLE_USER_HOME',str(pathlib.Path.home()/'.gradle')))/'caches/modules-2/files-2.1'
def jar(pattern):
    matches=list(cache.glob(pattern))
    if not matches:raise RuntimeError('Missing cached dependency '+pattern)
    return str(matches[0])
stdlib=jar('org.jetbrains.kotlin/kotlin-stdlib/2.1.0/*/*.jar')
jsonjar=jar('org.json/json/20231013/*/*.jar')
compiler=[jar('org.jetbrains.kotlin/kotlin-compiler-embeddable/2.1.0/*/*.jar'),stdlib,
    jar('org.jetbrains.kotlin/kotlin-script-runtime/2.1.0/*/*.jar'),jar('org.jetbrains.intellij.deps/trove4j/*/*/*.jar'),
    jar('org.jetbrains/annotations/13.0/*/*.jar'),jar('org.jetbrains.kotlinx/kotlinx-coroutines-core-jvm/1.6.4/*/*.jar')]
java=pathlib.Path(os.environ['JAVA_HOME'])/'bin/java'
compile=[java,'-cp',os.pathsep.join(compiler),'org.jetbrains.kotlin.cli.jvm.K2JVMCompiler','-no-stdlib','-no-reflect','-classpath',os.pathsep.join([stdlib,jsonjar])]
run(*compile,'-d',OUT/'kotlin.jar',ROOT/'src/android/app/src/main/java/com/usesenko/app/sandbox/offload/ModelUseOptions.kt',ROOT/'scripts/tests/model-options/Harness.kt')
run(*compile,'-d',OUT/'before.jar',OUT/'baseline/Legacy.kt',OUT/'baseline/LegacyHarness.kt',OUT/'baseline/Endpoint.kt',ROOT/'src/android/app/src/main/java/com/usesenko/app/provider/JsonExt.kt')
for phase,filename,main in [('before','before.jar','LegacyHarnessKt'),('after','kotlin.jar','HarnessKt')]:
    capture(OUT/f'android-{phase}.jsonl',java,'-Djava.library.path='+str(OUT),'-cp',os.pathsep.join([str(OUT/filename),stdlib,jsonjar]),'com.usesenko.app.sandbox.offload.'+main,OUT/'cases.jsonl')
(OUT/'mobile-jars.txt').write_text(os.pathsep.join([str(OUT/'kotlin.jar'),stdlib]))
(OUT/'baseline-mobile-jars.txt').write_text(os.pathsep.join([str(OUT/'before.jar'),stdlib]))
run('python3',ROOT/'scripts/tests/model-options/compare.py',OUT)
