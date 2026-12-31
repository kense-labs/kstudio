// KStudio Interfaces Layer: Dual Light (Default) & Dark Visual Design System,
// KUI-Inspired Animated Overlays & Shared Brand Components.

namespace kense_theme;

import src.domain.release_info;
import std;
import kgpui;
import kui;
import src.domain.syntax_lexer;
import src.infrastructure.ext_theme_loader;
import src.infrastructure.file_icons;
import src.infrastructure.installed_icons;
import src.infrastructure.language_packs;
import src.infrastructure.material_images;
import src.application.app_controller;
import src.domain.workspace;
import src.interfaces.motion;

struct KensePalette {
    // Surfaces aligned 1:1 with Rust KStudio (`2026-light.json` + `theme.rs::kense_accents`)
    bg_deep:          kgpui::Hsla = kui_ui::rgb(0xF0F1F2),
    bg_shell:         kgpui::Hsla = kui_ui::rgb(0xF0F1F2),
    bg_canvas:        kgpui::Hsla = kui_ui::rgb(0xFFFFFF),
    bg_editor_card:   kgpui::Hsla = kui_ui::rgb(0xFFFFFF),
    bg_card_pane:     kgpui::Hsla = kui_ui::rgb(0xFAFAFD),
    bg_tab_bar:       kgpui::Hsla = kui_ui::rgb(0xFAFAFD),
    bg_chrome:        kgpui::Hsla = kui_ui::rgb(0xFAFAFD),
    bg_rail:          kgpui::Hsla = kui_ui::rgb(0xFAFAFD),
    bg_panel:         kgpui::Hsla = kui_ui::rgb(0xFAFAFD),
    bg_card:          kgpui::Hsla = kui_ui::rgb(0xFFFFFF),
    bg_composer:      kgpui::Hsla = kui_ui::rgb(0xF7F7FA),
    bg_composer_in:   kgpui::Hsla = kui_ui::rgb(0xFFFFFF),
    bg_hover:         kgpui::Hsla = kui_ui::rgb(0xECEEF2),
    bg_active:        kgpui::Hsla = kui_ui::rgb(0xE2E5EC),
    tab_connected_bg: kgpui::Hsla = kui_ui::rgb(0xFFFFFF),
    status_debug_bg:  kgpui::Hsla = kui_ui::rgb(0x4D60FD),
    status_nofold_bg: kgpui::Hsla = kui_ui::rgb(0xF0F0F3),

    // Hairline borders (`2026-light.json`: #F0F1F2 / #E4E5E6 / #D8D8D8)
    border:         kgpui::Hsla = kui_ui::rgb(0xE4E5E6),
    border_strong:  kgpui::Hsla = kui_ui::rgb(0xD8D8D8),
    border_focus:   kgpui::Hsla = kui_ui::rgb(0x4D60FD),

    // Text hierarchy (`2026-light.json`: #202020 / #606060 / #707070 / #999999)
    ink:            kgpui::Hsla = kui_ui::rgb(0x202020),
    ink_secondary:  kgpui::Hsla = kui_ui::rgb(0x606060),
    ink_muted:      kgpui::Hsla = kui_ui::rgb(0x707070),
    ink_faint:      kgpui::Hsla = kui_ui::rgb(0x999999),

    // Brand & semantic accents (`kense_accents`: #4D60FD brand, #4051DC hover, #3949CB link; `2026-light.json` git/diag)
    brand_blue:     kgpui::Hsla = kui_ui::rgb(0x4D60FD),
    link_blue:      kgpui::Hsla = kui_ui::rgb(0x3949CB),
    action_blue:    kgpui::Hsla = kui_ui::rgb(0x4D60FD),
    action_blue_h:  kgpui::Hsla = kui_ui::rgb(0x4051DC),
    cyan_avatar:    kgpui::Hsla = kui_ui::rgb(0x0598BC),
    purple_avatar:  kgpui::Hsla = kui_ui::rgb(0x8250DF),
    green:          kgpui::Hsla = kui_ui::rgb(0x587C0C),
    amber:          kgpui::Hsla = kui_ui::rgb(0xB69500),
    red:            kgpui::Hsla = kui_ui::rgb(0xAD0707),
    white:          kgpui::Hsla = kui_ui::rgb(0xFFFFFF),
    black:          kgpui::Hsla = kui_ui::rgb(0x121314),

    // Smoothly interpolated theme-adaptive controls
    cta_bg:         kgpui::Hsla = kui_ui::rgb(0x202020),
    cta_bg_hover:   kgpui::Hsla = kui_ui::rgb(0x383838),
    cta_ink:        kgpui::Hsla = kui_ui::rgb(0xFFFFFF),
    pill_active:    kgpui::Hsla = kui_ui::rgb(0xFFFFFF),
    kbd_bg:         kgpui::Hsla = kui_ui::rgb(0xF0F0F3),
    send_idle_bg:   kgpui::Hsla = kui_ui::rgb(0x999999),
    send_idle_fg:   kgpui::Hsla = kui_ui::rgb(0xFFFFFF),

    dark_t:         f32         = 0.0,
    is_dark:        bool        = false,
}

var g_dark_mode:    bool = false;
var g_theme_t:      f32  = -1.0;
var g_palette:      KensePalette = KensePalette { .. };
var g_custom_theme: ext_theme_loader::LoadedColorTheme = ext_theme_loader::LoadedColorTheme { .. };

fn apply_custom_overrides(p: KensePalette&, ct: const ext_theme_loader::LoadedColorTheme&) {
    if !ct.valid { return; }
    if ct.editor_bg >= 0 {
        let eb = kui_ui::rgb(ct.editor_bg as u32);
        p.bg_canvas = eb;
        p.bg_editor_card = eb;
        p.tab_connected_bg = eb;
    }
    if ct.sidebar_bg >= 0 {
        let sb = kui_ui::rgb(ct.sidebar_bg as u32);
        p.bg_card_pane = sb;
        p.bg_panel = sb;
        p.bg_shell = sb;
    }
    if ct.activitybar_bg >= 0 { p.bg_rail = kui_ui::rgb(ct.activitybar_bg as u32); }
    if ct.titlebar_bg >= 0 { p.bg_chrome = kui_ui::rgb(ct.titlebar_bg as u32); }
    if ct.input_bg >= 0 { p.bg_composer_in = kui_ui::rgb(ct.input_bg as u32); p.bg_card = kui_ui::rgb(ct.input_bg as u32); }
    if ct.border_col >= 0 { p.border = kui_ui::rgb(ct.border_col as u32); p.border_strong = kui_ui::rgb(ct.border_col as u32); }
    if ct.hover_bg >= 0 { p.bg_hover = kui_ui::rgb(ct.hover_bg as u32); }
    if ct.selection_bg >= 0 { p.bg_active = kui_ui::rgb(ct.selection_bg as u32); }
    if ct.editor_fg >= 0 { p.ink = kui_ui::rgb(ct.editor_fg as u32); }
    if ct.sidebar_fg >= 0 { p.ink_secondary = kui_ui::rgb(ct.sidebar_fg as u32); }
    if ct.accent_col >= 0 { p.brand_blue = kui_ui::rgb(ct.accent_col as u32); p.link_blue = kui_ui::rgb(ct.accent_col as u32); p.action_blue = kui_ui::rgb(ct.accent_col as u32); }
}

fn set_custom_theme(ct: const ext_theme_loader::LoadedColorTheme&) {
    g_custom_theme = ct;
    g_theme_t = -1.0;
    if ct.valid {
        g_dark_mode = ct.is_dark;
        g_palette = if ct.is_dark { dark_palette() } else { light_palette() };
        apply_custom_overrides(g_palette, ct);
    }
}

fn clear_custom_theme() {
    g_custom_theme = ext_theme_loader::LoadedColorTheme { .. };
    g_theme_t = -1.0;
    g_palette = if g_dark_mode { dark_palette() } else { light_palette() };
}

fn has_custom_theme() -> bool { return g_custom_theme.valid; }
fn custom_theme_label() -> const u8[:] { return g_custom_theme.label[..]; }

fn custom_token_color(kind: i32) -> kgpui::Hsla, bool {
    if !g_custom_theme.valid { return kui_ui::rgb(0), false; }
    var col: i32 = -1;
    if kind == syntax_lexer::TOK_COMMENT { col = g_custom_theme.tok_comment; }
    else if kind == syntax_lexer::TOK_KEYWORD { col = g_custom_theme.tok_keyword; }
    else if kind == syntax_lexer::TOK_TYPE { col = g_custom_theme.tok_type; }
    else if kind == syntax_lexer::TOK_STRING { col = g_custom_theme.tok_string; }
    else if kind == syntax_lexer::TOK_NUMBER { col = g_custom_theme.tok_number; }
    else if kind == syntax_lexer::TOK_FUNCTION { col = g_custom_theme.tok_function; }
    else if kind == syntax_lexer::TOK_ATTR { col = g_custom_theme.tok_attr; }
    else { col = g_custom_theme.tok_plain; }
    if col >= 0 { return kui_ui::rgb(col as u32), true; }
    return kui_ui::rgb(0), false;
}

fn light_palette() -> KensePalette {
    KensePalette { dark_t: 0.0, is_dark: false, .. }
}

fn dark_palette() -> KensePalette {
    // Rust KStudio v0.3.32 uses VS Code Dark Modern for the IDE shell.
    KensePalette {
        bg_deep:          kui_ui::rgb(0x181818),
        bg_shell:         kui_ui::rgb(0x181818),
        bg_canvas:        kui_ui::rgb(0x1F1F1F),
        bg_editor_card:   kui_ui::rgb(0x1F1F1F),
        bg_card_pane:     kui_ui::rgb(0x181818),
        bg_tab_bar:       kui_ui::rgb(0x2B2B2B),
        bg_chrome:        kui_ui::rgb(0x181818),
        bg_rail:          kui_ui::rgb(0x181818),
        bg_panel:         kui_ui::rgb(0x181818),
        bg_card:          kui_ui::rgb(0x2B2B2B),
        bg_composer:      kui_ui::rgb(0x202020),
        bg_composer_in:   kui_ui::rgb(0x313131),
        bg_hover:         kui_ui::rgb(0x2B2B2B),
        bg_active:        kui_ui::rgb(0x333333),
        tab_connected_bg: kui_ui::rgb(0x1F1F1F),
        status_debug_bg:  kui_ui::rgb(0x0078D4),
        status_nofold_bg: kui_ui::rgb(0x1F1F1F),
        border:           kui_ui::rgb(0x2B2B2B),
        border_strong:    kui_ui::rgb(0x3C3C3C),
        border_focus:     kui_ui::rgb(0x0078D4),
        ink:            kui_ui::rgb(0xCCCCCC),
        ink_secondary:  kui_ui::rgb(0xCCCCCC),
        ink_muted:      kui_ui::rgb(0x9D9D9D),
        ink_faint:      kui_ui::rgb(0x6E7681),
        brand_blue:     kui_ui::rgb(0x0078D4),
        link_blue:      kui_ui::rgb(0x4DAAFC),
        action_blue:    kui_ui::rgb(0x0078D4),
        action_blue_h:  kui_ui::rgb(0x026EC1),
        cyan_avatar:    kui_ui::rgb(0x11A8CD),
        purple_avatar:  kui_ui::rgb(0xD2A8FF),
        green:          kui_ui::rgb(0x73C991),
        amber:          kui_ui::rgb(0xE5BA7D),
        red:            kui_ui::rgb(0xF48771),
        white:          kui_ui::rgb(0xFCFCFC),
        black:          kui_ui::rgb(0x1F1F1F),
        cta_bg:         kui_ui::rgb(0xEDEDED),
        cta_bg_hover:   kui_ui::rgb(0xD8D8D8),
        cta_ink:        kui_ui::rgb(0x1F1F1F),
        pill_active:    kui_ui::rgb(0x2C2D2E),
        kbd_bg:         kui_ui::rgb(0x313131),
        send_idle_bg:   kui_ui::rgb(0x6E717D),
        send_idle_fg:   kui_ui::rgb(0x1F1F1F),
        dark_t:         1.0,
        is_dark:        true,
    }
}

