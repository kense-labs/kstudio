//! Streaming, cancellable, bounded downloads. This proves integrity, not macOS trust.
use super::{Asset, Update};
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use std::sync::{
    Arc,
    atomic::{AtomicBool, Ordering},
};
use std::time::Duration;
use tokio::io::AsyncWriteExt;

pub const MAX_PACKAGE: u64 = 1024 * 1024 * 1024;
const MAX_CHECKSUM: u64 = 64 * 1024;
const RESERVE: u64 = 64 * 1024 * 1024;
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Progress {
    pub received: u64,
    pub total: Option<u64>,
    pub message: String,
}
#[derive(Default)]
pub struct Cancellation {
    cancelled: AtomicBool,
    wake: tokio::sync::Notify,
}
impl Cancellation {
    pub fn cancel(&self) {
        self.cancelled.store(true, Ordering::SeqCst);
        self.wake.notify_one();
    }
    pub fn cancelled(&self) -> bool {
        self.cancelled.load(Ordering::SeqCst)
    }
}
#[derive(Debug)]
struct Directory {
    path: PathBuf,
    nonce: String,
    retained: AtomicBool,
}
impl Drop for Directory {
    fn drop(&mut self) {
        if !self.retained.load(Ordering::SeqCst)
            && std::fs::read_to_string(self.path.join("OWNED"))
                .ok()
                .as_deref()
                == Some(&self.nonce)
        {
            let _ = std::fs::remove_dir_all(&self.path);
        }
    }
}
#[derive(Debug, Clone)]
pub struct Downloaded {
    dir: Arc<Directory>,
    pub version: String,
    pub digest: String,
    pub bytes: u64,
    pub asset: Asset,
}
impl Downloaded {
    pub fn image(&self) -> PathBuf {
        self.dir.path.join("package.dmg")
    }
    pub fn root(&self) -> &Path {
        &self.dir.path
    }
    pub(super) fn retain_for_recovery(&self) {
        self.dir.retained.store(true, Ordering::SeqCst);
    }
    pub(super) fn release_retention(&self) {
        self.dir.retained.store(false, Ordering::SeqCst);
    }
    pub async fn recheck(&self) -> Result<(), String> {
        if hash_file(&self.image()).await? != self.digest {
            return Err("已下载工件发生变化，请重新下载".into());
        }
        Ok(())
    }
}

