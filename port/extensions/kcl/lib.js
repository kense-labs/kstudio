'use strict';

// Pure-JS KCL (Kense Configuration Language) parser, validator, schema-driven IntelliSense,
// hover provider, outline symbol extractor, and formatter.

const BLOCK_SCHEMAS = {
	package: {
		doc: 'Package metadata block in `k.kcl` (name, version, license, description).',
		snippet: 'package {\n    name = "${1:my-package}"\n    version = "${2:0.1.0}"\n    license = "${3:Apache-2.0}"\n}',
		attrs: {
			name: { type: 'string', doc: 'Unique package identifier.' },
			version: { type: 'string', doc: 'Semantic version string (e.g. `"0.1.0"`).' },
			license: { type: 'string', doc: 'SPDX license identifier (e.g. `"Apache-2.0"`, `"MIT"`).' },
			description: { type: 'string', doc: 'Short human-readable package summary.' },
			edition: { type: 'string', doc: 'K language edition for this package.' },
			authors: { type: 'list<string>', doc: 'List of package authors.' },
		},
	},
	workspace: {
		doc: 'Workspace manifest block listing member packages in `k.kcl`.',
		snippet: 'workspace {\n    members = [\n        "${1:packages/app}",\n    ]\n}',
		attrs: {
			members: { type: 'list<string>', doc: 'Relative paths to workspace member directories.' },
			exclude: { type: 'list<string>', doc: 'Relative paths excluded from workspace discovery.' },
		},
	},
	dependencies: {
		doc: 'Runtime package dependencies for this K project.',
		snippet: 'dependencies {\n    $0\n}',
		attrs: {},
	},
	dev_dependencies: {
		doc: 'Development and test-only package dependencies.',
		snippet: 'dev_dependencies {\n    $0\n}',
		attrs: {},
	},
	build: {
		doc: 'Build target configuration (entry file, output directory, backend).',
		snippet: 'build {\n    entry = "${1:main.k}"\n    output = "${2:build}"\n}',
		attrs: {
			entry: { type: 'string', doc: 'Entry `.k` source file path.' },
			output: { type: 'string', doc: 'Build output directory or artifact path.' },
			target: { type: 'string', doc: 'Target triple or platform (`native`, `wasi`, `c`).' },
			backend: { type: 'string', doc: 'Codegen backend (`c`, `native`, `jit`).', values: ['"c"', '"native"', '"jit"'] },
			flags: { type: 'list<string>', doc: 'Extra compiler flags forwarded to `k build`.' },
		},
	},
	test: {
		doc: 'Test suite configuration block.',
		snippet: 'test {\n    directory = "${1:tests}"\n}',
		attrs: {
			directory: { type: 'string', doc: 'Directory containing `.k` test files.' },
			entry: { type: 'string', doc: 'Optional single test entry file.' },
			timeout: { type: 'number', doc: 'Test timeout in seconds.' },
		},
	},
	verification: {
		doc: 'Formal verification / model checking configuration block.',
		snippet: 'verification {\n    directory = "${1:verification}"\n}',
		attrs: {
			directory: { type: 'string', doc: 'Directory containing TLA+/SMT verification specs.' },
			entry: { type: 'string', doc: 'Verification entry spec file.' },
			timeout: { type: 'number', doc: 'Verification timeout in seconds.' },
		},
	},
	server: {
		doc: 'Daemon server network & supervision settings (`kpm.kcl`).',
		snippet: 'server {\n    host = "${1:127.0.0.1}"\n    port = ${2:10086}\n}',
		attrs: {
			host: { type: 'string', doc: 'Bind address (e.g. `"127.0.0.1"`).' },
			port: { type: 'number', doc: 'Listening TCP port (`0` for ephemeral).' },
			token: { type: 'string', doc: 'Optional shared authentication token.' },
			shutdown_timeout: { type: 'number', doc: 'Graceful shutdown wait in seconds.' },
			flapping_window: { type: 'number', doc: 'Window in seconds for flapping detection.' },
			flapping_threshold: { type: 'number', doc: 'Restart count threshold within `flapping_window`.' },
		},
	},
	storage: {
		doc: 'Persistent directory configuration (`kpm.kcl`).',
		snippet: 'storage {\n    log_dir = "${1:logs}"\n}',
		attrs: {
			log_dir: { type: 'string', doc: 'Directory for supervised process logs.' },
			data_dir: { type: 'string', doc: 'Directory for runtime state data.' },
		},
	},
	program: {
		doc: 'Supervised program definition (`program "<name>" { ... }` in `kpm.kcl`).',
		snippet: 'program "${1:app}" {\n    command = "${2:/bin/sh}"\n    args = [${3}]\n    autostart = true\n}',
		attrs: {
			command: { type: 'string', doc: 'Executable path or command to launch.' },
			args: { type: 'list<string>', doc: 'Command-line arguments passed to the program.' },
			cwd: { type: 'string', doc: 'Working directory for the process.' },
			env: { type: 'string | object', doc: 'Environment variables for the process.' },
			autostart: { type: 'boolean', doc: 'Start automatically when the daemon boots.', values: ['true', 'false'] },
			autorestart: { type: 'string | boolean', doc: 'Restart policy: `"unexpected"`, `"always"`, or `"never"`.', values: ['"unexpected"', '"always"', '"never"'] },
			exitcodes: { type: 'list<number>', doc: 'Expected clean exit codes (default `[0]`).' },
			startsecs: { type: 'number', doc: 'Seconds the process must stay up to be considered running.' },
			stopsecs: { type: 'number', doc: 'Seconds to wait after SIGTERM before SIGKILL.' },
			numprocs: { type: 'number', doc: 'Number of worker instances to supervise.' },
			group: { type: 'string', doc: 'Logical process group name.' },
			depends_on: { type: 'list<string>', doc: 'Program names that must start before this program.' },
			priority: { type: 'number', doc: 'Startup ordering priority (lower starts first).' },
		},
	},
	service: {
		doc: 'KBoot dev topology service (`service "<name>" { ... }` in `kboot.dev.kcl`).',
		snippet: 'service "${1:api}" {\n    entry = "${2:main.k}"\n    host = "127.0.0.1"\n    port = ${3:8080}\n}',
		attrs: {
			entry: { type: 'string', doc: 'K service entry file (e.g. `"main.k"`).' },
			cmd: { type: 'string', doc: 'Shell command for non-K services (e.g. frontend dev server).' },
			cwd: { type: 'string', doc: 'Service working directory relative to workspace root.' },
			host: { type: 'string', doc: 'Service listen host.' },
			port: { type: 'number', doc: 'Service listen port.' },
			numprocs: { type: 'number', doc: 'Number of service replicas.' },
			depends: { type: 'string', doc: 'Upstream service name this service depends on.' },
			env: { type: 'string', doc: 'Environment string (e.g. `"DATABASE_PATH=.kboot/dev.db"`).' },
		},
	},
	event_hook: {
		doc: 'Daemon lifecycle event hook (`kpm.kcl`).',
		snippet: 'event_hook "${1:notify}" {\n    command = "${2}"\n}',
		attrs: {
			command: { type: 'string', doc: 'Hook executable invoked on daemon events.' },
			args: { type: 'list<string>', doc: 'Arguments passed to the hook executable.' },
			events: { type: 'list<string>', doc: 'Event names subscribed by this hook.' },
		},
	},
};

