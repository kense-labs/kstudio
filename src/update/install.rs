//! A per-target, journalled macOS transaction. RENAME_SWAP never removes both copies.
use super::{download, macos};
use serde::{Deserialize, Serialize};
use std::fs::{File, OpenOptions};
use std::io::{Read, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct Process {
    pub pid: u32,
    pub executable: PathBuf,
    pub seconds: u64,
    pub micros: u64,
}
impl Process {
    pub fn read(pid: u32) -> Option<Self> {
        let mut info = std::mem::MaybeUninit::<libc::proc_bsdinfo>::uninit();
        let size = std::mem::size_of::<libc::proc_bsdinfo>();
        let n = unsafe {
            libc::proc_pidinfo(
                pid as i32,
                libc::PROC_PIDTBSDINFO,
                0,
                info.as_mut_ptr().cast(),
                size as i32,
            )
        };
        if n != size as i32 {
            return None;
        }
        let info = unsafe { info.assume_init() };
        if info.pbi_uid != unsafe { libc::geteuid() } {
            return None;
        }
        let mut bytes = vec![0u8; 4096];
        let n = unsafe {
            libc::proc_pidpath(pid as i32, bytes.as_mut_ptr().cast(), bytes.len() as u32)
        };
        if n <= 0 {
            return None;
        }
        let end = bytes.iter().position(|b| *b == 0).unwrap_or(n as usize);
        let path = std::ffi::OsStr::from_bytes(&bytes[..end]);
        Some(Self {
            pid,
            executable: PathBuf::from(path),
            seconds: info.pbi_start_tvsec,
            micros: info.pbi_start_tvusec,
        })
    }
    pub fn alive(&self) -> bool {
        Self::read(self.pid).as_ref() == Some(self)
    }
    fn others_at(executable: &Path, except: &[u32]) -> Result<Vec<Self>, String> {
        let count = unsafe { libc::proc_listallpids(std::ptr::null_mut(), 0) };
        if count <= 0 || count > 1_000_000 {
            return Err("无法完整核对安装位置的现有进程".into());
        }
        let mut pids = vec![0i32; count as usize + 1024];
        let count = unsafe {
            libc::proc_listallpids(
                pids.as_mut_ptr().cast(),
                (pids.len() * std::mem::size_of::<i32>()) as i32,
            )
        };
        if count <= 0 || count as usize >= pids.len() {
            return Err("进程清单不完整，暂不替换应用".into());
        }
        Ok(pids[..count as usize]
            .iter()
            .filter_map(|pid| Self::read(*pid as u32))
            .filter(|p| p.executable == executable && !except.contains(&p.pid))
            .collect())
    }
}
#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Phase {
    Staging,
    Prepared,
    WaitingForExit,
    SwapIntent,
    Launching,
    AwaitingHealth,
    Healthy,
    RollbackIntent,
    RestoringUi,
    RolledBack,
    Failed,
}
impl Phase {
    pub fn terminal(self) -> bool {
        matches!(self, Self::Healthy | Self::RolledBack | Self::Failed)
    }
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Plan {
    pub protocol: u32,
    pub nonce: String,
    pub target: macos::Target,
    pub next_version: String,
    pub package_digest: String,
    pub asset: super::Asset,
    pub candidate_digest: String,
    pub original_digest: String,
    pub candidate_inode: u64,
    pub profile: PathBuf,
    pub inventory: PathBuf,
    pub working_directory: PathBuf,
    pub config_digest: Option<String>,
    pub inventory_digest: Option<String>,
    pub preference_digest: Option<String>,
    pub old_process: Process,
    pub demo: bool,
    pub created_at: u64,
    pub environment: std::collections::BTreeMap<String, String>,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Journal {
    pub nonce: String,
    pub phase: Phase,
    pub message: String,
    pub updated_at: u64,
    pub helper: Option<Process>,
    pub launched: Option<Process>,
    pub recovery_launched: Option<Process>,
    pub attempts: u32,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Health {
    pub nonce: String,
    pub version: String,
    pub process: Process,
    pub profile: PathBuf,
    pub preference_digest: Option<String>,
    pub ui_frames: u32,
    pub ready_at: u64,
}
#[derive(Clone, Debug)]
pub struct Transaction {
    pub root: PathBuf,
    pub plan: Plan,
}

pub fn root_for(app: &Path) -> Result<PathBuf, String> {
    let parent = app.parent().ok_or("应用没有安装目录")?;
    let digest = ring::digest::digest(&ring::digest::SHA256, app.as_os_str().as_bytes());
    let id: String = digest.as_ref().iter().map(|b| format!("{b:02x}")).collect();
    Ok(parent.join(format!(".kstudio-update-{id}")))
}
fn secure_file(path: &Path) -> Result<File, String> {
    let meta = std::fs::symlink_metadata(path).map_err(|e| e.to_string())?;
    if !meta.is_file()
        || meta.file_type().is_symlink()
        || meta.uid() != unsafe { libc::geteuid() }
        || meta.mode() & 0o077 != 0
        || meta.len() > 64 * 1024
    {
        return Err("更新记录不是受保护的当前用户文件".into());
    }
    let file = File::open(path).map_err(|e| e.to_string())?;
    let opened = file.metadata().map_err(|e| e.to_string())?;
    if meta.dev() != opened.dev() || meta.ino() != opened.ino() {
        return Err("更新记录在读取时发生变化".into());
    }
    Ok(file)
}
fn load<T: serde::de::DeserializeOwned>(path: &Path) -> Result<T, String> {
    let file = secure_file(path)?;
    let mut bytes = Vec::new();
    file.take(64 * 1024 + 1)
        .read_to_end(&mut bytes)
        .map_err(|e| e.to_string())?;
    if bytes.len() > 64 * 1024 {
        return Err("更新记录过大".into());
    }
    serde_json::from_slice(&bytes).map_err(|e| format!("更新记录损坏：{e}"))
}
pub(super) fn persist<T: Serialize>(path: &Path, value: &T) -> Result<(), String> {
    let parent = path.parent().ok_or("更新记录没有父目录")?;
    download::private_dir(parent)?;
    let bytes = serde_json::to_vec(value).map_err(|e| e.to_string())?;
    if bytes.len() > 64 * 1024 {
        return Err("更新记录超过限制".into());
    }
    let tmp = parent.join(format!(".record-{}", download::nonce()?));
    let result = (|| {
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&tmp)
            .map_err(|e| e.to_string())?;
        file.write_all(&bytes).map_err(|e| e.to_string())?;
        file.sync_all().map_err(|e| e.to_string())?;
        std::fs::rename(&tmp, path).map_err(|e| e.to_string())?;
        sync(parent)
    })();
    if result.is_err() {
        let _ = std::fs::remove_file(&tmp);
    }
    result
}
fn sync(path: &Path) -> Result<(), String> {
    File::open(path)
        .and_then(|f| f.sync_all())
        .map_err(|e| format!("同步安装目录失败：{e}"))
}
fn inode(path: &Path) -> Result<(u64, u64), String> {
    let m = std::fs::symlink_metadata(path).map_err(|e| e.to_string())?;
    if !m.is_dir() || m.file_type().is_symlink() {
        return Err("安装对象不是普通应用目录".into());
    }
    Ok((m.dev(), m.ino()))
}
fn exchange(a: &Path, b: &Path) -> Result<(), String> {
    let ca = std::ffi::CString::new(a.as_os_str().as_bytes()).map_err(|_| "安装路径包含NUL")?;
    let cb = std::ffi::CString::new(b.as_os_str().as_bytes()).map_err(|_| "安装路径包含NUL")?;
    if unsafe { libc::renamex_np(ca.as_ptr(), cb.as_ptr(), libc::RENAME_SWAP) } != 0 {
        return Err(format!(
            "同卷原子交换失败，当前副本保留：{}",
            std::io::Error::last_os_error()
        ));
    }
    sync(a.parent().ok_or("安装父目录无效")?)?;
    sync(b.parent().ok_or("暂存父目录无效")?)
}
impl Transaction {
    pub fn open(root: &Path) -> Result<Self, String> {
        let meta = std::fs::symlink_metadata(root).map_err(|e| e.to_string())?;
        if !meta.is_dir()
            || meta.file_type().is_symlink()
            || meta.uid() != unsafe { libc::geteuid() }
            || meta.mode() & 0o077 != 0
        {
            return Err("事务目录不是受保护的当前用户目录".into());
        }
        let plan: Plan = load(&root.join("plan.json"))?;
        if plan.protocol != 1
            || plan.nonce.len() != 32
            || !plan.nonce.bytes().all(|c| c.is_ascii_hexdigit())
            || !plan.target.app.is_absolute()
            || !plan.profile.is_absolute()
            || !plan.inventory.is_absolute()
            || !plan.working_directory.is_absolute()
            || root != root_for(&plan.target.app)?
            || root.canonicalize().map_err(|e| e.to_string())? != root
        {
            return Err("更新计划身份或安装范围无效".into());
        }
        if !super::newer(&plan.next_version, &plan.target.version)
            || [
                &plan.package_digest,
                &plan.candidate_digest,
                &plan.original_digest,
            ]
            .iter()
            .any(|s| s.len() != 64 || !s.bytes().all(|c| c.is_ascii_hexdigit()))
            || plan.target.executable != plan.target.app.join("Contents/MacOS/kstudio")
        {
            return Err("更新计划的版本、路径或摘要无效".into());
        }
        if super::asset_name(&plan.next_version, "macos", std::env::consts::ARCH).as_ref()
            != Some(&plan.asset.name)
            || !super::trusted_asset_url(&plan.asset.url, &plan.next_version, &plan.asset.name)
            || plan.created_at == 0
            || plan.created_at > super::now_secs() + 5
        {
            return Err("更新工件或事务时间身份无效".into());
        }
        let tx = Self {
            root: root.to_path_buf(),
            plan,
        };
        let journal = tx.journal()?;
        if journal.nonce != tx.plan.nonce {
            return Err("事务和恢复记录不属于同一次安装".into());
        }
        Ok(tx)
    }
    pub fn replacement(&self) -> PathBuf {
        self.root.join("replacement.app")
    }
    pub fn helper_app(&self) -> PathBuf {
        self.root.join("helper.app")
    }
    pub fn helper_binary(&self) -> PathBuf {
        self.helper_app().join("Contents/MacOS/kstudio")
    }
    pub fn journal(&self) -> Result<Journal, String> {
        load(&self.root.join("journal.json"))
    }
    pub fn lock(&self) -> Result<File, String> {
        let path = self.root.join("lock");
        if path.exists() {
            secure_file(&path)?;
        }
        let f = OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(false)
            .mode(0o600)
            .open(path)
            .map_err(|e| e.to_string())?;
        f.try_lock()
            .map_err(|e| format!("此安装位置已有更新事务：{e}"))?;
        Ok(f)
    }
    pub fn record(&self, phase: Phase, message: impl Into<String>) -> Result<(), String> {
        let mut j = self.journal()?;
        j.phase = phase;
        j.message = message.into();
        j.updated_at = super::now_secs();
        persist(&self.root.join("journal.json"), &j)
    }
    /// inode identity determines reality even if a process died after the swap but before its journal write.
    pub fn swapped(&self) -> Result<bool, String> {
        let original = (self.plan.target.device, self.plan.target.inode);
        let candidate = (self.plan.target.device, self.plan.candidate_inode);
        let (a, b) = (inode(&self.plan.target.app)?, inode(&self.replacement())?);
        if (a, b) == (original, candidate) {
            Ok(false)
        } else if (a, b) == (candidate, original) {
            Ok(true)
        } else {
            Err("安装对象已被移动或改写，停止自动替换并保留两份应用".into())
        }
    }
    fn swap_with(&self, hook: impl Fn(&str) -> Result<(), String>) -> Result<(), String> {
        if self.swapped()? {
            return Ok(());
        }
        hook("before_intent")?;
        self.record(Phase::SwapIntent, "正在原子交换应用；旧版仍会保留")?;
        hook("after_intent")?;
        exchange(&self.plan.target.app, &self.replacement())?;
        hook("after_swap")?;
        self.record(Phase::Launching, "应用已交换，旧版保留至界面健康确认")?;
        hook("after_record")
    }
    pub fn swap(&self) -> Result<(), String> {
        self.swap_with(|_| Ok(()))
    }
    pub fn rollback(&self, reason: &str) -> Result<(), String> {
        self.rollback_with(reason, |_| Ok(()))
    }
    fn rollback_with(
        &self,
        reason: &str,
        hook: impl Fn(&str) -> Result<(), String>,
    ) -> Result<(), String> {
        hook("before_intent")?;
        self.record(Phase::RollbackIntent, format!("正在恢复原版本：{reason}"))?;
        hook("after_intent")?;
        if self.swapped()? {
            exchange(&self.plan.target.app, &self.replacement())?;
        }
        hook("after_swap")?;
        self.record(
            Phase::RestoringUi,
            format!(
                "已恢复 {} 文件，等待原界面确认：{reason}",
                self.plan.target.version
            ),
        )?;
        hook("after_record")
    }
    pub fn exit_ready(&self) -> Result<(), String> {
        if !self.plan.old_process.alive() || self.plan.old_process.pid != std::process::id() {
            return Err("退出确认不属于当前旧应用进程".into());
        }
        persist(&self.root.join("exit-ready.json"), &self.plan.old_process)
    }
    pub fn approved_exit(&self) -> bool {
        load::<Process>(&self.root.join("exit-ready.json"))
            .ok()
            .as_ref()
            == Some(&self.plan.old_process)
    }
    pub fn health(&self) -> Result<Health, String> {
        if !matches!(
            self.journal()?.phase,
            Phase::SwapIntent | Phase::Launching | Phase::AwaitingHealth
        ) || !self.swapped()?
        {
            return Err("此事务当前不能接受新界面确认".into());
        }
        let h: Health = load(&self.root.join("health.json"))?;
        if self.journal()?.launched.as_ref() != Some(&h.process)
            || h.nonce != self.plan.nonce
            || h.version != self.plan.next_version
            || h.process.executable != self.plan.target.executable
            || !h.process.alive()
            || h.profile != self.plan.profile
            || h.preference_digest != self.plan.preference_digest
            || h.ui_frames < 2
            || h.ready_at < self.plan.created_at
            || h.ready_at > super::now_secs() + 5
        {
            return Err("新版本的界面健康确认身份不匹配".into());
        }
        Ok(h)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn fixture() -> Transaction {
        let parent = std::env::temp_dir().join(format!("up-swap-{}", download::nonce().unwrap()));
        download::private_dir(&parent).unwrap();
        let parent = parent.canonicalize().unwrap();
        let app = parent.join("氪锶 KStudio.app");
        std::fs::create_dir(&app).unwrap();
        std::fs::write(app.join("version"), "old").unwrap();
        let root = root_for(&app).unwrap();
        download::private_dir(&root).unwrap();
        let candidate = root.join("replacement.app");
        std::fs::create_dir(&candidate).unwrap();
        std::fs::write(candidate.join("version"), "new").unwrap();
        let (device, original_inode) = inode(&app).unwrap();
        let plan = Plan {
            protocol: 1,
            nonce: download::nonce().unwrap(),
            target: macos::Target {
                app: app.clone(),
                executable: app.join("Contents/MacOS/kstudio"),
                version: "0.2.2".into(),
                team: "5L9P7TS6DM".into(),
                cdhash: "a".repeat(40),
                device,
                inode: original_inode,
            },
            next_version: "0.2.3".into(),
            package_digest: "a".repeat(64),
            asset: super::super::Asset {
                name: super::super::asset_name("0.2.3", "macos", std::env::consts::ARCH).unwrap(),
                url: format!(
                    "https://github.com/kense-labs/kense/releases/download/kstudio-v0.2.3/{}",
                    super::super::asset_name("0.2.3", "macos", std::env::consts::ARCH).unwrap()
                ),
                size: 1234,
            },
            candidate_digest: "a".repeat(64),
            original_digest: "b".repeat(64),
            candidate_inode: inode(&candidate).unwrap().1,
            profile: parent.join("profile"),
            inventory: parent.join("profile/config.toml"),
            working_directory: parent.clone(),
            config_digest: None,
            inventory_digest: None,
            preference_digest: None,
            old_process: Process::read(std::process::id()).unwrap(),
            demo: true,
            created_at: super::super::now_secs(),
            environment: std::collections::BTreeMap::new(),
        };
        persist(&root.join("plan.json"), &plan).unwrap();
        persist(
            &root.join("journal.json"),
            &Journal {
                nonce: plan.nonce.clone(),
                phase: Phase::Prepared,
                message: String::new(),
                updated_at: super::super::now_secs(),
                helper: None,
                launched: None,
                recovery_launched: None,
                attempts: 0,
            },
        )
        .unwrap();
        Transaction { root, plan }
    }
    fn clean(tx: &Transaction) {
        std::fs::remove_dir_all(tx.plan.target.app.parent().unwrap()).unwrap();
    }
    #[test]
    fn every_swap_interruption_keeps_both_complete_apps_and_can_restore_old() {
        for point in [
            "before_intent",
            "after_intent",
            "after_swap",
            "after_record",
        ] {
            let tx = fixture();
            let _ = tx.swap_with(|at| {
                if at == point {
                    Err("injected interruption".into())
                } else {
                    Ok(())
                }
            });
            let reopened = Transaction::open(&tx.root).unwrap();
            let a = std::fs::read_to_string(tx.plan.target.app.join("version")).unwrap();
            let b = std::fs::read_to_string(tx.replacement().join("version")).unwrap();
            assert!((a == "old" && b == "new") || (a == "new" && b == "old"));
            reopened.rollback("injected").unwrap();
            assert_eq!(
                std::fs::read_to_string(tx.plan.target.app.join("version")).unwrap(),
                "old"
            );
            reopened.rollback("duplicate recovery").unwrap();
            assert!(!reopened.swapped().unwrap());
            clean(&tx);
        }
    }
    #[test]
    fn locks_changed_targets_and_wrong_health_are_rejected() {
        let tx = fixture();
        let lock = tx.lock().unwrap();
        assert!(tx.lock().is_err());
        drop(lock);
        assert!(tx.lock().is_ok());
        let health = Health {
            nonce: "wrong".into(),
            version: tx.plan.next_version.clone(),
            process: Process::read(std::process::id()).unwrap(),
            profile: tx.plan.profile.clone(),
            preference_digest: None,
            ui_frames: 2,
            ready_at: super::super::now_secs(),
        };
        persist(&tx.root.join("health.json"), &health).unwrap();
        assert!(tx.health().is_err());
        std::fs::rename(&tx.plan.target.app, tx.root.join("moved.app")).unwrap();
        std::fs::create_dir(&tx.plan.target.app).unwrap();
        assert!(tx.swap().is_err());
        clean(&tx);
    }
    #[test]
    fn crash_worker() {
        let Some(root) = std::env::var_os("KSTUDIO_TEST_TRANSACTION") else {
            return;
        };
        let tx = Transaction::open(Path::new(&root)).unwrap();
        let point = std::env::var("KSTUDIO_TEST_POINT").unwrap();
        let crash = |at: &str| {
            if at == point {
                unsafe { libc::_exit(77) }
            }
            Ok(())
        };
        if std::env::var_os("KSTUDIO_TEST_ROLLBACK").is_some() {
            tx.rollback_with("process interruption", crash).unwrap();
        } else {
            tx.swap_with(crash).unwrap();
        }
        panic!("crash point was not reached");
    }
    #[test]
    fn real_process_death_at_each_exchange_and_rollback_boundary_is_recoverable() {
        for rollback in [false, true] {
            for point in [
                "before_intent",
                "after_intent",
                "after_swap",
                "after_record",
            ] {
                let tx = fixture();
                if rollback {
                    tx.swap().unwrap();
                }
                let mut command = std::process::Command::new(std::env::current_exe().unwrap());
                command
                    .args([
                        "--exact",
                        "update::install::tests::crash_worker",
                        "--nocapture",
                    ])
                    .env("KSTUDIO_TEST_TRANSACTION", &tx.root)
                    .env("KSTUDIO_TEST_POINT", point)
                    .stdout(std::process::Stdio::null())
                    .stderr(std::process::Stdio::null());
                if rollback {
                    command.env("KSTUDIO_TEST_ROLLBACK", "1");
                } else {
                    command.env_remove("KSTUDIO_TEST_ROLLBACK");
                }
                assert_eq!(command.status().unwrap().code(), Some(77));
                let recovered = Transaction::open(&tx.root).unwrap();
                let mut versions = [
                    std::fs::read_to_string(tx.plan.target.app.join("version")).unwrap(),
                    std::fs::read_to_string(tx.replacement().join("version")).unwrap(),
                ];
                versions.sort();
                assert_eq!(versions, ["new", "old"]);
                recovered.rollback("restart after abrupt exit").unwrap();
                assert_eq!(
                    std::fs::read_to_string(tx.plan.target.app.join("version")).unwrap(),
                    "old"
                );
                clean(&tx);
            }
        }
    }
    #[test]
    fn corrupt_or_unprotected_records_and_wrong_health_are_rejected() {
        use std::os::unix::fs::PermissionsExt;
        let tx = fixture();
        let path = tx.root.join("plan.json");
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o644)).unwrap();
        assert!(Transaction::open(&tx.root).is_err());
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).unwrap();
        std::fs::write(&path, b"{broken").unwrap();
        assert!(Transaction::open(&tx.root).is_err());
        let mut tx = tx;
        tx.plan.target.executable = std::env::current_exe().unwrap();
        let health = Health {
            nonce: tx.plan.nonce.clone(),
            version: tx.plan.next_version.clone(),
            process: Process::read(std::process::id()).unwrap(),
            profile: tx.plan.profile.clone(),
            preference_digest: None,
            ui_frames: 2,
            ready_at: super::super::now_secs(),
        };
        assert!(tx.validate_health(&health, &tx.plan.next_version).is_ok());
        for bad in [
            Health {
                nonce: "wrong".into(),
                ..health.clone()
            },
            Health {
                version: "99.0.0".into(),
                ..health.clone()
            },
            Health {
                ui_frames: 1,
                ..health.clone()
            },
            Health {
                profile: tx.root.clone(),
                ..health.clone()
            },
            Health {
                preference_digest: Some("wrong".into()),
                ..health.clone()
            },
            Health {
                ready_at: 0,
                ..health.clone()
            },
        ] {
            assert!(tx.validate_health(&bad, &tx.plan.next_version).is_err());
        }
        clean(&tx);
    }
    #[test]
    fn process_identity_checks_start_time_as_well_as_pid() {
        let mut identity = Process::read(std::process::id()).unwrap();
        assert!(identity.alive());
        identity.micros = identity.micros.wrapping_add(1);
        assert!(!identity.alive());
    }
}

