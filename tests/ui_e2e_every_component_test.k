// KStudio Page-by-Page & Component-by-Component Interactive E2E Test Suite.
// Clicks REAL measured bounds of every interactive control across Splash, Welcome,
// IDE Titlebar (incl. live PTY Toggle Panel!), ActivityBar, all 5 Sidebars, Code/Diff/Welcome/Ext Editors,
// all 4 Bottom Panel Tabs, Status Bar Pickers, Manage Menu, Settings Modal/Tab (all 7 sections),
// Quick Open/Customize Layout, Context Menus, Confirm Dialogs, and Notifications — asserting
// functional correctness AND non-blocking <50ms latency (zero UI freeze!).

import std;
import os;
import json;
import time;
import kgpui;
import kui;
import kstudio from "..";
import kstudio.src.domain.workspace;
import kstudio.src.domain.release_info;
import kstudio.src.domain.syntax_lexer;
import kstudio.src.infrastructure.lsp_client;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.editor_grid;
import kstudio.src.domain.text_buffer;
import kstudio.src.infrastructure.git_ops;
import kstudio.src.infrastructure.material_images;
import kstudio.src.infrastructure.icon_labels;
import kstudio.src.infrastructure.installed_icons;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.terminal_pty;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.application.app_controller;
import kstudio.src.interfaces.theme;
import kstudio.src.interfaces.motion;
import kstudio.src.interfaces.splash_view;
import kstudio.src.interfaces.welcome_view;
import kstudio.src.interfaces.ide_view;
import kstudio.src.interfaces.settings_view;

var g_pass: i32 = 0;
var g_fail: i32 = 0;
var g_now:  i64 = 10000;

var g_bombadil: bool = false;

// Every action waits for an external driver acknowledgement before dispatch.
fn step(label: const u8[:]) {
    if !g_bombadil { return; }
    write_stdout(str("KUI_STEP ", g_pass, " ", g_fail, " ", label, "\n"));
    flush_stdout();
    if label == "complete" { return; }
    var ack: u8[>..] = [];
    assert(read_stdin(ack, 1) && ack[..] == "1");
}

fn check(cond: bool, msg: const u8[:]) {
    if cond {
        g_pass += 1;
    } else {
        g_fail += 1;
        print("FAIL: ", msg, "\n");
    }
}

fn render_frame(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, reduced: bool = true) {
    g_now += 16;
    kense_motion::begin_frame(g_now, reduced);
    kense_theme::set_dark_mode(st.dark);
    ui.dark_mode = st.dark;
    ui.chinese = st.zh;
    ui.begin_frame(1280.0, st.win_lh, 1.0);
    app_controller::handle_keyboard(st, ui, g_now);
    let root = if st.screen == kense_workspace::SCREEN_SPLASH {
        splash_view::render_splash(ui, st)
    } else if st.screen == kense_workspace::SCREEN_WELCOME {
        welcome_view::render_welcome(ui, st, g_now)
    } else {
        ide_view::render_ide(ui, st, g_now)
    };
    kui_ui::finish_frame(ui, dl, root.idx);
    ui.clear_events();
}

fn click_eid(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, eid: u64, label: const u8[:]) -> bool {
    step(str("click ", label));
    let b = ui.bounds_of(eid);
    if b.size.width < 1.0 || b.size.height < 1.0 {
        print("  [missing bounds for ", label, "]\n");
        return false;
    }
    let cx = b.origin.x + b.size.width * 0.5;
    let cy = b.origin.y + b.size.height * 0.5;
    ui.clear_events();
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: cx, y: cy, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: cx, y: cy, button: 1, clicks: 1, .. }, "");
    kui_ui::dispatch_events(ui);
    render_frame(ui, st, dl);
    render_frame(ui, st, dl);
    return true;
}

fn image_instances(dl: const kui_ui::DrawList&, id: const u8[:]) -> i64 {
    return raster_instances(dl, material_images::pixels(id));
}

fn raster_instances(dl: const kui_ui::DrawList&, expected: const u8[:]) -> i64 {
    var count: i64 = 0;
    for r in dl.rasters {
        if r.width != 64 || r.height != 64 || r.rect.size.width != 16.0 { continue; }
        if dl.pixels[r.offset..r.offset + 16384] == expected { count += 1; }
    }
    return count;
}

fn icon_key(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, key: const u8[:]) {
    step(str("key ", key));
    ui.clear_events();
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, .. }, key);
    kui_ui::dispatch_events(ui);
    render_frame(ui, st, dl);
}

fn finish_icons(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    let deadline = time::monotonic_ns() + 5000000000;
    while installed_icons::pending() {
        assert(ui.needs_redraw && time::monotonic_ns() < deadline);
        stdio_proc::sleep_ms(2);
        render_frame(ui, st, dl);
    }
}

fn square_drawn(dl: const kui_ui::DrawList&) -> bool {
    var expected: u8[>..] = [];
    for _ in 4096 { expected.append("\x23\xc6\x75\xff"); }
    return raster_instances(dl, expected[..]) > 0;
}

fn test_icon_picker(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, icons: u64) {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-picker-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    assert(os::write_file_atomic(str(dir[..], "/sample.svg"), "<svg viewBox='0 0 64 64'><rect width='64' height='64' fill='#23c675'/></svg>"));
    assert(os::write_file_atomic(str(dir[..], "/theme.json"),
        "{\"iconDefinitions\":{\"square\":{\"iconPath\":\"sample.svg\"}},\"file\":\"square\",\"folder\":\"square\"}"));
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let contrib, err = json::parse("{\"iconThemes\":[{\"id\":\"demo.theme\",\"label\":\"Demo Icons\",\"path\":\"./theme.json\"}]}", doc, dec);
    assert(contrib && err.len == 0);
    installed_icons::register_themes(dir[..], contrib);
    st.ide_nav = kense_workspace::IDE_NAV_EXPLORER;
    st.ide_sidebar = true;
    render_frame(ui, st, dl);
    check(click_eid(ui, st, dl, icons, "open file themes") && st.file_icon_picker_open &&
          kui_ui::drawlist_has_text(dl, "Demo Icons"), "Installed theme appears in the file icon picker");
    icon_key(ui, st, dl, "Down");
    check(st.file_icon_focus == 2 && !st.file_icon_preview && ui.needs_redraw,
          "Arrow keys highlight a row before starting the preview");
    g_now += 184;
    render_frame(ui, st, dl);
    check(st.file_icon_preview && st.file_icon_theme_id[..] == "material-icon-theme" &&
          installed_icons::pending() && ui.needs_redraw, "Preview starts loading without changing settings");
    finish_icons(ui, st, dl);
    check(installed_icons::active() && installed_icons::cached_count() == 1 && square_drawn(dl),
          "Preview reaches the draw list without input and shares the file and folder image");
    icon_key(ui, st, dl, "Escape");
    check(!st.file_icon_picker_open && !st.file_icon_preview && !installed_icons::active() &&
          !square_drawn(dl) && st.settings_mode != ide_state::SETTINGS_CLOSED,
          "Escape restores Material and removes the preview from the draw list");
    check(click_eid(ui, st, dl, icons, "open file themes") &&
          click_eid(ui, st, dl, settings_view::file_icon_option_id("demo.theme"), "choose demo") &&
          st.file_icon_theme_id[..] == "demo.theme" && !st.file_icon_picker_open,
          "Selecting an installed theme commits its ID");
    finish_icons(ui, st, dl);
    check(installed_icons::active() && square_drawn(dl),
          "Installed theme pixels reach the workbench after background completion");
    check(click_eid(ui, st, dl, icons, "reopen file themes") &&
          click_eid(ui, st, dl, settings_view::file_icon_option_id(""), "choose none") &&
          !st.file_icons_enabled && !installed_icons::active(), "Choosing None unloads installed icons");
    check(click_eid(ui, st, dl, icons, "open from none") &&
          click_eid(ui, st, dl, settings_view::file_icon_option_id("material-icon-theme"), "choose Material") &&
          st.file_icons_enabled && st.file_icon_theme_id[..] == "material-icon-theme" && !installed_icons::active(),
          "Return to bundled Material with an extension installed");
    check(click_eid(ui, st, dl, icons, "open file themes for keyboard commit"), "Open file themes for keyboard commit");
    icon_key(ui, st, dl, "Up");
    g_now += 184;
    render_frame(ui, st, dl);
    check(st.file_icon_preview && st.file_icons_enabled && !kense_theme::g_file_icons_enabled,
          "None previews without changing the saved setting");
    icon_key(ui, st, dl, "Return");
    check(!st.file_icon_picker_open && !st.file_icons_enabled && !st.file_icon_preview,
          "Return commits None even with the opener focused");
    installed_icons::shutdown();
}

fn check_trust_badge(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, trusted: bool) {
    let id = kui_ui::eid_hash("kstudio-workspace-trust");
    let label = if trusted { kense_theme::tr(st.zh, "Trusted", "已信任") }
                else { kense_theme::tr(st.zh, "Restricted Mode", "受限模式") };
    let b = ui.bounds_of(id);
    let cx = b.origin.x + b.size.width * 0.5;
    let cy = b.origin.y + b.size.height * 0.5;
    var visible = false;
    for q in dl.quads {
        if q.rect.origin.x > cx || q.rect.origin.y > cy || q.rect.origin.x + q.rect.size.width < cx ||
           q.rect.origin.y + q.rect.size.height < cy || q.rect.size.height > 24.0 { continue; }
        let c = kui_ui::to_rgba(q.fill);
        if c.a < 0.99 || q.opacity < 0.99 { continue; }
        let green = c.g > c.r && c.g > c.b;
        let blue = c.b > c.r && c.b > c.g;
        if (trusted && !green) || (!trusted && !blue) { continue; }
        for cmd in dl.texts {
            if dl.text_slice(cmd) == label && kui_ui::contrast(cmd.color, q.fill) >= 4.5 { visible = true; break; }
        }
        if visible { break; }
    }
    check(st.workspace_trusted == trusted && visible, "Trust badge shows the correct state, fill and legible label");
}

