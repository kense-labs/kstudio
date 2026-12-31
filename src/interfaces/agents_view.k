// Kense Interfaces Layer: Agents Mode Workspace (Pure KUI + KGPUI).
// Matches the dark studio Agents layout: top mode/tab bar, left slim icon rail,
// collapsible Sessions sidebar, centered Kense hero + Cloud/Local toggle + live composer,
// and dismissible Kense Agents feature banner.

namespace agents_view;

import std;
import kgpui;
import kui;
import src.domain.workspace;
import src.domain.skills_catalog;
import src.domain.agent_state;
import src.application.app_controller;
import src.interfaces.theme;
import src.interfaces.motion;
import src.interfaces.update_ui;
import src.interfaces.settings_view;
import src.interfaces.agents_pages;
import src.interfaces.ide_view;

fn rail_custom_btn(ui: kui_ui::Ui&, p: kense_theme::KensePalette, eid: u64, active: bool, icon_el: kui_ui::El) -> kui_ui::El {
    kui_ui::div(ui)
        .id_u64(eid).size(32.0).rounded(8.0).cursor_pointer()
        .bg(if active { p.bg_active } else { kgpui::transparent_black() })
        .hover_bg(p.bg_hover)
        .flex_row().items_center().justify_center()
        .child(icon_el)
}

fn rail_btn(ui: kui_ui::Ui&, p: kense_theme::KensePalette, eid: u64, icon: kui::ProIcon, active: bool) -> kui_ui::El {
    rail_custom_btn(
        ui, p, eid, active,
        kense_theme::activity_icon(ui, icon, 16.5, if active { p.ink } else { p.ink_muted }, active, p.bg_active),
    )
}

fn render_bot_illustration(ui: kui_ui::Ui&, p: kense_theme::KensePalette) -> kui_ui::El {
    // Stylized miniature Kense Bot cluster echoing the vibrant hero bots in the feature card
    kui_ui::div(ui)
        .flex_row().items_center().gap(4.0)
        .child(
            kui_ui::div(ui).w(18.0).h(18.0).rounded(5.0).bg(kui_ui::rgb(0xF59E0B))
                .flex_row().items_center().justify_center().gap(2.0)
                .child(kui_ui::div(ui).size(3.5).rounded_full().bg(p.black))
                .child(kui_ui::div(ui).size(3.5).rounded_full().bg(p.black))
        )
        .child(
            kui_ui::div(ui).w(24.0).h(24.0).rounded(7.0).bg(kui_ui::rgb(0x38BDF8))
                .flex_row().items_center().justify_center()
                .child(
                    kui_ui::div(ui).w(16.0).h(11.0).rounded(4.0).bg(p.black)
                        .flex_row().items_center().justify_center().gap(3.0)
                        .child(kui_ui::div(ui).size(4.0).rounded_full().bg(kui_ui::rgb(0x7DD3FC)))
                        .child(kui_ui::div(ui).size(4.0).rounded_full().bg(kui_ui::rgb(0x7DD3FC)))
                )
        )
        .child(
            kui_ui::div(ui).w(34.0).h(34.0).rounded(10.0)
                .bg_gradient(p.brand_blue, kui_ui::rgb(0x38BDF8), 0.6, true)
                .shadow_md()
                .flex_row().items_center().justify_center()
                .child(
                    kui_ui::div(ui).w(24.0).h(16.0).rounded(5.0).bg(p.black)
                        .flex_row().items_center().justify_center().gap(4.0)
                        .child(kui_ui::div(ui).w(5.5).h(6.5).rounded(2.5).bg(p.white))
                        .child(kui_ui::div(ui).w(5.5).h(6.5).rounded(2.5).bg(p.white))
                )
        )
        .child(
            kui_ui::div(ui).w(22.0).h(22.0).rounded(6.0).bg(kui_ui::rgb(0x6366F1))
                .flex_row().items_center().justify_center().gap(2.5)
                .child(kui_ui::div(ui).size(4.0).rounded_full().bg(p.white))
                .child(kui_ui::div(ui).size(4.0).rounded_full().bg(p.white))
        )
        .child(
            kui_ui::div(ui).w(17.0).h(17.0).rounded(5.0).bg(kui_ui::rgb(0xEC4899))
                .flex_row().items_center().justify_center().gap(2.0)
                .child(kui_ui::div(ui).size(3.5).rounded_full().bg(p.white))
                .child(kui_ui::div(ui).size(3.5).rounded_full().bg(p.white))
        )
}

