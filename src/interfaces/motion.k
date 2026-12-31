// KStudio Interfaces Layer: KUI Critically Damped Spring Motion Engine.
// Mirrors KUI/foundation/motion.k & KUI/engine/motion.k:
//   instant (80ms, omega=65.45), snappy (120ms, omega=43.63),
//   smooth (220ms, omega=23.80), morph (280ms, omega=18.70).
// Zero overshoot, frame-rate independent 60/120/240Hz, deterministic 0% CPU at rest.

namespace kense_motion;

import std;
import math;
import kgpui;
import kui;

// Exact KUI duration -> omega mapping: omega = 5.236 / visual_seconds
const OMEGA_INSTANT: f32 = 65.45; // 80ms  (KUI instant: press compression / instant snap)
const OMEGA_SNAPPY:  f32 = 43.63; // 120ms (KUI snappy: hover / segmented pill / popover)
const OMEGA_FAST:    f32 = 32.72; // 160ms (toast exit / crossfade)
const OMEGA_SMOOTH:  f32 = 23.80; // 220ms (KUI smooth: sidebar collapse/expand / tabs)
const OMEGA_MORPH:   f32 = 18.70; // 280ms (KUI morph: bottom panel / modal / sheet)
const OMEGA_CALM:    f32 = 13.09; // 400ms (gentle settle)

struct PanelSlide {
    tr:          kgpui::Transition = kgpui::Transition { .. },
    initialized: bool              = false,
}

// Kense Website Reversible Frozen-Viewport Theme Reveal Wipe (380ms, cubic-bezier(0.22, 1, 0.36, 1))
struct ThemeWipe {
    active:    bool = false,
    from_dark: bool = false, // frozen in GPU texture
    to_dark:   bool = false, // rendered live underneath
    intent:    bool = false, // latest user target (supports mid-flight reversal)
    reversing: bool = false,
    progress:  f32  = 0.0,   // linear [0.0, 1.0]
    last_ms:   i64  = 0,
}

// Agents <-> IDE Directional Spatial Slide + Crossfade (240ms, cubic-bezier(0.22, 1, 0.36, 1))
struct ModeMorph {
    active:   bool = false,
    dir:      f32  = 1.0, // +1.0 = Agents -> IDE (glide left out), -1.0 = IDE -> Agents (glide right out)
    progress: f32  = 0.0,
    last_ms:  i64  = 0,
}

struct MotionEngine {
    now_ms:           i64               = 0,
    reduced:          bool              = false,
    animating:        bool              = false,

    // Toast with exit text retention (160ms smooth exit fade)
    toast:            kgpui::Transition = kgpui::Transition { .. },
    last_toast:       u8[..160]         = "",

    // Anchored overlays (user menu, more menu, manage menu, settings modal, update popover, command palette)
    user_menu:        PanelSlide        = PanelSlide { .. },
    more_menu:        PanelSlide        = PanelSlide { .. },
    manage_menu:      PanelSlide        = PanelSlide { .. },
    settings_modal:   PanelSlide        = PanelSlide { .. },
    update_pop:       PanelSlide        = PanelSlide { .. },
    palette:          PanelSlide        = PanelSlide { .. },
    mode_pill:        PanelSlide        = PanelSlide { .. },
    mode_tip:         PanelSlide        = PanelSlide { .. },
    last_mode_tip:    i32               = 0,

    // Smooth KUI collapsible sidebars, hover-peek drawers & panels (220ms smooth / 280ms morph)
    agents_sidebar:   PanelSlide        = PanelSlide { .. },
    agents_peek:      PanelSlide        = PanelSlide { .. },
    ide_sidebar:      PanelSlide        = PanelSlide { .. },
    ide_peek:         PanelSlide        = PanelSlide { .. },
    ide_right_panel:  PanelSlide        = PanelSlide { .. },
    ide_bottom_panel: PanelSlide        = PanelSlide { .. },

