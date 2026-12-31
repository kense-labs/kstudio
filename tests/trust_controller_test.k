// Controlled project files, a shell builtin and real request queues with no consumers.
// Neither an external debug adapter nor extension code is launched by this test.
import std;
import os;
import channel;
import json;
import kui;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.debug_state;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.infrastructure.ext_declarative;
import kstudio.src.infrastructure.file_languages;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.installed_icons;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.infrastructure.storage;

fn manifest(path: const u8[:], name: const u8[:]) {
    assert(os::make_dir_all(path));
    let pkg = str("{\"name\":\"", name, "\",\"publisher\":\"local\",\"version\":\"1.0.0\",\"main\":\"entry.js\"}");
    assert(os::write_file_atomic(str(path, "/package.json"), pkg));
    assert(os::write_file_atomic(str(path, "/entry.js"), ""));
}

fn extension_index(st: const app_controller::AppState&, id: const u8[:]) -> i32 {
    for i in st.extensions.len {
        if st.extensions[i].id[..] == id { return i as! i32; }
    }
    return -1;
}

fn probe_requests(st: app_controller::AppState&, allowed: bool) {
    let idx = extension_index(st, "local.user-probe");
    assert(idx >= 0 && st.extensions[idx].enabled && st.extensions[idx].has_main_js);
    assert(st.dap_configs.len > 0 && st.dap_configs[0].name[..] == "Local probe");
    let dap = channel::open<async_worker::DapReqPacket>(4, 8192);
    let ext = channel::open<async_worker::ExtReqPacket>(4);
    defer { channel::close<async_worker::DapReqPacket>(dap); channel::release<async_worker::DapReqPacket>(dap); };
    defer { channel::close<async_worker::ExtReqPacket>(ext); channel::release<async_worker::ExtReqPacket>(ext); };
    st.workers.dap_req_ch = dap;
    st.workers.ext_req_ch = ext;
    st.workers.started = true;
    st.headless_mode = false;
    app_controller::start_live_debug(st, 0, 1);
    app_controller::request_ext_activate(st, idx, 2);
    st.workers.started = false;
    st.headless_mode = true;
    let packet = channel::try_recv_any<async_worker::DapReqPacket>(dap);
    match packet {
        Value v => {
            assert(allowed && v.item.header.kind == async_worker::DREQ_START);
            assert(v.item.header.cwd[..] == st.folder_path[..]);
        },
        Empty => { assert(!allowed); },
        _ => { assert(false); },
    }
    let activation = channel::try_recv_any<async_worker::ExtReqPacket>(ext);
    match activation {
        Value v => {
            let ext_req = v.item.header;
            assert(allowed && st.debug_toolbar_active && st.dap_state == debug_state::DBG_LAUNCHING);
            assert(ext_req.kind == async_worker::EREQ_ACTIVATE);
            assert(ext_req.ext_id[..] == "local.user-probe" && ext_req.url2[..] == st.folder_path[..]);
        },
        Empty => { assert(!allowed && !st.debug_toolbar_active && st.dap_state == debug_state::DBG_IDLE); },
        _ => { assert(false); },
    }
}

fn check_restricted(st: app_controller::AppState&, result: const u8[:]) {
    assert(!st.workspace_trusted && !app_controller::workspace_can_run(st));
    assert(st.terminal_shell[..] == st.user_shell[..] && st.terminal_shell[..] != "/bin/sh");
    assert(extension_index(st, "local.project-probe") == -1);
    assert(st.workspace_tasks.len == 1 && st.workspace_tasks[0].label[..] == "Local marker");
    assert(!app_controller::run_workspace_task_idx(st, 0, 1));
    app_controller::run_task_in_terminal(st, "printf denied", 2);
    assert(st.term_sessions.len == 0 && !os::file_exists(result));
    probe_requests(st, false);
}

