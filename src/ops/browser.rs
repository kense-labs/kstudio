//! Launch the companion Electrobun browser (separate process; never embed WebView).

use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::Mutex;

use tokio::process::Command;

/// Last launch error or status for the ActivityBar page.
#[derive(Clone, Debug, Default)]
pub struct BrowserStatus {
    pub binary: Option<PathBuf>,
    pub last_error: Option<String>,
    pub last_url: Option<String>,
    pub recent: Vec<String>,
    /// Child PIDs we spawned that still appear alive.
    pub running_pids: Vec<u32>,
}

static STATUS: Mutex<BrowserStatus> = Mutex::new(BrowserStatus {
    binary: None,
    last_error: None,
    last_url: None,
    recent: Vec::new(),
    running_pids: Vec::new(),
});

const RECENT_MAX: usize = 12;

fn recent_path() -> Option<PathBuf> {
    let home = std::env::var_os("HOME")?;
    Some(PathBuf::from(home).join(".config/kstudio/browser-recent.json"))
}

fn load_recent_disk() -> Vec<String> {
    let Some(path) = recent_path() else {
        return Vec::new();
    };
    let Ok(bytes) = std::fs::read(path) else {
        return Vec::new();
    };
    serde_json::from_slice::<Vec<String>>(&bytes).unwrap_or_default()
}

fn save_recent_disk(recent: &[String]) {
    let Some(path) = recent_path() else {
        return;
    };
    if let Some(parent) = path.parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    if let Ok(bytes) = serde_json::to_vec_pretty(recent) {
        let _ = std::fs::write(path, bytes);
    }
}

/// Normalize a user-entered URL for a general-purpose browser.
/// Rejects empty input and dangerous schemes (`javascript:`, `data:`, …).
pub fn normalize_url(raw: &str) -> Result<String, String> {
    let value = raw.trim();
    if value.is_empty() {
        return Err("请输入网址".into());
    }
    let with_scheme = if looks_like_scheme(value) {
        value.to_string()
    } else {
        format!("https://{value}")
    };
    let parsed = url_parse(&with_scheme).ok_or_else(|| "网址无效".to_string())?;
    let scheme = parsed.scheme.to_ascii_lowercase();
    match scheme.as_str() {
        "http" | "https" | "about" => Ok(parsed.href),
        "javascript" | "data" | "vbscript" | "file" => {
            Err(format!("不允许的协议：{scheme}"))
        }
        other => Err(format!("不支持的协议：{other}")),
    }
}

fn looks_like_scheme(value: &str) -> bool {
    let bytes = value.as_bytes();
    if bytes.is_empty() || !bytes[0].is_ascii_alphabetic() {
        return false;
    }
    let mut i = 1;
    while i < bytes.len() {
        let b = bytes[i];
        if b == b':' {
            return true;
        }
        if !(b.is_ascii_alphanumeric() || b == b'+' || b == b'.' || b == b'-') {
            return false;
        }
        i += 1;
    }
    false
}

struct ParsedUrl {
    scheme: String,
    href: String,
}

/// Minimal URL parse without adding a `url` crate dependency: scheme + rest.
fn url_parse(value: &str) -> Option<ParsedUrl> {
    let (scheme, rest) = value.split_once(':')?;
    if scheme.is_empty() {
        return None;
    }
    if scheme.eq_ignore_ascii_case("http") || scheme.eq_ignore_ascii_case("https") {
        if !rest.starts_with("//") {
            return None;
        }
        let after = &rest[2..];
        if after.is_empty() || after.starts_with('/') {
            return None;
        }
    }
    Some(ParsedUrl {
        scheme: scheme.to_string(),
        href: value.to_string(),
    })
}

/// Resolve the companion browser launcher / `.app` / executable.
pub fn resolve_binary() -> Option<PathBuf> {
    if let Ok(path) = std::env::var("KSTUDIO_BROWSER_BIN") {
        let p = PathBuf::from(path.trim());
        if !path.trim().is_empty() && path_exists(&p) {
            return Some(p);
        }
    }

    let mut candidates: Vec<PathBuf> = Vec::new();
    // Bundled next to the running binary: KStudio.app/Contents/Resources/browser/
    if let Some(bundled) = bundled_browser_candidates() {
        candidates.extend(bundled);
    }
    if let Some(root) = repo_root() {
        let build = root.join("browser/build");
        push_build_candidates(&build, &mut candidates);
    }
    // cwd-relative when running from the repo
    push_build_candidates(Path::new("browser/build"), &mut candidates);
    candidates.push(PathBuf::from("/Applications/KStudio Browser.app"));
    candidates.push(PathBuf::from("/Applications/KStudio Browser-dev.app"));

    candidates.into_iter().find(|p| path_exists(p))
}

fn bundled_browser_candidates() -> Option<Vec<PathBuf>> {
    let exe = std::env::current_exe().ok()?;
    let macos = exe.parent()?;
    let resources = macos.parent()?.join("Resources/browser");
    Some(list_browser_apps_in(&resources))
}

