//! GPUI view for the KStudio custom installer: adaptive Light/Dark mode with organic layered waves,
//! centered KStudio emblem + wordmark + tagline, Welcome screen with pill CTA & license agreement,
//! and Installing screen with bottom-left live status and flush bottom-edge gradient progress bar.

use std::path::PathBuf;
use std::sync::Arc;

use futures::StreamExt;
use gpui::{
    AnyElement, App, BoxShadow, ClickEvent, Context, Image, ImageFormat, KeyDownEvent, PathBuilder, Pixels, Render, Rgba, Toggled, Window, WindowAppearance, canvas, div, img, linear_color_stop,
    linear_gradient, point, prelude::*, px, relative, rgb, rgba,
};

use crate::i18n::{Locale, Strings};
use crate::install::{self, InstallOptions, LICENSE_URL, PRIVACY_URL, Phase, Progress};

const APP_ICON_PNG: &[u8] = include_bytes!("../../../../port/AppIcon.png");

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AppearanceOverride {
    System,
    Light,
    Dark,
}

#[derive(Clone, Debug)]
pub enum ScreenState {
    Welcome { agree_hint: bool },
    Installing { progress: Progress },
    Completed { installed_path: PathBuf },
    Failed { message: String },
}

pub struct InstallerView {
    locale: Locale,
    appearance: AppearanceOverride,
    options: InstallOptions,
    agreed: bool,
    state: ScreenState,
    icon: Arc<Image>,
    focus: gpui::FocusHandle,
}

#[derive(Clone, Copy)]
struct Palette {
    dark: bool,
    bg: Rgba,
    title: Rgba,
    subtitle: Rgba,
    muted: Rgba,
    cta_bg: Rgba,
    cta_hover_bg: Rgba,
    cta_text: Rgba,
    cta_grad_a: Rgba,
    cta_grad_b: Rgba,
    checkbox_border: Rgba,
    checkbox_fill: Rgba,
    link: Rgba,
    error: Rgba,
    wave_back: Rgba,
    wave_mid: Rgba,
    wave_front: Rgba,
    accent_petal_a: Rgba,
    accent_petal_b: Rgba,
    progress_track: Rgba,
    progress_from: Rgba,
    progress_to: Rgba,
}

impl Palette {
    fn for_mode(dark: bool) -> Self {
        if dark {
            Self {
                dark: true,
                bg: rgb(0x262628),
                title: rgb(0xf3f4f6),
                subtitle: rgb(0x9ca3af),
                muted: rgb(0xa1a1aa),
                cta_bg: rgb(0x2d2e33),
                cta_hover_bg: rgb(0x363844),
                cta_text: rgb(0xe0e7ff),
                cta_grad_a: rgb(0x4d60fd),
                cta_grad_b: rgb(0x38bdf8),
                checkbox_border: rgb(0x6b7280),
                checkbox_fill: rgb(0x4d60fd),
                link: rgb(0xe5e7eb),
                error: rgb(0xf87171),
                wave_back: rgba(0xffffff05),
                wave_mid: rgba(0x4d60fd0c),
                wave_front: rgba(0x0000001c),
                accent_petal_a: rgba(0x4d60fd18),
                accent_petal_b: rgba(0xffffff08),
                progress_track: rgba(0xffffff14),
                progress_from: rgb(0x38bdf8),
                progress_to: rgb(0x4d60fd),
            }
        } else {
            Self {
                dark: false,
                bg: rgb(0xffffff),
                title: rgb(0x22252b),
                subtitle: rgb(0x64748b),
                muted: rgb(0x4b5563),
                cta_bg: rgb(0xffffff),
                cta_hover_bg: rgb(0xf4f6ff),
                cta_text: rgb(0x4d60fd),
                cta_grad_a: rgb(0x4d60fd),
                cta_grad_b: rgb(0x38bdf8),
                checkbox_border: rgb(0x9ca3af),
                checkbox_fill: rgb(0x4d60fd),
                link: rgb(0x1f2937),
                error: rgb(0xdc2626),
                wave_back: rgba(0x60a5fa18),
                wave_mid: rgba(0x818cf816),
                wave_front: rgba(0x38bdf814),
                accent_petal_a: rgba(0x60a5fa26),
                accent_petal_b: rgba(0xa78bfa22),
                progress_track: rgba(0x4d60fd16),
                progress_from: rgb(0x38bdf8),
                progress_to: rgb(0x4d60fd),
            }
        }
    }
}

