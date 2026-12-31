// KStudio Interfaces Layer: IDE Mode Workbench Shell (Pure KUI + KGPUI).
// Aligned 1:1 with kstudio-rust (`workbench.rs`, `side_bar.rs`, `panel.rs`, `status_entries.rs`):
// - Topbar: Traffic lights + Mode Switcher + Back/Forward | Command Center (Cmd+P) | Layout Controls ONLY
// - Left ActivityBar (44px): 5 real SideBarView tabs + bottom Theme Toggle & Manage (Settings) Gear
// - Primary SideBar (ide_sidebar.k), Editor Area (ide_editor.k), Bottom Panel (ide_panel.k)
// - Status Bar, Settings Modal & Quick Open.

namespace ide_view;

import std;
import src.domain.editor_policy;
import kgpui;
import kui;
import src.domain.workspace;
import src.domain.ide_state;
import src.domain.release_info;
import src.domain.testing_state;
import src.domain.agent_state;
import src.infrastructure.k_tools;
import src.interfaces.settings_menu;
import src.infrastructure.async_worker;
import src.infrastructure.platform_adapter;
import src.application.app_controller;
import src.interfaces.theme;
import src.interfaces.icon_path;
import src.interfaces.codicon;
import src.infrastructure.installed_icons;
import src.interfaces.motion;
import src.interfaces.update_ui;
import src.interfaces.ide_sidebar;
import src.interfaces.ide_editor;
import src.interfaces.search_editor;
import src.interfaces.ide_panel;
import src.interfaces.settings_view;
import src.interfaces.context_menu;
import src.interfaces.dialog_view;

fn act_btn_wrap(ui: kui_ui::Ui&, p: kense_theme::KensePalette, tab_index: i32, eid: u64, active: bool, icon_el: kui_ui::El, badge: const u8[:] = "") -> kui_ui::El {
    let psc = kense_motion::press_scale(ui, eid, true, false);
    var btn = kui_ui::div(ui)
        .id_u64(eid).tab_index(tab_index).size(36.0).flex_none().rounded(8.0).cursor_pointer().relative()
        .hover_bg(if active { kgpui::transparent_black() } else { p.bg_hover })
        .active_bg(p.bg_active).focus_ring(p.brand_blue)
        .flex_row().items_center().justify_center()
        .child(
            kui_ui::div(ui).size(32.0 * psc).flex_row().items_center().justify_center()
                .child(icon_el)
        );

    if badge.len > 0 {
        btn = btn.child(
            kui_ui::div(ui)
                .absolute().right(1.0).bottom(1.0).h(15.0).min_w(15.0).px_pad(3.5).rounded_full()
                .bg(p.action_blue)
                .flex_row().items_center().justify_center()
                .child(kui_ui::text_el(ui, badge).text_size(9.0).font_bold().text_color(p.white))
        );
    }
    return btn;
}

fn customize_layout_icon(ui: kui_ui::Ui&, size_px: f32, col: kgpui::Hsla) -> kui_ui::El {
    // Rust's title bar uses one tall tile and two stacked tiles for layout.
    kui::pro_svg(
        ui,
        "<rect x=\"3\" y=\"3\" width=\"7\" height=\"18\" rx=\"1.5\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\"></rect><rect x=\"14\" y=\"3\" width=\"7\" height=\"7\" rx=\"1.5\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\"></rect><rect x=\"14\" y=\"14\" width=\"7\" height=\"7\" rx=\"1.5\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\"></rect>",
        size_px,
        24.0,
        col,
    )
}

fn open_icon_settings(st: app_controller::AppState&) {
    st.settings_search.clear();
    st.settings_search.append("workbench.iconTheme");
    app_controller::open_settings(st, false);
    app_controller::open_file_icon_picker(st);
}

fn render_branch_picker_overlay(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64) -> kui_ui::El {
    if !st.branch_picker_open || !st.git_is_repo { return kui_ui::div(ui).hidden(); }
    let p = kense_theme::palette();
    let eid_bg  = kui_ui::eid_hash("kense-br-backdrop");
    let eid_in  = kui_ui::eid_hash("kense-br-new-in");
    let eid_add = kui_ui::eid_hash("kense-br-new-go");
    let eid_row = kui_ui::eid_hash("kense-br-item");

    if ui.was_clicked(eid_bg) { st.branch_picker_open = false; }
    if ui.was_clicked(eid_in) { st.active_input = app_controller::INPUT_BRANCH_NEW; }
    if ui.was_clicked(eid_add) && st.new_branch_name.len > 0 {
        var nb: u8[..64] = "";
        nb.append(st.new_branch_name[..]);
        app_controller::checkout_branch(st, nb[..], true, now_ms);
    }
    for bi in st.git_branches.len {
        if ui.was_clicked(kui_ui::eid_index(eid_row, bi)) {
            var target: u8[..64] = "";
            target.append(st.git_branches[bi][..]);
            app_controller::checkout_branch(st, target[..], false, now_ms);
            break;
        }
    }

    let caret_on = kense_motion::caret_visible(now_ms);

    var list = kui_ui::div(ui).w_full().max_h(190.0).overflow_y_scroll().flex_col().gap(2.0);
    for bi in st.git_branches.len {
        let br = st.git_branches[bi][..];
        let is_cur = br == st.git_branch[..];
        list = list.child(
            kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_row, bi))
                .w_full().h(28.0).px_pad(8.0).rounded(6.0).cursor_pointer()
                .bg(if is_cur { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                .flex_row().items_center().justify_between()
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(6.0)
                        .child(kui::pro_icon(ui, kui::ProIcon.GitBranch, 12.5, if is_cur { p.brand_blue } else { p.ink_muted }))
                        .child(kui_ui::text_el(ui, br).text_size(12.0).text_color(if is_cur { p.ink } else { p.ink_secondary }))
                )
                .child(if is_cur { kui::pro_icon(ui, kui::ProIcon.Check, 12.0, p.brand_blue) } else { kui_ui::div(ui).hidden() })
        );
    }

    kui_ui::div(ui).absolute().inset_0().z_index(84)
        .child(kui_ui::div(ui).id_u64(eid_bg).absolute().inset_0())
        .child(
            kui_ui::div(ui).absolute().z_index(86).bottom(32.0).left(14.0).w(280.0)
                .p(8.0).rounded(10.0).bg(p.bg_card).border_1().border_color(p.border_strong).shadow_lg()
                .flex_col().gap(6.0)
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Switch or Create Branch", "切换或新建分支")).text_size(11.5).font_semibold().text_color(p.ink_muted).px_pad(4.0))
                .child(
                    kui_ui::div(ui).w_full().flex_row().items_center().gap(5.0)
                        .child(
                            kui_ui::div(ui).id_u64(eid_in).flex_1().h(26.0).px_pad(8.0).rounded(6.0).cursor_text()
                                .bg(p.bg_composer_in).border_1().border_color(if st.active_input == app_controller::INPUT_BRANCH_NEW { p.brand_blue } else { p.border })
                                .flex_row().items_center()
                                .child(kense_theme::field_content(ui, st.new_branch_name[..], kense_theme::tr(st.zh, "New branch name...", "输入新分支名..."), st.active_input == app_controller::INPUT_BRANCH_NEW && caret_on, 11.5, p.ink, p.ink_faint))
                        )
                        .child(
                            kui_ui::div(ui).id_u64(eid_add).h(26.0).px_pad(8.0).rounded(6.0).cursor_pointer()
                                .bg(p.action_blue).hover_bg(p.action_blue_h).flex_row().items_center()
                                .child(kui_ui::text_el(ui, "+").text_size(12.5).font_bold().text_color(p.white))
                        )
                )
                .child(list)
        )
}

