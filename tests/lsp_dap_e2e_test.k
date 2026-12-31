// KStudio Real Live E2E Test Suite: Live `k lsp --stdio` (v3.17) + Live `k dap` (Xcode lldb-dap).
// Verifies bidirectional stdio pipes, UTF-16 mapping, JSON-RPC 2.0, diagnostics, hover, definition,
// document symbols, real breakpoint hit, stack trace, variable inspection, stepping, and clean exit.

import std;
import os;
import kstudio from "..";
import kstudio.src.domain.lsp_protocol;
import kstudio.src.domain.debug_state;
import kstudio.src.domain.syntax_lexer;
import kstudio.src.domain.ide_state;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.infrastructure.lsp_client;
import kstudio.src.infrastructure.dap_client;
import kstudio.src.infrastructure.ext_registry;
import kstudio.src.infrastructure.terminal_pty;
import kstudio.src.infrastructure.platform_adapter;

var g_pass: i32 = 0;
var g_fail: i32 = 0;

fn check(cond: bool, msg: const u8[:]) {
    if cond {
        g_pass += 1;
    } else {
        g_fail += 1;
        print("FAIL: ", msg, "\n");
    }
}

fn test_utf16_mapping() {
    // "fn 你好() 🚀"
    // 'f'(1b,1u) 'n'(1b,1u) ' '(1b,1u) '你'(3b,1u) '好'(3b,1u) '('(1b,1u) ')'(1b,1u) ' '(1b,1u) '🚀'(4b,2u)
    let line = "fn 你好() 🚀";
    check(lsp_protocol::utf8_col_to_utf16(line, 0) == 0, "utf16 col 0");
    check(lsp_protocol::utf8_col_to_utf16(line, 3) == 3, "utf16 after 'fn '");
    check(lsp_protocol::utf8_col_to_utf16(line, 6) == 4, "utf16 after '你' (3 bytes = 1 utf16)");
    check(lsp_protocol::utf8_col_to_utf16(line, 9) == 5, "utf16 after '好'");
    check(lsp_protocol::utf8_col_to_utf16(line, line.len) == 10, "utf16 end with 4-byte emoji = +2 units");
    check(lsp_protocol::utf16_col_to_utf8(line, 4) == 6, "utf16->utf8 after '你'");
    check(lsp_protocol::utf16_col_to_utf8(line, 5) == 9, "utf16->utf8 after '好'");
    check(lsp_protocol::utf16_col_to_utf8(line, 10) == line.len, "utf16->utf8 end");
}

