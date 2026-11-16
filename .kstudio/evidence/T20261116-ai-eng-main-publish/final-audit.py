from pathlib import Path
from datetime import datetime,timezone
import subprocess,json,hashlib,re,os
repos={'kstudio':Path('/Users/roylin/code/kense/kstudio'),'inkstone':Path('/Users/roylin/code/inkstone')}
patterns={'private-key':rb'-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----','github-token':rb'(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{40,})','long-api-key':rb'\bsk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{40,}','authorization-opaque':rb'(?:Bearer|Basic)\s+[A-Za-z0-9_./+=-]{24,}','aws-key':rb'\b(?:AKIA|ASIA)[A-Z0-9]{16}\b'}
for name,r in repos.items():
 def git(*args,input=None):return subprocess.check_output(['git',*args],cwd=r,input=input)
 paths=[os.fsdecode(x) for x in git('diff','--cached','--name-only','-z').split(b'\0') if x]
 assert not any('private-baseline' in Path(p).parts or '.git' in Path(p).parts or p.startswith(('.kstudio/local/','.aster/')) for p in paths)
 prod=[p for p in paths if p.startswith(('src/','agent/','core/','web/','assets/','krun/'))];assert prod==([] if name=='kstudio' else ['krun/scripts/accept-ga-chat-six-tools.test.py'])
 entries={}
 for raw in git('ls-files','--stage','-z').split(b'\0'):
  if raw:
   meta,path=raw.split(b'\t',1);mode,oid,stage=meta.decode().split();p=os.fsdecode(path)
   if p in paths:entries[p]=(mode,oid)
 oids=sorted({oid for mode,oid in entries.values() if mode!='160000'});raw=git('cat-file','--batch',input=('\n'.join(oids)+'\n').encode());at=0;blobs={}
 for oid in oids:
  end=raw.index(b'\n',at);head=raw[at:end].decode().split();size=int(head[2]);at=end+1;blobs[oid]=raw[at:at+size];at+=size+1
 data={p:blobs[oid] for p,(mode,oid) in entries.items() if mode!='160000'};findings=[];large=[];json_errors=[];patch_artifacts=[];receipts=[]
 for p,(mode,oid) in entries.items():
  if mode in ['160000','120000']:findings.append({'path':p,'reason':'gitlink or symlink staged'})
  if mode=='160000':continue
  b=blobs[oid]
  if len(b)>5*1024*1024:large.append({'path':p,'bytes':len(b)})
  for label,pattern in patterns.items():
   if re.search(pattern,b):findings.append({'path':p,'reason':label})
  if p.endswith('.json'):
   if '/task-diffs/' in p and b.startswith((b'--- ',b'diff --git ')):patch_artifacts.append(p);continue
   try:v=json.loads(b)
   except (ValueError,UnicodeError):json_errors.append(p);continue
   if isinstance(v,dict) and v.get('schema')=='kstudio.review-receipt.v1':
    bad=[]
    for row in v['checks']:
     if row.get('log'):
      target=(Path(p).parent/row['log']).as_posix();b2=data.get(target)
      if b2 is None:
       q=subprocess.run(['git','show',':'+target],cwd=r,capture_output=True);b2=q.stdout if q.returncode==0 else None
      if b2 is None or hashlib.sha256(b2).hexdigest()!=row.get('sha256'):bad.append(target)
    receipts.append({'path':p,'status':v['status'],'log_integrity_ok':not bad,'problems':bad})
 assert not findings and not large and not json_errors and all(x['log_integrity_ok'] for x in receipts),(findings,large,json_errors)
 check=subprocess.run(['git','diff','--cached','--check'],cwd=r,capture_output=True,text=True)
 out=r/'.kstudio/evidence/T20261116-ai-eng-main-publish'
 (out/'private-baseline/diff-check.log').write_text(check.stdout+check.stderr)
 whitespace=[x for x in (check.stdout+check.stderr).splitlines() if ': trailing whitespace.' in x or ': new blank line at EOF.' in x or ': space before tab in indent.' in x]
 hook=subprocess.run(['git','config','--get','core.hooksPath'],cwd=r,capture_output=True,text=True).stdout.strip();hookroot=Path(hook).expanduser() if hook else r/'.git/hooks'
 report={'scanned_at':datetime.now(timezone.utc).isoformat(),'scope':'staged blobs before this audit metadata','paths':len(paths),'bytes':sum(map(len,data.values())),'findings_paths_only':findings,'large_files':large,'actual_json_parse_errors':json_errors,'diff_artifacts_named_json_not_json_documents':patch_artifacts,'historical_receipts':receipts,'production_paths':prod,'private_or_local_paths_staged':0,'diff_check':{'exit_code':check.returncode,'warning_count':len(whitespace),'interpretation':'Markdown hard breaks and retained historical patch whitespace are recorded; no history normalization or fabricated green result. Raw diagnostics kept locally in private-baseline/diff-check.log.'},'effective_hooks':{'directory':str(hookroot),'pre_commit_exists':(hookroot/'pre-commit').is_file(),'pre_commit_executable':os.access(hookroot/'pre-commit',os.X_OK)},'limits':'Strict known credential shapes only; no guarantee for every secret format. Old receipts checked for log integrity, not fresh source acceptance.'}
 p=out/'final-stage-audit.json';p.write_text(json.dumps(report,indent=2)+'\n');subprocess.run(['git','add','--',str(p.relative_to(r))],cwd=r,check=True)
 print(json.dumps({'repo':name,'paths':len(paths),'strict_findings':0,'historical_receipts':len(receipts),'json_patch_artifacts':len(patch_artifacts),'diff_check_exit':check.returncode,'hook_exists':report['effective_hooks']['pre_commit_exists'],'final_tree':git('write-tree').decode().strip()},indent=2))
