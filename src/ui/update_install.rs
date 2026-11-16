//! The app owns one download/install session across About and Settings.
use super::{Updates, get};
use crate::fleet::Engine;
use crate::ui::{
    kit::{Button, ButtonStyle},
    root::Root,
    theme::Theme,
};
use crate::update::{download, install, macos};
use gpui::{AnyElement, App, Window, div, prelude::*, px};
use std::sync::Arc;

#[derive(Clone, Default)]
pub struct Installation {
    pub eligibility: Option<macos::Eligibility>,
    pub message: String,
    pub error: Option<String>,
    pub progress: Option<download::Progress>,
    pub ready: Option<install::Ready>,
    cancel: Option<Arc<download::Cancellation>>,
    pub preparing: bool,
    pub confirming: bool,
    pub boot: Option<install::Boot>,
    frames: u32,
    frame_pending: bool,
    acknowledged: bool,
    health_sent: bool,
}
fn base(engine: &Engine) -> std::path::PathBuf {
    crate::update::profile_cache(&engine.paths().dir)
        .parent()
        .unwrap_or(&engine.paths().dir)
        .join("updater")
}
pub fn start(engine: Arc<Engine>, cx: &mut App) {
    match install::startup() {
        Ok(boot) => {
            let i = &mut cx.default_global::<Updates>().install;
            if let Some(b) = &boot {
                i.message = b
                    .transaction
                    .journal()
                    .map(|j| j.message)
                    .unwrap_or_else(|e| e);
            }
            i.boot = boot;
        }
        Err(e) => {
            cx.default_global::<Updates>().install.error =
                Some(format!("更新恢复记录无法读取，已保留应用与备份：{e}"))
        }
    }
    let work = engine.clone();
    cx.spawn(async move |cx| {
        let task = work.runtime().spawn({
            let work = work.clone();
            async move {
                let cleanup = install::cleanup_downloads(&base(&work)).await;
                (macos::discover().await, cleanup)
            }
        });
        let Ok((eligibility, cleanup)) = task.await else {
            return;
        };
        let _ = cx.update(|cx| {
            let i = &mut cx.default_global::<Updates>().install;
            i.eligibility = Some(eligibility);
            if let Err(e) = cleanup {
                i.error = Some(format!("旧下载清理未完成：{e}"));
            }
            cx.refresh_windows();
        });
    })
    .detach();
    let boot = get(cx).install.boot;
    if let Some(boot) = boot {
        let resume_idle = boot.role.is_some();
        cx.spawn(async move |cx| {
            let mut cleaned = false;
            for _ in 0..800 {
                let tx = boot.transaction.clone();
                let result = engine.runtime().spawn(async move { tx.journal() }).await;
                let Ok(Ok(journal)) = result else {
                    break;
                };
                let terminal = journal.phase.terminal();
                let _ = cx.update(|cx| {
                    let i = &mut cx.default_global::<Updates>().install;
                    if let Some(b) = &mut i.boot {
                        b.phase = journal.phase;
                    }
                    i.message = journal.message.clone();
                    if journal.phase == install::Phase::Healthy
                        && boot.role.is_some()
                        && !i.acknowledged
                    {
                        i.error =
                            Some("收到完成记录，但本界面尚未确认健康，请保留恢复记录检查".into());
                    }
                    cx.refresh_windows();
                });
                if terminal {
                    let tx = boot.transaction.clone();
                    let result = engine
                        .runtime()
                        .spawn(async move { tx.cleanup_terminal().await })
                        .await;
                    if matches!(result, Ok(Ok(()))) {
                        cleaned = true;
                        if resume_idle {
                            let _ = cx.update(|cx| {
                                crate::ui::with_root(cx, |root, _, cx| {
                                    root.runtime.streams_suspended = false;
                                    cx.notify();
                                })
                            });
                            engine.start_cloud_idle_watch();
                        }
                        break;
                    }
                }
                engine
                    .runtime()
                    .spawn(async {
                        tokio::time::sleep(std::time::Duration::from_millis(250)).await
                    })
                    .await
                    .ok();
            }
            let _ = cx.update(|cx| {
                if !cleaned {
                    cx.default_global::<Updates>().install.error = Some(
                        "更新恢复或清理尚未完成，已保留备份；请查看原安装位置的更新记录".into(),
                    );
                }
                cx.refresh_windows();
            });
        })
        .detach();
    }
}

