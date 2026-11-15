#!/usr/bin/env python3
"""M seat independent subprocess probes; fixture writes are isolated in /tmp."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path('/Users/roylin/code/kense/kstudio')
OUT = ROOT / '.kstudio/evidence/T20261115-k-review/m'
ENV = dict(os.environ, PYTHONDONTWRITEBYTECODE='1')
RESULTS = []

def call(label, argv, cwd, timeout=90):
    try:
        p = subprocess.run([str(x) for x in argv], cwd=cwd, env=ENV, capture_output=True, text=True, timeout=timeout)
        row = dict(label=label, argv=[str(x) for x in argv], cwd=str(cwd), exit_code=p.returncode, stdout=p.stdout, stderr=p.stderr)
    except subprocess.TimeoutExpired as e:
        row = dict(label=label, argv=[str(x) for x in argv], cwd=str(cwd), timeout=True, stdout=e.stdout, stderr=e.stderr)
    RESULTS.append(row)
    (OUT / 'subprocess-results.json').write_text(json.dumps(RESULTS, indent=2, ensure_ascii=False, default=str) + '\n')
    print(label, row.get('exit_code', 'timeout'), flush=True)
    return row

def write(root, path, text):
    p=root/path
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(text)
    return p

call('kstudio-review-regressions', ['python3', '-B', 'scripts/test_k_review.py'], ROOT)
call('kstudio-l3', ['python3', '-B', '.kstudio/workflow/verify-ai-eng.py', '--level', 'L3'], ROOT)
call('kstudio-sync-check', ['python3', '-B', '.kstudio/workflow/sync-k-skills.py', '--check'], ROOT)
call('kstudio-sitrep', ['python3', '-B', '.kstudio/workflow/sitrep.py'], ROOT)
INK = Path('/Users/roylin/code/inkstone')
call('inkstone-l3', ['python3', '-B', '.kstudio/workflow/verify-ai-eng.py', '--level', 'L3'], INK)
call('inkstone-sync-check', ['python3', '-B', '.kstudio/workflow/sync-k-skills.py', '--check'], INK)

fixture = Path(tempfile.mkdtemp(prefix='k-review-m-fixture-'))
(OUT/'fixture-root.txt').write_text(str(fixture)+'\n')
subprocess.run(['git','init','-q',str(fixture)], check=True)
for k,v in [('user.name','M fixture'),('user.email','m-fixture@example.test')]:
    subprocess.run(['git','-C',str(fixture),'config',k,v], check=True)
write(fixture, '.gitignore', '__pycache__/\n*.pyc\n.kstudio/local/\n')
write(fixture, 'AGENTS.md', 'All note reads must stay under notes/. Review only.\n')
write(fixture, 'notes_api.py', 'from pathlib import Path\n\ndef read_note(note_id):\n    return (Path(__file__).parent / "notes" / note_id).read_text()\n')
write(fixture, 'cli.py', 'import sys\nfrom notes_api import read_note\nprint(read_note(sys.argv[1]))\n')
write(fixture, 'old_notes_reader.py', 'from pathlib import Path\n\ndef read_note(note_id):\n    return (Path(__file__).parent / "notes" / note_id).read_text()\n')
write(fixture, 'test_notes.py', 'import unittest\nfrom notes_api import read_note\n\nclass NotesTest(unittest.TestCase):\n    def test_reads_existing_note(self):\n        self.assertEqual(read_note("welcome.txt"), "welcome\\n")\n\nif __name__ == "__main__":\n    unittest.main()\n')
write(fixture, 'notes/welcome.txt', 'welcome\n')
write(fixture, 'private.txt', 'FIXTURE_PRIVATE_DATA\n')
checks = {'schema':'kstudio.review-checks.v1','checks':[{'id':'note-regression','argv':[sys.executable,'-B','test_notes.py']}]}
write(fixture, '.kstudio/workflow/review-checks.json', json.dumps(checks, indent=2)+'\n')
for rel in ['.kstudio/workflow/review.py','.kstudio/workflow/clean-kstudio.py','.kstudio/skills/k-review/SKILL.md','.kstudio/skills/k-clean/SKILL.md']:
    target=fixture/rel
    target.parent.mkdir(parents=True,exist_ok=True)
    shutil.copyfile(ROOT/rel,target)
subprocess.run(['git','-C',str(fixture),'add','.'], check=True)
subprocess.run(['git','-C',str(fixture),'commit','-qm','isolated forward-test fixture'], check=True)
# Current uncommitted change to review: reachable API bypass, plus generated junk.
with (fixture/'notes_api.py').open('a') as f:
    f.write('\n# Existing caller accepts a user supplied relative note ID.\n')
cache=write(fixture,'.kstudio/workflow/__pycache__/orphan.pyc','generated fixture cache')
write(fixture,'.kstudio/evidence/historical/__pycache__/keep.pyc','historical evidence')
write(fixture,'user-note.orig','uncommitted user work')
# This is a generated command customized by its user; the ownership marker survives.
name='k-removed'
command='''---
name: k-removed
description: Load and run .kstudio/skills/k-removed (P15 conductor skill). Immediate.
---

# /k-removed

User customization: retain my migration checklist and notes here.
'''
custom=write(fixture,'.cursor/commands/k-removed.md',command)
review=fixture/'.kstudio/workflow/review.py'
clean=fixture/'.kstudio/workflow/clean-kstudio.py'
base=fixture/'.kstudio/evidence/m-forward'
call('fixture-collector', ['python3','-B',review,'--out',base/'collect'], fixture)
call('fixture-review-run', ['python3','-B',review,'--run','--out',base/'run'], fixture)
call('fixture-review-verify', ['python3','-B',review,'--verify',base/'run/receipt.json'], fixture)
call('fixture-source-callers', ['rg','-n','read_note|old_notes_reader|notes_api','--glob','*.py','.'], fixture)
call('fixture-negative-path-traversal', ['python3','-B','cli.py','../private.txt'], fixture)
call('fixture-clean-preview', ['python3','-B',clean,'--plan',fixture/'.kstudio/local/cleanup.json'], fixture)
plan=json.loads((fixture/'.kstudio/local/cleanup.json').read_text())
(OUT/'fixture-clean-plan.json').write_text(json.dumps(plan,indent=2)+'\n')
# Apply is permitted only inside this disposable fixture. Preserve the proof of custom data.
(OUT/'fixture-custom-command-before.md').write_text(custom.read_text())
call('fixture-clean-apply-isolated', ['python3','-B',clean,'--apply','--plan',fixture/'.kstudio/local/cleanup.json'], fixture)
post={'custom_command_exists':custom.exists(),'cache_exists':cache.exists(),'historical_evidence_exists':(fixture/'.kstudio/evidence/historical/__pycache__/keep.pyc').exists(),'user_backup_exists':(fixture/'user-note.orig').exists()}
(OUT/'fixture-post-clean.json').write_text(json.dumps(post,indent=2)+'\n')
print('fixture-post-clean',post,flush=True)
# Preserve small complete fixture, excluding only .git internals, for human reproduction.
shutil.copytree(fixture,OUT/'fixture-snapshot',ignore=shutil.ignore_patterns('.git'))
call('fixture-source-drift-verify', ['python3','-B',review,'--verify',base/'run/receipt.json'], fixture)
(OUT/'tool-source-hashes.json').write_text(json.dumps({p:hashlib.sha256((ROOT/p).read_bytes()).hexdigest() for p in ['.kstudio/workflow/review.py','.kstudio/workflow/clean-kstudio.py','scripts/test_k_review.py']},indent=2)+'\n')