    // KUI Segmented Control pill glide (Cloud <-> Local) & Kense Website Theme Reveal Wipe
    target_pill:      PanelSlide        = PanelSlide { .. },
    theme_blend:      PanelSlide        = PanelSlide { .. },
    theme_animating:  bool              = false,
    theme_wipe:       ThemeWipe         = ThemeWipe { .. },
    mode_morph:       ModeMorph         = ModeMorph { .. },

    // Screen/mode subtle crossfade
    last_screen_key:  i32               = -1,
    screen_slide:     kgpui::Slide      = kgpui::Slide { from: 1.0, velocity: 0.0, at: -2000 },

    // Shared 300ms warm tooltip state (KUI tooltip.k warmth window: 250ms cold, 0ms warm across siblings)
    warm_tip_eid:     u64               = 0,
    warm_tip_label:   u8[..96]          = "",
    warm_tip_x:       f32               = 0.0,
    warm_tip_y:       f32               = 0.0,
    warm_tip_side:    i32               = 0, // 0=bottom, 1=right, 2=top
    warm_tip_enter:   i64               = 0,
    warm_tip_last_on: i64               = -2000,
    warm_tip_seen:    bool              = false,
    warm_tip_dismissed: bool            = false,
    warm_tip_tr:      PanelSlide        = PanelSlide { .. },

    // Unified context menu & find widget open springs
    ctx_menu_tr:      PanelSlide        = PanelSlide { .. },
    find_widget_tr:   PanelSlide        = PanelSlide { .. },
    debug_bar_tr:     PanelSlide        = PanelSlide { .. },
}

var engine = MotionEngine { .. };

fn reset() {
    engine = MotionEngine { .. };
}

fn clamp01(v: f32) -> f32 {
    if v < 0.0 { return 0.0; }
    if v > 1.0 { return 1.0; }
    return v;
}

fn reduce_frame_motion(preference: bool, slow: bool) -> bool
    ensures always: !preference || result
    ensures delayed: !slow || result
    ensures animated: preference || slow || !result
{
    return preference || slow;
}

fn begin_frame(now_ms: i64, reduced: bool) {
    engine.now_ms = now_ms;
    engine.reduced = reduced;
    engine.animating = false;
    engine.theme_animating = false;
    engine.warm_tip_seen = false;
    kui::theme_global_mut().reduced_motion = reduced;
}

// A presentation taking longer than the blink period can keep the entire
// editor busy while idle. Paint a steady caret in reduced motion and use
// exactly the same phase to decide when the event loop needs another frame.
fn caret_phase(focused: bool, steady: bool, even: bool) -> i64
    ensures inactive: (result == -1) == !focused
    ensures visible: (result == 0) == (focused && (steady || even))
    ensures hidden: (result == 1) == (focused && !steady && !even)
    ensures bounded: result >= -1 && result <= 1
{
    if !focused { return -1; }
    if steady || even { return 0; }
    return 1;
}

fn caret_visible(now_ms: i64) -> bool {
    return caret_phase(true, engine.reduced, (now_ms / 520) % 2 == 0) == 0;
}

fn is_animating() -> bool {
    return engine.animating;
}

fn is_theme_animating() -> bool {
    return engine.theme_animating;
}

fn sample_panel_slide(ps: PanelSlide&, open: bool, omega: f32) -> f32 {
    if !ps.initialized || engine.reduced {
        ps.initialized = true;
        ps.tr.target = open;
        ps.tr.slide = kgpui::Slide { from: if open { 1.0 } else { 0.0 }, velocity: 0.0, at: engine.now_ms - 2000 };
        return if open { 1.0 } else { 0.0 };
    }
    if ps.tr.target != open {
        kgpui::retarget(ps.tr, open, omega, engine.now_ms, false);
    }
    let s = kgpui::transition_sample(ps.tr, omega, engine.now_ms, false);
    if s.active { engine.animating = true; }
    return clamp01(s.value);
}

