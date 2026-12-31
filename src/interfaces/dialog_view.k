// KStudio Interface Layer: Native Centered Modal Confirmation Dialog (KUI DisclosureSurface Style).
// Prevents destructive data loss for dirty-tab close, Git Discard, Explorer Delete, and Settings Reset.

namespace dialog_view;

import std;
import kui;
import kgpui;
import src.domain.ide_state;
import src.domain.shortcut_export;
import src.application.app_controller;
import src.interfaces.theme;
import src.interfaces.motion;

fn export_button(ui: kui_ui::Ui&, id: u64, label: const u8[:], primary: bool) -> kui_ui::El {
    let p = kense_theme::palette();
    return kui_ui::div(ui).id_u64(id).role(kgpui::Role.Button).aria_label(label)
        .h(29.0).px_pad(12.0).rounded(6.0).cursor_pointer().flex_row().items_center()
        .bg(if primary { p.action_blue } else { p.bg_panel })
        .child(kui_ui::text_el(ui, label).text_size(12.0).font_medium().text_color(if primary { p.white } else { p.ink }));
}

fn render_shortcut_export(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64) -> kui_ui::El {
    let p = kense_theme::palette();
    let browse = kui_ui::eid_hash("kstudio-export-browse");
    let up = kui_ui::eid_hash("kstudio-export-up");
    let use = kui_ui::eid_hash("kstudio-export-use");
    let row = kui_ui::eid_hash("kstudio-export-dir");
    let prev = kui_ui::eid_hash("kstudio-export-prev");
    let next = kui_ui::eid_hash("kstudio-export-next");
    let back = kui_ui::eid_hash("kstudio-export-back");
    let cancel = kui_ui::eid_hash("kstudio-export-cancel");
    let save = kui_ui::eid_hash("kstudio-export-save");
    let replace = kui_ui::eid_hash("kstudio-export-replace");
    let field = kui_ui::eid_hash("kstudio-export-field");
    let project = kui_ui::eid_hash("kstudio-export-project");
    let home = kui_ui::eid_hash("kstudio-export-home");
    if ui.was_clicked(cancel) || ui.was_clicked(back) { app_controller::cancel_export(st); }
    else if st.export_dir.len > 0 {
        let first = shortcut_export::page_start(st.export_index);
        if ui.was_clicked(use) { app_controller::end_export_browse(st, true); }
        else if ui.was_clicked(up) { app_controller::browse_export(st, shortcut_export::parent(st.export_dir[..])); }
        else if ui.was_clicked(prev) && first >= 5 { st.export_index = first - 5; }
        else if ui.was_clicked(next) && first + 5 < st.export_dirs.len { st.export_index = first + 5; }
        else {
            for i in first..min(first + 5, st.export_dirs.len) {
                if ui.was_clicked(kui_ui::eid_index(row, i)) { app_controller::enter_export_folder(st, i); break; }
            }
        }
    }
    else if ui.was_clicked(browse) && !st.export_replace {
        app_controller::browse_export(st, shortcut_export::parent(st.export_path[..]));
    }
    else if ui.was_clicked(if st.export_replace { replace } else { save }) { app_controller::submit_export(st, now_ms); }
    else if !st.export_replace {
        if ui.was_clicked(field) { st.export_selected = false; st.export_cursor = st.export_path.len; }
        if ui.was_clicked(project) && st.folder_open { app_controller::export_folder(st, st.folder_path[..]); }
        if ui.was_clicked(home) {
            var folder: u8[>..] = [];
            if env("HOME", folder) && folder.len > 0 { app_controller::export_folder(st, folder[..]); }
        }
    }
    if st.dialog_kind == ide_state::DIALOG_NONE { return kui_ui::div(ui).hidden(); }
    let browsing = st.export_dir.len > 0;
    let title = if browsing { kense_theme::tr(st.zh, "Choose Destination", "选择保存目录") } else if st.export_replace { kense_theme::tr(st.zh, "Replace existing file?", "替换已有文件？") }
                else { kense_theme::tr(st.zh, "Export Keyboard Shortcuts", "导出快捷键") };
    let action = if st.export_replace { kense_theme::tr(st.zh, "Replace", "替换") } else { kense_theme::tr(st.zh, "Save", "保存") };
    let hint = if st.export_problem.len > 0 { st.export_problem[..] }
        else if browsing { kense_theme::tr(st.zh, "← Parent    → Open    Enter to choose this folder", "← 上级目录    → 打开    回车选择当前目录") }
        else if st.export_replace { kense_theme::tr(st.zh, "The current contents will be lost.", "原文件内容将被覆盖。") }
        else { kense_theme::tr(st.zh, "Save as an absolute path", "另存为绝对路径") };
    let lw = if st.win_lw > 120.0 { st.win_lw } else { 1280.0 };
    let lh = if st.win_lh > 120.0 { st.win_lh } else { 800.0 };
    let w: f32 = min(560.0, lw - 32.0);
    let path = st.export_path[..];
    let caret = st.export_cursor;
    let shown = if browsing { str(st.export_dir[..]) } else if st.export_selected || st.export_replace { str(path) } else { str(path[..caret], "|", path[caret..]) };
    var lines = kui_ui::div(ui).id_u64(field).w_full().p(8.0).rounded(5.0).flex_col().cursor_text()
        .bg(if st.export_selected && !st.export_replace { p.bg_active } else { p.bg_composer_in })
        .border_1().border_color(p.brand_blue).role(kgpui::Role.Group).aria_label(path);
    var start: i64 = 0;
    let width = max(12, ((w - 65.0) / 8.0) as! i64);
    while start < shown.len {
        var end = min(start + width, shown.len);
        while end < shown.len && (shown[end] & 192) == 128 { end += 1; }
        lines = lines.child(kui_ui::text_el(ui, shown[start..end]).font_mono().text_size(12.0).text_color(p.ink));
        start = end;
    }
    var actions = kui_ui::div(ui).w_full().flex_row().items_center().gap(8.0);
    if browsing {
        let first = shortcut_export::page_start(st.export_index);
        for i in first..min(first + 5, st.export_dirs.len) {
            lines = lines.child(kui_ui::div(ui).id_u64(kui_ui::eid_index(row, i)).w_full().h(24.0)
                .flex_row().items_center().px_pad(6.0).cursor_pointer().rounded(4.0).hover_bg(p.bg_hover)
                .bg(if i == st.export_index { p.bg_active } else { p.bg_panel })
                .child(kui_ui::text_el(ui, st.export_dirs[i].name[..]).text_size(12.0).text_color(p.ink).truncate()));
        }
        actions = actions.child(export_button(ui, up, kense_theme::tr(st.zh, "Up", "上级"), false));
        if first >= 5 { actions = actions.child(export_button(ui, prev, "‹", false)); }
        if first + 5 < st.export_dirs.len { actions = actions.child(export_button(ui, next, "›", false)); }
    } else if !st.export_replace {
        actions = actions.child(export_button(ui, browse, kense_theme::tr(st.zh, "Browse…", "浏览…"), false));
        actions = actions.child(export_button(ui, home, kense_theme::tr(st.zh, "Home", "主目录"), false));
        if st.folder_open { actions = actions.child(export_button(ui, project, kense_theme::tr(st.zh, "Workspace", "工作区"), false)); }
    }
    actions = actions.child(kui_ui::div(ui).flex_1())
        .child(export_button(ui, cancel, kense_theme::tr(st.zh, "Cancel", "取消"), false))
        .child(export_button(ui, if browsing { use } else if st.export_replace { replace } else { save }, if browsing { kense_theme::tr(st.zh, "Choose", "选择") } else { action }, true));
    let card = kui_ui::div(ui).absolute().top(lh * 0.22).left((lw - w) * 0.5).w(w).p(20.0).rounded(12.0)
        .bg(p.bg_card).border_1().border_color(p.border_strong).shadow_lg().flex_col().gap(12.0)
        .child(kui_ui::text_el(ui, title).text_size(15.0).font_semibold().text_color(p.ink))
        .child(kui_ui::text_el(ui, hint).text_size(12.0).text_color(if st.export_problem.len > 0 { p.red } else { p.ink_secondary }))
        .child(lines).child(actions);
    return kui_ui::div(ui).overlay().absolute().inset_0().z_index(120)
        .child(kui_ui::div(ui).id_u64(back).absolute().inset_0().bg(kui_ui::rgb(0x090D16).with_alpha(0.32)))
        .child(card);
}

