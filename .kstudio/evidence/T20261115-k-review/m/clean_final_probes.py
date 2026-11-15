#!/usr/bin/env python3
import hashlib, importlib.util, json, os, shutil, subprocess, tempfile
from pathlib import Path
ROOT=Path('/Users/roylin/code/kense/kstudio')
OUT=Path(__file__).resolve().parent
ENV=dict(os.environ,PYTHONDONTWRITEBYTECODE='1')
rows=[]
roots=[]
def run(label,script,root,*args):
    argv=['python3','-B',str(script),'--root',str(root),*[str(x) for x in args]]
    p=subprocess.run(argv,cwd=root,env=ENV,capture_output=True,text=True,timeout=15)
    row=dict(label=label,argv=argv,exit_code=p.returncode,stdout=p.stdout,stderr=p.stderr)
    rows.append(row)
    (OUT/'clean-final-results.json').write_text(json.dumps(rows,indent=2)+'\n')
    print(label,p.returncode,flush=True)
    return p

def newrepo():
    root=Path(tempfile.mkdtemp(prefix='k-clean-m-final-')).resolve();roots.append(root)
    subprocess.run(['git','init','-q',str(root)],check=True)
    (root/'.kstudio/workflow').mkdir(parents=True)
    script=root/'.kstudio/workflow/clean-kstudio.py'
    shutil.copyfile(ROOT/'.kstudio/workflow/clean-kstudio.py',script)
    return root,script

def put(root,rel,text):
    p=root/rel;p.parent.mkdir(parents=True,exist_ok=True);p.write_text(text);return p

def generate(root,name):
    spec=importlib.util.spec_from_file_location('sync',ROOT/'.kstudio/workflow/sync-k-skills.py')
    module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
    module.CURSOR_CMDS=root/'.cursor/commands';module.write_command(name)
    return root/'.cursor/commands'/f'{name}.md'

root,script=newrepo()
cache=put(root,'.kstudio/workflow/__pycache__/old.pyc','old generated cache')
old=generate(root,'k-gone')
custom=generate(root,'k-custom')
custom.write_text(custom.read_text()+'\nUnpublished user draft\n')
backup=put(root,'draft.orig','user backup')
history=put(root,'.kstudio/evidence/history/__pycache__/keep.pyc','historical evidence')
plan=root/'.kstudio/evidence/task/clean-plan.json'
r=run('exact-plan-preview',script,root,'--plan',plan);assert r.returncode==0
contents=json.loads(plan.read_text())
assert {x['path'] for x in contents['delete']}=={'.cursor/commands/k-gone.md','.kstudio/workflow/__pycache__/old.pyc'},contents
assert '.cursor/commands/k-custom.md' in contents['flag']
assert 'draft.orig' in contents['flag']
before=plan.read_bytes()
r=run('plan-overwrite-refused',script,root,'--plan',plan);assert r.returncode!=0 and plan.read_bytes()==before
later=put(root,'.kstudio/workflow/__pycache__/later.pyc','later generated cache')
r=run('exact-plan-apply',script,root,'--apply','--plan',plan);assert r.returncode==0
assert not cache.exists() and not old.exists()
assert later.exists() and custom.exists() and backup.exists() and history.exists()
rows.append({'label':'exact-plan-post-state','later_file_preserved':True,'custom_user_command_preserved':True,'untracked_backup_preserved':True,'historical_evidence_preserved':True})

root,script=newrepo()
cache=put(root,'.kstudio/workflow/__pycache__/old.pyc','old generated cache')
plan=root/'.kstudio/local/plan.json'
assert run('drift-preview',script,root,'--plan',plan).returncode==0
cache.write_text('changed since review')
assert run('drift-apply-refused',script,root,'--apply','--plan',plan).returncode!=0
assert cache.exists()

root,script=newrepo()
cache=put(root,'.kstudio/workflow/__pycache__/old.pyc','old generated cache')
plan=root/'.kstudio/local/plan.json'
assert run('new-reference-preview',script,root,'--plan',plan).returncode==0
put(root,'README.md','[important reference](.kstudio/workflow/__pycache__/old.pyc)\n')
assert run('new-reference-apply-refused',script,root,'--apply','--plan',plan).returncode!=0
assert cache.exists()

root,script=newrepo()
cache=put(root,'.kstudio/workflow/__pycache__/tracked.pyc','tracked cache')
subprocess.run(['git','-C',str(root),'add',str(cache)],check=True)
userfile=put(root,'src/app.py','user source')
protected=put(root,'.kstudio/evidence/history/__pycache__/keep.pyc','historical evidence')
plan=root/'.kstudio/local/plan.json'
assert run('protected-preview',script,root,'--plan',plan).returncode==0
payload=json.loads(plan.read_text());assert payload['delete']==[]
for label,path in [('source-forged-refused',userfile),('history-forged-refused',protected),('tracked-forged-refused',cache)]:
    payload['delete']=[{'path':str(path.relative_to(root)),'sha256':hashlib.sha256(path.read_bytes()).hexdigest()}]
    plan.write_text(json.dumps(payload))
    assert run(label,script,root,'--apply','--plan',plan).returncode!=0
    assert path.exists()

# Files in a symlinked parent stay outside cleanup ownership.
root,script=newrepo()
outside=Path(tempfile.mkdtemp(prefix='k-clean-m-external-')).resolve()
roots.append(outside)
external=put(outside,'private.pyc','outside fixture work')
(root/'.kstudio/workflow/__pycache__').symlink_to(outside,target_is_directory=True)
plan=root/'.kstudio/local/plan.json'
assert run('symlink-parent-preview',script,root,'--plan',plan).returncode==0
payload=json.loads(plan.read_text());assert payload['delete']==[]
payload['delete']=[{'path':'.kstudio/workflow/__pycache__/private.pyc','sha256':hashlib.sha256(external.read_bytes()).hexdigest()}]
plan.write_text(json.dumps(payload))
assert run('symlink-parent-apply-refused',script,root,'--apply','--plan',plan).returncode!=0
assert external.read_text()=='outside fixture work'
rows.append({'label':'probe-conclusion','all_asserts_passed':True,'fixture_roots':[str(p) for p in roots],'cleaner_sha256':hashlib.sha256((ROOT/'.kstudio/workflow/clean-kstudio.py').read_bytes()).hexdigest()})
(OUT/'clean-final-results.json').write_text(json.dumps(rows,indent=2)+'\n')
