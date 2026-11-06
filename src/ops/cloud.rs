//! Cloud machine operations: create a droplet and make it one of your machines,
//! power it off or on, destroy it; and the idle watch that warns, powers off
//! or destroys machines nobody is using (as the user chose in Settings › Cloud).

use std::collections::HashMap;
use std::sync::Arc;
use std::sync::Mutex;
use std::time::Duration;

use chrono::{DateTime, Utc};

use super::NewMachine;
use super::inventory_edit;
use crate::cloud::digitalocean::{Client, same_key};
use crate::cloud::{
    CloudCreate, CloudOptions, TAILSCALE_KEY, auth, nearest_region, secrets, setup, usage,
};
use crate::config::{CloudRef, MachineSpec};
use crate::fleet::Engine;

/// When each cloud machine was last in use (this run of the app), and the ones
/// the idle watch already acted on.
#[derive(Default)]
pub struct IdleState {
    pub last_active: HashMap<String, DateTime<Utc>>,
    #[cfg_attr(not(feature = "gui"), allow(dead_code))]
    acted: std::collections::HashSet<String>,
}

pub static IDLE: Mutex<Option<IdleState>> = Mutex::new(None);

enum CloudClient {
    DigitalOcean(Client),
    Aliyun(crate::cloud::aliyun::Client),
}

struct CloudInstance {
    status: String,
    ipv4: Option<String>,
}

impl CloudClient {
    async fn instance(&self, cloud: &CloudRef) -> Result<CloudInstance, String> {
        match self {
            Self::DigitalOcean(client) => {
                let id = cloud
                    .id
                    .parse::<u64>()
                    .map_err(|_| format!("无效的 DigitalOcean Droplet ID“{}”。", cloud.id))?;
                let d = client.droplet(id).await?;
                Ok(CloudInstance {
                    status: d.status,
                    ipv4: d.ipv4,
                })
            }
            Self::Aliyun(client) => {
                let i = client.instance(&cloud.region, &cloud.id).await?;
                Ok(CloudInstance {
                    status: match i.status.as_str() {
                        "Running" => "active",
                        "Stopped" => "off",
                        other => other,
                    }
                    .into(),
                    ipv4: i.ipv4,
                })
            }
        }
    }

    async fn delete(&self, cloud: &CloudRef) -> Result<(), String> {
        match self {
            Self::DigitalOcean(client) => {
                let id = cloud
                    .id
                    .parse::<u64>()
                    .map_err(|_| format!("无效的 DigitalOcean Droplet ID“{}”。", cloud.id))?;
                client.delete_droplet(id).await
            }
            Self::Aliyun(client) => client.delete_instance(&cloud.region, &cloud.id).await,
        }
    }

    async fn action(&self, cloud: &CloudRef, on: bool, force: bool) -> Result<(), String> {
        match self {
            Self::DigitalOcean(client) => {
                let id = cloud
                    .id
                    .parse::<u64>()
                    .map_err(|_| format!("无效的 DigitalOcean Droplet ID“{}”。", cloud.id))?;
                let action = match (on, force) {
                    (true, _) => "power_on",
                    (false, false) => "shutdown",
                    (false, true) => "power_off",
                };
                client.droplet_action(id, action).await
            }
            Self::Aliyun(client) => {
                client
                    .instance_action(&cloud.region, &cloud.id, on, force)
                    .await
            }
        }
    }
}

impl Engine {
    async fn do_client(&self) -> Result<Client, String> {
        let method = self.settings().cloud.digitalocean_auth;
        auth::token(&method, &self.paths().dir)
            .await
            .map(Client::new)
    }

    async fn aliyun_client(&self) -> Result<crate::cloud::aliyun::Client, String> {
        crate::cloud::aliyun::credentials(&self.paths().dir).map(crate::cloud::aliyun::Client::new)
    }

    async fn cloud_client(&self, provider: &str) -> Result<CloudClient, String> {
        match provider {
            crate::cloud::ALIYUN => self.aliyun_client().await.map(CloudClient::Aliyun),
            crate::cloud::DIGITALOCEAN => self.do_client().await.map(CloudClient::DigitalOcean),
            other => Err(format!("不支持的云服务提供商“{other}”。")),
        }
    }

    /// The account, regions, sizes and defaults for the selected provider.
    pub async fn cloud_options(self: &Arc<Self>) -> CloudOptions {
        let provider = self.settings().cloud.provider;
        self.cloud_options_for(&provider, None).await
    }

    /// Reads a provider catalog. Alibaba Cloud prices and networks are regional,
    /// so the dialog asks again when its region or zone changes.
    pub async fn cloud_options_for(
        self: &Arc<Self>,
        provider: &str,
        region: Option<&str>,
    ) -> CloudOptions {
        match provider {
            crate::cloud::ALIYUN => self.aliyun_options(region, None).await,
            _ => self.digitalocean_options().await,
        }
    }

    pub async fn cloud_options_in_zone(
        self: &Arc<Self>,
        provider: &str,
        region: Option<&str>,
        zone: Option<&str>,
    ) -> CloudOptions {
        match provider {
            crate::cloud::ALIYUN => self.aliyun_options(region, zone).await,
            _ => self.digitalocean_options().await,
        }
    }

