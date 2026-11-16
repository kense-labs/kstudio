from pathlib import Path
from datetime import datetime,timezone
import subprocess,json,hashlib,re,os
K=Path('/Users/roylin/code/kense/kstudio');I=Path('/Users/roylin/code/inkstone')
OLD={'kstudio':'4fa9cfda5685935563859132781342c543d5e9bb','inkstone':'4d59ae7781db37ed6a0e8f9d847a84b0183066eb'}
def git(repo,*args,input=None):return subprocess.check_output(['git',*args],cwd=repo,input=input)
def cache(repo,path,data):
 mode=git(repo,'ls-files','--stage','--',path).decode().split()[0]
 oid=git(repo,'hash-object','-w','--stdin',input=data).decode().strip()
 subprocess.run(['git','update-index','--cacheinfo',mode,oid,path],cwd=repo,check=True)
def add(repo,paths):
 paths=sorted(set(paths));ignored=set()
 p=subprocess.run(['git','check-ignore','--stdin','-z'],cwd=repo,input=b'\0'.join(os.fsencode(x) for x in paths)+b'\0',capture_output=True)
 assert p.returncode in (0,1),p.stderr
 ignored={os.fsdecode(x) for x in p.stdout.split(b'\0') if x}
 for p in ignored:assert p.startswith('.kstudio/evidence/T20261116-k-loop/') and p.endswith('.log'),p
 normal=[x for x in paths if x not in ignored]
 if normal:subprocess.run(['git','add','--',*normal],cwd=repo,check=True)
 if ignored:subprocess.run(['git','add','-f','--',*sorted(ignored)],cwd=repo,check=True)
 return sorted(ignored)
def block(text,task,replacement):
 pattern=re.compile(r'(?ms)^## '+re.escape(task)+r'[^\n]*\n.*?(?=^## |\Z)')
 if pattern.search(text):return pattern.sub(lambda _:replacement,text,count=1)
 intro='按任务查看已交付结果、产物与验证；最新完成记录在前。\n\n'
 assert intro in text
 return text.replace(intro,intro+replacement,1)
