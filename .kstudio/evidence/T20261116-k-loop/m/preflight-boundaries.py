from pathlib import Path
from datetime import datetime,timezone
import hashlib,json,os,shutil,subprocess,sys,tempfile
ROOT=Path('/Users/roylin/code/kense/kstudio')
OUT=ROOT/'.kstudio/evidence/T20261116-k-loop/m'
ENV=dict(os.environ,PYTHONDONTWRITEBYTECODE='1')
for key in ['GIT_DIR','GIT_WORK_TREE','GIT_INDEX_FILE','GIT_COMMON_DIR']:ENV.pop(key,None)
BASE=Path(tempfile.mkdtemp(prefix='k-loop-m-preflight-')).resolve()
rows=[]
def call(label,argv,cwd):
 p=subprocess.run([str(x) for x in argv],cwd=cwd,env=ENV,capture_output=True,text=True,timeout=20)
 row=dict(label=label,argv=[str(x) for x in argv],cwd=str(cwd),exit_code=p.returncode,stdout=p.stdout,stderr=p.stderr)
 rows.append(row);(OUT/'preflight-boundaries-before.json').write_text(json.dumps({'source_sha256':hashlib.sha256((ROOT/'share/kstudio-workflow-tools/loop-kstudio.py').read_bytes()).hexdigest(),'results':rows},indent=2)+'\n')
 return p

def setup(name):
 root=BASE/name;root.mkdir();subprocess.run(['git','init','-q',str(root)],check=True,env=ENV)
 for k,v in [('user.name','M loop probe'),('user.email','m@example.test')]:subprocess.run(['git','-C',str(root),'config',k,v],check=True,env=ENV)
 def put(rel,content):
  p=root/rel;p.parent.mkdir(parents=True,exist_ok=True);p.write_text(content);return p
 put('.gitignore','/.kstudio/local/\n/.kstudio/evidence/\n__pycache__/\n')
 put('src/value.txt','0\n')
 for tool in ['loop-kstudio.py','review.py']:
  p=root/'.kstudio/workflow'/tool;p.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(ROOT/'share/kstudio-workflow-tools'/tool,p)
 put('.kstudio/workflow/billets.json',json.dumps({'billets':[{'id':'B','duty':'implement','write_policy':'code_ok'}]}))
 put('.kstudio/workflow/review-checks.json',json.dumps({'schema':'kstudio.review-checks.v1','checks':[{'id':'one','argv':[sys.executable,'-c',"from pathlib import Path; raise SystemExit(int(Path('src/value.txt').read_text()))"]}]}))
 subprocess.run(['git','-C',str(root),'add','.'],check=True,env=ENV);subprocess.run(['git','-C',str(root),'commit','-qm','fixture'],check=True,env=ENV,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
 spec=BASE/(name+'-spec.json');spec.write_text(json.dumps({'schema':'kstudio.loop-spec.v1','task_id':'task','goal':'The concrete invariant is true','roles':['B'],'write_paths':['src'],'acceptance':{'description':'Value is zero and source is reviewed','check_ids':['one']}}))
 loop=root/'.kstudio/workflow/loop-kstudio.py';review=root/'.kstudio/workflow/review.py';out=root/'.kstudio/evidence/check'
 assert call(name+'-start',['python3','-B',loop,'--root',root,'start','--spec',spec,'--controller','owner'],root).returncode==0
 assert call(name+'-review',['python3','-B',review,'--root',root,'--run','--out',out],root).returncode==0
 return root,loop,review,out/'receipt.json',put

def feedback(root,loop,put,naive=False):
 state=json.loads((root/'.kstudio/local/loops/task.json').read_text());report=put('.kstudio/evidence/review.md','The current source and requested invariant were reviewed.\n')
 data={'schema':'kstudio.loop-feedback.v1','task_id':'task','decision':'accept','receipt_sha256':state['last_receipt_sha256'],'source_sha256':state['last_source'],'review_path':str(report.relative_to(root)),'review_sha256':hashlib.sha256(report.read_bytes()).hexdigest(),'reviewed_at':datetime.now().isoformat() if naive else datetime.now(timezone.utc).isoformat(),'findings':[]}
 f=BASE/(root.name+'-feedback.json');f.write_text(json.dumps(data));return call(root.name+'-feedback',['python3','-B',loop,'--root',root,'feedback','--run','task','--controller','owner','--feedback',f],root)

try:
 root,loop,review,receipt,put=setup('index-drift')
 put('src/value.txt','2\n');subprocess.run(['git','-C',str(root),'add','src/value.txt'],check=True,env=ENV);put('src/value.txt','0\n')
 ordinary=call('index-drift-ordinary-receipt-verify',['python3','-B',review,'--root',root,'--verify',receipt],root)
 advanced=call('index-drift-loop-advance',['python3','-B',loop,'--root',root,'advance','--run','task','--controller','owner','--receipt',receipt],root)
 decision=feedback(root,loop,put) if advanced.returncode==0 and json.loads(advanced.stdout)['status']=='ready_for_review' else None
 rows.append({'case':'scoped-index-drift','ordinary_review_exit':ordinary.returncode,'loop_state':json.loads(advanced.stdout).get('status'),'feedback_state':json.loads(decision.stdout).get('status') if decision else None,'staged_source':subprocess.check_output(['git','-C',str(root),'show',':src/value.txt'],env=ENV).decode(),'working_source':(root/'src/value.txt').read_text()})
 root,loop,review,receipt,put=setup('naive-time')
 assert call('naive-time-advance',['python3','-B',loop,'--root',root,'advance','--run','task','--controller','owner','--receipt',receipt],root).returncode==0
 result=feedback(root,loop,put,naive=True)
 rows.append({'case':'feedback-without-timezone','loop_state':json.loads(result.stdout).get('status'),'exit_code':result.returncode})
 (OUT/'preflight-boundaries-before.json').write_text(json.dumps({'source_sha256':hashlib.sha256((ROOT/'share/kstudio-workflow-tools/loop-kstudio.py').read_bytes()).hexdigest(),'results':rows},indent=2)+'\n')
 print(json.dumps([r for r in rows if 'case' in r],indent=2))
finally:
 shutil.rmtree(BASE)