    async fn digitalocean_options(self: &Arc<Self>) -> CloudOptions {
        let settings = self.settings().cloud;
        let dir = self.paths().dir.clone();
        let mut out = CloudOptions {
            provider: crate::cloud::DIGITALOCEAN.into(),
            method: settings.digitalocean_auth.clone(),
            signed_in: auth::signed_in(&settings.digitalocean_auth, &dir),
            oauth_available: auth::oauth_available(),
            default_size: settings.size.clone(),
            currency: "USD".into(),
            ssh_key: crate::probe::default_ssh_key(),
            ..Default::default()
        };
        if self.demo_world().is_some() {
            return demo_options(out);
        }
        if !out.signed_in {
            return out;
        }
        let client = match self.do_client().await {
            Ok(c) => c,
            Err(e) => {
                out.error = Some(e);
                return out;
            }
        };
        let (account, regions, sizes) =
            tokio::join!(client.account(), client.regions(), client.sizes());
        match (account, regions, sizes) {
            (Ok(a), Ok(r), Ok(s)) => {
                out.account = Some(a);
                out.sizes = s
                    .into_iter()
                    .filter(|s| {
                        ["s-", "g-", "c-"].iter().any(|p| s.slug.starts_with(p))
                            && s.memory_mb >= 1024
                    })
                    .collect();
                let on_offer: Vec<String> = r
                    .iter()
                    .map(|r| r.slug.clone())
                    .filter(|slug| crate::cloud::offered(&out.sizes, slug).next().is_some())
                    .collect();
                let offset = chrono::Local::now().offset().local_minus_utc() / 3600;
                out.default_region = Some(settings.region.clone())
                    .filter(|r| on_offer.contains(r))
                    .or_else(|| nearest_region(offset, &on_offer))
                    .unwrap_or_default();
                let mut there = crate::cloud::offered(&out.sizes, &out.default_region);
                if !crate::cloud::offered(&out.sizes, &out.default_region)
                    .any(|s| s.slug == out.default_size)
                {
                    out.default_size = there.next().map(|s| s.slug.clone()).unwrap_or_default();
                }
                out.regions = r;
            }
            (a, r, s) => out.error = a.err().or(r.err()).or(s.err()),
        }
        out
    }

    async fn aliyun_options(
        self: &Arc<Self>,
        region: Option<&str>,
        zone: Option<&str>,
    ) -> CloudOptions {
        let settings = self.settings().cloud;
        let selected = settings.aliyun.clone();
        let dir = self.paths().dir.clone();
        let mut out = CloudOptions {
            provider: crate::cloud::ALIYUN.into(),
            method: "access_key".into(),
            signed_in: crate::cloud::aliyun::signed_in(&dir),
            default_region: selected.region.clone(),
            default_zone: selected.zone.clone(),
            default_size: selected.size.clone(),
            default_image: selected.image.clone(),
            default_vpc: selected.vpc.clone(),
            default_vswitch: selected.vswitch.clone(),
            default_security_group: selected.security_group.clone(),
            system_disk_category: selected.system_disk_category.clone(),
            system_disk_size: selected.system_disk_size,
            internet_max_bandwidth_out: selected.internet_max_bandwidth_out,
            currency: "CNY".into(),
            ssh_key: crate::probe::default_ssh_key(),
            ..Default::default()
        };
        if self.demo_world().is_some() {
            out.error = Some("演示模式不提供真实的阿里云目录。".into());
            return out;
        }
        if !out.signed_in {
            return out;
        }
        let client = match self.aliyun_client().await {
            Ok(client) => client,
            Err(e) => {
                out.error = Some(e);
                return out;
            }
        };
        let requested_region = region.unwrap_or(&selected.region);
        let requested_zone = zone.unwrap_or(&selected.zone);
        match client
            .catalog(requested_region, requested_zone, &selected.size, &selected)
            .await
        {
            Ok(catalog) => {
                out.account = Some(catalog.account);
                out.regions = catalog.regions;
                out.zones = catalog.zones;
                out.sizes = catalog.sizes;
                out.images = catalog.images;
                out.vpcs = catalog.vpcs;
                out.vswitches = catalog.vswitches;
                out.security_groups = catalog.security_groups;
                out.default_region = catalog.region;
                out.default_zone = catalog.zone;
                out.default_size = catalog.size;
                out.default_image = catalog.image;
                out.currency = catalog.currency;
                out.default_vpc = out
                    .vpcs
                    .iter()
                    .find(|v| v.id == selected.vpc)
                    .or_else(|| out.vpcs.first())
                    .map(|v| v.id.clone())
                    .unwrap_or_default();
                out.default_vswitch = out
                    .vswitches
                    .iter()
                    .find(|v| {
                        v.id == selected.vswitch
                            && v.zone_id == out.default_zone
                            && v.vpc_id == out.default_vpc
                    })
                    .or_else(|| {
                        out.vswitches
                            .iter()
                            .find(|v| v.zone_id == out.default_zone && v.vpc_id == out.default_vpc)
                    })
                    .map(|v| v.id.clone())
                    .unwrap_or_default();
                out.default_security_group = out
                    .security_groups
                    .iter()
                    .find(|g| g.id == selected.security_group && g.vpc_id == out.default_vpc)
                    .or_else(|| {
                        out.security_groups
                            .iter()
                            .find(|g| g.vpc_id == out.default_vpc)
                    })
                    .map(|g| g.id.clone())
                    .unwrap_or_default();
                if out.vpcs.is_empty() || out.vswitches.is_empty() || out.security_groups.is_empty()
                {
                    out.error = Some(format!(
                        "{} 需要同一 VPC 下的 vSwitch 和安全组；请先在阿里云控制台创建，并仅允许可信来源访问 SSH。",
                        out.default_region
                    ));
                }
            }
            Err(e) => out.error = Some(e),
        }
        out
    }

