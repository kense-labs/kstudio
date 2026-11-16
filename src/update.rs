//! Product-scoped update discovery. Network, cache provenance and installability stay distinct.
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

#[cfg(target_os = "macos")]
pub mod install;
#[cfg(target_os = "macos")]
pub mod macos;

pub mod download;

pub const RELEASES: &str = "https://api.github.com/repos/kense-labs/kense/releases?per_page=100";
/// Read-only build/release identity; runs before configuration or Engine initialization.
pub fn contract() -> Value {
    let version = env!("CARGO_PKG_VERSION");
    let platforms = [
        ("macos", "aarch64"),
        ("macos", "x86_64"),
        ("linux", "aarch64"),
        ("linux", "x86_64"),
        ("windows", "aarch64"),
        ("windows", "x86_64"),
    ];
    serde_json::json!({"product":"kstudio","version":version,"build":option_env!("KSTUDIO_BUILD").unwrap_or(version),
        "repository":"kense-labs/kense","tag":format!("kstudio-v{version}"),"releases":RELEASES,
        "bundle_id":"com.kense.kstudio","platform":std::env::consts::OS,"arch":std::env::consts::ARCH,
        "assets":platforms.iter().filter_map(|(os,arch)|asset_name(version,os,arch)).collect::<Vec<_>>(),
        "source_sha256":option_env!("KSTUDIO_SOURCE_SHA256"),
        "fixture_build":cfg!(debug_assertions) && option_env!("KSTUDIO_UPDATER_FIXTURE_ROOT").is_some(),
        "install_protocols":[1],"native_updater":cfg!(all(target_os="macos",feature="gui"))})
}
const PAGE: &str = "https://github.com/kense-labs/kense/releases";
pub const TTL: u64 = 12 * 3600;
const STALE: u64 = 7 * 24 * 3600;
const MAX_PAGES: usize = 4;
const MAX_RESPONSE: usize = 8 * 1024 * 1024;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Asset {
    pub name: String,
    pub url: String,
    pub size: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Update {
    pub version: String,
    pub page: String,
    pub download: Option<String>,
    pub command: Option<String>,
    pub asset: Option<Asset>,
    pub checksum: Option<Asset>,
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Verdict {
    Available,
    Current,
    NoRelease,
    MissingAsset,
    MissingChecksum,
    Unconfirmed,
}
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Source {
    Network,
    NotModified,
    Cache,
    Fallback,
}
impl Source {
    pub fn label(self) -> &'static str {
        match self {
            Self::Network => "在线检查",
            Self::NotModified => "在线确认缓存",
            Self::Cache => "有效缓存",
            Self::Fallback => "断网历史记录",
        }
    }
}
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct CheckReport {
    pub update: Option<Update>,
    pub verdict: Verdict,
    pub source: Source,
    pub checked_at: u64,
    pub attempted_at: u64,
    pub stale: bool,
    pub complete: bool,
    pub warning: Option<String>,
}
impl CheckReport {
    pub fn failed_attempt(&mut self, error: &str) {
        self.verdict = Verdict::Unconfirmed;
        self.source = Source::Fallback;
        self.stale = true;
        self.attempted_at = now_secs();
        self.warning = Some(format!("最近检查失败，当前显示历史记录：{error}"));
    }
    pub fn message(&self) -> String {
        let message = match self.verdict {
            Verdict::Available => format!(
                "KStudio {} 已发布",
                self.update
                    .as_ref()
                    .map(|u| u.version.as_str())
                    .unwrap_or("")
            ),
            Verdict::Current => format!("已核实当前版本 {} 无更新", env!("CARGO_PKG_VERSION")),
            Verdict::NoRelease => "未找到正式发行版本，尚无法确认更新".into(),
            Verdict::MissingAsset => "发现新版本，但没有适用于此系统和架构的安装包".into(),
            Verdict::MissingChecksum => "发现新版本，但缺少可用校验文件，不能在应用内安装".into(),
            Verdict::Unconfirmed => "尚无法核实当前是否有更新".into(),
        };
        match &self.warning {
            Some(w) => format!("{message}；{w}"),
            None => message,
        }
    }
}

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
#[cfg(debug_assertions)]
fn releases_url() -> String {
    local_override(std::env::var("KSTUDIO_UPDATE_URL").ok()).unwrap_or_else(|| RELEASES.into())
}
#[cfg(debug_assertions)]
fn local_override(value: Option<String>) -> Option<String> {
    value.filter(|url| is_local(url))
}
#[cfg(not(debug_assertions))]
fn releases_url() -> String {
    RELEASES.into()
}

pub async fn check() -> Result<CheckReport, String> {
    look_up_at(&endpoint(), false).await
}

#[derive(Clone, Serialize, Deserialize, Default)]
struct Cache {
    etag: Option<String>,
    release: Option<Value>,
    fetched_at: u64,
    #[serde(default)]
    complete: bool,
    #[serde(default)]
    last_error: Option<String>,
}
impl Cache {
    fn fresh(&self, now: u64) -> bool {
        self.complete
            && self.last_error.is_none()
            && self.fetched_at > 0
            && self.fetched_at <= now
            && now - self.fetched_at < TTL
    }
    fn usable(&self, now: u64) -> bool {
        self.release.is_some()
            && self.fetched_at > 0
            && self.fetched_at <= now
            && now - self.fetched_at < STALE
    }
    fn report(
        &self,
        current: &str,
        how: &Installed,
        source: Source,
        warning: Option<String>,
    ) -> CheckReport {
        let update = self.release.as_ref().and_then(|r| read(r, current, how));
        let stale = source == Source::Fallback;
        let verdict = if stale || !self.complete {
            Verdict::Unconfirmed
        } else if let Some(u) = &update {
            if u.command.is_some() {
                Verdict::Available
            } else if u.asset.is_none() {
                Verdict::MissingAsset
            } else if u.checksum.is_none() {
                Verdict::MissingChecksum
            } else {
                Verdict::Available
            }
        } else if self.release.is_some() {
            Verdict::Current
        } else {
            Verdict::NoRelease
        };
        CheckReport {
            update,
            verdict,
            source,
            checked_at: self.fetched_at,
            attempted_at: now_secs(),
            stale,
            complete: self.complete,
            warning,
        }
    }
}

pub(super) fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}
#[cfg(debug_assertions)]
fn cache_path() -> Option<PathBuf> {
    std::env::var_os("KSTUDIO_UPDATE_CACHE")
        .map(PathBuf::from)
        .or_else(default_cache_path)
}
#[cfg(not(debug_assertions))]
fn cache_path() -> Option<PathBuf> {
    default_cache_path()
}
fn default_cache_path() -> Option<PathBuf> {
    std::env::var_os("KSTUDIO_HOME")
        .map(|p| PathBuf::from(p).join("cache/update.json"))
        .or_else(|| Some(dirs::cache_dir()?.join("kstudio/update.json")))
}
pub fn profile_cache(profile: &Path) -> PathBuf {
    if profile == crate::config::dir_from_env() {
        cache_path().unwrap_or_else(|| profile.join("cache/update.json"))
    } else {
        profile.join("cache/update.json")
    }
}
pub async fn check_profile(profile: &Path, force: bool) -> Result<CheckReport, String> {
    look_up_at(
        &Endpoint {
            url: releases_url(),
            cache: Some(profile_cache(profile)),
        },
        force,
    )
    .await
}
fn load_cache(path: &Path) -> Option<Cache> {
    use std::io::Read;
    let file = std::fs::File::open(path).ok()?;
    if file.metadata().ok()?.len() > MAX_RESPONSE as u64 {
        return None;
    }
    let mut bytes = Vec::new();
    file.take(MAX_RESPONSE as u64 + 1)
        .read_to_end(&mut bytes)
        .ok()?;
    if bytes.len() > MAX_RESPONSE {
        return None;
    }
    let cache: Cache = serde_json::from_slice(&bytes).ok()?;
    if cache.release.as_ref().is_some_and(|r| {
        version_of(r["tag_name"].as_str().unwrap_or("")).is_none()
            || !r["assets"].is_array()
            || r["draft"].as_bool() != Some(false)
            || r["prerelease"].as_bool() != Some(false)
    }) {
        return None;
    }
    Some(cache)
}
fn save_cache(path: &Path, cache: &Cache) {
    if let Ok(bytes) = serde_json::to_vec(cache) {
        let _ = crate::config::write_atomic(path, &bytes);
    }
}
pub(super) fn is_local(url: &str) -> bool {
    reqwest::Url::parse(url).ok().is_some_and(|u| {
        u.scheme() == "http"
            && matches!(u.host_str(), Some("127.0.0.1" | "localhost"))
            && u.port().is_some()
            && u.username().is_empty()
            && u.password().is_none()
    })
}
fn client(local: bool) -> Result<&'static reqwest::Client, String> {
    static CLIENT: OnceLock<Result<reqwest::Client, String>> = OnceLock::new();
    static LOCAL: OnceLock<Result<reqwest::Client, String>> = OnceLock::new();
    let build = |no_proxy: bool| {
        let mut builder = reqwest::Client::builder()
            .timeout(Duration::from_secs(10))
            .redirect(reqwest::redirect::Policy::none())
            .user_agent(concat!("kstudio/", env!("CARGO_PKG_VERSION")));
        if no_proxy {
            builder = builder.no_proxy();
        }
        builder
            .build()
            .map_err(|e| format!("无法初始化更新HTTP客户端：{e}"))
    };
    let value = if local {
        LOCAL.get_or_init(|| build(true))
    } else {
        CLIENT.get_or_init(|| build(false))
    };
    value.as_ref().map_err(Clone::clone)
}
async fn bounded_json(mut reply: reqwest::Response) -> Result<Value, String> {
    if reply
        .content_length()
        .is_some_and(|n| n > MAX_RESPONSE as u64)
    {
        return Err("GitHub 响应过大".into());
    }
    let mut bytes = Vec::new();
    while let Some(chunk) = reply
        .chunk()
        .await
        .map_err(|e| format!("读取 GitHub 响应失败：{e}"))?
    {
        if bytes.len() + chunk.len() > MAX_RESPONSE {
            return Err("GitHub 响应超过限制".into());
        }
        bytes.extend_from_slice(&chunk);
    }
    let value: Value =
        serde_json::from_slice(&bytes).map_err(|e| format!("无法解析 GitHub 的响应：{e}"))?;
    if value.as_array().is_none_or(|rows| {
        rows.iter().any(|r| {
            !r.is_object()
                || !r["tag_name"].is_string()
                || !r["assets"].is_array()
                || !r["draft"].is_boolean()
                || !r["prerelease"].is_boolean()
        })
    }) {
        return Err("GitHub 发行列表格式无效".into());
    }
    Ok(value)
}
fn cooldowns() -> &'static std::sync::Mutex<std::collections::HashMap<String, std::time::Instant>> {
    static WAIT: OnceLock<std::sync::Mutex<std::collections::HashMap<String, std::time::Instant>>> =
        OnceLock::new();
    WAIT.get_or_init(|| std::sync::Mutex::new(std::collections::HashMap::new()))
}
fn network_wait(url: &str) -> Duration {
    let Ok(url) = reqwest::Url::parse(url) else {
        return Duration::ZERO;
    };
    cooldowns()
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(&url.origin().ascii_serialization())
        .map(|at| at.saturating_duration_since(std::time::Instant::now()))
        .unwrap_or_default()
}
pub fn network_retry_delay() -> Duration {
    network_wait(&releases_url())
}
fn rate_delay(headers: &reqwest::header::HeaderMap) -> Option<Duration> {
    let retry = headers
        .get("retry-after")
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.parse::<u64>().ok());
    let reset = (headers
        .get("x-ratelimit-remaining")
        .and_then(|v| v.to_str().ok())
        == Some("0"))
    .then(|| {
        headers
            .get("x-ratelimit-reset")
            .and_then(|v| v.to_str().ok())
            .and_then(|v| v.parse::<u64>().ok())
            .map(|at| at.saturating_sub(now_secs()).max(1))
    })
    .flatten();
    retry
        .or(reset)
        .map(|n| Duration::from_secs(n.clamp(1, 21600)))
}
fn remember_cooldown(url: &str, delay: Duration) {
    if let Ok(url) = reqwest::Url::parse(url) {
        let now = std::time::Instant::now();
        let mut map = cooldowns().lock().unwrap_or_else(|e| e.into_inner());
        map.retain(|_, at| *at > now);
        if map.len() < 128 {
            map.insert(url.origin().ascii_serialization(), now + delay);
        }
    }
}
async fn fetch(ep: &Endpoint, cache: &Cache) -> Result<(Cache, Source), String> {
    let wait = network_wait(&ep.url);
    if !wait.is_zero() {
        return Err(format!(
            "GitHub暂时限制检查，请在约 {} 秒后重试",
            wait.as_secs() + 1
        ));
    }
    let mut chosen: Option<Value> = None;
    let mut etag = None;
    for page in 1..=MAX_PAGES {
        let mut url = reqwest::Url::parse(&ep.url).map_err(|e| e.to_string())?;
        if page > 1 {
            let query: Vec<_> = url
                .query_pairs()
                .filter(|(k, _)| k != "page")
                .map(|(k, v)| (k.into_owned(), v.into_owned()))
                .collect();
            url.set_query(None);
            url.query_pairs_mut()
                .extend_pairs(query)
                .append_pair("page", &page.to_string());
        }
        let mut request = client(is_local(&ep.url))?
            .get(url)
            .header("Accept", "application/vnd.github+json")
            .header("X-GitHub-Api-Version", "2022-11-28");
        if page == 1 && cache.complete {
            if let Some(e) = &cache.etag {
                request = request.header("If-None-Match", e);
            }
        }
        let reply = request
            .send()
            .await
            .map_err(|e| format!("无法连接 GitHub：{e}"))?;
        if reply.status() == reqwest::StatusCode::NOT_MODIFIED {
            if page != 1 || !cache.complete || cache.fetched_at == 0 {
                return Err("GitHub 返回304，但没有可验证的完整缓存".into());
            }
            return Ok((
                Cache {
                    etag: cache.etag.clone(),
                    release: cache.release.clone(),
                    fetched_at: now_secs(),
                    complete: true,
                    last_error: None,
                },
                Source::NotModified,
            ));
        }
        if !reply.status().is_success() {
            let retry = rate_delay(reply.headers());
            if let Some(delay) = retry {
                remember_cooldown(&ep.url, delay);
            }
            return Err(format!(
                "GitHub 返回了 {}{}",
                reply.status(),
                retry
                    .map(|d| format!("，请在 {} 秒后重试", d.as_secs()))
                    .unwrap_or_default()
            ));
        }
        if page == 1 {
            etag = reply
                .headers()
                .get("etag")
                .and_then(|v| v.to_str().ok())
                .map(str::to_owned);
        }
        let has_next = reply
            .headers()
            .get("link")
            .and_then(|v| v.to_str().ok())
            .is_some_and(|v| v.contains("rel=\"next\""));
        let list = bounded_json(reply).await?;
        if let Some(next) = pick(&list) {
            if chosen.as_ref().is_none_or(|old| {
                newer(
                    version_of(next["tag_name"].as_str().unwrap()).unwrap(),
                    version_of(old["tag_name"].as_str().unwrap()).unwrap(),
                )
            }) {
                chosen = Some(next);
            }
        }
        let more = has_next || list.as_array().is_some_and(|a| a.len() >= 100);
        if !more {
            return Ok((
                Cache {
                    etag: if page == 1 { etag } else { None },
                    release: chosen,
                    fetched_at: now_secs(),
                    complete: true,
                    last_error: None,
                },
                Source::Network,
            ));
        }
    }
    Ok((
        Cache {
            etag: None,
            release: chosen,
            fetched_at: now_secs(),
            complete: false,
            last_error: None,
        },
        Source::Network,
    ))
}
async fn look_up_at(ep: &Endpoint, force: bool) -> Result<CheckReport, String> {
    let mut cache = ep.cache.as_deref().and_then(load_cache).unwrap_or_default();
    let (how, current) = (how_installed(), env!("CARGO_PKG_VERSION"));
    if !force && cache.fresh(now_secs()) {
        return Ok(cache.report(current, &how, Source::Cache, None));
    }
    match fetch(ep, &cache).await {
        Ok((next, source)) => {
            if let Some(path) = ep.cache.as_deref() {
                save_cache(path, &next);
            }
            let warning = (!next.complete)
                .then(|| format!("已达到 {MAX_PAGES} 页查询上限，无法确认最新版本"));
            Ok(next.report(current, &how, source, warning))
        }
        Err(error) if cache.usable(now_secs()) => {
            cache.last_error = Some(error.chars().take(512).collect());
            if let Some(path) = ep.cache.as_deref() {
                save_cache(path, &cache);
            }
            Ok(cache.report(
                current,
                &how,
                Source::Fallback,
                Some(format!(
                    "最近检查失败，显示 {} 时的缓存：{error}",
                    cache.fetched_at
                )),
            ))
        }
        Err(error) => Err(error),
    }
}
fn pick(list: &Value) -> Option<Value> {
    list.as_array()?
        .iter()
        .filter(|r| {
            r["draft"].as_bool() != Some(true)
                && r["prerelease"].as_bool() != Some(true)
                && version_of(r["tag_name"].as_str().unwrap_or("")).is_some()
        })
        .max_by_key(|r| {
            semver::Version::parse(version_of(r["tag_name"].as_str().unwrap()).unwrap()).unwrap()
        })
        .cloned()
}
fn version_of(tag: &str) -> Option<&str> {
    let raw = tag.strip_prefix("kstudio-v")?;
    let parsed = semver::Version::parse(raw).ok()?;
    (parsed.pre.is_empty() && parsed.build.is_empty()).then_some(raw)
}
pub(super) fn newer(a: &str, b: &str) -> bool {
    match (semver::Version::parse(a), semver::Version::parse(b)) {
        (Ok(a), Ok(b)) => a > b && a.pre.is_empty(),
        _ => false,
    }
}
pub fn asset_name(version: &str, platform: &str, arch: &str) -> Option<String> {
    semver::Version::parse(version).ok()?;
    let suffix = match (platform, arch) {
        ("macos", "aarch64" | "arm64") => "macos-arm64.dmg",
        ("macos", "x86_64") => "macos-x86_64.dmg",
        ("windows", "aarch64" | "arm64") => "windows-arm64-setup.exe",
        ("windows", "x86_64") => "windows-x64-setup.exe",
        ("linux", "aarch64" | "arm64") => "linux-aarch64.tar.gz",
        ("linux", "x86_64") => "linux-x86_64.tar.gz",
        _ => return None,
    };
    Some(format!("kstudio-{version}-{suffix}"))
}
fn read(release: &Value, current: &str, how: &Installed) -> Option<Update> {
    let version = version_of(release["tag_name"].as_str()?)?.to_owned();
    if !newer(&version, current) {
        return None;
    }
    let page = format!("{PAGE}/tag/kstudio-v{version}");
    let os = if cfg!(target_os = "macos") {
        "macos"
    } else if cfg!(windows) {
        "windows"
    } else {
        "linux"
    };
    let name = match how {
        Installed::Package(ending) => asset_name(&version, "linux", std::env::consts::ARCH)
            .map(|s| s.trim_end_matches("tar.gz").to_owned() + ending),
        Installed::Tarball => asset_name(&version, "linux", std::env::consts::ARCH),
        Installed::AppImage => asset_name(&version, "linux", std::env::consts::ARCH)
            .map(|s| s.trim_end_matches("tar.gz").to_owned() + "AppImage"),
        Installed::App if cfg!(target_os = "linux") => None,
        _ => asset_name(&version, os, std::env::consts::ARCH),
    };
    let file = |name: &str| -> Option<Asset> {
        let matches = release["assets"]
            .as_array()?
            .iter()
            .filter(|a| a["name"].as_str() == Some(name))
            .collect::<Vec<_>>();
        if matches.len() != 1 {
            return None;
        }
        let a = matches[0];
        let url = a["browser_download_url"].as_str()?;
        if !trusted_asset_url(url, &version, name) {
            return None;
        }
        Some(Asset {
            name: name.to_owned(),
            url: url.to_owned(),
            size: a["size"]
                .as_u64()
                .filter(|n| *n > 0 && *n <= 1024 * 1024 * 1024)?,
        })
    };
    let asset = name.as_deref().and_then(file);
    let checksum = name
        .as_ref()
        .and_then(|name| file(&(name.clone() + ".sha256")))
        .or_else(|| file("SHA256SUMS.txt"));
    let command = match how {
        Installed::Homebrew => Some("brew upgrade --cask kstudio".into()),
        Installed::Aur => Some("yay -S kstudio-bin".into()),
        _ => None,
    };
    let download = if command.is_some() {
        None
    } else {
        asset.as_ref().map(|a| a.url.clone())
    };
    Some(Update {
        version,
        page,
        download,
        command,
        asset,
        checksum,
    })
}
pub(super) fn trusted_asset_url(url: &str, version: &str, name: &str) -> bool {
    if name.contains(['/', '\\']) || name.is_empty() {
        return false;
    }
    let official =
        format!("https://github.com/kense-labs/kense/releases/download/kstudio-v{version}/{name}");
    if url == official {
        return true;
    }
    #[cfg(debug_assertions)]
    if let Ok(ep) = std::env::var("KSTUDIO_UPDATE_URL") {
        if is_local(&ep) {
            if let (Ok(base), Ok(test)) = (reqwest::Url::parse(&ep), reqwest::Url::parse(url)) {
                return base.origin() == test.origin()
                    && test.path() == format!("/releases/download/kstudio-v{version}/{name}")
                    && test.query().is_none();
            }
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
    let path = exe.to_string_lossy();
    if path.contains("/Caskroom/kstudio/") {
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
        assert!(newer("0.5.3", "0.5.2") && newer("0.10.0", "0.9.9") && newer("1.0.0", "0.99.99"));
        assert!(
            !newer("0.5.2", "0.5.2") && !newer("0.5.1", "0.5.2") && !newer("0.6.0-rc.1", "0.6.0")
        );
    }

    #[test]
    fn parses_the_main_repo_tag() {
        assert_eq!(version_of("kstudio-v0.1.0"), Some("0.1.0"));
        assert_eq!(version_of("kstudio-v0.10.2-rc.1"), None);
        assert_eq!(version_of("v0.5.3"), None);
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
        assert_eq!(
            version_of(picked["tag_name"].as_str().unwrap()),
            Some("0.5.3")
        );
    }

    fn release() -> Value {
        let (mac, win, lin) = if cfg!(target_arch = "aarch64") {
            ("arm64", "arm64", "aarch64")
        } else {
            ("x86_64", "x64", "x86_64")
        };
        json!({
            "tag_name": "kstudio-v0.5.3",
            "draft":false,"prerelease":false,
            "html_url": "https://github.com/kense-labs/kense/releases/tag/kstudio-v0.5.3",
            "assets": [
                {"name": format!("kstudio-0.5.3-macos-{mac}.dmg"),
                 "size":4096, "browser_download_url": format!("https://github.com/kense-labs/kense/releases/download/kstudio-v0.5.3/kstudio-0.5.3-macos-{mac}.dmg")},
                {"name": format!("kstudio-0.5.3-windows-{win}-setup.exe"),
                 "size":4096, "browser_download_url": format!("https://github.com/kense-labs/kense/releases/download/kstudio-v0.5.3/kstudio-0.5.3-windows-{win}-setup.exe")},
                {"name": format!("kstudio-0.5.3-linux-{lin}.deb"),
                 "size":4096, "browser_download_url": format!("https://github.com/kense-labs/kense/releases/download/kstudio-v0.5.3/kstudio-0.5.3-linux-{lin}.deb")},
                {"name": format!("kstudio-0.5.3-linux-{lin}.tar.gz"),
                 "size":4096, "browser_download_url": format!("https://github.com/kense-labs/kense/releases/download/kstudio-v0.5.3/kstudio-0.5.3-linux-{lin}.tar.gz")},
            ],
        })
    }

    #[test]
    fn finds_the_asset_for_this_machine() {
        let r = release();
        assert_eq!(read(&r, "0.5.3", &Installed::App), None, "同一版本不提示");
        let brew = read(&r, "0.5.2", &Installed::Homebrew).unwrap();
        assert_eq!(
            (
                brew.version.as_str(),
                brew.command.as_deref(),
                brew.download
            ),
            ("0.5.3", Some("brew upgrade --cask kstudio"), None)
        );
        assert_eq!(
            read(&r, "0.5.2", &Installed::Aur)
                .unwrap()
                .command
                .as_deref(),
            Some("yay -S kstudio-bin")
        );
        assert_eq!(
            read(&r, "0.5.2", &Installed::Package("deb"))
                .unwrap()
                .download
                .as_deref(),
            r["assets"][2]["browser_download_url"].as_str()
        );
        assert_eq!(
            read(&r, "0.5.2", &Installed::Tarball)
                .unwrap()
                .download
                .as_deref(),
            r["assets"][3]["browser_download_url"].as_str()
        );
        if cfg!(target_os = "macos") {
            assert_eq!(
                read(&r, "0.5.2", &Installed::App)
                    .unwrap()
                    .download
                    .as_deref(),
                r["assets"][0]["browser_download_url"].as_str()
            );
        }
        if cfg!(windows) {
            assert_eq!(
                read(&r, "0.5.2", &Installed::App)
                    .unwrap()
                    .download
                    .as_deref(),
                r["assets"][1]["browser_download_url"].as_str()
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
            complete: true,
            last_error: None,
        };
        assert!(c.fresh(now) && c.usable(now));
        let old = Cache {
            fetched_at: now - TTL - 1,
            ..c
        };
        assert!(!old.fresh(now) && old.usable(now), "过期但仍可回退");
        assert!(
            !Cache {
                fetched_at: now - STALE - 1,
                ..old
            }
            .usable(now)
        );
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
        let first = rt
            .block_on(look_up_at(&endpoint(), true))
            .expect("第一次检查应成功");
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
                update
                    .download
                    .as_deref()
                    .is_some_and(|u| u.ends_with(".dmg")),
                "应匹配到本机架构的 DMG"
            );
        }

        // 第二次带 ETag 请求，GitHub 返回 304，结果不变且缓存被刷新。
        let before = cache.fetched_at;
        let second = rt
            .block_on(look_up_at(&endpoint(), true))
            .expect("第二次检查应成功");
        assert_eq!(first.update, second.update);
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
                            // macOS accept inherits O_NONBLOCK from the listener.
                            stream.set_nonblocking(false).unwrap();
                            let mut complete = false;
                            if let Ok(clone) = stream.try_clone() {
                                clone.set_read_timeout(Some(Duration::from_secs(10))).ok();
                                let mut reader = BufReader::new(clone);
                                loop {
                                    let mut line = String::new();
                                    match reader.read_line(&mut line) {
                                        Ok(0) => break,
                                        Ok(_) if line.trim().is_empty() => {
                                            complete = true;
                                            break;
                                        }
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
                            // Never report a 304 for an incomplete request under test-runner load.
                            if !complete {
                                continue;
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
    fn mock_update_server_waits_for_complete_request_headers() {
        use std::io::Read;
        let mock = Mock304::start();
        let address = mock
            .url
            .strip_prefix("http://")
            .unwrap()
            .strip_suffix("/releases")
            .unwrap();
        let mut stream = std::net::TcpStream::connect(address).unwrap();
        stream
            .write_all(b"GET /releases HTTP/1.1\r\nHost: localhost\r\n")
            .unwrap();
        // A loaded test process can connect before its client writes the remaining headers.
        std::thread::sleep(Duration::from_millis(2100));
        stream
            .write_all(b"If-None-Match: \"delayed\"\r\n\r\n")
            .unwrap();
        let mut response = String::new();
        stream.read_to_string(&mut response).unwrap();
        assert!(response.starts_with("HTTP/1.1 304"));
        assert_eq!(*mock.etags.lock().unwrap(), vec!["\"delayed\"".to_string()]);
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
                complete: true,
                last_error: None,
            },
        );
        let mock = Mock304::start();
        let ep = Endpoint {
            url: mock.url.clone(),
            cache: Some(cache.clone()),
        };

        let first = rt.block_on(look_up_at(&ep, false)).unwrap();
        assert!(first.update.is_some());
        assert_eq!(mock.hits.load(Ordering::SeqCst), 0, "TTL 内不应发请求");

        let second = rt.block_on(look_up_at(&ep, true)).unwrap();
        assert_eq!(first.update, second.update, "304 之后更新内容不变");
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
                complete: true,
                last_error: None,
            },
        );
        // 端口 1 没有监听者：一次真实的连接失败，不是伪造的错误分支。
        let ep = Endpoint {
            url: "http://127.0.0.1:1/releases".into(),
            cache: Some(cache),
        };
        assert!(
            rt.block_on(look_up_at(&ep, false))
                .unwrap()
                .update
                .is_some(),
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
    #[test]
    fn invalid_versions_and_ambiguous_platform_assets_are_not_installable() {
        for tag in [
            "v99.0.0",
            "kstudio-v1",
            "kstudio-v01.2.3",
            "kstudio-v9.0.x",
            "kstudio-v9999999999999999999999999.0.0",
            "kstudio-v9.0.0-rc.1",
            "kstudio-v9.0.0+other",
        ] {
            assert_eq!(version_of(tag), None, "{tag}");
        }
        assert!(!newer("garbage", "0.0.0"));
        assert_eq!(
            asset_name("0.5.3", "macos", "aarch64").as_deref(),
            Some("kstudio-0.5.3-macos-arm64.dmg")
        );
        assert_eq!(
            asset_name("0.5.3", "macos", "x86_64").as_deref(),
            Some("kstudio-0.5.3-macos-x86_64.dmg")
        );
        assert!(asset_name("0.5.3", "macos", "riscv64").is_none());
        if cfg!(target_os = "macos") {
            let mut r = release();
            let duplicate = r["assets"][0].clone();
            r["assets"].as_array_mut().unwrap().push(duplicate);
            assert!(read(&r, "0.0.0", &Installed::App).unwrap().asset.is_none());
            let mut r = release();
            r["assets"][0]["name"] = json!("wrong-0.5.3-macos-arm64.dmg");
            assert!(read(&r, "0.0.0", &Installed::App).unwrap().asset.is_none());
            let mut r = release();
            r["assets"][0]["browser_download_url"] = json!("https://evil.example/package.dmg");
            assert!(read(&r, "0.0.0", &Installed::App).unwrap().asset.is_none());
        }
    }
    #[test]
    fn stale_cache_never_claims_current_and_missing_integrity_has_a_distinct_verdict() {
        let c = Cache {
            etag: None,
            release: Some(release()),
            fetched_at: now_secs() - TTL - 1,
            complete: true,
            last_error: None,
        };
        let report = c.report(
            "99.0.0",
            &Installed::App,
            Source::Fallback,
            Some("断网".into()),
        );
        assert_eq!(report.verdict, Verdict::Unconfirmed);
        assert!(report.stale);
        assert!(!report.message().contains("已核实"));
        assert_eq!(
            c.report("99.0.0", &Installed::App, Source::Network, None)
                .verdict,
            Verdict::Current
        );
        if cfg!(target_os = "macos") {
            assert_eq!(
                c.report("0.0.0", &Installed::App, Source::Network, None)
                    .verdict,
                Verdict::MissingChecksum
            );
        }
        assert!(
            !Cache {
                fetched_at: now_secs() + 3600,
                ..c
            }
            .fresh(now_secs())
        );
    }
    #[test]
    fn failed_manual_check_cannot_turn_into_fresh_current_via_ttl_or_ui_history() {
        let rt = tokio::runtime::Runtime::new().unwrap();
        let dir = test_dir("failed-manual");
        let path = dir.join("update.json");
        let mut release = release();
        release["tag_name"] = json!(format!("kstudio-v{}", env!("CARGO_PKG_VERSION")));
        let cache = Cache {
            etag: None,
            release: Some(release),
            fetched_at: now_secs(),
            complete: true,
            last_error: None,
        };
        save_cache(&path, &cache);
        let ep = Endpoint {
            url: "http://127.0.0.1:1/releases".into(),
            cache: Some(path.clone()),
        };
        assert_eq!(
            rt.block_on(look_up_at(&ep, false)).unwrap().verdict,
            Verdict::Current
        );
        for force in [true, false] {
            let r = rt.block_on(look_up_at(&ep, force)).unwrap();
            assert!(r.stale);
            assert_eq!(r.verdict, Verdict::Unconfirmed);
        }
        let mut report = cache.report(
            env!("CARGO_PKG_VERSION"),
            &Installed::App,
            Source::Cache,
            None,
        );
        report.failed_attempt("unreachable");
        assert!(report.stale);
        assert_eq!(report.verdict, Verdict::Unconfirmed);
        assert!(!report.message().contains("已核实"));
        std::fs::remove_dir_all(dir).unwrap();
    }
    #[test]
    fn retry_after_honors_a_real_rate_response_and_prevents_a_second_request() {
        use std::io::Read;
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let thread = std::thread::spawn(move || {
            let (mut socket, _) = listener.accept().unwrap();
            let mut bytes = Vec::new();
            let mut byte = [0u8];
            while !bytes.ends_with(b"\r\n\r\n") {
                socket.read_exact(&mut byte).unwrap();
                bytes.push(byte[0]);
            }
            socket.write_all(b"HTTP/1.1 429 Too Many Requests\r\nRetry-After: 120\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").unwrap();
            listener.set_nonblocking(true).unwrap();
            std::thread::sleep(Duration::from_millis(100));
            assert!(listener.accept().is_err());
        });
        let ep = Endpoint {
            url: format!("http://{addr}/releases"),
            cache: None,
        };
        let rt = tokio::runtime::Runtime::new().unwrap();
        assert!(
            rt.block_on(look_up_at(&ep, true))
                .unwrap_err()
                .contains("429")
        );
        assert!(network_wait(&ep.url).as_secs() >= 119);
        assert!(
            rt.block_on(look_up_at(&ep, true))
                .unwrap_err()
                .contains("限制检查")
        );
        thread.join().unwrap();
    }
    #[test]
    fn a_304_without_a_complete_cache_is_not_a_success() {
        let rt = tokio::runtime::Runtime::new().unwrap();
        let mock = Mock304::start();
        let ep = Endpoint {
            url: mock.url.clone(),
            cache: None,
        };
        assert!(
            rt.block_on(look_up_at(&ep, true))
                .unwrap_err()
                .contains("304")
        );
    }
    #[test]
    fn product_pages_are_bounded_and_cannot_claim_latest_when_truncated() {
        use std::io::Read;
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let thread = std::thread::spawn(move || {
            let mut paths = Vec::new();
            for _ in 0..MAX_PAGES {
                let (mut stream, _) = listener.accept().unwrap();
                stream
                    .set_read_timeout(Some(Duration::from_secs(5)))
                    .unwrap();
                let mut bytes = Vec::new();
                let mut byte = [0];
                while !bytes.ends_with(b"\r\n\r\n") {
                    stream.read_exact(&mut byte).unwrap();
                    bytes.push(byte[0]);
                }
                paths.push(
                    String::from_utf8(bytes)
                        .unwrap()
                        .lines()
                        .next()
                        .unwrap()
                        .to_string(),
                );
                let body = "[]";
                write!(stream,"HTTP/1.1 200 OK\r\nContent-Length: {}\r\nLink: <https://evil.example/steal>; rel=\"next\"\r\nConnection: close\r\n\r\n{}",body.len(),body).unwrap();
            }
            paths
        });
        let ep = Endpoint {
            url: format!("http://{addr}/releases?per_page=100"),
            cache: None,
        };
        let rt = tokio::runtime::Runtime::new().unwrap();
        let report = rt.block_on(look_up_at(&ep, true)).unwrap();
        assert!(!report.complete);
        assert_eq!(report.verdict, Verdict::Unconfirmed);
        let paths = thread.join().unwrap();
        assert_eq!(paths.len(), MAX_PAGES);
        assert!(paths[1].contains("page=2"));
    }
}