pub fn rendered(engine: Arc<Engine>, loaded: bool, window: &mut Window, cx: &mut App) {
    let i = get(cx).install;
    if !loaded
        || i.frame_pending
        || i.health_sent
        || !i
            .boot
            .as_ref()
            .is_some_and(|b| b.role.is_some() && !b.phase.terminal())
    {
        return;
    }
    cx.default_global::<Updates>().install.frame_pending = true;
    window.on_next_frame(move |window, cx| {
        let i = &mut cx.default_global::<Updates>().install;
        i.frames += 1;
        i.frame_pending = false;
        if i.frames < 2 {
            window.request_animation_frame();
            return;
        }
        // Run once more through the UI event loop after two completed frames.
        cx.defer(move |cx| {
            let i = &mut cx.default_global::<Updates>().install;
            let Some(boot) = i.boot.clone() else {
                return;
            };
            let Some(role) = boot.role else {
                return;
            };
            match boot
                .transaction
                .acknowledge_ui(engine.paths(), loaded, i.frames, role)
            {
                Ok(()) => {
                    i.acknowledged = true;
                    i.health_sent = true;
                }
                Err(e) => {
                    i.error = Some(e);
                    i.health_sent = true;
                }
            }
            cx.refresh_windows();
        });
    });
}
pub fn direct(cx: &App) -> bool {
    matches!(
        get(cx).install.eligibility,
        Some(macos::Eligibility::Direct(_))
    )
}
pub fn download(engine: Arc<Engine>, cx: &mut App) {
    let u = get(cx);
    if u.install.cancel.is_some() || u.install.preparing || super::blocking(cx).is_some() {
        return;
    }
    let Some(macos::Eligibility::Direct(target)) = u.install.eligibility else {
        return;
    };
    let Some(update) = u.latest else {
        return;
    };
    if !u.report.as_ref().is_some_and(|r| !r.stale && r.complete)
        || update.asset.is_none()
        || update.checksum.is_none()
    {
        return;
    }
    let cancel = Arc::new(download::Cancellation::default());
    let progress = download::Progress {
        received: 0,
        total: update.asset.as_ref().map(|a| a.size).filter(|n| *n > 0),
        message: "正在连接下载源".into(),
    };
    let (tx, mut rx) = tokio::sync::watch::channel(progress.clone());
    let i = &mut cx.default_global::<Updates>().install;
    i.ready = None;
    i.error = None;
    i.confirming = false;
    i.message = progress.message.clone();
    i.progress = Some(progress);
    i.cancel = Some(cancel.clone());
    cx.refresh_windows();
    cx.spawn(async move |cx|{
        let work=engine.clone();let download_cancel=cancel.clone();
        let task=engine.runtime().spawn(async move{
            let downloaded=download::fetch(&update,&base(&work),download_cancel.clone(),tx.clone()).await?;
            tx.send_replace(download::Progress{received:downloaded.bytes,total:Some(downloaded.bytes),message:"正在校验签名、公证、版本与架构".into()});
            install::verify(downloaded,target,download_cancel).await
        });
        tokio::pin!(task);
        let result=loop{
            tokio::select!{
                result=&mut task=>break result.unwrap_or_else(|e|Err(e.to_string())),
                changed=rx.changed()=>{
                    if changed.is_err(){continue;}
                    let progress=rx.borrow_and_update().clone();
                    if cx.update(|cx|{let i=&mut cx.default_global::<Updates>().install;i.message=progress.message.clone();i.progress=Some(progress);cx.refresh_windows();}).is_err(){cancel.cancel();return;}
                }
            }
        };
        let _=cx.update(|cx|{
            let i=&mut cx.default_global::<Updates>().install;i.cancel=None;i.progress=None;
            match result {
                Ok(ready)=>{i.message=format!("KStudio {} 已通过完整性、签名和系统信任校验，可安装并重启",ready.version());i.ready=Some(ready);}
                Err(e) if cancel.cancelled()=>{i.message="下载已取消，当前应用未修改".into();i.error=(!e.contains("取消")).then_some(e);}
                Err(e)=>{i.message="更新未安装，当前应用保留".into();i.error=Some(e);}
            }
            cx.refresh_windows();
        });
    }).detach();
}

