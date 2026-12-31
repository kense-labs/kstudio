// Kense Domain Layer: Screens, legacy mode decoding, and IDE editor models.
// Pure domain logic — zero I/O, formally verified with `k verify --solver builtin`.

namespace kense_workspace;

import std;

// Top-level application screens: Splash -> Welcome ("立即开始") -> IDE Workspace
const SCREEN_SPLASH:    i32 = 0;
const SCREEN_WELCOME:   i32 = 1;
const SCREEN_WORKSPACE: i32 = 2;

// The legacy mode value remains decodable for old profiles. Runtime rendering
// exposes only the IDE code editor.
const MODE_AGENTS: i32 = 0;
const MODE_IDE:    i32 = 1;

// Stable semantic accents for the two primary workspace modes. The values
// remain in the domain layer so headless tests and the KUI renderer share one
// visual contract.
const MODE_AGENTS_ACCENT_HEX: i32 = 0x8250DF;
const MODE_IDE_ACCENT_HEX:    i32 = 0x4D60FD;

// Execution target pill ("Cloud" | "Local")
const TARGET_CLOUD: i32 = 0;
const TARGET_LOCAL: i32 = 1;

// Legacy alternate-workspace navigation values retained for profile decoding.
const AGENTS_NAV_SEARCH:      i32 = 0;
const AGENTS_NAV_HOME:        i32 = 1;
const AGENTS_NAV_BOTS:        i32 = 2;
const AGENTS_NAV_SECURITY:    i32 = 3;
const AGENTS_NAV_MORE:        i32 = 4;
const AGENTS_NAV_REVIEW:      i32 = 5;
const AGENTS_NAV_AUTOMATIONS: i32 = 6;
const AGENTS_NAV_WIKI:        i32 = 7;
const AGENTS_NAV_APPS:        i32 = 8;

// Left activity rail sections (IDE mode — aligned 1:1 with kstudio-rust SideBarView)
const IDE_NAV_EXPLORER:   i32 = 0;
const IDE_NAV_SEARCH:     i32 = 1;
const IDE_NAV_SCM:        i32 = 2;
const IDE_NAV_DEBUG:      i32 = 3;
const IDE_NAV_EXTENSIONS: i32 = 4;
const IDE_NAV_TESTING:    i32 = 5;
const IDE_NAV_COUNT:      i32 = 6;

// Message roles
const ROLE_USER:      i32 = 0;
const ROLE_ASSISTANT: i32 = 1;
const ROLE_SYSTEM:    i32 = 2;

// Splash screen timing (ms)
const SPLASH_DURATION_MS: i64 = 1900;

struct ChatMessage {
    session_id: i64       = 0,
    role:       i32       = ROLE_USER,
    content:    u8[..512] = "",
    meta:       u8[..128] = "",
    arena_off:  i64       = -1,
    arena_len:  i64       = 0,
}

struct AgentSession {
    id:             i64       = 0,
    title:          u8[..128] = "",
    target:         i32       = TARGET_LOCAL,
    model_idx:      i32       = 0,
    harness_idx:    i32       = 0,
    folder_path:    u8[..256] = "",
    status:         u8[..32]  = "Ready",
    cli_session_id: u8[..128] = "",
    msg_count:      i64       = 0,
    pinned:         bool      = false,
    archived:       bool      = false,
    worktree_path:  u8[..256] = "",
    branch_name:    u8[..64]  = "",
}

// The last row must be reachable even when the Explorer is shorter than the list.
fn explorer_scroll_start(requested: i64, total: i64, rows: i64) -> i64
    requires valid: total >= 0 && rows > 0
    ensures nonnegative: result >= 0
    ensures short_list: total > rows || result == 0
    ensures bounded: total <= rows || result <= total - rows
    ensures last_page: total <= rows || requested < total - rows || result == total - rows
    ensures exact: requested < 0 || requested > total - rows || result == requested
{
    if total <= rows || requested <= 0 { return 0; }
    if requested >= total - rows { return total - rows; }
    return requested;
}

