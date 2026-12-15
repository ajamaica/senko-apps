#!/usr/bin/env python3
"""Independent ZIP producer and byte-level corruption cases for every native adapter."""
import io, pathlib, struct, sys, zipfile, warnings
out = pathlib.Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
cases = []
def packet(entries):
    return b'SKA1' + struct.pack('<I', len(entries)) + b''.join(
        struct.pack('<II', len(name.encode()), len(data)) + name.encode() + data for name, data in entries)
def save(name, data, entries=None, local_entries=None):
    (out/(name+'.zip')).write_bytes(data)
    if entries is not None:
        (out/(name+'.packet')).write_bytes(packet(entries))
        (out/(name+'.local.packet')).write_bytes(packet(entries if local_entries is None else local_entries))
    cases.append((name, 'ok' if entries is not None else 'error'))
def archive(entries, method=0, streaming=False, zip64=False, comment=b''):
    class Stream(io.BytesIO):
        def seekable(self): return False
        def seek(self,*args): raise io.UnsupportedOperation()
    stream = Stream() if streaming else io.BytesIO()
    with warnings.catch_warnings():
        warnings.simplefilter('ignore')
        with zipfile.ZipFile(stream, 'w', compression=method) as writer:
            writer.comment = comment
            for name, data in entries:
                if zip64:
                    info=zipfile.ZipInfo(name);info.compress_type=method
                    with writer.open(info, 'w', force_zip64=True) as f:f.write(data)
                else:writer.writestr(name, data)
    return stream.getvalue()
entries=[('sample/',b''),('sample/SKILL.md',b'---\nname: sample\n---\nInstructions'),('sample/scripts/run.py',b'print("hello")'),('sample/assets/日本語.bin',bytes(range(256))),('sample/.hidden',b'kept by codec')]
for method in [0,8]:
    for stream in [False,True]:
        for large in [False,True]:
            save(f'valid-{method}-{int(stream)}-{int(large)}',archive(entries,method,stream,large,b'comment PK\x05\x06 not a footer'),entries)
for name, files in [('empty',[]),('empty-file',[('SKILL.md',b'')]),('case',[('A',b'a'),('a',b'b')]),('hidden',[('.hidden/a',b'x')]),('root',[('SKILL.md',b'# Skill'),('assets/x',b'x')])]:
    save('valid-'+name,archive(files),files)
base=bytearray(archive([('SKILL.md',b'original')]))
cd=base.index(b'PK\x01\x02');end=len(base)-22
for name, offset, replacement in [
 ('payload-crc',30+len('SKILL.md'),b'X'),('local-signature',0,b'X'),
 ('local-name',30,b'X'),('central-name',cd+46,b'X'),('local-size',18,struct.pack('<I',1)),
 ('local-method',8,b'\x08\x00'),('directory-count',end+8,b'\x00'*4),
 ('directory-size',end+12,b'\x00'*4),('split',end+4,b'\x01\x00'),
 ('over-limit-size',cd+24,struct.pack('<I',40*1024*1024+1))]:
    bad=base.copy();bad[offset:offset+len(replacement)]=replacement;save('invalid-'+name,bad)
for name in ['', '../escape','/absolute','a/../escape','./x','a//b','a\\b','C:/x']:
    if not name: continue # Python cannot emit an empty name; mutate it below.
    save('invalid-path-'+str(len(cases)),archive([(name,b'x')]))
for name, files in [('duplicate',[('x',b'a'),('x',b'b')]),('prefix',[('a/b',b'x'),('a',b'x')]),('file-directory',[('a/',b''),('a',b'x')]),('directory-data',[('a/',b'x')])]:
    save('invalid-'+name,archive(files))
save('invalid-truncated',base[:-1]);save('invalid-trailer',base+b'x')
bad=base.copy();struct.pack_into('<H',bad,6,1);struct.pack_into('<H',bad,cd+8,1);save('invalid-encrypted',bad)
bad=base.copy();bad[30]=0;bad[cd+46]=0;save('invalid-nul',bad)
bad=base.copy();struct.pack_into('<I',bad,cd+38,0o120777<<16);save('invalid-symlink',bad)
save('invalid-many',archive([(str(i),b'') for i in range(2049)]))
save('invalid-expanded',archive([('bomb',bytes(40*1024*1024+1))],8))
save('invalid-archive-size',bytes(20*1024*1024+1))
# An unsigned descriptor is legal; fix the EOCD offset after removing its signature.
stream=bytearray(archive([('SKILL.md',b'descriptor')],8,True));where=stream.index(b'PK\x07\x08')
del stream[where:where+4];struct.pack_into('<I',stream,len(stream)-6,struct.unpack_from('<I',stream,len(stream)-6)[0]-4)
save('valid-unsigned-descriptor',stream,[('SKILL.md',b'descriptor')])
bad=stream.copy();bad[where]^=1;save('invalid-descriptor',bad)
# A second entry's local header inside the first entry's payload must be rejected.
local=archive([('b',b'x')]);local=local[:local.index(b'PK\x01\x02')]
bad=bytearray(archive([('a',local),('b',b'x')]))
first=bad.index(b'PK\x01\x02');second=bad.index(b'PK\x01\x02',first+4)
struct.pack_into('<I',bad,second+42,31)
save('invalid-overlap',bad)
physical=[('first/SKILL.md',b'first'),('second/SKILL.md',b'second')]
reordered=archive(physical);start=reordered.index(b'PK\x01\x02');first_size=46+len(physical[0][0]);end=len(reordered)-22
reordered=reordered[:start]+reordered[start+first_size:end]+reordered[start:start+first_size]+reordered[end:]
save('valid-directory-order',reordered,list(reversed(physical)),physical)
(out/'manifest.tsv').write_text(''.join(name+'\t'+result+'\n' for name,result in cases))
print(f'{len(cases)} ZIP cases generated')