fn check_allowed_task(st: app_controller::AppState&, result: const u8[:]) {
    st.headless_mode = false;
    assert(app_controller::run_workspace_task_idx(st, 0, 3));
    assert(st.term_sessions.len == 1 && st.term_sessions[0].alive);
    defer app_controller::close_terminal_at(st, 0);
    var raw: u8[>..] = [];
    for _ in 150 {
        let _ = app_controller::poll_terminals(st);
        raw.clear();
        if os::read_file(result, raw) && raw[..] == "trusted" { break; }
        stdio_proc::sleep_ms(20);
    }
    assert(raw[..] == "trusted" && os::delete_file(result));
    st.headless_mode = true;
}

fn test_scope_isolation(state: const u8[:], ws: const u8[:], other: const u8[:]) {
    var st = app_controller::AppState { headless_mode: true, editor_font_size: 13, editor_tab_size: 4, editor_format_on_save: false, .. };
    st.data_dir.append(state);
    let path = str(ws, "/.kstudio/settings.json");
    let settings = "{\"editor.fontSize\":18,\"editor.tabSize\":2,\"editor.formatOnSave\":true}";
    assert(os::write_file_atomic(path, settings));
    assert(app_controller::open_folder_path(st, ws, 1));
    assert(st.editor_font_size == 18 && st.editor_tab_size == 2 && st.editor_format_on_save);
    st.headless_mode = false;
    st.settings_scope = 1;
    // Window persistence while the workspace tab is selected.
    app_controller::flush_prefs_if_dirty(st, false);
    var saved = kense_storage::DesktopPrefs { .. };
    assert(kense_storage::load_prefs(state, saved));
    assert(saved.editor_font_size == 13 && saved.editor_tab_size == 4 && !saved.editor_format_on_save);
    var raw: u8[>..] = [];
    assert(os::read_file(path, raw) && raw[..] == settings);
    // A user edit may change only the requested personal field.
    st.settings_scope = 0;
    st.editor_tab_size = 8;
    st.prefs_dirty = true;
    app_controller::flush_prefs_if_dirty(st);
    assert(kense_storage::load_prefs(state, saved));
    assert(saved.editor_font_size == 13 && saved.editor_tab_size == 8 && !saved.editor_format_on_save);
    st.settings_scope = 1;
    st.editor_font_size = 17;
    st.workspace_prefs_dirty = true;
    st.prefs_dirty = true;
    app_controller::flush_prefs_if_dirty(st, false);
    st.headless_mode = true;
    assert(app_controller::open_folder_path(st, other, 2));
    assert(st.editor_font_size == 13 && st.editor_tab_size == 8 && !st.editor_format_on_save);
    assert(!os::file_exists(str(other, "/.kstudio/settings.json")));
    assert(app_controller::open_folder_path(st, ws, 3));
    assert(st.editor_font_size == 17 && st.editor_format_on_save);
    write_stdout("PASS automatic, user and workspace preference writes stay separate across folder changes\n");
}