pub(super) fn nonce() -> Result<String, String> {
    use ring::rand::SecureRandom;
    let mut bytes = [0u8; 16];
    ring::rand::SystemRandom::new()
        .fill(&mut bytes)
        .map_err(|_| "无法生成更新事务身份")?;
    Ok(bytes.iter().map(|b| format!("{b:02x}")).collect())
}
pub(super) fn private_dir(path: &Path) -> Result<(), String> {
    let mut builder = std::fs::DirBuilder::new();
    builder.recursive(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::DirBuilderExt;
        builder.mode(0o700);
    }
    builder
        .create(path)
        .map_err(|e| format!("无法创建私有更新目录：{e}"))?;
    let meta = std::fs::symlink_metadata(path).map_err(|e| e.to_string())?;
    if !meta.is_dir() || meta.file_type().is_symlink() {
        return Err("更新目录不是普通私有目录".into());
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        if meta.uid() != unsafe { libc::geteuid() } || meta.mode() & 0o077 != 0 {
            return Err("更新目录必须仅当前用户可访问".into());
        }
    }
    Ok(())
}
pub(super) fn free_space(path: &Path) -> Result<u64, String> {
    #[cfg(unix)]
    {
        use std::os::unix::ffi::OsStrExt;
        let c = std::ffi::CString::new(path.as_os_str().as_bytes()).map_err(|_| "目录含NUL")?;
        let mut stat = std::mem::MaybeUninit::<libc::statvfs>::uninit();
        if unsafe { libc::statvfs(c.as_ptr(), stat.as_mut_ptr()) } != 0 {
            return Err(std::io::Error::last_os_error().to_string());
        }
        let stat = unsafe { stat.assume_init() };
        return (stat.f_bavail as u64)
            .checked_mul(stat.f_frsize as u64)
            .ok_or_else(|| "磁盘空间数值溢出".into());
    }
    #[cfg(not(unix))]
    {
        let _ = path;
        Err("当前平台未提供应用内下载/替换，请使用原安装渠道".into())
    }
}
fn redirected(url: &reqwest::Url, initial: &reqwest::Url) -> bool {
    if !url.username().is_empty() || url.password().is_some() {
        return false;
    }
    if url.scheme() == "https"
        && matches!(
            url.host_str(),
            Some(
                "github.com"
                    | "release-assets.githubusercontent.com"
                    | "objects.githubusercontent.com"
            )
        )
    {
        return true;
    }
    #[cfg(debug_assertions)]
    if super::is_local(initial.as_str()) {
        return url.origin() == initial.origin();
    }
    let _ = initial;
    false
}
fn build_client(url: &str) -> Result<reqwest::Client, String> {
    let initial = reqwest::Url::parse(url).map_err(|e| e.to_string())?;
    let local = super::is_local(url);
    let mut builder = reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(15))
        .timeout(Duration::from_secs(600))
        .user_agent(concat!("kstudio/", env!("CARGO_PKG_VERSION")))
        .redirect(reqwest::redirect::Policy::custom(move |attempt| {
            if attempt.previous().len() >= 5 || !redirected(attempt.url(), &initial) {
                attempt.error("附件重定向超出可信源范围")
            } else {
                attempt.follow()
            }
        }));
    if local {
        builder = builder.no_proxy();
    }
    builder.build().map_err(|e| e.to_string())
}
fn client(url: &str) -> Result<reqwest::Client, String> {
    static HTTP: std::sync::OnceLock<Result<reqwest::Client, String>> = std::sync::OnceLock::new();
    if super::is_local(url) {
        build_client(url)
    } else {
        HTTP.get_or_init(|| build_client("https://github.com/"))
            .clone()
    }
}
async fn transfer(
    asset: &Asset,
    version: &str,
    path: &Path,
    maximum: u64,
    cancel: &Cancellation,
    progress: &tokio::sync::watch::Sender<Progress>,
    package: bool,
) -> Result<u64, String> {
    if !super::trusted_asset_url(&asset.url, version, &asset.name) {
        return Err("附件来源或版本路径不受信任".into());
    }
    if asset.size > maximum {
        return Err("附件超过大小限制".into());
    }
    if cancel.cancelled() {
        return Err("下载已取消".into());
    }
    let http = client(&asset.url)?;
    let response = tokio::select! {
        _=cancel.wake.notified()=>return Err("下载已取消".into()),
        result=http.get(&asset.url).send()=>result.map_err(|e|format!("下载连接失败：{e}"))?,
    };
    write_response(response, asset, path, maximum, cancel, progress, package).await
}
async fn write_response(
    mut response: reqwest::Response,
    asset: &Asset,
    path: &Path,
    maximum: u64,
    cancel: &Cancellation,
    progress: &tokio::sync::watch::Sender<Progress>,
    package: bool,
) -> Result<u64, String> {
    if !response.status().is_success() {
        return Err(format!("附件下载返回 {}", response.status()));
    }
    let length = response.content_length();
    if length.is_some_and(|n| n > maximum || (asset.size > 0 && n != asset.size)) {
        return Err("附件响应长度与发行记录不一致".into());
    }
    let total = if asset.size > 0 {
        Some(asset.size)
    } else {
        length
    };
    let mut options = tokio::fs::OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        options.mode(0o600);
    }
    let mut file = options
        .open(path)
        .await
        .map_err(|e| format!("无法写入下载文件：{e}"))?;
    let mut received = 0u64;
    loop {
        if cancel.cancelled() {
            return Err("下载已取消".into());
        }
        let next = tokio::select! {
            _=cancel.wake.notified()=>return Err("下载已取消".into()),
            result=tokio::time::timeout(Duration::from_secs(30),response.chunk())=>result.map_err(|_|"下载已超过30秒没有数据")?.map_err(|e|format!("下载中断：{e}"))?,
        };
        let Some(chunk) = next else {
            break;
        };
        received = received
            .checked_add(chunk.len() as u64)
            .ok_or("下载长度溢出")?;
        if received > maximum || total.is_some_and(|n| received > n) {
            return Err("附件实际长度超过声明或上限".into());
        }
        if package && free_space(path.parent().ok_or("下载目录无效")?)? < RESERVE {
            return Err("磁盘剩余空间不足，已停止下载".into());
        }
        file.write_all(&chunk)
            .await
            .map_err(|e| format!("写入下载文件失败：{e}"))?;
        if package {
            progress.send_replace(Progress {
                received,
                total,
                message: "正在下载更新".into(),
            });
        }
    }
    if received == 0 || total.is_some_and(|n| n != received) {
        return Err("附件未下载完整".into());
    }
    file.sync_all()
        .await
        .map_err(|e| format!("保存下载文件失败：{e}"))?;
    Ok(received)
}
pub fn checksum(text: &str, name: &str) -> Result<String, String> {
    let mut found = None;
    for line in text.lines().filter(|l| !l.trim().is_empty()) {
        let (hash, raw) = line
            .split_once(char::is_whitespace)
            .ok_or("校验清单格式无效")?;
        let file = raw
            .trim_start()
            .strip_prefix('*')
            .unwrap_or(raw.trim_start());
        if hash.len() != 64 || !hash.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Err("校验摘要格式无效".into());
        }
        if file == name {
            if found.is_some() {
                return Err("校验清单中同一工件出现多次".into());
            }
            found = Some(hash.to_ascii_lowercase());
        }
    }
    found.ok_or_else(|| "校验清单没有当前版本的准确文件条目".into())
}
pub async fn hash_file(path: &Path) -> Result<String, String> {
    use tokio::io::AsyncReadExt;
    let mut file = tokio::fs::File::open(path)
        .await
        .map_err(|e| e.to_string())?;
    let mut hash = ring::digest::Context::new(&ring::digest::SHA256);
    let mut buf = vec![0u8; 128 * 1024];
    loop {
        let n = file.read(&mut buf).await.map_err(|e| e.to_string())?;
        if n == 0 {
            break;
        }
        hash.update(&buf[..n]);
    }
    Ok(hash
        .finish()
        .as_ref()
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect())
}
pub async fn fetch(
    update: &Update,
    base: &Path,
    cancel: Arc<Cancellation>,
    progress: tokio::sync::watch::Sender<Progress>,
) -> Result<Downloaded, String> {
    if update.command.is_some() {
        return Err("此副本必须由原包管理器更新".into());
    }
    let asset = update.asset.as_ref().ok_or("没有适用的安装包")?;
    let manifest = update.checksum.as_ref().ok_or("缺少可信发行校验文件")?;
    if !asset.name.ends_with(".dmg")
        || asset.name
            != super::asset_name(&update.version, "macos", std::env::consts::ARCH)
                .ok_or("当前平台不支持应用内替换")?
    {
        return Err("安装包的平台/架构与本机不匹配".into());
    }
    private_dir(base)?;
    let required = if asset.size > 0 {
        asset.size
    } else {
        MAX_PACKAGE
    };
    if free_space(base)? < required.saturating_add(RESERVE) {
        return Err("下载更新所需磁盘空间不足".into());
    }
    let nonce = nonce()?;
    let path = base.join(&nonce);
    private_dir(&path)?;
    let guard = Arc::new(Directory {
        path,
        nonce,
        retained: AtomicBool::new(false),
    });
    std::fs::write(guard.path.join("OWNED"), &guard.nonce).map_err(|e| e.to_string())?;
    #[cfg(target_os = "macos")]
    super::install::persist(
        &guard.path.join("owner.json"),
        &super::install::Process::read(std::process::id()).ok_or("无法登记下载归属")?,
    )?;
    let bytes = transfer(
        asset,
        &update.version,
        &guard.path.join("package.dmg"),
        MAX_PACKAGE,
        &cancel,
        &progress,
        true,
    )
    .await?;
    progress.send_replace(Progress {
        received: bytes,
        total: Some(bytes),
        message: "正在验证完整性".into(),
    });
    transfer(
        manifest,
        &update.version,
        &guard.path.join("checksum.txt"),
        MAX_CHECKSUM,
        &cancel,
        &progress,
        false,
    )
    .await?;
    let text = tokio::fs::read_to_string(guard.path.join("checksum.txt"))
        .await
        .map_err(|e| e.to_string())?;
    let expected = checksum(&text, &asset.name)?;
    let actual = hash_file(&guard.path.join("package.dmg")).await?;
    if expected != actual {
        return Err("SHA256校验失败，请重新下载；当前应用未被修改".into());
    }
    if cancel.cancelled() {
        return Err("下载已取消".into());
    }
    Ok(Downloaded {
        dir: guard,
        version: update.version.clone(),
        digest: actual,
        bytes,
        asset: asset.clone(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    async fn response(bytes: Vec<u8>) -> reqwest::Response {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move {
            let (mut socket, _) = listener.accept().await.unwrap();
            let mut request = Vec::new();
            let mut byte = [0u8];
            while !request.ends_with(b"\r\n\r\n") {
                socket.read_exact(&mut byte).await.unwrap();
                request.push(byte[0]);
            }
            socket.write_all(&bytes).await.unwrap();
        });
        reqwest::Client::builder()
            .no_proxy()
            .build()
            .unwrap()
            .get(format!("http://{addr}/package"))
            .send()
            .await
            .unwrap()
    }
    #[tokio::test]
    async fn http_bytes_unknown_totals_truncation_limits_and_existing_files() {
        let root = std::env::temp_dir().join(format!("up-http-{}", nonce().unwrap()));
        private_dir(&root).unwrap();
        let (tx, rx) = tokio::sync::watch::channel(Progress {
            received: 0,
            total: None,
            message: String::new(),
        });
        let asset = Asset {
            name: "fixture".into(),
            url: "unused-at-response-boundary".into(),
            size: 0,
        };
        let unknown =
            response(b"HTTP/1.1 200 OK\r\nConnection: close\r\n\r\nactual bytes".to_vec()).await;
        assert_eq!(
            write_response(
                unknown,
                &asset,
                &root.join("unknown"),
                100,
                &Cancellation::default(),
                &tx,
                true
            )
            .await
            .unwrap(),
            12
        );
        assert_eq!(rx.borrow().received, 12);
        assert_eq!(rx.borrow().total, None);
        assert_eq!(
            std::fs::read(root.join("unknown")).unwrap(),
            b"actual bytes"
        );
        for (name, raw, size, max) in [
            (
                "truncated",
                "HTTP/1.1 200 OK\r\nContent-Length: 10\r\nConnection: close\r\n\r\nabc",
                10,
                100,
            ),
            (
                "declared",
                "HTTP/1.1 200 OK\r\nContent-Length: 3\r\nConnection: close\r\n\r\nabc",
                8,
                100,
            ),
            (
                "over-limit",
                "HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n123456789",
                0,
                5,
            ),
            (
                "empty",
                "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n",
                0,
                100,
            ),
            (
                "http-error",
                "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n",
                0,
                100,
            ),
            (
                "unknown",
                "HTTP/1.1 200 OK\r\nContent-Length: 3\r\n\r\nabc",
                0,
                100,
            ),
        ] {
            let asset = Asset {
                size,
                ..asset.clone()
            };
            assert!(
                write_response(
                    response(raw.as_bytes().to_vec()).await,
                    &asset,
                    &root.join(name),
                    max,
                    &Cancellation::default(),
                    &tx,
                    true
                )
                .await
                .is_err(),
                "{name}"
            );
        }
        assert_eq!(
            std::fs::read(root.join("unknown")).unwrap(),
            b"actual bytes",
            "a retry must never overwrite an existing partial file"
        );
        std::fs::remove_dir_all(root).unwrap();
    }
    #[tokio::test]
    async fn cancellation_stops_an_in_flight_http_body_and_retry_uses_a_new_file() {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        let root = std::env::temp_dir().join(format!("up-body-{}", nonce().unwrap()));
        private_dir(&root).unwrap();
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let (mut socket, _) = listener.accept().await.unwrap();
            let mut request = Vec::new();
            let mut byte = [0u8];
            while !request.ends_with(b"\r\n\r\n") {
                socket.read_exact(&mut byte).await.unwrap();
                request.push(byte[0]);
            }
            socket
                .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 10000\r\n\r\nfirst")
                .await
                .unwrap();
            // Keep the body open until cancellation drops the client's connection.
            let _ = tokio::time::timeout(Duration::from_secs(3), socket.read(&mut byte)).await;
        });
        let reply = reqwest::Client::builder()
            .no_proxy()
            .build()
            .unwrap()
            .get(format!("http://{addr}/p"))
            .send()
            .await
            .unwrap();
        let cancel = Arc::new(Cancellation::default());
        let (tx, mut rx) = tokio::sync::watch::channel(Progress {
            received: 0,
            total: None,
            message: String::new(),
        });
        let asset = Asset {
            name: "fixture".into(),
            url: "response-boundary".into(),
            size: 10000,
        };
        let worker = tokio::spawn({
            let root = root.clone();
            let cancel = cancel.clone();
            async move {
                write_response(
                    reply,
                    &asset,
                    &root.join("partial"),
                    20000,
                    &cancel,
                    &tx,
                    true,
                )
                .await
            }
        });
        tokio::time::timeout(Duration::from_secs(3), rx.changed())
            .await
            .unwrap()
            .unwrap();
        assert_eq!(rx.borrow().received, 5);
        cancel.cancel();
        assert!(
            tokio::time::timeout(Duration::from_secs(3), worker)
                .await
                .unwrap()
                .unwrap()
                .unwrap_err()
                .contains("取消")
        );
        assert_eq!(std::fs::read(root.join("partial")).unwrap(), b"first");
        let (tx, _) = tokio::sync::watch::channel(Progress {
            received: 0,
            total: None,
            message: String::new(),
        });
        let asset = Asset {
            name: "fixture".into(),
            url: String::new(),
            size: 3,
        };
        assert_eq!(
            write_response(
                response(b"HTTP/1.1 200 OK\r\nContent-Length: 3\r\n\r\nnew".to_vec()).await,
                &asset,
                &root.join("retry"),
                100,
                &Cancellation::default(),
                &tx,
                true
            )
            .await
            .unwrap(),
            3
        );
        server.await.unwrap();
        std::fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn checksums_bind_one_exact_artifact_and_reject_conflicts() {
        let hash = "a".repeat(64);
        let name = "kstudio-0.2.3-macos-arm64.dmg";
        assert_eq!(checksum(&format!("{hash}  {name}\n"), name).unwrap(), hash);
        for text in [
            format!("{hash}  ../{name}"),
            format!("wrong  {name}"),
            format!("{hash}  {name}\n{hash}  {name}"),
        ] {
            assert!(checksum(&text, name).is_err());
        }
        assert!(checksum(&format!("{hash}  kstudio-0.2.2-macos-arm64.dmg"), name).is_err());
    }
    #[test]
    fn redirects_cannot_leave_the_release_cdn_or_carry_credentials() {
        let base = reqwest::Url::parse(
            "https://github.com/kense-labs/kense/releases/download/kstudio-v0.2.3/a.dmg",
        )
        .unwrap();
        for url in [
            "http://github.com/a",
            "https://evil.example/a",
            "https://github.com.evil.example/a",
            "https://user:secret@github.com/a",
            "https://127.0.0.1/a",
        ] {
            assert!(!redirected(&reqwest::Url::parse(url).unwrap(), &base));
        }
        assert!(redirected(
            &reqwest::Url::parse("https://release-assets.githubusercontent.com/a").unwrap(),
            &base
        ));
    }
    #[tokio::test]
    async fn cancelled_downloads_do_not_make_files_or_start_requests() {
        let root = std::env::temp_dir().join(format!("up-cancel-{}", std::process::id()));
        private_dir(&root).unwrap();
        let cancel = Arc::new(Cancellation::default());
        cancel.cancel();
        let (tx, _) = tokio::sync::watch::channel(Progress {
            received: 0,
            total: None,
            message: String::new(),
        });
        let a = Asset {
            name: "file".into(),
            url: "https://evil.example/a".into(),
            size: 0,
        };
        assert!(
            transfer(&a, "0.2.3", &root.join("partial"), 100, &cancel, &tx, true)
                .await
                .is_err()
        );
        assert!(!root.join("partial").exists());
        std::fs::remove_dir_all(root).unwrap();
    }
}