fn sample_transition(tr: kgpui::Transition&, open: bool, omega: f32) -> f32 {
    if engine.reduced {
        tr.target = open;
        tr.slide = kgpui::Slide { from: if open { 1.0 } else { 0.0 }, velocity: 0.0, at: engine.now_ms - 2000 };
        return if open { 1.0 } else { 0.0 };
    }
    if tr.target != open {
        kgpui::retarget(tr, open, omega, engine.now_ms, false);
    }
    let s = kgpui::transition_sample(tr, omega, engine.now_ms, false);
    if s.active { engine.animating = true; }
    return clamp01(s.value);
}

// Smooth toast alpha + retained text during KUI 160ms exit fade
fn sample_toast(active_text: const u8[:], visible: bool) -> f32, const u8[:] {
    if visible && active_text.len > 0 {
        engine.last_toast.clear();
        let n = if active_text.len > 160 { 160 } else { active_text.len };
        engine.last_toast.append(active_text[0..n]);
    }
    let alpha = sample_transition(engine.toast, visible && active_text.len > 0, OMEGA_FAST);
    if alpha <= 0.01 {
        engine.last_toast.clear();
        return 0.0, "";
    }
    return alpha, engine.last_toast[..];
}

// Smooth KUI collapsible panel & Devin-style hover-peek progress in [0.0, 1.0]
fn sample_agents_sidebar(open: bool) -> f32 {
    return sample_panel_slide(engine.agents_sidebar, open, OMEGA_SMOOTH);
}

fn sample_agents_peek(open: bool) -> f32 {
    return sample_panel_slide(engine.agents_peek, open, OMEGA_SMOOTH);
}

fn sample_ide_sidebar(open: bool) -> f32 {
    return sample_panel_slide(engine.ide_sidebar, open, OMEGA_SMOOTH);
}

fn sample_ide_peek(open: bool) -> f32 {
    return sample_panel_slide(engine.ide_peek, open, OMEGA_SMOOTH);
}

fn sample_ide_right_panel(open: bool) -> f32 {
    return sample_panel_slide(engine.ide_right_panel, open, OMEGA_SMOOTH);
}

fn sample_bottom_panel(open: bool) -> f32 {
    return sample_panel_slide(engine.ide_bottom_panel, open, OMEGA_MORPH);
}

// Smooth KUI 2-icon mode switcher pill slide (0.0 = Agents, 1.0 = IDE)
fn sample_mode_pill(is_ide: bool) -> f32 {
    return sample_panel_slide(engine.mode_pill, is_ide, OMEGA_SNAPPY);
}

// Smooth KUI hover tooltip fade with retained target index (1 = Agents, 2 = IDE)
fn sample_mode_tooltip(hovered_idx: i32) -> f32, i32 {
    if hovered_idx != 0 {
        engine.last_mode_tip = hovered_idx;
    }
    let alpha = sample_panel_slide(engine.mode_tip, hovered_idx != 0, OMEGA_SNAPPY);
    if alpha <= 0.01 {
        engine.last_mode_tip = 0;
        return 0.0, 0;
    }
    return alpha, engine.last_mode_tip;
}

fn sample_user_menu(open: bool) -> f32 {
    return sample_panel_slide(engine.user_menu, open, OMEGA_SNAPPY);
}

fn sample_more_menu(open: bool) -> f32 {
    return sample_panel_slide(engine.more_menu, open, OMEGA_SNAPPY);
}

fn sample_manage_menu(open: bool) -> f32 {
    return sample_panel_slide(engine.manage_menu, open, OMEGA_SNAPPY);
}

fn sample_settings_modal(open: bool) -> f32 {
    return sample_panel_slide(engine.settings_modal, open, OMEGA_SNAPPY);
}

fn sample_popover(key: i32) -> f32 {
    return sample_panel_slide(engine.update_pop, key != 0, OMEGA_SNAPPY);
}

fn sample_palette(open: bool) -> f32 {
    return sample_panel_slide(engine.palette, open, OMEGA_SNAPPY);
}

