mod api;
mod cli;
mod cloud;
mod config;
#[path = "../agent/src/crash.rs"]
mod crash;
mod demo;
mod fleet;
mod github;
#[cfg_attr(not(feature = "gui"), allow(dead_code))]
mod instance;
mod mcp;
mod ops;
mod plugin_host;
mod probe;
mod runtime;
#[cfg_attr(not(feature = "gui"), allow(dead_code))]
mod share;
mod shell_command;
mod skill;
#[cfg(feature = "gui")]
mod ui;
mod update;
mod util;

use std::io::IsTerminal;
use std::path::PathBuf;
use std::process::ExitCode;
use std::sync::Arc;

use anyhow::Context;
use clap::{Args, CommandFactory, FromArgMatches, Parser, Subcommand};
use serde::Serialize;

use crate::api::{ApiError, ApiResult};
use crate::config::{Paths, display_path};
use crate::fleet::Engine;

/// 在一个应用中管理所有机器：智能体会话、桌面、文件、GitHub、
/// 工作区和自托管 Runner。智能体也可通过 `kstudio mcp` 操作，
/// 或在任意命令中使用 --json。
#[derive(Args)]
struct RuntimeArgs {
    /// 输出 JSON（供智能体与脚本使用）
    #[arg(long)]
    json: bool,
}

#[derive(Parser)]
#[command(
    name = "kstudio",
    version,
    about,
    args_conflicts_with_subcommands = true,
    help_template = "{before-help}{about-with-newline}\n用法：{usage}\n\n命令：\n{subcommands}\n选项：\n{options}{after-help}"
)]
struct Cli {
    #[command(subcommand)]
    command: Option<Command>,

    #[command(flatten)]
    open: OpenArgs,
}

#[derive(Subcommand)]
enum Command {
    /// 打开控制台窗口（默认）
    Open(OpenArgs),
    /// 查看本地运行时清单（容器 / 镜像 / 卷 / 网络）
    Runtime(RuntimeArgs),
    /// 工作流：多实例、角色职责、绑定和默认模板（与 MCP workflow_* 同形）
    Workflow(WorkflowArgs),
    /// 概览机器、GitHub 状态和待处理事项
    Status(StatusArgs),
    /// 列出机器、资源和 Runner 概况
    Machines(AgentArgs),
    /// 查看机器的 Runner、诊断和资源详情
    Machine(MachineArgs),
    /// 将机器添加到 config.toml 并检查
    AddMachine(AddMachineArgs),
    /// 从 config.toml 移除机器（机器上仅关闭此应用的直接连接）
    RemoveMachine(MachineArgs),
    /// 重命名机器（ID 保持不变）
    RenameMachine(RenameMachineArgs),
    /// 停止连接机器（其会话继续运行），直到执行 `kstudio connect`
    Disconnect(MachineArgs),
    /// 重新连接并检查机器
    Connect(MachineArgs),
    /// 列出 Runner
    Runners(RunnersArgs),
    /// 查看排队和运行中的自托管任务
    Jobs(AgentArgs),
    /// 取消任务所属的工作流运行（包括其中全部任务）
    CancelRun(CancelRunArgs),
    /// 在机器上安装 Runner 并注册到 GitHub
    Install(InstallArgs),
    /// 启动、停止、重启、查看日志或移除 Runner
    Runner(RunnerArgs),
    /// 关注 GitHub 组织或仓库（owner/name）以获取实时 Runner 状态和任务
    Watch(ScopesArgs),
    /// 停止关注 GitHub 组织或仓库
    Unwatch(ScopesArgs),
    /// 查看或修改设置
    Settings(SettingsArgs),
    /// 列出 ~/.ssh/config 中可用于添加机器的主机别名
    SshHosts(AgentArgs),
    /// 查看机器文件夹内容：`kstudio files beelink:~/build`
    #[command(alias = "ls")]
    Files(FilesArgs),
    /// 在机器间复制文件和文件夹：`kstudio cp beelink:~/build/app.tar.gz mac-studio:~/Downloads`
    Cp(CpArgs),
    /// 智能体工作区：机器上的持久工作环境
    #[command(alias = "ws", subcommand)]
    Workspace(WorkspaceCommand),
    /// 你的 GitHub：待办、仓库、议题和拉取请求
    #[command(alias = "gh", subcommand)]
    Github(GithubCommand),
    /// 查看机器上的 Git 检出，并执行获取、拉取或推送
    Checkouts(CheckoutsArgs),
    /// 检查机器上的 Git 能否提交和推送，并进行设置
    #[command(subcommand)]
    Git(GitCommand),
    /// KStudio 连接机器的方式（直连或 SSH）；用 --direct on|off 修改
    Connection(ConnectionArgs),
    /// 管理可连接机器的 iPad（KStudio iPad 版）：二维码配对、列出或取消配对
    #[command(subcommand)]
    Ipad(IpadCommand),
    /// 机器桌面：截图或发送鼠标键盘输入
    #[command(subcommand)]
    Desktop(DesktopCommand),
    /// 读取机器的系统、服务、文件或容器日志（--list 查看可用日志）
    Logs(LogsArgs),
    /// 查看机器的服务和容器，或启动、停止、重启、启用、禁用其中一个
    Services(ServicesArgs),
    /// 查看机器上监听的端口和服务器
    Ports(MachineArgs),
    /// 查看智能体（Claude Code、Codex）用量及按 API 价格计算的费用
    Usage(UsageArgs),
    /// 通过 SSH 在编辑器（Zed、Cursor 或 VS Code）中打开机器文件夹
    Edit(OpenFolderArgs),
    /// 查看机器上最忙碌的进程和 GPU
    Ps(PsArgs),
    /// 停止机器上的进程（--force 强制终止）
    Kill(KillArgs),
    /// 在多台机器上同时运行命令（--on a,b 或 --all）
    Run(FleetRunArgs),
    /// 通过 Wake on LAN 唤醒休眠或关机的机器
    Wake(MachineArgs),
    /// 开机、关机或重启机器。普通机器仅支持关机和重启，开机请使用 wake
    Power(PowerArgs),
    /// 管理机器上的虚拟机：Windows（Docker + KVM）和 Linux 容器
    #[command(subcommand)]
    Vm(VmCommand),
    /// 计划任务：按设定时间在机器上运行命令或智能体会话
    #[command(alias = "schedules", subcommand)]
    Schedule(ScheduleCommand),
    /// 将机器端口转发到此电脑（localhost），按 Ctrl-C 停止
    Forward(ForwardArgs),
    /// 云机器：创建 DigitalOcean Droplet 或阿里云 ECS、开关机或销毁
    #[command(subcommand)]
    Cloud(CloudCommand),
    /// 智能体会话：在机器上持续运行 Claude Code、Codex、OpenCode、Kimi Code、Qoder 等
    #[command(alias = "sessions", subcommand)]
    Session(SessionCommand),
    /// 任务箱：将任务交给在独立容器中工作的智能体
    #[command(name = "box", alias = "boxes", subcommand)]
    Boxes(BoxCommand),
    /// 通过 stdio 为 AI 智能体运行 MCP 服务器（Claude Code、Codex 等）
    Mcp(McpArgs),
    /// 安装 KStudio 技能，让智能体（Claude Code、Codex、Hermes 等）学习此 CLI
    #[command(subcommand)]
    Skill(SkillCommand),
    /// 检查所有机器一次并输出报告
    Check(CheckArgs),
    /// 生成初始 config.toml
    Init(InitArgs),
    /// 显示 KStudio 的文件位置
    Paths(CommonArgs),
    /// 将 `kstudio` 加入 PATH（macOS：/usr/local/bin，Linux：~/.local/bin，
    /// Windows：将此文件夹加入用户 PATH），或将其移除
    ShellCommand(ShellCommandArgs),
    /// 检查 KStudio 是否有新版本及更新方法
    Updates(UpdatesArgs),
    /// 退出正在运行的 KStudio（机器上的会话会继续运行）
    Quit(CommonArgs),
}

#[derive(Args)]
struct UpdatesArgs {
    /// 输出机器可读的 JSON
    #[arg(long)]
    json: bool,
}

#[derive(Args)]
struct WorkflowArgs {
    #[command(flatten)] agent:AgentArgs,
    #[arg(value_enum)] action:WorkflowAction,
    /// API 请求 JSON；字段与同名 MCP workflow_* 工具一致
    #[arg(long,conflicts_with="input_file")] input:Option<String>,
    /// 从文件读取 API 请求 JSON
    #[arg(long,value_name="FILE")] input_file:Option<PathBuf>,
}
#[derive(Clone,Copy,clap::ValueEnum)]
enum WorkflowAction {List,Create,Get,Update,Delete,Archive,ListTemplates,SetDefaultTemplate,SaveAsTemplate,ImportTemplate,SetRole,Start,Verify}
impl WorkflowAction {
    fn method(self)->&'static str {match self {
        Self::List=>"workflow_list",Self::Create=>"workflow_create",Self::Get=>"workflow_get",Self::Update=>"workflow_update",
        Self::Delete=>"workflow_delete",Self::Archive=>"workflow_archive",Self::ListTemplates=>"workflow_list_templates",
        Self::SetDefaultTemplate=>"workflow_set_default_template",Self::SaveAsTemplate=>"workflow_save_as_template",
        Self::ImportTemplate=>"workflow_import_template",Self::SetRole=>"workflow_set_role",
        Self::Start=>"workflow_start",Self::Verify=>"workflow_verify",
    }}
}

#[derive(Args)]
struct ShellCommandArgs {
    /// status（默认）、install 或 remove
    #[arg(value_enum, default_value = "status")]
    action: ShellCommandAction,
    /// 输出机器可读的 JSON
    #[arg(long)]
    json: bool,
}

#[derive(Clone, Copy, clap::ValueEnum)]
enum ShellCommandAction {
    Status,
    Install,
    Remove,
}

#[derive(Args, Clone)]
struct CommonArgs {
    /// 配置目录 [默认：~/.config/kstudio（Windows 为 %APPDATA%\\kstudio），或 $KSTUDIO_HOME]
    #[arg(long, value_name = "DIR")]
    config_dir: Option<PathBuf>,

    /// 机器清单文件 [默认：<config-dir>/config.toml]
    #[arg(long, short = 'f', value_name = "FILE")]
    inventory: Option<PathBuf>,
}

impl CommonArgs {
    fn paths(&self) -> Paths {
        let paths = Paths::resolve(self.config_dir.clone(), self.inventory.clone());
        crash::log_to(paths.dir.join("crash.log"));
        paths
    }
}

#[derive(Args, Clone)]
struct OpenArgs {
    #[command(flatten)]
    common: CommonArgs,

    /// 使用模拟机器而非真实机器运行
    #[arg(long)]
    demo: bool,

    /// 启动时打开指定视图（用于截图和调试），例如：
    /// "jobs"、"settings"、"machine:<id>"、"runner:<id>"、"install:<machine-id>"、"add-machine"、"logs:<runner-id>"、
    /// "sidebar:<width>"、"activity-filter:<failed|operations|agents>"；以逗号分隔
    #[arg(long, hide = true, value_name = "VIEW")]
    view: Option<String>,
    #[arg(long, hide = true)]
    update_nonce: Option<String>,
}

/// 所有面向智能体命令的通用参数。
#[derive(Args, Clone)]
struct AgentArgs {
    #[command(flatten)]
    common: CommonArgs,

    /// 使用模拟机器（可安全试验，不接触真实机器或 GitHub）
    #[arg(long)]
    demo: bool,

    /// 在标准输出中打印 JSON（错误格式为 {"error": {...}}）
    #[arg(long)]
    json: bool,
}

#[derive(Args)]
struct StatusArgs {
    #[command(flatten)]
    agent: AgentArgs,

    /// 先通过 SSH 重新检查所有机器并同步 GitHub
    #[arg(long)]
    refresh: bool,
}

#[derive(Args)]
struct MachineArgs {
    #[command(flatten)]
    agent: AgentArgs,

    /// 机器 ID（例如 mac-studio）或名称
    machine_id: String,
}

#[derive(Args)]
struct RenameMachineArgs {
    #[command(flatten)]
    agent: AgentArgs,

    /// 机器 ID（例如 mac-studio）或名称
    machine_id: String,

    /// 新名称，例如 "Studio"
    name: String,
}

#[derive(Args)]
struct AddMachineArgs {
    #[command(flatten)]
    agent: AgentArgs,

    /// 显示名称，例如 "Mac Studio"
    #[arg(long)]
    name: String,

    /// SSH 目标（user@host、~/.ssh/config 别名）或 "local"
    #[arg(long)]
    host: String,

    /// 添加后不检查机器
    #[arg(long)]
    no_check: bool,
}

#[derive(Args)]
struct RunnersArgs {
    #[command(flatten)]
    agent: AgentArgs,

    /// 仅显示此机器上的 Runner
    #[arg(long, value_name = "ID")]
    machine: Option<String>,

    /// 仅显示此状态的 Runner
    #[arg(long, value_parser = ["working", "idle", "offline", "unknown"])]
    state: Option<String>,
}

#[derive(Args)]
struct InstallArgs {
    #[command(flatten)]
    agent: AgentArgs,

    /// 要安装到的机器
    machine_id: String,

    /// 要注册到的 GitHub 组织或 owner/repo（仅关注一个时可省略）
    #[arg(long)]
    scope: Option<String>,

    /// Runner 数量（命名为 <machine-id>-01、-02…）
    #[arg(long, conflicts_with = "name")]
    count: Option<usize>,

    /// Runner 名称（可重复使用此参数）
    #[arg(long = "name", value_name = "NAME")]
    name: Vec<String>,

    /// 额外标签（可重复使用此参数）
    #[arg(long = "label", value_name = "LABEL")]
    label: Vec<String>,

    /// 组织 Runner 组
    #[arg(long, value_name = "GROUP")]
    group: Option<String>,

    /// Runner 运行方式：auto（优先服务，其次 Docker，最后后台）、service、background、docker、kbox
    #[arg(long, value_name = "MODE", default_value = "auto")]
    mode: String,

    /// --mode docker / kbox 使用的镜像 [默认：ghcr.io/actions/actions-runner:<最新 Runner 版本>]
    #[arg(long, value_name = "IMAGE")]
    image: Option<String>,

    /// --mode docker：向任务提供宿主机 Docker socket（等同 root 权限，仅限可信工作流）
    #[arg(long)]
    docker_socket: bool,

    /// 等同于 --mode background（运行 run.sh，重启后不保留）
    #[arg(long, conflicts_with = "mode")]
    no_service: bool,

    /// 立即返回操作 ID
    #[arg(long)]
    no_wait: bool,

    /// 等待秒数
    #[arg(long, default_value_t = 900)]
    timeout: u64,
}

#[derive(Args)]
struct CancelRunArgs {
    #[command(flatten)]
    agent: AgentArgs,

    /// 任务 ID（来自 `kstudio jobs --json`）
    job_id: u64,

    /// 立即返回操作 ID
    #[arg(long)]
    no_wait: bool,
}

#[derive(Args)]
struct RunnerArgs {
    #[command(flatten)]
    agent: AgentArgs,

    /// start、stop、restart、logs、remove 或 update
    #[arg(value_parser = ["start", "stop", "restart", "logs", "remove", "update"])]
    action: String,

    /// Runner ID（<machine-id>/<name>、github/<name>）或唯一名称
    runner_id: String,

    /// remove 时同时删除 Runner 文件夹
    #[arg(long)]
    delete_files: bool,

    /// 立即返回操作 ID
    #[arg(long)]
    no_wait: bool,

    /// 等待秒数
    #[arg(long, default_value_t = 180)]
    timeout: u64,
}

#[derive(Args)]
struct ScopesArgs {
    #[command(flatten)]
    agent: AgentArgs,

    /// 组织（acme）或仓库（acme/api）
    #[arg(required = true)]
    scopes: Vec<String>,
}

#[derive(Args)]
struct SettingsArgs {
    #[command(flatten)]
    agent: AgentArgs,

    /// GitHub 轮询间隔（秒）
    #[arg(long, value_name = "SECS")]
    poll: Option<u32>,

    /// 每个组织扫描任务的最近推送仓库数
    #[arg(long, value_name = "N")]
    scan_repos: Option<u32>,