    /// Creates an instance, waits for cloud-init, and adds it to the machines.
    pub fn cloud_create(self: &Arc<Self>, mut req: CloudCreate) -> Result<u64, String> {
        if self.demo_world().is_some() {
            return Err("演示模式不能创建云机器。".into());
        }
        let name = req.name.trim().to_string();
        if name.is_empty() || name.len() > 60 {
            return Err("请为机器命名（最多 60 个字符）。".into());
        }
        if self
            .current()
            .machines
            .iter()
            .any(|m| m.name.eq_ignore_ascii_case(&name))
        {
            return Err(format!("已存在名为“{name}”的机器。"));
        }
        let key_path = crate::probe::default_ssh_key()
            .ok_or("此电脑上没有可用于登录的 SSH 密钥，请使用 `ssh-keygen -t ed25519` 创建。")?;
        let settings = self.settings().cloud;
        let extras = req.install.take().unwrap_or(settings.install);
        if let Some(bad) = extras
            .iter()
            .find(|e| !setup::EXTRAS.iter().any(|(id, _)| id == e))
        {
            return Err(format!(
                "KStudio 不知道如何安装“{bad}”。支持：{}。",
                setup::EXTRAS
                    .iter()
                    .map(|(id, _)| *id)
                    .collect::<Vec<_>>()
                    .join(", ")
            ));
        }
        req.name = name.clone();
        let provider = req.provider.clone().unwrap_or(settings.provider);
        if ![crate::cloud::DIGITALOCEAN, crate::cloud::ALIYUN].contains(&provider.as_str()) {
            return Err(format!("不支持的云服务提供商“{provider}”。"));
        }
        req.provider = Some(provider.clone());
        let op = self.begin_op(
            "cloud-create",
            format!("在{}上创建 {name}", crate::cloud::provider_name(&provider)),
            None,
            None,
        );
        let me = self.clone();
        self.runtime().spawn(async move {
            let result = me.run_cloud_create(op, req, key_path, extras).await;
            super::finish(&me, op, result);
        });
        Ok(op)
    }

