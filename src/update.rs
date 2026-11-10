//! 检查 KStudio 是否有新版本：从 kense-labs/kense 的 release 列表里挑最新的
//! `kstudio-v<version>`，与当前构建版本比较，并按安装方式给出更新方法
//! （Homebrew / AUR，或本机对应的发布附件）。只访问 GitHub，不发送用户信息。
//!
//! 效率：复用 HTTP 客户端；结果连 ETag 一起缓存在用户缓存目录，12 小时内
//! 直接读缓存、零请求；之后带 `If-None-Match`，未变更时 GitHub 返回 304
//! （不计入未认证 API 的 60 次/小时限额）。HTTP 失败或断网时回退到较旧的缓存。
//!
//! 端到端测试：debug 构建可用 `KSTUDIO_UPDATE_URL`（只接受 127.0.0.1 /
//! localhost）与 `KSTUDIO_UPDATE_CACHE` 把这条链路指向本地 mock；release 构建
//! 忽略这两个变量，永远只访问 kense-labs/kense。见 scripts/e2e/update_e2e.py。

use std::path::{Path, PathBuf};
use std::sync::OnceLock;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};
use serde_json::Value;

/// kense-labs/kense 是发布仓库，里面同时放着 kbox 等其它产品的 release，
/// 所以不能用 /releases/latest（那会返回最近发布的任意产品），要按前缀挑。
/// 取满一页 100 条：kbox 发版比 kstudio 频繁，页太小会把 kstudio 的 release
/// 挤出列表，让检查误以为没有新版本。
const RELEASES: &str = "https://api.github.com/repos/kense-labs/kense/releases?per_page=100";
const PAGE: &str = "https://github.com/kense-labs/kense/releases";
/// 与 src/ui/updates.rs 的轮询周期一致。
const TTL: u64 = 12 * 3600;
/// 断网时缓存最多还能顶多久。
const STALE: u64 = 7 * 24 * 3600;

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

/// 一次检查的目标与缓存位置。只有 `endpoint()` 读环境变量；`look_up_at`
/// 直接接收它，测试可以构造本地 mock 端点而不改进程级环境变量。
struct Endpoint {
    url: String,
    cache: Option<PathBuf>,
}

fn endpoint() -> Endpoint {
    Endpoint {
        url: releases_url(),
        cache: cache_path(),
    }
}

/// 只允许本地 mock 覆盖端点，debug 构建也不会被指向任意主机。
#[cfg(debug_assertions)]
fn releases_url() -> String {
    local_override(std::env::var("KSTUDIO_UPDATE_URL").ok()).unwrap_or_else(|| RELEASES.to_string())
}

/// 只有本地明文 mock 能覆盖端点；其他值一律退回主仓地址。
#[cfg(debug_assertions)]
fn local_override(value: Option<String>) -> Option<String> {
    value.filter(|url| is_local(url))
}

#[cfg(not(debug_assertions))]
fn releases_url() -> String {
    RELEASES.to_string()
}

/// 后台定时检查：TTL 内直接用缓存。
pub async fn check() -> Result<Option<Update>, String> {
    look_up_at(&endpoint(), false).await
}

/// 用户手动点「检查更新」：跳过 TTL，但仍带 ETag，没变化时依然是 304。
pub async fn check_force() -> Result<Option<Update>, String> {
    look_up_at(&endpoint(), true).await
}

#[derive(Serialize, Deserialize, Default)]
struct Cache {
    etag: Option<String>,
    /// 已挑出来的 kstudio release。
    release: Option<Value>,
    fetched_at: u64,
}

impl Cache {
    fn fresh(&self, now: u64) -> bool {
        self.release.is_some() && now.saturating_sub(self.fetched_at) < TTL
    }

    fn usable(&self, now: u64) -> bool {
        self.release.is_some() && now.saturating_sub(self.fetched_at) < STALE
    }

