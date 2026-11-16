//! Small building blocks in Zed's visual language: flat surfaces, hairline
//! borders, ghost buttons, monospace numbers.

use std::time::Duration;

use gpui::{
    Animation, AnimationExt, AnyElement, AnyView, App, ClickEvent, Div, ElementId, Font,
    FontFallbacks, FontWeight, Hsla, IntoElement, ParentElement, Pixels, RenderOnce, SharedString,
    Styled, Svg, Transformation, Window, div, img, percentage, prelude::*, px, svg,
};

use super::arc;
use super::theme::{ActiveTheme, Theme, mono_font};

pub fn icon(name: &str, size: f32, color: Hsla) -> Svg {
    svg()
        .path(SharedString::from(format!("icons/{name}.svg")))
        .size(px(size))
        .flex_none()
        .text_color(color)
}

/// How icons look across the app (Settings › Appearance › Icons). Each style
/// draws the same icons from its own set: on a solid tile in white, on a
/// faint tile in color, or on their own.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum IconStyle {
    /// Solid tile, white filled glyph (Phosphor).
    Tiles,
    /// Faint tile, colored two-tone glyph (Solar).
    Soft,
    /// No tile, colored two-tone glyph (Solar).
    Duotone,
    /// Solid tile, white rounded glyph (MingCute).
    Rounded,
    /// Faint tile, colored filled glyph (Fluent).
    Fluent,
    /// No tile, gray line glyph (Hugeicons); no colored icons anywhere.
    #[default]
    Minimal,
}

#[derive(Clone, Copy, PartialEq)]
enum Backdrop {
    Solid,
    Faint,
    None,
}

impl IconStyle {
    pub const ALL: [IconStyle; 6] = [
        IconStyle::Minimal,
        IconStyle::Tiles,
        IconStyle::Soft,
        IconStyle::Duotone,
        IconStyle::Rounded,
        IconStyle::Fluent,
    ];

    /// As saved in config.toml.
    pub fn id(self) -> &'static str {
        match self {
            IconStyle::Tiles => "tiles",
            IconStyle::Soft => "soft",
            IconStyle::Duotone => "duotone",
            IconStyle::Rounded => "rounded",
            IconStyle::Fluent => "fluent",
            IconStyle::Minimal => "minimal",
        }
    }

    pub fn from_id(id: &str) -> IconStyle {
        IconStyle::ALL
            .into_iter()
            .find(|s| s.id() == id)
            .unwrap_or_default()
    }

    pub fn label(self) -> &'static str {
        match self {
            IconStyle::Tiles => "色块",
            IconStyle::Soft => "柔和",
            IconStyle::Duotone => "双色",
            IconStyle::Rounded => "圆润",
            IconStyle::Fluent => "Fluent",
            IconStyle::Minimal => "极简",
        }
    }

    /// The prefix of its glyph files (assets/icons/<prefix>-<name>.svg).
    fn prefix(self) -> &'static str {
        match self {
            IconStyle::Tiles => "pf",
            IconStyle::Soft | IconStyle::Duotone => "so",
            IconStyle::Rounded => "mc",
            IconStyle::Fluent => "fl",
            IconStyle::Minimal => "hg",
        }
    }

    fn backdrop(self) -> Backdrop {
        match self {
            IconStyle::Tiles | IconStyle::Rounded => Backdrop::Solid,
            IconStyle::Soft | IconStyle::Fluent => Backdrop::Faint,
            IconStyle::Duotone | IconStyle::Minimal => Backdrop::None,
        }
    }

    /// Icons have their own colors (all but Minimal).
    pub fn colored(self) -> bool {
        self != IconStyle::Minimal
    }
}

/// The style in use, with the theme colors it draws with.
#[derive(Clone, Copy)]
pub struct Look {
    pub style: IconStyle,
    text: Hsla,
    muted: Hsla,
    dark: bool,
    /// The theme looks like a TUI (see `square`).
    square: bool,
}

impl Look {
    pub fn new(style: IconStyle, theme: &Theme) -> Look {
        Look {
            style,
            text: theme.text,
            muted: theme.text_muted,
            dark: theme.canvas.l < 0.5,
            square: theme.tui,
        }
    }
}

static LOOK: std::sync::RwLock<Option<Look>> = std::sync::RwLock::new(None);

/// Sets the style and colors icons are drawn with (when the theme or the
/// preference changes; see theme::apply).
pub fn set_look(look: Look) {
    if let Ok(mut l) = LOOK.write() {
        *l = Some(look);
    }
}

fn look() -> Look {
    LOOK.read().ok().and_then(|l| *l).unwrap_or(Look {
        style: IconStyle::default(),
        text: gpui::white(),
        muted: gpui::hsla(0., 0., 0.62, 1.),
        dark: true,
        square: false,
    })
}

/// The theme looks like a TUI in a terminal: square corners, no shadows or
/// gradients, `[ Buttons ]`, `── Headings ──` (and the monospace font, theme::apply).
pub fn square() -> bool {
    look().square
}

/// A corner's radius: `r`, or none in a TUI look.
pub fn corner(r: f32) -> gpui::Pixels {
    if square() { px(0.) } else { px(r) }
}

pub fn icon_style() -> IconStyle {
    look().style
}

/// The icons each style has its own glyph for (assets/icons/<prefix>-<name>.svg).
const STYLED: &[&str] = &[
    "gauge",
    "workflow",
    "terminal",
    "activity",
    "server",
    "laptop",
    "monitor",
    "hard-drive",
    "folder",
    "folder-open",
    "file",
    "copy",
    "refresh-cw",
    "rotate-ccw",
    "play",
    "square",
    "trash-2",
    "power",
    "unplug",
    "plug",
    "zap",
    "external-link",
    "git-branch",
    "arrow-up",
    "box",
    "layers",
    "lock",
    "info",
    "inbox",
    "clock",
    "bot",
    "scroll-text",
    "circle-check",
    "circle-x",
    "triangle-alert",
    "circle-alert",
    "star",
    "message-square",
    "settings",
    "search",
    "cpu",
    "memory-stick",
    "book-open",
    "network",
    "plus",
    "x",
    "check",
    "agent-github",
];