fn render_agents_composer(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64, compact: bool) -> kui_ui::El {
    let p = kense_theme::palette();
    let eid_box    = kui_ui::eid_hash("kense-agents-composer-box");
    let eid_send   = kui_ui::eid_hash("kense-agents-send-btn");
    let eid_target = kui_ui::eid_hash("kense-agents-footer-target");
    let eid_folder = kui_ui::eid_hash("kense-agents-footer-folder");
    let eid_model  = kui_ui::eid_hash("kense-agents-footer-model");
    let eid_attach = kui_ui::eid_hash("kense-agents-attach");

    if ui.was_clicked(eid_box) {
        st.active_input = app_controller::INPUT_AGENTS_PROMPT;
    }
    if ui.was_clicked(eid_send) {
        if st.agent_running { app_controller::cancel_active_agent(st, now_ms); }
        else { app_controller::submit_prompt(st, false, now_ms); }
    }
    if ui.was_clicked(eid_target) {
        st.run_target = if st.run_target == kense_workspace::TARGET_LOCAL {
            kense_workspace::TARGET_CLOUD
        } else {
            kense_workspace::TARGET_LOCAL
        };
    }
    if ui.was_clicked(eid_folder) || ui.was_clicked(eid_attach) {
        app_controller::choose_folder_dialog(st, now_ms);
    }
    if ui.was_clicked(eid_model) {
        st.harness_idx = (st.harness_idx + 1) % skills_catalog::HARNESS_COUNT;
        st.prefs_dirty = true;
    }

    let focused = st.active_input == app_controller::INPUT_AGENTS_PROMPT;
    let has_text = st.agents_prompt.len > 0;
    let caret_on = ((now_ms / 520) % 2) == 0;

    var prompt_line = kui_ui::div(ui).w_full().flex_row().items_center().justify_between().gap(8.0);
    if has_text {
        var prompt_display: u8[>..] = [];
        prompt_display.append(st.agents_prompt[..]);
        if focused && caret_on { prompt_display.push('|'); }
        prompt_line = prompt_line.child(
            kui_ui::text_el(ui, prompt_display[..]).text_size(14.5).text_color(p.ink)
        );
    } else {
        prompt_line = prompt_line
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Tip: Change KStudio's model and capabilities", "提示：切换 KStudio 模型与能力")).text_size(14.5).text_color(p.ink_muted))
            .child(
                kui_ui::div(ui).flex_row().items_center().gap(4.0).flex_none()
                    .child(kense_theme::kbd_cap(ui, "Cmd"))
                    .child(kense_theme::kbd_cap(ui, "/"))
            );
    }

    let target_label = if st.run_target == kense_workspace::TARGET_CLOUD { "Cloud" } else { "Local" };
    let folder_label = if st.folder_open && st.folder_name.len > 0 {
        st.folder_name[..]
    } else {
        kense_theme::tr(st.zh, "Choose a folder", "选择文件夹")
    };

    kui_ui::div(ui)
        .w_full().rounded(15.0).bg(p.bg_composer)
        .border_1().border_color(if focused { p.border_strong } else { p.border })
        .p(5.0).flex_col().gap(2.0)
        // Inner editable text card
        .child(
            kui_ui::div(ui)
                .id_u64(eid_box).w_full().min_h(if compact { 76.0 } else { 108.0 })
                .rounded(11.0).bg(p.bg_composer_in)
                .border_1().border_color(if focused { p.brand_blue.with_alpha(0.45) } else { p.border_strong.with_alpha(0.55) })
                .p(14.0).cursor_text()
                .flex_col().justify_between().gap(10.0)
                .child(prompt_line)
                .child(
                    kui_ui::div(ui).w_full().flex_row().items_center().justify_between()
                        .child(
                            kui_ui::div(ui)
                                .id_u64(eid_attach).size(26.0).rounded(7.0).cursor_pointer()
                                .hover_bg(p.bg_active).flex_row().items_center().justify_center()
                                .child(kui::pro_icon(ui, kui::ProIcon.Plus, 15.0, p.ink_muted))
                        )
                        .child(
                            kui_ui::div(ui).flex_row().items_center().gap(8.0)
                                .child(
                                    kui_ui::div(ui).size(26.0).rounded(7.0).cursor_pointer()
                                        .hover_bg(p.bg_active).flex_row().items_center().justify_center()
                                        .child(kui::pro_icon(ui, kui::ProIcon.Mic, 14.5, p.ink_muted))
                                )
                                .child(
                                    kui_ui::div(ui)
                                        .id_u64(eid_send).size(28.0).rounded_full().cursor_pointer()
                                        .bg(if st.agent_running { p.red } else if has_text { p.brand_blue } else { p.send_idle_bg })
                                        .hover_bg(if st.agent_running { p.red } else if has_text { p.action_blue_h } else { p.border_strong })
                                        .flex_row().items_center().justify_center()
                                        .child(kui::pro_icon(ui, if st.agent_running { kui::ProIcon.Close } else { kui::ProIcon.ArrowUp }, 14.5, if st.agent_running || has_text { p.white } else { p.send_idle_fg }))
                                )
                        )
                )
        )
        // Attached footer toolbar (Local ▾ | Choose a folder | Kense Local)
        .child(
            kui_ui::div(ui).w_full().h(38.0).px_pad(8.0).flex_row().items_center().gap(10.0)
                .child(
                    kui_ui::div(ui)
                        .id_u64(eid_target).h(28.0).px_pad(8.0).rounded(7.0).cursor_pointer()
                        .hover_bg(p.bg_hover).flex_row().items_center().gap(6.0)
                        .child(kui::pro_icon(ui, if st.run_target == kense_workspace::TARGET_CLOUD { kui::ProIcon.Globe } else { kui::ProIcon.Terminal }, 14.0, p.ink_muted))
                        .child(kui_ui::text_el(ui, target_label).text_size(13.0).font_medium().text_color(p.ink_secondary))
                        .child(kui::pro_icon(ui, kui::ProIcon.ChevronDown, 11.5, p.ink_faint))
                )
                .child(
                    kui_ui::div(ui)
                        .id_u64(eid_folder).h(28.0).px_pad(11.0).rounded(7.0).cursor_pointer()
                        .bg(p.bg_composer_in).hover_bg(p.bg_active)
                        .border_1().border_color(p.border)
                        .flex_row().items_center().gap(6.0)
                        .child(kui::pro_icon(ui, kui::ProIcon.ProjectFolder, 14.0, if st.folder_open { p.brand_blue } else { p.ink_secondary }))
                        .child(kui_ui::text_el(ui, folder_label).text_size(13.0).font_medium().text_color(p.ink))
                )
                .child(
                    kui_ui::div(ui)
                        .id_u64(eid_model).h(28.0).px_pad(8.0).rounded(7.0).cursor_pointer()
                        .hover_bg(p.bg_hover).flex_row().items_center().gap(6.0)
                        .child(
                            kui_ui::div(ui).size(6.5).rounded_full().bg(
                                if (st.installed_harnesses & ((1 as u32) << (st.harness_idx as u32))) != 0 { p.green } else { p.ink_faint }
                            )
                        )
                        .child(kense_theme::kense_inline_mark(ui, 14.0))
                        .child(kui_ui::text_el(ui, skills_catalog::harness_name(st.harness_idx)).text_size(13.0).text_color(p.ink_secondary))
                )
                .child(
                    kui_ui::div(ui)
                        .id_u64(kui_ui::eid_hash("kense-ag-wt-tog")).h(26.0).px_pad(8.0).rounded(7.0).cursor_pointer()
                        .bg(if st.agent_use_worktree { p.brand_blue.with_alpha(0.16) } else { kgpui::transparent_black() })
                        .hover_bg(p.bg_hover).border_1().border_color(if st.agent_use_worktree { p.brand_blue } else { p.border })
                        .flex_row().items_center().gap(4.0)
                        .child(kui::pro_icon(ui, kui::ProIcon.GitBranch, 12.0, if st.agent_use_worktree { p.brand_blue } else { p.ink_faint }))
                        .child(kui_ui::text_el(ui, "Worktree").text_size(11.5).text_color(if st.agent_use_worktree { p.brand_blue } else { p.ink_muted }))
                )
        )
}