    async fn run_cloud_create(
        self: &Arc<Self>,
        op: u64,
        req: CloudCreate,
        key_path: String,
        extras: Vec<String>,
    ) -> Result<(), String> {
        let name = req.name;
        let provider = req
            .provider
            .unwrap_or_else(|| crate::cloud::DIGITALOCEAN.into());
        let options = self
            .cloud_options_in_zone(&provider, req.region.as_deref(), req.zone.as_deref())
            .await;
        if let Some(e) = options.error {
            return Err(e);
        }
        let region = req
            .region
            .filter(|r| !r.is_empty())
            .unwrap_or(options.default_region.clone());
        let size = req
            .size
            .filter(|s| !s.is_empty())
            .unwrap_or(options.default_size.clone());
        let size_info = options
            .sizes
            .iter()
            .find(|s| s.slug == size)
            .ok_or_else(|| {
                format!(
                    "{}没有“{size}”这一可用规格。",
                    crate::cloud::provider_name(&provider)
                )
            })?;
        if !size_info.regions.contains(&region) {
            return Err(format!("{size} 在 {region} 不可用，请选择其他规格或区域。"));
        }
        let client = self.cloud_client(&provider).await?;
        let home = dirs::home_dir().ok_or("找不到用户主目录")?;
        let public_key = std::fs::read_to_string(home.join(key_path.trim_start_matches("~/")))
            .map_err(|e| format!("Couldn't read {key_path}: {e}"))?;
        let user = setup::user_name(
            &std::env::var("USER")
                .or_else(|_| std::env::var("USERNAME"))
                .unwrap_or_default(),
        );
        let mut instance_name = crate::util::slug(&name);
        if instance_name.is_empty() {
            instance_name = "kstudio".into();
        }
        let symbol = crate::cloud::currency_symbol(&options.currency);
        self.op_log(
            op,
            format!(
                "▸ 正在 {region} 创建 {instance_name}（{size}，{symbol}{:.3}/小时）",
                size_info.price_hourly
            ),
        );
        let id = match &client {
            CloudClient::DigitalOcean(client) => {
                let keys = client.ssh_keys().await?;
                let key = match keys
                    .into_iter()
                    .find(|k| same_key(&k.public_key, &public_key))
                {
                    Some(k) => k,
                    None => {
                        self.op_log(
                            op,
                            format!("▸ 正在将 {key_path} 添加到你的 DigitalOcean 账户"),
                        );
                        client
                            .add_ssh_key(
                                &format!("KStudio · {}", crate::config::local_hostname()),
                                public_key.trim(),
                            )
                            .await?
                    }
                };
                client
                    .create_droplet(
                        &instance_name,
                        &region,
                        &size,
                        key.id,
                        &setup::script(&user, &extras),
                    )
                    .await?
                    .id
                    .to_string()
            }
            CloudClient::Aliyun(client) => {
                let zone = req
                    .zone
                    .filter(|v| !v.is_empty())
                    .unwrap_or(options.default_zone.clone());
                let image = req
                    .image
                    .filter(|v| !v.is_empty())
                    .unwrap_or(options.default_image.clone());
                let vpc = req
                    .vpc
                    .filter(|v| !v.is_empty())
                    .unwrap_or(options.default_vpc.clone());
                let vswitch = req
                    .vswitch
                    .filter(|v| !v.is_empty())
                    .unwrap_or(options.default_vswitch.clone());
                let security_group = req
                    .security_group
                    .filter(|v| !v.is_empty())
                    .unwrap_or(options.default_security_group.clone());
                if !options.images.iter().any(|i| i.id == image) {
                    return Err("请选择阿里云返回的 Ubuntu 22.04／24.04 公共镜像。".into());
                }
                let switch = options
                    .vswitches
                    .iter()
                    .find(|v| v.id == vswitch)
                    .ok_or("请选择有效的 vSwitch。")?;
                if switch.zone_id != zone || switch.vpc_id != vpc {
                    return Err("vSwitch 必须与所选可用区和 VPC 一致。".into());
                }
                if !options
                    .security_groups
                    .iter()
                    .any(|g| g.id == security_group && g.vpc_id == vpc)
                {
                    return Err("安全组必须与 vSwitch 属于同一 VPC。".into());
                }
                let disk_size = req.system_disk_size.unwrap_or(options.system_disk_size);
                let bandwidth = req
                    .internet_max_bandwidth_out
                    .unwrap_or(options.internet_max_bandwidth_out);
                if !(20..=2048).contains(&disk_size) || !(1..=100).contains(&bandwidth) {
                    return Err("系统盘须为 20–2048 GB，公网出带宽须为 1–100 Mbit/s。".into());
                }
                client
                    .create_instance(&crate::cloud::aliyun::CreateInstance {
                        name: instance_name,
                        region: region.clone(),
                        zone,
                        size: size.clone(),
                        image,
                        vswitch,
                        security_group,
                        system_disk_category: req
                            .system_disk_category
                            .unwrap_or(options.system_disk_category.clone()),
                        system_disk_size: disk_size,
                        internet_max_bandwidth_out: bandwidth,
                        user_data: setup::script_with_key(&user, &extras, Some(&public_key)),
                    })
                    .await?
                    .id
            }
        };
        let cloud = CloudRef {
            provider: provider.clone(),
            id,
            region: region.clone(),
            size: size.clone(),
            price_hourly: size_info.price_hourly,
            created_at: Utc::now().to_rfc3339(),
        };

        self.op_log(op, "▸ 正在等待其启动和公网地址");
        let mut ip = None;
        for _ in 0..90 {
            tokio::time::sleep(Duration::from_secs(4)).await;
            let instance = client.instance(&cloud).await?;
            if instance.status == "active" && instance.ipv4.is_some() {
                ip = instance.ipv4;
                break;
            }
        }
        let ip = ip.ok_or_else(|| {
            format!(
                "未能在 6 分钟内启动。实例仍在你的{}账户中；如不需要，请在那里销毁。",
                crate::cloud::provider_name(&provider)
            )
        })?;
        self.op_log(op, format!("✓ 已启动，地址为 {ip}"));

        let machine_id = self.add_machine(NewMachine {
            name: name.clone(),
            host: format!("{user}@{ip}"),
            port: None,
        })?;
        let edit = |text: &str| inventory_edit::set_machine_cloud(text, &machine_id, Some(&cloud));
        inventory_edit::edit_file(self.inventory_path(), edit)?;
        self.reload_inventory_now();

        self.op_log(op, "▸ 正在初始化（需要几分钟）");
        let spec = self
            .machine(&machine_id)
            .map(|(s, _)| s)
            .ok_or("新机器从 config.toml 中消失了。")?;
        self.wait_for_setup(op, &spec, Duration::from_secs(20 * 60))
            .await?;

        if setup::resolve(&extras).contains(&"tailscale") {
            self.join_tailnet(op, &spec).await;
        }

        self.op_log(op, "▸ 正在安装 KStudio 代理");
        self.run_check(Some(vec![machine_id.clone()])).await;
        let probe = self.machine(&machine_id).and_then(|(_, p)| p);
        match crate::fleet::sessions::agent::ensure(&spec, probe.as_ref()).await {
            Ok(()) => self.op_log(op, "✓ 代理已安装"),
            Err(e) => self.op_log(
                op,
                format!("！代理尚未安装成功（{e}）；打开终端时 KStudio 会重试"),
            ),
        }
        self.op_log(op, format!("✓ {name} 已就绪"));
        Ok(())
    }

