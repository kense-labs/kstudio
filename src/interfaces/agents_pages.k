// KStudio Interfaces Layer: Real Interactive Devin-Style Pages for Agents Mode
// (Review, Automations, Wiki, Apps & Harnesses, Bots/Skills, Security Policies, Session Search).

namespace agents_pages;

import std;
import kgpui;
import kui;
import src.domain.workspace;
import src.domain.skills_catalog;
import src.domain.agent_state;
import src.application.app_controller;
import src.interfaces.theme;

fn page_header(ui: kui_ui::Ui&, p: const kense_theme::KensePalette&, title: const u8[:], sub: const u8[:], action_el: kui_ui::El) -> kui_ui::El {
    kui_ui::div(ui).w_full().pb(14.0).border_b_1().border_color(p.border)
        .flex_row().items_center().justify_between().gap(12.0)
        .child(
            kui_ui::div(ui).flex_col().gap(3.0)
                .child(kui_ui::text_el(ui, title).text_size(18.0).font_bold().text_color(p.ink))
                .child(kui_ui::text_el(ui, sub).text_size(12.5).text_color(p.ink_muted))
        )
        .child(action_el)
}

fn render_review_page(ui: kui_ui::Ui&, st: app_controller::AppState&, p: const kense_theme::KensePalette&, now_ms: i64) -> kui_ui::El {
    let eid_ref  = kui_ui::eid_hash("kense-ap-rev-ref");
    let eid_ai   = kui_ui::eid_hash("kense-ap-rev-ai");
    let eid_row  = kui_ui::eid_hash("kense-ap-rev-row");

    if ui.was_clicked(eid_ref) { app_controller::refresh_git_status(st); }
    if ui.was_clicked(eid_ai) {
        st.agents_prompt.clear();
        st.agents_prompt.append(if st.zh {
            "请全面审查当前工作区的 Git 变更，重点检查正确性、边界条件、并发安全与测试覆盖。"
        } else {
            "Review all uncommitted git changes in this workspace for bugs, edge cases, safety, and test coverage."
        });
        st.agents_nav = kense_workspace::AGENTS_NAV_HOME;
        app_controller::submit_prompt(st, false, now_ms);
    }

    var list = kui_ui::div(ui).w_full().flex_1().overflow_y_scroll().flex_col().gap(6.0);
    if st.git_changes.len == 0 {
        list = list.child(
            kui_ui::div(ui).w_full().p(24.0).rounded(10.0).bg(p.bg_card).border_1().border_color(p.border)
                .flex_col().items_center().gap(6.0)
                .child(kui::pro_icon(ui, kui::ProIcon.Check, 22.0, p.green))
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Working tree is clean — no uncommitted changes.", "工作区干净 — 当前没有未提交的代码变更。")).text_size(13.0).text_color(p.ink_secondary))
        );
    } else {
        for i in st.git_changes.len {
            let gc = st.git_changes[i];
            let reid = kui_ui::eid_index(eid_row, i);
            if ui.was_clicked(reid) {
                st.mode = kense_workspace::MODE_IDE;
                app_controller::open_diff_for_file(st, gc.rel_path[..], gc.staged, now_ms);
            }
            let badge: const u8[:] = if gc.status == 1 { "A" } else if gc.status == 2 { "D" } else if gc.status == 3 { "U" } else { "M" };
            let bcol = if gc.status == 1 || gc.status == 3 { p.green } else if gc.status == 2 { p.red } else { p.amber };
            list = list.child(
                kui_ui::div(ui).id_u64(reid).w_full().px_pad(12.0).py_pad(9.0).rounded(8.0).cursor_pointer()
                    .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border)
                    .flex_row().items_center().justify_between().gap(10.0)
                    .child(
                        kui_ui::div(ui).flex_1().min_w(0.0).flex_row().items_center().gap(8.0)
                            .child(kui_ui::text_el(ui, badge).text_size(11.0).font_mono().font_bold().text_color(bcol))
                            .child(kui_ui::text_el(ui, gc.rel_path[..]).text_size(13.0).font_mono().text_color(p.ink).truncate())
                    )
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "View Diff →", "查看对比 →")).text_size(11.5).text_color(p.brand_blue))
            );
        }
    }

    let btns = kui_ui::div(ui).flex_row().items_center().gap(8.0)
        .child(
            kui_ui::div(ui).id_u64(eid_ref).h(30.0).px_pad(10.0).rounded(7.0).cursor_pointer()
                .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border).flex_row().items_center().gap(5.0)
                .child(kui::pro_icon(ui, kui::ProIcon.Refresh, 13.0, p.ink_secondary))
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Refresh", "刷新")).text_size(12.0).text_color(p.ink))
        )
        .child(
            kui_ui::div(ui).id_u64(eid_ai).h(30.0).px_pad(12.0).rounded(7.0).cursor_pointer()
                .bg(p.brand_blue).hover_bg(p.action_blue_h).flex_row().items_center().gap(5.0)
                .child(kui::pro_icon(ui, kui::ProIcon.Sparkles, 13.0, p.white))
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "AI Review Diff", "AI 审查变更")).text_size(12.0).font_semibold().text_color(p.white))
        );

    kui_ui::div(ui).w_full().max_w(860.0).h_full().p(24.0).flex_col().gap(16.0)
        .child(page_header(ui, p,
            kense_theme::tr(st.zh, "Code Review", "代码审查 Review"),
            kense_theme::tr(st.zh, "Inspect workspace Git diffs and trigger AI code review.", "浏览工作区 Git 变更并一键发起 AI 深度代码审查。"),
            btns))
        .child(list)
}

