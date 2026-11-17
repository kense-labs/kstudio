//! The native window, built with GPUI (Zed's UI framework).

mod about;
mod activity;
mod arc;
mod activity_bar;
mod assets;
mod browser;
mod box_dialog;
mod boxes;
mod cloud_dialog;
mod compose;
mod desktop;
mod detail;
mod dialogs;
mod files;
mod format;
mod frame;
mod github;
mod hosted;
mod input;
mod kit;
mod limits;
mod logs;
mod menu;
mod move_dialog;
mod overview;
mod palette;
mod panes;
mod ports;
mod root;
mod run;
mod runtime;
mod runtime_probe;
mod schedule_dialog;
mod schedules;
mod services;
mod sessions;
mod settings;
mod shortcuts;
mod table;
mod terminal;
mod toast;
mod theme;
mod themes;
mod tray;
mod updates;
mod usage;
mod vm_dialog;
mod workspaces;
mod workflow;

use std::sync::Arc;

use gpui::{
    App, Application, Bounds, DisplayId, Focusable, Pixels, Size, TitlebarOptions, Window,
    WindowBounds, WindowOptions, point, prelude::*, px, size,
};

use crate::fleet::Engine;
use root::{Quit, Root};
use theme::Appearance;

pub fn run(
    engine: Arc<Engine>,
    initial_view: Option<String>,
    listener: Option<crate::instance::Listener>,
) {
    if let Some(listener) = listener {
        listener.serve(|request| {
            command(match request {
                crate::instance::Request::Show => AppCommand::Show,
                crate::instance::Request::Quit => AppCommand::Quit,
                crate::instance::Request::UpdateQuit{pid,nonce} => AppCommand::UpdateQuit{pid,nonce},
            })
        });
    }
    // After starting over (see `start_afresh`): the page the window was on.
    let initial_view = match (
        initial_view,
        std::env::var("KSTUDIO_REOPEN_VIEW")
            .ok()
            .filter(|v| !v.is_empty()),
    ) {
        (Some(view), Some(page)) => Some(format!("{view},{page}")),
        (view, page) => view.or(page),
    };
    // What a test run asked of its windows, for when one opens again.
    let window_options = initial_view.as_deref().map(|v| {
        v.split(',')
            .map(str::trim)
            .filter(|p| p.starts_with("size:") || p.starts_with("display:") || *p == "tray")
            .collect::<Vec<_>>()
            .join(",")
    });
    let mut view = initial_view;
    let mut reopened = 0;
    loop {
        run_app(engine.clone(), view);
        // A Mac never gets here, and on Windows this is the end. GPUI on Linux
        // ends with its last window (and has no window to hide, on Wayland), so
        // with the tray there the engine carries on, and a new app opens the
        // window when it's wanted.
        if !cfg!(target_os = "linux") || !wait_to_reopen(&engine) {
            return;
        }
        reopened += 1;
        // Each app leaves its parked threads behind, and a little memory.
        if reopened >= REOPENS_PER_PROCESS {
            start_afresh();
        }
        view = window_options.clone();
    }
}

/// How often the window opens again before the process starts over, on Linux.
const REOPENS_PER_PROCESS: u32 = 12;

