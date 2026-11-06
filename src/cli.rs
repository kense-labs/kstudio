//! Plain-text renderings of API responses for people at a terminal. Agents
//! should use `--json` (or the MCP server) instead; these are free to change.

use std::fmt::Write;

use crate::api::{
    ActionResponse, AddMachineResponse, ApiError, CommandOut, FileOut, FilesOut, JobOut,
    JobsResponse, MachineDetail, MachineSummary, RunnerOut, ScopesResponse, SettingsOut,
    StatusResponse, WorkspaceCreated, WorkspaceOut, WorkspacesResponse,
};
use crate::util;

pub fn status(s: &StatusResponse) -> String {
    let mut out = String::new();
    let _ = writeln!(out, "{}", s.summary);
    let g = &s.github;
    let gh = if g.live {
        let names: Vec<&str> = g.watching.iter().map(|w| w.name.as_str()).collect();
        format!("实时同步自 {}", names.join(", "))
    } else if g.configured {
        "已配置，但无法连接".to_string()
    } else {
        "未关注任何组织".to_string()
    };
    let _ = writeln!(
        out,
        "GitHub: {gh}{}",
        g.login
            .as_ref()
            .map(|l| format!("（账户 {l}）"))
            .unwrap_or_default()
    );
    if let Some(h) = &g.hint {
        let _ = writeln!(out, "  提示：{h}");
    }
    out.push('\n');
    out.push_str(&machines(&s.machines));
    if !s.attention.is_empty() {
        let _ = writeln!(out, "\n待处理事项：");
        for a in &s.attention {
            let mark = match a.level.as_str() {
                "error" => "✖",
                "warning" => "!",
                _ => "·",
            };
            let _ = writeln!(out, "  {mark} {}", a.title);
            if !a.detail.is_empty() {
                let _ = writeln!(out, "    {}", a.detail);
            }
        }
    }
    if let Some(h) = &s.hint {
        let _ = writeln!(out, "\n{h}");
    }
    out
}

pub fn machines(list: &[MachineSummary]) -> String {
    if list.is_empty() {
        return "暂无机器。请使用 `kstudio add-machine --name <name> --host <ssh-host>` 添加。\n"
            .into();
    }
    let rows: Vec<Vec<String>> = list
        .iter()
        .map(|m| {
            vec![
                m.id.clone(),
                m.status.clone(),
                dash(&m.platform),
                m.runners.clone(),
                m.cpu_pct
                    .map(|v| format!("{v:.0}%"))
                    .unwrap_or_else(|| "—".into()),
                m.mem_pct
                    .map(|v| format!("{v:.0}%"))
                    .unwrap_or_else(|| "—".into()),
                m.disk_free.clone().unwrap_or_else(|| "—".into()),
                m.uptime.clone().unwrap_or_else(|| "—".into()),
                match (m.problems, m.worst.as_deref()) {
                    (0, Some("unknown")) => "未知".into(),
                    (0, _) => "正常".into(),
                    (n, _) => format!("{n} 个问题"),
                },
            ]
        })
        .collect();
    table(
        &[
            "机器",
            "状态",
            "平台",
            "Runner",
            "CPU",
            "MEM",
            "可用磁盘",
            "运行时间",
            "健康",
        ],
        &rows,
    )
}

pub fn machine(m: &MachineDetail) -> String {
    let s = &m.summary;
    let mut out = String::new();
    let _ = writeln!(out, "{} ({})  {}", s.name, s.id, s.status);
    let _ = writeln!(
        out,
        "{}  ·  {}{}",
        if s.host.is_empty() {
            "未配置主机"
        } else {
            &s.host
        },
        dash(&s.platform),
        m.os_version
            .as_ref()
            .map(|v| format!("  ·  {v}"))
            .unwrap_or_default()
    );
    match (&s.unreachable, &s.error) {
        (Some(u), _) => {
            let _ = writeln!(out, "\n{}. {}", u.title, u.detail);
            if let Some(t) = s.last_seen_at {
                let _ = writeln!(out, "最后连接：{}。", ago(t));
            }
            if let Some(h) = &u.hint {
                let _ = writeln!(out, "建议：{h}");
            }
            let _ = writeln!(out, "SSH 返回：{}", u.error);
        }
        (None, Some(e)) => {
            let _ = writeln!(out, "错误：{e}");
        }
        _ => {}
    }
    if s.status == "online" {
        let _ = writeln!(
            out,
            "CPU {}  内存 {}  可用磁盘 {}  运行 {}",
            s.cpu_pct
                .map(|v| format!("{v:.0}%"))
                .unwrap_or_else(|| "—".into()),
            s.mem_pct
                .map(|v| format!("{v:.0}%"))
                .unwrap_or_else(|| "—".into()),
            s.disk_free.clone().unwrap_or_else(|| "—".into()),
            s.uptime.clone().unwrap_or_else(|| "—".into())
        );
    }
    out.push('\n');
    out.push_str(&runners(&m.runners));
    // Being unreachable is explained above.
    let diags: Vec<_> = m
        .diagnostics
        .iter()
        .filter(|d| d.code != "unreachable" || s.unreachable.is_none())
        .collect();
    if !diags.is_empty() {
        let _ = writeln!(out, "\n诊断：");
        for d in diags {
            let _ = writeln!(out, "  [{}] {}", d.level, d.message);
            if let Some(h) = &d.hint {
                let _ = writeln!(out, "      {h}");
            }
        }
    }
    out
}

pub fn added_machine(r: &AddMachineResponse) -> String {
    let mut out = format!("已添加 {}", r.machine_id);
    if let Some(m) = &r.machine {
        let _ = write!(
            out,
            ": {}  {}  {}",
            m.summary.status,
            dash(&m.summary.platform),
            m.summary.runners
        );
        match (&m.summary.unreachable, &m.summary.error) {
            (Some(u), _) => {
                let _ = write!(out, "\n  {}. {}", u.title, u.detail);
                if let Some(h) = &u.hint {
                    let _ = write!(out, "\n  建议：{h}");
                }
            }
            (None, Some(e)) => {
                let _ = write!(out, "\n  {e}");
            }
            _ => {}
        }
    }
    let _ = writeln!(out, "\n{}", r.next);
    out
}

