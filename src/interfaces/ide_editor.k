// KStudio Interfaces Layer: IDE Editor Area (Tabs, Breadcrumbs, Multi-Token Syntax Highlighting,
// Breakpoint Gutter, Floating Find/Replace, Unified Diff View, Split Editor & Optional Minimap).

namespace ide_editor;

import std;
import src.domain.profile_catalog;
import src.domain.editor_policy;
import src.domain.preferences;
import kgpui;
import kui;
import src.domain.workspace;
import src.domain.ide_state;
import src.domain.text_buffer;
import src.domain.syntax_lexer;
import src.domain.color_detector;
import src.domain.lsp_protocol;
import src.domain.debug_state;
import src.domain.editor_grid;
import src.domain.document_store;
import src.domain.testing_state;
import src.infrastructure.git_ops;
import src.infrastructure.gpu_host;
import src.infrastructure.k_tools;
import src.infrastructure.platform_adapter;
import src.infrastructure.async_worker;
import src.infrastructure.open_vsx;
import src.application.app_controller;
import src.interfaces.icon_path;
import src.interfaces.codicon;
import src.infrastructure.ext_declarative;
import src.interfaces.theme;
import src.interfaces.motion;
import src.interfaces.settings_view;
import src.domain.walkthrough;
import src.interfaces.walkthrough_view;

fn token_color(kind: i32, p: kense_theme::KensePalette) -> kgpui::Hsla {
    let custom_c, has_custom = kense_theme::custom_token_color(kind);
    if has_custom { return custom_c; }
    // Aligned 1:1 with Rust KStudio (`2026-light.json` & `2026-dark.json` tokenColors!)
    if kind == syntax_lexer::TOK_COMMENT {
        return if p.is_dark { kui_ui::rgb(0x8B949E) } else { kui_ui::rgb(0x6E7781) };
    }
    if kind == syntax_lexer::TOK_KEYWORD {
        return if p.is_dark { kui_ui::rgb(0xFF7B72) } else { kui_ui::rgb(0xCF222E) };
    }
    if kind == syntax_lexer::TOK_TYPE {
        return if p.is_dark { kui_ui::rgb(0xFFA657) } else { kui_ui::rgb(0x953800) };
    }
    if kind == syntax_lexer::TOK_STRING {
        return if p.is_dark { kui_ui::rgb(0xA5D6FF) } else { kui_ui::rgb(0x0A3069) };
    }
    if kind == syntax_lexer::TOK_NUMBER {
        return if p.is_dark { kui_ui::rgb(0x79C0FF) } else { kui_ui::rgb(0x0550AE) };
    }
    if kind == syntax_lexer::TOK_FUNCTION {
        return if p.is_dark { kui_ui::rgb(0xD2A8FF) } else { kui_ui::rgb(0x8250DF) };
    }
    if kind == syntax_lexer::TOK_ATTR {
        return if p.is_dark { kui_ui::rgb(0x7EE787) } else { kui_ui::rgb(0x116329) };
    }
    if kind == syntax_lexer::TOK_BRACKET_0 {
        return if p.is_dark { kui_ui::rgb(0xFFD700) } else { kui_ui::rgb(0x0431FA) };
    }
    if kind == syntax_lexer::TOK_BRACKET_1 {
        return if p.is_dark { kui_ui::rgb(0xDA70D6) } else { kui_ui::rgb(0x319331) };
    }
    if kind == syntax_lexer::TOK_BRACKET_2 {
        return if p.is_dark { kui_ui::rgb(0x179FFF) } else { kui_ui::rgb(0x7B3814) };
    }
    return if p.is_dark { kui_ui::rgb(0xC9D1D9) } else { kui_ui::rgb(0x1F2328) };
}

fn active_rel_path(st: const app_controller::AppState&) -> const u8[:] {
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len { return ""; }
    let full = st.open_files[st.active_file_idx].full_path[..];
    if st.folder_open && st.folder_path.len > 0 && starts_with(full, st.folder_path[..]) && full.len > st.folder_path.len + 1 && full[st.folder_path.len] == '/' {
        return full[st.folder_path.len + 1..full.len];
    }
    return st.open_files[st.active_file_idx].name[..];
}

fn active_symbol_for_line(st: const app_controller::AppState&, line: i64) -> const u8[:] {
    var best: i64 = -1;
    for i in st.outline_symbols.len {
        if st.outline_symbols[i].line <= line { best = i; }
        else { break; }
    }
    if best >= 0 { return st.outline_symbols[best].name[..]; }
    return "";
}

fn line_has_diag(st: const app_controller::AppState&, rel_p: const u8[:], fname: const u8[:], line1: i64) -> i32 {
    var sev: i32 = 0;
    for i in st.diagnostics.len {
        let d = st.diagnostics[i];
        let matched = d.file[..] == rel_p || ends_with(d.file[..], rel_p) ||
                      (rel_p.len == 0 && (d.file[..] == fname || ends_with(d.file[..], fname)));
        if d.line == line1 && matched {
            if d.severity > sev { sev = d.severity; }
        }
    }
    return sev;
}

fn line_diag_msg(st: const app_controller::AppState&, rel_p: const u8[:], fname: const u8[:], line1: i64) -> const u8[:] {
    for i in st.diagnostics.len {
        let matched = st.diagnostics[i].file[..] == rel_p || ends_with(st.diagnostics[i].file[..], rel_p) ||
                      (rel_p.len == 0 && (st.diagnostics[i].file[..] == fname || ends_with(st.diagnostics[i].file[..], fname)));
        if st.diagnostics[i].line == line1 && matched {
            return st.diagnostics[i].message[..];
        }
    }
    return "";
}

fn line_is_find_match(st: const app_controller::AppState&, li: i64) -> bool {
    if !st.find_open || st.find_query.len == 0 { return false; }
    for i in st.find_matches.len {
        if st.find_matches[i] == li { return true; }
    }
    return false;
}

var g_tok_scratch: syntax_lexer::TokenSpan[>..] = [];
var g_mm_verts: kui_ui::PathVertex[>..] = [];

fn push_mm_rect(x: f32, y: f32, w: f32, h: f32, col: kgpui::Hsla) {
    if w <= 0.2 || h <= 0.2 { return; }
    let rg = kui_ui::to_rgba(col);
    let x1 = x + w;
    let y1 = y + h;
    g_mm_verts.push(kui_ui::PathVertex { x: x,  y: y,  r: rg.r, g: rg.g, b: rg.b, a: rg.a });
    g_mm_verts.push(kui_ui::PathVertex { x: x1, y: y,  r: rg.r, g: rg.g, b: rg.b, a: rg.a });
    g_mm_verts.push(kui_ui::PathVertex { x: x1, y: y1, r: rg.r, g: rg.g, b: rg.b, a: rg.a });
    g_mm_verts.push(kui_ui::PathVertex { x: x,  y: y,  r: rg.r, g: rg.g, b: rg.b, a: rg.a });
    g_mm_verts.push(kui_ui::PathVertex { x: x1, y: y1, r: rg.r, g: rg.g, b: rg.b, a: rg.a });
    g_mm_verts.push(kui_ui::PathVertex { x: x,  y: y1, r: rg.r, g: rg.g, b: rg.b, a: rg.a });
}

fn render_highlighted_line(
    ui: kui_ui::Ui&,
    txt: const u8[:],
    lang_id: i32,
    in_state: i32,
    font_sz: f32,
    p: kense_theme::KensePalette,
    word_wrap: bool,
    in_bdepth: i32 = 0,
) -> kui_ui::El {
    if txt.len == 0 {
        return kui_ui::text_el(ui, " ").text_size(font_sz).font_mono().text_color(p.ink);
    }
    // Span contracts cap the highlighter at 100000 bytes. Keep the full
    // editable line and caret addressable even when syntax colors are skipped.
    if txt.len > 100000 {
        let plain = kui_ui::text_el(ui, txt).text_size(font_sz).font_mono().text_color(p.ink);
        return if word_wrap { plain } else { plain.whitespace_nowrap() };
    }
    var bd = in_bdepth;
    let _ = syntax_lexer::tokenize_line_stateful_depth(txt, lang_id, in_state, bd, g_tok_scratch);
    if g_tok_scratch.len <= 1 {
        let col = if g_tok_scratch.len == 1 { token_color(g_tok_scratch[0].kind, p) } else { p.ink };
        let t = kui_ui::text_el(ui, txt).text_size(font_sz).font_mono().text_color(col);
        return if word_wrap { t } else { t.whitespace_nowrap() };
    }
    var row = if word_wrap {
        kui_ui::div(ui).w_full().flex_row().flex_wrap().items_center()
    } else {
        // Outer editor viewport clips cleanly; omitting per-line overflow_hidden enables 1-call Metal text batching!
        kui_ui::div(ui).flex_row().items_center()
    };
    for si in g_tok_scratch.len {
        let sp = g_tok_scratch[si];
        let s: i64 = sp.start;
        let e: i64 = sp.end;
        if e > s && e <= txt.len {
            let seg = txt[s..e];
            if word_wrap {
                row = row.child(
                    kui_ui::text_el(ui, seg).text_size(font_sz).font_mono().text_color(token_color(sp.kind, p))
                );
            } else {
                let seg_w = gpu_host::measure_mono_width(font_sz, seg);
                row = row.child(
                    kui_ui::text_el(ui, seg).w(seg_w).flex_none().text_size(font_sz).font_mono().text_color(token_color(sp.kind, p)).whitespace_nowrap()
                );
            }
        }
    }
    return row;
}

fn render_semantic_line(
    ui: kui_ui::Ui&, st: const app_controller::AppState&, txt: const u8[:], line: i64,
    lang_id: i32, in_state: i32, font_sz: f32, p: kense_theme::KensePalette,
    word_wrap: bool, in_bdepth: i32,
) -> kui_ui::El {
    var any = false;
    if st.semantic_colors {
        for i in st.lsp_semantic_tokens.len { if st.lsp_semantic_tokens[i].line == line { any = true; break; } }
    }
    if !any { return render_highlighted_line(ui, txt, lang_id, in_state, font_sz, p, word_wrap, in_bdepth); }
    if txt.len == 0 { return kui_ui::text_el(ui, " ").text_size(font_sz).font_mono().text_color(p.ink); }
    var row = if word_wrap { kui_ui::div(ui).w_full().flex_row().flex_wrap().items_center() } else { kui_ui::div(ui).flex_row().items_center() };
    var cursor: i64 = 0;
    for i in st.lsp_semantic_tokens.len {
        let tok = st.lsp_semantic_tokens[i];
        if tok.line != line || tok.length_u16 <= 0 { continue; }
        let start = lsp_protocol::utf16_col_to_utf8(txt, tok.start_u16);
        let stop = lsp_protocol::utf16_col_to_utf8(txt, tok.start_u16 + tok.length_u16);
        let a = if start < cursor { cursor } else if start > txt.len { txt.len } else { start };
        let b = if stop < a { a } else if stop > txt.len { txt.len } else { stop };
        if a > cursor {
            let plain = txt[cursor..a];
            row = row.child(kui_ui::text_el(ui, plain).text_size(font_sz).font_mono().text_color(p.ink));
        }
        if b > a {
            let kind = syntax_lexer::TOK_KEYWORD + (tok.token_type % 7) as! i32;
            let seg = txt[a..b];
            row = row.child(kui_ui::text_el(ui, seg).text_size(font_sz).font_mono().text_color(token_color(kind, p)));
            cursor = b;
        }
    }
    if cursor < txt.len { row = row.child(kui_ui::text_el(ui, txt[cursor..txt.len]).text_size(font_sz).font_mono().text_color(p.ink)); }
    return row;
}

fn last_click_info(ui: const kui_ui::Ui&) -> f32, bool, bool, bool, i32 {
    var cx: f32 = -1.0;
    var sh = false;
    var alt = false;
    var meta = false;
    var clicks: i32 = 1;
    for ev in ui.events {
        match ev.kind {
            MouseDown => { cx = ev.x; sh = ev.shift; alt = ev.alt; meta = ev.meta || ev.ctrl; clicks = ev.clicks; },
            MouseUp   => { cx = ev.x; sh = ev.shift; alt = ev.alt; meta = ev.meta || ev.ctrl; if ev.clicks > clicks { clicks = ev.clicks; } },
            _ => {},
        }
    }
    return cx, sh, alt, meta, clicks;
}

fn render_find_widget(ui: kui_ui::Ui&, st: app_controller::AppState&, p: kense_theme::KensePalette, now_ms: i64) -> kui_ui::El {
    let f_prog = kense_motion::sample_find_widget(st.find_open);
    if !st.find_open && f_prog <= 0.01 { return kui_ui::div(ui).hidden(); }
    let eid_fq     = kui_ui::eid_hash("kense-ed-find-q");
    let eid_fr     = kui_ui::eid_hash("kense-ed-find-r");
    let eid_tog    = kui_ui::eid_hash("kense-ed-find-tog");
    let eid_case   = kui_ui::eid_hash("kense-ed-find-case");
    let eid_word   = kui_ui::eid_hash("kense-ed-find-word");
    let eid_regex  = kui_ui::eid_hash("kense-ed-find-regex");
    let eid_insel  = kui_ui::eid_hash("kense-ed-find-insel");
    let eid_pcase  = kui_ui::eid_hash("kense-ed-find-pcase");
    let eid_prev   = kui_ui::eid_hash("kense-ed-find-prev");
    let eid_next   = kui_ui::eid_hash("kense-ed-find-next");
    let eid_rep1   = kui_ui::eid_hash("kense-ed-find-rep1");
    let eid_repall = kui_ui::eid_hash("kense-ed-find-repall");
    let eid_close  = kui_ui::eid_hash("kense-ed-find-close");

    if ui.was_clicked(eid_fq) { st.active_input = app_controller::INPUT_EDITOR_FIND; st.find_value_selected = false; }
    if ui.was_clicked(eid_fr) { st.active_input = app_controller::INPUT_EDITOR_REPLACE; st.find_value_selected = false; }
    if ui.was_clicked(eid_tog) && app_controller::focused_editable(st) {
        st.find_replace_open = !st.find_replace_open;
        if !st.find_replace_open && st.active_input == app_controller::INPUT_EDITOR_REPLACE {
            app_controller::focus_find_field(st, app_controller::INPUT_EDITOR_FIND);
        }
    }
    if ui.was_clicked(eid_case) { st.find_match_case = !st.find_match_case; app_controller::refresh_editor_find(st); }
    if ui.was_clicked(eid_word) { st.find_whole_word = !st.find_whole_word; app_controller::refresh_editor_find(st); }
    if ui.was_clicked(eid_regex) { st.find_regex = !st.find_regex; app_controller::refresh_editor_find(st); }
    if ui.was_clicked(eid_insel) { st.find_in_sel = !st.find_in_sel; app_controller::refresh_editor_find(st); }
    if ui.was_clicked(eid_pcase) { st.find_preserve_case = !st.find_preserve_case; }
    if ui.was_clicked(eid_prev) { app_controller::editor_find_step(st, -1); }
    if ui.was_clicked(eid_next) { app_controller::editor_find_step(st, 1); }
    if ui.was_clicked(eid_rep1) { app_controller::editor_replace_one(st); }
    if ui.was_clicked(eid_repall) { app_controller::editor_replace_all(st, now_ms); }
    if ui.was_clicked(eid_close) { st.find_open = false; st.active_input = app_controller::INPUT_EDITOR; }

    var cnt_str: u8[..28] = "";
    let no_res = st.find_matches.len == 0 && st.find_query.len > 0;
    if no_res {
        cnt_str.append(kense_theme::tr(st.zh, "No results", "无结果"));
    } else if st.find_matches.len > 0 {
        format(cnt_str, st.find_cur_idx + 1);
        cnt_str.append(" / ");
        format(cnt_str, st.find_matches.len);
    }

    let caret_on = !st.cursor_blink || st.headless_mode || kense_motion::caret_visible(now_ms);
    var fd: u8[>..] = [];
    if st.find_query.len > 0 { fd.append(st.find_query[..]); }
    let query_selected = st.active_input == app_controller::INPUT_EDITOR_FIND && st.find_value_selected;
    let replacement_selected = st.active_input == app_controller::INPUT_EDITOR_REPLACE && st.find_value_selected;
    let find_caret = st.active_input == app_controller::INPUT_EDITOR_FIND && caret_on && !query_selected;
    if find_caret && fd.len > 0 { fd.push('|'); }
    var replacement: u8[>..] = [];
    replacement.append(st.find_replace[..]);
    let replace_caret = st.active_input == app_controller::INPUT_EDITOR_REPLACE && caret_on && !replacement_selected;
    if replace_caret && replacement.len > 0 { replacement.push('|'); }

    let rep_t = kui::pro_phase(ui, kui_ui::eid_child(eid_tog, "rot"), st.find_replace_open, 0.22, 0.22);
    let slide_y: f32 = 12.0 * (1.0 - f_prog);

    var card = kui_ui::div(ui)
        .absolute().z_index(40).top(6.0 - slide_y).right(18.0).w(419.0)
        .p(6.0).rounded(8.0).bg(p.bg_card).border_1().border_color(p.border_strong).shadow_lg().opacity(f_prog)
        .flex_col().gap(5.0)
        .child(
            kui_ui::div(ui).w_full().flex_row().items_center().gap(4.0)
                .child(
                    kui_ui::div(ui).id_u64(eid_tog).w(18.0).h(26.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                        .flex_row().items_center().justify_center()
                        .child(kui::glyph_chevron_rotated(ui, 12.0, p.ink_muted, -1.5708 * (1.0 - rep_t)))
                )
                // Query input with INLINE right-aligned Aa / ab / .* toggles (matching Rust KStudio find_widget.rs)
                .child(
                    kui_ui::div(ui).id_u64(eid_fq).relative().flex_1().h(26.0).pl(7.0).pr(3.0).rounded(5.0).cursor_text()
                        .bg(p.bg_composer_in).border_1().border_color(if st.active_input == app_controller::INPUT_EDITOR_FIND { p.brand_blue } else { p.border })
                        .flex_row().items_center().justify_between().gap(4.0)
                        .child(if find_caret && fd.len == 0 {
                            kui_ui::div(ui).absolute().left(6.0).top(5.0).w(1.0).h(16.0).bg(p.ink)
                        } else { kui_ui::div(ui).hidden() })
                        .child(kui_ui::text_el(ui, if fd.len > 0 { fd[..] } else { kense_theme::tr(st.zh, "Find", "查找") })
                            .bg(if query_selected { p.bg_active } else { kgpui::transparent_black() }).text_size(12.0)
                            .text_color(if st.find_query.len > 0 { p.ink } else { p.ink_muted }).truncate())
                        .child(
                            kui_ui::div(ui).flex_row().items_center().gap(2.0).flex_none()
                                .child(
                                    kui_ui::div(ui).id_u64(eid_case).size(20.0).rounded(4.0).cursor_pointer()
                                        .bg(if st.find_match_case { p.brand_blue } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                                        .flex_row().items_center().justify_center()
                                        .child(kui_ui::text_el(ui, "Aa").text_size(10.5).text_color(if st.find_match_case { p.white } else { p.ink_muted }))
                                )
                                .child(
                                    kui_ui::div(ui).id_u64(eid_word).size(20.0).rounded(4.0).cursor_pointer()
                                        .bg(if st.find_whole_word { p.brand_blue } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                                        .flex_row().items_center().justify_center()
                                        .child(kui_ui::text_el(ui, "ab").text_size(10.5).text_color(if st.find_whole_word { p.white } else { p.ink_muted }))
                                )
                                .child(
                                    kui_ui::div(ui).id_u64(eid_regex).size(20.0).rounded(4.0).cursor_pointer()
                                        .bg(if st.find_regex { p.brand_blue } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                                        .flex_row().items_center().justify_center()
                                        .child(kui_ui::text_el(ui, ".*").text_size(10.5).text_color(if st.find_regex { p.white } else { p.ink_muted }))
                                )
                        )
                )
                .child(kui_ui::text_el(ui, cnt_str[..]).text_size(11.0).text_color(if no_res { p.red } else { p.ink_muted }))
                .child(
                    kui_ui::div(ui).id_u64(eid_prev).size(20.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.ChevronUp, 12.0, p.ink_muted))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_next).size(20.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.ChevronDown, 12.0, p.ink_muted))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_insel).size(20.0).rounded(4.0).cursor_pointer()
                        .bg(if st.find_in_sel { p.brand_blue.with_alpha(0.22) } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.Filter, 11.0, if st.find_in_sel { p.brand_blue } else { p.ink_muted }))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_close).size(20.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.Close, 11.5, p.ink_muted))
                )
        );

    if st.find_replace_open {
        card = card.child(
            kui_ui::div(ui).w_full().pl(22.0).flex_row().items_center().gap(4.0)
                .child(
                    kui_ui::div(ui).id_u64(eid_fr).relative().flex_1().h(26.0).pl(7.0).pr(3.0).rounded(5.0).cursor_text()
                        .bg(p.bg_composer_in).border_1().border_color(if st.active_input == app_controller::INPUT_EDITOR_REPLACE { p.brand_blue } else { p.border })
                        .flex_row().items_center().justify_between().gap(4.0)
                        .child(if replace_caret && replacement.len == 0 {
                            kui_ui::div(ui).absolute().left(6.0).top(5.0).w(1.0).h(16.0).bg(p.ink)
                        } else { kui_ui::div(ui).hidden() })
                        .child(kui_ui::text_el(ui, if replacement.len > 0 { replacement[..] } else { kense_theme::tr(st.zh, "Replace", "替换为") })
                            .bg(if replacement_selected { p.bg_active } else { kgpui::transparent_black() }).text_size(12.0)
                            .text_color(if st.find_replace.len > 0 { p.ink } else { p.ink_muted }).truncate())
                        .child(
                            kui_ui::div(ui).id_u64(eid_pcase).size(20.0).rounded(4.0).cursor_pointer()
                                .bg(if st.find_preserve_case { p.brand_blue } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                                .flex_row().items_center().justify_center()
                                .child(kui_ui::text_el(ui, "AB").text_size(10.0).text_color(if st.find_preserve_case { p.white } else { p.ink_muted }))
                        )
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_rep1).h(24.0).px_pad(7.0).rounded(4.0).cursor_pointer()
                        .bg(p.bg_hover).active_bg(p.bg_active).flex_row().items_center()
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Replace", "替换")).text_size(11.0).text_color(p.ink))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_repall).h(24.0).px_pad(7.0).rounded(4.0).cursor_pointer()
                        .bg(p.bg_hover).active_bg(p.bg_active).flex_row().items_center()
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "All", "全部")).text_size(11.0).text_color(p.ink))
                )
        );
    }
    return card;
}

fn last_click_x_shift(ui: const kui_ui::Ui&) -> f32, bool {
    var cx: f32 = -1.0;
    var sh = false;
    for ev in ui.events {
        match ev.kind {
            MouseDown => { cx = ev.x; sh = ev.shift; },
            MouseUp   => { cx = ev.x; sh = ev.shift; },
            _ => {},
        }
    }
    return cx, sh;
}

fn render_intraline_diff_text(
    ui: kui_ui::Ui&,
    txt: const u8[:],
    hl_start: i64,
    hl_end: i64,
    font_sz: f32,
    fg: kgpui::Hsla,
    hl_bg: kgpui::Hsla,
) -> kui_ui::El {
    if txt.len == 0 {
        return kui_ui::text_el(ui, " ").text_size(font_sz).font_mono().text_color(fg);
    }
    let s = if hl_start < 0 { 0 } else if hl_start > txt.len { txt.len } else { hl_start };
    let e = ide_state::clamp_intraline_end(s, hl_end, txt.len);
    if e <= s || (s == 0 && e == txt.len) {
        return kui_ui::text_el(ui, txt).text_size(font_sz).font_mono().text_color(fg).truncate();
    }
    var r = kui_ui::div(ui).flex_row().items_center().overflow_hidden();
    if s > 0 {
        let pre_s = txt[0..s];
        r = r.child(kui_ui::text_el(ui, pre_s).w(gpu_host::measure_mono_width(font_sz, pre_s)).flex_none().text_size(font_sz).font_mono().text_color(fg).whitespace_nowrap());
    }
    let mid_s = txt[s..e];
    let mid_w = gpu_host::measure_mono_width(font_sz, mid_s);
    r = r.child(
        kui_ui::div(ui).w(mid_w).flex_none().bg(hl_bg).rounded(2.0).flex_row().items_center()
            .child(kui_ui::text_el(ui, mid_s).w(mid_w).flex_none().text_size(font_sz).font_mono().font_semibold().text_color(fg).whitespace_nowrap())
    );
    if e < txt.len {
        let post_s = txt[e..txt.len];
        r = r.child(kui_ui::text_el(ui, post_s).w(gpu_host::measure_mono_width(font_sz, post_s)).flex_none().text_size(font_sz).font_mono().text_color(fg).whitespace_nowrap());
    }
    return r;
}

