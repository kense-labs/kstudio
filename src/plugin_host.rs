//! External plugin host.
//!
//! The plugin UI runs in the user's own browser and talks to KStudio over a
//! loopback HTTP channel. Nothing is embedded in the GPUI window: Tauri 2 and
//! Electrobun are whole app frameworks, and even `wry` would need a second
//! native window parented to ours plus its own event loop. An external browser
//! keeps KStudio a single, pure-GPUI process.
//!
//! Safety boundary:
//! - the listener is bound to `127.0.0.1` on an ephemeral port only;
//! - every request needs a fresh random token minted when the command runs
//!   (opening the plugin again invalidates older tabs);
//! - `Host` and `Origin` must name this exact loopback origin;
//! - a small request cap, a read timeout, `no-store` and a tight CSP;
//! - the channel exposes status and echo only: no shell, no file access.

use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

use serde::{Deserialize, Serialize};

/// Request line + headers + body, per connection.
const MAX_REQUEST: usize = 64 * 1024;
const READ_TIMEOUT: Duration = Duration::from_secs(10);

/// What `[settings].plugins` in config.toml holds.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct PluginSettings {
    /// Show the command. The socket only exists after the user runs it.
    pub enabled: bool,
    /// Optional URL of the plugin's own server. Empty picks KStudio's built-in
    /// loopback host page. Only loopback http(s) URLs are accepted.
    pub url: String,
}

impl Default for PluginSettings {
    fn default() -> Self {
        Self {
            enabled: true,
            url: String::new(),
        }
    }
}

/// Only hand loopback http(s) URLs to the system browser: a `file://`, a
/// `javascript:` or a remote host would turn a typo in config.toml into a page
/// running inside the user's own browser profile.
pub fn is_loopback_url(url: &str) -> bool {
    let Ok(parsed) = reqwest::Url::parse(url) else {
        return false;
    };
    if !matches!(parsed.scheme(), "http" | "https") {
        return false;
    }
    if !parsed.username().is_empty() || parsed.password().is_some() {
        return false;
    }
    matches!(
        parsed.host_str(),
        Some("127.0.0.1" | "localhost" | "::1" | "[::1]")
    )
}

struct Host {
    port: u16,
    token: Arc<Mutex<String>>,
}

static HOST: OnceLock<Mutex<Option<Host>>> = OnceLock::new();

fn hosts() -> &'static Mutex<Option<Host>> {
    HOST.get_or_init(|| Mutex::new(None))
}

/// Opens the plugin in the system browser; returns the URL that was opened.
pub fn open(settings: &PluginSettings) -> Result<String, String> {
    if !settings.enabled {
        return Err("外部插件已在 config.toml 的 [settings].plugins.enabled 中关闭。".into());
    }
    let custom = settings.url.trim();
    if !custom.is_empty() {
        if !is_loopback_url(custom) {
            return Err(
                "插件地址只允许指向本机的 http(s) 服务（127.0.0.1 / localhost / ::1）。".into(),
            );
        }
        crate::util::open_url(custom);
        return Ok(custom.to_string());
    }
    let (port, token_slot) = ensure_host()?;
    // A fresh state per open: older tabs stop being able to call the API.
    let token = crate::util::random_token(24);
    *token_slot.lock().unwrap_or_else(|e| e.into_inner()) = token.clone();
    let url = format!("http://127.0.0.1:{port}/?token={token}");
    crate::util::open_url(&url);
    Ok(url)
}

fn ensure_host() -> Result<(u16, Arc<Mutex<String>>), String> {
    let mut guard = hosts().lock().unwrap_or_else(|e| e.into_inner());
    if let Some(h) = guard.as_ref() {
        return Ok((h.port, h.token.clone()));
    }
    let listener = TcpListener::bind(("127.0.0.1", 0))
        .map_err(|e| format!("无法启动外部插件本地服务：{e}"))?;
    let port = listener.local_addr().map_err(|e| e.to_string())?.port();
    let token = Arc::new(Mutex::new(crate::util::random_token(24)));
    let for_thread = token.clone();
    std::thread::Builder::new()
        .name("kstudio-plugin-host".into())
        .spawn(move || serve(listener, port, for_thread))
        .map_err(|e| format!("无法启动外部插件服务线程：{e}"))?;
    *guard = Some(Host {
        port,
        token: token.clone(),
    });
    Ok((port, token))
}

/// One request at a time: a plugin page that hammers the socket can't spawn
/// unbounded threads, and every connection has a short read timeout.
fn serve(listener: TcpListener, port: u16, token: Arc<Mutex<String>>) {
    for stream in listener.incoming() {
        let Ok(sock) = stream else { continue };
        let current = token.lock().unwrap_or_else(|e| e.into_inner()).clone();
        handle(sock, port, &current);
    }
}

