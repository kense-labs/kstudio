namespace walkthrough_view;

import std;
import kui;
import kgpui;
import src.domain.workspace;
import src.domain.walkthrough;
import src.domain.ide_state;
import src.application.app_controller;
import src.infrastructure.platform_adapter;
import src.interfaces.theme;

const TUTORIAL_URL: const u8[:] = "https://aka.ms/vscode-getting-started-video";

fn category_title(zh: bool, category: i64) -> const u8[:] {
    return if category == walkthrough::SETUP { kense_theme::tr(zh, "Get Started with KStudio", "开始使用 KStudio") }
           else { kense_theme::tr(zh, "Learn the Fundamentals", "了解基础知识") };
}

fn step_title(zh: bool, step: i64) -> const u8[:] {
    if step == walkthrough::THEME { return kense_theme::tr(zh, "Choose your theme", "选择颜色主题"); }
    if step == walkthrough::VIDEO { return kense_theme::tr(zh, "Watch video tutorials", "观看视频教程"); }
    if step == walkthrough::EXTENSIONS { return kense_theme::tr(zh, "Code with extensions", "使用扩展编写代码"); }
    if step == walkthrough::TERMINAL { return kense_theme::tr(zh, "Built-in terminal", "内置终端"); }
    if step == walkthrough::DEBUGGING { return kense_theme::tr(zh, "Watch your code in action", "运行和调试代码"); }
    if step == walkthrough::SOURCE_CONTROL { return kense_theme::tr(zh, "Track your code with Git", "使用 Git 跟踪代码"); }
    if step == walkthrough::TASKS { return kense_theme::tr(zh, "Automate your project tasks", "自动执行项目任务"); }
    if step == walkthrough::SHORTCUTS { return kense_theme::tr(zh, "Customize your shortcuts", "自定义快捷键"); }
    return kense_theme::tr(zh, "Safely browse and edit code", "安全浏览和编辑代码");
}

fn action_label(zh: bool, step: i64) -> const u8[:] {
    if step == walkthrough::THEME { return kense_theme::tr(zh, "Switch light and dark themes", "切换深色和浅色主题"); }
    if step == walkthrough::VIDEO { return kense_theme::tr(zh, "Watch tutorial", "观看教程"); }
    if step == walkthrough::EXTENSIONS { return kense_theme::tr(zh, "Browse extensions", "浏览扩展"); }
    if step == walkthrough::TERMINAL { return kense_theme::tr(zh, "Open terminal", "打开终端"); }
    if step == walkthrough::DEBUGGING { return kense_theme::tr(zh, "Open Run and Debug", "打开运行和调试"); }
    if step == walkthrough::SOURCE_CONTROL { return kense_theme::tr(zh, "Open Source Control", "打开源代码管理"); }
    if step == walkthrough::TASKS { return kense_theme::tr(zh, "Show workspace tasks", "显示工作区任务"); }
    if step == walkthrough::SHORTCUTS { return kense_theme::tr(zh, "Open Keyboard Shortcuts", "打开键盘快捷方式"); }
    return kense_theme::tr(zh, "Manage Workspace Trust", "管理工作区信任");
}

fn activate_step(ui: kui_ui::Ui&, st: app_controller::AppState&, step: i64, now_ms: i64) {
    if step == walkthrough::THEME {
        app_controller::toggle_theme(st, ui);
        walkthrough::set_complete(st.walkthrough_progress, st.walkthrough_done[..], walkthrough::SETUP, step, true);
    } else if step == walkthrough::VIDEO {
        let _ = app_controller::open_resource_link(st, TUTORIAL_URL, 0, 0, now_ms);
    } else if step == walkthrough::EXTENSIONS {
        app_controller::activate_primary_view(st, kense_workspace::IDE_NAV_EXTENSIONS, false);
    } else if step == walkthrough::TERMINAL {
        st.ide_bottom_panel = true;
        st.ide_bottom_tab = app_controller::BOTTOM_TAB_TERMINAL;
        if st.term_sessions.len > 0 || app_controller::open_new_terminal(st, now_ms) {
            st.active_input = app_controller::INPUT_TERMINAL;
        }
    } else if step == walkthrough::DEBUGGING {
        app_controller::activate_primary_view(st, kense_workspace::IDE_NAV_DEBUG, false);
    } else if step == walkthrough::SOURCE_CONTROL {
        app_controller::activate_primary_view(st, kense_workspace::IDE_NAV_SCM, false);
    } else if step == walkthrough::TASKS {
        app_controller::open_quick_pick(st, ide_state::QP_FILES, ">Tasks: Run ");
    } else if step == walkthrough::SHORTCUTS {
        app_controller::open_keyboard_shortcuts(st);
    } else if step == walkthrough::TRUST {
        app_controller::prompt_workspace_trust(st, now_ms);
    }
}

