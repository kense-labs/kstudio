//! Alibaba Cloud ECS (RPC API 2014-05-26). AccessKeys stay in the system
//! credential store; requests are signed locally and never logged.

use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;
use std::time::Duration;

use base64::Engine as _;
use futures::{StreamExt, stream};
use reqwest::{Method, StatusCode};
use serde_json::Value;

use super::digitalocean::{Account, Region, Size};
use super::{Image, Network, Zone, secrets};
use crate::config::AliyunSettings;

const API: &str = "https://ecs.aliyuncs.com";
const VERSION: &str = "2014-05-26";
const ACCESS_KEY_ID: &str = "aliyun-access-key-id";
const ACCESS_KEY_SECRET: &str = "aliyun-access-key-secret";

#[derive(Debug, Clone)]
pub struct Credentials {
    pub id: String,
    pub secret: String,
}

pub struct Client {
    http: reqwest::Client,
    credentials: Credentials,
    endpoint: String,
}

#[derive(Debug, Default)]
pub struct Catalog {
    pub account: Account,
    pub regions: Vec<Region>,
    pub zones: Vec<Zone>,
    pub sizes: Vec<Size>,
    pub images: Vec<Image>,
    pub vpcs: Vec<Network>,
    pub vswitches: Vec<Network>,
    pub security_groups: Vec<Network>,
    pub region: String,
    pub zone: String,
    pub size: String,
    pub image: String,
    pub currency: String,
}

#[derive(Debug, Clone)]
pub struct CreateInstance {
    pub name: String,
    pub region: String,
    pub zone: String,
    pub size: String,
    pub image: String,
    pub vswitch: String,
    pub security_group: String,
    pub system_disk_category: String,
    pub system_disk_size: u32,
    pub internet_max_bandwidth_out: u32,
    pub user_data: String,
}

#[derive(Debug, Clone)]
pub struct Instance {
    pub id: String,
    /// Alibaba Cloud's status: Running, Stopped, Starting, Stopping, ...
    pub status: String,
    pub ipv4: Option<String>,
}

pub fn signed_in(dir: &Path) -> bool {
    secrets::get(dir, ACCESS_KEY_ID).is_some() && secrets::get(dir, ACCESS_KEY_SECRET).is_some()
}

pub fn credentials(dir: &Path) -> Result<Credentials, String> {
    let id = secrets::get(dir, ACCESS_KEY_ID)
        .ok_or("请先连接阿里云：在“设置 › 云服务”中填写 AccessKey ID。")?;
    let secret = secrets::get(dir, ACCESS_KEY_SECRET)
        .ok_or("请先连接阿里云：在“设置 › 云服务”中填写 AccessKey Secret。")?;
    Ok(Credentials { id, secret })
}

pub fn checked_credentials(id: &str, secret: &str) -> Result<Credentials, String> {
    let id = id.trim();
    let secret = secret.trim();
    if id.is_empty() || id.contains(char::is_whitespace) {
        return Err("请输入有效的 AccessKey ID。".into());
    }
    if secret.is_empty() || secret.contains(char::is_whitespace) {
        return Err("请输入有效的 AccessKey Secret。".into());
    }
    Ok(Credentials {
        id: id.into(),
        secret: secret.into(),
    })
}

pub fn save_credentials(dir: &Path, id: &str, secret: &str) -> Result<(), String> {
    let credentials = checked_credentials(id, secret)?;
    let id = credentials.id.as_str();
    let secret = credentials.secret.as_str();
    // Do not leave a half-saved login when the second write fails.
    let old_id = secrets::get(dir, ACCESS_KEY_ID);
    let old_secret = secrets::get(dir, ACCESS_KEY_SECRET);
    if let Err(e) = secrets::set(dir, ACCESS_KEY_ID, id) {
        return Err(e);
    }
    if let Err(e) = secrets::set(dir, ACCESS_KEY_SECRET, secret) {
        match old_id {
            Some(v) => {
                let _ = secrets::set(dir, ACCESS_KEY_ID, &v);
            }
            None => secrets::delete(dir, ACCESS_KEY_ID),
        }
        match old_secret {
            Some(v) => {
                let _ = secrets::set(dir, ACCESS_KEY_SECRET, &v);
            }
            None => secrets::delete(dir, ACCESS_KEY_SECRET),
        }
        return Err(e);
    }
    Ok(())
}

pub fn sign_out(dir: &Path) {
    secrets::delete(dir, ACCESS_KEY_ID);
    secrets::delete(dir, ACCESS_KEY_SECRET);
}

impl Client {
    pub fn new(credentials: Credentials) -> Self {
        Self::with_endpoint(credentials, API.to_string())
    }

