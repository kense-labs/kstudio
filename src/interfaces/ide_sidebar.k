// KStudio Interfaces Layer: All 5 Real Functional IDE Primary Side Bars.
// Aligned 1:1 with kstudio-rust SideBarView:
// 0 = Explorer (Open Editors + Folder Tree + Real Outline + Real Git Timeline)
// 1 = Search (Query + Replace + Case/Word/Regex + Include/Exclude + Grouped Results)
// 2 = Source Control (Git Status + Stage/Unstage/Discard/Commit/Pull/Push + Diff click)
// 3 = Run and Debug (K Toolchain Launch + Breakpoints + Run History)
// 4 = Extensions (Installed Tools & Harnesses + Built-in KStudio Capabilities/Skills)

namespace ide_sidebar;

import std;
import src.domain.preferences;
import kgpui;
import kui;
import src.domain.workspace;
import src.domain.ide_state;
import src.domain.debug_state;
import src.domain.ext_model;
import src.infrastructure.open_vsx;
import src.infrastructure.ext_registry;
import src.infrastructure.local_fs;
import src.infrastructure.git_ops;
import src.infrastructure.k_tools;
import src.infrastructure.async_worker;
import src.infrastructure.platform_adapter;
import src.infrastructure.gpu_host;
import src.application.app_controller;
import src.interfaces.icon_path;
import src.interfaces.theme;
import src.interfaces.motion;
import src.interfaces.testing_view;

fn rotating_chevron(ui: kui_ui::Ui&, rot_eid: u64, expanded: bool, size_px: f32, color: kgpui::Hsla) -> kui_ui::El {
    let t = kui::pro_snappy(ui, rot_eid, expanded);
    kui::glyph_chevron_rotated(ui, size_px, color, -1.5708 * (1.0 - t))
}

fn entry_matches_filter(e: const kense_workspace::FileEntry&, q: const u8[:]) -> bool {
    if q.len == 0 { return true; }
    return ci_contains_sb(e.name[..], q) || ci_contains_sb(e.rel_path[..], q);
}

