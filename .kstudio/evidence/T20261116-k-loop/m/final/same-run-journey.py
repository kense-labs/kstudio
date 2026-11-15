from pathlib import Path
from datetime import datetime,timezone
import hashlib,json,os,shutil,subprocess,sys,tempfile
ROOT=Path('/Users/roylin/code/kense/kstudio');OUT=Path(__file__).resolve().parent
BASE=Path(tempfile.mkdtemp(prefix='k-loop-m-journey-')).resolve();REPO=BASE/'repo';REPO.mkdir()
ENV=dict(os.environ,PYTHONDONTWRITEBYTECODE='1')
for key in ['GIT_DIR','GIT_WORK_TREE','GIT_INDEX_FILE','GIT_COMMON_DIR']:ENV.pop(key,None)
rows=[]
def put(name,text):
 p=REPO/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_text(text);return p
def run(label,argv):
 p=subprocess.run([str(x) for x in argv],cwd=REPO,env=ENV,capture_output=True,text=True,timeout=20)
 rows.append(dict(label=label,argv=[str(x) for x in argv],cwd=str(REPO),exit_code=p.returncode,stdout=p.stdout,stderr=p.stderr))
 (OUT/'same-run-journey.json').write_text(json.dumps({'commands':rows},indent=2)+'\n')
 return p
