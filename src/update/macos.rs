//! macOS policy: the running, Developer-ID-signed bundle is the trust anchor.
use serde::{Deserialize, Serialize};
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;
use tokio::io::AsyncReadExt;

pub const BUNDLE_ID: &str = "com.kense.kstudio";
/// A compiled private fixture must never fall back to the user's profile when LaunchServices reopens it.
#[cfg(debug_assertions)]
pub fn fixture_guard(args: &[std::ffi::OsString]) -> Result<(), String> {
    let Some(compiled) = option_env!("KSTUDIO_UPDATER_FIXTURE_ROOT") else {
        return Ok(());
    };
    if args.len() == 2 && (args[1] == "--version" || args[1] == "_update-contract") {
        return Ok(());
    }
    let root = Path::new(compiled);
    if !args.iter().any(|a| a == "--demo")
        || !args
            .windows(2)
            .any(|a| a[0] == "--config-dir" && Path::new(&a[1]) == root.join("studio"))
    {
        return Err("测试构建缺少固定的 --demo/--config-dir 参数；请使用本轮隔离入口".into());
    }
    for (key, path) in [
        ("KSTUDIO_UPDATER_TEST_ROOT", root.to_path_buf()),
        ("KSTUDIO_HOME", root.join("studio")),
        ("K_HOME", root.join("kbox")),
        ("KBOX_BIN", root.join("mock-kbox")),
    ] {
        if std::env::var_os(key).map(PathBuf::from).as_ref() != Some(&path) {
            return Err(format!("测试构建缺少固定的 {key}；请通过本轮隔离入口启动"));
        }
    }
    if args
        .windows(2)
        .any(|a| a[0] == "--config-dir" && Path::new(&a[1]) != root.join("studio"))
    {
        return Err("测试构建的配置参数越出本轮私有环境".into());
    }
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    let app = exe
        .parent()
        .and_then(Path::parent)
        .and_then(Path::parent)
        .ok_or("无法核对测试应用路径")?;
    if !registered_fixture(app) {
        return Err("测试构建不属于已登记的隔离环境".into());
    }
    Ok(())
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub struct Target {
    pub app: PathBuf,
    pub executable: PathBuf,
    pub version: String,
    pub team: String,
    pub cdhash: String,
    pub device: u64,
    pub inode: u64,
}
#[derive(Clone, Debug)]
pub enum Eligibility {
    Direct(Target),
    Managed { reason: String },
    Manual(String),
}
impl Eligibility {
    pub fn reason(&self) -> String {
        match self {
            Self::Direct(t) => format!("将在原位置更新：{}", t.app.display()),
            Self::Managed { reason, .. } => reason.clone(),
            Self::Manual(reason) => reason.clone(),
        }
    }
}

pub(super) async fn tool(program: &str, args: &[&std::ffi::OsStr]) -> Result<String, String> {
    let mut child = tokio::process::Command::new(program)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true)
        .spawn()
        .map_err(|e| format!("无法运行 {program}：{e}"))?;
    let stdout = child.stdout.take().unwrap();
    let stderr = child.stderr.take().unwrap();
    let result = tokio::time::timeout(Duration::from_secs(60), async {
        let read = |pipe: Box<dyn tokio::io::AsyncRead + Unpin + Send>| async move {
            let mut bytes = Vec::new();
            pipe.take(256 * 1024 + 1)
                .read_to_end(&mut bytes)
                .await
                .map_err(|e| e.to_string())?;
            if bytes.len() > 256 * 1024 {
                return Err("工具输出超过限制".to_string());
            }
            Ok(String::from_utf8_lossy(&bytes).into_owned())
        };
        let (out, err, status) =
            tokio::join!(read(Box::new(stdout)), read(Box::new(stderr)), child.wait());
        let (out, err, status) = (out?, err?, status.map_err(|e| e.to_string())?);
        if !status.success() {
            return Err(format!(
                "{program} {status}：{}",
                (out + &err).chars().take(4096).collect::<String>()
            ));
        }
        Ok(out + &err)
    })
    .await
    .map_err(|_| format!("{program} 超时"))?;
    result
}
fn requirement(team: &str, app: bool) -> Result<String, String> {
    if team.len() != 10
        || !team
            .bytes()
            .all(|c| c.is_ascii_uppercase() || c.is_ascii_digit())
    {
        return Err("签名团队身份无效".into());
    }
    Ok(format!(
        "=anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"{team}\"{}",
        if app {
            " and identifier \"com.kense.kstudio\""
        } else {
            ""
        }
    ))
}
async fn plist(app: &Path, key: &str) -> Result<String, String> {
    let p = app.join("Contents/Info.plist");
    if std::fs::metadata(&p).map_err(|e| e.to_string())?.len() > 1024 * 1024 {
        return Err("应用信息文件过大".into());
    }
    let value = tool(
        "/usr/bin/plutil",
        &[
            "-extract".as_ref(),
            key.as_ref(),
            "raw".as_ref(),
            "-o".as_ref(),
            "-".as_ref(),
            p.as_os_str(),
        ],
    )
    .await?;
    if value.len() > 512 {
        return Err("应用身份字段过长".into());
    }
    Ok(value.trim().to_owned())
}
async fn signature(app: &Path) -> Result<(String, String), String> {
    tool(
        "/usr/bin/codesign",
        &[
            "--verify".as_ref(),
            "--deep".as_ref(),
            "--strict".as_ref(),
            app.as_os_str(),
        ],
    )
    .await?;
    let details = tool("/usr/bin/codesign", &["-dvvv".as_ref(), app.as_os_str()]).await?;
    let team = details
        .lines()
        .find_map(|line| line.strip_prefix("TeamIdentifier="))
        .ok_or("应用没有可验证的 Developer ID 团队身份")?;
    let cdhash = details
        .lines()
        .find_map(|line| line.strip_prefix("CDHash="))
        .ok_or("应用没有可核对的代码摘要")?;
    if cdhash.len() != 40 || !cdhash.bytes().all(|c| c.is_ascii_hexdigit()) {
        return Err("应用代码摘要无效".into());
    }
    Ok((team.into(), cdhash.into()))
}
async fn verify_team(app: &Path, team: &str, bundle: bool) -> Result<(), String> {
    let rule = requirement(team, bundle)?;
    tool(
        "/usr/bin/codesign",
        &[
            "--verify".as_ref(),
            "--strict".as_ref(),
            "--test-requirement".as_ref(),
            rule.as_ref(),
            app.as_os_str(),
        ],
    )
    .await?;
    Ok(())
}
#[cfg(debug_assertions)]
fn registered_fixture(app: &Path) -> bool {
    let Some(raw) = std::env::var_os("KSTUDIO_UPDATER_TEST_ROOT") else {
        return false;
    };
    let root = PathBuf::from(raw);
    let Ok(meta) = std::fs::symlink_metadata(&root) else {
        return false;
    };
    if !meta.is_dir()
        || meta.file_type().is_symlink()
        || meta.uid() != unsafe { libc::geteuid() }
        || meta.mode() & 0o077 != 0
    {
        return false;
    }
    let Ok(raw) = std::fs::read(root.join("OWNED.json")) else {
        return false;
    };
    if raw.len() > 16384 {
        return false;
    }
    let Ok(owned) = serde_json::from_slice::<serde_json::Value>(&raw) else {
        return false;
    };
    owned["kind"] == "kstudio-updater-test"
        && owned["disposable"] == true
        && owned["root"].as_str() == root.to_str()
        && app.starts_with(root.join("Applications"))
        && std::env::var_os("KSTUDIO_HOME").is_some_and(|p| PathBuf::from(p).starts_with(&root))
}
#[cfg(not(debug_assertions))]
fn registered_fixture(_: &Path) -> bool {
    false
}

