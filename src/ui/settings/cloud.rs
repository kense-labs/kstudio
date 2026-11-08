//! Settings › Cloud: how KStudio signs in to DigitalOcean, what new cloud
//! machines come with, and what happens to ones nobody is using.

use gpui::{AnyElement, App, Context, Entity, SharedString, Window, div, prelude::*, px};

use super::SettingsPage;
use crate::cloud::usage::CloudUsage;
use crate::cloud::{CloudOptions, TAILSCALE_KEY, secrets};
use crate::config::CloudSettings;
use crate::ui::github::Load;
use crate::ui::input::{InputEvent, TextInput};
use crate::ui::kit::{self, Button, ButtonStyle, card, section_title};
use crate::ui::theme::{Theme, mono_font};

pub(super) struct CloudState {
    options: Option<Load<CloudOptions>>,
    /// What the cloud machines cost (see cloud::usage).
    usage: Option<CloudUsage>,
    token: Entity<TextInput>,
    access_key_id: Entity<TextInput>,
    access_key_secret: Entity<TextInput>,
    tailscale_key: Entity<TextInput>,
    busy: bool,
    /// What the last action did: (is an error, text).
    message: Option<(bool, String)>,
}

impl CloudState {
    pub(super) fn new(
        window: &mut Window,
        cx: &mut Context<SettingsPage>,
    ) -> (CloudState, Vec<gpui::Subscription>) {
        let token = cx.new(|cx| TextInput::new(cx, "dop_v1_…").mono().secret());
        let access_key_id = cx.new(|cx| TextInput::new(cx, "AccessKey ID").mono());
        let access_key_secret = cx.new(|cx| TextInput::new(cx, "AccessKey Secret").mono().secret());
        let tailscale_key = cx.new(|cx| TextInput::new(cx, "tskey-auth-…（可选）").mono().secret());
        let subs = vec![
            cx.subscribe_in(
                &token,
                window,
                |this: &mut SettingsPage, _, e: &InputEvent, _, cx| {
                    if *e == InputEvent::Submit {
                        this.cloud_connect("token", cx);
                    }
                },
            ),
            cx.subscribe_in(
                &access_key_secret,
                window,
                |this: &mut SettingsPage, _, e: &InputEvent, _, cx| {
                    if *e == InputEvent::Submit {
                        this.cloud_connect_aliyun(cx);
                    }
                },
            ),
            cx.subscribe_in(
                &tailscale_key,
                window,
                |this: &mut SettingsPage, _, e: &InputEvent, _, cx| {
                    if *e == InputEvent::Submit {
                        this.save_tailscale_key(cx);
                    }
                },
            ),
        ];
        (
            CloudState {
                options: None,
                usage: None,
                token,
                access_key_id,
                access_key_secret,
                tailscale_key,
                busy: false,
                message: None,
            },
            subs,
        )
    }
}

impl SettingsPage {
    /// Reads the account, regions and sizes (when the Cloud tab opens).
    pub(super) fn load_cloud(&mut self, cx: &mut Context<Self>) {
        let engine = self.engine.clone();
        if self.cloud.options.is_none() {
            self.cloud.options = Some(Load::Loading);
        }
        let job = engine.runtime().spawn({
            let engine = engine.clone();
            async move { engine.cloud_options().await }
        });
        let usage = engine.runtime().spawn({
            let engine = engine.clone();
            async move { engine.cloud_usage().await }
        });
        let task = cx.spawn(async move |this, cx| {
            if let Ok(options) = job.await {
                let _ = this.update(cx, |this, cx| {
                    this.cloud.options = Some(Load::Ready(options));
                    cx.notify()
                });
            }
            if let Ok(usage) = usage.await {
                let _ = this.update(cx, |this, cx| {
                    this.cloud.usage = Some(usage);
                    cx.notify()
                });
            }
        });
        self._tasks.push(task);
    }