const BUILTIN_FUNCTIONS = {
	env: {
		detail: 'env(name: string) -> string',
		doc: 'Reads an environment variable by name at KCL evaluation time.',
		snippet: 'env("${1:VAR_NAME}")',
	},
	concat: {
		detail: 'concat(...parts: string) -> string',
		doc: 'Concatenates string values into a single string.',
		snippet: 'concat("${1:a}", "${2:b}")',
	},
};

function tokenize(text) {
	const tokens = [];
	const diagnostics = [];
	let i = 0;
	let line = 0;
	let col = 0;
	const n = text.length;

	const advance = () => {
		const ch = text[i++];
		if (ch === '\n') {
			line++;
			col = 0;
		} else {
			col++;
		}
		return ch;
	};

	while (i < n) {
		const ch = text[i];
		if (ch === ' ' || ch === '\t' || ch === '\r' || ch === '\n') {
			advance();
			continue;
		}
		// Line comments: # or //
		if (ch === '#' || (ch === '/' && text[i + 1] === '/')) {
			while (i < n && text[i] !== '\n') advance();
			continue;
		}
		// Block comments: /* ... */
		if (ch === '/' && text[i + 1] === '*') {
			const startLine = line, startCol = col, startOffset = i;
			advance();
			advance();
			let closed = false;
			while (i < n) {
				if (text[i] === '*' && text[i + 1] === '/') {
					advance();
					advance();
					closed = true;
					break;
				}
				advance();
			}
			if (!closed) {
				diagnostics.push({
					severity: 'error',
					message: 'Unterminated block comment',
					startLine, startCol, endLine: line, endCol: col, startOffset, endOffset: i,
				});
			}
			continue;
		}
		const startLine = line, startCol = col, startOffset = i;
		if (ch === '"' || ch === "'") {
			const quote = advance();
			let val = '';
			let closed = false;
			while (i < n) {
				const c = text[i];
				if (c === '\n') break;
				if (c === '\\') {
					advance();
					if (i < n) val += advance();
					continue;
				}
				if (c === quote) {
					advance();
					closed = true;
					break;
				}
				val += advance();
			}
			if (!closed) {
				diagnostics.push({
					severity: 'error',
					message: 'Unterminated string literal',
					startLine, startCol, endLine: line, endCol: col, startOffset, endOffset: i,
				});
			}
			tokens.push({ type: 'string', value: val, raw: text.slice(startOffset, i), startLine, startCol, endLine: line, endCol: col, startOffset, endOffset: i });
			continue;
		}
		if ('{}[]()=,'.includes(ch)) {
			advance();
			tokens.push({ type: ch, value: ch, startLine, startCol, endLine: line, endCol: col, startOffset, endOffset: i });
			continue;
		}
		if ((ch >= '0' && ch <= '9') || (ch === '-' && text[i + 1] >= '0' && text[i + 1] <= '9')) {
			let raw = advance();
			while (i < n && /[0-9a-fA-FxX._eE+-]/.test(text[i])) raw += advance();
			tokens.push({ type: 'number', value: raw, startLine, startCol, endLine: line, endCol: col, startOffset, endOffset: i });
			continue;
		}
		if (/[A-Za-z_]/.test(ch)) {
			let raw = advance();
			while (i < n && /[A-Za-z0-9_.-]/.test(text[i])) raw += advance();
			tokens.push({ type: 'ident', value: raw, startLine, startCol, endLine: line, endCol: col, startOffset, endOffset: i });
			continue;
		}
		// Unexpected character
		const bad = advance();
		diagnostics.push({
			severity: 'error',
			message: `Unexpected character '${bad}'`,
			startLine, startCol, endLine: line, endCol: col, startOffset, endOffset: i,
		});
	}
	return { tokens, diagnostics };
}