fn test_live_k_lsp() {
    var dir: u8[>..] = [];
    check(os::create_temp_dir("kstudio-live-lsp-", dir), "create temp lsp dir");
    defer { let _ = os::remove_dir_all(dir[..]); };
    let file = str(dir[..], "/main.k");
    let src_ok = "fn add_nums(a: i64, b: i64) -> i64 {\n    return a + b;\n}\n\nfn main() {\n    let sum = add_nums(20, 22);\n    print(sum);\n}\n";
    check(os::write_file_atomic(file[..], src_ok), "write temp lsp main.k");

    var sess = lsp_client::LspSession { .. };
    print("  spawning k lsp...\n");
    let started = lsp_client::start(sess, syntax_lexer::LANG_K, dir[..], file[..]);
    print("  started=", started, " pid=", sess.proc.pid, " state=", sess.state, " rx_len=", sess.rx_buf.len, "\n");
    check(started, "live k lsp --stdio started & initialized");
    if !started {
        print("  lsp stderr: ", sess.stderr_log[..], "\n");
        return;
    }
    defer lsp_client::stop(sess);

    check(sess.state == lsp_protocol::LSP_READY, "lsp session state == LSP_READY");
    check(lsp_client::did_open(sess, file[..], syntax_lexer::LANG_K, 1, src_ok), "lsp didOpen");

    // Semantic tokens are optional in K LSP. Record the live capability and
    // response so the migration ledger never treats a local lexer as a server proof.
    print("  semanticTokens capability=", sess.cap_semantic_tokens, "...\n");
    var semantic: lsp_client::LspSemanticToken[>..] = [];
    let got_semantic = lsp_client::request_semantic_tokens(sess, file[..], semantic);
    print("  semanticTokens ok=", got_semantic, " count=", semantic.len, "\n");

    // 1. Document symbols
    print("  req doc_symbols...\n");
    var syms: lsp_client::LspSymbolItem[>..] = [];
    let got_syms = lsp_client::request_document_symbols(sess, file[..], syms);
    print("  syms=", syms.len, "\n");
    check(got_syms && syms.len >= 2, "lsp documentSymbol returns add_nums & main");

    // 2. Hover on `add_nums` at line 5, col 16
    print("  req hover...\n");
    var hov = lsp_client::LspHoverResult { .. };
    let got_hov = lsp_client::request_hover(sess, file[..], 5, 16, hov);
    print("  hov ok=", got_hov, " len=", hov.contents.len, "\n");
    check(got_hov && hov.ok && hov.contents.len > 0, "lsp hover returns real type info");

    // 3. Go to Definition on `add_nums` at line 5, col 16 -> should jump to line 0
    print("  req def...\n");
    var defs: lsp_client::LspLocation[>..] = [];
    let got_def = lsp_client::request_definition(sess, file[..], 5, 16, defs);
    print("  defs=", defs.len, "\n");
    check(got_def && defs.len > 0 && defs[0].line == 0, "lsp definition jumps to line 0");

    // 4. Call hierarchy uses the negotiated LSP provider and returns the real caller.
    check(sess.cap_call_hierarchy, "lsp advertises callHierarchyProvider");
    var callers: lsp_client::LspLocation[>..] = [];
    let got_callers = lsp_client::request_call_hierarchy(sess, file[..], 0, 3, true, callers);
    print("  callHierarchy incoming=", got_callers, " count=", callers.len, "\n");
    check(got_callers && callers.len > 0 && callers[0].line == 5, "call hierarchy returns main caller of add_nums");

    // 5. Live diagnostics via didChange introducing an undefined identifier
    print("  req diag...\n");
    sess.has_pending_diag = false;
    let src_bad = "fn add_nums(a: i64, b: i64) -> i64 {\n    return a + b;\n}\n\nfn main() {\n    let sum = add_nums(20, unknown_var_xyz);\n}\n";
    check(lsp_client::did_change(sess, file[..], 2, src_bad), "lsp didChange with error");
    var got_diag = false;
    for _ in 40 {
        let _ = lsp_client::poll_notifications(sess);
        if sess.has_pending_diag && sess.pending_diags.len > 0 {
            got_diag = true;
            break;
        }
        stdio_proc::sleep_ms(30);
    }
    check(got_diag, "lsp publishDiagnostics pushes live error on unknown_var_xyz");
    if got_diag {
        check(sess.pending_diags[0].line == 5, "lsp diagnostic points to line 5");
    }
}

