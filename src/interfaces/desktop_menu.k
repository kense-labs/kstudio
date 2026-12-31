namespace desktop_menu;

import std;
import kui;
import kgpui;
import kgpui.macos;
import src.domain.menu_policy;
import src.domain.workspace;
import src.domain.ide_state;
import src.application.app_controller;
import src.infrastructure.platform_adapter;

const MENU_CLOSE_WINDOW: i64 = 17;
const MENU_QUIT: i64 = 18;
const MENU_ABOUT: i64 = 19;
const MENU_HIDE: i64 = 20;
const MENU_HIDE_OTHERS: i64 = 21;
const MENU_SHOW_ALL: i64 = 22;
const MENU_FULL_SCREEN: i64 = 23;
const MENU_MINIMIZE: i64 = 24;
const MENU_ZOOM: i64 = 25;

struct Session {
    signature: i64 = -1,
    retry_at: i64 = 0,
}

fn ready(st: const app_controller::AppState&) -> bool {
    return st.screen == kense_workspace::SCREEN_WORKSPACE && st.mode == kense_workspace::MODE_IDE &&
           !st.quit_confirmed && !st.profile_switch && st.kb_recording_id < 0 && !app_controller::has_blocking_overlay(st);
}

fn enabled(st: const app_controller::AppState&, id: i32) -> bool {
    return menu_policy::available(id, ready(st), app_controller::focused_file(st) >= 0,
        app_controller::focused_editable(st), ide_state::history_target(st.nav_pos, st.nav_history.len, false) >= 0);
}

fn can_close(st: const app_controller::AppState&) -> bool {
    return st.dialog_kind == ide_state::DIALOG_NONE && !st.quit_confirmed && !st.profile_switch;
}

fn signature(st: const app_controller::AppState&) -> i64 {
    var bits: i64 = 0;
    if st.zh { bits = bits | 1; }
    if st.dark { bits = bits | 2; }
    if ready(st) { bits = bits | 4; }
    if app_controller::focused_file(st) >= 0 { bits = bits | 8; }
    if app_controller::focused_editable(st) { bits = bits | 16; }
    if ide_state::history_target(st.nav_pos, st.nav_history.len, false) >= 0 { bits = bits | 32; }
    if st.ide_sidebar { bits = bits | 64; }
    if st.ide_bottom_panel { bits = bits | 128; }
    if st.ide_bottom_tab == ide_state::BOTTOM_TAB_TERMINAL { bits = bits | 256; }
    if st.split_editor { bits = bits | 512; }
    if can_close(st) { bits = bits | 1024; }
    return bits;
}

// Display IDE shortcuts without registering another key handler that would
// consume the editor's, terminal's or recorder's keystrokes before SDL.
fn add(bar: kgpui::MenuBar&, group: i64, st: const app_controller::AppState&, id: i32,
       en: const u8[:], zh: const u8[:], checked: bool = false) {
    let label = if st.zh { zh } else { en };
    let chord = app_controller::primary_shortcut(st, id);
    let title = str(label, if chord.len > 0 { "    " } else { "" }, chord);
    let _ = bar.add_menu_action(group, title, id + 1, "", kgpui::MenuOptions {
        checked: checked, disabled: !enabled(st, id), ..
    });
}