/// Ready is constructible only by the complete integrity/platform verification path.
#[derive(Debug, Clone)]
pub struct Ready {
    download: download::Downloaded,
    candidate: PathBuf,
    candidate_digest: String,
    pub target: macos::Target,
}
impl Ready {
    pub fn version(&self) -> &str {
        &self.download.version
    }
}
pub async fn verify(
    download: download::Downloaded,
    target: macos::Target,
    cancel: std::sync::Arc<download::Cancellation>,
) -> Result<Ready, String> {
    download.recheck().await?;
    macos::quarantine(&download.image()).await?;
    macos::validate_dmg(&download.image(), &target.team).await?;
    if cancel.cancelled() {
        return Err("下载已取消".into());
    }
    let mount = download.root().join("mount");
    download::private_dir(&mount)?;
    persist(
        &download.root().join("mount.json"),
        &MountRecord {
            mount: mount.clone(),
            owner: Process::read(std::process::id()).ok_or("无法确认挂载归属")?,
        },
    )?;
    download.retain_for_recovery();
    let mounted = macos::tool(
        "/usr/bin/hdiutil",
        &[
            "attach".as_ref(),
            "-readonly".as_ref(),
            "-nobrowse".as_ref(),
            "-mountpoint".as_ref(),
            mount.as_os_str(),
            download.image().as_os_str(),
        ],
    )
    .await;
    let verified: Result<PathBuf, String> = async {
        mounted?;
        let app = mount.join("KStudio.app");
        if app.canonicalize().map_err(|e| e.to_string())? != app {
            return Err("挂载中的应用路径不符合预期".into());
        }
        macos::validate_bundle(&app, &download.version, &target).await?;
        if cancel.cancelled() {
            return Err("下载已取消".into());
        }
        let candidate = download.root().join("verified.app");
        if candidate.exists() {
            return Err("暂存候选应用已存在，请重新下载".into());
        }
        let size = macos::validate_tree(&app)?;
        if download::free_space(download.root())? < size.saturating_add(64 * 1024 * 1024) {
            return Err("暂存应用所需磁盘空间不足".into());
        }
        macos::tool("/usr/bin/ditto", &[app.as_os_str(), candidate.as_os_str()]).await?;
        macos::quarantine(&candidate).await?;
        macos::validate_bundle(&candidate, &download.version, &target).await?;
        if cancel.cancelled() {
            return Err("下载已取消".into());
        }
        Ok(candidate)
    }
    .await;
    // Always attempt detach, including a partial attach failure.
    let detached = macos::tool("/usr/bin/hdiutil", &["detach".as_ref(), mount.as_os_str()]).await;
    if detached.is_err() && macos::is_mounted(&mount) {
        download.retain_for_recovery();
        return Err(format!(
            "无法安全卸载更新镜像，已保留私有目录 {} 供恢复：{}",
            download.root().display(),
            detached.unwrap_err()
        ));
    }
    let _ = std::fs::remove_file(download.root().join("mount.json"));
    download.release_retention();
    let candidate = verified?;
    let candidate_digest = tree_digest(&candidate)?;
    Ok(Ready {
        download,
        candidate,
        candidate_digest,
        target,
    })
}

