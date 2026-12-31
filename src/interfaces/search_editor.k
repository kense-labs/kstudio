namespace search_editor;

import std;
import kui;
import kgpui;
import src.domain.search_review;
import src.domain.text_buffer;
import src.domain.ide_state;
import src.infrastructure.k_tools;
import src.application.app_controller;
import src.interfaces.theme;
import src.interfaces.motion;

fn button(ui: kui_ui::Ui&, p: kense_theme::KensePalette, name: const u8[:], label: const u8[:], accent: bool = false) -> kui_ui::El {
    return kui_ui::div(ui).id_u64(kui_ui::eid_hash(name)).h(25.0).px_pad(8.0).rounded(5.0).flex_none()
        .bg(if accent { p.action_blue } else { p.bg_composer_in }).hover_bg(if accent { p.action_blue_h } else { p.bg_hover })
        .cursor_pointer().flex_row().items_center().justify_center()
        .child(kui_ui::text_el(ui, label).text_size(11.5).font_semibold().text_color(if accent { p.white } else { p.ink_secondary }));
}

fn field(ui: kui_ui::Ui&, p: kense_theme::KensePalette, name: const u8[:], label: const u8[:],
         value: const u8[:], focused: bool, now_ms: i64) -> kui_ui::El {
    let text = str(value, if focused && kense_motion::caret_visible(now_ms) { "|" } else { "" });
    return kui_ui::div(ui).id_u64(kui_ui::eid_hash(name)).flex_1().h(29.0).px_pad(8.0).rounded(5.0)
        .bg(p.bg_composer_in).border_1().border_color(if focused { p.brand_blue } else { p.border })
        .cursor_text().flex_row().items_center().gap(8.0).overflow_hidden()
        .child(kui_ui::text_el(ui, label).text_size(11.0).text_color(p.ink_muted))
        .child(kui_ui::text_el(ui, text).text_size(12.0).font_mono().text_color(p.ink).truncate());
}

// The actual replacement bytes are staged separately from the short search label.
fn excerpt(bytes: const u8[:], start: i64, end: i64, out: u8[>..]&) {
    out.clear();
    if !k_tools::valid_journal_span(start, end, bytes.len) { return; }
    if start == end { out.append("∅"); return; }
    let part = bytes[start..end];
    let stop = text_buffer::snap_utf8_boundary(part, 320);
    for i in stop {
        if part[i] == '\n' { out.append("↵"); }
        else if part[i] == '\r' { out.append("␍"); }
        else { out.push(part[i]); }
    }
    if stop < part.len { out.append("…"); }
}