/// The glyph a style draws for an icon; logos and others are used as they are.
fn glyph(style: IconStyle, name: &str) -> String {
    let name = match name {
        "square-terminal" => "terminal",
        "star-filled" => "star",
        other => other,
    };
    if STYLED.contains(&name) {
        format!("{}-{name}", style.prefix())
    } else {
        name.to_string()
    }
}

/// An icon on its tile, in the style in use. `from`/`to` are its color pair
/// (0xRRGGBB, see `tiles` and `icon_colors`); `size` is the tile's.
pub fn tile(icon_name: &str, from: u32, to: u32, size: f32) -> Div {
    tile_in(look(), icon_name, from, to, size)
}

/// `tile`, in a given look (Settings shows each style this way).
pub fn tile_in(look: Look, icon_name: &str, from: u32, to: u32, size: f32) -> Div {
    let glyph = glyph(look.style, icon_name);
    // In color on the page, a pair's lighter color reads on dark themes and
    // its deeper one on light themes; near-black brand colors use the text color.
    let tone = if look.dark { from } else { to };
    let tone: Hsla = if luminance(tone) < 0.22 {
        look.text
    } else {
        gpui::rgb(tone).into()
    };
    let base: Hsla = gpui::rgb(mix(from, to)).into();
    let el = div()
        .flex_none()
        .size(px(size))
        .flex()
        .items_center()
        .justify_center();
    // Coding-agent products keep their original brand colors in every icon
    // style. Image rendering preserves SVG gradients and multi-color paths;
    // unlike `icon`, it does not recolor the whole drawing with `text_color`.
    if icon_name.starts_with("agent-") && icon_name != "agent-github" {
        let path = if icon_name == "agent-opencode" && look.dark {
            "icons/agent-opencode-dark.svg".into()
        } else {
            format!("icons/{icon_name}.svg")
        };
        return el.child(
            img(SharedString::from(path))
                .size(px(size * 0.9))
                .flex_none(),
        );
    }
    match look.style.backdrop() {
        Backdrop::Solid => {
            el.rounded(px(size * 0.27))
                .bg(base)
                .child(icon(&glyph, size * 0.58, gpui::white()))
        }
        Backdrop::Faint => el
            .rounded(px(size * 0.27))
            .bg(base.opacity(0.2))
            .child(icon(&glyph, size * 0.62, tone)),
        // A provider's logo keeps its color even in Minimal, so a droplet reads as one at a glance.
        Backdrop::None => el.child(icon(
            &glyph,
            size * 0.86,
            if look.style.colored() || icon_name.starts_with("brand-") {
                tone
            } else {
                look.muted
            },
        )),
    }
}

/// The color halfway between two 0xRRGGBB colors.
fn mix(a: u32, b: u32) -> u32 {
    let ch = |shift: u32| (((a >> shift) & 0xff) + ((b >> shift) & 0xff)) / 2 << shift;
    ch(16) | ch(8) | ch(0)
}

/// Relative brightness of a 0xRRGGBB color, 0 to 1.
fn luminance(c: u32) -> f32 {
    let ch = |shift: u32| ((c >> shift) & 0xff) as f32 / 255.;
    0.2126 * ch(16) + 0.7152 * ch(8) + 0.0722 * ch(0)
}

/// Tile colors per navigation destination.
pub mod tiles {
    pub const OVERVIEW: (u32, u32) = (0x9d8cff, 0x5b47e0);
    pub const JOBS: (u32, u32) = (0xffbf55, 0xff7a3d);
    pub const WORKSPACES: (u32, u32) = (0x4be3b9, 0x14a083);
    pub const ACTIVITY: (u32, u32) = (0xff7aa8, 0xe0457b);
    pub const USAGE: (u32, u32) = (0x6ee7a0, 0x1c9e55);
    pub const RUN: (u32, u32) = (0xffd84d, 0xe8a10c);
    pub const MACOS: (u32, u32) = (0x6cb6ff, 0x2f6fe4);
    pub const LINUX: (u32, u32) = (0xffb35c, 0xf0703f);
    pub const WINDOWS: (u32, u32) = (0x5ad2f4, 0x1f8fd6);
    pub const OTHER: (u32, u32) = (0xa7aebb, 0x5f6673);
    /// DigitalOcean's blue, for droplets.
    pub const DIGITALOCEAN: (u32, u32) = (0x4d9bff, 0x0069ff);
}

/// An icon's colors, by what it stands for, so a thing looks the same in
/// menus, buttons and rows. `None` for small controls (chevrons, close) that
/// stay quiet.
pub fn icon_colors(name: &str) -> Option<(u32, u32)> {
    Some(match name {
        "terminal" | "square-terminal" => (0x8f95ff, 0x5057e0),
        "monitor" | "laptop" | "server" | "maximize" | "minimize" | "panel-left"
        | "panel-right" | "panel-bottom" | "layout-grid" => (0x6cc8ff, 0x2f7ae4),
        "folder" | "folder-open" | "hard-drive" | "box" => (0xffd36b, 0xf09a0b),
        "file" | "settings" | "gauge" | "cpu" | "memory-stick" | "search" => (0xa3b4d9, 0x5a6d99),
        "copy" => (0xf0a6fc, 0xb83ad0),
        "pencil" => (0xffc861, 0xe5900f),
        "refresh-cw" | "rotate-ccw" | "play" | "check" | "circle-check" => (0x6ee7a0, 0x1c9e55),
        "plus" => (0xb69cff, 0x7a4ce8),
        "trash-2" | "circle-x" | "square" => (0xff8080, 0xdc3b33),
        "power" | "unplug" => (0xff8fb1, 0xd63c6e),
        "external-link" | "info" | "inbox" | "message-square" | "arrow-up" | "arrow-down"
        | "cloud" => (0x6cb6ff, 0x2f6fe4),
        "git-branch"
        | "git-merge"
        | "git-pull-request"
        | "git-pull-request-draft"
        | "workflow"
        | "hammer"
        | "list"
        | "scroll-text" => (0xffa95c, 0xea6a2a),
        "layers" => tiles::WORKSPACES,
        "activity" | "clock" => tiles::ACTIVITY,
        "zap" | "star" | "star-filled" | "circle-alert" | "triangle-alert" => (0xffcc4d, 0xf08c00),
        "network" | "plug" | "radio" => (0x5ee7f0, 0x0d9cbd),
        "lock" | "book-open" => tiles::OVERVIEW,
        "bot" => (0xf472d0, 0xb33fd0),
        "agent-github" => (0x4a4a50, 0x18181b),
        _ => return None,
    })
}

