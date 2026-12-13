//! Entry point for `kstudio-installer`, KStudio's native GPUI custom installer.

#![forbid(unsafe_code)]

mod i18n;
mod install;
mod view;

use std::path::PathBuf;

use gpui::{App, Bounds, TitlebarOptions, WindowBounds, WindowOptions, point, prelude::*, px, size};
use gpui_platform::application;

use crate::i18n::Locale;
use crate::install::InstallOptions;
use crate::view::{AppearanceOverride, InstallerView};

fn background_desktop_check() -> bool {
    cfg!(target_os = "macos") && std::env::var_os("KSTUDIO_BACKGROUND_DESKTOP_CHECK").as_deref() == Some(std::ffi::OsStr::new("1"))
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.iter().any(|arg| arg == "--version" || arg == "-v") {
        if background_desktop_check() {
            println!("background-desktop-check-v1");
        }
        println!("kstudio-installer {}", env!("CARGO_PKG_VERSION"));
        return;
    }
    if args.iter().any(|arg| arg == "--help" || arg == "-h") {
        println!(
            "Usage: kstudio-installer [OPTIONS]\n\
             \n\
             Options:\n\
               --payload <PATH>         Install from a local archive or app bundle\n\
               --feed <URL>             Override the release feed JSON URL\n\
               --channel <NAME>         Release channel (latest | pre-release)\n\
               --install-dir <DIR>      Override installation directory\n\
               --locale <TAG>           Override UI language (zh-cn | en-us)\n\
               --appearance <MODE>      Override appearance (system | light | dark)\n\
               --demo-progress <0-100>  Preview the installing progress screen\n\
               --no-launch              Do not launch KStudio after install\n\
               --no-elevate             Do not request macOS admin elevation\n\
               --version                Print version and exit"
        );
        return;
    }

    let flag_value = |flag: &str| args.iter().position(|arg| arg == flag).and_then(|i| args.get(i + 1)).cloned();
    let has_flag = |flag: &str| args.iter().any(|arg| arg == flag);

    let locale = Locale::detect(flag_value("--locale").as_deref());
    let appearance = match flag_value("--appearance").as_deref() {
        Some("dark") => AppearanceOverride::Dark,
        Some("light") => AppearanceOverride::Light,
        _ => AppearanceOverride::System,
    };
    let demo_progress = flag_value("--demo-progress").and_then(|raw| raw.parse::<u8>().ok());
    let options = InstallOptions {
        payload: flag_value("--payload").map(PathBuf::from),
        feed_url: flag_value("--feed"),
        channel: flag_value("--channel").unwrap_or_else(|| "latest".into()),
        install_dir: flag_value("--install-dir").map(PathBuf::from),
        no_launch: has_flag("--no-launch"),
        no_elevate: has_flag("--no-elevate"),
        expected_sha256: flag_value("--sha256"),
    };

    let background = background_desktop_check();
    let app = application();
    #[cfg(target_os = "macos")]
    let app = if background { app.with_windowing(gpui::WindowingRequest::Headless) } else { app };

    app.run(move |cx: &mut App| {
        cx.on_window_closed(|cx, _| {
            if cx.windows().is_empty() {
                cx.quit();
            }
        })
        .detach();

        let title = locale.strings().window_title;
        let window_bounds = WindowBounds::Windowed(Bounds::centered(None, size(px(760.), px(500.)), cx));
        let titlebar = TitlebarOptions {
            title: Some(title.into()),
            appears_transparent: true,
            traffic_light_position: Some(point(px(14.), px(14.))),
        };
        let window_options = WindowOptions {
            window_bounds: Some(window_bounds),
            titlebar: Some(titlebar),
            is_resizable: false,
            is_minimizable: true,
            is_movable: true,
            app_owns_titlebar_drag: !cfg!(target_os = "macos"),
            focus: !background,
            show: true,
            app_id: Some("com.kense.kstudio.installer".into()),
            ..Default::default()
        };

        if let Err(error) = cx.open_window(window_options, |window, cx| {
            cx.new(|cx| {
                #[cfg(target_os = "macos")]
                if background {
                    cx.spawn_in(window, async move |_, cx| {
                        loop {
                            cx.background_executor().timer(std::time::Duration::from_millis(150)).await;
                            if cx.update(|window, cx| window.pump_background_frame(cx)).is_err() {
                                break;
                            }
                        }
                    })
                    .detach();
                }
                InstallerView::new(locale, appearance, options, demo_progress, window, cx)
            })
        }) {
            eprintln!("Could not open KStudio installer window: {error:#}");
            std::process::exit(1);
        }

        if !background {
            cx.activate(true);
        }
    });
}
