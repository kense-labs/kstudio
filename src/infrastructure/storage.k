// Kense Infrastructure Layer: Atomic Local Persistence & Built-in Skills Materializer.
// Stores preferences (`desktop.json`), agent sessions (`sessions.json`), and materializes
// all 13 built-in Kburn/Klang skills to `./kstudio/builtin/skills/` (with digest check).

namespace kense_storage;

import std;
import src.domain.profile_catalog;
import src.domain.editor_policy;
import src.domain.preferences;
import os;
import crypto;
import hex;
import src.domain.window_routing;
import json;
import dictionary;
import src.domain.json_codec;
import src.domain.json_schema;
import src.domain.workspace;
import src.domain.workspace_policy;
import src.infrastructure.user_profiles;
import src.domain.display_language;
import src.domain.ide_state;
import src.domain.walkthrough;
import src.domain.shortcut_match;
import src.domain.skills_catalog;
import src.domain.named_layouts;
import src.domain.workspace_roots;

const FILE_ICON_THEME_KEY = "workbench.iconTheme";
const DEFAULT_FILE_ICON_THEME = "material-icon-theme";
const FILE_ASSOCIATIONS_KEY = "files.associations";
const MAX_FILE_ASSOCIATIONS: i64 = 512;
const MAX_DESKTOP_BYTES: i64 = 65536;

struct FileAssociation {
    pattern:  u8[..512] = "",
    language: u8[..256] = "",
}

struct DesktopPrefs {
    languages: editor_policy::Languages = editor_policy::Languages { .. },
    show_open_editors: bool = false,
    notif_dnd: bool = false,
    sb_show_branch: bool = true,
    sb_show_problems: bool = true,
    sb_show_run: bool = true,
    sb_show_indent: bool = true,
    sb_show_encoding: bool = true,
    sb_show_eol: bool = true,
    sb_show_lang: bool = true,
    dark:                bool      = false,
    theme_mode:          i32       = ide_state::THEME_SYSTEM,
    ui_scale_percent:    i64       = 100,
    sticky_lines: i64 = 3,
    terminal_profile: u8[..48] = "",
    inspection_profile: u8[..48] = "",
    hover_delay_ms: i64 = 380,
    terminal_font_size: i64 = 0,
    idea_keymap:         bool      = true,
    file_icons_enabled:  bool      = true,
    icon_theme_defined:  bool      = false,
    icon_theme_id:       u8[..256] = DEFAULT_FILE_ICON_THEME,
    icon_theme_oversized: bool     = false,
    zh:                  bool      = true,
    lang_manual:         bool      = false,
    display_locale: u8[..32] = "",
    reduced_motion:      bool      = false,
    mode:                i32       = kense_workspace::MODE_IDE,
    run_target:          i32       = kense_workspace::TARGET_LOCAL,
    model_idx:           i32       = 0,
    harness_idx:         i32       = 0,
    access_mode:         i32       = skills_catalog::ACCESS_AUTO_ACCEPT_EDITS,
    sandbox_level:       i32       = skills_catalog::SANDBOX_WORKSPACE_WRITE,
    agents_sidebar_w:    i64       = 256,
    ide_sidebar_w:       i64       = 256,
    ide_right_w:         i64       = 348,
    ide_bottom_h:        i64       = 200,
    last_folder:         u8[..256] = "",
    show_promo:          bool      = true,
    // IDE Settings (aligned with kstudio-rust)
    editor_font_size:    i64       = 14,
    switches: bool[45] = [true, true, true, true, true, true, true, true, true, true, true, true, true, true, true, true, true, true, true, true, true, true, true, false, true, true, false, false, false, false, false, false, false, true, false, true, false, false, true, true, false, false, true, true, true],
    editor_tab_size:     i64       = 4,
    editor_line_numbers: i32       = ide_state::LN_ON,
    editor_word_wrap:    bool      = false,
    editor_minimap:      bool      = true,
    editor_format_on_save: bool    = false,
    auto_save:            bool      = false,
    auto_save_delay_ms:   i64       = 1000,
    breadcrumbs_enabled: bool      = true,
    settings_use_modal:  bool      = true,
    sidebar_hover_peek:  bool      = true,
    auto_check_updates:  bool      = true,
    layout_density:      i32       = ide_state::DENSITY_COMFORTABLE,
    show_welcome_startup: bool     = true,
    walkthrough_done: bool[5] = [true, false, false, false, false],
    walkthrough_open_idx: i32 = 0,
    walkthrough_progress: walkthrough::Progress = walkthrough::Progress { .. },
    win_x:               i64       = -9999,
    win_y:               i64       = -9999,
    win_w:               i64       = 1280,
    win_h:               i64       = 820,
    terminal_shell:      u8[..64]  = "/bin/zsh",
}

fn data_dir(out: u8[>..]&) -> bool {
    return user_profiles::session_dir(out);
}