    fn update(&self, current: &str, how: &Installed) -> Option<Update> {
        self.release.as_ref().and_then(|r| read(r, current, how))
    }
}

fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

#[cfg(debug_assertions)]
fn cache_path() -> Option<PathBuf> {
    std::env::var_os("KSTUDIO_UPDATE_CACHE")
        .map(PathBuf::from)
        .or_else(|| Some(dirs::cache_dir()?.join("kstudio").join("update.json")))
}

#[cfg(not(debug_assertions))]
fn cache_path() -> Option<PathBuf> {
    Some(dirs::cache_dir()?.join("kstudio").join("update.json"))
}

fn load_cache(path: &Path) -> Option<Cache> {
    serde_json::from_slice(&std::fs::read(path).ok()?).ok()
}

fn save_cache(path: &Path, cache: &Cache) {
    if let Some(dir) = path.parent() {
        let _ = std::fs::create_dir_all(dir);
    }
    if let Ok(bytes) = serde_json::to_vec(cache) {
        let _ = std::fs::write(path, bytes);
    }
}

/// 本地 mock 必须直连：系统代理会把 127.0.0.1 的请求也转走（甚至回 502），
/// 让 E2E 误以为 GitHub 出错。真正的 GitHub 请求仍走用户的代理设置。
fn is_local(url: &str) -> bool {
    url.starts_with("http://127.0.0.1:") || url.starts_with("http://localhost:")
}

fn client(local: bool) -> &'static reqwest::Client {
    static CLIENT: OnceLock<reqwest::Client> = OnceLock::new();
    static LOCAL: OnceLock<reqwest::Client> = OnceLock::new();
    let build = |no_proxy: bool| {
        let mut builder = reqwest::Client::builder()
            .timeout(Duration::from_secs(10))
            .user_agent(concat!("kstudio/", env!("CARGO_PKG_VERSION")));
        if no_proxy {
            builder = builder.no_proxy();
        }
        builder.build().unwrap_or_else(|_| reqwest::Client::new())
    };
    if local {
        LOCAL.get_or_init(|| build(true))
    } else {
        CLIENT.get_or_init(|| build(false))
    }
}

async fn look_up_at(ep: &Endpoint, force: bool) -> Result<Option<Update>, String> {
    let cache = ep.cache.as_deref().and_then(load_cache).unwrap_or_default();
    let now = now_secs();
    let how = how_installed();
    let current = env!("CARGO_PKG_VERSION");
    if !force && cache.fresh(now) {
        return Ok(cache.update(current, &how));
    }

    let mut req = client(is_local(&ep.url))
        .get(ep.url.as_str())
        .header("Accept", "application/vnd.github+json")
        .header("X-GitHub-Api-Version", "2022-11-28");
    if let Some(etag) = cache.etag.as_deref() {
        req = req.header("If-None-Match", etag);
    }
    let reply = match req.send().await {
        Ok(reply) => reply,
        Err(e) => {
            // 断网与 HTTP 错误一样：还有可用缓存就先展示旧结果。
            if cache.usable(now) {
                return Ok(cache.update(current, &how));
            }
            return Err(format!("无法连接 GitHub：{e}"));
        }
    };

    // 304：内容没变，沿用缓存，只刷新时间戳，不消耗 API 限额。
    if reply.status() == reqwest::StatusCode::NOT_MODIFIED {
        let mut fresh = cache;
        fresh.fetched_at = now;
        if let Some(p) = ep.cache.as_deref() {
            save_cache(p, &fresh);
        }
        return Ok(fresh.update(current, &how));
    }
    if !reply.status().is_success() {
        if cache.usable(now) {
            return Ok(cache.update(current, &how));
        }
        return Err(format!("GitHub 返回了 {}。", reply.status()));
    }

    let etag = reply
        .headers()
        .get("etag")
        .and_then(|v| v.to_str().ok())
        .map(str::to_string);
    let list: Value = reply
        .json()
        .await
        .map_err(|e| format!("无法解析 GitHub 的响应：{e}"))?;
    let updated = Cache {
        etag,
        release: pick(&list),
        fetched_at: now,
    };
    if let Some(p) = ep.cache.as_deref() {
        save_cache(p, &updated);
    }
    Ok(updated.update(current, &how))
}