fn go_back(st: app_controller::AppState&) {
    let previous = st.walkthrough_page.previous;
    st.walkthrough_page = walkthrough::Page { .. };
    if previous == walkthrough::SETUP {
        walkthrough::select_category(st.walkthrough_page, st.walkthrough_progress, st.walkthrough_done[..], previous);
    }
}

fn handle_clicks(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64) {
    let category = st.walkthrough_page.category;
    if category < 0 {
        for index in 2 {
            if ui.was_clicked(kui_ui::eid_index(kui_ui::eid_hash("kense-ide-wt-step"), index)) {
                walkthrough::select_category(st.walkthrough_page, st.walkthrough_progress, st.walkthrough_done[..], index);
                return;
            }
        }
        if ui.was_clicked(kui_ui::eid_hash("welcome-show-all")) {
            st.walkthrough_progress.hidden = [false; 2];
            st.prefs_dirty = true;
        }
        return;
    }
    if ui.was_clicked(kui_ui::eid_hash("welcome-back")) { go_back(st); return; }
    if category == walkthrough::SETUP && st.walkthrough_page.selected == walkthrough::VIDEO &&
       ui.was_clicked(kui_ui::eid_hash("welcome-copy-link")) {
        let copied = platform_adapter::clipboard_set(TUTORIAL_URL);
        app_controller::show_toast(st, if copied { if st.zh { "已复制教程链接" } else { "Tutorial link copied" } }
            else { if st.zh { "无法复制链接" } else { "Could not copy the link" } }, now_ms);
        return;
    }
    if category == walkthrough::SETUP && ui.was_clicked(kui_ui::eid_hash("welcome-next-section")) {
        walkthrough::select_category(st.walkthrough_page, st.walkthrough_progress, st.walkthrough_done[..], walkthrough::FUNDAMENTALS, category);
        return;
    }
    if ui.was_clicked(kui_ui::eid_hash("welcome-mark-done")) {
        for step in 9 {
            if walkthrough::contains(category, step) {
                walkthrough::set_complete(st.walkthrough_progress, st.walkthrough_done[..], category, step, true);
            }
        }
        st.prefs_dirty = true;
        go_back(st);
        return;
    }
    for step in 9 {
        if !walkthrough::contains(category, step) { continue; }
        if ui.was_clicked(kui_ui::eid_index(kui_ui::eid_hash("welcome-check"), step)) {
            let done = walkthrough::completed(st.walkthrough_progress, st.walkthrough_done[..], step);
            walkthrough::set_complete(st.walkthrough_progress, st.walkthrough_done[..], category, step, !done);
            st.prefs_dirty = true;
            return;
        }
        if ui.was_clicked(kui_ui::eid_index(kui_ui::eid_hash("welcome-select"), step)) {
            st.walkthrough_page.selected = step;
            return;
        }
        if step == st.walkthrough_page.selected && ui.was_clicked(kui_ui::eid_index(kui_ui::eid_hash("welcome-action"), step)) {
            activate_step(ui, st, step, now_ms);
            return;
        }
    }
}

fn action(ui: kui_ui::Ui&, id: u64, label: const u8[:]) -> kui_ui::El {
    let p = kense_theme::palette();
    return kui_ui::div(ui).id_u64(id).role(kgpui::Role.Button).aria_label(label).cursor_pointer()
        .h(28.0).px_pad(6.0).rounded(4.0).hover_bg(p.bg_hover).active_bg(p.bg_active).flex_row().items_center()
        .child(kui_ui::text_el(ui, label).text_size(13.0).text_color(p.link_blue).truncate());
}

