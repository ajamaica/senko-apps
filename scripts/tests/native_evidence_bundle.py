#!/usr/bin/env python3
"""Package/restore portable native evidence with content integrity and safe paths."""
import argparse,fnmatch,gzip,hashlib,io,json,os,re,tarfile,tempfile
from pathlib import Path,PurePosixPath
SCHEMA=1
MAX_MANIFEST=32*1024*1024
MAX_TOTAL=8*1024*1024*1024

def sha256(path):
 value=hashlib.sha256()
 with path.open('rb') as stream:
  for chunk in iter(lambda:stream.read(1024*1024),b''):value.update(chunk)
 return value.hexdigest()

def safe_name(name):
 if not isinstance(name,str) or not name or '\\' in name or ':' in name:raise ValueError('Invalid archive path')
 path=PurePosixPath(name)
 if path.is_absolute() or str(path)!=name or any(p in {'..','.'} for p in path.parts):raise ValueError('Unsafe archive path')
 return path

def unique_object(pairs):
 result={}
 for key,value in pairs:
  if key in result:raise ValueError('Duplicate manifest key')
  result[key]=value
 return result

def validate_manifest(manifest):
 if not isinstance(manifest,dict) or set(manifest)!={'schema','files','totalBytes'} or type(manifest['schema']) is not int or manifest['schema']!=SCHEMA or type(manifest['totalBytes']) is not int or not isinstance(manifest['files'],dict):raise ValueError('Invalid evidence manifest')
 total=0
 for name,item in manifest['files'].items():
  safe_name(name)
  if name=='manifest.json' or len(PurePosixPath(name).parts)<2:raise ValueError('Evidence must be inside a labeled root')
  if not isinstance(item,dict) or set(item)!={'sha256','size','mode'} or not isinstance(item['sha256'],str) or not re.fullmatch('[0-9a-f]{64}',item['sha256']):raise ValueError('Invalid file digest')
  if type(item['size']) is not int or item['size']<0 or type(item['mode']) is not int or item['mode'] not in [0o644,0o755]:raise ValueError('Invalid file metadata')
  total+=item['size']
 if not manifest['files'] or total!=manifest['totalBytes'] or total>MAX_TOTAL:raise ValueError('Invalid evidence size')
 return manifest

def pack(output,roots,exclude=()):
 if any(path.exists() for path in [output,output.with_name(output.name+'.manifest.json'),output.with_name(output.name+'.integrity.json')]):raise ValueError('Fresh archive/sidecar paths required')
 sources={};labels=set()
 for entry in roots:
  label,separator,value=entry.partition('=')
  if not separator or not re.fullmatch('[a-zA-Z0-9_-]+',label) or label in labels:raise ValueError('Unique label=directory roots required')
  labels.add(label);root=Path(value)
  if not root.is_dir() or root.is_symlink():raise ValueError('Evidence root must be a regular directory')
  for path in sorted(root.rglob('*')):
   if path.is_symlink():raise ValueError('Evidence symlinks are forbidden')
   if path.is_dir():continue
   if not path.is_file():raise ValueError('Evidence contains nonregular file')
   name=label+'/'+path.relative_to(root).as_posix();safe_name(name)
   if any(fnmatch.fnmatch(name,pattern) for pattern in exclude):continue
   sources[name]=path
 files={name:{'sha256':sha256(path),'size':path.stat().st_size,'mode':0o755 if path.stat().st_mode&0o111 else 0o644} for name,path in sources.items()}
 manifest=validate_manifest({'schema':SCHEMA,'files':files,'totalBytes':sum(v['size'] for v in files.values())})
 raw=json.dumps(manifest,sort_keys=True,separators=(',',':')).encode()
 if len(raw)>MAX_MANIFEST:raise ValueError('Manifest too large')
 output.parent.mkdir(parents=True,exist_ok=True)
 try:
  with output.open('xb') as destination,gzip.GzipFile(fileobj=destination,mode='wb',mtime=0,filename='') as zipped,tarfile.open(fileobj=zipped,mode='w|',format=tarfile.PAX_FORMAT) as archive:
   member=tarfile.TarInfo('manifest.json');member.size=len(raw);member.mode=0o644;archive.addfile(member,io.BytesIO(raw))
   for name,path in sources.items():
    member=tarfile.TarInfo(name);member.size=files[name]['size'];member.mode=files[name]['mode']
    with path.open('rb') as stream:archive.addfile(member,stream)
    if path.stat().st_size!=member.size or sha256(path)!=files[name]['sha256']:raise ValueError('Evidence changed while packaging')
 except BaseException:
  output.unlink(missing_ok=True);raise
 manifest_path=output.with_name(output.name+'.manifest.json');manifest_path.write_bytes(raw+b'\n')
 integrity={'schema':SCHEMA,'archive':output.name,'sha256':sha256(output),'archiveBytes':output.stat().st_size,'manifestSha256':hashlib.sha256(raw).hexdigest(),'files':len(files),'totalBytes':manifest['totalBytes']}
 output.with_name(output.name+'.integrity.json').write_text(json.dumps(integrity,indent=2,sort_keys=True)+'\n')
 return integrity