fn set_theme_blend(t_in: f32) {
    let t = if t_in < 0.0 { 0.0 } else if t_in > 1.0 { 1.0 } else { t_in };
    if g_theme_t >= 0.0 && abs(t - g_theme_t) < 0.0005 {
        return;
    }
    g_theme_t = t;
    g_dark_mode = t >= 0.5;
    if t <= 0.002 {
        g_palette = light_palette();
        if g_custom_theme.valid && !g_custom_theme.is_dark { apply_custom_overrides(g_palette, g_custom_theme); }
        return;
    }
    if t >= 0.998 {
        g_palette = dark_palette();
        if g_custom_theme.valid && g_custom_theme.is_dark { apply_custom_overrides(g_palette, g_custom_theme); }
        return;
    }
    let lt = light_palette();
    let dk = dark_palette();
    g_palette = KensePalette {
        bg_deep:          kui_ui::mix_color(lt.bg_deep, dk.bg_deep, t),
        bg_shell:         kui_ui::mix_color(lt.bg_shell, dk.bg_shell, t),
        bg_canvas:        kui_ui::mix_color(lt.bg_canvas, dk.bg_canvas, t),
        bg_editor_card:   kui_ui::mix_color(lt.bg_editor_card, dk.bg_editor_card, t),
        bg_card_pane:     kui_ui::mix_color(lt.bg_card_pane, dk.bg_card_pane, t),
        bg_tab_bar:       kui_ui::mix_color(lt.bg_tab_bar, dk.bg_tab_bar, t),
        bg_chrome:        kui_ui::mix_color(lt.bg_chrome, dk.bg_chrome, t),
        bg_rail:          kui_ui::mix_color(lt.bg_rail, dk.bg_rail, t),
        bg_panel:         kui_ui::mix_color(lt.bg_panel, dk.bg_panel, t),
        bg_card:          kui_ui::mix_color(lt.bg_card, dk.bg_card, t),
        bg_composer:      kui_ui::mix_color(lt.bg_composer, dk.bg_composer, t),
        bg_composer_in:   kui_ui::mix_color(lt.bg_composer_in, dk.bg_composer_in, t),
        bg_hover:         kui_ui::mix_color(lt.bg_hover, dk.bg_hover, t),
        bg_active:        kui_ui::mix_color(lt.bg_active, dk.bg_active, t),
        tab_connected_bg: kui_ui::mix_color(lt.tab_connected_bg, dk.tab_connected_bg, t),
        status_debug_bg:  kui_ui::mix_color(lt.status_debug_bg, dk.status_debug_bg, t),
        status_nofold_bg: kui_ui::mix_color(lt.status_nofold_bg, dk.status_nofold_bg, t),
        border:         kui_ui::mix_color(lt.border, dk.border, t),
        border_strong:  kui_ui::mix_color(lt.border_strong, dk.border_strong, t),
        border_focus:   lt.border_focus,
        ink:            kui_ui::mix_color(lt.ink, dk.ink, t),
        ink_secondary:  kui_ui::mix_color(lt.ink_secondary, dk.ink_secondary, t),
        ink_muted:      kui_ui::mix_color(lt.ink_muted, dk.ink_muted, t),
        ink_faint:      kui_ui::mix_color(lt.ink_faint, dk.ink_faint, t),
        brand_blue:     lt.brand_blue,
        link_blue:      kui_ui::mix_color(lt.link_blue, dk.link_blue, t),
        action_blue:    kui_ui::mix_color(lt.action_blue, dk.action_blue, t),
        action_blue_h:  kui_ui::mix_color(lt.action_blue_h, dk.action_blue_h, t),
        cyan_avatar:    kui_ui::mix_color(lt.cyan_avatar, dk.cyan_avatar, t),
        purple_avatar:  kui_ui::mix_color(lt.purple_avatar, dk.purple_avatar, t),
        green:          kui_ui::mix_color(lt.green, dk.green, t),
        amber:          kui_ui::mix_color(lt.amber, dk.amber, t),
        red:            kui_ui::mix_color(lt.red, dk.red, t),
        white:          kui_ui::mix_color(lt.white, dk.white, t),
        black:          lt.black,
        cta_bg:         kui_ui::mix_color(lt.cta_bg, dk.cta_bg, t),
        cta_bg_hover:   kui_ui::mix_color(lt.cta_bg_hover, dk.cta_bg_hover, t),
        cta_ink:        kui_ui::mix_color(lt.cta_ink, dk.cta_ink, t),
        pill_active:    kui_ui::mix_color(lt.pill_active, dk.pill_active, t),
        kbd_bg:         kui_ui::mix_color(lt.kbd_bg, dk.kbd_bg, t),
        send_idle_bg:   kui_ui::mix_color(lt.send_idle_bg, dk.send_idle_bg, t),
        send_idle_fg:   kui_ui::mix_color(lt.send_idle_fg, dk.send_idle_fg, t),
        dark_t:         t,
        is_dark:        t >= 0.5,
    };
}

fn set_dark_mode(dark: bool) {
    set_theme_blend(if dark { 1.0 } else { 0.0 });
}

fn is_dark_mode() -> bool {
    return g_dark_mode;
}

fn palette() -> KensePalette {
    if g_theme_t < 0.0 {
        set_theme_blend(if g_dark_mode { 1.0 } else { 0.0 });
    }
    return g_palette;
}

fn tr(zh: bool, en: const u8[:], cn: const u8[:]) -> const u8[:] {
    if zh { return cn; }
    return language_packs::translate(en);
}

// The application tile keeps KWork's black background in both appearances.
fn kcode_app_tile(ui: kui_ui::Ui&, size_px: f32) -> kui_ui::El {
    kui_ui::div(ui)
        .size(size_px).flex_none().rounded(size_px * 0.225).bg(kui_ui::rgb(0x0B0B0F))
        .shadow_lg()
        .flex_row().items_center().justify_center()
        .child(kui::kense_mark(ui, size_px * 0.72, true))
}

// Theme-aware inline KStudio mark (dark ink on light surfaces, white ink on dark surfaces)
fn kense_inline_mark(ui: kui_ui::Ui&, size_px: f32) -> kui_ui::El {
    kui::kense_mark(ui, size_px, g_dark_mode)
}

// ActivityBar icon: crisp outline when inactive, solid filled silhouette when active
fn branch_icon(ui: kui_ui::Ui&, size_px: f32, color: kgpui::Hsla) -> kui_ui::El {
    let svg = "<circle cx=\"4.5\" cy=\"2.5\" r=\"2\" stroke=\"currentColor\" stroke-width=\"1\"></circle><circle cx=\"4.5\" cy=\"13.5\" r=\"2\" stroke=\"currentColor\" stroke-width=\"1\"></circle><circle cx=\"11.5\" cy=\"5.5\" r=\"2\" stroke=\"currentColor\" stroke-width=\"1\"></circle><path d=\"M4.5 4.5V11.5M4.5 11.5C4.5 7.5 11.5 11 11.5 7.5\" stroke=\"currentColor\" stroke-width=\"1\"></path>";
    return kui::pro_svg(ui, svg, size_px, 16.0, color);
}