fn render_diff_viewport(ui: kui_ui::Ui&, st: app_controller::AppState&, p: kense_theme::KensePalette, now_ms: i64) -> kui_ui::El {
    let eid_exit_diff  = kui_ui::eid_hash("kense-ed-exit-diff");
    let eid_sbs_toggle = kui_ui::eid_hash("kense-ed-diff-sbs");
    let eid_diff_stage = kui_ui::eid_hash("kense-ed-diff-stage");
    let eid_diff_rev   = kui_ui::eid_hash("kense-ed-diff-rev");
    let eid_hnk_stg    = kui_ui::eid_hash("kense-ed-hnk-stg");
    let eid_hnk_rev    = kui_ui::eid_hash("kense-ed-hnk-rev");
    let is_commit_diff = st.diff_commit_hash.len > 0;
    if ui.was_clicked(eid_exit_diff) { st.diff_mode = false; st.diff_commit_hash.clear(); }
    if ui.was_clicked(eid_sbs_toggle) { app_controller::change_preference(st, preferences::DIFF_SIDE_BY_SIDE, !st.diff_side_by_side, 0); }
    if !is_commit_diff && ui.was_clicked(eid_diff_stage) && st.folder_open && st.diff_rel_path.len > 0 {
        var gl: u8[>..] = [];
        let ok = if st.diff_staged {
            git_ops::git_unstage(app_controller::git_root(st), st.diff_rel_path[..], gl)
        } else {
            git_ops::git_stage(app_controller::git_root(st), st.diff_rel_path[..], gl)
        };
        if ok {
            app_controller::refresh_git_status(st);
            st.diff_staged = !st.diff_staged;
            if !git_ops::git_diff_file(app_controller::git_root(st), st.diff_rel_path[..], st.diff_staged, st.diff_lines, st.diff_ignore_ws) {
                st.diff_mode = false;
            }
            app_controller::show_toast(st, if st.diff_staged {
                kense_theme::tr(st.zh, "Staged file", "已暂存文件")
            } else {
                kense_theme::tr(st.zh, "Unstaged file", "已取消暂存")
            }, now_ms);
        } else {
            app_controller::show_toast(st, if gl.len > 0 { gl[..] } else {
                kense_theme::tr(st.zh, "Git index update failed", "Git 暂存区更新失败")
            }, now_ms);
        }
    }
    if !is_commit_diff && ui.was_clicked(eid_diff_rev) && st.folder_open && st.diff_rel_path.len > 0 && !st.diff_staged {
        app_controller::open_confirm_dialog(st, ide_state::DIALOG_DISCARD_GIT, -1, st.diff_rel_path[..],
            kense_theme::tr(st.zh, "Discard file changes?", "放弃此文件的更改？"),
            kense_theme::tr(st.zh, "All unstaged changes to this file will be lost.", "此文件所有未暂存的更改都会丢失。"), now_ms);
    }

    // Per-hunk Stage / Unstage / Revert click dispatch
    if !is_commit_diff {
        for hi in st.diff_lines.len {
            if st.diff_lines[hi].kind == ide_state::DIFF_HUNK && st.diff_lines[hi].patch_ready && !st.diff_ignore_ws {
                if ui.was_clicked(kui_ui::eid_index(eid_hnk_stg, hi)) {
                    app_controller::apply_diff_hunk(st, hi, false, now_ms);
                    break;
                }
                if !st.diff_staged && ui.was_clicked(kui_ui::eid_index(eid_hnk_rev, hi)) {
                    app_controller::open_confirm_dialog(st, ide_state::DIALOG_DISCARD_HUNK, hi, st.diff_rel_path[..],
                        kense_theme::tr(st.zh, "Discard this hunk?", "放弃此差异块？"),
                        kense_theme::tr(st.zh, "Unstaged changes in this hunk will be lost.", "此差异块中未暂存的更改都会丢失。"), now_ms);
                    break;
                }
            }
        }
    }

    var diff_sub: u8[..48] = "";
    if is_commit_diff {
        diff_sub.append("(Commit ");
        diff_sub.append(st.diff_commit_hash[..]);
        diff_sub.push(')');
    } else if st.diff_staged {
        diff_sub.append("(Staged Diff)");
    } else {
        diff_sub.append("(Working Tree Diff)");
    }

    let eid_diff_ws = kui_ui::eid_hash("kense-diff-ign-ws");
    let eid_diff_hu = kui_ui::eid_hash("kense-diff-hide-unc");
    let eid_diff_prev = kui_ui::eid_hash("kense-diff-prev-h");
    let eid_diff_next = kui_ui::eid_hash("kense-diff-next-h");
    if ui.was_clicked(eid_diff_prev) { app_controller::jump_diff_hunk(st, -1); }
    if ui.was_clicked(eid_diff_next) { app_controller::jump_diff_hunk(st, 1); }
    if ui.was_clicked(eid_diff_ws) {
        app_controller::change_preference(st, preferences::DIFF_IGNORE_WS, !st.diff_ignore_ws, now_ms);
    }
    if ui.was_clicked(eid_diff_hu) {
        app_controller::change_preference(st, preferences::DIFF_HIDE_UNCHANGED, !st.diff_hide_unchanged, 0);
    }

    var hdr = kui_ui::div(ui).w_full().h(32.0).px_pad(12.0).bg(p.bg_panel).border_b_1().border_color(p.border)
        .flex_row().items_center().justify_between()
        .child(
            kui_ui::div(ui).flex_row().items_center().gap(8.0)
                .child(kense_theme::render_file_icon(ui, st.diff_rel_path[..], 13.0, p, p.ink))
                .child(kui_ui::text_el(ui, st.diff_rel_path[..]).text_size(12.5).font_semibold().text_color(p.ink))
                .child(kui_ui::text_el(ui, diff_sub[..]).text_size(11.5).text_color(p.ink_muted))
        )
        .child(
            kui_ui::div(ui).flex_row().items_center().gap(5.0)
                .child(
                    kui_ui::div(ui).id_u64(eid_diff_prev).size(22.0).rounded(5.0).cursor_pointer()
                        .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.ChevronUp, 11.0, p.ink_secondary))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_diff_next).size(22.0).rounded(5.0).cursor_pointer()
                        .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.ChevronDown, 11.0, p.ink_secondary))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_diff_ws).h(22.0).px_pad(7.0).rounded(5.0).cursor_pointer()
                        .bg(if st.diff_ignore_ws { p.bg_active } else { p.bg_card }).hover_bg(p.bg_hover)
                        .border_1().border_color(p.border).flex_row().items_center()
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Ignore Whitespace", "忽略空白")).text_size(11.0).text_color(if st.diff_ignore_ws { p.brand_blue } else { p.ink_secondary }))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_diff_hu).h(22.0).px_pad(7.0).rounded(5.0).cursor_pointer()
                        .bg(if st.diff_hide_unchanged { p.bg_active } else { p.bg_card }).hover_bg(p.bg_hover)
                        .border_1().border_color(p.border).flex_row().items_center()
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Hide Unchanged", "折叠未改行")).text_size(11.0).text_color(if st.diff_hide_unchanged { p.brand_blue } else { p.ink_secondary }))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_sbs_toggle).h(22.0).px_pad(7.0).rounded(5.0).cursor_pointer()
                        .bg(if st.diff_side_by_side { p.bg_active } else { p.bg_card }).hover_bg(p.bg_hover)
                        .border_1().border_color(p.border).flex_row().items_center()
                        .child(kui_ui::text_el(ui, if st.diff_side_by_side {
                            kense_theme::tr(st.zh, "Side-by-Side", "并排对比")
                        } else {
                            kense_theme::tr(st.zh, "Unified", "单栏对比")
                        }).text_size(11.0).text_color(p.ink_secondary))
                )
                .child(
                    if !is_commit_diff {
                        kui_ui::div(ui).id_u64(eid_diff_stage).h(22.0).px_pad(7.0).rounded(5.0).cursor_pointer()
                            .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border).flex_row().items_center()
                            .child(kui_ui::text_el(ui, if st.diff_staged {
                                kense_theme::tr(st.zh, "Unstage File", "取消暂存")
                            } else {
                                kense_theme::tr(st.zh, "Stage File", "暂存文件")
                            }).text_size(11.0).text_color(p.ink_secondary))
                    } else { kui_ui::div(ui).hidden() }
                )
                .child(
                    if !is_commit_diff && !st.diff_staged {
                        kui_ui::div(ui).id_u64(eid_diff_rev).h(22.0).px_pad(7.0).rounded(5.0).cursor_pointer()
                            .bg(p.bg_card).hover_bg(p.red.with_alpha(0.15)).border_1().border_color(p.border).flex_row().items_center()
                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Revert File", "还原文件")).text_size(11.0).text_color(p.red))
                    } else {
                        kui_ui::div(ui).hidden()
                    }
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_exit_diff).h(22.0).px_pad(8.0).rounded(5.0).cursor_pointer()
                        .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border).flex_row().items_center()
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Back to Editor", "返回编辑器")).text_size(11.5).text_color(p.ink_secondary))
                )
        );

    let font_sz: f32 = st.editor_font_size;
    let add_bg = p.green.with_alpha(if p.is_dark { 0.14 } else { 0.12 });
    let add_hl = p.green.with_alpha(if p.is_dark { 0.34 } else { 0.28 });
    let del_bg = p.red.with_alpha(if p.is_dark { 0.16 } else { 0.12 });
    let del_hl = p.red.with_alpha(if p.is_dark { 0.36 } else { 0.28 });
    let hnk_bg = p.brand_blue.with_alpha(0.12);

    let diff_lexer = ext_declarative::lookup_lang_by_filename(st.diff_rel_path[..]);
    let live_diff = st.diff_editable && !st.diff_staged && !is_commit_diff && st.diff_rel_path.len > 0 &&
        st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len &&
        app_controller::git_relative_path(st, st.open_files[st.active_file_idx].full_path[..]) == st.diff_rel_path[..];
    let diff_lang_id = if live_diff { app_controller::effective_lang_id(st, st.active_file_idx) }
                       else if diff_lexer >= 0 { diff_lexer } else { ide_state::detect_lang_id(st.diff_rel_path[..]) };
    var rows = kui_ui::div(ui).id_u64(kui_ui::eid_hash("kense-ed-diff-vp")).w_full().flex_1().overflow_y_scroll().py_pad(6.0).flex_col().gap(1.0);
    // Virtualized Diff Viewport (renders max 48 rows per frame for 120Hz on multi-thousand-line diffs!)
    let d_start = text_buffer::clamp_scroll_top(st.diff_scroll_line, st.diff_lines.len, 28);
    var i: i64 = d_start;
    var diff_drawn: i64 = 0;
    if st.diff_hide_unchanged { ide_state::index_context(st.diff_lines); }
    while i < st.diff_lines.len && diff_drawn < 48 {
        let dl = st.diff_lines[i];
        if dl.kind == ide_state::DIFF_HUNK {
            var hrow = kui_ui::div(ui).w_full().h(24.0).px_pad(10.0).bg(hnk_bg).flex_row().items_center().justify_between()
                .child(kui_ui::text_el(ui, dl.text[..]).text_size(11.5).font_mono().text_color(p.brand_blue).truncate());
            if !is_commit_diff && dl.patch_ready && !st.diff_ignore_ws {
                var hbtns = kui_ui::div(ui).flex_row().items_center().gap(5.0)
                    .child(
                        kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_hnk_stg, i)).h(18.0).px_pad(6.0).rounded(4.0).cursor_pointer()
                            .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border).flex_row().items_center()
                            .child(kui_ui::text_el(ui, if st.diff_staged {
                                kense_theme::tr(st.zh, "Unstage Hunk", "取消暂存块")
                            } else {
                                kense_theme::tr(st.zh, "Stage Hunk", "暂存此块")
                            }).text_size(10.5).text_color(p.ink_secondary))
                    );
                if !st.diff_staged {
                    hbtns = hbtns.child(
                        kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_hnk_rev, i)).h(18.0).px_pad(6.0).rounded(4.0).cursor_pointer()
                            .bg(p.bg_card).hover_bg(p.red.with_alpha(0.15)).border_1().border_color(p.border).flex_row().items_center()
                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Revert Hunk", "还原此块")).text_size(10.5).text_color(p.red))
                    );
                }
                hrow = hrow.child(hbtns);
            }
            rows = rows.child(hrow);
            diff_drawn += 1;
            i += 1;
            continue;
        }

        if st.diff_hide_unchanged && dl.kind == ide_state::DIFF_CTX {
            let first = dl.context_start;
            let end = dl.context_end;
            if ide_state::collapse_context(end - first, st.diff_lines[first].context_expanded, st.diff_hide_unchanged) {
                let region_id = kui_ui::eid_index(kui_ui::eid_hash("kense-diff-reg"), first);
                var label: u8[..128] = "";
                format(label, end - first);
                label.append(kense_theme::tr(st.zh, " unchanged lines", " 行未更改代码"));
                if st.diff_lines[first].new_line > 0 && st.diff_lines[end - 1].new_line > 0 {
                    label.append("  ·  ");
                    format(label, st.diff_lines[first].new_line);
                    label.append("–");
                    format(label, st.diff_lines[end - 1].new_line);
                }
                var strip = kui_ui::div(ui).w_full().h(24.0).flex_none().px_pad(10.0).bg(p.bg_panel)
                    .flex_row().gap(6.0).items_center().overflow_hidden();
                strip = strip.child(
                    kui_ui::div(ui).id_u64(region_id).role(kgpui::Role.Button)
                        .aria_label(kense_theme::tr(st.zh, "Expand unchanged lines", "展开未更改行"))
                        .h(22.0).px_pad(6.0).flex_row().items_center().cursor_pointer().hover_bg(p.bg_hover)
                        .child(kui_ui::text_el(ui, label[..]).text_size(11.0).text_color(p.ink_secondary))
                );
                if ui.was_clicked(region_id) { st.diff_lines[first].context_expanded = true; }
                var shown: i64 = 0;
                for row in first..end {
                    if shown >= 4 { break; }
                    var sym = ide_state::OutlineSymbol { .. };
                    if !ide_state::extract_outline_line(st.diff_lines[row].text[..], row, sym) { continue; }
                    let crumb = kui_ui::eid_index(kui_ui::eid_hash("kense-diff-symbol"), row);
                    if ui.was_clicked(crumb) {
                        st.diff_lines[first].context_expanded = true;
                        st.diff_scroll_line = row;
                    }
                    strip = strip.child(
                        kui_ui::div(ui).id_u64(crumb).role(kgpui::Role.Button).aria_label(sym.name[..])
                            .h(22.0).px_pad(4.0).flex_row().items_center().gap(4.0).cursor_pointer().hover_bg(p.bg_hover)
                            .child(kui_ui::text_el(ui, "›").text_size(11.0).text_color(p.ink_faint))
                            .child(kui_ui::text_el(ui, sym.name[..]).text_size(11.0).font_mono().text_color(p.brand_blue).truncate())
                    );
                    shown += 1;
                }
                rows = rows.child(strip);
                i = end;
                diff_drawn += 1;
                continue;
            }
        }
        if st.diff_side_by_side && !(st.diff_editable && !is_commit_diff) {
            // Pair contiguous DEL block + ADD block for crisp side-by-side intra-line word diff!
            if dl.kind == ide_state::DIFF_DEL {
                let del_start = i;
                while i < st.diff_lines.len && st.diff_lines[i].kind == ide_state::DIFF_DEL { i += 1; }
                let del_cnt = i - del_start;
                let add_start = i;
                while i < st.diff_lines.len && st.diff_lines[i].kind == ide_state::DIFF_ADD { i += 1; }
                let add_cnt = i - add_start;
                let pair_n = if del_cnt > add_cnt { del_cnt } else { add_cnt };
                for k in pair_n {
                    let has_l = k < del_cnt;
                    let has_r = k < add_cnt;
                    var l1: u8[..8] = "";
                    var l2: u8[..8] = "";
                    if has_l && st.diff_lines[del_start + k].old_line > 0 { format(l1, st.diff_lines[del_start + k].old_line); }
                    if has_r && st.diff_lines[add_start + k].new_line > 0 { format(l2, st.diff_lines[add_start + k].new_line); }
                    let l_raw = if has_l { st.diff_lines[del_start + k].text[..] } else { "" };
                    let r_raw = if has_r { st.diff_lines[add_start + k].text[..] } else { "" };
                    let l_body = if l_raw.len > 1 && l_raw[0] == '-' { l_raw[1..l_raw.len] } else { l_raw };
                    let r_body = if r_raw.len > 1 && r_raw[0] == '+' { r_raw[1..r_raw.len] } else { r_raw };
                    let span = if has_l && has_r {
                        ide_state::compute_intraline_diff(l_body, r_body)
                    } else {
                        ide_state::InlineDiffSpan { old_start: 0, old_end: 0, new_start: 0, new_end: 0 }
                    };
                    rows = rows.child(
                        kui_ui::div(ui).w_full().h(22.0).flex_row().items_center()
                            .child(
                                kui_ui::div(ui).flex_1().h_full().px_pad(8.0).border_r_1().border_color(p.border)
                                    .bg(if has_l { del_bg } else { p.bg_panel.with_alpha(0.35) })
                                    .flex_row().items_center().gap(6.0).overflow_hidden()
                                    .child(kui_ui::div(ui).w(28.0).flex_none().flex_row().justify_end().child(kui_ui::text_el(ui, l1[..]).text_size(11.0).font_mono().text_color(p.ink_faint)))
                                    .child(if has_l {
                                        render_intraline_diff_text(ui, l_body, span.old_start, span.old_end, font_sz, p.red, del_hl)
                                    } else { kui_ui::text_el(ui, " ").text_size(font_sz) })
                            )
                            .child(
                                kui_ui::div(ui).flex_1().h_full().px_pad(8.0)
                                    .bg(if has_r { add_bg } else { p.bg_panel.with_alpha(0.35) })
                                    .flex_row().items_center().gap(6.0).overflow_hidden()
                                    .child(kui_ui::div(ui).w(28.0).flex_none().flex_row().justify_end().child(kui_ui::text_el(ui, l2[..]).text_size(11.0).font_mono().text_color(p.ink_faint)))
                                    .child(if has_r {
                                        render_intraline_diff_text(ui, r_body, span.new_start, span.new_end, font_sz, p.green, add_hl)
                                    } else { kui_ui::text_el(ui, " ").text_size(font_sz) })
                            )
                    );
                    diff_drawn += 1;
                    if diff_drawn >= 48 { break; }
                }
                continue;
            }
            var l1: u8[..8] = "";
            if dl.old_line > 0 { format(l1, dl.old_line); }
            var l2: u8[..8] = "";
            if dl.new_line > 0 { format(l2, dl.new_line); }
            let show_l = dl.kind == ide_state::DIFF_CTX;
            let show_r = dl.kind == ide_state::DIFF_CTX || dl.kind == ide_state::DIFF_ADD;
            let body = if dl.text.len > 1 && (dl.text[0] == '+' || dl.text[0] == ' ') { dl.text[1..dl.text.len] } else { dl.text[..] };
            rows = rows.child(
                kui_ui::div(ui).w_full().h(22.0).flex_row().items_center()
                    .child(
                        kui_ui::div(ui).flex_1().h_full().px_pad(8.0).border_r_1().border_color(p.border)
                            .bg(if show_l { kgpui::transparent_black() } else { p.bg_panel.with_alpha(0.35) })
                            .flex_row().items_center().gap(6.0).overflow_hidden()
                            .child(kui_ui::div(ui).w(28.0).flex_none().flex_row().justify_end().child(kui_ui::text_el(ui, if show_l { l1[..] } else { "" }).text_size(11.0).font_mono().text_color(p.ink_faint)))
                            .child(if show_l { render_highlighted_line(ui, body, diff_lang_id, syntax_lexer::LEX_NORMAL, font_sz, p, false) } else { kui_ui::text_el(ui, "").text_size(font_sz) })
                    )
                    .child(
                        kui_ui::div(ui).flex_1().h_full().px_pad(8.0)
                            .bg(if dl.kind == ide_state::DIFF_ADD { add_bg } else { kgpui::transparent_black() })
                            .flex_row().items_center().gap(6.0).overflow_hidden()
                            .child(kui_ui::div(ui).w(28.0).flex_none().flex_row().justify_end().child(kui_ui::text_el(ui, if show_r { l2[..] } else { "" }).text_size(11.0).font_mono().text_color(p.ink_faint)))
                            .child(if show_r { render_highlighted_line(ui, body, diff_lang_id, syntax_lexer::LEX_NORMAL, font_sz, p, false) } else { kui_ui::text_el(ui, "").text_size(font_sz) })
                    )
            );
            diff_drawn += 1;
            i += 1;
        } else {
            var l1: u8[..8] = "";
            if dl.old_line > 0 { format(l1, dl.old_line); }
            var l2: u8[..8] = "";
            if dl.new_line > 0 { format(l2, dl.new_line); }
            let bg = if dl.kind == ide_state::DIFF_ADD { add_bg }
                     else if dl.kind == ide_state::DIFF_DEL { del_bg }
                     else { kgpui::transparent_black() };
            let sign_s = if dl.kind == ide_state::DIFF_ADD { "+" } else if dl.kind == ide_state::DIFF_DEL { "-" } else { " " };
            let sign_c = if dl.kind == ide_state::DIFF_ADD { p.green } else if dl.kind == ide_state::DIFF_DEL { p.red } else { p.ink_faint };
            let body = if dl.text.len > 1 && (dl.text[0] == '+' || dl.text[0] == '-' || dl.text[0] == ' ') { dl.text[1..dl.text.len] } else { dl.text[..] };
            rows = rows.child(
                kui_ui::div(ui).w_full().h(22.0).px_pad(10.0).bg(bg).flex_row().items_center().gap(8.0).overflow_hidden()
                    .child(kui_ui::div(ui).w(30.0).flex_none().flex_row().justify_end().child(kui_ui::text_el(ui, l1[..]).text_size(11.0).font_mono().text_color(p.ink_faint)))
                    .child(kui_ui::div(ui).w(30.0).flex_none().flex_row().justify_end().child(kui_ui::text_el(ui, l2[..]).text_size(11.0).font_mono().text_color(p.ink_faint)))
                    .child(kui_ui::text_el(ui, sign_s).w(10.0).flex_none().text_size(font_sz).font_mono().font_semibold().text_color(sign_c))
                    .child(render_highlighted_line(ui, body, diff_lang_id, syntax_lexer::LEX_NORMAL, font_sz, p, false))
            );
            diff_drawn += 1;
            i += 1;
        }
    }

    var diff_body = kui_ui::div(ui).w_full().flex_1().relative().flex_row().overflow_hidden().child(rows);
    // Editable Side-by-Side Diff right live editor pane (bound directly to st.editor_buf with live diff recompute!)
    if !is_commit_diff && st.diff_editable && st.diff_side_by_side && st.editor_buf.lines.len > 0 {
        let eid_ed_diff_ln = kui_ui::eid_hash("kense-diff-edit-ln");
        let eid_ed_diff_sv = kui_ui::eid_hash("kense-diff-edit-sv");
        if ui.was_clicked(eid_ed_diff_sv) {
            app_controller::grid_focus_group(st, 0);
            let _ = app_controller::save_active_file(st, now_ms);
        }
        let e_start = text_buffer::clamp_scroll_top(st.diff_scroll_line, st.editor_buf.lines.len, 28);
        let e_end = if e_start + 36 < st.editor_buf.lines.len { e_start + 36 } else { st.editor_buf.lines.len };
        var erows = kui_ui::div(ui).w_full().flex_1().overflow_y_scroll().py_pad(4.0).px_pad(8.0).flex_col().gap(1.0);
        for eli in e_start..e_end {
            let lid_e = kui_ui::eid_index(eid_ed_diff_ln, eli);
            if ui.was_clicked(lid_e) {
                app_controller::grid_focus_group(st, 0);
                st.editor_buf.cursor_line = eli;
                st.editor_buf.cursor_col = text_buffer::line_text(st.editor_buf, eli).len;
            }
            let is_ec = st.active_input == app_controller::INPUT_EDITOR && eli == st.editor_buf.cursor_line;
            var eln: u8[..8] = ""; format(eln, eli + 1);
            erows = erows.child(
                kui_ui::div(ui).id_u64(lid_e).w_full().h(20.0).px_pad(4.0).cursor_text()
                    .bg(if is_ec { p.bg_active } else { kgpui::transparent_black() })
                    .flex_row().items_center().gap(6.0).overflow_hidden()
                    .child(kui_ui::div(ui).w(24.0).flex_none().flex_row().justify_end().child(kui_ui::text_el(ui, eln[..]).text_size(10.5).font_mono().text_color(p.ink_faint)))
                    .child(render_highlighted_line(ui, text_buffer::line_text(st.editor_buf, eli), diff_lang_id, syntax_lexer::LEX_NORMAL, font_sz - 1.0, p, false))
            );
        }
        diff_body = diff_body.child(
            kui_ui::div(ui).flex_1().h_full().border_l_1().border_color(p.border_strong).bg(p.bg_canvas).flex_col().overflow_hidden()
                .child(
                    kui_ui::div(ui).w_full().h(24.0).px_pad(8.0).bg(p.bg_panel).border_b_1().border_color(p.border)
                        .flex_row().items_center().justify_between()
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "LIVE EDITABLE WORKING BUFFER", "实时可编辑工作缓冲区")).text_size(10.0).font_semibold().text_color(p.brand_blue))
                        .child(
                            kui_ui::div(ui).id_u64(eid_ed_diff_sv).h(17.0).px_pad(6.0).rounded(4.0).cursor_pointer()
                                .bg(p.brand_blue).hover_bg(p.brand_blue.with_alpha(0.88)).flex_row().items_center()
                                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Save", "保存")).text_size(10.0).text_color(p.white))
                        )
                )
                .child(erows)
        );
    }
    if st.diff_lines.len > 48 {
        let track_h: f32 = 320.0;
        let ratio: f32 = (d_start as! f32) / (st.diff_lines.len - 28);
        let clamped_r: f32 = if ratio < 0.0 { 0.0 } else if ratio > 1.0 { 1.0 } else { ratio };
        let raw_th: f32 = 48.0 * track_h / st.diff_lines.len;
        let thumb_h: f32 = if raw_th < 24.0 { 24.0 } else { raw_th };
        let thumb_y: f32 = clamped_r * (track_h - thumb_h);
        diff_body = diff_body.child(
            kui_ui::div(ui).w(8.0).h_full().flex_none().bg(p.bg_panel.with_alpha(0.45)).relative()
                .child(kui_ui::div(ui).absolute().left(1.5).top(thumb_y + 4.0).w(5.0).h(thumb_h).rounded(3.0).bg(p.ink_faint.with_alpha(0.45)))
        );
    }

    kui_ui::div(ui).w_full().flex_1().flex_col().overflow_hidden()
        .child(hdr)
        .child(diff_body)
}

// Dedicated M2 Native WKWebView Editor Tab Viewport (Extension createWebviewPanel + Live Markdown Preview)
fn render_webview_panel_viewport(ui: kui_ui::Ui&, st: app_controller::AppState&, p: kense_theme::KensePalette) -> kui_ui::El {
    let eid_wv_close = kui_ui::eid_hash("kense-ed-wv-close");
    if ui.was_clicked(eid_wv_close) {
        app_controller::close_webview_panel(st);
    }
    let title = if st.webview_title.len > 0 { st.webview_title[..] } else { "Webview" };
    let vtype = if st.webview_view_type.len > 0 { st.webview_view_type[..] } else { "kstudio.webview" };
    let hdr = kui_ui::div(ui).w_full().h(30.0).px_pad(12.0).bg(p.bg_panel).border_b_1().border_color(p.border)
        .flex_row().items_center().justify_between()
        .child(
            kui_ui::div(ui).flex_row().items_center().gap(8.0)
                .child(kui::pro_icon(ui, kui::ProIcon.Eye, 13.0, p.brand_blue))
                .child(kui_ui::text_el(ui, title).text_size(12.0).font_semibold().text_color(p.ink))
                .child(
                    kui_ui::div(ui).h(17.0).px_pad(6.0).rounded(4.0).bg(p.bg_card).border_1().border_color(p.border).flex_row().items_center()
                        .child(kui_ui::text_el(ui, vtype).text_size(10.0).font_mono().text_color(p.ink_muted))
                )
        )
        .child(
            kui_ui::div(ui).id_u64(eid_wv_close).h(22.0).px_pad(8.0).rounded(5.0).cursor_pointer()
                .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border).flex_row().items_center()
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Close Webview", "关闭预览")).text_size(11.0).text_color(p.ink_secondary))
        );
    // Reserve exact frame bounds (`kense-ed-webview-slot`) where macOS native WKWebView mounts
    let slot = kui_ui::div(ui).id_u64(kui_ui::eid_hash("kense-ed-webview-slot")).w_full().flex_1().bg(p.bg_editor_card)
        .flex_col().items_center().justify_center().gap(6.0)
        .child(kui_ui::text_el(ui, title).text_size(13.0).font_medium().text_color(p.ink_muted))
        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Native WKWebView surface active", "原生 WKWebView 视图已挂载")).text_size(11.0).text_color(p.ink_faint));
    return kui_ui::div(ui).w_full().flex_1().flex_col().overflow_hidden().child(hdr).child(slot);
}

// Dedicated M3 3-Way Merge Editor (Current | Incoming top split + Editable Result bottom pane)
fn render_merge_editor_viewport(ui: kui_ui::Ui&, st: app_controller::AppState&, p: kense_theme::KensePalette, now_ms: i64) -> kui_ui::El {
    let eid_m_back = kui_ui::eid_hash("kense-merge-back");
    let eid_m_cur  = kui_ui::eid_hash("kense-merge-cur");
    let eid_m_inc  = kui_ui::eid_hash("kense-merge-inc");
    let eid_m_both = kui_ui::eid_hash("kense-merge-both");
    let eid_m_save = kui_ui::eid_hash("kense-merge-save");
    if ui.was_clicked(eid_m_back) { st.merge_editor_mode = false; }
    if ui.was_clicked(eid_m_save) { let _ = app_controller::save_active_file(st, now_ms); }

    // Locate first conflict marker block in active editor_buf
    var c_start: i64 = -1;
    var c_sep: i64 = -1;
    var c_end: i64 = -1;
    for li in st.editor_buf.lines.len {
        let s = text_buffer::line_text(st.editor_buf, li);
        if c_start < 0 && starts_with(s, "<<<<<<<") { c_start = li; }
        else if c_start >= 0 && c_sep < 0 && starts_with(s, "=======") { c_sep = li; }
        else if c_sep >= 0 && starts_with(s, ">>>>>>>") { c_end = li; break; }
    }
    if c_start >= 0 {
        if ui.was_clicked(eid_m_cur)  { let _ = app_controller::resolve_merge_conflict_at(st, c_start, 0, now_ms); }
        if ui.was_clicked(eid_m_inc)  { let _ = app_controller::resolve_merge_conflict_at(st, c_start, 1, now_ms); }
        if ui.was_clicked(eid_m_both) { let _ = app_controller::resolve_merge_conflict_at(st, c_start, 2, now_ms); }
    }

    let hdr = kui_ui::div(ui).w_full().h(32.0).px_pad(12.0).bg(p.bg_panel).border_b_1().border_color(p.border)
        .flex_row().items_center().justify_between()
        .child(
            kui_ui::div(ui).flex_row().items_center().gap(8.0)
                .child(kui::pro_icon(ui, kui::ProIcon.GitBranch, 13.0, p.amber))
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "3-Way Merge Editor", "3-Way 三方合并编辑器")).text_size(12.5).font_semibold().text_color(p.ink))
                .child(kui_ui::text_el(ui, if c_start >= 0 { kense_theme::tr(st.zh, "Conflict detected", "检测到冲突块") } else { kense_theme::tr(st.zh, "All conflicts resolved", "所有冲突已解决") }).text_size(11.0).text_color(if c_start >= 0 { p.amber } else { p.green }))
        )
        .child(
            kui_ui::div(ui).flex_row().items_center().gap(6.0)
                .child(kui_ui::div(ui).id_u64(eid_m_cur).h(22.0).px_pad(7.0).rounded(5.0).cursor_pointer().bg(p.green.with_alpha(0.16)).hover_bg(p.green.with_alpha(0.26)).flex_row().items_center().child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Accept Current", "采用当前")).text_size(11.0).text_color(p.green)))
                .child(kui_ui::div(ui).id_u64(eid_m_inc).h(22.0).px_pad(7.0).rounded(5.0).cursor_pointer().bg(p.brand_blue.with_alpha(0.16)).hover_bg(p.brand_blue.with_alpha(0.26)).flex_row().items_center().child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Accept Incoming", "采用传入")).text_size(11.0).text_color(p.brand_blue)))
                .child(kui_ui::div(ui).id_u64(eid_m_both).h(22.0).px_pad(7.0).rounded(5.0).cursor_pointer().bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border).flex_row().items_center().child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Accept Both", "保留双方")).text_size(11.0).text_color(p.ink_secondary)))
                .child(kui_ui::div(ui).id_u64(eid_m_save).h(22.0).px_pad(8.0).rounded(5.0).cursor_pointer().bg(p.brand_blue).flex_row().items_center().child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Complete Merge", "保存合并")).text_size(11.0).text_color(p.white)))
                .child(kui_ui::div(ui).id_u64(eid_m_back).h(22.0).px_pad(8.0).rounded(5.0).cursor_pointer().bg(p.bg_card).border_1().border_color(p.border).flex_row().items_center().child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Back", "返回")).text_size(11.0).text_color(p.ink_secondary)))
        );

    var cur_col = kui_ui::div(ui).flex_1().h_full().border_r_1().border_color(p.border).p(10.0).overflow_y_scroll().flex_col().gap(2.0)
        .child(kui_ui::text_el(ui, "CURRENT (HEAD)").text_size(10.5).font_semibold().text_color(p.green));
    var inc_col = kui_ui::div(ui).flex_1().h_full().p(10.0).overflow_y_scroll().flex_col().gap(2.0)
        .child(kui_ui::text_el(ui, "INCOMING").text_size(10.5).font_semibold().text_color(p.brand_blue));
    if c_start >= 0 && c_sep > c_start && c_end > c_sep {
        for li in (c_start + 1)..c_sep {
            cur_col = cur_col.child(kui_ui::text_el(ui, text_buffer::line_text(st.editor_buf, li)).text_size(12.0).font_mono().text_color(p.ink));
        }
        for li in (c_sep + 1)..c_end {
            inc_col = inc_col.child(kui_ui::text_el(ui, text_buffer::line_text(st.editor_buf, li)).text_size(12.0).font_mono().text_color(p.ink));
        }
    } else {
        cur_col = cur_col.child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "No active conflict markers in file.", "当前文件无未解决冲突标记。")).text_size(11.5).text_color(p.ink_muted));
    }

    var res_col = kui_ui::div(ui).w_full().flex_1().border_t_1().border_color(p.border_strong).p(10.0).bg(p.bg_canvas).overflow_y_scroll().flex_col().gap(2.0)
        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "RESULT (EDITABLE BUFFER)", "合并结果（实时工作缓冲区）")).text_size(10.5).font_semibold().text_color(p.ink_muted));
    let r_lim = if st.editor_buf.lines.len > 40 { 40 } else { st.editor_buf.lines.len };
    for li in r_lim {
        res_col = res_col.child(kui_ui::text_el(ui, text_buffer::line_text(st.editor_buf, li)).text_size(12.0).font_mono().text_color(p.ink));
    }

    return kui_ui::div(ui).w_full().flex_1().flex_col().overflow_hidden()
        .child(hdr)
        .child(kui_ui::div(ui).w_full().h(200.0).flex_none().flex_row().overflow_hidden().child(cur_col).child(inc_col))
        .child(res_col);
}

