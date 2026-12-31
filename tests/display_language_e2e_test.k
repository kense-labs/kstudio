import std;
import os;
import kui;
import gfx;
import kgpui;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.language_packs;
import kstudio.src.interfaces.theme;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.infrastructure.exthost_bridge;
import kstudio.src.interfaces.motion;
import kstudio.src.interfaces.ide_view;
import kstudio.src.interfaces.welcome_view;

var stamp: i64 = 100;

fn frame(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    stamp += 40;
    if ui.events.len > 0 { kui_ui::dispatch_events(ui); }
    kense_motion::begin_frame(stamp, true);
    ui.begin_frame(1600.0, 930.0, 1.0);
    app_controller::handle_keyboard(st, ui, stamp);
    let root = if st.screen == kense_workspace::SCREEN_WELCOME {
        welcome_view::render_welcome(ui, st, stamp)
    } else { ide_view::render_ide(ui, st, stamp) };
    kui_ui::finish_frame(ui, dl, root.idx);
    ui.clear_events();
}


fn click(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, id: u64) {
    let b = ui.bounds_of(id);
    assert(b.size.width > 0.0 && b.size.height > 0.0);
    let x = b.origin.x + b.size.width * 0.5;
    let y = b.origin.y + b.size.height * 0.5;
    assert(x > 0.0 && x < 1600.0 && y > 0.0 && y < 930.0);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: x, y: y, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: x, y: y, button: 1, clicks: 1, .. }, "");
    frame(ui, st, dl);
    frame(ui, st, dl);
}



fn key(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, name: const u8[:], palette: bool = false) {
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, shift: palette, meta: palette, .. }, name);
    frame(ui, st, dl);
}

fn rendered(dl: const kui_ui::DrawList&, label: const u8[:]) -> bool {
    for cmd in dl.texts { if dl.text_slice(cmd) == label { return true; } }
    return false;
}

fn install(root: const u8[:], manifest: const u8[:]) {
    assert(os::make_dir_all(str(root, "/i18n")));
    assert(os::write_file_atomic(str(root, "/package.json"), manifest));
    assert(os::write_file_atomic(str(root, "/i18n/main.json"), "{\"contents\": {\"workbench\": {\"Trusted\":\"Approuvé\",\"Welcome to KStudio\":\"Bienvenue dans KStudio\",\"Get Started\":\"Commencer\",\"Preferences: Open Settings\":\"Ouvrir les paramètres\",\"Find\":\"Chercher\",\"workbench.view.explorer\": \"Fichiers\", \"Search\": \"Recherche\", \"sourceControl\": \"Gestion\", \"runAndDebug\": \"Déboguer\", \"Extensions\": \"Modules\", \"Testing\": \"Tests\", \"Problems\": \"Erreurs\", \"Output\": \"Sortie\", \"Debug Console\": \"Console\", \"Terminal\": \"Shell\", \"Display Language\": \"Langue d’affichage\"}}}"));
}

fn switch_menu(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    click(ui, st, dl, kui_ui::eid_hash("kense-ide-manage"));
    assert(st.manage_menu_open);
    let english = st.display_locale.len > 0;
    let prior = st.zh;
    click(ui, st, dl, kui_ui::eid_hash("kense-manage-lang"));
    assert(st.manage_menu_open && st.zh == prior);
    click(ui, st, dl, kui_ui::eid_hash(if english { "kstudio-choice-0" } else { "kstudio-choice-1" }));
    assert(!st.manage_menu_open && ui.chinese == st.zh);
}

fn save(st: app_controller::AppState&) {
    assert(st.prefs_dirty);
    st.headless_mode = false;
    app_controller::flush_prefs_if_dirty(st, false);
    st.headless_mode = true;
    assert(!st.prefs_dirty);
    var p = kense_storage::DesktopPrefs { .. };
    assert(kense_storage::load_prefs(st.data_dir[..], p));
    assert(p.zh == st.zh && p.lang_manual && p.display_locale[..] == st.display_locale[..]);
}