fn cpy256(dst: u8[..256]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 256 { 256 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn read_file_icon_theme(root: json::Node?, out: DesktopPrefs&) {
    let theme = json::member(root, FILE_ICON_THEME_KEY);
    var disabled = false;
    if theme {
        out.icon_theme_defined = true;
        out.icon_theme_oversized = false;
        out.icon_theme_id.clear();
        match theme.val {
            Null => { disabled = true; },
            Str id => {
                // Keep uninstalled IDs on unrelated user saves.
                if id.s.len <= 256 { out.icon_theme_id.append(id.s); }
                else { out.icon_theme_oversized = true; }
            },
            _ => { out.icon_theme_id.append(DEFAULT_FILE_ICON_THEME); },
        }
    }
    out.file_icons_enabled = workspace_policy::resolve_file_icons(out.file_icons_enabled, theme != null, disabled);
}

fn append_file_icon_theme(buf: u8[>..]&, p: const DesktopPrefs&) {
    if p.file_icons_enabled { json::format_string(buf, p.icon_theme_id[..]); }
    else { buf.append("null"); }
}

fn load_catalog(dir: const u8[:], catalog: profile_catalog::Catalog&, mac: bool) -> bool {
    if dir.len == 0 { return false; }
    let path = str(dir, "/desktop.json");
    var raw: u8[>..] = [];
    if stat_kind(path, false) != 1 || stat_size(path, false) > MAX_DESKTOP_BYTES ||
       !read_file(path, raw) || raw.len > MAX_DESKTOP_BYTES { return false; }
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(raw[..], nodes, dec);
    if err.len > 0 || !root { return false; }
    return profile_catalog::parse(root, catalog, mac);
}

fn load_prefs(dir: const u8[:], out: DesktopPrefs&) -> bool {
    var oversized_id: u8[>..] = [];
    return load_prefs_with_icon_id(dir, out, oversized_id);
}

fn load_prefs_with_icon_id(dir: const u8[:], out: DesktopPrefs&, oversized_id: u8[>..]&) -> bool {
    if dir.len == 0 { return false; }
    let path = str(dir, "/desktop.json");
    if stat_kind(path, false) != 1 || stat_size(path, false) > MAX_DESKTOP_BYTES { return false; }
    var raw: u8[>..] = [];
    if !read_file(path, raw) || raw.len > MAX_DESKTOP_BYTES { return false; }
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(raw[..], nodes, dec);
    if perr.len > 0 || !root || json_codec::j_i64(root, "version", 0) != 1 { return false; }
    for id in preferences::COUNT {
        out.switches[id] = json_codec::j_bool(root, preferences::key(id), preferences::default_on(id));
    }
    out.show_open_editors = json_codec::j_bool(root, "explorer.showOpenEditors", false);
    out.notif_dnd = json_codec::j_bool(root, "notifications.doNotDisturb", false);
    out.sb_show_branch = json_codec::j_bool(root, "workbench.statusBar.branch", true);
    out.sb_show_problems = json_codec::j_bool(root, "workbench.statusBar.problems", true);
    out.sb_show_run = json_codec::j_bool(root, "workbench.statusBar.run", true);
    out.sb_show_indent = json_codec::j_bool(root, "workbench.statusBar.indentation", true);
    out.sb_show_encoding = json_codec::j_bool(root, "workbench.statusBar.encoding", true);
    out.sb_show_eol = json_codec::j_bool(root, "workbench.statusBar.eol", true);
    out.sb_show_lang = json_codec::j_bool(root, "workbench.statusBar.language", true);
    out.dark = json_codec::j_bool(root, "dark", false);
    let mode, _ = json::as_string(json::member(root, "workbench.colorTheme"));
    // Older releases wrote the default light value on every window resize.
    out.theme_mode = if mode == "light" { ide_state::THEME_LIGHT }
        else if mode == "dark" || (mode.len == 0 && out.dark) { ide_state::THEME_DARK }
        else { ide_state::THEME_SYSTEM };
    out.sticky_lines = profile_catalog::depth(json_codec::j_i64(root, "editor.stickyScroll.maxLineCount", 3));
    let shell, has_shell = json::as_string(json::member(root, "terminal.integrated.defaultProfile"));
    let inspection, has_inspection = json::as_string(json::member(root, "editor.inspectionProfile"));
    out.terminal_profile.clear();
    out.inspection_profile.clear();
    if has_shell && shell.len <= 48 { out.terminal_profile.append(shell); }
    if has_inspection && inspection.len <= 48 { out.inspection_profile.append(inspection); }
    out.hover_delay_ms = preferences::hover_delay(json_codec::j_i64(root, "editor.hover.delay", 380));
    out.terminal_font_size = preferences::terminal_size(json_codec::j_i64(root, "terminal.integrated.fontSize", 0));
    out.ui_scale_percent = ide_state::clamp_ui_scale(json_codec::j_i64(root, "window.zoomPercent", 100));
    let keymap, _ = json::as_string(json::member(root, "workbench.keymap"));
    out.idea_keymap = keymap != "vscode";
    out.file_icons_enabled = true;
    out.icon_theme_defined = false;
    out.icon_theme_oversized = false;
    out.icon_theme_id.clear();
    out.icon_theme_id.append(DEFAULT_FILE_ICON_THEME);
    read_file_icon_theme(root, out);
    oversized_id.clear();
    if out.icon_theme_oversized { let _ = json_codec::j_str(root, FILE_ICON_THEME_KEY, oversized_id); }
    let manual = json_codec::j_bool(root, "lang_manual", false);
    if manual { out.zh = json_codec::j_bool(root, "zh", out.zh); }
    out.lang_manual = manual;
    out.display_locale.clear();
    var locale: u8[>..] = [];
    if manual && !out.zh && json_codec::j_str(root, "displayLocale", locale) {
        let _ = display_language::locale_id(locale[..], out.display_locale);
    }
    out.reduced_motion = json_codec::j_bool(root, "workbench.reduceMotion", json_codec::j_bool(root, "reduced_motion", false));
    // The legacy mode field remains readable for profile compatibility, but
    // KStudio now exposes only the pure IDE code editor.
    out.mode = kense_workspace::normalize_workspace_mode(json_codec::j_i64(root, "mode", kense_workspace::MODE_IDE) as! i32);
    let t = json_codec::j_i64(root, "run_target", 1);
    out.run_target = if t == 0 { kense_workspace::TARGET_CLOUD } else { kense_workspace::TARGET_LOCAL };
    let mi = json_codec::j_i64(root, "model_idx", 0);
    out.model_idx = if mi >= 0 && mi < 4 { mi as! i32 } else { 0 };
    let hi = json_codec::j_i64(root, "harness_idx", 0);
    out.harness_idx = if hi >= 0 && hi < skills_catalog::HARNESS_COUNT { hi as! i32 } else { 0 };
    let am = json_codec::j_i64(root, "access_mode", 1);
    out.access_mode = if am >= 0 && am <= 3 { am as! i32 } else { 1 };
    let sb = json_codec::j_i64(root, "sandbox_level", 1);
    out.sandbox_level = if sb >= 0 && sb <= 2 { sb as! i32 } else { 1 };
    let asw = json_codec::j_i64(root, "agents_sidebar_w", 256);
    out.agents_sidebar_w = if asw >= 180 && asw <= 360 { asw } else { 256 };
    let isw = json_codec::j_i64(root, "ide_sidebar_w", 256);
    out.ide_sidebar_w = if isw >= 180 && isw <= 360 { isw } else { 256 };
    let irw = json_codec::j_i64(root, "ide_right_w", 348);
    out.ide_right_w = if irw >= 260 && irw <= 440 { irw } else { 348 };
    let ibh = json_codec::j_i64(root, "ide_bottom_h", 180);
    out.ide_bottom_h = if ibh >= 110 && ibh <= 420 { ibh } else { 180 };
    out.show_promo = json_codec::j_bool(root, "show_promo", true);
    if !editor_policy::read_rules(root, out.languages) { return false; }
    read_editor_settings(root, out, true, true);
    out.settings_use_modal = json_codec::j_bool(root, "workbench.editor.useModal", json_codec::j_bool(root, "settings_use_modal", true));
    out.sidebar_hover_peek = json_codec::j_bool(root, "workbench.sideBar.hoverPeek", json_codec::j_bool(root, "sidebar_hover_peek", true));
    out.auto_check_updates = json_codec::j_bool(root, "update.autoCheck", json_codec::j_bool(root, "auto_check_updates", true));
    let ld = json_codec::j_i64(root, "window.density.layout", json_codec::j_i64(root, "layout_density", 0));
    out.layout_density = if ld == 1 { ide_state::DENSITY_COMPACT } else { ide_state::DENSITY_COMFORTABLE };
    out.show_welcome_startup = json_codec::j_bool(root, "workbench.startupEditor", json_codec::j_bool(root, "show_welcome_startup", true));
    let steps = ["walkthrough_theme", "walkthrough_folder", "walkthrough_verify", "walkthrough_terminal", "walkthrough_palette"];
    for i in 5 { out.walkthrough_done[i] = json_codec::j_bool(root, steps[i], i == 0); }
    let extra = ["walkthrough_video", "walkthrough_extensions", "walkthrough_debugging", "walkthrough_scm", "walkthrough_tasks", "walkthrough_shortcuts", "walkthrough_trust"];
    for i in 7 { out.walkthrough_progress.extra[i] = json_codec::j_bool(root, extra[i], false); }
    out.walkthrough_progress.hidden[0] = json_codec::j_bool(root, "walkthrough_hide_setup", false);
    out.walkthrough_progress.hidden[1] = json_codec::j_bool(root, "walkthrough_hide_fundamentals", false);
    out.walkthrough_open_idx = ide_state::restore_walkthrough_step(json_codec::j_i64(root, "walkthrough_open_idx", 0)) as! i32;
    let raw_wx = json_codec::j_i64(root, "win_x", -9999);
    let raw_wy = json_codec::j_i64(root, "win_y", -9999);
    out.win_x = if raw_wx == -9999 { -9999 } else { ide_state::clamp_win_pos(raw_wx, -3840, 7680, 120) };
    out.win_y = if raw_wy == -9999 { -9999 } else { ide_state::clamp_win_pos(raw_wy, -2160, 4320, 80) };
    out.win_w = ide_state::clamp_win_dim(json_codec::j_i64(root, "win_w", 1280), 800, 4096, 1280);
    out.win_h = ide_state::clamp_win_dim(json_codec::j_i64(root, "win_h", 820), 560, 2560, 820);
    var lf: u8[>..] = [];
    if json_codec::j_str(root, "last_folder", lf) { cpy256(out.last_folder, lf[..]); }
    return true;
}

struct SavedTab {
    full_path: u8[..512] = "",
    name:      u8[..128] = "",
    line:      i64       = 0,
    col:       i64       = 0,
    pinned:    bool      = false,
}

struct KeybindingOverride {
    cmd_id:  i32      = 0,
    key_str: u8[..32] = "", // e.g. "Cmd+P", "Shift+Cmd+F", "Ctrl+`"
}

const MAX_KEYBINDING_OVERRIDES: i64 = 48;

root struct PersistedWorkspace {
    owner: u8[..256] = "",
    win_x: i64 = -9999,
    win_y: i64 = -9999,
    win_w: i64 = 0,
    win_h: i64 = 0,
    ide_sidebar:      bool       = true,
    sidebar_on_right: bool       = false,
    status_bar_visible: bool = true,
    panel_align: i32 = ide_state::PANEL_ALIGN_CENTER,
    ide_bottom_panel: bool       = false,
    ide_bottom_tab:   i32        = ide_state::BOTTOM_TAB_TERMINAL,
    ide_right_panel:  bool       = false,
    ide_nav:          i32        = kense_workspace::IDE_NAV_EXPLORER,
    active_file_idx:  i64        = -1,
    ide_sidebar_w:    i64        = 256,
    ide_right_w:      i64        = 348,
    ide_bottom_h:     i64        = 200,
    layout_density:   i32        = ide_state::DENSITY_COMFORTABLE,
    named_layouts:    named_layouts::NamedLayout[>..] = [],
    active_named_layout: i64     = -1,
    tabs:             SavedTab[>..]                 = [],
    recent_folders:   u8[..256][>..]                = [],
    breakpoints:      ide_state::BreakpointItem[>..] = [],
    workspace_roots:  workspace_roots::WorkspaceRoot[>..] = [],
    view_states:      ide_state::EditorViewState[>..] = [],
}

// Named layouts are workspace-scoped presets. These helpers keep create, apply
// and delete semantics in one bounded persistence seam so UI commands can use
// the same validation and replacement rules.
fn upsert_named_layout(ws: PersistedWorkspace&, layout: const named_layouts::NamedLayout&) -> bool {
    return named_layouts::store(ws.named_layouts, layout);
}

fn delete_named_layout(ws: PersistedWorkspace&, name: const u8[:]) -> bool {
    let removed = named_layouts::remove(ws.named_layouts, name);
    if removed && ws.active_named_layout >= ws.named_layouts.len { ws.active_named_layout = -1; }
    return removed;
}

fn apply_named_layout(ws: PersistedWorkspace&, name: const u8[:]) -> bool {
    let idx = named_layouts::find_layout(ws.named_layouts[..], name);
    if idx < 0 { return false; }
    let layout = ws.named_layouts[idx];
    ws.ide_sidebar = layout.primary_sidebar;
    ws.sidebar_on_right = layout.sidebar_on_right;
    ws.ide_right_panel = kense_workspace::close_removed_secondary_panel(layout.secondary_sidebar);
    ws.ide_bottom_panel = layout.bottom_panel;
    ws.ide_sidebar_w = layout.primary_width;
    ws.ide_right_w = layout.secondary_width;
    ws.ide_bottom_h = layout.bottom_height;
    ws.layout_density = layout.density;
    ws.panel_align = layout.panel_align;
    ws.status_bar_visible = layout.status_bar_visible;
    ws.active_named_layout = idx;
    return true;
}

fn snapshot_dir(dir: const u8[:], folder: const u8[:], out: u8[>..]&) {
    out.clear();
    let digest = crypto::sha256(folder);
    out.append(dir);
    out.append("/window-state/");
    hex::encode(out, digest[..]);
}

fn snapshot_instance_dir(dir: const u8[:], folder: const u8[:], instance: const u8[:], out: u8[>..]&)
    requires bounded: folder.len <= 256 && instance.len <= 64
{
    out.clear();
    if instance.len == 0 || instance.len > 64 { return; }
    snapshot_dir(dir, folder, out);
    out.append("/instances/");
    out.append(instance);
}

fn restore_window_state_instance(dir: const u8[:], folder: const u8[:], original: bool,
                                instance: const u8[:], ws: PersistedWorkspace&) -> bool
    requires bounded: folder.len <= 256 && instance.len <= 64
{
    if dir.len == 0 || folder.len > 256 { return false; }
    var base: u8[>..] = [];
    snapshot_dir(dir, folder, base);
    if instance.len > 0 {
        var location: u8[>..] = [];
        snapshot_instance_dir(dir, folder, instance, location);
        if load_workspace_state(location[..], ws) && window_routing::can_restore(true, ws.owner.len > 0, ws.owner[..] == folder, original) { return true; }
    }
    var latest: u8[>..] = [];
    if stat_kind(str(base[..], "/latest"), false) == 1 && read_file(str(base[..], "/latest"), latest) && latest.len > 0 && latest.len <= 64 {
        var location: u8[>..] = [];
        snapshot_instance_dir(dir, folder, latest[..], location);
        if load_workspace_state(location[..], ws) && window_routing::can_restore(true, ws.owner.len > 0, ws.owner[..] == folder, original) { return true; }
    }
    return restore_window_state(dir, folder, original, ws);
}

fn restore_window_state(dir: const u8[:], folder: const u8[:], original: bool, ws: PersistedWorkspace&) -> bool {
    if dir.len == 0 || folder.len > 256 { return false; }
    if folder.len > 0 {
        var location: u8[>..] = [];
        snapshot_dir(dir, folder, location);
        if load_workspace_state(location[..], ws) &&
           window_routing::can_restore(true, ws.owner.len > 0, ws.owner[..] == folder, original) { return true; }
    }
    if !load_workspace_state(dir, ws) { return false; }
    return window_routing::can_restore(false, ws.owner.len > 0, ws.owner[..] == folder, original);
}

fn encode_workspace_state(ws: const PersistedWorkspace&, buf: u8[>..]&) -> bool {
    buf.clear();
    buf.push('{');
    json_codec::jb_i64(buf, "version", 1, false);
    if ws.owner.len > 0 {
        json_codec::jb_str(buf, "window_folder", ws.owner[..], true);
        json_codec::jb_i64(buf, "win_x", ws.win_x, true);
        json_codec::jb_i64(buf, "win_y", ws.win_y, true);
        json_codec::jb_i64(buf, "win_w", ws.win_w, true);
        json_codec::jb_i64(buf, "win_h", ws.win_h, true);
    }
    buf.append(",\"workspace_roots\":[");
    for i in ws.workspace_roots.len {
        let root = ws.workspace_roots[i];
        if i > 0 { buf.push(','); }
        buf.push('{');
        json_codec::jb_str(buf, "path", root.path[..], false);
        json_codec::jb_str(buf, "label", root.label[..], true);
        json_codec::jb_bool(buf, "trusted", root.trusted, true);
        buf.push('}');
    }
    buf.push(']');
    json_codec::jb_bool(buf, "ide_sidebar", ws.ide_sidebar, true);
    json_codec::jb_bool(buf, "sidebar_on_right", ws.sidebar_on_right, true);
    json_codec::jb_bool(buf, "status_bar_visible", ws.status_bar_visible, true);
    json_codec::jb_i64(buf, "panel_align", ws.panel_align, true);
    json_codec::jb_bool(buf, "ide_bottom_panel", ws.ide_bottom_panel, true);
    json_codec::jb_i64(buf, "ide_bottom_tab", ws.ide_bottom_tab, true);
    json_codec::jb_bool(buf, "ide_right_panel", ws.ide_right_panel, true);
    json_codec::jb_i64(buf, "ide_nav", ws.ide_nav, true);
    json_codec::jb_i64(buf, "active_file_idx", ws.active_file_idx, true);
    json_codec::jb_i64(buf, "ide_sidebar_w", ws.ide_sidebar_w, true);
    json_codec::jb_i64(buf, "ide_right_w", ws.ide_right_w, true);
    json_codec::jb_i64(buf, "ide_bottom_h", ws.ide_bottom_h, true);
    json_codec::jb_i64(buf, "layout_density", ws.layout_density, true);
    json_codec::jb_i64(buf, "active_named_layout", ws.active_named_layout, true);
    buf.append(",\"named_layouts\":[");
    for i in ws.named_layouts.len {
        let layout = ws.named_layouts[i];
        if i > 0 { buf.push(','); }
        buf.push('{');
        json_codec::jb_str(buf, "name", layout.name[..], false);
        json_codec::jb_i64(buf, "mode", layout.mode, true);
        json_codec::jb_i64(buf, "density", layout.density, true);
        json_codec::jb_bool(buf, "primary_sidebar", layout.primary_sidebar, true);
        json_codec::jb_bool(buf, "secondary_sidebar", layout.secondary_sidebar, true);
        json_codec::jb_bool(buf, "bottom_panel", layout.bottom_panel, true);
        json_codec::jb_bool(buf, "sidebar_on_right", layout.sidebar_on_right, true);
        json_codec::jb_i64(buf, "primary_width", layout.primary_width, true);
        json_codec::jb_i64(buf, "secondary_width", layout.secondary_width, true);
        json_codec::jb_i64(buf, "bottom_height", layout.bottom_height, true);
        json_codec::jb_i64(buf, "panel_align", layout.panel_align, true);
        json_codec::jb_bool(buf, "status_bar_visible", layout.status_bar_visible, true);
        buf.push('}');
    }
    buf.push(']');
    buf.append(",\"tabs\":[");
    for i in ws.tabs.len {
        let t = ws.tabs[i];
        if i > 0 { buf.push(','); }
        buf.push('{');
        json_codec::jb_str(buf, "path", t.full_path[..], false);
        json_codec::jb_str(buf, "name", t.name[..], true);
        json_codec::jb_i64(buf, "line", t.line, true);
        json_codec::jb_i64(buf, "col", t.col, true);
        json_codec::jb_bool(buf, "pinned", t.pinned, true);
        buf.push('}');
    }
    buf.append("],\"recent_folders\":[");
    for i in ws.recent_folders.len {
        if i > 0 { buf.push(','); }
        json::format_string(buf, ws.recent_folders[i][..]);
    }
    buf.append("],\"breakpoints\":[");
    for i in ws.breakpoints.len {
        let bp = ws.breakpoints[i];
        if i > 0 { buf.push(','); }
        buf.push('{');
        json_codec::jb_str(buf, "rel_path", bp.rel_path[..], false);
        json_codec::jb_i64(buf, "line", bp.line, true);
        json_codec::jb_bool(buf, "enabled", bp.enabled, true);
        buf.push('}');
    }
    buf.append("],\"view_states\":[");
    for i in ws.view_states.len {
        if i >= 64 { break; }
        let vs = ws.view_states[i];
        if i > 0 { buf.push(','); }
        buf.push('{');
        json_codec::jb_str(buf, "path", vs.path[..], false);
        json_codec::jb_i64(buf, "line", vs.cursor_line, true);
        json_codec::jb_i64(buf, "col", vs.cursor_col, true);
        json_codec::jb_i64(buf, "scroll", vs.scroll_line, true);
        buf.append(",\"folds\":[");
        let fc = ide_state::clamp_fold_count(vs.fold_count);
        for fi in fc {
            if fi > 0 { buf.push(','); }
            format(buf, vs.folded_starts[fi]);
        }
        buf.append("]}");
    }
    buf.append("]}\n");
    if buf.len > 262144 { return false; }
    return true;
}

fn save_workspace_state(dir: const u8[:], ws: const PersistedWorkspace&) -> bool {
    if dir.len == 0 || !os::make_dir_all(dir) { return false; }
    var buf: u8[>..] = [];
    if !encode_workspace_state(ws, buf) { return false; }
    if ws.owner.len > 0 {
        var location: u8[>..] = [];
        snapshot_dir(dir, ws.owner[..], location);
        if !os::make_dir_all(location[..]) || !os::write_file_atomic(str(location[..], "/workspace_state.json"), buf[..]) { return false; }
    }
    return os::write_file_atomic(str(dir, "/workspace_state.json"), buf[..]);
}

fn save_workspace_state_instance(dir: const u8[:], ws: const PersistedWorkspace&, instance: const u8[:]) -> bool
    requires bounded: instance.len <= 64
{
    if dir.len == 0 || instance.len == 0 || instance.len > 64 || !os::make_dir_all(dir) { return false; }
    var buf: u8[>..] = [];
    if !encode_workspace_state(ws, buf) { return false; }
    if ws.owner.len == 0 { return os::write_file_atomic(str(dir, "/workspace_state.json"), buf[..]); }
    var base: u8[>..] = [];
    snapshot_dir(dir, ws.owner[..], base);
    var location: u8[>..] = [];
    snapshot_instance_dir(dir, ws.owner[..], instance, location);
    if !os::make_dir_all(location[..]) || !os::write_file_atomic(str(location[..], "/workspace_state.json"), buf[..]) { return false; }
    let legacy = str(base[..], "/workspace_state.json");
    if stat_kind(legacy, false) == 0 && !os::write_file_atomic(legacy, buf[..]) { return false; }
    let profile_legacy = str(dir, "/workspace_state.json");
    let profile_kind = stat_kind(profile_legacy, false);
    if profile_kind != 0 && profile_kind != 1 { return false; }
    if profile_kind == 0 && !os::write_file_atomic(profile_legacy, buf[..]) { return false; }
    return os::write_file_atomic(str(base[..], "/latest"), instance);
}

fn load_workspace_state(dir: const u8[:], ws: PersistedWorkspace&) -> bool {
    ws.tabs.clear();
    ws.recent_folders.clear();
    ws.breakpoints.clear();
    ws.named_layouts.clear();
    ws.workspace_roots.clear();
    ws.view_states.clear();
    ws.active_named_layout = -1;
    if dir.len == 0 { return false; }
    let path = str(dir, "/workspace_state.json");
    if stat_kind(path, false) != 1 || stat_size(path, false) > 262144 { return false; }
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return false; }
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(raw[..], nodes, dec);
    if perr.len > 0 || !root || json_codec::j_i64(root, "version", 0) != 1 { return false; }
    ws.owner.clear();
    var owner: u8[>..] = [];
    if json_codec::j_str(root, "window_folder", owner) {
        if owner.len == 0 || owner.len > 256 { return false; }
        ws.owner.append(owner[..]);
    }
    let x = json_codec::j_i64(root, "win_x", -9999);
    let y = json_codec::j_i64(root, "win_y", -9999);
    ws.win_x = if x == -9999 { -9999 } else { ide_state::clamp_win_pos(x, -3840, 7680, 120) };
    ws.win_y = if y == -9999 { -9999 } else { ide_state::clamp_win_pos(y, -2160, 4320, 80) };
    ws.win_w = json_codec::j_i64(root, "win_w", 0);
    ws.win_h = json_codec::j_i64(root, "win_h", 0);
    ws.ide_sidebar = json_codec::j_bool(root, "ide_sidebar", true);
    ws.sidebar_on_right = json_codec::j_bool(root, "sidebar_on_right", false);
    ws.status_bar_visible = json_codec::j_bool(root, "status_bar_visible", true);
    ws.panel_align = ide_state::stored_panel_align(json_codec::j_i64(root, "panel_align", 0));
    ws.ide_bottom_panel = json_codec::j_bool(root, "ide_bottom_panel", false);
    let bt = json_codec::j_i64(root, "ide_bottom_tab", ide_state::BOTTOM_TAB_TERMINAL) as! i32;
    ws.ide_bottom_tab = if ide_state::is_valid_bottom_tab(bt) { bt } else { ide_state::BOTTOM_TAB_TERMINAL };
    ws.ide_right_panel = json_codec::j_bool(root, "ide_right_panel", false);
    let nv = json_codec::j_i64(root, "ide_nav", kense_workspace::IDE_NAV_EXPLORER) as! i32;
    ws.ide_nav = if kense_workspace::is_valid_ide_nav(nv) { nv } else { kense_workspace::IDE_NAV_EXPLORER };
    ws.active_file_idx = json_codec::j_i64(root, "active_file_idx", -1);
    let sw = json_codec::j_i64(root, "ide_sidebar_w", 256);
    ws.ide_sidebar_w = if sw >= 180 && sw <= 360 { sw } else { 256 };
    let rw = json_codec::j_i64(root, "ide_right_w", 348);
    ws.ide_right_w = if rw >= 260 && rw <= 440 { rw } else { 348 };
    let bh = json_codec::j_i64(root, "ide_bottom_h", 200);
    ws.ide_bottom_h = if bh >= 110 && bh <= 420 { bh } else { 200 };
    let density = json_codec::j_i64(root, "layout_density", ide_state::DENSITY_COMFORTABLE);
    ws.layout_density = ide_state::clamp_density(density as! i32);
    let active_layout = json_codec::j_i64(root, "active_named_layout", -1);
    ws.active_named_layout = if active_layout >= 0 && active_layout < named_layouts::MAX_NAMED_LAYOUTS { active_layout } else { -1 };

    let roots_arr = json::member(root, "workspace_roots");
    if roots_arr {
        json::each(roots_arr) { item =>
            var tmp_path: u8[>..] = [];
            var tmp_label: u8[>..] = [];
            if json_codec::j_str(item, "path", tmp_path) && workspace_roots::root_path_fits(tmp_path[..]) {
                let _ = json_codec::j_str(item, "label", tmp_label);
                let _ = workspace_roots::add_root(ws.workspace_roots, tmp_path[..], tmp_label[..], json_codec::j_bool(item, "trusted", false));
            }
        };
    }

    let layout_arr = json::member(root, "named_layouts");
    if layout_arr {
        json::each(layout_arr) { item =>
            var tmp_name: u8[>..] = [];
            if ws.named_layouts.len < named_layouts::MAX_NAMED_LAYOUTS && json_codec::j_str(item, "name", tmp_name) {
                var layout = named_layouts::NamedLayout {
                    mode: json_codec::j_i64(item, "mode", 0) as! i32,
                    density: json_codec::j_i64(item, "density", ide_state::DENSITY_COMFORTABLE) as! i32,
                    primary_sidebar: json_codec::j_bool(item, "primary_sidebar", true),
                    secondary_sidebar: json_codec::j_bool(item, "secondary_sidebar", false),
                    bottom_panel: json_codec::j_bool(item, "bottom_panel", false),
                    sidebar_on_right: json_codec::j_bool(item, "sidebar_on_right", false),
                    primary_width: json_codec::j_i64(item, "primary_width", 256),
                    secondary_width: json_codec::j_i64(item, "secondary_width", 348),
                    bottom_height: json_codec::j_i64(item, "bottom_height", 200),
                    panel_align: ide_state::stored_panel_align(json_codec::j_i64(item, "panel_align", 0)),
                    status_bar_visible: json_codec::j_bool(item, "status_bar_visible", true),
                    ..
                };
                let n = if tmp_name.len > named_layouts::MAX_LAYOUT_NAME_BYTES { named_layouts::MAX_LAYOUT_NAME_BYTES } else { tmp_name.len };
                if n > 0 { layout.name.append(tmp_name[0..n]); }
                if named_layouts::layout_valid(layout) { ws.named_layouts.push(layout); }
            }
        };
    }

    let t_arr = json::member(root, "tabs");
    if t_arr {
        json::each(t_arr) { item =>
            var tmp_p: u8[>..] = [];
            var tmp_n: u8[>..] = [];
            var st = SavedTab {
                line: json_codec::j_i64(item, "line", 0),
                col: json_codec::j_i64(item, "col", 0),
                pinned: json_codec::j_bool(item, "pinned", false),
                ..
            };
            if json_codec::j_str(item, "path", tmp_p) && workspace_policy::valid_backup_key(tmp_p.len) {
                st.full_path.append(tmp_p[..]);
                if json_codec::j_str(item, "name", tmp_n) && tmp_n.len > 0 {
                    let m = if tmp_n.len > 128 { 128 } else { tmp_n.len };
                    st.name.append(tmp_n[0..m]);
                }
                ws.tabs.push(st);
            }
        };
    }
    let rf_arr = json::member(root, "recent_folders");
    if rf_arr {
        json::each(rf_arr) { item =>
            let s, ok = json::as_string(item);
            if ok && s.len > 0 && ws.recent_folders.len < 10 {
                var f: u8[..256] = "";
                cpy256(f, s);
                ws.recent_folders.push(f);
            }
        };
    }
    let bp_arr = json::member(root, "breakpoints");
    if bp_arr {
        json::each(bp_arr) { item =>
            var tmp_b: u8[>..] = [];
            if ws.breakpoints.len < 64 && json_codec::j_str(item, "rel_path", tmp_b) && tmp_b.len > 0 {
                var bp = ide_state::BreakpointItem {
                    line: json_codec::j_i64(item, "line", 1),
                    enabled: json_codec::j_bool(item, "enabled", true),
                    ..
                };
                cpy256(bp.rel_path, tmp_b[..]);
                ws.breakpoints.push(bp);
            }
        };
    }
    let vs_arr = json::member(root, "view_states");
    if vs_arr {
        json::each(vs_arr) { item =>
            var tmp_p: u8[>..] = [];
            if ws.view_states.len < 64 && json_codec::j_str(item, "path", tmp_p) && tmp_p.len > 0 && tmp_p.len <= 256 {
                var vs = ide_state::EditorViewState {
                    cursor_line: json_codec::j_i64(item, "line", 0),
                    cursor_col: json_codec::j_i64(item, "col", 0),
                    scroll_line: json_codec::j_i64(item, "scroll", 0),
                    ..
                };
                vs.path.append(tmp_p[..]);
                let f_arr = json::member(item, "folds");
                if f_arr {
                    json::each(f_arr) { fitem =>
                        let fl, ok = json::as_i64(fitem);
                        if ok && fl >= 0 && vs.fold_count < 64 {
                            vs.folded_starts[vs.fold_count] = fl;
                            vs.fold_count += 1;
                        }
                    };
                }
                ws.view_states.push(vs);
            }
        };
    }
    return true;
}

fn format_keybindings_json(kbs: const KeybindingOverride[:], out: u8[>..]&) -> bool {
    var buf: u8[>..] = [];
    buf.append("{\"version\":1,\"bindings\":[");
    for i in kbs.len {
        if i >= MAX_KEYBINDING_OVERRIDES { return false; }
        if i > 0 { buf.push(','); }
        buf.push('{');
        json_codec::jb_i64(buf, "cmd_id", kbs[i].cmd_id, false);
        json_codec::jb_str(buf, "key", kbs[i].key_str[..], true);
        buf.push('}');
    }
    buf.append("]}\n");
    out.clear();
    out.append(buf[..]);
    return true;
}

fn save_keybindings(dir: const u8[:], kbs: const KeybindingOverride[:]) -> bool {
    if dir.len == 0 || !os::make_dir_all(dir) { return false; }
    var buf: u8[>..] = [];
    if !format_keybindings_json(kbs, buf) { return false; }
    return os::write_file_atomic(str(dir, "/keybindings.json"), buf[..]);
}

// The standard library exposes atomic publication, but no portable
// no-replace rename. Recheck the target immediately before publishing.
fn create_export(path: const u8[:], content: const u8[:]) -> bool {
    if path.len < 2 || path.len > 512 || path[0] != '/' || content.len == 0 { return false; }
    return stat_kind(path, false) == 0 && os::write_file_atomic(path, content);
}

fn export_keybindings_to(path: const u8[:], kbs: const KeybindingOverride[:]) -> bool {
    if path.len == 0 || path.len > 512 { return false; }
    var buf: u8[>..] = [];
    if !format_keybindings_json(kbs, buf) { return false; }
    return os::write_file_atomic(path, buf[..]);
}

// Apply the most recent binding once. Preserve the relative order of
// unrelated commands, including when reading old duplicate overrides.
fn assign_binding(kbs: KeybindingOverride[>..]&, command: i64, chord: const u8[:]) -> bool {
    if !ide_state::binding_fits(command, chord.len) { return false; }
    var next = KeybindingOverride { cmd_id: command as! i32, .. };
    next.key_str.append(chord);
    var kept: i64 = 0;
    var conflict = false;
    for i in kbs.len {
        let same_command = kbs[i].cmd_id == next.cmd_id;
        let same_chord = shortcut_match::equivalent(kbs[i].key_str[..], next.key_str[..]);
        if same_chord && !same_command { conflict = true; }
        if ide_state::keep_binding(same_command, same_chord) {
            if kept != i { kbs[kept] = kbs[i]; }
            kept += 1;
        }
    }
    kbs.resize(kept);
    kbs.push(next);
    return conflict;
}

fn load_keybindings(dir: const u8[:], kbs: KeybindingOverride[>..]&) -> bool {
    kbs.clear();
    if dir.len == 0 { return false; }
    let path = str(dir, "/keybindings.json");
    if stat_kind(path, false) != 1 || stat_size(path, false) > 32768 { return false; }
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return false; }
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(raw[..], nodes, dec);
    if perr.len > 0 || !root { return false; }
    let arr = json::member(root, "bindings");
    var parsed: KeybindingOverride[>..] = [];
    if arr {
        json::each(arr) { item =>
            var tmp_k: u8[>..] = [];
            if json_codec::j_str(item, "key", tmp_k) {
                let command = json_codec::j_i64(item, "cmd_id", -1);
                if ide_state::binding_fits(command, tmp_k.len) {
                    var item_key = KeybindingOverride { cmd_id: command as! i32, .. };
                    item_key.key_str.append(tmp_k[..]);
                    parsed.push(item_key);
                }
            }
        };
    }
    for i in parsed.len {
        let _ = assign_binding(kbs, parsed[i].cmd_id, parsed[i].key_str[..]);
    }
    return true;
}