    /// What the cloud machines cost: now, this month, by its end, each one,
    /// and the account's bill when KStudio may read it.
    pub(super) fn cloud_usage_section(&self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let body: AnyElement = match &self.cloud.usage {
            None => div()
                .p(px(14.))
                .flex()
                .items_center()
                .gap(px(6.))
                .text_size(px(12.5))
                .text_color(theme.text_muted)
                .child(kit::spinner("cloud-usage", 12., theme.text_muted))
                .child("正在统计…")
                .into_any_element(),
            Some(u) => {
                let now = chrono::Utc::now();
                let month_end = crate::cloud::usage::month_start(now)
                    .checked_add_months(chrono::Months::new(1))
                    .map(|t| (t - chrono::Duration::days(1)).format("%b %-d").to_string())
                    .unwrap_or_default();
                let live = u.machines.iter().filter(|m| m.machine_id.is_some()).count();
                let symbol = crate::cloud::currency_symbol(u.currency);
                let bill_name = if u.currency == "CNY" {
                    "阿里云账单"
                } else {
                    "DigitalOcean 账单"
                };
                let stat = |label: String, value: String, sub: String| {
                    div()
                        .flex()
                        .flex_col()
                        .flex_1()
                        .min_w(px(0.))
                        .gap(px(2.))
                        .child(
                            div()
                                .text_size(px(11.))
                                .text_color(theme.text_placeholder)
                                .child(label),
                        )
                        .child(
                            div()
                                .font_family(mono_font())
                                .text_size(px(15.))
                                .child(value),
                        )
                        .child(
                            div()
                                .truncate()
                                .text_size(px(11.5))
                                .text_color(theme.text_muted)
                                .child(sub),
                        )
                };
                let bill = match (&u.account, &u.account_error) {
                    (Some(b), _) => stat(
                        "DigitalOcean 账单".into(),
                        format!("${:.2}", b.month_to_date_usage),
                        "本月，整个账户".into(),
                    ),
                    _ => stat(
                        bill_name.into(),
                        "—".into(),
                        if u.account_needs_sign_in {
                            "需要额外权限".into()
                        } else {
                            "尚未共享".into()
                        },
                    ),
                };
                let rows: Vec<AnyElement> = u
                    .machines
                    .iter()
                    .map(|m| {
                        let (word, color) = match m.power.as_deref() {
                            Some("on") => ("已开机", theme.success),
                            Some("off") => ("已关机 · 仍计费", theme.warning),
                            Some("starting") => ("启动中", theme.text_muted),
                            Some("destroyed") => ("已销毁", theme.text_placeholder),
                            _ => ("—", theme.text_placeholder),
                        };
                        let place = crate::cloud::region_city(&m.region)
                            .map(str::to_string)
                            .unwrap_or_else(|| m.region.to_uppercase());
                        let gone = m.machine_id.is_none();
                        div()
                            .flex()
                            .items_center()
                            .gap(px(12.))
                            .px(px(14.))
                            .py(px(9.))
                            .border_t_1()
                            .border_color(theme.border_variant)
                            .when(gone, |d| d.opacity(0.6))
                            .child(
                                div()
                                    .flex()
                                    .flex_col()
                                    .flex_1()
                                    .min_w(px(0.))
                                    .child(
                                        div()
                                            .flex()
                                            .items_center()
                                            .gap(px(8.))
                                            .text_size(px(12.5))
                                            .child(m.name.clone())
                                            .child(
                                                div()
                                                    .text_size(px(11.5))
                                                    .text_color(color)
                                                    .child(word),
                                            ),
                                    )
                                    .child(
                                        div()
                                            .truncate()
                                            .text_size(px(11.5))
                                            .text_color(theme.text_placeholder)
                                            .child(format!(
                                                "{place} · {}",
                                                crate::cloud::size_label(&m.size)
                                            )),
                                    ),
                            )
                            .child(
                                div()
                                    .w(px(90.))
                                    .flex_none()
                                    .font_family(mono_font())
                                    .text_size(px(12.))
                                    .text_color(theme.text_muted)
                                    .child(if gone {
                                        "—".to_string()
                                    } else {
                                        format!("{symbol}{:.3}/h", m.price_hourly)
                                    }),
                            )
                            .child(
                                div()
                                    .w(px(110.))
                                    .flex_none()
                                    .flex()
                                    .justify_end()
                                    .font_family(mono_font())
                                    .text_size(px(12.5))
                                    .child(format!("{symbol}{:.2}", m.this_month)),
                            )
                            .into_any_element()
                    })
                    .collect();
                div()
                    .flex()
                    .flex_col()
                    .child(
                        div()
                            .flex()
                            .gap(px(16.))
                            .px(px(14.))
                            .py(px(12.))
                            .child(stat("当前费用".into(), format!("{symbol}{:.3}/h", u.hourly_now), format!("{live} 台机器（含已关机）")))
                            .child(stat("本月".into(), format!("{symbol}{:.2}", u.this_month), "截至目前".into()))
                            .child(stat(format!("截至 {month_end}"), format!("{symbol}{:.2}", u.month_if_kept), "若继续保留".into()))
                            .child(bill),
                    )
                    .when(!rows.is_empty(), |d| {
                        d.child(
                            div()
                                .flex()
                                .items_center()
                                .gap(px(12.))
                                .px(px(14.))
                                .pt(px(8.))
                                .pb(px(6.))
                                .border_t_1()
                                .border_color(theme.border_variant)
                                .text_size(px(11.))
                                .text_color(theme.text_placeholder)
                                .child(div().flex_1().child("机器"))
                                .child(div().w(px(90.)).flex_none().child("费率"))
                                .child(div().w(px(110.)).flex_none().flex().justify_end().child("本月")),
                        )
                        .children(rows)
                    })
                    .when_some(u.account_error.clone().filter(|_| u.account.is_none()), |d, e| {
                        d.child(
                            div()
                                .flex()
                                .items_center()
                                .gap(px(8.))
                                .px(px(14.))
                                .py(px(10.))
                                .border_t_1()
                                .border_color(theme.border_variant)
                                .child(div().flex_1().min_w(px(0.)).truncate().text_size(px(12.)).text_color(theme.text_muted).child(e))
                                .child(if u.account_needs_sign_in {
                                    Button::new("do-sign-in-again", "重新登录").loading(self.cloud.busy).on_click(cx.listener(|this, _, _, cx| this.cloud_connect("oauth", cx)))
                                } else {
                                    Button::new("do-billing", "打开账单").icon("external-link").on_click(|_, _, cx| cx.open_url("https://cloud.digitalocean.com/account/billing"))
                                }),
                        )
                    })
                    // A column, so the sentence wraps (wrapping text in a row mis-measures).
                    .child(
                        div()
                            .flex()
                            .flex_col()
                            .px(px(14.))
                            .py(px(10.))
                            .border_t_1()
                            .border_color(theme.border_variant)
                            .child(div().w_full().min_w(px(0.)).text_size(px(12.)).text_color(theme.text_muted).child(u.billing)),
                    )
                    .into_any_element()
            }
        };
        div()
            .flex()
            .flex_col()
            .gap(px(10.))
            .child(section_title(theme, "用量与费用", None))
            .child(card(theme).child(body))
            .into_any_element()
    }