fn ci_contains_sb(hay: const u8[:], needle: const u8[:]) -> bool {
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

fn ci_find_sb(hay: const u8[:], needle: const u8[:], match_case: bool) -> i64 {
    if needle.len == 0 || needle.len > hay.len { return -1; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        var ok = true;
        for j in needle.len {
            let a = hay[i + j];
            let b = needle[j];
            if match_case {
                if a != b { ok = false; break; }
            } else {
                let la = if a >= 'A' && a <= 'Z' { a + 32 } else { a };
                let lb = if b >= 'A' && b <= 'Z' { b + 32 } else { b };
                if la != lb { ok = false; break; }
            }
        }
        if ok { return i; }
        i += 1;
    }
    return -1;
}

fn file_ext_color(name: const u8[:], p: kense_theme::KensePalette) -> kgpui::Hsla {
    if ends_with(name, ".k") || ends_with(name, ".kcl") { return p.brand_blue; }
    if ends_with(name, ".rs") { return p.amber; }
    if ends_with(name, ".ts") || ends_with(name, ".tsx") || ends_with(name, ".js") { return p.action_blue; }
    if ends_with(name, ".py") || ends_with(name, ".sh") { return p.green; }
    if ends_with(name, ".json") || ends_with(name, ".toml") || ends_with(name, ".yaml") {
        return if p.is_dark { kui_ui::rgb(0xC084FC) } else { kui_ui::rgb(0x7C3AED) };
    }
    return p.ink_faint;
}

fn is_entry_visible(entries: const kense_workspace::FileEntry[:], idx: i64) -> bool {
    let target_depth = entries[idx].depth;
    if target_depth == 0 { return true; }
    var d = target_depth - 1;
    var i = idx - 1;
    while i >= 0 && d >= 0 {
        if entries[i].is_dir && entries[i].depth == d {
            if !entries[i].expanded { return false; }
            d -= 1;
        }
        i -= 1;
    }
    return true;
}

fn git_badge_for_path(st: const app_controller::AppState&, rel_path: const u8[:]) -> const u8[:], i32 {
    for i in st.git_changes.len {
        if st.git_changes[i].rel_path[..] == rel_path {
            let s = st.git_changes[i].status;
            if s == ide_state::GIT_UNTRACKED { return "U", s; }
            if s == ide_state::GIT_ADDED { return "A", s; }
            if s == ide_state::GIT_DELETED { return "D", s; }
            if s == ide_state::GIT_RENAMED { return "R", s; }
            if s == ide_state::GIT_CONFLICT { return "!", s; }
            return "M", s;
        }
    }
    return "", -1;
}

fn render_explorer_view(ui: kui_ui::Ui&, st: app_controller::AppState&, p: kense_theme::KensePalette, now_ms: i64) -> kui_ui::El {
    let eid_open_folder = kui_ui::eid_hash("kense-ide-open-folder");
    let eid_new_file    = kui_ui::eid_hash("kense-exp-new-file");
    let eid_new_dir     = kui_ui::eid_hash("kense-exp-new-dir");
    let eid_filt_btn    = kui_ui::eid_hash("kense-exp-filt-btn");
    let eid_filt_in     = kui_ui::eid_hash("kense-exp-filt-in");
    let eid_filt_clr    = kui_ui::eid_hash("kense-exp-filt-clr");
    let eid_refresh     = kui_ui::eid_hash("kense-exp-refresh");
    let eid_collapse    = kui_ui::eid_hash("kense-exp-collapse");
    let eid_root_hdr    = kui_ui::eid_hash("kense-exp-root-hdr");
    let eid_new_input   = kui_ui::eid_hash("kense-exp-new-input");
    let eid_open_eds    = kui_ui::eid_hash("kense-exp-open-eds");
    let eid_save_all    = kui_ui::eid_hash("kense-exp-save-all");
    let eid_close_all   = kui_ui::eid_hash("kense-exp-close-all");
    let eid_outline     = kui_ui::eid_hash("kense-ide-outline");
    let eid_timeline    = kui_ui::eid_hash("kense-ide-timeline");
    let eid_tree_base   = kui_ui::eid_hash("kense-ide-tree-item");
    let eid_ren_base    = kui_ui::eid_hash("kense-ide-tree-ren");
    let eid_del_base    = kui_ui::eid_hash("kense-ide-tree-del");
    let eid_ren_in      = kui_ui::eid_hash("kense-ide-tree-ren-in");
    let eid_oed_base    = kui_ui::eid_hash("kense-exp-oed-item");
    let eid_sym_base    = kui_ui::eid_hash("kense-exp-sym-item");
    let eid_tl_base     = kui_ui::eid_hash("kense-exp-tl-item");

    if ui.was_clicked(eid_open_folder) { app_controller::choose_folder_dialog(st, now_ms); }
    if ui.was_clicked(eid_new_file) && st.folder_open {
        ui.clear_focus();
        app_controller::begin_root_create(st, 1, now_ms);
    }
    if ui.was_clicked(eid_new_dir) && st.folder_open {
        ui.clear_focus();
        app_controller::begin_root_create(st, 2, now_ms);
    }
    if ui.was_clicked(eid_filt_btn) && st.folder_open {
        st.explorer_filter_open = !st.explorer_filter_open;
        st.explorer_scroll_top = 0;
        if st.explorer_filter_open { st.active_input = app_controller::INPUT_EXPLORER_FILTER; }
        else { st.explorer_filter.clear(); }
    }
    if ui.was_clicked(eid_filt_in) { st.active_input = app_controller::INPUT_EXPLORER_FILTER; }
    if ui.was_clicked(eid_filt_clr) { st.explorer_filter.clear(); st.explorer_filter_open = false; }
    if ui.was_clicked(eid_refresh) && st.folder_open {
        app_controller::refresh_explorer(st);
        app_controller::refresh_git_status(st);
        app_controller::refresh_active_outline_and_timeline(st);
    }
    if ui.was_clicked(eid_collapse) { app_controller::collapse_all_folders(st); }
    if ui.was_clicked(eid_new_input) { st.active_input = app_controller::INPUT_EXPLORER_NEW; }
    if ui.was_clicked(eid_open_eds) { st.open_editors_expanded = !st.open_editors_expanded; }
    if ui.was_clicked(eid_save_all) { let _ = app_controller::save_all_files(st, now_ms); }
    if ui.was_clicked(eid_close_all) { app_controller::close_all_files(st); }
    let eid_outline_sort = kui_ui::eid_hash("kense-exp-out-sort");
    if ui.was_clicked(eid_outline_sort) {
        let next_mode: i32 = if st.outline_sort_mode == ide_state::OUTLINE_SORT_POSITION { ide_state::OUTLINE_SORT_NAME }
                             else if st.outline_sort_mode == ide_state::OUTLINE_SORT_NAME { ide_state::OUTLINE_SORT_KIND }
                             else { ide_state::OUTLINE_SORT_POSITION };
        app_controller::sort_outline_symbols(st, next_mode);
    }
    if ui.was_clicked(eid_outline) { app_controller::change_preference(st, preferences::OUTLINE_EXPANDED, !st.outline_expanded, 0); }
    if ui.was_clicked(eid_timeline) {
        app_controller::change_preference(st, preferences::TIMELINE_EXPANDED, !st.timeline_expanded, 0);
        app_controller::refresh_local_history(st);
    }
    let local_visible = st.timeline_local && st.timeline_expanded && st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len &&
        st.history_owner.len > 0 && st.history_owner[..] == st.open_files[st.active_file_idx].full_path[..];

    kense_motion::register_warm_tooltip(ui, eid_new_file, kense_theme::tr(st.zh, "New File...", "新建文件..."), 0);
    kense_motion::register_warm_tooltip(ui, eid_new_dir, kense_theme::tr(st.zh, "New Folder...", "新建文件夹..."), 0);
    kense_motion::register_warm_tooltip(ui, eid_filt_btn, kense_theme::tr(st.zh, "Filter Files", "筛选文件"), 0);
    kense_motion::register_warm_tooltip(ui, eid_refresh, kense_theme::tr(st.zh, "Refresh Explorer", "刷新资源管理器"), 0);
    kense_motion::register_warm_tooltip(ui, eid_collapse, kense_theme::tr(st.zh, "Collapse Folders", "折叠全部目录"), 0);

    for i in st.open_files.len {
        if ui.was_clicked(kui_ui::eid_index(eid_oed_base, i)) {
            app_controller::select_open_file(st, i);
            if st.sidebar_peek { st.sidebar_peek = false; st.sidebar_peek_leave_ms = 0; }
        }
    }
    if ui.was_clicked(eid_ren_in) { st.active_input = app_controller::INPUT_EXPLORER_RENAME; }

    // Only the rows rendered in the previous frame can have received a click.
    for ri in st.explorer_row_ids.len {
        let i = st.explorer_row_ids[ri];
        if i < 0 || i >= st.tree_entries.len { continue; }
        let row_tid = kui_ui::eid_index(eid_tree_base, i);
        if st.tree_entries[i].full_path.len == 0 {
            if ui.was_clicked(row_tid) || ui.was_right_clicked(row_tid) {
                app_controller::open_file_from_entry(st, i);
                break;
            }
            continue;
        }
        if ui.was_right_clicked(row_tid) {
            let rb = ui.bounds_of(row_tid);
            let mx: f32 = if ui.mouse_pos.x > 10.0 { ui.mouse_pos.x } else { rb.origin.x + 28.0 };
            let my: f32 = if ui.mouse_pos.y > 10.0 { ui.mouse_pos.y } else { rb.origin.y + 16.0 };
            st.explorer_ctx_idx = -1;
            app_controller::open_context_menu(st, ide_state::CTX_EXPLORER, mx, my, i, now_ms);
            break;
        }
        if ui.was_clicked(kui_ui::eid_index(eid_ren_base, i)) {
            app_controller::begin_explorer_rename(st, i, now_ms);
            break;
        } else if ui.was_clicked(kui_ui::eid_index(eid_del_base, i)) {
            app_controller::confirm_explorer_delete(st, i, now_ms);
            break;
        } else if ui.was_clicked(row_tid) {
            st.explorer_delete_idx = -1;
            let was_dir = st.tree_entries[i].is_dir;
            app_controller::open_file_from_entry(st, i);
            if was_dir && st.ide_sidebar && !st.sidebar_peek {
                app_controller::list_focus(st, ui);
                for pos in st.list_rows.len {
                    if st.list_rows[pos] == i { st.list_pos = pos; st.list_anchor = pos; break; }
                }
            }
            if !was_dir && st.sidebar_peek {
                st.sidebar_peek = false;
                st.sidebar_peek_leave_ms = 0;
            }
            break;
        }
    }
    if local_visible {
        for ri in st.local_versions.len {
            if ui.was_clicked(kui_ui::eid_hash(st.local_versions[ri].name[..])) {
                app_controller::request_history_restore(st, ri, now_ms);
                break;
            }
        }
    }
    let visible_commits = if st.timeline_git { st.timeline_commits.len } else { 0 };
    for ci in visible_commits {
        if ui.was_clicked(kui_ui::eid_index(eid_tl_base, ci)) && st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len {
            let rel = app_controller::active_file_rel_path(st);
            if rel.len > 0 && rel.len <= 256 {
                var file: u8[..256] = "";
                file.append(rel);
                var hcopy: u8[..16] = "";
                hcopy.append(st.timeline_commits[ci].hash[..]);
                app_controller::open_commit_diff(st, hcopy[..], file[..], now_ms);
            }
            break;
        }
    }
    for i in st.outline_symbols.len {
        if ui.was_clicked(kui_ui::eid_index(eid_sym_base, i)) {
            let _ = app_controller::select_outline_symbol(st, i);
        }
    }

    var body = kui_ui::div(ui).id_u64(kui_ui::eid_hash("kense-exp-body")).w_full().flex_1().min_h(0.0).overflow_hidden().px_pad(6.0).py_pad(4.0).flex_col().gap(1.0);

    // Collapsible Open Editors section (hidden by default per Rust `02_rust_explorer_editor.png`; toggled from Editor More menu)
    if st.show_open_editors && st.open_files.len > 0 {
        let oed_hdr_hot = ui.is_hovered(eid_open_eds) || ui.is_hovered(eid_save_all) || ui.is_hovered(eid_close_all);
        let oed_act_op = kense_motion::hover_reveal_opacity(ui, kui_ui::eid_hash("kense-exp-oed-op"), oed_hdr_hot);
        body = body.child(
            kui_ui::div(ui).w_full().h(24.0).px_pad(4.0).rounded(5.0).hover_bg(p.bg_hover)
                .flex_row().items_center().justify_between()
                .child(
                    kui_ui::div(ui).id_u64(eid_open_eds).cursor_pointer().flex_row().items_center().gap(4.0)
                        .child(rotating_chevron(ui, kui_ui::eid_hash("kense-exp-oed-rot"), st.open_editors_expanded, 11.0, p.ink_muted))
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "OPEN EDITORS", "打开的编辑器")).text_size(11.0).font_semibold().text_color(p.ink_muted))
                )
                .child(
                    kui_ui::div(ui).opacity(oed_act_op).flex_row().items_center().gap(3.0)
                        .child(
                            kui_ui::div(ui).id_u64(eid_save_all).size(19.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_active)
                                .flex_row().items_center().justify_center()
                                .child(kui::pro_icon(ui, kui::ProIcon.Check, 11.0, p.ink_muted))
                        )
                        .child(
                            kui_ui::div(ui).id_u64(eid_close_all).size(19.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_active)
                                .flex_row().items_center().justify_center()
                                .child(kui::pro_icon(ui, kui::ProIcon.Close, 11.0, p.ink_muted))
                        )
                )
        );
        let oed_fold = kui::pro_phase(ui, kui_ui::eid_hash("kense-exp-oed-fold"), st.open_editors_expanded, 0.18, 0.14);
        if oed_fold > 0.01 {
            var oed_list = kui_ui::div(ui).w_full().flex_col().gap(1.0);
            for i in st.open_files.len {
                let f = st.open_files[i];
                let act = i == st.active_file_idx;
                let editor_ink = if act { p.ink } else { p.ink_secondary };
                let oe_eid = kui_ui::eid_index(eid_oed_base, i);
                oed_list = oed_list.child(
                    kense_motion::tactile_row(ui, oe_eid, p.is_dark,
                        kui_ui::div(ui).id_u64(oe_eid)
                            .w_full().h(22.0).pl(16.0).pr(6.0).rounded(4.0).cursor_pointer()
                            .bg(if act { p.bg_active } else { kgpui::transparent_black() })
                            .hover_bg(p.bg_hover).flex_row().items_center().justify_between().gap(6.0)
                            .child(
                                kui_ui::div(ui).flex_row().items_center().gap(6.0).flex_1().overflow_hidden()
                                    .child(kense_theme::render_file_icon(ui, icon_path::select(f.full_path[..], "", f.name[..]), 13.0, p, editor_ink))
                                    .child(kui_ui::text_el(ui, f.name[..]).text_size(12.0).text_color(editor_ink).truncate())
                            )
                            .child(if f.dirty { kui_ui::div(ui).size(6.0).rounded_full().bg(p.amber) } else { kui_ui::div(ui).hidden() })
                    )
                );
            }
            body = body.child(kui::pro_fold(ui, kui_ui::eid_hash("kense-exp-oed-fbox"), oed_fold, 88.0, oed_list));
        }
    }

    if !st.folder_open {
        body = body.child(
            kui_ui::div(ui).w_full().p(10.0).flex_col().gap(10.0)
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "You have not yet opened a folder.", "尚未打开工作区文件夹。")).text_size(12.5).text_color(p.ink_secondary))
                .child(
                    kui_ui::div(ui).id_u64(eid_open_folder).w_full().h(30.0).rounded(6.0).cursor_pointer()
                        .bg(p.action_blue).hover_bg(p.action_blue_h).flex_row().items_center().justify_center()
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Open Folder", "打开文件夹")).text_size(12.5).font_medium().text_color(p.white))
                )
        );
    } else {
        // Folder section header with hover-revealed actions (stays visible if filter open or hovering header)
        let rh_hot = ui.is_hovered(eid_root_hdr) || ui.is_hovered(eid_new_file) || ui.is_hovered(eid_new_dir) ||
                     ui.is_hovered(eid_filt_btn) || ui.is_hovered(eid_refresh) || ui.is_hovered(eid_collapse) || st.explorer_filter_open;
        let rh_op = kense_motion::hover_reveal_opacity(ui, kui_ui::eid_hash("kense-exp-rh-op"), rh_hot);
        body = body.child(
            kui_ui::div(ui).id_u64(eid_root_hdr).w_full().h(24.0).px_pad(4.0).mt(2.0).rounded(4.0).hover_bg(p.bg_hover.with_alpha(0.5))
                .flex_row().items_center().justify_between()
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(4.0).flex_1().overflow_hidden()
                        .child(kui::glyph_chevron_rotated(ui, 11.0, p.ink_secondary, 0.0))
                        .child(kense_theme::render_folder_icon(ui, st.folder_name[..], true, 16.0, p, p.ink, true))
                        .child(kui_ui::text_el(ui, st.folder_name[..]).text_size(11.5).font_semibold().text_color(p.ink).truncate())
                )
                .child(
                    kui_ui::div(ui).opacity(rh_op).flex_row().items_center().gap(1.0).flex_none()
                        .child(kui_ui::div(ui).id_u64(eid_new_file).size(19.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Plus, 11.5, p.ink_muted)))
                        .child(kui_ui::div(ui).id_u64(eid_new_dir).size(19.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Folder, 11.5, p.ink_muted)))
                        .child(kui_ui::div(ui).id_u64(eid_filt_btn).size(19.0).rounded(4.0).cursor_pointer().bg(if st.explorer_filter_open { p.brand_blue.with_alpha(0.18) } else { kgpui::transparent_black() }).hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Filter, 11.0, if st.explorer_filter_open { p.brand_blue } else { p.ink_muted })))
                        .child(kui_ui::div(ui).id_u64(eid_refresh).size(19.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Refresh, 11.0, p.ink_muted)))
                        .child(kui_ui::div(ui).id_u64(eid_collapse).size(19.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Minus, 11.0, p.ink_muted)))
                )
        );
        let caret_on = kense_motion::caret_visible(now_ms);
        if st.explorer_filter_open {
            body = body.child(
                kui_ui::div(ui).id_u64(eid_filt_in).w_full().h(24.0).px_pad(7.0).mt(2.0).mb(2.0).rounded(5.0).cursor_text()
                    .bg(p.bg_composer_in).border_1().border_color(if st.active_input == app_controller::INPUT_EXPLORER_FILTER { p.brand_blue } else { p.border_strong })
                    .flex_row().items_center().justify_between().gap(4.0)
                    .child(kense_theme::field_content(ui, st.explorer_filter[..], kense_theme::tr(st.zh, "Filter files...", "筛选文件..."), st.active_input == app_controller::INPUT_EXPLORER_FILTER && caret_on, 11.5, p.ink, p.ink_faint))
                    .child(kui_ui::div(ui).id_u64(eid_filt_clr).size(16.0).rounded(3.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Close, 9.5, p.ink_muted)))
            );
        }
        if st.explorer_new_mode != 0 {
            let ph = if st.explorer_new_mode == 1 {
                kense_theme::tr(st.zh, "New file name + Enter...", "输入新文件名按回车...")
            } else {
                kense_theme::tr(st.zh, "New folder name + Enter...", "输入新目录名按回车...")
            };
            body = body.child(
                kui_ui::div(ui).id_u64(eid_new_input).w_full().h(24.0).px_pad(8.0).rounded(5.0)
                    .bg(p.bg_composer_in).border_1().border_color(p.brand_blue)
                    .flex_row().items_center()
                    .child(kui_ui::text_el(ui, if st.explorer_new_name.len > 0 { st.explorer_new_name[..] } else { ph }).text_size(12.0).text_color(if st.explorer_new_name.len > 0 { p.ink } else { p.ink_muted }))
            );
        }
        // Virtualize against the measured list height, excluding controls and footer.
        var vis_ids: i64[>..] = [];
        var hide_depth: i32 = 9999;
        let has_git_changes = st.git_changes.len > 0;
        let filtering_tree = st.explorer_filter_open && st.explorer_filter.len > 0;
        if filtering_tree { app_controller::prepare_picker_files(st); }
        for i in st.tree_entries.len {
            let e .= st.tree_entries[i];
            if !filtering_tree {
                if e.depth > hide_depth { continue; }
                hide_depth = 9999;
                if e.is_dir && !e.expanded { hide_depth = e.depth; }
            } else {
                if e.is_dir || !entry_matches_filter(e, st.explorer_filter[..]) { continue; }
            }
            vis_ids.push(i);
        }
        let eid_exp_list = kui_ui::eid_hash("kense-exp-virt-list");
        let eb = ui.bounds_of(eid_exp_list);
        let exp_modal_block = st.ctx_kind != ide_state::CTX_NONE || st.dialog_kind != ide_state::DIALOG_NONE || st.quick_open_visible || st.settings_mode == ide_state::SETTINGS_MODAL;
        // A row is 22 logical pixels high with one pixel between rows.
        let height = if eb.size.height > 0.0 { eb.size.height } else { 460.0 };
        let rows: i64 = if height < 22.0 { 1 } else { ((height + 1.0) / 23.0) as! i64 };
        if vis_ids.len > rows && eb.size.width > 10.0 && !exp_modal_block {
            var emx: f32 = ui.mouse_pos.x;
            var emy: f32 = ui.mouse_pos.y;
            for ev in ui.events {
                match ev.kind {
                    MouseMove => { emx = ev.x; emy = ev.y; },
                    MouseDown => { emx = ev.x; emy = ev.y; },
                    MouseWheel => {
                        let wx: f32 = if ev.x > 0.0 || ev.y > 0.0 { ev.x } else { emx };
                        let wy: f32 = if ev.x > 0.0 || ev.y > 0.0 { ev.y } else { emy };
                        if wx >= eb.origin.x && wx <= eb.origin.x + eb.size.width &&
                           wy >= eb.origin.y && wy <= eb.origin.y + eb.size.height {
                            let step: i64 = if ev.dy > 0.0 { -3 } else if ev.dy < 0.0 { 3 } else { 0 };
                            if step != 0 {
                                st.explorer_scroll_top = kense_workspace::explorer_scroll_start(st.explorer_scroll_top + step, vis_ids.len, rows);
                            }
                        }
                    },
                    _ => {},
                }
            }
        }
        let owns_list = st.ide_sidebar && !st.sidebar_peek && st.ide_nav == kense_workspace::IDE_NAV_EXPLORER;
        let focused = owns_list && st.active_input == app_controller::INPUT_PRIMARY_LIST;
        if owns_list {
            st.list_height = if rows > 1000000 { 1000000 } else { rows };
            st.list_rows.clear();
            st.list_rows.append(vis_ids[..]);
            if focused && vis_ids.len > 0 {
                if st.list_pos < 0 || st.list_pos >= vis_ids.len {
                    st.list_pos = 0;
                    st.list_anchor = 0;
                    st.list_reveal = true;
                }
                if st.list_reveal && st.list_pos < 1000000 && st.explorer_scroll_top >= 0 && st.explorer_scroll_top <= 1000000 {
                    st.explorer_scroll_top = kense_workspace::list_reveal(st.explorer_scroll_top, st.list_pos, st.list_height);
                    st.list_reveal = false;
                }
            }
        }
        let v_start = kense_workspace::explorer_scroll_start(st.explorer_scroll_top, vis_ids.len, rows);
        st.explorer_scroll_top = v_start;
        let v_end = kense_workspace::explorer_window_end(v_start, vis_ids.len, rows);
        st.explorer_row_ids.clear();
        var vlist = kui_ui::div(ui).id_u64(eid_exp_list).w_full().flex_1().min_h(0.0).overflow_hidden().flex_col().gap(1.0);
        for vi in v_start..v_end {
            let i = vis_ids[vi];
            st.explorer_row_ids.push(i);
            let e = st.tree_entries[i];
            let is_act = !e.is_dir && st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len &&
                         st.open_files[st.active_file_idx].full_path[..] == e.full_path[..];
            let eff_depth: i32 = if filtering_tree { 0 } else { e.depth };
            let indent: f32 = 8.0 + (if eff_depth > 8 { 8 } else { eff_depth }) * 14.0 +
                (if !e.is_dir && kense_theme::g_file_icons_enabled { 15.5 } else { 0.0 });
            if st.explorer_rename_idx == i {
                vlist = vlist.child(
                    kui_ui::div(ui).id_u64(eid_ren_in).w_full().h(22.0).pl(indent).pr(6.0).rounded(4.0)
                        .bg(p.bg_composer_in).border_1().border_color(p.brand_blue)
                        .flex_row().items_center()
                        .child(kense_theme::field_content(ui, st.explorer_rename_buf[..], e.name[..], st.active_input == app_controller::INPUT_EXPLORER_RENAME && caret_on, 12.0, p.ink, p.ink_faint))
                );
                continue;
            }
            var gb: const u8[:] = "";
            var gs: i32 = -1;
            if !e.is_dir && e.full_path.len > 0 && has_git_changes {
                let rel = app_controller::git_relative_path(st, e.full_path[..]);
                if rel.len > 0 { gb, gs = git_badge_for_path(st, rel); }
            }
            let gcol = if gs == ide_state::GIT_UNTRACKED || gs == ide_state::GIT_ADDED { p.green }
                       else if gs == ide_state::GIT_DELETED || gs == ide_state::GIT_CONFLICT { p.red }
                       else { p.amber };
            let row_tid = kui_ui::eid_index(eid_tree_base, i);
            let ren_eid = kui_ui::eid_index(eid_ren_base, i);
            let del_eid = kui_ui::eid_index(eid_del_base, i);
            let row_hot = ui.is_hovered(row_tid) || ui.is_hovered(ren_eid) || ui.is_hovered(del_eid) || st.explorer_delete_idx == i;
            let del_armed = st.explorer_delete_idx == i;
            let act_op = kense_motion::hover_reveal_opacity(ui, kui_ui::eid_index(kui_ui::eid_hash("kense-exp-row-op"), i), row_hot);

            var row_el = kui_ui::div(ui)
                .id_u64(row_tid).relative()
                .w_full().h(22.0).pl(indent).pr(6.0).rounded(4.0).cursor_pointer()
                .bg(if focused && st.list_pos == vi { p.brand_blue.with_alpha(0.24) }
                    else if is_act || (focused && kense_workspace::list_selected(vi, st.list_anchor, st.list_pos)) { p.bg_active }
                    else { kgpui::transparent_black() })
                .hover_bg(p.bg_hover).flex_row().items_center().justify_between().gap(4.0);
            // 1px vertical indent guides per nesting depth (matching Rust KStudio & VS Code tree!)
            if eff_depth > 0 {
                let max_g = if eff_depth > 6 { 6 } else { eff_depth };
                for gd in 0..max_g {
                    let gx: f32 = 12.0 + gd * 14.0;
                    row_el = row_el.child(
                        kui_ui::div(ui).absolute().left(gx).top(0.0).bottom(0.0).w(1.0).bg(p.border.with_alpha(0.55))
                    );
                }
            }
            let entry_ink = if is_act { p.ink } else if gb.len > 0 { gcol } else { p.ink_secondary };
            var left_part = kui_ui::div(ui).flex_row().items_center().gap(5.0).flex_1().overflow_hidden();
            if e.is_dir {
                left_part = left_part
                    .child(rotating_chevron(ui, kui_ui::eid_index(kui_ui::eid_hash("kense-exp-dir-rot"), i), e.expanded, 10.5, p.ink_muted))
                    .child(kense_theme::render_folder_icon(ui, icon_path::entry(e), e.expanded, 13.0, p, entry_ink));
            } else {
                left_part = left_part
                    .child(kense_theme::render_file_icon(ui, icon_path::entry(e), 13.0, p, entry_ink));
            }
            left_part = left_part.child(
                kui_ui::text_el(ui, e.name[..]).text_size(12.0)
                    .text_color(entry_ink).truncate()
            );
            row_el = row_el
                .child(left_part)
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(2.0).flex_none()
                        .child(
                            if act_op > 0.02 {
                                kui_ui::div(ui).opacity(act_op).flex_row().items_center().gap(2.0)
                                    .child(
                                        kui_ui::div(ui).id_u64(ren_eid).size(16.0).rounded(3.0).cursor_pointer().hover_bg(p.bg_active)
                                            .flex_row().items_center().justify_center()
                                            .child(kui_ui::text_el(ui, "R").text_size(9.0).font_mono().font_semibold().text_color(p.ink_muted))
                                    )
                                    .child(
                                        kui_ui::div(ui).id_u64(del_eid).size(16.0).rounded(3.0).cursor_pointer()
                                            .bg(if del_armed { p.red.with_alpha(0.22) } else { kgpui::transparent_black() }).hover_bg(p.red.with_alpha(0.18))
                                            .flex_row().items_center().justify_center()
                                            .child(kui::pro_icon(ui, kui::ProIcon.Close, 9.5, if del_armed { p.red } else { p.ink_faint }))
                                    )
                            } else {
                                kui_ui::div(ui).hidden()
                            }
                        )
                        .child(
                            if gb.len > 0 {
                                kui_ui::text_el(ui, gb).text_size(10.5).font_mono().font_semibold().text_color(gcol)
                            } else {
                                kui_ui::div(ui).hidden()
                            }
                        )
                );
            vlist = vlist.child(kense_motion::tactile_row(ui, row_tid, p.is_dark, row_el));
        }
        body = body.child(vlist);
    }

    // Bottom collapsible Outline & Timeline panes with KUI rotating chevron + pro_fold!
    var footer = kui_ui::div(ui).w_full().flex_col();
    let sort_lbl = if st.outline_sort_mode == ide_state::OUTLINE_SORT_NAME { kense_theme::tr(st.zh, "Name", "名称") }
                   else if st.outline_sort_mode == ide_state::OUTLINE_SORT_KIND { kense_theme::tr(st.zh, "Kind", "类型") }
                   else { kense_theme::tr(st.zh, "Pos", "位置") };
    footer = footer.child(
        kui_ui::div(ui).w_full().h(26.0).px_pad(10.0).border_t_1().border_color(p.border)
            .flex_row().items_center().justify_between()
            .child(
                kui_ui::div(ui).id_u64(eid_outline).flex_1().h(24.0).cursor_pointer().hover_bg(p.bg_hover)
                    .flex_row().items_center().gap(6.0)
                    .child(rotating_chevron(ui, kui_ui::eid_hash("kense-exp-out-rot"), st.outline_expanded, 11.0, p.ink_muted))
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "OUTLINE", "大纲")).text_size(11.0).font_semibold().text_color(p.ink_secondary))
            )
            .child(
                kui_ui::div(ui).id_u64(eid_outline_sort).h(18.0).px_pad(5.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                    .flex_row().items_center()
                    .child(kui_ui::text_el(ui, sort_lbl).text_size(10.0).text_color(p.ink_muted))
            )
    );
    let out_fold = kui::pro_phase(ui, kui_ui::eid_hash("kense-exp-out-fold"), st.outline_expanded, 0.20, 0.16);
    if out_fold > 0.01 {
        var olist = kui_ui::div(ui).w_full().max_h(132.0).overflow_y_scroll().px_pad(8.0).pb(6.0).flex_col().gap(1.0);
        if st.outline_symbols.len == 0 {
            olist = olist.child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "No symbols found", "当前文件无符号")).text_size(11.5).text_color(p.ink_faint).px_pad(4.0));
        } else {
            for si in st.outline_symbols.len {
                let sym = st.outline_symbols[si];
                let icon = if sym.kind == ide_state::SYM_FN { kui::ProIcon.Code }
                           else if sym.kind == ide_state::SYM_STRUCT { kui::ProIcon.Grid }
                           else if sym.kind == ide_state::SYM_ENUM { kui::ProIcon.GitBranch }
                           else if sym.kind == ide_state::SYM_CONST { kui::ProIcon.Lock }
                           else if sym.kind == ide_state::SYM_HEADING { kui::ProIcon.PageDoc }
                           else { kui::ProIcon.MoreHorizontal };
                let tag = ide_state::outline_label(sym.kind);
                olist = olist.child(
                    kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_sym_base, si))
                        .w_full().h(21.0).px_pad(6.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                        .flex_row().items_center().gap(6.0)
                        .child(kui::pro_icon(ui, icon, 12.0, p.brand_blue))
                        .child(kui_ui::text_el(ui, tag).text_size(10.0).font_mono().font_semibold().text_color(p.brand_blue))
                        .child(kui_ui::text_el(ui, sym.name[..]).text_size(11.5).text_color(p.ink_secondary).truncate())
                );
                if si >= 24 { break; }
            }
        }
        footer = footer.child(kui::pro_fold(ui, kui_ui::eid_hash("kense-exp-out-fbox"), out_fold, 110.0, olist));
    }

    footer = footer.child(
        kui_ui::div(ui).id_u64(eid_timeline).w_full().h(26.0).px_pad(10.0).border_t_1().border_color(p.border)
            .cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().gap(6.0)
            .child(rotating_chevron(ui, kui_ui::eid_hash("kense-exp-tl-rot"), st.timeline_expanded, 11.0, p.ink_muted))
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "TIMELINE", "时间线")).text_size(11.0).font_semibold().text_color(p.ink_secondary))
    );
    let tl_fold = kui::pro_phase(ui, kui_ui::eid_hash("kense-exp-tl-fold"), st.timeline_expanded, 0.20, 0.16);
    if tl_fold > 0.01 {
        var tlist = kui_ui::div(ui).w_full().max_h(120.0).overflow_y_scroll().px_pad(8.0).pb(6.0).flex_col().gap(2.0);
        if local_visible {
            for ri in st.local_versions.len {
                let ver = st.local_versions[ri];
                tlist = tlist.child(
                    kui_ui::div(ui).id_u64(kui_ui::eid_hash(ver.name[..]))
                        .w_full().py_pad(3.0).px_pad(4.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                        .flex_row().items_center().justify_between().gap(6.0)
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Local", "本地")).text_size(11.5).text_color(p.ink_secondary))
                        .child(kui_ui::text_el(ui, ver.label[..]).text_size(10.5).font_mono().text_color(p.brand_blue).truncate())
                );
            }
        }
        if visible_commits == 0 && (!local_visible || st.local_versions.len == 0) {
            tlist = tlist.child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "No visible history", "没有可显示的历史记录")).text_size(11.5).text_color(p.ink_faint).px_pad(4.0));
        } else {
            for ci in visible_commits {
                let cm = st.timeline_commits[ci];
                tlist = tlist.child(
                    kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_tl_base, ci))
                        .w_full().py_pad(3.0).px_pad(4.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                        .flex_row().items_center().justify_between().gap(6.0)
                        .child(kui_ui::text_el(ui, cm.subject[..]).text_size(11.5).text_color(p.ink_secondary).truncate())
                        .child(kui_ui::text_el(ui, cm.hash[..]).text_size(10.5).font_mono().text_color(p.brand_blue))
                );
                if ci >= 12 { break; }
            }
        }
        footer = footer.child(kui::pro_fold(ui, kui_ui::eid_hash("kense-exp-tl-fbox"), tl_fold, 100.0, tlist));
    }

    kui_ui::div(ui).w_full().flex_1().flex_col().justify_between().overflow_hidden()
        .child(body)
        .child(footer)
}

const SEARCH_PAGE_SIZE: i64 = app_controller::RESULT_PAGE_ROWS;

fn search_page_end(first: i64, count: i64) -> i64
    requires valid: first >= 0 && count >= 0
    ensures bounded: result >= 0 && result <= count
    ensures tail: count - first > SEARCH_PAGE_SIZE || result == count
    ensures page: count - first <= SEARCH_PAGE_SIZE || result == first + SEARCH_PAGE_SIZE
{
    if count - first <= SEARCH_PAGE_SIZE { return count; }
    return first + SEARCH_PAGE_SIZE;
}