fn test_file_icon_theme(state: const u8[:], ws: const u8[:], other: const u8[:]) {
    let user = str(state, "/desktop.json");
    let project = str(ws, "/.kstudio/settings.json");
    let legacy = str(ws, "/.vscode/settings.json");
    assert(os::make_dir_all(str(ws, "/.vscode")));
    assert(os::write_file_atomic(user, "{\"version\":1,\"workbench.iconTheme\":\"personal-unknown\"}"));
    assert(os::write_file_atomic(legacy, "{\"workbench.iconTheme\":null}"));
    assert(os::write_file_atomic(project, "{/* keep */\"editor.tabSize\":2,}"));
    var st = app_controller::AppState { headless_mode: true, .. };
    app_controller::init_app(st, true, false);
    assert(st.file_icons_enabled && st.user_editor.icon_theme_id[..] == "personal-unknown");
    assert(st.file_icon_theme_id[..] == "personal-unknown");
    assert(app_controller::open_folder_path(st, ws, 1));
    assert(!st.file_icons_enabled && st.file_icon_theme_id.len == 0 && st.workspace_icon_override);
    st.headless_mode = false;
    app_controller::flush_prefs_if_dirty(st, false);
    var saved = kense_storage::DesktopPrefs { .. };
    assert(kense_storage::load_prefs(state, saved));
    assert(saved.file_icons_enabled && saved.icon_theme_id[..] == "personal-unknown");
    st.settings_scope = 1;
    assert(app_controller::set_file_icons_enabled(st, true, 2) && st.file_icons_enabled);
    assert(st.file_icon_theme_id[..] == "material-icon-theme");
    var raw: u8[>..] = [];
    assert(os::read_file(project, raw));
    assert(raw[..] == "{/* keep */\"editor.tabSize\":2,\"workbench.iconTheme\":\"material-icon-theme\",}");
    st.settings_scope = 0;
    assert(app_controller::set_file_icons_enabled(st, false, 3));
    app_controller::flush_prefs_if_dirty(st, false);
    assert(st.file_icons_enabled && kense_storage::load_prefs(state, saved) && !saved.file_icons_enabled);
    st.headless_mode = true;
    assert(app_controller::open_folder_path(st, other, 4) && !st.file_icons_enabled && !st.workspace_icon_override);
    assert(os::write_file_atomic(project, "{/* keep */\"workbench.iconTheme\":\"other-theme\",}"));
    assert(app_controller::open_folder_path(st, ws, 5) && st.file_icons_enabled);
    assert(st.file_icon_theme_id[..] == "other-theme");
    st.headless_mode = false;
    st.settings_scope = 1;
    st.editor_tab_size = 8;
    st.workspace_prefs_dirty = true;
    app_controller::flush_prefs_if_dirty(st, false);
    raw.clear();
    assert(os::read_file(project, raw) && find(raw[..], "\"other-theme\"") >= 0);
    assert(app_controller::set_file_icons_enabled(st, false, 6) && !st.file_icons_enabled);
    raw.clear();
    assert(os::read_file(project, raw) && find(raw[..], "/* keep */\"workbench.iconTheme\":null") >= 0);
    assert(os::write_file_atomic(project, "{ invalid"));
    assert(!app_controller::set_file_icons_enabled(st, true, 7) && !st.file_icons_enabled);
    raw.clear();
    assert(os::read_file(project, raw) && raw[..] == "{ invalid");
    assert(os::delete_file(legacy));
    assert(os::write_file_atomic(project, "{}"));
    app_controller::apply_editor_preferences(st);
    assert(!st.file_icons_enabled && !st.workspace_icon_override);
    st.settings_scope = 0;
    assert(app_controller::set_file_icons_enabled(st, true, 8) && st.file_icons_enabled);
    app_controller::flush_prefs_if_dirty(st, false);
    assert(kense_storage::load_prefs(state, saved) && saved.icon_theme_id[..] == "material-icon-theme");
    // The registry may not have loaded yet. Keep a selection by ID, not by
    // its current index or translated label, through saves and folder changes.
    assert(app_controller::set_file_icon_theme(st, "personal-icons", 9));
    assert(st.file_icon_theme_id[..] == "personal-icons" && st.file_icons_enabled);
    app_controller::flush_prefs_if_dirty(st, false);
    st.settings_scope = 1;
    st.file_icon_picker_open = true;
    assert(app_controller::set_file_icon_theme(st, "project-icons", 10));
    assert(st.workspace_icon_override && !st.file_icon_picker_open);
    assert(st.file_icon_theme_id[..] == "project-icons" && st.file_icons_enabled);
    raw.clear();
    assert(os::read_file(project, raw) && raw[..] == "{\"workbench.iconTheme\":\"project-icons\"}");
    st.settings_scope = 0;
    assert(app_controller::set_file_icon_theme(st, "用户图标", 11));
    app_controller::flush_prefs_if_dirty(st, false);
    assert(st.file_icon_theme_id[..] == "project-icons");
    assert(kense_storage::load_prefs(state, saved) && saved.icon_theme_id[..] == "用户图标");
    st.headless_mode = true;
    assert(app_controller::open_folder_path(st, other, 12));
    assert(!st.workspace_icon_override && st.file_icon_theme_id[..] == "用户图标");
    assert(app_controller::open_folder_path(st, ws, 13));
    assert(st.workspace_icon_override && st.file_icon_theme_id[..] == "project-icons");
    st.headless_mode = false;
    st.settings_scope = 1;
    var long_id: u8[>..] = [];
    long_id.resize(257, 'a');
    assert(!app_controller::set_file_icon_theme(st, long_id[..], 14));
    assert(st.file_icon_theme_id[..] == "project-icons");
    assert(app_controller::set_file_icon_theme(st, long_id[0..256], 15));
    app_controller::apply_editor_preferences(st);
    assert(st.file_icon_theme_id[..] == long_id[0..256]);
    assert(app_controller::set_file_icon_theme(st, "", 16));
    assert(!st.file_icons_enabled && st.file_icon_theme_id.len == 0);
    assert(app_controller::set_file_icons_enabled(st, true, 17));
    assert(st.file_icon_theme_id[..] == "material-icon-theme");
    // An unsupported, longer identifier imported from another editor must
    // survive an automatic preference save, even though it cannot be selected.
    assert(os::write_file_atomic(user, str("{\"version\":1,\"workbench.iconTheme\":\"", long_id[..], "\"}")));
    assert(kense_storage::load_prefs_with_icon_id(state, st.user_editor, st.oversized_user_icon_id));
    assert(st.user_editor.icon_theme_oversized && st.user_editor.icon_theme_id.len == 0);
    st.prefs_dirty = true;
    app_controller::flush_prefs_if_dirty(st, false);
    raw.clear();
    assert(os::read_file(user, raw) && find(raw[..], long_id[..]) >= 0 && find(raw[..], "\"dark\"") >= 0);
    assert(os::write_file_atomic(user, "{\"version\":1}"));
    assert(kense_storage::load_prefs(state, saved) && saved.file_icons_enabled && !saved.icon_theme_defined);
    write_stdout("PASS file icon theme defaults, explicit null, unknown IDs, JSONC and independent workspace overrides\n");
}

