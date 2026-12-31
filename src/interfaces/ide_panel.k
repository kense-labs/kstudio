// KStudio Interfaces Layer: IDE Bottom Panel (Aligned 1:1 with kstudio-rust).
// 4 always-available tabs:
//   0 = Problems (filter + severity toggles + click-to-jump)
//   1 = Output (channel picker + clear + auto-scroll lock)
//   2 = Debug Console (output + interactive REPL command prompt)
//   3 = Terminal (real Pure-K macOS POSIX PTY multi-tab interactive shell with ANSI colors)

namespace ide_panel;

import std;
import src.domain.preferences;
import time;
import kgpui;
import kui;
import src.domain.ide_state;
import src.domain.resource_opener;
import src.domain.text_buffer;
import src.infrastructure.terminal_pty;
import src.infrastructure.gpu_host;
import src.application.app_controller;
import src.interfaces.theme;
import src.interfaces.motion;

fn ansi_hsla(code: i32, p: kense_theme::KensePalette) -> kgpui::Hsla {
    // Aligned 1:1 with Rust KStudio (`terminal/colors.rs` ANSI_COLORS)
    if code == terminal_pty::ANSI_RED { return kui_ui::rgb(0xCD3131); }
    if code == terminal_pty::ANSI_GREEN { return if p.is_dark { kui_ui::rgb(0x0DBC79) } else { kui_ui::rgb(0x107C10) }; }
    if code == terminal_pty::ANSI_YELLOW { return if p.is_dark { kui_ui::rgb(0xE5E510) } else { kui_ui::rgb(0x949800) }; }
    if code == terminal_pty::ANSI_BLUE { return if p.is_dark { kui_ui::rgb(0x2472C8) } else { kui_ui::rgb(0x0451A5) }; }
    if code == terminal_pty::ANSI_MAGENTA { return if p.is_dark { kui_ui::rgb(0xBC3FBC) } else { kui_ui::rgb(0xBC05BC) }; }
    if code == terminal_pty::ANSI_CYAN { return if p.is_dark { kui_ui::rgb(0x11A8CD) } else { kui_ui::rgb(0x0598BC) }; }
    if code == terminal_pty::ANSI_MUTED { return p.ink_muted; }
    return p.ink;
}

fn packed_color_hsla(packed: u32, fallback: kgpui::Hsla, p: kense_theme::KensePalette) -> kgpui::Hsla {
    let tag = packed & 0xFF000000;
    if tag == 0x01000000 { return kui_ui::rgb(packed & 0x00FFFFFF); }
    if tag == 0x02000000 { return ansi_hsla((packed & 0xFF) as! i32, p); }
    return fallback;
}

fn term_line_hsla(tl: terminal_pty::TermLine, p: kense_theme::KensePalette) -> kgpui::Hsla {
    if tl.rgb != 0 {
        return kui_ui::rgb(tl.rgb & 0x00FFFFFF);
    }
    return ansi_hsla(tl.color, p);
}

fn first_terminal_match(rows: const i64[:], row: i64) -> i64 {
    var lo: i64 = 0;
    var hi = rows.len;
    while lo < hi {
        let mid = lo + (hi - lo) / 2;
        if rows[mid] < row { lo = mid + 1; } else { hi = mid; }
    }
    return lo;
}

fn term_find_option(ui: kui_ui::Ui&, eid: u64, label: const u8[:], enabled: bool, p: kense_theme::KensePalette) -> kui_ui::El {
    return kui_ui::div(ui).id_u64(eid).size(20.0).rounded(4.0).cursor_pointer()
        .bg(if enabled { p.brand_blue } else { kgpui::transparent_black() }).hover_bg(if enabled { p.brand_blue } else { p.bg_hover })
        .flex_row().items_center().justify_center()
        .child(kui_ui::text_el(ui, label).text_size(10.5).text_color(if enabled { p.white } else { p.ink_muted }));
}

