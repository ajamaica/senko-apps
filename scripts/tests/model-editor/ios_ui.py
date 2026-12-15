#!/usr/bin/env python3
"""Build a disposable app containing the production iOS model editor.
Run run.py first. Install/open with agent-device and exercise the real controls.
"""
import os,pathlib,plistlib,subprocess
ROOT=pathlib.Path(__file__).resolve().parents[3]
OUT=pathlib.Path(os.environ.get('SENKO_MODEL_EDITOR_OUTPUT',str(ROOT/'deps/.cache/model-editor-tests')))
replacement=ROOT/'src/ios/SenkoProviders/Settings/ModelEntryDetailSheet.swift'
if replacement.exists():
    owner=replacement.read_text()
else:
    source=(ROOT/'src/ios/Views/Providers/ProviderInstanceDetailView.swift').read_text()
    owner=source[source.index('struct ModelEntryDetailSheet: View {'):source.index('// MARK: - Share Sheet')]
(OUT/'EditorOwner.swift').write_text('import SwiftUI\n'+owner)
app=OUT/'ModelEditorChecks.app';app.mkdir(exist_ok=True)
(app/'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier='com.usesenko.model-editor-checks',
    CFBundleName='ModelEditorChecks',CFBundleExecutable='ModelEditorChecks',CFBundlePackageType='APPL',
    CFBundleVersion='1',CFBundleShortVersionString='1.0',MinimumOSVersion='27.0',
    LSRequiresIPhoneOS=True,UIDeviceFamily=[1,2],UILaunchScreen={})))
sdk=subprocess.check_output(['xcrun','--sdk','iphonesimulator','--show-sdk-path'],text=True).strip()
sources=[OUT/'Models.swift',OUT/'Owners.swift',OUT/'EditorOwner.swift',ROOT/'src/ios/SenkoProviders/Models/ModelEntry.swift',
    ROOT/'src/ios/SenkoProviders/Thinking/ThinkingLevelCatalog.swift',ROOT/'scripts/tests/model-editor/UIHarness.swift']
sources += [ROOT/'src/ios/Views/Providers'/name for name in ['ModelEditorPolicy.swift','ModelEditorAdapter.swift','ModelEditorFields.swift']]
subprocess.run(['xcrun','--sdk','iphonesimulator','swiftc','-sdk',sdk,'-target','arm64-apple-ios27.0-simulator',
    '-swift-version','5','-parse-as-library',*map(str,sources),'-o',str(app/'ModelEditorChecks')],check=True)
subprocess.run(['codesign','--force','--sign','-',str(app)],check=True)
print(app)