fn explorer_window_end(start: i64, total: i64, rows: i64) -> i64
    requires valid: start >= 0 && start <= total && rows > 0
    ensures in_bounds: result >= start && result <= total
    ensures entire_tail: total - start > rows || result == total
    ensures full_page: total - start <= rows || result - start == rows
{
    if total - start <= rows { return total; }
    return start + rows;
}

struct DirectoryWatch {
    path: u8[..512] = "",
    signature: u64 = 0,
}

struct FileEntry {
    listing_signature: u64 = 0,
    name:       u8[..256] = "",
    full_path:  u8[..512] = "",
    rel_path:   u8[..512] = "",
    is_dir:     bool      = false,
    depth:      i32       = 0,
    expanded:   bool      = false,
    size_bytes: i64       = 0,
}

struct OpenFile {
    edited_ms: i64 = -1,
    document_id:   i64       = 0,
    revision:      i64       = 0,
    disk_digest:   u8[..64]  = "",
    backup_key:    u8[..512] = "",
    read_only:     bool      = false,
    binary:        bool      = false,
    disk_size:     i64       = 0,
    name:          u8[..128] = "",
    full_path:     u8[..512] = "",
    line_count:    i64       = 0,
    dirty:         bool      = false,
    pinned:        bool      = false,
    preview:       bool      = false,
    lang_override: i32       = -1,
}

// Formally verified domain rules & invariants

fn is_valid_screen(screen: i32) -> bool
    ensures exact: result == (screen >= SCREEN_SPLASH && screen <= SCREEN_WORKSPACE)
{
    return screen >= SCREEN_SPLASH && screen <= SCREEN_WORKSPACE;
}

fn is_valid_mode(mode: i32) -> bool
    ensures exact: result == (mode == MODE_AGENTS || mode == MODE_IDE)
{
    return mode == MODE_AGENTS || mode == MODE_IDE;
}

// Normalize persisted and automation input to the only supported workspace.
fn normalize_workspace_mode(_legacy_mode: i32) -> i32
    ensures pure_ide: result == MODE_IDE
{
    return MODE_IDE;
}

fn mode_accent_hex(mode: i32) -> i32
    requires valid: mode == MODE_AGENTS || mode == MODE_IDE
    ensures agents: mode == MODE_AGENTS || result == MODE_IDE_ACCENT_HEX
    ensures ide: mode == MODE_IDE || result == MODE_AGENTS_ACCENT_HEX
{
    if mode == MODE_AGENTS { return MODE_AGENTS_ACCENT_HEX; }
    return MODE_IDE_ACCENT_HEX;
}

fn is_valid_ide_nav(nav: i32) -> bool
    ensures exact: result == (nav >= IDE_NAV_EXPLORER && nav < IDE_NAV_COUNT)
{
    return nav >= IDE_NAV_EXPLORER && nav < IDE_NAV_COUNT;
}

fn is_valid_target(target: i32) -> bool
    ensures exact: result == (target == TARGET_CLOUD || target == TARGET_LOCAL)
{
    return target == TARGET_CLOUD || target == TARGET_LOCAL;
}

// Progress of the startup splash animation in permille [0, 1000].
fn splash_progress_permille(elapsed_ms: i64, duration_ms: i64) -> i64
    requires pos_dur: duration_ms > 0 && duration_ms <= 60000
    requires bounded_elapsed: elapsed_ms >= -1000000 && elapsed_ms <= 1000000
    ensures bounded: result >= 0 && result <= 1000
    ensures zero_when_non_pos: !(elapsed_ms <= 0) || (result == 0)
    ensures full_when_done: !(elapsed_ms >= duration_ms) || (result == 1000)
{
    if elapsed_ms <= 0 { return 0; }
    if elapsed_ms >= duration_ms { return 1000; }
    let p = (elapsed_ms * 1000) / duration_ms;
    if p < 0 { return 0; }
    if p > 1000 { return 1000; }
    return p;
}

