//! Machine and runner pages, where runners are installed and controlled.

use gpui::{AnyElement, Context, FontWeight, SharedString, div, prelude::*, px};

use super::format;
use super::kit::{self, Button, ButtonStyle, card, chip, icon, kv, meter, pill, section_title};
use super::overview::page;
use super::root::{Root, Route};
use super::theme::{ActiveTheme, Theme, mono_font};
use crate::fleet::model::{Diagnostic, Machine, Operation, Runner, Snapshot, Unreachable};
use crate::ops::RunnerAction;

impl Root {
    pub(super) fn render_machine(&mut self, id: &str, cx: &mut Context<Self>) -> AnyElement {
        let theme = cx.theme();
        let s = self.snapshot.clone();
        let Some(m) = s.machines.iter().find(|m| m.id == id).cloned() else {
            return gone(&theme, "此机器已不在 config.toml 中。").into_any_element();
        };
        let p = m.probe.as_ref().filter(|p| p.ok);
        let busy = s.operations.iter().any(|o| {
            o.status == "running" && o.machine_id.as_deref() == Some(&m.id) && o.kind != "logs"
        });

        // A VM KStudio made is its container on its host, not the 127.0.0.1 ssh goes to.
        let place = m.vm.as_ref().map(|v| {
            format!(
                "{}，位于 {} 上",
                v.container,
                m.parent
                    .as_ref()
                    .map(|p| p.name.clone())
                    .unwrap_or_else(|| v.host.clone())
            )
        });
        let mut meta = vec![place.unwrap_or_else(|| {
            if m.host.is_empty() {
                "未配置主机".to_string()
            } else {
                m.host.clone()
            }
        })];
        if !m.platform.is_empty() {
            meta.push(m.platform.clone());
        }
        // The last check that reached it found this (an offline one keeps it).
        if let Some(v) = m.probe.as_ref().and_then(|p| p.os_version.clone()) {
            meta.push(v);
        }
        let offline = m.is_down();
        let disconnected = m.is_disconnected();
        if offline {
            // Whatever we knew about its connection and git is stale now;
            // look again when it's back.
            self.machine_conn.remove(&m.id);
            self.machine_git.remove(&m.id);
        }
        let checked = match &m.probe {
            Some(p) => format!(
                "更新于 {}（耗时 {:.1} 秒）",
                format::ago(Some(p.checked_at)),
                p.duration_ms as f64 / 1000.0
            ),
            None => "尚未更新".into(),
        };

        // Narrow: the buttons go under the name (and wrap), never off the edge.
        let header = div()
            .flex()
            .flex_wrap()
            .items_start()
            .justify_between()
            .gap(px(12.))
            .child(
                div()
                    .flex_none()
                    .flex()
                    .items_start()
                    .gap(px(12.))
                    .child({
                        let (from, to) = format::machine_tile(&m);
                        kit::tile(format::machine_icon(&m), from, to, 40.)
                    })
                    .child(
                        div()
                            .flex()
                            .flex_col()
                            .gap(px(4.))
                            .child(
                                div()
                                    .flex()
                                    .items_center()
                                    .gap(px(10.))
                                    .child(
                                        div()
                                            .text_size(px(22.))
                                            .font_weight(FontWeight::SEMIBOLD)
                                            .child(m.name.clone()),
                                    )
                                    .child(pill(status_label(&m), theme.machine_status(&m)))
                                    .child({
                                        let (mid, favorite) =
                                            (m.id.clone(), Root::is_favorite(cx, &m.id));
                                        Button::icon_only(
                                            "m-favorite",
                                            if favorite { "star-filled" } else { "star" },
                                        )
                                        .tooltip(if favorite {
                                            "取消收藏"
                                        } else {
                                            "添加到收藏"
                                        })
                                        .on_click(
                                            cx.listener(move |this, _, _, cx| {
                                                this.set_favorite_machine(&mid, !favorite, cx)
                                            }),
                                        )
                                    }),
                            )
                            .child(
                                div()
                                    .font_family(mono_font())
                                    .text_size(px(12.))
                                    .text_color(theme.text_muted)
                                    .child(meta.join("  ·  ")),
                            )
                            .child(
                                div()
                                    .text_size(px(12.))
                                    .text_color(theme.text_placeholder)
                                    .child(checked),
                            ),
                    ),
            )
            .child({
                let mut buttons: Vec<AnyElement> = Vec::new();
                // Disconnected on purpose: connecting is what there is to do.
                if disconnected {
                    let mid = m.id.clone();
                    buttons.push(
                        Button::new("m-connect", "连接")
                            .icon("plug")
                            .style(ButtonStyle::Primary)
                            .on_click(cx.listener(move |this, _, _, cx| {
                                this.set_machine_connected(&mid, true, cx)
                            }))
                            .into_any_element(),
                    );
                }
                // What you come to a machine for first: a session, its desktop.
                let mid = m.id.clone();
                buttons.push(
                    Button::new("m-session", "新建会话")
                        .icon("square-terminal")
                        .style(if disconnected {
                            ButtonStyle::Outlined
                        } else {
                            ButtonStyle::Primary
                        })
                        .disabled(m.host.is_empty() || offline)
                        .on_click(cx.listener(move |this, _, window, cx| {
                            this.show_new_session(Some(mid.clone()), window, cx)
                        }))
                        .into_any_element(),
                );
                if super::format::has_desktop(&m) && !m.local {
                    let mid = m.id.clone();
                    buttons.push(
                        Button::new("m-desktop", "显示桌面")
                            .icon("monitor")
                            .disabled(m.host.is_empty() || offline)
                            .on_click(cx.listener(move |this, _, window, cx| {
                                this.show_display(mid.clone(), None, window, cx)
                            }))
                            .into_any_element(),
                    );
                }
                // The places to go on it, as one group.
                let down = m.host.is_empty() || offline;
                let places = {
                    let (logs, services, files) = (m.id.clone(), m.id.clone(), m.id.clone());
                    let segment = |id: &'static str, label: &'static str, glyph: &'static str| {
                        div()
                            .id(id)
                            .h_full()
                            .flex()
                            .items_center()
                            .gap(px(6.))
                            .px(px(10.))
                            .text_size(px(13.))
                            .text_color(theme.text)
                            .child(icon(glyph, 14., theme.text_muted))
                            .child(label)
                            .when(down, |d| d.opacity(0.45))
                            .when(!down, |d| {
                                d.cursor_pointer().hover(|st| st.bg(theme.element_hover))
                            })
                    };
                    let divider = || div().w(px(1.)).h(px(14.)).bg(theme.border_variant);
                    div()
                        .flex_none()
                        .flex()
                        .items_center()
                        .h(px(26.))
                        .rounded(kit::corner(6.))
                        .overflow_hidden()
                        .bg(theme.element)
                        .border_1()
                        .border_color(theme.border_variant)
                        .child(segment("m-logs", "日志", "scroll-text").when(!down, |d| {
                            d.on_click(cx.listener(move |this, _, window, cx| {
                                this.navigate(Route::Logs(logs.clone()), window, cx)
                            }))
                        }))
                        .child(divider())
                        .child(segment("m-services", "服务", "layers").when(!down, |d| {
                            d.on_click(cx.listener(move |this, _, window, cx| {
                                this.navigate(Route::Services(services.clone()), window, cx)
                            }))
                        }))
                        .child(divider())
                        .child(
                            segment("m-copy", "文件", "folder")
                                .tooltip(|window, cx| {
                                    kit::Tooltip::view(
                                        "浏览其文件，并在机器之间复制".into(),
                                        window,
                                        cx,
                                    )
                                })
                                .when(!down, |d| {
                                    d.on_click(cx.listener(move |this, _, window, cx| {
                                        this.show_copy_files(Some(files.clone()), None, window, cx)
                                    }))
                                }),
                        )
                        .into_any_element()
                };
                buttons.push(places);
                // Then, at the end: refresh it, and the rest (install a runner, remove it).
                let mut end: Vec<AnyElement> = Vec::new();
                if !disconnected {
                    let mid = m.id.clone();
                    end.push(
                        Button::icon_only("m-check", "refresh-cw")
                            .tooltip("重新读取状态、CPU、内存、磁盘、Runner 和会话")
                            .loading(m.checking)
                            .disabled(m.host.is_empty())
                            .on_click(cx.listener(move |this, _, _, _| {
                                this.engine.trigger_check(Some(mid.clone()))
                            }))
                            .into_any_element(),
                    );
                }
                let mid = m.id.clone();
                end.push(
                    Button::icon_only("m-more", "ellipsis")
                        .tooltip("更多")
                        .on_click(cx.listener(move |this, e: &gpui::ClickEvent, _, cx| {
                            this.open_menu(
                                super::menu::MenuTarget::MachineMore(mid.clone()),
                                e.position(),
                                cx,
                            )
                        }))
                        .into_any_element(),
                );
                div()
                    .flex()
                    .flex_wrap()
                    .items_center()
                    .min_w(px(0.))
                    .gap(px(6.))
                    .children(buttons)
                    .child(
                        div()
                            .flex_none()
                            .ml_auto()
                            .flex()
                            .items_center()
                            .gap(px(6.))
                            .children(end),
                    )
            });