pub fn runners(list: &[RunnerOut]) -> String {
    if list.is_empty() {
        return "暂无 Runner。\n".into();
    }
    let rows: Vec<Vec<String>> = list
        .iter()
        .map(|r| {
            vec![
                r.id.clone(),
                r.state.clone(),
                match r.source.as_str() {
                    "github" => "实时".into(),
                    "probe" => "上次检查".into(),
                    _ => "—".into(),
                },
                r.version.clone().unwrap_or_else(|| "—".into()),
                r.service_state.clone().unwrap_or_else(|| "—".into()),
                r.job
                    .as_ref()
                    .map(|j| format!("{} ({})", j.name, j.repo))
                    .unwrap_or_default(),
            ]
        })
        .collect();
    table(&["Runner", "状态", "来源", "版本", "服务", "任务"], &rows)
}

pub fn jobs(j: &JobsResponse) -> String {
    let mut out = format!("{}\n", j.summary);
    let line = |out: &mut String, job: &JobOut, running: bool| {
        let age = util::short_duration(job.age_secs.max(0) as u64);
        let _ = writeln!(
            out,
            "  {} {}  {} · {}  [{}]  {}{}",
            if running { "▶" } else { "…" },
            job.name,
            job.repo,
            job.workflow,
            job.labels.join(", "),
            if running {
                format!("已运行 {age}")
            } else {
                format!("已等待 {age}")
            },
            match (&job.runner_id, running) {
                (Some(r), true) => format!("，位于 {r}"),
                (_, false) if job.matching_online == 0 => " — 没有匹配的在线 Runner".into(),
                _ => String::new(),
            }
        );
    };
    for job in &j.running {
        line(&mut out, job, true);
    }
    for job in &j.queued {
        line(&mut out, job, false);
    }
    if let Some(h) = &j.hint {
        let _ = writeln!(out, "{h}");
    }
    out
}

pub fn cloud_usage(u: &crate::cloud::usage::CloudUsage) -> String {
    let mut out = String::new();
    let symbol = crate::cloud::currency_symbol(u.currency);
    let _ = writeln!(
        out,
        "当前 {symbol}{:.3}/小时 · 本月 {symbol}{:.2} · 若保留，月底预计 {symbol}{:.2}",
        u.hourly_now, u.this_month, u.month_if_kept
    );
    match (&u.account, &u.account_error) {
        (Some(b), _) => {
            let _ = writeln!(
                out,
                "DigitalOcean 本月账单：${:.2}（余额 ${:.2}）",
                b.month_to_date_usage, b.month_to_date_balance
            );
        }
        (None, Some(e)) => {
            let provider = if u.currency == "CNY" {
                "阿里云"
            } else {
                "DigitalOcean"
            };
            let _ = writeln!(out, "{provider} 账单：{e}");
        }
        _ => {}
    }
    if !u.machines.is_empty() {
        let _ = writeln!(
            out,
            "\n{:<20} {:<10} {:<6} {:<16} {:>9} {:>7} {:>11} {:>10}",
            "机器", "电源", "区域", "规格", "费率", "月估算", "本月", "创建以来"
        );
        for m in &u.machines {
            let _ = writeln!(
                out,
                "{:<20} {:<10} {:<6} {:<16} {:>9} {:>7} {:>11} {:>10}",
                m.name,
                m.power.as_deref().unwrap_or("?"),
                m.region,
                m.size,
                format!("{symbol}{:.3}/h", m.price_hourly),
                format!("{symbol}{:.0}/mo", m.price_monthly),
                format!("{symbol}{:.2}", m.this_month),
                format!("{symbol}{:.2}", m.since_created)
            );
        }
    }
    let _ = writeln!(out, "\n{}", u.billing);
    out
}

pub fn schedules(list: &Vec<crate::fleet::schedules::MachineSchedules>) -> String {
    let mut out = String::new();
    for m in list {
        if m.schedules.is_empty() && m.error.is_none() && m.problem.is_none() {
            continue;
        }
        out.push_str(&format!("{}\n", m.machine));
        if let Some(e) = &m.error {
            out.push_str(&format!("  （无法查询：{e}）\n"));
        }
        if let Some(p) = &m.problem {
            out.push_str(&format!("  ! {p}\n"));
        }
        for s in &m.schedules {
            let what = match s.what.kind.as_str() {
                "agent" => format!(
                    "{}: {}",
                    s.what.agent.clone().unwrap_or_default(),
                    s.what.prompt.clone().unwrap_or_default()
                ),
                _ => s.what.command.clone().unwrap_or_default(),
            };
            let last = match &s.last_run {
                _ if s.running => "正在运行".to_string(),
                Some(r) if r.ok => format!("上次成功 {}", ago_secs(r.started)),
                Some(r) => format!(
                    "上次失败 {}{}",
                    ago_secs(r.started),
                    r.exit_code
                        .map(|c| format!("（退出码 {c}）"))
                        .unwrap_or_default()
                ),
                None => "尚未运行".to_string(),
            };
            let off = if s.enabled { "" } else { "（已停用）" };
            out.push_str(&format!(
                "  {:<10} {:<22} {:<24} {last}{off}\n    {what}\n",
                s.id, s.name, s.when_text
            ));
        }
    }
    if out.is_empty() {
        out.push_str("暂无计划任务。请使用 `kstudio schedule add <machine> --name ... --every day --at 09:00 --command ...` 添加。\n");
    }
    out
}

pub fn schedule_log(l: &crate::fleet::schedules::ScheduleLog) -> String {
    let mut out = String::new();
    for r in &l.runs {
        let how = match (&r.session, r.ok) {
            (Some(s), _) => format!("已启动会话 {s}"),
            (None, true) => "正常".into(),
            (None, false) => r.error.clone().unwrap_or_else(|| {
                format!(
                    "失败{}",
                    r.exit_code
                        .map(|c| format!("（退出码 {c}）"))
                        .unwrap_or_default()
                )
            }),
        };
        out.push_str(&format!(
            "{}  {how}{}\n",
            ago_secs(r.started),
            r.seconds
                .map(|s| format!("，耗时 {s} 秒"))
                .unwrap_or_default()
        ));
    }
    if !l.output.is_empty() {
        out.push_str("\n── 最近一次运行 ──\n");
        out.push_str(&l.output);
        if !l.output.ends_with('\n') {
            out.push('\n');
        }
    }
    if out.is_empty() {
        out.push_str("尚未运行。\n");
    }
    out
}

