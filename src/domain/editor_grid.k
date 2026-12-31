// KStudio Domain Layer: Multi-Group EditorGrid Split Layout & Preview/Pinned Tab Rules.
// Pure domain module with zero OS/UI dependencies — formally verified via `k verify --solver builtin`.

namespace editor_grid;

import std;

const MAX_GROUPS:      i64 = 4;
const MAX_GROUP_TABS:  i64 = 32;
const SPLIT_NONE:      i32 = 0;
const SPLIT_HORIZ:     i32 = 1; // Left | Right columns
const SPLIT_VERT:      i32 = 2; // Top / Bottom rows
const SPLIT_GRID_2X2:  i32 = 3; // 4-pane 2x2 grid (TopLeft, TopRight, BotLeft, BotRight)

const MIN_RATIO_PM:    i64 = 180; // 18.0%
const MAX_RATIO_PM:    i64 = 820; // 82.0%
const DEFAULT_RATIO_PM: i64 = 500; // 50.0%

struct EditorGroup {
    id:              i32       = 0,
    active:          bool      = false,
    locked:          bool      = false,
    tab_file_idxs:   i32[32]   = [-1; 32],
    tab_count:       i64       = 0,
    active_tab_pos:  i64       = -1,
    preview_tab_pos: i64       = -1, // italic preview tab replaced on next single-click open
    scroll_line:     i64       = 0,
    scroll_x:        i64       = 0,
}

fn clamp_split_ratio(pm: i64) -> i64
    ensures bounded: result >= MIN_RATIO_PM && result <= MAX_RATIO_PM
{
    if pm < MIN_RATIO_PM { return MIN_RATIO_PM; }
    if pm > MAX_RATIO_PM { return MAX_RATIO_PM; }
    return pm;
}

fn clamp_group_count(n: i64) -> i64
    ensures valid: result >= 1 && result <= MAX_GROUPS
{
    if n < 1 { return 1; }
    if n > MAX_GROUPS { return MAX_GROUPS; }
    return n;
}

fn clamp_active_group(idx: i64, group_count: i64) -> i64
    requires valid_cnt: group_count >= 1 && group_count <= MAX_GROUPS
    ensures in_bounds: result >= 0 && result < group_count
{
    if idx < 0 { return 0; }
    if idx >= group_count { return group_count - 1; }
    return idx;
}

fn next_focus_group(cur: i64, delta: i64, group_count: i64) -> i64
    requires valid_cnt: group_count >= 1 && group_count <= MAX_GROUPS
    requires valid_cur: cur >= 0 && cur < group_count
    requires small_delta: delta >= -1 && delta <= 1
    ensures in_bounds: result >= 0 && result < group_count
{
    if group_count == 1 || delta == 0 { return cur; }
    if delta > 0 {
        if cur + 1 >= group_count { return 0; }
        return cur + 1;
    }
    if cur == 0 { return group_count - 1; }
    return cur - 1;
}

// Compute exact primary pane pixel size from total extent and ratio permille while respecting min_pane.
fn compute_split_first_px(total_px: i64, ratio_pm: i64, min_pane: i64) -> i64
    requires valid_total: total_px >= 0 && total_px <= 16384
    requires valid_ratio: ratio_pm >= MIN_RATIO_PM && ratio_pm <= MAX_RATIO_PM
    requires valid_min: min_pane >= 0 && min_pane <= 400
    ensures non_neg: result >= 0
    ensures fits_total: result <= total_px
{
    if total_px <= min_pane * 2 {
        return total_px / 2;
    }
    var w = (total_px * ratio_pm) / 1000;
    if w < min_pane { w = min_pane; }
    if w > total_px - min_pane { w = total_px - min_pane; }
    return w;
}

// Determine which tab position should be replaced when opening a file in preview mode.
// Returns `preview_pos` if valid and unpinned/clean; otherwise returns -1 (append new tab).
fn preview_slot_to_replace(preview_pos: i64, tab_count: i64, is_preview_pinned: bool, is_preview_dirty: bool) -> i64
    requires valid_cnt: tab_count >= 0 && tab_count <= MAX_GROUP_TABS
    ensures valid_res: result == -1 || (result >= 0 && result < tab_count)
    ensures never_replaces_pinned: !is_preview_pinned || result == -1
    ensures never_replaces_dirty: !is_preview_dirty || result == -1
{
    if is_preview_pinned || is_preview_dirty { return -1; }
    if preview_pos < 0 || preview_pos >= tab_count { return -1; }
    return preview_pos;
}

