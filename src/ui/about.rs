//! The About page: version, where to find us, licenses, and who built it.

use gpui::{
    AnyElement, App, Context, EventEmitter, FocusHandle, Focusable, FontWeight, Window, div,
    prelude::*, px,
};

use super::dialogs::DialogEvent;
use super::kit::{Button, ButtonStyle, card};
use super::root::{Modal, Root};
use super::theme::{ActiveTheme, Theme};

const WEBSITE: &str = "https://kstudio.dev";
const COMPANY: &str = "https://kense-labs.github.io/";
const EMAIL: &str = "contact@lumarylabs.com";

/// The version, and the build (set `KSTUDIO_BUILD` when building releases).
fn version() -> String {
    let v = env!("CARGO_PKG_VERSION");
    format!("版本 {v}（{}）", option_env!("KSTUDIO_BUILD").unwrap_or(v))
}

/// What the last look at GitHub found: a newer version and how to get it, or
/// that this is the latest. Nothing before the first look.
fn update_card(theme: &Theme, updates: &super::updates::Updates) -> Option<AnyElement> {
    let line = |text: String, color| div().text_size(px(13.)).text_color(color).child(text);
    let body = match (&updates.latest, &updates.error) {
        (Some(u), _) => {
            let (page, download) = (u.page.clone(), u.download.clone());
            let how = match (&u.command, &u.download) {
                (Some(_), _) => "按原来的安装方式更新：",
                (None, Some(_)) => "下载后覆盖安装，现有设置会保留。",
                (None, None) => "前往发布页获取更新。",
            };
            div()
                .flex()
                .flex_col()
                .gap(px(10.))
                .child(
                    div()
                        .text_size(px(15.))
                        .font_weight(FontWeight::SEMIBOLD)
                        .text_color(theme.text)
                        .child(format!("KStudio {} 已发布", u.version)),
                )
                .child(line(how.into(), theme.text_muted))
                .children(u.command.clone().map(|command| {
                    let copy = command.clone();
                    div()
                        .flex()
                        .items_center()
                        .gap(px(8.))
                        .child(
                            div()
                                .px(px(10.))
                                .py(px(6.))
                                .rounded(crate::ui::kit::corner(6.))
                                .bg(theme.element)
                                .font_family(super::theme::mono_font())
                                .text_size(px(12.5))
                                .text_color(theme.text)
                                .child(command),
                        )
                        .child(Button::new("update-copy", "复制").icon("copy").on_click(
                            move |_, _, cx| {
                                cx.write_to_clipboard(gpui::ClipboardItem::new_string(copy.clone()))
                            },
                        ))
                }))
                .child(
                    div()
                        .flex()
                        .gap(px(8.))
                        .children(download.map(|url| {
                            Button::new("update-download", "下载")
                                .style(ButtonStyle::Primary)
                                .icon("arrow-down")
                                .on_click(move |_, _, cx| cx.open_url(&url))
                        }))
                        .child(
                            Button::new("update-notes", "更新内容")
                                .on_click(move |_, _, cx| cx.open_url(&page)),
                        ),
                )
                .into_any_element()
        }
        (None, Some(e)) => line(e.clone(), theme.text_muted).into_any_element(),
        (None, None) if updates.checked => line(
            format!("当前已是最新版本 {}。", env!("CARGO_PKG_VERSION")),
            theme.text_muted,
        )
        .into_any_element(),
        (None, None) => return None,
    };
    Some(
        card(theme)
            .px(px(24.))
            .py(px(18.))
            .child(body)
            .into_any_element(),
    )
}

