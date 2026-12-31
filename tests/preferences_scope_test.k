import std;
import os;
import json;
import kgpui;
import kui;
import kstudio from "..";
import kstudio.src.domain.preferences;
import kstudio.src.domain.profile_catalog;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.infrastructure.terminal_pty;
import kstudio.src.infrastructure.lsp_client;
import kstudio.src.interfaces.context_menu;
import kstudio.src.domain.ide_state;
import kstudio.src.infrastructure.storage;
import kstudio.src.application.app_controller;
import kstudio.src.interfaces.motion;
import kstudio.src.interfaces.settings_view;

var now_ms: i64 = 1000;

fn frame(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    now_ms += 16;
    kense_motion::begin_frame(now_ms, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let root = settings_view::render_settings_body(ui, st, now_ms, false);
    kui_ui::finish_frame(ui, dl, root.idx);
    ui.clear_events();
}

fn click(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, id: u64) {
    let b = ui.bounds_of(id);
    assert(b.size.width > 0.0 && b.size.height > 0.0);
    let x = b.origin.x + b.size.width * 0.5;
    let y = b.origin.y + b.size.height * 0.5;
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: x, y: y, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: x, y: y, button: 1, clicks: 1, .. }, "");
    kui_ui::dispatch_events(ui);
    frame(ui, st, dl);
    frame(ui, st, dl);
}

fn choose(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, key: const u8[:], control: const u8[:]) {
    st.settings_search.clear();
    st.settings_search.append(key);
    frame(ui, st, dl);
    frame(ui, st, dl);
    click(ui, st, dl, kui_ui::eid_hash(control));
}