impl InstallerView {
    pub fn new(locale: Locale, appearance: AppearanceOverride, options: InstallOptions, initial_demo_progress: Option<u8>, window: &mut Window, cx: &mut Context<Self>) -> Self {
        cx.observe_window_appearance(window, |_, _, cx| cx.notify()).detach();
        let focus = cx.focus_handle();
        window.focus(&focus, cx);
        let state = match initial_demo_progress {
            Some(pct) => ScreenState::Installing { progress: Progress { phase: Phase::Downloading, percent: pct.min(100) } },
            None => ScreenState::Welcome { agree_hint: false },
        };
        Self {
            locale,
            appearance,
            options,
            agreed: false,
            state,
            icon: Arc::new(Image::from_bytes(ImageFormat::Png, APP_ICON_PNG.to_vec())),
            focus,
        }
    }

    fn is_dark(&self, cx: &App) -> bool {
        match self.appearance {
            AppearanceOverride::Dark => true,
            AppearanceOverride::Light => false,
            AppearanceOverride::System => matches!(cx.window_appearance(), WindowAppearance::Dark | WindowAppearance::VibrantDark),
        }
    }

    fn toggle_agreed(&mut self, cx: &mut Context<Self>) {
        self.agreed = !self.agreed;
        if let ScreenState::Welcome { agree_hint } = &mut self.state
            && self.agreed
        {
            *agree_hint = false;
        }
        cx.notify();
    }

    fn start_install(&mut self, cx: &mut Context<Self>) {
        if !self.agreed {
            self.state = ScreenState::Welcome { agree_hint: true };
            cx.notify();
            return;
        }
        self.begin_install_task(cx);
    }

    fn begin_install_task(&mut self, cx: &mut Context<Self>) {
        if !self.agreed {
            self.state = ScreenState::Welcome { agree_hint: true };
            cx.notify();
            return;
        }
        self.state = ScreenState::Installing { progress: Progress { phase: Phase::Fetching, percent: 2 } };
        cx.notify();

        let options = self.options.clone();
        let (tx, mut rx) = futures::channel::mpsc::unbounded::<Progress>();
        let (done_tx, done_rx) = futures::channel::oneshot::channel();

        std::thread::spawn(move || {
            let result = install::run_install(&options, |progress| {
                let _ = tx.unbounded_send(progress);
            });
            let _ = done_tx.send(result);
        });

        cx.spawn(async move |this, cx| {
            while let Some(progress) = rx.next().await {
                if this
                    .update(cx, |view, cx| {
                        view.state = ScreenState::Installing { progress };
                        cx.notify();
                    })
                    .is_err()
                {
                    return;
                }
            }
            let Ok(result) = done_rx.await else { return };
            let _ = this.update(cx, |view, cx| match result {
                Ok(done) => {
                    view.state = ScreenState::Completed { installed_path: done.installed_path };
                    cx.notify();
                    if done.launched {
                        cx.spawn(async move |_, cx| {
                            cx.background_executor().timer(std::time::Duration::from_millis(900)).await;
                            let _ = cx.update(|cx| cx.quit());
                        })
                        .detach();
                    }
                }
                Err(error) => {
                    view.state = ScreenState::Failed { message: format!("{error:#}") };
                    cx.notify();
                }
            });
        })
        .detach();
    }