fn render_search_view(ui: kui_ui::Ui&, st: app_controller::AppState&, p: kense_theme::KensePalette, now_ms: i64) -> kui_ui::El {
    let prev_page = kui_ui::eid_hash("kstudio-search-previous");
    let next_page = kui_ui::eid_hash("kstudio-search-next");
    let eid_q        = kui_ui::eid_hash("kense-srch-q");
    let eid_rep      = kui_ui::eid_hash("kense-srch-rep");
    let eid_rep_all  = kui_ui::eid_hash("kense-srch-rep-all");
    let eid_rep_tog  = kui_ui::eid_hash("kense-srch-rep-tog");
    let eid_case     = kui_ui::eid_hash("kense-srch-case");
    let eid_word     = kui_ui::eid_hash("kense-srch-word");
    let eid_regex    = kui_ui::eid_hash("kense-srch-regex");
    let eid_det      = kui_ui::eid_hash("kense-srch-det");
    let eid_inc      = kui_ui::eid_hash("kense-srch-inc");
    let eid_exc      = kui_ui::eid_hash("kense-srch-exc");
    let eid_open_ed  = kui_ui::eid_hash("kense-srch-only-open");
    let eid_use_exc  = kui_ui::eid_hash("kense-srch-use-exc");
    let eid_go       = kui_ui::eid_hash("kense-srch-go");
    let eid_clr      = kui_ui::eid_hash("kense-srch-clr");
    let eid_mode     = kui_ui::eid_hash("kense-srch-listmode");
    let eid_col_all  = kui_ui::eid_hash("kense-srch-colall");
    let eid_search_editor = kui_ui::eid_hash("ks-open-search-editor");
    let eid_open_res = kui_ui::eid_hash("kense-srch-openres");
    let eid_hit      = kui_ui::eid_hash("kense-srch-hit");
    let eid_dismiss  = kui_ui::eid_hash("kense-srch-dismiss");
    let eid_rep_one  = kui_ui::eid_hash("kense-srch-rep1");
    let eid_pcase    = kui_ui::eid_hash("kense-srch-pcase");
    let eid_fgrp     = kui_ui::eid_hash("kense-srch-fgrp");

    if ui.was_clicked(eid_q) { st.active_input = app_controller::INPUT_IDE_SEARCH; }
    if ui.was_clicked(eid_rep) { st.active_input = app_controller::INPUT_IDE_REPLACE; }
    if ui.was_clicked(eid_inc) { st.active_input = app_controller::INPUT_SEARCH_INCLUDE; }
    if ui.was_clicked(eid_exc) { st.active_input = app_controller::INPUT_SEARCH_EXCLUDE; }
    if ui.was_clicked(eid_rep_tog) { st.search_replace_open = !st.search_replace_open; }
    if ui.was_clicked(eid_det) { st.search_details_open = !st.search_details_open; }
    if ui.was_clicked(eid_case) { app_controller::change_preference(st, preferences::SEARCH_MATCH_CASE, !st.search_match_case, 0); }
    if ui.was_clicked(eid_word) { app_controller::change_preference(st, preferences::SEARCH_WHOLE_WORD, !st.search_whole_word, 0); }
    if ui.was_clicked(eid_regex) { app_controller::change_preference(st, preferences::SEARCH_REGEX, !st.search_regex, 0); }
    if ui.was_clicked(eid_open_ed) { app_controller::change_preference(st, preferences::SEARCH_ONLY_OPEN_ED, !st.search_only_open_ed, 0); }
    if ui.was_clicked(eid_use_exc) { app_controller::change_preference(st, preferences::SEARCH_USE_EXCLUDES, !st.search_use_excludes, 0); }
    if ui.was_clicked(eid_go) { app_controller::run_ide_search(st); }
    if ui.was_clicked(eid_rep_all) && app_controller::search_scope_current(st) && st.search_query.len > 0 && k_tools::can_replace_search(st.search_status, st.search_pending, st.search_hits.len) {
        var msg: u8[>..] = [];
        msg.append(kense_theme::tr(st.zh, "Replace all ", "确定在工作区中批量替换 "));
        var matches: i64 = 0;
        for i in st.search_hits.len { matches += st.search_hits[i].match_count; }
        format(msg, matches);
        msg.append(kense_theme::tr(st.zh, " match(es) across workspace files?", " 处匹配项吗？此操作将直接修改磁盘文件。"));
        app_controller::open_confirm_dialog(
            st, ide_state::DIALOG_REPLACE_ALL, -1, st.search_query[..],
            kense_theme::tr(st.zh, "Replace Across Workspace?", "确认跨文件批量替换？"), msg[..], now_ms,
        );
    }
    if ui.was_clicked(eid_pcase) { app_controller::change_preference(st, preferences::SEARCH_PRESERVE_CASE, !st.search_preserve_case, 0); }
    if ui.was_clicked(eid_clr) { st.search_query.clear(); app_controller::run_ide_search(st); st.search_collapsed_files.clear(); }
    if ui.was_clicked(eid_mode) { app_controller::change_preference(st, preferences::SEARCH_LIST_MODE, !st.search_list_mode, 0); }
    if ui.was_clicked(eid_col_all) {
        if st.search_collapsed_files.len > 0 {
            st.search_collapsed_files.clear();
        } else {
            for i in st.search_hits.len {
                var exists = false;
                for ci in st.search_collapsed_files.len {
                    if st.search_collapsed_files[ci][..] == st.search_hits[i].file[..] { exists = true; break; }
                }
                if !exists && st.search_collapsed_files.len < 64 {
                    var fn_b: u8[..512] = "";
                    fn_b.append(st.search_hits[i].file[..]);
                    st.search_collapsed_files.push(fn_b);
                }
            }
        }
    }
    if ui.was_clicked(eid_search_editor) { app_controller::open_search_editor(st); }
    kense_motion::register_warm_tooltip(ui, eid_search_editor, kense_theme::tr(st.zh, "Open Search Editor", "打开搜索编辑器"), 0);
    if ui.was_clicked(eid_open_res) {
        if st.search_hits.len > 0 {
            app_controller::open_search_result(st, st.search_hits[0]);
        }
    }

    kense_motion::register_warm_tooltip(ui, eid_go, kense_theme::tr(st.zh, "Refresh Search", "刷新搜索"), 0);
    kense_motion::register_warm_tooltip(ui, eid_clr, kense_theme::tr(st.zh, "Clear Search Results", "清除搜索结果"), 0);
    kense_motion::register_warm_tooltip(ui, eid_mode, kense_theme::tr(st.zh, "Toggle Tree / List View", "切换树形 / 列表视图"), 0);
    kense_motion::register_warm_tooltip(ui, eid_col_all, kense_theme::tr(st.zh, "Collapse / Expand All", "全部折叠 / 展开"), 0);
    kense_motion::register_warm_tooltip(ui, eid_open_res, kense_theme::tr(st.zh, "Open First Result in Editor", "在编辑器中打开结果"), 0);
    kense_motion::register_warm_tooltip(ui, eid_case, kense_theme::tr(st.zh, "Match Case", "区分大小写"), 0);
    kense_motion::register_warm_tooltip(ui, eid_word, kense_theme::tr(st.zh, "Match Whole Word", "全字匹配"), 0);
    kense_motion::register_warm_tooltip(ui, eid_regex, kense_theme::tr(st.zh, "Use Regular Expression", "使用正则表达式"), 0);

    if ui.was_clicked(prev_page) && st.search_page >= SEARCH_PAGE_SIZE { st.search_page -= SEARCH_PAGE_SIZE; }
    if ui.was_clicked(next_page) && st.search_page + SEARCH_PAGE_SIZE < st.search_hits.len { st.search_page += SEARCH_PAGE_SIZE; }
    let old_end = search_page_end(st.search_page, st.search_hits.len);
    for i in st.search_page..old_end {
        if ui.was_clicked(kui_ui::eid_index(eid_rep_one, i)) && st.search_query.len > 0 {
            app_controller::replace_workspace_hits(st, i, now_ms);
            break;
        }
        if ui.was_clicked(kui_ui::eid_index(eid_dismiss, i)) {
            for j in (i + 1)..st.search_hits.len { st.search_hits[j - 1] = st.search_hits[j]; }
            st.search_hits.resize(st.search_hits.len - 1);
            st.search_generation += 1;
            break;
        }
        if ui.was_clicked(kui_ui::eid_index(eid_hit, i)) {
            let h = st.search_hits[i];
            app_controller::open_search_result(st, h);
            if st.sidebar_peek { st.sidebar_peek = false; st.sidebar_peek_leave_ms = 0; }
        }
    }

    let caret_on = kense_motion::caret_visible(now_ms);
    let q_foc = st.active_input == app_controller::INPUT_IDE_SEARCH;

    // Rust `03_rust_search.png` top action row + inline query toggles (`Aa`/`ab`/`.*` inside input!)
    var controls = kui_ui::div(ui).w_full().px_pad(8.0).py_pad(6.0).border_b_1().border_color(p.border).flex_col().gap(5.0)
        .child(
            kui_ui::div(ui).w_full().flex_row().items_center().justify_between().px_pad(2.0)
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "WORKSPACE SEARCH", "工作区搜索")).text_size(10.5).font_semibold().text_color(p.ink_faint))
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(2.0)
                        .child(kui_ui::div(ui).id_u64(eid_go).size(20.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Refresh, 11.0, p.ink_muted)))
                        .child(kui_ui::div(ui).id_u64(eid_clr).size(20.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Close, 11.0, p.ink_muted)))
                        .child(kui_ui::div(ui).id_u64(eid_mode).size(20.0).rounded(4.0).cursor_pointer().bg(if st.search_list_mode { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Grid, 11.0, if st.search_list_mode { p.brand_blue } else { p.ink_muted })))
                        .child(kui_ui::div(ui).id_u64(eid_col_all).size(20.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Minus, 11.0, p.ink_muted)))
                        .child(kui_ui::div(ui).id_u64(eid_search_editor).size(20.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.PageDoc, 11.0, p.ink_muted)))
                        .child(kui_ui::div(ui).id_u64(eid_open_res).size(20.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.ArrowRight, 11.0, p.ink_muted)))
                )
        )
        .child(
            kui_ui::div(ui).w_full().flex_row().items_center().gap(4.0)
                .child(
                    kui_ui::div(ui).id_u64(eid_rep_tog).size(20.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_none()
                        .flex_row().items_center().justify_center()
                        .child(rotating_chevron(ui, kui_ui::eid_hash("kense-srch-rep-rot"), st.search_replace_open, 11.0, p.ink_muted))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_q).flex_1().h(28.0).pl(7.0).pr(3.0).rounded(5.0).cursor_text()
                        .bg(p.bg_composer_in).border_1().border_color(if q_foc { p.brand_blue } else { p.border_strong })
                        .flex_row().items_center().justify_between().gap(3.0)
                        .child(kense_theme::field_content(ui, st.search_query[..], kense_theme::tr(st.zh, "Search", "搜索"), q_foc && caret_on, 12.0, p.ink, p.ink_muted))
                        .child(
                            kui_ui::div(ui).flex_row().items_center().gap(2.0).flex_none()
                                .child(
                                    kui_ui::div(ui).id_u64(eid_case).h(20.0).px_pad(4.0).rounded(3.0).cursor_pointer()
                                        .bg(if st.search_match_case { p.brand_blue.with_alpha(0.24) } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                                        .flex_row().items_center()
                                        .child(kui_ui::text_el(ui, "Aa").text_size(10.5).font_semibold().text_color(if st.search_match_case { p.brand_blue } else { p.ink_muted }))
                                )
                                .child(
                                    kui_ui::div(ui).id_u64(eid_word).h(20.0).px_pad(4.0).rounded(3.0).cursor_pointer()
                                        .bg(if st.search_whole_word { p.brand_blue.with_alpha(0.24) } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                                        .flex_row().items_center()
                                        .child(kui_ui::text_el(ui, "ab").text_size(10.5).font_semibold().text_color(if st.search_whole_word { p.brand_blue } else { p.ink_muted }))
                                )
                                .child(
                                    kui_ui::div(ui).id_u64(eid_regex).h(20.0).px_pad(4.0).rounded(3.0).cursor_pointer()
                                        .bg(if st.search_regex { p.brand_blue.with_alpha(0.24) } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                                        .flex_row().items_center()
                                        .child(kui_ui::text_el(ui, ".*").text_size(10.5).font_semibold().text_color(if st.search_regex { p.brand_blue } else { p.ink_muted }))
                                )
                        )
                )
        );

    let rep_fold = kui::pro_phase(ui, kui_ui::eid_hash("kense-srch-rep-fold"), st.search_replace_open, 0.18, 0.14);
    if rep_fold > 0.01 {
        let rfoc = st.active_input == app_controller::INPUT_IDE_REPLACE;
        let rep_row = kui_ui::div(ui).w_full().pl(24.0).flex_row().items_center().gap(4.0)
            .child(
                kui_ui::div(ui).id_u64(eid_rep).flex_1().h(26.0).pl(7.0).pr(3.0).rounded(5.0).cursor_text()
                    .bg(p.bg_composer_in).border_1().border_color(if rfoc { p.brand_blue } else { p.border_strong })
                    .flex_row().items_center().justify_between().gap(3.0)
                    .child(kense_theme::field_content(ui, st.search_replace[..], kense_theme::tr(st.zh, "Replace", "替换"), rfoc && caret_on, 12.0, p.ink, p.ink_muted))
                    .child(
                        kui_ui::div(ui).id_u64(eid_pcase).h(19.0).px_pad(4.0).rounded(3.0).cursor_pointer().flex_none()
                            .bg(if st.search_preserve_case { p.brand_blue.with_alpha(0.24) } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                            .flex_row().items_center()
                            .child(kui_ui::text_el(ui, "AB").text_size(10.0).font_semibold().text_color(if st.search_preserve_case { p.brand_blue } else { p.ink_muted }))
                    )
            )
            .child(
                kui_ui::div(ui).id_u64(eid_rep_all).h(26.0).px_pad(7.0).rounded(5.0).cursor_pointer().flex_none()
                    .bg(if st.search_hits.len > 0 { p.action_blue } else { p.bg_card })
                    .hover_bg(if st.search_hits.len > 0 { p.action_blue_h } else { p.bg_hover })
                    .border_1().border_color(p.border).flex_row().items_center()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "All", "全部")).text_size(11.0).font_medium().text_color(if st.search_hits.len > 0 { p.white } else { p.ink_muted }))
            );
        controls = controls.child(kui::pro_fold(ui, kui_ui::eid_hash("kense-srch-rep-fbox"), rep_fold, 30.0, rep_row));
    }

    // Details toggle (...)
    controls = controls.child(
        kui_ui::div(ui).w_full().pl(24.0).flex_row().items_center().justify_end()
            .child(
                kui_ui::div(ui).id_u64(eid_det).h(18.0).px_pad(5.0).rounded(4.0).cursor_pointer()
                    .bg(if st.search_details_open { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                    .flex_row().items_center().justify_center()
                    .child(kui::pro_icon(ui, kui::ProIcon.MoreHorizontal, 12.0, p.ink_muted))
            )
    );

    let det_fold = kui::pro_phase(ui, kui_ui::eid_hash("kense-srch-det-fold"), st.search_details_open, 0.18, 0.14);
    if det_fold > 0.01 {
        let det_box = kui_ui::div(ui).w_full().pl(24.0).flex_col().gap(4.0)
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "files to include", "要包含的文件")).text_size(10.5).text_color(p.ink_muted))
            .child(
                kui_ui::div(ui).id_u64(eid_inc).w_full().h(24.0).pl(7.0).pr(3.0).rounded(5.0).cursor_text()
                    .bg(p.bg_composer_in).border_1().border_color(if st.active_input == app_controller::INPUT_SEARCH_INCLUDE { p.brand_blue } else { p.border })
                    .flex_row().items_center().justify_between().gap(3.0)
                    .child(kense_theme::field_content(ui, st.search_include[..], "*.k, src/**", st.active_input == app_controller::INPUT_SEARCH_INCLUDE && caret_on, 11.5, p.ink, p.ink_faint))
                    .child(
                        kui_ui::div(ui).id_u64(eid_open_ed).size(18.0).rounded(3.0).cursor_pointer().flex_none()
                            .bg(if st.search_only_open_ed { p.brand_blue.with_alpha(0.24) } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                            .flex_row().items_center().justify_center()
                            .child(kui::pro_icon(ui, kui::ProIcon.PageDoc, 10.5, if st.search_only_open_ed { p.brand_blue } else { p.ink_muted }))
                    )
            )
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "files to exclude", "要排除的文件")).text_size(10.5).text_color(p.ink_muted))
            .child(
                kui_ui::div(ui).id_u64(eid_exc).w_full().h(24.0).pl(7.0).pr(3.0).rounded(5.0).cursor_text()
                    .bg(p.bg_composer_in).border_1().border_color(if st.active_input == app_controller::INPUT_SEARCH_EXCLUDE { p.brand_blue } else { p.border })
                    .flex_row().items_center().justify_between().gap(3.0)
                    .child(kense_theme::field_content(ui, st.search_exclude[..], "build/**", st.active_input == app_controller::INPUT_SEARCH_EXCLUDE && caret_on, 11.5, p.ink, p.ink_faint))
                    .child(
                        kui_ui::div(ui).id_u64(eid_use_exc).size(18.0).rounded(3.0).cursor_pointer().flex_none()
                            .bg(if st.search_use_excludes { p.brand_blue.with_alpha(0.24) } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                            .flex_row().items_center().justify_center()
                            .child(kui::pro_icon(ui, kui::ProIcon.Filter, 10.5, if st.search_use_excludes { p.brand_blue } else { p.ink_muted }))
                    )
            );
        controls = controls.child(kui::pro_fold(ui, kui_ui::eid_hash("kense-srch-det-fbox"), det_fold, 96.0, det_box));
    }

    // Only the visible page creates widgets. The confirmation and the edit use all selected hits.
    if st.search_hits.len == 0 { st.search_page = 0; }
    else if st.search_page >= st.search_hits.len { st.search_page = ((st.search_hits.len - 1) / SEARCH_PAGE_SIZE) * SEARCH_PAGE_SIZE; }
    let page_end = search_page_end(st.search_page, st.search_hits.len);
    if st.search_hits.len > SEARCH_PAGE_SIZE {
        var page_label: u8[..64] = "";
        format(page_label, st.search_page + 1);
        page_label.append("–");
        format(page_label, page_end);
        page_label.append(" / ");
        format(page_label, st.search_hits.len);
        controls = controls.child(kui_ui::div(ui).w_full().h(24.0).flex_row().items_center().justify_between()
            .child(kui_ui::div(ui).id_u64(prev_page).size(22.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center()
                .child(kui::pro_icon(ui, kui::ProIcon.ChevronLeft, 13.0, if st.search_page > 0 { p.ink } else { p.ink_faint })))
            .child(kui_ui::text_el(ui, page_label[..]).text_size(11.0).text_color(p.ink_secondary))
            .child(kui_ui::div(ui).id_u64(next_page).size(22.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center()
                .child(kui::pro_icon(ui, kui::ProIcon.ChevronRight, 13.0, if page_end < st.search_hits.len { p.ink } else { p.ink_faint }))));
        kense_motion::register_warm_tooltip(ui, prev_page, kense_theme::tr(st.zh, "Previous results", "上一页"), 0);
        kense_motion::register_warm_tooltip(ui, next_page, kense_theme::tr(st.zh, "Next results", "下一页"), 0);
    }
    let owns_list = st.ide_sidebar && !st.sidebar_peek && st.ide_nav == kense_workspace::IDE_NAV_SEARCH;
    let focused = owns_list && st.active_input == app_controller::INPUT_PRIMARY_LIST;
    if owns_list { st.list_rows.clear(); }
    let list_id = kui_ui::eid_index(kui_ui::eid_hash("kense-search-list"), st.search_page);
    var results = kui_ui::div(ui).id_u64(list_id).w_full().flex_1().min_h(0.0).overflow_y_scroll().p(6.0).flex_col().gap(2.0);
    if !st.folder_open && !st.search_only_open_ed {
        results = results.child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Open a folder to search files.", "请先打开文件夹以进行全文搜索。")).text_size(12.0).text_color(p.ink_muted).p(4.0));
    } else if st.search_status != k_tools::SEARCH_OK {
        let label = if st.search_status == k_tools::SEARCH_RUNNING { kense_theme::tr(st.zh, "Searching…", "正在搜索…") }
            else if st.search_status == k_tools::SEARCH_LIMIT { kense_theme::tr(st.zh, "Search limit reached. Narrow the scope.", "超出搜索上限，请缩小搜索范围。") }
            else { kense_theme::tr(st.zh, "Search failed. Check the query and files.", "搜索失败，请检查表达式和文件。") };
        results = results.child(kui_ui::text_el(ui, label).text_size(12.0).text_color(if st.search_status == k_tools::SEARCH_RUNNING { p.ink_muted } else { p.amber }).p(4.0));
    } else if st.search_hits.len == 0 {
        results = results.child(kui_ui::text_el(ui, if st.search_query.len > 0 {
            kense_theme::tr(st.zh, "No results found.", "未找到匹配结果。")
        } else {
            kense_theme::tr(st.zh, "Type to search workspace via ripgrep.", "输入关键词检索整个工作区。")
        }).text_size(12.0).text_color(p.ink_muted).p(4.0));
    } else {
        var matches: i64 = 0;
        var group_files: u8[..512][>..] = [];
        var group_counts: i64[>..] = [];
        for i in st.search_hits.len { matches += st.search_hits[i].match_count; }
        for i in st.search_page..page_end {
            if st.search_only_open_ed && app_controller::open_hit_index(st, st.search_hits[i].file[..]) < 0 { continue; }
            var found: i64 = -1;
            for g in group_files.len {
                if group_files[g][..] == st.search_hits[i].file[..] { found = g; break; }
            }
            if found >= 0 {
                group_counts[found] += st.search_hits[i].match_count;
            } else {
                var fn_b: u8[..512] = "";
                fn_b.append(st.search_hits[i].file[..]);
                group_files.push(fn_b);
                group_counts.push(st.search_hits[i].match_count);
            }
        }
        for g in group_files.len {
            if ui.was_clicked(kui_ui::eid_index(eid_fgrp, g)) {
                var was_col: i64 = -1;
                for ci in st.search_collapsed_files.len {
                    if st.search_collapsed_files[ci][..] == group_files[g][..] { was_col = ci; break; }
                }
                if was_col >= 0 {
                    for j in (was_col + 1)..st.search_collapsed_files.len { st.search_collapsed_files[j - 1] = st.search_collapsed_files[j]; }
                    st.search_collapsed_files.resize(st.search_collapsed_files.len - 1);
                } else if st.search_collapsed_files.len < 64 {
                    st.search_collapsed_files.push(group_files[g]);
                }
            }
        }

        var hdr: u8[..64] = "";
        format(hdr, matches);
        hdr.append(if st.zh { " 条匹配" } else { " matches" });
        if st.search_hits.len <= SEARCH_PAGE_SIZE {
            hdr.append(if st.zh { "，分布于 " } else { " in " });
            format(hdr, group_files.len);
            hdr.append(if st.zh { " 个文件" } else { " files" });
        }
        results = results.child(kui_ui::text_el(ui, hdr[..]).text_size(11.0).text_color(p.ink_faint).px_pad(4.0).pb(3.0));

        if st.search_list_mode {
            // Flat list view (toggled by Tree/List button in Search header)
            for i in st.search_page..page_end {
                let h = st.search_hits[i];
                if st.search_only_open_ed && app_controller::open_hit_index(st, h.file[..]) < 0 { continue; }
                let pos = st.list_rows.len;
                if owns_list { st.list_rows.push(i); }
                let hit_eid = kui_ui::eid_index(eid_hit, i);
                let dis_eid = kui_ui::eid_index(eid_dismiss, i);
                let r1_eid  = kui_ui::eid_index(eid_rep_one, i);
                let h_hot = ui.is_hovered(hit_eid) || ui.is_hovered(dis_eid) || ui.is_hovered(r1_eid);
                let dis_op = kense_motion::hover_reveal_opacity(ui, kui_ui::eid_index(kui_ui::eid_hash("kense-srch-disop"), i), h_hot);
                var loc: u8[>..] = [];
                app_controller::resource_label(st, h.file[..], loc);
                loc.push(':'); format(loc, h.line);
                results = results.child(
                    kense_motion::tactile_row(ui, hit_eid, p.is_dark,
                        kui_ui::div(ui).id_u64(hit_eid).flex_none()
                            .bg(if focused && st.list_pos == pos { p.brand_blue.with_alpha(0.24) }
                                else if focused && kense_workspace::list_selected(pos, st.list_anchor, st.list_pos) { p.bg_active }
                                else { kgpui::transparent_black() })
                            .w_full().px_pad(6.0).py_pad(3.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                            .flex_col().gap(1.0)
                            .child(
                                kui_ui::div(ui).w_full().flex_row().items_center().justify_between().gap(4.0)
                                    .child(
                                        kui_ui::div(ui).flex_row().items_center().gap(5.0).flex_1().overflow_hidden()
                                            .child(kense_theme::render_file_icon(ui, h.file[..], 11.5, p, p.ink))
                                            .child(kui_ui::text_el(ui, loc[..]).text_size(11.0).font_medium().text_color(p.ink).truncate())
                                    )
                                    .child(
                                        if dis_op > 0.02 {
                                            kui_ui::div(ui).opacity(dis_op).flex_row().items_center().gap(2.0).flex_none()
                                                .child(
                                                    if st.search_replace_open {
                                                        kui_ui::div(ui).id_u64(r1_eid).size(16.0).rounded(3.0).cursor_pointer().hover_bg(p.bg_active)
                                                            .flex_row().items_center().justify_center()
                                                            .child(kui::pro_icon(ui, kui::ProIcon.Check, 9.5, p.green))
                                                    } else { kui_ui::div(ui).hidden() }
                                                )
                                                .child(
                                                    kui_ui::div(ui).id_u64(dis_eid).size(16.0).rounded(3.0).cursor_pointer().hover_bg(p.bg_active)
                                                        .flex_row().items_center().justify_center()
                                                        .child(kui::pro_icon(ui, kui::ProIcon.Close, 9.5, p.ink_muted))
                                                )
                                        } else { kui_ui::div(ui).hidden() }
                                    )
                            )
                            .child(kui_ui::text_el(ui, trim(h.preview[..])).text_size(11.0).font_mono().text_color(p.ink_muted).pl(16.0).truncate())
                    )
                );
            }
        } else {
        for g in group_files.len {
            let gf = group_files[g][..];
            var path_label: u8[>..] = [];
            app_controller::resource_label(st, gf, path_label);
            var collapsed = false;
            for ci in st.search_collapsed_files.len {
                if st.search_collapsed_files[ci][..] == gf { collapsed = true; break; }
            }
            var cnt_b: u8[..12] = "";
            format(cnt_b, group_counts[g]);
            results = results.child(
                kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_fgrp, g))
                    .w_full().h(23.0).px_pad(5.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                    .flex_row().items_center().justify_between().gap(6.0)
                    .child(
                        kui_ui::div(ui).flex_row().items_center().gap(5.0).flex_1().overflow_hidden()
                            .child(rotating_chevron(ui, kui_ui::eid_index(kui_ui::eid_hash("kense-srch-grot"), g), !collapsed, 10.0, p.ink_muted))
                            .child(kense_theme::render_file_icon(ui, gf, 12.5, p, p.ink))
                            .child(kui_ui::text_el(ui, path_label[..]).text_size(11.5).font_medium().text_color(p.ink).truncate())
                    )
                    .child(
                        kui_ui::div(ui).h(16.0).px_pad(5.0).rounded_full().bg(p.bg_active).flex_row().items_center()
                            .child(kui_ui::text_el(ui, cnt_b[..]).text_size(10.0).text_color(p.ink_muted))
                    )
            );
            if collapsed { continue; }
            for i in st.search_page..page_end {
                if st.search_hits[i].file[..] != gf { continue; }
                let h = st.search_hits[i];
                let pos = st.list_rows.len;
                if owns_list { st.list_rows.push(i); }
                let hit_eid = kui_ui::eid_index(eid_hit, i);
                let dis_eid = kui_ui::eid_index(eid_dismiss, i);
                let r1_eid  = kui_ui::eid_index(eid_rep_one, i);
                let h_hot = ui.is_hovered(hit_eid) || ui.is_hovered(dis_eid) || ui.is_hovered(r1_eid);
                let dis_op = kense_motion::hover_reveal_opacity(ui, kui_ui::eid_index(kui_ui::eid_hash("kense-srch-disop"), i), h_hot);
                var lnb: u8[..12] = "";
                format(lnb, h.line);
                let prev = h.preview[..];
                let mpos = ci_find_sb(prev, st.search_query[..], st.search_match_case);
                var prev_el = kui_ui::div(ui).flex_1().flex_row().items_center().overflow_hidden();
                if mpos >= 0 && st.search_query.len > 0 && mpos + st.search_query.len <= prev.len {
                    if mpos > 0 {
                        let pre_s = prev[0..mpos];
                        prev_el = prev_el.child(kui_ui::text_el(ui, pre_s).w(gpu_host::measure_mono_width(11.0, pre_s)).flex_none().text_size(11.0).font_mono().text_color(p.ink_muted).whitespace_nowrap());
                    }
                    let mid_s = prev[mpos..mpos + st.search_query.len];
                    let mid_w = gpu_host::measure_mono_width(11.0, mid_s);
                    let rep_preview = st.search_replace_open && st.search_replace.len > 0;
                    prev_el = prev_el.child(
                        kui_ui::div(ui).w(mid_w).flex_none()
                            .bg(if rep_preview { p.red.with_alpha(0.24) } else { p.amber.with_alpha(0.28) }).rounded(2.0).flex_row().items_center()
                            .child(kui_ui::text_el(ui, mid_s).w(mid_w).flex_none().text_size(11.0).font_mono().font_semibold().text_color(if rep_preview { p.red } else { p.ink }).whitespace_nowrap())
                    );
                    if rep_preview {
                        let rep_s = st.search_replace[..];
                        let rep_w = gpu_host::measure_mono_width(11.0, rep_s);
                        prev_el = prev_el.child(
                            kui_ui::div(ui).w(rep_w).flex_none().ml(2.0).bg(p.green.with_alpha(0.24)).rounded(2.0).flex_row().items_center()
                                .child(kui_ui::text_el(ui, rep_s).w(rep_w).flex_none().text_size(11.0).font_mono().font_semibold().text_color(p.green).whitespace_nowrap())
                        );
                    }
                    if mpos + st.search_query.len < prev.len {
                        prev_el = prev_el.child(kui_ui::text_el(ui, prev[mpos + st.search_query.len..prev.len]).text_size(11.0).font_mono().text_color(p.ink_muted).truncate());
                    }
                } else {
                    prev_el = prev_el.child(kui_ui::text_el(ui, prev).text_size(11.0).font_mono().text_color(p.ink_muted).truncate());
                }
                results = results.child(
                    kense_motion::tactile_row(ui, hit_eid, p.is_dark,
                        kui_ui::div(ui).id_u64(hit_eid).flex_none()
                            .bg(if focused && st.list_pos == pos { p.brand_blue.with_alpha(0.24) }
                                else if focused && kense_workspace::list_selected(pos, st.list_anchor, st.list_pos) { p.bg_active }
                                else { kgpui::transparent_black() })
                            .w_full().pl(18.0).pr(4.0).py_pad(2.5).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                            .flex_row().items_center().justify_between().gap(5.0)
                            .child(
                                kui_ui::div(ui).flex_row().items_center().gap(6.0).flex_1().overflow_hidden()
                                    .child(kui_ui::text_el(ui, lnb[..]).text_size(10.0).font_mono().text_color(p.ink_faint))
                                    .child(prev_el)
                            )
                            .child(
                                if dis_op > 0.02 {
                                    kui_ui::div(ui).opacity(dis_op).flex_row().items_center().gap(2.0).flex_none()
                                        .child(
                                            if st.search_replace_open {
                                                kui_ui::div(ui).id_u64(r1_eid).size(16.0).rounded(3.0).cursor_pointer().hover_bg(p.bg_active)
                                                    .flex_row().items_center().justify_center()
                                                    .child(kui::pro_icon(ui, kui::ProIcon.Check, 9.5, p.green))
                                            } else { kui_ui::div(ui).hidden() }
                                        )
                                        .child(
                                            kui_ui::div(ui).id_u64(dis_eid).size(16.0).rounded(3.0).cursor_pointer().hover_bg(p.bg_active)
                                                .flex_row().items_center().justify_center()
                                                .child(kui::pro_icon(ui, kui::ProIcon.Close, 9.5, p.ink_muted))
                                        )
                                } else {
                                    kui_ui::div(ui).hidden()
                                }
                            )
                    )
                );
            }
        }
        }
    }

    if focused && st.list_rows.len > 0 {
        if st.list_pos < 0 || st.list_pos >= st.list_rows.len {
            st.list_pos = if st.list_from_end { st.list_rows.len - 1 } else { 0 };
            st.list_from_end = false;
            st.list_anchor = st.list_pos;
            st.list_reveal = true;
            ui.request_animation_frame();
        }
        if st.list_reveal {
            let view = ui.bounds_of(list_id);
            let row = ui.bounds_of(kui_ui::eid_index(eid_hit, st.list_rows[st.list_pos]));
            if view.size.height > 0.0 && row.size.height > 0.0 {
                let scroll .= ui.state_of(list_id);
                let above = row.origin.y - view.origin.y;
                let below = above + row.size.height - view.size.height;
                if above < 0.0 { scroll.scroll_y = max(0.0, scroll.scroll_y + above - 4.0); }
                else if below > 0.0 { scroll.scroll_y += below + 4.0; }
                st.list_height = max(1.0, min(80.0, view.size.height / (row.size.height + 2.0))) as! i64;
                st.list_reveal = false;
            }
        }
    }
    kui_ui::div(ui).w_full().flex_1().flex_col().overflow_hidden()
        .child(controls)
        .child(results)
}

fn render_scm_view(ui: kui_ui::Ui&, st: app_controller::AppState&, p: kense_theme::KensePalette, now_ms: i64) -> kui_ui::El {
    let eid_msg      = kui_ui::eid_hash("kense-scm-msg");
    let eid_commit   = kui_ui::eid_hash("kense-scm-commit");
    let eid_cm_drop  = kui_ui::eid_hash("kense-scm-commit-drop");
    let eid_refresh  = kui_ui::eid_hash("kense-scm-refresh");
    let eid_tree_tog = kui_ui::eid_hash("kense-scm-tree-tog");
    let eid_stageall = kui_ui::eid_hash("kense-scm-stageall");
    let eid_init     = kui_ui::eid_hash("kense-scm-init");
    let eid_row      = kui_ui::eid_hash("kense-scm-row");
    let eid_open     = kui_ui::eid_hash("kense-scm-open");
    let eid_act      = kui_ui::eid_hash("kense-scm-act");
    let eid_disc     = kui_ui::eid_hash("kense-scm-disc");
    let eid_br_pill  = kui_ui::eid_hash("kense-scm-branch");
    let eid_graph    = kui_ui::eid_hash("kense-scm-graph");
    let eid_stg_hdr  = kui_ui::eid_hash("kense-scm-stg-hdr");
    let eid_chg_hdr  = kui_ui::eid_hash("kense-scm-chg-hdr");
    let eid_cm_row   = kui_ui::eid_hash("kense-scm-cm-row");
    let eid_cm_file  = kui_ui::eid_hash("kense-scm-cm-file");

    if ui.was_clicked(eid_msg) { st.active_input = app_controller::INPUT_SCM_COMMIT; }
    if ui.was_clicked(eid_br_pill) { st.branch_picker_open = !st.branch_picker_open; st.active_input = app_controller::INPUT_BRANCH_NEW; }
    if ui.was_clicked(eid_graph) { st.scm_graph_expanded = !st.scm_graph_expanded; }
    if ui.was_clicked(eid_stg_hdr) { st.scm_staged_expanded = !st.scm_staged_expanded; }
    if ui.was_clicked(eid_chg_hdr) { st.scm_changes_expanded = !st.scm_changes_expanded; }
    if ui.was_clicked(eid_refresh) { app_controller::refresh_git_status(st); }
    if ui.was_clicked(eid_tree_tog) { st.scm_tree_mode = !st.scm_tree_mode; }
    if ui.was_clicked(eid_cm_drop) && st.folder_open {
        let cb = ui.bounds_of(eid_cm_drop);
        let mx: f32 = if cb.size.width > 4.0 { cb.origin.x - 160.0 } else { 70.0 };
        let my: f32 = if cb.size.height > 4.0 { cb.origin.y + cb.size.height + 4.0 } else { 154.0 };
        app_controller::open_context_menu(st, ide_state::CTX_SCM_SPLIT, mx, my, -1, now_ms);
    }

    kense_motion::register_warm_tooltip(ui, eid_cm_drop, kense_theme::tr(st.zh, "More Git Actions (Push, Pull, Amend, Stash)", "更多 Git 操作（推送、拉取、修补、储藏）"), 0);
    kense_motion::register_warm_tooltip(ui, eid_refresh, kense_theme::tr(st.zh, "Refresh Source Control", "刷新源代码管理"), 0);
    kense_motion::register_warm_tooltip(ui, eid_tree_tog, kense_theme::tr(st.zh, "Toggle Tree / List View", "切换树形 / 列表视图"), 0);
    kense_motion::register_warm_tooltip(ui, eid_stageall, kense_theme::tr(st.zh, "Stage All Changes", "暂存所有更改"), 0);

    for ci in st.git_commits.len {
        if ui.was_clicked(kui_ui::eid_index(eid_cm_row, ci)) {
            var hcopy: u8[..16] = "";
            hcopy.append(st.git_commits[ci].hash[..]);
            app_controller::select_commit_for_details(st, hcopy[..], now_ms);
            break;
        }
    }
    for cfi in st.selected_commit_files.len {
        if ui.was_clicked(kui_ui::eid_index(eid_cm_file, cfi)) {
            var hcopy: u8[..16] = "";
            hcopy.append(st.selected_commit_hash[..]);
            var fcopy: u8[..256] = "";
            fcopy.append(st.selected_commit_files[cfi][..]);
            app_controller::open_commit_diff(st, hcopy[..], fcopy[..], now_ms);
            break;
        }
    }
    if ui.was_clicked(eid_init) && st.folder_open {
        var gl: u8[>..] = [];
        if git_ops::git_init(app_controller::git_root(st), gl) {
            app_controller::refresh_git_status(st);
            app_controller::show_toast(st, kense_theme::tr(st.zh, "Git repository initialized", "已初始化 Git 仓库"), now_ms);
        }
    }
    if ui.was_clicked(eid_stageall) && st.folder_open {
        app_controller::request_git_action(st, async_worker::GIT_ACT_STAGEALL, "", "", now_ms);
    }
    if ui.was_clicked(eid_commit) && st.folder_open {
        if st.scm_commit_msg.len == 0 {
            app_controller::show_toast(st, kense_theme::tr(st.zh, "Enter a commit message first", "请先填写提交说明"), now_ms);
        } else {
            app_controller::request_git_action(st, async_worker::GIT_ACT_COMMIT, "", st.scm_commit_msg[..], now_ms);
        }
    }

    for i in st.git_changes.len {
        let ch = st.git_changes[i];
        let r_eid = kui_ui::eid_index(eid_row, i);
        if ui.was_right_clicked(r_eid) {
            let rb = ui.bounds_of(r_eid);
            let mx: f32 = if ui.mouse_pos.x > 10.0 { ui.mouse_pos.x } else { rb.origin.x + 28.0 };
            let my: f32 = if ui.mouse_pos.y > 10.0 { ui.mouse_pos.y } else { rb.origin.y + 16.0 };
            app_controller::open_context_menu(st, ide_state::CTX_SCM_FILE, mx, my, i, now_ms);
            break;
        }
        if ui.was_clicked(kui_ui::eid_index(eid_open, i)) {
            var rp: u8[..256] = "";
            rp.append(ch.rel_path[..]);
            app_controller::open_git_file(st, rp[..]);
            break;
        } else if ui.was_clicked(kui_ui::eid_index(eid_act, i)) {
            if ch.staged { app_controller::request_git_action(st, async_worker::GIT_ACT_UNSTAGE, ch.rel_path[..], "", now_ms); }
            else { app_controller::request_git_action(st, async_worker::GIT_ACT_STAGE, ch.rel_path[..], "", now_ms); }
            break;
        } else if ui.was_clicked(kui_ui::eid_index(eid_disc, i)) && !ch.staged {
            var dmsg: u8[>..] = [];
            dmsg.append(kense_theme::tr(st.zh, "Discard all unstaged changes in ", "确定放弃 "));
            dmsg.append(ch.rel_path[..]);
            dmsg.append(kense_theme::tr(st.zh, "? This cannot be undone.", " 中的所有未暂存更改吗？此操作无法撤销。"));
            app_controller::open_confirm_dialog(
                st, ide_state::DIALOG_DISCARD_GIT, i, ch.rel_path[..],
                kense_theme::tr(st.zh, "Discard Changes?", "确认放弃更改？"), dmsg[..], now_ms,
            );
            break;
        } else if ui.was_clicked(r_eid) {
            app_controller::open_diff_for_file(st, ch.rel_path[..], ch.staged, now_ms);
            if st.sidebar_peek { st.sidebar_peek = false; st.sidebar_peek_leave_ms = 0; }
        }
    }

    if !st.folder_open {
        return kui_ui::div(ui).w_full().flex_1().p(12.0)
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Open a folder to use Source Control.", "请先打开文件夹以使用源代码管理。")).text_size(12.5).text_color(p.ink_muted));
    }
    if !st.git_is_repo {
        return kui_ui::div(ui).w_full().flex_1().p(12.0).flex_col().gap(10.0)
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "The open folder does not currently have a Git repository.", "当前文件夹尚未初始化 Git 仓库。")).text_size(12.5).text_color(p.ink_secondary))
            .child(
                kui_ui::div(ui).id_u64(eid_init).w_full().h(30.0).rounded(6.0).cursor_pointer()
                    .bg(p.action_blue).hover_bg(p.action_blue_h).flex_row().items_center().justify_center()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Initialize Repository", "初始化仓库")).text_size(12.5).font_medium().text_color(p.white))
            );
    }

    let foc = st.active_input == app_controller::INPUT_SCM_COMMIT;
    let caret_on = kense_motion::caret_visible(now_ms);

    var sync_str: u8[..24] = "";
    if st.git_behind > 0 || st.git_ahead > 0 {
        sync_str.append("↓");
        format(sync_str, st.git_behind);
        sync_str.append(" ↑");
        format(sync_str, st.git_ahead);
    }

    // Multi-Repo Git switcher strip (auto-discovered nested repos in monorepo workspaces)
    var multi_repo_bar = kui_ui::div(ui).hidden();
    if st.git_repos.len > 1 {
        let eid_repo_btn = kui_ui::eid_hash("kense-scm-repo-btn");
        for ri in st.git_repos.len {
            if ui.was_clicked(kui_ui::eid_index(eid_repo_btn, ri)) {
                app_controller::select_git_repo(st, ri as! i32, now_ms);
                break;
            }
        }
        var rrow = kui_ui::div(ui).w_full().flex_row().items_center().gap(4.0).overflow_hidden();
        let max_r = if st.git_repos.len > 4 { 4 } else { st.git_repos.len };
        for ri in max_r {
            let active_r = st.git_active_repo == (ri as! i32);
            let rname = app_controller::file_basename(st.git_repos[ri][..]);
            rrow = rrow.child(
                kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_repo_btn, ri)).h(20.0).px_pad(6.0).rounded(4.0).cursor_pointer()
                    .bg(if active_r { p.bg_active } else { p.bg_card }).hover_bg(p.bg_hover)
                    .border_1().border_color(if active_r { p.brand_blue } else { p.border })
                    .flex_row().items_center()
                    .child(kui_ui::text_el(ui, rname).text_size(10.5).font_mono().text_color(if active_r { p.brand_blue } else { p.ink_secondary }).truncate())
            );
        }
        multi_repo_bar = rrow;
    }

    // Decluttered Rust KStudio top box: Multi-Repo + Branch pill + Commit message + Primary Commit Split-Button (`[✓ 提交 | ▾]`)
    let top_box = kui_ui::div(ui).w_full().p(8.0).border_b_1().border_color(p.border).flex_col().gap(6.0)
        .child(multi_repo_bar)
        .child(
            kui_ui::div(ui).w_full().flex_row().items_center().gap(4.0)
                .child(
                    kui_ui::div(ui).id_u64(eid_br_pill).flex_1().h(24.0).px_pad(7.0).rounded(5.0).cursor_pointer()
                        .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border)
                        .flex_row().items_center().justify_between().gap(5.0)
                        .child(
                            kui_ui::div(ui).flex_row().items_center().gap(5.0).flex_1().overflow_hidden()
                                .child(kui::pro_icon(ui, kui::ProIcon.GitBranch, 11.5, p.brand_blue))
                                .child(kui_ui::text_el(ui, if st.git_branch.len > 0 { st.git_branch[..] } else { "HEAD" }).text_size(11.5).font_semibold().text_color(p.ink).truncate())
                        )
                        .child(
                            kui_ui::div(ui).flex_row().items_center().gap(3.0).flex_none()
                                .child(if sync_str.len > 0 { kui_ui::text_el(ui, sync_str[..]).text_size(10.0).text_color(p.brand_blue) } else { kui_ui::div(ui).hidden() })
                                .child(kui::pro_icon(ui, kui::ProIcon.ChevronDown, 10.0, p.ink_faint))
                        )
                )
                .child(kui_ui::div(ui).id_u64(eid_tree_tog).size(24.0).rounded(5.0).cursor_pointer().bg(if st.scm_tree_mode { p.bg_active } else { p.bg_card }).hover_bg(p.bg_hover).border_1().border_color(p.border).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Grid, 11.5, if st.scm_tree_mode { p.brand_blue } else { p.ink_muted })))
                .child(kui_ui::div(ui).id_u64(eid_refresh).size(24.0).rounded(5.0).cursor_pointer().bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Refresh, 11.5, p.ink_muted)))
        )
        .child(
            kui_ui::div(ui).id_u64(eid_msg).w_full().h(28.0).px_pad(8.0).rounded(5.0).cursor_text()
                .bg(p.bg_composer_in).border_1().border_color(if foc { p.brand_blue } else { p.border_strong })
                .flex_row().items_center()
                .child(kense_theme::field_content(ui, st.scm_commit_msg[..], kense_theme::tr(st.zh, "Message (Cmd+Enter to commit)", "提交说明（Cmd+Enter 提交）"), foc && caret_on, 12.0, p.ink, p.ink_muted))
        )
        .child(
            kui_ui::div(ui).w_full().h(28.0).rounded(6.0).overflow_hidden().bg(p.action_blue)
                .flex_row().items_center()
                .child(
                    kui_ui::div(ui).id_u64(eid_commit).flex_1().h_full().cursor_pointer()
                        .hover_bg(p.action_blue_h).flex_row().items_center().justify_center().gap(5.0)
                        .child(kui::pro_icon(ui, kui::ProIcon.Check, 12.0, p.white))
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Commit", "提交")).text_size(12.0).font_medium().text_color(p.white))
                )
                .child(kui_ui::div(ui).w(1.0).h(16.0).bg(p.white.with_alpha(0.28)))
                .child(
                    kui_ui::div(ui).id_u64(eid_cm_drop).w(26.0).h_full().cursor_pointer()
                        .hover_bg(p.action_blue_h).flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.ChevronDown, 11.0, p.white))
                )
        );

    var staged_cnt: i64 = 0;
    var unstaged_cnt: i64 = 0;
    for i in st.git_changes.len {
        if st.git_changes[i].staged { staged_cnt += 1; } else { unstaged_cnt += 1; }
    }

    var list = kui_ui::div(ui).id_u64(kui_ui::eid_hash("kense-scm-list")).w_full().flex_1().min_h(0.0).overflow_y_scroll().p(6.0).flex_col().gap(2.0);
    if st.git_changes.len == 0 {
        list = list.child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Working tree clean.", "工作区干净，暂无变更。")).text_size(12.0).text_color(p.ink_muted).p(6.0));
    } else {
        if staged_cnt > 0 {
            var sc_b: u8[..12] = ""; format(sc_b, staged_cnt);
            list = list.child(
                kui_ui::div(ui).id_u64(eid_stg_hdr).w_full().h(23.0).px_pad(4.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                    .flex_row().items_center().justify_between()
                    .child(
                        kui_ui::div(ui).flex_row().items_center().gap(4.0)
                            .child(rotating_chevron(ui, kui_ui::eid_hash("kense-scm-stg-rot"), st.scm_staged_expanded, 10.5, p.ink_muted))
                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "STAGED CHANGES", "已暂存更改")).text_size(10.5).font_semibold().text_color(p.ink_muted))
                    )
                    .child(
                        kui_ui::div(ui).h(16.0).px_pad(5.0).rounded_full().bg(p.bg_active).flex_row().items_center()
                            .child(kui_ui::text_el(ui, sc_b[..]).text_size(10.0).text_color(p.ink_muted))
                    )
            );
            let stg_fold = kui::pro_phase(ui, kui_ui::eid_hash("kense-scm-stg-fold"), st.scm_staged_expanded, 0.18, 0.14);
            if stg_fold > 0.01 {
                var stg_box = kui_ui::div(ui).w_full().flex_col().gap(1.0);
                for i in st.git_changes.len {
                    let ch = st.git_changes[i];
                    if !ch.staged { continue; }
                    let r_eid = kui_ui::eid_index(eid_row, i);
                    let o_eid = kui_ui::eid_index(eid_open, i);
                    let a_eid = kui_ui::eid_index(eid_act, i);
                    let r_hot = ui.is_hovered(r_eid) || ui.is_hovered(o_eid) || ui.is_hovered(a_eid);
                    let a_op = kense_motion::hover_reveal_opacity(ui, kui_ui::eid_index(kui_ui::eid_hash("kense-scm-sop"), i), r_hot);
                    let stag = if ch.status == ide_state::GIT_ADDED { "A" } else if ch.status == ide_state::GIT_DELETED { "D" } else if ch.status == ide_state::GIT_RENAMED { "R" } else { "M" };
                    let scol = if ch.status == ide_state::GIT_DELETED { p.red } else if ch.status == ide_state::GIT_MODIFIED { p.amber } else { p.green };
                    stg_box = stg_box.child(
                        kense_motion::tactile_row(ui, r_eid, p.is_dark,
                            kui_ui::div(ui).id_u64(r_eid).w_full().h(22.0).px_pad(6.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                                .flex_row().items_center().justify_between().gap(4.0)
                                .child(
                                    kui_ui::div(ui).flex_row().items_center().gap(5.0).flex_1().overflow_hidden()
                                        .child(kense_theme::render_file_icon(ui, ch.rel_path[..], 12.5, p, scol))
                                        .child(kui_ui::text_el(ui, ch.rel_path[..]).text_size(11.5).text_color(scol).truncate())
                                )
                                .child(
                                    kui_ui::div(ui).flex_row().items_center().gap(2.0).flex_none()
                                        .child(
                                            if a_op > 0.02 {
                                                kui_ui::div(ui).opacity(a_op).flex_row().items_center().gap(2.0)
                                                    .child(kui_ui::div(ui).id_u64(o_eid).size(17.0).rounded(3.0).cursor_pointer().hover_bg(p.bg_active).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.PageDoc, 10.0, p.ink_muted)))
                                                    .child(kui_ui::div(ui).id_u64(a_eid).size(17.0).rounded(3.0).cursor_pointer().hover_bg(p.bg_active).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Minus, 10.5, p.ink_muted)))
                                            } else {
                                                kui_ui::div(ui).hidden()
                                            }
                                        )
                                        .child(kui_ui::text_el(ui, stag).text_size(10.5).font_mono().font_semibold().text_color(scol))
                                )
                        )
                    );
                }
                list = list.child(kui::pro_fold(ui, kui_ui::eid_hash("kense-scm-stg-fbox"), stg_fold, 90.0, stg_box));
            }
        }
        if unstaged_cnt > 0 {
            var uc_b: u8[..12] = ""; format(uc_b, unstaged_cnt);
            let chg_hot = ui.is_hovered(eid_chg_hdr) || ui.is_hovered(eid_stageall);
            let stg_all_op = kense_motion::hover_reveal_opacity(ui, kui_ui::eid_hash("kense-scm-sa-op"), chg_hot);
            list = list.child(
                kui_ui::div(ui).w_full().h(23.0).px_pad(4.0).rounded(4.0).hover_bg(p.bg_hover)
                    .flex_row().items_center().justify_between()
                    .child(
                        kui_ui::div(ui).id_u64(eid_chg_hdr).cursor_pointer().flex_row().items_center().gap(4.0)
                            .child(rotating_chevron(ui, kui_ui::eid_hash("kense-scm-chg-rot"), st.scm_changes_expanded, 10.5, p.ink_muted))
                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "CHANGES", "更改")).text_size(10.5).font_semibold().text_color(p.ink_muted))
                    )
                    .child(
                        kui_ui::div(ui).flex_row().items_center().gap(4.0)
                            .child(
                                kui_ui::div(ui).id_u64(eid_stageall).opacity(stg_all_op).size(18.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_active)
                                    .flex_row().items_center().justify_center()
                                    .child(kui::pro_icon(ui, kui::ProIcon.Plus, 11.0, p.ink_muted))
                            )
                            .child(
                                kui_ui::div(ui).h(16.0).px_pad(5.0).rounded_full().bg(p.bg_active).flex_row().items_center()
                                    .child(kui_ui::text_el(ui, uc_b[..]).text_size(10.0).text_color(p.ink_muted))
                            )
                    )
            );
            let chg_fold = kui::pro_phase(ui, kui_ui::eid_hash("kense-scm-chg-fold"), st.scm_changes_expanded, 0.18, 0.14);
            if chg_fold > 0.01 {
                var chg_box = kui_ui::div(ui).w_full().flex_col().gap(1.0);
                var last_dir: u8[..160] = "";
                for i in st.git_changes.len {
                    let ch = st.git_changes[i];
                    if ch.staged { continue; }
                    let rp = ch.rel_path[..];
                    var disp_name = rp;
                    var indent_px: f32 = 6.0;
                    if st.scm_tree_mode {
                        var slash: i64 = -1;
                        for si in rp.len { if rp[si] == '/' { slash = si; } }
                        if slash > 0 {
                            let dir_p = rp[0..slash];
                            disp_name = rp[(slash + 1)..rp.len];
                            indent_px = 18.0;
                            if last_dir[..] != dir_p {
                                last_dir.clear();
                                let dn = if dir_p.len > 160 { 160 } else { dir_p.len };
                                last_dir.append(dir_p[0..dn]);
                                chg_box = chg_box.child(
                                    kui_ui::div(ui).w_full().h(20.0).px_pad(6.0).flex_row().items_center().gap(5.0)
                                        .child(kense_theme::render_folder_icon(ui, dir_p, true, 12.0, p, p.ink_muted))
                                        .child(kui_ui::text_el(ui, dir_p).text_size(11.0).font_medium().text_color(p.ink_muted).truncate())
                                );
                            }
                        }
                    }
                    let tag = if ch.status == ide_state::GIT_CONFLICT { "!" } else if ch.status == ide_state::GIT_UNTRACKED { "U" } else if ch.status == ide_state::GIT_DELETED { "D" } else { "M" };
                    let col = if ch.status == ide_state::GIT_CONFLICT || ch.status == ide_state::GIT_DELETED { p.red } else if ch.status == ide_state::GIT_UNTRACKED { p.green } else { p.amber };
                    let r_eid = kui_ui::eid_index(eid_row, i);
                    let o_eid = kui_ui::eid_index(eid_open, i);
                    let d_eid = kui_ui::eid_index(eid_disc, i);
                    let a_eid = kui_ui::eid_index(eid_act, i);
                    let r_hot = ui.is_hovered(r_eid) || ui.is_hovered(o_eid) || ui.is_hovered(d_eid) || ui.is_hovered(a_eid);
                    let a_op = kense_motion::hover_reveal_opacity(ui, kui_ui::eid_index(kui_ui::eid_hash("kense-scm-uop"), i), r_hot);
                    chg_box = chg_box.child(
                        kense_motion::tactile_row(ui, r_eid, p.is_dark,
                            kui_ui::div(ui).id_u64(r_eid).w_full().h(22.0).pl(indent_px).pr(6.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                                .flex_row().items_center().justify_between().gap(4.0)
                                .child(
                                    kui_ui::div(ui).flex_row().items_center().gap(5.0).flex_1().overflow_hidden()
                                        .child(kense_theme::render_file_icon(ui, ch.rel_path[..], 12.5, p, col))
                                        .child(kui_ui::text_el(ui, disp_name).text_size(11.5).text_color(col).truncate())
                                )
                                .child(
                                    kui_ui::div(ui).flex_row().items_center().gap(2.0).flex_none()
                                        .child(
                                            if a_op > 0.02 {
                                                kui_ui::div(ui).opacity(a_op).flex_row().items_center().gap(2.0)
                                                    .child(kui_ui::div(ui).id_u64(o_eid).size(17.0).rounded(3.0).cursor_pointer().hover_bg(p.bg_active).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.PageDoc, 10.0, p.ink_muted)))
                                                    .child(kui_ui::div(ui).id_u64(d_eid).size(17.0).rounded(3.0).cursor_pointer().hover_bg(p.bg_active).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Refresh, 10.0, p.ink_faint)))
                                                    .child(kui_ui::div(ui).id_u64(a_eid).size(17.0).rounded(3.0).cursor_pointer().hover_bg(p.bg_active).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Plus, 10.5, p.ink_muted)))
                                            } else {
                                                kui_ui::div(ui).hidden()
                                            }
                                        )
                                        .child(kui_ui::text_el(ui, tag).text_size(10.5).font_mono().font_semibold().text_color(col))
                                )
                        )
                    );
                }
                list = list.child(kui::pro_fold(ui, kui_ui::eid_hash("kense-scm-chg-fbox"), chg_fold, 140.0, chg_box));
            }
        }
    }

    // Collapsible Commit Graph pane with branch-lane colored dots + vertical rail!
    var graph_sec = kui_ui::div(ui).w_full().flex_col().border_t_1().border_color(p.border)
        .child(
            kui_ui::div(ui).id_u64(eid_graph).w_full().h(26.0).px_pad(10.0).cursor_pointer().hover_bg(p.bg_hover)
                .flex_row().items_center().gap(6.0)
                .child(rotating_chevron(ui, kui_ui::eid_hash("kense-scm-gr-rot"), st.scm_graph_expanded, 11.0, p.ink_muted))
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "GRAPH", "提交图谱")).text_size(10.5).font_semibold().text_color(p.ink_muted))
        );
    let gr_fold = kui::pro_phase(ui, kui_ui::eid_hash("kense-scm-gr-fold"), st.scm_graph_expanded, 0.20, 0.16);
    if gr_fold > 0.01 {
        var glist = kui_ui::div(ui).w_full().max_h(168.0).overflow_y_scroll().px_pad(8.0).pb(6.0).flex_col().gap(1.0);
        if st.git_commits.len == 0 {
            glist = glist.child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "No commits yet", "暂无提交记录")).text_size(11.5).text_color(p.ink_faint).px_pad(4.0));
        } else {
            for ci in st.git_commits.len {
                let cm = st.git_commits[ci];
                let sel_cm = st.selected_commit_hash[..] == cm.hash[..];
                let lane_col = if ci == 0 || sel_cm { p.brand_blue }
                               else if (ci % 3) == 1 { p.green }
                               else { p.amber };
                let cm_eid = kui_ui::eid_index(eid_cm_row, ci);
                glist = glist.child(
                    kense_motion::tactile_row(ui, cm_eid, p.is_dark,
                        kui_ui::div(ui).id_u64(cm_eid)
                            .w_full().h(22.0).px_pad(4.0).rounded(4.0).cursor_pointer()
                            .bg(if sel_cm { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                            .flex_row().items_center().justify_between().gap(6.0)
                            .child(
                                kui_ui::div(ui).flex_row().items_center().gap(7.0).flex_1().overflow_hidden()
                                    .child(
                                        kui_ui::div(ui).w(10.0).h_full().flex_none().relative().flex_row().items_center().justify_center()
                                            .child(kui_ui::div(ui).absolute().top(0.0).bottom(0.0).w(1.5).bg(lane_col.with_alpha(0.38)))
                                            .child(kui_ui::div(ui).size(7.0).rounded_full().bg(lane_col).border_1().border_color(p.bg_card_pane))
                                    )
                                    .child(kui_ui::text_el(ui, cm.subject[..]).text_size(11.5).text_color(if ci == 0 || sel_cm { p.ink } else { p.ink_secondary }).truncate())
                                    .child(
                                        if ci == 0 && st.git_branch.len > 0 {
                                            kui_ui::div(ui).h(15.0).px_pad(5.0).rounded(4.0).flex_none()
                                                .bg(p.brand_blue.with_alpha(0.16)).border_1().border_color(p.brand_blue.with_alpha(0.45))
                                                .flex_row().items_center()
                                                .child(kui_ui::text_el(ui, st.git_branch[..]).text_size(9.5).font_mono().font_semibold().text_color(p.brand_blue))
                                        } else { kui_ui::div(ui).hidden() }
                                    )
                            )
                            .child(kui_ui::text_el(ui, if st.commit_hashes { cm.hash[..] } else { "" }).text_size(10.0).font_mono().text_color(if sel_cm { p.brand_blue } else { p.ink_faint }))
                    )
                );
                if sel_cm && st.selected_commit_files.len > 0 {
                    for cfi in st.selected_commit_files.len {
                        glist = glist.child(
                            kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_cm_file, cfi))
                                .w_full().pl(20.0).pr(4.0).py_pad(2.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                                .flex_row().items_center().gap(5.0)
                                .child(kense_theme::render_file_icon(ui, st.selected_commit_files[cfi][..], 11.5, p, p.ink_secondary))
                                .child(kui_ui::text_el(ui, st.selected_commit_files[cfi][..]).text_size(11.0).text_color(p.ink_secondary).truncate())
                        );
                        if cfi >= 8 { break; }
                    }
                }
                if ci >= 14 { break; }
            }
        }
        graph_sec = graph_sec.child(kui::pro_fold(ui, kui_ui::eid_hash("kense-scm-gr-fbox"), gr_fold, 150.0, glist));
    }

    var ext_scm_sec = kui_ui::div(ui).w_full().flex_col().border_t_1().border_color(p.border);
    if st.ext_scm_snapshot.len > 0 {
        ext_scm_sec = ext_scm_sec
            .child(kui_ui::div(ui).w_full().h(26.0).px_pad(10.0).flex_row().items_center()
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "EXTENSION SCM", "扩展源代码管理")).text_size(10.5).font_semibold().text_color(p.ink_muted)))
            .child(kui_ui::div(ui).w_full().px_pad(10.0).pb(8.0)
                .child(kui_ui::text_el(ui, st.ext_scm_snapshot[..]).text_size(10.5).font_mono().text_color(p.ink_secondary).truncate()));
    }

    kui_ui::div(ui).w_full().flex_1().flex_col().overflow_hidden()
        .child(top_box)
        .child(list)
        .child(ext_scm_sec)
        .child(graph_sec)
}

