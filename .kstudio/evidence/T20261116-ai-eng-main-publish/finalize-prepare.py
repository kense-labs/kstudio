from pathlib import Path
from datetime import datetime,timezone
import subprocess,json,hashlib,re,os
K=Path('/Users/roylin/code/kense/kstudio');I=Path('/Users/roylin/code/inkstone');repos={'kstudio':K,'inkstone':I};now=datetime.now(timezone.utc).isoformat()
key_counts={'review-invariants':29,'initialization-invariants':20,'skill-activation-invariants':13,'bounded-loop-invariants':35}
for n,r in repos.items():
 out=r/'.kstudio/evidence/T20261116-ai-eng-main-publish';v=json.loads((out/'combined-ten-verification.json').read_text());by={x['label']:x for x in v['checks']}
 if n=='kstudio':
  assert len(by)==9 and all(x['exit_code']==0 for x in by.values())
  for label,count in key_counts.items():
   log=(r/by[label]['log']).read_text();assert re.search(r'Ran '+str(count)+r' tests',log),label
 else:
  assert len(by)==6 and {x['label'] for x in by.values() if x['exit_code']!=0}=={'regression-peer-identity'}
 summary={'task_id':'T20261116-ai-eng-main-publish','prepared_at':now,'status':'ten_skill_bundle_verified_not_committed_or_pushed','branch':'main','validation_tree':v['validation_tree'],'old_head':subprocess.check_output(['git','rev-parse','HEAD'],cwd=r).decode().strip(),'scope':'staged-scope.json','verification':'combined-ten-verification.json','specialized_total':97 if n=='kstudio' else None,'strict_scan':'final-stage-audit.json','task_acceptance':'../T20261116-k-loop/m/acceptance.json' if n=='kstudio' else 'KStudio companion repository T20261116-k-loop/m/acceptance.json','baseline_product_failures':['regression-peer-identity'] if n=='inkstone' else [],'source_scope':'AI design, ten skills/common tools, factory skeleton, project/native discovery, scoped standard-library peer check dependency, exact five-role report-guidance appendix; no other dirty production source.','history':'Old nine-skill preparation/trees/tests and original acceptance/failure evidence remain unchanged; full disposable project fixtures/private-baseline are not published.','limits':['No product/App/VM/hardware acceptance','Cursor/Claude current menus not observed; no session hot refresh','No universal secret scan or hostile-runner attestation'],'cost_usd':None}
 (out/'prepare-ten-summary.json').write_text(json.dumps(summary,indent=2)+'\n')
 (out/'.gitignore').write_text('/private-baseline/\n')