fn render_agents(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64) -> kui_ui::El {
    let p = kense_theme::palette();

    // Element IDs
    let eid_toggle_sb  = kui_ui::eid_hash("kense-ag-toggle-sb");
    let eid_tab_home   = kui_ui::eid_hash("kense-ag-tab-home");
    let eid_tab_plus   = kui_ui::eid_hash("kense-ag-tab-plus");
    let eid_new_sess   = kui_ui::eid_hash("kense-ag-new-sess");
    let eid_cloud      = kui_ui::eid_hash("kense-ag-target-cloud");
    let eid_local      = kui_ui::eid_hash("kense-ag-target-local");
    let eid_banner_cta = kui_ui::eid_hash("kense-ag-banner-cta");
    let eid_banner_x   = kui_ui::eid_hash("kense-ag-banner-close");
    let eid_avatar     = kui_ui::eid_hash("kense-ag-avatar");
    let eid_lang_pill  = kui_ui::eid_hash("kense-ag-lang-pill");
    let eid_rail_base  = kui_ui::eid_hash("kense-ag-rail");
    let eid_sess_base  = kui_ui::eid_hash("kense-ag-sess-row");
    let eid_more_bg    = kui_ui::eid_hash("kense-ag-more-backdrop");
    let eid_more_item  = kui_ui::eid_hash("kense-ag-more-item");
    let eid_help_btn   = kui_ui::eid_hash("kense-ag-help");
    let eid_shapes_btn = kui_ui::eid_hash("kense-ag-shapes");
    let eid_settings   = kui_ui::eid_hash("kense-ag-settings");

    // Process interactions
    if ui.was_clicked(eid_toggle_sb) {
        st.agents_sidebar = !st.agents_sidebar;
        st.sidebar_peek = false;
        st.sidebar_peek_leave_ms = 0;
    }
    if ui.was_clicked(eid_lang_pill) {
        st.zh = !st.zh;
        ui.chinese = st.zh;
    }
    if ui.was_clicked(eid_tab_home) { app_controller::start_new_session(st); }
    if ui.was_clicked(eid_tab_plus) || ui.was_clicked(eid_new_sess) {
        app_controller::start_new_session(st);
    }
    if ui.was_clicked(eid_cloud) { st.run_target = kense_workspace::TARGET_CLOUD; }
    if ui.was_clicked(eid_local) { st.run_target = kense_workspace::TARGET_LOCAL; }
    if ui.was_clicked(eid_banner_x) { st.show_promo_banner = false; }
    if ui.was_clicked(eid_banner_cta) {
        st.mode = kense_workspace::MODE_IDE;
        st.active_input = app_controller::INPUT_IDE_PROMPT;
    }
    if ui.was_clicked(eid_avatar) {
        st.user_menu_open = !st.user_menu_open;
        st.more_menu_open = false;
    }
    if ui.was_clicked(eid_settings) {
        st.more_menu_open = false;
        st.user_menu_open = false;
        app_controller::open_settings(st, false);
    }
    if ui.was_clicked(eid_help_btn) {
        st.more_menu_open = false;
        app_controller::show_toast(st, kense_theme::tr(st.zh, "Cmd+B: Sidebar · Cmd+P: Quick Open · Cmd+Shift+T: Theme", "Cmd+B 侧边栏 · Cmd+P 快捷搜索 · Cmd+Shift+T 切换主题"), now_ms);
    }
    if ui.was_clicked(eid_shapes_btn) {
        st.more_menu_open = false;
        st.quick_open_visible = true;
        st.active_input = app_controller::INPUT_QUICK_SEARCH;
    }
    if ui.was_clicked(eid_more_bg) {
        st.more_menu_open = false;
    }
    for mi in 0..4 {
        if ui.was_clicked(kui_ui::eid_index(eid_more_item, mi)) {
            st.agents_nav = kense_workspace::AGENTS_NAV_REVIEW + (mi as! i32);
            st.more_menu_open = false;
            st.sidebar_peek = false;
            st.sidebar_peek_leave_ms = 0;
            let toast_lbl = if mi == 0 {
                kense_theme::tr(st.zh, "Review — Pull requests & diffs", "代码审查 — PR 与变更对比")
            } else if mi == 1 {
                kense_theme::tr(st.zh, "Automations — Scheduled workflows", "自动化 — 定时与触发工作流")
            } else if mi == 2 {
                kense_theme::tr(st.zh, "Wiki — Repository knowledge base", "Wiki — 仓库知识库")
            } else {
                kense_theme::tr(st.zh, "Apps — Connected integrations", "应用 — 已连接扩展与集成")
            };
            app_controller::show_toast(st, toast_lbl, now_ms);
        }
    }
    for i in 0..5 {
        let rid = kui_ui::eid_index(eid_rail_base, i);
        if ui.was_clicked(rid) {
            if i == kense_workspace::AGENTS_NAV_MORE {
                st.more_menu_open = !st.more_menu_open;
                st.user_menu_open = false;
                st.update_popover_open = false;
            } else {
                st.more_menu_open = false;
                st.agents_nav = i as! i32;
                if i == kense_workspace::AGENTS_NAV_HOME {
                    st.active_session_idx = -1;
                }
            }
        } else if !st.agents_sidebar && st.sidebar_peek && !st.more_menu_open && ui.is_hovered(rid) && i != kense_workspace::AGENTS_NAV_MORE {
            st.agents_nav = i as! i32;
        }
    }
    for i in st.sessions.len {
        if ui.was_clicked(kui_ui::eid_index(eid_sess_base, i)) {
            st.active_session_idx = i;
            st.active_input = app_controller::INPUT_AGENTS_PROMPT;
            st.sidebar_peek = false;
            st.sidebar_peek_leave_ms = 0;
        }
    }

    // 1. Top Frameless Chrome Bar (40px) — native traffic lights + sidebar + arrows + "Agents ▾" + Tabs
    let topbar = kui_ui::div(ui)
        .w_full().h(40.0).flex_none().bg(p.bg_chrome).border_b_1().border_color(p.border)
        .px_pad(10.0).flex_row().items_center().justify_between()
        .child(
            kui_ui::div(ui).flex_row().items_center().gap(6.0)
                // Reserve clean space for native macOS traffic lights (x = 16, 36, 56)
                .child(kui_ui::div(ui).w(70.0).h(14.0).flex_none())
                .child(
                    kui_ui::div(ui).id_u64(eid_toggle_sb).size(28.0).rounded(6.0).cursor_pointer()
                        .hover_bg(p.bg_hover).flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.SidebarLeft, 15.0, p.ink_muted))
                )
                .child(
                    kui_ui::div(ui).size(26.0).rounded(6.0).flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.ArrowLeft, 14.0, p.ink_faint))
                )
                .child(
                    kui_ui::div(ui).size(26.0).rounded(6.0).flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.ArrowRight, 14.0, p.ink_faint))
                )
                // 2-Icon Mode Switcher (Agents <-> IDE) with hover Tooltip
                .child(kense_theme::render_mode_switcher(ui, st))
                // Active Tab ("⌂ Home")
                .child(
                    kui_ui::div(ui)
                        .id_u64(eid_tab_home).h(28.0).w(156.0).px_pad(11.0).rounded(7.0).cursor_pointer()
                        .bg(p.bg_composer_in).border_1().border_color(p.border_strong.with_alpha(0.6))
                        .flex_row().items_center().gap(7.0)
                        .child(kui::pro_icon(ui, kui::ProIcon.Home, 14.0, p.ink_secondary))
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Home", "主页")).text_size(13.5).font_medium().text_color(p.ink))
                )
                // New Tab "+"
                .child(
                    kui_ui::div(ui).id_u64(eid_tab_plus).size(28.0).rounded(6.0).cursor_pointer()
                        .hover_bg(p.bg_hover).flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.Plus, 15.0, p.ink_muted))
                )
        )
        .child(
            kui_ui::div(ui).flex_row().items_center().gap(6.0)
                .child(
                    kui_ui::div(ui)
                        .id_u64(eid_lang_pill).h(28.0).px_pad(10.0).rounded_full().cursor_pointer()
                        .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border)
                        .flex_row().items_center().gap(5.0)
                        .child(kui::pro_icon(ui, kui::ProIcon.Globe, 12.5, p.ink_muted))
                        .child(kui_ui::text_el(ui, if st.zh { "中文" } else { "EN" }).text_size(12.5).font_medium().text_color(p.ink_secondary))
                )
        );

    // 2. Leftmost Slim Icon Rail (44px, icons & popovers aligned with Devin Desktop)
    let user_init = "K";
    let more_active = st.more_menu_open || st.agents_nav >= kense_workspace::AGENTS_NAV_REVIEW;
    let bots_active = st.agents_nav == kense_workspace::AGENTS_NAV_BOTS;
    let sec_active  = st.agents_nav == kense_workspace::AGENTS_NAV_SECURITY;
    let rail = kui_ui::div(ui)
        .w(44.0).h_full().flex_none().bg(p.bg_rail).border_r_1().border_color(p.border)
        .pt(10.0).pb(12.0).flex_col().items_center().justify_between()
        .child(
            kui_ui::div(ui).flex_col().items_center().gap(8.0)
                .child(rail_btn(ui, p, kui_ui::eid_index(eid_rail_base, 0), kui::ProIcon.Search, st.agents_nav == kense_workspace::AGENTS_NAV_SEARCH))
                .child(rail_btn(ui, p, kui_ui::eid_index(eid_rail_base, 1), kui::ProIcon.Home, st.agents_nav == kense_workspace::AGENTS_NAV_HOME))
                .child(rail_custom_btn(
                    ui, p, kui_ui::eid_index(eid_rail_base, 2), bots_active,
                    kense_theme::devin_bot_icon(ui, 17.5, if bots_active { p.ink } else { p.ink_muted }, bots_active, p.bg_active),
                ))
                .child(rail_custom_btn(
                    ui, p, kui_ui::eid_index(eid_rail_base, 3), sec_active,
                    kense_theme::devin_shield_icon(ui, 17.0, if sec_active { p.ink } else { p.ink_muted }, sec_active, p.bg_active),
                ))
                .child(rail_btn(ui, p, kui_ui::eid_index(eid_rail_base, 4), kui::ProIcon.MoreHorizontal, more_active))
        )
        .child(
            kui_ui::div(ui).flex_col().items_center().gap(8.0)
                .child(rail_custom_btn(ui, p, eid_help_btn, false, kense_theme::devin_help_icon(ui, 16.5, p.ink_muted)))
                .child(rail_custom_btn(ui, p, eid_shapes_btn, false, kense_theme::devin_shapes_icon(ui, 16.5, p.ink_muted)))
                .child(kense_theme::render_rail_theme_btn(ui, st))
                .child(update_ui::render_rail_update_btn(ui, st))
                .child(rail_btn(ui, p, eid_settings, kui::ProIcon.Settings, st.user_menu_open))
                // Workspace Menu Avatar Circle ("K" in cyan)
                .child(
                    kui_ui::div(ui)
                        .id_u64(eid_avatar).size(30.0).rounded_full().cursor_pointer()
                        .bg(p.cyan_avatar).hover_bg(kui_ui::rgb(0x63C8E6))
                        .flex_row().items_center().justify_center()
                        .child(kui_ui::text_el(ui, user_init).text_size(13.5).font_bold().text_color(p.black))
                )
        );

    // 3. Left Secondary Sessions Sidebar (256px, collapsible)
    var count_str: u8[..16] = "";
    format(count_str, st.sessions.len);

    if ui.was_clicked(kui_ui::eid_hash("kense-ag-wt-tog")) {
        st.agent_use_worktree = !st.agent_use_worktree;
        app_controller::show_toast(st, if st.agent_use_worktree {
            kense_theme::tr(st.zh, "已开启会话级 Git Worktree 隔离", "Enabled per-session Git worktree isolation")
        } else {
            kense_theme::tr(st.zh, "已关闭 Git Worktree 隔离", "Disabled Git worktree isolation")
        }, now_ms);
    }
    var sess_list = kui_ui::div(ui).w_full().flex_col().gap(4.0);
    if st.sessions.len == 0 {
        sess_list = sess_list.child(
            kui_ui::div(ui).w_full().px_pad(24.0).py_pad(8.0)
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "No sessions", "暂无会话")).text_size(13.0).text_color(p.ink_faint))
        );
    } else {
        // Pinned sessions first, skip archived sessions, show live status color + worktree branch badge
        for pass in 0..2 {
            for i in st.sessions.len {
                let s = st.sessions[i];
                if s.archived { continue; }
                if (pass == 0 && !s.pinned) || (pass == 1 && s.pinned) { continue; }
                let active = st.active_session_idx == i;
                let dot_col = if st.agent_running && active { p.brand_blue }
                              else if s.status[..] == "Error" { p.red }
                              else if s.branch_name.len > 0 { p.amber }
                              else { p.green };
                sess_list = sess_list.child(
                    kui_ui::div(ui)
                        .id_u64(kui_ui::eid_index(eid_sess_base, i))
                        .w_full().px_pad(10.0).py_pad(9.0).rounded(8.0).cursor_pointer()
                        .bg(if active { p.bg_active } else { kgpui::transparent_black() })
                        .hover_bg(p.bg_hover)
                        .flex_col().gap(3.0)
                        .child(
                            kui_ui::div(ui).w_full().flex_row().items_center().justify_between().gap(6.0)
                                .child(
                                    kui_ui::div(ui).flex_row().items_center().gap(4.0).flex_1().overflow_hidden()
                                        .child(if s.pinned { kui_ui::text_el(ui, "★").text_size(10.0).text_color(p.amber) } else { kui_ui::div(ui).hidden() })
                                        .child(kui_ui::text_el(ui, s.title[..]).text_size(13.5).font_medium().text_color(if active { p.ink } else { p.ink_secondary }).truncate())
                                )
                                .child(kui_ui::div(ui).size(6.0).rounded_full().bg(dot_col))
                        )
                        .child(
                            kui_ui::div(ui).flex_row().items_center().gap(6.0)
                                .child(kui_ui::text_el(ui, if s.target == kense_workspace::TARGET_CLOUD { "Cloud" } else { "Local" }).text_size(12.0).text_color(p.ink_faint))
                                .child(if s.branch_name.len > 0 { kui_ui::text_el(ui, s.branch_name[..]).text_size(10.5).font_mono().text_color(p.brand_blue).truncate() } else { kui_ui::div(ui).hidden() })
                        )
                );
            }
        }
    }

    let sb_full_w: f32 = st.agents_sidebar_w;
    let sb_prog = kense_motion::sample_agents_sidebar(st.agents_sidebar);
    let sb_vis_w: f32 = sb_full_w * sb_prog;
    let peek_prog = kense_motion::sample_agents_peek(!st.agents_sidebar && st.sidebar_peek);
    let peek_vis_w: f32 = sb_full_w * peek_prog;
    let sb_resizing = st.resize_target == app_controller::RESIZE_AGENTS_SIDEBAR ||
                      st.resize_hover == app_controller::RESIZE_AGENTS_SIDEBAR;

    let sb_title = if st.agents_nav == kense_workspace::AGENTS_NAV_BOTS {
        kense_theme::tr(st.zh, "Bots", "智能体 Bots")
    } else if st.agents_nav == kense_workspace::AGENTS_NAV_SECURITY {
        kense_theme::tr(st.zh, "Security", "安全与权限")
    } else if st.agents_nav == kense_workspace::AGENTS_NAV_REVIEW {
        kense_theme::tr(st.zh, "Review", "审查")
    } else if st.agents_nav == kense_workspace::AGENTS_NAV_AUTOMATIONS {
        kense_theme::tr(st.zh, "Automations", "自动化")
    } else if st.agents_nav == kense_workspace::AGENTS_NAV_WIKI {
        kense_theme::tr(st.zh, "Wiki", "Wiki")
    } else if st.agents_nav == kense_workspace::AGENTS_NAV_APPS {
        kense_theme::tr(st.zh, "Apps", "应用")
    } else {
        kense_theme::tr(st.zh, "Sessions", "会话")
    };

    let sessions_sidebar = kui_ui::div(ui)
        .w(sb_full_w).h_full().flex_none().bg(p.bg_panel)
        .p(12.0).flex_col().gap(10.0)
        .child(
            kui_ui::div(ui).w_full().flex_row().items_center().justify_between().px_pad(2.0)
                .child(kui_ui::text_el(ui, sb_title).text_size(14.5).font_semibold().text_color(p.ink))
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(10.0)
                        .child(kui::pro_icon(ui, kui::ProIcon.Inbox, 15.0, p.ink_muted))
                        .child(kui::pro_icon(ui, kui::ProIcon.Sliders, 15.0, p.ink_muted))
                        .child(kui::pro_icon(ui, kui::ProIcon.MoreHorizontal, 15.0, p.ink_muted))
                )
        )
        .child(
            kui_ui::div(ui)
                .id_u64(eid_new_sess).w_full().h(38.0).px_pad(12.0).rounded(8.0).cursor_pointer()
                .bg(p.bg_card).hover_bg(p.bg_hover)
                .border_1().border_color(p.border)
                .flex_row().items_center().gap(8.0)
                .child(kui::pro_icon(ui, kui::ProIcon.Plus, 15.0, p.ink_secondary))
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "New session", "新建会话")).text_size(13.5).font_medium().text_color(p.ink))
        )
        .child(
            kui_ui::div(ui).w_full().pt(4.0).flex_col().gap(4.0)
                .child(
                    kui_ui::div(ui).w_full().px_pad(4.0).py_pad(4.0).flex_row().items_center().gap(6.0)
                        .child(kui::pro_icon(ui, kui::ProIcon.Clock, 14.0, p.ink_muted))
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Recent", "最近")).text_size(13.0).font_medium().text_color(p.ink_secondary))
                        .child(kui_ui::text_el(ui, count_str[..]).text_size(12.5).text_color(p.ink_faint))
                )
                .child(sess_list)
        );

    // 4. Main Center Stage: Devin-Style Dedicated Pages OR Home Hero OR Active Streaming Transcript
    var center_stage = kui_ui::div(ui).flex_1().h_full().bg(p.bg_canvas);

    if st.agents_nav != kense_workspace::AGENTS_NAV_HOME {
        center_stage = center_stage.flex_col().items_center().overflow_hidden()
            .child(agents_pages::render_devin_page(ui, st, now_ms));
    } else if st.active_session_idx < 0 || st.active_session_idx >= st.sessions.len {
        let is_cloud = st.run_target == kense_workspace::TARGET_CLOUD;
        var hero_col = kui_ui::div(ui).w(616.0).flex_col().gap(14.0)
            // Brand title row: "Kense" + "Cloud | Local" toggle pill
            .child(
                kui_ui::div(ui).w_full().flex_row().items_center().justify_between().px_pad(2.0)
                    .child(
                        kui_ui::div(ui).flex_row().items_center().gap(10.0)
                            .child(kense_theme::kense_inline_mark(ui, 24.0))
                            .child(kui_ui::text_el(ui, "KStudio").text_size(24.0).font_bold().text_color(p.ink))
                    )
                    .child(
                        // KUI critically damped sliding segmented control (Cloud <-> Local)
                        kui_ui::div(ui)
                            .relative().p(3.0).rounded(10.0).bg(p.bg_composer).border_1().border_color(p.border)
                            .flex_row().items_center().gap(2.0)
                            .child(
                                kui_ui::div(ui)
                                    .absolute().top(3.0)
                                    .left(3.0 + 70.0 * kense_motion::sample_target_pill(!is_cloud))
                                    .w(68.0).h(30.0).rounded(7.0)
                                    .bg(p.pill_active)
                                    .border_1().border_color(p.border_strong.with_alpha(0.6))
                                    .shadow_sm()
                            )
                            .child(
                                kui_ui::div(ui)
                                    .id_u64(eid_cloud).w(68.0).h(30.0).rounded(7.0).cursor_pointer()
                                    .flex_row().items_center().justify_center()
                                    .child(kui_ui::text_el(ui, "Cloud").text_size(13.5).font_medium().text_color(if is_cloud { p.ink } else { p.ink_muted }))
                            )
                            .child(
                                kui_ui::div(ui)
                                    .id_u64(eid_local).w(68.0).h(30.0).rounded(7.0).cursor_pointer()
                                    .flex_row().items_center().justify_center()
                                    .child(kui_ui::text_el(ui, "Local").text_size(13.5).font_medium().text_color(if !is_cloud { p.ink } else { p.ink_muted }))
                            )
                    )
            )
            // Main Composer Card
            .child(render_agents_composer(ui, st, now_ms, false))
            ;

        // Dismissible Promo Card ("Introducing Kense Agents")
        if st.show_promo_banner {
            hero_col = hero_col.child(
                kui_ui::div(ui)
                    .w_full().h(88.0).px_pad(20.0).rounded(14.0)
                    .bg(p.bg_card).border_1().border_color(p.border_strong.with_alpha(0.75))
                    .flex_row().items_center().justify_between()
                    .child(
                        kui_ui::div(ui).flex_col().gap(6.0)
                            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Introducing KStudio Agents", "全新 KStudio 智能体工作台")).text_size(15.0).font_semibold().text_color(p.ink))
                            .child(
                                kui_ui::div(ui).id_u64(eid_banner_cta).cursor_pointer().flex_row().items_center().gap(3.0)
                                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Check them out", "立即体验 IDE 模式")).text_size(13.5).font_medium().text_color(p.action_blue).whitespace_nowrap())
                                    .child(kui::pro_icon(ui, kui::ProIcon.ArrowRight, 14.0, p.action_blue))
                            )
                    )
                    .child(
                        kui_ui::div(ui).flex_row().items_center().gap(12.0)
                            .child(render_bot_illustration(ui, p))
                            .child(
                                kui_ui::div(ui).id_u64(eid_banner_x).size(22.0).rounded(6.0).cursor_pointer()
                                    .hover_bg(p.bg_hover).flex_row().items_center().justify_center()
                                    .child(kui::pro_icon(ui, kui::ProIcon.Close, 13.0, p.ink_muted))
                            )
                    )
            );
        }

        center_stage = center_stage
            .flex_col().items_center().justify_center().p(24.0)
            .child(hero_col);
    } else {
        // Active Session Conversational View
        let active_s = st.sessions[st.active_session_idx];
        var transcript = kui_ui::div(ui).w_full().flex_1().overflow_y_scroll().px_pad(28.0).py_pad(20.0).flex_col().gap(14.0);
        for i in st.messages.len {
            let m = st.messages[i];
            if m.session_id != active_s.id { continue; }
            let is_user = m.role == kense_workspace::ROLE_USER;
            let full_txt = app_controller::message_text(st, m);
            var msg_card = kui_ui::div(ui)
                .w_full().p(14.0).rounded(12.0)
                .bg(if is_user { p.bg_composer_in } else { p.bg_card })
                .border_1().border_color(if is_user { p.border_strong } else { p.border })
                .flex_col().gap(6.0)
                .child(
                    kui_ui::div(ui).flex_row().items_center().justify_between().gap(8.0)
                        .child(
                            kui_ui::div(ui).flex_row().items_center().gap(8.0)
                                .child(
                                    if is_user {
                                        kui_ui::div(ui).size(18.0).rounded_full().bg(p.cyan_avatar)
                                            .flex_row().items_center().justify_center()
                                            .child(kui_ui::text_el(ui, user_init).text_size(10.0).font_bold().text_color(p.black))
                                    } else {
                                        kense_theme::kense_inline_mark(ui, 16.0)
                                    }
                                )
                                .child(kui_ui::text_el(ui, m.meta[..]).text_size(12.5).font_semibold().text_color(p.ink_secondary))
                        )
                        .child(
                            if !is_user && st.agent_running && i == st.agent_stream_msg_idx {
                                kui_ui::text_el(ui, kense_theme::tr(st.zh, "● Streaming...", "● 生成中...")).text_size(11.0).font_medium().text_color(p.brand_blue)
                            } else {
                                kui_ui::div(ui).hidden()
                            }
                        )
                );
            if !is_user {
                var tool_row = kui_ui::div(ui).w_full().flex_row().flex_wrap().gap(5.0);
                var has_tools = false;
                for ti in st.agent_tools.len {
                    let tev = st.agent_tools[ti];
                    if tev.session_id == active_s.id && tev.msg_idx == i {
                        has_tools = true;
                        var tlbl: u8[..128] = "";
                        tlbl.append(tev.name[..]);
                        if tev.target.len > 0 {
                            tlbl.append(" · ");
                            let rem = 120 - tlbl.len;
                            let tn = if tev.target.len > rem { rem } else { tev.target.len };
                            if tn > 0 { tlbl.append(tev.target[0..tn]); }
                        }
                        tool_row = tool_row.child(
                            kui_ui::div(ui).px_pad(7.0).py_pad(2.0).rounded(5.0).bg(p.bg_active).border_1().border_color(p.border)
                                .child(kui_ui::text_el(ui, tlbl[..]).text_size(10.5).font_mono().text_color(if tev.status == agent_state::TOOL_DONE { p.green } else { p.brand_blue }))
                        );
                    }
                }
                if has_tools { msg_card = msg_card.child(tool_row); }
            }
            msg_card = msg_card.child(kui_ui::text_el(ui, if full_txt.len > 0 { full_txt } else if st.agent_running { kense_theme::tr(st.zh, "Thinking...", "思考中...") } else { "" }).text_size(14.0).text_color(p.ink));
            // Action bars for ALL fenced code blocks (up to 4) + Retry on assistant replies
            if !is_user && full_txt.len > 0 {
                var blocks: agent_state::CodeBlockSpan[>..] = [];
                agent_state::extract_code_blocks(full_txt, blocks);
                let bmax = if blocks.len > 4 { 4 } else { blocks.len };
                let eid_ac_cpy = kui_ui::eid_hash("kense-ag-cb-cpy");
                let eid_ac_dif = kui_ui::eid_hash("kense-ag-cb-dif");
                let eid_ac_app = kui_ui::eid_hash("kense-ag-cb-app");
                for bi in bmax {
                    let blk = blocks[bi];
                    let code_s = full_txt[blk.start_off..blk.end_off];
                    let key = i * 8 + bi;
                    let ce = kui_ui::eid_index(eid_ac_cpy, key);
                    let de = kui_ui::eid_index(eid_ac_dif, key);
                    let ae = kui_ui::eid_index(eid_ac_app, key);
                    if ui.was_clicked(ce) {
                        let _ = platform_adapter::clipboard_set(code_s);
                        app_controller::show_toast(st, if st.zh { "已复制代码块" } else { "Copied code block" }, now_ms);
                    } else if ui.was_clicked(de) {
                        st.mode = kense_workspace::MODE_IDE;
                        let _ = app_controller::preview_code_block_diff(st, code_s, now_ms);
                    } else if ui.was_clicked(ae) {
                        st.mode = kense_workspace::MODE_IDE;
                        let _ = app_controller::apply_code_block_to_editor(st, code_s, false, now_ms);
                    }
                    msg_card = msg_card.child(
                        kui_ui::div(ui).w_full().pt(4.0).border_t_1().border_color(p.border.with_alpha(0.5))
                            .flex_row().items_center().justify_between().gap(6.0)
                            .child(kui_ui::text_el(ui, if blk.lang.len > 0 { blk.lang[..] } else { "code" }).text_size(10.5).font_mono().text_color(p.ink_faint))
                            .child(
                                kui_ui::div(ui).flex_row().items_center().gap(6.0)
                                    .child(kui_ui::div(ui).id_u64(ce).px_pad(7.0).py_pad(2.0).rounded(4.0).cursor_pointer().bg(p.bg_hover).hover_bg(p.bg_active).child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Copy", "复制")).text_size(11.0).text_color(p.ink_secondary)))
                                    .child(kui_ui::div(ui).id_u64(de).px_pad(7.0).py_pad(2.0).rounded(4.0).cursor_pointer().bg(p.bg_hover).hover_bg(p.bg_active).child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Diff in IDE", "在 IDE 中对比")).text_size(11.0).text_color(p.ink_secondary)))
                                    .child(kui_ui::div(ui).id_u64(ae).px_pad(7.0).py_pad(2.0).rounded(4.0).cursor_pointer().bg(p.brand_blue).hover_bg(p.action_blue_h).child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Apply", "应用")).text_size(11.0).font_semibold().text_color(p.white)))
                            )
                    );
                }
            }
            transcript = transcript.child(kui_ui::div(ui).w_full().flex_row().justify_start().child(msg_card));
        }

        center_stage = center_stage
            .flex_col().items_center().justify_between()
            .child(
                kui_ui::div(ui).w_full().h(44.0).px_pad(20.0).border_b_1().border_color(p.border)
                    .flex_row().items_center().justify_between()
                    .child(
                        kui_ui::div(ui).flex_row().items_center().gap(8.0)
                            .child(kense_theme::kense_inline_mark(ui, 16.0))
                            .child(kui_ui::text_el(ui, active_s.title[..]).text_size(14.5).font_semibold().text_color(p.ink))
                    )
                    .child(kui_ui::text_el(ui, kense_workspace::model_name(active_s.model_idx)).text_size(12.5).text_color(p.ink_muted))
            )
            .child(kui_ui::div(ui).w_full().max_w(720.0).flex_1().flex_col().child(transcript))
            .child(
                kui_ui::div(ui).w_full().max_w(720.0).px_pad(24.0).pb(20.0)
                    .child(render_agents_composer(ui, st, now_ms, true))
            );
    }

    let show_docked_sb = sb_vis_w > 1.0;
    let show_peek_sb = !show_docked_sb && !st.agents_sidebar && peek_vis_w > 1.0;

    var body_row = kui_ui::div(ui).w_full().flex_1().flex_row().items_stretch().overflow_hidden()
        .child(rail);
    if show_docked_sb {
        body_row = body_row
            .child(
                kui_ui::div(ui)
                    .w(sb_vis_w).h_full().flex_none().overflow_hidden().flex_row().justify_end().opacity(sb_prog)
                    .child(sessions_sidebar)
            )
            // Draggable resize border with brand-blue highlight on hover/drag
            .child(
                kui_ui::div(ui)
                    .w(if sb_resizing { 2.0 } else { 1.0 }).h_full().flex_none()
                    .bg(if sb_resizing { p.brand_blue } else { p.border })
            );
    }
    body_row = body_row.child(center_stage);

    let peek_drawer = if show_peek_sb {
        kui_ui::div(ui)
            .absolute().z_index(70).top(40.0).bottom(0.0).left(44.0)
            .w(peek_vis_w).bg(p.bg_panel).overflow_hidden().shadow_lg()
            .border_r_1().border_color(p.border_strong)
            .flex_row().justify_start()
            .child(sessions_sidebar)
    } else {
        kui_ui::div(ui).hidden()
    };

    // Floating "..." More Popover Menu (Devin-aligned: Review, Automations, Wiki, Apps)
    let more_alpha = kense_motion::sample_more_menu(st.more_menu_open);
    let more_backdrop = if st.more_menu_open {
        kui_ui::div(ui).id_u64(eid_more_bg).absolute().inset_0().z_index(80)
    } else {
        kui_ui::div(ui).hidden()
    };
    let more_menu = if more_alpha > 0.01 {
        let dx: f32 = 6.0 * (1.0 - more_alpha);
        let row_review = kui_ui::div(ui)
            .id_u64(kui_ui::eid_index(eid_more_item, 0))
            .w_full().h(36.0).px_pad(10.0).rounded(8.0).cursor_pointer()
            .bg(if st.agents_nav == kense_workspace::AGENTS_NAV_REVIEW { p.bg_active } else { kgpui::transparent_black() })
            .hover_bg(p.bg_hover).flex_row().items_center().gap(10.0)
            .child(kense_theme::devin_more_item_icon(ui, 0, 15.5, p.ink_muted))
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Review", "Review")).text_size(13.5).font_medium().text_color(p.ink));
        let row_auto = kui_ui::div(ui)
            .id_u64(kui_ui::eid_index(eid_more_item, 1))
            .w_full().h(36.0).px_pad(10.0).rounded(8.0).cursor_pointer()
            .bg(if st.agents_nav == kense_workspace::AGENTS_NAV_AUTOMATIONS { p.bg_active } else { kgpui::transparent_black() })
            .hover_bg(p.bg_hover).flex_row().items_center().gap(10.0)
            .child(kense_theme::devin_more_item_icon(ui, 1, 15.5, p.ink_muted))
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Automations", "Automations")).text_size(13.5).font_medium().text_color(p.ink));
        let row_wiki = kui_ui::div(ui)
            .id_u64(kui_ui::eid_index(eid_more_item, 2))
            .w_full().h(36.0).px_pad(10.0).rounded(8.0).cursor_pointer()
            .bg(if st.agents_nav == kense_workspace::AGENTS_NAV_WIKI { p.bg_active } else { kgpui::transparent_black() })
            .hover_bg(p.bg_hover).flex_row().items_center().gap(10.0)
            .child(kense_theme::devin_more_item_icon(ui, 2, 15.5, p.ink_muted))
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Wiki", "Wiki")).text_size(13.5).font_medium().text_color(p.ink));
        let row_apps = kui_ui::div(ui)
            .id_u64(kui_ui::eid_index(eid_more_item, 3))
            .w_full().h(36.0).px_pad(10.0).rounded(8.0).cursor_pointer()
            .bg(if st.agents_nav == kense_workspace::AGENTS_NAV_APPS { p.bg_active } else { kgpui::transparent_black() })
            .hover_bg(p.bg_hover).flex_row().items_center().gap(10.0)
            .child(kense_theme::devin_more_item_icon(ui, 3, 15.5, p.ink_muted))
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Apps", "Apps")).text_size(13.5).font_medium().text_color(p.ink));
        kui_ui::div(ui)
            .absolute().z_index(85).top(206.0).left(48.0 - dx).w(214.0)
            .p(6.0).rounded(12.0).bg(p.bg_card)
            .border_1().border_color(p.border_strong).shadow_lg()
            .opacity(more_alpha).flex_col().gap(2.0)
            .child(row_review)
            .child(row_auto)
            .child(row_wiki)
            .child(row_apps)
    } else {
        kui_ui::div(ui).hidden()
    };

    kui_ui::div(ui)
        .size_full().bg(p.bg_canvas).relative().overflow_hidden()
        .flex_col()
        .child(topbar)
        .child(body_row)
        .child(peek_drawer)
        .child(more_backdrop)
        .child(more_menu)
        .child(kense_theme::render_mode_tooltip_overlay(ui, st))
        .child(kense_theme::render_user_menu_overlay(ui, st, now_ms, false))
        .child(settings_view::render_settings_modal_overlay(ui, st, now_ms))
        .child(update_ui::render_update_popover(ui, st, now_ms))
        .child(ide_view::render_quick_open_modal(ui, st, now_ms))
        .child(kense_theme::render_toast(ui, st, now_ms))
}
