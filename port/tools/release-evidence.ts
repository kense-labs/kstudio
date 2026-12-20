// Inventory of an extracted macOS app. Cargo lock entries include build and other-platform dependencies.
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync, lstatSync, readdirSync, realpathSync } from 'node:fs';
import { basename, join, relative, resolve, sep } from 'node:path';

export function hasNotaryCredentials(env: Record<string, string | undefined>) {
    return Boolean(
        env.NOTARY_PROFILE ||
        (env.ASC_KEY_PATH && env.ASC_KEY_ID && env.ASC_ISSUER_ID) ||
        (env.APPLE_ID && env.APPLE_TEAM_ID && env.APPLE_APP_PASSWORD),
    );
}

export function distributionMode(product: { updateUrl: string }, identity: string, env: Record<string, string | undefined>) {
    const local = env.LOCAL_CANDIDATE === '1';
    const fixture = env.UPDATE_FIXTURE === '1';
    if (local && (fixture || identity !== '-' || env.NOTARIZE === '1')) throw new Error('Local packages require ad-hoc signing without notarization.');
    if (local) return 'local';
    if (fixture) {
        if (!/^http:\/\/127\.0\.0\.1:\d+$/.test(product.updateUrl) || env.NOTARIZE === '1') throw new Error('Update fixtures require a loopback feed without notarization.');
        return 'fixture';
    }
    if (product.updateUrl !== 'https://github.com/kense-labs/kstudio/releases' || env.PRODUCT) throw new Error('Unexpected distribution product or update feed.');
    if (!identity.startsWith('Developer ID Application: ') || env.NOTARIZE !== '1' || !hasNotaryCredentials(env)) {
        throw new Error('Distribution requires Developer ID, NOTARIZE=1 and notarytool credentials (NOTARY_PROFILE, ASC_KEY_PATH/ASC_KEY_ID/ASC_ISSUER_ID, or APPLE_ID/APPLE_TEAM_ID/APPLE_APP_PASSWORD). For offline testing use LOCAL_CANDIDATE=1.');
    }
    return 'distribution';
}

function sha(file: string) {
    return createHash('sha256').update(readFileSync(file)).digest('hex');
}

function json(file: string) {
    return JSON.parse(readFileSync(file, 'utf8'));
}

export function inventory(bundle: string, archive: string, editorLock: string) {
    const root = realpathSync(bundle);
    const app = join(root, 'Contents/Resources/app');
    const product = json(join(app, 'product.json'));
    const components: Record<string, unknown>[] = [];
    const files: string[] = [];
    const keys = new Set<string>();
    function visit(dir: string) {
        for (const name of readdirSync(dir).sort()) {
            const file = join(dir, name);
            const info = lstatSync(file);
            if (info.isSymbolicLink()) {
                if (!realpathSync(file).startsWith(root + sep)) throw new Error('External package link: ' + relative(root, file));
            } else if (info.isDirectory()) {
                visit(file);
            } else if (info.isFile()) {
                const path = relative(root, file);
                files.push(path);
                if (name !== 'package.json') continue;
                const extension = /^extensions\/[^/]+\/package\.json$/.test(relative(app, file));
                if (!extension && !/\/node_modules\/(?:@[^/]+\/)?[^/]+\/package\.json$/.test(path)) continue;
                const data = json(file);
                if (!data.name || !data.version) continue;
                const id = extension ? (data.publisher || 'unknown') + '.' + data.name : data.name;
                keys.add(id.toLowerCase());
                components.push({ type: 'library', name: id, version: String(data.version), 'bom-ref': path,
                    properties: [{ name:'kstudio:origin', value:extension ? 'bundled-extension' : 'packaged-npm' }] });
            } else throw new Error('Unexpected package entry: ' + name);
        }
    }
    visit(root);
    for (const id of ['kense-labs.idea-keymap','kense-labs.klang-language','kstudio.kotlin','kstudio.zig','kstudio.elixir']) {
        if (!keys.has(id)) throw new Error('Missing extension ' + id);
    }
    for (const suffix of ['cs','de','es','fr','it','ja','ko','pl','pt-br','ru','tr','zh-hans','zh-hant']) {
        if (!keys.has('ms-ceintl.vscode-language-pack-' + suffix)) throw new Error('Missing language pack ' + suffix);
    }
    for (const name of ['kstudio', 'bun']) {
        const path = 'Contents/MacOS/' + name;
        if (!files.includes(path) || !(lstatSync(join(root, path)).mode & 0o111)) throw new Error('Missing executable ' + name);
        components.push({ type:'application', name, 'bom-ref':path, hashes:[{ alg:'SHA-256', content:sha(join(root, path)) }] });
    }
    for (const [group, lock] of [['editor', editorLock]]) {
        const packages = Bun.TOML.parse(readFileSync(lock, 'utf8')).package as { name:string; version:string; checksum?:string }[];
        for (const [index, pkg] of packages.entries()) {
            components.push({ type:'library', name:pkg.name, version:pkg.version, 'bom-ref':group + '/cargo/' + index,
                scope:'optional', properties:[{ name:'kstudio:origin', value:group + '-cargo-lock' }],
                ...(pkg.checksum ? { hashes:[{ alg:'SHA-256', content:pkg.checksum }] } : {}) });
        }
    }
    const archiveHash = sha(archive);
    const sbom = archive + '.cdx.json';
    const data = { bomFormat:'CycloneDX', specVersion:'1.5', version:1,
        metadata:{ component:{ type:'application', name:'KStudio', version:product.studioVersion ?? product.version,
            hashes:[{ alg:'SHA-256', content:archiveHash }], properties:[
                { name:'kstudio:base-commit', value:product.commit }, { name:'kstudio:release', value:String(product.release) },
                { name:'kstudio:editor-lock-sha256', value:sha(editorLock) },
                { name:'kstudio:coverage', value:'Packaged manifests and executables plus Cargo lock inventory. Includes non-runtime crates. Nested compiled dependencies may be absent.' }
            ] } }, components };
    writeFileSync(sbom, JSON.stringify(data, null, 2) + '\n');
    writeFileSync(archive + '.sha256', archiveHash + '  ' + basename(archive) + '\n' + sha(sbom) + '  ' + basename(sbom) + '\n');
    console.log('Inventory:', files.length, 'files,', components.length, 'component entries');
}

if (import.meta.main) {
    const [bundle, archive] = process.argv.slice(2);
    if (!bundle || !archive) throw new Error('Expected the extracted app and its archive');
    inventory(resolve(bundle), resolve(archive), join(import.meta.dir, '../../native/Cargo.lock'));
}