/// "5m ago" from Unix seconds.
fn ago_secs(t: i64) -> String {
    let secs = (chrono::Utc::now().timestamp() - t).max(0) as u64;
    format!("{} 前", crate::util::short_duration(secs))
}

pub fn vm_options(o: &crate::ops::vm::VmOptions) -> String {
    let mut out = String::from("机器：\n");
    for h in &o.hosts {
        let can = if h.systems.is_empty() {
            h.reason.clone().unwrap_or_else(|| "无法运行虚拟机".into())
        } else if h.systems.iter().any(|s| s.starts_with("windows")) {
            "Windows 和 Linux".into()
        } else {
            "Linux".into()
        };
        out.push_str(&format!("  {:<20} {can}\n", h.machine_id));
    }
    out.push_str("系统：\n");
    for s in &o.systems {
        out.push_str(&format!("  {:<22} {}\n", s.id, s.name));
    }
    out.push_str(&format!(
        "默认：{} 核 CPU、{} GB 内存、{} GB 磁盘（Windows）\n",
        o.default_cpus, o.default_memory_gb, o.default_disk_gb
    ));
    out
}

pub fn cloud_options(o: &crate::cloud::CloudOptions) -> String {
    let mut out = String::new();
    let provider = crate::cloud::provider_name(&o.provider);
    let symbol = crate::cloud::currency_symbol(&o.currency);
    let method = match o.method.as_str() {
        "oauth" => "浏览器登录",
        "doctl" => "doctl",
        "access_key" => "AccessKey",
        _ => "API 令牌",
    };
    match (&o.account, o.signed_in) {
        (Some(a), _) => out.push_str(&format!("{provider}: {} ({method})\n", a.email)),
        (None, true) => out.push_str(&format!("{provider}：已登录（{method}）\n")),
        (None, false) if o.provider == crate::cloud::ALIYUN => out.push_str("阿里云：未登录。请设置 ALIBABA_CLOUD_ACCESS_KEY_ID 和 ALIBABA_CLOUD_ACCESS_KEY_SECRET，并运行 `kstudio cloud login --aliyun`。\n"),
        (None, false) => out.push_str("DigitalOcean：未登录。请通过标准输入提供令牌并运行 `kstudio cloud login --token -`（或使用 --doctl、--browser）。\n"),
    }
    if let Some(e) = &o.error {
        out.push_str(&format!("  {e}\n"));
    }
    if !o.regions.is_empty() {
        out.push_str(&format!(
            "区域：{}（默认 {}）\n",
            o.regions
                .iter()
                .map(|r| r.slug.as_str())
                .collect::<Vec<_>>()
                .join(", "),
            o.default_region
        ));
    }
    if o.provider == crate::cloud::ALIYUN && o.account.is_some() {
        out.push_str(&format!(
            "默认：可用区 {} · 镜像 {} · VPC {} · vSwitch {} · 安全组 {}\n",
            o.default_zone,
            o.default_image,
            o.default_vpc,
            o.default_vswitch,
            o.default_security_group
        ));
    }
    if !o.sizes.is_empty() {
        out.push_str("规格：\n");
        for s in &o.sizes {
            let mark = if s.slug == o.default_size { "*" } else { " " };
            out.push_str(&format!(
                " {mark} {:<18} {:>2} vCPU  {:>3} GB 内存  {:>4} GB 磁盘  {symbol}{:.3}/小时  {symbol}{:.0}/月\n",
                s.slug,
                s.vcpus,
                s.memory_mb / 1024,
                s.disk_gb,
                s.price_hourly,
                s.price_monthly
            ));
        }
    }
    out
}

pub fn action(r: &ActionResponse) -> String {
    let o = &r.operation;
    let mut out = String::new();
    match o.status.as_str() {
        "succeeded" => {
            let _ = writeln!(out, "✓ {}（操作 {}）", o.title, o.id);
        }
        "running" => {
            let _ = writeln!(out, "… {} 仍在运行（操作 {}）", o.title, o.id);
        }
        _ => {
            let _ = writeln!(
                out,
                "✖ {} 失败：{}",
                o.title,
                o.error.clone().unwrap_or_default()
            );
        }
    }
    // The log already streamed to stderr while we waited; logs are the exception people want on stdout.
    if o.kind == "logs" {
        for l in &o.log_tail {
            let _ = writeln!(out, "{l}");
        }
    }
    for runner in &r.runners {
        let _ = writeln!(out, "  {}  {}", runner.id, runner.state);
    }
    if let Some(n) = &r.next {
        let _ = writeln!(out, "{n}");
    }
    out
}

pub fn scopes(r: &ScopesResponse) -> String {
    let mut out = String::new();
    for res in &r.results {
        let _ = write!(out, "{}: {}", res.scope, res.result.replace('_', " "));
        if let Some(n) = res.runners {
            let _ = write!(out, "（{n} 个 Runner）");
        }
        if let Some(e) = &res.error {
            let _ = write!(out, " — {e}");
        }
        out.push('\n');
        if let Some(h) = &res.hint {
            let _ = writeln!(out, "  提示：{h}");
        }
    }
    let watching: Vec<String> = r
        .watching
        .iter()
        .map(|w| format!("{} ({})", w.name, w.runners))
        .collect();
    let _ = writeln!(
        out,
        "正在关注：{}",
        if watching.is_empty() {
            "无".into()
        } else {
            watching.join(", ")
        }
    );
    out
}

pub fn settings(s: &SettingsOut) -> String {
    format!(
        "orgs                    {}\nrepos                   {}\ngithub poll             {}s\nscan repos per org      {}\ncheck interval          {}\napi url                 {}\nconfig dir              {}\ninventory               {}\n",
        dash(&s.github_orgs.join(", ")),
        dash(&s.github_repos.join(", ")),
        s.github_poll_seconds,
        s.scan_repos,
        if s.check_interval_minutes == 0 {
            "关闭".to_string()
        } else {
            format!("{}m", s.check_interval_minutes)
        },
        s.api_url,
        s.config_dir,
        s.inventory
    )
}