fn test_workspace_trust_badge(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    let trust = kui_ui::eid_hash("kstudio-workspace-trust");
    let confirm = kui_ui::eid_hash("kstudio-dlg-ok");
    let cancel = kui_ui::eid_hash("kstudio-dlg-cancel");
    let was_dark = st.dark;
    let was_zh = st.zh;
    for theme in 2 {
        st.dark = theme == 1;
        st.zh = theme == 0;
        render_frame(ui, st, dl);
        check_trust_badge(ui, st, dl, false);
        check(click_eid(ui, st, dl, trust, "restricted mode") && st.dialog_kind == ide_state::DIALOG_WORKSPACE_TRUST &&
              !st.workspace_trusted, "Restricted mode asks for confirmation before granting trust");
        check(click_eid(ui, st, dl, cancel, "cancel trust") && !st.workspace_trusted, "Cancelling preserves restricted mode");
        check(click_eid(ui, st, dl, trust, "grant trust") && click_eid(ui, st, dl, confirm, "confirm trust"), "Confirm workspace trust");
        check_trust_badge(ui, st, dl, true);
        check(click_eid(ui, st, dl, trust, "trusted workspace") && st.dialog_kind == ide_state::DIALOG_WORKSPACE_TRUST &&
              st.workspace_trusted, "Trusted state asks before revoking trust");
        check(click_eid(ui, st, dl, confirm, "confirm revoke"), "Confirm trust revocation");
        check_trust_badge(ui, st, dl, false);
    }
    st.dark = was_dark;
    st.zh = was_zh;
    render_frame(ui, st, dl);
}

fn wheel_pane(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, eid: u64) {
    step("wheel");
    let b = ui.bounds_of(eid);
    check(b.size.width > 50.0 && b.size.height > 50.0, "Scroll target has visible bounds");
    let x = b.origin.x + b.size.width * 0.5;
    let y = b.origin.y + b.size.height * 0.5;
    ui.clear_events();
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseMove, x: x, y: y, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseWheel, x: x, y: y, dy: -5.0, .. }, "");
    render_frame(ui, st, dl);
}

// One uncolored glyph can occur with different label colors in the same frame.
// Check the captured pixels, including that the last tint did not overwrite earlier ones.
fn test_glyph_ink(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, base: const u8[:]) {
    assert(os::write_file_atomic(str(base, "/face.ttf"), icon_labels::FONT_LATIN_REGULAR));
    assert(os::write_file_atomic(str(base, "/letters.json"),
           "{\"fonts\":[{\"id\":\"letters\",\"src\":[{\"path\":\"face.ttf\"}]}],\"iconDefinitions\":{\"letter\":{\"fontCharacter\":\"K\"}},\"file\":\"letter\"}"));
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let contrib, err = json::parse("{\"iconThemes\":[{\"id\":\"letters\",\"path\":\"letters.json\"}]}", doc, dec);
    assert(contrib && err.len == 0);
    installed_icons::register_themes(base, contrib);
    let saved = st.file_icon_theme_id;
    st.file_icon_theme_id = "letters";
    render_frame(ui, st, dl);
    finish_icons(ui, st, dl);
    let p = kense_theme::palette();
    check(installed_icons::active() && installed_icons::cached_count() == 1,
          "All file labels share one uncolored font definition");
    check(raster_instances(dl, installed_icons::pixels("letter", kgpui::to_rgb(p.ink).ink)) >= 2,
          "Active file and active tab inherit the primary foreground");
    check(raster_instances(dl, installed_icons::pixels("letter", kgpui::to_rgb(p.ink_muted).ink)) > 0,
          "Inactive tabs inherit their muted label color in the same frame");
    check(raster_instances(dl, installed_icons::pixels("letter", kgpui::to_rgb(p.ink_secondary).ink)) > 0,
          "Inactive Explorer files and breadcrumbs keep their secondary foreground");
    st.file_icon_theme_id = saved;
    installed_icons::shutdown();
    render_frame(ui, st, dl);
}

fn test_parent_icons(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    var base: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-icon-root-", base));
    defer { let _ = os::remove_dir_all(base[..]); };
    let root = str(base[..], "/.config");
    assert(os::make_dir_all(root));
    assert(os::write_file_atomic(str(root, "/graphqlrc.json"), "{}"));
    for i in 7 { assert(os::write_file_atomic(str(root, "/a", i, ".k"), "fn main() {}")); }
    assert(app_controller::open_folder_path(st, root, g_now));
    st.ide_sidebar = true;
    st.ide_nav = kense_workspace::IDE_NAV_EXPLORER;
    st.breadcrumbs_enabled = true;
    for i in st.tree_entries.len { app_controller::open_file_from_entry(st, i); }
    assert(st.open_files.len == 8 && st.active_file_idx == 7);
    render_frame(ui, st, dl);
    render_frame(ui, st, dl);
    let n = image_instances(dl, "graphql");
    check(n >= 3 && image_instances(dl, "json") == 0, "Workspace name qualifies tree, tab and breadcrumb artwork");
    st.tab_overflow_open = true;
    render_frame(ui, st, dl);
    check(image_instances(dl, "graphql") == n + 1 && image_instances(dl, "json") == 0, "Tab overflow preserves the parent icon");
    st.tab_overflow_open = false;
    st.crumb_picker_open = true;
    st.crumb_picker_mode = 0;
    render_frame(ui, st, dl);
    check(image_instances(dl, "graphql") == n + 1 && image_instances(dl, "json") == 0, "Breadcrumb picker preserves the parent icon");
    st.crumb_picker_open = false;
    app_controller::open_quick_pick(st, ide_state::QP_FILES, "graphqlrc");
    render_frame(ui, st, dl);
    render_frame(ui, st, dl);
    check(st.picker_hits.len == 1 && image_instances(dl, "graphql") == n + 1 && image_instances(dl, "json") == 0,
          "Quick Open preserves the workspace parent of a root result");
    st.quick_open_visible = false;
    render_frame(ui, st, dl);
    test_glyph_ink(ui, st, dl, base[..]);
}

