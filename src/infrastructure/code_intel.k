// KStudio Infrastructure Layer: Pure-K Workspace Code Intelligence.
// Provides workspace symbol indexing, context-aware completion, Go-to-Definition, and Find References.

namespace code_intel;

import std;
import os;
import path;
import src.domain.ide_state;
import src.domain.text_buffer;
import src.domain.syntax_lexer;
import src.infrastructure.k_tools;

const MAX_WS_SYMBOLS: i64 = 1500;
const MAX_INDEX_FILES: i64 = 180;
const MAX_COMP_ITEMS: i64 = 16;

fn is_source_ext(name: const u8[:]) -> bool {
    return ends_with(name, ".k") || ends_with(name, ".rs") || ends_with(name, ".ts") ||
           ends_with(name, ".tsx") || ends_with(name, ".js") || ends_with(name, ".py");
}

fn is_skip_dir(name: const u8[:]) -> bool {
    return name.len == 0 || name[0] == '.' || name == "target" || name == "node_modules" ||
           name == "build" || name == "dist" || name == "__pycache__";
}

fn cpy96(dst: u8[..96]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 96 { 96 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 64 { 64 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy256(dst: u8[..256]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 256 { 256 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn index_file_symbols(full_path: const u8[:], rel_path: const u8[:],
                      out_syms: ide_state::WorkspaceSymbol[>..]&) {
    if out_syms.len >= MAX_WS_SYMBOLS { return; }
    var raw: u8[>..] = [];
    if !os::read_file(full_path, raw) { return; }
    if raw.len > 524288 { return; } // skip huge generated blobs >512KB
    var pos: i64 = 0;
    var ln: i64 = 0;
    while pos < raw.len && out_syms.len < MAX_WS_SYMBOLS {
        var end = pos;
        while end < raw.len && raw[end] != '\n' { end += 1; }
        var le = end;
        if le > pos && raw[le - 1] == '\r' { le -= 1; }
        var osym = ide_state::OutlineSymbol { .. };
        if ide_state::extract_outline_line(raw[pos..le], ln, osym) {
            if osym.kind != ide_state::SYM_HEADING {
                var ws = ide_state::WorkspaceSymbol { line: ln, kind: osym.kind, .. };
                cpy96(ws.name, osym.name[..]);
                cpy256(ws.rel_path, rel_path);
                out_syms.push(ws);
            }
        }
        ln += 1;
        pos = end + 1;
    }
}

struct DirJob {
    full:  u8[..512] = "",
    rel:   u8[..256] = "",
    depth: i32       = 0,
}

fn cpy512(dst: u8[..512]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 512 { 512 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn index_workspace_symbols(root: const u8[:], out_syms: ide_state::WorkspaceSymbol[>..]&) -> i64 {
    out_syms.clear();
    if root.len == 0 { return 0; }
    var queue: DirJob[>..] = [];
    var root_job = DirJob { depth: 0, .. };
    cpy512(root_job.full, root);
    queue.push(root_job);

    var files_seen: i64 = 0;
    var head: i64 = 0;
    var list: u8[>..] = [];
    var full: u8[>..] = [];
    var rel: u8[>..] = [];
    while head < queue.len && files_seen < MAX_INDEX_FILES && out_syms.len < MAX_WS_SYMBOLS {
        let cur = queue[head];
        head += 1;
        if cur.depth > 4 { continue; }
        list.clear();
        if !os::list_dir(cur.full[..], list) { continue; }
        var pos: i64 = 0;
        while pos < list.len && files_seen < MAX_INDEX_FILES && out_syms.len < MAX_WS_SYMBOLS {
            var end = pos;
            while end < list.len && list[end] != '\n' { end += 1; }
            if end > pos {
                let name = list[pos..end];
                if !is_skip_dir(name) {
                    full.clear();
                    path::join(cur.full[..], name, full);
                    rel.clear();
                    if cur.rel.len > 0 {
                        rel.append(cur.rel[..]);
                        rel.push('/');
                    }
                    rel.append(name);
                    if os::is_dir(full[..]) {
                        if queue.len < 256 && cur.depth < 4 {
                            var nxt = DirJob { depth: cur.depth + 1, .. };
                            cpy512(nxt.full, full[..]);
                            cpy256(nxt.rel, rel[..]);
                            queue.push(nxt);
                        }
                    } else if is_source_ext(name) {
                        files_seen += 1;
                        index_file_symbols(full[..], rel[..], out_syms);
                    }
                }
            }
            pos = end + 1;
        }
    }
    return out_syms.len;
}

fn word_under_cursor(buf: const text_buffer::TextBuffer&, out: u8[..96]&) -> bool {
    out.clear();
    if buf.lines.len == 0 { return false; }
    let ln = text_buffer::clamp_line(buf.cursor_line, buf.lines.len);
    let line_tmp = text_buffer::line_text(buf, ln);
    let n = line_tmp.len;
    if n == 0 { return false; }
    var c = buf.cursor_col;
    if c > n { c = n; }
    if c == n && c > 0 { c -= 1; }
    if !ide_state::is_word_byte(line_tmp[c]) && c > 0 && ide_state::is_word_byte(line_tmp[c - 1]) {
        c -= 1;
    }
    if !ide_state::is_word_byte(line_tmp[c]) { return false; }
    var s = c;
    while s > 0 && ide_state::is_word_byte(line_tmp[s - 1]) { s -= 1; }
    var e = c + 1;
    while e < n && ide_state::is_word_byte(line_tmp[e]) { e += 1; }
    cpy96(out, line_tmp[s..e]);
    return out.len > 0;
}

fn ident_prefix_at_cursor(buf: const text_buffer::TextBuffer&, out_prefix: u8[..96]&, start_col_out: i64&) -> bool {
    out_prefix.clear();
    start_col_out = buf.cursor_col;
    if buf.lines.len == 0 { return false; }
    let ln = text_buffer::clamp_line(buf.cursor_line, buf.lines.len);
    let line_tmp = text_buffer::line_text(buf, ln);
    var c = buf.cursor_col;
    if c > line_tmp.len { c = line_tmp.len; }
    var s = c;
    while s > 0 && ide_state::is_word_byte(line_tmp[s - 1]) { s -= 1; }
    start_col_out = s;
    if c > s {
        cpy96(out_prefix, line_tmp[s..c]);
    }
    return true;
}

fn lower_ascii(b: u8) -> u8 {
    if b >= 'A' && b <= 'Z' { return b + 32; }
    return b;
}

fn score_completion(cand: const u8[:], prefix: const u8[:]) -> i32 {
    if prefix.len == 0 { return 10; }
    if cand.len < prefix.len { return -1; }
    // Exact prefix match (case-sensitive)
    var exact_pre = true;
    var ci_pre = true;
    for i in prefix.len {
        if cand[i] != prefix[i] { exact_pre = false; }
        if lower_ascii(cand[i]) != lower_ascii(prefix[i]) { ci_pre = false; break; }
    }
    if exact_pre { return 100 - (if cand.len - prefix.len > 40 { 40 } else { (cand.len - prefix.len) as! i32 }); }
    if ci_pre { return 75 - (if cand.len - prefix.len > 30 { 30 } else { (cand.len - prefix.len) as! i32 }); }
    // Subsequence fuzzy match
    var pi: i64 = 0;
    for ci in cand.len {
        if pi < prefix.len && lower_ascii(cand[ci]) == lower_ascii(prefix[pi]) { pi += 1; }
    }
    if pi == prefix.len { return 40; }
    return -1;
}

fn push_unique_comp(out: ide_state::CompletionItem[>..]&, label: const u8[:], detail: const u8[:],
                    kind: i32, score: i32) {
    if label.len == 0 || score < 0 { return; }
    for i in out.len {
        if out[i].label[..] == label {
            if score > out[i].score { out[i].score = score; }
            return;
        }
    }
    var item = ide_state::CompletionItem { kind: kind, score: score, .. };
    cpy96(item.label, label);
    cpy64(item.detail, detail);
    if out.len < MAX_COMP_ITEMS {
        out.push(item);
        return;
    }
    // Replace lowest-scoring slot if better
    var min_i: i64 = 0;
    for i in 1..out.len {
        if out[i].score < out[min_i].score { min_i = i; }
    }
    if score > out[min_i].score {
        out[min_i] = item;
    }
}

fn sort_completions(out: ide_state::CompletionItem[>..]&) {
    var i: i64 = 1;
    while i < out.len {
        let cur = out[i];
        var j = i - 1;
        while j >= 0 && out[j].score < cur.score {
            out[j + 1] = out[j];
            j -= 1;
        }
        out[j + 1] = cur;
        i += 1;
    }
}

fn complete_at(buf: const text_buffer::TextBuffer&, lang_id: i32,
               ws_syms: const ide_state::WorkspaceSymbol[:],
               out_items: ide_state::CompletionItem[>..]&) -> i64 {
    out_items.clear();
    var prefix: u8[..96] = "";
    var start_col: i64 = 0;
    let _ = ident_prefix_at_cursor(buf, prefix, start_col);

    // 1. Workspace symbols
    for i in ws_syms.len {
        let sc = score_completion(ws_syms[i].name[..], prefix[..]);
        if sc >= 0 {
            let ck = if ws_syms[i].kind == ide_state::SYM_STRUCT || ws_syms[i].kind == ide_state::SYM_ENUM {
                ide_state::COMP_STRUCT
            } else if ws_syms[i].kind == ide_state::SYM_CONST {
                ide_state::COMP_CONST
            } else {
                ide_state::COMP_FN
            };
            push_unique_comp(out_items, ws_syms[i].name[..], ws_syms[i].rel_path[..], ck, sc + 8);
        }
    }

    // 2. Local identifiers from current buffer (bounded scan of up to 400 lines around cursor)
    let total = buf.lines.len;
    let scan_lo = if buf.cursor_line > 200 { buf.cursor_line - 200 } else { 0 };
    let scan_hi = if buf.cursor_line + 200 < total { buf.cursor_line + 200 } else { total };
    for ln in scan_lo..scan_hi {
        let line_tmp = buf.lines[ln].text[..];
        var p: i64 = 0;
        while p < line_tmp.len {
            if syntax_lexer::is_ident_start(line_tmp[p]) {
                var e = p + 1;
                while e < line_tmp.len && syntax_lexer::is_ident_cont(line_tmp[e]) { e += 1; }
                let w = line_tmp[p..e];
                if w.len >= 2 && w != prefix[..] && !syntax_lexer::is_keyword(w, lang_id) {
                    let sc = score_completion(w, prefix[..]);
                    if sc >= 0 {
                        push_unique_comp(out_items, w, "local", ide_state::COMP_LOCAL, sc);
                    }
                }
                p = e;
            } else {
                p += 1;
            }
        }
    }

    // 3. Language keywords
    if lang_id == ide_state::LANG_K {
        let kws: const u8[:][14] = [
            "fn", "struct", "let", "var", "const", "import", "namespace",
            "return", "requires", "ensures", "invariant", "defer", "while", "match"
        ];
        for k in 14 {
            let sc = score_completion(kws[k], prefix[..]);
            if sc >= 0 { push_unique_comp(out_items, kws[k], "keyword", ide_state::COMP_KEYWORD, sc - 5); }
        }
    } else if lang_id == ide_state::LANG_RUST {
        let kws: const u8[:][10] = [
            "fn", "struct", "enum", "impl", "trait", "pub", "let", "mut", "match", "return"
        ];
        for k in 10 {
            let sc = score_completion(kws[k], prefix[..]);
            if sc >= 0 { push_unique_comp(out_items, kws[k], "keyword", ide_state::COMP_KEYWORD, sc - 5); }
        }
    } else {
        let kws: const u8[:][8] = [
            "function", "const", "let", "class", "return", "import", "export", "async"
        ];
        for k in 8 {
            let sc = score_completion(kws[k], prefix[..]);
            if sc >= 0 { push_unique_comp(out_items, kws[k], "keyword", ide_state::COMP_KEYWORD, sc - 5); }
        }
    }

    sort_completions(out_items);
    return out_items.len;
}

fn goto_definition(word: const u8[:], cur_rel: const u8[:],
                   ws_syms: const ide_state::WorkspaceSymbol[:],
                   out_rel: u8[..256]&, out_line: i64&) -> bool {
    out_rel.clear();
    out_line = 0;
    if word.len == 0 { return false; }
    // Prefer exact symbol in current file first
    for i in ws_syms.len {
        if ws_syms[i].name[..] == word && ws_syms[i].rel_path[..] == cur_rel {
            cpy256(out_rel, ws_syms[i].rel_path[..]);
            out_line = ws_syms[i].line;
            return true;
        }
    }
    // Otherwise match anywhere in workspace
    for i in ws_syms.len {
        if ws_syms[i].name[..] == word {
            cpy256(out_rel, ws_syms[i].rel_path[..]);
            out_line = ws_syms[i].line;
            return true;
        }
    }
    return false;
}

fn find_references(root: const u8[:], word: const u8[:], out_hits: k_tools::SearchHit[>..]&) -> i64 {
    out_hits.clear();
    if root.len == 0 || word.len == 0 { return 0; }
    let _ = k_tools::search_workspace_ex(root, word, true, true, false, "", "", out_hits);
    return out_hits.len;
}
