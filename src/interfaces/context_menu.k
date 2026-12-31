// KStudio Interfaces Layer: Unified Pointer-Anchored Floating Context Menu System.
// Aligned with Rust KStudio (`context_menu.rs`): r=8px, 24px rows, 11px dividers, checkmarks,
// right-aligned shortcut hints, viewport-clamped placement, plus KUI micro-motions
// (`pro_pill_indicator` gliding hover bar, `stagger_row_enter`, `tactile_row`, `.active_bg`).

namespace context_menu;

import std;
import src.domain.preferences;
import kgpui;
import kui;
import src.domain.workspace;
import src.domain.ide_state;
import src.domain.floating_menu;
import src.infrastructure.local_fs;
import src.infrastructure.git_ops;
import src.infrastructure.k_tools;
import src.infrastructure.async_worker;
import src.infrastructure.platform_adapter;
import src.infrastructure.terminal_pty;
import src.application.app_controller;
import src.interfaces.theme;
import src.interfaces.motion;

struct CtxItem {
    id:        i32       = 0,
    is_sep:    bool      = false,
    checked:   bool      = false,
    danger:    bool      = false,
    disabled:  bool      = false,
    label:     u8[..64]  = "",
    shortcut:  u8[..24]  = "",
}

fn push_item(items: CtxItem[>..]&, id: i32, lbl: const u8[:], kbd: const u8[:] = "", checked: bool = false, danger: bool = false, disabled: bool = false) {
    var it = CtxItem { id: id, checked: checked, danger: danger, disabled: disabled, .. };
    let ln = if lbl.len > 64 { 64 } else { lbl.len };
    if ln > 0 { it.label.append(lbl[0..ln]); }
    let kn = if kbd.len > 24 { 24 } else { kbd.len };
    if kn > 0 { it.shortcut.append(kbd[0..kn]); }
    items.push(it);
}

fn push_sep(items: CtxItem[>..]&) {
    items.push(CtxItem { is_sep: true, .. });
}

fn parent_dir_of(full_path: const u8[:], fallback: const u8[:], dst: u8[..256]&) {
    var last_sep: i64 = -1;
    for i in full_path.len {
        if full_path[i] == '/' { last_sep = i; }
    }
    if last_sep > 0 {
        local_fs::copy_256(dst, full_path[0..last_sep]);
    } else {
        local_fs::copy_256(dst, fallback);
    }
}

