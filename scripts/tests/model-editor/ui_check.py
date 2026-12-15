#!/usr/bin/env python3
"""Drive the disposable iOS app with agent-device >=0.14; no real user data.
Build/install with ios_ui.py first. Optional argument: simulator name.
"""
import json,subprocess,sys
SESSION='senko-model-editor'
def action(*args):
    completed=subprocess.run(['agent-device',*args,'--session',SESSION,'--json'],text=True,capture_output=True)
    if completed.returncode:raise RuntimeError(completed.stdout+completed.stderr)
    result=json.loads(completed.stdout)
    if not result.get('success'):raise RuntimeError(result)
    if result.get('data',{}).get('pass') is False:raise AssertionError(result)
    print(' '.join(args),flush=True)
    return result.get('data',{})
def node(identifier):return action('get','attrs',f'id="{identifier}"')['node']
def fill(identifier,value):
    action('fill',f'id="{identifier}"',value)
    assert node(identifier).get('value')==value,(identifier,node(identifier))
def observation(expected):
    action('wait','id="saved-observation"','5000')
    value=node('saved-observation')
    assert value.get('label')==expected,value

action('open','com.usesenko.model-editor-checks','--platform','ios','--device',
       sys.argv[1] if len(sys.argv)>1 else 'Senko-Model-Editor','--relaunch')
action('press','label="Edit custom"')
fill('model-editor.name','Adjusted name')
fill('model-editor.context','20000')
fill('model-editor.tokens','2048')
action('press','id="model-editor.save"')
saved='Saved Adjusted name|custom-one|hidden=false|thinking=false|ceiling=nil|context=20000|tokens=2048'
observation(saved)
action('press','label="Edit custom"')
assert node('model-editor.name')['value']=='Adjusted name'
assert node('model-editor.context')['value']=='20000'
assert node('model-editor.tokens')['value']=='2048'
fill('model-editor.name','Discard me')
action('press','label="Cancel"')
observation(saved)
action('press','label="Edit builtin"')
action('press','id="model-editor.force-thinking"')
action('wait','label="Enable"','5000')
action('press','label="Enable"')
action('wait','id="model-editor.thinking-supported"','5000')
action('is','visible','role="text" id="model-editor.thinking-supported"')
fill('model-editor.tokens','2048')
action('is','visible','role="text" id="model-editor.limit-warning"')
action('press','label="Cancel"')
observation(saved)
action('press','label="Edit builtin"')
for attempt in range(5):
    try:
        if node('model-editor.reset').get('hittable'):break
    except RuntimeError:pass
    if attempt==4:raise AssertionError('Reset control did not become visible')
    action('scroll','down')
    action('snapshot','-i')
action('press','id="model-editor.reset"')
action('wait','label="Reset"','5000')
action('press','label="Reset"')
action('press','id="model-editor.save"')
observation('Saved Catalog model|builtin-one|hidden=false|thinking=false|ceiling=nil|context=8192|tokens=1024')
print('iOS UI: field targeting, Save, reopen, Cancel, thinking confirmation, warning and Reset/resave passed',flush=True)