    /// 自动检查机器的间隔（分钟，0 为关闭）
    #[arg(long, value_name = "MINS")]
    check_interval: Option<u32>,

    /// GitHub REST API 地址（GitHub Enterprise Server）
    #[arg(long, value_name = "URL")]
    api_url: Option<String>,
}

#[derive(Subcommand)]
enum GithubCommand {
    /// 审查请求、分配给你的议题和你的开放拉取请求
    Inbox(AgentArgs),
    /// 你的仓库，按最近推送排序
    Repos(AgentArgs),
    /// 仓库的开放议题和拉取请求、最近运行及本地检出
    Repo(GhRepoArgs),
    /// 已登录的 GitHub CLI 账户及 KStudio 当前使用的账户
    Accounts(AgentArgs),
    /// 切换 KStudio 使用的 GitHub CLI 账户
    Use(GhUseArgs),
    /// 收藏仓库（优先显示），或用 --remove 取消收藏
    #[command(alias = "fav")]
    Favorite(GhFavoriteArgs),
    /// 查看议题或拉取请求及其对话（URL 或 owner/name#123）
    #[command(alias = "pr")]
    Issue(GhItemArgs),
}

#[derive(Args)]
struct GhRepoArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// owner/name 或 GitHub URL
    repo: String,
}

#[derive(Subcommand)]
enum ScheduleCommand {
    /// 查看机器上的计划任务（--on 指定一台）及最近运行
    Ls(ScheduleLsArgs),
    /// 添加任务，例如 `kstudio schedule add beelink --name Tests --every day --at 09:00 --command "make test"`
    Add(ScheduleAddArgs),
    /// 删除任务
    Rm(ScheduleRefArgs),
    /// 立即运行任务
    Run(ScheduleRefArgs),
    /// 查看最近运行及最新一次输出
    Log(ScheduleRefArgs),
}

#[derive(Args)]
struct ScheduleLsArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 指定一台机器
    #[arg(long)]
    on: Option<String>,
}

#[derive(Args)]
struct ScheduleAddArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 运行任务的机器
    machine: String,
    #[arg(long)]
    name: String,
    /// 15m（每 15 分钟）、2h、day、weekdays 或 mon,thu 等日期
    #[arg(long)]
    every: String,
    /// 机器本地时间 HH:MM（按小时运行时表示分钟）
    #[arg(long)]
    at: Option<String>,
    /// 要运行的 Shell 命令
    #[arg(long)]
    command: Option<String>,
    /// 或智能体会话：claude、codex、opencode、gemini、agy、cursor、grok、pi
    #[arg(long = "agent")]
    cli: Option<String>,
    /// 向智能体发送的提示词
    #[arg(long)]
    prompt: Option<String>,
    /// 运行目录（默认 ~）
    #[arg(long)]
    folder: Option<String>,
}

#[derive(Args)]
struct ScheduleRefArgs {
    #[command(flatten)]
    agent: AgentArgs,
    machine: String,
    /// 计划任务 ID（s-…）
    id: String,
}

/// `--every` and `--at` as a schedule's `when`.
fn parse_every(every: &str, at: Option<String>) -> Result<kstudio_when::When, String> {
    let e = every.trim().to_ascii_lowercase();
    let num = |s: &str| {
        s.parse::<u32>()
            .map_err(|_| format!("KStudio 不支持计划周期 \"{every}\"。"))
    };
    let (kind, n, days): (&str, Option<u32>, Vec<String>) = if let Some(m) = e
        .strip_suffix('m')
        .filter(|m| m.chars().all(|c| c.is_ascii_digit()))
    {
        ("minutes", Some(num(m)?), Vec::new())
    } else if let Some(h) = e
        .strip_suffix('h')
        .filter(|h| h.chars().all(|c| c.is_ascii_digit()))
    {
        ("hours", Some(num(h)?), Vec::new())
    } else if matches!(e.as_str(), "day" | "daily") {
        ("day", None, Vec::new())
    } else if e == "weekdays" {
        ("weekdays", None, Vec::new())
    } else {
        (
            "week",
            None,
            e.split(',')
                .map(|d| d.trim().to_string())
                .filter(|d| !d.is_empty())
                .collect(),
        )
    };
    let at = match (kind, at) {
        ("minutes", _) => None,
        ("hours", a) => Some(a.unwrap_or_else(|| "00:00".into())),
        (_, Some(a)) => Some(a),
        (_, None) => return Err("请使用 --at HH:MM 指定时间。".into()),
    };
    Ok(kstudio_when::When {
        every: kind.into(),
        n,
        at,
        days,
    })
}

mod kstudio_when {
    pub use crate::fleet::schedules::When;
}

#[derive(Subcommand)]
enum VmCommand {
    /// 查看可运行虚拟机的机器及支持的系统
    Options(AgentArgs),
    /// 创建虚拟机并添加到机器列表（Windows 自动安装需 15–30 分钟）
    Create(VmCreateArgs),
    /// 删除 KStudio 创建的虚拟机及其容器、磁盘和机器记录
    Destroy(CloudMachineArgs),
}

#[derive(Args)]
struct VmCreateArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 在 KStudio 中的名称
    name: String,
    /// windows-11、windows-10、windows-server-2025、windows-server-2022、ubuntu-26.04、
    /// ubuntu-24.04、debian-13、fedora、alpine 或 arch
    #[arg(long)]
    system: String,
    /// 运行虚拟机的机器（默认选择满足条件且可用内存最多的机器）
    #[arg(long)]
    on: Option<String>,
    #[arg(long)]
    cpus: Option<u32>,
    /// 内存（GB）
    #[arg(long)]
    memory: Option<u32>,
    /// Windows 磁盘（GB）
    #[arg(long)]
    disk: Option<u32>,
    /// Linux 虚拟机要安装的智能体 CLI，以逗号分隔：claude、codex、gemini、opencode、pi
    #[arg(long)]
    install: Option<String>,
    /// 立即返回操作 ID
    #[arg(long)]
    no_wait: bool,
}

#[derive(Subcommand)]
enum IpadCommand {
    /// 配对 iPad：显示二维码，使用 KStudio iPad 版扫描
    Pair(IpadPairArgs),
    /// 列出从此处配对的 iPad
    Ls(AgentArgs),
    /// 取消 iPad 配对：信任它的机器将删除其密钥
    Rm(IpadRmArgs),
}

#[derive(Args)]
struct IpadPairArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 允许配对的机器（可重复指定）[默认：除本机外的所有在线机器]
    #[arg(long = "machine", value_name = "MACHINE")]
    machines: Vec<String>,
    /// 无需确认直接配对（请核对两端验证码一致）
    #[arg(long)]
    yes: bool,
}

#[derive(Args)]
struct IpadRmArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// iPad 名称或密钥（`kstudio ipad ls --json`）
    ipad: String,
}

#[derive(Subcommand)]
enum CloudCommand {
    /// 新云机器的账户、区域、规格和默认值
    Options(AgentArgs),
    /// 云机器费用：当前、本月、月底预估和账户账单
    Usage(AgentArgs),
    /// 创建并设置云实例，然后添加到机器列表（存在期间持续计费）
    Create(CloudCreateArgs),
    /// 删除云实例并从 KStudio 移除
    Destroy(CloudMachineArgs),
    /// 云机器开机或关机（当前提供商均设置为关机后继续计费）
    Power(CloudPowerArgs),
    /// 登录 DigitalOcean 或阿里云（AccessKey 使用 --aliyun）
    Login(CloudLoginArgs),
    /// 退出当前云服务提供商登录
    Logout(AgentArgs),
}

#[derive(Args)]
struct CloudCreateArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器名称
    name: String,
    /// 云服务提供商：digitalocean 或 aliyun（默认使用设置）
    #[arg(long, value_parser = ["digitalocean", "aliyun"])]
    provider: Option<String>,
    /// 区域标识，例如 nyc3 或 cn-hangzhou（默认使用设置）
    #[arg(long)]
    region: Option<String>,
    /// 规格标识，例如 s-2vcpu-4gb 或 ecs.g8i.large（默认使用设置）
    #[arg(long)]
    size: Option<String>,
    /// 阿里云可用区，例如 cn-hangzhou-j
    #[arg(long)]
    zone: Option<String>,
    /// 阿里云公共镜像 ID
    #[arg(long)]
    image: Option<String>,
    /// 阿里云 VPC ID
    #[arg(long)]
    vpc: Option<String>,
    /// 阿里云 vSwitch ID
    #[arg(long)]
    vswitch: Option<String>,
    /// 阿里云安全组 ID
    #[arg(long)]
    security_group: Option<String>,
    /// 阿里云系统盘类别（默认 cloud_essd）
    #[arg(long)]
    system_disk_category: Option<String>,
    /// 阿里云系统盘大小（GB，20–2048）
    #[arg(long)]
    system_disk_size: Option<u32>,
    /// 阿里云公网出带宽（Mbit/s，1–100）
    #[arg(long)]
    internet_max_bandwidth_out: Option<u32>,
    /// 预装组件，以逗号分隔：docker、gh、node、python、go、rust、php、ruby、
    /// java、bun、deno、dotnet、claude、codex、gemini、opencode、pi、tailscale
    /// （"" 表示不预装；默认使用设置）
    #[arg(long)]
    install: Option<String>,
    /// 立即返回操作 ID
    #[arg(long)]
    no_wait: bool,
}

#[derive(Args)]
struct CloudMachineArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
}

#[derive(Args)]
struct PowerArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
    /// on、off 或 restart
    #[arg(value_parser = ["on", "off", "restart"])]
    state: String,
}

#[derive(Args)]
struct CloudPowerArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
    /// on 或 off
    #[arg(value_parser = ["on", "off"])]
    state: String,
}

#[derive(Args)]
struct CloudLoginArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// DigitalOcean API 令牌（保存在钥匙串中）。`-` 从标准输入读取，
    /// 避免令牌出现在 Shell 历史记录和进程列表中：
    /// `pbpaste | kstudio cloud login --token -`
    #[arg(long, conflicts_with_all = ["doctl", "browser", "aliyun"])]
    token: Option<String>,
    /// 使用 doctl 登录
    #[arg(long, conflicts_with_all = ["browser", "aliyun"])]
    doctl: bool,
    /// 在浏览器中登录
    #[arg(long, conflicts_with = "aliyun")]
    browser: bool,
    /// 使用阿里云 AccessKey 登录（凭据保存在系统钥匙串中）
    #[arg(long)]
    aliyun: bool,
    /// 阿里云 AccessKey ID，也可通过环境变量提供
    #[arg(long, env = "ALIBABA_CLOUD_ACCESS_KEY_ID", requires = "aliyun")]
    access_key_id: Option<String>,
    /// 阿里云 AccessKey Secret，建议通过环境变量提供，避免进入 Shell 历史
    #[arg(long, env = "ALIBABA_CLOUD_ACCESS_KEY_SECRET", requires = "aliyun")]
    access_key_secret: Option<String>,
}

#[derive(Subcommand)]
enum DesktopCommand {
    /// 保存机器屏幕截图（JPEG）
    Shot(DesktopShotArgs),
    /// 发送输入：JSON 列表，例如 '[{"type":"click","x":100,"y":200},{"type":"text","text":"hi"}]'
    Input(DesktopInputArgs),
    /// 列出机器的显示器（包括虚拟显示器）
    Displays(MachineArgs),
    /// 列出机器桌面上的应用窗口（用 --display window:<id> 显示指定窗口）
    Windows(MachineArgs),
    /// 添加虚拟显示器（相当于接入另一块屏幕）
    Add(DesktopAddArgs),
    /// 移除 KStudio 添加的虚拟显示器
    Remove(DesktopRemoveArgs),
    /// 修改显示器分辨率或缩放
    Set(DesktopSetArgs),
    /// 通过 KStudio 在本机应用中打开机器的远程桌面（RDP），按 Ctrl-C 停止
    Rdp(MachineArgs),
    /// 通过 KStudio 在本机应用中打开机器的 VNC（Mac 屏幕共享），按 Ctrl-C 停止
    Vnc(MachineArgs),
}

#[derive(Args)]
struct PsArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
    /// 显示数量
    #[arg(short = 'n', long, default_value_t = 20)]
    lines: usize,
}

#[derive(Args)]
struct FleetRunArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称，以逗号分隔
    #[arg(long, value_delimiter = ',', required_unless_present = "all")]
    on: Vec<String>,
    /// 所有在线机器
    #[arg(long, conflicts_with = "on")]
    all: bool,
    /// 每台机器允许运行的秒数
    #[arg(long, default_value_t = 600)]
    timeout: u64,
    /// 要运行的命令（加引号，或放在 -- 后）
    #[arg(required = true, trailing_var_arg = true, allow_hyphen_values = true)]
    command: Vec<String>,
}

#[derive(Args)]
struct KillArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
    pid: u32,
    /// 使用 SIGKILL 而非 SIGTERM
    #[arg(long)]
    force: bool,
}

#[derive(Args)]
struct OpenFolderArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// <machine>:<folder>，例如 beelink:~/code/api
    target: String,
    /// zed、cursor 或 vscode（默认使用“设置 › 通用 › 编辑器”，或第一个已安装编辑器）
    #[arg(long, default_value = "")]
    editor: String,
    /// 打印命令而不执行
    #[arg(long)]
    print: bool,
}

#[derive(Args)]
struct UsageArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 最近 N 天
    #[arg(long, default_value_t = 7)]
    days: u32,
    /// 仅此机器
    machine: Option<String>,
}

#[derive(Args)]
struct ForwardArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
    /// 远端端口
    port: u16,
    /// 本地端口（默认与远端相同，或下一个空闲端口）
    #[arg(long)]
    local: Option<u16>,
}

#[derive(Args)]
struct ServicesArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
    /// start、stop、restart、enable 或 disable（省略则列出）
    action: Option<String>,
    /// 服务或容器
    name: Option<String>,
    /// 指定为容器（服务同名时使用）
    #[arg(long)]
    container: bool,
}

#[derive(Args)]
struct LogsArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
    /// 列出可读取的日志
    #[arg(long)]
    list: bool,
    /// 内核日志（Linux）
    #[arg(long, conflicts_with_all = ["file", "unit", "container"])]
    kernel: bool,
    /// 日志文件
    #[arg(long, conflicts_with_all = ["unit", "container"])]
    file: Option<String>,
    /// systemd 单元（nginx、actions.runner…）
    #[arg(long, conflicts_with = "container")]
    unit: Option<String>,
    /// 用户自己的单元（systemctl --user）
    #[arg(long, requires = "unit")]
    user: bool,
    /// Docker 容器（名称或 ID）
    #[arg(long)]
    container: Option<String>,
    /// 行数（默认 200）
    #[arg(short = 'n', long, default_value_t = 200)]
    lines: u64,
    /// 仅显示包含此文本的行（不区分大小写）
    #[arg(long)]
    grep: Option<String>,
    /// 持续输出新行（Ctrl-C 停止）
    #[arg(long)]
    follow: bool,
}

#[derive(Args)]
struct DesktopSetArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
    /// 显示器 ID（见 `kstudio desktop displays`）
    display: String,
    /// 分辨率，例如 3840x2160（须为支持的模式）
    #[arg(long)]
    size: Option<String>,
    /// 桌面缩放倍数：1、2…
    #[arg(long)]
    scale: Option<f64>,
}

#[derive(Args)]
struct DesktopAddArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
    /// 尺寸，例如 2560x1440（默认与主显示器相同）
    #[arg(long)]
    size: Option<String>,
    /// 显示器名称
    #[arg(long)]
    name: Option<String>,
}

#[derive(Args)]
struct DesktopRemoveArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
    /// 显示器 ID（见 `kstudio desktop displays`）
    display: String,
}

#[derive(Args)]
struct DesktopShotArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
    /// 保存位置（默认 <machine>-desktop.jpg）
    #[arg(short, long)]
    output: Option<std::path::PathBuf>,
    /// 指定显示器（见 `kstudio desktop displays`）
    #[arg(long)]
    display: Option<String>,
}

#[derive(Args)]
struct DesktopInputArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
    /// 输入事件（JSON）
    events: String,
    /// 指定显示器（见 `kstudio desktop displays`）
    #[arg(long)]
    display: Option<String>,
}

