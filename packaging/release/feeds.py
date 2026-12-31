"""Keep the previous platform feeds intact when publishing only macOS."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import time

out = Path(sys.argv[1])
def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

for platform in ('win32', 'linux'):
    for arch in ('arm64', 'x64'):
        name = f'{platform}-{arch}.json'
        subprocess.run(['gh', 'release', 'download', 'v0.3.32', '-p', name, '-D', out], check=True)
        old = json.loads((out/name).read_text())
        if '/download/v0.3.32/' not in old['url']:
            raise ValueError(name)

stamp = int(time.time() * 1000)
for arch in ('arm64', 'x64'):
    name = f'KStudio-0.3.33-darwin-{arch}.zip'
    feed = dict(version=os.environ['GITHUB_SHA'], productVersion='1.150.0',
                studioVersion='0.3.33', release=3, timestamp=stamp,
                url='https://github.com/kense-labs/kstudio/releases/download/v0.3.33/'+name,
                sha256hash=digest(out/name), prerelease=False)
    (out/f'darwin-{arch}.json').write_text(json.dumps(feed, indent=2)+'\n')
(out/'SHA256SUMS').write_text(''.join(f'{digest(path)}  {path.name}\n' for path in sorted(out.iterdir())))
