//! KStudio Browser chrome built with [KUI](https://github.com/kense-labs/KUI).
//!
//! Separate crate graph from the KStudio app (`gpui 0.2`): this package pins
//! `gpui-pre =0.3.10` to match `kense-kui`. Electrobun still hosts the page
//! webview; this module owns the chrome look and WASM host bootstrap.

use gpui::prelude::*;
use gpui::{
    App, Context, Entity, Focusable, MouseButton, Stateful, Subscription, Window, div, px,
};
use kui::components::button::Button;
use kui::components::search_field::SearchField;
use kui::foundation::Theme;
use kui::primitives::Size;
use kui::primitives::field::FieldEvent;

/// One companion tab shown in the KUI strip.
#[derive(Clone, Debug, Default)]
pub struct TabInfo {
    pub id: u32,
    pub title: String,
    pub active: bool,
}

/// Bookmark chip for the KUI bookmarks row.
#[derive(Clone, Debug, Default)]
pub struct BookmarkInfo {
    pub title: String,
    pub url: String,
}

/// Omnibox + navigation + tabs for the companion chrome.
#[derive(Clone, Debug, Default)]
pub struct ChromeModel {
    pub url: String,
    pub can_back: bool,
    pub can_forward: bool,
    pub loading: bool,
    pub bookmarked: bool,
    pub tabs: Vec<TabInfo>,
    pub bookmarks: Vec<BookmarkInfo>,
}

/// Optional JS bridge targets (set by the Electrobun/HTML host).
#[derive(Clone, Default)]
pub struct ChromeActions {
    pub on_go: Option<std::rc::Rc<dyn Fn(&str)>>,
    pub on_back: Option<std::rc::Rc<dyn Fn()>>,
    pub on_forward: Option<std::rc::Rc<dyn Fn()>>,
    pub on_reload: Option<std::rc::Rc<dyn Fn()>>,
    pub on_stop: Option<std::rc::Rc<dyn Fn()>>,
    pub on_new_tab: Option<std::rc::Rc<dyn Fn()>>,
    pub on_bookmark: Option<std::rc::Rc<dyn Fn()>>,
    pub on_select_tab: Option<std::rc::Rc<dyn Fn(u32)>>,
    pub on_close_tab: Option<std::rc::Rc<dyn Fn(u32)>>,
    pub on_open_bookmark: Option<std::rc::Rc<dyn Fn(&str)>>,
    pub on_focus_omnibox: Option<std::rc::Rc<dyn Fn()>>,
    pub on_find: Option<std::rc::Rc<dyn Fn()>>,
}

/// Build the KUI toolbar row (Back / Forward / Reload|Stop / Go / Bookmark / New).
pub fn toolbar(model: &ChromeModel, cx: &App) -> Stateful<gpui::Div> {
    toolbar_with_actions(model, &ChromeActions::default(), None, cx)
}