pub fn workspaces(r: &WorkspacesResponse) -> String {
    let mut out = format!("{}\n", r.summary);
    if r.workspaces.is_empty() {
        out.push_str(
            "请使用 `kstudio workspace create [--machine <id>] [--repo owner/repo]` 创建。\n",
        );
        return out;
    }
    out.push('\n');
    let rows: Vec<Vec<String>> = r
        .workspaces
        .iter()
        .map(|w| {
            vec![
                w.id.clone(),
                w.name.clone(),
                w.status.clone(),
                w.machine_id.clone(),
                w.repo
                    .clone()
                    .map(|r| match w.branch.as_ref().or(w.git_ref.as_ref()) {
                        Some(at) => format!("{r}@{at}"),
                        None => r,
                    })
                    .unwrap_or_else(|| "—".into()),
                w.git
                    .as_ref()
                    .map(|g| g.short())
                    .unwrap_or_else(|| "—".into()),
                w.owner.clone().unwrap_or_else(|| "—".into()),
                format!("{}", w.commands),
                ago(w.last_used_at),
            ]
        })
        .collect();
    out.push_str(&table(
        &[
            "工作区",
            "名称",
            "状态",
            "机器",
            "仓库",
            "GIT",
            "创建者",
            "命令数",
            "最近使用",
        ],
        &rows,
    ));
    out
}

pub fn workspace_created(r: &WorkspaceCreated) -> String {
    let w = &r.workspace;
    format!(
        "✓ {}（{}），位于 {} · {}\n  Shell：{}\n使用 `kstudio workspace exec {} -- <command>` 运行命令；使用 `kstudio workspace rm {}` 删除。\n",
        w.id, w.name, w.machine_name, w.path, w.shell, w.id, w.id
    )
}

pub fn workspace(w: &WorkspaceOut) -> String {
    let mut out = String::new();
    let _ = writeln!(out, "{} ({})  {}", w.name, w.id, w.status);
    let _ = writeln!(
        out,
        "{} ({})  ·  {}  ·  {}",
        w.machine_name,
        w.machine_id,
        dash(&w.platform),
        w.path
    );
    if let Some(repo) = &w.repo {
        let at = w
            .branch
            .as_ref()
            .or(w.git_ref.as_ref())
            .map(|r| format!(" @ {r}"))
            .unwrap_or_default();
        let _ = writeln!(out, "仓库 {repo}{at}");
    }
    let _ = writeln!(
        out,
        "创建者 {}  ·  创建于 {}  ·  使用于 {}  ·  {} 条命令",
        w.owner.as_deref().unwrap_or("—"),
        ago(w.created_at),
        ago(w.last_used_at),
        w.commands,
    );
    if let Some(e) = &w.error {
        let _ = writeln!(out, "错误：{e}");
    }
    let _ = writeln!(out, "shell: {}", w.shell);
    if !w.history.is_empty() {
        let _ = writeln!(out, "\n最近命令：");
        for c in &w.history {
            let _ = writeln!(out, "  {} {}", exit_mark(c), c.command);
        }
    }
    out
}

fn exit_mark(c: &CommandOut) -> String {
    match (c.exit_code, c.timed_out, c.background) {
        (_, true, _) => "[超时]".into(),
        (_, _, true) => "[后台]".into(),
        (Some(code), _, _) => format!("[{code}]"),
        (None, _, _) => "[…]".into(),
    }
}

pub fn file(f: &FileOut) -> String {
    if f.binary {
        return format!("{} 是二进制文件（{} 字节），不予显示。\n", f.path, f.size);
    }
    let mut out = f.content.clone();
    if f.truncated {
        if !out.ends_with('\n') {
            out.push('\n');
        }
        out.push_str(&format!(
            "[已截断：共 {} 字节，显示 {} 字节]\n",
            f.content.len(),
            f.size
        ));
    }
    out
}

pub fn files(f: &FilesOut) -> String {
    if f.entries.is_empty() {
        return format!("{} 为空。\n", f.path);
    }
    let rows: Vec<Vec<String>> = f
        .entries
        .iter()
        .map(|e| {
            vec![
                if e.kind == "dir" {
                    format!("{}/", e.path)
                } else {
                    e.path.clone()
                },
                if e.kind == "file" {
                    util::bytes(e.size)
                } else {
                    e.kind.clone()
                },
            ]
        })
        .collect();
    table(&["路径", "规格"], &rows)
}

fn ago(t: chrono::DateTime<chrono::Utc>) -> String {
    let secs = (chrono::Utc::now() - t).num_seconds().max(0) as u64;
    if secs < 10 {
        "刚刚".into()
    } else {
        format!("{} 前", util::short_duration(secs))
    }
}

pub fn error(e: &ApiError) -> String {
    let mut out = format!("错误：{}\n", e.message);
    if let Some(h) = &e.hint {
        let _ = writeln!(out, "提示：{h}");
    }
    out
}

fn dash(s: &str) -> String {
    if s.is_empty() {
        "—".into()
    } else {
        s.to_string()
    }
}

fn table(headers: &[&str], rows: &[Vec<String>]) -> String {
    let mut widths: Vec<usize> = headers.iter().map(|h| h.chars().count()).collect();
    for r in rows {
        for (i, c) in r.iter().enumerate() {
            widths[i] = widths[i].max(c.chars().count());
        }
    }
    let fmt = |cells: Vec<String>| -> String {
        let line: Vec<String> = cells
            .iter()
            .enumerate()
            .map(|(i, c)| format!("{c:<w$}", w = widths[i]))
            .collect();
        format!("{}\n", line.join("  ").trim_end())
    };
    let mut out = fmt(headers.iter().map(|h| h.to_string()).collect());
    for r in rows {
        out.push_str(&fmt(r.clone()));
    }
    out
}

