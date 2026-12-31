// Kense — Pure-K Native Desktop Application (KUI + KGPUI)
// Features: Borderless Full-Content macOS Window with Native Hit-Test Dragging,
// KChat Critically Damped Spring Motion Engine & GitHub Releases Atomic Auto-Updater,
// Startup Splash, Direct Welcome ("立即开始") and the pure IDE code editor.

import std;
import math;
import os;
import vec;
import kgpui;
import kgpui.macos;
import gfx;
import kui;
import src.domain.workspace;
import src.domain.kense_os_launch;
import src.interfaces.desktop_menu;
import src.domain.resource_opener;
import src.domain.window_routing;
import src.domain.window_lifecycle;
import src.infrastructure.window_channel;
import src.infrastructure.user_profiles;
import src.domain.ide_state;
import src.domain.text_buffer;
import src.domain.release_info;
import src.domain.lsp_protocol;
import src.domain.debug_state;
import src.infrastructure.gpu_host;
import src.infrastructure.git_ops;
import src.infrastructure.k_tools;
import src.infrastructure.lsp_client;
import src.infrastructure.dap_client;
import src.infrastructure.terminal_pty;
import src.infrastructure.stdio_proc;
import src.infrastructure.platform_adapter;
import src.infrastructure.automation_bridge;
import src.infrastructure.installed_icons;
import src.infrastructure.profile_migration;
import src.application.app_controller;
import src.interfaces.theme;
import src.interfaces.motion;
import src.interfaces.splash_view;
import src.interfaces.welcome_view;
import src.interfaces.ide_view;
import src.interfaces.settings_menu;

var g_applied_color_theme_rev: i64 = 0;


fn render_root(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms_in: i64 = -1, slow_present: bool = false) -> kui_ui::El {
    let now_ms = if now_ms_in >= 0 {
        now_ms_in
    } else if st.headless_mode && st.reduced_motion {
        // Screenshot fixtures use a stable logical clock. Interactive and
        // benchmark paths continue to use the platform clock.
        100000
    } else {
        kui_ui::now_ms()
    };
    let reduced = kense_motion::reduce_frame_motion(st.reduced_motion, slow_present);
    kense_motion::begin_frame(now_ms, reduced);
    if st.color_theme_rev != g_applied_color_theme_rev {
        g_applied_color_theme_rev = st.color_theme_rev;
        if st.active_color_theme.valid {
            kense_theme::set_custom_theme(st.active_color_theme);
        } else {
            kense_theme::clear_custom_theme();
        }
    }
    let live_dark = kense_motion::theme_wipe_live_dark(st.dark);
    kense_theme::set_dark_mode(live_dark);
    if ui.dark_mode != live_dark {
        kui::theme_global_mut().set_mode(if live_dark { kui::ThemeMode.Dark } else { kui::ThemeMode.Light });
        kui::sync_theme_to_ui(ui);
    }

    // KUI samples hover and press transitions from the current UI. Updating
    // the theme alone leaves that flag stale until the next theme change.
    ui.reduced_motion = reduced;
    let splash_anim = app_controller::tick_splash(st, now_ms);
    app_controller::handle_keyboard(st, ui, now_ms);
    // Legacy profiles may contain an obsolete workspace mode. Normalize before
    // rendering so the user can only reach the Rust-compatible IDE workspace.
    st.mode = kense_workspace::normalize_workspace_mode(st.mode);
    st.active_input = app_controller::normalize_ide_input(st.active_input);

    let effective_screen = kense_workspace::resolve_screen(
        st.screen,
        st.entered_workspace,
    );
    st.screen = effective_screen;

    let screen_key: i32 = effective_screen;
    let enter_t = kense_motion::sample_screen_enter(screen_key);

    var root = if effective_screen == kense_workspace::SCREEN_SPLASH {
        splash_view::render_splash(ui, st)
    } else if effective_screen == kense_workspace::SCREEN_WELCOME {
        welcome_view::render_welcome(ui, st, now_ms)
    } else {
        ide_view::render_ide(ui, st, now_ms)
    };
    if enter_t < 0.995 {
        root = root.opacity(0.72 + 0.28 * enter_t);
    }

    if splash_anim || kense_motion::is_animating() || kense_motion::is_theme_wipe_active() || st.appearance_dirty || st.k_tool_running ||
       st.ext_gallery_loading || st.ext_installing_id.len > 0 ||
       st.update_state == release_info::UPD_DOWNLOADING ||
       (st.toast_text.len > 0 && now_ms < st.toast_until_ms) {
        ui.request_animation_frame();
    }
    return root;
}

fn setup_kui_theme(ui: kui_ui::Ui&, zh: bool, dark: bool) {
    kui::reset_theme();
    kui::init(ui);
    kui::theme_global_mut().set_mode(if dark { kui::ThemeMode.Dark } else { kui::ThemeMode.Light });
    kui::theme_global_mut().set_accent(kui::accent_custom(0x4D60FD));
    kui::sync_theme_to_ui(ui);
    kense_theme::set_dark_mode(dark);
    ui.chinese = zh;
}

fn sync_window_drag_zones(ui: kui_ui::Ui&, st: const app_controller::AppState&, lw: f32, zoom: f32) {
    let w = (lw * zoom) as! i32;
    if st.screen == kense_workspace::SCREEN_SPLASH || st.screen == kense_workspace::SCREEN_WELCOME {
        platform_adapter::set_drag_zones((52.0 * zoom) as! i32, 78, w - (156.0 * zoom) as! i32, 0, 0);
    } else {
        // Take hit-test boundaries from the settled layout. The history
        // buttons and command center move whenever the viewport changes.
        let sidebar = ui.bounds_of(kui_ui::eid_hash("kense-ide-sb-toggle"));
        let history = ui.bounds_of(kui_ui::eid_hash("kense-ide-nav-back"));
        let search = ui.bounds_of(kui_ui::eid_hash("kense-ide-search-bar"));
        let layout = ui.bounds_of(kui_ui::eid_hash("kense-ide-cust-layout"));
        platform_adapter::set_drag_zones((35.0 * zoom) as! i32,
            ceil((sidebar.origin.x + sidebar.size.width) * zoom) as! i32, (history.origin.x * zoom) as! i32,
            ceil((search.origin.x + search.size.width) * zoom) as! i32, (layout.origin.x * zoom) as! i32);
    }
}

