//! The app's side of crate::update: a look at GitHub soon after launch and
//! every twelve hours (while Settings › General › Updates allows it), kept for
//! the ActivityBar gear's dot and the Settings › 关于 / About page.
//!
//! Scheduling follows the GUI updater in kwork: after a failure retry with
//! [5, 15, 60, 360] minutes of backoff plus ±20% jitter, so every machine
//! doesn't hammer GitHub at the same instant. A manual check is throttled to
//! one attempt per minute, and concurrent looks are collapsed into one.

use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use gpui::{App, AsyncApp, Global};

use crate::fleet::Engine;
use crate::update::Update;

const FIRST: Duration = Duration::from_secs(8);
const EVERY: Duration = Duration::from_secs(12 * 60 * 60);
const BACKOFF: [Duration; 4] = [
    Duration::from_secs(5 * 60),
    Duration::from_secs(15 * 60),
    Duration::from_secs(60 * 60),
    Duration::from_secs(6 * 60 * 60),
];
const MANUAL_THROTTLE: Duration = Duration::from_secs(60);

#[derive(Default, Clone)]
pub struct Updates {
    /// A newer version, when there is one.
    pub latest: Option<Update>,
    /// A look finished since KStudio opened.
    pub checked: bool,
    pub checking: bool,
    pub error: Option<String>,
    /// When the last look started, for the manual-check throttle.
    last_attempt: Option<Instant>,
}

impl Global for Updates {}

/// Starts looking (not in demo mode: it shows what the app does, offline).
pub fn start(engine: Arc<Engine>, cx: &mut App) {
    cx.set_global(Updates::default());
    if engine.is_demo() {
        return;
    }
    cx.spawn(async move |cx| {
        cx.background_executor().timer(FIRST).await;
        let mut failures = 0u32;
        loop {
            if engine.settings().check_updates {
                if look(&engine, cx, false).await {
                    failures = 0;
                } else {
                    failures = failures.saturating_add(1);
                }
            }
            let wait = if failures > 0 {
                backoff(failures)
            } else {
                EVERY
            };
            cx.background_executor().timer(wait).await;
        }
    })
    .detach();
}

/// Looks now: the About page's Check for Updates.
pub fn check_now(engine: Arc<Engine>, cx: &mut App) {
    let state = get(cx);
    if state.checking {
        return;
    }
    if state
        .last_attempt
        .is_some_and(|t| t.elapsed() < MANUAL_THROTTLE)
    {
        return;
    }
    // Claim the slot synchronously so two quick clicks can't both start a look.
    let u = cx.default_global::<Updates>();
    u.checking = true;
    u.last_attempt = Some(Instant::now());
    cx.refresh_windows();
    cx.spawn(async move |cx| {
        look(&engine, cx, true).await;
    })
    .detach();
}

pub fn get(cx: &App) -> Updates {
    cx.try_global::<Updates>().cloned().unwrap_or_default()
}

fn backoff(failures: u32) -> Duration {
    let base = BACKOFF[(failures.saturating_sub(1) as usize).min(BACKOFF.len() - 1)];
    jitter(base)
}

/// ±20% jitter. A timestamp is enough randomness here; no need for rand.
fn jitter(base: Duration) -> Duration {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .subsec_nanos();
    let factor = 0.8 + (nanos % 400_001) as f64 / 1_000_000.0;
    Duration::from_secs_f64(base.as_secs_f64() * factor)
}

/// Returns whether the look succeeded, so the loop can back off on failure.
async fn look(engine: &Arc<Engine>, cx: &mut AsyncApp, force: bool) -> bool {
    let _ = cx.update(|cx| {
        let u = cx.default_global::<Updates>();
        u.checking = true;
        u.last_attempt = Some(Instant::now());
        cx.refresh_windows();
    });
    let result = engine
        .runtime()
        .spawn(async move {
            if force {
                crate::update::check_force().await
            } else {
                crate::update::check().await
            }
        })
        .await
        .unwrap_or_else(|e| Err(e.to_string()));
    let ok = result.is_ok();
    let _ = cx.update(|cx| {
        let u = cx.default_global::<Updates>();
        u.checking = false;
        u.checked = true;
        match result {
            Ok(latest) => {
                u.latest = latest;
                u.error = None;
            }
            Err(e) => u.error = Some(e),
        }
        cx.refresh_windows();
    });
    ok
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn backoff_grows_then_caps() {
        let minute = 60.0;
        assert!((backoff(1).as_secs_f64() / minute - 5.0).abs() <= 1.0);
        assert!((backoff(2).as_secs_f64() / minute - 15.0).abs() <= 3.0);
        assert!((backoff(3).as_secs_f64() / minute - 60.0).abs() <= 12.0);
        assert!((backoff(9).as_secs_f64() / minute - 360.0).abs() <= 72.0);
    }
}
