//! Screenshot-only state presets for the runtime container.
//!
//! `agent-desktop` cannot click GPUI's self-drawn controls (there is no AX
//! tree), and injecting keys/clicks would break the no-focus red line. So
//! every renderable mechanism is exposed as a `--view runtime-state:...` state
//! preset instead. Everything here is a pure in-memory assignment: no kbox
//! query, no `runtime_execute`, no child process, no writes to disk.
//!
//! `probe_frozen` makes `RuntimeUi::apply` ignore late background polls, so
//! the injected rows survive until the screenshot is taken.

use std::collections::VecDeque;

use gpui::Context;

use super::root::Root;
use super::runtime::{
    BoxFilter, BuildDetailTab, DetailTab, ImageDetailTab, RuntimeDialog, RuntimeNotice,
    RuntimeOp,
};
use crate::ops::action_contract::NoticeLevel;
use crate::ops::kbox::{
    BoxRecord, BuildRecord, BuildStep, ComposeRecord, DiskRow, ImageRecord, NetworkRecord,
    PoolRecord, ResourceSample, RuntimeEvent, SnapshotRecord, VolumeRecord,
};

/// Table titles are `&'static str` keys in `RuntimeUi`; map a URL-safe token
/// to the exact literal the page uses.
fn table_key(value: &str) -> &'static str {
    match value {
        "network" => "网络",
        "volume" => "卷",
        "snapshot" => "全部快照",
        "boxes-snapshot" => "快照",
        "disk" => "磁盘占用",
        _ => "网络",
    }
}

fn rows<T>(count: usize, make: impl Fn(usize) -> T) -> Vec<T> {
    (0..count).map(make).collect()
}

/// One deterministic, fully populated runtime view. Used as the base for
/// mechanism presets so tables, charts, event lists and paging have content.
fn seed(root: &mut Root) {
    let d = &mut root.runtime.data;
    d.installed = true;
    d.version = "kbox 0.9.0 (probe)".into();
    d.home = "/Users/probe/.kbox".into();
    d.virtualization = "Apple Virtualization".into();
    d.platform = "macOS arm64".into();
    d.backend = "kbox".into();
    d.stats = "CPU 12% · MEM 1.2 GiB".into();
    d.core_at = "09:50:00".into();
    d.full_at = "09:50:01".into();
    d.errors.clear();
    d.info = vec![
        ("Home directory".into(), "/Users/probe/.kbox".into()),
        ("Virtualization".into(), "Apple Virtualization".into()),
        ("Host platform".into(), "macOS arm64".into()),
        ("VM backend".into(), "kbox".into()),
    ];
    d.boxes = rows(3, |i| BoxRecord {
        id: format!("probe-box-{i}"),
        name: format!("probe-box-{i}"),
        image: "alpine:latest".into(),
        status: if i == 1 { "exited" } else { "running" }.into(),
        created: "2 minutes ago".into(),
        ports: if i == 0 { "8080->80" } else { "" }.into(),
        command: "sleep 3600".into(),
    });
    d.images = rows(2, |i| ImageRecord {
        repository: format!("probe/image-{i}"),
        tag: "latest".into(),
        digest: format!("sha256:probe{i}"),
        size: "42 MB".into(),
        pulled: "1 hour ago".into(),
    });
    d.networks = rows(3, |i| NetworkRecord {
        name: format!("probe-net-{i}"),
        driver: "bridge".into(),
        subnet: format!("172.20.{i}.0/24"),
        gateway: format!("172.20.{i}.1"),
        isolation: "".into(),
        endpoints: format!("{}", i + 1),
    });
    d.volumes = rows(30, |i| VolumeRecord {
        driver: "local".into(),
        name: format!("probe-volume-{i:02}"),
        mount_point: format!("/var/lib/kbox/volumes/probe-{i:02}"),
        in_use_by: if i % 3 == 0 { "probe-box-0" } else { "" }.into(),
    });
    d.snapshots = rows(2, |i| SnapshotRecord {
        name: format!("probe-snap-{i}"),
        source: "probe-box-0".into(),
        size: "128 MB".into(),
        created: "10 minutes ago".into(),
    });
    d.compose = rows(2, |i| ComposeRecord {
        name: format!("probe-stack-{i}"),
        status: "running".into(),
        services: "api, db".into(),
    });
    d.pool = vec![PoolRecord {
        image: "alpine:latest".into(),
        idle: 2,
        in_use: 1,
        max: 4,
    }];
    d.df = rows(3, |i| DiskRow {
        kind: ["Images", "Containers", "Volumes"][i].into(),
        total: "12".into(),
        active: "4".into(),
        size: "1.2 GB".into(),
        reclaimable: "240 MB".into(),
    });

    let r = &mut root.runtime;
    r.probe_frozen = true;
    r.loading = false;
    r.last_refresh = "09:50:01".into();
    r.events = VecDeque::from(
        (0..6)
            .map(|i| RuntimeEvent {
                at: format!("09:4{i}:12"),
                kind: ["container", "image", "network"][i % 3].into(),
                target: format!("probe-box-{i}"),
                detail: "started".into(),
            })
            .collect::<Vec<_>>(),
    );
    r.samples = VecDeque::from(
        (0..24)
            .map(|i| ResourceSample {
                cpu: 10.0 + (i as f32 * 1.7) % 40.0,
                memory: 30.0 + (i as f32 * 0.9) % 20.0,
                network: (i as f32 * 3.1) % 100.0,
                disk: (i as f32 * 0.4) % 30.0,
            })
            .collect::<Vec<_>>(),
    );
    r.operations = vec![RuntimeOp {
        command: "kbox run alpine:latest".into(),
        ok: true,
        detail: "probe-box-0 created".into(),
        at: "09:49:58".into(),
    }];
    r.log_lines = VecDeque::from(
        (0..12)
            .map(|i| format!("09:49:{i:02} probe log line {i}"))
            .collect::<Vec<_>>(),
    );
    r.detail_content = "{\"Id\":\"probe-box-0\",\"State\":\"running\"}".into();
    r.exec_output = "probe exec output: ok".into();
    r.resource_detail = "{\"Name\":\"bridge\",\"Driver\":\"bridge\"}".into();
    r.notice_generation = r.notice_generation.wrapping_add(1);
}