fn run_one_smoke(kind: i32, out_dir: const u8[:], folder: const u8[:], zh: bool, w: i64, h: i64) -> bool {
    let dark = kind == 7 || kind == 10 || kind == 12 || kind == 17 || kind == 20 || kind == 37;
    let smoke_now: i64 = 100000;
    var ui = kui_ui::Ui { .. };
    setup_kui_theme(ui, zh, dark);
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, zh, false);
    app_controller::override_startup_language(st, zh);
    st.dark = dark;
    st.headless_mode = true;
    st.reduced_motion = true;
    // Keep the default fixture free of persisted notification badges. Screens
    // that exercise notifications add their own entries below.
    st.notif_toasts.clear();
    st.notif_unread = 0;
    st.notif_open = false;

    if kind == 1 {
        st.screen = kense_workspace::SCREEN_SPLASH;
        st.splash_start_ms = kui_ui::now_ms() - 1050;
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/01_splash.png")) { u => render_root(u, st) };
    }
    if kind == 2 {
        st.screen = kense_workspace::SCREEN_WELCOME;
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/02_welcome.png")) { u => render_root(u, st) };
    }

    app_controller::enter_workspace(st);
    if kind == 3 {
        st.mode = kense_workspace::normalize_workspace_mode(st.mode);
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/03_ide_workspace.png")) { u => render_root(u, st) };
    }
    if kind == 4 {
        st.mode = kense_workspace::normalize_workspace_mode(st.mode);
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/04_ide.png")) { u => render_root(u, st) };
    }
    if kind == 5 || kind == 7 {
        st.mode = kense_workspace::MODE_IDE;
        let _ = app_controller::open_folder_path(st, ".", kui_ui::now_ms());
        st.active_input = app_controller::INPUT_EDITOR;
        st.ide_bottom_panel = true;
        st.ide_bottom_tab = app_controller::BOTTOM_TAB_OUTPUT;
        st.k_tool_output.append("k verify src/domain/workspace.k --solver builtin --stats\nsummary: smt_verified=34 counterexamples=0 vacuous=0 unknown=0");
        let fnm = if kind == 5 { "/05_ide_editor.png" } else { "/07_ide_dark.png" };
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, fnm)) { u => render_root(u, st) };
    }
    if kind == 6 {
        st.mode = kense_workspace::MODE_IDE;
        st.update_state = release_info::UPD_AVAILABLE;
        st.update_popover_open = true;
        release_info::cpy32(st.update_release.latest_version, "0.3.35");
        release_info::cpy512(st.update_release.notes, "KStudio 0.3.35: 亮色/深色双主题 + 边框拖拽缩放 + 原生阻尼弹簧动效");
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/06_update_popover.png")) { u => render_root(u, st) };
    }
    if kind == 8 {
        guard gfx::open_headless(w * 2, h * 2) else { return false; }
        defer gfx::close();
        var renderer = gpu_host::GpuRenderer { .. };
        guard renderer.gpu_init(2.0) else { return false; }
        defer renderer.gpu_destroy();
        var dl = kui_ui::DrawList { .. };
        st.mode = kense_workspace::MODE_IDE;
        let _ = app_controller::open_folder_path(st, ".", kui_ui::now_ms());
        if !gfx::frame() { return false; }
        ui.begin_frame(w, h, 2.0);
        let r_lt = render_root(ui, st);
        kui_ui::finish_frame(ui, dl, r_lt.idx);
        renderer.gpu_render(dl);
        if !gfx::frame() { return false; }
        renderer.gpu_capture_wipe(dl);
        st.dark = true;
        kense_theme::set_dark_mode(true);
        ui.begin_frame(w, h, 2.0);
        let r_dk = render_root(ui, st);
        kui_ui::finish_frame(ui, dl, r_dk.idx);
        let b1 = ui.bounds_of(kui_ui::eid_hash(kense_theme::THEME_BTN_ID));
        let h1 = if b1.size.width > 1.0 && b1.size.height > 1.0 {
            float4 { b1.origin.x / w, b1.origin.y / h, (b1.origin.x + b1.size.width) / w, (b1.origin.y + b1.size.height) / h }
        } else { float4 { 0.0, 0.0, 0.0, 0.0 } };
        renderer.gpu_render(dl, 0.48, 1.0, h1);
        gfx::flush();
        if !gfx::save_png(gfx::screen(), str(out_dir, "/08_theme_wipe.png")) { return false; }
        if !gfx::frame() { return false; }
        renderer.gpu_capture_wipe(dl);
        st.dark = false;
        kense_theme::set_dark_mode(false);
        ui.begin_frame(w, h, 2.0);
        let r_lt2 = render_root(ui, st);
        kui_ui::finish_frame(ui, dl, r_lt2.idx);
        let b2 = ui.bounds_of(kui_ui::eid_hash(kense_theme::THEME_BTN_ID));
        let h2 = if b2.size.width > 1.0 && b2.size.height > 1.0 {
            float4 { b2.origin.x / w, b2.origin.y / h, (b2.origin.x + b2.size.width) / w, (b2.origin.y + b2.size.height) / h }
        } else { float4 { 0.0, 0.0, 0.0, 0.0 } };
        renderer.gpu_render(dl, 0.48, -1.0, h2);
        gfx::flush();
        return gfx::save_png(gfx::screen(), str(out_dir, "/09_theme_wipe_rev.png"));
    }
    if kind == 10 {
        st.mode = kense_workspace::MODE_IDE;
        st.ide_nav = kense_workspace::IDE_NAV_EXPLORER;
        st.ide_bottom_panel = true;
        st.ide_bottom_tab = app_controller::BOTTOM_TAB_OUTPUT;
        st.more_menu_open = true;
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/10_ide_more_menu.png")) { u => render_root(u, st) };
    }
    if kind == 11 {
        st.mode = kense_workspace::MODE_IDE;
        let _ = app_controller::open_folder_path(st, ".", kui_ui::now_ms());
        app_controller::open_settings(st, false);
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/11_ide_settings_modal.png")) { u => render_root(u, st) };
    }
    if kind == 14 {
        st.mode = kense_workspace::MODE_IDE;
        let _ = app_controller::open_folder_path(st, ".", kui_ui::now_ms());
        app_controller::open_keyboard_shortcuts(st);
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/14_ide_keybindings.png")) { u => render_root(u, st) };
    }

    // Isolated temp Git repo screens (12, 13, 15..20)
    st.mode = kense_workspace::MODE_IDE;
    let _ = app_controller::open_folder_path(st, folder, kui_ui::now_ms());
    st.toast_until_ms = 0;
    st.notif_toasts.clear();
    st.notif_unread = 0;

    if kind == 12 {
        st.ide_nav = kense_workspace::IDE_NAV_SCM;
        app_controller::toggle_split_terminal(st, kui_ui::now_ms());
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/12_ide_terminal_scm.png")) { u => render_root(u, st) };
    }
    if kind == 13 {
        app_controller::open_file_by_rel_path(st, "README.md", 1);
        app_controller::open_file_by_rel_path(st, "engine.k", 1);
        app_controller::toggle_split_editor(st);
        st.active_input = app_controller::INPUT_EDITOR;
        st.editor_buf.cursor_line = 6;
        st.editor_buf.cursor_col = 14;
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/13_ide_deep_editor.png")) { u => render_root(u, st) };
    }
    if kind == 15 {
        app_controller::open_file_by_rel_path(st, "engine.k", 19);
        st.editor_scroll_line = 12;
        st.editor_buf.cursor_line = 18;
        st.editor_buf.cursor_col = 10;
        st.active_input = app_controller::INPUT_EDITOR;
        var d0 = k_tools::DiagnosticItem { line: 18, severity: 2, .. };
        d0.file.append("engine.k");
        d0.message.append("type mismatch: expected i64");
        st.diagnostics.push(d0);
        app_controller::trigger_autocomplete(st);
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/15_ide_autocomplete_sticky.png")) { u => render_root(u, st) };
    }
    if kind == 16 {
        st.diff_side_by_side = true;
        app_controller::open_diff_for_file(st, "engine.k", false, kui_ui::now_ms());
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/16_ide_intraline_diff.png")) { u => render_root(u, st) };
    }
    if kind == 17 {
        st.ide_bottom_panel = true;
        st.ide_bottom_tab = app_controller::BOTTOM_TAB_TERMINAL;
        st.ide_bottom_h = 250;
        let _ = app_controller::open_new_terminal(st, kui_ui::now_ms());
        if st.active_term_idx >= 0 {
            terminal_pty::feed_bytes(st.term_sessions[st.active_term_idx], "\r\n\x1b[1;38;2;96;165;250m[k verify]\x1b[0m \x1b[32;48;2;20;48;32m PASS 100% \x1b[0m 中文全宽对齐\r\nerror at engine.k:12:4 -> click to jump\r\n$ ");
        }
        st.term_find_open = true;
        st.term_find_query.clear();
        st.term_find_query.append("engine.k");
        app_controller::refresh_term_find(st);
        st.active_input = app_controller::INPUT_TERMINAL;
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/17_ide_truecolor_terminal.png")) { u => render_root(u, st) };
    }
    if kind == 18 {
        st.ide_nav = kense_workspace::IDE_NAV_SEARCH;
        st.search_replace_open = true;
        st.search_preserve_case = true;
        st.search_query.append("Editor");
        st.search_replace.append("Studio");
        app_controller::run_ide_search(st);
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/18_ide_grouped_search.png")) { u => render_root(u, st) };
    }
    if kind == 19 {
        app_controller::open_context_menu(st, ide_state::CTX_EXPLORER, 160.0, 210.0, 0, kui_ui::now_ms());
        st.status_picker = 4;
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/19_ide_explorer_ctx_lang.png")) { u => render_root(u, st) };
    }
    if kind == 20 {
        st.ide_nav = kense_workspace::IDE_NAV_SCM;
        if st.git_commits.len > 0 {
            var hc: u8[..16] = "";
            hc.append(st.git_commits[0].hash[..]);
            app_controller::select_commit_for_details(st, hc[..], kui_ui::now_ms());
        }
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/20_ide_scm_commit_graph.png")) { u => render_root(u, st) };
    }
    if kind == 21 {
        // Built-in IDE Welcome Tab (aligned with Rust `01_rust_welcome.png`) + Floating Cards Light Theme
        while st.open_files.len > 0 { app_controller::close_open_file(st, 0); }
        st.walkthrough_done[0] = true;
        st.walkthrough_done[1] = true;
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/21_ide_welcome_walkthrough.png")) { u => render_root(u, st) };
    }
    if kind == 22 {
        // Floating 419px Find/Replace + Floating Debug Toolbar + Inline Quick Diff Peek + Overview Ruler
        app_controller::open_file_by_rel_path(st, "engine.k", 12);
        st.find_open = true;
        st.find_replace_open = true;
        st.find_query.clear(); st.find_query.append("clamp_line");
        st.find_replace.clear(); st.find_replace.append("bound_line");
        app_controller::refresh_editor_find(st);
        st.debug_toolbar_active = true;
        st.quick_diff_peek_line = 14;
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/22_ide_find_debug_quickdiff.png")) { u => render_root(u, st) };
    }
    if kind == 23 {
        // 600px Command Palette + 3-Toast Actionable Notification Stack + Localized Status Bar
        app_controller::open_file_by_rel_path(st, "engine.k", 8);
        st.quick_open_visible = true;
        st.quick_search.clear(); st.quick_search.append(">");
        app_controller::push_notification(st, 0, if zh { "形式化验证通过 (132/132 义务)" } else { "Formal verification passed (132/132)" }, if zh { "查看输出" } else { "View Output" }, 1, kui_ui::now_ms(), 0);
        app_controller::push_notification(st, 1, if zh { "检测到 2 个未暂存 Git 变更" } else { "2 unstaged Git changes detected" }, if zh { "查看变更" } else { "Open SCM" }, 2, kui_ui::now_ms(), 0);
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/23_ide_palette_notifications.png")) { u => render_root(u, st) };
    }
    if kind == 24 {
        // Run & Debug Sidebar + Settings Modal (`User`/`Workspace` Scope + `kui_switch` + `2px` Modified Bars)
        st.ide_nav = kense_workspace::IDE_NAV_DEBUG;
        var we = ide_state::WatchExpr { .. };
        we.expr.append("diagnostics.len"); we.value.append("0");
        st.debug_watches.push(we);
        st.editor_font_size = 15;
        st.editor_word_wrap = true;
        app_controller::open_settings(st, false);
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/24_ide_debug_settings_switches.png")) { u => render_root(u, st) };
    }
    if kind == 25 {
        // Unified Top-Anchored 632px Customize Layout QuickPick (aligned with Rust 09_customize_layout.png!)
        app_controller::open_file_by_rel_path(st, "engine.k", 12);
        app_controller::open_quick_pick(st, ide_state::QP_CUSTOMIZE_LAYOUT, "");
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/25_ide_customize_layout.png")) { u => render_root(u, st) };
    }
    if kind == 37 {
        st.win_lw = w;
        st.win_lh = h;
        st.system_dark = true;
        st.manage_menu_open = true;
        st.manage_choice = settings_menu::THEME;
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/37_ide_theme_menu.png")) { u => render_root(u, st) };
    }
    if kind == 26 {
        st.ide_nav = kense_workspace::IDE_NAV_EXTENSIONS;
        st.manage_menu_open = true;
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/26_ide_manage_menu.png")) { u => render_root(u, st) };
    }
    if kind == 27 {
        // 560px Notification Center Drawer + Search List Mode + Floating 3-Dot Handles
        st.ide_nav = kense_workspace::IDE_NAV_SEARCH;
        st.search_list_mode = true;
        st.search_query.clear(); st.search_query.append("clamp");
        app_controller::run_ide_search(st);
        app_controller::push_notification(st, 0, if zh { "工作区设置已保存至 .kstudio/settings.json" } else { "Saved workspace settings" }, "", 0, kui_ui::now_ms(), 0);
        st.notif_open = true;
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/27_ide_notif_center.png")) { u => render_root(u, st) };
    }
    if kind == 28 {
        // Centered Modal Confirm Dialog over Extension Detail Editor Tab + SCM Tree Mode + Commit Graph Branch Badge
        st.ide_nav = kense_workspace::IDE_NAV_SCM;
        st.scm_tree_mode = true;
        st.ext_active_tab = 0;
        app_controller::open_confirm_dialog(
            st, ide_state::DIALOG_CLOSE_DIRTY, 0, "engine.k",
            if zh { "保存未保存的更改？" } else { "Save unsaved changes?" },
            if zh { "是否保存对 engine.k 的更改？如不保存，未提交修改将会丢失。" } else { "Do you want to save the changes you made to engine.k?" },
            kui_ui::now_ms() - 300,
        );
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/28_ide_confirm_dialog_ext_tab.png")) { u => render_root(u, st) };
    }
    if kind == 29 {
        // Live LSP 3.17 Hover Card + Inlay Hints + Column Squiggle + Status Bar LSP Pill
        st.mode = kense_workspace::MODE_IDE;
        st.ide_sidebar = true;
        st.ide_nav = kense_workspace::IDE_NAV_EXPLORER;
        let _ = app_controller::open_folder_path(st, folder, 100);
        app_controller::open_file_by_rel_path(st, "engine.k", 11);
        st.toast_text.clear();
        st.notif_toasts.clear();
        st.lsp_state = lsp_protocol::LSP_READY;
        st.lsp_server_name.clear(); st.lsp_server_name.append("K LSP 3.17");
        st.lsp_hover_open = true;
        st.lsp_hover_line = 10;
        st.lsp_hover_text.clear();
        st.lsp_hover_text.append("fn clamp_line(v: i64, n: i64) -> i64\nClamps line index within [0, n-1] (SMT Verified)");
        var h1 = lsp_client::LspInlayHint { line: 10, col_u16: 35, kind: 1, .. };
        h1.label.append(": i64");
        st.lsp_inlay_hints.push(h1);
        var d1 = lsp_client::LspDiagnostic { line: 15, col_u16: 8, end_line: 15, end_u16: 16, severity: 2, .. };
        d1.message.append("unused variable `cur`");
        st.lsp_diags.push(d1);
        st.editor_buf.cursor_line = 10;
        st.active_input = app_controller::INPUT_EDITOR;
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/29_ide_lsp_hover_inlay.png")) { u => render_root(u, st) };
    }
    if kind == 30 {
        // Live DAP Debugger: Paused Execution Line + Inline Vars + Call Stack + Variables Tree
        st.mode = kense_workspace::MODE_IDE;
        st.ide_sidebar = true;
        st.ide_nav = kense_workspace::IDE_NAV_DEBUG;
        let _ = app_controller::open_folder_path(st, folder, 100);
        app_controller::open_file_by_rel_path(st, "engine.k", 12);
        st.toast_text.clear();
        st.notif_toasts.clear();
        st.debug_toolbar_active = true;
        st.debug_paused = true;
        st.dap_state = debug_state::DBG_PAUSED;
        st.dap_stopped_line = 12;
        st.dap_active_frame = 1;
        var f1 = dap_client::DapStackFrame { id: 1, line: 12, col: 5, .. };
        dap_client::cp96(f1.name, "engine::clamp_line");
        dap_client::cp256(f1.path, str(folder, "/engine.k"));
        var f2 = dap_client::DapStackFrame { id: 2, line: 34, col: 13, .. };
        dap_client::cp96(f2.name, "engine::render_viewport");
        dap_client::cp256(f2.path, str(folder, "/engine.k"));
        st.dap_frames.push(f1); st.dap_frames.push(f2);
        var v1 = dap_client::DapVariable { var_ref: 0, depth: 0, .. };
        dap_client::cp64(v1.name, "v"); dap_client::cp160(v1.value, "42"); dap_client::cp64(v1.type_name, "i64");
        var v2 = dap_client::DapVariable { var_ref: 0, depth: 0, .. };
        dap_client::cp64(v2.name, "n"); dap_client::cp160(v2.value, "512"); dap_client::cp64(v2.type_name, "i64");
        st.dap_vars.push(v1); st.dap_vars.push(v2);
        st.ide_bottom_panel = true;
        st.ide_bottom_tab = app_controller::BOTTOM_TAB_DEBUG_CONSOLE;
        st.debug_console_log.clear();
        st.debug_console_log.append("Stopped on breakpoint at engine.k:12\n> v * 2\n<= 84\n");
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/30_ide_live_dap_paused.png")) { u => render_root(u, st) };
    }
    if kind == 31 {
        // Declarative Extensions Sidebar + Real Extension Detail Editor Tab (Contributions + README)
        st.mode = kense_workspace::MODE_IDE;
        st.ide_sidebar = true;
        st.ide_nav = kense_workspace::IDE_NAV_EXTENSIONS;
        let _ = app_controller::open_folder_path(st, folder, 100);
        st.ext_detail_idx = 0;
        st.ext_active_tab = 0;
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/31_ide_ext_registry_detail.png")) { u => render_root(u, st) };
    }
    if kind == 32 {
        // Editor IME Pre-Edit Underline + Draggable H-Scrollbar + Terminal Character-Level Selection
        st.mode = kense_workspace::MODE_IDE;
        st.ide_sidebar = true;
        st.ide_nav = kense_workspace::IDE_NAV_EXPLORER;
        let _ = app_controller::open_folder_path(st, folder, 100);
        st.editor_word_wrap = false;
        if st.editor_buf.lines.len > 2 {
            st.editor_buf.lines[2].text.append(" // very_long_horizontal_overflow_comment_to_exercise_draggable_horizontal_scrollbar_thumb_in_kstudio_editor_viewport");
        }
        st.editor_buf.cursor_line = 1;
        st.editor_buf.cursor_col = 17;
        st.active_input = app_controller::INPUT_EDITOR;
        platform_adapter::set_ime_preedit_state("zhongwen", 8, 0);
        st.ide_bottom_panel = true;
        st.ide_bottom_tab = app_controller::BOTTOM_TAB_TERMINAL;
        var ts = terminal_pty::TermSession { id: 1, slot: -1, cols: 90, rows: 10, .. };
        terminal_pty::ensure_grids(ts);
        terminal_pty::feed_bytes(ts, "kstudio@mac % k verify src/domain/lsp_protocol.k\r\nsummary: smt_verified=22 counterexamples=0\r\n");
        ts.sel_active = true;
        ts.sel_r0 = 1; ts.sel_c0 = 9;
        ts.sel_r1 = 1; ts.sel_c1 = 24;
        st.term_sessions.push(ts);
        st.active_term_idx = 0;
        let ok = gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/32_ide_ime_hscroll_term_sel.png")) { u => render_root(u, st) };
        platform_adapter::set_ime_preedit_state("", 0, 0);
        return ok;
    }
    if kind == 33 {
        // M4 Testing Explorer Sidebar + Test Gutter Badges on real test file!
        st.mode = kense_workspace::MODE_IDE;
        st.ide_sidebar = true;
        st.ide_nav = kense_workspace::IDE_NAV_TESTING;
        let _ = app_controller::open_folder_path(st, ".", 100);
        app_controller::discover_workspace_tests(st);
        if st.test_items.len >= 3 {
            st.test_items[0].status = 3; // PASSED (will aggregate to FAILED because child 2 failed!)
            st.test_items[1].status = 3;
            st.test_items[2].status = 4; // FAILED
            let fp0 = st.test_items[1].file_path[..];
            app_controller::open_file_by_full_path(st, fp0, app_controller::file_basename(fp0));
            if st.test_items[1].line > 4 {
                st.editor_scroll_line = st.test_items[1].line - 4;
            }
        }
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/33_ide_testing_explorer.png")) { u => render_root(u, st) };
    }
    if kind == 34 {
        // M3 Multi-Group 2x2 Editor Grid (4 Live Groups)
        st.mode = kense_workspace::MODE_IDE;
        st.ide_sidebar = true;
        st.ide_nav = kense_workspace::IDE_NAV_EXPLORER;
        let _ = app_controller::open_folder_path(st, folder, 100);
        app_controller::grid_split_2x2(st, 120);
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/34_ide_grid_2x2.png")) { u => render_root(u, st) };
    }
    if kind == 35 {
        // M3 Dedicated 3-Way Merge Editor
        st.mode = kense_workspace::MODE_IDE;
        st.ide_sidebar = true;
        let _ = app_controller::open_folder_path(st, folder, 100);
        text_buffer::load_text(st.editor_buf, "fn compute(x: i64) -> i64 {\n<<<<<<< HEAD\n    return x * 2;\n=======\n    return x * 3 + 1;\n>>>>>>> feature/fast-path\n}\n");
        app_controller::open_merge_editor(st, 120);
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/35_ide_merge_editor.png")) { u => render_root(u, st) };
    }
    if kind == 36 {
        // M3 Editable Side-by-Side Diff + Live Working Buffer
        st.mode = kense_workspace::MODE_IDE;
        st.ide_sidebar = true;
        let _ = app_controller::open_folder_path(st, folder, 100);
        st.diff_side_by_side = true;
        st.diff_editable = true;
        app_controller::open_diff_for_file(st, "engine.k", false, 120);
        return gpu_host::render_headless_png(ui, w, h, 2.0, str(out_dir, "/36_ide_editable_diff.png")) { u => render_root(u, st) };
    }
    return true;
}