fn association_span(start: i64, stop: i64, size: i64) -> bool
    ensures association_order: !result || (start >= 0 && start < stop)
    ensures association_bytes: !result || (stop <= size && size <= MAX_DESKTOP_BYTES)
    ensures association_span_ok: !(start >= 0 && start < stop && stop <= size && size <= MAX_DESKTOP_BYTES) || result
{
    return start >= 0 && start < stop && stop <= size && size <= MAX_DESKTOP_BYTES;
}

// Persist only the user's original value, never the effective set containing
// workspace overrides. Keep unknown entries, escapes, order and number text.
fn desktop_owned_key(key: const u8[:]) -> bool {
    return json_schema::known_setting(key) ||
           key == "access_mode" ||
           key == "agents_sidebar_w" ||
           key == "dark" ||
           key == "displayLocale" ||
           key == "harness_idx" ||
           key == "ide_bottom_h" ||
           key == "ide_right_w" ||
           key == "ide_sidebar_w" ||
           key == "lang_manual" ||
           key == "last_folder" ||
           key == "mode" ||
           key == "model_idx" ||
           key == "run_target" ||
           key == "sandbox_level" ||
           key == "show_promo" ||
           key == "version" ||
           key == "walkthrough_debugging" ||
           key == "walkthrough_extensions" ||
           key == "walkthrough_folder" ||
           key == "walkthrough_hide_fundamentals" ||
           key == "walkthrough_hide_setup" ||
           key == "walkthrough_open_idx" ||
           key == "walkthrough_palette" ||
           key == "walkthrough_scm" ||
           key == "walkthrough_shortcuts" ||
           key == "walkthrough_tasks" ||
           key == "walkthrough_terminal" ||
           key == "walkthrough_theme" ||
           key == "walkthrough_trust" ||
           key == "walkthrough_verify" ||
           key == "walkthrough_video" ||
           key == "win_h" ||
           key == "win_w" ||
           key == "win_x" ||
           key == "win_y" ||
           key == "zh";
}