    fn handle_key_down(&mut self, event: &KeyDownEvent, _window: &mut Window, cx: &mut Context<Self>) {
        match event.keystroke.key.as_str() {
            "space" if matches!(self.state, ScreenState::Welcome { .. }) => self.toggle_agreed(cx),
            "escape" if matches!(self.state, ScreenState::Failed { .. }) => {
                self.state = ScreenState::Welcome { agree_hint: false };
                cx.notify();
            }
            "enter" => match &self.state {
                ScreenState::Welcome { .. } => self.start_install(cx),
                ScreenState::Failed { .. } => self.begin_install_task(cx),
                ScreenState::Completed { installed_path } => {
                    let _ = install::launch_installed(installed_path);
                    cx.quit();
                }
                ScreenState::Installing { .. } => {}
            },
            _ => {}
        }
    }

    fn background_waves(&self, palette: Palette) -> AnyElement {
        canvas(
            |_, _, _| {},
            move |bounds, _, window, _| {
                let w = bounds.size.width;
                let h = bounds.size.height;
                let x0 = bounds.origin.x;
                let y0 = bounds.origin.y;
                let pt = |fx: f32, fy: f32| point(x0 + w * fx, y0 + h * fy);

                // Back organic wave
                let mut back = PathBuilder::fill();
                back.move_to(pt(0.0, 0.72));
                back.cubic_bezier_to(pt(0.38, 0.56), pt(0.14, 0.58), pt(0.26, 0.52));
                back.cubic_bezier_to(pt(0.76, 0.68), pt(0.52, 0.60), pt(0.62, 0.76));
                back.cubic_bezier_to(pt(1.0, 0.58), pt(0.88, 0.62), pt(0.95, 0.56));
                back.line_to(pt(1.0, 1.0));
                back.line_to(pt(0.0, 1.0));
                back.close();
                if let Ok(path) = back.build() {
                    window.paint_path(path, palette.wave_back);
                }

                // Mid flowing ribbon
                let mut mid = PathBuilder::fill();
                mid.move_to(pt(0.0, 0.80));
                mid.cubic_bezier_to(pt(0.34, 0.66), pt(0.12, 0.68), pt(0.24, 0.62));
                mid.cubic_bezier_to(pt(0.72, 0.80), pt(0.48, 0.70), pt(0.58, 0.85));
                mid.cubic_bezier_to(pt(1.0, 0.72), pt(0.84, 0.76), pt(0.93, 0.69));
                mid.line_to(pt(1.0, 1.0));
                mid.line_to(pt(0.0, 1.0));
                mid.close();
                if let Ok(path) = mid.build() {
                    window.paint_path(path, palette.wave_mid);
                }

                // Foreground soft hill
                let mut front = PathBuilder::fill();
                front.move_to(pt(0.0, 0.89));
                front.cubic_bezier_to(pt(0.42, 0.78), pt(0.18, 0.84), pt(0.30, 0.76));
                front.cubic_bezier_to(pt(1.0, 0.88), pt(0.62, 0.81), pt(0.80, 0.94));
                front.line_to(pt(1.0, 1.0));
                front.line_to(pt(0.0, 1.0));
                front.close();
                if let Ok(path) = front.build() {
                    window.paint_path(path, palette.wave_front);
                }

                // Subtle floating translucent accents (mirroring the delicate organic particles in the reference)
                let mut petal_r = PathBuilder::fill();
                petal_r.move_to(pt(0.77, 0.49));
                petal_r.cubic_bezier_to(pt(0.81, 0.465), pt(0.785, 0.46), pt(0.802, 0.455));
                petal_r.cubic_bezier_to(pt(0.77, 0.49), pt(0.815, 0.492), pt(0.79, 0.502));
                petal_r.close();
                if let Ok(path) = petal_r.build() {
                    window.paint_path(path, palette.accent_petal_a);
                }

                let mut petal_l = PathBuilder::fill();
                petal_l.move_to(pt(0.22, 0.625));
                petal_l.cubic_bezier_to(pt(0.265, 0.61), pt(0.235, 0.595), pt(0.258, 0.595));
                petal_l.cubic_bezier_to(pt(0.22, 0.625), pt(0.268, 0.642), pt(0.235, 0.648));
                petal_l.close();
                if let Ok(path) = petal_l.build() {
                    window.paint_path(path, palette.accent_petal_b);
                }
            },
        )
        .absolute()
        .inset_0()
        .into_any_element()
    }

