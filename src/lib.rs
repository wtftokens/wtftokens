#![forbid(unsafe_code)]

pub mod reader;

use chrono::DateTime;
use serde_json::Value;

mod meter;
pub use meter::{Meter, Reading, Status};

// Keep the account meter separate from token estimates and per-model buckets.
pub fn decode(line: &[u8]) -> Result<Vec<Reading>, serde_json::Error> {
    let event: Value = serde_json::from_slice(line)?;
    let payload = &event["payload"];
    let limits = &payload["rate_limits"];
    if event["type"] != "event_msg"
        || payload["type"] != "token_count"
        || limits["limit_id"].as_str().unwrap_or("codex") != "codex"
    {
        return Ok(Vec::new());
    }
    let Some(time) = event["timestamp"]
        .as_str()
        .and_then(|s| DateTime::parse_from_rfc3339(s).ok())
    else {
        return Ok(Vec::new());
    };
    let at = time.timestamp();
    Ok(["primary", "secondary"]
        .into_iter()
        .filter_map(|slot| {
            let w = &limits[slot];
            let minutes = u32::try_from(w["window_minutes"].as_u64()?).ok()?;
            let used = w["used_percent"].as_f64()?;
            let reset = w["resets_at"].as_i64()?;
            (minutes > 0 && (0.0..=100.0).contains(&used) && reset > at).then_some(Reading {
                at,
                minutes,
                used,
                reset,
            })
        })
        .collect())
}
