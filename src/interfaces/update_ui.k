// Kense Interfaces Layer: GitHub Releases Update UI (KChat-Style Popover & Rail Badge).
// Shows live streaming byte progress & speed, version delta chip, release notes,
// one-click atomic update, and one-click detached relaunch.

namespace update_ui;

import std;
import kgpui;
import kui;
import src.domain.release_info;
import src.application.app_controller;
import src.interfaces.theme;
import src.interfaces.motion;

fn append_mb1(out: u8[>..]&, bytes: i64) {
    let tenths = (bytes * 10) / 1048576;
    let whole = tenths / 10;
    let frac = tenths % 10;
    format(out, whole);
    out.push('.');
    format(out, frac);
    out.append(" MB");
}

fn format_update_telemetry(dl: i64, tot: i64, bps: i64, out: u8[>..]&) {
    out.clear();
    if tot > 0 {
        append_mb1(out, dl);
        out.append(" / ");
        append_mb1(out, tot);
    } else if dl > 0 {
        append_mb1(out, dl);
    }
    if bps > 0 {
        if out.len > 0 { out.append(" · "); }
        if bps >= 1048576 {
            append_mb1(out, bps);
            out.append("/s");
        } else {
            let kb = bps / 1024;
            format(out, if kb > 0 { kb } else { 1 });
            out.append(" KB/s");
        }
    }
}

// Compact left-rail update status button (mirrors KChat ActivityBar button above Settings)
fn render_rail_update_btn(ui: kui_ui::Ui&, st: app_controller::AppState&) -> kui_ui::El {
    let p = kense_theme::palette();
    let eid = kui_ui::eid_hash("kense-rail-update-btn");
    if ui.was_clicked(eid) {
        st.update_popover_open = !st.update_popover_open;
        st.user_menu_open = false;
    }

    let state = st.update_state;
    let is_dl = state == release_info::UPD_DOWNLOADING;
    let has_dot = state == release_info::UPD_AVAILABLE ||
                  state == release_info::UPD_READY_RESTART ||
                  state == release_info::UPD_ERROR;
    let dot_col = if state == release_info::UPD_READY_RESTART {
        p.green
    } else if state == release_info::UPD_ERROR {
        p.red
    } else {
        p.brand_blue
    };

    var btn = kui_ui::div(ui)
        .id_u64(eid).size(32.0).rounded(8.0).cursor_pointer().relative()
        .bg(if st.update_popover_open { p.bg_active } else { kgpui::transparent_black() })
        .hover_bg(p.bg_hover)
        .flex_col().items_center().justify_center();

    if is_dl {
        var pct_buf: u8[..12] = "";
        format(pct_buf, st.update_progress_pct);
        pct_buf.push('%');
        btn = btn.child(kui_ui::text_el(ui, pct_buf[..]).text_size(10.0).font_bold().text_color(p.brand_blue));
    } else {
        btn = btn.child(kui::pro_icon(ui, kui::ProIcon.Download, 15.5, if has_dot { p.ink } else { p.ink_muted }));
    }

    if has_dot {
        btn = btn.child(
            kui_ui::div(ui).absolute().top(4.0).right(4.0).size(7.0).rounded_full().bg(dot_col)
        );
    }
    return btn;
}

