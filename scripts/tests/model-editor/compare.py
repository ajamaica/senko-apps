import json,pathlib,sys
cases=[json.loads(s) for s in pathlib.Path(sys.argv[1]).read_text().splitlines()]
platform=sys.argv[2]
outputs=[json.loads(s) for s in pathlib.Path(sys.argv[3]).read_text().splitlines()]
assert len(cases)==len(outputs),(len(cases),len(outputs))
for case,output in zip(cases,outputs):
    for path,expected in case[platform].items():
        value=output
        for key in path.split('.'):
            value=value.get(key) if isinstance(value,dict) else None
        assert value==expected,(platform,case['name'],path,value,expected)
print(f"{platform}: {len(cases)} model-editor contract cases passed")