#[derive(Args)]
struct FilesArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// <machine>[:<folder>]，例如 beelink:~/build（默认主目录）
    target: String,
}

#[derive(Args)]
struct CpArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// <machine>:<path>... <machine>:<folder>：源机器上的文件和文件夹，
    /// 以及目标文件夹（不存在则创建，同名文件会替换）
    #[arg(required = true, num_args = 2..)]
    paths: Vec<String>,
    /// 开始复制后立即返回，不等待完成
    #[arg(long)]
    no_wait: bool,
}

#[derive(Args)]
struct ConnectionArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
    /// 使用 QUIC 直连（on）或仅使用 SSH（off）
    #[arg(long, value_name = "on|off")]
    direct: Option<String>,
}

#[derive(Subcommand)]
enum GitCommand {
    /// 查看机器上的 Git 姓名、邮箱和 GitHub 登录方式
    Status(GitMachineArgs),
    /// 设置 Git 姓名和邮箱（来自 GitHub 账户）及 GitHub 登录（通过 gh）
    Setup(GitSetupArgs),
}

#[derive(Args)]
struct GitMachineArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
}

#[derive(Args)]
struct GitSetupArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
    /// 设置 Git 姓名和邮箱：未指定时使用 GitHub 姓名和隐私 noreply 地址
    #[arg(long)]
    identity: bool,
    #[arg(long, requires = "identity")]
    name: Option<String>,
    #[arg(long, requires = "identity")]
    email: Option<String>,
    /// 让 Git 使用机器上的 GitHub CLI 登录访问 github.com（gh auth setup-git）
    #[arg(long)]
    credentials: bool,
}

#[derive(Args)]
struct GhUseArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// GitHub 账户（见 `kstudio github accounts`）
    #[arg(required_unless_present = "machine")]
    login: Option<String>,
    /// 改用此机器上的 GitHub CLI 登录
    #[arg(long, value_name = "MACHINE")]
    machine: Option<String>,
}

#[derive(Args)]
struct GhFavoriteArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// owner/name 或 GitHub URL
    repo: String,
    /// 取消收藏
    #[arg(long)]
    remove: bool,
}

#[derive(Args)]
struct GhItemArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 议题或拉取请求 URL，或 owner/name#123
    reference: String,
}

#[derive(Args)]
struct CheckoutsArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 仅此机器
    #[arg(long, value_name = "MACHINE")]
    machine: Option<String>,
    /// 仅此仓库（owner/name）的检出
    #[arg(long)]
    repo: Option<String>,
    /// 在 --machine 的 --path 检出中执行 git fetch、pull 或 push
    #[arg(long, value_name = "ACTION", requires_all = ["machine", "path"])]
    git: Option<String>,
    /// 检出目录（与 --git 一起使用）
    #[arg(long)]
    path: Option<String>,
}

#[derive(Subcommand)]
enum SessionCommand {
    /// 列出会话（以及各机器可用的智能体）
    #[command(alias = "list")]
    Ls(SessionLsArgs),
    /// 在机器上启动智能体（claude、codex、opencode、gemini、agy、cursor、grok、pi）或 Shell
    Start(SessionStartArgs),
    /// 打印会话屏幕和最近回滚内容
    Read(SessionReadArgs),
    /// 向会话输入文本（并按回车）
    Send(SessionSendArgs),
    /// 让会话智能体执行 commit、commit_push、pull_request、review、fix_comments、conflicts 或 recap
    Do(SessionDoArgs),
    /// 查看会话智能体正在等待的选项或其最近输出
    Question(SessionIdArgs),
    /// 选择等待中会话的一个选项（使用 question 显示的键）
    Answer(SessionAnswerArgs),
    /// 在当前终端接入会话（关闭窗口或结束 SSH 以断开）
    Attach(SessionIdArgs),
    /// 重新运行会话的智能体
    Restart(SessionIdArgs),
    /// 设置会话标题（"" 恢复初始标题）
    Rename(SessionRenameArgs),
    /// 将会话（或任务箱）的工作交给另一个智能体，在本机或其他机器继续：`kstudio session handoff this-mac/claude-3f9a codex --on beelink`
    Handoff(SessionHandoffArgs),
    /// 结束会话
    #[command(alias = "rm")]
    Stop(SessionIdArgs),
}

#[derive(Subcommand)]
enum BoxCommand {
    /// 列出运行或暂停的任务箱及其更改
    #[command(alias = "list")]
    Ls(BoxLsArgs),
    /// 在新任务箱中交给智能体一个任务：`kstudio box new acme/api "修复登录重定向"`
    New(BoxNewArgs),
    /// 向任务箱智能体追加要求（暂停时会重新启动）
    Send(BoxSendArgs),
    /// 恢复暂停的任务箱
    Resume(BoxIdArgs),
    /// 暂停任务箱：智能体结束、容器停止、文件保留
    Pause(BoxIdArgs),
    /// 在当前终端接入任务箱智能体（暂停时会启动）
    Attach(BoxIdArgs),
    /// 在任务箱中打开 Shell，与智能体共用容器和检出
    Shell(BoxIdArgs),
    /// 删除任务箱及未推送的工作（GitHub 分支保留）
    #[command(alias = "destroy")]
    Rm(BoxIdArgs),
}

#[derive(Args)]
struct BoxLsArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 仅此机器
    #[arg(long, value_name = "MACHINE")]
    on: Option<String>,
}

#[derive(Args)]
struct BoxNewArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// GitHub owner/name、Git URL，或 --on 机器上的检出目录（包含未提交工作）
    repo: String,
    /// 智能体要执行的任务
    #[arg(num_args = 1..)]
    prompt: Vec<String>,
    /// claude（默认）、codex、opencode、gemini 或 pi
    #[arg(long = "agent", value_name = "AGENT")]
    cli: Option<String>,
    /// 运行机器（默认选择有 Docker 且可用内存最多的机器）
    #[arg(long, value_name = "MACHINE")]
    on: Option<String>,
    #[arg(long)]
    name: Option<String>,
    /// 工作分支（默认 box/<name>）
    #[arg(long)]
    branch: Option<String>,
    /// 起始点：分支、标签、提交或 pull/<n>/head（默认默认分支）
    #[arg(long = "ref", value_name = "REF")]
    git_ref: Option<String>,
    /// 智能体无输出多少分钟后暂停（默认 15，0 表示从不）
    #[arg(long, value_name = "MINUTES")]
    idle: Option<u32>,
    #[arg(long)]
    cpus: Option<u32>,
    /// 内存限制（GB）
    #[arg(long, value_name = "GB")]
    memory: Option<u32>,
    /// 不等待启动完成
    #[arg(long)]
    no_wait: bool,
}

#[derive(Args)]
struct BoxSendArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 任务箱 ID，来自 `kstudio box ls`（box-ab12cd）
    box_id: String,
    /// 要向智能体发送的内容
    #[arg(num_args = 1..)]
    text: Vec<String>,
}

#[derive(Args)]
struct BoxIdArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 任务箱 ID，来自 `kstudio box ls`（box-ab12cd）
    box_id: String,
}

#[derive(Args)]
struct SessionLsArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 仅此机器
    #[arg(long, value_name = "MACHINE")]
    machine: Option<String>,
}

#[derive(Args)]
struct SessionStartArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 机器 ID 或名称
    machine: String,
    /// claude、codex、opencode、gemini、agy、cursor、grok、pi 或 shell
    #[arg(value_name = "AGENT")]
    kind: String,
    /// 机器上的目录（默认主目录）
    #[arg(long)]
    cwd: Option<String>,
    #[arg(long)]
    title: Option<String>,
    /// 发送给智能体的第一条消息
    #[arg(long)]
    prompt: Option<String>,
}

#[derive(Args)]
struct SessionIdArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 会话 ID（<machine-id>/<name>）或唯一名称
    session_id: String,
}

#[derive(Args)]
struct SessionAnswerArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 会话 ID（<machine-id>/<name>）或唯一名称
    session_id: String,
    /// 选项键，如 `kstudio session question` 所示（1、2…或 #0、#1…）
    choice: String,
}

#[derive(Args)]
struct SessionRenameArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 会话 ID（<machine-id>/<name>）或唯一名称
    session_id: String,
    /// The new title
    title: String,
}

#[derive(Args)]
struct SessionHandoffArgs {
    #[command(flatten)]
    agent: AgentArgs,
    /// 会话 ID（<machine-id>/<name>）、唯一名称或任务箱 ID
    session_id: String,
    /// 接手工作的智能体：claude、codex、opencode、gemini、agy、cursor、grok 或 pi
    to: String,
    /// 保留旧会话继续运行
    #[arg(long)]
    keep: bool,
    /// 将工作转移到此机器并继续
    #[arg(long)]
    on: Option<String>,
}

#[derive(Args)]
struct SessionReadArgs {
    #[command(flatten)]
    agent: AgentArgs,
    session_id: String,
    /// 屏幕上方回滚行数
    #[arg(long, default_value_t = 200)]
    lines: u32,
}

#[derive(Args)]
struct SessionSendArgs {
    #[command(flatten)]
    agent: AgentArgs,
    session_id: String,
    /// 要输入的文本
    text: String,
    /// 输入后不按回车
    #[arg(long)]
    no_enter: bool,
}

#[derive(Args)]
struct SessionDoArgs {
    #[command(flatten)]
    agent: AgentArgs,
    session_id: String,
    /// commit、commit_push、pull_request、review、fix_comments、conflicts 或 recap
    action: String,
}

#[derive(Subcommand)]
enum WorkspaceCommand {
    /// 在机器上创建工作区（可选克隆仓库）
    Create(WsCreateArgs),
    /// 列出工作区
    #[command(alias = "list")]
    Ls(AgentArgs),
    /// 查看工作区及最近命令
    Show(WsIdArgs),
    /// 在工作区运行命令，以命令退出码退出
    Exec(WsExecArgs),
    /// 打印工作区中的文件
    Cat(WsPathArgs),
    /// 将标准输入写入工作区文件
    Write(WsWriteArgs),
    /// 列出工作区文件
    Files(WsFilesArgs),
    /// 查看工作区的 Git 状态和差异
    Changes(WsIdArgs),
    /// 用 rsync 将本地文件夹复制到工作区（--push）或复制回来（--pull）
    Sync(WsSyncArgs),
    /// 在工作区打开交互式 Shell
    Shell(WsShellArgs),
    /// 删除工作区（停止后台命令并删除目录）
    #[command(alias = "destroy")]
    Rm(WsRmArgs),
    /// 允许机器使用工作区（--off 禁止）
    Allow(WsAllowArgs),
}

#[derive(Args)]
struct WsCreateArgs {
    #[command(flatten)]
    agent: AgentArgs,

    /// 机器 ID；省略则选择允许工作区且负载最低的机器
    #[arg(long, value_name = "ID")]
    machine: Option<String>,

    /// 自动选择时的平台前缀（linux、linux-x64、darwin-arm64、windows）
    #[arg(long)]
    platform: Option<String>,

    /// 简短名称（默认使用仓库名）
    #[arg(long)]
    name: Option<String>,

    /// 要克隆的 Git URL 或 owner/repo
    #[arg(long)]
    repo: Option<String>,

    /// 要检出的分支、标签或提交
    #[arg(long = "ref", value_name = "REF")]
    git_ref: Option<String>,

    /// 检出后创建的新分支
    #[arg(long)]
    branch: Option<String>,

    /// 在新的 Docker 容器中运行（--isolation docker 的简写）
    #[arg(long, conflicts_with = "isolation")]
    docker: bool,

    /// "host"（默认）或 "docker"
    #[arg(long, value_name = "ISOLATION")]
    isolation: Option<String>,

    /// Docker 工作区镜像，例如 node:22
    #[arg(long, value_name = "IMAGE")]
    image: Option<String>,

    /// 与容器共享机器 Docker socket（docker-in-docker）
    #[arg(long)]
    docker_socket: bool,

    /// 使用机器上此检出目录的 Git worktree，而不是
    /// 重新克隆；基于 --branch，便于多个智能体协作同一仓库
    #[arg(long, value_name = "FOLDER", requires = "machine", conflicts_with_all = ["repo", "docker"])]
    worktree_of: Option<String>,
}

#[derive(Args)]
struct WsIdArgs {
    #[command(flatten)]
    agent: AgentArgs,

    /// 工作区 ID（ws-…）或唯一名称
    workspace_id: String,
}

#[derive(Args)]
struct WsExecArgs {
    #[command(flatten)]
    agent: AgentArgs,

    /// 工作区 ID（ws-…）或唯一名称
    workspace_id: String,

    /// 相对于工作区的运行目录
    #[arg(long)]
    cwd: Option<String>,

    /// 环境变量（可重复指定）
    #[arg(long = "env", value_name = "KEY=VALUE")]
    env: Vec<String>,

    /// 指定秒数后终止命令（最多 3600）
    #[arg(long, default_value_t = 600)]
    timeout: u64,

    /// 在后台启动并打印 PID 和日志文件
    #[arg(long)]
    background: bool,

    /// 放在 `--` 后的命令。单个参数按 Shell 字符串执行，多个参数会转义并拼接。
    #[arg(last = true, required = true, value_name = "COMMAND")]
    command: Vec<String>,
}

#[derive(Args)]
struct WsPathArgs {
    #[command(flatten)]
    agent: AgentArgs,

    workspace_id: String,

    /// 相对于工作区的路径
    path: String,

    /// 最多读取的字节数
    #[arg(long, value_name = "BYTES")]
    max_bytes: Option<usize>,
}

#[derive(Args)]
struct WsWriteArgs {
    #[command(flatten)]
    agent: AgentArgs,

    workspace_id: String,

    /// 相对于工作区的路径
    path: String,

    /// 追加而非替换
    #[arg(long)]
    append: bool,
}

#[derive(Args)]
struct WsFilesArgs {
    #[command(flatten)]
    agent: AgentArgs,

    workspace_id: String,

    /// 相对于工作区的目录
    path: Option<String>,

    /// 列出目录的深度
    #[arg(long, default_value_t = 2)]
    depth: u32,
}

#[derive(Args)]
#[command(group(clap::ArgGroup::new("direction").required(true).args(["push", "pull"])))]
struct WsSyncArgs {
    #[command(flatten)]
    agent: AgentArgs,

    workspace_id: String,

    /// 此电脑上的目录
    local_path: String,

    /// 将本地目录复制到工作区
    #[arg(long)]
    push: bool,

    /// 将工作区复制到本地目录
    #[arg(long)]
    pull: bool,

    /// 同时删除接收方有而发送方没有的文件
    #[arg(long)]
    delete: bool,
}

#[derive(Args)]
struct WsShellArgs {
    #[command(flatten)]
    common: CommonArgs,

    /// 使用模拟机器（打印命令而不执行）
    #[arg(long)]
    demo: bool,

    workspace_id: String,
}

#[derive(Args)]
struct WsRmArgs {
    #[command(flatten)]
    agent: AgentArgs,

    workspace_id: String,

    /// 保留机器上的目录，仅移除工作区记录
    #[arg(long)]
    keep_files: bool,
}

#[derive(Args)]
struct WsAllowArgs {
    #[command(flatten)]
    agent: AgentArgs,

    /// 机器 ID
    machine_id: String,

    /// 改为禁止工作区
    #[arg(long)]
    off: bool,
}

#[derive(Args)]
struct McpArgs {
    #[command(flatten)]
    common: CommonArgs,

    /// 提供模拟机器
    #[arg(long)]
    demo: bool,

    /// 打印 Claude Code、Codex 等 MCP 客户端的配置示例后退出
    #[arg(long)]
    print_config: bool,
}

#[derive(Subcommand)]
enum SkillCommand {
    /// 将技能写入智能体技能目录（所有已发现智能体，或 --agent 指定项）
    Install(SkillArgs),
    /// 从这些目录移除技能
    Remove(SkillArgs),
}

#[derive(Args)]
struct SkillArgs {
    /// claude、codex、opencode、gemini、pi、hermes 或 agents（~/.agents/skills）；可重复指定
    /// [默认：此电脑上发现的所有智能体]
    #[arg(long = "agent", value_name = "AGENT")]
    agents: Vec<String>,
    /// 自定义技能目录（技能写入 <DIR>/kstudio）
    #[arg(long, value_name = "DIR", conflicts_with = "agents")]
    dir: Option<PathBuf>,
    /// 输出机器可读的 JSON
    #[arg(long)]
    json: bool,
}

