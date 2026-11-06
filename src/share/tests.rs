//! iPad pairing, direct connections and push alerts end to end. These need the
//! pairing server and an agent build, and move HOME (so they run alone):
//!
//! ```text
//! cargo run -p kstudio-share-server &
//! KSTUDIO_TEST_SHARE_SERVER=http://127.0.0.1:8787 KSTUDIO_TEST_AGENT=target/debug/kstudio-agent \
//!   cargo test share::tests -- --ignored --test-threads=1
//! ```

use std::sync::Arc;
use std::time::Duration;

use serde_json::json;

use crate::config::MachineSpec;
use crate::fleet::link::{self, Link};

/// A home of its own with the test agent in it (the agent and its sessions
/// live there), and a link to that agent.
async fn test_machine(tag: &str) -> (std::path::PathBuf, MachineSpec, Arc<Link>) {
    let agent = std::env::var("KSTUDIO_TEST_AGENT").expect("set KSTUDIO_TEST_AGENT");
    let home = std::env::temp_dir().join(format!("kstudio-share-{tag}-{}", std::process::id()));
    std::fs::create_dir_all(home.join(".kstudio/bin")).unwrap();
    std::fs::copy(&agent, home.join(".kstudio/bin/kstudio-agent")).unwrap();
    unsafe { std::env::set_var("HOME", &home) };
    let spec: MachineSpec =
        toml::from_str("name = \"Here\"\nid = \"here\"\nhost = \"local\"").unwrap();
    // Not a link to another test's agent (in its home, gone now).
    link::reset("here");
    let l = link::get(&spec).await.expect("link to the test agent");
    (home, spec, l)
}

/// The app's own folder for this run (its key, its pairings). `direct::init`
/// takes one for the whole process, so the tests that need an app's key
/// share it, and it stays until the run ends.
fn app_home() -> std::path::PathBuf {
    let dir = std::env::temp_dir().join(format!("kstudio-test-app-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    crate::fleet::direct::init(dir.clone());
    dir
}

/// One runtime for the tests that connect directly: the app's endpoints for
/// direct connections are made once a process, on the runtime that first
/// uses them, and stop with it.
fn direct_runtime() -> &'static tokio::runtime::Runtime {
    static RUNTIME: std::sync::OnceLock<tokio::runtime::Runtime> = std::sync::OnceLock::new();
    RUNTIME.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(4)
            .enable_all()
            .build()
            .expect("a runtime")
    })
}

/// Waits for a pairing to reach `state`.
async fn pairing_reaches(
    views: &mut tokio::sync::watch::Receiver<super::pair::View>,
    state: &str,
) -> super::pair::View {
    let wait = async {
        loop {
            let v = views.borrow_and_update().clone();
            if v.state == state {
                return v;
            }
            assert!(
                !v.finished(),
                "the pairing ended {} ({:?}) waiting for {state}",
                v.state,
                v.error
            );
            views.changed().await.expect("pairing went away");
        }
    };
    tokio::time::timeout(Duration::from_secs(30), wait)
        .await
        .unwrap_or_else(|_| panic!("no {state}"))
}

/// What the stand-in machines trusted (machine, key), and the iPad this app noted (name, key, machines).
type Trusted = Arc<std::sync::Mutex<Vec<(String, String)>>>;
type Noted = Arc<std::sync::Mutex<Option<(String, String, Vec<String>)>>>;

fn pairing_hooks(trusted: Trusted, noted: Noted) -> super::pair::Hooks {
    use futures::FutureExt;
    super::pair::Hooks {
        trust: Box::new(move |id, key| {
            let trusted = trusted.clone();
            async move {
                if id == "forge" {
                    return Err("Couldn't reach the agent on Forge.".to_string());
                }
                trusted.lock().unwrap().push((id.clone(), key));
                let direct = crate::fleet::direct::Paired {
                    fingerprint: "cd".repeat(32),
                    host: "beacon.local".into(),
                    port: 7790,
                    lan: vec!["192.168.1.20".into()],
                    tailnet: Vec::new(),
                };
                Ok(super::pair::Machine {
                    id,
                    name: "Beacon".into(),
                    host: "beacon".into(),
                    direct,
                })
            }
            .boxed()
        }),
        paired: Box::new(move |name, key, ids| *noted.lock().unwrap() = Some((name, key, ids))),
    }
}

