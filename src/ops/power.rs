//! Powering machines on and off: a cloud machine through its provider, a VM
//! (or container) that runs in Docker on another of the user's machines by
//! starting or stopping that container there, and any other machine by asking
//! its own system to shut down or restart, through its agent.

use std::sync::Arc;
use std::time::{Duration, Instant};

use crate::config::MachineSpec;
use crate::fleet::Engine;
use crate::fleet::desktop::AddDisplayError;
use crate::fleet::model::ParentMachine;
use crate::probe::{ProbeResult, Shell};

use super::remote;

/// How long a stopping container gets to shut down cleanly (Windows takes a
/// while) before Docker ends it.
const STOP_GRACE_SECS: u32 = 120;
/// How long a machine gets to stop answering once it's been told to go down.
const GOING_DOWN_SECS: u64 = 180;
/// How long a restarting machine gets to go down and come back.
const RESTART_SECS: u64 = 420;
/// How often it's asked in the meantime.
const WATCH_EVERY: Duration = Duration::from_secs(5);

/// What a machine that's up can be asked to do.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OsPower {
    Shutdown,
    Restart,
}

impl OsPower {
    /// What the agent calls it.
    pub fn word(self) -> &'static str {
        match self {
            OsPower::Shutdown => "shutdown",
            OsPower::Restart => "重启",
        }
    }

    /// For a button, a menu or a dialog's title.
    pub fn label(self) -> &'static str {
        match self {
            OsPower::Shutdown => "关机",
            OsPower::Restart => "Restart",
        }
    }
}

/// What's done to a VM's container.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum VmPower {
    Start,
    Stop,
    Restart,
}

impl Engine {
    /// Powers a machine on or off, however that's done for it.
    pub fn machine_power(self: &Arc<Self>, machine_id: &str, on: bool) -> Result<u64, String> {
        let (spec, _) = self
            .machine(machine_id)
            .ok_or("此机器已不在 KStudio 中。")?;
        if spec.cloud.is_some() {
            return self.cloud_power(&spec.id, on);
        }
        match self.vm_parent(&spec.id) {
            Some(p) => self.vm_power(&spec, p, if on { VmPower::Start } else { VmPower::Stop }),
            None => Err(format!(
                "KStudio 无法从这里启动 {}；如果已配置网络唤醒，请通过其所在网络唤醒。",
                spec.name
            )),
        }
    }

    /// The machine a VM's container runs on.
    fn vm_parent(&self, machine_id: &str) -> Option<ParentMachine> {
        self.current()
            .machines
            .iter()
            .find(|m| m.id == machine_id)
            .and_then(|m| m.parent.clone())
            .filter(|p| p.container.is_some())
    }

    /// Shuts a machine down or restarts it, however that's done for it. Ordinary
    /// machines are asked through their agent, which may want the user's password
    /// (sudo): `NeedsPassword` is the app's to ask for, and then this again. The
    /// operation it starts follows the machine going down and coming back.
    pub async fn machine_os_power(
        self: &Arc<Self>,
        machine_id: &str,
        action: OsPower,
    ) -> Result<u64, AddDisplayError> {
        let (spec, _) = self
            .machine(machine_id)
            .ok_or("此机器已不在 KStudio 中。")?;
        if self.demo_world().is_some() {
            return Err(format!(
                "演示模式不能{}机器。",
                if action == OsPower::Shutdown {
                    "关机"
                } else {
                    "重启"
                }
            )
            .into());
        }
        // Its provider knows how, and the machine page says what it costs.
        if spec.cloud.is_some() && action == OsPower::Shutdown {
            return Ok(self.cloud_power(&spec.id, false)?);
        }
        if let Some(p) = self.vm_parent(&spec.id) {
            return Ok(self.vm_power(
                &spec,
                p,
                if action == OsPower::Shutdown {
                    VmPower::Stop
                } else {
                    VmPower::Restart
                },
            )?);
        }
        if spec.is_local() {
            return Err("这是运行 KStudio 的电脑，请使用其系统菜单。".into());
        }
        if self.machine_busy(&spec.id) {
            return Err("此机器上仍有一项操作正在运行，请等待其完成。".into());
        }
        // Its agent build goes by what the last check saw: there may not be one yet.
        if self
            .machine(&spec.id)
            .is_some_and(|(_, probe)| probe.is_none())
        {
            self.run_check(Some(vec![spec.id.clone()])).await;
        }
        self.ask_agent_for_power(&spec.id, action.word()).await?;
        let title = format!("{} {}", action.label(), spec.name);
        let op = self.begin_op(
            if action == OsPower::Shutdown {
                "machine-shutdown"
            } else {
                "machine-restart"
            },
            title,
            Some(spec.id.clone()),
            None,
        );
        let me = self.clone();
        self.runtime().spawn(async move {
            let result = me.follow_os_power(op, &spec, action).await;
            me.run_check(Some(vec![spec.id.clone()])).await;
            super::finish(&me, op, result);
        });
        Ok(op)
    }

