use crate::json::JsonValue;
use std::collections::BTreeMap;
use std::fs::File;
use std::io::Read;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

pub const SERVER_MIN_PROTOCOL: i64 = 1;
pub const SERVER_MAX_PROTOCOL: i64 = 1;
pub const SUBPROTOCOL: &str = "analine-bridge.v1";
pub const DEFAULT_PORT: u16 = 19841;
pub const SERVER_VERSION: &str = env!("CARGO_PKG_VERSION");

static UUID_FALLBACK_COUNTER: AtomicU64 = AtomicU64::new(1);

pub fn unix_time_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

pub fn utc_server_sample() -> i64 {
    unix_time_ms().saturating_mul(48)
}

pub fn negotiate_protocol(
    client_min: i64,
    client_max: i64,
    server_min: i64,
    server_max: i64,
) -> Option<i64> {
    if client_min > client_max || server_min > server_max {
        return None;
    }
    let low = client_min.max(server_min);
    let high = client_max.min(server_max);
    if low <= high {
        Some(high)
    } else {
        None
    }
}

pub fn new_uuid_v4() -> String {
    let mut bytes = [0u8; 16];
    let filled = File::open("/dev/urandom")
        .and_then(|mut f| f.read_exact(&mut bytes))
        .is_ok();
    if !filled {
        let t = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos() as u64)
            .unwrap_or(0x9E3779B97F4A7C15);
        let c = UUID_FALLBACK_COUNTER.fetch_add(1, Ordering::Relaxed);
        let a = splitmix64(t ^ c.wrapping_mul(0xBF58476D1CE4E5B9));
        let b = splitmix64(a ^ 0x94D049BB133111EB);
        bytes[0..8].copy_from_slice(&a.to_le_bytes());
        bytes[8..16].copy_from_slice(&b.to_le_bytes());
    }
    bytes[6] = (bytes[6] & 0x0F) | 0x40; // version 4
    bytes[8] = (bytes[8] & 0x3F) | 0x80; // RFC 4122 variant
    format!(
        "{:02x}{:02x}{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}{:02x}{:02x}{:02x}{:02x}",
        bytes[0],
        bytes[1],
        bytes[2],
        bytes[3],
        bytes[4],
        bytes[5],
        bytes[6],
        bytes[7],
        bytes[8],
        bytes[9],
        bytes[10],
        bytes[11],
        bytes[12],
        bytes[13],
        bytes[14],
        bytes[15]
    )
}

fn splitmix64(mut x: u64) -> u64 {
    x = x.wrapping_add(0x9E3779B97F4A7C15);
    let mut z = x;
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58476D1CE4E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D049BB133111EB);
    z ^ (z >> 31)
}

pub fn is_valid_uuid(s: &str) -> bool {
    let bytes = s.as_bytes();
    if bytes.len() != 36 {
        return false;
    }
    for (i, &b) in bytes.iter().enumerate() {
        match i {
            8 | 13 | 18 | 23 => {
                if b != b'-' {
                    return false;
                }
            }
            _ => {
                if !b.is_ascii_hexdigit() {
                    return false;
                }
            }
        }
    }
    true
}

pub fn normalize_uuid(s: &str) -> Option<String> {
    if is_valid_uuid(s) {
        Some(s.to_ascii_lowercase())
    } else {
        None
    }
}

pub fn make_envelope(msg_type: &str, req_id: Option<&str>, payload: JsonValue) -> JsonValue {
    let mut env = JsonValue::object();
    env.insert("type", msg_type);
    if let Some(id) = req_id {
        if !id.is_empty() {
            env.insert("reqId", id);
        }
    }
    env.insert("ts", unix_time_ms());
    env.insert("payload", payload);
    env
}

pub fn make_error(
    req_id: Option<&str>,
    code: &str,
    message: &str,
    details: Option<JsonValue>,
) -> JsonValue {
    let mut payload = JsonValue::object();
    payload.insert("code", code);
    payload.insert("message", message);
    payload.insert("details", details.unwrap_or_else(JsonValue::object));
    make_envelope("error", req_id, payload)
}

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct WorldKey {
    pub world_id: String,
    pub dimension: String,
}

#[derive(Debug, Clone)]
pub struct WorldRecord {
    pub world_id: String,
    pub dimension: String,
    pub world_name: String,
    pub seed: Option<i64>,
    pub seed_hash: String,
    pub sea_level: i64,
    pub min_y: i64,
    pub max_y: i64,
    pub revision: u64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DevicePos {
    pub x: i64,
    pub y: i64,
    pub z: i64,
}

impl DevicePos {
    pub fn from_json(v: &JsonValue) -> Option<Self> {
        Some(Self {
            x: v.get("x")?.as_i64()?,
            y: v.get("y")?.as_i64()?,
            z: v.get("z")?.as_i64()?,
        })
    }

    pub fn to_json(&self) -> JsonValue {
        let mut obj = JsonValue::object();
        obj.insert("x", self.x);
        obj.insert("y", self.y);
        obj.insert("z", self.z);
        obj
    }
}

#[derive(Debug, Clone)]
pub struct DeviceRecord {
    pub device_id: String,
    pub world_id: String,
    pub dimension: String,
    pub kind: String,
    pub pos: DevicePos,
    pub revision: u64,
    pub state: BTreeMap<String, JsonValue>,
}

impl DeviceRecord {
    pub fn to_json(&self) -> JsonValue {
        let mut obj = JsonValue::object();
        obj.insert("deviceId", self.device_id.as_str());
        obj.insert("worldId", self.world_id.as_str());
        obj.insert("dimension", self.dimension.as_str());
        obj.insert("kind", self.kind.as_str());
        obj.insert("pos", self.pos.to_json());
        obj.insert("revision", self.revision);
        obj.insert("state", JsonValue::Object(self.state.clone()));
        obj
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn protocol_negotiation_cases() {
        assert_eq!(negotiate_protocol(1, 1, 1, 1), Some(1));
        assert_eq!(negotiate_protocol(1, 3, 1, 2), Some(2));
        assert_eq!(negotiate_protocol(2, 3, 1, 1), None);
        assert_eq!(negotiate_protocol(3, 1, 1, 3), None);
    }

    #[test]
    fn uuid_v4_valid_and_unique() {
        let a = new_uuid_v4();
        let b = new_uuid_v4();
        assert!(is_valid_uuid(&a));
        assert!(is_valid_uuid(&b));
        assert_ne!(a, b);
    }
}