/// Toolbar with host bridge actions (Phase D).
///
/// When `omnibox` is set, it replaces the read-only URL chip (native KUI SearchField).
pub fn toolbar_with_actions(
    model: &ChromeModel,
    actions: &ChromeActions,
    omnibox: Option<Entity<SearchField>>,
    cx: &App,
) -> Stateful<gpui::Div> {
    let url = model.url.clone();
    let on_go = actions.on_go.clone();
    let omnibox_for_go = omnibox.clone();
    let go = Button::new("browser-go")
        .primary()
        .with_size(Size::Sm)
        .label("Go")
        .on_click(move |_, _, cx| {
            if let Some(cb) = &on_go {
                let target = omnibox_for_go
                    .as_ref()
                    .map(|e| e.read(cx).value(cx).to_string())
                    .unwrap_or_else(|| url.clone());
                cb(&target);
            }
        })
        .into_themed(cx);
    let on_back = actions.on_back.clone();
    let back = Button::new("browser-back")
        .secondary()
        .with_size(Size::Sm)
        .label("Back")
        .disabled(!model.can_back)
        .on_click(move |_, _, _| {
            if let Some(cb) = &on_back {
                cb();
            }
        })
        .into_themed(cx);
    let on_forward = actions.on_forward.clone();
    let forward = Button::new("browser-forward")
        .secondary()
        .with_size(Size::Sm)
        .label("Forward")
        .disabled(!model.can_forward)
        .on_click(move |_, _, _| {
            if let Some(cb) = &on_forward {
                cb();
            }
        })
        .into_themed(cx);
    let reload_or_stop = if model.loading {
        let on_stop = actions.on_stop.clone();
        Button::new("browser-stop")
            .secondary()
            .with_size(Size::Sm)
            .label("Stop")
            .on_click(move |_, _, _| {
                if let Some(cb) = &on_stop {
                    cb();
                }
            })
            .into_themed(cx)
    } else {
        let on_reload = actions.on_reload.clone();
        Button::new("browser-reload")
            .secondary()
            .with_size(Size::Sm)
            .label("Reload")
            .on_click(move |_, _, _| {
                if let Some(cb) = &on_reload {
                    cb();
                }
            })
            .into_themed(cx)
    };
    let on_bookmark = actions.on_bookmark.clone();
    let bookmark = Button::new("browser-bookmark")
        .ghost()
        .with_size(Size::Sm)
        .label(if model.bookmarked {
            "Saved"
        } else {
            "Bookmark"
        })
        .on_click(move |_, _, _| {
            if let Some(cb) = &on_bookmark {
                cb();
            }
        })
        .into_themed(cx);
    let on_new_tab = actions.on_new_tab.clone();
    let new_tab = Button::new("browser-new")
        .secondary()
        .with_size(Size::Sm)
        .label("New")
        .on_click(move |_, _, _| {
            if let Some(cb) = &on_new_tab {
                cb();
            }
        })
        .into_themed(cx);
    let on_find = actions.on_find.clone();
    let find = Button::new("browser-find")
        .secondary()
        .with_size(Size::Sm)
        .label("Find")
        .on_click(move |_, _, _| {
            if let Some(cb) = &on_find {
                cb();
            }
        })
        .into_themed(cx);

    div()
        .id("kstudio-browser-kui-toolbar")
        .flex()
        .flex_row()
        .items_center()
        .gap(px(8.))
        .w_full()
        .px(px(8.))
        .pt(px(8.))
        .pb(px(4.))
        .child(back)
        .child(forward)
        .child(reload_or_stop)
        .child(match omnibox {
            Some(field) => div()
                .id("browser-omnibox")
                .flex_1()
                .min_w(px(0.))
                .child(field)
                .into_any_element(),
            None => {
                let on_focus = actions.on_focus_omnibox.clone();
                div()
                    .id("browser-url-chip")
                    .flex_1()
                    .min_w(px(0.))
                    .px(px(12.))
                    .py(px(8.))
                    .rounded(px(8.))
                    .border_1()
                    .cursor_pointer()
                    .on_mouse_down(MouseButton::Left, move |_, _, _| {
                        if let Some(cb) = &on_focus {
                            cb();
                        }
                    })
                    .child(model.url.clone())
                    .into_any_element()
            }
        })
        .child(go)
        .child(bookmark)
        .child(find)
        .child(new_tab)
}

/// Tab strip under the toolbar (KUI buttons).
pub fn tab_strip(model: &ChromeModel, actions: &ChromeActions, cx: &App) -> Stateful<gpui::Div> {
    let mut row = div()
        .id("kstudio-browser-kui-tabs")
        .flex()
        .flex_row()
        .items_center()
        .gap(px(4.))
        .w_full()
        .px(px(8.))
        .pb(px(8.))
        .overflow_x_scroll();

    for tab in &model.tabs {
        let id = tab.id;
        let on_select = actions.on_select_tab.clone();
        let on_close = actions.on_close_tab.clone();
        let title = if tab.title.is_empty() {
            "New tab".into()
        } else {
            tab.title.clone()
        };
        let mut btn = Button::new(("browser-tab", id as usize))
            .with_size(Size::Sm)
            .label(title);
        btn = if tab.active {
            btn.primary()
        } else {
            btn.ghost()
        };
        let tab_btn = btn
            .on_click(move |_, _, _| {
                if let Some(cb) = &on_select {
                    cb(id);
                }
            })
            .into_themed(cx);
        let close = Button::new(("browser-tab-close", id as usize))
            .ghost()
            .with_size(Size::Sm)
            .label("x")
            .on_click(move |_, _, _| {
                if let Some(cb) = &on_close {
                    cb(id);
                }
            })
            .into_themed(cx);
        row = row.child(
            div()
                .id(("browser-tab-wrap", id as usize))
                .flex()
                .flex_row()
                .items_center()
                .gap(px(2.))
                .child(tab_btn)
                .child(close),
        );
    }
    row
}