// Render headless Metal GPU screenshots of all 24 Light + Dark screens for visual verification
fn create_deterministic_smoke_git_dir(out: u8[>..]&) -> bool {
    // The screenshot fixture is intentionally stable so the visual gate checks
    // rendering changes instead of a random temporary workspace name.
    var base: u8[>..] = [];
    guard temp_dir(base) && base.len > 0 else { return false; }
    let path = str(base[..], "/kstudio-smoke-git-38248c91b4a7b81b");
    let _ = os::remove_dir_all(path[..]);
    guard os::make_dir_all(path[..]) else { return false; }
    out.append(path[..]);
    return true;
}

fn run_smoke_screenshots(out_dir: const u8[:], zh: bool) -> bool {
    let _ = setenv("SDL_MAC_BACKGROUND_APP", "1");
    let _ = os::make_dir_all(out_dir);
    let w: i64 = 1280;
    let h: i64 = 800;

    var tmp_git: u8[>..] = [];
    guard create_deterministic_smoke_git_dir(tmp_git) else { return false; }
    defer { let _ = os::remove_dir_all(tmp_git[..]); };
    var glog: u8[>..] = [];
    var raw_g: u8[>..] = [];
    var rc_g: i32 = -1;
    let _ = git_ops::git_init(tmp_git[..], glog);
    let _ = git_ops::run_git(tmp_git[..], "config", "user.email", "dev@kstudio.local", "", "", raw_g, rc_g);
    let _ = git_ops::run_git(tmp_git[..], "config", "user.name", "KStudio Dev", "", "", raw_g, rc_g);
    let demo_k = str(tmp_git[..], "/engine.k");
    let notes_md = str(tmp_git[..], "/README.md");
    let _ = os::write_file_atomic(demo_k, "// KStudio Editor Engine\nnamespace engine;\n\nimport std;\n\nstruct EditorState {\n    line: i32 = 0,\n    col:  i32 = 0,\n}\n\nfn clamp_line(v: i64, n: i64) -> i64 {\n    // Validate lower and upper bounds\n    if v < 0 { return 0; }\n    if v >= n { return n - 1; }\n    var cur = v;\n    if cur < 0 { cur = 0; }\n    let next_row = cur + 1;\n    let safe_row = if next_row >= n { n - 1 } else { next_row };\n    let result_idx = safe_row;\n    return result_idx;\n}\n\nfn compute_layout(st: EditorState, width: i64, height: i64) -> i64 {\n    let cols = width / 8;\n    let rows = height / 20;\n    let total = cols * rows;\n    if total <= 0 { return 1; }\n    var acc: i64 = st.line + st.col;\n    acc += rows;\n    acc += cols;\n    return acc;\n}\n\nfn render_viewport(st: EditorState) -> i64 {\n    let a = clamp_line(st.line, 512);\n    let b = compute_layout(st, 1280, 800);\n    let score = a + b;\n    let clamped = if score < 0 { 0 } else { score };\n    let final_val = clamped + 1;\n    return final_val;\n}\n\nfn reset_state(st: EditorState&) {\n    st.line = 0;\n    st.col = 0;\n}\n");
    let _ = os::write_file_atomic(notes_md, "# KStudio Workspace\n\nLive Git Diff + Folding + Split Terminal.\n");
    let _ = setenv("GIT_AUTHOR_DATE", "2024-01-01T00:00:00Z");
    let _ = setenv("GIT_COMMITTER_DATE", "2024-01-01T00:00:00Z");
    let _ = git_ops::git_stage_all(tmp_git[..], glog);
    let _ = git_ops::git_commit(tmp_git[..], "feat: initial editor engine", glog);
    let _ = os::write_file_atomic(demo_k, "// KStudio Editor Engine\nnamespace engine;\n\nimport std;\n\nstruct EditorState {\n    line: i64 = 1,\n    col:  i64 = 0,\n    dirty: bool = false,\n}\n\nfn clamp_line(v: i64, n: i64) -> i64 {\n    // Validate lower and upper bounds\n    if n <= 0 { return 0; }\n    if v < 0 { return 0; }\n    if v >= n { return n - 1; }\n    var cur = v;\n    if cur < 0 { cur = 0; }\n    let next_row = cur + 1;\n    let safe_row = if next_row >= n { n - 1 } else { next_row };\n    let result_idx = safe_row;\n    return result_idx;\n}\n\nfn compute_layout(st: EditorState, width: i64, height: i64) -> i64 {\n    let cols = width / 8;\n    let rows = height / 20;\n    let total = cols * rows;\n    if total <= 0 { return 1; }\n    var acc: i64 = st.line + st.col;\n    acc += rows;\n    acc += cols;\n    return acc;\n}\n\nfn render_viewport(st: EditorState) -> i64 {\n    let a = clamp_line(st.line, 512);\n    let b = compute_layout(st, 1280, 800);\n    let score = a + b;\n    let clamped = if score < 0 { 0 } else { score };\n    let final_val = clamped + 1;\n    return final_val;\n}\n\nfn reset_state(st: EditorState&) {\n    st.line = 0;\n    st.col = 0;\n}\n");

    let kinds: i32[36] = [1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37];
    for ki in 36 {
        if !run_one_smoke(kinds[ki], out_dir, tmp_git[..], zh, w, h) { return false; }
    }

    write_stdout(str("KStudio headless GPU smoke screenshots saved to ", out_dir, " (36 screens)\n"));
    return true;
}