    fn pill_button(
        &self,
        id: &'static str,
        label: &'static str,
        palette: Palette,
        on_click: impl Fn(&mut Self, &ClickEvent, &mut Window, &mut Context<Self>) + 'static,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        // 1.5px gradient border achieved by a rounded_full gradient shell wrapping the inner pill surface.
        div()
            .id(id)
            .role(gpui::Role::Button)
            .aria_label(label)
            .cursor_pointer()
            .rounded_full()
            .p(px(1.5))
            .bg(linear_gradient(90., linear_color_stop(palette.cta_grad_a, 0.), linear_color_stop(palette.cta_grad_b, 1.)))
            .shadow(vec![BoxShadow {
                color: if palette.dark { rgba(0x4d60fd30).into() } else { rgba(0x4d60fd22).into() },
                offset: point(px(0.), px(6.)),
                blur_radius: px(18.),
                spread_radius: px(0.),
                inset: false,
            }])
            .on_click(cx.listener(on_click))
            .child(
                div()
                    .w(px(196.))
                    .h(px(42.))
                    .rounded_full()
                    .bg(palette.cta_bg)
                    .hover(|s| s.bg(palette.cta_hover_bg))
                    .flex()
                    .items_center()
                    .justify_center()
                    .text_size(px(15.))
                    .font_weight(gpui::FontWeight::MEDIUM)
                    .text_color(palette.cta_text)
                    .child(label),
            )
            .into_any_element()
    }

    fn checkmark(&self, checked: bool, highlight_error: bool, palette: Palette) -> AnyElement {
        let border = if highlight_error {
            palette.error
        } else if checked {
            palette.checkbox_fill
        } else {
            palette.checkbox_border
        };
        let fill = if checked { palette.checkbox_fill } else { rgba(0x00000000) };
        div()
            .w(px(15.))
            .h(px(15.))
            .rounded(px(3.5))
            .border_1()
            .border_color(border)
            .bg(fill)
            .flex()
            .items_center()
            .justify_center()
            .when(checked, |box_el| {
                box_el.child(
                    canvas(
                        |_, _, _| {},
                        |bounds, _, window, _| {
                            let x = bounds.origin.x;
                            let y = bounds.origin.y;
                            let mut path = PathBuilder::stroke(px(1.7));
                            path.move_to(point(x + px(2.5), y + px(6.5)));
                            path.line_to(point(x + px(5.5), y + px(9.5)));
                            path.line_to(point(x + px(11.0), y + px(3.5)));
                            if let Ok(path) = path.build() {
                                window.paint_path(path, rgb(0xffffff));
                            }
                        },
                    )
                    .w(px(13.))
                    .h(px(13.)),
                )
            })
            .into_any_element()
    }

    fn status_line(strings: Strings, progress: &Progress) -> String {
        match progress.phase {
            Phase::Fetching => strings.status_fetching.to_string(),
            Phase::Downloading => format!("{}  {}%", strings.status_downloading, progress.percent),
            Phase::Verifying => format!("{}  {}%", strings.status_verifying, progress.percent),
            Phase::Installing => format!("{}  {}%", strings.status_installing, progress.percent),
            Phase::Launching => format!("{}  {}%", strings.status_launching, progress.percent),
        }
    }
}