/// What KStudio includes from others, and under which license.
const COMPONENTS: &[(&str, &str, &str)] = &[
    ("GPUI", "Zed Industries", "Apache-2.0"),
    ("alacritty_terminal", "Alacritty", "Apache-2.0"),
    ("portable-pty", "WezTerm", "MIT"),
    (
        "Geist and Geist Mono",
        "Vercel",
        "SIL Open Font License 1.1",
    ),
    ("Lucide icons", "Lucide", "ISC"),
    ("Phosphor icons", "Phosphor Icons", "MIT"),
    ("Hugeicons", "Hugeicons", "MIT"),
    ("Solar icons", "480 Design", "CC BY 4.0"),
    ("MingCute icons", "MingCute Design", "Apache-2.0"),
    ("Fluent UI System Icons", "Microsoft", "MIT"),
    ("智能体图标", "LobeHub Icons；各标志归其所有者所有", "MIT"),
    (
        "Rust 依赖包",
        "见 THIRD_PARTY_NOTICES.md",
        "MIT / Apache-2.0",
    ),
];

impl Root {
    pub(super) fn render_about(&mut self, cx: &mut Context<Self>) -> AnyElement {
        let theme = cx.theme();
        let wordmark = if theme.canvas.l < 0.5 {
            "brand/wordmark-dark.svg"
        } else {
            "brand/wordmark-light.svg"
        };
        let header = card(&theme)
            .flex_row()
            .items_center()
            .gap(px(20.))
            .p(px(24.))
            .child(gpui::img("brand/icon-512.png").size(px(72.)).flex_none())
            .child(
                div()
                    .flex()
                    .flex_col()
                    .gap(px(4.))
                    .flex_1()
                    .min_w(px(0.))
                    .child(gpui::img(wordmark).w(px(168.)).h(px(50.)).flex_none())
                    .child(
                        div()
                            .text_size(px(14.))
                            .text_color(theme.text_muted)
                            .child(version()),
                    ),
            )
            .child({
                let engine = self.engine.clone();
                Button::new("about-updates", "检查更新…")
                    .loading(super::updates::get(cx).checking)
                    .on_click(move |_, _, cx| super::updates::check_now(engine.clone(), cx))
            });
        let update = update_card(&theme, &super::updates::get(cx));

        let row = |i: usize, title: &'static str, detail: &'static str, action: AnyElement| {
            div()
                .flex()
                .items_center()
                .gap(px(16.))
                .px(px(20.))
                .py(px(14.))
                .when(i > 0, |d| d.border_t_1().border_color(theme.border_variant))
                .child(
                    div()
                        .flex()
                        .flex_col()
                        .gap(px(2.))
                        .flex_1()
                        .min_w(px(0.))
                        .child(
                            div()
                                .text_size(px(14.))
                                .font_weight(FontWeight::SEMIBOLD)
                                .text_color(theme.text)
                                .child(title),
                        )
                        .child(
                            div()
                                .text_size(px(12.5))
                                .text_color(theme.text_muted)
                                .child(detail),
                        ),
                )
                .child(action)
        };
        let links = card(&theme)
            .child(row(
                0,
                "网站",
                "kstudio.dev",
                Button::new("about-web", "打开")
                    .on_click(|_, _, cx| cx.open_url(WEBSITE))
                    .into_any_element(),
            ))
            .child(row(
                1,
                "Kense 氪锶科技",
                "kense-labs.github.io",
                Button::new("about-company", "打开")
                    .on_click(|_, _, cx| cx.open_url(COMPANY))
                    .into_any_element(),
            ))
            .child(row(
                2,
                "反馈",
                EMAIL,
                Button::new("about-mail", "发送邮件")
                    .on_click(|_, _, cx| {
                        cx.open_url(&format!("mailto:{EMAIL}?subject=KStudio%20feedback"))
                    })
                    .into_any_element(),
            ))
            .child(row(
                3,
                "开源许可",
                "KStudio 包含的开源软件",
                Button::new("about-licenses", "查看")
                    .on_click(cx.listener(|this, _, window, cx| {
                        let dialog = cx.new(|cx| LicensesDialog {
                            focus: cx.focus_handle(),
                        });
                        this.show_modal(Modal::Licenses(dialog.clone()), window, cx);
                        this._subscriptions.push(cx.subscribe_in(
                            &dialog,
                            window,
                            Self::on_dialog_event,
                        ));
                    }))
                    .into_any_element(),
            ));

        let built_by = card(&theme)
            .items_center()
            .gap(px(26.))
            .py(px(52.))
            .child(
                div()
                    .text_size(px(12.))
                    .font_weight(FontWeight::SEMIBOLD)
                    .text_color(theme.text_placeholder)
                    .child("出    品"),
            )
            .child(lumary_logo(&theme));

        div()
            .id("about-page")
            .size_full()
            .overflow_y_scroll()
            .track_scroll(&self.page_scroll)
            .flex()
            .flex_col()
            .items_center()
            .px(px(28.))
            .py(px(32.))
            .child(
                div()
                    .w_full()
                    .max_w(px(620.))
                    .flex()
                    .flex_col()
                    .gap(px(16.))
                    .child(header)
                    .children(update)
                    .child(links)
                    .child(built_by),
            )
            .into_any_element()
    }
}

