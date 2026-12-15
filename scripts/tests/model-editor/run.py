#!/usr/bin/env python3
"""Compile native editing policies and exercise the production iOS model adapter."""
import os,pathlib,subprocess
ROOT=pathlib.Path(__file__).resolve().parents[3]
OUT=pathlib.Path(os.environ.get('SENKO_MODEL_EDITOR_OUTPUT',str(ROOT/'deps/.cache/model-editor-tests')));OUT.mkdir(parents=True,exist_ok=True)
HERE=ROOT/'scripts/tests/model-editor'
def run(*args,**kwargs):subprocess.run(list(map(str,args)),check=True,**kwargs)
def capture(path,*args):
    with path.open('w') as output:run(*args,stdout=output)

run('python3',HERE/'fixtures.py',OUT/'cases.jsonl')
swift=['xcrun','swiftc','-swift-version','6','-parse-as-library']
policy=ROOT/'src/ios/Views/Providers/ModelEditorPolicy.swift'
run(*swift,policy,HERE/'Harness.swift','-o',OUT/'swift-host')
capture(OUT/'ios.jsonl',OUT/'swift-host',OUT/'cases.jsonl')
run('python3',HERE/'compare.py',OUT/'cases.jsonl','ios',OUT/'ios.jsonl')

# Compile the complete production catalog declarations.
models = "\n".join((ROOT / "src/ios/SenkoProviders/Models" / (name + ".swift")).read_text() for name in ['ProviderModelCapabilities', 'LLMModel', 'BuiltInModels'])
(OUT/'Models.swift').write_text(models)
(OUT/'Owners.swift').write_text('import Foundation\nfunc AppLocalized(_ key: String.LocalizationValue, comment: StaticString? = nil) -> String { String(localized: key, comment: comment) }\nenum ModelsDevAPI { static func enrichModel(_ model: LLMModel) -> LLMModel { model } }\n')
model_sources=[OUT/'Models.swift',OUT/'Owners.swift',ROOT/'src/ios/SenkoProviders/Models/ModelEntry.swift',
    ROOT/'src/ios/SenkoProviders/Thinking/ThinkingLevelCatalog.swift',ROOT/'src/ios/Views/Providers/ModelEditorAdapter.swift']
# Match the app's Swift 5 language mode for its pre-existing catalog closures.
# The new standalone policy above is also checked in Swift 6 mode.
app_swift=[arg if arg != '6' else '5' for arg in swift]
run(*app_swift,policy,*model_sources,HERE/'AdapterHarness.swift','-o',OUT/'swift-adapter')
run(OUT/'swift-adapter')
sdk=subprocess.check_output(['xcrun','--sdk','iphonesimulator','--show-sdk-path'],text=True).strip()
run(*app_swift,'-sdk',sdk,'-target','arm64-apple-ios27.0-simulator','-typecheck',policy,OUT/'Owners.swift',OUT/'Models.swift',
    ROOT/'src/ios/SenkoProviders/Thinking/ThinkingLevelCatalog.swift',ROOT/'src/ios/Views/Providers/ModelEditorFields.swift')

if "--ios-only" in __import__("sys").argv:
    raise SystemExit(0)

cache=pathlib.Path.home()/'.gradle/caches/modules-2/files-2.1'
def jar(pattern):return str(next(cache.glob(pattern)))
stdlib=jar('org.jetbrains.kotlin/kotlin-stdlib/2.1.0/*/*.jar')
jsonjar=jar('org.json/json/20231013/*/*.jar')
compiler=[jar('org.jetbrains.kotlin/kotlin-compiler-embeddable/2.1.0/*/*.jar'),stdlib,
    jar('org.jetbrains.kotlin/kotlin-script-runtime/2.1.0/*/*.jar'),jar('org.jetbrains.intellij.deps/trove4j/*/*/*.jar'),
    jar('org.jetbrains/annotations/13.0/*/*.jar'),jar('org.jetbrains.kotlinx/kotlinx-coroutines-core-jvm/1.6.4/*/*.jar')]
java=pathlib.Path(os.environ['JAVA_HOME'])/'bin/java'
run(java,'-cp',os.pathsep.join(compiler),'org.jetbrains.kotlin.cli.jvm.K2JVMCompiler','-no-stdlib','-no-reflect',
    '-classpath',os.pathsep.join([stdlib,jsonjar]),'-d',OUT/'kotlin.jar',
    ROOT/'src/android/app/src/main/java/com/usesenko/app/provider/ModelEditorPolicy.kt',HERE/'Harness.kt')
capture(OUT/'android.jsonl',java,'-cp',os.pathsep.join([str(OUT/'kotlin.jar'),stdlib,jsonjar]),
    'com.usesenko.app.provider.HarnessKt',OUT/'cases.jsonl')
run('python3',HERE/'compare.py',OUT/'cases.jsonl','android',OUT/'android.jsonl')
(OUT/'mobile-jars.txt').write_text(os.pathsep.join([str(OUT/'kotlin.jar'),stdlib]))
