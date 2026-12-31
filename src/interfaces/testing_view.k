// KStudio Interface Layer: Dedicated Testing Explorer Sidebar View (M4).
// Displays hierarchical workspace & extension-contributed test suites (`k test`, `cargo test`,
// `pytest`, `bun test`, `vscode.tests.createTestController`) with live pass-rate summary,
// status filters, 1-click Run All / Run Item, click-to-jump, and failure output peek.

namespace testing_view;

import std;
import kgpui;
import kui;
import src.domain.testing_state;
import src.infrastructure.test_runner;
import src.application.app_controller;
import src.interfaces.theme;

fn status_color(status: i32, p: kense_theme::KensePalette) -> kgpui::Hsla {
    if status == testing_state::TEST_PASSED  { return p.green; }
    if status == testing_state::TEST_FAILED  { return p.red; }
    if status == testing_state::TEST_RUNNING { return p.brand_blue; }
    if status == testing_state::TEST_QUEUED  { return p.amber; }
    return p.ink_faint;
}

fn status_glyph(status: i32) -> const u8[:] {
    if status == testing_state::TEST_PASSED  { return "✓"; }
    if status == testing_state::TEST_FAILED  { return "✕"; }
    if status == testing_state::TEST_RUNNING { return "◌"; }
    if status == testing_state::TEST_QUEUED  { return "…"; }
    if status == testing_state::TEST_SKIPPED { return "−"; }
    return "○";
}