function parseKcl(text) {
	const { tokens, diagnostics } = tokenize(text);
	const blocks = [];
	const topAttrs = [];
	let idx = 0;

	function skipValue() {
		if (idx >= tokens.length) return false;
		const t = tokens[idx];
		if (t.type === 'string' || t.type === 'number') {
			idx++;
			return true;
		}
		if (t.type === 'ident') {
			idx++;
			if (idx < tokens.length && tokens[idx].type === '(') {
				const open = tokens[idx++];
				let depth = 1;
				while (idx < tokens.length && depth > 0) {
					if (tokens[idx].type === '(') depth++;
					else if (tokens[idx].type === ')') depth--;
					idx++;
				}
				if (depth > 0) {
					diagnostics.push({
						severity: 'error',
						message: `Unclosed '(' in call to '${t.value}'`,
						startLine: open.startLine, startCol: open.startCol, endLine: open.endLine, endCol: open.endCol,
					});
				}
			}
			return true;
		}
		if (t.type === '[') {
			const open = tokens[idx++];
			while (idx < tokens.length && tokens[idx].type !== ']') {
				if (tokens[idx].type === ',') {
					idx++;
					continue;
				}
				if (!skipValue()) {
					idx++;
				}
			}
			if (idx < tokens.length && tokens[idx].type === ']') {
				idx++;
			} else {
				diagnostics.push({
					severity: 'error',
					message: "Unclosed '[' list literal",
					startLine: open.startLine, startCol: open.startCol, endLine: open.endLine, endCol: open.endCol,
				});
			}
			return true;
		}
		if (t.type === '{') {
			const open = tokens[idx++];
			parseBody([], [], open);
			return true;
		}
		return false;
	}

	function parseBody(childBlocks, childAttrs, openBrace) {
		const seenKeys = new Map();
		while (idx < tokens.length) {
			const t = tokens[idx];
			if (t.type === '}') {
				if (!openBrace) {
					diagnostics.push({
						severity: 'error',
						message: "Unexpected '}' without matching '{'",
						startLine: t.startLine, startCol: t.startCol, endLine: t.endLine, endCol: t.endCol,
					});
					idx++;
					continue;
				}
				const close = tokens[idx++];
				return close;
			}
			if (t.type === ',') {
				idx++;
				continue;
			}
			if (t.type !== 'ident' && t.type !== 'string') {
				diagnostics.push({
					severity: 'error',
					message: `Expected attribute or block name, found '${t.value}'`,
					startLine: t.startLine, startCol: t.startCol, endLine: t.endLine, endCol: t.endCol,
				});
				idx++;
				continue;
			}
			const nameTok = tokens[idx++];
			if (idx < tokens.length && tokens[idx].type === '=') {
				idx++; // consume '='
				const valStart = tokens[idx];
				const ok = skipValue();
				const valEnd = tokens[Math.max(idx - 1, 0)] || nameTok;
				if (!ok) {
					diagnostics.push({
						severity: 'error',
						message: `Missing value for attribute '${nameTok.value}'`,
						startLine: nameTok.startLine, startCol: nameTok.startCol, endLine: nameTok.endLine, endCol: nameTok.endCol,
					});
				}
				if (seenKeys.has(nameTok.value)) {
					diagnostics.push({
						severity: 'warning',
						message: `Duplicate key '${nameTok.value}' in the same block`,
						startLine: nameTok.startLine, startCol: nameTok.startCol, endLine: nameTok.endLine, endCol: nameTok.endCol,
					});
				} else {
					seenKeys.set(nameTok.value, true);
				}
				childAttrs.push({
					name: nameTok.value,
					valuePreview: valStart ? (valStart.raw || valStart.value) : '',
					startLine: nameTok.startLine,
					startCol: nameTok.startCol,
					endLine: valEnd.endLine,
					endCol: valEnd.endCol,
					selEndLine: nameTok.endLine,
					selEndCol: nameTok.endCol,
				});
				continue;
			}
			// Block: ident [string ...] { ... }
			const labels = [];
			while (idx < tokens.length && tokens[idx].type === 'string') {
				labels.push(tokens[idx++].value);
			}
			if (idx < tokens.length && tokens[idx].type === '{') {
				const open = tokens[idx++];
				const subBlocks = [];
				const subAttrs = [];
				const close = parseBody(subBlocks, subAttrs, open);
				const endTok = close || tokens[tokens.length - 1] || open;
				childBlocks.push({
					name: nameTok.value,
					labels,
					startLine: nameTok.startLine,
					startCol: nameTok.startCol,
					endLine: endTok.endLine,
					endCol: endTok.endCol,
					selEndLine: nameTok.endLine,
					selEndCol: nameTok.endCol,
					bodyStartOffset: open.endOffset,
					bodyEndOffset: close ? close.startOffset : text.length,
					blocks: subBlocks,
					attrs: subAttrs,
				});
				continue;
			}
			diagnostics.push({
				severity: 'error',
				message: `Expected '=' or '{' after '${nameTok.value}'`,
				startLine: nameTok.startLine, startCol: nameTok.startCol, endLine: nameTok.endLine, endCol: nameTok.endCol,
			});
		}
		if (openBrace) {
			diagnostics.push({
				severity: 'error',
				message: "Unclosed '{' block",
				startLine: openBrace.startLine, startCol: openBrace.startCol, endLine: openBrace.endLine, endCol: openBrace.endCol,
			});
		}
		return null;
	}

	parseBody(blocks, topAttrs, null);
	return { blocks, attrs: topAttrs, diagnostics };
}