fn activity_icon(ui: kui_ui::Ui&, icon: kui::ProIcon, size_px: f32, color: kgpui::Hsla, active: bool, cutout: kgpui::Hsla) -> kui_ui::El {
    if !active {
        if icon == kui::ProIcon.PageDoc {
            let pages = "<path d=\"M1.5 3V12Q1.5 15.5 5 15.5H11M5 0.5H9L13.5 5V12Q13.5 13.5 12 13.5H5Q3.5 13.5 3.5 12V2Q3.5 0.5 5 0.5ZM8.5 0.5V4Q8.5 5.5 10 5.5H13.5\" stroke=\"currentColor\" stroke-width=\"1\" stroke-linejoin=\"round\"></path>";
            return kui::pro_svg(ui, pages, size_px, 16.0, color);
        }
        if icon == kui::ProIcon.Search {
            let glass = "<circle cx=\"6.5\" cy=\"6.5\" r=\"5\" stroke=\"currentColor\" stroke-width=\"1\"></circle><path d=\"M10 10L14.5 14.5\" stroke=\"currentColor\" stroke-width=\"1\" stroke-linecap=\"round\"></path>";
            return kui::pro_svg(ui, glass, size_px, 16.0, color);
        }
        if icon == kui::ProIcon.GitBranch { return branch_icon(ui, size_px, color); }
        return kui::pro_icon(ui, icon, size_px, color);
    }
    var solid_svg: const u8[:] = "";
    var cut_svg:   const u8[:] = "";
    match icon {
        Home => {
            solid_svg = "<path d=\"M12 2.6L3.2 9.8C2.7 10.2 2.5 10.8 2.5 11.4V19C2.5 20.4 3.6 21.5 5 21.5H19C20.4 21.5 21.5 20.4 21.5 19V11.4C21.5 10.8 21.3 10.2 20.8 9.8L12 2.6Z\" fill=\"currentColor\"></path>";
            cut_svg = "<rect x=\"9.5\" y=\"14.2\" width=\"5\" height=\"7.3\" rx=\"1.2\" fill=\"currentColor\"></rect>";
        },
        Search => {
            solid_svg = "<circle cx=\"11\" cy=\"11\" r=\"7.6\" fill=\"currentColor\"></circle><path d=\"M16.5 16.5L21 21\" stroke=\"currentColor\" stroke-width=\"2.6\" stroke-linecap=\"round\"></path>";
            cut_svg = "<circle cx=\"11\" cy=\"11\" r=\"3.2\" fill=\"currentColor\"></circle>";
        },
        Sparkles => {
            solid_svg = "<path d=\"M15 2L15.7 4.6C16.2 6.5 17.5 7.8 19.4 8.3L22 9L19.4 9.7C17.5 10.2 16.2 11.5 15.7 13.4L15 16L14.3 13.4C13.8 11.5 12.5 10.2 10.6 9.7L8 9L10.6 8.3C12.5 7.8 13.8 6.5 14.3 4.6L15 2Z\" fill=\"currentColor\"></path><path d=\"M7 12L7.5 13.8C7.8 15.1 8.9 16.2 10.2 16.5L12 17L10.2 17.5C8.9 17.8 7.8 18.9 7.5 20.2L7 22L6.5 20.2C6.2 18.9 5.1 17.8 3.8 17.5L2 17L3.8 16.5C5.1 16.2 6.2 15.1 6.5 13.8L7 12Z\" fill=\"currentColor\"></path>";
        },
        Shield => {
            solid_svg = "<path d=\"M12 2.5L4.5 5.6V11.2C4.5 16.1 7.7 19.6 12 21.5C16.3 19.6 19.5 16.1 19.5 11.2V5.6L12 2.5Z\" fill=\"currentColor\"></path>";
            cut_svg = "<path d=\"M9 12.2L11.1 14.3L15.2 9.8\" stroke=\"currentColor\" stroke-width=\"2.2\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path>";
        },
        MoreHorizontal => {
            solid_svg = "<circle cx=\"5.5\" cy=\"12\" r=\"2.2\" fill=\"currentColor\"></circle><circle cx=\"12\" cy=\"12\" r=\"2.2\" fill=\"currentColor\"></circle><circle cx=\"18.5\" cy=\"12\" r=\"2.2\" fill=\"currentColor\"></circle>";
        },
        PageDoc => {
            solid_svg = "<path d=\"M4.5 4.5C4.5 3.1 5.6 2 7 2H13.5L19.5 8V19.5C19.5 20.9 18.4 22 17 22H7C5.6 22 4.5 20.9 4.5 19.5V4.5Z\" fill=\"currentColor\"></path>";
            cut_svg = "<path d=\"M13.2 2V8.2H19.5\" stroke=\"currentColor\" stroke-width=\"1.6\"></path><path d=\"M8.5 13H15.5M8.5 17H13\" stroke=\"currentColor\" stroke-width=\"1.9\" stroke-linecap=\"round\"></path>";
        },
        GitBranch => {
            solid_svg = "<circle cx=\"6\" cy=\"6\" r=\"3.1\" fill=\"currentColor\"></circle><circle cx=\"18\" cy=\"8\" r=\"3.1\" fill=\"currentColor\"></circle><circle cx=\"6\" cy=\"18\" r=\"3.1\" fill=\"currentColor\"></circle><path d=\"M6 8.5V15.5M18 10.5C18 14 14 15 6 15.5\" stroke=\"currentColor\" stroke-width=\"2.4\" stroke-linecap=\"round\"></path>";
        },
        Inbox => {
            solid_svg = "<rect x=\"2.5\" y=\"2.5\" width=\"19\" height=\"19\" rx=\"4.6\" fill=\"currentColor\"></rect>";
            cut_svg = "<path d=\"M2.5 13H7.4L9.2 16H14.8L16.6 13H21.5\" stroke=\"currentColor\" stroke-width=\"2.0\" stroke-linejoin=\"round\"></path>";
        },
        Terminal => {
            solid_svg = "<rect x=\"2\" y=\"3.8\" width=\"20\" height=\"16.4\" rx=\"4.2\" fill=\"currentColor\"></rect>";
            cut_svg = "<path d=\"M7 9.2L10 12L7 14.8M12.5 15.2H17\" stroke=\"currentColor\" stroke-width=\"2.0\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path>";
        },
        Bolt => {
            solid_svg = "<path d=\"M5.2 11.3L12.2 2.3C12.8 1.6 13.8 2.1 13.8 3.0V10.0H18.1C18.9 10.0 19.3 12.0 18.8 12.7L11.8 21.7C11.2 22.4 10.2 21.9 10.2 21.0V14.0H5.9C5.1 14.0 4.7 12.0 5.2 11.3Z\" fill=\"currentColor\"></path>";
        },
        Grid => {
            solid_svg = "<rect x=\"3\" y=\"3\" width=\"8\" height=\"8\" rx=\"2.4\" fill=\"currentColor\"></rect><rect x=\"13\" y=\"3\" width=\"8\" height=\"8\" rx=\"2.4\" fill=\"currentColor\"></rect><rect x=\"3\" y=\"13\" width=\"8\" height=\"8\" rx=\"2.4\" fill=\"currentColor\"></rect><rect x=\"13\" y=\"13\" width=\"8\" height=\"8\" rx=\"2.4\" fill=\"currentColor\"></rect>";
        },
        Code => {
            solid_svg = "<path d=\"M8.5 7L3.5 12L8.5 17M15.5 7L20.5 12L15.5 17M13.5 4.8L10.5 19.2\" stroke=\"currentColor\" stroke-width=\"2.4\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path>";
        },
        Settings => {
            solid_svg = "<circle cx=\"12\" cy=\"12\" r=\"7.5\" fill=\"currentColor\"></circle><path d=\"M12 2V5M12 19V22M2 12H5M19 12H22M4.9 4.9L7.1 7.1M16.9 16.9L19.1 19.1M4.9 19.1L7.1 16.9M16.9 7.1L19.1 4.9\" stroke=\"currentColor\" stroke-width=\"3.2\" stroke-linecap=\"round\"></path>";
            cut_svg = "<circle cx=\"12\" cy=\"12\" r=\"3.2\" fill=\"currentColor\"></circle>";
        },
        _ => {
            return kui::pro_icon(ui, icon, size_px, color);
        },
    }
    if cut_svg.len == 0 {
        return kui::pro_svg(ui, solid_svg, size_px, 24.0, color);
    }
    kui_ui::div(ui)
        .size(size_px).relative().flex_row().items_center().justify_center()
        .child(kui::pro_svg(ui, solid_svg, size_px, 24.0, color))
        .child(
            kui_ui::div(ui).absolute().inset_0().flex_row().items_center().justify_center()
                .child(kui::pro_svg(ui, cut_svg, size_px, 24.0, cutout))
        )
}

// Devin-aligned Agents ActivityBar custom icons (outline inactive / solid+cutout active)
fn devin_bot_icon(ui: kui_ui::Ui&, size_px: f32, color: kgpui::Hsla, active: bool, cutout: kgpui::Hsla) -> kui_ui::El {
    if !active {
        let outline = "<path d=\"M12 5V8M2.5 12.5V15M21.5 12.5V15M9.5 12.8V14.4M14.5 12.8V14.4\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-width=\"1.85\"></path><circle cx=\"12\" cy=\"4\" r=\"1.1\" fill=\"currentColor\"></circle><rect x=\"4.5\" y=\"8\" width=\"15\" height=\"11.5\" rx=\"3.8\" stroke=\"currentColor\" stroke-width=\"1.85\"></rect>";
        return kui::pro_svg(ui, outline, size_px, 24.0, color);
    }
    let solid = "<path d=\"M12 5V8M2.5 12.5V15M21.5 12.5V15\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-width=\"2.0\"></path><circle cx=\"12\" cy=\"4\" r=\"1.3\" fill=\"currentColor\"></circle><rect x=\"4.5\" y=\"8\" width=\"15\" height=\"11.5\" rx=\"3.8\" fill=\"currentColor\"></rect>";
    let cut = "<path d=\"M9.5 12.5V14.8M14.5 12.5V14.8\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-width=\"2.2\"></path>";
    kui_ui::div(ui)
        .size(size_px).relative().flex_row().items_center().justify_center()
        .child(kui::pro_svg(ui, solid, size_px, 24.0, color))
        .child(
            kui_ui::div(ui).absolute().inset_0().flex_row().items_center().justify_center()
                .child(kui::pro_svg(ui, cut, size_px, 24.0, cutout))
        )
}

fn devin_shield_icon(ui: kui_ui::Ui&, size_px: f32, color: kgpui::Hsla, active: bool, cutout: kgpui::Hsla) -> kui_ui::El {
    if !active {
        let outline = "<path d=\"M12 2.5L4.5 5.6V11.2C4.5 16.1 7.7 19.6 12 21.5C16.3 19.6 19.5 16.1 19.5 11.2V5.6L12 2.5Z\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-linejoin=\"round\" stroke-width=\"1.85\"></path><path d=\"M9 12.2L11.1 14.3L15.2 9.8\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-linejoin=\"round\" stroke-width=\"1.85\"></path>";
        return kui::pro_svg(ui, outline, size_px, 24.0, color);
    }
    return activity_icon(ui, kui::ProIcon.Shield, size_px, color, true, cutout);
}

fn devin_help_icon(ui: kui_ui::Ui&, size_px: f32, color: kgpui::Hsla) -> kui_ui::El {
    let svg = "<circle cx=\"12\" cy=\"12\" r=\"9\" stroke=\"currentColor\" stroke-width=\"1.8\"></circle><path d=\"M9.5 9.6C9.8 8.3 10.8 7.5 12 7.5C13.4 7.5 14.5 8.4 14.5 9.6C14.5 10.7 13.7 11.3 12.6 11.8C12.1 12.1 12 12.5 12 13.3\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-width=\"1.8\"></path><circle cx=\"12\" cy=\"16.4\" r=\"1.05\" fill=\"currentColor\"></circle>";
    kui::pro_svg(ui, svg, size_px, 24.0, color)
}

fn devin_shapes_icon(ui: kui_ui::Ui&, size_px: f32, color: kgpui::Hsla) -> kui_ui::El {
    // 2x2 Integrations grid: + (TL), O (TR), square (BL), x (BR)
    let svg = "<path d=\"M6.8 4.4V9.6M4.2 7H9.4M14.8 14.8L19.2 19.2M19.2 14.8L14.8 19.2\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-width=\"1.8\"></path><circle cx=\"17\" cy=\"7\" r=\"2.4\" stroke=\"currentColor\" stroke-width=\"1.8\"></circle><rect x=\"4.4\" y=\"14.6\" width=\"4.8\" height=\"4.8\" rx=\"1.0\" stroke=\"currentColor\" stroke-width=\"1.8\"></rect>";
    kui::pro_svg(ui, svg, size_px, 24.0, color)
}