        let mut body = page("machine-page", &self.page_scroll).child(header);
        if let Some(c) = &m.cloud {
            body = body.child(self.cloud_card(&theme, &s, &m, c, busy, cx));
        }

        // Where it runs, when that's on another of the user's machines.
        if let Some(parent) = &m.parent {
            body = body.child(self.parent_card(&theme, &s, &m, parent, cx));
        }

        if disconnected {
            body = body.child(self.disconnected_card(&theme, &m, cx));
        }

        // A powered-off cloud machine says so on its cloud card; a stopped VM,
        // or one whose host is off, on the card above.
        if let Some(u) = m.unreachable.as_ref().filter(|u| {
            offline
                && !matches!(
                    u.kind.as_str(),
                    "powered-off" | "stopped" | "host-down" | "installing"
                )
        }) {
            body = body.child(self.unreachable_card(&theme, &m, u, cx));
        }

        if let Some(p) = p {
            let mem = format::mem_fraction(&m);
            let disk = format::disk_used_fraction(&m);
            let cpu_f = p.cpu_pct.map(|v| v as f32 / 100.0);
            body = body.child(
                div()
                    .flex()
                    .gap(px(12.))
                    .child(metric_card(
                        &theme,
                        "CPU",
                        p.cpu_pct.map(|v| format!("{v:.0}%")),
                        p.cores.map(|c| format!("{c} 核")),
                        cpu_f,
                        kit::load_meter_color(&theme, cpu_f.unwrap_or(0.)),
                    ))
                    .child(metric_card(
                        &theme,
                        "内存",
                        mem.map(|f| format!("{:.0}%", f * 100.0)),
                        p.mem_used
                            .zip(p.mem_total)
                            .map(|(u, t)| format!("{} / {}", format::bytes(u), format::bytes(t))),
                        mem,
                        kit::load_meter_color(&theme, mem.unwrap_or(0.)),
                    ))
                    .child(metric_card(
                        &theme,
                        "可用磁盘",
                        p.disk_free.map(format::bytes),
                        p.disk_total.map(|t| {
                            format!(
                                "共 {} · {}",
                                format::bytes(t),
                                p.disk_path.clone().unwrap_or_default()
                            )
                        }),
                        disk,
                        if format::disk_low(&m) {
                            theme.error
                        } else {
                            kit::load_meter_color(&theme, disk.unwrap_or(0.))
                        },
                    ))
                    .children(
                        self.machine_gpus
                            .get(&m.id)
                            .and_then(|g| g.first())
                            .map(|g| {
                                let mem = match (g.memory_used, g.memory_total) {
                                    (Some(u), Some(t)) => format!(
                                        " · {} / {}",
                                        super::services::memory(Some(u)),
                                        super::services::memory(Some(t))
                                    ),
                                    (Some(u), None) => {
                                        format!(" · 已使用 {}", super::services::memory(Some(u)))
                                    }
                                    _ => String::new(),
                                };
                                // "RTX 4090 · 14 GB of 24 GB": the vendor's words are long for a card.
                                let name = g
                                    .name
                                    .trim_start_matches("NVIDIA ")
                                    .trim_start_matches("GeForce ")
                                    .trim_start_matches("AMD ")
                                    .to_string();
                                let busy = g.busy.map(|b| b as f32 / 100.);
                                metric_card(
                                    &theme,
                                    "GPU",
                                    g.busy.map(|b| format!("{b:.0}%")),
                                    Some(format!("{name}{mem}")),
                                    busy,
                                    kit::load_meter_color(&theme, busy.unwrap_or(0.)),
                                )
                            }),
                    )
                    .child(metric_card(
                        &theme,
                        "运行时间",
                        p.uptime_sec.map(format::uptime),
                        (!p.load.is_empty()).then(|| {
                            format!(
                                "负载 {}",
                                p.load
                                    .iter()
                                    .map(|l| format!("{l:.2}"))
                                    .collect::<Vec<_>>()
                                    .join(" ")
                            )
                        }),
                        None,
                        theme.accent,
                    )),
            );
        }

