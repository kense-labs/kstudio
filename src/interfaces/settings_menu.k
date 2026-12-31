namespace settings_menu;

import std;
import kui;
import src.domain.ide_state;
import src.domain.release_info;
import src.infrastructure.installed_icons;
import src.infrastructure.language_packs;
import src.infrastructure.storage;
import src.application.app_controller;
import src.interfaces.theme;
import src.interfaces.motion;

const THEME: i32 = 1;
const ICONS: i32 = 2;
const DENSITY: i32 = 3;
const ZOOM: i32 = 4;
const LANGUAGE: i32 = 5;
const PROFILES: i32 = 6;

fn menu_id(kind: i32) -> u64 {
    if kind == THEME { return kui_ui::eid_hash("kense-manage-theme"); }
    if kind == ICONS { return kui_ui::eid_hash("kense-manage-file-icons"); }
    if kind == DENSITY { return kui_ui::eid_hash("kense-manage-density"); }
    if kind == ZOOM { return kui_ui::eid_hash("kense-manage-zoom"); }
    if kind == LANGUAGE { return kui_ui::eid_hash("kense-manage-lang"); }
    return kui_ui::eid_hash("kstudio-manage-profiles");
}

fn theme_label(zh: bool, mode: i32) -> const u8[:] {
    if mode == ide_state::THEME_LIGHT { return kense_theme::tr(zh, "Light", "浅色"); }
    if mode == ide_state::THEME_DARK { return kense_theme::tr(zh, "Dark", "深色"); }
    return kense_theme::tr(zh, "System", "跟随系统");
}

fn title(zh: bool, kind: i32) -> const u8[:] {
    if kind == THEME { return kense_theme::tr(zh, "Color Theme", "颜色主题"); }
    if kind == ICONS { return kense_theme::tr(zh, "File Icon Theme", "文件图标主题"); }
    if kind == DENSITY { return kense_theme::tr(zh, "Layout Density", "布局密度"); }
    if kind == ZOOM { return kense_theme::tr(zh, "Interface Zoom", "界面缩放"); }
    if kind == LANGUAGE { return kense_theme::tr(zh, "Display Language", "界面语言"); }
    return kense_theme::tr(zh, "Profiles", "配置档案");
}

fn current(st: const app_controller::AppState&, kind: i32) -> i64 {
    if kind == THEME { return if st.active_color_theme.valid { -1 } else { st.theme_mode }; }
    if kind == DENSITY { return if st.layout_density == ide_state::DENSITY_COMPACT { 1 } else { 0 }; }
    if kind == LANGUAGE { return if st.zh { 1 } else { language_packs::g_selected + 2 }; }
    if kind == ICONS {
        if !st.file_icons_enabled { return 0; }
        return installed_icons::theme_index(st.file_icon_theme_id[..]) + 2;
    }
    if kind == ZOOM { return if st.ui_scale_percent % 10 == 0 { (st.ui_scale_percent - ide_state::MIN_UI_SCALE) / 10 } else { -1 }; }
    for i in st.profile_list.len {
        if st.profile_list[i].id[..] == st.profile.id[..] { return i; }
    }
    return -1;
}

fn option_count(st: const app_controller::AppState&, kind: i32) -> i64 {
    if kind == THEME { return 3; }
    if kind == LANGUAGE { return language_packs::g_packs.len + 2; }
    if kind == ICONS { return installed_icons::theme_count() + 2; }
    if kind == ZOOM { return (ide_state::MAX_UI_SCALE - ide_state::MIN_UI_SCALE) / 10 + 1; }
    if kind == PROFILES { return st.profile_list.len + (if st.profile.id.len == 0 { 1 } else { 2 }); }
    return 2;
}

fn label(st: const app_controller::AppState&, kind: i32, i: i64) -> const u8[:] {
    if kind == THEME {
        if i < 0 { return st.active_color_theme.label[..]; }
        return theme_label(st.zh, i as! i32);
    }
    if kind == ICONS {
        if i == 0 { return kense_theme::tr(st.zh, "None", "无"); }
        if i == 1 { return "Material"; }
        return installed_icons::theme_label(i - 2);
    }
    if kind == LANGUAGE {
        if i == 0 { return "English"; }
        if i == 1 { return "简体中文"; }
        return language_packs::g_packs[i - 2].name[..];
    }
    if kind == PROFILES {
        if i < 0 { return if st.zh && st.profile.id.len == 0 { "默认" } else { st.profile.name[..] }; }
        if i < st.profile_list.len { return if st.zh && i == 0 { "默认" } else { st.profile_list[i].name[..] }; }
        if i == st.profile_list.len { return kense_theme::tr(st.zh, "Create Profile...", "新建配置档案…"); }
        return kense_theme::tr(st.zh, "Rename Current Profile...", "重命名当前配置档案…");
    }
    return if i == 0 { kense_theme::tr(st.zh, "Floating Cards", "浮动卡片") } else { kense_theme::tr(st.zh, "Compact", "紧凑") };
}

