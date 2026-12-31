// Kense Application Layer: Unified AppState & Use-Case Orchestration.
// Coordinates Startup Splash, Welcome ("立即开始"), Agents Mode (12 Harnesses + 13 Skills),
// IDE Mode (Real Editable Buffer, Undo/Redo, Save, Search, k check/verify Problems panel),
// Local Persistence (`./kstudio/`), and KChat-Style GitHub Releases Auto-Updater.

namespace app_controller;

import std;
import src.domain.profile_catalog;
import src.domain.editor_policy;
import src.domain.preferences;
import src.domain.resource_opener;
import src.domain.pdf_preview;
import os;
import time;
import kui;
import src.domain.workspace;
import src.domain.snippet;
import src.domain.document_store;
import src.domain.ide_state;
import src.domain.walkthrough;
import src.domain.shortcut_match;
import src.domain.release_info;
import src.domain.text_buffer;
import src.domain.linked_editing;
import src.domain.syntax_lexer;
import src.domain.skills_catalog;
import src.domain.lsp_protocol;
import src.domain.debug_state;
import src.domain.agent_state;
import src.domain.ext_model;
import src.domain.webview_state;
import src.domain.editor_grid;
import src.domain.testing_state;
import src.domain.context_key;
import src.domain.configuration;
import src.domain.named_layouts;
import src.domain.workspace_roots;
import src.domain.window_routing;
import src.domain.window_lifecycle;
import src.domain.json_schema;
import src.domain.history_policy;
import src.domain.search_review;
import src.infrastructure.local_history;
import src.domain.floating_menu;
import src.domain.workspace_policy;
import src.domain.shortcut_export;
import src.domain.display_language;
import src.domain.profile_policy;
import src.infrastructure.user_profiles;
import src.infrastructure.language_packs;
import src.infrastructure.local_fs;
import src.infrastructure.git_ops;
import src.infrastructure.code_intel;
import src.infrastructure.lsp_client;
import src.infrastructure.dap_client;
import src.infrastructure.open_vsx;
import src.infrastructure.ext_theme_loader;
import src.infrastructure.ext_declarative;
import src.infrastructure.file_languages;
import src.infrastructure.first_line;
import src.infrastructure.file_icons;
import src.infrastructure.ext_registry;
import src.infrastructure.installed_icons;
import src.infrastructure.exthost_bridge;
import src.infrastructure.webview_macos;
import src.infrastructure.test_runner;
import src.infrastructure.tasks_runner;
import src.infrastructure.agent_runner;
import src.infrastructure.llm_http;
import src.infrastructure.stdio_proc;
import src.infrastructure.terminal_pty;
import src.infrastructure.platform_adapter;
import src.infrastructure.gpu_host;
import src.infrastructure.storage;
import src.infrastructure.updater;
import src.infrastructure.k_tools;
import src.infrastructure.agent_worktree;
import src.infrastructure.async_worker;

const INPUT_NONE:            i32 = 0;
const INPUT_AGENTS_PROMPT:   i32 = 1;
const INPUT_IDE_PROMPT:      i32 = 2;
const INPUT_QUICK_SEARCH:    i32 = 3;
const INPUT_EDITOR:          i32 = 4;
const INPUT_IDE_SEARCH:      i32 = 5;
const INPUT_IDE_REPLACE:     i32 = 6;
const INPUT_SCM_COMMIT:      i32 = 7;
const INPUT_SETTINGS_SEARCH: i32 = 8;
const INPUT_EDITOR_FIND:     i32 = 9;
const INPUT_EDITOR_REPLACE:  i32 = 10;
const INPUT_TERMINAL:        i32 = 11;
const INPUT_DEBUG_CONSOLE:   i32 = 12;
const INPUT_EXPLORER_NEW:    i32 = 13;
const INPUT_SEARCH_INCLUDE:  i32 = 14;
const INPUT_SEARCH_EXCLUDE:  i32 = 15;
const INPUT_EXT_SEARCH:      i32 = 16;

// Legacy profiles can carry the old prompt focus. Keep that focus out of the
// pure IDE runtime even when the rest of the profile is otherwise valid.
fn normalize_ide_input(input: i32) -> i32
    ensures no_prompt: result != INPUT_AGENTS_PROMPT && result != INPUT_IDE_PROMPT
    ensures neutral: !(input == INPUT_AGENTS_PROMPT || input == INPUT_IDE_PROMPT) || result == INPUT_NONE
    ensures retained: input == INPUT_AGENTS_PROMPT || input == INPUT_IDE_PROMPT || result == input
{
    if input == INPUT_AGENTS_PROMPT || input == INPUT_IDE_PROMPT { return INPUT_NONE; }
    return input;
}
const INPUT_PROB_FILTER:     i32 = 17;
const INPUT_EXPLORER_RENAME: i32 = 18;
const INPUT_BRANCH_NEW:      i32 = 19;
const INPUT_TERM_FIND:       i32 = 20;
const INPUT_EXPLORER_FILTER: i32 = 21;
const INPUT_RENAME_SYM:      i32 = 22;
const INPUT_WATCH_EXPR:      i32 = 23;
const INPUT_OUTPUT_FILTER:   i32 = 24;
const INPUT_AGENTS_SEARCH:   i32 = 25;
const INPUT_ICON_PICKER:     i32 = 26;
const INPUT_EXTENSION_INTERACTION: i32 = 27;
const INPUT_WORKBENCH: i32 = 28;
const INPUT_PRIMARY_LIST: i32 = 29;

struct NavLocation {
    column: i64 = 0,
    full_path: u8[..512] = "",
    name:      u8[..128] = "",
    line:      i64       = 0,
}

const BOTTOM_TAB_PROBLEMS:      i32 = ide_state::BOTTOM_TAB_PROBLEMS;
const BOTTOM_TAB_OUTPUT:        i32 = ide_state::BOTTOM_TAB_OUTPUT;
const BOTTOM_TAB_DEBUG_CONSOLE: i32 = ide_state::BOTTOM_TAB_DEBUG_CONSOLE;
const BOTTOM_TAB_TERMINAL:      i32 = ide_state::BOTTOM_TAB_TERMINAL;

// Draggable panel border targets (industry-standard 6pt hit zone + EW/NS cursor + double-click reset)
const RESIZE_NONE:           i32 = 0;
const RESIZE_AGENTS_SIDEBAR: i32 = 1;
const RESIZE_IDE_SIDEBAR:    i32 = 2;
const RESIZE_IDE_RIGHT:      i32 = 3;
const RESIZE_IDE_BOTTOM:     i32 = 4;

struct ScopedBreakpoint {
    root_path: u8[..256] = "",
    item: ide_state::BreakpointItem = ide_state::BreakpointItem { .. },
}

root struct AppState {
    // Stable IDs are never reused, even across folder changes in this window.
    last_document_id: i64 = 0,
    snapshots: document_store::Snapshot[>..] = [],
    snapshot_bytes: u8[>..] = [],
    snapshot_history: text_buffer::UndoSnapshot[>..] = [],
    close_targets: i64[>..] = [],
    close_revisions: i64[>..] = [],
    pending_folder: u8[..256] = "",
    pending_quit: bool = false,
    quit_confirmed: bool = false,
    workspace_trusted: bool = false,
    trust_banner_hidden: bool = false,
    last_banner_root: u8[..256] = "",
    confirmed_root: u8[..256] = "",
    confirmed_repo: u8[..256] = "",
    confirmed_disk: u8[..64] = "",
    confirmed_hunk: u8[32] = [0; 32],
    confirmed_untracked: bool = false,
    confirmed_trust: bool = false,
    supports_code_actions: bool = false,
    code_action_request: lsp_protocol::EditorRequest = lsp_protocol::EditorRequest { .. },
    code_action_text: u8[>..] = [],
    user_shell: u8[..64] = "/bin/zsh",
    workspace_prefs_dirty: bool = false,
    user_editor: kense_storage::DesktopPrefs,
    configuration_keys: configuration::ConfigKey[>..] = [],
    configuration_values: configuration::ConfigValue[>..] = [],
    oversized_user_icon_id: u8[>..] = [],
    applied_editor: kense_storage::DesktopPrefs,
    edit_request_id: i64 = 0,
    edit_revision: i64 = 0,
    edit_request_seq: i64 = 0,
    save_after_format: bool = false,
    edit_via_host: bool = false,
    search_generation: i64 = 0,
    pending_replace_generation: i64 = -1,
    confirmed_replacement: u8[>..] = [],
    search_editor_open: bool = false,
    review_first: i64 = 0,
    review_generation: i64 = -1,
    review_replacement: u8[..128] = "",
    review_preserve_case: bool = false,
    review_occurrences: i64 = 0,
    review_files: k_tools::PlannedFile[>..] = [],
    review_originals: u8[>..] = [],
    review_replacements: u8[>..] = [],
    review_spans: k_tools::ChangeSpan[>..] = [],
    batch_files: k_tools::PlannedFile[>..] = [],
    batch_originals: u8[>..] = [],
    batch_replacements: u8[>..] = [],
    batch_root: u8[..256] = "",
    batch_undone: bool = false,
    confirmed_preserve_case: bool = false,
    // Screen, appearance & localization (Light theme by default)
    screen:              i32  = kense_workspace::SCREEN_SPLASH,
    mode:                i32  = kense_workspace::MODE_IDE,
    entered_workspace:   bool = false,
    dark:                bool = false,
    system_dark:         bool = false,
    theme_mode:          i32 = ide_state::THEME_SYSTEM,
    theme_override:      bool = false,
    ui_scale_percent:    i64 = 100,
    idea_keymap:         bool = true,
    appearance_prefs_dirty: bool = false,
    file_icons_enabled:  bool = true,
    file_icon_theme_id:  u8[..256] = "material-icon-theme",
    file_icon_picker_open: bool = false,
    file_icon_focus: i64 = 0,
    file_icon_focus_id: u8[..256] = "",
    file_icon_focus_ms: i64 = -1,
    file_icon_reveal: bool = false,
    file_icon_preview: bool = false,
    file_icon_preview_id: u8[..256] = "",
    workspace_icon_override: bool = false,
    appearance_dirty:    bool = false,
    zh:                  bool = true,
    lang_manual:         bool = false,
    display_locale: u8[..32] = "",
    language_override: bool = false,
    language_dirty: bool = false,
    reduced_motion:      bool = false,
    headless_mode:       bool = false,
    // Startup splash animation clock
    splash_start_ms:     i64  = -1,
    splash_duration_ms:  i64  = kense_workspace::SPLASH_DURATION_MS,
    splash_progress:     f32  = 0.0,
    splash_done:         bool = false,

    // Overlays & notifications
    user_menu_open:      bool = false,
    more_menu_open:      bool = false,
    manage_choice: i32 = 0,
    editor_thumb_grab: f32 = 0.0,
    manage_menu_open:    bool = false,
    notif_open:          bool = false,
    harness_menu_open:   bool = false,
    update_popover_open: bool = false,
    quick_open_visible:  bool = false,
    toast_text:          u8[..160] = "",
    toast_until_ms:      i64       = 0,
    pending_hot_backup_notice: i64 = 0,
    notif_history:       ide_state::NotifToast[>..] = [],

    // IDE Settings (aligned with kstudio-rust Modal/Tab Settings + desktop.json)
    settings_mode:       i32       = ide_state::SETTINGS_CLOSED,
    settings_section:    i32       = ide_state::SETTINGS_SEC_COMMON,
    settings_search:     u8[..128] = "",
    editor_font_size:    i64       = 14,
    catalog: profile_catalog::Catalog = profile_catalog::Catalog { .. },
    reindent_paste: bool = false,
    timeline_local: bool = true,
    timeline_git: bool = true,
    commit_hashes: bool = true,
    sticky_lines: i64 = 3,
    terminal_profile: u8[..48] = "",
    inspection_profile: u8[..48] = "",
    hover_delay_ms: i64 = 380,
    terminal_font_size: i64 = 0,
    bracket_pairs: bool = true,
    quote_pairs: bool = true,
    delete_pairs: bool = true,
    skip_closing: bool = true,
    auto_indent: bool = true,
    insert_spaces: bool = true,
    expand_snippets: bool = true,
    trigger_suggest: bool = true,
    accept_enter: bool = true,
    inline_suggest: bool = true,
    parameter_hints: bool = true,
    semantic_colors: bool = true,
    hover_enabled: bool = true,
    sticky_scroll: bool = true,
    line_highlight: bool = true,
    match_brackets: bool = true,
    indent_guides: bool = true,
    fold_controls: bool = true,
    color_swatches: bool = true,
    cursor_blink: bool = true,
    middle_scroll: bool = true,
    git_marks: bool = true,
    terminal_blink: bool = true,
    terminal_links: bool = true,
    editor_tab_size:       i64       = 4,
    editor_line_numbers:   i32       = ide_state::LN_ON,
    editor_word_wrap:      bool      = false,
    editor_format_on_save: bool      = false,
    auto_save:            bool       = false,
    auto_save_delay_ms:   i64        = 1000,
    auto_save_due_ms:     i64        = -1,
    scheduled_delay_ms:   i64        = -1,
    auto_save_in_progress: bool      = false,
    editor_minimap:      bool      = true,
    breadcrumbs_enabled: bool      = true,
    settings_use_modal:  bool      = true,
    sidebar_hover_peek:  bool      = true,
    auto_check_updates:  bool      = true,
    terminal_shell:      u8[..64]  = "/bin/zsh",

    // Persistence & built-in skills
    data_dir:             u8[..256] = "",
    window_instance:      u8[..64] = "",
    profile: user_profiles::Profile = user_profiles::Profile { name: "Default", .. },
    profile_list: user_profiles::Profile[>..] = [],
    profile_target: user_profiles::Profile = user_profiles::Profile { .. },
    profile_switch: bool = false,
    prefs_dirty:          bool      = false,
    settings_schema_errors: i64       = 0,
    workspace_dirty:      bool      = false,
    snapshot_failed_at:   i64       = -1,
    auto_update_disabled: bool      = false,
    skills_ready_count:   i64       = 0,
    recent_folders:       u8[..256][>..] = [],
    menu_bindings_dirty: bool = false,
    keybinding_overrides: kense_storage::KeybindingOverride[>..] = [],

    // Async workspace/git/search/watcher sequencing (zero UI-thread blocking!)
    ws_git_seq:           i64       = 0,
    ws_search_seq:        i64       = 0,
    ws_watch_seq:         i64       = 0,
    ws_git_busy:          bool      = false,
    search_pending:       bool      = false,
    search_due_ms:        i64       = 0,
    last_watch_ms:        i64       = 0,
    tree_signature: u64 = 0,
    last_watch_sig:       i64       = 0,
    term_active_until_ms: i64       = 0,

    // GitHub Releases Auto-Updater (KChat architecture)
    update_state:        i32                        = release_info::UPD_IDLE,
    update_silent:       bool                       = true,
    update_seq:          i64                        = 0,
    update_last_check:   i64                        = 0,
    update_progress_pct: i32                        = 0,
    update_dl_bytes:     i64                        = 0,
    update_total_bytes:  i64                        = 0,
    update_speed_bps:    i64                        = 0,
    update_release:      release_info::ReleaseCheck = release_info::ReleaseCheck { .. },
    update_installed:    u8[..512]                  = "",
    update_is_app:       bool                       = false,
    update_error:        u8[..256]                  = "",
    restart_pending:     bool                       = false,
    restart_idle_offered: bool                      = false,
    restart_idle_since:  i64                        = -1,
    restart_seq:         i64                        = 0,
    restart_target:      u8[..512]                  = "",
    restart_bundle:      bool                       = false,
    restart_child:       i64                        = -1,

    // Agents Mode state (KCode parity: 12 harnesses, 13 skills, access/sandbox)
    agents_nav:          i32  = kense_workspace::AGENTS_NAV_HOME,
    agents_sidebar:      bool = true,
    agents_sidebar_w:    i64  = 256,
    run_target:          i32  = kense_workspace::TARGET_LOCAL,
    model_idx:           i32  = 0,
    harness_idx:         i32  = 0,
    installed_harnesses: u32  = 0,
    access_mode:         i32  = skills_catalog::ACCESS_AUTO_ACCEPT_EDITS,
    sandbox_level:       i32  = skills_catalog::SANDBOX_WORKSPACE_WRITE,
    agent_running:       bool = false,
    tool_seq:            i64  = 0,
    show_promo_banner:   bool = true,
    next_session_id:     i64  = 1,
    active_session_idx:  i64  = -1, // -1 = Home
    sessions:            kense_workspace::AgentSession[>..] = [],
    messages:            kense_workspace::ChatMessage[>..]  = [],

    // IDE Mode state (aligned 1:1 with kstudio-rust workbench grid & 5-view ActivityBar)
    ide_nav:             i32  = kense_workspace::IDE_NAV_EXPLORER,
    ide_sidebar:         bool = true,
    ide_sidebar_w:       i64  = 256,
    ide_right_panel:     bool = false, // Hidden by default (aligned with kstudio-rust part_grid.rs:478)
    ide_right_w:         i64  = 348,
    status_bar_visible:  bool = true,
    ide_bottom_panel:    bool = false,
    ide_bottom_maximized: bool = false,
    ide_bottom_h:        i64  = 210,
    ide_bottom_tab:      i32  = BOTTOM_TAB_TERMINAL,

    // Interactive border drag-to-resize & Devin-style ActivityBar hover-peek state
    resize_hover:          i32  = RESIZE_NONE,
    resize_target:         i32  = RESIZE_NONE,
    preview_nav: i32 = -1,
    sidebar_peek:          bool = false,
    sidebar_peek_leave_ms: i64  = 0,
    open_editors_expanded: bool = true,
    outline_expanded:      bool = false,
    timeline_expanded:     bool = false,
    explorer_new_mode:     i32  = 0, // 0=none, 1=new file, 2=new folder
    explorer_new_name:     u8[..128] = "",
    explorer_new_parent:   u8[..512] = "",
    explorer_parent_id:    local_fs::EntryIdentity = local_fs::EntryIdentity { .. },
    explorer_rename_id:    local_fs::EntryIdentity = local_fs::EntryIdentity { .. },
    explorer_delete_id:    local_fs::EntryIdentity = local_fs::EntryIdentity { .. },
    confirmed_entry:       local_fs::EntryIdentity = local_fs::EntryIdentity { .. },
    explorer_rename_path:  u8[..512] = "",
    explorer_rename_idx:   i64  = -1,
    explorer_rename_buf:   u8[..2048] = "",
    explorer_delete_idx:   i64  = -1,
    explorer_delete_path:  u8[..512] = "",
    explorer_trashed_path: u8[>..] = [],
    explorer_ctx_idx:      i64  = -1,
    tab_ctx_idx:           i64  = -1,
    close_dirty_confirm:   i64  = -1,
    status_picker:         i32  = 0, // 0=none, 1=indent, 2=eol, 3=language
    shift_tap_ms: i64 = -1,
    shift_held: bool = false,
    kb_recording_id:       i32  = -1, // -1=not recording, 0..15=command index being recorded
    search_preserve_case:  bool = false,
    search_collapsed_files: u8[..512][>..] = [],
    folder_open:           bool = false,
    folder_path:           u8[..256] = "",
    folder_name:           u8[..128] = "",
    workspace_roots:       workspace_roots::WorkspaceRoot[>..] = [],
    active_workspace_root: i64 = -1,
    workspace_root_epoch:  i64 = 1,
    git_branch:            u8[..64]  = "",
    git_ahead:             i64  = 0,
    git_behind:            i64  = 0,
    git_is_repo:           bool = false,
    git_changes:           ide_state::GitFileChange[>..] = [],
    git_branches:          u8[..64][>..] = [],
    git_commits:           ide_state::GitCommitItem[>..] = [],
    scm_graph_expanded:    bool = true,
    branch_picker_open:    bool = false,
    new_branch_name:       u8[..64]  = "",
    git_output_log:        u8[>..]   = [],
    scm_commit_msg:        u8[..2048] = "",
    submitted_commit:     u8[..2048] = "",
    scm_staged_expanded:   bool = true,
    scm_changes_expanded:  bool = true,
    picker_index_ready:    bool = false,
    list_rows: i64[>..] = [],
    list_pos: i64 = -1,
    list_anchor: i64 = -1,
    list_height: i64 = 1,
    list_reveal: bool = false,
    list_from_end: bool = false,
    explorer_row_ids:      i64[>..] = [],
    tree_entries:          kense_workspace::FileEntry[>..] = [],
    open_files:            kense_workspace::OpenFile[>..]  = [],
    active_file_idx:       i64       = -1,
    editor_buf:            text_buffer::TextBuffer = text_buffer::TextBuffer { .. },
    editor_gutter_marks:   u8[>..]   = [],
    editor_scroll_line:    i64       = 0,
    editor_scroll_x:       f32       = 0.0,
    editor_mouse_dragging: bool      = false,
    ime_caret_x:           i32       = 0,
    ime_caret_y:           i32       = 0,
    ime_caret_h:           i32       = 0,
    ime_caret_dirty:       bool      = false,
    nav_history:           NavLocation[>..] = [],
    nav_pos:               i64       = -1,
    nav_suppress:          bool      = false,
    outline_symbols:       ide_state::OutlineSymbol[>..] = [],
    outline_sort_mode:     i32       = ide_state::OUTLINE_SORT_POSITION,
    local_versions: local_history::Version[>..] = [],
    history_owner: u8[..512] = "",
    history_pending: u8[..84] = "",
    history_doc: i64 = 0,
    history_revision: i64 = 0,
    timeline_commits:      ide_state::GitCommitItem[>..] = [],

    // Editor Find/Replace, Diff, Split, Code Intelligence & Breakpoints
    find_open:             bool      = false,
    find_replace_open:     bool      = false,
    find_value_selected:   bool      = false,
    find_match_case:       bool      = false,
    find_query:            u8[..128] = "",
    find_replace:          u8[..128] = "",
    find_matches:          i64[>..]  = [],
    find_match_c0:         i64[>..]  = [],
    find_match_c1:         i64[>..]  = [],
    find_cur_idx:          i64       = -1,
    diff_mode:             bool      = false,
    diff_staged:           bool      = false,
    diff_side_by_side:     bool      = true,
    diff_rel_path:         u8[..256] = "",
    diff_commit_hash:      u8[..16]  = "",
    diff_lines:            ide_state::DiffLine[>..] = [],
    selected_commit_hash:  u8[..16]  = "",
    selected_commit_files: u8[..256][>..] = [],
    split_editor:          bool      = false,
    active_editor_pane:    i32       = 0, // 0=left primary, 1=right split
    split_file_idx:        i64       = -1,
    split_scroll_line:     i64       = 0,
    split_buf:             text_buffer::TextBuffer = text_buffer::TextBuffer { arena_slot: 1, .. },
    breakpoints:           ide_state::BreakpointItem[>..] = [],
    saved_breakpoints:     ScopedBreakpoint[>..] = [],

    // Phase 3: Stateful Lexer, Workspace Symbols, Autocomplete, Peek Refs & Breadcrumbs Picker
    line_lex_states:       i32[>..]  = [],
    line_bracket_depths:   i32[>..]  = [],
    lex_states_dirty:      bool      = true,
    lex_document_id:       i64       = -1,
    lex_language:          i32       = -1,
    drag_tab_start_x:      f32       = 0.0,
    tab_overflow_open:     bool      = false,
    crumb_dir_prefix:      u8[..256] = "",
    minimap_dragging:      bool      = false,
    diff_scroll_line:      i64       = 0,
    explorer_scroll_top:   i64       = 0,
    output_locked_len:     i64       = 0,
    ws_symbols:            ide_state::WorkspaceSymbol[>..] = [],
    comp_open:             bool      = false,
    comp_items:            ide_state::CompletionItem[>..] = [],
    comp_sel:              i64       = 0,
    inline_completion_visible: bool = false,
    inline_completion_text: u8[..128] = "",
    inline_completion_start: i64 = 0,
    color_picker_open: bool = false,
    ref_peek_open:         bool      = false,
    ref_zone_line: i64 = -1,
    ref_zone_pane: i32 = 0,
    ref_zone_id: i64 = 0,
    ref_zone_revision: i64 = 0,
    ref_zone_reveal: bool = false,
    ref_peek_word:         u8[..96]  = "",
    ref_peek_hits:         k_tools::SearchHit[>..] = [],
    crumb_picker_open:     bool      = false,
    crumb_picker_mode:     i32       = 0, // 0=sibling files, 1=outline symbols
    hover_diag_line:       i64       = -1,
    auto_check_pending:    bool      = false,
    auto_check_due_ms:     i64       = 0,
    auto_check_silent:     bool      = false,

    // Search sidebar state
    result_scope:          SearchScope = SearchScope { .. },
    search_query:          u8[..128] = "",
    search_replace:        u8[..128] = "",
    search_replace_open:   bool      = false,
    search_details_open:   bool      = false,
    search_match_case:     bool      = false,
    search_whole_word:     bool      = false,
    search_regex:          bool      = false,
    search_include:        u8[..128] = "",
    search_exclude:        u8[..128] = "",

    // Run & Debug, Extensions, Output, Problems & Real PTY Terminal
    debug_config_idx:      i32       = 0, // 0=k check, 1=k verify, 2=k --jit, 3=make test
    run_history:           ide_state::RunHistoryItem[>..] = [],
    debug_console_input:   u8[..128] = "",
    debug_console_log:     u8[..2048] = "",
    ext_search:            u8[..128] = "",
    ext_filter_mode:       i32       = 0, // 0=all, 1=installed, 2=builtin
    window_log: ide_state::WindowLog = ide_state::WindowLog { .. },
    previous_log: u8[>..] = [],
    frozen_log: u8[>..] = [],
    output_channel:        i32       = ide_state::OUT_CH_K_TOOL,
    output_auto_scroll:    bool      = true,
    problems_filter:       u8[..128] = "",
    problems_show_errors:  bool      = true,
    problems_show_warnings: bool     = true,
    term_sessions:         terminal_pty::TermSession[>..] = [],
    active_term_idx:       i64       = -1,
    term_split:            bool      = false,
    term_split_idx:        i64       = -1,
    next_term_id:          i64       = 1,
    term_find_open:        bool      = false,
    term_find_query:       u8[..128] = "",
    term_find_rows:        i64[>..]  = [],
    term_find_spans:       terminal_pty::FindSpan[>..] = [],
    term_find_match_case:  bool = false,
    term_find_whole_word:  bool = false,
    term_find_regex:       bool = false,
    term_find_session:     i64 = -1,
    term_find_version:     i64 = -1,
    term_find_idx:         i64       = -1,

    k_tool_running:        bool      = false,
    k_tool_output:         u8[>..]   = [],
    diagnostics:           k_tools::DiagnosticItem[>..] = [],
    search_status:         i32 = k_tools::SEARCH_OK,
    search_page:           i64 = 0,
    picker_hits: k_tools::SearchHit[>..] = [],
    picker_query: u8[..128] = "",
    picker_enter_query: u8[..128] = "",
    picker_status: i32 = k_tools::SEARCH_OK,
    picker_seq: i64 = 0,
    quick_search_hits:     k_tools::SearchHit[>..] = [],
    search_hits:           k_tools::SearchHit[>..]      = [],

    // Rust-Parity Modern UI Shell, Unified Context Menu, IDE Welcome, Pickers & Notification Stack
    layout_density:        i32       = ide_state::DENSITY_COMFORTABLE,
    sidebar_on_right:      bool      = false,
    named_layouts:         named_layouts::NamedLayout[>..] = [],
    active_named_layout:   i64       = -1,
    customize_layout_open: bool      = false,
    show_welcome_startup:  bool      = true,
    show_open_editors:     bool      = false,
    welcome_tab_visible: bool = true,
    walkthrough_done:      bool[5]   = [true, false, false, false, false],
    walkthrough_open_idx:  i32       = 0,
    walkthrough_progress:  walkthrough::Progress = walkthrough::Progress { .. },
    walkthrough_page:      walkthrough::Page = walkthrough::Page { .. },
    ctx_kind:              i32       = ide_state::CTX_NONE,
    ctx_x:                 f32       = 0.0,
    ctx_y:                 f32       = 0.0,
    ctx_target_idx:        i64       = -1,
    ctx_explorer_path:     u8[..512] = "",
    ctx_explorer_id:       local_fs::EntryIdentity = local_fs::EntryIdentity { .. },
    ctx_sel:               i64       = -1,
    ctx_open_ms:           i64       = 0,
    ctx_setting_key:       u8[..64]  = "",
    explorer_filter_open:  bool      = false,
    explorer_filter:       u8[..128] = "",
    search_list_mode:      bool      = false,
    search_only_open_ed:   bool      = false,
    search_use_excludes:   bool      = true,
    scm_tree_mode:         bool      = false,
    debug_toolbar_active:  bool      = false,
    debug_paused:          bool      = false,
    debug_vars_expanded:   bool      = true,
    debug_watch_expanded:  bool      = true,
    debug_stack_expanded:  bool      = true,
    debug_bp_expanded:     bool      = true,
    editor_view_states:    ide_state::EditorViewState[>..] = [],
    debug_watches:         ide_state::WatchExpr[>..] = [],
    ext_detail_idx:        i32       = -1,
    ext_editor_tab:        i32       = 0, // 0=Details, 1=Features, 2=Changelog
    ext_installed_exp:     bool      = true,
    ext_builtin_exp:       bool      = true,
    ext_rec_exp:           bool      = true,
    find_whole_word:       bool      = false,
    find_regex:            bool      = false,
    find_in_sel:           bool      = false,
    find_preserve_case:    bool      = false,
    quick_diff_peek_line:  i64       = -1,
    comp_docs_open:        bool      = true,
    diff_ignore_ws:        bool      = false,
    diff_hide_unchanged:   bool      = false,
    split_scroll_x:        f32       = 0.0,
    problems_table_mode:   bool      = false,
    output_scroll_lock:    bool      = false,
    sb_encoding:           i32       = ide_state::ENC_UTF8,
    sb_show_branch:        bool      = true,
    sb_show_problems:      bool      = true,
    sb_show_run:           bool      = true,
    sb_show_indent:        bool      = true,
    sb_show_encoding:      bool      = true,
    sb_show_eol:           bool      = true,
    sb_show_lang:          bool      = true,
    notif_toasts:          ide_state::NotifToast[>..] = [],
    notif_next_id:         i64       = 1,
    notif_dnd:             bool      = false,
    notif_unread:          i64       = 0,
    settings_scope:        i32       = 0, // 0=User, 1=Workspace
    snippet_stops: snippet::Stop[>..] = [],
    snippet_index: i64 = 0,
    snippet_doc: i64 = 0,
    snippet_revision: i64 = 0,
    snippet_pane: i32 = 0,
    snippet_lines: i64 = 0,
    snippet_line: u8[>..] = [],
    palette_sel:           i64       = 0,
    qp_mode:               i32       = ide_state::QP_FILES,
    picker_document_id:    i64       = 0,
    picker_path_overflow:  bool      = false,
    qp_confirm_req:        bool      = false,
    ctx_keyboard:          bool      = false,
    ctx_confirm_req:       bool      = false,
    panel_align:           i32       = ide_state::PANEL_ALIGN_CENTER,
    dialog_kind:           i32       = ide_state::DIALOG_NONE,
    dialog_target_idx:     i64       = -1,
    dialog_target_path:    u8[..512] = "",
    dialog_title:          u8[..128] = "",
    dialog_msg:            u8[..256] = "",
    dialog_open_ms:        i64       = 0,
    ext_interaction_pending: bool = false,
    ext_interaction_id:    i64       = 0,
    ext_interaction_kind:  i32       = 0,
    ext_interaction_index: i64       = -1,
    ext_interaction_title: u8[..128] = "",
    ext_interaction_prompt: u8[..256] = "",
    export_dir: u8[..512] = "",
    export_dirs: os::DirEntry[>..] = [],
    export_index: i64 = 0,
    export_path: u8[..512] = "",
    export_cursor: i64 = 0,
    export_selected: bool = false,
    export_replace: bool = false,
    export_original: u8[>..] = [],
    export_problem: u8[..128] = "",
    ext_interaction_value: u8[..512] = "",
    ext_interaction_items: u8[..128][>..] = [],
    ext_interaction_buttons: u8[..128][>..] = [],
    rename_open:           bool      = false,
    rename_buf:            u8[..96]  = "",
    rename_orig:           u8[..96]  = "",
    rename_pending_old:    u8[..96]  = "",
    watch_input_open:      bool      = false,
    watch_input_buf:       u8[..128] = "",
    ext_active_tab:        i32       = -1,
    ext_disabled_mask:     u32       = 0,
    ref_peek_sel:          i64       = 0,
    output_filter:         u8[..128] = "",
    search_history:        u8[..128][>..] = [],
    find_history:          u8[..128][>..] = [],
    find_hist_idx:         i64       = -1,
    replace_history:       u8[..128][>..] = [],
    replace_hist_idx:      i64       = -1,
    clipboard_history:     u8[..512][>..] = [],
    search_hist_idx:       i64       = -1,
    commit_history:        u8[..128][>..] = [],
    commit_hist_idx:       i64       = -1,
    tab_scroll_x:          f32       = 0.0,
    editor_vscroll_drag:   bool      = false,
    editor_hscroll_drag:   bool      = false,
    minimap_drag:          bool      = false,
    editor_last_scroll_ms: i64       = 0,
    tab_focus_mode: bool = false,
    linked_names: linked_editing::Session = linked_editing::Session { .. },
    middle_scroll_active: bool = false,
    middle_dragged: bool = false,
    middle_document_id: i64 = 0,
    middle_origin_x: f32 = 0.0,
    middle_origin_y: f32 = 0.0,
    middle_dx: i64 = 0,
    middle_dy: i64 = 0,
    middle_tick_ms: i64 = 0,
    middle_max_line: i64 = 0,
    middle_max_x: f32 = 0.0,
    diag_hover_start_ms:   i64       = 0,
    problems_collapsed_files: u8[..256][>..] = [],
    splitter_vel_x:        f32       = 0.0,
    splitter_vel_y:        f32       = 0.0,
    splitter_last_x:       f32       = 0.0,
    splitter_last_y:       f32       = 0.0,
    splitter_last_ms:      i64       = 0,
    drag_tab_idx:          i64       = -1,
    win_lw:                f32       = 1280.0,
    win_lh:                f32       = 800.0,
    win_init_x:            i64       = -9999,
    win_init_y:            i64       = -9999,
    native_window:         bool      = false,
    win_init_w:            i64       = 1280,
    win_init_h:            i64       = 820,
    term_focus_pane:       i32       = 0, // 0 = left primary terminal, 1 = right split terminal
    active_file_binary:    bool      = false,
    preview_digest: u8[..64] = "",
    preview_width: i32 = 0,
    preview_height: i32 = 0,
    preview_pixels: u8[>..] = [],
    active_file_is_image:  bool      = false,
    active_file_size:      i64       = 0,
    untitled_seq:          i64       = 1,

    // Interactive prompt & quick-search buffers (expanded 2048B prompts + unbounded message arena)
    agents_prompt:       u8[..2048] = "",
    ide_prompt:          u8[..2048] = "",
    quick_search:        u8[..128]  = "",
    active_input:        i32        = INPUT_NONE,

    // Phase B: Streaming Multi-Agent State, Tool Events, IDE AI Bridge & Devin Pages
    agent_phase:            i32                             = agent_state::AGENT_IDLE,
    agent_stream_seq:       i64                             = 0,
    agent_stream_msg_idx:   i64                             = -1,
    ai_attach_active_file:  bool                            = true,
    slash_menu_open:        bool                            = false,
    mention_menu_open:      bool                            = false,
    agent_use_worktree:     bool                            = false,
    agents_search_query:    u8[..128]                       = "",
    security_scan_log:      u8[..1024]                      = "",
    msg_arena:              u8[>..]                         = [],
    agent_tools:            agent_state::AgentToolEvent[>..]   = [],
    automations:            agent_state::AutomationRecipe[>..] = [],
    wiki_docs:              agent_state::WikiDocItem[>..]      = [],
    wiki_sel_idx:           i64                             = 0,
    wiki_content:           u8[>..]                         = [],
    agents_filter_archived: bool                            = false,

    // Persistent Multi-Language LSP 3.17 live state
    lsp_state:           i32                            = lsp_protocol::LSP_STOPPED,
    lsp_server_name:     u8[..64]                       = "",
    lsp_bound_lang:      i32                            = -1,
    lsp_bound_id:        u8[..128]                      = "",
    lsp_bound_path:      u8[..256]                      = "",
    lsp_bound_seq:       i64                            = 0,
    supports_document_links: bool = false,
    progress_request_seq: i64 = 0,
    progress_since_ms: i64 = 0,
    navigation_request: lsp_protocol::EditorRequest = lsp_protocol::EditorRequest { .. },
    reference_request: lsp_protocol::EditorRequest = lsp_protocol::EditorRequest { .. },
    rename_target: lsp_protocol::EditorRequest = lsp_protocol::EditorRequest { .. },
    completion_request: lsp_protocol::EditorRequest = lsp_protocol::EditorRequest { .. },
    signature_request: lsp_protocol::EditorRequest = lsp_protocol::EditorRequest { .. },
    hint_request: lsp_protocol::EditorRequest = lsp_protocol::EditorRequest { .. },
    semantic_token_request: lsp_protocol::EditorRequest = lsp_protocol::EditorRequest { .. },
    deferred_cursor_kind: i32 = 0,
    deferred_cursor: lsp_protocol::EditorRequest = lsp_protocol::EditorRequest { .. },
    outline_seq: i64 = 0,
    outline_id: i64 = 0,
    outline_revision: i64 = 0,
    lsp_seq:             i64                            = 0,
    lsp_doc_ver:         i64                            = 1,
    lsp_change_pending:  bool                           = false,
    lsp_change_due_ms:   i64                            = 0,
    lsp_inlay_enabled:   bool                           = true,
    lsp_hover_open:      bool                           = false,
    hover_request:       lsp_protocol::EditorRequest = lsp_protocol::EditorRequest { .. },
    lsp_hover_line:      i64                            = -1,
    lsp_hover_col:       i64                            = 0,
    lsp_hover_text:      u8[..1024]                     = "",
    hover_dwell_line:    i64                            = -1,
    hover_dwell_col:     i64                            = -1,
    hover_dwell_since_ms: i64                           = 0,
    hover_dwell_sent:    bool                           = false,
    cmd_k_chord_ms:      i64                            = 0,
    lsp_sig_open:        bool                           = false,
    lsp_sig_label:       u8[..256]                      = "",
    lsp_sig_doc:         u8[..256]                      = "",
    lsp_sig_param:       i32                            = 0,
    lsp_inlay_hints:     lsp_client::LspInlayHint[>..]  = [],
    lsp_semantic_tokens: lsp_client::LspSemanticToken[>..] = [],
    lsp_code_actions_open: bool                         = false,
    lsp_code_actions:    lsp_client::LspCodeAction[>..] = [],
    lsp_code_action_edits: lsp_client::LspTextEdit[>..] = [],
    lsp_diags:           lsp_client::LspDiagnostic[>..] = [],

    // Live DAP Debugger state (k dap / Xcode lldb-dap / launch.json)
    dap_state:           i32                            = debug_state::DBG_IDLE,
    dap_seq:             i64                            = 0,
    dap_active_frame:    i64                            = 0,
    dap_stopped_reason:  u8[..48]                       = "",
    dap_stopped_path:    u8[..256]                      = "",
    dap_stopped_line:    i64                            = 0,
    dap_configs:         dap_client::LaunchConfig[>..]  = [],
    dap_frames:          dap_client::DapStackFrame[>..] = [],
    dap_vars:            dap_client::DapVariable[>..]   = [],

    // Declarative & Open VSX Extension Registry (built-in + ./kstudio/extensions + live Open VSX gallery)
    extensions:            ext_registry::ExtManifest[>..]     = [],
    ext_gallery:           open_vsx::GalleryItem[>..]         = [],
    ext_gallery_total:     i64                                = 0,
    ext_gallery_page:      i64                                = 1,
    ext_gallery_loading:   bool                               = false,
    ext_gallery_queried:   bool                               = false,
    ext_gallery_err:       u8[..256]                          = "",
    ext_gallery_last_q:    u8[..128]                          = "",
    ext_gallery_seq:       i64                                = 0,
    ext_install_seq:       i64                                = 0,
    ext_installing_id:     u8[..96]                           = "",
    ext_readme_seq:        i64                                = 0,
    ext_detail_is_gallery: bool                               = false,
    ext_detail_gallery_idx: i32                               = -1,
    ext_detail_readme:     u8[>..]                            = [],
    ext_detail_changelog:  u8[>..]                            = [],
    ext_fmt_rx_buf:        u8[>..]                            = [],
    ext_gallery_cleared_seq: i64                              = 0,
    ext_host_seq:          i64                                = 0,
    ext_progress: exthost_bridge::ExtHostProgressEv[>..] = [],
    ext_host_status:       u8[..128]                          = "",
    ext_scm_event_count:   i32                                = 0,
    ext_scm_snapshot:      u8[..1024]                         = "",
    ext_search_pending:    bool                               = false,
    ext_search_due_ms:     i64                                = 0,
    active_color_theme:    ext_theme_loader::LoadedColorTheme = ext_theme_loader::LoadedColorTheme { .. },
    color_theme_rev:       i64                                = 0,

    // Terminal character-level mouse drag selection state
    term_sel_dragging:   bool                           = false,
    term_last_click_ms:  i64                            = 0,
    term_click_count:    i32                            = 0,
    term_last_click_row: i64                            = -1,

    // Workspace discovered tasks (`.kstudio/tasks.json`, `.vscode/tasks.json`, `Makefile`)
    workspace_tasks:       tasks_runner::WorkspaceTask[>..]   = [],

    // M1 Heavy Extension Host v2 live push state (diagnostics, GitLens inline blame, TreeViews)
    ext_decorations:       exthost_bridge::ExtHostDecoItem[>..] = [],
    ext_tree_items:        exthost_bridge::ExtHostTreeItem[>..] = [],
    ext_edit_rx_buf:       u8[>..]                              = [],
    ext_sync_seq:          i64                                  = 0,
    ext_sync_pending:      bool                                 = false,
    ext_sync_due_ms:       i64                                  = 0,

    // M2 Native macOS WKWebView host (Editor WebviewPanel + Sidebar WebviewView + Live Markdown Preview)
    webview_host:          webview_macos::WebviewHost           = webview_macos::WebviewHost { .. },
    webview_active:        bool                                 = false,
    webview_is_view:       bool                                 = false,
    webview_id:            u8[..32]                             = "",
    webview_title:         u8[..96]                             = "",
    webview_view_type:     u8[..64]                             = "",
    webview_root_dir:      u8[..256]                            = "",
    webview_html:          u8[>..]                              = [],
    webview_html_rx:       u8[>..]                              = [],
    webview_dirty_load:    bool                                 = false,
    webview_last_msg:      u8[..256]                            = "",
    webview_rect_x:        i32                                  = 0,
    webview_rect_y:        i32                                  = 0,
    webview_rect_w:        i32                                  = 0,
    webview_rect_h:        i32                                  = 0,

    // M3 Multi-Group EditorGrid + Editable Side-by-Side Diff + Dedicated 3-Way Merge Editor
    grid_layout:           i32                                  = editor_grid::SPLIT_NONE,
    grid_h_ratio_pm:       i64                                  = 500,
    grid_v_ratio_pm:       i64                                  = 500,
    grid_group_count:      i32                                  = 1,
    grid_active_group:     i32                                  = 0,
    grid_groups:           editor_grid::EditorGroup[4]          = [editor_grid::EditorGroup { .. }; 4],
    grid_file_idx3:        i64                                  = -1,
    grid_file_idx4:        i64                                  = -1,
    grid_buf3:             text_buffer::TextBuffer              = text_buffer::TextBuffer { arena_slot: 2, .. },
    grid_buf4:             text_buffer::TextBuffer              = text_buffer::TextBuffer { arena_slot: 3, .. },
    grid_scroll3:          i64                                  = 0,
    grid_scroll4:          i64                                  = 0,
    grid_sash_drag:        i32                                  = 0,
    diff_editable:         bool                                 = true,
    merge_editor_mode:     bool                                 = false,

    // M4 Testing Explorer + Multi-Repo Git + Commit Graph
    test_framework:        i32                                  = test_runner::FRAMEWORK_NONE,
    test_items:            testing_state::TestItem[>..]         = [],
    test_selected_idx:     i32                                  = -1,
    test_running:          bool                                 = false,
    test_filter_mode:      i32                                  = 0,
    test_last_output:      u8[>..]                              = [],
    test_last_elapsed_ms:  i64                                  = 0,
    test_discovered:       bool                                 = false,
    test_run_seq:          i64                                  = 0,
    git_repos:             u8[..256][>..]                       = [],
    git_active_repo:       i32                                  = 0,
    git_graph_open:        bool                                 = false,

    // Background worker threads
    workers:             async_worker::WorkerHub = async_worker::WorkerHub { .. },
}

fn cpy256(dst: u8[..256]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 256 { 256 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 128 { 128 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy512(dst: u8[..512]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 512 { 512 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn sync_configuration_registry(st: AppState&) {
    if st.configuration_keys.len == 0 {
        let _ = configuration::register_key(st.configuration_keys, "editor.fontSize", configuration::CONFIG_INT, 11, 22, 14);
        let _ = configuration::register_key(st.configuration_keys, "editor.tabSize", configuration::CONFIG_INT, 2, 8, 4);
        let _ = configuration::register_key(st.configuration_keys, "editor.minimap.enabled", configuration::CONFIG_BOOL, 0, 0, 0, true);
        let _ = configuration::register_key(st.configuration_keys, "editor.wordWrap", configuration::CONFIG_BOOL, 0, 0, 0, false);
        let _ = configuration::register_key(st.configuration_keys, "editor.formatOnSave", configuration::CONFIG_BOOL, 0, 0, 0, false);
        let _ = configuration::register_key(st.configuration_keys, "files.autoSave", configuration::CONFIG_BOOL, 0, 0, 0, false);
        let _ = configuration::register_key(st.configuration_keys, "files.autoSaveDelay", configuration::CONFIG_INT, 100, 10000, 1000);
    }
    let _ = configuration::set_int(st.configuration_keys[..], st.configuration_values, "editor.fontSize", st.editor_font_size);
    let _ = configuration::set_int(st.configuration_keys[..], st.configuration_values, "editor.tabSize", st.editor_tab_size);
    let _ = configuration::set_bool(st.configuration_keys[..], st.configuration_values, "editor.minimap.enabled", st.editor_minimap);
    let _ = configuration::set_bool(st.configuration_keys[..], st.configuration_values, "editor.wordWrap", st.editor_word_wrap);
    let _ = configuration::set_bool(st.configuration_keys[..], st.configuration_values, "editor.formatOnSave", st.editor_format_on_save);
    let _ = configuration::set_bool(st.configuration_keys[..], st.configuration_values, "files.autoSave", st.auto_save);
    let _ = configuration::set_int(st.configuration_keys[..], st.configuration_values, "files.autoSaveDelay", st.auto_save_delay_ms);
}

fn file_basename(p: const u8[:]) -> const u8[:] {
    var slash: i64 = -1;
    for i in p.len { if p[i] == '/' || p[i] == '\\' { slash = i; } }
    if slash >= 0 && slash + 1 < p.len { return p[(slash + 1)..p.len]; }
    return p;
}

fn root_display_name(root: const workspace_roots::WorkspaceRoot&) -> const u8[:] {
    if root.label.len > 0 { return root.label[..]; }
    return file_basename(root.path[..]);
}

// Resolve labels against the deepest registered folder. Keep the raw path
// on the original model so that labels can never redirect a selection.
fn resource_label(st: const AppState&, path: const u8[:], label: u8[>..]&) {
    label.clear();
    if path.len == 0 { return; }
    var full: u8[>..] = [];
    let relative = if starts_with(path, "./") { path[2..] } else { path };
    if path[0] != '/' && st.folder_open && st.folder_path.len > 0 {
        full.append(st.folder_path[..]);
        if full[full.len - 1] != '/' { full.push('/'); }
    }
    full.append(relative);
    let idx = workspace_roots::active_root_for_path(st.workspace_roots[..], full[..]);
    if idx < 0 {
        if st.folder_open && workspace_roots::root_relative_path(st.folder_path[..], full[..], label) && label.len > 0 { return; }
        label.append(relative);
        return;
    }
    let root = st.workspace_roots[idx];
    let name = root_display_name(root);
    if workspace_roots::show_root_label(st.workspace_roots.len, root.label.len > 0, true) {
        for i in st.workspace_roots.len {
            if i != idx && root_display_name(st.workspace_roots[i]) == name {
                label.append(full[..]);
                return;
            }
        }
        label.append(name);
        if full.len > root.path.len { label.push('/'); }
    }
    if full.len > root.path.len { label.append(full[root.path.len + 1..]); }
    if label.len == 0 { label.append(name); }
}

fn compact_label(value: const u8[:], out: u8[..96]&, capacity: i64 = 96) {
    out.clear();
    if capacity < 32 || capacity > 96 { return; }
    let tail = workspace_roots::label_tail_start(value.len, capacity);
    if tail == 0 { out.append(value); return; }
    let prefix = text_buffer::snap_utf8_boundary(value, 24);
    var start = tail;
    while start < value.len && (value[start] & 0xC0) == 0x80 { start += 1; }
    out.append(value[0..prefix]);
    out.append("…");
    out.append(value[start..]);
}

fn strip_lsp_snippet(src: const u8[:], dst: u8[..128]&) {
    dst.clear();
    var i: i64 = 0;
    while i < src.len && dst.len < 128 {
        if src[i] == '$' && i + 1 < src.len {
            if src[i + 1] >= '0' && src[i + 1] <= '9' {
                i += 2;
                while i < src.len && src[i] >= '0' && src[i] <= '9' { i += 1; }
                continue;
            }
            if src[i + 1] == '{' {
                i += 2;
                while i < src.len && src[i] != ':' && src[i] != '}' { i += 1; }
                if i < src.len && src[i] == ':' {
                    i += 1;
                    while i < src.len && src[i] != '}' && dst.len < 128 {
                        dst.push(src[i]);
                        i += 1;
                    }
                }
                if i < src.len && src[i] == '}' { i += 1; }
                continue;
            }
        }
        dst.push(src[i]);
        i += 1;
    }
}

fn init_app(st: AppState&, zh: bool = true, start_workers: bool = false, restore_session: bool = true, requested_folder: const u8[:] = "", open_default: bool = true, direct_editor: bool = false) {
    // Set empty-window defaults before reading preferences and window snapshots.
    if direct_editor {
        st.ide_sidebar = requested_folder.len > 0;
        st.walkthrough_done[0] = false;
    }
    st.configuration_keys.clear();
    st.configuration_values.clear();
    sync_configuration_registry(st);
    st.screen = kense_workspace::SCREEN_SPLASH;
    // KStudio is a pure code editor. Keep legacy mode fields decodable, but
    // never restore or enter the removed Agents workspace.
    st.mode = kense_workspace::normalize_workspace_mode(st.mode);
    st.entered_workspace = false;
    st.zh = zh;
    st.language_override = false;
    st.language_dirty = false;
    st.lang_manual = false;
    st.display_locale.clear();
    language_packs::reset();
    st.splash_start_ms = -1;
    st.splash_done = false;
    st.splash_progress = 0.0;
    st.window_instance.clear();
    st.window_instance.append(str(getpid()));

    let profile_ok = user_profiles::begin_session(st.profile);
    var ddir: u8[>..] = [];
    if kense_storage::data_dir(ddir) {
        cpy256(st.data_dir, ddir[..]);
        st.window_log.level = kense_storage::load_log_level(st.data_dir[..]);
        log_event(st, ide_state::LOG_INFO, "IDE started");
        var prefs = kense_storage::DesktopPrefs { zh: zh, .. };
        var saved_folder: u8[..256] = "";
        if kense_storage::load_prefs_with_icon_id(st.data_dir[..], prefs, st.oversized_user_icon_id) {
            st.user_editor = prefs;
            st.applied_editor = prefs;
            load_appearance(st, prefs);
            st.file_icons_enabled = prefs.file_icons_enabled;
            st.file_icon_theme_id = prefs.icon_theme_id;
            if prefs.lang_manual {
                st.zh = prefs.zh;
                st.display_locale = prefs.display_locale;
                st.lang_manual = true;
            }
            st.reduced_motion = prefs.reduced_motion;
            st.mode = kense_workspace::normalize_workspace_mode(prefs.mode);
            st.run_target = prefs.run_target;
            st.model_idx = prefs.model_idx;
            st.harness_idx = prefs.harness_idx;
            st.access_mode = prefs.access_mode;
            st.sandbox_level = prefs.sandbox_level;
            st.agents_sidebar_w = prefs.agents_sidebar_w;
            st.ide_sidebar_w = prefs.ide_sidebar_w;
            st.ide_right_w = prefs.ide_right_w;
            st.ide_bottom_h = prefs.ide_bottom_h;
            st.show_promo_banner = prefs.show_promo;
            st.editor_font_size = prefs.editor_font_size;
            st.editor_tab_size = prefs.editor_tab_size;
            st.editor_line_numbers = prefs.editor_line_numbers;
            st.editor_word_wrap = prefs.editor_word_wrap;
            st.editor_minimap = prefs.editor_minimap;
            st.editor_format_on_save = prefs.editor_format_on_save;
            st.auto_save = prefs.auto_save;
            st.auto_save_delay_ms = prefs.auto_save_delay_ms;
            st.breadcrumbs_enabled = prefs.breadcrumbs_enabled;
            st.settings_use_modal = prefs.settings_use_modal;
            st.sidebar_hover_peek = prefs.sidebar_hover_peek;
            st.auto_check_updates = prefs.auto_check_updates;
            st.layout_density = prefs.layout_density;
            st.show_welcome_startup = prefs.show_welcome_startup;
            st.welcome_tab_visible = prefs.show_welcome_startup;
            st.walkthrough_done = prefs.walkthrough_done;
            st.walkthrough_progress = prefs.walkthrough_progress;
            st.walkthrough_open_idx = prefs.walkthrough_open_idx;
            st.win_init_x = prefs.win_x;
            st.win_init_y = prefs.win_y;
            st.win_init_w = prefs.win_w;
            st.win_init_h = prefs.win_h;
            st.terminal_shell.clear();
            st.terminal_shell.append(prefs.terminal_shell[..]);
            st.user_shell.clear();
            st.user_shell.append(prefs.terminal_shell[..]);
            sync_configuration_registry(st);
            cpy256(saved_folder, prefs.last_folder[..]);
        }
        let _ = kense_storage::load_sessions_ex(st.data_dir[..], st.sessions, st.messages, st.msg_arena, st.next_session_id);
        let _ = kense_storage::load_keybindings(st.data_dir[..], st.keybinding_overrides);
        st.skills_ready_count = kense_storage::materialize_builtin_skills(st.data_dir[..]);

        // Restore persisted workspace state (recent folders, panel visibility, breakpoints, tabs)
        if (start_workers || direct_editor) && restore_session {
            var pws = kense_storage::PersistedWorkspace { .. };
            let original = requested_folder.len == 0 || requested_folder == saved_folder[..];
            if direct_editor && saved_folder.len > 0 && os::is_dir(saved_folder[..]) { st.ide_sidebar = true; }
            if !original && requested_folder.len <= 256 && os::is_dir(requested_folder) {
                cpy256(saved_folder, requested_folder);
            }
            if kense_storage::restore_window_state_instance(st.data_dir[..], saved_folder[..], original, st.window_instance[..], pws) {
                if pws.owner.len > 0 && window_lifecycle::normal_bounds(pws.win_w, pws.win_h, false) {
                    st.win_init_w = pws.win_w;
                    st.win_init_h = pws.win_h;
                    st.win_init_x = pws.win_x;
                    st.win_init_y = pws.win_y;
                }
                st.ide_sidebar = pws.ide_sidebar;
                st.ide_bottom_panel = pws.ide_bottom_panel;
                st.ide_bottom_tab = pws.ide_bottom_tab;
                st.sidebar_on_right = pws.sidebar_on_right;
                st.status_bar_visible = pws.status_bar_visible;
                st.panel_align = pws.panel_align;
                st.ide_right_panel = kense_workspace::close_removed_secondary_panel(pws.ide_right_panel);
                st.ide_nav = pws.ide_nav;
                st.ide_sidebar_w = pws.ide_sidebar_w;
                st.ide_right_w = pws.ide_right_w;
                st.ide_bottom_h = pws.ide_bottom_h;
                st.layout_density = pws.layout_density;
                st.named_layouts.clear();
                for li in pws.named_layouts.len { st.named_layouts.push(pws.named_layouts[li]); }
                st.active_named_layout = pws.active_named_layout;
                st.workspace_roots.clear();
                for ri in pws.workspace_roots.len { st.workspace_roots.push(pws.workspace_roots[ri]); }
                st.editor_view_states.clear();
                for vi in pws.view_states.len { st.editor_view_states.push(pws.view_states[vi]); }
                for ri in pws.recent_folders.len { st.recent_folders.push(pws.recent_folders[ri]); }
                if saved_folder.len > 0 && os::is_dir(saved_folder[..]) {
                    let opened = open_folder_path(st, saved_folder[..], 0, open_default && pws.tabs.len == 0);
                    if opened && pws.recent_folders.len > 0 && pws.recent_folders[0][..] == saved_folder[..] {
                        for bi in pws.breakpoints.len { st.breakpoints.push(pws.breakpoints[bi]); }
                    }
                    if opened && pws.tabs.len > 0 {
                        reset_documents(st);
                        st.active_file_idx = -1;
                        var source_idx: i64 = -1;
                        for ti in pws.tabs.len {
                            if os::file_exists(pws.tabs[ti].full_path[..]) {
                                var tab = kense_workspace::OpenFile { line_count: 0, dirty: false, pinned: pws.tabs[ti].pinned, .. };
                                local_fs::copy_512(tab.full_path, pws.tabs[ti].full_path[..]);
                                local_fs::copy_128(tab.name, pws.tabs[ti].name[..]);
                                if window_routing::choose_tab(ti, pws.active_file_idx, st.open_files.len) {
                                    source_idx = ti;
                                    st.active_file_idx = st.open_files.len;
                                }
                                st.open_files.push(tab);
                            }
                        }
                        if source_idx >= 0 && source_idx < pws.tabs.len {
                            load_active_file_into_editor(st);
                            if !st.active_file_binary {
                                st.editor_buf.cursor_line = text_buffer::clamp_line(pws.tabs[source_idx].line, st.editor_buf.lines.len);
                                st.editor_buf.cursor_col = text_buffer::clamp_col(pws.tabs[source_idx].col, text_buffer::line_text(st.editor_buf, st.editor_buf.cursor_line).len);
                                st.editor_scroll_line = text_buffer::clamp_scroll_top(st.editor_buf.cursor_line - 6, st.editor_buf.lines.len, 24);
                            }
                        }
                    }

                    st.toast_until_ms = 0;
                }
                // The legacy secondary panel field remains readable for old workspace files,
                // but the pure-K IDE never reopens that removed surface.
                st.ide_right_panel = kense_workspace::close_removed_secondary_panel(st.ide_right_panel);
            } else if saved_folder.len > 0 && os::is_dir(saved_folder[..]) {
                let _ = open_folder_path(st, saved_folder[..], 0, open_default);
                st.toast_until_ms = 0;
                st.ide_right_panel = kense_workspace::close_removed_secondary_panel(st.ide_right_panel);
            }
        }
        // Legacy workspace state may contain a right-panel bit even when no folder
        // could be restored. Keep the field for decoding, always start it closed.
        st.ide_right_panel = kense_workspace::close_removed_secondary_panel(st.ide_right_panel);
    }
    if start_workers { let _ = start_runtime_workers(st, requested_folder.len > 0, restore_session); }
    var disable_env: u8[>..] = [];
    if env("KSTUDIO_DISABLE_AUTO_UPDATE", disable_env) && disable_env[..] == "1" { st.auto_update_disabled = true; }
    if !st.folder_open { ext_declarative::load_associations(st.data_dir[..], ""); }
    ext_registry::discover_all(st.folder_path[..], st.extensions, true);
    invalidate_language_registry(st);
    if !profile_ok {
        show_toast(st, if st.zh { "无法加载所选配置档案，已回到默认档案" } else { "Profile unavailable. Using the default profile." }, time::monotonic_ns() / 1000000);
    }
    // Pure IDE startup never discovers or hydrates the removed agent
    // workspace. Keep the legacy fields allocated for profile decoding, but
    // leave their runtime collections empty and out of the editor workflow.
    st.automations.clear();
    st.wiki_docs.clear();
    st.wiki_content.clear();
    st.wiki_sel_idx = -1;
    st.installed_harnesses = 0;
    let act_fp = if st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len {
        st.open_files[st.active_file_idx].full_path[..]
    } else { "" };
    dap_client::load_launch_configs(st.folder_path[..], act_fp, st.dap_configs);
}

// SDL's Wayland backend must be initialized on the UI thread before KStudio's
// background workers are created. Kense OS keeps this operation explicit so
// native window startup cannot inherit a worker-side runtime lock.
fn start_runtime_workers(st: AppState&, scoped_backups: bool = false, restore_session: bool = true) -> bool {
    if st.workers.started { return true; }
    async_worker::start(st.workers);
    if restore_session {
        st.pending_hot_backup_notice = restore_hot_backups(st, scoped_backups);
    } else {
        st.pending_hot_backup_notice = 0;
    }
    if st.active_file_idx >= 0 && workspace_can_run(st) {
        send_lsp_did_open_active(st);
        sync_active_doc_to_exthost(st, "open");
    }
    return st.workers.started;
}

fn persist_workspace_state(st: AppState&) {
    let _ = write_workspace_state(st);
}

fn write_workspace_state(st: AppState&) -> bool {
    if st.headless_mode || st.data_dir.len == 0 { return false; }
    var pws = kense_storage::PersistedWorkspace {
        ide_sidebar: st.ide_sidebar,
        sidebar_on_right: st.sidebar_on_right,
        status_bar_visible: st.status_bar_visible,
        panel_align: st.panel_align,
        ide_bottom_panel: st.ide_bottom_panel,
        ide_bottom_tab: st.ide_bottom_tab,
        ide_right_panel: kense_workspace::close_removed_secondary_panel(st.ide_right_panel),
        ide_nav: st.ide_nav,
        active_file_idx: st.active_file_idx,
        ide_sidebar_w: st.ide_sidebar_w,
        ide_right_w: st.ide_right_w,
        ide_bottom_h: st.ide_bottom_h,
        layout_density: st.layout_density,
        active_named_layout: st.active_named_layout,
        ..
    };
    if st.folder_open && st.folder_path.len > 0 {
        pws.owner.append(st.folder_path[..]);
        pws.win_x = st.win_init_x;
        pws.win_y = st.win_init_y;
        pws.win_w = if st.native_window { st.win_init_w } else { ide_state::clamp_win_dim(st.win_lw as! i64, 800, 4096, 1280) };
        pws.win_h = if st.native_window { st.win_init_h } else { ide_state::clamp_win_dim(st.win_lh as! i64, 560, 2560, 820) };
    }
    for i in st.workspace_roots.len { pws.workspace_roots.push(st.workspace_roots[i]); }
    for i in st.named_layouts.len { pws.named_layouts.push(st.named_layouts[i]); }
    for i in st.open_files.len {
        var t = kense_storage::SavedTab { pinned: st.open_files[i].pinned, .. };
        local_fs::copy_512(t.full_path, st.open_files[i].full_path[..]);
        local_fs::copy_128(t.name, st.open_files[i].name[..]);
        if i == st.active_file_idx {
            t.line = st.editor_buf.cursor_line;
            t.col = st.editor_buf.cursor_col;
        }
        pws.tabs.push(t);
    }
    for i in st.recent_folders.len { pws.recent_folders.push(st.recent_folders[i]); }
    for i in st.breakpoints.len { pws.breakpoints.push(st.breakpoints[i]); }
    if st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len && st.open_files[st.active_file_idx].full_path.len > 0 {
        save_editor_view_state(st, st.open_files[st.active_file_idx].full_path[..], st.editor_buf, st.editor_scroll_line);
    }
    for i in st.editor_view_states.len { pws.view_states.push(st.editor_view_states[i]); }
    let ok = kense_storage::save_workspace_state_instance(st.data_dir[..], pws, st.window_instance[..]);
    st.workspace_dirty = !ok;
    if ok { st.snapshot_failed_at = -1; }
    return ok;
}

// Workspace layout commands share the bounded domain registry with storage.
// The UI can call these actions from a command palette or context menu and
// persist the resulting workspace snapshot through persist_workspace_state.
fn create_named_layout(st: AppState&, name: const u8[:]) -> bool {
    if !named_layouts::name_fits(name) { return false; }
    var layout = named_layouts::NamedLayout {
        mode: st.mode,
        density: st.layout_density,
        primary_sidebar: st.ide_sidebar,
        secondary_sidebar: false,
        bottom_panel: st.ide_bottom_panel,
        sidebar_on_right: st.sidebar_on_right,
        primary_width: st.ide_sidebar_w,
        secondary_width: st.ide_right_w,
        bottom_height: st.ide_bottom_h,
        panel_align: st.panel_align,
        status_bar_visible: st.status_bar_visible,
        ..
    };
    let n = if name.len > named_layouts::MAX_LAYOUT_NAME_BYTES { named_layouts::MAX_LAYOUT_NAME_BYTES } else { name.len };
    layout.name.append(name[0..n]);
    if !named_layouts::store(st.named_layouts, layout) { return false; }
    st.active_named_layout = named_layouts::find_layout(st.named_layouts[..], layout.name[..]);
    st.workspace_dirty = true;
    return true;
}

fn move_primary_sidebar(st: AppState&, reset: bool) {
    st.sidebar_on_right = kense_workspace::primary_sidebar_destination(st.sidebar_on_right, reset);
    st.ide_right_panel = kense_workspace::close_removed_secondary_panel(st.ide_right_panel);
    st.workspace_dirty = true;
}

fn apply_named_layout(st: AppState&, name: const u8[:]) -> bool {
    let idx = named_layouts::find_layout(st.named_layouts[..], name);
    if idx < 0 { return false; }
    let layout = st.named_layouts[idx];
    st.mode = kense_workspace::normalize_workspace_mode(layout.mode);
    st.layout_density = layout.density;
    st.ide_sidebar = layout.primary_sidebar;
    st.ide_right_panel = kense_workspace::close_removed_secondary_panel(st.ide_right_panel);
    st.ide_bottom_panel = layout.bottom_panel;
    st.sidebar_on_right = layout.sidebar_on_right;
    st.ide_sidebar_w = layout.primary_width;
    st.ide_right_w = layout.secondary_width;
    st.ide_bottom_h = layout.bottom_height;
    st.ide_bottom_maximized = false;
    st.panel_align = layout.panel_align;
    st.status_bar_visible = layout.status_bar_visible;
    st.status_picker = 0;
    st.active_named_layout = idx;
    st.workspace_dirty = true;
    return true;
}

fn delete_named_layout(st: AppState&, name: const u8[:]) -> bool {
    let idx = named_layouts::find_layout(st.named_layouts[..], name);
    if idx < 0 { return false; }
    if !named_layouts::remove(st.named_layouts, name) { return false; }
    st.active_named_layout = if st.named_layouts.len == 0 { -1 } else if idx < st.named_layouts.len { idx } else { st.named_layouts.len - 1 };
    st.workspace_dirty = true;
    return true;
}

fn backup_key(tab: const kense_workspace::OpenFile&) -> const u8[:] {
    if tab.backup_key.len > 0 { return tab.backup_key[..]; }
    return tab.full_path[..];
}

fn flush_hot_backups(st: AppState&) {
    if st.headless_mode || st.data_dir.len == 0 { return; }
    for i in st.open_files.len {
        if !file_dirty(st, i) { continue; }
        var ser: u8[>..] = [];
        if document_content(st, i, ser) {
            let _ = kense_storage::save_hot_backup(st.data_dir[..], backup_key(st.open_files[i]), ser[..], st.open_files[i].disk_digest[..]);
        }
    }
}

fn restore_hot_backups(st: AppState&, scoped: bool = false) -> i64 {
    if st.data_dir.len == 0 { return 0; }
    var bpaths: u8[..512][>..] = [];
    var barena: u8[>..] = [];
    var boffs: i64[>..] = [];
    var blens: i64[>..] = [];
    var digests: u8[..64][>..] = [];
    let cnt = kense_storage::list_hot_backups_with_digest(st.data_dir[..], bpaths, barena, boffs, blens, digests);
    if cnt <= 0 { return 0; }
    var restored: i64 = 0;
    for i in cnt {
        let bp = bpaths[i][..];
        // Explicitly reopening a project must not consume another project's
        // backups. Unowned scratch buffers remain available on normal launch.
        if scoped && workspace_roots::active_root_for_path(st.workspace_roots[..], bp) < 0 { continue; }
        let content = if blens[i] > 0 && boffs[i] + blens[i] <= barena.len { barena[boffs[i]..boffs[i] + blens[i]] } else { "" };
        if starts_with(bp, "untitled:") {
            open_new_untitled_file(st, 0);
            local_fs::copy_512(st.open_files[st.active_file_idx].backup_key, bp);
        } else {
            open_file_by_full_path(st, bp, file_basename(bp));
        }
        if st.active_file_idx >= 0 && backup_key(st.open_files[st.active_file_idx]) == bp {
            let target .= st.open_files[st.active_file_idx];
            if target.full_path.len > 0 {
                // Recovery must not silently accept a disk change made while the IDE was closed.
                target.disk_digest.clear();
                target.disk_digest.append(digests[i][..]);
            }
            text_buffer::load_text(st.editor_buf, content);
            st.editor_buf.dirty = true;
            st.open_files[st.active_file_idx].dirty = true;
            st.lex_states_dirty = true;
            restored += 1;
        }
    }
    return restored;
}

// Capture before gfx::close releases the SDL window. Special window states keep
// the last normal rectangle rather than persisting a fullscreen desktop size.
fn capture_window_bounds(st: AppState&) {
    st.native_window = true;
    let width, height, normal = platform_adapter::normal_window_size();
    if !normal { return; }
    let wx, wy, positioned = platform_adapter::get_window_pos();
    if width != st.win_init_w || height != st.win_init_h {
        st.win_init_w = width;
        st.win_init_h = height;
        st.prefs_dirty = true;
    }
    if positioned && (st.win_init_x != wx || st.win_init_y != wy) {
        st.win_init_x = ide_state::clamp_win_pos(wx, -3840, 7680, 120);
        st.win_init_y = ide_state::clamp_win_pos(wy, -2160, 4320, 80);
        st.prefs_dirty = true;
    }
}

fn finish_native_window(st: AppState&, close_slot: u64) {
    capture_window_bounds(st);
    platform_adapter::end_window_events(close_slot);
}

fn shutdown_app(st: AppState&) {
    if st.data_dir.len > 0 && !st.headless_mode {
        log_event(st, ide_state::LOG_INFO, "IDE closing");
        if !kense_storage::save_window_log(st.data_dir[..], st.window_log.text[..]) {
            write_stderr("KStudio could not persist the window log\n");
        }
    }
    if st.restart_child < 0 {
        flush_hot_backups(st);
        flush_prefs_if_dirty(st, false);
        persist_workspace_state(st);
    }
    persist_sessions(st);
    for ti in st.term_sessions.len {
        terminal_pty::close_session(st.term_sessions[ti]);
    }
    st.term_sessions.clear();
    installed_icons::shutdown();
    webview_macos::shutdown(st.webview_host);
    async_worker::stop(st.workers);
}

// Keep the personal values separate from what was displayed after project
// overrides. A window resize or a change to one field must not copy the rest.
fn capture_user_editor(st: AppState&) {
    if !st.folder_open || st.editor_font_size != st.applied_editor.editor_font_size { st.user_editor.editor_font_size = st.editor_font_size; }
    if !st.folder_open || st.editor_tab_size != st.applied_editor.editor_tab_size { st.user_editor.editor_tab_size = st.editor_tab_size; }
    if !st.folder_open || st.editor_line_numbers != st.applied_editor.editor_line_numbers { st.user_editor.editor_line_numbers = st.editor_line_numbers; }
    if !st.folder_open || st.editor_word_wrap != st.applied_editor.editor_word_wrap { st.user_editor.editor_word_wrap = st.editor_word_wrap; }
    if !st.folder_open || st.editor_minimap != st.applied_editor.editor_minimap { st.user_editor.editor_minimap = st.editor_minimap; }
    if !st.folder_open || st.editor_format_on_save != st.applied_editor.editor_format_on_save { st.user_editor.editor_format_on_save = st.editor_format_on_save; }
    if !st.folder_open || st.auto_save != st.applied_editor.auto_save { st.user_editor.auto_save = st.auto_save; }
    if !st.folder_open || st.auto_save_delay_ms != st.applied_editor.auto_save_delay_ms { st.user_editor.auto_save_delay_ms = st.auto_save_delay_ms; }
    if !st.folder_open || st.breadcrumbs_enabled != st.applied_editor.breadcrumbs_enabled { st.user_editor.breadcrumbs_enabled = st.breadcrumbs_enabled; }
    sync_configuration_registry(st);
}

fn refresh_file_associations(st: AppState&) {
    ext_declarative::load_associations(st.data_dir[..], if st.folder_open { st.folder_path[..] } else { "" });
    invalidate_language_registry(st);
}

fn override_startup_language(st: AppState&, chinese: bool) {
    use_builtin_language(st, chinese);
    st.language_override = true;
}

fn use_builtin_language(st: AppState&, chinese: bool) {
    st.language_override = false;
    st.zh = chinese;
    st.display_locale.clear();
    let _ = language_packs::select("");
}

fn display_language_name(st: const AppState&, short_name: bool = false) -> const u8[:] {
    if st.zh { return "中文"; }
    let i = language_packs::g_selected;
    if i >= 0 && i < language_packs::g_packs.len { return language_packs::g_packs[i].name[..]; }
    return if short_name { "EN" } else { "English" };
}

fn choose_display_language(st: AppState&, ui: kui_ui::Ui&, index: i64, now_ms: i64) {
    if index < -2 || index >= language_packs::g_packs.len { return; }
    if index < 0 {
        use_builtin_language(st, index == -1);
    } else {
        let code = language_packs::g_packs[index].code;
        if !language_packs::select(code[..]) {
            show_toast(st, if st.zh { "语言包不可用" } else { "Language pack unavailable" }, now_ms);
            return;
        }
        st.zh = false;
        st.display_locale = code;
    }
    st.lang_manual = true;
    st.language_override = false;
    st.language_dirty = true;
    st.prefs_dirty = true;
    ui.chinese = st.zh;
}

fn cycle_display_language(st: AppState&, ui: kui_ui::Ui&, now_ms: i64) {
    let count = language_packs::g_packs.len;
    var index: i64 = if st.zh { -1 } else { language_packs::g_selected };
    var skipped = false;
    for _ in count + 2 {
        index = display_language::next_index(index, count);
        if index < 0 {
            use_builtin_language(st, index == -1);
            break;
        }
        let code = language_packs::g_packs[index].code;
        if language_packs::select(code[..]) {
            st.zh = false;
            st.display_locale = code;
            break;
        }
        skipped = true;
    }
    if skipped { show_toast(st, if st.zh { "已跳过不可用的语言包" } else { "Skipped unavailable language pack" }, now_ms); }
    st.lang_manual = true;
    st.language_override = false;
    st.language_dirty = true;
    st.prefs_dirty = true;
    ui.chinese = st.zh;
}

fn invalidate_language_registry(st: AppState&) {
    if st.display_locale.len > 0 { let _ = language_packs::select(st.display_locale[..]); }
    // The numeric lexer can be reused after a contribution was removed.
    // Discard its prior line states even if its number did not change.
    st.lex_document_id = -1;
    st.lex_states_dirty = true;
    schedule_language_sync(st);
}

fn apply_editor_preferences(st: AppState&) {
    refresh_file_associations(st);
    var wp = st.user_editor;
    wp.icon_theme_defined = false;
    wp.terminal_shell.clear();
    wp.terminal_shell.append(st.user_shell[..]);
    if st.folder_open { let _ = kense_storage::load_workspace_settings(st.folder_path[..], wp); }
    st.applied_editor = wp;
    st.workspace_icon_override = wp.icon_theme_defined;
    st.file_icons_enabled = wp.file_icons_enabled;
    st.file_icon_theme_id = wp.icon_theme_id;
    close_file_icon_picker(st);
    st.editor_font_size = wp.editor_font_size;
    st.editor_tab_size = wp.editor_tab_size;
    st.editor_line_numbers = wp.editor_line_numbers;
    st.editor_word_wrap = wp.editor_word_wrap;
    st.editor_minimap = wp.editor_minimap;
    st.editor_format_on_save = wp.editor_format_on_save;
    st.auto_save = wp.auto_save;
    st.auto_save_delay_ms = wp.auto_save_delay_ms;
    st.breadcrumbs_enabled = wp.breadcrumbs_enabled;
    st.terminal_shell.clear();
    st.terminal_shell.append(wp.terminal_shell[..]);
    sync_configuration_registry(st);
}

// The saved choice, focused row and displayed preview are independent.
// No user or project preference changes until the user confirms a row.
const ICON_PREVIEW_MS: i64 = 200;

fn file_icon_step(row: i64, rows: i64, down: bool) -> i64
    requires valid_row: row >= 0 && row < rows
    ensures icon_row_bounds: result >= 0 && result < rows
    ensures icon_down: !down || row == rows - 1 || result == row + 1
    ensures icon_up: down || row == 0 || result == row - 1
    ensures icon_wrap_last: !down || row != rows - 1 || result == 0
    ensures icon_wrap_first: down || row != 0 || result == rows - 1
{
    if down { return if row == rows - 1 { 0 } else { row + 1 }; }
    return if row == 0 { rows - 1 } else { row - 1 };
}

fn icon_preview_due(start: i64, now_ms: i64) -> bool
    ensures icon_preview_clock: !result || (start >= 0 && now_ms >= start)
    ensures icon_preview_delay: !result || now_ms - start >= ICON_PREVIEW_MS
    ensures icon_preview_ready: !(start >= 0 && now_ms >= start && now_ms - start >= ICON_PREVIEW_MS) || result
{
    return start >= 0 && now_ms >= start && now_ms - start >= ICON_PREVIEW_MS;
}

fn file_icon_row_id(row: i64) -> const u8[:] {
    if row == 1 { return kense_storage::DEFAULT_FILE_ICON_THEME; }
    if row < 2 { return ""; }
    return installed_icons::theme_id(row - 2);
}

fn close_file_icon_picker(st: AppState&) {
    if st.active_input == INPUT_ICON_PICKER {
        st.active_input = if st.settings_mode == ide_state::SETTINGS_CLOSED { INPUT_NONE } else { INPUT_SETTINGS_SEARCH };
    }
    st.file_icon_picker_open = false;
    st.file_icon_focus_ms = -1;
    st.file_icon_focus_id.clear();
    st.file_icon_reveal = false;
    st.file_icon_preview = false;
    st.file_icon_preview_id.clear();
}

fn focus_file_icon(st: AppState&, row: i64, now_ms: i64) {
    st.file_icon_focus = row;
    st.file_icon_focus_id.clear();
    st.file_icon_focus_id.append(file_icon_row_id(row));
    st.file_icon_focus_ms = now_ms;
    st.file_icon_reveal = true;
}

fn open_file_icon_picker(st: AppState&) {
    close_file_icon_picker(st);
    let user = st.settings_scope == 0;
    let enabled = if user { st.user_editor.file_icons_enabled } else { st.file_icons_enabled };
    let id = if user { st.user_editor.icon_theme_id[..] } else { st.file_icon_theme_id[..] };
    let index = installed_icons::theme_index(id);
    st.file_icon_picker_open = true;
    st.active_input = INPUT_ICON_PICKER;
    focus_file_icon(st, if !enabled { 0 } else if index < 0 { 1 } else { index + 2 }, -1);
}

// Never accept a different provider at the same row after extension discovery.
fn current_file_icon_row(st: const AppState&) -> bool {
    return st.active_input == INPUT_ICON_PICKER && st.settings_mode != ide_state::SETTINGS_CLOSED && !st.quick_open_visible &&
           st.file_icon_focus >= 0 && st.file_icon_focus < installed_icons::theme_count() + 2 &&
           file_icon_row_id(st.file_icon_focus) == st.file_icon_focus_id[..];
}

// True requests another frame while a newly focused row is settling.
fn update_file_icon_preview(st: AppState&, now_ms: i64) -> bool {
    if !st.file_icon_picker_open { return false; }
    if !current_file_icon_row(st) { close_file_icon_picker(st); return false; }
    if st.file_icon_focus_ms < 0 { return false; }
    if !icon_preview_due(st.file_icon_focus_ms, now_ms) { return true; }
    st.file_icon_preview_id = st.file_icon_focus_id;
    st.file_icon_preview = true;
    st.file_icon_focus_ms = -1;
    return false;
}

fn file_icon_choice_fits(size: i64) -> bool
    ensures icons_allow_none: size != 0 || result
    ensures icons_no_truncation: !result || (size >= 0 && size <= 256)
    ensures icons_accept_id: size <= 0 || size > 256 || result
{
    return size >= 0 && size <= 256;
}

fn apply_file_icon_choice(project: bool, overridden: bool) -> bool
    ensures icons_keep_override: project || !overridden || !result
    ensures icons_apply_selection: (!project && overridden) || result
{
    return project || !overridden;
}

// Keep the requested ID through extension refreshes. The renderer can fall
// back to Material while a theme is unavailable without changing preferences.
// The empty selection represents JSON null.
fn set_file_icon_theme(st: AppState&, id: const u8[:], now_ms: i64) -> bool {
    if !file_icon_choice_fits(id.len) {
        show_toast(st, if st.zh { "文件图标主题标识过长" } else { "File icon theme ID is too long" }, now_ms);
        return false;
    }
    let project = st.settings_scope == 1;
    var choice: u8[..256] = "";
    choice.append(id);
    if project {
        if !st.folder_open || st.folder_path.len == 0 {
            show_toast(st, if st.zh { "请先打开工作区" } else { "Open a workspace first" }, now_ms);
            return false;
        }
        // A targeted write keeps all other project settings (including
        // inherited editor preferences) byte-for-byte unchanged.
        let p = kense_storage::DesktopPrefs { file_icons_enabled: choice.len > 0, icon_theme_id: choice, .. };
        if !st.headless_mode && !kense_storage::save_workspace_settings(st.folder_path[..], p, true) {
            show_toast(st, if st.zh { "图标主题写入失败，原配置已保留" } else { "Could not save the file icon theme" }, now_ms);
            return false;
        }
        st.workspace_icon_override = true;
    } else {
        if st.workspace_prefs_dirty { flush_prefs_if_dirty(st, false); }
        st.user_editor.file_icons_enabled = choice.len > 0;
        st.user_editor.icon_theme_defined = true;
        st.user_editor.icon_theme_id = choice;
        st.user_editor.icon_theme_oversized = false;
        st.oversized_user_icon_id.clear();
        st.prefs_dirty = true;
    }
    if apply_file_icon_choice(project, st.workspace_icon_override) {
        st.file_icons_enabled = choice.len > 0;
        st.file_icon_theme_id = choice;
        st.applied_editor.file_icons_enabled = st.file_icons_enabled;
        st.applied_editor.icon_theme_id = choice;
        st.applied_editor.icon_theme_oversized = false;
        st.applied_editor.icon_theme_defined = st.workspace_icon_override;
    }
    close_file_icon_picker(st);
    return true;
}

fn set_file_icons_enabled(st: AppState&, enabled: bool, now_ms: i64) -> bool {
    return set_file_icon_theme(st, if enabled { kense_storage::DEFAULT_FILE_ICON_THEME } else { "" }, now_ms);
}

fn save_to_workspace(project: bool, changed: bool, explicit_scope: bool, selected: bool) -> bool
    ensures no_project: project || !result
    ensures automatic: explicit_scope || result == (project && changed)
    ensures exact: result == (project && (changed || (explicit_scope && selected)))
{
    return project && (changed || (explicit_scope && selected));
}

// Automatic window/appearance persistence must not create a project settings file.
// An explicit settings save uses the selected scope even before the first edit.
fn flush_prefs_if_dirty(st: AppState&, explicit_scope: bool = true) {
    let _ = write_dirty_preferences(st, explicit_scope);
}

fn write_dirty_preferences(st: AppState&, explicit_scope: bool) -> bool {
    if !st.prefs_dirty { return true; }
    if st.headless_mode || st.data_dir.len == 0 { return false; }
    var p = kense_storage::DesktopPrefs {
        languages: st.applied_editor.languages,
        dark: st.dark,
        show_open_editors: st.show_open_editors,
        notif_dnd: st.notif_dnd,
        sb_show_branch: st.sb_show_branch,
        sb_show_problems: st.sb_show_problems,
        sb_show_run: st.sb_show_run,
        sb_show_indent: st.sb_show_indent,
        sb_show_encoding: st.sb_show_encoding,
        sb_show_eol: st.sb_show_eol,
        sb_show_lang: st.sb_show_lang,
        theme_mode: st.theme_mode,
        ui_scale_percent: st.ui_scale_percent,
        sticky_lines: st.sticky_lines,
        terminal_profile: st.terminal_profile,
        inspection_profile: st.inspection_profile,
        hover_delay_ms: st.hover_delay_ms,
        terminal_font_size: st.terminal_font_size,
        idea_keymap: st.idea_keymap,
        file_icons_enabled: st.file_icons_enabled,
        icon_theme_defined: st.workspace_icon_override,
        icon_theme_id: st.file_icon_theme_id,
        zh: st.zh,
        lang_manual: st.lang_manual,
        display_locale: st.display_locale,
        reduced_motion: st.reduced_motion,
        mode: st.mode,
        run_target: st.run_target,
        model_idx: st.model_idx,
        harness_idx: st.harness_idx,
        access_mode: st.access_mode,
        sandbox_level: st.sandbox_level,
        agents_sidebar_w: st.agents_sidebar_w,
        ide_sidebar_w: st.ide_sidebar_w,
        ide_right_w: st.ide_right_w,
        ide_bottom_h: st.ide_bottom_h,
        show_promo: st.show_promo_banner,
        editor_font_size: st.editor_font_size,
        editor_tab_size: st.editor_tab_size,
        editor_line_numbers: st.editor_line_numbers,
        editor_word_wrap: st.editor_word_wrap,
        editor_minimap: st.editor_minimap,
        editor_format_on_save: st.editor_format_on_save,
        auto_save: st.auto_save,
        auto_save_delay_ms: st.auto_save_delay_ms,
        breadcrumbs_enabled: st.breadcrumbs_enabled,
        settings_use_modal: st.settings_use_modal,
        sidebar_hover_peek: st.sidebar_hover_peek,
        auto_check_updates: st.auto_check_updates,
        layout_density: st.layout_density,
        show_welcome_startup: st.show_welcome_startup,
        walkthrough_done: st.walkthrough_done,
        walkthrough_progress: st.walkthrough_progress,
        walkthrough_open_idx: st.walkthrough_open_idx,
        win_x: st.win_init_x,
        win_y: st.win_init_y,
        win_w: if st.native_window { st.win_init_w } else { ide_state::clamp_win_dim(st.win_lw as! i64, 800, 4096, 1280) },
        win_h: if st.native_window { st.win_init_h } else { ide_state::clamp_win_dim(st.win_lh as! i64, 560, 2560, 820) },
        ..
    };
    for id in preferences::COUNT { p.switches[id] = preference(st, id); }
    p.terminal_shell.clear();
    p.terminal_shell.append(st.user_shell[..]);
    kense_storage::cpy256(p.last_folder, st.folder_path[..]);
    if st.language_override {
        p.zh = st.user_editor.zh;
        p.lang_manual = st.user_editor.lang_manual;
        p.display_locale = st.user_editor.display_locale;
    }
    var ok = true;
    let project_write = save_to_workspace(st.folder_open && st.folder_path.len > 0, st.workspace_prefs_dirty, explicit_scope, st.settings_scope == 1);
    if project_write {
        sync_configuration_registry(st);
        p.terminal_shell.clear();
        p.terminal_shell.append(st.terminal_shell[..]);
        ok = kense_storage::save_editor_changes(st.folder_path[..], st.applied_editor, p);
        if ok { st.applied_editor = p; }
    }
    // A display-language change belongs to the user even when the editor
    // settings on this same frame were explicitly saved to the project.
    if !project_write || st.language_dirty || st.appearance_prefs_dirty ||
       st.settings_use_modal != st.user_editor.settings_use_modal || st.sidebar_hover_peek != st.user_editor.sidebar_hover_peek ||
       st.reduced_motion != st.user_editor.reduced_motion || st.auto_check_updates != st.user_editor.auto_check_updates ||
       st.show_welcome_startup != st.user_editor.show_welcome_startup {
        if !project_write { capture_user_editor(st); st.applied_editor = p; }
        p.terminal_shell.clear();
        p.terminal_shell.append(st.user_shell[..]);
        p.file_icons_enabled = st.user_editor.file_icons_enabled;
        p.icon_theme_id = st.user_editor.icon_theme_id;
        p.icon_theme_oversized = st.user_editor.icon_theme_oversized;
        p.languages = st.user_editor.languages;
        p.editor_font_size = st.user_editor.editor_font_size;
        p.editor_tab_size = st.user_editor.editor_tab_size;
        p.editor_line_numbers = st.user_editor.editor_line_numbers;
        p.editor_word_wrap = st.user_editor.editor_word_wrap;
        p.editor_minimap = st.user_editor.editor_minimap;
        p.editor_format_on_save = st.user_editor.editor_format_on_save;
        p.auto_save = st.user_editor.auto_save;
        p.auto_save_delay_ms = st.user_editor.auto_save_delay_ms;
        p.breadcrumbs_enabled = st.user_editor.breadcrumbs_enabled;
        let saved = kense_storage::save_prefs(st.data_dir[..], p, st.oversized_user_icon_id[..]);
        if saved {
            st.language_dirty = false;
            st.appearance_prefs_dirty = false;
            st.user_editor = p;
        }
        ok = saved && ok;
    }
    if !ok {
        show_toast(st, if st.zh { "设置写入失败，原配置已保留" } else { "Settings write failed. Original kept." }, time::monotonic_ns() / 1000000);
    }
    st.workspace_prefs_dirty = false;
    st.prefs_dirty = false;
    return ok;
}

// An in-flight transition still owns the dirty bit. A presented theme no
// longer blocks preferences or workspace snapshots, even without a host handle.
fn appearance_pending(dirty: bool, transitioning: bool) -> bool
    ensures idle: transitioning || !result
    ensures unchanged: dirty || !result
    ensures wait_for_present: !(dirty && transitioning) || result
{
    return dirty && transitioning;
}

fn preference(st: const AppState&, id: i64) -> bool {
    if id == preferences::REINDENT_PASTE { return st.reindent_paste; }
    if id == preferences::TIMELINE_LOCAL { return st.timeline_local; }
    if id == preferences::TIMELINE_GIT { return st.timeline_git; }
    if id == preferences::COMMIT_HASHES { return st.commit_hashes; }
    if id == preferences::BRACKET_PAIRS { return st.bracket_pairs; }
    if id == preferences::QUOTE_PAIRS { return st.quote_pairs; }
    if id == preferences::DELETE_PAIRS { return st.delete_pairs; }
    if id == preferences::SKIP_CLOSING { return st.skip_closing; }
    if id == preferences::AUTO_INDENT { return st.auto_indent; }
    if id == preferences::INSERT_SPACES { return st.insert_spaces; }
    if id == preferences::EXPAND_SNIPPETS { return st.expand_snippets; }
    if id == preferences::TRIGGER_SUGGEST { return st.trigger_suggest; }
    if id == preferences::ACCEPT_ENTER { return st.accept_enter; }
    if id == preferences::INLINE_SUGGEST { return st.inline_suggest; }
    if id == preferences::PARAMETER_HINTS { return st.parameter_hints; }
    if id == preferences::LSP_INLAY_ENABLED { return st.lsp_inlay_enabled; }
    if id == preferences::SEMANTIC_COLORS { return st.semantic_colors; }
    if id == preferences::HOVER_ENABLED { return st.hover_enabled; }
    if id == preferences::STICKY_SCROLL { return st.sticky_scroll; }
    if id == preferences::LINE_HIGHLIGHT { return st.line_highlight; }
    if id == preferences::MATCH_BRACKETS { return st.match_brackets; }
    if id == preferences::INDENT_GUIDES { return st.indent_guides; }
    if id == preferences::FOLD_CONTROLS { return st.fold_controls; }
    if id == preferences::COLOR_SWATCHES { return st.color_swatches; }
    if id == preferences::CURSOR_BLINK { return st.cursor_blink; }
    if id == preferences::MIDDLE_SCROLL { return st.middle_scroll; }
    if id == preferences::GIT_MARKS { return st.git_marks; }
    if id == preferences::TAB_FOCUS_MODE { return st.tab_focus_mode; }
    if id == preferences::TERMINAL_BLINK { return st.terminal_blink; }
    if id == preferences::TERMINAL_LINKS { return st.terminal_links; }
    if id == preferences::OUTLINE_EXPANDED { return st.outline_expanded; }
    if id == preferences::TIMELINE_EXPANDED { return st.timeline_expanded; }
    if id == preferences::SEARCH_MATCH_CASE { return st.search_match_case; }
    if id == preferences::SEARCH_WHOLE_WORD { return st.search_whole_word; }
    if id == preferences::SEARCH_REGEX { return st.search_regex; }
    if id == preferences::SEARCH_PRESERVE_CASE { return st.search_preserve_case; }
    if id == preferences::SEARCH_ONLY_OPEN_ED { return st.search_only_open_ed; }
    if id == preferences::SEARCH_USE_EXCLUDES { return st.search_use_excludes; }
    if id == preferences::SEARCH_LIST_MODE { return st.search_list_mode; }
    if id == preferences::DIFF_SIDE_BY_SIDE { return st.diff_side_by_side; }
    if id == preferences::DIFF_HIDE_UNCHANGED { return st.diff_hide_unchanged; }
    if id == preferences::DIFF_IGNORE_WS { return st.diff_ignore_ws; }
    if id == preferences::PROBLEMS_SHOW_ERRORS { return st.problems_show_errors; }
    if id == preferences::PROBLEMS_SHOW_WARNINGS { return st.problems_show_warnings; }
    if id == preferences::PROBLEMS_TABLE_MODE { return st.problems_table_mode; }
    return false;
}

fn apply_switch(st: AppState&, id: i64, enabled: bool) {
    if id == preferences::REINDENT_PASTE { st.reindent_paste = enabled; return; }
    if id == preferences::TIMELINE_LOCAL { st.timeline_local = enabled; return; }
    if id == preferences::TIMELINE_GIT { st.timeline_git = enabled; return; }
    if id == preferences::COMMIT_HASHES { st.commit_hashes = enabled; return; }
    if id == preferences::BRACKET_PAIRS { st.bracket_pairs = enabled; return; }
    if id == preferences::QUOTE_PAIRS { st.quote_pairs = enabled; return; }
    if id == preferences::DELETE_PAIRS { st.delete_pairs = enabled; return; }
    if id == preferences::SKIP_CLOSING { st.skip_closing = enabled; return; }
    if id == preferences::AUTO_INDENT { st.auto_indent = enabled; return; }
    if id == preferences::INSERT_SPACES { st.insert_spaces = enabled; return; }
    if id == preferences::EXPAND_SNIPPETS { st.expand_snippets = enabled; return; }
    if id == preferences::TRIGGER_SUGGEST { st.trigger_suggest = enabled; return; }
    if id == preferences::ACCEPT_ENTER { st.accept_enter = enabled; return; }
    if id == preferences::INLINE_SUGGEST { st.inline_suggest = enabled; return; }
    if id == preferences::PARAMETER_HINTS { st.parameter_hints = enabled; return; }
    if id == preferences::LSP_INLAY_ENABLED { st.lsp_inlay_enabled = enabled; return; }
    if id == preferences::SEMANTIC_COLORS { st.semantic_colors = enabled; return; }
    if id == preferences::HOVER_ENABLED { st.hover_enabled = enabled; return; }
    if id == preferences::STICKY_SCROLL { st.sticky_scroll = enabled; return; }
    if id == preferences::LINE_HIGHLIGHT { st.line_highlight = enabled; return; }
    if id == preferences::MATCH_BRACKETS { st.match_brackets = enabled; return; }
    if id == preferences::INDENT_GUIDES { st.indent_guides = enabled; return; }
    if id == preferences::FOLD_CONTROLS { st.fold_controls = enabled; return; }
    if id == preferences::COLOR_SWATCHES { st.color_swatches = enabled; return; }
    if id == preferences::CURSOR_BLINK { st.cursor_blink = enabled; return; }
    if id == preferences::MIDDLE_SCROLL { st.middle_scroll = enabled; return; }
    if id == preferences::GIT_MARKS { st.git_marks = enabled; return; }
    if id == preferences::TAB_FOCUS_MODE { st.tab_focus_mode = enabled; return; }
    if id == preferences::TERMINAL_BLINK { st.terminal_blink = enabled; return; }
    if id == preferences::TERMINAL_LINKS { st.terminal_links = enabled; return; }
    if id == preferences::OUTLINE_EXPANDED { st.outline_expanded = enabled; return; }
    if id == preferences::TIMELINE_EXPANDED { st.timeline_expanded = enabled; return; }
    if id == preferences::SEARCH_MATCH_CASE { st.search_match_case = enabled; return; }
    if id == preferences::SEARCH_WHOLE_WORD { st.search_whole_word = enabled; return; }
    if id == preferences::SEARCH_REGEX { st.search_regex = enabled; return; }
    if id == preferences::SEARCH_PRESERVE_CASE { st.search_preserve_case = enabled; return; }
    if id == preferences::SEARCH_ONLY_OPEN_ED { st.search_only_open_ed = enabled; return; }
    if id == preferences::SEARCH_USE_EXCLUDES { st.search_use_excludes = enabled; return; }
    if id == preferences::SEARCH_LIST_MODE { st.search_list_mode = enabled; return; }
    if id == preferences::DIFF_SIDE_BY_SIDE { st.diff_side_by_side = enabled; return; }
    if id == preferences::DIFF_HIDE_UNCHANGED { st.diff_hide_unchanged = enabled; return; }
    if id == preferences::DIFF_IGNORE_WS { st.diff_ignore_ws = enabled; return; }
    if id == preferences::PROBLEMS_SHOW_ERRORS { st.problems_show_errors = enabled; return; }
    if id == preferences::PROBLEMS_SHOW_WARNINGS { st.problems_show_warnings = enabled; return; }
    if id == preferences::PROBLEMS_TABLE_MODE { st.problems_table_mode = enabled; return; }
}

// Accumulate expensive refreshes across a profile reload or a reset.
struct PreferenceChanges {
    hints: bool = false,
    search: bool = false,
    diff: bool = false,
}

fn update_switch(st: AppState&, id: i64, enabled: bool, changes: PreferenceChanges&) {
    if preference(st, id) == enabled { return; }
    apply_switch(st, id, enabled);
    if id == preferences::INLINE_SUGGEST { refresh_inline_completion(st); }
    if id == preferences::PARAMETER_HINTS && !enabled { st.lsp_sig_open = false; st.signature_request.seq = 0; }
    if id == preferences::HOVER_ENABLED {
        st.hover_dwell_line = -1;
        st.hover_dwell_sent = false;
        st.lsp_hover_open = false;
    }
    if id == preferences::LSP_INLAY_ENABLED || id == preferences::SEMANTIC_COLORS { changes.hints = true; }
    if id == preferences::SEARCH_MATCH_CASE || id == preferences::SEARCH_WHOLE_WORD ||
       id == preferences::SEARCH_REGEX || id == preferences::SEARCH_ONLY_OPEN_ED ||
       id == preferences::SEARCH_USE_EXCLUDES { changes.search = true; }
    if id == preferences::DIFF_HIDE_UNCHANGED {
        for row in st.diff_lines.len { st.diff_lines[row].context_expanded = false; }
    }
    if id == preferences::DIFF_IGNORE_WS { changes.diff = true; }
}

fn refresh_preferences(st: AppState&, changes: PreferenceChanges, now_ms: i64) {
    if changes.hints && st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len {
        let fp = copy(st.open_files[st.active_file_idx].full_path);
        request_active_hints(st, fp[..]);
    }
    if changes.search && st.search_query.len > 0 { run_ide_search(st); }
    if changes.diff && st.diff_mode && st.diff_commit_hash.len == 0 {
        let rp = copy(st.diff_rel_path);
        open_diff_for_file(st, rp[..], st.diff_staged, now_ms);
    }
}

fn change_preference(st: AppState&, id: i64, enabled: bool, now_ms: i64) {
    if id < 0 || id >= preferences::COUNT || preference(st, id) == enabled { return; }
    var changes = PreferenceChanges { .. };
    update_switch(st, id, enabled, changes);
    refresh_preferences(st, changes, now_ms);
    st.prefs_dirty = true;
    st.appearance_prefs_dirty = true;
}

fn load_appearance(st: AppState&, prefs: const kense_storage::DesktopPrefs&) {
    var changes = PreferenceChanges { .. };
    for id in preferences::COUNT { update_switch(st, id, prefs.switches[id], changes); }
    refresh_preferences(st, changes, 0);
    if !kense_storage::load_catalog(st.data_dir[..], st.catalog, platform_adapter::is_macos()) {
        st.catalog.shell_count = 0;
        st.catalog.export_count = 0;
        st.catalog.name_count = 0;
        st.catalog.rule_count = 0;
    }
    st.sticky_lines = prefs.sticky_lines;
    st.terminal_profile = prefs.terminal_profile;
    st.inspection_profile = prefs.inspection_profile;
    refresh_inspections(st);
    st.hover_delay_ms = prefs.hover_delay_ms;
    st.terminal_font_size = prefs.terminal_font_size;
    st.show_open_editors = prefs.show_open_editors;
    st.notif_dnd = prefs.notif_dnd;
    st.sb_show_branch = prefs.sb_show_branch;
    st.sb_show_problems = prefs.sb_show_problems;
    st.sb_show_run = prefs.sb_show_run;
    st.sb_show_indent = prefs.sb_show_indent;
    st.sb_show_encoding = prefs.sb_show_encoding;
    st.sb_show_eol = prefs.sb_show_eol;
    st.sb_show_lang = prefs.sb_show_lang;
    st.ui_scale_percent = prefs.ui_scale_percent;
    st.menu_bindings_dirty = st.idea_keymap != prefs.idea_keymap || st.menu_bindings_dirty;
    st.idea_keymap = prefs.idea_keymap;
    st.theme_mode = prefs.theme_mode;
    if !st.theme_override && !st.active_color_theme.valid {
        st.dark = ide_state::resolve_dark(st.theme_mode, st.system_dark);
        st.appearance_dirty = true;
    }
}

fn sync_system_theme(st: AppState&, dark: bool) {
    st.system_dark = dark;
    if st.theme_override || st.active_color_theme.valid || st.theme_mode != ide_state::THEME_SYSTEM { return; }
    if st.dark != dark {
        st.dark = dark;
        st.appearance_dirty = true;
    }
}

fn change_theme(st: AppState&, mode: i32) {
    if mode < ide_state::THEME_LIGHT || mode > ide_state::THEME_SYSTEM { return; }
    if st.active_color_theme.valid {
        st.active_color_theme = ext_theme_loader::LoadedColorTheme { .. };
        st.color_theme_rev += 1;
    }
    st.theme_override = false;
    st.theme_mode = mode;
    st.dark = ide_state::resolve_dark(mode, st.system_dark);
    st.appearance_dirty = true;
    st.appearance_prefs_dirty = true;
    st.prefs_dirty = true;
}

fn set_ui_scale(st: AppState&, percent: i64) {
    st.ui_scale_percent = ide_state::clamp_ui_scale(percent);
    st.appearance_prefs_dirty = true;
    st.prefs_dirty = true;
}

fn set_keymap(st: AppState&, idea: bool) {
    st.idea_keymap = idea;
    st.menu_bindings_dirty = true;
    st.appearance_prefs_dirty = true;
    st.prefs_dirty = true;
}

fn set_density(st: AppState&, density: i32) {
    st.layout_density = ide_state::clamp_density(density);
    st.workspace_dirty = true;
    st.appearance_prefs_dirty = true;
    st.prefs_dirty = true;
}

fn toggle_theme(st: AppState&, ui: kui_ui::Ui&) {
    change_theme(st, if st.dark { ide_state::THEME_LIGHT } else { ide_state::THEME_DARK });
    kui::theme_global_mut().set_mode(if st.dark { kui::ThemeMode.Dark } else { kui::ThemeMode.Light });
    kui::sync_theme_to_ui(ui);
    ui.request_animation_frame();
}

fn hit_test_splitter(st: const AppState&, x: f32, y: f32, lw: f32, lh: f32) -> i32 {
    if st.screen != kense_workspace::SCREEN_WORKSPACE { return RESIZE_NONE; }
    if st.quick_open_visible || st.user_menu_open || st.more_menu_open || st.manage_menu_open ||
       st.settings_mode == ide_state::SETTINGS_MODAL || st.update_popover_open ||
       st.dialog_kind != ide_state::DIALOG_NONE || st.ctx_kind != ide_state::CTX_NONE {
        return RESIZE_NONE;
    }
    let hit_r: f32 = 7.0;
    if st.mode == kense_workspace::MODE_AGENTS {
        if st.agents_sidebar && y >= 40.0 {
            let sx: f32 = 44.0 + st.agents_sidebar_w;
            if abs(x - sx) <= hit_r { return RESIZE_AGENTS_SIDEBAR; }
        }
        return RESIZE_NONE;
    }
    // The IDE exposes one primary sidebar and one bottom panel. The legacy
    // secondary-panel field is intentionally excluded from hit testing.
    let rail_w: f32 = 48.0;
    let gap_w: f32 = if st.layout_density == ide_state::DENSITY_COMPACT { 2.0 } else { 6.0 };
    let edge_pad: f32 = if st.layout_density == ide_state::DENSITY_COMPACT { 0.0 } else { 6.0 };
    let bottom_y: f32 = lh - kense_workspace::status_bar_height(st.status_bar_visible);
    if y < workbench_content_top(st) || y >= bottom_y { return RESIZE_NONE; }
    let spans = st.ide_bottom_panel && ide_state::panel_spans_sidebar(st.panel_align, st.sidebar_on_right);
    let by: f32 = bottom_y - st.ide_bottom_h - gap_w * 0.5;
    // Mirror to rail-relative coordinates. A full-width panel owns the intersection.
    let from_edge: f32 = if st.sidebar_on_right { lw - x } else { x };
    if st.ide_bottom_panel && !st.ide_bottom_maximized {
        let inset: f32 = if st.ide_sidebar && !spans { st.ide_sidebar_w + gap_w } else { 0.0 };
        if from_edge > rail_w + inset + hit_r && from_edge < lw - edge_pad - hit_r && abs(y - by) <= hit_r {
            return RESIZE_IDE_BOTTOM;
        }
    }
    if st.ide_sidebar && (!spans || (!st.ide_bottom_maximized && y < by)) {
        let sx: f32 = rail_w + st.ide_sidebar_w + gap_w * 0.5;
        if abs(from_edge - sx) <= hit_r { return RESIZE_IDE_SIDEBAR; }
    }
    return RESIZE_NONE;
}

// Industry-best-practice border drag-to-resize (7pt hit pad, native EW/NS cursor, symmetric sidebar_on_right,
// velocity fling-to-collapse, formally verified width/height clamping, double-click reset to default).
fn handle_panel_resizing(st: AppState&, ui: kui_ui::Ui&, lw: f32, lh: f32) -> bool {
    var consumed = false;
    let vpw_raw = lw as! i64;
    let vph_raw = lh as! i64;
    let vpw = if vpw_raw < 640 { 640 } else if vpw_raw > 16384 { 16384 } else { vpw_raw };
    let vph = if vph_raw < 240 { 240 } else if vph_raw > 16384 { 16384 } else { vph_raw };
    let rail_w: f32 = 48.0;
    let edge_pad: f32 = if (st.layout_density == ide_state::DENSITY_COMPACT) { 0.0 } else { 6.0 };
    let now_ms = time::monotonic_ns() / 1000000;

    for ev in ui.events {
        match ev.kind {
            MouseMove => {
                if st.resize_target != RESIZE_NONE {
                    let dt = (now_ms - st.splitter_last_ms) as f32;
                    if dt >= 4.0 && dt <= 250.0 {
                        st.splitter_vel_x = ((ev.x - st.splitter_last_x) / dt) * 1000.0;
                        st.splitter_vel_y = ((ev.y - st.splitter_last_y) / dt) * 1000.0;
                    }
                    st.splitter_last_x = ev.x;
                    st.splitter_last_y = ev.y;
                    st.splitter_last_ms = now_ms;
                }
                if st.resize_target == RESIZE_AGENTS_SIDEBAR {
                    let pref = (ev.x - 44.0) as! i64;
                    let cpref = if pref < 0 { 0 } else if pref > 4096 { 4096 } else { pref };
                    st.agents_sidebar_w = kense_workspace::clamp_sidebar_width(cpref, vpw);
                    consumed = true;
                } else if st.resize_target == RESIZE_IDE_SIDEBAR {
                    let pref = if st.sidebar_on_right { ((lw - rail_w) - ev.x) as! i64 } else { (ev.x - rail_w) as! i64 };
                    if pref < 92 {
                        st.ide_sidebar = false;
                        st.resize_target = RESIZE_NONE;
                        st.prefs_dirty = true;
                    } else {
                        let cpref = if pref < 0 { 0 } else if pref > 4096 { 4096 } else { pref };
                        st.ide_sidebar_w = kense_workspace::clamp_sidebar_width(cpref, vpw);
                    }
                    consumed = true;
                } else if st.resize_target == RESIZE_IDE_BOTTOM {
                    let pref = ((lh - kense_workspace::status_bar_height(st.status_bar_visible)) - ev.y) as! i64;
                    if pref < 72 {
                        st.ide_bottom_panel = false;
                        st.resize_target = RESIZE_NONE;
                        st.prefs_dirty = true;
                    } else {
                        let cpref = if pref < 0 { 0 } else if pref > 4096 { 4096 } else { pref };
                        st.ide_bottom_h = kense_workspace::clamp_bottom_panel_height(cpref, vph);
                    }
                    consumed = true;
                } else {
                    let h = hit_test_splitter(st, ev.x, ev.y, lw, lh);
                    if h != st.resize_hover {
                        st.resize_hover = h;
                        consumed = true;
                    }
                }
            },
            MouseDown => {
                if ev.button == 1 {
                    let h = hit_test_splitter(st, ev.x, ev.y, lw, lh);
                    if h != RESIZE_NONE {
                        if ev.clicks >= 2 {
                            if h == RESIZE_AGENTS_SIDEBAR { st.agents_sidebar_w = 256; }
                            else if h == RESIZE_IDE_SIDEBAR { st.ide_sidebar_w = 256; }
                            else if h == RESIZE_IDE_BOTTOM { st.ide_bottom_h = 210; }
                            st.prefs_dirty = true;
                            st.resize_target = RESIZE_NONE;
                        } else {
                            st.resize_target = h;
                            st.resize_hover = h;
                            st.splitter_vel_x = 0.0;
                            st.splitter_vel_y = 0.0;
                            st.splitter_last_x = ev.x;
                            st.splitter_last_y = ev.y;
                            st.splitter_last_ms = now_ms;
                        }
                        consumed = true;
                    }
                }
            },
            MouseUp => {
                if st.resize_target != RESIZE_NONE {
                    // Fling-to-collapse physics (VelocityTracker threshold: 820 px/s toward edge)
                    if st.resize_target == RESIZE_IDE_SIDEBAR && st.ide_sidebar_w <= 200 {
                        let toward_edge = if st.sidebar_on_right { st.splitter_vel_x > 820.0 } else { st.splitter_vel_x < -820.0 };
                        if toward_edge { st.ide_sidebar = false; }
                    } else if st.resize_target == RESIZE_IDE_BOTTOM && st.ide_bottom_h <= 140 && st.splitter_vel_y > 820.0 {
                        st.ide_bottom_panel = false;
                    }
                    st.resize_target = RESIZE_NONE;
                    st.prefs_dirty = true;
                    consumed = true;
                }
            },
            _ => {},
        }
    }

    if !st.headless_mode {
        let active = if st.resize_target != RESIZE_NONE { st.resize_target } else { st.resize_hover };
        if active == RESIZE_IDE_BOTTOM {
            platform_adapter::set_resize_cursor(platform_adapter::CURSOR_NS);
        } else if active != RESIZE_NONE {
            platform_adapter::set_resize_cursor(platform_adapter::CURSOR_EW);
        } else {
            platform_adapter::set_resize_cursor(platform_adapter::CURSOR_DEFAULT);
        }
    }
    return consumed;
}

// Devin-style ActivityBar hover-peek floating sidebar (symmetric for sidebar_on_right!)
fn displayed_primary_view(st: const AppState&) -> i32 {
    return kense_workspace::displayed_view(st.ide_nav, st.preview_nav, st.ide_sidebar, st.sidebar_peek);
}

fn is_primary_input(input_id: i32) -> bool
    ensures search_owned: input_id != INPUT_IDE_SEARCH || result
    ensures editor_independent: input_id != INPUT_EDITOR || !result
    ensures terminal_independent: input_id != INPUT_TERMINAL || !result
{
    return input_id == INPUT_PRIMARY_LIST || input_id == INPUT_IDE_SEARCH || input_id == INPUT_IDE_REPLACE ||
        input_id == INPUT_SEARCH_INCLUDE || input_id == INPUT_SEARCH_EXCLUDE ||
        input_id == INPUT_SCM_COMMIT || input_id == INPUT_BRANCH_NEW ||
        input_id == INPUT_EXPLORER_NEW || input_id == INPUT_EXPLORER_RENAME ||
        input_id == INPUT_EXPLORER_FILTER || input_id == INPUT_EXT_SEARCH || input_id == INPUT_WATCH_EXPR;
}

const RESULT_PAGE_ROWS: i64 = 80;

fn reset_list(st: AppState&) {
    st.list_rows.clear();
    st.list_pos = -1;
    st.list_anchor = -1;
    st.list_reveal = false;
    st.list_from_end = false;
}

fn list_focus(st: AppState&, ui: kui_ui::Ui&) {
    ui.clear_focus();
    st.active_input = INPUT_PRIMARY_LIST;
    st.list_pos = if st.list_rows.len == 0 { -1 } else { 0 };
    st.list_anchor = st.list_pos;
    st.list_reveal = true;
}

fn selected_list_text(st: const AppState&, out: u8[>..]&) -> bool {
    out.clear();
    if !st.ide_sidebar || st.active_input != INPUT_PRIMARY_LIST || has_blocking_overlay(st) ||
        st.list_anchor < 0 || st.list_anchor >= st.list_rows.len ||
        st.list_pos < 0 || st.list_pos >= st.list_rows.len { return false; }
    let first = if st.list_anchor < st.list_pos { st.list_anchor } else { st.list_pos };
    let last = if st.list_anchor > st.list_pos { st.list_anchor } else { st.list_pos };
    for i in first..(last + 1) {
        let row = st.list_rows[i];
        if i > first { out.push('\n'); }
        if st.ide_nav == kense_workspace::IDE_NAV_SEARCH {
            if row < 0 || row >= st.search_hits.len { out.clear(); return false; }
            let hit = st.search_hits[row];
            out.append(hit.file[..]);
            out.push(':');
            format(out, hit.line);
            out.append(": ");
            out.append(hit.preview[..]);
        } else if st.ide_nav == kense_workspace::IDE_NAV_EXPLORER {
            if row < 0 || row >= st.tree_entries.len || st.tree_entries[row].full_path.len == 0 {
                out.clear();
                return false;
            }
            out.append(st.tree_entries[row].full_path[..]);
        } else { out.clear(); return false; }
    }
    return out.len > 0;
}

fn handle_list_key(st: AppState&, ui: kui_ui::Ui&, key: const u8[:], shift: bool) -> bool {
    if !st.ide_sidebar || st.sidebar_peek || has_blocking_overlay(st) { return false; }
    let search = st.ide_nav == kense_workspace::IDE_NAV_SEARCH;
    if !search && st.ide_nav != kense_workspace::IDE_NAV_EXPLORER { return false; }
    if key == "Tab" && !shift && ((search && st.active_input == INPUT_IDE_SEARCH) ||
       (!search && st.active_input == INPUT_EXPLORER_FILTER)) {
        list_focus(st, ui);
        return true;
    }
    if st.active_input != INPUT_PRIMARY_LIST { return false; }
    if key == "Escape" || key == "Tab" {
        st.active_input = if search { INPUT_IDE_SEARCH } else if st.explorer_filter_open { INPUT_EXPLORER_FILTER }
            else if focused_file(st) >= 0 { INPUT_EDITOR } else { INPUT_NONE };
        ui.clear_focus();
        return true;
    }
    let n = st.list_rows.len;
    let valid = st.list_pos >= 0 && st.list_pos < n;
    if key == "Return" || key == "Enter" || key == "Left" || key == "Right" {
        if !valid { return true; }
        let row = st.list_rows[st.list_pos];
        if search {
            if (key == "Return" || key == "Enter") && row >= 0 && row < st.search_hits.len {
                let hit = st.search_hits[row];
                open_search_result(st, hit);
                if focused_file(st) >= 0 { st.active_input = INPUT_EDITOR; }
            }
            return true;
        }
        if row < 0 || row >= st.tree_entries.len { return true; }
        let entry = st.tree_entries[row];
        if key == "Left" && (!entry.is_dir || !entry.expanded) {
            var i = st.list_pos;
            while i > 0 {
                i -= 1;
                let parent = st.list_rows[i];
                if parent >= 0 && parent < st.tree_entries.len && st.tree_entries[parent].depth < entry.depth {
                    st.list_pos = i;
                    st.list_anchor = i;
                    st.list_reveal = true;
                    break;
                }
            }
        } else if key == "Right" && (!entry.is_dir || entry.expanded) {
            if entry.is_dir && st.list_pos + 1 < n {
                let child = st.list_rows[st.list_pos + 1];
                if child >= 0 && child < st.tree_entries.len && st.tree_entries[child].depth > entry.depth {
                    st.list_pos += 1;
                    st.list_anchor = st.list_pos;
                    st.list_reveal = true;
                }
            }
        } else {
            open_file_from_entry(st, row);
            if entry.is_dir {
                st.list_rows.resize(st.list_pos + 1);
                st.list_anchor = st.list_pos;
                st.list_reveal = true;
            } else if entry.full_path.len > 0 && focused_file(st) >= 0 { st.active_input = INPUT_EDITOR; }
        }
        return true;
    }
    if key != "Up" && key != "Down" && key != "Home" && key != "End" && key != "PageUp" && key != "PageDown" { return false; }
    if search && !shift {
        let next = key == "PageDown" || (key == "Down" && (!valid || st.list_pos == n - 1));
        let prev = key == "PageUp" || (key == "Up" && (!valid || st.list_pos == 0));
        let last_page = if st.search_hits.len == 0 { 0 } else { ((st.search_hits.len - 1) / RESULT_PAGE_ROWS) * RESULT_PAGE_ROWS };
        let page = if key == "Home" { 0 } else if key == "End" { last_page }
            else if next && st.search_page < last_page { st.search_page + RESULT_PAGE_ROWS }
            else if prev && st.search_page >= RESULT_PAGE_ROWS { st.search_page - RESULT_PAGE_ROWS } else { st.search_page };
        if page != st.search_page {
            st.search_page = page;
            reset_list(st);
            st.list_from_end = prev || key == "End";
            st.list_reveal = true;
            return true;
        }
    }
    if n == 0 || n > 1000000 { return true; }
    let step = if key == "Home" { -1000000 } else if key == "End" { 1000000 }
        else if key == "PageUp" { -st.list_height } else if key == "PageDown" { st.list_height }
        else if key == "Up" { -1 } else { 1 };
    st.list_pos = kense_workspace::list_move(if valid { st.list_pos } else { -1 }, step, n);
    if !shift || st.list_anchor < 0 { st.list_anchor = st.list_pos; }
    st.list_reveal = true;
    return true;
}

fn activate_primary_view(st: AppState&, requested: i32, toggle: bool) {
    if !kense_workspace::is_valid_ide_nav(requested) { return; }
    let visible = kense_workspace::primary_view_visible(st.ide_nav, requested, st.ide_sidebar, toggle);
    if (!visible || requested != displayed_primary_view(st)) && is_primary_input(st.active_input) {
        st.active_input = if st.active_file_idx >= 0 { INPUT_EDITOR } else { INPUT_NONE };
    }
    if !visible || requested != st.ide_nav { reset_list(st); }
    st.ide_nav = requested;
    st.ide_sidebar = visible;
    st.preview_nav = -1;
    st.sidebar_peek = false;
    st.sidebar_peek_leave_ms = 0;
    if visible && requested == kense_workspace::IDE_NAV_SEARCH { st.active_input = INPUT_IDE_SEARCH; }
    if visible && requested == kense_workspace::IDE_NAV_SCM { refresh_git_status(st); }
}

fn handle_sidebar_peek(st: AppState&, ui: const kui_ui::Ui&, lw: f32, lh: f32, now_ms: i64) -> bool {
    let collapsed = st.screen == kense_workspace::SCREEN_WORKSPACE && st.sidebar_hover_peek &&
                    !st.quick_open_visible && !st.user_menu_open && !st.more_menu_open && !st.manage_menu_open &&
                    st.settings_mode != ide_state::SETTINGS_MODAL && !st.update_popover_open &&
                    st.dialog_kind == ide_state::DIALOG_NONE && st.ctx_kind == ide_state::CTX_NONE &&
                    st.resize_target == RESIZE_NONE &&
                    ((st.mode == kense_workspace::MODE_AGENTS && !st.agents_sidebar) ||
                     (st.mode == kense_workspace::MODE_IDE && !st.ide_sidebar));
    if !collapsed {
        if st.sidebar_peek || st.sidebar_peek_leave_ms != 0 {
            st.sidebar_peek = false;
            st.sidebar_peek_leave_ms = 0;
            return true;
        }
        return false;
    }

    let panel_w_raw = if st.mode == kense_workspace::MODE_AGENTS { st.agents_sidebar_w } else { st.ide_sidebar_w };
    let panel_w = if panel_w_raw < 180 { 180 } else if panel_w_raw > 480 { 480 } else { panel_w_raw };
    let bottom_raw = (if st.mode == kense_workspace::MODE_IDE { lh - kense_workspace::status_bar_height(st.status_bar_visible) } else { lh }) as! i64;
    let bottom_y = if bottom_raw <= 41 { 41 } else if bottom_raw > 16384 { 16384 } else { bottom_raw };
    let rail_px: i64 = if st.mode == kense_workspace::MODE_IDE { 48 } else { 44 };

    var changed = false;
    for ev in ui.events {
        match ev.kind {
            MouseMove => {
                let raw_mx = ev.x as! i64;
                let mx = if st.mode == kense_workspace::MODE_IDE && st.sidebar_on_right {
                    (lw as! i64) - raw_mx
                } else {
                    raw_mx
                };
                let my = ev.y as! i64;
                let inside = kense_workspace::sidebar_peek_zone(mx, my, rail_px, panel_w, 40, bottom_y, st.sidebar_peek);
                if inside {
                    if !st.sidebar_peek {
                        st.preview_nav = -1;
                        st.sidebar_peek = true;
                        changed = true;
                    }
                    st.sidebar_peek_leave_ms = 0;
                } else if st.sidebar_peek && st.sidebar_peek_leave_ms == 0 {
                    st.sidebar_peek_leave_ms = now_ms;
                }
            },
            _ => {},
        }
    }

    if st.sidebar_peek && st.sidebar_peek_leave_ms > 0 && (now_ms - st.sidebar_peek_leave_ms) >= 140 {
        st.sidebar_peek = false;
        st.sidebar_peek_leave_ms = 0;
        changed = true;
    }
    return changed;
}

fn persist_sessions(st: AppState&) {
    if st.headless_mode || st.data_dir.len == 0 { return; }
    let _ = kense_storage::save_sessions_ex(st.data_dir[..], st.sessions[..], st.messages[..], st.msg_arena[..]);
}

fn show_toast(st: AppState&, msg: const u8[:], now_ms: i64) {
    push_notification(st, ide_state::NOTIF_INFO, msg, "", 0, now_ms, 0);
}

fn push_notification(
    st: AppState&,
    severity: i32,
    msg: const u8[:],
    action_label: const u8[:],
    action_kind: i32,
    now_ms: i64,
    ptr_gen: i64 = 0,
) {
    let clock = if now_ms < 0 { 0 } else { now_ms };
    let n = text_buffer::snap_utf8_boundary(msg, 160);
    if n == 0 { return; }
    if severity == ide_state::NOTIF_WARN { log_event(st, ide_state::LOG_WARN, "Warning notification"); }
    if severity == ide_state::NOTIF_ERROR { log_event(st, ide_state::LOG_ERROR, "Error notification"); }
    let an = text_buffer::snap_utf8_boundary(action_label, 32);
    var nt = ide_state::NotifToast {
        id: st.notif_next_id, severity: severity, action_kind: action_kind, created_ms: clock,
        until_ms: ide_state::notification_deadline(clock, if severity >= ide_state::NOTIF_ERROR { 6500 } else { 3600 }),
        spawn_ptr_gen: ptr_gen, ..
    };
    nt.message.append(msg[0..n]);
    if an > 0 { nt.action_label.append(action_label[0..an]); }
    st.toast_text = nt.message;
    st.toast_until_ms = ide_state::notification_deadline(clock, 3000);
    let last = st.notif_history.len - 1;
    if last >= 0 {
        let prev = st.notif_history[last];
        let same = prev.severity == severity && prev.action_kind == action_kind &&
            prev.message[..] == msg && prev.action_label[..] == action_label;
        if ide_state::merge_notification(prev.created_ms, clock, same) {
            nt.id = prev.id;
            st.notif_history[last] = nt;
            for i in st.notif_toasts.len {
                if st.notif_toasts[i].id == prev.id { st.notif_toasts[i] = nt; }
            }
            return;
        }
    }
    if st.notif_history.len >= 20 {
        for i in 1..st.notif_history.len { st.notif_history[i - 1] = st.notif_history[i]; }
        st.notif_history.resize(st.notif_history.len - 1);
    }
    st.notif_next_id += 1;
    st.notif_history.push(nt);
    if !st.notif_open { st.notif_unread += 1; }
    if ide_state::notification_visible(st.notif_dnd, severity) && !st.notif_open {
        if st.notif_toasts.len >= ide_state::MAX_TOAST_STACK {
            for i in 1..st.notif_toasts.len { st.notif_toasts[i - 1] = st.notif_toasts[i]; }
            st.notif_toasts.resize(st.notif_toasts.len - 1);
        }
        st.notif_toasts.push(nt);
    }
}

fn notification_action(st: AppState&, kind: i32) {
    if kind == 1 || kind == 2 {
        st.ide_bottom_panel = true;
        st.ide_bottom_tab = if kind == 1 { BOTTOM_TAB_OUTPUT } else { BOTTOM_TAB_PROBLEMS };
    } else if kind == 3 { open_settings(st, false); }
}

fn report_tool_error(st: AppState&, now_ms: i64) {
    let problems = st.diagnostics.len > 0;
    let msg = if problems {
        if st.zh { "发现诊断问题，已打开底部面板" } else { "Diagnostics found — opened Problems panel" }
    } else { if st.zh { "K 工具执行失败" } else { "K tool failed" } };
    let action = if problems { if st.zh { "问题" } else { "Problems" } }
        else { if st.zh { "输出" } else { "Output" } };
    push_notification(st, ide_state::NOTIF_ERROR, msg, action, if problems { 2 } else { 1 }, now_ms);
}

fn dismiss_notification(st: AppState&, toast_id: i64) {
    var out_i: i64 = 0;
    for i in st.notif_toasts.len {
        if st.notif_toasts[i].id != toast_id {
            if out_i != i { st.notif_toasts[out_i] = st.notif_toasts[i]; }
            out_i += 1;
        }
    }
    st.notif_toasts.resize(out_i);
}

fn open_context_menu(st: AppState&, kind: i32, x: f32, y: f32, target_idx: i64, now_ms: i64) {
    st.ctx_kind = ide_state::clamp_ctx_kind(kind);
    st.ctx_x = x;
    st.ctx_y = y;
    st.ctx_target_idx = target_idx;
    st.ctx_explorer_path.clear();
    if kind == ide_state::CTX_EXPLORER && target_idx >= 0 && target_idx < st.tree_entries.len {
        st.ctx_explorer_path = st.tree_entries[target_idx].full_path;
        st.ctx_explorer_id = local_fs::entry_identity(st.ctx_explorer_path[..]);
    }
    st.ctx_sel = -1;
    st.ctx_confirm_req = false;
    st.ctx_keyboard = false;
    st.ctx_open_ms = now_ms;
    st.explorer_ctx_idx = -1;
    st.tab_ctx_idx = -1;
    st.customize_layout_open = false;
    st.manage_menu_open = false;
    st.status_picker = 0;
}

fn close_context_menu(st: AppState&) {
    st.ctx_kind = ide_state::CTX_NONE;
    st.ctx_target_idx = -1;
    st.ctx_explorer_path.clear();
    st.ctx_sel = -1;
    st.ctx_confirm_req = false;
    st.ctx_keyboard = false;
}

// GitHub Releases Auto-Updater actions
fn request_update_check(st: AppState&, silent: bool, now_ms: i64) {
    if st.auto_update_disabled {
        if !silent { show_toast(st, if st.zh { "本次启动已禁用更新。" } else { "Updates are disabled for this session." }, now_ms); }
        return;
    }
    if st.update_state == release_info::UPD_READY_RESTART { return; }
    if st.update_state == release_info::UPD_CHECKING || st.update_state == release_info::UPD_DOWNLOADING { return; }
    st.update_seq += 1;
    st.update_silent = silent;
    st.update_last_check = now_ms;
    st.update_error.clear();
    if !silent { st.update_state = release_info::UPD_CHECKING; }
    if st.headless_mode || !async_worker::send_update_check(st.workers, st.update_seq) {
        if !silent {
            st.update_state = release_info::UPD_ERROR;
            st.update_error.append(if st.zh { "更新服务暂不可用，请稍后重试。" } else { "Update service unavailable. Try again later." });
        }
    }
}

fn request_update_apply(st: AppState&, now_ms: i64) {
    if !release_info::may_install(st.update_state, st.auto_update_disabled, st.update_release.has_update,
        release_info::compatible_archive(st.update_release.asset_name[..])) { return; }
    st.update_seq += 1;
    st.update_state = release_info::UPD_DOWNLOADING;
    st.update_progress_pct = 5;
    st.update_dl_bytes = 0;
    st.update_total_bytes = st.update_release.asset_size;
    st.update_speed_bps = 0;
    st.update_error.clear();
    let _ = now_ms;
    if !async_worker::send_update_apply(st.workers, st.update_seq, st.update_release) {
        st.update_state = release_info::UPD_ERROR;
        st.update_error.append(if st.zh { "无法开始下载，请重试。" } else { "Could not start download. Try again." });
    }
}

fn restart_busy(st: const AppState&) -> bool {
    if st.k_tool_running || st.debug_toolbar_active || st.test_running || st.ws_git_busy ||
       st.ext_installing_id.len > 0 || st.auto_save_in_progress { return true; }
    for i in st.term_sessions.len { if st.term_sessions[i].alive { return true; } }
    return false;
}

fn restart_dirty(st: const AppState&) -> bool {
    if st.editor_buf.dirty { return true; }
    for i in st.open_files.len { if file_dirty(st, i) { return true; } }
    return false;
}

fn cancel_restart(st: AppState&) {
    st.restart_pending = false;
    st.restart_idle_since = -1;
    st.restart_target.clear();
}

fn commit_restart(st: AppState&, now_ms: i64) -> bool {
    var current = user_profiles::Profile { .. };
    if !user_profiles::selected(current) || current.id[..] != st.profile.id[..] {
        show_toast(st, if st.zh { "配置档案已更改，已取消重启" } else { "The selected profile changed. Restart cancelled." }, now_ms);
        return false;
    }
    let project_pending = st.workspace_prefs_dirty;
    st.prefs_dirty = true;
    if !write_dirty_preferences(st, false) {
        st.workspace_prefs_dirty = project_pending;
        st.prefs_dirty = true;
        return false;
    }
    // Project settings and the personal last-folder record have independent writes.
    if project_pending {
        st.prefs_dirty = true;
        if !write_dirty_preferences(st, false) { st.prefs_dirty = true; return false; }
    }
    if !write_workspace_state(st) {
        st.workspace_dirty = true;
        show_toast(st, if st.zh { "无法保存工作区，已取消重启" } else { "Cannot save workspace. Restart cancelled." }, now_ms);
        return false;
    }
    let child = updater::relaunch_installed(st.update_installed[..], st.update_is_app);
    if child < 0 {
        show_toast(st, if st.zh { "重启新版本失败，请手动重新打开 KStudio" } else { "Failed to relaunch new KStudio build" }, now_ms);
        return false;
    }
    st.restart_child = child;
    st.quit_confirmed = true;
    return true;
}

fn advance_restart(st: AppState&, immediate: bool, activity: bool, now_ms: i64) -> bool {
    if !st.restart_pending || now_ms < 0 { return false; }
    let current = st.update_state == release_info::UPD_READY_RESTART && st.update_installed.len > 0 &&
        st.restart_seq == st.update_seq && st.restart_target[..] == st.update_installed[..] &&
        st.restart_bundle == st.update_is_app;
    let blocked = st.dialog_kind != ide_state::DIALOG_NONE || st.profile_switch || st.quit_confirmed ||
        st.restart_child >= 0 || st.auto_update_disabled || st.headless_mode;
    let busy = restart_busy(st);
    let dirty = restart_dirty(st);
    if busy || activity || now_ms < st.restart_idle_since { st.restart_idle_since = -1; }
    else if st.restart_idle_since < 0 { st.restart_idle_since = now_ms; }
    let quiet = immediate || window_lifecycle::idle_elapsed(st.restart_idle_since, now_ms);
    let action = window_lifecycle::restart_action(st.restart_pending, current, dirty, blocked, busy, quiet);
    if action == window_lifecycle::RESTART_WAIT { return false; }
    cancel_restart(st);
    if action == window_lifecycle::RESTART_CANCEL {
        show_toast(st, if dirty {
            if st.zh { "请先保存更改，已取消重启" } else { "Save your changes before restarting." }
        } else { if st.zh { "已取消重启" } else { "Restart cancelled." } }, now_ms);
        return false;
    }
    return commit_restart(st, now_ms);
}

fn relaunch_after_update(st: AppState&, now_ms: i64) -> bool {
    if st.restart_pending {
        cancel_restart(st);
        show_toast(st, if st.zh { "已取消重启" } else { "Restart cancelled." }, now_ms);
        return false;
    }
    if st.update_state != release_info::UPD_READY_RESTART || st.update_installed.len == 0 ||
       st.restart_child >= 0 || now_ms < 0 { return false; }
    if restart_busy(st) && !st.restart_idle_offered {
        show_toast(st, if st.zh { "仍有活动任务，请选择空闲后重启" } else { "Tasks are active. Choose Restart When Idle." }, now_ms);
        return false;
    }
    st.restart_pending = true;
    st.restart_seq = st.update_seq;
    st.restart_bundle = st.update_is_app;
    st.restart_target = st.update_installed;
    let started = advance_restart(st, !st.restart_idle_offered, false, now_ms);
    if st.restart_pending {
        show_toast(st, if st.zh { "任务和终端结束并空闲 5 秒后重启，可在更新菜单取消" } else { "Restarting after tasks and terminals end and 5 seconds of inactivity. Cancel in Updates." }, now_ms);
    }
    return started;
}

// Poll background worker channels (returns true if UI state changed)
fn receive_extension_progress(st: AppState&, ev: exthost_bridge::ExtHostProgressEv, now_ms: i64) {
    if ev.ticket <= 0 || ev.id <= 0 { return; }
    for i in st.ext_progress.len {
        let old = st.ext_progress[i];
        if old.ticket != ev.ticket || old.id != ev.id { continue; }
        if ev.active {
            st.ext_progress[i] = ev;
            st.ext_progress[i].cancel_requested = old.cancel_requested || ev.cancel_requested;
        } else {
            for j in (i + 1)..st.ext_progress.len { st.ext_progress[j - 1] = st.ext_progress[j]; }
            st.ext_progress.resize(st.ext_progress.len - 1);
            if !ev.ok && !ev.cancelled && ev.error.len > 0 {
                push_notification(st, ide_state::NOTIF_ERROR, ev.error[..], "", 0, now_ms);
            }
        }
        return;
    }
    if ev.active && st.ext_progress.len < 64 { st.ext_progress.push(ev); }
}

fn request_progress_cancel(st: AppState&, idx: i64) -> bool {
    if idx < 0 || idx >= st.ext_progress.len { return false; }
    let ev = st.ext_progress[idx];
    if !ide_state::can_cancel_progress(ev.id, ev.active, ev.cancellable, ev.cancel_requested) { return false; }
    if !async_worker::send_progress_cancel(st.workers, ev.id, ev.ticket) { return false; }
    st.ext_progress[idx].cancel_requested = true;
    return true;
}

fn refresh_inspections(st: AppState&) {
    if st.lsp_state == lsp_protocol::LSP_READY && st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len {
        st.lsp_change_pending = true;
        st.lsp_change_due_ms = 0;
    }
}

fn apply_inspections(st: const AppState&, items: lsp_client::LspDiagnostic[>..]&) {
    if st.inspection_profile.len == 0 { return; }
    var kept: i64 = 0;
    for i in items.len {
        let level = profile_catalog::inspect(st.catalog, st.inspection_profile[..], items[i].code[..], items[i].severity);
        if level != 0 {
            if kept != i { items[kept] = items[i]; }
            items[kept].severity = level;
            kept += 1;
        }
    }
    while items.len > kept { let _ = items.pop(); }
}

fn poll_workers(st: AppState&, now_ms: i64) -> bool {
    var changed = false;

    // Document deadlines and edits use the same monotonic clock, independent
    // of the window's frame clock. A closed tab takes its deadline with it.
    if st.auto_save && !st.auto_save_in_progress {
        let clock_ms = time::monotonic_ns() / 1000000;
        if st.scheduled_delay_ms != st.auto_save_delay_ms || document_store::auto_save_due(true, clock_ms, st.auto_save_due_ms) {
            st.scheduled_delay_ms = st.auto_save_delay_ms;
            st.auto_save_due_ms = -1;
            for idx in st.open_files.len {
                let due = document_store::auto_save_deadline(st.open_files[idx].edited_ms, st.auto_save_delay_ms);
                if due < 0 { continue; }
                if due > clock_ms {
                    if st.auto_save_due_ms < 0 || due < st.auto_save_due_ms { st.auto_save_due_ms = due; }
                    continue;
                }
                st.open_files[idx].edited_ms = -1;
                let tab = st.open_files[idx];
                if !tab.dirty || tab.full_path.len == 0 || tab.read_only || tab.binary { continue; }
                let mode = stat_mode(tab.full_path[..], false);
                let writable = stat_kind(tab.full_path[..], false) == 1 && mode >= 0 && (mode & 146) != 0;
                if document_store::can_auto_save(tab.dirty, true, true, writable, tab.disk_digest.len == 64, unchanged_on_disk(tab)) {
                    st.auto_save_in_progress = true;
                    let _ = save_document(st, idx, now_ms);
                    st.auto_save_in_progress = false;
                    changed = true;
                    // Recompute after a save, which may itself reload settings.
                    st.scheduled_delay_ms = -1;
                    break;
                }
            }
        }
    }

    if !st.headless_mode && st.auto_check_updates && !st.auto_update_disabled && st.workers.started && st.screen == kense_workspace::SCREEN_WORKSPACE {
        if st.update_state != release_info::UPD_CHECKING && st.update_state != release_info::UPD_DOWNLOADING && st.update_state != release_info::UPD_READY_RESTART {
            if st.update_last_check == 0 || (now_ms - st.update_last_check) >= 14400000 {
                request_update_check(st, true, now_ms);
            }
        }
    }

    // Debounced async workspace search dispatch (120ms debounce, zero UI-thread stall!)
    if st.search_pending && now_ms >= st.search_due_ms {
        st.search_pending = false;
        dispatch_ide_search_now(st);
    }

    // Debounced live LSP didChange sync (180ms debounce — zero UI hitching!)
    if st.lsp_change_pending && now_ms >= st.lsp_change_due_ms {
        st.lsp_change_pending = false;
        let _ = send_lsp_did_change_active(st);
    }

    // Debounced live background `k check` on `.k` edit/save (fallback when LSP not active)
    if workspace_can_run(st) && st.auto_check_pending && now_ms >= st.auto_check_due_ms && !st.k_tool_running {
        st.auto_check_pending = false;
        if st.lsp_state != lsp_protocol::LSP_READY &&
           st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len &&
           ends_with(st.open_files[st.active_file_idx].name[..], ".k") &&
           st.workers.started && !st.headless_mode {
            st.tool_seq += 1;
            st.k_tool_running = true;
            st.auto_check_silent = true;
            let fpath = st.open_files[st.active_file_idx].full_path[..];
            let cwd = if st.folder_open && st.folder_path.len > 0 { st.folder_path[..] } else { "." };
            if !async_worker::send_k_tool(st.workers, st.tool_seq, k_tools::KTOOL_CHECK, fpath, cwd) {
                st.k_tool_running = false;
                st.auto_check_silent = false;
            }
        }
    }

    // Periodic non-blocking file watcher check (every 1500ms off UI thread, including active file mtime/size!)
    if !st.headless_mode && st.workers.started && st.folder_open && st.folder_path.len > 0 &&
       st.mode == kense_workspace::MODE_IDE && (now_ms - st.last_watch_ms) >= 1500 {
        st.last_watch_ms = now_ms;
        let act_fp = if st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len {
            st.open_files[st.active_file_idx].full_path[..]
        } else { "" };
        let seq = document_store::next_identity(st.ws_watch_seq);
        if async_worker::send_ws_watch_tick(st.workers, seq, st.folder_path[..], act_fp, st.tree_signature, st.tree_entries[..], workspace_request_root_id(st), st.workspace_root_epoch) {
            st.ws_watch_seq = seq;
        }
    }

    var uresp = async_worker::UpdateResp { .. };
    while async_worker::poll_update(st.workers, uresp) {
        if uresp.seq != st.update_seq { continue; }
        changed = true;
        if uresp.kind == async_worker::RESP_UPDATE_CHECK {
            st.update_release = uresp.release;
            st.update_state = release_info::state_after_check(
                uresp.ok, uresp.release.has_update, st.update_silent, st.update_state,
            );
            if !uresp.ok {
                cpy256(st.update_error, uresp.err[..]);
                if st.update_silent {
                    // Retry silently in 5 minutes
                    st.update_last_check = now_ms - 14100000;
                }
            } else if uresp.release.has_update {
                var msg: u8[>..] = [];
                msg.append(if st.zh { "发现新版本 KStudio v" } else { "New KStudio release v" });
                msg.append(uresp.release.latest_version[..]);
                show_toast(st, msg[..], now_ms);
            }
        } else if uresp.kind == async_worker::RESP_UPDATE_PROGRESS {
            st.update_progress_pct = uresp.progress_pct;
            st.update_dl_bytes = uresp.downloaded_bytes;
            st.update_total_bytes = uresp.total_bytes;
            st.update_speed_bps = uresp.speed_bps;
        } else if uresp.kind == async_worker::RESP_UPDATE_APPLY {
            st.update_state = release_info::state_after_apply(uresp.ok && uresp.apply.ok);
            if uresp.ok && uresp.apply.ok {
                updater::cpy512(st.update_installed, uresp.apply.installed_path[..]);
                st.update_is_app = uresp.apply.is_app_bundle;
                show_toast(st, if st.zh { "更新已校验并安装，点击「立即重启」生效" } else { "Update verified & installed. Click Restart Now." }, now_ms);
            } else {
                cpy256(st.update_error, uresp.err[..]);
                show_toast(st, if st.zh { "更新失败（已自动回滚）" } else { "Update failed (rolled back safely)" }, now_ms);
            }
        }
    }

    var aresp = async_worker::AgentResp { .. };
    while async_worker::poll_agent(st.workers, aresp) {
        changed = true;
        if aresp.kind == async_worker::ARESP_AUTO_DONE {
            if aresp.auto_idx >= 0 && aresp.auto_idx < st.automations.len {
                let ai: i64 = aresp.auto_idx;
                st.automations[ai].last_status = if aresp.ok { 2 } else { 3 };
                st.automations[ai].last_output.clear();
                let n = if aresp.chunk.len > 256 { 256 } else { aresp.chunk.len };
                if n > 0 { st.automations[ai].last_output.append(aresp.chunk[0..n]); }
            }
            show_toast(st, if aresp.ok {
                if st.zh { "自动化任务执行成功" } else { "Automation succeeded" }
            } else {
                if st.zh { "自动化任务执行失败" } else { "Automation failed" }
            }, now_ms);
            continue;
        }
        if aresp.seq != st.agent_stream_seq { continue; }
        if aresp.kind == async_worker::ARESP_DELTA {
            st.agent_phase = agent_state::next_agent_phase(st.agent_phase, agent_state::AEV_DELTA);
            if st.agent_stream_msg_idx >= 0 && st.agent_stream_msg_idx < st.messages.len {
                append_msg_text(st, st.agent_stream_msg_idx, aresp.chunk[..]);
            }
        } else if aresp.kind == async_worker::ARESP_TOOL {
            st.agent_phase = agent_state::next_agent_phase(st.agent_phase, agent_state::AEV_TOOL);
            var tev = agent_state::AgentToolEvent {
                session_id: aresp.session_id,
                msg_idx: st.agent_stream_msg_idx,
                status: agent_state::clamp_tool_status(aresp.tool_status),
                ..
            };
            if aresp.tool_name.len > 0 { tev.name.append(aresp.tool_name[..]); }
            if aresp.tool_target.len > 0 { tev.target.append(aresp.tool_target[..]); }
            if st.agent_tools.len >= 64 { st.agent_tools.clear(); }
            st.agent_tools.push(tev);
        } else if aresp.kind == async_worker::ARESP_SESSION_ID {
            for si in st.sessions.len {
                if st.sessions[si].id == aresp.session_id {
                    st.sessions[si].cli_session_id.clear();
                    let sn = if aresp.chunk.len > 128 { 128 } else { aresp.chunk.len };
                    if sn > 0 { st.sessions[si].cli_session_id.append(aresp.chunk[0..sn]); }
                    break;
                }
            }
        } else if aresp.kind == async_worker::ARESP_DONE {
            st.agent_running = false;
            st.agent_phase = agent_state::next_agent_phase(st.agent_phase, agent_state::AEV_DONE);
            for si in st.sessions.len {
                if st.sessions[si].id == aresp.session_id {
                    st.sessions[si].status.clear(); st.sessions[si].status.append("Done");
                    break;
                }
            }
            persist_sessions(st);
        } else if aresp.kind == async_worker::ARESP_ERR {
            st.agent_running = false;
            let was_cancel = aresp.chunk[..] == "cancelled";
            st.agent_phase = agent_state::next_agent_phase(st.agent_phase, if was_cancel { agent_state::AEV_CANCEL } else { agent_state::AEV_ERROR });
            if st.agent_stream_msg_idx >= 0 && st.agent_stream_msg_idx < st.messages.len {
                if was_cancel {
                    append_msg_text(st, st.agent_stream_msg_idx, if st.zh { "\n[已停止生成]" } else { "\n[Stopped]" });
                } else if aresp.chunk.len > 0 {
                    append_msg_text(st, st.agent_stream_msg_idx, "\n[Error] ");
                    append_msg_text(st, st.agent_stream_msg_idx, aresp.chunk[..]);
                }
            }
            for si in st.sessions.len {
                if st.sessions[si].id == aresp.session_id {
                    st.sessions[si].status.clear();
                    st.sessions[si].status.append(if was_cancel { "Stopped" } else { "Error" });
                    break;
                }
            }
            persist_sessions(st);
        }
    }

    var tresp = async_worker::ToolResp { .. };
    while async_worker::poll_tool(st.workers, tresp) {
        changed = true;
        if tresp.kind == async_worker::TRESP_K_TOOL {
            st.k_tool_running = false;
            log_tool_result(st, tresp.ok);
            var full_out: u8[>..] = [];
            async_worker::read_tool_full_output(tresp, full_out);
            st.k_tool_output.clear();
            let n = text_buffer::snap_utf8_boundary(full_out[..], 65536);
            if n > 0 { st.k_tool_output.append(full_out[0..n]); }
            k_tools::parse_diagnostics(full_out[..], st.diagnostics);
            if st.run_history.len > 0 && !st.auto_check_silent {
                let last_rh = st.run_history.len - 1;
                st.run_history[last_rh].ok = tresp.ok;
                st.run_history[last_rh].exit_code = tresp.exit_code;
                st.run_history[last_rh].elapsed_ms = tresp.elapsed_ms;
            }
            if !st.auto_check_silent {
                st.ide_bottom_panel = true;
                st.ide_bottom_tab = if st.diagnostics.len > 0 { BOTTOM_TAB_PROBLEMS } else { BOTTOM_TAB_OUTPUT };
                if tresp.ok {
                    show_toast(st, if st.zh { "K 工具检查通过" } else { "K tool check passed" }, now_ms);
                } else { report_tool_error(st, now_ms); }
            }
            st.auto_check_silent = false;
        } else if tresp.kind == async_worker::TRESP_AGENT_RUN {
            st.agent_running = false;
            var amsg = kense_workspace::ChatMessage {
                session_id: tresp.session_id,
                role: kense_workspace::ROLE_ASSISTANT,
                ..
            };
            let meta_name = skills_catalog::harness_name(tresp.harness_idx);
            amsg.meta.append(meta_name);
            if tresp.ok && tresp.output.len > 0 {
                let n = if tresp.output.len > 512 { 512 } else { tresp.output.len };
                amsg.content.append(tresp.output[0..n]);
            } else {
                build_local_reply(st, tresp.harness_idx, amsg.content);
            }
            st.messages.push(amsg);
            for si in st.sessions.len {
                if st.sessions[si].id == tresp.session_id {
                    st.sessions[si].msg_count += 1;
                    break;
                }
            }
            persist_sessions(st);
        } else if tresp.kind == async_worker::TRESP_RUN_TESTS {
            st.test_running = false;
            st.test_last_elapsed_ms = tresp.elapsed_ms;
            var full_out: u8[>..] = [];
            async_worker::read_tool_full_output(tresp, full_out);
            st.test_last_output.clear();
            let n = if full_out.len > 32768 { 32768 } else { full_out.len };
            if n > 0 { st.test_last_output.append(full_out[0..n]); }
            let target_idx = tresp.harness_idx;
            let new_st = if tresp.ok { testing_state::TEST_PASSED } else { testing_state::TEST_FAILED };
            if target_idx >= 0 && target_idx < st.test_items.len {
                st.test_items[target_idx].status = new_st;
                st.test_items[target_idx].duration_ms = tresp.elapsed_ms;
                if !tresp.ok && tresp.output.len > 0 {
                    st.test_items[target_idx].message.clear();
                    let mn = if tresp.output.len > 128 { 128 } else { tresp.output.len };
                    st.test_items[target_idx].message.append(tresp.output[0..mn]);
                } else {
                    st.test_items[target_idx].message.clear();
                }
                for ti in st.test_items.len {
                    if st.test_items[ti].parent_idx == target_idx {
                        st.test_items[ti].status = new_st;
                        st.test_items[ti].duration_ms = tresp.elapsed_ms;
                    }
                }
            } else {
                for ti in st.test_items.len {
                    st.test_items[ti].status = new_st;
                    st.test_items[ti].duration_ms = tresp.elapsed_ms;
                }
            }
            show_toast(st, if tresp.ok {
                if st.zh { "测试全部通过" } else { "Tests passed" }
            } else {
                if st.zh { "存在失败测试，请查看测试面板" } else { "Tests failed — check Testing panel" }
            }, now_ms);
        }
    }

    var wresp = async_worker::WsResp { .. };
    var wdata = async_worker::WorkspaceData { .. };
    while async_worker::poll_ws(st.workers, wresp, wdata) {
        changed = true;
        // A sequence alone is insufficient when two workspace roots share a
        // worker channel. Reject responses from a previous root epoch before
        // applying any Git, search, picker or watcher payload.
        if !workspace_roots::response_identity_current(workspace_request_root_id(st), st.workspace_root_epoch,
                wresp.root_id, wresp.root_epoch) { continue; }
        if wresp.kind == async_worker::WRESP_HARNESS_SCAN {
            st.installed_harnesses = wresp.harnesses;
        } else if wresp.kind == async_worker::WRESP_GIT_REFRESH {
            if wresp.seq != st.ws_git_seq { continue; }
            st.ws_git_busy = false;
            st.git_is_repo = wresp.is_repo;
            st.git_ahead = wresp.ahead;
            st.git_behind = wresp.behind;
            st.git_branch.clear();
            st.git_branch.append(wresp.branch[..]);
            st.git_changes.clear();
            let ch .= wdata.changes;
            for i in ch.len { st.git_changes.push(ch[i]); }
            st.git_branches.clear();
            let br .= wdata.branches;
            for i in br.len { st.git_branches.push(br[i]); }
            st.git_commits.clear();
            let cm .= wdata.commits;
            for i in cm.len { st.git_commits.push(cm[i]); }
            let tl .= wdata.timeline;
            st.timeline_commits.clear();
            if tl.len > 0 {
                for i in tl.len { st.timeline_commits.push(tl[i]); }
            }
            let gm .= wdata.gutter;
            st.editor_gutter_marks.clear();
            if gm.len > 0 {
                for i in gm.len { st.editor_gutter_marks.push(gm[i]); }
            }
        } else if wresp.kind == async_worker::WRESP_GIT_ACTION {
            if wresp.seq != st.ws_git_seq { continue; }
            st.ws_git_busy = false;
            st.git_is_repo = wresp.is_repo;
            st.git_ahead = wresp.ahead;
            st.git_behind = wresp.behind;
            st.git_branch.clear();
            st.git_branch.append(wresp.branch[..]);
            st.git_changes.clear();
            let ch .= wdata.changes;
            for i in ch.len { st.git_changes.push(ch[i]); }
            st.git_branches.clear();
            let br .= wdata.branches;
            for i in br.len { st.git_branches.push(br[i]); }
            st.git_commits.clear();
            let cm .= wdata.commits;
            for i in cm.len { st.git_commits.push(cm[i]); }
            if wresp.msg.len > 0 {
                st.git_output_log.clear();
                st.git_output_log.append(wresp.msg[..]);
            }
            if wresp.sub_kind == async_worker::GIT_ACT_PULL {
                show_toast(st, if wresp.ok { if st.zh { "拉取完成" } else { "Git pull complete" } } else { if st.zh { "拉取失败" } else { "Git pull failed" } }, now_ms);
            } else if wresp.sub_kind == async_worker::GIT_ACT_PUSH {
                show_toast(st, if wresp.ok { if st.zh { "推送完成" } else { "Git push complete" } } else { if st.zh { "推送失败" } else { "Git push failed" } }, now_ms);
            } else if wresp.sub_kind == async_worker::GIT_ACT_FETCH {
                show_toast(st, if wresp.ok { if st.zh { "已拉取远程更新 (Fetch)" } else { "Git fetch complete" } } else { if st.zh { "Fetch 失败" } else { "Git fetch failed" } }, now_ms);
            } else if wresp.sub_kind == async_worker::GIT_ACT_STASH_PUSH {
                show_toast(st, if wresp.ok { if st.zh { "已储藏更改 (Stash)" } else { "Stashed working changes" } } else { if st.zh { "储藏失败" } else { "Git stash failed" } }, now_ms);
            } else if wresp.sub_kind == async_worker::GIT_ACT_STASH_POP {
                show_toast(st, if wresp.ok { if st.zh { "已恢复储藏 (Stash Pop)" } else { "Popped stashed changes" } } else { if st.zh { "恢复储藏失败" } else { "Git stash pop failed" } }, now_ms);
            } else if wresp.sub_kind == async_worker::GIT_ACT_COMMIT {
                if wresp.ok {
                    if st.submitted_commit[..] == st.scm_commit_msg[..] { st.scm_commit_msg.clear(); }
                    refresh_active_outline_and_timeline(st);
                    show_toast(st, if wresp.push_failed { if st.zh { "已本地提交，但推送失败" } else { "Committed locally. Push failed." } }
                               else { if st.zh { "提交成功" } else { "Committed changes" } }, now_ms);
                } else {
                    show_toast(st, if wresp.msg.len > 0 { wresp.msg[..] } else { if st.zh { "提交失败（请先暂存文件并填写说明）" } else { "Commit failed (stage files & enter message)" } }, now_ms);
                }
            } else if wresp.sub_kind == async_worker::GIT_ACT_AMEND {
                if wresp.ok {
                    if st.submitted_commit[..] == st.scm_commit_msg[..] { st.scm_commit_msg.clear(); }
                    refresh_active_outline_and_timeline(st);
                    show_toast(st, if st.zh { "已修补上次提交" } else { "Amended last commit" }, now_ms);
                } else {
                    show_toast(st, if wresp.msg.len > 0 { wresp.msg[..] } else { if st.zh { "修补提交失败" } else { "Git amend failed" } }, now_ms);
                }
            } else if wresp.sub_kind == async_worker::GIT_ACT_DISCARD {
                if wresp.ok && st.active_file_idx >= 0 && !st.open_files[st.active_file_idx].dirty {
                    load_active_file_into_editor(st);
                }
                show_toast(st, if wresp.ok { if st.zh { "已放弃更改" } else { "Discarded changes" } } else { if st.zh { "放弃更改失败" } else { "Discard failed" } }, now_ms);
            }
        } else if wresp.kind == async_worker::WRESP_FILE_PICKER {
            if wresp.seq != st.picker_seq { continue; }
            st.picker_status = wresp.search_status;
            st.picker_hits.clear();
            st.picker_hits.append(wdata.hits[..]);
        } else if wresp.kind == async_worker::WRESP_SEARCH {
            if wresp.seq != st.ws_search_seq || !search_scope_current(st) { continue; }
            if st.ide_nav == kense_workspace::IDE_NAV_SEARCH { reset_list(st); }
            st.search_hits.clear();
            st.search_status = wresp.search_status;
            st.search_page = 0;
            if wresp.ok && st.search_status == k_tools::SEARCH_OK {
                st.search_hits.append(wdata.hits[..]);
            }
        } else if wresp.kind == async_worker::WRESP_WATCH_TICK {
            if wresp.seq != st.ws_watch_seq { continue; }
            if wresp.tree_changed || (wresp.watch_sig != 0 && st.last_watch_sig != 0 && wresp.watch_sig != st.last_watch_sig) {
                refresh_explorer(st);
                refresh_git_status(st);
                // Auto-reload active clean file if modified externally on disk
                if st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len &&
                   !st.open_files[st.active_file_idx].dirty && !st.editor_buf.dirty && !st.active_file_binary {
                    let cur_fp = st.open_files[st.active_file_idx].full_path[..];
                    var disk_raw: u8[>..] = [];
                    if cur_fp.len > 0 && os::read_file(cur_fp, disk_raw) {
                        var mem_raw: u8[>..] = [];
                        text_buffer::serialize_text(st.editor_buf, mem_raw);
                        if disk_raw[..] != mem_raw[..] {
                            let changed_path = copy(st.open_files[st.active_file_idx].full_path);
                            load_active_file_into_editor(st);
                            reload_saved_settings(st, changed_path[..], false);
                        }
                    }
                }
            }
            st.last_watch_sig = wresp.watch_sig;
        }
    }

    // Poll persistent Multi-Language LSP 3.17 responses & async publishDiagnostics
    var lresp = async_worker::LspResp { .. };
    while async_worker::poll_lsp(st.workers, lresp) {
        changed = true;
        if !lsp_response_current(st.lsp_bound_lang, st.lsp_bound_seq, lresp.lang_id, lresp.seq) { continue; }
        log_event(st, ide_state::LOG_TRACE, "Language service reply");
        if lresp.kind == async_worker::LRESP_STATUS {
            st.lsp_state = lresp.lsp_state;
            st.supports_document_links = lresp.ok && lresp.document_links && st.lsp_state == lsp_protocol::LSP_READY;
            if st.lsp_state != lsp_protocol::LSP_READY { st.navigation_request.seq = 0; }
            st.supports_code_actions = lresp.ok && lresp.code_actions && st.lsp_state == lsp_protocol::LSP_READY;
            if !st.supports_code_actions { cancel_code_actions(st); }
        }
        if lresp.server_name.len > 0 {
            st.lsp_server_name.clear();
            st.lsp_server_name.append(lresp.server_name[..]);
        }
        if lresp.kind == async_worker::LRESP_DIAGNOSTICS {
            let src_d .= async_worker::lsp_diags_mut(lresp.slot);
            apply_inspections(st, src_d);
            let act_fp = if st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len {
                st.open_files[st.active_file_idx].full_path[..]
            } else { "" };
            // Only overwrite active editor squiggles when diagnostic URI matches the active file!
            if act_fp.len > 0 && (lresp.path.len == 0 || lresp.path[..] == act_fp) {
                st.lsp_diags.clear();
                for i in src_d.len { st.lsp_diags.push(src_d[i]); }
            }
            // Also mirror into workspace Problems list
            var rel: u8[..256] = "";
            if st.folder_open && st.folder_path.len > 0 && starts_with(lresp.path[..], st.folder_path[..]) && lresp.path.len > st.folder_path.len + 1 {
                cpy256(rel, lresp.path[st.folder_path.len + 1..lresp.path.len]);
            } else {
                cpy256(rel, lresp.path[..]);
            }
            var kept: k_tools::DiagnosticItem[>..] = [];
            for i in st.diagnostics.len {
                if st.diagnostics[i].file[..] != rel[..] { kept.push(st.diagnostics[i]); }
            }
            st.diagnostics.clear();
            for i in kept.len { st.diagnostics.push(kept[i]); }
            for i in src_d.len {
                var di = k_tools::DiagnosticItem {
                    line: src_d[i].line + 1,
                    severity: if src_d[i].severity == 1 { 2 } else if src_d[i].severity == 2 { 1 } else { 0 },
                    ..
                };
                k_tools::cpy128(di.file, rel[..]);
                let mn = if src_d[i].message.len > 256 { 256 } else { src_d[i].message.len };
                if mn > 0 { di.message.append(src_d[i].message[0..mn]); }
                st.diagnostics.push(di);
            }
        } else if lresp.kind == async_worker::LRESP_HOVER {
            if !editor_request_current(st, st.hover_request, lresp.seq, false) { continue; }
            if st.hover_enabled && lresp.ok && lresp.text.len > 0 {
                st.lsp_hover_open = true;
                st.lsp_hover_line = lresp.line;
                st.lsp_hover_col = lresp.col_u16;
                st.lsp_hover_text.clear();
                st.lsp_hover_text.append(lresp.text[..]);
            } else {
                st.lsp_hover_open = false;
            }
        } else if lresp.kind == async_worker::LRESP_DOCUMENT_LINK {
            if !consume_navigation_reply(st, lresp.seq) { continue; }
            if lresp.ok && st.supports_document_links && lresp.link_target.len > 0 {
                let _ = open_resource_link(st, lresp.link_target[..], 0, 0, now_ms);
            } else {
                show_toast(st, if st.zh { "无法解析文档链接" } else { "Could not resolve document link" }, now_ms);
            }
        } else if lresp.kind == async_worker::LRESP_DEFINITION {
            if !consume_navigation_reply(st, lresp.seq) { continue; }
            if lresp.ok && lresp.path.len > 0 {
                open_file_by_full_path(st, lresp.path[..], file_basename(lresp.path[..]));
                let ln = text_buffer::clamp_line(lresp.line, st.editor_buf.lines.len);
                st.editor_buf.cursor_line = ln;
                st.editor_buf.cursor_col = lsp_protocol::utf16_col_to_utf8(text_buffer::line_text(st.editor_buf, ln), lresp.col_u16);
                st.editor_scroll_line = text_buffer::clamp_scroll_top(ln - 6, st.editor_buf.lines.len, 24);
                record_nav_location(st);
            }
        } else if lresp.kind == async_worker::LRESP_REFERENCES || lresp.kind == async_worker::LRESP_CALL_HIERARCHY || lresp.kind == async_worker::LRESP_TYPE_HIERARCHY {
            if !editor_request_current(st, st.reference_request, lresp.seq, true) {
                if st.reference_request.seq == lresp.seq { st.reference_request.seq = 0; }
                continue;
            }
            st.reference_request.seq = 0;
            st.ref_peek_hits.clear();
            st.ref_peek_sel = 0;
            if lresp.ok {
                let locs .= async_worker::lsp_locs_mut(lresp.slot);
                if locs.len > 0 {
                    var cached_path: u8[..256] = "";
                    var cached_raw: u8[>..] = [];
                    let cur_fp = if st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len {
                        st.open_files[st.active_file_idx].full_path[..]
                    } else { "" };
                    for i in locs.len {
                        if !path_within_workspace(st.folder_path[..], locs[i].path[..]) ||
                           !lsp_protocol::reference_line_fits(locs[i].line) { continue; }
                        if locs[i].path[..] == cur_fp && locs[i].line >= st.editor_buf.lines.len { continue; }
                        var h = k_tools::SearchHit { line: locs[i].line + 1, .. };
                        let base = if ends_with(st.folder_path[..], "/") { st.folder_path.len } else { st.folder_path.len + 1 };
                        if base >= locs[i].path.len { continue; }
                        let psrc = locs[i].path[base..locs[i].path.len];
                        let pn = if psrc.len > 512 { 512 } else { psrc.len };
                        if pn > 0 { h.file.append(psrc[0..pn]); }
                        // Populate real line preview from active buffer or cached file read
                        if cur_fp.len > 0 && locs[i].path[..] == cur_fp && locs[i].line >= 0 && locs[i].line < st.editor_buf.lines.len {
                            let pl = trim(st.editor_buf.lines[locs[i].line].text[..]);
                            let prn = if pl.len > 160 { 160 } else { pl.len };
                            if prn > 0 { h.preview.append(pl[0..prn]); }
                        } else if locs[i].path.len > 0 {
                            if cached_path[..] != locs[i].path[..] {
                                cpy256(cached_path, locs[i].path[..]);
                                cached_raw.clear();
                                let _ = os::read_file(locs[i].path[..], cached_raw);
                            }
                            if cached_raw.len > 0 {
                                var lno: i64 = 0;
                                var lstart: i64 = 0;
                                var p_idx: i64 = 0;
                                while p_idx <= cached_raw.len {
                                    if p_idx == cached_raw.len || cached_raw[p_idx] == '\n' {
                                        if lno == locs[i].line {
                                            let pl = trim(cached_raw[lstart..p_idx]);
                                            let prn = if pl.len > 160 { 160 } else { pl.len };
                                            if prn > 0 { h.preview.append(pl[0..prn]); }
                                            break;
                                        }
                                        lno += 1;
                                        lstart = p_idx + 1;
                                    }
                                    p_idx += 1;
                                }
                            }
                        }
                        st.ref_peek_hits.push(h);
                    }
                }
                // Some language servers acknowledge references without locations.
                // Keep the IDE workflow useful by falling back to the bounded pure-K
                // workspace index when the response is empty.
                if st.ref_peek_hits.len == 0 && st.ref_peek_word.len > 0 {
                    let _ = code_intel::find_references(st.folder_path[..], st.ref_peek_word[..], st.ref_peek_hits);
                }
            }
            if st.ref_peek_hits.len == 0 && st.ref_peek_word.len > 0 &&
               (lresp.kind == async_worker::LRESP_CALL_HIERARCHY || lresp.kind == async_worker::LRESP_TYPE_HIERARCHY) {
                let _ = code_intel::find_references(st.folder_path[..], st.ref_peek_word[..], st.ref_peek_hits);
            }
            // The bounded pure-K fallback returns textual references, which
            // includes the symbol declaration. Call hierarchy consumers need
            // incoming callers, so remove a matching `fn <symbol>` definition
            // while retaining actual call sites in deterministic search order.
            if lresp.kind == async_worker::LRESP_CALL_HIERARCHY && st.ref_peek_hits.len > 0 {
                var callers: k_tools::SearchHit[>..] = [];
                for hit in st.ref_peek_hits {
                    let preview = trim(hit.preview[..]);
                    if preview.len > 3 && starts_with(preview, "fn ") &&
                       find(preview, st.ref_peek_word[..]) >= 0 { continue; }
                    callers.push(hit);
                }
                st.ref_peek_hits.clear();
                for hit in callers { st.ref_peek_hits.push(hit); }
            }
            st.ref_peek_open = st.ref_peek_hits.len > 0;
            if !st.ref_peek_open {
                show_toast(st, if lresp.kind == async_worker::LRESP_CALL_HIERARCHY {
                    if st.zh { "未找到调用层级" } else { "No call hierarchy found" }
                } else { if st.zh { "未找到引用" } else { "No references found" } }, now_ms);
            }
        } else if lresp.kind == async_worker::LRESP_COMPLETION {
            if lresp.ok {
                let items .= async_worker::lsp_comp_mut(lresp.slot);
                let _ = apply_completion_reply(st, lresp.seq, items);
            } else if st.completion_request.seq == lresp.seq { st.completion_request.seq = 0; }
        } else if lresp.kind == async_worker::LRESP_SIGNATURE {
            let _ = apply_signature_reply(st, lresp.seq, lresp.ok, lresp.text[..], lresp.extra[..], lresp.active_param);
        } else if lresp.kind == async_worker::LRESP_SEMANTIC_TOKENS {
            if lresp.seq == st.semantic_token_request.seq { st.semantic_token_request.seq = 0; }
            st.lsp_semantic_tokens.clear();
            if lresp.ok {
                let tokens .= async_worker::lsp_tokens_mut(lresp.slot);
                for i in tokens.len { st.lsp_semantic_tokens.push(tokens[i]); }
            }
        } else if lresp.kind == async_worker::LRESP_INLAY_HINTS {
            if lresp.ok {
                let hints .= async_worker::lsp_hints_mut(lresp.slot);
                let _ = apply_inlay_reply(st, lresp.seq, hints);
            } else if st.hint_request.seq == lresp.seq { st.hint_request.seq = 0; }
        } else if lresp.kind == async_worker::LRESP_CODE_ACTIONS {
            if lresp.seq != st.code_action_request.seq { continue; }
            if !action_current(st) { cancel_code_actions(st); continue; }
            st.lsp_code_actions.clear();
            st.lsp_code_action_edits.clear();
            if lresp.ok {
                let acts .= async_worker::lsp_acts_mut(lresp.slot);
                let eds .= async_worker::lsp_edits_mut(lresp.slot);
                for i in acts.len { st.lsp_code_actions.push(acts[i]); }
                // Worker slots can be reused while the user decides. Own the replacement bytes.
                st.code_action_text.clear();
                for i in eds.len {
                    var ed = eds[i];
                    let replacement = lsp_client::edit_new_text(ed);
                    if ed.text_off >= 0 && replacement.len != ed.text_len { cancel_code_actions(st); break; }
                    ed.text_off = st.code_action_text.len;
                    ed.text_len = replacement.len;
                    st.code_action_text.append(replacement);
                    st.lsp_code_action_edits.push(ed);
                }
                st.lsp_code_actions_open = st.lsp_code_actions.len > 0;
            }
            if !st.lsp_code_actions_open {
                cancel_code_actions(st);
                show_toast(st, if st.zh { "当前光标处无快速修复建议" } else { "No code actions available here" }, now_ms);
            }
        } else if lresp.kind == async_worker::LRESP_RENAME || lresp.kind == async_worker::LRESP_FORMAT {
            if !accept_edit_response(st, lresp.seq, false, now_ms) { continue; }
            var ok = lresp.ok;
            if ok {
                let eds .= async_worker::lsp_edits_mut(lresp.slot);
                ok = eds.len == 0 || apply_lsp_text_edits(st, eds, now_ms) == eds.len;
                if !ok && lresp.kind == async_worker::LRESP_RENAME && st.rename_pending_old.len > 0 {
                    let changed = text_buffer::replace_all_in_buffer_ex(
                        active_editor_buf_mut(st), st.rename_pending_old[..], lresp.extra[..], true, true, false, false, false);
                    if changed > 0 {
                        mark_active_editor_dirty(st);
                        refresh_active_outline_and_timeline(st);
                        ok = true;
                    }
                }
            }
            finish_edit_request(st, ok, now_ms);
            st.rename_pending_old.clear();
        } else if lresp.kind == async_worker::LRESP_DOC_SYMBOLS {
            if lresp.ok {
                let syms .= async_worker::lsp_syms_mut(lresp.slot);
                let _ = apply_outline_response(st, lresp.seq, lresp.path[..], syms);
            }
        } else if lresp.kind == async_worker::LRESP_WS_SYMBOLS {
            if lresp.ok {
                let syms .= async_worker::lsp_syms_mut(lresp.slot);
                if syms.len > 0 {
                    st.ws_symbols.clear();
                    for i in syms.len {
                        var ws = ide_state::WorkspaceSymbol {
                            line: syms[i].line,
                            kind: ide_state::outline_kind(syms[i].kind),
                            ..
                        };
                        ws.name.append(syms[i].name[..]);
                        let sp = syms[i].path[..];
                        if st.folder_open && st.folder_path.len > 0 && sp.len > st.folder_path.len + 1 &&
                           sp[0..st.folder_path.len] == st.folder_path[..] && sp[st.folder_path.len] == '/' {
                            ws.rel_path.append(sp[(st.folder_path.len + 1)..sp.len]);
                        } else {
                            ws.rel_path.append(sp);
                        }
                        st.ws_symbols.push(ws);
                    }
                }
            }
        }
    }

    // Poll Live DAP Debugger events, stack frames, variables, outputs, and REPL/Watch evaluations
    var dresp = async_worker::DapResp { .. };
    while async_worker::poll_dap(st.workers, dresp) {
        changed = true;
        if dresp.kind == async_worker::DRESP_STATE {
            let prev_dap = st.dap_state;
            st.dap_state = dresp.dbg_state;
            st.debug_toolbar_active = debug_state::is_session_active(st.dap_state);
            st.debug_paused = st.dap_state == debug_state::DBG_PAUSED;
            st.dap_active_frame = dresp.active_frame;
            st.dap_stopped_line = dresp.stopped_line;
            st.dap_stopped_reason.clear();
            st.dap_stopped_reason.append(dresp.stopped_reason[..]);
            cpy256(st.dap_stopped_path, dresp.stopped_path[..]);

            st.dap_frames.clear();
            let fr .= async_worker::dap_frames_mut(dresp.slot);
            for i in fr.len { st.dap_frames.push(fr[i]); }
            st.dap_vars.clear();
            let vr .= async_worker::dap_vars_mut(dresp.slot);
            for i in vr.len { st.dap_vars.push(vr[i]); }
            let ou .= async_worker::dap_outs_mut(dresp.slot);
            if ou.len > 0 {
                st.debug_console_log.clear();
                for i in ou.len {
                    let line_s = ou[i].text[..];
                    if st.debug_console_log.len + line_s.len + 2 < 2048 {
                        st.debug_console_log.append(line_s);
                        if line_s.len > 0 && line_s[line_s.len - 1] != '\n' { st.debug_console_log.push('\n'); }
                    }
                }
            }
            if st.dap_state == debug_state::DBG_PAUSED && prev_dap != debug_state::DBG_PAUSED {
                if st.dap_stopped_path.len > 0 && os::file_exists(st.dap_stopped_path[..]) {
                    open_file_by_full_path(st, st.dap_stopped_path[..], file_basename(st.dap_stopped_path[..]));
                    let ln = text_buffer::clamp_line(st.dap_stopped_line - 1, st.editor_buf.lines.len);
                    st.editor_buf.cursor_line = ln;
                    st.editor_scroll_line = text_buffer::clamp_scroll_top(ln - 6, st.editor_buf.lines.len, 24);
                }
                dap_refresh_watches(st);
            }
        } else if dresp.kind == async_worker::DRESP_BPS {
            if !dresp.ok {
                show_toast(st, if st.zh { "调试器未确认断点配置" } else { "Debugger did not confirm breakpoints" }, now_ms);
                continue;
            }
            let brx .= async_worker::dap_bps_rx_mut(dresp.slot);
            for i in brx.len {
                for j in st.breakpoints.len {
                    let rel = st.breakpoints[j].rel_path[..];
                    if st.breakpoints[j].line != brx[i].line || st.breakpoints[j].enabled != brx[i].enabled { continue; }
                    let root = st.folder_path[..];
                    let sep = if root.len > 0 && root[root.len - 1] == '/' { "" } else { "/" };
                    if rel == brx[i].path[..] || (st.folder_open && brx[i].path[..] == str(root, sep, rel)) {
                        st.breakpoints[j].status = brx[i].status;
                        st.breakpoints[j].verified_line = brx[i].verified_line;
                    }
                }
            }
        } else if dresp.kind == async_worker::DRESP_EVAL {
            if dresp.eval_tag == 1 && dresp.watch_idx >= 0 && dresp.watch_idx < st.debug_watches.len {
                st.debug_watches[dresp.watch_idx].value.clear();
                let vn = if dresp.result.len > 96 { 96 } else { dresp.result.len };
                if vn > 0 { st.debug_watches[dresp.watch_idx].value.append(dresp.result[0..vn]); }
            } else if dresp.eval_tag == 2 && dresp.ok && dresp.result.len > 0 {
                st.lsp_hover_open = true;
                st.lsp_hover_text.clear();
                st.lsp_hover_text.append(dresp.expr[..]);
                st.lsp_hover_text.append(" = ");
                st.lsp_hover_text.append(dresp.result[..]);
                if dresp.type_name.len > 0 {
                    st.lsp_hover_text.append(" : ");
                    st.lsp_hover_text.append(dresp.type_name[..]);
                }
            } else if dresp.eval_tag == 0 {
                if st.debug_console_log.len + dresp.result.len + 8 < 2048 {
                    st.debug_console_log.append("<= ");
                    st.debug_console_log.append(dresp.result[..]);
                    st.debug_console_log.push('\n');
                }
            }
        }
    }

    // Debounced async Open VSX marketplace query + auto-fetch on entering Extensions panel
    if !st.headless_mode && st.workers.started && st.mode == kense_workspace::MODE_IDE &&
       displayed_primary_view(st) == kense_workspace::IDE_NAV_EXTENSIONS && !st.ext_gallery_queried && !st.ext_gallery_loading {
        request_openvsx_query(st, 1);
    }
    if st.ext_search_pending && now_ms >= st.ext_search_due_ms {
        st.ext_search_pending = false;
        request_openvsx_query(st, 1);
    }

    var eresp = async_worker::ExtResp { .. };
    while async_worker::poll_ext(st.workers, eresp) {
        changed = true;
        if eresp.kind == async_worker::ERESP_GALLERY_ITEM {
            if eresp.seq != st.ext_gallery_seq { continue; }
            if eresp.page <= 1 && st.ext_gallery_cleared_seq != eresp.seq {
                st.ext_gallery.clear();
                st.ext_gallery_cleared_seq = eresp.seq;
            }
            var dup = false;
            for j in st.ext_gallery.len {
                if st.ext_gallery[j].id[..] == eresp.ext_id[..] { dup = true; break; }
            }
            if !dup {
                var it = open_vsx::GalleryItem { .. };
                it.id.append(eresp.ext_id[..]);
                it.display_name.append(eresp.display_name[..]);
                it.publisher.append(eresp.publisher[..]);
                it.publisher_display.append(eresp.pub_display[..]);
                it.version.append(eresp.version[..]);
                it.category.append(eresp.category[..]);
                it.install_str.append(eresp.install_str[..]);
                it.rating_str.append(eresp.rating_str[..]);
                it.vsix_url.append(eresp.url1[..]);
                it.readme_url.append(eresp.url2[..]);
                it.changelog_url.append(eresp.url3[..]);
                let dn = if eresp.chunk.len > 256 { 256 } else { eresp.chunk.len };
                if dn > 0 { it.description.append(eresp.chunk[0..dn]); }
                st.ext_gallery.push(it);
            }
        } else if eresp.kind == async_worker::ERESP_QUERY {
            if eresp.seq != st.ext_gallery_seq { continue; }
            st.ext_gallery_loading = false;
            st.ext_gallery_queried = true;
            if eresp.ok {
                st.ext_gallery_err.clear();
                st.ext_gallery_total = eresp.total_count;
                st.ext_gallery_page = eresp.page;
            } else {
                cpy256(st.ext_gallery_err, eresp.chunk[..]);
            }
        } else if eresp.kind == async_worker::ERESP_INSTALL {
            if eresp.seq != st.ext_install_seq { continue; }
            st.ext_installing_id.clear();
            if eresp.ok {
                ext_registry::discover_all(st.folder_path[..], st.extensions, true);
                invalidate_language_registry(st);
                var installed_idx: i32 = -1;
                for k in st.extensions.len {
                    if st.extensions[k].id[..] == eresp.ext_id[..] {
                        installed_idx = k as! i32;
                        break;
                    }
                }
                if installed_idx >= 0 {
                    st.ext_detail_is_gallery = false;
                    st.ext_detail_gallery_idx = -1;
                    st.ext_detail_idx = installed_idx;
                    if st.ext_active_tab >= 0 { st.ext_active_tab = installed_idx; }
                    if st.extensions[installed_idx].has_main_js && st.extensions[installed_idx].enabled {
                        request_ext_activate(st, installed_idx, now_ms);
                    }
                }
                var msg: u8[..160] = "";
                msg.append(if st.zh { "已安装 Open VSX 扩展: " } else { "Installed from Open VSX: " });
                let n = if eresp.ext_id.len > 96 { 96 } else { eresp.ext_id.len };
                if n > 0 { msg.append(eresp.ext_id[0..n]); }
                show_toast(st, msg[..], now_ms);
            } else {
                var msg: u8[..256] = "";
                msg.append(if st.zh { "扩展安装失败: " } else { "Extension install failed: " });
                let n = if eresp.chunk.len > 200 { 200 } else { eresp.chunk.len };
                if n > 0 { msg.append(eresp.chunk[0..n]); }
                show_toast(st, msg[..], now_ms);
            }
        } else if eresp.kind == async_worker::ERESP_README_CHUNK {
            if eresp.seq != st.ext_readme_seq { continue; }
            if eresp.chunk.len > 0 { st.ext_detail_readme.append(eresp.chunk[..]); }
        } else if eresp.kind == async_worker::ERESP_CL_CHUNK {
            if eresp.seq != st.ext_readme_seq { continue; }
            if eresp.chunk.len > 0 { st.ext_detail_changelog.append(eresp.chunk[..]); }
        } else if eresp.kind == async_worker::ERESP_README {
            if eresp.seq != st.ext_readme_seq { continue; }
        } else if eresp.kind == async_worker::ERESP_ACTIVATE {
            if eresp.ok {
                for k in st.extensions.len {
                    if st.extensions[k].id[..] == eresp.ext_id[..] {
                        st.extensions[k].activation_ms = eresp.activation_ms;
                        break;
                    }
                }
                if eresp.status_text.len > 0 {
                    st.ext_host_status.clear();
                    let sn = if eresp.status_text.len > 128 { 128 } else { eresp.status_text.len };
                    st.ext_host_status.append(eresp.status_text[0..sn]);
                }
                var msg: u8[..160] = "";
                msg.append(if st.zh { "扩展已激活 (" } else { "Activated (" });
                format(msg, eresp.activation_ms);
                msg.append("ms): ");
                let en = if eresp.ext_id.len > 80 { 80 } else { eresp.ext_id.len };
                if en > 0 { msg.append(eresp.ext_id[0..en]); }
                show_toast(st, msg[..], now_ms);
            } else if eresp.chunk.len > 0 {
                show_toast(st, eresp.chunk[..], now_ms);
            }
        } else if eresp.kind == async_worker::ERESP_STATUS_BAR {
            st.ext_host_status.clear();
            let sn = if eresp.chunk.len > 128 { 128 } else { eresp.chunk.len };
            if sn > 0 { st.ext_host_status.append(eresp.chunk[0..sn]); }
        } else if eresp.kind == async_worker::ERESP_FMT_CHUNK {
            if accept_edit_response(st, eresp.seq, true, now_ms) { st.ext_fmt_rx_buf.append(eresp.chunk[..]); }
        } else if eresp.kind == async_worker::ERESP_FORMAT {
            if !accept_edit_response(st, eresp.seq, true, now_ms) { continue; }
            let ok = eresp.ok && (!eresp.changed || (st.ext_fmt_rx_buf.len > 0 && replace_buffer_contents(st, st.ext_fmt_rx_buf[..])));
            st.ext_fmt_rx_buf.clear();
            finish_edit_request(st, ok, now_ms);
        } else if eresp.kind == async_worker::ERESP_INTERACTION {
            if eresp.interaction_id > 0 {
                if eresp.ok { open_extension_interaction(st, eresp, now_ms); }
                else if st.ext_interaction_pending && st.ext_interaction_id == eresp.interaction_id {
                    st.ext_interaction_pending = false;
                    st.ext_interaction_id = 0;
                    st.ext_interaction_items.clear();
                    st.ext_interaction_buttons.clear();
                    st.ext_interaction_value.clear();
                    st.dialog_kind = ide_state::DIALOG_NONE;
                    st.active_input = INPUT_NONE;
                }
            }
        } else if eresp.kind == async_worker::ERESP_SHOW_MESSAGE {
            if eresp.ok {
                show_toast(st, eresp.chunk[..], now_ms);
            } else {
                let prefix = if st.zh { "暂不支持扩展交互，已取消请求。 " } else { "Extension prompt unavailable. Request cancelled. " };
                show_toast(st, str(prefix, eresp.chunk[..]), now_ms);
            }
        } else if eresp.kind == async_worker::ERESP_PROGRESS {
            receive_extension_progress(st, eresp.progress, now_ms);
        } else if eresp.kind == async_worker::ERESP_SCM {
            st.ext_scm_event_count += 1;
            st.ext_scm_snapshot.clear();
            st.ext_scm_snapshot.append(eresp.display_name[..]);
            st.ext_scm_snapshot.append("|");
            st.ext_scm_snapshot.append(eresp.chunk[..]);
            st.ext_scm_snapshot.append("|");
            st.ext_scm_snapshot.append(eresp.url1[..]);
            st.ext_scm_snapshot.append("|");
            format(st.ext_scm_snapshot, eresp.total_count);
            st.ext_scm_snapshot.append("|");
            format(st.ext_scm_snapshot, eresp.commands_reg);
        } else if eresp.kind == async_worker::ERESP_DEBUG {
            if !st.workers.started || st.headless_mode { continue; }
            st.dap_seq += 1;
            if eresp.page == exthost_bridge::DEBUG_EV_START {
                st.debug_toolbar_active = true;
                st.dap_state = debug_state::DBG_LAUNCHING;
                st.ide_bottom_panel = true;
                st.ide_bottom_tab = BOTTOM_TAB_DEBUG_CONSOLE;
                var dreq = async_worker::DapReq { kind: async_worker::DREQ_START, seq: st.dap_seq, .. };
                cpy256(dreq.path, eresp.url1[..]);
                cpy256(dreq.cwd, if eresp.url2.len > 0 { eresp.url2[..] } else { st.folder_path[..] });
                dap_client::cp32(dreq.adapter_type, eresp.category[..]);
                dap_client::cp16(dreq.request, eresp.install_str[..]);
                dap_client::cp256(dreq.args_json, eresp.chunk[..]);
                let _ = async_worker::send_dap_req(st.workers, dreq);
            } else if eresp.page == exthost_bridge::DEBUG_EV_STOP {
                let _ = async_worker::send_dap_req(st.workers, async_worker::DapReq { kind: async_worker::DREQ_STOP, seq: st.dap_seq, .. });
            }
        } else if eresp.kind == async_worker::ERESP_EXEC_CMD {
            if eresp.ok {
                if eresp.chunk.len > 0 {
                    show_toast(st, eresp.chunk[..], now_ms);
                } else {
                    show_toast(st, if st.zh { "扩展命令已执行" } else { "Extension command executed" }, now_ms);
                }
            } else if eresp.chunk.len > 0 {
                push_notification(st, ide_state::NOTIF_ERROR, eresp.chunk[..], "", 0, now_ms);
            }
        } else if eresp.kind == async_worker::ERESP_DIAG_CLEAR {
            var kept: k_tools::DiagnosticItem[>..] = [];
            for di in st.diagnostics.len {
                let d = st.diagnostics[di];
                let same_f = d.file[..] == eresp.url1[..] || ends_with(eresp.url1[..], d.file[..]);
                if !same_f { kept.push(d); }
            }
            st.diagnostics.clear();
            for ki in kept.len { st.diagnostics.push(kept[ki]); }
        } else if eresp.kind == async_worker::ERESP_DIAG_ITEM {
            var d = k_tools::DiagnosticItem {
                line: if eresp.page > 0 { eresp.page } else { 1 },
                severity: if eresp.commands_reg == 0 { 2 } else if eresp.commands_reg == 1 { 1 } else { 0 },
                ..
            };
            let fn_lim = if eresp.url1.len > 128 { 128 } else { eresp.url1.len };
            if fn_lim > 0 { d.file.append(eresp.url1[0..fn_lim]); }
            if eresp.category.len > 0 {
                d.message.append("[");
                d.message.append(eresp.category[..]);
                d.message.append("] ");
            }
            let rem_m = 255 - d.message.len;
            let mn = if eresp.chunk.len > rem_m { rem_m } else { eresp.chunk.len };
            if mn > 0 { d.message.append(eresp.chunk[0..mn]); }
            if st.diagnostics.len < 256 { st.diagnostics.push(d); }
        } else if eresp.kind == async_worker::ERESP_DECO_CLEAR {
            var kept: exthost_bridge::ExtHostDecoItem[>..] = [];
            for di in st.ext_decorations.len {
                if st.ext_decorations[di].path[..] != eresp.url1[..] {
                    kept.push(st.ext_decorations[di]);
                }
            }
            st.ext_decorations.clear();
            for ki in kept.len { st.ext_decorations.push(kept[ki]); }
        } else if eresp.kind == async_worker::ERESP_DECO_ITEM {
            var dc = exthost_bridge::ExtHostDecoItem { line: eresp.page, .. };
            exthost_bridge::cpy32(dc.key, eresp.publisher[..]);
            exthost_bridge::cpy256(dc.path, eresp.url1[..]);
            exthost_bridge::cpy128(dc.text, eresp.chunk[..]);
            exthost_bridge::cpy32(dc.color, eresp.category[..]);
            if st.ext_decorations.len < 128 { st.ext_decorations.push(dc); }
        } else if eresp.kind == async_worker::ERESP_TREE_ITEM {
            var ti = exthost_bridge::ExtHostTreeItem { .. };
            exthost_bridge::cpy64(ti.view_id, eresp.pub_display[..]);
            exthost_bridge::cpy96(ti.label, eresp.display_name[..]);
            exthost_bridge::cpy96(ti.desc, eresp.ext_id[..]);
            exthost_bridge::cpy96(ti.command, eresp.status_text[..]);
            if st.ext_tree_items.len < 128 { st.ext_tree_items.push(ti); }
        } else if eresp.kind == async_worker::ERESP_TEST_ITEM {
            var updated = false;
            for ti in st.test_items.len {
                if st.test_items[ti].id[..] == eresp.ext_id[..] {
                    st.test_items[ti].status = testing_state::clamp_test_status(eresp.commands_reg);
                    updated = true;
                    break;
                }
            }
            if !updated && st.test_items.len < 256 {
                var nt = testing_state::TestItem {
                    line: eresp.page,
                    kind: testing_state::TEST_KIND_CASE,
                    parent_idx: -1,
                    status: testing_state::clamp_test_status(eresp.commands_reg),
                    ..
                };
                test_runner::cpy96(nt.id, eresp.ext_id[..]);
                test_runner::cpy96(nt.label, eresp.display_name[..]);
                test_runner::cpy256(nt.file_path, eresp.url1[..]);
                st.test_items.push(nt);
            }
        } else if eresp.kind == async_worker::ERESP_WV_OPEN {
            st.webview_active = true;
            st.webview_is_view = eresp.changed;
            webview_macos::cpy32(st.webview_id, eresp.ext_id[..]);
            exthost_bridge::cpy96(st.webview_title, eresp.display_name[..]);
            exthost_bridge::cpy64(st.webview_view_type, eresp.pub_display[..]);
            st.webview_html_rx.clear();
        } else if eresp.kind == async_worker::ERESP_WV_HTML_CHUNK {
            if eresp.chunk.len > 0 { st.webview_html_rx.append(eresp.chunk[..]); }
        } else if eresp.kind == async_worker::ERESP_WV_HTML_DONE {
            st.webview_active = true;
            st.webview_is_view = eresp.changed;
            webview_macos::cpy32(st.webview_id, eresp.ext_id[..]);
            if eresp.display_name.len > 0 { exthost_bridge::cpy96(st.webview_title, eresp.display_name[..]); }
            if eresp.pub_display.len > 0 { exthost_bridge::cpy64(st.webview_view_type, eresp.pub_display[..]); }
            if eresp.url1.len > 0 { cpy256(st.webview_root_dir, eresp.url1[..]); }
            st.webview_html.clear();
            if st.webview_html_rx.len > 0 { st.webview_html.append(st.webview_html_rx[..]); }
            st.webview_html_rx.clear();
            st.webview_dirty_load = true;
        } else if eresp.kind == async_worker::ERESP_WV_MSG {
            cpy256(st.webview_last_msg, eresp.chunk[..]);
            webview_macos::post_message_to_js(st.webview_host, eresp.chunk[..]);
        } else if eresp.kind == async_worker::ERESP_WV_CLOSE {
            st.webview_active = false;
            st.webview_html.clear();
        } else if eresp.kind == async_worker::ERESP_HOVER {
            if eresp.ok && eresp.chunk.len > 0 && !st.lsp_hover_open {
                st.lsp_hover_open = true;
                st.lsp_hover_line = eresp.page;
                st.lsp_hover_col = eresp.total_count;
                st.lsp_hover_text.clear();
                st.lsp_hover_text.append(eresp.chunk[..]);
            }
        } else if eresp.kind == async_worker::ERESP_EDIT_CHUNK {
            // Unsolicited edits have no document identity or version in this protocol.
            continue;
        } else if eresp.kind == async_worker::ERESP_EDIT_DONE {
            show_toast(st, if st.zh { "已拒绝缺少版本的扩展编辑" } else { "Rejected unversioned extension edit." }, now_ms);
            st.ext_edit_rx_buf.clear();
        }
    }

    var wvm = webview_macos::WvClientMsg { .. };
    while webview_macos::poll_client_msg(st.webview_host, wvm) {
        changed = true;
        cpy256(st.webview_last_msg, wvm.payload[..]);
        st.ext_host_seq += 1;
        let _ = async_worker::send_ext_webview_msg(st.workers, st.ext_host_seq, wvm.wv_id[..], wvm.payload[..]);
    }

    if st.ext_sync_pending && now_ms >= st.ext_sync_due_ms {
        st.ext_sync_pending = false;
        sync_active_doc_to_exthost(st, "change");
    }

    if st.mode == kense_workspace::MODE_IDE && displayed_primary_view(st) == kense_workspace::IDE_NAV_TESTING && !st.test_discovered && st.folder_open {
        discover_workspace_tests(st);
    }

    if !st.appearance_dirty {
        flush_prefs_if_dirty(st, false);
        if st.workspace_dirty && !st.headless_mode && window_routing::snapshot_due(st.snapshot_failed_at, now_ms) {
            if !write_workspace_state(st) {
                if st.snapshot_failed_at < 0 {
                    show_toast(st, if st.zh { "无法保存工作区状态，稍后重试" } else { "Could not save workspace state. Will retry." }, now_ms);
                }
                st.snapshot_failed_at = now_ms;
            }
        }
    }
    return changed;
}

fn build_local_reply(st: const AppState&, harness_idx: i32, out: u8[..512]&) {
    out.clear();
    var reply: u8[>..] = [];
    reply.append("[");
    reply.append(skills_catalog::harness_name(harness_idx));
    reply.append(if st.run_target == kense_workspace::TARGET_CLOUD { " · Cloud" } else { " · Local" });
    reply.append(if st.zh { "] 已收到任务。" } else { "] received your task. " });
    if st.folder_open {
        reply.append(if st.zh { "工作区 `" } else { "Workspace `" });
        reply.append(st.folder_name[..]);
        reply.append(if st.zh { "` 已加载 " } else { "` loaded (" });
        format(reply, st.tree_entries.len);
        reply.append(if st.zh { " 项" } else { " items" });
        if st.git_branch.len > 0 {
            reply.append(if st.zh { "，分支 `" } else { ", branch `" });
            reply.append(st.git_branch[..]);
            reply.push('`');
        }
        reply.append(if st.zh { "。" } else { "). " });
    } else {
        reply.append(if st.zh { "选择本地目录或安装对应 Agent CLI 后即可直接执行代码任务。" } else { "Open a folder or install the selected Agent CLI to execute live edits." });
    }
    let n = if reply.len > 512 { 512 } else { reply.len };
    out.append(reply[0..n]);
}

// Splash & welcome transitions
fn tick_splash(st: AppState&, now_ms: i64) -> bool {
    if st.screen != kense_workspace::SCREEN_SPLASH { return false; }
    if st.splash_start_ms < 0 { st.splash_start_ms = now_ms; }
    let elapsed = now_ms - st.splash_start_ms;
    let clamped_el = if elapsed < -1000000 { -1000000 } else if elapsed > 1000000 { 1000000 } else { elapsed };
    let permille = kense_workspace::splash_progress_permille(clamped_el, st.splash_duration_ms);
    st.splash_progress = permille / 1000.0;
    if permille >= 1000 || st.reduced_motion {
        st.splash_done = true;
        st.screen = kense_workspace::screen_after_splash(st.entered_workspace);
        if st.pending_hot_backup_notice > 0 && !st.headless_mode {
            let msg = str(
                if st.zh { "已恢复 " } else { "Recovered " },
                st.pending_hot_backup_notice,
                if st.zh { " 个未保存文档" } else { " unsaved document(s)" },
            );
            show_toast(st, msg[..], now_ms);
            st.pending_hot_backup_notice = 0;
        }
        return false;
    }
    return true;
}

fn skip_splash(st: AppState&) {
    if st.screen != kense_workspace::SCREEN_SPLASH { return; }
    st.splash_done = true;
    st.splash_progress = 1.0;
    st.screen = kense_workspace::screen_after_splash(st.entered_workspace);
}

fn enter_workspace(st: AppState&) {
    log_event(st, ide_state::LOG_DEBUG, "Entered editor workspace");
    st.mode = kense_workspace::normalize_workspace_mode(st.mode);
    st.entered_workspace = true;
    st.splash_done = true;
    st.screen = kense_workspace::enter_workspace_screen(st.screen);
    st.active_input = if st.active_file_idx >= 0 { INPUT_EDITOR } else { INPUT_NONE };
}

fn refresh_local_history(st: AppState&) {
    st.local_versions.clear();
    st.history_owner.clear();
    let idx = st.active_file_idx;
    if !st.timeline_expanded || st.headless_mode || st.data_dir.len == 0 ||
       idx < 0 || idx >= st.open_files.len || st.open_files[idx].binary { return; }
    st.history_owner = st.open_files[idx].full_path;
    local_history::list_versions(st.data_dir[..], st.history_owner[..], st.local_versions);
}

fn request_history_restore(st: AppState&, row: i64, now_ms: i64) {
    let idx = st.active_file_idx;
    if row < 0 || row >= st.local_versions.len || idx < 0 || idx >= st.open_files.len ||
       st.dialog_kind != ide_state::DIALOG_NONE || st.history_owner[..] != st.open_files[idx].full_path[..] { return; }
    let tab = st.open_files[idx];
    if st.active_editor_pane != 0 || tab.read_only || tab.binary || !st.editor_buf.load_complete || file_dirty(st, idx) {
        show_toast(st, if st.zh { "请先在主编辑器中打开可写文件并保存更改" } else { "Open a writable file in the primary editor and save changes first." }, now_ms);
        return;
    }
    let version = st.local_versions[row];
    var bytes: u8[>..] = [];
    if !local_history::read_version(st.data_dir[..], tab.full_path[..], version.name[..], bytes) {
        show_toast(st, if st.zh { "本地历史版本不可用" } else { "Local version unavailable" }, now_ms);
        return;
    }
    let stop = text_buffer::snap_utf8_boundary(bytes[..], 90);
    let msg = str(version.label[..], if st.zh { " · 可撤销，按原设置保存" } else { " · Undo available. Normal save settings apply." }, "\n", bytes[0..stop]);
    open_confirm_dialog(st, ide_state::DIALOG_LOCAL_HISTORY, idx, tab.full_path[..],
        if st.zh { "恢复本地历史版本？" } else { "Restore local version?" }, msg, now_ms);
    st.history_doc = tab.document_id;
    st.history_revision = tab.revision;
    st.history_pending = version.name;
}

fn restore_local_version(st: AppState&, idx: i64, path: const u8[:], now_ms: i64) -> bool {
    if idx < 0 || idx >= st.open_files.len || st.active_file_idx != idx || st.active_editor_pane != 0 { return false; }
    let tab = st.open_files[idx];
    let same = tab.full_path[..] == path && tab.document_id == st.history_doc && tab.revision == st.history_revision;
    var bytes: u8[>..] = [];
    let intact = same && local_history::read_version(st.data_dir[..], path, st.history_pending[..], bytes);
    if !history_policy::restore(same, !file_dirty(st, idx), !tab.read_only && !tab.binary && st.editor_buf.load_complete,
        unchanged_on_disk(tab), intact) { return false; }
    if !text_buffer::span_fits(1, 1, text_buffer::count_lines_capped(bytes[..])) { return false; }
    var raw: u8[>..] = [];
    text_buffer::serialize_text(st.editor_buf, raw);
    if bytes[..] == raw[..] { return true; }
    text_buffer::replace_line_range_with_undo(st.editor_buf, 0, st.editor_buf.lines.len - 1, bytes[..], 0, 0, true);
    if !st.editor_buf.dirty { return false; }
    text_buffer::clear_selection(st.editor_buf);
    st.editor_buf.extra_cursor_len = 0;
    st.editor_scroll_line = 0;
    st.lex_states_dirty = true;
    st.active_input = INPUT_EDITOR;
    mark_active_editor_dirty(st);
    refresh_active_outline_and_timeline(st);
    return true;
}

fn refresh_active_outline_and_timeline(st: AppState&) {
    refresh_local_history(st);
    st.outline_symbols.clear();
    for li in st.editor_buf.lines.len {
        if st.outline_symbols.len >= 64 { break; }
        var sym = ide_state::OutlineSymbol { .. };
        if ide_state::extract_outline_line(text_buffer::line_text(st.editor_buf, li), li, sym) {
            st.outline_symbols.push(sym);
        }
    }
    st.timeline_commits.clear();
    if st.folder_open && st.git_is_repo && st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len {
        let rel = active_file_rel_path(st);
        if rel.len > 0 { let _ = git_ops::git_file_timeline(git_root(st), rel, st.timeline_commits); }
    }
}

fn refresh_editor_gutter(st: AppState&) {
    st.editor_gutter_marks.clear();
    if !st.folder_open || !st.git_is_repo { return; }
    let rel = active_file_rel_path(st);
    if rel.len > 0 { let _ = git_ops::git_gutter_marks(git_root(st), rel, st.editor_buf.lines.len, st.editor_gutter_marks); }
}

fn ensure_document_id(st: AppState&, idx: i64) -> i64 {
    if idx < 0 || idx >= st.open_files.len { return 0; }
    if st.open_files[idx].document_id == 0 {
        st.last_document_id = document_store::next_identity(st.last_document_id);
        st.open_files[idx].document_id = st.last_document_id;
    }
    return st.open_files[idx].document_id;
}

fn document_index(st: const AppState&, id: i64) -> i64 {
    if id > 0 {
        for i in st.open_files.len {
            if st.open_files[i].document_id == id { return i; }
        }
    }
    return -1;
}

fn pane_file(st: const AppState&, pane: i32) -> i64 {
    if pane != 0 && !st.split_editor { return -1; }
    if pane >= 2 && st.grid_group_count < 4 { return -1; }
    return document_store::focus_target(pane, st.active_file_idx, st.split_file_idx, st.grid_file_idx3, st.grid_file_idx4);
}

fn editing_rule(st: const AppState&, idx: i64) -> editor_policy::Rule {
    if st.applied_editor.languages.count > 0 && idx >= 0 && idx < st.open_files.len {
        let i = editor_policy::find_rule(st.applied_editor.languages, document_language(st, idx, false));
        if i >= 0 { return st.applied_editor.languages.rules[i]; }
    }
    return editor_policy::Rule { .. };
}

fn indent_size(st: const AppState&, idx: i64) -> i64 {
    let rule = editing_rule(st, idx);
    return editor_policy::width(rule.tab_size, ide_state::clamp_tab_size(st.editor_tab_size));
}

fn focused_file(st: const AppState&) -> i64 {
    return pane_file(st, if st.split_editor { st.active_editor_pane } else { 0 });
}

fn pane_buffer(st: AppState&, pane: i32) -> text_buffer::TextBuffer& {
    if pane == 1 { return st.split_buf; }
    if pane == 2 { return st.grid_buf3; }
    if pane == 3 { return st.grid_buf4; }
    return st.editor_buf;
}

fn file_dirty(st: const AppState&, idx: i64) -> bool {
    if idx < 0 || idx >= st.open_files.len { return false; }
    return st.open_files[idx].dirty || (idx == st.active_file_idx && st.editor_buf.dirty) ||
        (idx == pane_file(st, 1) && st.split_buf.dirty) ||
        (idx == pane_file(st, 2) && st.grid_buf3.dirty) ||
        (idx == pane_file(st, 3) && st.grid_buf4.dirty);
}

fn discard_snapshot(st: AppState&, idx: i64) {
    document_store::remove(st.snapshots, st.snapshot_bytes, st.snapshot_history, st.open_files[idx].document_id);
}

fn stash_pane(st: AppState&, pane: i32) {
    let idx = pane_file(st, pane);
    if idx < 0 || idx >= st.open_files.len { return; }
    let id = ensure_document_id(st, idx);
    let b .= pane_buffer(st, pane);
    if !text_buffer::can_save(b) || st.open_files[idx].read_only { return; }
    if b.dirty { st.open_files[idx].dirty = true; }
    if st.open_files[idx].dirty || b.undo_len > 0 || b.redo_len > 0 || b.cursor_line != 0 || b.cursor_col != 0 {
        document_store::store(st.snapshots, st.snapshot_bytes, st.snapshot_history, id, b);
    } else { discard_snapshot(st, idx); }
}

fn stash_active_editor_buffer(st: AppState&) {
    stash_pane(st, 0);
}

fn stash_split_editor_buffer(st: AppState&) {
    if !st.split_editor { return; }
    for i in 1..4 {
        if pane_file(st, i as! i32) != st.active_file_idx { stash_pane(st, i as! i32); }
    }
}

fn remember_disk(tab: kense_workspace::OpenFile&, raw: const u8[:]) {
    var digest: u8[>..] = [];
    updater::compute_sha256_hex(raw, digest);
    tab.disk_digest.clear();
    tab.disk_digest.append(digest[..]);
    tab.disk_size = raw.len;
}

fn unchanged_on_disk(tab: const kense_workspace::OpenFile&) -> bool {
    var raw: u8[>..] = [];
    return read_baseline(tab, raw);
}

fn read_baseline(tab: const kense_workspace::OpenFile&, raw: u8[>..]&) -> bool {
    if tab.disk_digest.len != 64 || tab.full_path.len == 0 { return false; }
    if !os::read_file(tab.full_path[..], raw) || raw.len != tab.disk_size { return false; }
    var digest: u8[>..] = [];
    updater::compute_sha256_hex(raw[..], digest);
    return digest[..] == tab.disk_digest[..];
}

// A clean snapshot is valid only while its backing bytes remain unchanged.
fn read_document(st: AppState&, idx: i64, dst: text_buffer::TextBuffer&) {
    let id = ensure_document_id(st, idx);
    if id == 0 { return; }
    let slot = document_store::find_document(st.snapshots[..], id);
    let tab .= st.open_files[idx];
    if slot >= 0 && (tab.dirty || unchanged_on_disk(tab)) {
        document_store::restore(st.snapshots[slot], st.snapshot_bytes[..], st.snapshot_history[..], dst);
        dst.dirty = tab.dirty;
        tab.line_count = dst.lines.len;
        return;
    }
    if slot >= 0 { discard_snapshot(st, idx); }
    var raw: u8[>..] = [];
    let named = tab.full_path.len > 0;
    let ok = !named || os::read_file(tab.full_path[..], raw);
    tab.binary = named && (ide_state::is_image_ext(tab.name[..]) || ide_state::looks_binary(raw[..]));
    let previous_digest = copy(tab.disk_digest);
    if ok && named { remember_disk(tab, raw[..]); }
    else { tab.disk_digest.clear(); tab.disk_size = 0; }
    tab.revision = document_store::revision_after_read(tab.revision, previous_digest.len == 64,
        !tab.dirty && previous_digest[..] == tab.disk_digest[..]);
    text_buffer::load_text(dst, if tab.binary { "" } else { raw[..] });
    tab.read_only = !ok || tab.binary || !text_buffer::can_save(dst);
    tab.line_count = if tab.binary { 0 } else { dst.lines.len };
    tab.dirty = !named;
    dst.dirty = tab.dirty;
}

// Centered Modal Confirmation Dialog helpers (Save/Don't Save/Cancel, Git Discard, Delete, Reset Settings)
fn open_confirm_dialog(st: AppState&, kind: i32, target_idx: i64, target_path: const u8[:],
                       title: const u8[:], msg: const u8[:], now_ms: i64) {
    st.dialog_kind = ide_state::clamp_dialog_kind(kind);
    cpy256(st.confirmed_root, st.folder_path[..]);
    cpy256(st.confirmed_repo, git_root(st));
    st.confirmed_disk.clear();
    if kind == ide_state::DIALOG_DELETE_FILE {
        st.confirmed_entry = local_fs::entry_identity(target_path);
    }
    if kind == ide_state::DIALOG_DISCARD_GIT {
        let _ = async_worker::discard_version(git_root(st), target_path, st.confirmed_disk);
    }
    st.confirmed_trust = st.workspace_trusted;
    st.confirmed_untracked = kind == ide_state::DIALOG_DISCARD_GIT && target_idx >= 0 && target_idx < st.git_changes.len &&
        st.git_changes[target_idx].status == ide_state::GIT_UNTRACKED;
    if kind == ide_state::DIALOG_DISCARD_HUNK && target_idx >= 0 && target_idx < st.diff_lines.len {
        st.confirmed_hunk = st.diff_lines[target_idx].source_digest;
    }
    if kind == ide_state::DIALOG_REPLACE_ALL {
        st.pending_replace_generation = st.search_generation;
        st.confirmed_replacement.clear();
        st.confirmed_replacement.append(st.search_replace[..]);
        st.confirmed_preserve_case = st.search_preserve_case;
    }
    st.dialog_target_idx = target_idx;
    local_fs::copy_512(st.dialog_target_path, target_path);
    st.dialog_title.clear();
    let tn = if title.len > 128 { 128 } else { title.len };
    if tn > 0 { st.dialog_title.append(title[0..tn]); }
    cpy256(st.dialog_msg, msg);
    st.dialog_open_ms = now_ms;
    st.ctx_kind = ide_state::CTX_NONE;
}

fn close_confirm_dialog(st: AppState&) {
    clear_close_set(st);
    st.dialog_kind = ide_state::DIALOG_NONE;
    st.dialog_target_idx = -1;
    st.dialog_target_path.clear();
}

fn clear_close_set(st: AppState&) {
    st.close_targets.clear();
    st.close_revisions.clear();
    st.pending_folder.clear();
    st.pending_quit = false;
}

fn parse_extension_interaction_list(raw: const u8[:], out: u8[..128][>..]&) {
    out.clear();
    if raw.len == 0 { return; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(raw, doc, dec);
    if err.len > 0 || !root { return; }
    var item = root.first;
    while item && out.len < 64 {
        let direct, ok_direct = json::as_string(item);
        var label = direct;
        var ok = ok_direct;
        if !ok {
            let nested = json::member(item, "label");
            let nested_label, ok_nested = json::as_string(nested);
            if ok_nested { label = nested_label; ok = true; }
        }
        if ok {
            var row: u8[..128] = "";
            let n = if label.len > 128 { 128 } else { label.len };
            if n > 0 { row.append(label[0..n]); }
            out.push(row);
        }
        item .= item.next;
    }
}

fn open_extension_interaction(st: AppState&, eresp: async_worker::ExtResp&, now_ms: i64) {
    st.ext_interaction_pending = true;
    st.ext_interaction_id = eresp.interaction_id;
    st.ext_interaction_kind = eresp.interaction_kind;
    st.ext_interaction_index = -1;
    cpy128(st.ext_interaction_title, eresp.display_name[..]);
    cpy256(st.ext_interaction_prompt, eresp.status_text[..]);
    cpy512(st.ext_interaction_value, eresp.interaction_value[..]);
    parse_extension_interaction_list(eresp.interaction_items[..], st.ext_interaction_items);
    parse_extension_interaction_list(eresp.interaction_buttons[..], st.ext_interaction_buttons);
    st.dialog_kind = ide_state::DIALOG_EXTENSION_INTERACTION;
    st.dialog_title.clear();
    st.dialog_title.append(st.ext_interaction_title[..]);
    st.dialog_msg.clear();
    st.dialog_msg.append(st.ext_interaction_prompt[..]);
    st.dialog_open_ms = now_ms;
    st.active_input = if st.ext_interaction_kind == 3 || st.ext_interaction_kind == 4 || st.ext_interaction_kind == 5 { INPUT_EXTENSION_INTERACTION } else { INPUT_NONE };
    st.ctx_kind = ide_state::CTX_NONE;
}

fn respond_extension_interaction(st: AppState&, accepted: bool, index: i64, value: const u8[:], now_ms: i64) {
    if !st.ext_interaction_pending || st.ext_interaction_id <= 0 { return; }
    let _ = async_worker::send_ext_interaction_response(st.workers, st.notif_next_id,
        st.ext_interaction_id, st.ext_interaction_kind, accepted, index, value);
    st.notif_next_id += 1;
    st.ext_interaction_pending = false;
    st.ext_interaction_id = 0;
    st.ext_interaction_index = -1;
    st.ext_interaction_items.clear();
    st.ext_interaction_buttons.clear();
    st.ext_interaction_value.clear();
    st.dialog_kind = ide_state::DIALOG_NONE;
    st.dialog_target_idx = -1;
    st.dialog_target_path.clear();
    st.active_input = INPUT_NONE;
    st.dialog_open_ms = now_ms;
}

fn add_close_target(st: AppState&, idx: i64) {
    let id = ensure_document_id(st, idx);
    st.close_targets.push(id);
    st.close_revisions.push(st.open_files[idx].revision);
}

fn request_window_close(st: AppState&, now_ms: i64) {
    if !window_lifecycle::can_request_close(st.dialog_kind != ide_state::DIALOG_NONE, st.quit_confirmed, st.profile_switch) { return; }
    if st.quick_open_visible { cancel_quick_pick(st); }
    close_context_menu(st);
    request_close_set(st, -1, false, "", true, now_ms);
}

fn request_close_set(st: AppState&, keep: i64, right: bool, folder: const u8[:], quit: bool, now_ms: i64) {
    clear_close_set(st);
    var dirty: i64 = 0;
    for i in st.open_files.len {
        if i == keep || (right && i <= keep) || (keep >= 0 && st.open_files[i].pinned) { continue; }
        add_close_target(st, i);
        if file_dirty(st, i) { dirty += 1; }
    }
    st.pending_folder.append(folder);
    st.pending_quit = quit;
    if dirty == 0 { finish_close_set(st, true, now_ms); return; }
    var msg: u8[..256] = "";
    format(msg, dirty);
    msg.append(if st.zh { " 个文档未保存。保存全部更改后继续？" } else { " unsaved documents. Save all changes before continuing?" });
    open_confirm_dialog(st, ide_state::DIALOG_CLOSE_DIRTY, -1, "",
        if st.zh { "存在未保存的更改" } else { "Unsaved documents" }, msg[..], now_ms);
}

fn request_close_open_file(st: AppState&, idx: i64, now_ms: i64) {
    if idx < 0 || idx >= st.open_files.len { return; }
    clear_close_set(st);
    if !file_dirty(st, idx) { close_open_file(st, idx); return; }
    add_close_target(st, idx);
    let msg = str(if st.zh { "是否保存修改？ " } else { "Save changes to " }, st.open_files[idx].name[..]);
    open_confirm_dialog(st, ide_state::DIALOG_CLOSE_DIRTY, idx, st.open_files[idx].full_path[..],
        if st.zh { "保存未保存的更改？" } else { "Save unsaved changes?" }, msg, now_ms);
}

fn finish_close_set(st: AppState&, save: bool, now_ms: i64) {
    defer clear_close_set(st);
    if (st.pending_quit || st.pending_folder.len > 0) && st.close_targets.len != st.open_files.len { return; }
    // Save every requested document before unloading any. Re-resolve after a tab move.
    for i in st.close_targets.len {
        let idx = document_index(st, st.close_targets[i]);
        if idx < 0 || st.open_files[idx].revision != st.close_revisions[i] {
            show_toast(st, if st.zh { "文档有变化，请重试" } else { "Document changed. Please retry." }, now_ms);
            return;
        }
        let dirty = file_dirty(st, idx);
        let written = dirty && save && save_document(st, idx, now_ms);
        if !document_store::can_close(dirty, !save, written) { return; }
    }
    if st.pending_quit {
        for i in st.open_files.len {
            if file_dirty(st, i) {
                if st.data_dir.len > 0 { kense_storage::remove_hot_backup(st.data_dir[..], backup_key(st.open_files[i])); }
                st.open_files[i].dirty = false;
            }
        }
        for i in 4 { pane_buffer(st, i as! i32).dirty = false; }
        st.quit_confirmed = true;
        return;
    }
    var n = st.close_targets.len;
    while n > 0 {
        n -= 1;
        close_open_file(st, document_index(st, st.close_targets[n]));
    }
    if st.pending_folder.len > 0 {
        let folder = st.pending_folder;
        let _ = enter_clean_folder(st, folder[..], now_ms);
    }
}

fn execute_confirm_dialog(st: AppState&, primary: bool, now_ms: i64) {
    let kind = st.dialog_kind;
    let tidx = st.dialog_target_idx;
    let tpath = st.dialog_target_path;
    st.dialog_kind = ide_state::DIALOG_NONE;
    st.dialog_target_idx = -1;
    st.dialog_target_path.clear();
    if st.confirmed_root[..] != st.folder_path[..] { clear_close_set(st); return; }
    if kind == ide_state::DIALOG_LOCAL_HISTORY && primary {
        if !restore_local_version(st, tidx, tpath[..], now_ms) {
            show_toast(st, if st.zh { "文件或历史版本已变化，已取消恢复" } else { "File or local version changed. Restore cancelled." }, now_ms);
        }
    } else if kind == ide_state::DIALOG_CLOSE_DIRTY {
        finish_close_set(st, primary, now_ms);
    } else if kind == ide_state::DIALOG_WORKSPACE_TRUST && primary {
        if st.folder_open && tpath[..] == st.folder_path[..] && st.workspace_trusted == st.confirmed_trust {
            set_workspace_trust(st, !st.workspace_trusted, now_ms);
        }
    } else if kind == ide_state::DIALOG_DISCARD_HUNK && primary {
        if st.confirmed_repo[..] != git_root(st) || tidx < 0 || tidx >= st.diff_lines.len || st.diff_rel_path[..] != tpath[..] || st.diff_staged ||
           st.diff_lines[tidx].source_digest[..] != st.confirmed_hunk[..] || file_dirty(st, git_tab_index(st, tpath[..])) {
            show_toast(st, if st.zh { "差异已变化或有未保存修改，已取消" } else { "Changed or dirty target. Discard cancelled." }, now_ms);
            return;
        }
        apply_diff_hunk(st, tidx, true, now_ms);
    } else if kind == ide_state::DIALOG_DISCARD_GIT && primary {
        if st.confirmed_repo[..] != git_root(st) || st.confirmed_disk.len == 0 ||
           file_dirty(st, git_tab_index(st, tpath[..])) || (tidx >= 0 && (tidx >= st.git_changes.len ||
           st.git_changes[tidx].rel_path[..] != tpath[..] || (st.git_changes[tidx].status == ide_state::GIT_UNTRACKED) != st.confirmed_untracked)) {
            show_toast(st, if st.zh { "目标已变化或有未保存修改，已取消" } else { "Changed or dirty target. Discard cancelled." }, now_ms);
            return;
        }
        request_git_action(st, async_worker::GIT_ACT_DISCARD, tpath[..], st.confirmed_disk[..], now_ms, if st.confirmed_untracked { 1 } else { 0 });
    } else if kind == ide_state::DIALOG_DELETE_FILE && primary {
        if tidx >= 0 && tidx < st.tree_entries.len && st.tree_entries[tidx].full_path[..] == tpath[..] {
            st.explorer_delete_idx = tidx;
            st.explorer_delete_path = tpath;
            st.explorer_delete_id = st.confirmed_entry;
            confirm_explorer_delete(st, tidx, now_ms);
        } else {
            show_toast(st, if st.zh { "目标已变化，已取消移到废纸篓" } else { "Target changed. Move to Trash cancelled." }, now_ms);
        }
    } else if kind == ide_state::DIALOG_RESET_SETTINGS && primary {
        reset_settings_to_defaults(st, now_ms);
    } else if kind == ide_state::DIALOG_REPLACE_ALL && primary {
        if search_scope_current(st) && st.pending_replace_generation == st.search_generation && st.search_query[..] == tpath[..] &&
            st.confirmed_replacement[..] == st.search_replace[..] && st.confirmed_preserve_case == st.search_preserve_case {
            run_workspace_replace_all(st, now_ms);
        } else {
            show_toast(st, if st.zh { "搜索条件已更改，请重新确认" } else { "Search changed. Confirm again." }, now_ms);
        }
    }
}

fn reset_picker_selection(st: AppState&) {
    st.palette_sel = 0;
    st.qp_confirm_req = false;
    st.picker_enter_query.clear();
}

fn cancel_quick_pick(st: AppState&) {
    st.picker_document_id = 0;
    st.picker_path_overflow = false;
    reset_picker_selection(st);
    st.quick_open_visible = false;
    if st.active_input == INPUT_QUICK_SEARCH {
        st.active_input = if focused_file(st) >= 0 { INPUT_EDITOR } else { INPUT_NONE };
    }
}

fn open_quick_pick(st: AppState&, mode: i32, initial_prefix: const u8[:] = "") {
    close_file_icon_picker(st);
    st.qp_mode = ide_state::clamp_quickpick_mode(mode);
    st.picker_document_id = 0;
    st.picker_path_overflow = false;
    if st.qp_mode == ide_state::QP_FILES && starts_with(initial_prefix, ">") && st.folder_open {
        tasks_runner::discover_tasks(st.folder_path[..], st.workspace_tasks);
    }
    st.picker_enter_query.clear();
    st.picker_query.clear();
    st.picker_hits.clear();
    st.quick_open_visible = true;
    st.customize_layout_open = false;
    st.status_picker = 0;
    st.branch_picker_open = false;
    st.ctx_kind = ide_state::CTX_NONE;
    reset_picker_selection(st);
    st.active_input = INPUT_QUICK_SEARCH;
    st.quick_search.clear();
    if initial_prefix.len > 0 {
        let n = if initial_prefix.len > 128 { 128 } else { initial_prefix.len };
        st.quick_search.append(initial_prefix[0..n]);
    }
}

fn load_profiles(st: AppState&, now_ms: i64) -> bool {
    var base: u8[>..] = [];
    user_profiles::base_dir(base);
    if !user_profiles::enumerate(base[..], st.profile_list) {
        show_toast(st, if st.zh { "无法读取配置档案" } else { "Cannot read profiles" }, now_ms);
        return false;
    }
    return true;
}

fn open_profiles(st: AppState&, now_ms: i64) {
    st.manage_menu_open = false;
    if load_profiles(st, now_ms) { open_quick_pick(st, ide_state::QP_PROFILES); }
}

fn choose_profile(st: AppState&, index: i64) {
    if index < 0 || index >= st.profile_list.len { return; }
    if st.profile_list[index].id[..] == st.profile.id[..] { cancel_quick_pick(st); }
    else {
        st.profile_target = st.profile_list[index];
        open_quick_pick(st, ide_state::QP_PROFILE_SWITCH);
    }
}

fn name_profile(st: AppState&, rename: bool, now_ms: i64) {
    var base: u8[>..] = [];
    user_profiles::base_dir(base);
    var item = user_profiles::Profile { .. };
    let name = trim(st.quick_search[..]);
    if (rename && st.profile.id.len == 0) ||
       !user_profiles::write_name(base[..], if rename { st.profile.id[..] } else { "" }, name, item) {
        show_toast(st, if st.zh { "名称无效、重复或无法保存配置档案" } else { "Invalid or duplicate name, or profile could not be saved" }, now_ms);
        return;
    }
    if rename {
        st.profile = item;
        open_profiles(st, now_ms);
    } else {
        st.profile_target = item;
        open_quick_pick(st, ide_state::QP_PROFILE_SWITCH);
    }
}

fn confirm_profile_switch(st: AppState&, now_ms: i64) -> bool {
    if !st.quick_open_visible || st.qp_mode != ide_state::QP_PROFILE_SWITCH || st.dialog_kind != ide_state::DIALOG_NONE { return false; }
    var base: u8[>..] = [];
    user_profiles::base_dir(base);
    var current = user_profiles::Profile { .. };
    let known = user_profiles::get(base[..], st.profile_target.id[..], current) && current.name[..] == st.profile_target.name[..];
    var dirty = false;
    for i in st.open_files.len { if file_dirty(st, i) { dirty = true; break; } }
    var busy = st.k_tool_running || st.debug_toolbar_active || st.test_running || st.ws_git_busy;
    for i in st.term_sessions.len { if st.term_sessions[i].alive { busy = true; break; } }
    cancel_quick_pick(st);
    if !profile_policy::can_switch(known, current.id[..] != st.profile.id[..], dirty, busy) {
        if dirty { show_toast(st, if st.zh { "请先保存未保存的文件" } else { "Save unsaved files before switching profiles" }, now_ms); }
        else if busy { show_toast(st, if st.zh { "请先停止任务并关闭终端" } else { "Stop running tasks and close terminals before switching profiles" }, now_ms); }
        else { show_toast(st, if st.zh { "配置档案已变化，请重新选择" } else { "Profile changed. Select it again." }, now_ms); }
        return false;
    }
    // Keep this window open and the selected profile unchanged on failed writes.
    let project_pending = st.workspace_prefs_dirty;
    if !write_dirty_preferences(st, false) {
        st.workspace_prefs_dirty = project_pending;
        st.prefs_dirty = true;
        return false;
    }
    if !write_workspace_state(st) {
        show_toast(st, if st.zh { "无法保存当前工作区，已取消切换" } else { "Cannot save the current workspace. Profile switch cancelled." }, now_ms);
        return false;
    }
    if !user_profiles::choose(base[..], current.id[..]) {
        show_toast(st, if st.zh { "无法切换配置档案" } else { "Cannot switch profiles" }, now_ms);
        return false;
    }
    st.profile_switch = true;
    return true;
}

fn begin_rename_symbol(st: AppState&, now_ms: i64) {
    if !focused_editable(st) { return; }
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len { return; }
    let ebuf .= active_editor_buf_mut(st);
    let line_txt = text_buffer::line_text(ebuf, ebuf.cursor_line);
    var s = if ebuf.cursor_col > line_txt.len { line_txt.len } else { ebuf.cursor_col };
    while s > 0 && ide_state::is_word_byte(line_txt[s - 1]) { s -= 1; }
    var e = s;
    while e < line_txt.len && ide_state::is_word_byte(line_txt[e]) { e += 1; }
    if e <= s {
        show_toast(st, if st.zh { "请先将光标放在符号名称上" } else { "Place cursor on a symbol to rename" }, now_ms);
        return;
    }
    if e - s > 94 {
        show_toast(st, if st.zh { "符号名称过长" } else { "Symbol name is too long" }, now_ms);
        return;
    }
    let wlen = e - s;
    let idx = focused_file(st);
    let id = ensure_document_id(st, idx);
    st.rename_target = lsp_protocol::EditorRequest {
        document_id: id, revision: st.open_files[idx].revision, line: ebuf.cursor_line, col: ebuf.cursor_col, ..
    };
    st.rename_orig.clear();
    st.rename_orig.append(line_txt[s..(s + wlen)]);
    st.rename_buf.clear();
    st.rename_buf.append(line_txt[s..(s + wlen)]);
    st.rename_open = true;
    st.active_input = INPUT_RENAME_SYM;
}

fn commit_rename_symbol(st: AppState&, now_ms: i64) {
    if !st.rename_open { return; }
    let idx = focused_file(st);
    let target = st.rename_target;
    let buf .= active_editor_buf_mut(st);
    if !focused_editable(st) || !document_store::response_current(st.open_files[idx].document_id, st.open_files[idx].revision,
       target.document_id, target.revision) || buf.cursor_line != target.line || buf.cursor_col != target.col {
        st.rename_open = false;
        st.active_input = INPUT_EDITOR;
        show_toast(st, if st.zh { "重命名目标已改变" } else { "Rename target changed" }, now_ms);
        return;
    }
    let old_sym = st.rename_orig[..];
    let new_sym = trim(st.rename_buf[..]);
    if old_sym.len == 0 || new_sym.len == 0 || old_sym == new_sym {
        st.rename_open = false;
        st.active_input = INPUT_EDITOR;
        return;
    }
    if effective_lang_id(st, idx) == ide_state::LANG_K {
        for i in new_sym.len {
            if !ide_state::is_word_byte(new_sym[i]) || (i == 0 && new_sym[i] >= '0' && new_sym[i] <= '9') {
                show_toast(st, if st.zh { "无效的 K 标识符" } else { "Invalid K identifier" }, now_ms);
                return;
            }
        }
    }
    // Prefer real cross-file LSP `textDocument/rename` when server is ready
    if st.active_editor_pane == 0 && workspace_can_run(st) && st.lsp_state == lsp_protocol::LSP_READY && st.workers.started && !st.headless_mode &&
       st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len {
        if st.edit_request_id > 0 || !lsp_matches_document(st, idx) ||
           (st.lsp_change_pending && !send_lsp_did_change_active(st)) {
            show_toast(st, if st.zh { "文档尚未同步，请重试" } else { "Document not synchronized. Retry rename." }, now_ms);
            return;
        }
        st.lsp_change_pending = false;
        let ebuf .= active_editor_buf_mut(st);
        let u16c = lsp_protocol::utf8_col_to_utf16(text_buffer::line_text(ebuf, ebuf.cursor_line), ebuf.cursor_col);
        st.lsp_seq += 1;
        var req = async_worker::LspReq {
            kind: async_worker::LREQ_RENAME, seq: st.lsp_seq,
            line: ebuf.cursor_line, col_u16: u16c, ..
        };
        cpy256(req.path, st.open_files[st.active_file_idx].full_path[..]);
        async_worker::cpy128(req.arg, new_sym);
        if async_worker::send_lsp_req(st.workers, req) {
            st.rename_pending_old.clear();
            st.rename_pending_old.append(old_sym);
            bind_edit_request(st, req.seq, false, false);
            st.rename_open = false;
            st.active_input = INPUT_EDITOR;
            return;
        }
        show_toast(st, if st.zh { "无法提交重命名请求" } else { "Could not queue rename" }, now_ms);
        return;
    }
    let ebuf .= active_editor_buf_mut(st);
    let cnt = text_buffer::replace_all_in_buffer_ex(ebuf, old_sym, new_sym, true, true, false, false, false);
    if cnt > 0 {
        mark_active_editor_dirty(st);
        refresh_active_outline_and_timeline(st);
        var msg: u8[>..] = [];
        msg.append(if st.zh { "已重命名 " } else { "Renamed " });
        format(msg, cnt);
        msg.append(if st.zh { " 处引用" } else { " occurrence(s)" });
        show_toast(st, msg[..], now_ms);
    }
    st.rename_open = false;
    st.active_input = INPUT_EDITOR;
}

// --- Persistent LSP 3.17 Helpers ---

fn document_pane(st: const AppState&, idx: i64) -> i32 {
    if idx < 0 || idx >= st.open_files.len { return -1; }
    if focused_file(st) == idx { return if st.split_editor { st.active_editor_pane } else { 0 }; }
    for p in 4 {
        if pane_file(st, p as! i32) == idx { return p as! i32; }
    }
    return -1;
}

fn language_from_buffer(buf: const text_buffer::TextBuffer&) -> const u8[:] {
    if buf.lines.len == 0 { return ""; }
    return first_line::lookup(text_buffer::line_text(buf, 0));
}

fn snapshot_line_fits(offset: i64, size: i64, capacity: i64) -> bool
    ensures first_line_span: !result || (offset >= 0 && size > 0 && offset + size <= capacity)
    ensures first_line_available: !(offset >= 0 && offset < capacity && size > 0 && size <= capacity - offset) || result
{
    return offset >= 0 && offset < capacity && size > 0 && size <= capacity - offset;
}

fn language_from_document(st: const AppState&, idx: i64) -> const u8[:] {
    if idx < 0 || idx >= st.open_files.len || st.open_files[idx].binary { return ""; }
    let pane = document_pane(st, idx);
    if pane == 0 { return language_from_buffer(st.editor_buf); }
    if pane == 1 { return language_from_buffer(st.split_buf); }
    if pane == 2 { return language_from_buffer(st.grid_buf3); }
    if pane == 3 { return language_from_buffer(st.grid_buf4); }
    let slot = document_store::find_document(st.snapshots[..], st.open_files[idx].document_id);
    if slot < 0 { return ""; }
    let snap = st.snapshots[slot];
    if !snapshot_line_fits(snap.offset, snap.size, st.snapshot_bytes.len) { return ""; }
    return first_line::lookup(st.snapshot_bytes[snap.offset..snap.offset + snap.size]);
}

fn associated_language(st: const AppState&, idx: i64) -> const u8[:] {
    if idx < 0 || idx >= st.open_files.len || st.open_files[idx].lang_override >= 0 { return ""; }
    let full = st.open_files[idx].full_path[..];
    let path = if full.len > 0 { full } else { st.open_files[idx].name[..] };
    let assigned = file_languages::lookup(path);
    if assigned.len > 0 { return assigned; }
    // Keep every explicit path match, including the built-in plaintext
    // extension. Only unknown paths are eligible for content detection.
    if st.open_files[idx].binary || ide_state::detect_lang_id(st.open_files[idx].name[..]) != ide_state::LANG_PLAIN { return ""; }
    let parts = file_icons::split_path(path);
    let name = parts.name[..];
    if ends_with(name, ".txt") || file_icons::language(name) != "plaintext" { return ""; }
    return language_from_document(st, idx);
}

fn effective_lang_id(st: const AppState&, file_idx: i64) -> i32 {
    if file_idx < 0 || file_idx >= st.open_files.len { return ide_state::LANG_PLAIN; }
    let lo = st.open_files[file_idx].lang_override;
    if lo >= 0 { return lo; }
    let assigned = associated_language(st, file_idx);
    if assigned.len > 0 {
        let lexer = ext_declarative::known_lang_id(assigned);
        return if lexer >= 0 { lexer } else { ide_state::LANG_PLAIN };
    }
    return ide_state::detect_lang_id(st.open_files[file_idx].name[..]);
}

// A contributed language may share a lexer with another language or have
// no grammar. Still display its own name and send its ID to the JS host.
fn document_language(st: const AppState&, idx: i64, display: bool) -> const u8[:] {
    let assigned = associated_language(st, idx);
    if assigned.len > 0 {
        if display { return ext_declarative::language_label(assigned); }
        return assigned;
    }
    let lexer = effective_lang_id(st, idx);
    if display { return ide_state::lang_label_by_id(lexer); }
    // The UI groups JavaScript with TypeScript and C++ with C. Extension
    // selectors and editorLangId compare the actual string IDs.
    if idx >= 0 && idx < st.open_files.len && st.open_files[idx].lang_override < 0 {
        let file = st.open_files[idx];
        let parts = file_icons::split_path(if file.full_path.len > 0 { file.full_path[..] } else { file.name[..] });
        let id = file_icons::language(parts.name[..]);
        return if id == "klang" { "k" } else { id };
    }
    if lexer == ide_state::LANG_JAVA { return "java"; }
    if lexer == ide_state::LANG_HTML { return "html"; }
    if lexer == ide_state::LANG_CSS { return "css"; }
    if lexer == ide_state::LANG_SQL { return "sql"; }
    if lexer == ide_state::LANG_YAML { return "yaml"; }
    if lexer == ide_state::LANG_TOML { return "toml"; }
    if lexer == ide_state::LANG_DOCKERFILE { return "dockerfile"; }
    if lexer == ide_state::LANG_DIFF { return "diff"; }
    return lsp_client::lang_id_name(lexer);
}

// Async diagnostics have no sequence. All other responses carry the
// originating request number and must belong to this open or a later request.
fn lsp_response_current(bound: i32, opened: i64, language: i32, seq: i64) -> bool
    ensures lsp_bound_reply: seq == 0 || result == (bound >= 0 && opened > 0 && seq >= opened)
    ensures lsp_bound_diagnostics: seq != 0 || result == (bound >= 0 && opened > 0 && language == bound)
{
    if bound < 0 || opened <= 0 { return false; }
    if seq == 0 { return language == bound; }
    return seq >= opened;
}

fn cancel_code_actions(st: AppState&) {
    st.code_action_request.seq = 0;
    st.lsp_code_actions_open = false;
    st.lsp_code_actions.clear();
    st.lsp_code_action_edits.clear();
    st.code_action_text.clear();
}

fn cancel_cursor_requests(st: AppState&) {
    cancel_code_actions(st);
    st.navigation_request.seq = 0;
    st.reference_request.seq = 0;
    st.completion_request.seq = 0;
    st.signature_request.seq = 0;
    st.deferred_cursor_kind = 0;
}

fn capture_editor_request(st: const AppState&, seq: i64) -> lsp_protocol::EditorRequest {
    let i = st.active_file_idx;
    if i < 0 || i >= st.open_files.len { return lsp_protocol::EditorRequest { .. }; }
    return lsp_protocol::EditorRequest {
        seq: seq, document_id: st.open_files[i].document_id, revision: st.open_files[i].revision,
        line: st.editor_buf.cursor_line, col: st.editor_buf.cursor_col, ..
    };
}

fn editor_request_current(st: const AppState&, ticket: const lsp_protocol::EditorRequest&, seq: i64, cursor: bool) -> bool {
    let i = st.active_file_idx;
    if !workspace_can_run(st) || !lsp_matches_document(st, i) { return false; }
    let same = document_store::response_current(st.open_files[i].document_id, st.open_files[i].revision, ticket.document_id, ticket.revision);
    let focused = st.active_editor_pane == 0 && st.active_input == INPUT_EDITOR &&
        st.editor_buf.cursor_line == ticket.line && st.editor_buf.cursor_col == ticket.col;
    return lsp_protocol::editor_reply_matches(ticket.seq, seq, same, cursor, focused);
}

fn refresh_inline_completion(st: AppState&) {
    st.inline_completion_visible = false;
    st.inline_completion_text.clear();
    st.inline_completion_start = 0;
    if !st.inline_suggest || st.comp_items.len == 0 || !focused_editable(st) { return; }
    let ebuf .= active_editor_buf_mut(st);
    var prefix: u8[..96] = "";
    var start_col: i64 = 0;
    if !code_intel::ident_prefix_at_cursor(ebuf, prefix, start_col) { return; }
    let idx = ide_state::clamp_completion_idx(st.comp_sel, st.comp_items.len);
    let label = if st.comp_items[idx].insert_text.len > 0 { st.comp_items[idx].insert_text[..] } else { st.comp_items[idx].label[..] };
    if label.len <= prefix.len || label[0..prefix.len] != prefix[..] { return; }
    st.inline_completion_text.append(label[prefix.len..label.len]);
    st.inline_completion_start = start_col;
    st.inline_completion_visible = st.inline_completion_text.len > 0;
}

fn clear_inline_completion(st: AppState&) {
    st.inline_completion_visible = false;
    st.inline_completion_text.clear();
    st.inline_completion_start = 0;
}

fn apply_completion_reply(st: AppState&, seq: i64, items: const lsp_client::LspCompletionItem[>..]&) -> bool {
    if !editor_request_current(st, st.completion_request, seq, true) {
        if st.completion_request.seq == seq { st.completion_request.seq = 0; }
        return false;
    }
    st.completion_request.seq = 0;
    if items.len == 0 { clear_inline_completion(st); return false; }
    st.comp_items.clear();
    for i in items.len {
        var ci = ide_state::CompletionItem {
            kind: if items[i].kind == 3 || items[i].kind == 2 { ide_state::COMP_FN }
                  else if items[i].kind == 22 || items[i].kind == 7 { ide_state::COMP_STRUCT }
                  else if items[i].kind == 14 { ide_state::COMP_KEYWORD }
                  else { ide_state::COMP_LOCAL },
            score: 100 - (i as! i32),
            ..
        };
        let ln = if items[i].label.len > 96 { 96 } else { items[i].label.len };
        if ln > 0 { ci.label.append(items[i].label[0..ln]); }
        let dn = if items[i].detail.len > 64 { 64 } else { items[i].detail.len };
        if dn > 0 { ci.detail.append(items[i].detail[0..dn]); }
        if items[i].insert_text.len > 0 {
            strip_lsp_snippet(items[i].insert_text[..], ci.insert_text);
        }
        st.comp_items.push(ci);
    }
    st.comp_open = true;
    st.comp_sel = ide_state::clamp_completion_idx(st.comp_sel, st.comp_items.len);
    refresh_inline_completion(st);
    return true;
}

fn apply_signature_reply(st: AppState&, seq: i64, ok: bool, label: const u8[:], doc: const u8[:], active: i32) -> bool {
    if !editor_request_current(st, st.signature_request, seq, true) {
        if st.signature_request.seq == seq { st.signature_request.seq = 0; }
        return false;
    }
    st.signature_request.seq = 0;
    st.lsp_sig_open = ok && label.len > 0 && label.len <= 256 && doc.len <= 256;
    st.lsp_sig_label.clear();
    st.lsp_sig_doc.clear();
    if !st.lsp_sig_open { return false; }
    st.lsp_sig_label.append(label);
    st.lsp_sig_doc.append(doc);
    st.lsp_sig_param = active;
    return true;
}

fn apply_inlay_reply(st: AppState&, seq: i64, hints: const lsp_client::LspInlayHint[>..]&) -> bool {
    if !editor_request_current(st, st.hint_request, seq, false) { return false; }
    st.hint_request.seq = 0;
    st.lsp_inlay_hints.clear();
    if !st.lsp_inlay_enabled { return false; }
    for hint in hints {
        if hint.label.len == 0 || hint.line < 0 || hint.line >= st.editor_buf.lines.len { continue; }
        let line = text_buffer::line_text(st.editor_buf, hint.line);
        if hint.col_u16 < 0 || hint.col_u16 > line.len { continue; }
        let pos = lsp_protocol::utf16_col_to_utf8(line, hint.col_u16);
        let actual = lsp_protocol::utf8_col_to_utf16(line, pos);
        if lsp_protocol::valid_hint_position(hint.line, st.editor_buf.lines.len, hint.col_u16, actual) {
            st.lsp_inlay_hints.push(hint);
        }
    }
    return true;
}

fn request_active_semantic_tokens(st: AppState&, fp: const u8[:]) {
    st.semantic_token_request.seq = 0;
    if !st.semantic_colors || st.headless_mode || !st.workers.started || !workspace_can_run(st) ||
       !lsp_matches_document(st, st.active_file_idx) || st.lsp_state != lsp_protocol::LSP_READY { return; }
    st.lsp_seq += 1;
    var req = async_worker::LspReq { kind: async_worker::LREQ_SEMANTIC_TOKENS, seq: st.lsp_seq, lang_id: st.lsp_bound_lang, .. };
    cpy256(req.path, fp);
    if async_worker::send_lsp_req(st.workers, req) { st.semantic_token_request = capture_editor_request(st, req.seq); }
}

fn request_active_hints(st: AppState&, fp: const u8[:]) {
    st.hint_request.seq = 0;
    request_active_semantic_tokens(st, fp);
    if !st.lsp_inlay_enabled { return; }
    st.lsp_seq += 1;
    var req = async_worker::LspReq {
        kind: async_worker::LREQ_INLAY_HINTS, seq: st.lsp_seq,
        line: 0, end_line: st.editor_buf.lines.len, ..
    };
    cpy256(req.path, fp);
    if async_worker::send_lsp_req(st.workers, req) { st.hint_request = capture_editor_request(st, req.seq); }
}

fn pending_editor_sequence(st: const AppState&, ticket: const lsp_protocol::EditorRequest&) -> i64 {
    if ticket.seq > 0 && editor_request_current(st, ticket, ticket.seq, true) { return ticket.seq; }
    return 0;
}

fn show_inline_progress(st: AppState&, now_ms: i64) -> bool {
    var seq = pending_editor_sequence(st, st.navigation_request);
    if seq == 0 && !st.lsp_code_actions_open { seq = pending_editor_sequence(st, st.code_action_request); }
    if seq == 0 { seq = pending_editor_sequence(st, st.reference_request); }
    if seq == 0 { seq = pending_editor_sequence(st, st.completion_request); }
    if seq == 0 { seq = pending_editor_sequence(st, st.signature_request); }
    if seq != st.progress_request_seq || now_ms < st.progress_since_ms || st.progress_since_ms < 0 {
        st.progress_request_seq = seq;
        st.progress_since_ms = now_ms;
    }
    return lsp_protocol::inline_progress_due(seq, st.lsp_state == lsp_protocol::LSP_READY, st.progress_since_ms, now_ms);
}

fn consume_navigation_reply(st: AppState&, seq: i64) -> bool {
    if st.navigation_request.seq != seq { return false; }
    let current = editor_request_current(st, st.navigation_request, seq, true);
    st.navigation_request.seq = 0;
    return current;
}

fn request_cursor_feature(st: AppState&, kind: i32) {
    if st.headless_mode || !st.workers.started || !workspace_can_run(st) ||
       st.active_editor_pane != 0 || !lsp_matches_document(st, st.active_file_idx) ||
       st.lsp_state != lsp_protocol::LSP_READY { return; }
    cancel_cursor_requests(st);
    // A pending didChange must reach the FIFO before a position in the new text.
    if st.lsp_change_pending {
        st.deferred_cursor_kind = kind;
        st.deferred_cursor = capture_editor_request(st, st.lsp_bound_seq);
        return;
    }
    let line = st.editor_buf.cursor_line;
    if line < 0 || line >= st.editor_buf.lines.len { return; }
    let full = text_buffer::line_full_slice(text_buffer::ovf_arena_ref(st.editor_buf.arena_slot), st.editor_buf.lines[line]);
    let col = lsp_protocol::utf8_col_to_utf16(full, st.editor_buf.cursor_col);
    st.lsp_seq += 1;
    var req = async_worker::LspReq { kind: kind, seq: st.lsp_seq, lang_id: st.lsp_bound_lang, line: line, col_u16: col, .. };
    req.hierarchy_incoming = true;
    cpy256(req.path, st.lsp_bound_path[..]);
    if !async_worker::send_lsp_req(st.workers, req) { return; }
    if kind == async_worker::LREQ_DOCUMENT_LINK || kind == async_worker::LREQ_DEFINITION {
        st.navigation_request = capture_editor_request(st, req.seq);
    } else if kind == async_worker::LREQ_COMPLETION { st.completion_request = capture_editor_request(st, req.seq); }
    else if kind == async_worker::LREQ_REFERENCES || kind == async_worker::LREQ_CALL_HIERARCHY || kind == async_worker::LREQ_TYPE_HIERARCHY { st.reference_request = capture_editor_request(st, req.seq); }
    else if kind == async_worker::LREQ_SIGNATURE { st.signature_request = capture_editor_request(st, req.seq); }
}

fn clear_lsp_binding(st: AppState&) {
    cancel_cursor_requests(st);
    st.hint_request.seq = 0;
    st.semantic_token_request.seq = 0;
    st.lsp_semantic_tokens.clear();
    st.comp_open = false;
    st.outline_seq = 0;
    st.lsp_bound_lang = -1;
    st.lsp_bound_seq = 0;
    st.lsp_bound_id.clear();
    st.lsp_bound_path.clear();
    st.lsp_server_name.clear();
    st.supports_document_links = false;
    st.supports_code_actions = false;
    st.lsp_state = lsp_protocol::LSP_STOPPED;
    st.lsp_diags.clear();
    st.lsp_inlay_hints.clear();
    st.lsp_hover_open = false;
    st.hover_request.seq = 0;
    st.lsp_sig_open = false;
    st.lsp_code_actions_open = false;
    if !st.edit_via_host && st.edit_request_id > 0 {
        st.edit_request_id = 0;
        st.save_after_format = false;
    }
}

fn close_lsp_document(st: AppState&) -> bool {
    if st.lsp_bound_lang < 0 { return true; }
    if !st.headless_mode && st.workers.started {
        st.lsp_seq += 1;
        var req = async_worker::LspReq { kind: async_worker::LREQ_DID_CLOSE, seq: st.lsp_seq, .. };
        cpy256(req.path, st.lsp_bound_path[..]);
        if !async_worker::send_lsp_req(st.workers, req) {
            // Keep the old binding until its close has entered the FIFO.
            st.lsp_change_pending = true;
            st.lsp_change_due_ms = time::monotonic_ns() / 1000000 + 180;
            return false;
        }
    }
    clear_lsp_binding(st);
    return true;
}

fn lsp_matches_document(st: const AppState&, idx: i64) -> bool {
    return st.lsp_bound_lang >= 0 && idx >= 0 && idx < st.open_files.len && !st.open_files[idx].binary &&
        st.lsp_bound_path[..] == st.open_files[idx].full_path[..] && st.lsp_bound_lang == effective_lang_id(st, idx) &&
        st.lsp_bound_id[..] == document_language(st, idx, false);
}

fn send_lsp_did_open_active(st: AppState&) {
    if !workspace_can_run(st) || st.headless_mode || !st.workers.started { return; }
    // Reloading the same document keeps its LSP session and pending format
    // requests. Reopening it would move the state back to STARTING and make
    // an immediate Save fall through to a direct disk write.
    if st.active_file_idx >= 0 && lsp_matches_document(st, st.active_file_idx) &&
       (st.lsp_state == lsp_protocol::LSP_READY || st.lsp_state == lsp_protocol::LSP_STARTING) { return; }
    if !close_lsp_document(st) { return; }
    let idx = st.active_file_idx;
    if idx < 0 || idx >= st.open_files.len || st.open_files[idx].binary { return; }
    let fp = st.open_files[idx].full_path[..];
    let lid = effective_lang_id(st, idx);
    if lid != ide_state::LANG_K && lid != ide_state::LANG_RUST && lid != ide_state::LANG_TS &&
       lid != ide_state::LANG_PYTHON && lid != ide_state::LANG_C && lid != ide_state::LANG_GO {
        return;
    }
    let root = if st.folder_open && st.folder_path.len > 0 { st.folder_path[..] } else { "." };
    let language = document_language(st, idx, false);
    if fp.len == 0 || fp.len > 256 || root.len > 256 || language.len > 128 { return; }
    var txt: u8[>..] = [];
    text_buffer::serialize_text(st.editor_buf, txt);
    st.lsp_doc_ver += 1;
    st.lsp_seq += 1;
    if !async_worker::send_lsp_doc_text(st.workers, async_worker::LREQ_DID_OPEN, st.lsp_seq, lid, st.lsp_doc_ver, root, fp, txt[..], language) {
        st.lsp_change_pending = true;
        st.lsp_change_due_ms = time::monotonic_ns() / 1000000 + 180;
        return;
    }
    st.lsp_bound_lang = lid;
    st.lsp_bound_seq = st.lsp_seq;
    cpy256(st.lsp_bound_path, fp);
    st.lsp_bound_id.append(language);
    st.lsp_state = lsp_protocol::LSP_STARTING;
    request_active_hints(st, fp);
    request_active_outline(st, fp);
}

fn request_active_outline(st: AppState&, fp: const u8[:]) {
    st.outline_seq = 0;
    st.lsp_seq += 1;
    var req = async_worker::LspReq { kind: async_worker::LREQ_DOC_SYMBOLS, seq: st.lsp_seq, .. };
    cpy256(req.path, fp);
    if async_worker::send_lsp_req(st.workers, req) {
        st.outline_seq = st.lsp_seq;
        st.outline_id = st.open_files[st.active_file_idx].document_id;
        st.outline_revision = st.open_files[st.active_file_idx].revision;
    }
}

fn apply_outline_response(st: AppState&, seq: i64, path: const u8[:], symbols: const lsp_client::LspSymbolItem[>..]&) -> bool {
    let idx = st.active_file_idx;
    if idx < 0 || idx >= st.open_files.len || seq <= 0 || seq != st.outline_seq ||
       st.open_files[idx].full_path[..] != path || !workspace_can_run(st) ||
       !document_store::response_current(st.open_files[idx].document_id, st.open_files[idx].revision, st.outline_id, st.outline_revision) { return false; }
    st.outline_seq = 0;
    // Keep the local outline if the provider returns no usable locations.
    var items: ide_state::OutlineSymbol[>..] = [];
    for sym in symbols {
        if items.len >= 64 { break; }
        if sym.name.len == 0 || !ide_state::valid_outline_line(sym.line, st.editor_buf.lines.len) ||
           (sym.path.len > 0 && sym.path[..] != path) { continue; }
        var item = ide_state::OutlineSymbol { line: sym.line, kind: ide_state::outline_kind(sym.kind), .. };
        item.name.append(sym.name[..]);
        var pos = items.len;
        items.push(item);
        while pos > 0 && items[pos - 1].line > sym.line
            invariant pos >= 0 && pos < items.len
            decreases pos
        {
            items[pos] = items[pos - 1];
            pos -= 1;
        }
        items[pos] = item;
    }
    if items.len == 0 { return false; }
    st.outline_symbols.clear();
    for item in items { st.outline_symbols.push(item); }
    if st.outline_sort_mode != ide_state::OUTLINE_SORT_POSITION {
        sort_outline_symbols(st, st.outline_sort_mode);
    }
    return true;
}

fn outline_comes_before(a: const ide_state::OutlineSymbol&, b: const ide_state::OutlineSymbol&, mode: i32) -> bool {
    if mode == ide_state::OUTLINE_SORT_NAME {
        let an = a.name[..];
        let bn = b.name[..];
        let lim = if an.len < bn.len { an.len } else { bn.len };
        for i in lim {
            var ca = an[i];
            var cb = bn[i];
            if ca >= 'A' && ca <= 'Z' { ca += 32; }
            if cb >= 'A' && cb <= 'Z' { cb += 32; }
            if ca != cb { return ca < cb; }
        }
        if an.len != bn.len { return an.len < bn.len; }
        return a.line < b.line;
    }
    if mode == ide_state::OUTLINE_SORT_KIND {
        if a.kind != b.kind { return a.kind < b.kind; }
        return a.line < b.line;
    }
    return a.line < b.line;
}

fn sort_outline_symbols(st: AppState&, mode: i32) {
    st.outline_sort_mode = ide_state::clamp_outline_sort(mode);
    for i in 1..st.outline_symbols.len {
        let item = st.outline_symbols[i];
        var pos = i;
        while pos > 0 && outline_comes_before(item, st.outline_symbols[pos - 1], st.outline_sort_mode) {
            st.outline_symbols[pos] = st.outline_symbols[pos - 1];
            pos -= 1;
        }
        st.outline_symbols[pos] = item;
    }
}

fn select_outline_symbol(st: AppState&, index: i64) -> bool {
    if index < 0 || index >= st.outline_symbols.len { return false; }
    let line = st.outline_symbols[index].line;
    if !ide_state::valid_outline_line(line, st.editor_buf.lines.len) { return false; }
    st.active_editor_pane = 0;
    st.editor_buf.cursor_line = line;
    st.editor_buf.cursor_col = 0;
    st.editor_scroll_line = if line > 4 { line - 4 } else { 0 };
    st.active_input = INPUT_EDITOR;
    record_nav_location(st);
    return true;
}

fn request_lsp_ws_symbols(st: AppState&, query: const u8[:]) {
    if st.headless_mode || !st.workers.started || st.lsp_state != lsp_protocol::LSP_READY { return; }
    st.lsp_seq += 1;
    var req = async_worker::LspReq { kind: async_worker::LREQ_WS_SYMBOLS, seq: st.lsp_seq, .. };
    let n = if query.len > 95 { 95 } else { query.len };
    req.arg.append(query[0..n]);
    let _ = async_worker::send_lsp_req(st.workers, req);
}

fn parse_cli_target(arg: const u8[:], out_path: u8[..256]&, out_line: i64&, out_col: i64&) {
    out_path.clear();
    var path: u8[>..] = [];
    parse_resource_target(arg, path, out_line, out_col);
    if !resource_opener::target_fits(path.len, 256) { out_line = 0; out_col = 0; return; }
    out_path.append(path[..]);
}

fn parse_resource_target(arg: const u8[:], out_path: u8[>..]&, out_line: i64&, out_col: i64&) {
    out_path.clear();
    out_line = 0;
    out_col = 0;
    if !resource_opener::target_fits(arg.len, resource_opener::MAX_URI) { return; }
    if starts_with(arg, "file://") {
        let _ = resource_opener::decode_file_uri(arg, out_path, out_line, out_col);
        return;
    }
    if find(arg, "://") >= 0 { return; }
    var p_end = arg.len;
    if !os::file_exists(arg) && !os::is_dir(arg) {
        // Try stripping `:line` or `:line:col` suffix
        var c1: i64 = -1;
        var c2: i64 = -1;
        var k = arg.len - 1;
        while k > 0 {
            if arg[k] == '/' { break; }
            if arg[k] == ':' {
                if c2 < 0 { c2 = k; }
                else if c1 < 0 { c1 = k; break; }
            }
            k -= 1;
        }
        if c1 > 0 && c2 > c1 + 1 {
            let l1 = resource_opener::position(arg[(c1 + 1)..c2]);
            let l2 = resource_opener::position(arg[(c2 + 1)..arg.len]);
            if l1 > 0 && l2 >= 0 {
                p_end = c1;
                out_line = l1;
                out_col = l2;
            }
        } else if c2 > 0 {
            let l1 = resource_opener::position(arg[(c2 + 1)..arg.len]);
            if l1 > 0 {
                p_end = c2;
                out_line = l1;
            }
        }
    }
    if !resource_opener::target_fits(p_end, resource_opener::MAX_LOCAL) { out_line = 0; out_col = 0; return; }
    out_path.append(arg[0..p_end]);
}

fn open_local_location(st: AppState&, path: const u8[:], line: i64, col: i64) -> bool {
    if !resource_opener::target_fits(path.len, resource_opener::MAX_LOCAL) || !os::file_exists(path) || os::is_dir(path) { return false; }
    record_nav_location(st);
    grid_focus_group(st, 0);
    let suppress = st.nav_suppress;
    st.nav_suppress = true;
    let name = file_basename(path);
    open_file_by_full_path(st, path, name[..text_buffer::snap_utf8_boundary(name, 128)]);
    st.nav_suppress = suppress;
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len || st.open_files[st.active_file_idx].full_path[..] != path { return false; }
    if line > 0 && st.editor_buf.lines.len > 0 {
        let li = text_buffer::clamp_line(line - 1, st.editor_buf.lines.len);
        let text = text_buffer::line_full_slice(text_buffer::ovf_arena_ref(st.editor_buf.arena_slot), st.editor_buf.lines[li]);
        st.editor_buf.cursor_line = li;
        st.editor_buf.cursor_col = lsp_protocol::utf16_col_to_utf8(text, if col > 0 { col - 1 } else { 0 });
        text_buffer::clear_selection(st.editor_buf);
        text_buffer::clear_extra_cursors(st.editor_buf);
        st.editor_scroll_line = text_buffer::clamp_scroll_top(if li > 6 { li - 6 } else { 0 }, st.editor_buf.lines.len, 32);
    }
    st.active_input = INPUT_EDITOR;
    record_nav_location(st);
    return true;
}

// Resolve before changing workspace state. A later folder argument must never
// discard tabs already opened for earlier file arguments.
fn collect_launch_target(plan: resource_opener::LaunchPlan&, arg: const u8[:]) {
    var raw: u8[>..] = [];
    var target = resource_opener::LaunchTarget { .. };
    parse_resource_target(arg, raw, target.line, target.col);
    if raw.len == 0 || raw.len > resource_opener::MAX_LOCAL { plan.rejected = true; return; }
    var path: u8[>..] = [];
    if raw[0] == '/' {
        path.append(raw[..]);
    } else {
        if !cwd(path) || path.len == 0 { plan.rejected = true; return; }
        if path[path.len - 1] != '/' { path.push('/'); }
        let begin = resource_opener::relative_start(raw[..]);
        if raw[begin..] != "." { path.append(raw[begin..]); }
    }
    let kind = stat_kind(path[..], true);
    let length = if kind == 2 && path.len > 0 { resource_opener::folder_end(path[..]) } else { path.len };
    if !resource_opener::launch_target_valid(length, kind == 2, kind == 1, target.line) {
        plan.rejected = true;
        return;
    }
    target.path.append(path[0..length]);
    if kind == 2 { plan.folders.push(target); }
    else { plan.files.push(target); }
}

fn open_launch_plan(st: AppState&, plan: const resource_opener::LaunchPlan&, now_ms: i64) -> bool {
    if plan.folders.len == 0 && plan.files.len == 0 { return false; }
    var ok = !plan.rejected;
    enter_workspace(st);
    for i in plan.folders.len {
        let path = plan.folders[i].path[..];
        if i == 0 {
            if resource_opener::choose_launch_folder(st.folder_open, st.folder_path[..] == path, true) &&
               !open_folder_path(st, path, now_ms, plan.files.len == 0) { return false; }
        } else if workspace_roots::root_index(st.workspace_roots[..], path) < 0 {
            if !os::is_dir(path) || !workspace_roots::add_root(st.workspace_roots, path, "", kense_storage::is_workspace_trusted(path)) { ok = false; }
            else { st.workspace_dirty = true; }
        }
    }
    for i in plan.files.len {
        let path = plan.files[i].path[..];
        if resource_opener::choose_launch_folder(st.folder_open, false, false) {
            var sl = path.len - 1;
            while sl > 0 && path[sl] != '/' { sl -= 1; }
            if sl > 0 && sl <= 256 && !open_folder_path(st, path[0..sl], now_ms, false) { ok = false; continue; }
        }
        if !open_local_location(st, path, plan.files[i].line, plan.files[i].col) { ok = false; }
        else { st.workspace_dirty = true; }
    }
    return ok;
}

fn accept_window_launch(st: AppState&, plan: const resource_opener::LaunchPlan&, now_ms: i64) -> bool {
    if plan.rejected || st.profile_switch || st.quit_confirmed { return false; }
    if plan.folders.len == 0 && plan.files.len == 0 { return true; }
    let replacing = plan.folders.len > 0 && (!st.folder_open || st.folder_path[..] != plan.folders[0].path[..]);
    var dirty = st.editor_buf.dirty;
    for i in st.open_files.len { if file_dirty(st, i) { dirty = true; break; } }
    var busy = st.k_tool_running || st.debug_toolbar_active || st.test_running || st.ws_git_busy;
    for i in st.term_sessions.len { if st.term_sessions[i].alive { busy = true; break; } }
    let modal = st.dialog_kind != ide_state::DIALOG_NONE || st.settings_mode == ide_state::SETTINGS_MODAL;
    if !window_routing::can_accept(modal, replacing, dirty, busy) {
        show_toast(st, if st.zh { "请先完成当前操作并保存更改，再打开新工作区" } else { "Finish the current operation and save your changes before switching workspaces." }, now_ms);
        return false;
    }
    if st.quick_open_visible { cancel_quick_pick(st); }
    close_context_menu(st);
    let ok = open_launch_plan(st, plan, now_ms);
    if !ok { show_toast(st, if st.zh { "无法打开启动目标" } else { "Could not open launch target" }, now_ms); }
    return ok;
}

fn open_cli_target(st: AppState&, arg: const u8[:], now_ms: i64) -> bool {
    var plan = resource_opener::LaunchPlan { .. };
    collect_launch_target(plan, arg);
    return open_launch_plan(st, plan, now_ms);
}

fn open_resource_link(st: AppState&, value: const u8[:], line: i64, col: i64, now_ms: i64) -> bool {
    if resource_opener::web_uri(value) {
        if !st.headless_mode && platform_adapter::open_url(value) { return true; }
        show_toast(st, if st.zh { "无法在浏览器中打开链接" } else { "Could not open link in browser" }, now_ms);
        return false;
    }
    var path: u8[>..] = [];
    var ln = line;
    var column = col;
    if starts_with(value, "file://") {
        if !resource_opener::decode_file_uri(value, path, ln, column) { path.clear(); }
    } else if value.len > 0 && find(value, "://") < 0 {
        if value[0] != '/' && st.folder_open && st.folder_path.len > 0 {
            path.append(st.folder_path[..]);
            if path[path.len - 1] != '/' { path.push('/'); }
        }
        if starts_with(value, "./") { path.append(value[2..]); } else { path.append(value); }
    }
    if path.len > 0 && open_local_location(st, path[..], ln, column) { return true; }
    show_toast(st, if st.zh { "无法打开链接目标" } else { "Could not open link target" }, now_ms);
    return false;
}

// A recognized link consumes the gesture even if its target has vanished.
fn follow_editor_link(st: AppState&, now_ms: i64) -> bool {
    if st.active_editor_pane != 0 || st.active_file_idx < 0 { return false; }
    let li = st.editor_buf.cursor_line;
    if li < 0 || li >= st.editor_buf.lines.len { return false; }
    let text = text_buffer::line_full_slice(text_buffer::ovf_arena_ref(st.editor_buf.arena_slot), st.editor_buf.lines[li]);
    var url: u8[>..] = [];
    if !resource_opener::link_at(text, st.editor_buf.cursor_col, true, url) {
        if !st.supports_document_links { return false; }
        request_cursor_feature(st, async_worker::LREQ_DOCUMENT_LINK);
        return st.navigation_request.seq > 0 || st.deferred_cursor_kind == async_worker::LREQ_DOCUMENT_LINK;
    }
    cancel_cursor_requests(st);
    let _ = open_resource_link(st, url[..], 0, 0, now_ms);
    return true;
}

fn reload_open_file_if_clean(st: AppState&, rel_path: const u8[:]) {
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len { return; }
    let cur = st.open_files[st.active_file_idx];
    if cur.dirty || st.editor_buf.dirty { return; }
    let fp = cur.full_path[..];
    let tail_match = fp.len > rel_path.len && fp[fp.len - rel_path.len - 1] == '/' && fp[(fp.len - rel_path.len)..fp.len] == rel_path;
    if fp == rel_path || cur.name[..] == rel_path || tail_match {
        var raw: u8[>..] = [];
        if os::read_file(cur.full_path[..], raw) {
            let saved_line = st.editor_buf.cursor_line;
            let saved_col = st.editor_buf.cursor_col;
            text_buffer::load_text(st.editor_buf, raw[..]);
            st.editor_buf.cursor_line = text_buffer::clamp_line(saved_line, st.editor_buf.lines.len);
            st.editor_buf.cursor_col = text_buffer::clamp_col(saved_col, text_buffer::line_text(st.editor_buf, st.editor_buf.cursor_line).len);
            st.lex_states_dirty = true;
        }
    }
}

fn send_lsp_did_change_active(st: AppState&) -> bool {
    if !workspace_can_run(st) || st.headless_mode || !st.workers.started { return false; }
    if !lsp_matches_document(st, st.active_file_idx) {
        send_lsp_did_open_active(st);
        return false;
    }
    if st.lsp_state != lsp_protocol::LSP_READY && st.lsp_state != lsp_protocol::LSP_STARTING { return false; }
    let fp = st.open_files[st.active_file_idx].full_path[..];
    let lid = effective_lang_id(st, st.active_file_idx);
    var txt: u8[>..] = [];
    text_buffer::serialize_text(st.editor_buf, txt);
    st.lsp_doc_ver += 1;
    st.lsp_seq += 1;
    let root = if st.folder_open && st.folder_path.len > 0 { st.folder_path[..] } else { "." };
    if !async_worker::send_lsp_doc_text(st.workers, async_worker::LREQ_DID_CHANGE, st.lsp_seq, lid, st.lsp_doc_ver, root, fp, txt[..]) { return false; }
    let deferred = st.deferred_cursor_kind;
    st.deferred_cursor_kind = 0;
    if deferred != 0 && editor_request_current(st, st.deferred_cursor, st.lsp_bound_seq, true) {
        request_cursor_feature(st, deferred);
    }
    request_active_hints(st, fp);
    request_active_outline(st, fp);
    return true;
}

fn request_lsp_hover_at(st: AppState&, line: i64, byte_col: i64) {
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len { return; }
    if line < 0 || line >= st.editor_buf.lines.len { return; }
    // When paused in Live DAP debugger, also evaluate hovered identifier via DAP!
    if st.dap_state == debug_state::DBG_PAUSED && st.workers.started && !st.headless_mode {
        let ltxt = text_buffer::line_text(st.editor_buf, line);
        var s = if byte_col > ltxt.len { ltxt.len } else { byte_col };
        while s > 0 && ide_state::is_word_byte(ltxt[s - 1]) { s -= 1; }
        var e = s;
        while e < ltxt.len && ide_state::is_word_byte(ltxt[e]) { e += 1; }
        if e > s {
            st.dap_seq += 1;
            var dreq = async_worker::DapReq { kind: async_worker::DREQ_EVAL, seq: st.dap_seq, frame_id: st.dap_active_frame, eval_tag: 2, .. };
            cpy256(dreq.expr, ltxt[s..e]);
            let _ = async_worker::send_dap_req(st.workers, dreq);
            st.lsp_hover_line = line;
            st.lsp_hover_col = byte_col;
            return;
        }
    }
    if st.headless_mode || !st.workers.started || st.lsp_state != lsp_protocol::LSP_READY { return; }
    let _ = ensure_document_id(st, st.active_file_idx);
    let u16c = lsp_protocol::utf8_col_to_utf16(text_buffer::line_text(st.editor_buf, line), byte_col);
    st.lsp_seq += 1;
    var req = async_worker::LspReq { kind: async_worker::LREQ_HOVER, seq: st.lsp_seq, line: line, col_u16: u16c, .. };
    cpy256(req.path, st.open_files[st.active_file_idx].full_path[..]);
    if async_worker::send_lsp_req(st.workers, req) {
        st.hover_request = capture_editor_request(st, req.seq);
    }
}

fn action_current(st: const AppState&) -> bool {
    return editor_request_current(st, st.code_action_request, st.code_action_request.seq, true);
}

fn request_lsp_code_actions_at_cursor(st: AppState&, now_ms: i64) {
    if st.active_editor_pane != 0 || !workspace_can_run(st) { return; }
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len { return; }
    if st.headless_mode || !st.workers.started || st.lsp_state != lsp_protocol::LSP_READY || !st.supports_code_actions {
        show_toast(st, if st.zh { "当前无可用的快速修复" } else { "No quick fixes available" }, now_ms);
        return;
    }
    cancel_code_actions(st);
    let idx = st.active_file_idx;
    if !lsp_matches_document(st, idx) || (st.lsp_change_pending && !send_lsp_did_change_active(st)) {
        show_toast(st, if st.zh { "文档尚未同步" } else { "Document is not synchronized" }, now_ms);
        return;
    }
    st.lsp_change_pending = false;
    let _ = ensure_document_id(st, idx);
    let ebuf .= active_editor_buf_mut(st);
    let u16c = lsp_protocol::utf8_col_to_utf16(text_buffer::line_text(ebuf, ebuf.cursor_line), ebuf.cursor_col);
    st.lsp_seq += 1;
    var req = async_worker::LspReq {
        kind: async_worker::LREQ_CODE_ACTIONS, seq: st.lsp_seq, lang_id: st.lsp_bound_lang,
        line: ebuf.cursor_line, col_u16: u16c, ..
    };
    cpy256(req.path, st.open_files[idx].full_path[..]);
    if async_worker::send_lsp_req(st.workers, req) {
        st.code_action_request = capture_editor_request(st, req.seq);
    } else {
        show_toast(st, if st.zh { "无法请求快速修复" } else { "Could not request quick fixes" }, now_ms);
    }
}

fn reset_project_services(st: AppState&) {
    st.workspace_root_epoch = workspace_roots::next_root_epoch(st.workspace_root_epoch);
    close_task_terminals(st);
    st.edit_request_id = 0;
    cancel_code_actions(st);
    st.lsp_code_actions_open = false;
    st.save_after_format = false;
    st.ext_sync_pending = false;
    st.lsp_change_pending = false;
    st.auto_check_pending = false;
    st.ws_git_busy = false;
    if st.agent_running { cancel_active_agent(st, time::monotonic_ns() / 1000000); }
    st.test_running = false;
    st.ext_gallery_loading = false;
    st.ext_search_pending = false;
    st.k_tool_running = false;
    st.ext_fmt_rx_buf.clear();
    clear_lsp_binding(st);
    st.debug_toolbar_active = false;
    st.debug_paused = false;
    st.dap_state = debug_state::DBG_IDLE;
    st.dap_stopped_line = 0;
    st.dap_frames.clear();
    st.dap_vars.clear();
    st.diagnostics.clear();
    st.search_pending = false;
    st.search_status = k_tools::SEARCH_OK;
    if st.ide_nav == kense_workspace::IDE_NAV_SEARCH { reset_list(st); }
    st.search_hits.clear();
    st.quick_search_hits.clear();
    st.picker_seq = document_store::next_identity(st.picker_seq);
    st.picker_status = k_tools::SEARCH_OK;
    st.picker_enter_query.clear();
    st.picker_query.clear();
    st.picker_hits.clear();
    st.ws_search_seq += 1;
    st.ws_git_seq += 1;
    st.ws_watch_seq += 1;
    st.last_watch_sig = 0;
    if st.webview_active { close_webview_panel(st); }
    st.ext_progress.clear();
    if st.workers.started { async_worker::reset_workspace_workers(st.workers); }
}

const TRUST_BANNER_HEIGHT: f32 = 30.0;

fn workbench_content_top(st: const AppState&) -> f32 {
    return if trust_banner_visible(st) { 40.0 + TRUST_BANNER_HEIGHT } else { 40.0 };
}

fn trust_banner_visible(st: const AppState&) -> bool {
    return workspace_policy::show_trust_banner(st.folder_open && st.folder_path.len > 0, st.workspace_trusted, st.trust_banner_hidden);
}

fn activate_trust_banner(st: AppState&, dismiss: bool, now_ms: i64) {
    if !workspace_policy::banner_action_allowed(trust_banner_visible(st), has_blocking_overlay(st),
        st.last_banner_root[..] == st.folder_path[..]) { return; }
    if !dismiss {
        prompt_workspace_trust(st, now_ms);
        return;
    }
    if !kense_storage::set_banner_dismissed(st.folder_path[..], true) {
        show_toast(st, if st.zh { "无法保存提示偏好" } else { "Could not save banner preference." }, now_ms);
        return;
    }
    st.trust_banner_hidden = true;
}

fn prompt_workspace_trust(st: AppState&, now_ms: i64) {
    if !st.folder_open {
        show_toast(st, if st.zh { "请先打开工作区" } else { "Open a folder first." }, now_ms);
        return;
    }
    open_confirm_dialog(st, ide_state::DIALOG_WORKSPACE_TRUST, -1, st.folder_path[..],
        if st.workspace_trusted { if st.zh { "撤销工作区信任？" } else { "Revoke workspace trust?" } }
        else { if st.zh { "信任此工作区？" } else { "Trust workspace?" } }, st.folder_path[..], now_ms);
}

fn set_workspace_trust(st: AppState&, trusted: bool, now_ms: i64) {
    if !st.folder_open || st.folder_path.len == 0 || trusted == st.workspace_trusted { return; }
    if !kense_storage::set_workspace_trusted(st.folder_path[..], trusted) {
        show_toast(st, if st.zh { "无法保存工作区信任设置" } else { "Could not persist workspace trust." }, now_ms);
        return;
    }
    reset_project_services(st);
    st.workspace_trusted = trusted;
    // A later revocation starts a fresh restricted session.
    st.trust_banner_hidden = false;
    let _ = kense_storage::set_banner_dismissed(st.folder_path[..], false);
    let root_idx = workspace_roots::root_index(st.workspace_roots[..], st.folder_path[..]);
    if root_idx >= 0 { st.workspace_roots[root_idx].trusted = trusted; }
    st.terminal_shell.clear();
    st.terminal_shell.append(st.user_shell[..]);
    if trusted {
        var prefs = kense_storage::DesktopPrefs { .. };
        if kense_storage::load_workspace_settings(st.folder_path[..], prefs) && prefs.terminal_shell.len > 0 {
            st.terminal_shell.clear();
            st.terminal_shell.append(prefs.terminal_shell[..]);
        }
    }
    ext_registry::discover_all(st.folder_path[..], st.extensions, true);
    invalidate_language_registry(st);
    if trusted && st.active_file_idx >= 0 {
        send_lsp_did_open_active(st);
        sync_active_doc_to_exthost(st, "open");
    }
    show_toast(st, if trusted { if st.zh { "已信任工作区" } else { "Trusted workspace." } }
        else { if st.zh { "已撤销信任，进入受限模式" } else { "Trust revoked. Restricted mode." } }, now_ms);
}

fn add_workspace_root(st: AppState&, path: const u8[:], label: const u8[:] = "", trusted: bool = false) -> bool {
    if !workspace_roots::add_root(st.workspace_roots, path, label, trusted) { return false; }
    st.active_workspace_root = workspace_roots::root_index(st.workspace_roots[..], path);
    return true;
}

fn workspace_request_root_id(st: const AppState&) -> i64 {
    if st.active_workspace_root < 0 || st.active_workspace_root >= st.workspace_roots.len { return 0; }
    return st.active_workspace_root + 1;
}

fn allow_project_command(st: AppState&, now_ms: i64) -> bool {
    if workspace_can_run(st) { return true; }
    show_toast(st, if st.zh { "受限模式。请通过命令面板信任工作区后再运行" } else { "Restricted mode. Use Workspace: Trust in the command palette." }, now_ms);
    return false;
}

fn can_start_service(folder_open: bool, trusted: bool) -> bool
    ensures restricted: !folder_open || trusted || !result
    ensures trusted_allowed: !trusted || result
    ensures standalone: folder_open || result
{
    return !folder_open || trusted;
}

fn workspace_can_run(st: const AppState&) -> bool {
    return can_start_service(st.folder_open, st.workspace_trusted);
}

fn bind_edit_request(st: AppState&, seq: i64, via_host: bool, save_after: bool) {
    st.edit_request_id = ensure_document_id(st, st.active_file_idx);
    st.edit_revision = st.open_files[st.active_file_idx].revision;
    st.edit_request_seq = seq;
    st.edit_via_host = via_host;
    st.save_after_format = save_after;
}

fn current_edit_request(st: const AppState&, seq: i64, via_host: bool) -> bool {
    let idx = st.active_file_idx;
    if idx < 0 || idx >= st.open_files.len || st.active_editor_pane != 0 || !workspace_can_run(st) ||
       st.edit_via_host != via_host || st.edit_request_seq != seq || st.open_files[idx].read_only { return false; }
    return document_store::response_current(st.open_files[idx].document_id, st.open_files[idx].revision,
                                            st.edit_request_id, st.edit_revision);
}

fn accept_edit_response(st: AppState&, seq: i64, via_host: bool, now_ms: i64) -> bool {
    if current_edit_request(st, seq, via_host) { return true; }
    // An old response must never cancel a newer save or consume its text.
    if st.edit_request_id > 0 && st.edit_request_seq == seq && st.edit_via_host == via_host {
        st.ext_fmt_rx_buf.clear();
        st.edit_request_id = 0;
        if st.save_after_format {
            st.save_after_format = false;
            show_toast(st, if st.zh { "文档已变化，已取消格式化保存" } else { "Document changed. Format on save cancelled." }, now_ms);
        }
    }
    return false;
}

fn begin_format(st: AppState&, save_after: bool, now_ms: i64) -> bool {
    let idx = st.active_file_idx;
    if idx < 0 || idx >= st.open_files.len || st.active_editor_pane != 0 || st.open_files[idx].read_only ||
       st.headless_mode || !st.workers.started || !workspace_can_run(st) { return false; }
    let fp = st.open_files[idx].full_path[..];
    if fp.len == 0 || fp.len > 256 { return false; }
    if st.lsp_state == lsp_protocol::LSP_READY && send_lsp_did_change_active(st) {
        st.lsp_change_pending = false;
        st.lsp_seq += 1;
        var req = async_worker::LspReq { kind: async_worker::LREQ_FORMAT, seq: st.lsp_seq, tab_size: indent_size(st, st.active_file_idx) as! i32, .. };
        cpy256(req.path, fp);
        if async_worker::send_lsp_req(st.workers, req) {
            bind_edit_request(st, req.seq, false, save_after);
            show_toast(st, if st.zh { "正在格式化文档..." } else { "Formatting document..." }, now_ms);
            return true;
        }
    }
    if !ends_with(st.open_files[idx].name[..], ".k") && trigger_ext_format_active(st, now_ms) {
        bind_edit_request(st, st.ext_host_seq, true, save_after);
        return true;
    }
    return false;
}

fn format_active_document(st: AppState&, now_ms: i64) {
    if !begin_format(st, false, now_ms) {
        show_toast(st, if st.zh { "当前文档没有可用的格式化服务" } else { "No formatter available for this document." }, now_ms);
    }
}

fn finish_edit_request(st: AppState&, ok: bool, now_ms: i64) {
    let save = st.save_after_format;
    st.save_after_format = false;
    st.edit_request_id = 0;
    if !ok {
        show_toast(st, if st.zh { "无法安全应用编辑，未写入磁盘" } else { "Edit rejected. No file was written." }, now_ms);
    } else if save {
        let _ = save_document(st, st.active_file_idx, now_ms);
    }
}

// Compile the entire edit into a single undoable change, preserving overflow lines.
fn replace_buffer_contents(st: AppState&, content: const u8[:]) -> bool {
    let buf .= st.editor_buf;
    if !text_buffer::can_save(buf) || text_buffer::count_lines_capped(content) > text_buffer::MAX_BUF_LINES { return false; }
    var before: u8[>..] = [];
    text_buffer::serialize_text(buf, before);
    if before[..] == content { return true; }
    text_buffer::replace_line_range_with_undo(buf, 0, buf.lines.len - 1, content, buf.cursor_line, 0);
    mark_active_editor_dirty(st);
    refresh_active_outline_and_timeline(st);
    return true;
}

fn edit_offset(buf: const text_buffer::TextBuffer&, offsets: const i64[:], line: i64, u16col: i64) -> i64 {
    if line < 0 || line >= buf.lines.len || u16col < 0 { return -1; }
    let bytes = text_buffer::line_full_slice(text_buffer::ovf_arena_ref(buf.arena_slot), buf.lines[line]);
    let col = lsp_protocol::utf16_col_to_utf8(bytes, u16col);
    if col < 0 || col > bytes.len || lsp_protocol::utf8_col_to_utf16(bytes, col) != u16col { return -1; }
    return offsets[line] + col;
}

// Without versions for other files reject a multi-document batch before changing bytes.
fn apply_lsp_text_edits(st: AppState&, edits: const lsp_client::LspTextEdit[>..]&, now_ms: i64, from_action: bool = false) -> i64 {
    let idx = st.active_file_idx;
    if edits.len == 0 || idx < 0 || idx >= st.open_files.len || st.active_editor_pane != 0 ||
       st.open_files[idx].binary || st.open_files[idx].read_only || !text_buffer::can_save(st.editor_buf) { return 0; }
    let fp = st.open_files[idx].full_path[..];
    var sorted: lsp_client::LspTextEdit[>..] = [];
    for i in edits.len {
        if edits[i].start_line < 0 || edits[i].end_line < 0 || edits[i].start_u16 < 0 || edits[i].end_u16 < 0 { return 0; }
        if edits[i].path.len > 0 && edits[i].path[..] != fp {
            show_toast(st, if st.zh { "跨文件编辑缺少版本信息，已取消" } else { "Unversioned workspace edit rejected." }, now_ms);
            return 0;
        }
        sorted.push(edits[i]);
    }
    for i in 1..sorted.len {
        let key = sorted[i];
        var j = i;
        while j > 0 && lsp_protocol::edit_comes_after(sorted[j - 1].start_line, sorted[j - 1].start_u16, key.start_line, key.start_u16) {
            sorted[j] = sorted[j - 1];
            j -= 1;
        }
        sorted[j] = key;
    }
    var before: u8[>..] = [];
    var offsets: i64[>..] = [];
    for i in st.editor_buf.lines.len {
        if i > 0 { before.push(10); }
        offsets.push(before.len);
        before.append(text_buffer::line_full_slice(text_buffer::ovf_arena_ref(st.editor_buf.arena_slot), st.editor_buf.lines[i]));
    }
    var next: u8[>..] = [];
    var pos: i64 = 0;
    for i in sorted.len {
        let ed = sorted[i];
        let start = edit_offset(st.editor_buf, offsets[..], ed.start_line, ed.start_u16);
        let end = edit_offset(st.editor_buf, offsets[..], ed.end_line, ed.end_u16);
        if !document_store::ordered_range(pos, start, end, before.len) { return 0; }
        next.append(before[pos..start]);
        if from_action {
            if ed.text_off < 0 || ed.text_len < 0 || ed.text_off > st.code_action_text.len ||
               ed.text_len > st.code_action_text.len - ed.text_off { return 0; }
            next.append(st.code_action_text[ed.text_off..ed.text_off + ed.text_len]);
        } else {
            let nt = lsp_client::edit_new_text(ed);
            if ed.text_off >= 0 && nt.len != ed.text_len { return 0; }
            next.append(nt);
        }
        pos = end;
    }
    next.append(before[pos..]);
    if !replace_buffer_contents(st, next[..]) { return 0; }
    return sorted.len;
}

fn apply_lsp_code_action(st: AppState&, idx: i64, now_ms: i64) {
    if !st.lsp_code_actions_open || !action_current(st) || idx < 0 || idx >= st.lsp_code_actions.len {
        cancel_code_actions(st);
        return;
    }
    let ca = st.lsp_code_actions[idx];
    let start = ca.edit_start as i64;
    let count = ca.edit_count as i64;
    var applied: i64 = 0;
    if lsp_protocol::action_span_valid(start, count, st.lsp_code_action_edits.len) {
        var sub: lsp_client::LspTextEdit[>..] = [];
        for i in count { sub.push(st.lsp_code_action_edits[start + i]); }
        applied = apply_lsp_text_edits(st, sub, now_ms, true);
    }
    cancel_code_actions(st);
    if applied == 0 { show_toast(st, if st.zh { "无法应用快速修复" } else { "Could not apply quick fix" }, now_ms); }
}

// --- Live DAP Debugger Controller Actions ---

fn fill_dap_bps_tx(st: const AppState&) {
    async_worker::g_dap_bps_tx.clear();
    for i in st.breakpoints.len {
        let b = st.breakpoints[i];
        var req = dap_client::DapBreakpointReq { line: b.line, enabled: b.enabled, status: b.status, .. };
        var full: u8[>..] = [];
        if b.rel_path.len > 0 && b.rel_path[0] == '/' {
            full.append(b.rel_path[..]);
        } else if st.folder_open && st.folder_path.len > 0 {
            full.append(st.folder_path[..]);
            if full[full.len - 1] != '/' { full.push('/'); }
            full.append(b.rel_path[..]);
        } else {
            full.append(b.rel_path[..]);
        }
        if !breakpoint_path_fits(b.rel_path.len, full.len) { continue; }
        dap_client::cp256(req.path, full[..]);
        dap_client::cp128(req.condition, b.condition[..]);
        async_worker::g_dap_bps_tx.push(req);
    }
}

fn start_live_debug(st: AppState&, cfg_idx: i32, now_ms: i64) {
    if !allow_project_command(st, now_ms) { return; }
    let focused = focused_file(st);
    let act_fp = if focused >= 0 && focused < st.open_files.len {
        st.open_files[focused].full_path[..]
    } else { "" };
    // Resolve file variables on every launch. A reordered or removed selection
    // must not silently dispatch a different launch configuration at its index.
    var selected: u8[..64] = "";
    if cfg_idx >= 0 && cfg_idx < st.dap_configs.len { selected = st.dap_configs[cfg_idx].name; }
    dap_client::load_launch_configs(st.folder_path[..], act_fp, st.dap_configs);
    if st.dap_configs.len == 0 {
        show_toast(st, if st.zh { "未找到调试目标，请检查 launch.json" } else { "No debug target found. Check launch.json." }, now_ms);
        return;
    }
    if cfg_idx < 0 || cfg_idx >= st.dap_configs.len ||
       (selected.len > 0 && selected[..] != st.dap_configs[cfg_idx].name[..]) {
        st.debug_config_idx = 0;
        show_toast(st, if st.zh { "调试配置已更改，请重新选择" } else { "Debug configuration changed. Select a target again." }, now_ms);
        return;
    }
    let cfg = st.dap_configs[cfg_idx];
    let prog = if cfg.program.len > 0 { cfg.program[..] } else { act_fp };
    if cfg.invalid_target || !dap_client::launch_value_fits(prog.len, false, false) {
        show_toast(st, if st.zh { "调试目标或参数无效，请检查当前文件和 launch.json" } else { "Invalid debug target or arguments. Check the active file and launch.json." }, now_ms);
        return;
    }
    st.debug_toolbar_active = true;
    st.dap_state = debug_state::DBG_LAUNCHING;
    st.debug_paused = false;
    st.ide_bottom_panel = true;
    st.ide_bottom_tab = BOTTOM_TAB_DEBUG_CONSOLE;
    if st.headless_mode || !st.workers.started { return; }

    fill_dap_bps_tx(st);
    st.dap_seq += 1;
    var req = async_worker::DapReq {
        kind: async_worker::DREQ_START, seq: st.dap_seq,
        stop_on_entry: cfg.stop_on_entry, ..
    };
    cpy256(req.path, prog);
    cpy256(req.cwd, if cfg.cwd.len > 0 { cfg.cwd[..] } else { st.folder_path[..] });
    async_worker::cpy128(req.adapter_cmd, cfg.adapter_cmd[..]);
    dap_client::cp64(req.adapter_arg1, cfg.adapter_arg1[..]);
    dap_client::cp32(req.adapter_type, cfg.adapter_type[..]);
    dap_client::cp16(req.request, cfg.request[..]);
    dap_client::cp256(req.args_json, cfg.args_json[..]);
    if !async_worker::send_dap_req(st.workers, req) {
        st.debug_toolbar_active = false;
        st.dap_state = debug_state::DBG_IDLE;
        show_toast(st, if st.zh { "调试请求未发送，请稍后重试" } else { "Debug request not sent. Retry later." }, now_ms);
        return;
    }
    show_toast(st, if st.zh { "正在启动实时调试会话..." } else { "Starting live debug session..." }, now_ms);
}

fn stop_live_debug(st: AppState&, now_ms: i64) {
    st.debug_toolbar_active = false;
    st.debug_paused = false;
    st.dap_state = debug_state::DBG_IDLE;
    st.dap_stopped_line = 0;
    st.dap_frames.clear();
    st.dap_vars.clear();
    if st.workers.started && !st.headless_mode {
        st.dap_seq += 1;
        let _ = async_worker::send_dap_req(st.workers, async_worker::DapReq { kind: async_worker::DREQ_STOP, seq: st.dap_seq, .. });
    }
    show_toast(st, if st.zh { "调试会话已停止" } else { "Debug session stopped" }, now_ms);
}

fn dap_cmd(st: AppState&, kind: i32) {
    if !st.workers.started || st.headless_mode { return; }
    st.dap_seq += 1;
    let _ = async_worker::send_dap_req(st.workers, async_worker::DapReq { kind: kind, seq: st.dap_seq, frame_id: st.dap_active_frame, .. });
}

fn path_within_workspace(root: const u8[:], candidate: const u8[:]) -> bool {
    if root.len == 0 || candidate.len <= root.len { return false; }
    var start: i64 = 0;
    for i in candidate.len {
        if candidate[i] == '/' {
            if candidate[start..i] == ".." { return false; }
            start = i + 1;
        }
    }
    if candidate[start..] == ".." { return false; }
    if !starts_with(candidate, root) { return false; }
    return candidate[root.len] == '/' || root[root.len - 1] == '/';
}

fn dap_select_frame(st: AppState&, frame_id: i64) {
    st.dap_active_frame = frame_id;
    for i in st.dap_frames.len {
        if st.dap_frames[i].id == frame_id && st.dap_frames[i].path.len > 0 {
            open_file_by_full_path(st, st.dap_frames[i].path[..], file_basename(st.dap_frames[i].path[..]));
            let ln = text_buffer::clamp_line(st.dap_frames[i].line - 1, st.editor_buf.lines.len);
            st.editor_buf.cursor_line = ln;
            st.editor_scroll_line = text_buffer::clamp_scroll_top(ln - 6, st.editor_buf.lines.len, 24);
            break;
        }
    }
    if st.workers.started && !st.headless_mode {
        st.dap_seq += 1;
        let _ = async_worker::send_dap_req(st.workers, async_worker::DapReq { kind: async_worker::DREQ_SELECT_FRAME, seq: st.dap_seq, frame_id: frame_id, .. });
    }
}

fn dap_expand_var(st: AppState&, var_ref: i64, depth: i32) {
    if var_ref <= 0 || !st.workers.started || st.headless_mode { return; }
    st.dap_seq += 1;
    let _ = async_worker::send_dap_req(st.workers, async_worker::DapReq {
        kind: async_worker::DREQ_EXPAND_VAR, seq: st.dap_seq,
        var_ref: var_ref, depth: depth, ..
    });
}

fn dap_refresh_watches(st: AppState&) {
    if st.dap_state != debug_state::DBG_PAUSED || !st.workers.started || st.headless_mode { return; }
    for i in st.debug_watches.len {
        if st.debug_watches[i].expr.len > 0 {
            st.dap_seq += 1;
            var req = async_worker::DapReq {
                kind: async_worker::DREQ_EVAL, seq: st.dap_seq,
                frame_id: st.dap_active_frame, eval_tag: 1, watch_idx: i as! i32, ..
            };
            cpy256(req.expr, st.debug_watches[i].expr[..]);
            let _ = async_worker::send_dap_req(st.workers, req);
        }
    }
}

// --- Real Open VSX Marketplace & Dual-Layer Extension Controller Actions ---

fn is_ext_id_installed(st: const AppState&, id: const u8[:]) -> bool {
    for i in st.extensions.len {
        if st.extensions[i].installed && st.extensions[i].id[..] == id { return true; }
    }
    return false;
}

fn reload_extensions(st: AppState&) {
    refresh_file_associations(st);
    ext_registry::discover_all(st.folder_path[..], st.extensions, true);
    invalidate_language_registry(st);
    if !st.headless_mode && st.workers.started {
        request_openvsx_query(st, 1);
    }
}

fn request_openvsx_query(st: AppState&, page: i64 = 1) {
    if st.headless_mode || !st.workers.started { return; }
    let p = ext_model::clamp_page_number(page);
    st.ext_gallery_seq += 1;
    st.ext_gallery_loading = true;
    st.ext_gallery_err.clear();
    st.ext_gallery_last_q.clear();
    if st.ext_search.len > 0 { st.ext_gallery_last_q.append(st.ext_search[..]); }
    let _ = async_worker::send_ext_query(st.workers, st.ext_gallery_seq, st.ext_search[..], st.ext_filter_mode, p, 24);
}

fn schedule_openvsx_search(st: AppState&, now_ms: i64) {
    if st.headless_mode || !st.workers.started { return; }
    st.ext_search_pending = true;
    st.ext_search_due_ms = now_ms + 260;
}

fn request_openvsx_install(st: AppState&, gallery_idx: i32, now_ms: i64) {
    if gallery_idx < 0 || gallery_idx >= st.ext_gallery.len { return; }
    if st.ext_installing_id.len > 0 {
        show_toast(st, if st.zh { "正在安装另一个扩展，请稍候..." } else { "Another extension install is in progress..." }, now_ms);
        return;
    }
    let item = st.ext_gallery[gallery_idx];
    if is_ext_id_installed(st, item.id[..]) { return; }
    if st.headless_mode || !st.workers.started { return; }
    st.ext_install_seq += 1;
    st.ext_installing_id.clear();
    let n = if item.id.len > 96 { 96 } else { item.id.len };
    if n > 0 { st.ext_installing_id.append(item.id[0..n]); }
    let _ = async_worker::send_ext_install(st.workers, st.ext_install_seq, item);
    var msg: u8[..160] = "";
    msg.append(if st.zh { "正在从 Open VSX 下载安装: " } else { "Downloading from Open VSX: " });
    let dn = if item.display_name.len > 96 { 96 } else { item.display_name.len };
    if dn > 0 { msg.append(item.display_name[0..dn]); }
    show_toast(st, msg[..], now_ms);
}

fn request_openvsx_readme(st: AppState&, gallery_idx: i32) {
    if gallery_idx < 0 || gallery_idx >= st.ext_gallery.len { return; }
    st.ext_detail_readme.clear();
    st.ext_detail_changelog.clear();
    if st.headless_mode || !st.workers.started { return; }
    st.ext_readme_seq += 1;
    let _ = async_worker::send_ext_readme(st.workers, st.ext_readme_seq, st.ext_gallery[gallery_idx]);
}

fn open_gallery_detail(st: AppState&, gidx: i32) {
    if gidx < 0 || gidx >= st.ext_gallery.len { return; }
    st.ext_detail_is_gallery = true;
    st.ext_detail_gallery_idx = gidx;
    st.ext_detail_idx = -1;
    st.ext_active_tab = 0;
    st.ext_editor_tab = 0;
    if st.settings_mode == ide_state::SETTINGS_TAB { st.settings_mode = ide_state::SETTINGS_CLOSED; }
    request_openvsx_readme(st, gidx);
}

fn open_installed_ext_detail(st: AppState&, idx: i32) {
    if idx < 0 || idx >= st.extensions.len { return; }
    st.ext_detail_is_gallery = false;
    st.ext_detail_gallery_idx = -1;
    st.ext_detail_idx = idx;
    st.ext_active_tab = idx;
    st.ext_editor_tab = 0;
    if st.settings_mode == ide_state::SETTINGS_TAB { st.settings_mode = ide_state::SETTINGS_CLOSED; }
}

fn request_ext_activate(st: AppState&, idx: i32, now_ms: i64) {
    if !allow_project_command(st, now_ms) { return; }
    if idx < 0 || idx >= st.extensions.len { return; }
    let em = st.extensions[idx];
    if !em.installed || !em.enabled || !em.has_main_js || em.dir_path.len == 0 { return; }
    if st.headless_mode || !st.workers.started { return; }
    st.ext_host_seq += 1;
    let ws = if st.folder_open && st.folder_path.len > 0 { st.folder_path[..] } else { "." };
    let _ = async_worker::send_ext_activate(st.workers, st.ext_host_seq, ws, em.dir_path[..], em.id[..]);
    show_toast(st, if st.zh { "正在启动扩展宿主..." } else { "Activating extension..." }, now_ms);
}

fn trigger_ext_format_active(st: AppState&, now_ms: i64) -> bool {
    if !workspace_can_run(st) { return false; }
    if st.headless_mode || !st.workers.started { return false; }
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len { return false; }
    // Ensure at least one installed JS extension is present
    var has_js = false;
    for i in st.extensions.len {
        if st.extensions[i].installed && st.extensions[i].enabled && st.extensions[i].has_main_js {
            has_js = true;
            if st.extensions[i].activation_ms < 0 {
                let ws = if st.folder_open && st.folder_path.len > 0 { st.folder_path[..] } else { "." };
                st.ext_host_seq += 1;
                let _ = async_worker::send_ext_activate(st.workers, st.ext_host_seq, ws, st.extensions[i].dir_path[..], st.extensions[i].id[..]);
            }
        }
    }
    if !has_js { return false; }
    let f = st.open_files[st.active_file_idx];
    let lname = document_language(st, st.active_file_idx, false);
    var full_text: u8[>..] = [];
    text_buffer::serialize_text(active_editor_buf_mut(st), full_text);
    st.ext_fmt_rx_buf.clear();
    st.ext_host_seq += 1;
    if !async_worker::send_ext_format(st.workers, st.ext_host_seq, f.full_path[..], lname, full_text[..], indent_size(st, st.active_file_idx) as! i32) { return false; }
    show_toast(st, if st.zh { "正在通过扩展格式化..." } else { "Formatting via extension..." }, now_ms);
    return true;
}

fn apply_installed_color_theme(st: AppState&, theme_idx: i64, now_ms: i64) -> bool {
    if theme_idx < 0 || theme_idx >= ext_declarative::theme_count() { return false; }
    let entry = ext_declarative::theme_at(theme_idx);
    var loaded = ext_theme_loader::LoadedColorTheme { .. };
    if !ext_theme_loader::load_color_theme(entry, loaded) {
        show_toast(st, if st.zh { "无法解析该颜色主题 JSON" } else { "Failed to load color theme JSON" }, now_ms);
        return false;
    }
    st.active_color_theme = loaded;
    st.dark = loaded.is_dark;
    st.appearance_dirty = true;
    st.color_theme_rev += 1;
    var msg: u8[..160] = "";
    msg.append(if st.zh { "已应用颜色主题: " } else { "Applied color theme: " });
    let ln = if loaded.label.len > 96 { 96 } else { loaded.label.len };
    if ln > 0 { msg.append(loaded.label[0..ln]); }
    if !st.auto_save_in_progress { show_toast(st, msg[..], now_ms); }
    return true;
}

fn apply_extension_first_theme(st: AppState&, ext_id: const u8[:], now_ms: i64) -> bool {
    for i in ext_declarative::theme_count() {
        let te = ext_declarative::theme_at(i);
        if te.ext_id[..] == ext_id {
            return apply_installed_color_theme(st, i, now_ms);
        }
    }
    return false;
}

fn reset_default_color_theme(st: AppState&, now_ms: i64) {
    change_theme(st, ide_state::THEME_SYSTEM);
    show_toast(st, if st.zh { "已恢复 KStudio 默认主题" } else { "Reset to KStudio default theme" }, now_ms);
}

fn toggle_extension_enabled(st: AppState&, idx: i32, now_ms: i64) {
    if idx < 0 || idx >= st.extensions.len { return; }
    st.extensions[idx].enabled = !st.extensions[idx].enabled;
    let _ = ext_registry::save_disabled_state(st.extensions);
    ext_registry::discover_all(st.folder_path[..], st.extensions, true);
    invalidate_language_registry(st);
    show_toast(st, if st.extensions[idx].enabled {
        if st.zh { "已启用扩展" } else { "Extension enabled" }
    } else {
        if st.zh { "已禁用扩展" } else { "Extension disabled" }
    }, now_ms);
}

fn install_extension_from_picker(st: AppState&, now_ms: i64) {
    var picked: u8[>..] = [];
    if platform_adapter::pick_folder(picked) && picked.len > 0 {
        if ext_registry::install_from_local_dir(picked[..], st.folder_path[..], st.extensions) {
            invalidate_language_registry(st);
            show_toast(st, if st.zh { "已从本地目录安装扩展" } else { "Installed extension from local folder" }, now_ms);
        } else {
            show_toast(st, if st.zh { "所选目录缺少 kstudio-ext.json / package.json" } else { "Missing kstudio-ext.json or package.json" }, now_ms);
        }
    }
}

fn install_vsix_from_picker(st: AppState&, now_ms: i64) {
    var picked: u8[>..] = [];
    if platform_adapter::pick_file(picked) && picked.len > 0 {
        var inst_dir: u8[>..] = [];
        var err: u8[>..] = [];
        if open_vsx::install_local_vsix(picked[..], inst_dir, err) {
            ext_registry::discover_all(st.folder_path[..], st.extensions, true);
            invalidate_language_registry(st);
            show_toast(st, if st.zh { "已从 VSIX 文件安装扩展" } else { "Installed extension from VSIX" }, now_ms);
        } else {
            show_toast(st, if err.len > 0 { err[..] } else { if st.zh { "VSIX 安装失败" } else { "VSIX install failed" } }, now_ms);
        }
    }
}

fn enable_all_extensions(st: AppState&, now_ms: i64) {
    for i in st.extensions.len {
        if st.extensions[i].installed { st.extensions[i].enabled = true; }
    }
    let _ = ext_registry::save_disabled_state(st.extensions);
    ext_registry::discover_all(st.folder_path[..], st.extensions, true);
    invalidate_language_registry(st);
    show_toast(st, if st.zh { "已启用全部扩展" } else { "Enabled all extensions" }, now_ms);
}

fn disable_all_user_extensions(st: AppState&, now_ms: i64) {
    for i in st.extensions.len {
        if st.extensions[i].installed && !st.extensions[i].is_builtin {
            st.extensions[i].enabled = false;
        }
    }
    let _ = ext_registry::save_disabled_state(st.extensions);
    ext_registry::discover_all(st.folder_path[..], st.extensions, true);
    invalidate_language_registry(st);
    show_toast(st, if st.zh { "已禁用全部用户扩展" } else { "Disabled all user extensions" }, now_ms);
}

fn set_ext_filter_query(st: AppState&, query: const u8[:]) {
    st.ext_search.clear();
    let n = if query.len > 128 { 128 } else { query.len };
    if n > 0 { st.ext_search.append(query[0..n]); }
    st.ext_filter_mode = 0;
    request_openvsx_query(st, 1);
}

fn uninstall_extension_idx(st: AppState&, idx: i32, now_ms: i64) {
    if idx < 0 || idx >= st.extensions.len || st.extensions[idx].is_builtin || !st.extensions[idx].installed { return; }
    var id_copy: u8[..96] = "";
    id_copy.append(st.extensions[idx].id[..]);
    if ext_registry::uninstall_extension(id_copy[..], st.folder_path[..], st.extensions) {
        invalidate_language_registry(st);
        if st.active_color_theme.valid {
            // If uninstalled extension provided active theme, check if any theme entry still exists
            var still = false;
            for i in ext_declarative::theme_count() {
                if ext_declarative::theme_at(i).label[..] == st.active_color_theme.label[..] { still = true; break; }
            }
            if !still {
                st.active_color_theme = ext_theme_loader::LoadedColorTheme { .. };
                st.color_theme_rev += 1;
            }
        }
        st.ext_active_tab = -1;
        st.ext_detail_idx = -1;
        st.ext_detail_is_gallery = false;
        show_toast(st, if st.zh { "已卸载扩展" } else { "Extension uninstalled" }, now_ms);
    }
}

fn record_nav_location(st: AppState&) {
    if st.nav_suppress || st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len { return; }
    let f = st.open_files[st.active_file_idx];
    let ln = st.editor_buf.cursor_line;
    if st.nav_pos >= 0 && st.nav_pos < st.nav_history.len {
        let cur = st.nav_history[st.nav_pos];
        if cur.full_path[..] == f.full_path[..] && cur.line == ln {
            st.nav_history[st.nav_pos].column = st.editor_buf.cursor_col;
            return;
        }
        // Truncate forward stack
        if st.nav_pos + 1 < st.nav_history.len {
            st.nav_history.resize(st.nav_pos + 1);
        }
    }
    if st.nav_history.len >= 48 {
        for i in 1..st.nav_history.len { st.nav_history[i - 1] = st.nav_history[i]; }
        st.nav_history.resize(st.nav_history.len - 1);
    }
    var loc = NavLocation { column: st.editor_buf.cursor_col, line: ln, .. };
    local_fs::copy_512(loc.full_path, f.full_path[..]);
    local_fs::copy_128(loc.name, f.name[..]);
    st.nav_history.push(loc);
    st.nav_pos = st.nav_history.len - 1;
}

fn nav_can_back(st: const AppState&) -> bool {
    return ide_state::history_target(st.nav_pos, st.nav_history.len, false) >= 0;
}

fn nav_can_forward(st: const AppState&) -> bool {
    return ide_state::history_target(st.nav_pos, st.nav_history.len, true) >= 0;
}

fn navigate_history(st: AppState&, forward: bool) {
    let target = ide_state::history_target(st.nav_pos, st.nav_history.len, forward);
    if target < 0 { return; }
    let loc = st.nav_history[target];
    st.nav_suppress = true;
    open_file_by_full_path(st, loc.full_path[..], loc.name[..]);
    st.nav_suppress = false;
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len ||
       st.open_files[st.active_file_idx].full_path[..] != loc.full_path[..] { return; }
    st.nav_pos = target;
    st.active_editor_pane = 0;
    st.editor_buf.cursor_line = text_buffer::clamp_line(loc.line, st.editor_buf.lines.len);
    let row = text_buffer::line_full_slice(text_buffer::ovf_arena_ref(st.editor_buf.arena_slot), st.editor_buf.lines[st.editor_buf.cursor_line]);
    st.editor_buf.cursor_col = text_buffer::snap_utf8_boundary(row, loc.column);
    text_buffer::clear_selection(st.editor_buf);
    text_buffer::clear_extra_cursors(st.editor_buf);
    st.editor_scroll_line = text_buffer::clamp_scroll_top(st.editor_buf.cursor_line - 5, st.editor_buf.lines.len, 24);
    st.active_input = INPUT_EDITOR;
}

fn nav_go_back(st: AppState&) { navigate_history(st, false); }
fn nav_go_forward(st: AppState&) { navigate_history(st, true); }

fn git_root(st: const AppState&) -> const u8[:] {
    let idx = st.git_active_repo;
    if idx >= 0 && idx < st.git_repos.len { return st.git_repos[idx][..]; }
    return st.folder_path[..];
}

fn git_relative_path(st: const AppState&, full: const u8[:]) -> const u8[:] {
    let root = git_root(st);
    if !st.folder_open || !path_within_workspace(root, full) { return ""; }
    for i in st.git_repos.len {
        let other = st.git_repos[i][..];
        if other.len > root.len && path_within_workspace(other, full) { return ""; }
    }
    let start = if root[root.len - 1] == '/' { root.len } else { root.len + 1 };
    if full.len <= start || full.len - start > 256 { return ""; }
    return full[start..];
}

fn active_file_rel_path(st: const AppState&) -> const u8[:] {
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len { return ""; }
    return git_relative_path(st, st.open_files[st.active_file_idx].full_path[..]);
}

fn git_tab_index(st: const AppState&, rel: const u8[:]) -> i64 {
    if rel.len == 0 { return -1; }
    for i in st.open_files.len {
        if git_relative_path(st, st.open_files[i].full_path[..]) == rel { return i; }
    }
    return -1;
}

fn open_git_file(st: AppState&, rel: const u8[:]) {
    let root = git_root(st);
    if !git_ops::valid_diff_path(root, rel) || root.len + rel.len + 1 > 512 { return; }
    let full = str(root, "/", rel);
    open_file_by_full_path(st, full, file_basename(full));
}

fn refresh_git_status(st: AppState&) {
    if !st.folder_open || st.folder_path.len == 0 {
        st.git_is_repo = false;
        st.git_ahead = 0;
        st.git_behind = 0;
        st.git_changes.clear();
        st.git_branches.clear();
        st.git_commits.clear();
        st.editor_gutter_marks.clear();
        return;
    }
    if st.workers.started && !st.headless_mode {
        st.ws_git_seq += 1;
        let rel = active_file_rel_path(st);
        st.ws_git_busy = async_worker::send_ws_git_refresh(st.workers, st.ws_git_seq, git_root(st), rel, st.editor_buf.lines.len, workspace_request_root_id(st), st.workspace_root_epoch);
        return;
    }
    let _ = git_ops::git_status_ex(git_root(st), st.git_is_repo, st.git_branch, st.git_ahead, st.git_behind, st.git_changes);
    if st.git_is_repo {
        let _ = git_ops::git_branches(git_root(st), st.git_branches);
        let _ = git_ops::git_repo_log(git_root(st), st.git_commits);
        refresh_editor_gutter(st);
    } else {
        st.git_branches.clear();
        st.git_commits.clear();
        st.editor_gutter_marks.clear();
    }
}

fn request_git_action(st: AppState&, sub_kind: i32, rel_path: const u8[:], arg1: const u8[:], now_ms: i64, flags: i32 = 0) {
    if !st.folder_open || !st.git_is_repo || !async_worker::git_request_fits(rel_path.len, arg1.len) { return; }
    let commit = sub_kind == async_worker::GIT_ACT_COMMIT || sub_kind == async_worker::GIT_ACT_AMEND;
    if sub_kind == async_worker::GIT_ACT_DISCARD && !async_worker::discard_current(git_root(st), rel_path, arg1) {
        show_toast(st, if st.zh { "磁盘文件已变化，取消放弃更改" } else { "File changed. Discard cancelled." }, now_ms);
        return;
    }
    if st.workers.started && !st.headless_mode {
        st.ws_git_seq += 1;
        st.ws_git_busy = async_worker::send_ws_git_action(st.workers, st.ws_git_seq, sub_kind, git_root(st), rel_path, arg1, flags, workspace_request_root_id(st), st.workspace_root_epoch);
        if commit && st.ws_git_busy {
            st.submitted_commit.clear();
            st.submitted_commit.append(arg1);
        }
        if !st.ws_git_busy {
            show_toast(st, if st.zh { "Git 队列已满，请重试" } else { "Git queue full. Retry the action." }, now_ms);
        }
        return;
    }
    // Headless / synchronous fallback
    var gl: u8[>..] = [];
    var ok = false;
    if sub_kind == async_worker::GIT_ACT_PULL { ok = git_ops::git_pull(git_root(st), gl); }
    else if sub_kind == async_worker::GIT_ACT_PUSH { ok = git_ops::git_push(git_root(st), gl); }
    else if sub_kind == async_worker::GIT_ACT_COMMIT {
        ok = git_ops::git_commit(git_root(st), arg1, gl);
        if ok {
            st.scm_commit_msg.clear();
            refresh_active_outline_and_timeline(st);
            if (flags & async_worker::GIT_PUSH_AFTER_COMMIT) != 0 && !git_ops::git_push(git_root(st), gl) {
                refresh_git_status(st);
                show_toast(st, if st.zh { "已本地提交，但推送失败" } else { "Committed locally. Push failed." }, now_ms);
                return;
            }
        }
    }
    else if sub_kind == async_worker::GIT_ACT_STAGE { ok = git_ops::git_stage(git_root(st), rel_path, gl); }
    else if sub_kind == async_worker::GIT_ACT_UNSTAGE { ok = git_ops::git_unstage(git_root(st), rel_path, gl); }
    else if sub_kind == async_worker::GIT_ACT_STAGEALL { ok = git_ops::git_stage_all(git_root(st), gl); }
    else if sub_kind == async_worker::GIT_ACT_DISCARD {
        ok = if (flags & 1) != 0 { git_ops::git_discard_untracked(git_root(st), rel_path, gl) }
             else { git_ops::git_discard(git_root(st), rel_path, gl) };
        if ok && st.active_file_idx >= 0 && !st.open_files[st.active_file_idx].dirty { load_active_file_into_editor(st); }
    }
    else if sub_kind == async_worker::GIT_ACT_AMEND {
        ok = git_ops::git_commit_amend(git_root(st), arg1, gl);
        if ok { st.scm_commit_msg.clear(); refresh_active_outline_and_timeline(st); }
    }
    else if sub_kind == async_worker::GIT_ACT_FETCH { var rc: i32 = -1; ok = git_ops::run_git(git_root(st), "fetch", "--all", "--prune", "", "", gl, rc) && rc == 0; }
    else if sub_kind == async_worker::GIT_ACT_STASH_PUSH { var rc: i32 = -1; ok = git_ops::run_git(git_root(st), "stash", "push", "-u", "", "", gl, rc) && rc == 0; }
    else if sub_kind == async_worker::GIT_ACT_STASH_POP { var rc: i32 = -1; ok = git_ops::run_git(git_root(st), "stash", "pop", "", "", "", gl, rc) && rc == 0; }
    refresh_git_status(st);
    show_toast(st, if ok { if st.zh { "Git 操作完成" } else { "Git action complete" } } else { if gl.len > 0 { gl[..] } else { if st.zh { "Git 操作失败" } else { "Git action failed" } } }, now_ms);
}

fn save_all_files(st: AppState&, now_ms: i64) -> i64 {
    var saved: i64 = 0;
    for i in st.open_files.len {
        if !file_dirty(st, i) { continue; }
        if !save_document(st, i, now_ms) { return saved; }
        saved += 1;
    }
    return saved;
}

fn reset_documents(st: AppState&) {
    close_search_editor(st);
    let _ = close_lsp_document(st);
    st.open_files.clear();
    st.snapshots.clear();
    st.snapshot_bytes.clear();
    st.snapshot_history.clear();
    st.active_file_idx = -1;
    st.split_file_idx = -1;
    st.grid_file_idx3 = -1;
    st.grid_file_idx4 = -1;
    st.split_editor = false;
    st.grid_group_count = 1;
    st.grid_layout = editor_grid::SPLIT_NONE;
    st.grid_active_group = 0;
    st.active_editor_pane = 0;
    for i in 4 { st.grid_groups[i] = editor_grid::EditorGroup { .. }; }
    st.editor_buf.lines.clear();
    st.editor_gutter_marks.clear();
    st.outline_symbols.clear();
    st.timeline_commits.clear();
    st.workspace_dirty = true;
}

fn close_all_files(st: AppState&) {
    request_close_set(st, -1, false, "", false, time::monotonic_ns() / 1000000);
}

fn checkout_branch(st: AppState&, branch: const u8[:], create_new: bool, now_ms: i64) {
    if !st.folder_open || !st.git_is_repo { return; }
    var gl: u8[>..] = [];
    if git_ops::git_checkout(git_root(st), branch, create_new, gl) {
        st.branch_picker_open = false;
        st.new_branch_name.clear();
        refresh_git_status(st);
        refresh_explorer(st);
        if st.active_file_idx >= 0 && !st.open_files[st.active_file_idx].dirty {
            load_active_file_into_editor(st);
        }
        var msg: u8[>..] = [];
        msg.append(if st.zh { "已切换分支: " } else { "Switched to branch: " });
        msg.append(st.git_branch[..]);
        show_toast(st, msg[..], now_ms);
    } else {
        show_toast(st, if gl.len > 0 { gl[..] } else { if st.zh { "切换分支失败" } else { "Branch checkout failed" } }, now_ms);
    }
}

fn open_keyboard_shortcuts(st: AppState&) {
    st.manage_menu_open = false;
    st.settings_section = ide_state::SETTINGS_SEC_KEYBINDINGS;
    st.settings_search.clear();
    open_settings(st, false);
}

fn export_edit(st: AppState&, first: i64, last: i64, text: const u8[:]) {
    if st.dialog_kind != ide_state::DIALOG_SHORTCUT_EXPORT || st.export_replace { return; }
    if !shortcut_export::edit(st.export_path, first, last, text) {
        st.export_problem.clear();
        st.export_problem.append(if st.zh { "路径无效或过长" } else { "Invalid or oversized path" });
        return;
    }
    st.export_cursor = first + text.len;
    st.export_selected = false;
    st.export_problem.clear();
}

fn export_folder(st: AppState&, folder: const u8[:]) {
    var path: u8[>..] = [];
    path.append(folder);
    if !ends_with(folder, "/") { path.push('/'); }
    var base = st.export_path.len;
    while base > 0 && st.export_path[base - 1] != '/' { base -= 1; }
    if base < st.export_path.len { path.append(st.export_path[base..]); }
    else { path.append("keybindings.json"); }
    export_edit(st, 0, st.export_path.len, path[..]);
}

fn browse_export(st: AppState&, folder: const u8[:]) {
    if st.dialog_kind != ide_state::DIALOG_SHORTCUT_EXPORT || st.export_replace { return; }
    var items: os::DirEntry[>..] = [];
    st.export_problem.clear();
    if folder.len == 0 || folder.len > 512 || folder[0] != '/' || !os::read_dir(folder, items) {
        st.export_problem.append(if st.zh { "无法读取目录" } else { "Cannot read folder" });
        return;
    }
    var next: u8[..512] = "";
    next.append(folder);
    st.export_dir = next;
    st.export_dirs.clear();
    st.export_index = 0;
    for i in items.len {
        if items[i].kind == 2 && items[i].name[..] != "." && items[i].name[..] != ".." &&
           shortcut_export::printable(items[i].name[..]) { st.export_dirs.push(items[i]); }
    }
    sort(st.export_dirs[..]) { a, b => local_fs::entry_before(a, b) };
}

fn enter_export_folder(st: AppState&, index: i64) {
    if index < 0 || index >= st.export_dirs.len || st.export_dir.len == 0 { return; }
    let path = str(st.export_dir[..], if st.export_dir.len == 1 { "" } else { "/" }, st.export_dirs[index].name[..]);
    browse_export(st, path);
}

fn end_export_browse(st: AppState&, apply: bool) {
    if apply { export_folder(st, st.export_dir[..]); }
    st.export_dir.clear();
    st.export_dirs.clear();
    st.export_index = 0;
}

fn export_keyboard_shortcuts(st: AppState&, now_ms: i64) -> bool {
    if st.dialog_kind != ide_state::DIALOG_NONE { return false; }
    cancel_quick_pick(st);
    st.dialog_kind = ide_state::DIALOG_SHORTCUT_EXPORT;
    end_export_browse(st, false);
    st.dialog_open_ms = now_ms;
    st.export_replace = false;
    st.export_original.clear();
    st.export_path.clear();
    st.export_cursor = 0;
    st.export_problem.clear();
    var home: u8[>..] = [];
    if st.folder_open { export_folder(st, st.folder_path[..]); }
    else if env("HOME", home) && home.len > 0 { export_folder(st, home[..]); }
    else { export_folder(st, st.data_dir[..]); }
    st.export_selected = true;
    return true;
}

fn cancel_export(st: AppState&) {
    if st.dialog_kind != ide_state::DIALOG_SHORTCUT_EXPORT { return; }
    if st.export_dir.len > 0 { end_export_browse(st, false); st.export_problem.clear(); return; }
    if !st.export_replace { st.dialog_kind = ide_state::DIALOG_NONE; }
    st.export_replace = false;
    st.export_original.clear();
    st.export_problem.clear();
}

fn submit_export(st: AppState&, now_ms: i64) {
    if st.dialog_kind != ide_state::DIALOG_SHORTCUT_EXPORT || st.export_problem.len > 0 { return; }
    let path = st.export_path[..];
    let valid = shortcut_export::valid_path(path);
    let kind = if valid { stat_kind(path, false) } else { -1 };
    var previous: u8[>..] = [];
    let size = if kind == 1 { stat_size(path, false) } else { -1 };
    let inspected = size >= 0 && size <= 1048576 && os::read_file(path, previous) && previous.len == size;
    let action = shortcut_export::decision(valid && (kind != 1 || inspected), kind, st.export_replace,
        inspected && previous[..] == st.export_original[..]);
    if action == shortcut_export::ASK {
        st.export_original.clear();
        st.export_original.append(previous[..]);
        st.export_replace = true;
        return;
    }
    var ok = false;
    if action == shortcut_export::CREATE {
        var content: u8[>..] = [];
        ok = kense_storage::format_keybindings_json(st.keybinding_overrides[..], content) &&
            (if platform_adapter::is_macos() { local_fs::publish_new_file(path, content[..]) }
             else { kense_storage::create_export(path, content[..]) });
    } else if action == shortcut_export::REPLACE {
        ok = kense_storage::export_keybindings_to(path, st.keybinding_overrides[..]);
    }
    st.export_original.clear();
    if !ok {
        if st.export_replace {
            st.export_problem.append(if st.zh { "文件已变化或无法替换，请核对路径" } else { "File changed or could not be replaced. Check the path." });
        } else {
            st.export_problem.append(if st.zh { "无法写入，请检查绝对路径和文件大小" } else { "Cannot save. Check the absolute path and file size." });
        }
        st.export_replace = false;
        return;
    }
    st.export_replace = false;
    cancel_export(st);
    show_toast(st, if st.zh { "快捷键已导出" } else { "Keyboard shortcuts exported" }, now_ms);
}

fn export_key(st: AppState&, key: const u8[:], modifier: bool, now_ms: i64) {
    if key == "Escape" { cancel_export(st); return; }
    if st.export_dir.len > 0 {
        if key == "Backspace" || key == "Left" { browse_export(st, shortcut_export::parent(st.export_dir[..])); }
        else if key == "Right" { enter_export_folder(st, st.export_index); }
        else if key == "Return" { end_export_browse(st, true); }
        else if key == "Up" && st.export_index > 0 { st.export_index -= 1; }
        else if key == "Down" && st.export_index + 1 < st.export_dirs.len { st.export_index += 1; }
        return;
    }
    if key == "Return" { submit_export(st, now_ms); return; }
    if st.export_replace { return; }
    let n = st.export_path.len;
    let pos = st.export_cursor;
    if modifier && (key == "A" || key == "a") { st.export_selected = true; return; }
    if modifier && (key == "V" || key == "v") {
        var clip: u8[>..] = [];
        if platform_adapter::clipboard_get(clip) && clip.len > 0 {
            export_edit(st, if st.export_selected { 0 } else { pos }, if st.export_selected { n } else { pos }, clip[..]);
        }
        return;
    }
    var left = pos;
    if left > 0 { left -= 1; }
    while left > 0 && (st.export_path[left] & 192) == 128 { left -= 1; }
    var right = pos;
    if right < n { right += 1; }
    while right < n && (st.export_path[right] & 192) == 128 { right += 1; }
    if key == "Backspace" || key == "Delete" {
        if st.export_selected { export_edit(st, 0, n, ""); }
        else if key == "Backspace" { export_edit(st, left, pos, ""); }
        else { export_edit(st, pos, right, ""); }
        return;
    }
    if key == "Home" || (key == "Left" && (modifier || st.export_selected)) { st.export_cursor = 0; }
    else if key == "End" || (key == "Right" && (modifier || st.export_selected)) { st.export_cursor = n; }
    else if key == "Left" { st.export_cursor = left; }
    else if key == "Right" { st.export_cursor = right; }
    else { return; }
    st.export_selected = false;
}

fn open_hit_index(st: const AppState&, rel: const u8[:]) -> i64 {
    var full: u8[>..] = [];
    full.append(st.folder_path[..]);
    if full.len > 0 && full[full.len - 1] != '/' { full.push('/'); }
    if starts_with(rel, "./") { full.append(rel[2..]); } else { full.append(rel); }
    for i in st.open_files.len {
        if st.open_files[i].full_path[..] == full[..] { return i; }
    }
    return -1;
}

struct SearchScope {
    root: u8[..256] = "",
    query: u8[..128] = "",
    include: u8[..128] = "",
    exclude: u8[..128] = "",
    match_case: bool = false,
    whole_word: bool = false,
    use_regex: bool = false,
    open_only: bool = false,
    use_excludes: bool = false,
}

fn current_search_scope(st: const AppState&) -> SearchScope {
    return SearchScope { root: st.folder_path, query: st.search_query,
        include: st.search_include, exclude: st.search_exclude, match_case: st.search_match_case,
        whole_word: st.search_whole_word, use_regex: st.search_regex, open_only: st.search_only_open_ed,
        use_excludes: st.search_use_excludes };
}

fn matching_scope(same_root: bool, same_query: bool, same_filters: bool, same_options: bool) -> bool
    ensures location: !result || (same_root && same_filters)
    ensures expression: !result || (same_query && same_options)
    ensures accept_current: !(same_root && same_query && same_filters && same_options) || result
{
    return same_root && same_query && same_filters && same_options;
}

fn search_scope_current(st: const AppState&) -> bool {
    let scope = st.result_scope;
    return matching_scope(scope.root[..] == st.folder_path[..], scope.query[..] == st.search_query[..],
        scope.include[..] == st.search_include[..] && scope.exclude[..] == st.search_exclude[..],
        scope.match_case == st.search_match_case && scope.whole_word == st.search_whole_word &&
        scope.use_regex == st.search_regex && scope.use_excludes == st.search_use_excludes &&
        scope.open_only == st.search_only_open_ed);
}

fn discard_review(st: AppState&) {
    st.review_generation = -1;
    st.review_occurrences = 0;
    st.review_first = 0;
    st.review_files.clear();
    st.review_originals.clear();
    st.review_replacements.clear();
    st.review_spans.clear();
}

fn open_search_editor(st: AppState&) {
    discard_review(st);
    st.search_editor_open = true;
    st.active_input = INPUT_IDE_SEARCH;
    if !search_scope_current(st) && !st.search_pending { run_ide_search(st); }
}

fn close_search_editor(st: AppState&) {
    if !st.search_editor_open { return; }
    discard_review(st);
    st.search_editor_open = false;
    st.active_input = if focused_file(st) >= 0 { INPUT_EDITOR } else { INPUT_NONE };
}

fn review_current(st: const AppState&) -> bool {
    return st.review_generation >= 0 && st.review_generation == st.search_generation && search_scope_current(st) &&
        st.review_replacement[..] == st.search_replace[..] && st.review_preserve_case == st.search_preserve_case &&
        st.review_spans.len == st.search_hits.len && st.review_files.len > 0;
}

fn review_writable(st: const AppState&) -> bool {
    if !st.folder_open { return false; }
    for i in st.search_hits.len {
        let hit .= st.search_hits[i];
        let idx = open_hit_index(st, hit.file[..]);
        if hit.preview_only || (st.search_only_open_ed && (idx < 0 || st.open_files[idx].document_id != hit.document_id)) ||
           (idx >= 0 && (file_dirty(st, idx) || st.open_files[idx].read_only || st.open_files[idx].binary)) { return false; }
    }
    return true;
}

fn preview_search_changes(st: AppState&, now_ms: i64) -> bool {
    discard_review(st);
    if !st.search_editor_open || !search_scope_current(st) ||
       !k_tools::can_replace_search(st.search_status, st.search_pending, st.search_hits.len) || !review_writable(st) {
        show_toast(st, if st.zh { "请先完成搜索并保存目标文件" } else { "Complete the search and save the target files first." }, now_ms);
        return false;
    }
    let files, matches = k_tools::plan_replacements(st.folder_path[..], st.search_hits[..],
        st.search_query[..], st.search_replace[..], st.search_match_case, st.search_whole_word,
        st.search_preserve_case, st.search_regex, false, st.review_files, st.review_originals,
        st.review_replacements, st.review_spans);
    if files <= 0 || st.review_spans.len != st.search_hits.len {
        discard_review(st);
        if files == -3 { show_toast(st, if st.zh { "无法展开正则捕获组" } else { "Unsupported capture group." }, now_ms); }
        else { show_toast(st, if st.zh { "结果已过期或文件不可写，请重新搜索" } else { "Results are stale or not writable. Search again." }, now_ms); }
        return false;
    }
    st.review_generation = st.search_generation;
    st.review_replacement = st.search_replace;
    st.review_preserve_case = st.search_preserve_case;
    st.review_occurrences = matches;
    return true;
}

fn apply_search_changes(st: AppState&, now_ms: i64) -> bool {
    if !search_review::can_apply(st.search_editor_open, st.review_files.len > 0, review_current(st),
        k_tools::can_replace_search(st.search_status, st.search_pending, st.search_hits.len),
        st.dialog_kind == ide_state::DIALOG_NONE && review_writable(st)) {
        discard_review(st);
        show_toast(st, if st.zh { "文件或搜索条件已更改，请重新预览" } else { "Files or search conditions changed. Preview again." }, now_ms);
        return false;
    }
    var affected: i64[>..] = [];
    for i in st.review_files.len {
        let idx = open_hit_index(st, st.review_files[i].file[..]);
        if idx >= 0 { affected.push(idx); }
    }
    let written = k_tools::replay_recorded(st.folder_path[..], st.review_files[..],
        st.review_originals[..], st.review_replacements[..], true);
    if written != st.review_files.len {
        discard_review(st);
        if written == -2 {
            refresh_replace_targets(st, affected[..]);
            show_toast(st, if st.zh { "部分文件恢复失败，请核对磁盘" } else { "Partial restore. Check disk contents." }, now_ms);
        } else {
            show_toast(st, if st.zh { "文件已更改或无法写入，已取消替换" } else { "Changed or inaccessible files. Replacement cancelled." }, now_ms);
        }
        return false;
    }
    let matches = st.review_occurrences;
    // Copy the buffers only after all writes succeed. A failed preview
    // must never replace the previous workspace undo transaction.
    st.batch_files = copy(st.review_files);
    st.batch_originals = copy(st.review_originals);
    st.batch_replacements = copy(st.review_replacements);
    cpy256(st.batch_root, st.folder_path[..]);
    st.batch_undone = false;
    discard_review(st);
    refresh_replace_targets(st, affected[..]);
    show_toast(st, str(if st.zh { "已替换 " } else { "Replaced " }, matches, if st.zh { " 处匹配" } else { " matches" }), now_ms);
    return true;
}

fn open_search_result(st: AppState&, hit: k_tools::SearchHit) {
    close_search_editor(st);
    if hit.document_id == 0 {
        open_file_by_rel_path(st, hit.file[..], hit.line);
        return;
    }
    for i in st.open_files.len {
        if st.open_files[i].document_id != hit.document_id { continue; }
        var found = false;
        for p in 4 {
            if pane_file(st, p as! i32) == i {
                st.active_editor_pane = p as! i32;
                st.grid_active_group = p as! i32;
                found = true;
                break;
            }
        }
        if !found {
            select_open_file(st, i);
            st.active_editor_pane = 0;
            st.grid_active_group = 0;
        }
        let _ = goto_focused_line(st, hit.line, true);
        st.active_input = INPUT_EDITOR;
        return;
    }
    run_ide_search(st);
}

fn search_open_buffers(st: AppState&) -> i32 {
    var docs: k_tools::OpenDocument[>..] = [];
    var bytes: u8[>..] = [];
    var content: u8[>..] = [];
    for i in st.open_files.len {
        let id = ensure_document_id(st, i);
        let tab = st.open_files[i];
        if tab.binary { continue; }
        let local = st.folder_open && path_within_workspace(st.folder_path[..], tab.full_path[..]);
        var doc = k_tools::OpenDocument { id: id, start: bytes.len, preview_only: !local || file_dirty(st, i) || tab.read_only, .. };
        if local {
            var start = st.folder_path.len;
            if tab.full_path[start] == '/' { start += 1; }
            doc.name.append(tab.full_path[start..]);
        } else if tab.full_path.len == 0 { doc.name.append(tab.name[..]); }
        else { doc.name = tab.full_path; }
        if st.search_include.len > 0 && !k_tools::open_filter_matches(st.search_include[..], doc.name[..]) { continue; }
        if st.search_exclude.len > 0 && k_tools::open_filter_matches(st.search_exclude[..], doc.name[..]) { continue; }
        content.clear();
        if !document_content(st, i, content) {
            if file_dirty(st, i) || tab.full_path.len == 0 { return k_tools::SEARCH_FAILED; }
            if !k_tools::fits_stage(bytes.len, stat_size(tab.full_path[..], false)) { return k_tools::SEARCH_LIMIT; }
            if !os::read_file(tab.full_path[..], content) { return k_tools::SEARCH_FAILED; }
        }
        if !k_tools::append_checked(bytes, content[..]) { return k_tools::SEARCH_LIMIT; }
        doc.stop = bytes.len;
        docs.push(doc);
    }
    if st.workers.started && !st.headless_mode {
        st.ws_search_seq += 1;
        let sent = async_worker::send_open_search(st.workers, st.ws_search_seq, st.folder_path[..], st.search_query[..],
            st.search_match_case, st.search_whole_word, st.search_regex, docs[..], bytes[..], workspace_request_root_id(st), st.workspace_root_epoch);
        return if sent { k_tools::SEARCH_RUNNING } else { k_tools::SEARCH_FAILED };
    }
    return k_tools::search_open_documents(st.folder_path[..], st.search_query[..], st.search_match_case,
        st.search_whole_word, st.search_regex, docs[..], bytes[..], st.search_hits);
}

fn run_workspace_replace_all(st: AppState&, now_ms: i64) {
    replace_workspace_hits(st, -1, now_ms);
}

fn replace_workspace_hits(st: AppState&, only_idx: i64, now_ms: i64) {
    if !st.folder_open || st.search_query.len == 0 ||
       !k_tools::can_replace_search(st.search_status, st.search_pending, st.search_hits.len) { return; }
    if !search_scope_current(st) {
        run_ide_search(st);
        show_toast(st, if st.zh { "搜索条件已更改，请重新确认" } else { "Search changed. Confirm again." }, now_ms);
        return;
    }
    var selected: k_tools::SearchHit[>..] = [];
    var affected: i64[>..] = [];
    for i in st.search_hits.len {
        if only_idx >= 0 && i != only_idx { continue; }
        let hit = st.search_hits[i];
        let idx = open_hit_index(st, hit.file[..]);
        if hit.preview_only || (st.search_only_open_ed && (idx < 0 || st.open_files[idx].document_id != hit.document_id)) ||
           (idx >= 0 && (file_dirty(st, idx) || st.open_files[idx].read_only)) {
            show_toast(st, if st.zh { "文件已关闭、只读或有未保存的修改，请重新搜索" } else { "Closed, read-only or dirty target. Review and search again." }, now_ms);
            return;
        }
        selected.push(hit);
        if idx >= 0 {
            var seen = false;
            for j in affected.len { if affected[j] == idx { seen = true; break; } }
            if !seen { affected.push(idx); }
        }
    }
    if selected.len == 0 { return; }
    let files_n, occ_n = k_tools::replace_recorded(
        st.folder_path[..], selected[..], st.search_query[..], st.search_replace[..],
        st.search_match_case, st.search_whole_word, st.search_preserve_case, st.search_regex,
        only_idx >= 0, st.batch_files, st.batch_originals, st.batch_replacements,
    );
    if files_n == -3 {
        show_toast(st, if st.zh { "无法安全展开此正则捕获组，未改动文件" } else { "Unsupported capture group. No files changed." }, now_ms);
        return;
    }
    if files_n == -1 {
        show_toast(st, if st.zh { "结果已过期或文件不可写，已取消替换" } else { "Stale result or invalid target. Replacement cancelled." }, now_ms);
        return;
    }
    refresh_replace_targets(st, affected[..]);
    if files_n > 0 {
        cpy256(st.batch_root, st.folder_path[..]);
        st.batch_undone = false;
    }
    if files_n < 0 {
        show_toast(st, if st.zh { "部分文件写入失败，请核对磁盘内容" } else { "Partial write. Review the files on disk." }, now_ms);
        return;
    }
    var msg: u8[>..] = [];
    msg.append(if st.zh { "已替换 " } else { "Replaced " });
    format(msg, occ_n);
    msg.append(if st.zh { " 处，涉及文件数 " } else { " matches in files " });
    format(msg, files_n);
    show_toast(st, msg[..], now_ms);
}

fn refresh_replace_targets(st: AppState&, affected: const i64[:]) {
    for j in affected.len {
        let idx = affected[j];
        if unchanged_on_disk(st.open_files[idx]) { continue; }
        discard_snapshot(st, idx);
        st.open_files[idx].revision = document_store::next_identity(st.open_files[idx].revision);
        for p in 4 {
            if pane_file(st, p as! i32) == idx { read_document(st, idx, pane_buffer(st, p as! i32)); }
        }
        if idx == st.active_file_idx {
            st.lex_states_dirty = true;
            refresh_active_outline_and_timeline(st);
            st.lsp_change_pending = true;
            st.ext_sync_pending = true;
        }
    }
    run_ide_search(st);
    refresh_git_status(st);
}

fn forget_workspace_replace(st: AppState&) {
    st.batch_files.clear();
    st.batch_originals.clear();
    st.batch_replacements.clear();
    st.batch_root.clear();
    st.batch_undone = false;
}

fn replay_workspace_replace(st: AppState&, now_ms: i64) -> bool {
    if !st.folder_open || st.batch_files.len == 0 || st.batch_root[..] != st.folder_path[..] { return false; }
    var affected: i64[>..] = [];
    for i in st.batch_files.len {
        let idx = open_hit_index(st, st.batch_files[i].file[..]);
        if idx < 0 { continue; }
        if file_dirty(st, idx) || st.open_files[idx].read_only {
            show_toast(st, if st.zh { "文件只读或有未保存的更改，未修改磁盘" } else { "Dirty or read-only document. No files changed." }, now_ms);
            return false;
        }
        affected.push(idx);
    }
    let result = k_tools::replay_recorded(st.folder_path[..], st.batch_files[..],
        st.batch_originals[..], st.batch_replacements[..], st.batch_undone);
    if result < 0 {
        if result == -2 {
            refresh_replace_targets(st, affected[..]);
            show_toast(st, if st.zh { "部分文件恢复失败，请核对磁盘" } else { "Partial restore. Check disk contents." }, now_ms);
        } else {
            show_toast(st, if st.zh { "文件已变化或不可写，已取消" } else { "Changed or inaccessible files. Operation cancelled." }, now_ms);
        }
        return false;
    }
    st.batch_undone = !st.batch_undone;
    refresh_replace_targets(st, affected[..]);
    show_toast(st, if st.batch_undone { if st.zh { "已撤销工作区替换" } else { "Undid workspace replacement." } }
        else { if st.zh { "已重做工作区替换" } else { "Redid workspace replacement." } }, now_ms);
    return true;
}

fn duplicate_explorer_entry(st: AppState&, idx: i64, now_ms: i64) {
    if !st.folder_open || idx < 0 || idx >= st.tree_entries.len { return; }
    var new_full: u8[>..] = [];
    if local_fs::duplicate_workspace_entry(st.tree_entries[idx].full_path[..], new_full) {
        refresh_explorer(st);
        refresh_git_status(st);
        var bname: u8[..128] = "";
        local_fs::folder_basename(new_full[..], bname);
        open_file_by_full_path(st, new_full[..], bname[..]);
        show_toast(st, if st.zh { "已创建文件副本" } else { "Duplicated file" }, now_ms);
    }
}

fn toggle_pin_open_file(st: AppState&, idx: i64) {
    if idx < 0 || idx >= st.open_files.len { return; }
    st.open_files[idx].pinned = !st.open_files[idx].pinned;
    st.open_files[idx].preview = false;
}

fn close_other_open_files(st: AppState&, keep_idx: i64) {
    if keep_idx < 0 || keep_idx >= st.open_files.len { return; }
    request_close_set(st, keep_idx, false, "", false, time::monotonic_ns() / 1000000);
}

fn close_open_files_to_right(st: AppState&, idx: i64) {
    if idx < 0 || idx >= st.open_files.len { return; }
    request_close_set(st, idx, true, "", false, time::monotonic_ns() / 1000000);
}

fn lookup_keybinding(st: const AppState&, cmd_id: i32, fallback: const u8[:]) -> const u8[:] {
    for i in st.keybinding_overrides.len {
        if st.keybinding_overrides[i].cmd_id == cmd_id {
            return st.keybinding_overrides[i].key_str[..];
        }
    }
    return fallback;
}

fn shortcut_label(st: const AppState&, id: i32) -> const u8[:] {
    let fallback = shortcut_match::default_label(id, st.idea_keymap, platform_adapter::is_macos());
    let chord = lookup_keybinding(st, id, fallback);
    let split = find(chord, " / ");
    let primary = if split < 0 { chord } else { chord[0..split] };
    for other in st.keybinding_overrides {
        if other.cmd_id != id && shortcut_match::equivalent(primary, other.key_str[..]) { return ""; }
    }
    return chord;
}

fn primary_shortcut(st: const AppState&, id: i32) -> const u8[:] {
    let chord = shortcut_label(st, id);
    let split = find(chord, " / ");
    return if split < 0 { chord } else { chord[0..split] };
}

fn set_keybinding_override(st: AppState&, cmd_id: i32, chord: const u8[:], now_ms: i64) {
    st.kb_recording_id = -1;
    var base: u8[..32] = "";
    if !ide_state::binding_fits(cmd_id, chord.len) || shortcut_match::modifiers(chord, base) < 0 {
        show_toast(st, if st.zh { "无效快捷键" } else { "Invalid shortcut" }, now_ms);
        return;
    }
    var pending: kense_storage::KeybindingOverride[>..] = [];
    pending.append(st.keybinding_overrides[..]);
    var conflict = kense_storage::assign_binding(pending, cmd_id, chord);
    for i in ide_state::KCMD_COUNT {
        if i == cmd_id || is_cmd_overridden(st, i) { continue; }
        let label = shortcut_match::default_label(i, st.idea_keymap, platform_adapter::is_macos());
        let split = find(label, " / ");
        if split < 0 {
            if shortcut_match::equivalent(label, chord) { conflict = true; }
        } else if shortcut_match::equivalent(label[0..split], chord) ||
                  shortcut_match::equivalent(label[split + 3..], chord) { conflict = true; }
    }
    if !st.headless_mode && !kense_storage::save_keybindings(st.data_dir[..], pending[..]) {
        show_toast(st, if st.zh { "无法保存快捷键" } else { "Could not save shortcut" }, now_ms);
        return;
    }
    st.keybinding_overrides.clear();
    st.keybinding_overrides.append(pending[..]);
    st.menu_bindings_dirty = true;
    var msg: u8[>..] = [];
    if conflict {
        msg.append(if st.zh { "快捷键冲突提示 (" } else { "Shortcut conflict warning (" });
        msg.append(chord);
        msg.append(if st.zh { ") — 已覆盖绑定" } else { ") — binding updated" });
    } else {
        msg.append(if st.zh { "已更新快捷键: " } else { "Updated shortcut: " });
        msg.append(chord);
    }
    show_toast(st, msg[..], now_ms);
}

fn format_chord(meta: bool, ctrl: bool, alt: bool, shift: bool, kname: const u8[:], out: u8[..32]&) {
    out.clear();
    if ctrl { out.append("Ctrl+"); }
    if alt { out.append("Alt+"); }
    if shift { out.append("Shift+"); }
    if meta { out.append("Cmd+"); }
    if kname.len == 0 || kname.len > 32 - out.len { out.clear(); return; }
    out.append(kname);
}

fn is_cmd_overridden(st: const AppState&, cmd_id: i32) -> bool {
    for ki in st.keybinding_overrides.len {
        if st.keybinding_overrides[ki].cmd_id == cmd_id && st.keybinding_overrides[ki].key_str.len > 0 {
            return true;
        }
    }
    return false;
}

fn focused_term_idx(st: const AppState&) -> i64 {
    if st.term_split && st.term_focus_pane == 1 &&
       st.term_split_idx >= 0 && st.term_split_idx < st.term_sessions.len {
        return st.term_split_idx;
    }
    return st.active_term_idx;
}

fn open_new_untitled_file(st: AppState&, now_ms: i64) {
    stash_active_editor_buffer(st);
    var tab = kense_workspace::OpenFile { line_count: 1, dirty: true, .. };
    var nm: u8[..32] = "Untitled-";
    format(nm, st.untitled_seq);
    st.untitled_seq += 1;
    local_fs::copy_128(tab.name, nm[..]);
    tab.backup_key.append("untitled:");
    format(tab.backup_key, time::monotonic_ns());
    tab.backup_key.push('-');
    format(tab.backup_key, st.untitled_seq);
    st.open_files.push(tab);
    st.active_file_idx = st.open_files.len - 1;
    let _ = ensure_document_id(st, st.active_file_idx);
    st.active_editor_pane = 0;
    st.grid_active_group = 0;
    st.active_file_binary = false;
    st.active_file_is_image = false;
    st.active_file_size = 0;
    st.diff_mode = false;
    st.ext_active_tab = -1;
    text_buffer::load_text(st.editor_buf, "");
    st.editor_buf.dirty = true;
    st.active_input = INPUT_EDITOR;
    st.lex_states_dirty = true;
    show_toast(st, if st.zh { "已新建未命名文件" } else { "Created untitled file" }, now_ms);
}

fn handle_dropped_file(st: AppState&, path: const u8[:], now_ms: i64) {
    if !ide_state::drop_path_fits(path.len, false) || st.dialog_kind != ide_state::DIALOG_NONE { return; }
    for i in path.len { if path[i] == 0 { return; } }
    let directory = os::is_dir(path);
    if !ide_state::drop_path_fits(path.len, directory) || (!directory && !os::file_exists(path)) { return; }
    if directory && !open_folder_path(st, path, now_ms) { return; }
    st.screen = kense_workspace::SCREEN_WORKSPACE;
    st.entered_workspace = true;
    st.mode = kense_workspace::normalize_workspace_mode(st.mode);
    cancel_quick_pick(st);
    if !directory {
        var bname: u8[..128] = "";
        let name = file_basename(path);
        bname.append(name[..text_buffer::snap_utf8_boundary(name, 128)]);
        open_file_by_full_path(st, path, bname[..]);
        st.active_input = INPUT_EDITOR;
        show_toast(st, if st.zh { "已通过拖放打开文件" } else { "Opened dropped file" }, now_ms);
    }
}

fn dispatch_named_command(st: AppState&, ui: kui_ui::Ui&, cmd_id: i32, now_ms: i64) -> bool {
    if cmd_id == ide_state::KCMD_QUICK_OPEN {
        open_quick_pick(st, ide_state::QP_FILES, ""); return true;
    }
    if cmd_id == ide_state::KCMD_CMD_PALETTE {
        open_quick_pick(st, ide_state::QP_FILES, ">"); return true;
    }
    if cmd_id == ide_state::KCMD_FIND_EDITOR && st.active_file_idx >= 0 {
        cancel_quick_pick(st);
        open_editor_find(st, false);
        return true;
    }
    if cmd_id == ide_state::KCMD_FIND_WORKSPACE {
        cancel_quick_pick(st);
        activate_primary_view(st, kense_workspace::IDE_NAV_SEARCH, false); return true;
    }
    if cmd_id == ide_state::KCMD_TOGGLE_COMMENT && focused_editable(st) {
        toggle_editor_comment(st, false);
        return true;
    }
    if cmd_id == ide_state::KCMD_MOVE_LINE_UP && focused_editable(st) {
        let ebuf .= active_editor_buf_mut(st);
        text_buffer::move_line_vertical(ebuf, -1);
        mark_active_editor_dirty(st);
        return true;
    }
    if cmd_id == ide_state::KCMD_GOTO_DEFINITION && st.active_file_idx >= 0 {
        let _ = goto_definition_at_cursor(st, now_ms); return true;
    }
    if cmd_id == ide_state::KCMD_UNDO && focused_editable(st) {
        let ebuf .= active_editor_buf_mut(st);
        if text_buffer::undo(ebuf) { mark_active_editor_dirty(st); }
        return true;
    }
    if cmd_id == ide_state::KCMD_SAVE_FILE {
        let _ = save_active_file(st, now_ms); return true;
    }
    if cmd_id == ide_state::KCMD_SPLIT_EDITOR {
        toggle_split_editor(st); return true;
    }
    if cmd_id == ide_state::KCMD_TOGGLE_SIDEBAR {
        activate_primary_view(st, st.ide_nav, true); return true;
    }
    if cmd_id == ide_state::KCMD_TOGGLE_PANEL {
        st.ide_bottom_panel = !st.ide_bottom_panel; return true;
    }
    if cmd_id == ide_state::KCMD_TOGGLE_TERMINAL {
        st.ide_bottom_panel = ide_state::show_terminal_after_toggle(st.ide_bottom_panel, st.ide_bottom_tab);
        if st.ide_bottom_panel {
            st.ide_bottom_tab = BOTTOM_TAB_TERMINAL;
            if st.term_sessions.len == 0 { let _ = open_new_terminal(st, now_ms); }
            st.active_input = INPUT_TERMINAL;
        } else if st.active_input == INPUT_TERMINAL || st.active_input == INPUT_TERM_FIND {
            st.active_input = if focused_file(st) >= 0 { INPUT_EDITOR } else { INPUT_NONE };
        }
        return true;
    }
    if cmd_id == ide_state::KCMD_NAV_BACK {
        nav_go_back(st); return true;
    }
    if cmd_id == ide_state::KCMD_OPEN_SETTINGS {
        open_settings(st, false); return true;
    }
    if cmd_id == ide_state::KCMD_TOGGLE_THEME {
        toggle_theme(st, ui); return true;
    }
    return false;
}

fn choose_shell(st: AppState&, shell: const u8[:], now_ms: i64) -> bool {
    let project = st.settings_scope == 1;
    if project && (!st.folder_open || !st.workspace_trusted) {
        show_toast(st, if st.zh { "仅受信任的工作区可指定终端" } else { "Workspace shell requires trust." }, now_ms);
        return false;
    }
    if shell.len == 0 || shell.len > 64 { return false; }
    if !project {
        st.user_shell.clear();
        st.user_shell.append(shell);
        st.terminal_profile.clear();
    }
    st.terminal_shell.clear();
    st.terminal_shell.append(shell);
    st.workspace_prefs_dirty = project;
    st.prefs_dirty = true;
    return true;
}

fn reset_settings_to_defaults(st: AppState&, now_ms: i64) {
    if !set_file_icons_enabled(st, true, now_ms) { return; }
    st.editor_font_size = 14;
    st.editor_tab_size = 4;
    st.editor_line_numbers = ide_state::LN_ON;
    st.editor_word_wrap = false;
    st.editor_minimap = true;
    st.breadcrumbs_enabled = true;
    if st.settings_scope == 0 || st.workspace_trusted {
        let _ = choose_shell(st, "/bin/zsh", now_ms);
    }
    st.editor_format_on_save = false;
    st.auto_save = false;
    st.auto_save_delay_ms = 1000;
    st.workspace_prefs_dirty = st.settings_scope == 1 && st.folder_open;
    if !st.workspace_prefs_dirty {
        var changes = PreferenceChanges { .. };
        for id in preferences::COUNT { update_switch(st, id, preferences::default_on(id), changes); }
        refresh_preferences(st, changes, now_ms);
        st.sticky_lines = 3;
        st.terminal_profile.clear();
        st.inspection_profile.clear();
        refresh_inspections(st);
        st.hover_delay_ms = 380;
        st.terminal_font_size = 0;
        st.show_open_editors = false;
        st.notif_dnd = false;
        st.sb_show_branch = true;
        st.sb_show_problems = true;
        st.sb_show_run = true;
        st.sb_show_indent = true;
        st.sb_show_encoding = true;
        st.sb_show_eol = true;
        st.sb_show_lang = true;
        st.settings_use_modal = true;
        st.sidebar_hover_peek = true;
        st.reduced_motion = false;
        st.auto_check_updates = true;
        set_welcome_startup(st, true, false);
        st.user_editor = kense_storage::DesktopPrefs { .. };
        change_theme(st, ide_state::THEME_SYSTEM);
        set_ui_scale(st, 100);
        set_keymap(st, true);
        set_density(st, ide_state::DENSITY_COMFORTABLE);
        move_primary_sidebar(st, true);
        st.status_bar_visible = true;
        use_builtin_language(st, true);
        st.lang_manual = false;
        st.language_dirty = true;
        st.user_shell.clear();
        st.user_shell.append("/bin/zsh");
    }
    st.prefs_dirty = true;
    show_toast(st, if st.zh { "已恢复默认设置" } else { "Reset settings to defaults" }, now_ms);
}

fn select_commit_for_details(st: AppState&, hash: const u8[:], now_ms: i64) {
    if !st.folder_open || hash.len == 0 { return; }
    if st.selected_commit_hash[..] == hash {
        st.selected_commit_hash.clear();
        st.selected_commit_files.clear();
        return;
    }
    st.selected_commit_hash.clear();
    let n = if hash.len > 16 { 16 } else { hash.len };
    st.selected_commit_hash.append(hash[0..n]);
    let _ = git_ops::git_commit_files(git_root(st), hash, st.selected_commit_files);
    if st.selected_commit_files.len == 0 {
        open_commit_diff(st, hash, "", now_ms);
    }
}

fn can_start_task(folder_open: bool, trusted: bool, grant_current: bool, size: i64) -> bool
    ensures active_workspace: !result || (folder_open && trusted)
    ensures revoked: grant_current || !result
    ensures complete_command: !result || (size > 0 && size <= 256)
    ensures accepted: !(folder_open && trusted && grant_current && size > 0 && size <= 256) || result
{
    return folder_open && trusted && grant_current && size > 0 && size <= 256;
}

fn allow_task_launch(st: AppState&, cwd: const u8[:], command: const u8[:], now_ms: i64) -> bool {
    var base: u8[>..] = [];
    var target: u8[>..] = [];
    let resolved = st.folder_open && st.folder_path.len > 0 && cwd.len > 0 &&
                   realpath(st.folder_path[..], base) && realpath(cwd, target);
    let contained = resolved && (target[..] == base[..] || path_within_workspace(base[..], target[..]));
    if !tasks_runner::task_directory_allowed(cwd.len, os::is_dir(cwd), contained) {
        show_toast(st, if st.zh { "任务目录必须在当前工作区内且可用" } else { "Task directory must exist within this workspace." }, now_ms);
        return false;
    }
    // A different window may have revoked the grant since this folder opened.
    let granted = kense_storage::is_workspace_trusted(st.folder_path[..]);
    if !can_start_task(st.folder_open, st.workspace_trusted, granted, command.len) {
        if !granted || !st.workspace_trusted {
            show_toast(st, if st.zh { "受限模式，请先信任当前工作区再运行任务" } else { "Restricted mode. Trust the current workspace to run tasks." }, now_ms);
        } else {
            show_toast(st, if st.zh { "任务命令必须为 1 到 256 字节" } else { "Task commands must contain 1 to 256 bytes." }, now_ms);
        }
        return false;
    }
    if st.headless_mode {
        show_toast(st, if st.zh { "无界面模式无法启动任务终端" } else { "Task terminal unavailable in headless mode." }, now_ms);
        return false;
    }
    return true;
}

fn start_task_terminal(st: AppState&, command: const u8[:], now_ms: i64) -> bool {
    if command.len == 0 {
        show_toast(st, if st.zh { "任务命令不能为空" } else { "Task command is empty." }, now_ms);
        return false;
    }
    return launch_terminal(st, st.folder_path[..], command, now_ms);
}

fn run_task_in_terminal(st: AppState&, cmd_str: const u8[:], now_ms: i64) {
    let _ = start_task_terminal(st, cmd_str, now_ms);
}

fn begin_explorer_rename(st: AppState&, idx: i64, now_ms: i64) {
    st.explorer_rename_idx = -1;
    st.explorer_rename_path.clear();
    st.explorer_rename_buf.clear();
    if !st.folder_open || idx < 0 || idx >= st.tree_entries.len { return; }
    let entry = st.tree_entries[idx];
    if !path_within_workspace(st.folder_path[..], entry.full_path[..]) {
        show_toast(st, if st.zh { "路径过长或已失效" } else { "Path too long or no longer valid." }, now_ms);
        return;
    }
    st.explorer_rename_id = local_fs::entry_identity(entry.full_path[..]);
    if st.explorer_rename_id.data.len == 0 {
        show_toast(st, if st.zh { "无法确认所选项目，请刷新目录" } else { "Cannot identify selection. Refresh Explorer." }, now_ms);
        return;
    }
    st.explorer_rename_idx = idx;
    st.explorer_rename_path = entry.full_path;
    st.explorer_rename_buf.append(entry.name[..]);
    st.explorer_delete_idx = -1;
    st.active_input = INPUT_EXPLORER_RENAME;
}

fn follows_move(path: const u8[:], source: const u8[:], directory: bool) -> bool {
    return path == source || (directory && path_within_workspace(source, path));
}

// Validate every open destination before touching disk. A deleted target may
// still have an open dirty editor, even when no filesystem entry occupies it.
fn rename_explorer_entry(st: AppState&, idx: i64, now_ms: i64) -> bool {
    if !st.folder_open || idx < 0 || idx >= st.tree_entries.len { return false; }
    let entry = st.tree_entries[idx];
    let old = entry.full_path[..];
    if !path_within_workspace(st.folder_path[..], old) || old != st.explorer_rename_path[..] { return false; }
    var parent: u8[..512] = "";
    if !local_fs::selected_parent(st.folder_path[..], old, false, parent) { return false; }
    let kind = stat_kind(old, false);
    if (entry.is_dir && kind != 2) || (!entry.is_dir && kind != 1 && kind != 3) { return false; }
    var dest: u8[>..] = [];
    if !local_fs::rename_target(old, st.explorer_rename_buf[..], dest) { return false; }
    if old == dest[..] { return true; }
    for i in st.open_files.len {
        let p = st.open_files[i].full_path[..];
        if follows_move(p, dest[..], entry.is_dir) { return false; }
        if !follows_move(p, old, entry.is_dir) { continue; }
        if !local_fs::relocated_path_fits(old.len, dest.len, p.len) { return false; }
        if file_dirty(st, i) && st.data_dir.len > 0 {
            var content: u8[>..] = [];
            if !document_content(st, i, content) { return false; }
        }
    }
    if !local_fs::entry_matches(st.explorer_rename_id, old) || !local_fs::move_exclusive(old, dest[..]) { return false; }
    relocate_breakpoints(st, old, dest[..], entry.is_dir);

    var backup_ok = true;
    var previous_active: u8[..512] = "";
    for i in st.open_files.len {
        let tab = st.open_files[i];
        if !follows_move(tab.full_path[..], old, entry.is_dir) { continue; }
        let moved = str(dest[..], tab.full_path[old.len..]);
        // Keep the old recovery record until the replacement is durable.
        if st.data_dir.len > 0 && file_dirty(st, i) {
            var content: u8[>..] = [];
            if document_content(st, i, content) &&
               kense_storage::save_hot_backup(st.data_dir[..], moved, content[..], tab.disk_digest[..]) {
                kense_storage::remove_hot_backup(st.data_dir[..], backup_key(tab));
            } else { backup_ok = false; }
        }
        st.open_files[i].backup_key.clear();
        local_fs::copy_512(st.open_files[i].full_path, moved);
        if !entry.is_dir { local_fs::copy_128(st.open_files[i].name, file_basename(moved)); }
        // Preserve document identity, undo state and baseline while invalidating
        // outstanding edit responses addressed to the former URI.
        st.open_files[i].revision = document_store::next_identity(tab.revision);
        if i == st.active_file_idx { previous_active = tab.full_path; }
    }
    for i in st.nav_history.len {
        let previous = st.nav_history[i];
        if !follows_move(previous.full_path[..], old, entry.is_dir) { continue; }
        if !local_fs::relocated_path_fits(old.len, dest.len, previous.full_path.len) {
            st.nav_history.clear();
            st.nav_pos = -1;
            break;
        }
        let moved = str(dest[..], previous.full_path[old.len..]);
        local_fs::copy_512(st.nav_history[i].full_path, moved);
        if !entry.is_dir { local_fs::copy_128(st.nav_history[i].name, file_basename(moved)); }
    }
    st.workspace_dirty = true;
    st.ws_symbols.clear();
    refresh_explorer(st);
    refresh_git_status(st);
    if previous_active.len > 0 {
        send_lsp_did_open_active(st);
        sync_active_doc_to_exthost(st, "open");
    }
    if backup_ok {
        show_toast(st, if st.zh { "已重命名" } else { "Renamed item" }, now_ms);
    } else {
        show_toast(st, if st.zh { "已重命名，未能更新恢复备份" } else { "Renamed item. Recovery backup could not be updated." }, now_ms);
    }
    return true;
}

fn commit_explorer_rename(st: AppState&, now_ms: i64) {
    if !rename_explorer_entry(st, st.explorer_rename_idx, now_ms) {
        show_toast(st, if st.zh { "无法重命名，原项目已变化、目标已存在或路径无效" } else { "Cannot rename. Source changed, target exists or path is invalid." }, now_ms);
    }
    st.explorer_rename_idx = -1;
    st.explorer_rename_path.clear();
    st.explorer_rename_buf.clear();
}

// Confirmed path, parent containment and current type are checked again
// immediately before the move. Dirty descendants veto the whole directory.
fn can_trash_entry(same_path: bool, valid_parent: bool, dirty: bool, directory: bool, kind: i32) -> bool
    ensures same_target: !result || (same_path && valid_parent)
    ensures preserve_dirty: !dirty || !result
    ensures matching_type: !result || ((directory && kind == 2) || (!directory && (kind == 1 || kind == 3)))
    ensures eligible: !(same_path && valid_parent && !dirty && ((directory && kind == 2) || (!directory && (kind == 1 || kind == 3)))) || result
{
    return same_path && valid_parent && !dirty && (if directory { kind == 2 } else { kind == 1 || kind == 3 });
}

fn confirm_explorer_delete(st: AppState&, idx: i64, now_ms: i64) {
    st.explorer_trashed_path.clear();
    if !st.folder_open || idx < 0 || idx >= st.tree_entries.len { return; }
    let entry = st.tree_entries[idx];
    let target_full = entry.full_path[..];
    if !path_within_workspace(st.folder_path[..], target_full) {
        st.explorer_delete_idx = -1;
        st.explorer_delete_path.clear();
        show_toast(st, if st.zh { "所选路径不可用，已取消" } else { "Selected path is unavailable. Move cancelled." }, now_ms);
        return;
    }
    let same_path = st.explorer_delete_idx == idx && st.explorer_delete_path[..] == target_full;
    if !same_path {
        st.explorer_delete_id = local_fs::entry_identity(target_full);
        if st.explorer_delete_id.data.len == 0 {
            st.explorer_delete_idx = -1;
            st.explorer_delete_path.clear();
            show_toast(st, if st.zh { "无法确认所选项目，请刷新目录" } else { "Cannot identify selection. Refresh Explorer." }, now_ms);
            return;
        }
        st.explorer_delete_idx = idx;
        st.explorer_delete_path = entry.full_path;
        show_toast(st, if st.zh { "再次点击移到废纸篓，可在访达中恢复" } else { "Click again to move to Trash. You can put it back in Finder." }, now_ms);
        return;
    }
    st.explorer_delete_idx = -1;
    st.explorer_delete_path.clear();
    var dirty = false;
    for i in st.open_files.len {
        if follows_move(st.open_files[i].full_path[..], target_full, entry.is_dir) && file_dirty(st, i) {
            dirty = true;
            break;
        }
    }
    var parent: u8[..512] = "";
    let valid_parent = local_fs::selected_parent(st.folder_path[..], target_full, false, parent);
    if !can_trash_entry(same_path, valid_parent, dirty, entry.is_dir, stat_kind(target_full, false)) ||
       !local_fs::entry_matches(st.explorer_delete_id, target_full) {
        if dirty {
            show_toast(st, if st.zh { "目标包含未保存的修改，请先保存或关闭" } else { "Save or close edited files before moving to Trash." }, now_ms);
        } else {
            show_toast(st, if st.zh { "目标已变化，已取消移到废纸篓" } else { "Target changed. Move to Trash cancelled." }, now_ms);
        }
        return;
    }
    if !platform_adapter::move_to_trash(target_full, st.explorer_trashed_path) {
        show_toast(st, if st.zh { "移到废纸篓失败，未执行永久删除" } else { "Move to Trash failed. No permanent deletion attempted." }, now_ms);
        return;
    }
    relocate_breakpoints(st, target_full, "", entry.is_dir);
    var n = st.open_files.len;
    while n > 0 {
        n -= 1;
        if follows_move(st.open_files[n].full_path[..], target_full, entry.is_dir) { close_open_file(st, n); }
    }
    st.workspace_dirty = true;
    st.ws_symbols.clear();
    refresh_explorer(st);
    refresh_git_status(st);
    show_toast(st, if st.zh { "已移到废纸篓，可在访达中选择“放回原处”恢复" } else { "Moved to Trash. Choose Put Back in Finder to restore." }, now_ms);
}

fn toggle_split_terminal(st: AppState&, now_ms: i64) {
    if st.term_split {
        st.term_split = false;
        st.term_split_idx = -1;
        return;
    }
    if st.term_sessions.len == 0 {
        let _ = open_new_terminal(st, now_ms);
    }
    if st.term_sessions.len < 2 {
        let first_idx = st.active_term_idx;
        if open_new_terminal(st, now_ms) {
            st.term_split = true;
            st.term_split_idx = st.active_term_idx;
            if first_idx >= 0 { st.active_term_idx = first_idx; }
        }
    } else {
        st.term_split = true;
        st.term_split_idx = if st.active_term_idx == 0 { 1 } else { 0 };
    }
}

fn focused_editable(st: const AppState&) -> bool {
    let idx = focused_file(st);
    return idx >= 0 && idx < st.open_files.len && !st.open_files[idx].binary && !st.open_files[idx].read_only;
}

fn active_editor_buf_mut(st: AppState&) -> text_buffer::TextBuffer& {
    return pane_buffer(st, if st.split_editor { st.active_editor_pane } else { 0 });
}

fn status_position(st: AppState&) -> i64, i64 {
    let buf .= active_editor_buf_mut(st);
    if buf.cursor_line < 0 || buf.cursor_line >= buf.lines.len { return 1, 1; }
    let line = text_buffer::line_full_slice(text_buffer::ovf_arena_ref(buf.arena_slot), buf.lines[buf.cursor_line]);
    // The editing cursor uses a byte offset. Display one column per Unicode scalar.
    var col: i64 = 1;
    for i in text_buffer::clamp_col(buf.cursor_col, line.len) {
        if (line[i] & 0xC0) != 0x80 { col += 1; }
    }
    return buf.cursor_line + 1, col;
}

fn goto_focused_line(st: AppState&, requested: i64, commit: bool) -> bool {
    let idx = focused_file(st);
    if idx < 0 || idx >= st.open_files.len || st.open_files[idx].binary { return false; }
    let buf .= active_editor_buf_mut(st);
    let target = document_store::status_line(requested, buf.lines.len);
    if target < 0 { return false; }
    if commit {
        buf.cursor_line = target;
        buf.cursor_col = 0;
        text_buffer::clear_selection(buf);
        text_buffer::clear_extra_cursors(buf);
    }
    // Each renderer clamps to its own measured viewport.
    let top = if target > 5 { target - 5 } else { 0 };
    let pane = if st.split_editor { st.active_editor_pane } else { 0 };
    if pane == 1 { st.split_scroll_line = top; }
    else if pane == 2 { st.grid_scroll3 = top; }
    else if pane == 3 { st.grid_scroll4 = top; }
    else { st.editor_scroll_line = top; }
    return true;
}

fn set_focused_eol(st: AppState&, crlf: bool) -> bool {
    if !focused_editable(st) || !text_buffer::change_eol(active_editor_buf_mut(st), crlf) { return false; }
    mark_active_editor_dirty(st);
    return true;
}

fn schedule_language_sync(st: AppState&) {
    if st.headless_mode || !st.workers.started || !workspace_can_run(st) || st.active_file_idx < 0 { return; }
    st.ext_sync_pending = true;
    st.ext_sync_due_ms = 0;
    st.lsp_change_pending = true;
    st.lsp_change_due_ms = 0;
}

fn set_focused_language(st: AppState&, language: i32, automatic: bool = false) -> bool {
    let idx = focused_file(st);
    if idx < 0 || idx >= st.open_files.len || st.open_files[idx].binary ||
       !ide_state::accepts_language_mode(language, automatic) { return false; }
    if st.open_files[idx].lang_override == language { return false; }
    st.open_files[idx].lang_override = language;
    // The language server and cached lexer state are bound to the primary document.
    if idx == st.active_file_idx {
        st.lex_states_dirty = true;
        schedule_language_sync(st);
    }
    return true;
}

fn sync_split_if_same_file(st: AppState&) {
    if !st.split_editor { return; }
    let idx = focused_file(st);
    if idx < 0 { return; }
    for i in 4 {
        let pane = i as! i32;
        if pane == st.active_editor_pane || pane_file(st, pane) != idx { continue; }
        let dst .= pane_buffer(st, pane);
        let line = dst.cursor_line;
        let col = dst.cursor_col;
        if text_buffer::clone_buffer(active_editor_buf_mut(st), dst) {
            dst.cursor_line = text_buffer::clamp_line(line, dst.lines.len);
            if dst.lines.len > 0 { dst.cursor_col = text_buffer::snap_utf8_boundary(text_buffer::line_text(dst, dst.cursor_line), col); }
            dst.has_sel = false;
        }
    }
}

fn lex_needs_update(st: const AppState&) -> bool {
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len { return st.line_lex_states.len > 0; }
    return st.lex_states_dirty || st.lex_document_id != st.open_files[st.active_file_idx].document_id ||
        st.lex_language != effective_lang_id(st, st.active_file_idx) ||
        st.editor_buf.lex_valid_lines < st.line_lex_states.len ||
        st.line_lex_states.len < text_buffer::lex_target(st.editor_buf.lines.len, st.editor_buf.large_file_mode, st.editor_scroll_line);
}

fn rebuild_lex_states(st: AppState&) {
    st.lex_states_dirty = false;
    let n = st.editor_buf.lines.len;
    if n == 0 || st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len {
        st.line_lex_states.clear();
        st.line_bracket_depths.clear();
        st.editor_buf.lex_valid_lines = 0;
        st.lex_document_id = -1;
        return;
    }
    let lang_id = effective_lang_id(st, st.active_file_idx);
    let id = st.open_files[st.active_file_idx].document_id;
    let cached = st.line_lex_states.len;
    let same = st.lex_document_id == id && st.lex_language == lang_id && st.line_bracket_depths.len == cached;
    let limit = text_buffer::lex_target(n, st.editor_buf.large_file_mode, st.editor_scroll_line);
    let start = text_buffer::lex_start(same, st.editor_buf.lex_valid_lines, cached, limit);
    var state = if start > 0 { st.line_lex_states[start] } else { syntax_lexer::LEX_NORMAL };
    var depth = if start > 0 { st.line_bracket_depths[start] } else { 0 };
    st.line_lex_states.resize(limit, 0);
    st.line_bracket_depths.resize(limit, 0);
    var spans: syntax_lexer::TokenSpan[>..] = [];
    for i in start..limit {
        // A matching input only permits reuse after ALL edits. New rows have
        // no saved state, and structural edits invalidate the entire suffix.
        if same && cached >= limit && i > st.editor_buf.lex_last_edit &&
           st.line_lex_states[i] == state && st.line_bracket_depths[i] == depth { break; }
        st.line_lex_states[i] = state;
        st.line_bracket_depths[i] = depth;
        let line = text_buffer::line_text(st.editor_buf, i);
        if line.len <= 100000 {
            state = syntax_lexer::tokenize_line_stateful_depth(line, lang_id, state, depth, spans);
        }
    }
    st.lex_document_id = id;
    st.lex_language = lang_id;
    st.editor_buf.lex_valid_lines = limit;
    st.editor_buf.lex_last_edit = -1;
}

fn jump_diff_hunk(st: AppState&, dir: i64) {
    if !st.diff_mode || st.diff_lines.len == 0 { return; }
    let cur = st.diff_scroll_line;
    if dir >= 0 {
        for i in (cur + 1)..st.diff_lines.len {
            if st.diff_lines[i].kind == ide_state::DIFF_HUNK {
                st.diff_scroll_line = i;
                return;
            }
        }
        for i in 0..st.diff_lines.len {
            if st.diff_lines[i].kind == ide_state::DIFF_HUNK {
                st.diff_scroll_line = i;
                return;
            }
        }
    } else {
        var i = if cur - 1 >= st.diff_lines.len { st.diff_lines.len - 1 } else { cur - 1 };
        while i >= 0 {
            if st.diff_lines[i].kind == ide_state::DIFF_HUNK {
                st.diff_scroll_line = i;
                return;
            }
            i -= 1;
        }
        i = st.diff_lines.len - 1;
        while i >= 0 {
            if st.diff_lines[i].kind == ide_state::DIFF_HUNK {
                st.diff_scroll_line = i;
                return;
            }
            i -= 1;
        }
    }
}

fn refresh_workspace_symbols(st: AppState&) {
    if !st.folder_open || st.folder_path.len == 0 {
        st.ws_symbols.clear();
        return;
    }
    let _ = code_intel::index_workspace_symbols(st.folder_path[..], st.ws_symbols);
}

fn trigger_autocomplete(st: AppState&) {
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len {
        st.comp_open = false;
        return;
    }
    let lang_id = effective_lang_id(st, focused_file(st));
    request_cursor_feature(st, async_worker::LREQ_COMPLETION);
    let ebuf .= active_editor_buf_mut(st);
    let n = code_intel::complete_at(ebuf, lang_id, st.ws_symbols[..], st.comp_items);
    if n > 0 {
        st.comp_open = true;
        st.comp_sel = ide_state::clamp_completion_idx(st.comp_sel, n);
    } else {
        st.comp_open = false;
        st.comp_sel = 0;
    }
}

// Replace the prefix and insert the UTF-8 payload as one bounded undo step.
// A failed preflight must leave the prefix and original selection intact.
fn insert_editor_suggestion(ebuf: text_buffer::TextBuffer&, start: i64, body: const u8[:]) -> bool {
    if !ebuf.load_complete || ebuf.cursor_line < 0 || ebuf.cursor_line >= ebuf.lines.len ||
        start < 0 || start > ebuf.cursor_col || body.len == 0 { return false; }
    let old_sel = ebuf.has_sel;
    let old_line = ebuf.sel_anchor_line;
    let old_col = ebuf.sel_anchor_col;
    ebuf.has_sel = start != ebuf.cursor_col;
    ebuf.sel_anchor_line = ebuf.cursor_line;
    ebuf.sel_anchor_col = start;
    if text_buffer::insert_text(ebuf, body) { return true; }
    ebuf.has_sel = old_sel;
    ebuf.sel_anchor_line = old_line;
    ebuf.sel_anchor_col = old_col;
    return false;
}

fn accept_completion(st: AppState&) -> bool {
    if !st.comp_open || st.comp_items.len == 0 || !focused_editable(st) { return false; }
    let idx = ide_state::clamp_completion_idx(st.comp_sel, st.comp_items.len);
    let label = if st.comp_items[idx].insert_text.len > 0 { st.comp_items[idx].insert_text[..] } else { st.comp_items[idx].label[..] };
    let ebuf .= active_editor_buf_mut(st);
    var prefix: u8[..96] = "";
    var start_col: i64 = 0;
    if !code_intel::ident_prefix_at_cursor(ebuf, prefix, start_col) ||
       !insert_editor_suggestion(ebuf, start_col, label) { return false; }
    st.comp_open = false;
    clear_inline_completion(st);
    mark_active_editor_dirty(st);
    ensure_cursor_visible(st);
    return true;
}

fn goto_definition_at_cursor(st: AppState&, now_ms: i64) -> bool {
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len { return false; }
    // Prefer real semantic LSP textDocument/definition when active
    if !st.headless_mode && st.workers.started && st.lsp_state == lsp_protocol::LSP_READY {
        request_cursor_feature(st, async_worker::LREQ_DEFINITION);
        if st.navigation_request.seq > 0 || st.deferred_cursor_kind == async_worker::LREQ_DEFINITION { return true; }
    }
    if st.ws_symbols.len == 0 && st.folder_open { refresh_workspace_symbols(st); }
    let ebuf .= active_editor_buf_mut(st);
    var word: u8[..96] = "";
    if !code_intel::word_under_cursor(ebuf, word) { return false; }
    var cur_rel: u8[..256] = "";
    let full = st.open_files[st.active_file_idx].full_path[..];
    if st.folder_open && st.folder_path.len > 0 && starts_with(full, st.folder_path[..]) && full.len > st.folder_path.len + 1 {
        cpy256(cur_rel, full[st.folder_path.len + 1..full.len]);
    } else {
        cpy256(cur_rel, st.open_files[st.active_file_idx].name[..]);
    }
    var dst_rel: u8[..256] = "";
    var dst_ln: i64 = 0;
    if code_intel::goto_definition(word[..], cur_rel[..], st.ws_symbols[..], dst_rel, dst_ln) {
        if dst_rel[..] == cur_rel[..] {
            st.editor_buf.cursor_line = text_buffer::clamp_line(dst_ln, st.editor_buf.lines.len);
            st.editor_buf.cursor_col = 0;
            st.editor_scroll_line = text_buffer::clamp_scroll_top(dst_ln - 5, st.editor_buf.lines.len, 24);
            record_nav_location(st);
        } else {
            open_file_by_rel_path(st, dst_rel[..], dst_ln + 1);
        }
        return true;
    }
    var msg: u8[>..] = [];
    msg.append(if st.zh { "未找到定义: " } else { "No definition found: " });
    msg.append(word[..]);
    show_toast(st, msg[..], now_ms);
    return false;
}

fn reference_zone_current(st: const AppState&) -> bool {
    let idx = pane_file(st, st.ref_zone_pane);
    if idx < 0 || idx >= st.open_files.len { return false; }
    return document_store::response_current(st.open_files[idx].document_id, st.open_files[idx].revision,
        st.ref_zone_id, st.ref_zone_revision);
}

fn peek_references_at_cursor(st: AppState&, now_ms: i64) -> bool {
    if !st.folder_open || st.active_file_idx < 0 { return false; }
    let ebuf .= active_editor_buf_mut(st);
    var word: u8[..96] = "";
    if !code_intel::word_under_cursor(ebuf, word) { return false; }
    let target = focused_file(st);
    if target < 0 || target >= st.open_files.len { return false; }
    st.ref_zone_line = ebuf.cursor_line;
    st.ref_zone_pane = if st.split_editor { st.active_editor_pane } else { 0 };
    st.ref_zone_id = ensure_document_id(st, target);
    st.ref_zone_revision = st.open_files[target].revision;
    st.ref_zone_reveal = true;
    st.ref_peek_word.clear();
    st.ref_peek_word.append(word[..]);
    st.ref_peek_sel = 0;
    st.ref_peek_open = false;
    st.ref_peek_hits.clear();
    cancel_cursor_requests(st);
    request_cursor_feature(st, async_worker::LREQ_REFERENCES);
    if st.reference_request.seq > 0 || st.deferred_cursor_kind == async_worker::LREQ_REFERENCES { return true; }
    let n = code_intel::find_references(st.folder_path[..], word[..], st.ref_peek_hits);
    if n > 0 {
        st.ref_peek_open = true;
        return true;
    }
    st.ref_peek_open = false;
    show_toast(st, if st.zh { "未找到引用" } else { "No references found" }, now_ms);
    return false;
}

fn peek_call_hierarchy_at_cursor(st: AppState&, now_ms: i64) -> bool {
    if !focused_editable(st) || st.lsp_state != lsp_protocol::LSP_READY { return false; }
    st.ref_peek_open = false;
    st.ref_peek_hits.clear();
    request_cursor_feature(st, async_worker::LREQ_CALL_HIERARCHY);
    return st.reference_request.seq > 0;
}

fn peek_type_hierarchy_at_cursor(st: AppState&, now_ms: i64) -> bool {
    if !focused_editable(st) || st.lsp_state != lsp_protocol::LSP_READY { return false; }
    st.ref_peek_open = false;
    st.ref_peek_hits.clear();
    request_cursor_feature(st, async_worker::LREQ_TYPE_HIERARCHY);
    return st.reference_request.seq > 0;
}

fn open_diagnostic(st: AppState&, d: k_tools::DiagnosticItem) {
    if d.file.len == 0 || d.line < 1 { return; }
    var target: u8[>..] = [];
    if d.file[0] == '/' { target.append(d.file[..]); }
    else {
        let offset: i64 = if starts_with(d.file[..], "./") { 2 } else { 0 };
        if !st.folder_open || !k_tools::search_file_path(st.folder_path[..], d.file[offset..], target) { return; }
    }
    if !os::file_exists(target[..]) || os::is_dir(target[..]) { return; }
    open_file_by_rel_path(st, target[..], d.line);
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len ||
       st.open_files[st.active_file_idx].full_path[..] != target[..] { return; }
    st.active_editor_pane = 0;
    let b .= st.editor_buf;
    text_buffer::clear_extra_cursors(b);
    text_buffer::clear_selection(b);
    if b.cursor_line != d.line - 1 || !k_tools::diagnostic_range_valid(d.start_col, d.end_col, d.source_line.len) { return; }
    let row = text_buffer::line_text(b, b.cursor_line);
    if row != d.source_line[..] { return; }
    b.sel_anchor_col = d.start_col;
    b.cursor_col = d.end_col;
    b.has_sel = true;
    ensure_cursor_visible(st);
}

fn jump_next_problem(st: AppState&, now_ms: i64) {
    if st.diagnostics.len == 0 {
        show_toast(st, if st.zh { "当前无诊断问题" } else { "No diagnostics in workspace" }, now_ms);
        return;
    }
    let cur_ln1 = st.editor_buf.cursor_line + 1;
    var pick: i64 = 0;
    for i in st.diagnostics.len {
        if st.diagnostics[i].line > cur_ln1 {
            pick = i;
            break;
        }
    }
    let d = st.diagnostics[pick];
    open_diagnostic(st, d);
    var msg: u8[>..] = [];
    msg.append(d.file[..]); msg.push(':'); format(msg, d.line); msg.append(" — "); msg.append(d.message[..]);
    show_toast(st, msg[..], now_ms);
}

fn apply_diff_hunk(st: AppState&, hunk_idx: i64, revert: bool, now_ms: i64) {
    if !st.folder_open || st.diff_rel_path.len == 0 || st.diff_commit_hash.len > 0 { return; }
    var gl: u8[>..] = [];
    let ok = git_ops::git_apply_hunk(git_root(st), st.diff_rel_path[..], st.diff_lines[..], hunk_idx, st.diff_staged, revert, gl);
    if ok {
        refresh_git_status(st);
        let _ = git_ops::git_diff_file(git_root(st), st.diff_rel_path[..], st.diff_staged, st.diff_lines);
        if st.diff_lines.len == 0 { st.diff_mode = false; }
        if revert && st.active_file_idx >= 0 && !st.open_files[st.active_file_idx].dirty {
            load_active_file_into_editor(st);
        }
        show_toast(st, if revert {
            if st.zh { "已还原代码块" } else { "Reverted hunk" }
        } else if st.diff_staged {
            if st.zh { "已取消暂存代码块" } else { "Unstaged hunk" }
        } else {
            if st.zh { "已暂存代码块" } else { "Staged hunk" }
        }, now_ms);
    } else {
        show_toast(st, if gl.len > 0 { gl[..] } else { if st.zh { "代码块操作失败" } else { "Hunk operation failed" } }, now_ms);
    }
}

fn open_commit_diff(st: AppState&, commit_hash: const u8[:], rel_path: const u8[:], now_ms: i64) {
    close_search_editor(st);
    if !st.folder_open || commit_hash.len == 0 { return; }
    // Publish the selected commit and its lines together, preserving the
    // previous view when Git cannot resolve the requested revision.
    var lines: ide_state::DiffLine[>..] = [];
    let ok = git_ops::git_show_file_diff(git_root(st), commit_hash, rel_path, lines);
    if ide_state::commit_diff_ready(ok, lines.len) {
        var hash: u8[..16] = "";
        let hn = if commit_hash.len > 16 { 16 } else { commit_hash.len };
        hash.append(commit_hash[..hn]);
        var path: u8[..256] = "";
        git_ops::cpy256(path, if rel_path.len > 0 { rel_path } else { commit_hash });
        st.diff_commit_hash = hash;
        st.diff_rel_path = path;
        st.diff_staged = false;
        st.diff_lines.clear();
        st.diff_lines.append(lines[..]);
        st.diff_mode = true;
        if st.settings_mode == ide_state::SETTINGS_TAB { st.settings_mode = ide_state::SETTINGS_CLOSED; }
    } else {
        show_toast(st, if st.zh { "该提交无文本差异" } else { "No text diff in commit" }, now_ms);
    }
}

fn mark_active_editor_dirty(st: AppState&) {
    let idx = focused_file(st);
    if idx < 0 || idx >= st.open_files.len { return; }
    st.open_files[idx].dirty = true;
    let edited = time::monotonic_ns() / 1000000;
    st.open_files[idx].edited_ms = edited;
    let due = document_store::auto_save_deadline(edited, st.auto_save_delay_ms);
    if st.auto_save_due_ms < 0 || due < st.auto_save_due_ms { st.auto_save_due_ms = due; }
    if st.snippet_stops.len > 0 {
        if track_snippet_edit(st) { st.snippet_revision = document_store::next_identity(st.snippet_revision); }
        else { st.snippet_stops.clear(); }
    }
    st.open_files[idx].revision = document_store::next_identity(st.open_files[idx].revision);
    active_editor_buf_mut(st).dirty = true;
    cancel_cursor_requests(st);
    if idx != st.active_file_idx { sync_split_if_same_file(st); return; }
    st.ref_peek_open = false;
    st.hint_request.seq = 0;
    st.lsp_inlay_hints.clear();
    st.lex_states_dirty = true;
    if st.workers.started && !st.headless_mode && workspace_can_run(st) {
        st.lsp_change_pending = true;
        st.lsp_change_due_ms = (time::monotonic_ns() / 1000000) + 180;
    }
    if !st.headless_mode && st.workers.started {
        st.ext_sync_pending = true;
        st.ext_sync_due_ms = (time::monotonic_ns() / 1000000) + 220;
    }
    if st.diff_mode && st.diff_editable && st.diff_commit_hash.len == 0 {
        recompute_live_diff(st);
    }
    sync_split_if_same_file(st);
}

fn set_editor_cursor_from_click(
    st: AppState&,
    li: i64,
    click_x: f32,
    code_origin_x: f32,
    font_sz: f32,
    extend_sel: bool,
    click_y: f32 = -1.0,
    row_origin_y: f32 = 0.0,
    row_width: f32 = 0.0,
    line_h: f32 = 22.0,
) {
    let buf .= active_editor_buf_mut(st);
    if li < 0 || li >= buf.lines.len { return; }
    if !extend_sel {
        text_buffer::clear_selection(buf);
        text_buffer::clear_extra_cursors(buf);
    }
    let ltxt = text_buffer::line_text(buf, li);
    var col_est: i64 = 0;
    if st.editor_word_wrap && st.active_editor_pane == 0 && row_width > 40.0 && click_y >= row_origin_y {
        let cell_w = gpu_host::mono_cell_width(font_sz);
        let cols_per_row: i64 = if cell_w > 1.0 { (row_width / cell_w) as! i64 } else { 80 };
        let sub_row: i64 = if line_h > 1.0 { ((click_y - row_origin_y) / line_h) as! i64 } else { 0 };
        let sub_col: i64 = if cell_w > 1.0 && click_x > code_origin_x { ((click_x - code_origin_x) / cell_w) as! i64 } else { 0 };
        col_est = text_buffer::wrap_visual_pos_to_col(ltxt.len, if cols_per_row < 8 { 8 } else { cols_per_row }, sub_row, sub_col);
    } else {
        let sx: f32 = if !st.editor_word_wrap {
            if st.active_editor_pane == 1 { st.split_scroll_x } else if st.active_editor_pane >= 2 { 0.0 } else { st.editor_scroll_x }
        } else { 0.0 };
        let rel_x: f32 = (click_x - code_origin_x) + sx;
        col_est = gpu_host::byte_col_from_pixel_x(font_sz, ltxt, rel_x);
    }
    if extend_sel {
        text_buffer::anchor_select_to(buf, li, col_est);
    } else {
        buf.cursor_line = li;
        buf.cursor_col = text_buffer::snap_utf8_boundary(ltxt, text_buffer::clamp_col(col_est, ltxt.len));
    }
}

fn ensure_cursor_visible(st: AppState&) {
    let buf .= active_editor_buf_mut(st);
    let ln = buf.cursor_line;
    if st.split_editor && st.active_editor_pane >= 2 {
        let top = if st.active_editor_pane == 2 { st.grid_scroll3 } else { st.grid_scroll4 };
        let adjusted = if ln < top { ln } else if ln >= top + 10 { ln - 9 } else { top };
        if st.active_editor_pane == 2 { st.grid_scroll3 = adjusted; } else { st.grid_scroll4 = adjusted; }
        return;
    }
    if st.split_editor && st.active_editor_pane == 1 {
        if ln < st.split_scroll_line { st.split_scroll_line = ln; }
        else if ln >= st.split_scroll_line + 34 { st.split_scroll_line = text_buffer::clamp_scroll_top(ln - 30, buf.lines.len, 32); }
        return;
    }
    if ln < st.editor_scroll_line {
        st.editor_scroll_line = ln;
    } else if ln >= st.editor_scroll_line + 34 {
        st.editor_scroll_line = text_buffer::clamp_scroll_top(ln - 30, buf.lines.len, 32);
    }
    // Horizontal scroll follow when word wrap is off
    if !st.editor_word_wrap && ln >= 0 && ln < buf.lines.len {
        let font_sz: f32 = st.editor_font_size;
        let ccol = text_buffer::clamp_col(buf.cursor_col, text_buffer::line_text(buf, ln).len);
        let cx = gpu_host::measure_mono_width(font_sz, text_buffer::line_text(buf, ln)[0..ccol]);
        if cx < st.editor_scroll_x {
            st.editor_scroll_x = if cx > 40.0 { cx - 40.0 } else { 0.0 };
        } else if cx > st.editor_scroll_x + 560.0 {
            st.editor_scroll_x = cx - 480.0;
        }
    } else {
        st.editor_scroll_x = 0.0;
    }
}

fn open_settings(st: AppState&, as_tab: bool = false) {
    close_search_editor(st);
    close_file_icon_picker(st);
    st.manage_menu_open = false;
    st.user_menu_open = false;
    st.more_menu_open = false;
    st.quick_open_visible = false;
    if as_tab || !st.settings_use_modal {
        st.settings_mode = ide_state::SETTINGS_TAB;
        st.mode = kense_workspace::MODE_IDE;
    } else {
        st.settings_mode = ide_state::SETTINGS_MODAL;
    }
    st.active_input = INPUT_SETTINGS_SEARCH;
}

fn open_file_by_full_path(st: AppState&, full_path: const u8[:], display_name: const u8[:]) {
    close_search_editor(st);
    if full_path.len == 0 || full_path.len > 512 { return; }
    stash_active_editor_buffer(st);
    for i in st.open_files.len {
        if st.open_files[i].full_path[..] == full_path {
            st.active_file_idx = i;
            st.diff_mode = false;
            if st.settings_mode == ide_state::SETTINGS_TAB { st.settings_mode = ide_state::SETTINGS_CLOSED; }
            load_active_file_into_editor(st);
            record_nav_location(st);
            return;
        }
    }
    var tab = kense_workspace::OpenFile { line_count: 0, dirty: false, .. };
    local_fs::copy_128(tab.name, display_name);
    local_fs::copy_512(tab.full_path, full_path);
    st.open_files.push(tab);
    st.active_file_idx = st.open_files.len - 1;
    st.diff_mode = false;
    if st.settings_mode == ide_state::SETTINGS_TAB { st.settings_mode = ide_state::SETTINGS_CLOSED; }
    load_active_file_into_editor(st);
    record_nav_location(st);
}

fn sync_portable(st: AppState&, pull: bool) -> bool {
    var dir: u8[>..] = [];
    if !env("KSTUDIO_SETTINGS_SYNC_DIR", dir) || dir.len == 0 || !os::is_dir(dir[..]) { return false; }
    if st.prefs_dirty && !write_dirty_preferences(st, false) { return false; }
    var p = st.user_editor;
    if !pull { return kense_storage::export_portable(dir[..], p); }
    if !kense_storage::import_portable(dir[..], p) ||
       !kense_storage::save_prefs(st.data_dir[..], p, st.oversized_user_icon_id[..]) { return false; }
    st.user_editor = p;
    load_appearance(st, p);
    apply_editor_preferences(st);
    change_theme(st, p.theme_mode);
    set_keymap(st, p.idea_keymap);
    set_ui_scale(st, p.ui_scale_percent);
    return true;
}

fn open_settings_json(st: AppState&, now_ms: i64) {
    flush_prefs_if_dirty(st, false);
    if st.settings_scope == 1 && st.folder_open && st.folder_path.len > 0 {
        let ws_path = str(st.folder_path[..], "/.kstudio/settings.json");
        if !os::file_exists(ws_path) {
            st.prefs_dirty = true;
            flush_prefs_if_dirty(st);
            if !os::file_exists(ws_path) { return; }
        }
        st.settings_mode = ide_state::SETTINGS_CLOSED;
        st.mode = kense_workspace::MODE_IDE;
        open_file_by_full_path(st, ws_path, "settings.json");
        st.active_input = INPUT_EDITOR;
        return;
    }
    if st.data_dir.len == 0 {
        show_toast(st, if st.zh { "未找到配置目录" } else { "Settings directory unavailable" }, now_ms);
        return;
    }
    let jpath = str(st.data_dir[..], "/desktop.json");
    if !os::file_exists(jpath) {
        st.prefs_dirty = true;
        flush_prefs_if_dirty(st);
    }
    st.settings_mode = ide_state::SETTINGS_CLOSED;
    st.mode = kense_workspace::MODE_IDE;
    open_file_by_full_path(st, jpath, "desktop.json");
    st.active_input = INPUT_EDITOR;
}

fn open_diff_for_file(st: AppState&, rel_path: const u8[:], staged: bool, now_ms: i64) {
    close_search_editor(st);
    if !st.folder_open || !git_ops::valid_diff_path(git_root(st), rel_path) || git_root(st).len + rel_path.len + 1 > 512 { return; }
    st.diff_commit_hash.clear();
    git_ops::cpy256(st.diff_rel_path, rel_path);
    st.diff_staged = staged;
    let ok = git_ops::git_diff_file(git_root(st), rel_path, staged, st.diff_lines, st.diff_ignore_ws);
    if ok && st.diff_lines.len > 0 {
        // Load the exact diffed file into editor_buf so Editable Diff edits the right file (never a stale tab!)
        open_git_file(st, rel_path);
        st.diff_mode = true;
        if st.settings_mode == ide_state::SETTINGS_TAB { st.settings_mode = ide_state::SETTINGS_CLOSED; }
    } else {
        st.diff_mode = false;
        open_git_file(st, rel_path);
        show_toast(st, if st.zh { "无未提交差异，已打开原文件" } else { "No diff hunks — opened file" }, now_ms);
    }
}

// A relative breakpoint belongs to exactly one opened folder. Retain the
// current session's other recent folders without sending their points to DAP.
fn switch_breakpoint_scope(st: AppState&, next_root: const u8[:]) {
    if st.folder_open && st.folder_path[..] == next_root { return; }
    async_worker::g_dap_bps_tx.clear();
    if st.folder_open {
        for i in st.breakpoints.len {
            st.saved_breakpoints.push(ScopedBreakpoint { root_path: st.folder_path, item: st.breakpoints[i] });
        }
    }
    st.breakpoints.clear();
    var kept: i64 = 0;
    for i in st.saved_breakpoints.len {
        let saved = st.saved_breakpoints[i];
        if saved.root_path[..] == next_root {
            var point = saved.item;
            point.status = 0;
            point.verified_line = point.line;
            st.breakpoints.push(point);
        } else {
            for j in st.recent_folders.len {
                if st.recent_folders[j][..] != saved.root_path[..] { continue; }
                st.saved_breakpoints[kept] = saved;
                kept += 1;
                break;
            }
        }
    }
    st.saved_breakpoints.resize(kept);
}

fn breakpoint_path_fits(relative: i64, full: i64) -> bool
    ensures no_truncation: !result || (relative > 0 && relative <= full && full <= 256)
    ensures complete: !(relative > 0 && relative <= full && full <= 256) || result
{
    return relative > 0 && relative <= full && full <= 256;
}

fn relocate_breakpoints(st: AppState&, old: const u8[:], dest: const u8[:], directory: bool) {
    let root = st.folder_path[..];
    if root.len == 0 || !path_within_workspace(root, old) { return; }
    let prefix_len = root.len + (if root[root.len - 1] == '/' { 0 } else { 1 });
    var count: i64 = 0;
    var changed = false;
    for i in st.breakpoints.len {
        var bp = st.breakpoints[i];
        let absolute = bp.rel_path.len > 0 && bp.rel_path[0] == '/';
        let prefix = if absolute { 0 } else { prefix_len };
        if follows_move(bp.rel_path[..], old[prefix..], directory) {
            changed = true;
            if dest.len == 0 { continue; }
            let moved = str(dest[prefix..], bp.rel_path[old.len - prefix..]);
            if !breakpoint_path_fits(moved.len, prefix + moved.len) { continue; }
            bp.rel_path.clear();
            bp.rel_path.append(moved);
            bp.status = 0;
            bp.verified_line = bp.line;
        }
        st.breakpoints[count] = bp;
        count += 1;
    }
    st.breakpoints.resize(count);
    if changed { sync_live_breakpoints(st); }
}

fn sync_live_breakpoints(st: AppState&) {
    st.workspace_dirty = true;
    if !debug_state::is_session_active(st.dap_state) || !st.workers.started || !workspace_can_run(st) { return; }
    fill_dap_bps_tx(st);
    st.dap_seq += 1;
    let sent = async_worker::send_dap_req(st.workers, async_worker::DapReq {
        kind: async_worker::DREQ_SYNC_BPS, seq: st.dap_seq, ..
    });
    if !sent {
        show_toast(st, if st.zh { "断点更新未发送，请重试" } else { "Breakpoint update not sent. Retry." }, time::monotonic_ns() / 1000000);
    }
}

fn toggle_breakpoint(st: AppState&, rel_path: const u8[:], line: i64) {
    if rel_path.len == 0 || line < 1 { return; }
    for i in st.breakpoints.len {
        if st.breakpoints[i].rel_path[..] == rel_path && st.breakpoints[i].line == line {
            for j in (i + 1)..st.breakpoints.len { st.breakpoints[j - 1] = st.breakpoints[j]; }
            st.breakpoints.resize(st.breakpoints.len - 1);
            sync_live_breakpoints(st);
            return;
        }
    }
    if st.breakpoints.len < 64 {
        var size = rel_path.len;
        if st.folder_open && st.folder_path.len > 0 && rel_path[0] != '/' {
            size += st.folder_path.len;
            if st.folder_path[st.folder_path.len - 1] != '/' { size += 1; }
        }
        if !breakpoint_path_fits(rel_path.len, size) {
            show_toast(st, if st.zh { "断点路径超出调试器限制" } else { "Breakpoint path exceeds debugger limit" }, time::monotonic_ns() / 1000000);
            return;
        }
        var bp = ide_state::BreakpointItem { line: line, enabled: true, .. };
        git_ops::cpy256(bp.rel_path, rel_path);
        st.breakpoints.push(bp);
        sync_live_breakpoints(st);
    }
}

fn has_breakpoint_at(st: const AppState&, rel_path: const u8[:], line: i64) -> bool {
    for i in st.breakpoints.len {
        if st.breakpoints[i].enabled && st.breakpoints[i].line == line && st.breakpoints[i].rel_path[..] == rel_path {
            return true;
        }
    }
    return false;
}

fn find_tab_target(input: i32, expanded: bool, shift: bool) -> i32
    ensures forward: !(expanded && !shift && input == INPUT_EDITOR_FIND) || result == INPUT_EDITOR_REPLACE
    ensures reverse: !(expanded && shift && input == INPUT_EDITOR_REPLACE) || result == INPUT_EDITOR_FIND
    ensures unchanged: result == input || (expanded && ((!shift && input == INPUT_EDITOR_FIND) || (shift && input == INPUT_EDITOR_REPLACE)))
{
    if expanded && !shift && input == INPUT_EDITOR_FIND { return INPUT_EDITOR_REPLACE; }
    if expanded && shift && input == INPUT_EDITOR_REPLACE { return INPUT_EDITOR_FIND; }
    return input;
}

fn focus_find_field(st: AppState&, input: i32) {
    st.active_input = input;
    st.find_value_selected = if input == INPUT_EDITOR_FIND { st.find_query.len > 0 } else { st.find_replace.len > 0 };
}

fn toggle_editor_comment(st: AppState&, use_block: bool) {
    if !focused_editable(st) { return; }
    let ebuf .= active_editor_buf_mut(st);
    let lid = effective_lang_id(st, focused_file(st));
    if use_block {
        let open_tok = ide_state::block_comment_open(lid);
        let close_tok = ide_state::block_comment_close(lid);
        if text_buffer::toggle_block_comment(ebuf, open_tok, close_tok) {
            mark_active_editor_dirty(st);
        }
        return;
    }
    let pfx = ide_state::line_comment_prefix(lid);
    if pfx.len > 0 {
        text_buffer::toggle_line_comment(ebuf, pfx);
        mark_active_editor_dirty(st);
    } else if text_buffer::toggle_block_comment(ebuf, ide_state::block_comment_open(lid), ide_state::block_comment_close(lid)) {
        mark_active_editor_dirty(st);
    }
}

fn open_editor_find(st: AppState&, replace: bool) {
    if replace && !focused_editable(st) { return; }
    let to_replace = replace && st.find_open && st.active_input == INPUT_EDITOR_FIND;
    st.find_open = true;
    if replace { st.find_replace_open = true; }
    focus_find_field(st, if to_replace { INPUT_EDITOR_REPLACE } else { INPUT_EDITOR_FIND });
    refresh_editor_find(st);
}

fn refresh_editor_find(st: AppState&) {
    let ebuf .= active_editor_buf_mut(st);
    text_buffer::find_all_spans_ex(
        ebuf, st.find_query[..],
        st.find_match_case, st.find_whole_word, st.find_regex, st.find_in_sel,
        st.find_matches, st.find_match_c0, st.find_match_c1,
    );
    st.find_cur_idx = ide_state::wrap_match_index(st.find_cur_idx, 0, st.find_matches.len);
    if st.find_cur_idx >= 0 && st.find_cur_idx < st.find_matches.len {
        let ln = st.find_matches[st.find_cur_idx];
        ebuf.cursor_line = text_buffer::clamp_line(ln, ebuf.lines.len);
        if st.find_cur_idx < st.find_match_c0.len {
            ebuf.cursor_col = text_buffer::clamp_col(st.find_match_c0[st.find_cur_idx], text_buffer::line_text(ebuf, ebuf.cursor_line).len);
        }
        st.editor_scroll_line = text_buffer::clamp_scroll_top(ln - 5, ebuf.lines.len, 24);
    }
}

fn record_clipboard_history(st: AppState&, text: const u8[:]) {
    if text.len == 0 { return; }
    let n = if text.len > 512 { 512 } else { text.len };
    let clip = text[0..n];
    if st.clipboard_history.len > 0 && st.clipboard_history[0][..] == clip { return; }
    var entry: u8[..512] = "";
    entry.append(clip);
    if st.clipboard_history.len >= 16 { st.clipboard_history.resize(15); }
    st.clipboard_history.push(entry);
    var i = st.clipboard_history.len - 1;
    while i > 0 {
        st.clipboard_history[i] = st.clipboard_history[i - 1];
        i -= 1;
    }
    st.clipboard_history[0] = entry;
}

fn paste_clipboard_history(st: AppState&, idx: i64) -> bool {
    if !focused_editable(st) || idx < 0 || idx >= st.clipboard_history.len { return false; }
    let ebuf .= active_editor_buf_mut(st);
    let item = st.clipboard_history[idx];
    if st.reindent_paste { text_buffer::paste_indented(ebuf, item[..]); }
    else { text_buffer::paste_text(ebuf, item[..]); }
    mark_active_editor_dirty(st);
    ensure_cursor_visible(st);
    return true;
}

fn record_history_entry(hist: u8[..128][>..]&, idx: i64&, entry: const u8[:]) {
    if entry.len == 0 { return; }
    if hist.len == 0 || hist[hist.len - 1][..] != entry {
        var hq: u8[..128] = "";
        let n = if entry.len > 128 { 128 } else { entry.len };
        hq.append(entry[0..n]);
        hist.push(hq);
        if hist.len > 24 {
            for i in 1..hist.len { hist[i - 1] = hist[i]; }
            hist.resize(24);
        }
    }
    idx = hist.len;
}

fn editor_find_step(st: AppState&, delta: i64) {
    record_history_entry(st.find_history, st.find_hist_idx, st.find_query[..]);
    if st.find_matches.len == 0 {
        refresh_editor_find(st);
        return;
    }
    let ebuf .= active_editor_buf_mut(st);
    st.find_cur_idx = ide_state::wrap_match_index(st.find_cur_idx, delta, st.find_matches.len);
    if st.find_cur_idx >= 0 && st.find_cur_idx < st.find_matches.len {
        let ln = st.find_matches[st.find_cur_idx];
        ebuf.cursor_line = text_buffer::clamp_line(ln, ebuf.lines.len);
        if st.find_cur_idx < st.find_match_c0.len {
            ebuf.cursor_col = text_buffer::clamp_col(st.find_match_c0[st.find_cur_idx], text_buffer::line_text(ebuf, ebuf.cursor_line).len);
        }
        st.editor_scroll_line = text_buffer::clamp_scroll_top(ln - 5, ebuf.lines.len, 24);
    }
}

fn editor_replace_one(st: AppState&) {
    if !focused_editable(st) { return; }
    record_history_entry(st.find_history, st.find_hist_idx, st.find_query[..]);
    record_history_entry(st.replace_history, st.replace_hist_idx, st.find_replace[..]);
    if st.find_cur_idx < 0 || st.find_cur_idx >= st.find_matches.len { return; }
    let ebuf .= active_editor_buf_mut(st);
    let ln = st.find_matches[st.find_cur_idx];
    let c0 = if st.find_cur_idx < st.find_match_c0.len { st.find_match_c0[st.find_cur_idx] } else { 0 };
    let c1 = if st.find_cur_idx < st.find_match_c1.len { st.find_match_c1[st.find_cur_idx] } else { 0 };
    if text_buffer::replace_span_on_line_ex(ebuf, ln, c0, c1, st.find_query[..], st.find_replace[..],
        st.find_match_case, st.find_whole_word, st.find_regex, st.find_preserve_case) >= 0 {
        mark_active_editor_dirty(st);
        refresh_editor_find(st);
    }
}

fn editor_replace_all(st: AppState&, now_ms: i64) {
    if !focused_editable(st) { return; }
    record_history_entry(st.find_history, st.find_hist_idx, st.find_query[..]);
    record_history_entry(st.replace_history, st.replace_hist_idx, st.find_replace[..]);
    let ebuf .= active_editor_buf_mut(st);
    let cnt = text_buffer::replace_all_in_buffer_ex(
        ebuf, st.find_query[..], st.find_replace[..],
        st.find_match_case, st.find_whole_word, st.find_regex, st.find_in_sel, st.find_preserve_case,
    );
    if cnt > 0 {
        mark_active_editor_dirty(st);
        refresh_editor_find(st);
        var msg: u8[>..] = [];
        msg.append(if st.zh { "已替换 " } else { "Replaced " });
        format(msg, cnt);
        msg.append(if st.zh { " 处匹配" } else { " match(es)" });
        show_toast(st, msg[..], now_ms);
    }
}

fn dispatch_ide_search_now(st: AppState&) {
    st.result_scope = current_search_scope(st);
    st.search_page = 0;
    st.search_status = k_tools::SEARCH_OK;
    if st.ide_nav == kense_workspace::IDE_NAV_SEARCH { reset_list(st); }
    st.search_hits.clear();
    if (!st.search_only_open_ed && (!st.folder_open || st.folder_path.len == 0)) || st.search_query.len == 0 { return; }
    // Record query into search history (dedup top entry, cap 24)
    if st.search_history.len == 0 || st.search_history[st.search_history.len - 1][..] != st.search_query[..] {
        var hq: u8[..128] = "";
        hq.append(st.search_query[..]);
        st.search_history.push(hq);
        if st.search_history.len > 24 {
            for i in 1..st.search_history.len { st.search_history[i - 1] = st.search_history[i]; }
            st.search_history.resize(24);
        }
    }
    st.search_hist_idx = -1;
    if st.search_only_open_ed {
        st.search_status = search_open_buffers(st);
        return;
    }
    if st.workers.started && !st.headless_mode {
        st.ws_search_seq += 1;
        let sent = async_worker::send_ws_search(
            st.workers, st.ws_search_seq, st.folder_path[..], st.search_query[..],
            st.search_match_case, st.search_whole_word, st.search_regex,
            st.search_include[..], st.search_exclude[..], st.search_use_excludes,
            workspace_request_root_id(st), st.workspace_root_epoch,
        );
        st.search_status = if sent { k_tools::SEARCH_RUNNING } else { k_tools::SEARCH_FAILED };
        return;
    }
    st.search_status = k_tools::search_workspace_status(
        st.folder_path[..], st.search_query[..],
        st.search_match_case, st.search_whole_word, st.search_regex,
        st.search_include[..], st.search_exclude[..],
        st.search_hits, st.search_use_excludes,
    );
}

fn run_ide_search(st: AppState&) {
    discard_review(st);
    st.search_page = 0;
    st.search_status = k_tools::SEARCH_OK;
    st.search_generation = document_store::next_identity(st.search_generation);
    st.ws_search_seq += 1;
    if st.ide_nav == kense_workspace::IDE_NAV_SEARCH { reset_list(st); }
    st.search_hits.clear();
    if (!st.search_only_open_ed && (!st.folder_open || st.folder_path.len == 0)) || st.search_query.len == 0 {
        st.search_pending = false;
        return;
    }
    if st.workers.started && !st.headless_mode {
        st.search_pending = true;
        st.search_status = k_tools::SEARCH_RUNNING;
        st.search_due_ms = (time::monotonic_ns() / 1000000) + 120;
        return;
    }
    dispatch_ide_search_now(st);
}

fn open_new_terminal(st: AppState&, now_ms: i64) -> bool {
    var cwd_buf: u8[..256] = "";
    if st.active_term_idx >= 0 && st.active_term_idx < st.term_sessions.len &&
       st.term_sessions[st.active_term_idx].cwd.len > 0 && os::is_dir(st.term_sessions[st.active_term_idx].cwd[..]) {
        cwd_buf.append(st.term_sessions[st.active_term_idx].cwd[..]);
    } else if st.folder_open && st.folder_path.len > 0 {
        cwd_buf.append(st.folder_path[..]);
    } else {
        cwd_buf.append(".");
    }
    return open_terminal_in_directory(st, cwd_buf[..], now_ms);
}

fn open_terminal_in_directory(st: AppState&, cwd: const u8[:], now_ms: i64) -> bool {
    return launch_terminal(st, cwd, "", now_ms);
}

fn launch_terminal(st: AppState&, cwd: const u8[:], command: const u8[:], now_ms: i64) -> bool {
    if command.len > 0 && !allow_task_launch(st, cwd, command, now_ms) { return false; }
    if st.term_sessions.len >= 6 {
        show_toast(st, if st.zh { "已打开 6 个终端，请先关闭一个再试" } else { "Six terminals open. Close one and retry." }, now_ms);
        return false;
    }
    if cwd.len == 0 || cwd.len > 256 || !os::is_dir(cwd) {
        show_toast(st, if st.zh { "终端工作目录不可用或路径过长" } else { "Terminal working directory unavailable or path too long." }, now_ms);
        return false;
    }
    let selected = if command.len == 0 { profile_catalog::shell_index(st.catalog, st.terminal_profile[..]) } else { -1 };
    if command.len == 0 && st.terminal_profile.len > 0 &&
       (selected < 0 || !os::file_exists(st.catalog.shells[selected].path[..])) {
        show_toast(st, if st.zh { "终端配置或程序不存在" } else { "Terminal profile or executable not found" }, now_ms);
        return false;
    }
    var ts = terminal_pty::TermSession { .. };
    let id = st.next_term_id;
    let ok = if st.headless_mode {
        ts.id = id;
        ts.title.clear();
        ts.title.append("zsh");
        ts.alive = false;
        terminal_pty::feed_bytes(ts, "$ k --version\r\nk v0.9.3\r\n$ ");
        true
    } else if selected >= 0 {
        terminal_pty::spawn_shell(ts, id, st.catalog.shells[selected].path[..], cwd, 96, 16, "", st.terminal_profile[..], st.catalog.exports[0..st.catalog.export_count])
    } else {
        terminal_pty::spawn_shell(ts, id, st.terminal_shell[..], cwd, 96, 16, command)
    };
    if !ok {
        show_toast(st, if st.zh { "无法启动终端，请检查 shell 和工作目录" } else { "Terminal launch failed. Check the shell and working directory." }, now_ms);
        return false;
    }
    if selected >= 0 { ts.title = st.terminal_profile; }
    if ts.is_task {
        let shell = ts.title;
        ts.title.clear();
        ts.title.append(if st.zh { "任务 " } else { "Task " });
        let room = 48 - ts.title.len;
        let n = if shell.len > room { room } else { shell.len };
        ts.title.append(shell[0..n]);
    }
    st.next_term_id += 1;
    st.term_sessions.push(ts);
    st.active_term_idx = st.term_sessions.len - 1;
    st.term_focus_pane = 0;
    st.ide_bottom_panel = true;
    st.ide_bottom_tab = BOTTOM_TAB_TERMINAL;
    st.active_input = INPUT_TERMINAL;
    return true;
}

fn close_task_terminals(st: AppState&) {
    var i = st.term_sessions.len;
    while i > 0 {
        i -= 1;
        if st.term_sessions[i].is_task { close_terminal_at(st, i); }
    }
}

fn close_terminal_at(st: AppState&, idx: i64) {
    if idx < 0 || idx >= st.term_sessions.len { return; }
    terminal_pty::close_session(st.term_sessions[idx]);
    for i in (idx + 1)..st.term_sessions.len { st.term_sessions[i - 1] = st.term_sessions[i]; }
    st.term_sessions.resize(st.term_sessions.len - 1);
    if st.term_sessions.len == 0 {
        st.active_term_idx = -1;
        st.term_split = false;
        st.term_split_idx = -1;
    } else {
        if st.active_term_idx > idx { st.active_term_idx -= 1; }
        if st.term_split_idx > idx { st.term_split_idx -= 1; }
        if st.active_term_idx >= st.term_sessions.len {
            st.active_term_idx = st.term_sessions.len - 1;
        }
        if st.term_split {
            if st.term_sessions.len < 2 {
                st.term_split = false;
                st.term_split_idx = -1;
            } else if st.term_split_idx >= st.term_sessions.len || st.term_split_idx == st.active_term_idx {
                st.term_split_idx = if st.active_term_idx == 0 { 1 } else { 0 };
            }
        }
    }
}

fn refresh_term_find(st: AppState&) {
    st.term_find_rows.clear();
    st.term_find_spans.clear();
    st.term_find_idx = -1;
    st.term_find_session = -1;
    let ti = focused_term_idx(st);
    if ti < 0 || ti >= st.term_sessions.len { return; }
    st.term_find_session = st.term_sessions[ti].id;
    st.term_find_version = st.term_sessions[ti].content_version;
    let n = terminal_pty::find_terminal_spans(st.term_sessions[ti], st.term_find_query[..],
        st.term_find_match_case, st.term_find_whole_word, st.term_find_regex, st.term_find_rows, st.term_find_spans);
    if n > 0 {
        st.term_find_idx = n - 1;
        let total = terminal_pty::line_count(st.term_sessions[ti]);
        let r = st.term_find_rows[st.term_find_idx];
        st.term_sessions[ti].scroll_offset = if total > r + 4 { total - r - 4 } else { 0 };
    }
}

fn sync_term_find(st: AppState&) {
    if !st.term_find_open { return; }
    let ti = focused_term_idx(st);
    if ti < 0 || ti >= st.term_sessions.len || st.term_sessions[ti].id != st.term_find_session ||
       st.term_sessions[ti].content_version != st.term_find_version { refresh_term_find(st); }
}

// A full 2,000-line history plus the 120-row screen can exceed the editor's
// 100,000-match navigation bound when each cell is a match.
fn next_term_match(current: i64, delta: i64, count: i64) -> i64
    requires bounds: count >= 1 && count <= 678400 && current >= 0 && current < count
    ensures bounded: result >= 0 && result < count
    ensures wrap_first: !(delta < 0 && current == 0) || result == count - 1
    ensures wrap_last: !(delta > 0 && current == count - 1) || result == 0
{
    if delta < 0 { return if current == 0 { count - 1 } else { current - 1 }; }
    if delta > 0 { return if current == count - 1 { 0 } else { current + 1 }; }
    return current;
}

fn step_term_find(st: AppState&, delta: i64) {
    sync_term_find(st);
    let ti = focused_term_idx(st);
    if st.term_find_idx < 0 || st.term_find_idx >= st.term_find_rows.len ||
       st.term_find_rows.len > 678400 || ti < 0 || ti >= st.term_sessions.len { return; }
    st.term_find_idx = next_term_match(st.term_find_idx, delta, st.term_find_rows.len);
    if st.term_find_idx >= 0 && st.term_find_idx < st.term_find_rows.len {
        let total = terminal_pty::line_count(st.term_sessions[ti]);
        let r = st.term_find_rows[st.term_find_idx];
        st.term_sessions[ti].scroll_offset = if total > r + 4 { total - r - 4 } else { 0 };
    }
}

fn poll_terminals(st: AppState&) -> bool {
    var any = false;
    for i in st.term_sessions.len {
        if terminal_pty::poll_read(st.term_sessions[i]) {
            any = true;
        }
    }
    return any;
}

fn run_debug_config(st: AppState&, now_ms: i64) {
    let kind = if st.debug_config_idx == 1 {
        k_tools::KTOOL_VERIFY
    } else if st.debug_config_idx == 2 {
        k_tools::KTOOL_RUN
    } else {
        k_tools::KTOOL_CHECK
    };
    let lbl = if st.debug_config_idx == 1 { "k verify" } else if st.debug_config_idx == 2 { "k --jit" } else { "k check" };
    trigger_k_tool(st, kind, now_ms);
    st.ide_bottom_tab = BOTTOM_TAB_OUTPUT;
    var rh = ide_state::RunHistoryItem { exit_code: 0, ok: true, .. };
    rh.label.append(lbl);
    if st.run_history.len >= 12 {
        for i in 1..st.run_history.len { st.run_history[i - 1] = st.run_history[i]; }
        st.run_history.resize(st.run_history.len - 1);
    }
    st.run_history.push(rh);
}

fn run_debug_console_cmd(st: AppState&, now_ms: i64) {
    let cmd = trim(st.debug_console_input[..]);
    if cmd.len == 0 { return; }
    if st.debug_console_log.len + cmd.len + 6 < 2048 {
        st.debug_console_log.append("> ");
        st.debug_console_log.append(cmd);
        st.debug_console_log.push('\n');
    }
    if cmd == "clear" {
        st.debug_console_log.clear();
    } else if debug_state::is_session_active(st.dap_state) && st.workers.started && !st.headless_mode {
        st.dap_seq += 1;
        var req = async_worker::DapReq {
            kind: async_worker::DREQ_EVAL, seq: st.dap_seq,
            frame_id: st.dap_active_frame, eval_tag: 0, ..
        };
        cpy256(req.expr, cmd);
        let _ = async_worker::send_dap_req(st.workers, req);
    } else if cmd == "check" || cmd == "k check" {
        trigger_k_tool(st, k_tools::KTOOL_CHECK, now_ms);
    } else if cmd == "verify" || cmd == "k verify" {
        trigger_k_tool(st, k_tools::KTOOL_VERIFY, now_ms);
    } else if cmd == "run" || cmd == "k run" {
        trigger_k_tool(st, k_tools::KTOOL_RUN, now_ms);
    } else {
        let info = if st.zh { "可用命令: check | verify | run | clear\n" } else { "Commands: check | verify | run | clear\n" };
        if st.debug_console_log.len + info.len < 2048 {
            st.debug_console_log.append(info);
        }
    }
    st.debug_console_input.clear();
}

fn toggle_split_editor(st: AppState&) {
    if st.split_editor {
        stash_split_editor_buffer(st);
        st.split_file_idx = -1;
        st.grid_file_idx3 = -1;
        st.grid_file_idx4 = -1;
        st.grid_group_count = 1;
        st.grid_layout = editor_grid::SPLIT_NONE;
    } else {
        st.split_file_idx = if st.open_files.len >= 2 && st.active_file_idx == 0 { 1 } else if st.open_files.len > 0 { 0 } else { -1 };
        load_buf_for_file_idx(st, st.split_file_idx, st.split_buf);
        st.grid_group_count = 2;
        st.grid_layout = editor_grid::SPLIT_HORIZ;
    }
    st.split_editor = !st.split_editor;
    st.active_editor_pane = 0;
    st.grid_active_group = 0;
    st.split_scroll_line = 0;
}

fn cycle_split_editor_file(st: AppState&) {
    if !st.split_editor || st.open_files.len == 0 { return; }
    stash_split_editor_buffer(st);
    st.split_file_idx = (st.split_file_idx + 1) % st.open_files.len;
    st.split_scroll_line = 0;
    load_buf_for_file_idx(st, st.split_file_idx, st.split_buf);
}

fn refresh_explorer(st: AppState&) {
    // Do not change the meaning of an on-screen task row between press and release.
    if !st.quick_open_visible { tasks_runner::discover_tasks(st.folder_path[..], st.workspace_tasks); }
    var complete = true;
    if !local_fs::load_tree_snapshot(st.folder_path[..], st.tree_entries, st.tree_signature, complete) {
        show_toast(st, if st.zh { "无法读取目录，已保留上次列表" } else { "Cannot read directory. Previous listing kept." }, time::monotonic_ns() / 1000000);
        return;
    }
    if !complete {
        show_toast(st, if st.zh { "部分目录无法读取，已折叠" } else { "Some folders could not be read and were collapsed." }, time::monotonic_ns() / 1000000);
    }
    st.picker_index_ready = false;
    if st.ide_nav == kense_workspace::IDE_NAV_EXPLORER { reset_list(st); }
    st.explorer_row_ids.clear();
    st.explorer_rename_idx = -1;
    st.explorer_delete_idx = -1;
}

// Allow one outstanding file lookup. If the query changes in flight, the view
// drops those results and submits the newest text on the following frame.
fn request_picker_files(st: AppState&, query: const u8[:]) {
    if !st.folder_open || query.len == 0 || query.len > 128 || st.picker_query[..] == query ||
       st.picker_status == k_tools::SEARCH_RUNNING { return; }
    st.picker_query.clear();
    st.picker_query.append(query);
    st.picker_hits.clear();
    st.picker_seq = document_store::next_identity(st.picker_seq);
    if st.workers.started && !st.headless_mode {
        st.picker_status = if async_worker::send_picker_request(st.workers, st.picker_seq, st.folder_path[..], query, workspace_request_root_id(st), st.workspace_root_epoch) {
            k_tools::SEARCH_RUNNING
        } else { k_tools::SEARCH_FAILED };
    } else {
        st.picker_status = async_worker::find_picker_files(st.folder_path[..], query, st.picker_hits);
    }
}

// Breadcrumbs and filtering formerly relied on a depth-two startup
// scan. Defer that bounded work until requested. It never limits manual expansion.
fn prepare_picker_files(st: AppState&) {
    if st.picker_index_ready || !st.folder_open { return; }
    st.picker_index_ready = true;
    var i: i64 = 0;
    var budget: i64 = 4096;
    var dirs: i64 = 0;
    while i < st.tree_entries.len && budget > 0 && dirs < 256 {
        let depth = st.tree_entries[i].depth;
        if st.tree_entries[i].is_dir && depth < 2 && !st.tree_entries[i].expanded &&
           (i + 1 >= st.tree_entries.len || st.tree_entries[i + 1].depth <= depth) {
            let before = st.tree_entries.len;
            let _ = local_fs::expand_dir_children(st.tree_entries, i, budget);
            st.tree_entries[i].expanded = false;
            budget -= st.tree_entries.len - before;
            dirs += 1;
        }
        i += 1;
    }
    if st.ide_nav == kense_workspace::IDE_NAV_EXPLORER { reset_list(st); }
    st.explorer_row_ids.clear();
    st.explorer_rename_idx = -1;
    st.explorer_delete_idx = -1;
}

fn collapse_all_folders(st: AppState&) {
    st.explorer_scroll_top = 0;
    for i in st.tree_entries.len {
        if st.tree_entries[i].is_dir {
            st.tree_entries[i].expanded = false;
        }
    }
}

fn begin_root_create(st: AppState&, mode: i32, now_ms: i64) {
    st.explorer_new_mode = 0;
    st.explorer_new_name.clear();
    st.explorer_new_parent.clear();
    if !st.folder_open || (mode != 1 && mode != 2) { return; }
    st.explorer_new_parent.append(st.folder_path[..]);
    arm_explorer_create(st, mode, now_ms);
}

fn arm_explorer_create(st: AppState&, mode: i32, now_ms: i64) {
    let parent = st.explorer_new_parent[..];
    st.explorer_parent_id = local_fs::entry_identity(parent, parent == st.folder_path[..]);
    if st.explorer_parent_id.data.len == 0 {
        show_toast(st, if st.zh { "无法确认新建位置，请刷新目录" } else { "Cannot identify parent. Refresh Explorer." }, now_ms);
        return;
    }
    st.explorer_new_mode = mode;
    st.active_input = INPUT_EXPLORER_NEW;
}

fn begin_explorer_create(st: AppState&, idx: i64, mode: i32, now_ms: i64) {
    st.explorer_new_mode = 0;
    st.explorer_new_name.clear();
    st.explorer_new_parent.clear();
    if !st.folder_open || idx < 0 || idx >= st.tree_entries.len || (mode != 1 && mode != 2) { return; }
    let e = st.tree_entries[idx];
    if !local_fs::selected_parent(st.folder_path[..], e.full_path[..], e.is_dir, st.explorer_new_parent) {
        show_toast(st, if st.zh { "所选路径太长或已失效" } else { "Selected path is too long or no longer valid." }, now_ms);
        return;
    }
    arm_explorer_create(st, mode, now_ms);
}

fn create_explorer_item(st: AppState&, now_ms: i64) {
    if !st.folder_open || st.explorer_new_name.len == 0 || st.explorer_new_mode == 0 {
        st.explorer_new_mode = 0;
        st.explorer_new_parent.clear();
        return;
    }
    // Only the toolbar creates at the root. A vanished or replaced selection
    // must fail instead of silently switching to a different parent.
    let base_dir = st.explorer_new_parent[..];
    var created = false;
    if local_fs::child_parent_valid(st.folder_path[..], base_dir) &&
       local_fs::entry_matches(st.explorer_parent_id, base_dir, true, base_dir == st.folder_path[..]) {
        if st.explorer_new_mode == 1 {
            var full: u8[>..] = [];
            created = local_fs::create_workspace_file(base_dir, st.explorer_new_name[..], full);
            if created {
                refresh_explorer(st);
                open_file_by_full_path(st, full[..], file_basename(full[..]));
                refresh_git_status(st);
                show_toast(st, if st.zh { "已创建文件" } else { "File created" }, now_ms);
            }
        } else if st.explorer_new_mode == 2 {
            created = local_fs::create_workspace_dir(base_dir, st.explorer_new_name[..]);
            if created {
                refresh_explorer(st);
                show_toast(st, if st.zh { "已创建文件夹" } else { "Folder created" }, now_ms);
            }
        }
    }
    if !created {
        show_toast(st, if st.zh { "无法创建，请检查目标是否已存在或路径是否有效" } else { "Cannot create item. Check the name and selected folder." }, now_ms);
    }
    st.explorer_new_mode = 0;
    st.explorer_new_name.clear();
    st.explorer_new_parent.clear();
}

fn save_editor_view_state(st: AppState&, path: const u8[:], buf: const text_buffer::TextBuffer&, scroll_line: i64) {
    if path.len == 0 || path.len > 256 { return; }
    var vs = ide_state::EditorViewState {
        cursor_line: buf.cursor_line,
        cursor_col: buf.cursor_col,
        scroll_line: scroll_line,
        fold_count: ide_state::clamp_fold_count(buf.folded_starts.len),
        ..
    };
    vs.path.append(path);
    for i in vs.fold_count { vs.folded_starts[i] = buf.folded_starts[i]; }
    for i in st.editor_view_states.len {
        if st.editor_view_states[i].path[..] == path {
            st.editor_view_states[i] = vs;
            return;
        }
    }
    if st.editor_view_states.len >= 64 {
        for i in 1..st.editor_view_states.len { st.editor_view_states[i - 1] = st.editor_view_states[i]; }
        st.editor_view_states.resize(63);
    }
    st.editor_view_states.push(vs);
}

fn restore_editor_view_state(st: AppState&, path: const u8[:], buf: text_buffer::TextBuffer&) -> bool {
    if path.len == 0 { return false; }
    for i in st.editor_view_states.len {
        if st.editor_view_states[i].path[..] == path {
            let vs = st.editor_view_states[i];
            buf.cursor_line = text_buffer::clamp_line(vs.cursor_line, buf.lines.len);
            buf.cursor_col = text_buffer::clamp_col(vs.cursor_col, text_buffer::line_text(buf, buf.cursor_line).len);
            st.editor_scroll_line = text_buffer::clamp_scroll_top(vs.scroll_line, buf.lines.len, 24);
            let fc = ide_state::clamp_fold_count(vs.fold_count);
            text_buffer::restore_folds(buf, vs.folded_starts[0..fc]);
            return true;
        }
    }
    return false;
}

fn fold_at_cursor(st: AppState&, collapse: bool) -> bool {
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len { return false; }
    let ebuf .= active_editor_buf_mut(st);
    let start = text_buffer::find_enclosing_fold(ebuf, ebuf.cursor_line);
    if start < 0 { return false; }
    let collapsed = text_buffer::is_fold_collapsed(ebuf, start);
    if (collapse && !collapsed) || (!collapse && collapsed) {
        text_buffer::toggle_fold_at(ebuf, start);
        if collapse { ebuf.cursor_line = start; ebuf.cursor_col = 0; }
        return true;
    }
    return false;
}

fn jump_fold_boundary(st: AppState&, dir: i64) -> bool {
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len { return false; }
    let ebuf .= active_editor_buf_mut(st);
    let target = text_buffer::next_fold_line(ebuf, ebuf.cursor_line, dir);
    if target < 0 { return false; }
    ebuf.cursor_line = target;
    ebuf.cursor_col = 0;
    st.editor_scroll_line = text_buffer::clamp_scroll_top(target - 5, ebuf.lines.len, 24);
    return true;
}

// Workspace folder, editable file buffer, save, K tools & global search
fn load_active_file_into_editor(st: AppState&) {
    st.snippet_stops.clear();
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len {
        st.editor_buf.lines.clear();
        st.editor_gutter_marks.clear();
        st.outline_symbols.clear();
        st.timeline_commits.clear();
        return;
    }
    let idx = st.active_file_idx;
    for pane in 1..4 {
        if pane_file(st, pane as! i32) != idx { continue; }
        // Saving a visible document removes its snapshot. When a secondary pane
        // becomes the primary tab, retain its clean undo/redo history as well.
        let other .= pane_buffer(st, pane as! i32);
        if other.dirty || ((other.undo_len > 0 || other.redo_len > 0) &&
           document_store::find_document(st.snapshots[..], st.open_files[idx].document_id) < 0) {
            stash_pane(st, pane as! i32);
            break;
        }
    }
    read_document(st, idx, st.editor_buf);
    st.active_file_binary = st.open_files[idx].binary || st.open_files[idx].read_only;
    st.active_file_is_image = ide_state::is_image_ext(st.open_files[idx].name[..]);
    st.active_file_size = st.open_files[idx].disk_size;
    st.active_editor_pane = 0;
    st.grid_active_group = 0;
    sync_split_if_same_file(st);
    if !restore_editor_view_state(st, st.open_files[idx].full_path[..], st.editor_buf) {
        st.editor_scroll_line = text_buffer::clamp_scroll_top(st.editor_buf.cursor_line - 6, st.editor_buf.lines.len, 24);
    }
    st.diff_mode = false;
    st.lex_states_dirty = true;
    st.comp_open = false;
    st.ref_peek_open = false;
    st.crumb_picker_open = false;
    st.lsp_hover_open = false;
    st.hover_request.seq = 0;
    st.lsp_sig_open = false;
    st.lsp_code_actions_open = false;
    st.lsp_inlay_hints.clear();
    refresh_active_outline_and_timeline(st);
    refresh_editor_gutter(st);
    send_lsp_did_open_active(st);
    sync_active_doc_to_exthost(st, "open");
    if st.find_open && st.find_query.len > 0 { refresh_editor_find(st); }
}

// Resolve a Git 3-way merge conflict block (`<<<<<<<` ... `=======` ... `>>>>>>>`) at `start_line`.
// mode: 0 = Accept Current (HEAD), 1 = Accept Incoming, 2 = Accept Both.
fn resolve_merge_conflict_at(st: AppState&, start_line: i64, mode: i32, now_ms: i64) -> bool {
    // Both merge toolbars enumerate the primary editor, even with another pane focused.
    let idx = st.active_file_idx;
    if idx >= 0 && idx < st.open_files.len && (st.open_files[idx].read_only || st.open_files[idx].binary) { return false; }
    let keep_current = document_store::include_merge_side(mode, false);
    let keep_incoming = document_store::include_merge_side(mode, true);
    if !keep_current && !keep_incoming { return false; }
    let ebuf .= st.editor_buf;
    if !text_buffer::can_save(ebuf) || start_line < 0 || start_line >= ebuf.lines.len { return false; }
    let arena = text_buffer::ovf_arena_ref(ebuf.arena_slot);
    let first = text_buffer::line_full_slice(arena, ebuf.lines[start_line]);
    var width: i64 = 0;
    while width < first.len && first[width] == '<' { width += 1; }
    if width < 7 || (width < first.len && first[width] != ' ' && first[width] != '\t') { return false; }
    var base_ln: i64 = -1;
    var sep_ln: i64 = -1;
    var end_ln: i64 = -1;
    var i = start_line + 1;
    while i < ebuf.lines.len {
        let s = text_buffer::line_full_slice(arena, ebuf.lines[i]);
        if s.len >= width && (s.len == width || s[width] == ' ' || s[width] == '\t') {
            var n: i64 = 1;
            while n < width && s[n] == s[0] { n += 1; }
            if n == width {
                if s[0] == '<' { return false; }
                if s[0] == '|' {
                    if base_ln >= 0 || sep_ln >= 0 { return false; }
                    base_ln = i;
                } else if s[0] == '=' && s.len == width {
                    if sep_ln >= 0 { return false; }
                    sep_ln = i;
                } else if s[0] == '>' {
                    end_ln = i;
                    break;
                }
            }
        }
        i += 1;
    }
    if sep_ln < 0 || end_ln < 0 { return false; }

    // Join only the chosen side(s). A diff3 ancestor belongs to neither side.
    let current_end = if base_ln >= 0 { base_ln } else { sep_ln };
    var rebuilt: u8[>..] = [];
    var kept = false;
    for li in (start_line + 1)..end_ln {
        if (keep_current && li < current_end) || (keep_incoming && li > sep_ln) {
            if kept { rebuilt.push('\n'); }
            rebuilt.append(text_buffer::line_full_slice(arena, ebuf.lines[li]));
            kept = true;
        }
    }
    // A range splice always inserts at least one line. For a deletion retain a
    // neighbouring line in the splice instead of leaving a spurious empty line.
    var sl = start_line;
    if !kept && end_ln + 1 < ebuf.lines.len {
        end_ln += 1;
        rebuilt.append(text_buffer::line_full_slice(arena, ebuf.lines[end_ln]));
    } else if !kept && sl > 0 {
        sl -= 1;
        rebuilt.append(text_buffer::line_full_slice(arena, ebuf.lines[sl]));
    }
    text_buffer::replace_line_range_with_undo(ebuf, sl, end_ln, rebuilt[..], start_line, 0);
    text_buffer::clear_selection(ebuf);
    text_buffer::clear_extra_cursors(ebuf);
    st.active_editor_pane = 0;
    st.grid_active_group = 0;
    mark_active_editor_dirty(st);
    show_toast(st, if st.zh { "已解决合并冲突" } else { "Merge conflict resolved" }, now_ms);
    return true;
}

fn snippet_current(st: const AppState&) -> bool {
    let idx = focused_file(st);
    return st.snippet_index >= 0 && st.snippet_index < st.snippet_stops.len &&
        idx >= 0 && idx < st.open_files.len && st.active_editor_pane == st.snippet_pane &&
        st.open_files[idx].document_id == st.snippet_doc && st.open_files[idx].revision == st.snippet_revision;
}

fn select_snippet_stop(st: AppState&) -> bool {
    if !snippet_current(st) { st.snippet_stops.clear(); return false; }
    let stop = st.snippet_stops[st.snippet_index];
    let buf .= active_editor_buf_mut(st);
    if stop.line < 0 || stop.line >= buf.lines.len { st.snippet_stops.clear(); return false; }
    let line = text_buffer::line_text(buf, stop.line);
    if stop.start < 0 || stop.start > stop.end || stop.end > line.len { st.snippet_stops.clear(); return false; }
    buf.cursor_line = stop.line;
    buf.cursor_col = stop.end;
    buf.sel_anchor_line = stop.line;
    buf.sel_anchor_col = stop.start;
    buf.has_sel = stop.end > stop.start;
    st.snippet_line.clear();
    if stop.number == 0 { st.snippet_stops.clear(); }
    else { st.snippet_line.append(line); }
    ensure_cursor_visible(st);
    return true;
}

// Only a replacement inside the current field can move later columns.
// Cancel on a structural change instead of jumping to a stale byte offset.
fn track_snippet_edit(st: AppState&) -> bool {
    if !snippet_current(st) { return false; }
    let stop = st.snippet_stops[st.snippet_index];
    let buf .= active_editor_buf_mut(st);
    if buf.lines.len != st.snippet_lines || buf.cursor_line != stop.line { return false; }
    let row = text_buffer::line_text(buf, stop.line);
    let delta = row.len - st.snippet_line.len;
    let end = stop.end + delta;
    if end < stop.start || end > row.len || buf.cursor_col < stop.start || buf.cursor_col > end ||
       row[..stop.start] != st.snippet_line[..stop.start] || row[end..] != st.snippet_line[stop.end..] { return false; }
    for i in st.snippet_stops.len {
        let other = st.snippet_stops[i];
        if other.line != stop.line { continue; }
        if i == st.snippet_index { st.snippet_stops[i].end = end; }
        else if other.start >= stop.end {
            st.snippet_stops[i].start += delta;
            st.snippet_stops[i].end += delta;
        }
    }
    st.snippet_line.clear();
    st.snippet_line.append(row);
    return true;
}

fn move_snippet_stop(st: AppState&, backwards: bool) -> bool {
    if !snippet_current(st) { st.snippet_stops.clear(); return false; }
    let stop = st.snippet_stops[st.snippet_index];
    let buf .= active_editor_buf_mut(st);
    if buf.cursor_line != stop.line || buf.cursor_col < stop.start || buf.cursor_col > stop.end ||
       (buf.has_sel && (buf.sel_anchor_line != stop.line || buf.sel_anchor_col < stop.start || buf.sel_anchor_col > stop.end)) {
        st.snippet_stops.clear();
        return false;
    }
    st.snippet_index = snippet::step(st.snippet_index, backwards, st.snippet_stops.len);
    return select_snippet_stop(st);
}

// Expand a matching extension snippet (from `ext_declarative`) immediately before cursor on Tab.
fn try_expand_snippet_at_cursor(st: AppState&) -> bool {
    let scnt = ext_declarative::snippet_count();
    if scnt <= 0 || !focused_editable(st) { return false; }
    let ebuf .= active_editor_buf_mut(st);
    if ebuf.has_sel || ebuf.cursor_line < 0 || ebuf.cursor_line >= ebuf.lines.len { return false; }
    let line = text_buffer::line_text(ebuf, ebuf.cursor_line);
    let col = ebuf.cursor_col;
    if col <= 0 || col > line.len { return false; }
    var ws = col;
    while ws > 0 {
        let c = line[ws - 1];
        if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-' {
            ws -= 1;
        } else { break; }
    }
    if ws >= col { return false; }
    var word: u8[..48] = "";
    if col - ws > 48 { return false; }
    let wlen = col - ws;
    word.append(line[ws..(ws + wlen)]);
    for si in scnt {
        let sn = ext_declarative::snippet_at(si);
        if sn.prefix[..] == word[..] && sn.body.len > 0 {
            if sn.lang_id != 0 && sn.lang_id != effective_lang_id(st, focused_file(st)) { continue; }
            var expanded: u8[>..] = [];
            var stops: snippet::Stop[>..] = [];
            if !snippet::expand(sn.body[..], expanded, stops) { continue; }
            let origin = ebuf.cursor_line;
            if !insert_editor_suggestion(ebuf, ws, expanded[..]) { return false; }
            st.snippet_stops.clear();
            mark_active_editor_dirty(st);
            for i in stops.len {
                var stop = stops[i];
                if stop.line == 0 { stop.start += ws; stop.end += ws; }
                stop.line += origin;
                st.snippet_stops.push(stop);
            }
            let idx = focused_file(st);
            st.snippet_doc = st.open_files[idx].document_id;
            st.snippet_revision = st.open_files[idx].revision;
            st.snippet_pane = st.active_editor_pane;
            st.snippet_lines = ebuf.lines.len;
            st.snippet_index = 0;
            let _ = select_snippet_stop(st);
            return true;
        }
    }
    return false;
}

fn document_content(st: AppState&, idx: i64, out: u8[>..]&) -> bool {
    if idx < 0 || idx >= st.open_files.len || st.open_files[idx].read_only { return false; }
    out.clear();
    let selected = document_pane(st, idx);
    if selected >= 0 {
        let b .= pane_buffer(st, selected);
        if !text_buffer::can_save(b) || b.lines.len == 0 { return false; }
        text_buffer::serialize_text(b, out);
        return true;
    }
    let slot = document_store::find_document(st.snapshots[..], st.open_files[idx].document_id);
    if slot < 0 { return false; }
    let snap = st.snapshots[slot];
    out.append(st.snapshot_bytes[snap.offset..snap.offset + snap.size]);
    return true;
}

// Match the actual profile or project file. A similarly named source
// file must not clear pending preferences. realpath also handles a trailing
// slash on the workspace root and settings opened via an absolute path.
fn settings_path(file: const u8[:], base: const u8[:], suffix: const u8[:]) -> bool {
    if base.len == 0 || !ends_with(file, suffix) { return false; }
    let expected = str(base, suffix);
    if file == expected { return true; }
    var left: u8[>..] = [];
    var right: u8[>..] = [];
    return realpath(file, left) && realpath(expected, right) && left[..] == right[..];
}

fn validate_preference_edit(st: AppState&, raw: const u8[:], desktop: bool) -> bool {
    var clean: u8[>..] = [];
    var schema = json_schema::SchemaResult { .. };
    var valid = false;
    if desktop {
        if raw.len <= kense_storage::MAX_DESKTOP_BYTES {
            valid = json_schema::validate_settings_json(raw, schema, true);
        }
    } else if kense_storage::settings_json(raw, clean) {
        valid = json_schema::validate_settings_json(clean[..], schema);
    }
    if !valid {
        st.settings_schema_errors = if schema.errors > 0 { schema.errors } else { 1 };
        show_toast(st, if st.zh { "设置 JSON 无效，已保留原配置" } else { "Invalid settings JSON. Existing configuration kept." }, time::monotonic_ns() / 1000000);
        return false;
    }
    st.settings_schema_errors = 0;
    return true;
}

fn reload_saved_settings(st: AppState&, fpath: const u8[:], saved: bool) {
    let desktop = settings_path(fpath, st.data_dir[..], "/desktop.json");
    let project = st.folder_open && settings_path(fpath, st.folder_path[..], "/.kstudio/settings.json");
    if !saved && (desktop || project) {
        var raw: u8[>..] = [];
        if !os::read_file(fpath, raw) || !validate_preference_edit(st, raw[..], desktop) { return; }
    }
    if desktop {
        if !saved && st.prefs_dirty { refresh_file_associations(st); return; }
        var rp = kense_storage::DesktopPrefs { .. };
        if kense_storage::load_prefs_with_icon_id(st.data_dir[..], rp, st.oversized_user_icon_id) {
            load_appearance(st, rp);
            if !st.language_override {
                st.zh = rp.zh;
                st.lang_manual = rp.lang_manual;
                st.display_locale = rp.display_locale;
                st.language_dirty = false;
                let _ = language_packs::select(st.display_locale[..]);
            }
            st.user_editor = rp;
            st.user_shell.clear();
            st.user_shell.append(rp.terminal_shell[..]);
            apply_editor_preferences(st);
            st.settings_use_modal = rp.settings_use_modal;
            st.sidebar_hover_peek = rp.sidebar_hover_peek;
            st.reduced_motion = rp.reduced_motion;
            st.auto_check_updates = rp.auto_check_updates;
            st.show_welcome_startup = rp.show_welcome_startup;
            st.layout_density = rp.layout_density;
            st.prefs_dirty = false;
        }
    } else if project {
        if !saved && st.workspace_prefs_dirty { refresh_file_associations(st); return; }
        apply_editor_preferences(st);
        st.workspace_prefs_dirty = false;
    } else if st.folder_open && ends_with(fpath, "/settings.json") {
        var legacy = false;
        for suffix in ["/.rscode/settings.json", "/.vsrustium/settings.json", "/.vscode/settings.json"] {
            if settings_path(fpath, st.folder_path[..], suffix) { legacy = true; break; }
        }
        if legacy { refresh_file_associations(st); }
    }
}

fn trace_save_stage(stage: const u8[:]) {
    var enabled: u8[>..] = [];
    if env("KSTUDIO_TRACE_STARTUP", enabled) && enabled[..] == "1" {
        write_stderr(str("KStudio save stage=", stage, "\n"));
    }
}

fn save_active_file(st: AppState&, now_ms: i64) -> bool {
    let idx = focused_file(st);
    if idx < 0 || idx >= st.open_files.len { return false; }
    if editor_policy::resolve(editing_rule(st, st.active_file_idx).editor_format_on_save, st.editor_format_on_save) && !st.headless_mode && st.active_editor_pane == 0 &&
       st.workers.started && st.open_files[idx].full_path.len > 0 && !st.open_files[idx].read_only {
        if begin_format(st, true, now_ms) { return false; }
    }
    return save_document(st, idx, now_ms);
}

// Save All and Save & Close must use the same baseline check as Save.
fn save_document(st: AppState&, target_idx: i64, now_ms: i64, destination: const u8[:] = "") -> bool {
    trace_save_stage("begin");
    if target_idx < 0 || target_idx >= st.open_files.len { return false; }
    var serialized: u8[>..] = [];
    let tab = st.open_files[target_idx];
    let complete = document_content(st, target_idx, serialized);
    trace_save_stage("content");
    if !complete || tab.read_only || tab.binary {
        show_toast(st, if st.zh { "只读或不完整的文档，无法覆盖原文件" } else { "Read-only or incomplete document. Save blocked." }, now_ms);
        return false;
    }
    var path: u8[>..] = [];
    let untitled = tab.full_path.len == 0;
    if untitled {
        if destination.len > 0 {
            path.append(destination);
        } else if st.headless_mode {
            return false;
        } else if platform_adapter::kense_os_surface() {
            if !st.quick_open_visible || st.qp_mode != ide_state::QP_SAVE_PATH {
                open_quick_pick(st, ide_state::QP_SAVE_PATH);
                st.picker_document_id = ensure_document_id(st, target_idx);
            }
            return false;
        } else if !platform_adapter::save_file_dialog(tab.name[..], path) || path.len == 0 { return false; }
        if path.len > 512 || file_basename(path[..]).len > 128 {
            show_toast(st, if st.zh { "文件路径过长" } else { "File path too long" }, now_ms);
            return false;
        }
        for i in st.open_files.len {
            if i != target_idx && st.open_files[i].full_path[..] == path[..] {
                show_toast(st, if st.zh { "目标已在编辑器打开" } else { "Destination already open" }, now_ms);
                return false;
            }
        }
    } else { path.append(tab.full_path[..]); }
    let profile_file = settings_path(path[..], st.data_dir[..], "/desktop.json");
    if profile_file || (st.folder_open && settings_path(path[..], st.folder_path[..], "/.kstudio/settings.json")) {
        if !validate_preference_edit(st, serialized[..], profile_file) { return false; }
    }
    let disk_kind = stat_kind(path[..], false);
    let disk_mode = stat_mode(path[..], false);
    if !document_store::can_write_destination(untitled, disk_kind, disk_mode >= 0 && (disk_mode & 146) != 0) {
        show_toast(st, if st.zh { "写入目标已存在、只读或不是普通文件" } else { "Destination exists, is read-only or is not a regular file." }, now_ms);
        return false;
    }
    var previous: u8[>..] = [];
    let unchanged = if untitled { disk_kind == 0 } else { read_baseline(tab, previous) };
    if !document_store::can_commit(complete, !tab.read_only && !tab.binary, untitled || tab.disk_digest.len == 64, unchanged) {
        show_toast(st, if st.zh { "目标已存在或已在外部修改，保存已中止" } else { "File changed externally or destination exists. Save blocked." }, now_ms);
        return false;
    }
    let committed = if untitled { local_fs::publish_new_file(path[..], serialized[..]) }
                    else { os::write_file_atomic(path[..], serialized[..]) };
    trace_save_stage(if committed { "write-ok" } else { "write-failed" });
    if !committed {
        show_toast(st, if st.zh { "保存失败，保留未保存的编辑" } else { "Write failed. Edits retained." }, now_ms);
        return false;
    }
    if !st.headless_mode && st.data_dir.len > 0 {
        kense_storage::remove_hot_backup(st.data_dir[..], backup_key(tab));
    }
    if untitled {
        local_fs::copy_512(st.open_files[target_idx].full_path, path[..]);
        local_fs::copy_128(st.open_files[target_idx].name, file_basename(path[..]));
        st.open_files[target_idx].backup_key.clear();
    }
    let fpath = path[..];
    let archived = untitled || st.headless_mode || st.data_dir.len == 0 ||
        local_history::record(st.data_dir[..], fpath, previous[..], serialized[..]);
    trace_save_stage("history");
    remember_disk(st.open_files[target_idx], serialized[..]);
    if target_idx == focused_file(st) { sync_split_if_same_file(st); }
    var visible = false;
    for i in 4 {
        let pane = i as! i32;
        if pane_file(st, pane) == target_idx {
            let b .= pane_buffer(st, pane);
            b.dirty = false;
            st.open_files[target_idx].line_count = b.lines.len;
            visible = true;
        }
    }
    st.open_files[target_idx].dirty = false;
    st.open_files[target_idx].edited_ms = -1;
    if visible { discard_snapshot(st, target_idx); }
    if target_idx == st.active_file_idx { sync_active_doc_to_exthost(st, "save"); }
    reload_saved_settings(st, fpath, true);
    trace_save_stage("settings");
    refresh_active_outline_and_timeline(st);
    trace_save_stage("outline");
    refresh_git_status(st);
    trace_save_stage("git");
    st.ws_symbols.clear();
    if st.tree_entries.len <= 120 { refresh_workspace_symbols(st); }
    if target_idx == st.active_file_idx && !lsp_matches_document(st, target_idx) { send_lsp_did_open_active(st); }
    if !st.headless_mode && st.workers.started && workspace_can_run(st) && lsp_matches_document(st, target_idx) &&
       (st.lsp_state == lsp_protocol::LSP_READY || st.lsp_state == lsp_protocol::LSP_STARTING) {
        st.lsp_seq += 1;
        let lid = effective_lang_id(st, target_idx);
        let root = if st.folder_open && st.folder_path.len > 0 { st.folder_path[..] } else { "." };
        let _ = async_worker::send_lsp_doc_text(st.workers, async_worker::LREQ_DID_SAVE, st.lsp_seq, lid, st.lsp_doc_ver, root, fpath, serialized[..]);
    } else if ends_with(st.open_files[target_idx].name[..], ".k") && !st.headless_mode && st.workers.started {
        st.auto_check_pending = true;
        st.auto_check_due_ms = now_ms + 250;
    }
    trace_save_stage("workers");
    var msg: u8[>..] = [];
    msg.append(if st.zh { "已保存: " } else { "Saved: " });
    msg.append(st.open_files[target_idx].name[..]);
    if !archived { msg.append(if st.zh { "（本地历史写入失败）" } else { " (local history unavailable)" }); }
    show_toast(st, msg[..], now_ms);
    return true;
}

fn log_event(st: AppState&, severity: i32, event: const u8[:]) {
    if ide_state::log_enabled(st.window_log.level, severity) {
        ide_state::record_log(st.window_log, severity, event, time::monotonic_ns() / 1000000);
    }
}

fn log_tool_result(st: AppState&, ok: bool) {
    if ok { log_event(st, ide_state::LOG_INFO, "K tool completed"); }
    else { log_event(st, ide_state::LOG_ERROR, "K tool failed"); }
}

fn set_log_level(st: AppState&, level: i32, now_ms: i64) -> bool {
    if !kense_storage::save_log_level(st.data_dir[..], level) {
        show_toast(st, if st.zh { "无法保存日志级别" } else { "Could not save log level" }, now_ms);
        return false;
    }
    st.window_log.level = level;
    log_event(st, ide_state::LOG_INFO, "Log level updated");
    return true;
}

fn show_window_log(st: AppState&, previous: bool, now_ms: i64) {
    if previous && !kense_storage::read_window_log(st.data_dir[..], st.previous_log) {
        show_toast(st, if st.zh { "无法读取上次窗口日志" } else { "Previous window log unavailable" }, now_ms);
        return;
    }
    reset_output_lock(st);
    st.output_filter.clear();
    st.ide_bottom_panel = true;
    st.ide_bottom_tab = BOTTOM_TAB_OUTPUT;
    st.output_channel = if previous { ide_state::OUT_CH_PREVIOUS } else { ide_state::OUT_CH_WINDOW };
}

fn reset_output_lock(st: AppState&) {
    st.frozen_log.clear();
    st.output_scroll_lock = false;
    st.output_locked_len = 0;
}

fn cycle_output_channel(st: AppState&) {
    st.output_channel = ide_state::next_output_channel(st.output_channel);
    reset_output_lock(st);
}

fn clear_output_channel(st: AppState&) {
    if st.output_channel == ide_state::OUT_CH_WINDOW {
        st.window_log.rows = 0;
        st.window_log.text.clear();
    } else if st.output_channel == ide_state::OUT_CH_PREVIOUS {
        st.previous_log.clear();
    } else if st.output_channel == ide_state::OUT_CH_GIT { st.git_output_log.clear(); }
    else if st.output_channel == ide_state::OUT_CH_UPDATER { st.update_error.clear(); }
    else { st.k_tool_output.clear(); }
    reset_output_lock(st);
}

fn trigger_k_tool(st: AppState&, tool_kind: i32, now_ms: i64) {
    if !allow_project_command(st, now_ms) { return; }
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len {
        show_toast(st, if st.zh { "请先打开一个 .k 文件" } else { "Open a .k file first" }, now_ms);
        return;
    }
    log_event(st, ide_state::LOG_DEBUG, "K tool requested");
    st.output_channel = ide_state::OUT_CH_K_TOOL;
    reset_output_lock(st);
    let fpath = st.open_files[st.active_file_idx].full_path[..];
    let cwd = if st.folder_open && st.folder_path.len > 0 { st.folder_path[..] } else { "." };
    if st.workers.started && !st.headless_mode {
        st.tool_seq += 1;
        st.k_tool_running = true;
        st.ide_bottom_panel = true;
        if !async_worker::send_k_tool(st.workers, st.tool_seq, tool_kind, fpath, cwd) {
            st.k_tool_running = false;
            push_notification(st, ide_state::NOTIF_ERROR, if st.zh { "无法提交 K 工具任务" } else { "Cannot queue K tool" }, "", 0, now_ms);
        }
    } else {
        var out: u8[>..] = [];
        var rc: i32 = -1;
        let tool_ok = k_tools::run_k_tool(tool_kind, fpath, cwd, out, st.diagnostics, rc);
        log_tool_result(st, tool_ok && rc == 0);
        if !tool_ok || rc != 0 { report_tool_error(st, now_ms); }
        st.k_tool_output.clear();
        let n = text_buffer::snap_utf8_boundary(out[..], 65536);
        if n > 0 { st.k_tool_output.append(out[0..n]); }
        st.ide_bottom_panel = true;
    }
}

fn run_workspace_search(st: AppState&, query: const u8[:]) {
    if !st.folder_open || st.folder_path.len == 0 || query.len < 2 {
        st.quick_search_hits.clear();
        return;
    }
    if !k_tools::search_workspace(st.folder_path[..], query, st.quick_search_hits) {
        show_toast(st, if st.zh { "搜索未完成，请缩小范围后重试" } else { "Incomplete search. Narrow your query and retry." }, time::monotonic_ns() / 1000000);
    }
}

fn open_recent_folder(st: AppState&, index: i64, now_ms: i64) {
    if index < 0 || index >= st.recent_folders.len { return; }
    let folder = st.recent_folders[index];
    if !os::is_dir(folder[..]) {
        show_toast(st, if st.zh { "最近的文件夹已不存在或无法访问" } else { "Recent folder is missing or inaccessible" }, now_ms);
        return;
    }
    let _ = open_folder_path(st, folder[..], now_ms);
}

fn set_welcome_startup(st: AppState&, enabled: bool, apply_now: bool) {
    st.show_welcome_startup = enabled;
    if apply_now { st.welcome_tab_visible = enabled; }
    st.prefs_dirty = true;
}

fn open_folder_path(st: AppState&, path_str: const u8[:], now_ms: i64, open_default: bool = true) -> bool {
    if path_str.len == 0 || path_str.len > 256 || !os::is_dir(path_str) { return false; }
    for i in st.open_files.len {
        if file_dirty(st, i) {
            request_close_set(st, -1, false, path_str, false, now_ms);
            return false;
        }
    }
    return enter_clean_folder(st, path_str, now_ms, open_default);
}

fn enter_clean_folder(st: AppState&, path_str: const u8[:], now_ms: i64, open_default: bool = true) -> bool {
    if path_str.len == 0 || path_str.len > 256 || !os::is_dir(path_str) { return false; }
    var complete = true;
    if !local_fs::load_tree_snapshot(path_str, st.tree_entries, st.tree_signature, complete) {
        show_toast(st, if st.zh { "无法读取所选文件夹" } else { "Cannot read selected folder" }, now_ms);
        return false;
    }
    st.explorer_scroll_top = 0;
    st.explorer_filter_open = false;
    st.explorer_filter.clear();
    if st.active_input == INPUT_EXPLORER_FILTER || st.active_input == INPUT_EXPLORER_NEW || st.active_input == INPUT_EXPLORER_RENAME {
        st.active_input = INPUT_NONE;
    }
    st.explorer_rename_idx = -1;
    st.explorer_delete_idx = -1;
    st.explorer_new_mode = 0;
    st.explorer_new_parent.clear();
    if st.ide_nav == kense_workspace::IDE_NAV_EXPLORER { reset_list(st); }
    st.explorer_row_ids.clear();
    st.picker_index_ready = false;
    forget_workspace_replace(st);
    if st.workspace_prefs_dirty { flush_prefs_if_dirty(st); }
    else if !st.folder_open || st.prefs_dirty { capture_user_editor(st); }
    st.workspace_prefs_dirty = false;
    if st.folder_open || st.workers.started { reset_project_services(st); }
    st.workspace_trusted = kense_storage::is_workspace_trusted(path_str);
    let root_idx = workspace_roots::root_index(st.workspace_roots[..], path_str);
    if root_idx < 0 {
        if !add_workspace_root(st, path_str, "", st.workspace_trusted) {
            show_toast(st, if st.zh { "工作区根目录数量已达上限" } else { "Workspace root limit reached." }, now_ms);
            return false;
        }
    } else {
        st.active_workspace_root = root_idx;
        st.workspace_roots[root_idx].trusted = st.workspace_trusted;
    }
    st.terminal_shell.clear();
    st.terminal_shell.append(st.user_shell[..]);
    switch_breakpoint_scope(st, path_str);
    local_fs::copy_256(st.folder_path, path_str);
    local_fs::folder_basename(path_str, st.folder_name);
    // Maintain deduplicated LRU recent_folders (max 8)
    var next_rec: u8[..256][>..] = [];
    var cur_p: u8[..256] = "";
    local_fs::copy_256(cur_p, path_str);
    next_rec.push(cur_p);
    for ri in st.recent_folders.len {
        if next_rec.len >= 8 { break; }
        if st.recent_folders[ri][..] != cur_p[..] {
            next_rec.push(st.recent_folders[ri]);
        }
    }
    st.recent_folders.clear();
    for ri in next_rec.len { st.recent_folders.push(next_rec[ri]); }
    st.workspace_dirty = true;
    let _ = local_fs::read_git_branch(path_str, st.git_branch);
    st.folder_open = true;
    st.trust_banner_hidden = !st.workspace_trusted && kense_storage::trust_banner_dismissed(path_str);
    apply_editor_preferences(st);
    reset_documents(st);
    discover_git_repos(st);
    refresh_git_status(st);
    st.ws_symbols.clear();
    st.nav_history.clear();
    st.nav_pos = -1;
    st.active_file_idx = -1;
    st.editor_buf.lines.clear();
    st.editor_gutter_marks.clear();
    st.editor_scroll_line = 0;
    st.diagnostics.clear();
    if st.ide_nav == kense_workspace::IDE_NAV_SEARCH { reset_list(st); }
    st.search_hits.clear();
    st.prefs_dirty = true;

    // Never open a file from a cache or a hidden lockfile just because it
    // sorts first. A directory without a root document opens with an empty editor.
    var first_file: i64 = -1;
    for i in st.tree_entries.len {
        let e .= st.tree_entries[i];
        if e.depth != 0 || e.is_dir || e.full_path.len == 0 || e.name.len == 0 || e.name[0] == '.' { continue; }
        let name = e.name[..];
        let preferred = name == "main.k" || name == "k.kcl" || name == "README.md";
        if !preferred && (first_file >= 0 || (ide_state::detect_lang_id(name) == ide_state::LANG_PLAIN && !ends_with(name, ".txt"))) { continue; }
        if stat_kind(e.full_path[..], false) != 1 { continue; }
        first_file = i;
        if preferred { break; }
    }
    ext_registry::discover_all(st.folder_path[..], st.extensions, true);
    invalidate_language_registry(st);
    if open_default && first_file >= 0 {
        open_file_from_entry(st, first_file);
        if st.tree_entries.len <= 120 { refresh_workspace_symbols(st); }
    }
    tasks_runner::discover_tasks(st.folder_path[..], st.workspace_tasks);
    // Opening another folder must preserve the pure IDE surface. Legacy
    // automation and Wiki fields stay allocated for profile compatibility,
    // but the current editor never discovers or hydrates them.
    st.automations.clear();
    st.wiki_docs.clear();
    st.wiki_content.clear();
    st.wiki_sel_idx = -1;
    st.installed_harnesses = 0;
    let act_fp = if st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len {
        st.open_files[st.active_file_idx].full_path[..]
    } else { "" };
    dap_client::load_launch_configs(st.folder_path[..], act_fp, st.dap_configs);

    var msg: u8[>..] = [];
    msg.append(if st.zh { "已打开文件夹: " } else { "Opened folder: " });
    msg.append(st.folder_name[..]);
    show_toast(st, msg[..], now_ms);
    return true;
}

// Resolve relative names inside the workspace mounted at launch. A path
// is only acted on after Return or an explicit row click.
fn confirm_workspace_path(st: AppState&, now_ms: i64) -> bool {
    if !st.quick_open_visible || st.active_input != INPUT_QUICK_SEARCH { return false; }
    let saving = st.qp_mode == ide_state::QP_SAVE_PATH;
    if !saving && st.qp_mode != ide_state::QP_OPEN_PATH { return false; }
    if st.picker_path_overflow {
        show_toast(st, if st.zh { "路径太长，请缩短后重试" } else { "Path too long. Shorten it and try again." }, now_ms);
        return false;
    }
    let requested_id = st.picker_document_id;
    let index = document_index(st, requested_id);
    if saving && (index < 0 || !ide_state::can_name_document(requested_id, st.open_files[index].document_id,
                                                          st.open_files[index].full_path.len == 0)) {
        cancel_quick_pick(st);
        show_toast(st, if st.zh { "原文档已关闭或已命名" } else { "The document was closed or already saved." }, now_ms);
        return false;
    }
    var root: u8[>..] = [];
    if saving && st.folder_open { root.append(st.folder_path[..]); }
    else if !cwd(root) || root.len == 0 { return false; }
    var full: u8[>..] = [];
    if !local_fs::workspace_selection(root[..], st.quick_search[..], saving, full) {
        show_toast(st, if st.zh { "请检查相对路径和目标是否已存在" } else { "Check the relative path and whether the destination exists." }, now_ms);
        return false;
    }
    if saving {
        if !save_document(st, index, now_ms, full[..]) { return false; }
    } else if stat_kind(full[..], false) == 2 {
        if !open_folder_path(st, full[..], now_ms) { return false; }
    } else {
        open_file_by_full_path(st, full[..], file_basename(full[..]));
    }
    cancel_quick_pick(st);
    return true;
}

fn choose_folder_dialog(st: AppState&, now_ms: i64) {
    if !st.headless_mode && platform_adapter::kense_os_surface() {
        open_quick_pick(st, ide_state::QP_OPEN_PATH);
        return;
    }
    var picked: u8[>..] = [];
    if !st.headless_mode && platform_adapter::pick_folder(picked) {
        let _ = open_folder_path(st, picked[..], now_ms);
        return;
    }
    var cwd_buf: u8[>..] = [];
    if st.headless_mode && env("PWD", cwd_buf) && cwd_buf.len > 0 {
        let _ = open_folder_path(st, cwd_buf[..], now_ms);
    }
}

fn open_file_by_rel_path(st: AppState&, rel_path: const u8[:], jump_line: i64 = 1) {
    for i in st.tree_entries.len {
        if !st.tree_entries[i].is_dir && st.tree_entries[i].rel_path[..] == rel_path {
            open_file_from_entry(st, i);
            if st.tree_entries[i].full_path.len == 0 { return; }
            let target_ln = text_buffer::clamp_line(jump_line - 1, st.editor_buf.lines.len);
            st.editor_buf.cursor_line = target_ln;
            st.editor_buf.cursor_col = 0;
            st.editor_scroll_line = text_buffer::clamp_scroll_top(target_ln - 5, st.editor_buf.lines.len, 24);
            st.active_input = INPUT_EDITOR;
            return;
        }
    }
    // Resolve files in directories the Explorer has not expanded yet.
    if rel_path.len > 0 {
        var full: u8[>..] = [];
        if rel_path[0] == '/' {
            full.append(rel_path);
        } else if st.folder_open && st.folder_path.len > 0 {
            var start: i64 = 0;
            while start + 1 < rel_path.len && rel_path[start] == '.' && rel_path[start + 1] == '/' { start += 2; }
            if !k_tools::search_file_path(st.folder_path[..], rel_path[start..], full) {
                show_toast(st, if st.zh { "文件路径无效或已变更" } else { "File path is invalid or has changed" }, time::monotonic_ns() / 1000000);
                return;
            }
        }
        if full.len > 512 {
            show_toast(st, if st.zh { "路径过长，无法打开" } else { "Path too long to open" }, time::monotonic_ns() / 1000000);
            return;
        }
        if full.len > 0 && os::file_exists(full[..]) && !os::is_dir(full[..]) {
            open_file_by_full_path(st, full[..], file_basename(full[..]));
            let target_ln = text_buffer::clamp_line(jump_line - 1, st.editor_buf.lines.len);
            st.editor_buf.cursor_line = target_ln;
            st.editor_buf.cursor_col = 0;
            st.editor_scroll_line = text_buffer::clamp_scroll_top(target_ln - 5, st.editor_buf.lines.len, 24);
            st.active_input = INPUT_EDITOR;
        }
    }
}

fn open_file_from_entry(st: AppState&, entry_idx: i64) {
    if entry_idx < 0 || entry_idx >= st.tree_entries.len { return; }
    let e = st.tree_entries[entry_idx];
    if e.full_path.len == 0 {
        show_toast(st, if st.zh { "路径过长，无法打开" } else { "Path too long to open" }, time::monotonic_ns() / 1000000);
        return;
    }
    if e.is_dir {
        st.explorer_rename_idx = -1;
        st.explorer_delete_idx = -1;
        if e.expanded { st.tree_entries[entry_idx].expanded = false; }
        else if !local_fs::expand_dir_children(st.tree_entries, entry_idx) {
            show_toast(st, if st.zh { "无法读取文件夹，请刷新目录" } else { "Cannot read folder. Refresh Explorer." }, time::monotonic_ns() / 1000000);
        }
        return;
    }
    stash_active_editor_buffer(st);
    for i in st.open_files.len {
        if st.open_files[i].full_path[..] == e.full_path[..] {
            st.active_file_idx = i;
            load_active_file_into_editor(st);
            record_nav_location(st);
            return;
        }
    }
    var tab = kense_workspace::OpenFile { line_count: 0, dirty: false, .. };
    local_fs::copy_128(tab.name, e.name[..]);
    local_fs::copy_512(tab.full_path, e.full_path[..]);
    st.open_files.push(tab);
    st.active_file_idx = st.open_files.len - 1;
    load_active_file_into_editor(st);
    record_nav_location(st);
}

fn select_open_file(st: AppState&, idx: i64) {
    close_search_editor(st);
    if idx < 0 || idx >= st.open_files.len { return; }
    stash_active_editor_buffer(st);
    st.active_file_idx = idx;
    load_active_file_into_editor(st);
    record_nav_location(st);
}

fn close_open_file(st: AppState&, idx: i64) {
    if idx < 0 || idx >= st.open_files.len { return; }
    if idx == st.active_file_idx && st.open_files[idx].full_path.len > 0 {
        save_editor_view_state(st, st.open_files[idx].full_path[..], st.editor_buf, st.editor_scroll_line);
    }
    if !st.headless_mode && st.data_dir.len > 0 {
        kense_storage::remove_hot_backup(st.data_dir[..], backup_key(st.open_files[idx]));
    }
    let removed_primary = idx == st.active_file_idx;
    if st.split_editor && (idx == st.split_file_idx || idx == st.grid_file_idx3 || idx == st.grid_file_idx4) {
        stash_split_editor_buffer(st);
        st.split_editor = false;
        st.grid_group_count = 1;
        st.grid_layout = editor_grid::SPLIT_NONE;
        st.active_editor_pane = 0;
        st.grid_active_group = 0;
    }
    discard_snapshot(st, idx);
    st.active_file_idx = document_store::after_close(st.active_file_idx, idx);
    st.split_file_idx = document_store::after_close(st.split_file_idx, idx);
    st.grid_file_idx3 = document_store::after_close(st.grid_file_idx3, idx);
    st.grid_file_idx4 = document_store::after_close(st.grid_file_idx4, idx);
    for gi in st.grid_groups.len { editor_grid::forget_file(st.grid_groups[gi], idx); }
    for i in (idx + 1)..st.open_files.len { st.open_files[i - 1] = st.open_files[i]; }
    st.open_files.resize(st.open_files.len - 1);
    if st.open_files.len == 0 { reset_documents(st); }
    else if removed_primary {
        st.active_file_idx = if idx >= st.open_files.len { st.open_files.len - 1 } else { idx };
        load_active_file_into_editor(st);
    }
    st.workspace_dirty = true;
}

fn message_text(st: const AppState&, m: const kense_workspace::ChatMessage&) -> const u8[:] {
    if agent_state::msg_slice_valid(m.arena_off, m.arena_len, st.msg_arena.len) {
        return st.msg_arena[m.arena_off..m.arena_off + m.arena_len];
    }
    return m.content[..];
}

fn append_msg_text(st: AppState&, msg_idx: i64, chunk: const u8[:]) {
    if msg_idx < 0 || msg_idx >= st.messages.len || chunk.len == 0 { return; }
    let cur_off = st.messages[msg_idx].arena_off;
    let cur_len = st.messages[msg_idx].arena_len;
    if cur_off < 0 {
        st.messages[msg_idx].arena_off = st.msg_arena.len;
        if st.messages[msg_idx].content.len > 0 {
            st.msg_arena.append(st.messages[msg_idx].content[..]);
            st.messages[msg_idx].arena_len = st.messages[msg_idx].content.len;
        } else {
            st.messages[msg_idx].arena_len = 0;
        }
    } else if cur_off + cur_len != st.msg_arena.len && agent_state::msg_slice_valid(cur_off, cur_len, st.msg_arena.len) {
        var tmp: u8[>..] = [];
        tmp.append(st.msg_arena[cur_off..cur_off + cur_len]);
        st.messages[msg_idx].arena_off = st.msg_arena.len;
        st.msg_arena.append(tmp[..]);
        st.messages[msg_idx].arena_len = tmp.len;
    }
    st.msg_arena.append(chunk);
    st.messages[msg_idx].arena_len += chunk.len;
    if st.messages[msg_idx].content.len < 512 {
        let rem = 512 - st.messages[msg_idx].content.len;
        let take = if chunk.len > rem { rem } else { chunk.len };
        if take > 0 { st.messages[msg_idx].content.append(chunk[0..take]); }
    }
}

fn cancel_active_agent(st: AppState&, now_ms: i64) {
    if !st.agent_running { return; }
    async_worker::cancel_agent_run(st.workers, st.agent_stream_seq);
    st.agent_running = false;
    st.agent_phase = agent_state::next_agent_phase(st.agent_phase, agent_state::AEV_CANCEL);
    show_toast(st, if st.zh { "已停止智能体生成" } else { "Stopped agent generation" }, now_ms);
}

fn refresh_agents_workspace_data(st: AppState&) {
    let root = if st.folder_open && st.folder_path.len > 0 { st.folder_path[..] } else { "." };
    agent_runner::discover_automations(root, st.automations);
    agent_runner::scan_wiki_docs(root, st.wiki_docs);
    st.wiki_sel_idx = if st.wiki_docs.len > 0 { 0 } else { -1 };
    select_wiki_doc(st, st.wiki_sel_idx);
}

fn select_wiki_doc(st: AppState&, idx: i64) {
    st.wiki_content.clear();
    if idx < 0 || idx >= st.wiki_docs.len { st.wiki_sel_idx = -1; return; }
    st.wiki_sel_idx = idx;
    let root = if st.folder_open && st.folder_path.len > 0 { st.folder_path[..] } else { "." };
    let full = str(root, "/", st.wiki_docs[idx].rel_path[..]);
    var raw: u8[>..] = [];
    if read_file(full, raw) {
        let take = if raw.len > 16384 { 16384 } else { raw.len };
        if take > 0 { st.wiki_content.append(raw[0..take]); }
    }
}

fn run_automation_at(st: AppState&, idx: i64, now_ms: i64) {
    if !allow_project_command(st, now_ms) { return; }
    if idx < 0 || idx >= st.automations.len { return; }
    let r = st.automations[idx];
    if r.kind == agent_state::AUTO_KIND_PROMPT {
        st.agents_prompt.clear();
        let pn = if r.command.len > 2048 { 2048 } else { r.command.len };
        st.agents_prompt.append(r.command[0..pn]);
        st.agents_nav = kense_workspace::AGENTS_NAV_HOME;
        submit_prompt(st, false, now_ms);
        return;
    }
    st.automations[idx].last_status = 1;
    let cwd = if st.folder_open && st.folder_path.len > 0 { st.folder_path[..] } else { "." };
    if st.workers.started && !st.headless_mode {
        st.agent_stream_seq += 1;
        let _ = async_worker::send_automation_run(st.workers, st.agent_stream_seq, idx as! i32, r.command[..], cwd);
        show_toast(st, if st.zh { "正在后台运行自动化任务..." } else { "Running automation in background..." }, now_ms);
    } else {
        var argv: u8[>..] = [];
        argv.append("/bin/sh"); argv.push(0); argv.append("-c"); argv.push(0); argv.append(r.command[..]);
        var out: u8[>..] = [];
        var rc: i32 = -1;
        let ok = k_tools::run_capture(argv[..], cwd, 15000, 4096, out, rc) && rc == 0;
        st.automations[idx].last_status = if ok { 2 } else { 3 };
        st.automations[idx].last_output.clear();
        let n = if out.len > 256 { 256 } else { out.len };
        if n > 0 { st.automations[idx].last_output.append(out[0..n]); }
    }
}

fn toggle_pin_session(st: AppState&, idx: i64) {
    if idx < 0 || idx >= st.sessions.len { return; }
    st.sessions[idx].pinned = !st.sessions[idx].pinned;
    persist_sessions(st);
}

fn toggle_archive_session(st: AppState&, idx: i64) {
    if idx < 0 || idx >= st.sessions.len { return; }
    st.sessions[idx].archived = !st.sessions[idx].archived;
    if st.sessions[idx].archived && st.active_session_idx == idx { st.active_session_idx = -1; }
    persist_sessions(st);
}

fn compact_msg_arena(st: AppState&) {
    var next_a: u8[>..] = [];
    for i in st.messages.len {
        let m = st.messages[i];
        if m.arena_off >= 0 && m.arena_len > 0 && m.arena_off + m.arena_len <= st.msg_arena.len {
            let noff = next_a.len;
            next_a.append(st.msg_arena[m.arena_off..m.arena_off + m.arena_len]);
            st.messages[i].arena_off = noff;
        }
    }
    st.msg_arena.clear();
    if next_a.len > 0 { st.msg_arena.append(next_a[..]); }
}

fn delete_session_at(st: AppState&, idx: i64) {
    if idx < 0 || idx >= st.sessions.len { return; }
    let del_sid = st.sessions[idx].id;
    for k in (idx + 1)..st.sessions.len { st.sessions[k - 1] = st.sessions[k]; }
    st.sessions.resize(st.sessions.len - 1);
    if st.active_session_idx == idx { st.active_session_idx = -1; }
    else if st.active_session_idx > idx { st.active_session_idx -= 1; }
    // Prune orphaned messages & tool events belonging to deleted session and compact msg_arena!
    var kept_m: kense_workspace::ChatMessage[>..] = [];
    for i in st.messages.len {
        if st.messages[i].session_id != del_sid { kept_m.push(st.messages[i]); }
    }
    st.messages.clear();
    for i in kept_m.len { st.messages.push(kept_m[i]); }
    var kept_t: agent_state::AgentToolEvent[>..] = [];
    for i in st.agent_tools.len {
        if st.agent_tools[i].session_id != del_sid { kept_t.push(st.agent_tools[i]); }
    }
    st.agent_tools.clear();
    for i in kept_t.len { st.agent_tools.push(kept_t[i]); }
    compact_msg_arena(st);
    persist_sessions(st);
}

fn apply_code_block_to_editor(st: AppState&, code: const u8[:], insert_only: bool, now_ms: i64) -> bool {
    if st.active_file_idx < 0 || st.active_file_binary || code.len == 0 { return false; }
    let ebuf .= active_editor_buf_mut(st);
    if insert_only {
        text_buffer::paste_text(ebuf, code);
    } else if text_buffer::has_non_empty_selection(ebuf) {
        text_buffer::paste_text(ebuf, code);
    } else {
        let last_ln = if ebuf.lines.len > 0 { ebuf.lines.len - 1 } else { 0 };
        text_buffer::replace_line_range_with_undo(ebuf, 0, last_ln, code, 0, 0);
    }
    mark_active_editor_dirty(st);
    st.diff_mode = false;
    st.active_input = INPUT_EDITOR;
    show_toast(st, if insert_only {
        if st.zh { "已插入代码到光标处（Cmd+Z 可撤销）" } else { "Inserted code at cursor (Cmd+Z to undo)" }
    } else {
        if st.zh { "已应用代码到编辑器（Cmd+Z 可撤销）" } else { "Applied code to editor (Cmd+Z to undo)" }
    }, now_ms);
    return true;
}

fn run_security_secrets_scan(st: AppState&, now_ms: i64) -> i64 {
    st.security_scan_log.clear();
    if !st.folder_open || st.folder_path.len == 0 {
        st.security_scan_log.append(if st.zh { "请先打开项目文件夹后再执行安全审计。" } else { "Open a workspace folder before running security audit." });
        return 0;
    }
    prepare_picker_files(st);
    var hits: i64 = 0;
    var scanned: i64 = 0;
    for i in st.tree_entries.len {
        let e = st.tree_entries[i];
        if e.is_dir || scanned >= 80 { continue; }
        let nm = e.name[..];
        if !ends_with(nm, ".k") && !ends_with(nm, ".json") && !ends_with(nm, ".env") &&
           !ends_with(nm, ".ts") && !ends_with(nm, ".py") && !ends_with(nm, ".sh") {
            continue;
        }
        var raw: u8[>..] = [];
        if !os::read_file(e.full_path[..], raw) || raw.len == 0 || raw.len > 262144 { continue; }
        scanned += 1;
        let has_sec = find(raw[..], "sk-ant-") >= 0 || find(raw[..], "ghp_") >= 0 ||
                      find(raw[..], "AIzaSy") >= 0 || find(raw[..], "BEGIN PRIVATE KEY") >= 0;
        if has_sec {
            hits += 1;
            if st.security_scan_log.len + e.rel_path.len + 24 < 1000 {
                st.security_scan_log.append("[!] Potential secret in ");
                st.security_scan_log.append(e.rel_path[..]);
                st.security_scan_log.push('\n');
            }
        }
    }
    if hits == 0 {
        st.security_scan_log.append(if st.zh { "✓ 扫描完成（" } else { "✓ Audit clean (" });
        format(st.security_scan_log, scanned);
        st.security_scan_log.append(if st.zh { " 个文件），未发现硬编码 API Key / 私钥泄漏。" } else { " files scanned), zero hardcoded API keys or private keys detected." });
    }
    show_toast(st, if hits == 0 { if st.zh { "安全密钥扫描通过" } else { "Secrets scan clean" } } else { if st.zh { "发现疑似密钥泄漏，请查看安全报告" } else { "Potential secrets found — see Security report" } }, now_ms);
    return hits;
}

fn retry_last_prompt(st: AppState&, now_ms: i64) {
    if st.active_session_idx < 0 || st.active_session_idx >= st.sessions.len || st.agent_running { return; }
    let sid = st.sessions[st.active_session_idx].id;
    var last_u: i64 = -1;
    for i in st.messages.len {
        if st.messages[i].session_id == sid && st.messages[i].role == kense_workspace::ROLE_USER {
            last_u = i;
        }
    }
    if last_u < 0 { return; }
    let txt = message_text(st, st.messages[last_u]);
    if txt.len == 0 { return; }
    st.agents_prompt.clear();
    let take = if txt.len > 2048 { 2048 } else { txt.len };
    st.agents_prompt.append(txt[0..take]);
    submit_prompt(st, false, now_ms);
}

fn preview_code_block_diff(st: AppState&, code: const u8[:], now_ms: i64) -> bool {
    if st.active_file_idx < 0 || st.active_file_binary || code.len == 0 { return false; }
    var cur_txt: u8[>..] = [];
    text_buffer::serialize_text(st.editor_buf, cur_txt);
    // Split old & new into line ranges and compute common prefix + common suffix hunk diff!
    var old_s: i64[>..] = []; var old_e: i64[>..] = [];
    var ls: i64 = 0;
    for i in (cur_txt.len + 1) {
        if i == cur_txt.len || cur_txt[i] == '\n' {
            var le = i; if le > ls && cur_txt[le - 1] == '\r' { le -= 1; }
            old_s.push(ls); old_e.push(le); ls = i + 1;
        }
    }
    var new_s: i64[>..] = []; var new_e: i64[>..] = [];
    ls = 0;
    for i in (code.len + 1) {
        if i == code.len || code[i] == '\n' {
            var le = i; if le > ls && code[le - 1] == '\r' { le -= 1; }
            new_s.push(ls); new_e.push(le); ls = i + 1;
        }
    }
    var pref: i64 = 0;
    let min_n = if old_s.len < new_s.len { old_s.len } else { new_s.len };
    while pref < min_n && cur_txt[old_s[pref]..old_e[pref]] == code[new_s[pref]..new_e[pref]] {
        pref += 1;
    }
    var suff: i64 = 0;
    while suff < (min_n - pref) &&
          cur_txt[old_s[old_s.len - 1 - suff]..old_e[old_s.len - 1 - suff]] ==
          code[new_s[new_s.len - 1 - suff]..new_e[new_s.len - 1 - suff]] {
        suff += 1;
    }
    st.diff_lines.clear();
    var hdr = ide_state::DiffLine { kind: ide_state::DIFF_HUNK, .. };
    hdr.text.append("@@ -"); format(hdr.text, pref + 1); hdr.text.push(','); format(hdr.text, old_s.len - pref - suff);
    hdr.text.append(" +"); format(hdr.text, pref + 1); hdr.text.push(','); format(hdr.text, new_s.len - pref - suff);
    hdr.text.append(" @@");
    st.diff_lines.push(hdr);
    let ctx_s = if pref > 3 { pref - 3 } else { 0 };
    for ci in ctx_s..pref {
        var dl = ide_state::DiffLine { kind: ide_state::DIFF_CTX, old_line: ci + 1, new_line: ci + 1, .. };
        let s = cur_txt[old_s[ci]..old_e[ci]];
        dl.text.push(' ');
        let take = if s.len > 238 { 238 } else { s.len };
        if take > 0 { dl.text.append(s[0..take]); }
        st.diff_lines.push(dl);
    }
    for oi in pref..(old_s.len - suff) {
        if st.diff_lines.len >= 320 { break; }
        var dl = ide_state::DiffLine { kind: ide_state::DIFF_DEL, old_line: oi + 1, new_line: 0, .. };
        let s = cur_txt[old_s[oi]..old_e[oi]];
        dl.text.push('-');
        let take = if s.len > 238 { 238 } else { s.len };
        if take > 0 { dl.text.append(s[0..take]); }
        st.diff_lines.push(dl);
    }
    for ni in pref..(new_s.len - suff) {
        if st.diff_lines.len >= 480 { break; }
        var dl = ide_state::DiffLine { kind: ide_state::DIFF_ADD, old_line: 0, new_line: ni + 1, .. };
        let s = code[new_s[ni]..new_e[ni]];
        dl.text.push('+');
        let take = if s.len > 238 { 238 } else { s.len };
        if take > 0 { dl.text.append(s[0..take]); }
        st.diff_lines.push(dl);
    }
    let tail_ctx_e = if suff > 3 { 3 } else { suff };
    for ti in 0..tail_ctx_e {
        let oi = old_s.len - suff + ti;
        let ni = new_s.len - suff + ti;
        var dl = ide_state::DiffLine { kind: ide_state::DIFF_CTX, old_line: oi + 1, new_line: ni + 1, .. };
        let s = cur_txt[old_s[oi]..old_e[oi]];
        dl.text.push(' ');
        let take = if s.len > 238 { 238 } else { s.len };
        if take > 0 { dl.text.append(s[0..take]); }
        st.diff_lines.push(dl);
    }
    st.diff_scroll_line = 0;
    st.diff_rel_path.clear();
    st.diff_rel_path.append("AI Proposal: ");
    st.diff_rel_path.append(st.open_files[st.active_file_idx].name[..]);
    st.diff_mode = true;
    show_toast(st, if st.zh { "已打开 AI 精确 hunk 差异对比视图" } else { "Opened AI hunk diff preview" }, now_ms);
    return true;
}

fn start_new_session(st: AppState&) {
    st.active_session_idx = -1;
    st.agents_nav = kense_workspace::AGENTS_NAV_HOME;
    st.active_input = INPUT_AGENTS_PROMPT;
}

fn submit_prompt(st: AppState&, from_ide: bool, now_ms: i64) {
    if !st.headless_mode && st.workers.started && !allow_project_command(st, now_ms) { return; }
    var prompt_copy: u8[>..] = [];
    if from_ide {
        if st.ide_prompt.len == 0 { return; }
        prompt_copy.append(st.ide_prompt[..]);
        st.ide_prompt.clear();
    } else {
        if st.agents_prompt.len == 0 { return; }
        prompt_copy.append(st.agents_prompt[..]);
        st.agents_prompt.clear();
    }
    st.slash_menu_open = false;
    st.mention_menu_open = false;

    let pt = trim(prompt_copy[..]);
    if pt == "/clear" {
        start_new_session(st);
        show_toast(st, if st.zh { "已清空并开启新会话" } else { "Started fresh session" }, now_ms);
        return;
    }
    if pt == "/check" {
        trigger_k_tool(st, k_tools::KTOOL_CHECK, now_ms);
        return;
    }
    if pt == "/verify" {
        trigger_k_tool(st, k_tools::KTOOL_VERIFY, now_ms);
        return;
    }
    if pt == "/fix" {
        prompt_copy.clear();
        prompt_copy.append("Fix all compiler, type, and formal verification issues in the current file and workspace. @problems");
    } else if pt == "/test" {
        prompt_copy.clear();
        prompt_copy.append("Write comprehensive unit tests covering edge cases for the current file and verify they pass.");
    } else if pt == "/explain" {
        prompt_copy.clear();
        prompt_copy.append("Explain the architecture, invariants, and edge cases of the current active code clearly.");
    }

    if st.active_session_idx < 0 || st.active_session_idx >= st.sessions.len {
        var title_buf: u8[..128] = "";
        let tlen = if prompt_copy.len > 42 { 42 } else { prompt_copy.len };
        title_buf.append(prompt_copy[0..tlen]);
        if prompt_copy.len > 42 { title_buf.append("..."); }

        var sess = kense_workspace::AgentSession {
            id: st.next_session_id,
            target: st.run_target,
            model_idx: st.model_idx,
            harness_idx: st.harness_idx,
            msg_count: 0,
            ..
        };
        st.next_session_id += 1;
        local_fs::copy_128(sess.title, title_buf[..]);
        local_fs::copy_256(sess.folder_path, st.folder_path[..]);
        // Optional per-session Git Worktree isolation!
        if st.agent_use_worktree && st.folder_open && st.git_is_repo && st.data_dir.len > 0 && !st.headless_mode {
            var wt_err: u8[>..] = [];
            if agent_worktree::create_session_worktree(st.folder_path[..], st.data_dir[..], sess.id, sess.branch_name, sess.worktree_path, wt_err) {
                show_toast(st, if st.zh { "已为会话创建独立 Git Worktree 分支" } else { "Created isolated Git worktree for session" }, now_ms);
            }
        }
        sess.status.clear();
        sess.status.append("Active");
        st.sessions.push(sess);
        st.active_session_idx = st.sessions.len - 1;
    }

    let sid = st.sessions[st.active_session_idx].id;

    var umsg = kense_workspace::ChatMessage {
        session_id: sid,
        role: kense_workspace::ROLE_USER,
        ..
    };
    umsg.meta.append(if st.zh { "你" } else { "You" });
    st.messages.push(umsg);
    append_msg_text(st, st.messages.len - 1, prompt_copy[..]);
    st.sessions[st.active_session_idx].msg_count += 1;

    var wire_prompt: u8[>..] = [];
    // Multi-turn history injection for Cloud SSE sessions (last 6 turns bounded via SMT-verified clamp_history_turns)
    if st.run_target == kense_workspace::TARGET_CLOUD && st.messages.len > 1 {
        var hist_ids: i64[>..] = [];
        for hi in (st.messages.len - 1) {
            if st.messages[hi].session_id == sid { hist_ids.push(hi); }
        }
        let keep = agent_state::clamp_history_turns(hist_ids.len, 6);
        if keep > 0 {
            wire_prompt.append("[Conversation History]\n");
            for ki in (hist_ids.len - keep)..hist_ids.len {
                let hm = st.messages[hist_ids[ki]];
                let htxt = message_text(st, hm);
                wire_prompt.append(if hm.role == kense_workspace::ROLE_USER { "User: " } else { "Assistant: " });
                let hlim = if htxt.len > 1024 { 1024 } else { htxt.len };
                wire_prompt.append(htxt[0..hlim]);
                wire_prompt.push('\n');
            }
            wire_prompt.append("[Current Request]\n");
        }
    }
    if (from_ide && st.ai_attach_active_file || find(prompt_copy[..], "@active_file") >= 0) &&
       st.active_file_idx >= 0 && !st.active_file_binary {
        wire_prompt.append("[Active File: ");
        wire_prompt.append(st.open_files[st.active_file_idx].name[..]);
        wire_prompt.append("]\n```\n");
        var ctx_code: u8[>..] = [];
        if text_buffer::has_non_empty_selection(st.editor_buf) {
            text_buffer::copy_selection(st.editor_buf, ctx_code);
        } else {
            text_buffer::serialize_text(st.editor_buf, ctx_code);
        }
        let cn = if ctx_code.len > 4096 { 4096 } else { ctx_code.len };
        wire_prompt.append(ctx_code[0..cn]);
        wire_prompt.append("\n```\n");
    }
    if ((from_ide && st.ai_attach_active_file) || find(prompt_copy[..], "@problems") >= 0) && st.diagnostics.len > 0 {
        wire_prompt.append("[Diagnostics]\n");
        let dmax = if st.diagnostics.len > 12 { 12 } else { st.diagnostics.len };
        for di in dmax {
            wire_prompt.append("- ");
            wire_prompt.append(st.diagnostics[di].file[..]);
            wire_prompt.push(':');
            format(wire_prompt, st.diagnostics[di].line);
            wire_prompt.append(": ");
            wire_prompt.append(st.diagnostics[di].message[..]);
            wire_prompt.push('\n');
        }
    }
    if find(prompt_copy[..], "@git_diff") >= 0 && st.git_changes.len > 0 {
        wire_prompt.append("[Git Changes]\n");
        let gmax = if st.git_changes.len > 20 { 20 } else { st.git_changes.len };
        for gi in gmax {
            wire_prompt.append("- ");
            wire_prompt.append(st.git_changes[gi].rel_path[..]);
            wire_prompt.push('\n');
        }
    }
    wire_prompt.append(prompt_copy[..]);

    let is_cloud = st.run_target == kense_workspace::TARGET_CLOUD;
    let harness_installed = (st.installed_harnesses & ((1 as u32) << (st.harness_idx as u32))) != 0;
    let can_stream = !st.headless_mode && st.workers.started &&
                     ((is_cloud && llm_http::has_cloud_api_key()) || (!is_cloud && harness_installed));

    var amsg = kense_workspace::ChatMessage {
        session_id: sid,
        role: kense_workspace::ROLE_ASSISTANT,
        ..
    };
    if is_cloud {
        amsg.meta.append(kense_workspace::model_name(st.model_idx));
    } else {
        amsg.meta.append(skills_catalog::harness_name(st.harness_idx));
    }
    st.messages.push(amsg);
    let amsg_idx = st.messages.len - 1;
    st.sessions[st.active_session_idx].msg_count += 1;

    if can_stream {
        st.agent_stream_seq += 1;
        st.agent_stream_msg_idx = amsg_idx;
        st.agent_running = true;
        st.agent_phase = agent_state::next_agent_phase(st.agent_phase, agent_state::AEV_START);
        st.sessions[st.active_session_idx].status.clear();
        st.sessions[st.active_session_idx].status.append("Streaming");
        let cwd = if st.sessions[st.active_session_idx].worktree_path.len > 0 {
            st.sessions[st.active_session_idx].worktree_path[..]
        } else if st.folder_open && st.folder_path.len > 0 { st.folder_path[..] } else { "." };
        let cli_sid = st.sessions[st.active_session_idx].cli_session_id[..];
        let _ = async_worker::send_agent_stream(
            st.workers, st.agent_stream_seq, sid, st.run_target, st.harness_idx,
            st.model_idx, st.access_mode, st.sandbox_level, cli_sid, wire_prompt[..], cwd,
        );
    } else {
        var fallback: u8[..512] = "";
        build_local_reply(st, st.harness_idx, fallback);
        append_msg_text(st, amsg_idx, fallback[..]);
        st.agent_phase = agent_state::AGENT_DONE;
    }
    persist_sessions(st);
}

fn pop_utf8_char(buf: u8[..2048]&) {
    if buf.len == 0 { return; }
    var i = buf.len - 1;
    while i > 0 && (buf[i] & 0xC0) == 0x80 { i -= 1; }
    buf.resize(i);
}

fn pop_utf8_char128(buf: u8[..128]&) {
    if buf.len == 0 { return; }
    var i = buf.len - 1;
    while i > 0 && (buf[i] & 0xC0) == 0x80 { i -= 1; }
    buf.resize(i);
}

fn pop_utf8_char512(buf: u8[..512]&) {
    if buf.len == 0 { return; }
    var i = buf.len - 1;
    while i > 0 && (buf[i] & 0xC0) == 0x80 { i -= 1; }
    buf.resize(i);
}

fn push_cp512_field(buf: u8[..512]&, cp: u32) {
    if cp < 32 || cp == 127 { return; }
    if cp < 0x80 {
        if buf.len + 1 <= 512 { buf.push(cp as! u8); }
    } else if cp < 0x800 {
        if buf.len + 2 <= 512 { buf.push((0xC0 | (cp >> 6)) as! u8); buf.push((0x80 | (cp & 0x3F)) as! u8); }
    } else if cp < 0x10000 {
        if buf.len + 3 <= 512 { buf.push((0xE0 | (cp >> 12)) as! u8); buf.push((0x80 | ((cp >> 6) & 0x3F)) as! u8); buf.push((0x80 | (cp & 0x3F)) as! u8); }
    } else if cp <= 0x10FFFF && buf.len + 4 <= 512 {
        buf.push((0xF0 | (cp >> 18)) as! u8); buf.push((0x80 | ((cp >> 12) & 0x3F)) as! u8);
        buf.push((0x80 | ((cp >> 6) & 0x3F)) as! u8); buf.push((0x80 | (cp & 0x3F)) as! u8);
    }
}

fn push_cp512(buf: u8[..2048]&, cp: u32) {
    if cp < 32 || cp == 127 { return; }
    if cp < 0x80 {
        if buf.len + 1 <= 2048 { buf.push(cp as! u8); }
    } else if cp < 0x800 {
        if buf.len + 2 <= 2048 {
            buf.push((0xC0 | (cp >> 6)) as! u8);
            buf.push((0x80 | (cp & 0x3F)) as! u8);
        }
    } else if cp < 0x10000 {
        if buf.len + 3 <= 2048 {
            buf.push((0xE0 | (cp >> 12)) as! u8);
            buf.push((0x80 | ((cp >> 6) & 0x3F)) as! u8);
            buf.push((0x80 | (cp & 0x3F)) as! u8);
        }
    } else if cp <= 0x10FFFF {
        if buf.len + 4 <= 2048 {
            buf.push((0xF0 | (cp >> 18)) as! u8);
            buf.push((0x80 | ((cp >> 12) & 0x3F)) as! u8);
            buf.push((0x80 | ((cp >> 6) & 0x3F)) as! u8);
            buf.push((0x80 | (cp & 0x3F)) as! u8);
        }
    }
}

fn push_cp128(buf: u8[..128]&, cp: u32) {
    if cp < 32 || cp == 127 { return; }
    if cp < 0x80 {
        if buf.len + 1 <= 128 { buf.push(cp as! u8); }
    } else if cp < 0x800 {
        if buf.len + 2 <= 128 {
            buf.push((0xC0 | (cp >> 6)) as! u8);
            buf.push((0x80 | (cp & 0x3F)) as! u8);
        }
    } else if cp < 0x10000 {
        if buf.len + 3 <= 128 {
            buf.push((0xE0 | (cp >> 12)) as! u8);
            buf.push((0x80 | ((cp >> 6) & 0x3F)) as! u8);
            buf.push((0x80 | (cp & 0x3F)) as! u8);
        }
    } else if cp <= 0x10FFFF {
        if buf.len + 4 <= 128 {
            buf.push((0xF0 | (cp >> 18)) as! u8);
            buf.push((0x80 | ((cp >> 12) & 0x3F)) as! u8);
            buf.push((0x80 | ((cp >> 6) & 0x3F)) as! u8);
            buf.push((0x80 | (cp & 0x3F)) as! u8);
        }
    }
}

fn bounds_contains_pt(b: kui_ui::Bounds, x: f32, y: f32) -> bool {
    return b.size.width > 1.0 && b.size.height > 1.0 &&
           x >= b.origin.x && x <= b.origin.x + b.size.width &&
           y >= b.origin.y && y <= b.origin.y + b.size.height;
}

fn scroll_terminal_pane(st: AppState&, tidx: i64, dy: f32) {
    if tidx < 0 || tidx >= st.term_sessions.len { return; }
    if st.term_sessions[tidx].alt_screen {
        // Forward wheel as Up/Down arrows in alternate-screen TUI apps (vim/less/htop)
        let up_seq = if st.term_sessions[tidx].decckm { "\x1bOA" } else { "\x1b[A" };
        let dn_seq = if st.term_sessions[tidx].decckm { "\x1bOB" } else { "\x1b[B" };
        if dy > 0.0 { let _ = terminal_pty::write_bytes(st.term_sessions[tidx], up_seq); }
        else if dy < 0.0 { let _ = terminal_pty::write_bytes(st.term_sessions[tidx], dn_seq); }
    } else {
        let d: i64 = if dy > 0.0 { 3 } else if dy < 0.0 { -3 } else { 0 };
        if d != 0 { terminal_pty::scroll_history(st.term_sessions[tidx], d); }
    }
}

fn can_link_names(st: const AppState&) -> bool {
    return !st.diff_mode && !st.merge_editor_mode && !st.webview_active && focused_editable(st) &&
        effective_lang_id(st, focused_file(st)) == ide_state::LANG_HTML;
}

fn start_linked_names(st: AppState&, now_ms: i64) {
    st.linked_names.active = false;
    if !can_link_names(st) { return; }
    st.active_input = INPUT_EDITOR;
    let idx = focused_file(st);
    let id = ensure_document_id(st, idx);
    let file = st.open_files[idx].name[..];
    let html = !ends_with(file, ".xml") && !ends_with(file, ".svg");
    st.linked_names = linked_editing::start(active_editor_buf_mut(st), html, id,
        st.open_files[idx].revision, st.active_editor_pane);
    if !st.linked_names.active {
        show_toast(st, if st.zh { "未找到可关联编辑的配对标签" } else { "No matching tag for linked editing" }, now_ms);
        return;
    }
    st.snippet_stops.clear();
    st.comp_open = false;
    cancel_cursor_requests(st);
}

fn linked_current(st: const AppState&) -> bool {
    if !st.linked_names.active || st.active_editor_pane != st.linked_names.pane || !can_link_names(st) { return false; }
    let idx = focused_file(st);
    return document_store::response_current(st.open_files[idx].document_id, st.open_files[idx].revision,
        st.linked_names.document_id, st.linked_names.revision);
}

fn edit_linked_names(st: AppState&, value: const u8[:], erase: i32) -> bool {
    if !linked_current(st) { st.linked_names.active = false; return false; }
    let old_width = st.linked_names.width;
    let buf .= active_editor_buf_mut(st);
    if !linked_editing::apply(buf, st.linked_names, value, erase) { return false; }
    if value.len != 0 || old_width != st.linked_names.width {
        mark_active_editor_dirty(st);
        st.linked_names.revision = st.open_files[focused_file(st)].revision;
    }
    ensure_cursor_visible(st);
    return true;
}

fn set_tab_focus_mode(st: AppState&, ui: kui_ui::Ui&, enabled: bool) {
    change_preference(st, preferences::TAB_FOCUS_MODE, enabled, 0);
    st.active_input = if focused_file(st) >= 0 { INPUT_EDITOR } else { INPUT_NONE };
    ui.clear_focus();
}

fn middle_scroll_allowed(st: const AppState&) -> bool {
    return st.middle_scroll && st.screen == kense_workspace::SCREEN_WORKSPACE && st.mode == kense_workspace::MODE_IDE &&
        st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len &&
        !st.open_files[st.active_file_idx].binary && !st.diff_mode && !st.merge_editor_mode &&
        !st.webview_active && !st.ref_peek_open && !st.sidebar_peek && !st.find_open &&
        st.settings_mode == ide_state::SETTINGS_CLOSED && st.ext_active_tab < 0 &&
        st.resize_target == RESIZE_NONE && !has_blocking_overlay(st);
}

fn update_middle_scroll(st: AppState&, ui: kui_ui::Ui&, now_ms: i64) {
    if !st.middle_scroll_active { return; }
    if !middle_scroll_allowed(st) || st.open_files[st.active_file_idx].document_id != st.middle_document_id {
        st.middle_scroll_active = false;
        return;
    }
    let dx = if st.editor_word_wrap { 0 } else { ide_state::middle_step(st.middle_dx) };
    let dy = ide_state::middle_step(st.middle_dy);
    // The last layout measured the visible page. Stop scheduling frames at its edges.
    let target_line = st.editor_scroll_line + dy;
    let target_x: f32 = st.editor_scroll_x + dx * 12;
    let next_line = if dy == 0 { st.editor_scroll_line } else if target_line < 0 { 0 } else if target_line > st.middle_max_line { st.middle_max_line } else { target_line };
    let next_x: f32 = if dx == 0 { st.editor_scroll_x } else { min(st.middle_max_x, max(0.0, target_x)) };
    if next_line == st.editor_scroll_line && next_x == st.editor_scroll_x { return; }
    ui.request_animation_frame();
    if now_ms < 0 || !ide_state::middle_tick_due(now_ms, st.middle_tick_ms) { return; }
    st.middle_tick_ms = now_ms;
    st.editor_last_scroll_ms = now_ms;
    st.editor_scroll_line = next_line;
    st.editor_scroll_x = next_x;
}

fn toggle_word_wrap(st: AppState&) {
    st.editor_word_wrap = !st.editor_word_wrap;
    st.prefs_dirty = true;
}

// Handle IDEA-specific bindings before conflicting workbench and editor
// defaults. Shared chords keep their existing focus-sensitive handlers.
fn idea_shortcut(st: AppState&, ui: kui_ui::Ui&, chord: const u8[:], now_ms: i64) -> bool {
    let mac = platform_adapter::is_macos();
    let editing = st.active_input == INPUT_EDITOR && focused_editable(st);
    if st.active_input == INPUT_TERMINAL && !shortcut_match::equivalent(chord, "Alt+F12") { return false; }
    for id in [ide_state::KCMD_QUICK_OPEN, ide_state::KCMD_CMD_PALETTE, ide_state::KCMD_GOTO_DEFINITION,
               ide_state::KCMD_TOGGLE_SIDEBAR, ide_state::KCMD_TOGGLE_TERMINAL, ide_state::KCMD_OPEN_SETTINGS,
               ide_state::KCMD_FIND_EDITOR, ide_state::KCMD_NAV_BACK, ide_state::KCMD_MOVE_LINE_UP] {
        let keys = shortcut_match::default_label(id, true, mac);
        let split = find(keys, " / ");
        let second = split >= 0 && shortcut_match::equivalent(chord, keys[split + 3..]);
        if !second && !shortcut_match::equivalent(chord, if split < 0 { keys } else { keys[0..split] }) { continue; }
        if is_cmd_overridden(st, id) { return true; }
        if id == ide_state::KCMD_FIND_EDITOR {
            if st.active_file_idx >= 0 { open_editor_find(st, second); }
        } else if id == ide_state::KCMD_NAV_BACK && second { nav_go_forward(st); }
        else if id == ide_state::KCMD_TOGGLE_SIDEBAR { activate_primary_view(st, kense_workspace::IDE_NAV_EXPLORER, true); }
        else if id == ide_state::KCMD_MOVE_LINE_UP {
            if editing {
                text_buffer::move_line_vertical(active_editor_buf_mut(st), if second { 1 } else { -1 });
                mark_active_editor_dirty(st);
                ensure_cursor_visible(st);
            }
        } else { let _ = dispatch_named_command(st, ui, id, now_ms); }
        return true;
    }
    if shortcut_match::equivalent(chord, if mac { "Cmd+L" } else { "Ctrl+G" }) {
        open_quick_pick(st, ide_state::QP_FILES, ":");
        return true;
    }
    if shortcut_match::equivalent(chord, if mac { "Alt+Cmd+O" } else { "Ctrl+Alt+Shift+N" }) {
        open_quick_pick(st, ide_state::QP_FILES, "#");
        if st.ws_symbols.len == 0 && st.folder_open { refresh_workspace_symbols(st); }
        request_lsp_ws_symbols(st, "");
        return true;
    }
    if !editing { return false; }
    if shortcut_match::equivalent(chord, "Shift+F6") { begin_rename_symbol(st, now_ms); return true; }
    if shortcut_match::equivalent(chord, "Alt+Return") { request_lsp_code_actions_at_cursor(st, now_ms); return true; }
    if shortcut_match::equivalent(chord, if mac { "Alt+Cmd+L" } else { "Ctrl+Alt+L" }) {
        format_active_document(st, now_ms);
        return true;
    }
    if shortcut_match::equivalent(chord, if mac { "Cmd+D" } else { "Ctrl+D" }) {
        text_buffer::duplicate_current_line(active_editor_buf_mut(st));
        mark_active_editor_dirty(st);
        ensure_cursor_visible(st);
        return true;
    }
    if shortcut_match::equivalent(chord, if mac { "Cmd+Backspace" } else { "Ctrl+Y" }) {
        if text_buffer::delete_current_line(active_editor_buf_mut(st)) {
            mark_active_editor_dirty(st);
            ensure_cursor_visible(st);
        }
        return true;
    }
    return false;
}

fn handle_keyboard(st: AppState&, ui: kui_ui::Ui&, now_ms: i64) {
    st.active_input = normalize_ide_input(st.active_input);
    var wrap_key = false;
    var wheel_mx: f32 = ui.mouse_pos.x;
    var wheel_my: f32 = ui.mouse_pos.y;
    for ev in ui.events {
        match ev.kind {
            MouseMove => {
                if st.ctx_kind != ide_state::CTX_NONE { st.ctx_keyboard = false; }
                wheel_mx = ev.x;
                wheel_my = ev.y;
                if st.middle_scroll_active {
                    st.middle_dx = (ev.x - st.middle_origin_x) as! i64;
                    st.middle_dy = (ev.y - st.middle_origin_y) as! i64;
                    if ide_state::middle_step(st.middle_dx) != 0 || ide_state::middle_step(st.middle_dy) != 0 {
                        st.middle_dragged = true;
                    }
                }
            },
            MouseDown => {
                st.shift_held = false;
                st.shift_tap_ms = -1;
                if st.active_input == INPUT_PRIMARY_LIST { st.active_input = INPUT_NONE; }
                st.linked_names.active = false;
                wheel_mx = ev.x;
                wheel_my = ev.y;
                if st.middle_scroll_active {
                    st.middle_scroll_active = false;
                } else if ev.button == 2 && middle_scroll_allowed(st) &&
                          bounds_contains_pt(ui.bounds_of(kui_ui::eid_hash("kense-ed-code-vp")), ev.x, ev.y) {
                    st.middle_scroll_active = true;
                    st.middle_dragged = false;
                    st.middle_origin_x = ev.x;
                    st.middle_origin_y = ev.y;
                    st.middle_document_id = st.open_files[st.active_file_idx].document_id;
                    st.middle_tick_ms = if now_ms > 0 { now_ms } else { 0 };
                    st.middle_dx = 0;
                    st.middle_dy = 0;
                }
            },
            MouseUp => {
                if ev.button == 2 && st.middle_dragged { st.middle_scroll_active = false; }
            },
            KeyUp => {
                let key = ui.event_key_name(ev);
                if st.shift_held && (key == "Left Shift" || key == "Right Shift") {
                    st.shift_held = false;
                    if st.idea_keymap && !has_blocking_overlay(st) && st.kb_recording_id < 0 &&
                       st.screen == kense_workspace::SCREEN_WORKSPACE && !is_cmd_overridden(st, ide_state::KCMD_QUICK_OPEN) {
                        if shortcut_match::double_shift(st.shift_tap_ms, now_ms) {
                            st.shift_tap_ms = -1;
                            open_quick_pick(st, ide_state::QP_FILES, "");
                        } else { st.shift_tap_ms = now_ms; }
                    }
                }
            },
            KeyDown => {
                wrap_key = false;
                let kname = ui.event_key_name(ev);
                st.shift_held = !ev.meta && !ev.ctrl && !ev.alt && (kname == "Left Shift" || kname == "Right Shift");
                if !st.shift_held { st.shift_tap_ms = -1; }
                if st.dialog_kind == ide_state::DIALOG_SHORTCUT_EXPORT {
                    export_key(st, kname, ev.meta || ev.ctrl, now_ms);
                    continue;
                }
                if st.ctx_kind != ide_state::CTX_NONE && st.dialog_kind == ide_state::DIALOG_NONE {
                    // KUI dispatch precedes this handler. Do not activate the opener again.
                    if ui.click_from_keyboard {
                        ui.clicked_eid = 0;
                        ui.key_press_eid = 0;
                        ui.click_from_keyboard = false;
                    }
                    if kname == "Escape" { close_context_menu(st); }
                    else if !st.ctx_confirm_req && (kname == "Up" || kname == "Down") {
                        st.ctx_keyboard = true;
                        st.ctx_sel = floating_menu::step(st.ctx_sel, kname == "Down");
                    } else if kname == "Return" {
                        if st.ctx_sel < 0 { st.ctx_sel = 0; }
                        st.ctx_confirm_req = true;
                    }
                    continue;
                }
                if st.linked_names.active {
                    if kname == "Escape" && linked_current(st) && st.active_input == INPUT_EDITOR && !has_blocking_overlay(st) {
                        st.linked_names.active = false;
                        text_buffer::clear_selection(active_editor_buf_mut(st));
                        continue;
                    }
                    let paste = (ev.meta || ev.ctrl) && (kname == "V" || kname == "v");
                    if (!paste && (ev.meta || ev.ctrl)) || kname == "Return" || kname == "Tab" ||
                       kname == "Up" || kname == "Down" || kname == "Home" || kname == "End" {
                        st.linked_names.active = false;
                    }
                }
                if st.middle_scroll_active {
                    st.middle_scroll_active = false;
                    if kname == "Escape" { continue; }
                }
                if st.screen == kense_workspace::SCREEN_SPLASH {
                    if kname == "Escape" || kname == "Return" || kname == "Space" {
                        skip_splash(st);
                        return;
                    }
                    continue;
                }
                if st.screen == kense_workspace::SCREEN_WELCOME {
                    if kname == "Return" || kname == "Space" {
                        enter_workspace(st);
                        return;
                    }
                    continue;
                }
                // Interactive Keyboard Shortcuts Recorder: capture next non-modifier key chord!
                if st.dialog_kind == ide_state::DIALOG_NONE && st.kb_recording_id >= 0 {
                    if kname == "Escape" {
                        st.kb_recording_id = -1;
                        continue;
                    }
                    if kname != "Left Shift" && kname != "Right Shift" && kname != "Left Ctrl" && kname != "Right Ctrl" &&
                       kname != "Left Alt" && kname != "Right Alt" && kname != "Left GUI" && kname != "Right GUI" {
                        var chord: u8[..32] = "";
                        format_chord(ev.meta, ev.ctrl, ev.alt, ev.shift, kname, chord);
                        let rec_id = st.kb_recording_id;
                        set_keybinding_override(st, rec_id, chord[..], now_ms);
                    }
                    continue;
                }
                // Live user Keybinding Overrides dispatch (supports modifiers AND F1..F12 keys!)
                let is_fkey = kname.len >= 2 && kname[0] == 'F' && kname[1] >= '1' && kname[1] <= '9';
                if st.dialog_kind == ide_state::DIALOG_NONE && st.keybinding_overrides.len > 0 && (ev.meta || ev.ctrl || ev.alt || is_fkey) {
                    var pressed_chord: u8[..32] = "";
                    format_chord(ev.meta, ev.ctrl, ev.alt, ev.shift, kname, pressed_chord);
                    var dispatched = false;
                    for ki in st.keybinding_overrides.len {
                        if shortcut_match::equivalent(st.keybinding_overrides[ki].key_str[..], pressed_chord[..]) {
                            let cid = st.keybinding_overrides[ki].cmd_id;
                            if dispatch_named_command(st, ui, cid, now_ms) {
                                dispatched = true;
                                break;
                            }
                        }
                    }
                    if dispatched { continue; }
                }
                // Modal Confirm Dialog keyboard trap (Escape cancels, Return confirms primary)
                if st.dialog_kind != ide_state::DIALOG_NONE {
                    if st.dialog_kind == ide_state::DIALOG_EXTENSION_INTERACTION {
                        if kname == "Escape" { respond_extension_interaction(st, false, -1, "", now_ms); }
                        else if kname == "Return" {
                            let idx = if st.ext_interaction_index >= 0 { st.ext_interaction_index } else if st.ext_interaction_items.len > 0 { 0 } else { -1 };
                            let val = if idx >= 0 && idx < st.ext_interaction_items.len { st.ext_interaction_items[idx][..] } else { st.ext_interaction_value[..] };
                            let accepted = !(st.ext_interaction_kind == 4 || st.ext_interaction_kind == 5) || val.len > 0;
                            respond_extension_interaction(st, accepted, idx, val, now_ms);
                        } else if kname == "Up" && st.ext_interaction_items.len > 0 {
                            st.ext_interaction_index = if st.ext_interaction_index <= 0 { 0 } else { st.ext_interaction_index - 1 };
                        } else if kname == "Down" && st.ext_interaction_items.len > 0 {
                            st.ext_interaction_index = if st.ext_interaction_index + 1 >= st.ext_interaction_items.len { st.ext_interaction_items.len - 1 } else { st.ext_interaction_index + 1 };
                        }
                    } else {
                        if kname == "Escape" { close_confirm_dialog(st); }
                        else if kname == "Return" { execute_confirm_dialog(st, true, now_ms); }
                    }
                    continue;
                }
                if ev.alt && !ev.meta && !ev.ctrl && !ev.shift && (kname == "Z" || kname == "z") &&
                   st.active_input == INPUT_EDITOR && focused_file(st) >= 0 && !has_blocking_overlay(st) {
                    toggle_word_wrap(st);
                    wrap_key = true;
                    continue;
                }
                // Unified QuickPick / Command Palette keyboard navigation (Up/Down/Return)
                if st.quick_open_visible {
                    if kname == "Up" {
                        st.palette_sel = if st.palette_sel > 0 { st.palette_sel - 1 } else { 0 };
                        continue;
                    }
                    if kname == "Down" {
                        if st.palette_sel < 9223372036854775807 { st.palette_sel += 1; }
                        continue;
                    }
                }
                // Suppress editing/navigation KeyDown while macOS CJK IME is composing or committing on this frame!
                if !ev.meta && !ev.ctrl && platform_adapter::ime_should_suppress_key() {
                    if kname == "Backspace" || kname == "Delete" || kname == "Return" || kname == "Escape" ||
                       kname == "Tab" || kname == "Space" || kname == "Left" || kname == "Right" || kname == "Up" || kname == "Down" {
                        continue;
                    }
                }
                if st.file_icon_picker_open && !st.quick_open_visible && !ev.meta && !ev.ctrl && !ev.alt {
                    if kname == "Up" || kname == "Down" || kname == "Return" || kname == "Enter" || kname == "Escape" {
                        // KUI may have also synthesized a click on the opener.
                        if ui.click_from_keyboard { ui.clicked_eid = 0; ui.click_from_keyboard = false; }
                        if kname == "Escape" || !current_file_icon_row(st) {
                            close_file_icon_picker(st);
                        } else if kname == "Return" || kname == "Enter" {
                            let _ = set_file_icon_theme(st, st.file_icon_focus_id[..], now_ms);
                        } else {
                            let row = file_icon_step(st.file_icon_focus, installed_icons::theme_count() + 2, kname == "Down");
                            focus_file_icon(st, row, now_ms);
                        }
                        continue;
                    }
                    if kname == "Tab" { close_file_icon_picker(st); }
                }
                if st.active_input == INPUT_PRIMARY_LIST && st.ide_sidebar && !has_blocking_overlay(st) &&
                   (ev.ctrl || ev.meta) && !ev.shift && !ev.alt {
                    if kname == "C" || kname == "c" {
                        var selected: u8[>..] = [];
                        if selected_list_text(st, selected) { let _ = platform_adapter::clipboard_set(selected[..]); }
                        continue;
                    }
                    if kname == "A" || kname == "a" {
                        if st.list_rows.len > 0 {
                            st.list_anchor = 0;
                            st.list_pos = st.list_rows.len - 1;
                            st.list_reveal = true;
                        }
                        continue;
                    }
                }
                if st.search_editor_open && !has_blocking_overlay(st) && (st.active_input == INPUT_IDE_SEARCH || st.active_input == INPUT_IDE_REPLACE) && !ev.alt {
                    if !ev.meta && !ev.ctrl && kname == "Tab" {
                        ui.clear_focus();
                        st.active_input = if st.active_input == INPUT_IDE_SEARCH { INPUT_IDE_REPLACE } else { INPUT_IDE_SEARCH };
                        continue;
                    }
                    if !ev.meta && !ev.ctrl && (kname == "Return" || kname == "Enter") {
                        // The text field handles Return. Ignore any corresponding
                        // synthesized click on the previously focused widget.
                        if ui.click_from_keyboard { ui.clicked_eid = 0; ui.click_from_keyboard = false; }
                        if st.active_input == INPUT_IDE_REPLACE { let _ = preview_search_changes(st, now_ms); }
                        else { run_ide_search(st); }
                        continue;
                    }
                    if (ev.meta || ev.ctrl) && (kname == "Z" || kname == "z") && !is_cmd_overridden(st, ide_state::KCMD_UNDO) {
                        if st.review_generation < 0 && st.batch_files.len > 0 && ev.shift == st.batch_undone {
                            let _ = replay_workspace_replace(st, now_ms);
                        }
                        continue;
                    }
                }
                if st.find_open && (st.active_input == INPUT_EDITOR_FIND || st.active_input == INPUT_EDITOR_REPLACE) {
                    if kname == "Tab" && !ev.meta && !ev.ctrl && !ev.alt {
                        let target = find_tab_target(st.active_input, st.find_replace_open, ev.shift);
                        if target != st.active_input { focus_find_field(st, target); continue; }
                    }
                    if (ev.meta || ev.ctrl) && !ev.alt && !ev.shift && kname == "Down" {
                        st.active_input = INPUT_EDITOR;
                        st.find_value_selected = false;
                        continue;
                    }
                    if (ev.meta || ev.ctrl) && !ev.alt && !ev.shift && (kname == "A" || kname == "a") {
                        focus_find_field(st, st.active_input);
                        continue;
                    }
                    if (ev.meta || ev.ctrl) && ev.alt && !ev.shift && kname == "Return" && st.find_replace_open {
                        editor_replace_all(st, now_ms);
                        continue;
                    }
                    if !ev.ctrl && !ev.meta && !ev.alt && kname == "Return" && ev.shift && st.active_input == INPUT_EDITOR_FIND {
                        editor_find_step(st, -1);
                        continue;
                    }
                }
                if !ev.ctrl && !ev.meta && !ev.alt && handle_list_key(st, ui, kname, ev.shift) { continue; }
                // KUI has already moved focus in its measured tab order.
                if ide_state::tab_leaves_editor(st.tab_focus_mode, kname == "Tab" && !ev.ctrl && !ev.meta && !ev.alt,
                   st.active_input == INPUT_EDITOR || st.active_input == INPUT_WORKBENCH, has_blocking_overlay(st)) {
                    st.active_input = if ui.is_focused(kui_ui::eid_hash("kense-ed-code-vp")) { INPUT_EDITOR } else { INPUT_WORKBENCH };
                    continue;
                }
                if kname == "Escape" && st.active_input == INPUT_WORKBENCH && !has_blocking_overlay(st) {
                    st.active_input = if focused_file(st) >= 0 { INPUT_EDITOR } else { INPUT_NONE };
                    ui.clear_focus();
                    continue;
                }
                // Hierarchical Escape dismissal stack (aligned with kstudio-rust)
                if kname == "Escape" {
                    let had_actions = st.code_action_request.seq > 0;
                    cancel_cursor_requests(st);
                    if had_actions { continue; }
                    if st.ctx_kind != ide_state::CTX_NONE { close_context_menu(st); }
                    else if st.rename_open { st.rename_open = false; st.active_input = INPUT_EDITOR; }
                    else if st.watch_input_open { st.watch_input_open = false; st.watch_input_buf.clear(); }
                    else if st.explorer_ctx_idx >= 0 { st.explorer_ctx_idx = -1; }
                    else if st.tab_ctx_idx >= 0 { st.tab_ctx_idx = -1; }
                    else if st.status_picker != 0 { st.status_picker = 0; }
                    else if st.color_picker_open { st.color_picker_open = false; }
                    else if st.comp_open { st.comp_open = false; clear_inline_completion(st); }
                    else if st.lsp_sig_open { st.lsp_sig_open = false; }
                    else if st.ref_peek_open { st.ref_peek_open = false; }
                    else if st.crumb_picker_open { st.crumb_picker_open = false; }
                    else if st.quick_open_visible { cancel_quick_pick(st); }
                    else if st.branch_picker_open { st.branch_picker_open = false; }
                    else if st.file_icon_picker_open { close_file_icon_picker(st); }
                    else if st.settings_mode == ide_state::SETTINGS_MODAL { st.settings_mode = ide_state::SETTINGS_CLOSED; }
                    else if st.manage_menu_open {
                        if st.manage_choice != 0 { st.manage_choice = 0; }
                        else { st.manage_menu_open = false; }
                    }
                    else if st.more_menu_open { st.more_menu_open = false; }
                    else if st.notif_open { st.notif_open = false; }
                    else if st.update_popover_open { st.update_popover_open = false; }
                    else if st.harness_menu_open { st.harness_menu_open = false; }
                    else if st.user_menu_open { st.user_menu_open = false; }
                    else if st.search_editor_open {
                        if st.review_generation >= 0 { discard_review(st); }
                        else { close_search_editor(st); }
                    }
                    else if st.find_open { st.find_open = false; st.active_input = INPUT_EDITOR; }
                    else if st.term_find_open { st.term_find_open = false; st.active_input = INPUT_TERMINAL; }
                    else if st.active_input == INPUT_TERMINAL && st.ide_bottom_panel &&
                            st.ide_bottom_tab == BOTTOM_TAB_TERMINAL &&
                            focused_term_idx(st) >= 0 && focused_term_idx(st) < st.term_sessions.len &&
                            (st.term_sessions[focused_term_idx(st)].alive || st.term_sessions[focused_term_idx(st)].alt_screen) {
                        // Forward Escape to PTY (essential for vim/less/fzf/htop!) instead of hiding bottom panel
                        let _ = terminal_pty::write_bytes(st.term_sessions[focused_term_idx(st)], "\x1b");
                    }
                    else if st.explorer_rename_idx >= 0 { st.explorer_rename_idx = -1; st.explorer_rename_buf.clear(); }
                    else if st.explorer_delete_idx >= 0 { st.explorer_delete_idx = -1; }
                    else if st.explorer_new_mode != 0 { st.explorer_new_mode = 0; st.explorer_new_name.clear(); }
                    else if st.sidebar_peek { st.sidebar_peek = false; st.sidebar_peek_leave_ms = 0; }
                    else if st.snippet_stops.len > 0 && st.active_input == INPUT_EDITOR { st.snippet_stops.clear(); }
                    else if st.ide_bottom_panel { st.ide_bottom_panel = false; }
                    continue;
                }
                if (ev.meta || ev.ctrl) && !ev.alt && (kname == "=" || kname == "+" ||
                   (!ev.shift && (kname == "0" || (kname == "-" && (ev.meta || st.idea_keymap))))) {
                    let direction: i32 = if kname == "0" { 0 } else if kname == "-" { -1 } else { 1 };
                    set_ui_scale(st, ide_state::scale_step(st.ui_scale_percent, direction));
                    ui.request_animation_frame();
                    continue;
                }
                if st.idea_keymap && !has_blocking_overlay(st) && (ev.meta || ev.ctrl || ev.alt || (is_fkey && ev.shift)) {
                    var pressed: u8[..32] = "";
                    format_chord(ev.meta, ev.ctrl, ev.alt, ev.shift, kname, pressed);
                    if idea_shortcut(st, ui, pressed[..], now_ms) { continue; }
                }
                // Live PTY Terminal key routing (targets focused_term_idx — works seamlessly in split terminal!)
                let fti = focused_term_idx(st);
                if st.active_input == INPUT_TERMINAL && st.mode == kense_workspace::MODE_IDE &&
                   st.ide_bottom_panel && st.ide_bottom_tab == BOTTOM_TAB_TERMINAL &&
                   fti >= 0 && fti < st.term_sessions.len {
                    if ev.meta && (kname == "F" || kname == "f") && !ev.shift {
                        st.term_find_open = true;
                        st.active_input = INPUT_TERM_FIND;
                        continue;
                    }
                    if ev.meta && (kname == "C" || kname == "c") {
                        var sel_txt: u8[>..] = [];
                        if terminal_pty::extract_selection(st.term_sessions[fti], sel_txt) {
                            let _ = platform_adapter::clipboard_set(sel_txt[..]);
                            st.term_sessions[fti].sel_active = false;
                            show_toast(st, if st.zh { "已复制终端选区" } else { "Copied terminal selection" }, now_ms);
                        }
                        continue;
                    }
                    if ev.meta && (kname == "V" || kname == "v") {
                        var clip: u8[>..] = [];
                        if platform_adapter::clipboard_get(clip) && clip.len > 0 {
                            if st.term_sessions[fti].bracketed_paste {
                                var wrapped: u8[>..] = [];
                                wrapped.append("\x1b[200~");
                                wrapped.append(clip[..]);
                                wrapped.append("\x1b[201~");
                                let _ = terminal_pty::write_bytes(st.term_sessions[fti], wrapped[..]);
                            } else {
                                let _ = terminal_pty::write_bytes(st.term_sessions[fti], clip[..]);
                            }
                        }
                        continue;
                    }
                    if ev.meta && (kname == "K" || kname == "k") {
                        terminal_pty::feed_bytes(st.term_sessions[fti], "\x1b[3J\x1b[2J\x1b[H");
                        continue;
                    }
                    if ev.ctrl && !ev.meta && kname.len == 1 {
                        let ch = kname[0];
                        if ch >= 'A' && ch <= 'Z' {
                            var cb: u8[1] = [ch - 'A' + 1];
                            let _ = terminal_pty::write_bytes(st.term_sessions[fti], cb[..]);
                            continue;
                        }
                        if ch >= 'a' && ch <= 'z' {
                            var cb: u8[1] = [ch - 'a' + 1];
                            let _ = terminal_pty::write_bytes(st.term_sessions[fti], cb[..]);
                            continue;
                        }
                    }
                    if ev.alt && !ev.meta && !ev.ctrl {
                        if kname == "Left" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1bb"); continue; }
                        if kname == "Right" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1bf"); continue; }
                    }
                    if !ev.meta && !ev.ctrl {
                        if kname == "Return" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\r"); continue; }
                        if kname == "Backspace" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x7f"); continue; }
                        if kname == "Delete" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1b[3~"); continue; }
                        if kname == "Tab" {
                            let _ = terminal_pty::write_bytes(st.term_sessions[fti], if ev.shift { "\x1b[Z" } else { "\t" });
                            continue;
                        }
                        if kname == "Up" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], if st.term_sessions[fti].decckm { "\x1bOA" } else { "\x1b[A" }); continue; }
                        if kname == "Down" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], if st.term_sessions[fti].decckm { "\x1bOB" } else { "\x1b[B" }); continue; }
                        if kname == "Right" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], if st.term_sessions[fti].decckm { "\x1bOC" } else { "\x1b[C" }); continue; }
                        if kname == "Left" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], if st.term_sessions[fti].decckm { "\x1bOD" } else { "\x1b[D" }); continue; }
                        if kname == "Home" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1b[H"); continue; }
                        if kname == "End" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1b[F"); continue; }
                        if kname == "PageUp" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1b[5~"); continue; }
                        if kname == "PageDown" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1b[6~"); continue; }
                        if kname == "F1" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1bOP"); continue; }
                        if kname == "F2" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1bOQ"); continue; }
                        if kname == "F3" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1bOR"); continue; }
                        if kname == "F4" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1bOS"); continue; }
                        if kname == "F5" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1b[15~"); continue; }
                        if kname == "F6" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1b[17~"); continue; }
                        if kname == "F7" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1b[18~"); continue; }
                        if kname == "F8" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1b[19~"); continue; }
                        if kname == "F9" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1b[20~"); continue; }
                        if kname == "F10" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1b[21~"); continue; }
                        if kname == "F11" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1b[23~"); continue; }
                        if kname == "F12" { let _ = terminal_pty::write_bytes(st.term_sessions[fti], "\x1b[24~"); continue; }
                    }
                }
                // IDE Navigation Back / Forward (Ctrl+- / Ctrl+Shift+-)
                if ev.ctrl && !ev.meta && kname == "-" {
                    if st.mode == kense_workspace::MODE_IDE && (ev.shift || !is_cmd_overridden(st, ide_state::KCMD_NAV_BACK)) {
                        if ev.shift { nav_go_forward(st); } else { nav_go_back(st); }
                    }
                    continue;
                }
                // kstudio-rust macOS global shortcuts
                if (ev.meta || ev.ctrl) && kname == "," {
                    if !is_cmd_overridden(st, ide_state::KCMD_OPEN_SETTINGS) {
                        open_settings(st, false);
                    }
                    continue;
                }
                if ev.ctrl && !ev.meta && kname == "`" {
                    if st.mode == kense_workspace::MODE_IDE {
                        if ev.shift {
                            let _ = open_new_terminal(st, now_ms);
                        } else if !is_cmd_overridden(st, ide_state::KCMD_TOGGLE_TERMINAL) {
                            let _ = dispatch_named_command(st, ui, ide_state::KCMD_TOGGLE_TERMINAL, now_ms);
                        }
                    }
                    continue;
                }
                if ev.ctrl && ev.shift && (kname == "G" || kname == "g") {
                    if st.mode == kense_workspace::MODE_IDE {
                        activate_primary_view(st, kense_workspace::IDE_NAV_SCM, false);
                    }
                    continue;
                }
                if (ev.meta || ev.ctrl) && ev.shift && (kname == "T" || kname == "t") {
                    if !is_cmd_overridden(st, ide_state::KCMD_TOGGLE_THEME) { toggle_theme(st, ui); }
                    continue;
                }
                if (ev.meta || ev.ctrl) && ev.shift && (kname == "E" || kname == "e") {
                    if st.mode == kense_workspace::MODE_IDE {
                        activate_primary_view(st, kense_workspace::IDE_NAV_EXPLORER, false);
                        list_focus(st, ui);
                    }
                    continue;
                }
                if (ev.meta || ev.ctrl) && ev.shift && (kname == "D" || kname == "d") {
                    if st.mode == kense_workspace::MODE_IDE { activate_primary_view(st, kense_workspace::IDE_NAV_DEBUG, false); }
                    continue;
                }
                if (ev.meta || ev.ctrl) && ev.shift && (kname == "X" || kname == "x") {
                    if st.mode == kense_workspace::MODE_IDE { activate_primary_view(st, kense_workspace::IDE_NAV_EXTENSIONS, false); }
                    continue;
                }
                if (ev.meta || ev.ctrl) && ev.shift && (kname == "M" || kname == "m") {
                    if st.mode == kense_workspace::MODE_IDE { st.ide_bottom_panel = true; st.ide_bottom_tab = BOTTOM_TAB_PROBLEMS; }
                    continue;
                }
                if (ev.meta || ev.ctrl) && ev.shift && (kname == "U" || kname == "u") {
                    if st.mode == kense_workspace::MODE_IDE { st.ide_bottom_panel = true; st.ide_bottom_tab = BOTTOM_TAB_OUTPUT; }
                    continue;
                }
                if (ev.meta || ev.ctrl) && ev.shift && (kname == "Y" || kname == "y") {
                    if st.mode == kense_workspace::MODE_IDE { st.ide_bottom_panel = true; st.ide_bottom_tab = BOTTOM_TAB_DEBUG_CONSOLE; st.active_input = INPUT_DEBUG_CONSOLE; }
                    continue;
                }
                if (ev.meta || ev.ctrl) && (kname == "F" || kname == "f") {
                    if st.mode == kense_workspace::MODE_IDE {
                        if ev.shift {
                            if !is_cmd_overridden(st, ide_state::KCMD_FIND_WORKSPACE) {
                                activate_primary_view(st, kense_workspace::IDE_NAV_SEARCH, false);
                            }
                        } else if st.active_file_idx >= 0 && !is_cmd_overridden(st, ide_state::KCMD_FIND_EDITOR) {
                            open_editor_find(st, ev.alt);
                        }
                    }
                    continue;
                }
                if (ev.meta || ev.ctrl) && kname == "\\" {
                    if st.mode == kense_workspace::MODE_IDE && !is_cmd_overridden(st, ide_state::KCMD_SPLIT_EDITOR) { toggle_split_editor(st); }
                    continue;
                }
                if (ev.meta || ev.ctrl) && (kname == "W" || kname == "w") {
                    if st.mode == kense_workspace::MODE_IDE {
                        if st.settings_mode == ide_state::SETTINGS_TAB {
                            st.settings_mode = ide_state::SETTINGS_CLOSED;
                        } else if st.ext_active_tab >= 0 {
                            st.ext_active_tab = -1;
                        } else if focused_file(st) >= 0 {
                            request_close_open_file(st, focused_file(st), now_ms);
                        }
                    }
                    continue;
                }
                if ev.ctrl && !ev.meta && (kname == "G" || kname == "g") {
                    if st.mode == kense_workspace::MODE_IDE {
                        open_quick_pick(st, ide_state::QP_FILES, ":");
                    }
                    continue;
                }
                if ev.meta && !ev.shift && !ev.ctrl && (kname == "Q" || kname == "q") {
                    request_window_close(st, now_ms);
                    if st.quit_confirmed { ui.quit_requested = true; }
                    continue;
                }
                if (ev.meta || ev.ctrl) && !ev.shift && !ev.alt && (kname == "O" || kname == "o") && platform_adapter::kense_os_surface() {
                    choose_folder_dialog(st, now_ms);
                    continue;
                }
                if (ev.meta || ev.ctrl) && (kname == "S" || kname == "s") {
                    if st.mode == kense_workspace::MODE_IDE && !is_cmd_overridden(st, ide_state::KCMD_SAVE_FILE) {
                        let _ = save_active_file(st, now_ms);
                    }
                    continue;
                }
                if (ev.meta || ev.ctrl) && (kname == "Z" || kname == "z") {
                    if st.active_input == INPUT_EDITOR && st.mode == kense_workspace::MODE_IDE && focused_editable(st) &&
                       (ev.shift || !is_cmd_overridden(st, ide_state::KCMD_UNDO)) {
                        let ebuf .= active_editor_buf_mut(st);
                        let ok = if ev.shift { text_buffer::redo(ebuf) } else { text_buffer::undo(ebuf) };
                        if ok { mark_active_editor_dirty(st); }
                    }
                    continue;
                }
                if (ev.meta || ev.ctrl) && (kname == "B" || kname == "b") {
                    if !ev.alt && is_cmd_overridden(st, ide_state::KCMD_TOGGLE_SIDEBAR) { continue; }
                    st.sidebar_peek = false;
                    st.sidebar_peek_leave_ms = 0;
                    if st.mode == kense_workspace::MODE_AGENTS {
                        st.agents_sidebar = !st.agents_sidebar;
                    } else {
                        activate_primary_view(st, st.ide_nav, true);
                    }
                    continue;
                }
                if (ev.meta || ev.ctrl) && (kname == "J" || kname == "j") {
                    if st.mode == kense_workspace::MODE_IDE && !is_cmd_overridden(st, ide_state::KCMD_TOGGLE_PANEL) {
                        st.ide_bottom_panel = !st.ide_bottom_panel;
                    }
                    continue;
                }
                if st.cmd_k_chord_ms > 0 && (now_ms - st.cmd_k_chord_ms) <= 1500 &&
                   st.mode == kense_workspace::MODE_IDE && st.active_file_idx >= 0 {
                    if kname == "I" || kname == "i" {
                        st.cmd_k_chord_ms = 0;
                        let ebuf .= active_editor_buf_mut(st);
                        request_lsp_hover_at(st, ebuf.cursor_line, ebuf.cursor_col);
                        continue;
                    }
                    if kname == "0" {
                        st.cmd_k_chord_ms = 0;
                        let ebuf .= active_editor_buf_mut(st);
                        text_buffer::fold_all(ebuf);
                        show_toast(st, if st.zh { "已折叠全部代码块" } else { "Folded all code blocks" }, now_ms);
                        continue;
                    }
                    if kname == "J" || kname == "j" {
                        st.cmd_k_chord_ms = 0;
                        let ebuf .= active_editor_buf_mut(st);
                        text_buffer::unfold_all(ebuf);
                        show_toast(st, if st.zh { "已展开全部代码块" } else { "Unfolded all code blocks" }, now_ms);
                        continue;
                    }
                }
                if (ev.meta || ev.ctrl) && !ev.shift && (kname == "T" || kname == "t") && st.mode == kense_workspace::MODE_IDE {
                    open_quick_pick(st, ide_state::QP_FILES, "#");
                    if st.ws_symbols.len == 0 && st.folder_open { refresh_workspace_symbols(st); }
                    request_lsp_ws_symbols(st, "");
                    continue;
                }
                if (ev.meta || ev.ctrl) && !ev.shift && (kname == "K" || kname == "k") &&
                   st.mode == kense_workspace::MODE_IDE && st.active_input == INPUT_EDITOR && st.active_file_idx >= 0 {
                    st.cmd_k_chord_ms = now_ms;
                    continue;
                }
                if (ev.meta || ev.ctrl) && (kname == "P" || kname == "p" || kname == "K" || kname == "k") {
                    let cid = if ev.shift || kname == "K" || kname == "k" { ide_state::KCMD_CMD_PALETTE } else { ide_state::KCMD_QUICK_OPEN };
                    if is_cmd_overridden(st, cid) { continue; }
                    if st.quick_open_visible {
                        cancel_quick_pick(st);
                    } else {
                        open_quick_pick(st, ide_state::QP_FILES, if ev.shift || kname == "K" || kname == "k" { ">" } else { "" });
                    }
                    continue;
                }
                if (ev.meta || ev.ctrl) && kname == "/" {
                    if st.mode == kense_workspace::MODE_IDE && st.active_input == INPUT_EDITOR && focused_editable(st) {
                        if ev.shift {
                            toggle_editor_comment(st, true);
                        } else if !is_cmd_overridden(st, ide_state::KCMD_TOGGLE_COMMENT) {
                            toggle_editor_comment(st, false);
                        }
                    } else {
                        st.model_idx = kense_workspace::next_model_index(st.model_idx);
                        st.prefs_dirty = true;
                        var msg: u8[>..] = [];
                        msg.append(if st.zh { "切换模型: " } else { "Switched model: " });
                        msg.append(kense_workspace::model_name(st.model_idx));
                        show_toast(st, msg[..], now_ms);
                    }
                    continue;
                }
                if ev.alt && ev.shift && !ev.ctrl && !ev.meta && (kname == "A" || kname == "a") &&
                   st.mode == kense_workspace::MODE_IDE && st.active_input == INPUT_EDITOR && focused_editable(st) {
                    toggle_editor_comment(st, true);
                    continue;
                }
                if (ev.meta || ev.ctrl) && (kname == "N" || kname == "n") {
                    if st.mode == kense_workspace::MODE_IDE {
                        open_new_untitled_file(st, now_ms);
                    } else {
                        start_new_session(st);
                    }
                    continue;
                }
                // Active code editor navigation, selection, clipboard, multi-cursor, code intel, auto-indent & line ops
                if st.active_input == INPUT_EDITOR && st.mode == kense_workspace::MODE_IDE && focused_editable(st) {
                    let ebuf .= active_editor_buf_mut(st);
                    if kname == "Tab" && st.snippet_stops.len > 0 && move_snippet_stop(st, ev.shift) {
                        st.comp_open = false;
                        continue;
                    }
                    // Autocomplete popup keyboard handling (Up/Down/Tab/Return)
                    if st.comp_open && st.comp_items.len > 0 {
                        if kname == "Up" {
                            st.comp_sel = ide_state::clamp_completion_idx(st.comp_sel - 1, st.comp_items.len);
                            continue;
                        }
                        if kname == "Down" {
                            st.comp_sel = ide_state::clamp_completion_idx(st.comp_sel + 1, st.comp_items.len);
                            continue;
                        }
                        if kname == "Return" && !st.accept_enter { st.comp_open = false; }
                        else if kname == "Tab" || kname == "Return" {
                            let _ = accept_completion(st);
                            continue;
                        }
                    }
                    if ev.ctrl && kname == "Space" {
                        trigger_autocomplete(st);
                        continue;
                    }
                    if kname == "F12" {
                        if ev.shift { let _ = peek_references_at_cursor(st, now_ms); }
                        else if !is_cmd_overridden(st, ide_state::KCMD_GOTO_DEFINITION) { let _ = goto_definition_at_cursor(st, now_ms); }
                        continue;
                    }
                    if kname == "F7" && st.diff_mode && st.diff_lines.len > 0 {
                        jump_diff_hunk(st, if ev.shift { -1 } else { 1 });
                        continue;
                    }
                    if kname == "F8" {
                        jump_next_problem(st, now_ms);
                        continue;
                    }
                    if kname == "F2" {
                        begin_rename_symbol(st, now_ms);
                        continue;
                    }
                    if (ev.meta || ev.ctrl) && kname == "." {
                        request_lsp_code_actions_at_cursor(st, now_ms);
                        continue;
                    }
                    if ev.alt && ev.shift && (kname == "F" || kname == "f") {
                        format_active_document(st, now_ms);
                        continue;
                    }
                    if kname == "F5" {
                        if ev.shift {
                            stop_live_debug(st, now_ms);
                        } else if st.dap_state == debug_state::DBG_PAUSED {
                            dap_cmd(st, async_worker::DREQ_CONTINUE);
                        } else if !debug_state::is_session_active(st.dap_state) {
                            start_live_debug(st, st.debug_config_idx, now_ms);
                        }
                        continue;
                    }
                    if kname == "F10" && st.dap_state == debug_state::DBG_PAUSED {
                        dap_cmd(st, async_worker::DREQ_NEXT);
                        continue;
                    }
                    if kname == "F11" && st.dap_state == debug_state::DBG_PAUSED {
                        if ev.shift { dap_cmd(st, async_worker::DREQ_STEP_OUT); }
                        else { dap_cmd(st, async_worker::DREQ_STEP_IN); }
                        continue;
                    }
                    if (ev.meta || ev.ctrl) && (kname == "D" || kname == "d") && !ev.shift {
                        let _ = text_buffer::add_next_occurrence(ebuf);
                        continue;
                    }
                    if (ev.meta || ev.ctrl) && ev.shift && (kname == "K" || kname == "k") {
                        if text_buffer::delete_current_line(ebuf) {
                            mark_active_editor_dirty(st);
                            ensure_cursor_visible(st);
                        }
                        continue;
                    }
                    if ev.alt && ev.shift && kname == "Down" {
                        text_buffer::duplicate_current_line(ebuf);
                        mark_active_editor_dirty(st);
                        ensure_cursor_visible(st);
                        continue;
                    }
                    if (ev.meta || ev.ctrl) && ev.alt && kname == "Up" {
                        text_buffer::add_extra_cursor(ebuf, ebuf.cursor_line - 1, ebuf.cursor_col);
                        continue;
                    }
                    if (ev.meta || ev.ctrl) && ev.alt && kname == "Down" {
                        text_buffer::add_extra_cursor(ebuf, ebuf.cursor_line + 1, ebuf.cursor_col);
                        continue;
                    }
                    if (ev.meta || ev.ctrl) && (kname == "A" || kname == "a") {
                        text_buffer::select_all(ebuf);
                        continue;
                    }
                    if (ev.meta || ev.ctrl) && (kname == "C" || kname == "c") {
                        var copied: u8[>..] = [];
                        text_buffer::copy_selection(ebuf, copied);
                        if copied.len > 0 {
                            record_clipboard_history(st, copied[..]);
                            let _ = platform_adapter::clipboard_set(copied[..]);
                        }
                        continue;
                    }
                    if (ev.meta || ev.ctrl) && (kname == "X" || kname == "x") {
                        var cut: u8[>..] = [];
                        if text_buffer::cut_selection_or_line(ebuf, cut) {
                            if cut.len > 0 {
                                record_clipboard_history(st, cut[..]);
                                let _ = platform_adapter::clipboard_set(cut[..]);
                            }
                            mark_active_editor_dirty(st);
                            ensure_cursor_visible(st);
                        }
                        continue;
                    }
                    if (ev.meta || ev.ctrl) && (kname == "V" || kname == "v") {
                        if ev.shift && st.clipboard_history.len > 0 {
                            let hidx = if st.clipboard_history.len > 1 { 1 } else { 0 };
                            let _ = paste_clipboard_history(st, hidx);
                            continue;
                        }
                        var pasted: u8[>..] = [];
                        if platform_adapter::clipboard_get(pasted) && pasted.len > 0 {
                            if edit_linked_names(st, pasted[..], 0) { continue; }
                            if st.reindent_paste { text_buffer::paste_indented(ebuf, pasted[..]); }
                            else { text_buffer::paste_text(ebuf, pasted[..]); }
                            mark_active_editor_dirty(st);
                            ensure_cursor_visible(st);
                        }
                        continue;
                    }
                    if ev.alt && kname == "Up" {
                        if !is_cmd_overridden(st, ide_state::KCMD_MOVE_LINE_UP) {
                            text_buffer::move_line_vertical(ebuf, -1);
                            mark_active_editor_dirty(st);
                            ensure_cursor_visible(st);
                        }
                        continue;
                    }
                    if ev.alt && kname == "Down" {
                        text_buffer::move_line_vertical(ebuf, 1);
                        mark_active_editor_dirty(st);
                        ensure_cursor_visible(st);
                        continue;
                    }
                    if ev.alt && ev.ctrl && kname == "Left" { text_buffer::move_word_part(ebuf, -1, ev.shift); continue; }
                    if ev.alt && ev.ctrl && kname == "Right" { text_buffer::move_word_part(ebuf, 1, ev.shift); continue; }
                    if ev.alt && kname == "Left" { text_buffer::move_word(ebuf, -1, ev.shift); continue; }
                    if ev.alt && kname == "Right" { text_buffer::move_word(ebuf, 1, ev.shift); continue; }
                    if (ev.ctrl || ev.meta) && (kname == "T" || kname == "t") {
                        if text_buffer::transpose_characters(ebuf) {
                            mark_active_editor_dirty(st);
                            ensure_cursor_visible(st);
                        }
                        continue;
                    }
                    if (ev.meta && kname == "Left") || kname == "Home" { text_buffer::move_line_edge(ebuf, false, ev.shift); ensure_cursor_visible(st); continue; }
                    if (ev.meta && kname == "Right") || kname == "End" { text_buffer::move_line_edge(ebuf, true, ev.shift); ensure_cursor_visible(st); continue; }
                    if kname == "PageUp" {
                        text_buffer::move_cursor_ext(ebuf, -20, 0, ev.shift);
                        ensure_cursor_visible(st);
                        continue;
                    }
                    if kname == "PageDown" {
                        text_buffer::move_cursor_ext(ebuf, 20, 0, ev.shift);
                        ensure_cursor_visible(st);
                        continue;
                    }
                    if kname == "Up" { text_buffer::move_cursor_ext(ebuf, -1, 0, ev.shift); ensure_cursor_visible(st); continue; }
                    if kname == "Down" { text_buffer::move_cursor_ext(ebuf, 1, 0, ev.shift); ensure_cursor_visible(st); continue; }
                    if kname == "Left" { text_buffer::move_cursor_ext(ebuf, 0, -1, ev.shift); ensure_cursor_visible(st); continue; }
                    if kname == "Right" { text_buffer::move_cursor_ext(ebuf, 0, 1, ev.shift); ensure_cursor_visible(st); continue; }
                    if kname == "Return" {
                        let rule = editing_rule(st, focused_file(st));
                        text_buffer::insert_newline_auto_indent(ebuf, editor_policy::width(rule.tab_size, ide_state::clamp_tab_size(st.editor_tab_size)),
                            editor_policy::resolve(rule.insert_spaces, st.insert_spaces), editor_policy::resolve(rule.auto_indent, st.auto_indent));
                        mark_active_editor_dirty(st);
                        ensure_cursor_visible(st);
                        continue;
                    }
                    if kname == "Backspace" {
                        if edit_linked_names(st, "", -1) { continue; }
                        if !text_buffer::delete_selection(ebuf) {
                            text_buffer::backspace(ebuf, editor_policy::resolve(editing_rule(st, focused_file(st)).delete_pairs, st.delete_pairs));
                        }
                        mark_active_editor_dirty(st);
                        ensure_cursor_visible(st);
                        continue;
                    }
                    if kname == "Delete" {
                        if edit_linked_names(st, "", 1) { continue; }
                        text_buffer::delete_forward(ebuf);
                        mark_active_editor_dirty(st);
                        continue;
                    }
                    if kname == "Tab" {
                        let rule = editing_rule(st, focused_file(st));
                        let ts = editor_policy::width(rule.tab_size, ide_state::clamp_tab_size(st.editor_tab_size));
                        let spaces = editor_policy::resolve(rule.insert_spaces, st.insert_spaces);
                        if ev.shift || (ebuf.has_sel && ebuf.sel_anchor_line != ebuf.cursor_line) {
                            if text_buffer::indent_lines(ebuf, ts, spaces, ev.shift) {
                                mark_active_editor_dirty(st);
                                ensure_cursor_visible(st);
                            }
                        } else if !editor_policy::resolve(rule.expand_snippets, st.expand_snippets) || !try_expand_snippet_at_cursor(st) {
                            text_buffer::begin_undo_group(ebuf);
                            let _ = text_buffer::delete_selection(ebuf);
                            for _ in text_buffer::indent_width(ts, spaces) {
                                text_buffer::insert_codepoint(ebuf, if spaces { ' ' } else { '\t' });
                            }
                            text_buffer::end_undo_group(ebuf);
                            mark_active_editor_dirty(st);
                        }
                        continue;
                    }
                }
                if st.active_input == INPUT_AGENTS_PROMPT || st.active_input == INPUT_IDE_PROMPT {
                    if (ev.meta || ev.ctrl) && (kname == "V" || kname == "v") {
                        var clip: u8[>..] = [];
                        if platform_adapter::clipboard_get(clip) && clip.len > 0 {
                            if st.active_input == INPUT_AGENTS_PROMPT {
                                let rem = 2048 - st.agents_prompt.len;
                                let take = if clip.len > rem { rem } else { clip.len };
                                if take > 0 { st.agents_prompt.append(clip[0..take]); }
                            } else {
                                let rem = 2048 - st.ide_prompt.len;
                                let take = if clip.len > rem { rem } else { clip.len };
                                if take > 0 { st.ide_prompt.append(clip[0..take]); }
                            }
                        }
                        continue;
                    }
                    if (ev.meta || ev.ctrl) && (kname == "C" || kname == "c") {
                        if st.active_input == INPUT_AGENTS_PROMPT && st.agents_prompt.len > 0 {
                            let _ = platform_adapter::clipboard_set(st.agents_prompt[..]);
                        } else if st.active_input == INPUT_IDE_PROMPT && st.ide_prompt.len > 0 {
                            let _ = platform_adapter::clipboard_set(st.ide_prompt[..]);
                        }
                        continue;
                    }
                    if kname == "Return" && ev.shift {
                        if st.active_input == INPUT_AGENTS_PROMPT && st.agents_prompt.len < 2047 {
                            st.agents_prompt.push('\n');
                        } else if st.active_input == INPUT_IDE_PROMPT && st.ide_prompt.len < 2047 {
                            st.ide_prompt.push('\n');
                        }
                        continue;
                    }
                }
                if kname == "Backspace" {
                    if st.active_input == INPUT_AGENTS_PROMPT {
                        pop_utf8_char(st.agents_prompt);
                    } else if st.active_input == INPUT_IDE_PROMPT {
                        pop_utf8_char(st.ide_prompt);
                    } else if st.active_input == INPUT_QUICK_SEARCH {
                        pop_utf8_char128(st.quick_search);
                        st.picker_path_overflow = false;
                        reset_picker_selection(st);
                        if st.qp_mode == ide_state::QP_FILES && st.quick_search.len >= 2 && st.quick_search[0] == '?' {
                            run_workspace_search(st, st.quick_search[1..st.quick_search.len]);
                        }
                    } else if st.active_input == INPUT_IDE_SEARCH {
                        pop_utf8_char128(st.search_query);
                        run_ide_search(st);
                    } else if st.active_input == INPUT_IDE_REPLACE {
                        pop_utf8_char128(st.search_replace);
                    } else if st.active_input == INPUT_SEARCH_INCLUDE {
                        pop_utf8_char128(st.search_include);
                        run_ide_search(st);
                    } else if st.active_input == INPUT_SEARCH_EXCLUDE {
                        pop_utf8_char128(st.search_exclude);
                        run_ide_search(st);
                    } else if st.active_input == INPUT_SCM_COMMIT {
                        pop_utf8_char(st.scm_commit_msg);
                    } else if st.active_input == INPUT_SETTINGS_SEARCH {
                        pop_utf8_char128(st.settings_search);
                    } else if st.active_input == INPUT_EDITOR_FIND {
                        if st.find_value_selected { st.find_query.clear(); } else { pop_utf8_char128(st.find_query); }
                        st.find_value_selected = false;
                        refresh_editor_find(st);
                    } else if st.active_input == INPUT_EDITOR_REPLACE {
                        if st.find_value_selected { st.find_replace.clear(); } else { pop_utf8_char128(st.find_replace); }
                        st.find_value_selected = false;
                    } else if st.active_input == INPUT_DEBUG_CONSOLE {
                        pop_utf8_char128(st.debug_console_input);
                    } else if st.active_input == INPUT_EXPLORER_NEW {
                        pop_utf8_char128(st.explorer_new_name);
                    } else if st.active_input == INPUT_EXT_SEARCH {
                        pop_utf8_char128(st.ext_search);
                        schedule_openvsx_search(st, now_ms);
                    } else if st.active_input == INPUT_PROB_FILTER {
                        pop_utf8_char128(st.problems_filter);
                    } else if st.active_input == INPUT_EXPLORER_RENAME {
                        pop_utf8_char(st.explorer_rename_buf);
                    } else if st.active_input == INPUT_BRANCH_NEW {
                        if st.new_branch_name.len > 0 { st.new_branch_name.resize(st.new_branch_name.len - 1); }
                    } else if st.active_input == INPUT_TERM_FIND {
                        pop_utf8_char128(st.term_find_query);
                        refresh_term_find(st);
                    } else if st.active_input == INPUT_EXPLORER_FILTER {
                        pop_utf8_char128(st.explorer_filter);
                    } else if st.active_input == INPUT_RENAME_SYM {
                        if st.rename_buf.len > 0 { st.rename_buf.resize(st.rename_buf.len - 1); }
                    } else if st.active_input == INPUT_WATCH_EXPR {
                        pop_utf8_char128(st.watch_input_buf);
                    } else if st.active_input == INPUT_OUTPUT_FILTER {
                        pop_utf8_char128(st.output_filter);
                    } else if st.active_input == INPUT_AGENTS_SEARCH {
                        pop_utf8_char128(st.agents_search_query);
                    } else if st.active_input == INPUT_EXTENSION_INTERACTION {
                        pop_utf8_char512(st.ext_interaction_value);
                    }
                } else if kname == "Up" && st.active_input == INPUT_IDE_SEARCH && st.search_history.len > 0 {
                    st.search_hist_idx = if st.search_hist_idx <= 0 { st.search_history.len - 1 } else { st.search_hist_idx - 1 };
                    st.search_query.clear();
                    st.search_query.append(st.search_history[st.search_hist_idx][..]);
                    run_ide_search(st);
                } else if kname == "Down" && st.active_input == INPUT_IDE_SEARCH && st.search_history.len > 0 {
                    st.search_hist_idx = if st.search_hist_idx < 0 || st.search_hist_idx + 1 >= st.search_history.len { 0 } else { st.search_hist_idx + 1 };
                    st.search_query.clear();
                    st.search_query.append(st.search_history[st.search_hist_idx][..]);
                    run_ide_search(st);
                } else if kname == "Up" && st.active_input == INPUT_EDITOR_FIND && st.find_history.len > 0 {
                    st.find_hist_idx = if st.find_hist_idx <= 0 || st.find_hist_idx > st.find_history.len { st.find_history.len - 1 } else { st.find_hist_idx - 1 };
                    st.find_query.clear();
                    st.find_query.append(st.find_history[st.find_hist_idx][..]);
                    st.find_value_selected = false;
                    refresh_editor_find(st);
                } else if kname == "Down" && st.active_input == INPUT_EDITOR_FIND && st.find_history.len > 0 {
                    st.find_hist_idx = if st.find_hist_idx < 0 || st.find_hist_idx + 1 >= st.find_history.len { 0 } else { st.find_hist_idx + 1 };
                    st.find_query.clear();
                    st.find_query.append(st.find_history[st.find_hist_idx][..]);
                    st.find_value_selected = false;
                    refresh_editor_find(st);
                } else if kname == "Up" && st.active_input == INPUT_EDITOR_REPLACE && st.replace_history.len > 0 {
                    st.replace_hist_idx = if st.replace_hist_idx <= 0 || st.replace_hist_idx > st.replace_history.len { st.replace_history.len - 1 } else { st.replace_hist_idx - 1 };
                    st.find_replace.clear();
                    st.find_replace.append(st.replace_history[st.replace_hist_idx][..]);
                    st.find_value_selected = false;
                } else if kname == "Down" && st.active_input == INPUT_EDITOR_REPLACE && st.replace_history.len > 0 {
                    st.replace_hist_idx = if st.replace_hist_idx < 0 || st.replace_hist_idx + 1 >= st.replace_history.len { 0 } else { st.replace_hist_idx + 1 };
                    st.find_replace.clear();
                    st.find_replace.append(st.replace_history[st.replace_hist_idx][..]);
                    st.find_value_selected = false;
                } else if kname == "Return" && ev.shift && st.active_input == INPUT_SCM_COMMIT {
                    if st.scm_commit_msg.len < 2048 { st.scm_commit_msg.push('\n'); }
                } else if kname == "Return" && !ev.shift {
                    if st.active_input == INPUT_AGENTS_PROMPT {
                        submit_prompt(st, false, now_ms);
                    } else if st.active_input == INPUT_IDE_PROMPT {
                        submit_prompt(st, true, now_ms);
                    } else if st.active_input == INPUT_QUICK_SEARCH {
                        if st.qp_mode == ide_state::QP_FILES && st.quick_search.len >= 2 && st.quick_search[0] == ':' {
                            let ln, ok = parse_int(trim(st.quick_search[1..st.quick_search.len]));
                            if ok && goto_focused_line(st, ln, true) {
                                st.quick_open_visible = false;
                                st.active_input = INPUT_EDITOR;
                            }
                        } else if st.qp_mode == ide_state::QP_FILES && st.quick_search.len >= 2 && st.quick_search[0] == '?' {
                            run_workspace_search(st, st.quick_search[1..st.quick_search.len]);
                            st.qp_confirm_req = true;
                        } else {
                            st.qp_confirm_req = true;
                        }
                    } else if st.active_input == INPUT_RENAME_SYM {
                        commit_rename_symbol(st, now_ms);
                    } else if st.active_input == INPUT_WATCH_EXPR {
                        let expr = trim(st.watch_input_buf[..]);
                        if expr.len > 0 && st.debug_watches.len < 16 {
                            var w = ide_state::WatchExpr { .. };
                            let n = if expr.len > 96 { 96 } else { expr.len };
                            w.expr.append(expr[0..n]);
                            w.value.append("<not available>");
                            st.debug_watches.push(w);
                            if st.dap_state == debug_state::DBG_PAUSED {
                                dap_refresh_watches(st);
                            }
                        }
                        st.watch_input_buf.clear();
                        st.watch_input_open = false;
                    } else if st.active_input == INPUT_IDE_SEARCH || st.active_input == INPUT_SEARCH_INCLUDE || st.active_input == INPUT_SEARCH_EXCLUDE {
                        run_ide_search(st);
                    } else if st.active_input == INPUT_EDITOR_FIND {
                        editor_find_step(st, 1);
                    } else if st.active_input == INPUT_EDITOR_REPLACE {
                        editor_replace_one(st);
                    } else if st.active_input == INPUT_DEBUG_CONSOLE {
                        run_debug_console_cmd(st, now_ms);
                    } else if st.active_input == INPUT_EXPLORER_NEW {
                        create_explorer_item(st, now_ms);
                    } else if st.active_input == INPUT_EXPLORER_RENAME {
                        commit_explorer_rename(st, now_ms);
                    } else if st.active_input == INPUT_BRANCH_NEW {
                        if st.new_branch_name.len > 0 {
                            var nb: u8[..64] = "";
                            nb.append(st.new_branch_name[..]);
                            checkout_branch(st, nb[..], true, now_ms);
                        }
                    } else if st.active_input == INPUT_TERM_FIND {
                        step_term_find(st, -1);
                    } else if st.active_input == INPUT_EXT_SEARCH {
                        st.ext_search_pending = false;
                        request_openvsx_query(st, 1);
                    } else if st.active_input == INPUT_SCM_COMMIT && (ev.meta || ev.ctrl) {
                        if st.scm_commit_msg.len > 0 {
                            request_git_action(st, async_worker::GIT_ACT_COMMIT, "", st.scm_commit_msg[..], now_ms);
                        }
                    }
                }
            },
            TextInput => {
                if wrap_key || (st.ctx_kind != ide_state::CTX_NONE && st.dialog_kind == ide_state::DIALOG_NONE) { continue; }
                if st.dialog_kind == ide_state::DIALOG_SHORTCUT_EXPORT {
                    if st.export_dir.len > 0 { continue; }
                    var inserted: u8[..512] = "";
                    push_cp512_field(inserted, ev.codepoint);
                    if inserted.len > 0 {
                        export_edit(st, if st.export_selected { 0 } else { st.export_cursor },
                            if st.export_selected { st.export_path.len } else { st.export_cursor }, inserted[..]);
                    }
                    continue;
                }
                if st.screen != kense_workspace::SCREEN_WORKSPACE { continue; }
                let fti_in = focused_term_idx(st);
                if st.active_input == INPUT_TERMINAL && st.mode == kense_workspace::MODE_IDE &&
                   st.ide_bottom_panel && st.ide_bottom_tab == BOTTOM_TAB_TERMINAL &&
                   fti_in >= 0 && fti_in < st.term_sessions.len {
                    var tb: u8[..8] = "";
                    if ev.codepoint >= 32 && ev.codepoint < 0x80 {
                        tb.push(ev.codepoint as! u8);
                    } else if ev.codepoint >= 0x80 && ev.codepoint < 0x800 {
                        tb.push((0xC0 | (ev.codepoint >> 6)) as! u8);
                        tb.push((0x80 | (ev.codepoint & 0x3F)) as! u8);
                    } else if ev.codepoint >= 0x800 && ev.codepoint < 0x10000 {
                        tb.push((0xE0 | (ev.codepoint >> 12)) as! u8);
                        tb.push((0x80 | ((ev.codepoint >> 6) & 0x3F)) as! u8);
                        tb.push((0x80 | (ev.codepoint & 0x3F)) as! u8);
                    } else if ev.codepoint >= 0x10000 && ev.codepoint <= 0x10FFFF {
                        tb.push((0xF0 | (ev.codepoint >> 18)) as! u8);
                        tb.push((0x80 | ((ev.codepoint >> 12) & 0x3F)) as! u8);
                        tb.push((0x80 | ((ev.codepoint >> 6) & 0x3F)) as! u8);
                        tb.push((0x80 | (ev.codepoint & 0x3F)) as! u8);
                    }
                    if tb.len > 0 { let _ = terminal_pty::write_bytes(st.term_sessions[fti_in], tb[..]); }
                    continue;
                }
                if st.active_input == INPUT_NONE && st.active_file_idx >= 0 {
                    st.active_input = INPUT_EDITOR;
                }
                if st.active_input == INPUT_EDITOR && st.mode == kense_workspace::MODE_IDE && focused_editable(st) {
                    let ebuf .= active_editor_buf_mut(st);
                    if st.linked_names.active {
                        var bytes: u8[..128] = "";
                        push_cp128(bytes, ev.codepoint);
                        if bytes.len > 0 && edit_linked_names(st, bytes[..], 0) { continue; }
                    }
                    let rule = editing_rule(st, focused_file(st));
                    text_buffer::insert_codepoint_smart(ebuf, ev.codepoint, editor_policy::resolve(rule.bracket_pairs, st.bracket_pairs), editor_policy::resolve(rule.quote_pairs, st.quote_pairs), editor_policy::resolve(rule.skip_closing, st.skip_closing));
                    mark_active_editor_dirty(st);
                    ensure_cursor_visible(st);
                    if editor_policy::resolve(rule.trigger_suggest, st.trigger_suggest) && (ev.codepoint == '.' || ev.codepoint == ':') {
                        trigger_autocomplete(st);
                    } else if editor_policy::resolve(rule.parameter_hints, st.parameter_hints) && (ev.codepoint == '(' || ev.codepoint == ',') {
                        st.comp_open = false;
                        request_cursor_feature(st, async_worker::LREQ_SIGNATURE);
                    } else if ev.codepoint == ')' {
                        st.lsp_sig_open = false;
                    } else if st.comp_open {
                        if ev.codepoint < 128 && ide_state::is_word_byte(ev.codepoint as! u8) {
                            trigger_autocomplete(st);
                        } else {
                            st.comp_open = false;
                        }
                    }
                } else if st.active_input == INPUT_AGENTS_PROMPT {
                    push_cp512(st.agents_prompt, ev.codepoint);
                } else if st.active_input == INPUT_IDE_PROMPT {
                    push_cp512(st.ide_prompt, ev.codepoint);
                } else if st.active_input == INPUT_QUICK_SEARCH {
                    let previous_size = st.quick_search.len;
                    push_cp128(st.quick_search, ev.codepoint);
                    if (st.qp_mode == ide_state::QP_OPEN_PATH || st.qp_mode == ide_state::QP_SAVE_PATH) &&
                       ev.codepoint >= 32 && ev.codepoint != 127 && st.quick_search.len == previous_size {
                        st.picker_path_overflow = true;
                    }
                    reset_picker_selection(st);
                    if st.qp_mode == ide_state::QP_FILES && st.quick_search.len >= 3 && st.quick_search[0] == '?' {
                        run_workspace_search(st, st.quick_search[1..st.quick_search.len]);
                    }
                } else if st.active_input == INPUT_IDE_SEARCH {
                    push_cp128(st.search_query, ev.codepoint);
                    run_ide_search(st);
                } else if st.active_input == INPUT_IDE_REPLACE {
                    push_cp128(st.search_replace, ev.codepoint);
                } else if st.active_input == INPUT_SEARCH_INCLUDE {
                    push_cp128(st.search_include, ev.codepoint);
                    run_ide_search(st);
                } else if st.active_input == INPUT_SEARCH_EXCLUDE {
                    push_cp128(st.search_exclude, ev.codepoint);
                    run_ide_search(st);
                } else if st.active_input == INPUT_SCM_COMMIT {
                    let before = st.scm_commit_msg.len;
                    push_cp512(st.scm_commit_msg, ev.codepoint);
                    if st.scm_commit_msg.len == before && ev.codepoint >= 32 {
                        show_toast(st, if st.zh { "提交说明上限为 2048 字节" } else { "Commit message limit is 2048 bytes" }, now_ms);
                    }
                } else if st.active_input == INPUT_RENAME_SYM {
                    if ev.codepoint >= 33 && ev.codepoint < 127 && st.rename_buf.len < 94 {
                        st.rename_buf.push(ev.codepoint as! u8);
                    }
                } else if st.active_input == INPUT_WATCH_EXPR {
                    push_cp128(st.watch_input_buf, ev.codepoint);
                } else if st.active_input == INPUT_OUTPUT_FILTER {
                    push_cp128(st.output_filter, ev.codepoint);
                } else if st.active_input == INPUT_AGENTS_SEARCH {
                    push_cp128(st.agents_search_query, ev.codepoint);
                } else if st.active_input == INPUT_SETTINGS_SEARCH {
                    push_cp128(st.settings_search, ev.codepoint);
                } else if st.active_input == INPUT_EDITOR_FIND {
                    if st.find_value_selected { st.find_query.clear(); st.find_value_selected = false; }
                    push_cp128(st.find_query, ev.codepoint);
                    refresh_editor_find(st);
                } else if st.active_input == INPUT_EDITOR_REPLACE {
                    if st.find_value_selected { st.find_replace.clear(); st.find_value_selected = false; }
                    push_cp128(st.find_replace, ev.codepoint);
                } else if st.active_input == INPUT_DEBUG_CONSOLE {
                    push_cp128(st.debug_console_input, ev.codepoint);
                } else if st.active_input == INPUT_EXPLORER_NEW {
                    push_cp128(st.explorer_new_name, ev.codepoint);
                } else if st.active_input == INPUT_EXT_SEARCH {
                    push_cp128(st.ext_search, ev.codepoint);
                    schedule_openvsx_search(st, now_ms);
                } else if st.active_input == INPUT_PROB_FILTER {
                    push_cp128(st.problems_filter, ev.codepoint);
                } else if st.active_input == INPUT_EXPLORER_RENAME {
                    push_cp512(st.explorer_rename_buf, ev.codepoint);
                } else if st.active_input == INPUT_BRANCH_NEW {
                    if ev.codepoint >= 33 && ev.codepoint < 127 && st.new_branch_name.len < 63 {
                        st.new_branch_name.push(ev.codepoint as! u8);
                    }
                } else if st.active_input == INPUT_TERM_FIND {
                    push_cp128(st.term_find_query, ev.codepoint);
                    refresh_term_find(st);
                } else if st.active_input == INPUT_EXPLORER_FILTER {
                    push_cp128(st.explorer_filter, ev.codepoint);
                } else if st.active_input == INPUT_EXTENSION_INTERACTION {
                    push_cp512_field(st.ext_interaction_value, ev.codepoint);
                }
            },
            MouseWheel => {
                st.middle_scroll_active = false;
                if st.screen == kense_workspace::SCREEN_WORKSPACE && st.mode == kense_workspace::MODE_IDE {
                    // Never scroll editor/terminal underneath open overlays, modals, or non-code tabs
                    let blocked_by_overlay =
                        st.ctx_kind != ide_state::CTX_NONE ||
                        st.dialog_kind != ide_state::DIALOG_NONE ||
                        st.quick_open_visible ||
                        st.customize_layout_open ||
                        st.manage_menu_open ||
                        st.notif_open ||
                        st.settings_mode != ide_state::SETTINGS_CLOSED ||
                        st.ext_active_tab >= 0 ||
                        st.comp_open ||
                        st.crumb_picker_open ||
                        st.ref_peek_open;
                    if blocked_by_overlay { continue; }

                    let px: f32 = if ev.x > 0.0 || ev.y > 0.0 { ev.x } else { wheel_mx };
                    let py: f32 = if ev.x > 0.0 || ev.y > 0.0 { ev.y } else { wheel_my };

                    // 1. Hover-Peek Sidebar or Primary Sidebar: let their own scroll container handle it (zero bleed into editor!)
                    let b_peek  = ui.bounds_of(kui_ui::eid_hash("kense-ide-peek-sb"));
                    let b_sb    = ui.bounds_of(kui_ui::eid_hash("kense-ide-primary-sb"));
                    if (st.sidebar_peek && !st.ide_sidebar && bounds_contains_pt(b_peek, px, py)) ||
                       (st.ide_sidebar && bounds_contains_pt(b_sb, px, py)) {
                        continue;
                    }

                    // 2. Bottom Panel: scroll hovered terminal pane directly (even if editor has keyboard focus); block bleed on Problems/Output/Debug
                    let b_bot = ui.bounds_of(kui_ui::eid_hash("kense-ide-bottom-panel"));
                    if st.ide_bottom_panel && bounds_contains_pt(b_bot, px, py) {
                        if st.ide_bottom_tab == BOTTOM_TAB_TERMINAL {
                            let b_t2 = ui.bounds_of(kui_ui::eid_hash("kense-ide-term-body2"));
                            let b_t1 = ui.bounds_of(kui_ui::eid_hash("kense-ide-term-body"));
                            if st.term_split && st.term_split_idx >= 0 && bounds_contains_pt(b_t2, px, py) {
                                scroll_terminal_pane(st, st.term_split_idx, ev.dy);
                            } else if st.active_term_idx >= 0 && bounds_contains_pt(b_t1, px, py) {
                                scroll_terminal_pane(st, st.active_term_idx, ev.dy);
                            }
                        }
                        continue;
                    }

                    // 3. Diff Viewport: only scroll when pointer is inside the diff viewport
                    let b_diff = ui.bounds_of(kui_ui::eid_hash("kense-ed-diff-vp"));
                    if st.diff_mode && st.diff_lines.len > 0 && bounds_contains_pt(b_diff, px, py) {
                        let step: i64 = if ev.dy > 0.0 { -3 } else if ev.dy < 0.0 { 3 } else { 0 };
                        if step != 0 {
                            st.diff_scroll_line = text_buffer::clamp_scroll_top(st.diff_scroll_line + step, st.diff_lines.len, 28);
                        }
                        continue;
                    }

                    if st.grid_group_count >= 3 {
                        let step = if ev.dy > 0.0 { -3 } else if ev.dy < 0.0 { 3 } else { 0 };
                        if bounds_contains_pt(ui.bounds_of(kui_ui::eid_hash("kense-ed-grid-g3")), px, py) {
                            st.grid_scroll3 = text_buffer::clamp_scroll_top(st.grid_scroll3 + step, st.grid_buf3.lines.len, 1);
                            continue;
                        }
                        if bounds_contains_pt(ui.bounds_of(kui_ui::eid_hash("kense-ed-grid-g4")), px, py) {
                            st.grid_scroll4 = text_buffer::clamp_scroll_top(st.grid_scroll4 + step, st.grid_buf4.lines.len, 1);
                            continue;
                        }
                    }
                    // 4. Split Editor Pane: scroll hovered split pane independently
                    let b_sp = ui.bounds_of(kui_ui::eid_hash("kense-ide-sp-focus"));
                    if st.split_editor && st.active_file_idx >= 0 && bounds_contains_pt(b_sp, px, py) {
                        if ev.shift && !st.editor_word_wrap {
                            let hstep: f32 = if ev.dy > 0.0 { -36.0 } else if ev.dy < 0.0 { 36.0 } else { -ev.dx * 24.0 };
                            st.split_scroll_x = if st.split_scroll_x + hstep < 0.0 { 0.0 } else { st.split_scroll_x + hstep };
                        } else {
                            let step = if ev.dy > 0.0 { -3 } else if ev.dy < 0.0 { 3 } else { 0 };
                            if step != 0 {
                                st.split_scroll_line = text_buffer::clamp_scroll_top(st.split_scroll_line + step, st.split_buf.lines.len, 1);
                            }
                        }
                        continue;
                    }

                    // 5. Main Code Editor Pane (gutter + code + minimap): only scroll when pointer is actually over the editor!
                    let b_ed_main = ui.bounds_of(kui_ui::eid_hash("kense-ed-main-pane"));
                    let b_ed_vp   = ui.bounds_of(kui_ui::eid_hash("kense-ed-code-vp"));
                    if st.active_file_idx >= 0 && (bounds_contains_pt(b_ed_main, px, py) || bounds_contains_pt(b_ed_vp, px, py)) {
                        if ev.shift && !st.editor_word_wrap {
                            let hstep: f32 = if ev.dy > 0.0 { -36.0 } else if ev.dy < 0.0 { 36.0 } else { -ev.dx * 24.0 };
                            st.editor_scroll_x = if st.editor_scroll_x + hstep < 0.0 { 0.0 } else { st.editor_scroll_x + hstep };
                        } else {
                            let step = if ev.dy > 0.0 { -3 } else if ev.dy < 0.0 { 3 } else { 0 };
                            if step != 0 {
                                st.editor_scroll_line = text_buffer::clamp_scroll_top(st.editor_scroll_line + step, st.editor_buf.lines.len, 1);
                            }
                        }
                    }
                }
            },
            _ => {},
        }
    }
    update_middle_scroll(st, ui, now_ms);
    platform_adapter::ime_clear_frame_flag();
}

// ============================================================================
// M1 / M2 / M3 / M4 Controller Orchestrators
// ============================================================================

fn sync_active_doc_to_exthost(st: AppState&, event_name: const u8[:]) {
    if !workspace_can_run(st) { return; }
    if st.headless_mode || !st.workers.started { return; }
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len { return; }
    var any_js = false;
    for i in st.extensions.len {
        if st.extensions[i].installed && st.extensions[i].enabled && st.extensions[i].has_main_js {
            any_js = true;
            if st.extensions[i].activation_ms < 0 {
                let ws = if st.folder_open && st.folder_path.len > 0 { st.folder_path[..] } else { "." };
                st.ext_host_seq += 1;
                let _ = async_worker::send_ext_activate(st.workers, st.ext_host_seq, ws, st.extensions[i].dir_path[..], st.extensions[i].id[..]);
            }
        }
    }
    if !any_js { return; }
    let f = st.open_files[st.active_file_idx];
    let lname = document_language(st, st.active_file_idx, false);
    var full_text: u8[>..] = [];
    text_buffer::serialize_text(st.editor_buf, full_text);
    st.ext_sync_seq += 1;
    let _ = async_worker::send_ext_sync_doc(
        st.workers, st.ext_sync_seq, event_name, f.full_path[..], lname,
        full_text[..], st.editor_buf.cursor_line, st.editor_buf.cursor_col,
    );
}

fn has_blocking_overlay(st: const AppState&) -> bool {
    return st.quick_open_visible ||
           st.ctx_kind != ide_state::CTX_NONE ||
           st.dialog_kind != ide_state::DIALOG_NONE ||
           st.manage_menu_open ||
           st.more_menu_open ||
           st.branch_picker_open ||
           st.notif_open ||
           st.update_popover_open ||
           st.harness_menu_open ||
           st.user_menu_open ||
           st.crumb_picker_open ||
           st.settings_mode == ide_state::SETTINGS_MODAL ||
           st.comp_open ||
           st.lsp_code_actions_open ||
           st.rename_open;
}

fn open_webview_panel_html(st: AppState&, id: const u8[:], title: const u8[:],
                           html: const u8[:], root_dir: const u8[:] = "", is_view: bool = false) {
    st.webview_active = true;
    st.webview_is_view = is_view;
    webview_macos::cpy32(st.webview_id, id);
    exthost_bridge::cpy96(st.webview_title, title);
    exthost_bridge::cpy64(st.webview_view_type, "kstudio.webview");
    cpy256(st.webview_root_dir, root_dir);
    st.webview_html.clear();
    if html.len > 0 { st.webview_html.append(html); }
    st.webview_dirty_load = true;
    st.diff_mode = false;
    st.merge_editor_mode = false;
}

fn open_markdown_preview(st: AppState&, now_ms: i64) {
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len { return; }
    var md: u8[>..] = [];
    text_buffer::serialize_text(st.editor_buf, md);
    var html: u8[>..] = [];
    webview_macos::markdown_to_html(md[..], st.dark, html);
    var title: u8[..96] = "Preview ";
    let fnm = st.open_files[st.active_file_idx].name[..];
    let n = if fnm.len > 80 { 80 } else { fnm.len };
    if n > 0 { title.append(fnm[0..n]); }
    open_webview_panel_html(st, "md_preview", title[..], html[..], st.folder_path[..], false);
    show_toast(st, if st.zh { "已打开原生 Markdown Webview 预览" } else { "Opened live Markdown Webview preview" }, now_ms);
}

fn open_pdf_preview(st: AppState&, now_ms: i64) {
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len { return; }
    let tab = st.open_files[st.active_file_idx];
    if !pdf_preview::is_pdf_path(tab.name[..]) { return; }
    var rel: u8[>..] = [];
    if !pdf_preview::relative_path(st.folder_path[..], tab.full_path[..], rel) ||
       !webview_macos::ensure_server(st.webview_host) {
        show_toast(st, if st.zh { "无法安全预览 PDF" } else { "Cannot safely preview this PDF" }, now_ms);
        return;
    }
    var url: u8[>..] = [];
    url.append("http://127.0.0.1:"); format(url, st.webview_host.srv_port);
    url.append("/res/"); url.append(st.webview_host.srv_token[..]); url.push('/'); url.append(rel[..]);
    var html: u8[>..] = [];
    if !pdf_preview::build_html(url[..], tab.name[..], html) {
        show_toast(st, if st.zh { "无法生成 PDF 预览" } else { "Cannot build PDF preview" }, now_ms);
        return;
    }
    open_webview_panel_html(st, "pdf_preview", tab.name[..], html[..], st.folder_path[..], false);
    show_toast(st, if st.zh { "已打开 PDF 预览" } else { "Opened PDF preview" }, now_ms);
}

fn close_webview_panel(st: AppState&) {
    st.webview_active = false;
    st.webview_dirty_load = false;
}

fn sync_native_webview_frame(st: AppState&, ns_win: u64, win_h: i32) {
    if st.webview_active && st.webview_dirty_load {
        st.webview_dirty_load = false;
        let _ = webview_macos::load_html(st.webview_host, ns_win, st.webview_id[..], st.webview_html[..], st.webview_root_dir[..]);
    }
    webview_macos::sync_frame(
        st.webview_host, ns_win, win_h,
        st.webview_active,
        st.mode == kense_workspace::MODE_IDE && st.screen == kense_workspace::SCREEN_WORKSPACE,
        has_blocking_overlay(st),
        st.webview_rect_x, st.webview_rect_y, st.webview_rect_w, st.webview_rect_h,
    );
}

// --- M3 Multi-Group EditorGrid Orchestration ---

fn load_buf_for_file_idx(st: AppState&, fidx: i64, dst: text_buffer::TextBuffer&) {
    if fidx < 0 || fidx >= st.open_files.len { text_buffer::load_text(dst, ""); return; }
    if fidx == st.active_file_idx {
        let _ = text_buffer::clone_buffer(st.editor_buf, dst);
    } else {
        read_document(st, fidx, dst);
    }
}

fn grid_sync_groups(st: AppState&) {
    if st.active_file_idx >= 0 {
        let _ = editor_grid::group_open_file(st.grid_groups[0], st.active_file_idx as! i32, false, false, false);
    }
    if st.grid_group_count >= 2 && st.split_file_idx >= 0 {
        let _ = editor_grid::group_open_file(st.grid_groups[1], st.split_file_idx as! i32, false, false, false);
    }
    if st.grid_group_count >= 3 && st.grid_file_idx3 >= 0 {
        let _ = editor_grid::group_open_file(st.grid_groups[2], st.grid_file_idx3 as! i32, false, false, false);
    }
    if st.grid_group_count >= 4 && st.grid_file_idx4 >= 0 {
        let _ = editor_grid::group_open_file(st.grid_groups[3], st.grid_file_idx4 as! i32, false, false, false);
    }
}

// Snapshot hidden editors while pane_file can still address their buffers.
// A stale grid_file_idx must never be reused when expanding the grid later.
fn collapse_lower_panes(st: AppState&, now_ms: i64) -> bool {
    if st.grid_group_count <= 2 { return true; }
    stash_split_editor_buffer(st);
    for p in 2..4 {
        let idx = pane_file(st, p as! i32);
        if idx < 0 || idx >= st.open_files.len { continue; }
        let shared = idx == st.active_file_idx || idx == st.split_file_idx;
        let stored = document_store::find_document(st.snapshots[..], st.open_files[idx].document_id) >= 0;
        if !document_store::can_hide_pane(file_dirty(st, idx), shared, stored) {
            show_toast(st, if st.zh { "无法保留未保存的编辑，已取消切换分屏" } else { "Could not retain edits. Layout unchanged." }, now_ms);
            return false;
        }
    }
    st.grid_file_idx3 = -1;
    st.grid_file_idx4 = -1;
    return true;
}

fn grid_split_right(st: AppState&, now_ms: i64) {
    if !collapse_lower_panes(st, now_ms) { return; }
    if !st.split_editor {
        toggle_split_editor(st);
    }
    st.grid_layout = editor_grid::SPLIT_HORIZ;
    st.grid_group_count = 2;
    st.grid_active_group = 1;
    st.active_editor_pane = 1;
    grid_sync_groups(st);
    show_toast(st, if st.zh { "已向右分屏 (2 组)" } else { "Split editor right (2 groups)" }, now_ms);
}

fn grid_split_down(st: AppState&, now_ms: i64) {
    if !collapse_lower_panes(st, now_ms) { return; }
    if !st.split_editor {
        toggle_split_editor(st);
    }
    st.grid_layout = editor_grid::SPLIT_VERT;
    st.grid_group_count = 2;
    st.grid_active_group = 1;
    st.active_editor_pane = 1;
    grid_sync_groups(st);
    show_toast(st, if st.zh { "已向下分屏 (2 组)" } else { "Split editor down (2 groups)" }, now_ms);
}

fn grid_split_2x2(st: AppState&, now_ms: i64) {
    if !st.split_editor { toggle_split_editor(st); }
    st.grid_layout = editor_grid::SPLIT_GRID_2X2;
    st.grid_group_count = 4;
    if st.open_files.len > 0 {
        stash_split_editor_buffer(st);
        st.grid_file_idx3 = -1;
        st.grid_file_idx4 = -1;
        st.grid_scroll3 = 0;
        st.grid_scroll4 = 0;
        for i in st.open_files.len {
            if i == st.active_file_idx || i == st.split_file_idx { continue; }
            if st.grid_file_idx3 < 0 { st.grid_file_idx3 = i; }
            else { st.grid_file_idx4 = i; break; }
        }
        if st.grid_file_idx3 < 0 { st.grid_file_idx3 = st.active_file_idx; }
        if st.grid_file_idx4 < 0 { st.grid_file_idx4 = st.split_file_idx; }
        load_buf_for_file_idx(st, st.grid_file_idx3, st.grid_buf3);
        load_buf_for_file_idx(st, st.grid_file_idx4, st.grid_buf4);
    }
    grid_sync_groups(st);
    show_toast(st, if st.zh { "已切换 2×2 四组网格分屏" } else { "Switched to 2x2 Editor Grid (4 groups)" }, now_ms);
}

fn grid_close_active_group(st: AppState&) {
    if st.grid_group_count <= 1 {
        st.split_editor = false;
        st.grid_layout = editor_grid::SPLIT_NONE;
        st.grid_active_group = 0;
        st.active_editor_pane = 0;
        return;
    }
    if st.grid_group_count > 2 {
        if !collapse_lower_panes(st, time::monotonic_ns() / 1000000) { return; }
        st.grid_group_count = 2;
        st.grid_layout = editor_grid::SPLIT_HORIZ;
        st.grid_active_group = editor_grid::clamp_active_group(st.grid_active_group, 2) as! i32;
    } else if st.split_editor {
        toggle_split_editor(st);
    }
    st.active_editor_pane = st.grid_active_group;
}

fn grid_focus_group(st: AppState&, idx: i32) {
    let g = editor_grid::clamp_active_group(idx, st.grid_group_count) as! i32;
    st.grid_active_group = g;
    st.active_editor_pane = g;
    st.active_input = INPUT_EDITOR;
}

fn grid_move_tab_next_group(st: AppState&, now_ms: i64) {
    if st.open_files.len == 0 || st.active_file_idx < 0 { return; }
    if !st.split_editor { grid_split_right(st, now_ms); }
    stash_split_editor_buffer(st);
    st.split_file_idx = st.active_file_idx;
    load_buf_for_file_idx(st, st.split_file_idx, st.split_buf);
    st.grid_active_group = 1;
    st.active_editor_pane = 1;
    grid_sync_groups(st);
    show_toast(st, if st.zh { "已移动标签页至下一编辑器组" } else { "Moved tab to next editor group" }, now_ms);
}

// Recompute live diff hunks directly against HEAD when editing the right pane of Editable Diff
fn recompute_live_diff(st: AppState&) {
    if !st.folder_open || st.diff_rel_path.len == 0 || st.active_file_idx < 0 { return; }
    // Persist in-memory edits to a quick diff via `git diff --no-index` or update in-place lines
    var cur_text: u8[>..] = [];
    text_buffer::serialize_text(st.editor_buf, cur_text);
    // Recompute clean line-by-line delta against HEAD content
    var head_text: u8[>..] = [];
    var rc: i32 = -1;
    var spec: u8[..280] = "HEAD:";
    let rlim = if st.diff_rel_path.len > 260 { 260 } else { st.diff_rel_path.len };
    spec.append(st.diff_rel_path[0..rlim]);
    let ok = git_ops::run_git(git_root(st), "show", spec[..], "", "", "", head_text, rc) && rc == 0;
    if !ok { return; }
    // Build unified diff lines cleanly from head_text vs st.editor_buf
    var old_lines: u8[..256][>..] = [];
    var p0: i64 = 0;
    while p0 < head_text.len && old_lines.len < 2000 {
        var pe = p0;
        while pe < head_text.len && head_text[pe] != '\n' { pe += 1; }
        var row: u8[..256] = "";
        let rn = if pe - p0 > 256 { 256 } else { pe - p0 };
        if rn > 0 { row.append(head_text[p0..(p0 + rn)]); }
        old_lines.push(row);
        p0 = if pe < head_text.len { pe + 1 } else { head_text.len };
    }
    st.diff_lines.clear();
    var h = ide_state::DiffLine { kind: ide_state::DIFF_HUNK, old_line: 1, new_line: 1, .. };
    h.text.append("@@ Live Editable Diff (HEAD <-> Working Buffer) @@");
    st.diff_lines.push(h);
    let max_n = if old_lines.len > st.editor_buf.lines.len { old_lines.len } else { st.editor_buf.lines.len };
    for li in max_n {
        let has_o = li < old_lines.len;
        let has_n = li < st.editor_buf.lines.len;
        if has_o && has_n && old_lines[li][..] == text_buffer::line_text(st.editor_buf, li) {
            var dl = ide_state::DiffLine { kind: ide_state::DIFF_CTX, old_line: li + 1, new_line: li + 1, .. };
            dl.text.push(' ');
            let tn = if old_lines[li].len > 254 { 254 } else { old_lines[li].len };
            if tn > 0 { dl.text.append(old_lines[li][0..tn]); }
            st.diff_lines.push(dl);
        } else {
            if has_o {
                var dl = ide_state::DiffLine { kind: ide_state::DIFF_DEL, old_line: li + 1, new_line: 0, .. };
                dl.text.push('-');
                let tn = if old_lines[li].len > 254 { 254 } else { old_lines[li].len };
                if tn > 0 { dl.text.append(old_lines[li][0..tn]); }
                st.diff_lines.push(dl);
            }
            if has_n {
                var dl = ide_state::DiffLine { kind: ide_state::DIFF_ADD, old_line: 0, new_line: li + 1, .. };
                dl.text.push('+');
                let txt = text_buffer::line_text(st.editor_buf, li);
                let tn = if txt.len > 254 { 254 } else { txt.len };
                if tn > 0 { dl.text.append(txt[0..tn]); }
                st.diff_lines.push(dl);
            }
        }
    }
}

fn open_merge_editor(st: AppState&, now_ms: i64) {
    if st.active_file_idx < 0 || st.active_file_idx >= st.open_files.len { return; }
    st.merge_editor_mode = true;
    st.diff_mode = false;
    st.webview_active = false;
    show_toast(st, if st.zh { "已打开 3-Way 合并编辑器" } else { "Opened 3-Way Merge Editor" }, now_ms);
}

// --- M4 Testing Explorer, Context-Key When Evaluator, Tasks UI & Multi-Repo Git ---

fn discover_workspace_tests(st: AppState&) {
    st.test_discovered = true;
    if !st.folder_open || st.folder_path.len == 0 {
        st.test_items.clear();
        st.test_framework = test_runner::FRAMEWORK_NONE;
        return;
    }
    st.test_framework = test_runner::discover_tests(st.folder_path[..], st.test_items);
}

fn run_workspace_tests(st: AppState&, item_idx: i32, now_ms: i64) {
    if !allow_project_command(st, now_ms) { return; }
    if !st.folder_open || st.folder_path.len == 0 { return; }
    if !st.test_discovered { discover_workspace_tests(st); }
    if st.test_framework == test_runner::FRAMEWORK_NONE {
        show_toast(st, if st.zh { "当前工作区未检测到测试框架" } else { "No test framework detected" }, now_ms);
        return;
    }
    var target_fp: u8[..256] = "";
    if item_idx >= 0 && item_idx < st.test_items.len {
        cpy256(target_fp, st.test_items[item_idx].file_path[..]);
        st.test_items[item_idx].status = testing_state::TEST_RUNNING;
        for ti in st.test_items.len {
            if st.test_items[ti].parent_idx == item_idx {
                st.test_items[ti].status = testing_state::TEST_RUNNING;
            }
        }
    } else {
        for ti in st.test_items.len {
            st.test_items[ti].status = testing_state::TEST_RUNNING;
        }
    }
    st.test_running = true;
    st.test_run_seq += 1;
    if st.workers.started && !st.headless_mode {
        let _ = async_worker::send_test_run(st.workers, st.test_run_seq, st.test_framework, item_idx, target_fp[..], st.folder_path[..]);
    } else {
        var out_log: u8[>..] = [];
        var elapsed: i64 = 0;
        let ok = test_runner::run_test_target(st.folder_path[..], st.test_framework, target_fp[..], out_log, elapsed);
        st.test_running = false;
        st.test_last_elapsed_ms = elapsed;
        st.test_last_output.clear();
        if out_log.len > 0 { st.test_last_output.append(out_log[..]); }
        let nst = if ok { testing_state::TEST_PASSED } else { testing_state::TEST_FAILED };
        if item_idx >= 0 && item_idx < st.test_items.len {
            st.test_items[item_idx].status = nst;
            st.test_items[item_idx].duration_ms = elapsed;
        } else {
            for ti in st.test_items.len { st.test_items[ti].status = nst; st.test_items[ti].duration_ms = elapsed; }
        }
    }
    show_toast(st, if st.zh { "正在运行测试..." } else { "Running tests..." }, now_ms);
}

fn eval_when_context(st: const AppState&, expr: const u8[:]) -> bool
{
    if expr.len == 0 { return true; }
    let idx = focused_file(st);
    let valid = idx >= 0 && idx < st.open_files.len;
    var ctx = context_key::WorkbenchContext {
        editor_text_focus: st.active_input == INPUT_EDITOR && valid,
        terminal_focus: st.active_input == INPUT_TERMINAL,
        in_debug_mode: debug_state::is_session_active(st.dap_state),
        sidebar_visible: st.ide_sidebar,
        bottom_visible: st.ide_bottom_panel,
        diff_active: st.diff_mode,
        webview_active: st.webview_active,
        has_open_editor: valid,
        editor_has_sel: valid && focused_selection(st),
        ..
    };
    if valid {
        let ln = document_language(st, idx, false);
        if ln.len <= 256 { ctx.editor_lang_id.append(ln); }
        let full = st.open_files[idx].full_path[..];
        let path = if full.len > 0 { full } else { st.open_files[idx].name[..] };
        let parts = file_icons::split_path(path);
        let suffix_start = file_icons::suffix_start(parts.name[..]);
        if suffix_start > 0 && parts.name[suffix_start - 1] == '.' {
            let ext_start = suffix_start - 1;
            let ext_len = if parts.name.len - ext_start > 16 { 16 } else { parts.name.len - ext_start };
            ctx.resource_ext.append(parts.name[ext_start..ext_start + ext_len]);
        }
    }
    return context_key::eval_when(ctx, expr);
}

fn focused_selection(st: const AppState&) -> bool {
    if st.split_editor {
        if st.active_editor_pane == 1 { return text_buffer::has_non_empty_selection(st.split_buf); }
        if st.active_editor_pane == 2 { return text_buffer::has_non_empty_selection(st.grid_buf3); }
        if st.active_editor_pane == 3 { return text_buffer::has_non_empty_selection(st.grid_buf4); }
    }
    return text_buffer::has_non_empty_selection(st.editor_buf);
}

fn run_workspace_task_idx(st: AppState&, task_idx: i32, now_ms: i64) -> bool {
    if task_idx < 0 || task_idx >= st.workspace_tasks.len {
        show_toast(st, if st.zh { "找不到所选任务" } else { "Selected task unavailable." }, now_ms);
        return false;
    }
    let t = st.workspace_tasks[task_idx];
    // Commands can change while the palette is open, even within one mtime tick.
    // Do not launch a stale command, a replacement command or a reused index.
    tasks_runner::discover_tasks(st.folder_path[..], st.workspace_tasks);
    var found = false;
    for i in st.workspace_tasks.len {
        let candidate = st.workspace_tasks[i];
        if tasks_runner::task_selection_current(t.source[..] == candidate.source[..], t.label[..] == candidate.label[..],
            t.command_too_long == candidate.command_too_long && t.command[..] == candidate.command[..],
            t.invalid_options == candidate.invalid_options && t.cwd[..] == candidate.cwd[..]) {
            found = true;
            break;
        }
    }
    if !found {
        show_toast(st, if st.zh { "任务配置已更改，请重新选择" } else { "Task configuration changed. Select the task again." }, now_ms);
        return false;
    }
    if t.command_too_long {
        show_toast(st, if st.zh { "任务命令超过 256 字节，未执行" } else { "Task command exceeds 256 bytes. Not started." }, now_ms);
        return false;
    }
    var cwd: u8[>..] = [];
    if t.invalid_options || !tasks_runner::resolve_task_directory(st.folder_path[..], t.cwd[..], cwd) {
        show_toast(st, if st.zh { "任务目录无效或超过 256 字节" } else { "Invalid task directory or path over 256 bytes." }, now_ms);
        return false;
    }
    if !launch_terminal(st, cwd[..], t.command[..], now_ms) { return false; }
    var msg: u8[..128] = "";
    msg.append(if st.zh { "已启动任务 " } else { "Started task " });
    let ln = if t.label.len > 80 { 80 } else { t.label.len };
    if ln > 0 { msg.append(t.label[0..ln]); }
    show_toast(st, msg[..], now_ms);
    return true;
}

fn discover_git_repos(st: AppState&) {
    st.git_repos.clear();
    st.git_active_repo = 0;
    if !st.folder_open || st.folder_path.len == 0 { return; }
    var g0: u8[>..] = []; g0.append(st.folder_path[..]); g0.append("/.git");
    if os::file_exists(g0[..]) || os::is_dir(g0[..]) {
        var r0: u8[..256] = ""; cpy256(r0, st.folder_path[..]);
        st.git_repos.push(r0);
    } else {
        // Handle subdirectory opened inside a parent Git repo (`git rev-parse --show-toplevel`)
        var top: u8[>..] = [];
        var rc: i32 = -1;
        if git_ops::run_git(st.folder_path[..], "rev-parse", "--show-toplevel", "", "", "", top, rc) && rc == 0 {
            let trimmed = trim(top[..]);
            if trimmed.len > 0 && trimmed.len <= 256 {
                var r0: u8[..256] = ""; cpy256(r0, trimmed);
                st.git_repos.push(r0);
            }
        }
    }
    // Check 1-level subdirectories for nested Git repositories (monorepo / multi-repo workspace)
    var raw_list: u8[>..] = [];
    if os::list_dir(st.folder_path[..], raw_list) && raw_list.len > 0 {
        var pos: i64 = 0;
        while pos < raw_list.len && st.git_repos.len < 16 {
            var ne = pos;
            while ne < raw_list.len && raw_list[ne] != '\n' { ne += 1; }
            let nm = raw_list[pos..ne];
            pos = if ne < raw_list.len { ne + 1 } else { raw_list.len };
            if nm.len == 0 || nm[0] == '.' || nm == "node_modules" || nm == "build" || nm == "target" { continue; }
            var sub_g: u8[>..] = [];
            sub_g.append(st.folder_path[..]); sub_g.push('/'); sub_g.append(nm); sub_g.append("/.git");
            if os::file_exists(sub_g[..]) || os::is_dir(sub_g[..]) {
                var rp: u8[..256] = "";
                var full: u8[>..] = []; full.append(st.folder_path[..]); full.push('/'); full.append(nm);
                if full.len > 256 || stat_kind(full[..], false) != 2 { continue; }
                cpy256(rp, full[..]);
                st.git_repos.push(rp);
            }
        }
    }
}

fn select_git_repo(st: AppState&, idx: i32, now_ms: i64) {
    if idx < 0 || idx >= st.git_repos.len { return; }
    if st.dialog_kind == ide_state::DIALOG_DISCARD_GIT || st.dialog_kind == ide_state::DIALOG_DISCARD_HUNK { close_confirm_dialog(st); }
    st.git_active_repo = idx;
    st.diff_mode = false;
    st.diff_lines.clear();
    st.diff_rel_path.clear();
    st.diff_commit_hash.clear();
    st.git_changes.clear();
    st.git_branches.clear();
    st.git_commits.clear();
    st.git_branch.clear();
    st.selected_commit_files.clear();
    st.timeline_commits.clear();
    st.editor_gutter_marks.clear();
    st.git_is_repo = false;
    refresh_git_status(st);
    show_toast(st, if st.zh { "已切换 Git 仓库" } else { "Switched Git repository" }, now_ms);
}