fn build_items(st: const app_controller::AppState&, items: CtxItem[>..]&) {
    items.clear();
    let zh = st.zh;
    let k = st.ctx_kind;

    if k == ide_state::CTX_EXPLORER {
        push_item(items, 1, kense_theme::tr(zh, "New File...", "新建文件..."), "");
        push_item(items, 2, kense_theme::tr(zh, "New Folder...", "新建文件夹..."), "");
        push_sep(items);
        push_item(items, 6, kense_theme::tr(zh, "Reveal in Finder", "在访达中显示"), "Opt Cmd R");
        push_item(items, 8, kense_theme::tr(zh, "Open in Integrated Terminal", "在集成终端中打开"), "");
        push_sep(items);
        push_item(items, 5, kense_theme::tr(zh, "Copy Relative Path", "复制相对路径"), "Shift Opt Cmd C");
        if st.ctx_target_idx >= 0 && st.ctx_target_idx < st.tree_entries.len && !st.tree_entries[st.ctx_target_idx].is_dir {
            push_item(items, 4, kense_theme::tr(zh, "Duplicate", "创建副本"), "");
        }
        push_sep(items);
        push_item(items, 3, kense_theme::tr(zh, "Rename", "重命名"), "F2");
        push_item(items, 7, kense_theme::tr(zh, "Move to Trash", "移到废纸篓"), "Cmd Del", false, true);
    } else if k == ide_state::CTX_TAB {
        let idx = st.ctx_target_idx;
        let pinned = idx >= 0 && idx < st.open_files.len && st.open_files[idx].pinned;
        let has_right = idx >= 0 && idx + 1 < st.open_files.len;
        push_item(items, 10, kense_theme::tr(zh, "Close", "关闭"), "Cmd W");
        push_item(items, 11, kense_theme::tr(zh, "Close Others", "关闭其他标签页"), "Opt Cmd T", false, false, st.open_files.len <= 1);
        push_item(items, 16, kense_theme::tr(zh, "Close to the Right", "关闭右侧标签页"), "", false, false, !has_right);
        push_item(items, 12, kense_theme::tr(zh, "Close All", "全部关闭"), "Cmd K | W");
        push_sep(items);
        push_item(items, 13, if pinned { kense_theme::tr(zh, "Unpin Tab", "取消固定标签页") } else { kense_theme::tr(zh, "Pin Tab", "固定标签页") }, "Cmd K | P", pinned);
        push_item(items, 14, kense_theme::tr(zh, "Split Right", "向右拆分编辑器"), "Cmd \\");
        push_item(items, 15, kense_theme::tr(zh, "Copy Relative Path", "复制相对路径"), "Shift Opt Cmd C");
    } else if k == ide_state::CTX_ACTIVITY_BAR {
        push_item(items, 20, kense_theme::tr(zh, "Explorer", "资源管理器"), "Shift Cmd E", st.ide_nav == kense_workspace::IDE_NAV_EXPLORER);
        push_item(items, 21, kense_theme::tr(zh, "Search", "搜索"), "Shift Cmd F", st.ide_nav == kense_workspace::IDE_NAV_SEARCH);
        push_item(items, 22, kense_theme::tr(zh, "Source Control", "源代码管理"), "Ctrl Shift G", st.ide_nav == kense_workspace::IDE_NAV_SCM);
        push_item(items, 23, kense_theme::tr(zh, "Run and Debug", "运行和调试"), "Shift Cmd D", st.ide_nav == kense_workspace::IDE_NAV_DEBUG);
        push_item(items, 24, kense_theme::tr(zh, "Extensions", "扩展"), "Shift Cmd X", st.ide_nav == kense_workspace::IDE_NAV_EXTENSIONS);
        push_sep(items);
        push_item(items, 25, if st.sidebar_on_right { kense_theme::tr(zh, "Move Primary Side Bar Left", "将主侧栏移至左侧") } else { kense_theme::tr(zh, "Move Primary Side Bar Right", "将主侧栏移至右侧") }, "");
        push_item(items, 26, kense_theme::tr(zh, "Compact Layout Density", "紧凑平铺密度"), "", st.layout_density == ide_state::DENSITY_COMPACT);
    } else if k == ide_state::CTX_TITLE_BAR {
        push_item(items, 30, kense_theme::tr(zh, "Primary Side Bar", "主侧栏"), app_controller::primary_shortcut(st, ide_state::KCMD_TOGGLE_SIDEBAR), st.ide_sidebar);
        push_item(items, 31, kense_theme::tr(zh, "Bottom Panel", "底部面板"), "Cmd J", st.ide_bottom_panel);
        push_sep(items);
        push_item(items, 33, kense_theme::tr(zh, "Floating Cards (Comfortable)", "浮动圆角卡片（舒适）"), "", st.layout_density == ide_state::DENSITY_COMFORTABLE);
        push_item(items, 34, kense_theme::tr(zh, "Flat Seams (Compact)", "紧凑平铺（1px 边线）"), "", st.layout_density == ide_state::DENSITY_COMPACT);
        push_sep(items);
        push_item(items, 35, kense_theme::tr(zh, "Move Side Bar Left / Right", "切换主侧栏左/右位置"), "", st.sidebar_on_right);
    } else if k == ide_state::CTX_EDITOR_MORE {
        push_item(items, 40, kense_theme::tr(zh, "Save Active File", "保存当前文件"), "Cmd S", false, false, st.active_file_idx < 0);
        push_item(items, 41, kense_theme::tr(zh, "Open Changes (Git Diff)", "查看 Git 差异"), "", false, false, st.active_file_idx < 0);
        push_sep(items);
        push_item(items, 42, kense_theme::tr(zh, "Toggle Word Wrap", "切换自动换行"), "Opt Z", st.editor_word_wrap);
        push_item(items, 43, kense_theme::tr(zh, "Toggle Minimap", "切换代码微缩图"), "", st.editor_minimap);
        push_item(items, 44, kense_theme::tr(zh, "Show Open Editors in Explorer", "在资源管理器显示打开的编辑器"), "", st.show_open_editors);
        push_sep(items);
        push_item(items, 45, kense_theme::tr(zh, "Close All Editors", "关闭所有编辑器"), "Cmd K | W");
    } else if k == ide_state::CTX_EXPLORER_MORE {
        push_item(items, 110, kense_theme::tr(zh, "Open Editors", "打开的编辑器"), "", st.show_open_editors);
        push_item(items, 111, kense_theme::tr(zh, "Outline", "大纲"), "", st.outline_expanded);
        push_item(items, 112, kense_theme::tr(zh, "Timeline", "时间线"), "", st.timeline_expanded);
        push_sep(items);
        push_item(items, 113, kense_theme::tr(zh, "Collapse All Folders", "折叠全部文件夹"), "");
        push_item(items, 114, kense_theme::tr(zh, "Refresh Explorer", "刷新资源管理器"), "");
    } else if k == ide_state::CTX_SCM_MORE {
        push_item(items, 63, kense_theme::tr(zh, "Pull", "拉取 (Pull)"), "");
        push_item(items, 64, kense_theme::tr(zh, "Push", "推送 (Push)"), "");
        push_item(items, 65, kense_theme::tr(zh, "Fetch", "抓取远程 (Fetch)"), "");
        push_sep(items);
        push_item(items, 120, kense_theme::tr(zh, "View as Tree", "按目录树查看"), "", st.scm_tree_mode);
        push_item(items, 121, kense_theme::tr(zh, "Stage All Changes", "暂存所有更改"), "");
        push_sep(items);
        push_item(items, 66, kense_theme::tr(zh, "Stash Changes", "储藏更改 (Stash)"), "");
        push_item(items, 67, kense_theme::tr(zh, "Pop Latest Stash", "恢复储藏 (Stash Pop)"), "");
    } else if k == ide_state::CTX_EXT_MORE {
        push_item(items, 133, kense_theme::tr(zh, "Check for Extension Updates", "检查扩展更新"), "");
        push_item(items, 134, kense_theme::tr(zh, "Refresh Extensions", "刷新扩展列表"), "");
        push_sep(items);
        push_item(items, 135, kense_theme::tr(zh, "Enable All Extensions", "启用全部扩展"), "");
        push_item(items, 136, kense_theme::tr(zh, "Disable All Installed Extensions", "禁用全部用户扩展"), "");
        push_sep(items);
        push_item(items, 137, kense_theme::tr(zh, "Install from Local Folder...", "从本地目录安装扩展..."), "");
        push_item(items, 138, kense_theme::tr(zh, "Install from VSIX...", "从 VSIX 文件安装..."), "");
        if st.active_color_theme.valid {
            push_sep(items);
            push_item(items, 139, kense_theme::tr(zh, "Reset Default Color Theme", "恢复默认颜色主题"), "");
        }
    } else if k == ide_state::CTX_EXT_FILTER {
        push_item(items, 140, kense_theme::tr(zh, "Most Popular", "最热门 (@popular)"), "", st.ext_search[..] == "@popular");
        push_item(items, 141, kense_theme::tr(zh, "Recommended", "推荐 (@recommended)"), "", st.ext_search[..] == "@recommended");
        push_sep(items);
        push_item(items, 142, kense_theme::tr(zh, "Built-in", "内置 (@builtin)"), "", st.ext_search[..] == "@builtin" || st.ext_filter_mode == 2);
        push_item(items, 143, kense_theme::tr(zh, "Enabled", "已启用 (@enabled)"), "", st.ext_search[..] == "@enabled");
        push_item(items, 144, kense_theme::tr(zh, "Disabled", "已禁用 (@disabled)"), "", st.ext_search[..] == "@disabled");
        push_item(items, 145, kense_theme::tr(zh, "Installed", "已安装 (@installed)"), "", st.ext_search[..] == "@installed" || st.ext_filter_mode == 1);
        push_sep(items);
        push_item(items, 130, kense_theme::tr(zh, "Clear Filters", "清除筛选条件"), "", st.ext_search.len == 0 && st.ext_filter_mode == 0);
    } else if k == ide_state::CTX_EXT_ITEM {
        let eidx = st.ctx_target_idx;
        if eidx >= 0 && eidx < st.extensions.len {
            let em = st.extensions[eidx];
            if em.installed {
                if em.contrib_themes > 0 && !em.is_builtin {
                    push_item(items, 154, kense_theme::tr(zh, "Set Color Theme", "应用颜色主题"), "");
                }
                if em.has_main_js {
                    push_item(items, 155, kense_theme::tr(zh, "Activate Extension Host", "激活扩展宿主"), "");
                }
                push_item(items, 151, if em.enabled {
                    kense_theme::tr(zh, "Disable", "禁用")
                } else {
                    kense_theme::tr(zh, "Enable", "启用")
                }, "");
                if !em.is_builtin {
                    push_item(items, 152, kense_theme::tr(zh, "Uninstall", "卸载"), "", false, true);
                }
            }
            push_sep(items);
            push_item(items, 153, kense_theme::tr(zh, "Open Extension Details", "打开扩展详情"), "");
        }
    } else if k == ide_state::CTX_RUN_SPLIT {
        push_item(items, 50, kense_theme::tr(zh, "Run k check (Active File)", "运行 k check（当前文件）"), "F5", st.debug_config_idx == 0);
        push_item(items, 51, kense_theme::tr(zh, "Run k verify (SMT Prover)", "运行 k verify（形式化证明）"), "", st.debug_config_idx == 1);
        push_item(items, 52, kense_theme::tr(zh, "Run k --jit (Execute)", "运行 k --jit（即时执行）"), "", st.debug_config_idx == 2);
        push_sep(items);
        push_item(items, 53, kense_theme::tr(zh, "Run Workspace Tests (make test)", "运行工作区测试 (make test)"), "");
        push_item(items, 54, kense_theme::tr(zh, "Toggle Floating Debug Toolbar", "显示/隐藏浮动调试工具栏"), "", st.debug_toolbar_active);
    } else if k == ide_state::CTX_SCM_SPLIT {
        push_item(items, 60, kense_theme::tr(zh, "Commit", "提交"), "Cmd Ret");
        push_item(items, 61, kense_theme::tr(zh, "Commit & Push", "提交并推送"), "");
        push_item(items, 62, kense_theme::tr(zh, "Commit (Amend)", "修补上次提交 (Amend)"), "");
        push_sep(items);
        push_item(items, 63, kense_theme::tr(zh, "Pull", "拉取 (Pull)"), "");
        push_item(items, 64, kense_theme::tr(zh, "Push", "推送 (Push)"), "");
        push_item(items, 65, kense_theme::tr(zh, "Fetch", "抓取远程 (Fetch)"), "");
        push_sep(items);
        push_item(items, 66, kense_theme::tr(zh, "Stash Changes", "储藏更改 (Stash)"), "");
        push_item(items, 67, kense_theme::tr(zh, "Pop Latest Stash", "恢复储藏 (Stash Pop)"), "");
    } else if k == ide_state::CTX_SCM_FILE {
        let idx = st.ctx_target_idx;
        let staged = idx >= 0 && idx < st.git_changes.len && st.git_changes[idx].staged;
        push_item(items, 70, kense_theme::tr(zh, "Open File", "打开文件"), "");
        push_item(items, 71, kense_theme::tr(zh, "Open Changes (Diff)", "查看更改 (Diff)"), "");
        push_sep(items);
        push_item(items, 72, if staged { kense_theme::tr(zh, "Unstage Changes", "取消暂存更改") } else { kense_theme::tr(zh, "Stage Changes", "暂存更改") }, "");
        push_item(items, 73, kense_theme::tr(zh, "Discard Changes", "放弃更改"), "", false, true);
    } else if k == ide_state::CTX_TERM_PROFILE {
        push_item(items, 80, "zsh (/bin/zsh)", "", st.terminal_shell[..] == "/bin/zsh");
        push_item(items, 81, "bash (/bin/bash)", "", st.terminal_shell[..] == "/bin/bash");
        push_item(items, 82, "sh (/bin/sh)", "", st.terminal_shell[..] == "/bin/sh");
        push_sep(items);
        push_item(items, 83, kense_theme::tr(zh, "Split Active Terminal", "拆分当前终端"), "Cmd \\");
        push_item(items, 84, kense_theme::tr(zh, "Find in Terminal", "终端内查找"), "Cmd F");
    } else if k == ide_state::CTX_TERM_TAB {
        push_item(items, 83, kense_theme::tr(zh, "Split Terminal", "拆分终端"), "Cmd \\");
        push_item(items, 85, kense_theme::tr(zh, "Clear Terminal", "清空终端"), "Cmd K");
        push_sep(items);
        push_item(items, 86, kense_theme::tr(zh, "Kill Terminal", "终止终端"), "", false, true);
    } else if k == ide_state::CTX_TERM_BODY {
        push_item(items, 87, kense_theme::tr(zh, "Copy Selection", "复制选区"), "Cmd C");
        push_item(items, 88, kense_theme::tr(zh, "Paste", "粘贴"), "Cmd V");
        push_sep(items);
        push_item(items, 84, kense_theme::tr(zh, "Find in Terminal", "终端内查找"), "Cmd F");
        push_item(items, 85, kense_theme::tr(zh, "Clear Terminal", "清空终端"), "Cmd K");
        push_sep(items);
        push_item(items, 86, kense_theme::tr(zh, "Kill Terminal", "终止终端"), "", false, true);
    } else if k == ide_state::CTX_STATUS_BAR {
        push_item(items, 90, kense_theme::tr(zh, "Git Branch & Sync", "Git 分支与同步"), "", st.sb_show_branch);
        push_item(items, 91, kense_theme::tr(zh, "Problems Counter", "错误与警告计数"), "", st.sb_show_problems);
        push_item(items, 92, kense_theme::tr(zh, "Run & Toolchain Status", "运行与 K 工具链状态"), "", st.sb_show_run);
        push_sep(items);
        push_item(items, 93, kense_theme::tr(zh, "Indentation (Spaces)", "缩进（空格数）"), "", st.sb_show_indent);
        push_item(items, 94, kense_theme::tr(zh, "Encoding (UTF-8)", "文件编码"), "", st.sb_show_encoding);
        push_item(items, 95, kense_theme::tr(zh, "End of Line (LF/CRLF)", "行尾序列"), "", st.sb_show_eol);
        push_item(items, 96, kense_theme::tr(zh, "Language Mode", "语言模式"), "", st.sb_show_lang);
    } else if k == ide_state::CTX_SETTING_GEAR {
        push_item(items, 100, kense_theme::tr(zh, "Reset Setting to Default", "重置此项为默认值"), "");
        push_item(items, 101, kense_theme::tr(zh, "Copy Setting ID", "复制设置 ID"), "");
    }
}

