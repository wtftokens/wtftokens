#![forbid(unsafe_code)]

pub mod reader;
mod retries;
pub mod sessions;
pub mod usage;

use serde_json::Value;
use time::{OffsetDateTime, format_description::well_known::Rfc3339};

pub mod detection;
pub use detection::Thresholds;
mod meter;
pub use meter::{Forecast, Meter, Reading, Status};

// Skip unrelated fields during deserialization. A prompt or command can
// contain the marker without being a quota event.
#[derive(Default, serde::Deserialize)]
#[serde(default)]
struct Envelope {
    r#type: Value,
    timestamp: Value,
    #[serde(deserialize_with = "payload_object")]
    payload: Payload,
}

#[derive(Default, serde::Deserialize)]
#[serde(default)]
struct Payload {
    r#type: Value,
    rate_limits: Value,
}

// Serde accepts positional arrays for structs. Only a JSON object can
// represent a Codex event payload.
fn payload_object<'de, D: serde::Deserializer<'de>, T: serde::Deserialize<'de>>(
    input: D,
) -> Result<T, D::Error> {
    struct Object<T>(std::marker::PhantomData<T>);
    impl<'de, T: serde::Deserialize<'de>> serde::de::Visitor<'de> for Object<T> {
        type Value = T;
        fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
            f.write_str("an event payload object")
        }
        fn visit_map<A: serde::de::MapAccess<'de>>(self, map: A) -> Result<T, A::Error> {
            serde::Deserialize::deserialize(serde::de::value::MapAccessDeserializer::new(map))
        }
    }
    input.deserialize_map(Object(std::marker::PhantomData))
}

// Keep the account meter separate from token estimates and per-model buckets.
pub fn decode(line: &[u8]) -> Result<Vec<Reading>, serde_json::Error> {
    let event: Envelope = serde_json::from_slice(line)?;
    if event.r#type != "event_msg" || !line.trim_ascii_start().starts_with(b"{") {
        return Ok(Vec::new());
    }
    let payload = event.payload;
    let limits = &payload.rate_limits;
    if payload.r#type != "token_count" || limits.get("limit_id").is_some_and(|id| id != "codex") {
        return Ok(Vec::new());
    }
    let Some(time) = event
        .timestamp
        .as_str()
        .and_then(|s| OffsetDateTime::parse(s, &Rfc3339).ok())
    else {
        return Ok(Vec::new());
    };
    let at = time.unix_timestamp();
    Ok(["primary", "secondary"]
        .into_iter()
        .filter_map(|slot| {
            let w = &limits[slot];
            let minutes = u32::try_from(w["window_minutes"].as_u64()?).ok()?;
            let used = w["used_percent"].as_f64()?;
            let reset = w["resets_at"].as_i64()?;
            (matches!(minutes, 300 | 10080)
                && (0.0..=100.0).contains(&used)
                && reset > at
                && OffsetDateTime::from_unix_timestamp(reset).is_ok())
            .then_some(Reading {
                at,
                minutes,
                used,
                reset,
            })
        })
        .collect())
}