fn check_switches(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    st.settings_search.clear();
    st.settings_search.append("workbench.panel.alignment");
    frame(ui, st, dl);
    frame(ui, st, dl);
    click(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("set-panel-align"), 3));
    assert(st.panel_align == ide_state::PANEL_ALIGN_JUSTIFY && st.workspace_dirty);
    st.settings_search.clear();
    st.settings_search.append("editor.stickyScroll.maxLineCount");
    frame(ui, st, dl);
    frame(ui, st, dl);
    click(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("set-sticky-lines"), 1));
    assert(st.sticky_lines == 1);
    st.catalog.shell_count = 1;
    st.catalog.shells[0].name.append("Dev");
    st.catalog.name_count = 1;
    st.catalog.names[0].value.append("Strict");
    choose(ui, st, dl, "terminal.integrated.defaultProfile", "set-terminal-profile");
    assert(st.terminal_profile[..] == "Dev");
    choose(ui, st, dl, "editor.inspectionProfile", "set-inspection-profile");
    assert(st.inspection_profile[..] == "Strict");
    click(ui, st, dl, kui_ui::eid_hash("set-inspection-profile"));
    assert(st.inspection_profile.len == 0);
    choose(ui, st, dl, "terminal.integrated.defaultProfile", "set-terminal-profile");
    assert(st.terminal_profile.len == 0);
    st.settings_search.clear();
    st.settings_search.append("terminal.integrated.fontSize");
    frame(ui, st, dl);
    frame(ui, st, dl);
    click(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("set-term-font"), 3));
    assert(st.terminal_font_size == 16);
    st.settings_search.clear();
    st.settings_search.append("editor.hover.delay");
    frame(ui, st, dl);
    frame(ui, st, dl);
    click(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("set-hover-delay"), 4));
    assert(st.hover_delay_ms == 1000);
    for id in preferences::COUNT {
        let name = preferences::key(id);
        let def = preferences::default_on(id);
        assert(preferences::lookup(name) == id && app_controller::preference(st, id) == def);
        choose(ui, st, dl, name, str("toggle-", name));
        assert(app_controller::preference(st, id) != def);
        st.ctx_setting_key.clear();
        st.ctx_setting_key.append(name);
        context_menu::execute_action(st, 100, 1000);
        assert(app_controller::preference(st, id) == def);
    }
    write_stdout("PASS profile switches searchable, clickable and individually resettable\n");
    let before_show_open_editors = st.show_open_editors;
    choose(ui, st, dl, "explorer.showOpenEditors", "toggle-explorer.showOpenEditors");
    assert(st.show_open_editors != before_show_open_editors);
    click(ui, st, dl, kui_ui::eid_hash("toggle-explorer.showOpenEditors"));
    assert(st.show_open_editors == before_show_open_editors);
    let before_notif_dnd = st.notif_dnd;
    choose(ui, st, dl, "notifications.doNotDisturb", "toggle-notifications.doNotDisturb");
    assert(st.notif_dnd != before_notif_dnd);
    click(ui, st, dl, kui_ui::eid_hash("toggle-notifications.doNotDisturb"));
    assert(st.notif_dnd == before_notif_dnd);
    let before_sb_show_branch = st.sb_show_branch;
    choose(ui, st, dl, "workbench.statusBar.branch", "toggle-workbench.statusBar.branch");
    assert(st.sb_show_branch != before_sb_show_branch);
    click(ui, st, dl, kui_ui::eid_hash("toggle-workbench.statusBar.branch"));
    assert(st.sb_show_branch == before_sb_show_branch);
    let before_sb_show_problems = st.sb_show_problems;
    choose(ui, st, dl, "workbench.statusBar.problems", "toggle-workbench.statusBar.problems");
    assert(st.sb_show_problems != before_sb_show_problems);
    click(ui, st, dl, kui_ui::eid_hash("toggle-workbench.statusBar.problems"));
    assert(st.sb_show_problems == before_sb_show_problems);
    let before_sb_show_run = st.sb_show_run;
    choose(ui, st, dl, "workbench.statusBar.run", "toggle-workbench.statusBar.run");
    assert(st.sb_show_run != before_sb_show_run);
    click(ui, st, dl, kui_ui::eid_hash("toggle-workbench.statusBar.run"));
    assert(st.sb_show_run == before_sb_show_run);
    let before_sb_show_indent = st.sb_show_indent;
    choose(ui, st, dl, "workbench.statusBar.indentation", "toggle-workbench.statusBar.indentation");
    assert(st.sb_show_indent != before_sb_show_indent);
    click(ui, st, dl, kui_ui::eid_hash("toggle-workbench.statusBar.indentation"));
    assert(st.sb_show_indent == before_sb_show_indent);
    let before_sb_show_encoding = st.sb_show_encoding;
    choose(ui, st, dl, "workbench.statusBar.encoding", "toggle-workbench.statusBar.encoding");
    assert(st.sb_show_encoding != before_sb_show_encoding);
    click(ui, st, dl, kui_ui::eid_hash("toggle-workbench.statusBar.encoding"));
    assert(st.sb_show_encoding == before_sb_show_encoding);
    let before_sb_show_eol = st.sb_show_eol;
    choose(ui, st, dl, "workbench.statusBar.eol", "toggle-workbench.statusBar.eol");
    assert(st.sb_show_eol != before_sb_show_eol);
    click(ui, st, dl, kui_ui::eid_hash("toggle-workbench.statusBar.eol"));
    assert(st.sb_show_eol == before_sb_show_eol);
    let before_sb_show_lang = st.sb_show_lang;
    choose(ui, st, dl, "workbench.statusBar.language", "toggle-workbench.statusBar.language");
    assert(st.sb_show_lang != before_sb_show_lang);
    click(ui, st, dl, kui_ui::eid_hash("toggle-workbench.statusBar.language"));
    assert(st.sb_show_lang == before_sb_show_lang);
    let before_editor_word_wrap = st.editor_word_wrap;
    choose(ui, st, dl, "editor.wordWrap", "kense-set-wrap");
    assert(st.editor_word_wrap != before_editor_word_wrap);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-wrap"));
    assert(st.editor_word_wrap == before_editor_word_wrap);
    let before_editor_minimap = st.editor_minimap;
    choose(ui, st, dl, "editor.minimap.enabled", "kense-set-minimap");
    assert(st.editor_minimap != before_editor_minimap);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-minimap"));
    assert(st.editor_minimap == before_editor_minimap);
    let before_editor_format_on_save = st.editor_format_on_save;
    choose(ui, st, dl, "editor.formatOnSave", "kense-set-fmtsave");
    assert(st.editor_format_on_save != before_editor_format_on_save);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-fmtsave"));
    assert(st.editor_format_on_save == before_editor_format_on_save);
    let before_auto_save = st.auto_save;
    choose(ui, st, dl, "files.autoSave", "kense-set-autosave");
    assert(st.auto_save != before_auto_save);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-autosave"));
    assert(st.auto_save == before_auto_save);
    let before_breadcrumbs_enabled = st.breadcrumbs_enabled;
    choose(ui, st, dl, "breadcrumbs.enabled", "kense-set-crumbs");
    assert(st.breadcrumbs_enabled != before_breadcrumbs_enabled);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-crumbs"));
    assert(st.breadcrumbs_enabled == before_breadcrumbs_enabled);
    let before_settings_use_modal = st.settings_use_modal;
    choose(ui, st, dl, "workbench.editor.useModal", "kense-set-use-modal");
    assert(st.settings_use_modal != before_settings_use_modal);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-use-modal"));
    assert(st.settings_use_modal == before_settings_use_modal);
    let before_sidebar_hover_peek = st.sidebar_hover_peek;
    choose(ui, st, dl, "workbench.sideBar.hoverPeek", "kense-set-peek");
    assert(st.sidebar_hover_peek != before_sidebar_hover_peek);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-peek"));
    assert(st.sidebar_hover_peek == before_sidebar_hover_peek);
    let before_reduced_motion = st.reduced_motion;
    choose(ui, st, dl, "workbench.reduceMotion", "kense-set-motion");
    assert(st.reduced_motion != before_reduced_motion);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-motion"));
    assert(st.reduced_motion == before_reduced_motion);
    let before_auto_check_updates = st.auto_check_updates;
    choose(ui, st, dl, "update.autoCheck", "kense-set-autoupd");
    assert(st.auto_check_updates != before_auto_check_updates);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-autoupd"));
    assert(st.auto_check_updates == before_auto_check_updates);
    let before_show_welcome_startup = st.show_welcome_startup;
    choose(ui, st, dl, "workbench.startupEditor", "kense-set-startup");
    assert(st.show_welcome_startup != before_show_welcome_startup);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-startup"));
    assert(st.show_welcome_startup == before_show_welcome_startup);
    choose(ui, st, dl, "editor.lineNumbers", "kense-set-ln-rel");
    assert(st.editor_line_numbers == ide_state::LN_RELATIVE);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-ln-on"));
    choose(ui, st, dl, "window.density.layout", "kense-set-dens-cmp");
    assert(st.layout_density == ide_state::DENSITY_COMPACT);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-dens-card"));
    choose(ui, st, dl, "terminal.integrated.shell", "kense-set-sh-bash");
    assert(st.terminal_shell[..] == "/bin/bash" && st.user_shell[..] == "/bin/bash");
    click(ui, st, dl, kui_ui::eid_hash("kense-set-scope-w"));
    click(ui, st, dl, kui_ui::eid_hash("kense-set-sh-sh"));
    assert(!st.workspace_trusted && st.terminal_shell[..] == "/bin/bash");
    click(ui, st, dl, kui_ui::eid_hash("kense-set-scope-u"));
    click(ui, st, dl, kui_ui::eid_hash("kense-set-sh-zsh"));
    st.settings_search.clear();
    write_stdout("PASS 19 switches both directions, line numbers, density, personal and restricted shell choices\n");
}

