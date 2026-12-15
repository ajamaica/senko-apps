#!/usr/bin/env python3
"""Run real Swift and Kotlin/JNI adapters plus existing Android archive unit tests."""
import os, pathlib, subprocess, sys
ROOT = pathlib.Path(__file__).resolve().parents[3]
OUT = pathlib.Path(os.environ['CARGO_TARGET_DIR']) / 'skill-archive-checks'
OUT.mkdir(parents=True, exist_ok=True)
def run(*args, **kwargs): subprocess.run(list(map(str, args)), check=True, **kwargs)
run('python3', ROOT/'scripts/tests/skill-archives/fixtures.py', OUT/'fixtures')
run('cargo', 'test', '--locked', '--manifest-path', ROOT/'src/shared/core/Cargo.toml', '-p', 'senko-skill-archive')
run('cargo', 'clippy', '--locked', '--manifest-path', ROOT/'src/shared/core/Cargo.toml', '-p', 'senko-skill-archive', '--all-targets', '--', '-D', 'warnings')
run('sh', ROOT/'deps/build_skill_archive_host.sh', env=dict(os.environ, SENKO_SKILL_HOST_OUTPUT=str(OUT)))
archive=pathlib.Path(os.environ['CARGO_TARGET_DIR'])/'debug/libsenko_core.a'
run('xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-I', ROOT/'src/shared/core/include',
    ROOT/'src/ios/Agent/Session/SkillArchive.swift', ROOT/'scripts/tests/skill-archives/Harness.swift',
    archive, '-o', OUT/'swift-host')
run(OUT/'swift-host', OUT/'fixtures', ROOT/'src/backend/app/skill_catalog')
cache=pathlib.Path(os.environ.get('GRADLE_USER_HOME',str(pathlib.Path.home()/'.gradle')))/'caches/modules-2/files-2.1'
def jar(pattern):
    matches=list(cache.glob(pattern))
    if not matches: raise RuntimeError('Missing cached Kotlin/JUnit dependency: '+pattern)
    return str(matches[0])
stdlib=jar('org.jetbrains.kotlin/kotlin-stdlib/2.1.0/*/*.jar')
junit=jar('junit/junit/4.13.2/*/*.jar');hamcrest=jar('org.hamcrest/hamcrest-core/1.3/*/*.jar')
compiler=[jar('org.jetbrains.kotlin/kotlin-compiler-embeddable/2.1.0/*/*.jar'),stdlib,
          jar('org.jetbrains.kotlin/kotlin-script-runtime/2.1.0/*/*.jar'),
          jar('org.jetbrains.intellij.deps/trove4j/*/*/*.jar'),jar('org.jetbrains/annotations/13.0/*/*.jar'),
          jar('org.jetbrains.kotlinx/kotlinx-coroutines-core-jvm/1.6.4/*/*.jar')]
java=pathlib.Path(os.environ['JAVA_HOME'])/'bin/java'
prod=ROOT/'src/android/app/src/main/java/com/usesenko/app/data/repository'
tests=ROOT/'src/android/app/src/test/java/com/usesenko/app/data/repository'
run(java,'-cp',os.pathsep.join(compiler),'org.jetbrains.kotlin.cli.jvm.K2JVMCompiler','-no-stdlib','-no-reflect',
    '-classpath',os.pathsep.join([stdlib,junit,hamcrest]),'-d',OUT/'kotlin.jar',
    prod/'SkillArchiveReader.kt',prod/'SkillArchiveFiles.kt',tests/'SkillArchiveReaderTest.kt',tests/'SkillArchiveFilesTest.kt',
    ROOT/'scripts/tests/skill-archives/Harness.kt')
classpath=os.pathsep.join([str(OUT/'kotlin.jar'),stdlib,junit,hamcrest])
run(java,'-Djava.library.path='+str(OUT),'-cp',classpath,'com.usesenko.app.data.repository.HarnessKt',OUT/'fixtures')
run(java,'-Djava.library.path='+str(OUT),'-cp',classpath,'org.junit.runner.JUnitCore',
    'com.usesenko.app.data.repository.SkillArchiveReaderTest','com.usesenko.app.data.repository.SkillArchiveFilesTest')
(OUT/'kotlin-classpath.txt').write_text(classpath)
# Independent Python readback uses packet expectations: Python's reader itself
# cannot read a ZIP comment containing a later EOCD signature, even when Python wrote it.
import struct, zipfile
for kind in ['swift', 'kotlin']:
    for path in (OUT/'fixtures').glob('valid-*.'+kind+'.zip'):
        suffix='.packet' if kind=='swift' else '.local.packet'
        packet=path.with_name(path.name.replace('.'+kind+'.zip',suffix)).read_bytes()
        count=struct.unpack_from('<I',packet,4)[0];cursor=8;entries=[]
        for _ in range(count):
            namesize,datasize=struct.unpack_from('<II',packet,cursor);cursor+=8
            name=packet[cursor:cursor+namesize].decode();cursor+=namesize
            entries.append((name,packet[cursor:cursor+datasize]));cursor+=datasize
        with zipfile.ZipFile(path) as actual:
            assert [n for n,d in entries]==actual.namelist()
            assert all(actual.read(n)==d for n,d in entries)
print('Both adapters: independent ZIP interoperability and original Android filesystem tests passed (iOS skill-store archive behaviour: SenkoStoresBehaviourTests)')