/// List `KStudio Browser*.app` (or files) under a Resources/browser directory.
/// Prefers non-`-dev` names when both exist.
fn list_browser_apps_in(dir: &Path) -> Vec<PathBuf> {
    let mut out = Vec::new();
    let Ok(entries) = std::fs::read_dir(dir) else {
        return out;
    };
    for entry in entries.filter_map(|e| e.ok()) {
        let path = entry.path();
        let name = path.file_name().and_then(|n| n.to_str()).unwrap_or("");
        if name.starts_with("KStudio Browser") && path_exists(&path) {
            out.push(path);
        }
    }
    out.sort_by(|a, b| {
        let a_dev = a.to_string_lossy().contains("-dev");
        let b_dev = b.to_string_lossy().contains("-dev");
        a_dev.cmp(&b_dev).then(a.cmp(b))
    });
    out
}

fn push_build_candidates(build: &Path, out: &mut Vec<PathBuf>) {
    let Ok(entries) = std::fs::read_dir(build) else {
        return;
    };
    let mut dirs: Vec<PathBuf> = entries
        .filter_map(|e| e.ok())
        .map(|e| e.path())
        .filter(|p| p.is_dir())
        .collect();
    // Prefer stable over dev when both exist: sort so "stable" / without "-dev" first.
    dirs.sort_by(|a, b| {
        let a_dev = a.to_string_lossy().contains("dev");
        let b_dev = b.to_string_lossy().contains("dev");
        b_dev.cmp(&a_dev).then(a.cmp(b))
    });
    for dir in dirs {
        if let Ok(inner) = std::fs::read_dir(&dir) {
            for entry in inner.filter_map(|e| e.ok()) {
                let path = entry.path();
                let name = path.file_name().and_then(|n| n.to_str()).unwrap_or("");
                if name.starts_with("KStudio Browser") {
                    out.push(path);
                }
            }
        }
        // Also accept a bare launcher next to the app bundle.
        let launcher = dir.join("launcher");
        if launcher.is_file() {
            out.push(launcher);
        }
    }
}

fn repo_root() -> Option<PathBuf> {
    let mut dir = std::env::current_exe().ok()?.parent()?.to_path_buf();
    for _ in 0..6 {
        if dir.join("browser/electrobun.config.ts").is_file() {
            return Some(dir);
        }
        if !dir.pop() {
            break;
        }
    }
    let cwd = std::env::current_dir().ok()?;
    if cwd.join("browser/electrobun.config.ts").is_file() {
        return Some(cwd);
    }
    if cwd
        .parent()
        .map(|p| p.join("browser/electrobun.config.ts").is_file())
        .unwrap_or(false)
    {
        return cwd.parent().map(|p| p.to_path_buf());
    }
    None
}

fn path_exists(path: &Path) -> bool {
    path.exists()
}

pub fn status() -> BrowserStatus {
    let mut st = STATUS.lock().unwrap_or_else(|e| e.into_inner());
    st.binary = resolve_binary();
    st.running_pids.retain(|pid| process_alive(*pid));
    if st.recent.is_empty() {
        st.recent = load_recent_disk();
    }
    st.clone()
}

fn process_alive(pid: u32) -> bool {
    #[cfg(unix)]
    {
        // Signal 0: existence check.
        unsafe { libc::kill(pid as i32, 0) == 0 }
    }
    #[cfg(not(unix))]
    {
        let _ = pid;
        false
    }
}

fn remember_opened(binary: PathBuf, url: String, pid: Option<u32>) {
    let mut st = STATUS.lock().unwrap_or_else(|e| e.into_inner());
    st.binary = Some(binary);
    st.last_error = None;
    st.last_url = Some(url.clone());
    st.recent.retain(|u| u != &url);
    st.recent.insert(0, url);
    st.recent.truncate(RECENT_MAX);
    save_recent_disk(&st.recent);
    if let Some(pid) = pid {
        st.running_pids.push(pid);
    }
}

/// Open `url` in a new Electrobun browser window.
pub async fn open_url(url: &str) -> Result<(), String> {
    let url = normalize_url(url)?;
    let binary = resolve_binary().ok_or_else(|| {
        "未找到 KStudio Browser。请使用随 KStudio.app 打包的 companion，或在 browser/ 下构建，或设置 KSTUDIO_BROWSER_BIN。"
            .to_string()
    })?;

    let child = spawn_browser(&binary, &url).await?;
    let pid = child.id();
    remember_opened(binary, url, pid);
    // Detach: don't await exit; drop the Child handle after spawn.
    std::mem::forget(child);
    Ok(())
}