fn render_details(ui: kui_ui::Ui&, st: const app_controller::AppState&, width: f32) -> kui_ui::El {
    let p = kense_theme::palette();
    let category = st.walkthrough_page.category;
    let zh = st.zh;
    let title = category_title(zh, category);
    let intro = if category == walkthrough::SETUP {
        kense_theme::tr(zh, "Customize your editor, learn the basics and start coding", "自定义编辑器、了解基础知识并开始编码")
    } else { kense_theme::tr(zh, "Get an overview of the most essential features", "了解最常用的编辑器功能") };
    var rows = kui_ui::div(ui).role(kgpui::Role.List).aria_label(title).flex_col().w_full().flex_none();
    for step in 9 {
        if !walkthrough::contains(category, step) { continue; }
        let expanded = st.walkthrough_page.selected == step;
        let done = walkthrough::completed(st.walkthrough_progress, st.walkthrough_done[..], step);
        let label = step_title(zh, step);
        let color = if done || expanded { p.link_blue } else { p.ink_secondary };
        let checkbox = kui_ui::div(ui).id_u64(kui_ui::eid_index(kui_ui::eid_hash("welcome-check"), step))
            .role(kgpui::Role.CheckBox).aria_label(label).aria_toggled(if done { kgpui::Toggled.True } else { kgpui::Toggled.False })
            .cursor_pointer().size(16.0).rounded_full().border_1().border_color(color).flex_none()
            .bg(if done { color } else { p.bg_editor_card }).flex_row().items_center().justify_center()
            .child(if done { kui::pro_svg(ui, "<path d=\"M3 8L7 12L13 4\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.5\"></path>", 14.0, 16.0, p.white) }
                   else { kui_ui::div(ui).hidden() });
        let step_label = kui_ui::div(ui).id_u64(kui_ui::eid_index(kui_ui::eid_hash("welcome-select"), step))
            .role(kgpui::Role.Button).aria_label(label).cursor_pointer().h(46.0).flex_1().min_w(0.0).flex_row().items_center()
            .child(kui_ui::text_el(ui, label).font_semibold().text_size(13.0).text_color(if expanded { p.ink } else { p.ink_secondary }).truncate());
        var row = kui_ui::div(ui).role(kgpui::Role.ListItem).w_full().flex_none().rounded(6.0).px_pad(16.0).flex_col()
            .child(kui_ui::div(ui).w_full().h(48.0).flex_row().items_center().gap(8.0).child(checkbox).child(step_label));
        if expanded {
            row = row.bg(p.bg_card).border_1().border_color(p.border).pb(12.0)
                .child(kui_ui::div(ui).flex_row().pl(18.0)
                    .child(action(ui, kui_ui::eid_index(kui_ui::eid_hash("welcome-action"), step), action_label(zh, step))));
            if step == walkthrough::VIDEO {
                row = row.child(kui_ui::div(ui).flex_row().pl(18.0).items_center().gap(4.0)
                    .child(action(ui, kui_ui::eid_hash("welcome-copy-link"), kense_theme::tr(zh, "Copy Link", "复制链接")))
                    .child(kui_ui::text_el(ui, TUTORIAL_URL).text_size(11.0).text_color(p.ink_secondary).truncate()));
            }
        } else {
            row = row.hover_bg(p.bg_hover);
        }
        rows = rows.child(row);
    }
    var footer = kui_ui::div(ui).w_full().p(16.0).flex_row().flex_wrap().justify_between().flex_none()
        .child(action(ui, kui_ui::eid_hash("welcome-mark-done"), kense_theme::tr(zh, "Mark Done", "标记为完成")));
    if category == walkthrough::SETUP {
        footer = footer.child(action(ui, kui_ui::eid_hash("welcome-next-section"), kense_theme::tr(zh, "Next Section", "下一节")));
    }
    let inset = max(12.0, (width - 500.0) * 0.5);
    return kui_ui::div(ui).w_full().flex_1().min_h(0.0).flex_col()
        .child(kui_ui::div(ui).w_full().p(8.0).flex_none().flex_row()
            .child(action(ui, kui_ui::eid_hash("welcome-back"), kense_theme::tr(zh, "Back", "返回"))))
        .child(kui_ui::div(ui).id_u64(kui_ui::eid_index(kui_ui::eid_hash("welcome-details"), category))
            .w_full().flex_1().min_h(0.0).overflow_y_scroll().px_pad(inset).py_pad(12.0).flex_col()
            .child(kui_ui::text_el(ui, title).text_size(26.0).line_height(31.0).text_color(p.ink).flex_none())
            .child(kui_ui::text_el(ui, intro).mt(18.2).mb(18.2).text_size(18.2).line_height(25.48).text_color(p.ink_secondary).flex_none())
            .child(rows).child(footer));
}

fn with_progress(ui: kui_ui::Ui&, tile: kui_ui::El, st: const app_controller::AppState&, category: i64, width: f32) -> kui_ui::El {
    let done = walkthrough::count(st.walkthrough_progress, st.walkthrough_done[..], category);
    let size = walkthrough::total(category);
    if done == 0 || size == 0 { return tile; }
    let p = kense_theme::palette();
    let fill = width * done / size;
    let bar = kui_ui::div(ui).id_u64(kui_ui::eid_index(kui_ui::eid_hash("welcome-progress"), category))
        .role(kgpui::Role.ProgressIndicator).aria_label(category_title(st.zh, category))
        .aria_min_numeric_value(0.0).aria_max_numeric_value(size).aria_numeric_value(done)
        .absolute().bottom(0.0).left(0.0).w_full().h(4.0).bg(p.bg_hover)
        .child(kui_ui::div(ui).w(fill).h_full().bg(p.brand_blue));
    return tile.relative().overflow_hidden().child(bar);
}
