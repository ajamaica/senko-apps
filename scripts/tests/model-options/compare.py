#!/usr/bin/env python3
import json,pathlib,sys
out=pathlib.Path(sys.argv[1])
def normalize(value):
    if isinstance(value,dict):return {k:sorted(v) if k=='warnings' else normalize(v) for k,v in value.items()}
    if isinstance(value,list):return [normalize(v) for v in value]
    return value
errors=[]
for platform in ([sys.argv[2]] if len(sys.argv)>2 else ['ios','android']):
    before=[json.loads(line) for line in (out/f'{platform}-before.jsonl').read_text().splitlines()]
    after=[json.loads(line) for line in (out/f'{platform}-after.jsonl').read_text().splitlines()]
    assert len(before)==len(after)
    for expected,actual in zip(before,after):
        assert expected['id']==actual['id']
        if platform=='android':actual['output'].pop('generationConfig',None)
        if json.dumps(normalize(expected),sort_keys=True)!=json.dumps(normalize(actual),sort_keys=True):
            errors.append({'platform':platform,'id':expected['id'],'before':expected['output'],'after':actual['output']})
    print(platform,len(before),'contracts compared')
(out/'differences.json').write_text(json.dumps(errors,ensure_ascii=False,indent=2))
if errors:
    print(json.dumps(errors[:8],ensure_ascii=False,indent=2));raise SystemExit(f'{len(errors)} mismatches')
print('Historical native contracts preserved across the synthetic corpus')
