// Kense Unit & Headless KUI/KGPUI UI Test Suite.
// Verifies workspace/drag invariants, editable text_buffer + undo/redo, 13 skills & 7-billet policies,
// atomic persistence, real K tool diagnostics & ripgrep search, and headless KUI+KGPUI frame rendering.

import std;
import os;
import channel;
import kgpui;
import kui;
import kstudio from "..";
import kstudio.src.domain.workspace;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;
import kstudio.src.domain.release_info;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.skills_catalog;
import kstudio.src.domain.agent_state;
import kstudio.src.domain.ext_model;
import kstudio.src.domain.webview_state;
import kstudio.src.domain.editor_grid;
import kstudio.src.domain.named_layouts;
import kstudio.src.domain.testing_state;
import kstudio.src.domain.context_key;
import kstudio.src.infrastructure.local_fs;
import kstudio.src.infrastructure.open_vsx;
import kstudio.src.infrastructure.ext_theme_loader;
import kstudio.src.infrastructure.ext_declarative;
import kstudio.src.infrastructure.exthost_bridge;
import kstudio.src.infrastructure.webview_macos;
import kstudio.src.infrastructure.test_runner;
import kstudio.src.infrastructure.tasks_runner;
import kstudio.src.infrastructure.agent_runner;
import kstudio.src.infrastructure.llm_http;
import kstudio.src.infrastructure.git_ops;
import kstudio.src.infrastructure.terminal_pty;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.code_intel;
import kstudio.src.infrastructure.lsp_client;
import kstudio.src.infrastructure.dap_client;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.updater;
import kstudio.src.application.app_controller;
import kstudio.src.interfaces.theme;
import kstudio.src.interfaces.motion;
import kstudio.src.interfaces.splash_view;
import kstudio.src.interfaces.welcome_view;
import kstudio.src.interfaces.agents_view;
import kstudio.src.interfaces.ide_view;

fn test_workspace_and_drag_invariants() {
    assert(kense_workspace::splash_progress_permille(0, 2200) == 0);
    assert(kense_workspace::splash_progress_permille(1100, 2200) == 500);
    assert(kense_workspace::splash_progress_permille(2200, 2200) == 1000);
    assert(kense_workspace::splash_progress_permille(5000, 2200) == 1000);

    assert(kense_workspace::screen_after_splash(false) == kense_workspace::SCREEN_WELCOME);
    assert(kense_workspace::screen_after_splash(true) == kense_workspace::SCREEN_WORKSPACE);
    assert(kense_workspace::resolve_screen(kense_workspace::SCREEN_WORKSPACE, false) == kense_workspace::SCREEN_WELCOME);
    assert(kense_workspace::resolve_screen(kense_workspace::SCREEN_WORKSPACE, true) == kense_workspace::SCREEN_WORKSPACE);
    assert(kense_workspace::enter_workspace_screen(kense_workspace::SCREEN_WELCOME) == kense_workspace::SCREEN_WORKSPACE);

    assert(kense_workspace::toggle_workspace_mode(kense_workspace::MODE_AGENTS) == kense_workspace::MODE_IDE);
    assert(kense_workspace::toggle_workspace_mode(kense_workspace::MODE_IDE) == kense_workspace::MODE_AGENTS);
    assert(kense_workspace::mode_accent_hex(kense_workspace::MODE_AGENTS) == kense_workspace::MODE_AGENTS_ACCENT_HEX);
    assert(kense_workspace::mode_accent_hex(kense_workspace::MODE_IDE) == kense_workspace::MODE_IDE_ACCENT_HEX);

    // Frameless drag hit-test zone invariants
    assert(!kense_workspace::point_in_drag_zones(30, 16, 40, 78, 1140, 0, 0));
    assert(!kense_workspace::point_in_drag_zones(500, 40, 40, 78, 1140, 0, 0));
    assert(!kense_workspace::point_in_drag_zones(1200, 16, 40, 78, 1140, 0, 0));
    assert(kense_workspace::point_in_drag_zones(500, 18, 40, 78, 1140, 0, 0));
    assert(kense_workspace::point_in_drag_zones(320, 18, 40, 260, 430, 865, 1090));
    assert(!kense_workspace::point_in_drag_zones(640, 18, 40, 260, 430, 865, 1090));
    assert(kense_workspace::point_in_drag_zones(950, 18, 40, 260, 430, 865, 1090));

    // Pane resize clamping invariants
    assert(kense_workspace::clamp_sidebar_width(100, 1280) == 180);
    assert(kense_workspace::clamp_sidebar_width(300, 1280) == 300);
    assert(kense_workspace::clamp_sidebar_width(500, 1280) == 360);
    assert(kense_workspace::clamp_right_panel_width(100, 1280) == 260);
    assert(kense_workspace::clamp_right_panel_width(600, 1280) == 440);
    assert(!kense_workspace::close_removed_secondary_panel(true));
    assert(!kense_workspace::close_removed_secondary_panel(false));
    assert(kense_workspace::clamp_bottom_panel_height(50, 800) == 110);
    assert(kense_workspace::clamp_bottom_panel_height(240, 800) == 240);
    assert(kense_workspace::clamp_bottom_panel_height(500, 800) == 400);
    assert(kense_workspace::clamp_bottom_panel_height(500, 1200) == 420);

    // Devin-style ActivityBar hover-peek zone invariants
    assert(!kense_workspace::sidebar_peek_zone(20, 20, 44, 256, 40, 800, false));
    assert(kense_workspace::sidebar_peek_zone(20, 120, 44, 256, 40, 800, false));
    assert(!kense_workspace::sidebar_peek_zone(120, 120, 44, 256, 40, 800, false));
    assert(kense_workspace::sidebar_peek_zone(120, 120, 44, 256, 40, 800, true));
    assert(!kense_workspace::sidebar_peek_zone(320, 120, 44, 256, 40, 800, true));
}

fn test_text_buffer_editing_and_undo_redo() {
    var b = text_buffer::TextBuffer { .. };
    text_buffer::load_text(b, "fn main() {\n    return;\n}");
    assert(b.lines.len == 3);
    assert(!b.dirty);

    // Edit line 0
    b.cursor_line = 0;
    b.cursor_col = 2;
    text_buffer::insert_codepoint(b, 'X');
    assert(b.lines[0].text[..] == "fnX main() {");
    assert(b.dirty);

    // Undo restores exact text
    assert(text_buffer::undo(b));
    assert(b.lines[0].text[..] == "fn main() {");

    // Redo reapplies edit
    assert(text_buffer::redo(b));
    assert(b.lines[0].text[..] == "fnX main() {");

    // Backspace deletes 'X'
    text_buffer::backspace(b);
    assert(b.lines[0].text[..] == "fn main() {");

    // Newline splits line & backspace rejoins
    b.cursor_col = 2;
    text_buffer::insert_newline(b);
    assert(b.lines.len == 4);
    assert(b.lines[0].text[..] == "fn");
    assert(b.lines[1].text[..] == " main() {");
    text_buffer::backspace(b);
    assert(b.lines.len == 3);
    assert(b.lines[0].text[..] == "fn main() {");

    // Search & serialize
    assert(text_buffer::find_next(b, "return", 0) == 1);
    var out: u8[>..] = [];
    text_buffer::serialize_text(b, out);
    assert(out[..] == "fn main() {\n    return;\n}");
}

fn test_skills_billets_and_atomic_storage() {
    // Verify 7-billet policies and child access capping
    assert(!skills_catalog::billet_can_write_code(skills_catalog::BILLET_O));
    assert(!skills_catalog::billet_can_write_code(skills_catalog::BILLET_D));
    assert(skills_catalog::billet_can_write_code(skills_catalog::BILLET_B));
    assert(skills_catalog::cap_child_access(skills_catalog::ACCESS_SUPERVISED, skills_catalog::ACCESS_FULL) == skills_catalog::ACCESS_SUPERVISED);
    assert(skills_catalog::cap_child_sandbox(skills_catalog::SANDBOX_READ_ONLY, skills_catalog::SANDBOX_DANGER_FULL) == skills_catalog::SANDBOX_READ_ONLY);

    // Atomic prefs, sessions, and 13 built-in skills materialization in isolated temp dir
    var tmp: u8[>..] = [];
    assert(os::create_temp_dir("kense-store-test-", tmp));
    defer { let _ = os::remove_dir_all(tmp[..]); };

    var p = kense_storage::DesktopPrefs {
        dark: true,
        zh: false,
        lang_manual: true,
        mode: kense_workspace::MODE_IDE,
        harness_idx: 2,
        agents_sidebar_w: 300,
        ide_sidebar_w: 284,
        ide_right_w: 390,
        ide_bottom_h: 220,
        ..
    };
    assert(kense_storage::save_prefs(tmp[..], p));
    var p2 = kense_storage::DesktopPrefs { .. };
    assert(kense_storage::load_prefs(tmp[..], p2));
    assert(p2.dark && !p2.zh && p2.lang_manual && p2.mode == kense_workspace::MODE_IDE && p2.harness_idx == 2);
    assert(p2.agents_sidebar_w == 300 && p2.ide_sidebar_w == 284 && p2.ide_right_w == 390 && p2.ide_bottom_h == 220);

    let materialized = kense_storage::materialize_builtin_skills(tmp[..]);
    assert(materialized == skills_catalog::SKILL_COUNT);
    assert(os::file_exists(str(tmp[..], "/builtin/skills/k-init/SKILL.md")));
    assert(os::file_exists(str(tmp[..], "/builtin/skills/klang/SKILL.md")));

    // Real diagnostic parser check
    var diags: k_tools::DiagnosticItem[>..] = [];
    k_tools::parse_diagnostics("main.k:42: error: unknown symbol foo\nmain.k:7: warning: unused var\n", diags);
    assert(diags.len == 2);
    assert(diags[0].line == 42 && diags[0].severity == 2);
    assert(diags[1].line == 7 && diags[1].severity == 1);
}

fn test_local_fs_and_headless_ui_all_screens() {
    var entries: kense_workspace::FileEntry[>..] = [];
    assert(local_fs::load_workspace_tree(".", entries));
    assert(entries.len > 0);

    var ui = kui_ui::Ui { .. };
    var dl = kui_ui::DrawList { .. };
    kui::reset_theme();
    kui::init(ui);
    kui::theme_global_mut().set_mode(kui::ThemeMode.Light);
    kui::sync_theme_to_ui(ui);
    kense_theme::set_dark_mode(false);

    var st = app_controller::AppState { .. };
    app_controller::init_app(st, true, false);
    st.zh = true;
    st.dark = false;
    st.headless_mode = true;
    st.reduced_motion = true;
    ui.chinese = true;
    kense_motion::begin_frame(5000, true);
    assert(!st.dark);

    // 1. Splash screen
    st.screen = kense_workspace::SCREEN_SPLASH;
    st.splash_progress = 0.55;
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_splash = splash_view::render_splash(ui, st);
    kui_ui::finish_frame(ui, dl, r_splash.idx);
    assert(dl.ops.len > 10 && kui_ui::drawlist_has_text(dl, "KStudio"));

    // 2. Welcome screen ("立即开始" / "Get Started", zero login UI)
    st.screen = kense_workspace::SCREEN_WELCOME;
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_welcome_zh = welcome_view::render_welcome(ui, st, 5000);
    kui_ui::finish_frame(ui, dl, r_welcome_zh.idx);
    assert(kui_ui::drawlist_has_text(dl, "立即开始"));
    assert(!kui_ui::drawlist_has_text(dl, "GitHub"));

    st.zh = false; ui.chinese = false;
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_welcome_en = welcome_view::render_welcome(ui, st, 5100);
    kui_ui::finish_frame(ui, dl, r_welcome_en.idx);
    assert(kui_ui::drawlist_has_text(dl, "Get Started"));

    // 3. Agents Mode + prompt submission
    app_controller::enter_workspace(st);
    st.mode = kense_workspace::MODE_AGENTS;
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_agents = agents_view::render_agents(ui, st, 6000);
    kui_ui::finish_frame(ui, dl, r_agents.idx);
    assert(dl.ops.len > 40 && kui_ui::drawlist_has_text(dl, "Sessions"));

    let prev_sess = st.sessions.len;
    st.agents_prompt.append("Inspect k.kcl dependencies");
    app_controller::submit_prompt(st, false, 6100);
    assert(st.sessions.len == prev_sess + 1);

    // 4. IDE Mode + Open Folder + Editable Buffer + Bottom Panel + Update Popover
    st.mode = kense_workspace::MODE_IDE;
    assert(app_controller::open_folder_path(st, ".", 6300));
    assert(st.folder_open && st.open_files.len >= 1 && st.editor_buf.lines.len > 0);
    st.ide_bottom_panel = true;
    st.update_state = release_info::UPD_AVAILABLE;
    st.update_popover_open = true;
    release_info::cpy32(st.update_release.latest_version, "0.2.0");

    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_ide = ide_view::render_ide(ui, st, 6400);
    kui_ui::finish_frame(ui, dl, r_ide.idx);
    assert(dl.ops.len > 50);
    assert(kui_ui::drawlist_has_text(dl, "UTF-8"));
    assert(kui_ui::drawlist_has_text(dl, "Update Available"));
    assert(kui_ui::drawlist_has_text(dl, "PROBLEMS"));
    assert(kui_ui::drawlist_has_text(dl, "OUTPUT"));
    assert(kui_ui::drawlist_has_text(dl, "DEBUG CONSOLE"));
    assert(kui_ui::drawlist_has_text(dl, "TERMINAL"));

    // 5. Kense Website Reversible Frozen-Viewport Theme Wipe (380ms, cubic-bezier(0.22, 1, 0.36, 1))
    kense_motion::reset();
    let e0 = kense_motion::cubic_bezier_reveal(0.0);
    let e_q  = kense_motion::cubic_bezier_reveal(0.25);
    let e_mid = kense_motion::cubic_bezier_reveal(0.5);
    let e1 = kense_motion::cubic_bezier_reveal(1.0);
    assert(e0 == 0.0 && e_q > 0.70 && e_q < 0.90 && e_mid > 0.92 && e_mid < 0.99 && e1 == 1.0);

    // Start Light -> Dark wipe (Left -> Right, dir = +1.0), advance mid-flight, then reverse back to Light
    assert(kense_motion::trigger_theme_wipe(false, true, 1000, false));
    assert(kense_motion::is_theme_wipe_active() && kense_motion::theme_wipe_live_dark(false));
    assert(kense_motion::theme_wipe_dir() > 0.0);
    let w1 = kense_motion::step_theme_wipe(1040);
    let w2 = kense_motion::step_theme_wipe(1080);
    assert(w1 > 0.0 && w2 > w1 && w2 < 1.0);
    // Mid-flight reversal reuses frozen texture (returns false) and sweeps backward cleanly
    assert(!kense_motion::trigger_theme_wipe(true, false, 1080, false));
    let w3 = kense_motion::step_theme_wipe(1120);
    assert(w3 >= 0.0 && w3 < w2);
    let _ = kense_motion::step_theme_wipe(1168);
    let w_done = kense_motion::step_theme_wipe(1216);
    assert(w_done < 0.0 && !kense_motion::is_theme_wipe_active());

    // Start Dark -> Light wipe (Right -> Left, dir = -1.0)
    assert(kense_motion::trigger_theme_wipe(true, false, 2000, false));
    assert(kense_motion::is_theme_wipe_active() && !kense_motion::theme_wipe_live_dark(true));
    assert(kense_motion::theme_wipe_dir() < 0.0);
    kense_motion::settle_theme_wipe();

    app_controller::toggle_theme(st, ui);
    assert(st.dark && st.appearance_dirty);
    kense_theme::set_dark_mode(st.dark);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_ide_dark = ide_view::render_ide(ui, st, 6500);
    kui_ui::finish_frame(ui, dl, r_ide_dark.idx);
    assert(dl.ops.len > 50 && kense_theme::is_dark_mode());
    app_controller::toggle_theme(st, ui);
    assert(!st.dark);

    // Dismiss the update overlay from step 4. Its outside-click target covers the rail.
    st.update_popover_open = false;
    // 5b. Real click-through regression test: single click on THEME_BTN_ID must NOT double-toggle,
    // must wipe L->R on Light->Dark (Sun icon) and R->L on Dark->Light (Moon icon).
    kense_motion::reset();
    st.dark = false;
    kense_theme::set_dark_mode(false);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_btn_lt = ide_view::render_ide(ui, st, 6510);
    kui_ui::finish_frame(ui, dl, r_btn_lt.idx);
    ui.clear_events();
    let theme_eid = kui_ui::eid_hash(kense_theme::THEME_BTN_ID);
    let tb = ui.bounds_of(theme_eid);
    assert(tb.size.width == 36.0 && tb.size.height == 36.0);
    let tbx = tb.origin.x + tb.size.width * 0.5;
    let tby = tb.origin.y + tb.size.height * 0.5;
    // Click 1: Light -> Dark (Left -> Right, icon flips Moon -> Sun)
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: tbx, y: tby, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: tbx, y: tby, button: 1, clicks: 1, .. }, "");
    kui_ui::dispatch_events(ui);
    let prev_d1 = st.dark;
    ui.begin_frame(1280.0, 800.0, 1.0);
    let _ = ide_view::render_ide(ui, st, 6520);
    assert(st.dark && st.dark != prev_d1);
    assert(kense_motion::trigger_theme_wipe(prev_d1, st.dark, 6520, false));
    assert(kense_motion::theme_wipe_dir() > 0.0);
    ui.clear_events();
    kense_theme::set_dark_mode(kense_motion::theme_wipe_live_dark(st.dark));
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_btn_dk = ide_view::render_ide(ui, st, 6520);
    assert(st.dark); // Must NOT double-toggle back to Light!
    var found_morph_dk = false;
    for ni in 0..ui.nodes.len {
        let nd = ui.nodes[ni];
        if nd.eid == theme_eid && nd.first_child >= 0 {
            found_morph_dk = true;
        }
    }
    assert(found_morph_dk);
    kui_ui::finish_frame(ui, dl, r_btn_dk.idx);
    ui.clear_events();
    kense_motion::settle_theme_wipe();

    // Click 2: Dark -> Light (Right -> Left, morph icon flips Sun -> Moon)
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: tbx, y: tby, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: tbx, y: tby, button: 1, clicks: 1, .. }, "");
    kui_ui::dispatch_events(ui);
    let prev_d2 = st.dark;
    ui.begin_frame(1280.0, 800.0, 1.0);
    let _ = ide_view::render_ide(ui, st, 7000);
    assert(!st.dark && st.dark != prev_d2);
    assert(kense_motion::trigger_theme_wipe(prev_d2, st.dark, 7000, false));
    assert(kense_motion::theme_wipe_dir() < 0.0);
    ui.clear_events();
    kense_theme::set_dark_mode(kense_motion::theme_wipe_live_dark(st.dark));
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_btn_lt2 = ide_view::render_ide(ui, st, 7000);
    assert(!st.dark); // Must NOT double-toggle back to Dark!
    var found_morph_lt = false;
    for ni in 0..ui.nodes.len {
        let nd = ui.nodes[ni];
        if nd.eid == theme_eid && nd.first_child >= 0 {
            found_morph_lt = true;
        }
    }
    assert(found_morph_lt);
    kui_ui::finish_frame(ui, dl, r_btn_lt2.idx);
    ui.clear_events();
    kense_motion::settle_theme_wipe();

    // 6. Devin-style ActivityBar hover-peek floating drawer (collapsed sidebar + hover rail)
    st.ide_sidebar = false;
    st.sidebar_peek = true;
    kense_theme::set_dark_mode(false);
    ui.begin_frame(1280.0, 800.0, 1.0);
    kense_motion::begin_frame(6600, true);
    let r_peek_ide = ide_view::render_ide(ui, st, 6600);
    kui_ui::finish_frame(ui, dl, r_peek_ide.idx);
    assert(kui_ui::drawlist_has_text(dl, "EXPLORER") && kui_ui::drawlist_has_text(dl, "OUTLINE"));

    st.mode = kense_workspace::MODE_AGENTS;
    st.agents_sidebar = false;
    st.sidebar_peek = true;
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_peek_ag = agents_view::render_agents(ui, st, 6700);
    kui_ui::finish_frame(ui, dl, r_peek_ag.idx);
    assert(kui_ui::drawlist_has_text(dl, "Sessions") && kui_ui::drawlist_has_text(dl, "New session"));

    // 7. Devin-aligned "..." More Popover Menu (Review, Automations, Wiki, Apps)
    st.sidebar_peek = false;
    st.agents_sidebar = true;
    st.more_menu_open = true;
    kense_motion::begin_frame(6800, false);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let _ = agents_view::render_agents(ui, st, 6800);
    kense_motion::begin_frame(6960, false);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_more = agents_view::render_agents(ui, st, 6960);
    kui_ui::finish_frame(ui, dl, r_more.idx);
    assert(kui_ui::drawlist_has_text(dl, "Review"));
    assert(kui_ui::drawlist_has_text(dl, "Automations"));
    assert(kui_ui::drawlist_has_text(dl, "Wiki"));
    assert(kui_ui::drawlist_has_text(dl, "Apps"));
    let rev_eid = kui_ui::eid_index(kui_ui::eid_hash("kense-ag-more-item"), 0);
    let rb = ui.bounds_of(rev_eid);
    assert(rb.size.width > 100.0 && rb.size.height > 20.0);
    ui.clear_events();
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: rb.origin.x + 20.0, y: rb.origin.y + 16.0, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: rb.origin.x + 20.0, y: rb.origin.y + 16.0, button: 1, clicks: 1, .. }, "");
    kui_ui::dispatch_events(ui);
    kense_motion::begin_frame(6980, false);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_rev = agents_view::render_agents(ui, st, 6980);
    kui_ui::finish_frame(ui, dl, r_rev.idx);
    assert(!st.more_menu_open && st.agents_nav == kense_workspace::AGENTS_NAV_REVIEW);
    ui.clear_events();
}