fn choose(ui: kui_ui::Ui&, st: app_controller::AppState&, kind: i32, i: i64, now_ms: i64) {
    if i < 0 || i >= option_count(st, kind) { return; }
    if kind == THEME { app_controller::change_theme(st, i as! i32); }
    else if kind == DENSITY { app_controller::set_density(st, if i == 1 { ide_state::DENSITY_COMPACT } else { ide_state::DENSITY_COMFORTABLE }); }
    else if kind == ZOOM { app_controller::set_ui_scale(st, ide_state::MIN_UI_SCALE + i * 10); }
    else if kind == LANGUAGE { app_controller::choose_display_language(st, ui, i - 2, now_ms); }
    else if kind == ICONS {
        let scope = st.settings_scope;
        st.settings_scope = if st.workspace_icon_override { 1 } else { 0 };
        let id = if i == 0 { "" } else if i == 1 { kense_storage::DEFAULT_FILE_ICON_THEME } else { installed_icons::theme_id(i - 2) };
        let saved = app_controller::set_file_icon_theme(st, id, now_ms);
        st.settings_scope = scope;
        if !saved { return; }
    } else if kind == PROFILES {
        if i < st.profile_list.len { app_controller::choose_profile(st, i); }
        else { app_controller::open_quick_pick(st, if i == st.profile_list.len { ide_state::QP_PROFILE_CREATE } else { ide_state::QP_PROFILE_RENAME }); }
    }
    st.manage_menu_open = false;
    st.manage_choice = 0;
    ui.request_animation_frame();
}

fn option_id(kind: i32, i: i64) -> u64 {
    if kind == ICONS && i >= 2 { return kui_ui::eid_child(menu_id(kind), installed_icons::theme_id(i - 2)); }
    return kui_ui::eid_hash(str("kstudio-choice-", i));
}

fn submenu(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64, x: f32, width: f32) -> kui_ui::El {
    let p = kense_theme::palette();
    let kind = st.manage_choice;
    let anchor = ui.bounds_of(menu_id(kind));
    let count = option_count(st, kind);
    let selected = current(st, kind);
    let height = min(270.0, min(st.win_lh - 56.0, count * 30.0));
    let top = max(8.0, min(anchor.origin.y - 6.0, st.win_lh - height - 54.0));
    let back = kui_ui::eid_hash("kstudio-choice-back");
    var list = kui_ui::div(ui).id_u64(kui_ui::eid_child(menu_id(kind), "options"))
        .w_full().h(height).overflow_y_scroll().flex_col();
    for row in count {
        // Show System first without changing the stored light/dark identifiers.
        let i = if kind == THEME { if row == 0 { 2 } else { row - 1 } } else { row };
        let id = option_id(kind, i);
        let name: u8[>..] = if kind == ZOOM { str(ide_state::MIN_UI_SCALE + i * 10, "%") } else { label(st, kind, i) };
        list = list.child(kui_ui::div(ui).id_u64(id).w_full().h(30.0).flex_none().px_pad(8.0).rounded(5.0)
            .cursor_pointer().hover_bg(p.bg_hover).flex_row().items_center().gap(6.0)
            .child(kui_ui::text_el(ui, name).flex_1().truncate().text_size(12.5).text_color(p.ink))
            .child(if selected == i { kui::pro_icon(ui, kui::ProIcon.Check, 13.0, p.brand_blue) } else { kui_ui::div(ui).hidden() }));
        if ui.was_clicked(id) { choose(ui, st, kind, i, now_ms); }
    }
    if ui.was_clicked(back) { st.manage_choice = 0; }
    return kui_ui::div(ui).id_u64(kui_ui::eid_hash("kstudio-choice-list")).absolute().z_index(86)
        .top(top).left(x).w(width).p(6.0).rounded(10.0).bg(p.bg_card).border_1().border_color(p.border_strong)
        .shadow_lg().flex_col()
        .child(kui_ui::div(ui).id_u64(back).w_full().h(30.0).px_pad(8.0).cursor_pointer().rounded(5.0)
            .hover_bg(p.bg_hover).flex_row().items_center()
            .child(kui_ui::text_el(ui, title(st.zh, kind)).text_size(12.0).font_semibold().text_color(p.ink_muted)))
        .child(list);
}