function enclosingBlock(parsed, line, col) {
	let current = null;
	function visit(list) {
		for (const blk of list) {
			const afterStart = line > blk.startLine || (line === blk.startLine && col >= blk.startCol);
			const beforeEnd = line < blk.endLine || (line === blk.endLine && col <= blk.endCol);
			if (afterStart && beforeEnd) {
				current = blk;
				visit(blk.blocks);
			}
		}
	}
	visit(parsed.blocks);
	return current;
}

function completionsAt(text, line, character) {
	const parsed = parseKcl(text);
	const lines = text.split(/\r?\n/);
	const lineText = lines[line] || '';
	const prefix = lineText.slice(0, character);
	const block = enclosingBlock(parsed, line, character);

	// Value position after '='
	const assignMatch = /([A-Za-z_][A-Za-z0-9_.-]*)\s*=\s*([^=]*)$/.exec(prefix);
	if (assignMatch) {
		const key = assignMatch[1];
		const items = [];
		const schema = block && BLOCK_SCHEMAS[block.name]?.attrs?.[key];
		if (schema?.values) {
			for (const v of schema.values) {
				items.push({ label: v, kind: 'Value', detail: `${key} value`, insertText: v });
			}
		}
		if (key === 'depends' || key === 'depends_on') {
			for (const blk of parsed.blocks) {
				if ((blk.name === 'service' || blk.name === 'program') && blk.labels[0]) {
					const label = `"${blk.labels[0]}"`;
					items.push({ label, kind: 'Reference', detail: `${blk.name} "${blk.labels[0]}"`, insertText: label });
				}
			}
		}
		for (const [fn, info] of Object.entries(BUILTIN_FUNCTIONS)) {
			items.push({ label: fn, kind: 'Function', detail: info.detail, doc: info.doc, insertText: info.snippet, isSnippet: true });
		}
		for (const kw of ['true', 'false', 'null']) {
			if (!items.some(item => item.label === kw)) {
				items.push({ label: kw, kind: 'Keyword', detail: 'KCL literal', insertText: kw });
			}
		}
		return items;
	}

	// Inside a block: suggest schema attributes
	if (block) {
		const schema = BLOCK_SCHEMAS[block.name];
		const existing = new Set(block.attrs.map(a => a.name));
		const items = [];
		if (schema) {
			for (const [attr, info] of Object.entries(schema.attrs)) {
				if (existing.has(attr)) continue;
				const defaultVal = info.type === 'number' ? '${1:0}' : info.type === 'boolean' ? '${1:true}' : info.type.startsWith('list') ? '[$1]' : '"$1"';
				items.push({
					label: attr,
					kind: 'Property',
					detail: info.type,
					doc: info.doc,
					insertText: `${attr} = ${defaultVal}`,
					isSnippet: true,
				});
			}
		}
		return items;
	}

	// Top-level: suggest known KCL blocks
	return Object.entries(BLOCK_SCHEMAS).map(([name, info]) => ({
		label: name,
		kind: 'Struct',
		detail: 'KCL block',
		doc: info.doc,
		insertText: info.snippet,
		isSnippet: true,
	}));
}