    fn cloud_connect(&mut self, method: &'static str, cx: &mut Context<Self>) {
        if self.cloud.busy {
            return;
        }
        let token =
            (method == "token").then(|| self.cloud.token.read(cx).text().trim().to_string());
        if token.as_deref() == Some("") {
            return;
        }
        self.cloud.busy = true;
        self.cloud.message = None;
        cx.notify();
        let engine = self.engine.clone();
        let job = engine.runtime().spawn({
            let engine = engine.clone();
            async move {
                engine
                    .cloud_sign_in(method, token, |url| crate::util::open_url(url))
                    .await
            }
        });
        let task = cx.spawn(async move |this, cx| {
            let result = job.await.unwrap_or_else(|e| Err(e.to_string()));
            let _ = this.update(cx, |this, cx| {
                this.cloud.busy = false;
                // Connected shows itself; only a failure needs saying.
                this.cloud.message = result.err().map(|e| (true, e));
                this.cloud.token.update(cx, |i, cx| i.set_text("", cx));
                this.load_cloud(cx);
                cx.notify();
            });
        });
        self._tasks.push(task);
    }

    fn cloud_connect_aliyun(&mut self, cx: &mut Context<Self>) {
        if self.cloud.busy {
            return;
        }
        let id = self.cloud.access_key_id.read(cx).text().trim().to_string();
        let secret = self
            .cloud
            .access_key_secret
            .read(cx)
            .text()
            .trim()
            .to_string();
        if id.is_empty() || secret.is_empty() {
            self.cloud.message = Some((true, "请填写 AccessKey ID 和 AccessKey Secret。".into()));
            cx.notify();
            return;
        }
        self.cloud.busy = true;
        self.cloud.message = None;
        cx.notify();
        let engine = self.engine.clone();
        let job = engine.runtime().spawn({
            let engine = engine.clone();
            async move { engine.cloud_sign_in_aliyun(id, secret).await }
        });
        let task = cx.spawn(async move |this, cx| {
            let result = job.await.unwrap_or_else(|e| Err(e.to_string()));
            let _ = this.update(cx, |this, cx| {
                this.cloud.busy = false;
                this.cloud.message = result.err().map(|e| (true, e));
                this.cloud
                    .access_key_secret
                    .update(cx, |i, cx| i.set_text("", cx));
                this.load_cloud(cx);
                cx.notify();
            });
        });
        self._tasks.push(task);
    }

    fn cloud_sign_out(&mut self, cx: &mut Context<Self>) {
        self.engine.cloud_sign_out();
        self.cloud.message = None;
        self.load_cloud(cx);
        cx.notify();
    }

    fn save_cloud(&mut self, f: impl FnOnce(&mut CloudSettings), cx: &mut Context<Self>) {
        let mut s = self.engine.settings();
        f(&mut s.cloud);
        if let Err(e) = self.engine.update_settings(s) {
            self.cloud.message = Some((true, e));
        }
        cx.notify();
    }

    fn save_tailscale_key(&mut self, cx: &mut Context<Self>) {
        let key = self.cloud.tailscale_key.read(cx).text().trim().to_string();
        let dir = self.engine.paths().dir.clone();
        self.cloud.message = Some(match key.is_empty() {
            true => {
                secrets::delete(&dir, TAILSCALE_KEY);
                (false, "已移除 Tailscale 密钥。".into())
            }
            false => match secrets::set(&dir, TAILSCALE_KEY, &key) {
                Ok(()) => (false, "已保存 Tailscale 密钥。".into()),
                Err(e) => (true, e),
            },
        });
        self.cloud
            .tailscale_key
            .update(cx, |i, cx| i.set_text("", cx));
        cx.notify();
    }