/// `icon` on its colored tile (see `icon_colors`).
pub fn color_tile(name: &str, size: f32) -> Div {
    let (from, to) = icon_colors(name).unwrap_or(tiles::OTHER);
    tile(name, from, to, size)
}

/// An icon's own color, readable on this theme: the lighter stop on dark
/// themes, the deeper one on light themes. Logos keep the text color, and
/// the Minimal style has none.
pub fn tint(theme: &Theme, name: &str) -> Option<Hsla> {
    // Minimal: no colored icons, only status colors.
    if name.starts_with("agent-") || !icon_style().colored() {
        return None;
    }
    let (from, to) = icon_colors(name)?;
    Some(gpui::rgb(if theme.canvas.l < 0.5 { from } else { to }).into())
}

/// `icon` in its own color, or in `fallback` when it has none.
pub fn color_icon(theme: &Theme, name: &str, size: f32, fallback: Hsla) -> Svg {
    icon(name, size, tint(theme, name).unwrap_or(fallback))
}

/// Logo and tile colors for an agent CLI (see fleet::sessions::AGENTS): the
/// product's own mark, white on its brand color.
pub fn agent_look(agent: &str) -> (&'static str, (u32, u32)) {
    match agent {
        "claude" => ("agent-claude", (0xe58b6d, 0xc4603c)),
        "codex" => ("agent-codex", (0x3d3d42, 0x111114)),
        "opencode" => ("agent-opencode", (0x34363c, 0x16171a)),
        "gemini" => ("agent-gemini", (0x4796e3, 0x9a6fd0)),
        "agy" => ("agent-agy", (0x5e5ce6, 0x3f3d99)),
        "cursor" => ("agent-cursor", (0x8b95b8, 0x454c6b)),
        "pi" => ("agent-pi", (0x5aa6cf, 0x3a7fa6)),
        "grok" => ("agent-grok", (0xd0d3da, 0x55585f)),
        // Chinese coding agents, in the same order as the registry. Colours
        // follow each official logo (LobeHub colour SVGs / vendor marks).
        "dsh" => ("agent-dsh", (0x4d6bfe, 0x2540c4)),
        "kimi" => ("agent-kimi", (0x1783ff, 0x0d5fc4)),
        "zcode" => ("agent-zcode", (0x9aa3b2, 0x5f6878)),
        "mcode" => ("agent-mcode", (0xfe603c, 0xe2167e)),
        "qoder" => ("agent-qoder", (0x2adb5c, 0x159c40)),
        "qwen" => ("agent-qwen", (0x3d5bff, 0x1b32c4)),
        "codebuddy" => ("agent-codebuddy", (0x6c4dff, 0x2ea99d)),
        "trae" => ("agent-trae", (0x32f08c, 0x18a862)),
        "aster" => ("agent-aster", (0xb9bccb, 0x3a3b48)),
        "shell" => ("terminal", (0x8f95ff, 0x5057e0)),
        _ => ("bot", (0xa7aebb, 0x5f6673)),
    }
}

pub fn spinner(id: impl Into<ElementId>, size: f32, color: Hsla) -> impl IntoElement {
    icon("loader-circle", size, color).with_animation(
        id,
        Animation::new(Duration::from_millis(900)).repeat(),
        |svg, delta| svg.with_transformation(Transformation::rotate(percentage(delta))),
    )
}

/// Monospaced text for paths, ids, URLs and commands. Bounded by default:
/// callers put this inside a `flex_1().min_w(0)` slot, and a long unbroken
/// token must never widen the surrounding row.
pub fn mono(text: impl Into<SharedString>) -> Div {
    div()
        .min_w(px(0.))
        .overflow_hidden()
        .font_family(mono_font())
        .child(text.into())
}

pub fn dot(color: Hsla, size: f32) -> Div {
    div().flex_none().size(px(size)).rounded_full().bg(color)
}

/// State is never conveyed by colour alone (WCAG 1.4.1). A failure gets a
/// crossed circle, a stopped state a hollow ring, and a healthy one a solid
/// dot, so the four service states stay distinguishable in greyscale and for
/// colour-vision-deficient users. Callers still show the state as text too.
pub fn status_glyph(theme: &Theme, state: &str, size: f32) -> AnyElement {
    if matches!(state, "failed" | "error" | "unhealthy" | "restarting") {
        return icon("circle-x", size, theme.error).into_any_element();
    }
    if matches!(state, "dead" | "exited" | "stopped" | "offline" | "paused") {
        return div()
            .flex_none()
            .size(px(size * 0.82))
            .rounded_full()
            .border_1()
            .border_color(theme.text_placeholder)
            .into_any_element();
    }
    dot(theme.success, size * 0.82).into_any_element()
}

/// A runner as a small square: filled when connected, dashed outline when not.
pub fn runner_glyph(theme: &Theme, state: &str, size: f32) -> Div {
    let base = div().flex_none().size(px(size)).rounded(corner(2.5));
    match state {
        "working" | "idle" => base.bg(theme.state(state)),
        _ => base
            .border_1()
            .border_dashed()
            .border_color(theme.text_placeholder),
    }
}

/// GPUI's `truncate()` collapses long text nested inside a flex child down to
/// a bare ellipsis (the container resolves to zero width), so cap labels by
/// display width *before* handing them to the renderer. CJK glyphs count as
/// two units and a trailing `…` marks a clipped value; full values stay
/// available in the raw-output tab and in the detail pane's secondary line.
pub fn clip(text: &str, units: usize) -> String {
    let width = |c: char| if c.is_ascii() { 1 } else { 2 };
    if text.chars().map(width).sum::<usize>() <= units {
        return text.to_string();
    }
    let budget = units.saturating_sub(1);
    let mut out = String::new();
    let mut used = 0;
    for c in text.chars() {
        let w = width(c);
        if used + w > budget {
            break;
        }
        out.push(c);
        used += w;
    }
    out.push('…');
    out
}