fn sync_tree(app: &Path) -> Result<(), String> {
    let mut pending = vec![app.to_path_buf()];
    let mut directories = Vec::new();
    while let Some(dir) = pending.pop() {
        for item in std::fs::read_dir(&dir).map_err(|e| e.to_string())? {
            let item = item.map_err(|e| e.to_string())?;
            let meta = std::fs::symlink_metadata(item.path()).map_err(|e| e.to_string())?;
            if meta.is_dir() {
                pending.push(item.path());
            } else if meta.is_file() {
                sync(&item.path())?;
            }
        }
        directories.push(dir);
    }
    for dir in directories.into_iter().rev() {
        sync(&dir)?;
    }
    Ok(())
}
pub fn preference_digest(profile: &Path) -> Result<Option<String>, String> {
    file_digest(&profile.join("runtime-ui.json"), 512 * 1024)
}
fn file_digest(path: &Path, maximum: u64) -> Result<Option<String>, String> {
    let file = match File::open(&path) {
        Ok(file) => file,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(e.to_string()),
    };
    if file.metadata().map_err(|e| e.to_string())?.len() > maximum {
        return Err("配置或偏好文件过大，不能确认安全恢复".into());
    }
    let mut bytes = Vec::new();
    file.take(maximum + 1)
        .read_to_end(&mut bytes)
        .map_err(|e| e.to_string())?;
    if bytes.len() as u64 > maximum {
        return Err("配置或偏好读取超过限制".into());
    }
    let hash = ring::digest::digest(&ring::digest::SHA256, &bytes);
    Ok(Some(
        hash.as_ref().iter().map(|b| format!("{b:02x}")).collect(),
    ))
}
const ENVIRONMENT: &[&str] = &[
    "K_HOME",
    "KBOX_BIN",
    "K_BOX_RUN_POOL_SOCKET",
    "K_BOX_BUILD_RUN_POOL_SOCKET",
    "SSH_AUTH_SOCK",
    "PATH",
];
fn environment() -> std::collections::BTreeMap<String, String> {
    let mut env = std::collections::BTreeMap::new();
    for name in ENVIRONMENT {
        if let Ok(value) = std::env::var(name) {
            env.insert((*name).to_string(), value);
        }
    }
    #[cfg(debug_assertions)]
    for name in [
        "KSTUDIO_UPDATE_URL",
        "KSTUDIO_UPDATE_CACHE",
        "KSTUDIO_UPDATER_TEST_ROOT",
    ] {
        if let Ok(value) = std::env::var(name) {
            env.insert(name.into(), value);
        }
    }
    env
}
fn xml(s: &str) -> String {
    s.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
        .replace('\'', "&apos;")
}
impl Transaction {
    pub fn label(&self) -> String {
        format!(
            "com.kense.kstudio.updater.{}",
            self.root
                .file_name()
                .unwrap()
                .to_string_lossy()
                .trim_start_matches(".kstudio-update-")
        )
    }
    fn agent_file(&self) -> Result<PathBuf, String> {
        let base = if let Some(fixture) = macos::fixture_root(&self.plan.target.app) {
            fixture.join("LaunchAgents")
        } else {
            dirs::home_dir()
                .ok_or("无法定位当前用户LaunchAgents")?
                .join("Library/LaunchAgents")
        };
        Ok(base.join(format!("{}.plist", self.label())))
    }
    async fn remove_agent(&self) {
        if let Ok(path) = self.agent_file() {
            if std::fs::symlink_metadata(&path).is_ok_and(|m| {
                m.uid() == unsafe { libc::geteuid() } && m.is_file() && !m.file_type().is_symlink()
            }) {
                let _ = std::fs::remove_file(path);
            }
        }
        let service = format!("gui/{}/{}", unsafe { libc::geteuid() }, self.label());
        let _ = macos::tool("/bin/launchctl", &["bootout".as_ref(), service.as_ref()]).await;
    }
    async fn bootstrap(&self) -> Result<(), String> {
        let file = self.agent_file()?;
        let dir = file.parent().ok_or("LaunchAgent目录无效")?;
        if !dir.exists() {
            download::private_dir(dir)?;
        }
        let meta = std::fs::symlink_metadata(dir).map_err(|e| e.to_string())?;
        if !meta.is_dir()
            || meta.file_type().is_symlink()
            || meta.uid() != unsafe { libc::geteuid() }
            || meta.mode() & 0o022 != 0
        {
            return Err("LaunchAgent目录不受当前用户保护".into());
        }
        let mut vars = self.plan.environment.clone();
        vars.insert(
            "KSTUDIO_HOME".into(),
            self.plan.profile.to_string_lossy().into_owned(),
        );
        vars.insert("KSTUDIO_NO_RELAUNCH".into(), "1".into());
        let env = vars
            .iter()
            .map(|(k, v)| format!("<key>{}</key><string>{}</string>", xml(k), xml(v)))
            .collect::<String>();
        let plist = format!(
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?><!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\"><plist version=\"1.0\"><dict><key>Label</key><string>{}</string><key>ProgramArguments</key><array><string>{}</string><string>_update-helper</string><string>{}</string></array><key>EnvironmentVariables</key><dict>{env}</dict><key>RunAtLoad</key><true/><key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict><key>ThrottleInterval</key><integer>2</integer><key>StandardOutPath</key><string>{}</string><key>StandardErrorPath</key><string>{}</string></dict></plist>",
            xml(&self.label()),
            xml(&self.helper_binary().to_string_lossy()),
            xml(&self.root.to_string_lossy()),
            xml(&self.root.join("helper.log").to_string_lossy()),
            xml(&self.root.join("helper.log").to_string_lossy())
        );
        let mut output = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&file)
            .map_err(|e| format!("无法创建受保护的更新LaunchAgent：{e}"))?;
        output
            .write_all(plist.as_bytes())
            .and_then(|_| output.sync_all())
            .map_err(|e| e.to_string())?;
        let domain = format!("gui/{}", unsafe { libc::geteuid() });
        macos::tool(
            "/bin/launchctl",
            &["bootstrap".as_ref(), domain.as_ref(), file.as_os_str()],
        )
        .await?;
        Ok(())
    }
    pub async fn abort(&self, reason: &str) -> Result<(), String> {
        if self.swapped()? {
            return Err("应用已交换，不能从旧进程取消安装".into());
        }
        self.record(Phase::Failed, format!("安装已停止，旧版保留：{reason}"))?;
        self.remove_agent().await;
        Ok(())
    }
}