fn render_debug_view(ui: kui_ui::Ui&, st: app_controller::AppState&, p: kense_theme::KensePalette, now_ms: i64) -> kui_ui::El {
    let eid_run      = kui_ui::eid_hash("kense-dbg-run");
    let eid_cfg_drop = kui_ui::eid_hash("kense-dbg-cfg-drop");
    let eid_vars_hdr = kui_ui::eid_hash("kense-dbg-vars-hdr");
    let eid_wtch_hdr = kui_ui::eid_hash("kense-dbg-wtch-hdr");
    let eid_wtch_add = kui_ui::eid_hash("kense-dbg-wtch-add");
    let eid_wtch_del = kui_ui::eid_hash("kense-dbg-wtch-del");
    let eid_stk_hdr  = kui_ui::eid_hash("kense-dbg-stk-hdr");
    let eid_bp_hdr   = kui_ui::eid_hash("kense-dbg-bp-hdr");
    let eid_bp_clr   = kui_ui::eid_hash("kense-dbg-bp-clr");
    let eid_bp_row   = kui_ui::eid_hash("kense-dbg-bp-row");
    let eid_bp_tog   = kui_ui::eid_hash("kense-dbg-bp-tog");
    let eid_tsk_test = kui_ui::eid_hash("kense-dbg-tsk-test");
    let eid_tsk_ver  = kui_ui::eid_hash("kense-dbg-tsk-ver");
    let eid_frm_row  = kui_ui::eid_hash("kense-dbg-frm-row");
    let eid_var_exp  = kui_ui::eid_hash("kense-dbg-var-exp");

    if ui.was_clicked(eid_run) {
        if st.debug_config_idx >= 0 && st.debug_config_idx < st.dap_configs.len {
            app_controller::start_live_debug(st, st.debug_config_idx, now_ms);
        } else {
            st.debug_toolbar_active = true;
            app_controller::run_debug_config(st, now_ms);
        }
    }
    if ui.was_clicked(eid_cfg_drop) {
        let cb = ui.bounds_of(eid_cfg_drop);
        let mx: f32 = if cb.size.width > 4.0 { cb.origin.x } else { 70.0 };
        let my: f32 = if cb.size.height > 4.0 { cb.origin.y + cb.size.height + 4.0 } else { 114.0 };
        app_controller::open_context_menu(st, ide_state::CTX_RUN_SPLIT, mx, my, -1, now_ms);
    }
    if ui.was_clicked(eid_vars_hdr) { st.debug_vars_expanded = !st.debug_vars_expanded; }
    if ui.was_clicked(eid_wtch_hdr) { st.debug_watch_expanded = !st.debug_watch_expanded; }
    if ui.was_clicked(eid_wtch_add) {
        st.watch_input_open = true;
        st.debug_watch_expanded = true;
        st.watch_input_buf.clear();
        st.active_input = app_controller::INPUT_WATCH_EXPR;
    }
    for wi in st.debug_watches.len {
        if ui.was_clicked(kui_ui::eid_index(eid_wtch_del, wi)) {
            for j in (wi + 1)..st.debug_watches.len { st.debug_watches[j - 1] = st.debug_watches[j]; }
            st.debug_watches.resize(st.debug_watches.len - 1);
            break;
        }
    }
    if ui.was_clicked(eid_stk_hdr) { st.debug_stack_expanded = !st.debug_stack_expanded; }
    if ui.was_clicked(eid_bp_hdr) { st.debug_bp_expanded = !st.debug_bp_expanded; }
    if ui.was_clicked(eid_bp_clr) {
        st.breakpoints.clear();
        app_controller::sync_live_breakpoints(st);
    }
    if ui.was_clicked(eid_tsk_test) { app_controller::run_task_in_terminal(st, "make test", now_ms); }
    if ui.was_clicked(eid_tsk_ver) { app_controller::run_task_in_terminal(st, "make verify", now_ms); }
    for bi in st.breakpoints.len {
        if ui.was_clicked(kui_ui::eid_index(eid_bp_tog, bi)) {
            st.breakpoints[bi].enabled = !st.breakpoints[bi].enabled;
            app_controller::sync_live_breakpoints(st);
            break;
        }
        if ui.was_clicked(kui_ui::eid_index(eid_bp_row, bi)) {
            let bp = st.breakpoints[bi];
            app_controller::open_file_by_rel_path(st, bp.rel_path[..], bp.line);
        }
    }

    let cfg_lbl = if st.debug_config_idx >= 0 && st.debug_config_idx < st.dap_configs.len {
                      st.dap_configs[st.debug_config_idx].name[..]
                  } else if st.debug_config_idx == 1 { "k verify --solver builtin" }
                  else if st.debug_config_idx == 2 { "k --jit (Active File)" }
                  else { "Launch K Program (k dap)" };

    // Top Green Play + Launch Config Dropdown Pill (aligned with Rust KStudio `12_rust_manage_menu.png`)
    let top_bar = kui_ui::div(ui).w_full().p(8.0).border_b_1().border_color(p.border).flex_row().items_center().gap(5.0)
        .child(
            kui_ui::div(ui).id_u64(eid_run).size(26.0).rounded(5.0).cursor_pointer().flex_none()
                .bg(p.green.with_alpha(0.18)).hover_bg(p.green.with_alpha(0.30)).border_1().border_color(p.green.with_alpha(0.45))
                .flex_row().items_center().justify_center()
                .child(kui::pro_icon(ui, kui::ProIcon.Play, 12.0, p.green))
        )
        .child(
            kui_ui::div(ui).id_u64(eid_cfg_drop).flex_1().h(26.0).px_pad(8.0).rounded(5.0).cursor_pointer()
                .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border_strong)
                .flex_row().items_center().justify_between().gap(4.0)
                .child(kui_ui::text_el(ui, cfg_lbl).text_size(11.5).font_medium().text_color(p.ink).truncate())
                .child(kui::pro_icon(ui, kui::ProIcon.ChevronDown, 10.5, p.ink_muted))
        );

    var body = kui_ui::div(ui).id_u64(kui_ui::eid_hash("kense-dbg-list")).w_full().flex_1().min_h(0.0).overflow_y_scroll().p(8.0).flex_col().gap(6.0);

    // 1. VARIABLES accordion
    body = body.child(
        kui_ui::div(ui).id_u64(eid_vars_hdr).w_full().h(23.0).px_pad(4.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
            .flex_row().items_center().gap(5.0)
            .child(rotating_chevron(ui, kui_ui::eid_hash("kense-dbg-vrot"), st.debug_vars_expanded, 10.5, p.ink_muted))
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "VARIABLES", "变量")).text_size(10.5).font_semibold().text_color(p.ink_muted))
    );
    let v_fold = kui::pro_phase(ui, kui_ui::eid_hash("kense-dbg-vfold"), st.debug_vars_expanded, 0.18, 0.14);
    if v_fold > 0.01 {
        var vbox = kui_ui::div(ui).w_full().pl(10.0).pr(4.0).flex_col().gap(2.0);
        if st.dap_vars.len > 0 {
            let vmax = if st.dap_vars.len > 28 { 28 } else { st.dap_vars.len };
            for vi in vmax {
                let dv = st.dap_vars[vi];
                let veid = kui_ui::eid_index(eid_var_exp, vi);
                if dv.var_ref > 0 && ui.was_clicked(veid) {
                    app_controller::dap_expand_var(st, dv.var_ref, dv.depth);
                }
                let ind: f32 = (dv.depth * 10) + 0.0;
                vbox = vbox.child(
                    kui_ui::div(ui).id_u64(veid).w_full().h(20.0).pl(ind).rounded(3.0).hover_bg(p.bg_hover)
                        .cursor_pointer().flex_row().items_center().justify_between().gap(4.0)
                        .child(
                            kui_ui::div(ui).flex_row().items_center().gap(3.0).overflow_hidden()
                                .child(if dv.var_ref > 0 { kui::pro_icon(ui, kui::ProIcon.ChevronRight, 9.0, p.ink_faint) } else { kui_ui::div(ui).w(9.0) })
                                .child(kui_ui::text_el(ui, dv.name[..]).text_size(11.0).font_mono().text_color(p.brand_blue).truncate())
                        )
                        .child(kui_ui::text_el(ui, dv.value[..]).text_size(11.0).font_mono().text_color(p.ink_secondary).truncate())
                );
            }
        } else {
            vbox = vbox.child(
                kui_ui::text_el(ui, kense_theme::tr(st.zh, "Pause debugger to inspect variables.", "暂停调试后将在此显示当前栈帧变量。"))
                    .text_size(11.0).text_color(p.ink_faint)
            );
        }
        if v_fold >= 0.99 { body = body.child(vbox); }
        else { body = body.child(kui::pro_fold(ui, kui_ui::eid_hash("kense-dbg-vfbox"), v_fold, 160.0, vbox)); }
    }

    // 2. WATCH accordion
    body = body.child(
        kui_ui::div(ui).w_full().h(23.0).px_pad(4.0).rounded(4.0).hover_bg(p.bg_hover)
            .flex_row().items_center().justify_between()
            .child(
                kui_ui::div(ui).id_u64(eid_wtch_hdr).cursor_pointer().flex_row().items_center().gap(5.0)
                    .child(rotating_chevron(ui, kui_ui::eid_hash("kense-dbg-wrot"), st.debug_watch_expanded, 10.5, p.ink_muted))
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "WATCH", "监视")).text_size(10.5).font_semibold().text_color(p.ink_muted))
            )
            .child(
                kui_ui::div(ui).id_u64(eid_wtch_add).size(18.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_active)
                    .flex_row().items_center().justify_center()
                    .child(kui::pro_icon(ui, kui::ProIcon.Plus, 10.5, p.ink_muted))
            )
    );
    let w_fold = kui::pro_phase(ui, kui_ui::eid_hash("kense-dbg-wfold"), st.debug_watch_expanded, 0.18, 0.14);
    if w_fold > 0.01 {
        let eid_win = kui_ui::eid_hash("kense-dbg-watch-in");
        if ui.was_clicked(eid_win) { st.active_input = app_controller::INPUT_WATCH_EXPR; }
        var wbox = kui_ui::div(ui).w_full().pl(14.0).pr(4.0).flex_col().gap(3.0);
        if st.watch_input_open {
            let caret_on = kense_motion::caret_visible(now_ms);
            wbox = wbox.child(
                kui_ui::div(ui).id_u64(eid_win).w_full().h(22.0).px_pad(6.0).rounded(4.0).cursor_text()
                    .bg(p.bg_composer_in).border_1().border_color(p.brand_blue).flex_row().items_center()
                    .child(kense_theme::field_content(ui, st.watch_input_buf[..], kense_theme::tr(st.zh, "Expression to watch (Enter)...", "输入监视表达式（回车添加）..."), st.active_input == app_controller::INPUT_WATCH_EXPR && caret_on, 11.0, p.ink, p.ink_faint, true))
            );
        }
        if st.debug_watches.len == 0 && !st.watch_input_open {
            wbox = wbox.child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Click + to add watch expression.", "点击 + 添加监视表达式。")).text_size(11.0).text_color(p.ink_faint));
        } else {
            for wi in st.debug_watches.len {
                let we = st.debug_watches[wi];
                wbox = wbox.child(
                    kui_ui::div(ui).w_full().h(20.0).flex_row().items_center().justify_between().gap(4.0)
                        .child(kui_ui::text_el(ui, we.expr[..]).text_size(11.0).font_mono().text_color(p.ink).truncate())
                        .child(
                            kui_ui::div(ui).flex_row().items_center().gap(4.0)
                                .child(kui_ui::text_el(ui, we.value[..]).text_size(11.0).font_mono().text_color(p.brand_blue))
                                .child(kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_wtch_del, wi)).size(15.0).rounded(3.0).cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().justify_center().child(kui::pro_icon(ui, kui::ProIcon.Close, 9.0, p.ink_faint)))
                        )
                );
            }
        }
        body = body.child(kui::pro_fold(ui, kui_ui::eid_hash("kense-dbg-wfbox"), w_fold, 90.0, wbox));
    }

    // 3. CALL STACK accordion
    body = body.child(
        kui_ui::div(ui).id_u64(eid_stk_hdr).w_full().h(23.0).px_pad(4.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
            .flex_row().items_center().gap(5.0)
            .child(rotating_chevron(ui, kui_ui::eid_hash("kense-dbg-srot"), st.debug_stack_expanded, 10.5, p.ink_muted))
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "CALL STACK", "调用堆栈")).text_size(10.5).font_semibold().text_color(p.ink_muted))
    );
    let s_fold = kui::pro_phase(ui, kui_ui::eid_hash("kense-dbg-sfold"), st.debug_stack_expanded, 0.18, 0.14);
    if s_fold > 0.01 {
        var sbox = kui_ui::div(ui).w_full().pl(10.0).pr(4.0).flex_col().gap(2.0);
        if st.dap_frames.len > 0 {
            let fmax = if st.dap_frames.len > 16 { 16 } else { st.dap_frames.len };
            for fi in fmax {
                let fr = st.dap_frames[fi];
                let feid = kui_ui::eid_index(eid_frm_row, fi);
                if ui.was_clicked(feid) {
                    app_controller::dap_select_frame(st, fr.id);
                }
                let is_act_fr = fr.id == st.dap_active_frame;
                var fln: u8[..16] = ":"; format(fln, fr.line);
                sbox = sbox.child(
                    kui_ui::div(ui).id_u64(feid).w_full().h(21.0).px_pad(5.0).rounded(4.0).cursor_pointer()
                        .bg(if is_act_fr { p.amber.with_alpha(0.18) } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                        .flex_row().items_center().justify_between().gap(4.0)
                        .child(kui_ui::text_el(ui, fr.name[..]).text_size(11.0).font_mono().text_color(if is_act_fr { p.ink } else { p.ink_secondary }).truncate())
                        .child(kui_ui::text_el(ui, fln[..]).text_size(10.0).font_mono().text_color(p.ink_faint))
                );
            }
        } else if st.debug_toolbar_active || st.k_tool_running {
            sbox = sbox.child(
                kui_ui::div(ui).w_full().flex_row().items_center().justify_between()
                    .child(kui_ui::text_el(ui, cfg_lbl).text_size(11.0).font_mono().text_color(p.ink).truncate())
                    .child(kui_ui::text_el(ui, if st.debug_paused { kense_theme::tr(st.zh, "PAUSED", "已暂停") } else { kense_theme::tr(st.zh, "RUNNING", "运行中") }).text_size(10.0).font_semibold().text_color(if st.debug_paused { p.amber } else { p.green }))
            );
        } else {
            sbox = sbox.child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Not running", "未运行")).text_size(11.0).text_color(p.ink_faint));
        }
        if s_fold >= 0.99 { body = body.child(sbox); }
        else { body = body.child(kui::pro_fold(ui, kui_ui::eid_hash("kense-dbg-sfbox"), s_fold, 140.0, sbox)); }
    }

    // 4. BREAKPOINTS accordion with KUI `pro_check_draw` animated checkboxes!
    body = body.child(
        kui_ui::div(ui).w_full().h(23.0).px_pad(4.0).pt(2.0).border_t_1().border_color(p.border)
            .flex_row().items_center().justify_between()
            .child(
                kui_ui::div(ui).id_u64(eid_bp_hdr).cursor_pointer().flex_row().items_center().gap(5.0)
                    .child(rotating_chevron(ui, kui_ui::eid_hash("kense-dbg-brot"), st.debug_bp_expanded, 10.5, p.ink_muted))
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "BREAKPOINTS", "断点")).text_size(10.5).font_semibold().text_color(p.ink_muted))
            )
            .child(
                kui_ui::div(ui).id_u64(eid_bp_clr).size(18.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                    .flex_row().items_center().justify_center()
                    .child(kui::pro_icon(ui, kui::ProIcon.Close, 10.5, p.ink_muted))
            )
    );
    let b_fold = kui::pro_phase(ui, kui_ui::eid_hash("kense-dbg-bfold"), st.debug_bp_expanded, 0.18, 0.14);
    if b_fold > 0.01 {
        var bbox = kui_ui::div(ui).w_full().flex_col().gap(2.0);
        if st.breakpoints.len == 0 {
            bbox = bbox.child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Click editor gutter to add breakpoints", "点击行号槽添加断点")).text_size(11.0).text_color(p.ink_faint).pl(14.0));
        } else {
            for bi in st.breakpoints.len {
                let bp = st.breakpoints[bi];
                var loc: u8[..180] = "";
                loc.append(bp.rel_path[..]);
                loc.push(':');
                format(loc, bp.line);
                let bt_eid = kui_ui::eid_index(eid_bp_tog, bi);
                bbox = bbox.child(
                    kui_ui::div(ui).w_full().h(22.0).px_pad(6.0).rounded(4.0).hover_bg(p.bg_hover)
                        .flex_row().items_center().gap(6.0)
                        .child(
                            kui_ui::div(ui).id_u64(bt_eid).cursor_pointer().flex_none()
                                .child(kui::pro_check_draw(ui, bt_eid, bp.enabled, 14.0, true, p.red))
                        )
                        .child(
                            kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_bp_row, bi)).flex_1().cursor_pointer().overflow_hidden()
                                .child(kui_ui::text_el(ui, loc[..]).text_size(11.5).text_color(if bp.enabled { p.ink_secondary } else { p.ink_faint }).truncate())
                        )
                );
            }
        }
        body = body.child(kui::pro_fold(ui, kui_ui::eid_hash("kense-dbg-bfbox"), b_fold, 90.0, bbox));
    }

    // Quick Workspace Task Runner
    body = body.child(
        kui_ui::div(ui).w_full().pt(6.0).border_t_1().border_color(p.border).flex_col().gap(5.0)
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "WORKSPACE TASKS", "工作区任务")).text_size(10.5).font_semibold().text_color(p.ink_muted))
            .child(
                kui_ui::div(ui).w_full().flex_row().items_center().gap(5.0)
                    .child(kui_ui::div(ui).id_u64(eid_tsk_test).flex_1().h(24.0).rounded(5.0).cursor_pointer().bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border).flex_row().items_center().justify_center().child(kui_ui::text_el(ui, "make test").text_size(11.0).text_color(p.ink_secondary)))
                    .child(kui_ui::div(ui).id_u64(eid_tsk_ver).flex_1().h(24.0).rounded(5.0).cursor_pointer().bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border).flex_row().items_center().justify_center().child(kui_ui::text_el(ui, "make verify").text_size(11.0).text_color(p.ink_secondary)))
            )
    );

    if st.run_history.len > 0 {
        body = body.child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "RECENT RUNS", "最近运行")).text_size(10.5).font_semibold().text_color(p.ink_muted).pt(4.0));
        for ri in st.run_history.len {
            let rh = st.run_history[ri];
            var meta_b: u8[..24] = "";
            meta_b.append("rc="); format(meta_b, rh.exit_code);
            if rh.elapsed_ms > 0 { meta_b.push(' '); format(meta_b, rh.elapsed_ms); meta_b.append("ms"); }
            body = body.child(
                kui_ui::div(ui).w_full().h(21.0).px_pad(4.0).flex_row().items_center().justify_between()
                    .child(kui_ui::text_el(ui, rh.label[..]).text_size(11.5).text_color(p.ink_secondary).truncate())
                    .child(
                        kui_ui::div(ui).flex_row().items_center().gap(5.0).flex_none()
                            .child(kui_ui::text_el(ui, meta_b[..]).text_size(10.0).font_mono().text_color(p.ink_faint))
                            .child(kui_ui::div(ui).size(6.0).rounded_full().bg(if rh.ok { p.green } else { p.red }))
                    )
            );
        }
    }

    kui_ui::div(ui).w_full().flex_1().flex_col().overflow_hidden()
        .child(top_bar)
        .child(body)
}

