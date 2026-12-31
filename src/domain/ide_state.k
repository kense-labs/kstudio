// KStudio Domain Layer: IDE State Invariants, Settings Clamping, Outline & Language Metadata.
// Pure domain logic — zero I/O, formally verified with `k verify --solver builtin --stats`.

namespace ide_state;

import std;

// Bottom Panel tabs aligned with kstudio-rust (`workbench.rs:1136-1143`)
const BOTTOM_TAB_PROBLEMS:      i32 = 0;
const BOTTOM_TAB_OUTPUT:        i32 = 1;
const BOTTOM_TAB_DEBUG_CONSOLE: i32 = 2;
const BOTTOM_TAB_TERMINAL:      i32 = 3;

// Output panel channels
const OUT_CH_K_TOOL:  i32 = 0;
const OUT_CH_GIT:     i32 = 1;
const OUT_CH_UPDATER: i32 = 2;
const OUT_CH_LSP:     i32 = 3;
const OUT_CH_DAP:     i32 = 4;

// Layout density modes (Comfortable = Floating r=8px cards + 4px gutter; Compact = 1px hairline seams)
const DENSITY_COMFORTABLE: i32 = 0;
const DENSITY_COMPACT:     i32 = 1;

// Unified floating context menu kinds
const CTX_NONE:         i32 = 0;
const CTX_EXPLORER:     i32 = 1;
const CTX_TAB:          i32 = 2;
const CTX_ACTIVITY_BAR: i32 = 3;
const CTX_TITLE_BAR:    i32 = 4;
const CTX_SCM_FILE:     i32 = 5;
const CTX_TERM_TAB:     i32 = 6;
const CTX_STATUS_BAR:   i32 = 7;
const CTX_EDITOR_MORE:  i32 = 8;
const CTX_RUN_SPLIT:    i32 = 9;
const CTX_SCM_SPLIT:     i32 = 10;
const CTX_TERM_PROFILE:  i32 = 11;
const CTX_SETTING_GEAR:  i32 = 12;
const CTX_EXPLORER_MORE: i32 = 13;
const CTX_SCM_MORE:      i32 = 14;
const CTX_EXT_MORE:      i32 = 15;
const CTX_TERM_BODY:     i32 = 16;
const CTX_EXT_FILTER:    i32 = 17;
const CTX_EXT_ITEM:      i32 = 18;

// Modal confirmation / prompt dialog kinds (aligned with kstudio-rust dialog_view.rs)
const DIALOG_NONE:           i32 = 0;
const DIALOG_CLOSE_DIRTY:    i32 = 1;
const DIALOG_DELETE_FILE:    i32 = 2;
const DIALOG_DISCARD_GIT:    i32 = 3;
const DIALOG_RESET_SETTINGS: i32 = 4;
const DIALOG_REPLACE_ALL:    i32 = 5;
const DIALOG_WORKSPACE_TRUST: i32 = 6;
const DIALOG_DISCARD_HUNK:    i32 = 7;
const DIALOG_EXTENSION_INTERACTION: i32 = 8;
const DIALOG_SHORTCUT_EXPORT: i32 = 9;
const DIALOG_LOCAL_HISTORY: i32 = 10;

// Unified top-anchored 632px QuickPick modes (aligned with Rust 08/09/13)
const QP_FILES:            i32 = 0;
const QP_CUSTOMIZE_LAYOUT: i32 = 1;
const QP_ENCODING:         i32 = 2;
const QP_INDENT:           i32 = 3;
const QP_EOL:              i32 = 4;
const QP_LANGUAGE:         i32 = 5;
const QP_BRANCH:           i32 = 6;
const QP_LOG_LEVEL:        i32 = 7;
const QP_LOG_SOURCE:       i32 = 8;
const QP_PROFILES:         i32 = 9;
const QP_PROFILE_CREATE:   i32 = 10;
const QP_PROFILE_RENAME:   i32 = 11;
const QP_PROFILE_SWITCH:   i32 = 12;
const QP_OPEN_PATH:        i32 = 13;
const QP_SAVE_PATH:        i32 = 14;

// Bottom Panel horizontal alignment modes
const PANEL_ALIGN_CENTER: i32 = 0;
const PANEL_ALIGN_LEFT:   i32 = 1;
const PANEL_ALIGN_RIGHT:  i32 = 2;
const PANEL_ALIGN_JUSTIFY: i32 = 3;

struct FindMatch {
    line:      i64 = 0,
    col_start: i64 = 0,
    col_end:   i64 = 0,
}

// Status bar contextual theme states
const SB_NORMAL:    i32 = 0;
const SB_NO_FOLDER: i32 = 1;
const SB_DEBUGGING: i32 = 2;

// File encodings
const ENC_UTF8:    i32 = 0;
const ENC_UTF16:   i32 = 1;
const ENC_GB18030: i32 = 2;
const ENC_LATIN1:  i32 = 3;

// Notification toast stack capacity & severity
const MAX_TOAST_STACK: i64 = 3;
const NOTIF_INFO:      i32 = 0;
const NOTIF_SUCCESS:   i32 = 1;
const NOTIF_WARN:      i32 = 2;
const NOTIF_ERROR:     i32 = 3;

struct NotifToast {
    id:            i64      = 0,
    severity:      i32      = NOTIF_INFO,
    message:       u8[..160] = "",
    action_label:  u8[..32]  = "",
    action_kind:   i32      = 0, // 0=none, 1=open_output, 2=open_problems, 3=open_settings
    created_ms:    i64      = 0,
    until_ms:      i64      = 0,
    spawn_ptr_gen: i64      = 0,
}

const OUTLINE_SORT_POSITION: i32 = 0;
const OUTLINE_SORT_NAME:     i32 = 1;
const OUTLINE_SORT_KIND:     i32 = 2;

fn clamp_outline_sort(mode: i32) -> i32
    ensures sort_range: result >= OUTLINE_SORT_POSITION && result <= OUTLINE_SORT_KIND
    ensures sort_exact: (mode < 0 && result == 0) || (mode > 2 && result == 2) || (mode >= 0 && mode <= 2 && result == mode)
{
    if mode < OUTLINE_SORT_POSITION { return OUTLINE_SORT_POSITION; }
    if mode > OUTLINE_SORT_KIND { return OUTLINE_SORT_KIND; }
    return mode;
}

struct EditorViewState {
    path: u8[..256] = "",
    cursor_line: i64 = 0,
    cursor_col: i64 = 0,
    scroll_line: i64 = 0,
    fold_count: i64 = 0,
    folded_starts: i64[64] = [0; 64],
}

fn clamp_fold_count(n: i64) -> i64
    ensures fold_bounds: result >= 0 && result <= 64
    ensures fold_exact: (n < 0 && result == 0) || (n > 64 && result == 64) || (n >= 0 && n <= 64 && result == n)
{
    if n < 0 { return 0; }
    if n > 64 { return 64; }
    return n;
}

struct WatchExpr {
    expr:  u8[..96] = "",
    value: u8[..96] = "",
}

// Editor line number display modes
const LN_OFF:      i32 = 0;
const LN_ON:       i32 = 1;
const LN_RELATIVE: i32 = 2;

// Settings Editor display modes (matches `workbench.editor.useModal: "some"`)
const SETTINGS_CLOSED: i32 = 0;
const SETTINGS_MODAL:  i32 = 1;
const SETTINGS_TAB:    i32 = 2;

// Settings TOC categories
const SETTINGS_SEC_COMMON:    i32 = 0;
const SETTINGS_SEC_EDITOR:    i32 = 1;
const SETTINGS_SEC_WORKBENCH: i32 = 2;
const SETTINGS_SEC_TERMINAL:  i32 = 3;
const SETTINGS_SEC_TOOLCHAIN:   i32 = 4;
const SETTINGS_SEC_APP:         i32 = 5;
const SETTINGS_SEC_KEYBINDINGS: i32 = 6;

// Language IDs for multi-token lexer and status bar (mirrors syntax_lexer::LANG_*)
const LANG_PLAIN:      i32 = 0;
const LANG_K:          i32 = 1;
const LANG_RUST:       i32 = 2;
const LANG_TS:         i32 = 3;
const LANG_PYTHON:     i32 = 4;
const LANG_JSON:       i32 = 5;
const LANG_MARKDOWN:   i32 = 6;
const LANG_SHELL:      i32 = 7;
const LANG_GO:         i32 = 8;
const LANG_C:          i32 = 9;
const LANG_JAVA:       i32 = 10;
const LANG_HTML:       i32 = 11;
const LANG_CSS:        i32 = 12;
const LANG_SQL:        i32 = 13;
const LANG_YAML:       i32 = 14;
const LANG_TOML:       i32 = 15;
const LANG_DOCKERFILE: i32 = 16;
const LANG_DIFF:       i32 = 17;
const LANG_CLOJURE:    i32 = 18;
const LANG_COFFEESCRIPT: i32 = 19;
const LANG_DOTENV:      i32 = 20;
const LANG_CSHARP:      i32 = 21;
const LANG_FSHARP:      i32 = 22;
const LANG_LUA:         i32 = 23;
const LANG_RUBY:        i32 = 24;
const LANG_DART:        i32 = 25;
const LANG_PHP:         i32 = 26;
const LANG_PERL:        i32 = 27;
const LANG_VB:          i32 = 28;
const LANG_INI:         i32 = 29;
const LANG_GROOVY:      i32 = 30;
const LANG_OBJC:        i32 = 31;
const LANG_HLSL:        i32 = 32;
const LANG_POWERSHELL:  i32 = 33;
const LANG_R:           i32 = 34;
const LANG_JULIA:       i32 = 35;
const LANG_LOG:         i32 = 36;
const LANG_LATEX:       i32 = 37;
const LANG_IPYNB:       i32 = 38;
const LANG_HANDLEBARS:  i32 = 39;