pub fn sessions(r: &crate::api::SessionsOut) -> String {
    let mut out = String::new();
    if r.sessions.is_empty() {
        out.push_str("暂无智能体会话。请使用 `kstudio session start <machine> claude [--cwd ~/code/app]` 启动。\n");
    } else {
        let rows: Vec<Vec<String>> = r
            .sessions
            .iter()
            .map(|s| {
                let state = match (s.status.as_str(), s.busy) {
                    ("exited", _) => format!(
                        "已退出（{}）",
                        s.exit_code
                            .map(|c| c.to_string())
                            .unwrap_or_else(|| "?".into())
                    ),
                    (_, true) => "工作中".into(),
                    _ => "空闲".into(),
                };
                vec![
                    s.id.clone(),
                    s.agent_name.clone(),
                    state,
                    s.cwd.clone(),
                    s.git
                        .as_ref()
                        .map(|g| g.short())
                        .unwrap_or_else(|| "—".into()),
                    s.created_at.map(ago).unwrap_or_else(|| "—".into()),
                ]
            })
            .collect();
        out.push_str(&table(
            &["会话", "智能体", "状态", "目录", "GIT", "启动时间"],
            &rows,
        ));
    }
    out.push('\n');
    for m in &r.machines {
        let detail = match (&m.error, &m.agent) {
            (Some(e), _) => e.clone(),
            (None, None) => "尚未设置".into(),
            (None, Some(_)) if m.agents.is_empty() => "未发现智能体 CLI".into(),
            (None, Some(_)) => m.agents.join(", "),
        };
        out.push_str(&format!("{}: {detail}\n", m.machine_id));
    }
    out
}

pub fn boxes(r: &crate::api::BoxesOut) -> String {
    let mut out = String::new();
    if r.boxes.is_empty() {
        out.push_str("暂无任务箱。请使用 `kstudio box new <owner/repo> \"<任务内容>\"` 创建。\n");
    } else {
        let rows: Vec<Vec<String>> = r
            .boxes
            .iter()
            .map(|b| {
                let state = match (b.state.as_str(), b.busy, b.attention.as_deref()) {
                    ("running", _, Some("waiting")) => "等待处理".to_string(),
                    ("running", true, _) => "工作中".into(),
                    ("running", false, _) => "空闲".into(),
                    (other, _, _) => other.to_string(),
                };
                let git = b
                    .git
                    .as_ref()
                    .map(|g| g.short())
                    .unwrap_or_else(|| b.branch.clone());
                vec![
                    b.id.clone(),
                    b.name.clone(),
                    b.agent_name.clone(),
                    state,
                    b.machine_id.clone(),
                    b.repo.clone(),
                    git,
                    b.created_at.map(ago).unwrap_or_else(|| "—".into()),
                ]
            })
            .collect();
        out.push_str(&table(
            &[
                "任务箱",
                "名称",
                "智能体",
                "状态",
                "机器",
                "仓库",
                "GIT",
                "创建时间",
            ],
            &rows,
        ));
    }
    for e in &r.errors {
        out.push_str(&format!(
            "{}: {}\n",
            e.machine_id,
            e.error.clone().unwrap_or_default()
        ));
    }
    out
}

pub fn box_one(b: &crate::fleet::boxes::BoxInfo) -> String {
    let state = match (b.state.as_str(), b.busy) {
        ("running", true) => "工作中",
        (s, _) => s,
    };
    format!(
        "{} ({}) on {}: {state}, branch {}\n",
        b.id, b.name, b.machine_id, b.branch
    )
}

pub fn box_created(r: &crate::api::BoxCreatedOut) -> String {
    let o = &r.operation;
    let mut out = match o.status.as_str() {
        "succeeded" => format!("✓ {} 正在处理\n", r.box_id),
        "running" => format!("… {} 仍在创建（操作 {}）\n", r.box_id, o.id),
        _ => format!(
            "✖ {} failed: {}\n",
            o.title,
            o.error.clone().unwrap_or_default()
        ),
    };
    if let Some(n) = &r.next {
        out.push_str(&format!("{n}\n"));
    }
    out
}

pub fn session_started(s: &crate::fleet::sessions::SessionInfo) -> String {
    format!(
        "已在 {} 启动 {}（{}）。\n在 KStudio 中查看，或在此接入：{}\n",
        s.id, s.agent_name, s.cwd, s.attach_command
    )
}

pub fn handed_off(h: &crate::fleet::sessions::handoff::HandedOff) -> String {
    let from = match h.source.as_str() {
        "transcript" => "目前的对话",
        "terminal" => "终端显示的内容（KStudio 无法读取对话记录）",
        _ => "仅 Git 状态（未找到对话）",
    };
    let mut out = format!(
        "已在 {} 交接给 {}（{}）。\n交接说明来自{from}：{}\n",
        s_id(h),
        h.session.agent_name,
        h.session.cwd,
        h.note
    );
    for w in &h.warnings {
        out.push_str(&format!("! {w}\n"));
    }
    if let Some(ws) = &h.workspace {
        out.push_str(&format!(
            "工作已转移到那里的工作区 {ws}，原文件夹保持不变。\n"
        ));
    }
    if let Some(k) = &h.kept {
        out.push_str(&format!("{k} 仍在运行。\n"));
    }
    out.push_str(&format!(
        "在 KStudio 中查看，或在此接入：{}\n",
        h.session.attach_command
    ));
    out
}

fn s_id(h: &crate::fleet::sessions::handoff::HandedOff) -> String {
    match &h.box_id {
        Some(b) => format!("{} in {b}", h.session.id),
        None => h.session.id.clone(),
    }
}

fn item_rows(items: &[crate::github::hub::Item]) -> Vec<Vec<String>> {
    items
        .iter()
        .map(|i| {
            let kind = if i.pull_request {
                if i.draft { "拉取请求草稿" } else { "PR" }
            } else {
                "议题"
            };
            vec![
                format!("{}#{}", i.repo, i.number),
                kind.into(),
                i.title.clone(),
                ago(i.updated_at),
            ]
        })
        .collect()
}

pub fn github_inbox(r: &crate::github::hub::Inbox) -> String {
    let mut out = format!("已登录为 {}\n", r.viewer.login);
    for (title, items) in [
        ("等待你审查", &r.review_requests),
        ("分配给你", &r.assigned),
        ("你的拉取请求", &r.authored),
    ] {
        out.push_str(&format!("\n{title} ({})\n", items.len()));
        if !items.is_empty() {
            out.push_str(&table(
                &["条目", "类型", "标题", "更新时间"],
                &item_rows(items),
            ));
        }
    }
    out
}