fn icon_key(st: app_controller::AppState&, ui: kui_ui::Ui&, key: const u8[:], now_ms: i64) {
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, .. }, key);
    app_controller::handle_keyboard(st, ui, now_ms);
    ui.clear_events();
}

fn test_icon_preview(root: const u8[:]) {
    let project = str(root, "/.kstudio/settings.json");
    let original = "{/*keep*/\"workbench.iconTheme\":\"material-icon-theme\",}";
    assert(os::make_dir_all(str(root, "/.kstudio")));
    assert(os::write_file_atomic(project, original));
    var st = app_controller::AppState { screen: kense_workspace::SCREEN_WORKSPACE,
        mode: kense_workspace::MODE_IDE, folder_open: true, settings_scope: 1, .. };
    st.folder_path.append(root);
    app_controller::apply_editor_preferences(st);
    var ui = kui_ui::Ui { .. };
    var raw: u8[>..] = [];
    installed_icons::clear_all();
    defer installed_icons::clear_all();
    var doc: json::Node[>..] = [];
    var buf: u8[>..] = [];
    let contrib, err = json::parse("{\"iconThemes\":[{\"id\":\"demo.icons\",\"path\":\"theme.json\"}]}", doc, buf);
    assert(contrib && err.len == 0);
    installed_icons::register_themes(root, contrib);
    app_controller::open_settings(st, true);
    app_controller::open_file_icon_picker(st);
    assert(st.file_icon_focus == 1 && !app_controller::update_file_icon_preview(st, 100));
    icon_key(st, ui, "Down", 100);
    assert(st.file_icon_focus == 2 && st.file_icon_focus_id[..] == "demo.icons");
    assert(app_controller::update_file_icon_preview(st, 299) && !st.file_icon_preview);
    icon_key(st, ui, "Down", 299);
    assert(st.file_icon_focus == 0 && app_controller::update_file_icon_preview(st, 498));
    assert(!st.file_icon_preview && !app_controller::update_file_icon_preview(st, 499));
    assert(st.file_icon_preview && st.file_icon_preview_id.len == 0 && st.file_icons_enabled);
    icon_key(st, ui, "Up", 500);
    assert(st.file_icon_focus == 2 && app_controller::update_file_icon_preview(st, 699));
    assert(st.file_icon_preview_id.len == 0 && !app_controller::update_file_icon_preview(st, 700));
    assert(st.file_icon_preview && st.file_icon_preview_id[..] == "demo.icons");
    assert(st.file_icon_theme_id[..] == "material-icon-theme" && !st.prefs_dirty && !st.workspace_prefs_dirty);
    icon_key(st, ui, "Escape", 701);
    assert(!st.file_icon_preview && !st.file_icon_picker_open && st.settings_mode == ide_state::SETTINGS_TAB);
    assert(os::read_file(project, raw) && raw[..] == original);

    // A revoked provider must never be mistaken for the empty (None) row.
    app_controller::open_file_icon_picker(st);
    icon_key(st, ui, "Down", 800);
    installed_icons::clear_all();
    icon_key(st, ui, "Return", 801);
    assert(!st.file_icon_picker_open && !st.file_icon_preview && st.file_icons_enabled);
    raw.clear();
    assert(os::read_file(project, raw) && raw[..] == original);

    // Accept before the preview delay and make sure no delayed update survives.
    app_controller::open_file_icon_picker(st);
    icon_key(st, ui, "Up", 900);
    icon_key(st, ui, "Return", 901);
    assert(!st.file_icon_picker_open && !st.file_icons_enabled && st.file_icon_theme_id.len == 0);
    assert(!app_controller::update_file_icon_preview(st, 1200) && !st.file_icon_preview);
    raw.clear();
    assert(os::read_file(project, raw) && raw[..] == "{/*keep*/\"workbench.iconTheme\":null,}");
    app_controller::open_file_icon_picker(st);
    icon_key(st, ui, "Down", 1300);
    st.settings_mode = ide_state::SETTINGS_CLOSED;
    assert(!app_controller::update_file_icon_preview(st, 1500));
    assert(!st.file_icon_picker_open && !st.file_icon_preview && !st.file_icons_enabled);
    assert(!app_controller::icon_preview_due(-1, 10000));
    assert(!app_controller::icon_preview_due(200, 199));
    assert(app_controller::icon_preview_due(9223372036854775607, 9223372036854775807));
    write_stdout("PASS file icon keyboard preview, 200 ms debounce, Escape, revoked provider and immediate null save\n");
}

