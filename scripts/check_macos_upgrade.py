"""Run each previous production ShipIt helper against disposable application copies."""
import hashlib
import json
from pathlib import Path
import plistlib
import subprocess
import tempfile
import sys

from run_isolated import ROOT, isolated_env


def run(*args, **kwargs):
    return subprocess.run(args, check=True, timeout=240, **kwargs)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def verify(old, new, arch, cpu):
    feed = json.loads((new / f'darwin-{arch}.json').read_text())
    name = f'KStudio-0.3.35-darwin-{arch}.zip'
    assert (feed['productVersion'], feed['release']) == ('1.150.0', 5)
    assert feed['studioVersion'] == '0.3.35' and feed['prerelease'] is False
    assert feed['url'] == 'https://github.com/kense-labs/kstudio/releases/download/v0.3.35/' + name
    assert feed['sha256hash'] == sha(new / name)
    with tempfile.TemporaryDirectory(prefix='KStudio update ') as folder:
        temp = Path(folder)
        env = isolated_env(temp)
        installed = temp/'KStudio.app'
        extracted = temp/'extracted'
        old_zip = old/f'KStudio-0.3.32-darwin-{arch}.zip'
        assert sha(old_zip) == {
            'arm64': '4c52b119f2b3986fbecac0574cb062892e381b1e046106b1845b81c98d1e1bd1',
            'x64': 'bd06263c6a0b77df361746c4e7a5f60e66d6964b6362d2b6bc76b081de3fa451'
        }[arch]
        run('ditto','-x','-k',old_zip,temp)
        run('ditto','-x','-k',new/name,extracted)
        candidate = extracted/'KStudio.app'
        assert list(extracted.iterdir()) == [candidate]
        tar = temp/'archive'
        tar.mkdir()
        run('tar','-xzf',new/f'KStudio-K-v0.3.35-darwin-{arch}.tar.gz','-C',tar)
        for path in (candidate, tar/'KStudio.app'):
            run('diff','-qr',sys.argv[1],path)
            run('codesign','--verify','--deep','--strict',path)
            run('xcrun','stapler','validate',path)
        for bundle, version in ((installed,'0.3.32'),(candidate,'0.3.35')):
            info = plistlib.loads((bundle/'Contents/Info.plist').read_bytes())
            assert info['CFBundleShortVersionString'] == version
            assert info['CFBundleIdentifier'] == 'com.kense.kstudio'
            run('codesign','--verify','--deep','--strict',bundle)
        run('spctl','--assess','--type','execute','-vv',candidate)
        expected = sha(candidate/'Contents/MacOS/KStudio')
        helper = installed/'Contents/MacOS/kstudio'
        original = sha(helper)
        with subprocess.Popen(['/usr/bin/true']) as stopped:
            stopped.wait()
            pid = str(stopped.pid)
        user_file = temp/'kstudio'/'saved.txt'
        user_file.write_text('编辑器数据保留')
        invalid = temp/'Invalid.app'
        run('ditto',candidate,invalid)
        with (invalid/'Contents/MacOS/KStudio').open('ab') as binary:
            binary.write(b'INVALID')
        def apply(bundle):
            return subprocess.run([helper,'--apply-update',pid,bundle,installed],
                                  cwd=temp, env=env, timeout=90)
        assert apply(invalid).returncode != 0 and sha(helper) == original
        apply(candidate).check_returncode()
        exe = installed/'Contents/MacOS/KStudio'
        assert sha(exe) == expected and user_file.read_text() == '编辑器数据保留'
        result = run('arch','-'+cpu,exe,'--version',capture_output=True,text=True,env=env)
        assert result.stdout.strip() == 'KStudio 0.3.35', result
        run('arch','-'+cpu,exe,'--smoke',temp/'screens',cwd=temp,env=env)
        assert len(list((temp/'screens').glob('*.png'))) >= 36
        print('PASS',arch,'0.3.32 rejected a modified bundle, installed 0.3.35 and rendered 36 screens')


if __name__ == '__main__':
    release = ROOT/'build/release'
    for arch,cpu in [('arm64','arm64'),('x64','x86_64')]:
        verify(release/'previous',release/'verified',arch,cpu)
