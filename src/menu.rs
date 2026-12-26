//! Private one-shot pipe to the native menu. Validated chat links are opt-in.
use serde::Serialize;
use std::{collections::HashMap, io};
use wtftokens::{Status, sessions::report::History};

#[derive(Serialize, Default)]
struct Chat {
    project: Option<String>,
    title: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    destination: Option<String>,
    started: i64,
    work: u64,
    reused: u64,
    helpers: u64,
    active: bool,
    retries: usize,
    peak: u64,
    peak_at: i64,
    helper_peak: bool,
}

pub fn send(
    h: History,
    comparison: Option<[wtftokens::Reading; 2]>,
    links: bool,
    windows: Vec<Status>,
    forecast: Option<wtftokens::Forecast>,
) -> io::Result<()> {
    let index: HashMap<_, _> = h.sessions.iter().map(|t| (t.label, t)).collect();
    let mut chats = HashMap::new();
    let mut alerts = Vec::new();
    for t in &h.sessions {
        let mut root = t;
        for _ in 0..t.depth.unwrap_or(0) {
            let Some(parent) = root.parent.and_then(|p| index.get(&p)) else {
                break;
            };
            root = parent;
        }
        if let Some(issue) = t.issue {
            alerts.push(serde_json::json!({"issue":issue,"title":root.title,"project":root.project,"started":root.started,"helper":root.label!=t.label}));
        }
        let chat = chats.entry(root.label).or_insert_with(|| Chat {
            project: root.project.clone(),
            title: root.title.clone(),
            destination: if links {
                root.destination.clone()
            } else {
                None
            },
            started: root.started,
            ..Default::default()
        });
        chat.active |= t.active;
        chat.retries += t.retries;
        if t.peak > (chat.peak, chat.peak_at) {
            (chat.peak, chat.peak_at) = t.peak;
            chat.helper_peak = t.label != root.label;
        }
        if let Some(tokens) = t.tokens {
            let work = tokens.total - tokens.cached_input;
            chat.work += work;
            chat.reused += tokens.cached_input;
            if root.label != t.label {
                chat.helpers += work;
            }
        }
    }
    let mut chats: Vec<_> = chats
        .into_values()
        .filter(|c| c.work + c.reused > 0 || c.retries > 0)
        .collect();
    chats.sort_by_key(|c| std::cmp::Reverse((c.work, c.started)));
    let partial = h.skipped_records + h.read_errors + h.unidentified_files + h.conflicts > 0
        || h.sessions
            .iter()
            .any(|s| s.partial || s.snapshot_total.is_some());
    serde_json::to_writer(
        io::stdout().lock(),
        &serde_json::json!({
            "comparison":comparison,"forecast":forecast,"windows":windows,"chats":chats,"alerts":alerts,"partial":partial,
            "active":h.sessions.iter().filter(|t|t.active).count()
        }),
    )?;
    Ok(())
}

// The app supplies a private, numeric snapshot. Never read provider credentials.
pub fn quota(input: impl io::Read, now: i64) -> wtftokens::Meter {
    let mut meter = wtftokens::Meter::default();
    meter.enable_comparison();
    let Ok(samples) = serde_json::from_reader::<_, Vec<wtftokens::Reading>>(input.take(131072))
    else {
        return meter;
    };
    for r in samples {
        if r.at >= now.saturating_sub(604800)
            && r.reset.saturating_sub(r.at) <= i64::from(r.minutes) * 60
        {
            meter.ingest(r, now);
        }
    }
    meter
}

#[test]
fn claude_quota_is_independent_of_chat_volume() {
    let now = 1_000_000;
    let mut rows: Vec<_> = (0..4)
        .map(|i| {
            serde_json::json!({
                "minutes":10080,"used":20+i*10,"at":now-86400+i*28800,"reset":now+200000
            })
        })
        .collect();
    rows.push(serde_json::json!({"minutes":300,"used":0,"at":now,"reset":now+900}));
    let data = serde_json::to_vec(&rows).unwrap();
    let meter = quota(&data[..], now);
    assert_eq!(meter.status(now).len(), 2);
    assert_eq!(meter.forecast(now).unwrap().daily_rate, Some(30.));
    assert!(meter.forecast(now + 21601).is_none());
    assert!(meter.status(now + 200000).iter().all(|s| s.expired));
    assert!(quota(&b"broken"[..], now).status(now).is_empty());
}

pub fn interval(
    comparison: Option<[wtftokens::Reading; 2]>,
    since: i64,
    until: i64,
) -> std::ops::Range<i64> {
    // Readings include the completed second. Count records after the first
    // observation through the last, including its second exactly once.
    comparison.map_or(since..until, |[a, b]| {
        a.at.saturating_add(1)..b.at.saturating_add(1)
    })
}