fn test_live_k_dap() {
    var dir: u8[>..] = [];
    check(os::create_temp_dir("kstudio-live-dap-", dir), "create temp dap dir");
    defer { let _ = os::remove_dir_all(dir[..]); };
    let file = str(dir[..], "/main.k");
    let src = "fn compute(x: i64) -> i64 {\n    let y: i64 = x * 3 + 7;\n    return y;\n}\n\nfn main() {\n    let res: i64 = compute(10);\n    print(res, \"\\n\");\n}\n";
    check(os::write_file_atomic(file[..], src), "write temp dap main.k");

    var cfgs: dap_client::LaunchConfig[>..] = [];
    dap_client::load_launch_configs(dir[..], file[..], cfgs);
    check(cfgs.len >= 1, "load_launch_configs creates default k dap config");

    var bps: dap_client::DapBreakpointReq[>..] = [];
    var bp = dap_client::DapBreakpointReq { line: 3, enabled: true, .. };
    dap_client::cp256(bp.path, file[..]);
    bps.push(bp);

    var sess = dap_client::DapSession { .. };
    let started = dap_client::start_session(sess, cfgs[0], bps);
    check(started, "live k dap session started");
    if !started {
        for i in sess.outputs.len { print("  dap out: ", sess.outputs[i].text[..], "\n"); }
        return;
    }
    defer dap_client::stop_session(sess);

    // Wait up to 8 seconds for k dap to compile & hit breakpoint at line 3 (`return y;`)
    var hit_stop = false;
    for _ in 200 {
        let _ = dap_client::poll_events(sess);
        if sess.state == debug_state::DBG_PAUSED {
            hit_stop = true;
            break;
        }
        if sess.state == debug_state::DBG_TERMINATED { break; }
        stdio_proc::sleep_ms(40);
    }
    check(hit_stop, "live k dap hit breakpoint & entered DBG_PAUSED");
    if !hit_stop {
        for i in sess.outputs.len { print("  dap out: ", sess.outputs[i].text[..], "\n"); }
        return;
    }

    // Fetch live stack trace
    let got_st = dap_client::fetch_stack_trace(sess);
    check(got_st && sess.frames.len > 0, "live k dap stackTrace returns real frames");
    if got_st && sess.frames.len > 0 {
        check(sess.frames[0].line == 3 || sess.frames[0].line == 2, "top stack frame at compute() line 2..3");
        // Fetch live scopes & local variables
        let got_vars = dap_client::fetch_scopes_and_variables(sess, sess.frames[0].id);
        check(got_vars && sess.variables.len > 0, "live k dap variables returns decoded K locals");
        var found_y = false;
        for i in sess.variables.len {
            if sess.variables[i].name[..] == "y" && find(sess.variables[i].value[..], "37") >= 0 {
                found_y = true;
            }
        }
        check(found_y, "live k dap decoded local y == 37");
    }

    // Step over & continue to completion
    let _ = dap_client::cmd_next(sess);
    stdio_proc::sleep_ms(120);
    let _ = dap_client::poll_events(sess);
    let _ = dap_client::cmd_continue(sess);
    var ended = false;
    for _ in 80 {
        let _ = dap_client::poll_events(sess);
        if sess.state == debug_state::DBG_TERMINATED { ended = true; break; }
        stdio_proc::sleep_ms(30);
    }
    check(ended, "live k dap continued to clean termination");
}