#[derive(Args)]
struct CheckArgs {
    #[command(flatten)]
    common: CommonArgs,

    /// 使用模拟机器
    #[arg(long)]
    demo: bool,

    /// 以 JSON 打印完整快照
    #[arg(long)]
    json: bool,

    /// 跳过 GitHub，仅使用机器上报的信息
    #[arg(long)]
    no_github: bool,
}

#[derive(Args)]
struct InitArgs {
    #[command(flatten)]
    common: CommonArgs,

    /// 覆盖已有 config.toml
    #[arg(long)]
    force: bool,
}

fn localize_help(mut command: clap::Command) -> clap::Command {
    command.build();
    let has_positionals = command.get_positionals().next().is_some();
    let has_subcommands = command.get_subcommands().next().is_some();
    let has_help = command.get_arguments().any(|a| a.get_id() == "help");
    let has_version = command.get_arguments().any(|a| a.get_id() == "version");
    let mut template = "{before-help}{about-with-newline}\n用法：{usage}\n\n".to_string();
    if has_positionals {
        template.push_str("参数：\n{positionals}\n\n");
    }
    if has_subcommands {
        template.push_str("命令：\n{subcommands}\n\n");
    }
    template.push_str("选项：\n{options}{after-help}");
    let mut command = command.help_template(template);
    if has_help {
        command = command.mut_arg("help", |arg| arg.help("显示帮助"));
    }
    if has_version {
        command = command.mut_arg("version", |arg| arg.help("显示版本"));
    }
    command.mut_subcommands(|subcommand| {
        let subcommand = if subcommand.get_name() == "help" {
            subcommand.about("显示此帮助或指定子命令的帮助")
        } else {
            subcommand
        };
        localize_help(subcommand)
    })
}

fn main() -> ExitCode {
    #[cfg(target_os="macos")]
    if let Some(code)=update::install::helper_entry(&std::env::args_os().collect::<Vec<_>>()) {return ExitCode::from(code as u8);}
    #[cfg(all(target_os="macos",debug_assertions))]
    if let Err(error)=update::macos::fixture_guard(&std::env::args_os().collect::<Vec<_>>()) {eprintln!("隔离预览拒绝启动：{error}");return ExitCode::FAILURE;}
    #[cfg(target_os="macos")]
    if let Err(error)=update::install::child_entry(&std::env::args_os().collect::<Vec<_>>()) {eprintln!("更新启动已停止：{error}");return ExitCode::FAILURE;}
    if std::env::args().nth(1).as_deref()==Some("_update-contract") {
        println!("{}",update::contract());return ExitCode::SUCCESS;
    }

    #[cfg(unix)]
    probe::find_ssh_agent();
    crash::install(
        concat!("kstudio ", env!("CARGO_PKG_VERSION")),
        config::dir_from_env().join("crash.log"),
    );
    // Logs always go to stderr: stdout is reserved for --json output and MCP messages.
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_env("KSTUDIO_LOG")
                .unwrap_or_else(|_| "kstudio=info".into()),
        )
        .with_writer(std::io::stderr)
        .with_ansi(std::io::stderr().is_terminal())
        .with_target(false)
        .without_time()
        .init();

    let matches = localize_help(Cli::command()).get_matches();
    let cli = Cli::from_arg_matches(&matches).unwrap_or_else(|e| e.exit());
    let runtime = match tokio::runtime::Runtime::new().context("starting the async runtime") {
        Ok(rt) => rt,
        Err(e) => {
            eprintln!("错误：{e:#}");
            return ExitCode::FAILURE;
        }
    };
    let code = match cli.command {
        None => open(cli.open, &runtime),
        Some(Command::Open(args)) => open(args, &runtime),
        Some(Command::Workflow(a)) => {
            let method=a.action.method();
            run(&runtime,&a.agent,async move |engine| {
                let text=if let Some(path)=a.input_file {
                    let meta=std::fs::metadata(&path).map_err(|e|ApiError::invalid(e.to_string()))?;
                    if meta.len()>1024*1024{return Err(ApiError::invalid("工作流请求文件不能超过 1 MB"));}
                    std::fs::read_to_string(path).map_err(|e|ApiError::invalid(e.to_string()))?
                }else{a.input.unwrap_or_else(||"{}".into())};
                let input=serde_json::from_str(&text).map_err(|e|ApiError::invalid(format!("请求 JSON 无效：{e}")))?;
                if method=="workflow_start" {
                    let req:api::WorkflowStartRequest=serde_json::from_value(input).map_err(|e|ApiError::invalid(e.to_string()))?;
                    let out=api::workflow_start(&engine,req,"cli",api::Surface::Cli).await?;
                    return serde_json::to_value(out).map_err(|e|ApiError::operation_failed(e.to_string()));
                }
                api::workflow_call(&engine,method,input)
            },|value|format!("{}\n",serde_json::to_string_pretty(value).unwrap_or_default()))
        }
        Some(Command::Runtime(a)) => {
            let inventory = runtime.block_on(crate::runtime::collect_inventory());
            let caps = crate::runtime::Capabilities::kbox();
            let history = crate::runtime::BuildHistory::load();
            if a.json {
                let payload = serde_json::json!({
                    "backend": crate::runtime::BACKEND_LABEL,
                    "capabilities": {
                        "stats": caps.stats,
                        "logs": caps.logs,
                        "builds": caps.builds,
                        "kubernetes": caps.kubernetes,
                        "linux_vm": caps.linux_vm,
                        "devices": caps.devices,
                    },
                    "build_history": history.records().len(),
                    "inventory": inventory,
                });
                println!(
                    "{}",
                    serde_json::to_string_pretty(&payload).unwrap_or_default()
                );
            } else {
                print!("{}", crate::runtime::format_inventory(&inventory));
                for (label, resource) in [
                    ("容器", crate::runtime::ResourceKind::Containers),
                    ("镜像", crate::runtime::ResourceKind::Images),
                    ("卷", crate::runtime::ResourceKind::Volumes),
                    ("网络", crate::runtime::ResourceKind::Networks),
                    ("构建", crate::runtime::ResourceKind::Builds),
                ] {
                    let tabs = crate::runtime::tabs_for(resource);
                    println!("  {label}：{} 个详情标签", tabs.len());
                }
                if history.is_empty() {
                    println!("构建历史：暂无记录（{}）", history.path().display());
                } else {
                    println!(
                        "构建历史：{} 条（{}）",
                        history.records().len(),
                        history.path().display()
                    );
                }
            }
            0
        }
        Some(Command::Status(a)) => {
            let req = api::StatusRequest { refresh: a.refresh };
            run(
                &runtime,
                &a.agent,
                async move |e| api::status(&e, req, api::Surface::Cli).await,
                cli::status,
            )
        }
        Some(Command::Machines(a)) => run(
            &runtime,
            &a,
            async move |e| api::machines(&e).await,
            |m| cli::machines(m),
        ),
        Some(Command::Machine(a)) => {
            let req = api::MachineRequest {
                machine_id: a.machine_id,
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::machine(&e, req).await,
                cli::machine,
            )
        }
        Some(Command::AddMachine(a)) => {
            let req = api::AddMachineRequest {
                name: a.name,
                host: a.host,
                check: !a.no_check,
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::add_machine(&e, req, api::Surface::Cli).await,
                cli::added_machine,
            )
        }
        Some(Command::RemoveMachine(a)) => {
            let req = api::MachineRequest {
                machine_id: a.machine_id,
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::remove_machine(&e, req).await,
                |m| {
                    format!(
                        "已从 config.toml 移除 {}（{}）。机器上仅关闭此应用的直接连接（如果已配置）。\n",
                        m.name, m.id
                    )
                },
            )
        }
        Some(Command::Connect(a)) => {
            let req = api::ConnectMachineRequest {
                machine_id: a.machine_id,
                connected: true,
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::connect_machine(&e, req).await,
                |m| format!("已连接到 {}（{}）。\n", m.name, m.status),
            )
        }
        Some(Command::Disconnect(a)) => {
            let req = api::ConnectMachineRequest {
                machine_id: a.machine_id,
                connected: false,
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::connect_machine(&e, req).await,
                |m| {
                    format!(
                        "已断开与 {} 的连接，其会话会继续运行；执行 `kstudio connect {}` 可重新连接。\n",
                        m.name, m.id
                    )
                },
            )
        }
        Some(Command::RenameMachine(a)) => {
            let req = api::RenameMachineRequest {
                machine_id: a.machine_id,
                name: a.name,
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::rename_machine(&e, req).await,
                |m| format!("已将 {} 重命名为 {}。\n", m.id, m.name),
            )
        }
        Some(Command::Runners(a)) => {
            let req = api::RunnersRequest {
                machine_id: a.machine,
                state: a.state,
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::runners(&e, req).await,
                |r| cli::runners(r),
            )
        }
        Some(Command::Jobs(a)) => run(
            &runtime,
            &a,
            async move |e| api::jobs(&e, api::Surface::Cli).await,
            cli::jobs,
        ),
        Some(Command::Install(a)) => {
            let req = api::InstallRunnersRequest {
                machine_id: a.machine_id,
                scope: a.scope,
                names: a.name,
                count: a.count,
                labels: a.label,
                runner_group: a.group,
                as_service: !a.no_service,
                mode: Some(if a.no_service {
                    "background".into()
                } else {
                    a.mode
                }),
                image: a.image,
                docker_socket: a.docker_socket,
                wait: !a.no_wait,
                timeout_secs: Some(a.timeout),
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::install_runners(&e, req, api::Surface::Cli, stream_line).await,
                cli::action,
            )
        }
        Some(Command::Runner(a)) => {
            let action = match a.action.parse::<api::ActionName>() {
                Ok(action) => action,
                Err(e) => return ExitCode::from(report_error(&a.agent, &e)),
            };
            let req = api::RunnerActionRequest {
                runner_id: a.runner_id,
                action,
                delete_files: a.delete_files,
                wait: !a.no_wait,
                timeout_secs: Some(a.timeout),
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::runner_action(&e, req, api::Surface::Cli, stream_line).await,
                cli::action,
            )
        }
        Some(Command::CancelRun(a)) => {
            let req = api::CancelRunRequest {
                job_id: a.job_id,
                wait: !a.no_wait,
                timeout_secs: None,
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::cancel_run(&e, req, api::Surface::Cli, stream_line).await,
                cli::action,
            )
        }
        Some(Command::Watch(a)) => {
            let req = api::GitHubScopesRequest {
                add: a.scopes,
                remove: vec![],
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::github_scopes(&e, req).await,
                cli::scopes,
            )
        }
        Some(Command::Unwatch(a)) => {
            let req = api::GitHubScopesRequest {
                add: vec![],
                remove: a.scopes,
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::github_scopes(&e, req).await,
                cli::scopes,
            )
        }
        Some(Command::Settings(a)) => {
            let req = api::UpdateSettingsRequest {
                github_poll_seconds: a.poll,
                scan_repos: a.scan_repos,
                check_interval_minutes: a.check_interval,
                api_url: a.api_url,
            };
            let changing = req.github_poll_seconds.is_some()
                || req.scan_repos.is_some()
                || req.check_interval_minutes.is_some()
                || req.api_url.is_some();
            run(
                &runtime,
                &a.agent,
                async move |e| {
                    if changing {
                        api::update_settings(&e, req)
                    } else {
                        Ok(api::settings(&e))
                    }
                },
                cli::settings,
            )
        }
        Some(Command::SshHosts(a)) => run(
            &runtime,
            &a,
            async move |e| Ok(api::ssh_hosts(&e).await),
            |h| {
                let mut out = if h.hosts.is_empty() {
                    "~/.ssh/config 中没有主机。\n".to_string()
                } else {
                    format!("{}\n", h.hosts.join("\n"))
                };
                if !h.network.is_empty() {
                    out.push_str("\nOn this network:\n");
                    for n in &h.network {
                        let note = if n.ssh {
                            ""
                        } else {
                            "  (a Mac with Remote Login off: turn it on in System Settings › General › Sharing)"
                        };
                        out.push_str(&format!("{}  {}{note}\n", n.host, n.name));
                    }
                }
                if !h.tailnet.is_empty() {
                    out.push_str("\nOn your tailnet:\n");
                    for t in &h.tailnet {
                        let state = if t.online { "online" } else { "offline" };
                        let added = t
                            .machine_id
                            .as_ref()
                            .map(|id| format!("（已添加为 {id}）"))
                            .unwrap_or_default();
                        out.push_str(&format!("{}  {}  {}{added}\n", t.host, t.os, state));
                    }
                }
                out
            },
        ),
        Some(Command::Workspace(cmd)) => workspace(cmd, &runtime),
        Some(Command::Session(cmd)) => session(cmd, &runtime),
        Some(Command::Boxes(cmd)) => boxes(cmd, &runtime),
        Some(Command::Github(cmd)) => github(cmd, &runtime),
        Some(Command::Checkouts(a)) => checkouts(a, &runtime),
        Some(Command::Git(cmd)) => git(cmd, &runtime),
        Some(Command::Desktop(cmd)) => desktop(cmd, &runtime),
        Some(Command::Logs(a)) => logs(a, &runtime),
        Some(Command::Services(a)) => services(a, &runtime),
        Some(Command::Ps(a)) => {
            let (req, n) = (
                api::ProcessesRequest {
                    machine_id: a.machine,
                },
                a.lines,
            );
            run(
                &runtime,
                &a.agent,
                async move |e| api::machine_processes(&e, req).await,
                move |l| cli::processes(l, n),
            )
        }
        Some(Command::Kill(a)) => {
            let req = api::ProcessSignalRequest {
                machine_id: a.machine,
                pid: a.pid,
                signal: Some(if a.force {
                    "kill".into()
                } else {
                    "stop".into()
                }),
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::process_signal(&e, req).await,
                |v| {
                    format!(
                        "{} {}.\n",
                        if v["done"] == "killed" {
                            "已强制结束"
                        } else {
                            "已停止"
                        },
                        v["pid"]
                    )
                },
            )
        }
        Some(Command::Run(a)) => fleet_run(a, &runtime),
        Some(Command::Power(a)) => {
            let req = api::CloudMachineRequest {
                machine_id: a.machine,
                power: Some(a.state),
                wait: true,
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::machine_power(&e, req, api::Surface::Cli, stream_line).await,
                cli::action,
            )
        }
        Some(Command::Wake(a)) => {
            let req = api::WakeRequest {
                machine_id: a.machine_id,
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::wake_machine(&e, req).await,
                |v| {
                    format!(
                        "已从 {} 发送唤醒信号，KStudio 会在 20 秒和 40 秒后再次检查。\n",
                        v["sent_from"].as_str().unwrap_or("here")
                    )
                },
            )
        }
        Some(Command::Edit(a)) => {
            let (machine, path) = a
                .target
                .split_once(':')
                .map(|(m, p)| (m.to_string(), p.to_string()))
                .unwrap_or((a.target.clone(), "~".into()));
            let (editor, print) = (a.editor.clone(), a.print);
            run(
                &runtime,
                &a.agent,
                async move |e| {
                    let m = api::find_machine(&e.current(), &machine)?.clone();
                    e.editor_command(&m.id, &path, &editor, !print)
                        .await
                        .map_err(api::ApiError::invalid)
                },
                move |(name, line)| {
                    if print {
                        format!("{}\n", line.join(" "))
                    } else {
                        format!("正在使用 {name} 打开。\n")
                    }
                },
            )
        }
        Some(Command::Usage(a)) => {
            let req = api::UsageRequest {
                days: Some(a.days),
                machine_id: a.machine,
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::usage(&e, req).await,
                cli::usage,
            )
        }
        Some(Command::Ports(a)) => {
            let req = api::PortsRequest {
                machine_id: a.machine_id,
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::machine_ports(&e, req).await,
                |p| cli::ports(p),
            )
        }
        Some(Command::Forward(a)) => {
            let (machine, port, local) = (a.machine.clone(), a.port, a.local);
            run(
                &runtime,
                &a.agent,
                async move |e| {
                    let f = api::forward_port(
                        &e,
                        api::ForwardRequest {
                            machine_id: machine,
                            port,
                            local_port: local,
                        },
                    )
                    .await?;
                    eprintln!(
                        "{} 的端口 {} 已转发到本机 {}。按 Ctrl-C 停止。",
                        f.port,
                        f.machine_id,
                        f.url()
                    );
                    let _ = tokio::signal::ctrl_c().await;
                    e.stop_forward(&f.machine_id, f.port);
                    Ok(f)
                },
                |_| String::new(),
            )
        }
        Some(Command::Cloud(cmd)) => cloud(cmd, &runtime),
        Some(Command::Ipad(cmd)) => match cmd {
            IpadCommand::Pair(a) => ipad_pair(a, &runtime),
            IpadCommand::Ls(a) => run(
                &runtime,
                &a,
                async move |e| Ok::<_, api::ApiError>(api::ipads(&e)),
                cli::ipads,
            ),
            IpadCommand::Rm(a) => {
                let name = a.ipad.clone();
                run(
                    &runtime,
                    &a.agent,
                    async move |e| api::remove_ipad(&e, &name).await,
                    cli::ipad_removed,
                )
            }
        },
        Some(Command::Schedule(cmd)) => match cmd {
            ScheduleCommand::Ls(a) => {
                let req = api::ScheduleListRequest { machine_id: a.on };
                run(
                    &runtime,
                    &a.agent,
                    async move |e| api::schedule_list(&e, req).await,
                    cli::schedules,
                )
            }
            ScheduleCommand::Add(a) => {
                let when = match parse_every(&a.every, a.at) {
                    Ok(w) => w,
                    Err(e) => {
                        eprintln!("错误：{e}");
                        return std::process::ExitCode::from(2);
                    }
                };
                let req = api::ScheduleSaveRequest {
                    machine_id: a.machine,
                    id: None,
                    name: a.name,
                    when,
                    command: a.command,
                    agent: a.cli,
                    prompt: a.prompt,
                    folder: a.folder,
                    enabled: true,
                };
                run(
                    &runtime,
                    &a.agent,
                    async move |e| api::schedule_save(&e, req).await,
                    |s| format!("✓ {} ({}): {}\n", s.name, s.id, s.when_text),
                )
            }
            ScheduleCommand::Rm(a) => {
                let req = api::ScheduleRequest {
                    machine_id: a.machine,
                    schedule_id: a.id,
                    started: None,
                };
                run(
                    &runtime,
                    &a.agent,
                    async move |e| api::schedule_delete(&e, req).await,
                    |_| "✓ Deleted\n".to_string(),
                )
            }
            ScheduleCommand::Run(a) => {
                let req = api::ScheduleRequest {
                    machine_id: a.machine,
                    schedule_id: a.id,
                    started: None,
                };
                run(
                    &runtime,
                    &a.agent,
                    async move |e| api::schedule_run(&e, req).await,
                    |_| "✓ 已启动。使用 `kstudio schedule log` 查看。\n".to_string(),
                )
            }
            ScheduleCommand::Log(a) => {
                let req = api::ScheduleRequest {
                    machine_id: a.machine,
                    schedule_id: a.id,
                    started: None,
                };
                run(
                    &runtime,
                    &a.agent,
                    async move |e| api::schedule_log(&e, req).await,
                    cli::schedule_log,
                )
            }
        },
        Some(Command::Vm(cmd)) => match cmd {
            VmCommand::Options(a) => run(
                &runtime,
                &a,
                async move |e| Ok::<_, api::ApiError>(api::vm_options(&e).await),
                cli::vm_options,
            ),
            VmCommand::Create(a) => {
                let install = a
                    .install
                    .map(|l| {
                        l.split(',')
                            .map(|s| s.trim().to_string())
                            .filter(|s| !s.is_empty())
                            .collect()
                    })
                    .unwrap_or_default();
                let req = api::VmCreateRequest {
                    name: a.name,
                    system: a.system,
                    host: a.on,
                    cpus: a.cpus,
                    memory_gb: a.memory,
                    disk_gb: a.disk,
                    install,
                    wait: !a.no_wait,
                    timeout_secs: Some(100 * 60),
                };
                run(
                    &runtime,
                    &a.agent,
                    async move |e| api::vm_create(&e, req, api::Surface::Cli, stream_line).await,
                    cli::action,
                )
            }
            VmCommand::Destroy(a) => {
                let req = api::CloudMachineRequest {
                    machine_id: a.machine,
                    power: None,
                    wait: true,
                };
                run(
                    &runtime,
                    &a.agent,
                    async move |e| api::vm_destroy(&e, req, api::Surface::Cli, stream_line).await,
                    cli::action,
                )
            }
        },
        Some(Command::Files(a)) => {
            let (machine, path) = a
                .target
                .split_once(':')
                .map(|(m, p)| (m.to_string(), p.to_string()))
                .unwrap_or((a.target.clone(), String::new()));
            let req = api::ListFilesRequest {
                machine_id: machine,
                path,
            };
            run(
                &runtime,
                &a.agent,
                async move |e| api::list_files(&e, req).await,
                cli::listing,
            )
        }
        Some(Command::Cp(a)) => cp(a, &runtime),
        Some(Command::Connection(a)) => {
            let machine = a.machine.clone();
            match a.direct.as_deref() {
                Some(v @ ("on" | "off")) => {
                    let req = api::DirectRequest {
                        machine_id: machine,
                        enabled: v == "on",
                    };
                    run(
                        &runtime,
                        &a.agent,
                        async move |e| api::set_direct(&e, req).await,
                        cli::connection,
                    )
                }
                Some(other) => {
                    eprintln!("错误：--direct 仅接受 on 或 off，而不是 \"{other}\"");
                    2
                }
                None => run(
                    &runtime,
                    &a.agent,
                    async move |e| api::machine_connection(&e, &machine).await,
                    cli::connection,
                ),
            }
        }
        Some(Command::Mcp(a)) => mcp(a, &runtime),
        Some(Command::Skill(cmd)) => skill(cmd),
        Some(Command::Check(args)) => {
            let _guard = runtime.enter();
            let engine = Engine::new(args.common.paths(), args.demo);
            let snapshot = runtime.block_on(engine.check_once(!args.no_github));
            if args.json {
                println!(
                    "{}",
                    serde_json::to_string_pretty(&snapshot).unwrap_or_default()
                );
            } else {
                let color =
                    std::io::stdout().is_terminal() && std::env::var_os("NO_COLOR").is_none();
                print!("{}", fleet::report::render(&snapshot, color));
            }
            0
        }
        Some(Command::Init(args)) => init(args),
        Some(Command::Paths(args)) => {
            let p = args.paths();
            println!("配置目录  {}", display_path(&p.dir));
            println!("配置文件  {}", display_path(&p.config));
            if p.inventory != p.config {
                println!("机器清单  {}", display_path(&p.inventory));
            }
            println!("状态文件  {}", display_path(&p.state));
            0
        }
        Some(Command::Quit(args)) => {
            let dir = args.paths().dir;
            if !instance::is_running(&dir) {
                println!("KStudio 未在运行。");
                0
            } else if runtime.block_on(instance::tell(&dir, &instance::Request::Quit))
                == instance::Told::NoAnswer
            {
                eprintln!("错误：KStudio 未响应。");
                1
            } else {
                println!("KStudio 正在退出。");
                0
            }
        }
        Some(Command::Updates(args)) => {
            match runtime.block_on(update::check()) {
                Ok(report) => {
                    let verified = !report.stale && report.complete;
                    if args.json {
                        let mut value = serde_json::to_value(&report).unwrap_or_default();
                        value["current"] = serde_json::json!(env!("CARGO_PKG_VERSION"));
                        println!("{}", serde_json::to_string_pretty(&value).unwrap_or_default());
                    } else {
                        println!("{}", report.message());
                        println!("检查时间：{}；来源：{}", report.checked_at, report.source.label());
                        if let Some(u) = report.update {
                            if let Some(command) = u.command { println!("更新命令：{command}"); }
                            if let Some(url) = u.download { println!("下载地址：{url}"); }
                            println!("更新内容：{}", u.page);
                        }
                    }
                    if verified { 0 } else { 1 }
                }
                Err(error) => {
                    if args.json { println!("{}",serde_json::json!({"error":{"code":"unreachable","message":error}})); }
                    else { eprintln!("检查更新失败：{error}"); }
                    1
                }
            }
        }
        Some(Command::ShellCommand(args)) => {
            let result = match args.action {
                ShellCommandAction::Status => Ok(shell_command::status()),
                ShellCommandAction::Install => shell_command::install(),
                ShellCommandAction::Remove => shell_command::remove(),
            };
            match (result, args.json) {
                (Ok(s), true) => {
                    println!("{}", serde_json::to_string_pretty(&s).unwrap_or_default());
                    0
                }
                (Ok(s), false) => {
                    let line = match s.state {
                        "installed" => format!("kstudio 已安装：{}", s.path),
                        "missing" => format!(
                            "尚未安装（将安装到 {}）。请运行 `kstudio shell-command install`。",
                            s.path
                        ),
                        "other" => format!(
                            "{} 是其他程序{}",
                            s.path,
                            s.target
                                .as_deref()
                                .map(|t| format!(" (-> {t})"))
                                .unwrap_or_default()
                        ),
                        _ => "Not available here.".to_string(),
                    };
                    println!("{line}");
                    if let Some(note) = s.note {
                        println!("{note}");
                    }
                    0
                }
                (Err(e), true) => {
                    println!(
                        "{}",
                        serde_json::json!({ "error": { "code": "operation_failed", "message": e } })
                    );
                    1
                }
                (Err(e), false) => {
                    eprintln!("错误：{e}");
                    1
                }
            }
        }
    };
    ExitCode::from(code)
}

