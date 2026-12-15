#!/usr/bin/env python3
"""Synthetic option inputs: no live providers, filesystem paths, or credentials."""
import json, pathlib, random, sys
cases = ['not json', '', '[]', 'null', '{}', '{"passthrough":{}}']
values = [None, True, False, 0, -2, 3, 3.25, '', ' ', '2', '2.5', 'text', [], [1, None], {}, {'x': [1, True, None]}]
for key in ['passthrough', 'extra_body', 'extra_headers', 'endpoint', 'image_endpoint', 'endpoint_path',
            'prompt', 'n', 'size', 'quality', 'generation_config']:
    for value in values: cases.append(json.dumps({key:value}, ensure_ascii=False))
for key in ['endpoint', 'method', 'body_mode', 'headers', 'body']:
    for value in values: cases.append(json.dumps({'passthrough':{key:value}}, ensure_ascii=False))
for key in ['method', 'body_mode']:
    for value in ['GET','get','Patch',' PUT ','DELETE','HEAD','replace','REPLACE','merge','no']:
        cases.append(json.dumps({'passthrough':{key:value}}))
cases += [json.dumps(o,ensure_ascii=False) for o in [
    {'passthrough':{'endpoint':' /v2/run?test=synthetic ', 'method':'patch','body_mode':'REPLACE','headers':{'X-Test':'yes','Bad':42,'Nil':None},'body':{'model':'test','nested':{'x':[True,None,'🌙']}}}},
    {'image':[{'url':'synthetic'}], 'watermark':False, 'extra_body':{'watermark':True,'messages':[]}, 'messages':[]},
    {'Pass_Through':{},'request':{'body':{}},'generation_config':{'body':{}}},
    {'generation_config':{'n':3,'size':'nested','quality':'low'},'n':2,'size':'top','quality':'high'},
    {'generation_config':{'n':'bad','number_of_images':4,'size':'','image_size':'2K'},'n':'bad','size':''},
    {'image_endpoint':'','endpoint':'/test','generation_config':{'image_endpoint':'images-gen'}},
    {'generation_config':{'aspect_ratio':'16:9','imageSize':'2K','imageConfig':{'kept':True},'seed':1}},
    {'extra_body':{'large':9007199254740993, 'null':None},'extra_headers':{'A':'','B':False}},
]]
for n in [2147483647,2147483648,4294967297,9223372036854775807,-9223372036854775808,1e20,'NaN','Infinity']:
    cases.append(json.dumps({'n':n,'generation_config':{'n':4}}))
for value in ['auto','images-gen','images_generations','IMAGES-GENERATIONS','chat','chat_completions',' chat ', '/v1/test', '\u200b/path\u200b', '\u00a0/path\u00a0']:
    cases.append(json.dumps({'image_endpoint':value,'endpoint_path':value,'passthrough':{'endpoint':value}},ensure_ascii=False))
rng=random.Random(447)
keys=['prompt','n','size','quality','endpoint','image_endpoint','endpoint_path','extra_body','extra_headers','passthrough','generation_config','custom']
for _ in range(300):
    obj={k:rng.choice(values) for k in rng.sample(keys,rng.randint(1,8))}
    if rng.choice([True,False]):obj['generation_config']={k:rng.choice(values) for k in ['n','number_of_images','size','image_size','quality']}
    cases.append(json.dumps(obj,ensure_ascii=False))
# Payload precision/depth is outside option validation and must survive the ABI.
for value in [123456789012345678901234567890123456789, 18446744073709551615, 1.234567890123456789]:
    cases.append(json.dumps({'extra_body':{'opaque':value},'passthrough':{'body':{'opaque':value}}}))
for depth in [127,256]:
    nested = '[' * depth + '123456789012345678901234567890123456789' + ']' * depth
    cases.append('{"extra_body":{"nested":' + nested + '}}')
cases += ["{n:2,size:'small'}", '{"n":2,"n":3}', '{"extra_body":{"x":1,"x":2}}', '{"n":2} trailing']
path=pathlib.Path(sys.argv[1]);path.parent.mkdir(parents=True,exist_ok=True)
path.write_text(''.join(json.dumps({'id':i,'input':s},ensure_ascii=False)+'\n' for i,s in enumerate(cases)))
print(f'{len(cases)} independent synthetic option inputs')
