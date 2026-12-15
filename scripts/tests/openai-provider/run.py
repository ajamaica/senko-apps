#!/usr/bin/env python3
"""Exercise complete OpenAI transport sources with offline app-service boundaries."""
from pathlib import Path
import argparse, subprocess, tempfile, shutil, re
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--ref', help='Compile original provider bodies from this revision without displaying them')
args, remaining=parser.parse_known_args()
root=Path(__file__).resolve().parents[3];ios=root/'src/ios';here=Path(__file__).resolve().parent

def declaration(source, name, kind='enum'):
 match=re.search(r'^(?:private |public |final )?'+kind+r' '+name+r'\b',source,re.M);assert match,name
 start=match.start();i=source.index('{',start)+1;depth=1
 while depth:
  if source[i]=='{':depth+=1
  elif source[i]=='}':depth-=1
  i+=1
 return source[start:i]

def member(source, signature):
 start=source.index('    '+signature);end=source.index('\n    }',start)+len('\n    }')
 return source[start:end]

with tempfile.TemporaryDirectory(prefix='senko-openai-provider-') as folder:
 package=Path(folder);module=package/'Sources/Senko';tests=package/'Tests/SenkoTests'
 module.mkdir(parents=True);tests.mkdir(parents=True)
 (package/'Package.swift').write_text('''// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "SenkoOpenAIProviderChecks", platforms: [.macOS(.v14)], targets: [.target(name: "Senko"), .testTarget(name: "SenkoTests", dependencies: ["Senko"])])
''')
 for path in (ios/'SenkoProviders/Models').glob('*.swift'):shutil.copy(path,module)
 for path in (ios/'SenkoProviders/Transport').glob('*.swift'):shutil.copy(path,module)
 for path in (ios/'SenkoProviders/Thinking').glob('*.swift'):shutil.copy(path,module)
 for path in (ios/'SenkoProviders/Diagnostics').glob('*.swift'):shutil.copy(path,module)
 for path in (ios/'Providers/Thinking').glob('*.swift'):shutil.copy(path,module)
 for folder in ['Providers/OpenAI', 'SenkoProviders/OpenAI']:
  if args.ref and folder == 'SenkoProviders/OpenAI':continue
  for path in (ios/folder).glob('*.swift'):shutil.copy(path,module)
 if args.ref:
  for name in ['OpenAIProvider.swift', 'OpenAIAgentProvider.swift']:
   path='src/ios/Providers/OpenAI/'+name
   (module/name).write_text(subprocess.check_output(['git','show',args.ref+':'+path],cwd=root,text=True))
 # Darwin exposes this iOS-only API on macOS as unavailable. Only the host
 # copy replaces the call with a deterministic memory budget.
 provider=module/'OpenAIProvider.swift'
 provider.write_text(provider.read_text().replace('os_proc_available_memory()', 'hostAvailableMemory()'))
 for name in ['Providers/AgentToolJSONEncoder.swift','Shared/LLMSessionRegistry.swift','SenkoTests/TestSupport_AppLogger.swift']:
  shutil.copy(ios/name,module)
 # Factory bodies remain opaque; only the public OpenAI construction paths run.
 factory=ios/'SenkoProviders/Construction/LLMProviderFactory.swift'
 if not factory.exists():factory=ios/'Providers/LLMProviderFactory.swift'
 source=factory.read_text()
 methods='\n'.join(member(source,'static func '+name+'(') for name in ['makeOpenAIProvider','makeOpenAIResponsesProvider','makeOpenRouterProvider','makeManagedProvider'])
 for name in ['applyAzure','applyCustomUserAgent']:
  signature=re.search(r'(?:private )?static func '+name+r'\(',source).group()
  methods+='\n'+member(source,signature)
 if factory.parent.name == 'Construction':
  for name in ['key', 'manualToken']:methods+='\n'+member(source,'private static func '+name+'(')
 (module/'Factory.swift').write_text('import Foundation\n@MainActor enum LLMProviderFactory {\n'+methods+'\n}\n')
 for filename, names in [('AnthropicProvider',['parseClaudeVersion','modelUsesAdaptiveThinking','modelAcceptsExplicitThinkingDisabled']),('AnthropicAgentProvider',['thinkingBudget','thinkingEffort'])]:
  path=ios/'SenkoProviders/Anthropic'/(filename+'.swift')
  if not path.exists():path=ios/'Providers/Anthropic'/(filename+'.swift')
  source=path.read_text()
  methods='\n'.join(member(source,'static func '+name+'(') for name in names)
  (module/(filename+'.swift')).write_text('import Foundation\nenum '+filename+' {\n'+methods+'\n}\n')
 shutil.copy(here/'Boundaries.swift',module)
 source=(ios/'SenkoTests/Characterization/Providers/ProviderCharSupport.swift').read_text()
 (tests/'ProviderCharSupport.swift').write_text(source)
 source=(ios/'SenkoTests/Characterization/CharacterizationSupport.swift').read_text()
 (tests/'CharJSON.swift').write_text('import Foundation\n'+declaration(source,'CharJSON'))
 for name in ['OpenAIWireCharacterizationTests.swift', 'OpenAITransportCharacterizationTests.swift']:
  shutil.copy(ios/'SenkoTests/Characterization/Providers'/name,tests)
 shutil.copy(ios/'SenkoTests/ModelEntryOverlayTests.swift',tests)
 shutil.copy(ios/'SenkoTests/SenkoProviders/ProviderRequestCaptureTests.swift',tests)
 for path in here.glob('*Tests.swift'):
  if args.ref and path.name == 'OpenAIRequestRecordTests.swift':continue
  shutil.copy(path,tests)
 result=subprocess.run(['swift','test','--package-path',str(package),'--jobs','3',*remaining],capture_output=True,text=True)
 if result.returncode:
  with tempfile.NamedTemporaryFile(mode='w',prefix='senko-openai-provider-failure-',suffix='.log',delete=False) as log:log.write(result.stdout+result.stderr)
  print('Full compiler/test output saved to '+log.name)
 for line in (result.stdout+result.stderr).splitlines():
  if (line.startswith(('Test ', 'Test Case ', 'Test Suite ', 'error:')) or line.lstrip().startswith('Executed ') or re.search(r':\d+(?::\d+)?: error:',line)) and '|' not in line:print(line)
 raise SystemExit(result.returncode)