        // The VMs and containers that run on it.
        if let Some(c) = self.hosted_card(&theme, &s, &m, cx) {
            body = body.child(c);
        }

        if !m.host.is_empty() {
            body = body.child(self.machine_sessions(&theme, &s, &m, cx));
            // Its servers, to open here (not for this computer, or one we can't reach).
            if !m.local && !offline {
                body = body.child(self.machine_servers(&theme, &m, cx));
            }
            // Connection and git are about a machine we can reach.
            if !offline {
                if m.host != "local" {
                    body = body.child(self.machine_connection(&theme, &m, cx));
                }
                body = body.child(self.machine_git(&theme, &m, cx));
            }
        }

        let runners: Vec<&Runner> = m
            .runner_ids
            .iter()
            .filter_map(|id| s.runners.iter().find(|r| &r.id == id))
            .collect();
        if m.kind == "runner" || !runners.is_empty() {
            let rows: Vec<AnyElement> = runners
                .iter()
                .enumerate()
                .map(|(i, r)| self.machine_runner_row(&theme, &s, r, i, busy, cx))
                .collect();
            body = body.child(
                div()
                    .flex()
                    .flex_col()
                    .gap(px(10.))
                    .child(section_title(&theme, "Runner", Some(runners.len())))
                    .child(card(&theme).children(rows)),
            );
        } else if !m.host.is_empty() && !offline {
            let mid = m.id.clone();
            body = body.child(
                card(&theme)
                    .p(px(16.))
                    .flex_row()
                    .items_center()
                    .gap(px(12.))
                    .child(kit::color_tile("box", 28.))
                    .child(
                        div()
                            .flex_1()
                            .min_w(px(0.))
                            .text_size(px(12.5))
                            .text_color(theme.text_muted)
                            .child(
                                "此机器上还没有 Runner。安装后会自动注册到 GitHub 并开始接收任务。",
                            ),
                    )
                    .child(
                        Button::new("m-install-empty", "安装 Runner")
                            .icon("plus")
                            .disabled(offline)
                            .on_click(cx.listener(move |this, _, window, cx| {
                                this.show_install_dialog(&mid, window, cx)
                            })),
                    ),
            );
        }