fn handle(mut sock: TcpStream, port: u16, token: &str) {
    let _ = sock.set_read_timeout(Some(READ_TIMEOUT));
    let Some(request) = read_request(&mut sock) else {
        return;
    };
    let response = respond(&request, port, token, env!("CARGO_PKG_VERSION"));
    let _ = sock.write_all(&response);
    let _ = sock.flush();
}

/// Reads the header, then exactly `content-length` more bytes. An oversized
/// request is truncated to its header so `respond` can answer 413.
fn read_request(sock: &mut TcpStream) -> Option<Vec<u8>> {
    let mut raw = Vec::new();
    let mut chunk = [0u8; 4096];
    let header_end = loop {
        match sock.read(&mut chunk) {
            Ok(0) | Err(_) => return None,
            Ok(n) => {
                raw.extend_from_slice(&chunk[..n]);
                if raw.len() > MAX_REQUEST {
                    return None;
                }
                if let Some(i) = raw.windows(4).position(|w| w == b"\r\n\r\n") {
                    break i;
                }
            }
        }
    };
    let head = String::from_utf8_lossy(&raw[..header_end]).to_ascii_lowercase();
    let body_len = head
        .lines()
        .find_map(|line| {
            let (k, v) = line.split_once(':')?;
            (k.trim() == "content-length")
                .then(|| v.trim().parse::<usize>().ok())
                .flatten()
        })
        .unwrap_or(0);
    if header_end + 4 + body_len > MAX_REQUEST {
        return Some(raw[..header_end + 4].to_vec());
    }
    let total = header_end + 4 + body_len;
    while raw.len() < total {
        match sock.read(&mut chunk) {
            Ok(0) | Err(_) => break,
            Ok(n) => raw.extend_from_slice(&chunk[..n]),
        }
    }
    Some(raw)
}

fn constant_time_eq(a: &str, b: &str) -> bool {
    let (a, b) = (a.as_bytes(), b.as_bytes());
    if a.len() != b.len() {
        return false;
    }
    let mut diff = 0u8;
    for (x, y) in a.iter().zip(b) {
        diff |= x ^ y;
    }
    diff == 0
}

fn reply(status: &str, content_type: &str, body: &[u8]) -> Vec<u8> {
    let mut out = format!(
        "HTTP/1.1 {status}\r\ncontent-type: {content_type}\r\ncontent-length: {}\r\ncache-control: no-store\r\npragma: no-cache\r\nx-content-type-options: nosniff\r\nreferrer-policy: no-referrer\r\ncontent-security-policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; form-action 'none'; base-uri 'none'\r\nconnection: close\r\n\r\n",
        body.len()
    )
    .into_bytes();
    out.extend_from_slice(body);
    out
}

/// Pure so the whole security boundary can be tested without opening sockets
/// or a browser.
fn respond(request: &[u8], port: u16, token: &str, version: &str) -> Vec<u8> {
    let split = request
        .windows(4)
        .position(|w| w == b"\r\n\r\n")
        .unwrap_or(request.len());
    let head = String::from_utf8_lossy(&request[..split]).to_string();
    let body: &[u8] = if split + 4 <= request.len() {
        &request[split + 4..]
    } else {
        &[]
    };
    let mut lines = head.split("\r\n");
    let mut parts = lines.next().unwrap_or("").split_whitespace();
    let method = parts.next().unwrap_or("");
    let target = parts.next().unwrap_or("");
    let (mut host, mut origin) = ("", "");
    let mut declared_len = 0usize;
    for line in lines {
        let Some((k, v)) = line.split_once(':') else {
            continue;
        };
        match k.trim().to_ascii_lowercase().as_str() {
            "host" => host = v.trim(),
            "origin" => origin = v.trim(),
            "content-length" => declared_len = v.trim().parse().unwrap_or(usize::MAX),
            _ => {}
        }
    }
    let loopback = format!("127.0.0.1:{port}");
    let loopback_name = format!("localhost:{port}");
    if host != loopback && host != loopback_name {
        return reply(
            "403 Forbidden",
            "text/plain; charset=utf-8",
            "Host 必须是本次打开的本地回环地址。".as_bytes(),
        );
    }
    if !origin.is_empty()
        && origin != format!("http://{loopback}")
        && origin != format!("http://{loopback_name}")
    {
        return reply(
            "403 Forbidden",
            "text/plain; charset=utf-8",
            "Origin 与本地回环地址不符。".as_bytes(),
        );
    }
    if declared_len > MAX_REQUEST {
        return reply(
            "413 Payload Too Large",
            "text/plain; charset=utf-8",
            "请求体过大。".as_bytes(),
        );
    }
    let (path, query) = target.split_once('?').unwrap_or((target, ""));
    let given = query
        .split('&')
        .find_map(|pair| {
            let (k, v) = pair.split_once('=')?;
            (k == "token").then_some(v)
        })
        .unwrap_or("");
    if !constant_time_eq(given, token) {
        return reply(
            "401 Unauthorized",
            "text/plain; charset=utf-8",
            "令牌无效或已过期，请在 KStudio 中重新打开外部插件。".as_bytes(),
        );
    }
    match (method, path) {
        ("GET", "/") => reply(
            "200 OK",
            "text/html; charset=utf-8",
            page(token, port, version).as_bytes(),
        ),
        ("GET", "/api/status") => {
            let json = serde_json::json!({
                "app": "KStudio",
                "version": version,
                "transport": "loopback-http",
                "port": port,
            })
            .to_string();
            reply("200 OK", "application/json", json.as_bytes())
        }
        ("POST", "/api/echo") => reply("200 OK", "application/octet-stream", body),
        _ => reply("404 Not Found", "text/plain; charset=utf-8", b"Not Found"),
    }
}