/// Small status chips carry dynamic text (machine names, states, labels), so
/// they all share one width cap and ellipsis instead of stretching their row.
pub fn chip_text(text: impl Into<SharedString>) -> Div {
    div().min_w(px(0.)).truncate().child(text.into())
}

pub fn pill(text: impl Into<SharedString>, color: Hsla) -> Div {
    div()
        .flex_none()
        .max_w(px(220.))
        .overflow_hidden()
        .px(px(6.))
        .h(px(18.))
        .flex()
        .items_center()
        .rounded(corner(4.))
        .bg(color.opacity(0.14))
        .text_color(color)
        .text_size(px(11.))
        .font_weight(FontWeight::MEDIUM)
        .child(chip_text(text))
}

pub fn chip(theme: &Theme, text: impl Into<SharedString>) -> Div {
    div()
        .flex_none()
        .max_w(px(220.))
        .overflow_hidden()
        .px(px(5.))
        .h(px(18.))
        .flex()
        .items_center()
        .rounded(corner(4.))
        .border_1()
        .border_color(theme.border_variant)
        .bg(theme.element)
        .text_color(theme.text_muted)
        .text_size(px(11.))
        .font_family(mono_font())
        .child(chip_text(text))
}

/// Shortcut labels are written Mac-style ("⇧⌘R"); elsewhere they read "Ctrl+Shift+R".
pub fn keys(text: &str) -> String {
    if cfg!(target_os = "macos") {
        text.to_string()
    } else {
        text.replace("⇧⌘", "Ctrl+Shift+").replace('⌘', "Ctrl+")
    }
}

/// Face for keycaps. Bundled Geist Mono lacks ⌃⌥⌘ (and its substitutes read as
/// ^ / *); use the system UI face which ships the Mac modifier glyphs clearly.
pub fn kbd_font() -> Font {
    #[cfg(target_os = "macos")]
    {
        // `.SystemUIFont` is remapped by GPUI to the platform UI face (same as themes).
        let mut font = gpui::font(".SystemUIFont");
        font.fallbacks = Some(FontFallbacks::from_fonts(
            ["SF Pro Text", "Helvetica Neue", "Apple Symbols", "SF Mono"]
                .map(str::to_string)
                .to_vec(),
        ));
        font
    }
    #[cfg(not(target_os = "macos"))]
    {
        gpui::font(mono_font())
    }
}

pub fn kbd(theme: &Theme, text: impl Into<SharedString>) -> Div {
    div()
        .flex_none()
        .max_w(px(200.))
        .overflow_hidden()
        .px(px(4.))
        .h(px(16.))
        .flex()
        .items_center()
        .rounded(corner(3.))
        .border_1()
        .border_color(theme.border_variant)
        .text_color(theme.text_placeholder)
        .text_size(px(10.5))
        .font(kbd_font())
        .child(chip_text(keys(&text.into())))
}

/// A thin horizontal meter. `fraction` is clamped to 0..=1.
pub fn meter(theme: &Theme, fraction: f32, color: Hsla) -> Div {
    let f = fraction.clamp(0.0, 1.0);
    div()
        .w_full()
        .h(px(3.))
        .rounded_full()
        .bg(theme.track)
        .child(
            div()
                .h_full()
                .rounded_full()
                .bg(color)
                .w(gpui::relative(f.max(if f > 0.0 { 0.02 } else { 0.0 }))),
        )
}

/// Fill color for CPU/memory/GPU load meters: accent normally, warning at
/// high load, error when nearly saturated.
pub fn load_meter_color(theme: &Theme, fraction: f32) -> Hsla {
    let f = fraction.clamp(0.0, 1.0);
    if f >= 0.90 {
        theme.error
    } else if f >= 0.75 {
        theme.warning
    } else {
        theme.accent
    }
}

/// A bordered surface, the basic container for page sections.
pub fn card(theme: &Theme) -> Div {
    div()
        .flex()
        .flex_col()
        .rounded(corner(8.))
        .border_1()
        .border_color(theme.border_variant)
        .bg(theme.surface)
}

pub fn section_title(theme: &Theme, title: impl Into<SharedString>, count: Option<usize>) -> Div {
    section_title_impl(theme, title, count, None)
}

/// A section heading with a leading semantic icon. The name must be one of the
/// SVGs registered by `icons!` in assets.rs; check-runtime-icons.py guards it.
pub fn section_title_with_icon(
    theme: &Theme,
    title: impl Into<SharedString>,
    count: Option<usize>,
    icon_name: &'static str,
) -> Div {
    section_title_impl(theme, title, count, Some(icon_name))
}

fn section_title_impl(
    theme: &Theme,
    title: impl Into<SharedString>,
    count: Option<usize>,
    icon_name: Option<&'static str>,
) -> Div {
    let tui = square();
    div()
        .flex()
        .min_w(px(0.))
        .items_center()
        .gap(px(6.))
        .text_size(px(13.))
        .font_weight(FontWeight::SEMIBOLD)
        .text_color(theme.text)
        .children(icon_name.map(|name| icon(name, 13., theme.text_muted).into_any_element()))
        // A TUI look: "── Title 3 ────────", the line running to the end of the row.
        .when(tui, |d| {
            d.child(
                div()
                    .flex_none()
                    .text_color(theme.text_placeholder)
                    .font_weight(FontWeight::NORMAL)
                    .child("──"),
            )
        })
        .child(div().min_w(px(0.)).truncate().child(title.into()))
        .children(count.map(|n| {
            div()
                .font_family(mono_font())
                .text_color(theme.text_placeholder)
                .font_weight(FontWeight::NORMAL)
                .child(n.to_string())
        }))
        .when(tui, |d| d.child(rule_line(theme)))
}

/// The rest of a TUI heading's row: a line, like "────".
fn rule_line(theme: &Theme) -> Div {
    div().flex_1().min_w(px(8.)).h(px(1.)).bg(theme.border)
}

pub fn label(theme: &Theme, text: impl Into<SharedString>) -> Div {
    div()
        .min_w(px(0.))
        .text_size(px(11.))
        .text_color(theme.text_placeholder)
        .child(text.into())
}