fn devin_more_item_icon(ui: kui_ui::Ui&, kind: i32, size_px: f32, color: kgpui::Hsla) -> kui_ui::El {
    if kind == 0 {
        // Review (Git pull request / diff compare)
        let svg = "<circle cx=\"6.5\" cy=\"6\" r=\"2.1\" stroke=\"currentColor\" stroke-width=\"1.75\"></circle><circle cx=\"6.5\" cy=\"18\" r=\"2.1\" stroke=\"currentColor\" stroke-width=\"1.75\"></circle><circle cx=\"17.5\" cy=\"18\" r=\"2.1\" stroke=\"currentColor\" stroke-width=\"1.75\"></circle><path d=\"M6.5 8.2V15.8M13.5 6H15.5C16.6 6 17.5 6.9 17.5 8V15.8M15 4.2L13 6L15 7.8\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-linejoin=\"round\" stroke-width=\"1.75\"></path>";
        return kui::pro_svg(ui, svg, size_px, 24.0, color);
    } else if kind == 1 {
        // Automations (Counter-clockwise history clock)
        let svg = "<path d=\"M3.8 12C3.8 16.5 7.5 20.2 12 20.2C16.5 20.2 20.2 16.5 20.2 12C20.2 7.5 16.5 3.8 12 3.8C8.8 3.8 6.1 5.6 4.7 8.3M4.2 4.6V8.4H8M12 7.6V12L14.8 13.7\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-linejoin=\"round\" stroke-width=\"1.75\"></path>";
        return kui::pro_svg(ui, svg, size_px, 24.0, color);
    } else if kind == 2 {
        // Wiki (Open book)
        let svg = "<path d=\"M12 6.6C10.5 5.3 8.5 4.6 6 4.6H3.6V18.4H6.5C8.8 18.4 10.6 19 12 20.1C13.4 19 15.2 18.4 17.5 18.4H20.4V4.6H18C15.5 4.6 13.5 5.3 12 6.6ZM12 6.6V19.9\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-linejoin=\"round\" stroke-width=\"1.75\"></path>";
        return kui::pro_svg(ui, svg, size_px, 24.0, color);
    }
    // Apps (Globe)
    return kui::pro_icon(ui, kui::ProIcon.Globe, size_px, color);
}

// Codicon-aligned IDE ActivityBar icons (aligned 1:1 with kstudio-rust SideBarView)
fn ide_debug_icon(ui: kui_ui::Ui&, size_px: f32, color: kgpui::Hsla, active: bool, cutout: kgpui::Hsla) -> kui_ui::El {
    if !active {
        let svg = "<path d=\"M6 4.5L14.5 9.8L6 15.1V4.5Z\" stroke=\"currentColor\" stroke-linejoin=\"round\" stroke-width=\"1.8\"></path><circle cx=\"16.8\" cy=\"15.8\" r=\"3.6\" stroke=\"currentColor\" stroke-width=\"1.7\"></circle><path d=\"M16.8 11.2V12.2M16.8 19.4V20.5M12.4 15.8H13.2M20.4 15.8H21.4M13.8 13.2L14.5 13.8M19.1 17.8L19.8 18.5\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-width=\"1.55\"></path>";
        return kui::pro_svg(ui, svg, size_px, 24.0, color);
    }
    let solid = "<path d=\"M5.5 4.2L15.2 9.8L5.5 15.4V4.2Z\" fill=\"currentColor\"></path><circle cx=\"16.8\" cy=\"15.8\" r=\"4.0\" fill=\"currentColor\"></circle><path d=\"M16.8 11V12.2M16.8 19.4V20.8M12.2 15.8H13.2M20.4 15.8H21.6\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-width=\"1.7\"></path>";
    let cut = "<circle cx=\"16.8\" cy=\"15.8\" r=\"1.4\" fill=\"currentColor\"></circle>";
    kui_ui::div(ui)
        .size(size_px).relative().flex_row().items_center().justify_center()
        .child(kui::pro_svg(ui, solid, size_px, 24.0, color))
        .child(
            kui_ui::div(ui).absolute().inset_0().flex_row().items_center().justify_center()
                .child(kui::pro_svg(ui, cut, size_px, 24.0, cutout))
        )
}

fn ide_extensions_icon(ui: kui_ui::Ui&, size_px: f32, color: kgpui::Hsla, active: bool) -> kui_ui::El {
    if !active {
        let svg = "<path d=\"M3.5 4.5H12V12H3.5V4.5Z\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linejoin=\"round\"></path><path d=\"M12 4.5L17.2 2.5L21 6.2L16 11.2H12V4.5Z\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linejoin=\"round\"></path><path d=\"M3.5 12H20.5V18.3C20.5 20.1 19.1 21.5 17.3 21.5H6.7C4.9 21.5 3.5 20.1 3.5 18.3V12Z\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linejoin=\"round\"></path><path d=\"M12 12V21.5\" stroke=\"currentColor\" stroke-width=\"1.8\"></path>";
        return kui::pro_svg(ui, svg, size_px, 24.0, color);
    }
    let solid = "<rect x=\"3.2\" y=\"4.2\" width=\"7.4\" height=\"7.4\" rx=\"1.6\" fill=\"currentColor\"></rect><rect x=\"3.2\" y=\"13.6\" width=\"7.4\" height=\"7.4\" rx=\"1.6\" fill=\"currentColor\"></rect><rect x=\"12.6\" y=\"13.6\" width=\"7.4\" height=\"7.4\" rx=\"1.6\" fill=\"currentColor\"></rect><rect x=\"14.0\" y=\"2.8\" width=\"7.0\" height=\"7.0\" rx=\"1.6\" fill=\"currentColor\"></rect>";
    return kui::pro_svg(ui, solid, size_px, 24.0, color);
}

fn ide_testing_icon(ui: kui_ui::Ui&, size_px: f32, color: kgpui::Hsla, active: bool) -> kui_ui::El {
    if !active {
        let svg = "<path d=\"M9 3h6M10 3v5.4L4.8 18.2A2 2 0 0 0 6.5 21h11a2 2 0 0 0 1.7-2.8L14 8.4V3\" stroke=\"currentColor\" stroke-width=\"1.8\" stroke-linecap=\"round\" stroke-linejoin=\"round\" fill=\"none\"></path><path d=\"M7.4 15h9.2\" stroke=\"currentColor\" stroke-width=\"1.6\" stroke-linecap=\"round\"></path>";
        return kui::pro_svg(ui, svg, size_px, 24.0, color);
    }
    let solid = "<path d=\"M9 3h6\" stroke=\"currentColor\" stroke-width=\"2.0\" stroke-linecap=\"round\"></path><path d=\"M10 3v5.4L4.8 18.2A2 2 0 0 0 6.5 21h11a2 2 0 0 0 1.7-2.8L14 8.4V3z\" fill=\"currentColor\"></path>";
    return kui::pro_svg(ui, solid, size_px, 24.0, color);
}

fn ide_panel_toggle_icon(ui: kui_ui::Ui&, kind: i32, size_px: f32, color: kgpui::Hsla, active: bool) -> kui_ui::El {
    // 0 = Primary Left SideBar, 1 = Bottom Panel, 2 = Secondary Right SideBar
    let svg = if kind == 0 {
        if active {
            "<rect x=\"3\" y=\"4\" width=\"18\" height=\"16\" rx=\"2.4\" stroke=\"currentColor\" stroke-width=\"1.7\"></rect><rect x=\"3.5\" y=\"4.5\" width=\"6.2\" height=\"15\" rx=\"1.6\" fill=\"currentColor\"></rect>"
        } else {
            "<rect x=\"3\" y=\"4\" width=\"18\" height=\"16\" rx=\"2.4\" stroke=\"currentColor\" stroke-width=\"1.7\"></rect><path d=\"M9.5 4.5V19.5\" stroke=\"currentColor\" stroke-width=\"1.7\"></path>"
        }
    } else if kind == 1 {
        if active {
            "<rect x=\"3\" y=\"4\" width=\"18\" height=\"16\" rx=\"2.4\" stroke=\"currentColor\" stroke-width=\"1.7\"></rect><rect x=\"3.5\" y=\"13.8\" width=\"17\" height=\"5.7\" rx=\"1.4\" fill=\"currentColor\"></rect>"
        } else {
            "<rect x=\"3\" y=\"4\" width=\"18\" height=\"16\" rx=\"2.4\" stroke=\"currentColor\" stroke-width=\"1.7\"></rect><path d=\"M3.5 14H20.5\" stroke=\"currentColor\" stroke-width=\"1.7\"></path>"
        }
    } else {
        if active {
            "<rect x=\"3\" y=\"4\" width=\"18\" height=\"16\" rx=\"2.4\" stroke=\"currentColor\" stroke-width=\"1.7\"></rect><rect x=\"14.3\" y=\"4.5\" width=\"6.2\" height=\"15\" rx=\"1.6\" fill=\"currentColor\"></rect>"
        } else {
            "<rect x=\"3\" y=\"4\" width=\"18\" height=\"16\" rx=\"2.4\" stroke=\"currentColor\" stroke-width=\"1.7\"></rect><path d=\"M14.5 4.5V19.5\" stroke=\"currentColor\" stroke-width=\"1.7\"></path>"
        }
    };
    kui::pro_svg(ui, svg, size_px, 24.0, color)
}

// Crisp Sun / Moon SVG icons via KUI's pro_svg primitive
fn theme_icon(ui: kui_ui::Ui&, dark: bool, size_px: f32, color: kgpui::Hsla) -> kui_ui::El {
    let svg = if dark {
        "<circle cx=\"12\" cy=\"12\" r=\"4\" stroke=\"currentColor\" stroke-width=\"1.9\"></circle><path d=\"M12 2.5V5M12 19V21.5M4.93 4.93L6.7 6.7M17.3 17.3L19.07 19.07M2.5 12H5M19 12H21.5M4.93 19.07L6.7 17.3M17.3 6.7L19.07 4.93\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-width=\"1.9\"></path>"
    } else {
        "<path d=\"M20.5 14.5C19.3 15.1 18.0 15.4 16.6 15.4C12.2 15.4 8.6 11.8 8.6 7.4C8.6 6.0 8.9 4.7 9.5 3.5C6.0 4.6 3.5 7.9 3.5 11.8C3.5 16.6 7.4 20.5 12.2 20.5C16.1 20.5 19.4 18.0 20.5 14.5Z\" stroke=\"currentColor\" stroke-linecap=\"round\" stroke-linejoin=\"round\" stroke-width=\"1.9\"></path>"
    };
    kui::pro_svg(ui, svg, size_px, 24.0, color)
}

const THEME_BTN_ID: const u8[:] = "kense-theme-toggle-btn";

// One-click Light/Dark theme toggle button (Welcome screen top-right)
fn render_theme_toggle_btn(ui: kui_ui::Ui&, st: app_controller::AppState&, id_str: const u8[:] = THEME_BTN_ID) -> kui_ui::El {
    let p = palette();
    let eid = kui_ui::eid_hash(id_str);
    if ui.was_clicked(eid) {
        app_controller::toggle_theme(st, ui);
    }
    let hot = ui.is_hovered(eid);
    kui_ui::div(ui)
        .id_u64(eid).size(28.0).rounded(7.0).cursor_pointer()
        .bg(p.bg_card).hover_bg(p.bg_hover)
        .border_1().border_color(p.border)
        .flex_row().items_center().justify_center()
        .child(theme_icon(ui, st.dark, 14.5, if hot { p.ink } else { p.ink_secondary }))
}