impl Render for InstallerView {
    fn render(&mut self, _window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let dark = self.is_dark(cx);
        let palette = Palette::for_mode(dark);
        let strings = self.locale.strings();
        let installing = matches!(self.state, ScreenState::Installing { .. });

        let hero_tagline = if installing { strings.tagline_compact } else { strings.tagline };
        let hero_gap = if installing { px(6.) } else { px(10.) };

        let hero = div()
            .flex()
            .flex_col()
            .items_center()
            .child(
                div()
                    .w(px(92.))
                    .h(px(92.))
                    .rounded(px(22.))
                    .overflow_hidden()
                    .shadow(vec![BoxShadow {
                        color: if dark { rgba(0x00000055).into() } else { rgba(0x1e293b24).into() },
                        offset: point(px(0.), px(10.)),
                        blur_radius: px(24.),
                        spread_radius: px(0.),
                        inset: false,
                    }])
                    .child(img(self.icon.clone()).w(px(92.)).h(px(92.))),
            )
            .child(
                div()
                    .mt(px(18.))
                    .text_size(px(32.))
                    .font_weight(gpui::FontWeight::SEMIBOLD)
                    .text_color(palette.title)
                    .child(strings.product_name),
            )
            .child(
                div()
                    .mt(hero_gap)
                    .text_size(px(15.))
                    .text_color(palette.subtitle)
                    .child(hero_tagline),
            );

        let center_action: Option<AnyElement> = match &self.state {
            ScreenState::Welcome { .. } => Some(
                div()
                    .mt(px(38.))
                    .child(self.pill_button("installer-cta", strings.install_cta, palette, |view, _, _, cx| view.start_install(cx), cx))
                    .into_any_element(),
            ),
            ScreenState::Installing { .. } => None,
            ScreenState::Completed { installed_path } => {
                let path_display = installed_path.display().to_string();
                let open_path = installed_path.clone();
                Some(
                    div()
                        .mt(px(28.))
                        .flex()
                        .flex_col()
                        .items_center()
                        .gap(px(14.))
                        .child(
                            div()
                                .id("installer-done-status")
                                .role(gpui::Role::Label)
                                .aria_label(strings.status_done)
                                .text_size(px(13.))
                                .text_color(palette.muted)
                                .child(format!("{} ({path_display})", strings.status_done)),
                        )
                        .child(self.pill_button(
                            "installer-open-cta",
                            strings.open_cta,
                            palette,
                            move |_, _, _, cx| {
                                let _ = install::launch_installed(&open_path);
                                cx.quit();
                            },
                            cx,
                        ))
                        .into_any_element(),
                )
            }
            ScreenState::Failed { message } => {
                let err_text = format!("{}{}", strings.status_failed_prefix, message);
                Some(
                    div()
                        .mt(px(22.))
                        .max_w(px(580.))
                        .flex()
                        .flex_col()
                        .items_center()
                        .gap(px(16.))
                        .child(
                            div()
                                .id("installer-error")
                                .role(gpui::Role::Label)
                                .aria_label(err_text.clone())
                                .text_size(px(13.))
                                .text_color(palette.error)
                                .child(err_text),
                        )
                        .child(
                            div()
                                .flex()
                                .items_center()
                                .gap(px(18.))
                                .child(self.pill_button("installer-retry-cta", strings.retry_cta, palette, |view, _, _, cx| view.begin_install_task(cx), cx))
                                .child(
                                    div()
                                        .id("installer-back")
                                        .role(gpui::Role::Button)
                                        .aria_label(strings.back_cta)
                                        .cursor_pointer()
                                        .text_size(px(13.))
                                        .text_color(palette.muted)
                                        .hover(|s| s.text_color(palette.title))
                                        .on_click(cx.listener(|view, _, _, cx| {
                                            view.state = ScreenState::Welcome { agree_hint: false };
                                            cx.notify();
                                        }))
                                        .child(strings.back_cta),
                                ),
                        )
                        .into_any_element(),
                )
            }
        };

        let bottom_layer: Option<AnyElement> = match &self.state {
            ScreenState::Welcome { agree_hint } => {
                let show_hint = *agree_hint;
                let agreed = self.agreed;
                Some(
                    div()
                        .absolute()
                        .left(px(28.))
                        .right(px(28.))
                        .bottom(px(22.))
                        .flex()
                        .flex_col()
                        .gap(px(6.))
                        .when(show_hint, |col| {
                            col.child(
                                div()
                                    .id("installer-agree-hint")
                                    .role(gpui::Role::Label)
                                    .aria_label(strings.agree_required_hint)
                                    .text_size(px(12.))
                                    .text_color(palette.error)
                                    .child(strings.agree_required_hint),
                            )
                        })
                        .child(
                            div()
                                .flex()
                                .items_center()
                                .gap(px(8.))
                                .text_size(px(13.))
                                .text_color(palette.muted)
                                .child(
                                    div()
                                        .id("installer-agree-checkbox")
                                        .role(gpui::Role::CheckBox)
                                        .aria_label(strings.agree_checkbox_aria)
                                        .aria_toggled(if agreed { Toggled::True } else { Toggled::False })
                                        .cursor_pointer()
                                        .flex()
                                        .items_center()
                                        .gap(px(8.))
                                        .on_click(cx.listener(|view, _, _, cx| view.toggle_agreed(cx)))
                                        .child(self.checkmark(agreed, show_hint, palette))
                                        .child(strings.agree_prefix),
                                )
                                .child(
                                    div()
                                        .id("installer-license-link")
                                        .role(gpui::Role::Link)
                                        .aria_label(strings.license_label)
                                        .cursor_pointer()
                                        .text_color(palette.link)
                                        .underline()
                                        .on_click(|_, _, cx| cx.open_url(LICENSE_URL))
                                        .child(strings.license_label),
                                )
                                .child(strings.agree_and)
                                .child(
                                    div()
                                        .id("installer-privacy-link")
                                        .role(gpui::Role::Link)
                                        .aria_label(strings.privacy_label)
                                        .cursor_pointer()
                                        .text_color(palette.link)
                                        .underline()
                                        .on_click(|_, _, cx| cx.open_url(PRIVACY_URL))
                                        .child(strings.privacy_label),
                                ),
                        )
                        .into_any_element(),
                )
            }
            ScreenState::Installing { progress } => {
                let status = Self::status_line(strings, progress);
                let ratio = (progress.percent as f32 / 100.0).clamp(0.02, 1.0);
                Some(
                    div()
                        .absolute()
                        .left_0()
                        .right_0()
                        .bottom_0()
                        .flex()
                        .flex_col()
                        .child(
                            div()
                                .id("installer-progress-status")
                                .role(gpui::Role::Label)
                                .aria_label(status.clone())
                                .px(px(28.))
                                .pb(px(16.))
                                .text_size(px(13.))
                                .text_color(palette.muted)
                                .child(status),
                        )
                        .child(
                            div()
                                .w_full()
                                .h(px(5.))
                                .bg(palette.progress_track)
                                .child(
                                    div()
                                        .h_full()
                                        .w(relative(ratio))
                                        .rounded_r_full()
                                        .bg(linear_gradient(90., linear_color_stop(palette.progress_from, 0.), linear_color_stop(palette.progress_to, 1.))),
                                ),
                        )
                        .into_any_element(),
                )
            }
            ScreenState::Completed { .. } | ScreenState::Failed { .. } => None,
        };

        let center_top_pad: Pixels = if installing { px(0.) } else { px(12.) };

        div()
            .id("kstudio-installer-root")
            .track_focus(&self.focus)
            .on_key_down(cx.listener(Self::handle_key_down))
            .relative()
            .size_full()
            .overflow_hidden()
            .bg(palette.bg)
            .child(self.background_waves(palette))
            .child(
                div()
                    .relative()
                    .size_full()
                    .flex()
                    .flex_col()
                    .items_center()
                    .justify_center()
                    .pb(center_top_pad)
                    .child(hero)
                    .children(center_action),
            )
            .children(bottom_layer)
    }
}