pub async fn prepare(
    ready: &Ready,
    paths: &crate::config::Paths,
    demo: bool,
) -> Result<Transaction, String> {
    let profile = &paths.dir;
    ready.download.recheck().await?;
    if !super::newer(ready.version(), &ready.target.version) {
        return Err("不能安装同版或更旧版本".into());
    }
    macos::writable_parent(&ready.target.app)?;
    if inode(&ready.target.app)? != (ready.target.device, ready.target.inode) {
        return Err("原安装位置已变化，请重新检查".into());
    }
    macos::validate_identity(&ready.target.app, &ready.target.version, &ready.target).await?;
    macos::validate_bundle(&ready.candidate, ready.version(), &ready.target).await?;
    if tree_digest(&ready.candidate)? != ready.candidate_digest {
        return Err("已验证候选应用发生变化，请重新下载".into());
    }
    let root = root_for(&ready.target.app)?;
    download::private_dir(&root)?;
    let lock_path = root.join("lock");
    if lock_path.exists() {
        secure_file(&lock_path)?;
    }
    let lock = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(false)
        .mode(0o600)
        .open(&lock_path)
        .map_err(|e| e.to_string())?;
    lock.try_lock()
        .map_err(|_| "此安装位置已有更新，不能重复提交")?;
    if root.join("plan.json").exists() {
        let prior = Transaction::open(&root)?;
        let journal = prior.journal()?;
        let abandoned = journal.phase == Phase::Staging
            && (!prior.plan.old_process.alive()
                || prior.plan.old_process.pid == std::process::id());
        if !journal.phase.terminal() && !abandoned {
            return Err(format!(
                "此位置有尚未结束的更新事务，请先恢复：{}",
                root.display()
            ));
        }
        prior.remove_agent().await;
        for name in ["replacement.app", "helper.app"] {
            let path = root.join(name);
            if path.exists() {
                if !abandoned {
                    let actual = tree_digest(&path)?;
                    if actual != prior.plan.original_digest && actual != prior.plan.candidate_digest
                    {
                        return Err("旧更新暂存包含未确认的改动，已保留".into());
                    }
                }
                std::fs::remove_dir_all(path).map_err(|e| e.to_string())?;
            }
        }
        for name in [
            "exit-ready.json",
            "health.json",
            "recovery-health.json",
            "outcome-seen.json",
        ] {
            let _ = std::fs::remove_file(root.join(name));
        }
    } else {
        let unknown = std::fs::read_dir(&root)
            .map_err(|e| e.to_string())?
            .any(|e| e.is_ok_and(|e| e.file_name() != "lock"));
        if unknown {
            return Err("事务目录包含未确认归属内容，已保留".into());
        }
    }
    let need = macos::validate_tree(&ready.candidate)?
        .saturating_add(macos::validate_tree(&ready.target.app)?)
        .saturating_add(64 * 1024 * 1024);
    if download::free_space(&root)? < need {
        return Err("原安装卷的暂存空间不足，旧版未修改".into());
    }
    let process = Process::read(std::process::id()).ok_or("无法核对当前应用进程身份")?;
    if process.executable != ready.target.executable {
        return Err("当前进程并非计划中的原应用".into());
    }
    if !Process::others_at(&ready.target.executable, &[process.pid])?.is_empty() {
        return Err("同一安装位置还有其他KStudio进程，请正常退出其他副本后再安装".into());
    }
    let profile = profile
        .canonicalize()
        .map_err(|e| format!("无法核对当前配置位置：{e}"))?;
    let inventory = if paths.inventory.exists() {
        paths.inventory.canonicalize().map_err(|e| e.to_string())?
    } else if paths.inventory.is_absolute() {
        paths.inventory.clone()
    } else {
        std::env::current_dir()
            .map_err(|e| e.to_string())?
            .join(&paths.inventory)
    };
    if !demo {
        crate::config::Inventory::load(&inventory)
            .map_err(|e| format!("当前机器清单无法读取，请先修复：{e}"))?;
    }
    if let Ok(text) = std::fs::read_to_string(profile.join("config.toml")) {
        let table: toml::Table =
            toml::from_str(&text).map_err(|e| format!("当前配置无效，请先修复：{e}"))?;
        if let Some(value) = table.get("settings") {
            let _: crate::config::Settings = value
                .clone()
                .try_into()
                .map_err(|e| format!("当前设置无效，请先修复：{e}"))?;
        }
    }
    let mut plan = Plan {
        protocol: 1,
        nonce: download::nonce()?,
        target: ready.target.clone(),
        next_version: ready.version().to_owned(),
        package_digest: ready.download.digest.clone(),
        asset: ready.download.asset.clone(),
        candidate_digest: ready.candidate_digest.clone(),
        original_digest: tree_digest(&ready.target.app)?,
        candidate_inode: 0,
        preference_digest: preference_digest(&profile)?,
        working_directory: std::env::current_dir()
            .and_then(|p| p.canonicalize())
            .map_err(|e| format!("无法保留原工作目录：{e}"))?,
        config_digest: file_digest(&profile.join("config.toml"), 4 * 1024 * 1024)?,
        inventory_digest: file_digest(&inventory, 4 * 1024 * 1024)?,
        inventory,
        profile,
        old_process: process,
        demo,
        created_at: super::now_secs(),
        environment: environment(),
    };
    persist(&root.join("plan.json"), &plan)?;
    persist(
        &root.join("journal.json"),
        &Journal {
            nonce: plan.nonce.clone(),
            phase: Phase::Staging,
            message: "用户已确认安装，正在同卷准备；旧应用未修改".into(),
            updated_at: super::now_secs(),
            helper: None,
            launched: None,
            recovery_launched: None,
            attempts: 0,
        },
    )?;
    let mut tx = Transaction {
        root,
        plan: plan.clone(),
    };
    let result = async {
        macos::tool(
            "/usr/bin/ditto",
            &[ready.candidate.as_os_str(), tx.replacement().as_os_str()],
        )
        .await?;
        macos::tool(
            "/usr/bin/ditto",
            &[ready.target.app.as_os_str(), tx.helper_app().as_os_str()],
        )
        .await?;
        macos::validate_bundle(&tx.replacement(), ready.version(), &ready.target).await?;
        macos::validate_identity(&tx.helper_app(), &ready.target.version, &ready.target).await?;
        if tree_digest(&tx.replacement())? != plan.candidate_digest
            || tree_digest(&tx.helper_app())? != plan.original_digest
        {
            return Err("同卷复制与已验证应用内容不一致".into());
        }
        sync_tree(&tx.replacement())?;
        sync_tree(&tx.helper_app())?;
        plan.candidate_inode = inode(&tx.replacement())?.1;
        tx.plan = plan.clone();
        persist(&tx.root.join("plan.json"), &plan)?;
        tx.record(Phase::Prepared, "用户已确认安装，正在启动恢复helper")
    }
    .await;
    if let Err(error) = result {
        let _ = tx.record(Phase::Failed, format!("准备失败，旧版保留：{error}"));
        return Err(error);
    }
    drop(lock);
    if let Err(error) = tx.bootstrap().await {
        let _ = tx.abort(&error).await;
        return Err(error);
    }
    let started = std::time::Instant::now();
    while started.elapsed() < std::time::Duration::from_secs(15) {
        let journal = tx.journal()?;
        if journal.phase == Phase::WaitingForExit
            && journal
                .helper
                .as_ref()
                .is_some_and(|p| p.alive() && p.executable == tx.helper_binary())
        {
            return Ok(tx);
        }
        if journal.phase.terminal() {
            return Err(journal.message);
        }
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
    }
    let _ = tx.abort("恢复helper未确认启动").await;
    Err("恢复helper未确认启动；当前应用不会退出".into())
}