fn rail_theme_icon(ui: kui_ui::Ui&, st: app_controller::AppState&, ink: kgpui::Hsla) -> kui_ui::El {
    let p = palette();
    let eid = kui_ui::eid_hash(THEME_BTN_ID);
    if ui.was_clicked(eid) { app_controller::toggle_theme(st, ui); }
    kense_motion::register_warm_tooltip(ui, eid, tr(st.zh, "Toggle Light / Dark Theme", "切换浅色 / 深色主题"), 1);
    let hot = ui.is_hovered(eid) || kense_motion::is_theme_wipe_active();
    let morph_t = kui::pro_phase(ui, kui_ui::eid_child(eid, "thmp"), st.dark, 0.26, 0.26);
    return kui::morph_mark_canvas(ui, kui::Glyph.Sun, kui::Glyph.Moon, morph_t, 0.0, 24.0,
        if hot { p.ink } else { ink }, p.brand_blue, p.bg_rail);
}

fn render_rail_theme_btn(ui: kui_ui::Ui&, st: app_controller::AppState&) -> kui_ui::El {
    let p = palette();
    kui_ui::div(ui).id_u64(kui_ui::eid_hash(THEME_BTN_ID)).size(36.0).rounded(8.0).cursor_pointer()
        .hover_bg(p.bg_hover).active_bg(p.bg_active).focus_ring(p.brand_blue)
        .flex_row().items_center().justify_center().child(rail_theme_icon(ui, st, p.ink_secondary))
}

// Select once per frame. Theme data is invalidated by extension discovery.
var g_file_icons_enabled: bool = true;

fn select_file_icons(enabled: bool, id: const u8[:]) {
    g_file_icons_enabled = enabled;
    installed_icons::select_theme(if enabled { id } else { "" });
    installed_icons::poll();
}

fn render_icon_pixels(ui: kui_ui::Ui&, rgba: const u8[:], size_px: f32) -> kui_ui::El {
    if rgba.len == 0 { return kui_ui::div(ui).hidden(); }
    let side = if size_px >= 12.0 { 16.0 } else { 14.0 };
    return kui_ui::raster_el(ui, side, side, 64, 64, rgba);
}

fn render_file_icon(ui: kui_ui::Ui&, filename: const u8[:], size_px: f32, p: KensePalette, foreground: kgpui::Hsla) -> kui_ui::El {
    if !g_file_icons_enabled { return kui_ui::div(ui).hidden(); }
    if installed_icons::active() {
        let id = file_icons::custom_file_id(filename, !p.is_dark);
        let rgba = installed_icons::pixels(id, kgpui::to_rgb(foreground).ink);
        if rgba.len > 0 { return render_icon_pixels(ui, rgba, size_px); }
    }
    return render_icon_pixels(ui, material_images::pixels(file_icons::file_id(filename, !p.is_dark)), size_px);
}

fn render_folder_icon(ui: kui_ui::Ui&, folder_name: const u8[:], expanded: bool, size_px: f32,
                      p: KensePalette, foreground: kgpui::Hsla, root: bool = false) -> kui_ui::El {
    if !g_file_icons_enabled { return kui_ui::div(ui).hidden(); }
    if installed_icons::active() {
        let id = file_icons::custom_folder_id(folder_name, expanded, !p.is_dark, root);
        let rgba = installed_icons::pixels(id, kgpui::to_rgb(foreground).ink);
        if rgba.len > 0 { return render_icon_pixels(ui, rgba, size_px); }
    }
    let id = file_icons::folder_id(folder_name, expanded, !p.is_dark, root);
    return render_icon_pixels(ui, material_images::pixels(id), size_px);
}

// Accurate UTF-8 display width estimate for tooltip centering (CJK 3-byte = ~12px, ASCII = ~6.8px)
fn est_tooltip_text_w(s: const u8[:]) -> f32 {
    var w: f32 = 0.0;
    var i: i64 = 0;
    while i < s.len {
        let b = s[i];
        if b < 0x80 {
            w += 6.8;
            i += 1;
        } else if b < 0xE0 {
            w += 8.0;
            i += 2;
        } else if b < 0xF0 {
            w += 12.0;
            i += 3;
        } else {
            w += 13.0;
            i += 4;
        }
    }
    return w;
}

// Shared warm floating tooltip overlay (250ms cold / 0ms warm across sibling icons, 3px lift).
// Automatically splits trailing `(Shortcut)` suffixes to render crisp macOS vector modifier glyphs!
fn render_warm_tooltip_overlay(ui: kui_ui::Ui&, lw: f32, lh: f32) -> kui_ui::El {
    let alpha, lbl, tx, ty, side = kense_motion::sample_warm_tooltip();
    if alpha <= 0.01 || lbl.len == 0 {
        return kui_ui::div(ui).hidden();
    }
    let p = palette();
    var main_lbl = lbl;
    var kbd_part: const u8[:] = "";
    let lp = find(lbl, " (");
    if lp > 0 && lbl[lbl.len - 1] == ')' && lbl.len > lp + 3 {
        main_lbl = lbl[0..lp];
        kbd_part = lbl[(lp + 2)..(lbl.len - 1)];
    }
    let est_w: f32 = max(48.0, est_tooltip_text_w(main_lbl) + (if kbd_part.len > 0 { 10.0 + est_tooltip_text_w(kbd_part) } else { 0.0 }) + 18.0);
    var px = if side == 1 { tx } else { tx - est_w * 0.5 };
    var py = ty;
    if px < 6.0 { px = 6.0; }
    if lw > est_w + 12.0 && px + est_w > lw - 6.0 { px = lw - est_w - 6.0; }
    if py < 6.0 { py = 6.0; }
    if lh > 34.0 && py + 28.0 > lh - 6.0 { py = lh - 34.0; }
    let lift: f32 = 3.0 * (1.0 - alpha);
    let tip_bg = kui_ui::mix_color(kui_ui::rgb(0x181B22), kui_ui::rgb(0x282B36), p.dark_t);
    var row = kui_ui::div(ui)
        .overlay().absolute().z_index(98).top(py - lift).left(px)
        .h(26.0).px_pad(9.0).rounded(6.0)
        .bg(tip_bg).border_1().border_color(p.border_strong.with_alpha(0.45))
        .shadow_md().opacity(alpha)
        .flex_row().items_center().justify_center().gap(6.0)
        .child(kui_ui::text_el(ui, main_lbl).text_size(11.5).font_medium().text_color(kui_ui::rgb(0xFFFFFF)).whitespace_nowrap());
    if kbd_part.len > 0 {
        row = row.child(kbd_inline_mac(ui, kbd_part, kui_ui::rgb(0xB8C0D4)));
    }
    return row;
}

// Crisp vector SVG macOS modifier symbols (zero font-fallback blanks or baseline drift!)
fn mac_mod_svg(ui: kui_ui::Ui&, tok: const u8[:], size_px: f32, col: kgpui::Hsla) -> kui_ui::El, bool {
    if tok == "Cmd" || tok == "⌘" {
        return kui::pro_svg(
            ui,
            "<path d=\"M18 3a3 3 0 0 0-3 3v12a3 3 0 0 0 3 3 3 3 0 0 0 3-3 3 3 0 0 0-3-3H6a3 3 0 0 0-3 3 3 3 0 0 0 3 3 3 3 0 0 0 3-3V6a3 3 0 0 0-3-3 3 3 0 0 0-3 3 3 3 0 0 0 3 3h12a3 3 0 0 0 3-3 3 3 0 0 0-3-3z\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2.0\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path>",
            size_px, 24.0, col,
        ), true;
    }
    if tok == "Shift" || tok == "⇧" {
        return kui::pro_svg(
            ui,
            "<path d=\"M12 4L4.5 13H9v6.5h6V13h4.5L12 4z\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2.0\" stroke-linejoin=\"round\"></path>",
            size_px, 24.0, col,
        ), true;
    }
    if tok == "Opt" || tok == "Alt" || tok == "⌥" {
        return kui::pro_svg(
            ui,
            "<path d=\"M3 6h5.5l7 12H21M14.5 6H21\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2.1\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path>",
            size_px, 24.0, col,
        ), true;
    }
    if tok == "Ctrl" || tok == "⌃" {
        return kui::pro_svg(
            ui,
            "<path d=\"M5.5 14.5L12 7.5l6.5 7\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2.2\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path>",
            size_px, 24.0, col,
        ), true;
    }
    if tok == "Del" || tok == "⌫" {
        return kui::pro_svg(
            ui,
            "<path d=\"M20.5 6H9.5L4 12l5.5 6h11a1.5 1.5 0 0 0 1.5-1.5v-9A1.5 1.5 0 0 0 20.5 6zM12 9.5l5 5M17 9.5l-5 5\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path>",
            size_px, 24.0, col,
        ), true;
    }
    if tok == "Ret" || tok == "↩" {
        return kui::pro_svg(
            ui,
            "<path d=\"M18.5 6v6a2 2 0 0 1-2 2H6.5M10 10.5L6.5 14 10 17.5\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2.0\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path>",
            size_px, 24.0, col,
        ), true;
    }
    return kui_ui::div(ui).hidden(), false;
}

// Styled macOS/IDE keycap pill (vector SVG for modifiers, crisp centered text for keys)
fn kbd_cap(ui: kui_ui::Ui&, label: const u8[:]) -> kui_ui::El {
    let p = palette();
    let ico, is_mod = mac_mod_svg(ui, label, 11.0, p.ink_secondary);
    kui_ui::div(ui)
        .h(20.0).min_w(20.0).px_pad(if is_mod { 4.0 } else { 5.5 }).rounded(4.5)
        .bg(p.kbd_bg)
        .border_1().border_color(p.border_strong)
        .flex_row().items_center().justify_center()
        .child(if is_mod { ico } else { kui_ui::text_el(ui, label).text_size(11.0).font_mono().font_medium().text_color(p.ink_secondary) })
}

// Separated macOS keycap chips (splits on ' ' or '+', e.g. "Shift+Cmd+P" -> [⇧] [⌘] [P])
fn kbd_caps_mac(ui: kui_ui::Ui&, chord: const u8[:]) -> kui_ui::El {
    var row = kui_ui::div(ui).flex_row().items_center().gap(3.0).flex_none();
    var pos: i64 = 0;
    while pos < chord.len {
        while pos < chord.len && (chord[pos] == ' ' || chord[pos] == '+') { pos += 1; }
        if pos >= chord.len { break; }
        var end = pos;
        while end < chord.len && chord[end] != ' ' && chord[end] != '+' { end += 1; }
        row = row.child(kbd_cap(ui, chord[pos..end]));
        pos = end;
    }
    return row;
}