fn run_app(engine: Arc<Engine>, initial_view: Option<String>) {
    // Bare `kstudio` → Dock shows "kstudio". Re-exec via a cache KStudio.app
    // so the tile is labeled "KStudio" (same as the shipped .app).
    assets::relaunch_from_named_app_if_bare();
    let app = Application::new().with_assets(assets::Assets);
    // The Dock icon clicked, or KStudio opened again, with no window showing.
    app.on_reopen(show_main_window);
    app.run(move |cx: &mut App| {
        #[cfg(target_os = "macos")]
        if initial_view.as_deref().is_some_and(|v| v.split(',').any(|p| p.trim() == "display:builtin")) {
            use cocoa::appkit::{NSApp, NSApplication, NSApplicationActivationPolicy::NSApplicationActivationPolicyAccessory};
            // GPUI resets LSUIElement to Regular before this callback.
            unsafe { NSApp().setActivationPolicy_(NSApplicationActivationPolicyAccessory); }
        }
        assets::load_fonts(cx);
        assets::set_dock_icon();
        keep_from_napping();
        // The look lives in config.toml ([ui]); demo mode keeps it in memory.
        let prefs_path = (!engine.is_demo()).then(|| engine.paths().config.clone());
        let appearance = Appearance::load(prefs_path);
        let wants_tray = appearance.tray;
        cx.set_global(appearance.resolve(cx.window_appearance()));
        cx.set_global(appearance);
        input::bind_keys(cx);
        box_dialog::bind_keys(cx);
        terminal::bind_keys(cx);
        desktop::bind_keys(cx);
        root::bind_keys(cx);
        cx.on_action(|_: &Quit, cx| quit(cx));
        cx.on_app_quit(|cx| {
            #[cfg(windows)]
            tray::stop();
            cx.background_executor()
                .timer(std::time::Duration::from_millis(90))
        })
        .detach();
        root::bind_app_actions(cx);
        cx.set_menus(root::menus());
        updates::start(engine.clone(), cx);
        if updates::blocking(cx).is_none(){engine.start_cloud_idle_watch();}
        // A test window (`--view display:builtin`) doesn't add an icon, unless
        // it's there to test the icon (`--view tray`).
        let has_token = |token: &str| {
            initial_view
                .as_deref()
                .is_some_and(|v| v.split(',').any(|p| p.trim() == token))
        };
        if wants_tray && (!has_token("display:builtin") || has_token("tray")) {
            tray::start(engine.clone(), cx);
        }
        let takes_focus = !has_token("display:builtin");
        if open_main_window(engine.clone(), initial_view.as_deref(), cx).is_none() {
            quit(cx);
            return;
        }
        // With no window left, there's nothing to come back to, unless the tray
        // is there. (On a Mac and Windows the main window is hidden then, so
        // this only happens on Linux, where the app itself ends: see `run`.)
        cx.on_window_closed(|cx| {
            if cx.windows().is_empty() && !(cfg!(target_os = "linux") && tray::available()) {
                quit(cx);
            }
        })
        .detach();
        // What the tray and later launches ask for.
        cx.spawn(async move |cx| {
            let mut changed = commands().1.subscribe();
            loop {
                while let Some(next) = next_command() {
                    if cx.update(|cx| run_command(next, cx)).is_err() {
                        return;
                    }
                }
                if changed.changed().await.is_err() {
                    return;
                }
            }
        })
        .detach();
        if takes_focus {
            cx.activate(true);
        }
    });
}

/// Opens the main window: at launch, and again on Linux, where closing it
/// really closes it. None if it can't.
/// Gap between macOS's traffic lights. The system uses ~23pt, which makes the
/// three 14pt lights a ~60pt cluster; 16pt gives ~46pt, so the cluster fits
/// inside the compact ActivityBar with a margin on both sides.
#[cfg(target_os = "macos")]
const LIGHTS_GAP: f64 = 16.;

/// Pull the miniaturize and zoom buttons closer to the close button. GPUI's
/// `move_traffic_light` reads `min.origin.x - close.origin.x` from the live
/// button frames whenever it repositions them (resize, title change,
/// activation), so it keeps this compact spacing afterwards. Called from the
/// ActivityBar's render; the check is idempotent, so AppKit putting the
/// buttons back (fullscreen, tab bar) is corrected on the next frame.
/// Without it the system cluster is wider than the rail and the green light
/// crosses into the sidebar.
#[allow(unexpected_cfgs)] // objc's msg_send! checks a cfg this crate doesn't declare
fn compact_traffic_lights(window: &Window) {
    #[cfg(target_os = "macos")]
    unsafe {
        use objc::runtime::Object;
        use objc::{msg_send, sel, sel_impl};
        use raw_window_handle::{HasWindowHandle, RawWindowHandle};

        #[repr(C)]
        #[derive(Clone, Copy)]
        struct Point {
            x: f64,
            y: f64,
        }
        #[repr(C)]
        #[derive(Clone, Copy)]
        struct Size {
            width: f64,
            height: f64,
        }
        #[repr(C)]
        #[derive(Clone, Copy)]
        struct Rect {
            origin: Point,
            size: Size,
        }

        let Ok(handle) = HasWindowHandle::window_handle(window) else {
            return;
        };
        let RawWindowHandle::AppKit(h) = handle.as_raw() else {
            return;
        };
        let view = h.ns_view.as_ptr() as *mut Object;
        let ns_window: *mut Object = msg_send![view, window];
        if ns_window.is_null() {
            return;
        }
        // NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton.
        let close: *mut Object = msg_send![ns_window, standardWindowButton: 0u64];
        let min: *mut Object = msg_send![ns_window, standardWindowButton: 1u64];
        let zoom: *mut Object = msg_send![ns_window, standardWindowButton: 2u64];
        if close.is_null() || min.is_null() || zoom.is_null() {
            return;
        }
        let first: Rect = msg_send![close, frame];
        let min_frame: Rect = msg_send![min, frame];
        // Idempotent: AppKit may put the buttons back (fullscreen, tab bar).
        if (min_frame.origin.x - first.origin.x - LIGHTS_GAP).abs() < 0.5 {
            return;
        }
        for (kind, button) in [(1u64, min), (2u64, zoom)] {
            let mut frame: Rect = msg_send![button, frame];
            frame.origin.x = first.origin.x + LIGHTS_GAP * kind as f64;
            let _: () = msg_send![button, setFrame: frame];
        }
    }
    #[cfg(not(target_os = "macos"))]
    let _ = window;
}