pub async fn discover() -> Eligibility {
    let result = async {
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        let canonical = exe.canonicalize().map_err(|e| e.to_string())?;
        if canonical.to_string_lossy().contains("/Caskroom/kstudio/") {
            return Ok(Eligibility::Managed {
                reason: "此副本由 Homebrew 管理，请通过 brew upgrade --cask kstudio 更新".into(),
            });
        }
        let macos = exe.parent().ok_or("无法定位应用")?;
        let contents = macos.parent().ok_or("无法定位应用")?;
        let app = contents.parent().ok_or("无法定位应用")?;
        if macos.file_name() != Some("MacOS".as_ref())
            || contents.file_name() != Some("Contents".as_ref())
            || app.extension() != Some("app".as_ref())
        {
            // Gatekeeper-adjacent (dev binary); tip matches About — tip ≠ notarized.
            return Err(
                "这是开发可执行文件，请先手动安装正式 KStudio.app。若系统提示无法打开：系统设置 › 隐私与安全性，或右键 › 打开".into(),
            );
        }
        let meta = std::fs::symlink_metadata(app).map_err(|e| e.to_string())?;
        if meta.file_type().is_symlink()
            || exe != canonical
            || app.canonicalize().map_err(|e| e.to_string())? != app
        {
            return Err("应用位于符号链接中，请使用原安装渠道或真实安装位置".into());
        }
        let s = app.to_string_lossy();
        let temporary = app.starts_with("/Volumes")
            || s.contains("/AppTranslocation/")
            || app.starts_with(std::env::temp_dir())
            || app.starts_with("/private/tmp")
            || app.starts_with("/tmp")
            || app.starts_with("/private/var/folders")
            || app.starts_with("/var/folders")
            || dirs::cache_dir().is_some_and(|cache| app.starts_with(cache));
        if temporary && !registered_fixture(app) {
            // Mount / temp / AppTranslocation — Gatekeeper-adjacent; tip ≠ notarized.
            return Err(
                "挂载、临时预览或隔离副本不能直接更新，请先移动到可写的应用安装位置。若系统提示无法打开：系统设置 › 隐私与安全性，或右键 › 打开".into(),
            );
        }
        if plist(app, "CFBundleIdentifier").await? != BUNDLE_ID
            || plist(app, "CFBundleExecutable").await? != "kstudio"
        {
            return Err("当前应用的 bundle ID 或可执行文件不符合正式包".into());
        }
        let version = plist(app, "CFBundleShortVersionString").await?;
        if version != env!("CARGO_PKG_VERSION") {
            return Err("当前应用信息与实际运行版本不一致".into());
        }
        let (team, cdhash) = signature(app).await?;
        verify_team(app, &team, true).await?;
        writable_parent(app)?;
        Ok(Eligibility::Direct(Target {
            app: app.to_path_buf(),
            executable: canonical,
            version,
            team,
            cdhash,
            device: meta.dev(),
            inode: meta.ino(),
        }))
    }
    .await;
    result.unwrap_or_else(Eligibility::Manual)
}