// Inline compact macOS shortcut hint for menus & tooltips (splits on ' ' or '+', zero font clipping!)
fn kbd_inline_mac(ui: kui_ui::Ui&, chord: const u8[:], col: kgpui::Hsla) -> kui_ui::El {
    var row = kui_ui::div(ui).flex_row().items_center().gap(2.0).flex_none();
    var pos: i64 = 0;
    while pos < chord.len {
        while pos < chord.len && (chord[pos] == ' ' || chord[pos] == '+') { pos += 1; }
        if pos >= chord.len { break; }
        var end = pos;
        while end < chord.len && chord[end] != ' ' && chord[end] != '+' { end += 1; }
        let tok = chord[pos..end];
        if tok == "|" {
            row = row.child(kui_ui::div(ui).w(4.0).flex_none());
        } else {
            let ico, is_mod = mac_mod_svg(ui, tok, 11.0, col);
            if is_mod {
                row = row.child(ico);
            } else {
                row = row.child(kui_ui::text_el(ui, tok).text_size(11.0).font_mono().text_color(col).whitespace_nowrap());
            }
        }
        pos = end;
    }
    return row;
}

// Smooth exit-retaining floating toast notification at bottom center (KUI 160ms fade)
fn render_toast(ui: kui_ui::Ui&, st: const app_controller::AppState&, now_ms: i64) -> kui_ui::El {
    let p = palette();
    let visible = st.toast_text.len > 0 && now_ms < st.toast_until_ms;
    let alpha, msg = kense_motion::sample_toast(st.toast_text[..], visible);
    if alpha <= 0.01 || msg.len == 0 {
        return kui_ui::div(ui).hidden();
    }
    let lift: f32 = 8.0 * (1.0 - alpha);
    kui_ui::div(ui)
        .absolute().bottom(36.0 - lift).left(0.0).right(0.0)
        .opacity(alpha)
        .flex_row().justify_center()
        .child(
            kui_ui::div(ui)
                .h(36.0).px_pad(16.0).rounded_full()
                .bg(if p.is_dark { p.bg_composer_in } else { p.bg_card })
                .border_1().border_color(p.border_strong)
                .shadow_md()
                .flex_row().items_center().gap(8.0)
                .child(kui_ui::div(ui).size(7.0).rounded_full().bg(p.brand_blue))
                .child(kui_ui::text_el(ui, msg).text_size(13.5).font_medium().text_color(p.ink))
        )
}

// Workspace menu popover with KUI snappy slide/fade (theme switch, language, updates, intro, welcome)
fn render_user_menu_overlay(ui: kui_ui::Ui&, st: app_controller::AppState&, now_ms: i64, anchor_right: bool) -> kui_ui::El {
    let alpha = kense_motion::sample_user_menu(st.user_menu_open);
    if !st.user_menu_open && alpha <= 0.01 {
        return kui_ui::div(ui).hidden();
    }
    let p = palette();
    let eid_theme   = kui_ui::eid_hash("kense-user-menu-theme");
    let eid_lang    = kui_ui::eid_hash("kense-user-menu-lang");
    let eid_updates = kui_ui::eid_hash("kense-user-menu-updates");
    let eid_replay  = kui_ui::eid_hash("kense-user-menu-replay");
    let eid_welcome = kui_ui::eid_hash("kense-user-menu-welcome");

    if ui.was_clicked(eid_theme) {
        app_controller::toggle_theme(st, ui);
        st.user_menu_open = false;
    }
    if ui.was_clicked(eid_lang) {
        app_controller::cycle_display_language(st, ui, now_ms);
        st.user_menu_open = false;
    }
    if ui.was_clicked(eid_updates) {
        st.user_menu_open = false;
        st.update_popover_open = true;
        app_controller::request_update_check(st, false, now_ms);
    }
    if ui.was_clicked(eid_replay) {
        st.user_menu_open = false;
        st.screen = kense_workspace::SCREEN_SPLASH;
        st.splash_start_ms = now_ms;
        st.splash_done = false;
        st.splash_progress = 0.0;
    }
    if ui.was_clicked(eid_welcome) {
        st.user_menu_open = false;
        st.entered_workspace = false;
        st.screen = kense_workspace::SCREEN_WELCOME;
    }

    let dy: f32 = 8.0 * (1.0 - alpha);
    var card = kui_ui::div(ui)
        .absolute().z_index(80).w(252.0).p(8.0).rounded(12.0)
        .bg(p.bg_card).border_1().border_color(p.border_strong)
        .shadow_lg().opacity(alpha).flex_col().gap(4.0);

    if anchor_right {
        card = card.top(46.0 - dy).right(12.0);
    } else {
        card = card.bottom(52.0 - dy).left(52.0);
    }

    card
        .child(
            kui_ui::div(ui).w_full().px_pad(8.0).py_pad(7.0).border_b_1().border_color(p.border)
                .flex_col().gap(2.0)
                .child(
                    kui_ui::div(ui).w_full().flex_row().items_center().justify_between()
                        .child(kui_ui::text_el(ui, "KStudio Workspace").text_size(14.0).font_semibold().text_color(p.ink))
                        .child(kense_inline_mark(ui, 15.0))
                )
                .child(kui_ui::text_el(ui, str("Local Workspace · v", release_info::APP_VERSION)).text_size(12.0).text_color(p.ink_muted))
        )
        .child(
            kui_ui::div(ui).id_u64(eid_theme).w_full().h(34.0).px_pad(8.0).rounded(7.0).cursor_pointer()
                .hover_bg(p.bg_hover).flex_row().items_center().justify_between()
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(8.0)
                        .child(theme_icon(ui, st.dark, 14.5, p.ink_muted))
                        .child(kui_ui::text_el(ui, tr(st.zh, "Appearance", "主题外观")).text_size(13.5).text_color(p.ink_secondary))
                )
                .child(kui_ui::text_el(ui, if st.dark { tr(st.zh, "Dark", "深色") } else { tr(st.zh, "Light", "浅色") }).text_size(12.5).text_color(p.ink_muted))
        )
        .child(
            kui_ui::div(ui).id_u64(eid_lang).w_full().h(34.0).px_pad(8.0).rounded(7.0).cursor_pointer()
                .hover_bg(p.bg_hover).flex_row().items_center().justify_between()
                .child(
                    kui_ui::div(ui).flex_row().items_center().gap(8.0)
                        .child(kui::pro_icon(ui, kui::ProIcon.Globe, 14.5, p.ink_muted))
                        .child(kui_ui::text_el(ui, tr(st.zh, "Language", "界面语言")).text_size(13.5).text_color(p.ink_secondary))
                )
                .child(kui_ui::text_el(ui, app_controller::display_language_name(st, true)).text_size(12.5).text_color(p.ink_muted))
        )
        .child(
            kui_ui::div(ui).id_u64(eid_updates).w_full().h(34.0).px_pad(8.0).rounded(7.0).cursor_pointer()
                .hover_bg(p.bg_hover).flex_row().items_center().gap(8.0)
                .child(kui::pro_icon(ui, kui::ProIcon.Download, 14.5, p.ink_muted))
                .child(kui_ui::text_el(ui, tr(st.zh, "Check for Updates", "检查更新")).text_size(13.5).text_color(p.ink_secondary))
        )
        .child(
            kui_ui::div(ui).id_u64(eid_replay).w_full().h(34.0).px_pad(8.0).rounded(7.0).cursor_pointer()
                .hover_bg(p.bg_hover).flex_row().items_center().gap(8.0)
                .child(kui::pro_icon(ui, kui::ProIcon.Sparkles, 14.5, p.ink_muted))
                .child(kui_ui::text_el(ui, tr(st.zh, "Replay Startup Intro", "重播启动动画")).text_size(13.5).text_color(p.ink_secondary))
        )
        .child(kui_ui::div(ui).w_full().h(1.0).bg(p.border).mt(2.0).mb(2.0))
        .child(
            kui_ui::div(ui).id_u64(eid_welcome).w_full().h(34.0).px_pad(8.0).rounded(7.0).cursor_pointer()
                .hover_bg(p.bg_hover).flex_row().items_center().gap(8.0)
                .child(kui::pro_icon(ui, kui::ProIcon.Home, 14.5, p.ink_muted))
                .child(kui_ui::text_el(ui, tr(st.zh, "Back to Welcome", "返回欢迎页")).text_size(13.5).font_medium().text_color(p.ink))
        )
}

// Claude Desktop-style 2-icon segmented mode switcher ("Agents" <-> "IDE") with 120Hz KUI thumb glide
fn mode_accent(mode: i32, p: KensePalette) -> kgpui::Hsla {
    return kui_ui::rgb(kense_workspace::mode_accent_hex(mode) as u32);
}

fn render_mode_switcher(ui: kui_ui::Ui&, st: app_controller::AppState&) -> kui_ui::El {
    let p = palette();
    let eid_agents = kui_ui::eid_hash("kense-mode-btn-agents");
    let eid_ide    = kui_ui::eid_hash("kense-mode-btn-ide");

    if ui.was_clicked(eid_agents) {
        st.mode = kense_workspace::MODE_AGENTS;
        st.prefs_dirty = true;
        st.user_menu_open = false;
        st.active_input = app_controller::INPUT_AGENTS_PROMPT;
    }
    if ui.was_clicked(eid_ide) {
        st.mode = kense_workspace::MODE_IDE;
        st.prefs_dirty = true;
        st.user_menu_open = false;
        st.active_input = app_controller::INPUT_IDE_PROMPT;
    }

    let is_ide = st.mode == kense_workspace::MODE_IDE;
    let slide_t = kense_motion::sample_mode_pill(is_ide);

    kui_ui::div(ui)
        .h(28.0).p(2.0).rounded(8.0).relative().flex_none()
        .bg(p.bg_composer).border_1().border_color(p.border)
        .flex_row().items_center().gap(2.0)
        // Smooth KUI sliding active pill indicator
        .child(
            kui_ui::div(ui)
                .absolute().top(2.0).left(2.0 + 30.0 * slide_t)
                .w(28.0).h(24.0).rounded(6.0)
                .bg(p.pill_active)
                .border_1().border_color(p.border_strong.with_alpha(0.55))
                .shadow_sm()
        )
        // Button 1: Agents
        .child(
            kui_ui::div(ui)
                .id_u64(eid_agents).w(28.0).h(24.0).rounded(6.0).cursor_pointer()
                .flex_row().items_center().justify_center()
                .child(activity_icon(ui, kui::ProIcon.Sparkles, 14.5, if !is_ide { mode_accent(kense_workspace::MODE_AGENTS, p) } else { p.ink_muted }, !is_ide, p.pill_active))
        )
        // Button 2: IDE
        .child(
            kui_ui::div(ui)
                .id_u64(eid_ide).w(28.0).h(24.0).rounded(6.0).cursor_pointer()
                .flex_row().items_center().justify_center()
                .child(activity_icon(ui, kui::ProIcon.Code, 14.5, if is_ide { mode_accent(kense_workspace::MODE_IDE, p) } else { p.ink_muted }, is_ide, p.pill_active))
        )
}