// Measure exact per-frame render_root / finish_frame / gpu_render latency across 120 animated frames
fn run_bench_120hz() -> bool {
    let _ = setenv("SDL_MAC_BACKGROUND_APP", "1");
    let w: i64 = 1280;
    let h: i64 = 800;
    let scale: f32 = 2.0;
    guard gfx::open_headless(w * 2, h * 2) else { return false; }
    defer gfx::close();

    var renderer = gpu_host::GpuRenderer { .. };
    guard renderer.gpu_init(scale) else { return false; }
    defer renderer.gpu_destroy();

    var ui = kui_ui::Ui { .. };
    setup_kui_theme(ui, true, false);
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, true, false);
    app_controller::override_startup_language(st, true);
    st.dark = false;
    st.headless_mode = true;
    st.reduced_motion = false;
    app_controller::enter_workspace(st);
    st.mode = kense_workspace::MODE_IDE;
    let _ = app_controller::open_folder_path(st, ".", kui_ui::now_ms());
    st.ide_bottom_panel = true;
    st.ide_bottom_tab = app_controller::BOTTOM_TAB_OUTPUT;
    st.k_tool_output.append("k verify src/domain/workspace.k --solver builtin --stats\nsummary: smt_verified=28 counterexamples=0 vacuous=0 unknown=0");

    var dl = kui_ui::DrawList { .. };
    // Warm up 2 frames
    for _ in 2 {
        if !gfx::frame() { return false; }
        ui.begin_frame(w, h, scale);
        let root = render_root(ui, st);
        kui_ui::finish_frame(ui, dl, root.idx);
        renderer.gpu_render(dl);
    }
    gfx::flush();

    // Benchmark 120 consecutive animated frames (theme morph + sidebar slide simultaneously)
    var sum_build: f64 = 0.0;
    var sum_layout: f64 = 0.0;
    var sum_gpu: f64 = 0.0;
    var max_tot: f64 = 0.0;
    var over_8ms: i64 = 0;

    for fi in 0..120 {
        if fi == 5 || fi == 65 {
            let prev_d = st.dark;
            app_controller::toggle_theme(st, ui);
            if kense_motion::trigger_theme_wipe(prev_d, st.dark, fi * 8, false) {
                renderer.gpu_capture_wipe(dl);
            }
            st.ide_sidebar = !st.ide_sidebar;
        }
        if !gfx::frame() { return false; }
        let t0 = gfx::time();
        ui.begin_frame(w, h, scale);
        let root = render_root(ui, st, fi * 8);
        let wipe_edge = kense_motion::step_theme_wipe(fi * 8);
        let t1 = gfx::time();
        kui_ui::finish_frame(ui, dl, root.idx);
        let t2 = gfx::time();
        renderer.gpu_render(dl, wipe_edge);
        let t3 = gfx::time();
        let b_ms = (t1 - t0) * 1000.0;
        let l_ms = (t2 - t1) * 1000.0;
        let g_ms = (t3 - t2) * 1000.0;
        let tot = b_ms + l_ms + g_ms;
        sum_build += b_ms;
        sum_layout += l_ms;
        sum_gpu += g_ms;
        if tot > max_tot { max_tot = tot; }
        if tot > 8.33 { over_8ms += 1; }
    }
    gfx::flush();

    let avg_b = sum_build / 120.0;
    let avg_l = sum_layout / 120.0;
    let avg_g = sum_gpu / 120.0;
    let avg_t = avg_b + avg_l + avg_g;
    var msg: u8[>..] = [];
    msg.append("BENCH 120 frames (IDE+Editor+Bottom+ThemeMorph+Sidebar @2x): ");
    msg.append("build="); format(msg, (avg_b * 100.0) as! i64);
    msg.append("x0.01ms layout="); format(msg, (avg_l * 100.0) as! i64);
    msg.append("x0.01ms gpu="); format(msg, (avg_g * 100.0) as! i64);
    msg.append("x0.01ms total="); format(msg, (avg_t * 100.0) as! i64);
    msg.append("x0.01ms max="); format(msg, (max_tot * 100.0) as! i64);
    msg.append("x0.01ms >8.33ms="); format(msg, over_8ms);
    msg.append(" quads="); format(msg, dl.quads.len);
    msg.append(" texts="); format(msg, dl.texts.len);
    msg.append(" vec_paths="); format(msg, dl.vec_paths.len);
    msg.append(" ops="); format(msg, dl.ops.len);
    msg.append(" draw_calls="); format(msg, renderer.last_draw_calls);
    msg.push('\n');
    write_stdout(msg[..]);

    // 50,000-line Large-File Typing & Scrolling 120Hz ProMotion Stress Gate!
    var big: u8[>..] = [];
    for li in 50000 {
        big.append("fn compute_metric_line(val: i64) -> i64 { return val + 1; } // row ");
        format(big, li);
        big.push('\n');
    }
    text_buffer::load_text(st.editor_buf, big[..]);
    st.lex_states_dirty = true;
    st.editor_scroll_line = 25000;
    st.editor_buf.cursor_line = 25010;
    st.editor_buf.cursor_col = 10;
    st.active_input = app_controller::INPUT_EDITOR;

    var l_sum: f64 = 0.0;
    var l_max: f64 = 0.0;
    var l_over: i64 = 0;
    for fi in 0..120 {
        // Simulate typing + scrolling on a 50,000-line file every frame
        if (fi % 4) == 0 {
            text_buffer::insert_codepoint(st.editor_buf, 'x');
            st.lex_states_dirty = true;
        }
        st.editor_scroll_line = 25000 + fi * 12;
        if !gfx::frame() { return false; }
        let t0 = gfx::time();
        ui.begin_frame(w, h, scale);
        let root = render_root(ui, st, 2000 + fi * 8);
        kui_ui::finish_frame(ui, dl, root.idx);
        renderer.gpu_render(dl);
        let dt_ms = (gfx::time() - t0) * 1000.0;
        l_sum += dt_ms;
        if dt_ms > l_max { l_max = dt_ms; }
        if dt_ms > 8.33 { l_over += 1; }
    }
    gfx::flush();
    var lmsg: u8[>..] = [];
    lmsg.append("BENCH 50k-line typing+scroll 120 frames: avg=");
    format(lmsg, ((l_sum / 120.0) * 100.0) as! i64);
    lmsg.append("x0.01ms max="); format(lmsg, (l_max * 100.0) as! i64);
    lmsg.append("x0.01ms >8.33ms="); format(lmsg, l_over);
    lmsg.append(" lines="); format(lmsg, st.editor_buf.lines.len);
    lmsg.append(" draw_calls="); format(lmsg, renderer.last_draw_calls);
    lmsg.push('\n');
    write_stdout(lmsg[..]);
    return true;
}