pub fn empty_state(theme: &Theme, icon_name: &str, text: impl Into<SharedString>) -> Div {
    // Empty / sparse CTAs are primary guidance, not disabled chrome — use muted
    // (readable ≥~4.5 intent) instead of placeholder so e2e contrast heuristics
    // on runtime empty pages are not pinned by faint ink.
    div()
        .flex()
        .items_start()
        .gap(px(8.))
        .px(px(12.))
        .py(px(14.))
        .text_size(px(12.5))
        .text_color(theme.text_muted)
        // Icon box matches the first line's height so long text wraps under itself.
        .child(
            div()
                .flex_none()
                .h(px(20.))
                .flex()
                .items_center()
                .child(color_icon(theme, icon_name, 14., theme.text_muted)),
        )
        .child(div().flex_1().min_w(px(0.)).child(text.into()))
}

/// `empty_state` plus a next step: the same icon-and-text layout, with a Ghost
/// button appended at its right. `empty_state` keeps its own signature, so all
/// its existing callers are unchanged; this is the variant for pages that can
/// offer an action. The icon is drawn with `color_icon` (which takes `&str`),
/// so a caller can pass any icon name without leaking a `'static` string.
pub fn empty_state_with_cta(
    theme: &Theme,
    icon_name: &str,
    text: impl Into<SharedString>,
    cta_label: impl Into<SharedString>,
    cta_icon: &str,
    on_click: impl Fn(&mut Window, &mut App) + 'static,
) -> Div {
    empty_state(theme, icon_name, text).child(
        div()
            .flex()
            .items_center()
            .gap(px(2.))
            .child(color_icon(theme, cta_icon, 13., theme.text_muted))
            .child(
                Button::new("empty-state-cta", cta_label)
                    .style(ButtonStyle::Ghost)
                    .on_click(move |_, window, cx| on_click(window, cx)),
            ),
    )
}

/// An inline confirmation bar described by an action contract's `ConfirmSpec`:
/// a detail line (error-coloured when the action is irreversible), the spec's
/// verb+target confirm button and a cancel button. Mirrors `services`'s
/// `confirm_row`, but every label and the severity come from the spec.
/// Shared helper used by the services page's inline confirmation and by the
/// schedules page's delete confirmation.
pub fn confirm_inline(
    theme: &Theme,
    spec: crate::ops::action_contract::ConfirmSpec,
    on_yes: impl Fn(&mut Window, &mut App) + 'static,
    on_no: impl Fn(&mut App) + 'static,
) -> AnyElement {
    let detail_color = if spec.irreversible {
        theme.error
    } else {
        theme.text_muted
    };
    div()
        .flex()
        .items_center()
        .gap(px(6.))
        .child(
            div()
                .text_size(px(12.))
                .text_color(detail_color)
                .child(spec.detail),
        )
        .child(
            Button::new("confirm-inline-yes", spec.confirm_label)
                .icon(spec.icon)
                .style(ButtonStyle::Danger)
                .on_click(move |_, window, cx| on_yes(window, cx)),
        )
        .child(
            Button::new("confirm-inline-no", "取消")
                .style(ButtonStyle::Ghost)
                .on_click(move |_, _, cx| on_no(cx)),
        )
        .into_any_element()
}

/// A two-column key/value line for detail panes.
pub fn kv(theme: &Theme, key: impl Into<SharedString>, value: impl IntoElement) -> Div {
    div()
        .flex()
        .items_start()
        .gap(px(12.))
        .py(px(5.))
        .text_size(px(12.5))
        .child(
            div()
                .w(px(112.))
                .flex_none()
                .text_color(theme.text_placeholder)
                .child(key.into()),
        )
        .child(
            div()
                .flex_1()
                .min_w(px(0.))
                .text_color(theme.text)
                .child(value),
        )
}

// ---------------------------------------------------------------------------
// Buttons

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum ButtonStyle {
    /// Filled with the accent color.
    Primary,
    /// Bordered element background.
    Outlined,
    /// No background until hovered.
    Ghost,
    /// Ghost, tinted with the error color.
    Danger,
}

type ClickHandler = Box<dyn Fn(&ClickEvent, &mut Window, &mut App) + 'static>;

#[derive(IntoElement)]
pub struct Button {
    id: ElementId,
    label: Option<SharedString>,
    icon: Option<&'static str>,
    style: ButtonStyle,
    disabled: bool,
    loading: bool,
    key_hint: Option<SharedString>,
    tooltip: Option<SharedString>,
    /// Per-button hover override: a bare icon button in the title bar needs
    /// a visible surface, not Ghost's 6% tint.
    hover_bg: Option<Hsla>,
    hover_ink: Option<Hsla>,
    /// Optional width cap for dynamic labels (machine names, paths). Without
    /// it a long label widens the whole flex row.
    max_width: Option<f32>,
    on_click: Option<ClickHandler>,
}

impl Button {
    pub fn new(id: impl Into<ElementId>, label: impl Into<SharedString>) -> Self {
        Button {
            id: id.into(),
            label: Some(label.into()),
            icon: None,
            style: ButtonStyle::Outlined,
            disabled: false,
            loading: false,
            key_hint: None,
            tooltip: None,
            hover_bg: None,
            hover_ink: None,
            max_width: None,
            on_click: None,
        }
    }

    pub fn icon_only(id: impl Into<ElementId>, icon: &'static str) -> Self {
        Button {
            label: None,
            icon: Some(icon),
            style: ButtonStyle::Ghost,
            ..Button::new(id, "")
        }
    }

    pub fn icon(mut self, icon: &'static str) -> Self {
        self.icon = Some(icon);
        self
    }

    pub fn style(mut self, style: ButtonStyle) -> Self {
        self.style = style;
        self
    }

    pub fn disabled(mut self, disabled: bool) -> Self {
        self.disabled = disabled;
        self
    }

    pub fn loading(mut self, loading: bool) -> Self {
        self.loading = loading;
        self
    }

    /// Cap the button width; the label then ellipsises instead of widening
    /// its row. Use together with `.tooltip(full_text)` for long values.
    pub fn max_w(mut self, width: Pixels) -> Self {
        self.max_width = Some(f32::from(width));
        self
    }

    pub fn key_hint(mut self, hint: impl Into<SharedString>) -> Self {
        self.key_hint = Some(keys(&hint.into()).into());
        self
    }

