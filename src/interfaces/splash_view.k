// Kense Interfaces Layer: Startup Splash Animation Screen.
// Smooth critically-damped entrance of the KCode/Kense app icon, ambient #4D60FD aura,
// staggered wordmark reveal, kinetic loading progress track, and instant Skip affordance.

namespace splash_view;

import src.domain.release_info;
import std;
import math;
import kgpui;
import kui;
import src.application.app_controller;
import src.interfaces.theme;

fn clamp01(v: f32) -> f32 {
    if v < 0.0 { return 0.0; }
    if v > 1.0 { return 1.0; }
    return v;
}

fn ease_out_expo(t: f32) -> f32 {
    let u = clamp01(t);
    if u >= 1.0 { return 1.0; }
    return 1.0 - pow(2.0, (-10.0 * (u as f64))) as f32;
}

fn render_splash(ui: kui_ui::Ui&, st: app_controller::AppState&) -> kui_ui::El {
    let p = kense_theme::palette();
    let eid_skip = kui_ui::eid_hash("kense-splash-skip");

    if ui.was_clicked(eid_skip) {
        app_controller::skip_splash(st);
    }

    // Normalized timeline t in [0.0, 1.0] across 2.2s startup sequence
    let t = clamp01(st.splash_progress);

    // Stage 1 (0.00..0.38): Icon tile scales & lifts in with glowing halo
    let icon_e = ease_out_expo(t / 0.36);
    let icon_size: f32 = 72.0 + 16.0 * icon_e; // 72 -> 88px smooth spring scale
    let icon_alpha = clamp01(t / 0.20);

    // Stage 2 (0.20..0.55): Wordmark + tagline fade & rise smoothly
    let title_e = ease_out_expo((t - 0.18) / 0.34);
    let title_alpha = clamp01((t - 0.18) / 0.24);
    let sub_alpha = clamp01((t - 0.32) / 0.24);

    // Stage 3 (0.35..0.92): Smooth exit fade at tail (0.90..1.00)
    let exit_fade: f32 = if t > 0.88 { clamp01(1.0 - (t - 0.88) / 0.12) } else { 1.0 };

    // Kinetic breathing radial halo
    let pulse: f32 = 0.5 + 0.5 * (sin((t * 6.28318) as f64) as f32);
    let glow_alpha: f32 = (0.18 + 0.12 * pulse) * icon_alpha * exit_fade;

    // Progress bar fill width (out of 216px)
    let bar_w: f32 = 216.0;
    let fill_w: f32 = max(14.0, bar_w * ease_out_expo(t / 0.92));

    let status_label = if t < 0.34 {
        kense_theme::tr(st.zh, "Initializing workspace...", "正在初始化工作区...")
    } else if t < 0.68 {
        kense_theme::tr(st.zh, "Loading local tools...", "正在加载本地工具...")
    } else {
        kense_theme::tr(st.zh, "Preparing KStudio workspace...", "准备进入 KStudio 工作台...")
    };

    kui_ui::div(ui)
        .size_full().bg(p.bg_deep).relative().overflow_hidden()
        .flex_col().items_center().justify_center()
        // Ambient Kense #4D60FD radial atmosphere
        .child(
            kui_ui::div(ui)
                .absolute().inset_0().flex_row().items_center().justify_center()
                .opacity(glow_alpha)
                .child(kui_ui::radial_glow_el(ui, 440.0, 440.0, p.brand_blue, false))
        )
        // Secondary subtle cool cyan halo offset
        .child(
            kui_ui::div(ui)
                .absolute().inset_0().flex_row().items_center().justify_center()
                .opacity(glow_alpha * 0.45)
                .child(kui_ui::radial_glow_el(ui, 260.0, 260.0, p.cyan_avatar, true))
        )
        // Center hero lockup
        .child(
            kui_ui::div(ui)
                .flex_col().items_center().gap(0.0).opacity(exit_fade)
                // Animated KCode / Kense app icon tile with outer subtle ring
                .child(
                    kui_ui::div(ui)
                        .size(104.0).flex_row().items_center().justify_center()
                        .opacity(icon_alpha)
                        .child(
                            kui_ui::div(ui)
                                .p(6.0).rounded(26.0)
                                .bg(p.brand_blue.with_alpha(0.08 + 0.08 * pulse))
                                .border_1().border_color(p.brand_blue.with_alpha(0.24 + 0.14 * pulse))
                                .child(kense_theme::kcode_app_tile(ui, icon_size))
                        )
                )
                // Staggered Kense wordmark
                .child(
                    kui_ui::div(ui)
                        .mt(20.0 + 10.0 * (1.0 - title_e)).opacity(title_alpha)
                        .flex_row().items_center().gap(8.0)
                        .child(
                            kui_ui::text_el(ui, "KStudio")
                                .text_size(34.0).font_bold().text_color(p.ink)
                        )
                )
                // Subtitle
                .child(
                    kui_ui::div(ui)
                        .mt(8.0).opacity(sub_alpha)
                        .child(
                            kui_ui::text_el(ui, kense_theme::tr(st.zh, "Unified AI Engineering Platform", "AI工程一体化研发平台"))
                                .text_size(15.0).text_color(p.ink_secondary)
                        )
                )
                // Kinetic progress track
                .child(
                    kui_ui::div(ui)
                        .mt(28.0).w(bar_w).h(4.0).rounded_full().bg(p.bg_composer_in).overflow_hidden()
                        .opacity(sub_alpha)
                        .child(
                            kui_ui::div(ui)
                                .w(fill_w).h_full().rounded_full()
                                .bg_gradient(p.brand_blue, p.cyan_avatar, 0.0, true)
                        )
                )
                // Live phase status caption
                .child(
                    kui_ui::div(ui)
                        .mt(14.0).h(22.0).opacity(sub_alpha)
                        .child(
                            kui_ui::text_el(ui, status_label)
                                .text_size(13.0).text_color(kui_ui::rgb(0x9AA2B5))
                        )
                )
        )
        // Top-right Skip pill with nested Esc keycap
        .child(
            kui_ui::div(ui)
                .id_u64(eid_skip).absolute().top(12.0).right(18.0)
                .h(32.0).pl(13.0).pr(7.0).rounded_full().cursor_pointer()
                .bg(p.bg_card.with_alpha(0.88)).hover_bg(p.bg_hover)
                .border_1().border_color(p.border_strong)
                .flex_row().items_center().justify_center().gap(7.0)
                .child(
                    kui_ui::text_el(ui, kense_theme::tr(st.zh, "Skip", "跳过"))
                        .text_size(13.0).font_medium().text_color(p.ink_secondary)
                )
                .child(kense_theme::kbd_cap(ui, "Esc"))
        )
        // Bottom version watermark
        .child(
            kui_ui::div(ui)
                .absolute().bottom(20.0).left(0.0).right(0.0)
                .flex_row().items_center().justify_center().gap(6.0).opacity(0.84 * exit_fade)
                .child(kui_ui::text_el(ui, str("KStudio v", release_info::APP_VERSION)).text_size(12.5).text_color(kui_ui::rgb(0x7B8396)))
        )
}
