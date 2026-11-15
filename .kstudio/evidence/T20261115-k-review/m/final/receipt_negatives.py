#!/usr/bin/env python3
import json, os, shutil, subprocess, sys, tempfile, time
from pathlib import Path
OUT=Path(__file__).resolve().parent
ROOT=Path('/Users/roylin/code/kense/kstudio')
ENV=dict(os.environ,PYTHONDONTWRITEBYTECODE='1')
rows=[]

def invoke(label, argv, root):
    p=subprocess.run([str(x) for x in argv],cwd=root,capture_output=True,text=True,env=ENV,timeout=15)
    row=dict(label=label,argv=[str(x) for x in argv],cwd=str(root),exit_code=p.returncode,stdout=p.stdout,stderr=p.stderr)
    rows.append(row);print(json.dumps(row,indent=2),flush=True)
    (OUT/'receipt-negative-results.json').write_text(json.dumps(rows,indent=2)+'\n')
    return row

root=Path(tempfile.mkdtemp(prefix='k-review-m-receipt-')).resolve()
subprocess.run(['git','init','-q',str(root)],check=True)
subprocess.run(['git','-C',str(root),'config','user.name','M fixture'],check=True)
subprocess.run(['git','-C',str(root),'config','user.email','m@example.test'],check=True)
(root/'source.txt').write_text('original\n')
(root/'.kstudio/workflow').mkdir(parents=True)
shutil.copyfile(ROOT/'.kstudio/workflow/review.py',root/'.kstudio/workflow/review.py')
review=root/'.kstudio/workflow/review.py'
config=root/'.kstudio/workflow/review-checks.json'
config.write_text(json.dumps({'schema':'kstudio.review-checks.v1','checks':[{'id':'ok','argv':[sys.executable,'-c','print("ok")']}]}))
subprocess.run(['git','-C',str(root),'add','.'],check=True)
subprocess.run(['git','-C',str(root),'commit','-qm','fixture'],check=True)
out=root/'.kstudio/evidence/a'
invoke('initial-checks',['python3','-B',review,'--run','--out',out],root)
(root/'source.txt').write_text('new source\n')
invoke('changed-source-refused',['python3','-B',review,'--verify',out/'receipt.json'],root)
(root/'source.txt').write_text('original\n')
invoke('source-restored-integrity',['python3','-B',review,'--verify',out/'receipt.json'],root)
(out/'logs/ok.log').write_text('changed output\n')
invoke('log-tamper-refused',['python3','-B',review,'--verify',out/'receipt.json'],root)
# Real subprocess timeout with a real child worker. The worker is harmless and writes only here.
worker=root/'worker.py'
worker.write_text('import time\nfrom pathlib import Path\ntime.sleep(0.8)\nPath("after-timeout.txt").write_text("worker kept running")\n')
parent='import subprocess,sys,time; subprocess.Popen([sys.executable,"worker.py"]); time.sleep(10)'
config.write_text(json.dumps({'schema':'kstudio.review-checks.v1','checks':[{'id':'worker','argv':[sys.executable,'-c',parent],'timeout_seconds':0.2}]}))
invoke('timeout-worker-parent',['python3','-B',review,'--run','--out',root/'.kstudio/evidence/timeout'],root)
time.sleep(1.0)
row={'label':'timeout-worker-observation','fixture_root':str(root),'worker_wrote_after_timeout':(root/'after-timeout.txt').exists(),'file_text':(root/'after-timeout.txt').read_text() if (root/'after-timeout.txt').exists() else None}
rows.append(row);print(json.dumps(row,indent=2))
(OUT/'receipt-negative-results.json').write_text(json.dumps(rows,indent=2)+'\n')
shutil.copytree(root,OUT/'receipt-negative-fixture',ignore=shutil.ignore_patterns('.git'))