    /// Polls the new machine until its setup script finishes, logging each step once.
    async fn wait_for_setup(
        self: &Arc<Self>,
        op: u64,
        spec: &MachineSpec,
        timeout: Duration,
    ) -> Result<(), String> {
        let started = std::time::Instant::now();
        let mut seen = String::new();
        let check = format!(
            "if [ -f {} ]; then echo kstudio-ready; fi; grep -E '^kstudio-(step|warn):' {} 2>/dev/null | tail -n 4",
            setup::READY,
            setup::LOG
        );
        while started.elapsed() < timeout {
            tokio::time::sleep(Duration::from_secs(6)).await;
            let Ok(out) = tokio::process::Command::new("ssh")
                .args(crate::probe::ssh_args(spec))
                .arg(&check)
                .output()
                .await
            else {
                continue;
            };
            if !out.status.success() {
                continue; // Not answering ssh yet.
            }
            let text = String::from_utf8_lossy(&out.stdout).to_string();
            for line in text.lines() {
                if let Some(step) = line
                    .strip_prefix("kstudio-step: ")
                    .or(line.strip_prefix("kstudio-warn: "))
                {
                    if !seen.contains(&format!("|{step}|")) {
                        seen.push_str(&format!("|{step}|"));
                        let mark = if line.starts_with("kstudio-warn") {
                            "!"
                        } else {
                            "▸"
                        };
                        self.op_log(op, format!("  {mark} {step}"));
                    }
                }
            }
            if text.contains("kstudio-ready") {
                return Ok(());
            }
        }
        Err(format!(
            "初始化未在 {} 分钟内完成。机器已添加，请检查其上的 {}。",
            timeout.as_secs() / 60,
            setup::LOG
        ))
    }