// Smooth KUI segmented control slider (0.0 = Cloud, 1.0 = Local)
fn sample_target_pill(is_local: bool) -> f32 {
    return sample_panel_slide(engine.target_pill, is_local, OMEGA_SNAPPY);
}

// Exact cubic-bezier(0.22, 1.0, 0.36, 1.0) matching Kense website revealSurface()
fn cubic_bezier_reveal(u_in: f32) -> f32 {
    let u = clamp01(u_in);
    if u <= 0.0 { return 0.0; }
    if u >= 1.0 { return 1.0; }
    // x(s) = 3*(1-s)^2*s*0.22 + 3*(1-s)*s^2*0.36 + s^3
    // y(s) = 1 - (1-s)^3  (since P1.y == 1.0 && P2.y == 1.0)
    var s: f32 = u;
    for _ in 6 {
        let inv = 1.0 - s;
        let x = 3.0 * inv * inv * s * 0.22 + 3.0 * inv * s * s * 0.36 + s * s * s;
        let dx = 3.0 * inv * inv * 0.22 + 6.0 * inv * s * (0.36 - 0.22) + 3.0 * s * s * (1.0 - 0.36);
        if abs(dx) < 0.0001 { break; }
        s = clamp01(s - (x - u) / dx);
    }
    let inv = 1.0 - s;
    return clamp01(1.0 - inv * inv * inv);
}

// Start or reverse the Kense-website-style 380ms frozen-viewport horizontal reveal wipe.
// Returns true if the caller should capture the current frame into the frozen GPU texture.
fn trigger_theme_wipe(from_dark: bool, to_dark: bool, now_ms: i64, reduced: bool) -> bool {
    if reduced {
        engine.theme_wipe = ThemeWipe { .. };
        return false;
    }
    if engine.theme_wipe.active {
        engine.theme_wipe.intent = to_dark;
        engine.theme_wipe.reversing = to_dark == engine.theme_wipe.from_dark;
        engine.theme_wipe.last_ms = now_ms;
        return false; // Reuse existing frozen texture for seamless reversal!
    }
    engine.theme_wipe = ThemeWipe {
        active: true,
        from_dark: from_dark,
        to_dark: to_dark,
        intent: to_dark,
        reversing: false,
        progress: 0.0,
        last_ms: now_ms,
    };
    return true;
}

// Software presentation can take longer than the entire transition. A
// nonnegative monotonic interval is safe to subtract even at i64::MAX.
fn theme_elapsed_ms(previous_ms: i64, now_ms: i64) -> i64
    ensures duration: result >= 0 && result <= 380
    ensures invalid: (previous_ms >= 0 && now_ms > previous_ms) || result == 0
    ensures finished: previous_ms < 0 || now_ms <= previous_ms || now_ms - previous_ms < 380 || result == 380
    ensures partial: previous_ms < 0 || now_ms <= previous_ms || now_ms - previous_ms >= 380 || result == now_ms - previous_ms
{
    if previous_ms < 0 || now_ms <= previous_ms { return 0; }
    let elapsed_ms = now_ms - previous_ms;
    if elapsed_ms >= 380 { return 380; }
    return elapsed_ms;
}

// Advance active wipe by elapsed monotonic ms (380ms exact duration).
// Returns eased reveal edge in [0.0, 1.0], or -1.0 when no wipe is active.
fn step_theme_wipe(now_ms: i64) -> f32 {
    if !engine.theme_wipe.active { return -1.0; }
    let dt_ms = theme_elapsed_ms(engine.theme_wipe.last_ms, now_ms);
    if now_ms > engine.theme_wipe.last_ms { engine.theme_wipe.last_ms = now_ms; }
    let delta: f32 = dt_ms / 380.0;
    if engine.theme_wipe.reversing {
        engine.theme_wipe.progress -= delta;
        if engine.theme_wipe.progress <= 0.0 {
            engine.theme_wipe.active = false;
            engine.theme_wipe.progress = 0.0;
            return -1.0;
        }
    } else {
        engine.theme_wipe.progress += delta;
        if engine.theme_wipe.progress >= 1.0 {
            engine.theme_wipe.active = false;
            engine.theme_wipe.progress = 1.0;
            return -1.0;
        }
    }
    engine.animating = true;
    engine.theme_animating = true;
    return cubic_bezier_reveal(engine.theme_wipe.progress);
}