// After startup splash completes: land on Welcome ("立即开始"), or Workspace if already entered.
fn screen_after_splash(already_entered: bool) -> i32
    ensures valid: result >= SCREEN_SPLASH && result <= SCREEN_WORKSPACE
    ensures enters_workspace_if_started: (result == SCREEN_WORKSPACE) == already_entered
    ensures lands_welcome_first: (result == SCREEN_WELCOME) == (!already_entered)
{
    if already_entered { return SCREEN_WORKSPACE; }
    return SCREEN_WELCOME;
}

// Clicking "立即开始" transitions cleanly into Workspace from any screen.
fn enter_workspace_screen(current: i32) -> i32
    requires valid_cur: current >= SCREEN_SPLASH && current <= SCREEN_WORKSPACE
    ensures enters_workspace: result == SCREEN_WORKSPACE
{
    let _ = current;
    return SCREEN_WORKSPACE;
}

// Fail-closed screen guard: never show Workspace until entered_workspace is true.
fn resolve_screen(current: i32, entered_workspace: bool) -> i32
    requires valid_cur: current >= SCREEN_SPLASH && current <= SCREEN_WORKSPACE
    ensures valid: result >= SCREEN_SPLASH && result <= SCREEN_WORKSPACE
    ensures welcome_until_started: !(current == SCREEN_WORKSPACE && !entered_workspace) || (result == SCREEN_WELCOME)
    ensures stays_workspace_if_started: !(current == SCREEN_WORKSPACE && entered_workspace) || (result == SCREEN_WORKSPACE)
{
    if current == SCREEN_WORKSPACE && !entered_workspace {
        return SCREEN_WELCOME;
    }
    return current;
}

// Toggle between Agents mode and IDE mode.
fn toggle_workspace_mode(current: i32) -> i32
    requires valid_mode: current == MODE_AGENTS || current == MODE_IDE
    ensures valid_next: result == MODE_AGENTS || result == MODE_IDE
    ensures flips: result != current
{
    if current == MODE_AGENTS { return MODE_IDE; }
    return MODE_AGENTS;
}

// Clamp sidebar width safely given viewport width.
fn clamp_sidebar_width(preferred: i64, viewport_w: i64) -> i64
    requires pos_vp: viewport_w >= 360 && viewport_w <= 16384
    requires reasonable_pref: preferred >= 0 && preferred <= 4096
    ensures bounded: result >= 180 && result <= 360
    ensures fits_viewport: result <= viewport_w / 2
{
    var w = preferred;
    if w < 180 { w = 180; }
    if w > 360 { w = 360; }
    let half = viewport_w / 2;
    if w > half { return half; }
    return w;
}

// Clamp right AI panel width safely in IDE mode.
fn clamp_right_panel_width(preferred: i64, viewport_w: i64) -> i64
    requires pos_vp: viewport_w >= 640 && viewport_w <= 16384
    requires reasonable_pref: preferred >= 0 && preferred <= 4096
    ensures bounded: result >= 260 && result <= 440
    ensures fits_viewport: result <= viewport_w / 2
{
    var w = preferred;
    if w < 260 { w = 260; }
    if w > 440 { w = 440; }
    let half = viewport_w / 2;
    if w > half { return half; }
    return w;
}

// Legacy workspace files may carry the removed secondary-panel bit. The field
// remains decoded for compatibility, while the current IDE always starts closed.
fn close_removed_secondary_panel(_legacy_open: bool) -> bool
    ensures closed: !result
{
    return false;
}

// A primary sidebar move never reopens the retired secondary panel.
fn primary_sidebar_destination(on_right: bool, reset: bool) -> bool
    ensures reset_left: !reset || !result
    ensures move: reset || (result != on_right)
{
    return !reset && !on_right;
}

