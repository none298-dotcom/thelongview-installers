"""Build one approved synthetic state per locale from pinned private-source definitions."""
import ast
import datetime
import json
import shutil
import sys
from pathlib import Path
source, anchor_file, out=map(Path,sys.argv[1:])
anchor=json.loads(anchor_file.read_text(encoding='utf-8'))
# Load only the project's existing deterministic artwork data and functions, not platform tooling.
tree=ast.parse((source/'tools/store-screenshots.py').read_text(encoding='utf-8'))
lang=next(n for n in tree.body if isinstance(n,ast.Assign) and isinstance(n.targets[0],ast.Name) and n.targets[0].id=='LOCALES')
fns=[n for n in tree.body if isinstance(n,ast.FunctionDef) and n.name in ('demo_state','android_demo_state')]
assert len(fns)==2
ctx={'datetime':datetime,'LOCALES':ast.literal_eval(lang.value)}
exec(compile(ast.Module(body=fns,type_ignores=[]),'<approved synthetic store seed>','exec'),ctx)
for loc,x in anchor['locales'].items():
    ctx['LANG']=x['app']
    state=ctx['android_demo_state']()
    assert len(state['ledger'])==85 and state['profile']['extras']
    dest=out/x['app']
    dest.mkdir(parents=True,exist_ok=True)
    (dest/'state.json').write_text(json.dumps(state,ensure_ascii=False),encoding='utf-8')
    shutil.copyfile(source/'store-assets/reason-photos/walking-path.jpg',dest/'reason-photo.jpg')
print(len(anchor['locales']),'approved synthetic demo seeds prepared.')