fn publish_automation_state(b: automation_bridge::AutomationBridge&, st: const app_controller::AppState&, frame_cnt: i64) {
    var snap = automation_bridge::AutoStateSnapshot {
        frame_count:       frame_cnt,
        screen:            st.screen,
        mode:              st.mode,
        ide_nav:           st.ide_nav,
        dark:              st.dark,
        sidebar_open:      st.ide_sidebar,
        bottom_open:       st.ide_bottom_panel,
        split_editor:      st.split_editor,
        quick_open:        st.quick_open_visible,
        settings_mode:     st.settings_mode,
        open_files_count:  st.open_files.len,
        active_file_idx:   st.active_file_idx as! i32,
        ext_installed_cnt: st.extensions.len,
        ext_gallery_cnt:   st.ext_gallery.len,
        ext_gallery_load:  st.ext_gallery_loading,
        custom_theme:      st.active_color_theme.valid,
        icons_pending:     installed_icons::pending(),
        icons_cached:      installed_icons::cached_count(),
        sidebar_w:         st.ide_sidebar_w,
        bottom_h:          st.ide_bottom_h, ..
    };
    if st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len {
        let fn_s = st.open_files[st.active_file_idx].name[..];
        let fn_n = text_buffer::snap_utf8_boundary(fn_s, 64);
        snap.editor_line = st.editor_buf.cursor_line + 1;
        snap.editor_byte_column = st.editor_buf.cursor_col + 1;
        if fn_n > 0 { snap.active_file_name.append(fn_s[0..fn_n]); }
    }
    let focused = app_controller::focused_file(st);
    if focused >= 0 && focused < st.open_files.len {
        snap.language_id.append(app_controller::document_language(st, focused, false));
        snap.language_name.append(app_controller::document_language(st, focused, true));
    }
    if st.active_color_theme.valid {
        let tl = st.active_color_theme.label[..];
        let tn = if tl.len > 64 { 64 } else { tl.len };
        if tn > 0 { snap.theme_label.append(tl[0..tn]); }
    }
    automation_bridge::publish_snapshot(b, snap);
}

fn apply_automation_action(st: app_controller::AppState&, act: const automation_bridge::AutoAction&, now_ms: i64) -> bool {
    if act.kind == automation_bridge::AUTO_SWITCH_MODE {
        // Keep the legacy automation command harmless after removing the
        // alternate workspace. It now confirms the only supported IDE surface.
        st.mode = kense_workspace::normalize_workspace_mode(st.mode);
        st.active_input = app_controller::normalize_ide_input(st.active_input);
        return true;
    } else if act.kind == automation_bridge::AUTO_NAV_EXPLORER {
        st.mode = kense_workspace::MODE_IDE; st.ide_nav = kense_workspace::IDE_NAV_EXPLORER; st.ide_sidebar = true; return true;
    } else if act.kind == automation_bridge::AUTO_NAV_SEARCH {
        st.mode = kense_workspace::MODE_IDE; st.ide_nav = kense_workspace::IDE_NAV_SEARCH; st.ide_sidebar = true; return true;
    } else if act.kind == automation_bridge::AUTO_NAV_SCM {
        st.mode = kense_workspace::MODE_IDE; st.ide_nav = kense_workspace::IDE_NAV_SCM; st.ide_sidebar = true; return true;
    } else if act.kind == automation_bridge::AUTO_NAV_DEBUG {
        st.mode = kense_workspace::MODE_IDE; st.ide_nav = kense_workspace::IDE_NAV_DEBUG; st.ide_sidebar = true; return true;
    } else if act.kind == automation_bridge::AUTO_NAV_EXTENSIONS {
        st.mode = kense_workspace::MODE_IDE; st.ide_nav = kense_workspace::IDE_NAV_EXTENSIONS; st.ide_sidebar = true;
        if !st.ext_gallery_queried && !st.ext_gallery_loading {
            app_controller::request_openvsx_query(st, 1);
        }
        return true;
    } else if act.kind == automation_bridge::AUTO_TOGGLE_SIDEBAR {
        st.ide_sidebar = !st.ide_sidebar; return true;
    } else if act.kind == automation_bridge::AUTO_TOGGLE_BOTTOM {
        st.ide_bottom_panel = !st.ide_bottom_panel; return true;
    } else if act.kind == automation_bridge::AUTO_TOGGLE_THEME {
        app_controller::change_theme(st, if st.dark { ide_state::THEME_LIGHT } else { ide_state::THEME_DARK }); return true;
    } else if act.kind == automation_bridge::AUTO_OPEN_PALETTE {
        st.quick_open_visible = true; st.qp_mode = ide_state::QP_FILES; st.active_input = app_controller::INPUT_QUICK_SEARCH; return true;
    } else if act.kind == automation_bridge::AUTO_DISMISS_OVERLAYS {
        st.quick_open_visible = false; st.ctx_kind = ide_state::CTX_NONE; st.manage_menu_open = false; return true;
    } else if act.kind == automation_bridge::AUTO_OPEN_SETTINGS {
        st.settings_mode = if st.settings_mode == ide_state::SETTINGS_CLOSED { ide_state::SETTINGS_TAB } else { ide_state::SETTINGS_CLOSED }; return true;
    } else if act.kind == automation_bridge::AUTO_TOGGLE_SPLIT {
        st.split_editor = !st.split_editor; return true;
    } else if act.kind == automation_bridge::AUTO_EXT_RESET_THEME {
        app_controller::reset_default_color_theme(st, now_ms); return true;
    }
    return false;
}

fn poll_window_launch(st: app_controller::AppState&, inbox: window_channel::Inbox&, now_ms: i64, native: bool) -> bool {
    if inbox.dir.len == 0 { return false; }
    if inbox.folder[..] != st.folder_path[..] { let _ = window_channel::publish(inbox, st.folder_path[..]); }
    var plan = resource_opener::LaunchPlan { .. };
    var key: u8[..16] = "";
    if !window_channel::receive(inbox, plan, key) { return false; }
    let ok = app_controller::accept_window_launch(st, plan, now_ms);
    let _ = window_channel::publish(inbox, st.folder_path[..]);
    if native { platform_adapter::raise_primary_window(); }
    window_channel::reply_to(inbox, key[..], ok);
    return true;
}

fn run_automation_headless_loop(st: app_controller::AppState&, ui: kui_ui::Ui&, auto_port: i32, inbox: window_channel::Inbox&) -> bool {
    var auto_bridge = automation_bridge::AutomationBridge { .. };
    guard automation_bridge::start(auto_bridge, auto_port) else { return false; }
    publish_automation_state(auto_bridge, st, 0);
    defer automation_bridge::stop(auto_bridge);

    var dl = kui_ui::DrawList { .. };
    var frame_cnt: i64 = 0;
    var now_ms: i64 = 1000;
    while !ui.quit_requested && !st.profile_switch {
        let _ = poll_window_launch(st, inbox, now_ms, false);
        var aact = automation_bridge::AutoAction { .. };
        while automation_bridge::poll_action(auto_bridge, aact) {
            if aact.kind == automation_bridge::AUTO_SHUTDOWN_BRIDGE {
                ui.quit_requested = true;
                break;
            }
            let _ = apply_automation_action(st, aact, now_ms);
        }
        let _ = app_controller::poll_workers(st, now_ms);
        let _ = app_controller::poll_terminals(st);
        ui.begin_frame(1280.0, 820.0, 1.0);
        let root = render_root(ui, st, now_ms);
        kui_ui::finish_frame(ui, dl, root.idx);
        ui.clear_events();
        frame_cnt += 1;
        publish_automation_state(auto_bridge, st, frame_cnt);
        now_ms += 16;
        stdio_proc::sleep_ms(16);
    }
    return true;
}