// Floating hover Tooltip for the 2-icon mode switcher (KUI 120ms snappy reveal)
fn render_mode_tooltip_overlay(ui: kui_ui::Ui&, st: const app_controller::AppState&) -> kui_ui::El {
    let hov_agents = ui.is_hovered(kui_ui::eid_hash("kense-mode-btn-agents"));
    let hov_ide    = ui.is_hovered(kui_ui::eid_hash("kense-mode-btn-ide"));
    let hov_idx: i32 = if hov_agents { 1 } else if hov_ide { 2 } else { 0 };
    let alpha, tip_idx = kense_motion::sample_mode_tooltip(hov_idx);
    if alpha <= 0.01 || tip_idx == 0 {
        return kui_ui::div(ui).hidden();
    }
    let p = palette();
    let label = if tip_idx == 1 {
        tr(st.zh, "Agents", "Agents 智能体")
    } else {
        tr(st.zh, "IDE", "IDE 代码工作区")
    };
    let dy: f32 = 4.0 * (1.0 - alpha);
    let anchor_eid = if tip_idx == 1 { kui_ui::eid_hash("kense-mode-btn-agents") } else { kui_ui::eid_hash("kense-mode-btn-ide") };
    let ab = ui.bounds_of(anchor_eid);
    let left_x: f32 = if ab.size.width > 4.0 { max(8.0, ab.origin.x - 10.0) } else if tip_idx == 1 { 184.0 } else { 214.0 };
    let tip_bg = kui_ui::mix_color(kui_ui::rgb(0x181B22), kui_ui::rgb(0x282B36), p.dark_t);

    kui_ui::div(ui)
        .overlay().absolute().z_index(96).top(44.0 - dy).left(left_x)
        .h(26.0).px_pad(9.0).rounded(6.0)
        .bg(tip_bg).border_1().border_color(p.border_strong.with_alpha(0.45))
        .shadow_md().opacity(alpha)
        .flex_row().items_center().justify_center()
        .child(kui_ui::text_el(ui, label).text_size(12.0).font_medium().text_color(p.white).whitespace_nowrap())
}