pub(super) fn fixture_root(app: &Path) -> Option<PathBuf> {
    #[cfg(debug_assertions)]
    if registered_fixture(app) {
        return std::env::var_os("KSTUDIO_UPDATER_TEST_ROOT").map(PathBuf::from);
    }
    let _ = app;
    None
}

pub(super) fn is_mounted(path: &Path) -> bool {
    use std::os::unix::ffi::OsStrExt;
    let Ok(raw) = std::ffi::CString::new(path.as_os_str().as_bytes()) else {
        return false;
    };
    let mut stat = std::mem::MaybeUninit::<libc::statfs>::uninit();
    if unsafe { libc::statfs(raw.as_ptr(), stat.as_mut_ptr()) } != 0 {
        return false;
    }
    let stat = unsafe { stat.assume_init() };
    let mounted = unsafe { std::ffi::CStr::from_ptr(stat.f_mntonname.as_ptr()) };
    mounted.to_bytes() == path.as_os_str().as_bytes()
}

pub(super) fn writable_parent(app: &Path) -> Result<(), String> {
    use std::ffi::CString;
    use std::os::unix::ffi::OsStrExt;
    let parent = app.parent().ok_or("应用没有父目录")?;
    let raw = CString::new(parent.as_os_str().as_bytes()).map_err(|_| "安装路径含NUL")?;
    let mut stat = std::mem::MaybeUninit::<libc::statfs>::uninit();
    if unsafe { libc::statfs(raw.as_ptr(), stat.as_mut_ptr()) } != 0 {
        return Err(std::io::Error::last_os_error().to_string());
    }
    if unsafe { stat.assume_init() }.f_flags & libc::MNT_RDONLY as u32 != 0 {
        return Err("应用位于只读卷，请先移动应用".into());
    }
    if unsafe { libc::access(raw.as_ptr(), libc::W_OK) } != 0 {
        return Err("原安装目录不可写，请通过手动安装或系统授权更新".into());
    }
    Ok(())
}

