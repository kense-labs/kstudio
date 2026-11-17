//! ActivityBar「浏览器」container: launch the Electrobun companion browser.

use gpui::{
    AnyElement, Context, Entity, FontWeight, MouseButton, Window, div, prelude::*, px,
};

use super::arc;
use super::input::{InputEvent, TextInput};
use super::kit::{self, Button, ButtonStyle, card};
use super::overview::page;
use super::root::Root;
use super::theme::ActiveTheme;

#[derive(Default)]
pub struct BrowserUi {
    pub notice: Option<String>,
    pub error: Option<String>,
    pub busy: bool,
}

impl Root {
    pub(super) fn render_browser_sidebar(&self, cx: &mut Context<Self>) -> AnyElement {
        let theme = cx.theme();
        let selected = matches!(self.route, super::root::Route::Browser);
        div()
            .flex()
            .flex_col()
            .flex_none()
            .w(px(self.sidebar_width))
            .h_full()
            .bg(theme.sidebar)
            .border_r_1()
            .border_color(theme.border_variant)
            .child(
                div()
                    .id("browser-sidebar-header")
                    .flex_none()
                    .flex()
                    .items_center()
                    .h(px(super::activity_bar::TITLEBAR_HEIGHT))
                    .px(px(16.))
                    .border_b_1()
                    .border_color(theme.border_variant)
                    .on_mouse_down(MouseButton::Left, |e, window, cx| {
                        super::title_bar_press(e, window, cx)
                    })
                    .child(
                        div()
                            .flex_1()
                            .min_w(px(0.))
                            .truncate()
                            .text_size(px(14.))
                            .font_weight(FontWeight::SEMIBOLD)
                            .text_color(theme.text)
                            .child(super::runtime::RailContainer::Browser.label()),
                    ),
            )
            .child(
                div()
                    .flex()
                    .flex_col()
                    .flex_1()
                    .pt(px(super::root::NAV_LIST_TOP_PAD))
                    .px(px(8.))
                    .child(
                        div()
                            .id("browser-nav-open")
                            .flex()
                            .items_center()
                            .gap(px(10.))
                            .h(px(32.))
                            .px(px(10.))
                            .rounded(kit::corner(8.))
                            .cursor_pointer()
                            .when(selected, |d| d.bg(theme.element_selected))
                            .when(!selected, |d| d.hover(|s| s.bg(theme.ghost_hover)))
                            .child(kit::color_icon(
                                &theme,
                                "external-link",
                                arc::ICON_SM,
                                if selected {
                                    theme.text
                                } else {
                                    theme.text_muted
                                },
                            ))
                            .child(
                                div()
                                    .text_size(px(13.))
                                    .text_color(if selected {
                                        theme.text
                                    } else {
                                        theme.text_muted
                                    })
                                    .child("打开网页"),
                            )
                            .on_click(cx.listener(|this, _, window, cx| {
                                this.navigate(super::root::Route::Browser, window, cx);
                            })),
                    ),
            )
            .into_any_element()
    }