fn line_comment_prefix(lang: i32) -> const u8[:] {
    if lang == LANG_PYTHON || lang == LANG_SHELL || lang == LANG_YAML || lang == LANG_TOML ||
       lang == LANG_DOCKERFILE || lang == LANG_COFFEESCRIPT || lang == LANG_DOTENV ||
       lang == LANG_RUBY || lang == LANG_PERL || lang == LANG_POWERSHELL ||
       lang == LANG_R || lang == LANG_JULIA {
        return "#";
    }
    if lang == LANG_SQL || lang == LANG_LUA { return "--"; }
    if lang == LANG_CLOJURE || lang == LANG_INI { return ";"; }
    if lang == LANG_LATEX { return "%"; }
    if lang == LANG_VB { return "'"; }
    if lang == LANG_HTML || lang == LANG_CSS || lang == LANG_MARKDOWN || lang == LANG_HANDLEBARS { return ""; }
    return "//";
}

fn block_comment_open(lang: i32) -> const u8[:] {
    if lang == LANG_HTML || lang == LANG_MARKDOWN || lang == LANG_HANDLEBARS { return "<!--"; }
    if lang == LANG_FSHARP { return "(*"; }
    if lang == LANG_LUA { return "--[["; }
    if lang == LANG_PYTHON { return "\"\"\""; }
    if lang == LANG_POWERSHELL { return "<#"; }
    return "/*";
}

fn block_comment_close(lang: i32) -> const u8[:] {
    if lang == LANG_HTML || lang == LANG_MARKDOWN || lang == LANG_HANDLEBARS { return "-->"; }
    if lang == LANG_FSHARP { return "*)"; }
    if lang == LANG_LUA { return "]]"; }
    if lang == LANG_PYTHON { return "\"\"\""; }
    if lang == LANG_POWERSHELL { return "#>"; }
    return "*/";
}
const LANG_SWIFT:       i32 = 40;
const LANG_SHADERLAB:   i32 = 41;
const LANG_PUG:         i32 = 42;
const LANG_RST:         i32 = 43;

// Git file status kinds
const GIT_UNTRACKED: i32 = 0;
const GIT_MODIFIED:  i32 = 1;
const GIT_ADDED:     i32 = 2;
const GIT_DELETED:   i32 = 3;
const GIT_RENAMED:   i32 = 4;
const GIT_CONFLICT:  i32 = 5;

// Unified diff line kinds
const DIFF_CTX:  i32 = 0;
const DIFF_ADD:  i32 = 1;
const DIFF_DEL:  i32 = 2;
const DIFF_HUNK: i32 = 3;

// Outline symbol kinds
const SYM_FN:      i32 = 0;
const SYM_STRUCT:  i32 = 1;
const SYM_ENUM:    i32 = 2;
const SYM_CONST:   i32 = 3;
const SYM_HEADING: i32 = 4;

struct OutlineSymbol {
    name: u8[..96] = "",
    line: i64      = 0,
    kind: i32      = SYM_FN,
}

struct GitFileChange {
    rel_path: u8[..256] = "",
    staged:   bool      = false,
    status:   i32       = GIT_MODIFIED,
}

struct GitCommitItem {
    hash:    u8[..16]  = "",
    when:    u8[..32]  = "",
    subject: u8[..128] = "",
}

struct DiffLine {
    kind:     i32       = DIFF_CTX,
    old_line: i64       = 0,
    new_line: i64       = 0,
    text:     u8[..240] = "",
    source_digest: u8[32] = [0; 32],
    patch_ready: bool = false,
    context_expanded: bool = false,
    context_start: i64 = 0,
    context_end: i64 = 0,
}

struct BreakpointItem {
    rel_path:      u8[..256] = "",
    line:          i64       = 1,
    enabled:       bool      = true,
    condition:     u8[..128] = "",
    status:        i32       = 0, // 0=pending, 1=verified, 2=unverified
    verified_line: i64       = 1,
}

struct RunHistoryItem {
    label:      u8[..64] = "",
    exit_code:  i32      = 0,
    elapsed_ms: i64      = 0,
    ok:         bool     = true,
}

// Completion item kinds
const COMP_KEYWORD: i32 = 0;
const COMP_FN:      i32 = 1;
const COMP_STRUCT:  i32 = 2;
const COMP_CONST:   i32 = 3;
const COMP_LOCAL:   i32 = 4;

struct CompletionItem {
    label:       u8[..96]  = "",
    detail:      u8[..64]  = "",
    insert_text: u8[..128] = "",
    kind:        i32       = COMP_LOCAL,
    score:       i32       = 0,
}

struct WorkspaceSymbol {
    name:     u8[..96]  = "",
    rel_path: u8[..256] = "",
    line:     i64       = 0,
    kind:     i32       = SYM_FN,
}

struct InlineDiffSpan {
    old_start: i64 = 0,
    old_end:   i64 = 0,
    new_start: i64 = 0,
    new_end:   i64 = 0,
}

struct HunkRange {
    start_idx: i64 = 0,
    end_idx:   i64 = 0,
    old_start: i64 = 0,
    new_start: i64 = 0,
}

// --- Formally verified domain invariants ---

fn is_valid_bottom_tab(tab: i32) -> bool
    ensures exact: result == (tab >= BOTTOM_TAB_PROBLEMS && tab <= BOTTOM_TAB_TERMINAL)
{
    return tab >= BOTTOM_TAB_PROBLEMS && tab <= BOTTOM_TAB_TERMINAL;
}

const THEME_LIGHT: i32 = 0;
const THEME_DARK: i32 = 1;
const THEME_SYSTEM: i32 = 2;

fn resolve_dark(mode: i32, system_dark: bool) -> bool
    ensures follow_system: mode != THEME_SYSTEM || result == system_dark
    ensures fixed_light: mode != THEME_LIGHT || !result
    ensures fixed_dark: mode != THEME_DARK || result
{
    if mode == THEME_LIGHT { return false; }
    if mode == THEME_DARK { return true; }
    return system_dark;
}

const MIN_UI_SCALE: i64 = 80;
const MAX_UI_SCALE: i64 = 150;

fn clamp_ui_scale(percent: i64) -> i64
    ensures scale_bounds: result >= MIN_UI_SCALE && result <= MAX_UI_SCALE
    ensures preserve_scale: percent < MIN_UI_SCALE || percent > MAX_UI_SCALE || result == percent
    ensures scale_floor: percent >= MIN_UI_SCALE || result == MIN_UI_SCALE
    ensures scale_ceiling: percent <= MAX_UI_SCALE || result == MAX_UI_SCALE
{
    if percent < MIN_UI_SCALE { return MIN_UI_SCALE; }
    if percent > MAX_UI_SCALE { return MAX_UI_SCALE; }
    return percent;
}

fn scale_step(percent: i64, direction: i32) -> i64
    requires scale_range: percent >= MIN_UI_SCALE && percent <= MAX_UI_SCALE
    ensures bounded_step: result >= MIN_UI_SCALE && result <= MAX_UI_SCALE
    ensures reset_scale: direction != 0 || result == 100
    ensures increase: direction <= 0 || (result >= percent && result - percent <= 10)
    ensures decrease: direction >= 0 || (result <= percent && percent - result <= 10)
    ensures zoom_in: direction <= 0 || percent > MAX_UI_SCALE - 10 || result == percent + 10
    ensures zoom_out: direction >= 0 || percent < MIN_UI_SCALE + 10 || result == percent - 10
{
    if direction > 0 {
        if percent > MAX_UI_SCALE - 10 { return MAX_UI_SCALE; }
        return percent + 10;
    }
    if direction < 0 {
        if percent < MIN_UI_SCALE + 10 { return MIN_UI_SCALE; }
        return percent - 10;
    }
    return 100;
}

fn clamp_editor_font_size(px: i64) -> i64
    requires finite: px >= -1000 && px <= 1000
    ensures bounded: result >= 11 && result <= 22
{
    if px < 11 { return 11; }
    if px > 22 { return 22; }
    return px;
}

fn history_target(pos: i64, count: i64, forward: bool) -> i64
    requires size: count >= 0
    ensures bounded: result == -1 || (result >= 0 && result < count)
    ensures invalid: (pos >= 0 && pos < count) || result == -1
    ensures back: forward || pos <= 0 || pos >= count || result == pos - 1
    ensures next: !forward || pos < 0 || pos >= count - 1 || result == pos + 1
    ensures start: forward || pos != 0 || result == -1
    ensures last: !forward || pos != count - 1 || result == -1
{
    if pos < 0 || pos >= count { return -1; }
    if forward { return if pos < count - 1 { pos + 1 } else { -1 }; }
    return if pos > 0 { pos - 1 } else { -1 };
}