fn run_interactive_window(st: app_controller::AppState&, ui: kui_ui::Ui&, auto_port: i32, inbox: window_channel::Inbox&, restore_session: bool) -> bool {
    // On macOS the blocking event wait can stall a pending animation without pointer input.
    var screenshot_path: u8[>..] = [];
    let screenshot_enabled = env("KSTUDIO_SCREENSHOT_PATH", screenshot_path) && screenshot_path.len > 0;
    if screenshot_enabled {
        // The screenshot contract targets the IDE welcome workbench, matching
        // Rust `--screenshot` after its startup transition has completed.
        st.reduced_motion = true;
        app_controller::enter_workspace(st);
        st.ide_sidebar = false;
        st.sidebar_peek = false;
        st.show_welcome_startup = ide_state::capture_welcome_startup_visibility(screenshot_enabled, st.show_welcome_startup);
        // The capture boundary must not inherit a previously closed welcome
        // tab from the user's profile. Rust screenshot mode always presents
        // the deterministic welcome workbench, so pin the tab visible here.
        st.welcome_tab_visible = ide_state::capture_welcome_visibility(screenshot_enabled, st.welcome_tab_visible);
        for wi in st.walkthrough_done.len { st.walkthrough_done[wi] = false; }
    }
    var init_w = ide_state::clamp_win_dim(st.win_init_w, 800, 4096, 1280) as! i32;
    var init_h = ide_state::clamp_win_dim(st.win_init_h, 560, 2560, 820) as! i32;
    if screenshot_enabled {
        var width_text: u8[>..] = [];
        var height_text: u8[>..] = [];
        let width_ok = env("KSTUDIO_SCREENSHOT_WIDTH", width_text);
        let height_ok = env("KSTUDIO_SCREENSHOT_HEIGHT", height_text);
        if width_ok {
            let width_value, width_parsed = parse_int(width_text[..]);
            if width_parsed && width_value >= 800 && width_value <= 4096 { init_w = width_value as! i32; }
        }
        if height_ok {
            let height_value, height_parsed = parse_int(height_text[..]);
            if height_parsed && height_value >= 560 && height_value <= 2560 { init_h = height_value as! i32; }
        }
    }
    let paced_idle = platform_adapter::is_macos() && auto_port <= 0 && !screenshot_enabled;
    let win_flags = if paced_idle || auto_port > 0 || screenshot_enabled { gfx::WINDOW_RESIZABLE } else { gfx::WINDOW_RESIZABLE | gfx::WAIT_WHEN_IDLE };
    guard gfx::open("KStudio", init_w, init_h, win_flags) else { return false; }
    defer gfx::close();
    let desktop_pointer = platform_adapter::kense_os_surface();
    if desktop_pointer && !platform_adapter::use_desktop_pointer() { return false; }
    // gfx::close restores the SDL system cursor before destroying its window.
    // End the desktop-owned focus first, after all save decisions are final.
    defer { if desktop_pointer { platform_adapter::release_desktop_pointer(); } };
    var trace_value: u8[>..] = [];
    let trace_start = env("KSTUDIO_TRACE_STARTUP", trace_value) && trace_value[..] == "1";
    var fence_value: u8[>..] = [];
    let trace_fence = trace_start && env("KSTUDIO_TRACE_GPU_FENCE", fence_value) && fence_value[..] == "1";
    if trace_start { write_stderr("KStudio opened window\n"); }
    var services_pending = kense_os_launch::defer_services(desktop_pointer, st.folder_open,
        st.open_files.len, auto_port > 0 || screenshot_enabled);
    // Recover before the first draw even when background jobs are idle.
    if services_pending && restore_session {
        st.pending_hot_backup_notice = app_controller::restore_hot_backups(st, false);
        if st.open_files.len > 0 {
            let recovered = st.pending_hot_backup_notice;
            guard app_controller::start_runtime_workers(st, false, false) else { return false; }
            st.pending_hot_backup_notice = recovered;
            services_pending = false;
        }
    } else if !services_pending {
        guard app_controller::start_runtime_workers(st, false, restore_session) else { return false; }
    }
    let close_slot = platform_adapter::begin_window_events();
    if close_slot == 0 { return false; }
    defer app_controller::finish_native_window(st, close_slot);
    gfx::text_input(true);

    // GPU screenshot mode captures the swapchain content directly. Keep native
    // titlebar installation out of this path so the capture boundary matches
    // Rust `--screenshot` and excludes AppKit chrome.
    app_controller::sync_system_theme(st, platform_adapter::system_dark(st.system_dark));
    let ns_win = if screenshot_enabled { 0 } else { platform_adapter::install_window_chrome(st.dark) };
    let status_icon = platform_adapter::install_status_icon(ns_win);
    defer platform_adapter::remove_status_icon(status_icon);
    if trace_start && status_icon != 0 { write_stderr("KStudio status icon ready\n"); }
    var menubar = desktop_menu::Session { .. };
    var menu_host = macos::MenuHost { .. };
    defer desktop_menu::release(menubar, menu_host);
    if st.win_init_x != -9999 && st.win_init_y != -9999 {
        let _ = platform_adapter::restore_window_pos(st.win_init_x, st.win_init_y, st.win_init_w);
    }

    var renderer = gpu_host::GpuRenderer { .. };
    // The packed fallback atlas includes the entire CJK range. Baking at
    // Retina density times 150% would exceed the 16384-pixel texture limit.
    // Keep it at display density. Core Text rasterizes at the full UI scale.
    let scale = min(2.0, max(1.0, gfx::pixel_density()));
    if trace_start { write_stderr("KStudio starting GPU renderer\n"); }
    guard renderer.gpu_init(scale) else { return false; }
    if trace_start { write_stderr("KStudio GPU renderer ready\n"); }
    defer renderer.gpu_destroy();

    var dl = kui_ui::DrawList { .. };
    var have_frame = false;
    var need_settle = false;
    var last_caret_phase: i64 = -1;
    var last_lw: f32 = 0.0;
    var last_lh: f32 = 0.0;
    var last_pd: f32 = 0.0;
    var auto_bridge = automation_bridge::AutomationBridge { .. };
    var auto_frame_cnt: i64 = 0;
    if auto_port > 0 {
        let _ = automation_bridge::start(auto_bridge, auto_port);
        publish_automation_state(auto_bridge, st, 0);
    }
    defer automation_bridge::stop(auto_bridge);

    var recorded_ms: i64 = -1;
    var slow_present = false;
    while true {
        if trace_start { write_stderr("KStudio awaiting gfx frame\n"); }
        if !gfx::frame() { break; }
        if ui.quit_requested || st.quit_confirmed || st.profile_switch { break; }
        // High-resolution monotonic clock for jitter-free 120Hz (8.33ms) spring integration
        let now_ms = (gfx::time() * 1000.0) as! i64;
        if recorded_ms >= 0 {
            // Measure the frame immediately following a submission. An idle
            // wait with no draw must not count as a slow presentation.
            slow_present = desktop_pointer && kense_motion::theme_elapsed_ms(recorded_ms, now_ms) == 380;
            if trace_start { write_stderr(str("KStudio next frame after draw ms=", now_ms - recorded_ms, "\n")); }
            recorded_ms = -1;
        }
        let sc = gfx::screen_size();
        app_controller::sync_system_theme(st, platform_adapter::system_dark(st.system_dark));
        // Keep the native window in points. Layout, input and drawing share
        // the same expanded pixel density for the entire frame.
        let zoom = st.ui_scale_percent / 100.0;
        let density = max(1.0, gfx::pixel_density());
        let pd = density * zoom;
        if last_pd > 0.0 && abs(last_pd - pd) > 0.01 {
            ui.mouse_pos.x *= last_pd / pd;
            ui.mouse_pos.y *= last_pd / pd;
            st.ime_caret_dirty = true;
        }
        let lw = sc.x / pd;
        let lh = sc.y / pd;
        st.win_lw = lw;
        st.win_lh = lh;
        if trace_start && (lw != last_lw || lh != last_lh) {
            write_stderr(str("KStudio logical size ", lw as! i64, "x", lh as! i64, "\n"));
        }

        if platform_adapter::take_window_close(close_slot) {
            app_controller::request_window_close(st, now_ms);
            if st.quit_confirmed { break; }
            ui.request_animation_frame();
        }
        var drop_p: u8[>..] = [];
        if platform_adapter::take_dropped_path(drop_p) {
            app_controller::handle_dropped_file(st, drop_p[..], now_ms);
        }
        if desktop_pointer {
            // gfx restores the client cursor on focus loss.
            for event in gfx::events() {
                if event.kind == gfx::EVENT_FOCUS_LOST && !platform_adapter::use_desktop_pointer() { return false; }
            }
        }
        gpu_host::feed_gfx_events(ui, desktop_pointer || st.resize_hover != app_controller::RESIZE_NONE || st.resize_target != app_controller::RESIZE_NONE, pd);
        let composing = platform_adapter::take_preedit_change();
        if composing { ui.request_animation_frame(); }
        // Any discrete action (click/key/text/wheel) requests 1 follow-up frame so overlays & views
        // stay 100% in sync immediately on the next 8.33ms vsync without waiting for mouse movement.
        var discrete_ev = false;
        for ev in ui.events {
            if ev.kind != kui_ui::UiEventKind.MouseMove {
                discrete_ev = true;
                break;
            }
        }

        var auto_changed = poll_window_launch(st, inbox, now_ms, true);
        if services_pending && kense_os_launch::services_requested(discrete_ev, auto_changed || drop_p.len > 0 || st.folder_open, st.open_files.len > 0) {
            if trace_start { write_stderr("KStudio starting workspace services\n"); }
            guard app_controller::start_runtime_workers(st, false, false) else { return false; }
            services_pending = false;
            ui.request_animation_frame();
        }
        let resized_panel = app_controller::handle_panel_resizing(st, ui, lw, lh);
        let peek_changed = app_controller::handle_sidebar_peek(st, ui, lw, lh, now_ms);
        if desktop_menu::poll(menubar, menu_host, st, ui, ns_win, now_ms) { auto_changed = true; }
        if st.quit_confirmed { break; }
        if auto_bridge.active {
            var aact = automation_bridge::AutoAction { .. };
            while automation_bridge::poll_action(auto_bridge, aact) {
                if apply_automation_action(st, aact, now_ms) { auto_changed = true; }
            }
        }
        let worker_changed = !services_pending && app_controller::poll_workers(st, now_ms);
        let term_changed = app_controller::poll_terminals(st);
        if term_changed { st.term_active_until_ms = now_ms + 450; }
        if auto_bridge.active && (auto_changed || worker_changed) {
            publish_automation_state(auto_bridge, st, auto_frame_cnt);
        }

        if (st.update_popover_open && discrete_ev) ||
           (st.restart_pending && now_ms >= 0 && window_lifecycle::idle_elapsed(st.restart_idle_since, now_ms)) {
            app_controller::capture_window_bounds(st);
        }
        if st.restart_pending {
            let active = ui.events.len > 0 || ui.mouse_down_left || auto_changed || st.resize_target != app_controller::RESIZE_NONE;
            if app_controller::advance_restart(st, false, active, now_ms) { break; }
            if !st.restart_pending { ui.request_animation_frame(); }
        }
        let caret_even = (now_ms / 520) % 2 == 0;
        let caret_phase = kense_motion::caret_phase(st.active_input != app_controller::INPUT_NONE, st.reduced_motion || slow_present, caret_even);
        let caret_flipped = caret_phase != last_caret_phase;

        let dpi_changed = last_pd > 0.0 && abs(pd - last_pd) > 0.01;
        let resized = abs(lw - last_lw) > 0.01 || abs(lh - last_lh) > 0.01 || dpi_changed;
        let atlas_density = min(2.0, density);
        if abs(atlas_density - renderer.atlas_scale) > 0.01 {
            guard renderer.gpu_rebuild_atlas(atlas_density) else { return false; }
        }
        if resized {
            app_controller::capture_window_bounds(st);
            kense_motion::settle_theme_wipe();
            if ns_win != 0 {
                platform_adapter::position_traffic_lights(ns_win, 40.0);
            }
        }
        let active_anim = st.screen == kense_workspace::SCREEN_SPLASH ||
                          kense_motion::is_animating() ||
                          kense_motion::is_theme_wipe_active() ||
                          st.sidebar_peek_leave_ms > 0 ||
                          st.appearance_dirty ||
                          st.k_tool_running ||
                          st.ws_git_busy ||
                          st.search_pending ||
                          st.ext_gallery_loading ||
                          st.ext_installing_id.len > 0 ||
                          st.ext_search_pending ||
                          st.update_state == release_info::UPD_CHECKING ||
                          st.update_state == release_info::UPD_DOWNLOADING ||
                          (now_ms < st.term_active_until_ms) ||
                          (st.toast_text.len > 0 && now_ms < st.toast_until_ms);

        // Fast-path skip on idle frames OR pure MouseMove when hovered element did not change (0.00ms!)
        let only_mouse_move = ui.events.len > 0 && !discrete_ev;
        var dispatched = false;
        if have_frame && !ui.needs_redraw && !need_settle && !caret_flipped && !resized && !resized_panel && !peek_changed && !active_anim && !worker_changed && !term_changed && !auto_changed {
            if ui.events.len == 0 {
                if paced_idle { let _ = platform_adapter::wait_for_input(0, 32); }
                continue;
            }
            if only_mouse_move && !st.middle_scroll_active && !ui.mouse_down_left && st.resize_target == app_controller::RESIZE_NONE && ui.root_node >= 0 {
                let prev_hov = ui.hovered_eid;
                let prev_cur = ui.active_cursor;
                kui_ui::dispatch_events(ui);
                dispatched = true;
                if ui.hovered_eid == prev_hov && ui.active_cursor == prev_cur && !ui.needs_redraw {
                    ui.clear_events();
                    continue;
                }
            }
        }
        need_settle = discrete_ev;

        if !dispatched && st.resize_target == app_controller::RESIZE_NONE && ui.root_node >= 0 && ui.events.len > 0 {
            kui_ui::dispatch_events(ui);
        }
        let prev_dark = st.dark;
        let was_wiping = kense_motion::is_theme_wipe_active();
        ui.begin_frame(lw, lh, pd);
        var root = render_root(ui, st, now_ms, slow_present);

        // Kense website Reversible Frozen-Viewport Theme Reveal Wipe:
        // If user toggled theme this frame, freeze the previous `dl` into GPU `wipe_tex` (<0.12ms)
        // and immediately rebuild `root` in the crisp new theme underneath the sweeping curtain!
        if st.dark != prev_dark {
            let need_capture = kense_motion::trigger_theme_wipe(prev_dark, st.dark, now_ms, st.reduced_motion || slow_present);
            if need_capture && have_frame {
                renderer.gpu_capture_wipe(dl);
            }
            ui.clear_events();
            ui.begin_frame(lw, lh, pd);
            root = render_root(ui, st, now_ms, slow_present);
            ui.request_animation_frame();
        }

        let wipe_edge = kense_motion::step_theme_wipe(now_ms);
        // Workspace mode transitions are retired with the removed Agents
        // surface. The compositor remains available for theme transitions.
        let morph_t: f32 = -1.0;
        // If a reversed wipe just finished back at 0.0, ensure the live layer switches cleanly to final `st.dark`
        if was_wiping && wipe_edge < 0.0 {
            ui.clear_events();
            ui.begin_frame(lw, lh, pd);
            root = render_root(ui, st, now_ms, slow_present);
        }

        kui_ui::finish_frame(ui, dl, root.idx);
        if kense_os_launch::settle_before_present(slow_present, discrete_ev,
            was_wiping || wipe_edge >= 0.0 || prev_dark != st.dark,
            st.profile_switch || st.quit_confirmed || ui.quit_requested) {
            // Run hit testing and layout against the updated tree. Clear all
            // discrete events first so commands and edits execute only once.
            ui.clear_events();
            ui.begin_frame(lw, lh, pd);
            root = render_root(ui, st, now_ms, slow_present);
            kui_ui::finish_frame(ui, dl, root.idx);
            need_settle = false;
            if trace_start { write_stderr("KStudio settled input before present\n"); }
        }
        // Input dispatch and the final layout can both move focus.
        last_caret_phase = kense_motion::caret_phase(st.active_input != app_controller::INPUT_NONE, ui.reduced_motion, caret_even);
        sync_window_drag_zones(ui, st, lw, zoom);
        if ns_win != 0 {
            let toggle = ui.bounds_of(kui_ui::eid_hash("kense-ide-sb-toggle"));
            let height: f64 = if toggle.size.height > 0.0 { toggle.origin.y * 2.0 + toggle.size.height } else { 40.0 };
            platform_adapter::position_traffic_lights(ns_win, height * zoom, trace_start && toggle.size.height > 0.0);
        }
        let wvb = ui.bounds_of(kui_ui::eid_hash("kense-ed-webview-slot"));
        st.webview_rect_x = (wvb.origin.x * zoom) as! i32;
        st.webview_rect_y = (wvb.origin.y * zoom) as! i32;
        st.webview_rect_w = (wvb.size.width * zoom) as! i32;
        st.webview_rect_h = (wvb.size.height * zoom) as! i32;
        app_controller::sync_native_webview_frame(st, ns_win, (lh * zoom) as! i32);
        ui.clear_events();
        var comp_edge: f32 = -1.0;
        var comp_dir: f32 = 1.0;
        var comp_mode: f32 = 0.0;
        var wipe_hole = float4 { 0.0, 0.0, 0.0, 0.0 };
        if wipe_edge >= 0.0 && lw > 1.0 && lh > 1.0 {
            comp_edge = wipe_edge;
            comp_dir = kense_motion::theme_wipe_dir();
            comp_mode = 0.0;
            let hb = ui.bounds_of(kui_ui::eid_hash(kense_theme::THEME_BTN_ID));
            if hb.size.width > 1.0 && hb.size.height > 1.0 {
                wipe_hole = float4 {
                    hb.origin.x / lw,
                    hb.origin.y / lh,
                    (hb.origin.x + hb.size.width) / lw,
                    (hb.origin.y + hb.size.height) / lh,
                };
            }
        } else if morph_t >= 0.0 && lh > 1.0 {
            comp_edge = morph_t;
            comp_dir = kense_motion::mode_morph_dir();
            comp_mode = 1.0;
            // Preserve persistent live 40px titlebar (traffic lights + gliding 2-icon mode pill)
            wipe_hole = float4 { 0.0, 40.0 / lh, 1.0, 1.0 };
        }
        if st.ime_caret_dirty {
            platform_adapter::set_ime_caret_rect((st.ime_caret_x as! f32 * zoom) as! i32,
                (st.ime_caret_y as! f32 * zoom) as! i32, 2, (st.ime_caret_h as! f32 * zoom) as! i32);
            st.ime_caret_dirty = false;
        }
        if trace_start && !have_frame { write_stderr("KStudio workbench layout ready\n"); }
        renderer.gpu_render(dl, comp_edge, comp_dir, wipe_hole, comp_mode);
        if desktop_pointer || trace_start { recorded_ms = (gfx::time() * 1000.0) as! i64; }
        if trace_start {
            write_stderr(str("KStudio workbench draw recorded frame=", auto_frame_cnt, " calls=", renderer.last_draw_calls, " reused_clear=", if renderer.reused_clear { 1 } else { 0 }, " frame_record_ms=", recorded_ms - now_ms, "\n"));
            if discrete_ev || composing {
                let index = app_controller::focused_file(st);
                let dirty = index >= 0 && app_controller::file_dirty(st, index);
                write_stderr(str("KStudio input tabs=", st.open_files.len, " focus=", st.active_input, " picker=", if st.quick_open_visible { st.qp_mode } else { -1 }, " dirty=", if dirty { 1 } else { 0 }, " preedit_bytes=", platform_adapter::ime_preedit_text().len, "\n"));
                write_stderr(str("KStudio editor panes=", st.grid_group_count, " active=", index,
                    " matches=", st.find_matches.len, " replacement_bytes=", st.find_replace.len,
                    " find=", if st.find_open { 1 } else { 0 }, " focus=", st.active_input, "\n"));
                write_stderr(str("KStudio layout sidebar=", if st.ide_sidebar { 1 } else { 0 },
                    " bottom=", if st.ide_bottom_panel { 1 } else { 0 }, " tab=", st.ide_bottom_tab,
                    " picker=", if st.quick_open_visible { st.qp_mode } else { -1 },
                    " right=", if st.ide_right_panel { 1 } else { 0 }, "\n"));
            }
            if trace_fence {
                // Diagnostic only. Separate rendering from the swapchain blit.
                gfx::flush();
                let completed_ms = (gfx::time() * 1000.0) as! i64;
                write_stderr(str("KStudio GPU fence wait ms=", completed_ms - recorded_ms, "\n"));
            }
        }
        if screenshot_enabled && auto_frame_cnt == 0 {
            if !gfx::screenshot(screenshot_path[..]) {
                write_stderr(str("KStudio GPU screenshot failed: ", screenshot_path[..], "\n"));
                return false;
            }
            write_stdout(str("KStudio GPU screenshot saved to ", screenshot_path[..], "\n"));
            break;
        }
        if st.appearance_dirty {
            st.appearance_dirty = app_controller::appearance_pending(st.appearance_dirty, kense_motion::is_theme_wipe_active());
            if !st.appearance_dirty && ns_win != 0 {
                platform_adapter::set_window_appearance(ns_win, st.dark);
            }
        }
        have_frame = true;
        auto_frame_cnt += 1;
        if auto_bridge.active { publish_automation_state(auto_bridge, st, auto_frame_cnt); }
        last_lw = lw;
        last_lh = lh;
        last_pd = pd;
        if st.profile_switch || st.quit_confirmed || ui.quit_requested { break; }
    }
    return true;
}