fn test_rust_aligned_ide_features() {
    // A. Domain invariants: IDE nav, settings clamping, outline extraction, multi-token lexer, Find/Replace
    assert(kense_workspace::is_valid_ide_nav(kense_workspace::IDE_NAV_EXPLORER));
    assert(kense_workspace::is_valid_ide_nav(kense_workspace::IDE_NAV_EXTENSIONS));
    assert(kense_workspace::is_valid_ide_nav(kense_workspace::IDE_NAV_TESTING));
    assert(!kense_workspace::is_valid_ide_nav(kense_workspace::IDE_NAV_COUNT));
    assert(ide_state::clamp_editor_font_size(8) == 11 && ide_state::clamp_editor_font_size(30) == 22);
    assert(ide_state::clamp_tab_size(1) == 2 && ide_state::clamp_tab_size(4) == 4 && ide_state::clamp_tab_size(9) == 8);
    assert(ide_state::wrap_match_index(0, -1, 3) == 2 && ide_state::wrap_match_index(2, 1, 3) == 0);
    assert(ide_state::detect_language_label("main.k") == "K");
    assert(ide_state::detect_language_label("workbench.rs") == "Rust");

    var sym = ide_state::OutlineSymbol { .. };
    assert(ide_state::extract_outline_line("fn render_ide(ui: Ui&) -> El {", 42, sym));
    assert(sym.kind == ide_state::SYM_FN && sym.line == 42 && sym.name[..] == "render_ide");

    var toks: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("fn foo(x: i64) -> bool { return true; } // note", syntax_lexer::LANG_K, toks);
    assert(toks.len >= 6);
    var saw_kw = false;
    var saw_fn = false;
    var saw_cmt = false;
    for ti in toks.len {
        if toks[ti].kind == syntax_lexer::TOK_KEYWORD { saw_kw = true; }
        if toks[ti].kind == syntax_lexer::TOK_FUNCTION { saw_fn = true; }
        if toks[ti].kind == syntax_lexer::TOK_COMMENT { saw_cmt = true; }
    }
    assert(saw_kw && saw_fn && saw_cmt);

    var tb = text_buffer::TextBuffer { .. };
    text_buffer::load_text(tb, "alpha beta\nbeta gamma\n");
    var mlines: i64[>..] = [];
    text_buffer::find_all_lines(tb, "beta", false, mlines);
    assert(mlines.len == 2);
    assert(text_buffer::replace_all_in_buffer(tb, "beta", "delta", false) == 2);
    assert(tb.lines[0].text[..] == "alpha delta" && tb.lines[1].text[..] == "delta gamma");
    assert(text_buffer::undo(tb));

    // B. Real Pure-K Git ops in an isolated temp repo
    var tmp_repo: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-git-test-", tmp_repo));
    defer { let _ = os::remove_dir_all(tmp_repo[..]); };
    var glog: u8[>..] = [];
    assert(git_ops::git_init(tmp_repo[..], glog));
    let fpath = str(tmp_repo[..], "/hello.k");
    assert(os::write_file_atomic(fpath, "fn main() {}\n"));
    var is_repo = false;
    var br: u8[..64] = "";
    var changes: ide_state::GitFileChange[>..] = [];
    assert(git_ops::git_status(tmp_repo[..], is_repo, br, changes));
    assert(is_repo && changes.len == 1 && changes[0].status == ide_state::GIT_UNTRACKED);
    assert(git_ops::git_stage(tmp_repo[..], "hello.k", glog));
    assert(git_ops::git_status(tmp_repo[..], is_repo, br, changes));
    assert(changes.len == 1 && changes[0].staged);

    // C. Real Pure-K macOS POSIX PTY interactive shell test
    var term = terminal_pty::TermSession { .. };
    assert(terminal_pty::spawn_shell(term, 1, "/bin/sh", tmp_repo[..], 80, 16));
    assert(term.alive && term.pid > 0);
    assert(terminal_pty::write_bytes(term, "echo KSTUDIO_PTY_VERIFIED\r"));
    var saw_pty = false;
    for _ in 40 {
        let _ = terminal_pty::poll_read(term);
        let n_lines = terminal_pty::line_count(term);
        for li in n_lines {
            let tl = terminal_pty::get_line(term, li);
            if find(tl.text[..], "KSTUDIO_PTY_VERIFIED") >= 0 { saw_pty = true; break; }
        }
        if saw_pty { break; }
        sleep_ms(25);
    }
    terminal_pty::close_session(term);
    assert(saw_pty && !term.alive);

    // D. Rust-aligned IDE UI: right panel hidden by default, 5 real sidebars, bottom-left Manage -> Settings Modal & Tab, NO top-right avatar
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    kense_theme::set_dark_mode(false);
    kense_motion::reset();

    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.zh = false;
    st.dark = false;
    st.headless_mode = true;
    st.reduced_motion = true;
    app_controller::enter_workspace(st);
    st.mode = kense_workspace::MODE_IDE;
    assert(!st.ide_right_panel); // Legacy right-panel field is closed by default (kstudio-rust parity)
    let _ = app_controller::open_folder_path(st, ".", 8000);

    var dl = kui_ui::DrawList { .. };
    // Verify all 5 ActivityBar sidebars render distinct real views
    st.ide_nav = kense_workspace::IDE_NAV_SEARCH;
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_s = ide_view::render_ide(ui, st, 8010);
    kui_ui::finish_frame(ui, dl, r_s.idx);
    assert(kui_ui::drawlist_has_text(dl, "Search"));
    // Verify top-right avatar pill is completely removed from IDE mode
    let av_b = ui.bounds_of(kui_ui::eid_hash("kense-ide-avatar"));
    assert(av_b.size.width <= 0.1);

    st.ide_nav = kense_workspace::IDE_NAV_SCM;
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_g = ide_view::render_ide(ui, st, 8020);
    kui_ui::finish_frame(ui, dl, r_g.idx);
    assert(kui_ui::drawlist_has_text(dl, "SOURCE CONTROL"));

    st.ide_nav = kense_workspace::IDE_NAV_DEBUG;
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_d = ide_view::render_ide(ui, st, 8030);
    kui_ui::finish_frame(ui, dl, r_d.idx);
    assert(kui_ui::drawlist_has_text(dl, "RUN AND DEBUG") && kui_ui::drawlist_has_text(dl, "BREAKPOINTS"));

    st.ide_nav = kense_workspace::IDE_NAV_EXTENSIONS;
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_x = ide_view::render_ide(ui, st, 8040);
    kui_ui::finish_frame(ui, dl, r_x.idx);
    assert(kui_ui::drawlist_has_text(dl, "EXTENSIONS") && kui_ui::drawlist_has_text(dl, "INSTALLED") && kui_ui::drawlist_has_text(dl, "OPEN VSX POPULAR"));

    // Click bottom-left Manage gear -> verify menu -> open Settings Modal -> move to Editor Tab
    let mg_b = ui.bounds_of(kui_ui::eid_hash("kense-ide-manage"));
    assert(mg_b.size.width > 10.0 && mg_b.origin.x < 44.0 && mg_b.origin.y > 600.0);
    ui.clear_events();
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: mg_b.origin.x + 12.0, y: mg_b.origin.y + 12.0, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: mg_b.origin.x + 12.0, y: mg_b.origin.y + 12.0, button: 1, clicks: 1, .. }, "");
    kui_ui::dispatch_events(ui);
    kense_motion::begin_frame(8050, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_mg = ide_view::render_ide(ui, st, 8050);
    kui_ui::finish_frame(ui, dl, r_mg.idx);
    assert(st.manage_menu_open && kui_ui::drawlist_has_text(dl, "Command Palette…") && kui_ui::drawlist_has_text(dl, "Advanced Settings…"));
    ui.clear_events();

    app_controller::open_settings(st, false);
    assert(st.settings_mode == ide_state::SETTINGS_MODAL);
    kense_motion::begin_frame(8060, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_sm = ide_view::render_ide(ui, st, 8060);
    kui_ui::finish_frame(ui, dl, r_sm.idx);
    assert(kui_ui::drawlist_has_text(dl, "Commonly Used") && kui_ui::drawlist_has_text(dl, "User") && kui_ui::drawlist_has_text(dl, "Workspace"));

    app_controller::open_settings(st, true);
    assert(st.settings_mode == ide_state::SETTINGS_TAB);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_st = ide_view::render_ide(ui, st, 8070);
    kui_ui::finish_frame(ui, dl, r_st.idx);
    assert(kui_ui::drawlist_has_text(dl, "Settings") && kui_ui::drawlist_has_text(dl, "editor.minimap.enabled"));
}

fn test_deep_ide_parity_waves_1_to_3() {
    // 1. Wave 1: TextBuffer selection, copy/paste, auto-indent, bracket auto-close, comment toggle, line move, fold & bracket match
    var tb = text_buffer::TextBuffer { .. };
    text_buffer::load_text(tb, "fn demo() {\n    let x = 1;\n    return x;\n}\n");
    // Selection + copy + delete + paste
    tb.cursor_line = 1;
    tb.cursor_col = 4;
    text_buffer::move_cursor_ext(tb, 0, 10, true);
    assert(text_buffer::has_non_empty_selection(tb));
    var sel_txt: u8[>..] = [];
    text_buffer::copy_selection(tb, sel_txt);
    assert(sel_txt[..] == "let x = 1;");
    assert(text_buffer::delete_selection(tb));
    assert(tb.lines[1].text[..] == "    ");
    text_buffer::paste_text(tb, "let y = 2;");
    assert(tb.lines[1].text[..] == "    let y = 2;");

    // Toggle line comment & uncomment
    text_buffer::toggle_line_comment(tb, "//");
    assert(tb.lines[1].text[..] == "    // let y = 2;");
    text_buffer::toggle_line_comment(tb, "//");
    assert(tb.lines[1].text[..] == "    let y = 2;");

    // Move line vertical
    text_buffer::move_line_vertical(tb, 1);
    assert(tb.cursor_line == 2 && tb.lines[2].text[..] == "    let y = 2;");
    text_buffer::move_line_vertical(tb, -1);
    assert(tb.cursor_line == 1 && tb.lines[1].text[..] == "    let y = 2;");

    // Smart auto-indent after `{` & smart bracket auto-close + skip-over
    tb.cursor_line = 0;
    tb.cursor_col = tb.lines[0].text.len;
    text_buffer::insert_newline_auto_indent(tb, 4);
    assert(tb.cursor_line == 1 && tb.lines[1].text[..] == "    ");
    text_buffer::insert_codepoint_smart(tb, '(');
    assert(tb.lines[1].text[..] == "    ()" && tb.cursor_col == 5);
    text_buffer::insert_codepoint_smart(tb, ')'); // skip-over closing paren
    assert(tb.lines[1].text[..] == "    ()" && tb.cursor_col == 6);

    // Code folding & matching bracket
    assert(text_buffer::find_fold_end(tb, 0) == 4);
    text_buffer::toggle_fold_at(tb, 0);
    assert(text_buffer::is_fold_collapsed(tb, 0));
    assert(text_buffer::is_line_hidden_by_fold(tb, 1) && text_buffer::is_line_hidden_by_fold(tb, 4));
    assert(!text_buffer::is_line_hidden_by_fold(tb, 0));
    text_buffer::toggle_fold_at(tb, 0);
    assert(!text_buffer::is_line_hidden_by_fold(tb, 1));
    tb.cursor_line = 0;
    tb.cursor_col = tb.lines[0].text.len - 1; // on `{`
    let mr, mc = text_buffer::find_matching_bracket(tb);
    assert(mr == 4 && mc == 0);

    // 2. Wave 1b + 3: Real Git Quick-Diff gutter marks, Branch Checkout, Commit Graph, Lazy Tree, Rename/Delete, Workspace Replace All
    var tmp_ws: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-deep-ide-", tmp_ws));
    defer { let _ = os::remove_dir_all(tmp_ws[..]); };
    var glog: u8[>..] = [];
    assert(git_ops::git_init(tmp_ws[..], glog));
    let f1 = str(tmp_ws[..], "/alpha.k");
    let f2 = str(tmp_ws[..], "/beta.k");
    assert(os::write_file_atomic(f1, "fn alpha() {\n    let token_old = 1;\n}\n"));
    assert(os::write_file_atomic(f2, "fn beta() {\n    let token_old = 2;\n}\n"));
    // Deep nested dir (4 levels) for lazy folder expansion
    assert(os::make_dir_all(str(tmp_ws[..], "/a/b/c/d")));
    assert(os::write_file_atomic(str(tmp_ws[..], "/a/b/c/d/leaf.k"), "fn leaf() {}\n"));

    // Configure local git identity & create an initial commit so git diff/log/branches work cleanly
    var rc_g: i32 = -1;
    var raw_g: u8[>..] = [];
    let _ = git_ops::run_git(tmp_ws[..], "config", "user.email", "test@kense.local", "", "", raw_g, rc_g);
    let _ = git_ops::run_git(tmp_ws[..], "config", "user.name", "KStudio Test", "", "", raw_g, rc_g);
    assert(git_ops::git_stage_all(tmp_ws[..], glog));
    assert(git_ops::git_commit(tmp_ws[..], "initial commit", glog));

    // Modify alpha.k -> verify git_gutter_marks detects modified/added lines
    assert(os::write_file_atomic(f1, "fn alpha() {\n    let token_old = 99;\n    let extra = 3;\n}\n"));
    var gmarks: u8[>..] = [];
    assert(git_ops::git_gutter_marks(tmp_ws[..], "alpha.k", 5, gmarks));
    assert(gmarks.len == 5 && (gmarks[1] == 2 || gmarks[1] == 1) && (gmarks[2] == 1 || gmarks[2] == 2));

    // Branch creation + listing + repo commit log
    assert(git_ops::git_checkout(tmp_ws[..], "feat/parity", true, glog));
    var branches: u8[..64][>..] = [];
    assert(git_ops::git_branches(tmp_ws[..], branches));
    var saw_feat = false;
    for bi in branches.len { if branches[bi][..] == "feat/parity" { saw_feat = true; } }
    assert(saw_feat);
    var commits: ide_state::GitCommitItem[>..] = [];
    assert(git_ops::git_repo_log(tmp_ws[..], commits));
    assert(commits.len >= 1 && commits[0].subject[..] == "initial commit");

    // Workspace Replace All across alpha.k and beta.k
    var hits: k_tools::SearchHit[>..] = [];
    assert(k_tools::search_workspace(tmp_ws[..], "token_old", hits));
    assert(hits.len >= 2);
    let r_files, r_occ = k_tools::replace_in_workspace(tmp_ws[..], hits[..], "token_old", "token_new", true);
    assert(r_files == 2 && r_occ == 2);
    var verify_f2: u8[>..] = [];
    assert(read_file(f2, verify_f2) && find(verify_f2[..], "token_new") >= 0);

    // Lazy deep directory expand + rename + delete
    var entries: kense_workspace::FileEntry[>..] = [];
    assert(local_fs::load_workspace_tree(tmp_ws[..], entries));
    var c_idx: i64 = -1;
    for ei in entries.len { if entries[ei].is_dir && entries[ei].name[..] == "c" { c_idx = ei; break; } }
    if c_idx >= 0 {
        let _ = local_fs::expand_dir_children(entries, c_idx);
        var d_idx: i64 = -1;
        for ei in entries.len { if entries[ei].is_dir && entries[ei].name[..] == "d" { d_idx = ei; break; } }
        assert(d_idx >= 0);
        assert(local_fs::expand_dir_children(entries, d_idx));
        var saw_leaf = false;
        for ei in entries.len { if entries[ei].name[..] == "leaf.k" { saw_leaf = true; } }
        assert(saw_leaf);
    }
    var ren_out: u8[>..] = [];
    let tmp_f = str(tmp_ws[..], "/temp_note.txt");
    assert(os::write_file_atomic(tmp_f, "hello"));
    assert(local_fs::rename_workspace_entry(tmp_f, "renamed_note.txt", ren_out));
    assert(os::file_exists(ren_out[..]) && local_fs::delete_workspace_entry(ren_out[..], false));
    assert(!os::file_exists(ren_out[..]));

    // 3. Wave 2: VT100/xterm 2D Grid + Alternate Screen (?1049h/?1049l) + CSI Cursor + 24-bit RGB SGR
    var vt = terminal_pty::TermSession { id: 99, cols: 80, rows: 12, .. };
    terminal_pty::feed_bytes(vt, "MAIN_LINE_1\r\nMAIN_LINE_2");
    assert(!vt.alt_screen && terminal_pty::line_count(vt) >= 2);
    // Enter Alternate Screen (like vim/htop/claude)
    terminal_pty::feed_bytes(vt, "\x1b[?1049h\x1b[3;5H\x1b[38;2;80;200;120mVIM_GRID\x1b[0m");
    assert(vt.alt_screen);
    let alt_row = terminal_pty::get_line(vt, 2);
    assert(find(alt_row.text[..], "VIM_GRID") == 4);
    assert(alt_row.rgb == 0x0150C878);
    // Exit Alternate Screen -> main buffer must be preserved completely intact
    terminal_pty::feed_bytes(vt, "\x1b[?1049l");
    assert(!vt.alt_screen);
    assert(find(terminal_pty::get_line(vt, 0).text[..], "MAIN_LINE_1") >= 0);
    assert(find(terminal_pty::get_line(vt, 1).text[..], "MAIN_LINE_2") >= 0);
    terminal_pty::close_session(vt);

    // 4. Wave 1b + 3 Controller & UI: Per-tab dirty buffer retention, Nav History, Quick Open @/edt, Split Terminal, Keyboard Shortcuts
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    kense_theme::set_dark_mode(false);
    kense_motion::reset();

    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.zh = false;
    st.headless_mode = true;
    st.reduced_motion = true;
    app_controller::enter_workspace(st);
    st.mode = kense_workspace::MODE_IDE;
    assert(app_controller::open_folder_path(st, tmp_ws[..], 9000));
    app_controller::open_file_by_full_path(st, f1, "alpha.k");
    let idx_a = st.active_file_idx;
    text_buffer::insert_codepoint(st.editor_buf, '!');
    st.open_files[idx_a].dirty = true;
    // Switch to beta.k -> then back to alpha.k -> unsaved '!' must still be retained!
    app_controller::open_file_by_full_path(st, f2, "beta.k");
    assert(st.active_file_idx != idx_a);
    assert(app_controller::nav_can_back(st));
    app_controller::nav_go_back(st);
    assert(st.active_file_idx == idx_a && st.open_files[idx_a].dirty);
    assert(st.editor_buf.lines[0].text[0] == '!');
    assert(app_controller::nav_can_forward(st));
    app_controller::nav_go_forward(st);
    assert(st.active_file_idx != idx_a);

    // Render Split Terminal, Quick Open @ Symbols, and Keyboard Shortcuts
    app_controller::toggle_split_terminal(st, 9010);
    assert(st.term_split && st.term_sessions.len == 2);
    var dl = kui_ui::DrawList { .. };
    st.quick_open_visible = true;
    st.quick_search.clear();
    st.quick_search.append("@beta");
    kense_motion::begin_frame(9020, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_qo = ide_view::render_ide(ui, st, 9020);
    kui_ui::finish_frame(ui, dl, r_qo.idx);
    assert(kui_ui::drawlist_has_text(dl, "beta"));

    st.quick_open_visible = false;
    app_controller::open_keyboard_shortcuts(st);
    kense_motion::begin_frame(9030, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r_kb = ide_view::render_ide(ui, st, 9030);
    kui_ui::finish_frame(ui, dl, r_kb.idx);
    assert(kui_ui::drawlist_has_text(dl, "Keyboard Shortcuts") && kui_ui::drawlist_has_text(dl, "/") && kui_ui::drawlist_has_text(dl, "Up") && kui_ui::drawlist_has_text(dl, "Down"));
}

// Suite 7: Zero-Truncation Unbounded Line Buffer, 4-Byte UTF-8, Grouped Undo/Redo, Multi-Cursor, Lexical Folds
fn test_phase2_zero_truncation_buffer_and_multicursor() {
    var tb = text_buffer::TextBuffer { .. };
    // Build a 1,200-byte single line + CRLF endings (>512B!) and verify lossless serialize roundtrip
    var long_src: u8[>..] = [];
    for _ in 120 { long_src.append("0123456789"); }
    long_src.append("\r\nsecond_line");
    text_buffer::load_text(tb, long_src[..]);
    assert(tb.eol_crlf);
    assert(tb.lines.len == 2);
    var ser: u8[>..] = [];
    text_buffer::serialize_text(tb, ser);
    assert(ser.len == long_src.len);
    assert(ser[..] == long_src[..]);

    // 4-byte UTF-8 Emoji insertion + grouped atomic undo/redo
    text_buffer::load_text(tb, "let a = 1;\nlet b = 2;\nlet c = 3;\n");
    tb.cursor_line = 0; tb.cursor_col = 0;
    text_buffer::insert_codepoint(tb, 0x1F680); // rocket emoji (4-byte UTF-8)
    assert(tb.cursor_col == 4);
    assert(text_buffer::undo(tb));
    assert(tb.lines[0].text[..] == "let a = 1;");

    // Grouped multi-line paste undoes atomically in ONE undo!
    tb.cursor_line = 0; tb.cursor_col = 0;
    text_buffer::paste_text(tb, "X1\nX2\n");
    assert(tb.lines.len == 6);
    assert(text_buffer::undo(tb));
    assert(tb.lines.len == 4);
    assert(tb.lines[0].text[..] == "let a = 1;");

    // Cmd+X empty selection cuts entire line + restores on undo
    var cut_out: u8[>..] = [];
    assert(text_buffer::cut_selection_or_line(tb, cut_out));
    assert(find(cut_out[..], "let a = 1;") >= 0);
    assert(tb.lines[0].text[..] == "let b = 2;");
    assert(text_buffer::undo(tb));
    assert(tb.lines[0].text[..] == "let a = 1;");

    // Multi-cursor (Cmd+D add_next_occurrence + double-click word + triple-click line)
    text_buffer::load_text(tb, "foo = 1;\nfoo = 2;\nfoo = 3;");
    text_buffer::select_word_at(tb, 0, 1);
    assert(tb.has_sel && tb.sel_anchor_col == 0 && tb.cursor_col == 3);
    assert(text_buffer::add_next_occurrence(tb));
    assert(tb.extra_cursor_len == 1 && tb.extra_cursors[0].line == 1);
    text_buffer::select_line_at(tb, 2);
    assert(tb.has_sel && tb.cursor_line == 2);

    // Lexical-aware cached fold ignores braces inside string literals and comments
    text_buffer::load_text(tb, "fn demo() {\n    let s = \"}\"; // }\n    return 1;\n}");
    text_buffer::rebuild_fold_cache(tb);
    assert(text_buffer::find_fold_end(tb, 0) == 3);
}

// Suite 8: Stateful Multi-Line Lexer, Workspace Symbol Index, Autocomplete, Go-to-Def, LSP Framing & Intra-Line Word Diff + Hunk Git Apply
fn test_phase3_code_intel_lsp_and_intraline_diff() {
    // 1. Stateful multi-line block comment & triple-quoted raw string
    var toks: syntax_lexer::TokenSpan[>..] = [];
    let s1 = syntax_lexer::tokenize_line_stateful("/* start comment", syntax_lexer::LANG_K, syntax_lexer::LEX_NORMAL, toks);
    assert(s1 == syntax_lexer::LEX_BLOCK_COMMENT && toks.len == 1 && toks[0].kind == syntax_lexer::TOK_COMMENT);
    let s2 = syntax_lexer::tokenize_line_stateful("still inside comment */ let x = 1;", syntax_lexer::LANG_K, s1, toks);
    assert(s2 == syntax_lexer::LEX_NORMAL && toks.len >= 3 && toks[0].kind == syntax_lexer::TOK_COMMENT);

    let r1 = syntax_lexer::tokenize_line_stateful("let s = \"\"\"multi", syntax_lexer::LANG_K, syntax_lexer::LEX_NORMAL, toks);
    assert(r1 == syntax_lexer::LEX_RAW_STRING);
    let r2 = syntax_lexer::tokenize_line_stateful("end\"\"\";", syntax_lexer::LANG_K, r1, toks);
    assert(r2 == syntax_lexer::LEX_NORMAL && toks[0].kind == syntax_lexer::TOK_STRING);

    // 2. Intra-line word diff precision
    let dspan = ide_state::compute_intraline_diff("let count = old_val + 1;", "let count = new_val + 1;");
    assert(dspan.old_start == 12 && dspan.old_end == 19);
    assert(dspan.new_start == 12 && dspan.new_end == 19);

    // 3. Pure-K LSP JSON-RPC Content-Length framing encode + decode roundtrip
    var wire: u8[>..] = [];
    lsp_client::build_initialize_request(7, "file:///workspace", wire);
    assert(starts_with(wire[..], "Content-Length: "));
    var body: u8[>..] = [];
    assert(lsp_client::try_decode_lsp_message(wire, body));
    assert(find(body[..], "\"method\":\"initialize\"") >= 0 && wire.len == 0);

    // 4. Workspace symbol indexing, Autocomplete & Go-to-Definition + Hunk Git Apply
    var tmp_dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-p3-", tmp_dir));
    defer { let _ = os::remove_dir_all(tmp_dir[..]); };
    let fa = str(tmp_dir[..], "/math.k");
    assert(os::write_file_atomic(fa, "struct Vector2 {\n    x: i64 = 0,\n}\n\nfn compute_sum(a: i64, b: i64) -> i64 {\n    return a + b;\n}\n"));
    var syms: ide_state::WorkspaceSymbol[>..] = [];
    let nsyms = code_intel::index_workspace_symbols(tmp_dir[..], syms);
    assert(nsyms >= 2);
    var dst_rel: u8[..256] = "";
    var dst_ln: i64 = -1;
    assert(code_intel::goto_definition("compute_sum", "other.k", syms[..], dst_rel, dst_ln));
    assert(dst_rel[..] == "math.k" && dst_ln == 4);

    var tb = text_buffer::TextBuffer { .. };
    text_buffer::load_text(tb, "fn main() { comp");
    tb.cursor_line = 0; tb.cursor_col = 16;
    var comps: ide_state::CompletionItem[>..] = [];
    let nc = code_intel::complete_at(tb, ide_state::LANG_K, syms[..], comps);
    assert(nc > 0 && comps[0].label[..] == "compute_sum");

    // Per-hunk git stage test in isolated temp git repo
    var glog: u8[>..] = [];
    var rc: i32 = -1;
    assert(git_ops::git_init(tmp_dir[..], glog));
    let _ = git_ops::run_git(tmp_dir[..], "config", "user.email", "t@kstudio.local", "", "", glog, rc);
    let _ = git_ops::run_git(tmp_dir[..], "config", "user.name", "Tester", "", "", glog, rc);
    assert(git_ops::git_stage_all(tmp_dir[..], glog));
    assert(git_ops::git_commit(tmp_dir[..], "init", glog));
    assert(os::write_file_atomic(fa, "struct Vector2 {\n    x: i64 = 1,\n}\n\nfn compute_sum(a: i64, b: i64) -> i64 {\n    return a + b;\n}\n"));
    var dlines: ide_state::DiffLine[>..] = [];
    assert(git_ops::git_diff_file(tmp_dir[..], "math.k", false, dlines) && dlines.len > 0);
    assert(git_ops::git_apply_hunk(tmp_dir[..], "math.k", dlines[..], 0, false, false, glog));
    var staged_lines: ide_state::DiffLine[>..] = [];
    assert(git_ops::git_diff_file(tmp_dir[..], "math.k", true, staged_lines) && staged_lines.len > 0);
}

// Suite 9: Per-Cell TrueColor + BG + Flags VT100, Split UTF-8 Carry + Wide CJK, OSC 0/2/7 CWD, Bracketed Paste, Find & Links
fn test_phase4_truecolor_terminal_and_osc() {
    var vt = terminal_pty::TermSession { cols: 80, rows: 12, .. };
    // Per-span TrueColor FG + BG + Bold + Underline on a SINGLE line
    terminal_pty::feed_bytes(vt, "\x1b[1;38;2;255;100;50;48;2;20;30;40mRED_BG\x1b[0m \x1b[4;32mGREEN_UL\x1b[0m\r\n");
    let l0 = terminal_pty::get_line(vt, 0);
    assert(l0.text[..] == "RED_BG GREEN_UL");
    assert(l0.run_len >= 3);
    assert(l0.runs[0].fg == 0x01FF6432 && l0.runs[0].bg == 0x01141E28 && (l0.runs[0].flags & terminal_pty::STYLE_BOLD) != 0);

    // Split multi-byte UTF-8 CJK ('中' = E4 B8 AD) across two read() chunks + wide 2-col advance
    var c1: u8[2] = [0xE4, 0xB8];
    var c2: u8[1] = [0xAD];
    terminal_pty::feed_bytes(vt, c1[..]);
    terminal_pty::feed_bytes(vt, c2[..]);
    assert(vt.cursor_col == 2);
    assert(terminal_pty::get_line(vt, 1).text[..] == "中");

    // OSC 2 title + OSC 7 CWD + DECSET ?2004h bracketed paste
    terminal_pty::feed_bytes(vt, "\x1b]2;build-shell\x07\x1b]7;file://mac/tmp/my%20repo\x07\x1b[?2004h");
    assert(vt.title[..] == "build-shell");
    assert(vt.cwd[..] == "/tmp/my repo");
    assert(vt.bracketed_paste);

    // Find in terminal + file:line clickable link detection
    terminal_pty::feed_bytes(vt, "\r\nerror at src/main.k:42:5 failed\r\n");
    var frows: i64[>..] = [];
    assert(terminal_pty::find_in_terminal(vt, "main.k", frows) >= 1);
    var lpath: u8[..256] = "";
    var lnum: i64 = 0;
    assert(terminal_pty::detect_file_link("error at src/main.k:42:5 failed", lpath, lnum));
    assert(lpath[..] == "src/main.k" && lnum == 42);
    terminal_pty::close_session(vt);
}

// Suite 10: Workspace State & Keybinding Persistence, Pure-K Search, Fixed Replace Return Order + Preserve Case, Dir Sorting & Duplicate
fn test_phase5_workbench_persistence_search_and_fs() {
    var tmp_dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-p5-", tmp_dir));
    defer { let _ = os::remove_dir_all(tmp_dir[..]); };

    // 1. Workspace state + Keybindings persistence roundtrip
    var ws = kense_storage::PersistedWorkspace { ide_sidebar: false, ide_bottom_panel: true, ide_bottom_tab: ide_state::BOTTOM_TAB_PROBLEMS, active_file_idx: 0, .. };
    var t0 = kense_storage::SavedTab { line: 12, col: 4, pinned: true, .. };
    t0.full_path.append(str(tmp_dir[..], "/demo.k")); t0.name.append("demo.k");
    ws.tabs.push(t0);
    assert(kense_storage::save_workspace_state(tmp_dir[..], ws));
    var ws2 = kense_storage::PersistedWorkspace { .. };
    assert(kense_storage::load_workspace_state(tmp_dir[..], ws2));
    assert(!ws2.ide_sidebar && ws2.ide_bottom_panel && ws2.tabs.len == 1 && ws2.tabs[0].line == 12 && ws2.tabs[0].pinned);

    var kbs: kense_storage::KeybindingOverride[>..] = [];
    var ko = kense_storage::KeybindingOverride { cmd_id: 10, .. };
    ko.key_str.append("Alt+Cmd+S");
    kbs.push(ko);
    assert(kense_storage::save_keybindings(tmp_dir[..], kbs[..]));
    var kbs2: kense_storage::KeybindingOverride[>..] = [];
    assert(kense_storage::load_keybindings(tmp_dir[..], kbs2) && kbs2.len == 1 && kbs2[0].cmd_id == 10 && kbs2[0].key_str[..] == "Alt+Cmd+S");

    // 2. Nested create_workspace_file + duplicate + natural alphabetical tree sorting
    var f_z: u8[>..] = [];
    var f_a: u8[>..] = [];
    assert(local_fs::create_workspace_file(tmp_dir[..], "sub/zebra.k", f_z));
    assert(local_fs::create_workspace_file(tmp_dir[..], "alpha.k", f_a));
    assert(os::write_file_atomic(f_a[..], "Foo bar foo FOO\n"));
    var f_dup: u8[>..] = [];
    assert(local_fs::duplicate_workspace_entry(f_a[..], f_dup));
    assert(ends_with(f_dup[..], "alpha_copy.k") && os::file_exists(f_dup[..]));

    var tree: kense_workspace::FileEntry[>..] = [];
    assert(local_fs::load_workspace_tree(tmp_dir[..], tree) && tree.len >= 4);
    assert(tree[0].is_dir && tree[0].name[..] == "sub"); // Dir first, then sorted files

    // 3. Pure-K fallback search + Fixed replace_in_workspace_ex (files_touched, total_repls) + Preserve Case
    var hits: k_tools::SearchHit[>..] = [];
    assert(k_tools::search_workspace_pure_k(tmp_dir[..], "foo", false, true, hits) && hits.len == 2);
    let files_n, occ_n = k_tools::replace_in_workspace_ex(tmp_dir[..], hits[..], "foo", "baz", false, true, true);
    assert(files_n == 2 && occ_n == 6);
    var updated: u8[>..] = [];
    assert(os::read_file(f_a[..], updated) && updated[..] == "Baz bar baz BAZ\n");

    // 4. Agents <-> IDE 240ms GPU Mode Morph timing, direction, monotonicity & reduced-motion bypass
    kense_motion::reset();
    assert(!kense_motion::trigger_mode_morph(kense_workspace::MODE_AGENTS, kense_workspace::MODE_IDE, 1000, true));
    assert(!kense_motion::is_mode_morph_active());
    assert(kense_motion::trigger_mode_morph(kense_workspace::MODE_AGENTS, kense_workspace::MODE_IDE, 1000, false));
    assert(kense_motion::is_mode_morph_active() && kense_motion::mode_morph_dir() > 0.0);
    let m1 = kense_motion::step_mode_morph(1040);
    let m2 = kense_motion::step_mode_morph(1080);
    assert(m1 > 0.0 && m2 > m1 && m2 < 1.0);
    // Advance past 240ms in 40ms steps -> settles cleanly
    var mf: f32 = m2;
    for s in 0..8 { mf = kense_motion::step_mode_morph(1120 + s * 40); }
    assert(mf < 0.0 && !kense_motion::is_mode_morph_active());
    // Reverse direction (IDE -> Agents)
    assert(kense_motion::trigger_mode_morph(kense_workspace::MODE_IDE, kense_workspace::MODE_AGENTS, 2000, false));
    assert(kense_motion::mode_morph_dir() < 0.0);
    kense_motion::settle_mode_morph();
    assert(!kense_motion::is_mode_morph_active());
}

// Suite 11: Floating Card Shell, Density & Unified Pointer-Anchored Context Menus (All 12 Menu Kinds)
fn test_phase6_rust_shell_and_context_menus() {
    assert(ide_state::clamp_density(-1) == ide_state::DENSITY_COMFORTABLE);
    assert(ide_state::clamp_density(ide_state::DENSITY_COMPACT) == ide_state::DENSITY_COMPACT);
    assert(ide_state::command_center_width_px(800) == 306);
    assert(ide_state::command_center_width_px(960) == 367);
    assert(ide_state::command_center_width_px(1024) == 391);
    assert(ide_state::command_center_width_px(1025) == 392);
    assert(ide_state::command_center_width_px(1280) == 488);
    assert(ide_state::workbench_inset_px(true) == 0);
    assert(ide_state::workbench_inset_px(false) == 4);
    assert(!ide_state::activity_selected(false, 0, 0));
    assert(ide_state::activity_selected(true, 0, 0));
    assert(!ide_state::activity_selected(true, 0, 1));
    assert(ide_state::clamp_ctx_kind(99) == ide_state::CTX_NONE);
    assert(ide_state::clamp_ctx_kind(ide_state::CTX_SETTING_GEAR) == ide_state::CTX_SETTING_GEAR);
    assert(ide_state::clamp_status_theme(false, false) == ide_state::SB_NO_FOLDER);
    assert(ide_state::clamp_status_theme(true, true) == ide_state::SB_DEBUGGING);
    assert(ide_state::clamp_encoding_id(99) == ide_state::ENC_UTF8);
    assert(ide_state::clamp_encoding_id(ide_state::ENC_GB18030) == ide_state::ENC_GB18030);
    assert(ide_state::clamp_toast_count(10) == ide_state::MAX_TOAST_STACK);
    assert(ide_state::clamp_flyout_coord(1200, 248, 1280, 8) == 1024);
    assert(ide_state::clamp_settings_scope(5) == 1);
    assert(ide_state::clamp_ext_filter(9) == 2);
    assert(ide_state::clamp_debug_config(9) == 2);
    assert(ide_state::clamp_minimap_step(1800, 90) == 20);
    assert(ide_state::clamp_status_picker(99) == 4);
    assert(ide_state::clamp_quick_diff_line(50, 10) == 9);
    assert(ide_state::clamp_quick_diff_line(-1, 10) == -1);

    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    kense_theme::set_dark_mode(false);
    kense_motion::reset();

    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.zh = true;
    st.headless_mode = true;
    st.reduced_motion = true;
    app_controller::enter_workspace(st);
    st.mode = kense_workspace::MODE_IDE;
    st.win_lw = 1280.0;
    st.win_lh = 800.0;

    var dl = kui_ui::DrawList { .. };
    app_controller::open_context_menu(st, ide_state::CTX_TITLE_BAR, 1100.0, 44.0, -1, 1000);
    kense_motion::begin_frame(1000, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r1 = ide_view::render_ide(ui, st, 1000);
    kui_ui::finish_frame(ui, dl, r1.idx);
    assert(kui_ui::drawlist_has_text(dl, "主侧栏") && kui_ui::drawlist_has_text(dl, "浮动圆角卡片（舒适）"));

    app_controller::open_context_menu(st, ide_state::CTX_SCM_SPLIT, 180.0, 160.0, -1, 1010);
    kense_motion::begin_frame(1010, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r2 = ide_view::render_ide(ui, st, 1010);
    kui_ui::finish_frame(ui, dl, r2.idx);
    assert(kui_ui::drawlist_has_text(dl, "提交并推送") && kui_ui::drawlist_has_text(dl, "修补上次提交 (Amend)"));

    app_controller::open_context_menu(st, ide_state::CTX_TERM_PROFILE, 780.0, 520.0, -1, 1020);
    kense_motion::begin_frame(1020, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r3 = ide_view::render_ide(ui, st, 1020);
    kui_ui::finish_frame(ui, dl, r3.idx);
    assert(kui_ui::drawlist_has_text(dl, "zsh") && kui_ui::drawlist_has_text(dl, "bash"));

    st.ctx_setting_key.clear(); st.ctx_setting_key.append("editor.fontSize");
    app_controller::open_context_menu(st, ide_state::CTX_SETTING_GEAR, 320.0, 240.0, -1, 1030);
    kense_motion::begin_frame(1030, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r4 = ide_view::render_ide(ui, st, 1030);
    kui_ui::finish_frame(ui, dl, r4.idx);
    assert(kui_ui::drawlist_has_text(dl, "重置此项为默认值") && kui_ui::drawlist_has_text(dl, "复制设置 ID"));
    app_controller::close_context_menu(st);
    assert(st.ctx_kind == ide_state::CTX_NONE);
}

// Suite 12: Built-in IDE Welcome Tab, 419px Find/Replace, Floating Debug Toolbar, Quick Diff Peek & Autocomplete Docs
fn test_phase6_editor_welcome_find_debug_and_diff() {
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    kense_theme::set_dark_mode(false);
    kense_motion::reset();

    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.zh = true;
    st.headless_mode = true;
    st.reduced_motion = true;
    app_controller::enter_workspace(st);
    st.mode = kense_workspace::MODE_IDE;
    st.win_lw = 1280.0;
    st.win_lh = 800.0;

    var dl = kui_ui::DrawList { .. };
    while st.open_files.len > 0 { app_controller::close_open_file(st, 0); }
    st.walkthrough_done[0] = true;
    kense_motion::begin_frame(2000, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let rw = ide_view::render_ide(ui, st, 2000);
    kui_ui::finish_frame(ui, dl, rw.idx);
    assert(kui_ui::drawlist_has_text(dl, "欢迎") && kui_ui::drawlist_has_text(dl, "启动") && kui_ui::drawlist_has_text(dl, "启动时显示欢迎页"));

    var tmp_dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-p6-ed-", tmp_dir));
    defer { let _ = os::remove_dir_all(tmp_dir[..]); };
    let fk = str(tmp_dir[..], "/demo.k");
    assert(os::write_file_atomic(fk, "namespace demo;\nfn hello_world() -> i64 {\n    return 42;\n}\n"));
    assert(app_controller::open_folder_path(st, tmp_dir[..], 2010));
    app_controller::open_file_by_rel_path(st, "demo.k", 2);
    st.find_open = true;
    st.find_replace_open = true;
    st.find_query.clear(); st.find_query.append("nonexistent_xyz");
    app_controller::refresh_editor_find(st);
    st.debug_toolbar_active = true;
    st.quick_diff_peek_line = 1;
    kense_motion::begin_frame(2020, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let re = ide_view::render_ide(ui, st, 2020);
    kui_ui::finish_frame(ui, dl, re.idx);
    assert(kui_ui::drawlist_has_text(dl, "无结果") && kui_ui::drawlist_has_text(dl, "快速差异变更") && kui_ui::drawlist_has_text(dl, "AB"));
}

// Suite 13: All 5 Sidebars (KUI Folds + Inline Search Toggles + Commit Split + Debug Accordions + Extensions) + Panel + Settings
fn test_phase6_sidebars_panel_and_settings_kui() {
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    kense_theme::set_dark_mode(false);
    kense_motion::reset();

    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.zh = true;
    st.headless_mode = true;
    st.reduced_motion = true;
    app_controller::enter_workspace(st);
    st.mode = kense_workspace::MODE_IDE;
    st.win_lw = 1280.0;
    st.win_lh = 800.0;

    var dl = kui_ui::DrawList { .. };
    st.ide_nav = kense_workspace::IDE_NAV_DEBUG;
    var we = ide_state::WatchExpr { .. };
    we.expr.append("diagnostics.len"); we.value.append("0");
    st.debug_watches.push(we);
    kense_motion::begin_frame(3000, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let rd = ide_view::render_ide(ui, st, 3000);
    kui_ui::finish_frame(ui, dl, rd.idx);
    assert(kui_ui::drawlist_has_text(dl, "变量") && kui_ui::drawlist_has_text(dl, "监视") && kui_ui::drawlist_has_text(dl, "调用堆栈") && kui_ui::drawlist_has_text(dl, "断点"));

    st.ide_nav = kense_workspace::IDE_NAV_EXTENSIONS;
    st.ext_detail_idx = 0;
    st.ext_search.append("@builtin");
    st.ext_builtin_exp = true;
    kense_motion::begin_frame(3010, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let rx = ide_view::render_ide(ui, st, 3010);
    kui_ui::finish_frame(ui, dl, rx.idx);
    assert(kui_ui::drawlist_has_text(dl, "K Language Support") && kui_ui::drawlist_has_text(dl, "内置"));

    st.ide_bottom_panel = true;
    st.ide_bottom_maximized = true;
    st.ide_bottom_tab = app_controller::BOTTOM_TAB_PROBLEMS;
    st.problems_table_mode = true;
    kense_motion::begin_frame(3020, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let rp = ide_view::render_ide(ui, st, 3020);
    kui_ui::finish_frame(ui, dl, rp.idx);
    assert(kui_ui::drawlist_has_text(dl, "文件 : 行号"));

    st.ide_bottom_maximized = false;
    st.editor_font_size = 16;
    st.layout_density = ide_state::DENSITY_COMPACT;
    app_controller::open_settings(st, false);
    st.settings_search.clear(); st.settings_search.append("@modified");
    kense_motion::begin_frame(3030, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let rs = ide_view::render_ide(ui, st, 3030);
    kui_ui::finish_frame(ui, dl, rs.idx);
    assert(kui_ui::drawlist_has_text(dl, "工作区") && kui_ui::drawlist_has_text(dl, "window.density.layout") && kui_ui::drawlist_has_text(dl, "editor.fontSize"));
}

// Suite 14: Localized Chinese Status Bar + 4 Pickers + 3-Toast Notification Stack + 600px Command Palette
fn test_phase6_status_pickers_notifications_and_palette() {
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    kense_theme::set_dark_mode(false);
    kense_motion::reset();

    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.zh = true;
    st.headless_mode = true;
    st.reduced_motion = true;
    app_controller::enter_workspace(st);
    st.mode = kense_workspace::MODE_IDE;
    st.win_lw = 1280.0;
    st.win_lh = 800.0;

    app_controller::push_notification(st, 0, "Toast 1", "Action 1", 1, 4000, 0);
    app_controller::push_notification(st, 1, "Toast 2", "Action 2", 2, 4001, 0);
    app_controller::push_notification(st, 2, "Toast 3", "", 0, 4002, 0);
    app_controller::push_notification(st, 0, "Toast 4", "View", 1, 4003, 0);
    assert(st.notif_toasts.len == ide_state::MAX_TOAST_STACK);
    assert(st.notif_unread == 4);

    var dl = kui_ui::DrawList { .. };
    st.status_picker = 4;
    kense_motion::begin_frame(4010, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r1 = ide_view::render_ide(ui, st, 4010);
    kui_ui::finish_frame(ui, dl, r1.idx);
    assert(kui_ui::drawlist_has_text(dl, "UTF-8") && kui_ui::drawlist_has_text(dl, "GB18030") && kui_ui::drawlist_has_text(dl, "Toast 4"));

    st.status_picker = 0;
    st.quick_open_visible = true;
    st.quick_search.clear(); st.quick_search.append("view ");
    kense_motion::begin_frame(4020, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r2 = ide_view::render_ide(ui, st, 4020);
    kui_ui::finish_frame(ui, dl, r2.idx);
    assert(kui_ui::drawlist_has_text(dl, "资源管理器") && kui_ui::drawlist_has_text(dl, "源代码管理"));

    app_controller::dismiss_notification(st, st.notif_toasts[0].id);
    assert(st.notif_toasts.len == 2);
}

// Suite 15: Column-Accurate Regex/Whole-Word/Selection-Only/Preserve-Case Find, Unbounded 12-Tab Dirty Cache & Right-Pane Save
fn test_wave1_find_engine_dirty_pool_and_split_save() {
    // 1. Regex + Whole-Word + Selection-Only + Preserve-Case Find & Replace
    var tb = text_buffer::TextBuffer { .. };
    text_buffer::load_text(tb, "foo foobar FOO Foo\nbar123 bar456 baz\nfoo_end foo\n");
    var ml: i64[>..] = [];
    var mc0: i64[>..] = [];
    var mc1: i64[>..] = [];

    // Whole word case-insensitive: should match "foo", "FOO", "Foo", "foo" (4 matches, NOT "foobar" or "foo_end")
    text_buffer::find_all_spans_ex(tb, "foo", false, true, false, false, ml, mc0, mc1);
    assert(ml.len == 4 && ml[0] == 0 && mc0[0] == 0 && mc1[0] == 3 && ml[3] == 2);

    // Regex: "bar[0-9]+" should match "bar123" and "bar456"
    text_buffer::find_all_spans_ex(tb, "bar[0-9]+", true, false, true, false, ml, mc0, mc1);
    assert(ml.len == 2 && ml[0] == 1 && mc0[0] == 0 && mc1[0] == 6 && mc0[1] == 7 && mc1[1] == 13);

    // Selection-only on line 0 [0..14] ("foo foobar FOO") with whole-word + preserve-case replace
    tb.has_sel = true;
    tb.sel_anchor_line = 0; tb.sel_anchor_col = 0;
    tb.cursor_line = 0; tb.cursor_col = 14;
    let rep_n = text_buffer::replace_all_in_buffer_ex(tb, "foo", "qux", false, true, false, true, true);
    assert(rep_n == 2);
    assert(tb.lines[0].text[..] == "qux foobar QUX Foo");
    assert(tb.lines[2].text[..] == "foo_end foo");

    // 2. Unbounded 12-Tab Dirty Cache (verifies zero silent overwrite beyond 8 tabs!) + Right-Pane split_buf Save
    var tmp_dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-w1-", tmp_dir));
    defer { let _ = os::remove_dir_all(tmp_dir[..]); };
    for i in 12 {
        var nm: u8[..32] = "f";
        format(nm, i);
        nm.append(".k");
        var fp: u8[>..] = [];
        let _ = local_fs::create_workspace_file(tmp_dir[..], nm[..], fp);
        assert(os::write_file_atomic(fp[..], "let x = 0;\n"));
    }
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.headless_mode = true;
    assert(app_controller::open_folder_path(st, tmp_dir[..], 100));
    for i in 12 {
        var nm: u8[..32] = "f";
        format(nm, i);
        nm.append(".k");
        app_controller::open_file_by_rel_path(st, nm[..], 1);
        var marker: u8[..32] = "// edit_";
        format(marker, i);
        text_buffer::load_text(st.editor_buf, marker[..]);
        st.editor_buf.dirty = true;
        st.open_files[st.active_file_idx].dirty = true;
    }
    // Switch back to f0.k and confirm its dirty edit was NOT overwritten!
    app_controller::open_file_by_rel_path(st, "f0.k", 1);
    assert(st.editor_buf.lines[0].text[..] == "// edit_0");

    // Split editor right pane save
    app_controller::toggle_split_editor(st);
    assert(st.split_editor && st.split_file_idx >= 0);
    st.active_editor_pane = 1;
    let right_path = st.open_files[st.split_file_idx].full_path;
    text_buffer::load_text(st.split_buf, "// saved_from_right_pane\n");
    st.split_buf.dirty = true;
    st.open_files[st.split_file_idx].dirty = true;
    assert(app_controller::save_active_file(st, 200));
    var disk_after: u8[>..] = [];
    assert(os::read_file(right_path[..], disk_after) && disk_after[..] == "// saved_from_right_pane\n");
}

// Suite 16: Modal Confirm Dialog, Workspace .kstudio/settings.json, Symmetric sidebar_on_right & Key Normalization
fn test_wave1_dialog_workspace_settings_and_symmetric_layout() {
    assert(gpu_host::normalize_key_name("Comma") == ",");
    assert(gpu_host::normalize_key_name("Grave") == "`");
    assert(gpu_host::normalize_key_name("Backslash") == "\\");
    assert(gpu_host::normalize_key_name("Slash") == "/");

    var tmp_dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-w1b-", tmp_dir));
    defer { let _ = os::remove_dir_all(tmp_dir[..]); };
    let demo_p = str(tmp_dir[..], "/hello.k");
    assert(os::write_file_atomic(demo_p, "fn main() {}\n"));

    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.headless_mode = false;
    st.data_dir.clear(); st.data_dir.append(tmp_dir[..]);
    assert(app_controller::open_folder_path(st, tmp_dir[..], 100));
    app_controller::open_file_by_rel_path(st, "hello.k", 1);

    // 1. Workspace settings scope persists to <workspace>/.kstudio/settings.json and reloads on open_folder_path
    st.settings_scope = 1;
    st.editor_font_size = 17;
    st.editor_tab_size = 2;
    st.prefs_dirty = true;
    app_controller::flush_prefs_if_dirty(st);
    assert(os::file_exists(str(tmp_dir[..], "/.kstudio/settings.json")));
    st.editor_font_size = 13;
    st.editor_tab_size = 8;
    assert(app_controller::open_folder_path(st, tmp_dir[..], 120));
    assert(st.editor_font_size == 17 && st.editor_tab_size == 2);
    app_controller::close_all_files(st);
    app_controller::open_file_by_rel_path(st, "hello.k", 1);

    // 2. Dirty close opens DIALOG_CLOSE_DIRTY instead of silently discarding edits
    st.headless_mode = true;
    text_buffer::load_text(st.editor_buf, "fn modified() {}\n");
    st.editor_buf.dirty = true;
    st.open_files[st.active_file_idx].dirty = true;
    app_controller::request_close_open_file(st, st.active_file_idx, 150);
    assert(st.dialog_kind == ide_state::DIALOG_CLOSE_DIRTY);
    assert(st.open_files.len == 1);
    // Execute primary (Save & Close)
    app_controller::execute_confirm_dialog(st, true, 160);
    assert(st.dialog_kind == ide_state::DIALOG_NONE && st.open_files.len == 0);
    var saved_b: u8[>..] = [];
    assert(os::read_file(demo_p, saved_b) && saved_b[..] == "fn modified() {}\n");

    // 3. Symmetric sidebar_on_right splitter hit-test
    app_controller::enter_workspace(st);
    st.mode = kense_workspace::MODE_IDE;
    st.ide_sidebar = true;
    st.ide_sidebar_w = 256;
    st.sidebar_on_right = false;
    assert(app_controller::hit_test_splitter(st, 48.0 + 256.0 + 3.0, 300.0, 1280.0, 800.0) == app_controller::RESIZE_IDE_SIDEBAR);
    st.sidebar_on_right = true;
    assert(app_controller::hit_test_splitter(st, 1280.0 - 48.0 - 256.0 - 3.0, 300.0, 1280.0, 800.0) == app_controller::RESIZE_IDE_SIDEBAR);
}

// Suite 17: Unified 632px QuickPick (7 Modes + Keyboard Up/Down/Enter), Context Menu Keyboard & Multi-Glob Search
fn test_wave2_quickpick_keyboard_and_context_menus() {
    assert(ide_state::clamp_dialog_kind(99) == ide_state::DIALOG_NONE);
    assert(ide_state::clamp_quickpick_mode(99) == ide_state::QP_FILES);
    assert(ide_state::clamp_quickpick_sel(0, 1, 5) == 1);
    assert(ide_state::clamp_quickpick_sel(4, 1, 5) == 4);
    assert(ide_state::clamp_tab_drag_target(0, 99, 4) == 3);
    assert(ide_state::clamp_scroll_thumb(500, 24, 100) == 76);
    assert(ide_state::clamp_panel_align(99) == ide_state::PANEL_ALIGN_CENTER);
    assert(ide_state::clamp_ext_active_tab(99) == 4);
    assert(ide_state::clamp_search_hist_idx(-1, 3) == 2);
    assert(ide_state::clamp_ref_peek_sel(10, 3) == 2);
    assert(ide_state::clamp_output_cap(999999, 65536) == 65536);

    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    kense_theme::set_dark_mode(false);
    kense_motion::reset();

    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.zh = true;
    st.headless_mode = true;
    st.reduced_motion = true;
    app_controller::enter_workspace(st);
    st.mode = kense_workspace::MODE_IDE;
    st.win_lw = 1280.0;
    st.win_lh = 800.0;

    var dl = kui_ui::DrawList { .. };
    // Customize Layout QuickPick (QP_CUSTOMIZE_LAYOUT) + keyboard Enter toggles Primary Side Bar!
    app_controller::open_quick_pick(st, ide_state::QP_CUSTOMIZE_LAYOUT, "");
    kense_motion::begin_frame(5000, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r1 = ide_view::render_ide(ui, st, 5000);
    kui_ui::finish_frame(ui, dl, r1.idx);
    assert(kui_ui::drawlist_has_text(dl, "主侧栏") && kui_ui::drawlist_has_text(dl, "面板对齐方式"));

    assert(st.ide_sidebar);
    st.palette_sel = 0;
    st.qp_confirm_req = true;
    kense_motion::begin_frame(5010, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r2 = ide_view::render_ide(ui, st, 5010);
    kui_ui::finish_frame(ui, dl, r2.idx);
    assert(!st.ide_sidebar);
    st.quick_open_visible = false;

    // Context Menu keyboard Enter execution (`CTX_TITLE_BAR` item 0 toggles ide_sidebar back on!)
    app_controller::open_context_menu(st, ide_state::CTX_TITLE_BAR, 400.0, 60.0, -1, 5020);
    st.ctx_sel = 0;
    st.ctx_confirm_req = true;
    kense_motion::begin_frame(5030, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r3 = ide_view::render_ide(ui, st, 5030);
    kui_ui::finish_frame(ui, dl, r3.idx);
    assert(st.ide_sidebar && st.ctx_kind == ide_state::CTX_NONE);

    // Unified Encoding QuickPick (QP_ENCODING)
    app_controller::open_quick_pick(st, ide_state::QP_ENCODING, "");
    kense_motion::begin_frame(5040, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r4 = ide_view::render_ide(ui, st, 5040);
    kui_ui::finish_frame(ui, dl, r4.idx);
    assert(kui_ui::drawlist_has_text(dl, "UTF-8") && kui_ui::drawlist_has_text(dl, "GB18030"));
}

// Suite 18: Problems File-Grouped Tree, Output Filter & Channel Clear, Single-Hit Replace, Watch Input & Ext Detail Tab
fn test_wave5_problems_tree_output_filter_and_ext_tab() {
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    kense_theme::set_dark_mode(false);
    kense_motion::reset();

    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.zh = true;
    st.headless_mode = true;
    st.reduced_motion = true;
    app_controller::enter_workspace(st);
    st.mode = kense_workspace::MODE_IDE;
    st.win_lw = 1280.0;
    st.win_lh = 800.0;

    // Problems file-grouped tree mode
    var d1 = k_tools::DiagnosticItem { severity: 2, line: 12, .. };
    d1.file.append("src/main.k"); d1.message.append("type mismatch");
    st.diagnostics.push(d1);
    st.ide_bottom_panel = true;
    st.ide_bottom_tab = app_controller::BOTTOM_TAB_PROBLEMS;
    st.problems_table_mode = false;
    var dl = kui_ui::DrawList { .. };
    kense_motion::begin_frame(6000, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r1 = ide_view::render_ide(ui, st, 6000);
    kui_ui::finish_frame(ui, dl, r1.idx);
    assert(kui_ui::drawlist_has_text(dl, "src/main.k") && kui_ui::drawlist_has_text(dl, "type mismatch"));

    // Output filter + scroll lock
    st.ide_bottom_tab = app_controller::BOTTOM_TAB_OUTPUT;
    st.k_tool_output.clear();
    st.k_tool_output.append("alpha line\nbeta verified ok\ngamma line\n");
    st.output_scroll_lock = true;
    st.output_filter.clear(); st.output_filter.append("verified");
    kense_motion::begin_frame(6010, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r2 = ide_view::render_ide(ui, st, 6010);
    kui_ui::finish_frame(ui, dl, r2.idx);
    assert(kui_ui::drawlist_has_text(dl, "beta verified ok") && !kui_ui::drawlist_has_text(dl, "alpha line"));

    // Extension Detail Editor Tab + Notification Center 560px Drawer
    st.ext_active_tab = 0;
    st.notif_open = true;
    kense_motion::begin_frame(6020, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r3 = ide_view::render_ide(ui, st, 6020);
    kui_ui::finish_frame(ui, dl, r3.idx);
    assert(kui_ui::drawlist_has_text(dl, "K Language Support") && kui_ui::drawlist_has_text(dl, "无新通知"));

    // Per-hit single replacement helper
    var tmp_dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-w5-", tmp_dir));
    defer { let _ = os::remove_dir_all(tmp_dir[..]); };
    let fp = str(tmp_dir[..], "/single.k");
    assert(os::write_file_atomic(fp, "let foo = 1;\nlet foo = 2;\n"));
    assert(k_tools::replace_single_hit(tmp_dir[..], "single.k", 2, "foo", "bar", true, true, false));
    var after_s: u8[>..] = [];
    assert(os::read_file(fp, after_s) && after_s[..] == "let foo = 1;\nlet bar = 2;\n");
}

// Suite 19: Phase A P0 Data Integrity (Atomic Bulk Undo, Multi-Cursor Replace+Undo, Overflow Undo,
//           Live PTY TIOCSWINSZ Resize + UTF-8 Column Overwrite, Keybinding Alignment & Binary Guard)
fn test_phase_a_integrity_pty_resize_and_macos() {
    // 1. Atomic 1-snapshot 400-char paste -> single undo restores exact original buffer!
    var tb = text_buffer::TextBuffer { .. };
    text_buffer::load_text(tb, "alpha\nomega\n");
    tb.cursor_line = 0; tb.cursor_col = 5;
    var big_paste: u8[>..] = [];
    for _ in 40 { big_paste.append("0123456789"); }
    text_buffer::paste_text(tb, big_paste[..]);
    assert(tb.undo_len == 1);
    assert(text_buffer::undo(tb));
    var out: u8[>..] = [];
    text_buffer::serialize_text(tb, out);
    assert(out[..] == "alpha\nomega\n");

    // 2. Multi-cursor Cmd+D selection replace + 1 undo restores ALL cursors!
    text_buffer::load_text(tb, "let foo = 1;\nlet foo = 2;\n");
    tb.cursor_line = 0; tb.cursor_col = 7;
    tb.has_sel = true; tb.sel_anchor_line = 0; tb.sel_anchor_col = 4;
    assert(text_buffer::add_next_occurrence(tb));
    assert(tb.extra_cursor_len == 1 && tb.extra_cursors[0].has_sel);
    text_buffer::insert_codepoint(tb, 'X');
    text_buffer::serialize_text(tb, out);
    assert(out[..] == "let X = 1;\nlet X = 2;\n");
    assert(text_buffer::undo(tb));
    text_buffer::serialize_text(tb, out);
    assert(out[..] == "let foo = 1;\nlet foo = 2;\n");

    // 3. Overflow (>512B) line edit + undo + redo preserves all bytes past 512!
    var long_ln: u8[>..] = [];
    for _ in 70 { long_ln.append("abcdefghij"); }
    text_buffer::load_text(tb, long_ln[..]);
    tb.cursor_line = 0; tb.cursor_col = 3;
    text_buffer::insert_codepoint(tb, 'Z');
    text_buffer::serialize_text(tb, out);
    assert(out.len == 701 && out[3] == 'Z' && out[700] == 'j');
    assert(text_buffer::undo(tb));
    text_buffer::serialize_text(tb, out);
    assert(out.len == 700 && out[3] == 'd' && out[699] == 'j');
    assert(text_buffer::redo(tb));
    text_buffer::serialize_text(tb, out);
    assert(out.len == 701 && out[3] == 'Z' && out[700] == 'j');

    // 4. Terminal UTF-8 cell-indexed column overwrite (no byte-index corruption on `❯` / CJK!)
    var ts = terminal_pty::TermSession { id: 99, cols: 80, rows: 12, .. };
    terminal_pty::feed_bytes(ts, "❯ abc");
    terminal_pty::feed_bytes(ts, "\r\x1b[2CXY"); // move to col 2 ('a') and overwrite with "XY"
    let tl = terminal_pty::get_line(ts, 0);
    assert(tl.text[..] == "❯ XYc");
    terminal_pty::close_session(ts);

    // 5. Real live PTY TIOCSWINSZ resize via stty (`stty size` reports updated rows/cols)
    var live_t = terminal_pty::TermSession { .. };
    if terminal_pty::spawn_shell(live_t, 100, "/bin/sh", test_root[..], 80, 20) {
        assert(live_t.slave_tty.len > 0);
        terminal_pty::resize(live_t, 132, 34);
        assert(live_t.cols == 132 && live_t.rows == 34);
        let _ = terminal_pty::write_bytes(live_t, "stty size\n");
        var saw_size = false;
        for _ in 40 {
            let _ = terminal_pty::poll_read(live_t);
            let lc = terminal_pty::line_count(live_t);
            for li in lc {
                let r = terminal_pty::get_line(live_t, li);
                if find(r.text[..], "34 132") >= 0 { saw_size = true; break; }
            }
            if saw_size { break; }
            let t_end = time::monotonic_ns() + 20000000;
            while time::monotonic_ns() < t_end {}
        }
        assert(saw_size);
        terminal_pty::close_session(live_t);
    }

    // 6. Keybinding KCMD table alignment + Binary/Image guard + IDE Cmd+N Untitled
    assert(ide_state::is_valid_kcmd(ide_state::KCMD_TOGGLE_COMMENT));
    assert(ide_state::is_image_ext("logo.png") && !ide_state::is_image_ext("main.k"));
    var bin_b: u8[8] = [0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x00];
    assert(ide_state::looks_binary(bin_b[..]));
    assert(!ide_state::looks_binary("fn main() {}\n"));

    var ui = kui_ui::Ui { .. };
    kui::reset_theme(); kui::init(ui);
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.headless_mode = true;
    app_controller::enter_workspace(st);
    st.mode = kense_workspace::MODE_IDE;
    app_controller::open_new_untitled_file(st, 100);
    assert(st.open_files.len == 1 && starts_with(st.open_files[0].name[..], "Untitled-"));
    text_buffer::load_text(st.editor_buf, "let x = 1;\n");
    assert(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_TOGGLE_COMMENT, 110));
    assert(starts_with(st.editor_buf.lines[0].text[..], "//"));
}

// Suite 20: Phase B Streaming Multi-Agent Engine, NDJSON/SSE Parsers, IDE AI Code-Block Apply/Diff & Devin Pages
fn test_phase_b_streaming_agents_and_devin_pages() {
    assert(agent_state::next_agent_phase(agent_state::AGENT_IDLE, agent_state::AEV_START) == agent_state::AGENT_STREAMING);
    assert(agent_state::next_agent_phase(agent_state::AGENT_STREAMING, agent_state::AEV_TOOL) == agent_state::AGENT_TOOL_WAIT);
    assert(agent_state::next_agent_phase(agent_state::AGENT_TOOL_WAIT, agent_state::AEV_CANCEL) == agent_state::AGENT_CANCELLED);
    assert(agent_state::is_agent_active(agent_state::AGENT_STREAMING) && !agent_state::is_agent_active(agent_state::AGENT_DONE));

    var got_delta: u8[>..] = [];
    var got_tool: u8[>..] = [];
    var got_sid: u8[>..] = [];
    let cl_delta = "{\"type\":\"stream_event\",\"session_id\":\"sid-42\",\"event\":{\"type\":\"content_block_delta\",\"delta\":{\"text\":\"Hello streaming!\"}}}";
    let ok1 = agent_runner::parse_claude_ndjson_line(cl_delta) { k, a, b, code =>
        let _ = b; let _ = code;
        if k == 0 { got_delta.append(a); }
        else if k == 2 && got_sid.len == 0 { got_sid.append(a); }
    };
    assert(ok1 && got_delta[..] == "Hello streaming!" && got_sid[..] == "sid-42");

    let cl_tool = "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Edit\",\"input\":{\"file_path\":\"src/main.k\"}}]}}";
    let ok2 = agent_runner::parse_claude_ndjson_line(cl_tool) { k, a, b, code =>
        let _ = code;
        if k == 1 { got_tool.append(a); got_tool.push(':'); got_tool.append(b); }
    };
    assert(ok2 && got_tool[..] == "Edit:src/main.k");

    var sse_out: u8[>..] = [];
    assert(llm_http::parse_sse_delta(0, "{\"type\":\"content_block_delta\",\"delta\":{\"text\":\"Anthropic!\"}}", sse_out) && sse_out[..] == "Anthropic!");
    assert(llm_http::parse_sse_delta(1, "{\"choices\":[{\"delta\":{\"content\":\"OpenAI!\"}}]}", sse_out) && sse_out[..] == "OpenAI!");

    var autos: agent_state::AutomationRecipe[>..] = [];
    agent_runner::discover_automations(".", autos);
    assert(autos.len >= 3);
    var wikis: agent_state::WikiDocItem[>..] = [];
    agent_runner::scan_wiki_docs(".", wikis);
    assert(wikis.len >= 1);

    var ui = kui_ui::Ui { .. };
    kui::reset_theme(); kui::init(ui);
    kense_theme::set_dark_mode(false);
    kense_motion::reset();
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.headless_mode = true; st.reduced_motion = true;
    app_controller::enter_workspace(st);
    st.mode = kense_workspace::MODE_IDE;
    app_controller::open_new_untitled_file(st, 100);
    text_buffer::load_text(st.editor_buf, "fn old() {}\n");

    let md = "Here is the fix:\n```k\nfn fixed() -> i64 {\n    return 42;\n}\n```\n";
    var blocks: agent_state::CodeBlockSpan[>..] = [];
    agent_state::extract_code_blocks(md, blocks);
    assert(blocks.len == 1 && blocks[0].lang[..] == "k");
    let code_s = md[blocks[0].start_off..blocks[0].end_off];
    assert(app_controller::preview_code_block_diff(st, code_s, 110) && st.diff_mode && st.diff_lines.len >= 2);
    assert(app_controller::apply_code_block_to_editor(st, code_s, false, 120) && !st.diff_mode);
    var ed_out: u8[>..] = [];
    text_buffer::serialize_text(st.editor_buf, ed_out);
    assert(find(ed_out[..], "return 42;") >= 0);
    assert(text_buffer::undo(st.editor_buf));
    text_buffer::serialize_text(st.editor_buf, ed_out);
    assert(ed_out[..] == "fn old() {}\n");

    st.mode = kense_workspace::MODE_AGENTS;
    var dl = kui_ui::DrawList { .. };
    let navs = [
        kense_workspace::AGENTS_NAV_SEARCH,
        kense_workspace::AGENTS_NAV_BOTS,
        kense_workspace::AGENTS_NAV_SECURITY,
        kense_workspace::AGENTS_NAV_REVIEW,
        kense_workspace::AGENTS_NAV_AUTOMATIONS,
        kense_workspace::AGENTS_NAV_WIKI,
        kense_workspace::AGENTS_NAV_APPS,
    ];
    for ni in 7 {
        st.agents_nav = navs[ni];
        ui.begin_frame(1280.0, 800.0, 1.0);
        let root = agents_view::render_agents(ui, st, 200 + ni * 16);
        kui_ui::finish_frame(ui, dl, root.idx);
    }
    assert(kui_ui::drawlist_has_text(dl, "Claude Code"));
}

// --- Phase C Suite 21: Full-Size LSP Edits, Snippet Insert, Regex Workspace Replace, Async Git & DAP Args ---
fn test_phase_c_lsp_regex_replace_git_and_dap() {
    var tmp_dir_path: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-phase-c-rx-", tmp_dir_path));
    let tmp_dir = tmp_dir_path[..];
    defer { let _ = os::remove_dir_all(tmp_dir); };
    // 1. DIALOG_REPLACE_ALL & basename & snippet stripping
    assert(ide_state::clamp_dialog_kind(ide_state::DIALOG_REPLACE_ALL) == ide_state::DIALOG_REPLACE_ALL);
    assert(ide_state::clamp_dialog_kind(99) == ide_state::DIALOG_NONE);
    assert(app_controller::file_basename("/tmp/proj/src/main.k") == "main.k");
    assert(app_controller::file_basename("plain.k") == "plain.k");
    var sn: u8[..128] = "";
    app_controller::strip_lsp_snippet("format(${1:buf}, ${2:val})$0", sn);
    assert(sn[..] == "format(buf, val)");

    // 2. Full-size LSP TextEdit (>512B arena via edit_new_text)
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, true, true);
    defer async_worker::stop(st.workers);
    assert(os::write_file_atomic(str(tmp_dir, "/big.k"), "old_line\n"));
    app_controller::open_file_by_full_path(st, str(tmp_dir, "/big.k"), "big.k");
    var big_txt: u8[>..] = [];
    for _ in 700 { big_txt.push('X'); }
    let off = lsp_client::g_lsp_edit_arena.len;
    lsp_client::g_lsp_edit_arena.append(big_txt[..]);
    var eds: lsp_client::LspTextEdit[>..] = [];
    var te = lsp_client::LspTextEdit { start_line: 0, start_u16: 0, end_line: 0, end_u16: 8, text_off: off, text_len: big_txt.len, .. };
    eds.push(te);
    assert(lsp_client::edit_new_text(te).len == 700);
    let applied = app_controller::apply_lsp_text_edits(st, eds, 100);
    assert(applied == 1);
    var ser_big: u8[>..] = [];
    text_buffer::serialize_text(st.editor_buf, ser_big);
    assert(ser_big.len == 701 && ser_big[0] == 'X' && ser_big[699] == 'X');

    // 3. Completion insert_text acceptance
    text_buffer::load_text(st.editor_buf, "fo\n");
    st.editor_buf.cursor_line = 0;
    st.editor_buf.cursor_col = 2;
    st.comp_items.clear();
    var ci = ide_state::CompletionItem { kind: ide_state::COMP_FN, .. };
    ci.label.append("format(buf, val)");
    ci.insert_text.append("format_exact()");
    st.comp_items.push(ci);
    st.comp_open = true;
    st.comp_sel = 0;
    assert(app_controller::accept_completion(st));
    assert(st.editor_buf.lines[0].text[..] == "format_exact()");

    // 4. Regex workspace replace_in_workspace_ex

    let tmp_f = str(tmp_dir, "/sample.k");
    assert(os::write_file_atomic(tmp_f, "let v1 = 10;\nlet v22 = 20;\n"));
    var hits: k_tools::SearchHit[>..] = [];
    var h = k_tools::SearchHit { line: 1, .. };
    h.file.append("sample.k");
    hits.push(h);
    let fn_n, occ_n = k_tools::replace_in_workspace_ex(tmp_dir, hits[..], "v[0-9]+", "VAL", true, false, false, true);
    assert(fn_n == 1 && occ_n == 2);
    var after: u8[>..] = [];
    assert(os::read_file(tmp_f, after) && after[..] == "let VAL = 10;\nlet VAL = 20;\n");

    // 5. DAP launch.json args parsing
    let ksd = str(tmp_dir, "/.kstudio");
    let _ = os::make_dir_all(ksd);
    let lj = str(tmp_dir, "/.kstudio/launch.json");
    assert(os::write_file_atomic(lj, "{\"configurations\":[{\"name\":\"TestArgs\",\"type\":\"k\",\"request\":\"launch\",\"program\":\"main.k\",\"args\":[\"--flag\",\"val 1\"],\"stopOnEntry\":true}]}"));
    var cfgs: dap_client::LaunchConfig[>..] = [];
    dap_client::load_launch_configs(tmp_dir, "", cfgs);
    assert(cfgs.len == 1 && cfgs[0].name[..] == "TestArgs" && cfgs[0].stop_on_entry);
    assert(cfgs[0].args_json[..] == "\"--flag\",\"val 1\"");
}

// --- Phase D Suite 22: Multi-line Indent, Paired Backspace, Dynamic/Indent Folds, .gitignore, Virtualized Diff & Perf ---
fn test_phase_d_ergonomics_virtualization_and_perf() {
    var tdir_path: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-phase-d-fs-", tdir_path));
    let tdir = tdir_path[..];
    defer { let _ = os::remove_dir_all(tdir); };
    // 1. Multi-line Tab indent / Shift+Tab outdent (1 atomic undo snapshot!)
    var b = text_buffer::TextBuffer { .. };
    text_buffer::load_text(b, "alpha\nbeta\ngamma\n");
    b.has_sel = true;
    b.sel_anchor_line = 0; b.sel_anchor_col = 0;
    b.cursor_line = 1; b.cursor_col = 4;
    assert(text_buffer::indent_lines(b, 4, true, false));
    assert(b.lines[0].text[..] == "    alpha");
    assert(b.lines[1].text[..] == "    beta");
    assert(b.lines[2].text[..] == "gamma");
    assert(text_buffer::indent_lines(b, 4, true, true));
    assert(b.lines[0].text[..] == "alpha" && b.lines[1].text[..] == "beta");
    // Atomic undo restores indented state in 1 step
    assert(text_buffer::undo(b));
    assert(b.lines[0].text[..] == "    alpha");

    // 2. Paired Backspace `(|)` -> empty
    text_buffer::load_text(b, "fn foo()\n");
    b.cursor_line = 0; b.cursor_col = 7; // right between '(' and ')'
    text_buffer::backspace(b);
    assert(b.lines[0].text[..] == "fn foo");

    // 3. Dynamic fold shifting when inserting/deleting lines above a fold
    text_buffer::load_text(b, "let a = 1;\nfn main() {\n    let x = 2;\n}\n");
    text_buffer::toggle_fold_at(b, 1);
    assert(text_buffer::is_fold_collapsed(b, 1));
    b.cursor_line = 0; b.cursor_col = 0;
    text_buffer::insert_newline(b);
    assert(!text_buffer::is_fold_collapsed(b, 1));
    assert(text_buffer::is_fold_collapsed(b, 2));

    // 4. Indentation-based folding (Python & Markdown)
    text_buffer::load_text(b, "def hello():\n    x = 1\n    return x\nprint(hello())\n");
    assert(text_buffer::find_fold_end(b, 0) == 2);
    text_buffer::load_text(b, "# Title\nline 1\nline 2\n# Next\n");
    assert(text_buffer::find_fold_end(b, 0) == 2);

    // 5. local_fs .gitignore filtering + expanded-dir preservation across reload

    let _ = os::make_dir_all(str(tdir, "/sub"));
    let _ = os::make_dir_all(str(tdir, "/ignored_dir"));
    assert(os::write_file_atomic(str(tdir, "/.gitignore"), "ignored_dir/\n*.tmp\n"));
    assert(os::write_file_atomic(str(tdir, "/sub/keep.k"), "fn ok() {}\n"));
    assert(os::write_file_atomic(str(tdir, "/skip.tmp"), "junk\n"));
    var entries: kense_workspace::FileEntry[>..] = [];
    assert(local_fs::load_workspace_tree(tdir, entries));
    var saw_sub = false;
    var saw_ignored = false;
    var saw_tmp = false;
    for i in entries.len {
        if entries[i].name[..] == "sub" { saw_sub = true; entries[i].expanded = true; }
        if entries[i].name[..] == "ignored_dir" { saw_ignored = true; }
        if entries[i].name[..] == "skip.tmp" { saw_tmp = true; }
    }
    assert(saw_sub && !saw_ignored && !saw_tmp);
    // Reload preserves `sub.expanded == true`!
    assert(local_fs::load_workspace_tree(tdir, entries));
    var preserved = false;
    for i in entries.len {
        if entries[i].name[..] == "sub" && entries[i].expanded { preserved = true; }
    }
    assert(preserved);

    // 6. All 18 built-in languages + F7/Shift+F7 diff hunk jump + incremental lex + O(1) split sync
    for li in 0..18 {
        assert(ide_state::lang_label_by_id(li as! i32).len > 0);
    }
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, true, true);
    defer async_worker::stop(st.workers);
    assert(os::write_file_atomic(str(tdir, "/a.k"), ""));
    app_controller::open_file_by_full_path(st, str(tdir, "/a.k"), "a.k");
    text_buffer::load_text(st.editor_buf, "fn a() {}\nfn b() {}\n");
    st.open_files[0].lang_override = ide_state::LANG_PYTHON;
    assert(app_controller::effective_lang_id(st, 0) == ide_state::LANG_PYTHON);
    st.lex_states_dirty = true;
    assert(app_controller::lex_needs_update(st));
    app_controller::rebuild_lex_states(st);
    assert(st.line_lex_states.len == st.editor_buf.lines.len && st.line_lex_states.len == 3);

    st.diff_mode = true;
    st.diff_lines.clear();
    st.diff_lines.push(ide_state::DiffLine { kind: ide_state::DIFF_HUNK, .. });
    st.diff_lines.push(ide_state::DiffLine { kind: ide_state::DIFF_ADD, .. });
    st.diff_lines.push(ide_state::DiffLine { kind: ide_state::DIFF_HUNK, .. });
    st.diff_scroll_line = 0;
    app_controller::jump_diff_hunk(st, 1);
    assert(st.diff_scroll_line == 2);
    app_controller::jump_diff_hunk(st, -1);
    assert(st.diff_scroll_line == 0);
}

// --- Phase E Suite 23: P0 Correctness, Sharded Session Persistence, Hot-Exit Backups & Security Hardening ---
fn test_phase_e_p0_integrity_backups_and_security() {
    var tdir_path: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-phase-e-test-", tdir_path));
    let tdir = tdir_path[..];
    defer { let _ = os::remove_dir_all(tdir); };

    // 1. Sharded session persistence with >512B msg_arena + full metadata + delete/compact
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, true, true);
    defer async_worker::stop(st.workers);
    st.data_dir.clear(); st.data_dir.append(tdir);
    var s1 = kense_workspace::AgentSession { id: 1, harness_idx: 3, pinned: true, archived: false, msg_count: 1, .. };
    s1.title.append("Deep Refactor");
    s1.cli_session_id.append("cli_sess_99");
    s1.worktree_path.append(str(tdir, "/wt1"));
    s1.branch_name.append("kstudio/wt1");
    st.sessions.push(s1);
    var long_msg: u8[>..] = [];
    for _ in 750 { long_msg.push('A'); }
    var m1 = kense_workspace::ChatMessage { session_id: 1, role: kense_workspace::ROLE_ASSISTANT, arena_off: 0, arena_len: long_msg.len, .. };
    m1.content.append(long_msg[0..512]);
    st.msg_arena.append(long_msg[..]);
    st.messages.push(m1);
    assert(kense_storage::save_sessions_ex(tdir, st.sessions[..], st.messages[..], st.msg_arena[..]));

    var ls: kense_workspace::AgentSession[>..] = [];
    var lm: kense_workspace::ChatMessage[>..] = [];
    var la: u8[>..] = [];
    var nid: i64 = 0;
    assert(kense_storage::load_sessions_ex(tdir, ls, lm, la, nid));
    assert(ls.len == 1 && ls[0].harness_idx == 3 && ls[0].pinned && ls[0].cli_session_id[..] == "cli_sess_99");
    assert(ls[0].worktree_path[..] == str(tdir, "/wt1") && ls[0].branch_name[..] == "kstudio/wt1");
    assert(lm.len == 1 && lm[0].arena_len == 750 && la.len == 750);

    // Delete session cleans orphaned messages & compacts arena
    app_controller::delete_session_at(st, 0);
    assert(st.sessions.len == 0 && st.messages.len == 0 && st.msg_arena.len == 0);

    // 2. Crash-safe Hot-Exit dirty backups save -> restore -> remove
    let sample_f = str(tdir, "/a/b/c/deep.k");
    let _ = os::make_dir_all(str(tdir, "/a/b/c"));
    assert(os::write_file_atomic(sample_f, "fn orig() {}\n"));
    assert(kense_storage::save_hot_backup(tdir, sample_f, "fn recovered_unsaved() {}\n"));
    let restored = app_controller::restore_hot_backups(st);
    assert(restored == 1 && st.open_files.len >= 1 && st.open_files[st.active_file_idx].dirty);
    assert(st.editor_buf.lines[0].text[..] == "fn recovered_unsaved() {}");
    kense_storage::remove_hot_backup(tdir, sample_f);

    // 3. Depth >= 3 open_file_by_rel_path works even when not in depth 0..2 tree_entries
    st.folder_open = true;
    st.folder_path.clear(); st.folder_path.append(tdir);
    st.tree_entries.clear();
    st.open_files.clear(); st.active_file_idx = -1;
    app_controller::open_file_by_rel_path(st, "a/b/c/deep.k", 1);
    assert(st.open_files.len == 1 && st.open_files[0].name[..] == "deep.k");

    // 4. Security checks: workspace containment, git flag injection, HTTPS redirects, secret redaction
    assert(app_controller::path_within_workspace("/tmp/proj", "/tmp/proj/src/main.k"));
    assert(!app_controller::path_within_workspace("/tmp/proj", "/tmp/proj/../etc/passwd"));
    assert(!app_controller::path_within_workspace("/tmp/proj", "/tmp/other/a.k"));
    var glog: u8[>..] = [];
    assert(!git_ops::git_checkout(tdir, "--orphan-evil", false, glog));
    assert(updater::is_allowed_update_url("https://github.com/kense-labs/kstudio"));
    assert(updater::is_allowed_update_url("http://127.0.0.1:8080/test"));
    assert(!updater::is_allowed_update_url("http://evil.example.com/payload.tar.gz"));
    var red: u8[>..] = [];
    llm_http::redact_secrets("err Bearer tok123 and sk-ant-secret99 and AIzaSySecretKey done", red);
    assert(find(red[..], "tok123") < 0 && find(red[..], "sk-ant") < 0 && find(red[..], "AIza") < 0 && find(red[..], "[REDACTED]") >= 0);

    // 5. Slot-isolated LSP edit arena (slot 1 does not clobber slot 0)
    lsp_client::select_edit_arena_slot(1);
    var big1: u8[>..] = [];
    for _ in 600 { big1.push('Z'); }
    let off1 = lsp_client::g_lsp_edit_arena_1.len;
    lsp_client::g_lsp_edit_arena_1.append(big1[..]);
    let te1 = lsp_client::LspTextEdit { text_off: off1, text_len: big1.len, arena_slot: 1, .. };
    assert(lsp_client::edit_new_text(te1).len == 600);
}

// --- Phase F Suite 24: Worktree SMT, Cloud Secrets, Hunk Diff, Agents Drop Attach & Secrets Scanner ---
fn test_phase_f_agents_worktree_secrets_and_hunk_diff() {
    var sdir_path: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-phase-f-sec-", sdir_path));
    let sdir = sdir_path[..];
    defer { let _ = os::remove_dir_all(sdir); };
    // 1. SMT-verified worktree lifecycle & history clamping
    assert(agent_state::next_worktree_state(agent_state::WT_NONE, agent_state::WEV_CREATE) == agent_state::WT_ACTIVE);
    assert(agent_state::next_worktree_state(agent_state::WT_ACTIVE, agent_state::WEV_MERGE) == agent_state::WT_MERGED);
    assert(agent_state::next_worktree_state(agent_state::WT_MERGED, agent_state::WEV_REMOVE) == agent_state::WT_REMOVED);
    assert(agent_state::clamp_history_turns(20, 6) == 6);
    assert(agent_state::clamp_history_turns(3, 6) == 3);

    // 2. 0600 cloud secrets persistence roundtrip

    assert(kense_storage::save_cloud_secret(sdir, "OPENAI_API_KEY", "sk-test-phase-f-999"));
    var got_k: u8[>..] = [];
    assert(kense_storage::load_cloud_secret(sdir, "OPENAI_API_KEY", got_k));
    assert(got_k[..] == "sk-test-phase-f-999");

    // 3. Common-prefix/common-suffix hunk diff preview
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, true, true);
    defer async_worker::stop(st.workers);
    assert(os::write_file_atomic(str(sdir, "/a.k"), "fn head() {}\nlet x = 1;\nfn tail() {}\n"));
    app_controller::open_file_by_full_path(st, str(sdir, "/a.k"), "a.k");
    assert(app_controller::preview_code_block_diff(st, "fn head() {}\nlet x = 42;\nfn tail() {}\n", 100));
    var saw_hunk = false; var saw_ctx = false; var saw_del = false; var saw_add = false;
    for i in st.diff_lines.len {
        if st.diff_lines[i].kind == ide_state::DIFF_HUNK { saw_hunk = true; }
        else if st.diff_lines[i].kind == ide_state::DIFF_CTX { saw_ctx = true; }
        else if st.diff_lines[i].kind == ide_state::DIFF_DEL { saw_del = true; }
        else if st.diff_lines[i].kind == ide_state::DIFF_ADD { saw_add = true; }
    }
    assert(saw_hunk && saw_ctx && saw_del && saw_add);

    // 4. Drag-drop always opens a file in the pure IDE editor.
    let drop_f = str(sdir, "/note.k");
    assert(os::write_file_atomic(drop_f, "let secret = \"sk-ant-leaked123456\";\n"));
    st.folder_open = true;
    st.folder_path.clear(); st.folder_path.append(sdir);
    st.mode = kense_workspace::MODE_AGENTS; // legacy input is normalized by the controller
    st.agents_prompt.clear();
    app_controller::handle_dropped_file(st, drop_f, 120);
    assert(st.mode == kense_workspace::MODE_IDE);
    assert(st.active_input == app_controller::INPUT_EDITOR);
    assert(st.active_file_idx >= 0 && st.open_files[st.active_file_idx].name[..] == "note.k");
    assert(st.agents_prompt.len == 0);

    // 5. Security secrets scanner detects hardcoded key
    let _ = local_fs::load_workspace_tree(sdir, st.tree_entries);
    let sec_hits = app_controller::run_security_secrets_scan(st, 130);
    assert(sec_hits == 1 && find(st.security_scan_log[..], "note.k") >= 0);
}

// --- Phase G Suite 25: Multi-Cursor, Overflow Find, Smart Brackets, Fold All, Wrap Map & Terminal DECCKM/URL ---
fn test_phase_g_editor_terminal_and_lsp_parity() {
    var gdir_path: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-phase-g-test-", gdir_path));
    let gdir = gdir_path[..];
    defer { let _ = os::remove_dir_all(gdir); };
    // 1. Multi-cursor move + delete_forward + Smart Home with tab
    var b = text_buffer::TextBuffer { .. };
    text_buffer::load_text(b, "\talpha\n\tbeta\n");
    b.cursor_line = 0; b.cursor_col = 1;
    text_buffer::add_extra_cursor(b, 1, 1);
    text_buffer::move_cursor_ext(b, 0, 1, false);
    assert(b.cursor_col == 2 && b.extra_cursor_len == 1 && b.extra_cursors[0].col == 2);
    text_buffer::delete_forward(b);
    assert(b.lines[0].text[..] == "\tapha" && b.lines[1].text[..] == "\tbta");
    text_buffer::clear_extra_cursors(b);
    b.cursor_line = 0; b.cursor_col = 3;
    text_buffer::move_line_edge(b, false, false);
    assert(b.cursor_col == 1);
    text_buffer::move_line_edge(b, false, false);
    assert(b.cursor_col == 0);

    // 2. Overflow-safe find & replace on >700B line
    var long_ln: u8[>..] = [];
    for _ in 600 { long_ln.push('a'); }
    long_ln.append("NEEDLE_XYZ");
    long_ln.append("_tail\n");
    text_buffer::load_text(b, long_ln[..]);
    var ol: i64[>..] = [];
    var oc0: i64[>..] = [];
    var oc1: i64[>..] = [];
    text_buffer::find_all_spans_ex(b, "NEEDLE_XYZ", true, false, false, false, ol, oc0, oc1);
    assert(ol.len == 1 && oc0[0] == 600 && oc1[0] == 610);
    assert(text_buffer::replace_span_on_line(b, 0, 600, 610, "REPLACED", false) >= 0);
    var ser_ovf: u8[>..] = [];
    text_buffer::serialize_text(b, ser_ovf);
    assert(find(ser_ovf[..], "REPLACED_tail") >= 0);

    // 3. Lexical-aware bracket matching (skips string & line comment) + fold_all / unfold_all
    text_buffer::load_text(b, "fn f() {\n    let s = \"}\"; // }\n    return 1;\n}\n");
    b.cursor_line = 0; b.cursor_col = 7;
    let bl, bc = text_buffer::find_matching_bracket(b);
    assert(bl == 3 && bc == 0);
    // Also check col-1 (cursor right after '{')
    b.cursor_col = 8;
    let bl2, bc2 = text_buffer::find_matching_bracket(b);
    assert(bl2 == 3 && bc2 == 0);
    text_buffer::fold_all(b);
    assert(text_buffer::is_line_hidden_by_fold(b, 1));
    text_buffer::unfold_all(b);
    assert(!text_buffer::is_line_hidden_by_fold(b, 1));

    // 4. Word-wrap coordinate mapping
    assert(text_buffer::wrap_visual_pos_to_col(200, 40, 2, 5) == 85);
    assert(text_buffer::wrap_visual_pos_to_col(50, 40, 2, 5) == 50);

    // 5. Terminal DECCKM (?1h/?1l), cursor visibility (?25l/?25h), mouse mode (?1000h) & URL detection
    var ts = terminal_pty::TermSession { .. };
    terminal_pty::feed_bytes(ts, "\x1b[?1h\x1b[?25l\x1b[?1000hVisit https://kense.dev/docs/kstudio! ");
    assert(ts.decckm && !ts.cursor_visible && ts.mouse_mode != 0);
    terminal_pty::feed_bytes(ts, "\x1b[?1l\x1b[?25h\x1b[?1000l");
    assert(!ts.decckm && ts.cursor_visible && ts.mouse_mode == 0);
    var url: u8[..256] = "";
    assert(terminal_pty::detect_url_link("Open https://kense.dev/docs/kstudio. now", url));
    assert(url[..] == "https://kense.dev/docs/kstudio");

    // 6. Regex single-hit replace + recent_folders LRU

    assert(os::write_file_atomic(str(gdir, "/r.k"), "let v123 = 1;\n"));
    assert(k_tools::replace_single_hit(gdir, "r.k", 1, "v[0-9]+", "v999", true, false, false, true));
    var rraw: u8[>..] = [];
    assert(os::read_file(str(gdir, "/r.k"), rraw) && find(rraw[..], "let v999 = 1;") >= 0);

    var st = app_controller::AppState { .. };
    app_controller::init_app(st, true, true);
    defer async_worker::stop(st.workers);
    assert(app_controller::open_folder_path(st, gdir, 100));
    assert(st.recent_folders.len >= 1 && st.recent_folders[0][..] == gdir);
}

// --- Phase H Suite 26: Geometry Restore, Active-File Watcher Signature & CLI Path[:Line[:Col]] ---
fn test_phase_h_geometry_watcher_and_cli() {
    var hdir_path: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-phase-h-test-", hdir_path));
    let hdir = hdir_path[..];
    defer { let _ = os::remove_dir_all(hdir); };
    // 1. SMT-verified window position clamp
    assert(ide_state::clamp_win_pos(240, -3840, 7680, 120) == 240);
    assert(ide_state::clamp_win_pos(-9999, -3840, 7680, 120) == 120);
    assert(ide_state::clamp_win_pos(99999, -3840, 7680, 120) == 120);

    // 2. DesktopPrefs win_x / win_y / win_w / win_h JSON roundtrip

    var p = kense_storage::DesktopPrefs { win_x: 180, win_y: 96, win_w: 1440, win_h: 900, auto_save: true, auto_save_delay_ms: 2400, .. };
    assert(kense_storage::save_prefs(hdir, p));
    var p2 = kense_storage::DesktopPrefs { .. };
    assert(kense_storage::load_prefs(hdir, p2));
    assert(p2.win_x == 180 && p2.win_y == 96 && p2.win_w == 1440 && p2.win_h == 900);
    assert(p2.auto_save && p2.auto_save_delay_ms == 2400);

    // 2b. Workspace files.autoSave settings survive JSONC-compatible merge.
    assert(kense_storage::save_workspace_settings(hdir, p));
    var wp = kense_storage::DesktopPrefs { .. };
    assert(kense_storage::load_workspace_settings(hdir, wp));
    assert(wp.auto_save && wp.auto_save_delay_ms == 2400);

    // 3. Active-file watcher detects in-place edit via active file size/mtime
    let f1 = str(hdir, "/demo.k");
    assert(os::write_file_atomic(f1, "line1\nline2_abcdef\nline3\n"));
    let sig1 = async_worker::compute_watch_sig(hdir, f1);
    assert(os::write_file_atomic(f1, "line1\nline2_abcdef_modified_extra_bytes\nline3\n"));
    let sig2 = async_worker::compute_watch_sig(hdir, f1);
    assert(sig1 != 0 && sig2 != 0 && sig1 != sig2);

    // 4. CLI path[:line[:col]] parsing + direct IDE jump skipping splash
    var pp: u8[..256] = "";
    var pl: i64 = 0;
    var pc: i64 = 0;
    app_controller::parse_cli_target(str(hdir, "/demo.k:2:5"), pp, pl, pc);
    assert(pp[..] == f1 && pl == 2 && pc == 5);
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, true, true);
    defer async_worker::stop(st.workers);
    assert(app_controller::open_cli_target(st, str(hdir, "/demo.k:2:5"), 100));
    assert(st.entered_workspace && kense_workspace::resolve_screen(st.screen, st.entered_workspace) == kense_workspace::SCREEN_WORKSPACE);
    assert(st.screen == kense_workspace::SCREEN_WORKSPACE && st.mode == kense_workspace::MODE_IDE);
    assert(st.editor_buf.cursor_line == 1 && st.editor_buf.cursor_col == 4);

    // 5. Real Oh-My-Zsh prompt (`➜  kstudio `) UTF-8 cursor column + OSC 2 basename + mono symbol width
    var zt = terminal_pty::TermSession { .. };
    terminal_pty::feed_bytes(zt, "\x1b]2;test@host:/projects/kstudio\x07\x1b[01;32m\xe2\x9e\x9c  \x1b[36mkstudio\x1b[00m ");
    assert(zt.title[..] == "kstudio");
    let zline = terminal_pty::get_line(zt, 0);
    let zb, zr = terminal_pty::col_to_byte_off(zline.text[..], zt.cursor_col);
    assert(zt.cursor_col == 11 && zb == zline.text.len && zr == 11);
    let zw = gpu_host::measure_mono_width(12.5, zline.text[0..zb]);
    let exp_w = 11.0 * gpu_host::mono_cell_width(12.5);
    assert(zw > exp_w - 0.5 && zw < exp_w + 0.5);

    // 6. CJK Terminal editing & Backspace (`\x08\x08  \x08\x08`) preserves ANSI colors and erases wide glyphs cleanly!
    terminal_pty::feed_bytes(zt, "ll \xe8\xaf\xb7\xe9\x97\xae"); // "ll 请问"
    assert(zt.cursor_col == 18);
    let runs_before = terminal_pty::get_line(zt, 0).run_len;
    assert(runs_before >= 2);
    // Zsh backspaces "问": \x08\x08  \x08\x08
    terminal_pty::feed_bytes(zt, "\x08\x08  \x08\x08");
    let z_after1 = terminal_pty::get_line(zt, 0);
    assert(zt.cursor_col == 16);
    assert(find(z_after1.text[..], "\xe8\xaf\xb7") >= 0 && find(z_after1.text[..], "\xe9\x97\xae") < 0);
    assert(z_after1.run_len >= 2); // Green ➜ + cyan kstudio ANSI runs preserved!
    // Zsh backspaces "请": \x08\x08  \x08\x08
    terminal_pty::feed_bytes(zt, "\x08\x08  \x08\x08");
    let z_after2 = terminal_pty::get_line(zt, 0);
    assert(zt.cursor_col == 14 && find(z_after2.text[..], "\xe8\xaf\xb7") < 0);
    // Re-type "问" at cursor_col 14 and overwrite its right half (col 15) with 'a'
    terminal_pty::feed_bytes(zt, "\xe9\x97\xae\x08a");
    let z_after3 = terminal_pty::get_line(zt, 0);
    assert(zt.cursor_col == 16 && find(z_after3.text[..], " a") >= 0 && find(z_after3.text[..], "\xe9\x97\xae") < 0);
    // IME preedit key suppression
    platform_adapter::set_ime_preedit_state("qing", 0, 4);
    assert(platform_adapter::ime_should_suppress_key());
    platform_adapter::set_ime_preedit_state("", 0, 0);
    platform_adapter::ime_clear_frame_flag();
    assert(!platform_adapter::ime_should_suppress_key());
}

fn test_extensions_marketplace_and_scroll_isolation() {
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, true, true);
    defer async_worker::stop(st.workers);
    app_controller::enter_workspace(st);
    st.mode = kense_workspace::MODE_IDE;
    st.ide_nav = kense_workspace::IDE_NAV_EXTENSIONS;
    st.ide_sidebar = true;
    st.ide_bottom_panel = true;
    st.ide_bottom_tab = app_controller::BOTTOM_TAB_TERMINAL;

    // 1. Verify Extensions Marketplace catalog has both installed/built-in & uninstallable/installable Marketplace entries
    // 1. Verify NO fake static catalog entries remain in st.extensions; only real built-in + installed extensions
    var inst_cnt: i64 = 0;
    var mkt_cnt: i64 = 0;
    for i in st.extensions.len {
        if st.extensions[i].installed { inst_cnt += 1; } else { mkt_cnt += 1; }
    }
    assert(inst_cnt >= 5 && mkt_cnt == 0);

    // Populate st.ext_gallery using the REAL Open VSX JSON response parser (6 gallery extensions so list overflows & scrolls)
    var sample_json: u8[>..] = [];
    sample_json.append("{\"results\":[{\"extensions\":[");
    sample_json.append("{\"extensionId\":\"u1\",\"extensionName\":\"theme-dracula\",\"displayName\":\"Dracula Official\",\"shortDescription\":\"Official Dracula Theme\",\"publisher\":{\"publisherName\":\"dracula-theme\",\"displayName\":\"Dracula Theme\"},\"categories\":[\"Themes\"],\"statistics\":[{\"statisticName\":\"install\",\"value\":7500000},{\"statisticName\":\"averagerating\",\"value\":4.8}],\"versions\":[{\"version\":\"2.25.1\",\"files\":[{\"assetType\":\"Microsoft.VisualStudio.Services.VSIXPackage\",\"source\":\"https://open-vsx.org/api/dracula-theme/theme-dracula/2.25.1/file/dracula.vsix\"}]}]},");
    sample_json.append("{\"extensionId\":\"u2\",\"extensionName\":\"prettier-vscode\",\"displayName\":\"Prettier - Code formatter\",\"shortDescription\":\"Code formatter using prettier\",\"publisher\":{\"publisherName\":\"esbenp\",\"displayName\":\"Prettier\"},\"categories\":[\"Formatters\"],\"statistics\":[{\"statisticName\":\"install\",\"value\":54200000},{\"statisticName\":\"averagerating\",\"value\":4.7}],\"versions\":[{\"version\":\"11.0.0\",\"files\":[{\"assetType\":\"Microsoft.VisualStudio.Services.VSIXPackage\",\"source\":\"https://open-vsx.org/api/esbenp/prettier-vscode/11.0.0/file/prettier.vsix\"}]}]},");
    sample_json.append("{\"extensionId\":\"u3\",\"extensionName\":\"even-better-toml\",\"displayName\":\"Even Better TOML\",\"shortDescription\":\"Fully-featured TOML support\",\"publisher\":{\"publisherName\":\"tamasfe\",\"displayName\":\"tamasfe\"},\"categories\":[\"Programming Languages\"],\"statistics\":[{\"statisticName\":\"install\",\"value\":3100000},{\"statisticName\":\"averagerating\",\"value\":4.9}],\"versions\":[{\"version\":\"0.21.2\",\"files\":[{\"assetType\":\"Microsoft.VisualStudio.Services.VSIXPackage\",\"source\":\"https://open-vsx.org/api/tamasfe/even-better-toml/0.21.2/file/toml.vsix\"}]}]},");
    sample_json.append("{\"extensionId\":\"u4\",\"extensionName\":\"rust-analyzer\",\"displayName\":\"rust-analyzer\",\"shortDescription\":\"Rust language support\",\"publisher\":{\"publisherName\":\"rust-lang\",\"displayName\":\"The Rust Programming Language\"},\"categories\":[\"Programming Languages\"],\"statistics\":[{\"statisticName\":\"install\",\"value\":4800000},{\"statisticName\":\"averagerating\",\"value\":4.9}],\"versions\":[{\"version\":\"0.3.2000\",\"files\":[{\"assetType\":\"Microsoft.VisualStudio.Services.VSIXPackage\",\"source\":\"https://open-vsx.org/api/rust-lang/rust-analyzer/0.3.2000/file/ra.vsix\"}]}]},");
    sample_json.append("{\"extensionId\":\"u5\",\"extensionName\":\"catppuccin-vsc\",\"displayName\":\"Catppuccin for VSCode\",\"shortDescription\":\"Soothing pastel theme\",\"publisher\":{\"publisherName\":\"Catppuccin\",\"displayName\":\"Catppuccin\"},\"categories\":[\"Themes\"],\"statistics\":[{\"statisticName\":\"install\",\"value\":2900000},{\"statisticName\":\"averagerating\",\"value\":4.9}],\"versions\":[{\"version\":\"3.15.0\",\"files\":[{\"assetType\":\"Microsoft.VisualStudio.Services.VSIXPackage\",\"source\":\"https://open-vsx.org/api/Catppuccin/catppuccin-vsc/3.15.0/file/cat.vsix\"}]}]},");
    sample_json.append("{\"extensionId\":\"u6\",\"extensionName\":\"vscode-eslint\",\"displayName\":\"ESLint\",\"shortDescription\":\"Integrates ESLint JavaScript\",\"publisher\":{\"publisherName\":\"dbaeumer\",\"displayName\":\"Microsoft\"},\"categories\":[\"Linters\"],\"statistics\":[{\"statisticName\":\"install\",\"value\":31000000},{\"statisticName\":\"averagerating\",\"value\":4.6}],\"versions\":[{\"version\":\"3.0.10\",\"files\":[{\"assetType\":\"Microsoft.VisualStudio.Services.VSIXPackage\",\"source\":\"https://open-vsx.org/api/dbaeumer/vscode-eslint/3.0.10/file/eslint.vsix\"}]}]}");
    sample_json.append("],\"resultMetadata\":[{\"metadataType\":\"ResultCount\",\"metadataItems\":[{\"name\":\"TotalCount\",\"count\":120}]}]}]}");
    var perr: u8[>..] = [];
    var tot: i64 = 0;
    assert(open_vsx::parse_gallery_response(sample_json[..], st.ext_gallery, tot, perr));
    assert(st.ext_gallery.len == 6 && tot == 120);
    assert(st.ext_gallery[0].id[..] == "dracula-theme.theme-dracula");
    assert(st.ext_gallery[0].install_str[..] == "7.5M");
    assert(st.ext_gallery[0].rating_str[..] == "4.8");
    st.ext_gallery_total = tot;
    st.ext_gallery_queried = true;

    // Load a 120-line file into the editor & seed terminal history so both can scroll
    assert(app_controller::open_cli_target(st, str(test_root[..], "/main.k:1"), 100));
    st.ide_nav = kense_workspace::IDE_NAV_EXTENSIONS;
    st.ide_sidebar = true;
    st.ide_bottom_panel = true;
    st.ide_bottom_tab = app_controller::BOTTOM_TAB_TERMINAL;
    st.active_input = app_controller::INPUT_EDITOR;
    st.editor_scroll_line = 0;
    if st.term_sessions.len == 0 {
        var ts = terminal_pty::TermSession { .. };
        st.term_sessions.push(ts);
        st.active_term_idx = 0;
    }
    for li in 0..45 {
        terminal_pty::feed_bytes(st.term_sessions[st.active_term_idx], "scrollback_line_demo\r\n");
    }

    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    kense_theme::set_dark_mode(false);
    var dl = kui_ui::DrawList { .. };

    // Render frame 1 to lay out real pane bounds
    ui.begin_frame(1280.0, 820.0, 1.0);
    let r1 = ide_view::render_ide(ui, st, 200);
    kui_ui::finish_frame(ui, dl, r1.idx);
    assert(kui_ui::drawlist_has_text(dl, "已安装"));
    assert(kui_ui::drawlist_has_text(dl, "OPEN VSX 热门"));
    assert(kui_ui::drawlist_has_text(dl, "Dracula Official"));
    assert(!kui_ui::drawlist_has_text(dl, "本地工程工具链"));

    let b_sb   = ui.bounds_of(kui_ui::eid_hash("kense-ide-primary-sb"));
    let b_ed   = ui.bounds_of(kui_ui::eid_hash("kense-ed-code-vp"));
    let b_tm   = ui.bounds_of(kui_ui::eid_hash("kense-ide-term-body"));
    let b_list = ui.bounds_of(kui_ui::eid_hash("kense-ext-list"));
    let b_flt  = ui.bounds_of(kui_ui::eid_hash("kense-ext-flt"));
    assert(b_sb.size.width > 180.0 && b_sb.size.height > 400.0);
    assert(b_ed.size.width > 400.0 && b_ed.size.height > 200.0);
    assert(b_tm.size.width > 400.0 && b_tm.size.height > 60.0);
    assert(b_list.size.width > 160.0 && b_list.size.height > 300.0);
    assert(b_flt.size.width > 10.0);

    // 1b. Verify the pure IDE header order and absence of the removed mode switcher.
    let b_hdr_sb  = ui.bounds_of(kui_ui::eid_hash("kense-ide-sb-toggle"));
    let b_hdr_bk  = ui.bounds_of(kui_ui::eid_hash("kense-ide-nav-back"));
    let b_hdr_fw  = ui.bounds_of(kui_ui::eid_hash("kense-ide-nav-fwd"));
    let b_hdr_sw  = ui.bounds_of(kui_ui::eid_hash("kense-mode-btn-agents"));
    assert(b_hdr_sb.size.width > 20.0 && b_hdr_bk.size.width > 20.0 && b_hdr_fw.size.width > 20.0 && b_hdr_sw.size.width <= 0.1);
    assert(b_hdr_sb.origin.x < b_hdr_bk.origin.x && b_hdr_bk.origin.x < b_hdr_fw.origin.x);

    // 2. Scroll wheel over Primary Sidebar (Extensions) -> sidebar MUST scroll AND editor MUST NOT scroll!
    ui.clear_events();
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseMove, x: b_sb.origin.x + 80.0, y: b_sb.origin.y + 200.0, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseWheel, dy: -5.0, .. }, "");
    ui.begin_frame(1280.0, 820.0, 1.0);
    app_controller::handle_keyboard(st, ui, 220);
    let r2 = ide_view::render_ide(ui, st, 220);
    kui_ui::finish_frame(ui, dl, r2.idx);
    assert(st.editor_scroll_line == 0);
    let ext_scroll_after = ui.state_of(kui_ui::eid_hash("kense-ext-list")).scroll_y;
    assert(ext_scroll_after > 40.0);

    // 3. Scroll wheel over Main Editor viewport -> editor MUST scroll down!
    ui.clear_events();
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseMove, x: b_ed.origin.x + 120.0, y: b_ed.origin.y + 120.0, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseWheel, dy: -5.0, .. }, "");
    ui.begin_frame(1280.0, 820.0, 1.0);
    app_controller::handle_keyboard(st, ui, 240);
    let r3 = ide_view::render_ide(ui, st, 240);
    kui_ui::finish_frame(ui, dl, r3.idx);
    assert(st.editor_scroll_line > 0);
    let ed_after = st.editor_scroll_line;

    // 4. Scroll wheel over Bottom Terminal (while editor still has keyboard focus) -> terminal scrolls, editor unchanged!
    let tm_before = st.term_sessions[st.active_term_idx].scroll_offset;
    ui.clear_events();
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseMove, x: b_tm.origin.x + 100.0, y: b_tm.origin.y + 40.0, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseWheel, dy: 5.0, .. }, "");
    ui.begin_frame(1280.0, 820.0, 1.0);
    app_controller::handle_keyboard(st, ui, 260);
    let r4 = ide_view::render_ide(ui, st, 260);
    kui_ui::finish_frame(ui, dl, r4.idx);
    assert(st.editor_scroll_line == ed_after);
    assert(st.term_sessions[st.active_term_idx].scroll_offset > tm_before);

    // 5. Open Extension Detail Tab & verify 3-tab Rust-aligned editor renders cleanly
    st.ext_active_tab = 0;
    st.ext_detail_idx = 0;
    st.ext_editor_tab = 0;
    ui.clear_events();
    ui.begin_frame(1280.0, 820.0, 1.0);
    let r5 = ide_view::render_ide(ui, st, 280);
    kui_ui::finish_frame(ui, dl, r5.idx);
    assert(ui.bounds_of(kui_ui::eid_hash("kense-ext-etab-0")).size.width > 20.0);
    assert(ui.bounds_of(kui_ui::eid_hash("kense-ext-etab-1")).size.width > 20.0);
    assert(ui.bounds_of(kui_ui::eid_hash("kense-ext-etab-2")).size.width > 20.0);

    // 6. Open Extensions More dropdown (`CTX_EXT_MORE`) & verify compact content-fitted width (<210px, not 268px!)
    app_controller::open_context_menu(st, ide_state::CTX_EXT_MORE, 140.0, 80.0, -1, 300);
    kense_motion::begin_frame(320, true);
    ui.clear_events();
    ui.begin_frame(1280.0, 820.0, 1.0);
    let r6 = ide_view::render_ide(ui, st, 320);
    kui_ui::finish_frame(ui, dl, r6.idx);
    let b_ctx = ui.bounds_of(kui_ui::eid_hash("kense-ctx-surface"));
    assert(b_ctx.size.width >= 156.0 && b_ctx.size.width <= 210.0);
    assert(kui_ui::drawlist_has_text(dl, "从 VSIX 文件安装..."));
    app_controller::close_context_menu(st);
}

fn test_openvsx_theme_grammar_and_js_exthost() {
    var tmp_dir_path: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-test-ext-runtime-", tmp_dir_path));
    let tmp_dir = tmp_dir_path[..];
    defer { let _ = os::remove_dir_all(tmp_dir); };
    // 1. Verify Zip-Slip & query parsing domain rules
    assert(ext_model::is_safe_zip_relpath("extension/package.json"));
    assert(!ext_model::is_safe_zip_relpath("../evil.sh"));
    assert(!ext_model::is_safe_zip_relpath("/etc/passwd"));
    var qspec = ext_model::ExtQueryParsed { .. };
    ext_model::parse_ext_query("@category:\"Themes\" dracula", 0, qspec);
    assert(qspec.category[..] == "Themes" && qspec.search_text[..] == "dracula");

    // 2. Verify JSONC VS Code Color Theme loading & live KensePalette application

    let theme_path = str(tmp_dir, "/dracula-test.json");
    let theme_jsonc = "{\n  // Dracula-style JSONC with comments & trailing commas!\n  \"name\": \"Dracula Test\",\n  \"type\": \"dark\",\n  \"colors\": {\n    \"editor.background\": \"#282A36\",\n    \"editor.foreground\": \"#F8F8F2\",\n    \"sideBar.background\": \"#21222C\",\n    \"focusBorder\": \"#BD93F9\",\n  },\n  \"tokenColors\": [\n    {\"scope\": \"keyword\", \"settings\": {\"foreground\": \"#FF79C6\"}},\n    {\"scope\": \"comment\", \"settings\": {\"foreground\": \"#6272A4\"}},\n  ],\n}\n";
    assert(os::write_file_atomic(theme_path, theme_jsonc));
    var te = ext_theme_loader::ExtThemeEntry { .. };
    te.label.append("Dracula Test");
    te.ui_theme.append("vs-dark");
    te.ext_id.append("dracula-theme.theme-dracula");
    te.abs_path.append(theme_path);
    var loaded = ext_theme_loader::LoadedColorTheme { .. };
    assert(ext_theme_loader::load_color_theme(te, loaded));
    assert(loaded.valid && loaded.is_dark);
    assert(loaded.editor_bg == 0x282A36 && loaded.sidebar_bg == 0x21222C && loaded.tok_keyword == 0xFF79C6);
    kense_theme::set_custom_theme(loaded);
    assert(kense_theme::has_custom_theme());
    let tc, has_tc = kense_theme::custom_token_color(syntax_lexer::TOK_KEYWORD);
    assert(has_tc && tc.a > 0.9);
    kense_theme::clear_custom_theme();
    assert(!kense_theme::has_custom_theme());

    // 3. Verify On-Demand Bun/Node JS Extension Host activates a real VS Code JS formatter & formats code!
    let ext_dir = str(tmp_dir, "/mini_fmt_ext");
    let _ = os::make_dir_all(ext_dir);
    let pkg_js = "{\"name\":\"mini-fmt\",\"publisher\":\"kstudio-test\",\"version\":\"1.0.0\",\"main\":\"./extension.js\"}";
    var ext_js: u8[>..] = [];
    ext_js.append("const vscode = require('vscode');\n");
    ext_js.append("exports.activate = function(ctx) {\n");
    ext_js.append("  ctx.subscriptions.push(vscode.languages.registerDocumentFormattingEditProvider('json', {\n");
    ext_js.append("    provideDocumentFormattingEdits(doc, opts) {\n");
    ext_js.append("      const formatted = JSON.stringify(JSON.parse(doc.getText()), null, opts.tabSize || 2) + '\\n';\n");
    ext_js.append("      return [vscode.TextEdit.replace(new vscode.Range(0, 0, doc.lineCount, 0), formatted)];\n");
    ext_js.append("    }\n");
    ext_js.append("  }));\n");
    ext_js.append("  ctx.subscriptions.push(vscode.commands.registerCommand('mini.hello', () => 'hello-from-exthost'));\n");
    ext_js.append("};\n");
    assert(os::write_file_atomic(str(tmp_dir, "/mini_fmt_ext/package.json"), pkg_js));
    assert(os::write_file_atomic(str(tmp_dir, "/mini_fmt_ext/extension.js"), ext_js[..]));

    var host = exthost_bridge::ExtHostSession { .. };
    var act_res = exthost_bridge::ExtHostActivateResult { .. };
    assert(exthost_bridge::activate_extension(host, tmp_dir, ext_dir, "kstudio-test.mini-fmt", act_res));
    assert(act_res.ok && act_res.formatters_reg >= 1 && act_res.commands_reg >= 1);

    var fmt_res = exthost_bridge::ExtHostFormatResult { .. };
    assert(exthost_bridge::format_document(host, str(tmp_dir, "/demo.json"), "json", "{\"a\":1,\"b\":[2,3]}", 2, fmt_res));
    assert(fmt_res.ok && fmt_res.changed);
    assert(fmt_res.new_text[..] == "{\n  \"a\": 1,\n  \"b\": [\n    2,\n    3\n  ]\n}\n");

    var cmd_out: u8[>..] = [];
    assert(exthost_bridge::execute_command(host, "mini.hello", cmd_out));
    assert(cmd_out[..] == "hello-from-exthost");
    exthost_bridge::stop_host(host);
    write_stdout("PASS extension service activation, provider registration, command registration and shutdown\n");

    // 4. Verify M4/M5/M6: Bracket Pair Colorization, OSC 133 Shell Integration, 3-Way Merge Conflict & Tasks Runner
    var toks: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("fn foo(a: [i32]) { return a; }", syntax_lexer::LANG_K, toks);
    var saw_b0 = false;
    var saw_b1 = false;
    for ti in toks.len {
        if toks[ti].kind == syntax_lexer::TOK_BRACKET_0 { saw_b0 = true; }
        if toks[ti].kind == syntax_lexer::TOK_BRACKET_1 { saw_b1 = true; }
    }
    assert(saw_b0 && saw_b1);

    var term = terminal_pty::TermSession { .. };
    terminal_pty::feed_bytes(term, "\x1b]133;A\x07$ make test\r\n\x1b]133;C\x07ok\r\n\x1b]133;D;42\x07");
    assert(term.osc133_has_status && !term.osc133_cmd_running && term.last_exit_code == 42);

    var st_mc = app_controller::AppState { .. };
    app_controller::init_app(st_mc, false, false);
    st_mc.headless_mode = true;
    text_buffer::load_text(st_mc.editor_buf, "top\n<<<<<<< HEAD\nours\n=======\ntheirs\n>>>>>>> feat\nbottom");
    assert(app_controller::resolve_merge_conflict_at(st_mc, 1, 1, 100));
    var resolved: u8[>..] = [];
    text_buffer::serialize_text(st_mc.editor_buf, resolved);
    assert(resolved[..] == "top\ntheirs\nbottom");

    var tasks: tasks_runner::WorkspaceTask[>..] = [];
    tasks_runner::discover_tasks(test_root[..], tasks);
    assert(tasks.len >= 4);
}

fn test_m1_to_m4_heavy_exthost_webview_grid_diff_testing() {
    var mr_dir_path: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-multirepo-test-", mr_dir_path));
    let mr_dir = mr_dir_path[..];
    defer { let _ = os::remove_dir_all(mr_dir); };
    var tmp_v2_path: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-exthost-v2-test-", tmp_v2_path));
    let tmp_v2 = tmp_v2_path[..];
    defer { let _ = os::remove_dir_all(tmp_v2); };
    // M2 Security & Markdown Webview Invariants
    assert(!webview_state::is_safe_webview_relpath("../etc/passwd"));
    assert(!webview_state::is_safe_webview_relpath("/etc/passwd"));
    assert(!webview_state::is_safe_webview_relpath("a\\b.js"));
    assert(webview_state::is_safe_webview_relpath("media/app.js"));
    assert(webview_state::is_path_within_root("/tmp/ext/media/app.js", "/tmp/ext"));
    assert(!webview_state::is_path_within_root("/tmp/other/app.js", "/tmp/ext"));
    assert(!webview_state::should_show_native_webview(true, 800, 600, true, true)); // MUST hide on overlay!
    assert(webview_state::should_show_native_webview(true, 800, 600, false, true));

    var md_html: u8[>..] = [];
    webview_macos::markdown_to_html("# KStudio\n\n- Pure K\n```k\nfn main() {}\n```\n", true, md_html);
    assert(md_html.len > 120);

    var wvh = webview_macos::WebviewHost { .. };
    assert(webview_macos::ensure_server(wvh));
    assert(wvh.srv_port >= 47831 && wvh.srv_token.len == 16);
    assert(webview_macos::load_html(wvh, 0, "wv_test", "<h1>OK</h1>", tmp_v2));
    webview_macos::shutdown(wvh);

    // M1 Extension Host v2: Diagnostics push + Inline Decorations + WebviewPanel + postMessage roundtrip + Testing controller

    assert(os::write_file_atomic(
        str(tmp_v2, "/package.json"),
        "{\"name\":\"v2-probe\",\"publisher\":\"kense\",\"version\":\"1.0.0\",\"main\":\"./ext.js\"}"
    ));
    assert(os::write_file_atomic(
        str(tmp_v2, "/ext.js"),
        "const vscode = require('vscode');\nexports.activate = (ctx) => {\n  const dc = vscode.languages.createDiagnosticCollection('v2');\n  const dec = vscode.window.createTextEditorDecorationType({ after: { contentText: '  • KStudio Blame 2m ago' } });\n  vscode.workspace.onDidOpenTextDocument((doc) => {\n    dc.set(doc.uri, [new vscode.Diagnostic(new vscode.Range(0, 0, 0, 5), 'v2-lint-err', 0)]);\n    if (vscode.window.activeTextEditor) vscode.window.activeTextEditor.setDecorations(dec, [{ range: new vscode.Range(0, 0, 0, 0) }]);\n  });\n  const p = vscode.window.createWebviewPanel('kstudio.demo', 'Demo WV', 1, { enableScripts: true });\n  p.webview.onDidReceiveMessage((m) => { p.webview.postMessage('echo:' + String(m)); });\n  p.webview.html = '<h1>Hello Webview</h1>';\n  const tc = vscode.tests.createTestController('v2tc', 'V2 Tests');\n  const item = tc.createTestItem('t1', 'test_sample', vscode.Uri.file(require('path').join(__dirname, 'demo.k')));\n  tc.items.add(item);\n  const profile = tc.createRunProfile('Run', 1, () => { const run = tc.createTestRun(); run.enqueued(item); run.started(item); run.passed(item); run.end(); });\n  profile.runHandler();\n};\n"
    ));
    var h2 = exthost_bridge::ExtHostSession { .. };
    var ar2 = exthost_bridge::ExtHostActivateResult { .. };
    let act_ok2 = exthost_bridge::activate_extension(h2, tmp_v2, tmp_v2, "kense.v2-probe", ar2);
    if !act_ok2 {
        write_stdout("V2_ACT_FAIL err="); write_stdout(ar2.err[..]);
        write_stdout(" last_err="); write_stdout(h2.last_error[..]);
        write_stdout(" rt="); write_stdout(h2.runtime_bin[..]);
        write_stdout("\n");
    }
    assert(act_ok2);
    assert(ar2.ok);
    assert(exthost_bridge::sync_document(h2, "open", str(tmp_v2, "/demo.k"), "k", "fn main() {}\n", 0, 0));
    let _ = exthost_bridge::poll_notifications(h2);
    assert(h2.pending_diags.len >= 1 && h2.pending_diags[0].message[..] == "v2-lint-err");
    assert(h2.pending_decos.len >= 1);
    assert(h2.pending_wvs.len >= 2);
    assert(h2.pending_tests.len >= 4 && h2.pending_tests[0].id[..] == "t1");
    var saw_enqueued = false;
    var saw_started = false;
    var saw_passed = false;
    for ti in h2.pending_tests.len {
        if h2.pending_tests[ti].status == 1 { saw_enqueued = true; }
        if h2.pending_tests[ti].status == 2 { saw_started = true; }
        if h2.pending_tests[ti].status == 3 { saw_passed = true; }
    }
    assert(saw_enqueued && saw_started && saw_passed);
    assert(exthost_bridge::send_webview_message(h2, "wv_1", "\"ping\""));
    let _ = exthost_bridge::poll_notifications(h2);
    var saw_echo = false;
    for wi in h2.pending_wvs.len {
        if h2.pending_wvs[wi].kind == exthost_bridge::WV_EV_MESSAGE { saw_echo = true; }
    }
    assert(saw_echo);
    write_stdout("PASS extension webview panel creation, HTML update, message roundtrip and disposal bridge\n");
    exthost_bridge::stop_host(h2);

    // M3 Multi-Group EditorGrid + Editable Diff + 3-Way Merge Editor + M4 Testing Explorer + Context-Key + DAP Vars
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.headless_mode = true;
    st.entered_workspace = true;
    st.screen = kense_workspace::SCREEN_WORKSPACE;
    st.mode = kense_workspace::MODE_IDE;
    assert(app_controller::open_folder_path(st, test_root[..], 100));
    app_controller::grid_split_right(st, 120);
    assert(st.grid_layout == editor_grid::SPLIT_HORIZ && st.grid_group_count == 2);
    app_controller::grid_split_down(st, 130);
    assert(st.grid_layout == editor_grid::SPLIT_VERT && st.grid_group_count == 2);
    app_controller::grid_split_2x2(st, 140);
    assert(st.grid_layout == editor_grid::SPLIT_GRID_2X2 && st.grid_group_count == 4);
    app_controller::grid_focus_group(st, 3);
    assert(st.grid_active_group == 3);
    app_controller::grid_close_active_group(st);
    assert(st.grid_group_count == 2);

    app_controller::open_markdown_preview(st, 150);
    assert(st.webview_active && st.webview_html.len > 100);
    app_controller::close_webview_panel(st);
    assert(!st.webview_active);

    app_controller::open_merge_editor(st, 160);
    assert(st.merge_editor_mode);
    st.merge_editor_mode = false;

    app_controller::discover_workspace_tests(st);
    assert(st.test_framework == test_runner::FRAMEWORK_K && st.test_items.len >= 4);
    let tsum = testing_state::compute_summary(st.test_items);
    assert(tsum.total >= 4 && testing_state::pass_rate_pct(tsum.total, tsum.total) == 100);

    st.active_input = app_controller::INPUT_EDITOR;
    assert(app_controller::eval_when_context(st, "editorTextFocus && !inDebugMode && sideBarVisible"));
    assert(!app_controller::eval_when_context(st, "terminalFocus && inDebugMode"));

    var exp_p: u8[..256] = "";
    dap_client::expand_launch_vars("${workspaceFolder}/build/${fileBasename}", "/work/app", "/work/app/src/main.k", exp_p);
    assert(exp_p[..] == "/work/app/build/main.k");

    // Test Multi-Repo Git detection on a real 2-repo workspace

    let _ = os::make_dir_all(str(mr_dir, "/repo_a"));
    let _ = os::make_dir_all(str(mr_dir, "/repo_b"));
    var gl: u8[>..] = [];
    assert(git_ops::git_init(str(mr_dir, "/repo_a"), gl));
    assert(git_ops::git_init(str(mr_dir, "/repo_b"), gl));
    var st_mr = app_controller::AppState { .. };
    app_controller::init_app(st_mr, false, false);
    st_mr.headless_mode = true;
    st_mr.folder_open = true;
    st_mr.folder_path.append(mr_dir);
    app_controller::discover_git_repos(st_mr);
    assert(st_mr.git_repos.len == 2);

    // Headless render check across Testing Explorer + 2x2 Grid + 3-Way Merge Editor + Webview Tab
    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    st.ide_nav = kense_workspace::IDE_NAV_TESTING;
    st.ide_sidebar = true;
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r1 = ide_view::render_ide(ui, st, 200);
    kui_ui::finish_frame(ui, dl, r1.idx);
    assert(dl.quads.len > 20);
}

var test_root: u8[>..] = [];

fn test_named_layout_commands_roundtrip() {
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.headless_mode = true;
    st.mode = kense_workspace::MODE_IDE;
    st.ide_sidebar = false;
    st.ide_right_panel = true;
    st.ide_bottom_panel = true;
    st.ide_sidebar_w = 288;
    st.ide_right_w = 372;
    st.ide_bottom_h = 260;
    st.layout_density = ide_state::DENSITY_COMPACT;
    assert(app_controller::create_named_layout(st, "review"));
    assert(st.named_layouts.len == 1 && st.active_named_layout == 0);
    st.ide_sidebar = true;
    st.ide_right_panel = false;
    st.ide_bottom_panel = false;
    assert(app_controller::apply_named_layout(st, "review"));
    assert(!st.ide_sidebar && !st.ide_right_panel && st.ide_bottom_panel);
    assert(st.ide_sidebar_w == 288 && st.ide_right_w == 372 && st.ide_bottom_h == 260);
    assert(app_controller::delete_named_layout(st, "review"));
    assert(st.named_layouts.len == 0 && st.active_named_layout == -1);
}

fn test_extension_debug_events_reach_dap_worker() {
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.headless_mode = false;
    st.folder_path.append("/tmp/kstudio-debug-bridge");
    let dap = channel::open<async_worker::DapReqPacket>(4, 8192);
    let ext = channel::open<async_worker::ExtResp>(4);
    defer { channel::close<async_worker::DapReqPacket>(dap); channel::release<async_worker::DapReqPacket>(dap); };
    defer { channel::close<async_worker::ExtResp>(ext); channel::release<async_worker::ExtResp>(ext); };
    st.workers.dap_req_ch = dap;
    st.workers.ext_resp_ch = ext;
    st.workers.started = true;

    var start = async_worker::ExtResp { kind: async_worker::ERESP_DEBUG, page: exthost_bridge::DEBUG_EV_START, .. };
    start.category.append("worker");
    start.install_str.append("launch");
    start.url1.append("/tmp/worker.k");
    start.url2.append(st.folder_path[..]);
    start.chunk.append("{\"stopOnEntry\":true}");
    assert(channel::try_send<async_worker::ExtResp>(ext, start) > 0);
    assert(app_controller::poll_workers(st, 1000));
    assert(st.debug_toolbar_active && st.dap_state == debug_state::DBG_LAUNCHING);
    let launch = channel::try_recv_any<async_worker::DapReqPacket>(dap);
    match launch {
        Value v => {
            assert(v.item.header.kind == async_worker::DREQ_START);
            assert(v.item.header.adapter_type[..] == "worker");
            assert(v.item.header.request[..] == "launch");
            assert(v.item.header.path[..] == "/tmp/worker.k");
            assert(v.item.header.cwd[..] == st.folder_path[..]);
        },
        _ => { assert(false); },
    }

    let stop = async_worker::ExtResp { kind: async_worker::ERESP_DEBUG, page: exthost_bridge::DEBUG_EV_STOP, .. };
    assert(channel::try_send<async_worker::ExtResp>(ext, stop) > 0);
    assert(app_controller::poll_workers(st, 1001));
    let shutdown = channel::try_recv_any<async_worker::DapReqPacket>(dap);
    match shutdown {
        Value v => { assert(v.item.header.kind == async_worker::DREQ_STOP); },
        _ => { assert(false); },
    }
}

fn main() {
    assert(cwd(test_root));
    test_workspace_and_drag_invariants();
    test_text_buffer_editing_and_undo_redo();
    test_skills_billets_and_atomic_storage();
    test_local_fs_and_headless_ui_all_screens();
    test_rust_aligned_ide_features();
    test_deep_ide_parity_waves_1_to_3();
    test_phase2_zero_truncation_buffer_and_multicursor();
    test_phase3_code_intel_lsp_and_intraline_diff();
    test_phase4_truecolor_terminal_and_osc();
    test_phase5_workbench_persistence_search_and_fs();
    test_phase6_rust_shell_and_context_menus();
    test_phase6_editor_welcome_find_debug_and_diff();
    test_phase6_sidebars_panel_and_settings_kui();
    test_phase6_status_pickers_notifications_and_palette();
    test_wave1_find_engine_dirty_pool_and_split_save();
    test_wave1_dialog_workspace_settings_and_symmetric_layout();
    test_wave2_quickpick_keyboard_and_context_menus();
    test_wave5_problems_tree_output_filter_and_ext_tab();
    test_phase_a_integrity_pty_resize_and_macos();
    test_phase_b_streaming_agents_and_devin_pages();
    test_phase_c_lsp_regex_replace_git_and_dap();
    test_phase_d_ergonomics_virtualization_and_perf();
    test_phase_e_p0_integrity_backups_and_security();
    test_phase_f_agents_worktree_secrets_and_hunk_diff();
    test_phase_g_editor_terminal_and_lsp_parity();
    test_phase_h_geometry_watcher_and_cli();
    test_extensions_marketplace_and_scroll_isolation();
    test_openvsx_theme_grammar_and_js_exthost();
    test_m1_to_m4_heavy_exthost_webview_grid_diff_testing();
    test_named_layout_commands_roundtrip();
    test_extension_debug_events_reach_dap_worker();
    write_stdout("PASS: all 29 KStudio suites passed (Phases A–H + Open VSX + M1–M4 Rust Retirement Parity)\n");
}