fn commit_diff_ready(ok: bool, lines: i64) -> bool
    ensures publish: result == (ok && lines > 0)
{
    return ok && lines > 0;
}

fn next_output_channel(channel: i32) -> i32
    ensures supported: result >= OUT_CH_K_TOOL && result <= OUT_CH_UPDATER
    ensures tool_to_git: channel != OUT_CH_K_TOOL || result == OUT_CH_GIT
    ensures git_to_update: channel != OUT_CH_GIT || result == OUT_CH_UPDATER
    ensures wrap: channel == OUT_CH_K_TOOL || channel == OUT_CH_GIT || result == OUT_CH_K_TOOL
{
    if channel == OUT_CH_K_TOOL { return OUT_CH_GIT; }
    if channel == OUT_CH_GIT { return OUT_CH_UPDATER; }
    return OUT_CH_K_TOOL;
}

// The output panel freezes at the length captured when scroll lock is enabled.
// Invalid or stale lengths fail open to the current output size.
fn output_lock_end(enabled: bool, locked_len: i64, raw_len: i64) -> i64
    requires valid_lengths: locked_len >= 0 && raw_len >= 0
    ensures bounded: result >= 0 && result <= raw_len
    ensures frozen: !(enabled && locked_len > 0 && locked_len < raw_len) || result == locked_len
    ensures live: !( !enabled || locked_len <= 0 || locked_len >= raw_len ) || result == raw_len
{
    if raw_len <= 0 { return 0; }
    if enabled && locked_len > 0 && locked_len < raw_len { return locked_len; }
    return raw_len;
}

fn clamp_tab_size(n: i64) -> i64
    requires finite: n >= -100 && n <= 100
    ensures valid_tab: result == 2 || result == 4 || result == 8
{
    if n <= 2 { return 2; }
    if n >= 6 { return 8; }
    return 4;
}

fn clamp_line_number_mode(mode: i32) -> i32
    ensures bounded: result >= LN_OFF && result <= LN_RELATIVE
{
    if mode <= LN_OFF { return LN_OFF; }
    if mode >= LN_RELATIVE { return LN_RELATIVE; }
    return LN_ON;
}

fn clamp_term_scroll(scroll_top: i64, total_lines: i64, visible_rows: i64) -> i64
    requires valid: total_lines >= 0 && total_lines <= 100000 && visible_rows >= 1 && visible_rows <= 500 && scroll_top >= -100000 && scroll_top <= 200000
    ensures non_neg: result >= 0
    ensures fits_tail: !(total_lines <= visible_rows) || result == 0
    ensures max_tail: !(total_lines > visible_rows) || result <= total_lines - visible_rows
{
    if total_lines <= visible_rows { return 0; }
    let max_top = total_lines - visible_rows;
    if scroll_top <= 0 { return 0; }
    if scroll_top >= max_top { return max_top; }
    return scroll_top;
}

fn wrap_match_index(cur: i64, delta: i64, total: i64) -> i64
    requires valid: total >= 0 && total <= 100000 && cur >= -1 && cur <= total && (delta == -1 || delta == 0 || delta == 1)
    ensures empty_neg1: !(total == 0) || result == -1
    ensures in_range: !(total > 0) || (result >= 0 && result < total)
{
    if total == 0 { return -1; }
    if cur < 0 || cur >= total { return 0; }
    let next = cur + delta;
    if next < 0 { return total - 1; }
    if next >= total { return 0; }
    return next;
}

fn clamp_term_cols(cols: i64) -> i64
    requires finite: cols >= -1000 && cols <= 10000
    ensures bounded: result >= 20 && result <= 320
{
    if cols < 20 { return 20; }
    if cols > 320 { return 320; }
    return cols;
}

fn clamp_term_rows(rows: i64) -> i64
    requires finite: rows >= -1000 && rows <= 10000
    ensures bounded: result >= 4 && result <= 120
{
    if rows < 4 { return 4; }
    if rows > 120 { return 120; }
    return rows;
}

fn clamp_completion_idx(idx: i64, total: i64) -> i64
    requires valid: total >= 0 && total <= 10000 && idx >= -100 && idx <= 10000
    ensures empty_zero: !(total == 0) || result == 0
    ensures in_bounds: !(total > 0) || (result >= 0 && result < total)
{
    if total == 0 { return 0; }
    if idx < 0 { return total - 1; }
    if idx >= total { return 0; }
    return idx;
}

fn clamp_sticky_depth(depth: i64) -> i64
    requires finite: depth >= -10 && depth <= 100
    ensures bounded: result >= 0 && result <= 3
{
    if depth <= 0 { return 0; }
    if depth >= 3 { return 3; }
    return depth;
}

fn is_large_file_metrics(byte_len: i64, line_count: i64) -> bool
    requires finite: byte_len >= 0 && byte_len <= 1000000000 && line_count >= 0 && line_count <= 1000000
    ensures byte_triggers: !(byte_len > 20971520) || result
    ensures line_triggers: !(line_count > 50000) || result
    ensures small_false: !(byte_len <= 20971520 && line_count <= 50000) || !result
{
    return byte_len > 20971520 || line_count > 50000;
}

fn next_active_tab_after_close(closed_idx: i64, remaining_count: i64) -> i64
    requires valid: remaining_count >= 0 && remaining_count <= 1000 && closed_idx >= 0 && closed_idx <= remaining_count
    ensures empty_neg1: !(remaining_count == 0) || result == -1
    ensures in_bounds: !(remaining_count > 0) || (result >= 0 && result < remaining_count)
    ensures clamps_tail: !(remaining_count > 0 && closed_idx >= remaining_count) || result == remaining_count - 1
{
    if remaining_count == 0 { return -1; }
    if closed_idx >= remaining_count { return remaining_count - 1; }
    return closed_idx;
}

fn clamp_term_scroll_offset(cur_off: i64, delta: i64, max_off: i64) -> i64
    requires valid: max_off >= 0 && max_off <= 10000 && cur_off >= 0 && cur_off <= max_off && delta >= -1000 && delta <= 1000
    ensures bounded: result >= 0 && result <= max_off
    ensures zero_when_empty: !(max_off == 0) || result == 0
{
    let nxt = cur_off + delta;
    if nxt < 0 { return 0; }
    if nxt > max_off { return max_off; }
    return nxt;
}

fn accepts_language_mode(language: i32, automatic: bool) -> bool
    ensures auto_mode: !automatic || result == (language == -1)
    ensures manual_mode: automatic || result == (language >= LANG_PLAIN && language <= LANG_RST)
{
    if automatic { return language == -1; }
    return language >= LANG_PLAIN && language <= LANG_RST;
}

fn clamp_tab_ctx_idx(idx: i64, open_count: i64) -> i64
    requires valid: open_count >= 0 && open_count <= 1000 && idx >= -100 && idx <= 1000
    ensures none_when_empty: !(open_count == 0) || result == -1
    ensures valid_or_none: result == -1 || (result >= 0 && result < open_count)
{
    if open_count == 0 || idx < 0 || idx >= open_count { return -1; }
    return idx;
}

fn clamp_intraline_end(start: i64, end: i64, total_len: i64) -> i64
    requires valid: total_len >= 0 && total_len <= 100000 && start >= 0 && start <= total_len && end >= -100 && end <= 100000
    ensures ordered: result >= start && result <= total_len
{
    if end < start { return start; }
    if end > total_len { return total_len; }
    return end;
}