fn set_query(root: &mut Root, q: &str, cx: &mut Context<Root>) {
    root.runtime.query = q.to_string();
    root.runtime_filter
        .update(cx, |f, cx| f.set_text(q.to_string(), cx));
}

/// Build detail tabs need a real record. The persisted fixture is loaded by
/// BuildHistory at startup, but in a `--view` process its timing is not
/// guaranteed, so a probe run supplies its own record in memory only.
fn inject_build_history(root: &mut Root) {
    let step = |label: &str, command: &str, internal: bool| BuildStep {
        label: label.into(),
        command: command.into(),
        cached: false,
        duration: "0.1s".into(),
        internal,
        failed: false,
    };
    root.runtime.build_history.replace_records(vec![BuildRecord {
        id: "probe-build-e2e".into(),
        name: "probe-build".into(),
        status: "completed".into(),
        duration_ms: 1234,
        at: "09:50:00".into(),
        started_at: 0,
        argv: vec!["build".into(), "-t".into(), "probe:latest".into(), ".".into()],
        log: "#1 [internal] load build definition from Dockerfile\n#1 DONE 0.1s\n#2 [1/2] FROM alpine:latest\n#2 DONE 0.2s\n#3 [2/2] RUN echo ok\n#3 DONE 0.1s\n".into(),
        steps: vec![
            step("[1/2]", "FROM alpine:latest", false),
            step("[2/2]", "RUN echo ok", false),
            step("internal", "load build definition", true),
        ],
        tag: "probe:latest".into(),
        context: ".".into(),
        digest: "".into(),
    }]);
}

fn notice(level: NoticeLevel, text: &str) -> RuntimeNotice {
    RuntimeNotice {
        level,
        text: text.into(),
    }
}

