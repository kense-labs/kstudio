import json
from pathlib import Path
import re

HERE = Path(__file__).resolve().parent
SITE = HERE.parents[3] / '.kstudio/wiki/site'
FIXTURES = Path('/tmp/kstudio-wiki-visual-fixtures-20261116')
FIXTURES.mkdir(exist_ok=True)


def write_fixture(source, name, payload_id, data):
    text = (SITE / source).read_text()
    text = text.replace('<head>', '<head><base href="file:///work/kense/kstudio/.kstudio/wiki/site/pages/"/>', 1)
    pattern = f'(<script type="application/json" id="{payload_id}">).*?(</script>)'
    data = json.dumps(data, ensure_ascii=False).replace('<', '\\u003c')
    text, count = re.subn(pattern, lambda m: m[1] + data + m[2], text, flags=re.S)
    assert count == 1
    (FIXTURES / name).write_text(text)


run = json.loads((HERE / 'aster-reference-run.json').read_text())
events = [{**e, 't': e.get('timestamp'), 'role': e['agentId'], 'time_source': '时间线记录', 'title': e.get('title') or {'prompt':'用户指令','response':'回复'}.get(e['kind'],e['kind']), 'detail': e.get('command', '')} for e in run['events']]
write_fixture('pages/trajectories--t20261116-k-loop.html', 'analysis-aster-corpus.html', 'wiki-trajectory-data', {'task':{'id':'aster-corpus','title':run['tasks'][0].get('title','Aster corpus')},'tasks':run['tasks'], 'metrics':run['metrics'],'events':events})

graph_file = HERE / 'aster-reference-graph.json'
if graph_file.exists():
    graph = json.loads(graph_file.read_text())
    graph = {'nodes':[{**n,'id':n['path'],'group': 'Overview','href':'../index.html'} for n in graph['nodes']], 'edges':graph['edges'],'opened':'/wiki/Home.md'}
    write_fixture('pages/graph.html', 'graph-aster-notes.html', 'wiki-graph-data', graph)