fn is_word_byte(b: u8) -> bool
    ensures exact: result == ((b >= 65 && b <= 90) || (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b == 95)
{
    return (b >= 'A' && b <= 'Z') || (b >= 'a' && b <= 'z') || (b >= '0' && b <= '9') || b == '_';
}

// --- Formally verified Modern UI shell, context menu, encoding & toast contracts ---

fn clamp_density(d: i32) -> i32
    ensures valid: result == DENSITY_COMFORTABLE || result == DENSITY_COMPACT
{
    if d == DENSITY_COMPACT { return DENSITY_COMPACT; }
    return DENSITY_COMFORTABLE;
}

// The problems item reserves 14.5 logical pixels for a padded single
// digit. Each additional decimal digit needs another 8 logical pixels.
fn problem_count_width_half_px(label_bytes: i64) -> i64
    requires padded: label_bytes >= 3 && label_bytes <= 21
    ensures single: label_bytes != 3 || result == 29
    ensures advance: result == 29 + 16 * (label_bytes - 3)
    ensures bounds: result >= 29 && result <= 317
{
    return 29 + 16 * (label_bytes - 3);
}

// Rust command center: 38% of the logical viewport plus a 1px border
// on each side. Round once before centering, including odd window widths.
fn command_center_width_px(viewport_width_px: i32) -> i32
    requires viewport: viewport_width_px >= 0 && viewport_width_px <= 65535
    ensures bounded: result >= 2 && result <= 24905
    ensures nearest: (result - 2) * 100 <= viewport_width_px * 38 + 50 && (result - 2) * 100 > viewport_width_px * 38 - 50
{
    return (viewport_width_px * 38 + 50) / 100 + 2;
}

fn workbench_inset_px(compact: bool) -> i32
    ensures flush: !compact || result == 0
    ensures floating: compact || result == 4
{
    if compact { return 0; }
    return 4;
}

fn activity_selected(sidebar_open: bool, selected_view: i32, view: i32) -> bool
    ensures selection: result == (sidebar_open && selected_view == view)
{
    return sidebar_open && selected_view == view;
}

// Empty workbenches have no test provider. Keep an explicitly opened
// Testing view reachable even before a folder has been selected.
fn testing_activity_visible(folder: bool, discovered: bool, selected: bool) -> bool
    ensures reachable: !(selected || discovered || folder) || result
    ensures empty: selected || discovered || folder || !result
{
    return folder || discovered || selected;
}

// A description adds one 24px line to the walkthrough action.
fn walkthrough_tile_height_px(has_description: bool) -> i32
    ensures compact: has_description || result == 38
    ensures expanded: !has_description || result == 62
{
    return if has_description { 62 } else { 38 };
}

// Match the Getting Started breakpoints in the Rust editor content area.
fn welcome_stacked(width_px: i32) -> bool
    ensures narrow: result == (width_px <= 400)
{
    return width_px <= 400;
}

fn welcome_heading_visible(width_px: i32, height_px: i32) -> bool
    ensures roomy: result == (width_px > 400 && height_px > 600)
{
    return width_px > 400 && height_px > 600;
}

// Screenshot mode must present the Rust-compatible welcome workbench even
// when a persisted profile previously closed its welcome tab.
fn capture_welcome_visibility(capture_enabled: bool, previous_visible: bool) -> bool
    requires state: capture_enabled == true || capture_enabled == false
    ensures capture: !capture_enabled || result
    ensures preserve: capture_enabled || result == previous_visible
{
    if capture_enabled { return true; }
    return previous_visible;
}

fn capture_welcome_startup_visibility(capture_enabled: bool, previous_visible: bool) -> bool
    requires state: capture_enabled == true || capture_enabled == false
    ensures capture: !capture_enabled || result
    ensures preserve: capture_enabled || result == previous_visible
{
    if capture_enabled { return true; }
    return previous_visible;
}

fn clamp_ctx_kind(k: i32) -> i32
    ensures valid: result >= CTX_NONE && result <= CTX_TERM_BODY
{
    if k < CTX_NONE || k > CTX_TERM_BODY { return CTX_NONE; }
    return k;
}

fn clamp_status_theme(folder_open: bool, debugging: bool) -> i32
    ensures valid: result >= SB_NORMAL && result <= SB_DEBUGGING
    ensures debug_priority: !debugging || result == SB_DEBUGGING
    ensures no_folder_when_idle: !(!debugging && !folder_open) || result == SB_NO_FOLDER
    ensures normal_when_open: !(!debugging && folder_open) || result == SB_NORMAL
{
    if debugging { return SB_DEBUGGING; }
    if !folder_open { return SB_NO_FOLDER; }
    return SB_NORMAL;
}

fn clamp_encoding_id(enc: i32) -> i32
    ensures valid: result >= ENC_UTF8 && result <= ENC_LATIN1
{
    if enc < ENC_UTF8 || enc > ENC_LATIN1 { return ENC_UTF8; }
    return enc;
}

fn encoding_label(enc: i32) -> const u8[:] {
    let e = clamp_encoding_id(enc);
    if e == ENC_UTF16 { return "UTF-16 LE"; }
    if e == ENC_GB18030 { return "GB18030"; }
    if e == ENC_LATIN1 { return "ISO 8859-1"; }
    return "UTF-8";
}

fn notification_visible(quiet: bool, severity: i32) -> bool
    ensures error_visible: severity < NOTIF_ERROR || result
    ensures muted: !quiet || severity >= NOTIF_ERROR || !result
    ensures normal: quiet || result
{
    return !quiet || severity >= NOTIF_ERROR;
}

fn drop_path_fits(size: i64, directory: bool) -> bool
    ensures full_path: !result || (size > 0 && size <= 512)
    ensures folder: !result || !directory || size <= 256
    ensures accept: !(size > 0 && size <= 512 && (!directory || size <= 256)) || result
{
    return size > 0 && size <= 512 && (!directory || size <= 256);
}

fn clamp_toast_count(n: i64) -> i64
    requires valid: n >= 0 && n <= 1000
    ensures bounded: result >= 0 && result <= MAX_TOAST_STACK
    ensures exact_when_small: !(n <= MAX_TOAST_STACK) || result == n
{
    if n > MAX_TOAST_STACK { return MAX_TOAST_STACK; }
    return n;
}

fn clamp_flyout_coord(anchor: i64, pop_size: i64, view_size: i64, margin: i64) -> i64
    requires valid: view_size >= 64 && view_size <= 16384 && pop_size >= 16 && pop_size <= 2000 && margin >= 0 && margin <= 32 && anchor >= -2000 && anchor <= 20000
    ensures lower_bound: result >= margin
    ensures fits_or_pinned: result == margin || result + pop_size + margin <= view_size
{
    let max_pos = view_size - pop_size - margin;
    if max_pos <= margin { return margin; }
    if anchor < margin { return margin; }
    if anchor > max_pos { return max_pos; }
    return anchor;
}

fn clamp_menu_sel(cur: i64, delta: i64, count: i64) -> i64
    requires valid: count >= 0 && count <= 256 && cur >= -1 && cur <= 256 && delta >= -1 && delta <= 1
    ensures none_when_empty: !(count == 0) || result == -1
    ensures valid_when_non_empty: !(count > 0) || (result >= 0 && result < count)
{
    if count == 0 { return -1; }
    if cur < 0 { return if delta < 0 { count - 1 } else { 0 }; }
    let nxt = cur + delta;
    if nxt < 0 { return count - 1; }
    if nxt >= count { return 0; }
    return nxt;
}

fn clamp_walkthrough_step(idx: i64) -> i64
    requires valid: idx >= -10 && idx <= 100
    ensures bounded: result >= 0 && result <= 4
{
    if idx < 0 { return 0; }
    if idx > 4 { return 4; }
    return idx;
}

fn clamp_settings_scope(v: i32) -> i32
    requires valid: v >= -10 && v <= 100
    ensures bounded: result >= 0 && result <= 1
{
    if v <= 0 { return 0; }
    return 1;
}

fn clamp_ext_filter(v: i32) -> i32
    requires valid: v >= -10 && v <= 100
    ensures bounded: result >= 0 && result <= 2
{
    if v < 0 { return 0; }
    if v > 2 { return 2; }
    return v;
}

fn clamp_debug_config(v: i32) -> i32
    requires valid: v >= -10 && v <= 100
    ensures bounded: result >= 0 && result <= 2
{
    if v < 0 { return 0; }
    if v > 2 { return 2; }
    return v;
}

fn clamp_minimap_step(line_count: i64, max_rows: i64) -> i64
    requires valid: line_count >= 0 && line_count <= 200000 && max_rows >= 1 && max_rows <= 512
    ensures positive: result >= 1
{
    if line_count <= max_rows { return 1; }
    let q = (line_count + max_rows - 1) / max_rows;
    if q < 1 { return 1; }
    return q;
}

fn clamp_status_picker(v: i32) -> i32
    requires valid: v >= -10 && v <= 100
    ensures bounded: result >= 0 && result <= 4
{
    if v < 0 { return 0; }
    if v > 4 { return 4; }
    return v;
}

fn clamp_quick_diff_line(ln: i64, total: i64) -> i64
    requires valid: total >= 0 && total <= 200000 && ln >= -1 && ln <= 200000
    ensures none_or_valid: result == -1 || (result >= 0 && result < total)
{
    if ln < 0 || total <= 0 { return -1; }
    if ln >= total { return total - 1; }
    return ln;
}

fn clamp_dialog_kind(k: i32) -> i32
    ensures valid: result >= DIALOG_NONE && result <= DIALOG_LOCAL_HISTORY
{
    if k < DIALOG_NONE || k > DIALOG_LOCAL_HISTORY { return DIALOG_NONE; }
    return k;
}

fn clamp_quickpick_mode(m: i32) -> i32
    ensures valid: result >= QP_FILES && result <= QP_SAVE_PATH
    ensures known: m < QP_FILES || m > QP_SAVE_PATH || result == m
    ensures invalid: (m >= QP_FILES && m <= QP_SAVE_PATH) || result == QP_FILES
{
    if m < QP_FILES || m > QP_SAVE_PATH { return QP_FILES; }
    return m;
}

fn can_name_document(requested_id: i64, current_id: i64, unnamed: bool) -> bool
    ensures live: !result || requested_id > 0
    ensures same: !result || current_id == requested_id
    ensures new_document: unnamed || !result
    ensures accepted: !(requested_id > 0 && current_id == requested_id && unnamed) || result
{
    return requested_id > 0 && current_id == requested_id && unnamed;
}

// A burst of keyboard events may arrive before the next layout.
fn picker_row(row: i64, count: i64) -> i64
    requires size: count >= 0
    ensures empty: count != 0 || result == -1
    ensures bounded: count == 0 || (result >= 0 && result < count)
    ensures keep: row < 0 || row >= count || result == row
    ensures last: count == 0 || row < count || result == count - 1
{
    if count == 0 { return -1; }
    if row < 0 { return 0; }
    if row >= count { return count - 1; }
    return row;
}

fn clamp_quickpick_sel(cur: i64, delta: i64, count: i64) -> i64
    requires valid: count >= 0 && count <= 512 && cur >= -1 && cur <= 512 && delta >= -20 && delta <= 20
    ensures none_when_empty: !(count == 0) || result == -1
    ensures valid_when_non_empty: !(count > 0) || (result >= 0 && result < count)
{
    if count == 0 { return -1; }
    if cur < 0 { return if delta < 0 { count - 1 } else { 0 }; }
    let nxt = cur + delta;
    if nxt < 0 { return 0; }
    if nxt >= count { return count - 1; }
    return nxt;
}

fn clamp_tab_drag_target(from_idx: i64, to_idx: i64, count: i64) -> i64
    requires valid: count >= 1 && count <= 256 && from_idx >= 0 && from_idx < count && to_idx >= -32 && to_idx <= 300
    ensures valid_target: result >= 0 && result < count
{
    if to_idx < 0 { return 0; }
    if to_idx >= count { return count - 1; }
    return to_idx;
}

fn clamp_scroll_thumb(pos: i64, view_span: i64, total_span: i64) -> i64
    requires valid: view_span >= 1 && view_span <= 50000 && total_span >= 0 && total_span <= 500000 && pos >= -50000 && pos <= 500000
    ensures non_negative: result >= 0
    ensures fits_content: total_span <= view_span || result <= total_span - view_span
{
    if total_span <= view_span { return 0; }
    let max_top = total_span - view_span;
    if pos < 0 { return 0; }
    if pos > max_top { return max_top; }
    return pos;
}

// Read the full JSON integer before narrowing it to the supported range.
fn stored_panel_align(value: i64) -> i32
    ensures range: result >= PANEL_ALIGN_CENTER && result <= PANEL_ALIGN_JUSTIFY
    ensures fallback: (value >= 0 && value <= 3) || result == PANEL_ALIGN_CENTER
    ensures exact: value < 0 || value > 3 || result == value
{
    if value < 0 || value > 3 { return PANEL_ALIGN_CENTER; }
    return value as! i32;
}

fn next_panel_align(current: i32) -> i32
    ensures range: result >= PANEL_ALIGN_CENTER && result <= PANEL_ALIGN_JUSTIFY
    ensures step: current < 0 || current >= 3 || result == current + 1
    ensures wrap: (current >= 0 && current < 3) || result == PANEL_ALIGN_CENTER
{
    if current < 0 || current >= PANEL_ALIGN_JUSTIFY { return PANEL_ALIGN_CENTER; }
    return current + 1;
}

// With one primary sidebar, extending away from it leaves the editor width unchanged.
fn panel_spans_sidebar(align: i32, on_right: bool) -> bool
    ensures left: on_right || result == (align == PANEL_ALIGN_LEFT || align == PANEL_ALIGN_JUSTIFY)
    ensures right: !on_right || result == (align == PANEL_ALIGN_RIGHT || align == PANEL_ALIGN_JUSTIFY)
{
    return align == PANEL_ALIGN_JUSTIFY ||
           (on_right && align == PANEL_ALIGN_RIGHT) || (!on_right && align == PANEL_ALIGN_LEFT);
}

fn clamp_panel_align(a: i32) -> i32
    ensures valid: result >= PANEL_ALIGN_CENTER && result <= PANEL_ALIGN_JUSTIFY
{
    if a < PANEL_ALIGN_CENTER || a > PANEL_ALIGN_JUSTIFY { return PANEL_ALIGN_CENTER; }
    return a;
}

fn clamp_ext_active_tab(idx: i32) -> i32
    ensures valid: result >= -1 && result <= 4
{
    if idx < -1 { return -1; }
    if idx > 4 { return 4; }
    return idx;
}

fn clamp_search_hist_idx(idx: i64, count: i64) -> i64
    requires valid: count >= 0 && count <= 64 && idx >= -64 && idx <= 128
    ensures none_when_empty: !(count == 0) || result == -1
    ensures bounded: !(count > 0) || (result >= 0 && result < count)
{
    if count == 0 { return -1; }
    if idx < 0 { return count - 1; }
    if idx >= count { return 0; }
    return idx;
}

fn clamp_ref_peek_sel(sel: i64, count: i64) -> i64
    requires valid: count >= 0 && count <= 256 && sel >= -16 && sel <= 300
    ensures zero_when_empty: !(count == 0) || result == 0
    ensures bounded: !(count > 0) || (result >= 0 && result < count)
{
    if count == 0 { return 0; }
    if sel < 0 { return 0; }
    if sel >= count { return count - 1; }
    return sel;
}

fn clamp_output_cap(n: i64, cap: i64) -> i64
    requires valid: cap >= 1 && cap <= 131072 && n >= -1024 && n <= 1000000
    ensures bounded: result >= 0 && result <= cap
{
    if n <= 0 { return 0; }
    if n > cap { return cap; }
    return n;
}

fn clamp_find_match_end(start_col: i64, end_col: i64, line_len: i64) -> i64
    requires valid: line_len >= 0 && line_len <= 100000 && start_col >= 0 && start_col <= line_len && end_col >= -1 && end_col <= 100000
    ensures valid_range: result >= start_col && result <= line_len
{
    if end_col < start_col { return start_col; }
    if end_col > line_len { return line_len; }
    return end_col;
}

fn clamp_notify_drawer_w(avail_w: i64) -> i64
    requires valid: avail_w >= 240 && avail_w <= 16384
    ensures bounded: result >= 220 && result <= 560 && result <= avail_w - 20
{
    let cap = avail_w - 20;
    if cap < 220 { return 220; }
    if cap > 560 { return 560; }
    return cap;
}

// Horizontal scrollbar bounds (SMT-verified for Phase 4 draggable horizontal scrollbar thumb)
fn clamp_hscroll_x(scroll_x: i64, content_w: i64, viewport_w: i64) -> i64
    requires valid: content_w >= 0 && content_w <= 1000000 && viewport_w >= 1 && viewport_w <= 16384 && scroll_x >= -100000 && scroll_x <= 1000000
    ensures non_neg: result >= 0
    ensures within_max: !(content_w <= viewport_w) || result == 0
    ensures bounded_max: !(content_w > viewport_w) || result <= content_w - viewport_w
{
    if content_w <= viewport_w || scroll_x <= 0 { return 0; }
    let max_x = content_w - viewport_w;
    if scroll_x > max_x { return max_x; }
    return scroll_x;
}

// Terminal drag selection canonical ordering check
fn term_sel_is_reversed(r0: i64, c0: i64, r1: i64, c1: i64) -> bool
    requires valid: r0 >= 0 && r1 >= 0 && c0 >= 0 && c1 >= 0
    ensures row_order: !(r0 > r1) || result
    ensures same_row_col: !(r0 == r1) || (result == (c0 > c1))
{
    if r0 > r1 { return true; }
    if r0 == r1 && c0 > c1 { return true; }
    return false;
}

// Compute crisp word-aligned intra-line diff span between old and new text lines.
fn compute_intraline_diff(old_s: const u8[:], new_s: const u8[:]) -> InlineDiffSpan {
    let n1 = old_s.len;
    let n2 = new_s.len;
    let min_n = if n1 < n2 { n1 } else { n2 };
    var pre: i64 = 0;
    while pre < min_n && old_s[pre] == new_s[pre] { pre += 1; }
    // Snap prefix back to word boundary when diverging mid-identifier
    if pre > 0 && pre < min_n && is_word_byte(old_s[pre - 1]) && (is_word_byte(old_s[pre]) || is_word_byte(new_s[pre])) {
        while pre > 0 && is_word_byte(old_s[pre - 1]) { pre -= 1; }
    }
    var suf: i64 = 0;
    while suf < n1 - pre && suf < n2 - pre && old_s[n1 - 1 - suf] == new_s[n2 - 1 - suf] {
        suf += 1;
    }
    if suf > 0 && (n1 - suf) > pre && (n2 - suf) > pre && is_word_byte(old_s[n1 - suf]) &&
       (is_word_byte(old_s[n1 - suf - 1]) || is_word_byte(new_s[n2 - suf - 1])) {
        while suf > 0 && is_word_byte(old_s[n1 - suf]) { suf -= 1; }
    }
    let oe = clamp_intraline_end(pre, n1 - suf, n1);
    let ne = clamp_intraline_end(pre, n2 - suf, n2);
    return InlineDiffSpan { old_start: pre, old_end: oe, new_start: pre, new_end: ne };
}

// --- Pure language & outline helpers ---

// Filename detection selects built-in lexers only. Extension grammars are
// resolved separately by the controller and may have larger identifiers.
fn clamp_lang_id(id: i32) -> i32
    ensures valid_lang: result >= LANG_PLAIN && result <= LANG_RST
    ensures preserve: id < LANG_PLAIN || id > LANG_RST || result == id
    ensures fallback: (id >= LANG_PLAIN && id <= LANG_RST) || result == LANG_PLAIN
{
    if id < LANG_PLAIN || id > LANG_RST { return LANG_PLAIN; }
    return id;
}

fn detect_lang_id(filename: const u8[:]) -> i32 {
    return clamp_lang_id(filename_lexer(filename));
}

fn filename_lexer(filename: const u8[:]) -> i32 {
    if ends_with(filename, ".k") || ends_with(filename, ".kcl") { return LANG_K; }
    if ends_with(filename, ".rs") { return LANG_RUST; }
    if ends_with(filename, ".ts") || ends_with(filename, ".tsx") ||
       ends_with(filename, ".js") || ends_with(filename, ".jsx") || ends_with(filename, ".mjs") ||
       ends_with(filename, ".cjs") || ends_with(filename, ".mts") || ends_with(filename, ".cts") {
        return LANG_TS;
    }
    if ends_with(filename, ".py") { return LANG_PYTHON; }
    if ends_with(filename, ".clj") || ends_with(filename, ".cljs") || ends_with(filename, ".cljc") {
        return LANG_CLOJURE;
    }
    if ends_with(filename, ".coffee") || ends_with(filename, ".litcoffee") { return LANG_COFFEESCRIPT; }
    if filename == ".env" || starts_with(filename, ".env.") { return LANG_DOTENV; }
    // Razor documents use C# as their embedded code language. Keeping the
    // existing C# lexer gives .razor and .cshtml files predictable editing,
    // diagnostics and comment behavior without introducing a second parser.
    if ends_with(filename, ".cs") || ends_with(filename, ".razor") || ends_with(filename, ".cshtml") {
        return LANG_CSHARP;
    }
    if ends_with(filename, ".fs") || ends_with(filename, ".fsi") || ends_with(filename, ".fsx") {
        return LANG_FSHARP;
    }
    if ends_with(filename, ".lua") { return LANG_LUA; }
    if ends_with(filename, ".rb") || ends_with(filename, ".rake") || filename == "Gemfile" { return LANG_RUBY; }
    if ends_with(filename, ".dart") { return LANG_DART; }
    if ends_with(filename, ".php") || ends_with(filename, ".phtml") { return LANG_PHP; }
    if ends_with(filename, ".pl") || ends_with(filename, ".pm") || ends_with(filename, ".t") { return LANG_PERL; }
    if ends_with(filename, ".vb") || ends_with(filename, ".vbs") { return LANG_VB; }
    if ends_with(filename, ".ini") || ends_with(filename, ".cfg") { return LANG_INI; }
    if ends_with(filename, ".groovy") || ends_with(filename, ".gvy") || ends_with(filename, ".gradle") {
        return LANG_GROOVY;
    }
    if ends_with(filename, ".json") || ends_with(filename, ".jsonc") { return LANG_JSON; }
    if ends_with(filename, ".md") || ends_with(filename, ".markdown") { return LANG_MARKDOWN; }
    if ends_with(filename, ".sh") || ends_with(filename, ".zsh") || ends_with(filename, ".bash") ||
       ends_with(filename, ".bat") || ends_with(filename, ".cmd") || ends_with(filename, ".mk") || filename == "Makefile" {
        return LANG_SHELL;
    }
    if ends_with(filename, ".go") { return LANG_GO; }
    if ends_with(filename, ".m") || ends_with(filename, ".mm") { return LANG_OBJC; }
    if ends_with(filename, ".hlsl") || ends_with(filename, ".fx") { return LANG_HLSL; }
    if ends_with(filename, ".ps1") || ends_with(filename, ".psm1") || ends_with(filename, ".psd1") {
        return LANG_POWERSHELL;
    }
    if ends_with(filename, ".r") || ends_with(filename, ".R") || ends_with(filename, ".rmd") {
        return LANG_R;
    }
    if ends_with(filename, ".jl") { return LANG_JULIA; }
    if ends_with(filename, ".log") { return LANG_LOG; }
    if ends_with(filename, ".tex") || ends_with(filename, ".sty") || ends_with(filename, ".cls") {
        return LANG_LATEX;
    }
    if ends_with(filename, ".ipynb") { return LANG_IPYNB; }
    if ends_with(filename, ".hbs") || ends_with(filename, ".handlebars") { return LANG_HANDLEBARS; }
    if ends_with(filename, ".swift") { return LANG_SWIFT; }
    if ends_with(filename, ".shader") || ends_with(filename, ".shaderlab") { return LANG_SHADERLAB; }
    if ends_with(filename, ".pug") || ends_with(filename, ".jade") { return LANG_PUG; }
    if ends_with(filename, ".rst") || ends_with(filename, ".rest") { return LANG_RST; }
    if ends_with(filename, ".c") || ends_with(filename, ".h") || ends_with(filename, ".cpp") ||
       ends_with(filename, ".cc") || ends_with(filename, ".hpp") || ends_with(filename, ".m") {
        return LANG_C;
    }
    if ends_with(filename, ".java") || ends_with(filename, ".kt") { return LANG_JAVA; }
    if ends_with(filename, ".html") || ends_with(filename, ".htm") || ends_with(filename, ".xml") || ends_with(filename, ".svg") {
        return LANG_HTML;
    }
    if ends_with(filename, ".css") || ends_with(filename, ".scss") || ends_with(filename, ".less") { return LANG_CSS; }
    if ends_with(filename, ".sql") { return LANG_SQL; }
    if ends_with(filename, ".yml") || ends_with(filename, ".yaml") { return LANG_YAML; }
    if ends_with(filename, ".toml") { return LANG_TOML; }
    if filename == "Dockerfile" || ends_with(filename, ".dockerfile") { return LANG_DOCKERFILE; }
    if ends_with(filename, ".diff") || ends_with(filename, ".patch") { return LANG_DIFF; }
    return LANG_PLAIN;
}

fn lang_label_by_id(id: i32) -> const u8[:] {
    if id == LANG_K { return "K"; }
    if id == LANG_RUST { return "Rust"; }
    if id == LANG_TS { return "TypeScript"; }
    if id == LANG_PYTHON { return "Python"; }
    if id == LANG_JSON { return "JSON"; }
    if id == LANG_MARKDOWN { return "Markdown"; }
    if id == LANG_SHELL { return "Shell"; }
    if id == LANG_GO { return "Go"; }
    if id == LANG_C { return "C / C++"; }
    if id == LANG_JAVA { return "Java"; }
    if id == LANG_HTML { return "HTML / XML"; }
    if id == LANG_CSS { return "CSS"; }
    if id == LANG_SQL { return "SQL"; }
    if id == LANG_YAML { return "YAML"; }
    if id == LANG_TOML { return "TOML"; }
    if id == LANG_DOCKERFILE { return "Dockerfile"; }
    if id == LANG_DIFF { return "Diff"; }
    if id == LANG_CLOJURE { return "Clojure"; }
    if id == LANG_COFFEESCRIPT { return "CoffeeScript"; }
    if id == LANG_DOTENV { return "Dotenv"; }
    if id == LANG_CSHARP { return "C#"; }
    if id == LANG_FSHARP { return "F#"; }
    if id == LANG_LUA { return "Lua"; }
    if id == LANG_RUBY { return "Ruby"; }
    if id == LANG_DART { return "Dart"; }
    if id == LANG_PHP { return "PHP"; }
    if id == LANG_PERL { return "Perl"; }
    if id == LANG_VB { return "Visual Basic"; }
    if id == LANG_INI { return "INI"; }
    if id == LANG_GROOVY { return "Groovy"; }
    if id == LANG_OBJC { return "Objective-C"; }
    if id == LANG_HLSL { return "HLSL"; }
    if id == LANG_POWERSHELL { return "PowerShell"; }
    if id == LANG_R { return "R"; }
    if id == LANG_JULIA { return "Julia"; }
    if id == LANG_LOG { return "Log"; }
    if id == LANG_LATEX { return "LaTeX"; }
    if id == LANG_IPYNB { return "Jupyter Notebook"; }
    if id == LANG_HANDLEBARS { return "Handlebars"; }
    if id == LANG_SWIFT { return "Swift"; }
    if id == LANG_SHADERLAB { return "ShaderLab"; }
    if id == LANG_PUG { return "Pug"; }
    if id == LANG_RST { return "reStructuredText"; }
    return "Plain Text";
}

fn detect_language_label(filename: const u8[:]) -> const u8[:] {
    return lang_label_by_id(detect_lang_id(filename));
}

fn copy_sym_name(dst: u8[..96]&, src: const u8[:]) {
    dst.clear();
    var i: i64 = 0;
    while i < src.len && dst.len < 96 {
        let c = src[i];
        if c == '(' || c == '{' || c == ':' || c == '<' || c == '=' || c == ';' || c == '\r' || c == '\n' {
            break;
        }
        dst.push(c);
        i += 1;
    }
    while dst.len > 0 && dst[dst.len - 1] == ' ' {
        dst.resize(dst.len - 1);
    }
}

fn extract_outline_line(raw: const u8[:], line_idx: i64, sym_out: OutlineSymbol&) -> bool {
    let t = trim(raw);
    if t.len < 3 { return false; }
    var off: i64 = -1;
    var kind: i32 = -1;
    if starts_with(t, "fn ") { off = 3; kind = SYM_FN; }
    else if starts_with(t, "async fn ") { off = 9; kind = SYM_FN; }
    else if starts_with(t, "pub fn ") { off = 7; kind = SYM_FN; }
    else if starts_with(t, "thread_fn ") { off = 10; kind = SYM_FN; }
    else if starts_with(t, "def ") { off = 4; kind = SYM_FN; }
    else if starts_with(t, "function ") { off = 9; kind = SYM_FN; }
    else if starts_with(t, "struct ") { off = 7; kind = SYM_STRUCT; }
    else if starts_with(t, "root struct ") { off = 12; kind = SYM_STRUCT; }
    else if starts_with(t, "pub struct ") { off = 11; kind = SYM_STRUCT; }
    else if starts_with(t, "class ") { off = 6; kind = SYM_STRUCT; }
    else if starts_with(t, "enum ") { off = 5; kind = SYM_ENUM; }
    else if starts_with(t, "pub enum ") { off = 9; kind = SYM_ENUM; }
    else if starts_with(t, "const ") { off = 6; kind = SYM_CONST; }
    else if starts_with(t, "# ") { off = 2; kind = SYM_HEADING; }
    else if starts_with(t, "## ") { off = 3; kind = SYM_HEADING; }
    if kind >= 0 && off > 0 && off < t.len {
        sym_out = OutlineSymbol { line: line_idx, kind: kind, .. };
        copy_sym_name(sym_out.name, trim(t[off..t.len]));
        return sym_out.name.len > 0;
    }
    return false;
}

// Single source-of-truth Keybinding Command IDs (shared by Settings UI & AppController dispatcher)
const KCMD_QUICK_OPEN:      i32 = 0;
const KCMD_CMD_PALETTE:     i32 = 1;
const KCMD_FIND_EDITOR:     i32 = 2;
const KCMD_FIND_WORKSPACE:  i32 = 3;
const KCMD_TOGGLE_COMMENT:  i32 = 4;
const KCMD_MOVE_LINE_UP:    i32 = 5;
const KCMD_GOTO_DEFINITION: i32 = 6;
const KCMD_UNDO:            i32 = 7;
const KCMD_SAVE_FILE:       i32 = 8;
const KCMD_SPLIT_EDITOR:    i32 = 9;
const KCMD_TOGGLE_SIDEBAR:  i32 = 10;
const KCMD_TOGGLE_PANEL:    i32 = 11;
const KCMD_TOGGLE_TERMINAL: i32 = 12;
const KCMD_NAV_BACK:        i32 = 13;
const KCMD_OPEN_SETTINGS:   i32 = 14;
const KCMD_TOGGLE_THEME:    i32 = 15;
const KCMD_COUNT:           i32 = 16;

fn binding_fits(command: i64, size: i64) -> bool
    ensures valid_id: !result || (command >= 0 && command < KCMD_COUNT)
    ensures valid_chord: !result || (size > 0 && size <= 32)
    ensures accepted: !(command >= 0 && command < KCMD_COUNT && size > 0 && size <= 32) || result
{
    return command >= 0 && command < KCMD_COUNT && size > 0 && size <= 32;
}

fn keep_binding(same_command: bool, same_chord: bool) -> bool
    ensures unique: result == (!same_command && !same_chord)
{
    return !same_command && !same_chord;
}

fn is_valid_kcmd(cmd_id: i32) -> bool
    ensures exact: result == (cmd_id >= 0 && cmd_id < KCMD_COUNT)
{
    return cmd_id >= 0 && cmd_id < KCMD_COUNT;
}

fn clamp_win_dim(v: i64, lo: i64, hi: i64, fallback: i64) -> i64
    requires valid_bounds: lo >= 400 && lo <= fallback && fallback <= hi && hi <= 8192
    ensures in_bounds: result >= lo && result <= hi
{
    if v < lo || v > hi { return fallback; }
    return v;
}

fn clamp_win_pos(v: i64, lo: i64, hi: i64, fallback: i64) -> i64
    requires valid_bounds: lo >= -4096 && lo <= fallback && fallback <= hi && hi <= 8192
    ensures in_bounds: result >= lo && result <= hi
{
    if v < lo || v > hi { return fallback; }
    return v;
}

fn is_image_ext(filename: const u8[:]) -> bool {
    return ends_with(filename, ".png") || ends_with(filename, ".PNG") ||
           ends_with(filename, ".jpg") || ends_with(filename, ".JPG") ||
           ends_with(filename, ".jpeg") || ends_with(filename, ".JPEG") ||
           ends_with(filename, ".webp") || ends_with(filename, ".WEBP") ||
           ends_with(filename, ".gif") || ends_with(filename, ".GIF") ||
           ends_with(filename, ".ico") || ends_with(filename, ".icns");
}

fn looks_binary(data: const u8[:]) -> bool {
    let lim = if data.len > 4096 { 4096 } else { data.len };
    var ctrl_cnt: i64 = 0;
    for i in lim {
        let b = data[i];
        if b == 0 { return true; }
        if b < 7 || (b > 13 && b < 32 && b != 27) { ctrl_cnt += 1; }
    }
    return lim >= 16 && ctrl_cnt * 10 > lim;
}

fn path_matches_query(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if needle.len > hay.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        var ok = true;
        for j in needle.len {
            let a = if hay[i + j] >= 'A' && hay[i + j] <= 'Z' { hay[i + j] + 32 } else { hay[i + j] };
            let b = if needle[j] >= 'A' && needle[j] <= 'Z' { needle[j] + 32 } else { needle[j] };
            if a != b { ok = false; break; }
        }
        if ok { return true; }
        i += 1;
    }
    return false;
}