fn edit_settings(st: app_controller::AppState&, path: const u8[:], name: const u8[:], text: const u8[:]) {
    app_controller::open_file_by_full_path(st, path, name);
    assert(st.active_file_idx >= 0 && st.open_files[st.active_file_idx].full_path[..] == path);
    text_buffer::select_all(st.editor_buf);
    assert(text_buffer::insert_text(st.editor_buf, text));
    app_controller::mark_active_editor_dirty(st);
    assert(app_controller::save_active_file(st, 14));
}

fn test_first_line_panes(dir: const u8[:]) {
    var st = app_controller::AppState { headless_mode: true, .. };
    for i in 4 {
        let name = if i == 0 { "run" } else if i == 1 { "script.py" } else if i == 2 { "note.txt" } else { "launch" };
        let path = str(dir, "/", name);
        assert(os::write_file_atomic(path, if i == 0 { "#!/usr/bin/env python3\npass" } else { "#!/bin/bash -e" }));
        app_controller::open_file_by_full_path(st, path, name);
    }
    app_controller::select_open_file(st, 0);
    app_controller::rebuild_lex_states(st);
    assert(st.lex_language == ide_state::LANG_PYTHON && !app_controller::lex_needs_update(st));
    assert(app_controller::replace_buffer_contents(st, "#!/usr/bin/env node\nconsole.log(1)"));
    assert(app_controller::lex_needs_update(st) && app_controller::document_language(st, 0, false) == "javascript");
    app_controller::rebuild_lex_states(st);
    assert(st.lex_language == ide_state::LANG_TS && !app_controller::lex_needs_update(st));
    assert(text_buffer::undo(st.editor_buf));
    app_controller::mark_active_editor_dirty(st);
    app_controller::rebuild_lex_states(st);
    assert(st.lex_language == ide_state::LANG_PYTHON && app_controller::document_language(st, 0, true) == "Python");

    app_controller::grid_split_2x2(st, 1);
    assert(app_controller::document_language(st, 1, false) == "python");
    assert(app_controller::document_language(st, 2, false) == "plaintext");
    app_controller::grid_focus_group(st, 3);
    assert(app_controller::focused_file(st) == 3 && app_controller::document_language(st, 3, false) == "shellscript");
    text_buffer::select_all(st.grid_buf4);
    assert(text_buffer::insert_text(st.grid_buf4, "#!/usr/bin/env node\npass"));
    app_controller::mark_active_editor_dirty(st);
    text_buffer::select_all(st.grid_buf4);
    assert(app_controller::eval_when_context(st, "editorLangId == javascript && editorHasSelection"));
    assert(app_controller::document_language(st, 3, true) == "JavaScript");
    assert(app_controller::set_focused_language(st, ide_state::LANG_PLAIN));
    assert(app_controller::document_language(st, 3, false) == "plaintext");
    assert(!app_controller::set_focused_language(st, -1));
    assert(!app_controller::set_focused_language(st, ide_state::LANG_PYTHON, true));
    assert(app_controller::set_focused_language(st, -1, true));
    assert(app_controller::document_language(st, 3, false) == "javascript");
    app_controller::grid_focus_group(st, 0);
    assert(app_controller::eval_when_context(st, "editorLangId == python && !editorHasSelection"));

    // Collapse the two bottom panes. Only the dirty snapshot contains Node.
    app_controller::grid_split_right(st, 2);
    assert(st.grid_group_count == 2 && app_controller::document_pane(st, 3) == -1);
    assert(app_controller::document_language(st, 3, false) == "javascript");
    assert(app_controller::snapshot_line_fits(1, 2, 3));
    assert(!app_controller::snapshot_line_fits(-1, 2, 3) && !app_controller::snapshot_line_fits(0, 0, 3));
    assert(!app_controller::snapshot_line_fits(1, 9223372036854775807, 9223372036854775807));
    write_stdout("PASS first-line edit, undo, path priority, focused selection, automatic mode and hidden dirty snapshot\n");
}