#[derive(Serialize, Deserialize)]
struct MountRecord {
    mount: PathBuf,
    owner: Process,
}
/// Call only when this profile has no active updater task. A live other process retains its own downloads.
pub async fn cleanup_downloads(base: &Path) -> Result<(), String> {
    if !base.exists() {
        return Ok(());
    }
    download::private_dir(base)?;
    for entry in std::fs::read_dir(base).map_err(|e| e.to_string())? {
        let entry = entry.map_err(|e| e.to_string())?;
        let name = entry.file_name().to_string_lossy().into_owned();
        if name.len() != 32 || !name.bytes().all(|c| c.is_ascii_hexdigit()) {
            continue;
        }
        let root = entry.path();
        let meta = std::fs::symlink_metadata(&root).map_err(|e| e.to_string())?;
        if !meta.is_dir()
            || meta.file_type().is_symlink()
            || meta.uid() != unsafe { libc::geteuid() }
            || meta.mode() & 0o077 != 0
        {
            continue;
        }
        if std::fs::read_to_string(root.join("OWNED")).ok().as_deref() != Some(&name) {
            continue;
        }
        let marker = root.join("mount.json");
        if !marker.exists() {
            if let Ok(owner) = load::<Process>(&root.join("owner.json")) {
                if owner.pid == std::process::id() || !owner.alive() {
                    std::fs::remove_dir_all(root).map_err(|e| e.to_string())?;
                }
            }
            continue;
        }
        let record: MountRecord = load(&marker)?;
        if record.mount != root.join("mount") {
            return Err("挂载恢复记录超出私有目录".into());
        }
        if record.owner.pid != std::process::id() && record.owner.alive() {
            continue;
        }
        if macos::is_mounted(&record.mount) {
            macos::tool(
                "/usr/bin/hdiutil",
                &["detach".as_ref(), record.mount.as_os_str()],
            )
            .await?;
        }
        if macos::is_mounted(&record.mount) {
            return Err("旧更新镜像仍挂载，已保留工件".into());
        }
        std::fs::remove_dir_all(root).map_err(|e| e.to_string())?;
    }
    Ok(())
}
fn tree_digest(app: &Path) -> Result<String, String> {
    macos::validate_tree(app)?;
    let mut paths = Vec::new();
    let mut pending = vec![app.to_path_buf()];
    while let Some(dir) = pending.pop() {
        for entry in std::fs::read_dir(dir).map_err(|e| e.to_string())? {
            let entry = entry.map_err(|e| e.to_string())?;
            let meta = std::fs::symlink_metadata(entry.path()).map_err(|e| e.to_string())?;
            if meta.is_dir() {
                pending.push(entry.path());
            }
            paths.push(entry.path());
        }
    }
    paths.sort();
    let mut hash = ring::digest::Context::new(&ring::digest::SHA256);
    let mut buffer = vec![0u8; 128 * 1024];
    for path in paths {
        let rel = path.strip_prefix(app).map_err(|e| e.to_string())?;
        let raw = rel.as_os_str().as_bytes();
        hash.update(&(raw.len() as u64).to_le_bytes());
        hash.update(raw);
        let meta = std::fs::symlink_metadata(&path).map_err(|e| e.to_string())?;
        hash.update(&(meta.mode() & 0o7777).to_le_bytes());
        if meta.file_type().is_symlink() {
            let link = std::fs::read_link(path).map_err(|e| e.to_string())?;
            let raw = link.as_os_str().as_bytes();
            hash.update(b"link");
            hash.update(&(raw.len() as u64).to_le_bytes());
            hash.update(raw);
        } else if meta.is_file() {
            hash.update(b"file");
            hash.update(&meta.len().to_le_bytes());
            let mut f = File::open(path).map_err(|e| e.to_string())?;
            loop {
                let n = f.read(&mut buffer).map_err(|e| e.to_string())?;
                if n == 0 {
                    break;
                }
                hash.update(&buffer[..n]);
            }
        } else {
            hash.update(b"dir");
        }
    }
    Ok(hash
        .finish()
        .as_ref()
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect())
}