# M final source and staged-combination acceptance; this is new evidence, not an overwrite.
m=K/'.kstudio/evidence/T20261116-k-loop/m'
journey=json.loads((m/'post-repair/same-run-journey.json').read_text());assert journey['all_asserts_passed'] and journey['iterations']==6
record={'task_id':'T20261116-k-loop','seat':'M','verified_at':now,'decision':'acceptable_for_scoped_bounded_controller_and_ten_skill_bundle','whole_product_acceptance':False,'source_sha256':journey['source_sha256'],'independent_journey':'post-repair/same-run-journey.json','before_findings':['preflight-boundaries-before.json','semantic-retry-failure.json'],'fixed_boundaries':'final/boundary-retest.json','clock_observation':'final/clock-observation.json','native_evidence':'native-evidence-review.json','combined_export_verification':'../../T20261116-ai-eng-main-publish/combined-ten-verification.json','new_implementation_blockers_remaining':[],'tested_combination':{'specialized_tests':97,'loop':35,'review':29,'init':20,'activation':13,'both_project_sync':0,'both_project_l3':0,'existing_inkstone_peer_regression':'failed, retained without implementation change'},'source_review_scope':['spec/state validation and finite cumulative limits','receipt HEAD/config/index/scoped source/log/time checks shared by advance and feedback','reject-to-associated failed-case-to-fix/green/accept in the same run without resetting evidence or budget','replay, ABA/stagnation and controller ownership/kernel lock tests','no actual worker launcher, host goal, scheduler or unattended execution promise'],'fixed_findings':[{'path':'share/kstudio-workflow-tools/loop-kstudio.py','trigger':'scope index changed after green check, working bytes restored','impact':'stale staged version had been accepted; fixed by retaining full index binding'},{'path':'share/kstudio-workflow-tools/loop-kstudio.py','trigger':'feedback ISO time omitted timezone','impact':'host-local interpretation ambiguity; now rejected'},{'path':'share/kstudio-workflow-tools/loop-kstudio.py','trigger':'reject, premature green, genuine regression red, real root-cause fix green','impact':'verified improvement incorrectly stopped as outcome_cycle; final same-run 6-action journey accepted, true source ABA remains guarded'}],'limits':['macOS real subprocess fixtures and clean exports only; Windows locking/cancellation not natively tested','time limits enforced at controller checkpoints; external workers must support bounded execution','no real project task loop, model task or user service started by M','hashes are integrity checks, not signatures or hostile-runner isolation','native Codex/OpenCode ten discovered; Cursor/Claude menus and existing-session hot refresh unobserved'],'cost':{'usd':None,'reason':'no per-session usage or verified unit prices'},'ledger_writer':'M'}
with (m/'acceptance.json').open('x') as f:json.dump(record,f,indent=2);f.write('\n')
with (m/'review.md').open('x') as f:f.write('''# M：/k-loop 与十技能组合验收

**结论：本次切片可接受，无未修实现阻断。** [正式验收](acceptance.json)与[干净组合导出结果](../../T20261116-ai-eng-main-publish/combined-ten-verification.json)独立保留；这不代表产品或所有原生菜单 Pass。

M 真 subprocess 复现并交 B 修了三项：index 漂移被整体 source mismatch 过滤掩盖、反馈时间未要求显式时区、已有真实验证改善却被 outcome cycle 误停。保留[前两项旧红](preflight-boundaries-before.json)、[第三项旧红](semantic-retry-failure.json)，[拒绝复验](final/boundary-retest.json)及[最终真实闭环](post-repair/same-run-journey.json)另存。

最终 toy notes 项目经实际 CLI 证明越界读，语义 reject 后无负例的绿仍不能过；新增关联 check 的真实拒绝测试得到 red，修共享 API 得到 green，六次累计动作后 task_accepted，四份回执、开始时间、run ID 与历史均保留，resume 仍为六次。没有在真实 KStudio/Inkstone 启动任务循环。

35 项 loop、29 项 review、20 项 init、13 项 activation，共97项在干净组合暂存树实跑通过；两个项目 sync/L3 通过。owner、锁释放、ABA/重放、时限及前后端来源约束由已审代码与对应真实回归覆盖。独立时钟控制探针保持绿：时钟倒退被阻断，预算不增长，没有编造旧红。

R native 证据确认40入口（仅增4），Codex/OpenCode十技能齐；OpenCode未出现同名 slash 注册，不认固定 activation barrier。Cursor/Claude旧菜单未观察。Inkstone既有peer身份回归失败保留，未修业务实现；五份角色只窄追加原文指导，业务正文未混入索引。未验App/硬件/Windows、未承诺宿主关闭后续跑或硬杀任意外部会话，美元成本未知。
''')
# Stage only explicit publication receipts and reviewed logs, never private backups/exported trees.
for n,r in repos.items():
 out=r/'.kstudio/evidence/T20261116-ai-eng-main-publish'
 public=['.gitignore','baseline-summary.json','prepare-summary.json','staged-scope.json','export-verification.json','publication-availability.json','link-audit.json','scan-summary.json','prepare-ten-summary.json','combined-ten-tree.json','combined-ten-verification.json','ten-stage-delta.json','pause-for-k-loop.json']
 if n=='inkstone':public+=['ancestry-review.json','role-index-append.json']
 normal=[str((out/x).relative_to(r)) for x in public]
 logs=[str(p.relative_to(r)) for folder in ['export-logs','combined-ten-logs'] for p in (out/folder).glob('*.log')]
 subprocess.run(['git','add','--',*normal],cwd=r,check=True)
 if logs:subprocess.run(['git','add','-f','--',*logs],cwd=r,check=True)
 if n=='kstudio':subprocess.run(['git','add','--',str((m/'acceptance.json').relative_to(r)),str((m/'review.md').relative_to(r))],cwd=r,check=True)
 validated=json.loads((out/'combined-ten-tree.json').read_text())['tree'];current=subprocess.check_output(['git','write-tree'],cwd=r).decode().strip()
 changed=[x.decode() for x in subprocess.check_output(['git','diff','--name-only','-z',validated,current],cwd=r).split(b'\0') if x]
 assert all(x.startswith('.kstudio/evidence/T20261116-ai-eng-main-publish/') or x in ['.kstudio/evidence/T20261116-k-loop/m/acceptance.json','.kstudio/evidence/T20261116-k-loop/m/review.md'] for x in changed),changed
 print(n,'final metadata-only delta',len(changed),'tree',current)