pub fn github_repos(r: &[crate::github::hub::Repo]) -> String {
    let rows: Vec<Vec<String>> = r
        .iter()
        .map(|x| {
            vec![
                if x.favorite {
                    format!("★ {}", x.full_name)
                } else {
                    x.full_name.clone()
                },
                if x.private {
                    "私有".into()
                } else {
                    "公开".into()
                },
                x.open_issues.to_string(),
                x.pushed_at.map(ago).unwrap_or_else(|| "—".into()),
                match &x.parent {
                    Some(p) => p.full_name.clone(),
                    None if x.fork => "（来源未知）".into(),
                    None => "—".into(),
                },
            ]
        })
        .collect();
    table(&["仓库", "可见性", "开放", "推送时间", "派生自"], &rows)
}

pub fn github_accounts(a: &crate::api::AccountsOut) -> String {
    let mut out = match (&a.using, a.token_source.as_str()) {
        (Some(l), "gh") => match a
            .machines
            .iter()
            .find(|m| Some(&m.machine_id) == a.machine_id.as_ref())
        {
            Some(m) => format!("KStudio 使用 {l}（{} 上的 GitHub CLI 登录）。\n", m.machine),
            None => format!("KStudio 使用 {l}。\n"),
        },
        (Some(l), var) => format!("KStudio 使用 {l}（${var} 中的令牌）。\n"),
        (None, _) => "尚未登录 GitHub。请运行 `gh auth login`。\n".into(),
    };
    if !a.accounts.is_empty() {
        let rows: Vec<Vec<String>> = a
            .accounts
            .iter()
            .map(|x| {
                let using = a.machine_id.is_none()
                    && a.using
                        .as_deref()
                        .is_some_and(|u| u.eq_ignore_ascii_case(&x.login));
                vec![
                    format!("{} {}", if using { "*" } else { " " }, x.login),
                    if x.gh_active { "是".into() } else { "".into() },
                    if x.ok {
                        "正常".into()
                    } else {
                        "需要 `gh auth login`".into()
                    },
                ]
            })
            .collect();
        out.push('\n');
        out.push_str(&table(&["账户", "GH 当前账户", "登录状态"], &rows));
    }
    if !a.machines.is_empty() {
        let rows: Vec<Vec<String>> = a
            .machines
            .iter()
            .map(|m| {
                let using = a.machine_id.as_deref() == Some(m.machine_id.as_str());
                vec![
                    format!("{} {}", if using { "*" } else { " " }, m.login),
                    m.machine.clone(),
                    m.machine_id.clone(),
                ]
            })
            .collect();
        out.push_str("\n你的机器上\n");
        out.push_str(&table(&["账户", "机器", "ID"], &rows));
    }
    if !a.accounts.is_empty() || !a.machines.is_empty() {
        out.push_str("\n使用 `kstudio github use <login>` 或 `--machine <id>` 切换；使用 `gh auth login` 添加账户。\n");
    }
    out
}

pub fn github_favorites(f: &crate::api::FavoritesOut) -> String {
    if f.favorites.is_empty() {
        return "暂无收藏仓库。\n".into();
    }
    format!(
        "Favorites:\n{}",
        f.favorites
            .iter()
            .map(|r| format!("  ★ {r}\n"))
            .collect::<String>()
    )
}

pub fn github_repo(r: &crate::api::RepoOut) -> String {
    let mut out = format!(
        "{} · {}\n",
        r.repo.full_name,
        r.repo.description.clone().unwrap_or_default()
    );
    match &r.repo.parent {
        Some(p) => out.push_str(&format!(
            "派生自 {}（那里有 {} 个开放议题）。使用 `kstudio github repo {}` 查看。\n",
            p.full_name, p.open_issues, p.full_name
        )),
        None if r.repo.fork => out.push_str("派生自一个当前登录账户无法识别来源的仓库。\n"),
        None => {}
    }
    out.push_str(&format!("\n议题（{}）\n", r.issues.len()));
    out.push_str(&table(
        &["条目", "类型", "标题", "更新时间"],
        &item_rows(&r.issues),
    ));
    out.push_str(&format!("\n拉取请求（{}）\n", r.pulls.len()));
    out.push_str(&table(
        &["条目", "类型", "标题", "更新时间"],
        &item_rows(&r.pulls),
    ));
    if !r.checkouts.is_empty() {
        out.push_str("\n你的机器上\n");
        out.push_str(&checkouts(&r.checkouts));
    }
    out
}

pub fn github_item(d: &crate::github::hub::Detail) -> String {
    let i = &d.item;
    let mut out = format!(
        "{}#{} {}\n{} · {} · by {}\n{}\n\n{}\n",
        i.repo,
        i.number,
        i.title,
        if i.pull_request {
            "拉取请求"
        } else {
            "议题"
        },
        i.state,
        i.author,
        i.html_url,
        d.body.trim()
    );
    if let Some(p) = &d.pull {
        out.push_str(&format!(
            "\n{} → {} · {} 个文件 +{} −{} · 检查：{} 通过、{} 失败、{} 等待\n",
            p.head,
            p.base,
            p.additions,
            p.deletions,
            p.changed_files,
            p.checks.passed,
            p.checks.failed,
            p.checks.pending
        ));
    }
    for c in &d.comments {
        out.push_str(&format!(
            "\n— {} ({}):\n{}\n",
            c.author,
            ago(c.created_at),
            c.body.trim()
        ));
    }
    out
}

pub fn ipads(o: &crate::api::IpadsOut) -> String {
    if o.ipads.is_empty() {
        return "尚未配对 iPad。请使用 `kstudio ipad pair` 配对。\n".into();
    }
    o.ipads
        .iter()
        .map(|i| {
            format!(
                "{}  配对于 {}  可访问 {}\n",
                i.name,
                ago(i.paired_at),
                i.machines.join(", ")
            )
        })
        .collect()
}