fn render_automations_page(ui: kui_ui::Ui&, st: app_controller::AppState&, p: const kense_theme::KensePalette&, now_ms: i64) -> kui_ui::El {
    let eid_ref = kui_ui::eid_hash("kense-ap-auto-ref");
    let eid_run = kui_ui::eid_hash("kense-ap-auto-run");
    if ui.was_clicked(eid_ref) { app_controller::refresh_agents_workspace_data(st); }

    var list = kui_ui::div(ui).w_full().flex_1().overflow_y_scroll().flex_col().gap(8.0);
    if st.automations.len == 0 {
        list = list.child(
            kui_ui::div(ui).w_full().p(24.0).rounded(10.0).bg(p.bg_card).border_1().border_color(p.border)
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "No recipes found. Add `.kstudio/automations.json`, `k.kcl` tasks, or a `Makefile`.", "未发现自动化配方。可添加 `.kstudio/automations.json`、`k.kcl` tasks 或 `Makefile`。")).text_size(13.0).text_color(p.ink_muted))
        );
    } else {
        for i in st.automations.len {
            let r = st.automations[i];
            let reid = kui_ui::eid_index(eid_run, i);
            if ui.was_clicked(reid) { app_controller::run_automation_at(st, i, now_ms); }
            let kind_tag: const u8[:] = if r.kind == agent_state::AUTO_KIND_KTASK { "k.kcl" }
                                        else if r.kind == agent_state::AUTO_KIND_MAKE { "Makefile" }
                                        else if r.kind == agent_state::AUTO_KIND_PROMPT { "AI Prompt" }
                                        else { "Shell" };
            let st_lbl: const u8[:] = if r.last_status == 1 { kense_theme::tr(st.zh, "Running...", "运行中...") }
                                      else if r.last_status == 2 { kense_theme::tr(st.zh, "Passed", "通过") }
                                      else if r.last_status == 3 { kense_theme::tr(st.zh, "Failed", "失败") }
                                      else { kense_theme::tr(st.zh, "Ready", "就绪") };
            let st_col = if r.last_status == 2 { p.green } else if r.last_status == 3 { p.red } else if r.last_status == 1 { p.brand_blue } else { p.ink_faint };
            var card = kui_ui::div(ui).w_full().p(12.0).rounded(9.0).bg(p.bg_card).border_1().border_color(p.border).flex_col().gap(6.0)
                .child(
                    kui_ui::div(ui).w_full().flex_row().items_center().justify_between().gap(10.0)
                        .child(
                            kui_ui::div(ui).flex_1().min_w(0.0).flex_col().gap(2.0)
                                .child(
                                    kui_ui::div(ui).flex_row().items_center().gap(8.0)
                                        .child(kui_ui::text_el(ui, r.name[..]).text_size(13.5).font_semibold().text_color(p.ink))
                                        .child(kui_ui::div(ui).px_pad(6.0).py_pad(1.0).rounded(4.0).bg(p.bg_active).child(kui_ui::text_el(ui, kind_tag).text_size(10.0).font_mono().text_color(p.ink_secondary)))
                                        .child(kui_ui::text_el(ui, st_lbl).text_size(11.0).font_medium().text_color(st_col))
                                )
                                .child(kui_ui::text_el(ui, r.command[..]).text_size(11.5).font_mono().text_color(p.ink_muted).truncate())
                        )
                        .child(
                            kui_ui::div(ui).id_u64(reid).h(28.0).px_pad(12.0).rounded(6.0).cursor_pointer()
                                .bg(p.brand_blue).hover_bg(p.action_blue_h).flex_row().items_center().gap(5.0)
                                .child(kui::pro_icon(ui, kui::ProIcon.Play, 11.5, p.white))
                                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Run", "运行")).text_size(12.0).font_semibold().text_color(p.white))
                        )
                );
            if r.last_output.len > 0 {
                card = card.child(
                    kui_ui::div(ui).w_full().p(8.0).rounded(6.0).bg(p.bg_composer_in).border_1().border_color(p.border)
                        .child(kui_ui::text_el(ui, r.last_output[..]).text_size(11.0).font_mono().text_color(p.ink_secondary))
                );
            }
            list = list.child(card);
        }
    }

    let ref_btn = kui_ui::div(ui).id_u64(eid_ref).h(30.0).px_pad(10.0).rounded(7.0).cursor_pointer()
        .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border).flex_row().items_center().gap(5.0)
        .child(kui::pro_icon(ui, kui::ProIcon.Refresh, 13.0, p.ink_secondary))
        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Rescan", "重新扫描")).text_size(12.0).text_color(p.ink));

    kui_ui::div(ui).w_full().max_w(860.0).h_full().p(24.0).flex_col().gap(16.0)
        .child(page_header(ui, p,
            kense_theme::tr(st.zh, "Automations", "自动化工作流 Automations"),
            kense_theme::tr(st.zh, "Auto-discovered `k.kcl` tasks, `Makefile` targets, and `.kstudio/automations.json` recipes.", "自动发现 `k.kcl` 任务、`Makefile` 目标及 `.kstudio/automations.json` 配方并支持一键后台运行。"),
            ref_btn))
        .child(list)
}