fn status_bar_height(visible: bool) -> i64
    ensures bounds: result >= 0 && result <= 28
    ensures shown: !visible || result == 28
    ensures hidden: visible || result == 0
{
    if visible { return 28; }
    return 0;
}

// Clamp bottom Problems/Output panel height safely in IDE mode.
fn clamp_bottom_panel_height(preferred: i64, viewport_h: i64) -> i64
    requires pos_vp: viewport_h >= 240 && viewport_h <= 16384
    requires reasonable_pref: preferred >= 0 && preferred <= 4096
    ensures bounded: result >= 110 && result <= 420
    ensures fits_viewport: result <= viewport_h / 2
{
    var h = preferred;
    if h < 110 { h = 110; }
    if h > 420 { h = 420; }
    let half = viewport_h / 2;
    if h > half { return half; }
    return h;
}

// Clamp active session index when session count changes.
fn clamp_session_index(idx: i64, count: i64) -> i64
    requires non_neg_count: count >= 0
    ensures empty_gives_neg1: !(count == 0) || (result == -1)
    ensures non_empty_valid: !(count > 0) || (result >= -1 && result < count)
{
    if count == 0 { return -1; }
    if idx < -1 { return -1; }
    if idx >= count { return count - 1; }
    return idx;
}

// Pure hit-test geometry for frameless window titlebar dragging (2 non-overlapping drag zones).
fn point_in_drag_zones(x: i32, y: i32, bar_h: i32, l0: i32, r0: i32, l1: i32, r1: i32) -> bool
    requires valid_bar: bar_h >= 24 && bar_h <= 80
    ensures outside_bar_never_drags: !(y < 0 || y >= bar_h) || (!result)
    ensures traffic_lights_never_drag: !(x < 74) || (!result)
    ensures control_hit: !(bar_h == 35 && y >= 3 && (x < l0 || x >= r0) && (x < l1 || x >= r1)) || !result
    ensures left_gap: !(x >= 74 && y >= 0 && y < bar_h && x >= l0 && x < r0) || result
    ensures right_gap: !(x >= 74 && y >= 0 && y < bar_h && x >= l1 && x < r1) || result
{
    if y < 0 || y >= bar_h || x < 74 { return false; }
    // In the 35px IDE bar the sidebar toggle starts at y=3.5.
    if y < 3 || (bar_h != 35 && y < 6) { return true; }
    if l0 < r0 && x >= l0 && x < r0 { return true; }
    if l1 < r1 && x >= l1 && x < r1 { return true; }
    return false;
}

// Pure hit-test geometry for Devin-style ActivityBar hover-peek floating sidebar.
// Enters peek when pointer enters the left ActivityBar [0, rail_w) within [top_y, bottom_y);
// stays open while pointer travels across the peeked sidebar [0, rail_w + panel_w).
fn sidebar_peek_zone(
    mouse_x: i64,
    mouse_y: i64,
    rail_w: i64,
    panel_w: i64,
    top_y: i64,
    bottom_y: i64,
    currently_peeking: bool,
) -> bool
    requires valid_rail: rail_w >= 24 && rail_w <= 96
    requires valid_panel: panel_w >= 180 && panel_w <= 480
    requires valid_band: top_y >= 0 && bottom_y > top_y && bottom_y <= 16384
    ensures outside_band_never_peeks: !(mouse_y < top_y || mouse_y >= bottom_y) || (!result)
    ensures inside_rail_peeks: !(mouse_y >= top_y && mouse_y < bottom_y && mouse_x >= 0 && mouse_x < rail_w) || result
    ensures inside_drawer_stays: !(currently_peeking && mouse_y >= top_y && mouse_y < bottom_y && mouse_x >= 0 && mouse_x < rail_w + panel_w) || result
    ensures outside_drawer_closes: !(mouse_x < 0 || mouse_x >= rail_w + panel_w) || (!result)
    ensures canvas_never_triggers: !(!currently_peeking && mouse_x >= rail_w) || (!result)
{
    if mouse_y < top_y || mouse_y >= bottom_y || mouse_x < 0 { return false; }
    if mouse_x < rail_w { return true; }
    if currently_peeking && mouse_x < rail_w + panel_w { return true; }
    return false;
}