        // Being unreachable has its own card above.
        let diags: Vec<Diagnostic> = m
            .diagnostics
            .iter()
            .filter(|d| d.code != "unreachable")
            .cloned()
            .collect();
        body = body.child(diagnostics_section(&theme, &diags, &s, &m.id, cx));
        if !m.host.is_empty() {
            body = body.child(self.machine_workspaces(&theme, &s, &m, cx));
        }
        body = body.child(self.operations_section(
            &theme,
            &s,
            |o| o.machine_id.as_deref() == Some(id),
            cx,
        ));
        if let Some(notes) = &m.notes {
            body = body.child(
                div()
                    .flex()
                    .flex_col()
                    .gap(px(10.))
                    .child(section_title(&theme, "备注", None))
                    .child(
                        card(&theme).p(px(14.)).child(
                            div()
                                .w_full()
                                .text_size(px(12.5))
                                .text_color(theme.text_muted)
                                .child(notes.clone()),
                        ),
                    ),
            );
        }
        body.into_any_element()
    }

    /// Where a cloud machine runs, what it costs, and its power.
    fn cloud_card(
        &self,
        theme: &Theme,
        s: &Snapshot,
        m: &Machine,
        c: &crate::fleet::model::CloudInfo,
        busy: bool,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let off = m.status == "offline";
        let powering = s
            .operations
            .iter()
            .find(|o| o.status == "running" && o.machine_id.as_deref() == Some(&m.id))
            .and_then(|o| match o.kind.as_str() {
                "cloud-power-on" => Some(true),
                "cloud-power-off" => Some(false),
                _ => None,
            });
        let power_label = match powering {
            Some(true) => "正在开机…",
            Some(false) => "正在关机…",
            None if off => "开机",
            None => "关机",
        };
        use crate::cloud::usage;
        let now = chrono::Utc::now();
        let idle = c
            .idle_since
            .map(|t| (now - t).num_minutes())
            .filter(|min| *min >= 30)
            .map(|min| format!(" · 已闲置 {}", crate::util::short_duration(min as u64 * 60)));
        let state = match powering {
            Some(true) => ("正在开机…".to_string(), theme.text_muted),
            Some(false) => ("正在关机…".to_string(), theme.text_muted),
            None if off => ("已关机 · 仍计费".to_string(), theme.warning),
            None => (
                format!("运行中{}", idle.unwrap_or_default()),
                theme.text_placeholder,
            ),
        };
        let place = crate::cloud::region_city(&c.region)
            .map(str::to_string)
            .unwrap_or_else(|| c.region.to_uppercase());
        let title = format!(
            "{} · {place} · {}",
            crate::cloud::provider_name(&c.provider),
            crate::cloud::size_label(&c.size)
        );
        let symbol = crate::cloud::currency_symbol(crate::cloud::currency(&c.provider));
        let created = c.created_at.unwrap_or(now);
        let month_end = usage::month_start(now)
            .checked_add_months(chrono::Months::new(1))
            .map(|t| (t - chrono::Duration::days(1)).format("%b %-d").to_string())
            .unwrap_or_default();
        let if_kept = usage::month_if_kept_for(&c.provider, c.price_hourly, created, now);
        let age = crate::util::short_duration((now - created).num_seconds().max(0) as u64);
        let stat = |label: &'static str, value: String, sub: String| {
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
        let aliyun = c.provider == crate::cloud::ALIYUN;
        let note = if off {
            (
                "triangle-alert",
                theme.warning,
                if aliyun {
                    "关机不会停止计费：这台按量 ECS 使用关机继续计费模式，销毁后才会停止实例计费。"
                        .to_string()
                } else {
                    "关机不会停止计费：DigitalOcean 会对 Droplet 持续计费，直到将其销毁。"
                        .to_string()
                },
            )
        } else {
            (
                "info",
                theme.text_placeholder,
                if aliyun {
                    format!(
                        "按量 ECS 以 API 小时价估算，每月约 {symbol}{:.2}；流量等独立费用以阿里云账单为准。",
                        c.price_monthly
                    )
                } else {
                    format!(
                        "无论开关机，存在期间均按秒计费，每月最高 {symbol}{:.2}。销毁后才会停止计费。",
                        c.price_monthly
                    )
                },
            )
        };
        let (mid, machine) = (m.id.clone(), m.clone());
        card(theme)
            .child(
                div()
                    .flex()
                    .items_center()
                    .gap(px(12.))
                    .px(px(14.))
                    .py(px(12.))
                    .child({
                        let (from, to) = format::machine_tile(m);
                        kit::tile(format::machine_icon(m), from, to, 28.)
                    })
                    .child(
                        div()
                            .flex()
                            .flex_col()
                            .flex_1()
                            .min_w(px(0.))
                            .gap(px(2.))
                            .child(div().truncate().text_size(px(13.)).child(title))
                            .child(div().text_size(px(11.5)).text_color(state.1).child(state.0)),
                    )
                    .child(
                        Button::new("m-cloud-power", power_label)
                            .icon("power")
                            .disabled(busy)
                            .on_click(
                                cx.listener(move |this, _, _, cx| this.cloud_power(&mid, off, cx)),
                            ),
                    )
                    .child(
                        Button::new("m-cloud-destroy", "销毁…")
                            .style(ButtonStyle::Danger)
                            .disabled(busy)
                            .on_click(cx.listener(move |this, _, window, cx| {
                                this.confirm_remove_machine(&machine, window, cx)
                            })),
                    ),
            )
            .child(
                div()
                    .flex()
                    .gap(px(16.))
                    .px(px(14.))
                    .py(px(12.))
                    .border_t_1()
                    .border_color(theme.border_variant)
                    .child(stat(
                        "费率",
                        format!("{symbol}{:.3}/h", c.price_hourly),
                        if aliyun {
                            format!("每月约 {symbol}{:.2}", c.price_monthly)
                        } else {
                            format!("每月最高 {symbol}{:.2}", c.price_monthly)
                        },
                    ))
                    .child(stat(
                        "本月",
                        format!("{symbol}{:.2}", c.this_month),
                        format!("若保留，截至 {month_end} 约 {symbol}{if_kept:.2}"),
                    ))
                    .child(stat(
                        "创建以来",
                        format!("{symbol}{:.2}", c.cost_so_far),
                        format!("创建于 {age}前"),
                    )),
            )
            .child(
                div()
                    .flex()
                    .items_center()
                    .gap(px(8.))
                    .px(px(14.))
                    .py(px(10.))
                    .border_t_1()
                    .border_color(theme.border_variant)
                    .child(icon(note.0, 13., note.1))
                    .child(
                        div()
                            .flex_1()
                            .min_w(px(0.))
                            .truncate()
                            .text_size(px(12.))
                            .text_color(if off { theme.warning } else { theme.text_muted })
                            .child(note.2),
                    ),
            )
    }

    fn machine_runner_row(
        &self,
        theme: &Theme,
        s: &Snapshot,
        r: &Runner,
        i: usize,
        busy: bool,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let id = r.id.clone();
        let job = r
            .job_id
            .and_then(|j| s.jobs.running.iter().find(|x| x.id == j));
        let local = r.local.as_ref();
        let service = local
            .and_then(|l| l.service_state.clone())
            .map(|st| format!("服务状态：{st}"))
            .unwrap_or_else(|| {
                if local.is_some() {
                    "无服务".into()
                } else {
                    "未安装".into()
                }
            });
        div()
            .id(SharedString::from(format!("mr-{}", r.id)))
            .group("runner-row")
            .flex()
            .items_center()
            .gap(px(12.))
            .px(px(14.))
            .py(px(9.))
            .cursor_pointer()
            .hover(|st| st.bg(theme.ghost_hover))
            .when(i > 0, |d| d.border_t_1().border_color(theme.border_variant))
            .child(kit::runner_glyph(theme, &r.state, 10.))
            .child(
                div()
                    .flex()
                    .flex_col()
                    .w(px(190.))
                    .flex_none()
                    .child(
                        div()
                            .truncate()
                            .font_family(mono_font())
                            .text_size(px(12.5))
                            .child(r.name.clone()),
                    )
                    .child(
                        div()
                            .text_size(px(11.5))
                            .text_color(theme.state(&r.state))
                            .child(state_label(r)),
                    ),
            )
            .child(
                div()
                    .flex()
                    .flex_col()
                    .flex_1()
                    .min_w(px(0.))
                    .child(
                        div()
                            .truncate()
                            .text_size(px(12.5))
                            .text_color(if job.is_some() {
                                theme.text
                            } else {
                                theme.text_placeholder
                            })
                            .child(job.map(|j| j.name.clone()).unwrap_or_else(|| {
                                if r.state == "working" {
                                    "正在执行任务".into()
                                } else {
                                    "—".into()
                                }
                            })),
                    )
                    .child(
                        div()
                            .truncate()
                            .text_size(px(11.5))
                            .text_color(theme.text_placeholder)
                            .child(format!(
                                "{}{}",
                                local
                                    .and_then(|l| l.version.clone())
                                    .map(|v| format!("v{v} · "))
                                    .unwrap_or_default(),
                                service
                            )),
                    ),
            )
            .child(self.runner_actions(theme, r, busy, "row", cx))
            .on_mouse_down(gpui::MouseButton::Right, {
                let rid = r.id.clone();
                super::menu::on_right_click(
                    move || super::menu::MenuTarget::Runner(rid.clone()),
                    cx,
                )
            })
            .on_click(cx.listener(move |this, _, window, cx| {
                this.navigate(Route::Runner(id.clone()), window, cx)
            }))
            .into_any_element()
    }

    /// Start / stop / restart / logs / remove buttons for a runner.
    fn runner_actions(
        &self,
        theme: &Theme,
        r: &Runner,
        busy: bool,
        prefix: &'static str,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let controllable = r.local.is_some() && r.machine_id.is_some();
        let running = r.local.as_ref().is_some_and(|l| l.listener);
        let mk =
            |action: RunnerAction, icon_name: &'static str, tip: &'static str, enabled: bool| {
                let id = r.id.clone();
                Button::icon_only(
                    SharedString::from(format!("{prefix}-{}-{}", action.label(), r.id)),
                    icon_name,
                )
                .tooltip(tip)
                .disabled(!enabled)
                .on_click(cx.listener(move |this, _, _, cx| this.runner_action(&id, action, cx)))
            };
        let runner = r.clone();
        div()
            .flex()
            .flex_none()
            .gap(px(2.))
            .child(mk(
                RunnerAction::Start,
                "play",
                "启动",
                controllable && !running && !busy,
            ))
            .child(mk(
                RunnerAction::Stop,
                "square",
                "停止",
                controllable && running && !busy,
            ))
            .child(mk(
                RunnerAction::Restart,
                "rotate-ccw",
                "重新启动",
                controllable && !busy,
            ))
            .child(mk(
                RunnerAction::Logs,
                "scroll-text",
                "查看日志",
                controllable,
            ))
            .child(
                Button::icon_only(
                    SharedString::from(format!("{prefix}-remove-{}", r.id)),
                    "trash-2",
                )
                .style(ButtonStyle::Danger)
                .tooltip("移除 Runner")
                .disabled(busy)
                .on_click(cx.listener(move |this, _, window, cx| {
                    this.confirm_remove_runner(&runner, window, cx)
                })),
            )
            .text_color(theme.text_muted)
    }

    pub(super) fn render_runner(&mut self, id: &str, cx: &mut Context<Self>) -> AnyElement {
        let theme = cx.theme();
        let s = self.snapshot.clone();
        let Some(r) = s.runners.iter().find(|r| r.id == id).cloned() else {
            return gone(&theme, "此 Runner 已不存在，可能已被移除或在机器上重命名。")
                .into_any_element();
        };
        let machine = r
            .machine_id
            .as_deref()
            .and_then(|mid| s.machines.iter().find(|m| m.id == mid))
            .cloned();
        let busy = machine.as_ref().is_some_and(|m| {
            s.operations.iter().any(|o| {
                o.status == "running" && o.machine_id.as_deref() == Some(&m.id) && o.kind != "logs"
            })
        });
        let job = r
            .job_id
            .and_then(|j| s.jobs.running.iter().find(|x| x.id == j))
            .cloned();
        let source = match r.source.as_str() {
            "github" => "来自 GitHub 实时数据",
            "probe" => "来自上次机器检查",
            _ => "暂无数据",
        };

        let header = div()
            .flex()
            .items_start()
            .justify_between()
            .gap(px(16.))
            .child(
                div()
                    .flex()
                    .flex_col()
                    .gap(px(6.))
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(10.))
                            .child(kit::runner_glyph(&theme, &r.state, 14.))
                            .child(
                                div()
                                    .font_family(mono_font())
                                    .text_size(px(20.))
                                    .font_weight(FontWeight::MEDIUM)
                                    .child(r.name.clone()),
                            )
                            .child(pill(state_label(&r), theme.state(&r.state))),
                    )
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(6.))
                            .text_size(px(12.))
                            .text_color(theme.text_muted)
                            .children(machine.as_ref().map(|m| {
                                let mid = m.id.clone();
                                div()
                                    .id("runner-machine-link")
                                    .flex()
                                    .items_center()
                                    .gap(px(5.))
                                    .cursor_pointer()
                                    .text_color(theme.text_accent)
                                    .child(icon(format::machine_icon(m), 12., theme.text_accent))
                                    .child(m.name.clone())
                                    .on_click(cx.listener(move |this, _, window, cx| {
                                        this.navigate(Route::Machine(mid.clone()), window, cx)
                                    }))
                            }))
                            .when(machine.is_none(), |d| d.child("不在 config.toml 中"))
                            .child("·")
                            .child(format!("状态{source}"))
                            .when(!r.declared && r.machine_id.is_some(), |d| {
                                d.child("·").child("自动发现")
                            }),
                    )
                    .child(
                        div()
                            .flex()
                            .flex_wrap()
                            .gap(px(4.))
                            .children(r.labels.iter().map(|l| chip(&theme, l.clone()))),
                    ),
            )
            .child(self.runner_actions(&theme, &r, busy, "page", cx));

        let mut body = page("runner-page", &self.page_scroll).child(header);

        if let Some(j) = &job {
            let url = j.url.clone();
            body = body.child(
                card(&theme)
                    .p(px(14.))
                    .flex_row()
                    .items_center()
                    .gap(px(12.))
                    .border_color(theme.accent.opacity(0.4))
                    .child(kit::spinner("runner-job-spin", 15., theme.accent))
                    .child(
                        div()
                            .flex()
                            .flex_col()
                            .flex_1()
                            .min_w(px(0.))
                            .child(div().text_size(px(13.)).child(j.name.clone()))
                            .child(div().text_size(px(12.)).text_color(theme.text_muted).child(
                                format!(
                                        "{} · {}{}",
                                        j.repo,
                                        j.workflow,
                                        j.actor
                                            .as_ref()
                                            .map(|a| format!(" · 由 {a} 触发"))
                                            .unwrap_or_default()
                                    ),
                            )),
                    )
                    .child(
                        div()
                            .font_family(mono_font())
                            .text_size(px(13.))
                            .text_color(theme.text_muted)
                            .child(format::elapsed(j.started_at.unwrap_or(j.created_at))),
                    )
                    .child(
                        Button::new("runner-job-open", "打开")
                            .icon("external-link")
                            .on_click(move |_, _, _cx| crate::ops::browser::open_prefer_companion(&url)),
                    ),
            );
        }

        let gh = match &r.github {
            Some(g) => card(&theme)
                .px(px(14.))
                .py(px(8.))
                .child(kv(
                    &theme,
                    "状态",
                    status_dot_text(
                        &theme,
                        &g.status,
                        if g.status == "online" {
                            theme.success
                        } else {
                            theme.text_placeholder
                        },
                    ),
                ))
                .child(kv(&theme, "忙碌", if g.busy { "是" } else { "否" }))
                .child(kv(&theme, "注册到", kit::mono(g.scope.clone())))
                .child(kv(&theme, "Runner ID", kit::mono(g.id.to_string())))
                .child(kv(&theme, "OS", g.os.clone())),
            None => card(&theme).p(px(14.)).child(
                div()
                    .text_size(px(12.5))
                    .text_color(theme.text_placeholder)
                    .child(if s.github.configured {
                        "GitHub 未在你关注的组织和仓库中列出此 Runner。"
                    } else {
                        "在设置中添加 GitHub 组织，即可查看此 Runner 的实时状态。"
                    }),
            ),
        };
        let local = match &r.local {
            Some(l) => card(&theme)
                .px(px(14.))
                .py(px(8.))
                .child(kv(&theme, "文件夹", kit::mono(l.dir.clone())))
                .child(kv(
                    &theme,
                    "版本",
                    kit::mono(l.version.clone().unwrap_or_else(|| "—".into())),
                ))
                .child(kv(
                    &theme,
                    "服务",
                    kit::mono(match (&l.service, &l.service_state) {
                        (Some(sv), Some(st)) => format!("{sv} ({st})"),
                        (Some(sv), None) => sv.clone(),
                        _ => "未安装为服务".into(),
                    }),
                ))
                .child(kv(
                    &theme,
                    "监听器",
                    kit::mono(
                        l.listener_pid
                            .map(|p| format!("运行中 · PID {p}"))
                            .unwrap_or_else(|| "已停止".into()),
                    ),
                ))
                .child(kv(
                    &theme,
                    "工作进程",
                    kit::mono(
                        l.worker_pid
                            .map(|p| format!("正在执行任务 · PID {p}"))
                            .unwrap_or_else(|| "空闲".into()),
                    ),
                ))
                .children(l.url.clone().map(|u| kv(&theme, "配置 URL", kit::mono(u)))),
            None => card(&theme).p(px(14.)).child(
                div()
                    .text_size(px(12.5))
                    .text_color(theme.text_placeholder)
                    .child(if machine.is_some() {
                        "上次检查时未在机器上找到。"
                    } else {
                        "config.toml 中没有机器运行此 Runner。"
                    }),
            ),
        };
        let wide = self.content_width >= 900.;
        body = body.child(
            div()
                .flex()
                .when(!wide, |d| d.flex_col())
                .gap(px(if wide { 16. } else { 26. }))
                .child(
                    div()
                        .flex()
                        .flex_col()
                        .flex_1()
                        .min_w(px(0.))
                        .gap(px(10.))
                        .child(section_title(&theme, "GitHub", None))
                        .child(gh),
                )
                .child(
                    div()
                        .flex()
                        .flex_col()
                        .flex_1()
                        .min_w(px(0.))
                        .gap(px(10.))
                        .child(section_title(&theme, "机器上的信息", None))
                        .child(local),
                ),
        );

        let diags: Vec<Diagnostic> = machine
            .iter()
            .flat_map(|m| m.diagnostics.iter())
            .filter(|d| d.runner_id.as_deref() == Some(id))
            .cloned()
            .collect();
        body = body.child(diagnostics_section(
            &theme,
            &diags,
            &s,
            r.machine_id.as_deref().unwrap_or_default(),
            cx,
        ));
        let rid = r.id.clone();
        body = body.child(self.operations_section(
            &theme,
            &s,
            move |o| o.runner_id.as_deref() == Some(&rid),
            cx,
        ));
        body.into_any_element()
    }

    fn operations_section(
        &self,
        theme: &Theme,
        s: &Snapshot,
        filter: impl Fn(&Operation) -> bool,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let ops: Vec<&Operation> = s.operations.iter().filter(|o| filter(o)).take(6).collect();
        if ops.is_empty() {
            return div().into_any_element();
        }
        let rows: Vec<AnyElement> = ops
            .iter()
            .enumerate()
            .map(|(i, o)| {
                let id = o.id;
                div()
                    .id(SharedString::from(format!("op-row-{}", o.id)))
                    .flex()
                    .items_center()
                    .gap(px(10.))
                    .px(px(14.))
                    .py(px(8.))
                    .cursor_pointer()
                    .hover(|st| st.bg(theme.ghost_hover))
                    .when(i > 0, |d| d.border_t_1().border_color(theme.border_variant))
                    .child(op_status_icon(theme, o))
                    .child(
                        div()
                            .flex_1()
                            .truncate()
                            .text_size(px(12.5))
                            .child(o.title.clone()),
                    )
                    .child(
                        div()
                            .text_size(px(11.5))
                            .text_color(theme.text_placeholder)
                            .child(format::ago(Some(o.started_at))),
                    )
                    .on_click(cx.listener(move |this, _, _, cx| this.show_operation(id, cx)))
                    .into_any_element()
            })
            .collect();
        div()
            .flex()
            .flex_col()
            .gap(px(10.))
            .child(section_title(theme, "最近操作", None))
            .child(card(theme).children(rows))
            .into_any_element()
    }
}