fn preserve_unmanaged_settings(raw: const u8[:], buf: u8[>..]&) -> bool {
    var r = json::reader(raw);
    var decoded: u8[>..] = [];
    var valid = true;
    json::each_member(r) { key =>
        decoded.clear();
        let name, ok = json::decode_string(key, 0, key.len, decoded);
        let _ = json::peek(r);
        let start = r.pos;
        json::skip_value(r);
        if !ok { valid = false; }
        if !desktop_owned_key(name) {
            if association_span(start, r.pos, raw.len) {
                json_codec::jb_key(buf, name, true);
                buf.append(raw[start..r.pos]);
            } else { valid = false; }
        }
    };
    return valid && json::finish(r);
}

// Portable settings are an explicit allowlist. Do not copy workspace state,
// path names, terminal commands, environment values or extension storage.
fn export_portable(dir: const u8[:], p: const DesktopPrefs&) -> bool {
    if dir.len == 0 || !os::is_dir(dir) { return false; }
    let path = str(dir, "/kstudio-settings.json");
    var buf: u8[>..] = [];
    buf.append("{\"version\":1");
    for i in preferences::COUNT { json_codec::jb_bool(buf, preferences::key(i), p.switches[i], true); }
    json_codec::jb_i64(buf, "editor.stickyScroll.maxLineCount", p.sticky_lines, true);
    json_codec::jb_i64(buf, "editor.hover.delay", p.hover_delay_ms, true);
    json_codec::jb_i64(buf, "terminal.integrated.fontSize", p.terminal_font_size, true);
    json_codec::jb_i64(buf, "window.zoomPercent", p.ui_scale_percent, true);
    json_codec::jb_str(buf, "workbench.keymap", if p.idea_keymap { "idea" } else { "vscode" }, true);
    json_codec::jb_str(buf, "workbench.colorTheme", if p.theme_mode == ide_state::THEME_SYSTEM { "system" } else if p.theme_mode == ide_state::THEME_DARK { "dark" } else { "light" }, true);
    json_codec::jb_i64(buf, "editor.fontSize", p.editor_font_size, true);
    json_codec::jb_i64(buf, "editor.tabSize", p.editor_tab_size, true);
    json_codec::jb_bool(buf, "editor.minimap.enabled", p.editor_minimap, true);
    json_codec::jb_bool(buf, "editor.wordWrap", p.editor_word_wrap, true);
    json_codec::jb_bool(buf, "editor.formatOnSave", p.editor_format_on_save, true);
    buf.append("}\n");
    if os::file_exists(path) {
        if stat_kind(path, false) != 1 || stat_size(path, false) > 65536 { return false; }
        var prior: u8[>..] = [];
        if !read_file(path, prior) { return false; }
        if prior[..] == buf[..] { return true; }
        var existing = DesktopPrefs { .. };
        if !import_portable(dir, existing) { return false; }
    }
    return os::write_file_atomic(path, buf[..]);
}

fn import_portable(dir: const u8[:], p: DesktopPrefs&) -> bool {
    if dir.len == 0 { return false; }
    let path = str(dir, "/kstudio-settings.json");
    if stat_kind(path, false) != 1 || stat_size(path, false) > 65536 { return false; }
    var raw: u8[>..] = [];
    var schema = json_schema::SchemaResult { .. };
    if !read_file(path, raw) || raw.len > 65536 || !json_schema::validate_settings_json(raw[..], schema, true) { return false; }
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(raw[..], nodes, dec);
    if err.len > 0 || !root { return false; }
    let required = ["editor.hover.delay", "editor.stickyScroll.maxLineCount", "terminal.integrated.fontSize",
        "window.zoomPercent", "workbench.keymap", "workbench.colorTheme", "editor.fontSize", "editor.tabSize",
        "editor.minimap.enabled", "editor.wordWrap", "editor.formatOnSave"];
    for key in required { if !json::member(root, key) { return false; } }
    // Require all 41 v1 baseline switches; allow newer switches (41..COUNT-1) to default when importing a legacy 52-key snapshot.
    for i in preferences::COUNT { if i < 41 && !json::member(root, preferences::key(i)) { return false; } }
    for i in preferences::COUNT { p.switches[i] = json_codec::j_bool(root, preferences::key(i), preferences::default_on(i)); }
    p.sticky_lines = json_codec::j_i64(root, "editor.stickyScroll.maxLineCount", p.sticky_lines);
    p.hover_delay_ms = json_codec::j_i64(root, "editor.hover.delay", p.hover_delay_ms);
    p.terminal_font_size = json_codec::j_i64(root, "terminal.integrated.fontSize", p.terminal_font_size);
    p.ui_scale_percent = json_codec::j_i64(root, "window.zoomPercent", p.ui_scale_percent);
    let map, _ = json::as_string(json::member(root, "workbench.keymap"));
    let theme, _ = json::as_string(json::member(root, "workbench.colorTheme"));
    p.idea_keymap = map == "idea";
    p.theme_mode = if theme == "system" { ide_state::THEME_SYSTEM } else if theme == "dark" { ide_state::THEME_DARK } else { ide_state::THEME_LIGHT };
    p.editor_font_size = json_codec::j_i64(root, "editor.fontSize", p.editor_font_size);
    p.editor_tab_size = json_codec::j_i64(root, "editor.tabSize", p.editor_tab_size);
    p.editor_minimap = json_codec::j_bool(root, "editor.minimap.enabled", p.editor_minimap);
    p.editor_word_wrap = json_codec::j_bool(root, "editor.wordWrap", p.editor_word_wrap);
    p.editor_format_on_save = json_codec::j_bool(root, "editor.formatOnSave", p.editor_format_on_save);
    return true;
}

