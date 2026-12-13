import { expect, test } from 'bun:test';
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { distributionMode, inventory } from './release-evidence.ts';

const product = { updateUrl:'https://github.com/kense-labs/kstudio/releases' };
const identity = 'Developer ID Application: Test';
const release = { NOTARIZE:'1', NOTARY_PROFILE:'test' };

test('local packaging never selects a distribution or notarization path', () => {
    expect(distributionMode(product, '-', { LOCAL_CANDIDATE:'1' })).toBe('local');
    expect(() => distributionMode(product, '-', {})).toThrow();
    expect(() => distributionMode(product, identity, { LOCAL_CANDIDATE:'1', ...release })).toThrow();
    expect(() => distributionMode(product, identity, { NOTARIZE:'1' })).toThrow();
    expect(() => distributionMode(product, identity, { ...release, PRODUCT:'{}' })).toThrow();
    expect(distributionMode(product, identity, release)).toBe('distribution');
    expect(distributionMode(product, identity, { NOTARIZE:'1', ASC_KEY_PATH:'/tmp/k.p8', ASC_KEY_ID:'KEY1', ASC_ISSUER_ID:'ISSUER1' })).toBe('distribution');
    expect(() => distributionMode(product, identity, { NOTARIZE:'1', ASC_KEY_PATH:'/tmp/k.p8', ASC_KEY_ID:'KEY1' })).toThrow();
});

test('update fixtures can write loopback feeds only', () => {
    const env = { UPDATE_FIXTURE:'1' };
    expect(distributionMode({ updateUrl:'http://127.0.0.1:47321' }, '-', env)).toBe('fixture');
    for (const updateUrl of [product.updateUrl, 'http://127.0.0.1:1@example.invalid', 'https://example.invalid']) {
        expect(() => distributionMode({updateUrl}, '-', env)).toThrow();
    }
});

test('the inventory rejects an incomplete payload, escaped links and missing helpers', () => {
    const tmp = mkdtempSync(join(tmpdir(), 'kstudio-bom-'));
    try {
        const bundle = join(tmp, 'KStudio.app'), app = join(bundle, 'Contents/Resources/app');
        const bin = join(bundle, 'Contents/MacOS'), archive = join(tmp, 'test.zip');
        const lock = join(tmp, 'Cargo.lock');
        mkdirSync(app, {recursive:true});
        mkdirSync(bin, {recursive:true});
        writeFileSync(join(app,'product.json'), JSON.stringify({version:'1.0.0',commit:'test',release:1}));
        writeFileSync(lock, '[[package]]\nname="test"\nversion="1"\n');
        writeFileSync(archive,'test');
        const generate = () => inventory(bundle, archive, lock);
        expect(generate).toThrow(/Missing extension/);
        const locales = ['cs','de','es','fr','it','ja','ko','pl','pt-br','ru','tr','zh-hans','zh-hant'];
        for (const id of ['kense-labs.idea-keymap','kense-labs.klang-language','kstudio.kotlin','kstudio.elixir','kstudio.zig',
            ...locales.map(s => 'ms-ceintl.vscode-language-pack-' + s)]) {
            const dir = join(app,'extensions',id);
            mkdirSync(dir, {recursive:true});
            const [publisher,name] = id.split('.');
            writeFileSync(join(dir,'package.json'), JSON.stringify({publisher,name,version:'1.0.0'}));
        }
        for (const name of ['kstudio','bun']) writeFileSync(join(bin,name),name,{mode:0o755});
        chmodSync(join(bin,'bun'),0o644);
        expect(generate).toThrow(/Missing executable bun/);
        chmodSync(join(bin,'bun'),0o755);
        generate();
        const bom = JSON.parse(readFileSync(archive+'.cdx.json','utf8'));
        expect(bom.components.length).toBe(locales.length + 5 + 2 + 1);
        expect(bom.metadata.component.hashes[0].content).toEqual(new Bun.CryptoHasher('sha256').update('test').digest('hex'));
        if (process.platform !== 'win32') {
            symlinkSync(archive,join(bin,'outside'));
            expect(generate).toThrow(/External package link/);
        }
    } finally { rmSync(tmp, {recursive:true, force:true}); }
});

test('a corrupted cached VSIX is rejected before extraction and preserves the prior installation', () => {
    const root = mkdtempSync(join(tmpdir(), 'kstudio-vsix-'));
    try {
        const id = 'ms-vscode.js-debug-companion', version = '1.1.3';
        const target = join(root, 'extensions');
        mkdirSync(join(target,'.downloads'), {recursive:true});
        mkdirSync(join(target,id));
        writeFileSync(join(root,'product.json'), JSON.stringify({builtInExtensions:[{name:id,version}]}));
        writeFileSync(join(target,'.downloads',id+'-'+version+'.vsix'), 'invalid');
        writeFileSync(join(target,id,'package.json'), JSON.stringify({version}));
        const result = Bun.spawnSync(['bash', join(import.meta.dir, 'fetch-builtin-extensions'), target, 'darwin-arm64'],
            {env:{...process.env,VSCODE_SRC:root}});
        expect(result.exitCode).toBe(1);
        expect(result.stderr.toString()).toContain('SHA-256 mismatch');
        expect(JSON.parse(readFileSync(join(target,id,'package.json'),'utf8'))).toEqual({version});
    } finally { rmSync(root, {recursive:true, force:true}); }
});

test('loopback archive staging uses the fourth version number, rejects damaged bytes and starts no updater', () => {
    const scratch = mkdtempSync(join(tmpdir(), 'kstudio-feed-'));
    try {
        const platform = 'darwin-' + (process.arch === 'arm64' ? 'arm64' : 'x64');
        for (const [name,tag] of [['N1','v1.148.0.3'],['P','v1.149.0.3-insider'],['foreign','foreign'],['adhoc','adhoc']]) {
            const dir = join(scratch,'packages',name);
            mkdirSync(dir, {recursive:true});
            writeFileSync(join(dir,'test.zip'),'fixture bytes');
            const file = platform + (name === 'P' ? '-prerelease' : '') + '.json';
            writeFileSync(join(dir,file), JSON.stringify({
                productVersion:name === 'P' ? '1.149.0-insider' : '1.148.0', release:3,
                url:'http://127.0.0.1:47321/download/' + tag + '/test.zip',
                sha256hash:new Bun.CryptoHasher('sha256').update('fixture bytes').digest('hex')
            }));
        }
        // ONLY=package with SKIP_PACKAGE=1 exercises only file staging, never signing or UI.
        const stage = () => Bun.spawnSync(['bun', join(import.meta.dir, 'update-check')], {
            env:{ ...process.env, SCRATCH:scratch, ONLY:'package', SKIP_PACKAGE:'1',
                IDENTITY:'Developer ID Application: Fixture', FOREIGN_IDENTITY:'Fixture' }
        });
        expect(stage().exitCode).toBe(0);
        expect(readFileSync(join(scratch,'feed/download/v1.149.0.3-insider/test.zip'),'utf8')).toBe('fixture bytes');
        writeFileSync(join(scratch,'packages/N1/test.zip'),'damaged');
        const result = stage();
        expect(result.exitCode).not.toBe(0);
        expect(result.stderr.toString()).toContain('archive and update feed disagree');
    } finally { rmSync(scratch, {recursive:true,force:true}); }
});