fn ext_matches_text(em: const ext_registry::ExtManifest&, q: const u8[:]) -> bool {
    if q.len == 0 { return true; }
    return ci_contains_sb(em.display_name[..], q) ||
           ci_contains_sb(em.description[..], q) ||
           ci_contains_sb(em.id[..], q) ||
           ci_contains_sb(em.publisher[..], q) ||
           ci_contains_sb(em.category[..], q);
}

fn render_ext_section_hdr(ui: kui_ui::Ui&, p: kense_theme::KensePalette, hdr_eid: u64, rot_eid: u64, expanded: bool, title: const u8[:], count: i64, show_badge: bool) -> kui_ui::El {
    var cnt_buf: u8[..12] = "";
    format(cnt_buf, count);
    var row = kui_ui::div(ui).id_u64(hdr_eid).w_full().h(24.0).px_pad(8.0).cursor_pointer().hover_bg(p.bg_hover)
        .flex_row().items_center().justify_between()
        .child(
            kui_ui::div(ui).flex_row().items_center().gap(5.0)
                .child(rotating_chevron(ui, rot_eid, expanded, 10.5, p.ink_muted))
                .child(kui_ui::text_el(ui, title).text_size(11.0).font_semibold().text_color(p.ink_secondary))
        );
    if show_badge {
        row = row.child(
            kui_ui::div(ui).min_w(19.0).h(19.0).px_pad(6.0).rounded_full().bg(p.bg_active)
                .flex_row().items_center().justify_center()
                .child(kui_ui::text_el(ui, cnt_buf[..]).text_size(10.0).font_medium().text_color(p.ink_secondary))
        );
    }
    return row;
}