    fn with_endpoint(credentials: Credentials, endpoint: String) -> Self {
        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(30))
            .build()
            .unwrap_or_default();
        Self {
            http,
            credentials,
            endpoint,
        }
    }

    async fn call(
        &self,
        action: &str,
        region: Option<&str>,
        params: impl IntoIterator<Item = (&str, String)>,
    ) -> Result<Value, String> {
        self.call_with_time(
            action,
            region,
            params,
            &chrono::Utc::now().format("%Y-%m-%dT%H:%M:%SZ").to_string(),
            &crate::util::random_token(32),
        )
        .await
    }

    async fn call_with_time(
        &self,
        action: &str,
        region: Option<&str>,
        params: impl IntoIterator<Item = (&str, String)>,
        timestamp: &str,
        nonce: &str,
    ) -> Result<Value, String> {
        let mut all = BTreeMap::from([
            ("AccessKeyId".to_string(), self.credentials.id.clone()),
            ("Action".to_string(), action.to_string()),
            ("Format".to_string(), "JSON".to_string()),
            ("SignatureMethod".to_string(), "HMAC-SHA1".to_string()),
            ("SignatureNonce".to_string(), nonce.to_string()),
            ("SignatureVersion".to_string(), "1.0".to_string()),
            ("Timestamp".to_string(), timestamp.to_string()),
            ("Version".to_string(), VERSION.to_string()),
        ]);
        if let Some(region) = region.filter(|r| !r.is_empty()) {
            all.insert("RegionId".into(), region.into());
        }
        all.extend(params.into_iter().map(|(k, v)| (k.to_string(), v)));
        let signature = sign("POST", &all, &self.credentials.secret);
        all.insert("Signature".into(), signature);
        let response = self
            .http
            .request(Method::POST, &self.endpoint)
            .header("User-Agent", concat!("kstudio/", env!("CARGO_PKG_VERSION")))
            .form(&all)
            .send()
            .await
            .map_err(|e| {
                if e.is_timeout() {
                    "阿里云 ECS 未在 30 秒内响应，请稍后重试。".to_string()
                } else {
                    format!("无法连接阿里云 ECS：{}", root_cause(&e))
                }
            })?;
        let status = response.status();
        let text = response.text().await.unwrap_or_default();
        let value = serde_json::from_str::<Value>(&text).unwrap_or(Value::Null);
        if status.is_success() {
            return Ok(value);
        }
        let code = value["Code"].as_str().unwrap_or_default();
        let message = value["Message"].as_str().unwrap_or_default();
        Err(match status {
            StatusCode::UNAUTHORIZED | StatusCode::FORBIDDEN
                if code.contains("Signature") || code.contains("SecurityToken") =>
            {
                "阿里云未接受 AccessKey，请在“设置 › 云服务”中重新连接。".into()
            }
            StatusCode::UNAUTHORIZED | StatusCode::FORBIDDEN => {
                format!("阿里云拒绝了请求：{message}（请检查 RAM 用户的 ECS 只读及实例管理权限）")
            }
            StatusCode::TOO_MANY_REQUESTS => "阿里云正在限制请求频率，请稍后重试。".into(),
            _ if code == "InvalidInstanceId.NotFound" => code.into(),
            _ if code.is_empty() && message.is_empty() => format!("阿里云 ECS 返回状态 {status}"),
            _ if code.is_empty() => format!("阿里云 ECS：{message}"),
            _ => format!("阿里云 ECS：{code}：{message}"),
        })
    }

    pub async fn regions(&self) -> Result<Vec<Region>, String> {
        let value = self.call("DescribeRegions", None, []).await?;
        Ok(value["Regions"]["Region"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|r| Region {
                slug: text(&r["RegionId"]),
                name: text(&r["LocalName"]),
                sizes: Vec::new(),
            })
            .collect())
    }

    async fn zones(&self, region: &str) -> Result<Vec<Zone>, String> {
        let value = self.call("DescribeZones", Some(region), []).await?;
        Ok(value["Zones"]["Zone"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|z| Zone {
                id: text(&z["ZoneId"]),
                name: text(&z["LocalName"]),
            })
            .collect())
    }

    async fn instance_types(&self, region: &str) -> Result<Vec<Size>, String> {
        let value = self.call("DescribeInstanceTypes", Some(region), []).await?;
        Ok(value["InstanceTypes"]["InstanceType"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|t| {
                let gib = number(&t["MemorySize"]);
                Size {
                    slug: text(&t["InstanceTypeId"]),
                    vcpus: t["CpuCoreCount"].as_u64().unwrap_or(0) as u32,
                    memory_mb: (gib * 1024.) as u32,
                    disk_gb: 0,
                    price_hourly: 0.,
                    price_monthly: 0.,
                    regions: vec![region.to_string()],
                    description: text(&t["InstanceTypeFamily"]),
                }
            })
            .collect())
    }

    async fn available_types(&self, region: &str, zone: &str) -> Result<BTreeSet<String>, String> {
        let value = self
            .call(
                "DescribeAvailableResource",
                Some(region),
                [
                    ("DestinationResource", "InstanceType".into()),
                    ("InstanceChargeType", "PostPaid".into()),
                    ("ZoneId", zone.into()),
                ],
            )
            .await?;
        let mut out = BTreeSet::new();
        for z in value["AvailableZones"]["AvailableZone"]
            .as_array()
            .into_iter()
            .flatten()
        {
            for r in z["AvailableResources"]["AvailableResource"]
                .as_array()
                .into_iter()
                .flatten()
                .filter(|r| r["Type"] == "InstanceType")
            {
                for t in r["SupportedResources"]["SupportedResource"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter(|t| t["Status"] == "Available")
                {
                    out.insert(text(&t["Value"]));
                }
            }
        }
        Ok(out)
    }

    async fn images(&self, region: &str) -> Result<Vec<Image>, String> {
        let value = self
            .call(
                "DescribeImages",
                Some(region),
                [
                    ("ImageOwnerAlias", "system".into()),
                    ("OSType", "linux".into()),
                    ("Architecture", "x86_64".into()),
                    ("Status", "Available".into()),
                    ("PageSize", "100".into()),
                ],
            )
            .await?;
        let mut images: Vec<(String, Image)> = value["Images"]["Image"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|i| {
                let name = i["OSNameEn"].as_str().unwrap_or_default().to_lowercase();
                i["Platform"] == "Ubuntu" && (name.contains("24.04") || name.contains("22.04"))
            })
            .map(|i| {
                (
                    text(&i["CreationTime"]),
                    Image {
                        id: text(&i["ImageId"]),
                        name: text(&i["OSNameEn"]),
                    },
                )
            })
            .collect();
        images.sort_by(|a, b| b.0.cmp(&a.0));
        Ok(images
            .into_iter()
            .map(|(_, image)| image)
            .take(20)
            .collect())
    }

    async fn vpcs(&self, region: &str) -> Result<Vec<Network>, String> {
        let value = self
            .call("DescribeVpcs", Some(region), [("PageSize", "50".into())])
            .await?;
        Ok(value["Vpcs"]["Vpc"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|v| Network {
                id: text(&v["VpcId"]),
                name: text(&v["VpcName"]),
                vpc_id: text(&v["VpcId"]),
                zone_id: String::new(),
            })
            .collect())
    }

    async fn vswitches(&self, region: &str) -> Result<Vec<Network>, String> {
        let value = self
            .call(
                "DescribeVSwitches",
                Some(region),
                [("PageSize", "50".into())],
            )
            .await?;
        Ok(value["VSwitches"]["VSwitch"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|v| Network {
                id: text(&v["VSwitchId"]),
                name: text(&v["VSwitchName"]),
                vpc_id: text(&v["VpcId"]),
                zone_id: text(&v["ZoneId"]),
            })
            .collect())
    }

    async fn security_groups(&self, region: &str) -> Result<Vec<Network>, String> {
        let value = self
            .call(
                "DescribeSecurityGroups",
                Some(region),
                [("PageSize", "50".into())],
            )
            .await?;
        Ok(value["SecurityGroups"]["SecurityGroup"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|g| Network {
                id: text(&g["SecurityGroupId"]),
                name: text(&g["SecurityGroupName"]),
                vpc_id: text(&g["VpcId"]),
                zone_id: String::new(),
            })
            .collect())
    }

    pub async fn price(
        &self,
        region: &str,
        size: &str,
        image: &str,
        disk_category: &str,
        disk_size: u32,
    ) -> Result<(f64, String), String> {
        let value = self
            .call(
                "DescribePrice",
                Some(region),
                [
                    ("ResourceType", "instance".into()),
                    ("InstanceType", size.into()),
                    ("ImageId", image.into()),
                    ("InstanceChargeType", "PostPaid".into()),
                    ("PriceUnit", "Hour".into()),
                    ("Period", "1".into()),
                    ("SystemDisk.Category", disk_category.into()),
                    ("SystemDisk.Size", disk_size.to_string()),
                ],
            )
            .await?;
        let price = &value["PriceInfo"]["Price"];
        let amount = number(&price["TradePrice"]);
        let amount = if amount > 0. {
            amount
        } else {
            number(&price["OriginalPrice"])
        };
        if !amount.is_finite() || amount <= 0. {
            return Err(format!("阿里云未返回 {size} 的按量小时价格。"));
        }
        let currency = text(&price["Currency"]);
        Ok((
            amount,
            if currency.is_empty() {
                "CNY".into()
            } else {
                currency
            },
        ))
    }

    pub async fn catalog(
        &self,
        requested_region: &str,
        requested_zone: &str,
        requested_size: &str,
        settings: &AliyunSettings,
    ) -> Result<Catalog, String> {
        let regions = self.regions().await?;
        if regions.is_empty() {
            return Err("阿里云账户没有可用的 ECS 地域。".into());
        }
        let region = regions
            .iter()
            .find(|r| r.slug == requested_region)
            .or_else(|| regions.first())
            .map(|r| r.slug.clone())
            .unwrap_or_default();
        let (zones, types, images, vpcs, vswitches, security_groups) = tokio::try_join!(
            self.zones(&region),
            self.instance_types(&region),
            self.images(&region),
            self.vpcs(&region),
            self.vswitches(&region),
            self.security_groups(&region),
        )?;
        let zone = zones
            .iter()
            .find(|z| z.id == requested_zone)
            .or_else(|| zones.first())
            .map(|z| z.id.clone())
            .unwrap_or_default();
        if zone.is_empty() {
            return Err(format!("阿里云地域 {region} 没有可用区。"));
        }
        let available = self.available_types(&region, &zone).await?;
        let mut sizes: Vec<Size> = types
            .into_iter()
            .filter(|s| {
                available.contains(&s.slug)
                    && s.memory_mb >= 2048
                    && s.vcpus <= 16
                    && ["ecs.e", "ecs.g", "ecs.c", "ecs.r", "ecs.u", "ecs.t"]
                        .iter()
                        .any(|prefix| s.slug.starts_with(prefix))
            })
            .collect();
        sizes.sort_by_key(|s| (s.vcpus, s.memory_mb, s.slug.clone()));
        sizes.truncate(12);
        let image = images
            .iter()
            .find(|i| i.id == settings.image)
            .or_else(|| images.first())
            .map(|i| i.id.clone())
            .unwrap_or_default();
        if image.is_empty() {
            return Err(format!(
                "{region} 没有 KStudio 支持的 Ubuntu 22.04／24.04 x86_64 公共镜像。"
            ));
        }
        let prices = stream::iter(sizes.iter().cloned().map(|mut size| {
            let region = region.clone();
            let image = image.clone();
            async move {
                match self
                    .price(
                        &region,
                        &size.slug,
                        &image,
                        &settings.system_disk_category,
                        settings.system_disk_size,
                    )
                    .await
                {
                    Ok((hourly, currency)) => {
                        size.price_hourly = hourly;
                        size.price_monthly = hourly * 730.;
                        size.disk_gb = settings.system_disk_size;
                        Ok((size, currency))
                    }
                    Err(e) => Err(e),
                }
            }
        }))
        .buffered(4)
        .collect::<Vec<Result<(Size, String), String>>>()
        .await;
        let mut priced = Vec::new();
        let mut currency = "CNY".to_string();
        for price in prices {
            let (size, price_currency) = price?;
            currency = price_currency;
            priced.push(size);
        }
        let size = priced
            .iter()
            .find(|s| s.slug == requested_size)
            .or_else(|| priced.first())
            .map(|s| s.slug.clone())
            .unwrap_or_default();
        Ok(Catalog {
            account: Account {
                email: format!("AccessKey {}", self.credentials.id),
                status: "active".into(),
                ..Default::default()
            },
            regions,
            zones,
            sizes: priced,
            images,
            vpcs,
            vswitches,
            security_groups,
            region,
            zone,
            size,
            image,
            currency,
        })
    }

    pub async fn create_instance(&self, req: &CreateInstance) -> Result<Instance, String> {
        use base64::engine::general_purpose::STANDARD;
        let value = self
            .call(
                "RunInstances",
                Some(&req.region),
                [
                    ("Amount", "1".into()),
                    ("ClientToken", crate::util::random_token(32)),
                    ("InstanceName", req.name.clone()),
                    ("HostName", req.name.clone()),
                    ("ZoneId", req.zone.clone()),
                    ("InstanceType", req.size.clone()),
                    ("ImageId", req.image.clone()),
                    ("VSwitchId", req.vswitch.clone()),
                    ("SecurityGroupId", req.security_group.clone()),
                    ("InstanceChargeType", "PostPaid".into()),
                    ("SpotStrategy", "NoSpot".into()),
                    ("StoppedMode", "KeepCharging".into()),
                    ("InternetChargeType", "PayByTraffic".into()),
                    (
                        "InternetMaxBandwidthOut",
                        req.internet_max_bandwidth_out.to_string(),
                    ),
                    ("SystemDisk.Category", req.system_disk_category.clone()),
                    ("SystemDisk.Size", req.system_disk_size.to_string()),
                    ("SystemDisk.DeleteWithInstance", "true".into()),
                    ("UserData", STANDARD.encode(req.user_data.as_bytes())),
                    ("Tag.1.Key", "CreatedBy".into()),
                    ("Tag.1.Value", "KStudio".into()),
                ],
            )
            .await?;
        let id = value["InstanceIdSets"]["InstanceIdSet"]
            .as_array()
            .and_then(|a| a.first())
            .and_then(Value::as_str)
            .filter(|id| !id.is_empty())
            .ok_or("阿里云创建实例后没有返回实例 ID。")?;
        Ok(Instance {
            id: id.into(),
            status: "Starting".into(),
            ipv4: None,
        })
    }

    pub async fn instance(&self, region: &str, id: &str) -> Result<Instance, String> {
        let value = self
            .call(
                "DescribeInstances",
                Some(region),
                [("InstanceIds", format!("[\"{id}\"]"))],
            )
            .await?;
        let item = value["Instances"]["Instance"]
            .as_array()
            .and_then(|a| a.first())
            .ok_or("InvalidInstanceId.NotFound")?;
        Ok(instance(item))
    }

    pub async fn delete_instance(&self, region: &str, id: &str) -> Result<(), String> {
        match self
            .call(
                "DeleteInstance",
                Some(region),
                [("InstanceId", id.into()), ("Force", "true".into())],
            )
            .await
        {
            Err(e) if e.contains("InvalidInstanceId.NotFound") => Ok(()),
            other => other.map(|_| ()),
        }
    }

    pub async fn instance_action(
        &self,
        region: &str,
        id: &str,
        on: bool,
        force: bool,
    ) -> Result<(), String> {
        let action = if on { "StartInstance" } else { "StopInstance" };
        let mut params: Vec<(&str, String)> = vec![("InstanceId", id.into())];
        if !on {
            params.push(("StoppedMode", "KeepCharging".into()));
            params.push(("ForceStop", if force { "true" } else { "false" }.into()));
        }
        self.call(action, Some(region), params).await.map(|_| ())
    }
}

