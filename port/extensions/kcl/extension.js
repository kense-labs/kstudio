'use strict';

const vscode = require('vscode');
const { parseKcl, completionsAt, hoverAt, formatKcl } = require('./lib');

const SELECTOR = [
	{ language: 'kcl', scheme: 'file' },
	{ language: 'kcl', scheme: 'untitled' },
];

function activate(context) {
	const diagnostics = vscode.languages.createDiagnosticCollection('kcl');

	function updateDiagnostics(doc) {
		if (!doc || doc.languageId !== 'kcl') return;
		const parsed = parseKcl(doc.getText());
		const items = parsed.diagnostics.map(item => {
			const range = new vscode.Range(item.startLine, item.startCol, item.endLine, Math.max(item.endCol, item.startCol + 1));
			const severity = item.severity === 'warning' ? vscode.DiagnosticSeverity.Warning : vscode.DiagnosticSeverity.Error;
			const diag = new vscode.Diagnostic(range, item.message, severity);
			diag.source = 'KCL';
			return diag;
		});
		diagnostics.set(doc.uri, items);
	}

	function toSymbols(parsed) {
		const blockToSym = blk => {
			const label = blk.labels.length ? `${blk.name} ${blk.labels.map(l => `"${l}"`).join(' ')}` : blk.name;
			const range = new vscode.Range(blk.startLine, blk.startCol, blk.endLine, blk.endCol);
			const sel = new vscode.Range(blk.startLine, blk.startCol, blk.selEndLine, blk.selEndCol);
			const sym = new vscode.DocumentSymbol(label, 'block', vscode.SymbolKind.Struct, range, sel);
			sym.children = [
				...blk.blocks.map(blockToSym),
				...blk.attrs.map(attr => new vscode.DocumentSymbol(
					attr.name,
					attr.valuePreview,
					vscode.SymbolKind.Property,
					new vscode.Range(attr.startLine, attr.startCol, attr.endLine, attr.endCol),
					new vscode.Range(attr.startLine, attr.startCol, attr.selEndLine, attr.selEndCol)
				)),
			];
			return sym;
		};
		return [
			...parsed.blocks.map(blockToSym),
			...parsed.attrs.map(attr => new vscode.DocumentSymbol(
				attr.name,
				attr.valuePreview,
				vscode.SymbolKind.Property,
				new vscode.Range(attr.startLine, attr.startCol, attr.endLine, attr.endCol),
				new vscode.Range(attr.startLine, attr.startCol, attr.selEndLine, attr.selEndCol)
			)),
		];
	}

	context.subscriptions.push(
		diagnostics,
		vscode.languages.registerCompletionItemProvider(
			SELECTOR,
			{
				provideCompletionItems(document, position) {
					return completionsAt(document.getText(), position.line, position.character).map(entry => {
						const item = new vscode.CompletionItem(entry.label, vscode.CompletionItemKind[entry.kind] ?? vscode.CompletionItemKind.Property);
						if (entry.detail) item.detail = entry.detail;
						if (entry.doc) item.documentation = new vscode.MarkdownString(entry.doc);
						item.insertText = entry.isSnippet ? new vscode.SnippetString(entry.insertText) : entry.insertText;
						return item;
					});
				},
			},
			'=', ' ', '"', '_', '.'
		),
		vscode.languages.registerHoverProvider(SELECTOR, {
			provideHover(document, position) {
				const md = hoverAt(document.getText(), position.line, position.character);
				return md ? new vscode.Hover(new vscode.MarkdownString(md)) : undefined;
			},
		}),
		vscode.languages.registerDocumentSymbolProvider(SELECTOR, {
			provideDocumentSymbols(document) {
				return toSymbols(parseKcl(document.getText()));
			},
		}),
		vscode.languages.registerDocumentFormattingEditProvider(SELECTOR, {
			provideDocumentFormattingEdits(document, options) {
				const formatted = formatKcl(document.getText(), options?.tabSize || 4);
				const last = document.lineCount - 1;
				const fullRange = new vscode.Range(0, 0, last, document.lineAt(last).text.length);
				return [vscode.TextEdit.replace(fullRange, formatted)];
			},
		}),
		vscode.workspace.onDidOpenTextDocument(updateDiagnostics),
		vscode.workspace.onDidChangeTextDocument(event => updateDiagnostics(event.document)),
		vscode.workspace.onDidCloseTextDocument(doc => diagnostics.delete(doc.uri))
	);

	for (const doc of vscode.workspace.textDocuments) {
		updateDiagnostics(doc);
	}
}

module.exports = { activate };
