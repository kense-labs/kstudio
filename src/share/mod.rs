//! One-off iPad pairing over an authenticated WebRTC data channel.
//!
//! The pairing server only introduces the Mac and iPad. The link's secret stays
//! after its `#`, certificate fingerprints are checked end to end, and both
//! devices show the same verification code before the user approves the pairing.

pub mod pair;
mod rtc;
mod signal;
#[cfg(test)]
mod tests;
pub mod ticket;

/// Frame kinds on the data channel (the link's).
pub const JSON: u8 = 10;
#[cfg(test)]
pub const DATA: u8 = 0;
/// Part of a frame too big for one message; the rest follows on its channel.
pub const MORE: u8 = 12;

/// A frame for the data channel.
pub fn frame(channel: u32, kind: u8, payload: &[u8]) -> Vec<u8> {
    let mut f = Vec::with_capacity(5 + payload.len());
    f.extend(channel.to_be_bytes());
    f.push(kind);
    f.extend(payload);
    f
}

/// A frame's channel, kind and payload.
pub fn parse_frame(msg: &[u8]) -> Option<(u32, u8, &[u8])> {
    let head = msg.get(..5)?;
    Some((
        u32::from_be_bytes([head[0], head[1], head[2], head[3]]),
        head[4],
        &msg[5..],
    ))
}

/// The share server used when Settings don't name another (or
/// `KSTUDIO_SHARE_SERVER`, for a server of your own while developing).
pub fn default_server() -> String {
    std::env::var("KSTUDIO_SHARE_SERVER")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| "https://kstudio.dev".into())
}
