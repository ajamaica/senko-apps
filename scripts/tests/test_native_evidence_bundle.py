import hashlib,io,json,os,stat,tarfile,tempfile,unittest
from pathlib import Path
import native_evidence_bundle as bundle

class BundleTests(unittest.TestCase):
 def archive(self,path,manifest,members):
  raw=json.dumps(manifest).encode()
  with tarfile.open(path,'w:gz') as archive:
   item=tarfile.TarInfo('manifest.json');item.size=len(raw);item.mode=0o644;archive.addfile(item,io.BytesIO(raw))
   for name,data,kind in members:
    item=tarfile.TarInfo(name);item.mode=0o644
    if kind=='symlink':item.type=tarfile.SYMTYPE;item.linkname='../outside';archive.addfile(item)
    else:item.size=len(data);archive.addfile(item,io.BytesIO(data))
 def manifest(self,name='record/case.json',data=b'case'):
  return {'schema':1,'files':{name:{'sha256':hashlib.sha256(data).hexdigest(),'size':len(data),'mode':0o644}},'totalBytes':len(data)}
 def test_roundtrip_and_executable_mode(self):
  with tempfile.TemporaryDirectory() as directory:
   root=Path(directory);source=root/'source';source.mkdir();(source/'case.json').write_bytes(b'actual raw case');(source/'binary').write_bytes(b'binary');(source/'binary').chmod(0o755)
   result=bundle.pack(root/'evidence.tar.gz',['record='+str(source)])
   restored=root/'restored';bundle.restore(root/'evidence.tar.gz',result['sha256'],restored)
   self.assertEqual((restored/'record/case.json').read_bytes(),b'actual raw case')
   self.assertEqual(stat.S_IMODE((restored/'record/binary').stat().st_mode),0o755)
   self.assertEqual(result['files'],2)
 def test_archive_digest_checked_before_output(self):
  with tempfile.TemporaryDirectory() as directory:
   root=Path(directory);archive=root/'bad';archive.write_bytes(b'not a tar')
   with self.assertRaises(ValueError):bundle.restore(archive,'0'*64,root/'out')
   self.assertFalse((root/'out').exists())
 def test_malicious_or_corrupt_members_fail_without_installation(self):
  scenarios={
   'traversal':(self.manifest('../outside'),[('../outside',b'case','file')]),
   'absolute':(self.manifest('/outside'),[('/outside',b'case','file')]),
   'symlink':(self.manifest(),[('record/case.json',b'','symlink')]),
   'corrupt':(self.manifest(),[('record/case.json',b'fake','file')]),
   'duplicate':(self.manifest(),[('record/case.json',b'case','file')]*2),
   'missing':(self.manifest(),[]),
   'extra':(self.manifest(),[('record/case.json',b'case','file'),('record/extra',b'x','file')]),
   'size':(self.manifest(),[('record/case.json',b'too long','file')]),
  }
  for name,(manifest,members) in scenarios.items():
   with self.subTest(name=name),tempfile.TemporaryDirectory() as directory:
    root=Path(directory);archive=root/'bad.tar.gz';self.archive(archive,manifest,members)
    with self.assertRaises(ValueError):bundle.restore(archive,bundle.sha256(archive),root/'out')
    self.assertFalse((root/'out').exists());self.assertFalse((root/'outside').exists())
 def test_pack_rejects_links_and_existing_sidecars(self):
  with tempfile.TemporaryDirectory() as directory:
   root=Path(directory);source=root/'source';source.mkdir();(source/'file').write_bytes(b'content');(source/'link').symlink_to('file')
   with self.assertRaises(ValueError):bundle.pack(root/'out.tar.gz',['record='+str(source)])
   (source/'link').unlink();(root/'out.tar.gz.manifest.json').write_text('untouched')
   with self.assertRaises(ValueError):bundle.pack(root/'out.tar.gz',['record='+str(source)])
   self.assertEqual((root/'out.tar.gz.manifest.json').read_text(),'untouched')
 def test_manifest_schema_and_duplicate_keys(self):
  for name in ['root/../file','root//file','root/./file','root\\file','C:/outside','root/file:stream','single']:
   with self.subTest(name=name),self.assertRaises(ValueError):bundle.validate_manifest(self.manifest(name))
  with self.assertRaises(ValueError):bundle.unique_object([('files',{}),('files',{})])
  for key,value in [('schema',True),('totalBytes',4.0)]:
   manifest=self.manifest();manifest[key]=value
   with self.assertRaises(ValueError):bundle.validate_manifest(manifest)
  manifest=self.manifest();manifest['files']['record/case.json']['mode']=420.0
  with self.assertRaises(ValueError):bundle.validate_manifest(manifest)
if __name__=='__main__':unittest.main()