/// True when any part of `rect` still lands on one of the live screens.
/// Pure so the "unplugged display" case can be tested without a GPUI window.
fn overlaps_screen(rect: &Bounds<Pixels>, screen: &Bounds<Pixels>) -> bool {
    rect.origin.x < screen.origin.x + screen.size.width
        && rect.origin.x + rect.size.width > screen.origin.x
        && rect.origin.y < screen.origin.y + screen.size.height
        && rect.origin.y + rect.size.height > screen.origin.y
}

/// Restoring saved bounds verbatim can put a window back on a display that
/// was unplugged (it was dragged there before quitting). macOS and Windows
/// usually relocate such a window, GPUI does not; keep at least an overlap
/// with a live screen, otherwise re-centre.
fn on_screen_bounds(
    bounds: WindowBounds,
    default_size: Size<Pixels>,
    display: Option<DisplayId>,
    cx: &App,
) -> WindowBounds {
    let WindowBounds::Windowed(rect) = bounds else {
        return bounds;
    };
    let visible = cx
        .displays()
        .into_iter()
        .any(|d| overlaps_screen(&rect, &d.bounds()));
    if visible {
        bounds
    } else {
        WindowBounds::Windowed(Bounds::centered(display, default_size, cx))
    }
}

fn open_main_window(engine: Arc<Engine>, view: Option<&str>, cx: &mut App) -> Option<()> {
    let has_token = |token: &str| view.is_some_and(|v| v.split(',').any(|p| p.trim() == token));
    // `--view size:960x640` (screenshots and layout checks) overrides the default size.
    let (w, h) = view
        .and_then(|v| v.split(',').find_map(|p| p.trim().strip_prefix("size:")))
        .and_then(|s| s.split_once('x'))
        .and_then(|(w, h)| Some((w.parse::<f32>().ok()?, h.parse::<f32>().ok()?)))
        .unwrap_or((1380., 880.));
    // `--view display:builtin` puts the window on the laptop's own screen
    // (test runs stay off the main monitor); otherwise the primary display.
    let wants_builtin = has_token("display:builtin");
    let display = wants_builtin.then(|| builtin_display(cx)).flatten();
    // No bigger than the screen it opens on (a laptop's, a VM's 1280×800).
    let screen = display
        .and_then(|id| cx.find_display(id))
        .or_else(|| cx.primary_display())
        .map(|d| d.bounds().size);
    let (w, h) = match screen {
        // (Room for Windows' taskbar, the Dock, a panel.)
        Some(s) => (
            w.min(f32::from(s.width) * 0.94).max(640.),
            h.min(f32::from(s.height) * 0.86).max(480.),
        ),
        None => (w, h),
    };
    let left = left_as_it_was().lock().unwrap().take();
    let default_size = size(px(w), px(h));
    let bounds = left.as_ref().and_then(|l| l.bounds).unwrap_or_else(|| {
        WindowBounds::Windowed(Bounds::centered(display, default_size, cx))
    });
    let bounds = on_screen_bounds(bounds, default_size, display, cx);
    // macOS 26 draws 14pt traffic lights 23pt apart: a ~60pt cluster, wider
    // than the compact rail. `compact_traffic_lights` pulls them to 16pt
    // apart (~46pt total), and GPUI keeps that spacing on later resizes.
    // Center that cluster in the rail, ~15px from the content top.
    const LIGHTS_CLUSTER: f32 = 46.;
    let lights_x = ((activity_bar::WIDTH - LIGHTS_CLUSTER) / 2.).max(0.);
    let titlebar = if cfg!(target_os = "macos") {
        TitlebarOptions {
            title: Some("KStudio".into()),
            appears_transparent: true,
            traffic_light_position: Some(point(px(lights_x), px(15.))),
        }
    } else {
        TitlebarOptions {
            title: Some("KStudio".into()),
            appears_transparent: false,
            traffic_light_position: None,
        }
    };
    let window = cx.open_window(
        WindowOptions {
            window_bounds: Some(bounds),
            display_id: display,
            titlebar: Some(titlebar),
            window_min_size: Some(size(px(960.), px(600.))),
            app_id: Some("kstudio".into()),
            window_decorations: frame::requested(),
            // A test window (on the laptop's screen) doesn't take the keyboard
            // from whatever the user is typing in.
            focus: !wants_builtin,
            ..Default::default()
        },
        |window, cx| {
            // GPUI gives Wayland no title from the options: without one, a
            // dock or app switcher shows "unknown".
            window.set_window_title("KStudio");
            theme::apply(window, cx);
            let view_entity = cx.new(|cx| Root::new(engine.clone(), window, cx));
            window.focus(&view_entity.focus_handle(cx));
            if let Some(v) = view {
                // Comma-separated, e.g. "theme:gruvbox-light,machine:mac-studio".
                view_entity.update(cx, |ws, cx| {
                    v.split(',')
                        .for_each(|v| ws.open_view(v.trim(), window, cx))
                });
            }
            if let Some(left) = left {
                view_entity.update(cx, |root, cx| root.go_back_to(left, window, cx));
            }
            // The Dock or the tray brings the window back, so closing only hides
            // it. Without the tray on Windows, closing it quits. On Linux it
            // really closes, either way (see `run`).
            if !cfg!(target_os = "linux") {
                window.on_window_should_close(cx, |window, cx| {
                    let hide = cfg!(target_os = "macos") || tray::available();
                    if hide {
                        hide_main_window(window, cx);
                    }
                    !hide
                });
            }
            view_entity
        },
    );
    let window = match window {
        Ok(window) => window,
        Err(e) => {
            tracing::error!("无法打开窗口：{e:#}");
            return None;
        }
    };
    cx.set_global(MainWindow {
        handle: window,
        engine,
        takes_focus: !wants_builtin,
        options: view.map(str::to_string),
    });
    Some(())
}