fn render_wiki_page(ui: kui_ui::Ui&, st: app_controller::AppState&, p: const kense_theme::KensePalette&, now_ms: i64) -> kui_ui::El {
    let eid_doc = kui_ui::eid_hash("kense-ap-wiki-doc");
    let eid_ai  = kui_ui::eid_hash("kense-ap-wiki-ai");
    if ui.was_clicked(eid_ai) {
        st.agents_prompt.clear();
        st.agents_prompt.append(if st.zh {
            "请检查当前仓库的 README.md 与 docs/ 文档，结合最新源码指出过时内容并提出更新补丁。"
        } else {
            "Audit README.md and docs/ against the current codebase and propose concise documentation updates."
        });
        st.agents_nav = kense_workspace::AGENTS_NAV_HOME;
        app_controller::submit_prompt(st, false, now_ms);
    }

    var doc_list = kui_ui::div(ui).w(210.0).h_full().flex_none().overflow_y_scroll().flex_col().gap(4.0);
    for i in st.wiki_docs.len {
        let d = st.wiki_docs[i];
        let deid = kui_ui::eid_index(eid_doc, i);
        if ui.was_clicked(deid) { app_controller::select_wiki_doc(st, i); }
        let active = st.wiki_sel_idx == i;
        doc_list = doc_list.child(
            kui_ui::div(ui).id_u64(deid).w_full().px_pad(10.0).py_pad(7.0).rounded(7.0).cursor_pointer()
                .bg(if active { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                .flex_row().items_center().gap(6.0)
                .child(kui::pro_icon(ui, kui::ProIcon.PageDoc, 13.0, if active { p.brand_blue } else { p.ink_muted }))
                .child(kui_ui::text_el(ui, d.rel_path[..]).text_size(12.0).text_color(if active { p.ink } else { p.ink_secondary }).truncate())
        );
    }

    let reader = kui_ui::div(ui).flex_1().h_full().overflow_y_scroll().p(16.0).rounded(10.0).bg(p.bg_card).border_1().border_color(p.border)
        .child(kui_ui::text_el(ui, if st.wiki_content.len > 0 {
            st.wiki_content[..]
        } else {
            kense_theme::tr(st.zh, "Select a Markdown document on the left to inspect repository knowledge.", "在左侧选择任意 Markdown 文档查看仓库知识库。")
        }).text_size(12.5).font_mono().text_color(p.ink));

    let upd_btn = kui_ui::div(ui).id_u64(eid_ai).h(30.0).px_pad(12.0).rounded(7.0).cursor_pointer()
        .bg(p.brand_blue).hover_bg(p.action_blue_h).flex_row().items_center().gap(5.0)
        .child(kui::pro_icon(ui, kui::ProIcon.Sparkles, 13.0, p.white))
        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "AI Update Docs", "AI 更新文档")).text_size(12.0).font_semibold().text_color(p.white));

    kui_ui::div(ui).w_full().max_w(940.0).h_full().p(24.0).flex_col().gap(14.0)
        .child(page_header(ui, p,
            kense_theme::tr(st.zh, "Repository Wiki", "仓库知识库 Wiki"),
            kense_theme::tr(st.zh, "Live workspace Markdown docs (`README.md`, `AGENTS.md`, `docs/`).", "实时扫描工作区 Markdown 文档并支持 AI 辅助同步更新。"),
            upd_btn))
        .child(kui_ui::div(ui).w_full().flex_1().overflow_hidden().flex_row().gap(14.0).child(doc_list).child(reader))
}

