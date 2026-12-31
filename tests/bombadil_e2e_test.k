// KStudio Bombadil LTL Autonomous Property-Based E2E Test Suite.
// Driven by SMT-verified `bombadil_ltl` (Always, EventuallyWithin, Implies, ddmin counterexample shrinking).
//
// Modes:
//   1. Default (offline): 10 seeds x 400 steps = 4,000 real KUI+KGPUI frames checking 12 LTL properties
//      plus ddmin counterexample shrinker self-check.
//   2. Live Open VSX (`KSTUDIO_LIVE_OPENVSX=1`): queries REAL https://open-vsx.org/vscode/gallery/extensionquery,
//      downloads & validates real `.vsix` packages (Dracula Theme, Even Better TOML, Prettier), applies live
//      theme & grammar & activates the on-demand JS Extension Host to format real code, then cleanly uninstalls.

import std;
import os;
import time;
import kgpui;
import kui;
import kstudio from "..";
import kstudio.src.domain.workspace;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.syntax_lexer;
import kstudio.src.domain.ext_model;
import kstudio.src.domain.bombadil_ltl;
import kstudio.src.domain.webview_state;
import kstudio.src.infrastructure.open_vsx;
import kstudio.src.infrastructure.ext_registry;
import kstudio.src.infrastructure.ext_declarative;
import kstudio.src.infrastructure.ext_theme_loader;
import kstudio.src.infrastructure.exthost_bridge;
import kstudio.src.infrastructure.terminal_pty;
import kstudio.src.application.app_controller;
import kstudio.src.interfaces.theme;
import kstudio.src.interfaces.motion;
import kstudio.src.interfaces.agents_view;
import kstudio.src.interfaces.ide_view;

const ACT_SWITCH_MODE:       i32 = 0;
const ACT_NAV_EXPLORER:      i32 = 1;
const ACT_NAV_SEARCH:        i32 = 2;
const ACT_NAV_SCM:           i32 = 3;
const ACT_NAV_DEBUG:         i32 = 4;
const ACT_NAV_EXTENSIONS:    i32 = 5;
const ACT_TOGGLE_SIDEBAR:    i32 = 6;
const ACT_TOGGLE_BOTTOM:     i32 = 7;
const ACT_CYCLE_BOTTOM_TAB:  i32 = 8;
const ACT_TOGGLE_THEME:      i32 = 9;
const ACT_OPEN_PALETTE:      i32 = 10;
const ACT_ESC_DISMISS:       i32 = 11;
const ACT_TOGGLE_SPLIT:      i32 = 12;
const ACT_TOGGLE_SETTINGS:   i32 = 13;
const ACT_WHEEL_SIDEBAR:     i32 = 14;
const ACT_WHEEL_EDITOR:      i32 = 15;
const ACT_TYPE_AND_UNDO:     i32 = 16;
const ACT_RESIZE_PANES:      i32 = 17;
const ACT_OPEN_EXT_DETAIL:   i32 = 18;
const ACT_COUNT:             i32 = 19;

struct LtlSuiteReport {
    total_steps:          i64  = 0,
    total_frames:         i64  = 0,
    violated:             bool = false,
    failed_prop:          u8[..128] = "",
    palette_liveness_ok:  i64  = 0,
    theme_liveness_ok:    i64  = 0,
    scroll_checks_ok:     i64  = 0,
}

fn set_fail(rep: LtlSuiteReport&, name: const u8[:]) {
    if !rep.violated {
        rep.violated = true;
        rep.failed_prop.clear();
        let n = if name.len > 128 { 128 } else { name.len };
        if n > 0 { rep.failed_prop.append(name[0..n]); }
    }
}

fn render_one_frame(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, now_ms: i64) {
    kense_motion::begin_frame(now_ms, true);
    if st.active_color_theme.valid {
        kense_theme::set_custom_theme(st.active_color_theme);
    } else {
        kense_theme::clear_custom_theme();
    }
    kense_theme::set_dark_mode(st.dark);
    ui.begin_frame(1280.0, 820.0, 1.0);
    app_controller::handle_keyboard(st, ui, now_ms);
    let root = if st.mode == kense_workspace::MODE_IDE {
        ide_view::render_ide(ui, st, now_ms)
    } else {
        agents_view::render_agents(ui, st, now_ms)
    };
    kui_ui::finish_frame(ui, dl, root.idx);
}

