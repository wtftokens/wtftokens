// Private pipe to the W menu. A heartbeat also detects a closed parent pipe.
use crate::{alerts::Bursts, claude_dir, unix_time};
use std::{
    collections::HashMap,
    io::{self, Write},
    path::Path,
    time::{Duration, Instant},
};
use wtftokens::{
    Meter,
    reader::Reader,
    sessions::{
        Session,
        claude::{self, Watcher},
        pattern::Pattern,
    },
};

fn root_session<'a>(row: &'a Session, index: &HashMap<usize, &'a Session>) -> &'a Session {
    let mut root = row;
    while let Some(parent) = root.parent.and_then(|id| index.get(&id))
        && root
            .depth
            .is_some_and(|depth| depth > 0 && parent.depth == Some(depth - 1))
    {
        root = parent;
    }
    root
}

// Only include newly triggered rows. A previous, larger burst must never
// supply the title or destination for another chat's crossing.
fn peaks(
    rows: &[Session],
    sent: &mut Bursts,
    limit: u64,
    sustained: bool,
    links: Option<bool>,
    profile: Option<Pattern>,
    resolve: impl Fn(usize, bool) -> (Option<String>, Option<String>),
) -> serde_json::Value {
    let hot: Vec<_> = rows
        .iter()
        .filter(|r| {
            if let Some(p) = profile {
                return p.reason(r, limit).is_some();
            }
            r.recent_work.is_some_and(|n| n >= limit)
                && (!sustained || r.sustained_work >= limit.div_ceil(2))
        })
        .map(|r| r.label)
        .collect();
    let fresh = sent.crossings(&hot, Instant::now());
    if fresh.is_empty() {
        return serde_json::Value::Null;
    }
    let index: HashMap<_, _> = rows.iter().map(|s| (s.label, s)).collect();
    let mut alerts: Vec<_> = fresh
        .iter()
        .filter_map(|label| index.get(label).copied())
        .collect();
    // Only the leading smart alert gets a banner. Prefer a concrete failure
    // signal to a higher volume chat that might be doing useful work.
    alerts.sort_by_key(|r| {
        let priority = match profile.and_then(|p| p.reason(r, limit)) {
            Some("retry") => 0,
            Some("runaway") => 1,
            _ => 2,
        };
        (priority, std::cmp::Reverse(r.recent_work))
    });
    let Some(titles) = links else {
        return serde_json::json!(alerts.first().and_then(|r| r.recent_work));
    };
    let mut seen = std::collections::HashSet::new();
    let mut targets = Vec::new();
    for row in alerts {
        let root = root_session(row, &index);
        if !seen.insert(root.label) {
            continue;
        }
        let (id, title) = if root.depth == Some(0) && !root.partial {
            resolve(root.label, titles)
        } else {
            (None, None)
        };
        let mut entry = serde_json::json!({"tokens":row.recent_work,"id":id,"title":title,"helper":row.label!=root.label});
        if let Some(p) = profile {
            entry["reason"] = serde_json::json!(p.reason(row, limit));
        }
        targets.push(entry);
    }
    serde_json::Value::Array(targets)
}

pub struct Modes {
    pub smart: bool,
    pub away: Option<u64>,
}

// Independent of alert crossings: an existing spike can continue while away.
// Only process-local numeric labels cross this pipe, never control handles.
fn observations(
    rows: &[Session],
    profile: Pattern,
    floor: u64,
    title: impl Fn(usize) -> Option<String>,
) -> serde_json::Value {
    let mut index = None;
    let mut names = HashMap::new();
    let mut result = Vec::new();
    for row in rows {
        let (Some(at), Some(tokens)) = (row.response_at, row.recent_work) else {
            continue;
        };
        let root = if row.parent.is_some() {
            root_session(
                row,
                index.get_or_insert_with(|| rows.iter().map(|r| (r.label, r)).collect()),
            )
        } else {
            row
        };
        if root.depth != Some(0) || root.partial || row.partial {
            continue;
        }
        let reason = if matches!(row.state, "active" | "unknown") {
            profile.reason(row, floor)
        } else {
            None
        };
        let name = reason.and_then(|_| {
            names
                .entry(root.label)
                .or_insert_with(|| title(root.label))
                .as_ref()
        });
        result.push(serde_json::json!({"root":root.label, "thread":row.label,
            "at":at, "tokens":tokens, "reason":reason, "title":name}));
    }
    serde_json::Value::Array(result)
}