fn render_single_terminal(
    ui: kui_ui::Ui&,
    st: app_controller::AppState&,
    ts_idx: i64,
    eid_body: u64,
    eid_row_base: u64,
    p: kense_theme::KensePalette,
    focused: bool,
    caret_on: bool,
    fallback_rows: i64,
    fallback_cols: i64,
) -> kui_ui::El {
    let ts .= st.term_sessions[ts_idx];
    let font_px: f32 = if st.terminal_font_size == 0 { 12.5 } else { st.terminal_font_size };
    let cell_w = gpu_host::mono_cell_width(font_px);
    let row_h: f32 = font_px + 5.0;
    let body_b = ui.bounds_of(eid_body);
    let dyn_cols: i64 = if body_b.size.width > 80.0 { ((body_b.size.width - 24.0) / cell_w) as! i64 } else { fallback_cols };
    let dyn_rows: i64 = if body_b.size.height > 40.0 { ((body_b.size.height - 16.0) / row_h) as! i64 } else { fallback_rows };
    let vis_cols = ide_state::clamp_term_cols(dyn_cols);
    let vis_rows = ide_state::clamp_term_rows(dyn_rows);

    // Dynamically keep PTY TIOCSWINSZ in sync with real measured viewport bounds
    terminal_pty::resize(ts, vis_cols, vis_rows);

    var canvas = kui_ui::div(ui).id_u64(eid_body).flex_1().h_full().bg(p.bg_canvas).cursor_text()
        .overflow_y_scroll().px_pad(12.0).py_pad(8.0).flex_col().gap(1.0);
    let total = terminal_pty::line_count(ts);
    let end_idx = if ts.alt_screen {
        total
    } else if total > ts.scroll_offset {
        total - ts.scroll_offset
    } else {
        total
    };
    let start = if end_idx > vis_rows { end_idx - vis_rows } else { 0 };
    let cursor_abs = if ts.alt_screen { ts.cursor_row } else { total - terminal_pty::main_used_rows(ts) + ts.cursor_row };

    var jump_path: u8[..256] = "";
    var jump_line: i64 = 0;
    var open_url: u8[>..] = [];
    var jump_col: i64 = 0;

    // Character-level mouse drag selection (MouseDown -> MouseMove -> MouseUp + double-click word / triple-click line)
    if body_b.size.width > 20.0 && body_b.size.height > 16.0 {
        for ev in ui.events {
            match ev.kind {
                MouseDown => {
                    if ev.button == 1 && ev.x >= body_b.origin.x && ev.x <= body_b.origin.x + body_b.size.width &&
                       ev.y >= body_b.origin.y && ev.y <= body_b.origin.y + body_b.size.height {
                        st.active_input = app_controller::INPUT_TERMINAL;
                        let rel_row: i64 = ((ev.y - (body_b.origin.y + 8.0)) / (row_h + 1.0)) as! i64;
                        let hit_li = start + (if rel_row < 0 { 0 } else if start + rel_row >= end_idx { end_idx - start - 1 } else { rel_row });
                        if hit_li >= start && hit_li < end_idx {
                            let htl = terminal_pty::get_line(ts, hit_li);
                            let rel_x = ev.x - (body_b.origin.x + 12.0);
                            let col = gpu_host::byte_col_from_pixel_x(font_px, htl.text[..], if rel_x < 0.0 { 0.0 } else { rel_x });
                            let now_m = time::monotonic_ns() / 1000000;
                            if hit_li == st.term_last_click_row && (now_m - st.term_last_click_ms) < 350 {
                                st.term_click_count += 1;
                            } else {
                                st.term_click_count = 1;
                            }
                            st.term_last_click_ms = now_m;
                            st.term_last_click_row = hit_li;
                            if st.term_click_count >= 3 {
                                ts.sel_active = true;
                                ts.sel_r0 = hit_li; ts.sel_c0 = 0;
                                ts.sel_r1 = hit_li; ts.sel_c1 = htl.text.len;
                                st.term_sel_dragging = false;
                            } else if st.term_click_count == 2 {
                                var ws = if col > htl.text.len { htl.text.len } else { col };
                                while ws > 0 && ide_state::is_word_byte(htl.text[ws - 1]) { ws -= 1; }
                                var we = ws;
                                while we < htl.text.len && ide_state::is_word_byte(htl.text[we]) { we += 1; }
                                ts.sel_active = we > ws;
                                ts.sel_r0 = hit_li; ts.sel_c0 = ws;
                                ts.sel_r1 = hit_li; ts.sel_c1 = we;
                                st.term_sel_dragging = false;
                            } else {
                                ts.sel_active = false;
                                ts.sel_r0 = hit_li; ts.sel_c0 = col;
                                ts.sel_r1 = hit_li; ts.sel_c1 = col;
                                st.term_sel_dragging = true;
                            }
                        }
                    }
                },
                MouseMove => {
                    if st.term_sel_dragging {
                        let rel_row: i64 = ((ev.y - (body_b.origin.y + 8.0)) / (row_h + 1.0)) as! i64;
                        let hit_li = start + (if rel_row < 0 { 0 } else if start + rel_row >= end_idx { end_idx - start - 1 } else { rel_row });
                        if hit_li >= start && hit_li < end_idx {
                            let htl = terminal_pty::get_line(ts, hit_li);
                            let rel_x = ev.x - (body_b.origin.x + 12.0);
                            let col = gpu_host::byte_col_from_pixel_x(font_px, htl.text[..], if rel_x < 0.0 { 0.0 } else { rel_x });
                            ts.sel_r1 = hit_li;
                            ts.sel_c1 = col;
                            ts.sel_active = (ts.sel_r0 != ts.sel_r1) || (ts.sel_c0 != ts.sel_c1);
                        }
                    }
                },
                MouseUp => { st.term_sel_dragging = false; },
                _ => {},
            }
        }
    }

    // Canonical selection bounds using SMT-verified ordering helper
    var sr0 = ts.sel_r0; var sc0 = ts.sel_c0;
    var sr1 = ts.sel_r1; var sc1 = ts.sel_c1;
    if ts.sel_active && sr0 >= 0 && sr1 >= 0 && sc0 >= 0 && sc1 >= 0 && ide_state::term_sel_is_reversed(sr0, sc0, sr1, sc1) {
        let tr = sr0; sr0 = sr1; sr1 = tr;
        let tc = sc0; sc0 = sc1; sc1 = tc;
    }

    for li in start..end_idx {
        let tl = terminal_pty::get_line(ts, li);
        let row_eid = kui_ui::eid_index(eid_row_base, li);
        if ui.was_clicked(row_eid) && !ts.sel_active {
            st.active_input = app_controller::INPUT_TERMINAL;
            // Check for clickable `https://` URL or `file:line` reference when not dragging a selection
            var det_u: u8[>..] = [];
            var lp: u8[..256] = "";
            var lln: i64 = 1;
            if st.terminal_links && resource_opener::link_at(tl.text[..], -1, true, det_u) {
                open_url.clear();
                open_url.append(det_u[..]);
            } else if st.terminal_links && terminal_pty::detect_file_location(tl.text[..], lp, lln, jump_col) {
                jump_path.clear();
                jump_path.append(lp[..]);
                jump_line = lln;
            }
        }

        let is_cur = li == cursor_abs && ts.scroll_offset == 0;
        let show_find = st.term_find_open && st.term_find_session == ts.id && ts_idx == app_controller::focused_term_idx(st);
        var hit = if show_find { first_terminal_match(st.term_find_rows[..], li) } else { st.term_find_rows.len };
        let is_hit = hit < st.term_find_rows.len && st.term_find_rows[hit] == li;

        var row_box = kui_ui::div(ui).id_u64(row_eid).w_full().min_h(row_h).relative()
            .bg(if is_hit { p.amber.with_alpha(0.14) } else { kgpui::transparent_black() })
            .flex_row().items_center();

        // Use the same byte spans for painting, counting and navigation.
        while hit < st.term_find_rows.len && hit < st.term_find_spans.len && st.term_find_rows[hit] == li {
            let left: i64 = st.term_find_spans[hit].start;
            let right: i64 = st.term_find_spans[hit].stop;
            if left < right && right <= tl.text.len {
                let selected = hit == st.term_find_idx;
                let color = if selected { p.brand_blue } else { p.amber };
                let fx0 = gpu_host::measure_mono_width(font_px, tl.text[0..left]);
                let fw = gpu_host::measure_mono_width(font_px, tl.text[left..right]);
                row_box = row_box.child(
                    kui_ui::div(ui).absolute().left(fx0).top(0.5).bottom(0.5).w(fw).rounded(2.0)
                        .bg(color.with_alpha(if selected { 0.52 } else { 0.32 })).border_1().border_color(color)
                );
            }
            hit += 1;
        }

        // Character-accurate selection span overlay [sx0..sx1]
        if ts.sel_active && li >= sr0 && li <= sr1 {
            let c0: i64 = if li == sr0 { if sc0 < 0 { 0 } else if sc0 > tl.text.len { tl.text.len } else { sc0 } } else { 0 };
            let c1: i64 = if li == sr1 { if sc1 < c0 { c0 } else if sc1 > tl.text.len { tl.text.len } else { sc1 } } else { tl.text.len };
            let sx0 = gpu_host::measure_mono_width(font_px, tl.text[0..c0]);
            let sx1 = gpu_host::measure_mono_width(font_px, tl.text[0..c1]);
            let sw: f32 = if sx1 > sx0 { sx1 - sx0 } else if li < sr1 { cell_w } else { 0.0 };
            if sw > 0.5 {
                row_box = row_box.child(
                    kui_ui::div(ui).absolute().left(sx0).top(0.5).bottom(0.5).w(sw).rounded(2.0)
                        .bg(p.brand_blue.with_alpha(if p.is_dark { 0.34 } else { 0.24 }))
                );
            }
        }

        var det_path: u8[..256] = "";
        var det_url: u8[>..] = [];
        var det_line: i64 = 1;
        let is_plain_runs = tl.run_len == 0 || (tl.run_len == 1 && tl.runs[0].fg == 0 && tl.runs[0].bg == 0 && tl.runs[0].flags == 0);
        let any_url = st.terminal_links && !tl.rev && tl.text.len > 8 && resource_opener::link_at(tl.text[..], -1, true, det_url);
        let any_link = st.terminal_links && !tl.rev && tl.text.len > 0 && terminal_pty::detect_file_link(tl.text[..], det_path, det_line);
        let has_link = is_plain_runs && any_link;
        if any_link || any_url { row_box = row_box.cursor_pointer(); }

        if tl.text.len == 0 {
            row_box = row_box.child(kui_ui::text_el(ui, " ").text_size(font_px).font_mono().text_color(p.ink));
        } else if has_link {
            // Highlight only the clickable `file:line(:col)` token in brand_blue with bottom underline
            var ls: i64 = -1;
            if det_path.len > 0 && det_path.len <= tl.text.len {
                for si in 0..(tl.text.len - det_path.len + 1) {
                    if tl.text[si..si + det_path.len] == det_path[..] { ls = si; break; }
                }
            }
            if ls >= 0 {
                var le = ls + det_path.len;
                while le < tl.text.len && (tl.text[le] == ':' || (tl.text[le] >= '0' && tl.text[le] <= '9')) {
                    le += 1;
                }
                row_box = row_box.cursor_pointer();
                if ls > 0 {
                    let pre_s = tl.text[0..ls];
                    row_box = row_box.child(kui_ui::text_el(ui, pre_s).w(gpu_host::measure_mono_width(font_px, pre_s)).flex_none().text_size(font_px).font_mono().text_color(p.ink).whitespace_nowrap());
                }
                let mid_s = tl.text[ls..le];
                let mid_w = gpu_host::measure_mono_width(font_px, mid_s);
                row_box = row_box.child(
                    kui_ui::div(ui).w(mid_w).flex_none().border_b_1().border_color(p.brand_blue).flex_row().items_center()
                        .child(kui_ui::text_el(ui, mid_s).w(mid_w).flex_none().text_size(font_px).font_mono().font_semibold().text_color(p.brand_blue).whitespace_nowrap())
                );
                if le < tl.text.len {
                    let post_s = tl.text[le..tl.text.len];
                    row_box = row_box.child(kui_ui::text_el(ui, post_s).w(gpu_host::measure_mono_width(font_px, post_s)).flex_none().text_size(font_px).font_mono().text_color(p.ink).whitespace_nowrap());
                }
            } else {
                let lw = gpu_host::measure_mono_width(font_px, tl.text[..]);
                row_box = row_box.cursor_pointer().child(
                    kui_ui::div(ui).w(lw).flex_none().border_b_1().border_color(p.brand_blue).flex_row().items_center()
                        .child(kui_ui::text_el(ui, tl.text[..]).w(lw).flex_none().text_size(font_px).font_mono().text_color(p.brand_blue).whitespace_nowrap())
                );
            }
        } else if tl.run_len > 0 {
            // Render per-span TrueColor FG + BG + Bold + Underline + Inverse runs with exact mono advance!
            var emitted: i64 = 0;
            for ri in tl.run_len {
                let r = tl.runs[ri];
                let rs: i64 = r.start;
                let r_end: i64 = r.end;
                let re: i64 = if r_end > tl.text.len { tl.text.len } else { r_end };
                if rs > emitted && rs <= tl.text.len {
                    let gap_s = tl.text[emitted..rs];
                    row_box = row_box.child(kui_ui::text_el(ui, gap_s).w(gpu_host::measure_mono_width(font_px, gap_s)).flex_none().text_size(font_px).font_mono().text_color(p.ink).whitespace_nowrap());
                }
                if re > rs {
                    let inv = (r.flags & terminal_pty::STYLE_INVERSE) != 0;
                    let raw_fg = packed_color_hsla(r.fg, p.ink, p);
                    let has_bg = r.bg != 0;
                    let raw_bg = if has_bg { packed_color_hsla(r.bg, p.bg_canvas, p) } else { kgpui::transparent_black() };
                    let fg = if inv { if has_bg { raw_bg } else { p.bg_canvas } } else { raw_fg };
                    let bg = if inv { raw_fg } else { raw_bg };
                    let seg_s = tl.text[rs..re];
                    let seg_w = gpu_host::measure_mono_width(font_px, seg_s);
                    var span_t = kui_ui::text_el(ui, seg_s).w(seg_w).flex_none().text_size(font_px).font_mono().text_color(fg).whitespace_nowrap();
                    if (r.flags & terminal_pty::STYLE_BOLD) != 0 { span_t = span_t.font_semibold(); }
                    if inv || has_bg || (r.flags & terminal_pty::STYLE_UNDERLINE) != 0 {
                        var wrap = kui_ui::div(ui).w(seg_w).flex_none().bg(bg).flex_row().items_center().child(span_t);
                        if (r.flags & terminal_pty::STYLE_UNDERLINE) != 0 {
                            wrap = wrap.border_b_1().border_color(fg);
                        }
                        row_box = row_box.child(wrap);
                    } else {
                        row_box = row_box.child(span_t);
                    }
                    emitted = re;
                }
            }
            if emitted < tl.text.len {
                let tail_s = tl.text[emitted..tl.text.len];
                row_box = row_box.child(kui_ui::text_el(ui, tail_s).w(gpu_host::measure_mono_width(font_px, tail_s)).flex_none().text_size(font_px).font_mono().text_color(p.ink).whitespace_nowrap());
            }
        } else {
            let fg = if tl.rev { p.bg_canvas } else { term_line_hsla(tl, p) };
            let bg = if tl.rev { p.ink } else { kgpui::transparent_black() };
            var tel = kui_ui::text_el(ui, tl.text[..]).text_size(font_px).font_mono().text_color(fg).whitespace_nowrap();
            if tl.bold { tel = tel.font_semibold(); }
            row_box = row_box.child(if tl.rev { kui_ui::div(ui).bg(bg).child(tel) } else { tel });
        }

        // Zero-width overlay terminal cursor + inline CJK IME preedit + candidate popup anchor!
        if is_cur && ts.cursor_visible {
            let tgt_col = if ts.cursor_col < 0 { 0 } else { ts.cursor_col };
            let c_byte, reached = terminal_pty::col_to_byte_off(tl.text[..], tgt_col);
            let extra_px: f32 = if tgt_col > reached { (tgt_col - reached) * cell_w } else { 0.0 };
            let cx = gpu_host::measure_mono_width(font_px, tl.text[0..c_byte]) + extra_px;
            let ime_txt = if focused { platform_adapter::ime_preedit_text() } else { "" };
            if ime_txt.len > 0 {
                let ime_w = max(cell_w, gpu_host::measure_mono_width(font_px, ime_txt) + 4.0);
                row_box = row_box.child(
                    kui_ui::div(ui).absolute().left(cx).top(0.0).bottom(0.0).w(ime_w)
                        .bg(p.bg_card).border_b_1().border_color(p.brand_blue).px_pad(2.0)
                        .flex_row().items_center()
                        .child(kui_ui::text_el(ui, ime_txt).text_size(font_px).font_mono().text_color(p.brand_blue).whitespace_nowrap())
                );
            } else if focused {
                row_box = row_box.child(
                    kui_ui::div(ui).absolute().left(cx).top(1.0).bottom(1.0).w(cell_w).rounded(1.5)
                        .bg(p.brand_blue.with_alpha(if caret_on { 0.42 } else { 0.22 })).border_1().border_color(p.brand_blue)
                );
            } else {
                row_box = row_box.child(
                    kui_ui::div(ui).absolute().left(cx).top(1.0).bottom(1.0).w(cell_w).rounded(1.5)
                        .border_1().border_color(p.ink_muted.with_alpha(0.65))
                );
            }
            if focused && !st.headless_mode && body_b.size.width > 20.0 {
                let nx = (body_b.origin.x + 12.0 + cx) as! i32;
                let ny = (body_b.origin.y + 8.0 + (li - start) * (row_h + 1.0)) as! i32;
                let nh = row_h as! i32;
                if nx != st.ime_caret_x || ny != st.ime_caret_y || nh != st.ime_caret_h {
                    st.ime_caret_x = nx;
                    st.ime_caret_y = ny;
                    st.ime_caret_h = nh;
                    st.ime_caret_dirty = true;
                }
            }
        }
        canvas = canvas.child(row_box);
    }

    if open_url.len > 0 {
        let _ = app_controller::open_resource_link(st, open_url[..], 0, 0, time::monotonic_ns() / 1000000);
    } else if jump_path.len > 0 {
        let _ = app_controller::open_resource_link(st, jump_path[..], jump_line, jump_col, time::monotonic_ns() / 1000000);
    }
    return canvas;
}