fn check_corrupt_shared_import(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, dir: const u8[:]) {
    let sync_dir = str(dir, "/shared-sync");
    assert(os::make_dir_all(sync_dir));
    assert(setenv("KSTUDIO_SETTINGS_SYNC_DIR", sync_dir));
    defer { let _ = setenv("KSTUDIO_SETTINGS_SYNC_DIR", ""); };
    st.settings_mode = ide_state::SETTINGS_TAB;
    st.settings_scope = 0;
    st.editor_tab_size = 2;
    st.ui_scale_percent = 110;
    st.prefs_dirty = true;
    st.headless_mode = false;
    assert(app_controller::write_dirty_preferences(st, false));
    let desktop_path = str(st.data_dir[..], "/desktop.json");
    var before_disk: u8[>..] = [];
    assert(os::read_file(desktop_path, before_disk));
    let target = str(sync_dir, "/kstudio-settings.json");

    // 1. Corrupt JSON in shared folder must not overwrite local settings and must show clear EN error toast.
    assert(os::write_file_atomic(target, "{corrupt json"));
    st.zh = false;
    choose(ui, st, dl, "sync", "settings-sync-import");
    assert(find(st.toast_text[..], "KSTUDIO_SETTINGS_SYNC_DIR") >= 0);
    assert(st.editor_tab_size == 2 && st.ui_scale_percent == 110);
    var after_disk: u8[>..] = [];
    assert(os::read_file(desktop_path, after_disk) && after_disk[..] == before_disk[..]);

    // 2. Schema-invalid/partial JSON in shared folder must not overwrite local settings and must show clear ZH error toast.
    assert(os::write_file_atomic(target, "{\"version\":1,\"editor.tabSize\":7}"));
    st.zh = true;
    choose(ui, st, dl, "同步", "settings-sync-import");
    assert(find(st.toast_text[..], "KSTUDIO_SETTINGS_SYNC_DIR") >= 0 && find(st.toast_text[..], "同步文件") >= 0);
    assert(st.editor_tab_size == 2 && st.ui_scale_percent == 110);
    after_disk.clear();
    assert(os::read_file(desktop_path, after_disk) && after_disk[..] == before_disk[..]);

    // 3. Valid export + import round-trip restores local preferences cleanly.
    st.zh = false;
    assert(os::remove_dir_all(sync_dir) && os::make_dir_all(sync_dir));
    choose(ui, st, dl, "sync", "settings-sync-export");
    assert(st.toast_text[..] == "Settings transferred" && os::file_exists(target));
    st.editor_tab_size = 4;
    st.ui_scale_percent = 100;
    st.prefs_dirty = true;
    choose(ui, st, dl, "sync", "settings-sync-import");
    assert(st.toast_text[..] == "Settings transferred");
    assert(st.editor_tab_size == 2 && st.ui_scale_percent == 110);
    st.headless_mode = true;
    st.settings_search.clear();
    write_stdout("PASS corrupt/invalid shared-dir import leaves local settings intact with clear EN/ZH error toast\n");
}