pub(super) async fn validate_identity(
    app: &Path,
    expected_version: &str,
    target: &Target,
) -> Result<(), String> {
    let meta = std::fs::symlink_metadata(app).map_err(|e| e.to_string())?;
    if !meta.is_dir() || meta.file_type().is_symlink() {
        return Err("候选应用不是普通bundle目录".into());
    }
    validate_tree(app)?;
    if plist(app, "CFBundleIdentifier").await? != BUNDLE_ID
        || plist(app, "CFBundleExecutable").await? != "kstudio"
    {
        return Err("候选应用身份不匹配".into());
    }
    if plist(app, "CFBundleShortVersionString").await? != expected_version {
        return Err("候选应用版本与发行版本不一致".into());
    }
    let (team, cdhash) = signature(app).await?;
    if team != target.team {
        return Err("候选应用的签名团队与当前可信应用不同".into());
    }
    if expected_version == target.version && cdhash != target.cdhash {
        return Err("原应用代码在更新准备后发生变化".into());
    }
    verify_team(app, &target.team, true).await?;
    Ok(())
}

pub async fn validate_bundle(
    app: &Path,
    expected_version: &str,
    target: &Target,
) -> Result<(), String> {
    validate_identity(app, expected_version, target).await?;
    let binary = app.join("Contents/MacOS/kstudio");
    let arches = tool("/usr/bin/lipo", &["-archs".as_ref(), binary.as_os_str()]).await?;
    let expected = if cfg!(target_arch = "aarch64") {
        "arm64"
    } else {
        "x86_64"
    };
    if !arches.split_whitespace().any(|a| a == expected) {
        return Err("候选应用不包含当前Mac架构".into());
    }
    tool(
        "/usr/sbin/spctl",
        &[
            "--assess".as_ref(),
            "--type".as_ref(),
            "execute".as_ref(),
            "--verbose=4".as_ref(),
            app.as_os_str(),
        ],
    )
    .await
    .map_err(|e| {
        // Gatekeeper recovery tip matches About — tip ≠ notarized ≠ Pass; spctl still required.
        format!(
            "候选应用未通过公证/系统信任检查，不能自动安装：{e}。若系统提示无法打开：系统设置 › 隐私与安全性，或右键 › 打开"
        )
    })?;
    // Executing version reporting is permitted only after the platform trust check.
    let version = tool(
        binary.to_str().ok_or("应用路径不是有效UTF-8")?,
        &["--version".as_ref()],
    )
    .await?;
    if version.trim() != format!("kstudio {expected_version}") {
        return Err("候选可执行文件的真实版本不一致".into());
    }
    let contract = tool(
        binary.to_str().ok_or("应用路径不是有效UTF-8")?,
        &["_update-contract".as_ref()],
    )
    .await?;
    let contract: serde_json::Value =
        serde_json::from_str(&contract).map_err(|_| "候选应用没有可校验的更新协议")?;
    if contract["version"] != expected_version
        || contract["repository"] != "kense-labs/kense"
        || contract["bundle_id"] != BUNDLE_ID
        || contract["native_updater"] != true
        || contract["fixture_build"] == true
        || !contract["install_protocols"]
            .as_array()
            .is_some_and(|v| v.contains(&serde_json::json!(1)))
    {
        return Err("候选应用不支持当前安装及界面健康确认协议，请手动安装".into());
    }
    Ok(())
}