fn render(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64) -> kui_ui::El {
    let alpha = kense_motion::sample_manage_menu(st.manage_menu_open);
    if !st.manage_menu_open && alpha <= 0.01 { return kui_ui::div(ui).hidden(); }
    let p = kense_theme::palette();
    let bg = kui_ui::eid_hash("kense-manage-backdrop");
    let cmd = kui_ui::eid_hash("kense-manage-cmd");
    let advanced = kui_ui::eid_hash("kense-manage-settings");
    let updates = kui_ui::eid_hash("kense-manage-updates");
    if ui.was_clicked(bg) { st.manage_menu_open = false; st.manage_choice = 0; }
    if ui.was_clicked(cmd) {
        st.manage_menu_open = false;
        app_controller::open_quick_pick(st, ide_state::QP_FILES, ">");
    }
    if ui.was_clicked(advanced) {
        st.settings_search.clear();
        st.settings_section = ide_state::SETTINGS_SEC_COMMON;
        app_controller::open_settings(st);
    }
    if ui.was_clicked(updates) {
        st.manage_menu_open = false;
        st.update_popover_open = true;
        app_controller::request_update_check(st, false, now_ms);
    }
    let width = min(278.0, max(200.0, (st.win_lw - 64.0) * 0.56));
    let secondary = min(220.0, st.win_lw - width - 64.0);
    let x = if st.sidebar_on_right { st.win_lw - 50.0 - width } else { 50.0 };
    let next_x = if st.sidebar_on_right { x - secondary - 6.0 } else { x + width + 6.0 };
    var card = kui_ui::div(ui).id_u64(kui_ui::eid_hash("kstudio-manage-card")).absolute().z_index(85)
        .bottom(32.0 - 8.0 * (1.0 - alpha)).left(x).w(width).p(6.0).rounded(10.0)
        .bg(p.bg_card).border_1().border_color(p.border_strong).shadow_lg().opacity(alpha).flex_col().gap(1.0);
    for index in 9 {
        let kind = index as! i32;
        let picker = kind >= THEME && kind <= PROFILES;
        let id = if kind == 0 { cmd } else if kind == 7 { advanced } else if kind == 8 { updates } else { menu_id(kind) };
        if picker && ui.was_clicked(id) {
            if st.manage_choice == kind { st.manage_choice = 0; }
            else if kind != PROFILES || app_controller::load_profiles(st, now_ms) { st.manage_choice = kind; }
        }
        if kind == THEME || kind == 7 { card = card.child(kui_ui::div(ui).w_full().h(1.0).mt(3.0).mb(3.0).bg(p.border)); }
        let name = if kind == 0 { kense_theme::tr(st.zh, "Command Palette…", "命令面板…") }
            else if kind == 7 { kense_theme::tr(st.zh, "Advanced Settings…", "高级设置…") }
            else if kind == 8 { kense_theme::tr(st.zh, "Check for Updates…", "检查更新…") }
            else { title(st.zh, kind) };
        let glyph = if kind == 0 { kui::ProIcon.Terminal } else if kind == ICONS { kui::ProIcon.Folder }
            else if kind == LANGUAGE { kui::ProIcon.Globe } else if kind == ZOOM { kui::ProIcon.Search }
            else if kind == 8 { kui::ProIcon.Refresh } else if kind == DENSITY { kui::ProIcon.Grid }
            else if kind == PROFILES { kui::ProIcon.User } else { kui::ProIcon.Settings };
        var row = kui_ui::div(ui).id_u64(id).w_full().h(30.0).px_pad(8.0).rounded(6.0)
            .cursor_pointer().hover_bg(p.bg_hover).active_bg(p.bg_active).flex_row().items_center().gap(8.0)
            .child(if kind == THEME { kense_theme::theme_icon(ui, st.dark, 14.0, p.ink_muted) }
                   else { kui::pro_icon(ui, glyph, 14.0, p.ink_muted) })
            .child(kui_ui::text_el(ui, name).text_size(12.5).text_color(p.ink).whitespace_nowrap());
        if picker {
            if st.manage_choice == kind { row = row.bg(p.bg_active); }
            let value: u8[>..] = if kind == ZOOM { str(st.ui_scale_percent, "%") }
                else if kind == LANGUAGE { app_controller::display_language_name(st, true) }
                else { label(st, kind, if kind == PROFILES { -1 } else { current(st, kind) }) };
            row = row.child(kui_ui::div(ui).flex_1())
                .child(kui_ui::text_el(ui, value).max_w(100.0).truncate().text_size(11.5).text_color(p.ink_muted))
                .child(kui::pro_icon(ui, kui::ProIcon.ChevronRight, 11.0, p.ink_muted));
        } else {
            row = row.child(kui_ui::div(ui).flex_1());
            if kind == 8 { row = row.child(kui_ui::text_el(ui, str("v", release_info::APP_VERSION)).text_size(11.0).text_color(p.ink_faint)); }
            else { row = row.child(kense_theme::kbd_inline_mac(ui, app_controller::primary_shortcut(st,
                if kind == 0 { ide_state::KCMD_CMD_PALETTE } else { ide_state::KCMD_OPEN_SETTINGS }), p.ink_faint)); }
        }
        card = card.child(row);
    }
    var overlay = kui_ui::div(ui).absolute().inset_0().z_index(80)
        .child(if st.manage_menu_open { kui_ui::div(ui).id_u64(bg).absolute().inset_0() } else { kui_ui::div(ui).hidden() })
        .child(card);
    if st.manage_menu_open && st.manage_choice != 0 { overlay = overlay.child(submenu(ui, st, now_ms, next_x, secondary)); }
    return overlay;
}