fn build(bar: kgpui::MenuBar&, st: const app_controller::AppState&) {
    let zh = st.zh;
    let app = bar.add_menu(-1, "KStudio");
    let _ = bar.add_menu_action(app, if zh { "关于 KStudio" } else { "About KStudio" }, MENU_ABOUT);
    add(bar, app, st, ide_state::KCMD_OPEN_SETTINGS, "Settings…", "设置…");
    let _ = bar.add_separator(app);
    let cmd = kgpui::MenuOptions { modifiers: kgpui::MENU_COMMAND, .. };
    let _ = bar.add_menu_action(app, if zh { "隐藏 KStudio" } else { "Hide KStudio" }, MENU_HIDE, "h", cmd);
    let _ = bar.add_menu_action(app, if zh { "隐藏其他应用" } else { "Hide Others" }, MENU_HIDE_OTHERS);
    let _ = bar.add_menu_action(app, if zh { "全部显示" } else { "Show All" }, MENU_SHOW_ALL);
    let _ = bar.add_separator(app);
    let _ = bar.add_menu_action(app, if zh { "退出 KStudio" } else { "Quit KStudio" }, MENU_QUIT, "q",
        kgpui::MenuOptions { modifiers: kgpui::MENU_COMMAND, disabled: !can_close(st), .. });
    let file = bar.add_menu(-1, if zh { "文件" } else { "File" });
    add(bar, file, st, ide_state::KCMD_QUICK_OPEN, "Quick Open…", "快速打开…");
    add(bar, file, st, ide_state::KCMD_SAVE_FILE, "Save", "保存");
    let _ = bar.add_menu_action(file, if zh { "关闭窗口" } else { "Close Window" }, MENU_CLOSE_WINDOW, "",
        kgpui::MenuOptions { disabled: !can_close(st), .. });
    let edit = bar.add_menu(-1, if zh { "编辑" } else { "Edit" });
    add(bar, edit, st, ide_state::KCMD_UNDO, "Undo", "撤销");
    add(bar, edit, st, ide_state::KCMD_TOGGLE_COMMENT, "Toggle Line Comment", "切换行注释");
    add(bar, edit, st, ide_state::KCMD_MOVE_LINE_UP, "Move Line Up", "上移当前行");
    let _ = bar.add_separator(edit);
    add(bar, edit, st, ide_state::KCMD_FIND_EDITOR, "Find", "查找");
    add(bar, edit, st, ide_state::KCMD_FIND_WORKSPACE, "Find in Files", "在文件中查找");
    let view = bar.add_menu(-1, if zh { "视图" } else { "View" });
    add(bar, view, st, ide_state::KCMD_CMD_PALETTE, "Command Palette…", "命令面板…");
    add(bar, view, st, ide_state::KCMD_SPLIT_EDITOR, "Split Editor", "拆分编辑器", st.split_editor);
    add(bar, view, st, ide_state::KCMD_TOGGLE_SIDEBAR, "Primary Side Bar", "主侧栏", st.ide_sidebar);
    add(bar, view, st, ide_state::KCMD_TOGGLE_PANEL, "Bottom Panel", "底部面板", st.ide_bottom_panel);
    add(bar, view, st, ide_state::KCMD_TOGGLE_TERMINAL, "Terminal", "终端", st.ide_bottom_panel && st.ide_bottom_tab == ide_state::BOTTOM_TAB_TERMINAL);
    add(bar, view, st, ide_state::KCMD_TOGGLE_THEME, "Dark Theme", "深色主题", st.dark);
    let _ = bar.add_menu_action(view, if zh { "切换全屏" } else { "Toggle Full Screen" }, MENU_FULL_SCREEN);
    let go = bar.add_menu(-1, if zh { "转到" } else { "Go" });
    add(bar, go, st, ide_state::KCMD_NAV_BACK, "Back", "后退");
    add(bar, go, st, ide_state::KCMD_GOTO_DEFINITION, "Go to Definition", "转到定义");
    let win = bar.add_menu(-1, if zh { "窗口" } else { "Window" });
    let _ = bar.add_menu_action(win, if zh { "最小化" } else { "Minimize" }, MENU_MINIMIZE, "m", cmd);
    let _ = bar.add_menu_action(win, if zh { "缩放" } else { "Zoom" }, MENU_ZOOM);
}

fn dispatch(st: app_controller::AppState&, ui: kui_ui::Ui&, window: u64, action: i64, now_ms: i64) -> bool {
    let id = menu_policy::command(action);
    if id >= 0 {
        if !enabled(st, id) { return false; }
        return app_controller::dispatch_named_command(st, ui, id, now_ms);
    }
    if action == MENU_CLOSE_WINDOW || action == MENU_QUIT {
        if !can_close(st) { return false; }
        app_controller::request_window_close(st, now_ms);
        return true;
    }
    if action < MENU_ABOUT || action > MENU_ZOOM || window == 0 || !platform_adapter::is_macos() { return false; }
    let target = if action >= MENU_FULL_SCREEN { window } else { macos::get(macos::cls("NSApplication"), "sharedApplication") };
    if target == 0 { return false; }
    let selector = if action == MENU_ABOUT { "orderFrontStandardAboutPanel:" }
        else if action == MENU_HIDE { "hide:" } else if action == MENU_HIDE_OTHERS { "hideOtherApplications:" }
        else if action == MENU_SHOW_ALL { "unhideAllApplications:" } else if action == MENU_FULL_SCREEN { "toggleFullScreen:" }
        else if action == MENU_MINIMIZE { "performMiniaturize:" } else { "performZoom:" };
    macos::notify1(macos::system.msg, target, macos::selector(selector), 0);
    return true;
}

fn poll(session: Session&, native: macos::MenuHost&, st: app_controller::AppState&, ui: kui_ui::Ui&, window: u64, now_ms: i64) -> bool {
    if window == 0 || !platform_adapter::supports_native_chrome() { return false; }
    var changed = false;
    var actions: i64[>..<] = [];
    let _ = native.drain(actions);
    for action in actions {
        if dispatch(st, ui, window, action, now_ms) { changed = true; }
    }
    let bits = signature(st);
    if (bits != session.signature || st.menu_bindings_dirty) && now_ms >= session.retry_at {
        var bar = kgpui::MenuBar { .. };
        build(bar, st);
        if native.install(bar) {
            session.signature = bits;
            st.menu_bindings_dirty = false;
            session.retry_at = 0;
        } else if now_ms <= 9223372036854770807 { session.retry_at = now_ms + 5000; }
    }
    return changed;
}

fn release(session: Session&, native: macos::MenuHost&) {
    native.close();
    session.signature = -1;
    session.retry_at = 0;
}