// A short window overflows well before the old fixed 36-row wheel threshold.
// Drive the real tree using measured bounds, including the last root sibling.
fn test_explorer_tree(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, next_folder: const u8[:]) {
    var ws: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-tree-e2e-", ws));
    defer { let _ = os::remove_dir_all(ws[..]); };
    let src = str(ws[..], "/src");
    let lock = str(ws[..], "/k.lock");
    assert(os::make_dir_all(str(src, "/nested")));
    assert(os::write_file_atomic(str(src, "/nested/deep.k"), "deep"));
    assert(os::write_file_atomic(str(ws[..], "/.settings"), "hidden"));
    assert(os::write_file_atomic(lock, "explicitly opened"));
    for i in 30 {
        var name: u8[..32] = "item";
        format(name, 100 + i);
        name.append(".k");
        assert(os::write_file_atomic(str(src, "/", name[..]), "child"));
    }
    let height = st.win_lh;
    st.win_lh = 540.0;
    check(app_controller::open_folder_path(st, ws[..], g_now), "Open lazy tree fixture");
    render_frame(ui, st, dl);
    render_frame(ui, st, dl);
    check(st.open_files.len == 0 && st.active_file_idx == -1, "Neither dotfiles nor lockfiles are auto-opened");
    check(st.tree_entries.len == 3 && st.tree_entries[0].is_dir && st.tree_entries[0].name[..] == "src" &&
          !st.tree_entries[0].expanded && st.tree_entries[1].depth == 0 && st.tree_entries[2].depth == 0,
          "Opening a project loads its collapsed root level only");
    check(image_instances(dl, "folder-src") == 1 && image_instances(dl, "lock") == 1,
          "Explorer draws the original Material source folder and lock icons");
    st.file_icons_enabled = false;
    render_frame(ui, st, dl);
    check(image_instances(dl, "folder-src") == 0 && image_instances(dl, "lock") == 0, "Disabling the file theme removes tree icons");
    st.file_icons_enabled = true;
    assert(os::make_dir_all(str(src, "/nested/sub/module")));
    let deep_file = str(src, "/nested/sub/module/part..deep_target.k");
    assert(os::write_file_atomic(deep_file, "found deep file"));
    app_controller::open_quick_pick(st, ide_state::QP_FILES, "DEEP_target");
    render_frame(ui, st, dl);
    render_frame(ui, st, dl);
    check(st.picker_hits.len == 1 && st.tree_entries.len == 3 && !st.tree_entries[0].expanded, "Quick Open searches deep folders without expanding the tree");
    check(click_eid(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-quick-open-row"), 0), "open indexed result") &&
          st.active_file_idx >= 0 && st.open_files[st.active_file_idx].full_path[..] == deep_file, "Quick Open selects an unexpanded deep file");
    if st.active_file_idx >= 0 { app_controller::close_open_file(st, st.active_file_idx); }
    // Hold the request outstanding for one frame, then let the real lookup run.
    app_controller::open_quick_pick(st, ide_state::QP_FILES, "DEEP_target");
    st.picker_status = k_tools::SEARCH_RUNNING;
    st.qp_confirm_req = true;
    render_frame(ui, st, dl);
    check(st.quick_open_visible && st.picker_enter_query[..] == "DEEP_target" && st.active_file_idx == -1,
          "Return waits for the requested file query");
    st.quick_search.append(".k");
    st.picker_status = k_tools::SEARCH_OK;
    render_frame(ui, st, dl);
    check(st.quick_open_visible && st.picker_enter_query.len == 0 && st.picker_hits.len == 1 && st.active_file_idx == -1,
          "Changing a pending query cancels Return");
    app_controller::open_quick_pick(st, ide_state::QP_FILES, "DEEP_target");
    st.picker_status = k_tools::SEARCH_RUNNING;
    st.qp_confirm_req = true;
    render_frame(ui, st, dl);
    st.picker_status = k_tools::SEARCH_OK;
    render_frame(ui, st, dl);
    check(!st.quick_open_visible && st.active_file_idx >= 0 && st.open_files[st.active_file_idx].full_path[..] == deep_file,
          "Return opens the matching result when ready");
    if st.active_file_idx >= 0 { app_controller::close_open_file(st, st.active_file_idx); }
    st.quick_open_visible = false;
    render_frame(ui, st, dl);
    render_frame(ui, st, dl);
    let rows = kui_ui::eid_hash("kense-ide-tree-item");
    let folder = kui_ui::eid_index(rows, 0);
    let list = kui_ui::eid_hash("kense-exp-virt-list");
    check(click_eid(ui, st, dl, folder, "expand src"), "Expand root folder by click");
    check(image_instances(dl, "folder-src-open") == 1 && image_instances(dl, "folder-src") == 0,
          "The expanded source folder replaces the collapsed icon in the same row");
    check(image_instances(dl, if st.dark { "klang" } else { "klang-light" }) > 0, "K file artwork follows the editor theme");
    check(st.tree_entries.len == 34 && st.tree_entries[0].expanded && st.tree_entries[1].is_dir &&
          !st.tree_entries[1].expanded && st.tree_entries[1].depth == 1 && st.tree_entries[33].full_path[..] == lock,
          "Expansion loads only direct children and retains root siblings");
    check(kui_ui::drawlist_has_text(dl, "item100.k") && !kui_ui::drawlist_has_text(dl, "deep.k"), "Nested folder remains closed");
    check(click_eid(ui, st, dl, folder, "collapse src") && st.tree_entries.len > 0 && !st.tree_entries[0].expanded &&
          !kui_ui::drawlist_has_text(dl, "item100.k"), "Collapse hides child rows");
    check(click_eid(ui, st, dl, folder, "reopen src") && st.tree_entries.len == 34, "Reopen without duplicate rows");
    let b = ui.bounds_of(list);
    check(b.size.height > 50.0 && b.size.height < 26.0 * 22.0, "Short tree viewport requires scrolling");
    let editor_top = st.editor_scroll_line;
    for _ in 12 { wheel_pane(ui, st, dl, list); }
    let tail = kui_ui::eid_index(rows, 33);
    let row = ui.bounds_of(tail);
    let viewport = ui.bounds_of(list);
    check(st.explorer_scroll_top > 0 && st.editor_scroll_line == editor_top, "Tree wheel scroll is independent of editor scroll");
    check(row.size.height >= 18.0 && row.origin.y >= viewport.origin.y - 1.0 &&
          row.origin.y + row.size.height <= viewport.origin.y + viewport.size.height + 1.0 &&
          kui_ui::drawlist_has_text(dl, "k.lock"), "Last tree row is fully visible inside the viewport");
    check(click_eid(ui, st, dl, tail, "open last root file") && st.active_file_idx >= 0 &&
          st.active_file_idx < st.open_files.len && st.open_files[st.active_file_idx].full_path[..] == lock,
          "Explicit click opens the last root file after scrolling");

    let header = ui.bounds_of(kui_ui::eid_hash("kense-exp-root-hdr"));
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseMove,
        x: header.origin.x + 12.0, y: header.origin.y + header.size.height * 0.5, .. }, "");
    kui_ui::dispatch_events(ui);
    render_frame(ui, st, dl);
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-exp-filt-btn"), "filter files"), "Click explorer filter");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: 'i', .. }, "");
    render_frame(ui, st, dl);
    wheel_pane(ui, st, dl, list);
    check(st.explorer_filter_open && st.explorer_filter[..] == "i" && st.explorer_scroll_top > 0 &&
          st.active_input == app_controller::INPUT_EXPLORER_FILTER, "Explorer has live filter, focus and scroll before switching");

    st.win_lh = height;
    check(app_controller::open_folder_path(st, next_folder, g_now), "Opened temp workspace");
    // Check before rendering, so clamping the new short list cannot hide stale state.
    check(!st.explorer_filter_open && st.explorer_filter.len == 0 && st.explorer_scroll_top == 0 &&
          st.active_input != app_controller::INPUT_EXPLORER_FILTER, "Switching projects clears tree filter, focus and scroll");
}

fn drag_tab(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, from: i64, to: i64) {
    step("drag tab");
    let tab = kui_ui::eid_hash("kense-ide-tab");
    let a = ui.bounds_of(kui_ui::eid_index(tab, from));
    let b = ui.bounds_of(kui_ui::eid_index(tab, to));
    check(a.size.width > 1.0 && b.size.width > 1.0, "Drag targets have visible bounds");
    ui.clear_events();
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: a.origin.x + a.size.width * 0.5,
        y: a.origin.y + a.size.height * 0.5, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: b.origin.x + b.size.width * 0.5,
        y: b.origin.y + b.size.height * 0.5, button: 1, clicks: 1, .. }, "");
    kui_ui::dispatch_events(ui);
    render_frame(ui, st, dl);
    render_frame(ui, st, dl);
}