fragment=(K/'.kstudio/evidence/T20261116-k-loop/d/inkstone-role-append.txt').read_bytes();assert len(fragment)==305
roles=[]
for name,repo in [('kstudio',K),('inkstone',I)]:
 assert git(repo,'branch','--show-current').decode().strip()=='main'
 assert git(repo,'write-tree').decode().strip()==OLD[name]
 out=repo/'.kstudio/evidence/T20261116-ai-eng-main-publish'
 common=['AGENTS.md','.kstudio/ENGINEERING.md','.kstudio/MANIFEST.json','.kstudio/README.md','.kstudio/agent-rules/k-skills.mdc','.kstudio/skills/README.md','.kstudio/skills/k-loop/SKILL.md','.kstudio/workflow/SYNC-SKILLS.stamp','.kstudio/workflow/activate-k-skills.py','.kstudio/workflow/init-kstudio.py','.kstudio/workflow/loop-kstudio.py','.kstudio/workflow/verify-ai-eng.py','.cursor/rules/k-skills.mdc','.cursor/skills/k-loop/SKILL.md','.cursor/commands/k-loop.md']
 if name=='kstudio':common+=['docs/ai-engineering-conformance.md','docs/ai-engineering-review.md','docs/conductor-skills.md','docs/ddd-product-design.md','docs/product-design-plan.md','docs/project-initialization.md','docs/task-engineering-loop.md','share/kstudio-agent-rules/k-skills.mdc','share/kstudio-project-skeleton/MANIFEST.json','share/kstudio-skills/README.md','share/kstudio-skills/k-loop/SKILL.md','share/kstudio-workflow-tools/README.md','share/kstudio-workflow-tools/activate-k-skills.py','share/kstudio-workflow-tools/init-kstudio.py','share/kstudio-workflow-tools/loop-kstudio.py','share/kstudio-workflow-tools/verify-ai-eng.py','scripts/test_k_loop.py','scripts/test_k_init.py','scripts/test_activate_k_skills.py','.kstudio/workflow/review-checks.json']
 evidence=repo/'.kstudio/evidence/T20261116-k-loop'
 if evidence.is_dir():
  common += [p.relative_to(repo).as_posix() for p in evidence.rglob('*') if p.is_file() and not p.is_symlink() and '__pycache__' not in p.parts and p.suffix!='.pyc']
 for path in common:assert (repo/path).is_file() and not (repo/path).is_symlink(),path
 ignored=add(repo,common)
 partial={}
 if name=='kstudio':
  for path,needle in [('README.md','`/k-loop`'),('.github/workflows/ci.yml','Bounded engineering loop invariants')]:
   diff=git(repo,'diff','--',path).decode();parts=re.split(r'(?m)(?=^@@ )',diff);hunks=[h for h in parts[1:] if needle in h];assert len(hunks)==1,(path,len(hunks))
   patch=(parts[0]+hunks[0]).encode();subprocess.run(['git','apply','--cached','--check','-'],cwd=repo,input=patch,check=True);subprocess.run(['git','apply','--cached','-'],cwd=repo,input=patch,check=True);partial[path]=hunks[0]
 else:
  for role in ['B','S','R','M','I']:
   path=f'.kstudio/workflow/waves/wave2-fix-combo/roles/{role}.md';old=git(repo,'show',':'+path);assert fragment not in old,path
   working=(repo/path).read_bytes();new=old+fragment;cache(repo,path,new)
   assert (repo/path).read_bytes()==working
   roles.append({'path':path,'old_index_sha256':hashlib.sha256(old).hexdigest(),'new_index_sha256':hashlib.sha256(new).hexdigest(),'old_index_bytes':len(old),'appended_bytes':len(fragment),'working_tree_unmodified_by_m':True})
 loop_product='../../docs/task-engineering-loop.md' if name=='kstudio' else '../../../kense/kstudio/docs/task-engineering-loop.md'
 loop_evidence='../evidence/T20261116-k-loop/m/post-repair/same-run-journey.json' if name=='kstudio' else '../../../kense/kstudio/.kstudio/evidence/T20261116-k-loop/m/post-repair/same-run-journey.json'
 loop_block=f'''## T20261116-k-loop — 当前任务有限持久循环（组合验收中）

- 记录日期：2026-11-16。
- 当前结果：设计、技能、持久状态控制器及十技能接线已交付；独立反例修复后，同一任务四回执、六次累计动作的拒绝/负例/修复/接受/恢复闭环通过。正在验证干净组合暂存树，尚未发布。
- 产物：[技能](../skills/k-loop/SKILL.md)、[产品规范]({loop_product})、[独立闭环]({loop_evidence})、[发布准备](../evidence/T20261116-ai-eng-main-publish/prepare-ten-summary.json)。
- 验证与限制：保留 index 漂移、无时区反馈与已证实改善误判振荡的旧红证据及修复回归；预算、owner、重放和真实拒绝负例必须可核对。未在真实项目启动循环、模型或服务；原生菜单热刷新与应用/硬件验收未认 Pass，美元 token 成本未知。

'''
 publish_block='''## T20261116-ai-eng-main-publish — 十技能 AI 工程 main 发布（准备中）

- 记录日期：2026-11-16。
- 当前结果：已获提交、合并及推送 main 授权；旧九技能准备树保留为历史证据，新增 `/k-loop` 后组合十技能暂存并验证。尚未提交或推送，不记远端发布完成。
- 产物：[十技能发布准备](../evidence/T20261116-ai-eng-main-publish/prepare-ten-summary.json)、[干净组合验证](../evidence/T20261116-ai-eng-main-publish/combined-ten-verification.json)、[此前准备](../evidence/T20261116-ai-eng-main-publish/prepare-summary.json)。
- 验证与限制：M 单写 Git/index/Tasks；保留业务未提交工作与历史验收，private-baseline 与完整临时项目快照不发布。实际 tree、检查及远端确认另留独立回执；不把发布当整产品 Pass，美元 token 成本未知。

'''
 path='.kstudio/wiki/Tasks.md';staged=git(repo,'show',':'+path).decode();work=(repo/path).read_text()
 new_index=block(block(staged,'T20261116-k-loop',loop_block),'T20261116-ai-eng-main-publish',publish_block)
 new_work=block(block(work,'T20261116-k-loop',loop_block),'T20261116-ai-eng-main-publish',publish_block)
 assert (repo/path).read_text()==work;(repo/path).write_text(new_work);cache(repo,path,new_index.encode())
 (out/'ten-stage-delta.json').write_text(json.dumps({'recorded_at':datetime.now(timezone.utc).isoformat(),'old_nine_tree':OLD[name],'ten_source_paths':sorted(set(common)),'ignored_task_logs_explicitly_added':ignored,'partial_hunks':partial,'new_tasks_metadata_only':'T20261116-k-loop and own publication task; other working Tasks entries not restaged','index_tree_after_ten_delta':git(repo,'write-tree').decode().strip()},indent=2)+'\n')
 print(name,len(common),'explicit ten-skill source/evidence updates')
(I/'.kstudio/evidence/T20261116-ai-eng-main-publish/role-index-append.json').write_text(json.dumps({'strategy':'old index bytes + exact D fragment; working role bodies not staged wholesale','fragment_sha256':hashlib.sha256(fragment).hexdigest(),'roles':roles},indent=2)+'\n')
