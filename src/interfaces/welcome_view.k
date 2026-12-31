// Kense Interfaces Layer: Welcome Screen ("立即开始").
// Frameless ultra-dark launch screen with KCode app icon, crisp mixed CN/EN typography,
// language toggle, and a direct "立即开始" CTA into the Kense workspace.

namespace welcome_view;

import src.domain.release_info;
import std;
import kgpui;
import kui;
import src.application.app_controller;
import src.interfaces.theme;

fn render_welcome(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64) -> kui_ui::El {
    let p = kense_theme::palette();
    let eid_start = kui_ui::eid_hash("kense-welcome-start");
    let eid_lang  = kui_ui::eid_hash("kense-welcome-lang");

    if ui.was_clicked(eid_start) {
        app_controller::enter_workspace(st);
    }
    if ui.was_clicked(eid_lang) {
        app_controller::cycle_display_language(st, ui, now_ms);
    }

    let hero_card = kui_ui::div(ui)
        .w(472.0).p(36.0).rounded(20.0)
        .bg(p.bg_card).border_1().border_color(p.border_strong)
        .shadow_lg()
        .flex_col().items_center().gap(22.0)
        // KCode app icon tile
        .child(
            kui_ui::div(ui)
                .p(6.0).rounded(24.0)
                .bg(p.brand_blue.with_alpha(0.08))
                .border_1().border_color(p.brand_blue.with_alpha(0.24))
                .child(kense_theme::kcode_app_tile(ui, 78.0))
        )
        // Title & mixed CN/EN tagline
        .child(
            kui_ui::div(ui).flex_col().items_center().gap(8.0)
                .child(
                    kui_ui::text_el(ui, kense_theme::tr(st.zh, "Welcome to KStudio", "欢迎使用 KStudio"))
                        .text_size(30.0).font_bold().text_color(p.ink)
                )
                .child(
                    kui_ui::text_el(ui, kense_theme::tr(
                        st.zh,
                        "Focused K code editor",
                        "专注的 K 代码编辑器",
                    )).text_size(15.5).text_color(p.ink_secondary)
                )
        )
        // Primary CTA button: 立即开始 / Get Started (smoothly interpolated across Light <-> Dark)
        .child(
            kui_ui::div(ui)
                .id_u64(eid_start).w_full().h(52.0).rounded(12.0).cursor_pointer()
                .bg(p.cta_bg)
                .hover_bg(p.cta_bg_hover)
                .shadow_md()
                .flex_row().items_center().justify_center().gap(6.0)
                .child(
                    kui_ui::text_el(ui, kense_theme::tr(st.zh, "Get Started", "立即开始"))
                        .text_size(17.0).font_semibold().text_color(p.cta_ink)
                )
                .child(kui::pro_icon(ui, kui::ProIcon.ArrowRight, 18.0, p.cta_ink))
        );

    kui_ui::div(ui)
        .size_full().bg(p.bg_deep).relative().overflow_hidden()
        .flex_col().items_center().justify_center()
        // Ambient radial brand glow
        .child(
            kui_ui::div(ui)
                .absolute().inset_0().flex_row().items_center().justify_center()
                .opacity(if p.is_dark { 0.14 } else { 0.08 })
                .child(kui_ui::radial_glow_el(ui, 560.0, 560.0, p.brand_blue, false))
        )
        // Top-right theme + language switchers (aligned inside 40pt frameless top bar)
        .child(
            kui_ui::div(ui)
                .absolute().top(6.0).right(16.0)
                .flex_row().items_center().gap(8.0)
                .child(kense_theme::render_theme_toggle_btn(ui, st))
                .child(
                    kui_ui::div(ui)
                        .id_u64(eid_lang).h(28.0).px_pad(11.0).rounded_full().cursor_pointer()
                        .bg(p.bg_card).hover_bg(p.bg_hover)
                        .border_1().border_color(p.border_strong)
                        .flex_row().items_center().gap(6.0)
                        .child(kui::pro_icon(ui, kui::ProIcon.Globe, 13.5, p.ink_muted))
                        .child(kui_ui::text_el(ui, app_controller::display_language_name(st, true)).text_size(13.0).font_medium().text_color(p.ink_secondary))
                )
        )
        .child(hero_card)
        // Bottom brand footer
        .child(
            kui_ui::div(ui)
                .absolute().bottom(20.0).left(0.0).right(0.0)
                .flex_row().items_center().justify_center().gap(8.0).opacity(0.75)
                .child(kense_theme::kense_inline_mark(ui, 15.0))
                .child(kui_ui::text_el(ui, str("KStudio v", release_info::APP_VERSION)).text_size(12.5).text_color(p.ink_muted))
        )
        .child(kense_theme::render_toast(ui, st, now_ms))
}