/// 从 release 列表中挑版本号最大的 kstudio 正式发布。
fn pick(list: &Value) -> Option<Value> {
    list.as_array()?
        .iter()
        .filter(|r| {
            r["draft"].as_bool() != Some(true)
                && r["prerelease"].as_bool() != Some(true)
                && version_of(r["tag_name"].as_str().unwrap_or("")).is_some()
        })
        .max_by(|a, b| {
            let x = version_of(a["tag_name"].as_str().unwrap_or("")).unwrap_or("");
            let y = version_of(b["tag_name"].as_str().unwrap_or("")).unwrap_or("");
            if newer(x, y) {
                std::cmp::Ordering::Greater
            } else if newer(y, x) {
                std::cmp::Ordering::Less
            } else {
                std::cmp::Ordering::Equal
            }
        })
        .cloned()
}

/// 主仓库的 tag 是 `kstudio-v0.1.0`；也兼容旧式的 `v0.1.0`。
fn version_of(tag: &str) -> Option<&str> {
    let v = tag
        .strip_prefix("kstudio-v")
        .or_else(|| tag.strip_prefix('v'))?;
    v.starts_with(|c: char| c.is_ascii_digit()).then_some(v)
}

/// 返回 release 中比 `current` 更新的版本及其获取方式。
fn read(release: &Value, current: &str, how: &Installed) -> Option<Update> {
    let version = version_of(release["tag_name"].as_str()?)?.to_string();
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
    // 三个平台在文件名里用的架构标签不一样，这是 RELEASING.md 定的。
    let mac = if cfg!(target_arch = "aarch64") {
        "arm64"
    } else {
        "x86_64"
    };
    let win = if cfg!(target_arch = "aarch64") {
        "arm64"
    } else {
        "x64"
    };
    let lin = if cfg!(target_arch = "aarch64") {
        "aarch64"
    } else {
        "x86_64"
    };
    let (download, command) = match how {
        Installed::Homebrew => (None, Some("brew upgrade --cask kstudio".to_string())),
        Installed::Aur => (None, Some("yay -S kstudio-bin".to_string())),
        Installed::Package(ending) => (file(&format!("-linux-{lin}.{ending}")), None),
        Installed::AppImage => (file(&format!("-linux-{lin}.AppImage")), None),
        Installed::Tarball => (file(&format!("-linux-{lin}.tar.gz")), None),
        Installed::App if cfg!(target_os = "macos") => {
            (file(&format!("-macos-{mac}.dmg")), None)
        }
        Installed::App if cfg!(windows) => {
            (file(&format!("-windows-{win}-setup.exe")), None)
        }
        Installed::App => (None, None),
    };
    Some(Update {
        version,
        page: release["html_url"].as_str().unwrap_or(PAGE).to_string(),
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
    use std::io::{BufRead, BufReader, Write};
    use std::net::TcpListener;
    use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
    use std::sync::{Arc, Mutex};
    use std::time::Instant;

    #[test]
    fn compares_versions() {
        assert!(newer("0.5.3", "0.5.2") && newer("0.10.0", "0.9.9") && newer("1.0", "0.99.99"));
        assert!(
            !newer("0.5.2", "0.5.2") && !newer("0.5.1", "0.5.2") && !newer("0.6.0-rc.1", "0.6.0")
        );
    }

    #[test]
    fn parses_the_main_repo_tag() {
        assert_eq!(version_of("kstudio-v0.1.0"), Some("0.1.0"));
        assert_eq!(version_of("kstudio-v0.10.2-rc.1"), Some("0.10.2-rc.1"));
        assert_eq!(version_of("v0.5.3"), Some("0.5.3"));
        assert_eq!(version_of("kbox-v3.3.0"), None);
        assert_eq!(version_of("kstudio-v"), None);
    }

    /// 主仓库混着别的产品，且 /releases/latest 可能不是 kstudio。
    #[test]
    fn picks_only_the_latest_kstudio_release() {
        let list = json!([
            {"tag_name": "kbox-v9.9.9", "assets": []},
            {"tag_name": "kstudio-v0.5.2", "assets": []},
            {"tag_name": "kstudio-v0.5.4", "draft": true, "assets": []},
            {"tag_name": "kstudio-v0.5.3", "assets": [],
             "html_url": "https://github.com/kense-labs/kense/releases/tag/kstudio-v0.5.3"},
        ]);
        let picked = pick(&list).unwrap();
        assert_eq!(version_of(picked["tag_name"].as_str().unwrap()), Some("0.5.3"));
    }

    fn release() -> Value {
        let (mac, win, lin) = if cfg!(target_arch = "aarch64") {
            ("arm64", "arm64", "aarch64")
        } else {
            ("x86_64", "x64", "x86_64")
        };
        json!({
            "tag_name": "kstudio-v0.5.3",
            "html_url": "https://github.com/kense-labs/kense/releases/tag/kstudio-v0.5.3",
            "assets": [
                {"name": format!("kstudio-0.5.3-macos-{mac}.dmg"),
                 "browser_download_url": "https://x/macos.dmg"},
                {"name": format!("kstudio-0.5.3-windows-{win}-setup.exe"),
                 "browser_download_url": "https://x/windows.exe"},
                {"name": format!("kstudio-0.5.3-linux-{lin}.deb"),
                 "browser_download_url": "https://x/linux.deb"},
                {"name": format!("kstudio-0.5.3-linux-{lin}.tar.gz"),
                 "browser_download_url": "https://x/linux.tgz"},
            ],
        })
    }

    #[test]
    fn finds_the_asset_for_this_machine() {
        let r = release();
        assert_eq!(read(&r, "0.5.3", &Installed::App), None, "同一版本不提示");
        let brew = read(&r, "0.5.2", &Installed::Homebrew).unwrap();
        assert_eq!(
            (brew.version.as_str(), brew.command.as_deref(), brew.download),
            ("0.5.3", Some("brew upgrade --cask kstudio"), None)
        );
        assert_eq!(
            read(&r, "0.5.2", &Installed::Aur).unwrap().command.as_deref(),
            Some("yay -S kstudio-bin")
        );
        assert_eq!(
            read(&r, "0.5.2", &Installed::Package("deb"))
                .unwrap()
                .download
                .as_deref(),
            Some("https://x/linux.deb")
        );
        assert_eq!(
            read(&r, "0.5.2", &Installed::Tarball)
                .unwrap()
                .download
                .as_deref(),
            Some("https://x/linux.tgz")
        );
        if cfg!(target_os = "macos") {
            assert_eq!(
                read(&r, "0.5.2", &Installed::App)
                    .unwrap()
                    .download
                    .as_deref(),
                Some("https://x/macos.dmg")
            );
        }
        if cfg!(windows) {
            assert_eq!(
                read(&r, "0.5.2", &Installed::App)
                    .unwrap()
                    .download
                    .as_deref(),
                Some("https://x/windows.exe")
            );
        }
    }

    #[test]
    fn cache_is_fresh_for_twelve_hours() {
        let now = 1_000_000;
        let c = Cache {
            etag: Some("\"abc\"".into()),
            release: Some(release()),
            fetched_at: now - 60,
        };
        assert!(c.fresh(now) && c.usable(now));
        let old = Cache {
            fetched_at: now - TTL - 1,
            ..c
        };
        assert!(!old.fresh(now) && old.usable(now), "过期但仍可回退");
        assert!(!Cache { fetched_at: now - STALE - 1, ..old }.usable(now));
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
        std::fs::create_dir_all(root.join("var/lib/pacman/local/kstudio-0.5.2-1")).unwrap();
        assert_eq!(linux_package(&root), Installed::Package("pkg.tar.zst"));
        std::fs::create_dir_all(root.join("var/lib/pacman/local/kstudio-bin-0.5.2-1")).unwrap();
        assert_eq!(linux_package(&root), Installed::Aur);
        let _ = std::fs::remove_dir_all(&root);
    }

    /// 手动跑（会真实访问 GitHub）：
    ///   cargo test --bin kstudio live_check -- --ignored --nocapture
    /// 验证发布仓库、tag 前缀、附件匹配和 ETag 缓存整条链路。
    #[test]
    #[ignore = "hits the GitHub API"]
    fn live_check() {
        let rt = tokio::runtime::Runtime::new().unwrap();
        let first = rt.block_on(check_force()).expect("第一次检查应成功");
        let path = cache_path().expect("应有缓存目录");
        let cache = load_cache(&path).expect("应写出缓存");
        let rel = cache.release.as_ref().expect("应挑出 kstudio release");
        let tag = rel["tag_name"].as_str().unwrap();
        let etag = cache.etag.as_deref().unwrap_or("<无>");
        println!("release tag = {tag}, etag = {etag}");
        assert!(version_of(tag).is_some(), "tag 不是 kstudio-v…: {tag}");
        assert!(cache.etag.is_some(), "响应应带 ETag");

        let update = read(rel, "0.0.0", &Installed::App).expect("旧版本应提示更新");
        println!("page = {}, download = {:?}", update.page, update.download);
        assert!(update.page.contains("kense-labs/kense"));
        if cfg!(target_os = "macos") {
            assert!(
                update.download.as_deref().is_some_and(|u| u.ends_with(".dmg")),
                "应匹配到本机架构的 DMG"
            );
        }

        // 第二次带 ETag 请求，GitHub 返回 304，结果不变且缓存被刷新。
        let before = cache.fetched_at;
        let second = rt.block_on(check_force()).expect("第二次检查应成功");
        assert_eq!(first, second);
        assert!(load_cache(&path).unwrap().fetched_at >= before);
    }

    /// 只回 304 的本地 GitHub 替身：记录请求次数与 If-None-Match，
    /// 用来证明「TTL 内零请求」和「手动检查确实发了请求」。
    struct Mock304 {
        url: String,
        hits: Arc<AtomicUsize>,
        etags: Arc<Mutex<Vec<String>>>,
        stop: Arc<AtomicBool>,
        thread: Option<std::thread::JoinHandle<()>>,
    }

    impl Mock304 {
        fn start() -> Self {
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            listener.set_nonblocking(true).unwrap();
            let url = format!("http://{}/releases", listener.local_addr().unwrap());
            let hits = Arc::new(AtomicUsize::new(0));
            let etags = Arc::new(Mutex::new(Vec::<String>::new()));
            let stop = Arc::new(AtomicBool::new(false));
            let (h, e, s) = (hits.clone(), etags.clone(), stop.clone());
            let thread = std::thread::spawn(move || {
                let deadline = Instant::now() + Duration::from_secs(10);
                while !s.load(Ordering::SeqCst) && Instant::now() < deadline {
                    match listener.accept() {
                        Ok((mut stream, _)) => {
                            if let Ok(clone) = stream.try_clone() {
                                clone.set_read_timeout(Some(Duration::from_secs(2))).ok();
                                let mut reader = BufReader::new(clone);
                                loop {
                                    let mut line = String::new();
                                    match reader.read_line(&mut line) {
                                        Ok(0) => break,
                                        Ok(_) if line.trim().is_empty() => break,
                                        Ok(_) => {
                                            if let Some((name, value)) = line.split_once(':') {
                                                let name = name.trim();
                                                if name.eq_ignore_ascii_case("if-none-match") {
                                                    e.lock()
                                                        .unwrap()
                                                        .push(value.trim().to_string());
                                                }
                                            }
                                        }
                                        Err(err)
                                            if err.kind() == std::io::ErrorKind::Interrupted =>
                                        {
                                            continue;
                                        }
                                        Err(_) => break,
                                    }
                                }
                            }
                            h.fetch_add(1, Ordering::SeqCst);
                            let _ = stream.write_all(
                                b"HTTP/1.1 304 Not Modified\r\nETag: \"mock\"\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                            );
                        }
                        Err(err) if err.kind() == std::io::ErrorKind::WouldBlock => {
                            std::thread::sleep(Duration::from_millis(5));
                        }
                        Err(_) => break,
                    }
                }
            });
            Self {
                url,
                hits,
                etags,
                stop,
                thread: Some(thread),
            }
        }
    }

    impl Drop for Mock304 {
        fn drop(&mut self) {
            self.stop.store(true, Ordering::SeqCst);
            if let Some(t) = self.thread.take() {
                let _ = t.join();
            }
        }
    }

    fn test_dir(name: &str) -> PathBuf {
        let dir =
            std::env::temp_dir().join(format!("kstudio-update-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn ttl_skips_the_network_and_force_sends_etag() {
        let rt = tokio::runtime::Runtime::new().unwrap();
        let dir = test_dir("ttl");
        let cache = dir.join("update.json");
        let now = now_secs();
        save_cache(
            &cache,
            &Cache {
                etag: Some("\"cached\"".into()),
                release: Some(release()),
                fetched_at: now,
            },
        );
        let mock = Mock304::start();
        let ep = Endpoint {
            url: mock.url.clone(),
            cache: Some(cache.clone()),
        };

        let first = rt.block_on(look_up_at(&ep, false)).unwrap();
        assert!(first.is_some());
        assert_eq!(mock.hits.load(Ordering::SeqCst), 0, "TTL 内不应发请求");

        let second = rt.block_on(look_up_at(&ep, true)).unwrap();
        assert_eq!(first, second, "304 之后结果不变");
        assert_eq!(mock.hits.load(Ordering::SeqCst), 1, "手动检查应发一次请求");
        assert_eq!(*mock.etags.lock().unwrap(), vec!["\"cached\"".to_string()]);
        assert!(
            load_cache(&cache).unwrap().fetched_at >= now,
            "304 刷新缓存时间戳"
        );
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn offline_falls_back_to_a_usable_cache() {
        let rt = tokio::runtime::Runtime::new().unwrap();
        let dir = test_dir("offline");
        let cache = dir.join("update.json");
        save_cache(
            &cache,
            &Cache {
                etag: None,
                release: Some(release()),
                fetched_at: now_secs() - TTL - 60,
            },
        );
        // 端口 1 没有监听者：一次真实的连接失败，不是伪造的错误分支。
        let ep = Endpoint {
            url: "http://127.0.0.1:1/releases".into(),
            cache: Some(cache),
        };
        assert!(
            rt.block_on(look_up_at(&ep, false)).unwrap().is_some(),
            "断网时应回退到 7 天内的缓存"
        );

        let empty = Endpoint {
            url: ep.url.clone(),
            cache: Some(dir.join("missing.json")),
        };
        let err = rt.block_on(look_up_at(&empty, false)).unwrap_err();
        assert!(err.contains("无法连接 GitHub"), "{err}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    #[cfg(debug_assertions)]
    fn only_a_local_mock_can_override_the_endpoint() {
        assert_eq!(
            local_override(Some("http://127.0.0.1:1234/releases".into())).as_deref(),
            Some("http://127.0.0.1:1234/releases")
        );
        assert_eq!(
            local_override(Some("http://localhost:9/x".into())).as_deref(),
            Some("http://localhost:9/x")
        );
        assert_eq!(local_override(Some("https://evil.example/x".into())), None);
        assert_eq!(local_override(None), None);
    }
}