/// The Kense mark and bilingual company name.
fn lumary_logo(theme: &Theme) -> impl IntoElement {
    let mark = if theme.canvas.l < 0.5 {
        "brand/mark-dark.png"
    } else {
        "brand/mark-light.png"
    };
    div()
        .flex()
        .flex_col()
        .items_center()
        .gap(px(12.))
        .child(gpui::img(mark).size(px(72.)))
        .child(
            div()
                .text_size(px(20.))
                .font_weight(FontWeight::MEDIUM)
                .text_color(theme.text)
                .child("Kense"),
        )
        .child(
            div()
                .text_size(px(13.))
                .text_color(theme.text_muted)
                .child("氪锶科技"),
        )
}

/// The components list, in a dialog.
pub struct LicensesDialog {
    focus: FocusHandle,
}

impl EventEmitter<DialogEvent> for LicensesDialog {}

impl Focusable for LicensesDialog {
    fn focus_handle(&self, _: &App) -> FocusHandle {
        self.focus.clone()
    }
}

impl Render for LicensesDialog {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        let rows = COMPONENTS
            .iter()
            .enumerate()
            .map(|(i, (name, by, license))| component_row(&theme, i, name, by, license));
        div()
            .track_focus(&self.focus)
            .w(px(500.))
            .flex()
            .flex_col()
            .gap(px(14.))
            .p(px(18.))
            .rounded(crate::ui::kit::corner(10.))
            .bg(theme.elevated)
            .border_1()
            .border_color(theme.border)
            .when(!crate::ui::kit::square(), |d| d.shadow_lg())
            .text_color(theme.text)
            .child(div().text_size(px(16.)).font_weight(FontWeight::SEMIBOLD).child("开源许可"))
            .child(div().text_size(px(12.5)).text_color(theme.text_muted).child(
                "KStudio 由 Lumary Labs LLC 根据 Apache License 2.0 开源。以下组件按各自许可证使用，完整许可文本已随应用附带。",
            ))
            .child(card(&theme).children(rows))
            .child(
                div().flex().justify_end().child(
                    Button::new("licenses-close", "关闭").style(ButtonStyle::Primary).on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::Dismissed))),
                ),
            )
    }
}

fn component_row(theme: &Theme, i: usize, name: &str, by: &str, license: &str) -> impl IntoElement {
    div()
        .flex()
        .items_center()
        .gap(px(12.))
        .px(px(14.))
        .py(px(9.))
        .when(i > 0, |d| d.border_t_1().border_color(theme.border_variant))
        .child(
            div()
                .flex()
                .flex_col()
                .flex_1()
                .min_w(px(0.))
                .child(
                    div()
                        .text_size(px(13.))
                        .font_weight(FontWeight::MEDIUM)
                        .child(name.to_string()),
                )
                .child(
                    div()
                        .text_size(px(11.5))
                        .text_color(theme.text_placeholder)
                        .child(by.to_string()),
                ),
        )
        .child(
            div()
                .text_size(px(12.))
                .text_color(theme.text_muted)
                .child(license.to_string()),
        )
}