// Keep every pane and tab bound to the same document after a drag.
fn move_open_tab(st: app_controller::AppState&, from: i64, to: i64) -> bool {
    if from < 0 || to < 0 || from >= st.open_files.len || to >= st.open_files.len || from == to { return false; }
    let moved = copy(st.open_files[from]);
    if from < to {
        for k in from..to { st.open_files[k] = st.open_files[k + 1]; }
    } else {
        var k = from;
        while k > to { st.open_files[k] = st.open_files[k - 1]; k -= 1; }
    }
    st.open_files[to] = moved;
    st.active_file_idx = document_store::after_move(st.active_file_idx, from, to);
    st.split_file_idx = document_store::after_move(st.split_file_idx, from, to);
    st.grid_file_idx3 = document_store::after_move(st.grid_file_idx3, from, to);
    st.grid_file_idx4 = document_store::after_move(st.grid_file_idx4, from, to);
    st.close_dirty_confirm = document_store::after_move(st.close_dirty_confirm, from, to);
    if st.ctx_kind == ide_state::CTX_TAB {
        st.ctx_target_idx = document_store::after_move(st.ctx_target_idx, from, to);
    }
    for gi in st.grid_groups.len {
        let group .= st.grid_groups[gi];
        for ti in group.tab_count {
            group.tab_file_idxs[ti] = document_store::after_move(group.tab_file_idxs[ti], from, to) as! i32;
        }
    }
    st.workspace_dirty = true;
    return true;
}

// Avoid zero-row layouts on very small panes and bound the number of rows
// emitted by one pane on a single frame.
fn visible_pane_rows(fit: i64) -> i64
    ensures valid_count: result >= 1 && result <= 96
    ensures fits: !(fit >= 1 && fit <= 96) || result == fit
    ensures tiny: fit >= 1 || result == 1
    ensures huge: fit <= 96 || result == 96
{
    if fit < 1 { return 1; }
    if fit > 96 { return 96; }
    return fit;
}

// Process jumps before resolving tab names or borrowing line buffers for the frame.
fn handle_reference_zone(ui: kui_ui::Ui&, st: app_controller::AppState&) {
    if !st.ref_peek_open { return; }
    if !app_controller::reference_zone_current(st) || st.ref_peek_hits.len == 0 ||
        ui.was_clicked(kui_ui::eid_hash("kense-ed-ref-close")) {
        st.ref_peek_open = false;
        return;
    }
    let count = if st.ref_peek_hits.len > 30 { 30 } else { st.ref_peek_hits.len };
    if st.ref_peek_sel < 0 || st.ref_peek_sel >= count { st.ref_peek_sel = 0; }
    var jump = ui.was_clicked(kui_ui::eid_hash("kense-ed-ref-jump"));
    for i in count {
        if ui.was_clicked(kui_ui::eid_index(kui_ui::eid_hash("kense-ed-ref-row"), i)) {
            jump = st.ref_peek_sel == i;
            st.ref_peek_sel = i;
            break;
        }
    }
    if jump {
        let hit = st.ref_peek_hits[st.ref_peek_sel];
        st.ref_peek_open = false;
        app_controller::open_file_by_rel_path(st, hit.file[..], hit.line);
    }
}

fn reference_zone_top(st: app_controller::AppState&, pane: i32, current: i64, count: i64, visible: i64, hidden: bool) -> i64 {
    let normal = text_buffer::clamp_scroll_top(current, count, visible);
    let anchor = st.ref_zone_line;
    if !st.ref_peek_open || pane != st.ref_zone_pane || hidden || anchor < 0 || anchor >= count || anchor >= 1000000 { return normal; }
    let room = visible - ide_state::zone_rows(visible);
    if st.ref_zone_reveal {
        st.ref_zone_reveal = false;
        return ide_state::zone_reveal_top(normal, anchor, room);
    }
    // At the end of a file allow the widget itself to scroll into view.
    if anchor >= count - visible { return text_buffer::clamp_scroll_top(current, count, room); }
    return normal;
}

fn reference_zone(ui: kui_ui::Ui&, st: app_controller::AppState&, p: kense_theme::KensePalette, height: f32) -> kui_ui::El {
    let eid_ref_row    = kui_ui::eid_hash("kense-ed-ref-row");
    let eid_ref_close  = kui_ui::eid_hash("kense-ed-ref-close");
    let eid_ref_jump = kui_ui::eid_hash("kense-ed-ref-jump");
    let rmax = if st.ref_peek_hits.len > 30 { 30 } else { st.ref_peek_hits.len };
    if st.ref_peek_sel < 0 || st.ref_peek_sel >= rmax { st.ref_peek_sel = 0; }
    var rlist = kui_ui::div(ui).w(260.0).flex_none().border_l_1().border_color(p.border).overflow_y_scroll().p(5.0).flex_col().gap(2.0);
    for ri in rmax {
        let rh = st.ref_peek_hits[ri];
        let re = kui_ui::eid_index(eid_ref_row, ri);
        var rloc: u8[..544] = "";
        rloc.append(rh.file[..]); rloc.push(':'); format(rloc, rh.line);
        let is_rsel = ri == st.ref_peek_sel;
        let ref_ink = if is_rsel { p.ink } else { p.brand_blue };
        rlist = rlist.child(
            kui_ui::div(ui).id_u64(re).w_full().h(22.0).px_pad(7.0).rounded(4.0).cursor_pointer()
                .bg(if is_rsel { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                .flex_row().items_center().gap(6.0)
                .child(kense_theme::render_file_icon(ui, rh.file[..], 11.0, p, ref_ink))
                .child(kui_ui::text_el(ui, rloc[..]).text_size(11.0).text_color(ref_ink).truncate())
        );
    }
    let sel_hit = st.ref_peek_hits[st.ref_peek_sel];
    let preview_pane = kui_ui::div(ui).flex_1().h_full().p(10.0).bg(p.bg_editor_card).flex_col().gap(6.0).overflow_hidden()
        .child(
            kui_ui::div(ui).w_full().flex_row().items_center().justify_between()
                .child(kui_ui::text_el(ui, sel_hit.file[..]).text_size(11.0).text_color(p.ink_muted))
                .child(
                    kui_ui::div(ui).id_u64(eid_ref_jump).h(20.0).px_pad(7.0).rounded(4.0).cursor_pointer().bg(p.bg_hover)
                        .flex_row().items_center()
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Jump", "跳转")).text_size(10.5).text_color(p.brand_blue))
                )
        )
        .child(kui_ui::text_el(ui, trim(sel_hit.preview[..])).text_size(12.0).font_mono().text_color(p.ink));

    var rcnt: u8[..24] = "(";
    format(rcnt, st.ref_peek_hits.len);
    rcnt.push(')');
    return kui_ui::div(ui).id_u64(kui_ui::eid_hash("kense-ed-ref-zone")).w_full().flex_none().h(height)
        .rounded(8.0).bg(p.bg_card).border_1().border_color(p.brand_blue.with_alpha(0.6)).shadow_lg()
        .flex_col().overflow_hidden()
        .child(
            kui_ui::div(ui).w_full().h(26.0).px_pad(10.0).bg(p.bg_panel).border_b_1().border_color(p.border)
                .flex_row().items_center().justify_between()
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(6.0)
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "References", "引用窥视")).text_size(11.5).font_semibold().text_color(p.brand_blue))
                        .child(kui_ui::text_el(ui, st.ref_peek_word[..]).text_size(11.5).font_mono().text_color(p.ink))
                        .child(kui_ui::text_el(ui, rcnt[..]).text_size(11.0).text_color(p.ink_muted))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_ref_close).size(18.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.Close, 10.5, p.ink_muted))
                )
        )
        .child(kui_ui::div(ui).w_full().flex_1().flex_row().overflow_hidden().child(preview_pane).child(rlist));
}

// All secondary panes share selection, caret and click handling. Scroll offsets
// come from the controller, so the UI must not add a second independent scroll.
fn render_pane_rows(
    ui: kui_ui::Ui&, st: app_controller::AppState&, p: kense_theme::KensePalette, pane: i32,
    slang: i32, eid_sp_line: u64, eid_pane: u64, font_sz: f32, line_h: f32, caret_on: bool,
) -> kui_ui::El {
    let buf .= app_controller::pane_buffer(st, pane);
    let sp_focused = st.active_editor_pane == pane;
    let cell_w = gpu_host::mono_cell_width(font_sz);
    let click_x, click_shift, _, _, _ = last_click_info(ui);
    let pane_box = ui.bounds_of(eid_pane);
    let fit: i64 = if pane_box.size.height > 38.0 { ((pane_box.size.height - 38.0) / (line_h + 1.0)) as! i64 } else { 16 };
    let visible = visible_pane_rows(fit);
    let current = if pane == 2 { st.grid_scroll3 } else if pane == 3 { st.grid_scroll4 } else { st.split_scroll_line };
    let hidden_zone = st.ref_peek_open && text_buffer::is_line_hidden_by_fold(buf, st.ref_zone_line);
    let s_start = reference_zone_top(st, pane, current, buf.lines.len, visible, hidden_zone);
    if pane_box.size.height > 38.0 {
        if pane == 2 { st.grid_scroll3 = s_start; }
        else if pane == 3 { st.grid_scroll4 = s_start; }
        else { st.split_scroll_line = s_start; }
    }
    let s_end = if s_start + visible < buf.lines.len { s_start + visible } else { buf.lines.len };
    var srows = kui_ui::div(ui).w_full().flex_1().overflow_hidden().py_pad(6.0).px_pad(10.0).flex_col().gap(1.0);
    let sp_scroll_x: f32 = if pane != 1 || st.editor_word_wrap { 0.0 } else { st.split_scroll_x };
    let sp_has_sel = text_buffer::has_non_empty_selection(buf);
    let sp_sl, sp_sc, sp_el, sp_ec = text_buffer::normalized_selection(buf);
    var sp_br_line: i64 = -1;
    var sp_br_col: i64 = -1;
    if st.match_brackets && sp_focused { sp_br_line, sp_br_col = text_buffer::find_matching_bracket(buf); }
    var zone_space: i64 = 0;
    for si in s_start..s_end {
        if si - s_start + zone_space >= visible { break; }
        let s_eid = kui_ui::eid_index(eid_sp_line, si);
        let srb = ui.bounds_of(s_eid);
        if ui.was_clicked(s_eid) {
            app_controller::grid_focus_group(st, pane);
            let sorig: f32 = if srb.size.width > 10.0 { srb.origin.x } else { 0.0 };
            app_controller::set_editor_cursor_from_click(st, si, click_x, sorig, font_sz, click_shift);
        }
        var snum: u8[..12] = "";
        format(snum, si + 1);
        let stxt = text_buffer::line_text(buf, si);
        let s_cur = sp_focused && st.active_input == app_controller::INPUT_EDITOR && si == buf.cursor_line;
        var sbox = kui_ui::div(ui).id_u64(s_eid).flex_1().h(line_h).relative().cursor_text()
            .flex_row().items_center();
        if sp_scroll_x > 0.5 && !st.editor_word_wrap { sbox = sbox.overflow_hidden(); }
        // Selection highlight on split pane
        if sp_has_sel && si >= sp_sl && si <= sp_el {
            let c0 = if si == sp_sl { text_buffer::clamp_col(sp_sc, stxt.len) } else { 0 };
            let c1 = if si == sp_el { text_buffer::clamp_col(sp_ec, stxt.len) } else { stxt.len };
            let sx0 = gpu_host::measure_mono_width(font_sz, stxt[0..c0]) - sp_scroll_x;
            let sx1 = gpu_host::measure_mono_width(font_sz, stxt[0..c1]) - sp_scroll_x;
            let sw = if sx1 > sx0 { sx1 - sx0 } else if si < sp_el { cell_w } else { 0.0 };
            if sw > 0.5 {
                sbox = sbox.child(
                    kui_ui::div(ui).absolute().left(if sx0 < 0.0 { 0.0 } else { sx0 }).top(1.0).bottom(1.0).w(sw).rounded(2.0)
                        .bg(p.brand_blue.with_alpha(if p.is_dark { 0.30 } else { 0.22 }))
                );
            }
        }
        // Matching bracket highlight on focused split pane
        if sp_br_line == si && sp_br_col >= 0 && sp_br_col < stxt.len {
            let bx = gpu_host::measure_mono_width(font_sz, stxt[0..sp_br_col]) - sp_scroll_x;
            if bx >= -cell_w {
                sbox = sbox.child(
                    kui_ui::div(ui).absolute().left(bx).top(2.0).bottom(2.0).w(cell_w).rounded(2.0)
                        .border_1().border_color(p.brand_blue.with_alpha(0.70)).bg(p.brand_blue.with_alpha(0.14))
                );
            }
        }
        let sh_el = render_highlighted_line(ui, stxt, slang, syntax_lexer::LEX_NORMAL, font_sz, p, st.editor_word_wrap);
        if sp_scroll_x > 0.5 && !st.editor_word_wrap {
            sbox = sbox.child(kui_ui::div(ui).absolute().left(-sp_scroll_x).top(0.0).bottom(0.0).flex_row().items_center().child(sh_el));
        } else {
            sbox = sbox.child(sh_el);
        }
        if s_cur && caret_on {
            let scx = gpu_host::measure_mono_width(font_sz, stxt[0..text_buffer::clamp_col(buf.cursor_col, stxt.len)]) - sp_scroll_x;
            if scx >= -2.0 {
                sbox = sbox.child(kui_ui::div(ui).absolute().left(scx).top(2.0).bottom(2.0).w(2.0).rounded(1.0).bg(p.brand_blue));
            }
        }
        srows = srows.child(
            kui_ui::div(ui).w_full().h(line_h).flex_none().bg(if st.line_highlight && s_cur { p.bg_card } else { kgpui::transparent_black() }).flex_row().items_center().gap(8.0)
                .child(kui_ui::div(ui).w(26.0).flex_none().flex_row().justify_end().child(kui_ui::text_el(ui, snum[..]).text_size(11.0).font_mono().text_color(if s_cur { p.ink } else { p.ink_faint })))
                .child(sbox)
        );
        if st.ref_peek_open && ide_state::zone_at(si, st.ref_zone_line, pane, st.ref_zone_pane, hidden_zone) {
            zone_space = ide_state::zone_rows(visible);
            if zone_space > 0 { srows = srows.child(reference_zone(ui, st, p, zone_space * (line_h + 1.0) - 1.0)); }
        }
    }
    return srows;
}

fn tab_icon_path(st: const app_controller::AppState&, idx: i64, fallback: const u8[:]) -> const u8[:] {
    if idx < 0 || idx >= st.open_files.len { return fallback; }
    return icon_path::select(st.open_files[idx].full_path[..], "", fallback);
}

fn inside_track(box: kui_ui::Bounds, x: f32, y: f32) -> bool {
    return box.size.height > 20.0 && x >= box.origin.x && x < box.origin.x + box.size.width &&
        y >= box.origin.y && y < box.origin.y + box.size.height;
}

fn preview_size(width: i64, height: i64) -> i64
    ensures bounded: result >= 0 && result <= 67108864
    ensures invalid: (width > 0 && height > 0 && width <= 4096 && height <= 4096) || result == 0
    ensures present: !(width > 0 && height > 0 && width <= 4096 && height <= 4096) || result > 0
{
    if width <= 0 || height <= 0 || width > 4096 || height > 4096 { return 0; }
    return width * height * 4;
}

fn load_preview(st: app_controller::AppState&) {
    let tab .= st.open_files[st.active_file_idx];
    if tab.disk_digest.len == 64 && st.preview_digest[..] == tab.disk_digest[..] { return; }
    st.preview_pixels.clear();
    st.preview_digest = tab.disk_digest;
    if tab.disk_size <= 0 || tab.disk_size > 16777216 { return; }
    var raw: u8[>..] = [];
    if !app_controller::read_baseline(tab, raw) { return; }
    var image = kgpui::RenderImage { .. };
    if !image.decode_image(raw[..]) { return; }
    let size = preview_size(image.width, image.height);
    if size == 0 || size > image.pixels.len { return; }
    st.preview_width = image.width as! i32;
    st.preview_height = image.height as! i32;
    st.preview_pixels.append(image.pixels[0..size]);
}