const SYM_OTHER: i32 = 5;

// LSP SymbolKind. Keep unfamiliar kinds neutral rather than inventing functions.
fn outline_kind(kind: i32) -> i32
    ensures bounded: result >= SYM_FN && result <= SYM_OTHER
    ensures callable: (result == SYM_FN) == (kind == 6 || kind == 9 || kind == 12)
    ensures aggregate: (result == SYM_STRUCT) == (kind == 5 || kind == 11 || kind == 23)
    ensures enumeration: (result == SYM_ENUM) == (kind == 10 || kind == 22)
    ensures constant: (result == SYM_CONST) == (kind == 14)
    ensures no_heading: result != SYM_HEADING
{
    if kind == 6 || kind == 9 || kind == 12 { return SYM_FN; }
    if kind == 5 || kind == 11 || kind == 23 { return SYM_STRUCT; }
    if kind == 10 || kind == 22 { return SYM_ENUM; }
    if kind == 14 { return SYM_CONST; }
    return SYM_OTHER;
}

fn outline_label(kind: i32) -> const u8[:] {
    if kind == SYM_FN { return "fn"; }
    if kind == SYM_STRUCT { return "struct"; }
    if kind == SYM_ENUM { return "enum"; }
    if kind == SYM_CONST { return "const"; }
    if kind == SYM_HEADING { return "#"; }
    return "symbol";
}