fn render_apps_page(ui: kui_ui::Ui&, st: app_controller::AppState&, p: const kense_theme::KensePalette&, now_ms: i64) -> kui_ui::El {
    let eid_h = kui_ui::eid_hash("kense-ap-app-h");
    var grid = kui_ui::div(ui).w_full().flex_1().overflow_y_scroll().flex_col().gap(8.0);
    for hi in 0..skills_catalog::HARNESS_COUNT {
        let installed = (st.installed_harnesses & ((1 as u32) << (hi as u32))) != 0;
        let selected = st.harness_idx == hi;
        let heid = kui_ui::eid_index(eid_h, hi);
        if ui.was_clicked(heid) {
            st.harness_idx = hi;
            st.prefs_dirty = true;
            var msg: u8[>..] = [];
            msg.append(if st.zh { "已切换本地执行引擎: " } else { "Selected local harness: " });
            msg.append(skills_catalog::harness_name(hi));
            app_controller::show_toast(st, msg[..], now_ms);
        }
        grid = grid.child(
            kui_ui::div(ui).id_u64(heid).w_full().px_pad(14.0).py_pad(10.0).rounded(9.0).cursor_pointer()
                .bg(if selected { p.bg_active } else { p.bg_card }).hover_bg(p.bg_hover)
                .border_1().border_color(if selected { p.brand_blue } else { p.border })
                .flex_row().items_center().justify_between().gap(12.0)
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(10.0)
                        .child(kui_ui::div(ui).size(8.0).rounded_full().bg(if installed { p.green } else { p.ink_faint }))
                        .child(kui_ui::text_el(ui, skills_catalog::harness_name(hi)).text_size(13.5).font_semibold().text_color(p.ink))
                        .child(kui_ui::text_el(ui, skills_catalog::harness_binary(hi)).text_size(11.5).font_mono().text_color(p.ink_muted))
                )
                .child(
                    kui_ui::text_el(ui, if installed {
                        if selected { kense_theme::tr(st.zh, "Active · Installed", "当前启用 · 已安装") }
                        else { kense_theme::tr(st.zh, "Installed", "已安装") }
                    } else {
                        kense_theme::tr(st.zh, "Not Found in PATH", "未在 PATH 中检测到")
                    }).text_size(11.5).font_medium().text_color(if installed { p.green } else { p.ink_faint })
                )
        );
    }

    kui_ui::div(ui).w_full().max_w(860.0).h_full().p(24.0).flex_col().gap(16.0)
        .child(page_header(ui, p,
            kense_theme::tr(st.zh, "Apps & Local Harnesses", "应用与本地智能体引擎 Apps"),
            kense_theme::tr(st.zh, "All 12 supported streaming CLI coding harnesses (click to activate).", "全部 12 个流式 CLI 编码引擎检测状态（点击即可设为默认引擎）。"),
            kui_ui::div(ui).hidden()))
        .child(grid)
}