fn render_editor_area(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64, editor_width: f32, editor_height: f32) -> kui_ui::El {
    handle_reference_zone(ui, st);
    let p = kense_theme::palette();

    let eid_open_proj  = kui_ui::eid_hash("kense-ide-open-proj");
    let eid_cmds_lnk   = kui_ui::eid_hash("kense-ide-cmds-lnk");
    let eid_go_file    = kui_ui::eid_hash("kense-ide-go-file");
    let eid_find_files = kui_ui::eid_hash("kense-ide-find-files");
    let eid_tog_term   = kui_ui::eid_hash("kense-ide-wm-term");
    let eid_open_set   = kui_ui::eid_hash("kense-ide-wm-settings");
    let eid_tab_surf   = kui_ui::eid_hash("kense-ide-tab-surf");
    let eid_tab_base   = kui_ui::eid_hash("kense-ide-tab");
    let eid_tabx_base  = kui_ui::eid_hash("kense-ide-tabx");
    let eid_tab_set    = kui_ui::eid_hash("kense-ide-tab-settings");
    let eid_tab_set_x  = kui_ui::eid_hash("kense-ide-tab-settings-x");
    let eid_btn_run    = kui_ui::eid_hash("kense-ide-btn-run");
    let eid_btn_run_dd = kui_ui::eid_hash("kense-ide-btn-run-dd");
    let eid_btn_split  = kui_ui::eid_hash("kense-ide-btn-split");
    let eid_btn_more   = kui_ui::eid_hash("kense-ide-btn-more");
    let inline_progress = app_controller::show_inline_progress(st, now_ms);
    let eid_line_base  = kui_ui::eid_hash("kense-ide-line");
    let eid_bp_gutter  = kui_ui::eid_hash("kense-ide-bp-gutter");
    let eid_git_gutter = kui_ui::eid_hash("kense-ide-git-gutter");
    let eid_fold_base  = kui_ui::eid_hash("kense-ide-fold");
    let eid_fold_badge = kui_ui::eid_hash("kense-ide-fold-badge");
    let eid_mm_base    = kui_ui::eid_hash("kense-ide-mm-row");
    let eid_sp_cycle   = kui_ui::eid_hash("kense-ide-sp-cycle");
    let eid_sp_close   = kui_ui::eid_hash("kense-ide-sp-close");
    let eid_sp_focus   = kui_ui::eid_hash("kense-ide-sp-focus");
    let eid_sp_line    = kui_ui::eid_hash("kense-ide-sp-line");
    let eid_wt_step    = kui_ui::eid_hash("kense-ide-wt-step");
    let eid_wt_open = kui_ui::eid_hash("kense-ide-wt-open");
    let eid_wt_show    = kui_ui::eid_hash("kense-ide-wt-show");
    let eid_wt_newf    = kui_ui::eid_hash("kense-ide-wt-newf");
    let eid_wt_clone   = kui_ui::eid_hash("kense-ide-wt-clone");
    let eid_wt_rec     = kui_ui::eid_hash("kense-ide-wt-rec");
    let eid_wt_close   = kui_ui::eid_hash("kense-ide-wt-close");
    let eid_dbg_cont   = kui_ui::eid_hash("kense-dbg-tb-cont");
    let eid_dbg_over   = kui_ui::eid_hash("kense-dbg-tb-over");
    let eid_dbg_into   = kui_ui::eid_hash("kense-dbg-tb-into");
    let eid_dbg_out    = kui_ui::eid_hash("kense-dbg-tb-out");
    let eid_dbg_rst    = kui_ui::eid_hash("kense-dbg-tb-rst");
    let eid_dbg_stop   = kui_ui::eid_hash("kense-dbg-tb-stop");

    if ui.was_clicked(eid_open_proj) || ui.was_clicked(eid_wt_open) { app_controller::choose_folder_dialog(st, now_ms); }
    if ui.was_clicked(eid_wt_newf) {
        // Enter now belongs to the filename field or editor, not the launch button.
        ui.clear_focus();
        if st.folder_open {
            app_controller::activate_primary_view(st, kense_workspace::IDE_NAV_EXPLORER, false);
            app_controller::begin_root_create(st, 1, now_ms);
        } else {
            app_controller::open_new_untitled_file(st, now_ms);
        }
    }
    if ui.was_clicked(eid_wt_clone) {
        app_controller::open_quick_pick(st, ide_state::QP_FILES, ">git clone");
    }
    if ui.was_clicked(eid_wt_close) {
        st.welcome_tab_visible = false;
        st.walkthrough_page = walkthrough::Page { .. };
    }
    if ui.was_clicked(eid_wt_show) { app_controller::set_welcome_startup(st, !st.show_welcome_startup, false); }
    for ri in st.recent_folders.len {
        if ri >= 5 { break; }
        if ui.was_clicked(kui_ui::eid_index(eid_wt_rec, ri)) {
            app_controller::open_recent_folder(st, ri, now_ms);
            break;
        }
    }
    if ui.was_clicked(eid_cmds_lnk) {
        st.quick_open_visible = true;
        st.active_input = app_controller::INPUT_QUICK_SEARCH;
        st.quick_search.clear();
        st.quick_search.push('>');
    }
    if ui.was_clicked(eid_go_file) {
        st.quick_open_visible = true;
        st.active_input = app_controller::INPUT_QUICK_SEARCH;
        st.quick_search.clear();
    }
    if ui.was_clicked(eid_find_files) {
        app_controller::activate_primary_view(st, kense_workspace::IDE_NAV_SEARCH, false);
    }
    if ui.was_clicked(eid_tog_term) {
        st.ide_bottom_panel = true;
        st.ide_bottom_tab = app_controller::BOTTOM_TAB_TERMINAL;
        if st.term_sessions.len == 0 { let _ = app_controller::open_new_terminal(st, now_ms); }
        st.active_input = app_controller::INPUT_TERMINAL;
    }
    if ui.was_clicked(eid_open_set) { app_controller::open_settings(st, false); }
    if ui.was_clicked(eid_btn_run) {
        st.debug_toolbar_active = true;
        let tk = if st.debug_config_idx == 1 { k_tools::KTOOL_VERIFY } else if st.debug_config_idx == 2 { k_tools::KTOOL_RUN } else { k_tools::KTOOL_CHECK };
        app_controller::trigger_k_tool(st, tk, now_ms);
    }
    if ui.was_clicked(eid_btn_run_dd) {
        let rb = ui.bounds_of(eid_btn_run_dd);
        app_controller::open_context_menu(st, ide_state::CTX_RUN_SPLIT, if rb.size.width > 1.0 { rb.origin.x - 180.0 } else { st.win_lw - 270.0 }, if rb.size.height > 1.0 { rb.origin.y + rb.size.height + 4.0 } else { 78.0 }, -1, now_ms);
    }
    if ui.was_clicked(eid_btn_split) { app_controller::toggle_split_editor(st); }
    if ui.was_clicked(eid_btn_more) {
        let mb = ui.bounds_of(eid_btn_more);
        app_controller::open_context_menu(st, ide_state::CTX_EDITOR_MORE, if mb.size.width > 1.0 { mb.origin.x - 210.0 } else { st.win_lw - 260.0 }, if mb.size.height > 1.0 { mb.origin.y + mb.size.height + 4.0 } else { 78.0 }, -1, now_ms);
    }
    if ui.was_clicked(eid_tab_set) { st.settings_mode = ide_state::SETTINGS_TAB; }
    if ui.was_clicked(eid_tab_set_x) { st.settings_mode = ide_state::SETTINGS_CLOSED; }

    if ui.was_clicked(eid_dbg_cont) {
        if st.dap_state == debug_state::DBG_PAUSED { app_controller::dap_cmd(st, async_worker::DREQ_CONTINUE); }
        else if st.dap_state == debug_state::DBG_RUNNING { app_controller::dap_cmd(st, async_worker::DREQ_PAUSE); }
        else { st.debug_paused = !st.debug_paused; }
    }
    if ui.was_clicked(eid_dbg_over) {
        if st.dap_state == debug_state::DBG_PAUSED { app_controller::dap_cmd(st, async_worker::DREQ_NEXT); }
        else { app_controller::show_toast(st, kense_theme::tr(st.zh, "Step Over", "单步跳过"), now_ms); }
    }
    if ui.was_clicked(eid_dbg_into) {
        if st.dap_state == debug_state::DBG_PAUSED { app_controller::dap_cmd(st, async_worker::DREQ_STEP_IN); }
        else { app_controller::show_toast(st, kense_theme::tr(st.zh, "Step Into", "单步步入"), now_ms); }
    }
    if ui.was_clicked(eid_dbg_out) {
        if st.dap_state == debug_state::DBG_PAUSED { app_controller::dap_cmd(st, async_worker::DREQ_STEP_OUT); }
        else { app_controller::show_toast(st, kense_theme::tr(st.zh, "Step Out", "单步跳出"), now_ms); }
    }
    if ui.was_clicked(eid_dbg_rst) { app_controller::start_live_debug(st, st.debug_config_idx, now_ms); }
    if ui.was_clicked(eid_dbg_stop) { app_controller::stop_live_debug(st, now_ms); }

    // Tab drag-to-reorder & click handling
    var reordered = false;
    for ev in ui.events {
        match ev.kind {
            MouseDown => {
                if ev.button == 1 && st.open_files.len > 1 {
                    for ti in st.open_files.len {
                        let tb = ui.bounds_of(kui_ui::eid_index(eid_tab_base, ti));
                        if tb.size.width > 1.0 && ev.x >= tb.origin.x && ev.x <= tb.origin.x + tb.size.width &&
                           ev.y >= tb.origin.y && ev.y <= tb.origin.y + tb.size.height {
                            st.drag_tab_idx = ti;
                            st.drag_tab_start_x = ev.x;
                            break;
                        }
                    }
                }
            },
            MouseUp => {
                if st.drag_tab_idx >= 0 && st.drag_tab_idx < st.open_files.len {
                    let dx = if ev.x >= st.drag_tab_start_x { ev.x - st.drag_tab_start_x } else { st.drag_tab_start_x - ev.x };
                    var drop_idx: i64 = -1;
                    if dx >= 6.0 {
                        for ti in st.open_files.len {
                            let tb = ui.bounds_of(kui_ui::eid_index(eid_tab_base, ti));
                            if tb.size.width > 1.0 && ev.x >= tb.origin.x && ev.x <= tb.origin.x + tb.size.width &&
                               ev.y >= tb.origin.y - 8.0 && ev.y <= tb.origin.y + tb.size.height + 8.0 {
                                drop_idx = ti;
                                break;
                            }
                        }
                    }
                    if drop_idx >= 0 && drop_idx != st.drag_tab_idx {
                        let from = st.drag_tab_idx;
                        let to = ide_state::clamp_tab_drag_target(from, drop_idx, st.open_files.len);
                        reordered = move_open_tab(st, from, to);
                    }
                    st.drag_tab_idx = -1;
                }
            },
            _ => {},
        }
    }

    for i in st.open_files.len {
        if reordered { break; }
        let tab_id = kui_ui::eid_index(eid_tab_base, i);
        if ui.was_right_clicked(tab_id) {
            let tb = ui.bounds_of(tab_id);
            app_controller::open_context_menu(st, ide_state::CTX_TAB, if tb.size.width > 1.0 { tb.origin.x } else { 320.0 }, if tb.size.height > 1.0 { tb.origin.y + tb.size.height + 2.0 } else { 78.0 }, i, now_ms);
            break;
        }
        if ui.was_clicked(kui_ui::eid_index(eid_tabx_base, i)) {
            st.drag_tab_idx = -1;
            app_controller::request_close_open_file(st, i, now_ms);
            break;
        } else if ui.was_clicked(tab_id) {
            st.close_dirty_confirm = -1;
            st.ext_active_tab = -1;
            if st.settings_mode == ide_state::SETTINGS_TAB { st.settings_mode = ide_state::SETTINGS_CLOSED; }
            app_controller::grid_focus_group(st, 0);
            app_controller::select_open_file(st, i);
        }
    }

    let showing_settings_tab = st.settings_mode == ide_state::SETTINGS_TAB;
    let showing_ext_tab = st.ext_active_tab >= 0 && !showing_settings_tab;
    let has_file = st.open_files.len > 0 && st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len;

    if !has_file && !showing_settings_tab && !showing_ext_tab && !st.diff_mode {
        // Rich Built-in IDE Welcome Tab (aligned with Rust KStudio `01_rust_welcome.png`: Start + Recent + Walkthroughs!)
        if !st.welcome_tab_visible {
            return kui_ui::div(ui).flex_1().h_full().bg(p.bg_editor_card);
        }
        walkthrough_view::handle_clicks(ui, st, now_ms);

        let page_height = max(0.0, editor_height - 32.0);
        let stacked = ide_state::welcome_stacked(editor_width as! i32);
        let heading_visible = ide_state::welcome_heading_visible(editor_width as! i32, page_height as! i32);
        let grid_width = max(0.0, min(1200.0, editor_width - 48.0));
        let track = if stacked { 0.0 } else { grid_width / 15.0 };
        let inset = (editor_width - grid_width) * 0.5 + track;
        let column_width = if stacked { grid_width } else { track * 6.0 };
        let columns = if stacked { kui_ui::div(ui).flex_col().gap(18.0) } else { kui_ui::div(ui).flex_row().gap(track) };
        let tab_border = if p.is_dark && !kense_theme::has_custom_theme() { kui_ui::rgb(0x252526) } else { p.border };
        let corner: f32 = if st.layout_density == ide_state::DENSITY_COMPACT { 0.0 } else { 7.0 };
        // Rust editor_title_toolbar (editor_view.rs:258): split-horizontal and ellipsis codicons,
        // 16px icon boxes centered at logical (978.0, 51.5) and (1004.0, 51.5).
        let wt_actions =
            kui_ui::div(ui).pr(3.0).mb(4.0).flex_row().items_center().gap(2.0)
                .child(
                    kui_ui::div(ui).id_u64(eid_btn_split).role(kgpui::Role.Button)
                        .aria_label(kense_theme::tr(st.zh, "Split Editor Right", "向右拆分编辑器")).cursor_pointer()
                        .size(24.0).rounded(5.0).hover_bg(p.bg_hover).active_bg(p.bg_active)
                        .flex_row().items_center().justify_center()
                        .child(codicon::icon_el(ui, codicon::Codicon.SplitHorizontal, 16.0, if st.split_editor { p.brand_blue } else { p.ink }))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_btn_more).role(kgpui::Role.Button)
                        .aria_label(kense_theme::tr(st.zh, "More Editor Actions", "更多编辑器操作")).cursor_pointer()
                        .size(24.0).rounded(5.0).hover_bg(p.bg_hover).active_bg(p.bg_active)
                        .flex_row().items_center().justify_center()
                        .child(codicon::icon_el(ui, codicon::Codicon.Ellipsis, 16.0, p.ink))
                );
        // The strip follows the editor card. The connected tab has a smaller right cap.
        let strip_radius = if st.layout_density == ide_state::DENSITY_COMPACT { 0.0 } else { 8.0 };
        var wt_tab = kui_ui::div(ui).w_full().h(32.0).flex_none().rounded_tl(strip_radius).rounded_tr(strip_radius).bg(p.bg_tab_bar).pb(1.0).px_pad(0.0).pt(4.0).flex_row().items_end().justify_between()
            .child(kui_ui::div(ui).absolute().left(0.0).right(0.0).bottom(0.0).h(1.0).bg(tab_border))
            .child(
                kui_ui::div(ui).h(32.0).pl(7.0).pr(8.5)
                    .relative().top(0.5)
                    .flex_row().items_center()
                    .child(
                        // The first tab shares the editor's clipped left cap.
                        kui_ui::div(ui).absolute().left(0.0).top(0.5).w(strip_radius).h(32.0)
                            .rounded_tl(strip_radius).bg(p.tab_connected_bg)
                    )
                    .child(
                        // Extend the top stroke under the frame. The right
                        // shoulder starts exactly at the strip baseline.
                        kui_ui::div(ui).absolute().left(strip_radius).right(0.0).top(-0.5).h(33.0)
                            .rounded_tr(corner).bg(p.tab_connected_bg)
                            .border_t_1().border_r_1().border_color(tab_border)
                    )
                    // Join the selected surface to the editor through the bottom divider.
                    .child(kui_ui::div(ui).absolute().left(0.0).right(0.0).bottom(-0.5).h(1.0).bg(p.tab_connected_bg))
                    .child(kense_theme::render_file_icon(ui, "vscode_getting_started_page", 13.0, p, p.ink).relative().left(-1.0))
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Welcome", "欢迎")).text_size(13.0).line_height(24.0).text_color(p.ink).ml(5.0))
                    .child(
                        kui_ui::div(ui).id_u64(eid_wt_close).ml(6.0).size(16.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                            .flex_row().items_center().justify_center()
                            .child(codicon::icon_el(ui, codicon::Codicon.CloseSmall, 16.0, p.ink))
                    )
                    .child(
                        kui_ui::div(ui).absolute().right(-7.0).bottom(-0.5).size(corner).bg(p.tab_connected_bg)
                            .child(
                                kui_ui::div(ui).size_full().bg(p.bg_tab_bar).border_b_1().border_l_1().border_color(tab_border).rounded_bl(corner)
                            )
                    )
            );
        wt_tab = wt_tab.child(wt_actions);
        if st.walkthrough_page.category >= 0 {
            return kui_ui::div(ui).w_full().flex_1().overflow_hidden().flex_col()
                .child(wt_tab).child(walkthrough_view::render_details(ui, st, editor_width));
        }

        var wt_steps = kui_ui::div(ui).w_full().flex_col().gap(16.0);
        let tile_width = min(351.5, column_width);
        // Keep the badge on the device grid without rounding the text column.
        let tile_left = if stacked { inset } else { inset + column_width + track };
        let density = max(1.0, ui.scale_factor);
        let badge_offset = round(tile_left * density) / density - tile_left;
        for wsi in 0..2 {
            if st.walkthrough_progress.hidden[wsi] { continue; }
            let title = walkthrough_view::category_title(st.zh, wsi);
            let seid = kui_ui::eid_index(eid_wt_step, wsi);
            if wsi == 0 {
                wt_steps = wt_steps.child(walkthrough_view::with_progress(ui,
                    kui_ui::div(ui).id_u64(seid).role(kgpui::Role.Button).aria_label(title).w_full().h(ide_state::walkthrough_tile_height_px(true)).p(1.0).rounded(6.0).cursor_pointer().relative().top(-0.75)
                        .bg(p.bg_card).hover_bg(p.bg_hover).active_bg(p.bg_active)
                        .flex_row().items_start().gap(14.0)
                        // The badge meets the tile's inner corner, one logical pixel inside its border.
                        .child(kui_ui::div(ui).size(20.0).flex_none().rounded_tl(5.0).overflow_hidden().relative().left(badge_offset)
                            .child(kui_ui::div(ui).size(20.0).rounded_tl(6.0).rounded_br(6.0).bg(p.action_blue).flex_row().items_center().justify_center()
                                .child(codicon::icon_el(ui, codicon::Codicon.StarFull, 12.0, kui_ui::rgb(0xFFFFFF)))))
                        .child(kui_ui::div(ui).flex_1().min_w(0.0).flex_col().gap(1.0).pt(6.5).relative().top(0.75)
                            .child(kui_ui::text_el(ui, title).text_size(13.0).line_height(22.4).font_semibold().text_color(p.ink))
                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Customize your editor, learn the basics and start coding", "自定义编辑器、了解基础知识并开始编码")).text_size(13.0).line_height(19.6).text_color(p.ink_secondary).truncate()))
                , st, wsi, tile_width));
            } else {
                wt_steps = wt_steps.child(walkthrough_view::with_progress(ui,
                    kui_ui::div(ui).id_u64(seid).role(kgpui::Role.Button).aria_label(title).w_full().h(ide_state::walkthrough_tile_height_px(false)).p(1.0).rounded(6.0).cursor_pointer().relative().top(-0.75)
                        .bg(p.bg_card).hover_bg(p.bg_hover).active_bg(p.bg_active)
                        .flex_row().items_center().gap(14.0)
                        .child(kui_ui::div(ui).size(20.0).flex_row().items_center().justify_center()
                            .child(codicon::icon_el(ui, codicon::Codicon.Lightbulb, 20.0, p.link_blue).relative().left(6.0)))
                        .child(kui_ui::text_el(ui, title).text_size(13.0).line_height(22.4).font_semibold().text_color(p.ink))
                , st, wsi, tile_width));
            }
        }

        var wt_rec = kui_ui::div(ui).mt(0.5).flex_col().gap(0.0)
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Recent", "最近使用")).mb(5.0).text_size(19.5).line_height(24.0).text_color(p.ink));
        if st.recent_folders.len > 0 {
            var rcol = wt_rec;
            let rmax = if st.recent_folders.len > 5 { 5 } else { st.recent_folders.len };
            for ri in rmax {
                let rp = st.recent_folders[ri][..];
                var bname: u8[..64] = "";
                var last_sl: i64 = -1;
                for ci in rp.len { if rp[ci] == '/' && ci + 1 < rp.len { last_sl = ci; } }
                let bn_slice = if last_sl >= 0 { rp[(last_sl + 1)..rp.len] } else { rp };
                let bn_len = if bn_slice.len > 63 { 63 } else { bn_slice.len };
                bname.append(bn_slice[0..bn_len]);
                rcol = rcol.child(
                    kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_wt_rec, ri)).h(26.0).px_pad(8.0).rounded(6.0).cursor_pointer().hover_bg(p.bg_hover)
                        .flex_row().items_center().gap(7.0).overflow_hidden()
                        .child(kui::pro_icon(ui, kui::ProIcon.Folder, 13.0, p.link_blue))
                        .child(kui_ui::text_el(ui, bname[..]).text_size(12.5).font_medium().text_color(p.link_blue).flex_none())
                        .child(kui_ui::text_el(ui, rp).text_size(11.0).text_color(p.ink_faint).truncate())
                );
            }
            wt_rec = rcol;
        } else {
            // Wrap the instruction together so that the link stays a single hit target.
            let gap = if st.zh { 2.0 } else { 4.0 };
            let instruction = kui_ui::div(ui).flex_none().flex_row().gap(gap)
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "open a folder", "打开文件夹")).id_u64(eid_wt_open).cursor_pointer().whitespace_nowrap().flex_none().text_size(13.0).line_height(24.0).text_color(p.link_blue).relative().left(if st.zh { 0.55 } else { 0.5 }))
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, " to start.", " 以开始。")).whitespace_nowrap().flex_none().text_size(13.0).line_height(24.0).text_color(p.ink).relative().left(if st.zh { -1.935 } else { -1.5 }));
            wt_rec = wt_rec.child(
                kui_ui::div(ui).w_full().flex_row().flex_wrap().gap(gap)
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "You have no recent folders, ", "你没有最近使用的文件夹，")).text_size(13.0).line_height(24.0).text_color(p.ink_secondary))
                    .child(instruction)
            );
        }

        let welcome_check = kui_ui::div(ui).size(18.0).rounded(3.0).bg(p.bg_composer_in).border_1().border_color(p.border_strong)
                .flex_row().items_center().justify_center()
                .child(if st.show_welcome_startup {
                    codicon::icon_el(ui, codicon::Codicon.Check, 16.0, p.ink)
                } else { kui_ui::div(ui).hidden() });
        return kui_ui::div(ui).w_full().flex_1().overflow_hidden().flex_col()
            .child(wt_tab)
            .child(
                kui_ui::div(ui).w_full().flex_1().overflow_y_scroll().px_pad(inset).pt(12.0).pb(12.0).flex_col().justify_between().gap(0.0)
                    .child(
                        kui_ui::div(ui).w_full().flex_none().flex_col().gap(0.0)
                            .child(
                                if heading_visible {
                                    kui_ui::div(ui).w_full().h(max(0.0, page_height - 24.0) * 0.25).flex_col().justify_end()
                                        .child(kui_ui::text_el(ui, "KStudio").pt(5.0).text_size(35.1).line_height(42.0).text_color(p.ink))
                                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Editing evolved", "编辑进化"))
                                            .mt(10.92).mb(18.2).text_size(18.2).line_height(25.48).text_color(p.ink_muted))
                                } else { kui_ui::div(ui).hidden() }
                            )
                            .child(
                                columns.w_full()
                                    // Left column: Start + Shortcuts
                                    .child(
                                        kui_ui::div(ui).w(column_width).flex_none().flex_col().gap(0.0)
                                            .child(
                                                kui_ui::div(ui).flex_col().gap(0.0).min_h(156.0).mb(16.0).relative().top(0.5)
                                                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Start", "启动")).mb(5.0).text_size(19.5).line_height(24.0).text_color(p.ink))
                                                    .child(
                                                        kui_ui::div(ui).id_u64(eid_wt_newf).m(2.0).h(28.0).rounded(6.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active)
                                                            .flex_row().items_center().gap(0.0)
                                                            .child(kui_ui::div(ui).w(28.0).h(20.0).flex_row().items_center().justify_start()
                                                                .child(codicon::icon_el(ui, codicon::Codicon.NewFile, 20.0, p.link_blue)))
                                                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "New File...", "新建文件...")).text_size(13.0).line_height(24.0).text_color(p.link_blue))
                                                    )
                                                    .child(
                                                        kui_ui::div(ui).id_u64(eid_open_proj).m(2.0).h(28.0).rounded(6.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active)
                                                            .flex_row().items_center().gap(0.0)
                                                            .child(kui_ui::div(ui).w(28.0).h(20.0).flex_row().items_center().justify_start()
                                                                .child(codicon::icon_el(ui, codicon::Codicon.FolderOpened, 20.0, p.link_blue)))
                                                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Open...", "打开...")).text_size(13.0).line_height(24.0).text_color(p.link_blue))
                                                    )
                                                    .child(
                                                        kui_ui::div(ui).id_u64(eid_wt_clone).m(2.0).h(28.0).rounded(6.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active)
                                                            .flex_row().items_center().gap(0.0)
                                                            .child(kui_ui::div(ui).w(28.0).h(20.0).flex_row().items_center().justify_start()
                                                                .child(codicon::icon_el(ui, codicon::Codicon.SourceControlSmall, 20.0, p.link_blue)))
                                                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Clone Git Repository...", "克隆 Git 仓库...")).text_size(13.0).line_height(24.0).text_color(p.link_blue))
                                                    )
                                            )
                                            .child(wt_rec)
                                            .child(if st.recent_folders.len > 0 {
                                                kui_ui::div(ui).flex_col().gap(6.0)
                                                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Quick Shortcuts", "快捷入口")).text_size(19.5).line_height(25.2).text_color(p.ink))
                                                    .child(
                                                        kui_ui::div(ui).id_u64(eid_go_file).h(28.0).px_pad(8.0).rounded(6.0).cursor_pointer().hover_bg(p.bg_hover)
                                                            .flex_row().items_center().justify_between()
                                                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Go to File", "转到文件")).text_size(12.5).text_color(p.ink_secondary))
                                                            .child(kense_theme::kbd_caps_mac(ui, app_controller::primary_shortcut(st, ide_state::KCMD_QUICK_OPEN)))
                                                    )
                                                    .child(
                                                        kui_ui::div(ui).id_u64(eid_find_files).h(28.0).px_pad(8.0).rounded(6.0).cursor_pointer().hover_bg(p.bg_hover)
                                                            .flex_row().items_center().justify_between()
                                                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Find in Files", "全局搜索")).text_size(12.5).text_color(p.ink_secondary))
                                                            .child(kense_theme::kbd_caps_mac(ui, app_controller::primary_shortcut(st, ide_state::KCMD_FIND_WORKSPACE)))
                                                    )
                                                    .child(
                                                        kui_ui::div(ui).id_u64(eid_tog_term).h(28.0).px_pad(8.0).rounded(6.0).cursor_pointer().hover_bg(p.bg_hover)
                                                            .flex_row().items_center().justify_between()
                                                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Toggle Terminal", "集成终端")).text_size(12.5).text_color(p.ink_secondary))
                                                            .child(kense_theme::kbd_caps_mac(ui, app_controller::primary_shortcut(st, ide_state::KCMD_TOGGLE_TERMINAL)))
                                                    )
                                                    .child(
                                                        kui_ui::div(ui).id_u64(eid_open_set).h(28.0).px_pad(8.0).rounded(6.0).cursor_pointer().hover_bg(p.bg_hover)
                                                            .flex_row().items_center().justify_between()
                                                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Open Settings", "打开设置")).text_size(12.5).text_color(p.ink_secondary))
                                                            .child(kense_theme::kbd_caps_mac(ui, app_controller::primary_shortcut(st, ide_state::KCMD_OPEN_SETTINGS)))
                                                    )
                                            } else { kui_ui::div(ui).hidden() })
                                    )
                                    // Right column: Walkthroughs card with progress bar
                                    .child(
                                        kui_ui::div(ui).w(min(351.5, column_width)).flex_none().flex_col().gap(0.0)
                                            .child(
                                                kui_ui::div(ui).w_full().flex_row().items_center().justify_between().mb(14.0).relative().top(0.5)
                                                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Walkthroughs", "演练")).text_size(19.5).line_height(24.0).text_color(p.ink))
                                                    .child(if st.walkthrough_progress.hidden[0] || st.walkthrough_progress.hidden[1] {
                                                        walkthrough_view::action(ui, kui_ui::eid_hash("welcome-show-all"), kense_theme::tr(st.zh, "Show All", "全部显示"))
                                                    } else { kui_ui::div(ui).hidden() })
                                            )
                                            .child(wt_steps)
                                    )
                            )
                    )
                    .child(
                        kui_ui::div(ui).id_u64(eid_wt_show).cursor_pointer().flex_none().flex_row().items_center().justify_center().gap(17.0)
                            .mt(if page_height < 360.0 || stacked { 12.0 } else { -10.5 })
                            .relative().left(0.5).top(-1.0)
                            .child(welcome_check)
                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Show welcome page on startup", "启动时显示欢迎页")).text_size(13.0).line_height(24.0).text_color(p.ink).relative().left(if st.zh { -0.1 } else { -0.125 }))
                    )
            );
    }

    // Seamless Modern UI Tab Strip (36px, scrollable window + overflow dropdown for >6 tabs!)
    let eid_ext_tab_x = kui_ui::eid_hash("kense-ide-ext-tab-x");
    let eid_tab_ovf   = kui_ui::eid_hash("kense-ide-tab-ovf");
    let eid_tab_ovf_r = kui_ui::eid_hash("kense-ide-tab-ovf-r");
    if ui.was_clicked(eid_ext_tab_x) { st.ext_active_tab = -1; }
    if ui.was_clicked(eid_tab_ovf) { st.tab_overflow_open = !st.tab_overflow_open; }
    let max_vis_tabs: i64 = 7;
    var tab_win_start: i64 = 0;
    if st.open_files.len > max_vis_tabs {
        if st.active_file_idx >= max_vis_tabs {
            tab_win_start = st.active_file_idx - max_vis_tabs + 1;
        }
        if tab_win_start + max_vis_tabs > st.open_files.len {
            tab_win_start = st.open_files.len - max_vis_tabs;
        }
    }
    let tab_win_end: i64 = if tab_win_start + max_vis_tabs < st.open_files.len { tab_win_start + max_vis_tabs } else { st.open_files.len };
    var tabs_left = kui_ui::div(ui).id_u64(eid_tab_surf).relative().flex_1().flex_row().items_end().h_full().pt(4.0).pl(6.0).gap(2.0).overflow_hidden();
    for i in tab_win_start..tab_win_end {
        let f = st.open_files[i];
        let active = !showing_settings_tab && !showing_ext_tab && i == st.active_file_idx;
        let tid = kui_ui::eid_index(eid_tab_base, i);
        let xid = kui_ui::eid_index(eid_tabx_base, i);
        let thot = ui.is_hovered(tid) || ui.is_hovered(xid);
        let x_vis = kense_motion::hover_reveal_opacity(ui, tid, active || thot || f.dirty);
        let is_drag_target = st.drag_tab_idx >= 0 && st.drag_tab_idx != i && thot;
        let tab_ink = if active { p.ink } else { p.ink_muted };
        var tab_el = kui_ui::div(ui)
            .id_u64(tid).h(32.0).px_pad(11.0).rounded(6.0).cursor_pointer()
            .bg(if active { p.bg_editor_card } else { kgpui::transparent_black() })
            .hover_bg(if active { p.bg_editor_card } else { p.bg_hover })
            .active_bg(p.bg_active)
            .flex_row().items_center().gap(7.0)
            .child(kense_theme::render_file_icon(ui, tab_icon_path(st, i, f.name[..]), 13.0, p, tab_ink))
            .child(if f.pinned { kui_ui::text_el(ui, "•").text_size(12.0).font_bold().text_color(p.brand_blue) } else { kui_ui::div(ui).hidden() })
            .child(kui_ui::text_el(ui, f.name[..]).text_size(12.5).font_medium().text_color(tab_ink))
            .child(
                if f.dirty && !thot {
                    kui_ui::div(ui).size(7.0).rounded_full().bg(p.amber)
                } else {
                    kui_ui::div(ui).id_u64(xid).size(16.0).rounded(4.0).hover_bg(p.bg_hover).opacity(x_vis)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.Close, 10.5, p.ink_faint))
                }
            );
        if is_drag_target {
            tab_el = tab_el.border_l_1().border_color(p.brand_blue);
        } else if active {
            tab_el = tab_el.border_t_1().border_l_1().border_r_1().border_color(p.border);
        }
        tabs_left = tabs_left.child(tab_el);
    }
    if showing_settings_tab {
        tabs_left = tabs_left.child(
            kui_ui::div(ui).id_u64(eid_tab_set).h(32.0).px_pad(11.0).rounded(6.0)
                .border_t_1().border_l_1().border_r_1().border_color(p.border).cursor_pointer()
                .bg(p.bg_editor_card).flex_row().items_center().gap(7.0)
                .child(kui::pro_icon(ui, kui::ProIcon.Settings, 13.0, p.brand_blue))
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Settings", "设置")).text_size(12.5).font_medium().text_color(p.ink))
                .child(
                    kui_ui::div(ui).id_u64(eid_tab_set_x).size(16.0).rounded(4.0).hover_bg(p.bg_hover)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.Close, 10.5, p.ink_faint))
                )
        );
    }
    if showing_ext_tab {
        let ext_t = if st.ext_detail_is_gallery && st.ext_detail_gallery_idx >= 0 && st.ext_detail_gallery_idx < st.ext_gallery.len {
            let gi = st.ext_detail_gallery_idx;
            if st.ext_gallery[gi].display_name.len > 0 { st.ext_gallery[gi].display_name[..] } else { st.ext_gallery[gi].id[..] }
        } else if st.ext_active_tab >= 0 && st.ext_active_tab < st.extensions.len {
            st.extensions[st.ext_active_tab].display_name[..]
        } else { "Extension" };
        tabs_left = tabs_left.child(
            kui_ui::div(ui).h(32.0).px_pad(11.0).rounded(6.0)
                .border_t_1().border_l_1().border_r_1().border_color(p.border).cursor_pointer()
                .bg(p.bg_editor_card).flex_row().items_center().gap(7.0)
                .child(kui::pro_icon(ui, kui::ProIcon.Grid, 13.0, p.brand_blue))
                .child(kui_ui::text_el(ui, ext_t).text_size(12.5).font_medium().text_color(p.ink))
                .child(
                    kui_ui::div(ui).id_u64(eid_ext_tab_x).size(16.0).rounded(4.0).hover_bg(p.bg_hover)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.Close, 10.5, p.ink_faint))
                )
        );
    }

    kense_motion::register_warm_tooltip(ui, eid_btn_run, kense_theme::tr(st.zh, "Run Active Configuration (F5)", "运行当前配置 (F5)"), 0);
    kense_motion::register_warm_tooltip(ui, eid_btn_run_dd, kense_theme::tr(st.zh, "Run K Toolchain (check / verify / jit)", "K 工具链运行菜单 (check / verify / jit)"), 0);
    kense_motion::register_warm_tooltip(ui, eid_btn_split, kense_theme::tr(st.zh, "Split Editor Right (⌘\\)", "向右拆分编辑器 (⌘\\)"), 0);
    kense_motion::register_warm_tooltip(ui, eid_btn_more, kense_theme::tr(st.zh, "More Editor Actions...", "更多编辑器操作..."), 0);

    // Decluttered Rust KStudio Editor Tab Bar right actions: [▾ N] [▷ ▾] [Split] [...]
    var ovf_btn = kui_ui::div(ui).hidden();
    if st.open_files.len > max_vis_tabs {
        var ovf_lbl: u8[..16] = "+";
        format(ovf_lbl, st.open_files.len - max_vis_tabs);
        ovf_btn = kui_ui::div(ui).id_u64(eid_tab_ovf).h(22.0).px_pad(6.0).rounded(5.0).cursor_pointer()
            .bg(if st.tab_overflow_open { p.bg_active } else { p.bg_card }).hover_bg(p.bg_hover)
            .border_1().border_color(p.border).flex_row().items_center().gap(3.0)
            .child(kui_ui::text_el(ui, ovf_lbl[..]).text_size(10.5).font_mono().text_color(p.brand_blue))
            .child(kui::pro_icon(ui, kui::ProIcon.ChevronDown, 9.5, p.ink_muted));
    }
    let eid_btn_md_prev   = kui_ui::eid_hash("kense-ide-btn-md-prev");
    let eid_btn_pdf_prev  = kui_ui::eid_hash("kense-ide-btn-pdf-prev");
    let eid_btn_grid      = kui_ui::eid_hash("kense-ide-btn-grid");
    let active_is_md = st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len &&
                       ends_with(st.open_files[st.active_file_idx].name[..], ".md");
    let active_is_pdf = st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len &&
                        (ends_with(st.open_files[st.active_file_idx].name[..], ".pdf") ||
                         ends_with(st.open_files[st.active_file_idx].name[..], ".PDF"));
    if active_is_md && ui.was_clicked(eid_btn_md_prev) {
        if st.webview_active { app_controller::close_webview_panel(st); }
        else { app_controller::open_markdown_preview(st, now_ms); }
    }
    if active_is_pdf && ui.was_clicked(eid_btn_pdf_prev) {
        if st.webview_active { app_controller::close_webview_panel(st); }
        else { app_controller::open_pdf_preview(st, now_ms); }
    }
    if ui.was_clicked(eid_btn_grid) {
        if st.grid_layout == editor_grid::SPLIT_NONE { app_controller::grid_split_right(st, now_ms); }
        else if st.grid_layout == editor_grid::SPLIT_HORIZ { app_controller::grid_split_down(st, now_ms); }
        else if st.grid_layout == editor_grid::SPLIT_VERT { app_controller::grid_split_2x2(st, now_ms); }
        else { app_controller::grid_close_active_group(st); app_controller::grid_close_active_group(st); }
    }
    let tab_bar = kui_ui::div(ui)
        .w_full().h(32.0).flex_none().bg(p.bg_tab_bar).border_b_1().border_color(p.border)
        .pr(8.0).flex_row().items_center().justify_between()
        .child(tabs_left)
        .child(
            kui_ui::div(ui).flex_row().items_center().gap(2.0).flex_none()
                .child(ovf_btn)
                .child(
                    if active_is_md {
                        kui_ui::div(ui).id_u64(eid_btn_md_prev).size(24.0).rounded(5.0).cursor_pointer()
                            .bg(if st.webview_active { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                            .flex_row().items_center().justify_center()
                            .child(kui::pro_icon(ui, kui::ProIcon.Eye, 13.0, if st.webview_active { p.brand_blue } else { p.ink_muted }))
                    } else { kui_ui::div(ui).hidden() }
                )
                .child(
                    if active_is_pdf {
                        kui_ui::div(ui).id_u64(eid_btn_pdf_prev).size(24.0).rounded(5.0).cursor_pointer()
                            .bg(if st.webview_active { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                            .flex_row().items_center().justify_center()
                            .child(kui::pro_icon(ui, kui::ProIcon.Eye, 13.0, if st.webview_active { p.brand_blue } else { p.ink_muted }))
                    } else { kui_ui::div(ui).hidden() }
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_btn_run).size(24.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.Play, 12.0, p.ink_muted))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_btn_run_dd).w(16.0).h(24.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.ChevronDown, 10.0, p.ink_muted))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_btn_split).size(24.0).rounded(5.0).cursor_pointer()
                        .bg(if st.split_editor { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover).active_bg(p.bg_active)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.SidebarRight, 13.5, if st.split_editor { p.brand_blue } else { p.ink_muted }))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_btn_grid).size(24.0).rounded(5.0).cursor_pointer()
                        .bg(if st.grid_layout == editor_grid::SPLIT_GRID_2X2 || st.grid_layout == editor_grid::SPLIT_VERT { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.Grid, 12.5, if st.grid_layout > editor_grid::SPLIT_HORIZ { p.brand_blue } else { p.ink_muted }))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_btn_more).size(24.0).rounded(5.0).cursor_pointer()
                        .hover_bg(p.bg_hover).active_bg(p.bg_active)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.MoreHorizontal, 14.0, p.ink_muted))
                )
        );

    if showing_settings_tab {
        return kui_ui::div(ui).w_full().flex_1().bg(p.bg_editor_card).flex_col().overflow_hidden()
            .child(tab_bar)
            .child(kui_ui::div(ui).w_full().flex_1().overflow_hidden().child(settings_view::render_settings_body(ui, st, now_ms, false)));
    }

    if showing_ext_tab && st.ext_detail_is_gallery && st.ext_detail_gallery_idx >= 0 && st.ext_detail_gallery_idx < st.ext_gallery.len {
        let gidx = st.ext_detail_gallery_idx;
        let it = st.ext_gallery[gidx];
        let eid_g_inst = kui_ui::eid_hash("kense-ext-gtab-inst");
        let eid_et0    = kui_ui::eid_hash("kense-ext-etab-0");
        let eid_et2    = kui_ui::eid_hash("kense-ext-etab-2");
        let already_inst = app_controller::is_ext_id_installed(st, it.id[..]);
        let is_installing = st.ext_installing_id.len > 0 && st.ext_installing_id[..] == it.id[..];

        if !already_inst && !is_installing && ui.was_clicked(eid_g_inst) {
            app_controller::request_openvsx_install(st, gidx, now_ms);
        }
        if ui.was_clicked(eid_et0) { st.ext_editor_tab = 0; }
        if ui.was_clicked(eid_et2) { st.ext_editor_tab = 2; }

        var ver_s: u8[..32] = "v"; ver_s.append(it.version[..]);
        let pub_lbl = if it.publisher_display.len > 0 { it.publisher_display[..] } else { it.publisher[..] };
        var subtitle = kui_ui::div(ui).pt(4.0).flex_row().items_center().gap(12.0)
            .child(kui_ui::text_el(ui, pub_lbl).text_size(13.0).font_medium().text_color(p.ink_secondary));
        if it.install_str.len > 0 {
            subtitle = subtitle
                .child(kui_ui::div(ui).w(1.0).h(12.0).bg(p.border_strong))
                .child(kui_ui::text_el(ui, it.install_str[..]).text_size(12.5).text_color(p.ink_secondary));
        }
        if it.rating_str.len > 0 {
            subtitle = subtitle
                .child(kui_ui::div(ui).w(1.0).h(12.0).bg(p.border_strong))
                .child(kui_ui::text_el(ui, it.rating_str[..]).text_size(12.5).text_color(p.amber));
        }
        subtitle = subtitle
            .child(kui_ui::div(ui).w(1.0).h(12.0).bg(p.border_strong))
            .child(kui_ui::text_el(ui, ver_s[..]).text_size(12.0).font_mono().text_color(p.ink_muted));

        let inst_btn = if already_inst {
            kui_ui::div(ui).h(26.0).px_pad(12.0).rounded(4.0).bg(p.bg_panel).border_1().border_color(p.border_strong)
                .flex_row().items_center().justify_center()
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Installed", "已安装")).text_size(12.0).font_medium().text_color(p.green))
        } else if is_installing {
            kui_ui::div(ui).h(26.0).px_pad(12.0).rounded(4.0).bg(p.bg_active)
                .flex_row().items_center().justify_center()
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Installing...", "正在安装...")).text_size(12.0).font_medium().text_color(p.brand_blue))
        } else {
            kui_ui::div(ui).id_u64(eid_g_inst).h(26.0).px_pad(14.0).rounded(4.0).cursor_pointer()
                .bg(p.brand_blue).hover_bg(p.action_blue_h)
                .flex_row().items_center().justify_center()
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Install from Open VSX", "从 Open VSX 安装")).text_size(12.0).font_medium().text_color(p.white))
        };

        let header_el = kui_ui::div(ui).w_full().flex_none().pt(20.0).pb(14.0).px_pad(24.0).flex_row().items_center().gap(18.0)
            .child(kense_theme::render_extension_icon(ui, it.id[..], 0, 0, 0, 1, 84.0, false, p))
            .child(
                kui_ui::div(ui).flex_1().min_w(0.0).flex_col().gap(3.0)
                    .child(kui_ui::text_el(ui, if it.display_name.len > 0 { it.display_name[..] } else { it.id[..] }).text_size(24.0).font_semibold().text_color(p.ink))
                    .child(subtitle)
                    .child(kui_ui::div(ui).mt(4.0).child(kui_ui::text_el(ui, it.description[..]).text_size(13.0).text_color(p.ink_secondary)))
                    .child(kui_ui::div(ui).mt(10.0).flex_row().items_center().gap(8.0).child(inst_btn))
            );

        let navbar = kui_ui::div(ui).w_full().h(36.0).flex_none().px_pad(24.0).border_b_1().border_color(p.border)
            .flex_row().items_center().gap(20.0)
            .child(
                kui_ui::div(ui).id_u64(eid_et0).h_full().cursor_pointer().flex_row().items_center().relative()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "DETAILS", "详细信息")).text_size(11.5).font_semibold().text_color(if st.ext_editor_tab != 2 { p.ink } else { p.ink_muted }))
                    .child(if st.ext_editor_tab != 2 { kui_ui::div(ui).absolute().left(0.0).right(0.0).bottom(0.0).h(2.0).bg(p.brand_blue) } else { kui_ui::div(ui).hidden() })
            )
            .child(
                kui_ui::div(ui).id_u64(eid_et2).h_full().cursor_pointer().flex_row().items_center().relative()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "CHANGELOG", "更新日志")).text_size(11.5).font_semibold().text_color(if st.ext_editor_tab == 2 { p.ink } else { p.ink_muted }))
                    .child(if st.ext_editor_tab == 2 { kui_ui::div(ui).absolute().left(0.0).right(0.0).bottom(0.0).h(2.0).bg(p.brand_blue) } else { kui_ui::div(ui).hidden() })
            );

        let body_txt = if st.ext_editor_tab == 2 {
            if st.ext_detail_changelog.len > 0 { st.ext_detail_changelog[..] }
            else { kense_theme::tr(st.zh, "No changelog available from Open VSX.", "Open VSX 未提供更新日志。") }
        } else {
            if st.ext_detail_readme.len > 0 { st.ext_detail_readme[..] } else { it.description[..] }
        };

        let tab_body = kui_ui::div(ui).w_full().flex_1().min_h(0.0).flex_row().overflow_hidden()
            .child(
                kui_ui::div(ui).id_u64(kui_ui::eid_hash("kense-ext-tab-body")).flex_1().min_w(0.0).h_full().overflow_y_scroll().p(24.0).flex_col().gap(14.0)
                    .child(kui_ui::text_el(ui, body_txt).text_size(13.0).text_color(p.ink_secondary))
            )
            .child(
                kui_ui::div(ui).w(240.0).flex_none().h_full().border_l_1().border_color(p.border).p(18.0).flex_col().gap(12.0)
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Open VSX Registry", "Open VSX 注册表")).text_size(13.5).font_semibold().text_color(p.ink))
                    .child(kui_ui::div(ui).w_full().px_pad(6.0).py_pad(4.0).rounded(3.0).bg(p.bg_panel).flex_row().justify_between().gap(6.0).child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Identifier", "标识符")).text_size(11.5).text_color(p.ink_muted)).child(kui_ui::text_el(ui, it.id[..]).text_size(11.0).font_mono().text_color(p.ink).truncate()))
                    .child(kui_ui::div(ui).w_full().px_pad(6.0).py_pad(4.0).flex_row().justify_between().gap(6.0).child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Version", "版本")).text_size(11.5).text_color(p.ink_muted)).child(kui_ui::text_el(ui, it.version[..]).text_size(11.0).font_mono().text_color(p.ink)))
                    .child(kui_ui::div(ui).w_full().px_pad(6.0).py_pad(4.0).rounded(3.0).bg(p.bg_panel).flex_row().justify_between().gap(6.0).child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Source", "来源")).text_size(11.5).text_color(p.ink_muted)).child(kui_ui::text_el(ui, "open-vsx.org").text_size(11.0).font_mono().text_color(p.brand_blue)))
            );

        return kui_ui::div(ui).w_full().flex_1().min_h(0.0).flex_col().overflow_hidden().bg(p.bg_editor_card)
            .child(tab_bar)
            .child(header_el)
            .child(navbar)
            .child(tab_body);
    }

    if showing_ext_tab && !st.ext_detail_is_gallery && st.ext_active_tab >= 0 && st.ext_active_tab < st.extensions.len {
        let eidx = st.ext_active_tab;
        let em = st.extensions[eidx];
        let eid_ext_thm  = kui_ui::eid_hash("kense-ext-tab-thm");
        let eid_ext_rst  = kui_ui::eid_hash("kense-ext-tab-rst");
        let eid_ext_act  = kui_ui::eid_hash("kense-ext-tab-act");
        let eid_ext_tog  = kui_ui::eid_hash("kense-ext-tab-tog");
        let eid_ext_un   = kui_ui::eid_hash("kense-ext-tab-uninst");
        let eid_ext_gear = kui_ui::eid_hash("kense-ext-tab-gear");
        let eid_et0      = kui_ui::eid_hash("kense-ext-etab-0");
        let eid_et1      = kui_ui::eid_hash("kense-ext-etab-1");
        let eid_et2      = kui_ui::eid_hash("kense-ext-etab-2");

        if em.installed && em.contrib_themes > 0 && ui.was_clicked(eid_ext_thm) {
            let _ = app_controller::apply_extension_first_theme(st, em.id[..], now_ms);
        }
        if st.active_color_theme.valid && ui.was_clicked(eid_ext_rst) {
            app_controller::reset_default_color_theme(st, now_ms);
        }
        if em.installed && em.has_main_js && ui.was_clicked(eid_ext_act) {
            app_controller::request_ext_activate(st, eidx, now_ms);
        }
        if em.installed && ui.was_clicked(eid_ext_tog) {
            app_controller::toggle_extension_enabled(st, eidx, now_ms);
        }
        if em.installed && !em.is_builtin && ui.was_clicked(eid_ext_un) {
            app_controller::uninstall_extension_idx(st, eidx, now_ms);
        }
        if ui.was_clicked(eid_ext_gear) {
            let gb = ui.bounds_of(eid_ext_gear);
            let gx: f32 = if gb.size.width > 4.0 { gb.origin.x } else { 520.0 };
            let gy: f32 = if gb.size.height > 4.0 { gb.origin.y + gb.size.height + 4.0 } else { 180.0 };
            app_controller::open_context_menu(st, ide_state::CTX_EXT_ITEM, gx, gy, eidx, now_ms);
        }
        if ui.was_clicked(eid_et0) { st.ext_editor_tab = 0; }
        if ui.was_clicked(eid_et1) { st.ext_editor_tab = 1; }
        if ui.was_clicked(eid_et2) { st.ext_editor_tab = 2; }

        var ver_s: u8[..32] = "v"; ver_s.append(em.version[..]);

        // Rust KStudio Extension Editor Header (`extension_editor.rs:269-361`)
        var subtitle = kui_ui::div(ui).pt(4.0).flex_row().items_center().gap(12.0)
            .child(kui_ui::text_el(ui, em.publisher[..]).text_size(13.0).font_medium().text_color(p.ink_secondary));
        if em.install_count.len > 0 {
            subtitle = subtitle
                .child(kui_ui::div(ui).w(1.0).h(12.0).bg(p.border_strong))
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(5.0)
                        .child(kui::pro_svg(ui, "<path d=\"M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path><polyline points=\"7 10 12 15 17 10\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></polyline><line x1=\"12\" y1=\"15\" x2=\"12\" y2=\"3\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"round\"></line>", 13.0, 24.0, p.ink_muted))
                        .child(kui_ui::text_el(ui, em.install_count[..]).text_size(12.5).text_color(p.ink_secondary))
                );
        }
        if em.rating.len > 0 {
            subtitle = subtitle
                .child(kui_ui::div(ui).w(1.0).h(12.0).bg(p.border_strong))
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(4.0)
                        .child(kui::pro_svg(ui, "<path d=\"M12 2l3.09 6.26L22 9.27l-5 4.87 1.18 6.88L12 17.77l-6.18 3.25L7 14.14 2 9.27l6.91-1.01L12 2z\" fill=\"currentColor\"></path>", 13.0, 24.0, p.amber))
                        .child(kui_ui::text_el(ui, em.rating[..]).text_size(12.5).text_color(p.ink_secondary))
                );
        }
        subtitle = subtitle
            .child(kui_ui::div(ui).w(1.0).h(12.0).bg(p.border_strong))
            .child(kui_ui::text_el(ui, ver_s[..]).text_size(12.0).font_mono().text_color(p.ink_muted));

        var action_row = kui_ui::div(ui).mt(10.0).flex_row().items_center().gap(8.0);
        if em.installed && em.contrib_themes > 0 && !em.is_builtin {
            action_row = action_row.child(
                kui_ui::div(ui).id_u64(eid_ext_thm).h(26.0).px_pad(12.0).rounded(4.0).cursor_pointer()
                    .bg(p.brand_blue).hover_bg(p.action_blue_h)
                    .flex_row().items_center().justify_center()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Set Color Theme", "应用颜色主题")).text_size(12.0).font_medium().text_color(p.white))
            );
        }
        if st.active_color_theme.valid {
            action_row = action_row.child(
                kui_ui::div(ui).id_u64(eid_ext_rst).h(26.0).px_pad(10.0).rounded(4.0).cursor_pointer()
                    .bg(p.bg_panel).hover_bg(p.bg_hover).border_1().border_color(p.border_strong)
                    .flex_row().items_center().justify_center()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Reset Default Theme", "恢复默认主题")).text_size(11.5).text_color(p.ink))
            );
        }
        if em.installed && em.has_main_js {
            action_row = action_row.child(
                kui_ui::div(ui).id_u64(eid_ext_act).h(26.0).px_pad(12.0).rounded(4.0).cursor_pointer()
                    .bg(p.brand_blue).hover_bg(p.action_blue_h)
                    .flex_row().items_center().justify_center()
                    .child(kui_ui::text_el(ui, if em.activation_ms >= 0 {
                        kense_theme::tr(st.zh, "Re-Activate Host", "重新激活")
                    } else {
                        kense_theme::tr(st.zh, "Activate Runtime", "激活运行")
                    }).text_size(12.0).font_medium().text_color(p.white))
            );
        }
        action_row = action_row.child(
            kui_ui::div(ui).id_u64(eid_ext_tog).h(26.0).px_pad(12.0).rounded(4.0).cursor_pointer()
                .bg(if !em.enabled { p.brand_blue } else { p.bg_panel }).border_1().border_color(if !em.enabled { p.brand_blue } else { p.border_strong })
                .hover_bg(if !em.enabled { p.action_blue_h } else { p.bg_hover })
                .flex_row().items_center().justify_center()
                .child(kui_ui::text_el(ui, if !em.enabled { kense_theme::tr(st.zh, "Enable", "启用") } else { kense_theme::tr(st.zh, "Disable", "禁用") }).text_size(12.0).font_medium().text_color(if !em.enabled { p.white } else { p.ink }))
        );
        if !em.is_builtin {
            action_row = action_row.child(
                kui_ui::div(ui).id_u64(eid_ext_un).h(26.0).px_pad(12.0).rounded(4.0).cursor_pointer()
                    .bg(p.bg_panel).hover_bg(p.red.with_alpha(0.14)).border_1().border_color(p.border_strong)
                    .flex_row().items_center().justify_center()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Uninstall", "卸载")).text_size(12.0).font_medium().text_color(p.ink))
            );
        }
        action_row = action_row.child(
            kui_ui::div(ui).id_u64(eid_ext_gear).size(26.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                .flex_row().items_center().justify_center()
                .child(kui::pro_icon(ui, kui::ProIcon.Settings, 14.5, p.ink_muted))
        );

        var title_row = kui_ui::div(ui).flex_row().items_center().gap(10.0)
            .child(kui_ui::text_el(ui, em.display_name[..]).text_size(24.0).font_semibold().text_color(p.ink));
        if em.is_builtin {
            title_row = title_row.child(
                kui_ui::div(ui).px_pad(6.0).py_pad(2.0).rounded(4.0).bg(p.bg_panel).border_1().border_color(p.border)
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Built-In", "内置")).text_size(10.5).text_color(p.ink_muted))
            );
        }

        let header_el = kui_ui::div(ui).w_full().flex_none().pt(20.0).pb(14.0).px_pad(24.0).flex_row().items_center().gap(18.0)
            .child(kense_theme::render_extension_icon(ui, em.id[..], em.contrib_lsp, em.contrib_dap, em.contrib_themes, em.contrib_langs, 84.0, !em.enabled, p))
            .child(
                kui_ui::div(ui).flex_1().min_w(0.0).flex_col().gap(3.0)
                    .child(title_row)
                    .child(subtitle)
                    .child(kui_ui::div(ui).mt(4.0).child(kui_ui::text_el(ui, em.description[..]).text_size(13.0).text_color(p.ink_secondary)))
                    .child(action_row)
            );

        // Rust KStudio Extension Navbar (`Details`, `Features`, `Changelog`)
        let navbar = kui_ui::div(ui).w_full().h(36.0).flex_none().px_pad(24.0).border_b_1().border_color(p.border)
            .flex_row().items_center().gap(20.0)
            .child(
                kui_ui::div(ui).id_u64(eid_et0).h_full().cursor_pointer().flex_row().items_center().relative()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "DETAILS", "详细信息")).text_size(11.5).font_semibold().text_color(if st.ext_editor_tab == 0 { p.ink } else { p.ink_muted }))
                    .child(if st.ext_editor_tab == 0 { kui_ui::div(ui).absolute().left(0.0).right(0.0).bottom(0.0).h(2.0).bg(p.brand_blue) } else { kui_ui::div(ui).hidden() })
            )
            .child(
                kui_ui::div(ui).id_u64(eid_et1).h_full().cursor_pointer().flex_row().items_center().relative()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "FEATURES", "功能贡献")).text_size(11.5).font_semibold().text_color(if st.ext_editor_tab == 1 { p.ink } else { p.ink_muted }))
                    .child(if st.ext_editor_tab == 1 { kui_ui::div(ui).absolute().left(0.0).right(0.0).bottom(0.0).h(2.0).bg(p.brand_blue) } else { kui_ui::div(ui).hidden() })
            )
            .child(
                kui_ui::div(ui).id_u64(eid_et2).h_full().cursor_pointer().flex_row().items_center().relative()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "CHANGELOG", "更新日志")).text_size(11.5).font_semibold().text_color(if st.ext_editor_tab == 2 { p.ink } else { p.ink_muted }))
                    .child(if st.ext_editor_tab == 2 { kui_ui::div(ui).absolute().left(0.0).right(0.0).bottom(0.0).h(2.0).bg(p.brand_blue) } else { kui_ui::div(ui).hidden() })
            );

        let src_lbl = if em.is_builtin { kense_theme::tr(st.zh, "Built-in", "内置") } else if em.installed { kense_theme::tr(st.zh, "Local / User", "本地已安装") } else { kense_theme::tr(st.zh, "Marketplace", "扩展市场") };
        let tab_body = if st.ext_editor_tab == 1 {
            var fl_cnt: u8[..12] = ""; format(fl_cnt, em.contrib_langs);
            var flsp_cnt: u8[..12] = ""; format(flsp_cnt, em.contrib_lsp);
            var fdap_cnt: u8[..12] = ""; format(fdap_cnt, em.contrib_dap);
            var fcmd_cnt: u8[..12] = ""; format(fcmd_cnt, em.contrib_cmds);
            var fthm_cnt: u8[..12] = ""; format(fthm_cnt, em.contrib_themes);
            kui_ui::div(ui).id_u64(kui_ui::eid_hash("kense-ext-tab-body")).w_full().flex_1().min_h(0.0).overflow_y_scroll().p(24.0).flex_col().gap(12.0)
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Feature Contributions", "声明式功能贡献清单")).text_size(15.0).font_semibold().text_color(p.ink))
                .child(kui_ui::text_el(ui, if em.contrib_summary.len > 0 { em.contrib_summary[..] } else { em.category[..] }).text_size(12.5).font_mono().text_color(p.brand_blue))
                .child(
                    kui_ui::div(ui).w_full().max_w(520.0).rounded(6.0).border_1().border_color(p.border).overflow_hidden().flex_col()
                        .child(kui_ui::div(ui).w_full().px_pad(12.0).py_pad(8.0).bg(p.bg_panel).flex_row().justify_between().child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Languages / Grammars", "语言与语法")).text_size(12.0).text_color(p.ink_secondary)).child(kui_ui::text_el(ui, fl_cnt[..]).text_size(12.0).font_mono().text_color(p.ink)))
                        .child(kui_ui::div(ui).w_full().px_pad(12.0).py_pad(8.0).flex_row().justify_between().child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "LSP Language Servers", "LSP 语言服务")).text_size(12.0).text_color(p.ink_secondary)).child(kui_ui::text_el(ui, flsp_cnt[..]).text_size(12.0).font_mono().text_color(p.ink)))
                        .child(kui_ui::div(ui).w_full().px_pad(12.0).py_pad(8.0).bg(p.bg_panel).flex_row().justify_between().child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "DAP Debug Adapters", "DAP 调试适配器")).text_size(12.0).text_color(p.ink_secondary)).child(kui_ui::text_el(ui, fdap_cnt[..]).text_size(12.0).font_mono().text_color(p.ink)))
                        .child(kui_ui::div(ui).w_full().px_pad(12.0).py_pad(8.0).flex_row().justify_between().child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Contributed Commands", "注册命令")).text_size(12.0).text_color(p.ink_secondary)).child(kui_ui::text_el(ui, fcmd_cnt[..]).text_size(12.0).font_mono().text_color(p.ink)))
                        .child(kui_ui::div(ui).w_full().px_pad(12.0).py_pad(8.0).bg(p.bg_panel).flex_row().justify_between().child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Color Themes", "主题配色")).text_size(12.0).text_color(p.ink_secondary)).child(kui_ui::text_el(ui, fthm_cnt[..]).text_size(12.0).font_mono().text_color(p.ink)))
                )
        } else if st.ext_editor_tab == 2 {
            kui_ui::div(ui).id_u64(kui_ui::eid_hash("kense-ext-tab-body")).w_full().flex_1().min_h(0.0).overflow_y_scroll().p(24.0).flex_col().gap(10.0)
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Changelog", "更新日志")).text_size(15.0).font_semibold().text_color(p.ink))
                .child(kui_ui::text_el(ui, if em.changelog.len > 0 { em.changelog[..] } else { kense_theme::tr(st.zh, "No changelog available.", "暂无更新日志。") }).text_size(13.0).text_color(p.ink_secondary))
        } else {
            // 2-column Details layout matching Rust `extension_details` + `additional_details`
            kui_ui::div(ui).w_full().flex_1().min_h(0.0).flex_row().overflow_hidden()
                .child(
                    kui_ui::div(ui).id_u64(kui_ui::eid_hash("kense-ext-tab-body")).flex_1().min_w(0.0).h_full().overflow_y_scroll().p(24.0).flex_col().gap(14.0)
                        .child(kui_ui::text_el(ui, if em.readme.len > 0 { em.readme[..] } else { em.description[..] }).text_size(13.5).text_color(p.ink_secondary))
                        .child(
                            kui_ui::div(ui).w_full().p(12.0).rounded(6.0).bg(p.bg_panel).border_1().border_color(p.border).flex_col().gap(4.0)
                                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "CAPABILITIES", "功能概览")).text_size(10.5).font_semibold().text_color(p.ink_muted))
                                .child(kui_ui::text_el(ui, if em.contrib_summary.len > 0 { em.contrib_summary[..] } else { em.category[..] }).text_size(12.0).font_mono().text_color(p.brand_blue))
                        )
                )
                .child(
                    kui_ui::div(ui).w(240.0).flex_none().h_full().border_l_1().border_color(p.border).p(18.0).flex_col().gap(16.0)
                        .child(
                            kui_ui::div(ui).w_full().flex_col().gap(6.0)
                                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Installation", "安装信息")).text_size(13.5).font_semibold().text_color(p.ink))
                                .child(kui_ui::div(ui).w_full().px_pad(6.0).py_pad(4.0).rounded(3.0).bg(p.bg_panel).flex_row().justify_between().gap(6.0).child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Identifier", "标识符")).text_size(11.5).text_color(p.ink_muted)).child(kui_ui::text_el(ui, em.id[..]).text_size(11.0).font_mono().text_color(p.ink).truncate()))
                                .child(kui_ui::div(ui).w_full().px_pad(6.0).py_pad(4.0).flex_row().justify_between().gap(6.0).child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Version", "版本")).text_size(11.5).text_color(p.ink_muted)).child(kui_ui::text_el(ui, em.version[..]).text_size(11.0).font_mono().text_color(p.ink)))
                                .child(kui_ui::div(ui).w_full().px_pad(6.0).py_pad(4.0).rounded(3.0).bg(p.bg_panel).flex_row().justify_between().gap(6.0).child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Source", "来源")).text_size(11.5).text_color(p.ink_muted)).child(kui_ui::text_el(ui, src_lbl).text_size(11.5).text_color(p.ink)))
                        )
                        .child(kui_ui::div(ui).w_full().h(1.0).bg(p.border))
                        .child(
                            kui_ui::div(ui).w_full().flex_col().gap(8.0)
                                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Categories", "分类")).text_size(13.5).font_semibold().text_color(p.ink))
                                .child(
                                    kui_ui::div(ui).flex_row().items_center().gap(6.0)
                                        .child(kui_ui::div(ui).px_pad(7.0).py_pad(2.5).rounded(3.0).border_1().border_color(p.border_strong).child(kui_ui::text_el(ui, em.category[..]).text_size(11.0).text_color(p.ink_secondary)))
                                )
                        )
                )
        };

        return kui_ui::div(ui).w_full().flex_1().bg(p.bg_editor_card).flex_col().overflow_hidden()
            .child(tab_bar)
            .child(header_el)
            .child(navbar)
            .child(tab_body);
    }

    if st.webview_active && !st.webview_is_view {
        return kui_ui::div(ui).w_full().flex_1().bg(p.bg_editor_card).flex_col().overflow_hidden()
            .child(tab_bar)
            .child(render_webview_panel_viewport(ui, st, p));
    }
    if st.merge_editor_mode {
        return kui_ui::div(ui).w_full().flex_1().bg(p.bg_editor_card).flex_col().overflow_hidden()
            .child(tab_bar)
            .child(render_merge_editor_viewport(ui, st, p, now_ms));
    }
    if st.diff_mode {
        return kui_ui::div(ui).w_full().flex_1().bg(p.bg_editor_card).flex_col().overflow_hidden()
            .child(tab_bar)
            .child(render_diff_viewport(ui, st, p, now_ms));
    }
    if st.active_file_binary {
        if st.active_file_is_image {
            load_preview(st);
            if st.preview_pixels.len > 0 {
                let scale = min(1.0, min(max(1.0, editor_width - 48.0) / st.preview_width, max(1.0, editor_height - 104.0) / st.preview_height));
                let info = str(st.preview_width, " × ", st.preview_height, " px");
                return kui_ui::div(ui).w_full().flex_1().bg(p.bg_editor_card).flex_col().overflow_hidden().child(tab_bar)
                    .child(kui_ui::div(ui).w_full().flex_1().flex_col().items_center().justify_center().gap(10.0)
                        .child(kui_ui::raster_el(ui, scale * st.preview_width, scale * st.preview_height, st.preview_width, st.preview_height, st.preview_pixels[..]).id("kstudio-image-preview"))
                        .child(kui_ui::text_el(ui, info).text_size(12.0).text_color(p.ink_secondary)));
            }
        }
        var sz_lbl: u8[..48] = "";
        format(sz_lbl, st.active_file_size);
        sz_lbl.append(" bytes");
        return kui_ui::div(ui).w_full().flex_1().bg(p.bg_editor_card).flex_col().overflow_hidden()
            .child(tab_bar)
            .child(
                kui_ui::div(ui).w_full().flex_1().flex_col().items_center().justify_center().gap(10.0).p(24.0)
                    .child(kui::pro_icon(ui, if st.active_file_is_image { kui::ProIcon.Eye } else { kui::ProIcon.PageDoc }, 32.0, p.brand_blue))
                    .child(kui_ui::text_el(ui, st.open_files[st.active_file_idx].name[..]).text_size(15.0).font_semibold().text_color(p.ink))
                    .child(kui_ui::text_el(ui, if st.active_file_is_image {
                        kense_theme::tr(st.zh, "Image unavailable or exceeds preview limits (16 MiB, 4096 px per side).", "无法解码图片或超出预览限制（16 MiB，单边 4096 像素）。")
                    } else {
                        kense_theme::tr(st.zh, "Binary file detected — opened in safe read-only preview mode.", "检测到二进制文件 — 已以只读安全模式打开。")
                    }).text_size(12.5).text_color(p.ink_secondary))
                    .child(
                        kui_ui::div(ui).px_pad(10.0).py_pad(4.0).rounded(6.0).bg(p.bg_card).border_1().border_color(p.border)
                            .child(kui_ui::text_el(ui, sz_lbl[..]).text_size(11.5).font_mono().text_color(p.ink_muted))
                    )
            );
    }

    // Opening a diff can reallocate the tab list during this frame.
    var rel_copy: u8[..512] = "";
    rel_copy.append(active_rel_path(st));
    let rel_p = rel_copy[..];
    let name_copy = copy(st.open_files[st.active_file_idx].name);
    let fname = name_copy[..];
    let lang_id = app_controller::effective_lang_id(st, st.active_file_idx);
    let font_sz: f32 = st.editor_font_size;
    let line_h: f32 = font_sz + 9.0;

    // Per-Segment Interactive Breadcrumbs bar (24px, aligned with Rust KStudio: path segments + K file icon + symbol!)
    let eid_crumb_file = kui_ui::eid_hash("kense-ed-crumb-file");
    let eid_crumb_sym  = kui_ui::eid_hash("kense-ed-crumb-sym");
    let eid_crumb_pick = kui_ui::eid_hash("kense-ed-crumb-pick");
    let eid_sticky_row = kui_ui::eid_hash("kense-ed-sticky");
    let eid_comp_surf  = kui_ui::eid_hash("kense-ed-comp-surf");
    let eid_comp_row   = kui_ui::eid_hash("kense-ed-comp-row");

    let eid_qd_open    = kui_ui::eid_hash("kense-ed-qd-open");
    let eid_qd_close   = kui_ui::eid_hash("kense-ed-qd-close");

    if ui.was_clicked(eid_crumb_file) {
        if st.crumb_picker_open && st.crumb_picker_mode == 0 { st.crumb_picker_open = false; }
        else { st.crumb_picker_open = true; st.crumb_picker_mode = 0; }
    }
    if ui.was_clicked(eid_crumb_sym) {
        if st.crumb_picker_open && st.crumb_picker_mode == 1 { st.crumb_picker_open = false; }
        else { st.crumb_picker_open = true; st.crumb_picker_mode = 1; }
    }

    if ui.was_clicked(eid_qd_close) { st.quick_diff_peek_line = -1; }
    if ui.was_clicked(eid_qd_open) {
        st.quick_diff_peek_line = -1;
        // Breadcrumbs and breakpoints stay workspace-relative. A diff belongs
        // to the selected repository, which may be a nested directory.
        let selected = app_controller::active_file_rel_path(st);
        if selected.len > 0 && selected.len <= 256 {
            var git_path: u8[..256] = "";
            git_path.append(selected);
            app_controller::open_diff_for_file(st, git_path[..], false, now_ms);
        } else {
            app_controller::show_toast(st, kense_theme::tr(st.zh, "File unavailable in the selected repository", "无法在所选仓库中查看此文件"), now_ms);
        }
    }

    var crumb_bar = kui_ui::div(ui).hidden();
    if st.breadcrumbs_enabled {
        let cur_sym = active_symbol_for_line(st, st.editor_buf.cursor_line);
        var cr = kui_ui::div(ui)
            .w_full().h(24.0).flex_none().px_pad(12.0).bg(p.bg_editor_card).border_b_1().border_color(p.border.with_alpha(0.55))
            .flex_row().items_center().gap(4.0);
        // Split rel_p into clickable folder segments + final filename with semantic file icon
        let eid_crumb_dir = kui_ui::eid_hash("kense-ed-crumb-dir");
        var seg_s: i64 = 0;
        var seg_idx: i64 = 0;
        for ci in rel_p.len {
            if rel_p[ci] == '/' {
                if ci > seg_s {
                    let deid = kui_ui::eid_index(eid_crumb_dir, seg_idx);
                    if ui.was_clicked(deid) {
                        st.crumb_dir_prefix.clear();
                        let plen = if ci > 255 { 255 } else { ci };
                        st.crumb_dir_prefix.append(rel_p[0..plen]);
                        st.crumb_dir_prefix.push('/');
                        st.crumb_picker_open = true;
                        st.crumb_picker_mode = 2;
                    }
                    cr = cr.child(
                        kui_ui::div(ui).id_u64(deid).px_pad(4.0).h(20.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                            .flex_row().items_center()
                            .child(kui_ui::text_el(ui, rel_p[seg_s..ci]).text_size(11.5).text_color(p.ink_muted))
                    ).child(kui::pro_icon(ui, kui::ProIcon.ChevronRight, 10.0, p.ink_faint));
                    seg_idx += 1;
                }
                seg_s = ci + 1;
            }
        }
        let leaf_name = if seg_s < rel_p.len { rel_p[seg_s..rel_p.len] } else { fname };
        cr = cr.child(
            kui_ui::div(ui).id_u64(eid_crumb_file).px_pad(4.0).h(20.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                .flex_row().items_center().gap(5.0)
                .child(kense_theme::render_file_icon(ui, tab_icon_path(st, st.active_file_idx, leaf_name), 12.0, p, p.ink_secondary))
                .child(kui_ui::text_el(ui, leaf_name).text_size(12.0).text_color(p.ink_secondary))
        );
        if cur_sym.len > 0 {
            cr = cr.child(kui::pro_icon(ui, kui::ProIcon.ChevronRight, 10.0, p.ink_faint))
                   .child(
                       kui_ui::div(ui).id_u64(eid_crumb_sym).px_pad(4.0).h(20.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                           .flex_row().items_center().gap(3.0)
                           .child(kui_ui::text_el(ui, cur_sym).text_size(11.5).font_mono().font_medium().text_color(p.brand_blue))
                           .child(kui::pro_icon(ui, kui::ProIcon.ChevronDown, 9.5, p.brand_blue))
                   );
        }
        crumb_bar = cr;
    }

    // Rebuild cached O(1) fold table & stateful multi-line lexer states when dirty
    if st.editor_buf.fold_dirty {
        text_buffer::rebuild_fold_cache(st.editor_buf);
    }
    if app_controller::lex_needs_update(st) {
        app_controller::rebuild_lex_states(st);
    }

    // Main code viewport (pixel-exact click/drag/double/triple-click, Cmd+Click Go-to-Def, zero-width caret, squiggles, sticky scroll)
    let editor_focused = st.active_input == app_controller::INPUT_EDITOR && st.active_editor_pane == 0;
    let caret_on = !st.cursor_blink || st.headless_mode || kense_motion::caret_visible(now_ms);
    let click_x, click_shift, click_alt, click_meta, click_cnt = last_click_info(ui);

    let sb_offset: f32 = if st.ide_sidebar { st.ide_sidebar_w } else { 0.0 };
    let ln_offset: f32 = if st.editor_line_numbers != ide_state::LN_OFF { 40.0 } else { 0.0 };
    let fallback_origin_x: f32 = 44.0 + sb_offset + 6.0 + 14.0 + 5.0 + 3.0 + 5.0 + ln_offset + 14.0 + 5.0;

    var br_line: i64 = -1;
    var br_col: i64 = -1;
    if st.match_brackets { br_line, br_col = text_buffer::find_matching_bracket(st.editor_buf); }
    let tab_sp = app_controller::indent_size(st, st.active_file_idx);
    let minimap_enabled = editor_policy::resolve(app_controller::editing_rule(st, st.active_file_idx).editor_minimap, st.editor_minimap);
    let cell_w = gpu_host::mono_cell_width(font_sz);
    let scroll_x: f32 = if st.editor_word_wrap { 0.0 } else { st.editor_scroll_x };

    let eid_code_vp = kui_ui::eid_hash("kense-ed-code-vp");
    let code_vp_b = ui.bounds_of(eid_code_vp);
    let max_vis_rows: i64 = if code_vp_b.size.height > 44.0 {
        let fit = ((code_vp_b.size.height - 12.0) / (line_h + 1.0)) as! i64;
        visible_pane_rows(fit)
    } else { 36 };

    let eid_vscroll_track = kui_ui::eid_hash("kense-ed-vscroll-track");
    let eid_mm_box = kui_ui::eid_hash("kense-ed-mm-box");
    let vsb_bounds = ui.bounds_of(eid_vscroll_track);
    let mm_bounds = ui.bounds_of(eid_mm_box);
    let total = st.editor_buf.lines.len;
    let blocked = app_controller::has_blocking_overlay(st) || st.resize_target != app_controller::RESIZE_NONE;
    if blocked || total <= max_vis_rows { st.editor_vscroll_drag = false; st.minimap_dragging = false; }
    if blocked { st.editor_mouse_dragging = false; }
    var consumed_drag = false;
    for ev in ui.events {
        let down = ev.kind == kui_ui::UiEventKind.MouseDown && ev.button == 1;
        let up = ev.kind == kui_ui::UiEventKind.MouseUp && ev.button == 1;
        if blocked || (!down && !up && ev.kind != kui_ui::UiEventKind.MouseMove) { continue; }
        if down {
            st.editor_mouse_dragging = false;
            st.editor_vscroll_drag = total > max_vis_rows && inside_track(vsb_bounds, ev.x, ev.y);
            st.minimap_dragging = !st.editor_vscroll_drag && total > max_vis_rows && minimap_enabled && inside_track(mm_bounds, ev.x, ev.y);
        }
        if st.editor_vscroll_drag || st.minimap_dragging {
            let mini = st.minimap_dragging;
            let box = if mini { mm_bounds } else { vsb_bounds };
            let extent: f32 = if mini { min(700.0, min(total * 2.5, floor((box.size.height - 8.0) / 2.5) * 2.5)) } else { box.size.height - 8.0 };
            let thumb: f32 = if mini { max(20.0, max_vis_rows * extent / total) } else { max(34.0, min(extent, max_vis_rows * box.size.height / total)) };
            let travel = extent - thumb;
            if travel > 0.0 && total > max_vis_rows {
                let y = ev.y - box.origin.y - 4.0;
                let limit = total - max_vis_rows;
                if down {
                    let relative = y - travel * st.editor_scroll_line / limit;
                    st.editor_thumb_grab = if relative >= 0.0 && relative <= thumb { relative } else { thumb * 0.5 };
                }
                let frac = max(0.0, min(1.0, (y - st.editor_thumb_grab) / travel));
                st.editor_scroll_line = text_buffer::clamp_scroll_top((frac * limit + 0.5) as! i64, total, max_vis_rows);
                st.editor_last_scroll_ms = now_ms;
            }
        } else if st.editor_mouse_dragging || (down && ev.clicks <= 1 && !ev.meta && !ev.ctrl && !ev.alt) {
            var row = st.editor_scroll_line;
            var seen: i64 = 0;
            while row >= 0 && row < total && seen < max_vis_rows {
                if text_buffer::is_line_hidden_by_fold(st.editor_buf, row) { row += 1; continue; }
                seen += 1;
                let box = ui.bounds_of(kui_ui::eid_index(eid_line_base, row));
                if box.size.width > 10.0 && ev.y >= box.origin.y && ev.y < box.origin.y + box.size.height &&
                    (!down || (ev.x >= box.origin.x && ev.x < box.origin.x + box.size.width)) {
                    if down {
                        app_controller::grid_focus_group(st, 0);
                        st.active_input = app_controller::INPUT_EDITOR;
                        st.editor_mouse_dragging = true;
                    }
                    app_controller::set_editor_cursor_from_click(st, row, ev.x, box.origin.x, font_sz, !down || ev.shift,
                        ev.y, box.origin.y, box.size.width, line_h);
                    if !down && text_buffer::has_non_empty_selection(st.editor_buf) { consumed_drag = true; }
                    break;
                }
                row += 1;
            }
        }
        if up { st.editor_mouse_dragging = false; st.minimap_dragging = false; st.editor_vscroll_drag = false; }
    }
    let has_sel = text_buffer::has_non_empty_selection(st.editor_buf);
    let sel_sl, sel_sc, sel_el, sel_ec = text_buffer::normalized_selection(st.editor_buf);
    let hidden_zone = st.ref_peek_open && text_buffer::is_line_hidden_by_fold(st.editor_buf, st.ref_zone_line);
    let start_li = reference_zone_top(st, 0, st.editor_scroll_line, st.editor_buf.lines.len, max_vis_rows, hidden_zone);
    if code_vp_b.size.height > 44.0 { st.editor_scroll_line = start_li; }

    // Sticky Scroll header: up to 3 enclosing struct/fn scopes above viewport top
    var sticky_bar = kui_ui::div(ui).hidden();
    if st.sticky_scroll && start_li > 0 && st.outline_symbols.len > 0 {
        var sticky_ids: i64[3] = [-1, -1, -1];
        var sticky_n: i64 = 0;
        for oi in st.outline_symbols.len {
            let osym = st.outline_symbols[oi];
            if osym.line >= start_li { break; }
            let fend = text_buffer::find_fold_end(st.editor_buf, osym.line);
            if fend >= start_li {
                if sticky_n < 3 {
                    sticky_ids[sticky_n] = oi;
                    sticky_n += 1;
                } else {
                    sticky_ids[0] = sticky_ids[1];
                    sticky_ids[1] = sticky_ids[2];
                    sticky_ids[2] = oi;
                }
            }
        }
        let cap = profile_catalog::depth(st.sticky_lines);
        let sdepth = ide_state::clamp_sticky_depth(if sticky_n > cap { cap } else { sticky_n });
        if sdepth > 0 {
            var sbox = kui_ui::div(ui).w_full().flex_none().bg(p.bg_panel.with_alpha(0.92))
                .border_b_1().border_color(p.border).flex_col();
            for si in sdepth {
                let sym = st.outline_symbols[sticky_ids[sticky_n - sdepth + si]];
                let se = kui_ui::eid_index(eid_sticky_row, si);
                if ui.was_clicked(se) {
                    st.editor_buf.cursor_line = text_buffer::clamp_line(sym.line, st.editor_buf.lines.len);
                    st.editor_buf.cursor_col = 0;
                    st.editor_scroll_line = text_buffer::clamp_scroll_top(sym.line, st.editor_buf.lines.len, 32);
                    st.active_input = app_controller::INPUT_EDITOR;
                }
                var snum: u8[..12] = "";
                format(snum, sym.line + 1);
                let sl_txt = if sym.line < st.editor_buf.lines.len { st.editor_buf.lines[sym.line].text[..] } else { sym.name[..] };
                sbox = sbox.child(
                    kui_ui::div(ui).id_u64(se).w_full().h(20.0).px_pad(10.0).cursor_pointer().hover_bg(p.bg_hover)
                        .flex_row().items_center().gap(8.0)
                        .child(kui_ui::div(ui).w(44.0).flex_none().flex_row().justify_end().child(kui_ui::text_el(ui, snum[..]).text_size(11.0).font_mono().text_color(p.ink_faint)))
                        .child(kui_ui::text_el(ui, trim(sl_txt)).text_size(11.5).font_mono().font_medium().text_color(p.ink_secondary).truncate())
                );
            }
            sticky_bar = sbox;
        }
    }

    var hovered_diag_ln: i64 = -1;
    var hovered_diag_row_idx: i64 = 0;
    var cursor_drawn_row: i64 = 0;

    // O(1) per-visible-line diagnostic lookup table (computed once per frame instead of O(diags) per row!)
    var vis_diag_sev: i32[128] = [0; 128];
    for di in st.diagnostics.len {
        let d = st.diagnostics[di];
        let d_off = (d.line - 1) - start_li;
        if d_off >= 0 && d_off < 128 {
            if (rel_p.len > 0 && d.file[..] == rel_p) || d.file[..] == fname || ends_with(d.file[..], fname) {
                if d.severity > vis_diag_sev[d_off] { vis_diag_sev[d_off] = d.severity; }
            }
        }
    }

    var code_col = kui_ui::div(ui).id_u64(eid_code_vp)
        .tab_index(if st.tab_focus_mode && !app_controller::has_blocking_overlay(st) { 0 } else { -1 })
        .focus_ring(p.brand_blue).flex_1().h_full().overflow_y_scroll().py_pad(6.0).flex_col().gap(1.0);
    let eid_mc_cur  = kui_ui::eid_hash("kense-ed-mc-cur");
    let eid_mc_inc  = kui_ui::eid_hash("kense-ed-mc-inc");
    let eid_mc_both = kui_ui::eid_hash("kense-ed-mc-both");
    var drawn_rows: i64 = 0;
    var li = start_li;
    while li < st.editor_buf.lines.len && drawn_rows < max_vis_rows {
        if text_buffer::is_line_hidden_by_fold(st.editor_buf, li) {
            li += 1;
            continue;
        }
        // Language-service CodeLens row above symbols returned by documentSymbol.
        // It stays bounded to visible symbols and remains usable when the popup is closed.
        var lens_symbol = -1;
        if st.lsp_state == lsp_protocol::LSP_READY {
            for oi in st.outline_symbols.len {
                if st.outline_symbols[oi].line == li { lens_symbol = oi; break; }
            }
        }
        if lens_symbol >= 0 {
            let lens_eid = kui_ui::eid_index(kui_ui::eid_hash("kense-code-lens"), li);
            if ui.was_clicked(lens_eid) {
                st.editor_buf.cursor_line = li;
                st.editor_buf.cursor_col = 0;
                st.active_input = app_controller::INPUT_EDITOR;
            }
            code_col = code_col.child(
                kui_ui::div(ui).w_full().h(18.0).pl(58.0).flex_row().items_center().gap(8.0)
                    .child(kui_ui::div(ui).id_u64(lens_eid).cursor_pointer().px_pad(4.0).rounded(3.0).hover_bg(p.bg_hover)
                        .child(kui_ui::text_el(ui, str(kense_theme::tr(st.zh, "CodeLens  ", "代码透镜  "), st.outline_symbols[lens_symbol].name[..])).text_size(10.5).text_color(p.brand_blue)))
            );
        }
        // Inline 3-Way Merge Conflict CodeLens bar right above `<<<<<<<`
        if starts_with(text_buffer::line_text(st.editor_buf, li), "<<<<<<<") {
            let e_cur  = kui_ui::eid_index(eid_mc_cur, li);
            let e_inc  = kui_ui::eid_index(eid_mc_inc, li);
            let e_both = kui_ui::eid_index(eid_mc_both, li);
            if ui.was_clicked(e_cur)  { let _ = app_controller::resolve_merge_conflict_at(st, li, 0, now_ms); break; }
            if ui.was_clicked(e_inc)  { let _ = app_controller::resolve_merge_conflict_at(st, li, 1, now_ms); break; }
            if ui.was_clicked(e_both) { let _ = app_controller::resolve_merge_conflict_at(st, li, 2, now_ms); break; }
            code_col = code_col.child(
                kui_ui::div(ui).w_full().h(20.0).pl(58.0).flex_row().items_center().gap(8.0)
                    .bg(p.brand_blue.with_alpha(0.08))
                    .child(kui_ui::div(ui).id_u64(e_cur).cursor_pointer().px_pad(4.0).rounded(3.0).hover_bg(p.bg_hover).child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Accept Current Change", "采用当前更改")).text_size(11.0).text_color(p.brand_blue)))
                    .child(kui_ui::text_el(ui, "|").text_size(10.5).text_color(p.ink_faint))
                    .child(kui_ui::div(ui).id_u64(e_inc).cursor_pointer().px_pad(4.0).rounded(3.0).hover_bg(p.bg_hover).child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Accept Incoming Change", "采用传入更改")).text_size(11.0).text_color(p.green)))
                    .child(kui_ui::text_el(ui, "|").text_size(10.5).text_color(p.ink_faint))
                    .child(kui_ui::div(ui).id_u64(e_both).cursor_pointer().px_pad(4.0).rounded(3.0).hover_bg(p.bg_hover).child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Accept Both Changes", "保留双方更改")).text_size(11.0).text_color(p.amber)))
            );
        }
        let row_eid   = kui_ui::eid_index(eid_line_base, li);
        let bp_eid    = kui_ui::eid_index(eid_bp_gutter, li);
        let fold_eid  = kui_ui::eid_index(eid_fold_base, li);
        let fbdg_eid  = kui_ui::eid_index(eid_fold_badge, li);
        let rb = ui.bounds_of(row_eid);
        let row_origin_x: f32 = if rb.size.width > 10.0 { rb.origin.x } else { fallback_origin_x };

        if ui.was_clicked(bp_eid) {
            app_controller::toggle_breakpoint(st, rel_p, li + 1);
        } else if ui.was_clicked(fold_eid) || ui.was_clicked(fbdg_eid) {
            text_buffer::toggle_fold_at(st.editor_buf, li);
        } else if ui.was_clicked(row_eid) && !consumed_drag {
            app_controller::grid_focus_group(st, 0);
            st.comp_open = false;
            st.crumb_picker_open = false;
            if click_meta && click_x >= 0.0 {
                app_controller::set_editor_cursor_from_click(st, li, click_x, row_origin_x, font_sz, false);
                if app_controller::follow_editor_link(st, now_ms) { break; }
                let _ = app_controller::goto_definition_at_cursor(st, now_ms);
            } else if click_cnt >= 3 {
                text_buffer::select_line_at(st.editor_buf, li);
            } else if click_cnt == 2 || ui.double_clicked_eid == row_eid {
                let c_col = if click_x >= 0.0 {
                    gpu_host::byte_col_from_pixel_x(font_sz, text_buffer::line_text(st.editor_buf, li), (click_x - row_origin_x) + scroll_x)
                } else { 0 };
                text_buffer::select_word_at(st.editor_buf, li, c_col);
            } else if click_alt && click_x >= 0.0 {
                let c_col = gpu_host::byte_col_from_pixel_x(font_sz, text_buffer::line_text(st.editor_buf, li), (click_x - row_origin_x) + scroll_x);
                text_buffer::add_extra_cursor(st.editor_buf, li, c_col);
            } else if click_x >= 0.0 {
                app_controller::set_editor_cursor_from_click(st, li, click_x, row_origin_x, font_sz, click_shift, ui.mouse_pos.y, rb.origin.y, rb.size.width, line_h);
            } else {
                st.editor_buf.cursor_line = li;
                st.editor_buf.cursor_col = text_buffer::line_text(st.editor_buf, li).len;
                text_buffer::clear_selection(st.editor_buf);
            }
        }

        let is_cur = li == st.editor_buf.cursor_line;
        if is_cur { cursor_drawn_row = drawn_rows; }
        let has_bp = app_controller::has_breakpoint_at(st, rel_p, li + 1);
        let dsev   = if li >= start_li && (li - start_li) < 128 { vis_diag_sev[li - start_li] } else { line_has_diag(st, rel_p, fname, li + 1) };
        if st.hover_enabled && dsev > 0 && ui.is_hovered(row_eid) {
            hovered_diag_ln = li + 1;
            hovered_diag_row_idx = drawn_rows;
        }
        if st.hover_enabled && ui.is_hovered(row_eid) && !st.editor_mouse_dragging && ui.mouse_pos.x >= row_origin_x {
            let hcol = gpu_host::byte_col_from_pixel_x(font_sz, text_buffer::line_text(st.editor_buf, li), (ui.mouse_pos.x - row_origin_x) + scroll_x);
            if st.hover_dwell_line != li || st.hover_dwell_col != hcol {
                st.hover_dwell_line = li;
                st.hover_dwell_col = hcol;
                st.hover_dwell_since_ms = now_ms;
                st.hover_dwell_sent = false;
                if st.lsp_hover_open && st.lsp_hover_line != li {
                    st.lsp_hover_open = false;
                }
            } else if !st.hover_dwell_sent && st.hover_dwell_since_ms > 0 && (now_ms - st.hover_dwell_since_ms) >= st.hover_delay_ms {
                st.hover_dwell_sent = true;
                app_controller::request_lsp_hover_at(st, li, hcol);
            }
        }
        let is_hit = line_is_find_match(st, li);
        let gmark: u8 = if st.git_marks && li < st.editor_gutter_marks.len { st.editor_gutter_marks[li] } else { 0 };
        let fold_end = text_buffer::find_fold_end(st.editor_buf, li);
        let can_fold = fold_end > li;
        let is_folded = can_fold && text_buffer::is_fold_collapsed(st.editor_buf, li);

        var num_buf: u8[..12] = "";
        if st.editor_line_numbers == ide_state::LN_ON {
            format(num_buf, li + 1);
        } else if st.editor_line_numbers == ide_state::LN_RELATIVE {
            if is_cur { format(num_buf, li + 1); }
            else {
                let d = if li > st.editor_buf.cursor_line { li - st.editor_buf.cursor_line } else { st.editor_buf.cursor_line - li };
                format(num_buf, d);
            }
        }

        let is_dbg_stop = st.dap_state == debug_state::DBG_PAUSED && st.dap_stopped_line > 0 && (li + 1) == st.dap_stopped_line;
        let txt = text_buffer::line_text(st.editor_buf, li);
        let row_bg = if is_dbg_stop {
            p.amber.with_alpha(if p.is_dark { 0.28 } else { 0.30 })
        } else if is_hit {
            p.amber.with_alpha(if p.is_dark { 0.22 } else { 0.24 })
        } else if st.line_highlight && is_cur && editor_focused {
            p.bg_card
        } else {
            kgpui::transparent_black()
        };

        let git_stripe_col = if gmark == 1 { p.green }
                             else if gmark == 2 { p.action_blue }
                             else if gmark == 3 { p.red }
                             else { kgpui::transparent_black() };
        let git_eid = kui_ui::eid_index(eid_git_gutter, li);
        if gmark > 0 && ui.was_clicked(git_eid) {
            st.quick_diff_peek_line = if st.quick_diff_peek_line == li { -1 } else { li };
        }

        var row_el = kui_ui::div(ui)
            .w_full().min_h(line_h).px_pad(6.0).bg(row_bg)
            .flex_row().items_center().gap(5.0)
            .child(
                kui_ui::div(ui).id_u64(bp_eid).w(14.0).h(line_h).flex_none().cursor_pointer()
                    .flex_row().items_center().justify_center()
                    .child(
                        if is_dbg_stop {
                            kui::pro_icon(ui, kui::ProIcon.ArrowRight, 11.5, p.amber)
                        } else if has_bp {
                            kui_ui::div(ui).size(7.0).rounded_full().bg(p.red)
                        } else if dsev == 2 {
                            kui::pro_icon(ui, kui::ProIcon.Sparkles, 11.0, p.amber)
                        } else if dsev == 1 {
                            kui_ui::div(ui).size(5.5).rounded_full().bg(p.amber.with_alpha(0.85))
                        } else {
                            kui_ui::div(ui).hidden()
                        }
                    )
            )
            .child(kui_ui::div(ui).id_u64(git_eid).w(3.5).h(line_h - 4.0).rounded(1.5).flex_none().cursor_pointer().bg(git_stripe_col));

        if st.editor_line_numbers != ide_state::LN_OFF {
            row_el = row_el.child(
                kui_ui::div(ui).w(34.0).flex_none().flex_row().justify_end()
                    .child(kui_ui::text_el(ui, num_buf[..]).text_size(12.0).font_mono().text_color(if is_cur { p.ink } else { p.ink_faint }))
            );
        }
        let fold_rot = kui::pro_phase(ui, kui_ui::eid_child(fold_eid, "fr"), !is_folded, 0.18, 0.18);
        row_el = row_el.child(
            if can_fold && (st.fold_controls || is_folded) {
                kui_ui::div(ui).id_u64(fold_eid).w(14.0).h(line_h).flex_none().cursor_pointer().rounded(3.0).hover_bg(p.bg_hover)
                    .flex_row().items_center().justify_center()
                    .child(kui::glyph_chevron_rotated(ui, 10.5, if is_folded { p.brand_blue } else { p.ink_faint }, -1.5708 * (1.0 - fold_rot)))
            } else {
                kui_ui::div(ui).w(14.0).h(line_h).flex_none()
            }
        );

        // Code cell with relative overlays: omit per-line clip at scroll_x==0 so all visible lines batch into 1 Metal draw call!
        var code_line_box = kui_ui::div(ui).id_u64(row_eid).flex_1().min_h(line_h).relative().pr(8.0).cursor_text()
            .flex_row().items_center().gap(6.0);
        if scroll_x > 0.5 && !st.editor_word_wrap { code_line_box = code_line_box.overflow_hidden(); }

        // Vertical indent guides (1px subtle guides per tab_size spaces)
        var lead_sp: i64 = 0;
        while st.indent_guides && lead_sp < txt.len && txt[lead_sp] == ' ' && lead_sp < 32 { lead_sp += 1; }
        var gi: i64 = tab_sp;
        while gi <= lead_sp {
            let gx: f32 = gi * cell_w - scroll_x;
            if gx >= 0.0 {
                code_line_box = code_line_box.child(
                    kui_ui::div(ui).absolute().left(gx).top(0.0).bottom(0.0).w(1.0).bg(p.border.with_alpha(0.55))
                );
            }
            gi += tab_sp;
        }

        if st.linked_names.active && st.linked_names.pane == 0 && app_controller::linked_current(st) {
            let peer = if st.linked_names.closing { st.linked_names.a_line } else { st.linked_names.b_line };
            let col = if st.linked_names.closing { st.linked_names.a_col } else { st.linked_names.b_col };
            let end = col + st.linked_names.width;
            if li == peer && col >= 0 && end <= txt.len {
                let x0 = max(0.0, gpu_host::measure_mono_width(font_sz, txt[0..col]) - scroll_x);
                let x1 = gpu_host::measure_mono_width(font_sz, txt[0..end]) - scroll_x;
                if x1 > x0 {
                    code_line_box = code_line_box.child(
                        kui_ui::div(ui).id_u64(kui_ui::eid_hash("kense-linked-peer")).absolute().left(x0)
                            .top(1.0).bottom(1.0).w(x1 - x0).rounded(2.0).bg(p.brand_blue.with_alpha(0.18))
                    );
                }
            }
        }
        // Exact character-range selection rectangle [sel_x0..sel_x1]
        if has_sel && li >= sel_sl && li <= sel_el {
            let c0: i64 = if li == sel_sl { text_buffer::clamp_col(sel_sc, txt.len) } else { 0 };
            let c1: i64 = if li == sel_el { text_buffer::clamp_col(sel_ec, txt.len) } else { txt.len };
            let sx0 = gpu_host::measure_mono_width(font_sz, txt[0..c0]) - scroll_x;
            let sx1 = gpu_host::measure_mono_width(font_sz, txt[0..c1]) - scroll_x;
            let sw: f32 = if sx1 > sx0 { sx1 - sx0 } else if li < sel_el { cell_w } else { 0.0 };
            if sw > 0.5 {
                code_line_box = code_line_box.child(
                    kui_ui::div(ui).absolute().left(if sx0 < 0.0 { 0.0 } else { sx0 }).top(1.0).bottom(1.0).w(sw).rounded(2.0)
                        .bg(p.brand_blue.with_alpha(if p.is_dark { 0.30 } else { 0.22 }))
                );
            }
        }

        // Column-accurate Find match amber highlight spans (active match bright amber, others soft amber)
        if st.find_open && st.find_query.len > 0 && st.find_matches.len > 0 {
            for fm in st.find_matches.len {
                if st.find_matches[fm] != li { continue; }
                let mc0 = if fm < st.find_match_c0.len { text_buffer::clamp_col(st.find_match_c0[fm], txt.len) } else { 0 };
                let mc1 = if fm < st.find_match_c1.len { text_buffer::clamp_col(st.find_match_c1[fm], txt.len) } else { txt.len };
                if mc1 > mc0 {
                    let fx0 = gpu_host::measure_mono_width(font_sz, txt[0..mc0]) - scroll_x;
                    let fx1 = gpu_host::measure_mono_width(font_sz, txt[0..mc1]) - scroll_x;
                    let fw: f32 = fx1 - fx0;
                    if fw > 0.5 && fx1 > 0.0 {
                        let is_cur_fm = fm == st.find_cur_idx;
                        var fbox = kui_ui::div(ui).absolute().left(if fx0 < 0.0 { 0.0 } else { fx0 }).top(1.0).bottom(1.0).w(fw).rounded(2.5)
                            .bg(p.amber.with_alpha(if is_cur_fm { 0.44 } else { 0.22 }));
                        if is_cur_fm { fbox = fbox.border_1().border_color(p.amber); }
                        code_line_box = code_line_box.child(fbox);
                    }
                }
            }
        }

        // Exact single-character matching bracket highlight box
        if br_line == li && br_col >= 0 && br_col < txt.len {
            let bx = gpu_host::measure_mono_width(font_sz, txt[0..br_col]) - scroll_x;
            if bx >= 0.0 {
                code_line_box = code_line_box.child(
                    kui_ui::div(ui).absolute().left(bx).top(1.0).bottom(1.0).w(cell_w + 1.0).rounded(2.0)
                        .bg(p.brand_blue.with_alpha(0.18)).border_1().border_color(p.brand_blue.with_alpha(0.55))
                );
            }
        }

        // Color picker swatch and bounded preview for a cursor-hit hex color.
        var line_color = color_detector::ColorValue { .. };
        // The visual cursor can briefly retain a column from the previous
        // longer line while a document reload is being painted. Clamp before
        // entering the color detector so its bounded contract remains valid.
        let color_cursor = text_buffer::clamp_col(st.editor_buf.cursor_col, txt.len);
        let has_line_color = st.color_swatches && li == st.editor_buf.cursor_line && color_detector::find_at(txt, color_cursor, line_color);
        if has_line_color {
            let color_eid = kui_ui::eid_index(kui_ui::eid_hash("kense-color-swatch"), li);
            if ui.was_clicked(color_eid) { st.color_picker_open = !st.color_picker_open; }
            let packed = ((line_color.r as! u32) << 16) | ((line_color.g as! u32) << 8) | (line_color.b as! u32);
            code_line_box = code_line_box.child(
                kui_ui::div(ui).id_u64(color_eid).absolute().right(10.0).top(3.0).size(13.0).rounded(3.0).cursor_pointer()
                    .bg(kui_ui::rgb(packed)).border_1().border_color(p.ink_faint)
            );
            if st.color_picker_open {
                var preview = kui_ui::div(ui).absolute().right(28.0).top(-25.0).z_index(54).px_pad(8.0).h(24.0).rounded(5.0)
                    .bg(p.bg_card).border_1().border_color(p.border_strong).shadow_lg().flex_row().items_center().gap(6.0)
                    .child(kui_ui::text_el(ui, txt[line_color.start..line_color.end]).font_mono().text_size(11.0).text_color(p.ink));
                preview = preview.child(kui_ui::div(ui).size(12.0).rounded(2.0).bg(kui_ui::rgb(packed)));
                code_line_box = code_line_box.child(preview);
            }
        }
        // Actual syntax-highlighted code text with stateful multi-line lexer + rainbow bracket depth
        let lstate: i32 = if li < st.line_lex_states.len { st.line_lex_states[li] } else { syntax_lexer::LEX_NORMAL };
        let lbdepth: i32 = if li < st.line_bracket_depths.len { st.line_bracket_depths[li] } else { 0 };
        var text_holder = kui_ui::div(ui).flex_row().items_center()
            .child(render_semantic_line(ui, st, txt, li, lang_id, lstate, font_sz, p, st.editor_word_wrap, lbdepth));
        if st.inline_suggest && st.inline_completion_visible && li == st.editor_buf.cursor_line && !st.editor_word_wrap {
            let ghost_col = text_buffer::clamp_col(st.editor_buf.cursor_col, txt.len);
            let ghost_x = gpu_host::measure_mono_width(font_sz, txt[0..ghost_col]) - scroll_x;
            if ghost_x >= -100.0 {
                code_line_box = code_line_box.child(
                    kui_ui::text_el(ui, st.inline_completion_text[..]).absolute().left(ghost_x).top(0.0)
                        .text_size(font_sz).font_mono().text_color(p.ink_faint.with_alpha(0.55)).whitespace_nowrap()
                );
            }
        }
        if scroll_x > 0.5 && !st.editor_word_wrap {
            text_holder = text_holder.ml(-scroll_x);
        }
        code_line_box = code_line_box.child(text_holder);

        if inline_progress && li == st.editor_buf.cursor_line {
            let msg = kense_theme::tr(st.zh, "Language service…  Esc to cancel", "语言服务处理中…  Esc 取消");
            code_line_box = code_line_box.child(
                kui_ui::div(ui).id_u64(kui_ui::eid_hash("kense-inline-progress")).h(16.0).px_pad(4.0)
                    .role(kgpui::Role.Group).aria_label(msg).flex_row().items_center()
                    .child(kui_ui::text_el(ui, msg).text_size(10.0).text_color(p.ink_faint))
            );
        }

        // Inline LSP Inlay Hints (type / parameter pills) for this line
        if st.lsp_inlay_enabled && st.lsp_inlay_hints.len > 0 {
            for hi in st.lsp_inlay_hints.len {
                if st.lsp_inlay_hints[hi].line == li {
                    let hint = st.lsp_inlay_hints[hi];
                    var description: u8[..192] = "";
                    description.append(if st.zh { "行 " } else { "Line " });
                    format(description, lsp_protocol::hint_coordinate(hint.line));
                    description.append(if st.zh { "，UTF-16 列 " } else { ", UTF-16 column " });
                    format(description, lsp_protocol::hint_coordinate(hint.col_u16));
                    if hint.kind == 1 { description.append(if st.zh { "，类型 " } else { ", type " }); }
                    else if hint.kind == 2 { description.append(if st.zh { "，参数 " } else { ", parameter " }); }
                    else { description.append(if st.zh { "，提示 " } else { ", hint " }); }
                    description.append(hint.label[..]);
                    code_line_box = code_line_box.child(
                        kui_ui::div(ui).h(16.0).px_pad(4.0).rounded(3.0).bg(p.bg_panel).border_1().border_color(p.border)
                            .role(kgpui::Role.Group).aria_label(description[..]).flex_row().items_center()
                            .child(kui_ui::text_el(ui, st.lsp_inlay_hints[hi].label[..]).text_size(10.0).font_mono().text_color(p.ink_faint))
                    );
                }
            }
        }

        // Inline Extension Decorations (M1 GitLens current-line Blame / status annotations!)
        if st.ext_decorations.len > 0 && st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len {
            let afp = st.open_files[st.active_file_idx].full_path[..];
            for di in st.ext_decorations.len {
                if st.ext_decorations[di].line == li &&
                   (st.ext_decorations[di].path[..] == afp || ends_with(afp, st.ext_decorations[di].path[..])) {
                    code_line_box = code_line_box.child(
                        kui_ui::div(ui).pl(14.0).flex_row().items_center()
                            .child(kui_ui::text_el(ui, st.ext_decorations[di].text[..]).text_size(11.0).font_mono().text_color(p.ink_faint))
                    );
                    break;
                }
            }
        }

        // M4 Inline Testing Gutter indicator (Run / Pass / Fail badge on discovered test lines!)
        if st.test_items.len > 0 && st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len {
            let afp_t = st.open_files[st.active_file_idx].full_path[..];
            for ti in st.test_items.len {
                if st.test_items[ti].line == li + 1 && st.test_items[ti].file_path[..] == afp_t {
                    let t_st = st.test_items[ti].status;
                    let t_col = if t_st == testing_state::TEST_PASSED { p.green }
                                else if t_st == testing_state::TEST_FAILED { p.red }
                                else { p.brand_blue };
                    let t_eid = kui_ui::eid_index(kui_ui::eid_hash("kense-ed-test-run"), ti);
                    if ui.was_clicked(t_eid) && !st.test_running {
                        app_controller::run_workspace_tests(st, ti as! i32, now_ms);
                    }
                    code_line_box = code_line_box.child(
                        kui_ui::div(ui).id_u64(t_eid).h(16.0).px_pad(5.0).rounded(4.0).cursor_pointer()
                            .bg(t_col.with_alpha(0.14)).hover_bg(t_col.with_alpha(0.24)).flex_row().items_center()
                            .child(kui_ui::text_el(ui, if t_st == testing_state::TEST_PASSED { "✓ Pass" } else if t_st == testing_state::TEST_FAILED { "✕ Fail" } else { "▶ Run" }).text_size(9.5).font_semibold().text_color(t_col))
                    );
                    break;
                }
            }
        }

        // Inline Live DAP Variable Values on the paused execution line
        if is_dbg_stop && st.dap_vars.len > 0 {
            var inline_v: u8[..128] = "";
            let vmax = if st.dap_vars.len > 3 { 3 } else { st.dap_vars.len };
            for vi in vmax {
                if inline_v.len > 0 { inline_v.append(", "); }
                let nm = st.dap_vars[vi].name[..];
                let vl = st.dap_vars[vi].value[..];
                if inline_v.len + nm.len + vl.len + 4 < 128 {
                    inline_v.append(nm);
                    inline_v.append("=");
                    inline_v.append(vl);
                }
            }
            if inline_v.len > 0 {
                code_line_box = code_line_box.child(
                    kui_ui::div(ui).h(16.0).px_pad(6.0).rounded(4.0).bg(p.amber.with_alpha(0.18))
                        .flex_row().items_center()
                        .child(kui_ui::text_el(ui, inline_v[..]).text_size(10.5).font_mono().text_color(p.amber))
                );
            }
        }

        // Diagnostic red/amber underline bar (uses exact LSP column span when available!)
        var drew_lsp_diag = false;
        for di in st.lsp_diags.len {
            if st.lsp_diags[di].line == li {
                let sc_b = lsp_protocol::utf16_col_to_utf8(txt, st.lsp_diags[di].col_u16);
                let ec_raw = if st.lsp_diags[di].end_line == li { lsp_protocol::utf16_col_to_utf8(txt, st.lsp_diags[di].end_u16) } else { txt.len };
                let ec_b = if ec_raw > sc_b { ec_raw } else if sc_b < txt.len { sc_b + 1 } else { txt.len };
                let ux0 = gpu_host::measure_mono_width(font_sz, txt[0..sc_b]) - scroll_x;
                let uw = max(cell_w, gpu_host::measure_mono_width(font_sz, txt[sc_b..ec_b]));
                let ucol = if st.lsp_diags[di].severity == 1 { p.red } else { p.amber };
                code_line_box = code_line_box.child(
                    kui_ui::div(ui).absolute().left(if ux0 < 0.0 { 0.0 } else { ux0 }).bottom(1.0).w(uw).h(2.0).rounded(1.0).bg(ucol.with_alpha(0.90))
                );
                drew_lsp_diag = true;
            }
        }
        if !drew_lsp_diag && dsev > 0 && txt.len > 0 {
            let ux0 = gpu_host::measure_mono_width(font_sz, txt[0..lead_sp]) - scroll_x;
            let uw = gpu_host::measure_mono_width(font_sz, txt[lead_sp..txt.len]);
            if uw > 2.0 {
                let ucol = if dsev >= 2 { p.red } else { p.amber };
                code_line_box = code_line_box.child(
                    kui_ui::div(ui).absolute().left(if ux0 < 0.0 { 0.0 } else { ux0 }).bottom(1.0).w(uw).h(2.0).rounded(1.0).bg(ucol.with_alpha(0.85))
                );
            }
        }

        // Zero-width overlay caret + Inline CJK IME Pre-Edit Composition Underline + IME anchor
        if is_cur && editor_focused {
            let ccol = text_buffer::clamp_col(st.editor_buf.cursor_col, txt.len);
            let cx = gpu_host::measure_mono_width(font_sz, txt[0..ccol]) - scroll_x;
            let ime_txt = platform_adapter::ime_preedit_text();
            if ime_txt.len > 0 && cx >= -1.0 {
                let ime_w = max(cell_w, gpu_host::measure_mono_width(font_sz, ime_txt) + 4.0);
                code_line_box = code_line_box.child(
                    kui_ui::div(ui).absolute().left(if cx < 0.0 { 0.0 } else { cx }).top(0.0).bottom(0.0).w(ime_w)
                        .bg(p.bg_card).border_b_1().border_color(p.brand_blue).px_pad(2.0)
                        .flex_row().items_center()
                        .child(kui_ui::text_el(ui, ime_txt).text_size(font_sz).font_mono().text_color(p.brand_blue).whitespace_nowrap())
                );
            } else if cx >= -1.0 {
                code_line_box = code_line_box.child(
                    kui_ui::div(ui).absolute().left(if cx < 0.0 { 0.0 } else { cx }).top(2.0).bottom(2.0).w(2.0).rounded(1.0).bg(p.brand_blue.with_alpha(if caret_on { 1.0 } else { 0.65 }))
                );
            }
            if !st.headless_mode && rb.size.width > 10.0 {
                let nx = (rb.origin.x + cx) as! i32;
                let ny = rb.origin.y as! i32;
                let nh = line_h as! i32;
                if nx != st.ime_caret_x || ny != st.ime_caret_y || nh != st.ime_caret_h {
                    st.ime_caret_x = nx;
                    st.ime_caret_y = ny;
                    st.ime_caret_h = nh;
                    st.ime_caret_dirty = true;
                }
            }
        }
        // Secondary multi-cursors (Cmd+D / Alt+Click)
        if editor_focused && st.editor_buf.extra_cursor_len > 0 {
            for eci in st.editor_buf.extra_cursor_len {
                let ec = st.editor_buf.extra_cursors[eci];
                if ec.line == li {
                    if ec.has_sel && ec.anchor_line == li && ec.col > ec.anchor_col {
                        let ex0 = gpu_host::measure_mono_width(font_sz, txt[0..text_buffer::clamp_col(ec.anchor_col, txt.len)]) - scroll_x;
                        let ex1 = gpu_host::measure_mono_width(font_sz, txt[0..text_buffer::clamp_col(ec.col, txt.len)]) - scroll_x;
                        if ex1 > ex0 {
                            code_line_box = code_line_box.child(
                                kui_ui::div(ui).absolute().left(ex0).top(1.0).bottom(1.0).w(ex1 - ex0).rounded(2.0).bg(p.brand_blue.with_alpha(0.24))
                            );
                        }
                    }
                    if caret_on {
                        let ecx = gpu_host::measure_mono_width(font_sz, txt[0..text_buffer::clamp_col(ec.col, txt.len)]) - scroll_x;
                        if ecx >= 0.0 {
                            code_line_box = code_line_box.child(
                                kui_ui::div(ui).absolute().left(ecx).top(2.0).bottom(2.0).w(2.0).rounded(1.0).bg(p.brand_blue.with_alpha(0.85))
                            );
                        }
                    }
                }
            }
        }

        if is_folded {
            var fold_lbl: u8[..24] = "... ";
            format(fold_lbl, fold_end - li);
            fold_lbl.append(" lines");
            code_line_box = code_line_box.child(
                kui_ui::div(ui).id_u64(fbdg_eid).h(16.0).px_pad(5.0).rounded(4.0).cursor_pointer()
                    .bg(p.brand_blue.with_alpha(0.16)).flex_row().items_center()
                    .child(kui_ui::text_el(ui, fold_lbl[..]).text_size(10.0).font_mono().text_color(p.brand_blue))
            );
        }
        row_el = row_el.child(code_line_box);
        code_col = code_col.child(row_el);
        if st.ref_peek_open && ide_state::zone_at(li, st.ref_zone_line, 0, st.ref_zone_pane, hidden_zone) {
            let rows = ide_state::zone_rows(max_vis_rows);
            if rows > 0 {
                code_col = code_col.child(reference_zone(ui, st, p, rows * (line_h + 1.0) - 1.0));
                drawn_rows += rows;
            }
        }
        // Inline Quick Diff Peek Widget when user clicks a Git quick-diff gutter stripe!
        if st.quick_diff_peek_line == li {
            code_col = code_col.child(
                kui_ui::div(ui).w_full().mt(2.0).mb(2.0).px_pad(12.0).py_pad(6.0)
                    .bg(p.bg_panel).border_t_1().border_b_1().border_color(p.brand_blue.with_alpha(0.55))
                    .flex_row().items_center().justify_between().gap(8.0)
                    .child(
                        kui_ui::div(ui).flex_row().items_center().gap(8.0).flex_1().overflow_hidden()
                            .child(kui::pro_icon(ui, kui::ProIcon.GitBranch, 12.0, p.brand_blue))
                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Quick Diff Change", "快速差异变更")).text_size(11.5).font_semibold().text_color(p.brand_blue))
                            .child(kui_ui::text_el(ui, txt).text_size(11.5).font_mono().text_color(p.ink_secondary).truncate())
                    )
                    .child(
                        kui_ui::div(ui).flex_row().items_center().gap(5.0)
                            .child(kui_ui::div(ui).id_u64(eid_qd_open).h(22.0).px_pad(8.0).rounded(4.0).cursor_pointer().bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border).flex_row().items_center().child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Open Full Diff", "打开完整对比")).text_size(11.0).text_color(p.ink)))
                            .child(kui_ui::div(ui).id_u64(eid_qd_close).size(20.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Close, 10.5, p.ink_muted)))
                    )
            );
        }
        drawn_rows += 1;
        li += 1;
    }
    let end_li = li;

    var minimap_el = kui_ui::div(ui).hidden();
    if st.editor_buf.lines.len > 0 {
        let total_l: f32 = if st.editor_buf.lines.len > 0 { st.editor_buf.lines.len } else { 1 };
        let vis_l: f32 = min(total_l, max_vis_rows);
        let track_h: f32 = if vsb_bounds.size.height > 40.0 { vsb_bounds.size.height } else if code_vp_b.size.height > 40.0 { code_vp_b.size.height } else { 520.0 };
        let thumb_h: f32 = max(34.0, min(track_h - 8.0, (vis_l / total_l) * track_h));
        let max_scroll: f32 = max(1.0, total_l - vis_l);
        let scroll_frac: f32 = min(1.0, max(0.0, st.editor_scroll_line / max_scroll));
        let thumb_y: f32 = 4.0 + scroll_frac * max(0.0, track_h - thumb_h - 8.0);
        let vsb_hot = st.editor_vscroll_drag || ui.is_hovered(eid_vscroll_track);
        let mm_hot = st.minimap_dragging || ui.is_hovered(eid_mm_box);

        // Rust KStudio (`2026-light` / `2026-dark`) neutral scrollbarSlider & minimapSlider tokens (#646464 light / #797979 dark)
        let slider_base = if p.is_dark { kui_ui::rgb(0x797979) } else { kui_ui::rgb(0x646464) };

        // Seamless right-edge Vertical Scrollbar + Overview Ruler (`VERTICAL_SCROLLBAR_WIDTH = 14px`, `SLIDER_RADIUS = 4px`)
        var ruler = kui_ui::div(ui).id_u64(eid_vscroll_track).w(14.0).h_full().flex_none().relative().cursor_pointer()
            .bg(p.bg_editor_card).border_l_1().border_color(p.border.with_alpha(0.35)).overflow_hidden();

        // Subtle cursor position tick on overview ruler (behind scrollbar thumb)
        let cur_frac: f32 = min(1.0, max(0.0, st.editor_buf.cursor_line / max(1.0, total_l - 1.0)));
        ruler = ruler.child(
            kui_ui::div(ui).absolute().left(2.0).right(2.0).top(2.0 + cur_frac * max(0.0, track_h - 6.0)).h(2.0).rounded(1.0)
                .bg(slider_base.with_alpha(0.45))
        );
        // Diagnostic error/warning ticks on overview ruler (capped to 24 markers)
        var diag_ticks: i64 = 0;
        for di in st.diagnostics.len {
            if diag_ticks >= 24 { break; }
            let d = st.diagnostics[di];
            if (rel_p.len > 0 && d.file[..] == rel_p) || d.file[..] == fname || ends_with(d.file[..], fname) {
                let df: f32 = min(1.0, max(0.0, (d.line - 1) / max(1.0, total_l - 1.0)));
                ruler = ruler.child(
                    kui_ui::div(ui).absolute().left(2.0).right(2.0).top(2.0 + df * max(0.0, track_h - 6.0)).h(2.5).rounded(1.0)
                        .bg(if d.severity == 2 { p.red } else { p.amber })
                );
                diag_ticks += 1;
            }
        }
        // Draggable Modern UI scrollbar slider (`rounded(4.0)`, exact Rust KStudio opacity ramps)
        let thumb_w: f32 = if vsb_hot { 10.0 } else { 8.0 };
        let thumb_r: f32 = if vsb_hot { 2.0 } else { 3.0 };
        ruler = ruler.child(
            kui_ui::div(ui).absolute().top(thumb_y).right(thumb_r).w(thumb_w).h(thumb_h).rounded(4.0)
                .bg(slider_base.with_alpha(if st.editor_vscroll_drag { 0.68 } else if vsb_hot { 0.58 } else { 0.36 }))
        );

        var mm_holder = kui_ui::div(ui).hidden();
        if minimap_enabled && st.grid_layout != editor_grid::SPLIT_GRID_2X2 {
            // 1:1 Rust KStudio (`editor/minimap.rs` + `workbench/minimap_view.rs`):
            // Single-draw-call token-by-token GPU minimap (`w=88px`, `2.5px` row pitch, word gaps, exact per-token syntax colors, zero left divider!)
            let mm_w: f32 = 88.0;
            let mm_h: f32 = max(40.0, if mm_bounds.size.height > 40.0 { mm_bounds.size.height } else { track_h });
            let row_pitch: f32 = 2.5;
            let char_h: f32 = 1.55;
            let char_w: f32 = 0.92;
            let mm_pad_top: f32 = 4.0;
            let mm_gutter_x: f32 = 6.0;
            let mm_max_x: f32 = mm_w - 4.0;
            let mm_cap_raw: i64 = ((mm_h - mm_pad_top - 4.0) / row_pitch) as! i64;
            let mm_cap: i64 = if mm_cap_raw < 1 { 1 } else if mm_cap_raw > 280 { 280 } else { mm_cap_raw };
            let mm_rows: i64 = if st.editor_buf.lines.len > mm_cap { mm_cap } else { st.editor_buf.lines.len };

            g_mm_verts.clear();
            for mi in mm_rows {
                let src_ln: i64 = if mm_rows > 1 && st.editor_buf.lines.len > mm_rows {
                    (mi * (st.editor_buf.lines.len - 1)) / (mm_rows - 1)
                } else { mi };
                if src_ln >= st.editor_buf.lines.len { break; }
                let ry: f32 = mm_pad_top + mi * row_pitch;
                let gm: u8 = if src_ln < st.editor_gutter_marks.len { st.editor_gutter_marks[src_ln] } else { 0 };
                if gm == 1 {
                    push_mm_rect(1.5, ry, 2.0, char_h + 0.4, p.green.with_alpha(0.72));
                } else if gm == 2 {
                    push_mm_rect(1.5, ry, 2.0, char_h + 0.4, p.amber.with_alpha(0.72));
                }

                let ltxt = st.editor_buf.lines[src_ln].text[..];
                if ltxt.len == 0 { continue; }
                let mm_in_st: i32 = if src_ln < st.line_lex_states.len { st.line_lex_states[src_ln] } else { syntax_lexer::LEX_NORMAL };
                let _ = syntax_lexer::tokenize_line_stateful(ltxt, lang_id, mm_in_st, g_tok_scratch);
                var col_acc: i64 = 0;
                var prev_b: i64 = 0;
                for ti in g_tok_scratch.len {
                    let ts = g_tok_scratch[ti];
                    // Advance column across any gap before token
                    var gb = prev_b;
                    while gb < ts.start && gb < ltxt.len {
                        col_acc += if ltxt[gb] == '\t' { 4 } else { 1 };
                        gb += 1;
                    }
                    prev_b = ts.end;
                    let base_c = token_color(ts.kind, p);
                    let alpha: f32 = if ts.kind == syntax_lexer::TOK_COMMENT {
                        if p.is_dark { 0.36 } else { 0.34 }
                    } else if ts.kind == syntax_lexer::TOK_PLAIN {
                        if p.is_dark { 0.48 } else { 0.42 }
                    } else {
                        if p.is_dark { 0.62 } else { 0.56 }
                    };
                    let tc = base_c.with_alpha(alpha);
                    // Split token on spaces so miniature word gaps render accurately like Rust KStudio's character sheet
                    var bi = ts.start;
                    while bi < ts.end && bi < ltxt.len {
                        let ch = ltxt[bi];
                        if ch == ' ' || ch == '\t' {
                            col_acc += if ch == '\t' { 4 } else { 1 };
                            bi += 1;
                            continue;
                        }
                        let w_start_col = col_acc;
                        while bi < ts.end && bi < ltxt.len && ltxt[bi] != ' ' && ltxt[bi] != '\t' {
                            col_acc += 1;
                            bi += 1;
                        }
                        let rx: f32 = mm_gutter_x + w_start_col * char_w;
                        if rx >= mm_max_x { break; }
                        let rw: f32 = min(mm_max_x - rx, (col_acc - w_start_col) * char_w);
                        push_mm_rect(rx, ry, max(1.0, rw), char_h, tc);
                    }
                }
            }

            // Translucent neutral minimap viewport slider (`rounded(4.0)`, exact Rust KStudio `minimapSlider`)
            let content_h: f32 = mm_rows * row_pitch;
            let vp_h: f32 = max(20.0, min(content_h, (vis_l / total_l) * content_h));
            let vp_y: f32 = mm_pad_top + scroll_frac * max(0.0, content_h - vp_h);
            let mm_canvas = kui_ui::canvas_el(ui, mm_w, mm_h, g_mm_verts[..]);
            mm_holder = kui_ui::div(ui).id_u64(eid_mm_box).w(mm_w).h_full().flex_none().relative()
                .bg(p.bg_editor_card).overflow_hidden().cursor_pointer()
                .child(mm_canvas)
                .child(
                    kui_ui::div(ui).absolute().left(0.0).right(0.0).top(vp_y).h(vp_h).rounded(4.0)
                        .bg(slider_base.with_alpha(if st.minimap_dragging { 0.30 } else if mm_hot { 0.22 } else { 0.12 }))
                );
        }
        // Seamless right-side minimap + vertical scrollbar (zero hard left divider cutting into code editor!)
        minimap_el = kui_ui::div(ui).h_full().flex_none().flex_row().child(mm_holder).child(ruler);
    }

    // Floating Overlays inside Editor Viewport: Breadcrumbs Picker, Autocomplete + Docs Pane, Diagnostic Hover, Inline Peek, Floating Debug Toolbar
    var crumb_overlay = kui_ui::div(ui).hidden();
    if st.crumb_picker_open {
        var pop = kui_ui::div(ui).absolute().z_index(45).top(2.0).left(if st.crumb_picker_mode == 0 { 16.0 } else { 180.0 }).w(250.0).max_h(260.0)
            .p(5.0).rounded(8.0).bg(p.bg_card).border_1().border_color(p.border_strong).shadow_lg().overflow_y_scroll().flex_col().gap(2.0);
        if st.crumb_picker_mode == 0 || st.crumb_picker_mode == 2 {
            app_controller::prepare_picker_files(st);
            var shown: i64 = 0;
            for ti in st.tree_entries.len {
                if st.tree_entries[ti].is_dir { continue; }
                if st.crumb_picker_mode == 2 && st.crumb_dir_prefix.len > 0 && !starts_with(st.tree_entries[ti].rel_path[..], st.crumb_dir_prefix[..]) {
                    continue;
                }
                let pe = kui_ui::eid_index(eid_crumb_pick, ti);
                if ui.was_clicked(pe) {
                    app_controller::open_file_from_entry(st, ti);
                    st.crumb_picker_open = false;
                }
                pop = pop.child(
                    kui_ui::div(ui).id_u64(pe).w_full().h(24.0).px_pad(8.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover)
                        .flex_row().items_center().gap(6.0)
                        .child(kense_theme::render_file_icon(ui, icon_path::entry(st.tree_entries[ti]), 12.0, p, p.ink))
                        .child(kui_ui::text_el(ui, st.tree_entries[ti].rel_path[..]).text_size(12.0).text_color(p.ink).truncate())
                );
                shown += 1;
                if shown >= 24 { break; }
            }
        } else {
            for oi in st.outline_symbols.len {
                let pe = kui_ui::eid_index(eid_crumb_pick, 10000 + oi);
                if ui.was_clicked(pe) {
                    let target_ln = text_buffer::clamp_line(st.outline_symbols[oi].line, st.editor_buf.lines.len);
                    st.editor_buf.cursor_line = target_ln;
                    st.editor_buf.cursor_col = 0;
                    st.editor_scroll_line = text_buffer::clamp_scroll_top(target_ln - 5, st.editor_buf.lines.len, 24);
                    st.crumb_picker_open = false;
                    st.active_input = app_controller::INPUT_EDITOR;
                }
                pop = pop.child(
                    kui_ui::div(ui).id_u64(pe).w_full().h(24.0).px_pad(8.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover)
                        .flex_row().items_center().justify_between()
                        .child(kui_ui::text_el(ui, st.outline_symbols[oi].name[..]).text_size(11.5).font_mono().text_color(p.ink).truncate())
                        .child(kui_ui::text_el(ui, ide_state::outline_label(st.outline_symbols[oi].kind)).text_size(10.0).font_mono().text_color(p.brand_blue))
                );
            }
        }
        crumb_overlay = pop;
    }

    // Autocomplete Popup + Side Documentation Pane + Status Hint Bar (aligned with Rust suggest_widget.rs)
    var comp_overlay = kui_ui::div(ui).hidden();
    if st.comp_open && st.comp_items.len > 0 {
        let cy: f32 = 8.0 + (cursor_drawn_row + 1) * (line_h + 1.0);
        let cur_l = text_buffer::clamp_line(st.editor_buf.cursor_line, st.editor_buf.lines.len);
        let cur_txt = if cur_l < st.editor_buf.lines.len { text_buffer::line_text(st.editor_buf, cur_l) } else { "" };
        let ccol = text_buffer::clamp_col(st.editor_buf.cursor_col, cur_txt.len);
        let cx: f32 = 80.0 + gpu_host::measure_mono_width(font_sz, cur_txt[0..ccol]) - scroll_x;
        let pop_x: f32 = if cx < 60.0 { 60.0 } else if cx > 280.0 { 280.0 } else { cx };
        let pop_y: f32 = if cy > 440.0 { cy - 230.0 } else { cy };
        let sel_idx = ide_state::clamp_completion_idx(st.comp_sel, st.comp_items.len);
        let sel_eid = kui_ui::eid_index(eid_comp_row, sel_idx);

        var clist = kui_ui::div(ui).id_u64(eid_comp_surf).w(276.0).max_h(196.0).p(4.0).overflow_y_scroll().relative().flex_col().gap(1.0);
        clist = clist.child(kui::pro_pill_indicator(ui, eid_comp_surf, sel_eid, 5.0, p.brand_blue.with_alpha(0.18), kgpui::transparent_black(), false));
        for ci in st.comp_items.len {
            let item = st.comp_items[ci];
            let ce = kui_ui::eid_index(eid_comp_row, ci);
            if ui.was_clicked(ce) {
                st.comp_sel = ci;
                let _ = app_controller::accept_completion(st);
                break;
            }
            let badge = if item.kind == ide_state::COMP_FN { "fn" }
                        else if item.kind == ide_state::COMP_STRUCT { "T" }
                        else if item.kind == ide_state::COMP_CONST { "C" }
                        else if item.kind == ide_state::COMP_KEYWORD { "kw" }
                        else { "v" };
            let bcol = if item.kind == ide_state::COMP_FN { p.brand_blue }
                       else if item.kind == ide_state::COMP_STRUCT { p.green }
                       else if item.kind == ide_state::COMP_KEYWORD { p.amber }
                       else { p.ink_muted };
            clist = clist.child(
                kui_ui::div(ui).id_u64(ce).w_full().h(24.0).px_pad(7.0).rounded(5.0).cursor_pointer()
                    .hover_bg(p.bg_hover).flex_row().items_center().justify_between().gap(8.0)
                    .child(
                        kui_ui::div(ui).flex_row().items_center().gap(6.0).overflow_hidden()
                            .child(kui_ui::div(ui).w(20.0).h(16.0).rounded(3.0).bg(bcol.with_alpha(0.16)).flex_row().items_center().justify_center().child(kui_ui::text_el(ui, badge).text_size(9.5).font_mono().font_semibold().text_color(bcol)))
                            .child(kui_ui::text_el(ui, item.label[..]).text_size(12.0).font_mono().font_medium().text_color(p.ink).truncate())
                    )
                    .child(kui_ui::text_el(ui, item.detail[..]).text_size(10.5).text_color(p.ink_faint).truncate())
            );
        }
        let cur_item = st.comp_items[sel_idx];
        let kind_desc = if cur_item.kind == ide_state::COMP_FN { kense_theme::tr(st.zh, "Function symbol", "函数符号") }
                        else if cur_item.kind == ide_state::COMP_STRUCT { kense_theme::tr(st.zh, "Type / Struct", "类型 / 结构体") }
                        else if cur_item.kind == ide_state::COMP_KEYWORD { kense_theme::tr(st.zh, "Language keyword", "语言关键字") }
                        else if cur_item.kind == ide_state::COMP_CONST { kense_theme::tr(st.zh, "Constant", "常量") }
                        else { kense_theme::tr(st.zh, "Local identifier", "局部标识符") };

        let doc_pane = kui_ui::div(ui).w(206.0).p(8.0).bg(p.bg_panel).border_l_1().border_color(p.border).flex_col().gap(5.0)
            .child(kui_ui::text_el(ui, cur_item.label[..]).text_size(12.0).font_mono().font_semibold().text_color(p.ink).truncate())
            .child(kui_ui::text_el(ui, kind_desc).text_size(11.0).text_color(p.brand_blue))
            .child(kui_ui::text_el(ui, cur_item.detail[..]).text_size(11.0).text_color(p.ink_muted).truncate());

        comp_overlay = kui_ui::div(ui).absolute().z_index(48).top(if pop_y < 4.0 { 4.0 } else { pop_y }).left(pop_x)
            .rounded(8.0).bg(p.bg_card).border_1().border_color(p.border_strong).shadow_lg().overflow_hidden().flex_col()
            .child(
                kui_ui::div(ui).flex_row().items_stretch()
                    .child(clist)
                    .child(if st.comp_docs_open { doc_pane } else { kui_ui::div(ui).hidden() })
            )
            .child(
                kui_ui::div(ui).w_full().h(20.0).px_pad(8.0).bg(p.bg_chrome).border_t_1().border_color(p.border)
                    .flex_row().items_center().justify_between()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Tab / Enter to insert", "Tab / 回车插入")).text_size(10.0).text_color(p.ink_faint))
                    .child(kui_ui::text_el(ui, "Esc").text_size(10.0).font_mono().text_color(p.ink_faint))
            );
    }

    // Interactive Clickable Diagnostic Hover Card (`View Problem (F8)` & `Quick Fix (Cmd+.)`)
    let eid_diag_view = kui_ui::eid_hash("kense-ed-diag-view");
    let eid_diag_fix  = kui_ui::eid_hash("kense-ed-diag-fix");
    let eid_lsp_hov_x = kui_ui::eid_hash("kense-ed-lsphov-x");
    let eid_ca_row    = kui_ui::eid_hash("kense-ed-ca-row");
    if ui.was_clicked(eid_diag_view) {
        st.ide_bottom_panel = true;
        st.ide_bottom_tab = app_controller::BOTTOM_TAB_PROBLEMS;
    }
    if ui.was_clicked(eid_diag_fix) {
        app_controller::request_lsp_code_actions_at_cursor(st, now_ms);
    }
    if ui.was_clicked(eid_lsp_hov_x) { st.lsp_hover_open = false; }

    // Rich LSP Type / Live DAP Hover Card
    var lsp_hover_overlay = kui_ui::div(ui).hidden();
    if st.lsp_hover_open && st.lsp_hover_text.len > 0 {
        let hy: f32 = 8.0 + (cursor_drawn_row + 1) * (line_h + 1.0);
        lsp_hover_overlay = kui_ui::div(ui).absolute().z_index(47).top(if hy > 360.0 { 160.0 } else { hy }).left(84.0).max_w(480.0)
            .rounded(8.0).bg(p.bg_card).border_1().border_color(p.brand_blue.with_alpha(0.55)).shadow_lg().overflow_hidden().flex_col()
            .child(
                kui_ui::div(ui).px_pad(10.0).py_pad(6.0).bg(p.bg_panel).border_b_1().border_color(p.border)
                    .flex_row().items_center().justify_between().gap(8.0)
                    .child(kui_ui::text_el(ui, if st.dap_state == debug_state::DBG_PAUSED { kense_theme::tr(st.zh, "Runtime Value", "运行时变量值") } else if st.lsp_server_name.len > 0 { st.lsp_server_name[..] } else { "Type Info" }).text_size(10.5).font_semibold().text_color(p.brand_blue))
                    .child(kui_ui::div(ui).id_u64(eid_lsp_hov_x).size(16.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Close, 9.5, p.ink_muted)))
            )
            .child(
                kui_ui::div(ui).p(10.0)
                    .child(kui_ui::text_el(ui, st.lsp_hover_text[..]).text_size(12.0).font_mono().text_color(p.ink))
            );
    }

    // LSP Signature Help Floating Bar
    var sig_overlay = kui_ui::div(ui).hidden();
    if st.lsp_sig_open && st.lsp_sig_label.len > 0 {
        let sy: f32 = max(4.0, (cursor_drawn_row * (line_h + 1.0)) - 34.0);
        let number = lsp_protocol::parameter_number(st.lsp_sig_param);
        var parameter: u8[..48] = "";
        if number > 0 {
            parameter.append(if st.zh { "参数 " } else { "Parameter " });
            format(parameter, number);
        }
        sig_overlay = kui_ui::div(ui).absolute().z_index(47).top(sy).left(84.0).max_w(460.0)
            .px_pad(10.0).py_pad(6.0).rounded(7.0).bg(p.bg_card).border_1().border_color(p.border_strong).shadow_md().flex_col().gap(2.0)
            .child(kui_ui::text_el(ui, st.lsp_sig_label[..]).text_size(11.5).font_mono().font_semibold().text_color(p.brand_blue))
            .child(if number > 0 { kui_ui::text_el(ui, parameter[..]).text_size(10.5).text_color(p.ink_secondary) } else { kui_ui::div(ui).hidden() })
            .child(if st.lsp_sig_doc.len > 0 { kui_ui::text_el(ui, st.lsp_sig_doc[..]).text_size(10.5).text_color(p.ink_muted) } else { kui_ui::div(ui).hidden() });
    }

    // LSP Quick Fix / Code Actions Popup (Cmd+.)
    var code_action_overlay = kui_ui::div(ui).hidden();
    if st.lsp_code_actions_open && st.lsp_code_actions.len > 0 {
        let ay: f32 = 8.0 + (cursor_drawn_row + 1) * (line_h + 1.0);
        var calist = kui_ui::div(ui).absolute().z_index(49).top(if ay > 380.0 { 220.0 } else { ay }).left(78.0).w(320.0)
            .p(5.0).rounded(8.0).bg(p.bg_card).border_1().border_color(p.amber.with_alpha(0.65)).shadow_lg().flex_col().gap(2.0)
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Quick Fixes & Actions", "快速修复与代码操作")).text_size(10.5).font_semibold().text_color(p.amber).px_pad(6.0).py_pad(2.0));
        for ai in st.lsp_code_actions.len {
            let ae = kui_ui::eid_index(eid_ca_row, ai);
            if ui.was_clicked(ae) {
                app_controller::apply_lsp_code_action(st, ai, now_ms);
                break;
            }
            calist = calist.child(
                kui_ui::div(ui).id_u64(ae).w_full().h(25.0).px_pad(7.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover)
                    .flex_row().items_center().gap(6.0)
                    .child(kui::pro_icon(ui, kui::ProIcon.Sparkles, 11.0, p.amber))
                    .child(kui_ui::text_el(ui, st.lsp_code_actions[ai].title[..]).text_size(12.0).text_color(p.ink).truncate())
            );
        }
        code_action_overlay = calist;
    }

    // Draggable Horizontal Scrollbar Track & Thumb (when !word_wrap and lines exceed viewport)
    let eid_hscroll_track = kui_ui::eid_hash("kense-ed-hscroll-track");
    let hsb_bounds = ui.bounds_of(eid_hscroll_track);
    var max_line_px: i64 = 0;
    for ml in start_li..end_li {
        let lp = (gpu_host::measure_mono_width(font_sz, text_buffer::line_text(st.editor_buf, ml)) + 60.0) as! i64;
        if lp > max_line_px { max_line_px = lp; }
    }
    let h_vp_w: i64 = if hsb_bounds.size.width > 80.0 { hsb_bounds.size.width as! i64 } else { 640 };
    st.middle_max_line = if st.editor_buf.lines.len > max_vis_rows { st.editor_buf.lines.len - max_vis_rows } else { 0 };
    st.middle_max_x = if max_line_px > h_vp_w { min(1000000.0, (max_line_px - h_vp_w) + 0.0) } else { 0.0 };
    if st.middle_scroll_active && !st.editor_word_wrap && max_line_px <= 1000000 && h_vp_w <= 16384 {
        let sx = min(1000000.0, max(0.0, st.editor_scroll_x));
        st.editor_scroll_x = ide_state::clamp_hscroll_x(sx as! i64, max_line_px, h_vp_w);
    }
    if !st.editor_word_wrap && max_line_px > h_vp_w && hsb_bounds.size.width > 40.0 {
        for ev in ui.events {
            match ev.kind {
                MouseDown => {
                    if ev.button == 1 && ev.x >= hsb_bounds.origin.x && ev.x <= hsb_bounds.origin.x + hsb_bounds.size.width &&
                       ev.y >= hsb_bounds.origin.y && ev.y <= hsb_bounds.origin.y + hsb_bounds.size.height {
                        st.editor_hscroll_drag = true;
                        let frac = (ev.x - hsb_bounds.origin.x) / hsb_bounds.size.width;
                        let target_x = (frac * (max_line_px - h_vp_w)) as! i64;
                        st.editor_scroll_x = ide_state::clamp_hscroll_x(target_x, max_line_px, h_vp_w);
                    }
                },
                MouseMove => {
                    if st.editor_hscroll_drag {
                        let frac = (ev.x - hsb_bounds.origin.x) / hsb_bounds.size.width;
                        let target_x = (frac * (max_line_px - h_vp_w)) as! i64;
                        st.editor_scroll_x = ide_state::clamp_hscroll_x(target_x, max_line_px, h_vp_w);
                    }
                },
                MouseUp => { st.editor_hscroll_drag = false; },
                _ => {},
            }
        }
    }
    var hscroll_bar = kui_ui::div(ui).hidden();
    if !st.editor_word_wrap && max_line_px > h_vp_w {
        let tw: f32 = if hsb_bounds.size.width > 80.0 { hsb_bounds.size.width } else { 640.0 };
        let th_w: f32 = max(36.0, min(tw, (h_vp_w / (max_line_px + 0.0)) * tw));
        let max_sx: f32 = max(1.0, (max_line_px - h_vp_w) + 0.0);
        let th_x: f32 = min(tw - th_w, (st.editor_scroll_x / max_sx) * (tw - th_w));
        let h_hot = st.editor_hscroll_drag || ui.is_hovered(eid_hscroll_track);
        hscroll_bar = kui_ui::div(ui).id_u64(eid_hscroll_track).w_full().h(10.0).flex_none().relative().cursor_pointer()
            .bg(p.bg_card_pane.with_alpha(0.55)).border_t_1().border_color(p.border.with_alpha(0.35))
            .child(
                kui_ui::div(ui).absolute().left(th_x).top(2.0).w(th_w).h(if h_hot { 7.0 } else { 5.0 }).rounded_full()
                    .bg(if st.editor_hscroll_drag { p.brand_blue.with_alpha(0.78) } else if h_hot { p.ink_muted.with_alpha(0.55) } else { p.ink_faint.with_alpha(0.35) })
            );
    }
    var hover_diag_overlay = kui_ui::div(ui).hidden();
    if hovered_diag_ln > 0 {
        let dmsg = line_diag_msg(st, rel_p, fname, hovered_diag_ln);
        if dmsg.len > 0 {
            let hy: f32 = 8.0 + (hovered_diag_row_idx + 1) * (line_h + 1.0);
            hover_diag_overlay = kui_ui::div(ui).absolute().z_index(46).top(hy).left(72.0).max_w(460.0)
                .rounded(8.0).bg(p.bg_card).border_1().border_color(p.red.with_alpha(0.6)).shadow_lg().overflow_hidden().flex_col()
                .child(
                    kui_ui::div(ui).px_pad(10.0).py_pad(7.0).flex_row().items_center().gap(7.0)
                        .child(kui_ui::div(ui).size(7.0).rounded_full().bg(p.red))
                        .child(kui_ui::text_el(ui, dmsg).text_size(12.0).text_color(p.ink))
                )
                .child(
                    kui_ui::div(ui).px_pad(8.0).h(24.0).bg(p.bg_panel).border_t_1().border_color(p.border)
                        .flex_row().items_center().gap(8.0)
                        .child(
                            kui_ui::div(ui).id_u64(eid_diag_view).px_pad(5.0).h(18.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                                .flex_row().items_center()
                                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "View Problem (F8)", "查看问题 (F8)")).text_size(10.5).text_color(p.brand_blue))
                        )
                        .child(
                            kui_ui::div(ui).id_u64(eid_diag_fix).px_pad(5.0).h(18.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                                .flex_row().items_center()
                                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Re-run Check...", "重新检查...")).text_size(10.5).text_color(p.ink_secondary))
                        )
                );
        }
    }

    // F2 Inline Rename Symbol Overlay
    let eid_ren_ok = kui_ui::eid_hash("kense-ed-ren-ok");
    let eid_ren_x  = kui_ui::eid_hash("kense-ed-ren-x");
    if ui.was_clicked(eid_ren_ok) { app_controller::commit_rename_symbol(st, now_ms); }
    if ui.was_clicked(eid_ren_x) { st.rename_open = false; st.active_input = app_controller::INPUT_EDITOR; }
    var rename_overlay = kui_ui::div(ui).hidden();
    if st.rename_open {
        let ry: f32 = 8.0 + (cursor_drawn_row + 1) * (line_h + 1.0);
        var rd: u8[>..] = [];
        if st.rename_buf.len > 0 { rd.append(st.rename_buf[..]); }
        if caret_on { rd.push('|'); }
        rename_overlay = kui_ui::div(ui).absolute().z_index(49).top(if ry > 420.0 { 420.0 } else { ry }).left(84.0).w(280.0)
            .p(8.0).rounded(8.0).bg(p.bg_card).border_1().border_color(p.brand_blue).shadow_lg().flex_col().gap(6.0)
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Rename Symbol (Enter to apply)", "重命名符号（回车应用）")).text_size(11.0).font_semibold().text_color(p.brand_blue))
            .child(
                kui_ui::div(ui).w_full().flex_row().items_center().gap(5.0)
                    .child(
                        kui_ui::div(ui).flex_1().h(26.0).px_pad(8.0).rounded(5.0).bg(p.bg_composer_in).border_1().border_color(p.brand_blue)
                            .flex_row().items_center()
                            .child(kui_ui::text_el(ui, rd[..]).text_size(12.0).font_mono().text_color(p.ink).truncate())
                    )
                    .child(
                        kui_ui::div(ui).id_u64(eid_ren_ok).h(26.0).px_pad(8.0).rounded(5.0).cursor_pointer().bg(p.action_blue).hover_bg(p.action_blue_h)
                            .flex_row().items_center()
                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Apply", "应用")).text_size(11.5).font_medium().text_color(p.white))
                    )
                    .child(
                        kui_ui::div(ui).id_u64(eid_ren_x).size(24.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover)
                            .flex_row().items_center().justify_center()
                            .child(kui::pro_icon(ui, kui::ProIcon.Close, 11.0, p.ink_muted))
                    )
            );
    }

    // Floating Debug Toolbar (with KUI morph_mark_canvas Play <-> Pause!)
    let dbg_bar_a = kense_motion::sample_debug_bar(st.debug_toolbar_active);
    var dbg_toolbar = kui_ui::div(ui).hidden();
    if st.debug_toolbar_active || dbg_bar_a > 0.01 {
        let dy: f32 = 8.0 * (1.0 - dbg_bar_a);
        let pause_t = kui::pro_phase(ui, kui_ui::eid_hash("kense-dbg-pause-t"), !st.debug_paused, 0.16, 0.16);
        let dbg_pill = kui_ui::div(ui).h(32.0).px_pad(8.0).rounded(8.0).bg(p.bg_card).border_1().border_color(p.border_strong).shadow_lg()
            .flex_row().items_center().gap(4.0)
            .child(
                kui_ui::div(ui).id_u64(eid_dbg_cont).size(24.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active)
                    .flex_row().items_center().justify_center()
                    .child(kui::morph_mark_canvas(ui, kui::Glyph.Play, kui::Glyph.Pause, pause_t, 0.0, 12.0, p.green, p.amber, p.bg_card))
            )
            .child(kui_ui::div(ui).id_u64(eid_dbg_over).size(24.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.ArrowRight, 12.0, p.brand_blue)))
            .child(kui_ui::div(ui).id_u64(eid_dbg_into).size(24.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.ChevronDown, 12.0, p.brand_blue)))
            .child(kui_ui::div(ui).id_u64(eid_dbg_out).size(24.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.ChevronUp, 12.0, p.brand_blue)))
            .child(kui_ui::div(ui).id_u64(eid_dbg_rst).size(24.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Refresh, 12.0, p.green)))
            .child(kui_ui::div(ui).w(1.0).h(14.0).bg(p.border))
            .child(kui_ui::div(ui).id_u64(eid_dbg_stop).size(24.0).rounded(5.0).cursor_pointer().hover_bg(p.red.with_alpha(0.16)).active_bg(p.bg_active).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Close, 12.0, p.red)));
        if st.find_open {
            dbg_toolbar = kui_ui::div(ui).absolute().z_index(49).top(8.0 - dy).left(16.0).opacity(dbg_bar_a).child(dbg_pill);
        } else {
            dbg_toolbar = kui_ui::div(ui).absolute().z_index(49).top(8.0 - dy).left(0.0).right(0.0).opacity(dbg_bar_a)
                .flex_row().justify_center().child(dbg_pill);
        }
    }

    var tab_ovf_overlay = kui_ui::div(ui).hidden();
    if st.tab_overflow_open && st.open_files.len > max_vis_tabs {
        var obox = kui_ui::div(ui).absolute().z_index(49).top(2.0).right(10.0).w(240.0).max_h(260.0)
            .p(5.0).rounded(8.0).bg(p.bg_card).border_1().border_color(p.border_strong).shadow_lg()
            .overflow_y_scroll().flex_col().gap(2.0);
        for oi in st.open_files.len {
            let re = kui_ui::eid_index(eid_tab_ovf_r, oi);
            if ui.was_clicked(re) {
                app_controller::grid_focus_group(st, 0);
                app_controller::select_open_file(st, oi);
                st.tab_overflow_open = false;
                break;
            }
            let is_a = oi == st.active_file_idx;
            let overflow_ink = if is_a { p.brand_blue } else { p.ink };
            obox = obox.child(
                kui_ui::div(ui).id_u64(re).w_full().h(24.0).px_pad(8.0).rounded(5.0).cursor_pointer()
                    .bg(if is_a { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                    .flex_row().items_center().gap(6.0)
                    .child(kense_theme::render_file_icon(ui, tab_icon_path(st, oi, st.open_files[oi].name[..]), 12.0, p, overflow_ink))
                    .child(kui_ui::text_el(ui, st.open_files[oi].name[..]).text_size(12.0).text_color(overflow_ink).truncate())
            );
        }
        tab_ovf_overlay = obox;
    }

    var vp_row = kui_ui::div(ui).id_u64(kui_ui::eid_hash("kense-ed-main-pane")).w_full().flex_1().relative().flex_row().overflow_hidden()
        .child(code_col)
        .child(minimap_el)
        .child(render_find_widget(ui, st, p, now_ms))
        .child(tab_ovf_overlay)
        .child(crumb_overlay)
        .child(comp_overlay)
        .child(hover_diag_overlay)
        .child(lsp_hover_overlay)
        .child(sig_overlay)
        .child(code_action_overlay)
        .child(rename_overlay)
        .child(dbg_toolbar);
    if st.middle_scroll_active {
        vp_row = vp_row.child(
            kui_ui::div(ui).absolute().z_index(36).left(st.middle_origin_x - code_vp_b.origin.x - 11.0)
                .top(st.middle_origin_y - code_vp_b.origin.y - 11.0).size(22.0).rounded_full()
                .bg(p.bg_card).border_1().border_color(p.brand_blue).flex_row().items_center().justify_center()
                .child(kui_ui::text_el(ui, "↕").text_size(13.0).text_color(p.brand_blue))
        );
    }

    // Optional interactive Split Editor Right Pane (Cmd+\)
    let eid_g3_x = kui_ui::eid_hash("kense-ed-grid-g3-x");
    let eid_g4_x = kui_ui::eid_hash("kense-ed-grid-g4-x");
    if st.split_editor && ui.was_clicked(eid_sp_close) {
        app_controller::toggle_split_editor(st);
    } else if st.grid_layout == editor_grid::SPLIT_GRID_2X2 && (ui.was_clicked(eid_g3_x) || ui.was_clicked(eid_g4_x)) {
        app_controller::grid_close_active_group(st);
    }
    if st.split_editor && st.split_buf.lines.len > 0 {
        if ui.was_clicked(eid_sp_cycle) { app_controller::cycle_split_editor_file(st); }
        if ui.was_clicked(eid_sp_focus) || ui.was_clicked(eid_sp_cycle) { app_controller::grid_focus_group(st, 1); }
        let sname = if st.split_file_idx >= 0 && st.split_file_idx < st.open_files.len {
            st.open_files[st.split_file_idx].name[..]
        } else { fname };
        let slang = app_controller::effective_lang_id(st, st.split_file_idx);
        let sp_focused = st.active_editor_pane == 1;
        let split_ink = if sp_focused { p.ink } else { p.ink_secondary };
        var scol = kui_ui::div(ui).id_u64(eid_sp_focus).flex_1().h_full()
            .border_l_1().border_color(if sp_focused { p.brand_blue } else { p.border_strong })
            .bg(p.bg_canvas).flex_col().overflow_hidden()
            .child(
                kui_ui::div(ui).w_full().h(26.0).px_pad(10.0).bg(p.bg_chrome).border_b_1().border_color(p.border)
                    .flex_row().items_center().justify_between()
                    .child(
                        kui_ui::div(ui).id_u64(eid_sp_cycle).cursor_pointer().flex_row().items_center().gap(6.0)
                            .child(kense_theme::render_file_icon(ui, tab_icon_path(st, st.split_file_idx, sname), 12.5, p, split_ink))
                            .child(kui_ui::text_el(ui, sname).text_size(12.0).font_medium().text_color(split_ink))
                            .child(kui::pro_icon(ui, kui::ProIcon.ChevronDown, 10.0, p.ink_faint))
                    )
                    .child(
                        kui_ui::div(ui).id_u64(eid_sp_close).size(18.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                            .flex_row().items_center().justify_center()
                            .child(kui::pro_icon(ui, kui::ProIcon.Close, 10.5, p.ink_muted))
                    )
            );
        let srows = render_pane_rows(ui, st, p, 1, slang, eid_sp_line, eid_sp_focus, font_sz, line_h, caret_on);
        scol = scol.child(srows);
        if st.grid_layout == editor_grid::SPLIT_VERT {
            // Vertical Top/Bottom 2-Group Split
            vp_row = kui_ui::div(ui).w_full().flex_1().flex_col().overflow_hidden()
                .child(vp_row)
                .child(kui_ui::div(ui).w_full().h(1.0).bg(p.border_strong))
                .child(scol);
        } else if st.grid_layout == editor_grid::SPLIT_GRID_2X2 {
            // 2x2 4-Group Editor Grid (Top: Group 1 | Group 2, Bottom: Group 3 | Group 4)
            let g3_name = if st.grid_file_idx3 >= 0 && st.grid_file_idx3 < st.open_files.len { st.open_files[st.grid_file_idx3].name[..] } else { fname };
            let g4_name = if st.grid_file_idx4 >= 0 && st.grid_file_idx4 < st.open_files.len { st.open_files[st.grid_file_idx4].name[..] } else { sname };
            let g3_lang = app_controller::effective_lang_id(st, st.grid_file_idx3);
            let g4_lang = app_controller::effective_lang_id(st, st.grid_file_idx4);
            let eid_g3 = kui_ui::eid_hash("kense-ed-grid-g3");
            let eid_g4 = kui_ui::eid_hash("kense-ed-grid-g4");
            if ui.was_clicked(eid_g3) { app_controller::grid_focus_group(st, 2); }
            if ui.was_clicked(eid_g4) { app_controller::grid_focus_group(st, 3); }
            let g3_ink = if st.grid_active_group == 2 { p.brand_blue } else { p.ink_secondary };
            let g4_ink = if st.grid_active_group == 3 { p.brand_blue } else { p.ink_secondary };
            let g3_rows = render_pane_rows(ui, st, p, 2, g3_lang, kui_ui::eid_hash("kense-ed-grid-g3-line"), eid_g3, font_sz, line_h, caret_on);
            let g4_rows = render_pane_rows(ui, st, p, 3, g4_lang, kui_ui::eid_hash("kense-ed-grid-g4-line"), eid_g4, font_sz, line_h, caret_on);
            let bot_row = kui_ui::div(ui).w_full().flex_1().border_t_1().border_color(p.border_strong).flex_row().overflow_hidden()
                .child(
                    kui_ui::div(ui).id_u64(eid_g3).flex_1().h_full().border_r_1().border_color(if st.grid_active_group == 2 { p.brand_blue } else { p.border_strong }).bg(p.bg_canvas).flex_col().overflow_hidden()
                        .child(
                            kui_ui::div(ui).w_full().h(26.0).px_pad(10.0).bg(p.bg_chrome).border_b_1().border_color(p.border).flex_row().items_center().justify_between()
                                .child(kui_ui::div(ui).flex_row().items_center().gap(6.0).child(kense_theme::render_file_icon(ui, tab_icon_path(st, st.grid_file_idx3, g3_name), 12.5, p, g3_ink)).child(kui_ui::text_el(ui, g3_name).text_size(12.0).font_medium().text_color(g3_ink)))
                                .child(kui_ui::div(ui).id_u64(eid_g3_x).size(18.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Close, 10.5, p.ink_muted)))
                        )
                        .child(g3_rows)
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_g4).flex_1().h_full().bg(p.bg_canvas).flex_col().overflow_hidden()
                        .child(
                            kui_ui::div(ui).w_full().h(26.0).px_pad(10.0).bg(p.bg_chrome).border_b_1().border_color(p.border).flex_row().items_center().justify_between()
                                .child(kui_ui::div(ui).flex_row().items_center().gap(6.0).child(kense_theme::render_file_icon(ui, tab_icon_path(st, st.grid_file_idx4, g4_name), 12.5, p, g4_ink)).child(kui_ui::text_el(ui, g4_name).text_size(12.0).font_medium().text_color(g4_ink)))
                                .child(kui_ui::div(ui).id_u64(eid_g4_x).size(18.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Close, 10.5, p.ink_muted)))
                        )
                        .child(g4_rows)
                );
            let top_row = vp_row.child(scol);
            vp_row = kui_ui::div(ui).w_full().flex_1().flex_col().overflow_hidden().child(top_row).child(bot_row);
        } else {
            vp_row = vp_row.child(scol);
        }
    }

    kui_ui::div(ui).w_full().flex_1().bg(p.bg_canvas).flex_col().overflow_hidden()
        .child(tab_bar)
        .child(crumb_bar)
        .child(sticky_bar)
        .child(vp_row)
        .child(hscroll_bar)
}