/// Apply one mechanism. Unknown tokens fall back to `seed` so a typo still
/// produces a usable, deterministic frame instead of a blank page.
pub fn apply(root: &mut Root, mechanism: &str, value: &str, cx: &mut Context<Root>) {
    // Loading/error/empty states need the default (empty) data.
    if matches!(mechanism, "loading" | "error" | "empty") {
        root.runtime.probe_frozen = true;
        root.runtime.loading = false;
        match mechanism {
            "loading" => {
                root.runtime.loading = true;
                root.runtime.data.version.clear();
                root.runtime.last_refresh.clear();
            }
            "error" => {
                root.runtime.data.errors.insert(
                    "full:images".into(),
                    "kbox images: command failed (probe)".into(),
                );
                root.runtime.data.errors.insert(
                    "core:boxes".into(),
                    "kbox ps: connection refused (probe)".into(),
                );
                root.runtime.last_refresh = "09:50:01".into();
            }
            _ => {
                root.runtime.last_refresh = "09:50:01".into();
            }
        }
        return;
    }

    seed(root);
    if matches!(mechanism, "build-internal" | "build-raw" | "build-expanded") {
        inject_build_history(root);
    }
    match mechanism {
        "search" => {
            set_query(root, value, cx);
        }
        "search-open" => {
            root.runtime.search_expanded = true;
        }
        "no-match" => {
            set_query(root, "zzz-no-match", cx);
        }
        "sort" => {
            root.runtime.table_sort.insert(table_key(value), (1, true));
        }
        "sort-asc" => {
            root.runtime.table_sort.insert(table_key(value), (2, false));
        }
        "show-all" => {
            root.runtime.table_show_all.insert(table_key(value));
        }
        "page" | "pagination" => {
            root.runtime.table_page.insert(table_key(value), 1);
        }
        "notice-info" => root.runtime.notice = Some(notice(NoticeLevel::Info, "端到端：信息通知（探针）")),
        "notice-success" => {
            root.runtime.notice = Some(notice(NoticeLevel::Success, "端到端：成功通知（探针）"))
        }
        "notice-error" => {
            root.runtime.notice = Some(notice(NoticeLevel::Error, "端到端：错误通知常驻（探针）"))
        }
        // P1: field-level validation errors, stacked toasts, cross-page
        // selection hint, and read-only pages responding to the shared search.
        // The multi-value editor: empty state, and invalid chips.
        // Floating batch bar + toast stack must not overlap.
        "batch-toast" => {
            root.runtime.checked.insert("probe-box-0".into());
            root.runtime.checked.insert("probe-box-1".into());
            for text in ["已提交 2 个启动操作", "运行时信息需要重新探测"] {
                root.notify_spec(
                    crate::ops::action_contract::NoticeSpec {
                        level: NoticeLevel::Info,
                        text: text.into(),
                        sticky: true,
                    },
                    cx,
                );
            }
        }
        "tag-empty" => {
            root.runtime.dialog = RuntimeDialog::Run;
            root.runtime.run_advanced_open = true;
            for key in ["volumes", "ports", "env", "labels"] {
                root.runtime.form.insert(key, String::new());
            }
        }
        "tag-invalid" => {
            root.runtime.dialog = RuntimeDialog::Run;
            root.runtime.run_advanced_open = true;
            for (key, value) in [
                ("volumes", "data"),
                ("ports", "not-a-port"),
                ("env", "NOEQUALS"),
                ("labels", "x"),
            ] {
                root.runtime.form.insert(key, value.to_string());
            }
        }
        "form-invalid" => {
            root.runtime.dialog = RuntimeDialog::Run;
            root.runtime.run_advanced_open = true;
            root.runtime
                .form_errors
                .insert("image", "请填写镜像名".into());
            root.runtime.form_errors.insert(
                "memory",
                "内存格式应为 512m / 2g 这类数字加单位".into(),
            );
        }
        "toast-stack" => {
            for (index, text) in [
                "已复制构建命令",
                "已提交 2 个启动操作",
                "运行时信息需要重新探测",
            ]
            .iter()
            .enumerate()
            {
                root.notify_spec(
                    crate::ops::action_contract::NoticeSpec {
                        level: if index == 2 {
                            NoticeLevel::Error
                        } else {
                            NoticeLevel::Info
                        },
                        text: (*text).into(),
                        // All sticky: a probe frame must survive the 6s settle.
                        sticky: true,
                    },
                    cx,
                );
            }
        }
        "search-system" => set_query(root, "kbox", cx),
        "batch-hidden" => {
            root.runtime.checked.insert("probe-box-0".into());
            root.runtime.checked.insert("hidden-box".into());
            set_query(root, "probe-box-0", cx);
        }
        // The window-level toast used by copy/reset buttons. Sticky only so a
        // 6s settle cannot hide it from the screenshot.
        "toast" => root.notify_spec(
            crate::ops::action_contract::NoticeSpec {
                level: NoticeLevel::Info,
                text: "已复制构建命令".into(),
                sticky: true,
            },
            cx,
        ),
        "events-off" => root.runtime.events_enabled = false,
        "event-kind" => root.runtime.event_kind = Some(value.to_string()),
        "box-filter" => {
            root.runtime.box_filter = if value == "stopped" {
                BoxFilter::Stopped
            } else {
                BoxFilter::Running
            }
        }
        "checked" => {
            root.runtime.checked.insert("probe-box-0".into());
            root.runtime.checked.insert("probe-box-1".into());
        }
        "selected-box" => root.runtime.selected_box = Some("probe-box-0".into()),
        "selected-image" => root.runtime.selected_image = Some("probe/image-0:latest".into()),
        "selected-build" => root.runtime.selected_build = Some(0),
        "selected-compose" => root.runtime.selected_compose = Some("probe-stack-0".into()),
        "detail-logs" => root.runtime.detail_tab = DetailTab::Logs,
        "detail-stats" => root.runtime.detail_tab = DetailTab::Stats,
        "image-layers" => root.runtime.image_detail_tab = ImageDetailTab::Layers,
        "image-config" => root.runtime.image_detail_tab = ImageDetailTab::Config,
        "image-raw" => root.runtime.image_detail_tab = ImageDetailTab::Raw,
        "build-internal" => root.runtime.build_detail_tab = BuildDetailTab::InternalSteps,
        "build-raw" => root.runtime.build_detail_tab = BuildDetailTab::RawOutput,
        "build-expanded" => root.runtime.build_steps_expanded = true,
        "confirm" => {
            root.runtime.dialog = RuntimeDialog::Confirm;
            root.runtime.pending = Some(vec![
                "rm".into(),
                "-f".into(),
                "probe-box-0".into(),
            ]);
        }
        "busy" => {
            root.runtime.dialog = RuntimeDialog::Run;
            root.runtime.busy = true;
        }
        "run-flags" => {
            root.runtime.dialog = RuntimeDialog::Run;
            root.runtime.run_advanced_open = true;
            root.runtime.run_flags.insert("-d");
            root.runtime.run_flags.insert("-i");
            root.runtime.run_flags.remove("--rm");
        }
        "memory-unit" => {
            root.runtime.dialog = RuntimeDialog::Run;
            root.runtime.run_advanced_open = true;
            root.runtime.memory_unit = "m";
        }
        "form-all" => {
            root.runtime.dialog = RuntimeDialog::Run;
            root.runtime.run_advanced_open = true;
            for (key, value) in [
                ("name", "probe-filled"),
                ("image", "nginx:latest"),
                ("command", "nginx -g daemon off;"),
                ("memory", "512"),
                ("cpus", "1.5"),
                ("network", "bridge"),
                ("restart", "unless-stopped"),
                ("platform", "linux/arm64"),
                ("ports", "8080:80"),
                ("volumes", "/data:/data"),
                ("env", "KEY=value"),
                ("labels", "probe=true"),
                ("workdir", "/app"),
                ("entrypoint", "/bin/sh"),
                ("user", "root"),
                ("registry", "docker.io"),
            ] {
                root.set_run_form_field(key, value, cx);
            }
        }
        "log-follow" => {
            root.runtime.detail_tab = DetailTab::Logs;
            root.runtime.log_follow = true;
            root.runtime.log_generation = root.runtime.log_generation.wrapping_add(1);
        }
        // log_block only shows its placeholder when there is no text. The
        // exec result is rendered there in the Logs tab, so these two
        // mechanisms must control the text, not just a flag.
        "exec-output" => {
            let output = root.runtime.exec_output.clone();
            root.runtime.log_lines = VecDeque::from(vec![output]);
            root.runtime.detail_content.clear();
            root.runtime.detail_tab = DetailTab::Logs;
        }
        "detail-loading" => {
            root.runtime.detail_loading = true;
            root.runtime.detail_content.clear();
            root.runtime.log_lines.clear();
        }
        "image-detail-loading" => root.runtime.image_detail_loading = true,
        "resource-detail-loading" => root.runtime.resource_detail_loading = true,
        "width" => {
            root.runtime.detail_width = value.parse::<f32>().unwrap_or(300.0).clamp(220.0, 560.0);
        }
        "ops" | "data" | "seed" => {}
        _ => {}
    }
}