pub fn ipad_removed(o: &crate::api::IpadRemovedOut) -> String {
    let mut out = format!("已取消配对 {}。\n", o.ipad.name);
    if !o.kept.is_empty() {
        out.push_str(&format!(
            "无法连接 {}，它们仍信任此 iPad；待其上线后请再次取消配对。\n",
            o.kept.join(", ")
        ));
    }
    out
}

pub fn connection(c: &crate::fleet::connection::Connection) -> String {
    let how = match c.via.as_str() {
        "direct" => "直接连接（QUIC）".to_string(),
        "ssh" => "通过 SSH 长连接".to_string(),
        _ => "当前未连接".to_string(),
    };
    let mut out = format!("{}: {how}", c.machine_id);
    if let Some(n) = &c.network {
        out.push_str(&format!(", {n}"));
    }
    if let Some(ms) = c.latency_ms {
        out.push_str(&format!("，往返 {ms} 毫秒"));
    }
    out.push('\n');
    if let Some(a) = &c.address {
        out.push_str(&format!("  直连地址  {a}\n"));
    }
    if let Some(s) = &c.service {
        out.push_str(&format!("  监听器以 {s} 服务运行\n"));
    }
    if let Some(n) = &c.note {
        out.push_str(&format!("  备注            {n}\n"));
    }
    if !c.direct {
        out.push_str(&format!(
            "\n使用 `kstudio connection {} --direct on` 开启直连。\n",
            c.machine_id
        ));
    }
    out
}

pub fn git_setup(g: &crate::api::GitSetupOut) -> String {
    let Some(version) = &g.setup.git else {
        return format!("{} 上未安装 Git。\n", g.machine_id);
    };
    let identity = match (&g.setup.name, &g.setup.email) {
        (Some(n), Some(e)) => format!("{n} <{e}>"),
        _ => "未设置：提交将失败".into(),
    };
    let push = match g.push.as_str() {
        "gh" => format!(
            "通过 GitHub CLI（@{}）",
            g.gh_account.clone().unwrap_or_default()
        ),
        "other" => format!(
            "通过 {}（可能未登录 GitHub）",
            g.setup
                .helpers
                .iter()
                .chain(g.setup.ssh_keys.iter())
                .cloned()
                .collect::<Vec<_>>()
                .join(", ")
        ),
        _ => "未登录 GitHub：推送将失败".into(),
    };
    let mut out = format!(
        "{} 上的 Git {version}\n  提交身份  {identity}\n  推送方式  {push}\n",
        g.machine_id
    );
    let mut fixes = Vec::new();
    if !g.can_commit {
        let who = match (&g.suggested_name, &g.suggested_email) {
            (Some(n), Some(e)) => format!(" (sets {n} <{e}>)"),
            _ => String::new(),
        };
        fixes.push(format!(
            "kstudio git setup {} --identity{who}",
            g.machine_id
        ));
    }
    if g.push != "gh" {
        fixes.push(match &g.gh_account {
            Some(_) => format!("kstudio git setup {} --credentials", g.machine_id),
            None => format!(
                "先在 {} 上登录 gh（gh auth login），然后执行：kstudio git setup {} --credentials",
                g.machine_id, g.machine_id
            ),
        });
    }
    if !fixes.is_empty() {
        out.push_str(&format!(
            "\nTo fix:\n{}",
            fixes.iter().map(|f| format!("  {f}\n")).collect::<String>()
        ));
    }
    out
}

pub fn checkouts(r: &[crate::fleet::model::Checkout]) -> String {
    let rows: Vec<Vec<String>> = r
        .iter()
        .map(|c| {
            let sync = match (c.ahead, c.behind) {
                (0, 0) => "已是最新".to_string(),
                (a, 0) => format!("领先 {a} 个提交"),
                (0, b) => format!("落后 {b} 个提交"),
                (a, b) => format!("领先 {a} 个提交，落后 {b} 个提交"),
            };
            vec![
                c.machine_id.clone(),
                c.path.clone(),
                c.repo.clone().unwrap_or_else(|| "—".into()),
                c.branch.clone(),
                if c.upstream.is_some() {
                    sync
                } else {
                    "无上游分支".into()
                },
                if c.dirty == 0 {
                    "无更改".into()
                } else {
                    format!("{} 个文件有更改", c.dirty)
                },
            ]
        })
        .collect();
    table(&["机器", "目录", "仓库", "分支", "同步", "更改"], &rows)
}

pub fn listing(l: &crate::fleet::files::Listing) -> String {
    let mut out = String::new();
    let shown = match l.path.strip_prefix(&l.home) {
        Some(rest) if !l.home.is_empty() => format!("~{rest}"),
        _ => l.path.clone(),
    };
    let _ = writeln!(out, "{}:{shown}", l.machine_id);
    if l.entries.is_empty() {
        out.push_str("（空）\n");
    }
    let rows: Vec<Vec<String>> = l
        .entries
        .iter()
        .map(|e| {
            let name = if e.folder {
                format!("{}/", e.name)
            } else if e.kind == "link" {
                format!("{}@", e.name)
            } else {
                e.name.clone()
            };
            let modified = e
                .modified
                .and_then(|t| chrono::DateTime::from_timestamp(t, 0))
                .map(|t| {
                    t.with_timezone(&chrono::Local)
                        .format("%Y-%m-%d %H:%M")
                        .to_string()
                })
                .unwrap_or_default();
            vec![name, e.size.map(util::bytes).unwrap_or_default(), modified]
        })
        .collect();
    if !rows.is_empty() {
        out.push_str(&table(&["名称", "规格", "修改时间"], &rows));
    }
    if l.more {
        out.push_str("（另有内容未显示）\n");
    }
    out
}

pub fn copied(r: &crate::api::CopyFilesResponse) -> String {
    let mut out = String::new();
    for o in &r.operations {
        let _ = writeln!(out, "{}: {}", o.title, o.status);
    }
    if let Some(n) = &r.next {
        let _ = writeln!(out, "{n}");
    }
    out
}

