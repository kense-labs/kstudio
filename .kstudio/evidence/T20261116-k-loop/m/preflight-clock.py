from pathlib import Path
import tempfile,shutil,subprocess,json,os,sys,hashlib
ROOT=Path('/Users/roylin/code/kense/kstudio');OUT=ROOT/'.kstudio/evidence/T20261116-k-loop/m'
base=Path(tempfile.mkdtemp(prefix='k-loop-m-clock-')).resolve();f=base/'repo';f.mkdir()
env=dict(os.environ,PYTHONDONTWRITEBYTECODE='1')
for k in ['GIT_DIR','GIT_WORK_TREE','GIT_INDEX_FILE','GIT_COMMON_DIR']:env.pop(k,None)
def put(rel,value):
 p=f/rel;p.parent.mkdir(parents=True,exist_ok=True);p.write_text(value);return p
try:
 subprocess.run(['git','init','-q',str(f)],check=True,env=env)
 for k,v in [('user.name','M clock fixture'),('user.email','m@example.test')]:subprocess.run(['git','-C',str(f),'config',k,v],check=True,env=env)
 put('.gitignore','.kstudio/local/\n.kstudio/evidence/\n');put('src/x','0')
 for name in ['loop-kstudio.py','review.py']:
  p=f/'.kstudio/workflow'/name;p.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(ROOT/'share/kstudio-workflow-tools'/name,p)
 put('.kstudio/workflow/billets.json',json.dumps({'billets':[{'id':'B','duty':'implement','write_policy':'code_ok'}]}))
 put('.kstudio/workflow/review-checks.json',json.dumps({'schema':'kstudio.review-checks.v1','checks':[{'id':'one','argv':['python3','-c','pass']}]}))
 subprocess.run(['git','-C',str(f),'add','.'],check=True,env=env);subprocess.run(['git','-C',str(f),'commit','-qm','fixture'],check=True,env=env,capture_output=True)
 spec=base/'spec.json';spec.write_text(json.dumps({'schema':'kstudio.loop-spec.v1','task_id':'clock','goal':'Bounded task','roles':['B'],'write_paths':['src'],'acceptance':{'description':'The task is verified','check_ids':['one']},'limits':{'max_seconds':60}}))
 helper=f/'.kstudio/workflow/loop-kstudio.py';p=subprocess.run([sys.executable,'-B',str(helper),'--root',str(f),'start','--spec',str(spec),'--controller','owner'],env=env,capture_output=True,text=True)
 assert p.returncode==0,p.stdout+p.stderr
 initial=json.loads(p.stdout);t=initial['started_at'];rows=[]
 for delta in [10,5]:
  code="import importlib.util,sys; from unittest.mock import patch; spec=importlib.util.spec_from_file_location('probe',%r); m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);sys.argv=['loop','--root',%r,'status','--run','clock'];\nwith patch.object(m.time,'time',return_value=%r): raise SystemExit(m.main())"%(str(helper),str(f),t+delta)
  p=subprocess.run([sys.executable,'-B','-c',code],env=env,capture_output=True,text=True)
  rows.append({'simulated_seconds_since_start':delta,'exit_code':p.returncode,'returned_state':json.loads(p.stdout),'persisted_state':json.loads((f/'.kstudio/local/loops/clock.json').read_text())})
 report={'scope':'controlled wall-clock input in isolated subprocesses; host clock untouched','source_sha256':hashlib.sha256(helper.read_bytes()).hexdigest(),'results':rows,'remaining_seconds_grew':rows[1]['returned_state']['remaining_seconds']>rows[0]['returned_state']['remaining_seconds']}
 (OUT/'time-budget-observation-before.json').write_text(json.dumps(report,indent=2)+'\n')
 print(json.dumps({'remaining_seconds':[r['returned_state']['remaining_seconds'] for r in rows],'states':[r['returned_state']['status'] for r in rows],'persisted_last_observed':[r['persisted_state']['last_observed_at']-t for r in rows],'remaining_seconds_grew':report['remaining_seconds_grew']},indent=2))
finally:shutil.rmtree(base)
