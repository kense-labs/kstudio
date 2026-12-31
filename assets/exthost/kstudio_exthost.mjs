// KStudio On-Demand VS Code Extension Host v2 (Bun / Node.js)
// Full-duplex JSON-RPC 2.0 over stdio supporting heavy Open VSX extensions:
//   - Formatters (Prettier), Linters/LSP-client extensions (ESLint, Pyright, rust-analyzer)
//   - GitLens (inline editor decorations, TreeViews, built-in `vscode.git` API shim)
//   - Webview extensions (`createWebviewPanel`, `registerWebviewViewProvider`, `postMessage`)
//   - Testing extensions (`tests.createTestController`, test runs & results)
//   - Tasks, Diagnostics, Hover, Completions, Definitions, CodeActions, FileSystemWatchers.

import fs from "node:fs";
import path from "node:path";
import { createHash, randomUUID } from "node:crypto";
import cp from "node:child_process";
import Module from "node:module";
import readline from "node:readline";
import { fileURLToPath, pathToFileURL } from "node:url";

const workspaceRoot = process.argv[2] || process.cwd();
const workspaceRoots = (process.env.KSTUDIO_WORKSPACE_FOLDERS || workspaceRoot).split(";").map((v) => v.trim()).filter(Boolean).map((v) => path.resolve(v));
const workspaceTrusted = process.argv[3] === "--trusted-workspace";
const profileRoot = process.argv[4];
// A previously activated extension may change cwd. Pin the workspace before loading code.
const workspaceKey = createHash("sha256").update(fs.realpathSync(workspaceRoot)).digest("hex");
const DEBUG = process.env.KSTUDIO_EXTHOST_DEBUG === "1";
// Interactive extension APIs are fail-closed until the IDE advertises a
// bidirectional interaction surface. The IDE enables this with
// KSTUDIO_EXTENSION_INTERACTION=ui and answers `window/interaction/request`
// notifications through `interaction/respond`.
const INTERACTION_MODE = process.env.KSTUDIO_EXTENSION_INTERACTION === "ui" ? "ui" : "cancel";
function dbg(...args) { if (DEBUG) try { process.stderr.write("[exthost] " + args.map((a) => (typeof a === "string" ? a : JSON.stringify(a))).join(" ") + "\n"); } catch {} }
process.on("unhandledRejection", (e) => dbg("unhandledRejection:", e && e.stack ? e.stack : String(e)));
process.on("uncaughtException", (e) => dbg("uncaughtException:", e && e.stack ? e.stack : String(e)));

function send(obj) {
  try {
    process.stdout.write(JSON.stringify(obj) + "\n");
  } catch {}
}
function notify(method, params) {
  send({ jsonrpc: "2.0", method, params });
}

// Extension console output must stay on the structured host channel. Writing
// directly to stdout would corrupt the JSON-RPC stream consumed by K.
const extensionLoggerChannelId = 0;
let extensionLoggerChannelCreated = false;
function emitExtensionLog(level, args) {
  if (!extensionLoggerChannelCreated) {
    extensionLoggerChannelCreated = true;
    notify("output/create", { id: extensionLoggerChannelId, name: "Extension Host" });
  }
  const text = args.map((v) => typeof v === "string" ? v : (() => { try { return JSON.stringify(v); } catch { return String(v); } })()).join(" ");
  notify("output/append", { id: extensionLoggerChannelId, name: "Extension Host", kind: level, text: text.slice(0, 4096) });
}
const hostConsole = globalThis.console;
globalThis.console = Object.create(hostConsole);
for (const level of ["log", "info", "warn", "error", "debug"]) {
  globalThis.console[level] = (...args) => emitExtensionLog(level, args);
}

let nextInteractionId = 1;
const pendingInteractions = new Map();
let nextClipboardRequestId = 1;
const pendingClipboardReads = new Map();
let nextExternalOpenRequestId = 1;
const pendingExternalOpens = new Map();

function requestClipboardRead() {
  const id = nextClipboardRequestId++;
  notify("clipboard/read", { id });
  return new Promise((resolve) => pendingClipboardReads.set(id, resolve));
}

function requestClipboardWrite(text) {
  const id = nextClipboardRequestId++;
  notify("clipboard/write", { id, text: String(text || "").slice(0, 65536) });
  return Promise.resolve();
}

function requestExternalOpen(uri) {
  const id = nextExternalOpenRequestId++;
  notify("url/open", { id, url: String(uri || "") });
  return new Promise((resolve) => pendingExternalOpens.set(id, resolve));
}

function interactionItems(items) {
  if (!Array.isArray(items)) return [];
  return items.slice(0, 128).map((item) => {
    if (typeof item === "string") return { label: item };
    if (!item || typeof item !== "object") return { label: String(item ?? "") };
    return {
      label: String(item.label ?? "").slice(0, 256),
      description: String(item.description ?? "").slice(0, 256),
      detail: String(item.detail ?? "").slice(0, 256),
      picked: !!item.picked,
    };
  });
}

function interactionCancelled(kind, id, title = "") {
  notify("window/showMessage", {
    level: "warn", message: String(title || ""), interactionCancelled: true,
  });
  notify("window/interaction/cancelled", {
    id, kind, title: String(title || "").slice(0, 256),
    reason: "unavailable",
  });
}

function requestInteraction(kind, payload = {}) {
  const id = nextInteractionId++;
  const request = {
    id,
    kind,
    title: String(payload.title || "").slice(0, 256),
    prompt: String(payload.prompt || "").slice(0, 512),
    value: String(payload.value || "").slice(0, 4096),
    placeHolder: String(payload.placeHolder || "").slice(0, 512),
    items: interactionItems(payload.items),
    buttons: interactionItems(payload.buttons),
    canSelectMany: !!payload.canSelectMany,
    modal: !!payload.modal,
  };
  notify("window/interaction/request", request);
  if (INTERACTION_MODE !== "ui") {
    interactionCancelled(kind, id, request.title || request.prompt);
    return Promise.resolve(undefined);
  }
  return new Promise((resolve) => {
    const timer = setTimeout(() => {
      if (!pendingInteractions.has(id)) return;
      pendingInteractions.delete(id);
      interactionCancelled(kind, id, request.title || request.prompt);
      resolve(undefined);
    }, 30000);
    pendingInteractions.set(id, { kind, request, resolve, timer });
  });
}

function resolveInteraction(params = {}) {
  const id = Number(params.id);
  if (!Number.isSafeInteger(id)) return false;
  const pending = pendingInteractions.get(id);
  if (!pending) return false;
  pendingInteractions.delete(id);
  clearTimeout(pending.timer);
  if (params.cancelled || params.accepted === false) {
    interactionCancelled(pending.kind, id, pending.request.title || pending.request.prompt);
    pending.resolve(undefined);
    return true;
  }
  let value = params.value;
  if (pending.kind === "quickPick") {
    const index = Number(params.index);
    if (value === undefined && Number.isInteger(index) && index >= 0 && index < pending.request.items.length) {
      value = pending.request.items[index];
    }
    if (pending.request.canSelectMany && Array.isArray(params.values)) {
      value = params.values.slice(0, 128).map((v) => typeof v === "object" ? v : { label: String(v) });
    }
  }
  if (pending.kind === "openDialog" || pending.kind === "saveDialog") {
    if (Array.isArray(params.paths)) value = params.paths.slice(0, 128).map((v) => Uri.file(String(v)));
    else if (value !== undefined && value !== null) value = Uri.file(String(value));
  }
  pending.resolve(value === undefined || value === null ? undefined : value);
  return true;
}

// --- Core VS Code Types ---
class Disposable {
  constructor(fn) { this._fn = fn; this._disposed = false; }
  dispose() { if (!this._disposed) { this._disposed = true; if (this._fn) try { this._fn(); } catch {} } }
  static from(...items) { return new Disposable(() => { for (const x of items) if (x && x.dispose) x.dispose(); }); }
}

class EventEmitter {
  constructor() {
    this._listeners = [];
    this.event = (listener, thisArg, disposables) => {
      const entry = { fn: thisArg ? listener.bind(thisArg) : listener };
      this._listeners.push(entry);
      const d = new Disposable(() => {
        const i = this._listeners.indexOf(entry);
        if (i >= 0) this._listeners.splice(i, 1);
      });
      if (Array.isArray(disposables)) disposables.push(d);
      return d;
    };
  }
  fire(data) {
    for (const l of [...this._listeners]) {
      try { l.fn(data); } catch {}
    }
  }
  dispose() { this._listeners = []; }
}

