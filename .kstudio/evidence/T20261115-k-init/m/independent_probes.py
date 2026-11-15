#!/usr/bin/env python3
"""M's real isolated project/apply and temporary-home activation forward tests."""
from pathlib import Path
import hashlib, importlib.util, json, os, shutil, subprocess, tempfile
from datetime import datetime, timezone
ROOT=Path('/Users/roylin/code/kense/kstudio')
OUT=Path(__file__).resolve().parent
ACT=ROOT/'.kstudio/evidence/T20261115-agent-skill-activation/m'
ENV=dict(os.environ,PYTHONDONTWRITEBYTECODE='1')
BASE=Path(tempfile.mkdtemp(prefix='kstudio-m-init-final-')).resolve()
rows=[]

def put(base,rel,value):
    p=base/rel;p.parent.mkdir(parents=True,exist_ok=True);p.write_text(value);return p

def snapshot(base):
    if not base.exists(): return {}
    return {str(p.relative_to(base)): {'link':os.readlink(p)} if p.is_symlink() else {'sha256':hashlib.sha256(p.read_bytes()).hexdigest(),'mode':p.stat().st_mode} for p in base.rglob('*') if p.is_file() or p.is_symlink()}

def call(label,argv,cwd=ROOT):
    p=subprocess.run([str(x) for x in argv],cwd=cwd,capture_output=True,text=True,env=ENV,timeout=40)
    row=dict(label=label,argv=[str(x) for x in argv],cwd=str(cwd),exit_code=p.returncode,stdout=p.stdout,stderr=p.stderr)
    rows.append(row);(OUT/'independent-results.json').write_text(json.dumps(rows,indent=2,ensure_ascii=False)+'\n')
    print(label,p.returncode,flush=True)
    return p

init=ROOT/'share/kstudio-workflow-tools/init-kstudio.py'
factory=ROOT/'share'
def initialize(label,project,apply=False):
    args=['python3','-B',init,'--root',project,'--factory',factory]
    if apply:args+=['--apply']
    return call(label,args)

project=BASE/'项目 with spaces'
r=initialize('empty-preview',project);assert r.returncode==0 and not project.exists()
assert json.loads(r.stdout)['status']=='planned'
r=initialize('empty-apply',project,True);assert r.returncode==0
report=json.loads(r.stdout);assert report['status']=='created_pending_verification'
assert not (project/'.git').exists()
for label,script,args in [('empty-sync','sync-k-skills.py',['--check']),('empty-l3','verify-ai-eng.py',['--level','L3']),('empty-config','load-config.py',[])]:
    p=call(label,['python3','-B',project/'.kstudio/workflow'/script,*args],project);assert p.returncode==0
    if label=='empty-config':
        config=json.loads(p.stdout);assert all(config[k]=={} for k in ['fleet','agents','models','prefs'])