function wordAt(lineText, character) {
	let start = character;
	let end = character;
	while (start > 0 && /[A-Za-z0-9_.-]/.test(lineText[start - 1])) start--;
	while (end < lineText.length && /[A-Za-z0-9_.-]/.test(lineText[end])) end++;
	return { word: lineText.slice(start, end), start, end };
}

function hoverAt(text, line, character) {
	const lines = text.split(/\r?\n/);
	const lineText = lines[line] || '';
	const { word } = wordAt(lineText, character);
	if (!word) return null;

	if (BUILTIN_FUNCTIONS[word]) {
		const fn = BUILTIN_FUNCTIONS[word];
		return `\`${fn.detail}\`\n\n${fn.doc}`;
	}
	const parsed = parseKcl(text);
	const block = enclosingBlock(parsed, line, character);
	if (block && BLOCK_SCHEMAS[block.name]?.attrs?.[word]) {
		const attr = BLOCK_SCHEMAS[block.name].attrs[word];
		return `\`${block.name}.${word}: ${attr.type}\`\n\n${attr.doc}`;
	}
	if (BLOCK_SCHEMAS[word]) {
		return `\`block ${word}\`\n\n${BLOCK_SCHEMAS[word].doc}`;
	}
	return null;
}

function formatKcl(text, indentSize = 4) {
	const pad = ' '.repeat(indentSize);
	let depth = 0;
	const out = [];
	for (const rawLine of text.split(/\r?\n/)) {
		const trimmed = rawLine.trim();
		if (!trimmed) {
			out.push('');
			continue;
		}
		if (trimmed.startsWith('}') || trimmed.startsWith(']')) {
			depth = Math.max(0, depth - 1);
		}
		out.push(pad.repeat(depth) + trimmed);
		// Count net brace/bracket delta outside strings and comments
		let inStr = null;
		let opens = 0;
		let closes = 0;
		for (let i = 0; i < trimmed.length; i++) {
			const c = trimmed[i];
			if (inStr) {
				if (c === '\\') { i++; continue; }
				if (c === inStr) inStr = null;
				continue;
			}
			if (c === '#' || (c === '/' && trimmed[i + 1] === '/')) break;
			if (c === '"' || c === "'") { inStr = c; continue; }
			if (c === '{' || c === '[') opens++;
			else if (c === '}' || c === ']') closes++;
		}
		const adjustedCloses = (trimmed.startsWith('}') || trimmed.startsWith(']')) ? closes - 1 : closes;
		depth = Math.max(0, depth + opens - adjustedCloses);
	}
	return out.join('\n');
}

module.exports = { BLOCK_SCHEMAS, BUILTIN_FUNCTIONS, parseKcl, completionsAt, hoverAt, formatKcl };