fn execute_action(st: app_controller::AppState&, ui: kui_ui::Ui&, dl: kui_ui::DrawList&, act: i32, step_i: i64, now_ms: i64,
                  rep: LtlSuiteReport&, mon_pal: bombadil_ltl::ObligationMonitor&, mon_thm: bombadil_ltl::ObligationMonitor&) {
    ui.clear_events();
    var pal_triggered = false;
    var thm_triggered = false;

    if act == ACT_SWITCH_MODE {
        st.mode = kense_workspace::toggle_workspace_mode(st.mode);
    } else if act == ACT_NAV_EXPLORER {
        st.mode = kense_workspace::MODE_IDE; st.ide_nav = kense_workspace::IDE_NAV_EXPLORER; st.ide_sidebar = true;
    } else if act == ACT_NAV_SEARCH {
        st.mode = kense_workspace::MODE_IDE; st.ide_nav = kense_workspace::IDE_NAV_SEARCH; st.ide_sidebar = true;
    } else if act == ACT_NAV_SCM {
        st.mode = kense_workspace::MODE_IDE; st.ide_nav = kense_workspace::IDE_NAV_SCM; st.ide_sidebar = true;
    } else if act == ACT_NAV_DEBUG {
        st.mode = kense_workspace::MODE_IDE; st.ide_nav = kense_workspace::IDE_NAV_DEBUG; st.ide_sidebar = true;
    } else if act == ACT_NAV_EXTENSIONS {
        st.mode = kense_workspace::MODE_IDE; st.ide_nav = kense_workspace::IDE_NAV_EXTENSIONS; st.ide_sidebar = true;
    } else if act == ACT_TOGGLE_SIDEBAR {
        st.ide_sidebar = !st.ide_sidebar;
    } else if act == ACT_TOGGLE_BOTTOM {
        st.ide_bottom_panel = !st.ide_bottom_panel;
    } else if act == ACT_CYCLE_BOTTOM_TAB {
        st.ide_bottom_panel = true;
        st.ide_bottom_tab = (st.ide_bottom_tab + 1) % 4;
    } else if act == ACT_TOGGLE_THEME {
        st.dark = !st.dark;
        thm_triggered = true;
    } else if act == ACT_OPEN_PALETTE {
        st.quick_open_visible = true;
        st.qp_mode = ide_state::QP_FILES;
        st.active_input = app_controller::INPUT_QUICK_SEARCH;
        pal_triggered = true;
    } else if act == ACT_ESC_DISMISS {
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, .. }, "Escape");
    } else if act == ACT_TOGGLE_SPLIT {
        st.mode = kense_workspace::MODE_IDE;
        st.split_editor = !st.split_editor;
    } else if act == ACT_TOGGLE_SETTINGS {
        st.mode = kense_workspace::MODE_IDE;
        st.settings_mode = if st.settings_mode == ide_state::SETTINGS_CLOSED { ide_state::SETTINGS_TAB } else { ide_state::SETTINGS_CLOSED };
    } else if act == ACT_WHEEL_SIDEBAR {
        if st.mode == kense_workspace::MODE_IDE && st.ide_sidebar {
            let b_sb = ui.bounds_of(kui_ui::eid_hash("kense-ide-primary-sb"));
            if b_sb.size.width > 40.0 && b_sb.size.height > 80.0 {
                let before_ed = st.editor_scroll_line;
                ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseMove, x: b_sb.origin.x + 40.0, y: b_sb.origin.y + 120.0, .. }, "");
                ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseWheel, dy: -4.0, .. }, "");
                render_one_frame(ui, st, dl, now_ms);
                rep.total_frames += 1;
                if st.editor_scroll_line != before_ed {
                    set_fail(rep, "G(scroll_isolation_invariant): sidebar wheel mutated editor_scroll_line");
                } else {
                    rep.scroll_checks_ok += 1;
                }
                return;
            }
        }
    } else if act == ACT_WHEEL_EDITOR {
        if st.mode == kense_workspace::MODE_IDE && st.settings_mode == ide_state::SETTINGS_CLOSED && st.ext_active_tab < 0 {
            let b_ed = ui.bounds_of(kui_ui::eid_hash("kense-ed-code-vp"));
            if b_ed.size.width > 120.0 && b_ed.size.height > 120.0 {
                let blocked = st.quick_open_visible || st.ctx_kind != ide_state::CTX_NONE;
                let before_ed = st.editor_scroll_line;
                ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseMove, x: b_ed.origin.x + 80.0, y: b_ed.origin.y + 80.0, .. }, "");
                ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseWheel, dy: -3.0, .. }, "");
                render_one_frame(ui, st, dl, now_ms);
                rep.total_frames += 1;
                if blocked && st.editor_scroll_line != before_ed {
                    set_fail(rep, "G(overlay_scroll_isolation): wheel scrolled editor beneath overlay");
                }
                return;
            }
        }
    } else if act == ACT_TYPE_AND_UNDO {
        if st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len {
            let before_lines = st.editor_buf.lines.len;
            text_buffer::begin_undo_group(st.editor_buf);
            text_buffer::insert_codepoint(st.editor_buf, 'x');
            text_buffer::end_undo_group(st.editor_buf);
            let _ = text_buffer::undo(st.editor_buf);
            if st.editor_buf.lines.len != before_lines {
                set_fail(rep, "G(editor_undo_roundtrip)");
            }
        }
    } else if act == ACT_RESIZE_PANES {
        st.ide_sidebar_w = kense_workspace::clamp_sidebar_width(160 + ((step_i * 37) % 420), 1280);
        st.ide_bottom_h = kense_workspace::clamp_bottom_panel_height(80 + ((step_i * 53) % 520), 820);
    } else if act == ACT_OPEN_EXT_DETAIL {
        if st.extensions.len > 0 {
            if st.ext_active_tab >= 0 {
                st.ext_active_tab = -1;
            } else {
                app_controller::open_installed_ext_detail(st, 0);
            }
        }
    }

    // If palette was opened, also guarantee we eventually dismiss within deadline
    render_one_frame(ui, st, dl, now_ms);
    rep.total_frames += 1;
    if pal_triggered && st.quick_open_visible {
        ui.clear_events();
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, .. }, "Escape");
        render_one_frame(ui, st, dl, now_ms + 16);
        rep.total_frames += 1;
    }

    // --- Evaluate all 12 Bombadil LTL Invariants on post-step state ---
    // P1: Render non-empty drawlist
    if bombadil_ltl::check_always(rep.violated, dl.quads.len > 0 || dl.texts.len > 0) && !rep.violated {
        set_fail(rep, "G(render_drawlist_nonempty)");
    }
    // P2: Header left order invariant [SidebarLeft < Back < Forward < ModeSwitcher] in IDE mode
    if st.mode == kense_workspace::MODE_IDE {
        let b_sb = ui.bounds_of(kui_ui::eid_hash("kense-ide-sb-toggle"));
        let b_bk = ui.bounds_of(kui_ui::eid_hash("kense-ide-nav-back"));
        let b_fw = ui.bounds_of(kui_ui::eid_hash("kense-ide-nav-fwd"));
        let b_sw = ui.bounds_of(kui_ui::eid_hash("kense-mode-btn-agents"));
        let order_ok = b_sb.size.width > 12.0 && b_sb.origin.x < b_bk.origin.x &&
                       b_bk.origin.x < b_fw.origin.x && b_fw.origin.x < b_sw.origin.x;
        if bombadil_ltl::check_always(rep.violated, order_ok) && !rep.violated {
            set_fail(rep, "G(ide_header_left_order_invariant)");
        }
    }
    // P3: Active file index strictly in bounds
    let file_ok = st.active_file_idx >= -1 && st.active_file_idx < st.open_files.len;
    if bombadil_ltl::check_always(rep.violated, file_ok) && !rep.violated {
        set_fail(rep, "G(active_file_idx_in_bounds)");
    }
    // P4: Zero fake catalog entries in st.extensions
    var all_inst = true;
    for ei in st.extensions.len {
        if !st.extensions[ei].installed { all_inst = false; break; }
    }
    if bombadil_ltl::check_always(rep.violated, all_inst) && !rep.violated {
        set_fail(rep, "G(no_fake_catalog_extensions)");
    }
    // P5: Sidebar & bottom panel widths/heights strictly clamped
    let dim_ok = st.ide_sidebar_w >= 160 && st.ide_sidebar_w <= 640 &&
                 st.ide_bottom_h >= 100 && st.ide_bottom_h <= 640;
    if bombadil_ltl::check_always(rep.violated, dim_ok) && !rep.violated {
        set_fail(rep, "G(pane_dimensions_clamped)");
    }
    // P6: Editor cursor line in bounds
    let cur_ok = st.editor_buf.lines.len == 0 ||
                 (st.editor_buf.cursor_line >= 0 && st.editor_buf.cursor_line < st.editor_buf.lines.len);
    if bombadil_ltl::check_always(rep.violated, cur_ok) && !rep.violated {
        set_fail(rep, "G(editor_cursor_in_bounds)");
    }
    // P7: Palette Escape Liveness (`G(open_palette -> F<=3(!quick_open_visible))`)
    let pst = bombadil_ltl::monitor_step(mon_pal, step_i, pal_triggered, !st.quick_open_visible);
    if pst == bombadil_ltl::LTL_VIOLATED {
        set_fail(rep, "G(open_palette -> F<=3(!quick_open_visible))");
    }
    // P8: Theme toggle Liveness (`G(toggle_theme -> F<=2(is_dark_mode == st.dark))`)
    let tst = bombadil_ltl::monitor_step(mon_thm, step_i, thm_triggered, kense_theme::is_dark_mode() == st.dark);
    if tst == bombadil_ltl::LTL_VIOLATED {
        set_fail(rep, "G(toggle_theme -> F<=2(theme_matches_state))");
    }
    // P9: Custom theme sync invariant
    if bombadil_ltl::check_always(rep.violated, st.active_color_theme.valid == kense_theme::has_custom_theme()) && !rep.violated {
        set_fail(rep, "G(custom_theme_sync)");
    }
    // P10: Native WKWebView MUST ALWAYS hide when any KUI overlay is open
    let ov_open = app_controller::has_blocking_overlay(st);
    let wv_show = webview_state::should_show_native_webview(st.webview_active, 800, 600, ov_open, st.mode == kense_workspace::MODE_IDE);
    if bombadil_ltl::check_always(rep.violated, !ov_open || !wv_show) && !rep.violated {
        set_fail(rep, "G(overlay_open -> !native_webview_visible)");
    }
}