fn test_declarative_extensions_and_multilang() {
    var ws_dir: u8[>..] = [];
    check(os::create_temp_dir("kstudio-ext-ws-", ws_dir), "create temp ext workspace");
    defer { let _ = os::remove_dir_all(ws_dir[..]); };
    let ext_dir = str(ws_dir[..], "/.kstudio/extensions/demo-zig");
    check(os::make_dir_all(ext_dir[..]), "create workspace extension dir");
    let manifest = "{\"id\":\"acme.demo-lang\",\"displayName\":\"Demo DSL\",\"publisher\":\"acme\",\"version\":\"2.1.0\",\"description\":\"Custom DSL grammar\",\"contributes\":{\"grammars\":[{\"language\":\"demo\",\"lineComment\":\"#\",\"keywords\":\"rule,when,emit\",\"types\":\"Signal,Packet\"}],\"commands\":[{\"id\":\"demo.run\"}]}}";
    check(os::write_file_atomic(str(ext_dir[..], "/kstudio-ext.json"), manifest), "write kstudio-ext.json");
    check(os::write_file_atomic(str(ext_dir[..], "/README.md"), "# Demo DSL\nCustom declarative extension.\n"), "write ext README");

    var exts: ext_registry::ExtManifest[>..] = [];
    ext_registry::discover_all(ws_dir[..], exts, true);
    check(exts.len >= 6, "discover_all finds 5 built-ins + workspace extension");
    var found_ext = false;
    for i in exts.len {
        if exts[i].id[..] == "acme.demo-lang" {
            found_ext = true;
            check(exts[i].display_name[..] == "Demo DSL", "ext display_name parsed");
            check(exts[i].contrib_langs >= 1 && exts[i].contrib_cmds >= 1, "ext contributes counts parsed");
            check(find(exts[i].readme[..], "Custom declarative extension") >= 0, "ext README.md loaded");
        }
    }
    check(found_ext, "workspace declarative extension discovered");

    // Verify dynamic grammar registered by extension actually highlights custom keywords & types!
    var toks: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("rule Signal # custom comment", syntax_lexer::LANG_CUSTOM_BASE, toks);
    check(toks.len >= 3, "dynamic grammar produced spans");
    check(toks[0].kind == syntax_lexer::TOK_KEYWORD, "dynamic keyword 'rule' highlighted");
    check(toks[toks.len - 1].kind == syntax_lexer::TOK_COMMENT, "dynamic '#' line comment highlighted");

    // Verify new built-in languages (Go, SQL, HTML, Diff)
    check(ide_state::detect_lang_id("server.go") == ide_state::LANG_GO, "detect .go");
    check(ide_state::detect_lang_id("query.sql") == ide_state::LANG_SQL, "detect .sql");
    check(ide_state::detect_lang_id("index.html") == ide_state::LANG_HTML, "detect .html");
    check(ide_state::detect_lang_id("patch.diff") == ide_state::LANG_DIFF, "detect .diff");
    syntax_lexer::tokenize_line("SELECT id FROM users -- active", syntax_lexer::LANG_SQL, toks);
    check(toks.len >= 3 && toks[0].kind == syntax_lexer::TOK_KEYWORD && toks[toks.len - 1].kind == syntax_lexer::TOK_COMMENT, "SQL keyword + -- comment highlighted");

    // Verify IME pre-edit bridge state & terminal character-level selection extraction
    platform_adapter::set_ime_preedit_state("nihao", 5, 0);
    check(platform_adapter::ime_preedit_text() == "nihao" && platform_adapter::ime_preedit_cursor() == 5, "IME pre-edit bridge set/get");
    platform_adapter::set_ime_preedit_state("", 0, 0);
    check(platform_adapter::ime_preedit_text().len == 0, "IME pre-edit cleared");

    var ts = terminal_pty::TermSession { id: 99, slot: -1, cols: 80, rows: 6, .. };
    terminal_pty::ensure_grids(ts);
    terminal_pty::feed_bytes(ts, "alpha beta gamma\r\ndelta epsilon\r\n");
    ts.sel_active = true;
    ts.sel_r0 = 0; ts.sel_c0 = 6; // "beta"
    ts.sel_r1 = 0; ts.sel_c1 = 10;
    var sel_out: u8[>..] = [];
    check(terminal_pty::extract_selection(ts, sel_out) && sel_out[..] == "beta", "terminal char-level single-line selection extracts exact word");
    // Reverse drag across 2 rows
    ts.sel_r0 = 1; ts.sel_c0 = 5;
    ts.sel_r1 = 0; ts.sel_c1 = 11;
    check(terminal_pty::extract_selection(ts, sel_out) && sel_out[..] == "gamma\ndelta", "terminal reverse multi-line char selection extracts exact span");
    terminal_pty::close_session(ts);
}

fn main() {
    print("[1] utf16...\n");
    test_utf16_mapping();
    print("[2] live k lsp...\n");
    test_live_k_lsp();
    print("[3] live k dap...\n");
    test_live_k_dap();
    print("[4] declarative extensions + multi-lang + IME + term char-select...\n");
    test_declarative_extensions_and_multilang();
    print("LSP+DAP+Ext Live E2E: ", g_pass, " passed, ", g_fail, " failed\n");
    assert(g_fail == 0);
}