fn render(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64) -> kui_ui::El {
    let p = kense_theme::palette();
    let zh = st.zh;
    if st.review_generation >= 0 && !app_controller::review_current(st) { app_controller::discard_review(st); }
    if ui.was_clicked(kui_ui::eid_hash("ks-search-close")) {
        app_controller::close_search_editor(st);
        return kui_ui::div(ui).hidden();
    }
    if ui.was_clicked(kui_ui::eid_hash("ks-search-query")) { st.active_input = app_controller::INPUT_IDE_SEARCH; }
    if ui.was_clicked(kui_ui::eid_hash("ks-search-replacement")) { st.active_input = app_controller::INPUT_IDE_REPLACE; }
    if ui.was_clicked(kui_ui::eid_hash("ks-search-refresh")) { app_controller::run_ide_search(st); }
    if ui.was_clicked(kui_ui::eid_hash("ks-search-preview")) { let _ = app_controller::preview_search_changes(st, now_ms); }
    else if ui.was_clicked(kui_ui::eid_hash("ks-search-apply")) { let _ = app_controller::apply_search_changes(st, now_ms); }
    else if ui.was_clicked(kui_ui::eid_hash("ks-search-back")) { app_controller::discard_review(st); }
    else if ui.was_clicked(kui_ui::eid_hash("ks-search-replay")) && st.review_generation < 0 {
        let _ = app_controller::replay_workspace_replace(st, now_ms);
    }
    let preview = app_controller::review_current(st);
    let count = st.search_hits.len;
    if st.review_first < 0 || st.review_first >= count { st.review_first = 0; }
    if ui.was_clicked(kui_ui::eid_hash("ks-search-prev")) { st.review_first = search_review::previous_page(st.review_first); }
    if ui.was_clicked(kui_ui::eid_hash("ks-search-next")) {
        let next = search_review::page_end(st.review_first, count);
        if next < count { st.review_first = next; }
    }
    let first = st.review_first;
    let end = search_review::page_end(first, count);
    let title = if preview { kense_theme::tr(zh, "Replace Preview", "替换预览") } else { kense_theme::tr(zh, "Search Editor", "搜索编辑器") };
    var tools = kui_ui::div(ui).w_full().h(34.0).flex_none().flex_row().items_center().gap(6.0)
        .child(kui_ui::text_el(ui, title).text_size(13.0).font_semibold().text_color(p.ink))
        .child(kui_ui::div(ui).flex_1());
    if preview {
        tools = tools.child(button(ui, p, "ks-search-back", kense_theme::tr(zh, "Results", "返回结果")))
            .child(button(ui, p, "ks-search-apply", str(kense_theme::tr(zh, "Apply to files: ", "应用到文件数 "), st.review_files.len), true));
    } else {
        if st.batch_files.len > 0 && st.batch_root[..] == st.folder_path[..] {
            tools = tools.child(button(ui, p, "ks-search-replay", if st.batch_undone { kense_theme::tr(zh, "Redo Replace", "重做替换") } else { kense_theme::tr(zh, "Undo Replace", "撤销替换") }));
        }
        tools = tools.child(button(ui, p, "ks-search-refresh", kense_theme::tr(zh, "Search", "搜索")));
        if k_tools::can_replace_search(st.search_status, st.search_pending, count) {
            tools = tools.child(button(ui, p, "ks-search-preview", kense_theme::tr(zh, "Preview Replace", "预览替换"), true));
        }
    }
    tools = tools.child(button(ui, p, "ks-search-close", kense_theme::tr(zh, "Close", "关闭")));
    let inputs = kui_ui::div(ui).w_full().flex_none().flex_row().gap(6.0)
        .child(field(ui, p, "ks-search-query", kense_theme::tr(zh, "Find", "查找"), st.search_query[..], st.active_input == app_controller::INPUT_IDE_SEARCH, now_ms))
        .child(field(ui, p, "ks-search-replacement", kense_theme::tr(zh, "Replace", "替换"), st.search_replace[..], st.active_input == app_controller::INPUT_IDE_REPLACE, now_ms));
    var summary: u8[>..] = [];
    if st.search_pending || st.search_status == k_tools::SEARCH_RUNNING { summary.append(kense_theme::tr(zh, "Searching…", "正在搜索…")); }
    else if st.search_status == k_tools::SEARCH_FAILED { summary.append(kense_theme::tr(zh, "Search failed", "搜索失败")); }
    else if st.search_status == k_tools::SEARCH_LIMIT { summary.append(kense_theme::tr(zh, "Partial results. Narrow your search.", "结果不完整，请缩小范围。")); }
    else if count == 0 { summary.append(kense_theme::tr(zh, "No results", "无结果")); }
    else {
        summary.append(str(first + 1, "–", end, " / ", count));
        if preview { summary.append(str("  ·  ", st.review_occurrences, kense_theme::tr(zh, " replacements", " 处替换"))); }
    }
    var status = kui_ui::div(ui).w_full().h(28.0).flex_none().flex_row().items_center().gap(5.0)
        .child(kui_ui::text_el(ui, summary[..]).text_size(11.5).text_color(p.ink_muted))
        .child(kui_ui::div(ui).flex_1());
    if first > 0 { status = status.child(button(ui, p, "ks-search-prev", kense_theme::tr(zh, "Previous", "上一页"))); }
    if end < count { status = status.child(button(ui, p, "ks-search-next", kense_theme::tr(zh, "Next", "下一页"))); }
    let base = kui_ui::eid_index(kui_ui::eid_hash(if preview { "ks-review-row" } else { "ks-search-row" }), st.search_generation);
    var list = kui_ui::div(ui).id_u64(kui_ui::eid_index(base, first + 1 + count)).w_full().flex_1().overflow_y_scroll().flex_col().gap(3.0);
    var prev: u8[..512] = "";
    for i in first..end {
        let idx = if preview { st.review_spans[i].hit_idx } else { i };
        if idx < 0 || idx >= count { continue; }
        let hit = st.search_hits[idx];
        let eid = kui_ui::eid_index(base, i);
        if ui.was_clicked(eid) {
            app_controller::open_search_result(st, hit);
            return kui_ui::div(ui).hidden();
        }
        if hit.file[..] != prev[..] {
            prev = hit.file;
            list = list.child(kui_ui::text_el(ui, hit.file[..]).text_size(12.0).font_semibold().text_color(p.brand_blue).truncate());
        }
        var row = kui_ui::div(ui).id_u64(eid).w_full().flex_none().px_pad(8.0).py_pad(5.0).rounded(5.0)
            .hover_bg(p.bg_hover).cursor_pointer().flex_col().gap(3.0)
            .child(kui_ui::text_el(ui, str(hit.line, "    ", hit.preview[..])).font_mono().text_size(12.0).text_color(p.ink_secondary).truncate());
        if preview {
            let change = st.review_spans[i];
            var old: u8[>..] = [];
            var next: u8[>..] = [];
            excerpt(st.review_originals[..], change.old_start, change.old_end, old);
            excerpt(st.review_replacements[..], change.new_start, change.new_end, next);
            row = row.child(kui_ui::text_el(ui, str("−  ", old[..])).font_mono().text_size(12.0).text_color(p.red).truncate())
                .child(kui_ui::text_el(ui, str("+  ", next[..])).font_mono().text_size(12.0).text_color(p.green).truncate());
        }
        list = list.child(row);
    }
    return kui_ui::div(ui).w_full().h_full().p(12.0).flex_col().gap(7.0).overflow_hidden()
        .child(tools).child(inputs).child(status).child(list);
}