// Normalize grid layout mode based on active group count (1 -> NONE, 2 -> HORIZ/VERT, 3..4 -> GRID_2X2).
fn layout_for_group_count(requested: i32, group_count: i64) -> i32
    requires valid_cnt: group_count >= 1 && group_count <= MAX_GROUPS
    ensures valid_mode: result >= SPLIT_NONE && result <= SPLIT_GRID_2X2
    ensures single_is_none: !(group_count == 1) || result == SPLIT_NONE
{
    if group_count <= 1 { return SPLIT_NONE; }
    if group_count >= 3 { return SPLIT_GRID_2X2; }
    if requested == SPLIT_VERT { return SPLIT_VERT; }
    return SPLIT_HORIZ;
}

// The last slot belongs to its existing document. A full group may reuse
// a clean preview via preview_slot_to_replace, never evict a regular tab.
fn append_tab_position(count: i64) -> i64
    ensures available: !(count >= 0 && count < MAX_GROUP_TABS) || result == count
    ensures full_rejected: !(count >= MAX_GROUP_TABS) || result == -1
    ensures valid: result == -1 || (result >= 0 && result < MAX_GROUP_TABS)
{
    if count < 0 || count >= MAX_GROUP_TABS { return -1; }
    return count;
}

fn active_after_close(active: i64, removed: i64, count: i64) -> i64
    requires valid_count: 1 <= count && count <= MAX_GROUP_TABS
    requires valid_removed: 0 <= removed && removed < count
    requires valid_active: 0 <= active && active < count
    ensures last_closed: count != 1 || result == -1
    ensures in_bounds: count <= 1 || (result >= 0 && result < count - 1)
    ensures moved_left: active <= removed || result == active - 1
    ensures preserved: active >= removed || result == active
{
    if count == 1 { return -1; }
    if active > removed || active == count - 1 { return active - 1; }
    return active;
}

// Group helper operations (pure array manipulation, zero OS dependencies)
fn group_find_file(g: const EditorGroup&, file_idx: i32) -> i64 {
    for i in g.tab_count {
        if g.tab_file_idxs[i] == file_idx { return i; }
    }
    return -1;
}

fn group_open_file(g: EditorGroup&, file_idx: i32, as_preview: bool, prev_pinned: bool, prev_dirty: bool) -> i64 {
    if file_idx < 0 { return -1; }
    let existing = group_find_file(g, file_idx);
    if existing >= 0 {
        g.active_tab_pos = existing;
        if !as_preview && g.preview_tab_pos == existing {
            g.preview_tab_pos = -1;
        }
        return existing;
    }
    if as_preview {
        let rep = preview_slot_to_replace(g.preview_tab_pos, g.tab_count, prev_pinned, prev_dirty);
        if rep >= 0 {
            g.tab_file_idxs[rep] = file_idx;
            g.active_tab_pos = rep;
            g.preview_tab_pos = rep;
            return rep;
        }
    }
    let pos = append_tab_position(g.tab_count);
    if pos < 0 { return -1; }
    g.tab_file_idxs[pos] = file_idx;
    g.tab_count += 1;
    g.active_tab_pos = pos;
    if as_preview { g.preview_tab_pos = pos; }
    return pos;
}

fn group_close_tab_pos(g: EditorGroup&, pos: i64) {
    if pos < 0 || pos >= g.tab_count { return; }
    g.active_tab_pos = active_after_close(g.active_tab_pos, pos, g.tab_count);
    var i = pos;
    while i + 1 < g.tab_count {
        g.tab_file_idxs[i] = g.tab_file_idxs[i + 1];
        i += 1;
    }
    g.tab_file_idxs[g.tab_count - 1] = -1;
    g.tab_count -= 1;
    if g.preview_tab_pos == pos { g.preview_tab_pos = -1; }
    else if g.preview_tab_pos > pos { g.preview_tab_pos -= 1; }
}

// Closing a workspace document shifts every later global file index, even in
// groups that do not currently display the closed document.
fn forget_file(g: EditorGroup&, removed: i64) {
    if removed < 0 || removed > 2147483647 { return; }
    let pos = group_find_file(g, removed as! i32);
    if pos >= 0 { group_close_tab_pos(g, pos); }
    for i in g.tab_count {
        if g.tab_file_idxs[i] > removed { g.tab_file_idxs[i] -= 1; }
    }
}