fn test_offline_bombadil_ltl_explorer() {
    var total_frames: i64 = 0;
    var total_scroll_checks: i64 = 0;
    var total_pal_ok: i64 = 0;
    var total_thm_ok: i64 = 0;

    var test_root: u8[>..] = [];
    assert(cwd(test_root));
    // 10 deterministic seeds x 400 steps = 4,000 autonomous UI exploration steps
    for seed_idx in 0..10 {
        var st = app_controller::AppState { .. };
        app_controller::init_app(st, false, false);
        st.headless_mode = true;
        st.entered_workspace = true;
        st.screen = kense_workspace::SCREEN_WORKSPACE;
        st.mode = kense_workspace::MODE_IDE;
        assert(app_controller::open_cli_target(st, str(test_root[..], "/main.k:1"), 100));

        var ui = kui_ui::Ui { .. };
        kui::init(ui);
        var dl = kui_ui::DrawList { .. };
        render_one_frame(ui, st, dl, 1000);

        var rep = LtlSuiteReport { .. };
        var mon_pal = bombadil_ltl::monitor_init(3);
        var mon_thm = bombadil_ltl::monitor_init(2);
        var rng: u64 = 0x9E3779B97F4A7C15 ^ (((seed_idx + 1) as u64) * 0xBF58476D1CE4E5B9);

        for step in 0..400 {
            rng = bombadil_ltl::next_rng_u64(rng);
            let act = bombadil_ltl::pick_bounded(rng, ACT_COUNT) as! i32;
            execute_action(st, ui, dl, act, step, 1020 + step * 16, rep, mon_pal, mon_thm);
            rep.total_steps += 1;
            if rep.violated {
                write_stdout("BOMBADIL LTL VIOLATION: ");
                write_stdout(rep.failed_prop[..]);
                write_stdout("\n");
                assert(false);
            }
        }
        assert(bombadil_ltl::monitor_finalize(mon_pal, 400) == bombadil_ltl::LTL_OK);
        assert(bombadil_ltl::monitor_finalize(mon_thm, 400) == bombadil_ltl::LTL_OK);
        total_frames += rep.total_frames;
        total_scroll_checks += rep.scroll_checks_ok;
        total_pal_ok += mon_pal.satisfied_count;
        total_thm_ok += mon_thm.satisfied_count;
    }

    assert(total_frames >= 4000);
    assert(total_scroll_checks >= 50);
    assert(total_pal_ok >= 100);
    assert(total_thm_ok >= 100);
    var msg: u8[>..] = [];
    msg.append("PASS [Bombadil Offline LTL]: 10 seeds, ");
    format(msg, total_frames);
    msg.append(" frames, ");
    format(msg, total_scroll_checks);
    msg.append(" scroll-isolation checks, ");
    format(msg, total_pal_ok);
    msg.append(" palette-liveness & ");
    format(msg, total_thm_ok);
    msg.append(" theme-liveness obligations verified\n");
    write_stdout(msg[..]);
}