fn await_term_file(st: app_controller::AppState&, path: const u8[:], out: u8[>..]& ) {
    for _ in 250 {
        let _ = app_controller::poll_terminals(st);
        out.clear();
        if os::read_file(path, out) && out.len > 0 { return; }
        stdio_proc::sleep_ms(10);
    }
    assert(false);
}

fn check_terminal_profile_isolation(dir: const u8[:]) {
    var st = app_controller::AppState { zh: false, headless_mode: false, auto_check_updates: false, auto_update_disabled: true, .. };
    defer {
        while st.term_sessions.len > 0 { app_controller::close_terminal_at(st, st.term_sessions.len - 1); }
    };
    assert(app_controller::open_folder_path(st, dir, now_ms));
    app_controller::set_workspace_trust(st, true, now_ms);
    st.terminal_shell.clear();
    st.terminal_shell.append("/bin/sh");
    let profile_json = "{\"version\":1,\"terminal.integrated.profiles.osx\":{\"Clean\":{\"path\":\"/bin/sh\",\"env\":{\"KS_PROFILE_ONLY\":\"from-profile\",\"TERM\":\"profile-term\"}}},\"terminal.integrated.profiles.linux\":{\"Clean\":{\"path\":\"/bin/sh\",\"env\":{\"KS_PROFILE_ONLY\":\"from-profile\",\"TERM\":\"profile-term\"}}}}";
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(profile_json, nodes, dec);
    assert(err.len == 0 && root != null);
    assert(profile_catalog::parse(root, st.catalog, true));
    assert(st.catalog.shell_count == 1 && st.catalog.export_count == 2);

    // 1. Open interactive terminal #0 BEFORE selecting a named profile.
    assert(app_controller::open_new_terminal(st, now_ms));
    assert(st.term_sessions.len == 1 && !st.term_sessions[0].is_task);

    // 2. Select named profile "Clean" and open interactive terminal #1.
    st.terminal_profile.clear();
    st.terminal_profile.append("Clean");
    assert(app_controller::open_new_terminal(st, now_ms));
    assert(st.term_sessions.len == 2 && !st.term_sessions[1].is_task && st.term_sessions[1].title[..] == "Clean");

    let before_out = str(dir, "/term-before.out");
    let interactive_out = str(dir, "/term-interactive.out");
    let task_out = str(dir, "/term-task.out");
    assert(terminal_pty::write_bytes(st.term_sessions[0], "printf '%s|%s' \"$KS_PROFILE_ONLY\" \"$TERM\" > term-before.out\n"));
    assert(terminal_pty::write_bytes(st.term_sessions[1], "printf '%s|%s' \"$KS_PROFILE_ONLY\" \"$TERM\" > term-interactive.out\n"));
    var got: u8[>..] = [];
    await_term_file(st, before_out, got);
    assert(find(got[..], "from-profile") < 0 && find(got[..], "profile-term") < 0);
    await_term_file(st, interactive_out, got);
    assert(got[..] == "from-profile|profile-term");

    // 3. Launch a build task while named profile "Clean" is active; task must NOT inherit profile env or title.
    assert(app_controller::start_task_terminal(st, "printf '%s|%s' \"$KS_PROFILE_ONLY\" \"$TERM\" > term-task.out", now_ms));
    assert(st.term_sessions.len == 3 && st.term_sessions[2].is_task && starts_with(st.term_sessions[2].title[..], "Task "));
    await_term_file(st, task_out, got);
    assert(find(got[..], "from-profile") < 0 && find(got[..], "profile-term") < 0);
    for _ in 200 {
        let _ = app_controller::poll_terminals(st);
        if !st.term_sessions[2].alive { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(!st.term_sessions[2].alive && st.term_sessions[2].last_exit_code == 0);
    write_stdout("PASS named terminal profile affects only new interactive terminals and never alters build task env\n");
}

fn check_lsp_inspection_rules(st: app_controller::AppState&) {
    let rules_json = "{\"version\":1,\"editor.inspectionProfiles\":{\"Strict\":{\"*\":\"info\",\"unused\":\"off\",\"deprecated\":\"error\",\"style\":\"hint\",\"1001\":\"off\"}}}";
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(rules_json, nodes, dec);
    assert(err.len == 0 && root != null);
    assert(profile_catalog::parse(root, st.catalog, true));

    let notif = "{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/publishDiagnostics\",\"params\":{\"uri\":\"file:///tmp/demo.k\",\"diagnostics\":[{\"range\":{\"start\":{\"line\":1,\"character\":0},\"end\":{\"line\":1,\"character\":4}},\"severity\":2,\"code\":\"unused\",\"message\":\"unused var\"},{\"range\":{\"start\":{\"line\":2,\"character\":0},\"end\":{\"line\":2,\"character\":4}},\"severity\":2,\"code\":\"deprecated\",\"message\":\"old api\"},{\"range\":{\"start\":{\"line\":3,\"character\":0},\"end\":{\"line\":3,\"character\":4}},\"severity\":1,\"code\":\"style\",\"message\":\"formatting\"},{\"range\":{\"start\":{\"line\":4,\"character\":0},\"end\":{\"line\":4,\"character\":4}},\"severity\":1,\"code\":1001,\"message\":\"numeric code\"},{\"range\":{\"start\":{\"line\":5,\"character\":0},\"end\":{\"line\":5,\"character\":4}},\"severity\":2,\"code\":\"other\",\"message\":\"fallback\"}]}}";
    var n_nodes: json::Node[>..] = [];
    var n_dec: u8[>..] = [];
    let n_root, n_err = json::parse(notif, n_nodes, n_dec);
    assert(n_err.len == 0 && n_root != null);
    var sess = lsp_client::LspSession { .. };
    lsp_client::handle_notification_or_server_req(sess, n_root);
    assert(sess.pending_diags.len == 5);

    // Default (no inspection profile) preserves all 5 diagnostics and original severities.
    st.inspection_profile.clear();
    var diags_default: lsp_client::LspDiagnostic[>..] = [];
    diags_default.append(sess.pending_diags[..]);
    app_controller::apply_inspections(st, diags_default);
    assert(diags_default.len == 5 && diags_default[0].severity == 2 && diags_default[1].severity == 2 && diags_default[2].severity == 1 && diags_default[3].severity == 1 && diags_default[4].severity == 2);

    // Active inspection profile "Strict" hides "unused" & "1001", promotes "deprecated"->error(1), demotes "style"->hint(4), and maps "other"->info(3) via "*".
    st.inspection_profile.append("Strict");
    app_controller::apply_inspections(st, sess.pending_diags);
    assert(sess.pending_diags.len == 3);
    assert(sess.pending_diags[0].code[..] == "deprecated" && sess.pending_diags[0].severity == 1);
    assert(sess.pending_diags[1].code[..] == "style" && sess.pending_diags[1].severity == 4);
    assert(sess.pending_diags[2].code[..] == "other" && sess.pending_diags[2].severity == 3);
    st.inspection_profile.clear();
    write_stdout("PASS LSP inspection rules accurately adjust severity and hide diagnostics by string/numeric code\n");
}

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("ks-prefs-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { headless_mode: true, reduced_motion: true, .. };
    app_controller::init_app(st, false, false);
    assert(app_controller::open_folder_path(st, dir[..], now_ms));
    app_controller::enter_workspace(st);
    st.settings_mode = ide_state::SETTINGS_TAB;
    st.settings_scope = 0;
    st.editor_font_size = 14;
    frame(ui, st, dl);
    frame(ui, st, dl);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-search"));
    assert(st.active_input == app_controller::INPUT_SETTINGS_SEARCH);
    let query = "editor.fontsize";
    for i in query.len {
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: query[i], .. }, "");
    }
    app_controller::handle_keyboard(st, ui, now_ms);
    ui.clear_events();
    frame(ui, st, dl);
    frame(ui, st, dl);
    assert(st.settings_search[..] == query && kui_ui::drawlist_has_text(dl, "Font Size"));
    assert(!kui_ui::drawlist_has_text(dl, "Tab Size"));
    click(ui, st, dl, kui_ui::eid_hash("kense-set-scope-w"));
    assert(st.settings_scope == 1 && st.settings_search[..] == query);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-fs-inc"));
    assert(st.editor_font_size == 15 && st.prefs_dirty && st.workspace_prefs_dirty);
    st.headless_mode = false;
    app_controller::flush_prefs_if_dirty(st, false);
    st.headless_mode = true;
    var raw: u8[>..] = [];
    let path = str(dir[..], "/.kstudio/settings.json");
    assert(os::read_file(path, raw));
    assert(find(raw[..], "editor_tab_size") < 0 && find(raw[..], "auto_save") < 0);
    var workspace = kense_storage::DesktopPrefs { .. };
    assert(kense_storage::load_workspace_settings(dir[..], workspace) && workspace.editor_font_size == 15);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-scope-u"));
    assert(st.settings_scope == 0 && st.settings_search[..] == query);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-search-clear"));
    assert(st.settings_search.len == 0);
    click(ui, st, dl, kui_ui::eid_hash("kense-set-tab2"));
    assert(st.editor_tab_size == 2 && st.prefs_dirty && !st.workspace_prefs_dirty);
    st.headless_mode = false;
    app_controller::flush_prefs_if_dirty(st, false);
    st.headless_mode = true;
    var personal = kense_storage::DesktopPrefs { .. };
    assert(kense_storage::load_prefs(st.data_dir[..], personal) && personal.editor_tab_size == 2);
    var after: u8[>..] = [];
    assert(os::read_file(path, after) && after[..] == raw[..]);
    let zoom = kui_ui::eid_hash("kstudio-set-zoom");
    click(ui, st, dl, kui_ui::eid_index(zoom, 2));
    assert(st.ui_scale_percent == 110 && st.editor_font_size == 15);
    click(ui, st, dl, kui_ui::eid_index(zoom, 0));
    assert(st.ui_scale_percent == 100);
    click(ui, st, dl, kui_ui::eid_index(zoom, 0));
    click(ui, st, dl, kui_ui::eid_index(zoom, 1));
    assert(st.ui_scale_percent == 100);
    let sections = kui_ui::eid_hash("kense-set-toc");
    click(ui, st, dl, kui_ui::eid_index(sections, ide_state::SETTINGS_SEC_WORKBENCH));
    click(ui, st, dl, kui_ui::eid_hash("kstudio-set-status"));
    click(ui, st, dl, kui_ui::eid_hash("kstudio-set-sidebar-right"));
    assert(!st.status_bar_visible && st.sidebar_on_right && st.workspace_dirty);
    click(ui, st, dl, kui_ui::eid_index(sections, ide_state::SETTINGS_SEC_EDITOR));
    st.settings_search.append("files.autoSaveDelay");
    frame(ui, st, dl);
    frame(ui, st, dl);
    click(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kstudio-set-save-delay"), 2));
    assert(st.auto_save_delay_ms == 2000);
    st.headless_mode = false;
    assert(app_controller::write_dirty_preferences(st, false));
    assert(kense_storage::load_prefs(st.data_dir[..], personal) && personal.auto_save_delay_ms == 2000);
    st.headless_mode = true;
    check_switches(ui, st, dl);
    st.settings_section = ide_state::SETTINGS_SEC_WORKBENCH;
    st.settings_search.clear();
    st.settings_search.append("workbench.statusBar.encoding");
    frame(ui, st, dl);
    frame(ui, st, dl);
    click(ui, st, dl, kui_ui::eid_hash("toggle-workbench.statusBar.encoding"));
    assert(!st.sb_show_encoding && st.prefs_dirty);
    st.ctx_setting_key.clear();
    st.ctx_setting_key.append("workbench.statusBar.encoding");
    context_menu::execute_action(st, 100, now_ms);
    assert(st.sb_show_encoding);
    st.editor_format_on_save = true;
    st.ctx_setting_key.clear();
    st.ctx_setting_key.append("editor.formatOnSave");
    context_menu::execute_action(st, 100, now_ms);
    assert(!st.editor_format_on_save);
    st.settings_mode = ide_state::SETTINGS_CLOSED;
    let first = str(dir[..], "/first.txt");
    let second = str(dir[..], "/second.txt");
    assert(os::write_file_atomic(first, "before"));
    assert(os::write_file_atomic(second, "before"));
    st.auto_save = true;
    st.auto_save_delay_ms = 100;
    app_controller::open_file_by_full_path(st, first, "first.txt");
    assert(app_controller::replace_buffer_contents(st, "one"));
    app_controller::open_file_by_full_path(st, second, "second.txt");
    assert(app_controller::replace_buffer_contents(st, "two"));
    stdio_proc::sleep_ms(130);
    let _ = app_controller::poll_workers(st, 1);
    let _ = app_controller::poll_workers(st, 2);
    var result: u8[>..] = [];
    assert(os::read_file(first, result) && result[..] == "one");
    result.clear();
    assert(os::read_file(second, result) && result[..] == "two");
    assert(app_controller::replace_buffer_contents(st, "pending"));
    assert(os::write_file_atomic(second, "external"));
    stdio_proc::sleep_ms(130);
    let _ = app_controller::poll_workers(st, 3);
    result.clear();
    assert(os::read_file(second, result) && result[..] == "external");
    st.auto_save = false;
    app_controller::open_file_by_full_path(st, path, "settings.json");
    assert(app_controller::replace_buffer_contents(st, "{\"editor.fontSize\":999}"));
    assert(!app_controller::save_active_file(st, 4) && st.settings_schema_errors == 1);
    result.clear();
    assert(os::read_file(path, result) && result[..] == raw[..]);
    assert(app_controller::replace_buffer_contents(st, "{/* settings */ \"editor.fontSize\":17,}"));
    assert(app_controller::save_active_file(st, 5));
    assert(st.editor_font_size == 17 && st.editor_tab_size == 2 && st.settings_schema_errors == 0);
    check_corrupt_shared_import(ui, st, dl, dir[..]);
    check_terminal_profile_isolation(dir[..]);
    check_lsp_inspection_rules(st);
    write_stdout("PASS two independent timers, external edit guard, invalid JSON blocked, JSONC live reload and inheritance\n");
    write_stdout("PASS measured zoom increments and reset, sidebar, status bar, delay and preferences storage\n");
    write_stdout("PASS measured settings search, scope toggles, workspace font and user-only tab size without workspace rewrite\n");
}