/// The app's main window, for bringing it back.
struct MainWindow {
    handle: gpui::WindowHandle<Root>,
    engine: Arc<Engine>,
    /// Not a test window (see `--view display:builtin`).
    takes_focus: bool,
    /// What it was opened with, for opening it again.
    options: Option<String>,
}

impl gpui::Global for MainWindow {}

/// Brings the main window back as it was left, in front of the others.
fn show_main_window(cx: &mut App) {
    let Some(main) = cx.try_global::<MainWindow>() else {
        return;
    };
    let (handle, takes_focus) = (main.handle, main.takes_focus);
    let shown = handle.update(cx, |root, window, cx| {
        order_in(window);
        root.window_shown(window, cx);
        if takes_focus {
            window.activate_window();
        }
    });
    // It really closed, with another window of ours keeping the app going (on Linux).
    if shown.is_err() {
        let (engine, options) = (main_engine(cx), cx.global::<MainWindow>().options.clone());
        // Only its window options: `go_back_to` finds the page.
        let options = options.map(|o| {
            o.split(',')
                .map(str::trim)
                .filter(|p| p.starts_with("display:"))
                .collect::<Vec<_>>()
                .join(",")
        });
        let _ = open_main_window(engine, options.as_deref(), cx);
    }
    if takes_focus {
        cx.activate(true);
    }
}

fn main_engine(cx: &App) -> Arc<Engine> {
    cx.global::<MainWindow>().engine.clone()
}

/// What the tray and later launches ask of the app.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum AppCommand {
    Show,
    OpenSession(String),
    Quit,
    UpdateQuit{pid:u32,nonce:String},
}

/// They wait in a queue, because they can come with no app running to take them
/// (on Linux, with the window closed), and a number changes for each.
fn commands() -> &'static (
    std::sync::Mutex<std::collections::VecDeque<AppCommand>>,
    tokio::sync::watch::Sender<u64>,
) {
    static COMMANDS: std::sync::OnceLock<(
        std::sync::Mutex<std::collections::VecDeque<AppCommand>>,
        tokio::sync::watch::Sender<u64>,
    )> = std::sync::OnceLock::new();
    COMMANDS.get_or_init(|| (Default::default(), tokio::sync::watch::Sender::new(0)))
}

pub(crate) fn command(next: AppCommand) {
    let (queue, changed) = commands();
    queue.lock().unwrap().push_back(next);
    changed.send_modify(|n| *n = n.wrapping_add(1));
}

fn next_command() -> Option<AppCommand> {
    commands().0.lock().unwrap().pop_front()
}

fn run_command(next: AppCommand, cx: &mut App) {
    match next {
        AppCommand::Show => show_main_window(cx),
        AppCommand::OpenSession(id) => {
            show_main_window(cx);
            with_root(cx, |root, window, cx| {
                root.navigate(root::Route::Session(id), window, cx)
            });
        }
        AppCommand::Quit => quit(cx),
        AppCommand::UpdateQuit{pid,nonce} => {
            if pid==std::process::id() && updates::pending_nonce(cx,&nonce) {quit(cx);}
        },
    }
}