fn save_prefs(dir: const u8[:], p: const DesktopPrefs&, oversized_id: const u8[:] = "") -> bool {
    if dir.len == 0 || !os::make_dir_all(dir) { return false; }
    let path = str(dir, "/desktop.json");
    let kind = stat_kind(path, false);
    var original: u8[>..] = [];
    if kind != 0 && (kind != 1 || stat_size(path, false) > MAX_DESKTOP_BYTES ||
                     !read_file(path, original) || original.len > MAX_DESKTOP_BYTES) { return false; }
    var buf: u8[>..] = [];
    buf.push('{');
    json_codec::jb_i64(buf, "version", 1, false);
    json_codec::jb_bool(buf, "explorer.showOpenEditors", p.show_open_editors, true);
    json_codec::jb_bool(buf, "notifications.doNotDisturb", p.notif_dnd, true);
    json_codec::jb_bool(buf, "workbench.statusBar.branch", p.sb_show_branch, true);
    json_codec::jb_bool(buf, "workbench.statusBar.problems", p.sb_show_problems, true);
    json_codec::jb_bool(buf, "workbench.statusBar.run", p.sb_show_run, true);
    json_codec::jb_bool(buf, "workbench.statusBar.indentation", p.sb_show_indent, true);
    json_codec::jb_bool(buf, "workbench.statusBar.encoding", p.sb_show_encoding, true);
    json_codec::jb_bool(buf, "workbench.statusBar.eol", p.sb_show_eol, true);
    json_codec::jb_bool(buf, "workbench.statusBar.language", p.sb_show_lang, true);
    for id in preferences::COUNT {
        json_codec::jb_bool(buf, preferences::key(id), p.switches[id], true);
    }
    json_codec::jb_bool(buf, "dark", p.dark, true);
    json_codec::jb_str(buf, "workbench.colorTheme", if p.theme_mode == ide_state::THEME_LIGHT { "light" }
        else if p.theme_mode == ide_state::THEME_DARK { "dark" } else { "system" }, true);
    json_codec::jb_i64(buf, "editor.stickyScroll.maxLineCount", p.sticky_lines, true);
    json_codec::jb_str(buf, "terminal.integrated.defaultProfile", p.terminal_profile[..], true);
    json_codec::jb_str(buf, "editor.inspectionProfile", p.inspection_profile[..], true);
    json_codec::jb_i64(buf, "editor.hover.delay", p.hover_delay_ms, true);
    json_codec::jb_i64(buf, "terminal.integrated.fontSize", p.terminal_font_size, true);
    json_codec::jb_i64(buf, "window.zoomPercent", ide_state::clamp_ui_scale(p.ui_scale_percent), true);
    json_codec::jb_str(buf, "workbench.keymap", if p.idea_keymap { "idea" } else { "vscode" }, true);
    json_codec::jb_key(buf, FILE_ICON_THEME_KEY, true);
    if p.file_icons_enabled && p.icon_theme_oversized {
        // The registry accepts up to 256 bytes. Preserve a longer imported
        // ID on unrelated saves without truncating it into a different ID.
        if oversized_id.len <= 256 || oversized_id.len > MAX_DESKTOP_BYTES { return false; }
        json::format_string(buf, oversized_id);
    } else { append_file_icon_theme(buf, p); }
    json_codec::jb_bool(buf, "zh", p.zh, true);
    json_codec::jb_bool(buf, "lang_manual", p.lang_manual, true);
    if p.lang_manual && !p.zh && p.display_locale.len > 0 {
        json_codec::jb_str(buf, "displayLocale", p.display_locale[..], true);
    }
    json_codec::jb_bool(buf, "reduced_motion", p.reduced_motion, true);
    json_codec::jb_i64(buf, "mode", kense_workspace::MODE_IDE, true);
    json_codec::jb_i64(buf, "run_target", p.run_target, true);
    json_codec::jb_i64(buf, "model_idx", p.model_idx, true);
    json_codec::jb_i64(buf, "harness_idx", p.harness_idx, true);
    json_codec::jb_i64(buf, "access_mode", p.access_mode, true);
    json_codec::jb_i64(buf, "sandbox_level", p.sandbox_level, true);
    json_codec::jb_i64(buf, "agents_sidebar_w", p.agents_sidebar_w, true);
    json_codec::jb_i64(buf, "ide_sidebar_w", p.ide_sidebar_w, true);
    json_codec::jb_i64(buf, "ide_right_w", p.ide_right_w, true);
    json_codec::jb_i64(buf, "ide_bottom_h", p.ide_bottom_h, true);
    json_codec::jb_bool(buf, "show_promo", p.show_promo, true);
    json_codec::jb_i64(buf, "editor_font_size", p.editor_font_size, true);
    json_codec::jb_i64(buf, "editor_tab_size", p.editor_tab_size, true);
    json_codec::jb_i64(buf, "editor_line_numbers", p.editor_line_numbers, true);
    json_codec::jb_bool(buf, "editor_word_wrap", p.editor_word_wrap, true);
    json_codec::jb_bool(buf, "editor_minimap", p.editor_minimap, true);
    json_codec::jb_bool(buf, "editor_format_on_save", p.editor_format_on_save, true);
    json_codec::jb_bool(buf, "auto_save", p.auto_save, true);
    json_codec::jb_i64(buf, "auto_save_delay_ms", p.auto_save_delay_ms, true);
    json_codec::jb_bool(buf, "breadcrumbs_enabled", p.breadcrumbs_enabled, true);
    json_codec::jb_bool(buf, "settings_use_modal", p.settings_use_modal, true);
    json_codec::jb_bool(buf, "sidebar_hover_peek", p.sidebar_hover_peek, true);
    json_codec::jb_bool(buf, "auto_check_updates", p.auto_check_updates, true);
    json_codec::jb_i64(buf, "layout_density", p.layout_density, true);
    json_codec::jb_bool(buf, "show_welcome_startup", p.show_welcome_startup, true);
    let steps = ["walkthrough_theme", "walkthrough_folder", "walkthrough_verify", "walkthrough_terminal", "walkthrough_palette"];
    for i in 5 { json_codec::jb_bool(buf, steps[i], p.walkthrough_done[i], true); }
    let extra = ["walkthrough_video", "walkthrough_extensions", "walkthrough_debugging", "walkthrough_scm", "walkthrough_tasks", "walkthrough_shortcuts", "walkthrough_trust"];
    for i in 7 { json_codec::jb_bool(buf, extra[i], p.walkthrough_progress.extra[i], true); }
    json_codec::jb_bool(buf, "walkthrough_hide_setup", p.walkthrough_progress.hidden[0], true);
    json_codec::jb_bool(buf, "walkthrough_hide_fundamentals", p.walkthrough_progress.hidden[1], true);
    json_codec::jb_i64(buf, "walkthrough_open_idx", p.walkthrough_open_idx, true);
    json_codec::jb_i64(buf, "win_x", p.win_x, true);
    json_codec::jb_i64(buf, "win_y", p.win_y, true);
    json_codec::jb_i64(buf, "win_w", p.win_w, true);
    json_codec::jb_i64(buf, "win_h", p.win_h, true);
    json_codec::jb_str(buf, "terminal_shell", p.terminal_shell[..], true);
    json_codec::jb_str(buf, "last_folder", p.last_folder[..], true);
    if kind == 1 && !preserve_unmanaged_settings(original[..], buf) { return false; }
    buf.append("}\n");
    if buf.len > MAX_DESKTOP_BYTES || stat_kind(path, false) != kind { return false; }
    var current: u8[>..] = [];
    if kind == 1 && (!read_file(path, current) || current[..] != original[..]) { return false; }
    if kind == 1 && original[..] == buf[..] { return true; }
    return os::write_file_atomic(path, buf[..]);
}

// Keep the offsets of all JSON tokens intact. Editors using JSONC can leave a
// BOM, comments and trailing commas. Only the validation copy is normalized.
fn settings_json(raw: const u8[:], clean: u8[>..]&) -> bool {
    clean.clear();
    if raw.len == 0 || raw.len > workspace_policy::MAX_SETTINGS_BYTES { return false; }
    clean.append(raw);
    var pos: i64 = 0;
    if raw.len >= 3 && raw[0] == 239 && raw[1] == 187 && raw[2] == 191 {
        clean[0] = ' '; clean[1] = ' '; clean[2] = ' ';
        pos = 3;
    }
    var prev: i64 = -1;
    while pos < raw.len {
        let c = raw[pos];
        if c == '"' {
            let end, _ = json::scan_string(raw, pos + 1);
            if end < 0 { return false; }
            prev = end;
            pos = end + 1;
        } else if c == '/' && pos + 1 < raw.len && raw[pos + 1] == '/' {
            while pos < raw.len && raw[pos] != '\n' && raw[pos] != '\r' {
                clean[pos] = ' '; pos += 1;
            }
        } else if c == '/' && pos + 1 < raw.len && raw[pos + 1] == '*' {
            let start = pos;
            pos += 2;
            while pos + 1 < raw.len && !(raw[pos] == '*' && raw[pos + 1] == '/') { pos += 1; }
            if pos + 1 >= raw.len { return false; }
            pos += 2;
            for j in start..pos { clean[j] = ' '; }
        } else {
            if c != ' ' && c != '\t' && c != '\r' && c != '\n' {
                if (c == '}' || c == ']') && prev >= 0 && raw[prev] == ',' {
                    // A trailing comma must follow a value, never an empty container.
                    var before = prev;
                    while before > 0 && clean[before - 1] <= 32 { before -= 1; }
                    if before == 0 || clean[before - 1] == '{' || clean[before - 1] == '[' { return false; }
                    clean[prev] = ' ';
                }
                prev = pos;
            }
            pos += 1;
        }
    }
    var r = json::reader(clean[..]);
    if json::peek(r) != '{' { return false; }
    json::skip_value(r);
    return json::finish(r);
}

fn load_settings_file(path: const u8[:], out: DesktopPrefs&, trusted: bool) -> bool {
    if stat_kind(path, false) != 1 || stat_size(path, false) > workspace_policy::MAX_SETTINGS_BYTES { return false; }
    var raw: u8[>..] = [];
    var clean: u8[>..] = [];
    if !read_file(path, raw) || !settings_json(raw[..], clean) { return false; }
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(clean[..], nodes, dec);
    if perr.len > 0 || !root { return false; }
    read_file_icon_theme(root, out);
    var languages = out.languages;
    if !editor_policy::read_rules(root, languages) { return false; }
    out.languages = languages;
    read_editor_settings(root, out, trusted, false);
    return true;
}