fn settle_theme_wipe() {
    engine.theme_wipe.active = false;
}

fn is_theme_wipe_active() -> bool {
    return engine.theme_wipe.active;
}

// Start a 240ms GPU-composited Agents <-> IDE directional spatial slide + crisp crossfade
fn trigger_mode_morph(from_mode: i32, to_mode: i32, now_ms: i64, reduced: bool) -> bool {
    if reduced || from_mode == to_mode {
        engine.mode_morph = ModeMorph { .. };
        return false;
    }
    engine.theme_wipe.active = false;
    engine.mode_morph = ModeMorph {
        active: true,
        dir: if to_mode > from_mode { 1.0 } else { -1.0 },
        progress: 0.0,
        last_ms: now_ms,
    };
    return true;
}

fn step_mode_morph(now_ms: i64) -> f32 {
    if !engine.mode_morph.active { return -1.0; }
    var dt_ms = now_ms - engine.mode_morph.last_ms;
    if dt_ms < 0 { dt_ms = 0; }
    if dt_ms > 48 { dt_ms = 48; }
    engine.mode_morph.last_ms = now_ms;
    engine.mode_morph.progress += dt_ms / 240.0;
    if engine.mode_morph.progress >= 1.0 {
        engine.mode_morph.active = false;
        engine.mode_morph.progress = 1.0;
        return -1.0;
    }
    engine.animating = true;
    return cubic_bezier_reveal(engine.mode_morph.progress);
}

fn settle_mode_morph() {
    engine.mode_morph.active = false;
}

fn is_mode_morph_active() -> bool {
    return engine.mode_morph.active;
}

fn mode_morph_dir() -> f32 {
    return engine.mode_morph.dir;
}

// Which theme should be rendered on the live layer underneath the frozen curtain.
fn theme_wipe_live_dark(fallback_dark: bool) -> bool {
    if engine.theme_wipe.active {
        return engine.theme_wipe.to_dark;
    }
    return fallback_dark;
}

// Sweep direction: +1.0 = Left -> Right (Light -> Dark), -1.0 = Right -> Left (Dark -> Light).
fn theme_wipe_dir() -> f32 {
    if engine.theme_wipe.to_dark { return 1.0; }
    return -1.0;
}

// Smooth KUI Light <-> Dark color morph (fallback when reduced or headless)
fn sample_theme_blend(dark: bool) -> f32 {
    let was_anim = engine.animating;
    engine.animating = false;
    let t = sample_panel_slide(engine.theme_blend, dark, OMEGA_SMOOTH);
    if engine.animating {
        engine.theme_animating = true;
    }
    engine.animating = was_anim || engine.animating;
    return t;
}

// A new window has no previous screen to blend with. Start at full opacity
// and only animate an actual transition between two live screens.
fn should_fade_in(previous: i32, current: i32, reduced: bool) -> bool
    ensures first_draw: previous >= 0 || !result
    ensures unchanged: previous != current || !result
    ensures immediate: !reduced || !result
    ensures transition: previous < 0 || previous == current || reduced || result
{
    return previous >= 0 && previous != current && !reduced;
}

fn sample_screen_enter(screen_key: i32) -> f32 {
    if engine.reduced || screen_key != engine.last_screen_key {
        let animate = should_fade_in(engine.last_screen_key, screen_key, engine.reduced);
        engine.last_screen_key = screen_key;
        engine.screen_slide = kgpui::Slide { from: if animate { 0.0 } else { 1.0 }, velocity: 0.0, at: engine.now_ms };
        if !animate { return 1.0; }
    }
    let s = kgpui::sample(engine.screen_slide, 1.0, OMEGA_FAST, engine.now_ms);
    if s.active { engine.animating = true; }
    return clamp01(s.value);
}

