#!/usr/bin/env python3
"""Run production native form policies on disposable iOS/Android runtimes.
Usage: mobile.py ios SIMULATOR_ID | mobile.py android SERIAL. Run run.py first.
"""
import os,pathlib,shutil,subprocess,sys,tempfile
ROOT=pathlib.Path(__file__).resolve().parents[3]
OUT=pathlib.Path(os.environ.get('SENKO_MODEL_EDITOR_OUTPUT',str(ROOT/'deps/.cache/model-editor-tests')))
HERE=ROOT/'scripts/tests/model-editor'
platform,device=sys.argv[1:3]
def run(*args,**kwargs):subprocess.run(list(map(str,args)),check=True,**kwargs)
def capture(path,*args):
    with path.open('w') as output:run(*args,stdout=output)
if platform=='ios':
    sdk=subprocess.check_output(['xcrun','--sdk','iphonesimulator','--show-sdk-path'],text=True).strip()
    swift=['xcrun','swiftc','-sdk',sdk,'-target','arm64-apple-ios27.0-simulator','-parse-as-library']
    policy=ROOT/'src/ios/Views/Providers/ModelEditorPolicy.swift'
    run(*swift,'-swift-version','6',policy,HERE/'Harness.swift','-o',OUT/'swift-sim')
    run(*swift,'-swift-version','5',policy,OUT/'Models.swift',OUT/'Owners.swift',
        ROOT/'src/ios/SenkoProviders/Models/ModelEntry.swift',ROOT/'src/ios/SenkoProviders/Thinking/ThinkingLevelCatalog.swift',
        ROOT/'src/ios/Views/Providers/ModelEditorAdapter.swift',HERE/'AdapterHarness.swift','-o',OUT/'swift-adapter-sim')
    data=pathlib.Path(subprocess.check_output(['xcrun','simctl','getenv',device,'SIMULATOR_SHARED_RESOURCES_DIRECTORY'],text=True).strip())
    with tempfile.TemporaryDirectory(prefix='model-editor-',dir=data/'tmp') as staging:
        path=pathlib.Path(staging)/'cases.jsonl';shutil.copy(OUT/'cases.jsonl',path)
        capture(OUT/'ios-mobile.jsonl','xcrun','simctl','spawn',device,OUT/'swift-sim',path)
        run('xcrun','simctl','spawn',device,OUT/'swift-adapter-sim')
elif platform=='android':
    sdk=pathlib.Path(os.environ.get('ANDROID_HOME',str(pathlib.Path.home()/'Library/Android/sdk')))
    java=pathlib.Path(os.environ['JAVA_HOME'])/'bin/java'
    dex=OUT/'dex';dex.mkdir(exist_ok=True)
    run(java,'-cp',sdk/'build-tools/36.0.0/lib/d8.jar','com.android.tools.r8.D8','--min-api','26',
        '--lib',sdk/'platforms/android-36/android.jar','--output',dex,*(OUT/'mobile-jars.txt').read_text().split(os.pathsep))
    adb=[sdk/'platform-tools/adb','-s',device]
    remote='/data/local/tmp/senko-model-editor-checks'
    run(*adb,'shell','mkdir','-p',remote)
    run(*adb,'push',dex/'classes.dex',OUT/'cases.jsonl',remote)
    capture(OUT/'android-mobile.jsonl',*adb,'shell','dalvikvm','-cp',remote+'/classes.dex',
        'com.usesenko.app.provider.HarnessKt',remote+'/cases.jsonl')
else:raise SystemExit('Expected ios or android')
run('python3',HERE/'compare.py',OUT/'cases.jsonl',platform,OUT/(platform+'-mobile.jsonl'))
