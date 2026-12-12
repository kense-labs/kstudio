import { expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { runtimeFiles } from './shipped-files';

test('the offline Material theme ships every referenced SVG, K variant and license notice', () => {
    const root = resolve(import.meta.dir, '../extensions');
    const dir = join(root, 'material-icon-theme');
    const files = new Set([...runtimeFiles(dir), ...runtimeFiles(join(root, 'klang'))]);
    const manifest = JSON.parse(readFileSync(join(dir, 'package.json'), 'utf8'));
    expect(manifest.main ?? manifest.browser).toBeUndefined();
    expect(files.has(join(dir, 'NOTICE.txt'))).toBeTrue();
    const [theme] = manifest.contributes.iconThemes;
    expect(theme.id).toBe('material-icon-theme');
    const settings = JSON.parse(readFileSync(resolve(import.meta.dir, '../../native/crates/config/port-settings.json'), 'utf8'));
    expect(settings['workbench.iconTheme'].default).toBe(theme.id);
    const path = resolve(dir, theme.path);
    expect(files.has(path)).toBeTrue();
    const icons = JSON.parse(readFileSync(path, 'utf8'));
    const definitions = Object.values(icons.iconDefinitions) as {iconPath:string}[];
    expect(definitions).toHaveLength(1263);
    for (const {iconPath} of definitions) {
        const svg = resolve(path, '..', iconPath);
        expect(files.has(svg), svg).toBeTrue();
        expect(readFileSync(svg,'utf8')).not.toMatch(/<script\b|<foreignObject\b|\bhref=["'](?:https?:|file:|javascript:)/i);
    }
    for (const section of [icons, icons.light, icons.highContrast]) {
        for (const key of ['fileExtensions','fileNames','languageIds','folderNames','folderNamesExpanded','rootFolderNames','rootFolderNamesExpanded']) {
            for (const id of Object.values(section[key] || {}) as string[]) {
                expect(icons.iconDefinitions[id], id).toBeDefined();
            }
        }
    }
});