#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum BootRole {
    Candidate,
    Recovered,
}
#[derive(Clone)]
pub struct Boot {
    pub transaction: Transaction,
    pub role: Option<BootRole>,
    pub phase: Phase,
}
impl Transaction {
    fn agent_file_only_remove(&self) {
        if let Ok(path) = self.agent_file() {
            if std::fs::symlink_metadata(&path).is_ok_and(|m| {
                m.uid() == unsafe { libc::geteuid() } && m.is_file() && !m.file_type().is_symlink()
            }) {
                let _ = std::fs::remove_file(path);
            }
        }
    }
    fn launch_args(&self) -> Vec<std::ffi::OsString> {
        let mut args = vec![
            self.plan.target.executable.as_os_str().to_owned(),
            "--config-dir".into(),
            self.plan.profile.as_os_str().to_owned(),
            "--inventory".into(),
            self.plan.inventory.as_os_str().to_owned(),
            "--view".into(),
            "about".into(),
            "--update-nonce".into(),
            self.plan.nonce.clone().into(),
        ];
        if self.plan.demo {
            args.push("--demo".into());
        }
        args
    }
    fn open_app(&self, role: BootRole) -> Result<Process, String> {
        use std::ffi::CString;
        let args = self
            .launch_args()
            .iter()
            .map(|a| CString::new(a.as_bytes()).map_err(|_| "启动参数包含NUL".to_string()))
            .collect::<Result<Vec<_>, _>>()?;
        let mut argv = args
            .iter()
            .map(|a| a.as_ptr().cast_mut())
            .collect::<Vec<_>>();
        argv.push(std::ptr::null_mut());
        let mut vars = self.plan.environment.clone();
        vars.insert(
            "KSTUDIO_HOME".into(),
            self.plan.profile.to_string_lossy().into_owned(),
        );
        vars.insert("KSTUDIO_NO_RELAUNCH".into(), "1".into());
        vars.entry("PATH".into())
            .or_insert_with(|| "/usr/bin:/bin:/usr/sbin:/sbin".into());
        vars.insert(
            "HOME".into(),
            dirs::home_dir()
                .ok_or("无法定位当前用户主目录")?
                .to_string_lossy()
                .into_owned(),
        );
        let env = vars
            .iter()
            .map(|(k, v)| CString::new(format!("{k}={v}")).map_err(|_| "环境包含NUL".to_string()))
            .collect::<Result<Vec<_>, _>>()?;
        let mut envp = env
            .iter()
            .map(|v| v.as_ptr().cast_mut())
            .collect::<Vec<_>>();
        envp.push(std::ptr::null_mut());
        // The suspended child cannot initialize before its exact identity is durable.
        let mut attr = std::mem::MaybeUninit::<libc::posix_spawnattr_t>::uninit();
        let status = unsafe { libc::posix_spawnattr_init(attr.as_mut_ptr()) };
        if status != 0 {
            return Err(format!(
                "无法准备启动：{}",
                std::io::Error::from_raw_os_error(status)
            ));
        }
        let mut attr = unsafe { attr.assume_init() };
        let mut pid = 0;
        let status = unsafe {
            let flags =
                (libc::POSIX_SPAWN_START_SUSPENDED | libc::POSIX_SPAWN_CLOEXEC_DEFAULT) as i16;
            let status = libc::posix_spawnattr_setflags(&mut attr, flags);
            let status = if status == 0 {
                libc::posix_spawn(
                    &mut pid,
                    args[0].as_ptr(),
                    std::ptr::null(),
                    &attr,
                    argv.as_ptr(),
                    envp.as_ptr(),
                )
            } else {
                status
            };
            libc::posix_spawnattr_destroy(&mut attr);
            status
        };
        if status != 0 {
            return Err(format!(
                "无法启动界面：{}",
                std::io::Error::from_raw_os_error(status)
            ));
        }
        let spawned =
            Process::read(pid as u32).filter(|p| p.executable == self.plan.target.executable);
        let result = (|| {
            let process = spawned.clone().ok_or("暂停的新进程身份不符合安装计划")?;
            let mut journal = self.journal()?;
            match role {
                BootRole::Candidate => journal.launched = Some(process.clone()),
                BootRole::Recovered => journal.recovery_launched = Some(process.clone()),
            }
            persist(&self.root.join("journal.json"), &journal)?;
            if !process.alive() || unsafe { libc::kill(pid, libc::SIGCONT) } != 0 {
                return Err("新进程未能恢复运行".into());
            }
            Ok(process)
        })();
        if result.is_err() && spawned.as_ref().is_some_and(Process::alive) {
            unsafe {
                libc::kill(pid, libc::SIGKILL);
                libc::waitpid(pid, std::ptr::null_mut(), 0);
            }
        }
        result
    }
    fn recovery_health(&self) -> Result<Health, String> {
        if self.swapped()? {
            return Err("旧版尚未恢复".into());
        }
        let h: Health = load(&self.root.join("recovery-health.json"))?;
        if self.journal()?.recovery_launched.as_ref() != Some(&h.process) {
            return Err("恢复界面进程不属于本次事务".into());
        }
        self.validate_health(&h, &self.plan.target.version)?;
        Ok(h)
    }
    fn validate_health(&self, h: &Health, version: &str) -> Result<(), String> {
        if h.nonce != self.plan.nonce
            || h.version != version
            || h.process.executable != self.plan.target.executable
            || !h.process.alive()
            || h.profile != self.plan.profile
            || h.preference_digest != self.plan.preference_digest
            || h.ui_frames < 2
            || h.ready_at < self.plan.created_at
            || h.ready_at > super::now_secs() + 5
        {
            return Err("界面健康确认与实际事务、进程、版本或配置不匹配".into());
        }
        Ok(())
    }
    pub fn acknowledge_ui(
        &self,
        paths: &crate::config::Paths,
        loaded_preferences: bool,
        frames: u32,
        role: BootRole,
    ) -> Result<(), String> {
        let profile = paths.dir.canonicalize().map_err(|e| e.to_string())?;
        if !loaded_preferences
            || frames < 2
            || profile != self.plan.profile
            || preference_digest(&profile)? != self.plan.preference_digest
        {
            return Err("新界面未确认正确载入原配置和界面偏好".into());
        }
        let inventory = if paths.inventory.exists() {
            paths.inventory.canonicalize().map_err(|e| e.to_string())?
        } else {
            paths.inventory.clone()
        };
        if inventory != self.plan.inventory
            || file_digest(&profile.join("config.toml"), 4 * 1024 * 1024)?
                != self.plan.config_digest
            || file_digest(&inventory, 4 * 1024 * 1024)? != self.plan.inventory_digest
        {
            return Err("实际机器清单或配置内容与退出前不符，不能确认健康".into());
        }
        let version = env!("CARGO_PKG_VERSION");
        let expected = match role {
            BootRole::Candidate => &self.plan.next_version,
            BootRole::Recovered => &self.plan.target.version,
        };
        if version != expected {
            return Err("界面实际版本与事务角色不符".into());
        }
        let process = Process::read(std::process::id()).ok_or("无法确认界面进程身份")?;
        let h = Health {
            nonce: self.plan.nonce.clone(),
            version: version.into(),
            process,
            profile,
            preference_digest: preference_digest(&self.plan.profile)?,
            ui_frames: frames,
            ready_at: super::now_secs(),
        };
        self.validate_health(&h, expected)?;
        let j = self.journal()?;
        let recorded = match role {
            BootRole::Candidate => j.launched,
            BootRole::Recovered => j.recovery_launched,
        };
        if recorded.as_ref() != Some(&h.process) {
            return Err("界面不是helper登记的启动进程".into());
        }
        let (name, swapped) = match role {
            BootRole::Candidate => ("health.json", true),
            BootRole::Recovered => ("recovery-health.json", false),
        };
        if self.swapped()? != swapped {
            return Err("界面对应的应用交换状态不符".into());
        }
        persist(&self.root.join(name), &h)
    }
    pub async fn cleanup_terminal(&self) -> Result<(), String> {
        let journal = self.journal()?;
        if !journal.phase.terminal() {
            return Err("事务尚未终结，不能删除恢复信息".into());
        }
        let _lock = self.lock()?;
        let expected = if journal.phase == Phase::Healthy {
            &self.plan.candidate_digest
        } else {
            &self.plan.original_digest
        };
        if tree_digest(&self.plan.target.app)? != *expected {
            return Err("当前应用与结束状态不匹配，已保留备份和恢复信息".into());
        }
        self.remove_agent().await;
        for name in ["replacement.app", "helper.app"] {
            let path = self.root.join(name);
            if path.exists() {
                let digest = tree_digest(&path)?;
                if digest != self.plan.original_digest && digest != self.plan.candidate_digest {
                    return Err("待清理应用不再匹配本次更新，已保留".into());
                }
                std::fs::remove_dir_all(path).map_err(|e| e.to_string())?;
            }
        }
        Ok(())
    }
    async fn restore_ui(&self, reason: &str) -> Result<(), String> {
        // Validate the saved original's identity and bytes; do not require a new approval for an already-running old app.
        let original = if self.swapped()? {
            self.replacement()
        } else {
            self.plan.target.app.clone()
        };
        macos::validate_identity(&original, &self.plan.target.version, &self.plan.target).await?;
        if tree_digest(&original)? != self.plan.original_digest {
            return Err("原版本备份已变化，已停止自动回滚并保留两份应用".into());
        }
        let launched = self.journal()?.launched;
        if let Some(process) =
            launched.filter(|p| p.alive() && p.executable == self.plan.target.executable)
        {
            let request = crate::instance::Request::UpdateQuit {
                pid: process.pid,
                nonce: self.plan.nonce.clone(),
            };
            let _ = crate::instance::tell(&self.plan.profile, &request).await;
            let until = std::time::Instant::now() + std::time::Duration::from_secs(5);
            while process.alive() && std::time::Instant::now() < until {
                tokio::time::sleep(std::time::Duration::from_millis(100)).await;
            }
            if process.alive() {
                unsafe {
                    libc::kill(process.pid as i32, libc::SIGTERM);
                }
            }
            let until = std::time::Instant::now() + std::time::Duration::from_secs(5);
            while process.alive() && std::time::Instant::now() < until {
                tokio::time::sleep(std::time::Duration::from_millis(100)).await;
            }
            if process.alive() {
                return Err("本次启动的新进程未退出，已保留旧版备份，未终止其他进程".into());
            }
        }
        let except = self
            .journal()?
            .recovery_launched
            .map(|p| p.pid)
            .into_iter()
            .collect::<Vec<_>>();
        if !Process::others_at(&self.plan.target.executable, &except)?.is_empty() {
            return Err(
                "该安装位置还有未经本次事务登记的运行进程，已保留旧版备份；请手动退出后恢复".into(),
            );
        }
        self.rollback(reason)?;
        self.record(
            Phase::RestoringUi,
            format!("旧版文件已恢复，正在重新打开：{reason}"),
        )?;
        if !self
            .journal()?
            .recovery_launched
            .as_ref()
            .is_some_and(Process::alive)
        {
            self.open_app(BootRole::Recovered)?;
        }
        let until = std::time::Instant::now() + std::time::Duration::from_secs(60);
        while std::time::Instant::now() < until {
            if self.recovery_health().is_ok() {
                self.record(
                    Phase::RolledBack,
                    format!(
                        "更新未完成，已恢复 {} 并确认界面可用：{reason}",
                        self.plan.target.version
                    ),
                )?;
                return Ok(());
            }
            tokio::time::sleep(std::time::Duration::from_millis(200)).await;
        }
        self.record(
            Phase::Failed,
            format!(
                "旧版文件已恢复，但重新打开未获界面确认；请手动打开 {}：{reason}",
                self.plan.target.app.display()
            ),
        )
    }
}