fn render_bots_page(ui: kui_ui::Ui&, st: app_controller::AppState&, p: const kense_theme::KensePalette&, now_ms: i64) -> kui_ui::El {
    let eid_sk = kui_ui::eid_hash("kense-ap-skill");
    var list = kui_ui::div(ui).w_full().flex_1().overflow_y_scroll().flex_col().gap(7.0);
    for si in 0..skills_catalog::SKILL_COUNT {
        let seid = kui_ui::eid_index(eid_sk, si);
        if ui.was_clicked(seid) {
            st.agents_prompt.clear();
            st.agents_prompt.push('/');
            st.agents_prompt.append(skills_catalog::skill_slug(si));
            st.agents_prompt.push(' ');
            st.agents_nav = kense_workspace::AGENTS_NAV_HOME;
            st.active_input = app_controller::INPUT_AGENTS_PROMPT;
            app_controller::show_toast(st, if st.zh { "已填充技能指令到输入框" } else { "Inserted skill command into composer" }, now_ms);
        }
        list = list.child(
            kui_ui::div(ui).id_u64(seid).w_full().px_pad(14.0).py_pad(10.0).rounded(9.0).cursor_pointer()
                .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border)
                .flex_row().items_center().justify_between().gap(12.0)
                .child(
                    kui_ui::div(ui).flex_1().min_w(0.0).flex_col().gap(2.0)
                        .child(
                            kui_ui::div(ui).flex_row().items_center().gap(8.0)
                                .child(kui_ui::text_el(ui, skills_catalog::skill_slug(si)).text_size(13.5).font_semibold().text_color(p.ink))
                                .child(kui_ui::text_el(ui, str("/", skills_catalog::skill_slug(si))).text_size(11.0).font_mono().text_color(p.brand_blue))
                        )
                        .child(kui_ui::text_el(ui, skills_catalog::skill_desc(si, st.zh)).text_size(12.0).text_color(p.ink_muted).truncate())
                )
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Use →", "使用 →")).text_size(11.5).text_color(p.brand_blue))
        );
    }

    kui_ui::div(ui).w_full().max_w(860.0).h_full().p(24.0).flex_col().gap(16.0)
        .child(page_header(ui, p,
            kense_theme::tr(st.zh, "Built-in Skills & Bots", "内置工程技能与智能体 Bots"),
            kense_theme::tr(st.zh, "13 materialized built-in engineering skills ready for slash invocation.", "13 个已落盘的内置工程技能，点击即可填入输入框运行。"),
            kui_ui::div(ui).hidden()))
        .child(list)
}

