// KStudio Interfaces Layer: Settings Editor (Modal Editor & Main Editor Tab).
// Aligned with kstudio-rust `settings_editor_view.rs` + `modal_editor_group.rs`:
// Opened via bottom-left Manage gear or Cmd+, (never in top-right!).

namespace settings_view;

import std;
import src.domain.preferences;
import kgpui;
import kui;
import src.domain.ide_state;
import src.interfaces.settings_menu;
import src.infrastructure.installed_icons;
import src.infrastructure.storage;
import src.application.app_controller;
import src.interfaces.theme;
import src.interfaces.motion;

fn mark_settings_changed(st: app_controller::AppState&) {
    st.workspace_prefs_dirty = st.settings_scope == 1 && st.folder_open;
    st.prefs_dirty = true;
}

fn ci_match(hay: const u8[:], needle: const u8[:]) -> bool {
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

fn setting_row_shell(
    ui: kui_ui::Ui&,
    st: app_controller::AppState&,
    p: kense_theme::KensePalette,
    row_key: const u8[:],
    key_id: const u8[:],
    title: const u8[:],
    desc: const u8[:],
    modified: bool,
    now_ms: i64,
    control: kui_ui::El,
) -> kui_ui::El {
    let personal = st.settings_scope == 1 && (key_id == "editor.stickyScroll.maxLineCount" || key_id == "editor.inspectionProfile" || key_id == "editor.hover.delay" || preferences::lookup(key_id) >= 0 || (!starts_with(key_id, "editor.") && !starts_with(key_id, "files.") &&
        key_id != "workbench.panel.alignment" && key_id != "breadcrumbs.enabled" && key_id != "terminal.integrated.shell" && key_id != "workbench.iconTheme"));
    let row_eid = kui_ui::eid_hash(row_key);
    let gear_eid = kui_ui::eid_child(row_eid, "gear");
    if ui.was_clicked(gear_eid) {
        let gb = ui.bounds_of(gear_eid);
        let mx: f32 = if gb.size.width > 4.0 { gb.origin.x + 22.0 } else { 320.0 };
        let my: f32 = if gb.size.height > 4.0 { gb.origin.y + 4.0 } else { 240.0 };
        st.ctx_setting_key.clear();
        st.ctx_setting_key.append(key_id);
        app_controller::open_context_menu(st, ide_state::CTX_SETTING_GEAR, mx, my, -1, now_ms);
    }
    let hot = ui.is_hovered(row_eid) || ui.is_hovered(gear_eid);
    let gear_op = kense_motion::hover_reveal_opacity(ui, kui_ui::eid_child(row_eid, "gop"), hot);
    var row = kui_ui::div(ui)
        .id_u64(row_eid).relative().flex_none()
        .w_full().py_pad(8.0).pl(14.0).pr(12.0).rounded(8.0)
        .border_b_1().border_color(p.border.with_alpha(0.6))
        .hover_bg(p.bg_hover.with_alpha(0.45))
        .flex_row().items_center().justify_between().gap(12.0);
    // 2px left modified indicator bar (aligned with VS Code / Rust KStudio settings_editor_view.rs!)
    if modified {
        row = row.child(kui_ui::div(ui).absolute().left(2.0).top(8.0).bottom(8.0).w(2.0).rounded(1.0).bg(p.brand_blue));
    }
    row = row
        .child(
            kui_ui::div(ui).flex_1().flex_row().items_start().gap(6.0)
                .child(
                    kui_ui::div(ui).id_u64(gear_eid).opacity(gear_op).size(20.0).mt(1.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_active).flex_none()
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.Settings, 12.0, if modified { p.brand_blue } else { p.ink_muted }))
                )
                .child(
                    kui_ui::div(ui).flex_1().flex_col().gap(3.0)
                        .child(
                            kui_ui::div(ui).flex_row().items_center().gap(8.0)
                                .child(kui_ui::text_el(ui, title).text_size(13.5).font_semibold().text_color(p.ink))
                                .child(if personal { kui_ui::text_el(ui, kense_theme::tr(st.zh, "User", "用户")).text_size(11.0).text_color(p.brand_blue) }
                                       else if st.win_lw >= 820.0 { kui_ui::text_el(ui, key_id).text_size(11.0).text_color(p.ink_faint) } else { kui_ui::div(ui).hidden() })
                        )
                        .child(kui_ui::text_el(ui, desc).text_size(12.0).text_color(p.ink_muted))
                )
        )
        .child(control);
    return row;
}

fn setting_toggle_row(
    ui: kui_ui::Ui&,
    st: app_controller::AppState&,
    p: kense_theme::KensePalette,
    eid: u64,
    key_id: const u8[:],
    title: const u8[:],
    desc: const u8[:],
    on: bool,
    def_val: bool,
    now_ms: i64,
) -> kui_ui::El {
    let sw = kense_motion::kui_switch(ui, eid, on, p.brand_blue, p.bg_active, p.white, p.border_strong);
    setting_row_shell(ui, st, p, key_id, key_id, title, desc, on != def_val, now_ms, sw)
}

fn file_icon_option_id(id: const u8[:]) -> u64 {
    // Use the theme identifier, so refreshing/reordering installed extensions
    // between a pointer press and a release cannot choose a different theme.
    return kui_ui::eid_child(kui_ui::eid_hash("kense-set-file-icon-option"), id);
}

fn file_icon_option(ui: kui_ui::Ui&, p: kense_theme::KensePalette, id: const u8[:], label: const u8[:], selected: bool, focused: bool) -> kui_ui::El {
    var row = kui_ui::div(ui).id_u64(file_icon_option_id(id)).w_full().h(28.0).flex_none()
        .px_pad(8.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover)
        .flex_row().items_center().gap(7.0)
        .child(if selected { kui::pro_icon(ui, kui::ProIcon.Check, 13.0, p.brand_blue) }
               else { kui_ui::div(ui).size(13.0).flex_none() })
        .child(kui_ui::text_el(ui, label).text_size(12.5).text_color(if selected { p.brand_blue } else { p.ink }).truncate());
    if focused { row = row.bg(p.bg_active); }
    if id.len > 0 && id != label {
        row = row.child(kui_ui::text_el(ui, id).text_size(11.0).text_color(p.ink_muted).truncate());
    }
    return row;
}

fn handle_file_icon_choice(ui: kui_ui::Ui&, st: app_controller::AppState&, button: u64, now_ms: i64) {
    let count = installed_icons::theme_count();
    if ui.was_clicked(button) {
        if count == 0 {
            let on = if st.settings_scope == 1 { st.file_icons_enabled } else { st.user_editor.file_icons_enabled };
            let _ = app_controller::set_file_icons_enabled(st, !on, now_ms);
        } else if st.file_icon_picker_open {
            app_controller::close_file_icon_picker(st);
        } else {
            app_controller::open_file_icon_picker(st);
        }
        return;
    }
    if !st.file_icon_picker_open { return; }
    if ui.was_clicked(file_icon_option_id("")) {
        let _ = app_controller::set_file_icons_enabled(st, false, now_ms);
    } else if ui.was_clicked(file_icon_option_id(kense_storage::DEFAULT_FILE_ICON_THEME)) {
        let _ = app_controller::set_file_icons_enabled(st, true, now_ms);
    } else {
        for i in count {
            let id = installed_icons::theme_id(i);
            if ui.was_clicked(file_icon_option_id(id)) {
                let _ = app_controller::set_file_icon_theme(st, id, now_ms);
                return;
            }
        }
        if ui.clicked_eid != 0 && !ui.was_clicked(kui_ui::eid_hash("kense-set-file-icon-list")) &&
           !ui.was_clicked(kui_ui::eid_hash("kense-manage-file-icons")) {
            app_controller::close_file_icon_picker(st);
        }
    }
}

fn choice_button(ui: kui_ui::Ui&, id: u64, text: const u8[:], selected: bool = false) -> kui_ui::El {
    let p = kense_theme::palette();
    return kui_ui::div(ui).id_u64(id).h(27.0).px_pad(9.0).rounded(6.0).cursor_pointer().flex_none()
        .bg(if selected { p.brand_blue } else { p.bg_card }).hover_bg(if selected { p.brand_blue } else { p.bg_hover })
        .border_1().border_color(if selected { p.brand_blue } else { p.border_strong }).flex_row().items_center()
        .child(kui_ui::text_el(ui, text).text_size(12.0).font_medium().text_color(if selected { p.white } else { p.ink }));
}