fn main() {
    // The Kense OS desktop already routes a click to the chosen client.
    // Wayland may send keyboard focus and that first press in one batch.
    if platform_adapter::kense_os_surface() && !setenv("SDL_MOUSE_FOCUS_CLICKTHROUGH", "1") {
        abort("KStudio could not configure Wayland mouse input");
    }
    let argv = args();
    if argv.len == 2 && argv[1] == "--version" {
        print("KStudio ", release_info::APP_VERSION);
        return;
    }
    var smoke_mode = false;
    var bench_mode = false;
    var smoke_dir: u8[..256] = "build/smoke";
    var zh = platform_adapter::system_is_zh();
    var lang_override = false;
    var skip_intro = false;
    var start_mode = kense_workspace::MODE_IDE;
    var launch_mode: u8[>..] = [];
    var mode_override = platform_adapter::kense_os_surface() || (env("KSTUDIO_MODE", launch_mode) && launch_mode[..] == "ide");
    var start_dark = false;
    var theme_override = false;
    var auto_port: i32 = 0;
    var auto_headless = false;
    var launch = resource_opener::LaunchPlan { .. };
    var literal_paths = false;
    var window_mode = window_routing::AUTO;
    var migrate_source: u8[..512] = "";

    var i: i64 = 1;
    while i < argv.len {
        let a = argv[i];
        if literal_paths {
            app_controller::collect_launch_target(launch, a);
            i += 1;
        } else if a == "--" {
            literal_paths = true;
            i += 1;
        } else if a == "--new-window" || a == "-n" {
            window_mode = window_routing::NEW;
            i += 1;
        } else if a == "--reuse-window" || a == "-r" {
            window_mode = window_routing::REUSE;
            i += 1;
        } else if a == "--smoke" {
            smoke_mode = true;
            if i + 1 < argv.len && argv[i + 1].len > 0 && argv[i + 1].len <= 256 && argv[i + 1][0] != '-' {
                smoke_dir.clear();
                smoke_dir.append(argv[i + 1]);
                i += 2;
            } else {
                i += 1;
            }
        } else if a == "--bench" {
            bench_mode = true;
            i += 1;
        } else if a == "--zh" {
            zh = true;
            lang_override = true;
            i += 1;
        } else if a == "--en" {
            zh = false;
            lang_override = true;
            i += 1;
        } else if a == "--dark" {
            start_dark = true;
            theme_override = true;
            i += 1;
        } else if a == "--light" {
            start_dark = false;
            theme_override = true;
            i += 1;
        } else if a == "--skip-splash" {
            skip_intro = true;
            i += 1;
        } else if a == "--ide" {
            start_mode = kense_workspace::MODE_IDE;
            mode_override = true;
            i += 1;
        } else if a == "--automation-port" && i + 1 < argv.len {
            let pval, okp = parse_int(argv[i + 1]);
            if okp && pval > 1024 && pval < 65535 { auto_port = pval as! i32; }
            skip_intro = true;
            i += 2;
        } else if a == "--automation-headless" {
            auto_headless = true;
            skip_intro = true;
            i += 1;
        } else if a == "--migrate-rust-profile" && i + 1 < argv.len {
            migrate_source.clear();
            let src_arg = argv[i + 1];
            let take = if src_arg.len > 512 { 512 } else { src_arg.len };
            if take > 0 { migrate_source.append(src_arg[0..take]); }
            i += 2;
        } else if a.len > 0 && a[0] != '-' {
            app_controller::collect_launch_target(launch, a);
            i += 1;
        } else {
            i += 1;
        }
    }

    if bench_mode {
        defer installed_icons::shutdown();
        if !run_bench_120hz() {
            abort("KStudio 120Hz benchmark failed");
        }
        return;
    }

    if migrate_source.len > 0 {
        var target: u8[>..] = [];
        var report = profile_migration::MigrationReport { .. };
        if !kense_storage::data_dir(target) || !profile_migration::migrate_profile(migrate_source[..], target[..], report) {
            write_stdout(str("KStudio profile migration failed: ", report.message[..], "\n"));
            return;
        }
        write_stdout(str("KStudio profile migration completed: ", report.target_profile[..], "/migration-report.json\n"));
        return;
    }

    if smoke_mode {
        defer installed_icons::shutdown();
        if !run_smoke_screenshots(smoke_dir[..], zh) {
            abort("KStudio smoke screenshot render failed");
        }
        return;
    }

    if window_mode != window_routing::NEW && (auto_port == 0 || window_mode == window_routing::REUSE) &&
       (window_mode == window_routing::REUSE || launch.folders.len > 0 || launch.files.len > 0) {
        var selected = user_profiles::Profile { .. };
        var dir: u8[>..] = [];
        if user_profiles::begin_session(selected) && user_profiles::session_dir(dir) {
            let result = window_channel::forward(dir[..], launch, window_mode);
            if result == window_channel::ACCEPTED { return; }
            if result == window_channel::REFUSED {
                write_stderr(if zh { "现有窗口无法打开目标，请检查当前操作和未保存的更改。\n" } else { "Existing window could not open the request. Check active tasks and unsaved edits.\n" });
                return;
            }
            if result == window_channel::UNCERTAIN {
                write_stderr(if zh { "窗口已接收请求，但未及时确认。\n" } else { "Window claimed the request but did not acknowledge it in time.\n" });
                return;
            }
        }
    }
    var first = true;
    loop {
        if !run_profile(zh, first && lang_override, first && mode_override, start_mode, first && theme_override,
                        start_dark, skip_intro, launch, auto_headless, auto_port, !first, first && window_mode == window_routing::NEW) { break; }
        first = false;
    }
}