    pub fn tooltip(mut self, text: impl Into<SharedString>) -> Self {
        self.tooltip = Some(text.into());
        self
    }

    /// Override the hover surface (and optionally the label colour) for this
    /// button only; every other button keeps its style's default hover.
    pub fn hover_bg(mut self, color: Hsla) -> Self {
        self.hover_bg = Some(color);
        self
    }

    pub fn hover_ink(mut self, color: Hsla) -> Self {
        self.hover_ink = Some(color);
        self
    }

    pub fn on_click(
        mut self,
        handler: impl Fn(&ClickEvent, &mut Window, &mut App) + 'static,
    ) -> Self {
        self.on_click = Some(Box::new(handler));
        self
    }
}

impl RenderOnce for Button {
    fn render(self, _: &mut Window, cx: &mut App) -> impl IntoElement {
        let theme = cx.theme();
        let icon_only = self.label.is_none();
        // A TUI look: "[ Label ]" in the button's color, nothing behind it.
        let tui = square();
        let (bg, hover, fg, border) = match (self.style, tui) {
            (ButtonStyle::Primary, false) => (
                theme.accent,
                theme.accent.opacity(0.85),
                theme.accent_text,
                None,
            ),
            (ButtonStyle::Outlined, false) => (
                theme.element,
                theme.element_hover,
                theme.text,
                Some(theme.border_variant),
            ),
            (ButtonStyle::Ghost, false) => (
                gpui::transparent_black(),
                theme.ghost_hover,
                theme.text_muted,
                None,
            ),
            (ButtonStyle::Danger, false) => (
                gpui::transparent_black(),
                theme.error.opacity(0.14),
                theme.error,
                None,
            ),
            (ButtonStyle::Primary, true) => (
                gpui::transparent_black(),
                theme.accent.opacity(0.16),
                theme.accent,
                None,
            ),
            (ButtonStyle::Outlined, true) => (
                gpui::transparent_black(),
                theme.ghost_hover,
                theme.text,
                None,
            ),
            (ButtonStyle::Ghost, true) => (
                gpui::transparent_black(),
                theme.ghost_hover,
                theme.text_muted,
                None,
            ),
            (ButtonStyle::Danger, true) => (
                gpui::transparent_black(),
                theme.error.opacity(0.14),
                theme.error,
                None,
            ),
        };
        let disabled = self.disabled || self.loading;
        let hover = self.hover_bg.unwrap_or(hover);
        let hover_ink = self.hover_ink.unwrap_or(fg);
        let mut el = div()
            .id(self.id.clone())
            .focusable()
            .tab_stop(!disabled)
            .focus(|s| s.border_2().border_color(theme.border_focused))
            .flex()
            .flex_none()
            .min_w(px(0.))
            .items_center()
            .justify_center()
            .gap(px(8.))
            .h(px(36.))
            .when_some(self.max_width, |d, w| d.max_w(px(w)).overflow_hidden())
            .when(icon_only, |d| d.w(px(36.)))
            .when(!icon_only, |d| d.px(px(if tui { 3. } else { 12. })))
            .rounded(corner(8.))
            .bg(bg)
            .text_color(fg)
            .text_size(px(14.))
            .font_weight(FontWeight::MEDIUM)
            .when_some(border, |d, b| d.border_1().border_color(b))
            .when(disabled, |d| d.opacity(0.5))
            .when(!disabled, |d| d.cursor_pointer())
            // One hover style per element (GPUI checks in debug builds).
            .when(!disabled, |d| d.hover(move |s| s.bg(hover).text_color(hover_ink)));
        if self.loading {
            el = el.child(spinner(
                ElementId::Name(format!("{}-spin", self.id).into()),
                13.,
                fg,
            ));
        } else if let Some(i) = self.icon.filter(|_| icon_only || !tui) {
            // Icons carry their own color, except on filled and danger buttons.
            let color = match self.style {
                ButtonStyle::Outlined | ButtonStyle::Ghost => tint(&theme, i).unwrap_or(fg),
                ButtonStyle::Primary | ButtonStyle::Danger => fg,
            };
            el = el.child(icon(i, if icon_only { 15. } else { 13. }, color));
        }
        if let Some(label) = self.label {
            let text = if tui {
                SharedString::from(format!("[ {label} ]"))
            } else {
                label
            };
            el = el.child(div().min_w(px(0.)).truncate().child(text));
        }
        if let Some(hint) = self.key_hint {
            el = el.child(
                div()
                    .text_size(px(10.5))
                    .font_family(mono_font())
                    .text_color(if self.style == ButtonStyle::Primary {
                        fg.opacity(0.75)
                    } else {
                        theme.text_placeholder
                    })
                    .child(hint),
            );
        }
        if let Some(tip) = self.tooltip {
            el = el.tooltip(move |window, cx| Tooltip::view(tip.clone(), window, cx));
        }
        // A press is the button's alone: it doesn't drag the window or select a row behind it.
        el = el.on_mouse_down(gpui::MouseButton::Left, |_, _, cx| cx.stop_propagation());
        if let (Some(handler), false) = (self.on_click, disabled) {
            el = el.on_click(move |e, w, cx| {
                cx.stop_propagation();
                handler(e, w, cx)
            });
        }
        el
    }
}

pub struct Tooltip {
    text: SharedString,
}

impl Tooltip {
    pub fn view(text: SharedString, _: &mut Window, cx: &mut App) -> AnyView {
        let text = keys(&text).into();
        cx.new(|_| Tooltip { text }).into()
    }
}

impl Render for Tooltip {
    fn render(&mut self, _: &mut Window, cx: &mut gpui::Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        div().pl(px(8.)).pt(px(10.)).child(
            div()
                .px(px(8.))
                .py(px(4.))
                .rounded(corner(6.))
                .bg(theme.elevated)
                .border_1()
                .border_color(theme.border)
                .when(!square(), |d| d.shadow_md())
                .text_size(px(12.))
                .text_color(theme.text)
                .child(self.text.clone()),
        )
    }
}

/// A checkbox row; `on_toggle` receives the new value.
pub fn checkbox(
    theme: &Theme,
    id: impl Into<ElementId>,
    checked: bool,
    text: impl Into<SharedString>,
    on_toggle: impl Fn(&bool, &mut Window, &mut App) + 'static,
) -> impl IntoElement {
    checkbox_row(theme, checked, text)
        .id(id)
        .on_click(move |_, w, cx| on_toggle(&!checked, w, cx))
}

