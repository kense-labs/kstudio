//! 检查 KStudio 是否有新版本：对比 GitHub 上 LumaryLabsLLC/kstudio 的最新
//! 发布版本与当前构建版本，并根据安装方式给出更新方法：Homebrew、AUR，
//! 或适合本机的发布附件（DMG、Windows 安装程序、.deb、.rpm、AppImage
//! 或 tar 包）。只访问 GitHub，不会发送任何用户信息。

use std::path::Path;
use std::time::Duration;

use serde::Serialize;

const LATEST: &str = "https://api.github.com/repos/LumaryLabsLLC/kstudio/releases/latest";

/// 新版本及其获取方式。
#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct Update {
    /// 例如 "0.5.3"。
    pub version: String,
    /// 发布页面：包含更新说明和全部附件。
    pub page: String,
    /// 当没有包管理器负责更新且有匹配附件时，本机对应的下载地址。
    pub download: Option<String>,
    /// 当由包管理器负责更新时，对应的更新命令。
    pub command: Option<String>,
}

/// 查询 GitHub。当前已是最新版本（或源码构建的版本更新）时返回 None。
pub async fn check() -> Result<Option<Update>, String> {
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(10))
        .user_agent(concat!("kstudio/", env!("CARGO_PKG_VERSION")))
        .build()
        .map_err(|e| e.to_string())?;
    let reply = client
        .get(LATEST)
        .header("Accept", "application/vnd.github+json")
        .send()
        .await
        .map_err(|e| format!("无法连接 GitHub：{e}"))?;
    if !reply.status().is_success() {
        return Err(format!("GitHub 返回了 {}。", reply.status()));
    }
    let release: serde_json::Value = reply
        .json()
        .await
        .map_err(|e| format!("无法解析 GitHub 的响应：{e}"))?;
    Ok(read(&release, env!("CARGO_PKG_VERSION"), &how_installed()))
}

/// 返回 GitHub 响应中比 `current` 更新的版本。
fn read(release: &serde_json::Value, current: &str, how: &Installed) -> Option<Update> {
    let version = release["tag_name"]
        .as_str()?
        .trim_start_matches('v')
        .to_string();
    if !newer(&version, current) {
        return None;
    }
    let assets: Vec<(&str, &str)> = release["assets"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|a| Some((a["name"].as_str()?, a["browser_download_url"].as_str()?)))
        .collect();
    let file = |ending: &str| {
        assets
            .iter()
            .find(|(name, _)| name.ends_with(ending))
            .map(|(_, url)| url.to_string())
    };
    let arch = if cfg!(target_arch = "aarch64") {
        "aarch64"
    } else {
        "x86_64"
    };
    let (download, command) = match how {
        Installed::Homebrew => (None, Some("brew upgrade --cask kstudio".to_string())),
        Installed::Aur => (None, Some("yay -S kstudio-bin".to_string())),
        Installed::Package(ending) => (file(&format!("-linux-{arch}.{ending}")), None),
        Installed::AppImage => (file(&format!("-linux-{arch}.AppImage")), None),
        Installed::Tarball => (file(&format!("-linux-{arch}.tar.gz")), None),
        Installed::App if cfg!(target_os = "macos") => (file("-macos.dmg"), None),
        Installed::App if cfg!(windows) => (
            file(&format!(
                "-windows-{}-setup.exe",
                if cfg!(target_arch = "aarch64") {
                    "arm64"
                } else {
                    "x64"
                }
            )),
            None,
        ),
        Installed::App => (None, None),
    };
    Some(Update {
        version,
        page: release["html_url"]
            .as_str()
            .unwrap_or("https://github.com/LumaryLabsLLC/kstudio/releases/latest")
            .to_string(),
        download,
        command,
    })
}

/// `a` 是否晚于 `b`：按顺序比较数字（"0.10.0" 晚于 "0.9.2"）；
/// 预发布版本（"0.6.0-rc.1"）只比较其数字部分。
fn newer(a: &str, b: &str) -> bool {
    let parts = |v: &str| -> Vec<u64> {
        v.split(['-', '+'])
            .next()
            .unwrap_or("")
            .split('.')
            .map(|p| p.parse().unwrap_or(0))
            .collect()
    };
    let (a, b) = (parts(a), parts(b));
    for i in 0..a.len().max(b.len()) {
        let (x, y) = (
            a.get(i).copied().unwrap_or(0),
            b.get(i).copied().unwrap_or(0),
        );
        if x != y {
            return x > y;
        }
    }
    false
}