// Mutation self-check: verify SMT-verified ddmin chunk math shrinks a 60-action failing trace to <= 2 actions!
fn trace_triggers_fault(seq: const i32[>..]&) -> bool {
    var armed = false;
    for i in seq.len {
        if seq[i] == 7 { armed = true; }
        else if seq[i] == 13 && armed { return true; }
    }
    return false;
}

fn test_ddmin_counterexample_shrinker() {
    var trace: i32[>..] = [];
    for i in 0..60 {
        if i == 11 { trace.push(7); }
        else if i == 47 { trace.push(13); }
        else { trace.push((i % 5) as! i32); }
    }
    assert(trace_triggers_fault(trace));

    var n: i64 = 2;
    while trace.len >= 2 {
        var reduced = false;
        var k: i64 = 0;
        while k < n {
            let cs = bombadil_ltl::ddmin_chunk_start(trace.len, n, k);
            let ce = bombadil_ltl::ddmin_chunk_end(trace.len, n, k);
            var cand: i32[>..] = [];
            for i in 0..trace.len {
                if i < cs || i >= ce { cand.push(trace[i]); }
            }
            if cand.len > 0 && trace_triggers_fault(cand) {
                trace.clear();
                for i in cand.len { trace.push(cand[i]); }
                n = if n > 2 { n - 1 } else { 2 };
                reduced = true;
                break;
            }
            k += 1;
        }
        if !reduced {
            if n >= trace.len { break; }
            n = if n * 2 > trace.len { trace.len } else { n * 2 };
        }
    }
    assert(trace.len == 2 && trace[0] == 7 && trace[1] == 13);
    write_stdout("PASS [Bombadil ddmin]: shrunk 60-step fault trace down to minimal 2-step counterexample [7, 13]\n");
}

