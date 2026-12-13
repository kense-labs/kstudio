//! Hybrid installation engine for KStudio: prefers bundled/local payload, falls back to the online
//! release feed (`darwin-<arch>.json` / `win32-<arch>.json` / `linux-<arch>.json`), verifies SHA-256,
//! extracts into a private staging directory, performs an atomic install with permission fallback,
//! and launches the installed application.

use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use anyhow::{Context, bail};
use serde_json::Value;
use sha2::{Digest, Sha256};

pub const DEFAULT_UPDATE_URL: &str = "https://github.com/kense-labs/kstudio/releases";
pub const LICENSE_URL: &str = "https://github.com/kense-labs/kstudio/blob/main/LICENSE.txt";
pub const PRIVACY_URL: &str = "https://github.com/kense-labs/kstudio/blob/main/README.md#privacy";

const CURL: &str = if cfg!(windows) { "curl" } else { "/usr/bin/curl" };
const PROGRESS_POLL: Duration = Duration::from_millis(80);

static STAGING_SEQ: AtomicU64 = AtomicU64::new(1);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Phase {
    Fetching,
    Downloading,
    Verifying,
    Installing,
    Launching,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Progress {
    pub phase: Phase,
    /// Percentage in `0..=100`.
    pub percent: u8,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FeedEntry {
    pub version: String,
    pub url: String,
    pub sha256hash: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum PayloadSource {
    LocalArchive(PathBuf),
    LocalBundle(PathBuf),
    OnlineFeed(String),
}

#[derive(Clone, Debug)]
pub struct InstallOptions {
    pub payload: Option<PathBuf>,
    pub feed_url: Option<String>,
    pub channel: String,
    pub install_dir: Option<PathBuf>,
    pub no_launch: bool,
    pub no_elevate: bool,
    pub expected_sha256: Option<String>,
}

impl Default for InstallOptions {
    fn default() -> Self {
        Self {
            payload: None,
            feed_url: None,
            channel: "latest".into(),
            install_dir: None,
            no_launch: false,
            no_elevate: false,
            expected_sha256: None,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct InstallResult {
    pub installed_path: PathBuf,
    pub launched: bool,
}

/// Target platform string matching KStudio's release feed naming (`darwin-arm64`, `win32-x64`, `linux-arm64`).
pub fn current_platform() -> &'static str {
    let os = if cfg!(target_os = "macos") {
        "darwin"
    } else if cfg!(target_os = "windows") {
        "win32"
    } else {
        "linux"
    };
    let arch = if cfg!(target_arch = "aarch64") { "arm64" } else { "x64" };
    match (os, arch) {
        ("darwin", "arm64") => "darwin-arm64",
        ("darwin", "x64") => "darwin-x64",
        ("win32", "arm64") => "win32-arm64",
        ("win32", "x64") => "win32-x64",
        ("linux", "arm64") => "linux-arm64",
        _ => "linux-x64",
    }
}

pub fn default_feed_url(update_url: &str, platform: &str, channel: &str) -> String {
    let base = update_url.trim_end_matches('/');
    match channel {
        "pre-release" | "prerelease" | "insider" => format!("{base}/download/pre-release/{platform}-prerelease.json"),
        _ => format!("{base}/latest/download/{platform}.json"),
    }
}

/// Resolves the hybrid payload source:
/// 1. Explicit `--payload` path (archive or bundle directory).
/// 2. Bundled/sibling offline payload (`Contents/Resources/payload.zip`, `Contents/Resources/KStudio.app`, or sibling `KStudio.zip`/`payload.zip`).
/// 3. Explicit `--feed` or default GitHub Releases feed JSON.
pub fn resolve_source(options: &InstallOptions, current_exe: Option<&Path>) -> anyhow::Result<PayloadSource> {
    if let Some(explicit) = &options.payload {
        return classify_local_payload(explicit);
    }
    if let Some(exe) = current_exe {
        for candidate in bundled_payload_candidates(exe) {
            if candidate.exists() {
                return classify_local_payload(&candidate);
            }
        }
    }
    let feed = options
        .feed_url
        .clone()
        .unwrap_or_else(|| default_feed_url(DEFAULT_UPDATE_URL, current_platform(), &options.channel));
    validate_remote_url(&feed)?;
    Ok(PayloadSource::OnlineFeed(feed))
}

fn classify_local_payload(path: &Path) -> anyhow::Result<PayloadSource> {
    if !path.exists() {
        bail!("Payload does not exist: {}", path.display());
    }
    if path.is_dir() {
        Ok(PayloadSource::LocalBundle(path.to_path_buf()))
    } else {
        Ok(PayloadSource::LocalArchive(path.to_path_buf()))
    }
}

pub fn bundled_payload_candidates(exe: &Path) -> Vec<PathBuf> {
    let mut out = Vec::new();
    if let Some(dir) = exe.parent() {
        // macOS .app bundle: <Installer>.app/Contents/MacOS/kstudio-installer -> Contents/Resources/
        if dir.ends_with("Contents/MacOS")
            && let Some(contents) = dir.parent()
        {
            let resources = contents.join("Resources");
            out.push(resources.join("KStudio.app"));
            out.push(resources.join("payload.zip"));
            out.push(resources.join("KStudio.zip"));
            // Also check beside the .app bundle (e.g. inside a DMG).
            if let Some(bundle_parent) = contents.parent().and_then(Path::parent) {
                out.push(bundle_parent.join(".KStudio.zip"));
                out.push(bundle_parent.join("KStudio.zip"));
            }
        }
        out.push(dir.join("payload.zip"));
        out.push(dir.join("KStudio.zip"));
    }
    out
}

pub fn validate_remote_url(raw: &str) -> anyhow::Result<url::Url> {
    let parsed = url::Url::parse(raw).with_context(|| format!("Invalid URL: {raw}"))?;
    let loopback = matches!(parsed.host_str(), Some("127.0.0.1" | "localhost" | "[::1]"));
    if parsed.scheme() != "https" && !(parsed.scheme() == "http" && loopback) {
        bail!("Download URL must use HTTPS: {parsed}");
    }
    Ok(parsed)
}

pub fn parse_feed(feed_url: &str, status: u16, body: &[u8]) -> anyhow::Result<FeedEntry> {
    if status != 200 {
        bail!("Release feed returned HTTP {status}");
    }
    let json: Value = serde_json::from_slice(body).context("Release feed is not valid JSON")?;
    let text = |key: &str| json[key].as_str().filter(|v| !v.is_empty());
    let raw_url = text("url").context("Release feed is missing download url")?;
    let sha256hash = text("sha256hash")
        .filter(|h| h.len() == 64 && h.bytes().all(|b| b.is_ascii_hexdigit()))
        .context("Release feed is missing a valid 64-char SHA-256 hash")?;
    let version = text("productVersion").or_else(|| text("name")).or_else(|| text("version")).unwrap_or("latest");
    let resolved = url::Url::parse(feed_url)?.join(raw_url)?;
    validate_remote_url(resolved.as_str())?;
    Ok(FeedEntry {
        version: version.to_string(),
        url: resolved.to_string(),
        sha256hash: sha256hash.to_ascii_lowercase(),
    })
}

pub fn fetch_feed(url: &str) -> anyhow::Result<(u16, Vec<u8>)> {
    let output = Command::new(CURL).args(["-sSL", "--max-time", "30", "-w", "\n%{http_code}", url]).output().context("Failed to execute curl")?;
    if !output.status.success() {
        bail!("{}", String::from_utf8_lossy(&output.stderr).trim());
    }
    let split = output.stdout.iter().rposition(|&b| b == b'\n').context("curl returned no HTTP status")?;
    let status = std::str::from_utf8(&output.stdout[split + 1..])?.trim().parse()?;
    Ok((status, output.stdout[..split].to_vec()))
}

pub fn content_length(headers: &str) -> Option<u64> {
    headers
        .lines()
        .filter_map(|line| line.split_once(':').filter(|(name, _)| name.eq_ignore_ascii_case("content-length")))
        .last()?
        .1
        .trim()
        .parse()
        .ok()
}

pub fn sha256_file(path: &Path) -> anyhow::Result<String> {
    let mut file = std::fs::File::open(path).with_context(|| format!("Opening {}", path.display()))?;
    let mut hasher = Sha256::new();
    let mut buf = vec![0u8; 1 << 18];
    loop {
        let n = file.read(&mut buf)?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    Ok(hasher.finalize().iter().map(|b| format!("{b:02x}")).collect())
}

pub fn verify_sha256(path: &Path, expected_hex: &str) -> anyhow::Result<()> {
    let actual = sha256_file(path)?;
    if !actual.eq_ignore_ascii_case(expected_hex) {
        bail!("SHA-256 mismatch: expected {}, got {actual}", expected_hex.to_ascii_lowercase());
    }
    Ok(())
}

pub fn default_install_dir() -> PathBuf {
    #[cfg(target_os = "macos")]
    {
        PathBuf::from("/Applications")
    }
    #[cfg(target_os = "windows")]
    {
        std::env::var_os("LOCALAPPDATA")
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from(r"C:\Program Files"))
            .join("Programs")
    }
    #[cfg(target_os = "linux")]
    {
        std::env::var_os("HOME")
            .map(|h| PathBuf::from(h).join(".local/opt"))
            .unwrap_or_else(|| PathBuf::from("/opt"))
    }
}

pub fn user_fallback_install_dir() -> Option<PathBuf> {
    #[cfg(target_os = "macos")]
    {
        std::env::var_os("HOME").map(|h| PathBuf::from(h).join("Applications"))
    }
    #[cfg(not(target_os = "macos"))]
    {
        None
    }
}

fn bundle_name() -> &'static str {
    if cfg!(target_os = "macos") { "KStudio.app" } else { "KStudio" }
}

/// Safe writability check via creating and removing a unique probe file (no OS FFI needed).
pub fn dir_is_writable(dir: &Path) -> bool {
    if !dir.is_dir() {
        return false;
    }
    let nonce = STAGING_SEQ.fetch_add(1, Ordering::Relaxed);
    let probe = dir.join(format!(".kstudio-write-probe-{}-{nonce}", std::process::id()));
    match std::fs::OpenOptions::new().write(true).create_new(true).open(&probe) {
        Ok(_) => {
            let _ = std::fs::remove_file(&probe);
            true
        }
        Err(_) => false,
    }
}

struct StagingGuard(PathBuf);

impl StagingGuard {
    fn create() -> anyhow::Result<Self> {
        let nanos = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_nanos();
        let seq = STAGING_SEQ.fetch_add(1, Ordering::Relaxed);
        let dir = std::env::temp_dir().join(format!("kstudio-installer-{}-{nanos}-{seq}", std::process::id()));
        std::fs::create_dir_all(&dir)?;
        Ok(Self(dir))
    }

    fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for StagingGuard {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// Runs the full hybrid installation pipeline on a background thread, invoking `on_progress` on each transition.
pub fn run_install(options: &InstallOptions, mut on_progress: impl FnMut(Progress)) -> anyhow::Result<InstallResult> {
    let current_exe = std::env::current_exe().ok();
    let source = resolve_source(options, current_exe.as_deref())?;
    let staging = StagingGuard::create()?;

    let bundle_to_install = match source {
        PayloadSource::LocalBundle(bundle) => {
            on_progress(Progress { phase: Phase::Verifying, percent: 35 });
            validate_bundle(&bundle)?;
            on_progress(Progress { phase: Phase::Installing, percent: 65 });
            bundle
        }
        PayloadSource::LocalArchive(archive) => {
            on_progress(Progress { phase: Phase::Verifying, percent: 25 });
            if let Some(expected) = &options.expected_sha256 {
                verify_sha256(&archive, expected)?;
            }
            on_progress(Progress { phase: Phase::Installing, percent: 55 });
            extract_and_find_bundle(&archive, staging.path())?
        }
        PayloadSource::OnlineFeed(feed_url) => {
            on_progress(Progress { phase: Phase::Fetching, percent: 4 });
            let (status, body) = fetch_feed(&feed_url)?;
            let entry = parse_feed(&feed_url, status, &body)?;
            let archive = staging.path().join("KStudio-download.archive");
            let headers = staging.path().join("headers.txt");
            download_with_progress(&entry.url, &archive, &headers, |pct| {
                // Map download 0..100% into overall 6..76%.
                let overall = 6 + ((pct as u16 * 70) / 100) as u8;
                on_progress(Progress { phase: Phase::Downloading, percent: overall.min(76) });
            })?;
            on_progress(Progress { phase: Phase::Verifying, percent: 80 });
            verify_sha256(&archive, &entry.sha256hash)?;
            on_progress(Progress { phase: Phase::Installing, percent: 88 });
            extract_and_find_bundle(&archive, staging.path())?
        }
    };

    on_progress(Progress { phase: Phase::Installing, percent: 92 });
    let installed_path = install_bundle(&bundle_to_install, options)?;

    let launched = if options.no_launch {
        on_progress(Progress { phase: Phase::Launching, percent: 100 });
        false
    } else {
        on_progress(Progress { phase: Phase::Launching, percent: 98 });
        launch_installed(&installed_path)?;
        on_progress(Progress { phase: Phase::Launching, percent: 100 });
        true
    };

    Ok(InstallResult { installed_path, launched })
}

fn download_with_progress(url: &str, archive: &Path, headers: &Path, mut on_percent: impl FnMut(u8)) -> anyhow::Result<()> {
    on_percent(0);
    let mut curl = Command::new(CURL)
        .args(["-fsSL", "--max-time", "3600", "-D"])
        .arg(headers)
        .arg("-o")
        .arg(archive)
        .arg(url)
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .context("Failed to start curl download")?;

    let mut fallback_tick: u8 = 0;
    let status = loop {
        std::thread::sleep(PROGRESS_POLL);
        if let Some(status) = curl.try_wait()? {
            break status;
        }
        let downloaded = std::fs::metadata(archive).map_or(0, |m| m.len());
        let total = std::fs::read_to_string(headers).ok().and_then(|raw| content_length(&raw));
        let pct = match total {
            Some(total) if total > 0 => ((downloaded.saturating_mul(100)) / total).min(99) as u8,
            _ => {
                fallback_tick = fallback_tick.saturating_add(2).min(90);
                fallback_tick
            }
        };
        on_percent(pct);
    };

    if !status.success() {
        let mut stderr = String::new();
        if let Some(mut pipe) = curl.stderr.take() {
            let _ = pipe.read_to_string(&mut stderr);
        }
        bail!("Download failed: {}", stderr.trim());
    }
    on_percent(100);
    Ok(())
}

pub fn extract_and_find_bundle(archive: &Path, staging: &Path) -> anyhow::Result<PathBuf> {
    let extracted = staging.join("extracted");
    std::fs::create_dir_all(&extracted)?;

    #[cfg(target_os = "macos")]
    {
        run_cmd(Command::new("/usr/bin/ditto").args(["-x", "-k"]).arg(archive).arg(&extracted), "extract archive")?;
        let mut apps = Vec::new();
        for entry in std::fs::read_dir(&extracted)? {
            let entry = entry?;
            let path = entry.path();
            if path.extension().is_some_and(|ext| ext == "app") && path.is_dir() {
                apps.push(path);
            }
        }
        if apps.len() != 1 {
            bail!("Archive must contain exactly one .app bundle, found {}", apps.len());
        }
        let app = apps.pop().expect("checked length == 1");
        validate_bundle(&app)?;
        Ok(app)
    }

    #[cfg(target_os = "linux")]
    {
        run_cmd(Command::new("tar").args(["-xf"]).arg(archive).arg("-C").arg(&extracted), "extract archive")?;
        let entries: Vec<_> = std::fs::read_dir(&extracted)?.collect::<Result<Vec<_>, _>>()?;
        let root = if entries.len() == 1 && entries[0].path().is_dir() { entries[0].path() } else { extracted };
        validate_bundle(&root)?;
        Ok(root)
    }

    #[cfg(target_os = "windows")]
    {
        run_cmd(Command::new("tar").args(["-xf"]).arg(archive).arg("-C").arg(&extracted), "extract archive")?;
        let entries: Vec<_> = std::fs::read_dir(&extracted)?.collect::<Result<Vec<_>, _>>()?;
        let root = if entries.len() == 1 && entries[0].path().is_dir() { entries[0].path() } else { extracted };
        validate_bundle(&root)?;
        Ok(root)
    }
}

pub fn validate_bundle(bundle: &Path) -> anyhow::Result<()> {
    #[cfg(target_os = "macos")]
    {
        if !bundle.join("Contents/Info.plist").is_file() {
            bail!("Invalid macOS app bundle (missing Contents/Info.plist): {}", bundle.display());
        }
        if !bundle.join("Contents/MacOS/kstudio").is_file() {
            bail!("Invalid KStudio bundle (missing Contents/MacOS/kstudio): {}", bundle.display());
        }
        Ok(())
    }
    #[cfg(target_os = "windows")]
    {
        if !bundle.join("kstudio.exe").is_file() {
            bail!("Invalid KStudio bundle (missing kstudio.exe): {}", bundle.display());
        }
        Ok(())
    }
    #[cfg(target_os = "linux")]
    {
        if !bundle.join("kstudio").is_file() {
            bail!("Invalid KStudio bundle (missing kstudio): {}", bundle.display());
        }
        Ok(())
    }
}

fn install_bundle(source_bundle: &Path, options: &InstallOptions) -> anyhow::Result<PathBuf> {
    let requested_dir = options.install_dir.clone().unwrap_or_else(default_install_dir);
    if !requested_dir.exists() {
        let _ = std::fs::create_dir_all(&requested_dir);
    }

    if dir_is_writable(&requested_dir) {
        let target = requested_dir.join(bundle_name());
        atomic_install_into(source_bundle, &target)?;
        clear_quarantine(&target);
        return Ok(target);
    }

    #[cfg(target_os = "macos")]
    {
        let target = requested_dir.join(bundle_name());
        if !options.no_elevate && options.install_dir.is_none() && elevate_macos_install(source_bundle, &target).is_ok() {
            return Ok(target);
        }
        if options.install_dir.is_none()
            && let Some(fallback_dir) = user_fallback_install_dir()
        {
            std::fs::create_dir_all(&fallback_dir)?;
            let fallback_target = fallback_dir.join(bundle_name());
            atomic_install_into(source_bundle, &fallback_target)?;
            clear_quarantine(&fallback_target);
            return Ok(fallback_target);
        }
    }

    bail!("Target install directory is not writable: {}", requested_dir.display());
}

/// Copies `source_bundle` to `<target>.new`, swaps `<target>` <-> `<target>.bak` atomically, and rolls back on failure.
pub fn atomic_install_into(source_bundle: &Path, target: &Path) -> anyhow::Result<()> {
    let parent = target.parent().context("Install target has no parent directory")?;
    let name = target.file_name().context("Install target has no file name")?.to_string_lossy();
    let new_path = parent.join(format!(".{name}.new-{}", std::process::id()));
    let backup_path = parent.join(format!(".{name}.bak-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&new_path);
    let _ = std::fs::remove_dir_all(&backup_path);

    copy_bundle(source_bundle, &new_path)?;

    let had_existing = target.exists();
    if had_existing {
        std::fs::rename(target, &backup_path).with_context(|| format!("Backing up existing {}", target.display()))?;
    }

    if let Err(err) = std::fs::rename(&new_path, target) {
        if had_existing {
            let _ = std::fs::rename(&backup_path, target);
        }
        let _ = std::fs::remove_dir_all(&new_path);
        return Err(err).with_context(|| format!("Moving new bundle into {}", target.display()));
    }

    if had_existing {
        let _ = std::fs::remove_dir_all(&backup_path);
    }
    Ok(())
}

fn copy_bundle(src: &Path, dst: &Path) -> anyhow::Result<()> {
    #[cfg(target_os = "macos")]
    {
        run_cmd(Command::new("/usr/bin/ditto").arg(src).arg(dst), "copy app bundle")
    }
    #[cfg(not(target_os = "macos"))]
    {
        copy_dir_recursive(src, dst)
    }
}

#[cfg(not(target_os = "macos"))]
fn copy_dir_recursive(src: &Path, dst: &Path) -> anyhow::Result<()> {
    std::fs::create_dir_all(dst)?;
    for entry in std::fs::read_dir(src)? {
        let entry = entry?;
        let file_type = entry.file_type()?;
        let target = dst.join(entry.file_name());
        if file_type.is_dir() {
            copy_dir_recursive(&entry.path(), &target)?;
        } else {
            std::fs::copy(entry.path(), &target)?;
        }
    }
    Ok(())
}

#[cfg(target_os = "macos")]
fn elevate_macos_install(src: &Path, target: &Path) -> anyhow::Result<()> {
    let sh_quote = |p: &Path| format!("'{}'", p.to_string_lossy().replace('\'', r"'\''"));
    let backup = format!("{}.bak-{}", target.to_string_lossy(), std::process::id());
    let staging = format!("{}.new-{}", target.to_string_lossy(), std::process::id());
    let script = format!(
        "set -e; rm -rf {staging} {backup}; /usr/bin/ditto {src} {staging}; if [ -e {target} ]; then mv {target} {backup}; fi; mv {staging} {target} || (if [ -e {backup} ]; then mv {backup} {target}; fi; exit 1); rm -rf {backup}; /usr/bin/xattr -dr com.apple.quarantine {target} >/dev/null 2>&1 || true",
        src = sh_quote(src),
        target = sh_quote(target),
        staging = sh_quote(Path::new(&staging)),
        backup = sh_quote(Path::new(&backup)),
    );
    let apple_script = format!("do shell script \"{}\" with administrator privileges", script.replace('\\', r"\\").replace('"', r#"\""#));
    run_cmd(Command::new("/usr/bin/osascript").args(["-e", &apple_script]), "privileged macOS install")
}

fn clear_quarantine(target: &Path) {
    #[cfg(target_os = "macos")]
    {
        let _ = Command::new("/usr/bin/xattr").args(["-dr", "com.apple.quarantine"]).arg(target).stdout(Stdio::null()).stderr(Stdio::null()).status();
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = target;
    }
}

pub fn launch_installed(installed: &Path) -> anyhow::Result<()> {
    #[cfg(target_os = "macos")]
    {
        run_cmd(Command::new("/usr/bin/open").arg("-a").arg(installed), "launch KStudio")
    }
    #[cfg(target_os = "windows")]
    {
        Command::new(installed.join("kstudio.exe")).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn().context("Failed to launch KStudio")?;
        Ok(())
    }
    #[cfg(target_os = "linux")]
    {
        Command::new(installed.join("kstudio")).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn().context("Failed to launch KStudio")?;
        Ok(())
    }
}

fn run_cmd(cmd: &mut Command, action: &str) -> anyhow::Result<()> {
    let output = cmd.output().with_context(|| format!("Failed to start command to {action}"))?;
    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        bail!("Failed to {action}: {}", stderr.trim());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(tag: &str) -> PathBuf {
        let seq = STAGING_SEQ.fetch_add(1, Ordering::Relaxed);
        let dir = std::env::temp_dir().join(format!("kstudio-installer-test-{tag}-{}-{seq}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn make_fake_bundle(parent: &Path, marker: &str) -> PathBuf {
        let bundle = parent.join(bundle_name());
        #[cfg(target_os = "macos")]
        {
            std::fs::create_dir_all(bundle.join("Contents/MacOS")).unwrap();
            std::fs::write(bundle.join("Contents/Info.plist"), "<plist/>").unwrap();
            std::fs::write(bundle.join("Contents/MacOS/kstudio"), marker).unwrap();
        }
        #[cfg(target_os = "windows")]
        {
            std::fs::create_dir_all(&bundle).unwrap();
            std::fs::write(bundle.join("kstudio.exe"), marker).unwrap();
        }
        #[cfg(target_os = "linux")]
        {
            std::fs::create_dir_all(&bundle).unwrap();
            std::fs::write(bundle.join("kstudio"), marker).unwrap();
        }
        bundle
    }

    #[test]
    fn feed_parser_enforces_https_and_valid_sha256() {
        let hash = "a".repeat(64);
        let feed = format!(r#"{{"version":"1.0","productVersion":"1.150.0.1","url":"KStudio.zip","sha256hash":"{hash}"}}"#);
        let entry = parse_feed("https://github.com/kense-labs/kstudio/releases/latest/download/darwin-arm64.json", 200, feed.as_bytes()).unwrap();
        assert_eq!(entry.url, "https://github.com/kense-labs/kstudio/releases/latest/download/KStudio.zip");
        assert_eq!(entry.sha256hash, hash);

        // Plain HTTP to non-loopback must be rejected.
        let bad_http = format!(r#"{{"url":"http://example.com/KStudio.zip","sha256hash":"{hash}"}}"#);
        assert!(parse_feed("https://github.com/kense-labs/kstudio/releases/latest/download/darwin-arm64.json", 200, bad_http.as_bytes()).is_err());

        // Loopback HTTP is permitted for local test harnesses.
        let local_http = format!(r#"{{"url":"http://127.0.0.1:8080/KStudio.zip","sha256hash":"{hash}"}}"#);
        assert!(parse_feed("http://127.0.0.1:8080/darwin-arm64.json", 200, local_http.as_bytes()).is_ok());

        // Short/invalid SHA-256 must be rejected.
        let bad_hash = r#"{"url":"KStudio.zip","sha256hash":"not-a-hash"}"#;
        assert!(parse_feed("https://github.com/kense-labs/kstudio/releases/latest/download/darwin-arm64.json", 200, bad_hash.as_bytes()).is_err());
    }

    #[test]
    fn content_length_reads_last_redirect_header() {
        let raw = "HTTP/1.1 302 Found\r\nContent-Length: 0\r\n\r\nHTTP/2 200\r\ncontent-length: 1048576\r\n\r\n";
        assert_eq!(content_length(raw), Some(1_048_576));
    }

    #[test]
    fn hybrid_resolver_prefers_local_bundled_payload_before_online_feed() {
        let dir = temp_dir("hybrid-res");
        let exe = dir.join("KStudio Installer.app/Contents/MacOS/kstudio-installer");
        let payload = dir.join("KStudio Installer.app/Contents/Resources/payload.zip");
        std::fs::create_dir_all(exe.parent().unwrap()).unwrap();
        std::fs::create_dir_all(payload.parent().unwrap()).unwrap();
        std::fs::write(&exe, b"bin").unwrap();
        std::fs::write(&payload, b"zip").unwrap();

        let opts = InstallOptions::default();
        assert_eq!(resolve_source(&opts, Some(&exe)).unwrap(), PayloadSource::LocalArchive(payload.clone()));

        std::fs::remove_file(&payload).unwrap();
        match resolve_source(&opts, Some(&exe)).unwrap() {
            PayloadSource::OnlineFeed(url) => assert!(url.starts_with(DEFAULT_UPDATE_URL)),
            other => panic!("expected online feed fallback, got {other:?}"),
        }
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn offline_bundle_install_replaces_existing_bundle_atomically() {
        let dir = temp_dir("atomic-swap");
        let src_dir = dir.join("src");
        let dest_dir = dir.join("dest");
        std::fs::create_dir_all(&src_dir).unwrap();
        std::fs::create_dir_all(&dest_dir).unwrap();

        let old_installed = make_fake_bundle(&dest_dir, "old-v1");
        let new_source = make_fake_bundle(&src_dir, "new-v2");

        let mut stages = Vec::new();
        let result = run_install(
            &InstallOptions {
                payload: Some(new_source),
                install_dir: Some(dest_dir.clone()),
                no_launch: true,
                no_elevate: true,
                ..InstallOptions::default()
            },
            |p| stages.push(p.phase),
        )
        .unwrap();

        assert_eq!(result.installed_path, old_installed);
        assert!(!result.launched);
        assert!(stages.contains(&Phase::Verifying));
        assert!(stages.contains(&Phase::Installing));
        #[cfg(target_os = "macos")]
        assert_eq!(std::fs::read_to_string(result.installed_path.join("Contents/MacOS/kstudio")).unwrap(), "new-v2");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn zip_payload_install_verifies_sha256_and_extracts_bundle() {
        let dir = temp_dir("zip-install");
        let src_dir = dir.join("src");
        let dest_dir = dir.join("dest");
        std::fs::create_dir_all(&src_dir).unwrap();
        std::fs::create_dir_all(&dest_dir).unwrap();

        let bundle = make_fake_bundle(&src_dir, "zipped-v3");
        let zip = dir.join("KStudio.zip");
        run_cmd(Command::new("/usr/bin/ditto").args(["-c", "-k", "--keepParent"]).arg(&bundle).arg(&zip), "zip fake bundle").unwrap();
        let valid_sha = sha256_file(&zip).unwrap();

        // Wrong SHA-256 must fail before touching destination.
        let bad = run_install(
            &InstallOptions {
                payload: Some(zip.clone()),
                install_dir: Some(dest_dir.clone()),
                no_launch: true,
                no_elevate: true,
                expected_sha256: Some("0".repeat(64)),
                ..InstallOptions::default()
            },
            |_| {},
        );
        assert!(bad.is_err());
        assert!(!dest_dir.join("KStudio.app").exists());

        // Matching SHA-256 installs cleanly.
        let ok = run_install(
            &InstallOptions {
                payload: Some(zip),
                install_dir: Some(dest_dir.clone()),
                no_launch: true,
                no_elevate: true,
                expected_sha256: Some(valid_sha),
                ..InstallOptions::default()
            },
            |_| {},
        )
        .unwrap();
        assert_eq!(std::fs::read_to_string(ok.installed_path.join("Contents/MacOS/kstudio")).unwrap(), "zipped-v3");
        let _ = std::fs::remove_dir_all(&dir);
    }
}
