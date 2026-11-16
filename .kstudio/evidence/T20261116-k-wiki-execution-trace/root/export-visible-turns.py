"""One-time export of three explicitly bound completed turns; no home/session scan."""
from collections import Counter
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[4]
SOURCE = Path('/Users/roylin/.codex/sessions/2026/11/16/rollout-2026-11-16T04-06-17-01a1e0d1-541c-7cd0-8b28-f7d2a116907a.jsonl')
SESSION = '01a1e0d1-541c-7cd0-8b28-f7d2a116907a'
BINDINGS = {
    '01a1e0d2-5249-7431-97b6-31e93bd654de': 'T20261116-k-wiki-aster-alignment',
    '01a1e1a1-3a42-7e70-87db-7b17e37381a7': 'T20261116-k-wiki-workbench-layout',
    '01a1e1cb-337f-76c2-8e34-9730688d9c71': 'T20261116-k-wiki-header-navigation',
}


def clean_text(value):
    return re.sub(r'gAAAAA[A-Za-z0-9_=-]{60,}', '[encrypted field omitted]', value)


def public_output(value):
    if isinstance(value, str):
        return clean_text(value)
    if not isinstance(value, list):
        return None
    kept = []
    for block in value:
        if isinstance(block, dict) and block.get('type') in {'input_text', 'output_text', 'text'}:
            kept.append({'type': block['type'], 'text': clean_text(str(block.get('text', '')))})
        else:
            kept.append({'type': 'omitted_nontext', 'note': 'Image/binary content omitted; no pixel data exported.'})
    return kept


def observed_status(output):
    codes, rejected = [], []

    def visit(value):
        if isinstance(value, dict):
            if isinstance(value.get('exit_code'), int):
                codes.append(value['exit_code'])
            if value.get('status') == 'rejected' or value.get('isError') is True:
                rejected.append(True)
            for key, child in value.items():
                if key not in {'output', 'text', 'content', 'detail'} and isinstance(child, (dict, list)):
                    visit(child)
        elif isinstance(value, list):
            for child in value:
                visit(child)

    blocks = output if isinstance(output, list) else [{'text': output}]
    for block in blocks:
        text = block.get('text', '') if isinstance(block, dict) else ''
        for line in text.splitlines():
            try:
                visit(json.loads(line))
            except (ValueError, TypeError):
                pass
    # A nonzero diff/rg result is not necessarily a failed execution.
    return 'error' if rejected else 'success' if codes and all(c == 0 for c in codes) else 'unknown'


records = {turn: [] for turn in BINDINGS}
completed, active, meta = set(), None, None
source_bytes = SOURCE.read_bytes()
for original_line, line in enumerate(source_bytes.decode().splitlines(), 1):
    row = json.loads(line)
    payload = row.get('payload')
    if not isinstance(payload, dict):
        continue
    if row.get('type') == 'session_meta':
        meta = payload
    if row.get('type') == 'event_msg' and payload.get('type') == 'task_started':
        active = payload.get('turn_id')
    if active not in BINDINGS:
        continue
    kept = None
    if row.get('type') == 'event_msg' and payload.get('type') in {'task_started', 'task_complete'}:
        kept = {key: payload[key] for key in ('type', 'turn_id') if key in payload}
        if payload['type'] == 'task_complete':
            completed.add(active)
    elif row.get('type') == 'response_item':
        kind = payload.get('type')
        if kind == 'message':
            role, phase = payload.get('role'), payload.get('phase')
            if role == 'user' or (role == 'assistant' and phase in {'commentary', 'final_answer'}):
                content = [dict(type=c['type'], text=clean_text(c.get('text', ''))) for c in payload.get('content', [])
                           if c.get('type') in {'input_text', 'output_text'}]
                content = [c for c in content if not c['text'].lstrip().startswith(('# AGENTS.md instructions', '<environment_context>', '<INSTRUCTIONS>', '<user_instructions>'))]
                if content:
                    kept = {'type': kind, 'id': payload.get('id'), 'role': role, 'phase': phase, 'content': content}
        elif kind in {'function_call', 'custom_tool_call'}:
            kept = {key: clean_text(payload[key]) if isinstance(payload[key], str) else payload[key]
                    for key in ('type', 'id', 'call_id', 'name', 'namespace', 'arguments', 'input') if key in payload}
        elif kind in {'function_call_output', 'custom_tool_call_output'}:
            kept = {key: payload[key] for key in ('type', 'id', 'call_id') if key in payload}
            kept['output'] = public_output(payload.get('output'))
    if kept:
        records[active].append({'timestamp': row.get('timestamp'), 'original_line': original_line, 'payload': kept})
    if row.get('type') == 'event_msg' and payload.get('type') == 'task_complete':
        active = None