    /// Waits for a machine to stop answering and, restarting, to answer again.
    async fn follow_os_power(
        self: &Arc<Self>,
        op: u64,
        spec: &MachineSpec,
        action: OsPower,
    ) -> Result<(), String> {
        self.op_log(op, format!("▸ {} 已确认，正在等待其停止响应", spec.name));
        let started = Instant::now();
        let mut down = false;
        loop {
            tokio::time::sleep(WATCH_EVERY).await;
            let up = remote::answers(spec).await;
            if !up && !down {
                down = true;
                self.run_check(Some(vec![spec.id.clone()])).await;
                if action == OsPower::Shutdown {
                    self.op_log(op, format!("✓ {} 已关机", spec.name));
                    return Ok(());
                }
                self.op_log(op, format!("▸ {} 已停止响应，正在等待其恢复", spec.name));
            }
            if up && down {
                self.op_log(op, format!("✓ {} 已恢复在线", spec.name));
                return Ok(());
            }
            let elapsed = started.elapsed().as_secs();
            if !down && elapsed > GOING_DOWN_SECS {
                return Err(format!(
                    "{} 已确认，但 {} 分钟后仍有响应。",
                    spec.name,
                    GOING_DOWN_SECS / 60
                ));
            }
            if elapsed > RESTART_SECS {
                return Err(format!(
                    "{} 已停止响应，但 {} 分钟后仍未恢复。{}",
                    spec.name,
                    RESTART_SECS / 60,
                    self.why_not_back(&spec.id)
                ));
            }
        }
    }

