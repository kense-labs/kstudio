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
    RuntimeOp, ResourceTask,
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
        "snapshot" => "快照",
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
    d.version = "0.9.0 (probe)".into();
    d.home = "/Users/probe/.kbox".into();
    d.virtualization = "Apple Virtualization".into();
    d.platform = "macOS arm64".into();
    d.backend = "kbox".into();
    d.stats = serde_json::json!([
        {"name":"probe-box-0","cpu_percent":12.0,"memory_bytes":536870912,"network_rx_bytes":1048576,"network_tx_bytes":2097152,"block_read_bytes":4194304,"block_write_bytes":2097152},
        {"name":"probe-box-2","cpu_percent":5.5,"memory_bytes":268435456,"network_rx_bytes":1048576,"network_tx_bytes":1048576,"block_read_bytes":1048576,"block_write_bytes":0}
    ]).to_string();
    d.pool_running = Some(true);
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
    for key in ["boxes", "pool", "stats", "version", "info", "images", "snapshots", "networks", "volumes", "compose", "df"] {
        r.updated_at.insert(key, "09:50:01".into());
    }
    r.events_connected = true;
    r.events_connected_at = "09:45:00".into();
    r.events_received_at = "09:50:00".into();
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
    if let Some(latest) = r.samples.back_mut() { *latest = crate::ops::kbox::sample_from_stats(&crate::ops::kbox::parse_stats(&r.data.stats)); }
    r.operations = vec![RuntimeOp {
        id: 1,
        argv: vec!["run".into(), "alpine:latest".into()],
        command: "kbox run alpine:latest".into(),
        ok: Some(true),
        detail: "probe-box-0 created".into(),
        at: "09:49:58".into(),
        started: std::time::Instant::now(),
        duration_ms: Some(1200),
    }];
    r.log_lines = VecDeque::from(
        (0..12)
            .map(|i| format!("09:49:{i:02} probe log line {i}"))
            .collect::<Vec<_>>(),
    );
    r.detail_content = "{\"Id\":\"probe-box-0\",\"State\":\"running\"}".into();
    r.exec_output = "probe exec output: ok".into();
    r.resource_detail = "{\"Name\":\"probe-net-0\",\"Driver\":\"bridge\"}".into();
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
    // `empty` stays disconnected (installed=false, blank identity) so overview
    // shows「尚未连接」+ CTA instead of five blank key/value rows.
    if matches!(mechanism, "loading" | "error" | "empty") {
        root.runtime.probe_frozen = true;
        root.runtime.loading = false;
        root.runtime.data.pool_running = Some(false);
        match mechanism {
            "loading" => {
                root.runtime.loading = true;
                root.runtime.data.installed = true;
                root.runtime.data.version.clear();
                root.runtime.last_refresh.clear();
            }
            "error" => {
                root.runtime.data.installed = true;
                root.runtime.data.version = "0.9.0 (probe)".into();
                if let super::root::Route::Runtime(page) = root.route {
                    if let Some(source) = page.sources().first() {
                        root.runtime.data.errors.insert(format!("full:{source}"), "连接运行时失败（probe）".into());
                    }
                }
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
                // Disconnected empty inventory for 63-m-empty.
                root.runtime.data.installed = false;
                root.runtime.data.version.clear();
                root.runtime.data.home.clear();
                root.runtime.data.virtualization.clear();
                root.runtime.data.platform.clear();
                root.runtime.data.backend.clear();
                root.runtime.data.info.clear();
                root.runtime.last_refresh = "09:50:01".into();
                for key in [
                    "boxes", "pool", "stats", "version", "info", "images", "snapshots",
                    "networks", "volumes", "compose", "df",
                ] {
                    root.runtime.updated_at.insert(key, "09:50:01".into());
                }
            }
        }
        return;
    }

    seed(root);
    if matches!(mechanism, "build-internal" | "build-raw" | "build-expanded") {
        inject_build_history(root);
    }
    match mechanism {
        "row-menu" => {
            let (kind, name) = match value {
                "stopped" => ("container", "probe-box-1"), "network" => ("network", "probe-net-0"),
                "volume" => ("volume", "probe-volume-00"), "snapshot" => ("snapshot", "probe-snap-0"),
                _ => ("container", "probe-box-0"),
            };
            root.open_menu(super::menu::MenuTarget::RuntimeResource { kind: kind.into(), name: name.into() }, gpui::point(gpui::px(840.), gpui::px(260.)), cx);
        }
        "confirm-snapshot" | "confirm-compose" | "confirm-network" => {
            root.runtime.pending = Some(if mechanism == "confirm-snapshot" {
                vec!["snapshot", "restore", "--name", "new-box", "probe-snap-0"]
            } else if mechanism == "confirm-network" {
                vec!["network", "disconnect", "probe-net-0", "probe-box-0"]
            } else { vec!["compose", "-p", "probe-stack-0", "-f", "/tmp/shop/compose.yaml", "down"] }.into_iter().map(String::from).collect());
            root.runtime.dialog = RuntimeDialog::Confirm;
        }
        "pool-empty-live" => { root.runtime.data.pool.clear(); root.runtime.data.pool_running = Some(true); }
        "stale-error" => {
            if let super::root::Route::Runtime(page) = root.route {
                if let Some(source) = page.sources().first() {
                    root.runtime.data.errors.insert(format!("core:{source}"), "本次读取超时；上次数据已保留（probe）".into());
                }
            }
        }
        "refreshing" => { root.runtime.refreshing = true; }
        "events-error" => { root.runtime.events_connected = false; root.runtime.events_error = Some("事件连接已断开（probe）".into()); }
        "task-running" | "task-failed" | "task-success" | "task-complete-modal" => {
            root.runtime.begin_operation(2, vec!["pull".into(), "alpine:latest".into()]);
            root.runtime.operations.last_mut().unwrap().started = std::time::Instant::now() - std::time::Duration::from_secs(12);
            if mechanism == "task-failed" {
                root.runtime.finish_operation(2, &Err("镜像仓库连接超时，请检查网络后重试。".into()));
                root.runtime.operations_expanded = true;
            } else if mechanism != "task-running" {
                if mechanism == "task-complete-modal" {
                    root.runtime.resource_task = ResourceTask::VolumeCreate;
                    root.runtime.dialog = RuntimeDialog::VolumeActions;
                    root.set_run_form_field("vol_name", "draft-volume", cx);
                }
                root.runtime.finish_operation(2, &Ok("alpine:latest\n镜像已下载到本机。".into()));
                root.runtime.operations_expanded = true;
            }
        }
        "list-return" => {
            set_query(root, "probe-volume", cx);
            root.runtime.search_expanded = true;
            root.runtime.table_page.insert("卷", 1);
            root.runtime.table_sort.insert("卷", (0, false));
            root.show(super::root::Route::RuntimeDetail(super::runtime::RuntimeDetail::Volume("probe-volume-28".into())), cx);
            root.show(super::root::Route::Runtime(super::runtime::RuntimePage::Volume), cx);
        }
        "task" => {
            if let Some(task) = ResourceTask::ALL.iter().find(|t| t.action().1 == value).copied() {
                root.runtime.resource_task = task;
                root.runtime.dialog = task.dialog();
                for (key, value) in [
                    ("net_name", "probe-net-0"), ("net_subnet", "10.89.0.0/24"),
                    ("net_driver", "bridge"), ("net_isolation", "none"), ("connect_box", "probe-box-0"),
                    ("vol_name", "probe-volume-01"), ("snap_name", "probe-snap-0"),
                    ("snap_box", "probe-box-1"), ("restore_name", "probe-restored"), ("snap_keep", "5"),
                    ("pool_image", "alpine:latest"), ("compose_file", "/tmp/shop/compose.yaml"), ("compose_project", "shop"),
                ] { root.set_run_form_field(key, value, cx); }
                match task {
                    ResourceTask::NetworkCreate => root.set_run_form_field("net_name", "new-probe-net", cx),
                    ResourceTask::VolumeCreate => root.set_run_form_field("vol_name", "new-probe-volume", cx),
                    ResourceTask::SnapshotCreate => root.set_run_form_field("snap_name", "new-probe-snapshot", cx),
                    ResourceTask::PoolStart => {
                        root.runtime.data.pool.clear(); root.runtime.data.pool_running = Some(false);
                        root.open_resource_task(task, Some("alpine:latest"), cx);
                    }
                    ResourceTask::NetworkRemove => {
                        root.runtime.data.networks[0].endpoints = "0".into();
                        root.open_resource_task(task, Some("probe-net-0"), cx);
                    }
                    ResourceTask::VolumeRemove => root.open_resource_task(task, Some("probe-volume-01"), cx),
                    ResourceTask::SnapshotRemove => root.open_resource_task(task, Some("probe-snap-0"), cx),
                    ResourceTask::PoolStop => root.open_resource_task(task, None, cx),
                    _ => {},
                }
            }
        }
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
            root.runtime.begin_operation(2, vec!["pull".into(), "alpine:latest".into()]);
            root.runtime.dialog = RuntimeDialog::Run;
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