/// The checkbox visuals without a baked-in handler, so a view can attach its
/// own `cx.listener` that needs `&mut Root` rather than just `&mut App`.
/// One style for the whole app: a visible outline when off, an accent fill
/// with a *contrasting* check icon when on. Tables use 20px, form rows 15px.
/// Hand-rolled checkboxes used the default text colour for the tick, which
/// disappeared against the accent background.
pub fn checkbox_box(theme: &Theme, checked: bool, size: f32) -> Div {
    div()
        .size(px(size))
        .flex()
        .flex_none()
        .items_center()
        .justify_center()
        .rounded(corner(4.))
        .border_1()
        .border_color(if checked { theme.accent } else { theme.border })
        .bg(if checked { theme.accent } else { theme.canvas })
        .when(checked, |d| {
            d.child(icon("check", size * 0.7, theme.accent_text))
        })
}

pub fn checkbox_row(theme: &Theme, checked: bool, text: impl Into<SharedString>) -> Div {
    div()
        .flex()
        .items_center()
        .gap(px(8.))
        .cursor_pointer()
        .text_size(px(12.5))
        .text_color(theme.text)
        .child(checkbox_box(theme, checked, 15.))
        .child(div().min_w(px(0.)).truncate().child(text.into()))
}

/// An on/off switch: state is shown by the knob's position, not a check mark.
/// Returns a plain `Div` so the caller can attach its own id and listener.
pub fn switch(
    theme: &Theme,
    on: bool,
    state_label: impl Into<SharedString>,
) -> Div {
    div()
        .flex()
        .items_center()
        .gap(px(8.))
        .cursor_pointer()
        .child(
            div()
                .relative()
                .flex_none()
                .w(px(36.))
                .h(px(20.))
                .rounded(corner(10.))
                .bg(if on { theme.accent } else { theme.border_variant })
                .child(
                    div()
                        .absolute()
                        .top(px(3.))
                        .left(px(if on { 19. } else { 3. }))
                        .size(px(14.))
                        .rounded(corner(7.))
                        .bg(if on { theme.accent_text } else { theme.text }),
                ),
        )
        .child(
            div()
                .text_size(px(12.5))
                .text_color(if on { theme.text } else { theme.text_muted })
                .child(state_label.into()),
        )
}

// ---------------------------------------------------------------------------
// Code / log text. One renderer for the whole app: Fira Code, restrained
// semantic colours, and long unbroken tokens split into wrapping pieces so a
// path, digest or URL can never widen its container.

#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub enum CodeKind {
    #[default]
    Plain,
    Command,
    Json,
    Log,
}

/// Restrained semantic colours: enough to read structure, never a rainbow.
fn code_color(raw: &str, kind: CodeKind, t: &Theme) -> Hsla {
    let tok = raw.trim_matches(|c: char| {
        !c.is_alphanumeric() && !matches!(c, '-' | '_' | '.' | '/' | ':' | '=')
    });
    let low = tok.to_lowercase();
    if tok.is_empty() {
        return t.text_muted;
    }
    match kind {
        CodeKind::Plain => t.text_muted,
        CodeKind::Command => {
            if low == "kbox" {
                t.accent
            } else if tok == "--" {
                t.text_placeholder
            } else if tok.starts_with('-') {
                t.warning
            } else if matches!(
                low.as_str(),
                "run" | "create" | "build" | "pull" | "push" | "start" | "stop" | "restart"
                    | "rm" | "kill" | "exec" | "logs" | "inspect" | "ps" | "images" | "compose"
                    | "snapshot" | "network" | "volume" | "pool" | "config" | "up" | "down"
                    | "status" | "history" | "prune" | "update" | "attach" | "port-forward"
                    | "container-update" | "login" | "logout" | "tag" | "save" | "load"
                    | "import" | "export" | "commit" | "diff" | "cp" | "top" | "wait" | "rename"
                    | "system-prune" | "image-prune" | "image-inspect" | "port" | "shell"
                    | "monitor" | "scale-api" | "unpause" | "pause" | "rmi" | "stats" | "events"
                    | "version" | "info" | "df" | "restore" | "ls" | "connect"
                    | "disconnect" | "install" | "list"
            ) {
                t.accent2
            } else if tok.starts_with('"') || tok.starts_with('\'') {
                t.success
            } else if tok.contains('/') || tok.contains(':') {
                t.success
            } else if tok.chars().next().is_some_and(|c| c.is_ascii_digit()) {
                t.info
            } else {
                t.text
            }
        }
        CodeKind::Json => {
            if tok.starts_with('"') && tok.ends_with(':') {
                t.accent
            } else if tok.starts_with('"') {
                t.success
            } else if matches!(low.as_str(), "true" | "false" | "null") {
                t.error
            } else if tok.chars().any(|c| c.is_ascii_digit()) {
                t.info
            } else if matches!(tok, "{" | "}" | "[" | "]" | "," | ":") {
                t.text_placeholder
            } else {
                t.text
            }
        }
        CodeKind::Log => {
            if low.contains("error") || low.contains("failed") || low.contains("fatal") {
                t.error
            } else if low.contains("warn") {
                t.warning
            } else if low.contains("ok") || low.contains("done") || low.contains("ready")
                || low.contains("success") || low.contains("cached")
            {
                t.success
            } else if tok.starts_with('[') {
                t.accent
            } else if tok.contains(':') && tok.chars().next().is_some_and(|c| c.is_ascii_digit()) {
                t.text_muted
            } else {
                t.text
            }
        }
    }
}