/// Prefer the companion browser when it resolves; otherwise the system browser.
/// Sync entry for menu / ports deep links (http/https/about only).
pub fn open_prefer_companion(url: &str) {
    let Ok(normalized) = normalize_url(url) else {
        crate::util::open_url(url);
        return;
    };
    let Some(binary) = resolve_binary() else {
        crate::util::open_url(&normalized);
        return;
    };
    match spawn_browser_sync(&binary, &normalized) {
        Ok(pid) => remember_opened(binary, normalized, pid),
        Err(err) => {
            remember_error(err);
            crate::util::open_url(&normalized);
        }
    }
}

fn spawn_browser_sync(binary: &Path, url: &str) -> Result<Option<u32>, String> {
    let mut cmd = if cfg!(target_os = "macos")
        && binary.extension().and_then(|e| e.to_str()) == Some("app")
    {
        let mut c = std::process::Command::new("/usr/bin/open");
        c.arg("-n").arg("-a").arg(binary).arg("--args").arg("--url").arg(url);
        c
    } else if cfg!(target_os = "macos") {
        if let Some(app) = binary
            .ancestors()
            .find(|p| p.extension().and_then(|e| e.to_str()) == Some("app"))
        {
            let mut c = std::process::Command::new("/usr/bin/open");
            c.arg("-n").arg("-a").arg(app).arg("--args").arg("--url").arg(url);
            c
        } else {
            let mut c = std::process::Command::new(binary);
            c.arg("--url").arg(url);
            c
        }
    } else {
        let mut c = std::process::Command::new(binary);
        c.arg("--url").arg(url);
        c
    };
    cmd.stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null());
    let child = cmd
        .spawn()
        .map_err(|e| format!("无法启动浏览器（{}）：{e}", binary.display()))?;
    let pid = child.id();
    std::mem::forget(child);
    Ok(Some(pid))
}

async fn spawn_browser(binary: &Path, url: &str) -> Result<tokio::process::Child, String> {
    let mut cmd = if cfg!(target_os = "macos") && binary.extension().and_then(|e| e.to_str()) == Some("app")
    {
        // `open -n -a App --args --url …` starts a fresh instance with argv.
        let mut c = Command::new("/usr/bin/open");
        c.arg("-n").arg("-a").arg(binary).arg("--args").arg("--url").arg(url);
        c
    } else if cfg!(target_os = "macos") {
        // Prefer launching via open when we have an .app next to a launcher path.
        if let Some(app) = binary
            .ancestors()
            .find(|p| p.extension().and_then(|e| e.to_str()) == Some("app"))
        {
            let mut c = Command::new("/usr/bin/open");
            c.arg("-n").arg("-a").arg(app).arg("--args").arg("--url").arg(url);
            c
        } else {
            let mut c = Command::new(binary);
            c.arg("--url").arg(url);
            c
        }
    } else {
        let mut c = Command::new(binary);
        c.arg("--url").arg(url);
        c
    };

    cmd.stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .kill_on_drop(false);

    cmd.spawn()
        .map_err(|e| format!("无法启动浏览器（{}）：{e}", binary.display()))
}

pub fn remember_error(err: String) {
    let mut st = STATUS.lock().unwrap_or_else(|e| e.into_inner());
    st.last_error = Some(err);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn https_is_added_for_bare_hosts() {
        assert_eq!(
            normalize_url("example.com").unwrap(),
            "https://example.com"
        );
    }

    #[test]
    fn javascript_is_rejected() {
        assert!(normalize_url("javascript:alert(1)").is_err());
        assert!(normalize_url("data:text/html,hi").is_err());
        assert!(normalize_url("file:///etc/passwd").is_err());
    }

    #[test]
    fn http_urls_pass() {
        assert_eq!(
            normalize_url("http://localhost:3000/x").unwrap(),
            "http://localhost:3000/x"
        );
    }

    #[test]
    fn empty_is_rejected() {
        assert!(normalize_url("  ").is_err());
    }

    #[test]
    fn resolve_honors_env_override() {
        let dir = std::env::temp_dir().join(format!(
            "kstudio-browser-bin-{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let fake = dir.join("fake-browser");
        std::fs::write(&fake, b"ok").unwrap();
        // SAFETY: test-only env mutation; single-threaded test process.
        unsafe { std::env::set_var("KSTUDIO_BROWSER_BIN", &fake) };
        let got = resolve_binary();
        unsafe { std::env::remove_var("KSTUDIO_BROWSER_BIN") };
        assert_eq!(got.as_deref(), Some(fake.as_path()));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn bundled_resources_prefer_stable_over_dev() {
        let dir = std::env::temp_dir().join(format!(
            "kstudio-browser-res-{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let stable = dir.join("KStudio Browser.app");
        let dev = dir.join("KStudio Browser-dev.app");
        std::fs::create_dir_all(&stable).unwrap();
        std::fs::create_dir_all(&dev).unwrap();
        let listed = list_browser_apps_in(&dir);
        assert_eq!(listed.first().map(|p| p.as_path()), Some(stable.as_path()));
        assert_eq!(listed.len(), 2);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
