#!/usr/bin/env python3
from pathlib import Path
import hashlib,importlib.util,json,os,shutil,tempfile
from datetime import datetime,timezone
ROOT=Path('/Users/roylin/code/kense/kstudio')
OUT=Path(__file__).resolve().parent
BASE=Path(tempfile.mkdtemp(prefix='kstudio-m-activate-final-')).resolve()
source=ROOT/'share/kstudio-workflow-tools/activate-k-skills.py'
spec=importlib.util.spec_from_file_location('activation_m',source)
a=importlib.util.module_from_spec(spec);spec.loader.exec_module(a)
rows=[]

def snap(root):
    return {str(p.relative_to(root)):('symlink',os.readlink(p)) if p.is_symlink() else ('file',hashlib.sha256(p.read_bytes()).hexdigest()) for p in root.rglob('*') if p.is_symlink() or p.is_file()}
def call(label,factory,home,agents,env,mode):
    try:report=a.activate(factory,home,agents,env,mode);row={'label':label,'report':report}
    except (OSError,ValueError) as e:row={'label':label,'error':type(e).__name__+': '+str(e)}
    rows.append(row);(OUT/'independent-results.json').write_text(json.dumps(rows,indent=2)+'\n')
    print(label,row.get('report',{}).get('status',row.get('error')),flush=True)
    return row
home=BASE/'home';home.mkdir()
for name in ['.claude/settings.json','.cursor/argv.json','.codex/config.toml','.config/opencode/opencode.json','AGENTS.md']:
    p=home/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_text('User customization, never overwrite.\n')
before=snap(home)
r=call('dry-run-keeps-settings',ROOT/'share',home,list(a.AGENTS),{},'dry_run');assert r['report']['status']=='dry_run' and snap(home)==before
r=call('missing-check-does-not-write',ROOT/'share',home,list(a.AGENTS),{},'check');assert r['report']['status']=='needs_attention' and snap(home)==before
r=call('apply-nine-skills-four-adapters',ROOT/'share',home,list(a.AGENTS),{},'apply');j=r['report'];assert j['status']=='ready' and j['skill_count']==9 and len(j['entries'])==36
for name,data in before.items():assert snap(home)[name]==data,name
for row in j['entries']:assert Path(row['path']).is_symlink() and Path(row['path']).resolve()==Path(row['source'])
after=snap(home)
r=call('idempotent-check',ROOT/'share',home,list(a.AGENTS),{},'check');assert r['report']['status']=='ready' and all(x['status']=='present' for x in r['report']['entries']) and snap(home)==after
r=call('idempotent-apply',ROOT/'share',home,list(a.AGENTS),{},'apply');assert snap(home)==after and all(x['status']=='present' for x in r['report']['entries'])
# Preserve an existing customized skill and a broken link.
p=home/'.cursor/skills/k-init';p.unlink();p.mkdir();(p/'SKILL.md').write_text('User skill text\n')
p=home/'.cursor/skills/k-task';p.unlink();p.symlink_to(BASE/'missing-target')
before=snap(home)
r=call('custom-and-broken-link-kept',ROOT/'share',home,['cursor'],{},'apply');assert r['report']['status']=='needs_attention' and snap(home)==before
assert sum(x['status']=='conflict' for x in r['report']['entries'])==2
# Explicit root overrides an irrelevant XDG default without touching the real environment.
fresh=BASE/'override-home';fresh.mkdir();config=BASE/'explicit-opencode'
r=call('opencode-explicit-root-precedence',ROOT/'share',fresh,['opencode'],{'OPENCODE_CONFIG_DIR':str(config),'XDG_CONFIG_HOME':'relative-ignored'},'apply')
assert r['report']['status']=='ready' and len(list((config/'skills').iterdir()))==9 and list(fresh.iterdir())==[]
r=call('relative-effective-root-blocked',ROOT/'share',fresh,['opencode'],{'XDG_CONFIG_HOME':'relative'},'apply');assert r['report']['status']=='needs_attention' and list(fresh.iterdir())==[]
r=call('unknown-cursor-root-blocked',ROOT/'share',fresh,['cursor'],{'CURSOR_AGENT_HOME':str(BASE/'unknown')},'apply');assert r['report']['status']=='needs_attention' and not (BASE/'unknown').exists()
# A symlinked parent cannot redirect writes into an external folder.
fresh=BASE/'symlink-home';fresh.mkdir();outside=BASE/'outside';outside.mkdir();(fresh/'.claude').symlink_to(outside,target_is_directory=True)
r=call('native-parent-symlink-blocked',ROOT/'share',fresh,['claude'],{},'apply');assert r['report']['status']=='needs_attention' and list(outside.iterdir())==[]
# Incomplete factory fails before any native target is created.
incomplete=BASE/'incomplete-share';(incomplete/'kstudio-skills/k-review').mkdir(parents=True)
shutil.copyfile(ROOT/'share/kstudio-skills/k-review/SKILL.md',incomplete/'kstudio-skills/k-review/SKILL.md')
fresh=BASE/'incomplete-home';fresh.mkdir()
r=call('incomplete-core-suite-refused',incomplete,fresh,['codex'],{},'apply');assert 'error' in r and list(fresh.iterdir())==[]
# Nine required skills plus an extra supported k-* directory are valid.
extra=BASE/'extra-share';shutil.copytree(ROOT/'share/kstudio-skills',extra/'kstudio-skills')
p=extra/'kstudio-skills/k-custom';p.mkdir();(p/'SKILL.md').write_text('---\nname: k-custom\ndescription: Extra project independent helper\n---\nExtra.\n')
fresh=BASE/'extra-home';fresh.mkdir()
r=call('extra-skill-supported',extra,fresh,['cursor'],{},'apply');assert r['report']['status']=='ready' and r['report']['skill_count']==10
# Only read real native roots; no installation or model session here.
found=a.installed_agents(Path.home())
native=a.activate(ROOT/'share',Path.home(),list(found),dict(os.environ),'check')
(OUT/'real-native-links-check.json').write_text(json.dumps({'verified_at':datetime.now(timezone.utc).isoformat(),'installed_agents':found,'report':native,'scope':'read-only symlink and source checks; no model turns, menu refresh, or settings hashes claimed'},indent=2)+'\n')
assert native['status']=='ready' and native['skill_count']==9 and len(native['entries'])==36
summary={'verified_at':datetime.now(timezone.utc).isoformat(),'all_asserts_passed':True,'source_sha256':hashlib.sha256(source.read_bytes()).hexdigest(),'fixture_root':str(BASE),'no_system_environment_override':True,'native_settings_verification':'isolated fixture byte/hash comparison only; real settings were not read or hashed before installation','no_existing_session_refresh_claim':True}
(OUT/'independent-summary.json').write_text(json.dumps(summary,indent=2)+'\n')
(OUT/'final-tools').mkdir(exist_ok=True);shutil.copyfile(source,OUT/'final-tools/activate-k-skills.py')
shutil.rmtree(BASE)
