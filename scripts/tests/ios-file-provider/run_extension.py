"""Run the existing extension and full-disk suite in isolated scratch containers."""
import argparse,fcntl,hashlib,json,os,subprocess,time
from pathlib import Path
ROOT=Path(__file__).resolve().parents[3]
p=argparse.ArgumentParser();p.add_argument('--output',type=Path,required=True);a=p.parse_args();out=a.output.resolve();out.mkdir(parents=True,exist_ok=False)
paths=[f'src/ios/FileProvider/{name}.swift' for name in ['SenkoFilesExtension','FileProviderRules','FileProviderDisk','ProviderFileRecord','ProviderDirectoryEnumerator','ProviderSyncTrace']]+['src/ios/SenkoShell/ExternalFolders/SharedFolderVisibility.swift','scripts/tests/file-provider-extension/run.sh','scripts/tests/file-provider-extension/ExtensionChecks.swift']
receipt={'started_at':time.time(),'sources':{name:hashlib.sha256((ROOT/name).read_bytes()).hexdigest() for name in paths}}
links=Path('/Users/jarvis/Library/Developer/Toolchains');backup=Path('/Users/jarvis/Library/Developer/senko-ios-zero-toolchain-links');names=['swift-6.3.3-RELEASE.xctoolchain','swift-latest.xctoolchain'];moved=[]
env=os.environ.copy();env['DEVELOPER_DIR']='/Applications/Xcode.app/Contents/Developer';env['PATH']='/Applications/Xcode.app/Contents/Developer/usr/bin:'+env['PATH'];env.pop('TOOLCHAINS',None)
with open('/tmp/senko-compiler.lock','a') as lease:
 fcntl.flock(lease,fcntl.LOCK_EX)
 try:
  backup.mkdir(exist_ok=False)
  for name in names:
   assert (links/name).is_symlink();os.rename(links/name,backup/name);moved.append(name)
  with (out/'run.log').open('w') as log:
   result=subprocess.run(['bash','scripts/tests/file-provider-extension/run.sh',str(out/'work')],cwd=ROOT,stdout=log,stderr=subprocess.STDOUT,env=env,timeout=900)
  receipt['returncode']=result.returncode
 finally:
  for name in moved:
   assert not os.path.lexists(links/name);os.rename(backup/name,links/name)
  backup.rmdir()
receipt['finished_at']=time.time();(out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
for line in (out/'run.log').read_text(errors='replace').splitlines():
 if ': error:' in line or line.startswith('error:') or 'Executed ' in line or ' failed ' in line:print(line)
print('Extension gate exit:',receipt['returncode'])