fn render_settings_body(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64, is_modal: bool) -> kui_ui::El {
    let p = kense_theme::palette();

    let eid_scope_srf = kui_ui::eid_hash("kense-set-scope-srf");
    let eid_scope_u   = kui_ui::eid_hash("kense-set-scope-u");
    let eid_scope_w   = kui_ui::eid_hash("kense-set-scope-w");
    let eid_toc_srf   = kui_ui::eid_hash("kense-set-toc-srf");
    let eid_search    = kui_ui::eid_hash("kense-set-search");
    let eid_clear     = kui_ui::eid_hash("kense-set-search-clear");
    let eid_mod_btn   = kui_ui::eid_hash("kense-set-mod-filt");
    let eid_reset     = kui_ui::eid_hash("kense-set-reset-all");
    let eid_open_js   = kui_ui::eid_hash("kense-set-open-json");
    let eid_to_tab    = kui_ui::eid_hash("kense-set-move-tab");
    let eid_close     = kui_ui::eid_hash("kense-set-close");
    let eid_toc_base  = kui_ui::eid_hash("kense-set-toc");
    let eid_kb_row    = kui_ui::eid_hash("kense-set-kb-row");

    let eid_theme = kui_ui::eid_hash("kense-set-theme");
    let eid_zoom = kui_ui::eid_hash("kstudio-set-zoom");
    let eid_idea = kui_ui::eid_hash("kstudio-keymap-idea");
    let eid_code = kui_ui::eid_hash("kstudio-keymap-vscode");
    let eid_status = kui_ui::eid_hash("kstudio-set-status");
    let eid_right = kui_ui::eid_hash("kstudio-set-sidebar-right");
    let eid_delay = kui_ui::eid_hash("kstudio-set-save-delay");
    let delays: i64[4] = [500, 1000, 2000, 5000];
    let eid_file_icons = kui_ui::eid_hash("kense-set-file-icons");
    let eid_dens_card = kui_ui::eid_hash("kense-set-dens-card");
    let eid_dens_cmp  = kui_ui::eid_hash("kense-set-dens-cmp");
    let eid_startup   = kui_ui::eid_hash("kense-set-startup");
    let eid_lang      = kui_ui::eid_hash("kense-set-lang");
    let eid_fs_dec   = kui_ui::eid_hash("kense-set-fs-dec");
    let eid_fs_inc   = kui_ui::eid_hash("kense-set-fs-inc");
    let eid_tab2     = kui_ui::eid_hash("kense-set-tab2");
    let eid_tab4     = kui_ui::eid_hash("kense-set-tab4");
    let eid_tab8     = kui_ui::eid_hash("kense-set-tab8");
    let eid_ln_off   = kui_ui::eid_hash("kense-set-ln-off");
    let eid_ln_on    = kui_ui::eid_hash("kense-set-ln-on");
    let eid_ln_rel   = kui_ui::eid_hash("kense-set-ln-rel");
    let eid_wrap     = kui_ui::eid_hash("kense-set-wrap");
    let eid_fmtsave  = kui_ui::eid_hash("kense-set-fmtsave");
    let eid_autosave  = kui_ui::eid_hash("kense-set-autosave");
    let eid_minimap  = kui_ui::eid_hash("kense-set-minimap");
    let eid_crumbs   = kui_ui::eid_hash("kense-set-crumbs");
    let eid_modal_op = kui_ui::eid_hash("kense-set-use-modal");
    let eid_peek     = kui_ui::eid_hash("kense-set-peek");
    let eid_motion   = kui_ui::eid_hash("kense-set-motion");
    let eid_autoupd  = kui_ui::eid_hash("kense-set-autoupd");
    let eid_sh_zsh   = kui_ui::eid_hash("kense-set-sh-zsh");
    let eid_sh_bash  = kui_ui::eid_hash("kense-set-sh-bash");
    let eid_sh_sh    = kui_ui::eid_hash("kense-set-sh-sh");

    if ui.was_clicked(eid_search) { st.active_input = app_controller::INPUT_SETTINGS_SEARCH; }
    if ui.was_clicked(eid_clear) { st.settings_search.clear(); }
    if ui.was_clicked(eid_mod_btn) {
        if st.settings_search[..] == "@modified" { st.settings_search.clear(); }
        else { st.settings_search.clear(); st.settings_search.append("@modified"); }
    }
    if ui.was_clicked(eid_reset) {
        app_controller::open_confirm_dialog(
            st, ide_state::DIALOG_RESET_SETTINGS, -1, "",
            kense_theme::tr(st.zh, "Reset All Settings?", "恢复全部默认设置？"),
            if st.settings_scope == 1 { kense_theme::tr(st.zh, "Reset workspace editor settings and file icons. User preferences stay unchanged.", "重置工作区的编辑器和文件图标设置，保留用户偏好。") }
            else { kense_theme::tr(st.zh, "Reset user preferences. Custom shortcuts are retained.", "重置用户偏好，保留自定义快捷键。") },
            now_ms,
        );
    }
    if ui.was_clicked(eid_open_js) { app_controller::open_settings_json(st, now_ms); }
    for ki in 0..ide_state::KCMD_COUNT {
        if ui.was_clicked(kui_ui::eid_index(eid_kb_row, ki)) {
            st.kb_recording_id = if st.kb_recording_id == ki { -1 } else { ki };
            st.active_input = app_controller::INPUT_NONE;
            break;
        }
    }
    if ui.was_clicked(eid_to_tab) {
        st.settings_mode = if is_modal { ide_state::SETTINGS_TAB } else { ide_state::SETTINGS_MODAL };
    }
    if ui.was_clicked(eid_close) { st.settings_mode = ide_state::SETTINGS_CLOSED; }

    for ti in 0..7 {
        if ui.was_clicked(kui_ui::eid_index(eid_toc_base, ti)) {
            st.settings_section = ti as! i32;
            st.settings_search.clear();
        }
    }

    if ui.was_clicked(eid_scope_u) { st.settings_scope = 0; }
    if ui.was_clicked(eid_scope_w) {
        if st.folder_open { st.settings_scope = 1; }
        else { app_controller::show_toast(st, kense_theme::tr(st.zh, "Open a folder to edit workspace settings.", "请先打开文件夹，再编辑工作区设置。"), now_ms); }
    }
    if ui.was_clicked(eid_dens_card) { app_controller::set_density(st, ide_state::DENSITY_COMFORTABLE); }
    if ui.was_clicked(eid_dens_cmp) { app_controller::set_density(st, ide_state::DENSITY_COMPACT); }
    if ui.was_clicked(eid_startup) { app_controller::set_welcome_startup(st, !st.show_welcome_startup, true); }
    for i in 3 {
        if ui.was_clicked(kui_ui::eid_index(eid_theme, i)) { app_controller::change_theme(st, i as! i32); }
        if ui.was_clicked(kui_ui::eid_index(eid_zoom, i)) {
            app_controller::set_ui_scale(st, ide_state::scale_step(st.ui_scale_percent, (i as! i32) - 1));
            ui.request_animation_frame();
        }
    }
    if ui.was_clicked(eid_idea) || ui.was_clicked(eid_code) {
        st.kb_recording_id = -1;
        app_controller::set_keymap(st, ui.was_clicked(eid_idea));
    }
    if ui.was_clicked(kui_ui::eid_hash("toggle-explorer.showOpenEditors")) { st.show_open_editors = !st.show_open_editors; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    if ui.was_clicked(kui_ui::eid_hash("toggle-notifications.doNotDisturb")) { st.notif_dnd = !st.notif_dnd; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    if ui.was_clicked(kui_ui::eid_hash("toggle-workbench.statusBar.branch")) { st.sb_show_branch = !st.sb_show_branch; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    if ui.was_clicked(kui_ui::eid_hash("toggle-workbench.statusBar.problems")) { st.sb_show_problems = !st.sb_show_problems; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    if ui.was_clicked(kui_ui::eid_hash("toggle-workbench.statusBar.run")) { st.sb_show_run = !st.sb_show_run; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    if ui.was_clicked(kui_ui::eid_hash("toggle-workbench.statusBar.indentation")) { st.sb_show_indent = !st.sb_show_indent; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    if ui.was_clicked(kui_ui::eid_hash("toggle-workbench.statusBar.encoding")) { st.sb_show_encoding = !st.sb_show_encoding; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    if ui.was_clicked(kui_ui::eid_hash("toggle-workbench.statusBar.eol")) { st.sb_show_eol = !st.sb_show_eol; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    if ui.was_clicked(kui_ui::eid_hash("toggle-workbench.statusBar.language")) { st.sb_show_lang = !st.sb_show_lang; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    if ui.was_clicked(eid_right) { app_controller::move_primary_sidebar(st, false); }
    if ui.was_clicked(eid_status) { st.status_bar_visible = !st.status_bar_visible; st.workspace_dirty = true; }
    for i in delays.len {
        if ui.was_clicked(kui_ui::eid_index(eid_delay, i)) {
            st.auto_save_delay_ms = delays[i];
            mark_settings_changed(st);
        }
    }
    if st.settings_mode == ide_state::SETTINGS_CLOSED || ui.was_clicked(eid_scope_u) || ui.was_clicked(eid_scope_w) || ui.was_clicked(eid_search) ||
       ui.was_clicked(eid_clear) || ui.was_clicked(eid_mod_btn) { app_controller::close_file_icon_picker(st); }
    handle_file_icon_choice(ui, st, eid_file_icons, now_ms);
    if ui.was_clicked(eid_lang) {
        app_controller::cycle_display_language(st, ui, now_ms);
    }
    if ui.was_clicked(eid_fs_dec) {
        st.editor_font_size = ide_state::clamp_editor_font_size(st.editor_font_size - 1);
        mark_settings_changed(st);
    }
    if ui.was_clicked(eid_fs_inc) {
        st.editor_font_size = ide_state::clamp_editor_font_size(st.editor_font_size + 1);
        mark_settings_changed(st);
    }
    if ui.was_clicked(eid_tab2) { st.editor_tab_size = 2; mark_settings_changed(st); }
    if ui.was_clicked(eid_tab4) { st.editor_tab_size = 4; mark_settings_changed(st); }
    if ui.was_clicked(eid_tab8) { st.editor_tab_size = 8; mark_settings_changed(st); }
    if ui.was_clicked(eid_ln_off) { st.editor_line_numbers = ide_state::LN_OFF; mark_settings_changed(st); }
    if ui.was_clicked(eid_ln_on) { st.editor_line_numbers = ide_state::LN_ON; mark_settings_changed(st); }
    if ui.was_clicked(eid_ln_rel) { st.editor_line_numbers = ide_state::LN_RELATIVE; mark_settings_changed(st); }
    if ui.was_clicked(eid_wrap) { st.editor_word_wrap = !st.editor_word_wrap; mark_settings_changed(st); }
    if ui.was_clicked(eid_fmtsave) { st.editor_format_on_save = !st.editor_format_on_save; mark_settings_changed(st); }
    if ui.was_clicked(eid_autosave) { st.auto_save = !st.auto_save; mark_settings_changed(st); }
    if ui.was_clicked(eid_minimap) { st.editor_minimap = !st.editor_minimap; mark_settings_changed(st); }
    if ui.was_clicked(eid_crumbs) { st.breadcrumbs_enabled = !st.breadcrumbs_enabled; mark_settings_changed(st); }
    if ui.was_clicked(eid_modal_op) { st.settings_use_modal = !st.settings_use_modal; st.prefs_dirty = true; }
    if ui.was_clicked(eid_peek) { st.sidebar_hover_peek = !st.sidebar_hover_peek; st.prefs_dirty = true; }
    if ui.was_clicked(eid_motion) { st.reduced_motion = !st.reduced_motion; st.prefs_dirty = true; }
    if ui.was_clicked(eid_autoupd) { st.auto_check_updates = !st.auto_check_updates; st.prefs_dirty = true; }
    if ui.was_clicked(eid_sh_zsh) || ui.was_clicked(eid_sh_bash) || ui.was_clicked(eid_sh_sh) {
        let shell = if ui.was_clicked(eid_sh_sh) { "/bin/sh" } else if ui.was_clicked(eid_sh_bash) { "/bin/bash" } else { "/bin/zsh" };
        let _ = app_controller::choose_shell(st, shell, now_ms);
    }

    let q = st.settings_search[..];
    let mod_only = q == "@modified";
    let filtering = q.len > 0 && !mod_only;
    let sec = st.settings_section;

    // Clean Rust KStudio Settings Header (icon-only right actions, User/Workspace scope bar below search!)
    kense_motion::register_warm_tooltip(ui, eid_mod_btn, kense_theme::tr(st.zh, "Filter Modified Settings (@modified)", "仅显示已修改设置 (@modified)"), 0);
    kense_motion::register_warm_tooltip(ui, eid_reset, kense_theme::tr(st.zh, "Reset All Settings to Defaults", "恢复全部默认设置"), 0);
    kense_motion::register_warm_tooltip(ui, eid_open_js, kense_theme::tr(st.zh, "Open Settings (JSON)", "打开 JSON 设置"), 0);
    kense_motion::register_warm_tooltip(ui, eid_to_tab, if is_modal { kense_theme::tr(st.zh, "Open in Editor Tab", "在编辑器标签页中打开") } else { kense_theme::tr(st.zh, "Open as Modal", "以弹窗打开") }, 0);

    let header = kui_ui::div(ui)
        .w_full().h(38.0).px_pad(16.0).bg(p.bg_chrome).border_b_1().border_color(p.border)
        .flex_row().items_center().justify_between()
        .child(
            kui_ui::div(ui).flex_row().items_center().gap(8.0)
                .child(kui::pro_icon(ui, kui::ProIcon.Settings, 15.0, p.ink_secondary))
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Advanced Settings", "高级设置")).text_size(14.0).font_semibold().text_color(p.ink))
        )
        .child(
            kui_ui::div(ui).flex_row().items_center().gap(4.0)
                .child(
                    kui_ui::div(ui).id_u64(eid_open_js).size(26.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.Code, 14.0, p.ink_muted))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_reset).size(26.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.Refresh, 13.5, p.ink_muted))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_to_tab).size(26.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.SidebarRight, 13.5, p.ink_muted))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_close).size(26.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active)
                        .flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.Close, 13.5, p.ink_muted))
                )
        );

    // Search bar with inline @modified funnel + User / Workspace underline scope tabs below (Rust 11_settings_editor.png!)
    let search_focused = st.active_input == app_controller::INPUT_SETTINGS_SEARCH;
    let caret_on = kense_motion::caret_visible(now_ms);
    let sel_scope_eid = if st.settings_scope == 1 { eid_scope_w } else { eid_scope_u };

    let search_bar = kui_ui::div(ui)
        .w_full().px_pad(18.0).pt(12.0).border_b_1().border_color(p.border).flex_col().gap(8.0)
        .child(
            kui_ui::div(ui)
                .id_u64(eid_search).w_full().h(34.0).pl(10.0).pr(6.0).rounded(7.0).cursor_text()
                .bg(p.bg_composer_in)
                .border_1().border_color(if search_focused { p.brand_blue } else { p.border_strong })
                .flex_row().items_center().justify_between().gap(8.0)
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(8.0).flex_1()
                        .child(kui::pro_icon(ui, kui::ProIcon.Search, 14.0, p.ink_muted))
                        .child(
                            kense_theme::field_content(ui, q, kense_theme::tr(st.zh, "Search settings", "搜索设置"), search_focused && caret_on, 13.0, p.ink, p.ink_muted)
                        )
                )
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(3.0).flex_none()
                        .child(
                            if q.len > 0 {
                                kui_ui::div(ui).id_u64(eid_clear).size(22.0).rounded(4.0).cursor_pointer().hover_bg(p.bg_hover)
                                    .flex_row().items_center().justify_center()
                                    .child(kui::pro_icon(ui, kui::ProIcon.Close, 11.5, p.ink_muted))
                            } else {
                                kui_ui::div(ui).hidden()
                            }
                        )
                        .child(
                            kui_ui::div(ui).id_u64(eid_mod_btn).size(22.0).rounded(4.0).cursor_pointer()
                                .bg(if mod_only { p.brand_blue.with_alpha(0.18) } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                                .flex_row().items_center().justify_center()
                                .child(kui::pro_icon(ui, kui::ProIcon.Filter, 12.0, if mod_only { p.brand_blue } else { p.ink_muted }))
                        )
                )
        )
        .child(
            kui_ui::div(ui).id_u64(eid_scope_srf).relative().h(28.0).flex_row().items_center().gap(16.0)
                .child(kui::pro_underline_indicator(ui, eid_scope_srf, sel_scope_eid, 2.0, p.brand_blue))
                .child(
                    kui_ui::div(ui).id_u64(eid_scope_u).h(28.0).cursor_pointer().flex_row().items_center()
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "User", "用户")).text_size(12.5).font_medium().text_color(if st.settings_scope == 0 { p.ink } else { p.ink_muted }))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_scope_w).h(28.0).cursor_pointer().flex_row().items_center()
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Workspace", "工作区")).text_size(12.5).font_medium().text_color(if st.settings_scope == 1 { p.ink } else { p.ink_muted }))
                )
        );

    var schema_error_count: u8[>..] = [];
    format(schema_error_count, st.settings_schema_errors);
    var schema_notice_text: u8[>..] = [];
    if st.zh { schema_notice_text.append(str("设置 JSON 有 ", schema_error_count[..], " 个类型错误，已保留原配置")); }
    else { schema_notice_text.append(str("Settings JSON has ", schema_error_count[..], " type error(s). Existing configuration was kept.")); }
    let schema_notice = if st.settings_schema_errors > 0 {
        kui_ui::div(ui).w_full().px_pad(18.0).py_pad(7.0).bg(p.amber.with_alpha(0.12)).border_b_1().border_color(p.amber.with_alpha(0.35))
            .child(kui_ui::text_el(ui, schema_notice_text[..]).text_size(12.0).text_color(p.amber))
    } else {
        kui_ui::div(ui).hidden()
    };

    // Left TOC tree (190px) with sliding `pro_pill_indicator`
    let sel_toc_eid = if !filtering && !mod_only { kui_ui::eid_index(eid_toc_base, sec) } else { 0 };
    var toc = kui_ui::div(ui)
        .id_u64(eid_toc_srf).relative()
        .w(if st.win_lw < 780.0 { 138.0 } else { 190.0 }).h_full().flex_none().overflow_y_scroll().border_r_1().border_color(p.border)
        .p(10.0).flex_col().gap(3.0);
    if sel_toc_eid != 0 {
        toc = toc.child(kui::pro_pill_indicator(ui, eid_toc_srf, sel_toc_eid, 6.0, p.bg_active, kgpui::transparent_black(), false));
    }
    for ti in 0..7 {
        let lbl = if ti == 0 { kense_theme::tr(st.zh, "Commonly Used", "常用设置") }
            else if ti == 1 { kense_theme::tr(st.zh, "Text Editor", "文本编辑器") }
            else if ti == 2 { kense_theme::tr(st.zh, "Workbench", "工作台") }
            else if ti == 3 { kense_theme::tr(st.zh, "Terminal", "终端") }
            else if ti == 4 { kense_theme::tr(st.zh, "K Toolchain", "K 工具链") }
            else if ti == 5 { kense_theme::tr(st.zh, "Application", "应用程序") }
            else { kense_theme::tr(st.zh, "Keyboard Shortcuts", "键盘快捷键") };
        let active = !filtering && !mod_only && sec == (ti as! i32);
        toc = toc.child(
            kui_ui::div(ui)
                .id_u64(kui_ui::eid_index(eid_toc_base, ti))
                .w_full().h(30.0).px_pad(10.0).rounded(6.0).cursor_pointer()
                .hover_bg(p.bg_hover).flex_row().items_center()
                .child(kui_ui::text_el(ui, lbl).text_size(13.0).font_medium().text_color(if active { p.ink } else { p.ink_secondary }))
        );
    }

    // Right settings list
    let list_id = kui_ui::eid_child(kui_ui::eid_index(kui_ui::eid_hash("kstudio-settings-list"), sec), q);
    var items = kui_ui::div(ui).id_u64(list_id).flex_1().h_full().overflow_y_scroll().p(16.0).flex_col().gap(4.0);

    var fs_str: u8[..16] = "";
    format(fs_str, st.editor_font_size);
    fs_str.append(" px");

    // 1. Theme (Common + Workbench)
    let common = !mod_only && !filtering && sec == ide_state::SETTINGS_SEC_COMMON;
    let workbench = !mod_only && !filtering && sec == ide_state::SETTINGS_SEC_WORKBENCH;
    let mod_theme = st.theme_mode != ide_state::THEME_SYSTEM || st.active_color_theme.valid;
    if (mod_only && mod_theme) || common || workbench ||
       (filtering && ci_match("workbench.colorTheme appearance dark light system 外观 主题 跟随系统 深色 浅色", q)) {
        var ctrl = kui_ui::div(ui).flex_row().items_center().gap(4.0).flex_none();
        for mode in [ide_state::THEME_SYSTEM, ide_state::THEME_LIGHT, ide_state::THEME_DARK] {
            ctrl = ctrl.child(choice_button(ui, kui_ui::eid_index(eid_theme, mode),
                settings_menu::theme_label(st.zh, mode), st.theme_mode == mode && !st.active_color_theme.valid));
        }
        items = items.child(setting_row_shell(ui, st, p, "set-row-theme", "workbench.colorTheme",
            kense_theme::tr(st.zh, "Color Theme", "颜色主题"),
            kense_theme::tr(st.zh, "Follow the system or choose a fixed appearance.", "跟随系统外观，或固定为浅色或深色。"),
            mod_theme, now_ms, ctrl));
    }
    if (mod_only && st.ui_scale_percent != 100) || common || workbench ||
       (filtering && ci_match("window.zoomPercent ui scale interface zoom 界面缩放 放大 缩小", q)) {
        let ctrl = kui_ui::div(ui).flex_row().items_center().gap(4.0).flex_none()
            .child(choice_button(ui, kui_ui::eid_index(eid_zoom, 0), "−"))
            .child(choice_button(ui, kui_ui::eid_index(eid_zoom, 1), str(st.ui_scale_percent, "%")))
            .child(choice_button(ui, kui_ui::eid_index(eid_zoom, 2), "+"));
        items = items.child(setting_row_shell(ui, st, p, "set-row-zoom", "window.zoomPercent",
            kense_theme::tr(st.zh, "Interface Zoom", "界面缩放"),
            kense_theme::tr(st.zh, "Scale the whole window (80–150%). Click the value to reset.", "缩放整个窗口（80–150%），点击百分比恢复 100%。"),
            st.ui_scale_percent != 100, now_ms, ctrl));
    }
    if (mod_only && !st.idea_keymap) || common || (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_KEYBINDINGS) ||
       (filtering && ci_match("workbench.keymap keyboard shortcuts idea vscode 快捷键方案 键盘", q)) {
        let ctrl = kui_ui::div(ui).flex_row().items_center().gap(4.0).flex_none()
            .child(choice_button(ui, eid_idea, "IntelliJ IDEA", st.idea_keymap))
            .child(choice_button(ui, eid_code, "VS Code", !st.idea_keymap));
        items = items.child(setting_row_shell(ui, st, p, "set-row-keymap", "workbench.keymap",
            kense_theme::tr(st.zh, "Keymap", "快捷键方案"),
            kense_theme::tr(st.zh, "Custom bindings take precedence in both keymaps.", "切换方案后仍优先使用自定义快捷键。"),
            !st.idea_keymap, now_ms, ctrl));
    }

    let user_icons = st.settings_scope == 0;
    let icons_on = if user_icons { st.user_editor.file_icons_enabled } else { st.file_icons_enabled };
    let icon_id = if user_icons { st.user_editor.icon_theme_id[..] } else { st.file_icon_theme_id[..] };
    let mod_icons = if user_icons { !icons_on || icon_id != kense_storage::DEFAULT_FILE_ICON_THEME } else { st.workspace_icon_override };
    if (mod_only && mod_icons) || (!mod_only && !filtering && (sec == ide_state::SETTINGS_SEC_COMMON || sec == ide_state::SETTINGS_SEC_WORKBENCH)) ||
       (filtering && ci_match("workbench.iconTheme file icon theme folder material-icon-theme 文件图标主题 文件夹", q)) {
        let count = installed_icons::theme_count();
        let index = if icons_on { installed_icons::theme_index(icon_id) } else { -1 };
        let none = kense_theme::tr(st.zh, "None", "无");
        let label = if !icons_on { none } else if index >= 0 { installed_icons::theme_label(index) } else { "Material" };
        var ctrl = kui_ui::div(ui).id_u64(eid_file_icons).max_w(180.0).h(28.0).px_pad(11.0).rounded(6.0).cursor_pointer()
            .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border_strong).flex_row().items_center().gap(6.0)
            .child(kui_ui::text_el(ui, label).text_size(12.5).font_medium().text_color(p.ink).truncate());
        if count > 0 {
            ctrl = ctrl.child(kui::pro_icon(ui, if st.file_icon_picker_open { kui::ProIcon.ChevronUp } else { kui::ProIcon.ChevronDown }, 11.0, p.ink_muted));
        }
        let desc = if st.file_icon_picker_open {
            kense_theme::tr(st.zh, "Use Up or Down to preview, Enter to apply, Esc to cancel.", "用上下键预览，Enter 确认，Esc 取消。")
        } else if icons_on && index >= 0 && installed_icons::loading(icon_id) {
            kense_theme::tr(st.zh, "Loading file icons…", "正在加载文件图标…")
        } else if icons_on && index >= 0 && installed_icons::load_failed(icon_id) {
            kense_theme::tr(st.zh, "Could not load this theme. Using Material.", "图标主题加载失败，暂时使用 Material。")
        } else if icons_on && index < 0 && icon_id != kense_storage::DEFAULT_FILE_ICON_THEME {
            kense_theme::tr(st.zh, "Theme unavailable. Using Material until it is installed.", "所选主题不可用，暂时使用 Material。")
        } else if user_icons && st.workspace_icon_override {
            kense_theme::tr(st.zh, "The current workspace overrides this preference.", "当前工作区已单独设置图标主题。")
        } else if count > 0 {
            kense_theme::tr(st.zh, "Choose a theme for file and folder icons.", "选择文件和文件夹的图标主题。")
        } else {
            kense_theme::tr(st.zh, "Show or hide Material file and folder icons.", "显示或隐藏 Material 文件和文件夹图标。")
        };
        items = items.child(setting_row_shell(
            ui, st, p, "set-row-file-icons", "workbench.iconTheme",
            kense_theme::tr(st.zh, "File Icon Theme", "文件图标主题"), desc, mod_icons, now_ms, ctrl,
        ));
        if st.file_icon_picker_open {
            let list_id = kui_ui::eid_hash("kense-set-file-icon-list");
            if st.file_icon_reveal {
                // Six full rows fit in the scroll pane. Preserve pointer scrolling
                // between keyboard moves, including when the active row is offscreen.
                let scroll .= ui.state_of(list_id);
                let top = (st.file_icon_focus as! f32) * 28.0;
                if top < scroll.scroll_y { scroll.scroll_y = top; }
                else if top > scroll.scroll_y + 140.0 { scroll.scroll_y = top - 140.0; }
                st.file_icon_reveal = false;
            }
            var choices = kui_ui::div(ui).id_u64(list_id)
                .w_full().max_h(184.0).flex_none().overflow_y_scroll().flex_col()
                .p(5.0).rounded(7.0).bg(p.bg_card).border_1().border_color(p.border_strong)
                .child(file_icon_option(ui, p, "", none, !icons_on, st.file_icon_focus == 0))
                .child(file_icon_option(ui, p, kense_storage::DEFAULT_FILE_ICON_THEME, "Material", icons_on && index < 0, st.file_icon_focus == 1));
            for i in count {
                choices = choices.child(file_icon_option(ui, p, installed_icons::theme_id(i), installed_icons::theme_label(i), i == index, st.file_icon_focus == i + 2));
            }
            items = items.child(choices);
        }
    } else { app_controller::close_file_icon_picker(st); }

    // 1b. Layout Density (Common + Workbench): Floating Cards vs Compact Seams
    let mod_dens = st.layout_density != ide_state::DENSITY_COMFORTABLE;
    if (mod_only && mod_dens) || (!mod_only && !filtering && (sec == ide_state::SETTINGS_SEC_COMMON || sec == ide_state::SETTINGS_SEC_WORKBENCH)) ||
       (filtering && ci_match("window.density.layout floating compact cards 密度 卡片 紧凑", q)) {
        let ctrl = kui_ui::div(ui).flex_row().items_center().gap(4.0)
            .child(
                kui_ui::div(ui).id_u64(eid_dens_card).h(26.0).px_pad(9.0).rounded(6.0).cursor_pointer()
                    .bg(if st.layout_density == ide_state::DENSITY_COMFORTABLE { p.brand_blue } else { p.bg_card })
                    .border_1().border_color(p.border_strong).flex_row().items_center()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Cards", "卡片")).text_size(12.0).text_color(if st.layout_density == ide_state::DENSITY_COMFORTABLE { p.white } else { p.ink }))
            )
            .child(
                kui_ui::div(ui).id_u64(eid_dens_cmp).h(26.0).px_pad(9.0).rounded(6.0).cursor_pointer()
                    .bg(if st.layout_density == ide_state::DENSITY_COMPACT { p.brand_blue } else { p.bg_card })
                    .border_1().border_color(p.border_strong).flex_row().items_center()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Compact", "紧凑")).text_size(12.0).text_color(if st.layout_density == ide_state::DENSITY_COMPACT { p.white } else { p.ink }))
            );
        items = items.child(setting_row_shell(
            ui, st, p, "set-row-dens", "window.density.layout",
            kense_theme::tr(st.zh, "Workbench Density", "工作台界面密度"),
            kense_theme::tr(st.zh, "Switch between floating rounded cards and compact 1px seam layout.", "在悬浮圆角卡片布局与紧凑 1px 分割线布局之间切换。"),
            mod_dens, now_ms, ctrl,
        ));
    }

    // 2. Editor Font Size (Common + Editor)
    let mod_fs = st.editor_font_size != 14;
    if (mod_only && mod_fs) || (!mod_only && !filtering && (sec == ide_state::SETTINGS_SEC_COMMON || sec == ide_state::SETTINGS_SEC_EDITOR)) ||
       (filtering && ci_match("editor.fontSize font 字体 字号", q)) {
        let ctrl = kui_ui::div(ui).flex_row().items_center().gap(6.0)
            .child(kui_ui::div(ui).id_u64(eid_fs_dec).size(26.0).rounded(6.0).cursor_pointer().bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border_strong).flex_row().items_center().justify_center().child(kui_ui::text_el(ui, "-").text_size(14.0).font_bold().text_color(p.ink)))
            .child(kui_ui::text_el(ui, fs_str[..]).text_size(12.5).font_medium().text_color(p.ink))
            .child(kui_ui::div(ui).id_u64(eid_fs_inc).size(26.0).rounded(6.0).cursor_pointer().bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border_strong).flex_row().items_center().justify_center().child(kui_ui::text_el(ui, "+").text_size(14.0).font_bold().text_color(p.ink)));
        items = items.child(setting_row_shell(
            ui, st, p, "set-row-fs", "editor.fontSize",
            kense_theme::tr(st.zh, "Font Size", "编辑器字号"),
            kense_theme::tr(st.zh, "Controls the font size in pixels (11–22).", "控制代码编辑器等宽字体大小（11–22 px）。"),
            mod_fs, now_ms, ctrl,
        ));
    }

    // 3. Tab Size (Common + Editor)
    let mod_tab = st.editor_tab_size != 4;
    if (mod_only && mod_tab) || (!mod_only && !filtering && (sec == ide_state::SETTINGS_SEC_COMMON || sec == ide_state::SETTINGS_SEC_EDITOR)) ||
       (filtering && ci_match("editor.tabSize indent spaces 缩进", q)) {
        let ctrl = kui_ui::div(ui).flex_row().items_center().gap(4.0)
            .child(kui_ui::div(ui).id_u64(eid_tab2).h(26.0).px_pad(10.0).rounded(6.0).cursor_pointer().bg(if st.editor_tab_size == 2 { p.brand_blue } else { p.bg_card }).border_1().border_color(p.border_strong).flex_row().items_center().child(kui_ui::text_el(ui, "2").text_size(12.5).text_color(if st.editor_tab_size == 2 { p.white } else { p.ink })))
            .child(kui_ui::div(ui).id_u64(eid_tab4).h(26.0).px_pad(10.0).rounded(6.0).cursor_pointer().bg(if st.editor_tab_size == 4 { p.brand_blue } else { p.bg_card }).border_1().border_color(p.border_strong).flex_row().items_center().child(kui_ui::text_el(ui, "4").text_size(12.5).text_color(if st.editor_tab_size == 4 { p.white } else { p.ink })))
            .child(kui_ui::div(ui).id_u64(eid_tab8).h(26.0).px_pad(10.0).rounded(6.0).cursor_pointer().bg(if st.editor_tab_size == 8 { p.brand_blue } else { p.bg_card }).border_1().border_color(p.border_strong).flex_row().items_center().child(kui_ui::text_el(ui, "8").text_size(12.5).text_color(if st.editor_tab_size == 8 { p.white } else { p.ink })));
        items = items.child(setting_row_shell(
            ui, st, p, "set-row-tab", "editor.tabSize",
            kense_theme::tr(st.zh, "Tab Size", "缩进空格数"),
            kense_theme::tr(st.zh, "Number of spaces inserted when pressing Tab.", "按 Tab 键插入的空格数量。"),
            mod_tab, now_ms, ctrl,
        ));
    }

    // 4. Line Numbers (Editor)
    let mod_ln = st.editor_line_numbers != ide_state::LN_ON;
    if (mod_only && mod_ln) || (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_EDITOR) ||
       (filtering && ci_match("editor.lineNumbers relative 行号", q)) {
        let ctrl = kui_ui::div(ui).flex_row().items_center().gap(4.0)
            .child(kui_ui::div(ui).id_u64(eid_ln_on).h(26.0).px_pad(9.0).rounded(6.0).cursor_pointer().bg(if st.editor_line_numbers == ide_state::LN_ON { p.brand_blue } else { p.bg_card }).border_1().border_color(p.border_strong).flex_row().items_center().child(kui_ui::text_el(ui, "On").text_size(12.0).text_color(if st.editor_line_numbers == ide_state::LN_ON { p.white } else { p.ink })))
            .child(kui_ui::div(ui).id_u64(eid_ln_rel).h(26.0).px_pad(9.0).rounded(6.0).cursor_pointer().bg(if st.editor_line_numbers == ide_state::LN_RELATIVE { p.brand_blue } else { p.bg_card }).border_1().border_color(p.border_strong).flex_row().items_center().child(kui_ui::text_el(ui, "Relative").text_size(12.0).text_color(if st.editor_line_numbers == ide_state::LN_RELATIVE { p.white } else { p.ink })))
            .child(kui_ui::div(ui).id_u64(eid_ln_off).h(26.0).px_pad(9.0).rounded(6.0).cursor_pointer().bg(if st.editor_line_numbers == ide_state::LN_OFF { p.brand_blue } else { p.bg_card }).border_1().border_color(p.border_strong).flex_row().items_center().child(kui_ui::text_el(ui, "Off").text_size(12.0).text_color(if st.editor_line_numbers == ide_state::LN_OFF { p.white } else { p.ink })));
        items = items.child(setting_row_shell(
            ui, st, p, "set-row-ln", "editor.lineNumbers",
            kense_theme::tr(st.zh, "Line Numbers", "行号显示"),
            kense_theme::tr(st.zh, "Controls the display of editor line numbers.", "控制编辑器行号模式（开启 / 相对 / 关闭）。"),
            mod_ln, now_ms, ctrl,
        ));
    }

    // 5. Minimap (Common + Editor)
    if (mod_only && !st.editor_minimap) || (!mod_only && !filtering && (sec == ide_state::SETTINGS_SEC_COMMON || sec == ide_state::SETTINGS_SEC_EDITOR)) ||
       (filtering && ci_match("editor.minimap.enabled minimap 缩略图", q)) {
        items = items.child(setting_toggle_row(
            ui, st, p, eid_minimap, "editor.minimap.enabled",
            kense_theme::tr(st.zh, "Minimap", "代码缩略图"),
            kense_theme::tr(st.zh, "Controls whether the right-side code minimap is shown.", "控制编辑器右侧是否显示代码缩略图。"),
            st.editor_minimap, true, now_ms,
        ));
    }

    // 6. Word Wrap (Editor)
    if (mod_only && st.editor_word_wrap) || (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_EDITOR) ||
       (filtering && ci_match("editor.wordWrap wrap 换行", q)) {
        items = items.child(setting_toggle_row(
            ui, st, p, eid_wrap, "editor.wordWrap",
            kense_theme::tr(st.zh, "Word Wrap", "自动换行"),
            kense_theme::tr(st.zh, "Controls how long lines wrap in the editor viewport.", "控制长代码行是否在视口内自动折行。"),
            st.editor_word_wrap, false, now_ms,
        ));
    }

    // 6b. Format on Save (Editor)
    if (mod_only && st.editor_format_on_save) || (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_EDITOR) ||
       (filtering && ci_match("editor.formatOnSave format save 格式化 保存", q)) {
        items = items.child(setting_toggle_row(
            ui, st, p, eid_fmtsave, "editor.formatOnSave",
            kense_theme::tr(st.zh, "Format On Save", "保存时自动格式化"),
            kense_theme::tr(st.zh, "Automatically format the document via LSP or installed Open VSX formatter on save.", "保存时自动调用 LSP 或已安装的 Open VSX 格式化扩展（如 Prettier）。"),
            st.editor_format_on_save, false, now_ms,
        ));
    }

    // 6c. After-delay Auto Save (Editor)
    if (mod_only && st.auto_save) || (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_EDITOR) ||
       (filtering && ci_match("files.autoSave auto save 自动保存", q)) {
        items = items.child(setting_toggle_row(
            ui, st, p, eid_autosave, "files.autoSave",
            kense_theme::tr(st.zh, "Auto Save", "自动保存"),
            kense_theme::tr(st.zh, "Save named files after a short delay when their disk contents are unchanged.", "磁盘内容未变化时，编辑后延迟自动保存已命名文件。"),
            st.auto_save, false, now_ms,
        ));
    }

    if (mod_only && st.auto_save_delay_ms != 1000) || (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_EDITOR) ||
       (filtering && ci_match("files.autoSaveDelay auto save delay 自动保存延迟", q)) {
        var ctrl = kui_ui::div(ui).flex_row().items_center().gap(4.0);
        for i in delays.len {
            ctrl = ctrl.child(choice_button(ui, kui_ui::eid_index(eid_delay, i),
                str(delays[i]), st.auto_save_delay_ms == delays[i]));
        }
        items = items.child(setting_row_shell(ui, st, p, "set-row-delay", "files.autoSaveDelay",
            kense_theme::tr(st.zh, "Auto Save Delay", "自动保存延迟"),
            str(kense_theme::tr(st.zh, "Wait after editing ", "编辑后等待 "), st.auto_save_delay_ms, " ms"),
            st.auto_save_delay_ms != 1000, now_ms, ctrl));
    }
    if (mod_only && st.sidebar_on_right) || workbench ||
       (filtering && ci_match("workbench.sideBar.location sidebar right 侧边栏 主侧栏 靠右", q)) {
        items = items.child(setting_toggle_row(ui, st, p, eid_right, "workbench.sideBar.location",
            kense_theme::tr(st.zh, "Side Bar on Right", "侧栏靠右"),
            kense_theme::tr(st.zh, "Move the activity bar and side bar to the right.", "将活动栏和主侧栏移到窗口右侧。"),
            st.sidebar_on_right, false, now_ms));
    }
    if (mod_only && !st.status_bar_visible) || workbench ||
       (filtering && ci_match("workbench.statusBar.visible status bar 状态栏", q)) {
        items = items.child(setting_toggle_row(ui, st, p, eid_status, "workbench.statusBar.visible",
            kense_theme::tr(st.zh, "Status Bar", "状态栏"),
            kense_theme::tr(st.zh, "Show the status bar below the editor.", "在编辑区下方显示状态栏。"),
            st.status_bar_visible, true, now_ms));
    }

    // 7. Breadcrumbs (Common + Workbench)
    if (mod_only && !st.breadcrumbs_enabled) || (!mod_only && !filtering && (sec == ide_state::SETTINGS_SEC_COMMON || sec == ide_state::SETTINGS_SEC_WORKBENCH)) ||
       (filtering && ci_match("breadcrumbs.enabled path symbol 面包屑", q)) {
        items = items.child(setting_toggle_row(
            ui, st, p, eid_crumbs, "breadcrumbs.enabled",
            kense_theme::tr(st.zh, "Breadcrumbs", "路径面包屑"),
            kense_theme::tr(st.zh, "Show file path & active symbol breadcrumb bar above editor.", "在编辑器顶部显示文件路径与当前符号导航条。"),
            st.breadcrumbs_enabled, true, now_ms,
        ));
    }

    // 7b. Show Welcome on Startup (Workbench)
    if (mod_only && !st.show_welcome_startup) || (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_WORKBENCH) ||
       (filtering && ci_match("workbench.startupEditor welcome 欢迎 启动", q)) {
        items = items.child(setting_toggle_row(
            ui, st, p, eid_startup, "workbench.startupEditor",
            kense_theme::tr(st.zh, "Show Welcome Page on Startup", "启动时显示欢迎页"),
            kense_theme::tr(st.zh, "Show the IDE Welcome & Walkthrough tab when no file is open.", "无打开文件时展示 IDE 欢迎页与快速上手清单。"),
            st.show_welcome_startup, true, now_ms,
        ));
    }

    // 8. Modal Settings Editor (Workbench)
    if (mod_only && !st.settings_use_modal) || (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_WORKBENCH) ||
       (filtering && ci_match("workbench.editor.useModal modal tab 弹窗", q)) {
        items = items.child(setting_toggle_row(
            ui, st, p, eid_modal_op, "workbench.editor.useModal",
            kense_theme::tr(st.zh, "Open Settings as Modal", "以居中弹窗打开设置"),
            kense_theme::tr(st.zh, "Open Settings in a centered modal overlay by default.", "默认以居中 Modal Editor 方式打开设置页（关闭则直接作为编辑器 Tab 打开）。"),
            st.settings_use_modal, true, now_ms,
        ));
    }

    // 9. ActivityBar Hover-Peek (Workbench)
    if (mod_only && !st.sidebar_hover_peek) || (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_WORKBENCH) ||
       (filtering && ci_match("workbench.sideBar.hoverPeek peek 侧边栏 悬浮", q)) {
        items = items.child(setting_toggle_row(
            ui, st, p, eid_peek, "workbench.sideBar.hoverPeek",
            kense_theme::tr(st.zh, "ActivityBar Hover-Peek", "ActivityBar 移入滑出侧边栏"),
            kense_theme::tr(st.zh, "Slide out a temporary floating sidebar when hovering the ActivityBar while collapsed.", "侧边栏折叠时，鼠标移入左侧 ActivityBar 自动滑出临时悬浮侧边栏。"),
            st.sidebar_hover_peek, true, now_ms,
        ));
    }

    // 10. Reduced Motion (Workbench + Application)
    if (mod_only && st.reduced_motion) || (!mod_only && !filtering && (sec == ide_state::SETTINGS_SEC_WORKBENCH || sec == ide_state::SETTINGS_SEC_APP)) ||
       (filtering && ci_match("workbench.reduceMotion motion animation 动效", q)) {
        items = items.child(setting_toggle_row(
            ui, st, p, eid_motion, "workbench.reduceMotion",
            kense_theme::tr(st.zh, "Reduced Motion", "减弱动态效果"),
            kense_theme::tr(st.zh, "Disable spring animations and theme reveal wipe.", "关闭弹性过渡动画与主题擦除动效。"),
            st.reduced_motion, false, now_ms,
        ));
    }

    // 11. Terminal Default Shell (Terminal + Common)
    let shell = if st.settings_scope == 0 { st.user_shell[..] } else { st.terminal_shell[..] };
    let mod_sh = shell != "/bin/zsh";
    if (mod_only && mod_sh) || (!mod_only && !filtering && (sec == ide_state::SETTINGS_SEC_TERMINAL || sec == ide_state::SETTINGS_SEC_COMMON)) ||
       (filtering && ci_match("terminal.integrated.shell terminal.integrated.defaultShell zsh bash sh 终端", q)) {
        let ctrl = kui_ui::div(ui).flex_row().items_center().gap(4.0)
            .child(kui_ui::div(ui).id_u64(eid_sh_zsh).h(26.0).px_pad(9.0).rounded(6.0).cursor_pointer().bg(if shell == "/bin/zsh" { p.brand_blue } else { p.bg_card }).border_1().border_color(p.border_strong).flex_row().items_center().child(kui_ui::text_el(ui, "zsh").text_size(12.0).text_color(if shell == "/bin/zsh" { p.white } else { p.ink })))
            .child(kui_ui::div(ui).id_u64(eid_sh_bash).h(26.0).px_pad(9.0).rounded(6.0).cursor_pointer().bg(if shell == "/bin/bash" { p.brand_blue } else { p.bg_card }).border_1().border_color(p.border_strong).flex_row().items_center().child(kui_ui::text_el(ui, "bash").text_size(12.0).text_color(if shell == "/bin/bash" { p.white } else { p.ink })))
            .child(kui_ui::div(ui).id_u64(eid_sh_sh).h(26.0).px_pad(9.0).rounded(6.0).cursor_pointer().bg(if shell == "/bin/sh" { p.brand_blue } else { p.bg_card }).border_1().border_color(p.border_strong).flex_row().items_center().child(kui_ui::text_el(ui, "sh").text_size(12.0).text_color(if shell == "/bin/sh" { p.white } else { p.ink })));
        items = items.child(setting_row_shell(
            ui, st, p, "set-row-sh", "terminal.integrated.shell",
            kense_theme::tr(st.zh, "Default Shell", "默认终端 Shell"),
            if st.settings_scope == 1 && !st.workspace_trusted { kense_theme::tr(st.zh, "Workspace shell requires trust.", "仅受信任的工作区可指定终端。") }
            else { kense_theme::tr(st.zh, "Shell executable launched inside new PTY terminals.", "新建交互式 PTY 终端时启动的 Shell 程序。") },
            mod_sh, now_ms, ctrl,
        ));
    }

    if workbench || (mod_only && st.show_open_editors != false) ||
       (filtering && ci_match("explorer.showOpenEditors Open Editors 打开的编辑器 在资源管理器中列出打开的文件。", q)) {
        items = items.child(setting_toggle_row(ui, st, p, kui_ui::eid_hash("toggle-explorer.showOpenEditors"), "explorer.showOpenEditors",
            kense_theme::tr(st.zh, "Open Editors", "打开的编辑器"),
            kense_theme::tr(st.zh, "Show open files in Explorer.", "在资源管理器中列出打开的文件。"), st.show_open_editors, false, now_ms));
    }
    if (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_APP) || (mod_only && st.notif_dnd != false) ||
       (filtering && ci_match("notifications.doNotDisturb Do Not Disturb 通知免打扰 隐藏非错误通知的弹窗。", q)) {
        items = items.child(setting_toggle_row(ui, st, p, kui_ui::eid_hash("toggle-notifications.doNotDisturb"), "notifications.doNotDisturb",
            kense_theme::tr(st.zh, "Do Not Disturb", "通知免打扰"),
            kense_theme::tr(st.zh, "Suppress non-error notification banners.", "隐藏非错误通知的弹窗。"), st.notif_dnd, false, now_ms));
    }
    if workbench || (mod_only && st.sb_show_branch != true) ||
       (filtering && ci_match("workbench.statusBar.branch Git Branch and Sync Git 分支与同步 在状态栏中显示此项（可用时）。", q)) {
        items = items.child(setting_toggle_row(ui, st, p, kui_ui::eid_hash("toggle-workbench.statusBar.branch"), "workbench.statusBar.branch",
            kense_theme::tr(st.zh, "Git Branch and Sync", "Git 分支与同步"),
            kense_theme::tr(st.zh, "Show in the status bar when available.", "在状态栏中显示此项（可用时）。"), st.sb_show_branch, true, now_ms));
    }
    if workbench || (mod_only && st.sb_show_problems != true) ||
       (filtering && ci_match("workbench.statusBar.problems Problem Counts 错误与警告计数 在状态栏中显示此项（可用时）。", q)) {
        items = items.child(setting_toggle_row(ui, st, p, kui_ui::eid_hash("toggle-workbench.statusBar.problems"), "workbench.statusBar.problems",
            kense_theme::tr(st.zh, "Problem Counts", "错误与警告计数"),
            kense_theme::tr(st.zh, "Show in the status bar when available.", "在状态栏中显示此项（可用时）。"), st.sb_show_problems, true, now_ms));
    }
    if workbench || (mod_only && st.sb_show_run != true) ||
       (filtering && ci_match("workbench.statusBar.run Run and Toolchain 运行与 K 工具链 在状态栏中显示此项（可用时）。", q)) {
        items = items.child(setting_toggle_row(ui, st, p, kui_ui::eid_hash("toggle-workbench.statusBar.run"), "workbench.statusBar.run",
            kense_theme::tr(st.zh, "Run and Toolchain", "运行与 K 工具链"),
            kense_theme::tr(st.zh, "Show in the status bar when available.", "在状态栏中显示此项（可用时）。"), st.sb_show_run, true, now_ms));
    }
    if workbench || (mod_only && st.sb_show_indent != true) ||
       (filtering && ci_match("workbench.statusBar.indentation Indentation 缩进信息 在状态栏中显示此项（可用时）。", q)) {
        items = items.child(setting_toggle_row(ui, st, p, kui_ui::eid_hash("toggle-workbench.statusBar.indentation"), "workbench.statusBar.indentation",
            kense_theme::tr(st.zh, "Indentation", "缩进信息"),
            kense_theme::tr(st.zh, "Show in the status bar when available.", "在状态栏中显示此项（可用时）。"), st.sb_show_indent, true, now_ms));
    }
    if workbench || (mod_only && st.sb_show_encoding != true) ||
       (filtering && ci_match("workbench.statusBar.encoding File Encoding 文件编码 在状态栏中显示此项（可用时）。", q)) {
        items = items.child(setting_toggle_row(ui, st, p, kui_ui::eid_hash("toggle-workbench.statusBar.encoding"), "workbench.statusBar.encoding",
            kense_theme::tr(st.zh, "File Encoding", "文件编码"),
            kense_theme::tr(st.zh, "Show in the status bar when available.", "在状态栏中显示此项（可用时）。"), st.sb_show_encoding, true, now_ms));
    }
    if workbench || (mod_only && st.sb_show_eol != true) ||
       (filtering && ci_match("workbench.statusBar.eol End of Line 行尾序列 在状态栏中显示此项（可用时）。", q)) {
        items = items.child(setting_toggle_row(ui, st, p, kui_ui::eid_hash("toggle-workbench.statusBar.eol"), "workbench.statusBar.eol",
            kense_theme::tr(st.zh, "End of Line", "行尾序列"),
            kense_theme::tr(st.zh, "Show in the status bar when available.", "在状态栏中显示此项（可用时）。"), st.sb_show_eol, true, now_ms));
    }
    if workbench || (mod_only && st.sb_show_lang != true) ||
       (filtering && ci_match("workbench.statusBar.language Language Mode 语言模式 在状态栏中显示此项（可用时）。", q)) {
        items = items.child(setting_toggle_row(ui, st, p, kui_ui::eid_hash("toggle-workbench.statusBar.language"), "workbench.statusBar.language",
            kense_theme::tr(st.zh, "Language Mode", "语言模式"),
            kense_theme::tr(st.zh, "Show in the status bar when available.", "在状态栏中显示此项（可用时）。"), st.sb_show_lang, true, now_ms));
    }

    for id in preferences::COUNT {
        if !mod_only && !filtering && sec != preferences::section_id(id) { continue; }
        let key = preferences::key(id);
        if filtering && !ci_match(key, q) && !ci_match(preferences::title(id, false), q) &&
           !ci_match(preferences::title(id, true), q) && !ci_match(preferences::description(id, st.zh), q) { continue; }
        let def = preferences::default_on(id);
        if mod_only && app_controller::preference(st, id) == def { continue; }
        let toggle = kui_ui::eid_hash(str("toggle-", key));
        if ui.was_clicked(toggle) {
            app_controller::change_preference(st, id, !app_controller::preference(st, id), now_ms);
        }
        items = items.child(setting_toggle_row(ui, st, p, toggle, key, preferences::title(id, st.zh),
            preferences::description(id, st.zh), app_controller::preference(st, id), def, now_ms));
    }

    if (mod_only && st.hover_delay_ms != 380) || (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_EDITOR) ||
       (filtering && ci_match("editor.hover.delay Hover delay 悬停延迟", q)) {
        let values: i64[5] = [0, 200, 380, 500, 1000];
        var ctrl = kui_ui::div(ui).flex_row().items_center().gap(4.0);
        for i in values.len {
            let button = kui_ui::eid_index(kui_ui::eid_hash("set-hover-delay"), i);
            if ui.was_clicked(button) && st.hover_delay_ms != values[i] {
                st.hover_delay_ms = values[i];
                st.prefs_dirty = true;
                st.appearance_prefs_dirty = true;
            }
            ctrl = ctrl.child(choice_button(ui, button, str(values[i]), st.hover_delay_ms == values[i]));
        }
        items = items.child(setting_row_shell(ui, st, p, "set-row-hover-delay", "editor.hover.delay",
            kense_theme::tr(st.zh, "Hover delay", "悬停延迟"), str(st.hover_delay_ms, " ms"),
            st.hover_delay_ms != 380, now_ms, ctrl));
    }

    if (mod_only && st.terminal_font_size != 0) || (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_TERMINAL) ||
       (filtering && ci_match("terminal.integrated.fontSize Terminal font size 终端字号", q)) {
        let values: i64[5] = [0, 12, 14, 16, 18];
        var ctrl = kui_ui::div(ui).flex_row().items_center().gap(4.0);
        for i in values.len {
            let button = kui_ui::eid_index(kui_ui::eid_hash("set-term-font"), i);
            if ui.was_clicked(button) && st.terminal_font_size != values[i] {
                st.terminal_font_size = values[i];
                st.prefs_dirty = true;
                st.appearance_prefs_dirty = true;
            }
            let size_label = str(values[i]);
            ctrl = ctrl.child(choice_button(ui, button, if i == 0 { kense_theme::tr(st.zh, "Auto", "自动") } else { size_label[..] }, st.terminal_font_size == values[i]));
        }
        let size_desc = str(st.terminal_font_size, " px");
        items = items.child(setting_row_shell(ui, st, p, "set-row-term-font", "terminal.integrated.fontSize",
            kense_theme::tr(st.zh, "Terminal font size", "终端字号"), if st.terminal_font_size == 0 { "12.5 px" } else { size_desc[..] },
            st.terminal_font_size != 0, now_ms, ctrl));
    }

    if workbench || (mod_only && st.panel_align != ide_state::PANEL_ALIGN_CENTER) ||
       (filtering && ci_match("workbench.panel.alignment panel dock 底部面板 对齐", q)) {
        let labels = ["Center", "Left", "Right", "Justify"];
        let labels_zh = ["居中", "左侧", "右侧", "平铺"];
        var ctrl = kui_ui::div(ui).flex_row().items_center().gap(4.0);
        for i in 4 {
            let button = kui_ui::eid_index(kui_ui::eid_hash("set-panel-align"), i);
            if ui.was_clicked(button) {
                st.panel_align = ide_state::stored_panel_align(i);
                st.workspace_dirty = true;
            }
            ctrl = ctrl.child(choice_button(ui, button, if st.zh { labels_zh[i] } else { labels[i] }, st.panel_align == i));
        }
        items = items.child(setting_row_shell(ui, st, p, "set-row-panel-alignment", "workbench.panel.alignment",
            kense_theme::tr(st.zh, "Panel alignment", "底部面板对齐"),
            kense_theme::tr(st.zh, "Extend the panel beneath the sidebar.", "控制底部面板是否延伸到侧栏下方。"),
            st.panel_align != ide_state::PANEL_ALIGN_CENTER, now_ms, ctrl));
    }
    if (mod_only && st.sticky_lines != 3) || (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_EDITOR) ||
       (filtering && ci_match("editor.stickyScroll.maxLineCount sticky depth 粘性滚动 最大行数", q)) {
        var ctrl = kui_ui::div(ui).flex_row().items_center().gap(4.0);
        for i in 1..4 {
            let button = kui_ui::eid_index(kui_ui::eid_hash("set-sticky-lines"), i);
            if ui.was_clicked(button) && st.sticky_lines != i {
                st.sticky_lines = i;
                st.prefs_dirty = true;
                st.appearance_prefs_dirty = true;
            }
            ctrl = ctrl.child(choice_button(ui, button, str(i), st.sticky_lines == i));
        }
        items = items.child(setting_row_shell(ui, st, p, "set-row-sticky-lines", "editor.stickyScroll.maxLineCount",
            kense_theme::tr(st.zh, "Sticky scroll depth", "粘性滚动最大行数"),
            kense_theme::tr(st.zh, "Keep the innermost scopes visible.", "优先显示最内层作用域。"), st.sticky_lines != 3, now_ms, ctrl));
    }
    if (mod_only && st.terminal_profile.len > 0) || (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_TERMINAL) ||
       (filtering && ci_match("terminal.integrated.defaultProfile terminal.integrated.profiles.osx terminal.integrated.profiles.linux 终端配置 环境变量", q)) {
        let button = kui_ui::eid_hash("set-terminal-profile");
        let config = kui_ui::eid_hash("edit-terminal-profile");
        if ui.was_clicked(button) && (st.catalog.shell_count > 0 || st.terminal_profile.len > 0) {
            var next: i64 = 0;
            for i in st.catalog.shell_count { if st.catalog.shells[i].name[..] == st.terminal_profile[..] { next = i + 1; } }
            st.terminal_profile.clear();
            if next < st.catalog.shell_count { st.terminal_profile = st.catalog.shells[next].name; }
            st.prefs_dirty = true;
            st.appearance_prefs_dirty = true;
        }
        if ui.was_clicked(config) || (ui.was_clicked(button) && st.catalog.shell_count == 0) {
            st.settings_scope = 0;
            app_controller::open_settings_json(st, now_ms);
        }
        let ctrl = kui_ui::div(ui).flex_row().items_center().gap(4.0)
            .child(choice_button(ui, button, if st.terminal_profile.len == 0 { kense_theme::tr(st.zh, "Default", "默认") } else { st.terminal_profile[..] }))
            .child(choice_button(ui, config, "JSON"));
        items = items.child(setting_row_shell(ui, st, p, "set-row-terminal-profile", "terminal.integrated.defaultProfile",
            kense_theme::tr(st.zh, "Terminal profile", "终端配置"),
            kense_theme::tr(st.zh, "Cycle profiles for new interactive terminals.", "点击切换新建交互终端的配置。"), st.terminal_profile.len > 0, now_ms, ctrl));
    }
    if (mod_only && st.inspection_profile.len > 0) || (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_EDITOR) ||
       (filtering && ci_match("editor.inspectionProfile editor.inspectionProfiles diagnostics severity 检查规则 诊断级别", q)) {
        let button = kui_ui::eid_hash("set-inspection-profile");
        let config = kui_ui::eid_hash("edit-inspection-profile");
        if ui.was_clicked(button) && (st.catalog.name_count > 0 || st.inspection_profile.len > 0) {
            var next: i64 = 0;
            for i in st.catalog.name_count { if st.catalog.names[i].value[..] == st.inspection_profile[..] { next = i + 1; } }
            st.inspection_profile.clear();
            if next < st.catalog.name_count { st.inspection_profile = st.catalog.names[next].value; }
            st.prefs_dirty = true;
            st.appearance_prefs_dirty = true;
            app_controller::refresh_inspections(st);
        }
        if ui.was_clicked(config) || (ui.was_clicked(button) && st.catalog.name_count == 0) {
            st.settings_scope = 0;
            app_controller::open_settings_json(st, now_ms);
        }
        let ctrl = kui_ui::div(ui).flex_row().items_center().gap(4.0)
            .child(choice_button(ui, button, if st.inspection_profile.len == 0 { kense_theme::tr(st.zh, "Default", "默认") } else { st.inspection_profile[..] }))
            .child(choice_button(ui, config, "JSON"));
        items = items.child(setting_row_shell(ui, st, p, "set-row-inspections", "editor.inspectionProfile",
            kense_theme::tr(st.zh, "Inspection profile", "检查规则配置"),
            kense_theme::tr(st.zh, "Cycle language server diagnostic rules.", "点击切换语言服务诊断规则。"), st.inspection_profile.len > 0, now_ms, ctrl));
    }
    if (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_APP) ||
       (filtering && ci_match("settings sync portable export import 同步 导入 导出", q)) {
        let send = kui_ui::eid_hash("settings-sync-export");
        let receive = kui_ui::eid_hash("settings-sync-import");
        if ui.was_clicked(send) || ui.was_clicked(receive) {
            let ok = app_controller::sync_portable(st, ui.was_clicked(receive));
            app_controller::show_toast(st, if ok { kense_theme::tr(st.zh, "Settings transferred", "已同步设置") }
                else { kense_theme::tr(st.zh, "Check KSTUDIO_SETTINGS_SYNC_DIR and the settings file.", "请检查 KSTUDIO_SETTINGS_SYNC_DIR 和同步文件。") }, now_ms);
        }
        items = items.child(kui_ui::div(ui).w_full().flex_none().flex_row().items_center().gap(6.0).py_pad(10.0)
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Shared folder · KSTUDIO_SETTINGS_SYNC_DIR", "同步目录 · KSTUDIO_SETTINGS_SYNC_DIR")).flex_1().text_size(12.0).text_color(p.ink))
            .child(choice_button(ui, send, kense_theme::tr(st.zh, "Export", "导出")))
            .child(choice_button(ui, receive, kense_theme::tr(st.zh, "Import", "导入"))));
    }

    // 12. K Toolchain info (K Toolchain)
    if (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_TOOLCHAIN) ||
       (filtering && ci_match("klang k verify solver builtin prover 形式化", q)) {
        items = items.child(
            kui_ui::div(ui).w_full().p(12.0).rounded(8.0).bg(p.bg_card).border_1().border_color(p.border)
                .flex_col().gap(6.0)
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "K Toolchain & Formal Verification", "K 工具链与形式化验证")).text_size(13.5).font_semibold().text_color(p.ink))
                .child(kui_ui::text_el(ui, "k verify <file.k> --solver builtin --stats").text_size(12.0).font_mono().text_color(p.brand_blue))
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Runs local `k` compiler diagnostics and SMT proof obligations directly into Problems & Output.", "直接调用本机 `k` 编译器与内置 SMT 证明器，并将结果输出到问题与输出面板。")).text_size(12.0).text_color(p.ink_muted))
        );
    }

    // 13. Display Language & Auto Update (Application + Common)
    let mod_lang = !st.zh;
    if (mod_only && mod_lang) || (!mod_only && !filtering && (sec == ide_state::SETTINGS_SEC_APP || sec == ide_state::SETTINGS_SEC_COMMON)) ||
       (filtering && ci_match("application.language locale chinese english 语言", q)) {
        let ctrl = kui_ui::div(ui).id_u64(eid_lang).h(28.0).px_pad(11.0).rounded(6.0).cursor_pointer()
            .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border_strong)
            .flex_row().items_center().gap(6.0)
            .child(kui::pro_icon(ui, kui::ProIcon.Globe, 13.5, p.ink_muted))
            .child(kui_ui::text_el(ui, app_controller::display_language_name(st)).text_size(12.5).font_medium().text_color(p.ink));
        items = items.child(setting_row_shell(
            ui, st, p, "set-row-lang", "application.language",
            kense_theme::tr(st.zh, "Display Language", "界面语言"),
            kense_theme::tr(st.zh, "Switch between English, Simplified Chinese and installed language packs.", "切换英文、简体中文与已安装的语言包。"),
            mod_lang, now_ms, ctrl,
        ));
    }

    if (mod_only && !st.auto_check_updates) || (!mod_only && !filtering && sec == ide_state::SETTINGS_SEC_APP) ||
       (filtering && ci_match("update.autoCheck github releases 更新", q)) {
        items = items.child(setting_toggle_row(
            ui, st, p, eid_autoupd, "update.autoCheck",
            kense_theme::tr(st.zh, "Automatic Update Check", "自动检查更新"),
            kense_theme::tr(st.zh, "Check GitHub Releases on startup for newer signed KStudio builds.", "启动时自动检查 GitHub Releases 新版本。"),
            st.auto_check_updates, true, now_ms,
        ));
    }

    // 14. Searchable Keyboard Shortcuts reference (aligned with kstudio-rust)
    if filtering || (!mod_only && sec == ide_state::SETTINGS_SEC_KEYBINDINGS) {
        let kb_count: i64 = ide_state::KCMD_COUNT;
        for ki in kb_count {
            let cmd_lbl = if ki == 0 { kense_theme::tr(st.zh, "Quick Open (Files / @ Symbols / : Line)", "快速打开（文件 / @ 符号 / : 跳行）") }
                else if ki == 1 { kense_theme::tr(st.zh, "Command Palette", "命令面板") }
                else if ki == 2 { kense_theme::tr(st.zh, "Find / Replace in Editor", "编辑器内查找 / 替换") }
                else if ki == 3 { kense_theme::tr(st.zh, "Find in Files (Workspace)", "工作区全局搜索") }
                else if ki == 4 { kense_theme::tr(st.zh, "Toggle Line Comment", "切换行注释") }
                else if ki == 5 { kense_theme::tr(st.zh, "Move Line Up / Down", "上移 / 下移当前行") }
                else if ki == 6 { kense_theme::tr(st.zh, "Go to Definition", "转到定义") }
                else if ki == 7 { kense_theme::tr(st.zh, "Undo / Redo", "撤销 / 重做") }
                else if ki == 8 { kense_theme::tr(st.zh, "Save Active File", "保存当前文件") }
                else if ki == 9 { kense_theme::tr(st.zh, "Split Editor Right", "向右分屏编辑器") }
                else if ki == 10 { kense_theme::tr(st.zh, "Toggle Primary Side Bar", "切换主侧栏") }
                else if ki == 11 { kense_theme::tr(st.zh, "Toggle Bottom Panel", "切换底部面板") }
                else if ki == 12 { kense_theme::tr(st.zh, "Toggle / New Integrated Terminal", "切换 / 新建集成终端") }
                else if ki == 13 { kense_theme::tr(st.zh, "Navigate Back / Forward", "后退 / 前进导航历史") }
                else if ki == 14 { kense_theme::tr(st.zh, "Open Settings", "打开设置") }
                else { kense_theme::tr(st.zh, "Toggle Light / Dark Theme", "切换浅色 / 深色主题") };
            let key_lbl = app_controller::shortcut_label(st, ki as! i32);
            let recording = st.kb_recording_id == (ki as! i32);
            if filtering && !ci_match(cmd_lbl, q) && !ci_match(key_lbl, q) && !ci_match("keyboard shortcut 快捷键", q) {
                continue;
            }
            items = items.child(
                kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_kb_row, ki))
                    .w_full().py_pad(7.0).px_pad(12.0).rounded(6.0).cursor_pointer()
                    .bg(if recording { p.brand_blue.with_alpha(0.14) } else { kgpui::transparent_black() })
                    .hover_bg(p.bg_hover).border_b_1().border_color(p.border.with_alpha(0.5))
                    .flex_row().items_center().justify_between().gap(10.0)
                    .child(kui_ui::text_el(ui, cmd_lbl).text_size(12.5).text_color(p.ink))
                    .child(
                        if recording {
                            kui_ui::div(ui).px_pad(8.0).py_pad(2.0).rounded(5.0).bg(p.brand_blue)
                                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Press keys (Esc cancel)...", "请按下组合键 (Esc 取消)...")).text_size(11.0).text_color(p.white))
                        } else {
                            kense_theme::kbd_caps_mac(ui, key_lbl)
                        }
                    )
            );
        }
    }

    kui_ui::div(ui)
        .size_full().bg(p.bg_canvas).flex_col().overflow_hidden()
        .child(header)
        .child(search_bar)
        .child(schema_notice)
        .child(
            kui_ui::div(ui).w_full().flex_1().flex_row().overflow_hidden()
                .child(toc)
                .child(items)
        )
}

