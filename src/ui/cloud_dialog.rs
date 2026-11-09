//! New cloud machine: provider, instance and network choices, then cloud-init.

use std::sync::Arc;

use gpui::{
    AnyElement, App, Context, Entity, EventEmitter, FocusHandle, Focusable, FontWeight,
    SharedString, Subscription, Window, div, prelude::*, px,
};

use super::dialogs::{DialogEvent, MODAL_CHROME, error_line, field, footer, frame};
use super::github::Load;
use super::input::{InputEvent, TextInput};
use super::kit::{self, Button, ButtonStyle};
use super::theme::{ActiveTheme, mono_font};
use crate::cloud::{CloudCreate, CloudOptions};
use crate::fleet::Engine;

pub struct CloudDialog {
    engine: Arc<Engine>,
    options: Load<CloudOptions>,
    name: Entity<TextInput>,
    provider: String,
    region: String,
    size: String,
    zone: String,
    image: String,
    vpc: String,
    vswitch: String,
    security_group: String,
    system_disk_category: String,
    system_disk_size: u32,
    internet_max_bandwidth_out: u32,
    extras: Vec<String>,
    error: Option<String>,
    _subscriptions: Vec<Subscription>,
}

impl EventEmitter<DialogEvent> for CloudDialog {}

impl CloudDialog {
    pub fn new(engine: Arc<Engine>, window: &mut Window, cx: &mut Context<Self>) -> Self {
        let taken: Vec<String> = engine
            .current()
            .machines
            .iter()
            .map(|m| m.name.to_lowercase())
            .collect();
        let first = (1..)
            .map(|n| format!("dev-{n}"))
            .find(|n| !taken.contains(n))
            .unwrap_or_else(|| "dev".into());
        let name = cx.new(|cx| TextInput::new(cx, "dev-1").with_text(first));
        let subs = vec![cx.subscribe_in(
            &name,
            window,
            |this: &mut Self, _, e: &InputEvent, _, cx| match e {
                InputEvent::Submit => this.submit(cx),
                InputEvent::Cancel => cx.emit(DialogEvent::Dismissed),
                InputEvent::Changed => cx.notify(),
            },
        )];
        let settings = engine.settings().cloud;
        let provider = settings.provider.clone();
        let (region, size) = if provider == crate::cloud::ALIYUN {
            (settings.aliyun.region.clone(), settings.aliyun.size.clone())
        } else {
            (settings.region.clone(), settings.size.clone())
        };
        let mut dialog = CloudDialog {
            engine,
            options: Load::Loading,
            name,
            provider,
            region,
            size,
            zone: settings.aliyun.zone,
            image: settings.aliyun.image,
            vpc: settings.aliyun.vpc,
            vswitch: settings.aliyun.vswitch,
            security_group: settings.aliyun.security_group,
            system_disk_category: settings.aliyun.system_disk_category,
            system_disk_size: settings.aliyun.system_disk_size,
            internet_max_bandwidth_out: settings.aliyun.internet_max_bandwidth_out,
            extras: settings.install,
            error: None,
            _subscriptions: subs,
        };
        dialog.load_options(cx);
        dialog
    }

    fn load_options(&mut self, cx: &mut Context<Self>) {
        self.options = Load::Loading;
        let engine = self.engine.clone();
        let provider = self.provider.clone();
        let region = self.region.clone();
        let zone = self.zone.clone();
        let job = engine.runtime().spawn({
            let engine = engine.clone();
            async move {
                engine
                    .cloud_options_in_zone(&provider, Some(&region), Some(&zone))
                    .await
            }
        });
        cx.spawn(async move |this, cx| {
            if let Ok(options) = job.await {
                let _ = this.update(cx, |this, cx| {
                    this.region = options.default_region.clone();
                    this.zone = options.default_zone.clone();
                    this.size = options.default_size.clone();
                    this.image = options.default_image.clone();
                    this.vpc = options.default_vpc.clone();
                    this.vswitch = options.default_vswitch.clone();
                    this.security_group = options.default_security_group.clone();
                    this.system_disk_category = options.system_disk_category.clone();
                    this.system_disk_size = options.system_disk_size;
                    this.internet_max_bandwidth_out = options.internet_max_bandwidth_out;
                    this.fit_size();
                    this.options = Load::Ready(options);
                    cx.notify();
                });
            }
        })
        .detach();
    }

    fn fit_size(&mut self) {
        let Load::Ready(options) = &self.options else {
            return;
        };
        let mut there = crate::cloud::offered(&options.sizes, &self.region);
        if !crate::cloud::offered(&options.sizes, &self.region).any(|s| s.slug == self.size) {
            self.size = there.next().map(|s| s.slug.clone()).unwrap_or_default();
        }
    }

    pub fn first_focus(&self, cx: &App) -> FocusHandle {
        self.name.focus_handle(cx)
    }