before='''from pathlib import Path
ROOT = Path(__file__).parent / 'notes'
def read_note(note_id):
    return (ROOT / note_id).read_text()
'''
after='''from pathlib import Path
ROOT = Path(__file__).parent / 'notes'
def read_note(note_id):
    target = (ROOT / note_id).resolve()
    if not target.is_relative_to(ROOT.resolve()):
        raise ValueError('note must stay inside notes')
    return target.read_text()
'''
tests='''from pathlib import Path
import sys,unittest
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from notes_api import read_note
class NotesTest(unittest.TestCase):
    def test_happy(self):
        self.assertEqual(read_note('welcome.txt'),'welcome\\n')
'''
negative='''    def test_rejects_outside_notes(self):
        for name in ['../private.txt',str(Path('private.txt').resolve())]:
            with self.subTest(name=name),self.assertRaises(ValueError):
                read_note(name)
'''
try:
 subprocess.run(['git','init','-q',str(REPO)],check=True,env=ENV)
 for k,v in [('user.name','M loop journey'),('user.email','m@example.test')]:subprocess.run(['git','-C',str(REPO),'config',k,v],check=True,env=ENV)
 put('.gitignore','.kstudio/local/\n.kstudio/evidence/\n__pycache__/\n')
 put('notes_api.py',before);put('notes/welcome.txt','welcome\n');put('private.txt','FIXTURE_PRIVATE_DATA\n')
 put('cli.py','import sys\nfrom notes_api import read_note\nprint(read_note(sys.argv[1]))\n')
 put('tests/test_notes.py',tests+"if __name__=='__main__': unittest.main()\n")
 for name in ['loop-kstudio.py','review.py']:
  p=REPO/'.kstudio/workflow'/name;p.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(ROOT/'share/kstudio-workflow-tools'/name,p)
 put('.kstudio/workflow/billets.json',json.dumps({'billets':[{'id':'B','duty':'implement','write_policy':'code_ok'}]}))
 put('.kstudio/workflow/review-checks.json',json.dumps({'schema':'kstudio.review-checks.v1','checks':[{'id':'notes-tests','argv':[sys.executable,'-B','tests/test_notes.py']}]}))
 subprocess.run(['git','-C',str(REPO),'add','.'],check=True,env=ENV);subprocess.run(['git','-C',str(REPO),'commit','-qm','fixture'],check=True,env=ENV,capture_output=True)
 spec=BASE/'task.json';spec.write_text(json.dumps({'schema':'kstudio.loop-spec.v1','task_id':'read-note','goal':'User note IDs can only read the notes directory','roles':['B'],'write_paths':['notes_api.py','tests'],'acceptance':{'description':'Happy CLI read and rejection of traversal/absolute paths are verified','check_ids':['notes-tests']},'limits':{'max_iterations':10,'max_seconds':60,'max_stagnant':4,'max_same_failure':5}}))
 loop=REPO/'.kstudio/workflow/loop-kstudio.py';review=REPO/'.kstudio/workflow/review.py';counter=0
 def action(label,command,*args):
  return run(label,[sys.executable,'-B',loop,'--root',REPO,command,'--run','read-note','--controller','owner',*args])
 def iterate(label):
  global counter
  counter+=1;dest=REPO/f'.kstudio/evidence/review-{counter}'
  check=run(label+'-checks',[sys.executable,'-B',review,'--root',REPO,'--run','--out',dest])
  result=action(label+'-advance','advance','--receipt',dest/'receipt.json')
  return check,json.loads(result.stdout)
 def feedback(decision):
  state=json.loads((REPO/'.kstudio/local/loops/read-note.json').read_text())
  report=put(f'.kstudio/evidence/{decision}-review.md','Source and actual CLI were reviewed. '+('Traversal returned FIXTURE_PRIVATE_DATA; add rejecting tests in notes-tests.' if decision=='reject' else 'Positive note read works; traversal and absolute paths now fail through the shared API and CLI.')+'\n')
  findings=[{'id':'outside-note-read','check_id':'notes-tests','description':'The CLI accepts ../private.txt and returns data outside notes'}] if decision=='reject' else []
  value={'schema':'kstudio.loop-feedback.v1','task_id':'read-note','decision':decision,'receipt_sha256':state['last_receipt_sha256'],'source_sha256':state['last_source'],'review_path':str(report.relative_to(REPO)),'review_sha256':hashlib.sha256(report.read_bytes()).hexdigest(),'reviewed_at':datetime.now(timezone.utc).isoformat(),'findings':findings}
  f=BASE/(decision+'.json');f.write_text(json.dumps(value));p=action(decision+'-feedback','feedback','--feedback',f);assert p.returncode==0,p.stdout
  return json.loads(p.stdout)
 started=run('start',[sys.executable,'-B',loop,'--root',REPO,'start','--spec',spec,'--controller','owner']);assert started.returncode==0
 start=json.loads(started.stdout)
 check,state=iterate('initial-green');assert check.returncode==0 and state['status']=='ready_for_review' and state['iterations']==1
 leak=run('actual-cli-negative-before',[sys.executable,'-B','cli.py','../private.txt']);assert leak.returncode==0 and 'FIXTURE_PRIVATE_DATA' in leak.stdout
 state=feedback('reject');assert state['status']=='running' and state['iterations']==2 and state['started_at']==start['started_at']
 check,state=iterate('green-without-reproduction');assert check.returncode==0 and state['status']=='running' and state['pending_checks']==['notes-tests'] and not state['reproduced_checks']
 put('tests/test_notes.py',tests+negative+"if __name__=='__main__': unittest.main()\n")
 check,state=iterate('regression-red');assert check.returncode==1 and state['status']=='running' and state['reproduced_checks']==['notes-tests']
 put('notes_api.py',after)
 check,state=iterate('fix-green');assert check.returncode==0 and state['status']=='ready_for_review' and state['iterations']==5
 good=run('actual-cli-positive-after',[sys.executable,'-B','cli.py','welcome.txt']);assert good.returncode==0 and good.stdout.strip()=='welcome'
 bad=run('actual-cli-negative-after',[sys.executable,'-B','cli.py','../private.txt']);assert bad.returncode!=0 and 'FIXTURE_PRIVATE_DATA' not in bad.stdout
 accepted=feedback('accept');assert accepted['status']=='task_accepted' and accepted['iterations']==6 and accepted['started_at']==start['started_at'] and len(accepted['seen_receipts'])==4
 resumed=run('resume-same-run',[sys.executable,'-B',loop,'--root',REPO,'start','--spec',spec,'--controller','owner']);resumed=json.loads(resumed.stdout)
 assert resumed['status']=='task_accepted' and resumed['iterations']==6 and resumed['evidence_dir']==accepted['evidence_dir']
 summary={'all_asserts_passed':True,'same_task_id':'read-note','same_started_at':accepted['started_at']==start['started_at'],'iterations':accepted['iterations'],'consumed_receipts':len(accepted['seen_receipts']),'review_epoch':accepted['review_epoch'],'status':accepted['status'],'source_sha256':hashlib.sha256((REPO/'.kstudio/workflow/loop-kstudio.py').read_bytes()).hexdigest(),'no_real_project_loop_started':True,'commands':rows}
 (OUT/'same-run-journey.json').write_text(json.dumps(summary,indent=2)+'\n')
 inputs=OUT/'synthetic-inputs';inputs.mkdir()
 for name,text in [('notes_api.before.py',before),('notes_api.after.py',after),('tests.before.py',tests+"if __name__=='__main__': unittest.main()\n"),('tests.after.py',tests+negative+"if __name__=='__main__': unittest.main()\n")]: (inputs/name).write_text(text)
 shutil.copytree(REPO/'.kstudio/evidence',OUT/'journey-evidence')
 print(json.dumps({k:v for k,v in summary.items() if k!='commands'},indent=2))
finally:shutil.rmtree(BASE)