fn render_confirm_dialog_overlay(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64) -> kui_ui::El {
    if st.dialog_kind == ide_state::DIALOG_SHORTCUT_EXPORT { return render_shortcut_export(ui, st, now_ms); }
    if st.dialog_kind == ide_state::DIALOG_NONE {
        return kui_ui::div(ui).hidden();
    }
    let p = kense_theme::palette();
    if st.dialog_kind == ide_state::DIALOG_EXTENSION_INTERACTION {
        let scrim_id = kui_ui::eid_hash("kstudio-ext-interaction-scrim");
        let item_base = kui_ui::eid_hash("kstudio-ext-interaction-item");
        let button_base = kui_ui::eid_hash("kstudio-ext-interaction-button");
        if ui.was_clicked(scrim_id) {
            app_controller::respond_extension_interaction(st, false, -1, "", now_ms);
            return kui_ui::div(ui).hidden();
        }
        for i in st.ext_interaction_items.len {
            if ui.was_clicked(kui_ui::eid_index(item_base, i)) {
                app_controller::respond_extension_interaction(st, true, i, st.ext_interaction_items[i][..], now_ms);
                return kui_ui::div(ui).hidden();
            }
        }
        for i in st.ext_interaction_buttons.len {
            if ui.was_clicked(kui_ui::eid_index(button_base, i)) {
                app_controller::respond_extension_interaction(st, true, i, st.ext_interaction_buttons[i][..], now_ms);
                return kui_ui::div(ui).hidden();
            }
        }
        let lw = if st.win_lw > 120.0 { st.win_lw } else { 1280.0 };
        let lh = if st.win_lh > 120.0 { st.win_lh } else { 800.0 };
        let card_w: f32 = 500.0;
        let card_x: f32 = (lw - card_w) * 0.5;
        let card_y: f32 = (lh - 260.0) * 0.35;
        var content = kui_ui::div(ui).w_full().flex_col().gap(5.0);
        for i in st.ext_interaction_items.len {
            let selected = st.ext_interaction_index == i;
            content = content.child(
                kui_ui::div(ui).id_u64(kui_ui::eid_index(item_base, i)).w_full().h(30.0).px_pad(10.0)
                    .rounded(6.0).cursor_pointer().bg(if selected { p.bg_active } else { p.bg_panel })
                    .hover_bg(p.bg_hover).flex_row().items_center()
                    .child(kui_ui::text_el(ui, st.ext_interaction_items[i][..]).text_size(12.0).text_color(p.ink))
            );
        }
        if st.ext_interaction_items.len == 0 && st.ext_interaction_buttons.len == 0 &&
           st.ext_interaction_kind != 3 && st.ext_interaction_kind != 4 && st.ext_interaction_kind != 5 {
            content = content.child(
                kui_ui::div(ui).w_full().h(30.0).px_pad(10.0).rounded(6.0).bg(p.bg_panel)
                    .child(kui_ui::text_el(ui, if st.ext_interaction_value.len > 0 { st.ext_interaction_value[..] } else { kense_theme::tr(st.zh, "确认后继续", "Continue to proceed") }).text_size(12.0).text_color(p.ink_secondary))
            );
        }
        if st.ext_interaction_kind == 3 || st.ext_interaction_kind == 4 || st.ext_interaction_kind == 5 {
            let caret = st.active_input == app_controller::INPUT_EXTENSION_INTERACTION && kense_motion::caret_visible(now_ms);
            let placeholder = if st.ext_interaction_kind == 4 || st.ext_interaction_kind == 5 {
                kense_theme::tr(st.zh, "输入文件路径", "Enter a file path")
            } else { "" };
            content = content.child(
                kui_ui::div(ui).w_full().h(32.0).px_pad(9.0).rounded(6.0).cursor_text()
                    .bg(p.bg_composer_in).border_1().border_color(if st.active_input == app_controller::INPUT_EXTENSION_INTERACTION { p.brand_blue } else { p.border })
                    .flex_row().items_center()
                    .child(kense_theme::field_content(ui, st.ext_interaction_value[..], placeholder, caret, 12.0, p.ink, p.ink_faint))
            );
        }
        var actions = kui_ui::div(ui).w_full().flex_row().items_center().justify_end().gap(8.0);
        for i in st.ext_interaction_buttons.len {
            actions = actions.child(
                kui_ui::div(ui).id_u64(kui_ui::eid_index(button_base, i)).h(30.0).px_pad(14.0).rounded(6.0)
                    .cursor_pointer().bg(if i == 0 { p.action_blue } else { p.bg_panel }).hover_bg(p.bg_hover)
                    .flex_row().items_center().justify_center()
                    .child(kui_ui::text_el(ui, st.ext_interaction_buttons[i][..]).text_size(12.0).font_medium().text_color(if i == 0 { p.white } else { p.ink }))
            );
        }
        if st.ext_interaction_buttons.len == 0 {
            actions = actions.child(
                kui_ui::div(ui).id_u64(kui_ui::eid_hash("kstudio-ext-interaction-cancel")).h(30.0).px_pad(14.0).rounded(6.0)
                    .cursor_pointer().bg(p.bg_panel).border_1().border_color(p.border_strong).flex_row().items_center().justify_center()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "取消", "Cancel")).text_size(12.0).text_color(p.ink))
            );
        }
        if ui.was_clicked(kui_ui::eid_hash("kstudio-ext-interaction-cancel")) {
            app_controller::respond_extension_interaction(st, false, -1, "", now_ms);
            return kui_ui::div(ui).hidden();
        }
        let card = kui_ui::div(ui).absolute().top(card_y).left(card_x).w(card_w).p(20.0).rounded(12.0)
            .bg(p.bg_card).border_1().border_color(p.border_strong).shadow_lg().flex_col().gap(10.0)
            .child(kui_ui::text_el(ui, st.ext_interaction_title[..]).text_size(14.5).font_semibold().text_color(p.ink))
            .child(kui_ui::text_el(ui, st.ext_interaction_prompt[..]).text_size(12.0).text_color(p.ink_secondary).truncate())
            .child(content)
            .child(actions);
        return kui_ui::div(ui).overlay().absolute().inset_0().z_index(120)
            .child(kui_ui::div(ui).id_u64(scrim_id).absolute().inset_0().bg(kui_ui::rgb(0x090D16).with_alpha(0.32)))
            .child(card);
    }
    let lw = if st.win_lw > 120.0 { st.win_lw } else { 1280.0 };
    let lh = if st.win_lh > 120.0 { st.win_lh } else { 800.0 };
    let dt_open = now_ms - st.dialog_open_ms;
    let t_open: f32 = if st.reduced_motion || dt_open >= 180 { 1.0 }
                      else if dt_open <= 0 { 0.05 }
                      else { dt_open / 180.0 };
    let inv = 1.0 - t_open;
    let ease: f32 = 1.0 - inv * inv * inv;
    let card_w: f32 = 420.0;
    let card_x: f32 = (lw - card_w) * 0.5;
    let card_y: f32 = (lh - 196.0) * 0.40 - (1.0 - ease) * 10.0;

    let scrim_id  = kui_ui::eid_hash("kstudio-dialog-scrim");
    let cancel_id = kui_ui::eid_hash("kstudio-dlg-cancel");
    let alt_id    = kui_ui::eid_hash("kstudio-dlg-alt");
    let ok_id     = kui_ui::eid_hash("kstudio-dlg-ok");

    let is_dirty_close = st.dialog_kind == ide_state::DIALOG_CLOSE_DIRTY;
    let is_danger = st.dialog_kind == ide_state::DIALOG_DELETE_FILE ||
                    st.dialog_kind == ide_state::DIALOG_DISCARD_GIT || st.dialog_kind == ide_state::DIALOG_DISCARD_HUNK ||
                    st.dialog_kind == ide_state::DIALOG_RESET_SETTINGS;

    if ui.was_clicked(scrim_id) || ui.was_clicked(cancel_id) {
        app_controller::close_confirm_dialog(st);
        return kui_ui::div(ui).hidden();
    } else if is_dirty_close && ui.was_clicked(alt_id) {
        app_controller::execute_confirm_dialog(st, false, now_ms);
        return kui_ui::div(ui).hidden();
    } else if ui.was_clicked(ok_id) {
        app_controller::execute_confirm_dialog(st, true, now_ms);
        return kui_ui::div(ui).hidden();
    }

    let ok_label = if is_dirty_close {
        kense_theme::tr(st.zh, "Save", "保存")
    } else if st.dialog_kind == ide_state::DIALOG_WORKSPACE_TRUST {
        if st.workspace_trusted { kense_theme::tr(st.zh, "Revoke Trust", "撤销信任") } else { kense_theme::tr(st.zh, "Allow Project Code", "允许运行项目代码") }
    } else if st.dialog_kind == ide_state::DIALOG_REPLACE_ALL {
        kense_theme::tr(st.zh, "Replace All", "全部替换")
    } else if st.dialog_kind == ide_state::DIALOG_DISCARD_GIT || st.dialog_kind == ide_state::DIALOG_DISCARD_HUNK {
        kense_theme::tr(st.zh, "Discard Changes", "放弃更改")
    } else if st.dialog_kind == ide_state::DIALOG_LOCAL_HISTORY {
        kense_theme::tr(st.zh, "Restore", "恢复")
    } else if st.dialog_kind == ide_state::DIALOG_DELETE_FILE {
        kense_theme::tr(st.zh, "Move to Trash", "移到废纸篓")
    } else {
        kense_theme::tr(st.zh, "Reset", "恢复默认")
    };

    let ok_bg = if is_danger { p.red } else { p.action_blue };
    let ok_bg_h = if is_danger { p.red.with_alpha(0.88) } else { p.action_blue_h };
    let icon_bg = if is_danger { p.red.with_alpha(0.14) } else { p.brand_blue.with_alpha(0.14) };
    let icon_fg = if is_danger { p.red } else { p.brand_blue };

    var btns = kui_ui::div(ui).w_full().mt(16.0).flex_row().items_center().justify_end().gap(8.0)
        .child(
            kui_ui::div(ui).id_u64(cancel_id).h(30.0).px_pad(14.0).rounded(6.0).cursor_pointer()
                .bg(p.bg_panel).border_1().border_color(p.border_strong)
                .hover_bg(p.bg_hover).active_bg(p.bg_active)
                .flex_row().items_center().justify_center()
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Cancel", "取消")).text_size(12.5).font_medium().text_color(p.ink))
        );
    if is_dirty_close {
        btns = btns.child(
            kui_ui::div(ui).id_u64(alt_id).h(30.0).px_pad(14.0).rounded(6.0).cursor_pointer()
                .bg(p.red.with_alpha(0.10)).border_1().border_color(p.red.with_alpha(0.35))
                .hover_bg(p.red.with_alpha(0.18)).active_bg(p.red.with_alpha(0.24))
                .flex_row().items_center().justify_center()
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Don't Save", "不保存")).text_size(12.5).font_medium().text_color(p.red))
        );
    }
    btns = btns.child(
        kui_ui::div(ui).id_u64(ok_id).h(30.0).px_pad(16.0).rounded(6.0).cursor_pointer()
            .bg(ok_bg).hover_bg(ok_bg_h).active_bg(ok_bg)
            .flex_row().items_center().justify_center()
            .child(kui_ui::text_el(ui, ok_label).text_size(12.5).font_semibold().text_color(p.white))
    );

    let card = kui_ui::div(ui)
        .absolute().top(card_y).left(card_x).w(card_w)
        .p(20.0).rounded(12.0).bg(p.bg_card).border_1().border_color(p.border_strong)
        .shadow_lg().opacity(ease).flex_col()
        .child(
            kui_ui::div(ui).w_full().flex_row().items_start().gap(12.0)
                .child(
                    kui_ui::div(ui).size(34.0).rounded(9.0).flex_none().bg(icon_bg)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, if is_danger { kui::ProIcon.AlertTriangle } else { kui::ProIcon.PageDoc }, 17.5, icon_fg))
                )
                .child(
                    kui_ui::div(ui).flex_1().flex_col().gap(6.0)
                        .child(kui_ui::text_el(ui, st.dialog_title[..]).text_size(14.5).font_semibold().text_color(p.ink))
                        .child(kui_ui::text_el(ui, st.dialog_msg[..]).text_size(12.5).text_color(p.ink_secondary))
                )
        )
        .child(btns);

    kui_ui::div(ui)
        .overlay().absolute().inset_0().z_index(120)
        .child(kui_ui::div(ui).id_u64(scrim_id).absolute().inset_0().bg(kui_ui::rgb(0x090D16).with_alpha(0.32 * ease)))
        .child(card)
}