pub(super) fn op_status_icon(theme: &Theme, o: &Operation) -> AnyElement {
    match o.status.as_str() {
        "running" => kit::spinner(
            SharedString::from(format!("op-spin-{}", o.id)),
            13.,
            theme.accent,
        )
        .into_any_element(),
        "succeeded" => icon("circle-check", 13., theme.success).into_any_element(),
        _ => icon("circle-x", 13., theme.error).into_any_element(),
    }
}

fn diagnostics_section(
    theme: &Theme,
    diags: &[Diagnostic],
    s: &Snapshot,
    machine: &str,
    cx: &mut Context<Root>,
) -> AnyElement {
    // What changes the machine waits for what's already changing it; opening a page doesn't.
    let busy = s.operations.iter().any(|o| {
        o.status == "running" && o.machine_id.as_deref() == Some(machine) && o.kind != "logs"
    });
    let rows: Vec<AnyElement> = diags
        .iter()
        .enumerate()
        .map(|(i, d)| {
            let color = theme.level(&d.level);
            let icon_name = match d.level.as_str() {
                "error" => "circle-x",
                "warning" => "triangle-alert",
                "unknown" => "circle",
                _ => "info",
            };
            div()
                .flex()
                .items_start()
                .gap(px(10.))
                .px(px(14.))
                .py(px(9.))
                .when(i > 0, |d| d.border_t_1().border_color(theme.border_variant))
                .child(div().pt(px(1.)).child(icon(icon_name, 14., color)))
                .child(
                    div()
                        .flex()
                        .flex_col()
                        .flex_1()
                        .min_w(px(0.))
                        .gap(px(4.))
                        .child(div().text_size(px(12.5)).child(d.message.clone()))
                        // The hint says how to do it by hand: a button does it.
                        .children(
                            d.hint
                                .clone()
                                .filter(|_| d.actions.is_empty())
                                .map(|h| copyable(theme, i, h)),
                        ),
                )
                .children((!d.actions.is_empty()).then(|| {
                    div()
                        .flex()
                        .flex_none()
                        .items_center()
                        .gap(px(6.))
                        .children(d.actions.iter().enumerate().map(|(n, a)| {
                            let (kind, machine, runner) =
                                (a.kind.clone(), machine.to_string(), d.runner_id.clone());
                            let changes = !matches!(
                                kind.as_str(),
                                "runner_logs"
                                    | "open_services"
                                    | "open_processes"
                                    | "open_files"
                                    | "open_settings"
                            );
                            Button::new(
                                SharedString::from(format!("diag-{i}-{n}")),
                                a.label.clone(),
                            )
                            .style(ButtonStyle::Outlined)
                            .disabled(changes && busy)
                            .on_click(cx.listener(
                                move |this, _, window, cx| {
                                    this.run_diagnostic_action(
                                        &kind,
                                        &machine,
                                        runner.as_deref(),
                                        window,
                                        cx,
                                    )
                                },
                            ))
                        }))
                }))
                .into_any_element()
        })
        .collect();
    div()
        .flex()
        .flex_col()
        .gap(px(10.))
        .child(section_title(theme, "诊断", Some(diags.len())))
        .child(
            card(theme)
                .when(rows.is_empty(), |d| {
                    d.child(kit::empty_state(theme, "circle-check", "没有警告。"))
                })
                .children(rows),
        )
        .into_any_element()
}

