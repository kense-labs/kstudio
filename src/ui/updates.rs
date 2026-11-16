//! One UI owner for scheduled/manual checks and the installation session.
use crate::fleet::Engine;
use crate::update::{CheckReport, Update};
use gpui::{App, AsyncApp, Global};
use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
#[cfg(target_os = "macos")]
#[path = "update_install.rs"]
pub(super) mod installation;

const FIRST: Duration = Duration::from_secs(8);
const EVERY: Duration = Duration::from_secs(12 * 60 * 60);
const BACKOFF: [Duration; 4] = [
    Duration::from_secs(300),
    Duration::from_secs(900),
    Duration::from_secs(3600),
    Duration::from_secs(21600),
];
const MANUAL_THROTTLE: Duration = Duration::from_secs(60);

#[derive(Default, Clone)]
struct CheckGate {
    generation: u64,
    active: Option<u64>,
    last_attempt: Option<Instant>,
}
impl CheckGate {
    fn begin(&mut self, force: bool, now: Instant) -> Result<u64, String> {
        if self.active.is_some() {
            return Err("正在检查更新，请稍候".into());
        }
        if force {
            if let Some(last) = self.last_attempt {
                let elapsed = now.saturating_duration_since(last);
                if elapsed < MANUAL_THROTTLE {
                    let seconds = (MANUAL_THROTTLE - elapsed).as_secs_f64().ceil() as i64;
                    let at = chrono::Local::now() + chrono::Duration::seconds(seconds);
                    return Err(format!(
                        "检查过于频繁，请在 {} 后重试（约 {seconds} 秒）",
                        at.format("%H:%M:%S")
                    ));
                }
            }
        }
        self.generation = self.generation.wrapping_add(1);
        self.active = Some(self.generation);
        self.last_attempt = Some(now);
        Ok(self.generation)
    }
    fn finish(&mut self, generation: u64) -> bool {
        if self.active != Some(generation) {
            return false;
        }
        self.active = None;
        true
    }
}

#[derive(Clone)]
pub struct Updates {
    pub latest: Option<Update>,
    pub checking: bool,
    pub report: Option<CheckReport>,
    pub error: Option<String>,
    pub feedback: Option<String>,
    gate: CheckGate,
    failures: u32,
    due: Instant,
    wake: Arc<tokio::sync::Notify>,
    #[cfg(target_os = "macos")]
    pub install: installation::Installation,
}
impl Default for Updates {
    fn default() -> Self {
        Self {
            latest: None,
            checking: false,
            report: None,
            error: None,
            feedback: None,
            gate: CheckGate::default(),
            failures: 0,
            due: Instant::now() + FIRST,
            wake: Arc::new(tokio::sync::Notify::new()),
            #[cfg(target_os = "macos")]
            install: installation::Installation::default(),
        }
    }
}
impl Global for Updates {}

/// Demo never checks automatically; an explicit user check still works.
pub fn start(engine: Arc<Engine>, cx: &mut App) {
    cx.set_global(Updates::default());
    #[cfg(target_os = "macos")]
    installation::start(engine.clone(), cx);
    if engine.is_demo() {
        return;
    }
    cx.spawn(async move |cx| {
        loop {
            let Ok((wake, wait)) = cx.update(|cx| {
                let u = get(cx);
                let wait = if !engine.settings().check_updates {
                    EVERY
                } else if u.checking {
                    Duration::from_secs(60)
                } else {
                    u.due.saturating_duration_since(Instant::now())
                };
                (u.wake, wait)
            }) else {
                return;
            };
            if engine
                .runtime()
                .spawn(async move {
                    tokio::select! { _ = wake.notified() => {}, _ = tokio::time::sleep(wait) => {} }
                })
                .await
                .is_err()
            {
                return;
            }
            if cx
                .update(|cx| {
                    let u = get(cx);
                    if engine.settings().check_updates && !u.checking && u.due <= Instant::now() {
                        request(engine.clone(), cx, false);
                    }
                })
                .is_err()
            {
                return;
            }
        }
    })
    .detach();
}