/// Bookmarks row under the tabs (KUI ghost buttons).
pub fn bookmark_strip(
    model: &ChromeModel,
    actions: &ChromeActions,
    cx: &App,
) -> Stateful<gpui::Div> {
    let mut row = div()
        .id("kstudio-browser-kui-bookmarks")
        .flex()
        .flex_row()
        .items_center()
        .gap(px(4.))
        .w_full()
        .px(px(8.))
        .pb(px(6.))
        .overflow_x_scroll();
    if model.bookmarks.is_empty() {
        return row;
    }
    for (i, mark) in model.bookmarks.iter().enumerate() {
        let url = mark.url.clone();
        let on_open = actions.on_open_bookmark.clone();
        let label = if mark.title.is_empty() {
            mark.url.clone()
        } else {
            mark.title.clone()
        };
        row = row.child(
            Button::new(("browser-bookmark-chip", i))
                .ghost()
                .with_size(Size::Sm)
                .label(label)
                .on_click(move |_, _, _| {
                    if let Some(cb) = &on_open {
                        cb(&url);
                    }
                })
                .into_themed(cx),
        );
    }
    row
}

/// Initialize KUI theme globals for a host or test app.
pub fn init_chrome(cx: &mut App) {
    kui::init(cx);
}

/// GPUI root for the companion chrome strip.
pub struct BrowserChrome {
    model: ChromeModel,
    actions: ChromeActions,
    omnibox: Option<Entity<SearchField>>,
    _omnibox_sub: Option<Subscription>,
}

impl BrowserChrome {
    pub fn new(model: ChromeModel) -> Self {
        Self {
            model,
            actions: ChromeActions::default(),
            omnibox: None,
            _omnibox_sub: None,
        }
    }

    pub fn with_actions(mut self, actions: ChromeActions) -> Self {
        self.actions = actions;
        self
    }

    /// Attach a native KUI SearchField omnibox (needs a live Window).
    pub fn with_omnibox(mut self, window: &mut Window, cx: &mut Context<Self>) -> Self {
        let url = self.model.url.clone();
        let field = cx.new(|cx| {
            SearchField::new("browser-omnibox", "Address", window, cx)
                .with_value(url, window, cx)
                .with_placeholder("Enter address", cx)
        });
        let on_go = self.actions.on_go.clone();
        let sub = cx.subscribe(&field, move |_this, field, ev: &FieldEvent, cx| {
            if matches!(ev, FieldEvent::Submitted) {
                if let Some(cb) = &on_go {
                    cb(field.read(cx).value(cx));
                }
            }
        });
        self.omnibox = Some(field);
        self._omnibox_sub = Some(sub);
        self
    }

    pub fn set_model(&mut self, model: ChromeModel, cx: &mut Context<Self>) {
        self.model = model;
        cx.notify();
    }
}

impl Render for BrowserChrome {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        // Keep SearchField text aligned with host pushes when not focused.
        if let Some(field) = &self.omnibox {
            let url = self.model.url.clone();
            let focused = field.read(cx).focus_handle(cx).is_focused(window);
            if !focused && field.read(cx).value(cx) != url {
                field.update(cx, |f, cx| f.set_value(url, window, cx));
            }
        }
        let bg = Theme::global(cx).tokens.colors.background;
        div()
            .id("kstudio-browser-kui-root")
            .size_full()
            .flex()
            .flex_col()
            .bg(bg)
            .child(toolbar_with_actions(
                &self.model,
                &self.actions,
                self.omnibox.clone(),
                cx,
            ))
            .child(tab_strip(&self.model, &self.actions, cx))
            .child(bookmark_strip(&self.model, &self.actions, cx))
    }
}

/// Parse `id|title|0or1;id|title|0or1` tab wire format from the HTML host.
pub fn parse_tabs_wire(raw: &str) -> Vec<TabInfo> {
    let mut out = Vec::new();
    for part in raw.split(';') {
        let part = part.trim();
        if part.is_empty() {
            continue;
        }
        let mut bits = part.splitn(3, '|');
        let Some(id_s) = bits.next() else { continue };
        let Some(title) = bits.next() else { continue };
        let active = bits.next().is_some_and(|a| a == "1");
        let Ok(id) = id_s.parse::<u32>() else { continue };
        out.push(TabInfo {
            id,
            title: title.to_string(),
            active,
        });
    }
    out
}