fn test_association_reload(base: const u8[:], profile: const u8[:], gallery: const u8[:]) {
    let ws = str(base, "/languages");
    let root = str(ws, "/");
    let outside = str(base, "/other");
    let local = str(ws, "/.kstudio/extensions/project-lang");
    let installed = str(gallery, "/extensions/user-lang");
    let user = str(profile, "/desktop.json");
    let project = str(ws, "/.kstudio/settings.json");
    let legacy = str(ws, "/.vscode/settings.json");
    assert(os::make_dir_all(local) && os::make_dir_all(installed) && os::make_dir_all(str(ws, "/.vscode")));
    assert(os::write_file_atomic(str(installed, "/package.json"),
        "{\"publisher\":\"probe\",\"name\":\"user-lang\",\"contributes\":{\"languages\":[{\"id\":\"blossom\",\"aliases\":[\"Blossom\"],\"extensions\":[\".petal\"],\"firstLine\":\"^MAGIC\"}]}}"));
    assert(os::write_file_atomic(str(local, "/package.json"),
        "{\"publisher\":\"probe\",\"name\":\"project-lang\",\"contributes\":{\"languages\":[{\"id\":\"python\",\"extensions\":[\".petal\"],\"firstLine\":\"^MAGIC\"}]}}"));
    assert(os::write_file_atomic(user, "{\"version\":1,\"files.associations\":{\"*.data\":\"rust\"}}"));
    assert(os::write_file_atomic(project, "{\"files.associations\":{\"*.data\":\"python\",\"raw\":\"plaintext\"}}"));
    assert(os::write_file_atomic(legacy, "{}"));
    let unrelated = str(ws, "/desktop.json");
    assert(os::write_file_atomic(unrelated, "{}"));
    let data = str(ws, "/a.data");
    let petal = str(ws, "/test.petal");
    let js = str(ws, "/view.js");
    let script = str(ws, "/script");
    let raw = str(ws, "/raw");
    assert(os::write_file_atomic(script, "MAGIC alpha\n") && os::write_file_atomic(raw, "MAGIC beta\n"));
    assert(os::write_file_atomic(data, "MAGIC") && os::write_file_atomic(petal, "#!/bin/bash") && os::write_file_atomic(js, "c"));
    var st = app_controller::AppState { headless_mode: true, .. };
    st.data_dir.append(profile);
    assert(app_controller::open_folder_path(st, root, 1));
    app_controller::open_file_by_full_path(st, data, "a.data");
    let idx = st.active_file_idx;
    assert(!st.workspace_trusted && app_controller::effective_lang_id(st, idx) == ide_state::LANG_PYTHON);
    assert(app_controller::eval_when_context(st, "editorLangId == python"));
    assert(app_controller::document_language(st, idx, false) == "python");
    assert(app_controller::set_focused_language(st, ide_state::LANG_RUST));
    assert(app_controller::document_language(st, idx, false) == "rust");
    assert(app_controller::effective_lang_id(st, idx) == ide_state::LANG_RUST);
    assert(app_controller::set_focused_language(st, -1, true));
    assert(app_controller::document_language(st, idx, false) == "python");
    app_controller::open_file_by_full_path(st, raw, "raw");
    assert(app_controller::document_language(st, st.active_file_idx, false) == "plaintext");
    app_controller::open_file_by_full_path(st, js, "view.js");
    assert(app_controller::document_language(st, st.active_file_idx, false) == "javascript");
    app_controller::open_file_by_full_path(st, petal, "test.petal");
    let tab = st.active_file_idx;
    assert(app_controller::effective_lang_id(st, tab) == 101);
    assert(app_controller::document_language(st, tab, true) == "Blossom");
    assert(app_controller::document_language(st, tab, false) == "blossom");
    assert(app_controller::eval_when_context(st, "editorLangId == blossom"));
    app_controller::open_file_by_full_path(st, script, "script");
    let run = st.active_file_idx;
    assert(app_controller::document_language(st, run, true) == "Blossom");
    assert(app_controller::effective_lang_id(st, run) == 101);
    let ext = extension_index(st, "probe.user-lang");
    assert(ext >= 0);
    app_controller::toggle_extension_enabled(st, ext, 2);
    assert(file_languages::lookup(petal) == "" && app_controller::effective_lang_id(st, tab) == ide_state::LANG_PLAIN);
    assert(app_controller::document_language(st, run, false) == "plaintext");
    app_controller::toggle_extension_enabled(st, extension_index(st, "probe.user-lang"), 3);
    assert(file_languages::lookup(petal) == "blossom");
    assert(app_controller::document_language(st, run, false) == "blossom");
    app_controller::set_workspace_trust(st, true, 4);
    assert(file_languages::lookup(petal) == "python" && app_controller::effective_lang_id(st, tab) == ide_state::LANG_PYTHON);
    assert(app_controller::document_language(st, run, false) == "python");
    app_controller::set_workspace_trust(st, false, 5);
    assert(file_languages::lookup(petal) == "blossom" && app_controller::effective_lang_id(st, tab) == 101);
    assert(app_controller::document_language(st, run, false) == "blossom");
    assert(ext_declarative::next_lexer(98) == 199 && ext_declarative::next_lexer(99) == 0);
    edit_settings(st, project, "settings.json", "{/*live*/\"files.associations\":{\"*.data\":\"go\"}}");
    assert(app_controller::effective_lang_id(st, idx) == ide_state::LANG_GO);
    edit_settings(st, legacy, "settings.json", "{\"files.associations\":{\"*.ext\":\"rust\"}}");
    assert(file_languages::lookup("sample.ext") == "rust");
    edit_settings(st, user, "desktop.json", "{\"version\":1,\"files.associations\":{\"*.data\":\"json\",\"*.user\":\"sql\"}}");
    assert(file_languages::lookup("sample.user") == "sql" && file_languages::lookup(data) == "go");
    st.prefs_dirty = true;
    edit_settings(st, unrelated, "desktop.json", "{\"version\":1}");
    assert(st.prefs_dirty);
    assert(app_controller::open_folder_path(st, outside, 15));
    assert(file_languages::lookup("sample.ext") == "" && file_languages::lookup("sample.data") == "json");
    assert(os::remove_dir_all(installed));
    write_stdout("PASS active lexer, document ID, label, override, firstLine disable, trust and revocation, settings save and workspace switch\n");
}