    pub(super) fn render_browser_page(
        &mut self,
        _window: &mut Window,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let theme = cx.theme();
        let status = crate::ops::browser::status();
        let binary_label = status
            .binary
            .as_ref()
            .map(|p| p.display().to_string())
            .unwrap_or_else(|| {
                "未找到（打包后应在 Resources/browser，或本地构建 browser/，或设 KSTUDIO_BROWSER_BIN）"
                    .into()
            });
        let running = !status.running_pids.is_empty();
        let state_label = if running {
            format!("已运行 · {} 个进程", status.running_pids.len())
        } else if status.binary.is_some() {
            "可启动".into()
        } else {
            "未安装".into()
        };
        let state_color = if running {
            theme.success
        } else if status.binary.is_some() {
            theme.text
        } else {
            theme.warning
        };

        let url_field = self.browser_url.clone();
        let recent = status.recent.clone();
        let notice = self.browser_ui.notice.clone();
        let error = self
            .browser_ui
            .error
            .clone()
            .or(status.last_error.clone());
        let busy = self.browser_ui.busy;

        let mut body = div()
            .flex()
            .flex_col()
            .gap(px(16.))
            .child(
                card(&theme)
                    .child(
                        div()
                            .flex()
                            .flex_col()
                            .gap(px(10.))
                            .child(
                                div()
                                    .text_size(px(15.))
                                    .font_weight(FontWeight::SEMIBOLD)
                                    .text_color(theme.text)
                                    .child("通用网页浏览器"),
                            )
                            .child(
                                div()
                                    .text_size(px(13.))
                                    .text_color(theme.text_muted)
                                    .child(
                                        "在独立的 Electrobun 窗口中打开网页（不嵌入 KStudio 主窗口）。",
                                    ),
                            )
                            .child(
                                div()
                                    .flex()
                                    .items_center()
                                    .gap(px(8.))
                                    .child(
                                        div()
                                            .flex_1()
                                            .min_w(px(0.))
                                            .child(url_field),
                                    )
                                    .child(
                                        Button::new(
                                            "browser-open",
                                            if busy { "打开中…" } else { "在浏览器中打开" },
                                        )
                                        .style(ButtonStyle::Primary)
                                        .disabled(busy)
                                        .on_click(cx.listener(|this, _, window, cx| {
                                            this.open_browser_url(window, cx);
                                        })),
                                    ),
                            )
                            .child(
                                div()
                                    .flex()
                                    .flex_col()
                                    .gap(px(4.))
                                    .child(
                                        div()
                                            .text_size(px(12.))
                                            .text_color(state_color)
                                            .child(format!("状态：{state_label}")),
                                    )
                                    .child(
                                        div()
                                            .text_size(px(12.))
                                            .text_color(theme.text_muted)
                                            .child(format!("二进制：{binary_label}")),
                                    ),
                            ),
                    ),
            );

        if let Some(msg) = notice {
            body = body.child(
                div()
                    .text_size(px(13.))
                    .text_color(theme.success)
                    .child(msg),
            );
        }
        if let Some(msg) = error {
            body = body.child(
                div()
                    .text_size(px(13.))
                    .text_color(theme.error)
                    .child(msg),
            );
        }

        if status.binary.is_none() {
            body = body.child(
                card(&theme).child(
                    div()
                        .flex()
                        .flex_col()
                        .gap(px(6.))
                        .text_size(px(13.))
                        .text_color(theme.text_muted)
                        .child("尚未构建 companion 浏览器。在仓库根目录：")
                        .child(
                            div()
                                .font_family(super::theme::code_font())
                                .text_color(theme.text)
                                .child("cd browser && hutch run install && hutch run build"),
                        )
                        .child("详见 browser/README.md。"),
                ),
            );
        }

        if !recent.is_empty() {
            let mut list = div().flex().flex_col().gap(px(4.));
            for (i, url) in recent.into_iter().enumerate() {
                let url_open = url.clone();
                list = list.child(
                    div()
                        .id(("browser-recent", i))
                        .flex()
                        .items_center()
                        .h(px(28.))
                        .px(px(8.))
                        .rounded(kit::corner(6.))
                        .cursor_pointer()
                        .hover(|s| s.bg(theme.ghost_hover))
                        .child(
                            div()
                                .flex_1()
                                .min_w(px(0.))
                                .truncate()
                                .text_size(px(13.))
                                .text_color(theme.text)
                                .child(url),
                        )
                        .on_click(cx.listener(move |this, _, window, cx| {
                            this.browser_url.update(cx, |field, cx| {
                                field.set_text(url_open.clone(), cx);
                            });
                            this.open_browser_url(window, cx);
                        })),
                );
            }
            body = body.child(
                card(&theme).child(
                    div()
                        .flex()
                        .flex_col()
                        .gap(px(8.))
                        .child(
                            div()
                                .text_size(px(13.))
                                .font_weight(FontWeight::MEDIUM)
                                .text_color(theme.text)
                                .child("最近打开"),
                        )
                        .child(list),
                ),
            );
        }

        page("browser-page", &self.page_scroll)
            .child(body)
            .into_any_element()
    }

    pub(super) fn open_browser_url(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let raw = self.browser_url.read(cx).text().to_string();
        match crate::ops::browser::normalize_url(&raw) {
            Ok(url) => {
                self.browser_ui.busy = true;
                self.browser_ui.error = None;
                self.browser_ui.notice = None;
                cx.notify();
                let task = cx.spawn_in(window, async move |this, cx| {
                    let result = crate::ops::browser::open_url(&url).await;
                    this.update(cx, |this, cx| {
                        this.browser_ui.busy = false;
                        match result {
                            Ok(()) => {
                                this.browser_ui.notice = Some(format!("已打开 {url}"));
                                this.browser_ui.error = None;
                            }
                            Err(err) => {
                                crate::ops::browser::remember_error(err.clone());
                                this.browser_ui.error = Some(err);
                                this.browser_ui.notice = None;
                            }
                        }
                        cx.notify();
                    })
                    .ok();
                });
                self.track(task);
            }
            Err(err) => {
                self.browser_ui.error = Some(err);
                self.browser_ui.notice = None;
                cx.notify();
            }
        }
    }
}

pub(super) fn wire_browser_url_input(
    input: &Entity<TextInput>,
    window: &mut Window,
    cx: &mut Context<Root>,
) {
    cx.subscribe_in(input, window, |this, _, event: &InputEvent, window, cx| {
        match event {
            InputEvent::Changed => cx.notify(),
            InputEvent::Submit => this.open_browser_url(window, cx),
            InputEvent::Cancel => {}
        }
    })
    .detach();
}