// Rust KStudio 72px borderless extension row (`extensions_list_view.rs:233-313`)
fn render_extension_row(
    ui: kui_ui::Ui&,
    st: app_controller::AppState&,
    p: kense_theme::KensePalette,
    idx: i64,
    eid_row_base: u64,
    eid_inst_base: u64,
    eid_gear_base: u64,
) -> kui_ui::El {
    let em = st.extensions[idx];
    let reid = kui_ui::eid_index(eid_row_base, idx);
    let ieid = kui_ui::eid_index(eid_inst_base, idx);
    let geid = kui_ui::eid_index(eid_gear_base, idx);
    let is_sel = st.ext_detail_idx == (idx as! i32);
    let is_dis = em.installed && !em.enabled;

    var hdr = kui_ui::div(ui).w_full().h(20.0).flex_row().items_center().gap(6.0).overflow_hidden()
        .child(
            kui_ui::div(ui).flex_1().min_w(0.0).overflow_hidden()
                .child(kui_ui::text_el(ui, em.display_name[..]).text_size(13.0).font_semibold().text_color(if is_dis { p.ink_faint } else { p.ink }).truncate())
        );
    if !em.installed {
        if em.install_count.len > 0 {
            hdr = hdr.child(
                kui_ui::div(ui).flex_none().flex_row().items_center().gap(2.5)
                    .child(kui::pro_svg(ui, "<path d=\"M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path><polyline points=\"7 10 12 15 17 10\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></polyline><line x1=\"12\" y1=\"15\" x2=\"12\" y2=\"3\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"round\"></line>", 10.5, 24.0, p.ink_muted))
                    .child(kui_ui::text_el(ui, em.install_count[..]).text_size(10.5).text_color(p.ink_muted))
            );
        }
        if em.rating.len > 0 {
            hdr = hdr.child(
                kui_ui::div(ui).flex_none().flex_row().items_center().gap(2.0)
                    .child(kui::pro_svg(ui, "<path d=\"M12 2l3.09 6.26L22 9.27l-5 4.87 1.18 6.88L12 17.77l-6.18 3.25L7 14.14 2 9.27l6.91-1.01L12 2z\" fill=\"currentColor\"></path>", 10.5, 24.0, p.amber))
                    .child(kui_ui::text_el(ui, em.rating[..]).text_size(10.5).text_color(p.ink_muted))
            );
        }
    } else if is_dis {
        hdr = hdr.child(
            kui_ui::div(ui).flex_none()
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Disabled", "已禁用")).text_size(10.0).text_color(p.ink_faint))
        );
    } else if em.activation_ms >= 0 {
        var ams: u8[..24] = "";
        format(ams, em.activation_ms);
        ams.append("ms");
        hdr = hdr.child(
            kui_ui::div(ui).flex_none()
                .child(kui_ui::text_el(ui, ams[..]).text_size(10.0).font_mono().text_color(p.green))
        );
    }

    let desc_el = kui_ui::div(ui).w_full().h(17.0).overflow_hidden().flex_row().items_center()
        .child(kui_ui::text_el(ui, em.description[..]).text_size(12.0).text_color(if is_dis { p.ink_faint } else { p.ink_muted }).truncate());

    var footer = kui_ui::div(ui).w_full().h(22.0).flex_row().items_center().justify_between().gap(6.0).overflow_hidden()
        .child(
            kui_ui::div(ui).flex_1().min_w(0.0).overflow_hidden()
                .child(kui_ui::text_el(ui, em.publisher[..]).text_size(11.0).font_semibold().text_color(if is_dis { p.ink_faint } else { p.ink_muted }).truncate())
        );
    if !em.installed {
        footer = footer.child(
            kui_ui::div(ui).id_u64(ieid).h(19.0).px_pad(8.0).rounded(3.0).flex_none().cursor_pointer()
                .bg(p.brand_blue).hover_bg(p.action_blue_h)
                .flex_row().items_center().justify_center()
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Install", "安装")).text_size(10.5).font_medium().text_color(p.white))
        );
    } else {
        footer = footer.child(
            kui_ui::div(ui).id_u64(geid).size(20.0).rounded(4.0).flex_none().cursor_pointer().hover_bg(p.bg_active)
                .flex_row().items_center().justify_center()
                .child(kui::pro_icon(ui, kui::ProIcon.Settings, 13.0, p.ink_muted))
        );
    }

    let icon_tile = kense_theme::render_extension_icon(
        ui, em.id[..], em.contrib_lsp, em.contrib_dap, em.contrib_themes, em.contrib_langs, 36.0, is_dis, p,
    );

    var row = kui_ui::div(ui).id_u64(reid).w_full().h(72.0).px_pad(10.0).rounded(4.0).cursor_pointer()
        .bg(if is_sel { p.bg_active } else { kgpui::transparent_black() }).hover_bg(if is_sel { p.bg_active } else { p.bg_hover })
        .flex_row().items_center().gap(12.0)
        .child(icon_tile)
        .child(
            kui_ui::div(ui).flex_1().min_w(0.0).flex_col().justify_center().gap(2.0).overflow_hidden()
                .child(hdr)
                .child(desc_el)
                .child(footer)
        );
    if is_sel {
        row = row.border_1().border_color(p.brand_blue.with_alpha(0.55));
    }
    return kui_ui::div(ui).w_full().flex_none().px_pad(6.0).child(row);
}