// Rich vector extension icons matching Rust KStudio / VS Code Marketplace (zero placeholder text badges!)
fn render_extension_icon(
    ui: kui_ui::Ui&,
    ext_id: const u8[:],
    contrib_lsp: i32,
    contrib_dap: i32,
    contrib_themes: i32,
    contrib_langs: i32,
    size_px: f32,
    disabled: bool,
    p: KensePalette,
) -> kui_ui::El {
    let icon_sz = size_px * 0.86;
    var graphic = kui_ui::div(ui).hidden();

    if ext_id == "kense.klang-lsp" {
        // Official KStudio / Kense geometric K-mark (exact paths from kstudio-mark-light.svg)
        let k_main = if p.is_dark { "#F3F4F6" } else { "#111827" };
        graphic = kui::pro_svg(
            ui,
            if p.is_dark {
                "<rect x=\"4\" y=\"4\" width=\"92\" height=\"92\" rx=\"20\" fill=\"#232733\"></rect><path fill=\"#F3F4F6\" d=\"M33.8 14.6V46.7L47.0 35.8L52.2 41.3L38.0 54.0H57.4L85.8 86.4H57.3L34.0 61.2V72.5L17.6 86.8H14.2V34.0Z\"></path><path fill=\"#4D60FD\" d=\"M42.2 12.8H48.4L62.2 31.1L56.7 36.3L38.1 16.9L41.4 13.4Z\"></path><path fill=\"#4D60FD\" d=\"M55.3 12.8H65.1L72.9 22.8L66.5 27.9L55.3 13.5Z\"></path><path fill=\"#4D60FD\" d=\"M71.8 12.8H84.1L76.5 18.9L71.8 12.8Z\"></path>"
            } else {
                "<rect x=\"4\" y=\"4\" width=\"92\" height=\"92\" rx=\"20\" fill=\"#EEF1F8\"></rect><path fill=\"#111827\" d=\"M33.8 14.6V46.7L47.0 35.8L52.2 41.3L38.0 54.0H57.4L85.8 86.4H57.3L34.0 61.2V72.5L17.6 86.8H14.2V34.0Z\"></path><path fill=\"#4D60FD\" d=\"M42.2 12.8H48.4L62.2 31.1L56.7 36.3L38.1 16.9L41.4 13.4Z\"></path><path fill=\"#4D60FD\" d=\"M55.3 12.8H65.1L72.9 22.8L66.5 27.9L55.3 13.5Z\"></path><path fill=\"#4D60FD\" d=\"M71.8 12.8H84.1L76.5 18.9L71.8 12.8Z\"></path>"
            },
            size_px,
            100.0,
            if k_main == "#F3F4F6" { p.ink } else { p.ink },
        );
    } else if ext_id == "kense.k-debugger" {
        // Native Debugger emblem: Play triangle + Debug Bug
        graphic = kui::pro_svg(
            ui,
            "<rect x=\"1.5\" y=\"1.5\" width=\"21\" height=\"21\" rx=\"5\" fill=\"#D97706\" fill-opacity=\"0.14\"></rect><circle cx=\"13.5\" cy=\"12.5\" r=\"4.5\" fill=\"none\" stroke=\"#D97706\" stroke-width=\"1.7\"></circle><path d=\"M13.5 8V6M9.5 10.5L7.5 9.5M9.2 14.5L7.2 15.5M17.5 10.5L19.5 9.5M17.8 14.5L19.8 15.5\" stroke=\"#D97706\" stroke-width=\"1.5\" stroke-linecap=\"round\"></path><polygon points=\"5,7 5,13 9.2,10\" fill=\"#F59E0B\"></polygon>",
            size_px,
            24.0,
            p.amber,
        );
    } else if ext_id == "kense.multi-lang-pack" {
        // Rust KStudio `language-icon.svg` style multi-language </> emblem
        graphic = kui::pro_svg(
            ui,
            "<rect x=\"1.5\" y=\"1.5\" width=\"21\" height=\"21\" rx=\"5\" fill=\"#4D60FD\" fill-opacity=\"0.13\"></rect><path d=\"M8.5 8L4.5 12L8.5 16\" fill=\"none\" stroke=\"#4D60FD\" stroke-width=\"1.9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path><path d=\"M15.5 8L19.5 12L15.5 16\" fill=\"none\" stroke=\"#4D60FD\" stroke-width=\"1.9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path><line x1=\"13.5\" y1=\"6.8\" x2=\"10.5\" y2=\"17.2\" stroke=\"#7C3AED\" stroke-width=\"1.8\" stroke-linecap=\"round\"></line>",
            size_px,
            24.0,
            p.brand_blue,
        );
    } else if ext_id == "kense.git-workflow" {
        // Git orange diamond & branch nodes
        graphic = kui::pro_svg(
            ui,
            "<rect x=\"1.5\" y=\"1.5\" width=\"21\" height=\"21\" rx=\"5\" fill=\"#F05032\" fill-opacity=\"0.14\"></rect><circle cx=\"8\" cy=\"7.2\" r=\"2.1\" fill=\"#F05032\"></circle><circle cx=\"8\" cy=\"16.8\" r=\"2.1\" fill=\"#F05032\"></circle><circle cx=\"16.2\" cy=\"10.2\" r=\"2.1\" fill=\"#F05032\"></circle><line x1=\"8\" y1=\"9.3\" x2=\"8\" y2=\"14.7\" stroke=\"#F05032\" stroke-width=\"1.9\" stroke-linecap=\"round\"></line><path d=\"M8 14.5C8 12.2 10.2 10.2 14.1 10.2\" fill=\"none\" stroke=\"#F05032\" stroke-width=\"1.9\" stroke-linecap=\"round\"></path>",
            size_px,
            24.0,
            p.red,
        );
    } else if ext_id == "kense.theme-studio" {
        // Rust KStudio `theme-icon` multi-swatch color palette
        graphic = kui::pro_svg(
            ui,
            "<rect x=\"2\" y=\"2\" width=\"9.2\" height=\"9.2\" rx=\"2.5\" fill=\"#4D60FD\"></rect><rect x=\"12.8\" y=\"2\" width=\"9.2\" height=\"9.2\" rx=\"2.5\" fill=\"#10B981\"></rect><rect x=\"2\" y=\"12.8\" width=\"9.2\" height=\"9.2\" rx=\"2.5\" fill=\"#F59E0B\"></rect><rect x=\"12.8\" y=\"12.8\" width=\"9.2\" height=\"9.2\" rx=\"2.5\" fill=\"#EC4899\"></rect>",
            icon_sz,
            24.0,
            p.brand_blue,
        );
    } else if ext_id == "rust-lang.rust-analyzer" {
        // Rust cogwheel emblem
        graphic = kui::pro_svg(
            ui,
            "<circle cx=\"12\" cy=\"12\" r=\"8.5\" fill=\"#CE422B\" fill-opacity=\"0.14\" stroke=\"#CE422B\" stroke-width=\"1.8\"></circle><circle cx=\"12\" cy=\"12\" r=\"3.4\" fill=\"none\" stroke=\"#CE422B\" stroke-width=\"1.9\"></circle><path d=\"M12 2.2V5M12 19V21.8M2.2 12H5M19 12H21.8M5.1 5.1L7.1 7.1M16.9 16.9L18.9 18.9M18.9 5.1L16.9 7.1M7.1 16.9L5.1 18.9\" stroke=\"#CE422B\" stroke-width=\"1.8\" stroke-linecap=\"round\"></path>",
            size_px,
            24.0,
            p.red,
        );
    } else if ext_id == "esbenp.prettier-vscode" {
        // Classic Prettier 4-color code-bar emblem on dark slate square
        graphic = kui::pro_svg(
            ui,
            "<rect x=\"1.5\" y=\"1.5\" width=\"21\" height=\"21\" rx=\"5\" fill=\"#1A2B34\"></rect><rect x=\"4.5\" y=\"5\" width=\"11\" height=\"2.1\" rx=\"1\" fill=\"#56B3B4\"></rect><rect x=\"4.5\" y=\"8.6\" width=\"6\" height=\"2.1\" rx=\"1\" fill=\"#EA5E5E\"></rect><rect x=\"12\" y=\"8.6\" width=\"7\" height=\"2.1\" rx=\"1\" fill=\"#F7B93E\"></rect><rect x=\"4.5\" y=\"12.2\" width=\"9\" height=\"2.1\" rx=\"1\" fill=\"#BF85BF\"></rect><rect x=\"15\" y=\"12.2\" width=\"4\" height=\"2.1\" rx=\"1\" fill=\"#56B3B4\"></rect><rect x=\"4.5\" y=\"15.8\" width=\"6.5\" height=\"2.1\" rx=\"1\" fill=\"#F7B93E\"></rect><rect x=\"12.5\" y=\"15.8\" width=\"4.5\" height=\"2.1\" rx=\"1\" fill=\"#EA5E5E\"></rect>",
            size_px,
            24.0,
            p.ink,
        );
    } else if ext_id == "eamodio.gitlens" {
        // GitLens magnifier + commit node emblem
        graphic = kui::pro_svg(
            ui,
            "<rect x=\"1.5\" y=\"1.5\" width=\"21\" height=\"21\" rx=\"5\" fill=\"#794BC4\" fill-opacity=\"0.15\"></rect><circle cx=\"10.8\" cy=\"10.8\" r=\"5.4\" fill=\"none\" stroke=\"#794BC4\" stroke-width=\"1.9\"></circle><line x1=\"14.9\" y1=\"14.9\" x2=\"19.2\" y2=\"19.2\" stroke=\"#2F81F7\" stroke-width=\"2.2\" stroke-linecap=\"round\"></line><circle cx=\"9.4\" cy=\"9.4\" r=\"1.4\" fill=\"#2F81F7\"></circle><circle cx=\"12.4\" cy=\"12.2\" r=\"1.4\" fill=\"#794BC4\"></circle><line x1=\"9.4\" y1=\"10.6\" x2=\"12.4\" y2=\"11.2\" stroke=\"#2F81F7\" stroke-width=\"1.4\"></line>",
            size_px,
            24.0,
            p.brand_blue,
        );
    } else if ext_id == "ms-python.python" {
        // Python classic Blue + Yellow interlocking emblem
        graphic = kui::pro_svg(
            ui,
            "<path d=\"M11.8 3.2C8.2 3.2 8.4 4.8 8.4 4.8V7.2H12.2V8.2H6.8C6.8 8.2 4.2 7.9 4.2 11.8C4.2 15.7 6.5 15.5 6.5 15.5H7.9V13.4C7.9 13.4 7.8 11.1 10.2 11.1H14.1C14.1 11.1 16.3 11.1 16.3 8.9V5.4C16.3 5.4 16.6 3.2 11.8 3.2Z\" fill=\"#3776AB\"></path><circle cx=\"10.1\" cy=\"5.4\" r=\"0.9\" fill=\"#FFFFFF\"></circle><path d=\"M12.2 20.8C15.8 20.8 15.6 19.2 15.6 19.2V16.8H11.8V15.8H17.2C17.2 15.8 19.8 16.1 19.8 12.2C19.8 8.3 17.5 8.5 17.5 8.5H16.1V10.6C16.1 10.6 16.2 12.9 13.8 12.9H9.9C9.9 12.9 7.7 12.9 7.7 15.1V18.6C7.7 18.6 7.4 20.8 12.2 20.8Z\" fill=\"#FFD43B\"></path><circle cx=\"13.9\" cy=\"18.6\" r=\"0.9\" fill=\"#FFFFFF\"></circle>",
            size_px,
            24.0,
            p.brand_blue,
        );
    } else if ext_id == "golang.go" {
        // Go cyan emblem with speed trails + geometric GO pill
        graphic = kui::pro_svg(
            ui,
            "<rect x=\"1.5\" y=\"1.5\" width=\"21\" height=\"21\" rx=\"5\" fill=\"#00ADD8\" fill-opacity=\"0.14\"></rect><line x1=\"3.8\" y1=\"9.2\" x2=\"7.8\" y2=\"9.2\" stroke=\"#00ADD8\" stroke-width=\"1.6\" stroke-linecap=\"round\"></line><line x1=\"3.2\" y1=\"12\" x2=\"6.8\" y2=\"12\" stroke=\"#00ADD8\" stroke-width=\"1.6\" stroke-linecap=\"round\"></line><line x1=\"4.4\" y1=\"14.8\" x2=\"7.6\" y2=\"14.8\" stroke=\"#00ADD8\" stroke-width=\"1.6\" stroke-linecap=\"round\"></line><circle cx=\"11.8\" cy=\"12\" r=\"3.4\" fill=\"none\" stroke=\"#00ADD8\" stroke-width=\"2.0\"></circle><circle cx=\"17.4\" cy=\"12\" r=\"2.8\" fill=\"none\" stroke=\"#00ADD8\" stroke-width=\"2.0\"></circle>",
            size_px,
            24.0,
            p.brand_blue,
        );
    } else if ext_id == "llvm-vs-code-extensions.vscode-clangd" {
        // LLVM / C++ Hexagon emblem
        graphic = kui::pro_svg(
            ui,
            "<polygon points=\"12,2.2 20.4,7.1 20.4,16.9 12,21.8 3.6,16.9 3.6,7.1\" fill=\"#00599C\" fill-opacity=\"0.15\" stroke=\"#00599C\" stroke-width=\"1.7\"></polygon><path d=\"M14.2 9.2A3.8 3.8 0 1 0 14.2 14.8\" fill=\"none\" stroke=\"#00599C\" stroke-width=\"2.1\" stroke-linecap=\"round\"></path><path d=\"M15.6 12H18.4M17 10.6V13.4\" stroke=\"#00599C\" stroke-width=\"1.6\" stroke-linecap=\"round\"></path>",
            size_px,
            24.0,
            p.brand_blue,
        );
    } else if ext_id == "tamasfe.even-better-toml" {
        // TOML [T] brackets emblem
        graphic = kui::pro_svg(
            ui,
            "<rect x=\"1.5\" y=\"1.5\" width=\"21\" height=\"21\" rx=\"5\" fill=\"#9C4121\" fill-opacity=\"0.14\"></rect><path d=\"M7.2 6H4.8V18H7.2\" fill=\"none\" stroke=\"#9C4121\" stroke-width=\"1.9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path><path d=\"M16.8 6H19.2V18H16.8\" fill=\"none\" stroke=\"#9C4121\" stroke-width=\"1.9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path><path d=\"M8.6 8.2H15.4M12 8.2V16.6\" fill=\"none\" stroke=\"#D97706\" stroke-width=\"2.0\" stroke-linecap=\"round\"></path>",
            size_px,
            24.0,
            p.amber,
        );
    } else if ext_id == "kense.k-formal-prover" {
        // Formal Verification Shield + Checkmark
        graphic = kui::pro_svg(
            ui,
            "<path d=\"M12 2.4L19.6 5.6V11.6C19.6 16.4 16.3 20.1 12 21.6C7.7 20.1 4.4 16.4 4.4 11.6V5.6L12 2.4Z\" fill=\"#4D60FD\" fill-opacity=\"0.15\" stroke=\"#4D60FD\" stroke-width=\"1.7\" stroke-linejoin=\"round\"></path><path d=\"M8.6 12.1L11.0 14.5L15.6 9.6\" fill=\"none\" stroke=\"#10B981\" stroke-width=\"2.1\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path>",
            size_px,
            24.0,
            p.brand_blue,
        );
    } else if contrib_themes > 0 {
        graphic = kui::pro_svg(
            ui,
            "<rect x=\"2\" y=\"2\" width=\"9.2\" height=\"9.2\" rx=\"2.5\" fill=\"#4D60FD\"></rect><rect x=\"12.8\" y=\"2\" width=\"9.2\" height=\"9.2\" rx=\"2.5\" fill=\"#10B981\"></rect><rect x=\"2\" y=\"12.8\" width=\"9.2\" height=\"9.2\" rx=\"2.5\" fill=\"#F59E0B\"></rect><rect x=\"12.8\" y=\"12.8\" width=\"9.2\" height=\"9.2\" rx=\"2.5\" fill=\"#EC4899\"></rect>",
            icon_sz,
            24.0,
            p.brand_blue,
        );
    } else if contrib_langs > 0 || contrib_lsp > 0 {
        graphic = kui::pro_svg(
            ui,
            "<rect x=\"1.5\" y=\"1.5\" width=\"21\" height=\"21\" rx=\"5\" fill=\"#4D60FD\" fill-opacity=\"0.13\"></rect><path d=\"M8.5 8L4.5 12L8.5 16\" fill=\"none\" stroke=\"#4D60FD\" stroke-width=\"1.9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path><path d=\"M15.5 8L19.5 12L15.5 16\" fill=\"none\" stroke=\"#4D60FD\" stroke-width=\"1.9\" stroke-linecap=\"round\" stroke-linejoin=\"round\"></path><line x1=\"13.5\" y1=\"6.8\" x2=\"10.5\" y2=\"17.2\" stroke=\"#7C3AED\" stroke-width=\"1.8\" stroke-linecap=\"round\"></line>",
            size_px,
            24.0,
            p.brand_blue,
        );
    } else if contrib_dap > 0 {
        graphic = kui::pro_svg(
            ui,
            "<rect x=\"1.5\" y=\"1.5\" width=\"21\" height=\"21\" rx=\"5\" fill=\"#D97706\" fill-opacity=\"0.14\"></rect><circle cx=\"13.5\" cy=\"12.5\" r=\"4.5\" fill=\"none\" stroke=\"#D97706\" stroke-width=\"1.7\"></circle><polygon points=\"5,7 5,13 9.2,10\" fill=\"#F59E0B\"></polygon>",
            size_px,
            24.0,
            p.amber,
        );
    } else {
        // Default Rust KStudio extensions 4-blocks icon
        graphic = ide_extensions_icon(ui, icon_sz, p.ink_secondary, false);
    }

    var box = kui_ui::div(ui).size(size_px).flex_none().flex_row().items_center().justify_center().child(graphic);
    if disabled { box = box.opacity(0.45); }
    return box;
}

// Empty fields keep the same label and layout across both caret phases.
fn show_hint(length: i64) -> bool
    requires valid: length >= 0
    ensures empty: result == (length == 0)
{
    return length == 0;
}

fn field_content(ui: kui_ui::Ui&, value: const u8[:], hint: const u8[:], caret: bool, size: f32,
                 ink: kgpui::Hsla, muted: kgpui::Hsla, mono: bool = false) -> kui_ui::El {
    let empty = show_hint(value.len);
    var input: u8[>..] = [];
    if !empty && caret { input.append(value); input.push('|'); }
    let displayed = if empty { hint } else if caret { input[..] } else { value };
    var label = kui_ui::text_el(ui, displayed).text_size(size).text_color(if empty { muted } else { ink }).truncate();
    if mono { label = label.font_mono(); }
    if !empty { return label; }
    return kui_ui::div(ui).relative().flex_1().min_w(0.0).h(size + 5.0).pl(2.0).flex_row().items_center().overflow_hidden()
        .child(label)
        .child(if caret { kui_ui::div(ui).absolute().left(0.0).top(1.0).w(1.0).h(size + 3.0).bg(ink) }
               else { kui_ui::div(ui).hidden() });
}