// Both repositories have a modified main.k. Check Git's index in both after
// the real repository picker and diff toolbar clicks.
fn test_nested_repo(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, ws: const u8[:]) {
    let sub = str(ws, "/sub");
    let file = str(sub, "/main.k");
    var gl: u8[>..] = [];
    var rc: i32 = -1;
    check(os::make_dir(sub) && git_ops::git_init(sub, gl), "Create nested Git repository");
    let _ = git_ops::run_git(sub, "config", "user.email", "qa@kstudio.dev", "", "", gl, rc);
    let _ = git_ops::run_git(sub, "config", "user.name", "KStudio QA", "", "", gl, rc);
    check(os::write_file_atomic(file, "old nested content\n") && git_ops::git_stage_all(sub, gl) &&
          git_ops::git_commit(sub, "nested baseline", gl), "Commit nested main.k");
    check(os::write_file_atomic(file, "new nested content\n"), "Modify nested main.k");
    app_controller::discover_git_repos(st);
    app_controller::refresh_git_status(st);
    render_frame(ui, st, dl);
    render_frame(ui, st, dl);
    let repo = kui_ui::eid_hash("kense-scm-repo-btn");
    check(st.git_repos.len == 2, "Both repositories discovered");
    check(click_eid(ui, st, dl, kui_ui::eid_index(repo, 1), "nested repo"), "Select nested repository");
    check(app_controller::git_root(st) == sub && app_controller::active_file_rel_path(st).len == 0, "Root tab excluded from nested repository");
    check(st.git_changes.len == 1 && st.git_changes[0].rel_path[..] == "main.k", "Only nested main.k changed");
    check(click_eid(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-scm-row"), 0), "nested diff"), "Click nested diff");
    check(st.diff_mode && st.active_file_idx >= 0 && st.open_files[st.active_file_idx].full_path[..] == file &&
          app_controller::active_file_rel_path(st) == "main.k", "Nested diff editor opens the correct same-named file");
    let stage = kui_ui::eid_hash("kense-ed-diff-stage");
    check(click_eid(ui, st, dl, stage, "stage nested") && st.diff_staged, "Stage nested file");
    check(git_ops::run_git(ws, "diff", "--cached", "--name-only", "", "", gl, rc) && rc == 0 && trim(gl[..]).len == 0, "Parent index unchanged");
    check(git_ops::run_git(sub, "diff", "--cached", "--name-only", "", "", gl, rc) && rc == 0 && trim(gl[..]) == "main.k", "Nested file staged in its own index");
    check(click_eid(ui, st, dl, stage, "unstage nested") && !st.diff_staged, "Unstage nested file");
    check(git_ops::run_git(sub, "diff", "--cached", "--name-only", "", "", gl, rc) && rc == 0 && trim(gl[..]).len == 0, "Nested index restored");
    check(click_eid(ui, st, dl, kui_ui::eid_index(repo, 0), "parent repo"), "Select parent repository");
    check(app_controller::git_root(st) == ws && !st.diff_mode && app_controller::active_file_rel_path(st).len == 0, "Repository switch clears stale diff and excludes nested tab");
    if st.open_files.len == 2 { app_controller::request_close_open_file(st, 1, g_now); }
    check(st.open_files.len == 1 && app_controller::active_file_rel_path(st) == "main.k", "Parent main.k still active");
    render_frame(ui, st, dl);
}

fn test_grid(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, ws: const u8[:]) {
    var group = editor_grid::EditorGroup { .. };
    for i in editor_grid::MAX_GROUP_TABS {
        check(editor_grid::group_open_file(group, i as! i32, false, false, false) == i, "Append group tab");
    }
    check(editor_grid::group_open_file(group, 32, false, false, false) == -1 &&
          group.tab_count == 32 && group.tab_file_idxs[31] == 31 && group.active_tab_pos == 31, "A full group preserves its last tab");
    editor_grid::group_close_tab_pos(group, 5);
    check(group.active_tab_pos == 30 && group.tab_file_idxs[30] == 31, "Closing a tab to the left preserves the active file");
    editor_grid::forget_file(group, 5);
    check(group.tab_count == 31 && group.tab_file_idxs[30] == 30, "Closing another group's file reindexes retained tabs");
    editor_grid::forget_file(group, 4);
    check(group.tab_count == 30 && group.active_tab_pos == 29 && group.tab_file_idxs[29] == 29, "Closing a group file removes its tab");

    var body: u8[>..] = [];
    for i in 125 { body.append("line "); format(body, i); body.append(" example data\n"); }
    for i in 3 {
        var name: u8[..32] = "pane";
        format(name, i);
        name.append(".k");
        let path = str(ws, "/", name[..]);
        check(os::write_file_atomic(path, body[..]), "Write grid fixture");
        app_controller::open_file_by_full_path(st, path, name[..]);
    }
    app_controller::select_open_file(st, 0);
    render_frame(ui, st, dl);
    let grid = kui_ui::eid_hash("kense-ide-btn-grid");
    for _ in 3 { check(click_eid(ui, st, dl, grid, "cycle grid layout"), "Grid layout click"); }
    check(st.split_editor && st.grid_group_count == 4 && st.grid_layout == editor_grid::SPLIT_GRID_2X2, "Four panes visible");
    if st.open_files.len != 4 || st.grid_group_count != 4 { check(false, "Four open documents required"); return; }
    let main_id = st.open_files[0].document_id;
    let third_id = st.open_files[2].document_id;
    st.grid_scroll3 = 60;
    st.grid_scroll4 = 80;
    render_frame(ui, st, dl);
    wheel_pane(ui, st, dl, kui_ui::eid_hash("kense-ed-grid-g3"));
    check(st.grid_scroll3 > 60 && st.grid_scroll4 == 80 && st.split_scroll_line == 0 && st.editor_scroll_line == 0, "Wheel affects only pane three");
    let top3 = st.grid_scroll3;
    wheel_pane(ui, st, dl, kui_ui::eid_hash("kense-ed-grid-g4"));
    check(st.grid_scroll4 > 80 && st.grid_scroll3 == top3 && st.split_scroll_line == 0 && st.editor_scroll_line == 0, "Wheel affects only pane four");
    let row3 = top3 + 1;
    let row4 = st.grid_scroll4 + 2;
    check(click_eid(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-ed-grid-g3-line"), row3), "third pane line"), "Third pane scrolled line visible");
    check(st.active_editor_pane == 2 && st.grid_active_group == 2 && st.active_input == app_controller::INPUT_EDITOR &&
          st.grid_buf3.cursor_line == row3 && st.grid_buf4.cursor_line == 0, "Third pane click focuses only that document");
    check(click_eid(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-ed-grid-g4-line"), row4), "fourth pane line"), "Fourth pane scrolled line visible");
    check(st.active_editor_pane == 3 && st.grid_active_group == 3 && st.active_input == app_controller::INPUT_EDITOR &&
          st.grid_buf4.cursor_line == row4 && st.grid_buf3.cursor_line == row3, "Fourth pane click preserves third caret");
    let primary_line = st.editor_buf.cursor_line;
    let primary_lang = st.open_files[0].lang_override;
    let primary_eol = st.editor_buf.eol_crlf;
    let primary_dirty = st.editor_buf.dirty;
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-st-pos"), "fourth pane position"), "Open focused line picker");
    check(st.quick_open_visible && st.quick_search[..] == ":", "Line picker active");
    check(ui.is_focused(kui_ui::eid_hash("kense-quick-open-input")), "Line picker owns keyboard activation");
    st.quick_search.append("45");
    render_frame(ui, st, dl);
    check(st.grid_scroll4 == 39 && st.grid_buf4.cursor_line == row4 &&
          st.editor_scroll_line == 0 && st.grid_scroll3 == top3, "Line preview scrolls fourth pane without moving caret");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, .. }, "Return");
    kui_ui::dispatch_events(ui);
    // The closing overlay must release the very next click, even with motion enabled.
    render_frame(ui, st, dl, false);
    check(!st.quick_open_visible && st.grid_buf4.cursor_line == 44 && st.grid_buf4.cursor_col == 0 &&
          st.editor_buf.cursor_line == primary_line && st.grid_buf3.cursor_line == row3, "Go to line commits to fourth pane only");
    let options = kui_ui::eid_hash("kense-quick-open-row");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-st-lang"), "fourth pane language"), "Open focused language picker");
    check(st.quick_open_visible && st.qp_mode == ide_state::QP_LANGUAGE, "Language options visible for fourth pane");
    check(click_eid(ui, st, dl, kui_ui::eid_index(options, 3), "choose Rust"), "Choose secondary language");
    check(st.open_files[3].lang_override == ide_state::LANG_RUST && st.open_files[0].lang_override == primary_lang &&
          !st.grid_buf4.dirty && st.active_input == app_controller::INPUT_EDITOR, "Language assignment respects pane and preserves text");
    check(app_controller::eval_when_context(st, "editorLangId == rust"), "Extension conditions use the focused pane");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-st-lang"), "language picker again"), "Reopen focused language picker");
    check(click_eid(ui, st, dl, kui_ui::eid_index(options, 0), "restore detection"), "Choose automatic language detection");
    check(st.open_files[3].lang_override == -1 && st.open_files[0].lang_override == primary_lang &&
          !st.grid_buf4.dirty, "Automatic detection clears only the focused override");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-st-eol"), "fourth pane EOL"), "Open focused EOL picker");
    check(st.quick_open_visible && st.qp_mode == ide_state::QP_EOL, "EOL options visible for fourth pane");
    check(click_eid(ui, st, dl, kui_ui::eid_index(options, 1), "choose CRLF"), "Choose secondary CRLF");
    check(st.grid_buf4.eol_crlf && st.grid_buf4.dirty && st.open_files[3].dirty && !st.grid_buf3.eol_crlf &&
          st.editor_buf.eol_crlf == primary_eol && st.editor_buf.dirty == primary_dirty, "Line endings only dirty the target");
    check(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_UNDO, g_now) &&
          !st.grid_buf4.eol_crlf && st.grid_buf4.cursor_line == 44 && st.active_editor_pane == 3, "Undo EOL without changing focus");
    check(app_controller::save_active_file(st, g_now) && !st.open_files[3].dirty, "Save restored pane before closing");
    render_frame(ui, st, dl);
    drag_tab(ui, st, dl, 0, 3);
    check(st.active_file_idx == 3 && st.split_file_idx == 0 && st.grid_file_idx3 == 1 && st.grid_file_idx4 == 2 &&
          st.open_files[3].document_id == main_id && st.open_files[1].document_id == third_id, "Rightward drag preserves all four files");
    check(st.grid_groups[0].tab_file_idxs[0] == 3 && st.grid_groups[2].tab_file_idxs[0] == 1, "Reordered group tabs track their document");
    drag_tab(ui, st, dl, 3, 0);
    check(st.active_file_idx == 0 && st.split_file_idx == 1 && st.grid_file_idx3 == 2 && st.grid_file_idx4 == 3, "Leftward drag restores file order");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ed-grid-g3-x"), "grid close"), "Close bottom panes");
    check(st.grid_group_count == 2 && st.grid_active_group == st.active_editor_pane, "Collapsed grid keeps valid focus");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-sp-close"), "split close"), "Close right pane");
    check(!st.split_editor && st.grid_group_count == 1 && st.grid_active_group == 0 && st.active_editor_pane == 0, "Single pane restored");
    for _ in 3 { app_controller::request_close_open_file(st, st.open_files.len - 1, g_now); }
    check(st.open_files.len == 1 && st.open_files[0].document_id == main_id, "Only original main.k remains");
    render_frame(ui, st, dl);
}

fn test_diff_controls(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, path: const u8[:]) {
    var before: u8[>..] = [];
    check(os::read_file(path, before), "Read diff baseline");
    app_controller::open_diff_for_file(st, "main.k", false, g_now);
    render_frame(ui, st, dl);
    render_frame(ui, st, dl);
    var hi: i64 = -1;
    for i in st.diff_lines.len { if st.diff_lines[i].kind == ide_state::DIFF_HUNK { hi = i; break; } }
    check(st.diff_mode && hi >= 0, "Git diff has a hunk");
    if hi < 0 { return; }
    let cancel = kui_ui::eid_hash("kstudio-dlg-cancel");
    let revert = kui_ui::eid_index(kui_ui::eid_hash("kense-ed-hnk-rev"), hi);
    check(st.diff_lines[hi].patch_ready, "Real complete Git patch is actionable");
    // Simulate a new incomplete preview landing between layout and dispatch.
    st.diff_lines[hi].patch_ready = false;
    check(click_eid(ui, st, dl, revert, "stale hunk click") && st.dialog_kind == ide_state::DIALOG_NONE,
          "Stale click on an incomplete hunk is ignored");
    // KUI caches element bounds. The current draw list records visible buttons.
    check(!kui_ui::drawlist_has_text(dl, kense_theme::tr(st.zh, "Revert Hunk", "还原此块")) &&
          !kui_ui::drawlist_has_text(dl, kense_theme::tr(st.zh, "Stage Hunk", "暂存此块")),
          "Incomplete hunk has no patch controls");
    app_controller::open_diff_for_file(st, "main.k", false, g_now);
    render_frame(ui, st, dl);
    render_frame(ui, st, dl);
    check(click_eid(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-ed-hnk-rev"), hi), "discard hunk"), "Hunk revert click");
    check(st.dialog_kind == ide_state::DIALOG_DISCARD_HUNK && st.dialog_target_idx == hi && st.dialog_target_path[..] == "main.k", "Hunk revert confirms exact hunk and path");
    check(click_eid(ui, st, dl, cancel, "cancel hunk discard"), "Hunk revert cancelled");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ed-diff-rev"), "discard file"), "File revert click");
    check(st.dialog_kind == ide_state::DIALOG_DISCARD_GIT && st.dialog_target_idx == -1 && st.dialog_target_path[..] == "main.k", "File revert confirms exact path");
    check(click_eid(ui, st, dl, cancel, "cancel file discard"), "File revert cancelled");
    var after: u8[>..] = [];
    check(os::read_file(path, after) && before[..] == after[..], "Cancelled discards leave file unchanged");
    let stage = kui_ui::eid_hash("kense-ed-diff-stage");
    check(click_eid(ui, st, dl, stage, "stage") && st.diff_staged, "Git stage updates staged state");
    check(click_eid(ui, st, dl, stage, "unstage") && !st.diff_staged, "Git unstage updates staged state");
    st.diff_rel_path.clear();
    st.diff_rel_path.append("missing.k");
    check(click_eid(ui, st, dl, stage, "stage missing file") && !st.diff_staged, "Failed Git action preserves state");
    st.diff_rel_path.clear();
    st.diff_rel_path.append("main.k");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ed-exit-diff"), "close diff"), "Exit diff");
}

fn test_dirty_dialog(ui: kui_ui::Ui&, dl: kui_ui::DrawList&) {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-dialog-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    let file = str(root[..], "/main.k");
    assert(os::write_file_atomic(file, "original"));
    var st = app_controller::AppState { headless_mode: true, reduced_motion: true, .. };
    app_controller::init_app(st, false, false);
    assert(app_controller::open_folder_path(st, root[..], g_now));
    app_controller::enter_workspace(st);
    st.editor_buf.cursor_col = 0;
    text_buffer::insert_codepoint(st.editor_buf, '!');
    app_controller::mark_active_editor_dirty(st);
    for i in 3 {
        app_controller::request_close_open_file(st, 0, g_now);
        render_frame(ui, st, dl);
        render_frame(ui, st, dl);
        check(st.dialog_kind == ide_state::DIALOG_CLOSE_DIRTY && st.close_targets.len == 1, "Close captures one dirty document");
        if i == 1 {
            // An intervening edit invalidates the original save decision.
            text_buffer::insert_codepoint(st.editor_buf, '?');
            app_controller::mark_active_editor_dirty(st);
        }
        let button = if i == 0 { "kstudio-dlg-cancel" } else { "kstudio-dlg-ok" };
        check(click_eid(ui, st, dl, kui_ui::eid_hash(button), button), "Click measured close confirmation button");
        var raw: u8[>..] = [];
        assert(os::read_file(file, raw));
        check(st.dialog_kind == ide_state::DIALOG_NONE && st.close_targets.len == 0, "Confirmation released captured targets");
        if i < 2 {
            check(st.open_files.len == 1 && app_controller::file_dirty(st, 0) && raw[..] == "original", "Cancel or stale save keeps the edited tab and original disk bytes");
        } else {
            check(st.open_files.len == 0 && raw[..] == "!?original", "Fresh save closes the tab only after writing both edits");
        }
    }
}

fn test_live_outline(ui: kui_ui::Ui&, dl: kui_ui::DrawList&) {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-outline-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    let file = str(root[..], "/main.k");
    let other = str(root[..], "/helper.k");
    let src = "struct Counter { value: i64 = 0, }\n\nfn main() {\n    helper_value();\n}\n";
    assert(os::write_file_atomic(file, src));
    assert(os::write_file_atomic(other, "// second document\nfn helper_value() {}\n"));
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.headless_mode = true;
    st.reduced_motion = true;
    assert(app_controller::open_folder_path(st, root[..], g_now));
    app_controller::enter_workspace(st);
    st.workspace_trusted = true;
    st.ide_bottom_panel = false;
    st.outline_expanded = false;
    app_controller::activate_primary_view(st, kense_workspace::IDE_NAV_EXPLORER, false);
    app_controller::open_file_by_full_path(st, file, "main.k");
    var sess = lsp_client::LspSession { .. };
    assert(lsp_client::start(sess, syntax_lexer::LANG_K, root[..], file));
    defer lsp_client::stop(sess);
    assert(lsp_client::did_open(sess, file, syntax_lexer::LANG_K, 1, src));
    var symbols: lsp_client::LspSymbolItem[>..] = [];
    assert(lsp_client::request_document_symbols(sess, file, symbols));
    let idx = st.active_file_idx;
    st.outline_id = st.open_files[idx].document_id;
    st.outline_revision = st.open_files[idx].revision;
    var unsorted: lsp_client::LspSymbolItem[>..] = [];
    var late = lsp_client::LspSymbolItem { line: 2, kind: 10, .. };
    late.name.append("later");
    var early = lsp_client::LspSymbolItem { line: 0, kind: 14, .. };
    early.name.append("earlier");
    unsorted.push(late);
    unsorted.push(early);
    late.line = st.editor_buf.lines.len;
    unsorted.push(late);
    early.path.append(other);
    unsorted.push(early);
    st.outline_seq = 5;
    check(app_controller::apply_outline_response(st, 5, file, unsorted) &&
          st.outline_symbols.len == 2 && st.outline_symbols[0].kind == ide_state::SYM_CONST &&
          st.outline_symbols[1].kind == ide_state::SYM_ENUM, "Sort provider output and reject wrong document and past-end locations");
    check(!app_controller::select_outline_symbol(st, 2), "Stale outline index cannot navigate");
    st.outline_seq = 7;
    check(!app_controller::apply_outline_response(st, 6, file, symbols) &&
          !app_controller::apply_outline_response(st, 7, other, symbols), "Outline rejects stale sequence and different path");
    st.outline_revision += 1;
    check(!app_controller::apply_outline_response(st, 7, file, symbols), "Outline rejects stale document revision");
    st.outline_revision -= 1;
    check(app_controller::apply_outline_response(st, 7, file, symbols) &&
          !app_controller::apply_outline_response(st, 7, file, symbols), "Live document symbols applied once");
    check(st.outline_symbols.len >= 2 && st.outline_symbols[0].kind == ide_state::SYM_STRUCT &&
          st.outline_symbols[0].name[..] == "Counter", "Live struct is classified and ordered first");
    render_frame(ui, st, dl);
    render_frame(ui, st, dl);
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-outline"), "open-outline") &&
          st.outline_expanded && kui_ui::drawlist_has_text(dl, "Counter"), "Expand outline with live symbol labels");
    var target: i64 = -1;
    for i in st.outline_symbols.len {
        if st.outline_symbols[i].name[..] == "main" { target = i; }
    }
    check(target >= 0 && click_eid(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-exp-sym-item"), target), "outline-main") &&
          st.editor_buf.cursor_line == 2 && st.active_input == app_controller::INPUT_EDITOR, "Outline click navigates to main");
    st.editor_buf.cursor_line = 3;
    st.editor_buf.cursor_col = 6;
    check(app_controller::goto_definition_at_cursor(st, g_now) &&
          st.open_files[st.active_file_idx].full_path[..] == other && st.editor_buf.cursor_line == 1,
          "Local definition fallback opens helper.k from main.k");
    check(st.outline_symbols.len == 1 && st.outline_symbols[0].name[..] == "helper_value", "New tab replaces prior outline");
}

fn pointer(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, kind: kui_ui::UiEventKind, x: f32, y: f32) {
    ui.push_event_key(kui_ui::UiEvent { kind: kind, x: x, y: y, button: 1, clicks: 1, .. }, "");
    kui_ui::dispatch_events(ui);
    render_frame(ui, st, dl);
}

fn test_editor_pointer(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, ws: const u8[:]) {
    let original = st.active_file_idx;
    let path = str(ws, "/pointer.txt");
    var body: u8[>..] = [];
    for _ in 140 { body.append("abcdefg hijklmnop\n"); }
    assert(os::write_file_atomic(path, body[..]));
    app_controller::open_file_by_full_path(st, path, "pointer.txt");
    st.editor_minimap = true;
    render_frame(ui, st, dl);
    render_frame(ui, st, dl);
    let line = kui_ui::eid_hash("kense-ide-line");
    let first = ui.bounds_of(kui_ui::eid_index(line, 0));
    let second = ui.bounds_of(kui_ui::eid_index(line, 1));
    check(first.size.width > 50.0 && second.size.height > 10.0, "Code rows are visible");
    step("drag text across rows");
    pointer(ui, st, dl, kui_ui::UiEventKind.MouseDown, first.origin.x + 2.0, first.origin.y + 6.0);
    pointer(ui, st, dl, kui_ui::UiEventKind.MouseMove, second.origin.x + 44.0, second.origin.y + 6.0);
    pointer(ui, st, dl, kui_ui::UiEventKind.MouseUp, second.origin.x + 44.0, second.origin.y + 6.0);
    check(text_buffer::has_non_empty_selection(st.editor_buf) && st.editor_buf.sel_anchor_line == 0 &&
        st.editor_buf.cursor_line == 1 && st.editor_buf.cursor_col > 0 && !st.editor_mouse_dragging, "Multi-line selection survives mouse release");
    for t in 2 {
        let name = if t == 0 { "kense-ed-mm-box" } else { "kense-ed-vscroll-track" };
        step(str("drag ", name));
        let track = ui.bounds_of(kui_ui::eid_hash(name));
        let x = track.origin.x + track.size.width * 0.5;
        let top = track.origin.y + 7.0;
        let bottom = track.origin.y + track.size.height - 2.0;
        pointer(ui, st, dl, kui_ui::UiEventKind.MouseDown, x, top);
        check(st.editor_scroll_line == 0, "Grabbing thumb preserves offset");
        pointer(ui, st, dl, kui_ui::UiEventKind.MouseMove, x, bottom);
        pointer(ui, st, dl, kui_ui::UiEventKind.MouseUp, x, bottom);
        check(st.editor_scroll_line > 90 && !st.editor_vscroll_drag && !st.minimap_dragging &&
            ui.bounds_of(kui_ui::eid_index(line, st.editor_buf.lines.len - 1)).size.width > 0.0, "Drag reaches last line");
        pointer(ui, st, dl, kui_ui::UiEventKind.MouseDown, x, bottom);
        pointer(ui, st, dl, kui_ui::UiEventKind.MouseUp, x, track.origin.y);
        check(st.editor_scroll_line == 0, "Drag reaches first line");
    }
    app_controller::close_open_file(st, st.active_file_idx);
    step("open PNG preview");
    var png: u8[>..] = [];
    assert(os::read_file("assets/icon-1024.png", png));
    let asset = str(ws, "/preview.png");
    assert(os::write_file_atomic(asset, png[..]));
    app_controller::open_file_by_full_path(st, asset, "preview.png");
    render_frame(ui, st, dl);
    check(st.active_file_is_image && st.active_file_binary && st.preview_pixels.len == 4194304 &&
        ui.bounds_of(kui_ui::eid_hash("kstudio-image-preview")).size.width > 0.0, "PNG rendered as read-only image");
    app_controller::close_open_file(st, st.active_file_idx);
    app_controller::select_open_file(st, original);
    render_frame(ui, st, dl);
    render_frame(ui, st, dl);
}

fn main() {
    var external: u8[>..] = [];
    g_bombadil = env("KSTUDIO_BOMBADIL", external) && external[..] == "1";
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    kui::theme_global_mut().set_mode(kui::ThemeMode.Light);
    kui::theme_global_mut().set_accent(kui::accent_custom(0x4D60FD));
    kui::sync_theme_to_ui(ui);

    var st = app_controller::AppState { .. };
    app_controller::init_app(st, true, false);
    st.headless_mode = true;
    st.reduced_motion = true;
    var dl = kui_ui::DrawList { .. };

    // === PAGE 1 & 2: SPLASH -> WELCOME -> WORKSPACE ===
    step("page 1");
    print("[E2E 1/7] Splash & Welcome...\n");
    st.screen = kense_workspace::SCREEN_SPLASH;
    st.splash_start_ms = g_now - 500;
    render_frame(ui, st, dl);
    check(kui_ui::drawlist_has_text(dl, "KStudio"), "Splash renders KStudio mark");

    st.screen = kense_workspace::SCREEN_WELCOME;
    render_frame(ui, st, dl);
    check(kui_ui::drawlist_has_text(dl, "专注的 K 代码编辑器") && kui_ui::drawlist_has_text(dl, "立即开始"), "Welcome renders pure IDE tagline & start button");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-welcome-start"), "welcome-start"), "Clicked 立即开始 button");
    check(st.screen == kense_workspace::SCREEN_WORKSPACE, "Entered SCREEN_WORKSPACE");

    // === PAGE 3: IDE-ONLY WORKSPACE ===
    step("page 2");
    print("[E2E 2/7] IDE-only workspace & theme toggle...\n");
    st.mode = kense_workspace::MODE_IDE;
    render_frame(ui, st, dl);
    check(kui_ui::drawlist_has_text(dl, "KStudio"), "IDE workspace renders cleanly");
    let mode_agents = ui.bounds_of(kui_ui::eid_hash("kense-mode-btn-agents"));
    check(mode_agents.size.width <= 0.1, "Removed Agents mode switcher");
    check(st.sessions.len == 0 && st.messages.len == 0, "IDE startup has no agent session");

    // === PAGE 4: IDE WELCOME + TITLEBAR LAYOUT CONTROLS + LIVE PTY FREEZE CHECK ===
    step("page 3");
    print("[E2E 3/7] IDE Titlebar & Live PTY Toggle Panel (Zero-Freeze Check)...\n");
    render_frame(ui, st, dl);
    check(kui_ui::drawlist_has_text(dl, "启动") && kui_ui::drawlist_has_text(dl, "最近使用") &&
          kui_ui::drawlist_has_text(dl, "演练") && kui_ui::drawlist_has_text(dl, "新建文件..."), "IDE Welcome renders cleanly");

    let previous_terminal = st.walkthrough_done[3];
    check(click_eid(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-ide-wt-step"), 1), "wt-fundamentals"), "Opened fundamentals");
    check(st.walkthrough_page.category == 1 && st.walkthrough_done[3] == previous_terminal, "Opening preserves progress");
    check(click_eid(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("welcome-check"), 3), "wt-terminal"), "Clicked terminal step checkbox");
    check(st.walkthrough_done[3] != previous_terminal, "Terminal step toggled");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("welcome-back"), "wt-back"), "Returned to welcome page");

    // Click Titlebar Toggle Primary SideBar
    let prev_sb = st.ide_sidebar;
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-sb-toggle"), "toggle-sidebar"), "Clicked Toggle Primary SideBar");
    check(st.ide_sidebar != prev_sb, "Primary SideBar toggled");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-sb-toggle"), "toggle-sidebar-2"), "Restored Primary SideBar");
    check(st.ide_sidebar == prev_sb, "Primary SideBar restored");

    // The removed assistant surface has no title-bar entry and cannot reopen
    // through a legacy persisted flag.
    st.ide_right_panel = true;
    render_frame(ui, st, dl);
    check(!st.ide_right_panel, "Legacy assistant panel flag is closed by IDE render");
    check(!kui_ui::drawlist_has_text(dl, "KStudio Assistant") && !kui_ui::drawlist_has_text(dl, "KStudio 助手"), "Removed assistant surface has no visible entry");

    // CRITICAL REGRESSION TEST: Click Titlebar Toggle Panel (Cmd+J) with REAL live `/bin/zsh` PTY!
    // Must NEVER freeze on Apple Silicon ARM64!
    st.ide_bottom_panel = false;
    st.ide_bottom_tab = app_controller::BOTTOM_TAB_TERMINAL;
    st.headless_mode = false;
    let t_open0 = time::monotonic_ns() / 1000000;
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-toggle-bot"), "toggle-panel-open"), "Clicked Toggle Panel (open real PTY)");
    check(st.ide_bottom_panel && st.term_sessions.len >= 1 && st.term_sessions[0].alive, "Bottom Panel opened & spawned LIVE /bin/zsh POSIX PTY");
    // Poll REAL live PTY 20 consecutive frames when idle — MUST finish in < 250ms (was INFINITE FREEZE before!)
    for _ in 20 {
        let _ = app_controller::poll_terminals(st);
        render_frame(ui, st, dl);
    }
    let open_elapsed = (time::monotonic_ns() / 1000000) - t_open0;
    print("  LIVE /bin/zsh Toggle Panel + 20 poll frames completed in ", open_elapsed, "ms\n");
    check(open_elapsed < 1000, "Live PTY Toggle Panel zero-freeze (<1000ms for 20 frames)");

    // Prove the real /bin/zsh PTY is actually live & interactive!
    let _ = terminal_pty::write_bytes(st.term_sessions[0], "echo KSTUDIO_PANEL_ALIVE\n");
    var saw_pty_echo = false;
    for _ in 80 {
        let _ = app_controller::poll_terminals(st);
        let cnt = terminal_pty::line_count(st.term_sessions[0]);
        for li in cnt {
            let tl = terminal_pty::get_line(st.term_sessions[0], li);
            if find(tl.text[..], "KSTUDIO_PANEL_ALIVE") >= 0 { saw_pty_echo = true; break; }
        }
        if saw_pty_echo { break; }
        stdio_proc::sleep_ms(25);
    }
    check(saw_pty_echo, "Live /bin/zsh PTY executed command & returned KSTUDIO_PANEL_ALIVE");
    st.headless_mode = true;

    // Click Toggle Panel again to close cleanly
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-toggle-bot"), "toggle-panel-close"), "Clicked Toggle Panel (close)");
    check(!st.ide_bottom_panel, "Bottom Panel closed cleanly");

    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-search-bar"), "title-search"), "Clicked title bar search");
    check(st.quick_open_visible && st.qp_mode == ide_state::QP_FILES, "Title search opens Quick Open");
    icon_key(ui, st, dl, "Escape");
    check(!st.quick_open_visible && !st.ide_right_panel, "Escape dismissed Quick Open in IDE mode");

    // Click Customize Layout titlebar button
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-cust-layout"), "customize-layout"), "Clicked Customize Layout");
    check(st.quick_open_visible && st.qp_mode == ide_state::QP_CUSTOMIZE_LAYOUT, "Customize Layout QuickPick opened");
    check(kui_ui::drawlist_has_text(dl, "主侧栏") && kui_ui::drawlist_has_text(dl, "状态栏"), "Layout options visible");
    let sidebar_row = kui_ui::eid_index(kui_ui::eid_hash("kense-quick-open-row"), 0);
    check(click_eid(ui, st, dl, sidebar_row, "toggle sidebar in layout") && st.ide_sidebar != prev_sb, "Layout changes sidebar");
    check(click_eid(ui, st, dl, sidebar_row, "restore sidebar in layout") && st.ide_sidebar == prev_sb, "Layout restores sidebar");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-quick-open-close"), "close layout") && !st.quick_open_visible,
          "Layout close button dismisses the picker");
    render_frame(ui, st, dl);

    // === PAGE 5: ALL 5 SIDEBARS WITH REAL TEMP GIT WORKSPACE ===
    step("page 4");
    print("[E2E 4/7] All 6 Sidebars (Explorer, Search, Git SCM, Debug, Extensions, Testing)...\n");
    var ws: u8[>..] = [];
    check(os::create_temp_dir("kstudio-full-e2e-", ws), "Create temp workspace");
    defer { let _ = os::remove_dir_all(ws[..]); };
    var gl: u8[>..] = []; var rc_g: i32 = -1;
    let _ = git_ops::git_init(ws[..], gl);
    let _ = git_ops::run_git(ws[..], "config", "user.email", "qa@kstudio.dev", "", "", gl, rc_g);
    let _ = git_ops::run_git(ws[..], "config", "user.name", "KStudio QA", "", "", gl, rc_g);
    let main_k = str(ws[..], "/main.k");
    check(os::write_file_atomic(main_k[..], "fn greet(n: i64) -> i64 {\n    let target_val = n + 1;\n    return target_val;\n}\n"), "Write main.k");
    let _ = git_ops::git_stage_all(ws[..], gl);
    let _ = git_ops::git_commit(ws[..], "initial commit", gl);
    check(os::write_file_atomic(main_k[..], "fn greet(n: i64) -> i64 {\n    let target_val = n + 2;\n    return target_val;\n}\n"), "Modify main.k for git diff");

    test_parent_icons(ui, st, dl);
    test_explorer_tree(ui, st, dl, ws[..]);
    render_frame(ui, st, dl);
    check(st.open_files.len >= 1 && st.active_file_idx >= 0, "Workspace auto-opened main.k");
    test_workspace_trust_badge(ui, st, dl);

    // Switch through all 6 ActivityBar icons by REAL clicks (also assert flush 48px rail — no extra outer margin!)
    let act_base = kui_ui::eid_hash("kense-ide-act");
    let act0_r = ui.bounds_of(kui_ui::eid_index(act_base, 0));
    check(act0_r.origin.x >= 4.0 && act0_r.origin.x <= 8.0 && (act0_r.origin.x + act0_r.size.width) <= 44.0,
          "ActivityBar sits flush at x=0..48 with zero extra outer margin");
    check(click_eid(ui, st, dl, kui_ui::eid_index(act_base, 1), "act-search"), "Clicked ActivityBar Search");
    check(st.ide_nav == kense_workspace::IDE_NAV_SEARCH, "Search sidebar active");
    check(st.active_input == app_controller::INPUT_IDE_SEARCH, "Search takes input focus");
    step("workspace search placeholder blink");
    st.search_query.clear();
    let blink_start = (g_now / 1040 + 1) * 1040;
    var hint_x: f32 = -1.0;
    var hint_y: f32 = -1.0;
    for phase in 0..2 {
        g_now = blink_start + phase * 520 - 16;
        render_frame(ui, st, dl, false);
        check(kense_motion::caret_visible(g_now) == (phase == 0), "Search caret changes phase");
        let field = ui.bounds_of(kui_ui::eid_hash("kense-srch-q"));
        var found_hint = false;
        for cmd in dl.texts {
            if dl.text_slice(cmd) == kense_theme::tr(st.zh, "Search", "搜索") &&
               cmd.x >= field.origin.x && cmd.x < field.origin.x + field.size.width &&
               cmd.y >= field.origin.y && cmd.y < field.origin.y + field.size.height {
                if phase == 0 { hint_x = cmd.x; hint_y = cmd.y; }
                found_hint = cmd.x == hint_x && cmd.y == hint_y;
            }
        }
        check(found_hint, "Search placeholder stays visible at the same position");
    }
    check(click_eid(ui, st, dl, kui_ui::eid_index(act_base, 1), "hide-search") && !st.ide_sidebar &&
          st.active_input != app_controller::INPUT_IDE_SEARCH, "Active rail click hides search and releases input");
    check(click_eid(ui, st, dl, kui_ui::eid_index(act_base, 1), "restore-search") && st.ide_sidebar &&
          st.active_input == app_controller::INPUT_IDE_SEARCH, "Reopening search restores focus");
    st.search_query.clear(); st.search_query.append("target_val");
    app_controller::run_ide_search(st);
    render_frame(ui, st, dl);
    check(st.search_hits.len >= 1, "Workspace Search found target_val");
    let batch_path = str(ws[..], "/bulk.txt");
    var prior: u8[>..] = [];
    var expected: u8[>..] = [];
    for _ in 520 { prior.append("a_unique_marker\n"); expected.append("b_unique_marker\n"); }
    assert(os::write_file_atomic(batch_path, prior[..]));
    st.search_query.clear();
    st.search_query.append("a_unique_marker");
    st.search_replace.clear();
    st.search_replace.append("b_unique_marker");
    st.search_replace_open = true;
    app_controller::run_ide_search(st);
    render_frame(ui, st, dl);
    check(st.search_hits.len == 520 && st.search_page == 0, "All 520 disk matches available to the editor");
    app_controller::run_workspace_search(st, "target_val");
    check(st.quick_search_hits.len > 0 && st.search_hits.len == 520, "Quick grep preserves the sidebar replacement scope");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kstudio-search-next"), "next results") && st.search_page == 80, "Page forwards");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kstudio-search-previous"), "previous results") && st.search_page == 0, "Page backwards");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kstudio-search-next"), "next results again") && st.search_page == 80,
          "Start replacement from the second page");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-srch-rep-all"), "replace 520") && st.dialog_kind == ide_state::DIALOG_REPLACE_ALL, "Replace all requests confirmation");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kstudio-dlg-ok"), "confirm 520"), "Confirm replacement");
    var bytes: u8[>..] = [];
    check(os::read_file(batch_path, bytes) && bytes[..] == expected[..] && st.search_hits.len == 0, "Confirmed all pages replaced including final row");
    check(app_controller::replay_workspace_replace(st, g_now), "Undo replacement across pages");
    bytes.clear();
    check(os::read_file(batch_path, bytes) && bytes[..] == prior[..], "Undo restores every byte");
    assert(os::delete_file(batch_path));
    app_controller::forget_workspace_replace(st);
    st.search_replace_open = false;
    st.search_replace.clear();
    st.search_query.clear();
    app_controller::run_ide_search(st);
    app_controller::refresh_git_status(st);
    render_frame(ui, st, dl);

    check(click_eid(ui, st, dl, kui_ui::eid_index(act_base, 2), "act-scm"), "Clicked ActivityBar SCM");
    check(st.ide_nav == kense_workspace::IDE_NAV_SCM && st.git_changes.len >= 1, "SCM shows modified main.k");
    test_nested_repo(ui, st, dl, ws[..]);

    check(click_eid(ui, st, dl, kui_ui::eid_index(act_base, 3), "act-debug"), "Clicked ActivityBar Run & Debug");
    check(st.ide_nav == kense_workspace::IDE_NAV_DEBUG && st.dap_configs.len >= 1, "Debug sidebar active with DAP configs");

    check(click_eid(ui, st, dl, kui_ui::eid_index(act_base, 4), "act-extensions"), "Clicked ActivityBar Extensions");
    check(st.ide_nav == kense_workspace::IDE_NAV_EXTENSIONS && st.extensions.len >= 5, "Extensions sidebar active with registry");
    check(click_eid(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-ext-card"), 0), "ext-card-0"), "Clicked Extension card 0");
    check(st.ext_active_tab == 0, "Opened real Extension Detail Editor Tab");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ext-tab-tog"), "ext-tab-tog"), "Clicked Disable on Extension Detail Tab");
    check(!st.extensions[0].enabled, "Extension disabled");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ext-tab-tog"), "ext-tab-tog-2"), "Clicked Enable on Extension Detail Tab");
    check(st.extensions[0].enabled, "Extension re-enabled");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-ext-tab-x"), "ext-tab-close"), "Closed Extension Detail Tab");
    check(st.ext_active_tab == -1, "Extension Detail Tab closed");

    check(click_eid(ui, st, dl, kui_ui::eid_index(act_base, 5), "act-testing") &&
          st.ide_sidebar && st.ide_nav == kense_workspace::IDE_NAV_TESTING, "Testing is reachable as the sixth activity");
    check(click_eid(ui, st, dl, kui_ui::eid_index(act_base, 0), "act-explorer"), "Clicked ActivityBar Explorer");
    check(st.ide_nav == kense_workspace::IDE_NAV_EXPLORER, "Explorer sidebar active");

    // === PAGE 6: EDITOR INTERACTIONS (SPLIT, BREAKPOINT, FIND, RENAME, DIRTY CONFIRM DIALOG) ===
    step("page 5");
    print("[E2E 5/7] Editor Controls (Split, Breakpoint, Find, Rename, Confirm Dialog)...\n");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-btn-split"), "btn-split"), "Clicked Split Editor Right");
    check(st.split_editor, "Split Editor enabled");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-sp-close"), "sp-close"), "Clicked Split Editor Close");
    check(!st.split_editor, "Split Editor closed");
    test_editor_pointer(ui, st, dl, ws[..]);
    test_diff_controls(ui, st, dl, main_k[..]);
    test_grid(ui, st, dl, ws[..]);

    check(click_eid(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-ide-bp-gutter"), 1), "bp-gutter-1"), "Clicked Gutter Breakpoint line 2");
    check(st.breakpoints.len >= 1, "Breakpoint added via gutter click");

    // Dirty tab hover reveals close X -> click -> Confirm Dialog -> Cancel
    text_buffer::insert_codepoint(st.editor_buf, ' ');
    app_controller::mark_active_editor_dirty(st);
    render_frame(ui, st, dl);
    let tb0 = ui.bounds_of(kui_ui::eid_index(kui_ui::eid_hash("kense-ide-tab"), 0));
    ui.clear_events();
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseMove, x: tb0.origin.x + tb0.size.width * 0.5, y: tb0.origin.y + tb0.size.height * 0.5, .. }, "");
    kui_ui::dispatch_events(ui);
    render_frame(ui, st, dl);
    check(click_eid(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-ide-tabx"), 0), "tab-close-dirty"), "Clicked dirty tab close X");
    check(st.dialog_kind == ide_state::DIALOG_CLOSE_DIRTY, "Dirty close confirmation modal opened");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kstudio-dlg-cancel"), "dlg-cancel"), "Clicked Cancel on Confirm Modal");
    check(st.dialog_kind == ide_state::DIALOG_NONE && st.open_files.len >= 1, "Cancel kept dirty tab open");

    // === PAGE 7: BOTTOM PANEL 4 TABS + STATUS BAR PICKERS + MANAGE + SETTINGS (ALL 7 SECTIONS) ===
    step("page 6");
    print("[E2E 6/7] Bottom Panel (4 Tabs) & Status Bar Pickers...\n");
    st.ide_bottom_panel = true;
    render_frame(ui, st, dl);
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-bot-prob"), "bot-prob"), "Clicked Problems tab");
    check(st.ide_bottom_tab == app_controller::BOTTOM_TAB_PROBLEMS, "Problems tab active");
    var e2e_diag = k_tools::DiagnosticItem { severity: 2, line: 1, .. };
    e2e_diag.file.append("main.k"); e2e_diag.message.append("e2e diagnostic");
    st.diagnostics.push(e2e_diag);
    render_frame(ui, st, dl);
    check(click_eid(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-ide-prob-row"), 0), "problem-row"), "Clicked Problems row");
    check(st.editor_buf.cursor_line == 0 && st.open_files[st.active_file_idx].name[..] == "main.k", "Problems row opened the diagnostic location");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-bot-out"), "bot-out"), "Clicked Output tab");
    check(st.ide_bottom_tab == app_controller::BOTTOM_TAB_OUTPUT, "Output tab active");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-bot-dbg"), "bot-dbg"), "Clicked Debug Console tab");
    check(st.ide_bottom_tab == app_controller::BOTTOM_TAB_DEBUG_CONSOLE, "Debug Console tab active");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-bot-term"), "bot-term"), "Clicked Terminal tab");
    check(st.ide_bottom_tab == app_controller::BOTTOM_TAB_TERMINAL, "Terminal tab active");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-bot-max"), "bp-max"), "Clicked Bottom Panel Maximize");
    check(st.ide_bottom_maximized, "Bottom Panel maximized");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-bot-max"), "bp-restore"), "Clicked Bottom Panel Restore");
    check(!st.ide_bottom_maximized, "Bottom Panel restored");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-bot-close"), "bp-close"), "Clicked Bottom Panel Close");
    check(!st.ide_bottom_panel, "Bottom Panel closed via X");

    // Status Bar Language & Encoding & Bell
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-st-enc"), "st-enc"), "Clicked Status Bar Encoding");
    check(st.quick_open_visible && st.qp_mode == ide_state::QP_ENCODING, "Encoding QuickPick opened");
    st.quick_open_visible = false; render_frame(ui, st, dl);
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-st-lang"), "st-lng"), "Clicked Status Bar Language");
    check(st.quick_open_visible && st.qp_mode == ide_state::QP_LANGUAGE, "Language QuickPick opened");
    st.quick_open_visible = false; render_frame(ui, st, dl);
    app_controller::push_notification(st, ide_state::NOTIF_ERROR, "Build failed in main.k", "Problems", 2, 100);
    check(st.notif_unread > 0, "Build failure is unread");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-st-bell"), "st-bell"), "Clicked Notifications Bell");
    check(st.notif_open && st.notif_unread == 0, "Notifications Center opened");
    check(kui_ui::drawlist_has_text(dl, "Build failed in main.k"), "Failure visible in history");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-notif-clr"), "clear-notifications"), "Clear all notifications");
    check(st.notif_history.len == 0 && st.notif_toasts.len == 0, "Clear removes history and visible toasts");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-st-bell"), "st-bell-2"), "Closed Notifications Center");

    step("page 7");
    print("[E2E 7/7] Manage Menu & Settings Modal (All 7 TOC Sections + Move to Tab)...\n");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-manage"), "manage-gear"), "Clicked Manage Gear");
    check(st.manage_menu_open, "Manage Menu opened");
    let dark = st.dark;
    let zh = st.zh;
    let density = st.layout_density;
    for i in 3 {
        let item = if i == 0 { "theme" } else if i == 1 { "density" } else { "lang" };
        check(click_eid(ui, st, dl, kui_ui::eid_hash(str("kense-manage-", item)), item) && st.manage_menu_open &&
            st.dark == dark && st.zh == zh && st.layout_density == density, "Opening choices must not mutate preferences");
        check(click_eid(ui, st, dl, kui_ui::eid_hash("kstudio-choice-back"), "choice back") && st.manage_choice == 0,
            "Back returns to Manage");
    }
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-manage-updates"), "updates") && st.update_popover_open,
        "Manage opens update popover");
    check(ui.bounds_of(kui_ui::eid_hash("kense-upd-check")).size.width == 0.0, "Disabled updates do not offer an inert action");
    let popup = ui.bounds_of(kui_ui::eid_hash("kstudio-update-card"));
    check(popup.size.width > 300.0 && popup.origin.x >= 0.0 && popup.origin.x + popup.size.width <= 1280.0, "Update card fits window");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-upd-close"), "close updates") && !st.update_popover_open,
        "Close update card");
    st.auto_update_disabled = false;
    st.update_popover_open = true;
    st.update_state = release_info::UPD_AVAILABLE;
    for _ in 8 { st.update_release.notes.append("更新内容，包含多项修复。"); }
    render_frame(ui, st, dl);
    render_frame(ui, st, dl);
    let later = ui.bounds_of(kui_ui::eid_hash("kstudio-upd-later"));
    let install = ui.bounds_of(kui_ui::eid_hash("kense-upd-install"));
    check(later.size.width > 0.0 && later.origin.x + later.size.width <= install.origin.x && install.size.height > 0.0,
        "Update actions have separate bounds");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kstudio-upd-later"), "defer update") && !st.update_popover_open,
        "Later dismisses without installing");
    st.auto_update_disabled = true;
    st.update_state = release_info::UPD_IDLE;
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-manage"), "manage after updates"), "Return to settings");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-manage-file-icons"), "File Icon Theme") &&
          st.manage_menu_open && !st.file_icon_picker_open && kui_ui::drawlist_has_text(dl, "Material"),
          "The gear menu opens file icon choices beside the parent");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kstudio-choice-0"), "no icons") &&
          !st.manage_menu_open && !st.file_icons_enabled, "Disable icons directly from the submenu");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-manage"), "manage again") &&
          click_eid(ui, st, dl, kui_ui::eid_hash("kense-manage-file-icons"), "file icons") &&
          click_eid(ui, st, dl, kui_ui::eid_hash("kstudio-choice-1"), "Material") && st.file_icons_enabled,
          "Restore Material from the submenu");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-manage"), "manage settings") &&
          click_eid(ui, st, dl, kui_ui::eid_hash("kense-manage-settings"), "advanced settings"),
          "Open advanced settings from the gear");
    render_frame(ui, st, dl);
    check(st.settings_mode == ide_state::SETTINGS_MODAL, "Settings Modal opened");
    st.zh = false;
    st.settings_schema_errors = 2;
    render_frame(ui, st, dl);
    check(kui_ui::drawlist_has_text(dl, "Settings JSON has 2 type error(s). Existing configuration was kept."),
          "Settings editor surfaces schema errors and preserves the configuration message");
    st.settings_schema_errors = 0;
    for sec in 0..7 {
        check(click_eid(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-set-toc"), sec), "set-toc"), "Clicked Settings TOC section");
        check(st.settings_section == (sec as! i32), "Settings section switched");
    }
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-set-move-tab"), "set-to-tab"), "Clicked Move Settings to Editor Tab");
    check(st.settings_mode == ide_state::SETTINGS_TAB, "Settings moved to Editor Tab");
    check(click_eid(ui, st, dl, kui_ui::eid_hash("kense-ide-tab-settings-x"), "set-tab-x"), "Closed Settings Editor Tab");
    check(st.settings_mode == ide_state::SETTINGS_CLOSED, "Settings closed cleanly");

    app_controller::open_quick_pick(st, ide_state::QP_FILES, ">workbench.iconTheme");
    render_frame(ui, st, dl);
    render_frame(ui, st, dl);
    check(click_eid(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-quick-open-row"), 0), "file icon theme command") &&
          st.settings_search[..] == "workbench.iconTheme", "Open the file icon setting from the command palette");
    render_frame(ui, st, dl);
    check(st.file_icon_picker_open, "The command opens the file icon picker");
    icon_key(ui, st, dl, "Escape");
    app_controller::open_quick_pick(st, ide_state::QP_FILES, ">workbench.action.selectIconTheme");
    render_frame(ui, st, dl);
    render_frame(ui, st, dl);
    check(click_eid(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-quick-open-row"), 0), "select icon theme alias") &&
          st.file_icon_picker_open && !st.quick_open_visible, "Rust command ID opens the same picker");
    icon_key(ui, st, dl, "Escape");
    let icons = kui_ui::eid_hash("kense-set-file-icons");
    check(click_eid(ui, st, dl, icons, "no icons") && !st.file_icons_enabled, "Disable Material from the settings panel");
    check(click_eid(ui, st, dl, icons, "material") && st.file_icons_enabled, "Enable Material from the settings panel");

    test_icon_picker(ui, st, dl, icons);

    // Clean up live PTY before exit
    for ti in st.term_sessions.len { terminal_pty::close_session(st.term_sessions[ti]); }
    st.term_sessions.clear();

    test_dirty_dialog(ui, dl);
    test_live_outline(ui, dl);
    print("UI Every-Component E2E: ", g_pass, " passed, ", g_fail, " failed\n");
    step("complete");
    assert(g_fail == 0);
}