fn page(token: &str, port: u16, version: &str) -> String {
    PAGE.replace("__TOKEN__", token)
        .replace("__PORT__", &port.to_string())
        .replace("__VERSION__", version)
}

/// No external assets, so the CSP above can keep `default-src 'none'`.
const PAGE: &str = r#"<!doctype html>
<html lang="zh-CN">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>KStudio · 外部插件宿主</title>
<style>
  :root { color-scheme: light dark; }
  body { font: 15px/1.6 -apple-system, BlinkMacSystemFont, "Segoe UI", system-ui, sans-serif;
         margin: 0; padding: 40px; max-width: 760px; }
  h1 { font-size: 22px; margin: 0 0 8px; }
  h2 { font-size: 15px; margin: 28px 0 8px; opacity: .8; }
  p { opacity: .85; }
  code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
  button, input { font: inherit; padding: 6px 12px; border-radius: 8px;
                  border: 1px solid #8886; background: transparent; color: inherit; }
  button { cursor: pointer; }
  pre { white-space: pre-wrap; word-break: break-all; padding: 12px;
        border-radius: 8px; background: #8882; min-height: 1.4em; }
</style>
<body>
  <h1>外部插件宿主</h1>
  <p>此页面运行在你的系统浏览器中，通过 <code>127.0.0.1:__PORT__</code> 与 KStudio 通信。
     KStudio 主窗口仍是纯 GPUI 进程，没有内嵌 WebView。</p>
  <p>KStudio <b>__VERSION__</b> · 令牌仅在本次打开期间有效，重新打开外部插件会使旧标签页失效。</p>

  <h2>状态</h2>
  <button id="status">读取 /api/status</button>
  <pre id="status-out">…</pre>

  <h2>回环通道</h2>
  <input id="echo-in" value="hello from the browser">
  <button id="echo">POST /api/echo</button>
  <pre id="echo-out">…</pre>

<script>
const TOKEN = "__TOKEN__";
const q = (p) => p + "?token=" + encodeURIComponent(TOKEN);
const out = (id, text) => { document.getElementById(id).textContent = text; };
document.getElementById("status").onclick = async () => {
  try {
    const r = await fetch(q("/api/status"));
    out("status-out", r.status + " " + await r.text());
  } catch (e) { out("status-out", String(e)); }
};
document.getElementById("echo").onclick = async () => {
  try {
    const text = document.getElementById("echo-in").value;
    const r = await fetch(q("/api/echo"), { method: "POST", body: text });
    out("echo-out", r.status + " " + await r.text());
  } catch (e) { out("echo-out", String(e)); }
};
</script>
</body>
</html>
"#;

#[cfg(test)]
mod tests {
    use super::*;

    fn req(method: &str, target: &str, port: u16) -> Vec<u8> {
        format!("{method} {target} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n").into_bytes()
    }

    fn head(response: &[u8]) -> String {
        let text = String::from_utf8_lossy(response);
        text.split("\r\n\r\n").next().unwrap_or("").to_string()
    }

    #[test]
    fn only_loopback_urls_are_allowed() {
        assert!(is_loopback_url("http://127.0.0.1:5173/"));
        assert!(is_loopback_url("http://localhost:8080/app"));
        assert!(is_loopback_url("https://127.0.0.1:8443/"));
        assert!(!is_loopback_url("https://example.com/"));
        assert!(!is_loopback_url("http://127.0.0.1.evil.com/"));
        assert!(!is_loopback_url("file:///etc/passwd"));
        assert!(!is_loopback_url("javascript:alert(1)"));
        assert!(!is_loopback_url("not a url"));
        assert!(!is_loopback_url("http://user@127.0.0.1:8080/"));
    }

    #[test]
    fn settings_default_to_enabled_without_a_custom_url() {
        let s = PluginSettings::default();
        assert!(s.enabled);
        assert!(s.url.is_empty());
    }

    #[test]
    fn a_token_is_required() {
        let ok = respond(
            &req("GET", "/api/status?token=abc", 12345),
            12345,
            "abc",
            "0.1.0",
        );
        assert!(ok.starts_with(b"HTTP/1.1 200 OK"));
        let missing = respond(&req("GET", "/api/status", 12345), 12345, "abc", "0.1.0");
        assert!(missing.starts_with(b"HTTP/1.1 401"));
        let wrong = respond(
            &req("GET", "/api/status?token=other", 12345),
            12345,
            "abc",
            "0.1.0",
        );
        assert!(wrong.starts_with(b"HTTP/1.1 401"));
    }

    #[test]
    fn host_and_origin_must_match_the_loopback_port() {
        let bad_host = b"GET /api/status?token=abc HTTP/1.1\r\nHost: evil.com\r\n\r\n";
        assert!(respond(bad_host, 12345, "abc", "0.1.0").starts_with(b"HTTP/1.1 403"));
        let bad_origin = b"GET /api/status?token=abc HTTP/1.1\r\nHost: 127.0.0.1:12345\r\nOrigin: http://evil.com\r\n\r\n";
        assert!(respond(bad_origin, 12345, "abc", "0.1.0").starts_with(b"HTTP/1.1 403"));
        let good_origin = b"GET /api/status?token=abc HTTP/1.1\r\nHost: 127.0.0.1:12345\r\nOrigin: http://127.0.0.1:12345\r\n\r\n";
        assert!(respond(good_origin, 12345, "abc", "0.1.0").starts_with(b"HTTP/1.1 200"));
    }

    #[test]
    fn oversized_bodies_are_rejected() {
        let big = format!(
            "POST /api/echo?token=abc HTTP/1.1\r\nHost: 127.0.0.1:12345\r\ncontent-length: {}\r\n\r\n",
            MAX_REQUEST + 1
        );
        assert!(respond(big.as_bytes(), 12345, "abc", "0.1.0").starts_with(b"HTTP/1.1 413"));
    }

    #[test]
    fn status_echo_and_routing() {
        let status = respond(
            &req("GET", "/api/status?token=abc", 12345),
            12345,
            "abc",
            "1.2.3",
        );
        let text = String::from_utf8_lossy(&status);
        assert!(text.contains("\"transport\":\"loopback-http\""));
        assert!(text.contains("\"version\":\"1.2.3\""));
        assert!(text.contains("\"port\":12345"));

        let echo = format!(
            "POST /api/echo?token=abc HTTP/1.1\r\nHost: 127.0.0.1:12345\r\ncontent-length: 7\r\n\r\nping123"
        );
        let echoed = respond(echo.as_bytes(), 12345, "abc", "0.1.0");
        assert!(echoed.ends_with(b"ping123"));

        let missing = respond(&req("GET", "/nope?token=abc", 12345), 12345, "abc", "0.1.0");
        assert!(missing.starts_with(b"HTTP/1.1 404"));
    }

    #[test]
    fn responses_are_not_cached_and_lock_down_the_page() {
        let page = respond(&req("GET", "/?token=abc", 12345), 12345, "abc", "0.1.0");
        let headers = head(&page).to_ascii_lowercase();
        assert!(headers.contains("cache-control: no-store"));
        assert!(headers.contains("x-content-type-options: nosniff"));
        assert!(headers.contains("content-security-policy: default-src 'none'"));
        let text = String::from_utf8_lossy(&page);
        assert!(text.contains("<!doctype html>"));
        assert!(!text.contains("__TOKEN__"));
        assert!(!text.contains("__PORT__"));
        assert!(!text.contains("__VERSION__"));
    }

    #[test]
    fn constant_time_eq_needs_the_same_length() {
        assert!(constant_time_eq("abc", "abc"));
        assert!(!constant_time_eq("abc", "abd"));
        assert!(!constant_time_eq("abc", "abcd"));
        assert!(!constant_time_eq("", "a"));
    }

    #[test]
    fn a_real_loopback_connection_serves_the_page() {
        let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = std::thread::spawn(move || {
            let (sock, _) = listener.accept().unwrap();
            handle(sock, port, "abc");
        });
        let mut client = TcpStream::connect(("127.0.0.1", port)).unwrap();
        let request = format!(
            "GET /api/status?token=abc HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: close\r\n\r\n"
        );
        client.write_all(request.as_bytes()).unwrap();
        let mut response = Vec::new();
        client.read_to_end(&mut response).unwrap();
        server.join().unwrap();
        let text = String::from_utf8_lossy(&response);
        assert!(text.starts_with("HTTP/1.1 200 OK"), "{text}");
        assert!(text.contains("\"transport\":\"loopback-http\""));
    }
}
