//! Shared UI budgets. One semantic value lives in one place, so a notice that
//! disappears after six seconds in one view cannot stay forever in another,
//! and a 200-entry cap means the same thing on every page.

use std::time::Duration;

/// How long a non-sticky notice stays on screen. Errors are sticky and are
/// excluded from this budget by `NotifySpec`/`NoticeSpec`.
pub const NOTICE_TTL: Duration = Duration::from_secs(6);

/// Cap for runtime events, runtime operations and the activity timeline.
pub const MAX_LOG_ENTRIES: usize = 200;