pub async fn validate_dmg(path: &Path, team: &str) -> Result<(), String> {
    tool(
        "/usr/bin/codesign",
        &["--verify".as_ref(), "--strict".as_ref(), path.as_os_str()],
    )
    .await?;
    verify_team(path, team, false).await?;
    tool(
        "/usr/sbin/spctl",
        &[
            "--assess".as_ref(),
            "--type".as_ref(),
            "open".as_ref(),
            "--context".as_ref(),
            "context:primary-signature".as_ref(),
            "--verbose=4".as_ref(),
            path.as_os_str(),
        ],
    )
    .await
    .map_err(|e| {
        // Gatekeeper recovery tip matches About — tip ≠ notarized ≠ Pass; spctl still required.
        format!(
            "安装包未通过公证/系统信任检查，不能自动安装：{e}。若系统提示无法打开：系统设置 › 隐私与安全性，或右键 › 打开"
        )
    })?;
    Ok(())
}

pub(super) fn validate_tree(app: &Path) -> Result<u64, String> {
    let base = app.canonicalize().map_err(|e| e.to_string())?;
    let mut pending = vec![base.clone()];
    let mut size = 0u64;
    let mut count = 0usize;
    while let Some(dir) = pending.pop() {
        for entry in std::fs::read_dir(dir).map_err(|e| e.to_string())? {
            let entry = entry.map_err(|e| e.to_string())?;
            count += 1;
            if count > 100_000 {
                return Err("候选应用文件过多".into());
            }
            let meta = std::fs::symlink_metadata(entry.path()).map_err(|e| e.to_string())?;
            if meta.file_type().is_symlink() {
                if !entry
                    .path()
                    .canonicalize()
                    .map_err(|e| e.to_string())?
                    .starts_with(&base)
                {
                    return Err("候选应用包含指向外部的符号链接".into());
                }
            } else if meta.is_dir() {
                pending.push(entry.path());
            } else if meta.is_file() {
                size = size.checked_add(meta.len()).ok_or("候选应用大小溢出")?;
            } else {
                return Err("候选应用包含不支持的特殊文件".into());
            }
            if size > 2 * 1024 * 1024 * 1024 {
                return Err("候选应用解包后过大".into());
            }
        }
    }
    Ok(size)
}