/// Read only this executable's per-target transaction; a journal alone never proves GUI health.
pub fn startup() -> Result<Option<Boot>, String> {
    let exe = std::env::current_exe()
        .map_err(|e| e.to_string())?
        .canonicalize()
        .map_err(|e| e.to_string())?;
    let Some(app) = exe.parent().and_then(Path::parent).and_then(Path::parent) else {
        return Ok(None);
    };
    if app.extension() != Some("app".as_ref()) || exe != app.join("Contents/MacOS/kstudio") {
        return Ok(None);
    }
    let root = root_for(app)?;
    if !root.exists() {
        return Ok(None);
    }
    let tx = Transaction::open(&root)?;
    if tx.plan.target.executable != exe {
        return Err("更新记录不属于当前应用位置".into());
    }
    let phase = tx.journal()?.phase;
    let current = env!("CARGO_PKG_VERSION");
    let j = tx.journal()?;
    let process = Process::read(std::process::id());
    let role = if current == tx.plan.next_version
        && matches!(
            phase,
            Phase::SwapIntent | Phase::Launching | Phase::AwaitingHealth
        )
        && j.launched == process
        && tx.swapped()?
    {
        Some(BootRole::Candidate)
    } else if current == tx.plan.target.version
        && phase == Phase::RestoringUi
        && j.recovery_launched == process
        && !tx.swapped()?
    {
        Some(BootRole::Recovered)
    } else {
        None
    };
    Ok(Some(Boot {
        transaction: tx,
        role,
        phase,
    }))
}

