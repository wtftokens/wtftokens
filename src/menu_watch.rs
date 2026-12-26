// Private pipe to the W menu. A heartbeat also detects a closed parent pipe.
use crate::{alerts::Bursts, claude_dir, unix_time};
use std::{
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
    use std::collections::HashMap;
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
        let mut root = row;
        while let Some(parent) = root.parent.and_then(|id| index.get(&id))
            && root
                .depth
                .is_some_and(|depth| depth > 0 && parent.depth == Some(depth - 1))
        {
            root = parent;
        }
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

pub fn run(
    root: &Path,
    limits: bool,
    include_claude: bool,
    sustained: bool,
    tokens: Option<u64>,
    links: Option<bool>,
    smart: bool,
) -> io::Result<()> {
    let mut reader = if tokens.is_some() {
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
        let learn = smart && (now >= refresh || refresh - now > 3600);
        if learn {
            refresh = now + 3600;
        }
        let skipped = reader.skipped;
        let mut codex_idle = false;
        let mut claude_idle = false;
        let mut codex_peak = serde_json::Value::Null;
        let mut claude_peak = serde_json::Value::Null;
        if (limits || tokens.is_some())
            && reader.scan_with_clock(root, &mut meter, &unix_time).is_ok()
            && let Some(limit) = tokens
        {
            if smart {
                if learn || codex_profile.is_none() {
                    codex_profile = Some(reader.pattern(now));
                }
                let snapshot = reader.snapshot_total();
                codex_idle = reader.skipped == skipped
                    && reader.quiet(now)
                    && last_snapshot.replace(snapshot) == Some(snapshot);
            }
            let rows = reader.sessions(unix_time());
            codex_peak = peaks(
                &rows,
                &mut codex_sent,
                limit,
                sustained,
                links,
                codex_profile,
                |label, titles| reader.alert_target(root, label, titles),
            );
        }
        if include_claude
            && let Some(limit) = tokens
            && let Some(dir) = claude_dir()
            && let Ok(rows) = claude.sessions(&dir, unix_time(), limit)
        {
            if smart {
                if learn || claude_profile.is_none() {
                    claude_profile = Some(claude::pattern(&dir, now).unwrap_or_default());
                }
                claude_idle = claude.quiet();
            }
            claude_peak = peaks(
                &rows,
                &mut claude_sent,
                limit,
                sustained,
                links,
                claude_profile,
                |label, titles| claude.alert_target(label, titles, unix_time()),
            );
        }
        let windows = if limits {
            meter.status(unix_time())
        } else {
            vec![]
        };
        let mut frame =
            serde_json::json!({"windows":windows,"codex":codex_peak,"claude":claude_peak});
        if smart {
            frame["activity"] = serde_json::json!({"codex":codex_profile,"claude":claude_profile,"codexIdle":codex_idle,"claudeIdle":claude_idle});
        }
        writeln!(out, "{frame}")?;
        out.flush()?;
        std::thread::sleep(Duration::from_secs(5));
    }
}
