//! Left ActivityBar (Aster Studio–style icon rail): the product mark, the
//! coding home button, and the unified settings entry at the bottom.

use gpui::{
    Context, IntoElement, MouseButton, ParentElement, StatefulInteractiveElement, Styled, Window,
    div, prelude::*, px,
};

use super::kit;
use super::root::{Root, Route};
use super::theme::{ActiveTheme, Theme};

/// Width of the icon rail. The traffic-light cluster is compacted to ~46px
/// (see `compact_traffic_lights` in mod.rs); 56px leaves ~5px on each side.
pub const WIDTH: f32 = 56.;
/// The one draggable title bar. The icon rail, both sidebar headers, the
/// toolbar, the sidebar sash and every modal scrim use it, so the whole top
/// strip acts as a single continuous title bar with no dead 8px seam.
pub const TITLEBAR_HEIGHT: f32 = 44.;

impl Root {
    /// The gear opens Settings as a floating dialog (Aster), not a page, and
    /// toggles it back when it's already open. About is its last tab.
    pub(super) fn toggle_settings_from_rail(
        &mut self,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        if self.settings_popup_open {
            self.close_settings(cx);
        } else {
            self.open_settings_tab(super::settings::SettingsTab::General, window, cx);
        }
    }

    pub(super) fn render_activity_bar(
        &mut self,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        // AppKit can restore the system button spacing (fullscreen, tab bar);
        // keep the lights narrow so they always fit the rail. It's idempotent.
        super::compact_traffic_lights(window);
        let theme = cx.theme();
        let mac_titlebar = cfg!(target_os = "macos");
        let update = super::updates::get(cx).latest.is_some();
        let settings_open = self.settings_popup_open;
        let runtime_active = self.active_container == super::runtime::RailContainer::Runtime;

        div()
            .id("activity-bar")
            .flex()
            .flex_col()
            .flex_none()
            .w(px(WIDTH))
            .h_full()
            .bg(theme.sidebar)
            .border_r_1()
            .border_color(theme.border_variant)
            // Traffic lights live in this column (Aster); spacer matches titlebar height.
            .when(mac_titlebar, |d| {
                d.child(
                    div()
                        .id("activity-bar-drag")
                        .h(px(TITLEBAR_HEIGHT))
                        .flex_none()
                        .on_mouse_down(MouseButton::Left, |e, window, cx| {
                            super::title_bar_press(e, window, cx)
                        }),
                )
            })
            // Aster icon-rail: product mark above the first menu item (header),
            // then the home button as the activity list.
            .child(
                div()
                    .flex()
                    .flex_none()
                    .justify_center()
                    .pt(px(if mac_titlebar { 0. } else { 12. }))
                    .pb(px(16.))
                    .child(rail_brand_btn(&theme, cx)),
            )
            .child(
                div()
                    .flex()
                    .flex_col()
                    .items_center()
                    .gap(px(6.))
                    .child(rail_home_btn(
                        self.active_container == super::runtime::RailContainer::Main,
                        &theme,
                        cx,
                    ))
                    .child(rail_runtime_btn(runtime_active, &theme, cx))
                    .child(rail_workflow_btn(
                        self.active_container == super::runtime::RailContainer::Workflow,
                        &theme,
                        cx,
                    ))
                    .child(rail_browser_btn(
                        self.active_container == super::runtime::RailContainer::Browser,
                        &theme,
                        cx,
                    )),
            )
            .child(div().flex_1())
            .child(
                div()
                    .relative()
                    .flex()
                    .flex_col()
                    .items_center()
                    .pb(px(12.))
                    .child(rail_settings_btn(settings_open, update, &theme, cx)),
            )
    }
}

fn rail_workflow_btn(
    selected: bool,
    theme: &Theme,
    cx: &mut Context<Root>,
) -> impl IntoElement {
    div()
        .id("rail-workflow")
        .w(px(40.))
        .h(px(40.))
        .rounded(kit::corner(10.))
        .flex()
        .items_center()
        .justify_center()
        .cursor_pointer()
        .when(selected, |d| d.bg(theme.element_selected))
        .when(!selected, |d| d.hover(|s| s.bg(theme.ghost_hover)))
        .child(kit::color_icon(
            theme,
            "workflow-board",
            super::arc::ICON_MD,
            if selected {
                theme.text
            } else {
                theme.text_muted
            },
        ))
        .tooltip(|window, cx| {
            kit::Tooltip::view(
                super::runtime::RailContainer::Workflow.label().into(),
                window,
                cx,
            )
        })
        .on_click(cx.listener(|this, _, window, cx| {
            this.navigate(Route::Workflows, window, cx)
        }))
}