fn valid_outline_line(line: i64, count: i64) -> bool
    ensures exact: result == (line >= 0 && line < count)
{
    return line >= 0 && line < count;
}

// Stable palette rows that share a command with the keyboard recorder.
fn palette_command(row: i64) -> i32
    ensures range: result >= -1 && result < KCMD_COUNT
    ensures settings: (result == KCMD_OPEN_SETTINGS) == (row == 0)
    ensures terminal: (result == KCMD_TOGGLE_TERMINAL) == (row == 3)
    ensures split: (result == KCMD_SPLIT_EDITOR) == (row == 4)
    ensures save: (result == KCMD_SAVE_FILE) == (row == 7)
    ensures theme: (result == KCMD_TOGGLE_THEME) == (row == 10)
    ensures unbound: (result == -1) == (row != 0 && row != 3 && row != 4 && row != 7 && row != 10)
{
    if row == 0 { return KCMD_OPEN_SETTINGS; }
    if row == 3 { return KCMD_TOGGLE_TERMINAL; }
    if row == 4 { return KCMD_SPLIT_EDITOR; }
    if row == 7 { return KCMD_SAVE_FILE; }
    if row == 10 { return KCMD_TOGGLE_THEME; }
    return -1;
}

const PALETTE_COMMAND_COUNT: i64 = 38;