fn render_security_page(ui: kui_ui::Ui&, st: app_controller::AppState&, p: const kense_theme::KensePalette&, now_ms: i64) -> kui_ui::El {
    let eid_acc  = kui_ui::eid_hash("kense-ap-sec-acc");
    let eid_sb   = kui_ui::eid_hash("kense-ap-sec-sb");
    let eid_scan = kui_ui::eid_hash("kense-ap-sec-scan");
    if ui.was_clicked(eid_scan) {
        let _ = app_controller::run_security_secrets_scan(st, now_ms);
    }
    var acc_row = kui_ui::div(ui).w_full().flex_row().gap(10.0);
    for ai in 0..4 {
        let aeid = kui_ui::eid_index(eid_acc, ai);
        if ui.was_clicked(aeid) {
            st.access_mode = ai as! i32;
            st.prefs_dirty = true;
            app_controller::show_toast(st, if st.zh { "已更新智能体审批模式" } else { "Updated agent access mode" }, now_ms);
        }
        let sel = st.access_mode == (ai as! i32);
        let lbl = if ai == 0 { kense_theme::tr(st.zh, "Supervised", "受控审批") }
                  else if ai == 1 { kense_theme::tr(st.zh, "Auto-Accept Edits", "自动接受代码编辑") }
                  else if ai == 2 { kense_theme::tr(st.zh, "Full Autonomous", "完全自主模式") }
                  else { kense_theme::tr(st.zh, "Plan Only", "仅规划只读") };
        acc_row = acc_row.child(
            kui_ui::div(ui).id_u64(aeid).flex_1().p(12.0).rounded(10.0).cursor_pointer()
                .bg(if sel { p.bg_active } else { p.bg_card }).hover_bg(p.bg_hover)
                .border_1().border_color(if sel { p.brand_blue } else { p.border }).flex_col().gap(4.0)
                .child(kui_ui::text_el(ui, lbl).text_size(13.0).font_semibold().text_color(if sel { p.brand_blue } else { p.ink }))
                .child(kui_ui::text_el(ui, if ai == 0 { "default" } else if ai == 1 { "acceptEdits" } else if ai == 2 { "bypassPermissions" } else { "plan" }).text_size(10.5).font_mono().text_color(p.ink_muted))
        );
    }

    var sb_row = kui_ui::div(ui).w_full().flex_row().gap(10.0);
    for si in 0..3 {
        let seid = kui_ui::eid_index(eid_sb, si);
        if ui.was_clicked(seid) {
            st.sandbox_level = si as! i32;
            st.prefs_dirty = true;
            app_controller::show_toast(st, if st.zh { "已更新沙箱隔离级别" } else { "Updated sandbox level" }, now_ms);
        }
        let sel = st.sandbox_level == (si as! i32);
        let lbl = if si == 0 { kense_theme::tr(st.zh, "Read-Only", "只读沙箱") }
                  else if si == 1 { kense_theme::tr(st.zh, "Workspace Write", "工作区可写") }
                  else { kense_theme::tr(st.zh, "Danger Full Access", "完整主机访问") };
        sb_row = sb_row.child(
            kui_ui::div(ui).id_u64(seid).flex_1().p(14.0).rounded(10.0).cursor_pointer()
                .bg(if sel { p.bg_active } else { p.bg_card }).hover_bg(p.bg_hover)
                .border_1().border_color(if sel { p.brand_blue } else { p.border }).flex_col().gap(4.0)
                .child(kui_ui::text_el(ui, lbl).text_size(13.5).font_semibold().text_color(if sel { p.brand_blue } else { p.ink }))
                .child(kui_ui::text_el(ui, if si == 0 { "codex --sandbox read-only" } else if si == 1 { "codex --sandbox workspace-write" } else { "codex --sandbox danger-full-access" }).text_size(11.0).font_mono().text_color(p.ink_muted))
        );
    }

    let scan_btn = kui_ui::div(ui).id_u64(eid_scan).h(30.0).px_pad(12.0).rounded(7.0).cursor_pointer()
        .bg(p.brand_blue).hover_bg(p.action_blue_h).flex_row().items_center().gap(6.0)
        .child(kui::pro_icon(ui, kui::ProIcon.Shield, 13.0, p.white))
        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Scan Workspace Secrets", "扫描工作区密钥泄漏")).text_size(12.0).font_semibold().text_color(p.white));

    kui_ui::div(ui).w_full().max_w(860.0).h_full().p(24.0).flex_col().gap(16.0)
        .child(page_header(ui, p,
            kense_theme::tr(st.zh, "Security & Sandbox Policies", "安全与沙箱策略 Security"),
            kense_theme::tr(st.zh, "Passed directly to live CLI harnesses and formally verified child-agent privilege caps.", "实时透传至本地流式 CLI 引擎，并受原生 K 形式化权限上限契约保护。"),
            scan_btn))
        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Approval & Access Mode", "审批与访问权限")).text_size(13.0).font_semibold().text_color(p.ink_secondary))
        .child(acc_row)
        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Execution Sandbox Level", "执行沙箱隔离级别")).text_size(13.0).font_semibold().text_color(p.ink_secondary))
        .child(sb_row)
        .child(
            if st.security_scan_log.len > 0 {
                kui_ui::div(ui).w_full().p(12.0).rounded(8.0).bg(p.bg_card).border_1().border_color(p.border)
                    .child(kui_ui::text_el(ui, st.security_scan_log[..]).text_size(12.0).font_mono().text_color(p.ink_secondary))
            } else { kui_ui::div(ui).hidden() }
        )
}