/// Windows: started from Explorer or the Start menu, the window comes with a
/// console of its own (a terminal window). Start again without one: a
/// console that has no window, which every ssh and PowerShell KStudio starts
/// then shares instead of each opening a window. True when it did (this
/// process should end).
#[cfg(windows)]
fn without_console_window() -> bool {
    use std::os::windows::process::CommandExt;
    use windows_sys::Win32::System::Console::GetConsoleProcessList;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    if std::env::var_os("KSTUDIO_NO_CONSOLE").is_some() {
        return false;
    }
    // Someone else on this console: started from a terminal, which stays.
    let mut ids = [0u32; 2];
    if unsafe { GetConsoleProcessList(ids.as_mut_ptr(), ids.len() as u32) } != 1 {
        return false;
    }
    let Ok(exe) = std::env::current_exe() else {
        return false;
    };
    let mut cmd = std::process::Command::new(exe);
    cmd.args(std::env::args_os().skip(1))
        .env("KSTUDIO_NO_CONSOLE", "1")
        .creation_flags(CREATE_NO_WINDOW);
    cmd.spawn().is_ok()
}

fn open(args: OpenArgs, runtime: &tokio::runtime::Runtime) -> u8 {
    #[cfg(windows)]
    if without_console_window() {
        return 0;
    }
    // The engine runs on tokio; the window runs on GPUI's main-thread executor.
    let _guard = runtime.enter();
    let paths = args.common.paths();
    // One window per KStudio home: opening it again brings that one forward.
    #[cfg(feature = "gui")]
    let listener = if args.demo {
        None
    } else {
        match instance::claim(&paths.dir) {
            instance::Claim::First(listener) => Some(listener),
            instance::Claim::Unknown => None,
            instance::Claim::Taken => {
                // A test's own `--view` runs beside the app.
                if args.view.is_none() {
                    match runtime.block_on(instance::tell(&paths.dir, &instance::Request::Show)) {
                        instance::Told::Done => return 0,
                        instance::Told::Replacing => {
                            runtime.block_on(instance::claim_when_free(&paths.dir))
                        }
                        instance::Told::NoAnswer => None,
                    }
                } else {
                    None
                }
            }
        }
    };
    let engine = Engine::new(paths, args.demo);
    engine.start();
    if engine.is_demo() {
        tracing::info!("demo mode: simulated machines, nothing is read from or written to disk");
    } else {
        tracing::info!("inventory {}", display_path(&engine.paths().inventory));
    }
    #[cfg(feature = "gui")]
    {
        ui::run(engine, args.view, listener);
        0
    }
    #[cfg(not(feature = "gui"))]
    {
        let _ = (engine, args.view);
        eprintln!("此 KStudio 构建不包含窗口（未启用 `gui` 功能）。");
        eprintln!("请使用命令（`kstudio --help`）或 MCP 服务器（`kstudio mcp`）。");
        2
    }
}

/// Runs one agent-facing command: JSON or human output on stdout, errors with a
/// code (0 ok, 1 failed, 2 bad input / not found).
/// `kstudio cp <machine>:<path>... <machine>:<folder>`
fn cp(a: CpArgs, runtime: &tokio::runtime::Runtime) -> u8 {
    let place = |s: &str| {
        s.split_once(':')
            .map(|(m, p)| (m.to_string(), p.to_string()))
    };
    let (dest, sources) = a.paths.split_last().expect("clap requires two");
    let Some((to, to_dir)) = place(dest) else {
        eprintln!("错误：目标格式为 <机器>:<文件夹>，例如 mac-studio:~/Downloads");
        return 2;
    };
    let mut from: Option<String> = None;
    let mut paths = Vec::new();
    for s in sources {
        match place(s) {
            Some((m, p)) if from.as_ref().is_none_or(|f| *f == m) => {
                from = Some(m);
                paths.push(p);
            }
            Some(_) => {
                eprintln!("错误：每次只能从一台机器复制");
                return 2;
            }
            None => {
                eprintln!(
                    "错误：\"{s}\" 需要指定机器，格式为 <机器>:<路径>，例如 beelink:~/build/app.tar.gz"
                );
                return 2;
            }
        }
    }
    let req = api::CopyFilesRequest {
        from: from.unwrap_or_default(),
        paths,
        to,
        to_dir,
        wait: !a.no_wait,
        timeout_secs: None,
    };
    let json = a.agent.json;
    run(
        runtime,
        &a.agent,
        async move |e| {
            api::copy_files(&e, req, api::Surface::Cli, |line| {
                if !json {
                    eprintln!("{line}")
                }
            })
            .await
        },
        cli::copied,
    )
}

fn run<T: Serialize>(
    runtime: &tokio::runtime::Runtime,
    args: &AgentArgs,
    f: impl AsyncFnOnce(Arc<Engine>) -> ApiResult<T>,
    human: impl FnOnce(&T) -> String,
) -> u8 {
    let _guard = runtime.enter();
    let engine = Engine::new(args.common.paths(), args.demo);
    match runtime.block_on(f(engine)) {
        Ok(value) => {
            if args.json {
                println!(
                    "{}",
                    serde_json::to_string_pretty(&value).unwrap_or_default()
                );
            } else {
                print!("{}", human(&value));
            }
            0
        }
        Err(e) => report_error(args, &e),
    }
}

fn report_error(args: &AgentArgs, e: &ApiError) -> u8 {
    if args.json {
        println!(
            "{}",
            serde_json::to_string_pretty(&serde_json::json!({ "error": e })).unwrap_or_default()
        );
    } else {
        eprint!("{}", cli::error(e));
    }
    e.exit_code()
}

/// Operation output streams to stderr while a command waits.
fn stream_line(line: &str) {
    eprintln!("  {line}");
}

/// Who the CLI records as a workspace's owner and a command's author.
const CLI_OWNER: &str = "cli";
const CLI: api::Surface = api::Surface::Cli;

