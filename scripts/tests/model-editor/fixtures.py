"""Synthetic behavioral cases with explicit expectations for each native contract."""
import copy, json, pathlib, sys

ENTRY = dict(base=dict(id="sample", displayName="Catalog", contextWindow=8192,
    maxOutputTokens=1024, supportsReasoning=None, inputs=[], outputs=[]),
    overrides={}, custom=False, hidden=False)
cases=[]
def case(name, edits=None, ios=None, android=None, operation="save", entry=None):
    cases.append(dict(name=name,entry=copy.deepcopy(entry or ENTRY),edits=edits or {},
        operation=operation,ios=ios or {},android=android or {}))

case("initial",operation="seed",ios={"draft.contextWindowText":"8192","draft.modalities":[False]*6,"draft.maxTokensText":""},
    android={"draft.contextWindowText":"","draft.modalities":[False]*6,"draft.maxTokensText":""})
for mask in range(64):
    flags=[bool(mask&(1<<n)) for n in range(6)]
    inputs=[name for n,name in enumerate(["image","pdf","audio","video"]) if flags[n]]
    outputs=[name for n,name in enumerate(["image","audio"]) if flags[n+4]]
    case("modalities-"+str(mask),dict(modalities=flags),
         ios={"patch.overrides.inputs":["text"]+inputs,"patch.overrides.outputs":["text"]+outputs},
         android={"patch.overrides.inputs":inputs or None,"patch.overrides.outputs":outputs or None})
for raw,ios,android in [("",None,None),("no",None,None),("-3",-3,None),("0",0,None),("+42",42,42),
    (" 42 ",42,42),("\n42\n",None,42),("\u00a042\u00a0",42,42),("٤٢",None,42),("４２",None,42),
    ("2147483648",2147483648,None),("9223372036854775807",9223372036854775807,None),
    ("9223372036854775808",None,None),("4.2",None,None),("1_000",None,None)]:
    case("number-"+repr(raw),dict(contextWindowText=raw,maxTokensText=raw),
        ios={"patch.overrides.contextWindow":ios,"patch.overrides.maxOutputTokens":ios},
        android={"patch.overrides.contextWindow":android,"patch.overrides.maxOutputTokens":android})
for raw,ios,android in [("Catalog",None,None),(" Catalog "," Catalog ",None),
    ("  ",None,None),("\n","\n",None),(" User "," User ","User"),("名字 🐾","名字 🐾","名字 🐾")]:
    case("name-"+repr(raw),dict(displayName=raw),ios={"patch.overrides.displayName":ios},android={"patch.overrides.displayName":android})
for custom in [False,True]:
    entry=copy.deepcopy(ENTRY);entry['custom']=custom
    case("id-"+str(custom),dict(modelId="  renamed  "),entry=entry,
        ios={"patch.modelId":"renamed" if custom else "sample"},android={"patch.modelId":"  renamed  " if custom else "sample"})
    case("warning-"+str(custom),dict(maxTokensText="1025"),entry=entry,
        ios={"exceedsLimit":not custom,"patch.overrides.maxOutputTokens":1025},
        android={"exceedsLimit":True,"patch.overrides.maxOutputTokens":1025})
case("base-context",dict(contextWindowText="8192"),ios={"patch.overrides.contextWindow":None},android={"patch.overrides.contextWindow":8192})
case("thinking",dict(thinking=True),ios={"patch.overrides.supportsReasoning":True},android={"patch.overrides.supportsReasoning":True})
entry=copy.deepcopy(ENTRY);entry['hidden']=True;entry['overrides']=dict(displayName="Edited",supportsReasoning=True,inputs=["AUDIO_INPUT"])
case("reset",dict(hidden=False,modelId="unsaved"),entry=entry,operation="reset",
    ios={"patch.hidden":True,"draft.hidden":False,"draft.modelId":"unsaved","draft.thinking":False,"patch.reset":True},
    android={"patch.hidden":False,"draft.hidden":False,"draft.modelId":"sample","draft.thinking":False,"patch.reset":True})
case("overrides",entry=entry,operation="seed",ios={"draft.displayName":"Edited","draft.thinking":True,"draft.modalities":[False,False,True,False,False,False]},
    android={"draft.displayName":"Edited","draft.thinking":True,"draft.modalities":[False,False,True,False,False,False]})
pathlib.Path(sys.argv[1]).write_text(''.join(json.dumps(c,ensure_ascii=True)+'\n' for c in cases))
print(f"{len(cases)} model-editor native contract cases")