/// A hint line; commands get a copy button.
fn copyable(theme: &Theme, i: usize, text: String) -> impl IntoElement {
    let looks_like_command = [
        "gh ",
        "ssh ",
        "ssh-",
        "sudo ",
        "cd ",
        "docker ",
        "Start-Service",
        "systemctl",
        "launchctl",
    ]
    .iter()
    .any(|p| text.starts_with(p));
    let copy = text.clone();
    div()
        .flex()
        .items_center()
        .gap(px(6.))
        .child(
            div()
                .text_size(px(12.))
                .text_color(theme.text_muted)
                .when(looks_like_command, |d| {
                    d.font_family(mono_font())
                        .px(px(6.))
                        .py(px(2.))
                        .rounded(crate::ui::kit::corner(4.))
                        .bg(theme.element)
                })
                .child(text),
        )
        .when(looks_like_command, |d| {
            d.child(
                Button::icon_only(("copy-hint", i), "copy")
                    .tooltip("复制")
                    .on_click(move |_, _, cx| {
                        cx.write_to_clipboard(gpui::ClipboardItem::new_string(copy.clone()));
                        crate::ui::toast::toast(cx, "已复制");
                    }),
            )
        })
}

fn metric_card(
    theme: &Theme,
    title: &'static str,
    value: Option<String>,
    sub: Option<String>,
    fraction: Option<f32>,
    color: gpui::Hsla,
) -> impl IntoElement {
    card(theme)
        .flex_1()
        .min_w(px(0.))
        .px(px(14.))
        .py(px(12.))
        .gap(px(6.))
        .child(
            div()
                .text_size(px(12.))
                .text_color(theme.text_muted)
                .child(title),
        )
        .child(
            div()
                .font_family(mono_font())
                .text_size(px(20.))
                .child(value.unwrap_or_else(|| "—".into())),
        )
        .children(fraction.map(|f| meter(theme, f, color)))
        .children(sub.map(|s| {
            div()
                .truncate()
                .text_size(px(11.5))
                .text_color(theme.text_placeholder)
                .child(s)
        }))
}

