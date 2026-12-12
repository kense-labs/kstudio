import { expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

const root = join(import.meta.dir, '../../native/crates/app/src');

// Check direct literals only. Errors returned by the file system and messages
// from extension authors are opaque and must not be looked up as English keys.
function untranslatedCalls(source: string) {
	const calls = /(?:\bnotify_(?:warning|error)\(|\b(?:prompt_notification|Notification::new)\(\s*[^,]+,)\s*&?\s*(?:format!\(\s*)?"((?:\\.|[^"\\])*)"/g;
	const results: string[] = [];
	for (const [, text] of source.matchAll(calls)) {
		// Disregard field names, formatting specifiers and setting identifiers.
		if (/[a-z] [a-z]/i.test(text.replaceAll(/\{[^}]*\}/g, ''))) {
			results.push(text);
		}
	}
	return results;
}

test('native notifications localize before interpolating user data', () => {
	expect(untranslatedCalls('self.notify_error(format!("Unable to open {name}"));')).toEqual(['Unable to open {name}']);
	expect(untranslatedCalls('self.notify_error(crate::nls::ui("Unable to open"));')).toEqual([]);
	const findings: string[] = [];
	for (const path of new Bun.Glob('**/*.rs').scanSync({ cwd: root })) {
		if (path.endsWith('tests.rs') || path.includes('/tests/')) {
			continue;
		}
		const source = readFileSync(join(root, path), 'utf8').split(/#\[cfg\(test\)\]\s*mod tests\s*\{/)[0];
		for (const text of untranslatedCalls(source)) {
			findings.push(path + ' ' + text);
		}
	}
	expect(findings).toEqual([]);
});