/// 当前副本的安装方式，决定如何更新。
#[derive(Debug, PartialEq)]
enum Installed {
    Homebrew,
    /// AUR 的 kstudio-bin。
    Aur,
    /// Linux 安装包："deb"、"rpm" 或 "pkg.tar.zst"。
    Package(&'static str),
    AppImage,
    /// tar 包中的 install.sh（~/.local/share/kstudio-app）。
    Tarball,
    /// macOS 应用、Windows 安装程序或自行构建的副本。
    App,
}

fn how_installed() -> Installed {
    if cfg!(target_os = "linux") && std::env::var_os("APPIMAGE").is_some() {
        return Installed::AppImage;
    }
    let exe = std::env::current_exe()
        .ok()
        .and_then(|e| e.canonicalize().ok())
        .unwrap_or_default();
    let homebrew = ["/opt/homebrew", "/usr/local", "/home/linuxbrew/.linuxbrew"]
        .iter()
        .any(|p| Path::new(p).join("Caskroom/kstudio").is_dir());
    let path = exe.to_string_lossy();
    if path.contains("/Caskroom/kstudio/")
        || (exe.starts_with("/Applications/KStudio.app") && homebrew)
    {
        return Installed::Homebrew;
    }
    if !cfg!(target_os = "linux") {
        return Installed::App;
    }
    if exe.starts_with("/usr/lib/kstudio") {
        return linux_package(Path::new("/"));
    }
    if path.contains("/.local/share/kstudio-app/") {
        return Installed::Tarball;
    }
    Installed::App
}

/// 判断 /usr/lib/kstudio 中的 Linux 安装包来自 AUR 还是当前系统的发布包：
/// 先看包数据库，再看 /etc/os-release。
fn linux_package(root: &Path) -> Installed {
    let pacman = root.join("var/lib/pacman/local");
    if let Ok(dir) = std::fs::read_dir(&pacman) {
        let names: Vec<String> = dir
            .flatten()
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .collect();
        if names.iter().any(|n| n.starts_with("kstudio-bin-")) {
            return Installed::Aur;
        }
        return Installed::Package("pkg.tar.zst");
    }
    let release = std::fs::read_to_string(root.join("etc/os-release")).unwrap_or_default();
    let ids: String = release
        .lines()
        .filter(|l| l.starts_with("ID=") || l.starts_with("ID_LIKE="))
        .collect::<Vec<_>>()
        .join(" ")
        .to_lowercase();
    if ["fedora", "rhel", "suse", "centos"]
        .iter()
        .any(|d| ids.contains(d))
        || root.join("var/lib/rpm").is_dir() && !root.join("var/lib/dpkg").is_dir()
    {
        Installed::Package("rpm")
    } else {
        Installed::Package("deb")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn compares_versions() {
        assert!(newer("0.5.3", "0.5.2") && newer("0.10.0", "0.9.9") && newer("1.0", "0.99.99"));
        assert!(
            !newer("0.5.2", "0.5.2") && !newer("0.5.1", "0.5.2") && !newer("0.6.0-rc.1", "0.6.0")
        );
    }

    #[test]
    fn picks_how_to_update() {
        let release = json!({
            "tag_name": "v0.5.3", "html_url": "https://github.com/LumaryLabsLLC/kstudio/releases/tag/v0.5.3",
            "assets": [
                { "name": "KStudio-0.5.3-macos.dmg", "browser_download_url": "https://x/KStudio-0.5.3-macos.dmg" },
                { "name": "KStudio-0.5.3-linux-x86_64.deb", "browser_download_url": "https://x/KStudio-0.5.3-linux-x86_64.deb" },
                { "name": "KStudio-0.5.3-linux-aarch64.deb", "browser_download_url": "https://x/KStudio-0.5.3-linux-aarch64.deb" },
            ],
        });
        assert_eq!(
            read(&release, "0.5.3", &Installed::App),
            None,
            "the same version"
        );
        let brew = read(&release, "0.5.2", &Installed::Homebrew).unwrap();
        assert_eq!(
            (
                brew.version.as_str(),
                brew.command.as_deref(),
                brew.download
            ),
            ("0.5.3", Some("brew upgrade --cask kstudio"), None)
        );
        let aur = read(&release, "0.5.2", &Installed::Aur).unwrap();
        assert_eq!(aur.command.as_deref(), Some("yay -S kstudio-bin"));
        let deb = read(&release, "0.5.2", &Installed::Package("deb")).unwrap();
        let arch = if cfg!(target_arch = "aarch64") {
            "aarch64"
        } else {
            "x86_64"
        };
        assert_eq!(
            deb.download.as_deref(),
            Some(format!("https://x/KStudio-0.5.3-linux-{arch}.deb").as_str())
        );
        if cfg!(target_os = "macos") {
            assert_eq!(
                read(&release, "0.5.2", &Installed::App)
                    .unwrap()
                    .download
                    .as_deref(),
                Some("https://x/KStudio-0.5.3-macos.dmg")
            );
        }
    }

    #[test]
    fn knows_the_linux_package() {
        let root = std::env::temp_dir().join(format!("kstudio-update-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        std::fs::create_dir_all(root.join("etc")).unwrap();
        std::fs::write(root.join("etc/os-release"), "ID=ubuntu\nID_LIKE=debian\n").unwrap();
        assert_eq!(linux_package(&root), Installed::Package("deb"));
        std::fs::write(root.join("etc/os-release"), "ID=fedora\n").unwrap();
        assert_eq!(linux_package(&root), Installed::Package("rpm"));
        std::fs::write(
            root.join("etc/os-release"),
            "ID=opensuse-tumbleweed\nID_LIKE=\"opensuse suse\"\n",
        )
        .unwrap();
        assert_eq!(linux_package(&root), Installed::Package("rpm"));
        std::fs::create_dir_all(root.join("var/lib/pacman/local/kstudio-0.5.2-1")).unwrap();
        assert_eq!(linux_package(&root), Installed::Package("pkg.tar.zst"));
        std::fs::create_dir_all(root.join("var/lib/pacman/local/kstudio-bin-0.5.2-1")).unwrap();
        assert_eq!(
            linux_package(&root),
            Installed::Aur,
            "AUR 安装使用 AUR 更新渠道"
        );
        let _ = std::fs::remove_dir_all(&root);
    }
}