fn rail_browser_btn(
    selected: bool,
    theme: &Theme,
    cx: &mut Context<Root>,
) -> impl IntoElement {
    div()
        .id("rail-browser")
        .w(px(40.))
        .h(px(40.))
        .rounded(kit::corner(10.))
        .flex()
        .items_center()
        .justify_center()
        .cursor_pointer()
        .when(selected, |d| d.bg(theme.element_selected))
        .when(!selected, |d| d.hover(|s| s.bg(theme.ghost_hover)))
        .child(kit::color_icon(
            theme,
            "external-link",
            super::arc::ICON_MD,
            if selected {
                theme.text
            } else {
                theme.text_muted
            },
        ))
        .tooltip(|window, cx| {
            kit::Tooltip::view(
                super::runtime::RailContainer::Browser.label().into(),
                window,
                cx,
            )
        })
        .on_click(cx.listener(|this, _, window, cx| {
            this.navigate(Route::Browser, window, cx)
        }))
}

fn rail_brand_btn(theme: &Theme, cx: &mut Context<Root>) -> impl IntoElement {
    // Theme-aware Kense mark (same assets as About); Aster uses size-9 (36) avatar.
    let mark = if theme.canvas.l < 0.5 {
        "brand/mark-dark.png"
    } else {
        "brand/mark-light.png"
    };
    div()
        .id("rail-brand")
        .size(px(36.))
        .rounded(kit::corner(4.))
        .flex()
        .items_center()
        .justify_center()
        .overflow_hidden()
        .cursor_pointer()
        .hover(|st| st.bg(theme.ghost_hover))
        .child(gpui::img(mark).size(px(36.)).flex_none())
        // The product mark names the app, not a container: only the rail
        // *menu* buttons use RailContainer::label().
        .tooltip(move |window, cx| kit::Tooltip::view("KStudio".into(), window, cx))
        .on_click(cx.listener(|this, _, window, cx| {
            // The product mark is Home: back to the 开发 container's Overview.
            this.navigate(Route::Overview, window, cx);
        }))
}

/// 开发: the machines / coding surface, back to the Overview page. The brand
/// mark above it goes to the same page, but its tooltip is the app name.
fn rail_home_btn(selected: bool, theme: &Theme, cx: &mut Context<Root>) -> impl IntoElement {
    div()
        .id("rail-home")
        .w(px(40.))
        .h(px(40.))
        .rounded(kit::corner(10.))
        .flex()
        .items_center()
        .justify_center()
        .cursor_pointer()
        .when(selected, |d| d.bg(theme.element_selected))
        .when(!selected, |d| d.hover(|st| st.bg(theme.ghost_hover)))
        .child(kit::color_icon(
            theme,
            "terminal",
            super::arc::ICON_MD,
            if selected { theme.text } else { theme.text_muted },
        ))
        .tooltip(move |window, cx| {
            kit::Tooltip::view(
                super::runtime::RailContainer::Main.label().into(),
                window,
                cx,
            )
        })
        .on_click(cx.listener(|this, _, window, cx| this.navigate(Route::Overview, window, cx)))
}

/// Runtime: the kbox container. Selecting it swaps the sidebar's navigation.
fn rail_runtime_btn(selected: bool, theme: &Theme, cx: &mut Context<Root>) -> impl IntoElement {
    div()
        .id("rail-runtime")
        .w(px(40.))
        .h(px(40.))
        .rounded(kit::corner(10.))
        .flex()
        .items_center()
        .justify_center()
        .cursor_pointer()
        .when(selected, |d| d.bg(theme.element_selected))
        .when(!selected, |d| d.hover(|st| st.bg(theme.ghost_hover)))
        .child(kit::color_icon(
            theme,
            "box",
            super::arc::ICON_MD,
            if selected { theme.text } else { theme.text_muted },
        ))
        .tooltip(move |window, cx| {
            kit::Tooltip::view(
                super::runtime::RailContainer::Runtime.label().into(),
                window,
                cx,
            )
        })
        .on_click(cx.listener(|this, _, window, cx| {
            this.navigate(
                Route::Runtime(this.runtime.last_page),
                window,
                cx,
            )
        }))
}

fn rail_settings_btn(
    settings_open: bool,
    update: bool,
    theme: &Theme,
    cx: &mut Context<Root>,
) -> impl IntoElement {
    div()
        .id("rail-settings")
        .relative()
        .w(px(40.))
        .h(px(40.))
        .rounded(kit::corner(10.))
        .flex()
        .items_center()
        .justify_center()
        .cursor_pointer()
        .when(settings_open, |d| d.bg(theme.element_selected))
        .when(!settings_open, |d| d.hover(|st| st.bg(theme.ghost_hover)))
        .child(kit::color_icon(
            theme,
            "settings",
            super::arc::ICON_MD,
            if settings_open {
                theme.text
            } else {
                theme.text_muted
            },
        ))
        .when(update, |d| {
            d.child(
                div()
                    .absolute()
                    .top(px(8.))
                    .right(px(8.))
                    .child(kit::dot(theme.accent, 7.)),
            )
        })
        .tooltip(move |window, cx| {
            kit::Tooltip::view(
                if update {
                    "设置（有更新）".into()
                } else {
                    "设置".into()
                },
                window,
                cx,
            )
        })
        .on_click(cx.listener(|this, _, window, cx| this.toggle_settings_from_rail(window, cx)))
}