// Anchored KChat-style Update Popover (version delta, notes, live streaming progress, atomic apply & restart)
fn render_update_popover(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64) -> kui_ui::El {
    let pop_alpha = kense_motion::sample_popover(if st.update_popover_open { 42 } else { 0 });
    if !st.update_popover_open && pop_alpha <= 0.01 {
        return kui_ui::div(ui).hidden();
    }
    let p = kense_theme::palette();
    let eid_close   = kui_ui::eid_hash("kense-upd-close");
    let eid_later = kui_ui::eid_hash("kstudio-upd-later");
    let eid_outside = kui_ui::eid_hash("kstudio-upd-outside");
    let eid_check   = kui_ui::eid_hash("kense-upd-check");
    let eid_install = kui_ui::eid_hash("kense-upd-install");
    let eid_restart = kui_ui::eid_hash("kense-upd-restart");

    if ui.was_clicked(eid_close) || ui.was_clicked(eid_later) || ui.was_clicked(eid_outside) {
        st.update_popover_open = false;
        return kui_ui::div(ui).hidden();
    }
    if ui.was_clicked(eid_check) { app_controller::request_update_check(st, false, now_ms); }
    if ui.was_clicked(eid_install) { app_controller::request_update_apply(st, now_ms); }
    if st.update_popover_open && ui.was_clicked(eid_restart) {
        if app_controller::relaunch_after_update(st, now_ms) {
            ui.quit_requested = true;
        }
    }

    let state = st.update_state;
    var ver_line: u8[>..] = [];
    ver_line.push('v');
    ver_line.append(release_info::APP_VERSION);
    if st.update_release.latest_version.len > 0 && (state == release_info::UPD_AVAILABLE || state == release_info::UPD_DOWNLOADING || state == release_info::UPD_READY_RESTART) {
        ver_line.append("  ->  v");
        ver_line.append(st.update_release.latest_version[..]);
    }

    let title_txt = if state == release_info::UPD_AVAILABLE {
        kense_theme::tr(st.zh, "Update Available", "发现新版本")
    } else if state == release_info::UPD_DOWNLOADING {
        kense_theme::tr(st.zh, "Downloading & Verifying...", "正在下载并校验更新...")
    } else if state == release_info::UPD_READY_RESTART {
        kense_theme::tr(st.zh, "Update Installed", "更新已就绪")
    } else if state == release_info::UPD_CHECKING {
        kense_theme::tr(st.zh, "Checking GitHub Releases...", "正在检测 GitHub Releases...")
    } else if state == release_info::UPD_ERROR {
        kense_theme::tr(st.zh, "Update Check Failed", "更新失败")
    } else {
        kense_theme::tr(st.zh, "KStudio Updates", "KStudio 版本更新")
    };

    var body = kui_ui::div(ui).w_full().flex_col().gap(10.0);

    // Version badge row
    body = body.child(
        kui_ui::div(ui).w_full().flex_row().items_center().justify_between()
            .child(
                kui_ui::div(ui).h(24.0).px_pad(9.0).rounded_full().bg(p.bg_composer_in).border_1().border_color(p.border)
                    .flex_row().items_center()
                    .child(kui_ui::text_el(ui, ver_line[..]).text_size(12.0).font_medium().text_color(p.ink))
            )
            .child(kui_ui::text_el(ui, "GitHub Releases").text_size(11.5).text_color(p.ink_faint))
    );

    // Live progress bar + MB/speed telemetry while downloading/verifying
    if state == release_info::UPD_DOWNLOADING {
        let fill_w: f32 = max(12.0, (284.0 * (st.update_progress_pct as f32)) / 100.0);
        var tel: u8[>..] = [];
        format_update_telemetry(st.update_dl_bytes, st.update_total_bytes, st.update_speed_bps, tel);
        body = body
            .child(
                kui_ui::div(ui).w(284.0).h(5.0).rounded_full().bg(p.bg_composer_in).overflow_hidden()
                    .child(kui_ui::div(ui).w(fill_w).h_full().rounded_full().bg(p.brand_blue))
            )
            .child(
                kui_ui::text_el(ui, if tel.len > 0 { tel[..] } else { kense_theme::tr(st.zh, "Verifying SHA-256 & codesign...", "正在校验 SHA-256 与签名...") })
                    .text_size(12.0).text_color(p.ink_secondary)
            );
    } else if state == release_info::UPD_ERROR && st.update_error.len > 0 {
        body = body.child(
            kui_ui::div(ui).w_full().p(10.0).rounded(8.0).bg(p.red.with_alpha(0.10)).border_1().border_color(p.red.with_alpha(0.35))
                .max_h(130.0).overflow_y_scroll().child(kui_ui::paragraph_el(ui, st.update_error[..], 294.0, 12.5, 18.0, p.ink))
        );
    } else if state == release_info::UPD_READY_RESTART {
        body = body.child(
            kui_ui::paragraph_el(ui, kense_theme::tr(st.zh, "Update verified. Restart KStudio to finish.", "更新已校验，重启 KStudio 后生效。"), 312.0, 12.5, 18.0, p.ink_secondary)
        );
    } else if state == release_info::UPD_AVAILABLE && st.update_release.notes.len > 0 {
        body = body.child(
            kui_ui::div(ui).w_full().px_pad(12.0).py_pad(10.0).rounded(8.0).bg(p.bg_composer).border_1().border_color(p.border)
                .max_h(158.0).overflow_y_scroll().child(kui_ui::paragraph_el(ui, st.update_release.notes[..], 290.0, 12.5, 18.0, p.ink_secondary))
        );
    } else if state == release_info::UPD_UP_TO_DATE {
        body = body.child(
            kui_ui::text_el(ui, kense_theme::tr(st.zh, "No compatible KStudio update available.", "暂无适用于此版本的更新。"))
                .text_size(13.0).text_color(p.ink_secondary)
        );
    } else {
        body = body.child(
            kui_ui::paragraph_el(ui, if st.auto_update_disabled {
                kense_theme::tr(st.zh, "Updates are disabled for this session.", "本次启动已禁用更新。")
            } else if state == release_info::UPD_CHECKING {
                kense_theme::tr(st.zh, "Looking for a compatible version…", "正在查找适用于当前系统的版本…")
            } else { kense_theme::tr(st.zh, "Check for a new version of KStudio.", "检查是否有新版本可用。") }, 312.0, 12.5, 18.0, p.ink_muted)
        );
    }

    // Action footer buttons
    var actions = kui_ui::div(ui).w_full().pt(4.0).flex_row().items_center().justify_end().gap(8.0);
    if state == release_info::UPD_AVAILABLE {
        actions = actions
            .child(
                kui_ui::div(ui).id_u64(eid_later).h(32.0).px_pad(12.0).rounded(8.0).cursor_pointer()
                    .bg(p.bg_composer_in).hover_bg(p.bg_hover).flex_row().items_center()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Later", "稍后")).text_size(13.0).text_color(p.ink_secondary))
            )
            .child(
                kui_ui::div(ui).id_u64(eid_install).h(32.0).px_pad(14.0).rounded(8.0).cursor_pointer()
                    .bg(p.brand_blue).hover_bg(p.action_blue_h).flex_row().items_center()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Update Now", "立即更新")).text_size(13.0).font_semibold().text_color(p.white))
            );
    } else if state == release_info::UPD_READY_RESTART {
        st.restart_idle_offered = app_controller::restart_busy(st);
        let label = if st.restart_pending { kense_theme::tr(st.zh, "Cancel Restart", "取消重启") }
            else if st.restart_idle_offered { kense_theme::tr(st.zh, "Restart When Idle", "空闲后重启") }
            else { kense_theme::tr(st.zh, "Restart Now", "立即重启") };
        actions = actions
            .child(
                kui_ui::div(ui).id_u64(eid_restart).h(32.0).px_pad(14.0).rounded(8.0).cursor_pointer()
                    .bg(p.green).hover_bg(kui_ui::rgb(0x16A34A)).flex_row().items_center()
                    .child(kui_ui::text_el(ui, label).text_size(13.0).font_semibold().text_color(p.black))
            );
    } else if !st.auto_update_disabled && state != release_info::UPD_DOWNLOADING && state != release_info::UPD_CHECKING {
        actions = actions
            .child(
                kui_ui::div(ui).id_u64(eid_check).h(32.0).px_pad(14.0).rounded(8.0).cursor_pointer()
                    .bg(p.bg_composer_in).hover_bg(p.bg_hover).border_1().border_color(p.border_strong)
                    .flex_row().items_center()
                    .child(kui_ui::text_el(ui, kense_theme::tr(st.zh, "Check for Updates", "检查更新")).text_size(13.0).font_medium().text_color(p.ink))
            );
    }

    let lift_y: f32 = 10.0 * (1.0 - pop_alpha);
    let card = kui_ui::div(ui).id("kstudio-update-card")
        .absolute().z_index(85).bottom(52.0 - lift_y).left(if st.sidebar_on_right { max(8.0, st.win_lw - 406.0) } else { 54.0 }).w(352.0).overflow_hidden().p(16.0).rounded(14.0)
        .bg(p.bg_card).border_1().border_color(p.border_strong).shadow_lg()
        .opacity(pop_alpha)
        .flex_col().gap(10.0)
        .child(
            kui_ui::div(ui).w_full().flex_row().items_center().justify_between()
                .child(kui_ui::text_el(ui, title_txt).text_size(14.5).font_semibold().text_color(p.ink))
                .child(
                    kui_ui::div(ui).id_u64(eid_close).size(24.0).rounded(6.0).cursor_pointer()
                        .hover_bg(p.bg_hover).flex_row().items_center().justify_center()
                        .child(kui::pro_icon(ui, kui::ProIcon.Close, 13.5, p.ink_muted))
                )
        )
        .child(body)
        .child(actions);
    kui_ui::div(ui).absolute().inset_0().z_index(84)
        .child(kui_ui::div(ui).id_u64(eid_outside).absolute().inset_0())
        .child(card)
}