fn palette_available(row: i64, editor: bool, batch: bool, folder: bool) -> bool
    ensures batch_undo: row != 28 || result == batch
    ensures trust: row != 27 || result == folder
    ensures file_context: (row != 4 && row != 5 && row != 6 && row != 7 && row != 22 && row != 23 && row != 24 && row != 32) || result == editor
    ensures logs: (row != 33 && row != 34) || result
    ensures valid: !result || (row >= 0 && row < PALETTE_COMMAND_COUNT)
{
    if row == 28 { return batch; }
    if row == 27 { return folder; }
    if (row >= 4 && row <= 7) || (row >= 22 && row <= 24) || row == 32 || row == 36 || row == 37 { return editor; }
    return row >= 0 && row < PALETTE_COMMAND_COUNT;
}

fn show_terminal_after_toggle(visible: bool, tab: i32) -> bool
    ensures exact: !result == (visible && tab == BOTTOM_TAB_TERMINAL)
{
    return !visible || tab != BOTTOM_TAB_TERMINAL;
}

// Middle-button autoscroll advances in measured ticks, independent of redraw rate.
// Keep a neutral zone at the anchor so a click does not move the document.
fn middle_step(distance: i64) -> i64
    ensures bounded: result >= -6 && result <= 6
    ensures stationary: (result == 0) == (distance >= -8 && distance <= 8)
    ensures forward: (result > 0) == (distance > 8)
    ensures reverse: (result < 0) == (distance < -8)
    ensures fast_forward: (result == 6) == (distance >= 160)
    ensures fast_reverse: (result == -6) == (distance <= -160)
{
    if distance <= -160 { return -6; }
    if distance <= -80 { return -3; }
    if distance < -8 { return -1; }
    if distance >= 160 { return 6; }
    if distance >= 80 { return 3; }
    if distance > 8 { return 1; }
    return 0;
}