fn main() {
    var tmp: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-trust-", tmp));
    defer { let _ = os::remove_dir_all(tmp[..]); };
    let state = str(tmp[..], "/profile");
    let ext = str(tmp[..], "/gallery");
    let ws = str(tmp[..], "/project");
    let other = str(tmp[..], "/other");
    let marker = str(ws, "/task.out");
    assert(os::make_dir_all(state) && os::make_dir_all(other));
    assert(setenv("KSTUDIO_DATA_DIR", state) && setenv("KSTUDIO_HOME_OVERRIDE", ext));
    manifest(str(ext, "/extensions/user-probe"), "user-probe");
    manifest(str(ws, "/.kstudio/extensions/project-probe"), "project-probe");
    test_first_line_panes(tmp[..]);
    test_association_reload(tmp[..], state, ext);
    test_icon_preview(str(tmp[..], "/preview"));
    test_file_icon_theme(state, ws, other);
    test_scope_isolation(state, ws, other);
    assert(os::write_file_atomic(str(ws, "/main.k"), "fn main() {}\n"));
    assert(os::write_file_atomic(str(ws, "/.kstudio/settings.json"), "{\"terminal_shell\":\"/bin/sh\"}"));
    assert(os::write_file_atomic(str(ws, "/.kstudio/tasks.json"),
        "{\"tasks\":[{\"label\":\"Local marker\",\"command\":\"printf trusted > task.out\"}]}"));
    assert(os::write_file_atomic(str(ws, "/.kstudio/launch.json"),
        "{\"configurations\":[{\"name\":\"Local probe\",\"type\":\"k\",\"request\":\"launch\",\"program\":\"main.k\"}]}"));

    var st = app_controller::AppState { headless_mode: true, .. };
    assert(app_controller::open_folder_path(st, ws, 1));
    check_restricted(st, marker);
    app_controller::prompt_workspace_trust(st, 2);
    assert(st.dialog_kind == ide_state::DIALOG_WORKSPACE_TRUST);
    app_controller::close_confirm_dialog(st);
    assert(!kense_storage::is_workspace_trusted(ws));
    app_controller::prompt_workspace_trust(st, 3);
    assert(app_controller::open_folder_path(st, other, 4));
    app_controller::execute_confirm_dialog(st, true, 5);
    assert(!st.workspace_trusted && !kense_storage::is_workspace_trusted(ws) && !kense_storage::is_workspace_trusted(other));
    write_stdout("PASS restricted startup, cancelled grant and stale confirmation after switching folders\n");

    assert(app_controller::open_folder_path(st, ws, 6));
    app_controller::prompt_workspace_trust(st, 7);
    app_controller::execute_confirm_dialog(st, true, 8);
    assert(st.workspace_trusted && kense_storage::is_workspace_trusted(ws) && !kense_storage::is_workspace_trusted(other));
    assert(st.terminal_shell[..] == "/bin/sh" && st.user_shell[..] != "/bin/sh");
    assert(extension_index(st, "local.project-probe") >= 0);
    check_allowed_task(st, marker);
    probe_requests(st, true);
    write_stdout("PASS explicit trust enables the workspace shell, a real PTY task and DAP and extension dispatch\n");

    app_controller::bind_edit_request(st, 23, true, true);
    app_controller::prompt_workspace_trust(st, 9);
    app_controller::execute_confirm_dialog(st, true, 10);
    assert(!kense_storage::is_workspace_trusted(ws) && !st.save_after_format && st.edit_request_id == 0);
    check_restricted(st, marker);
    app_controller::prompt_workspace_trust(st, 11);
    app_controller::set_workspace_trust(st, true, 12);
    app_controller::execute_confirm_dialog(st, true, 13);
    assert(st.workspace_trusted && kense_storage::is_workspace_trusted(ws));
    app_controller::set_workspace_trust(st, false, 14);
    assert(app_controller::open_folder_path(st, ws, 15));
    check_restricted(st, marker);
    write_stdout("PASS revoke resets services and shell, blocks stale prompts and persists across reopen\n");
}