fn model_name(idx: i32) -> const u8[:] {
    if idx == 1 { return "KStudio Cloud Pro"; }
    if idx == 2 { return "Claude Sonnet 4.6"; }
    if idx == 3 { return "Gemini 2.5 Pro"; }
    return "KStudio Local";
}

fn model_count() -> i32
    ensures positive: result == 4
{
    return 4;
}

fn next_model_index(idx: i32) -> i32
    requires valid_idx: idx >= 0 && idx < 4
    ensures valid_next: result >= 0 && result < 4
    ensures changes: result != idx
{
    return (idx + 1) % 4;
}

// Rail clicks toggle the current pane. Explicit show commands are idempotent.
fn primary_view_visible(current: i32, requested: i32, visible: bool, toggle: bool) -> bool
    requires current_valid: current >= 0 && current < IDE_NAV_COUNT
    requires request_valid: requested >= 0 && requested < IDE_NAV_COUNT
    ensures collapse_only_active: !result == (visible && toggle && current == requested)
    ensures switch_opens: current == requested || result
{
    return !toggle || !visible || current != requested;
}

// Hover preview must never overwrite the selected pane in workspace storage.
fn displayed_view(selected: i32, preview: i32, pinned: bool, peeking: bool) -> i32
    requires valid_selection: selected >= 0 && selected < IDE_NAV_COUNT
    ensures valid_result: result >= 0 && result < IDE_NAV_COUNT
    ensures stable: (!pinned && peeking && preview >= 0 && preview < IDE_NAV_COUNT) || result == selected
    ensures transient: pinned || !peeking || preview < 0 || preview >= IDE_NAV_COUNT || result == preview
{
    if !pinned && peeking && preview >= 0 && preview < IDE_NAV_COUNT { return preview; }
    return selected;
}

// Navigation is over the visible projection, never raw tree or search indices.
fn list_move(current: i64, delta: i64, count: i64) -> i64
    requires limits: count >= 0 && count <= 1000000 && current >= -1 && current < count && delta >= -1000000 && delta <= 1000000
    ensures empty: (result == -1) == (count == 0)
    ensures valid: count == 0 || (result >= 0 && result < count)
    ensures first: count == 0 || current + delta >= 0 || result == 0
    ensures last: current + delta < count || result == count - 1
    ensures exact: current + delta < 0 || current + delta >= count || result == current + delta
{
    if count == 0 { return -1; }
    let next = current + delta;
    if next < 0 { return 0; }
    if next >= count { return count - 1; }
    return next;
}

fn list_reveal(top: i64, cursor: i64, rows: i64) -> i64
    requires bounds: top >= 0 && top <= 1000000 && cursor >= 0 && cursor < 1000000 && rows >= 1 && rows <= 1000000
    ensures visible: result >= 0 && result <= cursor && cursor - result < rows
    ensures stable: !(top <= cursor && cursor - top < rows) || result == top
    ensures up: cursor >= top || result == cursor
    ensures down: cursor - top < rows || result == cursor - rows + 1
{
    if cursor < top { return cursor; }
    if cursor - top >= rows { return cursor - rows + 1; }
    return top;
}

fn list_selected(row: i64, anchor: i64, cursor: i64) -> bool
    ensures exact: result == (anchor >= 0 && cursor >= 0 && ((anchor <= row && row <= cursor) || (cursor <= row && row <= anchor)))
{
    if anchor < 0 || cursor < 0 { return false; }
    if anchor > cursor { return row >= cursor && row <= anchor; }
    return row >= anchor && row <= cursor;
}
