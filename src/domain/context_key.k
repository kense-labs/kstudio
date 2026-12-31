// KStudio Domain Layer: VS Code-Compatible Context-Key (`when`) Expression Engine.
// Supports `!`, `&&`, `||`, `==`, `!=`, and workbench context keys (`editorTextFocus`,
// `terminalFocus`, `inDebugMode`, `sideBarVisible`, `editorLangId`, `resourceExtname`, etc.).
// Pure domain module with zero OS/UI dependencies — formally verified via `k verify --solver builtin`.

namespace context_key;

import std;
import regex;

struct WorkbenchContext {
    editor_text_focus: bool     = false,
    terminal_focus:    bool     = false,
    in_debug_mode:     bool     = false,
    sidebar_visible:   bool     = true,
    bottom_visible:    bool     = false,
    diff_active:       bool     = false,
    webview_active:    bool     = false,
    has_open_editor:   bool     = false,
    editor_has_sel:    bool     = false,
    editor_lang_id:    u8[..256] = "",
    resource_ext:      u8[..16] = "",
    active_viewlet:    u8[..32] = "",
}

fn eval_not(v: bool) -> bool
    ensures exact: result == !v
{
    return !v;
}

fn eval_and(a: bool, b: bool) -> bool
    ensures exact: result == (a && b)
{
    return a && b;
}

fn eval_or(a: bool, b: bool) -> bool
    ensures exact: result == (a || b)
{
    return a || b;
}

fn eval_eq_match(strings_equal: bool, negated: bool) -> bool
    ensures exact: result == (if negated { !strings_equal } else { strings_equal })
{
    if negated { return !strings_equal; }
    return strings_equal;
}

fn lookup_bool_key(ctx: const WorkbenchContext&, key: const u8[:]) -> bool {
    if key == "editorTextFocus" || key == "editorFocus" { return ctx.editor_text_focus; }
    if key == "terminalFocus" { return ctx.terminal_focus; }
    if key == "inDebugMode" { return ctx.in_debug_mode; }
    if key == "sideBarVisible" { return ctx.sidebar_visible; }
    if key == "panelVisible" { return ctx.bottom_visible; }
    if key == "isInDiffEditor" { return ctx.diff_active; }
    if key == "activeWebviewPanelId" { return ctx.webview_active; }
    if key == "editorIsOpen" { return ctx.has_open_editor; }
    if key == "editorHasSelection" { return ctx.editor_has_sel; }
    if key == "true" { return true; }
    if key == "false" { return false; }
    return false;
}

fn lookup_str_key(ctx: const WorkbenchContext&, key: const u8[:]) -> const u8[:] {
    if key == "editorLangId" { return ctx.editor_lang_id[..]; }
    if key == "resourceExtname" { return ctx.resource_ext[..]; }
    if key == "activeViewlet" { return ctx.active_viewlet[..]; }
    return "";
}

fn strip_quotes(s: const u8[:]) -> const u8[:] {
    let t = trim(s);
    if t.len >= 2 && ((t[0] == '\'' && t[t.len - 1] == '\'') || (t[0] == '"' && t[t.len - 1] == '"')) {
        return t[1..t.len - 1];
    }
    return t;
}

fn context_regex_match(value: const u8[:], pattern: const u8[:]) -> bool {
    var err: u8[>..] = [];
    let re = regex::compile(pattern, err);
    if err.len > 0 { return false; }
    let start, _ = regex::find(re, value);
    return start >= 0;
}

fn context_list_contains(value: const u8[:], raw_list: const u8[:]) -> bool {
    var i: i64 = 0;
    while i <= raw_list.len {
        var end: i64 = -1;
        var scan = i;
        while scan < raw_list.len {
            if raw_list[scan] == ',' { end = scan; break; }
            scan += 1;
        }
        let stop = if end < 0 { raw_list.len } else { end };
        if strip_quotes(trim(raw_list[i..stop])) == value { return true; }
        if end < 0 { break; }
        i = end + 1;
    }
    return false;
}