/// Only the recorded suspended GUI child may leave the helper's process group.
pub fn child_entry(args: &[std::ffi::OsString]) -> Result<(), String> {
    if !args.iter().any(|s| s == "--update-nonce") {
        return Ok(());
    }
    let boot = startup()?.ok_or("找不到本次更新事务")?;
    if boot.role.is_none() || args != boot.transaction.launch_args() {
        return Err("更新启动参数或进程身份不符".into());
    }
    let directory = &boot.transaction.plan.working_directory;
    if directory.canonicalize().map_err(|e| e.to_string())? != *directory {
        return Err("原工作目录已变化，停止自动启动".into());
    }
    std::env::set_current_dir(directory).map_err(|e| format!("无法恢复原工作目录：{e}"))?;
    if unsafe { libc::setpgid(0, 0) } != 0 {
        return Err(format!(
            "无法隔离已登记的界面进程：{}",
            std::io::Error::last_os_error()
        ));
    }
    Ok(())
}

async fn helper_run(tx: &Transaction) -> Result<(), String> {
    let exe = std::env::current_exe()
        .map_err(|e| e.to_string())?
        .canonicalize()
        .map_err(|e| e.to_string())?;
    if exe != tx.helper_binary() || env!("CARGO_PKG_VERSION") != tx.plan.target.version {
        return Err("恢复helper不匹配原版本和私有位置".into());
    }
    for (name, value) in &tx.plan.environment {
        let allowed = ENVIRONMENT.contains(&name.as_str());
        #[cfg(debug_assertions)]
        let allowed = allowed
            || [
                "KSTUDIO_UPDATE_URL",
                "KSTUDIO_UPDATE_CACHE",
                "KSTUDIO_UPDATER_TEST_ROOT",
            ]
            .contains(&name.as_str());
        if !allowed || value.contains('\0') || value.len() > 16384 {
            return Err("安装计划包含不允许的启动环境".into());
        }
    }
    macos::validate_identity(&tx.helper_app(), &tx.plan.target.version, &tx.plan.target).await?;
    if tree_digest(&tx.helper_app())? != tx.plan.original_digest {
        return Err("helper工件与原版不一致".into());
    }
    let _lock = tx.lock()?;
    let mut journal = tx.journal()?;
    if journal.phase.terminal() {
        tx.agent_file_only_remove();
        return Ok(());
    }
    if journal.phase == Phase::Staging {
        return Err("应用暂存尚未完成，不能启动安装".into());
    }
    journal.attempts = journal.attempts.saturating_add(1);
    journal.helper = Process::read(std::process::id());
    persist(&tx.root.join("journal.json"), &journal)?;
    if journal.attempts > 3 || super::now_secs().saturating_sub(tx.plan.created_at) > 24 * 3600 {
        if tx.swapped()? {
            tx.restore_ui("恢复次数或事务时效已超过上限").await?;
        } else {
            tx.record(
                Phase::Failed,
                "安装事务过期或恢复次数过多，旧版保留，请重新检查",
            )?;
        }
        tx.agent_file_only_remove();
        return Ok(());
    }
    if journal.phase == Phase::RestoringUi || journal.phase == Phase::RollbackIntent {
        tx.restore_ui("安装恢复中断，继续恢复原版本").await?;
        tx.agent_file_only_remove();
        return Ok(());
    }
    if !tx.swapped()? {
        tx.record(
            Phase::WaitingForExit,
            "恢复helper已就绪，正在等待旧应用正常退出",
        )?;
        let until = std::time::Instant::now() + std::time::Duration::from_secs(45);
        while tx.plan.old_process.alive() {
            if tx.journal()?.phase.terminal() {
                tx.agent_file_only_remove();
                return Ok(());
            }
            if std::time::Instant::now() >= until {
                tx.record(
                    Phase::Failed,
                    "旧应用未正常退出，保留原版本，未强行结束任何进程",
                )?;
                tx.agent_file_only_remove();
                return Ok(());
            }
            tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        }
        if !tx.approved_exit() {
            tx.record(
                Phase::Failed,
                "旧应用未提供本次安装的正常退出确认，未替换应用",
            )?;
            tx.agent_file_only_remove();
            return Ok(());
        }
        macos::writable_parent(&tx.plan.target.app)?;
        if !Process::others_at(&tx.plan.target.executable, &[])?.is_empty() {
            return Err("同一安装位置仍有其他进程，原版保留，请正常退出其他副本".into());
        }
        macos::validate_identity(
            &tx.plan.target.app,
            &tx.plan.target.version,
            &tx.plan.target,
        )
        .await?;
        macos::validate_bundle(&tx.replacement(), &tx.plan.next_version, &tx.plan.target).await?;
        if tree_digest(&tx.plan.target.app)? != tx.plan.original_digest
            || tree_digest(&tx.replacement())? != tx.plan.candidate_digest
        {
            return Err("安装前应用内容发生变化，旧版保留".into());
        }
        tx.swap()?;
    }
    macos::validate_bundle(&tx.plan.target.app, &tx.plan.next_version, &tx.plan.target).await?;
    if tree_digest(&tx.plan.target.app)? != tx.plan.candidate_digest {
        return Err("交换后的新应用与已验证工件不一致".into());
    }
    let journal = tx.journal()?;
    if tx.health().is_err() && !journal.launched.as_ref().is_some_and(Process::alive) {
        tx.record(Phase::Launching, "正在从原位置启动新版本，旧版备份尚未清理")?;
        tx.open_app(BootRole::Candidate)?;
    }
    tx.record(
        Phase::AwaitingHealth,
        "等待新界面绘制、响应和原配置载入确认；旧版仍保留",
    )?;
    let until = std::time::Instant::now() + std::time::Duration::from_secs(90);
    while std::time::Instant::now() < until {
        if let Ok(health) = tx.health() {
            let mut j = tx.journal()?;
            j.launched = Some(health.process);
            j.phase = Phase::Healthy;
            j.message = format!("已更新到 {}，新界面与原配置已确认", tx.plan.next_version);
            j.updated_at = super::now_secs();
            persist(&tx.root.join("journal.json"), &j)?;
            tx.agent_file_only_remove();
            return Ok(());
        }
        tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    }
    tx.restore_ui("新界面未在期限内确认健康").await?;
    tx.agent_file_only_remove();
    Ok(())
}

/// Runs before logging/config/Engine initialization, even if Finder opens the helper without arguments.
pub fn helper_entry(args: &[std::ffi::OsString]) -> Option<i32> {
    let exe = std::env::current_exe().ok()?.canonicalize().ok()?;
    let helper_root = exe
        .parent()
        .and_then(Path::parent)
        .and_then(Path::parent)
        .filter(|app| app.file_name() == Some("helper.app".as_ref()))
        .and_then(Path::parent)
        .filter(|root| {
            root.file_name()
                .is_some_and(|s| s.to_string_lossy().starts_with(".kstudio-update-"))
        });
    let requested = args.get(1).is_some_and(|s| s == "_update-helper");
    if !requested && helper_root.is_none() {
        return None;
    }
    let run = || -> Result<(), String> {
        let root = helper_root.ok_or("此进程不是私有更新helper")?;
        if !requested || args.len() != 3 || Path::new(&args[2]) != root {
            return Err("此副本仅供更新恢复，请打开原安装位置的KStudio".into());
        }
        let tx = Transaction::open(root)?;
        let runtime = tokio::runtime::Runtime::new().map_err(|e| e.to_string())?;
        runtime.block_on(async {
            if let Err(error) = helper_run(&tx).await {
                if let Ok(j) = tx.journal() {
                    if !j.phase.terminal() {
                        if tx.swapped().unwrap_or(false) {
                            if let Err(recovery) = tx.restore_ui(&error).await {
                                let _ = tx.record(
                                    Phase::Failed,
                                    format!(
                                        "更新失败，已保留可恢复应用：{error}；恢复：{recovery}"
                                    ),
                                );
                            }
                        } else if !tx.plan.old_process.alive() {
                            if let Err(recovery) = tx.restore_ui(&error).await {
                                let _ = tx.record(
                                    Phase::Failed,
                                    format!("旧版文件保留，请手动重新打开：{error}；{recovery}"),
                                );
                            }
                        } else {
                            let _ =
                                tx.record(Phase::Failed, format!("更新失败，原版保留：{error}"));
                        }
                    }
                }
                tx.agent_file_only_remove();
                return Err(error);
            }
            Ok(())
        })
    };
    if let Err(error) = run() {
        eprintln!("更新恢复helper已停止：{error}");
    }
    // An invalid/terminal plan must not be restarted forever by launchd; installation outcome is in the journal.
    Some(0)
}