// Suite B: REAL LIVE Open VSX Marketplace E2E (enabled via `KSTUDIO_LIVE_OPENVSX=1`)
fn test_live_openvsx_install_activate_uninstall() {
    var live_flag: u8[>..] = [];
    if !env("KSTUDIO_LIVE_OPENVSX", live_flag) || live_flag[..] != "1" {
        write_stdout("SKIP [Bombadil Live Open VSX]: set KSTUDIO_LIVE_OPENVSX=1 to run live network Open VSX E2E\n");
        return;
    }

    // Only delete a directory we created, even if invoked outside the test wrapper.
    var ov_home: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-openvsx-", ov_home));
    defer { let _ = os::remove_dir_all(ov_home[..]); };
    assert(setenv("KSTUDIO_HOME_OVERRIDE", ov_home[..]));
    let heavy_ws = str(ov_home[..], "/heavy_ws");
    assert(os::make_dir_all(heavy_ws));

    // 1. Live Open VSX Gallery Query (`dracula`)
    var spec = ext_model::ExtQueryParsed { .. };
    ext_model::parse_ext_query("dracula", 0, spec);
    var items: open_vsx::GalleryItem[>..] = [];
    var tot: i64 = 0;
    var err: u8[>..] = [];
    assert(open_vsx::query_gallery(spec, 1, 10, items, tot, err));
    assert(items.len > 0 && tot > 0);
    var drac_idx: i64 = -1;
    for i in items.len {
        if items[i].id[..] == "dracula-theme.theme-dracula" { drac_idx = i; break; }
    }
    if drac_idx < 0 {
        var single = open_vsx::GalleryItem { .. };
        assert(open_vsx::query_by_id("dracula-theme.theme-dracula", single, err));
        items.push(single);
        drac_idx = items.len - 1;
    }
    assert(items[drac_idx].vsix_url.len > 10);

    // 2. Download & Install REAL Dracula Theme VSIX from open-vsx.org -> Verify Live Palette Changes to #282A36!
    var inst_dir: u8[>..] = [];
    assert(open_vsx::install_gallery_vsix(items[drac_idx], inst_dir, err));
    assert(inst_dir.len > 0 && os::is_dir(inst_dir[..]));

    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.headless_mode = true;
    var found_drac: i32 = -1;
    for i in st.extensions.len {
        if st.extensions[i].id[..] == "dracula-theme.theme-dracula" { found_drac = i as! i32; break; }
    }
    assert(found_drac >= 0 && st.extensions[found_drac].installed && st.extensions[found_drac].contrib_themes >= 1);
    assert(app_controller::apply_extension_first_theme(st, "dracula-theme.theme-dracula", 500));
    assert(st.active_color_theme.valid && st.active_color_theme.is_dark);
    assert(st.active_color_theme.editor_bg == 0x282A36);
    kense_theme::set_custom_theme(st.active_color_theme);
    assert(kense_theme::has_custom_theme());
    write_stdout("PASS [Live Open VSX 1/3]: Dracula Official VSIX downloaded, verified & applied (#282A36)\n");

    // 3. Query & Install REAL `tamasfe.even-better-toml` VSIX -> Verify `.toml` Grammar & Language Registration!
    var toml_item = open_vsx::GalleryItem { .. };
    assert(open_vsx::query_by_id("tamasfe.even-better-toml", toml_item, err));
    var toml_dir: u8[>..] = [];
    assert(open_vsx::install_gallery_vsix(toml_item, toml_dir, err));
    ext_registry::discover_all(st.folder_path[..], st.extensions, true);
    let toml_lid = ext_declarative::lookup_lang_by_filename("Cargo.toml");
    assert(toml_lid == syntax_lexer::LANG_TOML || toml_lid >= syntax_lexer::LANG_CUSTOM_BASE);
    write_stdout("PASS [Live Open VSX 2/3]: Even Better TOML VSIX downloaded, verified & grammar registered\n");

    // 4. Query & Install REAL `esbenp.prettier-vscode` VSIX -> Activate via On-Demand Bun/Node Host!
    var pret_item = open_vsx::GalleryItem { .. };
    assert(open_vsx::query_by_id("esbenp.prettier-vscode", pret_item, err));
    var pret_dir: u8[>..] = [];
    assert(open_vsx::install_gallery_vsix(pret_item, pret_dir, err));
    ext_registry::discover_all(st.folder_path[..], st.extensions, true);
    var found_pret: i32 = -1;
    for i in st.extensions.len {
        if st.extensions[i].id[..] == "esbenp.prettier-vscode" { found_pret = i as! i32; break; }
    }
    assert(found_pret >= 0 && st.extensions[found_pret].installed && st.extensions[found_pret].has_main_js);

    var host = exthost_bridge::ExtHostSession { .. };
    var act_res = exthost_bridge::ExtHostActivateResult { .. };
    let act_ok = exthost_bridge::activate_extension(
        host, heavy_ws, st.extensions[found_pret].dir_path[..], "esbenp.prettier-vscode", act_res,
    );
    var pmsg: u8[>..] = [];
    pmsg.append("INFO [Live Open VSX 3/3 Prettier]: activate=");
    pmsg.append(if act_ok { "OK" } else { "ERR" });
    pmsg.append(" ms="); format(pmsg, act_res.activation_ms);
    pmsg.append(" cmds="); format(pmsg, act_res.commands_reg);
    pmsg.append(" fmts="); format(pmsg, act_res.formatters_reg);
    if !act_ok && act_res.err.len > 0 { pmsg.append(" err="); pmsg.append(act_res.err[..]); }
    pmsg.push('\n');
    write_stdout(pmsg[..]);
    assert(act_ok && act_res.activation_ms >= 0 && act_res.formatters_reg >= 1);

    var fres = exthost_bridge::ExtHostFormatResult { .. };
    let fok = exthost_bridge::format_document(host, str(heavy_ws, "/test_prettier.js"), "javascript", "const   x={a:1,b:[2,3]};", 2, fres);
    var fmsg: u8[>..] = [];
    fmsg.append("PASS [Live Open VSX 3/3 Prettier Format]: ok=");
    fmsg.append(if fok { "true" } else { "false" });
    fmsg.append(" changed="); fmsg.append(if fres.changed { "true" } else { "false" });
    fmsg.append(" elapsed_ms="); format(fmsg, fres.elapsed_ms);
    fmsg.append(" out="); fmsg.append(fres.new_text[..]);
    write_stdout(fmsg[..]);
    assert(fok && fres.changed && fres.new_text[..] == "const x = { a: 1, b: [2, 3] };\n");
    exthost_bridge::stop_host(host);

    // 4b. Heavy Open VSX Extensions Gate: ESLint + Pyright (live Python hover + diagnostics!) + GitLens (800+ commands + vscode.git!)
    let bad_py = str(heavy_ws, "/bad.py");
    assert(os::write_file_atomic(bad_py, "def add(a: int, b: int) -> int:\n    x: int = 'wrong'\n    return a + 'not_an_int'\n"));
    assert(os::write_file_atomic(str(heavy_ws, "/pyrightconfig.json"), "{\"typeCheckingMode\":\"strict\"}"));

    // 4b-1. Real ESLint (`dbaeumer.vscode-eslint`)
    var esl_item = open_vsx::GalleryItem { .. };
    assert(open_vsx::query_by_id("dbaeumer.vscode-eslint", esl_item, err));
    var esl_dir: u8[>..] = [];
    assert(open_vsx::install_gallery_vsix(esl_item, esl_dir, err));
    var esl_host = exthost_bridge::ExtHostSession { .. };
    var esl_act = exthost_bridge::ExtHostActivateResult { .. };
    assert(exthost_bridge::activate_extension(esl_host, heavy_ws, esl_dir[..], "dbaeumer.vscode-eslint", esl_act));
    assert(esl_act.ok && esl_act.commands_reg >= 5);
    exthost_bridge::stop_host(esl_host);
    write_stdout("PASS [Live Open VSX 4/6 ESLint]: real VSIX downloaded & activated with commands\n");

    // 4b-2. Real Pyright (`ms-pyright.pyright`) -> Live Python Hover + Type Diagnostics!
    var pyr_item = open_vsx::GalleryItem { .. };
    assert(open_vsx::query_by_id("ms-pyright.pyright", pyr_item, err));
    var pyr_dir: u8[>..] = [];
    assert(open_vsx::install_gallery_vsix(pyr_item, pyr_dir, err));
    var pyr_host = exthost_bridge::ExtHostSession { .. };
    var pyr_act = exthost_bridge::ExtHostActivateResult { .. };
    assert(exthost_bridge::activate_extension(pyr_host, heavy_ws, pyr_dir[..], "ms-pyright.pyright", pyr_act));
    assert(pyr_act.ok);
    // Give Pyright background analyzer time to initialize then open + change bad.py
    let t_wait = time::monotonic_ns() + 2200000000;
    while time::monotonic_ns() < t_wait { let _ = exthost_bridge::poll_notifications(pyr_host); }
    assert(exthost_bridge::sync_document(pyr_host, "open", bad_py, "python", "def add(a: int, b: int) -> int:\n    x: int = 'wrong'\n    return a + 'not_an_int'\n", 0, 4));
    var hov_txt: u8[>..] = [];
    assert(exthost_bridge::hover_document(pyr_host, bad_py, "python", 0, 4, hov_txt));
    assert(hov_txt.len > 10);
    assert(exthost_bridge::sync_document(pyr_host, "change", bad_py, "python", "def add(a: int, b: int) -> int:\n    x: int = 'wrong'\n    return a + 'not_an_int'\ny: int = 'bad2'\n", 1, 4));
    let t_diag = time::monotonic_ns() + 3500000000;
    while time::monotonic_ns() < t_diag && pyr_host.pending_diags.len == 0 {
        let _ = exthost_bridge::poll_notifications(pyr_host);
    }
    assert(pyr_host.pending_diags.len >= 1);
    exthost_bridge::stop_host(pyr_host);
    write_stdout("PASS [Live Open VSX 5/6 Pyright]: real Python hover + type diagnostics pushed!\n");

    // 4b-3. Real GitLens (`eamodio.gitlens`) -> 800+ commands + TreeViews + built-in vscode.git!
    var gl_item = open_vsx::GalleryItem { .. };
    assert(open_vsx::query_by_id("eamodio.gitlens", gl_item, err));
    var gl_dir: u8[>..] = [];
    assert(open_vsx::install_gallery_vsix(gl_item, gl_dir, err));
    var gl_host = exthost_bridge::ExtHostSession { .. };
    var gl_act = exthost_bridge::ExtHostActivateResult { .. };
    assert(exthost_bridge::activate_extension(gl_host, heavy_ws, gl_dir[..], "eamodio.gitlens", gl_act));
    assert(gl_act.ok && gl_act.commands_reg >= 500);
    exthost_bridge::stop_host(gl_host);
    write_stdout("PASS [Live Open VSX 6/6 GitLens]: real VSIX activated with 500+ commands & vscode.git!\n");

    // 5. Clean Uninstall of all 6 extensions & verify reset
    ext_registry::discover_all(st.folder_path[..], st.extensions, true);
    var un_cnt: i32 = 0;
    var guard_i: i32 = 0;
    while guard_i < 16 {
        var uidx: i32 = -1;
        for i in st.extensions.len {
            if st.extensions[i].installed && !st.extensions[i].is_builtin { uidx = i as! i32; break; }
        }
        if uidx < 0 { break; }
        app_controller::uninstall_extension_idx(st, uidx, 900);
        un_cnt += 1;
        guard_i += 1;
    }
    assert(un_cnt == 6);
    assert(!st.active_color_theme.valid);
    kense_theme::clear_custom_theme();
    write_stdout("PASS [Live Open VSX Cleanup]: uninstalled 6 real extensions & restored default theme\n");
}

fn main() {
    test_offline_bombadil_ltl_explorer();
    test_ddmin_counterexample_shrinker();
    test_live_openvsx_install_activate_uninstall();
    write_stdout("PASS: Bombadil LTL E2E suite complete!\n");
}