fn workspace(cmd: WorkspaceCommand, runtime: &tokio::runtime::Runtime) -> u8 {
    match cmd {
        WorkspaceCommand::Create(a) => {
            let req = api::WorkspaceCreateRequest {
                machine_id: a.machine,
                platform: a.platform,
                name: a.name,
                repo: a.repo,
                git_ref: a.git_ref,
                branch: a.branch,
                isolation: if a.docker {
                    Some("docker".into())
                } else {
                    a.isolation
                },
                image: a.image,
                docker_socket: a.docker_socket,
                worktree_of: a.worktree_of,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::workspace_create(&e, req, CLI_OWNER, CLI).await,
                cli::workspace_created,
            )
        }
        WorkspaceCommand::Ls(a) => run(
            runtime,
            &a,
            async move |e| Ok(api::workspaces_list(&e).await),
            cli::workspaces,
        ),
        WorkspaceCommand::Show(a) => {
            let req = api::WorkspaceRequest {
                workspace_id: a.workspace_id,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::workspace_get(&e, req, CLI),
                cli::workspace,
            )
        }
        WorkspaceCommand::Exec(a) => workspace_exec(a, runtime),
        WorkspaceCommand::Cat(a) => {
            let req = api::WorkspaceReadRequest {
                workspace_id: a.workspace_id,
                path: a.path,
                max_bytes: a.max_bytes,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::workspace_read_file(&e, req, CLI).await,
                cli::file,
            )
        }
        WorkspaceCommand::Write(a) => {
            let mut content = String::new();
            if let Err(e) = std::io::Read::read_to_string(&mut std::io::stdin(), &mut content) {
                return report_error(
                    &a.agent,
                    &ApiError::invalid(format!("无法将标准输入读取为 UTF-8 文本：{e}")),
                );
            }
            let req = api::WorkspaceWriteRequest {
                workspace_id: a.workspace_id,
                path: a.path,
                content,
                append: a.append,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::workspace_write_file(&e, req, CLI).await,
                |w| {
                    format!(
                        "已在 {} 中写入 {}（{} 字节）。\n",
                        w.workspace_id, w.path, w.size
                    )
                },
            )
        }
        WorkspaceCommand::Files(a) => {
            let req = api::WorkspaceFilesRequest {
                workspace_id: a.workspace_id,
                path: a.path,
                depth: Some(a.depth),
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::workspace_list_files(&e, req, CLI).await,
                cli::files,
            )
        }
        WorkspaceCommand::Changes(a) => {
            let req = api::WorkspaceRequest {
                workspace_id: a.workspace_id,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::workspace_changes(&e, req, CLI).await,
                |c| {
                    let mut out = c.changes.clone();
                    if !out.ends_with('\n') {
                        out.push('\n');
                    }
                    out
                },
            )
        }
        WorkspaceCommand::Sync(a) => {
            let direction = if a.push {
                fleet::workspaces::SyncDirection::Push
            } else {
                fleet::workspaces::SyncDirection::Pull
            };
            let req = api::WorkspaceSyncRequest {
                workspace_id: a.workspace_id,
                local_path: a.local_path,
                direction,
                delete: a.delete,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::workspace_sync(&e, req, CLI).await,
                |r| {
                    let mut out = r.summary.clone();
                    if !out.ends_with('\n') {
                        out.push('\n');
                    }
                    out
                },
            )
        }
        WorkspaceCommand::Shell(a) => workspace_shell(a, runtime),
        WorkspaceCommand::Rm(a) => {
            let req = api::WorkspaceDestroyRequest {
                workspace_id: a.workspace_id,
                keep_files: a.keep_files,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::workspace_destroy(&e, req, CLI).await,
                |d| {
                    if d.kept_files {
                        format!(
                            "已移除 {} 的记录，其文件夹仍保留在机器上。\n",
                            d.workspace_id
                        )
                    } else {
                        format!("已销毁 {}。\n", d.workspace_id)
                    }
                },
            )
        }
        WorkspaceCommand::Allow(a) => {
            let req = api::WorkspaceAllowRequest {
                machine_id: a.machine_id,
                allowed: !a.off,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::workspace_allow(&e, req, CLI),
                |r| {
                    format!(
                        "{} 上的工作区现已{}。\n",
                        r.machine_id,
                        if r.workspaces_allowed {
                            "启用"
                        } else {
                            "停用"
                        }
                    )
                },
            )
        }
    }
}

/// `workspace exec`: passes the command's output through and exits with its exit code
/// (124 when it timed out, like `timeout(1)`), so it composes in scripts.
/// `kstudio run`: each machine's output under its name; exits 1 when any failed.
fn fleet_run(a: FleetRunArgs, runtime: &tokio::runtime::Runtime) -> u8 {
    let _guard = runtime.enter();
    let engine = Engine::new(a.agent.common.paths(), a.agent.demo);
    let machine_ids = if a.all {
        runtime
            .block_on(api::status(&engine, api::StatusRequest::default(), CLI))
            .ok();
        engine
            .current()
            .machines
            .iter()
            .filter(|m| m.status == "online")
            .map(|m| m.id.clone())
            .collect()
    } else {
        a.on.clone()
    };
    let req = api::RunRequest {
        machine_ids,
        command: shell_join(&a.command),
        timeout_secs: Some(a.timeout),
        wait: Some(true),
    };
    match runtime.block_on(api::run_on_machines(&engine, req)) {
        Ok(out) => {
            if a.agent.json {
                println!("{}", serde_json::to_string_pretty(&out).unwrap_or_default());
            } else {
                let snap = engine.current();
                let ops = &snap.operations;
                for r in &out {
                    let how = match (r.exit_code, &r.error) {
                        (Some(0), _) => "ok".to_string(),
                        (Some(c), _) => format!("退出码 {c}"),
                        (None, Some(e)) => e.clone(),
                        (None, None) => "running".into(),
                    };
                    println!("── {} ({how})", r.machine_id);
                    let log = r
                        .operation
                        .as_ref()
                        .and_then(|o| ops.iter().find(|x| x.id == o.id))
                        .map(|o| o.log.clone())
                        .unwrap_or_default();
                    for line in log.iter().filter(|l| !l.starts_with("error: ")) {
                        println!("{line}");
                    }
                }
            }
            u8::from(out.iter().any(|r| r.exit_code != Some(0)))
        }
        Err(e) => report_error(&a.agent, &e),
    }
}

fn workspace_exec(a: WsExecArgs, runtime: &tokio::runtime::Runtime) -> u8 {
    let mut env = std::collections::BTreeMap::new();
    for pair in &a.env {
        match pair.split_once('=') {
            Some((k, v)) => {
                env.insert(k.to_string(), v.to_string());
            }
            None => {
                return report_error(
                    &a.agent,
                    &ApiError::invalid(format!("--env 需要 KEY=VALUE 格式，收到 \"{pair}\"。")),
                );
            }
        }
    }
    let req = api::WorkspaceExecRequest {
        workspace_id: a.workspace_id,
        command: shell_join(&a.command),
        cwd: a.cwd,
        env,
        timeout_secs: Some(a.timeout),
        background: a.background,
    };
    let _guard = runtime.enter();
    let engine = Engine::new(a.agent.common.paths(), a.agent.demo);
    match runtime.block_on(api::workspace_exec(&engine, req, CLI_OWNER, CLI)) {
        Ok(out) => {
            if a.agent.json {
                println!("{}", serde_json::to_string_pretty(&out).unwrap_or_default());
            } else {
                use std::io::Write;
                // Captured output loses its final newline; put it back so the shell prompt
                // (or the next line) doesn't run into the last line of output.
                let newline = |s: &str| {
                    if s.is_empty() || s.ends_with('\n') {
                        ""
                    } else {
                        "\n"
                    }
                };
                let _ = write!(std::io::stdout(), "{}{}", out.stdout, newline(&out.stdout));
                let _ = write!(std::io::stderr(), "{}{}", out.stderr, newline(&out.stderr));
                if let Some(log) = &out.log_path {
                    eprintln!(
                        "已在后台启动（PID {}），日志：{log}",
                        out.background_pid
                            .map(|p| p.to_string())
                            .unwrap_or_else(|| "?".into())
                    );
                } else if out.timed_out {
                    eprintln!("kstudio：{} 秒后超时", out.duration_ms / 1000);
                } else if out.truncated {
                    eprintln!("kstudio：输出已截断（中间部分已省略）");
                }
            }
            match (out.exit_code, out.timed_out) {
                (_, true) => 124,
                (Some(code), _) => u8::try_from(code).unwrap_or(1),
                (None, _) => 0,
            }
        }
        Err(e) => report_error(&a.agent, &e),
    }
}

/// Joins `exec -- cmd args...`: a single argument is taken as a shell string
/// ("make test && make lint"); several are quoted as needed and joined.
fn shell_join(args: &[String]) -> String {
    if let [one] = args {
        return one.clone();
    }
    args.iter()
        .map(|a| {
            let safe = !a.is_empty()
                && a.chars()
                    .all(|c| c.is_ascii_alphanumeric() || "-_./=:@%+,".contains(c));
            if safe {
                a.clone()
            } else {
                format!("'{}'", a.replace('\'', r"'\''"))
            }
        })
        .collect::<Vec<_>>()
        .join(" ")
}

/// `workspace shell`: replaces this process with an interactive shell in the workspace.
fn workspace_shell(a: WsShellArgs, runtime: &tokio::runtime::Runtime) -> u8 {
    let agent = AgentArgs {
        common: a.common.clone(),
        demo: a.demo,
        json: false,
    };
    let _guard = runtime.enter();
    let engine = Engine::new(a.common.paths(), a.demo);
    let w = match api::workspace_get(
        &engine,
        api::WorkspaceRequest {
            workspace_id: a.workspace_id,
        },
        CLI,
    ) {
        Ok(w) => w,
        Err(e) => return report_error(&agent, &e),
    };
    if a.demo {
        eprintln!("演示：将运行：{}", w.shell);
        return 0;
    }
    eprintln!("{} · {} · {}", w.id, w.machine_name, w.path);
    #[cfg(unix)]
    {
        use std::os::unix::process::CommandExt;
        let err = std::process::Command::new("/bin/sh")
            .arg("-c")
            .arg(&w.shell)
            .exec();
        eprintln!("错误：无法启动 shell：{err}");
        1
    }
    #[cfg(not(unix))]
    {
        match std::process::Command::new("cmd")
            .args(["/C", &w.shell])
            .status()
        {
            Ok(status) => status
                .code()
                .and_then(|c| u8::try_from(c).ok())
                .unwrap_or(1),
            Err(err) => {
                eprintln!("错误：无法启动 shell：{err}");
                1
            }
        }
    }
}

fn github(cmd: GithubCommand, runtime: &tokio::runtime::Runtime) -> u8 {
    match cmd {
        GithubCommand::Inbox(a) => run(
            runtime,
            &a,
            async move |e| api::github_inbox(&e).await,
            cli::github_inbox,
        ),
        GithubCommand::Repos(a) => run(
            runtime,
            &a,
            async move |e| api::github_repos(&e).await,
            |r| cli::github_repos(r),
        ),
        GithubCommand::Repo(a) => {
            let req = api::RepoRequest { repo: a.repo };
            run(
                runtime,
                &a.agent,
                async move |e| api::github_repo(&e, req).await,
                cli::github_repo,
            )
        }
        GithubCommand::Accounts(a) => run(
            runtime,
            &a,
            async move |e| api::github_accounts(&e).await,
            cli::github_accounts,
        ),
        GithubCommand::Use(a) => {
            let req = api::UseAccountRequest {
                login: a.login.unwrap_or_default(),
                machine_id: a.machine,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::github_use_account(&e, req).await,
                cli::github_accounts,
            )
        }
        GithubCommand::Favorite(a) => {
            let req = api::FavoriteRequest {
                repo: a.repo,
                favorite: !a.remove,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::github_favorite(&e, req),
                cli::github_favorites,
            )
        }
        GithubCommand::Issue(a) => {
            let req = api::ItemRequest {
                reference: a.reference,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::github_item(&e, req).await,
                cli::github_item,
            )
        }
    }
}

/// Pairs an iPad: the link as a QR code, the iPad's code to check, and the
/// user's yes (asked here unless --yes), until it's paired or the link goes.
fn ipad_pair(a: IpadPairArgs, runtime: &tokio::runtime::Runtime) -> u8 {
    let _guard = runtime.enter();
    let engine = Engine::new(a.agent.common.paths(), a.agent.demo);
    let ids = match api::ipad_machines(&engine, &a.machines) {
        Ok(ids) => ids,
        Err(e) => return report_error(&a.agent, &e),
    };
    let mut views = match runtime.block_on(engine.pair_ipad(&ids)) {
        Ok(rx) => rx,
        Err(e) => return report_error(&a.agent, &api::ApiError::operation_failed(e)),
    };
    let (json, yes) = (a.agent.json, a.yes);
    runtime.block_on(async move {
        let mut asked = false;
        loop {
            let v = views.borrow_and_update().clone();
            if json {
                println!("{}", serde_json::to_string(&v).unwrap_or_default());
            }
            match v.state.as_str() {
                "waiting" if !json => {
                    if !asked {
                        println!("请使用 KStudio iPad 版扫描，或在其上粘贴链接：\n");
                        if std::io::stdout().is_terminal() {
                            print!("{}", terminal_qr(&v.link));
                        }
                        println!("{}\n\n适用机器：{}。链接 10 分钟内有效；按 Ctrl-C 停止。", v.link, v.machines.join(", "));
                    }
                }
                "asking" if !asked => {
                    asked = true;
                    let (device, code) = (v.device.clone().unwrap_or_default(), v.code.clone().unwrap_or_default());
                    let ok = if yes {
                        true
                    } else {
                        if !json {
                            print!("\n{device} wants to pair. It shows {} {}. Allow it? [y/N] ", &code[..3.min(code.len())], &code[3.min(code.len())..]);
                        }
                        use std::io::Write;
                        let _ = std::io::stdout().flush();
                        let answer = tokio::task::spawn_blocking(|| {
                            let mut line = String::new();
                            let _ = std::io::stdin().read_line(&mut line);
                            line
                        });
                        tokio::select! {
                            a = answer => matches!(a.unwrap_or_default().trim().to_lowercase().as_str(), "y" | "yes"),
                            // It gave up before the answer.
                            _ = views.changed() => { asked = false; continue; }
                        }
                    };
                    crate::share::pair::allow(ok);
                }
                "pairing" if !json => println!("正在与 {} 配对…", v.machines.join(", ")),
                "done" | "failed" | "denied" | "ended" => {
                    if !json {
                        match v.state.as_str() {
                            "done" => println!("已将 {} 与 {} 配对。", v.device.as_deref().unwrap_or("iPad"), v.paired.join(", ")),
                            "denied" => println!("未完成配对。"),
                            _ => println!("{}", v.error.as_deref().unwrap_or("配对已结束。")),
                        }
                        for f in &v.failed {
                            println!("无法配对 {}：{}", f.name, f.error);
                        }
                    }
                    return if v.state == "done" { 0 } else { 1 };
                }
                _ => {}
            }
            tokio::select! {
                changed = views.changed() => if changed.is_err() { return 1 },
                _ = tokio::signal::ctrl_c() => {
                    crate::share::pair::stop();
                    return 130;
                }
            }
        }
    })
}

/// A QR code for a terminal: black on white whatever its colors (two rows
/// per line, with the quiet zone a scanner needs).
fn terminal_qr(text: &str) -> String {
    let Ok(code) = qrcode::QrCode::new(text.as_bytes()) else {
        return String::new();
    };
    let width = code.width();
    let colors = code.to_colors();
    let quiet = 2usize;
    let size = width + quiet * 2;
    let dark = |x: usize, y: usize| {
        x >= quiet
            && y >= quiet
            && x < quiet + width
            && y < quiet + width
            && colors[(y - quiet) * width + (x - quiet)] == qrcode::Color::Dark
    };
    let mut out = String::new();
    for y in (0..size).step_by(2) {
        out.push_str("  \x1b[38;5;16;48;5;231m");
        for x in 0..size {
            out.push(match (dark(x, y), y + 1 < size && dark(x, y + 1)) {
                (true, true) => '█',
                (true, false) => '▀',
                (false, true) => '▄',
                (false, false) => ' ',
            });
        }
        out.push_str("\x1b[0m\n");
    }
    out.push('\n');
    out
}

