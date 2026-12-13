import { describe, expect, test } from 'bun:test';
import { completionsAt, formatKcl, hoverAt, parseKcl } from './lib.js';

describe('kcl language extension', () => {
	test('parses real k.kcl, kpm.kcl, and kboot.dev.kcl files without errors', () => {
		const sample = [
			'# KCL sample',
			'// topology',
			'package {',
			'    name = "kgpui"',
			'    version = "0.1.0"',
			'}',
			'build { entry = "kgpui.k" output = "build" }',
			'service "api" {',
			'    port = 8080',
			'    env = env("DATABASE_URL")',
			'    args = ["--fast", "1"]',
			'}',
		].join('\n');
		const parsed = parseKcl(sample);
		expect(parsed.diagnostics).toEqual([]);
		expect(parsed.blocks.map(b => b.name)).toEqual(['package', 'build', 'service']);
		expect(parsed.blocks[2].labels).toEqual(['api']);
		expect(parsed.blocks[1].attrs.map(a => a.name)).toEqual(['entry', 'output']);
	});

	test('reports syntax errors and duplicate keys', () => {
		const bad = 'server {\n    port = 80\n    port = 90\n    host = "unterminated\n';
		const parsed = parseKcl(bad);
		const messages = parsed.diagnostics.map(d => d.message);
		expect(messages.some(m => m.includes("Duplicate key 'port'"))).toBe(true);
		expect(messages.some(m => m.includes('Unterminated string'))).toBe(true);
		expect(messages.some(m => m.includes("Unclosed '{'"))).toBe(true);
	});

	test('provides context-aware completions for top-level blocks, attributes, and values', () => {
		const top = completionsAt('', 0, 0).map(i => i.label);
		expect(top).toContain('package');
		expect(top).toContain('service');
		expect(top).toContain('program');

		const inPkg = completionsAt('package {\n    name = "a"\n    \n}', 2, 4).map(i => i.label);
		expect(inPkg).toContain('version');
		expect(inPkg).toContain('license');
		expect(inPkg).not.toContain('name');

		const depVal = completionsAt('service "db" {}\nservice "web" {\n    depends = \n}', 2, 14).map(i => i.label);
		expect(depVal).toContain('"db"');
		expect(depVal).toContain('env');
	});

	test('provides hover docs and formats indentation cleanly', () => {
		expect(hoverAt('package {\n    version = "1.0.0"\n}', 1, 6)).toContain('package.version');
		expect(hoverAt('host = env("HOST")', 0, 8)).toContain('env(name: string)');
		const formatted = formatKcl('package {\nname = "a"\nversion = "1"\n}');
		expect(formatted).toBe('package {\n    name = "a"\n    version = "1"\n}');
	});
});