    /// Joins the machine to the user's tailnet: with the saved auth key, or by
    /// opening Tailscale's approval page in the browser here.
    async fn join_tailnet(self: &Arc<Self>, op: u64, spec: &MachineSpec) {
        let hostname = crate::util::slug(&spec.name);
        match secrets::get(&self.paths().dir, TAILSCALE_KEY) {
            Some(key) => {
                let mut cmd = tokio::process::Command::new("ssh");
                cmd.args(crate::probe::ssh_args(spec)).arg(format!(
                    "sudo tailscale up --auth-key=file:/dev/stdin --hostname={hostname}"
                ));
                cmd.stdin(std::process::Stdio::piped())
                    .stdout(std::process::Stdio::null())
                    .stderr(std::process::Stdio::piped());
                let joined = match cmd.spawn() {
                    Ok(mut child) => {
                        if let Some(mut stdin) = child.stdin.take() {
                            use tokio::io::AsyncWriteExt;
                            let _ = stdin.write_all(key.as_bytes()).await;
                        }
                        child
                            .wait_with_output()
                            .await
                            .map(|o| o.status.success())
                            .unwrap_or(false)
                    }
                    Err(_) => false,
                };
                self.op_log(
                    op,
                    if joined {
                        "✓ 已加入你的 Tailscale 网络"
                    } else {
                        "！无法使用已保存的密钥加入你的 Tailscale 网络"
                    },
                );
            }
            None => {
                // No key: start the login and hand its approval link to the browser.
                let script = format!(
                    "sudo sh -c 'nohup tailscale up --hostname={hostname} >/tmp/kstudio-tailscale.log 2>&1 &'; sleep 4; grep -o 'https://login.tailscale.com/[^ ]*' /tmp/kstudio-tailscale.log | head -n 1"
                );
                let out = tokio::process::Command::new("ssh")
                    .args(crate::probe::ssh_args(spec))
                    .arg(script)
                    .output()
                    .await;
                match out.ok().map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string()).filter(|u| u.starts_with("https://")) {
                    Some(url) => {
                        self.op_log(op, "▸ 请在浏览器中授权，以加入你的 Tailscale 网络");
                        crate::util::open_url(&url);
                    }
                    None => self.op_log(op, "！Tailscale 已安装；请在该机器上运行 `sudo tailscale up` 加入你的 Tailscale 网络"),
                }
            }
        }
    }

    /// Destroys a cloud instance and removes it from KStudio.
    pub fn cloud_destroy(self: &Arc<Self>, machine_id: &str) -> Result<u64, String> {
        let (spec, _) = self
            .machine(machine_id)
            .ok_or("此机器已不在 KStudio 中。")?;
        let cloud = spec
            .cloud
            .clone()
            .ok_or_else(|| format!("{} 不是 KStudio 创建的云机器。", spec.name))?;
        if self.machine_busy(&spec.id) {
            return Err("此机器上仍有一项操作正在运行，请等待其完成。".into());
        }
        if self.demo_world().is_some() {
            return Err("演示模式不能销毁云机器。".into());
        }
        let op = self.begin_op(
            "cloud-destroy",
            format!("销毁 {}", spec.name),
            Some(spec.id.clone()),
            None,
        );
        let me = self.clone();
        self.runtime().spawn(async move {
            let result = async {
                let client = me.cloud_client(&cloud.provider).await?;
                me.op_log(
                    op,
                    format!(
                        "▸ 正在从{}删除实例 {}",
                        crate::cloud::provider_name(&cloud.provider),
                        cloud.id
                    ),
                );
                client.delete(&cloud).await?;
                me.record_destroyed(
                    &spec.id,
                    crate::config::DestroyedCloud {
                        name: spec.name.clone(),
                        cloud: cloud.clone(),
                        destroyed_at: Utc::now(),
                    },
                );
                me.op_log(op, format!("▸ 正在从 config.toml 移除 {}", spec.name));
                me.forget_machine(&spec.id)?;
                if let Some(ip) = spec.host.rsplit('@').next() {
                    let _ = tokio::process::Command::new("ssh-keygen")
                        .args(["-R", ip])
                        .output()
                        .await;
                }
                me.op_log(op, "✓ 已销毁；独立快照、EIP 等未随实例删除的资源仍可能计费");
                Ok(())
            }
            .await;
            super::finish(&me, op, result);
        });
        Ok(op)
    }

    /// Powers a cloud machine off (cleanly) or on.
    pub fn cloud_power(self: &Arc<Self>, machine_id: &str, on: bool) -> Result<u64, String> {
        let (spec, _) = self
            .machine(machine_id)
            .ok_or("此机器已不在 KStudio 中。")?;
        let cloud = spec
            .cloud
            .clone()
            .ok_or_else(|| format!("{} 不是 KStudio 创建的云机器。", spec.name))?;
        if self.machine_busy(&spec.id) {
            return Err("此机器上仍有一项操作正在运行，请等待其完成。".into());
        }
        if self.demo_world().is_some() {
            return Err("演示模式不能启动或关闭云机器。".into());
        }
        let title = format!("{} {}", if on { "开机" } else { "关机" }, spec.name);
        let op = self.begin_op(
            if on {
                "cloud-power-on"
            } else {
                "cloud-power-off"
            },
            title,
            Some(spec.id.clone()),
            None,
        );
        let me = self.clone();
        self.runtime().spawn(async move {
            let result = me.run_cloud_power(op, &spec, cloud, on).await;
            super::finish(&me, op, result);
        });
        Ok(op)
    }

    /// Best-effort provider power refresh for a machine that didn't answer SSH.
    pub(crate) async fn refresh_droplet_status(
        self: &Arc<Self>,
        machine_id: &str,
        cloud: CloudRef,
    ) {
        let Ok(client) = self.cloud_client(&cloud.provider).await else {
            return;
        };
        if let Ok(instance) = client.instance(&cloud).await {
            self.set_droplet_status(machine_id, &instance.status);
        }
    }

    async fn run_cloud_power(
        self: &Arc<Self>,
        op: u64,
        spec: &MachineSpec,
        cloud: CloudRef,
        on: bool,
    ) -> Result<(), String> {
        let client = self.cloud_client(&cloud.provider).await?;
        let want = if on { "active" } else { "off" };
        if client.instance(&cloud).await?.status == want {
            self.set_droplet_status(&spec.id, want);
            self.op_log(
                op,
                if on {
                    "机器已处于开机状态。"
                } else {
                    "机器已处于关机状态。"
                },
            );
        } else {
            self.op_log(
                op,
                if on {
                    "▸ 正在开机"
                } else {
                    "▸ 正在关机"
                },
            );
            client.action(&cloud, on, false).await?;
            let started = std::time::Instant::now();
            let mut forced = false;
            loop {
                tokio::time::sleep(Duration::from_secs(4)).await;
                if client
                    .instance(&cloud)
                    .await
                    .is_ok_and(|i| i.status == want)
                {
                    self.set_droplet_status(&spec.id, want);
                    break;
                }
                let waited = started.elapsed();
                if !on && !forced && waited > Duration::from_secs(60) {
                    self.op_log(op, "！未能在 1 分钟内正常关机，正在强制关机");
                    client.action(&cloud, false, true).await?;
                    forced = true;
                }
                if waited > Duration::from_secs(180) {
                    return Err(format!(
                        "{} 未在 3 分钟内报告其已{}。",
                        crate::cloud::provider_name(&cloud.provider),
                        if on { "开机" } else { "关机" }
                    ));
                }
            }
        }
        if on {
            self.op_log(op, "▸ 正在等待其响应 SSH");
            let started = std::time::Instant::now();
            loop {
                let ok = crate::ops::remote::answers(spec).await;
                if ok {
                    break;
                }
                if started.elapsed() > Duration::from_secs(120) {
                    return Err("机器已开机，但在 2 分钟内未响应 SSH。".into());
                }
                tokio::time::sleep(Duration::from_secs(4)).await;
            }
        }
        self.run_check(Some(vec![spec.id.clone()])).await;
        self.op_log(
            op,
            if on {
                format!("✓ {} 已开机", spec.name)
            } else {
                format!(
                    "✓ {} 已关机（销毁前 {} 仍会计费）",
                    spec.name,
                    crate::cloud::provider_name(&cloud.provider)
                )
            },
        );
        Ok(())
    }

    /// What the cloud machines cost: each one (destroyed ones this month
    /// too), the totals, and the account's bill when the sign-in may read it.
    pub async fn cloud_usage(self: &Arc<Self>) -> usage::CloudUsage {
        let provider = self.settings().cloud.provider;
        let now = Utc::now();
        let month = usage::month_start(now);
        let snap = self.current();
        let mut machines = Vec::new();
        let mut if_kept = 0.;
        for m in &snap.machines {
            let Some(c) = &m.cloud else { continue };
            if c.provider != provider {
                continue;
            }
            let created = c.created_at.unwrap_or(now);
            if_kept += usage::month_if_kept_for(&provider, c.price_hourly, created, now);
            machines.push(usage::UsageLine {
                machine_id: Some(m.id.clone()),
                name: m.name.clone(),
                region: c.region.clone(),
                size: c.size.clone(),
                power: c.power.clone(),
                price_hourly: c.price_hourly,
                price_monthly: usage::monthly_price_for(&provider, c.price_hourly),
                created_at: c.created_at,
                destroyed_at: None,
                this_month: usage::cost_in_month_for(
                    &provider,
                    c.price_hourly,
                    created,
                    None,
                    month,
                    now,
                ),
                since_created: usage::cost_since_for(&provider, c.price_hourly, created, None, now),
            });
        }
        let hourly_now = machines.iter().fold(0., |t, l| t + l.price_hourly);
        for h in self.cloud_history() {
            if h.cloud.provider != provider {
                continue;
            }
            let created = DateTime::parse_from_rfc3339(&h.cloud.created_at)
                .map(|t| t.with_timezone(&Utc))
                .unwrap_or(h.destroyed_at);
            let this_month = usage::cost_in_month_for(
                &provider,
                h.cloud.price_hourly,
                created,
                Some(h.destroyed_at),
                month,
                now,
            );
            if this_month <= 0. {
                continue;
            }
            if_kept += this_month;
            machines.push(usage::UsageLine {
                machine_id: None,
                name: h.name.clone(),
                region: h.cloud.region.clone(),
                size: h.cloud.size.clone(),
                power: Some("destroyed".into()),
                price_hourly: h.cloud.price_hourly,
                price_monthly: usage::monthly_price_for(&provider, h.cloud.price_hourly),
                created_at: Some(created),
                destroyed_at: Some(h.destroyed_at),
                this_month,
                since_created: usage::cost_since_for(
                    &provider,
                    h.cloud.price_hourly,
                    created,
                    Some(h.destroyed_at),
                    now,
                ),
            });
        }
        let this_month = machines.iter().fold(0., |t, l| t + l.this_month);

        let (mut account, mut account_error, mut account_needs_sign_in) = (None, None, false);
        if provider == crate::cloud::DIGITALOCEAN && self.demo_world().is_none() {
            let method = self.settings().cloud.digitalocean_auth;
            match self.do_client().await {
                Ok(client) => match client.balance().await {
                    Ok(b) => account = Some(b),
                    Err(e) if e.contains("拒绝了请求") => {
                        let said = e
                            .trim_start_matches("DigitalOcean 拒绝了请求：")
                            .trim_end_matches("（令牌可能只有只读权限）")
                            .to_string();
                        let granted = (method == "oauth")
                            .then(|| auth::granted_scopes(&self.paths().dir))
                            .flatten();
                        account_needs_sign_in = method == "oauth"
                            && granted
                                .as_deref()
                                .is_none_or(|g| !g.split_whitespace().any(|s| s == "billing:read"));
                        account_error = Some(match method.as_str() {
                            "oauth" if !account_needs_sign_in => {
                                "DigitalOcean 尚未提供账单；新账户可能还没有账单。".to_string()
                            }
                            "oauth" => format!(
                                "请重新登录，以便 KStudio 读取你的 DigitalOcean 账单。（{said}）"
                            ),
                            "doctl" => format!(
                                "doctl 的令牌无法读取账单，需要 billing:read 权限。（{said}）"
                            ),
                            _ => format!(
                                "此 API 令牌无法读取账单，需要 billing:read 权限。（{said}）"
                            ),
                        });
                    }
                    Err(e) => account_error = Some(e),
                },
                Err(_) => account_error = Some("尚未登录 DigitalOcean。".into()),
            }
        }
        usage::CloudUsage {
            currency: crate::cloud::currency(&provider),
            month: now.format("%Y-%m").to_string(),
            hourly_now: (hourly_now * 100_000.).round() / 100_000.,
            this_month: usage::round2(this_month),
            month_if_kept: usage::round2(if_kept),
            machines,
            account,
            account_error,
            account_needs_sign_in,
            billing: usage::billing(&provider),
        }
    }

    /// Watches cloud machines for idleness (every 10 minutes) and does what
    /// Settings › Cloud says. Run by one process (the app).
    #[cfg_attr(not(feature = "gui"), allow(dead_code))]
    pub fn start_cloud_idle_watch(self: &Arc<Self>) {
        if self.demo_world().is_some() {
            return;
        }
        let me = self.clone();
        self.runtime().spawn(async move {
            loop {
                tokio::time::sleep(Duration::from_secs(600)).await;
                me.idle_tick();
            }
        });
    }

    #[cfg_attr(not(feature = "gui"), allow(dead_code))]
    fn idle_tick(self: &Arc<Self>) {
        let settings = self.settings().cloud;
        let snapshot = self.current();
        let now = Utc::now();
        let mut actions = Vec::new();
        {
            let mut guard = IDLE.lock().unwrap();
            let state = guard.get_or_insert_with(IdleState::default);
            for m in snapshot.machines.iter().filter(|m| m.cloud.is_some()) {
                let busy = snapshot
                    .sessions
                    .iter()
                    .any(|x| x.machine_id == m.id && x.busy)
                    || m.summary.working > 0
                    || m.probe
                        .as_ref()
                        .and_then(|p| p.cpu_pct)
                        .is_some_and(|c| c > 20.);
                let last = state.last_active.entry(m.id.clone()).or_insert(now);
                if busy {
                    *last = now;
                    state.acted.remove(&m.id);
                    continue;
                }
                let idle_hours = (now - *last).num_minutes() as f64 / 60.;
                if settings.idle_hours > 0
                    && idle_hours >= settings.idle_hours as f64
                    && !state.acted.contains(&m.id)
                    && m.status == "online"
                {
                    state.acted.insert(m.id.clone());
                    actions.push(m.id.clone());
                }
            }
        }
        for id in actions {
            let result = match settings.idle_action.as_str() {
                "poweroff" => self.cloud_power(&id, false).map(|_| ()),
                "destroy" => self.cloud_destroy(&id).map(|_| ()),
                _ => Ok(()), // "warn": the machine shows it (Needs attention).
            };
            if let Err(e) = result {
                tracing::warn!("idle {id}: {e}");
            }
        }
        self.republish();
    }

    /// Signs in to DigitalOcean the chosen way. `token` for "token"; `open`
    /// opens the browser for "oauth".
    pub async fn cloud_sign_in(
        self: &Arc<Self>,
        method: &str,
        token: Option<String>,
        open: impl FnOnce(&str),
    ) -> Result<String, String> {
        let dir = self.paths().dir.clone();
        match method {
            "token" => auth::save_token(&dir, token.as_deref().unwrap_or(""))?,
            "oauth" => auth::oauth_sign_in(&dir, open).await?,
            "doctl" => {}
            other => return Err(format!("未知的登录方式“{other}”。")),
        }
        let mut s = self.settings();
        s.cloud.provider = crate::cloud::DIGITALOCEAN.into();
        s.cloud.digitalocean_auth = method.to_string();
        self.update_settings(s)?;
        let account = self.do_client().await?.account().await?;
        Ok(account.email)
    }

    /// Saves an Alibaba Cloud AccessKey in the system credential store and
    /// verifies read access with DescribeRegions, never by creating a resource.
    pub async fn cloud_sign_in_aliyun(
        self: &Arc<Self>,
        id: String,
        secret: String,
    ) -> Result<String, String> {
        let dir = self.paths().dir.clone();
        let credentials = crate::cloud::aliyun::checked_credentials(&id, &secret)?;
        // Verify before replacing an existing login; a failed attempt changes nothing.
        crate::cloud::aliyun::Client::new(credentials)
            .regions()
            .await?;
        crate::cloud::aliyun::save_credentials(&dir, &id, &secret)?;
        let mut settings = self.settings();
        settings.cloud.provider = crate::cloud::ALIYUN.into();
        self.update_settings(settings)?;
        Ok(format!("AccessKey {}", id.trim()))
    }

    pub fn cloud_sign_out(self: &Arc<Self>) {
        let settings = self.settings().cloud;
        if settings.provider == crate::cloud::ALIYUN {
            crate::cloud::aliyun::sign_out(&self.paths().dir);
        } else {
            auth::sign_out(&settings.digitalocean_auth, &self.paths().dir);
        }
    }
}

