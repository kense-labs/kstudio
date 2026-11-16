from collections import Counter
import hashlib
import importlib.util
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('wiki_execution_review', ROOT / '.kstudio/workflow/wiki-site.py')
wiki = importlib.util.module_from_spec(spec)
spec.loader.exec_module(wiki)
report = json.loads((HERE / 'trace-export.json').read_text())
with Path(report['original_source']).open('rb') as source:
    assert hashlib.sha256(source.read(report['source_snapshot_bytes'])).hexdigest() == report['source_snapshot_sha256']
checks = []
tasks = {task['id']: task for task in wiki.parse_task_entries(ROOT / '.kstudio/wiki/Tasks.md')}
for task in report['tasks']:
    raw = [json.loads(line) for line in (ROOT / task['source']).read_text().splitlines()]
    rows = [json.loads(line) for line in (ROOT / task['timeline']).read_text().splitlines()]
    for name, key in [('source', 'source_sha256'), ('timeline', 'timeline_sha256')]:
        assert hashlib.sha256((ROOT / task[name]).read_bytes()).hexdigest() == task[key]
    actual = wiki.collect_task_events(tasks[task['task_id']])
    assert [e['id'] for e in actual] == [e['id'] for e in rows], task['task_id']
    for event, row in zip(actual, rows):
        assert event['kind'] == row['kind'] and event['status'] == row['status']
        assert event.get('stage') == row.get('stage')
        assert event.get('call_id') == row.get('call_id')
        assert event.get('tool_name') == row.get('tool_name')
        assert event.get('detail') == row.get('detail')
        assert event.get('paths') == []
        assert row['task_id'] == task['task_id'] and row['source']['turn_id'] == task['turn_id']
        assert event.get('source') == row['source']
        origin = raw[row['source']['line'] - 1]
        assert origin['timestamp'] == row['at']
        payload = origin['payload']
        assert payload['type'] not in {'reasoning', 'agent_message'}
        if payload['type'] == 'message':
            assert payload['role'] == 'user' or (payload['role'] == 'assistant' and payload.get('phase') in {'commentary', 'final_answer'})
        assert not str(event.get('time_source', '')).startswith(('文件修改时间', '任务台账'))
    checks.append({'task_id': task['task_id'], 'events': len(actual), 'kinds': dict(Counter(e['kind'] for e in actual)), 'source_provenance_verified': True})
inventory_only = next(task for task in tasks.values() if task['id'] not in {t['task_id'] for t in report['tasks']} and (ROOT / '.kstudio/evidence' / task['id']).is_dir())
assert wiki.collect_task_events(inventory_only) == [], inventory_only['id']
result = {'ok': True, 'completed_turns': checks, 'inventory_only_task_empty': inventory_only['id'], 'original_snapshot_prefix_verified': True}
(HERE / 'source-acceptance.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
print(json.dumps(result, ensure_ascii=False, indent=2))