    pub(super) fn cloud_section(&self, theme: &Theme, cx: &mut Context<Self>) -> impl IntoElement {
        let settings = self.engine.settings().cloud;
        let method = settings.digitalocean_auth.clone();
        let options = match &self.cloud.options {
            Some(Load::Ready(o)) => Some(o.clone()),
            _ => None,
        };
        let loading = matches!(self.cloud.options, Some(Load::Loading) | None);
        let providers = segmented(
            theme,
            "cloud-provider",
            &[
                (crate::cloud::DIGITALOCEAN, "DigitalOcean"),
                (crate::cloud::ALIYUN, "阿里云"),
            ],
            &settings.provider,
            cx,
            |this, value, cx| {
                this.save_cloud(|c| c.provider = value.into(), cx);
                this.cloud.options = None;
                this.cloud.usage = None;
                this.cloud.message = None;
                this.load_cloud(cx);
            },
        );

        // How to sign in.
        let methods = segmented(
            theme,
            "do-auth",
            &[
                ("token", "API 令牌"),
                ("oauth", "浏览器"),
                ("doctl", "doctl"),
            ],
            &method,
            cx,
            |this, value, cx| {
                this.save_cloud(|c| c.digitalocean_auth = value.into(), cx);
                this.cloud.message = None;
                this.load_cloud(cx);
            },
        );
        let status: AnyElement = match (&options, loading) {
            (_, true) => div()
                .flex()
                .items_center()
                .gap(px(6.))
                .text_size(px(12.5))
                .text_color(theme.text_muted)
                .child(kit::spinner("cloud-check", 12., theme.text_muted))
                .child("正在检查…")
                .into_any_element(),
            (Some(o), _) if o.account.is_some() => {
                let a = o.account.clone().unwrap_or_default();
                div()
                    .flex()
                    .items_center()
                    .gap(px(8.))
                    .text_size(px(12.5))
                    .child(kit::icon("circle-check", 14., theme.success))
                    .child(div().flex_1().child(match &a.team {
                        Some(t) => format!("已连接：{} · {t}", a.email),
                        None => format!("已连接：{}", a.email),
                    }))
                    .when(method != "doctl", |d| {
                        d.child(
                            Button::new("do-signout", "退出登录")
                                .style(ButtonStyle::Ghost)
                                .on_click(cx.listener(|this, _, _, cx| this.cloud_sign_out(cx))),
                        )
                    })
                    .into_any_element()
            }
            (o, _) => {
                let oauth_ok = o.as_ref().is_some_and(|o| o.oauth_available);
                match method.as_str() {
                    "oauth" if oauth_ok => Button::new("do-oauth", "使用 DigitalOcean 登录")
                        .style(ButtonStyle::Primary)
                        .loading(self.cloud.busy)
                        .on_click(cx.listener(|this, _, _, cx| this.cloud_connect("oauth", cx)))
                        .into_any_element(),
                    "oauth" => note(
                        theme,
                        "当前版本的 KStudio 暂不支持浏览器登录，请使用 API 令牌或 doctl。",
                    )
                    .into_any_element(),
                    "doctl" => div()
                        .flex()
                        .items_center()
                        .gap(px(8.))
                        .child(note(
                            theme,
                            "请在终端中运行 `doctl auth init`，然后重新检查。",
                        ))
                        .child(
                            Button::new("do-doctl", "重新检查")
                                .icon("refresh-cw")
                                .on_click(
                                    cx.listener(|this, _, _, cx| this.cloud_connect("doctl", cx)),
                                ),
                        )
                        .into_any_element(),
                    _ => div()
                        .flex()
                        .flex_col()
                        .gap(px(8.))
                        .child(
                            div()
                                .flex()
                                .items_center()
                                .gap(px(8.))
                                .child(div().flex_1().child(self.cloud.token.clone()))
                                .child(
                                    Button::new("do-connect", "连接")
                                        .style(ButtonStyle::Primary)
                                        .loading(self.cloud.busy)
                                        .on_click(cx.listener(|this, _, _, cx| {
                                            this.cloud_connect("token", cx)
                                        })),
                                ),
                        )
                        .child(
                            div()
                                .id("do-token-link")
                                .text_size(px(12.))
                                .text_color(theme.text_accent)
                                .cursor_pointer()
                                .child("在 DigitalOcean 上创建令牌（读写权限）")
                                .on_click(|_, _, _| {
                                    crate::util::open_url(
                                        "https://cloud.digitalocean.com/account/api/tokens",
                                    )
                                }),
                        )
                        .into_any_element(),
                }
            }
        };
        let error = options
            .as_ref()
            .and_then(|o| o.error.clone())
            .filter(|_| options.as_ref().is_some_and(|o| o.signed_in));
        let account = div()
            .flex()
            .flex_col()
            .gap(px(10.))
            .child(section_title(theme, "DigitalOcean", None))
            .child(
                card(theme)
                    .px(px(14.))
                    .py(px(12.))
                    .gap(px(12.))
                    .child(row(theme, "登录方式", methods.into_any_element()))
                    .child(status)
                    .children(
                        error.map(|e| div().text_size(px(12.)).text_color(theme.error).child(e)),
                    )
                    .children(self.cloud.message.clone().map(|(bad, m)| {
                        div()
                            .text_size(px(12.))
                            .text_color(if bad { theme.error } else { theme.success })
                            .child(m)
                    })),
            );

        let aliyun_account = {
            let connected = options.as_ref().and_then(|o| o.account.clone());
            let status: AnyElement = if loading {
                div()
                    .flex()
                    .items_center()
                    .gap(px(6.))
                    .text_size(px(12.5))
                    .text_color(theme.text_muted)
                    .child(kit::spinner("aliyun-check", 12., theme.text_muted))
                    .child("正在读取 ECS 地域、规格和价格…")
                    .into_any_element()
            } else if let Some(account) = connected {
                div()
                    .flex()
                    .items_center()
                    .gap(px(8.))
                    .text_size(px(12.5))
                    .child(kit::icon("circle-check", 14., theme.success))
                    .child(div().flex_1().child(format!("已连接：{}", account.email)))
                    .child(
                        Button::new("aliyun-signout", "退出登录")
                            .style(ButtonStyle::Ghost)
                            .on_click(cx.listener(|this, _, _, cx| this.cloud_sign_out(cx))),
                    )
                    .into_any_element()
            } else {
                div().flex().flex_col().gap(px(10.))
                    .child(row(theme, "AccessKey ID", self.cloud.access_key_id.clone().into_any_element()))
                    .child(row(theme, "AccessKey Secret", self.cloud.access_key_secret.clone().into_any_element()))
                    .child(div().flex().items_center().gap(px(10.))
                        .child(Button::new("aliyun-connect", "连接并验证").style(ButtonStyle::Primary)
                            .loading(self.cloud.busy)
                            .on_click(cx.listener(|this, _, _, cx| this.cloud_connect_aliyun(cx))))
                        .child(note(theme, "推荐使用仅授予所需 ECS 权限的 RAM 用户或角色；Secret 只保存在系统钥匙串。")))
                    .into_any_element()
            };
            let provider_error = options.as_ref().and_then(|o| o.error.clone());
            div()
                .flex()
                .flex_col()
                .gap(px(10.))
                .child(section_title(theme, "阿里云 ECS", None))
                .child(
                    card(theme)
                        .px(px(14.))
                        .py(px(12.))
                        .gap(px(12.))
                        .child(status)
                        .children(
                            provider_error
                                .map(|e| div().text_size(px(12.)).text_color(theme.error).child(e)),
                        )
                        .children(self.cloud.message.clone().map(|(bad, m)| {
                            div()
                                .text_size(px(12.))
                                .text_color(if bad { theme.error } else { theme.success })
                                .child(m)
                        }))
                        .child(
                            div()
                                .id("aliyun-ram-link")
                                .text_size(px(12.))
                                .text_color(theme.text_accent)
                                .cursor_pointer()
                                .child("创建 RAM 用户与 AccessKey")
                                .on_click(|_, _, _| {
                                    crate::util::open_url("https://ram.console.aliyun.com/users")
                                }),
                        ),
                )
                .into_any_element()
        };

        // New machines: only with a working sign-in.
        let defaults = options.as_ref().filter(|o| o.account.is_some() && settings.provider == crate::cloud::DIGITALOCEAN).map(|o| {
            // The saved region while it has sizes on offer, else the default (which does).
            let region = Some(settings.region.clone()).filter(|r| crate::cloud::offered(&o.sizes, r).next().is_some()).unwrap_or_else(|| o.default_region.clone());
            let chosen_city = crate::cloud::city_of_slug(&o.regions, &region);
            let regions: Vec<AnyElement> = crate::cloud::cities(&o.regions, &o.sizes)
                .into_iter()
                .map(|(city, slug)| {
                    let selected = chosen_city.as_deref() == Some(city.as_str());
                    chip(theme, SharedString::from(format!("do-region-{slug}")), city, selected)
                        .on_click(cx.listener(move |this, _, _, cx| this.save_cloud(|c| c.region = slug.clone(), cx)))
                        .into_any_element()
                })
                .collect();
            let sizes: Vec<AnyElement> = crate::cloud::offered(&o.sizes, &region)
                .take(8)
                .enumerate()
                .map(|(i, s)| {
                    let selected = s.slug == settings.size;
                    let slug = s.slug.clone();
                    div()
                        .id(("do-size", i))
                        .flex()
                        .items_center()
                        .gap(px(10.))
                        .px(px(10.))
                        .h(px(30.))
                        .rounded(crate::ui::kit::corner(6.))
                        .cursor_pointer()
                        .border_1()
                        .border_color(if selected { theme.accent } else { theme.border_variant })
                        .bg(if selected { theme.accent.opacity(0.08) } else { theme.element })
                        .text_size(px(12.5))
                        .child(div().flex_1().child(format!("{} vCPU · {} GB 内存 · {} GB 磁盘", s.vcpus, s.memory_mb / 1024, s.disk_gb)))
                        .child(div().font_family(mono_font()).text_size(px(12.)).text_color(theme.text_muted).child(format!("${:.0}/mo", s.price_monthly)))
                        .on_click(cx.listener(move |this, _, _, cx| this.save_cloud(|c| c.size = slug.clone(), cx)))
                        .into_any_element()
                })
                .collect();
            // The extras in their groups, one checkbox each, three to a row.
            let page = cx.entity().downgrade();
            let groups: Vec<AnyElement> = crate::cloud::setup::GROUPS
                .iter()
                .map(|(group, ids)| {
                    let boxes: Vec<AnyElement> = ids
                        .iter()
                        .map(|id| {
                            let on = settings.install.iter().any(|p| p == id);
                            let (id, page) = (id.to_string(), page.clone());
                            div()
                                .w(px(160.))
                                .child(kit::checkbox(theme, SharedString::from(format!("do-x-{id}")), on, crate::cloud::setup::extra_name(&id), move |v, _, cx: &mut App| {
                                    let (v, id) = (*v, id.clone());
                                    let _ = page.update(cx, |this, cx| {
                                        this.save_cloud(
                                            |c| {
                                                c.install.retain(|x| *x != id);
                                                if v {
                                                    c.install.push(id);
                                                }
                                            },
                                            cx,
                                        )
                                    });
                                }))
                                .into_any_element()
                        })
                        .collect();
                    div()
                        .flex()
                        .flex_col()
                        .gap(px(8.))
                        .child(div().text_size(px(11.5)).text_color(theme.text_placeholder).child(*group))
                        .child(kit::rows_of(boxes, 3, 10.))
                        .into_any_element()
                })
                .collect();
            let extras = div().flex().flex_col().gap(px(14.)).children(groups);
            let has_key = secrets::get(&self.engine.paths().dir, TAILSCALE_KEY).is_some();
            div()
                .flex()
                .flex_col()
                .gap(px(10.))
                .child(section_title(theme, "新机器", None))
                .child(
                    card(theme)
                        .px(px(14.))
                        .py(px(12.))
                        .gap(px(12.))
                        .child(row(theme, "区域", kit::rows_of(regions, 5, 6.).into_any_element()))
                        .child(row(theme, "规格", div().flex().flex_col().gap(px(4.)).children(sizes).into_any_element()))
                        .child(row(theme, "预装项目", extras.into_any_element()))
                        .when(settings.install.iter().any(|x| x == "tailscale"), |d| {
                            d.child(row(
                                theme,
                                "Tailscale 密钥",
                                div()
                                    .flex()
                                    .flex_col()
                                    .gap(px(6.))
                                    .child(
                                        div()
                                            .flex()
                                            .items_center()
                                            .gap(px(8.))
                                            .child(div().flex_1().child(self.cloud.tailscale_key.clone()))
                                            .child(Button::new("ts-key-save", "保存").on_click(cx.listener(|this, _, _, cx| this.save_tailscale_key(cx)))),
                                    )
                                    .child(note(theme, if has_key { "已保存密钥，新机器将使用它加入你的 tailnet。" } else { "未提供密钥时，KStudio 会为每台新机器打开 Tailscale 批准页面。" }))
                                    .into_any_element(),
                            ))
                        }),
                )
        });

        let aliyun_defaults = options
            .as_ref()
            .filter(|o| o.account.is_some() && settings.provider == crate::cloud::ALIYUN)
            .map(|o| {
                let regions: Vec<AnyElement> = o.regions.iter().map(|r| {
                    let slug = r.slug.clone();
                    let selected = slug == o.default_region;
                    chip(theme, SharedString::from(format!("ali-region-{slug}")), r.name.clone(), selected)
                        .on_click(cx.listener(move |this, _, _, cx| {
                            this.save_cloud(|c| {
                                c.aliyun.region = slug.clone();
                                c.aliyun.zone.clear();
                                c.aliyun.size.clear();
                                c.aliyun.vswitch.clear();
                            }, cx);
                            this.cloud.options = None;
                            this.load_cloud(cx);
                        })).into_any_element()
                }).collect();
                let zones: Vec<AnyElement> = o.zones.iter().map(|z| {
                    let id = z.id.clone();
                    let selected = id == o.default_zone;
                    chip(theme, SharedString::from(format!("ali-zone-{id}")), z.id.clone(), selected)
                        .on_click(cx.listener(move |this, _, _, cx| {
                            this.save_cloud(|c| {
                                c.aliyun.zone = id.clone();
                                c.aliyun.size.clear();
                                c.aliyun.vswitch.clear();
                            }, cx);
                            this.cloud.options = None;
                            this.load_cloud(cx);
                        })).into_any_element()
                }).collect();
                let sizes: Vec<AnyElement> = o.sizes.iter().enumerate().map(|(i, s)| {
                    let selected = s.slug == o.default_size;
                    let slug = s.slug.clone();
                    div().id(("ali-size", i)).flex().items_center().gap(px(10.)).px(px(10.)).h(px(30.))
                        .rounded(crate::ui::kit::corner(6.)).cursor_pointer().border_1()
                        .border_color(if selected { theme.accent } else { theme.border_variant })
                        .bg(if selected { theme.accent.opacity(0.08) } else { theme.element })
                        .text_size(px(12.5))
                        .child(div().flex_1().child(format!("{} · {} vCPU · {} GB 内存", s.slug, s.vcpus, s.memory_mb / 1024)))
                        .child(div().font_family(mono_font()).text_size(px(12.)).text_color(theme.text_muted)
                            .child(format!("¥{:.3}/小时", s.price_hourly)))
                        .on_click(cx.listener(move |this, _, _, cx| this.save_cloud(|c| c.aliyun.size = slug.clone(), cx)))
                        .into_any_element()
                }).collect();
                let images: Vec<AnyElement> = o.images.iter().map(|image| {
                    let id = image.id.clone();
                    let selected = id == o.default_image;
                    chip(theme, SharedString::from(format!("ali-image-{id}")), image.name.clone(), selected)
                        .on_click(cx.listener(move |this, _, _, cx| this.save_cloud(|c| c.aliyun.image = id.clone(), cx)))
                        .into_any_element()
                }).collect();
                let vpcs: Vec<AnyElement> = o.vpcs.iter().map(|vpc| {
                    let id = vpc.id.clone();
                    let selected = id == o.default_vpc;
                    let label = if vpc.name.is_empty() { vpc.id.clone() } else { format!("{} · {}", vpc.name, vpc.id) };
                    chip(theme, SharedString::from(format!("ali-vpc-{id}")), label, selected)
                        .on_click(cx.listener(move |this, _, _, cx| this.save_cloud(|c| {
                            c.aliyun.vpc = id.clone();
                            c.aliyun.vswitch.clear();
                            c.aliyun.security_group.clear();
                        }, cx))).into_any_element()
                }).collect();
                let switches: Vec<AnyElement> = o.vswitches.iter()
                    .filter(|v| v.vpc_id == o.default_vpc && v.zone_id == o.default_zone)
                    .map(|v| {
                        let id = v.id.clone();
                        let selected = id == o.default_vswitch;
                        chip(theme, SharedString::from(format!("ali-vsw-{id}")), v.id.clone(), selected)
                            .on_click(cx.listener(move |this, _, _, cx| this.save_cloud(|c| c.aliyun.vswitch = id.clone(), cx)))
                            .into_any_element()
                    }).collect();
                let groups: Vec<AnyElement> = o.security_groups.iter().filter(|g| g.vpc_id == o.default_vpc)
                    .map(|g| {
                        let id = g.id.clone();
                        let selected = id == o.default_security_group;
                        let label = if g.name.is_empty() { g.id.clone() } else { format!("{} · {}", g.name, g.id) };
                        chip(theme, SharedString::from(format!("ali-sg-{id}")), label, selected)
                            .on_click(cx.listener(move |this, _, _, cx| this.save_cloud(|c| c.aliyun.security_group = id.clone(), cx)))
                            .into_any_element()
                    }).collect();
                div().flex().flex_col().gap(px(10.))
                    .child(section_title(theme, "新阿里云机器", None))
                    .child(card(theme).px(px(14.)).py(px(12.)).gap(px(12.))
                        .child(row(theme, "地域", kit::rows_of(regions, 4, 6.).into_any_element()))
                        .child(row(theme, "可用区", kit::rows_of(zones, 4, 6.).into_any_element()))
                        .child(row(theme, "规格", div().flex().flex_col().gap(px(4.)).children(sizes).into_any_element()))
                        .child(row(theme, "镜像", kit::rows_of(images, 2, 6.).into_any_element()))
                        .child(row(theme, "VPC", kit::rows_of(vpcs, 2, 6.).into_any_element()))
                        .child(row(theme, "vSwitch", kit::rows_of(switches, 2, 6.).into_any_element()))
                        .child(row(theme, "安全组", kit::rows_of(groups, 2, 6.).into_any_element()))
                        .child(note(theme, "按量付费；系统盘默认 40 GB ESSD，公网按流量计费、出带宽 5 Mbit/s。安全组应仅允许可信来源访问 SSH。")))
                    .into_any_element()
            });

        // When nobody uses a cloud machine.
        let idle = segmented(
            theme,
            "do-idle",
            &[
                ("off", "不处理"),
                ("warn", "提醒我"),
                ("poweroff", "关机"),
                ("destroy", "销毁"),
            ],
            &settings.idle_action,
            cx,
            |this, value, cx| this.save_cloud(|c| c.idle_action = value.into(), cx),
        );
        let hours = settings.idle_hours;
        let stepper = div()
            .flex()
            .items_center()
            .gap(px(4.))
            .child(
                Button::icon_only("idle-less", "minus").on_click(cx.listener(
                    move |this, _, _, cx| {
                        this.save_cloud(|c| c.idle_hours = hours.saturating_sub(1).max(1), cx)
                    },
                )),
            )
            .child(
                div()
                    .w(px(70.))
                    .flex()
                    .justify_center()
                    .font_family(mono_font())
                    .text_size(px(12.5))
                    .child(format!("{hours} h")),
            )
            .child(Button::icon_only("idle-more", "plus").on_click(cx.listener(
                move |this, _, _, cx| this.save_cloud(|c| c.idle_hours = (hours + 1).min(72), cx),
            )));
        let warning = match settings.idle_action.as_str() {
            "poweroff" if settings.provider == crate::cloud::ALIYUN => {
                Some("按量 ECS 关机继续计费；公网流量、磁盘等也可能独立计费。")
            }
            "poweroff" => Some("Droplet 关机后，DigitalOcean 仍会计费。"),
            "destroy" => Some("其中的所有数据都会丢失，请先推送你的工作成果。"),
            _ => None,
        };
        let when_idle = div()
            .flex()
            .flex_col()
            .gap(px(10.))
            .child(section_title(theme, "机器闲置时", None))
            .child(
                card(theme)
                    .px(px(14.))
                    .py(px(12.))
                    .gap(px(12.))
                    .child(row(theme, "执行操作", idle.into_any_element()))
                    .when(settings.idle_action != "off", |d| {
                        d.child(row(theme, "闲置时长", stepper.into_any_element()))
                    })
                    .children(warning.map(|w| note(theme, w)))
                    .child(note(
                        theme,
                        "闲置指没有忙碌会话、运行中的任务或 CPU 使用。KStudio 需要保持打开才能检测。",
                    )),
            );

        div()
            .flex()
            .flex_col()
            .gap(px(28.))
            .child(card(theme).px(px(14.)).py(px(12.)).child(row(
                theme,
                "云服务提供商",
                providers.into_any_element(),
            )))
            .child(if settings.provider == crate::cloud::ALIYUN {
                aliyun_account
            } else {
                account.into_any_element()
            })
            .children(defaults)
            .children(aliyun_defaults)
            .child(when_idle)
    }
}