/// One line of highlighted code (shared by runtime, GitHub, logs). Long lines wrap inside the container instead
/// of spilling out of it: indentation is kept as one non-breaking run, and
/// very long tokens (paths, digests, URLs) are split so they can wrap too.
pub fn code_line(theme: &Theme, line: &str, kind: CodeKind) -> AnyElement {
    let indent_len = line.len() - line.trim_start_matches([' ', '\t']).len();
    let (indent, rest) = line.split_at(indent_len);
    let mut spans: Vec<AnyElement> = Vec::new();
    let push = |spans: &mut Vec<AnyElement>, raw: &str, color: Hsla| {
        let rendered = raw.replace('\t', "\u{a0}\u{a0}").replace(' ', "\u{a0}");
        let chars: Vec<char> = rendered.chars().collect();
        for piece in chars.chunks(32) {
            spans.push(
                div().child(SharedString::from(piece.iter().collect::<String>()))
                    .font_family(arc::mono())
                    .text_size(px(arc::TEXT_XS))
                    .text_color(color)
                    .into_any_element(),
            );
        }
    };
    if !indent.is_empty() {
        push(&mut spans, indent, theme.text_placeholder);
    }
    for chunk in rest.split_inclusive(' ') {
        push(&mut spans, chunk, code_color(chunk.trim(), kind, theme));
    }
    div()
        .w_full()
        .min_w(px(0.))
        .flex()
        .flex_wrap()
        .children(spans)
        .into_any_element()
}

/// Wrapped lines for a bounded code/log panel. Long content is capped so the
/// element tree stays cheap, and the cap is always disclosed instead of
/// silently dropping lines.
pub fn code_lines(
    theme: &Theme,
    content: &str,
    kind: CodeKind,
    max_lines: usize,
) -> Vec<AnyElement> {
    let all: Vec<&str> = content.lines().collect();
    let shown = all.len().min(max_lines.max(1));
    let mut lines: Vec<AnyElement> = all[..shown]
        .iter()
        .map(|line| code_line(theme, line, kind))
        .collect();
    if all.len() > shown {
        lines.push(
            div()
                .w_full()
                .min_w(px(0.))
                .text_size(px(arc::TEXT_XS))
                .text_color(theme.text_placeholder)
                .child(format!("… 另有 {} 行未显示", all.len() - shown))
                .into_any_element(),
        );
    }
    lines
}

/// The standard code/log surface: bounded, wrapping, Fira Code.
pub fn log_block(
    theme: &Theme,
    content: &str,
    empty: &'static str,
    kind: CodeKind,
) -> AnyElement {
    let mut lines = code_lines(theme, content, kind, 500);
    if lines.is_empty() {
        lines.push(code_line(theme, empty, CodeKind::Plain));
    }
    div()
        .w_full()
        .min_w(px(0.))
        .overflow_hidden()
        .p(px(12.))
        .rounded(corner(8.))
        .bg(theme.element)
        .flex()
        .flex_col()
        .gap(px(2.))
        .children(lines)
        .into_any_element()
}

/// Items in explicit rows of `per_row`. GPUI measures a wrapping flex row
/// inside an auto-width column as one long line, so what follows overlaps it.
pub fn rows_of(items: Vec<gpui::AnyElement>, per_row: usize, gap: f32) -> Div {
    let mut rows = Vec::new();
    let mut iter = items.into_iter().peekable();
    while iter.peek().is_some() {
        let row: Vec<gpui::AnyElement> = iter.by_ref().take(per_row.max(1)).collect();
        // Bounded rows keep long option names from widening the dialog.
        rows.push(
            div()
                .flex()
                .min_w(px(0.))
                .overflow_hidden()
                .gap(px(gap))
                .children(row),
        );
    }
    div().flex().flex_col().min_w(px(0.)).gap(px(gap)).children(rows)
}

#[cfg(test)]
mod registry_tests {
    use super::*;

    /// The `_ => bot` arm is a fallback, not a valid look for a known agent.
    #[test]
    fn every_known_agent_has_its_own_look() {
        for kind in crate::fleet::sessions::AGENTS {
            assert_ne!(
                agent_look(kind.id).0,
                "bot",
                "{} 缺少品牌图标与配色",
                kind.id
            );
        }
    }

    /// An SVG on disk is not enough: `assets.rs` compiles the icons into the
    /// binary, so a new agent's icon must also be listed in the `icons!` macro.
    #[test]
    fn every_agent_icon_is_bundled() {
        use gpui::AssetSource;
        let assets = crate::ui::assets::Assets;
        for kind in crate::fleet::sessions::AGENTS {
            if kind.command.is_empty() {
                continue; // the plain shell reuses the terminal icon
            }
            let path = format!("icons/{}.svg", agent_look(kind.id).0);
            assert!(
                assets.load(&path).ok().flatten().is_some(),
                "{} 的图标 {path} 没有登记到 assets.rs 的 icons! 清单",
                kind.id
            );
        }
    }

    /// Sidebar pages and the build detail pane reference icons by name at
    /// runtime; an SVG on disk that isn't in `icons!` renders as an empty box.
    #[test]
    fn every_runtime_icon_is_bundled() {
        use gpui::AssetSource;
        let assets = crate::ui::assets::Assets;
        for page in crate::ui::runtime::RuntimePage::ALL {
            let path = format!("icons/{}.svg", page.icon());
            assert!(
                assets.load(&path).ok().flatten().is_some(),
                "{path} 没有登记到 assets.rs 的 icons! 清单"
            );
        }
        // Used only inside the build detail pane, not by a sidebar page.
        for name in [
            "hammer",
            "clock",
            "info",
            "layers",
            "box",
            "folder",
            "scroll-text",
        ] {
            let path = format!("icons/{name}.svg");
            assert!(
                assets.load(&path).ok().flatten().is_some(),
                "{path} 没有登记到 assets.rs 的 icons! 清单"
            );
        }
    }
}

#[cfg(test)]
mod text_tests {
    use super::clip;

    #[test]
    fn clip_keeps_short_values_untouched() {
        assert_eq!(clip("alpine:3.20", 34), "alpine:3.20");
    }

    #[test]
    fn clip_preserves_the_discriminating_prefix() {
        let long = "workspace/kmp/staged/aster-sec-smoke-88864-1793177361/v0.1-agent";
        let out = clip(long, 34);
        assert!(out.ends_with('…'));
        assert!(out.starts_with("workspace/kmp/staged/aster-sec"));
        assert!(out.chars().count() < long.chars().count());
    }

    #[test]
    fn clip_counts_cjk_as_two_units() {
        let out = clip("构建历史一二三四五六七八九十", 12);
        assert!(out.ends_with('…'));
        assert!(out.chars().count() <= 7);
    }
}