fn session(root: const u8[:], phase: const u8[:]) {
    var profile: u8[>..] = [];
    var home: u8[>..] = [];
    assert(env("KSTUDIO_DATA_DIR", profile) && profile.len > 0);
    assert(env("KSTUDIO_HOME_OVERRIDE", home) && home.len > 0);
    let installed = str(home[..], "/extensions/local.ui");
    if phase == "first" {
        install(installed, "{\"name\": \"ui\", \"publisher\": \"local\", \"version\": \"1.0.0\", \"contributes\": {\"localizations\": [{\"languageId\": \"fr-CA\", \"localizedLanguageName\": \"Français\", \"translations\": [{\"id\": \"vscode\", \"path\": \"./i18n/main.json\"}]}]}}");
        install(str(root, "/.kstudio/extensions/project"), "{\"name\": \"de\", \"publisher\": \"local\", \"version\": \"1.0.0\", \"contributes\": {\"localizations\": [{\"languageId\": \"de\", \"localizedLanguageName\": \"Français\", \"translations\": [{\"id\": \"vscode\", \"path\": \"./i18n/main.json\"}]}]}}");
        assert(kense_storage::set_workspace_trusted(root, true));
    }
    if phase == "disabled" {
        assert(os::write_file_atomic(str(home[..], "/extensions_state.json"), "{\"disabled\":[\"local.ui\"]}"));
    }
    if phase == "restore" { assert(os::delete_file(str(home[..], "/extensions_state.json"))); }
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { reduced_motion: true, auto_update_disabled: true, .. };
    app_controller::init_app(st, false, false);
    assert(st.data_dir[..] == profile[..]);
    st.headless_mode = true;
    assert(app_controller::open_folder_path(st, root, stamp));
    if phase == "restart" {
        app_controller::skip_splash(st);
        assert(st.screen == kense_workspace::SCREEN_WELCOME);
        frame(ui, st, dl);
        frame(ui, st, dl);
        assert(rendered(dl, "Bienvenue dans KStudio") && rendered(dl, "Commencer"));
        let lang = kui_ui::eid_hash("kense-welcome-lang");
        click(ui, st, dl, lang);
        assert(rendered(dl, "Get Started") && st.display_locale.len == 0);
        click(ui, st, dl, lang);
        assert(st.zh && ui.chinese);
        click(ui, st, dl, lang);
        assert(rendered(dl, "Commencer") && st.display_locale[..] == "fr-ca");
        click(ui, st, dl, kui_ui::eid_hash("kense-welcome-start"));
        assert(st.screen == kense_workspace::SCREEN_WORKSPACE);
        save(st);
        print("PASS restored welcome, language cycling, start and personal preference");
    } else { app_controller::enter_workspace(st); }
    assert(st.workspace_trusted && !st.ide_right_panel);
    st.settings_use_modal = true;
    st.ide_bottom_panel = true;
    st.ide_bottom_tab = app_controller::BOTTOM_TAB_PROBLEMS;
    st.ide_sidebar = true;
    st.ide_nav = kense_workspace::IDE_NAV_EXPLORER;
    ui.chinese = st.zh;
    frame(ui, st, dl);
    frame(ui, st, dl);
    if phase == "disabled" {
        assert(language_packs::g_packs.len == 0 && st.display_locale[..] == "fr-ca");
        assert(rendered(dl, "EXPLORER") && rendered(dl, "PROBLEMS"));
        print("PASS disabled extension falls back to English and retains requested locale");
        return;
    }
    if phase == "override" {
        app_controller::override_startup_language(st, true);
        frame(ui, st, dl);
        assert(rendered(dl, "资源管理器") && language_packs::g_selected < 0);
        st.prefs_dirty = true;
        st.headless_mode = false;
        app_controller::flush_prefs_if_dirty(st, false);
        var prefs = kense_storage::DesktopPrefs { .. };
        assert(kense_storage::load_prefs(profile[..], prefs) && prefs.display_locale[..] == "fr-ca" && !prefs.zh);
        print("PASS temporary CLI language preserves the saved pack after a preference flush");
        return;
    }
    assert(language_packs::g_packs.len == 1 && language_packs::index("de") < 0);
    if phase == "first" {
        assert(!st.zh && rendered(dl, "EXPLORER"));
        switch_menu(ui, st, dl);
        assert(st.zh && rendered(dl, "资源管理器") && rendered(dl, "调试控制台"));
        st.settings_section = ide_state::SETTINGS_SEC_APP;
        app_controller::open_settings(st, false);
        frame(ui, st, dl);
        frame(ui, st, dl);
        click(ui, st, dl, kui_ui::eid_hash("kense-set-lang"));
        assert(!st.zh && !ui.chinese && rendered(dl, "Français"));
        assert(rendered(dl, "Langue d’affichage"));
        key(ui, st, dl, "Escape");
        st.workspace_prefs_dirty = true;
        st.settings_scope = 1;
        save(st);
        var workspace_json: u8[>..] = [];
        assert(os::read_file(str(root, "/.kstudio/settings.json"), workspace_json));
        assert(find(workspace_json[..], "displayLocale") < 0 && find(workspace_json[..], "fr-ca") < 0);
        print("PASS mouse menu and settings language changes, translated settings, profile save");
    }
    assert(st.display_locale[..] == "fr-ca" && !st.zh);
    if phase == "restore" {
        assert(rendered(dl, "Fichiers"));
        switch_menu(ui, st, dl);
        assert(st.display_locale.len == 0 && rendered(dl, "EXPLORER"));
        save(st);
        print("PASS re-enabled pack restores saved locale, switching back clears translations");
        return;
    }
    if phase == "restart" {
        assert(rendered(dl, "Approuvé"));
        key(ui, st, dl, "P", true);
        frame(ui, st, dl);
        assert(st.quick_open_visible && rendered(dl, "Ouvrir les paramètres"));
        key(ui, st, dl, "Escape");
        st.active_input = app_controller::INPUT_EDITOR;
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, meta: true, .. }, "F");
        frame(ui, st, dl);
        frame(ui, st, dl);
        assert(st.find_open && rendered(dl, "Chercher"));
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: 'x', .. }, "");
        frame(ui, st, dl);
        assert(st.find_query[..] == "x" && !rendered(dl, "Chercher") && rendered(dl, "x|"));
        key(ui, st, dl, "Backspace");
        assert(rendered(dl, "Chercher"));
        key(ui, st, dl, "Escape");
        print("PASS localized status bar, command palette and editor find widget");
    }
    let views = ["Fichiers","Recherche","Gestion","Déboguer","Modules","Tests"];
    let activity = kui_ui::eid_hash("kense-ide-act");
    for i in 6 {
        if i != st.ide_nav { click(ui, st, dl, kui_ui::eid_index(activity, i)); }
        assert(st.ide_nav == i && st.ide_sidebar && rendered(dl, views[i]));
    }
    let panels = ["kense-ide-bot-prob","kense-ide-bot-out","kense-ide-bot-dbg","kense-ide-bot-term"];
    let labels = ["Erreurs","Sortie","Console","Shell"];
    for i in 4 {
        click(ui, st, dl, kui_ui::eid_hash(panels[i]));
        assert(st.ide_bottom_tab == i && rendered(dl, labels[i]));
    }
    assert(kense_theme::tr(false, "Missing", "缺少") == "Missing");
    print("PASS ", phase, " offline translations in all six sidebars and four bottom panels, missing key fallback");
}

fn run_phase(exe: const u8[:], phase: const u8[:], root: const u8[:]) {
    var cmd: u8[>..] = [];
    k_tools::push_arg(cmd, exe);
    k_tools::push_arg(cmd, phase);
    k_tools::push_arg(cmd, root);
    cmd.push(0);
    var out: u8[>..] = [];
    var rc: i32 = -1;
    let ok = k_tools::run_capture(cmd[..], ".", 60000, 8192, out, rc);
    write_stdout(out[..]);
    assert(ok && rc == 0 && find(out[..], "PASS") >= 0);
}

fn main() {
    let argv = args();
    if argv.len == 3 { session(argv[2], argv[1]); return; }
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-lang-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    assert(os::write_file_atomic(str(root[..], "/main.k"), "import std;\nfn main() { print(private_name); }\n"));
    assert(os::make_dir_all(str(root[..], "/child")));
    run_phase(argv[0], "first", root[..]);
    run_phase(argv[0], "restart", root[..]);
    run_phase(argv[0], "override", root[..]);
    run_phase(argv[0], "disabled", root[..]);
    run_phase(argv[0], "restore", root[..]);
}