assert meta and meta.get('id') == SESSION and meta.get('cwd') == str(ROOT)
assert completed == set(BINDINGS), (completed, BINDINGS)
report = {'exported_at': datetime.now(timezone.utc).isoformat(), 'session_id': SESSION,
          'original_source': str(SOURCE), 'source_snapshot_sha256': hashlib.sha256(source_bytes).hexdigest(),
          'scope': 'Only explicitly bound completed main-session turns. No hidden reasoning, system/developer context, encrypted collaboration bodies or image bytes. Child-agent internal execution is not included.',
          'tasks': []}
for turn, task in BINDINGS.items():
    folder = ROOT / '.kstudio/evidence' / task
    raw_path, timeline = folder / 'execution-source.jsonl', folder / 'timeline.jsonl'
    assert folder.is_dir() and not raw_path.exists() and not timeline.exists(), task
    raw = records[turn]
    calls, events = {}, []
    for line, record in enumerate(raw, 1):
        p = record['payload']
        kind = p['type']
        event = {'id': p.get('id') or f'{turn}:{kind}:{line}', 'task_id': task, 'role': 'O',
                 'at': record.get('timestamp'), 'status': 'unknown', 'paths': [],
                 'source': {'path': raw_path.relative_to(ROOT).as_posix(), 'line': line,
                            'original_line': record['original_line'], 'session_id': SESSION, 'turn_id': turn},
                 'detail': json.dumps(p, ensure_ascii=False, indent=2)}
        if kind in {'task_started', 'task_complete'}:
            event.update(kind='task', title='执行回合开始' if kind == 'task_started' else '执行回合结束',
                         stage='started' if kind == 'task_started' else 'completed')
        elif kind == 'message':
            event.update(kind='prompt' if p['role'] == 'user' else 'response' if p.get('phase') == 'final_answer' else 'note',
                         title='用户指令' if p['role'] == 'user' else '最终回复' if p.get('phase') == 'final_answer' else '进展记录',
                         detail='\n'.join(c['text'] for c in p['content']))
        elif kind in {'function_call', 'custom_tool_call'}:
            name = '.'.join(v for v in (p.get('namespace'), p.get('name')) if v)
            calls[p['call_id']] = name
            event.update(kind='subagent' if p.get('namespace') == 'collaboration' else 'tool', title=f'调用 {name}',
                         tool_name=name, call_id=p['call_id'], stage='call', status='running')
        else:
            name = calls.get(p.get('call_id'), 'tool')
            event.update(kind='subagent' if name.startswith('collaboration.') else 'tool', title=f'返回 {name}',
                         tool_name=name, call_id=p.get('call_id'), stage='result', status=observed_status(p.get('output')))
        events.append(event)
    assert events and any(e['kind'] == 'prompt' for e in events)
    assert all(e['kind'] != 'artifact' and e.get('time_source') is None for e in events)
    assert all(e['source']['turn_id'] == turn and e['task_id'] == task for e in events)
    raw_path.write_text(''.join(json.dumps(r, ensure_ascii=False) + '\n' for r in raw))
    timeline.write_text(''.join(json.dumps(e, ensure_ascii=False) + '\n' for e in events))
    report['tasks'].append({'task_id': task, 'turn_id': turn, 'events': len(events), 'kinds': dict(Counter(e['kind'] for e in events)),
                            'source': raw_path.relative_to(ROOT).as_posix(), 'source_sha256': hashlib.sha256(raw_path.read_bytes()).hexdigest(),
                            'timeline': timeline.relative_to(ROOT).as_posix(), 'timeline_sha256': hashlib.sha256(timeline.read_bytes()).hexdigest()})
Path(__file__).with_name('trace-export.json').write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n')
print(json.dumps(report, ensure_ascii=False, indent=2))