fn render_gallery_row(
    ui: kui_ui::Ui&,
    st: const app_controller::AppState&,
    p: kense_theme::KensePalette,
    gidx: i64,
    eid_grow_base: u64,
    eid_ginst_base: u64,
) -> kui_ui::El {
    let it = st.ext_gallery[gidx];
    let reid = kui_ui::eid_index(eid_grow_base, gidx);
    let ieid = kui_ui::eid_index(eid_ginst_base, gidx);
    let is_sel = st.ext_detail_is_gallery && st.ext_detail_gallery_idx == (gidx as! i32);
    let is_installing = st.ext_installing_id.len > 0 && st.ext_installing_id[..] == it.id[..];
    let already_inst = app_controller::is_ext_id_installed(st, it.id[..]);

    var hdr = kui_ui::div(ui).w_full().h(20.0).flex_row().items_center().gap(6.0).overflow_hidden()
        .child(
            kui_ui::div(ui).flex_1().min_w(0.0).overflow_hidden()
                .child(kui_ui::text_el(ui, if it.display_name.len > 0 { it.display_name[..] } else { it.id[..] }).text_size(13.0).font_semibold().text_color(p.ink).truncate())
        );
    if it.install_str.len > 0 {
        hdr = hdr.child(
            kui_ui::div(ui).flex_none().flex_row().items_center().gap(2.5)
                .child(kui::pro_svg(ui, "<path d=\"M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path><polyline points=\"7 10 12 15 17 10\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></polyline><line x1=\"12\" y1=\"15\" x2=\"12\" y2=\"3\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"round\"></line>", 10.5, 24.0, p.ink_muted))
                .child(kui_ui::text_el(ui, it.install_str[..]).text_size(10.5).text_color(p.ink_muted))
        );
    }
    if it.rating_str.len > 0 {
        hdr = hdr.child(
            kui_ui::div(ui).flex_none().flex_row().items_center().gap(2.0)
                .child(kui::pro_svg(ui, "<path d=\"M12 2l3.09 6.26L22 9.27l-5 4.87 1.18 6.88L12 17.77l-6.18 3.25L7 14.14 2 9.27l6.91-1.01L12 2z\" fill=\"currentColor\"></path>", 10.5, 24.0, p.amber))
                .child(kui_ui::text_el(ui, it.rating_str[..]).text_size(10.5).text_color(p.ink_muted))
        );
    }

    let desc_el = kui_ui::div(ui).w_full().h(17.0).overflow_hidden().flex_row().items_center()
        .child(kui_ui::text_el(ui, it.description[..]).text_size(12.0).text_color(p.ink_muted).truncate());

    let pub_lbl = if it.publisher_display.len > 0 { it.publisher_display[..] } else { it.publisher[..] };
    var footer = kui_ui::div(ui).w_full().h(22.0).flex_row().items_center().justify_between().gap(6.0).overflow_hidden()
        .child(
            kui_ui::div(ui).flex_1().min_w(0.0).overflow_hidden()
                .child(kui_ui::text_el(ui, pub_lbl).text_size(11.0).font_semibold().text_color(p.ink_muted).truncate())
        );
    if already_inst {
        footer = footer.child(
            kui_ui::div(ui).h(19.0).px_pad(6.0).rounded(3.0).flex_none().bg(p.bg_panel)
                .flex_row().items_center().justify_center()
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Installed", "已安装")).text_size(10.0).text_color(p.green))
        );
    } else if is_installing {
        footer = footer.child(
            kui_ui::div(ui).h(19.0).px_pad(7.0).rounded(3.0).flex_none().bg(p.bg_active)
                .flex_row().items_center().justify_center()
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Installing...", "正在安装...")).text_size(10.0).text_color(p.brand_blue))
        );
    } else {
        footer = footer.child(
            kui_ui::div(ui).id_u64(ieid).h(19.0).px_pad(8.0).rounded(3.0).flex_none().cursor_pointer()
                .bg(p.brand_blue).hover_bg(p.action_blue_h)
                .flex_row().items_center().justify_center()
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Install", "安装")).text_size(10.5).font_medium().text_color(p.white))
        );
    }

    let is_thm = ci_contains_sb(it.category[..], "theme") || ci_contains_sb(it.id[..], "theme");
    let is_lang = ci_contains_sb(it.category[..], "language") || ci_contains_sb(it.category[..], "format");
    let icon_tile = kense_theme::render_extension_icon(
        ui, it.id[..], if is_lang { 1 } else { 0 }, 0, if is_thm { 1 } else { 0 }, if is_lang { 1 } else { 0 }, 36.0, false, p,
    );

    var row = kui_ui::div(ui).id_u64(reid).w_full().h(72.0).px_pad(10.0).rounded(4.0).cursor_pointer()
        .bg(if is_sel { p.bg_active } else { kgpui::transparent_black() }).hover_bg(if is_sel { p.bg_active } else { p.bg_hover })
        .flex_row().items_center().gap(12.0)
        .child(icon_tile)
        .child(
            kui_ui::div(ui).flex_1().min_w(0.0).flex_col().justify_center().gap(2.0).overflow_hidden()
                .child(hdr)
                .child(desc_el)
                .child(footer)
        );
    if is_sel {
        row = row.border_1().border_color(p.brand_blue.with_alpha(0.55));
    }
    return kui_ui::div(ui).w_full().flex_none().px_pad(6.0).child(row);
}