// --- KUI + KGPUI Micro-Motion Core Primitives ---

// 1. Tactile press compression scale (outer hit box fixed, inner face shrinks 0.96..0.985 on active press)
fn press_scale(ui: kui_ui::Ui&, eid: u64, icon_only: bool = false, wide: bool = false) -> f32 {
    let down = kui::pro_phase(ui, kui_ui::eid_child(eid, "prs"), ui.mouse_down_left && ui.is_hovered(eid), 0.08, 0.12);
    let depth: f32 = if icon_only { 0.04 } else if wide { 0.015 } else { 0.03 };
    return 1.0 - down * depth;
}

// 2. Smooth hover/focus-visible reveal opacity for inline row actions (close `x`, stage/discard, split/kill)
fn hover_reveal_opacity(ui: kui_ui::Ui&, eid: u64, visible: bool) -> f32 {
    return kui::pro_snappy(ui, kui_ui::eid_child(eid, "hrev"), visible);
}

// 3. Tactile row depression (KUI command_menu.k: 1.25px vertical press nudge + subtle 5-6% flash)
fn tactile_row(ui: kui_ui::Ui&, eid: u64, dark: bool, inner: kui_ui::El) -> kui_ui::El {
    let amt = kui::pro_phase(ui, kui_ui::eid_child(eid, "trow"), ui.mouse_down_left && ui.is_hovered(eid), 0.08, 0.12);
    if amt <= 0.005 { return inner; }
    let flash = if dark { kgpui::white().with_alpha(0.06 * amt) } else { kgpui::black().with_alpha(0.05 * amt) };
    return kui_ui::div(ui).w_full().relative().top(1.25 * amt).bg(flash).rounded(6.0).child(inner);
}

// 4. Staggered menu/palette row entrance (24ms stagger across first 5 rows, 160ms ease)
fn stagger_row_enter(open_ms: i64, idx: i64) -> f32 {
    if engine.reduced { return 1.0; }
    let age_ms = engine.now_ms - open_ms;
    if age_ms < 0 { return 1.0; }
    let capped_i = if idx > 5 { 5 } else if idx < 0 { 0 } else { idx };
    let start_ms = capped_i * 24;
    if age_ms <= start_ms { engine.animating = true; return 0.0; }
    let u: f32 = (age_ms - start_ms) / 160.0;
    if u < 1.0 { engine.animating = true; return cubic_bezier_reveal(u); }
    return 1.0;
}

// A click consumes the tooltip until the pointer exits this control.
fn tooltip_dismissed(same: bool, dismissed: bool, clicked: bool) -> bool
    ensures click: !clicked || result
    ensures keep: !(same && dismissed) || result
    ensures fresh: clicked || (same && dismissed) || !result
{
    return clicked || (same && dismissed);
}

// 5. Shared 300ms warm tooltip registration (250ms cold delay, 0ms instant when moving across sibling icons!)
fn register_warm_tooltip(ui: const kui_ui::Ui&, anchor_eid: u64, label: const u8[:], side: i32 = 0) {
    if !ui.is_hovered(anchor_eid) || label.len == 0 { return; }
    let b = ui.bounds_of(anchor_eid);
    if b.size.width < 1.0 || b.size.height < 1.0 { return; }
    engine.warm_tip_seen = true;
    engine.warm_tip_dismissed = tooltip_dismissed(engine.warm_tip_eid == anchor_eid, engine.warm_tip_dismissed, ui.was_clicked(anchor_eid));
    if engine.warm_tip_eid != anchor_eid {
        engine.warm_tip_eid = anchor_eid;
        engine.warm_tip_enter = engine.now_ms;
    }
    engine.warm_tip_label.clear();
    let n = if label.len > 96 { 96 } else { label.len };
    engine.warm_tip_label.append(label[0..n]);
    engine.warm_tip_side = side;
    if side == 1 {
        engine.warm_tip_x = b.origin.x + b.size.width + 8.0;
        engine.warm_tip_y = b.origin.y + b.size.height * 0.5 - 13.0;
    } else if side == 2 {
        engine.warm_tip_x = b.origin.x;
        engine.warm_tip_y = b.origin.y - 32.0;
    } else {
        engine.warm_tip_x = b.origin.x + b.size.width * 0.5;
        engine.warm_tip_y = b.origin.y + b.size.height + 6.0;
    }
}