/// A machine's logs, as the flags that open each.
pub fn log_sources(s: &crate::fleet::logs::LogSources) -> String {
    use crate::fleet::logs::LogSource;
    let mut out = String::new();
    let mut section = |title: &str,
                       list: &[LogSource],
                       note: &Option<String>,
                       flag: &dyn Fn(&LogSource) -> String| {
        if list.is_empty() && note.is_none() {
            return;
        }
        out.push_str(&format!("{title}\n"));
        if let Some(n) = note {
            out.push_str(&format!("  ({n})\n"));
        }
        for x in list {
            let mut detail = x.detail.clone();
            if x.readable == Some(false) {
                detail = format!("{detail} (root only)");
            }
            out.push_str(&format!("  {:<44} {detail}\n", flag(x)));
        }
    };
    section("系统", &s.system, &s.system_note, &|x| {
        if x.kind == "kernel" {
            "--kernel".into()
        } else {
            "（默认）".into()
        }
    });
    section("文件", &s.files, &None, &|x| {
        format!("--file {}", x.detail)
    });
    section("容器", &s.docker, &s.docker_note, &|x| {
        format!("--container {}", x.name)
    });
    section("服务", &s.services, &s.services_note, &|x| {
        format!("--unit {}{}", x.name, if x.user { " --user" } else { "" })
    });
    out
}

/// A machine's services and containers, failed first.
pub fn services(l: &crate::fleet::services::ServiceList) -> String {
    let mut out = String::new();
    for (title, list, note) in [
        ("服务", &l.services, &l.services_note),
        ("容器", &l.containers, &l.containers_note),
    ] {
        if list.is_empty() && note.is_none() {
            continue;
        }
        out.push_str(&format!("{title}\n"));
        if let Some(n) = note {
            out.push_str(&format!("  ({n})\n"));
        }
        for s in list {
            let state = if s.kind == "docker" {
                s.status.clone()
            } else {
                s.state.clone()
            };
            let boot = match s.at_boot.as_str() {
                "enabled" => " · 开机启动",
                _ => "",
            };
            let yours = if s.user && s.kind == "service" {
                "（你的）"
            } else {
                ""
            };
            out.push_str(&format!(
                "  {:<36} {:<24} {}{boot}{yours}\n",
                s.name, state, s.detail
            ));
        }
    }
    out
}

/// A machine's servers and ports, web servers first.
pub fn ports(list: &[crate::fleet::ports::ListeningPort]) -> String {
    if list.is_empty() {
        return "那里没有监听的端口。\n".into();
    }
    let mut out = String::new();
    for p in list {
        let what = [
            Some(p.name()),
            p.container
                .clone()
                .filter(|c| Some(c) != p.title.as_ref())
                .map(|c| format!("容器 {c}")),
            (!p.process.is_empty() && p.title.is_some()).then(|| p.process.clone()),
        ]
        .into_iter()
        .flatten()
        .collect::<Vec<_>>()
        .join(" · ");
        let web = match p.status {
            Some(s) if p.web => format!("http {s}"),
            _ => String::new(),
        };
        let reach = if p.local_only() { "仅 localhost" } else { "" };
        out.push_str(&format!("  {:<6} {:<48} {:<9} {}\n", p.port, what, web, reach).trim_end());
        out.push('\n');
    }
    out
}

/// What the agents used, by model, and the cost at list prices.
pub fn usage(u: &crate::api::UsageOut) -> String {
    let short = |n: u64| match n {
        n if n >= 1_000_000_000 => format!("{:.1}B", n as f64 / 1e9),
        n if n >= 1_000_000 => format!("{:.1}M", n as f64 / 1e6),
        n if n >= 1_000 => format!("{:.0}K", n as f64 / 1e3),
        n => n.to_string(),
    };
    if u.models.is_empty() {
        return format!("最近 {} 天没有智能体用量。\n", u.days);
    }
    let mut out = format!(
        "最近 {} 天：按 API 价格计算为 ${:.2}（{}）\n\n",
        u.days, u.total_cost, u.prices_as_of
    );
    out.push_str(&format!(
        "  {:<24} {:<12} {:>9} {:>9} {:>11} {:>10}\n",
        "model", "agent", "requests", "output", "all tokens", "cost"
    ));
    for m in &u.models {
        let agent = match m.tool.as_str() {
            "claude" => "Claude Code",
            "codex" => "Codex",
            t => t,
        };
        let cost = m
            .cost
            .map(|c| format!("${c:.2}"))
            .unwrap_or_else(|| "无价格".into());
        out.push_str(&format!(
            "  {:<24} {:<12} {:>9} {:>9} {:>11} {:>10}\n",
            m.model,
            agent,
            m.tokens.requests,
            short(m.tokens.output),
            short(m.tokens.total()),
            cost
        ));
    }
    for e in &u.errors {
        out.push_str(&format!(
            "\n  {}: {}\n",
            e["machine_id"].as_str().unwrap_or(""),
            e["error"].as_str().unwrap_or("")
        ));
    }
    out
}

/// A machine's GPUs, then its busiest processes.
pub fn processes(l: &crate::fleet::procs::ProcessList, n: usize) -> String {
    let mb = |b: u64| {
        if b >= 1 << 30 {
            format!("{:.1} GB", b as f64 / (1u64 << 30) as f64)
        } else {
            format!("{} MB", b >> 20)
        }
    };
    let mut out = String::new();
    for g in &l.gpus {
        let mem = match (g.memory_used, g.memory_total) {
            (Some(u), Some(t)) => format!("{} / {}", mb(u), mb(t)),
            (Some(u), None) => format!("已使用 {}", mb(u)),
            _ => String::new(),
        };
        out.push_str(&format!(
            "GPU  {}  使用率 {:.0}%  {mem}\n",
            g.name,
            g.busy.unwrap_or(0.)
        ));
    }
    if !l.gpus.is_empty() {
        out.push('\n');
    }
    out.push_str(&format!(
        "  {:>7} {:<10} {:>7} {:>9}  {}\n",
        "pid", "user", "cpu", "memory", "command"
    ));
    for p in l.processes.iter().take(n) {
        let cmd: String = p.command.chars().take(80).collect();
        out.push_str(&format!(
            "  {:>7} {:<10} {:>6.1}% {:>9}  {}\n",
            p.pid,
            p.user.chars().take(10).collect::<String>(),
            p.cpu,
            mb(p.memory),
            cmd
        ));
    }
    out.push_str(&format!("\n{} 个进程，{} 核。\n", l.total, l.cores));
    out
}