fn execute_action(st: app_controller::AppState&, action_id: i32, now_ms: i64) {
    let idx = st.ctx_target_idx;
    if action_id >= 1 && action_id <= 8 && st.ctx_kind == ide_state::CTX_EXPLORER &&
       (idx < 0 || idx >= st.tree_entries.len || st.ctx_explorer_path.len == 0 ||
        st.ctx_explorer_path[..] != st.tree_entries[idx].full_path[..] ||
        !local_fs::entry_matches(st.ctx_explorer_id, st.ctx_explorer_path[..])) {
        app_controller::show_toast(st, kense_theme::tr(st.zh, "Selected path is unavailable", "所选路径不可用"), now_ms);
        app_controller::close_context_menu(st);
        return;
    }
    if action_id == 1 || action_id == 2 {
        app_controller::begin_explorer_create(st, idx, action_id, now_ms);
    } else if action_id == 3 {
        app_controller::begin_explorer_rename(st, idx, now_ms);
    } else if action_id == 4 && idx >= 0 && idx < st.tree_entries.len {
        var dup: u8[>..] = [];
        if local_fs::duplicate_workspace_entry(st.tree_entries[idx].full_path[..], dup) {
            app_controller::refresh_explorer(st);
            app_controller::show_toast(st, kense_theme::tr(st.zh, "Duplicated entry", "已创建副本"), now_ms);
        } else {
            app_controller::show_toast(st, kense_theme::tr(st.zh, "Cannot duplicate file. Check the name and permissions.", "无法创建文件副本，请检查名称和权限。"), now_ms);
        }
    } else if action_id == 5 && idx >= 0 && idx < st.tree_entries.len {
        let _ = platform_adapter::clipboard_set(st.tree_entries[idx].rel_path[..]);
        app_controller::show_toast(st, kense_theme::tr(st.zh, "Copied relative path", "已复制相对路径"), now_ms);
    } else if action_id == 6 && idx >= 0 && idx < st.tree_entries.len {
        if !st.headless_mode { let _ = local_fs::reveal_in_finder(st.tree_entries[idx].full_path[..]); }
    } else if action_id == 7 && idx >= 0 && idx < st.tree_entries.len {
        var msg: u8[>..] = [];
        msg.append(kense_theme::tr(st.zh, "Move to Trash? You can put this item back in Finder. ", "移到废纸篓后，可在访达中选择“放回原处”恢复。"));
        msg.append(st.tree_entries[idx].name[..]);
        app_controller::open_confirm_dialog(
            st, ide_state::DIALOG_DELETE_FILE, idx, st.tree_entries[idx].full_path[..],
            kense_theme::tr(st.zh, "Move to Trash?", "移到废纸篓？"), msg[..], now_ms,
        );
        return;
    } else if action_id == 8 && idx >= 0 && idx < st.tree_entries.len {
        let path = st.tree_entries[idx].full_path[..];
        var end = path.len;
        if !st.tree_entries[idx].is_dir {
            while end > 0 && path[end - 1] != '/' { end -= 1; }
            if end > 1 { end -= 1; }
        }
        let _ = app_controller::open_terminal_in_directory(st, path[0..end], now_ms);
    } else if action_id == 10 && idx >= 0 && idx < st.open_files.len {
        app_controller::request_close_open_file(st, idx, now_ms);
        return;
    } else if action_id == 11 && idx >= 0 && idx < st.open_files.len {
        app_controller::close_other_open_files(st, idx);
    } else if action_id == 16 && idx >= 0 && idx < st.open_files.len {
        app_controller::close_open_files_to_right(st, idx);
    } else if action_id == 12 {
        app_controller::close_all_files(st);
    } else if action_id == 13 && idx >= 0 && idx < st.open_files.len {
        app_controller::toggle_pin_open_file(st, idx);
    } else if action_id == 14 {
        app_controller::toggle_split_editor(st);
    } else if action_id == 15 && idx >= 0 && idx < st.open_files.len {
        let _ = platform_adapter::clipboard_set(st.open_files[idx].full_path[..]);
        app_controller::show_toast(st, kense_theme::tr(st.zh, "Copied file path", "已复制文件路径"), now_ms);
    } else if action_id == 110 {
        st.show_open_editors = !st.show_open_editors; st.prefs_dirty = true; st.appearance_prefs_dirty = true;
    } else if action_id == 111 {
        app_controller::change_preference(st, preferences::OUTLINE_EXPANDED, !st.outline_expanded, 0);
    } else if action_id == 112 {
        app_controller::change_preference(st, preferences::TIMELINE_EXPANDED, !st.timeline_expanded, 0);
        app_controller::refresh_local_history(st);
    } else if action_id == 113 {
        app_controller::collapse_all_folders(st);
    } else if action_id == 114 && st.folder_open {
        app_controller::refresh_explorer(st);
        app_controller::refresh_git_status(st);
    } else if action_id == 120 {
        st.scm_tree_mode = !st.scm_tree_mode;
    } else if action_id == 121 {
        app_controller::request_git_action(st, async_worker::GIT_ACT_STAGEALL, "", "", now_ms);
    } else if action_id == 130 {
        app_controller::set_ext_filter_query(st, "");
    } else if action_id == 131 {
        app_controller::set_ext_filter_query(st, "@installed");
    } else if action_id == 132 {
        app_controller::set_ext_filter_query(st, "@builtin");
    } else if action_id == 133 {
        app_controller::show_toast(st, kense_theme::tr(st.zh, "All extensions are up to date", "全部扩展已是最新版本"), now_ms);
    } else if action_id == 134 {
        app_controller::reload_extensions(st);
        app_controller::show_toast(st, kense_theme::tr(st.zh, "Extensions refreshed", "已刷新扩展列表"), now_ms);
    } else if action_id == 135 {
        app_controller::enable_all_extensions(st, now_ms);
    } else if action_id == 136 {
        app_controller::disable_all_user_extensions(st, now_ms);
    } else if action_id == 137 {
        app_controller::install_extension_from_picker(st, now_ms);
    } else if action_id == 138 {
        app_controller::install_vsix_from_picker(st, now_ms);
    } else if action_id == 139 {
        app_controller::reset_default_color_theme(st, now_ms);
    } else if action_id == 140 {
        app_controller::set_ext_filter_query(st, "@popular");
    } else if action_id == 141 {
        app_controller::set_ext_filter_query(st, "@recommended");
    } else if action_id == 142 {
        app_controller::set_ext_filter_query(st, "@builtin");
    } else if action_id == 143 {
        app_controller::set_ext_filter_query(st, "@enabled");
    } else if action_id == 144 {
        app_controller::set_ext_filter_query(st, "@disabled");
    } else if action_id == 145 {
        app_controller::set_ext_filter_query(st, "@installed");
    } else if action_id == 151 && idx >= 0 && idx < st.extensions.len {
        app_controller::toggle_extension_enabled(st, idx as! i32, now_ms);
    } else if action_id == 152 && idx >= 0 && idx < st.extensions.len {
        app_controller::uninstall_extension_idx(st, idx as! i32, now_ms);
    } else if action_id == 153 && idx >= 0 && idx < st.extensions.len {
        app_controller::open_installed_ext_detail(st, idx as! i32);
    } else if action_id == 154 && idx >= 0 && idx < st.extensions.len {
        let _ = app_controller::apply_extension_first_theme(st, st.extensions[idx].id[..], now_ms);
    } else if action_id == 155 && idx >= 0 && idx < st.extensions.len {
        app_controller::request_ext_activate(st, idx as! i32, now_ms);
    } else if action_id >= 20 && action_id <= 24 {
        app_controller::activate_primary_view(st, action_id - 20, false);
    } else if action_id == 25 || action_id == 35 {
        st.sidebar_on_right = !st.sidebar_on_right;
    } else if action_id == 26 {
        st.layout_density = if st.layout_density == ide_state::DENSITY_COMPACT { ide_state::DENSITY_COMFORTABLE } else { ide_state::DENSITY_COMPACT };
    } else if action_id == 30 {
        app_controller::activate_primary_view(st, st.ide_nav, true);
    } else if action_id == 31 {
        st.ide_bottom_panel = !st.ide_bottom_panel;
    } else if action_id == 33 {
        st.layout_density = ide_state::DENSITY_COMFORTABLE;
    } else if action_id == 34 {
        st.layout_density = ide_state::DENSITY_COMPACT;
    } else if action_id == 40 {
        let _ = app_controller::save_active_file(st, now_ms);
    } else if action_id == 41 && st.active_file_idx >= 0 && st.active_file_idx < st.open_files.len {
        let rel = app_controller::active_file_rel_path(st);
        if rel.len > 0 && rel.len <= 256 {
            var rp: u8[..256] = "";
            rp.append(rel);
            app_controller::open_diff_for_file(st, rp[..], false, now_ms);
        } else {
            app_controller::show_toast(st, kense_theme::tr(st.zh, "File unavailable in the selected repository", "无法在所选仓库中查看此文件"), now_ms);
        }
    } else if action_id == 42 {
        app_controller::toggle_word_wrap(st);
    } else if action_id == 43 {
        st.editor_minimap = !st.editor_minimap;
        st.prefs_dirty = true;
    } else if action_id == 44 {
        st.show_open_editors = !st.show_open_editors; st.prefs_dirty = true; st.appearance_prefs_dirty = true;
    } else if action_id == 45 {
        app_controller::close_all_files(st);
    } else if action_id == 50 {
        st.debug_config_idx = 0;
        st.debug_toolbar_active = true;
        app_controller::trigger_k_tool(st, k_tools::KTOOL_CHECK, now_ms);
    } else if action_id == 51 {
        st.debug_config_idx = 1;
        st.debug_toolbar_active = true;
        app_controller::trigger_k_tool(st, k_tools::KTOOL_VERIFY, now_ms);
    } else if action_id == 52 {
        st.debug_config_idx = 2;
        st.debug_toolbar_active = true;
        app_controller::trigger_k_tool(st, k_tools::KTOOL_RUN, now_ms);
    } else if action_id == 53 {
        st.debug_toolbar_active = true;
        app_controller::run_task_in_terminal(st, "make test", now_ms);
    } else if action_id == 54 {
        st.debug_toolbar_active = !st.debug_toolbar_active;
    } else if action_id == 60 || action_id == 61 {
        if st.scm_commit_msg.len > 0 {
            app_controller::request_git_action(st, async_worker::GIT_ACT_COMMIT, "", st.scm_commit_msg[..], now_ms, if action_id == 61 { async_worker::GIT_PUSH_AFTER_COMMIT } else { 0 });
        } else if action_id == 61 {
            app_controller::request_git_action(st, async_worker::GIT_ACT_PUSH, "", "", now_ms);
        }
    } else if action_id == 62 {
        app_controller::request_git_action(st, async_worker::GIT_ACT_AMEND, "", st.scm_commit_msg[..], now_ms);
    } else if action_id == 63 {
        app_controller::request_git_action(st, async_worker::GIT_ACT_PULL, "", "", now_ms);
    } else if action_id == 64 {
        app_controller::request_git_action(st, async_worker::GIT_ACT_PUSH, "", "", now_ms);
    } else if action_id == 65 {
        app_controller::request_git_action(st, async_worker::GIT_ACT_FETCH, "", "", now_ms);
    } else if action_id == 66 {
        app_controller::request_git_action(st, async_worker::GIT_ACT_STASH_PUSH, "", "", now_ms);
    } else if action_id == 67 {
        app_controller::request_git_action(st, async_worker::GIT_ACT_STASH_POP, "", "", now_ms);
    } else if action_id == 70 && idx >= 0 && idx < st.git_changes.len {
        var rp: u8[..256] = "";
        rp.append(st.git_changes[idx].rel_path[..]);
        app_controller::open_git_file(st, rp[..]);
    } else if action_id == 71 && idx >= 0 && idx < st.git_changes.len {
        var rp: u8[..256] = "";
        rp.append(st.git_changes[idx].rel_path[..]);
        let staged = st.git_changes[idx].staged;
        app_controller::open_diff_for_file(st, rp[..], staged, now_ms);
    } else if action_id == 72 && idx >= 0 && idx < st.git_changes.len {
        var rp: u8[..256] = "";
        rp.append(st.git_changes[idx].rel_path[..]);
        if st.git_changes[idx].staged {
            app_controller::request_git_action(st, async_worker::GIT_ACT_UNSTAGE, rp[..], "", now_ms);
        } else {
            app_controller::request_git_action(st, async_worker::GIT_ACT_STAGE, rp[..], "", now_ms);
        }
    } else if action_id == 73 && idx >= 0 && idx < st.git_changes.len {
        var msg: u8[>..] = [];
        msg.append(kense_theme::tr(st.zh, "Discard all unstaged changes in ", "确定放弃 "));
        msg.append(st.git_changes[idx].rel_path[..]);
        msg.append(kense_theme::tr(st.zh, "? This cannot be undone.", " 中的所有未暂存更改吗？此操作无法撤销。"));
        app_controller::open_confirm_dialog(
            st, ide_state::DIALOG_DISCARD_GIT, idx, st.git_changes[idx].rel_path[..],
            kense_theme::tr(st.zh, "Discard Changes?", "确认放弃更改？"), msg[..], now_ms,
        );
        return;
    } else if action_id == 80 || action_id == 81 || action_id == 82 {
        st.terminal_shell.clear();
        st.terminal_shell.append(if action_id == 80 { "/bin/zsh" } else if action_id == 81 { "/bin/bash" } else { "/bin/sh" }); st.user_shell.clear(); st.user_shell.append(st.terminal_shell[..]);
        st.prefs_dirty = true;
        st.ide_bottom_panel = true;
        st.ide_bottom_tab = app_controller::BOTTOM_TAB_TERMINAL;
        let _ = app_controller::open_new_terminal(st, now_ms);
    } else if action_id == 83 {
        app_controller::toggle_split_terminal(st, now_ms);
    } else if action_id == 84 {
        st.term_find_open = true;
        st.active_input = app_controller::INPUT_TERM_FIND;
    } else if action_id == 85 {
        let fti = app_controller::focused_term_idx(st);
        if fti >= 0 && fti < st.term_sessions.len {
            terminal_pty::feed_bytes(st.term_sessions[fti], "\x1b[3J\x1b[2J\x1b[H");
        }
    } else if action_id == 86 {
        let tid = if idx >= 0 && idx < st.term_sessions.len { idx } else { app_controller::focused_term_idx(st) };
        if tid >= 0 && tid < st.term_sessions.len { app_controller::close_terminal_at(st, tid); }
    } else if action_id == 87 {
        let fti = app_controller::focused_term_idx(st);
        if fti >= 0 && fti < st.term_sessions.len {
            var sel_txt: u8[>..] = [];
            if terminal_pty::extract_selection(st.term_sessions[fti], sel_txt) {
                let _ = platform_adapter::clipboard_set(sel_txt[..]);
                st.term_sessions[fti].sel_active = false;
                app_controller::show_toast(st, kense_theme::tr(st.zh, "Copied selection", "已复制终端选区"), now_ms);
            }
        }
    } else if action_id == 88 {
        let fti = app_controller::focused_term_idx(st);
        if fti >= 0 && fti < st.term_sessions.len {
            var clip: u8[>..] = [];
            if platform_adapter::clipboard_get(clip) && clip.len > 0 {
                let _ = terminal_pty::paste_text(st.term_sessions[fti], clip[..]);
            }
        }
    } else if action_id == 90 { st.sb_show_branch = !st.sb_show_branch; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    else if action_id == 91 { st.sb_show_problems = !st.sb_show_problems; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    else if action_id == 92 { st.sb_show_run = !st.sb_show_run; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    else if action_id == 93 { st.sb_show_indent = !st.sb_show_indent; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    else if action_id == 94 { st.sb_show_encoding = !st.sb_show_encoding; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    else if action_id == 95 { st.sb_show_eol = !st.sb_show_eol; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    else if action_id == 96 { st.sb_show_lang = !st.sb_show_lang; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
    else if action_id == 100 {
        let sk = st.ctx_setting_key[..];
        let id = preferences::lookup(sk);
        if id >= 0 { app_controller::change_preference(st, id, preferences::default_on(id), now_ms); }
        else if sk == "workbench.colorTheme" { app_controller::change_theme(st, ide_state::THEME_SYSTEM); }
        else if sk == "window.zoomPercent" { app_controller::set_ui_scale(st, 100); }
        else if sk == "workbench.keymap" { app_controller::set_keymap(st, true); }
        else if sk == "workbench.statusBar.visible" { st.status_bar_visible = true; st.workspace_dirty = true; }
        else if sk == "workbench.sideBar.location" { app_controller::move_primary_sidebar(st, true); }
        else if sk == "files.autoSave" { st.auto_save = false; st.workspace_prefs_dirty = st.settings_scope == 1 && st.folder_open; st.prefs_dirty = true; }
        else if sk == "files.autoSaveDelay" { st.auto_save_delay_ms = 1000; st.workspace_prefs_dirty = st.settings_scope == 1 && st.folder_open; st.prefs_dirty = true; }
        else if sk == "workbench.iconTheme" {
            if !app_controller::set_file_icons_enabled(st, true, now_ms) {
                app_controller::close_context_menu(st);
                return;
            }
        }
        else if sk == "explorer.showOpenEditors" { st.show_open_editors = false; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
        else if sk == "notifications.doNotDisturb" { st.notif_dnd = false; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
        else if sk == "workbench.statusBar.branch" { st.sb_show_branch = true; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
        else if sk == "workbench.statusBar.problems" { st.sb_show_problems = true; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
        else if sk == "workbench.statusBar.run" { st.sb_show_run = true; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
        else if sk == "workbench.statusBar.indentation" { st.sb_show_indent = true; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
        else if sk == "workbench.statusBar.encoding" { st.sb_show_encoding = true; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
        else if sk == "workbench.statusBar.eol" { st.sb_show_eol = true; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
        else if sk == "workbench.statusBar.language" { st.sb_show_lang = true; st.prefs_dirty = true; st.appearance_prefs_dirty = true; }
        else if sk == "editor.formatOnSave" { st.editor_format_on_save = false; st.workspace_prefs_dirty = st.settings_scope == 1 && st.folder_open; st.prefs_dirty = true; }
        else if sk == "workbench.panel.alignment" { st.panel_align = ide_state::PANEL_ALIGN_CENTER; st.workspace_dirty = true; }
        else if sk == "editor.stickyScroll.maxLineCount" { st.sticky_lines = 3; st.appearance_prefs_dirty = true; st.prefs_dirty = true; }
        else if sk == "terminal.integrated.defaultProfile" { st.terminal_profile.clear(); st.appearance_prefs_dirty = true; st.prefs_dirty = true; }
        else if sk == "editor.inspectionProfile" {
            st.inspection_profile.clear();
            app_controller::refresh_inspections(st);
            st.appearance_prefs_dirty = true;
            st.prefs_dirty = true;
        }
        else if sk == "editor.hover.delay" { st.hover_delay_ms = 380; st.appearance_prefs_dirty = true; st.prefs_dirty = true; }
        else if sk == "terminal.integrated.fontSize" { st.terminal_font_size = 0; st.appearance_prefs_dirty = true; st.prefs_dirty = true; }
        else if sk == "editor.fontSize" { st.editor_font_size = 14; st.workspace_prefs_dirty = st.settings_scope == 1 && st.folder_open; st.prefs_dirty = true; }
        else if sk == "editor.tabSize" { st.editor_tab_size = 4; st.workspace_prefs_dirty = st.settings_scope == 1 && st.folder_open; st.prefs_dirty = true; }
        else if sk == "editor.wordWrap" { st.editor_word_wrap = false; st.workspace_prefs_dirty = st.settings_scope == 1 && st.folder_open; st.prefs_dirty = true; }
        else if sk == "editor.minimap.enabled" { st.editor_minimap = true; st.workspace_prefs_dirty = st.settings_scope == 1 && st.folder_open; st.prefs_dirty = true; }
        else if sk == "editor.lineNumbers" { st.editor_line_numbers = ide_state::LN_ON; st.workspace_prefs_dirty = st.settings_scope == 1 && st.folder_open; st.prefs_dirty = true; }
        else if sk == "breadcrumbs.enabled" { st.breadcrumbs_enabled = true; st.workspace_prefs_dirty = st.settings_scope == 1 && st.folder_open; st.prefs_dirty = true; }
        else if sk == "workbench.editor.useModal" { st.settings_use_modal = true; st.prefs_dirty = true; }
        else if sk == "workbench.sideBar.hoverPeek" { st.sidebar_hover_peek = true; st.prefs_dirty = true; }
        else if sk == "workbench.reduceMotion" { st.reduced_motion = false; st.prefs_dirty = true; }
        else if sk == "update.autoCheck" { st.auto_check_updates = true; st.prefs_dirty = true; }
        else if sk == "workbench.startupEditor" { app_controller::set_welcome_startup(st, true, true); }
        else if sk == "application.language" { app_controller::use_builtin_language(st, true); st.lang_manual = true; st.language_dirty = true; st.prefs_dirty = true; }
        else if sk == "terminal.integrated.shell" {
            if !app_controller::choose_shell(st, "/bin/zsh", now_ms) { app_controller::close_context_menu(st); return; }
        }
        else if sk == "window.density.layout" { app_controller::set_density(st, ide_state::DENSITY_COMFORTABLE); }
        else { app_controller::close_context_menu(st); return; }
        app_controller::show_toast(st, kense_theme::tr(st.zh, "Reset setting to default", "已重置为默认值"), now_ms);
    } else if action_id == 101 {
        let _ = platform_adapter::clipboard_set(st.ctx_setting_key[..]);
        app_controller::show_toast(st, kense_theme::tr(st.zh, "Copied setting ID", "已复制设置 ID"), now_ms);
    }
    app_controller::close_context_menu(st);
}

fn est_menu_text_w(s: const u8[:]) -> i64 {
    var w: i64 = 0;
    var i: i64 = 0;
    while i < s.len {
        let b = s[i];
        if (b & 0x80) == 0 {
            w += if b == ' ' || b == '.' || b == 'i' || b == 'l' { 5 } else { 7 };
            i += 1;
        } else if (b & 0xE0) == 0xC0 {
            w += 9;
            i += 2;
        } else if (b & 0xF0) == 0xE0 {
            w += 13;
            i += 3;
        } else {
            w += 13;
            i += 4;
        }
    }
    return w;
}

fn compute_menu_width(items: const CtxItem[>..]&) -> i64 {
    var max_row: i64 = 148;
    for i in items.len {
        if items[i].is_sep { continue; }
        let lw = est_menu_text_w(items[i].label[..]);
        let kw = if items[i].shortcut.len > 0 { 16 + est_menu_text_w(items[i].shortcut[..]) } else { 0 };
        let rw = 48 + lw + kw; // 8(card pad) + 14(row px) + 14(icon) + 7(gap) + 5(right margin)
        if rw > max_row { max_row = rw; }
    }
    if max_row < 156 { return 156; }
    if max_row > 264 { return 264; }
    return max_row;
}

fn render_ctx_icon(ui: kui_ui::Ui&, it: const CtxItem&, col: kgpui::Hsla, p: kense_theme::KensePalette) -> kui_ui::El {
    if it.checked {
        return kui::pro_icon(ui, kui::ProIcon.Check, 12.0, p.brand_blue);
    }
    let id = it.id;
    let c = if it.danger { p.red } else if it.disabled { p.ink_faint } else { col };
    // Extensions More & Item icons
    if id == 133 { // Check for Extension Updates (download/update arrow)
        return kui::pro_svg(ui, "<path d=\"M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path><polyline points=\"7 10 12 15 17 10\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></polyline><line x1=\"12\" y1=\"15\" x2=\"12\" y2=\"3\" stroke=\"currentColor\" stroke-width=\"1.9\" stroke-linecap=\"round\"></line>", 13.0, 24.0, c);
    }
    if id == 134 || id == 114 || id == 65 { // Refresh / Fetch
        return kui::pro_svg(ui, "<polyline points=\"23 4 23 10 17 10\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></polyline><path d=\"M20.49 15a9 9 0 1 1-2.12-9.36L23 10\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path>", 13.0, 24.0, c);
    }
    if id == 135 { // Enable All Extensions (check-circle)
        return kui::pro_svg(ui, "<circle cx=\"12\" cy=\"12\" r=\"9\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\"></circle><polyline points=\"8.5 12.5 11 15 15.5 9.5\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></polyline>", 13.0, 24.0, c);
    }
    if id == 136 { // Disable All User Extensions (circle-slash)
        return kui::pro_svg(ui, "<circle cx=\"12\" cy=\"12\" r=\"9\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\"></circle><line x1=\"5.6\" y1=\"5.6\" x2=\"18.4\" y2=\"18.4\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linecap=\"round\"></line>", 13.0, 24.0, c);
    }
    if id == 137 || id == 2 || id == 6 { // Local Folder / New Folder / Reveal in Finder
        return kui::pro_icon(ui, kui::ProIcon.Folder, 13.0, c);
    }
    if id == 138 { // Install from VSIX (package box)
        return kui::pro_svg(ui, "<path d=\"M21 16V8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73l7 4a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16z\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linejoin=\"round\"></path><polyline points=\"3.27 6.96 12 12.01 20.73 6.96\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\" stroke-linejoin=\"round\"></polyline><line x1=\"12\" y1=\"22.08\" x2=\"12\" y2=\"12\" stroke=\"currentColor\" stroke-width=\"1.7\"></line>", 13.0, 24.0, c);
    }
    if id == 139 || id == 100 { // Reset Theme / Reset Setting
        return kui::pro_svg(ui, "<polyline points=\"1 4 1 10 7 10\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></polyline><path d=\"M3.51 15a9 9 0 1 0 2.13-9.36L1 10\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path>", 13.0, 24.0, c);
    }
    if id == 154 { // Set Color Theme (palette)
        return kui::pro_svg(ui, "<circle cx=\"12\" cy=\"12\" r=\"9\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\"></circle><circle cx=\"9\" cy=\"10\" r=\"1.3\" fill=\"currentColor\"></circle><circle cx=\"15\" cy=\"10\" r=\"1.3\" fill=\"currentColor\"></circle><circle cx=\"12\" cy=\"15\" r=\"1.3\" fill=\"currentColor\"></circle>", 13.0, 24.0, c);
    }
    if id == 155 || id == 50 || id == 52 { // Activate / Run
        return kui::pro_icon(ui, kui::ProIcon.Play, 12.5, c);
    }
    if id == 151 { // Toggle Enable/Disable
        return kui::pro_svg(ui, "<path d=\"M18.36 6.64a9 9 0 1 1-12.73 0\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.9\" stroke-linecap=\"round\"></path><line x1=\"12\" y1=\"2\" x2=\"12\" y2=\"12\" stroke=\"currentColor\" stroke-width=\"1.9\" stroke-linecap=\"round\"></line>", 13.0, 24.0, c);
    }
    if id == 152 || id == 7 || id == 73 || id == 86 { // Uninstall / Delete / Discard / Kill
        return kui::pro_svg(ui, "<polyline points=\"3 6 5 6 21 6\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></polyline><path d=\"M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path><path d=\"M10 11v6M14 11v6\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linecap=\"round\"></path>", 13.0, 24.0, c);
    }
    if id == 153 || id == 1 || id == 70 { // Details / New File / Open File
        return kui::pro_svg(ui, "<path d=\"M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linejoin=\"round\"></path><polyline points=\"14 2 14 8 20 8\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linejoin=\"round\"></polyline>", 13.0, 24.0, c);
    }
    if id == 140 || id == 141 { // Popular / Recommended (star)
        return kui::pro_svg(ui, "<path d=\"M12 2l3.09 6.26L22 9.27l-5 4.87 1.18 6.88L12 17.77l-6.18 3.25L7 14.14 2 9.27l6.91-1.01L12 2z\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linejoin=\"round\"></path>", 13.0, 24.0, c);
    }
    if id == 142 || id == 143 || id == 144 || id == 145 || id == 24 { // Filter / Extensions
        return kui::pro_icon(ui, kui::ProIcon.Grid, 12.5, c);
    }
    if id == 130 || id == 10 || id == 11 || id == 12 || id == 16 || id == 45 || id == 85 { // Clear / Close
        return kui::pro_icon(ui, kui::ProIcon.Close, 12.0, c);
    }
    if id == 3 { // Rename (pencil)
        return kui::pro_svg(ui, "<path d=\"M12 20h9\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linecap=\"round\"></path><path d=\"M16.5 3.5a2.12 2.12 0 0 1 3 3L7 19l-4 1 1-4L16.5 3.5z\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linejoin=\"round\"></path>", 12.5, 24.0, c);
    }
    if id == 4 || id == 5 || id == 15 || id == 87 || id == 88 || id == 101 { // Copy / Duplicate / Paste
        return kui::pro_svg(ui, "<rect x=\"9\" y=\"9\" width=\"11\" height=\"11\" rx=\"2\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\"></rect><path d=\"M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\"></path>", 12.5, 24.0, c);
    }
    if id == 8 || id == 80 || id == 81 || id == 82 { // Terminal
        return kui::pro_icon(ui, kui::ProIcon.Terminal, 12.5, c);
    }
    if id == 14 || id == 83 || id == 25 || id == 35 || id == 30 || id == 32 { // Split / Sidebar
        return kui::pro_icon(ui, kui::ProIcon.SidebarRight, 12.5, c);
    }
    if id == 21 || id == 84 { // Search / Find
        return kui::pro_icon(ui, kui::ProIcon.Search, 12.5, c);
    }
    if id == 22 || id == 41 || id == 71 || id == 60 || id == 61 || id == 62 { // Git / Commit / Diff
        return kui::pro_icon(ui, kui::ProIcon.GitBranch, 12.5, c);
    }
    if id == 63 { // Pull
        return kui::pro_svg(ui, "<line x1=\"12\" y1=\"5\" x2=\"12\" y2=\"19\" stroke=\"currentColor\" stroke-width=\"1.9\" stroke-linecap=\"round\"></line><polyline points=\"19 12 12 19 5 12\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></polyline>", 12.5, 24.0, c);
    }
    if id == 64 { // Push
        return kui::pro_svg(ui, "<line x1=\"12\" y1=\"19\" x2=\"12\" y2=\"5\" stroke=\"currentColor\" stroke-width=\"1.9\" stroke-linecap=\"round\"></line><polyline points=\"5 12 12 5 19 12\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></polyline>", 12.5, 24.0, c);
    }
    if id == 66 || id == 67 { // Stash
        return kui::pro_svg(ui, "<polyline points=\"21 8 21 21 3 21 3 8\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linejoin=\"round\"></polyline><rect x=\"1\" y=\"3\" width=\"22\" height=\"5\" rx=\"1\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\"></rect><line x1=\"10\" y1=\"12\" x2=\"14\" y2=\"12\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linecap=\"round\"></line>", 12.5, 24.0, c);
    }
    if id == 72 || id == 121 { // Stage
        return kui::pro_icon(ui, kui::ProIcon.Plus, 12.5, c);
    }
    if id == 40 { // Save
        return kui::pro_svg(ui, "<path d=\"M19 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h11l5 5v11a2 2 0 0 1-2 2z\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linejoin=\"round\"></path><polyline points=\"17 21 17 13 7 13 7 21\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.7\"></polyline>", 12.5, 24.0, c);
    }
    if id == 51 || id == 53 { // Verify / Test (shield)
        return kui::pro_svg(ui, "<path d=\"M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linejoin=\"round\"></path>", 12.5, 24.0, c);
    }
    if id == 113 { // Collapse All
        return kui::pro_icon(ui, kui::ProIcon.ChevronUp, 12.5, c);
    }
    return kui_ui::div(ui).hidden();
}

fn render_context_menu_overlay(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64) -> kui_ui::El {
    let open = st.ctx_kind != ide_state::CTX_NONE;
    let alpha = kense_motion::sample_ctx_menu(open);
    if !open && alpha <= 0.01 {
        return kui_ui::div(ui).hidden();
    }
    var items: CtxItem[>..] = [];
    build_items(st, items);
    if items.len == 0 {
        return kui_ui::div(ui).hidden();
    }

    let p = kense_theme::palette();
    let eid_bg = kui_ui::eid_hash("kense-ctx-backdrop");
    let eid_surf = kui_ui::eid_hash("kense-ctx-surface");
    let eid_row_base = kui_ui::eid_hash("kense-ctx-row");

    if ui.was_clicked(eid_bg) {
        app_controller::close_context_menu(st);
        return kui_ui::div(ui).hidden();
    }

    // Estimate content-fitted menu dimensions & clamp cleanly inside viewport (formally verified clamp_flyout_coord!)
    var est_h: i64 = 10;
    for i in items.len {
        est_h += if items[i].is_sep { 11 } else { 26 };
    }
    let menu_w: i64 = compute_menu_width(items);
    let vw: i64 = if st.win_lw >= 120.0 { st.win_lw as! i64 } else { 1280 };
    let vh: i64 = if st.win_lh >= 120.0 { st.win_lh as! i64 } else { 800 };
    let px: f32 = ide_state::clamp_flyout_coord(st.ctx_x as! i64, menu_w, vw, 8);
    let py: f32 = ide_state::clamp_flyout_coord(st.ctx_y as! i64, est_h, vh, 8);

    // Map logical keyboard index (skipping separators & disabled items) and handle Enter confirmation
    var selectable: i64[>..] = [];
    for i in items.len {
        if !items[i].is_sep && !items[i].disabled { selectable.push(i); }
    }
    st.ctx_sel = floating_menu::selection(st.ctx_sel, selectable.len);
    if st.ctx_sel >= 0 {
        if st.ctx_confirm_req {
            st.ctx_confirm_req = false;
            execute_action(st, items[selectable[st.ctx_sel]].id, now_ms);
            return kui_ui::div(ui).hidden();
        }
    } else {
        st.ctx_confirm_req = false;
    }

    // Track hovered row for KUI gliding `pro_pill_indicator`
    var active_row_eid: u64 = 0;
    for si in selectable.len {
        let i = selectable[si];
        let reid = kui_ui::eid_index(eid_row_base, i);
        if ui.was_clicked(reid) {
            execute_action(st, items[i].id, now_ms);
            return kui_ui::div(ui).hidden();
        }
        if !st.ctx_keyboard && ui.is_hovered(reid) {
            active_row_eid = reid;
            st.ctx_sel = si;
        }
    }
    if active_row_eid == 0 && st.ctx_sel >= 0 && st.ctx_sel < selectable.len {
        active_row_eid = kui_ui::eid_index(eid_row_base, selectable[st.ctx_sel]);
    }

    let dy: f32 = 5.0 * (1.0 - alpha);
    var card = kui_ui::div(ui)
        .id_u64(eid_surf).absolute().top(py - dy).left(px).w(menu_w).p(4.0).rounded(8.0)
        .bg(p.bg_card).border_1().border_color(p.border_strong).shadow_lg().opacity(alpha)
        .relative().flex_col().gap(1.0);

    if active_row_eid != 0 {
        card = card.child(kui::pro_pill_indicator(ui, eid_surf, active_row_eid, 6.0, p.bg_hover, kgpui::transparent_black(), false));
    }

    var row_idx: i64 = 0;
    for i in items.len {
        let it = items[i];
        if it.is_sep {
            card = card.child(kui_ui::div(ui).w_full().h(1.0).mt(4.0).mb(4.0).bg(p.border));
            continue;
        }
        let reid = kui_ui::eid_index(eid_row_base, i);
        let stag = kense_motion::stagger_row_enter(st.ctx_open_ms, row_idx);
        let text_col = if it.disabled { p.ink_faint } else if it.danger { p.red } else { p.ink };
        let inner = kui_ui::div(ui)
            .id_u64(reid).w_full().h(26.0).px_pad(7.0).rounded(6.0)
            .cursor_pointer()
            .active_bg(if it.disabled { kgpui::transparent_black() } else { p.bg_active })
            .focus_ring(p.brand_blue)
            .relative().top(4.0 * (1.0 - stag)).opacity(if it.disabled { 0.48 * stag } else { stag })
            .flex_row().items_center().justify_between().gap(8.0)
            .child(
                kui_ui::div(ui).flex_row().items_center().gap(7.0).flex_1().overflow_hidden()
                    .child(
                        kui_ui::div(ui).w(15.0).flex_none().flex_row().items_center().justify_center()
                            .child(render_ctx_icon(ui, it, p.ink_muted, p))
                    )
                    .child(kui_ui::text_el(ui, it.label[..]).text_size(12.5).text_color(text_col).truncate())
            )
            .child(
                if it.shortcut.len > 0 {
                    kense_theme::kbd_inline_mac(ui, it.shortcut[..], p.ink_faint)
                } else {
                    kui_ui::div(ui).hidden()
                }
            );
        card = card.child(kense_motion::tactile_row(ui, reid, p.is_dark, inner));
        row_idx += 1;
    }

    kui_ui::div(ui)
        .overlay().absolute().z_index(94).top(0.0).left(0.0).right(0.0).bottom(0.0)
        .child(kui_ui::div(ui).id_u64(eid_bg).absolute().top(0.0).left(0.0).right(0.0).bottom(0.0))
        .child(card)
}