fn ci_has(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if needle.len > hay.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        var ok = true;
        for j in needle.len {
            let a = if hay[i + j] >= 'A' && hay[i + j] <= 'Z' { hay[i + j] + 32 } else { hay[i + j] };
            let b = if needle[j] >= 'A' && needle[j] <= 'Z' { needle[j] + 32 } else { needle[j] };
            if a != b { ok = false; break; }
        }
        if ok { return true; }
        i += 1;
    }
    return false;
}

fn short_term_title(raw: const u8[:], out: u8[..48]&) {
    out.clear();
    var s = trim(raw);
    while s.len > 1 && s[s.len - 1] == '/' { s = s[0..(s.len - 1)]; }
    if s.len == 0 { out.append("zsh"); return; }
    var last_slash: i64 = -1;
    for i in s.len {
        if s[i] == '/' && i + 1 < s.len { last_slash = i; }
    }
    let slice = if last_slash >= 0 && (s.len - last_slash - 1) > 0 {
        s[last_slash + 1..s.len]
    } else {
        s
    };
    let n = if slice.len > 20 { 20 } else { slice.len };
    out.append(slice[0..n]);
    if slice.len > 20 { out.append("..."); }
}

fn render_bottom_panel(
    ui: kui_ui::Ui&,
    st: app_controller::AppState&,
    now_ms: i64,
    bp_full_h: f32,
    bp_vis_h: f32,
    bp_hot: bool,
) -> kui_ui::El {
    let p = kense_theme::palette();

    let eid_tab_surf = kui_ui::eid_hash("kense-ide-bot-tabsurf");
    let eid_t_prob   = kui_ui::eid_hash("kense-ide-bot-prob");
    let eid_t_out    = kui_ui::eid_hash("kense-ide-bot-out");
    let eid_t_dbg    = kui_ui::eid_hash("kense-ide-bot-dbg");
    let eid_t_term   = kui_ui::eid_hash("kense-ide-bot-term");
    let eid_max      = kui_ui::eid_hash("kense-ide-bot-max");
    let eid_close    = kui_ui::eid_hash("kense-ide-bot-close");
    let eid_p_filt   = kui_ui::eid_hash("kense-ide-prob-filt");
    let eid_p_err    = kui_ui::eid_hash("kense-ide-prob-err");
    let eid_p_warn   = kui_ui::eid_hash("kense-ide-prob-warn");
    let eid_p_tbl    = kui_ui::eid_hash("kense-ide-prob-tbl");
    let eid_p_row    = kui_ui::eid_hash("kense-ide-prob-row");
    let eid_o_ch     = kui_ui::eid_hash("kense-ide-out-ch");
    let eid_o_filt   = kui_ui::eid_hash("kense-ide-out-filt");
    let eid_o_lock   = kui_ui::eid_hash("kense-ide-out-lock");
    let eid_o_clr    = kui_ui::eid_hash("kense-ide-out-clr");
    let eid_d_in     = kui_ui::eid_hash("kense-ide-dbg-in");
    let eid_d_clr    = kui_ui::eid_hash("kense-ide-dbg-clr");
    let eid_tm_new   = kui_ui::eid_hash("kense-ide-term-new");
    let eid_tm_prof  = kui_ui::eid_hash("kense-ide-term-prof");
    let eid_tm_split = kui_ui::eid_hash("kense-ide-term-split");
    let eid_tm_clr   = kui_ui::eid_hash("kense-ide-term-clr");
    let eid_tm_kill  = kui_ui::eid_hash("kense-ide-term-kill");
    let eid_tm_body  = kui_ui::eid_hash("kense-ide-term-body");
    let eid_tm_body2 = kui_ui::eid_hash("kense-ide-term-body2");
    let eid_tm_row1  = kui_ui::eid_hash("kense-ide-term-r1");
    let eid_tm_row2  = kui_ui::eid_hash("kense-ide-term-r2");
    let eid_tm_tab   = kui_ui::eid_hash("kense-ide-term-tab");
    let eid_tm_tsp   = kui_ui::eid_hash("kense-ide-term-tsp");
    let eid_tm_tkill = kui_ui::eid_hash("kense-ide-term-tkill");
    let eid_tm_find  = kui_ui::eid_hash("kense-ide-term-find");
    let eid_tm_fq    = kui_ui::eid_hash("kense-ide-term-fq");
    let eid_tm_case = kui_ui::eid_hash("kense-ide-term-fcase");
    let eid_tm_word = kui_ui::eid_hash("kense-ide-term-fword");
    let eid_tm_regex = kui_ui::eid_hash("kense-ide-term-fregex");
    let eid_tm_fprev = kui_ui::eid_hash("kense-ide-term-fprev");
    let eid_tm_fnext = kui_ui::eid_hash("kense-ide-term-fnext");
    let eid_tm_fclose = kui_ui::eid_hash("kense-ide-term-fclose");

    if ui.was_clicked(eid_t_prob) { st.ide_bottom_tab = app_controller::BOTTOM_TAB_PROBLEMS; }
    if ui.was_clicked(eid_t_out)  { st.ide_bottom_tab = app_controller::BOTTOM_TAB_OUTPUT; }
    if ui.was_clicked(eid_t_dbg)  { st.ide_bottom_tab = app_controller::BOTTOM_TAB_DEBUG_CONSOLE; st.active_input = app_controller::INPUT_DEBUG_CONSOLE; }
    if ui.was_clicked(eid_t_term) {
        st.ide_bottom_tab = app_controller::BOTTOM_TAB_TERMINAL;
        if st.term_sessions.len == 0 { let _ = app_controller::open_new_terminal(st, now_ms); }
        st.active_input = app_controller::INPUT_TERMINAL;
    }
    if ui.was_clicked(eid_max)   { st.ide_bottom_maximized = !st.ide_bottom_maximized; }
    if ui.was_clicked(eid_close) { st.ide_bottom_panel = false; st.ide_bottom_maximized = false; }
    if ui.was_clicked(eid_p_filt) { st.active_input = app_controller::INPUT_PROB_FILTER; }
    if ui.was_clicked(eid_p_err)  { app_controller::change_preference(st, preferences::PROBLEMS_SHOW_ERRORS, !st.problems_show_errors, 0); }
    if ui.was_clicked(eid_p_warn) { app_controller::change_preference(st, preferences::PROBLEMS_SHOW_WARNINGS, !st.problems_show_warnings, 0); }
    if ui.was_clicked(eid_p_tbl)  { app_controller::change_preference(st, preferences::PROBLEMS_TABLE_MODE, !st.problems_table_mode, 0); }
    if ui.was_clicked(eid_o_ch) { app_controller::cycle_output_channel(st); }
    if ui.was_clicked(eid_o_filt) { st.active_input = app_controller::INPUT_OUTPUT_FILTER; }
    if ui.was_clicked(eid_o_lock) {
        st.output_scroll_lock = !st.output_scroll_lock;
        st.frozen_log.clear();
        if st.output_scroll_lock {
            if st.output_channel == ide_state::OUT_CH_WINDOW { st.frozen_log.append(st.window_log.text[..]); }
            st.output_locked_len = if st.output_channel == ide_state::OUT_CH_WINDOW { st.frozen_log.len }
                                   else if st.output_channel == ide_state::OUT_CH_PREVIOUS { st.previous_log.len }
                                   else if st.output_channel == ide_state::OUT_CH_GIT { st.git_output_log.len }
                                   else if st.output_channel == ide_state::OUT_CH_UPDATER { st.update_error.len }
                                   else { st.k_tool_output.len };
        }
    }
    if ui.was_clicked(eid_o_clr) { app_controller::clear_output_channel(st); }
    if ui.was_clicked(eid_d_in)   { st.active_input = app_controller::INPUT_DEBUG_CONSOLE; }
    if ui.was_clicked(eid_d_clr)  { st.debug_console_log.clear(); }
    if ui.was_clicked(eid_tm_new) { let _ = app_controller::open_new_terminal(st, now_ms); }
    if ui.was_clicked(eid_tm_prof) {
        let pb = ui.bounds_of(eid_tm_prof);
        let mx: f32 = if pb.size.width > 4.0 { pb.origin.x - 160.0 } else { 780.0 };
        let my: f32 = if pb.size.height > 4.0 { pb.origin.y + pb.size.height + 4.0 } else { 520.0 };
        app_controller::open_context_menu(st, ide_state::CTX_TERM_PROFILE, mx, my, -1, now_ms);
    }
    if ui.was_clicked(eid_tm_split) { app_controller::toggle_split_terminal(st, now_ms); }
    if ui.was_clicked(eid_tm_clr) {
        let fti = app_controller::focused_term_idx(st);
        if fti >= 0 && fti < st.term_sessions.len {
            terminal_pty::feed_bytes(st.term_sessions[fti], "\x1b[3J\x1b[2J\x1b[H");
        }
    }
    if ui.was_clicked(eid_tm_kill) {
        let fti = app_controller::focused_term_idx(st);
        if fti >= 0 { app_controller::close_terminal_at(st, fti); st.term_focus_pane = 0; }
    }
    if ui.was_clicked(eid_tm_find) {
        st.term_find_open = !st.term_find_open;
        if st.term_find_open { st.active_input = app_controller::INPUT_TERM_FIND; }
        else { st.active_input = app_controller::INPUT_TERMINAL; }
    }
    if ui.was_clicked(eid_tm_fq) { st.active_input = app_controller::INPUT_TERM_FIND; }
    let toggle_case = ui.was_clicked(eid_tm_case);
    let toggle_word = ui.was_clicked(eid_tm_word);
    let toggle_regex = ui.was_clicked(eid_tm_regex);
    if st.term_find_open && (toggle_case || toggle_word || toggle_regex) {
        if toggle_case { st.term_find_match_case = !st.term_find_match_case; }
        if toggle_word { st.term_find_whole_word = !st.term_find_whole_word; }
        if toggle_regex { st.term_find_regex = !st.term_find_regex; }
        st.active_input = app_controller::INPUT_TERM_FIND;
        app_controller::refresh_term_find(st);
    }
    if ui.was_clicked(eid_tm_fprev) { app_controller::step_term_find(st, -1); }
    if ui.was_clicked(eid_tm_fnext) { app_controller::step_term_find(st, 1); }
    if ui.was_clicked(eid_tm_fclose) { st.term_find_open = false; st.active_input = app_controller::INPUT_TERMINAL; }
    if ui.was_right_clicked(eid_tm_body) {
        let mx: f32 = if ui.mouse_pos.x > 10.0 { ui.mouse_pos.x } else { 420.0 };
        let my: f32 = if ui.mouse_pos.y > 10.0 { ui.mouse_pos.y } else { 540.0 };
        st.term_focus_pane = 0;
        app_controller::open_context_menu(st, ide_state::CTX_TERM_BODY, mx, my, st.active_term_idx, now_ms);
    }
    if ui.was_right_clicked(eid_tm_body2) && st.term_split && st.term_split_idx >= 0 && st.term_split_idx < st.term_sessions.len {
        let mx: f32 = if ui.mouse_pos.x > 10.0 { ui.mouse_pos.x } else { 780.0 };
        let my: f32 = if ui.mouse_pos.y > 10.0 { ui.mouse_pos.y } else { 540.0 };
        st.term_focus_pane = 1;
        app_controller::open_context_menu(st, ide_state::CTX_TERM_BODY, mx, my, st.term_split_idx, now_ms);
    }
    if ui.was_clicked(eid_tm_body) {
        if st.term_sessions.len == 0 { let _ = app_controller::open_new_terminal(st, now_ms); }
        st.term_focus_pane = 0;
        st.active_input = app_controller::INPUT_TERMINAL;
    }
    if ui.was_clicked(eid_tm_body2) && st.term_split && st.term_split_idx >= 0 && st.term_split_idx < st.term_sessions.len {
        st.term_focus_pane = 1;
        st.active_input = app_controller::INPUT_TERMINAL;
    }
    for ti in st.term_sessions.len {
        let t_eid = kui_ui::eid_index(eid_tm_tab, ti);
        if ui.was_right_clicked(t_eid) {
            let tb = ui.bounds_of(t_eid);
            let mx: f32 = if ui.mouse_pos.x > 10.0 { ui.mouse_pos.x } else { tb.origin.x - 120.0 };
            let my: f32 = if ui.mouse_pos.y > 10.0 { ui.mouse_pos.y } else { tb.origin.y + 18.0 };
            app_controller::open_context_menu(st, ide_state::CTX_TERM_TAB, mx, my, ti, now_ms);
            break;
        }
        if ui.was_clicked(kui_ui::eid_index(eid_tm_tsp, ti)) {
            st.active_term_idx = ti;
            app_controller::toggle_split_terminal(st, now_ms);
            break;
        }
        if ui.was_clicked(kui_ui::eid_index(eid_tm_tkill, ti)) {
            app_controller::close_terminal_at(st, ti);
            break;
        }
        if ui.was_clicked(t_eid) {
            st.active_term_idx = ti;
            st.active_input = app_controller::INPUT_TERMINAL;
        }
    }
    for di in st.diagnostics.len {
        if ui.was_clicked(kui_ui::eid_index(eid_p_row, di)) {
            let d = st.diagnostics[di];
            app_controller::open_diagnostic(st, d);
        }
    }

    kense_motion::register_warm_tooltip(ui, eid_p_tbl, kense_theme::tr(st.zh, "View as Table / Tree", "切换表格 / 分组视图"), 2);
    kense_motion::register_warm_tooltip(ui, eid_o_lock, kense_theme::tr(st.zh, "Toggle Output Scroll Lock", "切换输出滚动锁定"), 2);
    kense_motion::register_warm_tooltip(ui, eid_tm_new, kense_theme::tr(st.zh, "New Terminal", "新建终端"), 2);
    kense_motion::register_warm_tooltip(ui, eid_tm_prof, kense_theme::tr(st.zh, "Launch Profile...", "选择终端配置文件..."), 2);
    kense_motion::register_warm_tooltip(ui, eid_tm_split, kense_theme::tr(st.zh, "Split Terminal", "拆分终端"), 2);
    kense_motion::register_warm_tooltip(ui, eid_tm_kill, kense_theme::tr(st.zh, "Kill Terminal", "终止当前终端"), 2);
    kense_motion::register_warm_tooltip(ui, eid_max, if st.ide_bottom_maximized { kense_theme::tr(st.zh, "Restore Panel Size", "还原面板大小") } else { kense_theme::tr(st.zh, "Maximize Panel Size", "最大化面板") }, 2);
    kense_motion::register_warm_tooltip(ui, eid_close, kense_theme::tr(st.zh, "Close Panel", "关闭面板"), 2);

    // Tab strip with KUI sliding `pro_underline_indicator`!
    var prob_cnt: u8[..12] = "";
    if st.diagnostics.len > 0 { format(prob_cnt, st.diagnostics.len); }
    let active_tab_eid = if st.ide_bottom_tab == app_controller::BOTTOM_TAB_PROBLEMS { eid_t_prob }
                         else if st.ide_bottom_tab == app_controller::BOTTOM_TAB_OUTPUT { eid_t_out }
                         else if st.ide_bottom_tab == app_controller::BOTTOM_TAB_DEBUG_CONSOLE { eid_t_dbg }
                         else { eid_t_term };

    let tabs_left = kui_ui::div(ui).id_u64(eid_tab_surf).relative().h(32.0).flex_none().flex_row().items_center().gap(10.0)
        .child(kui::pro_underline_indicator(ui, eid_tab_surf, active_tab_eid, 2.0, p.brand_blue))
        .child(
            kui_ui::div(ui).id_u64(eid_t_prob).h(32.0).flex_none().cursor_pointer()
                .flex_row().items_center().gap(5.0)
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "PROBLEMS", "问题")).text_size(11.5).font_semibold().text_color(if st.ide_bottom_tab == app_controller::BOTTOM_TAB_PROBLEMS { p.ink } else { p.ink_muted }).truncate())
                .child(
                    if prob_cnt.len > 0 {
                        kui_ui::div(ui).h(15.0).px_pad(5.0).flex_none().rounded_full().bg(p.bg_active).flex_row().items_center()
                            .child(kui_ui::text_el(ui, prob_cnt[..]).text_size(10.0).text_color(p.ink))
                    } else {
                        kui_ui::div(ui).hidden()
                    }
                )
        )
        .child(
            kui_ui::div(ui).id_u64(eid_t_out).h(32.0).flex_none().cursor_pointer()
                .flex_row().items_center()
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "OUTPUT", "输出")).text_size(11.5).font_semibold().text_color(if st.ide_bottom_tab == app_controller::BOTTOM_TAB_OUTPUT { p.ink } else { p.ink_muted }).truncate())
        )
        .child(
            kui_ui::div(ui).id_u64(eid_t_dbg).h(32.0).flex_none().cursor_pointer()
                .flex_row().items_center()
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "DEBUG CONSOLE", "调试控制台")).text_size(11.5).font_semibold().text_color(if st.ide_bottom_tab == app_controller::BOTTOM_TAB_DEBUG_CONSOLE { p.ink } else { p.ink_muted }).truncate())
        )
        .child(
            kui_ui::div(ui).id_u64(eid_t_term).h(32.0).flex_none().cursor_pointer()
                .flex_row().items_center()
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "TERMINAL", "终端")).text_size(11.5).font_semibold().text_color(if st.ide_bottom_tab == app_controller::BOTTOM_TAB_TERMINAL { p.ink } else { p.ink_muted }).truncate())
        );

    // Per-tab right toolbar actions
    var actions_right = kui_ui::div(ui).flex_none().flex_row().items_center().gap(4.0);
    if st.ide_bottom_tab == app_controller::BOTTOM_TAB_PROBLEMS {
        actions_right = actions_right
            .child(
                kui_ui::div(ui).id_u64(eid_p_filt).w(150.0).h(22.0).px_pad(7.0).rounded(4.0).cursor_text()
                    .bg(p.bg_composer_in).border_1().border_color(if st.active_input == app_controller::INPUT_PROB_FILTER { p.brand_blue } else { p.border })
                    .flex_row().items_center()
                    .child(kui_ui::text_el(ui, if st.problems_filter.len > 0 { st.problems_filter[..] } else { kense_theme::tr(st.zh, "Filter problems...", "筛选问题...") }).text_size(11.0).text_color(if st.problems_filter.len > 0 { p.ink } else { p.ink_faint }).truncate())
            )
            .child(
                kui_ui::div(ui).id_u64(eid_p_err).h(20.0).px_pad(6.0).rounded(4.0).cursor_pointer()
                    .bg(if st.problems_show_errors { p.red.with_alpha(0.18) } else { kgpui::transparent_black() }).flex_row().items_center()
                    .child(kui_ui::text_el(ui, "E").text_size(10.5).font_bold().text_color(if st.problems_show_errors { p.red } else { p.ink_faint }))
            )
            .child(
                kui_ui::div(ui).id_u64(eid_p_warn).h(20.0).px_pad(6.0).rounded(4.0).cursor_pointer()
                    .bg(if st.problems_show_warnings { p.amber.with_alpha(0.18) } else { kgpui::transparent_black() }).flex_row().items_center()
                    .child(kui_ui::text_el(ui, "W").text_size(10.5).font_bold().text_color(if st.problems_show_warnings { p.amber } else { p.ink_faint }))
            )
            .child(
                kui_ui::div(ui).id_u64(eid_p_tbl).size(22.0).rounded(4.0).cursor_pointer()
                    .bg(if st.problems_table_mode { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                    .flex_row().items_center().justify_center()
                    .child(kui::pro_icon(ui, kui::ProIcon.Grid, 11.5, if st.problems_table_mode { p.brand_blue } else { p.ink_muted }))
            );
    } else if st.ide_bottom_tab == app_controller::BOTTOM_TAB_OUTPUT {
        let ch_lbl = if st.output_channel == ide_state::OUT_CH_WINDOW { kense_theme::tr(st.zh, "Log (Window)", "日志（窗口）") }
                     else if st.output_channel == ide_state::OUT_CH_PREVIOUS { kense_theme::tr(st.zh, "Log (Previous)", "日志（上次）") }
                     else if st.output_channel == ide_state::OUT_CH_GIT { "Git" }
                     else if st.output_channel == ide_state::OUT_CH_UPDATER { "Updater" }
                     else { "K Toolchain" };
        actions_right = actions_right
            .child(
                kui_ui::div(ui).id_u64(eid_o_filt).w(130.0).h(22.0).px_pad(7.0).rounded(4.0).cursor_text()
                    .bg(p.bg_composer_in).border_1().border_color(if st.active_input == app_controller::INPUT_OUTPUT_FILTER { p.brand_blue } else { p.border })
                    .flex_row().items_center()
                    .child(kui_ui::text_el(ui, if st.output_filter.len > 0 { st.output_filter[..] } else { kense_theme::tr(st.zh, "Filter output...", "筛选输出...") }).text_size(11.0).text_color(if st.output_filter.len > 0 { p.ink } else { p.ink_faint }).truncate())
            )
            .child(
                kui_ui::div(ui).id_u64(eid_o_ch).h(22.0).px_pad(8.0).rounded(4.0).cursor_pointer()
                    .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border).flex_row().items_center().gap(4.0)
                    .child(kui_ui::text_el(ui, ch_lbl).text_size(11.0).text_color(p.ink_secondary))
                    .child(kui::pro_icon(ui, kui::ProIcon.ChevronDown, 10.0, p.ink_muted))
            )
            .child(
                kui_ui::div(ui).id_u64(eid_o_lock).size(22.0).rounded(4.0).cursor_pointer()
                    .bg(if st.output_scroll_lock { p.brand_blue.with_alpha(0.18) } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                    .flex_row().items_center().justify_center()
                    .child(kui::pro_icon(ui, kui::ProIcon.Lock, 11.5, if st.output_scroll_lock { p.brand_blue } else { p.ink_muted }))
            )
            .child(
                kui_ui::div(ui).id_u64(eid_o_clr).size(22.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                    .flex_row().items_center().justify_center()
                    .child(kui::pro_icon(ui, kui::ProIcon.Refresh, 11.5, p.ink_muted))
            );
    } else if st.ide_bottom_tab == app_controller::BOTTOM_TAB_DEBUG_CONSOLE {
        actions_right = actions_right.child(
            kui_ui::div(ui).id_u64(eid_d_clr).h(20.0).px_pad(6.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                .flex_row().items_center()
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Clear", "清空")).text_size(11.0).text_color(p.ink_muted))
        );
    } else if st.ide_bottom_tab == app_controller::BOTTOM_TAB_TERMINAL {
        if st.term_sessions.len == 1 && st.active_term_idx == 0 {
            var short_t: u8[..48] = "";
            short_term_title(st.term_sessions[0].title[..], short_t);
            actions_right = actions_right.child(
                kui_ui::div(ui).h(22.0).max_w(124.0).px_pad(7.0).rounded(4.0).bg(p.bg_hover.with_alpha(0.6))
                    .overflow_hidden().flex_row().items_center().gap(5.0)
                    .child(kui::pro_icon(ui, kui::ProIcon.Terminal, 11.0, p.ink_muted))
                    .child(kui_ui::text_el(ui, short_t[..]).text_size(11.0).font_medium().text_color(p.ink_secondary).truncate())
            );
        }
        actions_right = actions_right
            .child(
                kui_ui::div(ui).id_u64(eid_tm_find).size(22.0).rounded(4.0).cursor_pointer()
                    .bg(if st.term_find_open { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                    .flex_row().items_center().justify_center()
                    .child(kui::pro_icon(ui, kui::ProIcon.Search, 11.5, if st.term_find_open { p.ink } else { p.ink_muted }))
            )
            .child(
                // Split `+ | ▾` Terminal Launch Profile button!
                kui_ui::div(ui).h(22.0).rounded(4.0).border_1().border_color(p.border.with_alpha(0.6)).flex_row().items_center().overflow_hidden()
                    .child(
                        kui_ui::div(ui).id_u64(eid_tm_new).w(22.0).h_full().cursor_pointer().hover_bg(p.bg_hover)
                            .flex_row().items_center().justify_center()
                            .child(kui::pro_icon(ui, kui::ProIcon.Plus, 12.0, p.ink_muted))
                    )
                    .child(kui_ui::div(ui).w(1.0).h(12.0).bg(p.border))
                    .child(
                        kui_ui::div(ui).id_u64(eid_tm_prof).w(16.0).h_full().cursor_pointer().hover_bg(p.bg_hover)
                            .flex_row().items_center().justify_center()
                            .child(kui::pro_icon(ui, kui::ProIcon.ChevronDown, 9.5, p.ink_muted))
                    )
            )
            .child(
                kui_ui::div(ui).id_u64(eid_tm_split).size(22.0).rounded(4.0).cursor_pointer()
                    .bg(if st.term_split { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                    .flex_row().items_center().justify_center()
                    .child(kui::pro_icon(ui, kui::ProIcon.SidebarRight, 12.0, if st.term_split { p.ink } else { p.ink_muted }))
            )
            .child(
                kui_ui::div(ui).id_u64(eid_tm_clr).size(22.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                    .flex_row().items_center().justify_center()
                    .child(kui::pro_icon(ui, kui::ProIcon.Refresh, 11.5, p.ink_muted))
            )
            .child(
                kui_ui::div(ui).id_u64(eid_tm_kill).size(22.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                    .flex_row().items_center().justify_center()
                    .child(kui::pro_icon(ui, kui::ProIcon.Minus, 13.0, p.ink_muted))
            );
    }

    actions_right = actions_right
        .child(
            kui_ui::div(ui).id_u64(eid_max).size(22.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                .flex_row().items_center().justify_center()
                .child(kui::pro_icon(ui, if st.ide_bottom_maximized { kui::ProIcon.ChevronDown } else { kui::ProIcon.ChevronUp }, 12.5, p.ink_muted))
        )
        .child(
            kui_ui::div(ui).id_u64(eid_close).size(22.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                .flex_row().items_center().justify_center()
                .child(kui::pro_icon(ui, kui::ProIcon.Close, 12.0, p.ink_muted))
        );

    // Tab body
    var body = kui_ui::div(ui).w_full().flex_1().overflow_hidden().flex_col();
    if st.ide_bottom_tab == app_controller::BOTTOM_TAB_PROBLEMS {
        let eid_p_grp = kui_ui::eid_hash("kense-ide-prob-grp");
        var list = kui_ui::div(ui).w_full().flex_1().overflow_y_scroll().p(8.0).flex_col().gap(2.0);
        var shown: i64 = 0;
        if st.problems_table_mode {
            list = list.child(
                kui_ui::div(ui).w_full().h(22.0).px_pad(6.0).border_b_1().border_color(p.border).flex_row().items_center().justify_between().gap(10.0)
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Message", "描述")).text_size(10.5).font_semibold().text_color(p.ink_faint))
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "File : Line", "文件 : 行号")).text_size(10.5).font_semibold().text_color(p.ink_faint))
            );
            for di in st.diagnostics.len {
                let d = st.diagnostics[di];
                if d.severity == 2 && !st.problems_show_errors { continue; }
                if d.severity != 2 && !st.problems_show_warnings { continue; }
                if st.problems_filter.len > 0 && !ci_has(d.message[..], st.problems_filter[..]) && !ci_has(d.file[..], st.problems_filter[..]) {
                    continue;
                }
                var loc: u8[..160] = "";
                loc.append(d.file[..]); loc.push(':'); format(loc, d.line);
                let peid = kui_ui::eid_index(eid_p_row, di);
                list = list.child(
                    kense_motion::tactile_row(ui, peid, p.is_dark,
                        kui_ui::div(ui).id_u64(peid)
                            .w_full().py_pad(3.0).px_pad(6.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover)
                            .flex_row().items_center().justify_between().gap(10.0)
                            .child(
                                kui_ui::div(ui).flex_row().items_center().gap(7.0).flex_1().overflow_hidden()
                                    .child(kui_ui::div(ui).size(7.0).rounded_full().flex_none().bg(if d.severity == 2 { p.red } else { p.amber }))
                                    .child(kense_theme::render_file_icon(ui, d.file[..], 12.0, p, p.ink))
                                    .child(kui_ui::text_el(ui, d.message[..]).text_size(12.0).text_color(p.ink).truncate())
                            )
                            .child(kui_ui::text_el(ui, loc[..]).text_size(11.0).font_mono().text_color(p.ink_muted))
                    )
                );
                shown += 1;
            }
        } else {
            // File-grouped collapsible Problems tree (aligned with Rust KStudio!)
            var pfiles: u8[..256][>..] = [];
            var pcnts: i64[>..] = [];
            for di in st.diagnostics.len {
                let d = st.diagnostics[di];
                if d.severity == 2 && !st.problems_show_errors { continue; }
                if d.severity != 2 && !st.problems_show_warnings { continue; }
                if st.problems_filter.len > 0 && !ci_has(d.message[..], st.problems_filter[..]) && !ci_has(d.file[..], st.problems_filter[..]) {
                    continue;
                }
                var found: i64 = -1;
                for g in pfiles.len { if pfiles[g][..] == d.file[..] { found = g; break; } }
                if found >= 0 { pcnts[found] += 1; }
                else if pfiles.len < 48 {
                    var fb: u8[..256] = "";
                    let n = if d.file.len > 256 { 256 } else { d.file.len };
                    fb.append(d.file[0..n]);
                    pfiles.push(fb);
                    pcnts.push(1);
                }
            }
            for g in pfiles.len {
                let geid = kui_ui::eid_index(eid_p_grp, g);
                let pf = pfiles[g][..];
                var col_idx: i64 = -1;
                for ci in st.problems_collapsed_files.len {
                    if st.problems_collapsed_files[ci][..] == pf { col_idx = ci; break; }
                }
                if ui.was_clicked(geid) {
                    if col_idx >= 0 {
                        for j in (col_idx + 1)..st.problems_collapsed_files.len { st.problems_collapsed_files[j - 1] = st.problems_collapsed_files[j]; }
                        st.problems_collapsed_files.resize(st.problems_collapsed_files.len - 1);
                        col_idx = -1;
                    } else if st.problems_collapsed_files.len < 48 {
                        st.problems_collapsed_files.push(pfiles[g]);
                        col_idx = st.problems_collapsed_files.len - 1;
                    }
                }
                let is_col = col_idx >= 0;
                var cb: u8[..12] = ""; format(cb, pcnts[g]);
                list = list.child(
                    kui_ui::div(ui).id_u64(geid).w_full().h(23.0).px_pad(6.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                        .flex_row().items_center().justify_between().gap(6.0)
                        .child(
                            kui_ui::div(ui).flex_row().items_center().gap(6.0).flex_1().overflow_hidden()
                                .child(kui::pro_icon(ui, if is_col { kui::ProIcon.ChevronRight } else { kui::ProIcon.ChevronDown }, 10.5, p.ink_muted))
                                .child(kense_theme::render_file_icon(ui, pf, 12.5, p, p.ink))
                                .child(kui_ui::text_el(ui, pf).text_size(12.0).font_medium().text_color(p.ink).truncate())
                        )
                        .child(
                            kui_ui::div(ui).h(15.0).px_pad(5.0).rounded_full().bg(p.bg_active).flex_row().items_center()
                                .child(kui_ui::text_el(ui, cb[..]).text_size(10.0).text_color(p.ink_muted))
                        )
                );
                if is_col { shown += pcnts[g]; continue; }
                for di in st.diagnostics.len {
                    let d = st.diagnostics[di];
                    if d.file[..] != pf { continue; }
                    if d.severity == 2 && !st.problems_show_errors { continue; }
                    if d.severity != 2 && !st.problems_show_warnings { continue; }
                    if st.problems_filter.len > 0 && !ci_has(d.message[..], st.problems_filter[..]) && !ci_has(d.file[..], st.problems_filter[..]) {
                        continue;
                    }
                    var ln_b: u8[..16] = "[Ln "; format(ln_b, d.line); ln_b.push(']');
                    let peid = kui_ui::eid_index(eid_p_row, di);
                    list = list.child(
                        kense_motion::tactile_row(ui, peid, p.is_dark,
                            kui_ui::div(ui).id_u64(peid)
                                .w_full().py_pad(2.5).pl(24.0).pr(6.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                                .flex_row().items_center().justify_between().gap(10.0)
                                .child(
                                    kui_ui::div(ui).flex_row().items_center().gap(7.0).flex_1().overflow_hidden()
                                        .child(kui_ui::div(ui).size(7.0).rounded_full().flex_none().bg(if d.severity == 2 { p.red } else { p.amber }))
                                        .child(kui_ui::text_el(ui, d.message[..]).text_size(12.0).text_color(p.ink).truncate())
                                )
                                .child(kui_ui::text_el(ui, ln_b[..]).text_size(11.0).font_mono().text_color(p.ink_faint))
                        )
                    );
                    shown += 1;
                }
            }
        }
        if shown == 0 {
            list = list.child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "No problems detected in workspace.", "当前工作区未检测到语法或证明错误。")).text_size(12.5).text_color(p.ink_muted).p(4.0));
        }
        body = body.child(list);
    } else if st.ide_bottom_tab == app_controller::BOTTOM_TAB_OUTPUT {
        let is_log = st.output_channel == ide_state::OUT_CH_WINDOW || st.output_channel == ide_state::OUT_CH_PREVIOUS;
        let raw_out = if st.output_channel == ide_state::OUT_CH_WINDOW {
            if st.output_scroll_lock { st.frozen_log[..] } else { st.window_log.text[..] }
        } else if st.output_channel == ide_state::OUT_CH_PREVIOUS {
            st.previous_log[..]
        } else if st.output_channel == ide_state::OUT_CH_GIT {
            if st.git_output_log.len > 0 { st.git_output_log[..] } else { kense_theme::tr(st.zh, "Git channel ready.", "Git 输出通道已就绪。") }
        } else if st.output_channel == ide_state::OUT_CH_UPDATER {
            if st.update_error.len > 0 { st.update_error[..] } else { kense_theme::tr(st.zh, "GitHub Releases updater idle.", "更新服务空闲。") }
        } else if st.k_tool_running {
            kense_theme::tr(st.zh, "Running K toolchain...", "正在运行 K 工具链...")
        } else if st.k_tool_output.len > 0 {
            st.k_tool_output[..]
        } else {
            kense_theme::tr(st.zh, "Run `k check` or `k verify` to inspect compiler & prover output.", "运行 `k check` 或 `k verify` 查看编译器与证明器输出。")
        };
        let locked_end = ide_state::output_lock_end(st.output_scroll_lock, st.output_locked_len, raw_out.len);
        let out_txt = if locked_end < raw_out.len { raw_out[0..text_buffer::snap_utf8_boundary(raw_out, locked_end)] } else { raw_out };
        var out_col = kui_ui::div(ui).w_full().flex_1().overflow_y_scroll().p(10.0).flex_col().gap(1.5);
        if st.output_scroll_lock {
            out_col = out_col.child(
                kui_ui::text_el(ui, kense_theme::tr(st.zh, "[Scroll Lock Enabled — output frozen]", "[已启用滚动锁定 — 输出已冻结]")).text_size(10.5).font_mono().text_color(p.brand_blue)
            );
        }
        let eid_out_line = kui_ui::eid_hash("kense-out-line");
        var out_jump_path: u8[>..] = [];
        var out_jump_col: i64 = 0;
        var out_jump_line: i64 = 1;
        var pos: i64 = 0;
        var line_idx: i64 = 0;
        var matched: i64 = 0;
        while pos < out_txt.len && matched < 240 {
            var end = pos;
            while end < out_txt.len && out_txt[end] != '\n' { end += 1; }
            let row_s = out_txt[pos..end];
            if st.output_filter.len == 0 || ci_has(row_s, st.output_filter[..]) {
                var lp: u8[..256] = "";
                var lln: i64 = 1;
                var column: i64 = 0;
                var uri: u8[>..] = [];
                let has_uri = !is_log && resource_opener::link_at(row_s, -1, true, uri);
                let is_lnk = has_uri || (!is_log && row_s.len > 0 && terminal_pty::detect_file_location(row_s, lp, lln, column));
                let leid = kui_ui::eid_index(eid_out_line, line_idx);
                if is_lnk && ui.was_clicked(leid) {
                    out_jump_path.clear();
                    out_jump_path.append(if has_uri { uri[..] } else { lp[..] });
                    out_jump_col = column;
                    out_jump_line = lln;
                }
                if is_lnk {
                    out_col = out_col.child(
                        kui_ui::div(ui).id_u64(leid).w_full().rounded(3.0).cursor_pointer().hover_bg(p.bg_hover)
                            .child(kui_ui::text_el(ui, row_s).text_size(12.0).font_mono().text_color(p.brand_blue))
                    );
                } else {
                    out_col = out_col.child(kui_ui::text_el(ui, if row_s.len > 0 { row_s } else { " " }).text_size(12.0).font_mono().text_color(p.ink_secondary));
                }
                matched += 1;
            }
            line_idx += 1;
            pos = end + 1;
        }
        if matched == 0 && st.output_filter.len > 0 {
            out_col = out_col.child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "No output lines match filter.", "无匹配筛选条件的输出行。")).text_size(12.0).text_color(p.ink_faint));
        }
        if out_jump_path.len > 0 {
            let _ = app_controller::open_resource_link(st, out_jump_path[..], out_jump_line, out_jump_col, now_ms);
        }
        body = body.child(out_col);
    } else if st.ide_bottom_tab == app_controller::BOTTOM_TAB_DEBUG_CONSOLE {
        let caret_on = st.headless_mode || kense_motion::caret_visible(now_ms);
        body = body
            .child(
                kui_ui::div(ui).w_full().flex_1().overflow_y_scroll().p(10.0)
                    .child(kui_ui::text_el(ui, if st.debug_console_log.len > 0 { st.debug_console_log[..] } else { kense_theme::tr(st.zh, "Debug Console ready. Type `check`, `verify`, `run`, or `clear`.", "调试控制台已就绪。输入 `check`、`verify`、`run` 或 `clear`。") }).text_size(12.0).font_mono().text_color(p.ink_secondary))
            )
            .child(
                kui_ui::div(ui).id_u64(eid_d_in).w_full().h(28.0).px_pad(10.0).border_t_1().border_color(p.border)
                    .bg(p.bg_composer_in).cursor_text().flex_row().items_center().gap(6.0)
                    .child(kui::pro_icon(ui, kui::ProIcon.ChevronRight, 12.0, p.brand_blue))
                    .child(kense_theme::field_content(ui, st.debug_console_input[..], kense_theme::tr(st.zh, "Evaluate expression in debugger (or check/verify/run)...", "在调试器中求值表达式（或输入 check/verify/run）..."), st.active_input == app_controller::INPUT_DEBUG_CONSOLE && caret_on, 12.0, p.ink, p.ink_faint, true))
            );
    } else {
        // Real Pure-K POSIX PTY Interactive Terminal (2D VT100/xterm grid + alt screen + split terminal)
        let term_focused = st.active_input == app_controller::INPUT_TERMINAL;
        app_controller::sync_term_find(st);
        let caret_on = !st.terminal_blink || st.headless_mode || kense_motion::caret_visible(now_ms);
        let eff_panel_h: f32 = if st.ide_bottom_maximized { bp_vis_h } else { bp_full_h };
        let fallback_height: f32 = if st.terminal_font_size == 0 { 17.5 } else { st.terminal_font_size + 5.0 };
        let vis_rows_raw: i64 = ((eff_panel_h - 48.0) / fallback_height) as! i64;
        let vis_rows: i64 = if vis_rows_raw < 6 { 6 } else if vis_rows_raw > 40 { 40 } else { vis_rows_raw };
        let vis_cols: i64 = if st.term_split { 58 } else { 112 };

        var panes = kui_ui::div(ui).flex_1().h_full().relative().flex_row().overflow_hidden();
        if st.active_term_idx >= 0 && st.active_term_idx < st.term_sessions.len {
            let act_i = st.active_term_idx;
            let sp_i = st.term_split_idx;
            let split_active = st.term_split && sp_i >= 0 && sp_i < st.term_sessions.len && sp_i != act_i;
            let left_foc = term_focused && (!split_active || st.term_focus_pane == 0);
            let right_foc = term_focused && split_active && st.term_focus_pane == 1;
            panes = panes.child(render_single_terminal(
                ui, st, act_i, eid_tm_body, eid_tm_row1, p, left_foc, left_foc && caret_on, vis_rows, vis_cols,
            ));
            if split_active {
                panes = panes.child(
                    kui_ui::div(ui).flex_1().h_full().border_l_1().border_color(if right_foc { p.brand_blue } else { p.border_strong }).flex_row().overflow_hidden()
                        .child(render_single_terminal(
                            ui, st, sp_i, eid_tm_body2, eid_tm_row2, p, right_foc, right_foc && caret_on, vis_rows, vis_cols,
                        ))
                );
            }
            if st.term_find_open {
                var tcnt: u8[..20] = "";
                if st.term_find_rows.len > 0 {
                    format(tcnt, st.term_find_idx + 1);
                    tcnt.push('/');
                    format(tcnt, st.term_find_rows.len);
                } else if st.term_find_query.len > 0 {
                    tcnt.append("0/0");
                }
                panes = panes.child(
                    kui_ui::div(ui).absolute().z_index(35).top(6.0).right(10.0).w(348.0).h(28.0).px_pad(6.0)
                        .rounded(6.0).bg(p.bg_card).border_1().border_color(p.border_strong).shadow_lg()
                        .flex_row().items_center().gap(4.0)
                        .child(
                            kui_ui::div(ui).id_u64(eid_tm_fq).flex_1().h(20.0).px_pad(5.0).rounded(4.0).cursor_text()
                                .bg(p.bg_composer_in).border_1().border_color(if st.active_input == app_controller::INPUT_TERM_FIND { p.brand_blue } else { p.border })
                                .flex_row().items_center()
                                .child(kense_theme::field_content(ui, st.term_find_query[..], kense_theme::tr(st.zh, "Find in terminal", "终端查找"), st.active_input == app_controller::INPUT_TERM_FIND && caret_on, 11.0, p.ink, p.ink_faint))
                        )
                        .child(term_find_option(ui, eid_tm_case, "Aa", st.term_find_match_case, p))
                        .child(term_find_option(ui, eid_tm_word, "ab", st.term_find_whole_word, p))
                        .child(term_find_option(ui, eid_tm_regex, ".*", st.term_find_regex, p))
                        .child(kui_ui::text_el(ui, tcnt[..]).text_size(10.5).text_color(p.ink_muted))
                        .child(kui_ui::div(ui).id_u64(eid_tm_fprev).size(18.0).rounded(3.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.ChevronUp, 11.0, p.ink_muted)))
                        .child(kui_ui::div(ui).id_u64(eid_tm_fnext).size(18.0).rounded(3.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.ChevronDown, 11.0, p.ink_muted)))
                        .child(kui_ui::div(ui).id_u64(eid_tm_fclose).size(18.0).rounded(3.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Close, 10.0, p.ink_muted)))
                );
            }
        } else {
            panes = panes.child(
                kui_ui::div(ui).id_u64(eid_tm_body).flex_1().h_full().bg(p.bg_canvas).cursor_text().px_pad(12.0).py_pad(8.0)
                    .child(
                        kui_ui::text_el(ui, kense_theme::tr(st.zh, "Click here or press + to start a live zsh/bash PTY terminal.", "点击此处或按 + 启动交互式 zsh/bash 终端。"))
                            .text_size(12.5).font_mono().text_color(p.ink_muted)
                    )
            );
        }

        var row = kui_ui::div(ui).w_full().flex_1().flex_row().overflow_hidden().child(panes);
        // Auto-hide right session list when only 1 terminal exists (aligned with Rust KStudio 06_bottom_panel.png!)
        if st.term_sessions.len > 1 {
            var tlist = kui_ui::div(ui).w(146.0).h_full().flex_none().bg(p.bg_card_pane).border_l_1().border_color(p.border)
                .p(6.0).flex_col().gap(2.0);
            for ti in st.term_sessions.len {
                let act = ti == st.active_term_idx;
                let t_eid = kui_ui::eid_index(eid_tm_tab, ti);
                let sp_eid = kui_ui::eid_index(eid_tm_tsp, ti);
                let kl_eid = kui_ui::eid_index(eid_tm_tkill, ti);
                let t_hot = ui.is_hovered(t_eid) || ui.is_hovered(sp_eid) || ui.is_hovered(kl_eid);
                let a_op = kense_motion::hover_reveal_opacity(ui, kui_ui::eid_index(kui_ui::eid_hash("kense-tm-rop"), ti), t_hot);
                var tlbl: u8[..48] = "";
                tlbl.append(st.term_sessions[ti].title[..]);
                tlbl.push(' ');
                format(tlbl, ti + 1);
                if !st.term_sessions[ti].alive {
                    tlbl.append(" [");
                    format(tlbl, st.term_sessions[ti].last_exit_code);
                    tlbl.push(']');
                }
                tlist = tlist.child(
                    kense_motion::tactile_row(ui, t_eid, p.is_dark,
                        kui_ui::div(ui).id_u64(t_eid)
                            .w_full().h(24.0).px_pad(6.0).rounded(5.0).cursor_pointer()
                            .bg(if act { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                            .flex_row().items_center().justify_between().gap(4.0)
                            .child(
                                kui_ui::div(ui).flex_row().items_center().gap(6.0).flex_1().overflow_hidden()
                                    .child(kui::pro_icon(ui, kui::ProIcon.Terminal, 12.0, if act { p.brand_blue } else { p.ink_muted }))
                                    .child(kui_ui::text_el(ui, tlbl[..]).text_size(11.5).text_color(if act { p.ink } else { p.ink_secondary }).truncate())
                            )
                            .child(
                                if a_op > 0.02 {
                                    kui_ui::div(ui).opacity(a_op).flex_row().items_center().gap(1.0).flex_none()
                                        .child(kui_ui::div(ui).id_u64(sp_eid).size(17.0).rounded(3.0).cursor_pointer().hover_bg(p.bg_active).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.SidebarRight, 10.0, p.ink_muted)))
                                        .child(kui_ui::div(ui).id_u64(kl_eid).size(17.0).rounded(3.0).cursor_pointer().hover_bg(p.red.with_alpha(0.18)).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Close, 9.5, p.ink_muted)))
                                } else {
                                    kui_ui::div(ui).hidden()
                                }
                            )
                    )
                );
            }
            row = row.child(tlist);
        }
        body = body.child(row);
    }

    // Full-viewport maximize (no hardcoded 460px ceiling!)
    let eff_h = bp_vis_h;
    let inner_h = if st.ide_bottom_maximized { bp_vis_h } else { bp_full_h };

    let inner = kui_ui::div(ui)
        .w_full().h(inner_h).flex_none().bg(p.bg_card_pane).relative()
        .flex_col()
        .child(
            kui_ui::div(ui).w_full().h(32.0).px_pad(12.0).border_b_1().border_color(p.border)
                .overflow_hidden().flex_row().items_center().justify_between().gap(8.0)
                .child(tabs_left)
                .child(actions_right)
        )
        .child(body)
        .child(
            if bp_hot {
                kui_ui::div(ui).absolute().left(0.0).right(0.0).top(0.0).h(2.0).bg(p.brand_blue)
            } else {
                kui_ui::div(ui).hidden()
            }
        );

    kui_ui::div(ui).w_full().h(eff_h).flex_none().overflow_hidden().flex_col().child(inner)
}
