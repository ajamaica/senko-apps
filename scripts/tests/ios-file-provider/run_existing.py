"""Run existing File Provider regression tests without displaying original implementations."""
import argparse,fcntl,hashlib,json,re,subprocess,tempfile,time
from pathlib import Path
HERE=Path(__file__).resolve().parent;ROOT=HERE.parents[2]
DEV=Path('/Applications/Xcode.app/Contents/Developer');GIT=str(DEV/'usr/bin/git');REF='HEAD'
p=argparse.ArgumentParser();p.add_argument('--output',type=Path,required=True);a=p.parse_args();out=a.output.resolve();out.mkdir(parents=True,exist_ok=False)
sha=lambda data:hashlib.sha256(data).hexdigest()
receipt={'ref':subprocess.check_output([GIT,'rev-parse',REF],cwd=ROOT,text=True).strip(),'sources':{},'fixtures':{},'started_at':time.time()}
source_paths=['src/ios/FileProvider/ProviderFileRecord.swift','src/ios/FileProvider/ProviderDirectoryEnumerator.swift','src/ios/FileProvider/FileProviderRules.swift','src/ios/FileProvider/FileProviderDisk.swift']
support=ROOT/'scripts/tests/FileProviderTestSupport.swift';test=ROOT/'scripts/tests/FileProviderEnumerationChecks.swift'
receipt['fixtures']={str(x):sha(x.read_bytes()) for x in [support,test]}
methods=re.findall(r'    func (test\w+)\(\)',test.read_text())
runner=out/'main.swift';runner.write_text('import XCTest\nimport Foundation\nlet suite = FileProviderEnumerationChecks.defaultTestSuite\nsuite.run()\nexit(suite.testRun?.hasSucceeded == true ? 0 : 1)\n')
common=[str(DEV/'Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc'),'-swift-version','5','-sdk',str(DEV/'Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk'),'-target','arm64-apple-macos15.0']
with tempfile.TemporaryDirectory(prefix='senko-fp-enum-opaque-') as directory:
 paths=[]
 for name in source_paths:
  raw=(ROOT/name).read_bytes();receipt['sources'][name]=sha(raw);path=Path(directory)/Path(name).name;path.write_bytes(raw);paths.append(str(path))
 commands=[common+['-emit-library','-emit-module','-enable-testing','-module-name','FileProviderCore',*paths,str(support),'-o',str(out/'libFileProviderCore.dylib'),'-emit-module-path',str(out/'FileProviderCore.swiftmodule')],common+['-F',str(DEV/'Platforms/MacOSX.platform/Developer/Library/Frameworks'),'-I',str(DEV/'Platforms/MacOSX.platform/Developer/usr/lib'),'-L',str(DEV/'Platforms/MacOSX.platform/Developer/usr/lib'),'-Xlinker','-rpath','-Xlinker',str(DEV/'Platforms/MacOSX.platform/Developer/usr/lib'),'-Xlinker','-rpath','-Xlinker',str(DEV/'Platforms/MacOSX.platform/Developer/Library/Frameworks'),'-I',str(out),'-L',str(out),'-lFileProviderCore','-Xlinker','-rpath','-Xlinker',str(out),str(test),str(runner),'-o',str(out/'checks')]]
 with open('/tmp/senko-compiler.lock','a') as lock:
  fcntl.flock(lock,fcntl.LOCK_EX)
  for i,cmd in enumerate(commands):
   result=subprocess.run(cmd,capture_output=True);(out/f'compile-{i}.log').write_bytes(result.stdout+result.stderr)
   if result.returncode:
    print('\n'.join(line for line in result.stderr.decode().splitlines() if ': error:' in line));receipt['compileExit']=result.returncode;(out/'receipt.json').write_text(json.dumps(receipt,indent=2));raise SystemExit(result.returncode)
receipt['compileExit']=0
run=subprocess.run([str(out/'checks')],capture_output=True,timeout=120);(out/'run.log').write_bytes(run.stdout+run.stderr);receipt.update(runExit=run.returncode,tests=len(methods),finished_at=time.time());(out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n');print('Run exit',run.returncode,'tests',len(methods))
for line in (run.stdout+run.stderr).decode().splitlines():
 if ' failed ' in line or 'Executed ' in line:print(line)