def restore(archive,expected,output):
 if not re.fullmatch('[0-9a-f]{64}',expected) or sha256(archive)!=expected:raise ValueError('Archive digest mismatch')
 if output.exists():raise ValueError('Fresh restore directory required')
 output.parent.mkdir(parents=True,exist_ok=True)
 with tempfile.TemporaryDirectory(prefix='.native-evidence-',dir=output.parent) as scratch:
  staging=Path(scratch)/'restored';staging.mkdir();seen=set()
  with tarfile.open(archive,mode='r|gz') as bundle:
   first=bundle.next()
   if first is None or first.name!='manifest.json' or not first.isreg() or first.size>MAX_MANIFEST:raise ValueError('Leading regular manifest required')
   stream=bundle.extractfile(first)
   if stream is None:raise ValueError('Missing manifest bytes')
   manifest=validate_manifest(json.loads(stream.read(MAX_MANIFEST+1),object_pairs_hook=unique_object))
   for member in bundle:
    if member is first:continue
    name=member.name;safe_name(name)
    if name in seen or name not in manifest['files'] or not member.isreg():raise ValueError('Unexpected/duplicate/nonregular archive member')
    expected_file=manifest['files'][name]
    if member.size!=expected_file['size'] or member.mode!=expected_file['mode']:raise ValueError('Archive file metadata mismatch')
    seen.add(name);target=staging.joinpath(*PurePosixPath(name).parts);target.parent.mkdir(parents=True,exist_ok=True)
    source=bundle.extractfile(member)
    if source is None:raise ValueError('Missing file bytes')
    digest=hashlib.sha256();written=0
    with target.open('xb') as destination:
     while chunk:=source.read(1024*1024):
      written+=len(chunk)
      if written>expected_file['size']:raise ValueError('Oversized evidence file')
      destination.write(chunk);digest.update(chunk)
    if written!=expected_file['size'] or digest.hexdigest()!=expected_file['sha256']:raise ValueError('Evidence file digest mismatch')
    target.chmod(expected_file['mode'])
   if seen!=set(manifest['files']):raise ValueError('Missing evidence files')
  if output.exists():raise ValueError('Restore destination appeared during verification')
  os.rename(staging,output)
 return {'files':len(seen),'totalBytes':manifest['totalBytes']}

def main():
 parser=argparse.ArgumentParser(description=__doc__);sub=parser.add_subparsers(dest='command',required=True)
 create=sub.add_parser('pack');create.add_argument('--output',type=Path,required=True);create.add_argument('--root',action='append',required=True);create.add_argument('--exclude',action='append',default=[])
 extract=sub.add_parser('restore');extract.add_argument('--archive',type=Path,required=True);extract.add_argument('--sha256',required=True);extract.add_argument('--output',type=Path,required=True)
 args=parser.parse_args()
 result=pack(args.output,args.root,args.exclude) if args.command=='pack' else restore(args.archive,args.sha256,args.output)
 print(json.dumps(result,sort_keys=True))
if __name__=='__main__':main()