fn read_editor_settings(root: json::Node?, out: DesktopPrefs&, trusted: bool, personal: bool) {
    let font = json_codec::j_i64(root, "editor.fontSize", json_codec::j_i64(root, "editor_font_size", out.editor_font_size));
    let tab = json_codec::j_i64(root, "editor.tabSize", json_codec::j_i64(root, "editor_tab_size", out.editor_tab_size));
    if font > 0 && font <= 100 { out.editor_font_size = ide_state::clamp_editor_font_size(font); }
    if tab > 0 && tab <= 16 { out.editor_tab_size = ide_state::clamp_tab_size(tab); }
    let ln = json_codec::j_i64(root, "editor.lineNumbers", json_codec::j_i64(root, "editor_line_numbers", out.editor_line_numbers));
    if ln >= 0 && ln <= 2 { out.editor_line_numbers = ln as! i32; }
    let mode, _ = json::as_string(json::member(root, "editor.lineNumbers"));
    if mode == "off" { out.editor_line_numbers = ide_state::LN_OFF; }
    if mode == "on" { out.editor_line_numbers = ide_state::LN_ON; }
    if mode == "relative" { out.editor_line_numbers = ide_state::LN_RELATIVE; }
    out.editor_word_wrap = json_codec::j_bool(root, "editor.wordWrap", json_codec::j_bool(root, "editor_word_wrap", out.editor_word_wrap));
    let wrap, _ = json::as_string(json::member(root, "editor.wordWrap"));
    if wrap == "off" { out.editor_word_wrap = false; }
    if wrap == "on" || wrap == "bounded" || wrap == "wordWrapColumn" { out.editor_word_wrap = true; }
    out.editor_format_on_save = json_codec::j_bool(root, "editor.formatOnSave", json_codec::j_bool(root, "editor_format_on_save", out.editor_format_on_save));
    let auto_mode_a, _ = json::as_string(json::member(root, "files.autoSave"));
    let auto_mode_b, _ = json::as_string(json::member(root, "auto_save"));
    let auto_mode = if auto_mode_a.len > 0 { auto_mode_a } else { auto_mode_b };
    if auto_mode == "afterDelay" { out.auto_save = true; }
    if auto_mode == "off" { out.auto_save = false; }
    if auto_mode_a.len == 0 { out.auto_save = json_codec::j_bool(root, "files.autoSave", json_codec::j_bool(root, "auto_save", out.auto_save)); }
    let delay = json_codec::j_i64(root, "auto_save_delay_ms", out.auto_save_delay_ms);
    let delay_legacy = json_codec::j_i64(root, "files.autoSaveDelay", delay);
    if delay_legacy >= 100 && delay_legacy <= 10000 { out.auto_save_delay_ms = delay_legacy; }
    out.editor_minimap = json_codec::j_bool(root, "editor.minimap.enabled", json_codec::j_bool(root, "editor_minimap", out.editor_minimap));
    out.breadcrumbs_enabled = json_codec::j_bool(root, "breadcrumbs.enabled", json_codec::j_bool(root, "breadcrumbs_enabled", out.breadcrumbs_enabled));
    var sh: u8[>..] = [];
    if !json_codec::j_str(root, "terminal.integrated.shell", sh) && !json_codec::j_str(root, "terminal_shell", sh) {
        let _ = json_codec::j_str(root, "terminal.integrated.shell.osx", sh);
    }
    if (personal && sh.len > 0 && sh.len <= 64) || (workspace_policy::allow_workspace_shell(trusted, sh.len) && sh[0] == '/') {
        out.terminal_shell.clear();
        out.terminal_shell.append(sh[..]);
    }
}

// Read old profiles in the same precedence order as the Rust desktop.
fn load_workspace_settings(folder: const u8[:], out: DesktopPrefs&) -> bool {
    if folder.len == 0 { return false; }
    let trusted = is_workspace_trusted(folder);
    var loaded = false;
    let folders = ["/.vscode", "/.vsrustium", "/.rscode", "/.kstudio"];
    for sub in folders {
        let dir = str(folder, sub);
        if stat_kind(dir, false) == 2 && load_settings_file(str(dir, "/settings.json"), out, trusted) {
            loaded = true;
        }
    }
    return loaded;
}

fn association_fits(used: i64, pattern: i64, language: i64, remove: bool) -> bool
    ensures association_slot: !result || (used >= 0 && used + 1 <= MAX_FILE_ASSOCIATIONS)
    ensures pattern_length: !result || (pattern > 0 && pattern <= 512)
    ensures language_length: !result || (language >= 0 && language <= 256 && remove == (language == 0))
    ensures association_ok: !(used >= 0 && used < MAX_FILE_ASSOCIATIONS && pattern > 0 && pattern <= 512 &&
                              language >= 0 && language <= 256 && remove == (language == 0)) || result
{
    return used >= 0 && used < MAX_FILE_ASSOCIATIONS && pattern > 0 && pattern <= 512 &&
           language >= 0 && language <= 256 && remove == (language == 0);
}

fn association_text(value: const u8[:]) -> bool {
    for c in value { if c < 32 || c == 127 { return false; } }
    return true;
}

fn read_association_layer(path: const u8[:], personal: bool, seen: dictionary<u8[..512], bool>&,
                          out: FileAssociation[>..]&) -> bool {
    let limit = if personal { MAX_DESKTOP_BYTES } else { workspace_policy::MAX_SETTINGS_BYTES };
    if stat_kind(path, false) != 1 || stat_size(path, false) > limit { return false; }
    var raw: u8[>..] = [];
    if !read_file(path, raw) || raw.len > limit { return false; }
    var clean: u8[>..] = [];
    if personal { clean.append(raw[..]); }
    else if !settings_json(raw[..], clean) { return false; }
    var nodes: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(clean[..], nodes, decoded);
    if !root || err.len > 0 || (personal && json_codec::j_i64(root, "version", 0) != 1) { return false; }
    let rules = json::member(root, FILE_ASSOCIATIONS_KEY);
    if !rules { return true; }
    match rules.val { Obj => {}, _ => { return true; }, }
    var item = rules.first;
    while item && seen.count < MAX_FILE_ASSOCIATIONS {
        let id, present = json::as_string(item);
        let remove = match item.val { Null => true, _ => false, };
        if (present || remove) && association_fits(seen.count, item.key.len, id.len, remove) &&
           association_text(item.key) && association_text(id) {
            var rule = FileAssociation { .. };
            rule.pattern.append(item.key);
            rule.language.append(id);
            var key = rule.pattern;
            to_lower(key[..]);
            if insert(seen, key, true) && !remove { out.push(rule); }
        }
        item .= item.next;
    }
    return true;
}

// Highest precedence first. A null value consumes a slot and masks only the
// matching key. The caller can keep the first match for same-length globs.
fn load_file_associations(dir: const u8[:], folder: const u8[:], out: FileAssociation[>..]&) -> bool {
    out.clear();
    var seen = dictionary<u8[..512], bool> { .. };
    var loaded = false;
    if folder.len > 0 {
        let folders = ["/.kstudio", "/.rscode", "/.vsrustium", "/.vscode"];
        for sub in folders {
            if seen.count >= MAX_FILE_ASSOCIATIONS { break; }
            let base = str(folder, sub);
            if stat_kind(base, false) == 2 && read_association_layer(str(base, "/settings.json"), false, seen, out) {
                loaded = true;
            }
        }
    }
    if dir.len > 0 && seen.count < MAX_FILE_ASSOCIATIONS && read_association_layer(str(dir, "/desktop.json"), true, seen, out) {
        loaded = true;
    }
    return loaded;
}

fn append_setting_value(buf: u8[>..]&, idx: i64, legacy: bool, p: const DesktopPrefs&) {
    if idx == 0 { format(buf, p.editor_font_size); }
    if idx == 1 { format(buf, p.editor_tab_size); }
    if idx == 2 {
        if legacy {
            json::format_string(buf, if p.editor_line_numbers == 0 { "off" } else if p.editor_line_numbers == 2 { "relative" } else { "on" });
        } else { format(buf, p.editor_line_numbers); }
    }
    if idx == 3 {
        if legacy { json::format_string(buf, if p.editor_word_wrap { "on" } else { "off" }); }
        else { json::format_bool(buf, p.editor_word_wrap); }
    }
    if idx == 4 { json::format_bool(buf, p.editor_minimap); }
    if idx == 5 { json::format_bool(buf, p.breadcrumbs_enabled); }
    if idx == 6 { json::format_bool(buf, p.editor_format_on_save); }
    if idx == 7 { json::format_string(buf, p.terminal_shell[..]); }
    if idx == 8 { append_file_icon_theme(buf, p); }
    if idx == 9 { json::format_string(buf, if p.auto_save { "afterDelay" } else { "off" }); }
    if idx == 10 { format(buf, p.auto_save_delay_ms); }
}

// Only replace the scalar spans we own. Leave comments, nested extension
// settings, escaped keys and arbitrary precision numeric literals untouched.
fn merge_workspace_settings(raw: const u8[:], p: const DesktopPrefs&, trusted: bool, buf: u8[>..]&, icons_only: bool = false, changed: const bool[:] = []) -> bool {
    buf.clear();
    var clean: u8[>..] = [];
    if !settings_json(raw, clean) { return false; }
    let keys = ["editor_font_size", "editor_tab_size", "editor_line_numbers", "editor_word_wrap",
                "editor_minimap", "breadcrumbs_enabled", "editor_format_on_save", "terminal_shell", FILE_ICON_THEME_KEY,
                "auto_save", "auto_save_delay_ms"];
    let old = ["editor.fontSize", "editor.tabSize", "editor.lineNumbers", "editor.wordWrap",
               "editor.minimap.enabled", "breadcrumbs.enabled", "editor.formatOnSave", "terminal.integrated.shell.osx", FILE_ICON_THEME_KEY,
               "files.autoSave", "files.autoSaveDelay"];
    var found: bool[11] = [false; 11];
    if changed.len != 0 && changed.len != found.len { return false; }
    // Icon selection is independent of editor and shell overrides. Changing
    // either group must not pin inherited values from the other group.
    let first: i64 = if icons_only { 8 } else { 0 };
    let count: i64 = if icons_only { 9 } else { 11 };
    let shell_allowed = workspace_policy::allow_workspace_shell(trusted, p.terminal_shell.len);
    var cursor: i64 = 0;
    var last: i64 = 0;
    var valid = true;
    var r = json::reader(clean[..]);
    let _ = json::peek(r);
    let opening = r.pos;
    json::each_member(r) { name =>
        let c = json::peek(r);
        let start = r.pos;
        json::skip_value(r);
        last = r.pos;
        for idx in first..count {
            if (idx == 7 && !shell_allowed) || (changed.len > 0 && !changed[idx]) { continue; }
            if name == keys[idx] || name == old[idx] || (idx == 7 && name == "terminal.integrated.shell") {
                if !workspace_policy::can_replace(cursor, start, last, raw.len) || c == '{' || c == '[' {
                    valid = false;
                } else {
                    let size = workspace_policy::replacement_length(start, last);
                    buf.append(raw[cursor..start]);
                    let legacy = name == old[idx];
                    let value = raw[start..(start + size)];
                    if legacy && idx == 3 && p.editor_word_wrap && (value == "\"bounded\"" || value == "\"wordWrapColumn\"") {
                        buf.append(value);
                    } else { append_setting_value(buf, idx, legacy, p); }
                    cursor = (start + size);
                    found[idx] = true;
                }
            }
        }
    };
    if !json::finish(r) || !valid { return false; }
    var comma = last > 0;
    if !comma { last = opening + 1; }
    buf.append(raw[cursor..last]);
    for idx in first..count {
        if (idx == 7 && !shell_allowed) || (changed.len > 0 && !changed[idx]) { continue; }
        if !found[idx] {
            if comma { buf.push(','); }
            json::format_key(buf, keys[idx]);
            append_setting_value(buf, idx, false, p);
            comma = true;
        }
    }
    buf.append(raw[last..]);
    return settings_json(buf[..], clean);
}

// Keep inherited preferences absent. The order matches append_setting_value.
fn save_editor_changes(folder: const u8[:], previous: const DesktopPrefs&, p: const DesktopPrefs&) -> bool {
    let changed = [previous.editor_font_size != p.editor_font_size, previous.editor_tab_size != p.editor_tab_size,
        previous.editor_line_numbers != p.editor_line_numbers, previous.editor_word_wrap != p.editor_word_wrap,
        previous.editor_minimap != p.editor_minimap, previous.breadcrumbs_enabled != p.breadcrumbs_enabled,
        previous.editor_format_on_save != p.editor_format_on_save, previous.terminal_shell[..] != p.terminal_shell[..],
        false, previous.auto_save != p.auto_save, previous.auto_save_delay_ms != p.auto_save_delay_ms];
    return save_workspace_settings(folder, p, false, changed[..]);
}