fn render_search_sessions_page(ui: kui_ui::Ui&, st: app_controller::AppState&, p: const kense_theme::KensePalette&, now_ms: i64) -> kui_ui::El {
    let eid_open = kui_ui::eid_hash("kense-ap-s-open");
    let eid_pin  = kui_ui::eid_hash("kense-ap-s-pin");
    let eid_arch = kui_ui::eid_hash("kense-ap-s-arch");
    let eid_del  = kui_ui::eid_hash("kense-ap-s-del");
    let eid_tog  = kui_ui::eid_hash("kense-ap-s-tog");
    let eid_srch = kui_ui::eid_hash("kense-ap-s-srch");
    if ui.was_clicked(eid_tog) { st.agents_filter_archived = !st.agents_filter_archived; }
    if ui.was_clicked(eid_srch) { st.active_input = app_controller::INPUT_AGENTS_SEARCH; }

    var list = kui_ui::div(ui).w_full().flex_1().overflow_y_scroll().flex_col().gap(6.0);
    var shown: i64 = 0;
    for i in st.sessions.len {
        let s = st.sessions[i];
        if s.archived != st.agents_filter_archived { continue; }
        if st.agents_search_query.len > 0 && find(s.title[..], st.agents_search_query[..]) < 0 { continue; }
        let oeid = kui_ui::eid_index(eid_open, i);
        let peid = kui_ui::eid_index(eid_pin, i);
        let aeid = kui_ui::eid_index(eid_arch, i);
        let deid = kui_ui::eid_index(eid_del, i);
        if ui.was_clicked(oeid) {
            st.active_session_idx = i;
            st.agents_nav = kense_workspace::AGENTS_NAV_HOME;
            st.active_input = app_controller::INPUT_AGENTS_PROMPT;
        } else if ui.was_clicked(peid) {
            app_controller::toggle_pin_session(st, i);
        } else if ui.was_clicked(aeid) {
            app_controller::toggle_archive_session(st, i);
        } else if ui.was_clicked(deid) {
            app_controller::delete_session_at(st, i);
            break;
        }
        shown += 1;
        list = list.child(
            kui_ui::div(ui).w_full().px_pad(12.0).py_pad(9.0).rounded(8.0).bg(p.bg_card).border_1().border_color(p.border)
                .flex_row().items_center().justify_between().gap(10.0)
                .child(
                    kui_ui::div(ui).id_u64(oeid).flex_1().min_w(0.0).cursor_pointer().flex_row().items_center().gap(8.0)
                        .child(kui_ui::text_el(ui, if s.pinned { "★" } else { "●" }).text_size(11.0).text_color(if s.pinned { p.amber } else { p.green }))
                        .child(kui_ui::text_el(ui, s.title[..]).text_size(13.0).font_medium().text_color(p.ink).truncate())
                        .child(kui_ui::text_el(ui, s.status[..]).text_size(11.0).text_color(p.ink_faint))
                )
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(6.0)
                        .child(kui_ui::div(ui).id_u64(peid).px_pad(7.0).py_pad(3.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover).child(kui_ui::text_el(ui, if s.pinned { kense_theme::tr(st.zh, "Unpin", "取消置顶") } else { kense_theme::tr(st.zh, "Pin", "置顶") }).text_size(11.0).text_color(p.ink_secondary)))
                        .child(kui_ui::div(ui).id_u64(aeid).px_pad(7.0).py_pad(3.0).rounded(5.0).cursor_pointer().hover_bg(p.bg_hover).child(kui_ui::text_el(ui, if s.archived { kense_theme::tr(st.zh, "Restore", "恢复") } else { kense_theme::tr(st.zh, "Archive", "归档") }).text_size(11.0).text_color(p.ink_secondary)))
                        .child(kui_ui::div(ui).id_u64(deid).px_pad(7.0).py_pad(3.0).rounded(5.0).cursor_pointer().hover_bg(p.red.with_alpha(0.15)).child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Delete", "删除")).text_size(11.0).text_color(p.red)))
                )
        );
    }
    if shown == 0 {
        list = list.child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "No matching sessions.", "暂无匹配的会话。")).text_size(13.0).text_color(p.ink_muted));
    }

    let tog = kui_ui::div(ui).id_u64(eid_tog).h(30.0).px_pad(10.0).rounded(7.0).cursor_pointer()
        .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border).flex_row().items_center()
        .child(kui_ui::text_el(ui, if st.agents_filter_archived { kense_theme::tr(st.zh, "Showing Archived", "当前：已归档") } else { kense_theme::tr(st.zh, "Showing Active", "当前：活跃会话") }).text_size(12.0).text_color(p.ink));

    let srch_foc = st.active_input == app_controller::INPUT_AGENTS_SEARCH;
    let srch_bar = kui_ui::div(ui).id_u64(eid_srch).w_full().h(34.0).px_pad(12.0).rounded(8.0).cursor_text()
        .bg(p.bg_composer_in).border_1().border_color(if srch_foc { p.brand_blue } else { p.border })
        .flex_row().items_center().gap(8.0)
        .child(kui::pro_icon(ui, kui::ProIcon.Search, 13.0, p.ink_faint))
        .child(kui_ui::text_el(ui, if st.agents_search_query.len > 0 { st.agents_search_query[..] } else { kense_theme::tr(st.zh, "Filter sessions by title...", "按会话标题实时检索...") }).text_size(12.5).text_color(if st.agents_search_query.len > 0 { p.ink } else { p.ink_faint }).truncate());

    let _ = now_ms;
    kui_ui::div(ui).w_full().max_w(860.0).h_full().p(24.0).flex_col().gap(14.0)
        .child(page_header(ui, p,
            kense_theme::tr(st.zh, "Sessions Manager", "会话管理与检索"),
            kense_theme::tr(st.zh, "Pin, archive, delete, or resume any multi-turn agent conversation.", "支持置顶、归档、删除或续聊任意多轮智能体会话。"),
            tog))
        .child(srch_bar)
        .child(list)
}

fn render_devin_page(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64) -> kui_ui::El {
    let p = kense_theme::palette();
    if st.agents_nav == kense_workspace::AGENTS_NAV_REVIEW { return render_review_page(ui, st, p, now_ms); }
    if st.agents_nav == kense_workspace::AGENTS_NAV_AUTOMATIONS { return render_automations_page(ui, st, p, now_ms); }
    if st.agents_nav == kense_workspace::AGENTS_NAV_WIKI { return render_wiki_page(ui, st, p, now_ms); }
    if st.agents_nav == kense_workspace::AGENTS_NAV_APPS { return render_apps_page(ui, st, p, now_ms); }
    if st.agents_nav == kense_workspace::AGENTS_NAV_BOTS { return render_bots_page(ui, st, p, now_ms); }
    if st.agents_nav == kense_workspace::AGENTS_NAV_SECURITY { return render_security_page(ui, st, p, now_ms); }
    return render_search_sessions_page(ui, st, p, now_ms);
}