/// Pairing an iPad, both sides here: the link, the same code on each, the
/// user's yes, the machines trusting the iPad's own key, and the iPad keeping
/// them. No agent: the machines' side is a stand-in.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
#[ignore]
async fn an_ipad_pairs_once_allowed() {
    use super::pair;
    let server = std::env::var("KSTUDIO_TEST_SHARE_SERVER").expect("set KSTUDIO_TEST_SHARE_SERVER");
    let ipad = app_home();
    let key = crate::fleet::direct::app_fingerprint().unwrap();
    let (trusted, noted) = (
        Arc::new(std::sync::Mutex::new(Vec::new())),
        Arc::new(std::sync::Mutex::new(None)),
    );
    let machines = vec![
        ("beacon".to_string(), "Beacon".to_string()),
        ("forge".to_string(), "Forge".to_string()),
    ];
    let mut views = pair::start(
        &server,
        machines.clone(),
        pairing_hooks(trusted.clone(), noted.clone()),
    )
    .await
    .expect("pairing");
    let link = views.borrow().link.clone();
    assert!(link.starts_with("kstudio://pair"));

    let updates = Arc::new(std::sync::Mutex::new(Vec::new()));
    let (u, l) = (updates.clone(), link.clone());
    let joining = tokio::spawn(async move {
        pair::join(&l, "Test iPad", move |x| u.lock().unwrap().push(x)).await
    });
    let asking = pairing_reaches(&mut views, "asking").await;
    assert_eq!(asking.device.as_deref(), Some("Test iPad"));
    pair::allow(true);
    let (got, failed) = joining.await.unwrap().expect("paired");
    assert_eq!(
        got.iter().map(|m| m.id.as_str()).collect::<Vec<_>>(),
        vec!["beacon"]
    );
    assert_eq!(
        failed.iter().map(|f| f.name.as_str()).collect::<Vec<_>>(),
        vec!["Forge"]
    );
    // Both sides showed the same code.
    let shown = updates.lock().unwrap().iter().find_map(|x| match x {
        pair::Update::Code(c) => Some(c.clone()),
        _ => None,
    });
    assert_eq!(shown, asking.code);
    assert!(updates.lock().unwrap().contains(&pair::Update::Waiting));
    // The machine trusts the iPad's own key, and this app noted the iPad.
    assert_eq!(
        trusted.lock().unwrap().clone(),
        vec![("beacon".to_string(), key.clone())]
    );
    assert_eq!(
        noted.lock().unwrap().clone(),
        Some((
            "Test iPad".to_string(),
            key.clone(),
            vec!["beacon".to_string()]
        ))
    );
    let done = pairing_reaches(&mut views, "done").await;
    assert_eq!(
        (done.paired.clone(), done.failed.len()),
        (vec!["Beacon".to_string()], 1)
    );

    // The iPad keeps them; pairing again keeps the same entry.
    let inventory = ipad.join("config.toml");
    assert_eq!(pair::save(&inventory, &got).unwrap(), vec!["beacon"]);
    assert_eq!(
        crate::fleet::direct::paired("beacon").map(|p| p.port),
        Some(7790)
    );
    assert_eq!(pair::save(&inventory, &got).unwrap(), vec!["beacon"]);
    assert_eq!(
        std::fs::read_to_string(&inventory)
            .unwrap()
            .matches("[[machine]]")
            .count(),
        1
    );

    // Once used, the link is closed.
    for _ in 0..50 {
        if pair::watch().is_none() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert!(pair::join(&link, "Test iPad", |_| {}).await.is_err());

    // Saying no: nothing is trusted.
    trusted.lock().unwrap().clear();
    let mut views = pair::start(
        &server,
        machines,
        pairing_hooks(trusted.clone(), noted.clone()),
    )
    .await
    .expect("pairing");
    let l = views.borrow().link.clone();
    let joining = tokio::spawn(async move { pair::join(&l, "Test iPad", |_| {}).await });
    pairing_reaches(&mut views, "asking").await;
    pair::allow(false);
    assert_eq!(
        joining.await.unwrap().unwrap_err(),
        "你的 Mac 未允许这台 iPad。"
    );
    assert!(trusted.lock().unwrap().is_empty());
    let _ = std::fs::remove_file(ipad.join("config.toml"));
    let _ = crate::fleet::direct::save("beacon", None);
}

/// The agent's `trust`: another app's key, added where direct connections
/// are set up (and only there), without pairing anew. In the test agent's
/// own home, never this computer's.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
#[ignore]
async fn the_agent_trusts_another_app() {
    let (home, _spec, l) = test_machine("trust").await;
    let (mac, ipad) = ("ab".repeat(32), "cd".repeat(32));
    let ask = json!({ "op": "trust", "client": ipad });
    let r = l
        .request(ask.clone(), Duration::from_secs(10))
        .await
        .unwrap();
    assert_eq!(r["ok"], false, "not set up yet: {r}");
    let direct = home.join(".kstudio/direct");
    std::fs::create_dir_all(&direct).unwrap();
    std::fs::write(direct.join("trusted"), format!("{mac}\n")).unwrap();
    let r = l.request(ask, Duration::from_secs(10)).await.unwrap();
    assert_eq!(r["ok"], true, "{r}");
    assert_eq!(r["fingerprint"].as_str().map(str::len), Some(64));
    assert!(r["port"].as_u64().is_some_and(|p| p > 0));
    let trusted = std::fs::read_to_string(direct.join("trusted")).unwrap();
    assert!(
        trusted.contains(&mac) && trusted.contains(&ipad),
        "{trusted}"
    );
    let r = l
        .request(
            json!({ "op": "trust", "client": "nope" }),
            Duration::from_secs(10),
        )
        .await
        .unwrap();
    assert_eq!(r["ok"], false);
    let _ = std::fs::remove_dir_all(&home);
}

/// An app unpaired while it's connected directly is let go within seconds
/// (the listener watches `trusted`), not when it next reconnects. The test
/// agent listens in a home of its own, on a port of its own.
#[test]
#[ignore]
fn an_unpaired_app_is_let_go() {
    direct_runtime().block_on(unpaired_app_is_let_go());
}

async fn unpaired_app_is_let_go() {
    use crate::fleet::direct;
    let agent = std::env::var("KSTUDIO_TEST_AGENT").expect("set KSTUDIO_TEST_AGENT");
    let home = std::env::temp_dir().join(format!("kstudio-unpaired-{}", std::process::id()));
    let dir = home.join(".kstudio/direct");
    std::fs::create_dir_all(&dir).unwrap();
    app_home();
    let app = direct::app_fingerprint().unwrap();
    let port = 47000 + (std::process::id() % 2000) as u16;
    std::fs::write(dir.join("port"), port.to_string()).unwrap();
    std::fs::write(dir.join("trusted"), format!("{app}\n")).unwrap();
    let mut listener = std::process::Command::new(&agent)
        .arg("listen")
        .env("HOME", &home)
        .stderr(std::process::Stdio::null())
        .spawn()
        .unwrap();
    // Its certificate, made as it starts.
    let mut agent_fp = None;
    for _ in 0..50 {
        tokio::time::sleep(Duration::from_millis(100)).await;
        if let Ok(cert) = std::fs::read(dir.join("cert.der")) {
            agent_fp = Some(direct::fingerprint(&cert));
            break;
        }
    }
    let paired = direct::Paired {
        fingerprint: agent_fp.expect("the agent's certificate"),
        host: "127.0.0.1".into(),
        port,
        lan: vec!["127.0.0.1".into()],
        tailnet: Vec::new(),
    };
    let mut conn = Err(String::new());
    for _ in 0..20 {
        conn = direct::connect("unpaired-test", &paired).await;
        if conn.is_ok() {
            break;
        }
        direct::retry_now("unpaired-test");
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
    let conn = conn.unwrap_or_else(|e| panic!("a direct connection: {e}"));
    // Still paired: it stays.
    assert!(
        tokio::time::timeout(Duration::from_secs(6), conn.closed())
            .await
            .is_err()
    );
    std::fs::write(dir.join("trusted"), format!("{}\n", "ef".repeat(32))).unwrap();
    let why = tokio::time::timeout(Duration::from_secs(10), conn.closed())
        .await
        .expect("let go once unpaired");
    assert!(format!("{why}").contains("unpaired"), "{why}");
    let _ = listener.kill();
    let _ = listener.wait();
    let _ = std::fs::remove_dir_all(&home);
}

/// Alerts for an iPad, end to end: a paired app turns them on over its direct
/// link, then hears through the relay (the share server's stub) that an agent
/// worked and is waiting, rang the bell, and exited with an error, sealed
/// with its key. Unpaired, its alerts go.
#[test]
#[ignore]
fn an_ipad_hears_when_an_agent_waits() {
    direct_runtime().block_on(ipad_hears_when_an_agent_waits());
}

async fn ipad_hears_when_an_agent_waits() {
    use crate::fleet::direct;
    use base64::Engine as _;
    let agent = std::env::var("KSTUDIO_TEST_AGENT").expect("set KSTUDIO_TEST_AGENT");
    let server = std::env::var("KSTUDIO_TEST_SHARE_SERVER").expect("set KSTUDIO_TEST_SHARE_SERVER");
    let home = std::env::temp_dir().join(format!("kstudio-alerts-{}", std::process::id()));
    let dir = home.join(".kstudio/direct");
    std::fs::create_dir_all(&dir).unwrap();
    app_home();
    let app = direct::app_fingerprint().unwrap();
    let port = 45000 + (std::process::id() % 2000) as u16;
    std::fs::write(dir.join("port"), port.to_string()).unwrap();
    std::fs::write(dir.join("trusted"), format!("{app}\n")).unwrap();
    let mut listener = std::process::Command::new(&agent)
        .arg("listen")
        .env("HOME", &home)
        .stderr(std::process::Stdio::null())
        .spawn()
        .unwrap();
    let mut agent_fp = None;
    for _ in 0..50 {
        tokio::time::sleep(Duration::from_millis(100)).await;
        if let Ok(cert) = std::fs::read(dir.join("cert.der")) {
            agent_fp = Some(direct::fingerprint(&cert));
            break;
        }
    }
    let paired = direct::Paired {
        fingerprint: agent_fp.expect("the agent's certificate"),
        host: "127.0.0.1".into(),
        port,
        lan: vec!["127.0.0.1".into()],
        tailnet: Vec::new(),
    };
    direct::save("alerts-test", Some(paired)).unwrap();
    let spec: MachineSpec =
        toml::from_str("name = \"Alerts\"\nid = \"alerts-test\"\nhost = \"alerts.invalid\"")
            .unwrap();
    let mut l = None;
    for _ in 0..20 {
        if let Some(found) = link::current_or_direct(&spec).await {
            l = Some(found);
            break;
        }
        direct::retry_now("alerts-test");
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
    let l = l.expect("a direct link");

    let http = reqwest::Client::new();
    let device: serde_json::Value = http
        .post(format!("{server}/push/v1/devices"))
        .json(&json!({ "token": "ab".repeat(32), "env": "sandbox" }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    let key = [9u8; 32];
    let set = json!({ "relay": server, "to": device["id"], "key": base64::engine::general_purpose::STANDARD.encode(key), "machine_id": "alerts-test", "machine": "Alerts" });
    let r = l
        .request(json!({ "op": "push", "set": set }), Duration::from_secs(10))
        .await
        .unwrap();
    assert_eq!(
        (r["ok"].as_bool(), r["set"].as_bool()),
        (Some(true), Some(true)),
        "{r}"
    );
    assert!(
        std::fs::read_to_string(dir.join("push.json"))
            .unwrap()
            .contains(&app)
    );

    // What the relay got for one session, opened with the key.
    let sent = |collapse: &'static str| {
        let http = http.clone();
        let server = server.clone();
        async move {
            for _ in 0..60 {
                let all: serde_json::Value = http
                    .get(format!("{server}/push/v1/sent"))
                    .send()
                    .await
                    .unwrap()
                    .json()
                    .await
                    .unwrap();
                if let Some(p) = all["sent"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .rev()
                    .find(|p| p["collapse"] == collapse)
                {
                    let sealed = base64::engine::general_purpose::STANDARD
                        .decode(p["alert"].as_str().unwrap())
                        .unwrap();
                    let open = ring::aead::LessSafeKey::new(
                        ring::aead::UnboundKey::new(&ring::aead::CHACHA20_POLY1305, &key).unwrap(),
                    );
                    let mut data = sealed[12..].to_vec();
                    let plain = open
                        .open_in_place(
                            ring::aead::Nonce::try_assume_unique_for_key(&sealed[..12]).unwrap(),
                            ring::aead::Aad::empty(),
                            &mut data,
                        )
                        .unwrap();
                    return serde_json::from_slice::<serde_json::Value>(plain).unwrap();
                }
                tokio::time::sleep(Duration::from_millis(500)).await;
            }
            panic!("no alert for {collapse}");
        }
    };
    let r = l
        .request(
            json!({ "op": "push", "test": true }),
            Duration::from_secs(15),
        )
        .await
        .unwrap();
    assert_eq!(r["ok"], true, "{r}");
    let test = sent("test").await;
    assert_eq!(
        (test["kind"].as_str(), test["machine"].as_str()),
        (Some("test"), Some("Alerts"))
    );

    let cwd = home.display().to_string();
    for (name, title, run) in [
        (
            "claude-works",
            "Checkout fix",
            "for i in 1 2 3 4 5 6; do echo working $i; sleep 1; done; sleep 120",
        ),
        ("codex-rings", "Rings", "sleep 3; printf '\\a'; sleep 120"),
        ("claude-fails", "Fails", "sleep 3; exit 3"),
    ] {
        let r = l.request(json!({ "op": "start", "name": name, "title": title, "agent": name.split('-').next(), "cwd": cwd, "cols": 80, "rows": 24, "run": run }), Duration::from_secs(15)).await.unwrap();
        assert_eq!(r["ok"], true, "{r}");
    }
    let waiting = sent("claude-works").await;
    assert_eq!(
        (
            waiting["kind"].as_str(),
            waiting["title"].as_str(),
            waiting["agent"].as_str(),
            waiting["machine_id"].as_str()
        ),
        (
            Some("waiting"),
            Some("Checkout fix"),
            Some("claude"),
            Some("alerts-test")
        ),
        "{waiting}"
    );
    assert_eq!(sent("codex-rings").await["kind"], "bell");
    let failed = sent("claude-fails").await;
    assert_eq!(
        (failed["kind"].as_str(), failed["code"].as_i64()),
        (Some("exited"), Some(3)),
        "{failed}"
    );

    // Unpaired: its alerts go within seconds.
    std::fs::write(dir.join("trusted"), format!("{}\n", "ef".repeat(32))).unwrap();
    let mut gone = false;
    for _ in 0..20 {
        tokio::time::sleep(Duration::from_millis(500)).await;
        if !dir.join("push.json").exists() {
            gone = true;
            break;
        }
    }
    assert!(gone, "push.json outlived the pairing");
    for name in ["claude-works", "codex-rings", "claude-fails"] {
        let _ = std::process::Command::new(&agent)
            .arg("ctl")
            .env("HOME", &home)
            .stdin(std::process::Stdio::piped())
            .stdout(std::process::Stdio::null())
            .spawn()
            .map(|mut c| {
                use std::io::Write as _;
                let _ = c.stdin.take().map(|mut i| {
                    i.write_all(json!({ "op": "stop", "name": name }).to_string().as_bytes())
                });
                let _ = c.wait();
            });
    }
    let _ = listener.kill();
    let _ = listener.wait();
    let _ = direct::save("alerts-test", None);
    let _ = std::fs::remove_dir_all(&home);
}