fn render_testing_sidebar(ui: kui_ui::Ui&, st: app_controller::AppState&, p: kense_theme::KensePalette, now_ms: i64) -> kui_ui::El {
    let eid_run_all = kui_ui::eid_hash("kense-test-run-all");
    let eid_refresh = kui_ui::eid_hash("kense-test-refresh");
    let eid_f_all   = kui_ui::eid_hash("kense-test-f-all");
    let eid_f_fail  = kui_ui::eid_hash("kense-test-f-fail");
    let eid_f_pass  = kui_ui::eid_hash("kense-test-f-pass");
    let eid_row     = kui_ui::eid_hash("kense-test-row");
    let eid_row_run = kui_ui::eid_hash("kense-test-row-run");

    if ui.was_clicked(eid_refresh) {
        app_controller::discover_workspace_tests(st);
        app_controller::show_toast(st, kense_theme::tr(st.zh, "Refreshed test explorer", "已刷新测试列表"), now_ms);
    }
    if ui.was_clicked(eid_run_all) && !st.test_running {
        app_controller::run_workspace_tests(st, -1, now_ms);
    }
    if ui.was_clicked(eid_f_all)  { st.test_filter_mode = 0; }
    if ui.was_clicked(eid_f_fail) { st.test_filter_mode = 1; }
    if ui.was_clicked(eid_f_pass) { st.test_filter_mode = 2; }

    for i in st.test_items.len {
        if ui.was_clicked(kui_ui::eid_index(eid_row_run, i)) && !st.test_running {
            app_controller::run_workspace_tests(st, i as! i32, now_ms);
            break;
        }
        if ui.was_clicked(kui_ui::eid_index(eid_row, i)) {
            st.test_selected_idx = i as! i32;
            if st.test_items[i].kind == testing_state::TEST_KIND_SUITE {
                st.test_items[i].expanded = !st.test_items[i].expanded;
            }
            if st.test_items[i].file_path.len > 0 {
                let fp = st.test_items[i].file_path[..];
                var nm: u8[..128] = "";
                let bn = app_controller::file_basename(fp);
                let lim = if bn.len > 128 { 128 } else { bn.len };
                if lim > 0 { nm.append(bn[0..lim]); }
                app_controller::open_file_by_full_path(st, fp, nm[..]);
                if st.test_items[i].line > 0 {
                    st.editor_buf.cursor_line = if st.test_items[i].line - 1 < st.editor_buf.lines.len {
                        st.test_items[i].line - 1
                    } else { 0 };
                }
            }
            break;
        }
    }

    let sum = testing_state::compute_summary(st.test_items);
    let pct = testing_state::pass_rate_pct(sum.passed, sum.total);

    var stat_txt: u8[..96] = "";
    format(stat_txt, sum.passed); stat_txt.append("/"); format(stat_txt, sum.total);
    stat_txt.append(" "); stat_txt.append(kense_theme::tr(st.zh, "passed", "通过"));
    if sum.failed > 0 {
        stat_txt.append(" · "); format(stat_txt, sum.failed);
        stat_txt.append(" "); stat_txt.append(kense_theme::tr(st.zh, "failed", "失败"));
    }
    if sum.total > 0 {
        stat_txt.append(" ("); format(stat_txt, pct); stat_txt.append("%)");
    }

    let toolbar = kui_ui::div(ui).w_full().px_pad(10.0).py_pad(6.0).border_b_1().border_color(p.border)
        .flex_col().gap(6.0)
        .child(
            kui_ui::div(ui).w_full().flex_row().items_center().justify_between()
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(6.0)
                        .child(kui_ui::text_el(ui, test_runner::framework_name(st.test_framework)).text_size(11.5).font_semibold().text_color(p.ink))
                        .child(
                            if st.test_running {
                                kui_ui::text_el(ui, kense_theme::tr(st.zh, "Running...", "运行中...")).text_size(10.5).text_color(p.brand_blue)
                            } else {
                                kui_ui::text_el(ui, stat_txt[..]).text_size(10.5).text_color(if sum.failed > 0 { p.red } else { p.ink_muted })
                            }
                        )
                )
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(4.0)
                        .child(
                            kui_ui::div(ui).id_u64(eid_run_all).h(22.0).px_pad(7.0).rounded(5.0).cursor_pointer()
                                .bg(p.brand_blue).hover_bg(p.brand_blue.with_alpha(0.88))
                                .flex_row().items_center().gap(4.0)
                                .child(kui::pro_icon(ui, kui::ProIcon.Play, 10.0, kgpui::hsla(0.0, 0.0, 1.0, 1.0)))
                                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Run All", "全部运行")).text_size(11.0).font_medium().text_color(kgpui::hsla(0.0, 0.0, 1.0, 1.0)))
                        )
                        .child(
                            kui_ui::div(ui).id_u64(eid_refresh).size(22.0).rounded(5.0).cursor_pointer()
                                .bg(p.bg_card).hover_bg(p.bg_hover).border_1().border_color(p.border)
                                .flex_row().items_center().justify_center()
                                .child(kui::pro_icon(ui, kui::ProIcon.Refresh, 11.0, p.ink_secondary))
                        )
                )
        )
        .child(
            kui_ui::div(ui).w_full().flex_row().items_center().gap(4.0)
                .child(
                    kui_ui::div(ui).id_u64(eid_f_all).h(20.0).px_pad(7.0).rounded(4.0).cursor_pointer()
                        .bg(if st.test_filter_mode == 0 { p.bg_active } else { p.bg_card }).hover_bg(p.bg_hover)
                        .flex_row().items_center()
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "All", "全部")).text_size(10.5).text_color(if st.test_filter_mode == 0 { p.brand_blue } else { p.ink_secondary }))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_f_fail).h(20.0).px_pad(7.0).rounded(4.0).cursor_pointer()
                        .bg(if st.test_filter_mode == 1 { p.red.with_alpha(0.14) } else { p.bg_card }).hover_bg(p.bg_hover)
                        .flex_row().items_center()
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Failed", "失败")).text_size(10.5).text_color(if st.test_filter_mode == 1 { p.red } else { p.ink_secondary }))
                )
                .child(
                    kui_ui::div(ui).id_u64(eid_f_pass).h(20.0).px_pad(7.0).rounded(4.0).cursor_pointer()
                        .bg(if st.test_filter_mode == 2 { p.green.with_alpha(0.14) } else { p.bg_card }).hover_bg(p.bg_hover)
                        .flex_row().items_center()
                        .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Passed", "通过")).text_size(10.5).text_color(if st.test_filter_mode == 2 { p.green } else { p.ink_secondary }))
                )
        );

    var list = kui_ui::div(ui).id_u64(kui_ui::eid_hash("kense-test-list")).w_full().flex_1().min_h(0.0)
        .overflow_y_scroll().py_pad(4.0).flex_col().gap(1.0);

    if st.test_items.len == 0 {
        list = list.child(
            kui_ui::div(ui).w_full().p(14.0).flex_col().gap(6.0)
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "No tests discovered yet.", "尚未发现测试用例。")).text_size(12.0).text_color(p.ink_muted))
                .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Supports K (_test.k), Rust (cargo test), Python (pytest), JS/TS (bun test), and VS Code TestController extensions.", "支持 K (_test.k)、Rust (cargo test)、Python (pytest)、JS/TS (bun test) 以及 VS Code TestController 扩展。")).text_size(11.0).text_color(p.ink_faint))
        );
    } else {
        for i in st.test_items.len {
            let it = st.test_items[i];
            if it.parent_idx >= 0 && it.parent_idx < st.test_items.len && !st.test_items[it.parent_idx].expanded {
                continue;
            }
            // Aggregate child statuses into suite node using SMT-verified `aggregate_suite_status` (FAILED dominates!)
            var eff_status = testing_state::clamp_test_status(it.status);
            if it.kind == testing_state::TEST_KIND_SUITE {
                for ci in st.test_items.len {
                    if st.test_items[ci].parent_idx == (i as! i32) {
                        let cst = testing_state::clamp_test_status(st.test_items[ci].status);
                        eff_status = testing_state::aggregate_suite_status(eff_status, cst);
                    }
                }
            }
            if st.test_filter_mode == 1 && eff_status != testing_state::TEST_FAILED { continue; }
            if st.test_filter_mode == 2 && eff_status != testing_state::TEST_PASSED { continue; }

            let indent: f32 = if it.parent_idx >= 0 { 22.0 } else { 8.0 };
            let sel = st.test_selected_idx == (i as! i32);
            var dur: u8[..24] = "";
            if it.duration_ms > 0 { format(dur, it.duration_ms); dur.append("ms"); }

            list = list.child(
                kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_row, i)).w_full().h(24.0)
                    .pl(indent).pr(6.0).rounded(4.0).cursor_pointer()
                    .bg(if sel { p.bg_active } else { kgpui::transparent_black() }).hover_bg(p.bg_hover)
                    .flex_row().items_center().justify_between().gap(4.0)
                    .child(
                        kui_ui::div(ui).flex_1().min_w(0.0).flex_row().items_center().gap(6.0)
                            .child(kui_ui::text_el(ui, status_glyph(eff_status)).text_size(11.5).font_semibold().text_color(status_color(eff_status, p)))
                            .child(kui_ui::text_el(ui, it.label[..]).text_size(12.0).text_color(if it.kind == testing_state::TEST_KIND_SUITE { p.ink } else { p.ink_secondary }).truncate())
                    )
                    .child(
                        kui_ui::div(ui).flex_row().items_center().gap(4.0).flex_none()
                            .child(
                                if dur.len > 0 {
                                    kui_ui::text_el(ui, dur[..]).text_size(10.0).font_mono().text_color(p.ink_faint)
                                } else {
                                    kui_ui::div(ui).hidden()
                                }
                            )
                            .child(
                                kui_ui::div(ui).id_u64(kui_ui::eid_index(eid_row_run, i)).size(18.0).rounded(4.0).cursor_pointer()
                                    .hover_bg(p.bg_card).flex_row().items_center().justify_center()
                                    .child(kui::pro_icon(ui, kui::ProIcon.Play, 9.0, p.ink_muted))
                            )
                    )
            );
        }
    }

    var out_box = kui_ui::div(ui).hidden();
    if st.test_last_output.len > 0 {
        let preview_len = if st.test_last_output.len > 600 { 600 } else { st.test_last_output.len };
        let start_off = st.test_last_output.len - preview_len;
        out_box = kui_ui::div(ui).w_full().h(110.0).flex_none().border_t_1().border_color(p.border)
            .bg(p.bg_card).p(8.0).overflow_y_scroll().flex_col().gap(4.0)
            .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "TEST OUTPUT", "测试输出")).text_size(10.0).font_semibold().text_color(p.ink_muted))
            .child(kui_ui::text_el(ui, st.test_last_output[start_off..st.test_last_output.len]).text_size(10.5).font_mono().text_color(p.ink_secondary));
    }

    return kui_ui::div(ui).w_full().flex_1().min_h(0.0).flex_col().overflow_hidden()
        .child(toolbar)
        .child(list)
        .child(out_box);
}