pub async fn quarantine(path: &Path) -> Result<(), String> {
    let marker = format!("0083;{:x};KStudio;", super::now_secs());
    tool(
        "/usr/bin/xattr",
        &[
            "-w".as_ref(),
            "com.apple.quarantine".as_ref(),
            marker.as_ref(),
            path.as_os_str(),
        ],
    )
    .await?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn non_writable_parent_is_rejected_without_changing_permissions() {
        use std::os::unix::fs::PermissionsExt;
        let root = std::env::temp_dir().join(format!(
            "up-permissions-{}",
            super::super::download::nonce().unwrap()
        ));
        std::fs::create_dir(&root).unwrap();
        std::fs::set_permissions(&root, std::fs::Permissions::from_mode(0o500)).unwrap();
        let denied = writable_parent(&root.join("KStudio.app"));
        let mode = std::fs::metadata(&root).unwrap().mode() & 0o777;
        std::fs::set_permissions(&root, std::fs::Permissions::from_mode(0o700)).unwrap();
        std::fs::remove_dir(root).unwrap();
        assert!(denied.is_err());
        assert_eq!(mode, 0o500);
    }
    #[tokio::test]
    async fn actual_small_volume_and_readonly_mount_reject_download_and_replacement() {
        use super::super::download;
        struct Disk {
            root: PathBuf,
            mount: PathBuf,
        }
        impl Drop for Disk {
            fn drop(&mut self) {
                if is_mounted(&self.mount) {
                    let _ = std::process::Command::new("/usr/bin/hdiutil")
                        .args(["detach"])
                        .arg(&self.mount)
                        .stdout(std::process::Stdio::null())
                        .stderr(std::process::Stdio::null())
                        .status();
                }
                if !is_mounted(&self.mount) {
                    let _ = std::fs::remove_dir_all(&self.root);
                } else {
                    eprintln!(
                        "owned test disk retained for safe cleanup: {}",
                        self.root.display()
                    );
                }
            }
        }
        let root = std::env::temp_dir().join(format!("up-disk-{}", download::nonce().unwrap()));
        download::private_dir(&root).unwrap();
        let root = root.canonicalize().unwrap();
        let disk = Disk {
            mount: root.join("mount"),
            root,
        };
        download::private_dir(&disk.mount).unwrap();
        let image = disk.root.join("small.dmg");
        tool(
            "/usr/bin/hdiutil",
            &[
                "create".as_ref(),
                "-size".as_ref(),
                "10m".as_ref(),
                "-fs".as_ref(),
                "HFS+".as_ref(),
                "-volname".as_ref(),
                "KStudioUpdateTest".as_ref(),
                image.as_os_str(),
            ],
        )
        .await
        .unwrap();
        tool(
            "/usr/bin/hdiutil",
            &[
                "attach".as_ref(),
                "-nobrowse".as_ref(),
                "-owners".as_ref(),
                "on".as_ref(),
                "-mountpoint".as_ref(),
                disk.mount.as_os_str(),
                image.as_os_str(),
            ],
        )
        .await
        .unwrap();
        assert!(is_mounted(&disk.mount));
        assert!(download::free_space(&disk.mount).unwrap() < 64 * 1024 * 1024);
        let name = super::super::asset_name("0.2.3", "macos", std::env::consts::ARCH).unwrap();
        let asset = super::super::Asset {
            name,
            url: "https://untrusted.invalid/not-requested".into(),
            size: 1,
        };
        let update = super::super::Update {
            version: "0.2.3".into(),
            page: String::new(),
            download: None,
            command: None,
            asset: Some(asset.clone()),
            checksum: Some(asset),
        };
        let (tx, _) = tokio::sync::watch::channel(download::Progress {
            received: 0,
            total: None,
            message: String::new(),
        });
        let err = download::fetch(
            &update,
            &disk.mount.join("downloads"),
            std::sync::Arc::new(download::Cancellation::default()),
            tx,
        )
        .await
        .unwrap_err();
        assert!(err.contains("空间不足"), "{err}");
        assert!(
            std::fs::read_dir(disk.mount.join("downloads"))
                .unwrap()
                .next()
                .is_none()
        );
        tool(
            "/usr/bin/hdiutil",
            &["detach".as_ref(), disk.mount.as_os_str()],
        )
        .await
        .unwrap();
        tool(
            "/usr/bin/hdiutil",
            &[
                "attach".as_ref(),
                "-readonly".as_ref(),
                "-nobrowse".as_ref(),
                "-mountpoint".as_ref(),
                disk.mount.as_os_str(),
                image.as_os_str(),
            ],
        )
        .await
        .unwrap();
        assert!(
            writable_parent(&disk.mount.join("KStudio.app"))
                .unwrap_err()
                .contains("只读")
        );
        tool(
            "/usr/bin/hdiutil",
            &["detach".as_ref(), disk.mount.as_os_str()],
        )
        .await
        .unwrap();
        assert!(!is_mounted(&disk.mount));
    }
    #[test]
    fn developer_identity_cannot_inject_a_requirement_and_external_links_are_rejected() {
        assert!(requirement("5L9P7TS6DM", true).unwrap().contains(BUNDLE_ID));
        assert!(
            requirement("5L9P7TS6DM", true)
                .unwrap()
                .starts_with("=anchor apple generic")
        );
        for bad in ["", "adhoc", "AAAA\" or true", "aaaaaaaaaa"] {
            assert!(requirement(bad, true).is_err());
        }
        let root = std::env::temp_dir().join(format!("up-tree-{}", std::process::id()));
        std::fs::create_dir_all(root.join("app")).unwrap();
        std::fs::write(root.join("outside"), "x").unwrap();
        std::os::unix::fs::symlink(root.join("outside"), root.join("app/escape")).unwrap();
        assert!(
            validate_tree(&root.join("app"))
                .unwrap_err()
                .contains("外部")
        );
        std::fs::remove_dir_all(root).unwrap();
    }
}