fn render_settings_modal_overlay(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64) -> kui_ui::El {
    let is_open = st.settings_mode == ide_state::SETTINGS_MODAL;
    let alpha = kense_motion::sample_settings_modal(is_open);
    if !is_open && alpha <= 0.01 {
        return kui_ui::div(ui).hidden();
    }
    let p = kense_theme::palette();
    let eid_bg = kui_ui::eid_hash("kense-settings-modal-backdrop");
    if ui.was_clicked(eid_bg) {
        st.settings_mode = ide_state::SETTINGS_CLOSED;
    }

    let dy: f32 = 10.0 * (1.0 - alpha);
    kui_ui::div(ui)
        .absolute().inset_0().z_index(90)
        .opacity(alpha)
        .flex_row().items_center().justify_center()
        .child(
            kui_ui::div(ui).id_u64(eid_bg).absolute().inset_0()
                .bg(kgpui::black().with_alpha(if p.is_dark { 0.56 } else { 0.28 }))
        )
        .child(
            kui_ui::div(ui)
                .relative().z_index(91)
                .w(min(880.0, st.win_lw - 24.0)).h(min(640.0, st.win_lh - 24.0)).mt(dy).rounded(10.0).overflow_hidden()
                .bg(p.bg_canvas).border_1().border_color(p.border_strong).shadow_lg()
                .child(render_settings_body(ui, st, now_ms, true))
        )
}