impl Root {
    /// Why the machine can't be reached, calmly: what probably happened, when
    /// it was last reached, a way to check again, and what ssh said (folded).
    /// A machine disconnected on purpose: what that means, and Connect.
    fn disconnected_card(&self, theme: &Theme, m: &Machine, cx: &mut Context<Self>) -> AnyElement {
        let mid = m.id.clone();
        let seen = m
            .probe
            .as_ref()
            .map(|p| format!("上次更新：{}。", format::ago(Some(p.checked_at))))
            .unwrap_or_default();
        card(theme)
            .p(px(16.))
            .flex_row()
            .items_center()
            .gap(px(14.))
            .child(div().size(px(34.)).flex_none().rounded_full().flex().items_center().justify_center().bg(theme.text_muted.opacity(0.12)).child(icon("unplug", 16., theme.text_muted)))
            .child(
                div()
                    .flex()
                    .flex_col()
                    .flex_1()
                    .min_w(px(0.))
                    .gap(px(4.))
                    .child(div().text_size(px(14.)).font_weight(FontWeight::SEMIBOLD).child(format!("已断开与 {} 的连接", m.name)))
                    .child(div().text_size(px(12.5)).text_color(theme.text_muted).child(format!("KStudio 不会连接、检查此机器或读取其会话；机器上的会话仍会继续运行。{seen}"))),
            )
            .child(Button::new("m-connect-card", "连接").icon("plug").on_click(cx.listener(move |this, _, _, cx| this.set_machine_connected(&mid, true, cx))))
            .into_any_element()
    }