fn with_root(cx: &mut App, f: impl FnOnce(&mut Root, &mut gpui::Window, &mut gpui::Context<Root>)) {
    if let Some(handle) = cx.try_global::<MainWindow>().map(|main| main.handle) {
        let _ = handle.update(cx, f);
    }
}

/// The user asked to quit, as opposed to the last window closing.
static QUITTING: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

fn quit(cx: &mut App) {
    QUITTING.store(true, std::sync::atomic::Ordering::SeqCst);
    cx.quit();
}

/// What a window that really closed (on Linux) comes back to.
fn left_as_it_was() -> &'static std::sync::Mutex<Option<root::Left>> {
    static LEFT: std::sync::Mutex<Option<root::Left>> = std::sync::Mutex::new(None);
    &LEFT
}

/// How long the tray may be gone before the window comes back: a desktop shell
/// restarting brings it back itself.
const TRAY_GONE_FOR: std::time::Duration = std::time::Duration::from_secs(5);

/// With no app running (Linux, the window closed), waits until the window is
/// wanted again. False when the app should end instead. A window closed with no
/// tray to bring it back ends the app; if the tray goes away later, the window
/// comes back, so it's never out of reach.
fn wait_to_reopen(engine: &Engine) -> bool {
    use std::sync::atomic::Ordering;
    if QUITTING.load(Ordering::SeqCst) || !tray::available() {
        return false;
    }
    engine.runtime().block_on(async {
        let mut changed = commands().1.subscribe();
        let mut gone_since = None;
        loop {
            {
                let queue = commands().0.lock().unwrap();
                if queue.contains(&AppCommand::Quit) {
                    return false;
                }
                if !queue.is_empty() {
                    return true;
                }
            }
            gone_since = if tray::available() {
                None
            } else {
                gone_since.or(Some(std::time::Instant::now()))
            };
            if gone_since.is_some_and(|at| at.elapsed() >= TRAY_GONE_FOR) {
                return true;
            }
            tokio::select! {
                _ = changed.changed() => {}
                _ = tokio::time::sleep(std::time::Duration::from_secs(1)) => {}
            }
        }
    })
}

/// Replaces this process with a new one of the same (see `REOPENS_PER_PROCESS`),
/// on the page the window was on. Links reconnect; forwards open again.
#[cfg(target_os = "linux")]
fn start_afresh() {
    use std::os::unix::process::CommandExt;
    let Ok(exe) = std::env::current_exe() else {
        return;
    };
    let mut view = left_as_it_was()
        .lock()
        .unwrap()
        .as_ref()
        .map(root::Left::as_view)
        .unwrap_or_default();
    view.retain(|v| !v.is_empty());
    // Pairing links have already been dealt with.
    let args: Vec<_> = std::env::args_os()
        .skip(1)
        .filter(|a| !a.to_string_lossy().starts_with("kstudio://"))
        .collect();
    let error = std::process::Command::new(exe)
        .args(args)
        .env("KSTUDIO_REOPEN_VIEW", view.join(","))
        .exec();
    tracing::warn!("正在重新启动：{error}");
}

#[cfg(not(target_os = "linux"))]
fn start_afresh() {}

/// Keeps App Nap off for as long as the app runs. Minutes after its windows go
/// out of sight, it would hold back the app's timers by a minute or more, and
/// machine checks, connections and forwards with them. The Mac can still sleep.
#[cfg(target_os = "macos")]
#[allow(unexpected_cfgs)] // objc's msg_send! checks a cfg this crate doesn't declare
fn keep_from_napping() {
    use cocoa::base::{id, nil};
    use cocoa::foundation::NSString;
    use objc::{class, msg_send, sel, sel_impl};
    // NSActivityUserInitiatedAllowingIdleSystemSleep.
    const OPTIONS: u64 = 0x00EF_FFFF;
    unsafe {
        let info: id = msg_send![class!(NSProcessInfo), processInfo];
        let reason = NSString::alloc(nil).init_str("随时掌握机器状态");
        let activity: id = msg_send![info, beginActivityWithOptions: OPTIONS reason: reason];
        // Never ended: it lasts until the app quits.
        let _: id = msg_send![activity, retain];
    }
}

#[cfg(not(target_os = "macos"))]
fn keep_from_napping() {}

