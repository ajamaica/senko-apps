#!/usr/bin/env python3
"""Execute the native adapter corpus on an already-running test simulator/emulator.
Usage: mobile.py android SERIAL | mobile.py ios SIMULATOR_ID [DEVICE_SET]
Run test_skill_archives.sh first. No app container or user data is accessed.
"""
import os,pathlib,subprocess,sys,shutil,tempfile
ROOT=pathlib.Path(__file__).resolve().parents[3]
TARGET=pathlib.Path(os.environ['CARGO_TARGET_DIR']);OUT=TARGET/'skill-archive-checks'
platform,device=sys.argv[1:3]
def run(*args,**kwargs):subprocess.run(list(map(str,args)),check=True,**kwargs)
triple='aarch64-linux-android' if platform=='android' else 'aarch64-apple-ios-sim'
run('cargo','build','--locked','--manifest-path',ROOT/'src/shared/core/Cargo.toml','-p','senko-core','--no-default-features','--features','skill-archive','--target',triple)
archive=TARGET/triple/'debug/libsenko_core.a'
if platform=='ios':
    sdk=subprocess.check_output(['xcrun','--sdk','iphonesimulator','--show-sdk-path'],text=True).strip()
    run('xcrun','swiftc','-sdk',sdk,'-target','arm64-apple-ios27.0-simulator','-swift-version','6','-parse-as-library','-module-cache-path',OUT/'cache-ios',
        '-I',ROOT/'src/shared/core/include',ROOT/'src/ios/Agent/Session/SkillArchive.swift',
        ROOT/'scripts/tests/skill-archives/Harness.swift',archive,'-o',OUT/'swift-sim')
    command=['xcrun','simctl']+(['--set',sys.argv[3]] if len(sys.argv)>3 else [])
    data=pathlib.Path(subprocess.check_output([*command,'getenv',device,'SIMULATOR_SHARED_RESOURCES_DIRECTORY'],text=True).strip())
    with tempfile.TemporaryDirectory(prefix='skill-archive-',dir=data/'tmp') as staging:
        staging=pathlib.Path(staging)
        shutil.copytree(OUT/'fixtures',staging/'fixtures')
        shutil.copytree(ROOT/'src/backend/app/skill_catalog',staging/'catalog')
        run(*command,'spawn',device,OUT/'swift-sim',staging/'fixtures',staging/'catalog')
else:
    sdk=pathlib.Path(os.environ.get('ANDROID_HOME',str(pathlib.Path.home()/'Library/Android/sdk')))
    ndk=sdk/'ndk/28.0.12433566/toolchains/llvm/prebuilt/darwin-x86_64/bin'
    run(ndk/'aarch64-linux-android26-clang','-shared','-fPIC','-Wall','-Wextra','-Werror',
        '-Wl,--no-undefined','-Wl,-z,max-page-size=16384','-I',ROOT/'src/shared/core/include',
        ROOT/'src/android/app/src/main/cpp/skill_archive_jni.c',archive,'-ldl','-lm','-llog','-o',OUT/'libsenko_core_jni.so')
    java=pathlib.Path(os.environ['JAVA_HOME'])/'bin/java'
    dex=OUT/'dex';dex.mkdir(exist_ok=True)
    jars=(OUT/'kotlin-classpath.txt').read_text().split(os.pathsep)
    run(java,'-cp',sdk/'build-tools/36.0.0/lib/d8.jar','com.android.tools.r8.D8','--min-api','26',
        '--lib',sdk/'platforms/android-36/android.jar','--output',dex,*jars)
    remote='/data/local/tmp/senko-skill-archive-checks'
    adb=[sdk/'platform-tools/adb','-s',device]
    run(*adb,'shell','mkdir','-p',remote)
    run(*adb,'push',dex/'classes.dex',OUT/'libsenko_core_jni.so',OUT/'fixtures',remote)
    for main,args in [('com.usesenko.app.data.repository.HarnessKt',[remote+'/fixtures']),
        ('org.junit.runner.JUnitCore',['com.usesenko.app.data.repository.SkillArchiveReaderTest','com.usesenko.app.data.repository.SkillArchiveFilesTest'])]:
        run(*adb,'shell','dalvikvm','-Djava.library.path='+remote,'-cp',remote+'/classes.dex',main,*args)
