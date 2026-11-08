//! ArcUI type & icon contract for GPUI surfaces.
//!
//! Mirrors the workspace source of truth:
//!   kwork/src/renderer/src/styles/type-icon-contract.css
//!   kwork/src/renderer/src/styles/type-icon-contract.test.ts
//!   kstack/ui/src/assets/fonts/arc.css
//! Reference: https://uiarc.dev/r/skills/arc/design.md
//!
//! Rules: 12-72 type scale, weights 400/500 only (no bold), three icon sizes,
//! one Lucide stroke width. KStudio does not ship Inter, so body text keeps the
//! global Geist face; introducing Inter later changes only `body_font()`.
//!
//! The contract table is a complete mirror of the CSS source, so levels not yet
//! used by the runtime pages are intentionally kept.
#![allow(dead_code)]

pub const TEXT_XS: f32 = 12.;
pub const TEXT_SM: f32 = 14.;
pub const TEXT_BASE: f32 = 16.;
pub const TEXT_LG: f32 = 18.;
pub const TEXT_XL: f32 = 22.;
pub const TEXT_2XL: f32 = 28.;
pub const TEXT_3XL: f32 = 36.;
pub const TEXT_4XL: f32 = 52.;
pub const TEXT_5XL: f32 = 72.;

pub const ICON_SM: f32 = 16.;
pub const ICON_MD: f32 = 20.;
pub const ICON_LG: f32 = 24.;
pub const ICON_STROKE: f32 = 1.75;

/// Body, labels and controls. KStudio ships Geist but not Inter; CJK falls
/// back to the system faces. One function to change when Inter is vendored.
pub fn body_font() -> &'static str {
    super::theme::ui_font()
}

/// All code / command / log text uses Fira Code (bundled in assets/fonts).
pub fn mono() -> &'static str {
    super::theme::code_font()
}