fn save_workspace_settings(folder: const u8[:], p: const DesktopPrefs&, icons_only: bool = false, changed: const bool[:] = []) -> bool {
    if folder.len == 0 || !os::is_dir(folder) { return false; }
    let dir = str(folder, "/.kstudio");
    if !os::make_dir_all(dir) || stat_kind(dir, false) != 2 { return false; }
    let path = str(dir, "/settings.json");
    let kind = stat_kind(path, false);
    var original: u8[>..] = [];
    if kind == 0 { original.append("{}\n"); }
    else if kind != 1 || stat_size(path, false) > workspace_policy::MAX_SETTINGS_BYTES || !read_file(path, original) { return false; }
    var buf: u8[>..] = [];
    if !merge_workspace_settings(original[..], p, is_workspace_trusted(folder), buf, icons_only, changed) { return false; }
    // Catch an external editor changing the file while the merge was in progress.
    var current: u8[>..] = [];
    if stat_kind(path, false) != kind { return false; }
    if kind == 1 && (!read_file(path, current) || current[..] != original[..]) { return false; }
    if kind == 1 && original[..] == buf[..] { return true; }
    return os::write_file_atomic(path, buf[..]);
}


fn msg_slice_from_arena(m: const kense_workspace::ChatMessage&, arena: const u8[:]) -> const u8[:] {
    if m.arena_off >= 0 && m.arena_len > 0 && m.arena_off + m.arena_len <= arena.len {
        return arena[m.arena_off..m.arena_off + m.arena_len];
    }
    return m.content[..];
}

// Per-session sharded persistence (`<dir>/sessions/index.json` + `<dir>/sessions/s_<id>.json`)
// preserving full unbounded `msg_arena` text (>512B) + all session metadata (harness, cli_session_id, pin, archive, worktree).
fn save_sessions_ex(dir: const u8[:], sessions: const kense_workspace::AgentSession[:],
                    messages: const kense_workspace::ChatMessage[:], msg_arena: const u8[:]) -> bool {
    if dir.len == 0 || !os::make_dir_all(dir) { return false; }
    let sdir = str(dir, "/sessions");
    if !os::make_dir_all(sdir) { return false; }

    var idx_buf: u8[>..] = [];
    idx_buf.append("{\"version\":2,\"sessions\":[");
    for i in sessions.len {
        let s = sessions[i];
        if i > 0 { idx_buf.push(','); }
        idx_buf.push('{');
        json_codec::jb_i64(idx_buf, "id", s.id, false);
        json_codec::jb_str(idx_buf, "title", s.title[..], true);
        json_codec::jb_i64(idx_buf, "target", s.target, true);
        json_codec::jb_i64(idx_buf, "model_idx", s.model_idx, true);
        json_codec::jb_i64(idx_buf, "harness_idx", s.harness_idx, true);
        json_codec::jb_str(idx_buf, "folder_path", s.folder_path[..], true);
        json_codec::jb_str(idx_buf, "status", s.status[..], true);
        json_codec::jb_str(idx_buf, "cli_session_id", s.cli_session_id[..], true);
        json_codec::jb_i64(idx_buf, "msg_count", s.msg_count, true);
        json_codec::jb_bool(idx_buf, "pinned", s.pinned, true);
        json_codec::jb_bool(idx_buf, "archived", s.archived, true);
        json_codec::jb_str(idx_buf, "worktree_path", s.worktree_path[..], true);
        json_codec::jb_str(idx_buf, "branch_name", s.branch_name[..], true);
        idx_buf.push('}');

        // Write per-session message shard with full msg_arena text!
        var mbuf: u8[>..] = [];
        mbuf.append("{\"version\":2,\"session_id\":");
        format(mbuf, s.id);
        mbuf.append(",\"messages\":[");
        var first_m = true;
        for mi in messages.len {
            let m = messages[mi];
            if m.session_id != s.id { continue; }
            if !first_m { mbuf.push(','); }
            first_m = false;
            mbuf.push('{');
            json_codec::jb_i64(mbuf, "session_id", m.session_id, false);
            json_codec::jb_i64(mbuf, "role", m.role, true);
            json_codec::jb_str(mbuf, "content", msg_slice_from_arena(m, msg_arena), true);
            json_codec::jb_str(mbuf, "meta", m.meta[..], true);
            mbuf.push('}');
        }
        mbuf.append("]}\n");
        var sf: u8[>..] = [];
        sf.append(sdir); sf.append("/s_"); format(sf, s.id); sf.append(".json");
        let _ = os::write_file_atomic(sf[..], mbuf[..]);
    }
    idx_buf.append("]}\n");
    return os::write_file_atomic(str(sdir, "/index.json"), idx_buf[..]);
}

fn save_sessions(dir: const u8[:], sessions: const kense_workspace::AgentSession[:],
                 messages: const kense_workspace::ChatMessage[:]) -> bool {
    return save_sessions_ex(dir, sessions, messages, "");
}

fn parse_session_item(item: json::Node?, max_id: i64&) -> kense_workspace::AgentSession {
    var tmp: u8[>..] = [];
    var s = kense_workspace::AgentSession {
        id: json_codec::j_i64(item, "id", 0),
        target: json_codec::j_i64(item, "target", 1) as! i32,
        model_idx: json_codec::j_i64(item, "model_idx", 0) as! i32,
        harness_idx: json_codec::j_i64(item, "harness_idx", 0) as! i32,
        msg_count: json_codec::j_i64(item, "msg_count", 0),
        pinned: json_codec::j_bool(item, "pinned", false),
        archived: json_codec::j_bool(item, "archived", false),
        ..
    };
    if s.id > max_id { max_id = s.id; }
    if json_codec::j_str(item, "title", tmp) {
        let n = if tmp.len > 128 { 128 } else { tmp.len };
        if n > 0 { s.title.append(tmp[0..n]); }
    }
    if json_codec::j_str(item, "folder_path", tmp) {
        let n = if tmp.len > 256 { 256 } else { tmp.len };
        if n > 0 { s.folder_path.append(tmp[0..n]); }
    }
    if json_codec::j_str(item, "status", tmp) {
        s.status.clear();
        let n = if tmp.len > 32 { 32 } else { tmp.len };
        if n > 0 { s.status.append(tmp[0..n]); }
    }
    if json_codec::j_str(item, "cli_session_id", tmp) {
        let n = if tmp.len > 128 { 128 } else { tmp.len };
        if n > 0 { s.cli_session_id.append(tmp[0..n]); }
    }
    if json_codec::j_str(item, "worktree_path", tmp) {
        let n = if tmp.len > 256 { 256 } else { tmp.len };
        if n > 0 { s.worktree_path.append(tmp[0..n]); }
    }
    if json_codec::j_str(item, "branch_name", tmp) {
        let n = if tmp.len > 64 { 64 } else { tmp.len };
        if n > 0 { s.branch_name.append(tmp[0..n]); }
    }
    return s;
}

fn append_parsed_messages(m_arr: json::Node?, messages: kense_workspace::ChatMessage[>..]&, msg_arena: u8[>..]&) {
    if !m_arr { return; }
    var tmp: u8[>..] = [];
    json::each(m_arr) { item =>
        var m = kense_workspace::ChatMessage {
            session_id: json_codec::j_i64(item, "session_id", 0),
            role: json_codec::j_i64(item, "role", 0) as! i32,
            ..
        };
        if json_codec::j_str(item, "content", tmp) {
            let n = if tmp.len > 512 { 512 } else { tmp.len };
            if n > 0 { m.content.append(tmp[0..n]); }
            if tmp.len > 0 {
                m.arena_off = msg_arena.len;
                m.arena_len = tmp.len;
                msg_arena.append(tmp[..]);
            }
        }
        if json_codec::j_str(item, "meta", tmp) {
            let n = if tmp.len > 128 { 128 } else { tmp.len };
            if n > 0 { m.meta.append(tmp[0..n]); }
        }
        messages.push(m);
    };
}

fn load_sessions_ex(dir: const u8[:], sessions: kense_workspace::AgentSession[>..]&,
                    messages: kense_workspace::ChatMessage[>..]&, msg_arena: u8[>..]&, next_id_out: i64&) -> bool {
    sessions.clear();
    messages.clear();
    msg_arena.clear();
    next_id_out = 1;
    if dir.len == 0 { return false; }

    // 1. Prefer v2 sharded sessions (`<dir>/sessions/index.json` + per-session `s_<id>.json`)
    let sdir = str(dir, "/sessions");
    let idx_path = str(sdir, "/index.json");
    if stat_kind(idx_path, false) == 1 && stat_size(idx_path, false) <= 16777216 {
        var raw: u8[>..] = [];
        if read_file(idx_path, raw) {
            var nodes: json::Node[>..] = [];
            var dec: u8[>..] = [];
            let root, perr = json::parse(raw[..], nodes, dec);
            if perr.len == 0 && root {
                var max_id: i64 = 0;
                let s_arr = json::member(root, "sessions");
                if s_arr {
                    json::each(s_arr) { item =>
                        sessions.push(parse_session_item(item, max_id));
                    };
                }
                for si in sessions.len {
                    var sf: u8[>..] = [];
                    sf.append(sdir); sf.append("/s_"); format(sf, sessions[si].id); sf.append(".json");
                    if stat_kind(sf[..], false) != 1 || stat_size(sf[..], false) > 16777216 { continue; }
                    var mraw: u8[>..] = [];
                    if read_file(sf[..], mraw) {
                        var mn: json::Node[>..] = [];
                        var md: u8[>..] = [];
                        let mroot, merr = json::parse(mraw[..], mn, md);
                        if merr.len == 0 && mroot {
                            append_parsed_messages(json::member(mroot, "messages"), messages, msg_arena);
                        }
                    }
                }
                next_id_out = max_id + 1;
                return true;
            }
        }
    }

    // 2. Fallback: migrate legacy `<dir>/sessions.json` (raised limit to 16 MiB)
    let path = str(dir, "/sessions.json");
    if stat_kind(path, false) != 1 || stat_size(path, false) > 16777216 { return false; }
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return false; }
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(raw[..], nodes, dec);
    if perr.len > 0 || !root { return false; }
    var max_id: i64 = 0;
    let s_arr = json::member(root, "sessions");
    if s_arr {
        json::each(s_arr) { item =>
            sessions.push(parse_session_item(item, max_id));
        };
    }
    append_parsed_messages(json::member(root, "messages"), messages, msg_arena);
    next_id_out = max_id + 1;
    return true;
}

fn load_sessions(dir: const u8[:], sessions: kense_workspace::AgentSession[>..]&,
                 messages: kense_workspace::ChatMessage[>..]&, next_id_out: i64&) -> bool {
    var dummy_arena: u8[>..] = [];
    return load_sessions_ex(dir, sessions, messages, dummy_arena, next_id_out);
}

// Crash-safe Hot-Exit dirty buffer backups (`<dir>/backups/b_<fnv1a>.json`)
fn path_fnv1a_hex(p: const u8[:], out: u8[..24]&) {
    out.clear();
    var h: u64 = 14695981039346656037;
    for i in p.len {
        h = (h ^ p[i]) * 1099511628211;
    }
    let hex = "0123456789abcdef";
    for shift in 0..16 {
        let nib = ((h >> ((15 - shift) * 4)) & 15) as! i64;
        out.push(hex[nib]);
    }
}

fn save_hot_backup(dir: const u8[:], full_path: const u8[:], content: const u8[:], disk_digest: const u8[:] = "") -> bool {
    if disk_digest.len > 64 { return false; }
    if dir.len == 0 || !workspace_policy::valid_backup_key(full_path.len) { return false; }
    let bdir = str(dir, "/backups");
    if !os::make_dir_all(bdir) { return false; }
    var hid: u8[..24] = "";
    path_fnv1a_hex(full_path, hid);
    var bpath: u8[>..] = [];
    bpath.append(bdir); bpath.append("/b_"); bpath.append(hid[..]); bpath.append(".json");
    var buf: u8[>..] = [];
    buf.push('{');
    json_codec::jb_str(buf, "path", full_path, false);
    json_codec::jb_str(buf, "content", content, true);
    if disk_digest.len > 0 { json_codec::jb_str(buf, "diskDigest", disk_digest, true); }
    buf.append("}\n");
    return os::write_file_atomic(bpath[..], buf[..]);
}