impl Root {
    fn update_guard(&self) -> Result<(), String> {
        if !self.runtime.preferences_loaded() {
            return Err("界面偏好尚未正确载入，请先修复后再安装".into());
        }
        if self.runtime.busy
            || self
                .engine
                .current()
                .operations
                .iter()
                .any(|op| op.status == "running")
        {
            return Err("仍有任务正在执行，请等待完成后安装".into());
        }
        if self.modal.is_some() || self.runtime.dialog != crate::ui::runtime::RuntimeDialog::None {
            return Err("请先处理当前弹窗；已输入的内容会保留".into());
        }
        Ok(())
    }
    fn install_update(&mut self, confirmed: bool, cx: &mut gpui::Context<Self>) {
        if let Err(e) = self.update_guard() {
            cx.default_global::<Updates>().install.error = Some(e);
            cx.refresh_windows();
            return;
        }
        let i = get(cx).install;
        if i.preparing || i.cancel.is_some() {
            return;
        }
        let Some(ready) = i.ready else {
            return;
        };
        if !confirmed {
            cx.default_global::<Updates>().install.confirming = true;
            cx.refresh_windows();
            return;
        }
        if !i.confirming {
            return;
        }
        let state = &mut cx.default_global::<Updates>().install;
        state.preparing = true;
        state.confirming = false;
        state.error = None;
        state.message = "正在同卷准备应用与恢复helper；准备期间不能提交新任务".into();
        cx.refresh_windows();
        let engine = self.engine.clone();
        let paths = engine.paths().clone();
        let demo = engine.is_demo();
        let task = engine
            .runtime()
            .spawn(async move { install::prepare(&ready, &paths, demo).await });
        cx.spawn(async move |this, cx| {
            let result = task.await.unwrap_or_else(|e| Err(e.to_string()));
            let tx = match result {
                Ok(tx) => tx,
                Err(e) => {
                    let _ = cx.update(|cx| {
                        let i = &mut cx.default_global::<Updates>().install;
                        i.preparing = false;
                        i.error = Some(e);
                        i.message = "未退出当前应用，仍可继续使用".into();
                        cx.refresh_windows();
                    });
                    return;
                }
            };
            let prepared = this.update(cx, |this, cx| {
                this.update_guard()?;
                this.runtime.streams_suspended = true;
                this.runtime.events_generation = this.runtime.events_generation.wrapping_add(1);
                this.runtime.log_generation = this.runtime.log_generation.wrapping_add(1);
                cx.notify();
                Ok::<_, String>(this.runtime.stop_streams())
            });
            let result = match prepared {
                Ok(Ok(children)) => engine
                    .runtime()
                    .spawn(async move {
                        for mut child in children {
                            let _ = child.wait().await;
                        }
                    })
                    .await
                    .map_err(|e| e.to_string()),
                Ok(Err(e)) => Err(e),
                Err(e) => Err(e.to_string()),
            };
            if let Err(e) = result {
                let _ = engine
                    .runtime()
                    .spawn({
                        let tx = tx.clone();
                        let e = e.clone();
                        async move { tx.abort(&e).await }
                    })
                    .await;
                let _ = this.update(cx, |this, cx| {
                    this.runtime.streams_suspended = false;
                    let i = &mut cx.default_global::<Updates>().install;
                    i.preparing = false;
                    i.error = Some(e);
                    cx.refresh_windows();
                });
                return;
            }
            let _ = this.update(cx, |this, cx| {
                let result = this.update_guard().and_then(|_| tx.exit_ready());
                match result {
                    Ok(()) => crate::ui::quit(cx),
                    Err(e) => {
                        this.runtime.streams_suspended = false;
                        let i = &mut cx.default_global::<Updates>().install;
                        i.preparing = false;
                        i.error = Some(e);
                        cx.refresh_windows();
                    }
                }
            });
        })
        .detach();
    }
}
pub fn card(theme: &Theme, engine: Arc<Engine>, cx: &App) -> AnyElement {
    let u = get(cx);
    let i = u.install;
    let available = u
        .latest
        .as_ref()
        .is_some_and(|u| u.asset.is_some() && u.checksum.is_some());
    let current = u.report.as_ref().is_some_and(|r| !r.stale && r.complete);
    let reason = i
        .eligibility
        .as_ref()
        .map(macos::Eligibility::reason)
        .unwrap_or_else(|| "正在核对安装位置与签名…".into());
    let busy = i.cancel.is_some();
    let cancel = i.cancel.clone();
    let fetch_engine = engine.clone();
    let buttons = div()
        .flex()
        .flex_wrap()
        .items_center()
        .gap(px(8.))
        .child(
            Button::new("native-update-check", "检查更新…")
                .loading(u.checking)
                .disabled(i.preparing || busy)
                .on_click(move |_, _, cx| super::check_now(engine.clone(), cx)),
        )
        .when(available && i.ready.is_none(), |d| {
            d.child(
                Button::new(
                    "native-update-download",
                    if i.error.is_some() {
                        "重新下载"
                    } else {
                        "下载更新"
                    },
                )
                .style(ButtonStyle::Primary)
                .icon("arrow-down")
                .disabled(busy || i.preparing || !current || !direct(cx))
                .tooltip(if !current {
                    "请先在线核实更新信息".into()
                } else {
                    reason.clone()
                })
                .on_click(move |_, _, cx| download(fetch_engine.clone(), cx)),
            )
        })
        .when(busy, |d| {
            d.child(
                Button::new("native-update-cancel", "取消下载")
                    .disabled(cancel.as_ref().is_some_and(|c| c.cancelled()))
                    .on_click(move |_, _, cx| {
                        if let Some(c) = &cancel {
                            c.cancel();
                        }
                        cx.default_global::<Updates>().install.message =
                            "正在停止下载/校验并安全卸载镜像…".into();
                        cx.refresh_windows();
                    }),
            )
        })
        .when(i.ready.is_some() && !i.confirming, |d| {
            d.child(
                Button::new("native-update-install", "安装并重启…")
                    .style(ButtonStyle::Primary)
                    .icon("refresh-cw")
                    .disabled(i.preparing)
                    .on_click(|_, _, cx| {
                        crate::ui::with_root(cx, |root, _, cx| root.install_update(false, cx))
                    }),
            )
        });
    let progress = i.progress.map(|p| match p.total {
        Some(total) if total > 0 => format!(
            "已接收 {:.1} / {:.1} MB（{:.0}%）",
            p.received as f64 / 1048576.,
            total as f64 / 1048576.,
            (p.received as f64 / total as f64 * 100.).min(100.)
        ),
        _ => format!("已接收 {:.1} MB · 总大小未知", p.received as f64 / 1048576.),
    });
    div().flex().flex_col().min_w(px(0.)).gap(px(10.)).text_size(px(12.)).text_color(theme.text_muted)
        .child(reason).when(!i.message.is_empty(),|d|d.child(i.message)).children(progress)
        .children(i.error.map(|e|div().text_color(theme.error).child(e)))
        .child(buttons)
        .when(i.confirming,|d|d.child(div().flex().flex_col().gap(px(10.)).p(px(12.)).bg(theme.element).rounded(crate::ui::kit::corner(6.))
            .child(format!("确认安装 {} 并正常退出、重新打开 KStudio？",i.ready.as_ref().map(|r|r.version()).unwrap_or("")))
            .child("现有界面偏好会保留。未提交的表单、命令草稿和批量勾选不会跨重启保存，也不会执行；需要保留的内容请先复制。")
            .child(div().flex().flex_wrap().gap(px(8.))
                .child(Button::new("native-update-confirm-cancel","稍后安装").on_click(|_,_,cx|{cx.default_global::<Updates>().install.confirming=false;cx.refresh_windows();}))
                .child(Button::new("native-update-confirm","确认安装并重启").style(ButtonStyle::Primary).on_click(|_,_,cx|crate::ui::with_root(cx,|root,_,cx|root.install_update(true,cx)))))))
        .into_any_element()
}