/// Closes the main window on a Mac, or on Windows with the tray: it goes out of
/// sight with everything in it (`show_main_window` brings it back), and the app
/// keeps running until it's told to quit.
fn hide_main_window(window: &mut gpui::Window, cx: &mut App) {
    if let Some(Some(root)) = window.root::<Root>() {
        root.update(cx, |root, cx| root.window_hidden(cx));
    }
    if !cfg!(target_os = "macos") || !window.is_fullscreen() {
        order_out(window, cx);
        return;
    }
    // Hidden while it fills the screen, it would leave an empty Space behind.
    window.toggle_fullscreen();
    let handle = window.window_handle();
    cx.spawn(async move |cx| {
        for _ in 0..50 {
            cx.background_executor()
                .timer(std::time::Duration::from_millis(100))
                .await;
            if !handle
                .update(cx, |_, window, _| window.is_fullscreen())
                .unwrap_or(false)
            {
                break;
            }
        }
        // (The animation may still be finishing.)
        cx.background_executor()
            .timer(std::time::Duration::from_millis(700))
            .await;
        let _ = handle.update(cx, |_, window, cx| order_out(window, cx));
    })
    .detach();
}

#[cfg(target_os = "macos")]
#[allow(unexpected_cfgs)] // objc's msg_send! checks a cfg this crate doesn't declare
fn order_out(window: &gpui::Window, cx: &App) {
    use objc::runtime::Object;
    use objc::{msg_send, sel, sel_impl};
    use raw_window_handle::{HasWindowHandle, RawWindowHandle};
    let Ok(handle) = HasWindowHandle::window_handle(window) else {
        return;
    };
    let RawWindowHandle::AppKit(h) = handle.as_raw() else {
        return;
    };
    let view = h.ns_view.as_ptr() as *mut Object;
    let ns_window: *mut Object = unsafe { msg_send![view, window] };
    if ns_window.is_null() {
        return;
    }
    // Not from in here: another of the app's windows gets the keyboard at once,
    // and draws a frame then, which GPUI can't do while it's already busy.
    cx.foreground_executor()
        .spawn(async move {
            let _: () = unsafe { msg_send![ns_window, orderOut: std::ptr::null_mut::<Object>()] };
        })
        .detach();
}

#[cfg(windows)]
fn window_hwnd(window: &gpui::Window) -> Option<*mut std::ffi::c_void> {
    use raw_window_handle::{HasWindowHandle, RawWindowHandle};
    let handle = HasWindowHandle::window_handle(window).ok()?;
    let RawWindowHandle::Win32(h) = handle.as_raw() else {
        return None;
    };
    Some(h.hwnd.get() as *mut std::ffi::c_void)
}

#[cfg(windows)]
fn order_out(window: &gpui::Window, cx: &App) {
    use windows_sys::Win32::UI::WindowsAndMessaging::{SW_HIDE, ShowWindow};
    let Some(hwnd) = window_hwnd(window) else {
        return;
    };
    // (As on a Mac: not from in here. It would change which window is active.)
    let hwnd = hwnd as usize;
    cx.foreground_executor()
        .spawn(async move {
            unsafe { ShowWindow(hwnd as *mut std::ffi::c_void, SW_HIDE) };
        })
        .detach();
}

#[cfg(not(any(target_os = "macos", windows)))]
fn order_out(_: &gpui::Window, _: &App) {}

/// A hidden window, shown again. (`activate_window` does this itself on a Mac.)
#[cfg(windows)]
fn order_in(window: &gpui::Window) {
    use windows_sys::Win32::UI::WindowsAndMessaging::{SW_SHOW, ShowWindow};
    if let Some(hwnd) = window_hwnd(window) {
        unsafe { ShowWindow(hwnd, SW_SHOW) };
    }
}

#[cfg(not(windows))]
fn order_in(_: &gpui::Window) {}

/// This computer's clipboard right now: a number that changes with every
/// copy, and whether what's there is private (a password manager marks its
/// copies: per nspasteboard.org on a Mac, with Windows' clipboard-history
/// formats on Windows). None where that can't be told (Linux).
#[cfg(target_os = "macos")]
#[allow(unexpected_cfgs)] // objc's msg_send! checks a cfg this crate doesn't declare
pub(crate) fn pasteboard_state() -> Option<(i64, bool)> {
    unsafe {
        use objc::runtime::Object;
        use objc::{class, msg_send, sel, sel_impl};
        let pb: *mut Object = msg_send![class!(NSPasteboard), generalPasteboard];
        if pb.is_null() {
            return None;
        }
        let count: i64 = msg_send![pb, changeCount];
        let types: *mut Object = msg_send![pb, types];
        let mut private = false;
        if !types.is_null() {
            let n: usize = msg_send![types, count];
            for i in 0..n {
                let t: *mut Object = msg_send![types, objectAtIndex: i];
                let utf8: *const std::os::raw::c_char = msg_send![t, UTF8String];
                if utf8.is_null() {
                    continue;
                }
                let name = std::ffi::CStr::from_ptr(utf8).to_string_lossy();
                if [
                    "org.nspasteboard.ConcealedType",
                    "org.nspasteboard.TransientType",
                    "org.nspasteboard.AutoGeneratedType",
                    "com.agilebits.onepassword",
                ]
                .contains(&name.as_ref())
                {
                    private = true;
                }
            }
        }
        Some((count, private))
    }
}