class Uri {
  constructor(scheme, authority, p, query = "", fragment = "") {
    this.scheme = scheme || "file";
    this.authority = authority || "";
    this.path = p || "";
    this.query = query || "";
    this.fragment = fragment || "";
  }
  get fsPath() { return this.path; }
  with(change) {
    return new Uri(
      change.scheme !== undefined ? change.scheme : this.scheme,
      change.authority !== undefined ? change.authority : this.authority,
      change.path !== undefined ? change.path : this.path,
      change.query !== undefined ? change.query : this.query,
      change.fragment !== undefined ? change.fragment : this.fragment
    );
  }
  toString() {
    if (this.scheme === "file") return pathToFileURL(this.path || "/").href;
    const auth = this.authority ? `//${this.authority}` : "";
    const q = this.query ? `?${this.query}` : "";
    const f = this.fragment ? `#${this.fragment}` : "";
    return `${this.scheme}:${auth}${this.path}${q}${f}`;
  }
  toJSON() { return { $mid: 1, scheme: this.scheme, authority: this.authority, path: this.path, query: this.query, fragment: this.fragment, fsPath: this.fsPath, external: this.toString() }; }
  static file(p) { return new Uri("file", "", path.resolve(String(p || ""))); }
  static parse(s) {
    const str = String(s || "");
    if (str.startsWith("file://")) {
      try { return Uri.file(fileURLToPath(str)); } catch { return Uri.file(str.slice(7)); }
    }
    const m = /^([a-zA-Z][a-zA-Z0-9+.-]*):(?:\/\/([^/?#]*))?([^?#]*)(?:\?([^#]*))?(?:#(.*))?$/.exec(str);
    if (m) return new Uri(m[1], m[2] || "", m[3] || "", m[4] || "", m[5] || "");
    return Uri.file(str);
  }
  static joinPath(base, ...segs) { return base.with({ path: path.posix.join(base.path, ...segs) }); }
  static from(c) { return new Uri(c.scheme, c.authority, c.path, c.query, c.fragment); }
}

class Position {
  constructor(line = 0, character = 0) { this.line = Math.max(0, line | 0); this.character = Math.max(0, character | 0); }
  isBefore(o) { return this.line < o.line || (this.line === o.line && this.character < o.character); }
  isBeforeOrEqual(o) { return this.isBefore(o) || this.isEqual(o); }
  isAfter(o) { return !this.isBeforeOrEqual(o); }
  isAfterOrEqual(o) { return !this.isBefore(o); }
  isEqual(o) { return !!o && this.line === o.line && this.character === o.character; }
  compareTo(o) { return this.isBefore(o) ? -1 : this.isAfter(o) ? 1 : 0; }
  translate(dl = 0, dc = 0) {
    if (typeof dl === "object") return new Position(this.line + (dl.lineDelta || 0), this.character + (dl.characterDelta || 0));
    return new Position(this.line + dl, this.character + dc);
  }
  with(line = this.line, character = this.character) {
    if (typeof line === "object") return new Position(line.line ?? this.line, line.character ?? this.character);
    return new Position(line, character);
  }
}

class Range {
  constructor(a, b, c, d) {
    if (typeof a === "number") { this.start = new Position(a, b); this.end = new Position(c, d); }
    else { this.start = a || new Position(0, 0); this.end = b || this.start; }
    if (this.end.isBefore(this.start)) { const t = this.start; this.start = this.end; this.end = t; }
  }
  get isEmpty() { return this.start.isEqual(this.end); }
  get isSingleLine() { return this.start.line === this.end.line; }
  contains(p) {
    if (p instanceof Range) return this.contains(p.start) && this.contains(p.end);
    return !p.isBefore(this.start) && !p.isAfter(this.end);
  }
  isEqual(o) { return !!o && this.start.isEqual(o.start) && this.end.isEqual(o.end); }
  intersection(o) {
    const s = this.start.isAfter(o.start) ? this.start : o.start;
    const e = this.end.isBefore(o.end) ? this.end : o.end;
    return s.isAfter(e) ? undefined : new Range(s, e);
  }
  union(o) { return new Range(this.start.isBefore(o.start) ? this.start : o.start, this.end.isAfter(o.end) ? this.end : o.end); }
  with(start = this.start, end = this.end) { return new Range(start, end); }
}

class Selection extends Range {
  constructor(a, b, c, d) {
    if (typeof a === "number") { super(a, b, c, d); this.anchor = new Position(a, b); this.active = new Position(c, d); }
    else { super(a, b); this.anchor = a || new Position(0, 0); this.active = b || this.anchor; }
  }
  get isReversed() { return this.active.isBefore(this.anchor); }
}

class TextEdit {
  constructor(range, newText) { this.range = range; this.newText = newText; }
  static replace(range, newText) { return new TextEdit(range, newText); }
  static insert(pos, newText) { return new TextEdit(new Range(pos, pos), newText); }
  static delete(range) { return new TextEdit(range, ""); }
}

class WorkspaceEdit {
  constructor() { this._edits = new Map(); }
  _arr(uri) { const k = uri.toString(); if (!this._edits.has(k)) this._edits.set(k, { uri, edits: [] }); return this._edits.get(k).edits; }
  replace(uri, range, newText) { this._arr(uri).push(TextEdit.replace(range, newText)); }
  insert(uri, pos, newText) { this._arr(uri).push(TextEdit.insert(pos, newText)); }
  delete(uri, range) { this._arr(uri).push(TextEdit.delete(range)); }
  set(uri, edits) { this._edits.set(uri.toString(), { uri, edits: [...edits] }); }
  get(uri) { return (this._edits.get(uri.toString()) || {}).edits || []; }
  has(uri) { return this._edits.has(uri.toString()); }
  entries() { return [...this._edits.values()].map((v) => [v.uri, v.edits]); }
  get size() { return this._edits.size; }
}

class CancellationError extends Error { constructor() { super("Canceled"); this.name = "Canceled"; } }
class CancellationTokenSource {
  constructor() {
    this._emitter = new EventEmitter();
    this.token = { isCancellationRequested: false, onCancellationRequested: this._emitter.event };
  }
  cancel() { if (!this.token.isCancellationRequested) { this.token.isCancellationRequested = true; this._emitter.fire(); } }
  dispose() { this._emitter.dispose(); }
}

class ThemeColor { constructor(id) { this.id = id; } }
class ThemeIcon { constructor(id, color) { this.id = id; this.color = color; } }
ThemeIcon.File = new ThemeIcon("file");
ThemeIcon.Folder = new ThemeIcon("folder");

class MarkdownString {
  constructor(v = "", supportThemeIcons = false) { this.value = v; this.isTrusted = false; this.supportThemeIcons = supportThemeIcons; this.supportHtml = false; }
  appendText(v) { this.value += v; return this; }
  appendMarkdown(v) { this.value += v; return this; }
  appendCodeblock(v, lang = "") { this.value += `\n\`\`\`${lang}\n${v}\n\`\`\`\n`; return this; }
}

class CodeActionKind {
  constructor(v) { this.value = v; }
  append(part) { return new CodeActionKind(this.value ? `${this.value}.${part}` : part); }
  intersects(other) { return this.contains(other) || other.contains(this); }
  contains(other) { return !!other && (this.value === other.value || other.value.startsWith(`${this.value}.`)); }
}
CodeActionKind.Empty = new CodeActionKind("");
CodeActionKind.QuickFix = new CodeActionKind("quickfix");
CodeActionKind.Refactor = new CodeActionKind("refactor");
CodeActionKind.RefactorExtract = new CodeActionKind("refactor.extract");
CodeActionKind.RefactorInline = new CodeActionKind("refactor.inline");
CodeActionKind.RefactorRewrite = new CodeActionKind("refactor.rewrite");
CodeActionKind.Source = new CodeActionKind("source");
CodeActionKind.SourceOrganizeImports = new CodeActionKind("source.organizeImports");
CodeActionKind.SourceFixAll = new CodeActionKind("source.fixAll");

class CodeAction { constructor(title, kind) { this.title = title; this.kind = kind; } }
class CodeLens { constructor(range, command) { this.range = range; this.command = command; this.isResolved = !!command; } }
class DocumentLink { constructor(range, target) { this.range = range; this.target = target; } }
class SnippetString { constructor(v = "") { this.value = v; } appendText(s) { this.value += s; return this; } appendPlaceholder(s) { this.value += s; return this; } }
class TreeItem { constructor(label, collapsibleState = 0) { if (label instanceof Uri) { this.resourceUri = label; this.label = path.basename(label.fsPath); } else { this.label = label; } this.collapsibleState = collapsibleState; } }
class CompletionItem { constructor(label, kind) { this.label = label; this.kind = kind; } }
class CompletionList { constructor(items = [], isIncomplete = false) { this.items = items; this.isIncomplete = isIncomplete; } }
class Hover { constructor(contents, range) { this.contents = Array.isArray(contents) ? contents : [contents]; this.range = range; } }
class SignatureHelp { constructor() { this.signatures = []; this.activeSignature = 0; this.activeParameter = 0; } }
class SignatureInformation { constructor(label, documentation) { this.label = label; this.documentation = documentation; this.parameters = []; } }
class ParameterInformation { constructor(label, documentation) { this.label = label; this.documentation = documentation; } }
class Diagnostic { constructor(range, message, severity = 0) { this.range = range; this.message = message; this.severity = severity; } }
class DiagnosticRelatedInformation { constructor(location, message) { this.location = location; this.message = message; } }
class Location { constructor(uri, range) { this.uri = uri; this.range = range instanceof Range ? range : new Range(range, range); } }
class RelativePattern { constructor(base, pattern) { this.base = typeof base === "string" ? base : base.uri?.fsPath || base.fsPath || workspaceRoot; this.baseUri = Uri.file(this.base); this.pattern = pattern; } }
class DocumentSymbol { constructor(name, detail, kind, range, selectionRange) { this.name = name; this.detail = detail; this.kind = kind; this.range = range; this.selectionRange = selectionRange; this.children = []; } }
class SymbolInformation { constructor(name, kind, containerName, location) { this.name = name; this.kind = kind; this.containerName = containerName; this.location = location; } }
class InlayHint { constructor(position, label, kind) { this.position = position; this.label = label; this.kind = kind; } }
class FoldingRange { constructor(start, end, kind) { this.start = start; this.end = end; this.kind = kind; } }
class SelectionRange { constructor(range, parent) { this.range = range; this.parent = parent; } }
class SemanticTokensLegend { constructor(tokenTypes = [], tokenModifiers = []) { this.tokenTypes = tokenTypes; this.tokenModifiers = tokenModifiers; } }
class SemanticTokens { constructor(data, resultId) { this.data = data; this.resultId = resultId; } }
class SemanticTokensBuilder { constructor(legend) { this._legend = legend; this._data = []; } push() {} build(id) { return new SemanticTokens(new Uint32Array(this._data), id); } }
class CallHierarchyItem { constructor(kind, name, detail, uri, range, selectionRange) { Object.assign(this, { kind, name, detail, uri, range, selectionRange }); } }
class TypeHierarchyItem { constructor(kind, name, detail, uri, range, selectionRange) { Object.assign(this, { kind, name, detail, uri, range, selectionRange }); } }
class FileDecoration { constructor(badge, tooltip, color) { this.badge = badge; this.tooltip = tooltip; this.color = color; } }
class ShellExecution { constructor(cmd, args, options) { this.commandLine = typeof cmd === "string" && !args ? cmd : undefined; this.command = cmd; this.args = args || []; this.options = options; } }
class ProcessExecution { constructor(process, args, options) { this.process = process; this.args = args || []; this.options = options; } }
class CustomExecution { constructor(cb) { this.callback = cb; } }
class Task { constructor(def, scope, name, source, exec, problemMatchers) { Object.assign(this, { definition: def, scope, name, source, execution: exec, problemMatchers: problemMatchers || [] }); } }
class TestMessage { constructor(message) { this.message = message; } static diff(message, expected, actual) { const m = new TestMessage(message); m.expectedOutput = expected; m.actualOutput = actual; return m; } }
class TestTag { constructor(id) { this.id = id; } }
class TestRunRequest { constructor(include, exclude, profile, continuous = false) { Object.assign(this, { include, exclude, profile, continuous }); } }
class TabInputText { constructor(uri) { this.uri = uri; } }
class TabInputTextDiff { constructor(original, modified) { this.original = original; this.modified = modified; } }
class TabInputWebview { constructor(viewType) { this.viewType = viewType; } }
class FileSystemError extends Error {
  constructor(msg, code) { super(msg instanceof Uri ? msg.toString() : String(msg || code)); this.code = code || "Unknown"; }
  static FileNotFound(m) { return new FileSystemError(m, "FileNotFound"); }
  static FileExists(m) { return new FileSystemError(m, "FileExists"); }
  static FileNotADirectory(m) { return new FileSystemError(m, "FileNotADirectory"); }
  static FileIsADirectory(m) { return new FileSystemError(m, "FileIsADirectory"); }
  static NoPermissions(m) { return new FileSystemError(m, "NoPermissions"); }
  static Unavailable(m) { return new FileSystemError(m, "Unavailable"); }
}

const LanguageStatusSeverity = { Information: 0, Warning: 1, Error: 2 };

// --- Document & Editor Model ---
const openDocuments = new Map(); // fsPath -> TextDocument
const contentProviders = new Map(); // URI scheme -> TextDocumentContentProvider
const decorationTypes = new Map(); // id -> options
let nextDecorationId = 1;
const outputChannels = new Map();
let nextOutputId = 1;
const terminalOpenedEmitter = new EventEmitter();
const terminalClosedEmitter = new EventEmitter();
const activeTerminalEmitter = new EventEmitter();
const terminalShellIntegrationEmitter = new EventEmitter();
const terminalShellExecutionStartEmitter = new EventEmitter();
const terminalShellExecutionEndEmitter = new EventEmitter();
const terminalInstances = new Map();
let nextTerminalId = 1;

function makeTextDocument(filePath, languageId, text, version = 1, customUri = undefined) {
  const abs = path.resolve(filePath || "untitled.txt");
  const lines = String(text || "").split(/\r?\n/);
  const uri = Uri.file(abs);
  const offsets = [0];
  let acc = 0;
  for (let i = 0; i < lines.length; i++) {
    acc += lines[i].length + 1;
    offsets.push(acc);
  }
  return {
    uri: customUri || uri, fileName: customUri ? customUri.toString() : uri.fsPath,
    isUntitled: !!customUri && customUri.scheme === "untitled", languageId: languageId || "plaintext",
    version, isDirty: false, isClosed: false, eol: 1, lineCount: lines.length,
    getText(range) {
      if (!range) return text;
      return text.slice(this.offsetAt(range.start), this.offsetAt(range.end));
    },
    lineAt(lineOrPos) {
      const ln = typeof lineOrPos === "number" ? lineOrPos : lineOrPos.line;
      const cl = Math.max(0, Math.min(lines.length - 1, ln));
      const t = lines[cl];
      return {
        lineNumber: cl, text: t,
        range: new Range(cl, 0, cl, t.length),
        rangeIncludingLineBreak: new Range(cl, 0, cl, t.length),
        firstNonWhitespaceCharacterIndex: t.search(/\S|$/),
        isEmptyOrWhitespace: t.trim().length === 0,
      };
    },
    offsetAt(pos) {
      if (pos.line < 0) return 0;
      if (pos.line >= lines.length) return text.length;
      return Math.min(text.length, (offsets[pos.line] || 0) + Math.min(Math.max(0, pos.character), lines[pos.line].length));
    },
    positionAt(off) {
      let lo = 0, hi = lines.length - 1;
      while (lo < hi) {
        const mid = (lo + hi + 1) >> 1;
        if (offsets[mid] <= off) lo = mid; else hi = mid - 1;
      }
      return new Position(lo, Math.max(0, off - offsets[lo]));
    },
    getWordRangeAtPosition(pos, regex = /[A-Za-z0-9_]+/) {
      const t = lines[Math.max(0, Math.min(lines.length - 1, pos.line))] || "";
      const re = new RegExp(regex.source, regex.flags.includes("g") ? regex.flags : regex.flags + "g");
      let m;
      while ((m = re.exec(t)) !== null) {
        if (pos.character >= m.index && pos.character <= m.index + m[0].length) {
          return new Range(pos.line, m.index, pos.line, m.index + m[0].length);
        }
        if (m[0].length === 0) re.lastIndex++;
      }
      return undefined;
    },
    validateRange(r) { return r; },
    validatePosition(p) { return p; },
    save: async () => true,
  };
}

function makeTextEditor(doc, cursorLine = 0, cursorCol = 0) {
  const sel = new Selection(cursorLine, cursorCol, cursorLine, cursorCol);
  return {
    document: doc,
    selection: sel,
    selections: [sel],
    visibleRanges: [new Range(0, 0, Math.max(0, doc.lineCount - 1), 0)],
    options: { tabSize: 4, insertSpaces: true, cursorStyle: 1, lineNumbers: 1 },
    viewColumn: 1,
    edit: async (cb) => {
      const edits = [];
      cb({
        replace: (r, t) => edits.push(TextEdit.replace(r instanceof Position ? new Range(r, r) : r, t)),
        insert: (p, t) => edits.push(TextEdit.insert(p, t)),
        delete: (r) => edits.push(TextEdit.delete(r)),
      });
      if (edits.length) {
        const updated = applyTextEdits(doc.getText(), edits);
        notify("workspace/applyEdit", { fsPath: doc.fileName, text: updated });
      }
      return true;
    },
    setDecorations(decType, rangesOrOptions) {
      const opts = decorationTypes.get(decType && decType.key) || {};
      const out = [];
      for (const item of rangesOrOptions || []) {
        const r = item instanceof Range ? item : item.range;
        if (!r) continue;
        const ro = item.renderOptions || opts;
        const after = (ro && (ro.after || (ro.light && ro.light.after) || (ro.dark && ro.dark.after)))
          || (opts && (opts.after || (opts.light && opts.light.after) || (opts.dark && opts.dark.after)));
        const before = (ro && (ro.before || (ro.light && ro.light.before) || (ro.dark && ro.dark.before)))
          || (opts && (opts.before || (opts.light && opts.light.before) || (opts.dark && opts.dark.before)));
        const part = (after && after.contentText) ? after : before;
        const text = part && part.contentText ? String(part.contentText) : "";
        const color = (part && typeof part.color === "string" ? part.color : "") || "";
        if (text) out.push({ line: r.start.line, text: text.slice(0, 120), color });
      }
      notify("decorations/set", { key: String(decType?.key || "dec"), fsPath: doc.fileName, items: out.slice(0, 64) });
    },
    revealRange() {},
    show() {},
    hide() {},
  };
}

function applyTextEdits(text, edits) {
  if (!edits || !edits.length) return text;
  const doc = makeTextDocument("tmp", "plaintext", text);
  const spans = edits
    .map((e) => ({ start: doc.offsetAt(e.range.start), end: doc.offsetAt(e.range.end), newText: e.newText }))
    .sort((a, b) => b.start - a.start || b.end - a.end);
  let out = text;
  for (const s of spans) {
    out = out.slice(0, s.start) + s.newText + out.slice(s.end);
  }
  return out;
}

// --- Registries ---
const registeredCommands = new Map();
const formattingProviders = [];
const rangeFormattingProviders = [];
const completionProviders = [];
const hoverProviders = [];
const definitionProviders = [];
const referenceProviders = [];
const codeActionProviders = [];
const signatureProviders = [];
const docSymbolProviders = [];
const inlayHintProviders = [];
const treeProviders = new Map();
const webviewViewProviders = new Map();
const webviewPanels = new Map();
let uriHandler = undefined;
const customEditorProviders = new Map();
const debugConfigurationProviders = new Map();
const scmSources = new Map();
function emitScmUpdate(source) {
  const groups = [...source.groups.values()].map((g) => ({
    id: g.id, label: g.label,
    resources: g.resourceStates.slice(0, 256).map((r) => ({
      uri: r.resourceUri?.toString?.() || String(r.resourceUri || ""),
      decorations: r.decorations || {},
    })),
  }));
  notify("scm/update", { id: source.id, label: source.label, rootUri: source.rootUri?.toString?.() || "", count: source.count, groups });
}
const testControllers = new Map();
const activeExtensions = new Map();
const configStore = new Map();
const configDefaults = new Map();
const configSchemas = new Map();
let userConfig, projectConfig;

function loadConfiguration() {
  if (userConfig) return;
  const open = dir => {
    fs.mkdirSync(dir, { recursive: true });
    return makeMemento(dir);
  };
  const root = path.join(profileRoot, "extensionSettings");
  const user = open(path.join(root, "global"));
  const project = open(path.join(root, workspaceKey));
  userConfig = user;
  projectConfig = project;
  for (const store of [user, project]) {
    for (const key of store.keys()) configStore.set(key, store.get(key));
  }
}

function validConfiguration(value, schema) {
  if (!schema || value === undefined) return true;
  if (schema.enum && !schema.enum.some(item => JSON.stringify(item) === JSON.stringify(value))) return false;
  const actual = value === null ? "null" : Array.isArray(value) ? "array" : typeof value;
  if (schema.type && ![schema.type].flat().some(type =>
    type === actual || (type === "integer" && Number.isInteger(value)))) return false;
  if (actual === "number" && (!Number.isFinite(value) || value < schema.minimum || value > schema.maximum)) return false;
  if (actual === "string" && (value.length < schema.minLength || value.length > schema.maxLength)) return false;
  if (actual === "array" && schema.items && !value.every(v => validConfiguration(v, schema.items))) return false;
  if (actual === "object") {
    if (schema.required?.some(k => !Object.hasOwn(value, k))) return false;
    for (const [k, v] of Object.entries(value)) {
      const known = Object.hasOwn(schema.properties || {}, k);
      if (!known && schema.additionalProperties === false) return false;
      if (known && !validConfiguration(v, schema.properties[k])) return false;
    }
  }
  return true;
}

let nextWebviewId = 1;
// Progress handles are deliberately owned by the host.  This keeps a cancellable
// progress task alive until its promise settles and gives the K side a complete
// start/report/end lifecycle instead of a best-effort status string.
const activeProgress = new Map();
let nextProgressId = 1;

// Extension task providers are kept in the host so a K workbench request can
// discover and execute the same Task objects that an extension sees.  A task
// process is never started until the trusted host receives an explicit
// executeExtensionTask request.  The registry also prevents the K side from
// submitting an arbitrary command that was not returned by a provider.
const taskProviders = new Map();
const extensionTasks = new Map();
const activeTaskRuns = new Map();
let nextTaskProviderId = 1;
let nextTaskRunId = 1;

function taskExecutionDescriptor(execution) {
  if (!execution || typeof execution !== "object") return undefined;
  if (typeof execution.commandLine === "string" && execution.commandLine.length > 0) {
    return { kind: "shell", commandLine: execution.commandLine.slice(0, 8192), cwd: execution.options?.cwd || "" };
  }
  if (typeof execution.command === "string" && execution.command.length > 0) {
    const args = Array.isArray(execution.args) ? execution.args.map((v) => String(v).slice(0, 512)).slice(0, 64) : [];
    return { kind: "process", command: execution.command.slice(0, 1024), args, cwd: execution.options?.cwd || "" };
  }
  return undefined;
}

function taskDescriptor(task, providerType, ordinal) {
  if (!task || typeof task !== "object") return undefined;
  const execution = taskExecutionDescriptor(task.execution);
  if (!execution) return undefined;
  const label = String(task.name || task.label || task.definition?.label || "").slice(0, 128);
  if (!label) return undefined;
  const id = `extension:${String(providerType || "unknown").slice(0, 64)}:${ordinal}:${label}`;
  const descriptor = {
    id,
    label,
    name: label,
    source: String(task.source || providerType || "extension").slice(0, 128),
    type: String(task.definition?.type || providerType || "extension").slice(0, 64),
    definition: task.definition && typeof task.definition === "object" ? task.definition : {},
    execution,
    problemMatchers: Array.isArray(task.problemMatchers) ? task.problemMatchers.slice(0, 32) : [],
  };
  return descriptor;
}

function taskCwd(raw) {
  const requested = String(raw || workspaceRoot);
  const cwd = path.resolve(workspaceRoot, requested);
  const root = path.resolve(workspaceRoot);
  if (cwd !== root && !cwd.startsWith(root + path.sep)) return undefined;
  try { if (!fs.statSync(cwd).isDirectory()) return undefined; } catch { return undefined; }
  return cwd;
}

function taskNotifyStart(id, task) {
  notify("task/start", { id, task });
}

function taskNotifyEnd(id, ok, exitCode, error = "") {
  notify("task/end", { id, ok: !!ok, exitCode: Number.isFinite(exitCode) ? exitCode : -1, error: String(error || "").slice(0, 256) });
}

function startTaskProcess(task) {
  if (!workspaceTrusted) throw new Error("Workspace authorization required");
  const descriptor = task && task.id && extensionTasks.get(task.id) ? extensionTasks.get(task.id) : task;
  const execution = descriptor && descriptor.execution;
  if (!execution || typeof execution !== "object") throw new Error("Task execution is unavailable");
  const cwd = taskCwd(execution.cwd);
  if (!cwd) throw new Error("Task cwd is outside the workspace");
  const runId = nextTaskRunId++;
  let child;
  if (execution.kind === "shell") {
    const shell = process.env.SHELL || (process.platform === "win32" ? process.env.ComSpec || "cmd.exe" : "/bin/sh");
    child = cp.spawn(shell, ["-lc", String(execution.commandLine || "")], { cwd, stdio: ["ignore", "pipe", "pipe"] });
  } else if (execution.kind === "process") {
    const args = Array.isArray(execution.args) ? execution.args : [];
    child = cp.spawn(String(execution.command || ""), args, { cwd, stdio: ["ignore", "pipe", "pipe"] });
  } else {
    throw new Error("Custom task execution is not supported by the K bridge");
  }
  const run = { id: runId, task: descriptor, child, output: "", done: false };
  activeTaskRuns.set(runId, run);
  taskNotifyStart(runId, descriptor);
  notify("task/process/start", { id: runId, pid: child.pid || 0 });
  const appendOutput = (chunk, stream) => {
    const text = String(chunk || "");
    run.output = (run.output + text).slice(-65536);
    notify("task/output", { id: runId, stream, text: text.slice(0, 4096) });
  };
  child.stdout?.on("data", (chunk) => appendOutput(chunk, "stdout"));
  child.stderr?.on("data", (chunk) => appendOutput(chunk, "stderr"));
  child.on("error", (err) => {
    run.done = true;
    taskNotifyEnd(runId, false, -1, err && err.message ? err.message : err);
    activeTaskRuns.delete(runId);
  });
  child.on("exit", (code, signal) => {
    if (run.done) return;
    run.done = true;
    const ok = code === 0;
    notify("task/process/end", { id: runId, exitCode: code === null ? -1 : code, signal: signal || "" });
    taskNotifyEnd(runId, ok, code === null ? -1 : code, signal ? `terminated by ${signal}` : "");
    activeTaskRuns.delete(runId);
  });
  return {
    task: descriptor,
    id: runId,
    processId: Promise.resolve(child.pid || undefined),
    terminate() {
      if (!run.done) child.kill("SIGTERM");
    },
  };
}

function progressLocation(value) {
  const n = Number(value);
  return Number.isFinite(n) ? Math.max(0, Math.trunc(n)) : 15;
}

async function runWithProgress(options, task) {
  const opts = options && typeof options === "object" ? options : {};
  const id = nextProgressId++;
  const source = new CancellationTokenSource();
  const state = { id, source, value: 0, title: String(opts.title || ""), location: progressLocation(opts.location), cancellable: !!opts.cancellable };
  activeProgress.set(id, state);
  notify("progress/start", { id, title: state.title.slice(0, 96), location: state.location, cancellable: state.cancellable });
  const reporter = {
    report(value) {
      const update = value && typeof value === "object" ? value : {};
      const raw = Number(update.increment);
      let increment = Number.isFinite(raw) ? Math.max(0, Math.min(100, raw)) : 0;
      // VS Code treats increments as cumulative and never exposes a value over 100.
      increment = Math.min(increment, Math.max(0, 100 - state.value));
      state.value += increment;
      const message = update.message === undefined ? "" : String(update.message);
      notify("progress/report", { id, message: message.slice(0, 128), increment });
    },
  };
  let result;
  let error;
  try {
    result = await task(reporter, source.token);
    return result;
  } catch (e) {
    error = e;
    throw e;
  } finally {
    notify("progress/end", {
      id,
      ok: !error && !source.token.isCancellationRequested,
      cancelled: source.token.isCancellationRequested,
      error: error ? String(error && error.message ? error.message : error).slice(0, 256) : "",
    });
    activeProgress.delete(id);
    source.dispose();
  }
}

function selectorMatches(selector, doc) {
  if (!selector) return true;
  if (typeof selector === "string") return selector === "*" || selector === doc.languageId;
  if (Array.isArray(selector)) return selector.some((s) => selectorMatches(s, doc));
  if (selector.language && selector.language !== "*" && selector.language !== doc.languageId) return false;
  if (selector.scheme && selector.scheme !== "file" && selector.scheme !== doc.uri.scheme) return false;
  return true;
}

// --- Built-in Lightweight `vscode.git` Shim (enables GitLens!) ---
function makeBuiltinGitExtension() {
  const runGit = (cwd, args) => {
    try { return cp.execFileSync("/usr/bin/git", args, { cwd, encoding: "utf8", timeout: 4000 }).trim(); }
    catch { return ""; }
  };
  const isGitRepo = workspaceTrusted && workspaceRoot && fs.existsSync(path.join(workspaceRoot, ".git"));
  const makeRepo = (root) => {
    const headName = runGit(root, ["rev-parse", "--abbrev-ref", "HEAD"]) || "main";
    const headCommit = runGit(root, ["rev-parse", "HEAD"]) || "";
    const onDidChange = new EventEmitter();
    return {
      rootUri: Uri.file(root),
      inputBox: { value: "" },
      state: {
        HEAD: { type: 0, name: headName, commit: headCommit },
        refs: [{ type: 0, name: headName, commit: headCommit }],
        remotes: [], submodules: [], rebaseCommit: undefined,
        mergeChanges: [], indexChanges: [], workingTreeChanges: [],
        onDidChange: onDidChange.event,
      },
      ui: { selected: true, onDidChange: new EventEmitter().event },
      status: async () => {},
      diff: async () => runGit(root, ["diff"]),
      diffWithHEAD: async (p) => runGit(root, ["diff", "HEAD", "--", p || "."]),
      log: async (opts) => {
        const raw = runGit(root, ["log", `-n${(opts && opts.maxEntries) || 16}`, "--format=%H%x1f%s%x1f%an%x1f%ct"]);
        if (!raw) return [];
        return raw.split("\n").filter(Boolean).map((ln) => {
          const [hash, message, authorName, ts] = ln.split("\x1f");
          return { hash, message, parents: [], authorName, authorDate: new Date(Number(ts || 0) * 1000) };
        });
      },
      blame: async (p) => runGit(root, ["blame", "--porcelain", p]),
      getConfig: async (k) => runGit(root, ["config", "--get", k]),
      getConfigs: async () => [],
      getBranches: async () => [],
      getCommit: async (ref) => ({ hash: ref, message: runGit(root, ["log", "-1", "--format=%s", ref]), parents: [] }),
    };
  };
  const repos = isGitRepo ? [makeRepo(workspaceRoot)] : [];
  const onDidOpenRepository = new EventEmitter();
  const onDidCloseRepository = new EventEmitter();
  const onDidChangeState = new EventEmitter();
  const api = {
    state: "initialized",
    git: { path: "/usr/bin/git" },
    repositories: repos,
    onDidOpenRepository: onDidOpenRepository.event,
    onDidCloseRepository: onDidCloseRepository.event,
    onDidChangeState: onDidChangeState.event,
    getRepository(uri) {
      const fp = uri && uri.fsPath ? uri.fsPath : "";
      return repos.find((r) => fp.startsWith(r.rootUri.fsPath)) || repos[0] || null;
    },
    toGitUri(uri, ref) { return uri.with({ scheme: "git", query: JSON.stringify({ path: uri.fsPath, ref }) }); },
  };
  return {
    id: "vscode.git",
    extensionUri: Uri.file(workspaceRoot),
    extensionPath: workspaceRoot,
    isActive: true,
    packageJSON: { name: "git", publisher: "vscode", version: "1.0.0" },
    exports: { enabled: true, getAPI: () => api },
    activate: async () => ({ enabled: true, getAPI: () => api }),
  };
}
const builtinGitExt = makeBuiltinGitExtension();

// --- Event Emitters ---
const onDidChangeConfiguration = new EventEmitter();
const onDidOpenTextDocument = new EventEmitter();
const onDidChangeTextDocument = new EventEmitter();
const onDidCloseTextDocument = new EventEmitter();
const onDidSaveTextDocument = new EventEmitter();
const onDidChangeActiveTextEditor = new EventEmitter();
const onDidChangeVisibleTextEditors = new EventEmitter();
const onDidChangeTextEditorSelection = new EventEmitter();
const onDidChangeWorkspaceFolders = new EventEmitter();
const onDidChangeDiagnostics = new EventEmitter();
const onDidChangeTabs = new EventEmitter();
const onDidChangeTabGroups = new EventEmitter();
const onDidChangeActiveColorTheme = new EventEmitter();
const activeTabGroup = { tabs: [], isActive: true, viewColumn: 1 };
let activeThemeKind = Math.max(1, Math.min(4, Number(process.env.KSTUDIO_THEME_KIND || 1) || 1));

function openDiffTab(original, modified, title = "Diff") {
  const left = original instanceof Uri ? original : Uri.parse(String(original || ""));
  const right = modified instanceof Uri ? modified : Uri.parse(String(modified || ""));
  const tab = { label: String(title || "Diff").slice(0, 128), group: activeTabGroup, input: new TabInputTextDiff(left, right), isActive: true, isDirty: false, isPinned: false, isPreview: false };
  for (const old of activeTabGroup.tabs) old.isActive = false;
  activeTabGroup.tabs.push(tab);
  activeTabGroup.activeTab = tab;
  onDidChangeTabs.fire({ opened: [tab], closed: [], changed: [] });
  notify("editor/diff", { title: tab.label, original: left.toString(), modified: right.toString() });
  return true;
}

function makeWebviewObj(id, viewType, title, isView, options = {}) {
  const onMsg = new EventEmitter();
  const onDispose = new EventEmitter();
  const onViewState = new EventEmitter();
  let htmlVal = "";
  const roots = (options.localResourceRoots || []).map((u) => (u && u.fsPath) || String(u));
  const webview = {
    options,
    cspSource: "http://127.0.0.1:* https://*.vscode-cdn.net 'unsafe-inline' 'unsafe-eval'",
    get html() { return htmlVal; },
    set html(v) {
      htmlVal = String(v || "");
      notify("webview/html", { id, viewType, title, isView, html: htmlVal, localResourceRoots: roots });
    },
    onDidReceiveMessage: onMsg.event,
    postMessage: async (message) => {
      notify("webview/postMessage", { id, message });
      return true;
    },
    asWebviewUri(localResource) {
      const fp = localResource && localResource.fsPath ? localResource.fsPath : String(localResource);
      return Uri.parse(`kstudio-webview://local${fp.startsWith("/") ? fp : "/" + fp}`);
    },
  };
  const panel = {
    id, viewType, title, webview, viewColumn: 1, active: true, visible: true,
    options,
    onDidDispose: onDispose.event,
    onDidChangeViewState: onViewState.event,
    reveal() { notify("webview/reveal", { id, viewType, title }); },
    dispose() {
      webviewPanels.delete(id);
      notify("webview/dispose", { id });
      onDispose.fire();
    },
    _fireMessage(msg) { onMsg.fire(msg); },
  };
  webviewPanels.set(id, panel);
  notify("webview/open", { id, viewType, title, isView });
  return panel;
}

// --- Full `vscode` API Surface ---
// The bridge currently delivers one-way notifications. Until it can obtain an
// explicit answer, interactive APIs must behave like a dismissed dialog.
function cancelInteraction(title) {
  interactionCancelled("message", 0, title);
  return undefined;
}
function showExtensionMessage(level, message, items) {
  if (items.length) return requestInteraction("message", { title: message, buttons: items });
  notify("window/showMessage", { level, message: String(message) });
  return undefined;
}

const vscodeApi = {
  version: "1.150.0",
  env: {
    appName: "KStudio", appRoot: workspaceRoot, appHost: "desktop", language: "en",
    machineId: "kstudio-local", sessionId: "kstudio-session", uriScheme: "kstudio", uiKind: 1,
    isNewAppInstall: false, isTelemetryEnabled: false, remoteName: undefined,
    shell: process.env.SHELL || "/bin/zsh",
    onDidChangeTelemetryEnabled: () => new Disposable(),
    clipboard: { readText: requestClipboardRead, writeText: requestClipboardWrite },
    openExternal: async (u) => requestExternalOpen(u && typeof u.toString === "function" ? u.toString() : u),
    asExternalUri: async (u) => u,
    createTelemetryLogger: () => ({ isUsageEnabled: false, isErrorsEnabled: false, logUsage() {}, logError() {}, dispose() {}, onDidChangeEnableStates: () => new Disposable() }),
  },
  UIKind: { Desktop: 1, Web: 2 },
  ColorThemeKind: { Light: 1, Dark: 2, HighContrast: 3, HighContrastLight: 4 },
  QuickPickItemKind: { Separator: -1, Default: 0 },
  QuickInputButtonLocation: { Title: 1, Inline: 2, Input: 3 },
  QuickInputButtons: { Back: { iconPath: new ThemeIcon("arrow-left"), tooltip: "Back" } },
  CommentMode: { Editing: 0, Preview: 1 },
  CommentThreadCollapsibleState: { Collapsed: 0, Expanded: 1 },
  CommentThreadState: { Unresolved: 0, Resolved: 1 },
  EnvironmentVariableMutatorType: { Replace: 1, Append: 2, Prepend: 3 },
  SignatureHelpTriggerKind: { Invoke: 1, TriggerCharacter: 2, ContentChange: 3 },
  TextDocumentChangeReason: { Undo: 1, Redo: 2 },
  DocumentHighlightKind: { Text: 0, Read: 1, Write: 2 },
  SymbolTag: { Deprecated: 1 },
  CompletionItemTag: { Deprecated: 1 },
  InlineCompletionTriggerKind: { Invoke: 0, Automatic: 1 },
  IndentAction: { None: 0, Indent: 1, IndentOutdent: 2, Outdent: 3 },
  l10n: {
    bundle: undefined, uri: undefined,
    t(msg, ...args) {
      const str = typeof msg === "string" ? msg : (msg && msg.message) || "";
      return str.replace(/\{(\d+)\}/g, (_, i) => (args[Number(i)] !== undefined ? String(args[Number(i)]) : `{${i}}`));
    },
  },
  Disposable, EventEmitter, Uri, Position, Range, Selection, TextEdit, WorkspaceEdit,
  CancellationTokenSource, CancellationError, ThemeColor, ThemeIcon, MarkdownString,
  CompletionItem, CompletionList, Hover, SignatureHelp, SignatureInformation, ParameterInformation,
  Diagnostic, DiagnosticRelatedInformation, Location, RelativePattern,
  CodeAction, CodeActionKind, CodeLens, DocumentLink, SnippetString, TreeItem,
  DocumentSymbol, SymbolInformation, InlayHint, FoldingRange, SelectionRange,
  SemanticTokens, SemanticTokensBuilder, SemanticTokensLegend,
  CallHierarchyItem, TypeHierarchyItem, FileDecoration, FileSystemError,
  ShellExecution, ProcessExecution, CustomExecution, Task,
  TestMessage, TestTag, TestRunRequest,
  TabInputText, TabInputTextDiff, TabInputWebview,
  LanguageStatusSeverity,
  EndOfLine: { LF: 1, CRLF: 2 },
  StatusBarAlignment: { Left: 1, Right: 2 },
  DiagnosticSeverity: { Error: 0, Warning: 1, Information: 2, Hint: 3 },
  DiagnosticTag: { Unnecessary: 1, Deprecated: 2 },
  ViewColumn: { Active: -1, Beside: -2, One: 1, Two: 2, Three: 3, Four: 4 },
  ConfigurationTarget: { Global: 1, Workspace: 2, WorkspaceFolder: 3 },
  ProgressLocation: { SourceControl: 1, Window: 10, Notification: 15 },
  ExtensionMode: { Production: 1, Development: 2, Test: 3 },
  ExtensionKind: { UI: 1, Workspace: 2 },
  FileType: { Unknown: 0, File: 1, Directory: 2, SymbolicLink: 64 },
  FileChangeType: { Changed: 1, Created: 2, Deleted: 3 },
  TreeItemCollapsibleState: { None: 0, Collapsed: 1, Expanded: 2 },
  LogLevel: { Off: 0, Trace: 1, Debug: 2, Info: 3, Warning: 4, Error: 5 },
  OverviewRulerLane: { Left: 1, Center: 2, Right: 4, Full: 7 },
  DecorationRangeBehavior: { OpenOpen: 0, ClosedClosed: 1, OpenClosed: 2, ClosedOpen: 3 },
  TextEditorRevealType: { Default: 0, InCenter: 1, InCenterIfOutsideViewport: 2, AtTop: 3 },
  TextEditorCursorStyle: { Line: 1, Block: 2, Underline: 3, LineThin: 4, BlockOutline: 5, UnderlineThin: 6 },
  TextEditorLineNumbersStyle: { Off: 0, On: 1, Relative: 2, Interval: 3 },
  TextDocumentSaveReason: { Manual: 1, AfterDelay: 2, FocusOut: 3 },
  CompletionTriggerKind: { Invoke: 0, TriggerCharacter: 1, TriggerForIncompleteCompletions: 2 },
  CompletionItemKind: { Text: 0, Method: 1, Function: 2, Constructor: 3, Field: 4, Variable: 5, Class: 6, Interface: 7, Module: 8, Property: 9, Unit: 10, Value: 11, Enum: 12, Keyword: 13, Snippet: 14, Color: 15, File: 16, Reference: 17, Folder: 18, EnumMember: 19, Constant: 20, Struct: 21, Event: 22, Operator: 23, TypeParameter: 24 },
  SymbolKind: { File: 0, Module: 1, Namespace: 2, Package: 3, Class: 4, Method: 5, Property: 6, Field: 7, Constructor: 8, Enum: 9, Interface: 10, Function: 11, Variable: 12, Constant: 13, String: 14, Number: 15, Boolean: 16, Array: 17, Object: 18, Key: 19, Null: 20, EnumMember: 21, Struct: 22, Event: 23, Operator: 24, TypeParameter: 25 },
  InlayHintKind: { Type: 1, Parameter: 2 },
  FoldingRangeKind: { Comment: 1, Imports: 2, Region: 3 },
  TaskScope: { Global: 1, Workspace: 2 },
  TaskRevealKind: { Always: 1, Silent: 2, Never: 3 },
  TaskPanelKind: { Shared: 1, Dedicated: 2, New: 3 },
  TaskGroup: { Clean: { id: "clean" }, Build: { id: "build" }, Rebuild: { id: "rebuild" }, Test: { id: "test" } },
  TestRunProfileKind: { Run: 1, Debug: 2, Coverage: 3 },

  commands: {
    registerCommand(id, handler, thisArg) {
      const fn = thisArg ? handler.bind(thisArg) : handler;
      registeredCommands.set(id, fn);
      return new Disposable(() => registeredCommands.delete(id));
    },
    registerTextEditorCommand(id, handler, thisArg) {
      return vscodeApi.commands.registerCommand(id, (...args) =>
        handler.apply(thisArg, [vscodeApi.window.activeTextEditor, null, ...args])
      );
    },
    async executeCommand(id, ...args) {
      if (id === "setContext") return undefined;
      if (id === "vscode.diff") return openDiffTab(args[0], args[1], args[2] || "Diff");
      const fn = registeredCommands.get(id);
      return fn ? await fn(...args) : undefined;
    },
    async getCommands() { return [...registeredCommands.keys()]; },
  },

  languages: {
    onDidChangeDiagnostics: onDidChangeDiagnostics.event,
    match(selector, doc) { return selectorMatches(selector, doc) ? 10 : 0; },
    registerDocumentFormattingEditProvider(selector, provider) {
      const e = { selector, provider }; formattingProviders.push(e);
      return new Disposable(() => { const i = formattingProviders.indexOf(e); if (i >= 0) formattingProviders.splice(i, 1); });
    },
    registerDocumentRangeFormattingEditProvider(selector, provider) {
      const e = { selector, provider }; rangeFormattingProviders.push(e);
      return new Disposable(() => { const i = rangeFormattingProviders.indexOf(e); if (i >= 0) rangeFormattingProviders.splice(i, 1); });
    },
    registerCompletionItemProvider(selector, provider) {
      const e = { selector, provider }; completionProviders.push(e);
      return new Disposable(() => { const i = completionProviders.indexOf(e); if (i >= 0) completionProviders.splice(i, 1); });
    },
    registerHoverProvider(selector, provider) {
      const e = { selector, provider }; hoverProviders.push(e);
      return new Disposable(() => { const i = hoverProviders.indexOf(e); if (i >= 0) hoverProviders.splice(i, 1); });
    },
    registerDefinitionProvider(selector, provider) {
      const e = { selector, provider }; definitionProviders.push(e);
      return new Disposable(() => { const i = definitionProviders.indexOf(e); if (i >= 0) definitionProviders.splice(i, 1); });
    },
    registerReferenceProvider(selector, provider) {
      const e = { selector, provider }; referenceProviders.push(e);
      return new Disposable(() => { const i = referenceProviders.indexOf(e); if (i >= 0) referenceProviders.splice(i, 1); });
    },
    registerCodeActionsProvider(selector, provider) {
      const e = { selector, provider }; codeActionProviders.push(e);
      return new Disposable(() => { const i = codeActionProviders.indexOf(e); if (i >= 0) codeActionProviders.splice(i, 1); });
    },
    registerSignatureHelpProvider(selector, provider) {
      const e = { selector, provider }; signatureProviders.push(e);
      return new Disposable(() => { const i = signatureProviders.indexOf(e); if (i >= 0) signatureProviders.splice(i, 1); });
    },
    registerDocumentSymbolProvider(selector, provider) {
      const e = { selector, provider }; docSymbolProviders.push(e);
      return new Disposable(() => { const i = docSymbolProviders.indexOf(e); if (i >= 0) docSymbolProviders.splice(i, 1); });
    },
    registerInlayHintsProvider(selector, provider) {
      const e = { selector, provider }; inlayHintProviders.push(e);
      return new Disposable(() => { const i = inlayHintProviders.indexOf(e); if (i >= 0) inlayHintProviders.splice(i, 1); });
    },
    registerCodeLensProvider() { return new Disposable(); },
    registerDocumentLinkProvider() { return new Disposable(); },
    registerFoldingRangeProvider() { return new Disposable(); },
    registerRenameProvider() { return new Disposable(); },
    registerDeclarationProvider() { return new Disposable(); },
    registerTypeDefinitionProvider() { return new Disposable(); },
    registerImplementationProvider() { return new Disposable(); },
    registerDocumentHighlightProvider() { return new Disposable(); },
    registerWorkspaceSymbolProvider() { return new Disposable(); },
    registerDocumentSemanticTokensProvider() { return new Disposable(); },
    registerDocumentRangeSemanticTokensProvider() { return new Disposable(); },
    registerCallHierarchyProvider() { return new Disposable(); },
    registerTypeHierarchyProvider() { return new Disposable(); },
    registerSelectionRangeProvider() { return new Disposable(); },
    registerInlineCompletionItemProvider() { return new Disposable(); },
    registerOnTypeFormattingEditProvider() { return new Disposable(); },
    registerColorProvider() { return new Disposable(); },
    createLanguageStatusItem(id, selector) {
      return { id, selector, name: id, text: "", detail: "", busy: false, severity: 0, command: undefined, dispose() {} };
    },
    createDiagnosticCollection(name = "ext") {
      const map = new Map();
      const emitFor = (uri, diags) => {
        const fsPath = uri && uri.fsPath ? uri.fsPath : String(uri);
        dbg("diag.emit", name, fsPath, (diags || []).length);
        const list = (diags || []).slice(0, 64).map((d) => ({
          line: (d.range && d.range.start ? d.range.start.line : 0) + 1,
          col: (d.range && d.range.start ? d.range.start.character : 0) + 1,
          severity: d.severity !== undefined ? d.severity : 0,
          message: String(d.message || "").slice(0, 220),
          source: String(d.source || name).slice(0, 32),
          code: d.code ? String(typeof d.code === "object" ? d.code.value : d.code).slice(0, 32) : "",
        }));
        notify("diagnostics/publish", { source: name, fsPath, diagnostics: list });
        onDidChangeDiagnostics.fire({ uris: [uri] });
      };
      return {
        name,
        set(uriOrEntries, diags) {
          dbg("diag.set", name, Array.isArray(uriOrEntries) ? `entries:${uriOrEntries.length}` : String(uriOrEntries));
          if (Array.isArray(uriOrEntries)) {
            for (const [u, ds] of uriOrEntries) {
              if (!u) continue;
              if (!ds || ds.length === 0) map.delete(u.toString()); else map.set(u.toString(), { uri: u, diags: ds });
              emitFor(u, ds || []);
            }
          } else if (uriOrEntries) {
            if (!diags || diags.length === 0) map.delete(uriOrEntries.toString()); else map.set(uriOrEntries.toString(), { uri: uriOrEntries, diags });
            emitFor(uriOrEntries, diags || []);
          }
        },
        delete(uri) { if (uri) { map.delete(uri.toString()); emitFor(uri, []); } },
        clear() { for (const v of map.values()) emitFor(v.uri, []); map.clear(); },
        has(uri) { return !!uri && map.has(uri.toString()); },
        get(uri) { return uri && map.has(uri.toString()) ? map.get(uri.toString()).diags : undefined; },
        forEach(cb) { map.forEach((v) => cb(v.uri, v.diags)); },
        dispose() { this.clear(); },
      };
    },
    getDiagnostics: () => [],
    getLanguages: async () => ["k", "javascript", "javascriptreact", "typescript", "typescriptreact", "json", "jsonc", "css", "html", "markdown", "rust", "python", "go", "toml", "yaml", "c", "cpp"],
  },

  window: {
    activeTextEditor: undefined,
    visibleTextEditors: [],
    terminals: [],
    activeTerminal: undefined,
    state: { focused: true, active: true },
    tabGroups: { all: [activeTabGroup], activeTabGroup, onDidChangeTabs: onDidChangeTabs.event, onDidChangeTabGroups: onDidChangeTabGroups.event },
    onDidChangeActiveTextEditor: onDidChangeActiveTextEditor.event,
    onDidChangeVisibleTextEditors: onDidChangeVisibleTextEditors.event,
    onDidChangeTextEditorSelection: onDidChangeTextEditorSelection.event,
    onDidChangeTextEditorVisibleRanges: () => new Disposable(),
    onDidChangeTextEditorOptions: () => new Disposable(),
    onDidChangeTextEditorViewColumn: () => new Disposable(),
    onDidChangeWindowState: () => new Disposable(),
    onDidOpenTerminal: terminalOpenedEmitter.event,
    onDidCloseTerminal: terminalClosedEmitter.event,
    onDidChangeActiveTerminal: activeTerminalEmitter.event,
    onDidChangeTerminalState: () => new Disposable(),
    onDidChangeTerminalShellIntegration: terminalShellIntegrationEmitter.event,
    onDidStartTerminalShellExecution: terminalShellExecutionStartEmitter.event,
    onDidEndTerminalShellExecution: terminalShellExecutionEndEmitter.event,
    registerTerminalLinkProvider: () => new Disposable(),
    onDidChangeActiveColorTheme: onDidChangeActiveColorTheme.event,
    get activeColorTheme() { return { kind: activeThemeKind }; },
    showInformationMessage: async (msg, ...items) => showExtensionMessage("info", msg, items),
    showWarningMessage: async (msg, ...items) => showExtensionMessage("warn", msg, items),
    showErrorMessage: async (msg, ...items) => showExtensionMessage("error", msg, items),
    showQuickPick: async (items, opts) => {
      let resolved = items;
      try { if (resolved && typeof resolved.then === "function") resolved = await resolved; }
      catch { return cancelInteraction(opts?.title || opts?.placeHolder); }
      return requestInteraction("quickPick", {
        title: opts?.title || "", placeHolder: opts?.placeHolder || "",
        items: resolved, canSelectMany: !!opts?.canPickMany,
      });
    },
    showInputBox: async (opts) => requestInteraction("inputBox", {
      title: opts?.title || "", prompt: opts?.prompt || "",
      placeHolder: opts?.placeHolder || "", value: opts?.value || "",
    }),
    showOpenDialog: async (opts) => requestInteraction("openDialog", {
      title: opts?.title || "", prompt: opts?.openLabel || "",
    }),
    showSaveDialog: async (opts) => requestInteraction("saveDialog", {
      title: opts?.title || "", prompt: opts?.saveLabel || "",
    }),
    showTextDocument: async (doc) => makeTextEditor(doc),
    createQuickPick: () => {
      const accepted = new EventEmitter();
      const changed = new EventEmitter();
      const hidden = new EventEmitter();
      let disposed = false;
      const picker = {
        items: [], value: "", selectedItems: [], canSelectMany: false,
        title: "", placeholder: "", busy: false, enabled: true,
        onDidAccept: accepted.event, onDidChangeValue: changed.event,
        onDidHide: hidden.event,
        show() {
          if (disposed) return;
          requestInteraction("quickPick", {
            title: picker.title, placeHolder: picker.placeholder,
            items: picker.items, canSelectMany: picker.canSelectMany,
          }).then((value) => {
            if (disposed) return;
            if (value === undefined) hidden.fire();
            else { picker.selectedItems = Array.isArray(value) ? value : [value]; picker.value = picker.selectedItems[0]?.label || String(value); accepted.fire(); }
          });
        },
        hide() { if (!disposed) hidden.fire(); },
        dispose() { if (!disposed) { disposed = true; accepted.dispose(); changed.dispose(); hidden.dispose(); } },
      };
      return picker;
    },
    createInputBox: () => {
      const accepted = new EventEmitter();
      const changed = new EventEmitter();
      const hidden = new EventEmitter();
      let disposed = false;
      const input = {
        value: "", title: "", prompt: "", placeholder: "", password: false,
        busy: false, enabled: true, onDidAccept: accepted.event,
        onDidChangeValue: changed.event, onDidHide: hidden.event,
        show() {
          if (disposed) return;
          requestInteraction("inputBox", {
            title: input.title, prompt: input.prompt,
            placeHolder: input.placeholder, value: input.value,
          }).then((value) => {
            if (disposed) return;
            if (value === undefined) hidden.fire();
            else { input.value = String(value); accepted.fire(); }
          });
        },
        hide() { if (!disposed) hidden.fire(); },
        dispose() { if (!disposed) { disposed = true; accepted.dispose(); changed.dispose(); hidden.dispose(); } },
      };
      return input;
    },
    createOutputChannel(name) {
      const id = nextOutputId++;
      const channelName = String(name || "Output").slice(0, 96);
      let disposed = false;
      const emit = (kind, text = "") => {
        if (disposed) return;
        notify("output/append", { id, name: channelName, kind, text: String(text).slice(0, 8192) });
      };
      notify("output/create", { id, name: channelName });
      return {
        name: channelName, logLevel: 3, onDidChangeLogLevel: () => new Disposable(),
        append(v) { emit("append", v); },
        appendLine(v) { emit("appendLine", `${String(v)}\n`); },
        replace(v) { emit("replace", v); },
        clear() { emit("clear", ""); },
        show() { emit("show", ""); },
        hide() { emit("hide", ""); },
        dispose() {
          if (disposed) return;
          disposed = true;
          outputChannels.delete(id);
          notify("output/dispose", { id, name: channelName });
        },
        trace(v) { emit("trace", v); },
        debug(v) { emit("debug", v); },
        info(v) { emit("info", v); },
        warn(v) { emit("warn", v); },
        error(v) { emit("error", v); },
      };
    },
    createStatusBarItem(idOrAlign = 2, alignOrPrio = 0, prio = 0) {
      let disposed = false;
      const item = {
        id: typeof idOrAlign === "string" ? idOrAlign : "ext",
        alignment: typeof idOrAlign === "number" ? idOrAlign : alignOrPrio,
        priority: prio, text: "", tooltip: "", command: undefined, color: undefined, backgroundColor: undefined,
        show() { if (!disposed) notify("statusBar/set", { text: String(item.text || ""), tooltip: String(item.tooltip || "") }); },
        hide() { if (!disposed) notify("statusBar/set", { text: "", tooltip: "" }); },
        dispose() { if (!disposed) { disposed = true; notify("statusBar/set", { text: "", tooltip: "" }); } },
      };
      return item;
    },
    createTextEditorDecorationType(options = {}) {
      const key = `dec_${nextDecorationId++}`;
      decorationTypes.set(key, options);
      return { key, dispose() { decorationTypes.delete(key); } };
    },
    createWebviewPanel(viewType, title, _showOptions, options = {}) {
      const id = `wv_${nextWebviewId++}`;
      return makeWebviewObj(id, viewType, title || viewType, false, options);
    },
    registerWebviewViewProvider(viewType, provider) {
      webviewViewProviders.set(viewType, provider);
      notify("webview/view/register", { viewType: String(viewType) });
      return new Disposable(() => { webviewViewProviders.delete(viewType); notify("webview/view/dispose", { viewType: String(viewType) }); });
    },
    registerWebviewPanelSerializer() { return new Disposable(); },
    registerCustomEditorProvider(viewType, provider, _options = {}) {
      if (!viewType || !provider || typeof provider.openCustomDocument !== "function" || typeof provider.resolveCustomEditor !== "function") return new Disposable();
      customEditorProviders.set(String(viewType), provider);
      return new Disposable(() => { if (customEditorProviders.get(String(viewType)) === provider) customEditorProviders.delete(String(viewType)); });
    },
    registerUriHandler(handler) {
      if (!handler || typeof handler.handleUri !== "function") return new Disposable();
      uriHandler = handler;
      return new Disposable(() => { if (uriHandler === handler) uriHandler = undefined; });
    },
    registerFileDecorationProvider() { return new Disposable(); },
    registerTerminalProfileProvider() { return new Disposable(); },
    createTerminal(nameOrOpts) {
      const id = nextTerminalId++;
      const name = String(typeof nameOrOpts === "string" ? nameOrOpts : (nameOrOpts && nameOrOpts.name) || "Extension").slice(0, 96);
      let disposed = false;
      const terminal = {
        name, processId: Promise.resolve(process.pid), creationOptions: nameOrOpts || {},
        shellIntegration: {
          cwd: Uri.file(workspaceRoot),
          hasRichCommandDetection: true,
          executeCommand(command, ...args) {
            const commandLine = [String(command || ""), ...args.map((a) => String(a))].filter(Boolean).join(" ");
            let output = "";
            let exitCode = -1;
            try {
              const child = cp.spawnSync(String(command || ""), args.map((a) => String(a)), { cwd: workspaceRoot, encoding: "utf8" });
              output = String(child.stdout || "") + String(child.stderr || "");
              exitCode = typeof child.status === "number" ? child.status : -1;
            } catch (e) { output = String(e && e.message ? e.message : e); }
            const execution = { commandLine, cwd: Uri.file(workspaceRoot), exitCode, output, read: async function* () { if (output) yield output; } };
            terminalShellExecutionStartEmitter.fire(execution);
            notify("terminal/shellExecution", { id, name, commandLine, cwd: workspaceRoot, output: output.slice(0, 4096), exitCode });
            terminalShellExecutionEndEmitter.fire(execution);
            return execution;
          },
        },
        sendText(t, addNewLine = true) {
          if (disposed) return;
          notify("terminal/sendText", { id, name, text: String(t), addNewLine: !!addNewLine });
        },
        show(preserveFocus = false) {
          if (disposed) return;
          vscodeApi.window.activeTerminal = terminal;
          notify("terminal/show", { id, name, preserveFocus: !!preserveFocus });
          activeTerminalEmitter.fire(terminal);
        },
        hide() { if (!disposed) notify("terminal/hide", { id, name }); },
        dispose() {
          if (disposed) return;
          disposed = true;
          terminalInstances.delete(id);
          const i = vscodeApi.window.terminals.indexOf(terminal);
          if (i >= 0) vscodeApi.window.terminals.splice(i, 1);
          if (vscodeApi.window.activeTerminal === terminal) vscodeApi.window.activeTerminal = undefined;
          notify("terminal/close", { id, name });
          terminalClosedEmitter.fire(terminal);
        },
      };
      terminalInstances.set(id, terminal);
      vscodeApi.window.terminals.push(terminal);
      notify("terminal/open", { id, name, creationOptions: nameOrOpts || {} });
      terminalOpenedEmitter.fire(terminal);
      return terminal;
    },
    withProgress(opts, task) {
      if (typeof task !== "function") return Promise.reject(new TypeError("withProgress task must be a function"));
      return runWithProgress(opts, task);
    },
    setStatusBarMessage(text) { notify("statusBar/set", { text: String(text || ""), tooltip: "" }); return new Disposable(); },
    registerTreeDataProvider(viewId, provider) {
      treeProviders.set(viewId, provider);
      Promise.resolve(provider.getChildren ? provider.getChildren(undefined) : []).then(async (roots) => {
        const items = [];
        for (const r of (roots || []).slice(0, 32)) {
          const ti = provider.getTreeItem ? await provider.getTreeItem(r) : r;
          const lbl = ti && ti.label ? (typeof ti.label === "string" ? ti.label : ti.label.label) : String(r);
          items.push({ label: String(lbl || "").slice(0, 80), description: String(ti?.description || "").slice(0, 80), command: ti?.command?.command || "" });
        }
        notify("treeview/update", { viewId, items });
      }).catch(() => {});
      return new Disposable(() => treeProviders.delete(viewId));
    },
    createTreeView(viewId, options) {
      const disp = options && options.treeDataProvider ? vscodeApi.window.registerTreeDataProvider(viewId, options.treeDataProvider) : new Disposable();
      return {
        visible: true, selection: [], title: viewId, description: "", message: "",
        onDidExpandElement: () => new Disposable(), onDidCollapseElement: () => new Disposable(),
        onDidChangeSelection: () => new Disposable(), onDidChangeVisibility: () => new Disposable(),
        reveal: async () => {}, dispose() { disp.dispose(); },
      };
    },
  },

  workspace: {
    name: path.basename(workspaceRoot),
    workspaceFolders: workspaceRoots.map((root, index) => ({ uri: Uri.file(root), name: path.basename(root), index })),
    get textDocuments() { return [...openDocuments.values()]; },
    isTrusted: workspaceTrusted,
    notebookDocuments: [],
    onDidChangeConfiguration: onDidChangeConfiguration.event,
    onDidOpenTextDocument: onDidOpenTextDocument.event,
    onDidChangeTextDocument: onDidChangeTextDocument.event,
    onDidCloseTextDocument: onDidCloseTextDocument.event,
    onDidSaveTextDocument: onDidSaveTextDocument.event,
    onWillSaveTextDocument: () => new Disposable(),
    onDidChangeWorkspaceFolders: onDidChangeWorkspaceFolders.event,
    onDidGrantWorkspaceTrust: () => new Disposable(),
    onDidCreateFiles: () => new Disposable(),
    onDidDeleteFiles: () => new Disposable(),
    onDidRenameFiles: () => new Disposable(),
    onWillCreateFiles: () => new Disposable(),
    onWillDeleteFiles: () => new Disposable(),
    onWillRenameFiles: () => new Disposable(),
    registerTextDocumentContentProvider(scheme, provider) {
      const key = String(scheme || "").toLowerCase();
      if (!key || !provider || typeof provider.provideTextDocumentContent !== "function") return new Disposable();
      contentProviders.set(key, provider);
      return new Disposable(() => { if (contentProviders.get(key) === provider) contentProviders.delete(key); });
    },
    registerFileSystemProvider() { return new Disposable(); },
    getWorkspaceFolder(uri) {
      const fp = uri && uri.fsPath ? uri.fsPath : "";
      for (let i = 0; i < workspaceRoots.length; i++) {
        const root = workspaceRoots[i];
        if (fp === root || fp.startsWith(root + path.sep)) return vscodeApi.workspace.workspaceFolders[i];
      }
      return undefined;
    },
    asRelativePath(p) { const s = typeof p === "string" ? p : (p && p.fsPath) || ""; return path.relative(workspaceRoot, s); },
    getConfiguration(section = "", _scope) {
      loadConfiguration();
      const readKey = (full) => {
        if (configStore.has(full)) return configStore.get(full);
        const prefix = full ? full + "." : "";
        let found = false;
        const obj = Object.create(null);
        for (const [k, v] of configStore.entries()) {
          if (k.startsWith(prefix)) {
            found = true;
            const rest = k.slice(prefix.length);
            const parts = rest.split(".");
            let cur = obj;
            for (let i = 0; i < parts.length - 1; i++) {
              if (!Object.hasOwn(cur, parts[i]) || !cur[parts[i]] || typeof cur[parts[i]] !== "object") cur[parts[i]] = Object.create(null);
              cur = cur[parts[i]];
            }
            cur[parts[parts.length - 1]] = v;
          }
        }
        return found ? obj : undefined;
      };
      const snapshot = readKey(section) || {};
      const base = Object.assign({}, typeof snapshot === "object" && snapshot !== null ? snapshot : {});
      Object.defineProperties(base, {
        get: {
          enumerable: false,
          value(key, defVal) {
            const full = section ? (key ? `${section}.${key}` : section) : (key || "");
            const v = readKey(full);
            return v !== undefined ? v : defVal;
          },
        },
        has: {
          enumerable: false,
          value(key) {
            const full = section ? (key ? `${section}.${key}` : section) : (key || "");
            return readKey(full) !== undefined;
          },
        },
        inspect: {
          enumerable: false,
          value(key) {
            const full = section ? (key ? `${section}.${key}` : section) : (key || "");
            return {
              key: full,
              defaultValue: configDefaults.has(full) ? configDefaults.get(full) : undefined,
              globalValue: userConfig.get(full),
              workspaceValue: projectConfig.get(full),
            };
          },
        },
        update: {
          enumerable: false,
          value: async (key, val, target) => {
            const full = section ? section + "." + key : key;
            if (target === 3) throw new Error("Folder configuration is unavailable");
            if (!validConfiguration(val, configSchemas.get(full))) throw new TypeError("Invalid setting " + full);
            const store = target === false || target === 2 ? projectConfig : userConfig;
            if (JSON.stringify(store.get(full)) === JSON.stringify(val)) return;
            await store.update(full, val);
            const effective = projectConfig.get(full, userConfig.get(full, configDefaults.get(full)));
            if (effective === undefined) configStore.delete(full);
            else configStore.set(full, effective);
            val = effective;
            const split = String(full || "").split(".");
            const eventSection = split.length > 1 ? split.shift() : "";
            const eventKey = split.join(".");
            let valueText = "";
            try { valueText = typeof val === "string" ? val : JSON.stringify(val); } catch { valueText = String(val); }
            notify("configuration/change", {
              section: eventSection,
              key: eventKey,
              value: String(valueText || "").slice(0, 512),
            });
            onDidChangeConfiguration.fire({ affectsConfiguration: (s) => full === s || full.startsWith(s + ".") || s.startsWith(full + ".") });
          },
        },
      });
      return new Proxy(base, {
        get(target, prop, receiver) {
          if (prop in target || typeof prop === "symbol") return Reflect.get(target, prop, receiver);
          const full = section ? `${section}.${String(prop)}` : String(prop);
          return readKey(full);
        },
      });
    },
    createFileSystemWatcher(globPattern) {
      const onC = new EventEmitter(), onCh = new EventEmitter(), onD = new EventEmitter();
      let watcher = null;
      const baseDir = globPattern && typeof globPattern === "object" && globPattern.base ? globPattern.base : workspaceRoot;
      try {
        if (baseDir && fs.existsSync(baseDir)) {
          watcher = fs.watch(baseDir, { recursive: false }, (ev, fname) => {
            if (!fname) return;
            const u = Uri.file(path.join(baseDir, String(fname)));
            if (ev === "rename") {
              if (fs.existsSync(u.fsPath)) onC.fire(u); else onD.fire(u);
            } else {
              onCh.fire(u);
            }
          });
          if (watcher && watcher.unref) watcher.unref();
        }
      } catch {}
      return {
        ignoreCreateEvents: false, ignoreChangeEvents: false, ignoreDeleteEvents: false,
        onDidCreate: onC.event, onDidChange: onCh.event, onDidDelete: onD.event,
        dispose() { if (watcher) try { watcher.close(); } catch {} onC.dispose(); onCh.dispose(); onD.dispose(); },
      };
    },
    async findFiles(include, _exclude, maxResults = 200) {
      const pat = typeof include === "string" ? include : (include && include.pattern) || "*";
      const base = typeof include === "object" && include.base ? include.base : workspaceRoot;
      const out = [];
      const extMatch = /\.([a-zA-Z0-9]+)$/.exec(pat);
      const wantExt = extMatch ? "." + extMatch[1] : "";
      const walk = (dir, depth) => {
        if (depth > 5 || out.length >= maxResults) return;
        let ents = [];
        try { ents = fs.readdirSync(dir, { withFileTypes: true }); } catch { return; }
        for (const e of ents) {
          if (out.length >= maxResults) break;
          if (e.name === ".git" || e.name === "node_modules" || e.name === "build" || e.name === "target") continue;
          const full = path.join(dir, e.name);
          if (e.isDirectory()) walk(full, depth + 1);
          else if (!wantExt || e.name.endsWith(wantExt) || e.name === pat) out.push(Uri.file(full));
        }
      };
      if (base && fs.existsSync(base)) walk(base, 0);
      return out;
    },
    openTextDocument: async (u) => {
      if (typeof u === "object" && u && !u.fsPath && u.content !== undefined) {
        return makeTextDocument("untitled", u.language || "plaintext", u.content);
      }
      if (u && typeof u === "object" && u.scheme && String(u.scheme).toLowerCase() !== "file") {
        const provider = contentProviders.get(String(u.scheme).toLowerCase());
        if (provider) {
          const key = u.toString();
          if (openDocuments.has(key)) return openDocuments.get(key);
          const provided = await provider.provideTextDocumentContent(u);
          const doc = makeTextDocument("untitled", guessLang(u.path || ""), provided === undefined ? "" : provided, 1, u);
          openDocuments.set(key, doc);
          return doc;
        }
      }
      const p = path.resolve(typeof u === "string" ? u : (u && u.fsPath) || "untitled");
      if (openDocuments.has(p)) return openDocuments.get(p);
      const t = fs.existsSync(p) ? fs.readFileSync(p, "utf8") : "";
      const doc = makeTextDocument(p, guessLang(p), t);
      openDocuments.set(p, doc);
      return doc;
    },
    applyEdit: async (edit) => {
      if (!edit || !edit.entries) return false;
      for (const [uri, edits] of edit.entries()) {
        const fp = uri.fsPath;
        const cur = openDocuments.has(fp) ? openDocuments.get(fp).getText() : (fs.existsSync(fp) ? fs.readFileSync(fp, "utf8") : "");
        const updated = applyTextEdits(cur, edits);
        notify("workspace/applyEdit", { fsPath: fp, text: updated });
      }
      return true;
    },
    fs: {
      stat: async (u) => {
        try { const st = fs.statSync(u.fsPath); return { type: st.isDirectory() ? 2 : 1, ctime: st.ctimeMs, mtime: st.mtimeMs, size: st.size }; }
        catch { throw FileSystemError.FileNotFound(u); }
      },
      readFile: async (u) => {
        try { return new Uint8Array(fs.readFileSync(u.fsPath)); }
        catch { throw FileSystemError.FileNotFound(u); }
      },
      writeFile: async (u, content) => { fs.mkdirSync(path.dirname(u.fsPath), { recursive: true }); fs.writeFileSync(u.fsPath, Buffer.from(content)); },
      delete: async (u, opts) => { fs.rmSync(u.fsPath, { recursive: !!(opts && opts.recursive), force: true }); },
      createDirectory: async (u) => { fs.mkdirSync(u.fsPath, { recursive: true }); },
      readDirectory: async (u) => fs.readdirSync(u.fsPath, { withFileTypes: true }).map((d) => [d.name, d.isDirectory() ? 2 : 1]),
      rename: async (s, t) => { fs.renameSync(s.fsPath, t.fsPath); },
      copy: async (s, t) => { fs.copyFileSync(s.fsPath, t.fsPath); },
      isWritableFileSystem: () => true,
    },
  },

  tests: {
    createTestController(id, label) {
      const itemsMap = new Map();
      const makeCol = () => ({
        get size() { return itemsMap.size; },
        add(item) { itemsMap.set(item.id, item); emitTests(); },
        delete(tid) { itemsMap.delete(tid); emitTests(); },
        get(tid) { return itemsMap.get(tid); },
        replace(arr) { itemsMap.clear(); for (const it of arr) itemsMap.set(it.id, it); emitTests(); },
        forEach(cb) { itemsMap.forEach((v) => cb(v)); },
        [Symbol.iterator]() { return itemsMap.entries(); },
      });
      const emitTests = () => {
        const flat = [...itemsMap.values()].slice(0, 128).map((it) => ({
          id: it.id, label: it.label, fsPath: it.uri?.fsPath || "",
          line: it.range ? it.range.start.line + 1 : 0, status: it._status || 0,
        }));
        notify("testing/update", { controllerId: id, label, items: flat });
      };
      const ctrl = {
        id, label, items: makeCol(),
        createTestItem(tid, tlabel, uri) {
          return { id: tid, label: tlabel, uri, range: undefined, children: makeCol(), canResolveChildren: false, _status: 0 };
        },
        createRunProfile(plabel, kind, runHandler, isDefault = true) {
          return { label: plabel, kind, runHandler, isDefault, dispose() {} };
        },
        createTestRun() {
          return {
            name: label, token: new CancellationTokenSource().token,
            enqueued(it) { it._status = 1; emitTests(); },
            started(it) { it._status = 2; emitTests(); },
            passed(it) { it._status = 3; emitTests(); },
            failed(it) { it._status = 4; emitTests(); },
            errored(it) { it._status = 4; emitTests(); },
            skipped(it) { it._status = 5; emitTests(); },
            appendOutput() {}, end() { emitTests(); },
          };
        },
        dispose() { testControllers.delete(id); },
      };
      testControllers.set(id, ctrl);
      return ctrl;
    },
  },

  tasks: {
    registerTaskProvider(type, provider) {
      if (!provider || typeof provider.provideTasks !== "function") return new Disposable();
      const id = nextTaskProviderId++;
      taskProviders.set(id, { id, type: String(type || "extension").slice(0, 64), provider });
      return new Disposable(() => taskProviders.delete(id));
    },
    fetchTasks: async (token) => {
      const out = [];
      let ordinal = 0;
      for (const entry of taskProviders.values()) {
        if (token?.isCancellationRequested) break;
        let supplied;
        try { supplied = await entry.provider.provideTasks(token || new CancellationTokenSource().token); }
        catch { supplied = []; }
        if (!Array.isArray(supplied)) continue;
        for (const task of supplied) {
          if (out.length >= 128 || token?.isCancellationRequested) break;
          const descriptor = taskDescriptor(task, entry.type, ordinal++);
          if (!descriptor) continue;
          extensionTasks.set(descriptor.id, descriptor);
          out.push(descriptor);
        }
      }
      return out;
    },
    executeTask: async (task) => startTaskProcess(task),
    onDidStartTask: () => new Disposable(),
    onDidEndTask: () => new Disposable(),
    onDidStartTaskProcess: () => new Disposable(),
    onDidEndTaskProcess: () => new Disposable(),
  },

  scm: {
    createSourceControl(id, label, rootUri) {
      const source = { id, label, rootUri, groups: new Map(), _count: 0 };
      Object.defineProperty(source, "count", { get: () => source._count, set: (v) => { source._count = Number(v) || 0; emitScmUpdate(source); } });
      source.inputBox = { value: "", placeholder: "", enabled: true, visible: true };
      source.createResourceGroup = (gid, glabel) => {
        const group = { id: gid, label: glabel, _resourceStates: [], dispose() { source.groups.delete(gid); emitScmUpdate(source); } };
        Object.defineProperty(group, "resourceStates", { get: () => group._resourceStates, set: (v) => { group._resourceStates = Array.isArray(v) ? v.slice(0, 256) : []; emitScmUpdate(source); } });
        source.groups.set(gid, group);
        emitScmUpdate(source);
        return group;
      };
      source.dispose = () => { source.groups.clear(); scmSources.delete(id); notify("scm/dispose", { id }); };
      scmSources.set(id, source);
      notify("scm/create", { id, label, rootUri: rootUri?.toString?.() || "" });
      return source;
    },
  },

  debug: {
    activeDebugSession: undefined,
    breakpoints: [],
    onDidStartDebugSession: () => new Disposable(),
    onDidTerminateDebugSession: () => new Disposable(),
    onDidChangeActiveDebugSession: () => new Disposable(),
    onDidReceiveDebugSessionCustomEvent: () => new Disposable(),
    onDidChangeBreakpoints: () => new Disposable(),
    registerDebugConfigurationProvider(type, provider) {
      if (!type || !provider) return new Disposable();
      debugConfigurationProviders.set(String(type), provider);
      return new Disposable(() => { if (debugConfigurationProviders.get(String(type)) === provider) debugConfigurationProviders.delete(String(type)); });
    },
    registerDebugAdapterDescriptorFactory() { return new Disposable(); },
    registerDebugAdapterTrackerFactory() { return new Disposable(); },
    startDebugging: async (folderOrWorkspace, nameOrConfig) => {
      const config = typeof nameOrConfig === "object" ? nameOrConfig : { name: nameOrConfig };
      if (!config || (!config.type && !config.name)) return false;
      notify("debug/start", { folder: folderOrWorkspace?.uri?.toString?.() || "", config });
      return true;
    },
    stopDebugging: async (session) => {
      notify("debug/stop", { id: session?.id || "" });
      return true;
    },
  },

  authentication: {
    getSession: async () => undefined,
    onDidChangeSessions: () => new Disposable(),
    registerAuthenticationProvider() { return new Disposable(); },
  },

  extensions: {
    get all() { return [builtinGitExt, ...activeExtensions.values()]; },
    getExtension(id) {
      const low = String(id || "").toLowerCase();
      if (low === "vscode.git") return builtinGitExt;
      return activeExtensions.get(low);
    },
    onDidChange: () => new Disposable(),
  },
};

function guessLang(fp) {
  const low = String(fp || "").toLowerCase();
  if (low.endsWith(".ts")) return "typescript";
  if (low.endsWith(".tsx")) return "typescriptreact";
  if (low.endsWith(".js") || low.endsWith(".mjs") || low.endsWith(".cjs")) return "javascript";
  if (low.endsWith(".jsx")) return "javascriptreact";
  if (low.endsWith(".py")) return "python";
  if (low.endsWith(".rs")) return "rust";
  if (low.endsWith(".json") || low.endsWith(".jsonc")) return "json";
  if (low.endsWith(".toml")) return "toml";
  if (low.endsWith(".md")) return "markdown";
  if (low.endsWith(".k")) return "k";
  return "plaintext";
}

// Intercept BOTH CommonJS `require("vscode")` AND ESM `import "vscode"` on Node.js & Bun!
globalThis.__KSTUDIO_VSCODE_API__ = vscodeApi;
const origLoad = Module._load;
Module._load = function (request, parent, isMain) {
  if (request === "vscode") return vscodeApi;
  return origLoad.call(this, request, parent, isMain);
};
if (typeof Module.registerHooks === "function") {
  const esmSource = [
    "const api = globalThis.__KSTUDIO_VSCODE_API__;",
    "export default api;",
    ...Object.keys(vscodeApi).map((k) => `export const ${k} = api[${JSON.stringify(k)}];`),
  ].join("\n");
  Module.registerHooks({
    resolve(specifier, context, nextResolve) {
      if (specifier === "vscode") return { url: "kstudio-vscode:api", shortCircuit: true };
      return nextResolve(specifier, context);
    },
    load(url, context, nextLoad) {
      if (url === "kstudio-vscode:api") return { format: "module", source: esmSource, shortCircuit: true };
      return nextLoad(url, context);
    },
  });
}
if (typeof globalThis.Bun !== "undefined" && typeof globalThis.Bun.plugin === "function") {
  globalThis.Bun.plugin({
    name: "kstudio-vscode-shim",
    setup(build) {
      build.module("vscode", () => ({ exports: vscodeApi, loader: "object" }));
    },
  });
}

// Each Memento has its own state file. Never replace an unreadable state file with
// defaults. Write to a sibling first so a failed update keeps the previous state.
function makeMemento(dir) {
  const file = path.join(dir, "state.json");
  const readState = () => {
    try {
      const state = JSON.parse(fs.readFileSync(file, "utf8"));
      if (!state || typeof state !== "object" || Array.isArray(state)) throw new Error("Invalid extension state");
      return new Map(Object.entries(state));
    } catch (err) {
      if (err.code === "ENOENT") return new Map();
      throw err;
    }
  };
  let state = readState();
  return {
    get: (key, fallback) => state.has(key) ? state.get(key) : fallback,
    keys: () => [...state.keys()],
    async update(key, value) {
      const next = readState();
      if (value === undefined) next.delete(key);
      else next.set(key, value);
      const temp = path.join(dir, randomUUID() + ".tmp");
      try {
        fs.writeFileSync(temp, JSON.stringify(Object.fromEntries(next)), { flag: "wx", mode: 0o600 });
        fs.renameSync(temp, file);
        state = next;
      } finally {
        fs.rmSync(temp, { force: true });
      }
    },
    setKeysForSync() {},
  };
}

// SecretStorage uses a separate mode-0600 JSON file. Values are never sent back
// to the K side unless the extension explicitly asks for them through the API.
function makeSecretStore(file) {
  const readState = () => {
    try {
      const state = JSON.parse(fs.readFileSync(file, "utf8"));
      if (!state || typeof state !== "object" || Array.isArray(state)) throw new Error("Invalid secret store");
      return new Map(Object.entries(state).map(([k, v]) => [k, String(v)]));
    } catch (err) {
      if (err.code === "ENOENT") return new Map();
      throw err;
    }
  };
  const writeState = (next) => {
    fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
    const temp = path.join(path.dirname(file), randomUUID() + ".tmp");
    try {
      fs.writeFileSync(temp, JSON.stringify(Object.fromEntries(next)), { flag: "wx", mode: 0o600 });
      fs.renameSync(temp, file);
    } finally {
      fs.rmSync(temp, { force: true });
    }
  };
  let state = readState();
  const changed = new EventEmitter();
  const validKey = (key) => typeof key === "string" && key.length > 0 && key.length <= 256;
  return {
    async get(key) { return validKey(key) && state.has(key) ? state.get(key) : undefined; },
    async store(key, value) {
      if (!validKey(key) || typeof value !== "string" || value.length > 65536) throw new Error("Invalid secret");
      const next = new Map(state);
      next.set(key, value);
      writeState(next);
      state = next;
      changed.fire({ key });
    },
    async delete(key) {
      if (!validKey(key)) return;
      if (!state.has(key)) return;
      const next = new Map(state);
      next.delete(key);
      writeState(next);
      state = next;
      changed.fire({ key });
    },
    onDidChange: changed.event,
  };
}

// --- RPC Method Handlers ---
async function handleActivate(params) {
  if (!workspaceTrusted || params.workspaceRoot !== workspaceRoot) {
    return { ok: false, activationMs: 0, error: "Workspace authorization required" };
  }
  const t0 = Date.now();
  const extDir = params.extDir;
  const pkgPath = path.join(extDir, "package.json");
  if (!fs.existsSync(pkgPath)) {
    return { ok: false, activationMs: Date.now() - t0, error: "package.json not found" };
  }
  const pkg = JSON.parse(fs.readFileSync(pkgPath, "utf8"));
  const extId = (params.extId || `${pkg.publisher}.${pkg.name}`).toLowerCase();
  loadConfiguration();
  // Seed all default config properties from `contributes.configuration`
  const cfgs = pkg.contributes && pkg.contributes.configuration
    ? (Array.isArray(pkg.contributes.configuration) ? pkg.contributes.configuration : [pkg.contributes.configuration])
    : [];
  for (const c of cfgs) {
    if (c && c.properties && typeof c.properties === "object") {
      for (const [k, defObj] of Object.entries(c.properties)) {
        if (defObj) configSchemas.set(k, defObj);
        if (defObj && Object.prototype.hasOwnProperty.call(defObj, "default")) {
          configDefaults.set(k, defObj.default);
          if (!configStore.has(k)) configStore.set(k, defObj.default);
        }
      }
    }
  }
  if (!pkg.main) {
    return { ok: true, activationMs: Date.now() - t0, commandsCount: registeredCommands.size, formattersCount: formattingProviders.length };
  }
  let entry = path.resolve(extDir, pkg.main);
  if (!fs.existsSync(entry) && fs.existsSync(entry + ".js")) entry += ".js";
  if (!fs.existsSync(entry)) {
    return { ok: false, activationMs: Date.now() - t0, error: `main entry missing: ${pkg.main}` };
  }
  if (!profileRoot || !path.isAbsolute(profileRoot) || !/^[a-z0-9_-][a-z0-9._-]*$/.test(extId)) {
    return { ok: false, activationMs: Date.now() - t0, error: "Invalid extension profile or ID" };
  }
  const storageRoot = path.join(profileRoot, "extensionStorage", extId);
  const workspaceDir = path.join(storageRoot, "workspaces", workspaceKey);
  const globalDir = path.join(storageRoot, "global");
  const context = {
    subscriptions: [],
    extensionPath: extDir,
    extensionUri: Uri.file(extDir),
    globalState: makeMemento(globalDir),
    workspaceState: makeMemento(workspaceDir),
    secrets: makeSecretStore(path.join(storageRoot, "secrets.json")),
    storagePath: path.join(workspaceDir, "files"),
    storageUri: Uri.file(path.join(workspaceDir, "files")),
    globalStoragePath: path.join(globalDir, "files"),
    globalStorageUri: Uri.file(path.join(globalDir, "files")),
    logPath: path.join(storageRoot, "logs"),
    logUri: Uri.file(path.join(storageRoot, "logs")),
    extensionMode: 1,
    environmentVariableCollection: { persistent: false, replace() {}, append() {}, prepend() {}, get() {}, forEach() {}, delete() {}, clear() {} },
    asAbsolutePath: (rel) => path.join(extDir, rel),
    extension: { id: extId, extensionUri: Uri.file(extDir), extensionPath: extDir, isActive: true, packageJSON: pkg, exports: undefined },
  };
  fs.mkdirSync(context.storagePath, { recursive: true });
  fs.mkdirSync(context.globalStoragePath, { recursive: true });
  fs.mkdirSync(context.logPath, { recursive: true });

  try {
    const req = Module.createRequire(pkgPath);
    let mod;
    try { mod = req(entry); } catch { mod = await import(pathToFileURL(entry).href); }
    let exportsVal;
    if (typeof mod.activate === "function") exportsVal = await mod.activate(context);
    else if (mod.default && typeof mod.default.activate === "function") exportsVal = await mod.default.activate(context);
    context.extension.exports = exportsVal;
    activeExtensions.set(extId, context.extension);
    return {
      ok: true,
      activationMs: Date.now() - t0,
      commandsCount: registeredCommands.size,
      formattersCount: formattingProviders.length,
    };
  } catch (e) {
    return { ok: false, activationMs: Date.now() - t0, error: String(e && e.message ? e.message : e) };
  }
}

async function handleSyncDoc(params) {
  if (params.event === "__custom_open") {
    const provider = customEditorProviders.get(String(params.languageId || ""));
    if (!provider) return { ok: false, error: "no custom editor provider registered" };
    const uri = Uri.parse(params.filePath || "");
    const doc = await provider.openCustomDocument(uri, { backupId: undefined, untitledDocumentData: undefined }, { isCancellationRequested: false, onCancellationRequested: () => new Disposable() });
    const panel = makeWebviewObj(`custom_${nextWebviewId++}`, String(params.languageId || "custom"), String(params.languageId || "custom"), false, {});
    await provider.resolveCustomEditor(doc, panel, { isCancellationRequested: false, onCancellationRequested: () => new Disposable() });
    return { ok: true, uri: uri.toString() };
  }
  if (params.event === "__uri_open") {
    if (!uriHandler) return { ok: false, error: "no URI handler registered" };
    await uriHandler.handleUri(Uri.parse(params.filePath || ""));
    return { ok: true, uri: Uri.parse(params.filePath || "").toString() };
  }
  if (params.event === "__theme_update") {
    const next = Math.max(1, Math.min(4, Number(params.cursorLine || 1) || 1));
    if (next !== activeThemeKind) {
      activeThemeKind = next;
      onDidChangeActiveColorTheme.fire({ kind: activeThemeKind });
    }
    return { ok: true, version: 0, themeKind: activeThemeKind };
  }
  const fp = path.resolve(params.filePath || "untitled.txt");
  const lang = params.languageId || guessLang(fp);
  const text = params.text || "";
  const prev = openDocuments.get(fp);
  const nextVer = prev ? prev.version + 1 : 1;
  const doc = makeTextDocument(fp, lang, text, nextVer);
  openDocuments.set(fp, doc);
  const ed = makeTextEditor(doc, params.cursorLine || 0, params.cursorCol || 0);
  vscodeApi.window.activeTextEditor = ed;
  vscodeApi.window.visibleTextEditors = [ed];
  if (params.event === "open" || !prev) {
    onDidOpenTextDocument.fire(doc);
    onDidChangeActiveTextEditor.fire(ed);
    onDidChangeTextEditorSelection.fire({ textEditor: ed, selections: ed.selections, kind: 1 });
  } else if (params.event === "save") {
    onDidSaveTextDocument.fire(doc);
  } else if (params.event === "close") {
    openDocuments.delete(fp);
    onDidCloseTextDocument.fire(doc);
  } else {
    onDidChangeTextDocument.fire({
      document: doc,
      contentChanges: [{ range: new Range(0, 0, Math.max(0, prev.lineCount), 0), rangeOffset: 0, rangeLength: prev.getText().length, text }],
      reason: undefined,
    });
    onDidChangeTextEditorSelection.fire({ textEditor: ed, selections: ed.selections, kind: 1 });
  }
  if (params.event === "close") {
    const idx = activeTabGroup.tabs.findIndex((t) => t.input && t.input.uri && t.input.uri.fsPath === fp);
    if (idx >= 0) {
      const [removed] = activeTabGroup.tabs.splice(idx, 1);
      onDidChangeTabs.fire({ opened: [], closed: [removed], changed: [] });
    }
  } else {
    let tab = activeTabGroup.tabs.find((t) => t.input && t.input.uri && t.input.uri.fsPath === fp);
    if (!tab) {
      tab = { label: path.basename(fp), group: activeTabGroup, input: new TabInputText(doc.uri), isActive: true, isDirty: false, isPinned: false, isPreview: false };
      activeTabGroup.tabs.push(tab);
      onDidChangeTabs.fire({ opened: [tab], closed: [], changed: [] });
    } else {
      onDidChangeTabs.fire({ opened: [], closed: [], changed: [tab] });
    }
    activeTabGroup.activeTab = tab;
  }
  return { ok: true, version: nextVer };
}

async function handleFormat(params) {
  const t0 = Date.now();
  const doc = makeTextDocument(params.filePath || "untitled.js", params.languageId || "javascript", params.text || "");
  const opts = { tabSize: params.tabSize || 2, insertSpaces: true };
  const token = new CancellationTokenSource().token;
  for (let i = formattingProviders.length - 1; i >= 0; i--) {
    const { selector, provider } = formattingProviders[i];
    if (!selectorMatches(selector, doc)) continue;
    try {
      const edits = await provider.provideDocumentFormattingEdits(doc, opts, token);
      if (edits && edits.length > 0) {
        const formatted = applyTextEdits(params.text || "", edits);
        return { ok: true, changed: formatted !== (params.text || ""), text: formatted, elapsedMs: Date.now() - t0 };
      }
      return { ok: true, changed: false, text: params.text || "", elapsedMs: Date.now() - t0 };
    } catch (e) {
      return { ok: false, changed: false, error: String(e && e.message ? e.message : e), elapsedMs: Date.now() - t0 };
    }
  }
  return { ok: false, changed: false, error: `no formatting provider for ${doc.languageId}`, elapsedMs: Date.now() - t0 };
}

async function handleHover(params) {
  const fp = path.resolve(params.filePath || "untitled.txt");
  const doc = openDocuments.get(fp) || makeTextDocument(fp, params.languageId || guessLang(fp), params.text || "");
  const pos = new Position(params.line || 0, params.col || 0);
  const token = new CancellationTokenSource().token;
  for (let i = hoverProviders.length - 1; i >= 0; i--) {
    const { selector, provider } = hoverProviders[i];
    if (!selectorMatches(selector, doc)) continue;
    try {
      const h = await provider.provideHover(doc, pos, token);
      if (h && h.contents && h.contents.length) {
        const txt = h.contents.map((c) => (typeof c === "string" ? c : c.value || "")).filter(Boolean).join("\n");
        if (txt) return { ok: true, text: txt.slice(0, 1024) };
      }
    } catch {}
  }
  return { ok: false, text: "" };
}

async function handleWebviewMessage(params) {
  const p = webviewPanels.get(params.id);
  if (!p) return { ok: false, error: "webview not found" };
  p._fireMessage(params.message);
  return { ok: true };
}

async function handleCancelProgress(params) {
  const id = Number(params && params.id);
  const state = Number.isFinite(id) ? activeProgress.get(id) : undefined;
  if (!state) return { ok: false, error: "progress not found" };
  if (!state.cancellable) return { ok: false, error: "progress is not cancellable" };
  state.source.cancel();
  return { ok: true };
}

async function handleFetchTasks() {
  if (!workspaceTrusted) return { ok: false, error: "Workspace authorization required", tasks: [] };
  const token = new CancellationTokenSource().token;
  const tasks = await vscodeApi.tasks.fetchTasks(token);
  return { ok: true, tasks };
}

async function handleExecuteExtensionTask(params) {
  if (!workspaceTrusted) return { ok: false, error: "Workspace authorization required" };
  const id = String(params?.taskId || "");
  if (!id || !extensionTasks.has(id)) return { ok: false, error: "Unknown extension task" };
  try {
    const execution = await vscodeApi.tasks.executeTask({ id });
    return { ok: true, runId: execution.id, processId: await execution.processId };
  } catch (e) {
    return { ok: false, error: String(e && e.message ? e.message : e) };
  }
}

// --- Serialized JSON-RPC Loop ---
const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
let reqChain = Promise.resolve();
rl.on("line", (line) => {
  if (!line.trim()) return;
  let parsed;
  try { parsed = JSON.parse(line); } catch { return; }
  // Interaction responses are deliberately out-of-band so the IDE can answer
  // while an extension command is awaiting showQuickPick/showInputBox.
  if (parsed.method === "interaction/respond") {
    const accepted = resolveInteraction(parsed.params || {});
    if (parsed.id !== undefined) send({ jsonrpc: "2.0", id: parsed.id, result: { ok: accepted } });
    return;
  }
  if (parsed.method === "clipboard/readResult") {
    const id = Number(parsed.params && parsed.params.id);
    const resolve = pendingClipboardReads.get(id);
    if (resolve) {
      pendingClipboardReads.delete(id);
      resolve(String((parsed.params && parsed.params.text) || ""));
    }
    return;
  }
  if (parsed.method === "url/openResult") {
    const id = Number(parsed.params && parsed.params.id);
    const resolve = pendingExternalOpens.get(id);
    if (resolve) {
      pendingExternalOpens.delete(id);
      resolve(!!(parsed.params && parsed.params.ok));
    }
    return;
  }
  // Cancellation is intentionally out-of-band. A long-running extension command
  // must not block the request that cancels its progress token.
  if (parsed.method === "cancelProgress") {
    Promise.resolve(handleCancelProgress(parsed.params || {}))
      .then((result) => send({ jsonrpc: "2.0", id: parsed.id, result }))
      .catch((e) => send({ jsonrpc: "2.0", id: parsed.id, result: { ok: false, error: String(e) } }));
    return;
  }
  reqChain = reqChain.then(async () => {
    const req = parsed;
    const id = req.id;
    try {
      if (req.method === "shutdown") {
        send({ jsonrpc: "2.0", id, result: { ok: true } });
        process.exit(0);
      } else if (req.method === "activateExtension") {
        send({ jsonrpc: "2.0", id, result: await handleActivate(req.params || {}) });
      } else if (req.method === "syncDocument") {
        send({ jsonrpc: "2.0", id, result: await handleSyncDoc(req.params || {}) });
      } else if (req.method === "formatDocument") {
        send({ jsonrpc: "2.0", id, result: await handleFormat(req.params || {}) });
      } else if (req.method === "hoverDocument") {
        send({ jsonrpc: "2.0", id, result: await handleHover(req.params || {}) });
      } else if (req.method === "webviewMessage") {
        send({ jsonrpc: "2.0", id, result: await handleWebviewMessage(req.params || {}) });
      } else if (req.method === "cancelProgress") {
        send({ jsonrpc: "2.0", id, result: await handleCancelProgress(req.params || {}) });
      } else if (req.method === "fetchExtensionTasks") {
        send({ jsonrpc: "2.0", id, result: await handleFetchTasks(req.params || {}) });
      } else if (req.method === "executeExtensionTask") {
        send({ jsonrpc: "2.0", id, result: await handleExecuteExtensionTask(req.params || {}) });
      } else if (req.method === "executeCommand") {
        const cmd = (req.params || {}).command;
        const fn = registeredCommands.get(cmd);
        if (!fn) {
          send({ jsonrpc: "2.0", id, result: { ok: false, message: `command not registered: ${cmd}` } });
        } else {
          const r = await fn(...((req.params && req.params.args) || []));
          send({ jsonrpc: "2.0", id, result: { ok: true, message: r !== undefined ? String(r) : "ok" } });
        }
      } else {
        send({ jsonrpc: "2.0", id, result: { ok: false, error: `unknown method: ${req.method}` } });
      }
    } catch (e) {
      const error = String(e && e.message ? e.message : e);
      // Keep both fields for clients that expose command failures as a user-facing message.
      send({ jsonrpc: "2.0", id, result: { ok: false, error, message: error } });
    }
  });
});
