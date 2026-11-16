from html.parser import HTMLParser
import json
from pathlib import Path
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[4]
SITE = ROOT / '.kstudio/wiki/site'


class Document(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.ids, self.urls, self.payload = [], [], ''
        self.in_payload = False
        self.feed(path.read_text(encoding='utf-8', errors='replace'))

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if attrs.get('id'):
            self.ids.append(attrs['id'])
        for name in ('href', 'src', 'poster'):
            if attrs.get(name):
                self.urls.append(attrs[name])
        if tag == 'script' and attrs.get('id') in ('wiki-trajectory-data', 'wiki-graph-data'):
            self.in_payload = True

    def handle_endtag(self, tag):
        if tag == 'script':
            self.in_payload = False

    def handle_data(self, text):
        if self.in_payload:
            self.payload += text


docs = {path: Document(path) for path in SITE.rglob('*.html')}
failures = []
count = payload_count = 0
for path, doc in docs.items():
    if path.parent == SITE / 'pages' and len(doc.ids) != len(set(doc.ids)):
        failures.append({'page': str(path.relative_to(SITE)), 'error': 'duplicate ids'})
    urls = doc.urls[:]
    if doc.payload:
        data = json.loads(doc.payload)
        for item in data.get('events', data.get('nodes', [])) + data.get('task_options', []):
            for key in ('href', 'source_href'):
                if item.get(key):
                    urls.append(item[key])
                    payload_count += 1
            for linked_file in item.get('files', []):
                if linked_file.get('href'):
                    urls.append(linked_file['href'])
                    payload_count += 1
    for href in urls:
        url = urlsplit(href)
        if url.scheme or url.netloc:
            continue
        count += 1
        target = (path.parent / unquote(url.path)).resolve() if url.path else path
        error = None
        if not target.exists():
            error = 'missing target'
        elif url.fragment and target in docs and unquote(url.fragment) not in docs[target].ids:
            error = 'missing fragment'
        if error:
            failures.append({'page': str(path.relative_to(SITE)), 'href': href, 'error': error})

result = {'html_files': len(docs), 'local_urls_checked': count, 'payload_urls_checked': payload_count, 'failures': failures}
Path(__file__).with_name('site-links.json').write_text(json.dumps(result, ensure_ascii=False, indent=2))
print(json.dumps({**result, 'failures': failures[:10]}, ensure_ascii=False, indent=2))
raise SystemExit(bool(failures))