    fn unreachable_card(
        &self,
        theme: &Theme,
        m: &Machine,
        u: &Unreachable,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let just_offline = u.kind == "offline";
        let (glyph, color) = match u.kind.as_str() {
            "offline" => ("power", theme.text_muted),
            "refused" => ("unplug", theme.warning),
            "tailscale-off" => ("network", theme.warning),
            "auth" | "key-locked" | "host-key" => ("lock", theme.error),
            _ => ("circle-alert", theme.error),
        };
        let open = self.offline_details.contains(&m.id);
        // "Last reached 12m ago · checked just now"
        let when = [
            u.last_seen_at
                .map(|t| format!("最后连接：{}", format::ago(Some(t)))),
            m.probe
                .as_ref()
                .map(|p| format!("检查于 {}", format::ago(Some(p.checked_at)))),
        ];
        let when: Vec<String> = when.into_iter().flatten().collect();
        let when = when.join(" · ");
        let mid = m.id.clone();
        card(theme)
            .p(px(16.))
            .flex_row()
            .items_start()
            .gap(px(14.))
            .when(!just_offline, |d| d.border_color(color.opacity(0.45)))
            .child(
                div()
                    .size(px(34.))
                    .flex_none()
                    .rounded_full()
                    .flex()
                    .items_center()
                    .justify_center()
                    .bg(color.opacity(0.12))
                    .child(icon(glyph, 16., color)),
            )
            .child(
                div()
                    .flex()
                    .flex_col()
                    .flex_1()
                    .min_w(px(0.))
                    .gap(px(6.))
                    .child(
                        div()
                            .text_size(px(14.))
                            .font_weight(FontWeight::SEMIBOLD)
                            .child(u.title.clone()),
                    )
                    .child(
                        div()
                            .text_size(px(12.5))
                            .text_color(theme.text_muted)
                            .child(u.detail.clone()),
                    )
                    .children(u.hint.clone().map(|h| copyable(theme, 1000, h)))
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(8.))
                            .pt(px(2.))
                            .text_size(px(11.5))
                            .text_color(theme.text_placeholder)
                            .child(when)
                            .child("·")
                            .child(
                                div()
                                    .id("m-offline-details")
                                    .flex()
                                    .items_center()
                                    .gap(px(3.))
                                    .cursor_pointer()
                                    .hover(|st| st.text_color(theme.text_muted))
                                    .child(icon(
                                        if open {
                                            "chevron-down"
                                        } else {
                                            "chevron-right"
                                        },
                                        11.,
                                        theme.text_placeholder,
                                    ))
                                    .child("SSH 返回信息")
                                    .on_click(cx.listener({
                                        let mid = mid.clone();
                                        move |this, _, _, cx| {
                                            if !this.offline_details.remove(&mid) {
                                                this.offline_details.insert(mid.clone());
                                            }
                                            cx.notify();
                                        }
                                    })),
                            ),
                    )
                    .when(open, |d| {
                        d.child(
                            div()
                                .p(px(8.))
                                .rounded(crate::ui::kit::corner(6.))
                                .bg(theme.element)
                                .font_family(mono_font())
                                .text_size(px(11.5))
                                .text_color(theme.text_muted)
                                .child(u.error.clone()),
                        )
                    }),
            )
            // Not for an account the machine turns away (no hint): a key can't fix that.
            .when(u.kind == "auth" && u.hint.is_some(), |d| {
                let mid = m.id.clone();
                d.child(
                    Button::new("m-offline-access", "设置访问权限")
                        .style(ButtonStyle::Primary)
                        .on_click(cx.listener(move |this, _, window, cx| {
                            this.setup_ssh_access(&mid, window, cx)
                        })),
                )
            })
            .when(
                u.kind == "tailscale-off" && super::can_open_tailscale(),
                |d| {
                    d.child(
                        Button::new("m-offline-tailscale", "打开 Tailscale")
                            .style(ButtonStyle::Primary)
                            .on_click(|_, _, _| super::open_tailscale()),
                    )
                },
            )
            // Asleep (or off): wake it over its network.
            .when(u.kind == "offline" && self.engine.can_wake(&m.id), |d| {
                let mid = m.id.clone();
                d.child(
                    Button::new("m-offline-wake", "唤醒")
                        .icon("power")
                        .style(ButtonStyle::Primary)
                        .tooltip("发送 Wake on LAN 唤醒信号")
                        .on_click(cx.listener(move |this, _, _, cx| this.wake_machine(&mid, cx))),
                )
            })
            .child(
                Button::new("m-offline-check", "重试")
                    .icon("refresh-cw")
                    .loading(m.checking)
                    .on_click(cx.listener(move |this, _, _, _| {
                        this.engine.trigger_check(Some(mid.clone()))
                    })),
            )
            .into_any_element()
    }
}

fn gone(theme: &Theme, text: &'static str) -> impl IntoElement {
    div()
        .size_full()
        .flex()
        .items_center()
        .justify_center()
        .text_color(theme.text_placeholder)
        .child(text)
}

fn status_dot_text(_theme: &Theme, text: &str, color: gpui::Hsla) -> impl IntoElement {
    div()
        .flex()
        .items_center()
        .gap(px(6.))
        .child(kit::dot(color, 7.))
        .child(text.to_string())
}

fn status_label(m: &Machine) -> &'static str {
    match m.status.as_str() {
        "online" => "在线",
        "offline" => format::unreachable_word(m),
        "manual" => "未配置主机",
        _ => "未检查",
    }
}

fn state_label(r: &Runner) -> &'static str {
    match r.state.as_str() {
        "working" => "工作中",
        "空闲" => "空闲",
        "offline" => "离线",
        _ => "未知",
    }
}
