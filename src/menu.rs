//! Private one-shot pipe to the native menu. Validated chat links are opt-in.
use serde::Serialize;
use std::{collections::HashMap, io};
use wtftokens::{Meter, sessions::report::History};

#[derive(Serialize, Default)]
struct Chat {
    project: Option<String>,
    title: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    destination: Option<String>,
    started: i64,
    #[serde(skip_serializing_if = "Option::is_none")]
    previous_work: Option<u64>,
    work: u64,
    reused: u64,
    helpers: u64,
    active: bool,
    retries: usize,
    peak: u64,
    peak_at: i64,
    helper_peak: bool,
}

#[derive(Serialize)]
struct Weekly {
    previous: u64,
    previous_helpers: u64,
    headline: String,
    detail: &'static str,
}

impl Weekly {
    fn compare(prior: wtftokens::sessions::report::Previous, current: u64, helpers: u64) -> Self {
        let previous = prior.work;
        let previous_helpers = prior.helpers;
        let change = i128::from(current) - i128::from(previous);
        let helper_change = i128::from(helpers) - i128::from(previous_helpers);
        let direct_change = change - helper_change;
        let (headline, detail) = if previous == 0 && current == 0 {
            (
                "No activity recorded".into(),
                "No new tokens were recorded in either week.",
            )
        } else if previous == 0 {
            (
                "No earlier activity".into(),
                "There’s no work recorded in the earlier week to compare with.",
            )
        } else if !prior.reaches_start {
            (
                "Short history".into(),
                "Local records start partway through the earlier week. Its total may look low.",
            )
        } else if current == 0 {
            (
                "No recent activity".into(),
                "No new tokens were recorded in the last 7 days.",
            )
        } else if change == 0 {
            (
                "Same total".into(),
                "Both weeks recorded the same number of new tokens.",
            )
        } else {
            let direction = if change > 0 { "more" } else { "fewer" };
            let percent = 100.0 * change.abs() as f64 / previous as f64;
            let headline = if percent < 1.0 {
                format!("Under 1% {direction} tokens")
            } else if percent >= 99.5 && change < 0 {
                "Over 99% fewer tokens".into()
            } else {
                format!("{percent:.0}% {direction} tokens")
            };
            let detail = match (change > 0, helper_change.abs().cmp(&direct_change.abs())) {
                (_, std::cmp::Ordering::Equal) => {
                    "Chats and their helpers changed by the same amount."
                }
                (true, std::cmp::Ordering::Greater) => {
                    "Most of the increase came from work chats handed off to helpers."
                }
                (false, std::cmp::Ordering::Greater) => {
                    "Most of the drop came from helpers doing less work."
                }
                (true, _) => "Most of the increase came from work chats did themselves.",
                (false, _) => "Most of the drop came from chats doing less work themselves.",
            };
            (headline, detail)
        };
        Self {
            previous,
            previous_helpers,
            headline,
            detail,
        }
    }
}

pub fn send(
    h: History,
    comparison: Option<[wtftokens::Reading; 2]>,
    links: bool,
    meter: &Meter,
    now: i64,
    budgets: &[crate::budget::Budget],
) -> io::Result<()> {
    let index: HashMap<_, _> = h.sessions.iter().map(|t| (t.label, t)).collect();
    let mut replay = crate::budget::Replay::new(budgets);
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
        replay.include(root, t);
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
        if h.previous.is_some() {
            *chat.previous_work.get_or_insert(0) += t.previous_work;
        }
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
    let weekly = h.previous.map(|prior| {
        let current = h.total.map_or(0, |t| t.total - t.cached_input);
        let helpers = h.subagent_total.map_or(0, |t| t.total - t.cached_input);
        Weekly::compare(prior, current, helpers)
    });
    serde_json::to_writer(
        io::stdout().lock(),
        &serde_json::json!({
            "budgets":replay.finish(partial, meter, now),
            "weekly":weekly,
            "comparison":comparison,"forecast":meter.forecast(now),"windows":meter.status(now),"chats":chats,"alerts":alerts,"partial":partial,
            "active":h.sessions.iter().filter(|t|t.active).count()
        }),
    )?;
    Ok(())
}

// The app supplies a private, numeric snapshot. Never read provider credentials.
pub fn quota(input: impl io::Read, now: i64, start: Option<i64>) -> wtftokens::Meter {
    let mut meter = wtftokens::Meter::default();
    meter.enable_comparison();
    meter.enable_budgets(start, now);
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
    let meter = quota(&data[..], now, None);
    assert_eq!(meter.status(now).len(), 2);
    assert_eq!(meter.forecast(now).unwrap().daily_rate, Some(30.));
    assert!(meter.forecast(now + 21601).is_none());
    assert!(meter.status(now + 200000).iter().all(|s| s.expired));
    assert!(quota(&b"broken"[..], now, None).status(now).is_empty());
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

#[test]
fn weekly_comparisons_handle_small_changes_and_missing_history() {
    use wtftokens::sessions::report::Previous;
    let compare = |before, after, old_helpers, helpers| {
        Weekly::compare(
            Previous {
                work: before,
                helpers: old_helpers,
                reaches_start: true,
            },
            after,
            helpers,
        )
    };
    assert_eq!(compare(0, 0, 0, 0).headline, "No activity recorded");
    assert_eq!(compare(0, 10, 0, 0).headline, "No earlier activity");
    assert_eq!(compare(20, 0, 0, 0).headline, "No recent activity");
    assert_eq!(compare(20, 20, 0, 4).headline, "Same total");
    assert_eq!(compare(200, 201, 0, 0).headline, "Under 1% more tokens");
    assert_eq!(compare(200, 1, 0, 0).headline, "Over 99% fewer tokens");
    assert_eq!(compare(50, 10, 45, 1).headline, "80% fewer tokens");
    assert!(compare(50, 10, 45, 1).detail.contains("helpers"));
    assert!(compare(50, 100, 20, 0).detail.contains("chats"));
    assert!(compare(100, 70, 0, 0).detail.contains("chats"));
    assert!(compare(100, 150, 0, 25).detail.contains("same amount"));
    assert_eq!(
        Weekly::compare(
            Previous {
                work: 20,
                ..Default::default()
            },
            100,
            0
        )
        .headline,
        "Short history"
    );
}