/// Parse `title|url;title|url` bookmark wire format.
pub fn parse_bookmarks_wire(raw: &str) -> Vec<BookmarkInfo> {
    let mut out = Vec::new();
    for part in raw.split(';') {
        let part = part.trim();
        if part.is_empty() {
            continue;
        }
        let mut bits = part.splitn(2, '|');
        let Some(title) = bits.next() else { continue };
        let Some(url) = bits.next() else { continue };
        if url.is_empty() {
            continue;
        }
        out.push(BookmarkInfo {
            title: title.to_string(),
            url: url.to_string(),
        });
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use gpui::TestAppContext;

    #[gpui::test]
    fn toolbar_builds_with_kui_buttons(cx: &mut TestAppContext) {
        cx.update(|cx| {
            init_chrome(cx);
            let model = ChromeModel {
                url: "https://example.com".into(),
                can_back: true,
                can_forward: false,
                loading: false,
                bookmarked: false,
                tabs: vec![TabInfo {
                    id: 1,
                    title: "Example".into(),
                    active: true,
                }],
                bookmarks: vec![],
            };
            let _ = toolbar(&model, cx);
            let _ = tab_strip(&model, &ChromeActions::default(), cx);
            let _ = toolbar_with_actions(&model, &ChromeActions::default(), None, cx);
        });
    }

    #[test]
    fn parses_tab_wire() {
        let tabs = parse_tabs_wire("1|Example|1;2|Docs|0");
        assert_eq!(tabs.len(), 2);
        assert_eq!(tabs[0].id, 1);
        assert!(tabs[0].active);
        assert!(!tabs[1].active);
    }
}

#[cfg(target_family = "wasm")]
mod wasm_api {
    use super::*;
    use gpui::{AsyncApp, Bounds, WindowBounds, WindowHandle, WindowOptions, size};
    use kui::foundation::ThemeMode;
    use std::cell::RefCell;
    use std::rc::Rc;
    use wasm_bindgen::prelude::*;

    struct ChromeHost {
        app: AsyncApp,
        window: WindowHandle<BrowserChrome>,
    }

    thread_local! {
        static HOST: RefCell<Option<ChromeHost>> = const { RefCell::new(None) };
    }

    #[wasm_bindgen(inline_js = "
        function host(){ try { return window.parent && window.parent !== window ? window.parent : window; } catch { return window; } }
        export function bridgeGo(url){ host().__kstudioBrowser?.go?.(url); }
        export function bridgeBack(){ host().__kstudioBrowser?.back?.(); }
        export function bridgeForward(){ host().__kstudioBrowser?.forward?.(); }
        export function bridgeReload(){ host().__kstudioBrowser?.reload?.(); }
        export function bridgeStop(){ host().__kstudioBrowser?.stop?.(); }
        export function bridgeNewTab(){ host().__kstudioBrowser?.newTab?.(); }
        export function bridgeBookmark(){ host().__kstudioBrowser?.bookmark?.(); }
        export function bridgeSelectTab(id){ host().__kstudioBrowser?.selectTab?.(String(id)); }
        export function bridgeCloseTab(id){ host().__kstudioBrowser?.closeTab?.(String(id)); }
        export function bridgeOpenBookmark(url){ host().__kstudioBrowser?.openBookmark?.(url); }
        export function bridgeFocusOmnibox(){ host().__kstudioBrowser?.focusOmnibox?.(); }
        export function bridgeFind(){ host().__kstudioBrowser?.find?.(); }
        export function bridgeReady(version){ host().__kstudioBrowser?.kuiReady?.(version); }
    ")]
    extern "C" {
        #[wasm_bindgen(js_name = bridgeGo)]
        fn bridge_go(url: &str);
        #[wasm_bindgen(js_name = bridgeBack)]
        fn bridge_back();
        #[wasm_bindgen(js_name = bridgeForward)]
        fn bridge_forward();
        #[wasm_bindgen(js_name = bridgeReload)]
        fn bridge_reload();
        #[wasm_bindgen(js_name = bridgeStop)]
        fn bridge_stop();
        #[wasm_bindgen(js_name = bridgeNewTab)]
        fn bridge_new_tab();
        #[wasm_bindgen(js_name = bridgeBookmark)]
        fn bridge_bookmark();
        #[wasm_bindgen(js_name = bridgeSelectTab)]
        fn bridge_select_tab(id: u32);
        #[wasm_bindgen(js_name = bridgeCloseTab)]
        fn bridge_close_tab(id: u32);
        #[wasm_bindgen(js_name = bridgeOpenBookmark)]
        fn bridge_open_bookmark(url: &str);
        #[wasm_bindgen(js_name = bridgeFocusOmnibox)]
        fn bridge_focus_omnibox();
        #[wasm_bindgen(js_name = bridgeFind)]
        fn bridge_find();
        #[wasm_bindgen(js_name = bridgeReady)]
        fn bridge_ready(version: &str);
    }

    /// Probe export so Electrobun/mainview can detect the KUI chrome package.
    #[wasm_bindgen(js_name = kuiChromeVersion)]
    pub fn kui_chrome_version() -> String {
        env!("CARGO_PKG_VERSION").into()
    }

    /// Push URL + tabs wire into the live KUI chrome (from the parent mainview).
    #[wasm_bindgen(js_name = setChromeState)]
    pub fn set_chrome_state(
        url: String,
        can_back: bool,
        can_forward: bool,
        loading: bool,
        bookmarked: bool,
        tabs_wire: String,
        bookmarks_wire: String,
    ) {
        let tabs = parse_tabs_wire(&tabs_wire);
        let bookmarks = parse_bookmarks_wire(&bookmarks_wire);
        HOST.with(|cell| {
            let host = cell.borrow();
            let Some(host) = host.as_ref() else {
                return;
            };
            let _ = host.app.update(|cx| {
                let _ = host.window.update(cx, |chrome, _w, cx| {
                    chrome.set_model(
                        ChromeModel {
                            url,
                            can_back,
                            can_forward,
                            loading,
                            bookmarked,
                            tabs,
                            bookmarks,
                        },
                        cx,
                    );
                });
            });
        });
    }

    /// Boot a KUI GPUI window with the browser toolbar + tabs (Phase C/D/E host).
    #[wasm_bindgen(js_name = startBrowserChrome)]
    pub fn start_browser_chrome(url: String, dark: bool) {
        std::panic::set_hook(Box::new(console_error_panic_hook::hook));
        gpui_platform::web_init();
        gpui_platform::application().run(move |cx: &mut App| {
            let _ = cx.text_system().add_fonts(vec![std::borrow::Cow::Borrowed(
                include_bytes!("../assets/NotoSans-Regular.ttf"),
            )]);
            init_chrome(cx);
            Theme::global_mut(cx).set_mode(if dark {
                ThemeMode::Dark
            } else {
                ThemeMode::Light
            });
            let model = ChromeModel {
                url,
                tabs: vec![TabInfo {
                    id: 1,
                    title: "New tab".into(),
                    active: true,
                }],
                ..ChromeModel::default()
            };
            let actions = ChromeActions {
                on_go: Some(Rc::new(|u| bridge_go(u))),
                on_back: Some(Rc::new(|| bridge_back())),
                on_forward: Some(Rc::new(|| bridge_forward())),
                on_reload: Some(Rc::new(|| bridge_reload())),
                on_stop: Some(Rc::new(|| bridge_stop())),
                on_new_tab: Some(Rc::new(|| bridge_new_tab())),
                on_bookmark: Some(Rc::new(|| bridge_bookmark())),
                on_select_tab: Some(Rc::new(|id| bridge_select_tab(id))),
                on_close_tab: Some(Rc::new(|id| bridge_close_tab(id))),
                on_open_bookmark: Some(Rc::new(|u| bridge_open_bookmark(u))),
                on_focus_omnibox: Some(Rc::new(|| bridge_focus_omnibox())),
                on_find: Some(Rc::new(|| bridge_find())),
            };
            let bounds = Bounds::centered(None, size(px(1100.), px(144.)), cx);
            let window = cx
                .open_window(
                    WindowOptions {
                        window_bounds: Some(WindowBounds::Windowed(bounds)),
                        ..Default::default()
                    },
                    move |w, cx| {
                        cx.new(|cx| {
                            BrowserChrome::new(model)
                                .with_actions(actions)
                                .with_omnibox(w, cx)
                        })
                    },
                )
                .expect("open KUI browser chrome");
            HOST.set(Some(ChromeHost {
                app: cx.to_async(),
                window,
            }));
            cx.activate(true);
            bridge_ready(env!("CARGO_PKG_VERSION"));
        });
    }
}