fn sample_warm_tooltip() -> f32, const u8[:], f32, f32, i32 {
    var should_show = false;
    if engine.warm_tip_seen && !engine.warm_tip_dismissed {
        let is_warm = (engine.now_ms - engine.warm_tip_last_on) <= 300;
        let delay: i64 = if is_warm || engine.reduced { 0 } else { 250 };
        if (engine.now_ms - engine.warm_tip_enter) >= delay {
            should_show = true;
            engine.warm_tip_last_on = engine.now_ms;
        } else {
            engine.animating = true; // wake when cold delay finishes
        }
    } else if !engine.warm_tip_seen {
        engine.warm_tip_eid = 0;
        engine.warm_tip_dismissed = false;
    }
    let alpha = sample_panel_slide(engine.warm_tip_tr, should_show, if should_show { OMEGA_SNAPPY } else { OMEGA_INSTANT });
    if alpha <= 0.01 || engine.warm_tip_label.len == 0 {
        return 0.0, "", 0.0, 0.0, 0;
    }
    return alpha, engine.warm_tip_label[..], engine.warm_tip_x, engine.warm_tip_y, engine.warm_tip_side;
}

fn sample_ctx_menu(open: bool) -> f32 {
    return sample_panel_slide(engine.ctx_menu_tr, open, if open { OMEGA_SNAPPY } else { OMEGA_INSTANT });
}

fn sample_find_widget(open: bool) -> f32 {
    return sample_panel_slide(engine.find_widget_tr, open, OMEGA_SMOOTH);
}

fn sample_debug_bar(open: bool) -> f32 {
    return sample_panel_slide(engine.debug_bar_tr, open, OMEGA_SNAPPY);
}

// 6. KUI Tactile Capsule Switch (280ms thumb glide + 3.5px press stretch + 220ms Oklab track morph)
fn kui_switch(
    ui: kui_ui::Ui&,
    eid: u64,
    checked: bool,
    on_bg: kgpui::Hsla,
    off_bg: kgpui::Hsla,
    thumb_bg: kgpui::Hsla,
    border_col: kgpui::Hsla,
) -> kui_ui::El {
    let pos = kui::pro_phase(ui, kui_ui::eid_child(eid, "swp"), checked, 0.28, 0.28);
    let prs = kui::pro_phase(ui, kui_ui::eid_child(eid, "swd"), ui.mouse_down_left && ui.is_hovered(eid), 0.08, 0.14);
    let track_bg = kui::oklab_mix(off_bg, on_bg, pos);
    let stretch: f32 = 3.5 * prs;
    let thumb_w: f32 = 16.0 + stretch;
    let travel: f32 = 16.0 - stretch;
    let left_x: f32 = 2.0 + pos * travel;
    kui_ui::div(ui)
        .id_u64(eid).w(36.0).h(20.0).rounded_full().relative().cursor_pointer()
        .bg(track_bg).border_1().border_color(if checked { on_bg } else { border_col })
        .focus_ring(on_bg)
        .child(
            kui_ui::div(ui)
                .absolute().top(1.0).left(left_x).w(thumb_w).h(16.0).rounded_full()
                .bg(thumb_bg).shadow_sm()
        )
}
