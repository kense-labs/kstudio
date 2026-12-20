// Run from the KStudio checkout root, before committing a release.
import { readFileSync, writeFileSync } from 'node:fs';

const manifest = Bun.TOML.parse(readFileSync(process.argv[2], 'utf8')) as {
    workspace?: { package?: { version?: string } };
};
const next = manifest.workspace?.package?.version;
const path = 'port/product.json';
const product = JSON.parse(readFileSync(path, 'utf8'));
const current = product.studioVersion;
const stable = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;
if (!next || !stable.test(next) || !stable.test(current) || !Number.isSafeInteger(product.release + 1)) {
    throw new Error('Expected stable KCode and KStudio versions and an integer release counter');
}
if (Bun.semver.order(next, current) < 0) {
    throw new Error(`Refusing to downgrade KStudio from ${current} to ${next}`);
}
if (next !== current) {
    product.studioVersion = next;
    product.release++;
    writeFileSync(path, JSON.stringify(product, null, '\t') + '\n');
}
console.log(`KStudio ${next} matches KCode (release ${product.release})`);