fn row(theme: &Theme, label: &'static str, control: AnyElement) -> impl IntoElement {
    div()
        .w_full()
        .min_w(px(0.))
        .flex()
        .items_start()
        .gap(px(12.))
        .child(
            div()
                .w(px(110.))
                .flex_none()
                .pt(px(5.))
                .text_size(px(12.5))
                .text_color(theme.text_muted)
                .child(label),
        )
        .child(div().flex().flex_1().min_w(px(0.)).child(control))
}

fn note(theme: &Theme, text: &'static str) -> gpui::Div {
    div()
        .text_size(px(12.))
        .text_color(theme.text_placeholder)
        .child(text)
}

fn chip(
    theme: &Theme,
    id: SharedString,
    text: String,
    selected: bool,
) -> gpui::Stateful<gpui::Div> {
    div()
        .id(id)
        .h(px(26.))
        .px(px(9.))
        .flex()
        .items_center()
        .rounded(crate::ui::kit::corner(6.))
        .border_1()
        .cursor_pointer()
        .text_size(px(12.5))
        .border_color(if selected {
            theme.accent
        } else {
            theme.border_variant
        })
        .bg(if selected {
            theme.accent.opacity(0.10)
        } else {
            theme.element
        })
        .text_color(if selected {
            theme.text
        } else {
            theme.text_muted
        })
        .child(text)
}

