#!/usr/bin/env python3
"""Run the real native options adapter and historical contracts on disposable devices.
Usage: mobile.py ios SIMULATOR_ID | mobile.py android SERIAL. Run host suite first.
"""
import os,pathlib,subprocess,sys,shutil,tempfile
ROOT=pathlib.Path(__file__).resolve().parents[3]
TARGET=pathlib.Path(os.environ['CARGO_TARGET_DIR']);OUT=TARGET/'model-options-checks'
platform,device=sys.argv[1:3]
result=OUT/'mobile';result.mkdir(exist_ok=True)
def run(*args,**kwargs):subprocess.run(list(map(str,args)),check=True,**kwargs)
def capture(path,*args):
    with path.open('w') as output:run(*args,stdout=output)
triple='aarch64-linux-android' if platform=='android' else 'aarch64-apple-ios-sim'
run('cargo','build','--locked','--manifest-path',ROOT/'src/shared/core/Cargo.toml','-p','senko-core','--no-default-features','--features','model-options','--target',triple)
archive=TARGET/triple/'debug/libsenko_core.a'
if platform=='ios':
    sdk=subprocess.check_output(['xcrun','--sdk','iphonesimulator','--show-sdk-path'],text=True).strip()
    common=['xcrun','swiftc','-sdk',sdk,'-target','arm64-apple-ios27.0-simulator','-swift-version','6','-parse-as-library','-module-cache-path',OUT/'cache-ios','-I',ROOT/'src/shared/core/include']
    run(*common,ROOT/'src/ios/NativeOffloads/ModelUseOptions.swift',ROOT/'scripts/tests/model-options/Harness.swift',archive,'-o',OUT/'swift-sim')
    run(*common,'-D','BASELINE',OUT/'baseline/Legacy.swift',ROOT/'scripts/tests/model-options/Harness.swift','-o',OUT/'swift-before-sim')
    data=pathlib.Path(subprocess.check_output(['xcrun','simctl','getenv',device,'SIMULATOR_SHARED_RESOURCES_DIRECTORY'],text=True).strip())
    with tempfile.TemporaryDirectory(prefix='model-options-',dir=data/'tmp') as staging:
        path=pathlib.Path(staging)/'cases.jsonl';shutil.copy(OUT/'cases.jsonl',path)
        for phase,binary in [('before','swift-before-sim'),('after','swift-sim')]:
            capture(result/f'ios-{phase}.jsonl','xcrun','simctl','spawn',device,OUT/binary,path)
else:
    sdk=pathlib.Path(os.environ.get('ANDROID_HOME',str(pathlib.Path.home()/'Library/Android/sdk')))
    ndk=sdk/'ndk/28.0.12433566/toolchains/llvm/prebuilt/darwin-x86_64/bin'
    run(ndk/'aarch64-linux-android26-clang','-shared','-fPIC','-Wall','-Wextra','-Werror','-Wl,--no-undefined','-Wl,-z,max-page-size=16384',
        '-I',ROOT/'src/shared/core/include',ROOT/'src/android/app/src/main/cpp/model_options_jni.c',archive,'-ldl','-lm','-llog','-o',OUT/'libsenko_core_jni.so')
    java=pathlib.Path(os.environ['JAVA_HOME'])/'bin/java'
    remote='/data/local/tmp/senko-model-options-checks';adb=[sdk/'platform-tools/adb','-s',device]
    run(*adb,'shell','mkdir','-p',remote)
    run(*adb,'push',OUT/'libsenko_core_jni.so',OUT/'cases.jsonl',remote)
    for phase,manifest,main in [('before','baseline-mobile-jars.txt','LegacyHarnessKt'),('after','mobile-jars.txt','HarnessKt')]:
        dex=OUT/('dex-'+phase);dex.mkdir(exist_ok=True)
        jars=(OUT/manifest).read_text().split(os.pathsep)
        run(java,'-cp',sdk/'build-tools/36.0.0/lib/d8.jar','com.android.tools.r8.D8','--min-api','26','--lib',sdk/'platforms/android-36/android.jar','--output',dex,*jars)
        run(*adb,'push',dex/'classes.dex',remote+'/'+phase+'.dex')
        capture(result/f'android-{phase}.jsonl',*adb,'shell','dalvikvm','-Djava.library.path='+remote,'-cp',remote+'/'+phase+'.dex','com.usesenko.app.sandbox.offload.'+main,remote+'/cases.jsonl')
run('python3',ROOT/'scripts/tests/model-options/compare.py',result,platform)
