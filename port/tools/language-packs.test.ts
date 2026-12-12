import { expect, test } from 'bun:test';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { runtimeFiles, shippedBuiltins } from './shipped-files.ts';

test('shipped display packs have complete offline translation files and no executable entry point', () => {
    const found: string[] = [];
    for (const dir of shippedBuiltins(join(import.meta.dir, '../extensions'))) {
        const manifest = JSON.parse(readFileSync(join(dir, 'package.json'), 'utf8'));
        for (const pack of manifest.contributes?.localizations ?? []) {
            found.push(pack.languageId);
            expect(manifest.main ?? manifest.browser).toBeUndefined();
            expect(existsSync(join(dir, 'LICENSE.md'))).toBeTrue();
            const files = new Set(runtimeFiles(dir));
            const ids = new Set<string>();
            for (const { id, path } of pack.translations) {
                const file = join(dir, path);
                expect(files.has(file)).toBeTrue();
                expect(ids.has(id)).toBeFalse();
                ids.add(id);
                expect(JSON.parse(readFileSync(file, 'utf8')).contents).toBeObject();
            }
            expect(ids.has('vscode')).toBeTrue();
        }
    }
    expect(found.sort()).toEqual(['cs','de','es','fr','it','ja','ko','pl','pt-br','ru','tr','zh-cn','zh-tw']);
});

test('K command titles and debug labels ship with each display pack', () => {
    const dir = join(import.meta.dir, '../extensions/klang');
    const files = new Set(runtimeFiles(dir));
    const text = readFileSync(join(dir, 'package.json'), 'utf8');
    const keys = [...new Set([...text.matchAll(/"%([^%"]+)%"/g)].map(match => match[1]))].sort();
    expect(keys.length).toBeGreaterThanOrEqual(8);
    const locales = Object.keys(JSON.parse(readFileSync(join(import.meta.dir, '../../native/crates/app/src/nls/settings.json'), 'utf8')));
    for (const locale of ['', ...locales]) {
        const file = join(dir, 'package.nls' + (locale ? '.' + locale : '') + '.json');
        expect(files.has(file)).toBeTrue();
        const messages = JSON.parse(readFileSync(file, 'utf8'));
        expect(Object.keys(messages).sort()).toEqual(keys);
        for (const key of keys) expect(messages[key].trim()).not.toBe('');
    }
});