    /// What may keep a machine from coming back by itself.
    fn why_not_back(&self, machine_id: &str) -> &'static str {
        let platform = self
            .current()
            .machines
            .iter()
            .find(|m| m.id == machine_id)
            .map(|m| m.platform.clone())
            .unwrap_or_default();
        if cfg!(target_os = "ios") && !platform.starts_with("linux") {
            "有人登录该机器后，这台 iPad 才能重新连接。"
        } else if platform.starts_with("darwin") {
            "已启用 FileVault，机器正在其屏幕上等待输入密码。"
        } else {
            "机器可能仍在启动。"
        }
    }

    /// What the user is told before a machine goes down: what ends with it, and
    /// what it takes to get it back.
    pub fn os_power_detail(&self, machine_id: &str, action: OsPower) -> String {
        let s = self.current();
        let Some(m) = s.machines.iter().find(|m| m.id == machine_id) else {
            return String::new();
        };
        power_words(&PowerFacts {
            name: &m.name,
            action,
            platform: &m.platform,
            sessions: s
                .sessions
                .iter()
                .filter(|x| x.machine_id == m.id && x.status != "exited")
                .count(),
            jobs: s
                .runners
                .iter()
                .filter(|r| r.machine_id.as_deref() == Some(m.id.as_str()) && r.state == "working")
                .count(),
            guests: s
                .machines
                .iter()
                .filter(|g| {
                    g.parent
                        .as_ref()
                        .is_some_and(|p| p.machine_id == m.id && p.relation != "through")
                })
                .count(),
            cloud: m.cloud.is_some(),
            vm: m.parent.as_ref().is_some_and(|p| p.container.is_some()),
            on_ipad: cfg!(target_os = "ios"),
        })
    }

    /// Starts, stops or restarts the Docker container a machine runs in, on the
    /// machine it runs on. Stopping gives it time to shut down cleanly.
    fn vm_power(
        self: &Arc<Self>,
        spec: &MachineSpec,
        parent: ParentMachine,
        what: VmPower,
    ) -> Result<u64, String> {
        let container = parent.container.clone().unwrap_or_default();
        if !valid_container(&container) {
            return Err(format!("“{container}”不是 KStudio 可使用的容器名称。"));
        }
        let (host, host_probe) = self
            .machine(&parent.machine_id)
            .ok_or_else(|| format!("{} 已不在 KStudio 中。", parent.name))?;
        host.refuse_if_disconnected()?;
        if self.machine_busy(&spec.id) || self.machine_busy(&host.id) {
            return Err("此机器上仍有一项操作正在运行，请等待其完成。".into());
        }
        if self.demo_world().is_some() {
            return Err("演示模式不能启动或停止机器。".into());
        }
        let (word, kind) = match what {
            VmPower::Start => ("启动", "vm-start"),
            VmPower::Stop => ("停止", "vm-stop"),
            VmPower::Restart => ("Restart", "vm-restart"),
        };
        let op = self.begin_op(
            kind,
            format!("{word} {}", spec.name),
            Some(spec.id.clone()),
            None,
        );
        let (me, spec) = (self.clone(), spec.clone());
        self.runtime().spawn(async move {
            let result = me
                .run_vm_power(op, &spec, &host, host_probe.as_ref(), &container, what)
                .await;
            // Both, so the page shows the container and the machine as they are now.
            me.run_check(Some(vec![host.id.clone(), spec.id.clone()]))
                .await;
            super::finish(&me, op, result);
        });
        Ok(op)
    }

    async fn run_vm_power(
        self: &Arc<Self>,
        op: u64,
        spec: &MachineSpec,
        host: &MachineSpec,
        host_probe: Option<&ProbeResult>,
        container: &str,
        what: VmPower,
    ) -> Result<(), String> {
        let shell = remote::shell_for(host, host_probe);
        let command = match what {
            VmPower::Start => format!("docker start {container}"),
            VmPower::Stop => format!("docker stop -t {STOP_GRACE_SECS} {container}"),
            VmPower::Restart => format!("docker restart -t {STOP_GRACE_SECS} {container}"),
        };
        let script = match shell {
            // Docker Desktop's docker isn't on a non-login PATH on a Mac.
            Shell::Sh => format!("PATH=\"$PATH:/usr/local/bin:/opt/homebrew/bin\"\n{command}\n"),
            Shell::Powershell => format!("{command}\n"),
        };
        self.op_log(
            op,
            match what {
                VmPower::Start => format!("▸ 正在 {} 上启动其容器 {container}", host.name),
                VmPower::Stop => format!(
                    "▸ 正在关闭 {}：停止其在 {} 上的容器 {container}（最多等待两分钟）",
                    spec.name, host.name
                ),
                VmPower::Restart => format!(
                    "▸ 正在 {} 上重启其容器 {container}（停止最多等待两分钟）",
                    host.name
                ),
            },
        );
        remote::run(
            self,
            op,
            host,
            shell,
            script,
            &[],
            Duration::from_secs(STOP_GRACE_SECS as u64 + 60),
        )
        .await?;
        if what != VmPower::Stop {
            self.op_log(op, format!("▸ 正在等待 {} 响应 SSH", spec.name));
            let started = Instant::now();
            loop {
                let ok = remote::answers(spec).await;
                if ok {
                    break;
                }
                if started.elapsed() > Duration::from_secs(240) {
                    return Err(format!(
                        "其容器已启动，但 {} 在 4 分钟内未响应 SSH，机器可能仍在启动。",
                        spec.name
                    ));
                }
                tokio::time::sleep(Duration::from_secs(5)).await;
            }
            self.op_log(op, format!("✓ {} 正在运行", spec.name));
        } else {
            self.op_log(op, format!("✓ {} 已停止", spec.name));
        }
        Ok(())
    }
}

/// What `power_words` says something about.
struct PowerFacts<'a> {
    name: &'a str,
    action: OsPower,
    platform: &'a str,
    sessions: usize,
    jobs: usize,
    guests: usize,
    cloud: bool,
    vm: bool,
    on_ipad: bool,
}