/// Windows numbers clipboard changes. A copy that carries one of the formats
/// that keep it out of clipboard history and other devices counts as private.
/// (The last two hold a DWORD, 0 to keep it out; reading it would mean opening
/// the clipboard every few hundred milliseconds, in other programs' way.)
#[cfg(windows)]
pub(crate) fn pasteboard_state() -> Option<(i64, bool)> {
    use windows_sys::Win32::System::DataExchange::{
        GetClipboardSequenceNumber, IsClipboardFormatAvailable, RegisterClipboardFormatW,
    };
    let private = [
        "ExcludeClipboardContentFromMonitorProcessing",
        "CanIncludeInClipboardHistory",
        "CanUploadToCloudClipboard",
    ]
    .iter()
    .any(|name| {
        let wide: Vec<u16> = name.encode_utf16().chain(std::iter::once(0)).collect();
        let format = unsafe { RegisterClipboardFormatW(wide.as_ptr()) };
        format != 0 && unsafe { IsClipboardFormatAvailable(format) } != 0
    });
    Some((unsafe { GetClipboardSequenceNumber() } as i64, private))
}

/// Linux: GPUI says neither what kinds of data a copy holds nor when it
/// changed, so a password manager's copies (marked `x-kde-passwordManagerHint`)
/// can't be told from others here; they're shared like any text.
#[cfg(not(any(target_os = "macos", windows)))]
pub(crate) fn pasteboard_state() -> Option<(i64, bool)> {
    None
}

/// Brings up the Tailscale app (to turn it on or sign in). KStudio itself never
/// changes Tailscale's settings.
pub(crate) fn open_tailscale() {
    #[cfg(target_os = "macos")]
    let _ = std::process::Command::new("open")
        .args(["-a", "Tailscale"])
        .spawn();
    #[cfg(windows)]
    let _ = std::process::Command::new(r"C:\Program Files\Tailscale\tailscale-ipn.exe").spawn();
}

/// Whether `open_tailscale` can do anything here (Linux has no Tailscale app).
pub(crate) fn can_open_tailscale() -> bool {
    cfg!(any(target_os = "macos", windows))
}

/// The built-in display (a MacBook's own screen), when there is one.
#[cfg(target_os = "macos")]
fn builtin_display(cx: &App) -> Option<gpui::DisplayId> {
    #[link(name = "CoreGraphics", kind = "framework")]
    unsafe extern "C" {
        fn CGDisplayIsBuiltin(display: u32) -> i32;
    }
    cx.displays()
        .into_iter()
        .map(|d| d.id())
        .find(|id| unsafe { CGDisplayIsBuiltin(u32::from(*id)) != 0 })
}

#[cfg(not(target_os = "macos"))]
fn builtin_display(_: &App) -> Option<gpui::DisplayId> {
    None
}