fn instance(value: &Value) -> Instance {
    Instance {
        id: text(&value["InstanceId"]),
        status: text(&value["Status"]),
        ipv4: value["PublicIpAddress"]["IpAddress"]
            .as_array()
            .and_then(|a| a.first())
            .and_then(Value::as_str)
            .or_else(|| value["EipAddress"]["IpAddress"].as_str())
            .map(str::to_string),
    }
}

fn text(value: &Value) -> String {
    value.as_str().unwrap_or_default().to_string()
}

fn number(value: &Value) -> f64 {
    value
        .as_f64()
        .or_else(|| value.as_str().and_then(|s| s.parse().ok()))
        .unwrap_or(0.)
}

fn root_cause(e: &dyn std::error::Error) -> String {
    let mut e = e;
    while let Some(next) = e.source() {
        e = next;
    }
    e.to_string()
}

/// RFC 3986 encoding as Alibaba Cloud's RPC signature specifies it.
fn percent_encode(value: &str) -> String {
    let mut out = String::new();
    for b in value.as_bytes() {
        match *b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(*b as char)
            }
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

fn canonical(params: &BTreeMap<String, String>) -> String {
    params
        .iter()
        .map(|(k, v)| format!("{}={}", percent_encode(k), percent_encode(v)))
        .collect::<Vec<_>>()
        .join("&")
}

fn sign(method: &str, params: &BTreeMap<String, String>, secret: &str) -> String {
    let string_to_sign = format!("{method}&%2F&{}", percent_encode(&canonical(params)));
    let key = ring::hmac::Key::new(
        ring::hmac::HMAC_SHA1_FOR_LEGACY_USE_ONLY,
        format!("{secret}&").as_bytes(),
    );
    base64::engine::general_purpose::STANDARD
        .encode(ring::hmac::sign(&key, string_to_sign.as_bytes()).as_ref())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Arc, Mutex};
    use tokio::io::{AsyncReadExt, AsyncWriteExt};

    type Params = BTreeMap<String, String>;

    struct MockServer {
        endpoint: String,
        requests: Arc<Mutex<Vec<Params>>>,
        task: tokio::task::JoinHandle<()>,
    }

    impl MockServer {
        fn requests(&self) -> Vec<Params> {
            self.requests.lock().unwrap().clone()
        }
    }

    impl Drop for MockServer {
        fn drop(&mut self) {
            self.task.abort();
        }
    }

    async fn read_request(socket: &mut tokio::net::TcpStream) -> String {
        let mut data = Vec::new();
        loop {
            if let Some(end) = data.windows(4).position(|w| w == b"\r\n\r\n") {
                let headers = String::from_utf8_lossy(&data[..end]);
                let length = headers
                    .lines()
                    .find_map(|line| {
                        let (name, value) = line.split_once(':')?;
                        name.eq_ignore_ascii_case("content-length")
                            .then(|| value.trim().parse::<usize>().ok())
                            .flatten()
                    })
                    .unwrap_or(0);
                if data.len() >= end + 4 + length {
                    break;
                }
            }
            let mut chunk = [0u8; 8192];
            let n = socket.read(&mut chunk).await.unwrap();
            assert!(n > 0, "connection ended before the request body");
            data.extend_from_slice(&chunk[..n]);
        }
        String::from_utf8(data).unwrap()
    }

    /// A loopback-only RPC endpoint. Every test response is supplied locally;
    /// no test can reach the real Alibaba Cloud endpoint.
    async fn mock_server<F>(handler: F) -> MockServer
    where
        F: Fn(&Params) -> (u16, String) + Send + Sync + 'static,
    {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let requests = Arc::new(Mutex::new(Vec::new()));
        let captured = requests.clone();
        let handler = Arc::new(handler);
        let task = tokio::spawn(async move {
            loop {
                let (mut socket, _) = listener.accept().await.unwrap();
                let raw = read_request(&mut socket).await;
                assert!(raw.starts_with("POST / HTTP/1.1"));
                let body = raw.split("\r\n\r\n").nth(1).unwrap_or_default();
                let params: Params = reqwest::Url::parse(&format!("http://localhost/?{body}"))
                    .unwrap()
                    .query_pairs()
                    .map(|(k, v)| (k.into_owned(), v.into_owned()))
                    .collect();
                captured.lock().unwrap().push(params.clone());
                let (status, body) = handler(&params);
                let reason = if status == 200 { "OK" } else { "Error" };
                socket
                    .write_all(
                        format!(
                            "HTTP/1.1 {status} {reason}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                            body.len()
                        )
                        .as_bytes(),
                    )
                    .await
                    .unwrap();
            }
        });
        MockServer {
            endpoint: format!("http://{address}"),
            requests,
            task,
        }
    }

    fn client(server: &MockServer) -> Client {
        Client::with_endpoint(
            checked_credentials("testid", "testsecret").unwrap(),
            server.endpoint.clone(),
        )
    }

    fn param<'a>(params: &'a Params, key: &str) -> &'a str {
        params.get(key).map(String::as_str).unwrap_or_default()
    }

    fn common() -> Params {
        Params::from([
            ("AccessKeyId".into(), "testid".into()),
            ("Action".into(), "DescribeDedicatedHosts".into()),
            ("Format".into(), "JSON".into()),
            ("RegionId".into(), "cn-beijing".into()),
            ("SignatureMethod".into(), "HMAC-SHA1".into()),
            (
                "SignatureNonce".into(),
                "edb2b34af0af9a6d14deaf7c1a5315eb".into(),
            ),
            ("SignatureVersion".into(), "1.0".into()),
            ("Timestamp".into(), "2023-03-13T08:34:30Z".into()),
            ("Version".into(), VERSION.into()),
        ])
    }

    #[test]
    fn signs_the_documented_rpc_request() {
        let params = common();
        assert_eq!(
            canonical(&params),
            "AccessKeyId=testid&Action=DescribeDedicatedHosts&Format=JSON&RegionId=cn-beijing&SignatureMethod=HMAC-SHA1&SignatureNonce=edb2b34af0af9a6d14deaf7c1a5315eb&SignatureVersion=1.0&Timestamp=2023-03-13T08%3A34%3A30Z&Version=2014-05-26"
        );
        assert_eq!(
            sign("GET", &params, "testsecret"),
            "9NaGiOspFP5UPcwX8Iwt2YJXXuk="
        );
    }

    #[test]
    fn validates_credentials_and_maps_instances() {
        assert!(checked_credentials(" ", "secret").is_err());
        assert!(checked_credentials("id", "white space").is_err());
        assert_eq!(percent_encode("a b/%~*"), "a%20b%2F%25~%2A");
        let i = instance(&serde_json::json!({
            "InstanceId": "i-bp123", "InstanceName": "dev", "Status": "Running",
            "RegionId": "cn-hangzhou", "InstanceType": "ecs.g8i.large",
            "CreationTime": "2026-11-06T08:00Z", "PublicIpAddress": {"IpAddress": ["203.0.113.8"]}
        }));
        assert_eq!(
            (i.id.as_str(), i.ipv4.as_deref(), i.status.as_str()),
            ("i-bp123", Some("203.0.113.8"), "Running")
        );
    }

    #[tokio::test]
    async fn describes_an_instance_with_a_signed_request() {
        let server = mock_server(|_| {
            (200, serde_json::json!({"Instances":{"Instance":[{"InstanceId":"i-bp123","Status":"Running"}]}}).to_string())
        }).await;
        let instance = client(&server)
            .instance("cn-hangzhou", "i-bp123")
            .await
            .unwrap();
        assert_eq!(instance.id, "i-bp123");
        let requests = server.requests();
        assert_eq!(param(&requests[0], "Action"), "DescribeInstances");
        assert_eq!(param(&requests[0], "RegionId"), "cn-hangzhou");
        assert_eq!(param(&requests[0], "InstanceIds"), "[\"i-bp123\"]");
        assert_eq!(param(&requests[0], "AccessKeyId"), "testid");
        assert!(!param(&requests[0], "Signature").is_empty());
        assert!(requests[0].values().all(|value| value != "testsecret"));
    }

    #[tokio::test]
    async fn creates_post_paid_ecs_with_base64_cloud_init() {
        let server = mock_server(|_| {
            (
                200,
                serde_json::json!({"InstanceIdSets":{"InstanceIdSet":["i-bp-create"]}}).to_string(),
            )
        })
        .await;
        let user_data = "#!/bin/bash\nprintf '%s' 'public key with spaces'\n";
        let created = client(&server)
            .create_instance(&CreateInstance {
                name: "dev-ecs".into(),
                region: "cn-hangzhou".into(),
                zone: "cn-hangzhou-j".into(),
                size: "ecs.g8i.large".into(),
                image: "ubuntu_24_04.vhd".into(),
                vswitch: "vsw-123".into(),
                security_group: "sg-123".into(),
                system_disk_category: "cloud_essd".into(),
                system_disk_size: 40,
                internet_max_bandwidth_out: 5,
                user_data: user_data.into(),
            })
            .await
            .unwrap();
        assert_eq!(created.id, "i-bp-create");
        let requests = server.requests();
        let request = &requests[0];
        let expected = [
            ("Action", "RunInstances"),
            ("Amount", "1"),
            ("InstanceChargeType", "PostPaid"),
            ("SpotStrategy", "NoSpot"),
            ("StoppedMode", "KeepCharging"),
            ("InternetChargeType", "PayByTraffic"),
            ("InternetMaxBandwidthOut", "5"),
            ("SystemDisk.Category", "cloud_essd"),
            ("SystemDisk.Size", "40"),
            ("SystemDisk.DeleteWithInstance", "true"),
            ("ZoneId", "cn-hangzhou-j"),
            ("InstanceType", "ecs.g8i.large"),
            ("ImageId", "ubuntu_24_04.vhd"),
            ("VSwitchId", "vsw-123"),
            ("SecurityGroupId", "sg-123"),
            ("Tag.1.Value", "KStudio"),
        ];
        for (key, value) in expected {
            assert_eq!(param(request, key), value, "{key}");
        }
        assert!(!param(request, "ClientToken").is_empty());
        let decoded = base64::engine::general_purpose::STANDARD
            .decode(param(request, "UserData"))
            .unwrap();
        assert_eq!(String::from_utf8(decoded).unwrap(), user_data);
    }

    #[tokio::test]
    async fn starts_and_stops_with_the_documented_billing_mode() {
        let server = mock_server(|_| (200, "{}".into())).await;
        let client = client(&server);
        client
            .instance_action("cn-hangzhou", "i-bp123", true, false)
            .await
            .unwrap();
        client
            .instance_action("cn-hangzhou", "i-bp123", false, true)
            .await
            .unwrap();
        let requests = server.requests();
        assert_eq!(param(&requests[0], "Action"), "StartInstance");
        assert_eq!(param(&requests[0], "InstanceId"), "i-bp123");
        assert!(!requests[0].contains_key("StoppedMode"));
        assert_eq!(param(&requests[1], "Action"), "StopInstance");
        assert_eq!(param(&requests[1], "StoppedMode"), "KeepCharging");
        assert_eq!(param(&requests[1], "ForceStop"), "true");
    }

    #[tokio::test]
    async fn deletes_forcibly_and_treats_a_missing_instance_as_deleted() {
        let server = mock_server(|_| (200, "{}".into())).await;
        client(&server)
            .delete_instance("cn-hangzhou", "i-bp123")
            .await
            .unwrap();
        let requests = server.requests();
        assert_eq!(param(&requests[0], "Action"), "DeleteInstance");
        assert_eq!(param(&requests[0], "Force"), "true");

        let missing = mock_server(|_| {
            (
                404,
                serde_json::json!({"Code":"InvalidInstanceId.NotFound","Message":"gone"})
                    .to_string(),
            )
        })
        .await;
        client(&missing)
            .delete_instance("cn-hangzhou", "i-already-gone")
            .await
            .unwrap();
    }

    #[tokio::test]
    async fn explains_ram_errors_without_exposing_the_secret() {
        let server = mock_server(|_| {
            (403, serde_json::json!({"Code":"NoPermission","Message":"RAM policy denied this action"}).to_string())
        }).await;
        let error = client(&server).regions().await.unwrap_err();
        assert!(error.contains("RAM") && error.contains("RAM policy denied this action"));
        assert!(!error.contains("testsecret"));

        let signature = mock_server(|_| {
            (
                403,
                serde_json::json!({"Code":"SignatureDoesNotMatch","Message":"bad signature"})
                    .to_string(),
            )
        })
        .await;
        assert!(
            client(&signature)
                .regions()
                .await
                .unwrap_err()
                .contains("重新连接")
        );
    }

    #[tokio::test]
    async fn reads_catalog_networks_images_and_stable_prices() {
        let server = mock_server(|params| {
            let body = match param(params, "Action") {
                "DescribeRegions" => serde_json::json!({"Regions":{"Region":[{"RegionId":"cn-hangzhou","LocalName":"华东 1（杭州）"}]}}),
                "DescribeZones" => serde_json::json!({"Zones":{"Zone":[{"ZoneId":"cn-hangzhou-j","LocalName":"杭州 可用区 J"}]}}),
                "DescribeInstanceTypes" => serde_json::json!({"InstanceTypes":{"InstanceType":[
                    {"InstanceTypeId":"ecs.g8i.xlarge","CpuCoreCount":4,"MemorySize":16,"InstanceTypeFamily":"ecs.g8i"},
                    {"InstanceTypeId":"ecs.g8i.large","CpuCoreCount":2,"MemorySize":8,"InstanceTypeFamily":"ecs.g8i"},
                    {"InstanceTypeId":"ecs.g8i.micro","CpuCoreCount":1,"MemorySize":1,"InstanceTypeFamily":"ecs.g8i"}
                ]}}),
                "DescribeAvailableResource" => serde_json::json!({"AvailableZones":{"AvailableZone":[{"AvailableResources":{"AvailableResource":[{"Type":"InstanceType","SupportedResources":{"SupportedResource":[
                    {"Status":"Available","Value":"ecs.g8i.large"},
                    {"Status":"Available","Value":"ecs.g8i.xlarge"}
                ]}}]}}]}}),
                "DescribeImages" => serde_json::json!({"Images":{"Image":[
                    {"ImageId":"ubuntu22","OSNameEn":"Ubuntu 22.04 64 bit","Platform":"Ubuntu","CreationTime":"2025-01-01T00:00:00Z"},
                    {"ImageId":"ubuntu24","OSNameEn":"Ubuntu 24.04 64 bit","Platform":"Ubuntu","CreationTime":"2026-01-01T00:00:00Z"},
                    {"ImageId":"debian","OSNameEn":"Debian 12","Platform":"Debian","CreationTime":"2026-02-01T00:00:00Z"}
                ]}}),
                "DescribeVpcs" => serde_json::json!({"Vpcs":{"Vpc":[{"VpcId":"vpc-123","VpcName":"dev"}]}}),
                "DescribeVSwitches" => serde_json::json!({"VSwitches":{"VSwitch":[{"VSwitchId":"vsw-123","VSwitchName":"dev-j","VpcId":"vpc-123","ZoneId":"cn-hangzhou-j"}]}}),
                "DescribeSecurityGroups" => serde_json::json!({"SecurityGroups":{"SecurityGroup":[{"SecurityGroupId":"sg-123","SecurityGroupName":"ssh-only","VpcId":"vpc-123"}]}}),
                "DescribePrice" => {
                    let price = if param(params, "InstanceType") == "ecs.g8i.large" { 0.5 } else { 1.0 };
                    serde_json::json!({"PriceInfo":{"Price":{"TradePrice":price.to_string(),"Currency":"CNY"}}})
                }
                other => panic!("unexpected local action {other}"),
            };
            (200, body.to_string())
        }).await;
        let catalog = client(&server)
            .catalog(
                "cn-hangzhou",
                "cn-hangzhou-j",
                "",
                &AliyunSettings::default(),
            )
            .await
            .unwrap();
        assert_eq!(catalog.region, "cn-hangzhou");
        assert_eq!(catalog.zone, "cn-hangzhou-j");
        assert_eq!(catalog.size, "ecs.g8i.large");
        assert_eq!(catalog.image, "ubuntu24");
        assert_eq!(
            catalog
                .sizes
                .iter()
                .map(|s| s.slug.as_str())
                .collect::<Vec<_>>(),
            vec!["ecs.g8i.large", "ecs.g8i.xlarge"]
        );
        assert_eq!(catalog.sizes[0].price_hourly, 0.5);
        assert_eq!(catalog.sizes[0].price_monthly, 365.0);
        assert_eq!(catalog.sizes[0].disk_gb, 40);
        assert_eq!(catalog.currency, "CNY");
        assert_eq!(catalog.vpcs[0].id, "vpc-123");
        assert_eq!(catalog.vswitches[0].zone_id, "cn-hangzhou-j");
        assert_eq!(catalog.security_groups[0].vpc_id, "vpc-123");
        let price_requests: Vec<_> = server
            .requests()
            .into_iter()
            .filter(|p| param(p, "Action") == "DescribePrice")
            .collect();
        assert_eq!(price_requests.len(), 2);
        assert!(
            price_requests
                .iter()
                .all(|p| param(p, "InstanceChargeType") == "PostPaid")
        );
        assert!(
            price_requests
                .iter()
                .all(|p| param(p, "SystemDisk.Size") == "40")
        );
    }

    #[tokio::test]
    async fn falls_back_to_original_price_and_rejects_missing_prices() {
        let server = mock_server(|params| {
            let body = if param(params, "InstanceType") == "priced" {
                serde_json::json!({"PriceInfo":{"Price":{"TradePrice":0,"OriginalPrice":"0.625","Currency":"CNY"}}})
            } else {
                serde_json::json!({"PriceInfo":{"Price":{"TradePrice":0,"OriginalPrice":0}}})
            };
            (200, body.to_string())
        }).await;
        let client = client(&server);
        assert_eq!(
            client
                .price("cn-hangzhou", "priced", "image", "cloud_essd", 40)
                .await
                .unwrap(),
            (0.625, "CNY".into())
        );
        assert!(
            client
                .price("cn-hangzhou", "unpriced", "image", "cloud_essd", 40)
                .await
                .unwrap_err()
                .contains("小时价格")
        );
    }
}