// Release the old window and workers before pinning the next profile.
// A CLI target belongs only to the original invocation.
fn run_profile(zh: bool, lang_override: bool, mode_override: bool, start_mode: i32, theme_override: bool,
               start_dark: bool, skip_intro: bool, launch: const resource_opener::LaunchPlan&, auto_headless: bool, auto_port: i32, switched: bool, fresh: bool) -> bool {
    var ui = kui_ui::Ui { .. };
    var st = app_controller::AppState { .. };
    let folder = if !switched && !fresh && !launch.rejected && launch.folders.len > 0 { launch.folders[0].path[..] } else { "" };
    let eager_workers = auto_headless && auto_port > 0;
    app_controller::init_app(st, zh, eager_workers, !fresh, folder, folder.len == 0 || launch.files.len == 0, mode_override);
    if lang_override { app_controller::override_startup_language(st, zh); }
    if mode_override { st.mode = start_mode; }
    if theme_override { st.dark = start_dark; st.theme_override = true; }
    setup_kui_theme(ui, st.zh, st.dark);
    if kense_os_launch::opens_editor(mode_override, switched, fresh) { app_controller::enter_workspace(st); }
    else if skip_intro { app_controller::skip_splash(st); }
    if !switched && (launch.rejected || launch.folders.len > 0 || launch.files.len > 0) &&
       !app_controller::open_launch_plan(st, launch, kui_ui::now_ms()) {
        app_controller::show_toast(st, if st.zh { "无法打开启动目标" } else { "Could not open launch target" }, kui_ui::now_ms());
    }
    defer app_controller::shutdown_app(st);

    var inbox = window_channel::Inbox { .. };
    let _ = window_channel::start(inbox, st.data_dir[..], st.folder_path[..]);
    defer window_channel::stop(inbox);
    if auto_headless && auto_port > 0 {
        if !run_automation_headless_loop(st, ui, auto_port, inbox) {
            abort("failed to start KStudio automation bridge");
        }
        return st.profile_switch;
    }
    var extension_interaction_mode: u8[>..] = [];
    if !env("KSTUDIO_EXTENSION_INTERACTION", extension_interaction_mode) ||
       (extension_interaction_mode[..] != "ui" && extension_interaction_mode[..] != "cancel") {
        let _ = setenv("KSTUDIO_EXTENSION_INTERACTION", "ui");
    }
    if !run_interactive_window(st, ui, auto_port, inbox, !fresh) {
        abort("failed to open native KStudio desktop window");
    }
    return st.profile_switch;
}