fn power_words(f: &PowerFacts) -> String {
    let mut words = vec![if f.action == OsPower::Shutdown {
        format!("{} 现在将关机。", f.name)
    } else {
        format!("{} 现在将重启。", f.name)
    }];
    if f.sessions > 0 {
        words.push(format!("其上的 {} 个智能体会话将结束。", f.sessions));
    }
    if f.jobs > 0 {
        words.push(format!("{} 个正在运行的任务将停止。", f.jobs));
    }
    if f.guests > 0 {
        words.push(format!("运行于其上的 {} 台机器也会停止。", f.guests));
    }
    match f.action {
        OsPower::Shutdown if f.cloud => {
            words.push("之后可从 KStudio 再次开机；关机期间云服务提供商仍会计费。".into())
        }
        OsPower::Shutdown if f.vm => words.push("之后可从 KStudio 再次启动。".into()),
        OsPower::Shutdown => {
            words.push("再次开机需要有人在机器旁操作，或在已配置时使用 Wake on LAN。".into())
        }
        OsPower::Restart if f.vm => {}
        OsPower::Restart => {
            if f.platform.starts_with("darwin") {
                words.push("如果已启用 FileVault，机器需要在其屏幕上输入密码后才能恢复。".into());
            }
            if f.on_ipad && !f.platform.starts_with("linux") {
                words.push("有人登录该机器后，这台 iPad 才能重新连接。".into());
            }
        }
    }
    words.join("")
}

/// A Docker container name: letters, digits and _.- (nothing a shell reads).
fn valid_container(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 128
        && !name.starts_with(['-', '.'])
        && name
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || "_.-".contains(c))
}

#[cfg(test)]
mod tests {
    use super::{OsPower, PowerFacts, power_words};

    fn facts<'a>(action: OsPower, platform: &'a str) -> PowerFacts<'a> {
        PowerFacts {
            name: "Forge",
            action,
            platform,
            sessions: 0,
            jobs: 0,
            guests: 0,
            cloud: false,
            vm: false,
            on_ipad: false,
        }
    }

    #[test]
    fn the_warning_says_what_ends_and_how_it_comes_back() {
        assert_eq!(
            power_words(&PowerFacts {
                sessions: 2,
                jobs: 1,
                guests: 1,
                ..facts(OsPower::Shutdown, "linux-x64")
            }),
            "Forge 现在将关机。其上的 2 个智能体会话将结束。1 个正在运行的任务将停止。运行于其上的 1 台机器也会停止。再次开机需要有人在机器旁操作，或在已配置时使用 Wake on LAN。"
        );
        assert_eq!(
            power_words(&PowerFacts {
                sessions: 1,
                ..facts(OsPower::Restart, "linux-x64")
            }),
            "Forge 现在将重启。其上的 1 个智能体会话将结束。"
        );
        assert_eq!(
            power_words(&PowerFacts {
                on_ipad: true,
                ..facts(OsPower::Restart, "linux-arm64")
            }),
            "Forge 现在将重启。"
        );
    }

    #[test]
    fn the_warning_knows_who_cant_come_back_alone() {
        let mac = power_words(&facts(OsPower::Restart, "darwin-arm64"));
        assert!(mac.contains("FileVault"), "{mac}");
        assert!(!mac.contains("iPad"), "{mac}");
        let on_ipad = power_words(&PowerFacts {
            on_ipad: true,
            ..facts(OsPower::Restart, "windows-x64")
        });
        assert!(
            on_ipad.ends_with("有人登录该机器后，这台 iPad 才能重新连接。"),
            "{on_ipad}"
        );
        assert!(!on_ipad.contains("FileVault"), "{on_ipad}");
    }

    #[test]
    fn the_warning_knows_cloud_machines_and_vms() {
        assert!(
            power_words(&PowerFacts {
                cloud: true,
                ..facts(OsPower::Shutdown, "linux-x64")
            })
            .contains("计费")
        );
        assert!(
            power_words(&PowerFacts {
                vm: true,
                ..facts(OsPower::Shutdown, "linux-x64")
            })
            .ends_with("之后可从 KStudio 再次启动。")
        );
        assert_eq!(
            power_words(&PowerFacts {
                vm: true,
                ..facts(OsPower::Restart, "windows-x64")
            }),
            "Forge 现在将重启。"
        );
    }

    #[test]
    fn container_names_are_safe() {
        assert!(super::valid_container("zn-win11"));
        assert!(!super::valid_container("a;rm -rf /"));
        assert!(!super::valid_container("--rm"));
        assert!(!super::valid_container(""));
    }
}