/// A row of choices, one picked.
fn segmented(
    theme: &Theme,
    id: &'static str,
    choices: &[(&'static str, &'static str)],
    selected: &str,
    cx: &mut Context<SettingsPage>,
    pick: fn(&mut SettingsPage, &'static str, &mut Context<SettingsPage>),
) -> AnyElement {
    let items: Vec<AnyElement> = choices
        .iter()
        .map(|(value, label)| {
            let on = *value == selected;
            let value = *value;
            div()
                .id(SharedString::from(format!("{id}-{value}")))
                .h(px(26.))
                .px(px(11.))
                .flex()
                .items_center()
                .rounded(crate::ui::kit::corner(6.))
                .cursor_pointer()
                .text_size(px(12.5))
                .text_color(if on { theme.text } else { theme.text_muted })
                .when(on, |d| {
                    d.bg(theme.surface)
                        .border_1()
                        .border_color(theme.border)
                        .when(!crate::ui::kit::square(), |d| d.shadow_sm())
                })
                .when(!on, |d| d.hover(|st| st.text_color(theme.text)))
                .child(*label)
                .on_click(cx.listener(move |this, _, _, cx| pick(this, value, cx)))
                .into_any_element()
        })
        .collect();
    div()
        .flex()
        .gap(px(2.))
        .p(px(3.))
        .rounded(crate::ui::kit::corner(8.))
        .bg(theme.element)
        .border_1()
        .border_color(theme.border_variant)
        .children(items)
        .into_any_element()
}