lineage=json.loads((project/'.kstudio/workflow/waves/bootstrap/lineage.json').read_text())
assert all(r['stage']=='planned' and not any(r['binding'].values()) and not any(r['evidence'].values()) and r['code']['branch'] is None for r in lineage['roles'])
assert '尚未澄清' in (project/'.kstudio/workflow/GOALS.md').read_text()
assert not any((project/'.kstudio/evidence').glob('T*'))
r=call('no-git-review-cannot-pass',['python3','-B',project/'.kstudio/workflow/review.py'],project);assert r.returncode!=0 and 'checks_passed:' not in r.stdout
# Preserve existing task state, project inputs, unknown product goals and extra custom skill.
put(project,'AGENTS.md','User-owned agent instructions.\n')
put(project,'README.md','# Existing actual product\n')
put(project,'package.json',json.dumps({'scripts':{'test':'touch must-not-run','typecheck':'false'}}))
put(project,'.kstudio/workflow/GOALS.md','A user-specific goal; keep byte-for-byte.\n')
put(project,'.kstudio/config.kcl','# User configuration must remain\nschema = "kstudio.project-config.v1"\nfleet {}\nagents {}\nmodels {}\nprefs {}\n')
put(project,'.kstudio/evidence/user-proof.json','{"original": true}\n')
put(project,'.kstudio/skills/k-personal/SKILL.md','---\nname: k-personal\ndescription: Custom task.\n---\nRead project-specific intent.\n')
put(project,'.kstudio/skills/k-personal/resources/helper.txt','Custom resource must stay with this skill.\n')
put(project,'.kstudio/agent-rules/personal.mdc','---\nalwaysApply: true\n---\nCustom local project rule.\n')
# Make a fully populated active wave by renaming only our own generated fixture wave.
wave=project/'.kstudio/workflow/waves/bootstrap';active=wave.with_name('live-wave');wave.rename(active)
put(project,'.kstudio/workflow/HEAD','live-wave\n')
manifest=json.loads((project/'.kstudio/MANIFEST.json').read_text());manifest['ai_engineering']['head_wave']='live-wave'
put(project,'.kstudio/MANIFEST.json',json.dumps(manifest,indent=2)+'\n')
l=json.loads((active/'lineage.json').read_text());l['wave_id']='live-wave'
for role in l['roles']:role['prompt']['path']=role['prompt']['path'].replace('/bootstrap/','/live-wave/')
put(project,'.kstudio/workflow/waves/live-wave/lineage.json',json.dumps(l,indent=2)+'\n')
(project/'.kstudio/workflow/review.py').unlink()
before=snapshot(project)
r=initialize('custom-project-fill-missing',project,True);assert r.returncode==0,r.stdout
for name,data in before.items():assert snapshot(project)[name]==data,name
assert not (project/'must-not-run').exists() and not (project/'.kstudio/workflow/waves/bootstrap').exists()
assert (project/'.cursor/skills/k-personal/SKILL.md').read_bytes()==(project/'.kstudio/skills/k-personal/SKILL.md').read_bytes()
assert (project/'.cursor/skills/k-personal/resources/helper.txt').read_bytes()==(project/'.kstudio/skills/k-personal/resources/helper.txt').read_bytes()
assert (project/'.cursor/rules/personal.mdc').read_bytes()==(project/'.kstudio/agent-rules/personal.mdc').read_bytes()
assert (project/'.cursor/commands/k-personal.md').is_file()
for label,script,args in [('custom-sync','sync-k-skills.py',['--check']),('custom-l3','verify-ai-eng.py',['--level','L3'])]:
    assert call(label,['python3','-B',project/'.kstudio/workflow'/script,*args],project).returncode==0
before=snapshot(project);r=initialize('idempotent-repeat',project,True)
assert r.returncode==0 and json.loads(r.stdout)['created']==[] and snapshot(project)==before
# A retained native customization becomes a reported conflict, not an overwrite.
put(project,'.cursor/commands/k-init.md','Private native customization.\n');before=snapshot(project)
r=initialize('native-conflict-preserved',project,True);j=json.loads(r.stdout)
assert r.returncode==1 and j['status']=='partial' and '.cursor/commands/k-init.md' in j['conflicts'] and snapshot(project)==before
# The actual task helper receives explicit roles only.
r=call('scoped-task-only-b',[project/'.kstudio/workflow/print-paste.sh','B'],project)
assert r.returncode==0 and '### 发给 B' in r.stdout and all('### 发给 '+s not in r.stdout for s in ['O','R','M','I','S','D'])
# Broken existing configuration must block before any writes.
broken=BASE/'broken-config';put(broken,'.kstudio/config.kcl','schema = "wrong"\n');before=snapshot(broken)
r=initialize('invalid-existing-config-blocked',broken,True);assert r.returncode==2 and snapshot(broken)==before
# Existing symlink boundaries are never followed for writes.
outside=BASE/'outside';outside.mkdir();put(outside,'keep.txt','outside work')
escape=BASE/'escape';escape.mkdir();(escape/'.kstudio').symlink_to(outside,target_is_directory=True)
r=initialize('project-symlink-refused',escape,True);assert r.returncode==2 and sorted(p.name for p in outside.iterdir())==['keep.txt']
summary={'verified_at':datetime.now(timezone.utc).isoformat(),'all_asserts_passed':True,'fixture_root':str(BASE),'source_sha256':hashlib.sha256(init.read_bytes()).hexdigest(),'project_final_snapshot':snapshot(project),'limits':['No real repository initialization/apply','No model/API task or real HOME modification']}
(OUT/'independent-summary.json').write_text(json.dumps(summary,indent=2,ensure_ascii=False)+'\n')
# Save exact source and representative project evidence before deleting only our owned temporary fixture.
(OUT/'final-tools').mkdir(exist_ok=True);shutil.copyfile(init,OUT/'final-tools/init-kstudio.py')
shutil.rmtree(BASE)