/// How long a machine has been idle, as the idle watch sees it.
pub fn idle_since(machine_id: &str) -> Option<DateTime<Utc>> {
    IDLE.lock()
        .ok()?
        .as_ref()?
        .last_active
        .get(machine_id)
        .copied()
}

/// A made-up account, regions and sizes for the demo (it never creates anything).
fn demo_options(mut out: CloudOptions) -> CloudOptions {
    use crate::cloud::{Account, Region, Size};
    let regions = [
        "nyc1", "nyc3", "sfo3", "tor1", "ams3", "fra1", "lon1", "sgp1", "blr1", "syd1", "atl1",
        "ric1",
    ];
    let sizes: [(&str, u32, u32, u32, f64); 6] = [
        ("s-1vcpu-1gb", 1, 1, 25, 6.),
        ("s-1vcpu-2gb", 1, 2, 50, 12.),
        ("s-2vcpu-2gb", 2, 2, 60, 18.),
        ("s-2vcpu-4gb", 2, 4, 80, 24.),
        ("s-4vcpu-8gb", 4, 8, 160, 48.),
        ("s-8vcpu-16gb", 8, 16, 320, 96.),
    ];
    let all: Vec<String> = regions.iter().map(|r| r.to_string()).collect();
    out.signed_in = true;
    out.account = Some(Account {
        email: "you@example.com".into(),
        team: Some("Demo team".into()),
        droplet_limit: 25,
        status: "active".into(),
    });
    let name = |slug: &str| {
        let city = match &slug[..3] {
            "nyc" => "New York",
            "sfo" => "San Francisco",
            "tor" => "Toronto",
            "ams" => "Amsterdam",
            "fra" => "Frankfurt",
            "lon" => "London",
            "sgp" => "Singapore",
            "blr" => "Bangalore",
            "syd" => "Sydney",
            "atl" => "Atlanta",
            _ => "Richmond",
        };
        format!("{city} {}", &slug[3..])
    };
    out.regions = regions
        .iter()
        .map(|r| Region {
            slug: r.to_string(),
            name: name(r),
            sizes: Vec::new(),
        })
        .collect();
    out.sizes = sizes
        .iter()
        .map(|(slug, vcpus, gb, disk, monthly)| Size {
            slug: slug.to_string(),
            vcpus: *vcpus,
            memory_mb: gb * 1024,
            disk_gb: *disk,
            price_hourly: (monthly / 672. * 1000.).round() / 1000.,
            price_monthly: *monthly,
            regions: all.clone(),
            description: String::new(),
        })
        .collect();
    out.default_region = "nyc3".into();
    out
}