fn render_extensions_view(ui: kui_ui::Ui&, st: app_controller::AppState&, p: kense_theme::KensePalette, now_ms: i64) -> kui_ui::El {
    let eid_search   = kui_ui::eid_hash("kense-ext-search");
    let eid_clr      = kui_ui::eid_hash("kense-ext-clr");
    let eid_flt      = kui_ui::eid_hash("kense-ext-flt");
    let eid_i_hdr    = kui_ui::eid_hash("kense-ext-ihdr");
    let eid_r_hdr    = kui_ui::eid_hash("kense-ext-rhdr");
    let eid_b_hdr    = kui_ui::eid_hash("kense-ext-bhdr");
    let eid_row_b    = kui_ui::eid_hash("kense-ext-card");
    let eid_inst_b   = kui_ui::eid_hash("kense-ext-inst-btn");
    let eid_gear_b   = kui_ui::eid_hash("kense-ext-gear-btn");
    let eid_grow_b   = kui_ui::eid_hash("kense-ext-gcard");
    let eid_ginst_b  = kui_ui::eid_hash("kense-ext-ginst-btn");
    let eid_more_pg  = kui_ui::eid_hash("kense-ext-load-more");
    let eid_retry    = kui_ui::eid_hash("kense-ext-retry");

    if ui.was_clicked(eid_search) { st.active_input = app_controller::INPUT_EXT_SEARCH; }
    if ui.was_clicked(eid_clr) && st.ext_search.len > 0 {
        st.ext_search.clear();
        st.ext_filter_mode = 0;
        app_controller::request_openvsx_query(st, 1);
    }
    if ui.was_clicked(eid_flt) {
        let fb = ui.bounds_of(eid_flt);
        let fx: f32 = if fb.size.width > 4.0 { fb.origin.x - 160.0 } else { 110.0 };
        let fy: f32 = if fb.size.height > 4.0 { fb.origin.y + fb.size.height + 4.0 } else { 114.0 };
        app_controller::open_context_menu(st, ide_state::CTX_EXT_FILTER, fx, fy, -1, now_ms);
    }
    if ui.was_clicked(eid_i_hdr) { st.ext_installed_exp = !st.ext_installed_exp; }
    if ui.was_clicked(eid_r_hdr) { st.ext_rec_exp = !st.ext_rec_exp; }
    if ui.was_clicked(eid_b_hdr) { st.ext_builtin_exp = !st.ext_builtin_exp; }
    if ui.was_clicked(eid_retry) { app_controller::request_openvsx_query(st, 1); }
    if ui.was_clicked(eid_more_pg) && !st.ext_gallery_loading {
        app_controller::request_openvsx_query(st, st.ext_gallery_page + 1);
    }

    for bi in st.extensions.len {
        let geid = kui_ui::eid_index(eid_gear_b, bi);
        let reid = kui_ui::eid_index(eid_row_b, bi);
        if ui.was_clicked(geid) {
            let gb = ui.bounds_of(geid);
            let gx: f32 = if gb.size.width > 4.0 { gb.origin.x - 140.0 } else { 160.0 };
            let gy: f32 = if gb.size.height > 4.0 { gb.origin.y + gb.size.height + 4.0 } else { 160.0 };
            app_controller::open_context_menu(st, ide_state::CTX_EXT_ITEM, gx, gy, bi, now_ms);
            break;
        }
        if ui.was_right_clicked(reid) {
            app_controller::open_context_menu(st, ide_state::CTX_EXT_ITEM, ui.mouse_pos.x, ui.mouse_pos.y, bi, now_ms);
            break;
        }
        if ui.was_clicked(reid) {
            app_controller::open_installed_ext_detail(st, bi as! i32);
        }
    }

    for gi in st.ext_gallery.len {
        let gieid = kui_ui::eid_index(eid_ginst_b, gi);
        let greid = kui_ui::eid_index(eid_grow_b, gi);
        if ui.was_clicked(gieid) {
            app_controller::request_openvsx_install(st, gi as! i32, now_ms);
            break;
        }
        if ui.was_clicked(greid) {
            app_controller::open_gallery_detail(st, gi as! i32);
        }
    }

    // Rust KStudio 41px Search Header (`extensions_list_view.rs:146-177`):
    // 28px single-line input box with inline Clear & Filter actions inside (NO cramped pill row!).
    let foc = st.active_input == app_controller::INPUT_EXT_SEARCH;
    let caret_on = st.headless_mode || kense_motion::caret_visible(now_ms);
    let has_val = st.ext_search.len > 0;

    let search_hdr = kui_ui::div(ui).w_full().h(41.0).flex_none().px_pad(8.0).py_pad(6.0)
        .flex_row().items_center()
        .child(
            kui_ui::div(ui).id_u64(eid_search).w_full().h(28.0).pl(8.0).pr(3.0).rounded(4.0).cursor_text()
                .bg(p.bg_composer_in).border_1().border_color(if foc { p.brand_blue } else { p.border_strong })
                .flex_row().items_center().justify_between().gap(4.0)
                .child(
                    kui_ui::div(ui).flex_1().min_w(0.0).overflow_hidden()
                        .child(kense_theme::field_content(ui, st.ext_search[..], kense_theme::tr(st.zh, "Search Extensions in Marketplace", "在市场中搜索扩展"), foc && caret_on, 12.5, p.ink, p.ink_muted))
                )
                .child(
                    kui_ui::div(ui).flex_none().flex_row().items_center().gap(2.0)
                        .child(
                            if has_val {
                                kui_ui::div(ui).id_u64(eid_clr).size(22.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                                    .flex_row().items_center().justify_center()
                                    .child(kui::pro_icon(ui, kui::ProIcon.Close, 11.0, p.ink_muted))
                            } else {
                                kui_ui::div(ui).hidden()
                            }
                        )
                        .child(
                            kui_ui::div(ui).id_u64(eid_flt).size(22.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                                .flex_row().items_center().justify_center()
                                .child(kui::pro_svg(ui, "<polygon points=\"22 3 2 3 10 12.46 10 19 14 21 14 12.46 22 3\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></polygon>", 13.0, 24.0, p.ink_muted))
                        )
                )
        );

    // Parse Rust KStudio `@installed` / `@builtin` / `@enabled` / `@disabled` / `@popular` / `@recommended` queries
    let eq = trim(st.ext_search[..]);
    let q_builtin     = eq == "@builtin" || st.ext_filter_mode == 2;
    let q_installed   = eq == "@installed" || st.ext_filter_mode == 1;
    let q_enabled     = eq == "@enabled";
    let q_disabled    = eq == "@disabled";
    let q_popular     = eq == "@popular";
    let q_recommended = eq == "@recommended";
    let q_default     = eq.len == 0 && st.ext_filter_mode == 0;
    let q_free_text   = !q_default && !q_builtin && !q_installed && !q_enabled && !q_disabled && !q_popular && !q_recommended;

    var list = kui_ui::div(ui).w_full().flex_none().pb(16.0).flex_col().gap(2.0);

    if q_default {
        // Default Rust KStudio view (`extensions_view.rs:143-151`): INSTALLED + Open VSX POPULAR
        var inst_cnt: i64 = 0;
        for i in st.extensions.len {
            if st.extensions[i].installed { inst_cnt += 1; }
        }
        list = list.child(render_ext_section_hdr(
            ui, p, eid_i_hdr, kui_ui::eid_hash("kense-ext-irot"), st.ext_installed_exp,
            kense_theme::tr(st.zh, "INSTALLED", "已安装"), inst_cnt, true,
        ));
        let i_fold = kui::pro_phase(ui, kui_ui::eid_hash("kense-ext-ifold"), st.ext_installed_exp, 0.20, 0.16);
        if i_fold > 0.01 {
            var icol = kui_ui::div(ui).w_full().flex_none().flex_col();
            for i in st.extensions.len {
                if st.extensions[i].installed && !st.extensions[i].is_builtin {
                    icol = icol.child(render_extension_row(ui, st, p, i, eid_row_b, eid_inst_b, eid_gear_b));
                }
            }
            for i in st.extensions.len {
                if st.extensions[i].installed && st.extensions[i].is_builtin {
                    icol = icol.child(render_extension_row(ui, st, p, i, eid_row_b, eid_inst_b, eid_gear_b));
                }
            }
            if i_fold >= 0.99 { list = list.child(icol); }
            else { list = list.child(kui::pro_fold(ui, kui_ui::eid_hash("kense-ext-ifbox"), i_fold, 480.0, icol)); }
        }

        // Live Open VSX Marketplace Popular Extensions
        list = list.child(kui_ui::div(ui).w_full().h(1.0).mt(4.0).bg(p.border.with_alpha(0.65)));
        let mkt_cnt: i64 = st.ext_gallery.len;
        list = list.child(render_ext_section_hdr(
            ui, p, eid_r_hdr, kui_ui::eid_hash("kense-ext-rrot"), st.ext_rec_exp,
            kense_theme::tr(st.zh, "OPEN VSX POPULAR", "OPEN VSX 热门"), mkt_cnt, mkt_cnt > 0,
        ));
        let r_fold = kui::pro_phase(ui, kui_ui::eid_hash("kense-ext-rfold"), st.ext_rec_exp, 0.20, 0.16);
        if r_fold > 0.01 {
            var rcol = kui_ui::div(ui).w_full().flex_none().flex_col();
            if st.ext_gallery_loading && st.ext_gallery.len == 0 {
                rcol = rcol.child(
                    kui_ui::div(ui).w_full().px_pad(16.0).py_pad(12.0)
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Loading Open VSX Marketplace...", "正在连接 Open VSX 市场...")).text_size(12.0).text_color(p.ink_muted))
                );
            } else if st.ext_gallery_err.len > 0 && st.ext_gallery.len == 0 {
                rcol = rcol.child(
                    kui_ui::div(ui).w_full().px_pad(14.0).py_pad(10.0).flex_col().gap(8.0)
                        .child(kui_ui::text_el(ui, st.ext_gallery_err[..]).text_size(11.5).text_color(p.red))
                        .child(
                            kui_ui::div(ui).id_u64(eid_retry).h(24.0).px_pad(10.0).rounded(4.0).cursor_pointer()
                                .bg(p.bg_panel).hover_bg(p.bg_hover).border_1().border_color(p.border_strong)
                                .flex_row().items_center().justify_center()
                                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Retry", "重试")).text_size(11.5).text_color(p.ink))
                        )
                );
            } else if st.ext_gallery.len == 0 {
                rcol = rcol.child(
                    kui_ui::div(ui).w_full().px_pad(14.0).py_pad(12.0).flex_col().gap(8.0)
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Connect to Open VSX to browse real extensions.", "连接 Open VSX 市场以浏览并安装真实扩展。")).text_size(11.5).text_color(p.ink_muted))
                        .child(
                            kui_ui::div(ui).id_u64(eid_retry).h(24.0).px_pad(10.0).rounded(4.0).cursor_pointer()
                                .bg(p.bg_panel).hover_bg(p.bg_hover).border_1().border_color(p.border_strong)
                                .flex_row().items_center().justify_center()
                                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Load Open VSX Marketplace", "加载 Open VSX 市场")).text_size(11.5).text_color(p.ink))
                        )
                );
            } else {
                for gi in st.ext_gallery.len {
                    if !app_controller::is_ext_id_installed(st, st.ext_gallery[gi].id[..]) {
                        rcol = rcol.child(render_gallery_row(ui, st, p, gi, eid_grow_b, eid_ginst_b));
                    }
                }
                if st.ext_gallery.len > 0 && st.ext_gallery.len < st.ext_gallery_total {
                    rcol = rcol.child(
                        kui_ui::div(ui).w_full().px_pad(12.0).py_pad(8.0)
                            .child(
                                kui_ui::div(ui).id_u64(eid_more_pg).w_full().h(26.0).rounded(4.0).cursor_pointer()
                                    .bg(p.bg_panel).hover_bg(p.bg_hover).border_1().border_color(p.border)
                                    .flex_row().items_center().justify_center()
                                    .child(kui_ui::text_el(ui, if st.ext_gallery_loading {
                                        kense_theme::tr(st.zh, "Loading...", "正在加载...")
                                    } else {
                                        kense_theme::tr(st.zh, "Load More from Open VSX", "加载更多 Open VSX 扩展")
                                    }).text_size(11.5).text_color(p.ink_secondary))
                            )
                    );
                }
            }
            if r_fold >= 0.99 { list = list.child(rcol); }
            else { list = list.child(kui::pro_fold(ui, kui_ui::eid_hash("kense-ext-rfbox"), r_fold, 640.0, rcol)); }
        }
    } else if q_builtin {
        var bcnt: i64 = 0;
        for i in st.extensions.len { if st.extensions[i].is_builtin { bcnt += 1; } }
        list = list.child(render_ext_section_hdr(
            ui, p, eid_b_hdr, kui_ui::eid_hash("kense-ext-brot"), st.ext_builtin_exp,
            kense_theme::tr(st.zh, "BUILT-IN", "内置"), bcnt, true,
        ));
        if st.ext_builtin_exp {
            for i in st.extensions.len {
                if st.extensions[i].is_builtin {
                    list = list.child(render_extension_row(ui, st, p, i, eid_row_b, eid_inst_b, eid_gear_b));
                }
            }
        }
    } else if q_installed || q_enabled || q_disabled {
        var mcnt: i64 = 0;
        for i in st.extensions.len {
            let em = st.extensions[i];
            let keep = if q_installed { em.installed }
                       else if q_enabled { em.installed && em.enabled }
                       else { em.installed && !em.enabled };
            if keep { mcnt += 1; }
        }
        let sec_title = if q_installed { kense_theme::tr(st.zh, "INSTALLED", "已安装") }
                        else if q_enabled { kense_theme::tr(st.zh, "ENABLED", "已启用") }
                        else { kense_theme::tr(st.zh, "DISABLED", "已禁用") };
        list = list.child(render_ext_section_hdr(
            ui, p, eid_b_hdr, kui_ui::eid_hash("kense-ext-brot"), true, sec_title, mcnt, true,
        ));
        if mcnt == 0 {
            list = list.child(
                kui_ui::div(ui).w_full().px_pad(16.0).py_pad(12.0)
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "No extensions found.", "未找到匹配的扩展。")).text_size(12.0).text_color(p.ink_muted))
            );
        } else {
            for i in st.extensions.len {
                let em = st.extensions[i];
                let keep = if q_installed { em.installed }
                           else if q_enabled { em.installed && em.enabled }
                           else { em.installed && !em.enabled };
                if keep {
                    list = list.child(render_extension_row(ui, st, p, i, eid_row_b, eid_inst_b, eid_gear_b));
                }
            }
        }
    } else {
        // Live Open VSX Marketplace Search / @popular / @recommended / @category:...
        let sec_title = if q_popular { kense_theme::tr(st.zh, "OPEN VSX POPULAR", "OPEN VSX 最热门") }
                        else if q_recommended { kense_theme::tr(st.zh, "RECOMMENDED", "推荐") }
                        else { kense_theme::tr(st.zh, "OPEN VSX MARKETPLACE", "OPEN VSX 市场") };
        list = list.child(render_ext_section_hdr(
            ui, p, eid_b_hdr, kui_ui::eid_hash("kense-ext-brot"), true, sec_title, st.ext_gallery.len, st.ext_gallery.len > 0,
        ));
        if st.ext_gallery_loading && st.ext_gallery.len == 0 {
            list = list.child(
                kui_ui::div(ui).w_full().px_pad(16.0).py_pad(12.0)
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Searching Open VSX...", "正在搜索 Open VSX 市场...")).text_size(12.0).text_color(p.ink_muted))
            );
        } else if st.ext_gallery_err.len > 0 && st.ext_gallery.len == 0 {
            list = list.child(
                kui_ui::div(ui).w_full().px_pad(14.0).py_pad(10.0).flex_col().gap(8.0)
                    .child(kui_ui::text_el(ui, st.ext_gallery_err[..]).text_size(11.5).text_color(p.red))
                    .child(
                        kui_ui::div(ui).id_u64(eid_retry).h(24.0).px_pad(10.0).rounded(4.0).cursor_pointer()
                            .bg(p.bg_panel).hover_bg(p.bg_hover).border_1().border_color(p.border_strong)
                            .flex_row().items_center().justify_center()
                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Retry", "重试")).text_size(11.5).text_color(p.ink))
                    )
            );
        } else if st.ext_gallery.len == 0 {
            // Also show any matching installed extensions offline
            var lcnt: i64 = 0;
            for i in st.extensions.len {
                if ext_matches_text(st.extensions[i], eq) {
                    lcnt += 1;
                    list = list.child(render_extension_row(ui, st, p, i, eid_row_b, eid_inst_b, eid_gear_b));
                }
            }
            if lcnt == 0 {
                list = list.child(
                    kui_ui::div(ui).w_full().px_pad(16.0).py_pad(12.0)
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "No extensions found.", "未找到匹配的扩展。")).text_size(12.0).text_color(p.ink_muted))
                );
            }
        } else {
            for gi in st.ext_gallery.len {
                list = list.child(render_gallery_row(ui, st, p, gi, eid_grow_b, eid_ginst_b));
            }
            if st.ext_gallery.len < st.ext_gallery_total {
                list = list.child(
                    kui_ui::div(ui).w_full().px_pad(12.0).py_pad(8.0)
                        .child(
                            kui_ui::div(ui).id_u64(eid_more_pg).w_full().h(26.0).rounded(4.0).cursor_pointer()
                                .bg(p.bg_panel).hover_bg(p.bg_hover).border_1().border_color(p.border)
                                .flex_row().items_center().justify_center()
                                .child(kui_ui::text_el(ui, if st.ext_gallery_loading {
                                    kense_theme::tr(st.zh, "Loading...", "正在加载...")
                                } else {
                                    kense_theme::tr(st.zh, "Load More", "加载更多")
                                }).text_size(11.5).text_color(p.ink_secondary))
                        )
                );
            }
        }
    }

    let scroll_list = kui_ui::div(ui).id_u64(kui_ui::eid_hash("kense-ext-list")).w_full().flex_1().min_h(0.0).overflow_y_scroll().flex_col()
        .child(list);

    kui_ui::div(ui).w_full().flex_1().min_h(0.0).flex_col().overflow_hidden()
        .child(search_hdr)
        .child(scroll_list)
}

fn render_primary_sidebar(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64, sb_full_w: f32, sb_hot: bool) -> kui_ui::El {
    let p = kense_theme::palette();
    let nav = app_controller::displayed_primary_view(st);
    let eid_sb_ref  = kui_ui::eid_hash("kense-sb-hdr-ext-ref");
    let eid_sb_more = kui_ui::eid_hash("kense-sb-hdr-more");
    if nav == kense_workspace::IDE_NAV_EXTENSIONS && ui.was_clicked(eid_sb_ref) {
        app_controller::reload_extensions(st);
        app_controller::show_toast(st, kense_theme::tr(st.zh, "Extensions refreshed", "已刷新扩展列表"), now_ms);
    }
    if ui.was_clicked(eid_sb_more) {
        let mb = ui.bounds_of(eid_sb_more);
        let mx: f32 = if mb.size.width > 4.0 { mb.origin.x + mb.size.width - 190.0 } else { 140.0 };
        let my: f32 = if mb.size.height > 4.0 { mb.origin.y + mb.size.height + 4.0 } else { 76.0 };
        let ctx_k = if nav == kense_workspace::IDE_NAV_EXPLORER { ide_state::CTX_EXPLORER_MORE }
                    else if nav == kense_workspace::IDE_NAV_SCM { ide_state::CTX_SCM_MORE }
                    else if nav == kense_workspace::IDE_NAV_EXTENSIONS { ide_state::CTX_EXT_MORE }
                    else if nav == kense_workspace::IDE_NAV_DEBUG { ide_state::CTX_RUN_SPLIT }
                    else { ide_state::CTX_EDITOR_MORE };
        app_controller::open_context_menu(st, ctx_k, mx, my, -1, now_ms);
    }

    let content = if nav == kense_workspace::IDE_NAV_SEARCH {
        render_search_view(ui, st, p, now_ms)
    } else if nav == kense_workspace::IDE_NAV_SCM {
        render_scm_view(ui, st, p, now_ms)
    } else if nav == kense_workspace::IDE_NAV_DEBUG {
        render_debug_view(ui, st, p, now_ms)
    } else if nav == kense_workspace::IDE_NAV_EXTENSIONS {
        render_extensions_view(ui, st, p, now_ms)
    } else if nav == kense_workspace::IDE_NAV_TESTING {
        testing_view::render_testing_sidebar(ui, st, p, now_ms)
    } else {
        render_explorer_view(ui, st, p, now_ms)
    };

    let title = if nav == kense_workspace::IDE_NAV_SEARCH {
        kense_theme::tr(st.zh, "SEARCH", "搜索")
    } else if nav == kense_workspace::IDE_NAV_SCM {
        kense_theme::tr(st.zh, "SOURCE CONTROL", "源代码管理")
    } else if nav == kense_workspace::IDE_NAV_DEBUG {
        kense_theme::tr(st.zh, "RUN AND DEBUG", "运行和调试")
    } else if nav == kense_workspace::IDE_NAV_EXTENSIONS {
        kense_theme::tr(st.zh, "EXTENSIONS", "扩展")
    } else if nav == kense_workspace::IDE_NAV_TESTING {
        kense_theme::tr(st.zh, "TESTING", "测试")
    } else {
        kense_theme::tr(st.zh, "EXPLORER", "资源管理器")
    };

    var hdr_actions = kui_ui::div(ui).flex_row().items_center().gap(2.0);
    if nav == kense_workspace::IDE_NAV_EXTENSIONS {
        hdr_actions = hdr_actions.child(
            kui_ui::div(ui).id_u64(eid_sb_ref).size(22.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                .flex_row().items_center().justify_center()
                .child(kui::pro_icon(ui, kui::ProIcon.Refresh, 12.5, p.ink_muted))
        );
    }
    hdr_actions = hdr_actions.child(
        kui_ui::div(ui).id_u64(eid_sb_more).size(22.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
            .flex_row().items_center().justify_center()
            .child(kui::pro_icon(ui, kui::ProIcon.MoreHorizontal, 13.0, p.ink_muted))
    );

    kui_ui::div(ui)
        .id_u64(kui_ui::eid_hash("kense-ide-primary-sb"))
        .w(sb_full_w).h_full().flex_none().bg(p.bg_card_pane).relative()
        .flex_col()
        .child(
            kui_ui::div(ui).w_full().h(34.0).flex_none().px_pad(12.0).border_b_1().border_color(p.border.with_alpha(0.55))
                .flex_row().items_center().justify_between()
                .child(kui_ui::text_el(ui, title).text_size(11.0).font_semibold().text_color(p.ink_secondary))
                .child(hdr_actions)
        )
        .child(content)
        .child(
            if sb_hot {
                kui_ui::div(ui).absolute().top(0.0).bottom(0.0).right(0.0).w(2.0).bg(p.brand_blue)
            } else {
                kui_ui::div(ui).hidden()
            }
        )
}