fn render_notif_toast_stack(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64) -> kui_ui::El {
    if st.notif_toasts.len == 0 || st.notif_open || st.manage_menu_open {
        return kui_ui::div(ui).hidden();
    }
    let p = kense_theme::palette();
    let eid_t_card = kui_ui::eid_hash("kense-nt-card");
    let eid_t_act  = kui_ui::eid_hash("kense-nt-act");
    let eid_t_cls  = kui_ui::eid_hash("kense-nt-cls");

    // Expire old toasts unless hovered (hover-pause via ui.pointer_gen & is_hovered!)
    var keep: i64 = 0;
    for i in st.notif_toasts.len {
        let tid = st.notif_toasts[i].id;
        let ceid = kui_ui::eid_index(eid_t_card, tid);
        let aeid = kui_ui::eid_index(eid_t_act, tid);
        let xeid = kui_ui::eid_index(eid_t_cls, tid);
        if ui.was_clicked(xeid) { continue; }
        if ui.was_clicked(aeid) {
            app_controller::notification_action(st, st.notif_toasts[i].action_kind);
            continue;
        }
        let hovered = ui.is_hovered(ceid) && ui.pointer_gen > st.notif_toasts[i].spawn_ptr_gen;
        if !hovered && now_ms >= st.notif_toasts[i].until_ms && !st.headless_mode {
            continue;
        }
        if keep != i { st.notif_toasts[keep] = st.notif_toasts[i]; }
        keep += 1;
    }
    st.notif_toasts.resize(keep);
    if st.notif_toasts.len == 0 { return kui_ui::div(ui).hidden(); }

    let cap = ide_state::clamp_toast_count(st.notif_toasts.len);
    let toast_bot: f32 = if st.status_picker != 0 { 220.0 } else { 36.0 };
    var stack = kui_ui::div(ui)
        .overlay().absolute().z_index(88).bottom(toast_bot)
        .right(if st.sidebar_on_right { 58.0 } else { 12.0 }).w(388.0)
        .flex_col().gap(6.0);

    for i in cap {
        let nt = st.notif_toasts[i];
        let ceid = kui_ui::eid_index(eid_t_card, nt.id);
        let aeid = kui_ui::eid_index(eid_t_act, nt.id);
        let xeid = kui_ui::eid_index(eid_t_cls, nt.id);
        let sev_col = if nt.severity == ide_state::NOTIF_ERROR { p.red }
                      else if nt.severity == ide_state::NOTIF_WARN { p.amber }
                      else if nt.severity == ide_state::NOTIF_SUCCESS { p.green }
                      else { p.brand_blue };
        let ttl: f32 = if nt.until_ms > nt.created_ms { nt.until_ms - nt.created_ms } else { 4000.0 };
        let rem: f32 = if now_ms < nt.until_ms { (nt.until_ms - now_ms) / ttl } else { 0.0 };
        let rem_clamped = if rem < 0.0 { 0.0 } else if rem > 1.0 { 1.0 } else { rem };
        var card = kui_ui::div(ui)
            .id_u64(ceid).w_full().p(10.0).rounded(8.0).relative().overflow_hidden()
            .bg(p.bg_card).border_1().border_color(if nt.severity == ide_state::NOTIF_ERROR { p.red.with_alpha(0.55) } else { p.border_strong })
            .shadow_lg().flex_col().gap(8.0)
            .child(
                kui_ui::div(ui).w_full().flex_row().items_center().justify_between().gap(8.0)
                    .child(
                        kui_ui::div(ui).flex_row().items_center().gap(8.0).flex_1().overflow_hidden()
                            .child(kui_ui::div(ui).size(8.0).rounded_full().flex_none().bg(sev_col))
                            .child(kui_ui::text_el(ui, nt.message[..]).text_size(12.5).text_color(p.ink).truncate())
                    )
                    .child(
                        kui_ui::div(ui).id_u64(xeid).size(20.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                            .flex_row().items_center().justify_center().flex_none()
                            .child(kui::pro_icon(ui, kui::ProIcon.Close, 11.5, p.ink_muted))
                    )
            )
            .child(
                // KUI Toaster countdown hairline along bottom edge
                kui_ui::div(ui).absolute().left(0.0).bottom(0.0).h(2.0).w(388.0 * rem_clamped)
                    .bg(sev_col.with_alpha(0.65))
            );
        if nt.action_label.len > 0 {
            card = card.child(
                kui_ui::div(ui).w_full().flex_row().justify_end()
                    .child(
                        kui_ui::div(ui).id_u64(aeid).h(24.0).px_pad(10.0).rounded(5.0).cursor_pointer()
                            .bg(p.action_blue).hover_bg(p.action_blue_h).active_bg(p.brand_blue)
                            .flex_row().items_center()
                            .child(kui_ui::text_el(ui, nt.action_label[..]).text_size(11.5).font_medium().text_color(p.white))
                    )
            );
        }
        stack = stack.child(card);
    }
    return stack;
}

fn render_notif_popover(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64) -> kui_ui::El {
    if !st.notif_open { return kui_ui::div(ui).hidden(); }
    st.notif_unread = 0;
    let p = kense_theme::palette();
    let eid_dnd = kui_ui::eid_hash("kense-notif-dnd");
    let eid_clr = kui_ui::eid_hash("kense-notif-clr");
    let eid_cls = kui_ui::eid_hash("kense-notif-close");
    if ui.was_clicked(eid_dnd) { st.notif_dnd = !st.notif_dnd; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    if ui.was_clicked(eid_clr) { st.notif_history.clear(); st.notif_toasts.clear(); }
    if ui.was_clicked(eid_cls) { st.notif_open = false; }

    let show_tool = st.k_tool_running && !st.auto_check_silent;
    let has_items = show_tool || st.notif_history.len > 0 || st.ext_progress.len > 0;
    let title_str = if !has_items {
        kense_theme::tr(st.zh, "NO NEW NOTIFICATIONS", "无新通知")
    } else {
        kense_theme::tr(st.zh, "NOTIFICATIONS", "通知中心")
    };

    var drawer = kui_ui::div(ui)
        .overlay().absolute().z_index(89).bottom(34.0).right(10.0).w(560.0)
        .rounded(10.0).bg(p.bg_card).border_1().border_color(p.border_strong).shadow_lg()
        .flex_col()
        .child(
            kui_ui::div(ui).w_full().h(36.0).px_pad(14.0)
                .border_b_1().border_color(if has_items { p.border } else { kgpui::transparent_black() })
                .flex_row().items_center().justify_between()
                .child(kui_ui::text_el(ui, title_str).text_size(12.0).font_semibold().text_color(p.ink_secondary))
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(4.0)
                        .child(
                            kui_ui::div(ui).id_u64(eid_clr).size(24.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover)
                                .flex_row().items_center().justify_center()
                                .child(kui::pro_icon(ui, kui::ProIcon.Trash, 12.5, p.ink_muted))
                        )
                        .child(
                            kui_ui::div(ui).id_u64(eid_dnd).size(24.0).rounded(5.0).cursor_pointer()
                                .bg(if st.notif_dnd { p.brand_blue.with_alpha(0.18) } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                                .flex_row().items_center().justify_center()
                                .child(kui::morph_mark_canvas(ui, kui::Glyph.Bell, kui::Glyph.BellOff, if st.notif_dnd { 1.0 } else { 0.0 }, 0.0, 12.5, p.ink_muted, p.brand_blue, p.bg_card))
                        )
                        .child(
                            kui_ui::div(ui).id_u64(eid_cls).size(24.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover)
                                .flex_row().items_center().justify_center()
                                .child(kui::pro_icon(ui, kui::ProIcon.ChevronDown, 13.0, p.ink_muted))
                        )
                )
        );
    if has_items {
        var body = kui_ui::div(ui).w_full().max_h(280.0).overflow_y_scroll().p(8.0).flex_col().gap(5.0);
        if show_tool {
            body = body.child(kui_ui::text_el(ui, if st.zh { "正在运行 K 工具…" } else { "Running K tool…" })
                .id_u64(kui_ui::eid_hash("kense-tool-running")).text_size(12.5).text_color(p.ink));
        }
        for pi in st.ext_progress.len {
            let ev = st.ext_progress[pi];
            var label: u8[..256] = "";
            if ev.title.len > 0 { label.append(ev.title[..]); }
            else { label.append(if st.zh { "扩展任务" } else { "Extension task" }); }
            if ev.message.len > 0 { label.append(" · "); label.append(ev.message[..]); }
            if ev.total > 0 {
                var pct: u8[..24] = "";
                format(pct, ev.total);
                label.append(" "); label.append(pct[..]); label.append("%");
            }
            var task = kui_ui::div(ui).w_full().flex_row().items_center().gap(8.0).p(8.0)
                .child(kui_ui::text_el(ui, label[..]).flex_1().text_size(12.5).text_color(p.ink));
            if ev.cancel_requested {
                task = task.child(kui_ui::text_el(ui, if st.zh { "正在取消…" } else { "Cancelling…" }).text_size(12.0).text_color(p.ink_muted));
            } else if ev.cancellable {
                let cancel = kui_ui::eid_index(kui_ui::eid_hash("kense-progress-cancel"), ev.ticket);
                let caption = if st.zh { "取消" } else { "Cancel" };
                if ui.was_clicked(cancel) && !app_controller::request_progress_cancel(st, pi) {
                    app_controller::show_toast(st, if st.zh { "无法发送取消请求" } else { "Could not send cancellation" }, now_ms);
                }
                task = task.child(kui_ui::div(ui).id_u64(cancel).role(kgpui::Role.Button).aria_label(caption)
                    .cursor_pointer().px_pad(6.0).h(22.0).rounded(4.0).hover_bg(p.bg_hover)
                    .child(kui_ui::text_el(ui, caption).text_size(12.0).text_color(p.brand_blue)));
            }
            body = body.child(task);
        }
        var i = st.notif_history.len - 1;
        while i >= 0 {
            let nt = st.notif_history[i];
            let action = kui_ui::eid_index(kui_ui::eid_hash("kense-notif-history-action"), nt.id);
            var row = kui_ui::div(ui).w_full().p(10.0).rounded(7.0).bg(p.bg_panel).border_1().border_color(p.border)
                .flex_row().items_center().gap(8.0)
                .child(kui::pro_icon(ui, kui::ProIcon.Bell, 12.5, if nt.severity >= ide_state::NOTIF_ERROR { p.red } else { p.brand_blue }))
                .child(kui_ui::text_el(ui, nt.message[..]).flex_1().text_size(12.5).text_color(p.ink));
            if nt.action_kind > 0 && nt.action_label.len > 0 {
                if ui.was_clicked(action) {
                    app_controller::notification_action(st, nt.action_kind);
                    st.notif_open = false;
                    app_controller::dismiss_notification(st, nt.id);
                }
                row = row.child(kui_ui::div(ui).id_u64(action).role(kgpui::Role.Button).aria_label(nt.action_label[..])
                    .cursor_pointer().px_pad(6.0).h(22.0).rounded(4.0).hover_bg(p.bg_hover)
                    .child(kui_ui::text_el(ui, nt.action_label[..]).text_size(12.0).text_color(p.brand_blue)));
            }
            body = body.child(row);
            i -= 1;
        }
        drawer = drawer.child(body);
    }
    return drawer;
}

struct QpRow {
    action_kind: i32      = 0,
    arg_idx:     i64      = 0,
    checked:     bool     = false,
    title:       u8[..96] = "",
    detail:      u8[..96] = "",
    kbd:         u8[..32] = "",
    icon_kind:   i32      = 0, // 0=file, 1=cmd, 2=sym, 3=view, 4=term, 5=layout, 6=branch, 7=check
}

fn hidden_quick_open(ui: kui_ui::Ui&, st: app_controller::AppState&) -> kui_ui::El {
    if ui.is_focused(kui_ui::eid_hash("kense-quick-open-input")) { ui.clear_focus(); }
    if st.active_input == app_controller::INPUT_QUICK_SEARCH {
        st.active_input = if app_controller::focused_file(st) >= 0 { app_controller::INPUT_EDITOR } else { app_controller::INPUT_NONE };
    }
    return kui_ui::div(ui).hidden();
}

fn render_quick_open_modal(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64) -> kui_ui::El {
    // Give the titlebar command a visible response even on the first frame.
    let slide = kense_motion::sample_palette(st.quick_open_visible);
    let alpha = if st.qp_mode == ide_state::QP_CUSTOMIZE_LAYOUT { 1.0 } else { slide };
    if !st.quick_open_visible || st.picker_enter_query[..] != st.quick_search[..] {
        st.picker_enter_query.clear();
    }
    // Unmount the full-screen hit target immediately, even with animations enabled.
    if !st.quick_open_visible { return hidden_quick_open(ui, st); }
    let p = kense_theme::palette();
    let eid_bg       = kui_ui::eid_hash("kense-quick-open-bg");
    let eid_surf     = kui_ui::eid_hash("kense-quick-open-surf");
    let eid_input    = kui_ui::eid_hash("kense-quick-open-input");
    let eid_close    = kui_ui::eid_hash("kense-quick-open-close");
    let eid_row_base = kui_ui::eid_hash("kense-quick-open-row");

    if ui.was_clicked(eid_close) || ui.was_clicked(eid_bg) {
        app_controller::cancel_quick_pick(st);
        return hidden_quick_open(ui, st);
    }

    // Shared QuickPick rows, including log levels and window logs.
    // (0=Files/Cmd/Symbols/etc., 1=Customize Layout, 2=Encoding, 3=Indent, 4=EOL, 5=Language, 6=Branch)
    var qrows: QpRow[>..] = [];
    var waiting_for_files = false;
    let q_raw = st.quick_search[..];
    let zh = st.zh;

    let is_cmd  = st.qp_mode == ide_state::QP_FILES && q_raw.len > 0 && q_raw[0] == '>';
    let is_grep = st.qp_mode == ide_state::QP_FILES && q_raw.len > 0 && q_raw[0] == '?';
    let is_line = st.qp_mode == ide_state::QP_FILES && q_raw.len > 0 && q_raw[0] == ':';
    let is_sym  = st.qp_mode == ide_state::QP_FILES && q_raw.len > 0 && q_raw[0] == '@';
    let is_wsym = st.qp_mode == ide_state::QP_FILES && q_raw.len > 0 && q_raw[0] == '#';
    let is_edt  = st.qp_mode == ide_state::QP_FILES && starts_with(q_raw, "edt ");
    let is_view = st.qp_mode == ide_state::QP_FILES && starts_with(q_raw, "view ");
    let is_term = st.qp_mode == ide_state::QP_FILES && starts_with(q_raw, "term ");

    if st.qp_mode == ide_state::QP_OPEN_PATH || st.qp_mode == ide_state::QP_SAVE_PATH {
        var row = QpRow { action_kind: 27, icon_kind: 1, .. };
        if st.qp_mode == ide_state::QP_SAVE_PATH {
            row.title.append(kense_theme::tr(zh, "Save new file", "保存新文件"));
            row.detail.append(kense_theme::tr(zh, "Relative to the current folder", "相对于当前文件夹"));
        } else if q_raw.len == 0 || q_raw == "." {
            row.title.append(kense_theme::tr(zh, "Open workspace folder", "打开工作区文件夹"));
        } else {
            row.title.append(kense_theme::tr(zh, "Open file or folder", "打开文件或文件夹"));
            row.detail.append(kense_theme::tr(zh, "Relative to the workspace", "相对于工作区"));
        }
        qrows.push(row);
    } else if st.qp_mode == ide_state::QP_CUSTOMIZE_LAYOUT {
        for ci in 0..9 {
            if ci == 1 { continue; }
            let lbl = if ci == 0 { kense_theme::tr(zh, "Primary Side Bar", "主侧栏") }
                else if ci == 2 { kense_theme::tr(zh, "Panel", "面板") }
                else if ci == 3 { kense_theme::tr(zh, "Status Bar", "状态栏") }
                else if ci == 4 { kense_theme::tr(zh, "Side Bar Position", "主侧栏位置") }
                else if ci == 5 { kense_theme::tr(zh, "Panel Alignment", "面板对齐方式") }
                else if ci == 6 { kense_theme::tr(zh, "Floating Cards / Compact Density", "浮动圆角卡片 / 紧凑密度") }
                else if ci == 7 { kense_theme::tr(zh, "ActivityBar Hover-Peek Drawer", "侧边栏悬停预览抽屉") }
                else { kense_theme::tr(zh, "Reset Layout to Default", "重置为默认布局") };
            if q_raw.len > 0 && !ide_state::path_matches_query(lbl, q_raw) { continue; }
            let det = if ci == 0 { if st.ide_sidebar { kense_theme::tr(zh, "Visible", "显示") } else { kense_theme::tr(zh, "Hidden", "隐藏") } }
                else if ci == 2 { if st.ide_bottom_panel { kense_theme::tr(zh, "Visible", "显示") } else { kense_theme::tr(zh, "Hidden", "隐藏") } }
                else if ci == 3 { if st.status_bar_visible { kense_theme::tr(zh, "Visible", "显示") } else { kense_theme::tr(zh, "Hidden", "隐藏") } }
                else if ci == 4 { if st.sidebar_on_right { kense_theme::tr(zh, "Right", "右侧") } else { kense_theme::tr(zh, "Left", "左侧") } }
                else if ci == 5 {
                    if st.panel_align == ide_state::PANEL_ALIGN_LEFT { kense_theme::tr(zh, "Left", "左对齐") }
                    else if st.panel_align == ide_state::PANEL_ALIGN_RIGHT { kense_theme::tr(zh, "Right", "右对齐") }
                    else if st.panel_align == ide_state::PANEL_ALIGN_JUSTIFY { kense_theme::tr(zh, "Justify", "两端对齐") }
                    else { kense_theme::tr(zh, "Center", "居中") }
                }
                else if ci == 6 { if st.layout_density == ide_state::DENSITY_COMPACT { kense_theme::tr(zh, "Compact", "紧凑平铺") } else { kense_theme::tr(zh, "Floating Cards", "浮动卡片") } }
                else if ci == 7 { if st.sidebar_hover_peek { kense_theme::tr(zh, "Enabled", "已开启") } else { kense_theme::tr(zh, "Disabled", "已关闭") } }
                else { "" };
            let kbd = if ci == 0 { app_controller::primary_shortcut(st, ide_state::KCMD_TOGGLE_SIDEBAR) }
                else if ci == 2 { app_controller::primary_shortcut(st, ide_state::KCMD_TOGGLE_PANEL) } else { "" };
            let chk = (ci == 0 && st.ide_sidebar) || (ci == 2 && st.ide_bottom_panel) ||
                      (ci == 3 && st.status_bar_visible) || (ci == 6 && st.layout_density == ide_state::DENSITY_COMFORTABLE) || (ci == 7 && st.sidebar_hover_peek);
            var qr = QpRow { action_kind: 10, arg_idx: ci, checked: chk, icon_kind: 5, .. };
            let ln = if lbl.len > 96 { 96 } else { lbl.len }; qr.title.append(lbl[0..ln]);
            let dn = if det.len > 96 { 96 } else { det.len }; qr.detail.append(det[0..dn]);
            let kn = if kbd.len > 32 { 32 } else { kbd.len }; qr.kbd.append(kbd[0..kn]);
            qrows.push(qr);
        }
        if starts_with(q_raw, "save ") && q_raw.len > 5 {
            let name = trim(q_raw[5..q_raw.len]);
            var qr = QpRow { action_kind: 19, arg_idx: -1, icon_kind: 5, .. };
            qr.title.append(kense_theme::tr(zh, "Save current layout as ", "将当前布局保存为 "));
            let room = 96 - qr.title.len;
            qr.title.append(name[0..(if name.len > room { room } else { name.len })]);
            qr.detail.append(kense_theme::tr(zh, "Enter to save this workspace preset", "按回车保存此工作区预设"));
            qrows.push(qr);
        }
        for li in st.named_layouts.len {
            let name = st.named_layouts[li].name[..];
            if q_raw.len > 0 && !ide_state::path_matches_query(name, q_raw) { continue; }
            var qr = QpRow { action_kind: 20, arg_idx: li, checked: li == st.active_named_layout, icon_kind: 5, .. };
            qr.title.append(kense_theme::tr(zh, "Apply layout: ", "应用布局："));
            let room = 96 - qr.title.len;
            qr.title.append(name[0..(if name.len > room { room } else { name.len })]);
            qr.detail.append(kense_theme::tr(zh, "Workspace preset", "工作区预设"));
            qrows.push(qr);
        }
    } else if st.qp_mode == ide_state::QP_PROFILES {
        for i in st.profile_list.len {
            let current = st.profile_list[i].id[..] == st.profile.id[..];
            let label = if zh && i == 0 { "默认" } else { st.profile_list[i].name[..] };
            if q_raw.len > 0 && !ide_state::path_matches_query(label, q_raw) { continue; }
            var row = QpRow { action_kind: 23, arg_idx: i, icon_kind: 7, checked: current, .. };
            row.title.append(label);
            if current { app_controller::compact_label(kense_theme::tr(zh, "Current profile", "当前配置档案"), row.detail); }
            qrows.push(row);
        }
        for i in 2 {
            if i == 1 && st.profile.id.len == 0 { continue; }
            let label = if i == 0 { kense_theme::tr(zh, "Create Profile...", "新建配置档案…") }
                        else { kense_theme::tr(zh, "Rename Current Profile...", "重命名当前配置档案…") };
            if q_raw.len > 0 && !ide_state::path_matches_query(label, q_raw) { continue; }
            var row = QpRow { action_kind: 24, arg_idx: i, icon_kind: 1, .. };
            app_controller::compact_label(label, row.title);
            qrows.push(row);
        }
    } else if st.qp_mode == ide_state::QP_PROFILE_CREATE || st.qp_mode == ide_state::QP_PROFILE_RENAME {
        var row = QpRow { action_kind: 25, icon_kind: 1, .. };
        app_controller::compact_label(if st.qp_mode == ide_state::QP_PROFILE_CREATE {
            kense_theme::tr(zh, "Create Empty Profile", "创建空配置档案")
        } else { kense_theme::tr(zh, "Rename Current Profile", "重命名当前配置档案") }, row.title);
        app_controller::compact_label(trim(q_raw), row.detail);
        qrows.push(row);
    } else if st.qp_mode == ide_state::QP_PROFILE_SWITCH {
        var row = QpRow { action_kind: 26, icon_kind: 1, .. };
        app_controller::compact_label(kense_theme::tr(zh, "Reload Window and Switch Profile", "重新加载窗口并切换配置档案"), row.title);
        row.detail.append(if zh && st.profile_target.id.len == 0 { "默认" } else { st.profile_target.name[..] });
        qrows.push(row);
    } else if st.qp_mode == ide_state::QP_LOG_LEVEL {
        for li in 0..6 {
            let level = li as! i32;
            let label = ide_state::log_level_name(level);
            let local = if li == 0 { "跟踪" } else if li == 1 { "调试" } else if li == 2 { "信息" }
                        else if li == 3 { "警告" } else if li == 4 { "错误" } else { "关闭" };
            if q_raw.len > 0 && !ide_state::path_matches_query(label, q_raw) && !(zh && ide_state::path_matches_query(local, q_raw)) { continue; }
            var qr = QpRow { action_kind: 21, arg_idx: li, checked: level == st.window_log.level, icon_kind: 7, .. };
            qr.title.append(if zh { local } else { label });
            if zh { qr.detail.append(label); }
            qrows.push(qr);
        }
    } else if st.qp_mode == ide_state::QP_LOG_SOURCE {
        for li in 0..2 {
            let label = if li == 0 { kense_theme::tr(zh, "Window", "窗口") }
                        else { kense_theme::tr(zh, "Previous Window", "上次窗口") };
            if q_raw.len > 0 && !ide_state::path_matches_query(label, q_raw) { continue; }
            var qr = QpRow { action_kind: 22, arg_idx: li, icon_kind: 7, .. };
            qr.title.append(label);
            qrows.push(qr);
        }
    } else if st.qp_mode == ide_state::QP_ENCODING {
        for ci in 0..4 {
            let lbl = ide_state::encoding_label(ci as! i32);
            if q_raw.len > 0 && !ide_state::path_matches_query(lbl, q_raw) { continue; }
            var qr = QpRow { action_kind: 11, arg_idx: ci, checked: (ci as! i32) == st.sb_encoding, icon_kind: 7, .. };
            qr.title.append(lbl);
            qr.detail.append(kense_theme::tr(zh, "Reopen & Save with Encoding", "通过编码重新打开 / 保存"));
            qrows.push(qr);
        }
    } else if st.qp_mode == ide_state::QP_INDENT {
        for ii in 0..3 {
            let sz = if ii == 0 { 2 } else if ii == 1 { 4 } else { 8 };
            let lbl = if ii == 0 { kense_theme::tr(zh, "Indent Using Spaces: 2", "使用空格缩进：2") }
                      else if ii == 1 { kense_theme::tr(zh, "Indent Using Spaces: 4", "使用空格缩进：4") }
                      else { kense_theme::tr(zh, "Indent Using Spaces: 8", "使用空格缩进：8") };
            if q_raw.len > 0 && !ide_state::path_matches_query(lbl, q_raw) { continue; }
            var qr = QpRow { action_kind: 12, arg_idx: sz, checked: st.editor_tab_size == sz, icon_kind: 7, .. };
            let ln = if lbl.len > 96 { 96 } else { lbl.len }; qr.title.append(lbl[0..ln]);
            qrows.push(qr);
        }
    } else if st.qp_mode == ide_state::QP_EOL {
        let crlf = app_controller::active_editor_buf_mut(st).eol_crlf;
        for ei in 0..2 {
            let lbl = if ei == 0 { "LF (Unix / macOS)" } else { "CRLF (Windows)" };
            if q_raw.len > 0 && !ide_state::path_matches_query(lbl, q_raw) { continue; }
            var qr = QpRow { action_kind: 13, arg_idx: ei, checked: (ei == 1) == crlf, icon_kind: 7, .. };
            qr.title.append(lbl);
            qrows.push(qr);
        }
    } else if st.qp_mode == ide_state::QP_LANGUAGE {
        let focused = app_controller::focused_file(st);
        let cur_lid = if focused >= 0 && focused < st.open_files.len { st.open_files[focused].lang_override } else { -1 };
        let auto_label = kense_theme::tr(zh, "Auto Detect", "自动识别");
        if q_raw.len == 0 || ide_state::path_matches_query(auto_label, q_raw) {
            var qr = QpRow { action_kind: 14, arg_idx: -1, checked: cur_lid == -1, icon_kind: 7, .. };
            qr.title.append(auto_label);
            qrows.push(qr);
        }
        for li in 0..18 {
            let lbl = ide_state::lang_label_by_id(li as! i32);
            if q_raw.len > 0 && !ide_state::path_matches_query(lbl, q_raw) { continue; }
            var qr = QpRow { action_kind: 14, arg_idx: li, checked: (li as! i32) == cur_lid, icon_kind: 7, .. };
            qr.title.append(lbl);
            qrows.push(qr);
        }
    } else if st.qp_mode == ide_state::QP_BRANCH {
        if q_raw.len > 0 {
            var qr = QpRow { action_kind: 16, arg_idx: -1, icon_kind: 6, .. };
            let pfx = kense_theme::tr(zh, "+ Create new branch: ", "+ 创建并切换新分支：");
            qr.title.append(pfx);
            let rem = 96 - qr.title.len;
            if rem > 0 { let take = if q_raw.len > rem { rem } else { q_raw.len }; qr.title.append(q_raw[0..take]); }
            qrows.push(qr);
        }
        for bi in st.git_branches.len {
            let br = st.git_branches[bi][..];
            if q_raw.len > 0 && !ide_state::path_matches_query(br, q_raw) { continue; }
            var qr = QpRow { action_kind: 15, arg_idx: bi, checked: br == st.git_branch[..], icon_kind: 6, .. };
            qr.title.append(br);
            if br == st.git_branch[..] { qr.detail.append(kense_theme::tr(zh, "Current", "当前分支")); }
            qrows.push(qr);
        }
    } else if is_line {
        let target_ln, ok = parse_int(trim(q_raw[1..q_raw.len]));
        if ok { let _ = app_controller::goto_focused_line(st, target_ln, false); }
    } else if is_wsym {
        if st.ws_symbols.len == 0 && st.folder_open { app_controller::refresh_workspace_symbols(st); }
        let sq = if q_raw.len > 1 { trim(q_raw[1..q_raw.len]) } else { "" };
        for wi in st.ws_symbols.len {
            let sym = st.ws_symbols[wi];
            if sq.len > 0 && !ide_state::path_matches_query(sym.name[..], sq) { continue; }
            var qr = QpRow { action_kind: 4, arg_idx: wi, icon_kind: 2, .. };
            let ln = if sym.name.len > 96 { 96 } else { sym.name.len }; qr.title.append(sym.name[0..ln]);
            let dn = if sym.rel_path.len > 80 { 80 } else { sym.rel_path.len }; qr.detail.append(sym.rel_path[0..dn]);
            qr.detail.push(':'); format(qr.detail, sym.line + 1);
            qrows.push(qr);
            if qrows.len >= 24 { break; }
        }
    } else if is_view {
        let vq = if q_raw.len > 5 { trim(q_raw[5..q_raw.len]) } else { "" };
        for vi in 0..9 {
            let vlbl = if vi == 0 { kense_theme::tr(zh, "Explorer", "资源管理器") }
                else if vi == 1 { kense_theme::tr(zh, "Search", "搜索") }
                else if vi == 2 { kense_theme::tr(zh, "Source Control", "源代码管理") }
                else if vi == 3 { kense_theme::tr(zh, "Run and Debug", "运行和调试") }
                else if vi == 4 { kense_theme::tr(zh, "Extensions", "扩展") }
                else if vi == 5 { kense_theme::tr(zh, "Testing", "测试") }
                else if vi == 6 { kense_theme::tr(zh, "Problems", "问题面板") }
                else if vi == 7 { kense_theme::tr(zh, "Output", "输出面板") }
                else { kense_theme::tr(zh, "Terminal", "集成终端") };
            if vq.len > 0 && !ide_state::path_matches_query(vlbl, vq) { continue; }
            var qr = QpRow { action_kind: 6, arg_idx: vi, icon_kind: 3, .. };
            let ln = if vlbl.len > 96 { 96 } else { vlbl.len }; qr.title.append(vlbl[0..ln]);
            let dt = if vi < kense_workspace::IDE_NAV_COUNT { kense_theme::tr(zh, "Side Bar", "主侧栏") } else { kense_theme::tr(zh, "Panel", "底部面板") };
            qr.detail.append(dt);
            qrows.push(qr);
        }
    } else if is_term {
        for ti in st.term_sessions.len {
            var qr = QpRow { action_kind: 7, arg_idx: ti, icon_kind: 4, .. };
            let tn = st.term_sessions[ti].title[..];
            let ln = if tn.len > 96 { 96 } else { tn.len }; qr.title.append(tn[0..ln]);
            qrows.push(qr);
        }
    } else if is_sym {
        let sq = if q_raw.len > 1 { trim(q_raw[1..q_raw.len]) } else { "" };
        for si in st.outline_symbols.len {
            let sym = st.outline_symbols[si];
            if sq.len > 0 && !ide_state::path_matches_query(sym.name[..], sq) { continue; }
            var qr = QpRow { action_kind: 3, arg_idx: si, icon_kind: 2, .. };
            let ln = if sym.name.len > 96 { 96 } else { sym.name.len }; qr.title.append(sym.name[0..ln]);
            qr.detail.append(if zh { "第 " } else { "Ln " }); format(qr.detail, sym.line + 1);
            qrows.push(qr);
            if qrows.len >= 24 { break; }
        }
    } else if is_edt {
        let eq = if q_raw.len > 4 { trim(q_raw[4..q_raw.len]) } else { "" };
        for ei in st.open_files.len {
            let f = st.open_files[ei];
            var label: u8[>..] = [];
            app_controller::resource_label(st, f.full_path[..], label);
            if eq.len > 0 && !ide_state::path_matches_query(f.name[..], eq) &&
               !ide_state::path_matches_query(label[..], eq) { continue; }
            var qr = QpRow { action_kind: 5, arg_idx: ei, icon_kind: 0, .. };
            app_controller::compact_label(f.name[..], qr.title);
            app_controller::compact_label(label[..], qr.detail);
            qrows.push(qr);
        }
    } else if is_cmd {
        let cmd_q = if q_raw.len > 1 { trim(q_raw[1..q_raw.len]) } else { "" };
        for ci in 0..ide_state::PALETTE_COMMAND_COUNT {
            if ci == 32 && !app_controller::can_link_names(st) { continue; }
            if !ide_state::palette_available(ci, app_controller::focused_file(st) >= 0, st.batch_files.len > 0, st.folder_open) { continue; }
            let label = if ci == 0 { kense_theme::tr(zh, "Preferences: Open Settings", "首选项：打开设置") }
                else if ci == 1 { kense_theme::tr(zh, "Preferences: Open Settings (JSON)", "首选项：打开设置 (JSON)") }
                else if ci == 2 { kense_theme::tr(zh, "Preferences: Open Keyboard Shortcuts", "首选项：打开键盘快捷方式") }
                else if ci == 3 { kense_theme::tr(zh, "View: Toggle Terminal", "视图：切换集成终端") }
                else if ci == 4 { kense_theme::tr(zh, "View: Split Editor Right", "视图：向右拆分编辑器") }
                else if ci == 5 { kense_theme::tr(zh, "K: Run k check on Active File", "K：对当前文件运行 k check") }
                else if ci == 6 { kense_theme::tr(zh, "K: Run k verify (--solver builtin)", "K：对当前文件运行 k verify 形式化验证") }
                else if ci == 7 { kense_theme::tr(zh, "File: Save Active File", "文件：保存当前文件") }
                else if ci == 8 { kense_theme::tr(zh, "View: Show Source Control", "视图：打开源代码管理") }
                else if ci == 9 { kense_theme::tr(zh, "File: Open Folder...", "文件：打开工作区文件夹...") }
                else if ci == 10 { kense_theme::tr(zh, "Preferences: Toggle Light / Dark Theme", "首选项：切换浅色/深色主题") }
                else if ci == 11 { kense_theme::tr(zh, "View: Toggle Floating Cards / Compact Density", "视图：切换浮动卡片/紧凑布局密度") }
                else if ci == 12 { kense_theme::tr(zh, "View: Move Primary Side Bar Left / Right", "视图：切换主侧栏左/右位置") }
                else if ci == 13 { kense_theme::tr(zh, "View: Toggle Word Wrap", "视图：切换自动换行") }
                else if ci == 14 { kense_theme::tr(zh, "View: Toggle Minimap", "视图：切换代码微缩图") }
                else if ci == 15 { kense_theme::tr(zh, "Help: Open Welcome Tab", "帮助：打开欢迎页") }
                else if ci == 16 { kense_theme::tr(zh, "Debug: Toggle Floating Debug Toolbar", "调试：显示/隐藏浮动调试工具栏") }
                else if ci == 17 { kense_theme::tr(zh, "View: Customize Layout...", "视图：自定义布局...") }
                else if ci == 18 { kense_theme::tr(zh, "Notifications: Toggle Do Not Disturb", "通知：切换勿扰模式") }
                else if ci == 19 { kense_theme::tr(zh, "View: Split Editor Down", "视图：向下拆分编辑器") }
                else if ci == 20 { kense_theme::tr(zh, "View: 2x2 Editor Grid (4 Groups)", "视图：2×2 四组网格分屏") }
                else if ci == 21 { kense_theme::tr(zh, "View: Close Active Editor Group", "视图：关闭当前编辑器组") }
                else if ci == 22 { kense_theme::tr(zh, "View: Move Tab to Next Editor Group", "视图：移动标签页至下一组") }
                else if ci == 23 { kense_theme::tr(zh, "Markdown: Open Live Webview Preview", "Markdown：打开原生 Webview 实时预览") }
                else if ci == 24 { kense_theme::tr(zh, "Merge: Open 3-Way Merge Editor", "合并：打开 3-Way 合并编辑器") }
                else if ci == 25 { kense_theme::tr(zh, "Testing: Run All Workspace Tests", "测试：运行工作区全部测试") }
                else if ci == 26 { kense_theme::tr(zh, "Testing: Refresh Test Explorer", "测试：刷新测试资源管理器") }
                else if ci == 29 { kense_theme::tr(zh, "Preferences: File Icon Theme", "首选项：文件图标主题") }
                else if ci == 30 { kense_theme::tr(zh, "Preferences: Export Keyboard Shortcuts", "首选项：导出快捷键") }
                else if ci == 33 { kense_theme::tr(zh, "Developer: Show Logs...", "开发人员：显示日志…") }
                else if ci == 35 { kense_theme::tr(zh, "Profiles: Switch Profile...", "配置档案：切换配置档案…") }
                else if ci == 36 { kense_theme::tr(zh, "Go to Call Hierarchy", "转到调用层级") }
                else if ci == 37 { kense_theme::tr(zh, "Go to Type Hierarchy", "转到类型层级") }
                else if ci == 34 { kense_theme::tr(zh, "Developer: Set Log Level...", "开发人员：设置日志级别…") }
                else if ci == 32 { kense_theme::tr(zh, "Start Linked Editing", "开始关联编辑") }
                else if ci == 31 { kense_theme::tr(zh, "Toggle Tab Key Moves Focus", "切换 Tab 键移动焦点") }
                else if ci == 28 && st.batch_undone { kense_theme::tr(zh, "Search: Redo Last Workspace Replace", "搜索：重做上次工作区替换") }
                else if ci == 28 { kense_theme::tr(zh, "Search: Undo Last Workspace Replace", "搜索：撤销上次工作区替换") }
                else if st.workspace_trusted { kense_theme::tr(zh, "Workspace: Revoke Trust", "工作区：撤销信任") }
                else { kense_theme::tr(zh, "Workspace: Trust Folder", "工作区：信任文件夹") };
            let command = ide_state::palette_command(ci);
            let kbd = if command >= 0 { app_controller::primary_shortcut(st, command) }
                else if ci == 8 { "Ctrl Shift G" } else if ci == 13 { "Opt Z" } else { "" };
            if cmd_q.len > 0 && !ide_state::path_matches_query(label, cmd_q) &&
               !(ci == 29 && ide_state::path_matches_query("workbench.iconTheme workbench.action.selectIconTheme Material File Icon Theme 文件图标主题", cmd_q)) { continue; }
            var qr = QpRow { action_kind: 1, arg_idx: ci, icon_kind: 1, .. };
            let ln = if label.len > 96 { 96 } else { label.len }; qr.title.append(label[0..ln]);
            let kn = if kbd.len > 32 { 32 } else { kbd.len }; qr.kbd.append(kbd[0..kn]);
            qrows.push(qr);
        }
        // Discovered workspace tasks (`tasks.json` / `Makefile`) directly runnable from Command Palette!
        for ti in st.workspace_tasks.len {
            if qrows.len >= 36 { break; }
            var tlbl: u8[..96] = "Tasks: Run ";
            let rem = 96 - tlbl.len;
            let tn = if st.workspace_tasks[ti].label.len > rem { rem } else { st.workspace_tasks[ti].label.len };
            if tn > 0 { tlbl.append(st.workspace_tasks[ti].label[0..tn]); }
            if cmd_q.len > 0 && !ide_state::path_matches_query(tlbl[..], cmd_q) { continue; }
            var qr = QpRow { action_kind: 17, arg_idx: ti, icon_kind: 1, .. };
            qr.title.append(tlbl[..]);
            let dn = if st.workspace_tasks[ti].command.len > 96 { 96 } else { st.workspace_tasks[ti].command.len };
            if dn > 0 { qr.detail.append(st.workspace_tasks[ti].command[0..dn]); }
            qrows.push(qr);
        }
    } else if is_grep {
        for hi in st.quick_search_hits.len {
            let h = st.quick_search_hits[hi];
            var qr = QpRow { action_kind: 2, arg_idx: hi, icon_kind: 1, .. };
            var label: u8[>..] = [];
            app_controller::resource_label(st, h.file[..], label);
            app_controller::compact_label(h.preview[..], qr.title);
            app_controller::compact_label(label[..], qr.detail, 74);
            qr.detail.push(':'); format(qr.detail, h.line);
            qrows.push(qr);
            if qrows.len >= 24 { break; }
        }
    } else if q_raw.len > 0 && st.folder_open {
        if st.quick_open_visible { app_controller::request_picker_files(st, q_raw); }
        waiting_for_files = st.quick_open_visible && st.picker_status == k_tools::SEARCH_RUNNING;
        if st.picker_query[..] == q_raw {
            for i in st.picker_hits.len {
                let rel = st.picker_hits[i].file[..];
                let name = app_controller::file_basename(rel);
                var qr = QpRow { action_kind: 18, arg_idx: i, icon_kind: 0, .. };
                var label: u8[>..] = [];
                app_controller::resource_label(st, rel, label);
                app_controller::compact_label(name, qr.title);
                app_controller::compact_label(label[..], qr.detail);
                qrows.push(qr);
            }
        }
    } else {
        for i in st.tree_entries.len {
            let e = st.tree_entries[i];
            if e.is_dir { continue; }
            if q_raw.len > 0 && !ide_state::path_matches_query(e.rel_path[..], q_raw) { continue; }
            var qr = QpRow { action_kind: 0, arg_idx: i, icon_kind: 0, .. };
            var label: u8[>..] = [];
            app_controller::resource_label(st, e.rel_path[..], label);
            app_controller::compact_label(e.name[..], qr.title);
            app_controller::compact_label(label[..], qr.detail);
            qrows.push(qr);
            if qrows.len >= 24 { break; }
        }
    }

    // Clamp keyboard selection & resolve clicked or Enter-confirmed item
    var chosen: i64 = -1;
    if qrows.len > 0 {
        st.palette_sel = ide_state::picker_row(st.palette_sel, qrows.len);
        var moved = false;
        for ev in ui.events { if ev.kind == kui_ui::UiEventKind.MouseMove { moved = true; } }
        for ri in qrows.len {
            let rid = kui_ui::eid_index(eid_row_base, ri);
            if ui.was_clicked(rid) { chosen = ri; break; }
            if moved && ui.is_hovered(rid) { st.palette_sel = ri; }
        }
        if chosen < 0 && st.quick_open_visible && (st.qp_confirm_req ||
            (st.picker_enter_query.len > 0 && qrows[0].action_kind == 18)) {
            chosen = st.palette_sel;
        }
    }
    // A fast Return may arrive before the worker. Only confirm that exact query.
    if waiting_for_files && st.qp_confirm_req {
        st.picker_enter_query.clear();
        st.picker_enter_query.append(q_raw);
    } else if !waiting_for_files {
        st.picker_enter_query.clear();
    }
    st.qp_confirm_req = false;

    if chosen >= 0 && chosen < qrows.len {
        let cr = qrows[chosen];
        let ak = cr.action_kind;
        let ai = cr.arg_idx;
        if ak == 27 {
            let _ = app_controller::confirm_workspace_path(st, now_ms);
        } else if ak == 18 && ai >= 0 && ai < st.picker_hits.len && st.picker_query[..] == q_raw {
            app_controller::open_file_by_rel_path(st, st.picker_hits[ai].file[..]);
            st.quick_open_visible = false;
        } else if ak == 0 {
            app_controller::open_file_from_entry(st, ai);
            st.quick_open_visible = false;
        } else if ak == 1 {
            st.quick_open_visible = false;
            let command = ide_state::palette_command(ai);
            if command >= 0 { let _ = app_controller::dispatch_named_command(st, ui, command, now_ms); }
            else if ai == 1 { app_controller::open_settings_json(st, now_ms); }
            else if ai == 2 { app_controller::open_keyboard_shortcuts(st); }
            else if ai == 5 { app_controller::trigger_k_tool(st, k_tools::KTOOL_CHECK, now_ms); }
            else if ai == 6 { app_controller::trigger_k_tool(st, k_tools::KTOOL_VERIFY, now_ms); }
            else if ai == 8 { app_controller::activate_primary_view(st, kense_workspace::IDE_NAV_SCM, false); }
            else if ai == 9 { app_controller::choose_folder_dialog(st, now_ms); }
            else if ai == 11 { st.layout_density = if st.layout_density == ide_state::DENSITY_COMPACT { ide_state::DENSITY_COMFORTABLE } else { ide_state::DENSITY_COMPACT }; st.workspace_dirty = true; }
            else if ai == 12 { app_controller::move_primary_sidebar(st, false); }
            else if ai == 13 { app_controller::toggle_word_wrap(st); }
            else if ai == 14 { st.editor_minimap = !st.editor_minimap; st.prefs_dirty = true; }
            else if ai == 15 { app_controller::stash_active_editor_buffer(st); st.active_file_idx = -1; st.diff_mode = false; }
            else if ai == 16 { st.debug_toolbar_active = !st.debug_toolbar_active; }
            else if ai == 17 { app_controller::open_quick_pick(st, ide_state::QP_CUSTOMIZE_LAYOUT, ""); }
            else if ai == 18 { st.notif_dnd = !st.notif_dnd; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
            else if ai == 19 { app_controller::grid_split_down(st, now_ms); }
            else if ai == 20 { app_controller::grid_split_2x2(st, now_ms); }
            else if ai == 21 { app_controller::grid_close_active_group(st); }
            else if ai == 22 { app_controller::grid_move_tab_next_group(st, now_ms); }
            else if ai == 23 { app_controller::open_markdown_preview(st, now_ms); }
            else if ai == 24 { app_controller::open_merge_editor(st, now_ms); }
            else if ai == 25 { app_controller::activate_primary_view(st, kense_workspace::IDE_NAV_TESTING, false); app_controller::run_workspace_tests(st, -1, now_ms); }
            else if ai == 26 { app_controller::activate_primary_view(st, kense_workspace::IDE_NAV_TESTING, false); app_controller::discover_workspace_tests(st); }
            else if ai == 27 { app_controller::prompt_workspace_trust(st, now_ms); }
            else if ai == 28 { let _ = app_controller::replay_workspace_replace(st, now_ms); }
            else if ai == 29 { open_icon_settings(st); }
            else if ai == 30 { let _ = app_controller::export_keyboard_shortcuts(st, now_ms); }
            else if ai == 33 { app_controller::open_quick_pick(st, ide_state::QP_LOG_SOURCE); return kui_ui::div(ui).hidden(); }
            else if ai == 35 { app_controller::open_profiles(st, now_ms); return kui_ui::div(ui).hidden(); }
            else if ai == 36 { let _ = app_controller::peek_call_hierarchy_at_cursor(st, now_ms); }
            else if ai == 37 { let _ = app_controller::peek_type_hierarchy_at_cursor(st, now_ms); }
            else if ai == 34 { app_controller::open_quick_pick(st, ide_state::QP_LOG_LEVEL); return kui_ui::div(ui).hidden(); }
            else if ai == 32 { app_controller::start_linked_names(st, now_ms); }
            else if ai == 31 { app_controller::set_tab_focus_mode(st, ui, !st.tab_focus_mode); }
        } else if ak >= 23 && ak <= 26 {
            if ak == 23 && ai >= 0 && ai < st.profile_list.len {
                app_controller::choose_profile(st, ai);
            } else if ak == 24 {
                app_controller::open_quick_pick(st, if ai == 0 { ide_state::QP_PROFILE_CREATE } else { ide_state::QP_PROFILE_RENAME });
            } else if ak == 25 {
                app_controller::name_profile(st, st.qp_mode == ide_state::QP_PROFILE_RENAME, now_ms);
            } else if ak == 26 {
                let _ = app_controller::confirm_profile_switch(st, now_ms);
            }
            return kui_ui::div(ui).hidden();
        } else if ak == 21 || ak == 22 {
            app_controller::cancel_quick_pick(st);
            if ak == 21 { let _ = app_controller::set_log_level(st, ai as! i32, now_ms); }
            else { app_controller::show_window_log(st, ai == 1, now_ms); }
        } else if ak == 17 {
            let _ = app_controller::run_workspace_task_idx(st, ai as! i32, now_ms);
            st.quick_open_visible = false;
        } else if ak == 2 && ai >= 0 && ai < st.quick_search_hits.len {
            app_controller::open_file_by_rel_path(st, st.quick_search_hits[ai].file[..], st.quick_search_hits[ai].line);
            st.quick_open_visible = false;
        } else if ak == 3 && ai >= 0 && ai < st.outline_symbols.len {
            if app_controller::select_outline_symbol(st, ai) { st.quick_open_visible = false; }
        } else if ak == 4 && ai >= 0 && ai < st.ws_symbols.len {
            var rp: u8[..256] = "";
            rp.append(st.ws_symbols[ai].rel_path[..]);
            app_controller::open_file_by_rel_path(st, rp[..], st.ws_symbols[ai].line + 1);
            st.quick_open_visible = false;
        } else if ak == 5 {
            app_controller::select_open_file(st, ai);
            st.quick_open_visible = false;
        } else if ak == 6 {
            if ai < kense_workspace::IDE_NAV_COUNT { app_controller::activate_primary_view(st, ai as! i32, false); }
            else if ai == 6 { st.ide_bottom_panel = true; st.ide_bottom_tab = app_controller::BOTTOM_TAB_PROBLEMS; }
            else if ai == 7 { st.ide_bottom_panel = true; st.ide_bottom_tab = app_controller::BOTTOM_TAB_OUTPUT; }
            else { st.ide_bottom_panel = true; st.ide_bottom_tab = app_controller::BOTTOM_TAB_TERMINAL; if st.term_sessions.len == 0 { let _ = app_controller::open_new_terminal(st, now_ms); } }
            st.quick_open_visible = false;
        } else if ak == 7 && ai >= 0 && ai < st.term_sessions.len {
            st.active_term_idx = ai; st.ide_bottom_panel = true; st.ide_bottom_tab = app_controller::BOTTOM_TAB_TERMINAL;
            st.active_input = app_controller::INPUT_TERMINAL; st.quick_open_visible = false;
        } else if ak == 10 {
            // Customize Layout actions (keep picker open for live toggles except Reset!)
            if ai == 0 { app_controller::activate_primary_view(st, st.ide_nav, true); }
            else if ai == 2 {
                st.ide_bottom_panel = !st.ide_bottom_panel;
                if st.ide_bottom_panel && st.ide_bottom_tab == app_controller::BOTTOM_TAB_TERMINAL && st.term_sessions.len == 0 {
                    let _ = app_controller::open_new_terminal(st, now_ms);
                }
            }
            else if ai == 3 {
                st.status_bar_visible = !st.status_bar_visible;
                st.status_picker = 0;
                st.workspace_dirty = true;
            }
            else if ai == 4 { app_controller::move_primary_sidebar(st, false); }
            else if ai == 5 { st.panel_align = ide_state::next_panel_align(st.panel_align); st.workspace_dirty = true; }
            else if ai == 6 { st.layout_density = if st.layout_density == ide_state::DENSITY_COMPACT { ide_state::DENSITY_COMFORTABLE } else { ide_state::DENSITY_COMPACT }; st.workspace_dirty = true; }
            else if ai == 7 { st.sidebar_hover_peek = !st.sidebar_hover_peek; st.prefs_dirty = true; }
            else if ai == 8 {
                st.ide_sidebar = true; st.ide_sidebar_w = 256; st.ide_bottom_panel = false; st.ide_bottom_h = 210; st.ide_bottom_maximized = false;
                app_controller::move_primary_sidebar(st, true); st.ide_right_w = 348; st.status_bar_visible = true;
                st.layout_density = ide_state::DENSITY_COMFORTABLE; st.panel_align = ide_state::PANEL_ALIGN_CENTER;
                st.quick_open_visible = false;
            }
        } else if ak == 19 {
            if starts_with(q_raw, "save ") && q_raw.len > 5 {
                let nm = trim(q_raw[5..q_raw.len]);
                if app_controller::create_named_layout(st, nm) {
                    app_controller::show_toast(st, kense_theme::tr(zh, "Named layout saved", "具名布局已保存"), now_ms);
                    st.quick_open_visible = false;
                }
            }
        } else if ak == 20 && ai >= 0 && ai < st.named_layouts.len {
            let nm = st.named_layouts[ai].name[..];
            if app_controller::apply_named_layout(st, nm) {
                app_controller::show_toast(st, kense_theme::tr(zh, "Named layout applied", "已应用具名布局"), now_ms);
                st.quick_open_visible = false;
            }
        } else if ak == 11 {
            st.sb_encoding = ide_state::clamp_encoding_id(ai as! i32);
            st.quick_open_visible = false;
            app_controller::show_toast(st, ide_state::encoding_label(st.sb_encoding), now_ms);
        } else if ak == 12 {
            st.editor_tab_size = ai;
            st.prefs_dirty = true;
            st.quick_open_visible = false;
        } else if ak == 13 {
            let _ = app_controller::set_focused_eol(st, ai == 1);
            st.active_input = app_controller::INPUT_EDITOR;
            st.quick_open_visible = false;
        } else if ak == 14 {
            let _ = app_controller::set_focused_language(st, ai as! i32, ai == -1);
            st.active_input = app_controller::INPUT_EDITOR;
            st.quick_open_visible = false;
        } else if ak == 15 && ai >= 0 && ai < st.git_branches.len {
            var target: u8[..64] = ""; target.append(st.git_branches[ai][..]);
            app_controller::checkout_branch(st, target[..], false, now_ms);
            st.quick_open_visible = false;
        } else if ak == 16 && q_raw.len > 0 {
            var nb: u8[..64] = "";
            let n = if q_raw.len > 64 { 64 } else { q_raw.len }; nb.append(q_raw[0..n]);
            app_controller::checkout_branch(st, nb[..], true, now_ms);
            st.quick_open_visible = false;
        }
        if !st.quick_open_visible { return hidden_quick_open(ui, st); }
    }

    // Return and Space activate the focused KUI control. Move focus from the
    // launcher into the picker so confirming a location cannot reopen it.
    if st.quick_open_visible && st.active_input == app_controller::INPUT_QUICK_SEARCH && !ui.is_focused(eid_input) {
        ui.set_focus(eid_input);
    }
    var results = kui_ui::div(ui).id_u64(eid_surf).w_full().max_h(348.0).overflow_y_scroll().relative().flex_col().gap(1.0);
    if is_line {
        var lmsg: u8[>..] = [];
        lmsg.append(kense_theme::tr(zh, "Go to Line (live preview). Enter a line between 1 and ", "跳转至行（支持实时预览）。输入行号 1 - "));
        let count = app_controller::active_editor_buf_mut(st).lines.len;
        format(lmsg, if count > 0 { count } else { 1 });
        results = results.child(
            kui_ui::div(ui).w_full().py_pad(10.0).px_pad(10.0)
                .child(kui_ui::text_el(ui, lmsg[..]).text_size(12.5).text_color(p.ink_muted))
        );
    } else if qrows.len == 0 {
        let empty_hint = if waiting_for_files {
            kense_theme::tr(zh, "Finding files…", "正在查找文件…")
        } else if q_raw.len > 0 && st.picker_query[..] == q_raw && st.picker_status != k_tools::SEARCH_OK {
            kense_theme::tr(zh, "Some folders could not be searched", "部分目录未能完成检索")
        } else if is_grep {
            kense_theme::tr(zh, "Type ?keyword to search workspace via ripgrep", "输入 ?关键词 全局搜索工作区")
        } else {
            kense_theme::tr(zh, "No matching results", "无匹配结果")
        };
        results = results.child(
            kui_ui::div(ui).w_full().py_pad(12.0).flex_row().justify_center()
                .child(kui_ui::text_el(ui, empty_hint).text_size(12.5).text_color(p.ink_muted))
        );
    } else {
        for ri in qrows.len {
            let qr = qrows[ri];
            let rid = kui_ui::eid_index(eid_row_base, ri);
            let is_sel = ri == st.palette_sel;
            let row_bg = if is_sel { p.action_blue } else { kgpui::transparent_black() };
            let title_col = if is_sel { p.white } else { p.ink };
            let det_col = if is_sel { p.white.with_alpha(0.82) } else { p.ink_faint };
            let ico_col = if is_sel { p.white } else { p.ink_muted };
            let ico_el = if qr.icon_kind == 0 {
                var rooted: u8[>..] = [];
                let path = if qr.action_kind == 18 && qr.arg_idx >= 0 && qr.arg_idx < st.picker_hits.len {
                    // Search results are workspace-relative. Include the
                    // workspace directory for parent-qualified root files.
                    rooted.append(st.folder_path[..]);
                    rooted.push('/');
                    rooted.append(st.picker_hits[qr.arg_idx].file[..]);
                    rooted[..]
                } else if qr.action_kind == 0 && qr.arg_idx >= 0 && qr.arg_idx < st.tree_entries.len {
                    icon_path::entry(st.tree_entries[qr.arg_idx])
                } else if qr.action_kind == 5 {
                    ide_editor::tab_icon_path(st, qr.arg_idx, qr.title[..])
                } else { qr.title[..] };
                kense_theme::render_file_icon(ui, path, 13.5, p, title_col)
            } else if qr.icon_kind == 6 {
                kui::pro_icon(ui, kui::ProIcon.GitBranch, 13.0, if is_sel { p.white } else { p.brand_blue })
            } else if qr.icon_kind == 5 {
                if qr.arg_idx == 0 { kense_theme::ide_panel_toggle_icon(ui, 0, 13.5, ico_col, qr.checked) }
                else if qr.arg_idx == 1 { kense_theme::ide_panel_toggle_icon(ui, 2, 13.5, ico_col, qr.checked) }
                else if qr.arg_idx == 2 { kense_theme::ide_panel_toggle_icon(ui, 1, 13.5, ico_col, qr.checked) }
                else if qr.arg_idx == 8 { kui::pro_icon(ui, kui::ProIcon.Refresh, 12.5, ico_col) }
                else { customize_layout_icon(ui, 13.0, ico_col) }
            } else if qr.icon_kind == 7 {
                if qr.checked { kui::pro_icon(ui, kui::ProIcon.Check, 12.5, if is_sel { p.white } else { p.brand_blue }) }
                else { kui_ui::div(ui).w(12.5) }
            } else if qr.icon_kind == 4 {
                kui::pro_icon(ui, kui::ProIcon.Terminal, 13.0, if is_sel { p.white } else { p.brand_blue })
            } else if qr.icon_kind == 2 {
                kui::pro_icon(ui, kui::ProIcon.Code, 13.0, if is_sel { p.white } else { p.brand_blue })
            } else {
                kui::pro_icon(ui, kui::ProIcon.Terminal, 12.5, if is_sel { p.white } else { p.brand_blue })
            };
            var right_el = kui_ui::div(ui).flex_row().items_center().gap(6.0).flex_none();
            if qr.detail.len > 0 {
                right_el = right_el.child(kui_ui::text_el(ui, qr.detail[..]).text_size(11.0).text_color(det_col).truncate());
            }
            if qr.kbd.len > 0 {
                right_el = right_el.child(kense_theme::kbd_caps_mac(ui, qr.kbd[..]));
            }
            if qr.icon_kind == 5 && qr.checked {
                right_el = right_el.child(kui::pro_icon(ui, kui::ProIcon.Check, 12.0, if is_sel { p.white } else { p.brand_blue }));
            }
            let row = kui_ui::div(ui).id_u64(rid).w_full().h(28.0).px_pad(10.0).rounded(6.0).cursor_pointer()
                .bg(row_bg).hover_bg(if is_sel { p.action_blue } else { p.bg_hover })
                .flex_row().items_center().justify_between().gap(10.0)
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(8.0).flex_1().overflow_hidden()
                        .child(ico_el)
                        .child(kui_ui::text_el(ui, qr.title[..]).text_size(12.5).font_medium().text_color(title_col).truncate())
                )
                .child(right_el);
            results = results.child(row);
        }
    }

    let placeholder = if st.qp_mode == ide_state::QP_OPEN_PATH {
        kense_theme::tr(zh, "Enter a workspace path or press Enter to open the root", "输入相对路径，或按回车打开工作区根目录")
    } else if st.qp_mode == ide_state::QP_SAVE_PATH {
        kense_theme::tr(zh, "Enter a new file name or relative path", "输入新文件名或相对路径")
    } else if st.qp_mode == ide_state::QP_PROFILES {
        kense_theme::tr(zh, "Select a profile or create one...", "选择或新建配置档案…")
    } else if st.qp_mode == ide_state::QP_PROFILE_CREATE || st.qp_mode == ide_state::QP_PROFILE_RENAME {
        kense_theme::tr(zh, "Enter a profile name...", "输入配置档案名称…")
    } else if st.qp_mode == ide_state::QP_PROFILE_SWITCH {
        kense_theme::tr(zh, "Enter to reload, Escape to cancel", "回车重新加载，Esc 取消")
    } else if st.qp_mode == ide_state::QP_LOG_LEVEL {
        kense_theme::tr(zh, "Select Log Level...", "选择日志级别…")
    } else if st.qp_mode == ide_state::QP_LOG_SOURCE {
        kense_theme::tr(zh, "Select Log...", "选择日志…")
    } else if st.qp_mode == ide_state::QP_CUSTOMIZE_LAYOUT {
        kense_theme::tr(zh, "Customize Layout — toggle visibility, position & density...", "自定义布局 — 切换面板可见性、位置与密度...")
    } else if st.qp_mode == ide_state::QP_ENCODING {
        kense_theme::tr(zh, "Select File Encoding (Reopen / Save)...", "选择文件编码（重新打开 / 保存）...")
    } else if st.qp_mode == ide_state::QP_INDENT {
        kense_theme::tr(zh, "Select Indentation (Spaces)...", "选择缩进宽度（空格数）...")
    } else if st.qp_mode == ide_state::QP_EOL {
        kense_theme::tr(zh, "Select End of Line Sequence...", "选择行尾序列 (LF / CRLF)...")
    } else if st.qp_mode == ide_state::QP_LANGUAGE {
        kense_theme::tr(zh, "Select Language Mode...", "选择语言模式...")
    } else if st.qp_mode == ide_state::QP_BRANCH {
        kense_theme::tr(zh, "Select a branch to checkout or type a new name...", "选择要切换的分支，或输入新分支名...")
    } else {
        kense_theme::tr(zh, "Search files by name (> commands, # symbols, @ outline, : line, view, term)", "按名称搜索文件（> 命令、# 工作区符号、@ 大纲、: 行号、view、term）")
    };

    let caret_on = kense_motion::caret_visible(now_ms);

    // Rust KStudio exact top-anchored QuickPick geometry: top=8px, width=632px, r=10px!
    let dy: f32 = 8.0 * (1.0 - alpha);
    kui_ui::div(ui)
        .overlay().absolute().inset_0().z_index(95)
        .child(kui_ui::div(ui).id_u64(eid_bg).absolute().inset_0())
        .child(
            kui_ui::div(ui).absolute().top(8.0 - dy).left(0.0).right(0.0)
                .opacity(alpha).flex_row().justify_center()
                .child(
                    kui_ui::div(ui).w(632.0).p(8.0).rounded(10.0)
                        .bg(p.bg_card).border_1().border_color(p.border_strong).shadow_lg()
                        .flex_col().gap(6.0)
                        .child(
                            kui_ui::div(ui).id_u64(eid_input).w_full().h(32.0).px_pad(10.0).rounded(6.0)
                                .bg(p.bg_composer_in).border_1().border_color(p.brand_blue.with_alpha(0.75))
                                .flex_row().items_center().justify_between()
                                .child(
                                    kui_ui::div(ui).flex_row().items_center().gap(8.0).flex_1().overflow_hidden()
                                        .child(kui::pro_icon(ui, kui::ProIcon.Search, 13.5, p.ink_muted))
                                        .child(
                                            kense_theme::field_content(ui, st.quick_search[..], placeholder, st.active_input == app_controller::INPUT_QUICK_SEARCH && caret_on, 12.5, p.ink, p.ink_muted)
                                        )
                                )
                                .child(
                                    kui_ui::div(ui).id_u64(eid_close).size(20.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                                        .flex_row().items_center().justify_center()
                                        .child(kui::pro_icon(ui, kui::ProIcon.Close, 12.0, p.ink_muted))
                                )
                        )
                        .child(results)
                )
        )
}

fn render_trust_banner(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64, tab_index: i32) -> kui_ui::El {
    let manage = kui_ui::eid_hash("kstudio-banner-trust");
    let dismiss = kui_ui::eid_hash("kstudio-banner-dismiss");
    if ui.was_clicked(dismiss) { app_controller::activate_trust_banner(st, true, now_ms); }
    else if ui.was_clicked(manage) { app_controller::activate_trust_banner(st, false, now_ms); }
    st.last_banner_root.clear();
    if !app_controller::trust_banner_visible(st) { return kui_ui::div(ui).hidden(); }
    st.last_banner_root.append(st.folder_path[..]);
    let p = kense_theme::palette();
    let label = kense_theme::tr(st.zh, "Restricted Mode limits tasks and extensions.", "受限模式已限制任务和扩展。");
    let action = kense_theme::tr(st.zh, "Manage Trust…", "管理信任…");
    let close = kense_theme::tr(st.zh, "Dismiss for this workspace", "不再对此工作区显示");
    kense_motion::register_warm_tooltip(ui, dismiss, close);
    return kui_ui::div(ui).id_u64(kui_ui::eid_hash("kstudio-trust-banner")).w_full().h(app_controller::TRUST_BANNER_HEIGHT).flex_none()
        .role(kgpui::Role.Group).aria_label(label).bg(p.bg_panel).px_pad(12.0).flex_row().items_center().gap(8.0)
        .child(kui::pro_icon(ui, kui::ProIcon.Lock, 13.0, p.ink_secondary))
        .child(kui_ui::div(ui).flex_1().overflow_hidden().child(kui_ui::text_el(ui, label).text_size(12.0).text_color(p.ink)))
        .child(kui_ui::div(ui).id_u64(manage).role(kgpui::Role.Button).aria_label(action).tab_index(tab_index).focus_ring(p.brand_blue)
            .h(24.0).px_pad(6.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_none().flex_row().items_center()
            .child(kui_ui::text_el(ui, action).text_size(12.0).text_color(p.brand_blue)))
        .child(kui_ui::div(ui).id_u64(dismiss).role(kgpui::Role.Button).aria_label(close).tab_index(tab_index).focus_ring(p.brand_blue)
            .size(22.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).flex_none().flex_row().items_center().justify_center()
            .child(kui::pro_icon(ui, kui::ProIcon.Close, 12.0, p.ink_secondary)));
}

fn render_ide(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64) -> kui_ui::El {
    defer { if installed_icons::pending() { ui.request_animation_frame(); } };
    if app_controller::update_file_icon_preview(st, now_ms) { ui.request_animation_frame(); }
    if st.file_icon_preview {
        kense_theme::select_file_icons(st.file_icon_preview_id.len > 0, st.file_icon_preview_id[..]);
    } else {
        kense_theme::select_file_icons(st.file_icons_enabled, st.file_icon_theme_id[..]);
    }
    let p = kense_theme::palette();
    // Keep the legacy secondary-surface value disabled so old workspace state
    // cannot reopen a surface removed from the pure-K IDE.
    st.ide_right_panel = kense_workspace::close_removed_secondary_panel(st.ide_right_panel);

    let tab_index: i32 = if st.tab_focus_mode && !app_controller::has_blocking_overlay(st) { 0 } else { -1 };
    let trust_banner = render_trust_banner(ui, st, now_ms, tab_index);
    let eid_search_bar = kui_ui::eid_hash("kense-ide-search-bar");
    let eid_nav_back   = kui_ui::eid_hash("kense-ide-nav-back");
    let eid_nav_fwd    = kui_ui::eid_hash("kense-ide-nav-fwd");
    let eid_cust_lay   = kui_ui::eid_hash("kense-ide-cust-layout");
    let eid_toggle_sb  = kui_ui::eid_hash("kense-ide-sb-toggle");
    let eid_toggle_bot = kui_ui::eid_hash("kense-ide-toggle-bot");
    let eid_act_surf   = kui_ui::eid_hash("kense-ide-act-surf");
    let eid_act_base   = kui_ui::eid_hash("kense-ide-act");
    let eid_manage     = kui_ui::eid_hash("kense-ide-manage");
    let eid_st_bar     = kui_ui::eid_hash("kense-ide-st-bar");
    let eid_st_git     = kui_ui::eid_hash("kense-ide-st-git");
    let eid_st_sync    = kui_ui::eid_hash("kense-ide-st-sync");
    let eid_st_prob    = kui_ui::eid_hash("kense-ide-st-prob");
    let eid_st_run     = kui_ui::eid_hash("kense-ide-st-run");
    let eid_st_k       = kui_ui::eid_hash("kense-ide-st-k");
    let eid_st_pos     = kui_ui::eid_hash("kense-ide-st-pos");
    let eid_st_tab     = kui_ui::eid_hash("kense-ide-st-tab");
    let eid_st_enc     = kui_ui::eid_hash("kense-ide-st-enc");
    let eid_st_bell    = kui_ui::eid_hash("kense-ide-st-bell");

    if ui.was_clicked(eid_cust_lay) {
        if st.quick_open_visible && st.qp_mode == ide_state::QP_CUSTOMIZE_LAYOUT {
            app_controller::cancel_quick_pick(st);
        } else {
            app_controller::open_quick_pick(st, ide_state::QP_CUSTOMIZE_LAYOUT, "");
        }
    }
    if ui.was_clicked(eid_toggle_sb) {
        app_controller::activate_primary_view(st, st.ide_nav, true);
        st.sidebar_peek = false;
        st.sidebar_peek_leave_ms = 0;
    }
    if ui.was_clicked(eid_toggle_bot) {
        st.ide_bottom_panel = !st.ide_bottom_panel;
        if st.ide_bottom_panel && st.ide_bottom_tab == app_controller::BOTTOM_TAB_TERMINAL && st.term_sessions.len == 0 {
            let _ = app_controller::open_new_terminal(st, now_ms);
        }
    }
    if ui.was_clicked(eid_search_bar) {
        if st.quick_open_visible && st.qp_mode == ide_state::QP_FILES {
            st.quick_open_visible = false;
        } else {
            app_controller::open_quick_pick(st, ide_state::QP_FILES, "");
        }
    }
    if ui.was_clicked(eid_manage) {
        st.manage_choice = 0;
        st.manage_menu_open = !st.manage_menu_open;
        st.update_popover_open = false;
        st.notif_open = false;
        app_controller::close_context_menu(st);
    }
    if ui.was_clicked(eid_nav_back) { app_controller::nav_go_back(st); }
    if ui.was_clicked(eid_nav_fwd)  { app_controller::nav_go_forward(st); }
    if ui.was_clicked(eid_st_git) {
        if st.git_is_repo {
            app_controller::refresh_git_status(st);
            app_controller::open_quick_pick(st, ide_state::QP_BRANCH, "");
        } else {
            app_controller::activate_primary_view(st, kense_workspace::IDE_NAV_SCM, false);
        }
    }
    if ui.was_clicked(eid_st_sync) {
        app_controller::request_git_action(st, async_worker::GIT_ACT_FETCH, "", "", now_ms);
    }
    if ui.was_clicked(eid_st_prob) {
        if st.ide_bottom_panel && st.ide_bottom_tab == app_controller::BOTTOM_TAB_PROBLEMS {
            st.ide_bottom_panel = false;
        } else {
            st.ide_bottom_panel = true;
            st.ide_bottom_tab = app_controller::BOTTOM_TAB_PROBLEMS;
        }
    }
    if ui.was_clicked(eid_st_run) {
        st.debug_toolbar_active = true;
        let tool_k = if st.debug_config_idx == 1 { k_tools::KTOOL_VERIFY }
                     else if st.debug_config_idx == 2 { k_tools::KTOOL_RUN }
                     else { k_tools::KTOOL_CHECK };
        app_controller::trigger_k_tool(st, tool_k, now_ms);
    }
    if ui.was_clicked(eid_st_k) {
        let kb = ui.bounds_of(eid_st_k);
        app_controller::open_context_menu(st, ide_state::CTX_RUN_SPLIT, if kb.size.width > 1.0 { kb.origin.x } else { 140.0 }, st.win_lh - 190.0, -1, now_ms);
    }
    if ui.was_clicked(eid_st_pos) && app_controller::focused_file(st) >= 0 {
        app_controller::open_quick_pick(st, ide_state::QP_FILES, ":");
    }
    if ui.was_clicked(eid_st_tab) {
        app_controller::open_quick_pick(st, ide_state::QP_INDENT, "");
    }
    if ui.was_clicked(eid_st_enc) {
        app_controller::open_quick_pick(st, ide_state::QP_ENCODING, "");
    }
    if ui.was_clicked(eid_st_bell) {
        st.notif_open = !st.notif_open;
        st.status_picker = 0;
    }

    // Right-click detection for ActivityBar and StatusBar context menus
    for ev in ui.events {
        match ev.kind {
            MouseDown => {
                if ev.button == 3 {
                    let ab = ui.bounds_of(eid_act_surf);
                    let sb = ui.bounds_of(eid_st_bar);
                    if ab.size.width > 1.0 && ev.x >= ab.origin.x && ev.x <= ab.origin.x + ab.size.width && ev.y >= ab.origin.y && ev.y <= ab.origin.y + ab.size.height {
                        app_controller::open_context_menu(st, ide_state::CTX_ACTIVITY_BAR, ev.x, ev.y, -1, now_ms);
                    } else if sb.size.height > 1.0 && ev.y >= sb.origin.y {
                        app_controller::open_context_menu(st, ide_state::CTX_STATUS_BAR, ev.x, ev.y - 210.0, -1, now_ms);
                    }
                }
            },
            _ => {},
        }
    }

    // Rust-compatible ActivityBar views + warm tooltips
    let testing_visible = ide_state::testing_activity_visible(st.folder_open, st.test_items.len > 0,
        st.ide_nav == kense_workspace::IDE_NAV_TESTING);
    for i in 0..kense_workspace::IDE_NAV_COUNT {
        if i == kense_workspace::IDE_NAV_TESTING && !testing_visible { continue; }
        let aid = kui_ui::eid_index(eid_act_base, i);
        let tip = if i == 0 { kense_theme::tr(st.zh, "Explorer (Shift+Cmd+E)", "资源管理器 (Shift+Cmd+E)") }
                  else if i == 1 { kense_theme::tr(st.zh, "Search (Shift+Cmd+F)", "搜索 (Shift+Cmd+F)") }
                  else if i == 2 { kense_theme::tr(st.zh, "Source Control (Ctrl+Shift+G)", "源代码管理 (Ctrl+Shift+G)") }
                  else if i == 3 { kense_theme::tr(st.zh, "Run and Debug (Shift+Cmd+D)", "运行和调试 (Shift+Cmd+D)") }
                  else if i == 4 { kense_theme::tr(st.zh, "Extensions (Shift+Cmd+X)", "扩展 (Shift+Cmd+X)") }
                  else { kense_theme::tr(st.zh, "Testing", "测试") };
        kense_motion::register_warm_tooltip(ui, aid, tip, 1);
        if ui.was_clicked(aid) {
            st.manage_menu_open = false;
            app_controller::close_context_menu(st);
            app_controller::activate_primary_view(st, i, true);
        } else if !st.ide_sidebar && st.sidebar_peek && ui.is_hovered(aid) {
            st.preview_nav = i;
        }
    }
    kense_motion::register_warm_tooltip(ui, eid_manage, kense_theme::tr(st.zh, "Manage", "管理"), 1);
    kense_motion::register_warm_tooltip(ui, eid_cust_lay, kense_theme::tr(st.zh, "Customize Layout...", "自定义布局..."), 0);
    kense_motion::register_warm_tooltip(ui, eid_toggle_sb, str(kense_theme::tr(st.zh, "Toggle Primary Side Bar", "切换主侧栏"), "  ", app_controller::primary_shortcut(st, ide_state::KCMD_TOGGLE_SIDEBAR)), 0);
    kense_motion::register_warm_tooltip(ui, eid_toggle_bot, str(kense_theme::tr(st.zh, "Toggle Panel", "切换面板"), "  ", app_controller::primary_shortcut(st, ide_state::KCMD_TOGGLE_PANEL)), 0);

    // 1. Top Frameless IDE Title Bar (35px, aligned with Rust KStudio Dark Modern)
    let compact = st.layout_density == ide_state::DENSITY_COMPACT;
    let shell_gap = ide_state::workbench_inset_px(compact) as! f32;
    let card_r: f32 = if compact { 0.0 } else { 8.0 };
    let center_label = if st.folder_open {
        st.folder_name[..]
    } else if st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len {
        st.open_files[st.active_file_idx].name[..]
    } else {
        kense_theme::tr(st.zh, "Search", "搜索")
    };

    let dark_modern = p.is_dark && !kense_theme::has_custom_theme();
    let search_width = ide_state::command_center_width_px(max(0.0, min(65535.0, st.win_lw)) as! i32);
    let search_bg = if dark_modern { kui_ui::rgb(0xFFFFFF).with_alpha(13.0 / 255.0) } else { p.bg_card };
    let search_border = if dark_modern { kui_ui::rgb(0xCCCCCC).with_alpha(0.2) } else { p.border_strong };
    let search_bar = kui_ui::div(ui)
        .id_u64(eid_search_bar).role(kgpui::Role.Button).aria_label(kense_theme::tr(st.zh, "Search", "搜索"))
        .tab_index(tab_index).focus_ring(p.brand_blue).w(search_width).h(24.0).flex_none()
        .px_pad(8.0).rounded(6.0).cursor_pointer().relative().top(1.0)
        .bg(search_bg).hover_bg(p.bg_composer_in).active_bg(p.bg_active)
        .border_1().border_color(search_border).flex_row().items_center().justify_start()
        .child(kui_ui::text_el(ui, center_label).text_size(12.0).text_color(p.ink_secondary).truncate().relative().left(-0.09).top(0.5));

    let nav_disabled_color = if dark_modern { kui_ui::rgb(0xCCCCCC).with_alpha(128.0 / 255.0) } else { p.ink_faint };
    var topbar = kui_ui::div(ui)
        .w_full().h(35.0).flex_none().bg(if compact { p.bg_chrome } else { p.bg_shell })
        .px_pad(10.0).flex_row().items_center().justify_between()
        // Keep the left toggle separate from the centered history and search controls.
        .child(
            kui_ui::div(ui).flex_1().min_w(0.0).flex_row().items_center()
                .child(kui_ui::div(ui).w(70.0).h(14.0).flex_none())
                .child(
                    kui_ui::div(ui).id_u64(eid_toggle_sb).role(kgpui::Role.Button).aria_label(kense_theme::tr(st.zh, "Toggle Primary Side Bar", "切换主侧栏")).tab_index(tab_index).focus_ring(p.brand_blue).size(28.0).rounded(6.0).cursor_pointer()
                        .hover_bg(p.bg_hover).active_bg(p.bg_active).flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.SidebarLeft, 15.0, if st.ide_sidebar { p.ink } else { p.ink_muted }))
                )
        )
        .child(
            kui_ui::div(ui).w(52.0).mr(8.0).flex_none().flex_row().items_center().relative().top(1.0)
                .child(
                    kui_ui::div(ui).id_u64(eid_nav_back).role(kgpui::Role.Button).aria_label(kense_theme::tr(st.zh, "Go Back", "后退")).tab_index(tab_index).focus_ring(p.brand_blue).size(26.0).flex_none().rounded(6.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active)
                        .flex_row().items_center().justify_center()
                        .child(codicon::icon_el(ui, codicon::Codicon.ArrowLeft, 16.0, if app_controller::nav_can_back(st) { p.ink } else { nav_disabled_color }))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_nav_fwd).role(kgpui::Role.Button).aria_label(kense_theme::tr(st.zh, "Go Forward", "前进")).tab_index(tab_index).focus_ring(p.brand_blue).size(26.0).flex_none().rounded(6.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active)
                        .flex_row().items_center().justify_center()
                        .child(codicon::icon_el(ui, codicon::Codicon.ArrowRight, 16.0, if app_controller::nav_can_forward(st) { p.ink } else { nav_disabled_color }))
                )
        )
        .child(search_bar)
        // Keep the two available actions adjacent, clear of the draggable gap.
        .child(
            kui_ui::div(ui).flex_1().min_w(0.0).mr(8.0).flex_row().gap(2.0).items_center().justify_end().relative().top(1.0)
                .child(
                    kui_ui::div(ui).id_u64(eid_cust_lay).role(kgpui::Role.Button).aria_label(kense_theme::tr(st.zh, "Customize Layout", "自定义布局")).tab_index(tab_index).focus_ring(p.brand_blue).size(28.0).flex_none().rounded(6.0).cursor_pointer()
                        .hover_bg(p.bg_hover).active_bg(p.bg_active).flex_row().items_center().justify_center()
                        .child(codicon::icon_el(ui, codicon::Codicon.Layout, 16.0, p.ink))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_toggle_bot).role(kgpui::Role.Button).aria_label(kense_theme::tr(st.zh, "Toggle Panel", "切换面板")).tab_index(tab_index).focus_ring(p.brand_blue).size(28.0).flex_none().rounded(6.0).cursor_pointer()
                        .hover_bg(p.bg_hover).active_bg(p.bg_active).flex_row().items_center().justify_center()
                        .child(codicon::icon_el(ui, if st.ide_bottom_panel { codicon::Codicon.LayoutPanel } else { codicon::Codicon.LayoutPanelOff }, 16.0, p.ink))
                )
        );
    if compact { topbar = topbar.border_b_1().border_color(p.border); }

    // 2. Left ActivityBar (48px Floating Card) with KUI `pro_pill_indicator` stretch-glide active pill!
    var dirty_cnt: i64 = 0;
    for fi in st.open_files.len {
        if st.open_files[fi].dirty { dirty_cnt += 1; }
    }
    var dirty_badge: u8[..8] = "";
    if dirty_cnt > 0 { format(dirty_badge, dirty_cnt); }

    var scm_badge: u8[..8] = "";
    if st.git_changes.len > 0 { format(scm_badge, st.git_changes.len); }

    let dbg_badge: const u8[:] = if st.k_tool_running { "1" } else { "" };
    let upd_badge: const u8[:] = if st.update_state == release_info::UPD_AVAILABLE || st.update_state == release_info::UPD_READY_RESTART { "1" } else { "" };
    let rail_ink = if dark_modern { kui_ui::rgb(0x868686) } else { p.ink_muted };
    let shell_border = if dark_modern { kui_ui::rgb(0x252526) } else { p.border };
    let act0 = ide_state::activity_selected(st.ide_sidebar, st.ide_nav, kense_workspace::IDE_NAV_EXPLORER);
    let act1 = ide_state::activity_selected(st.ide_sidebar, st.ide_nav, kense_workspace::IDE_NAV_SEARCH);
    let act2 = ide_state::activity_selected(st.ide_sidebar, st.ide_nav, kense_workspace::IDE_NAV_SCM);
    let act3 = ide_state::activity_selected(st.ide_sidebar, st.ide_nav, kense_workspace::IDE_NAV_DEBUG);
    let act4 = ide_state::activity_selected(st.ide_sidebar, st.ide_nav, kense_workspace::IDE_NAV_EXTENSIONS);
    let act5 = ide_state::activity_selected(st.ide_sidebar, st.ide_nav, kense_workspace::IDE_NAV_TESTING);
    var test_fail_cnt: i64 = 0;
    for ti in st.test_items.len {
        if st.test_items[ti].status == testing_state::TEST_FAILED { test_fail_cnt += 1; }
    }
    var test_badge: u8[..8] = "";
    if test_fail_cnt > 0 { format(test_badge, test_fail_cnt); }
    let act_sel_eid: u64 = if st.ide_sidebar && st.ide_nav >= 0 && st.ide_nav < kense_workspace::IDE_NAV_COUNT {
        kui_ui::eid_index(eid_act_base, st.ide_nav)
    } else { 0 };

    // Rust activity bar (workbench.rs:1735): 44px rail, 36px action boxes starting at y=39 logical
    // (24px codicon boxes at y=45,89,133,177,221 logical = physical 90,178,266,354,442), Manage icon at y=702 logical.
    // At high zoom keep the theme and settings buttons pinned. Tighten the
    // upper gaps first and scroll just the activity list if space runs out.
    let activities = if testing_visible { 6.0 } else { 5.0 };
    let rail_room = st.win_lh - app_controller::workbench_content_top(st) -
        kense_workspace::status_bar_height(st.status_bar_visible) - shell_gap - 14.0 - 78.0;
    let activity_gap = min(8.0, max(0.0, (rail_room - activities * 36.0) / (activities - 1.0)));
    var act_top_col = kui_ui::div(ui).id_u64(eid_act_surf).relative().top(-3.0).flex_col().items_center().gap(activity_gap);
    if rail_room < activities * 36.0 { act_top_col = act_top_col.flex_1().overflow_y_scroll(); }
    if act_sel_eid != 0 {
        act_top_col = act_top_col.child(
            kui::pro_pill_indicator(ui, eid_act_surf, act_sel_eid, 8.0, p.bg_active, p.border_strong.with_alpha(0.45), false)
        );
    }
    act_top_col = act_top_col
        .child(act_btn_wrap(ui, p, tab_index, kui_ui::eid_index(eid_act_base, 0), act0,
            codicon::icon_el(ui, codicon::Codicon.Files, 24.0, if act0 { p.ink } else { rail_ink }),
            dirty_badge[..]))
        .child(act_btn_wrap(ui, p, tab_index, kui_ui::eid_index(eid_act_base, 1), act1,
            codicon::icon_el(ui, codicon::Codicon.SearchLarge, 24.0, if act1 { p.ink } else { rail_ink })))
        .child(act_btn_wrap(ui, p, tab_index, kui_ui::eid_index(eid_act_base, 2), act2,
            codicon::icon_el(ui, codicon::Codicon.SourceControl, 24.0, if act2 { p.ink } else { rail_ink }),
            scm_badge[..]))
        .child(act_btn_wrap(ui, p, tab_index, kui_ui::eid_index(eid_act_base, 3), act3,
            codicon::icon_el(ui, codicon::Codicon.DebugAlt, 24.0, if act3 { p.ink } else { rail_ink }),
            dbg_badge))
        .child(act_btn_wrap(ui, p, tab_index, kui_ui::eid_index(eid_act_base, 4), act4,
            codicon::icon_el(ui, codicon::Codicon.Extensions, 24.0, if act4 { p.ink } else { rail_ink })));
    if testing_visible {
        act_top_col = act_top_col.child(
            act_btn_wrap(ui, p, tab_index, kui_ui::eid_index(eid_act_base, 5), act5,
                kense_theme::ide_testing_icon(ui, 28.0, if act5 { p.ink } else { p.ink_muted }, act5),
                test_badge[..])
        );
    }

    var act_rail = kui_ui::div(ui)
        .w(44.0).ml(if st.sidebar_on_right { 4.0 } else { 2.0 }).mr(if st.sidebar_on_right { 2.0 } else { 4.0 }).h_full().flex_none().rounded(8.0).bg(p.bg_rail).border_1().border_color(shell_border)
        .py_pad(6.0).flex_col().items_center().justify_between()
        .child(act_top_col)
        .child(
            kui_ui::div(ui).flex_col().flex_none().items_center().gap(6.0)
                .child(act_btn_wrap(ui, p, tab_index, kui_ui::eid_hash(kense_theme::THEME_BTN_ID), false,
                    kense_theme::rail_theme_icon(ui, st, rail_ink)))
                .child(act_btn_wrap(ui, p, tab_index, eid_manage, st.manage_menu_open || st.settings_mode != ide_state::SETTINGS_CLOSED,
                    codicon::icon_el(ui, codicon::Codicon.SettingsGear, 24.0,
                        if st.manage_menu_open || st.settings_mode != ide_state::SETTINGS_CLOSED { p.ink } else { rail_ink }),
                    upd_badge).top(3.0))
        );
    if compact { act_rail = act_rail.border_color(p.border); }

    // 3. Primary Side Bar (5 real views, floating r=8px card + animated docked & Hover-Peek drawer)
    // A dock toggle changes editor geometry once. Only hover peek animates.
    let sb_full_w: f32 = st.ide_sidebar_w;
    let sb_vis_w: f32 = if st.ide_sidebar { sb_full_w } else { 0.0 };
    let peek_prog = kense_motion::sample_ide_peek(!st.ide_sidebar && st.sidebar_peek);
    let peek_vis_w: f32 = sb_full_w * peek_prog;
    let sb_hot = st.resize_hover == app_controller::RESIZE_IDE_SIDEBAR ||
                 st.resize_target == app_controller::RESIZE_IDE_SIDEBAR;

    let sidebar_inner = if st.ide_sidebar || peek_vis_w > 0.5 {
        ide_sidebar::render_primary_sidebar(ui, st, now_ms, sb_full_w, sb_hot)
    } else { kui_ui::div(ui).hidden() };
    var sidebar_panel = kui_ui::div(ui)
        .w(sb_vis_w).h_full().flex_none().rounded(card_r).overflow_hidden().flex_row().justify_end()
        .child(sidebar_inner);
    if !compact {
        sidebar_panel = sidebar_panel.border_1().border_color(shell_border);
    }

    // 4. Center Editor + Collapsible 4-Tab Bottom Panel (Floating r=8px Cards!)
    let bp_prog = kense_motion::sample_bottom_panel(st.ide_bottom_panel);
    let bp_full_h: f32 = st.ide_bottom_h;
    let maximized = st.ide_bottom_maximized && st.ide_bottom_panel;
    let spans = ide_state::panel_spans_sidebar(st.panel_align, st.sidebar_on_right);
    let bp_vis_h: f32 = if maximized {
        max(1.0, st.win_lh - app_controller::workbench_content_top(st) - kense_workspace::status_bar_height(st.status_bar_visible))
    } else { bp_full_h * bp_prog };
    let bp_hot = st.resize_hover == app_controller::RESIZE_IDE_BOTTOM ||
                 st.resize_target == app_controller::RESIZE_IDE_BOTTOM;

    var center_col = kui_ui::div(ui).flex_1().h_full().overflow_hidden().flex_col();
    var panel_stack = kui_ui::div(ui).w_full().flex_col().flex_none();
    if !maximized {
        let splitter_px: f32 = if compact { 2.0 } else { 6.0 };
        let borders_px: f32 = if compact { 0.0 } else { 2.0 };
        let sidebar_px = if sb_vis_w > 0.5 { sb_vis_w + splitter_px } else { 0.0 };
        let panel_px = if bp_vis_h > 0.5 { bp_vis_h + splitter_px } else { 0.0 };
        let banner_px: f32 = if app_controller::trust_banner_visible(st) { app_controller::TRUST_BANNER_HEIGHT } else { 0.0 };
        let rail_px: f32 = 52.0;
        let editor_width = max(0.0, st.win_lw - rail_px - sidebar_px - shell_gap - borders_px);
        let editor_height = max(0.0, st.win_lh - 35.0 - kense_workspace::status_bar_height(st.status_bar_visible)
            - banner_px - panel_px - shell_gap - borders_px);
        // The opaque frame covers half the stroke on either side of the fill edge.
        let inset = if compact { 0.0 } else { 0.5 };
        var ed_card = kui_ui::div(ui).w_full().flex_1().overflow_hidden().flex_col()
            .child(kui_ui::div(ui).absolute().left(inset).right(inset).top(inset).bottom(inset)
                .rounded(card_r - inset).bg(p.bg_editor_card))
            .child(if st.search_editor_open { search_editor::render(ui, st, now_ms) } else { ide_editor::render_editor_area(ui, st, now_ms, editor_width, editor_height) });
        if !compact {
            // Connected tabs paint into the frame. Composite its outline last,
            // keeping the original border for the editor's content insets.
            ed_card = ed_card.border_1().border_color(shell_border.with_alpha(0.0))
                // The card border and the part outline both sit above the tab strip.
                .child(kui_ui::div(ui).absolute().inset_0().rounded(card_r).border_1().border_color(shell_border))
                .child(kui_ui::div(ui).absolute().inset_0().rounded(card_r).border_1().border_color(shell_border));
        }
        center_col = center_col.child(ed_card);
    }
    if bp_vis_h > 0.5 {
        if !maximized {
            // Visible 3-dot horizontal splitter handle between Editor card & Bottom Panel card (Rust 06_bottom_panel.png!)
            let dot_col = if bp_hot { p.brand_blue } else { p.ink_faint.with_alpha(0.55) };
            panel_stack = panel_stack.child(
                kui_ui::div(ui).w_full().h(if compact { 2.0 } else { 6.0 }).flex_none()
                    .flex_row().items_center().justify_center().gap(3.0)
                    .child(kui_ui::div(ui).size(2.5).rounded_full().bg(dot_col))
                    .child(kui_ui::div(ui).size(2.5).rounded_full().bg(dot_col))
                    .child(kui_ui::div(ui).size(2.5).rounded_full().bg(dot_col))
            );
        }
        var bp_card = kui_ui::div(ui).id_u64(kui_ui::eid_hash("kense-ide-bottom-panel")).w_full().h(bp_vis_h).flex_none().bg(p.bg_card_pane).rounded(card_r).overflow_hidden().flex_col()
            .child(ide_panel::render_bottom_panel(ui, st, now_ms, bp_full_h, bp_vis_h, bp_hot));
        if !compact { bp_card = bp_card.border_1().border_color(shell_border); }
        panel_stack = panel_stack.child(bp_card);
        if !spans { center_col = center_col.child(panel_stack); }
    }

    // 5. Status Bar (28px, Rust KStudio Chinese localization + 6 interactive pickers + Oklab theme transitions!)
    var err_cnt: i64 = 0;
    var warn_cnt: i64 = 0;
    for di in st.diagnostics.len {
        if st.diagnostics[di].severity == 2 { err_cnt += 1; } else { warn_cnt += 1; }
    }

    let sb_theme = ide_state::clamp_status_theme(st.folder_open, st.k_tool_running || st.debug_toolbar_active);
    let dbg_t = kui::pro_phase(ui, kui_ui::eid_hash("kense-sb-dbg-t"), sb_theme == ide_state::SB_DEBUGGING, 0.18, 0.18);
    let sb_base_bg = if compact { p.bg_chrome } else if !st.folder_open { p.status_nofold_bg } else { p.bg_shell };
    let sb_bg = if dbg_t > 0.01 { kui::oklab_mix(sb_base_bg, p.status_debug_bg, dbg_t) } else { sb_base_bg };
    let sb_fg = if dbg_t > 0.5 { p.white } else { p.ink_secondary };
    let sb_muted = if dbg_t > 0.5 { p.white.with_alpha(0.85) } else { p.ink_muted };

    var status_left = kui_ui::div(ui).flex_row().items_center().gap(6.0);
    if st.folder_open {
        let trust_id = kui_ui::eid_hash("kstudio-workspace-trust");
        if ui.was_clicked(trust_id) { app_controller::prompt_workspace_trust(st, now_ms); }
        let trust_label = if st.workspace_trusted { kense_theme::tr(st.zh, "Trusted", "已信任") }
                          else { kense_theme::tr(st.zh, "Restricted Mode", "受限模式") };
        // Keep these fills independent of extension accents and the debug bar.
        let trust_bg = kui_ui::rgb(if st.workspace_trusted { 0x16784B } else { 0x4D60FD });
        let trust_hover = kui_ui::rgb(if st.workspace_trusted { 0x11673F } else { 0x4051DC });
        let trust_pressed = kui_ui::rgb(if st.workspace_trusted { 0x0D5735 } else { 0x3949CB });
        let trust_icon = if st.workspace_trusted { kui::ProIcon.Check } else { kui::ProIcon.Lock };
        kense_motion::register_warm_tooltip(ui, trust_id, if st.workspace_trusted {
            kense_theme::tr(st.zh, "Revoke workspace trust…", "撤销工作区信任…")
        } else {
            kense_theme::tr(st.zh, "Trust workspace…", "信任此工作区…")
        }, 0);
        status_left = status_left.child(kui_ui::div(ui).id_u64(trust_id).h(22.0).flex_none().px_pad(7.0).rounded(4.0)
            .cursor_pointer().bg(trust_bg).hover_bg(trust_hover).active_bg(trust_pressed)
            .border_1().border_color(p.white.with_alpha(0.55 * dbg_t))
            .flex_row().items_center().gap(4.0)
            .child(kui::pro_icon(ui, trust_icon, 12.0, p.white))
            .child(kui_ui::text_el(ui, trust_label).text_size(11.5).font_semibold().text_color(p.white)));
    }
    if st.sb_show_branch && st.git_branch.len > 0 {
        var ab_str: u8[..24] = "";
        if st.git_behind > 0 || st.git_ahead > 0 {
            ab_str.append("↓");
            format(ab_str, st.git_behind);
            ab_str.append(" ↑");
            format(ab_str, st.git_ahead);
        }
        status_left = status_left
            .child(
                kui_ui::div(ui).id_u64(eid_st_git).h(22.0).px_pad(6.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                    .flex_row().items_center().gap(4.0)
                    .child(kui::pro_icon(ui, kui::ProIcon.GitBranch, 12.0, sb_muted))
                    .child(kui_ui::text_el(ui, st.git_branch[..]).text_size(11.5).text_color(sb_fg))
            )
            .child(
                kui_ui::div(ui).id_u64(eid_st_sync).h(22.0).px_pad(5.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                    .flex_row().items_center().gap(3.0)
                    .child(kui::pro_icon(ui, kui::ProIcon.Refresh, 11.5, sb_muted))
                    .child(if ab_str.len > 0 { kui_ui::text_el(ui, ab_str[..]).text_size(10.5).text_color(p.brand_blue) } else { kui_ui::div(ui).hidden() })
            );
    }
    if st.sb_show_problems {
        // Rust problems_status_item (diagnostics.rs): 16px codicon error + " N " + 16px codicon warning + " N",
        // first-visible item has ml=0 and pl=6, pr=5, mr=3, with no flex gap.
        // Keep the count and the following warning icon separated as digits accumulate.
        var err_label: u8[..21] = " "; format(err_label, err_cnt); err_label.append(" ");
        let count_width = if err_label.len >= 3 && err_label.len <= 21 {
            ide_state::problem_count_width_half_px(err_label.len) / 2.0
        } else { 14.5 };
        var warn_label: u8[..20] = " "; format(warn_label, warn_cnt);
        status_left = status_left.child(
            kui_ui::div(ui).id_u64(eid_st_prob).h(22.0).ml(0.0).mr(3.0).pl(6.0).pr(5.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                .flex_row().items_center()
                .child(codicon::icon_el(ui, codicon::Codicon.Error, 16.0, if err_cnt > 0 { p.red } else { sb_fg }))
                .child(
                    kui_ui::div(ui).w(count_width).h(22.0).flex_none().flex_row().items_center()
                        .child(kui_ui::text_el(ui, err_label[..]).text_size(12.0).text_color(if err_cnt > 0 { p.red } else { sb_fg })
                            .relative().left(0.039).top(0.425))
                )
                .child(codicon::icon_el(ui, codicon::Codicon.Warning, 16.0, if warn_cnt > 0 { p.amber } else { sb_fg }))
                .child(kui_ui::text_el(ui, warn_label[..]).text_size(12.0).text_color(if warn_cnt > 0 { p.amber } else { sb_fg })
                    .relative().left(-0.211).top(0.425))
        );
    }
    if st.ext_host_status.len > 0 {
        status_left = status_left.child(
            kui_ui::div(ui).h(22.0).px_pad(6.0).rounded(4.0).flex_row().items_center()
                .child(kui_ui::text_el(ui, st.ext_host_status[..]).text_size(11.5).text_color(sb_muted))
        );
    }
    if st.sb_show_run && (st.folder_open || st.open_files.len > 0 || st.k_tool_running) {
        status_left = status_left
            .child(
                kui_ui::div(ui).id_u64(eid_st_run).h(22.0).px_pad(6.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active)
                    .flex_row().items_center().gap(4.0)
                    .child(kui::pro_icon(ui, kui::ProIcon.Play, 11.0, if dbg_t > 0.5 { p.white } else { p.green }))
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Run", "Run")).text_size(11.5).text_color(sb_fg))
            )
            .child(
                kui_ui::div(ui).id_u64(eid_st_k).h(22.0).px_pad(6.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active)
                    .flex_row().items_center().gap(4.0)
                    .child(if st.k_tool_running {
                        kui::glyph_spinner(ui, 11.5, (now_ms % 720) / 720.0, if dbg_t > 0.5 { p.white } else { p.brand_blue })
                    } else {
                        kui::pro_icon(ui, kui::ProIcon.Check, 11.5, if dbg_t > 0.5 { p.white } else { p.green })
                    })
                    .child(if st.k_tool_running {
                        kui::pro_shimmer_text(ui, kui_ui::eid_hash("kense-st-k-shim"), kense_theme::tr(st.zh, "K Checking...", "K 工具链运行中..."), sb_fg, p.brand_blue, 11.5, 16.0)
                    } else {
                        kui_ui::text_el(ui, "K").text_size(11.5).font_medium().text_color(sb_fg)
                    })
            );
    }

    let eid_st_eol = kui_ui::eid_hash("kense-st-eol");
    let eid_st_lng = kui_ui::eid_hash("kense-st-lang");
    let eid_sp_opt = kui_ui::eid_hash("kense-st-pick-opt");

    let status_idx = app_controller::focused_file(st);
    let has_status_file = status_idx >= 0 && status_idx < st.open_files.len;
    if ui.was_clicked(eid_st_eol) && has_status_file {
        app_controller::open_quick_pick(st, ide_state::QP_EOL, "");
    }
    if ui.was_clicked(eid_st_lng) && has_status_file {
        app_controller::open_quick_pick(st, ide_state::QP_LANGUAGE, "");
    }

    // Handle all 4 Status Bar interactive pickers (1=Indent, 2=EOL, 3=Language, 4=Encoding)
    if st.status_picker == 1 {
        for ii in 0..3 {
            if ui.was_clicked(kui_ui::eid_index(eid_sp_opt, ii)) {
                st.editor_tab_size = if ii == 0 { 2 } else if ii == 1 { 4 } else { 8 };
                st.prefs_dirty = true;
                st.status_picker = 0;
                break;
            }
        }
    } else if st.status_picker == 2 && has_status_file {
        for ei in 0..2 {
            if ui.was_clicked(kui_ui::eid_index(eid_sp_opt, ei)) {
                let _ = app_controller::set_focused_eol(st, ei == 1);
                st.active_input = app_controller::INPUT_EDITOR;
                st.status_picker = 0;
                break;
            }
        }
    } else if st.status_picker == 3 && has_status_file {
        for row in 0..(ide_state::LANG_DIFF + 2) {
            if ui.was_clicked(kui_ui::eid_index(eid_sp_opt, row)) {
                let _ = app_controller::set_focused_language(st, row - 1, row == 0);
                st.active_input = app_controller::INPUT_EDITOR;
                st.status_picker = 0;
                break;
            }
        }
    } else if st.status_picker == 4 {
        for ci in 0..4 {
            if ui.was_clicked(kui_ui::eid_index(eid_sp_opt, ci)) {
                st.sb_encoding = ide_state::clamp_encoding_id(ci as! i32);
                st.status_picker = 0;
                app_controller::show_toast(st, ide_state::encoding_label(st.sb_encoding), now_ms);
                break;
            }
        }
    }

    var status_right = kui_ui::div(ui).flex_row().items_center().gap(6.0);
    let status_crlf = app_controller::active_editor_buf_mut(st).eol_crlf;
    let status_lang = if has_status_file { st.open_files[status_idx].lang_override } else { -1 };
    if has_status_file {
        var cursor_pos: u8[..40] = "";
        let line, col = app_controller::status_position(st);
        cursor_pos.append(if st.zh { "行 " } else { "Ln " });
        format(cursor_pos, line);
        cursor_pos.append(if st.zh { ", 列 " } else { ", Col " });
        format(cursor_pos, col);

        var sp_str: u8[..24] = "";
        let file_idx = app_controller::focused_file(st);
        let rule = app_controller::editing_rule(st, file_idx);
        if editor_policy::resolve(rule.insert_spaces, st.insert_spaces) {
            sp_str.append(if st.zh { "空格: " } else { "Spaces: " });
        } else { sp_str.append(if st.zh { "制表符: " } else { "Tabs: " }); }
        format(sp_str, app_controller::indent_size(st, file_idx));

        let lang_lbl = app_controller::document_language(st, status_idx, true);
        let focused_buf .= app_controller::active_editor_buf_mut(st);
        let limit = ide_state::editor_limit(focused_buf.load_complete, focused_buf.large_file_mode);
        if limit != ide_state::LIMIT_NONE {
            let partial = limit == ide_state::LIMIT_PARTIAL;
            let caption = if partial { kense_theme::tr(st.zh, "Partial file", "部分加载") }
                          else { kense_theme::tr(st.zh, "Large file", "大文件") };
            let explanation = if partial {
                kense_theme::tr(st.zh, "Only part of this file is loaded. Editing and saving are disabled.", "文件仅部分加载，已禁用编辑和保存。")
            } else {
                kense_theme::tr(st.zh, "Large file. Syntax scanning advances as you scroll.", "大文件模式，语法扫描随滚动逐步进行。")
            };
            let limit_id = kui_ui::eid_hash("kense-st-file-limit");
            kense_motion::register_warm_tooltip(ui, limit_id, explanation, 2);
            status_right = status_right.child(kui_ui::div(ui).id_u64(limit_id).aria_label(explanation)
                .h(22.0).px_pad(5.0).flex_row().items_center()
                .child(kui_ui::text_el(ui, caption).text_size(11.0).text_color(p.amber)));
        }
        status_right = status_right
            .child(
                kui_ui::div(ui).id_u64(eid_st_pos).h(22.0).px_pad(6.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                    .flex_row().items_center()
                    .child(kui_ui::text_el(ui, cursor_pos[..]).text_size(11.5).text_color(sb_fg))
            );
        if st.sb_show_indent {
            status_right = status_right.child(
                kui_ui::div(ui).id_u64(eid_st_tab).h(22.0).px_pad(6.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                    .flex_row().items_center()
                    .child(kui_ui::text_el(ui, sp_str[..]).text_size(11.5).text_color(sb_muted))
            );
        }
        if st.sb_show_encoding {
            status_right = status_right.child(
                kui_ui::div(ui).id_u64(eid_st_enc).h(22.0).px_pad(6.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                    .flex_row().items_center()
                    .child(kui_ui::text_el(ui, ide_state::encoding_label(st.sb_encoding)).text_size(11.5).text_color(sb_muted))
            );
        }
        if st.sb_show_eol {
            status_right = status_right.child(
                kui_ui::div(ui).id_u64(eid_st_eol).h(22.0).px_pad(6.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                    .flex_row().items_center()
                    .child(kui_ui::text_el(ui, if status_crlf { "CRLF" } else { "LF" }).text_size(11.5).text_color(sb_muted))
            );
        }
        if st.lsp_server_name.len > 0 {
            let lsp_ok = st.lsp_state == 3;
            status_right = status_right.child(
                kui_ui::div(ui).h(22.0).px_pad(6.0).rounded(4.0).flex_row().items_center().gap(4.0)
                    .child(kui_ui::div(ui).size(6.0).rounded_full().bg(if lsp_ok { p.green } else { p.amber }))
                    .child(kui_ui::text_el(ui, st.lsp_server_name[..]).text_size(11.0).text_color(sb_muted))
            );
        }
        if st.sb_show_lang {
            status_right = status_right.child(
                kui_ui::div(ui).id_u64(eid_st_lng).h(22.0).px_pad(6.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                    .flex_row().items_center()
                    .child(kui_ui::text_el(ui, lang_lbl).text_size(11.5).font_medium().text_color(sb_fg))
            );
        }
    }

    if st.ext_progress.len > 0 {
        let current = st.ext_progress[st.ext_progress.len - 1];
        var amount: u8[..24] = "";
        if current.total > 0 { format(amount, current.total); amount.append("%"); }
        else { amount.append("…"); }
        status_right = status_right.child(kui_ui::text_el(ui, amount[..]).id_u64(kui_ui::eid_hash("kense-progress-status"))
            .text_size(11.5).text_color(sb_fg));
    }
    // Rust notifications_status_item: 28px outer box on the status bar's 12px right inset, 16px bell codicon.
    var bell_btn = kui_ui::div(ui).id_u64(eid_st_bell).w(28.0).h(24.0).rounded(4.0).relative().cursor_pointer().hover_bg(p.bg_hover)
        .flex_row().items_center().justify_center()
        .child(codicon::icon_el(ui, codicon::Codicon.Bell, 16.0,
            if st.notif_unread > 0 && !st.notif_dnd { p.brand_blue } else { sb_fg }));
    if st.notif_unread > 0 && !st.notif_dnd {
        var uc_str: u8[..8] = "";
        format(uc_str, if st.notif_unread > 9 { 9 } else { st.notif_unread });
        bell_btn = bell_btn.child(
            kui_ui::div(ui).absolute().top(1.0).right(0.0).h(12.0).min_w(12.0).px_pad(2.5).rounded_full().bg(p.action_blue)
                .flex_row().items_center().justify_center()
                .child(kui_ui::text_el(ui, uc_str[..]).text_size(8.5).font_bold().text_color(p.white))
        );
    }
    if st.tab_focus_mode {
        let focus_id = kui_ui::eid_hash("kense-tab-focus-mode");
        if ui.was_clicked(focus_id) { app_controller::set_tab_focus_mode(st, ui, false); }
        status_right = status_right.child(
            kui_ui::div(ui).id_u64(focus_id).role(kgpui::Role.Button).tab_index(tab_index).focus_ring(p.brand_blue)
                .cursor_pointer().px_pad(5.0).h(22.0).flex_row().items_center().hover_bg(p.bg_hover)
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Tab Moves Focus", "Tab 移动焦点")).text_size(11.5).text_color(sb_fg))
        );
    }
    status_right = status_right.child(bell_btn);

    var statusbar = kui_ui::div(ui)
        .id_u64(eid_st_bar).w_full().h(kense_workspace::status_bar_height(st.status_bar_visible)).flex_none().bg(sb_bg)
        .px_pad(12.0).flex_row().items_center().justify_between()
        .child(status_left)
        .child(status_right);
    if compact { statusbar = statusbar.border_t_1().border_color(p.border); }

    let show_docked_sb = sb_vis_w > 0.5;
    let show_peek_sb = !show_docked_sb && !st.ide_sidebar && peek_vis_w > 0.5;
    let sb_dot = if sb_hot { p.brand_blue } else { p.ink_faint.with_alpha(0.55) };

    var upper = kui_ui::div(ui).w_full().flex_1().min_h(0.0).flex_row().items_stretch().overflow_hidden();
    if st.sidebar_on_right { upper = upper.child(center_col); }
    if show_docked_sb {
        let splitter = kui_ui::div(ui).w(if compact { 2.0 } else { 6.0 }).h_full().flex_none()
            .flex_col().items_center().justify_center().gap(3.0)
            .child(kui_ui::div(ui).size(2.5).rounded_full().bg(sb_dot))
            .child(kui_ui::div(ui).size(2.5).rounded_full().bg(sb_dot))
            .child(kui_ui::div(ui).size(2.5).rounded_full().bg(sb_dot));
        if st.sidebar_on_right { upper = upper.child(splitter).child(sidebar_panel); }
        else { upper = upper.child(sidebar_panel).child(splitter); }
    }
    if !st.sidebar_on_right { upper = upper.child(center_col); }
    var body = kui_ui::div(ui).flex_1().min_w(0.0).h_full().flex_col().overflow_hidden();
    if !spans || !maximized { body = body.child(upper); }
    if spans && bp_vis_h > 0.5 { body = body.child(panel_stack); }
    var middle_row = kui_ui::div(ui).w_full().flex_1().flex_row().items_stretch().overflow_hidden()
        .pb(shell_gap);
    if st.sidebar_on_right {
        middle_row = middle_row.pl(shell_gap).pr(2.0).child(body).child(act_rail);
    } else {
        middle_row = middle_row.pl(2.0).pr(shell_gap).child(act_rail).child(body);
    }

    let peek_drawer = if show_peek_sb {
        let peek_base = kui_ui::div(ui)
            .id_u64(kui_ui::eid_hash("kense-ide-peek-sb"))
            .overlay().absolute().z_index(70).top(app_controller::workbench_content_top(st)).bottom(kense_workspace::status_bar_height(st.status_bar_visible))
            .w(peek_vis_w).bg(p.bg_rail).rounded(card_r).overflow_hidden().shadow_lg()
            .border_1().border_color(p.border_strong)
            .flex_row()
            .child(sidebar_inner);
        if st.sidebar_on_right { peek_base.justify_end().right(48.0) } else { peek_base.justify_start().left(48.0) }
    } else {
        kui_ui::div(ui).hidden()
    };

    var status_picker_pop = kui_ui::div(ui).hidden();
    if st.status_picker >= 1 && st.status_picker <= 4 {
        let pick_right: f32 = if st.status_picker == 1 { 160.0 }
                              else if st.status_picker == 4 { 112.0 }
                              else if st.status_picker == 2 { 70.0 }
                              else { 18.0 };
        var lp = kui_ui::div(ui).overlay().absolute().z_index(84).bottom(32.0).right(pick_right).w(176.0)
            .p(5.0).rounded(8.0).bg(p.bg_card).border_1().border_color(p.border_strong).shadow_lg().flex_col().gap(2.0);
        if st.status_picker == 1 {
            for ii in 0..3 {
                let sz = if ii == 0 { 2 } else if ii == 1 { 4 } else { 8 };
                let lbl = if ii == 0 { kense_theme::tr(st.zh, "Spaces: 2", "使用空格缩进: 2") }
                          else if ii == 1 { kense_theme::tr(st.zh, "Spaces: 4", "使用空格缩进: 4") }
                          else { kense_theme::tr(st.zh, "Spaces: 8", "使用空格缩进: 8") };
                let is_c = st.editor_tab_size == sz;
                lp = lp.child(
                    kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_sp_opt, ii)).w_full().h(24.0).px_pad(8.0).rounded(5.0).cursor_pointer()
                        .bg(if is_c { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                        .flex_row().items_center().justify_between()
                        .child(kui_ui::text_el(ui, lbl).text_size(11.5).text_color(if is_c { p.brand_blue } else { p.ink }))
                        .child(if is_c { kui::pro_icon(ui, kui::ProIcon.Check, 11.5, p.brand_blue) } else { kui_ui::div(ui).hidden() })
                );
            }
        } else if st.status_picker == 2 {
            for ei in 0..2 {
                let lbl = if ei == 0 { "LF (Unix)" } else { "CRLF (Windows)" };
                let is_c = (ei == 1) == status_crlf;
                lp = lp.child(
                    kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_sp_opt, ei)).w_full().h(24.0).px_pad(8.0).rounded(5.0).cursor_pointer()
                        .bg(if is_c { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                        .flex_row().items_center().justify_between()
                        .child(kui_ui::text_el(ui, lbl).text_size(11.5).text_color(if is_c { p.brand_blue } else { p.ink }))
                        .child(if is_c { kui::pro_icon(ui, kui::ProIcon.Check, 11.5, p.brand_blue) } else { kui_ui::div(ui).hidden() })
                );
            }
        } else if st.status_picker == 4 {
            for ci in 0..4 {
                let lbl = ide_state::encoding_label(ci as! i32);
                let is_c = (ci as! i32) == st.sb_encoding;
                lp = lp.child(
                    kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_sp_opt, ci)).w_full().h(24.0).px_pad(8.0).rounded(5.0).cursor_pointer()
                        .bg(if is_c { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                        .flex_row().items_center().justify_between()
                        .child(kui_ui::text_el(ui, lbl).text_size(11.5).text_color(if is_c { p.brand_blue } else { p.ink }))
                        .child(if is_c { kui::pro_icon(ui, kui::ProIcon.Check, 11.5, p.brand_blue) } else { kui_ui::div(ui).hidden() })
                );
            }
        } else {
            for row in 0..(ide_state::LANG_DIFF + 2) {
                let li = row - 1;
                let lbl = if li == -1 { kense_theme::tr(st.zh, "Auto Detect", "自动识别") }
                          else { ide_state::lang_label_by_id(li) };
                let is_cur_l = li == status_lang;
                lp = lp.child(
                    kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_sp_opt, row)).w_full().h(24.0).px_pad(8.0).rounded(5.0).cursor_pointer()
                        .bg(if is_cur_l { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                        .flex_row().items_center().justify_between()
                        .child(kui_ui::text_el(ui, lbl).text_size(11.5).text_color(if is_cur_l { p.brand_blue } else { p.ink }))
                        .child(if is_cur_l { kui::pro_icon(ui, kui::ProIcon.Check, 11.5, p.brand_blue) } else { kui_ui::div(ui).hidden() })
                );
            }
        }
        status_picker_pop = lp;
    }

    kui_ui::div(ui)
        .size_full().bg(if compact { p.bg_canvas } else { p.bg_shell }).relative().overflow_hidden()
        .flex_col()
        .child(topbar)
        .child(trust_banner)
        .child(middle_row)
        .child(if st.status_bar_visible { statusbar } else { kui_ui::div(ui).hidden() })
        .child(peek_drawer)
        .child(status_picker_pop)
        .child(settings_menu::render(ui, st, now_ms))
        .child(render_branch_picker_overlay(ui, st, now_ms))
        .child(settings_view::render_settings_modal_overlay(ui, st, now_ms))
        .child(render_notif_popover(ui, st, now_ms))
        .child(render_notif_toast_stack(ui, st, now_ms))
        .child(update_ui::render_update_popover(ui, st, now_ms))
        .child(render_quick_open_modal(ui, st, now_ms))
        .child(context_menu::render_context_menu_overlay(ui, st, now_ms))
        .child(dialog_view::render_confirm_dialog_overlay(ui, st, now_ms))
        .child(kense_theme::render_warm_tooltip_overlay(ui, st.win_lw, st.win_lh))
}