fn cloud(cmd: CloudCommand, runtime: &tokio::runtime::Runtime) -> u8 {
    match cmd {
        CloudCommand::Options(a) => run(
            runtime,
            &a,
            async move |e| Ok::<_, api::ApiError>(api::cloud_options(&e).await),
            cli::cloud_options,
        ),
        CloudCommand::Usage(a) => run(
            runtime,
            &a,
            async move |e| Ok::<_, api::ApiError>(api::cloud_usage(&e).await),
            cli::cloud_usage,
        ),
        CloudCommand::Create(a) => {
            let req = api::CloudCreateRequest {
                name: a.name,
                provider: a.provider,
                region: a.region,
                size: a.size,
                zone: a.zone,
                image: a.image,
                vpc: a.vpc,
                vswitch: a.vswitch,
                security_group: a.security_group,
                system_disk_category: a.system_disk_category,
                system_disk_size: a.system_disk_size,
                internet_max_bandwidth_out: a.internet_max_bandwidth_out,
                install: a.install.map(|list| {
                    list.split(',')
                        .map(|s| s.trim().to_string())
                        .filter(|s| !s.is_empty())
                        .collect()
                }),
                wait: !a.no_wait,
                timeout_secs: None,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::cloud_create(&e, req, api::Surface::Cli, stream_line).await,
                cli::action,
            )
        }
        CloudCommand::Destroy(a) => {
            let req = api::CloudMachineRequest {
                machine_id: a.machine,
                power: None,
                wait: true,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::cloud_destroy(&e, req, api::Surface::Cli, stream_line).await,
                cli::action,
            )
        }
        CloudCommand::Power(a) => {
            let req = api::CloudMachineRequest {
                machine_id: a.machine,
                power: Some(a.state),
                wait: true,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::cloud_power(&e, req, api::Surface::Cli, stream_line).await,
                cli::action,
            )
        }
        CloudCommand::Login(a) => {
            if a.aliyun {
                let (Some(id), Some(secret)) = (a.access_key_id, a.access_key_secret) else {
                    eprintln!(
                        "错误：阿里云登录需要 --access-key-id 和 --access-key-secret（也可使用对应环境变量）"
                    );
                    return 2;
                };
                return run(
                    runtime,
                    &a.agent,
                    async move |e| {
                        e.cloud_sign_in_aliyun(id, secret)
                            .await
                            .map_err(api::ApiError::invalid)
                    },
                    |account| format!("已以 {account} 登录阿里云。\n"),
                );
            }
            let method = if a.doctl {
                "doctl"
            } else if a.browser {
                "oauth"
            } else {
                "token"
            };
            let mut token = a.token.clone();
            if method == "token" && token.is_none() {
                eprintln!("错误：请传入 --token -（并通过标准输入提供令牌）、--doctl 或 --browser");
                return 2;
            }
            if token.as_deref() == Some("-") {
                let stdin = std::io::stdin();
                if stdin.is_terminal() {
                    eprint!("DigitalOcean API token: ");
                }
                token = match read_token(&mut stdin.lock()) {
                    Ok(t) => Some(t),
                    Err(e) => return report_error(&a.agent, &ApiError::invalid(e)),
                };
            }
            run(
                runtime,
                &a.agent,
                async move |e| {
                    e.cloud_sign_in(method, token, |url| crate::util::open_url(url))
                        .await
                        .map_err(api::ApiError::invalid)
                },
                |email| format!("已以 {email} 登录 DigitalOcean。\n"),
            )
        }
        CloudCommand::Logout(a) => run(
            runtime,
            &a,
            async move |e| Ok::<_, api::ApiError>(e.cloud_sign_out()),
            |_| "已退出当前云服务账户。\n".to_string(),
        ),
    }
}

/// `--token -`: the first line on stdin, so the token stays out of the shell's
/// history and the process list.
fn read_token(input: &mut impl std::io::BufRead) -> Result<String, String> {
    let mut line = String::new();
    input
        .read_line(&mut line)
        .map_err(|e| format!("无法从标准输入读取令牌：{e}"))?;
    match line.trim() {
        "" => Err(
            "标准输入中没有令牌。请通过管道传入，例如 kstudio cloud login --token - < token.txt"
                .into(),
        ),
        token => Ok(token.to_string()),
    }
}

fn desktop(cmd: DesktopCommand, runtime: &tokio::runtime::Runtime) -> u8 {
    match cmd {
        DesktopCommand::Shot(a) => {
            let machine = a.machine.clone();
            let path = a
                .output
                .clone()
                .unwrap_or_else(|| format!("{machine}-desktop.jpg").into());
            let display = a.display.clone();
            run(
                runtime,
                &a.agent,
                async move |e| api::desktop_screenshot(&e, &machine, display.as_deref()).await,
                move |shot| match std::fs::write(&path, &shot.jpeg) {
                    Ok(()) => format!(
                        "已保存 {}（图像 {}×{}，屏幕 {}×{}）。\n",
                        path.display(),
                        shot.width,
                        shot.height,
                        shot.screen_width,
                        shot.screen_height
                    ),
                    Err(e) => format!("无法保存 {}：{e}\n", path.display()),
                },
            )
        }
        DesktopCommand::Input(a) => match serde_json::from_str(&a.events) {
            Ok(events) => {
                let req = api::DesktopInputRequest {
                    machine_id: a.machine,
                    display: a.display,
                    events,
                };
                run(
                    runtime,
                    &a.agent,
                    async move |e| api::desktop_input(&e, req).await,
                    |v| format!("已发送 {} 个输入事件。\n", v["events"]),
                )
            }
            Err(e) => {
                eprintln!("错误：输入事件无效：{e}");
                2
            }
        },
        DesktopCommand::Displays(a) => {
            let req = api::MachineRequest {
                machine_id: a.machine_id,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::desktop_displays(&e, req).await,
                |displays| {
                    displays
                        .iter()
                        .map(|d| {
                            let tags =
                                [d.main.then_some("main"), d.is_virtual.then_some("virtual")]
                                    .into_iter()
                                    .flatten()
                                    .collect::<Vec<_>>()
                                    .join(", ");
                            format!(
                                "{:<16} {:<20} {:>5}×{:<5} at {},{}{}\n",
                                d.id,
                                d.name,
                                d.width,
                                d.height,
                                d.x,
                                d.y,
                                if tags.is_empty() {
                                    String::new()
                                } else {
                                    format!("  ({tags})")
                                }
                            )
                        })
                        .collect::<String>()
                },
            )
        }
        DesktopCommand::Windows(a) => {
            let req = api::MachineRequest {
                machine_id: a.machine_id,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::desktop_windows(&e, req).await,
                |windows| {
                    windows
                        .iter()
                        .map(|w| {
                            let tags = [
                                w.front.then_some("in front"),
                                w.minimized.then_some("minimized"),
                            ]
                            .into_iter()
                            .flatten()
                            .collect::<Vec<_>>()
                            .join(", ");
                            let size = format!("{}×{}", w.width, w.height);
                            format!(
                                "window:{:<12} {:<11} {:<14} {}{}\n",
                                w.id,
                                size,
                                w.app,
                                w.title,
                                if tags.is_empty() {
                                    String::new()
                                } else {
                                    format!("  ({tags})")
                                }
                            )
                        })
                        .collect::<String>()
                },
            )
        }
        DesktopCommand::Add(a) => {
            let size = match a.size.as_deref().map(parse_size) {
                Some(Some(size)) => Some(size),
                Some(None) => {
                    eprintln!("错误：--size 格式示例：1920x1080");
                    return 2;
                }
                None => None,
            };
            let req = api::AddDisplayRequest {
                machine_id: a.machine,
                width: size.map(|s| s.0),
                height: size.map(|s| s.1),
                name: a.name,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::desktop_add_display(&e, req).await,
                |d| {
                    format!(
                        "已添加显示器 {}（{}×{}），ID 为 {}。\n",
                        d.name, d.width, d.height, d.id
                    )
                },
            )
        }
        DesktopCommand::Set(a) => {
            let size = match a.size.as_deref().map(parse_size) {
                Some(Some(size)) => Some(size),
                Some(None) => {
                    eprintln!("错误：--size 格式示例：3840x2160");
                    return 2;
                }
                None => None,
            };
            let req = api::SetDisplayRequest {
                machine_id: a.machine,
                display: a.display,
                width: size.map(|s| s.0),
                height: size.map(|s| s.1),
                scale: a.scale,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::desktop_set_display(&e, req).await,
                |d| format!("{} 的分辨率现为 {}×{}。\n", d.name, d.width, d.height),
            )
        }
        DesktopCommand::Remove(a) => {
            let req = api::RemoveDisplayRequest {
                machine_id: a.machine,
                display: a.display,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::desktop_remove_display(&e, req).await,
                |v| format!("已移除显示器 {}。\n", v["removed"].as_str().unwrap_or("")),
            )
        }
        DesktopCommand::Rdp(a) => {
            remote_desktop(a, crate::fleet::remote_desktop::Protocol::Rdp, runtime)
        }
        DesktopCommand::Vnc(a) => {
            remote_desktop(a, crate::fleet::remote_desktop::Protocol::Vnc, runtime)
        }
    }
}

/// `kstudio desktop rdp|vnc`: the machine's own remote desktop in this
/// computer's app for it, its port open here until Ctrl-C.
fn remote_desktop(
    a: MachineArgs,
    protocol: crate::fleet::remote_desktop::Protocol,
    runtime: &tokio::runtime::Runtime,
) -> u8 {
    let req = api::RemoteDesktopRequest {
        machine_id: a.machine_id,
        protocol: Some(protocol),
    };
    run(
        runtime,
        &a.agent,
        async move |e| {
            let opened = api::open_remote_desktop(&e, req).await?;
            let name = e
                .machine(&opened.machine_id)
                .map(|(spec, _)| spec.name)
                .unwrap_or_else(|| opened.machine_id.clone());
            eprintln!("{}按 Ctrl-C 关闭。", opened.summary(&name));
            let _ = tokio::signal::ctrl_c().await;
            e.stop_forward(&opened.machine_id, opened.port);
            Ok(opened)
        },
        |_| String::new(),
    )
}

fn services(a: ServicesArgs, runtime: &tokio::runtime::Runtime) -> u8 {
    let machine = a.machine.clone();
    match (a.action.clone(), a.name.clone()) {
        (None, _) => run(
            runtime,
            &a.agent,
            async move |e| {
                api::machine_services(
                    &e,
                    api::ServicesRequest {
                        machine_id: machine,
                    },
                )
                .await
            },
            cli::services,
        ),
        (Some(action), Some(name)) => {
            let req = api::ServiceActionRequest {
                machine_id: machine,
                name,
                action,
                container: a.container,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::service_action(&e, req).await,
                |v| {
                    format!(
                        "{} {}.\n",
                        past(v["action"].as_str().unwrap_or("")),
                        v["name"].as_str().unwrap_or("")
                    )
                },
            )
        }
        (Some(_), None) => {
            eprintln!("错误：请指定服务或容器：kstudio services <machine> <action> <name>");
            2
        }
    }
}

/// "restart" as "Restarted", for saying what was done.
fn past(action: &str) -> &'static str {
    match action {
        "start" => "Started",
        "stop" => "Stopped",
        "restart" => "Restarted",
        "enable" => "It starts at boot now:",
        "disable" => "It doesn't start at boot now:",
        _ => "Done:",
    }
}

fn logs(a: LogsArgs, runtime: &tokio::runtime::Runtime) -> u8 {
    use crate::fleet::logs::LogSource;
    let machine = a.machine.clone();
    if a.list {
        return run(
            runtime,
            &a.agent,
            async move |e| {
                api::log_sources(
                    &e,
                    api::LogSourcesRequest {
                        machine_id: machine,
                    },
                )
                .await
            },
            cli::log_sources,
        );
    }
    let (kind, target) = match (&a.file, &a.unit, &a.container) {
        (Some(f), _, _) => ("file", f.clone()),
        (_, Some(u), _) => (
            "service",
            if u.contains('.') {
                u.clone()
            } else {
                format!("{u}.service")
            },
        ),
        (_, _, Some(c)) => ("docker", c.clone()),
        _ if a.kernel => ("kernel", String::new()),
        _ => ("system", String::new()),
    };
    if !a.follow {
        let req = api::ReadLogsRequest {
            machine_id: machine,
            kind: kind.into(),
            target,
            user: a.user,
            lines: Some(a.lines),
            filter: a.grep.clone(),
        };
        return run(
            runtime,
            &a.agent,
            async move |e| api::logs_read(&e, req).await,
            |v| {
                v["lines"]
                    .as_array()
                    .map(|l| {
                        l.iter()
                            .filter_map(|x| x.as_str())
                            .map(|x| format!("{x}\n"))
                            .collect()
                    })
                    .unwrap_or_default()
            },
        );
    }
    // Following: the machine's link, printing lines as they come.
    let source = LogSource {
        kind: kind.into(),
        target,
        user: a.user,
        ..Default::default()
    };
    let grep = a.grep.as_deref().map(str::to_lowercase);
    let _guard = runtime.enter();
    let engine = Engine::new(a.agent.common.paths(), a.agent.demo);
    let result: Result<(), String> = runtime.block_on(async {
        let m = api::find_machine(&engine.current(), &a.machine).map_err(|e| e.message.clone())?.clone();
        let (spec, probe) = engine.machine(&m.id).ok_or("No such machine.")?;
        crate::fleet::sessions::agent::ensure(&spec, probe.as_ref()).await?;
        let link = crate::fleet::link::get(&spec).await.ok_or_else(|| format!("无法连接 {} 上的智能体代理。", spec.name))?;
        let (channel, mut frames) = link.open_channel();
        let request = serde_json::json!({ "op": "logs", "channel": channel, "source": source.request(), "lines": a.lines });
        let reply = link.request(request, std::time::Duration::from_secs(20)).await?;
        if reply["ok"].as_bool() != Some(true) {
            return Err(reply["error"].as_str().unwrap_or("The machine couldn't open that log.").to_string());
        }
        use std::io::Write;
        let mut stdout = std::io::stdout().lock();
        while let Some((kind, bytes)) = frames.recv().await {
            if kind == crate::fleet::link::CLOSE {
                break;
            }
            let text = String::from_utf8_lossy(&bytes);
            for line in text.lines().filter(|l| grep.as_ref().is_none_or(|g| l.to_lowercase().contains(g))) {
                if writeln!(stdout, "{line}").is_err() {
                    return Ok(());
                }
            }
        }
        Ok(())
    });
    match result {
        Ok(()) => 0,
        Err(e) => {
            eprintln!("错误：{e}");
            1
        }
    }
}

/// "1920x1080" as (1920, 1080).
fn parse_size(text: &str) -> Option<(u32, u32)> {
    let (w, h) = text.split_once(['x', '×'])?;
    Some((w.trim().parse().ok()?, h.trim().parse().ok()?))
}

fn git(cmd: GitCommand, runtime: &tokio::runtime::Runtime) -> u8 {
    match cmd {
        GitCommand::Status(a) => {
            let machine = a.machine;
            run(
                runtime,
                &a.agent,
                async move |e| api::git_status(&e, &machine).await,
                cli::git_setup,
            )
        }
        GitCommand::Setup(a) => {
            let req = api::GitSetupRequest {
                machine_id: a.machine,
                identity: a.identity,
                name: a.name,
                email: a.email,
                credentials: a.credentials,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::git_setup(&e, req).await,
                cli::git_setup,
            )
        }
    }
}

fn checkouts(a: CheckoutsArgs, runtime: &tokio::runtime::Runtime) -> u8 {
    if let (Some(action), Some(machine), Some(path)) =
        (a.git.clone(), a.machine.clone(), a.path.clone())
    {
        let req = api::GitRequest {
            machine_id: machine,
            path,
            action,
        };
        return run(
            runtime,
            &a.agent,
            async move |e| api::checkout_git(&e, req).await,
            |r| format!("{}\n", r.output),
        );
    }
    let req = api::CheckoutsRequest {
        machine_id: a.machine,
        repo: a.repo,
    };
    run(
        runtime,
        &a.agent,
        async move |e| api::checkouts(&e, req).await,
        |r| cli::checkouts(r),
    )
}