fn has_outer_parens(expr: const u8[:]) -> bool {
    if expr.len < 2 || expr[0] != '(' || expr[expr.len - 1] != ')' { return false; }
    var depth: i64 = 0;
    for i in expr.len {
        if expr[i] == '(' {
            depth += 1;
        } else if expr[i] == ')' {
            depth -= 1;
            if depth == 0 && i + 1 < expr.len { return false; }
            if depth < 0 { return false; }
        }
    }
    return depth == 0;
}

recursive fn eval_atom(ctx: const WorkbenchContext&, raw_atom: const u8[:]) -> bool {
    let a = trim(raw_atom);
    if a.len == 0 { return true; }
    if has_outer_parens(a) {
        return eval_when(ctx, a[1..a.len - 1]);
    }
    // Check `==` or `!=`
    let eq_pos = find(a, "==");
    if eq_pos > 0 {
        let k = trim(a[0..eq_pos]);
        let v = strip_quotes(a[(eq_pos + 2)..a.len]);
        if v == "true" || v == "false" {
            return lookup_bool_key(ctx, k) == (v == "true");
        }
        return eval_eq_match(lookup_str_key(ctx, k) == v, false);
    }
    let ne_pos = find(a, "!=");
    if ne_pos > 0 {
        let k = trim(a[0..ne_pos]);
        let v = strip_quotes(a[(ne_pos + 2)..a.len]);
        if v == "true" || v == "false" {
            return lookup_bool_key(ctx, k) != (v == "true");
        }
        return eval_eq_match(lookup_str_key(ctx, k) == v, true);
    }
    let regex_pos = find(a, "=~");
    if regex_pos > 0 {
        let k = trim(a[0..regex_pos]);
        let v = strip_quotes(a[(regex_pos + 2)..a.len]);
        return context_regex_match(lookup_str_key(ctx, k), v);
    }
    let not_in_pos = find(a, " not in ");
    if not_in_pos > 0 {
        let k = trim(a[0..not_in_pos]);
        let values = a[(not_in_pos + 8)..a.len];
        return !context_list_contains(lookup_str_key(ctx, k), values);
    }
    let in_pos = find(a, " in ");
    if in_pos > 0 {
        let k = trim(a[0..in_pos]);
        let values = a[(in_pos + 4)..a.len];
        return context_list_contains(lookup_str_key(ctx, k), values);
    }
    if a[0] == '!' {
        return eval_not(lookup_bool_key(ctx, trim(a[1..a.len])));
    }
    return lookup_bool_key(ctx, a);
}

// Evaluate a VS Code `when` clause (`||` outer disjunction, `&&` inner conjunction).
recursive fn eval_when(ctx: const WorkbenchContext&, expr: const u8[:]) -> bool {
    let e = trim(expr);
    if e.len == 0 { return true; }
    if has_outer_parens(e) {
        return eval_when(ctx, e[1..e.len - 1]);
    }
    // Split by `||`
    var or_res = false;
    var i: i64 = 0;
    while i < e.len {
        var or_end = e.len;
        var k = i;
        while k + 1 < e.len {
            if e[k] == '|' && e[k + 1] == '|' { or_end = k; break; }
            k += 1;
        }
        let clause = trim(e[i..or_end]);
        // Split clause by `&&`
        var and_res = true;
        var j: i64 = 0;
        while j < clause.len {
            var and_end = clause.len;
            var m = j;
            while m + 1 < clause.len {
                if clause[m] == '&' && clause[m + 1] == '&' { and_end = m; break; }
                m += 1;
            }
            and_res = eval_and(and_res, eval_atom(ctx, clause[j..and_end]));
            j = if and_end + 2 <= clause.len { and_end + 2 } else { clause.len };
        }
        or_res = eval_or(or_res, and_res);
        i = if or_end + 2 <= e.len { or_end + 2 } else { e.len };
    }
    return or_res;
}