pub fn run(
    root: &Path,
    limits: bool,
    include_claude: bool,
    sustained: bool,
    tokens: Option<u64>,
    links: Option<bool>,
    Modes { smart, away }: Modes,
) -> io::Result<()> {
    let tracking = tokens.or(away);
    let adaptive = smart || away.is_some();
    let mut reader = if tracking.is_some() {
        Reader::with_sessions()
    } else {
        Reader::default()
    };
    let mut meter = Meter::default();
    let mut claude = Watcher::default();
    let mut codex_sent = Bursts::default();
    let mut claude_sent = Bursts::default();
    let mut out = io::stdout().lock();
    let mut codex_profile = None;
    let mut claude_profile = None;
    let mut refresh = 0;
    let mut last_snapshot = None;
    loop {
        let now = unix_time();
        let learn = adaptive && (now >= refresh || refresh - now > 3600);
        if learn {
            refresh = now + 3600;
        }
        let skipped = reader.skipped;
        let mut codex_idle = false;
        let mut claude_idle = false;
        let mut codex_peak = serde_json::Value::Null;
        let mut claude_peak = serde_json::Value::Null;
        let mut away_rows = serde_json::json!({});
        if (limits || tracking.is_some())
            && reader.scan_with_clock(root, &mut meter, &unix_time).is_ok()
            && let Some(limit) = tracking
        {
            if adaptive {
                if learn || codex_profile.is_none() {
                    codex_profile = Some(reader.pattern(now));
                }
                let snapshot = reader.snapshot_total();
                codex_idle = reader.skipped == skipped
                    && reader.quiet(now)
                    && last_snapshot.replace(snapshot) == Some(snapshot);
            }
            let rows = reader.sessions(unix_time());
            if let (Some(floor), Some(profile)) = (away, codex_profile) {
                away_rows["codex"] = observations(&rows, profile, floor, |label| {
                    if links == Some(true) {
                        reader.alert_target(root, label, true).1
                    } else {
                        None
                    }
                });
            }
            if tokens.is_some() {
                codex_peak = peaks(
                    &rows,
                    &mut codex_sent,
                    limit,
                    sustained,
                    links,
                    if smart { codex_profile } else { None },
                    |label, titles| reader.alert_target(root, label, titles),
                );
            }
        }
        if (include_claude || away.is_some())
            && let Some(limit) = tracking
            && let Some(dir) = claude_dir()
            && let Ok(rows) = claude.sessions(&dir, unix_time(), limit)
        {
            if adaptive {
                if learn || claude_profile.is_none() {
                    claude_profile = Some(claude::pattern(&dir, now).unwrap_or_default());
                }
                claude_idle = claude.quiet();
            }
            if let (Some(floor), Some(profile)) = (away, claude_profile) {
                away_rows["claude"] = observations(&rows, profile, floor, |label| {
                    if links == Some(true) {
                        claude.alert_target(label, true, unix_time()).1
                    } else {
                        None
                    }
                });
            }
            if tokens.is_some() && include_claude {
                claude_peak = peaks(
                    &rows,
                    &mut claude_sent,
                    limit,
                    sustained,
                    links,
                    if smart { claude_profile } else { None },
                    |label, titles| claude.alert_target(label, titles, unix_time()),
                );
            }
        }
        let windows = if limits {
            meter.status(unix_time())
        } else {
            vec![]
        };
        let mut frame =
            serde_json::json!({"windows":windows,"codex":codex_peak,"claude":claude_peak});
        if away.is_some() {
            away_rows["sampled"] = now.into();
            frame["away"] = away_rows;
        }
        if smart {
            frame["activity"] = serde_json::json!({"codex":codex_profile,"claude":claude_profile,"codexIdle":codex_idle,"claudeIdle":claude_idle});
        }
        match writeln!(out, "{frame}").and_then(|_| out.flush()) {
            Err(e) if e.kind() == io::ErrorKind::BrokenPipe => return Ok(()),
            result => result?,
        }
        std::thread::sleep(Duration::from_secs(5));
    }
}