fn session(cmd: SessionCommand, runtime: &tokio::runtime::Runtime) -> u8 {
    match cmd {
        SessionCommand::Ls(a) => {
            let req = api::SessionListRequest {
                machine_id: a.machine,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::sessions_list(&e, req).await,
                cli::sessions,
            )
        }
        SessionCommand::Start(a) => {
            let req = api::SessionStartRequest {
                machine_id: a.machine,
                agent: a.kind,
                cwd: a.cwd,
                title: a.title,
                prompt: a.prompt,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::session_start(&e, req).await,
                cli::session_started,
            )
        }
        SessionCommand::Read(a) => {
            let req = api::SessionReadRequest {
                session_id: a.session_id,
                lines: Some(a.lines),
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::session_read(&e, req).await,
                |r| format!("{}\n", r.text),
            )
        }
        SessionCommand::Question(a) => {
            let req = api::SessionRequest {
                session_id: a.session_id,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::session_question(&e, req).await,
                |q| {
                    let mut out: String = q.text.iter().map(|l| format!("{l}\n")).collect();
                    if q.options.is_empty() {
                        out.push_str("（等待消息：kstudio session send）\n");
                    }
                    for o in &q.options {
                        let mark = if q.selected.as_deref() == Some(o.key.as_str()) {
                            "›"
                        } else {
                            " "
                        };
                        out.push_str(&format!("{mark} {:<3} {}\n", o.key, o.label));
                    }
                    out
                },
            )
        }
        SessionCommand::Answer(a) => {
            let req = api::SessionAnswerRequest {
                session_id: a.session_id,
                choice: a.choice,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::session_answer(&e, req).await,
                |d| format!("已回答 {}。\n", d.session_id),
            )
        }
        SessionCommand::Do(a) => {
            let req = api::SessionActionRequest {
                session_id: a.session_id,
                action: a.action,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::session_action(&e, req).await,
                |r| format!("已向 {} 发送操作：{}\n", r.session_id, r.prompt),
            )
        }
        SessionCommand::Send(a) => {
            let req = api::SessionSendRequest {
                session_id: a.session_id,
                text: a.text,
                enter: !a.no_enter,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::session_send(&e, req).await,
                |r| format!("已发送到 {}。\n", r.session_id),
            )
        }
        SessionCommand::Restart(a) => {
            let req = api::SessionRequest {
                session_id: a.session_id,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::session_restart(&e, req).await,
                |r| format!("已重启 {}。\n", r.session_id),
            )
        }
        SessionCommand::Rename(a) => {
            let req = api::SessionRenameRequest {
                session_id: a.session_id,
                title: a.title,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::session_rename(&e, req).await,
                |s| format!("{} 现名为 \"{}\"。\n", s.id, s.title),
            )
        }
        SessionCommand::Handoff(a) => {
            let req = api::SessionHandoffRequest {
                session_id: a.session_id,
                agent: a.to,
                keep: a.keep,
                machine_id: a.on,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::session_handoff(&e, req).await,
                cli::handed_off,
            )
        }
        SessionCommand::Stop(a) => {
            let req = api::SessionRequest {
                session_id: a.session_id,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::session_stop(&e, req).await,
                |r| format!("已停止 {}。\n", r.session_id),
            )
        }
        SessionCommand::Attach(a) => session_attach(a, runtime),
    }
}

fn boxes(cmd: BoxCommand, runtime: &tokio::runtime::Runtime) -> u8 {
    match cmd {
        BoxCommand::Ls(a) => {
            let req = api::BoxListRequest { machine_id: a.on };
            run(
                runtime,
                &a.agent,
                async move |e| api::box_list(&e, req).await,
                cli::boxes,
            )
        }
        BoxCommand::New(a) => {
            let req = api::BoxCreateRequest {
                repo: a.repo,
                prompt: a.prompt.join(" "),
                agent: a.cli,
                machine_id: a.on,
                name: a.name,
                branch: a.branch,
                git_ref: a.git_ref,
                cpus: a.cpus,
                memory_gb: a.memory,
                idle_minutes: a.idle,
                wait: !a.no_wait,
                timeout_secs: Some(60 * 60),
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::box_create(&e, req, api::Surface::Cli, stream_line).await,
                cli::box_created,
            )
        }
        BoxCommand::Send(a) => {
            let req = api::BoxSendRequest {
                box_id: a.box_id,
                text: Some(a.text.join(" ")),
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::box_send(&e, req).await,
                cli::box_one,
            )
        }
        BoxCommand::Resume(a) => {
            let req = api::BoxSendRequest {
                box_id: a.box_id,
                text: None,
            };
            run(
                runtime,
                &a.agent,
                async move |e| api::box_send(&e, req).await,
                cli::box_one,
            )
        }
        BoxCommand::Pause(a) => {
            let req = api::BoxRequest { box_id: a.box_id };
            run(
                runtime,
                &a.agent,
                async move |e| api::box_pause(&e, req).await,
                cli::box_one,
            )
        }
        BoxCommand::Rm(a) => {
            let req = api::BoxRequest { box_id: a.box_id };
            run(
                runtime,
                &a.agent,
                async move |e| api::box_destroy(&e, req).await,
                |b| format!("✓ 已删除 {}（{}）\n", b.id, b.name),
            )
        }
        BoxCommand::Attach(a) => box_attach(a, runtime, false),
        BoxCommand::Shell(a) => box_attach(a, runtime, true),
    }
}

/// Replaces this process with ssh (or the local agent) attached to a box's
/// agent, or to a new shell in the box.
fn box_attach(a: BoxIdArgs, runtime: &tokio::runtime::Runtime, shell: bool) -> u8 {
    let _guard = runtime.enter();
    let engine = Engine::new(a.agent.common.paths(), a.agent.demo);
    let req = api::BoxRequest { box_id: a.box_id };
    let attach = async {
        if shell {
            api::box_shell(&engine, req).await
        } else {
            api::box_attach(&engine, req).await
        }
    };
    let cmd = match runtime.block_on(attach) {
        Ok(c) => c,
        Err(e) => return report_error(&a.agent, &e),
    };
    exec_attach(cmd)
}

/// Replaces this process with ssh (or the local agent) attached to the session.
fn session_attach(a: SessionIdArgs, runtime: &tokio::runtime::Runtime) -> u8 {
    let _guard = runtime.enter();
    let engine = Engine::new(a.agent.common.paths(), a.agent.demo);
    let req = api::SessionRequest {
        session_id: a.session_id,
    };
    let cmd = match runtime.block_on(api::session_attach(&engine, req)) {
        Ok(c) => c,
        Err(e) => return report_error(&a.agent, &e),
    };
    if a.agent.demo {
        eprintln!("演示：将运行：{} {}", cmd.program, cmd.args.join(" "));
        return 0;
    }
    exec_attach(cmd)
}

/// Runs an attach command in place of this process (Windows: until it ends).
fn exec_attach(cmd: fleet::sessions::AttachCommand) -> u8 {
    #[cfg(unix)]
    {
        use std::os::unix::process::CommandExt;
        let err = std::process::Command::new(&cmd.program)
            .args(&cmd.args)
            .exec();
        eprintln!("错误：无法启动 {}：{err}", cmd.program);
        1
    }
    #[cfg(not(unix))]
    {
        match std::process::Command::new(&cmd.program)
            .args(&cmd.args)
            .status()
        {
            Ok(status) => status
                .code()
                .and_then(|c| u8::try_from(c).ok())
                .unwrap_or(1),
            Err(err) => {
                eprintln!("错误：无法启动 {}：{err}", cmd.program);
                1
            }
        }
    }
}

fn mcp(args: McpArgs, runtime: &tokio::runtime::Runtime) -> u8 {
    if args.print_config {
        print!("{}", mcp::print_config());
        return 0;
    }
    let _guard = runtime.enter();
    // No background loops: tools refresh what they need on demand.
    let engine = Engine::new(args.common.paths(), args.demo);
    match runtime.block_on(mcp::serve_stdio(engine)) {
        Ok(()) => 0,
        Err(e) => {
            tracing::error!("mcp: {e:#}");
            1
        }
    }
}

fn skill(cmd: SkillCommand) -> u8 {
    let (args, installing) = match cmd {
        SkillCommand::Install(a) => (a, true),
        SkillCommand::Remove(a) => (a, false),
    };
    let targets = match skill::targets(&args.agents, args.dir, installing) {
        Ok(t) => t,
        Err(e) if args.json => {
            println!(
                "{}",
                serde_json::json!({ "error": { "code": "invalid", "message": e } })
            );
            return 2;
        }
        Err(e) => {
            eprintln!("错误：{e}");
            return 2;
        }
    };
    let results: Vec<skill::Outcome> = targets
        .into_iter()
        .map(|(agent, dir)| {
            if installing {
                skill::install(agent, &dir)
            } else {
                skill::remove(agent, &dir)
            }
        })
        .collect();
    if args.json {
        let out = serde_json::json!({ "skill": "kstudio", "version": env!("CARGO_PKG_VERSION"), "results": results });
        println!("{}", serde_json::to_string_pretty(&out).unwrap_or_default());
    } else if results.is_empty() {
        println!("此电脑上的智能体技能目录中未安装 KStudio 技能。");
    } else {
        for r in &results {
            println!("{:<9} {:<10} {}", r.agent, r.result, r.path);
            if let Some(note) = &r.note {
                println!("          {note}");
            }
        }
        if installing
            && results
                .iter()
                .any(|r| matches!(r.result, "installed" | "updated"))
        {
            println!("新启动的智能体会话即可使用此技能。");
        }
    }
    if results.iter().any(|r| r.result == "failed") {
        1
    } else {
        0
    }
}

fn init(args: InitArgs) -> u8 {
    let paths = args.common.paths();
    if paths.inventory.exists() && !args.force {
        eprintln!(
            "错误：{} 已存在（使用 --force 覆盖）",
            display_path(&paths.inventory)
        );
        return 2;
    }
    if let Err(e) = config::write_atomic(&paths.inventory, config::default_inventory().as_bytes()) {
        eprintln!("错误：{e:#}");
        return 1;
    }
    println!("已写入 {}", display_path(&paths.inventory));
    println!("添加机器后，运行 `kstudio` 打开控制台。");
    0
}

#[cfg(test)]
mod tests {
    use super::*;
    use clap::CommandFactory;

    #[test]
    fn cli_definition_is_valid() {
        Cli::command().debug_assert();
    }

    #[test]
    fn crash_log_goes_in_the_config_dir_asked_for() {
        let dir = std::env::temp_dir().join(format!("kstudio-crash-dir-{}", std::process::id()));
        let cli =
            Cli::try_parse_from(["kstudio", "machines", "--config-dir", dir.to_str().unwrap()])
                .unwrap();
        let Some(Command::Machines(a)) = cli.command else {
            panic!("not machines")
        };
        assert_eq!(a.common.paths().dir, dir);
        assert_eq!(crash::current_log(), Some(dir.join("crash.log")));
    }

    #[test]
    fn joins_exec_commands() {
        let v = |a: &[&str]| a.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        assert_eq!(
            shell_join(&v(&["make test && make lint"])),
            "make test && make lint"
        );
        assert_eq!(
            shell_join(&v(&["echo", "hello world", "it's"])),
            "echo 'hello world' 'it'\\''s'"
        );
        assert_eq!(
            shell_join(&v(&["cargo", "test", "--release"])),
            "cargo test --release"
        );
    }

    #[test]
    fn parses_workspace_commands() {
        let cli = Cli::try_parse_from([
            "kstudio",
            "ws",
            "exec",
            "ws-abc123",
            "--env",
            "A=1",
            "--",
            "npm",
            "test",
        ])
        .unwrap();
        match cli.command {
            Some(Command::Workspace(WorkspaceCommand::Exec(a))) => {
                assert_eq!(a.workspace_id, "ws-abc123");
                assert_eq!(a.command, vec!["npm", "test"]);
                assert_eq!(a.env, vec!["A=1"]);
            }
            _ => panic!("expected workspace exec"),
        }
        assert!(
            Cli::try_parse_from(["kstudio", "workspace", "sync", "ws-1", "."]).is_err(),
            "needs --push or --pull"
        );
        assert!(
            Cli::try_parse_from([
                "kstudio",
                "workspace",
                "sync",
                "ws-1",
                ".",
                "--push",
                "--pull"
            ])
            .is_err()
        );
        assert!(
            Cli::try_parse_from([
                "kstudio",
                "workspace",
                "create",
                "--platform",
                "linux",
                "--repo",
                "acme/api",
                "--ref",
                "main",
                "--json"
            ])
            .is_ok()
        );
    }

    /// The skill (skills/kstudio) shows only commands and flags that exist:
    /// whole commands in code blocks parse, and inline ones name real flags.
    #[test]
    fn skill_uses_real_commands() {
        let mut root = Cli::command();
        root.build();
        for (path, text) in skill::FILES {
            let mut fenced = false;
            for line in text.lines() {
                if line.trim_start().starts_with("```") {
                    fenced = !fenced;
                } else if fenced {
                    if line.starts_with("kstudio ") {
                        let words = shell_words(line);
                        if let Err(e) = Cli::try_parse_from(&words) {
                            panic!("{path}: `{line}` doesn't parse:\n{e}");
                        }
                    }
                } else {
                    for span in line
                        .split('`')
                        .skip(1)
                        .step_by(2)
                        .filter(|s| s.starts_with("kstudio "))
                    {
                        let words = shell_words(span);
                        let (mut cmd, mut rest) = (&root, &words[1..]);
                        while let Some(sub) = rest.first().and_then(|w| cmd.find_subcommand(w)) {
                            (cmd, rest) = (sub, &rest[1..]);
                        }
                        assert!(
                            !cmd.has_subcommands() || rest.is_empty(),
                            "{path}: `{span}`: no such command"
                        );
                        for word in rest.iter().take_while(|w| *w != "--") {
                            if let Some(long) = word.strip_prefix("--") {
                                assert!(
                                    cmd.get_arguments().any(|a| a.get_long() == Some(long)),
                                    "{path}: `{span}`: `{}` has no --{long}",
                                    cmd.get_name()
                                );
                            } else if let Some(short) = word
                                .strip_prefix('-')
                                .filter(|s| s.len() == 1)
                                .and_then(|s| s.chars().next())
                            {
                                assert!(
                                    cmd.get_arguments().any(|a| a.get_short() == Some(short)),
                                    "{path}: `{span}`: `{}` has no -{short}",
                                    cmd.get_name()
                                );
                            }
                        }
                    }
                }
            }
        }
    }

    /// A shell line's words, with quotes taken off and a `# comment` left out.
    fn shell_words(line: &str) -> Vec<String> {
        let (mut words, mut word, mut quote, mut in_word, mut after_space) =
            (Vec::new(), String::new(), None, false, true);
        for c in line.chars() {
            match quote {
                Some(q) if c == q => quote = None,
                Some(_) => word.push(c),
                None if c == '\'' || c == '"' => (quote, in_word) = (Some(c), true),
                None if c == '#' && after_space => break,
                None if c.is_whitespace() => {
                    if std::mem::take(&mut in_word) {
                        words.push(std::mem::take(&mut word));
                    }
                }
                None => (in_word, _) = (true, word.push(c)),
            }
            after_space = quote.is_none() && c.is_whitespace();
        }
        if in_word {
            words.push(word);
        }
        words
    }

    #[test]
    fn splits_shell_words() {
        assert_eq!(
            shell_words(r#"kstudio session send a/b "Yes, and add a test" --json   # type it"#),
            [
                "kstudio",
                "session",
                "send",
                "a/b",
                "Yes, and add a test",
                "--json"
            ]
        );
        assert_eq!(
            shell_words("kstudio session rename a/b \"\" --cwd '~/x' acme/api#142"),
            [
                "kstudio",
                "session",
                "rename",
                "a/b",
                "",
                "--cwd",
                "~/x",
                "acme/api#142"
            ]
        );
    }

    #[test]
    fn cloud_login_reads_the_token_from_stdin() {
        let token = |args: &[&str]| match Cli::try_parse_from(args).unwrap().command {
            Some(Command::Cloud(CloudCommand::Login(a))) => a.token,
            _ => panic!("expected cloud login"),
        };
        assert_eq!(
            token(&["kstudio", "cloud", "login", "--token", "-"]).as_deref(),
            Some("-")
        );
        assert_eq!(
            token(&["kstudio", "cloud", "login", "--token", "dop_v1_abc"]).as_deref(),
            Some("dop_v1_abc")
        );
        assert!(
            Cli::try_parse_from(["kstudio", "cloud", "login", "--token", "-", "--doctl"]).is_err()
        );

        let read = |input: &str| read_token(&mut std::io::Cursor::new(input.as_bytes()));
        assert_eq!(read("dop_v1_abc\n").as_deref(), Ok("dop_v1_abc"));
        assert_eq!(
            read("  dop_v1_abc\r\nmore\n").as_deref(),
            Ok("dop_v1_abc"),
            "only the first line, trimmed"
        );
        assert!(read("").is_err());
        assert!(read("\n").is_err());
    }
}