    fn submit(&mut self, cx: &mut Context<Self>) {
        if !matches!(&self.options, Load::Ready(o) if o.account.is_some()) {
            return;
        }
        let req = CloudCreate {
            name: self.name.read(cx).text().trim().to_string(),
            provider: Some(self.provider.clone()),
            region: Some(self.region.clone()),
            size: Some(self.size.clone()),
            zone: Some(self.zone.clone()),
            image: Some(self.image.clone()),
            vpc: Some(self.vpc.clone()),
            vswitch: Some(self.vswitch.clone()),
            security_group: Some(self.security_group.clone()),
            system_disk_category: Some(self.system_disk_category.clone()),
            system_disk_size: Some(self.system_disk_size),
            internet_max_bandwidth_out: Some(self.internet_max_bandwidth_out),
            install: Some(self.extras.clone()),
        };
        match self.engine.cloud_create(req) {
            Ok(op) => cx.emit(DialogEvent::OperationStarted(op)),
            Err(e) => {
                self.error = Some(e);
                cx.notify();
            }
        }
    }
}

impl Focusable for CloudDialog {
    fn focus_handle(&self, cx: &App) -> FocusHandle {
        self.name.focus_handle(cx)
    }
}

impl Render for CloudDialog {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        let cancel = Button::new("cloud-cancel", "取消")
            .style(ButtonStyle::Ghost)
            .on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::Dismissed)))
            .into_any_element();
        let options = match &self.options {
            Load::Ready(o) => o.clone(),
            Load::Loading => {
                return frame(&theme, "新建云机器", None)
                .child(super::dialogs::dismiss_close("cloud-close-loading", cx))
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(8.))
                            .text_size(px(12.5))
                            .text_color(theme.text_muted)
                            .child(kit::spinner("cloud-load", 13., theme.text_muted))
                            .child(format!(
                                "正在读取{}目录与价格…",
                                crate::cloud::provider_name(&self.provider)
                            )),
                    )
                    .child(footer(vec![cancel]));
            }
            Load::Failed(e) => {
                return frame(&theme, "新建云机器", None)
                .child(super::dialogs::dismiss_close("cloud-close-error", cx))
                    .children(error_line(&theme, &Some(e.clone())))
                    .child(footer(vec![cancel]));
            }
        };
        if options.account.is_none() {
            let why = options.error.clone().unwrap_or_else(|| {
                format!(
                    "请先在设置中连接{}账户。",
                    crate::cloud::provider_name(&self.provider)
                )
            });
            return frame(&theme, "新建云机器", None)
            .child(super::dialogs::dismiss_close("cloud-close-empty", cx))
                .child(
                    div()
                        .text_size(px(12.5))
                        .text_color(theme.text_muted)
                        .child(why),
                )
                .child(footer(vec![
                    cancel,
                    Button::new("cloud-settings", "打开设置")
                        .style(ButtonStyle::Primary)
                        .on_click(
                            cx.listener(|_, _, _, cx| cx.emit(DialogEvent::OpenCloudSettings)),
                        )
                        .into_any_element(),
                ]));
        }

        let chip = |id: SharedString, text: String, selected: bool| {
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
        };
        let providers: Vec<AnyElement> = [crate::cloud::DIGITALOCEAN, crate::cloud::ALIYUN]
            .into_iter()
            .map(|provider| {
                let selected = provider == self.provider;
                chip(
                    SharedString::from(format!("create-provider-{provider}")),
                    crate::cloud::provider_name(provider).to_string(),
                    selected,
                )
                .on_click(cx.listener(move |this, _, _, cx| {
                    this.provider = provider.into();
                    let settings = this.engine.settings().cloud;
                    if provider == crate::cloud::ALIYUN {
                        this.region = settings.aliyun.region.clone();
                        this.zone = settings.aliyun.zone.clone();
                        this.size = settings.aliyun.size.clone();
                    } else {
                        this.region = settings.region.clone();
                        this.zone.clear();
                        this.size = settings.size.clone();
                    }
                    this.load_options(cx);
                    cx.notify();
                }))
                .into_any_element()
            })
            .collect();

        let regions: Vec<AnyElement> = if self.provider == crate::cloud::DIGITALOCEAN {
            let chosen_city = crate::cloud::city_of_slug(&options.regions, &self.region);
            crate::cloud::cities(&options.regions, &options.sizes)
                .into_iter()
                .map(|(city, slug)| {
                    let selected = chosen_city.as_deref() == Some(city.as_str());
                    chip(SharedString::from(format!("cr-{slug}")), city, selected)
                        .on_click(cx.listener(move |this, _, _, cx| {
                            this.region = slug.clone();
                            this.fit_size();
                            cx.notify()
                        }))
                        .into_any_element()
                })
                .collect()
        } else {
            options
                .regions
                .iter()
                .map(|r| {
                    let slug = r.slug.clone();
                    chip(
                        SharedString::from(format!("cr-{slug}")),
                        format!("{} · {}", r.name, r.slug),
                        slug == self.region,
                    )
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.region = slug.clone();
                        this.zone.clear();
                        this.size.clear();
                        this.load_options(cx);
                        cx.notify();
                    }))
                    .into_any_element()
                })
                .collect()
        };
        let sizes: Vec<&crate::cloud::Size> = crate::cloud::offered(&options.sizes, &self.region)
            .take(12)
            .collect();
        let picked = options
            .sizes
            .iter()
            .find(|s| s.slug == self.size && s.regions.contains(&self.region))
            .cloned();
        let symbol = crate::cloud::currency_symbol(&options.currency);
        let size_rows: Vec<AnyElement> = sizes
            .iter()
            .enumerate()
            .map(|(i, s)| {
                let selected = s.slug == self.size;
                let slug = s.slug.clone();
                div()
                    .id(("cs", i))
                    .flex()
                    .items_center()
                    .gap(px(10.))
                    .px(px(10.))
                    .h(px(30.))
                    .rounded(crate::ui::kit::corner(6.))
                    .cursor_pointer()
                    .border_1()
                    .border_color(if selected {
                        theme.accent
                    } else {
                        theme.border_variant
                    })
                    .bg(if selected {
                        theme.accent.opacity(0.08)
                    } else {
                        theme.element
                    })
                    .text_size(px(12.5))
                    .child(div().flex_1().child(format!(
                        "{} · {} vCPU · {} GB 内存 · {} GB 磁盘",
                        s.slug,
                        s.vcpus,
                        s.memory_mb / 1024,
                        s.disk_gb
                    )))
                    .child(
                        div()
                            .font_family(mono_font())
                            .text_size(px(12.))
                            .text_color(theme.text_muted)
                            .child(format!("{symbol}{:.3}/小时", s.price_hourly)),
                    )
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.size = slug.clone();
                        cx.notify()
                    }))
                    .into_any_element()
            })
            .collect();

        let mut aliyun_fields: Vec<AnyElement> = Vec::new();
        if self.provider == crate::cloud::ALIYUN {
            let zones: Vec<AnyElement> = options
                .zones
                .iter()
                .map(|z| {
                    let id = z.id.clone();
                    chip(
                        SharedString::from(format!("create-zone-{id}")),
                        z.id.clone(),
                        id == self.zone,
                    )
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.zone = id.clone();
                        this.size.clear();
                        this.vswitch.clear();
                        this.load_options(cx);
                        cx.notify();
                    }))
                    .into_any_element()
                })
                .collect();
            let images: Vec<AnyElement> = options
                .images
                .iter()
                .map(|image| {
                    let id = image.id.clone();
                    chip(
                        SharedString::from(format!("create-image-{id}")),
                        image.name.clone(),
                        id == self.image,
                    )
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.image = id.clone();
                        cx.notify();
                    }))
                    .into_any_element()
                })
                .collect();
            let vpcs: Vec<AnyElement> = options
                .vpcs
                .iter()
                .map(|vpc| {
                    let id = vpc.id.clone();
                    let label = if vpc.name.is_empty() {
                        vpc.id.clone()
                    } else {
                        format!("{} · {}", vpc.name, vpc.id)
                    };
                    let vswitch = options
                        .vswitches
                        .iter()
                        .find(|v| v.vpc_id == id && v.zone_id == self.zone)
                        .map(|v| v.id.clone())
                        .unwrap_or_default();
                    let security_group = options
                        .security_groups
                        .iter()
                        .find(|g| g.vpc_id == id)
                        .map(|g| g.id.clone())
                        .unwrap_or_default();
                    chip(
                        SharedString::from(format!("create-vpc-{id}")),
                        label,
                        id == self.vpc,
                    )
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.vpc = id.clone();
                        this.vswitch = vswitch.clone();
                        this.security_group = security_group.clone();
                        cx.notify();
                    }))
                    .into_any_element()
                })
                .collect();
            let switches: Vec<AnyElement> = options
                .vswitches
                .iter()
                .filter(|v| v.vpc_id == self.vpc && v.zone_id == self.zone)
                .map(|v| {
                    let id = v.id.clone();
                    chip(
                        SharedString::from(format!("create-vsw-{id}")),
                        v.id.clone(),
                        id == self.vswitch,
                    )
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.vswitch = id.clone();
                        cx.notify();
                    }))
                    .into_any_element()
                })
                .collect();
            let groups: Vec<AnyElement> = options
                .security_groups
                .iter()
                .filter(|g| g.vpc_id == self.vpc)
                .map(|g| {
                    let id = g.id.clone();
                    let label = if g.name.is_empty() {
                        g.id.clone()
                    } else {
                        format!("{} · {}", g.name, g.id)
                    };
                    chip(
                        SharedString::from(format!("create-sg-{id}")),
                        label,
                        id == self.security_group,
                    )
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.security_group = id.clone();
                        cx.notify();
                    }))
                    .into_any_element()
                })
                .collect();
            aliyun_fields = vec![
                field(&theme, "可用区", kit::rows_of(zones, 4, 6.), None).into_any_element(),
                field(&theme, "镜像", kit::rows_of(images, 2, 6.), None).into_any_element(),
                field(&theme, "VPC", kit::rows_of(vpcs, 2, 6.), None).into_any_element(),
                field(&theme, "vSwitch", kit::rows_of(switches, 2, 6.), None).into_any_element(),
                field(&theme, "安全组", kit::rows_of(groups, 2, 6.), None).into_any_element(),
                div()
                    .text_size(px(12.))
                    .text_color(theme.text_muted)
                    .child(format!(
                        "{} 系统盘 {} GB · 公网按流量计费，出带宽 {} Mbit/s · 关机继续计费",
                        self.system_disk_category,
                        self.system_disk_size,
                        self.internet_max_bandwidth_out
                    ))
                    .into_any_element(),
            ];
        }

        let this = cx.entity().downgrade();
        let groups: Vec<AnyElement> = crate::cloud::setup::GROUPS
            .iter()
            .map(|(group, ids)| {
                let boxes: Vec<AnyElement> = ids
                    .iter()
                    .map(|id| {
                        let on = self.extras.iter().any(|x| x == id);
                        let (id, this) = (id.to_string(), this.clone());
                        div()
                            .w(px(145.))
                            .child(kit::checkbox(
                                &theme,
                                SharedString::from(format!("cd-x-{id}")),
                                on,
                                crate::cloud::setup::extra_name(&id),
                                move |v, _, cx: &mut App| {
                                    let (v, id) = (*v, id.clone());
                                    let _ = this.update(cx, |d, cx| {
                                        d.extras.retain(|x| *x != id);
                                        if v {
                                            d.extras.push(id);
                                        }
                                        cx.notify()
                                    });
                                },
                            ))
                            .into_any_element()
                    })
                    .collect();
                div()
                    .flex()
                    .flex_col()
                    .gap(px(7.))
                    .child(
                        div()
                            .text_size(px(11.5))
                            .text_color(theme.text_placeholder)
                            .child(*group),
                    )
                    .child(kit::rows_of(boxes, 3, 9.))
                    .into_any_element()
            })
            .collect();
        let extras = div().flex().flex_col().gap(px(12.)).children(groups);
        let price = picked.as_ref().map(|s| {
            div().text_size(px(12.)).text_color(theme.text_muted).child(format!(
                "每小时 {symbol}{:.3}（每月约 {symbol}{:.0}），销毁前持续计费；独立网络与快照费用以云账单为准。",
                s.price_hourly, s.price_monthly
            ))
        });
        let create_label = match &picked {
            Some(s) => format!("创建 · {symbol}{:.0}/月", s.price_monthly),
            None => "创建".into(),
        };
        let body_max = (f32::from(window.viewport_size().height) - MODAL_CHROME).max(220.);
        let fields = div()
            .flex()
            .flex_col()
            .gap(px(14.))
            .child(field(&theme, "名称", self.name.clone(), None))
            .child(field(
                &theme,
                "云服务提供商",
                kit::rows_of(providers, 2, 6.),
                None,
            ))
            .child(field(&theme, "地域", kit::rows_of(regions, 4, 6.), None))
            .children(aliyun_fields)
            .child(field(
                &theme,
                "规格",
                div().flex().flex_col().gap(px(4.)).children(size_rows),
                None,
            ))
            .child(field(&theme, "预装环境", extras, None))
            .children(price);
        frame(
            &theme,
            "新建云机器",
            Some(
                format!(
                    "创建{}实例，自动完成设置并添加到你的机器列表。",
                    crate::cloud::provider_name(&self.provider)
                )
                .into(),
            ),
        )
        .child(super::dialogs::dismiss_close("cloud-close", cx))
        .child(
            div()
                .id("cloud-body")
                .max_h(px(body_max))
                .overflow_y_scroll()
                .child(fields),
        )
        .children(error_line(
            &theme,
            &self.error.clone().or(options.error.clone()),
        ))
        .child(footer(vec![
            cancel,
            Button::new("cloud-create", create_label)
                .style(ButtonStyle::Primary)
                .disabled(picked.is_none())
                .on_click(cx.listener(|this, _, _, cx| this.submit(cx)))
                .into_any_element(),
        ]))
        .font_weight(FontWeight::NORMAL)
    }
}