fn middle_tick_due(now: i64, previous: i64) -> bool
    requires valid_clock: now >= 0 && previous >= 0
    ensures exact: result == (now - previous >= 32)
{
    return now - previous >= 32;
}

fn tab_leaves_editor(enabled: bool, plain_tab: bool, editor_or_chrome: bool, overlay: bool) -> bool
    ensures exact: result == (enabled && plain_tab && editor_or_chrome && !overlay)
{
    return enabled && plain_tab && editor_or_chrome && !overlay;
}

// A view zone consumes visual rows only. Keep at least one source row visible.
fn zone_rows(visible: i64) -> i64
    requires viewport: visible >= 1 && visible <= 96
    ensures bounded: result >= 0 && result <= 8 && result < visible
    ensures full: (result == 8) == (visible >= 9)
    ensures compact: visible >= 9 || result == visible - 1
{
    if visible >= 9 { return 8; }
    return visible - 1;
}

fn zone_reveal_top(top: i64, anchor: i64, room: i64) -> i64
    requires positions: top >= 0 && top <= 1000000 && anchor >= 0 && anchor < 1000000
    requires rows: room >= 1 && room <= 96
    ensures visible: result >= 0 && result <= anchor && anchor - result < room
    ensures stable: !(top <= anchor && anchor - top < room) || result == top
    ensures above: top <= anchor || result == anchor
    ensures below: anchor - top < room || result == anchor - room + 1
{
    if top > anchor { return anchor; }
    if anchor - top >= room { return anchor - room + 1; }
    return top;
}

fn zone_at(row: i64, anchor: i64, pane: i32, owner: i32, hidden: bool) -> bool
    ensures exact: result == (row >= 0 && row == anchor && pane == owner && !hidden)
{
    return row >= 0 && row == anchor && pane == owner && !hidden;
}

fn collapse_context(count: i64, expanded: bool, enabled: bool) -> bool
    ensures exact: result == (enabled && !expanded && count >= 3)
{
    return enabled && !expanded && count >= 3;
}

fn diff_context_start(lines: const i32[:], at: i64) -> i64
    requires valid: at >= 0 && at < lines.len
    ensures bounded: result >= 0 && result <= at
{
    var i = at;
    while i > 0 && lines[i - 1] == DIFF_CTX
        invariant 0 <= i && i <= at
        decreases i
    {
        i -= 1;
    }
    return i;
}

fn diff_context_end(lines: const i32[:], at: i64) -> i64
    requires valid: at >= 0 && at < lines.len
    ensures bounded: result > at && result <= lines.len
{
    var i = at + 1;
    while i < lines.len && lines[i] == DIFF_CTX
        invariant at < i && i <= lines.len
        decreases lines.len - i
    {
        i += 1;
    }
    return i;
}


// Build a compact scalar projection once per diff snapshot. No change to patch row numbers.
fn index_context(lines: DiffLine[>..]&) {
    if lines.len == 0 || lines[0].context_end > 0 { return; }
    var kinds: i32[>..] = [];
    for i in lines.len { kinds.push(lines[i].kind); }
    var at: i64 = 0;
    while at < kinds.len {
        if kinds[at] != DIFF_CTX {
            lines[at].context_end = at + 1;
            at += 1;
            continue;
        }
        let end = diff_context_end(kinds[..], at);
        let start = diff_context_start(kinds[..], end - 1);
        for row in start..end {
            lines[row].context_start = start;
            lines[row].context_end = end;
        }
        at = end;
    }
}


// Settings are untrusted, including integers outside the interactive step range.
fn restore_walkthrough_step(saved: i64) -> i64
    ensures bounded: result >= 0 && result < 5
    ensures valid: !(saved >= 0 && saved < 5) || result == saved
    ensures fallback: (saved >= 0 && saved < 5) || result == 0
{
    if saved < 0 || saved >= 5 { return 0; }
    return saved;
}

fn walkthrough_count(steps: const bool[:]) -> i64
    requires size: steps.len == 5
    ensures bounded: result >= 0 && result <= 5
{
    var count: i64 = 0;
    var i: i64 = 0;
    while i < steps.len
        invariant i >= 0 && i <= steps.len && count >= 0 && count <= i
        decreases steps.len - i
    {
        if steps[i] { count += 1; }
        i += 1;
    }
    return count;
}

fn merge_notification(previous_ms: i64, now_ms: i64, same: bool) -> bool
    requires times: previous_ms >= 0 && now_ms >= 0
    ensures exact: result == (same && now_ms >= previous_ms && now_ms - previous_ms < 1000)
{
    return same && now_ms >= previous_ms && now_ms - previous_ms < 1000;
}

fn notification_deadline(now_ms: i64, duration: i64) -> i64
    requires time: now_ms >= 0 && duration >= 0 && duration <= 6500
    ensures monotonic: result >= now_ms
    ensures ordinary: now_ms > 9223372036854775807 - duration || result == now_ms + duration
    ensures saturated: now_ms <= 9223372036854775807 - duration || result == 9223372036854775807
{
    if now_ms > 9223372036854775807 - duration { return 9223372036854775807; }
    return now_ms + duration;
}

fn can_cancel_progress(id: i64, active: bool, cancellable: bool, requested: bool) -> bool
    ensures exact: result == (id > 0 && active && cancellable && !requested)
{
    return id > 0 && active && cancellable && !requested;
}


const OUT_CH_WINDOW: i32 = 5;
const OUT_CH_PREVIOUS: i32 = 6;
const LOG_TRACE: i32 = 0;
const LOG_DEBUG: i32 = 1;
const LOG_INFO: i32 = 2;
const LOG_WARN: i32 = 3;
const LOG_ERROR: i32 = 4;
const LOG_OFF: i32 = 5;
const LOG_ROWS: i64 = 200;

fn log_level_valid(level: i32) -> bool
    ensures exact: result == (level >= LOG_TRACE && level <= LOG_OFF)
{
    return level >= LOG_TRACE && level <= LOG_OFF;
}

fn log_enabled(level: i32, severity: i32) -> bool
    ensures exact: result == (level >= LOG_TRACE && severity >= level && severity <= LOG_ERROR)
    ensures disabled: level != LOG_OFF || !result
{
    return level >= LOG_TRACE && severity >= level && severity <= LOG_ERROR;
}

fn log_rows_after_append(rows: i64) -> i64
    requires valid: rows >= 0 && rows <= LOG_ROWS
    ensures bounded: result > 0 && result <= LOG_ROWS
    ensures full: rows != LOG_ROWS || result == LOG_ROWS
    ensures grow: rows == LOG_ROWS || result == rows + 1
{
    return if rows == LOG_ROWS { LOG_ROWS } else { rows + 1 };
}

fn log_level_name(level: i32) -> const u8[:] {
    if level == LOG_TRACE { return "Trace"; }
    if level == LOG_DEBUG { return "Debug"; }
    if level == LOG_INFO { return "Info"; }
    if level == LOG_WARN { return "Warning"; }
    if level == LOG_ERROR { return "Error"; }
    return "Off";
}

struct WindowLog {
    level: i32 = LOG_INFO,
    rows: i64 = 0,
    text: u8[>..] = [],
}

// Callers supply event descriptions only. Never record source, paths, or extension payloads.
fn record_log(log: WindowLog&, severity: i32, event: const u8[:], ms: i64) {
    if !log_enabled(log.level, severity) || event.len == 0 || event.len > 120 { return; }
    for i in event.len { if event[i] < 32 || event[i] > 126 { return; } }
    if log.rows == LOG_ROWS {
        var start: i64 = 0;
        while start < log.text.len && log.text[start] != 10 { start += 1; }
        if start < log.text.len { start += 1; }
        let kept = log.text.len - start;
        for i in kept { log.text[i] = log.text[start + i]; }
        log.text.resize(kept);
    }
    log.rows = log_rows_after_append(log.rows);
    log.text.push('[');
    format(log.text, if ms < 0 { 0 } else { ms });
    log.text.append(" ms] [");
    log.text.append(log_level_name(severity));
    log.text.append("] ");
    log.text.append(event);
    log.text.push(10);
}

const LIMIT_NONE: i32 = 0;
const LIMIT_LARGE: i32 = 1;
const LIMIT_PARTIAL: i32 = 2;

fn editor_limit(complete: bool, large: bool) -> i32
    ensures partial: (result == LIMIT_PARTIAL) == !complete
    ensures full: (result == LIMIT_LARGE) == (complete && large)
    ensures normal: (result == LIMIT_NONE) == (complete && !large)
{
    if !complete { return LIMIT_PARTIAL; }
    return if large { LIMIT_LARGE } else { LIMIT_NONE };
}