pub fn settings_changed(enabled: bool, cx: &mut App) {
    let u = cx.default_global::<Updates>();
    if enabled {
        u.due = Instant::now();
    }
    u.wake.notify_one();
    cx.refresh_windows();
}
pub fn check_now(engine: Arc<Engine>, cx: &mut App) {
    request(engine, cx, true);
}
fn request(engine: Arc<Engine>, cx: &mut App, force: bool) {
    if blocking(cx).is_some() {
        return;
    }
    let u = cx.default_global::<Updates>();
    let generation = match u.gate.begin(force, Instant::now()) {
        Ok(id) => id,
        Err(message) => {
            if force {
                u.feedback = Some(message);
                cx.refresh_windows();
            }
            return;
        }
    };
    u.checking = true;
    u.feedback = None;
    cx.refresh_windows();
    cx.spawn(async move |cx| {
        look(&engine, cx, force, generation).await;
    })
    .detach();
}
pub fn get(cx: &App) -> Updates {
    cx.try_global::<Updates>().cloned().unwrap_or_default()
}
fn backoff(failures: u32) -> Duration {
    let base = BACKOFF[(failures.saturating_sub(1) as usize).min(BACKOFF.len() - 1)];
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .subsec_nanos();
    Duration::from_secs_f64(base.as_secs_f64() * (0.8 + (nanos % 400_001) as f64 / 1_000_000.0))
}
async fn look(engine: &Arc<Engine>, cx: &mut AsyncApp, force: bool, generation: u64) {
    let profile = engine.paths().dir.clone();
    let result = engine
        .runtime()
        .spawn(async move { crate::update::check_profile(&profile, force).await })
        .await
        .unwrap_or_else(|e| Err(e.to_string()));
    let _ = cx.update(|cx| {
        let u = cx.default_global::<Updates>();
        if !u.gate.finish(generation) {
            return;
        }
        u.checking = false;
        u.feedback = None;
        let ok = result.as_ref().is_ok_and(|r| !r.stale && r.complete);
        match result {
            Ok(report) => {
                u.latest = report.update.clone();
                u.report = Some(report);
                u.error = None;
            }
            Err(error) => {
                if let Some(report) = &mut u.report {
                    report.failed_attempt(&error);
                }
                u.error = Some(error);
            }
        }
        u.failures = if ok { 0 } else { u.failures.saturating_add(1) };
        u.due = Instant::now()
            + if ok {
                EVERY
            } else {
                backoff(u.failures).max(crate::update::network_retry_delay())
            };
        u.wake.notify_one();
        cx.refresh_windows();
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn backoff_grows_then_caps() {
        for (count, minutes) in [(1, 5.), (2, 15.), (3, 60.), (9, 360.)] {
            assert!((backoff(count).as_secs_f64() / 60. - minutes).abs() <= minutes * 0.2);
        }
    }
    #[test]
    fn scheduled_and_manual_checks_share_one_slot_and_old_results_cannot_finish_it() {
        let mut gate = CheckGate::default();
        let now = Instant::now();
        let first = gate.begin(false, now).unwrap();
        assert!(gate.begin(true, now).unwrap_err().contains("正在检查"));
        assert!(!gate.finish(first.wrapping_add(1)));
        assert!(gate.finish(first));
        assert!(gate.begin(true, now).unwrap_err().contains("后重试"));
        let next = gate.begin(true, now + MANUAL_THROTTLE).unwrap();
        assert!(!gate.finish(first));
        assert_eq!(gate.active, Some(next));
    }
}

pub fn pending_nonce(cx: &App, nonce: &str) -> bool {
    #[cfg(target_os = "macos")]
    {
        return get(cx).install.boot.as_ref().is_some_and(|b| {
            b.role.is_some() && b.transaction.plan.nonce == nonce && !b.phase.terminal()
        });
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = (cx, nonce);
        false
    }
}
pub fn blocking(cx: &App) -> Option<String> {
    #[cfg(target_os = "macos")]
    {
        let install = get(cx).install;
        return (install.preparing
            || install
                .boot
                .as_ref()
                .is_some_and(|b| b.role.is_some() && !b.phase.terminal()))
        .then_some(install.message);
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = cx;
        None
    }
}
pub fn rendered(engine: Arc<Engine>, loaded: bool, window: &mut gpui::Window, cx: &mut App) {
    #[cfg(target_os = "macos")]
    installation::rendered(engine, loaded, window, cx);
    #[cfg(not(target_os = "macos"))]
    {
        let _ = (engine, loaded, window, cx);
    }
}
