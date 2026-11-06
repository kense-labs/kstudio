//! Waking a machine that's asleep (Wake on LAN): its "magic packet",
//! broadcast from 此电脑 and from every machine that's on its
//! network and online, so it works away from home too. Its network card's
//! address comes from its last check (see probe.sh).

use std::sync::Arc;

use serde_json::json;

use super::Engine;

/// Six 0xFF, then the address sixteen times.
fn packet(mac: &str) -> Option<Vec<u8>> {
    let bytes: Vec<u8> = mac
        .split([':', '-'])
        .map(|b| u8::from_str_radix(b, 16).ok())
        .collect::<Option<_>>()?;
    (bytes.len() == 6).then(|| {
        let mut out = vec![0xFF; 6];
        for _ in 0..16 {
            out.extend(&bytes);
        }
        out
    })
}

impl Engine {
    /// Whether a machine can be woken: its network card is known.
    pub fn can_wake(&self, machine_id: &str) -> bool {
        self.machine(machine_id)
            .and_then(|(_, p)| p)
            .is_some_and(|p| p.mac.is_some())
    }

    /// Sends the wake signal; says from where. Checks it again in a little while.
    pub async fn wake(self: &Arc<Self>, machine_id: &str) -> Result<String, String> {
        let (spec, probe) = self
            .machine(machine_id)
            .ok_or_else(|| format!("没有名为 {machine_id} 的机器。"))?;
        let probe = probe
            .ok_or_else(|| format!("KStudio 尚未连接 {}，因此不知道其网卡信息。", spec.name))?;
        let mac = probe.mac.clone().ok_or_else(|| {
            format!(
                "KStudio 尚不知道 {} 的网卡信息，将在机器下次开机时获取。",
                spec.name
            )
        })?;
        if self.demo_world().is_some() {
            return Ok("此电脑".into());
        }
        let broadcast = probe.lan_broadcast.clone().unwrap_or_default();
        let mut from = Vec::new();
        // From here (when 此电脑 is on its network, that's enough).
        let p = packet(&mac).ok_or("其网卡地址格式无效。")?;
        if let Ok(sock) = std::net::UdpSocket::bind("0.0.0.0:0") {
            let _ = sock.set_broadcast(true);
            let mut sent = false;
            for addr in ["255.255.255.255", broadcast.as_str()]
                .into_iter()
                .filter(|a| !a.is_empty())
            {
                for port in [9, 7] {
                    sent |= sock.send_to(&p, (addr, port)).is_ok();
                }
            }
            if sent {
                from.push("此电脑".to_string());
            }
        }
        // And from the machines on its network that are on.
        let relays: Vec<_> = self
            .current()
            .machines
            .iter()
            .filter(|m| m.id != spec.id && m.status == "online" && !m.local)
            .filter_map(|m| self.machine(&m.id))
            .filter(|(_, p)| {
                p.as_ref().is_some_and(|p| {
                    !broadcast.is_empty() && p.lan_broadcast.as_deref() == Some(broadcast.as_str())
                })
            })
            .collect();
        for (relay, _) in relays {
            let request = json!({ "op": "wake", "mac": mac, "broadcast": broadcast });
            if super::sessions::agent::ctl(&relay, &request).await.is_ok() {
                from.push(relay.name.clone());
            }
        }
        if from.is_empty() {
            return Err("无法从任何机器发送唤醒信号。".into());
        }
        // A machine takes a little while to wake: look again, twice.
        let me = self.clone();
        let id = spec.id.clone();
        self.runtime().spawn(async move {
            for wait in [20, 40] {
                tokio::time::sleep(std::time::Duration::from_secs(wait)).await;
                me.run_check(Some(vec![id.clone()])).await;
            }
        });
        Ok(from.join(" and "))
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn makes_the_same_packet_as_the_agent() {
        let p = super::packet("3c-22-fb-9a-41-07").unwrap();
        assert_eq!(p.len(), 102);
        assert_eq!(&p[96..], &[0x3c, 0x22, 0xfb, 0x9a, 0x41, 0x07]);
    }
}