/// The one entry point for dragging a window from our own title bar.
///
/// macOS, VS Code and Zed all treat the top strip as a single region: a press
/// moves the window, a double click zooms, a fullscreen window ignores it,
/// and controls inside the strip never start a drag. GPUI's
/// `start_window_move` is a no-op on macOS, so there we hand the live
/// `mouseDown` to AppKit; elsewhere GPUI asks the compositor to move us.
#[allow(unexpected_cfgs)] // objc's msg_send! checks a cfg this crate doesn't declare
pub(crate) fn title_bar_press(
    e: &gpui::MouseDownEvent,
    window: &mut gpui::Window,
    cx: &mut gpui::App,
) {
    // The press belongs to the window, not to a row or a second handler
    // behind the scrim. Buttons already stop propagation themselves.
    cx.stop_propagation();
    // A fullscreen window has no title bar; AppKit would otherwise try to
    // tear it out of fullscreen on a stray press. A merely zoomed/maximized
    // window keeps its title bar: macOS and Wayland both un-zoom and move it
    // when dragged, so that case must stay enabled.
    if window.is_fullscreen() {
        return;
    }
    // Ctrl+click is macOS's right click, never a drag.
    if e.modifiers.control {
        return;
    }
    // Double (or any further) click zooms. On macOS this respects the
    // system's AppleActionOnDoubleClick setting.
    if e.click_count >= 2 {
        if cfg!(target_os = "macos") {
            window.titlebar_double_click();
        } else {
            window.zoom_window();
        }
        return;
    }
    #[cfg(target_os = "macos")]
    unsafe {
        use objc::runtime::Object;
        use objc::{class, msg_send, sel, sel_impl};
        use raw_window_handle::{HasWindowHandle, RawWindowHandle};
        let Ok(handle) = HasWindowHandle::window_handle(&*window) else {
            return;
        };
        let RawWindowHandle::AppKit(h) = handle.as_raw() else {
            return;
        };
        let view = h.ns_view.as_ptr() as *mut Object;
        let ns_window: *mut Object = msg_send![view, window];
        let app: *mut Object = msg_send![class!(NSApplication), sharedApplication];
        let event: *mut Object = msg_send![app, currentEvent];
        // `currentEvent` is thread-global. Only a genuine mouse-down for
        // this very window can be handed to AppKit; a stale or foreign event
        // would make performWindowDragWithEvent: silently misbehave.
        if ns_window.is_null() || event.is_null() {
            return;
        }
        let event_window: *mut Object = msg_send![event, window];
        if event_window != ns_window {
            return;
        }
        let _: () = msg_send![ns_window, performWindowDragWithEvent: event];
    }
    #[cfg(not(target_os = "macos"))]
    window.start_window_move();
}

#[cfg(test)]
mod window_drag_tests {
    use super::*;
    use gpui::{point, size};

    fn rect(x: f32, y: f32, w: f32, h: f32) -> Bounds<Pixels> {
        Bounds {
            origin: point(px(x), px(y)),
            size: size(px(w), px(h)),
        }
    }

    #[test]
    fn a_window_dragged_fully_onto_a_second_display_is_still_visible() {
        let laptop = rect(0., 0., 1440., 900.);
        let external = rect(1440., 0., 1920., 1080.);
        let window = rect(1600., 120., 1000., 700.);
        assert!(overlaps_screen(&window, &external));
        assert!(!overlaps_screen(&window, &laptop));
    }

    #[test]
    fn unplugging_that_display_leaves_no_overlap() {
        let laptop = rect(0., 0., 1440., 900.);
        // The old external-display position must be rejected once only the
        // laptop remains, so on_screen_bounds re-centres the window.
        let orphan = rect(1600., 120., 1000., 700.);
        assert!(!overlaps_screen(&orphan, &laptop));
    }

    #[test]
    fn a_partly_off_screen_window_is_not_treated_as_lost() {
        let screen = rect(0., 0., 1440., 900.);
        assert!(overlaps_screen(&rect(1300., 800., 400., 300.), &screen));
        assert!(!overlaps_screen(&rect(1500., 0., 400., 300.), &screen));
        assert!(!overlaps_screen(&rect(0., 950., 400., 300.), &screen));
    }

    #[test]
    fn the_shared_title_bar_height_is_the_only_drag_band() {
        assert_eq!(super::activity_bar::TITLEBAR_HEIGHT, 44.);
    }
}

#[cfg(test)]
mod sidebar_layout_tests {
    use super::activity_bar::TITLEBAR_HEIGHT;
    use super::root::{NAV_GROUP_GAP, NAV_GROUP_HEIGHT, NAV_LIST_TOP_PAD};

    /// Approximate line box of the 11.5px group heading text; the rest of the
    /// 28px row is split evenly above and below by `items_center()`.
    const GROUP_TEXT_LINE: f32 = 14.;

    /// The first heading used to inherit both the list's top pad and the
    /// inter-group margin, leaving a large dead strip under the title band in
    /// both the 开发 and 运行时 sidebars.
    #[test]
    fn the_first_group_heading_sits_close_under_the_sidebar_header() {
        let inset = NAV_LIST_TOP_PAD + (NAV_GROUP_HEIGHT - GROUP_TEXT_LINE) / 2.;
        assert!(inset <= 12., "首行离侧边栏标题带过远：{inset}px");
    }

    #[test]
    fn only_subsequent_groups_keep_their_breathing_room() {
        assert_eq!(NAV_GROUP_GAP, 8.);
        assert!(NAV_LIST_TOP_PAD < NAV_GROUP_GAP, "顶部间距应小于分组间距");
    }

    #[test]
    fn shrinking_the_nav_pad_does_not_change_the_title_band() {
        assert_eq!(TITLEBAR_HEIGHT, 44.);
    }
}