fn remove_hot_backup(dir: const u8[:], full_path: const u8[:]) {
    if dir.len == 0 || !workspace_policy::valid_backup_key(full_path.len) { return; }
    var hid: u8[..24] = "";
    path_fnv1a_hex(full_path, hid);
    var bpath: u8[>..] = [];
    bpath.append(dir); bpath.append("/backups/b_"); bpath.append(hid[..]); bpath.append(".json");
    if os::file_exists(bpath[..]) {
        let _ = os::delete_file(bpath[..]);
    }
}

fn list_hot_backups(dir: const u8[:], paths_out: u8[..512][>..]&, contents_out: u8[>..]&, offs_out: i64[>..]&, lens_out: i64[>..]&) -> i64 {
    var digests: u8[..64][>..] = [];
    return list_hot_backups_with_digest(dir, paths_out, contents_out, offs_out, lens_out, digests);
}

fn list_hot_backups_with_digest(dir: const u8[:], paths_out: u8[..512][>..]&, contents_out: u8[>..]&,
                                offs_out: i64[>..]&, lens_out: i64[>..]&, digests: u8[..64][>..]&) -> i64 {
    paths_out.clear(); contents_out.clear(); offs_out.clear(); lens_out.clear(); digests.clear();
    if dir.len == 0 { return 0; }
    let bdir = str(dir, "/backups");
    if !os::is_dir(bdir) { return 0; }
    var list_raw: u8[>..] = [];
    if !os::list_dir(bdir, list_raw) { return 0; }
    var pos: i64 = 0;
    while pos < list_raw.len {
        var end = pos;
        while end < list_raw.len && list_raw[end] != '\n' { end += 1; }
        let name = list_raw[pos..end];
        pos = end + 1;
        if !starts_with(name, "b_") || !ends_with(name, ".json") { continue; }
        let fp = str(bdir, "/", name);
        if stat_kind(fp, false) != 1 { continue; }
        var raw: u8[>..] = [];
        if !read_file(fp, raw) { continue; }
        var nodes: json::Node[>..] = [];
        var dec: u8[>..] = [];
        let root, perr = json::parse(raw[..], nodes, dec);
        if perr.len > 0 || !root { continue; }
        var bp: u8[>..] = [];
        var bc: u8[>..] = [];
        if json_codec::j_str(root, "path", bp) && workspace_policy::valid_backup_key(bp.len) {
            if !json_codec::j_str(root, "content", bc) { continue; }
            var expected: u8[..24] = "";
            path_fnv1a_hex(bp[..], expected);
            if name != str("b_", expected[..], ".json") { continue; }
            var p512: u8[..512] = "";
            p512.append(bp[..]);
            var digest: u8[..64] = "";
            let saved, have = json::as_string(json::member(root, "diskDigest"));
            if have && saved.len <= 64 { digest.append(saved); }
            digests.push(digest);
            paths_out.push(p512);
            offs_out.push(contents_out.len);
            lens_out.push(bc.len);
            if bc.len > 0 { contents_out.append(bc[..]); }
        }
    }
    return paths_out.len;
}

// Secure API Key storage: macOS Keychain (`security` CLI) with 0600 `./kstudio/secrets.json` fallback
fn save_cloud_secret(dir: const u8[:], provider_key: const u8[:], value: const u8[:]) -> bool {
    if dir.len == 0 || provider_key.len == 0 { return false; }
    if !os::make_dir_all(dir) { return false; }
    let spath = str(dir, "/secrets.json");
    var cur_anth: u8[>..] = [];
    var cur_oai:  u8[>..] = [];
    var cur_gem:  u8[>..] = [];
    var cur_base: u8[>..] = [];
    let _ = load_cloud_secret(dir, "ANTHROPIC_API_KEY", cur_anth);
    let _ = load_cloud_secret(dir, "OPENAI_API_KEY", cur_oai);
    let _ = load_cloud_secret(dir, "GEMINI_API_KEY", cur_gem);
    let _ = load_cloud_secret(dir, "KSTUDIO_LLM_BASE_URL", cur_base);
    if provider_key == "ANTHROPIC_API_KEY" { cur_anth.clear(); cur_anth.append(value); }
    else if provider_key == "OPENAI_API_KEY" { cur_oai.clear(); cur_oai.append(value); }
    else if provider_key == "GEMINI_API_KEY" { cur_gem.clear(); cur_gem.append(value); }
    else if provider_key == "KSTUDIO_LLM_BASE_URL" { cur_base.clear(); cur_base.append(value); }

    var buf: u8[>..] = [];
    buf.push('{');
    json_codec::jb_str(buf, "ANTHROPIC_API_KEY", cur_anth[..], false);
    json_codec::jb_str(buf, "OPENAI_API_KEY", cur_oai[..], true);
    json_codec::jb_str(buf, "GEMINI_API_KEY", cur_gem[..], true);
    json_codec::jb_str(buf, "KSTUDIO_LLM_BASE_URL", cur_base[..], true);
    buf.append("}\n");
    if !os::write_file_atomic(spath, buf[..]) { return false; }
    let _ = chmod(spath, 384); // 0600 owner-only rw
    return true;
}

fn load_cloud_secret(dir: const u8[:], provider_key: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if env(provider_key, out) && out.len > 0 { return true; }
    if dir.len == 0 { return false; }
    let spath = str(dir, "/secrets.json");
    if stat_kind(spath, false) != 1 || stat_size(spath, false) > 65536 { return false; }
    var raw: u8[>..] = [];
    if !read_file(spath, raw) { return false; }
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(raw[..], nodes, dec);
    if perr.len > 0 || !root { return false; }
    return json_codec::j_str(root, provider_key, out) && out.len > 0;
}

// Atomically materialize all 13 built-in Kburn/Klang skills to `<dir>/builtin/skills/`
// (parity with KCode's digest-checked built-in skill materialization).
fn materialize_builtin_skills(dir: const u8[:]) -> i64 {
    if dir.len == 0 { return 0; }
    let base = str(dir, "/builtin/skills");
    if !os::make_dir_all(base) { return 0; }
    let digest_path = str(base, "/.digest");
    let expected_digest = "kstudio-builtin-skills-v1-13";
    var cur_dig: u8[>..] = [];
    if read_file(digest_path, cur_dig) && trim(cur_dig[..]) == expected_digest {
        return skills_catalog::SKILL_COUNT;
    }
    var written: i64 = 0;
    for i in 0..skills_catalog::SKILL_COUNT {
        let slug = skills_catalog::skill_slug(i);
        let sdir = str(base, "/", slug);
        if !os::make_dir_all(sdir) { continue; }
        let spath = str(sdir, "/SKILL.md");
        if os::write_file_atomic(spath, skills_catalog::skill_markdown(i)) {
            written += 1;
        }
    }
    if written == skills_catalog::SKILL_COUNT {
        let _ = os::write_file_atomic(digest_path, expected_digest);
    }
    return written;
}

// Trust is tied to one exact canonical folder. Never honor configuration from
// the project itself as a trust grant. A filename hash only indexes the grant,
// the file's complete contents must also match the canonical path.
fn workspace_grant(folder: const u8[:], canonical: u8[>..]&, path: u8[>..]&, create: bool) -> bool {
    path.clear();
    canonical.clear();
    if folder.len == 0 || folder[0] != '/' || !os::is_dir(folder) { return false; }
    if !realpath(folder, canonical) || canonical.len == 0 { return false; }
    var dir: u8[>..] = [];
    if !data_dir(dir) { return false; }
    dir.append("/workspace_trust");
    if create && !os::make_dir_all(dir[..]) { return false; }
    if stat_kind(dir[..], false) != 2 { return false; }
    var key: u8[..24] = "";
    path_fnv1a_hex(canonical[..], key);
    path.append(dir[..]);
    path.push('/');
    path.append(key[..]);
    return true;
}

// Use the same canonical root as the trust grant, with a distinct suffix.
// Never read this preference from the workspace or treat it as a grant.
fn trust_banner_dismissed(folder: const u8[:]) -> bool {
    var canonical: u8[>..] = [];
    var path: u8[>..] = [];
    if !workspace_grant(folder, canonical, path, false) { return false; }
    path.append(".dismissed");
    if stat_kind(path[..], false) != 1 || stat_size(path[..], false) != canonical.len { return false; }
    var saved: u8[>..] = [];
    return os::read_file(path[..], saved) && saved[..] == canonical[..];
}

fn set_banner_dismissed(folder: const u8[:], dismissed: bool) -> bool {
    var canonical: u8[>..] = [];
    var path: u8[>..] = [];
    if !workspace_grant(folder, canonical, path, true) { return false; }
    path.append(".dismissed");
    let kind = stat_kind(path[..], false);
    if kind == 0 {
        if !dismissed { return true; }
        return os::write_file_atomic(path[..], canonical[..]) && trust_banner_dismissed(folder);
    }
    if kind != 1 || !trust_banner_dismissed(folder) { return false; }
    return dismissed || os::delete_file(path[..]);
}

fn is_workspace_trusted(folder: const u8[:]) -> bool {
    var canonical: u8[>..] = [];
    var path: u8[>..] = [];
    if !workspace_grant(folder, canonical, path, false) { return false; }
    if stat_kind(path[..], false) != 1 || stat_size(path[..], false) != canonical.len { return false; }
    var saved: u8[>..] = [];
    return os::read_file(path[..], saved) && saved[..] == canonical[..];
}

fn set_workspace_trusted(folder: const u8[:], trusted: bool) -> bool {
    var canonical: u8[>..] = [];
    var path: u8[>..] = [];
    if !workspace_grant(folder, canonical, path, true) { return false; }
    let kind = stat_kind(path[..], false);
    if kind == 0 {
        if !trusted { return true; }
        return os::write_file_atomic(path[..], canonical[..]) && is_workspace_trusted(folder);
    }
    if kind != 1 || !is_workspace_trusted(folder) { return false; }
    return trusted || os::delete_file(path[..]);
}

fn load_log_level(dir: const u8[:]) -> i32 {
    if dir.len == 0 { return ide_state::LOG_INFO; }
    let path = str(dir, "/log-level.txt");
    var raw: u8[>..] = [];
    if stat_kind(path, false) != 1 || stat_size(path, false) > 16 || !read_file(path, raw) { return ide_state::LOG_INFO; }
    for i in 0..6 {
        let level = i as! i32;
        if raw[..] == ide_state::log_level_name(level) { return level; }
    }
    return ide_state::LOG_INFO;
}

fn save_log_level(dir: const u8[:], level: i32) -> bool {
    if dir.len == 0 || !ide_state::log_level_valid(level) || !os::make_dir_all(dir) { return false; }
    return os::write_file_atomic(str(dir, "/log-level.txt"), ide_state::log_level_name(level));
}

fn save_window_log(dir: const u8[:], text: const u8[:]) -> bool {
    if dir.len == 0 || text.len > 32768 || !os::make_dir_all(dir) { return false; }
    return os::write_file_atomic(str(dir, "/window.log"), text);
}

fn read_window_log(dir: const u8[:], text: u8[>..]&) -> bool {
    text.clear();
    if dir.len == 0 { return false; }
    let path = str(dir, "/window.log");
    var raw: u8[>..] = [];
    if stat_kind(path, false) != 1 || stat_size(path, false) > 32768 ||
       !read_file(path, raw) || raw.len > 32768 { return false; }
    var rows: i64 = 0;
    var width: i64 = 0;
    for i in raw.len {
        if raw[i] == 10 {
            rows += 1;
            if rows > ide_state::LOG_ROWS { return false; }
            width = 0;
        } else {
            if raw[i] < 32 || raw[i] > 126 || width >= 160 { return false; }
            width += 1;
        }
    }
    if width != 0 { return false; }
    text.append(raw[..]);
    return true;
}
